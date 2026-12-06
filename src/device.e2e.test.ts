import { execFile } from "node:child_process";
import { mkdir, mkdtemp, readFile, rm } from "node:fs/promises";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { expect, test } from "vitest";
import { z } from "zod";
import { commands } from "./device.ts";
import { home, overlayPatchesInstalled, phones, run } from "./x86sim.ts";

test.skipIf(process.env.SIMYARD_E2E !== "1")(
	"take, drive, record and return a real phone",
	async () => {
		if ((await phones()).some((p) => p.running))
			throw new Error("Run the live test when every device is stopped");
		const tmp = join(home, "tmp");
		await mkdir(tmp, { recursive: true });
		const dir = await mkdtemp(join(tmp, "agent-e2e-"));
		const options = {
			runtime: process.env.SIMYARD_E2E_RUNTIME,
			model: process.env.SIMYARD_E2E_MODEL,
		};
		await using cleanup = new AsyncDisposableStack();
		cleanup.defer(() => rm(dir, { recursive: true, force: true }));
		const cli = fileURLToPath(new URL("../bin/simyard", import.meta.url));
		const client = new Client({ name: "simyard-test", version: "0.0.0" });
		await client.connect(
			new StdioClientTransport({
				command: cli,
				args: ["mcp"],
				env: Object.fromEntries(
					Object.entries(process.env).filter(
						(entry): entry is [string, string] => typeof entry[1] === "string",
					),
				),
			}),
		);
		cleanup.defer(() => client.close());
		let acquired: string | undefined,
			leased = false,
			recording = false;
		cleanup.defer(async () => {
			if (acquired) await run("x86sim", ["stop", acquired]);
		});
		cleanup.defer(async () => {
			if (leased) await commands.release.run({ phone: acquired });
		});
		cleanup.defer(async () => {
			if (recording) await commands.record_stop.run({ phone: acquired });
		});
		const start = performance.now();
		acquired = (await commands.take.run(options)).phone;
		leased = true;
		const device = (await run("x86sim", ["device", "path", acquired])).trim();
		for (const feature of ["widgets", "wallpaper"]) {
			const value = await run("aot", [
				"--device",
				device,
				"features",
				"get",
				feature,
			]);
			expect(value.trim()).toBe(
				process.env.SIMYARD_LEAN === "1" ? "off" : "on",
			);
		}
		console.log("Cold take (s)", (performance.now() - start) / 1000);
		await commands.release.run({ phone: acquired });
		leased = false;
		const warm = performance.now();
		const again = await commands.take.run(options);
		acquired = again.phone;
		leased = true;
		console.log("Warm take (s)", (performance.now() - warm) / 1000);
		const input = { phone: acquired },
			bundle = "com.apple.Preferences";
		expect(await commands.screen.run(input)).toMatch(/^device /);
		const action = performance.now();
		expect(
			(await commands.launch.run({ ...input, bundle })).split("\n")[0],
		).toMatch(/Preferences|Settings/i);
		console.log("Launch and snapshot (s)", (performance.now() - action) / 1000);
		expect(
			await commands.open_url.run({
				...input,
				url: "App-prefs:root=General",
			}),
		).toMatch(/^device /);
		const path = join(dir, "screen.png"),
			mp4 = join(dir, "screen.mp4");
		const screenshot = await client.callTool({
			name: "simyard_screenshot",
			arguments: { ...input, path },
		});
		expect(screenshot.isError).toBeFalsy();
		const png = await readFile(path);
		expect(png.subarray(1, 4).toString()).toBe("PNG");
		expect(screenshot.content).toContainEqual({
			type: "image",
			mimeType: "image/png",
			data: png.toString("base64"),
		});
		await commands.record_start.run({ ...input, path: mp4 });
		recording = true;
		expect(await commands.logs.run(input)).toMatch(/\.log/);
		expect(
			(await commands.terminate.run({ ...input, bundle })).split("\n")[0],
		).not.toMatch(/Preferences|Settings/i);
		await commands.record_stop.run(input);
		recording = false;
		// The sample app, built on Linux and driven through MCP: tap, type, scroll, swipe.
		const tool = async (name: string, args: Record<string, unknown>) => {
			const result = await client.callTool(
				{ name: `simyard_${name}`, arguments: { ...input, ...args } },
				undefined,
				{ timeout: 10 * 60 * 1000 },
			);
			const text = z
				.object({ content: z.tuple([z.object({ text: z.string() })]) })
				.parse(result).content[0].text;
			expect(result.isError, text).toBeFalsy();
			return text;
		};
		const ref = (screen: string, pattern: RegExp) => {
			const line = screen.split("\n").find((l) => pattern.test(l));
			const found = line?.match(/^@e\d+/)?.[0];
			if (!found) throw new Error(`No ${pattern} on\n${screen}`);
			return found;
		};
		const topRow = (screen: string) =>
			Math.min(
				...[...screen.matchAll(/id=row-(\d+)/g)].map((m) => Number(m[1])),
			);
		const examples = fileURLToPath(new URL("../examples/", import.meta.url));
		// A machine without the Swift toolchain drives a Counter.app built elsewhere (SIMYARD_E2E_APP=path).
		const prebuilt = process.env.SIMYARD_E2E_APP;
		if (prebuilt) await tool("install", { path: prebuilt });
		let screen = prebuilt
			? await tool("launch", { bundle: "dev.simyard.Counter" })
			: await tool("build", { path: join(examples, "Counter"), run: true });
		expect(screen).toMatch(/"Count: 0" id=counter/);
		screen = await tool("tap", { ref: ref(screen, /id=counter/) });
		expect(screen).toMatch(/"Count: 1" id=counter/);
		await tool("tap", { ref: ref(screen, /id=input/) });
		screen = await tool("type", { text: "simyard" });
		expect(screen).toMatch(/"Echo: simyard" id=echo/);
		screen = await tool("tap", { ref: ref(screen, /id=Return/) });
		const before = topRow(screen);
		screen = await tool("scroll", { direction: "down", amount: 1 });
		expect(topRow(screen)).toBeGreaterThan(before);
		const scrolled = topRow(screen);
		screen = await tool("swipe", { direction: "up" });
		expect(topRow(screen)).toBeGreaterThan(scrolled);
		// With the launcher patches a phone frozen as unused comes back where it was at the next call. A phone
		// without a scope of its own (X86SIM_IO_MAX=0, no user systemd) is never frozen: idle status says "off".
		if (
			(await overlayPatchesInstalled()) &&
			(await run("ctl", ["idle", "status", acquired])).startsWith("awake")
		) {
			const row = topRow(screen);
			// Past the settled screen's frame request: a frozen phone whose frames are wanted is thawed.
			await new Promise((resolve) => setTimeout(resolve, 5000));
			await run("ctl", ["idle", "freeze", acquired]);
			expect(await run("ctl", ["idle", "status", acquired])).toMatch(/^frozen/);
			expect(topRow(await tool("screen", {}))).toBe(row);
			expect(await run("ctl", ["idle", "status", acquired])).toMatch(/^awake/);
		}
		const probe = await promisify(execFile)("ffprobe", [
			"-v",
			"error",
			"-select_streams",
			"v:0",
			"-show_entries",
			"stream=width,height,avg_frame_rate",
			"-of",
			"json",
			mp4,
		]);
		expect(JSON.parse(probe.stdout).streams[0]).toMatchObject({
			width: png.readUInt32BE(16),
			height: png.readUInt32BE(20),
			avg_frame_rate: "30/1",
		});
	},
	45 * 60 * 1000,
);

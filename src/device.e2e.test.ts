import { execFile } from "node:child_process";
import { mkdir, mkdtemp, readFile, rm } from "node:fs/promises";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { expect, test } from "vitest";
import { commands } from "./device.ts";
import { home, phones, run } from "./x86sim.ts";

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

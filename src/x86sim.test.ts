import { mkdir, mkdtemp, rm, symlink, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "vitest";
import {
	gateMessage,
	holdAwake,
	parseRuntimeDir,
	resolveToolCommand,
} from "./x86sim.ts";

test("direct commands require AppRun's active userns payload", async () => {
	const dir = await mkdtemp(join(tmpdir(), "simyard-x86sim-"));
	try {
		const app = join(dir, "app");
		const root = join(dir, "data");
		const binDir = join(app, "tools/launcher/target/release");
		await mkdir(binDir, { recursive: true });
		await mkdir(join(root));
		await writeFile(join(app, ".complete"), "");
		await writeFile(join(app, "DARLING_ID"), "abc123\n");
		await writeFile(join(binDir, "x86sim"), "", { mode: 0o755 });
		await writeFile(join(binDir, "x86sim-mcp"), "", { mode: 0o755 });
		await writeFile(join(binDir, "x86sim-ctl"), "", { mode: 0o755 });
		await mkdir(join(app, "darling-userns/bin"), { recursive: true });
		await writeFile(join(app, "darling-userns/bin/darling"), "", {
			mode: 0o755,
		});
		await writeFile(join(app, "darling-userns/.x86sim-complete"), "abc123\n");
		for (const name of ["cli", "host", "linux", "tools"]) {
			await mkdir(join(app, name), { recursive: true });
			await symlink(join(app, name), join(root, name));
		}

		const options = { appDir: app, data: root, cache: "/cache" };
		expect(resolveToolCommand("x86sim", [], options).command).toMatch(
			/\.AppImage$/,
		);
		await symlink(join(app, "darling-userns"), join(root, "darling-prefix"));
		const cli = resolveToolCommand("x86sim", ["help"], options);
		expect(cli.command).toBe(join(binDir, "x86sim"));
		expect(cli.args).toEqual(["help"]);
		expect(cli.env.X86SIM_ROOT).toBe(root);
		expect(cli.env.X86SIM_SCRATCH).toBe("/cache");
		expect(cli.env.X86SIM_APP).toBe(app);
		expect(cli.env.X86SIM_DARLING_ID).toBe("abc123");
		expect(cli.env.A64_PREFIX_HEAL).toBe("0");

		const mcp = resolveToolCommand("mcp", [], options);
		expect(mcp.command).toBe(join(binDir, "x86sim-mcp"));
		expect(mcp.args).toEqual([]);

		const ctl = resolveToolCommand("ctl", ["idle", "hold", "p-1"], options);
		expect(ctl.command).toBe(join(binDir, "x86sim-ctl"));
		expect(ctl.env.X86SIM_IDLE_FREEZE).toBe(
			process.env.X86SIM_IDLE_FREEZE ?? "free",
		);
	} finally {
		await rm(dir, { recursive: true, force: true });
	}
});

test("resolveToolCommand falls back to AppImage before payload extraction", () => {
	const resolved = resolveToolCommand("aot", ["sim", "status"], {
		appDir: "/nonexistent/simyard/app",
	});
	expect(resolved.command).toMatch(/\.AppImage$/);
	expect(resolved.args).toEqual(["aot", "sim", "status"]);
	// AppRun has no x86sim-ctl entry: its shell starts the payload's binary with the arguments
	const ctl = resolveToolCommand("ctl", ["idle", "hold", "p-1"], {
		appDir: "/nonexistent/simyard/app",
	});
	expect(ctl.command).toMatch(/\.AppImage$/);
	expect(ctl.args.slice(0, 2)).toEqual(["shell", "-c"]);
	expect(ctl.args.slice(3)).toEqual(["x86sim-ctl", "idle", "hold", "p-1"]);
	expect(ctl.env.SHELL).toBe("/bin/sh");
});

test("parseRuntimeDir matches x86Sim naming", () => {
	expect(parseRuntimeDir("ios-27.2-24B8117-arm64")).toEqual({
		version: "27.2",
		build: "24B8117",
	});
	expect(parseRuntimeDir("tvos-27.2-24K150-arm64")).toBeUndefined();
});

test("a torn clone's boot gate message reaches the caller alone, naming simyard's command", () => {
	const why =
		"se841c81-1 cannot boot: it ran without waiting for sync calls before this host restarted, so its data may be torn.";
	expect(
		gateMessage(
			`pool: stopping device-a64-se841c81-2\nx86sim pool: ${why} Recreate pool se841c81: x86sim pool down --delete --force --pool se841c81\n`,
		),
	).toBe(`${why} Recreate pool se841c81: simyard pool rm se841c81`);
	expect(gateMessage("x86sim pool: no free phone")).toBeUndefined();
});

// A stand-in for `x86sim-ctl idle hold`: a Node one-liner.
const stub = (script: string) => ({
	command: process.execPath,
	args: ["-e", script],
	env: process.env,
});

test("a hold counts only once x86Sim says the phone runs", async () => {
	const release = await holdAwake(
		"phone",
		stub('console.log("ready"); process.stdin.resume()'),
	);
	release();
	await expect(
		holdAwake("phone", stub('console.error("frozen"); process.exit(23)')),
	).rejects.toThrow("Could not wake phone: frozen");
	await expect(
		holdAwake(
			"phone",
			stub('console.log("not ready: frozen"); process.stdin.resume()'),
		),
	).rejects.toThrow("Could not wake phone");
	await expect(holdAwake("phone", stub("process.exit(0)"))).rejects.toThrow(
		"ended without an answer",
	);
});

test("a launcher without the idle tool has nothing to hold", async () => {
	const release = await holdAwake(
		"phone",
		stub(
			`console.error('usage: x86sim-ctl <tool> (unknown tool "idle")'); process.exit(2)`,
		),
	);
	release();
});

import { mkdir, mkdtemp, rm, symlink, writeFile } from "node:fs/promises";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "vitest";
import {
	parseRuntimeDir,
	probeInputSocket,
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
});

test("parseRuntimeDir matches x86Sim naming", () => {
	expect(parseRuntimeDir("ios-27.2-24B8117-arm64")).toEqual({
		version: "27.2",
		build: "24B8117",
	});
	expect(parseRuntimeDir("tvos-27.2-24K150-arm64")).toBeUndefined();
});

test("probeInputSocket detects ready SimulatorHID without sim status sampling", async () => {
	const dir = await mkdtemp(join(tmpdir(), "simyard-hid-"));
	const sock = join(dir, "simhid.sock");
	let reply = "pong hid=1\n";
	const server = createServer((conn) => {
		conn.once("data", (data) => {
			if (data.toString().trim() === "ping") conn.write(reply);
		});
	});
	try {
		await new Promise<void>((r) => server.listen(sock, r));
		expect(await probeInputSocket(sock)).toBe("ready");
		reply = "pong hid=0\n";
		expect(await probeInputSocket(sock)).toBeUndefined();
	} finally {
		await new Promise<void>((r) => server.close(() => r()));
		await rm(dir, { recursive: true, force: true });
	}
});

import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "vitest";
import {
	defaultDeviceName,
	parseRuntimeDir,
	resolveToolCommand,
} from "./x86sim.ts";

test("resolveToolCommand runs unpacked binaries directly when .complete exists", async () => {
	const dir = await mkdtemp(join(tmpdir(), "simyard-x86sim-"));
	try {
		const binDir = join(dir, "tools/launcher/target/release");
		await mkdir(binDir, { recursive: true });
		await writeFile(join(dir, ".complete"), "");
		await writeFile(join(dir, "DARLING_ID"), "abc123\n");
		await writeFile(join(binDir, "x86sim"), "");
		await writeFile(join(binDir, "x86sim-mcp"), "");

		const cli = resolveToolCommand("x86sim", ["help"], {
			appDir: dir,
			data: "/data",
			cache: "/cache",
		});
		expect(cli.command).toBe(join(binDir, "x86sim"));
		expect(cli.args).toEqual(["help"]);
		expect(cli.env.X86SIM_ROOT).toBe("/data");
		expect(cli.env.X86SIM_SCRATCH).toBe("/cache");
		expect(cli.env.X86SIM_APP).toBe(dir);
		expect(cli.env.X86SIM_DARLING_ID).toBe("abc123");
		expect(cli.env.A64_PREFIX_HEAL).toBe("0");
		expect(cli.env.X86SIM_APP_AOT).toBe("0");

		const mcp = resolveToolCommand("mcp", [], {
			appDir: dir,
			data: "/data",
			cache: "/cache",
		});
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

test("defaultDeviceName and parseRuntimeDir match x86Sim naming", () => {
	expect(defaultDeviceName("device-a64")).toBe("Main device");
	expect(defaultDeviceName("device-a64-qa")).toBe("Device QA");
	expect(defaultDeviceName("device-a64-s6ea3141-1")).toBe("S6ea3141 1");
	expect(parseRuntimeDir("ios-27.2-24B8117-arm64")).toEqual({
		version: "27.2",
		build: "24B8117",
	});
	expect(parseRuntimeDir("tvos-27.2-24K150-arm64")).toBeUndefined();
});

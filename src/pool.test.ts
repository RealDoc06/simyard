import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "vitest";
import { poolName, readPoolLeases } from "./pool.ts";
import { defaultHome } from "./x86sim.ts";

test("keeps widget-free templates in the opt-out pool", () => {
	expect(poolName("iPhone 17 Pro", "24B8117", true, defaultHome)).toBe(
		"s6ea3141",
	);
	expect(poolName("iPhone 17 Pro", "24B8117", false, defaultHome)).not.toBe(
		"s6ea3141",
	);
});

test("gives each SIMYARD_HOME its own pool IDs", () => {
	const names = ["/home/a/sy/b", "/home/a/sy/c"].map((root) =>
		poolName("iPhone 17 Pro", "24B8117", false, root),
	);
	expect(
		new Set([
			...names,
			poolName("iPhone 17 Pro", "24B8117", false, defaultHome),
		]).size,
	).toBe(3);
	expect(names.every((n) => /^s[0-9a-f]{7}$/.test(n))).toBe(true);
});

test("readPoolLeases returns only active simyard leases with live holders", async () => {
	const dir = await mkdtemp(join(tmpdir(), "simyard-pool-"));
	try {
		const poolDir = join(dir, "pool");
		const varDir = join(dir, "var");
		await mkdir(poolDir, { recursive: true });
		await mkdir(join(varDir, "device-a64-s1111111-1"), { recursive: true });
		await writeFile(
			join(varDir, "device-a64-s1111111-1", "name"),
			"s1111111-1\n",
		);
		await writeFile(
			join(poolDir, "s1111111.json"),
			JSON.stringify({
				members: {
					"device-a64-s1111111-1": {
						id: "device-a64-s1111111-1",
						state: "leased",
						lease: {
							holder: "simyard:qa",
							holder_pid: 42,
							holder_start: 1000,
							expires: 2000,
						},
					},
					"device-a64-s1111111-2": {
						id: "device-a64-s1111111-2",
						state: "leased",
						lease: {
							holder: "simyard:expired",
							holder_pid: null,
							holder_start: null,
							expires: 900,
						},
					},
					"device-a64-s1111111-3": {
						id: "device-a64-s1111111-3",
						state: "leased",
						lease: {
							holder: "simyard:dead",
							holder_pid: 99,
							holder_start: 1000,
							expires: 2000,
						},
					},
					"device-a64-s1111111-4": {
						id: "device-a64-s1111111-4",
						state: "leased",
						lease: {
							holder: "other-tool",
							holder_pid: null,
							holder_start: null,
							expires: 2000,
						},
					},
					"device-a64-s1111111-5": {
						id: "device-a64-s1111111-5",
						state: "free",
						lease: null,
					},
				},
			}),
		);

		const found = await readPoolLeases(
			poolDir,
			varDir,
			["s1111111"],
			1000,
			async (pid) => (pid === 42 ? 1000 : undefined),
		);
		expect(found).toEqual([
			{ phone: "s1111111-1", pool: "s1111111", alias: "qa" },
		]);
	} finally {
		await rm(dir, { recursive: true, force: true });
	}
});

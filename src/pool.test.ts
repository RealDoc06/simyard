import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "vitest";
import {
	bootingAfterUp,
	poolName,
	readPoolLeases,
	refused,
	refusedAfterUp,
	upTo,
} from "./pool.ts";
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

test("a refused boot is explained with x86Sim's reasons, not with memory", () => {
	const memory = { cost_mb: 4436.5, mem_available_mb: 18513 };
	// the device cap is reached with 18 GB free: room_for is 0 here too
	expect(
		refused("iPhone 17 Pro", {
			...memory,
			limits: {
				can_boot: false,
				reasons: ["1 of 1 devices running (X86SIM_MAX_DEVICES): s-1"],
			},
		}).message,
	).toBe(
		"x86Sim is not booting another iPhone 17 Pro now: 1 of 1 devices running (X86SIM_MAX_DEVICES): s-1.",
	);
	expect(refused("iPhone 17 Pro", memory).message).toMatch(
		/^No room to boot another iPhone 17 Pro\. x86Sim estimates 4437 MB/,
	);
});

test("a take boots one stopped phone, not the whole pool", () => {
	const member = (n: number, state: string, ready: boolean) => ({
		phone: `s32191e9-${n}`,
		state,
		ready,
	});
	// Two stopped phones: the first one only.
	expect(upTo([member(1, "free", false), member(2, "free", false)])).toBe(1);
	// The first is leased and running: up to the second, which is the only one that boots.
	expect(
		upTo([
			member(1, "leased", true),
			member(2, "free", false),
			member(3, "free", false),
		]),
	).toBe(2);
	// Every phone leased: a new clone.
	expect(upTo([member(1, "leased", true), member(2, "leased", true)])).toBe(3);
	expect(upTo([])).toBe(1);
});

test("a take after `pool up` waits for a phone being reset instead of refusing", () => {
	// A racing take found its only phone stopped under a dead taker's lease: `up` booted nothing more (the room
	// rule), and the pool is resetting that phone, so it is free soon.
	const after = {
		free: 0,
		room_for: 0,
		cost_mb: 4083,
		mem_available_mb: 4108,
		members: [{ phone: "s41120f3-1", state: "resetting", ready: false }],
	};
	expect(refusedAfterUp("iPhone 17 Pro", after)).toBeUndefined();
	// Every phone held by someone and no room: refused, with the reason.
	expect(
		refusedAfterUp("iPhone 17 Pro", {
			...after,
			members: [{ phone: "s41120f3-1", state: "leased", ready: true }],
		})?.message,
	).toMatch(/^No room to boot another iPhone 17 Pro/);
});

test("a take waits on a phone `pool up` gave up on at its Home deadline, and on nothing else", () => {
	const failed = (stderr: string) =>
		new Error(`x86sim pool up 1 --pool s48af7e9 --json failed: ${stderr}`);
	expect(
		bootingAfterUp(
			"s48af7e9",
			failed(
				"pool: booting s48af7e9-1\nx86sim pool: device-a64-s48af7e9-1: no home screen after 900 s",
			),
		),
	).toBe("s48af7e9-1");
	// The template's first boot: no member to wait on.
	expect(
		bootingAfterUp(
			"s48af7e9",
			failed(
				"x86sim pool: device-a64-s48af7e9-template: no home screen after 1200 s",
			),
		),
	).toBeUndefined();
	// Another pool's phone, or any other failure, throws at once.
	expect(
		bootingAfterUp(
			"s48af7e9",
			failed("x86sim pool: device-a64-s1111111-1: no home screen after 900 s"),
		),
	).toBeUndefined();
	expect(
		bootingAfterUp("s48af7e9", failed("x86sim pool: not enough memory")),
	).toBeUndefined();
});

import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "vitest";
import {
	afterFailedTake,
	bootingAfterUp,
	leaseEnded,
	liveLease,
	poolName,
	readPoolLeases,
	refused,
	refusedAfterUp,
	stoppedAt,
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

test("actions reach only active simyard leases with live holders", async () => {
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
							taken: 500,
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
			{
				phone: "s1111111-1",
				pool: "s1111111",
				alias: "qa",
				member: "device-a64-s1111111-1",
				taken: 500,
			},
		]);
		// an action resolves only to a live lease: by alias or phone name, or the only one without a name
		expect(liveLease(found, "qa").phone).toBe("s1111111-1");
		expect(liveLease(found).phone).toBe("s1111111-1");
		for (const ended of ["expired", "dead", "s1111111-2", "s1111111-5"])
			expect(() => liveLease(found, ended)).toThrow(
				`No live lease for ${ended}: it ended or never existed.`,
			);
	} finally {
		await rm(dir, { recursive: true, force: true });
	}
});

test("a recording ends when the lease it was started under does", async () => {
	const dir = await mkdtemp(join(tmpdir(), "simyard-pool-"));
	const member = "device-a64-s1111111-1";
	const recorded = { pool: "s1111111", member, taken: 500, alias: "qa" };
	const lease = { holder: "simyard:qa", taken: 500, expires: 2000 };
	const ended = async (pool: unknown, now = 1000) => {
		await writeFile(
			join(dir, "s1111111.json"),
			typeof pool === "string" ? pool : JSON.stringify(pool),
		);
		return leaseEnded(dir, recorded, now, async () => undefined);
	};
	const one = (m: object) => ({ members: { [member]: { id: member, ...m } } });
	try {
		expect(await ended(one({ state: "leased", lease }))).toBe(false);
		// expired, though under 0030 x86Sim keeps the lease while the recorder holds the phone
		expect(await ended(one({ state: "leased", lease }), 2000)).toBe(true);
		expect(await ended(one({ state: "free", lease: null }))).toBe(true);
		expect(await ended(one({ state: "resetting", lease: null }))).toBe(true);
		// the next take of the same phone, even under the same alias
		expect(
			await ended(one({ state: "leased", lease: { ...lease, taken: 1500 } })),
		).toBe(true);
		// a holder process that is gone (a gateway lease)
		expect(
			await ended(
				one({
					state: "leased",
					lease: { ...lease, holder_pid: 42, holder_start: 1 },
				}),
			),
		).toBe(true);
		expect(await ended({ members: {} })).toBe(true);
		// a pool file caught mid-write is read again, not taken as an end
		expect(await ended('{"members": {')).toBe(false);
		await rm(join(dir, "s1111111.json"));
		expect(await leaseEnded(dir, recorded, 1000)).toBe(true);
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

test("a take that `pool up` could not boot for says the limit `up` named, not that no phone is free", () => {
	// Pass three on the lab: `up 4` stopped at the load limit (exit 0, nothing booted), and the status read just
	// after it found the load under the limit again, so only `up`'s own words say why no phone is free.
	const stderr =
		"pool: stopping at 0 of 4 devices: host limit reached: load 33.8, a boot needs it under 32.0 (X86SIM_MAX_LOAD=2x, 16 CPUs)\n";
	const stopped = stoppedAt(stderr);
	expect(stopped).toBe(
		"load 33.8, a boot needs it under 32.0 (X86SIM_MAX_LOAD=2x, 16 CPUs)",
	);
	const after = {
		free: 0,
		room_for: 2,
		cost_mb: 3398,
		mem_available_mb: 9723,
		members: [
			{ phone: "se841c81-1", state: "leased", ready: true },
			{ phone: "se841c81-4", state: "free", ready: false },
		],
		limits: { can_boot: true, reasons: [] },
	};
	expect(refusedAfterUp("iPhone 17 Pro", after, stopped)?.message).toBe(
		"x86Sim is not booting another iPhone 17 Pro now: load 33.8, a boot needs it under 32.0 (X86SIM_MAX_LOAD=2x, 16 CPUs).",
	);
	// A phone free after all (another take released one meanwhile): the take goes on.
	expect(
		refusedAfterUp("iPhone 17 Pro", { ...after, free: 1 }, stopped),
	).toBeUndefined();
	// The memory `up` keeps free is named the same way; an `up` that booted everything says nothing.
	expect(
		stoppedAt(
			"pool: booting se841c81-2 (9000 MB available, ~3398 MB per device)\npool: stopping at 1 of 3 devices: 5000 MB available, one more needs ~3398 MB and 3072 MB stay free (--reserve-mb / --force)\n",
		),
	).toMatch(/^5000 MB available, one more needs/);
	expect(stoppedAt("pool: se841c81-2: at its home screen\n")).toBeUndefined();
});

test("a take whose wait for a reset ran out boots the phone `up` must make, once", () => {
	const pool = (
		free: number,
		members: {
			phone: string;
			state: string;
			ready: boolean;
			note?: string;
		}[],
	) => ({ free, room_for: 3, cost_mb: 3398, mem_available_mb: 12000, members });
	// The take saw its only phone being reset, so it skipped `up` and waited on the reset...
	const first = pool(0, [
		{ phone: "se841c81-1", state: "resetting", ready: false },
	]);
	expect(upTo(first.members)).toBe(2);
	// ...whose worker died: x86Sim erased the phone (missing: free, not ready) and the wait ran out.
	const erased = pool(0, [
		{ phone: "se841c81-1", state: "free", ready: false },
	]);
	expect(afterFailedTake(erased)).toEqual({ up: 1 });
	// Dirty (free, not ready) next to a held phone: `up` rebuilds that slot; no new clone on a tight disk.
	const dirty = pool(0, [
		{ phone: "se841c81-1", state: "free", ready: false },
		{ phone: "se841c81-2", state: "leased", ready: true },
	]);
	expect(afterFailedTake(dirty)).toEqual({ up: 1 });
	// ...but a viewer still used it, so `up` left it and said so: only now the new clone.
	const inUse = "its last reset did not finish; in use: erased once it is not";
	const watched = pool(0, [
		{ phone: "se841c81-1", state: "free", ready: false, note: inUse },
		{ phone: "se841c81-2", state: "leased", ready: true },
	]);
	expect(afterFailedTake(watched)).toEqual({ up: 3 });
	// A stopped phone next to the one in use is booted rather than a new clone.
	expect(
		afterFailedTake(
			pool(0, [
				{ phone: "se841c81-1", state: "free", ready: false, note: inUse },
				{ phone: "se841c81-2", state: "free", ready: false },
				{ phone: "se841c81-3", state: "leased", ready: true },
			]),
		),
	).toEqual({ up: 2 });
	// A phone free meanwhile: take again, no `up`.
	expect(
		afterFailedTake(
			pool(1, [{ phone: "se841c81-1", state: "free", ready: true }]),
		),
	).toEqual({});
	// Every phone held or still being reset: nothing to boot, the take fails with its own error.
	expect(
		afterFailedTake(
			pool(0, [
				{ phone: "se841c81-1", state: "leased", ready: true },
				{ phone: "se841c81-2", state: "resetting", ready: false },
			]),
		),
	).toBeUndefined();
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

import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync } from "node:fs";
import { mkdir, readdir, readFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { z } from "zod";
import { compareVersions } from "./catalogue.ts";
import { trimPhoneLogs } from "./logstore.ts";
import {
	cache,
	checkPoolPath,
	data,
	defaultHome,
	finishRecording,
	home,
	installedRuntimes,
	mountRuntime,
	poolNames,
	run,
	runOutput,
} from "./x86sim.ts";

const Status = z.object({
	free: z.number(),
	// x86Sim's room check: how many more devices fit, one device's estimated cost, memory available now
	room_for: z.number(),
	cost_mb: z.number(),
	mem_available_mb: z.number(),
	// `ready`: booted, at its home screen and answering. A free phone that is not ready is off, still booting,
	// missing, or dirty (0034: its last reset did not finish; status shows it only as free and not ready). `up`
	// erases and clones a dirty or missing one, unless someone still uses it: then `note` says "in use".
	members: z.array(
		z.object({
			phone: z.string(),
			state: z.string(),
			ready: z.boolean(),
			note: z.string().optional(),
		}),
	),
	// x86Sim's host limits (running devices, free memory, load): whether a boot would be let through now
	limits: z
		.object({ can_boot: z.boolean(), reasons: z.array(z.string()) })
		.nullish(),
});
const PoolFile = z.object({
	members: z.record(
		z.string(),
		z.object({
			id: z.string().regex(/^device-a64-[A-Za-z0-9_-]+$/),
			state: z.string(),
			lease: z
				.object({
					holder: z.string(),
					holder_pid: z.int().positive().nullable().optional(),
					holder_start: z.int().nonnegative().nullable().optional(),
					// when the take made it: tells this lease from a later one on the same member
					taken: z.number().optional(),
					expires: z.number(),
				})
				.nullable()
				.optional(),
		}),
	),
});
const Taken = z.object({ phone: z.string(), expires: z.number() });
// The lease a recording was started under, kept in its state file (record.ts) so it can end with that lease.
export const RecordedLease = z.object({
	pool: z.string(),
	member: z.string(),
	taken: z.number().optional(),
	alias: z.string(),
});
export type RecordedLease = z.infer<typeof RecordedLease>;
const Selector = z.object({
	model: z.string().default("iPhone 17 Pro"),
	runtime: z.string().optional(),
	phone: z.string().optional(),
});
type Options = z.input<typeof Selector>;
const leanHome = process.env.SIMYARD_LEAN === "1";

// Old templates have already lost their widget layout. Keep their pool IDs
// for the lean opt-out and use a fresh template for the default.
// x86Sim names each phone's frame ring and sockets in the user's shared run
// directory (/run/user/UID) after its device ID, so every SIMYARD_HOME on a
// machine needs its own pool IDs. The default home keeps the IDs it had.
export function poolName(
	model: string,
	build: string,
	lean = leanHome,
	root = home,
) {
	const key = lean ? [model, build] : [model, build, "widgets+wallpaper"];
	if (root !== defaultHome) key.push(root);
	// Leave room for x86Sim's "-template" suffix in the guest Metal socket path.
	return (
		"s" +
		createHash("sha256").update(JSON.stringify(key)).digest("hex").slice(0, 7)
	);
}

// x86Sim strips widgets when booting a phone with widgets disabled. Enable
// the features before the first boot so clones inherit the layout and profile.
async function configureTemplate(id: string, model: string, build: string) {
	const name = `${id}-template`;
	const dir = join(data, "var", `device-a64-${name}`);
	if (existsSync(join(dir, ".home-reached"))) return;
	if (!existsSync(join(dir, "runtime")))
		await run("x86sim", [
			"device",
			"create",
			"--model",
			model,
			"--ios",
			build,
			name,
		]);
	for (const feature of ["widgets", "wallpaper"])
		await run("aot", ["--device", dir, "features", "set", feature, "on"]);
}

// One first boot of a pool template at a time for this user, across every SIMYARD_HOME. A first boot translates
// the runtime and must reach the Home screen within x86Sim's fixed 1200 s; two at once on a 16-core host missed it.
const firstBootLock = join(
	process.env.XDG_RUNTIME_DIR || tmpdir(),
	"simyard-first-boot.lock",
);

// `up` and `take` can boot phones, so they run in their own scope (see `run`). An `up` whose template has not
// reached its Home screen yet waits for the first-boot lock.
async function pool(name: string, ...args: string[]) {
	return (await poolOutput(name, ...args)).stdout;
}
async function poolOutput(name: string, ...args: string[]) {
	const firstBoot =
		args[0] === "up" &&
		!existsSync(
			join(data, "var", `device-a64-${name}-template`, ".home-reached"),
		);
	return runOutput("x86sim", ["pool", ...args, "--pool", name, "--json"], {
		ownScope: args[0] === "up" || args[0] === "take",
		...(firstBoot && { lock: firstBootLock }),
	});
}
async function status(name: string) {
	return Status.parse(JSON.parse(await pool(name, "status")));
}
// The phones of pool `name` that are leased or being reset, in x86Sim's view (it reaps expired leases first).
export async function busyPhones(name: string) {
	return (await status(name)).members
		.filter((m) => m.state !== "free")
		.map((m) => m.phone);
}

// Why no further device can be booted: x86Sim's own reasons when it gives them (its device cap, the host's load,
// memory), else its memory estimate. room_for is 0 for a reached device cap too, with memory to spare.
export function refused(
	model: string,
	state: Pick<
		z.infer<typeof Status>,
		"cost_mb" | "mem_available_mb" | "limits"
	>,
) {
	return new Error(
		state.limits?.can_boot === false && state.limits.reasons.length
			? `x86Sim is not booting another ${model} now: ${state.limits.reasons.join("; ")}.`
			: `No room to boot another ${model}. x86Sim estimates ${Math.round(state.cost_mb)} MB per device and reports ${Math.round(state.mem_available_mb)} MB available. Release and stop another phone first.`,
	);
}

// Start time of a Linux process (clock ticks since boot), undefined if gone or zombie.
async function procStartTime(pid: number): Promise<number | undefined> {
	const stat = await readFile(`/proc/${pid}/stat`, "utf8").catch(() => "");
	if (!stat) return undefined;
	const fields = stat.slice(stat.lastIndexOf(")") + 2).split(" ");
	if (fields[0] === "Z" || fields[0] === "X") return undefined;
	const start = Number(fields[19]);
	return Number.isFinite(start) ? start : undefined;
}

// The member's lease when simyard holds it right now, as x86Sim's reap sees it: a simyard holder, not past its
// expiry, and its holder process (when it names one) still the one that took it.
async function simyardLease(
	member: z.infer<typeof PoolFile>["members"][string],
	nowSec: number,
	checkPid: (pid: number) => Promise<number | undefined>,
) {
	const lease = member.lease;
	if (
		member.state !== "leased" ||
		!lease ||
		!lease.holder.startsWith("simyard:") ||
		nowSec >= lease.expires
	)
		return undefined;
	if (lease.holder_pid != null) {
		const start = await checkPid(lease.holder_pid);
		if (
			start === undefined ||
			(lease.holder_start != null && start !== lease.holder_start)
		)
			return undefined;
	}
	return lease;
}

// Whether the lease a recording was started under has ended: its pool or member is gone, the member is free,
// leased to a later take (another `taken` stamp), past its expiry or held by a process that ended. Expiry is read
// from the lease, not from a reap: under 0030 the recorder's own hold keeps x86Sim from reaping an expired lease
// while it records. A pool file caught mid-write says nothing; the watcher reads it again.
export async function leaseEnded(
	dir: string,
	lease: RecordedLease,
	nowSec = Math.floor(Date.now() / 1000),
	checkPid: (pid: number) => Promise<number | undefined> = procStartTime,
) {
	const raw = await readFile(join(dir, `${lease.pool}.json`), "utf8").catch(
		() => undefined,
	);
	if (raw === undefined) return true;
	let json: unknown;
	try {
		json = JSON.parse(raw);
	} catch {
		return false;
	}
	const parsed = PoolFile.safeParse(json);
	if (!parsed.success) return false;
	const member = Object.values(parsed.data.members).find(
		(m) => m.id === lease.member,
	);
	const held = member && (await simyardLease(member, nowSec, checkPid));
	return (
		!held ||
		held.taken !== lease.taken ||
		held.holder !== `simyard:${lease.alias}`
	);
}

// Reads active simyard leases straight from var/pool/<pool>.json instead of spawning `x86sim pool status`
// for every pool on each command. Matches pool.rs expiry and holder-PID validity checks.
export async function readPoolLeases(
	poolDir: string,
	varDir: string,
	names: readonly string[],
	nowSec = Math.floor(Date.now() / 1000),
	checkPid: (pid: number) => Promise<number | undefined> = procStartTime,
) {
	const lists = await Promise.all(
		names.map(async (name) => {
			const raw = await readFile(join(poolDir, `${name}.json`), "utf8").catch(
				() => "",
			);
			if (!raw) return [];
			const parsed = PoolFile.safeParse(JSON.parse(raw));
			if (!parsed.success) return [];
			const active: {
				phone: string;
				pool: string;
				alias: string;
				member: string;
				taken: number | undefined;
			}[] = [];
			for (const member of Object.values(parsed.data.members)) {
				const lease = await simyardLease(member, nowSec, checkPid);
				if (!lease) continue;
				const nameText = await readFile(
					join(varDir, member.id, "name"),
					"utf8",
				).catch(() => "");
				// x86Sim can derive the display name for devices without a name file.
				const unnamed = member.id
					.slice("device-a64-".length)
					.replace(/^[-]+/, "")
					.replace(/[-_]/g, " ")
					.trim();
				active.push({
					phone:
						nameText.trim() ||
						(unnamed.length === 0
							? "Main device"
							: unnamed.length <= 2
								? `Device ${unnamed.toUpperCase()}`
								: unnamed.charAt(0).toUpperCase() + unnamed.slice(1)),
					pool: name,
					alias: lease.holder.slice("simyard:".length),
					member: member.id,
					taken: lease.taken,
				});
			}
			return active;
		}),
	);
	return lists.flat();
}

export const poolDir = join(data, "var", "pool");
async function leases() {
	const names = await poolNames();
	if (!names.length) return [];
	return readPoolLeases(poolDir, join(data, "var"), names);
}

export function choosePhone<
	T extends { phone: string; alias?: string | undefined },
>(members: T[], name?: string) {
	const matches = name
		? members.filter((m) => m.phone === name || m.alias === name)
		: members;
	if (matches.length !== 1 || !matches[0])
		throw new Error(
			matches.length
				? "Several phones are taken. Specify --phone NAME."
				: name
					? `No lease for ${name}.`
					: "No phone is taken. Run simyard take.",
		);
	return matches[0];
}
// The live lease an action is for: named by its alias or phone name, or the only one when no name is given. A
// phone without a simyard lease right now (released, expired, reaped, never taken, or someone else's x86Sim
// lease) is refused. Callers that share the user's account are trusted: an alias is a name anyone may use.
export function liveLease<
	T extends { phone: string; alias?: string | undefined },
>(taken: T[], name?: string) {
	if (name && !taken.some((m) => m.phone === name || m.alias === name))
		throw new Error(
			`No live lease for ${name}: it ended or never existed. Take a phone with simyard take.`,
		);
	return choosePhone(taken, name);
}
// The phone every device action acts on (see liveLease). The check pairs with x86Sim's own (0034 `closed()`,
// which refuses a phone being reset or left dirty): this one refuses a command that starts after its lease ended,
// x86Sim's refuses one that raced the end once the reset has begun.
export async function phoneName(name?: string) {
	return liveLease(await leases(), name).phone;
}
// The live lease itself (see liveLease): record_start keeps it with the recording.
export async function leaseOf(name?: string) {
	return liveLease(await leases(), name);
}
// The phone of a recording whose lease ended (its watcher in record.ts stopped it), by the phone or alias it was
// started under; with no name, the only such recording. record_stop hands its file to a caller whose lease is gone.
export async function endedRecording(name?: string) {
	const dir = join(home, "recordings");
	const ended: string[] = [];
	for (const file of await readdir(dir).catch(() => [])) {
		if (!file.endsWith(".json")) continue;
		const phone = file.slice(0, -".json".length);
		const state = z
			.object({ lease: RecordedLease })
			.safeParse(
				JSON.parse(await readFile(join(dir, file), "utf8").catch(() => "{}")),
			);
		if (
			state.success &&
			(!name || name === phone || name === state.data.lease.alias) &&
			(await leaseEnded(poolDir, state.data.lease))
		)
			ended.push(phone);
	}
	return ended.length === 1 ? ended[0] : undefined;
}
// Any phone by its alias or x86Sim name, leased or not: only for read-only listing (ls --phone).
export async function namedPhone(name: string) {
	return (await leases()).find((m) => m.alias === name)?.phone ?? name;
}
export async function release(name?: string) {
	const selected = choosePhone(await leases(), name);
	await finishRecording(selected.phone);
	await pool(selected.pool, "release", selected.phone);
	// The lease's os_log entries are of no use to the next one; a phone that is never deleted would keep growing.
	await trimPhoneLogs(selected.phone).catch(() => 0);
	return { phone: selected.phone, released: true };
}

// How long a take waits for others, in seconds: for the lock below (another take, which may be booting a phone;
// x86Sim gives a boot 1200 s) and, with what is left of it, for a released phone's reset.
const takeWait = 1200;
// What a reset is given at most. It has taken 110 s on a busy host (its apps are uninstalled).
const resetWait = 300;
// flock's exit code when the lock was not free in time; any other failure is the take's own.
const lockBusy = 75;

// Serialize provision-and-take. Upstream locks the lease itself, but template creation spans multiple commands.
export async function take(options: Options) {
	const dir = join(home, "pool");
	await mkdir(dir, { recursive: true });
	const deadline = Date.now() + takeWait * 1000;
	const { stdout } = await promisify(execFile)("flock", [
		"--close",
		"--timeout",
		String(takeWait),
		"--conflict-exit-code",
		String(lockBusy),
		join(dir, "take.lock"),
		process.execPath,
		fileURLToPath(import.meta.url),
		JSON.stringify(options),
		String(deadline),
	]).catch((error: unknown) => {
		if (error instanceof Error && "code" in error && error.code === lockBusy)
			throw new Error(
				`Another take has been working on this pool for ${takeWait} s. Try again.`,
			);
		throw error;
	});
	return Taken.parse(JSON.parse(stdout));
}
// How many of the pool's phones `pool up` has to cover for a take to find one free phone booted, and no more.
// `up N` boots every stopped phone among `<pool>-1` to `<pool>-N`, one after the other, and waits for each, so
// asking for the whole pool makes a take from a stopped pool of three wait for three boots. This is the lowest
// number among the free phones that are not ready (stopped, or dirty or missing, which `up` makes again in place),
// or one past the last phone (a new clone) only when none is: a new clone next to a slot `up` rebuilds anyway costs
// a phone's disk for nothing. A dirty one that `up` said it left because someone uses it is not aimed at.
export function upTo(members: z.infer<typeof Status>["members"]) {
	const waiting = members
		.filter(
			(m) => m.state === "free" && !m.ready && !m.note?.includes("in use"),
		)
		.map((m) => Number(m.phone.slice(m.phone.lastIndexOf("-") + 1)));
	return waiting.length ? Math.min(...waiting) : members.length + 1;
}

// A phone being reset (a lease that just ended) is free soon: a take waits for it instead of booting or refusing.
const resetting = (state: z.infer<typeof Status>) =>
	state.members.some((m) => m.state === "resetting");

// What a take does once its `x86sim pool take` failed or its wait ran out, from the pool's status read then; at
// most once, within the take's first deadline. A take that first saw a phone being reset skipped `up`; if that
// reset's worker died, x86Sim erased the phone, and only `up` makes it again. A free phone now: take again. A
// member `up` must boot (stopped, missing or dirty; upTo picks the slot): `up` that many, then take again.
// Otherwise undefined: the take fails with its own error.
export function afterFailedTake(state: z.infer<typeof Status>) {
	if (state.free) return {};
	if (state.members.some((m) => m.state === "free" && !m.ready))
		return { up: upTo(state.members) };
	return undefined;
}

// The limit `pool up` stopped at, from what it said on stderr ("pool: stopping at 0 of 4 devices: host limit
// reached: load 33.8, ..."; or the memory it keeps free), else undefined. `up` exits 0 when it stops there.
export function stoppedAt(stderr: string) {
	return /^pool: stopping at \d+ of \d+ devices: (?:host limit reached: )?(.+)$/m.exec(
		stderr,
	)?.[1];
}

// After `pool up`, which stops at a host limit without failing: why the take cannot go on when no phone is free
// or being reset and no more can boot (the take would only say no device is free), else undefined. `stopped` is
// the limit `up` itself named (stoppedAt): the status read after it may no longer show it (a load just under the
// limit again), so it comes first.
export function refusedAfterUp(
	model: string,
	after: z.infer<typeof Status>,
	stopped?: string,
) {
	if (after.free || resetting(after)) return undefined;
	if (stopped)
		return new Error(`x86Sim is not booting another ${model} now: ${stopped}.`);
	if (!after.room_for || after.limits?.can_boot === false)
		return refused(model, after);
	return undefined;
}

// `pool up` gives a member 900 s to reach its Home screen, then fails but leaves it booting. Erased first boots have
// taken 390 to 839 s on a loaded host, so one that runs a little over is still worth waiting for. Returns that
// phone when `error` is this failure for a member of pool `id`, else undefined (any other failure is final).
export function bootingAfterUp(id: string, error: unknown) {
	const message = error instanceof Error ? error.message : String(error);
	return new RegExp(
		`device-a64-(${id}-\\d+): no home screen after \\d+ s`,
	).exec(message)?.[1];
}

// Waits until `phone` of pool `id` is ready (at its Home screen, the readiness `pool up` waits for) or `deadline`.
async function waitReady(id: string, phone: string, deadline: number) {
	while (Date.now() < deadline) {
		if ((await status(id)).members.some((m) => m.phone === phone && m.ready))
			return;
		await delay(5000);
	}
	throw new Error(
		`Phone ${phone} is still booting: it has not reached its Home screen before the take's deadline. Its boot log: ${join(cache, `launcher-boot-device-a64-${phone}.log`)}`,
	);
}

// `deadline` (ms since the epoch) is when the take that started this gives up waiting for others.
async function acquire(options: Options, deadline: number) {
	const { model, runtime, phone } = Selector.parse(options);
	const runtimes = (await installedRuntimes()).sort(
		(a, b) =>
			compareVersions(b.version, a.version) ||
			b.build.localeCompare(a.build, "en", { numeric: true }),
	);
	const rt = runtime
		? runtimes.find((r) => r.version === runtime || r.build === runtime)
		: runtimes[0];
	if (!rt)
		throw new Error(
			`No installed runtime${runtime ? ` matching ${runtime}` : ""}.`,
		);
	if (
		phone &&
		(await leases()).some((m) => m.alias === phone || m.phone === phone)
	)
		throw new Error(`Phone ${phone} is already taken`);
	await mountRuntime(rt.version, rt.build);
	const id = poolName(model, rt.build);
	checkPoolPath(id);
	// `up` to `n` phones (upTo), then the pool as it is after it, or why no phone can boot.
	const boot = async (n: number) => {
		if (!leanHome) await configureTemplate(id, model, rt.build);
		const up = await poolOutput(
			id,
			"up",
			String(n),
			"--model",
			model,
			"--os",
			rt.build,
		).catch(async (error: unknown) => {
			const booting = bootingAfterUp(id, error);
			if (!booting) throw error;
			await waitReady(id, booting, deadline);
		});
		const after = await status(id);
		const no = refusedAfterUp(
			model,
			after,
			up ? stoppedAt(up.stderr) : undefined,
		);
		if (no) throw no;
		return after;
	};
	const takeNow = (state: z.infer<typeof Status>) =>
		pool(
			id,
			"take",
			"--holder",
			phone ? `simyard:${phone}` : "simyard:",
			"--wait",
			// A released phone that is being reset is waited for, within what the lock left of the deadline.
			resetting(state)
				? String(
						Math.min(
							resetWait,
							Math.max(0, Math.round((deadline - Date.now()) / 1000)),
						),
					)
				: "0",
		);
	const state = await status(id);
	let ready = state;
	if (!state.free && !resetting(state)) {
		const leased = state.members.filter((m) => m.state === "leased").length;
		// x86Sim creates the new clone before its boot-time memory check. Use
		// its reported room before growing the pool or preparing a template.
		if (!state.room_for && leased === state.members.length)
			throw refused(model, state);
		ready = await boot(upTo(state.members));
	}
	const out = await takeNow(ready).catch(async (error: unknown) => {
		if (Date.now() >= deadline) throw error;
		const now = await status(id);
		const next = afterFailedTake(now);
		if (!next) throw error;
		return takeNow(next.up === undefined ? now : await boot(next.up));
	});
	const taken = Taken.parse(JSON.parse(out));
	try {
		await finishRecording(taken.phone);
		return taken;
	} catch (error) {
		await pool(id, "release", taken.phone);
		throw error;
	}
}
if (import.meta.main) {
	try {
		console.log(
			JSON.stringify(
				await acquire(
					Selector.parse(JSON.parse(process.argv[2] ?? "{}")),
					Number(process.argv[3]) || Date.now() + resetWait * 1000,
				),
			),
		);
	} catch (error) {
		console.error(error instanceof Error ? error.message : error);
		process.exitCode = 1;
	}
}

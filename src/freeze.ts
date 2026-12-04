// Cgroup v2 freezer for unwatched phones. Freezes a phone's systemd scope (`x86sim-*.scope`) so an idle
// phone uses 0 CPU and renders 0 frames without altering visual fidelity, and thaws it in <1 ms on demand.
import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import {
	mkdir,
	open,
	readdir,
	readFile,
	realpath,
	writeFile,
} from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";

const home =
	process.env.SIMYARD_HOME ?? join(homedir(), ".local/share/simyard");
const data = join(home, "x86sim", "data");
const freezeDir = join(home, "freeze");
const DEFAULT_IDLE_FREEZE_MS = 15_000;
const RING_WANT_NS_OFFSET = 48;

export type PhoneScope = {
	phone: string;
	deviceDir: string;
	stateDir: string;
	cgroupDir: string;
	freezeFile: string;
	eventsFile: string;
	reclaimFile: string;
	swapMaxFile: string;
	ringPath: string | undefined;
	hostServicePids: number[];
};

// Pure validator: only allow freezing per-phone systemd scopes inside x86sim.slice.
export function isSafePhoneCgroup(relPath: string): boolean {
	return (
		relPath.includes("/x86sim.slice/") &&
		relPath.endsWith(".scope") &&
		!relPath.includes("..")
	);
}

// Parses the 64-bit little-endian `want_ns` deadline at byte 48 of a simfb v3 ring header.
export function isRingDeadlineActive(
	header: Uint8Array,
	nowNs = BigInt(Date.now()) * 1_000_000n,
): boolean {
	if (header.byteLength < RING_WANT_NS_OFFSET + 8) return false;
	const view = new DataView(
		header.buffer,
		header.byteOffset,
		header.byteLength,
	);
	const magic = view.getUint32(0, true);
	const version = view.getUint32(4, true);
	// "SFBR" little-endian is 0x52424653; want_ns was added in ring version 3.
	if (magic !== 0x52424653 || version < 3) return false;
	const wantNs = view.getBigUint64(RING_WANT_NS_OFFSET, true);
	return wantNs > nowNs;
}

async function isRingWatched(ringPath: string | undefined): Promise<boolean> {
	if (!ringPath || !existsSync(ringPath)) return false;
	try {
		const fh = await open(ringPath, "r");
		try {
			const buf = Buffer.alloc(64);
			const { bytesRead } = await fh.read(buf, 0, 64, 0);
			return isRingDeadlineActive(buf.subarray(0, bytesRead));
		} finally {
			await fh.close();
		}
	} catch {
		return false;
	}
}

export function isRecordingActive(phone: string): boolean {
	return existsSync(join(home, "recordings", `${phone}.json`));
}

export function idleFreezeMs(): number {
	const raw = process.env.SIMYARD_IDLE_FREEZE_MS;
	if (raw === undefined || raw === "") return DEFAULT_IDLE_FREEZE_MS;
	const parsed = Number(raw);
	return Number.isFinite(parsed) && parsed >= 0
		? parsed
		: DEFAULT_IDLE_FREEZE_MS;
}

export function freezeEnabled(): boolean {
	return process.env.SIMYARD_FREEZE !== "0";
}

async function resolveDeviceDir(phone: string): Promise<string | undefined> {
	const varDir = join(data, "var");
	const direct = join(
		varDir,
		phone.startsWith("device-a64") ? phone : `device-a64-${phone}`,
	);
	if (existsSync(join(direct, "sim.env"))) return direct;
	const entries = await readdir(varDir).catch(() => []);
	for (const entry of entries) {
		if (!entry.startsWith("device-a64")) continue;
		const dir = join(varDir, entry);
		const name = (
			await readFile(join(dir, "name"), "utf8").catch(() => "")
		).trim();
		if (name === phone || entry === phone) return dir;
	}
	return undefined;
}

async function readHostServicePids(stateDir: string): Promise<number[]> {
	const pids: number[] = [];
	for (const svc of ["jetsam", "simaudio", "mdns"]) {
		const raw = (
			await readFile(join(stateDir, `${svc}.pid`), "utf8").catch(() => "")
		).trim();
		const pid = Number(raw);
		if (!Number.isInteger(pid) || pid <= 1) continue;
		const comm = (
			await readFile(`/proc/${pid}/comm`, "utf8").catch(() => "")
		).trim();
		if (comm === "x86sim-ctl") pids.push(pid);
	}
	return pids;
}

// Locates the cgroup v2 scope and per-phone host service PIDs for a running phone.
export async function findPhoneScope(
	phone: string,
): Promise<PhoneScope | undefined> {
	const deviceDir = await resolveDeviceDir(phone);
	if (!deviceDir) return undefined;
	const realDevDir = await realpath(deviceDir).catch(() => deviceDir);
	const folder = deviceDir.slice(deviceDir.lastIndexOf("/") + 1);
	const sfx = folder.startsWith("device-a64")
		? folder.slice("device-a64".length)
		: `-${folder}`;
	const stateDir = join(data, "var", `run-a64${sfx}`);

	const markers = [
		`/Volumes/SystemRoot${deviceDir}/data/var/run/launchd_bootstrap.plist`,
		...(realDevDir !== deviceDir
			? [
					`/Volumes/SystemRoot${realDevDir}/data/var/run/launchd_bootstrap.plist`,
				]
			: []),
	];

	const procEntries = await readdir("/proc").catch(() => []);
	const pids = procEntries.filter((e) => /^\d+$/.test(e)).map(Number);
	let launchdPid: number | undefined;
	const ppidMap = new Map<number, { ppid: number; comm: string }>();

	await Promise.all(
		pids.map(async (pid) => {
			const stat = await readFile(`/proc/${pid}/stat`, "utf8").catch(() => "");
			if (!stat) return;
			const openIdx = stat.indexOf("(");
			const closeIdx = stat.lastIndexOf(")");
			if (openIdx < 0 || closeIdx <= openIdx) return;
			const comm = stat.slice(openIdx + 1, closeIdx);
			const ppid = Number(stat.slice(closeIdx + 2).split(" ")[1] ?? 0);
			ppidMap.set(pid, { ppid, comm });
			if (comm === "launchd_sim") {
				const cmd = (
					await readFile(`/proc/${pid}/cmdline`, "utf8").catch(() => "")
				).replace(/\0/g, " ");
				if (markers.some((m) => cmd.includes(m))) launchdPid = pid;
			}
		}),
	);

	if (!launchdPid) return undefined;
	let darlingPid: number | undefined;
	let cur = ppidMap.get(launchdPid)?.ppid ?? 0;
	while (cur > 1) {
		const info = ppidMap.get(cur);
		if (!info) break;
		if (info.comm === "darlingserver") {
			darlingPid = cur;
			break;
		}
		cur = info.ppid;
	}
	if (!darlingPid) return undefined;

	const cgText = await readFile(`/proc/${darlingPid}/cgroup`, "utf8").catch(
		() => "",
	);
	const cgLine = cgText.split("\n").find((l) => l.startsWith("0::"));
	const relPath = cgLine?.slice(3).trim() ?? "";
	if (!isSafePhoneCgroup(relPath)) return undefined;

	const cgroupDir = join("/sys/fs/cgroup", relPath);
	const simEnv = await readFile(join(deviceDir, "sim.env"), "utf8").catch(
		() => "",
	);
	const ringEnv = simEnv
		.split("\n")
		.find((l) => l.startsWith("SIMFB_RING="))
		?.slice("SIMFB_RING=".length)
		.trim();
	const ringPath = ringEnv?.startsWith("/Volumes/SystemRoot")
		? ringEnv.slice("/Volumes/SystemRoot".length)
		: ringEnv;

	return {
		phone,
		deviceDir,
		stateDir,
		cgroupDir,
		freezeFile: join(cgroupDir, "cgroup.freeze"),
		eventsFile: join(cgroupDir, "cgroup.events"),
		reclaimFile: join(cgroupDir, "memory.reclaim"),
		swapMaxFile: join(cgroupDir, "memory.swap.max"),
		ringPath,
		hostServicePids: await readHostServicePids(stateDir),
	};
}

async function waitFrozenState(
	eventsFile: string,
	want: 0 | 1,
	timeoutMs = 250,
): Promise<boolean> {
	const deadline = Date.now() + timeoutMs;
	const target = `frozen ${want}`;
	while (Date.now() < deadline) {
		const text = await readFile(eventsFile, "utf8").catch(() => "");
		if (text.split("\n").some((l) => l.trim() === target)) return true;
		await delay(5);
	}
	return false;
}

function signalPids(pids: readonly number[], sig: "SIGSTOP" | "SIGCONT") {
	for (const pid of pids) {
		try {
			process.kill(pid, sig);
		} catch {
			// Ignore already-exited host services.
		}
	}
}

export async function markActive(phone: string) {
	await mkdir(freezeDir, { recursive: true, mode: 0o700 });
	await writeFile(join(freezeDir, `${phone}.active`), `${Date.now()}\n`).catch(
		() => {},
	);
}

async function lastActiveMs(phone: string): Promise<number> {
	const raw = await readFile(join(freezeDir, `${phone}.active`), "utf8").catch(
		() => "",
	);
	const n = Number(raw.trim());
	return Number.isFinite(n) ? n : 0;
}

// Freezes a phone's cgroup v2 scope and pauses its per-phone host services (never the shared mtlvk).
// Skips freezing if a recording or frame-ring viewer is active.
export async function freezePhone(
	phone: string,
	options: { reclaimMB?: number } = {},
): Promise<boolean> {
	if (!freezeEnabled()) return false;
	if (isRecordingActive(phone)) return false;
	const scope = await findPhoneScope(phone);
	if (!scope) return false;
	if (await isRingWatched(scope.ringPath)) return false;
	try {
		await writeFile(scope.freezeFile, "1\n");
	} catch {
		return false;
	}
	await waitFrozenState(scope.eventsFile, 1);
	signalPids(scope.hostServicePids, "SIGSTOP");

	// Only drop clean file-backed pages when swap is disabled on this scope, so nothing is pushed to disk swap.
	const reclaimMB = options.reclaimMB ?? 256;
	if (reclaimMB > 0) {
		const swapMax = (
			await readFile(scope.swapMaxFile, "utf8").catch(() => "")
		).trim();
		if (swapMax === "0") {
			await writeFile(scope.reclaimFile, `${reclaimMB}M\n`).catch(() => {});
		}
	}
	return true;
}

// Thaws a frozen phone's cgroup v2 scope and resumes its per-phone host services in <1 ms.
export async function thawPhone(phone: string): Promise<boolean> {
	await markActive(phone);
	const scope = await findPhoneScope(phone);
	if (!scope) return false;
	const cur = (await readFile(scope.freezeFile, "utf8").catch(() => "")).trim();
	signalPids(scope.hostServicePids, "SIGCONT");
	if (cur !== "1") return false;
	await writeFile(scope.freezeFile, "0\n").catch(() => {});
	await waitFrozenState(scope.eventsFile, 0);
	return true;
}

// Spawns a detached, flock-serialized worker that freezes the phone once idle or after pool reset completes.
function spawnWatcher(mode: "idle" | "after-release", args: string[]) {
	if (!freezeEnabled()) return;
	const phone = args[0];
	if (!phone) return;
	const script = fileURLToPath(import.meta.url);
	const lock = join(freezeDir, `${phone}.${mode}.lock`);
	const child = spawn(
		"flock",
		["--nonblock", "--close", lock, process.execPath, script, mode, ...args],
		{ detached: true, stdio: "ignore", env: process.env },
	);
	child.unref();
}

export async function scheduleIdleFreeze(
	phone: string,
	delayMs = idleFreezeMs(),
) {
	if (!freezeEnabled() || delayMs <= 0) return;
	await markActive(phone);
	spawnWatcher("idle", [phone, String(delayMs)]);
}

export async function scheduleReleaseFreeze(phone: string, pool: string) {
	if (!freezeEnabled()) return;
	await mkdir(freezeDir, { recursive: true, mode: 0o700 });
	spawnWatcher("after-release", [phone, pool]);
}

async function runIdleWatcher(phone: string, delayMs: number) {
	for (;;) {
		const last = await lastActiveMs(phone);
		const wait = delayMs - (Date.now() - last);
		if (wait > 50) {
			await delay(Math.min(wait, delayMs));
			continue;
		}
		if (isRecordingActive(phone)) {
			await delay(Math.min(delayMs, 5_000));
			continue;
		}
		const scope = await findPhoneScope(phone);
		if (!scope) return;
		if (await isRingWatched(scope.ringPath)) {
			await delay(Math.min(delayMs, 3_000));
			continue;
		}
		// Final check in case a command arrived during the probe.
		if (Date.now() - (await lastActiveMs(phone)) < delayMs) continue;
		await freezePhone(phone);
		return;
	}
}

async function isWorkerAlive(
	pid: number | null | undefined,
	start: number | null | undefined,
): Promise<boolean> {
	if (!pid || !Number.isInteger(pid) || pid <= 1) return false;
	const stat = await readFile(`/proc/${pid}/stat`, "utf8").catch(() => "");
	if (!stat) return false;
	const closeIdx = stat.lastIndexOf(")");
	if (closeIdx < 0) return false;
	const fields = stat.slice(closeIdx + 2).split(" ");
	if (fields[0] === "Z" || fields[0] === "X") return false;
	if (start != null && Number(fields[19]) !== start) return false;
	return true;
}

type PoolMemberJson = {
	state?: string;
	worker?: number | null;
	worker_start?: number | null;
};

async function runAfterReleaseWatcher(phone: string, pool: string) {
	const poolPath = join(data, "var", "pool", `${pool}.json`);
	const memberId = phone.startsWith("device-a64")
		? phone
		: `device-a64-${phone}`;
	const deadline = Date.now() + 120_000;
	while (Date.now() < deadline) {
		const raw = await readFile(poolPath, "utf8").catch(() => "");
		if (!raw) return;
		try {
			const parsed = JSON.parse(raw) as {
				members?: Record<string, PoolMemberJson>;
			};
			const member = parsed.members?.[memberId];
			const state = member?.state;
			if (!state || state === "leased") return;
			const resetDone =
				state === "free" ||
				(state === "resetting" &&
					!(await isWorkerAlive(member?.worker, member?.worker_start)));
			if (resetDone) {
				await delay(1500);
				// Re-check that nobody leased the phone while settling.
				const again = JSON.parse(await readFile(poolPath, "utf8")) as {
					members?: Record<string, PoolMemberJson>;
				};
				const againState = again.members?.[memberId]?.state;
				if (againState === "free" || againState === "resetting") {
					const frozen = await freezePhone(phone);
					if (!frozen) {
						await delay(1000);
						continue;
					}
				}
				return;
			}
		} catch {
			return;
		}
		await delay(500);
	}
}

if (import.meta.main) {
	const [cmd, a, b] = process.argv.slice(2);
	if (cmd === "idle" && a) {
		await runIdleWatcher(a, Number(b) || DEFAULT_IDLE_FREEZE_MS);
	} else if (cmd === "after-release" && a && b) {
		await runAfterReleaseWatcher(a, b);
	} else if (cmd === "freeze" && a) {
		console.log(JSON.stringify({ phone: a, frozen: await freezePhone(a) }));
	} else if (cmd === "thaw" && a) {
		console.log(JSON.stringify({ phone: a, thawed: await thawPhone(a) }));
	}
}

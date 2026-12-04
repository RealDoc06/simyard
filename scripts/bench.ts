#!/usr/bin/env node
// Repeatable benchmark suite for simyard: disk, timing, cgroup CPU, multi-phone RAM/swap-in, and cold boot.
// Records host state (loadavg, free disk, external CPU outside phone/x86sim.slice) next to every sample and
// invalidates + repeats any sample where external processes used >50% of one core.
// Usage: node scripts/bench.ts [--runtime 27.3] [--model "iPhone 17 Pro"] [--sections disk,time,cpu,ram,cold] [--cpu-secs 60] [--max-phones 5] [--out file.json]
import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { closeSync, existsSync, openSync, readSync } from "node:fs";
import {
	mkdir,
	mkdtemp,
	readdir,
	readFile,
	rm,
	stat,
	writeFile,
} from "node:fs/promises";
import { loadavg } from "node:os";
import { join, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { parseArgs, promisify } from "node:util";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { build } from "../src/build.ts";
import { compareVersions } from "../src/catalogue.ts";
import { commands } from "../src/device.ts";
import { data, home, installedRuntimes, phones, run } from "../src/x86sim.ts";

const exec = promisify(execFile);
const repoRoot = resolve(fileURLToPath(new URL("..", import.meta.url)));
const simyardBin = join(repoRoot, "bin", "simyard");

// Disk guard floors (decimal GB): stop cleanly at 10 GB free (2 GB above the 8 GB hard floor);
// never start a cold boot or AOT build under 14 GB free.
const DISK_STOP_GB = 10;
const DISK_HEAVY_GB = 14;
// External CPU threshold: invalidate and repeat any sample where non-simulator host CPU exceeds half a core.
const MAX_EXTERNAL_CPU_PCT = 50;

const UID = process.getuid ? process.getuid() : 1000;
const SLICE_CGROUP = `/user.slice/user-${UID}.slice/user@${UID}.service/x86sim.slice`;

type HostCheck = {
	loadBefore: [number, number, number];
	loadAfter: [number, number, number];
	freeGB: number;
	hostCpuPct: number;
	externalCpuPct: number;
	valid: boolean;
};

type TimedSample<T> = {
	sec: number;
	host: HostCheck;
	invalidAttempts: number;
	value: T;
};

type RingSample = {
	seq: number;
	wantNs: number;
	held: number;
	submits: number;
	superseded: number;
	copied: number;
};

type CpuSample = {
	label: string;
	durationS: number;
	cgroup: string;
	cgroupUsageUsec: number;
	cgroupUserUsec: number;
	cgroupSystemUsec: number;
	cgroupCpuPct: number;
	frozen: number | null;
	mtlvkCpuPct: number;
	topProcs: { pid: number; comm: string; cpuPct: number }[];
	ringDelta: { submits: number; copied: number; seq: number } | null;
	host: HostCheck;
	invalidAttempts?: CpuSample[];
};

type RamEntry = {
	phone: string;
	ownPssMB: number;
	procs: number;
	frozen: number | null;
};

type RamStep = {
	count: number;
	phones: RamEntry[];
	mtlvkPssMB: number;
	totalSimPssMB: number;
	deltaSimPssMB: number;
	memAvailableMB: number;
	swapUsedMB: number;
	pswpinDelta: number;
	pswpoutDelta: number;
	settledPswpin15s: number;
	ksmRun: number;
	ksmPagesShared: number;
	ksmPagesSharing: number;
	ksmSavedMB: number;
	freeGB: number;
	load1: number;
};

let clkTckCache: number | undefined;
async function getClkTck(): Promise<number> {
	if (clkTckCache) return clkTckCache;
	const { stdout } = await exec("getconf", ["CLK_TCK"]);
	clkTckCache = Number(stdout.trim() || "100");
	return clkTckCache;
}

async function duBytesOneFs(path: string): Promise<number> {
	if (!existsSync(path)) return 0;
	try {
		const { stdout } = await exec("du", ["-sB1", "-x", path]);
		return Number(stdout.trim().split(/\s+/)[0] ?? 0);
	} catch (error) {
		const e = error as { stdout?: string };
		if (e.stdout) {
			const n = Number(e.stdout.trim().split(/\s+/)[0] ?? 0);
			if (Number.isFinite(n) && n > 0) return n;
		}
		throw error;
	}
}

async function dfAvailGB(path = home): Promise<number> {
	const { stdout } = await exec("df", ["-B1", "--output=avail", path]);
	const bytes = Number(stdout.trim().split("\n").pop()?.trim() ?? 0);
	return Number((bytes / 1e9).toFixed(3));
}

async function requireDisk(minGB: number, what: string): Promise<number> {
	const freeGB = await dfAvailGB(home);
	if (freeGB < minGB) {
		throw new Error(
			`Disk guard tripped before ${what}: ${freeGB} GB free < ${minGB} GB required`,
		);
	}
	return freeGB;
}

function roundedLoad(): [number, number, number] {
	const [a, b, c] = loadavg();
	return [
		Number((a ?? 0).toFixed(2)),
		Number((b ?? 0).toFixed(2)),
		Number((c ?? 0).toFixed(2)),
	];
}

// Total host active CPU ticks (user + nice + system + irq + softirq + steal) from /proc/stat.
async function readHostCpuTicks(): Promise<number> {
	const text = await readFile("/proc/stat", "utf8");
	const line = text.split("\n").find((l) => l.startsWith("cpu "));
	if (!line) return 0;
	const f = line.trim().split(/\s+/).slice(1).map(Number);
	// user(0) + nice(1) + system(2) + irq(5) + softirq(6) + steal(7)
	return (
		(f[0] ?? 0) +
		(f[1] ?? 0) +
		(f[2] ?? 0) +
		(f[5] ?? 0) +
		(f[6] ?? 0) +
		(f[7] ?? 0)
	);
}

async function readMemInfo() {
	const text = await readFile("/proc/meminfo", "utf8");
	const map = new Map<string, number>();
	for (const line of text.split("\n")) {
		const m = /^([^:]+):\s+(\d+)/.exec(line);
		if (m?.[1] && m[2]) map.set(m[1], Number(m[2]));
	}
	const totalKB = map.get("MemTotal") ?? 0;
	const availKB = map.get("MemAvailable") ?? 0;
	const swapTotalKB = map.get("SwapTotal") ?? 0;
	const swapFreeKB = map.get("SwapFree") ?? 0;
	return {
		memTotalMB: Number((totalKB / 1024).toFixed(1)),
		memAvailableMB: Number((availKB / 1024).toFixed(1)),
		swapUsedMB: Number(((swapTotalKB - swapFreeKB) / 1024).toFixed(1)),
	};
}

async function readVmstat() {
	const text = await readFile("/proc/vmstat", "utf8");
	const map = new Map<string, number>();
	for (const line of text.split("\n")) {
		const [k, v] = line.split(/\s+/);
		if (k && v) map.set(k, Number(v));
	}
	return {
		pswpin: map.get("pswpin") ?? 0,
		pswpout: map.get("pswpout") ?? 0,
	};
}

async function readKsm() {
	const readNum = async (name: string) =>
		Number(
			(
				await readFile(`/sys/kernel/mm/ksm/${name}`, "utf8").catch(() => "0")
			).trim() || "0",
		);
	const [runVal, pagesToScan, pagesShared, pagesSharing] = await Promise.all([
		readNum("run"),
		readNum("pages_to_scan"),
		readNum("pages_shared"),
		readNum("pages_sharing"),
	]);
	return {
		run: runVal,
		pagesToScan,
		pagesShared,
		pagesSharing,
		savedMB: Number(((pagesSharing * 4096) / (1024 * 1024)).toFixed(1)),
	};
}

async function findDarlingServer(phone: string): Promise<number | undefined> {
	const wantPrefix = join(home, "x86sim", "cache", `a64prefix-${phone}`);
	const entries = await readdir("/proc");
	for (const entry of entries) {
		if (!/^\d+$/.test(entry)) continue;
		const comm = (
			await readFile(`/proc/${entry}/comm`, "utf8").catch(() => "")
		).trim();
		if (comm !== "darlingserver") continue;
		const cmdline = await readFile(`/proc/${entry}/cmdline`, "utf8").catch(
			() => "",
		);
		const argv = cmdline.split("\0");
		if (argv[1] === wantPrefix) return Number(entry);
	}
	return undefined;
}

async function findMtlvkPids(): Promise<number[]> {
	const entries = await readdir("/proc");
	const pids: number[] = [];
	for (const entry of entries) {
		if (!/^\d+$/.test(entry)) continue;
		const comm = (
			await readFile(`/proc/${entry}/comm`, "utf8").catch(() => "")
		).trim();
		if (comm === "mtlvk") pids.push(Number(entry));
	}
	return pids;
}

async function getCgroupPath(pid: number): Promise<string | undefined> {
	const text = await readFile(`/proc/${pid}/cgroup`, "utf8").catch(() => "");
	const line = text.split("\n").find((l) => l.startsWith("0::"));
	return line ? line.slice(3).trim() : undefined;
}

async function readCgroupCpuStat(cgPath: string) {
	const text = await readFile(
		join("/sys/fs/cgroup", cgPath, "cpu.stat"),
		"utf8",
	).catch(() => "");
	const map = new Map<string, number>();
	for (const line of text.split("\n")) {
		const [k, v] = line.split(/\s+/);
		if (k && v) map.set(k, Number(v));
	}
	return {
		usageUsec: map.get("usage_usec") ?? 0,
		userUsec: map.get("user_usec") ?? 0,
		systemUsec: map.get("system_usec") ?? 0,
	};
}

async function readCgroupFreeze(cgPath: string): Promise<number | null> {
	const raw = await readFile(
		join("/sys/fs/cgroup", cgPath, "cgroup.freeze"),
		"utf8",
	).catch(() => "");
	if (!raw) return null;
	const n = Number(raw.trim());
	return Number.isFinite(n) ? n : null;
}

async function readCgroupPids(cgPath: string): Promise<number[]> {
	const raw = await readFile(
		join("/sys/fs/cgroup", cgPath, "cgroup.procs"),
		"utf8",
	).catch(() => "");
	return raw
		.split("\n")
		.map((s) => Number(s.trim()))
		.filter((n) => Number.isFinite(n) && n > 0);
}

async function readPidPssKB(pid: number): Promise<number> {
	const raw = await readFile(`/proc/${pid}/smaps_rollup`, "utf8").catch(
		() => "",
	);
	const m = /^Pss:\s+(\d+)\s+kB/m.exec(raw);
	return m?.[1] ? Number(m[1]) : 0;
}

async function readPidCpuTicks(
	pid: number,
): Promise<{ comm: string; ticks: number } | undefined> {
	const raw = await readFile(`/proc/${pid}/stat`, "utf8").catch(() => "");
	if (!raw) return undefined;
	const start = raw.indexOf("(");
	const end = raw.lastIndexOf(")");
	if (start < 0 || end < 0) return undefined;
	const comm = raw.slice(start + 1, end);
	const fields = raw.slice(end + 2).split(" ");
	const utime = Number(fields[11] ?? 0);
	const stime = Number(fields[12] ?? 0);
	return { comm, ticks: utime + stime };
}

async function sumMtlvkTicks(): Promise<Map<number, number>> {
	const map = new Map<number, number>();
	for (const pid of await findMtlvkPids()) {
		const info = await readPidCpuTicks(pid);
		if (info) map.set(pid, info.ticks);
	}
	return map;
}

function deltaMtlvkTicks(
	before: Map<number, number>,
	after: Map<number, number>,
): number {
	let sum = 0;
	for (const [pid, t1] of after) {
		sum += Math.max(0, t1 - (before.get(pid) ?? 0));
	}
	return sum;
}

// Wait until external (non-x86sim.slice) CPU stays under 35% of one core over a 3s window.
async function waitQuietHost(maxWaitS = 180) {
	const clk = await getClkTck();
	const deadline = Date.now() + maxWaitS * 1000;
	while (Date.now() < deadline) {
		const h0 = await readHostCpuTicks();
		const s0 = await readCgroupCpuStat(SLICE_CGROUP);
		const m0 = await sumMtlvkTicks();
		const t0 = performance.now();
		await delay(3000);
		const dt = (performance.now() - t0) / 1000;
		const h1 = await readHostCpuTicks();
		const s1 = await readCgroupCpuStat(SLICE_CGROUP);
		const m1 = await sumMtlvkTicks();
		const hostCpuS = (h1 - h0) / clk;
		const simCpuS =
			(s1.usageUsec - s0.usageUsec) / 1e6 + deltaMtlvkTicks(m0, m1) / clk;
		const extPct = Math.max(0, ((hostCpuS - simCpuS) / dt) * 100);
		if (extPct < 35) return;
		console.error(
			`[bench] waiting for quiet host (external CPU ${extPct.toFixed(1)}%, load ${roundedLoad()[0]})...`,
		);
	}
}

// Run a timed action while recording host CPU outside x86sim.slice + mtlvk.
// Repeats up to `maxRetries` times if external CPU exceeded MAX_EXTERNAL_CPU_PCT.
async function measureTimed<T>(
	label: string,
	fn: () => Promise<T>,
	options: { repeatable?: boolean; maxRetries?: number } = {},
): Promise<TimedSample<T>> {
	const repeatable = options.repeatable ?? true;
	const maxRetries = repeatable ? (options.maxRetries ?? 4) : 0;
	const clk = await getClkTck();
	let invalidAttempts = 0;

	for (let attempt = 0; attempt <= maxRetries; attempt++) {
		await requireDisk(DISK_STOP_GB, label);
		if (attempt > 0) await waitQuietHost();
		const loadBefore = roundedLoad();
		const h0 = await readHostCpuTicks();
		const s0 = await readCgroupCpuStat(SLICE_CGROUP);
		const m0 = await sumMtlvkTicks();
		const t0 = performance.now();

		const value = await fn();

		const dt = (performance.now() - t0) / 1000;
		const h1 = await readHostCpuTicks();
		const s1 = await readCgroupCpuStat(SLICE_CGROUP);
		const m1 = await sumMtlvkTicks();
		const loadAfter = roundedLoad();
		const freeGB = await dfAvailGB(home);

		const hostCpuS = (h1 - h0) / clk;
		const simCpuS =
			(s1.usageUsec - s0.usageUsec) / 1e6 + deltaMtlvkTicks(m0, m1) / clk;
		// For short CLI calls (< 5s), our own spawned CLI process + node runs outside x86sim.slice;
		// only treat > MAX_EXTERNAL_CPU_PCT beyond 1 core of CLI work as contamination when dt < 2s.
		const hostCpuPct = Number(
			((hostCpuS / Math.max(dt, 0.05)) * 100).toFixed(1),
		);
		const externalCpuPct = Number(
			(Math.max(0, (hostCpuS - simCpuS) / Math.max(dt, 0.05)) * 100).toFixed(1),
		);
		const threshold = dt < 2 ? 150 : MAX_EXTERNAL_CPU_PCT;
		const valid = externalCpuPct <= threshold;
		const host: HostCheck = {
			loadBefore,
			loadAfter,
			freeGB,
			hostCpuPct,
			externalCpuPct,
			valid,
		};
		if (valid || attempt === maxRetries) {
			return { sec: Number(dt.toFixed(3)), host, invalidAttempts, value };
		}
		invalidAttempts++;
		console.error(
			`[bench] ${label} contaminated (external CPU ${externalCpuPct}% > ${threshold}%), repeating...`,
		);
	}
	throw new Error(`measureTimed unreachable for ${label}`);
}

function readRing(phone: string): RingSample | null {
	const candidates = [
		`/dev/shm/x86sim-a64-${phone}-simfb.ring`,
		`/run/user/${UID}/x86sim-a64-${phone}-simfb.ring`,
		join(data, "var", `run-a64-${phone}`, "simfb.ring"),
	];
	const ringPath = candidates.find((p) => existsSync(p));
	if (!ringPath) return null;
	try {
		const fd = openSync(ringPath, "r");
		try {
			const buf = Buffer.alloc(256);
			const n = readSync(fd, buf, 0, 256, 0);
			if (n < 224) return null;
			return {
				seq: Number(buf.readBigUInt64LE(32)),
				wantNs: Number(buf.readBigUInt64LE(48)),
				held: Number(buf.readBigUInt64LE(56)),
				submits: Number(buf.readBigUInt64LE(192)),
				superseded: Number(buf.readBigUInt64LE(200)),
				copied: Number(buf.readBigUInt64LE(216)),
			};
		} finally {
			closeSync(fd);
		}
	} catch {
		return null;
	}
}

async function samplePhoneCpuOnce(
	phone: string,
	label: string,
	secs: number,
): Promise<CpuSample> {
	const dsPid = await findDarlingServer(phone);
	if (!dsPid) throw new Error(`darlingserver not found for ${phone}`);
	const cgPath = await getCgroupPath(dsPid);
	if (!cgPath) throw new Error(`cgroup not found for pid ${dsPid}`);
	const clk = await getClkTck();

	const loadBefore = roundedLoad();
	const pids0 = await readCgroupPids(cgPath);
	const proc0 = new Map<number, { comm: string; ticks: number }>();
	for (const pid of pids0) {
		const info = await readPidCpuTicks(pid);
		if (info) proc0.set(pid, info);
	}
	const mtlvk0 = await sumMtlvkTicks();
	const host0 = await readHostCpuTicks();
	const ring0 = readRing(phone);
	const stat0 = await readCgroupCpuStat(cgPath);
	const t0 = performance.now();

	await delay(secs * 1000);

	const t1 = performance.now();
	const stat1 = await readCgroupCpuStat(cgPath);
	const host1 = await readHostCpuTicks();
	const mtlvk1 = await sumMtlvkTicks();
	const ring1 = readRing(phone);
	const frozen = await readCgroupFreeze(cgPath);
	const loadAfter = roundedLoad();
	const freeGB = await dfAvailGB(home);
	const durationS = (t1 - t0) / 1000;

	const pids1 = await readCgroupPids(cgPath);
	const deltas: { pid: number; comm: string; cpuPct: number }[] = [];
	for (const pid of pids1) {
		const info1 = await readPidCpuTicks(pid);
		if (!info1) continue;
		const info0 = proc0.get(pid);
		const dticks = info1.ticks - (info0?.ticks ?? 0);
		if (dticks > 0) {
			deltas.push({
				pid,
				comm: info1.comm,
				cpuPct: (dticks / clk / durationS) * 100,
			});
		}
	}
	deltas.sort((a, b) => b.cpuPct - a.cpuPct);

	const mtlvkCpuS = deltaMtlvkTicks(mtlvk0, mtlvk1) / clk;
	const usageUsec = stat1.usageUsec - stat0.usageUsec;
	const userUsec = stat1.userUsec - stat0.userUsec;
	const systemUsec = stat1.systemUsec - stat0.systemUsec;
	const cgroupCpuS = usageUsec / 1e6;
	const hostCpuS = (host1 - host0) / clk;
	const externalCpuPct = Number(
		(
			Math.max(0, (hostCpuS - cgroupCpuS - mtlvkCpuS) / durationS) * 100
		).toFixed(2),
	);
	const host: HostCheck = {
		loadBefore,
		loadAfter,
		freeGB,
		hostCpuPct: Number(((hostCpuS / durationS) * 100).toFixed(2)),
		externalCpuPct,
		valid: externalCpuPct <= MAX_EXTERNAL_CPU_PCT,
	};

	return {
		label,
		durationS: Number(durationS.toFixed(2)),
		cgroup: cgPath,
		cgroupUsageUsec: usageUsec,
		cgroupUserUsec: userUsec,
		cgroupSystemUsec: systemUsec,
		cgroupCpuPct: Number(((cgroupCpuS / durationS) * 100).toFixed(3)),
		frozen,
		mtlvkCpuPct: Number(((mtlvkCpuS / durationS) * 100).toFixed(3)),
		topProcs: deltas
			.slice(0, 10)
			.map((d) => ({ ...d, cpuPct: Number(d.cpuPct.toFixed(3)) })),
		ringDelta:
			ring0 && ring1
				? {
						submits: ring1.submits - ring0.submits,
						copied: ring1.copied - ring0.copied,
						seq: ring1.seq - ring0.seq,
					}
				: null,
		host,
	};
}

async function samplePhoneCpu(
	phone: string,
	label: string,
	secs: number,
	maxRetries = 4,
): Promise<CpuSample> {
	const invalidAttempts: CpuSample[] = [];
	for (let attempt = 0; attempt <= maxRetries; attempt++) {
		await requireDisk(DISK_STOP_GB, `CPU sample ${label}`);
		if (attempt > 0) await waitQuietHost();
		const sample = await samplePhoneCpuOnce(phone, label, secs);
		if (sample.host.valid) {
			if (invalidAttempts.length) sample.invalidAttempts = invalidAttempts;
			return sample;
		}
		console.error(
			`[bench] CPU sample ${label} INVALID (external CPU ${sample.host.externalCpuPct}% > ${MAX_EXTERNAL_CPU_PCT}%), repeating...`,
		);
		invalidAttempts.push(sample);
	}
	const last = invalidAttempts.pop();
	if (!last) throw new Error(`No CPU sample recorded for ${label}`);
	if (invalidAttempts.length) last.invalidAttempts = invalidAttempts;
	return last;
}

async function measurePhonePss(phone: string): Promise<RamEntry> {
	const dsPid = await findDarlingServer(phone);
	if (!dsPid) return { phone, ownPssMB: 0, procs: 0, frozen: null };
	const cgPath = await getCgroupPath(dsPid);
	if (!cgPath) return { phone, ownPssMB: 0, procs: 0, frozen: null };
	const pids = await readCgroupPids(cgPath);
	const mtlvkSet = new Set(await findMtlvkPids());
	let totalKB = 0;
	let count = 0;
	for (const pid of pids) {
		if (mtlvkSet.has(pid)) continue;
		const kb = await readPidPssKB(pid);
		if (kb > 0) {
			totalKB += kb;
			count++;
		}
	}
	return {
		phone,
		ownPssMB: Number((totalKB / 1024).toFixed(1)),
		procs: count,
		frozen: await readCgroupFreeze(cgPath),
	};
}

async function measureMtlvkPssMB(): Promise<number> {
	let kb = 0;
	for (const pid of await findMtlvkPids()) kb += await readPidPssKB(pid);
	return Number((kb / 1024).toFixed(1));
}

async function runCliRaw(args: string[]): Promise<string> {
	const { stdout } = await exec(simyardBin, args, {
		maxBuffer: 64 * 1024 * 1024,
	});
	return stdout;
}

async function stopAllPhones() {
	const list = await phones();
	for (const p of list) {
		if (p.running) {
			await run("x86sim", ["stop", p.name]).catch(() => {});
		}
	}
}

async function listScopesAndSleeps() {
	const scopes = await exec("systemctl", [
		"--user",
		"list-units",
		"x86sim*.scope",
		"--all",
		"--no-legend",
		"--no-pager",
	])
		.then((r) =>
			r.stdout
				.split("\n")
				.map((l) => l.trim())
				.filter(Boolean),
		)
		.catch(() => []);
	const sleeps = await exec("pgrep", ["-af", "sleep 2147483647"])
		.then((r) =>
			r.stdout
				.split("\n")
				.map((l) => l.trim())
				.filter(Boolean),
		)
		.catch(() => []);
	return {
		scopeCount: scopes.length,
		scopes,
		sleepCount: sleeps.length,
		sleeps,
	};
}

async function resolveTargetRuntime(wanted?: string) {
	const runtimes = (await installedRuntimes()).sort(
		(a, b) =>
			compareVersions(b.version, a.version) ||
			b.build.localeCompare(a.build, "en", { numeric: true }),
	);
	const rt = wanted
		? runtimes.find((r) => r.version === wanted || r.build === wanted)
		: runtimes[0];
	if (!rt) throw new Error(`Runtime not installed: ${wanted ?? "latest"}`);
	return rt;
}

function poolIdFor(model: string, build: string) {
	return (
		"s" +
		createHash("sha256")
			.update(JSON.stringify([model, build]))
			.digest("hex")
			.slice(0, 7)
	);
}

async function waitPoolMemberFree(
	poolId: string,
	phone: string,
	timeoutS = 120,
) {
	const deadline = Date.now() + timeoutS * 1000;
	const memberId = `device-a64-${phone}`;
	while (Date.now() < deadline) {
		const raw = await run("x86sim", [
			"pool",
			"status",
			"--pool",
			poolId,
			"--json",
		]);
		const parsed = JSON.parse(raw) as {
			members: { id: string; state: string }[];
		};
		const member = parsed.members.find((m) => m.id === memberId);
		if (member?.state === "free") return;
		await delay(1000);
	}
	throw new Error(
		`Timed out waiting for ${phone} in pool ${poolId} to become free`,
	);
}

async function analyzeVideo(mp4: string) {
	const { stdout: probeOut } = await exec("ffprobe", [
		"-v",
		"error",
		"-count_frames",
		"-select_streams",
		"v:0",
		"-show_entries",
		"stream=codec_name,width,height,avg_frame_rate,duration,nb_read_frames",
		"-of",
		"json",
		mp4,
	]);
	const stream = (
		JSON.parse(probeOut) as {
			streams: {
				codec_name: string;
				width: number;
				height: number;
				avg_frame_rate: string;
				duration: string;
				nb_read_frames: string;
			}[];
		}
	).streams[0];
	const { stdout: md5Out } = await exec(
		"ffmpeg",
		["-v", "error", "-i", mp4, "-f", "framemd5", "-"],
		{ maxBuffer: 64 * 1024 * 1024 },
	);
	let prev = "";
	let totalFrames = 0;
	let distinctChanges = 0;
	for (const line of md5Out.split("\n")) {
		if (!line || line.startsWith("#")) continue;
		const hash = line.split(",").pop()?.trim() ?? "";
		if (!hash) continue;
		totalFrames++;
		if (hash !== prev) {
			distinctChanges++;
			prev = hash;
		}
	}
	const durationS = Number(stream?.duration ?? 0);
	return {
		width: stream?.width ?? 0,
		height: stream?.height ?? 0,
		avgFrameRate: stream?.avg_frame_rate ?? "",
		durationS: Number(durationS.toFixed(2)),
		nbFrames: Number(stream?.nb_read_frames ?? totalFrames),
		distinctFrames: distinctChanges,
		effectiveUniqueFps:
			durationS > 0 ? Number((distinctChanges / durationS).toFixed(2)) : 0,
	};
}

async function measureDisk() {
	const totalBytes = await duBytesOneFs(home);
	const freeGB = await dfAvailGB(home);
	const rtDir = join(data, "runtimes");
	const runtimes: Record<string, number> = {};
	for (const name of (await readdir(rtDir).catch(() => [])).sort()) {
		if (!name.startsWith("ios-")) continue;
		runtimes[name] = await duBytesOneFs(join(rtDir, name));
	}
	const varDir = join(data, "var");
	const devices: Record<string, number> = {};
	for (const name of (await readdir(varDir).catch(() => [])).sort()) {
		if (!name.startsWith("device-a64-")) continue;
		devices[name] = await duBytesOneFs(join(varDir, name));
	}
	const cacheDir = join(home, "x86sim", "cache");
	const caches: Record<string, number> = {};
	for (const name of (await readdir(cacheDir).catch(() => [])).sort()) {
		if (name.startsWith("jc-") || name.startsWith("a64prefix-")) {
			const full = join(cacheDir, name);
			const st = await stat(full).catch(() => undefined);
			if (st?.isDirectory()) caches[name] = await duBytesOneFs(full);
		}
	}
	const other = {
		appPayload: await duBytesOneFs(join(data, "app")),
		appImage: await duBytesOneFs(
			join(home, "x86sim", "x86sim-0.10.2-x86_64.AppImage"),
		),
		xdgCache: await duBytesOneFs(join(home, "x86sim", "xdg-cache")),
		xdgConfig: await duBytesOneFs(join(home, "x86sim", "xdg-config")),
		dev: await duBytesOneFs(join(home, "x86sim", "dev")),
		tools: await duBytesOneFs(join(home, "tools")),
		src: await duBytesOneFs(join(home, "src")),
		tmp: await duBytesOneFs(join(home, "tmp")),
	};
	const toGB = (b: number) => Number((b / 1e9).toFixed(3));
	return {
		freeGB,
		simyardTotalGB: toGB(totalBytes),
		runtimesGB: Object.fromEntries(
			Object.entries(runtimes).map(([k, v]) => [k, toGB(v)]),
		),
		devicesGB: Object.fromEntries(
			Object.entries(devices).map(([k, v]) => [k, toGB(v)]),
		),
		cachesGB: Object.fromEntries(
			Object.entries(caches).map(([k, v]) => [k, toGB(v)]),
		),
		otherGB: Object.fromEntries(
			Object.entries(other).map(([k, v]) => [k, toGB(v)]),
		),
	};
}

function findRef(screen: string, pattern: RegExp): string {
	const line = screen.split("\n").find((l) => pattern.test(l));
	const m = line?.match(/^@e\d+/)?.[0];
	if (!m) throw new Error(`Ref ${pattern} not found in:\n${screen}`);
	return m;
}

async function main() {
	const { values } = parseArgs({
		options: {
			runtime: { type: "string", default: "27.3" },
			model: { type: "string", default: "iPhone 17 Pro" },
			sections: { type: "string", default: "disk,time,cpu,ram,cold" },
			"cpu-secs": { type: "string", default: "60" },
			"max-phones": { type: "string", default: "5" },
			out: { type: "string" },
		},
	});
	const sections = new Set(values.sections.split(",").map((s) => s.trim()));
	const cpuSecs = Number(values["cpu-secs"]);
	const maxPhones = Number(values["max-phones"]);
	const rt = await resolveTargetRuntime(values.runtime);
	const model = values.model;
	const poolId = poolIdFor(model, rt.build);

	await requireDisk(DISK_STOP_GB, "benchmark start");
	await waitQuietHost();

	const result: Record<string, unknown> = {
		date: new Date().toISOString(),
		runtime: rt,
		model,
		poolId,
		ksmInitial: await readKsm(),
		memInitial: await readMemInfo(),
		loadInitial: roundedLoad(),
	};

	if (sections.has("disk")) {
		console.error("[bench] measuring disk...");
		result.disk = await measureDisk();
	}

	if (sections.has("time") || sections.has("cpu")) {
		console.error("[bench] stopping running phones for clean time/cpu run...");
		await stopAllPhones();
		await delay(2000);
		const scopesBeforeBoot = await listScopesAndSleeps();
		const tmpDir = await mkdtemp(join(home, "tmp", "bench-"));

		let phone = "";
		let leased = false;
		let client: Client | undefined;
		try {
			console.error("[bench] building examples/Counter...");
			const built = await build(join(repoRoot, "examples", "Counter"));

			await waitQuietHost();
			console.error(`[bench] taking phone from stopped pool (${poolId})...`);
			const takeStopped = await measureTimed(
				"takeStopped",
				() =>
					runCliRaw([
						"take",
						"--model",
						model,
						"--runtime",
						rt.build,
						"--json",
					]),
				{ repeatable: false },
			);
			const bootDoneAt = Date.now();
			phone = (JSON.parse(takeStopped.value) as { phone: string }).phone;
			leased = true;
			console.error(
				`[bench] take from stopped pool: ${takeStopped.sec}s (${phone}, valid=${takeStopped.host.valid}, extCPU=${takeStopped.host.externalCpuPct}%)`,
			);

			const timeResults: Record<string, unknown> = {
				takeStopped: { sec: takeStopped.sec, host: takeStopped.host },
			};
			const cpuResults: Record<string, unknown> = {};

			if (sections.has("cpu")) {
				// Sample consecutive 60s windows after boot so we capture BOTH post-boot background
				// churn (how long it lasts) and steady-state idle CPU on the home screen.
				const homeWindows: {
					minutesAfterBoot: number;
					sample: CpuSample;
				}[] = [];
				console.error(
					"[bench] settling 15s, then tracking home-screen idle CPU to steady state...",
				);
				await delay(15_000);
				for (let w = 0; w < 5; w++) {
					const minsAfter = Number(
						((Date.now() - bootDoneAt) / 60_000).toFixed(2),
					);
					console.error(
						`[bench] home CPU window ${w + 1}/5 (t+${minsAfter}m, ${cpuSecs}s)...`,
					);
					const s = await samplePhoneCpu(
						phone,
						`leased-home-w${w + 1}`,
						cpuSecs,
					);
					console.error(
						`[bench] home w${w + 1}: cgroup=${s.cgroupCpuPct}% mtlvk=${s.mtlvkCpuPct}% ext=${s.host.externalCpuPct}% ringSubmits=${s.ringDelta?.submits ?? "n/a"}`,
					);
					homeWindows.push({ minutesAfterBoot: minsAfter, sample: s });
					// Stop early if two consecutive windows are both settled (<15% and within 3% of each other)
					if (homeWindows.length >= 2) {
						const prev = homeWindows[homeWindows.length - 2]?.sample;
						if (
							prev &&
							s.host.valid &&
							prev.host.valid &&
							s.cgroupCpuPct < 15 &&
							prev.cgroupCpuPct < 15 &&
							Math.abs(s.cgroupCpuPct - prev.cgroupCpuPct) < 3
						) {
							break;
						}
					}
				}
				cpuResults.leasedHomeTrace = homeWindows;
				cpuResults.leasedHomeSettled =
					homeWindows[homeWindows.length - 1]?.sample;
			} else {
				await delay(30_000);
			}

			// Single phone PSS snapshot (after settled at home)
			const pss1 = await measurePhonePss(phone);
			const mtlvk1 = await measureMtlvkPssMB();
			timeResults.singlePhonePss = {
				...pss1,
				mtlvkPssMB: mtlvk1,
				totalPssMB: Number((pss1.ownPssMB + mtlvk1).toFixed(1)),
				ksm: await readKsm(),
			};

			client = new Client({ name: "simyard-bench", version: "0.0.0" });
			await client.connect(
				new StdioClientTransport({
					command: simyardBin,
					args: ["mcp"],
					env: Object.fromEntries(
						Object.entries(process.env).filter(
							(e): e is [string, string] => typeof e[1] === "string",
						),
					),
				}),
			);
			const callMcpRaw = async (
				name: string,
				args: Record<string, unknown>,
			): Promise<string> => {
				if (!client) throw new Error("MCP client not connected");
				const res = await client.callTool(
					{ name: `simyard_${name}`, arguments: { phone, ...args } },
					undefined,
					{ timeout: 10 * 60 * 1000 },
				);
				if (res.isError)
					throw new Error(`MCP ${name} error: ${JSON.stringify(res.content)}`);
				const content = res.content as { type: string; text?: string }[];
				return content
					.filter((c) => c.type === "text")
					.map((c) => c.text ?? "")
					.join("\n");
			};

			// CLI and MCP screen + screenshot
			const cliScreen = await measureTimed("cliScreen", () =>
				runCliRaw(["screen", "--phone", phone]),
			);
			timeResults.cliScreen = {
				sec: cliScreen.sec,
				host: cliScreen.host,
				invalidAttempts: cliScreen.invalidAttempts,
			};

			// Warm up MCP upstream connection once, then time 3 valid calls
			await callMcpRaw("screen", {});
			const mcpScreenRuns: { sec: number; host: HostCheck }[] = [];
			for (let i = 0; i < 3; i++) {
				const r = await measureTimed(`mcpScreen-${i + 1}`, () =>
					callMcpRaw("screen", {}),
				);
				mcpScreenRuns.push({ sec: r.sec, host: r.host });
			}
			timeResults.mcpScreen = {
				avgSec: Number(
					(
						mcpScreenRuns.reduce((a, b) => a + b.sec, 0) / mcpScreenRuns.length
					).toFixed(3),
				),
				runs: mcpScreenRuns,
			};

			const shotCliPath = join(tmpDir, "cli-shot.png");
			const cliShot = await measureTimed("cliScreenshot", () =>
				runCliRaw(["screenshot", "--phone", phone, "--path", shotCliPath]),
			);
			timeResults.cliScreenshot = { sec: cliShot.sec, host: cliShot.host };

			const shotMcpPath = join(tmpDir, "mcp-shot.png");
			const mcpShot = await measureTimed("mcpScreenshot", () =>
				callMcpRaw("screenshot", { path: shotMcpPath }),
			);
			timeResults.mcpScreenshot = { sec: mcpShot.sec, host: mcpShot.host };

			// Install Counter.app (AOT build needs >= 14 GB free when app AOT is on)
			if (process.env.X86SIM_APP_AOT !== "0") {
				await requireDisk(DISK_HEAVY_GB, "install with app AOT");
			}
			console.error("[bench] installing Counter.app...");
			const installRes = await measureTimed(
				"installCounter",
				() => runCliRaw(["install", "--phone", phone, "--path", built.app]),
				{ repeatable: false },
			);
			timeResults.installCounter = {
				sec: installRes.sec,
				host: installRes.host,
			};
			console.error(
				`[bench] install: ${installRes.sec}s (valid=${installRes.host.valid}, ext=${installRes.host.externalCpuPct}%)`,
			);

			// First launch Counter
			console.error("[bench] launching Counter (1st)...");
			const launch1 = await measureTimed(
				"launchFirst",
				() => runCliRaw(["launch", "--phone", phone, "--bundle", built.bundle]),
				{ repeatable: false },
			);
			timeResults.launchFirst = { sec: launch1.sec, host: launch1.host };
			console.error(
				`[bench] launch 1st: ${launch1.sec}s (valid=${launch1.host.valid})`,
			);

			await delay(15_000);
			if (sections.has("cpu")) {
				console.error(
					`[bench] sampling leased idle CPU (in Counter) for ${cpuSecs}s...`,
				);
				const appCpu = await samplePhoneCpu(phone, "leased-app", cpuSecs);
				cpuResults.leasedApp = appCpu;
				console.error(
					`[bench] leased app CPU: cgroup=${appCpu.cgroupCpuPct}% mtlvk=${appCpu.mtlvkCpuPct}% ext=${appCpu.host.externalCpuPct}% ringSubmits=${appCpu.ringDelta?.submits ?? "n/a"}`,
				);
			}

			// Tap round trips (CLI x3, MCP x3)
			let screen = await runCliRaw(["screen", "--phone", phone]);
			const cliTapRuns: { sec: number; host: HostCheck }[] = [];
			for (let i = 0; i < 3; i++) {
				const ref = findRef(screen, /id=counter/);
				const res = await measureTimed(`cliTap-${i + 1}`, () =>
					runCliRaw(["tap", "--phone", phone, "--ref", ref]),
				);
				cliTapRuns.push({ sec: res.sec, host: res.host });
				screen = res.value;
			}
			timeResults.cliTap = {
				avgSec: Number(
					(
						cliTapRuns.reduce((a, b) => a + b.sec, 0) / cliTapRuns.length
					).toFixed(3),
				),
				runs: cliTapRuns,
			};

			const mcpTapRuns: { sec: number; host: HostCheck }[] = [];
			for (let i = 0; i < 3; i++) {
				const ref = findRef(screen, /id=counter/);
				const res = await measureTimed(`mcpTap-${i + 1}`, () =>
					callMcpRaw("tap", { ref }),
				);
				mcpTapRuns.push({ sec: res.sec, host: res.host });
				screen = res.value;
			}
			timeResults.mcpTap = {
				avgSec: Number(
					(
						mcpTapRuns.reduce((a, b) => a + b.sec, 0) / mcpTapRuns.length
					).toFixed(3),
				),
				runs: mcpTapRuns,
			};

			// Native recording during 3 scrolls (do not trigger quiet-host retries while ffmpeg encodes)
			console.error("[bench] recording native MP4 during 3 scrolls...");
			const recPath = join(tmpDir, "scroll.mp4");
			const ringBeforeRec = readRing(phone);
			await callMcpRaw("record_start", { path: recPath });
			const scrollRuns: { sec: number }[] = [];
			for (let i = 0; i < 3; i++) {
				const t0 = performance.now();
				await callMcpRaw("scroll", { direction: "down", amount: 1 });
				scrollRuns.push({
					sec: Number(((performance.now() - t0) / 1000).toFixed(3)),
				});
			}
			await delay(1000);
			await callMcpRaw("record_stop", {});
			const ringAfterRec = readRing(phone);
			timeResults.scroll = {
				avgSec: Number(
					(
						scrollRuns.reduce((a, b) => a + b.sec, 0) / scrollRuns.length
					).toFixed(3),
				),
				runs: scrollRuns,
			};
			timeResults.recording = {
				...(await analyzeVideo(recPath)),
				ringSubmits:
					ringBeforeRec && ringAfterRec
						? ringAfterRec.submits - ringBeforeRec.submits
						: null,
				ringCopied:
					ringBeforeRec && ringAfterRec
						? ringAfterRec.copied - ringBeforeRec.copied
						: null,
			};
			console.error(
				`[bench] recording: ${JSON.stringify(timeResults.recording)}`,
			);

			// Terminate & 2nd launch
			await runCliRaw([
				"terminate",
				"--phone",
				phone,
				"--bundle",
				built.bundle,
			]);
			await delay(2000);
			console.error("[bench] launching Counter (2nd)...");
			const launch2 = await measureTimed(
				"launchSecond",
				() => runCliRaw(["launch", "--phone", phone, "--bundle", built.bundle]),
				{ repeatable: false },
			);
			timeResults.launchSecond = { sec: launch2.sec, host: launch2.host };
			console.error(`[bench] launch 2nd: ${launch2.sec}s`);

			await client.close();
			client = undefined;

			// Release phone, wait for reset to complete, sample released CPU
			console.error("[bench] releasing phone and waiting for reset...");
			const relRes = await measureTimed(
				"release",
				() => runCliRaw(["release", "--phone", phone]),
				{ repeatable: false },
			);
			leased = false;
			timeResults.release = { sec: relRes.sec, host: relRes.host };
			await waitPoolMemberFree(poolId, phone, 180);
			await delay(20_000);

			if (sections.has("cpu")) {
				console.error(
					`[bench] sampling released pool phone CPU for ${cpuSecs}s...`,
				);
				const relCpu = await samplePhoneCpu(phone, "released-pool", cpuSecs);
				cpuResults.releasedPool = relCpu;
				console.error(
					`[bench] released pool CPU: cgroup=${relCpu.cgroupCpuPct}% mtlvk=${relCpu.mtlvkCpuPct}% frozen=${relCpu.frozen} ext=${relCpu.host.externalCpuPct}% ringSubmits=${relCpu.ringDelta?.submits ?? "n/a"}`,
				);
			}

			// Warm take
			console.error("[bench] measuring warm take...");
			const takeWarm = await measureTimed(
				"takeWarm",
				() =>
					runCliRaw([
						"take",
						"--model",
						model,
						"--runtime",
						rt.build,
						"--json",
					]),
				{ repeatable: false },
			);
			const warmPhone = (JSON.parse(takeWarm.value) as { phone: string }).phone;
			leased = true;
			phone = warmPhone;
			timeResults.takeWarm = { sec: takeWarm.sec, host: takeWarm.host };
			console.error(`[bench] warm take: ${takeWarm.sec}s (${warmPhone})`);

			await runCliRaw(["release", "--phone", warmPhone]);
			leased = false;
			await waitPoolMemberFree(poolId, warmPhone, 120);

			// Stop phone and check scope/sleep leak
			await run("x86sim", ["stop", warmPhone]);
			await delay(2000);
			const scopesAfterStop = await listScopesAndSleeps();
			timeResults.scopesLeakCheck = {
				beforeBoot: scopesBeforeBoot,
				afterStop: scopesAfterStop,
			};

			result.time = timeResults;
			if (sections.has("cpu")) result.cpu = cpuResults;
		} finally {
			if (client) await client.close().catch(() => {});
			if (leased && phone) {
				await commands.release.run({ phone }).catch(() => {});
			}
			await rm(tmpDir, { recursive: true, force: true }).catch(() => {});
		}
	}

	if (sections.has("ram")) {
		console.error("[bench] measuring multi-phone RAM & swap-in concurrency...");
		await stopAllPhones();
		await delay(3000);
		await waitQuietHost();
		const vm0 = await readVmstat();
		let prevPswpin = vm0.pswpin;
		let prevPswpout = vm0.pswpout;
		let prevTotalSimPss = 0;

		const taken: string[] = [];
		const steps: RamStep[] = [];
		let stopReason = "reached maxPhones";

		try {
			for (let i = 1; i <= maxPhones; i++) {
				const freeGB = await dfAvailGB(home);
				const minDisk =
					i > 1 && process.env.X86SIM_POOL_OVERLAY !== "1" ? 12 : DISK_STOP_GB;
				if (freeGB < minDisk) {
					stopReason = `stopped before phone ${i}: disk free ${freeGB} GB < ${minDisk} GB`;
					break;
				}
				console.error(`[bench] taking concurrent phone ${i}/${maxPhones}...`);
				try {
					const out = await runCliRaw([
						"take",
						"--model",
						model,
						"--runtime",
						rt.build,
						"--phone",
						`bench-${i}`,
						"--json",
					]);
					const pName = (JSON.parse(out) as { phone: string }).phone;
					taken.push(pName);
				} catch (error) {
					stopReason = `phone ${i} refused/failed: ${error instanceof Error ? error.message : String(error)}`;
					console.error(`[bench] ${stopReason}`);
					break;
				}

				console.error(`[bench] settling 25s after phone ${i}...`);
				await delay(25_000);
				const vmSettle0 = await readVmstat();
				await delay(15_000);
				const vmSettle1 = await readVmstat();
				const settledPswpin = vmSettle1.pswpin - vmSettle0.pswpin;

				const entries: RamEntry[] = [];
				for (const p of taken) entries.push(await measurePhonePss(p));
				const mtlvkPssMB = await measureMtlvkPssMB();
				const totalSimPssMB = Number(
					(
						entries.reduce((acc, e) => acc + e.ownPssMB, 0) + mtlvkPssMB
					).toFixed(1),
				);
				const deltaSimPssMB = Number(
					(totalSimPssMB - prevTotalSimPss).toFixed(1),
				);
				prevTotalSimPss = totalSimPssMB;

				const mem = await readMemInfo();
				const vm = vmSettle1;
				const ksm = await readKsm();
				const step: RamStep = {
					count: taken.length,
					phones: entries,
					mtlvkPssMB,
					totalSimPssMB,
					deltaSimPssMB,
					memAvailableMB: mem.memAvailableMB,
					swapUsedMB: mem.swapUsedMB,
					pswpinDelta: vm.pswpin - prevPswpin,
					pswpoutDelta: vm.pswpout - prevPswpout,
					settledPswpin15s: settledPswpin,
					ksmRun: ksm.run,
					ksmPagesShared: ksm.pagesShared,
					ksmPagesSharing: ksm.pagesSharing,
					ksmSavedMB: ksm.savedMB,
					freeGB: await dfAvailGB(home),
					load1: roundedLoad()[0],
				};
				prevPswpin = vm.pswpin;
				prevPswpout = vm.pswpout;
				steps.push(step);
				console.error(
					`[bench] ${step.count} phones: totalPSS=${step.totalSimPssMB} MB (+${step.deltaSimPssMB} MB), avail=${step.memAvailableMB} MB, bootPswpin+=${step.pswpinDelta}, settledPswpin15s=${settledPswpin}, ksmSaved=${step.ksmSavedMB} MB`,
				);

				if (settledPswpin > 500) {
					stopReason = `sustained swap-in started at ${step.count} phones (settledPswpin15s=${settledPswpin} pages)`;
					break;
				}
				if (step.memAvailableMB < 512) {
					stopReason = `MemAvailable dropped to ${step.memAvailableMB} MB at ${step.count} phones`;
					break;
				}
			}
		} finally {
			for (const p of taken) {
				await runCliRaw(["release", "--phone", p]).catch(() => {});
			}
			await delay(3000);
			await stopAllPhones();
			for (let i = 2; i <= maxPhones; i++) {
				const extraName = `${poolId}-${i}`;
				const extraDir = join(data, "var", `device-a64-${extraName}`);
				if (existsSync(extraDir)) {
					await run("x86sim", ["device", "delete", "--stop", extraName]).catch(
						() => {},
					);
				}
			}
			const poolJsonPath = join(data, "var", "pool", `${poolId}.json`);
			if (existsSync(poolJsonPath)) {
				const raw = JSON.parse(await readFile(poolJsonPath, "utf8")) as {
					members?: Record<string, unknown>;
				};
				if (raw.members) {
					for (let i = 2; i <= maxPhones; i++) {
						delete raw.members[`device-a64-${poolId}-${i}`];
					}
					await writeFile(poolJsonPath, JSON.stringify(raw, null, 2));
				}
			}
		}

		result.ram = {
			steps,
			stopReason,
			totalPswpinDelta: (await readVmstat()).pswpin - vm0.pswpin,
		};
	}

	if (sections.has("cold")) {
		const freeGB = await dfAvailGB(home);
		if (freeGB < DISK_HEAVY_GB) {
			result.cold = {
				skipped: true,
				reason: `free disk ${freeGB} GB < ${DISK_HEAVY_GB} GB required for cold boot`,
			};
		} else {
			console.error("[bench] measuring cold first boot of a fresh device...");
			await stopAllPhones();
			await waitQuietHost();
			const name = `benchcold${Date.now().toString(36).slice(-4)}`;
			try {
				const create = await measureTimed(
					"coldCreate",
					() =>
						run("x86sim", [
							"device",
							"create",
							"--model",
							model,
							"--ios",
							rt.build,
							name,
						]),
					{ repeatable: false },
				);
				const boot = await measureTimed(
					"coldBoot",
					async () => {
						await run("x86sim", ["start", name], { ownScope: true });
						await run("x86sim", ["--phone", name, "wait", "home", "600"]);
					},
					{ repeatable: false },
				);
				const devDir = join(data, "var", `device-a64-${name}`);
				const diskGB = Number(((await duBytesOneFs(devDir)) / 1e9).toFixed(3));
				console.error(
					`[bench] cold fresh boot (with AOT): create=${create.sec}s, boot=${boot.sec}s, disk=${diskGB} GB (valid=${boot.host.valid})`,
				);
				result.cold = {
					name,
					create: { sec: create.sec, host: create.host },
					boot: { sec: boot.sec, host: boot.host },
					diskGB,
				};
			} finally {
				await run("x86sim", ["stop", name]).catch(() => {});
				await delay(2000);
				await run("x86sim", ["device", "delete", "--stop", name]).catch(
					() => {},
				);
			}
		}
	}

	const json = JSON.stringify(result, null, 2);
	if (values.out) {
		await mkdir(resolve(values.out, ".."), { recursive: true });
		await writeFile(values.out, `${json}\n`);
		console.error(`[bench] wrote ${values.out}`);
	}
	console.log(json);
}

await main();

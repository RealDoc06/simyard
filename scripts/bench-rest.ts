// A held phone's CPU at rest, per program, counting processes that start and exit inside the window:
//   node scripts/bench-rest.ts PHONE [--seconds 300]
// PHONE is the x86Sim device name (`simyard ls --json`, `x86sim list`), e.g. se841c81-1. Leave the phone where it
// should be measured (at Home, or with an app in front) and settled; nothing here touches it.
// Every second it lists the phone's cgroup (the scope of the phone's SpringBoard: every guest process and the
// phone's helpers) and reads each process's utime+stime. A process's CPU is its last reading minus its first (0 for
// one started inside the window), so one that exits loses at most its last second, and one shorter than a second is
// missed: the cgroup's own cpu.stat total is printed next to the per-process sum to show that gap. The shared GPU
// helper (mtlvk) runs outside the scope and is reported on its own (shared by every phone on the same GPU choice).
// Prints one JSON line (per program: CPU s, s per minute, processes seen, started and exited inside the window) and a
// table of the top programs.
import { readdir, readFile } from "node:fs/promises";
import { setTimeout as delay } from "node:timers/promises";
import { parseArgs } from "node:util";

const { positionals, values } = parseArgs({
	allowPositionals: true,
	options: { seconds: { type: "string", default: "300" } },
});
const [phone] = positionals;
if (!phone)
	throw new Error("usage: node scripts/bench-rest.ts PHONE [--seconds 300]");
const seconds = Number(values.seconds);
const hz = 100; // USER_HZ: utime and stime are in clock ticks of 1/100 s on Linux

const read = (path: string) => readFile(path, "utf8").catch(() => undefined);
const pids = async () =>
	(await readdir("/proc")).filter((d) => /^\d+$/.test(d));

// (program name, CPU seconds) of a process, or undefined once it is gone
async function stat(pid: string) {
	const s = await read(`/proc/${pid}/stat`);
	if (!s) return undefined;
	const close = s.lastIndexOf(")");
	const f = s.slice(close + 2).split(" ");
	return {
		comm: s.slice(s.indexOf("(") + 1, close),
		cpu: (Number(f[11]) + Number(f[12])) / hz,
	};
}

// The phone's SpringBoard: the one whose environment names the phone's frame ring (x86sim-a64-PHONE-simfb.ring)
async function scope() {
	for (const pid of await pids()) {
		if ((await stat(pid))?.comm !== "SpringBoard") continue;
		if (
			!(await read(`/proc/${pid}/environ`))?.includes(
				`x86sim-a64-${phone}-simfb.ring`,
			)
		)
			continue;
		const cg = (await read(`/proc/${pid}/cgroup`))?.trim().split("::")[1];
		if (cg) return `/sys/fs/cgroup${cg}`;
	}
	throw new Error(`No running SpringBoard for phone ${phone}`);
}
const usage = async (cg: string) =>
	Number(
		/usage_usec (\d+)/.exec((await read(`${cg}/cpu.stat`)) ?? "")?.[1] ?? 0,
	) / 1e6;
async function mtlvkCpu() {
	let cpu = 0;
	for (const pid of await pids()) {
		const s = await stat(pid);
		if (s?.comm === "mtlvk") cpu += s.cpu;
	}
	return cpu;
}

const cg = await scope();
type Seen = {
	comm: string;
	first: number;
	last: number;
	startedInside: boolean;
	alive: boolean;
};
const seen = new Map<string, Seen>();
const u0 = await usage(cg);
const m0 = await mtlvkCpu();
const t0 = performance.now();
for (let first = true; ; first = false) {
	const now = new Set<string>();
	for (const pid of ((await read(`${cg}/cgroup.procs`)) ?? "")
		.split("\n")
		.filter(Boolean)) {
		const s = await stat(pid);
		if (!s) continue;
		now.add(pid);
		const p = seen.get(pid);
		if (p) Object.assign(p, { comm: s.comm, last: s.cpu });
		else
			seen.set(pid, {
				comm: s.comm,
				first: first ? s.cpu : 0,
				last: s.cpu,
				startedInside: !first,
				alive: true,
			});
	}
	for (const [pid, p] of seen) if (!now.has(pid)) p.alive = false;
	const elapsed = (performance.now() - t0) / 1000;
	if (elapsed >= seconds) break;
	await delay(1000 - ((performance.now() - t0) % 1000));
}
const secs = (performance.now() - t0) / 1000;
const cgroupCpu = (await usage(cg)) - u0;
const programs = new Map<
	string,
	{ cpu: number; procs: number; started: number; exited: number }
>();
for (const p of seen.values()) {
	const g = programs.get(p.comm) ?? { cpu: 0, procs: 0, started: 0, exited: 0 };
	g.cpu += p.last - p.first;
	g.procs += 1;
	g.started += Number(p.startedInside);
	g.exited += Number(!p.alive);
	programs.set(p.comm, g);
}
const perMin = (cpu: number) => Math.round((cpu * 6000) / secs) / 100;
const top = [...programs].sort((a, b) => b[1].cpu - a[1].cpu);
const round = (n: number) => Math.round(n * 100) / 100;
console.log(
	JSON.stringify({
		phone,
		secs: round(secs),
		load: (await read("/proc/loadavg"))?.split(" ")[0],
		cgroup: cg,
		cgroupCpu: round(cgroupCpu),
		cgroupPerMin: perMin(cgroupCpu),
		sumProcs: round(top.reduce((n, [, g]) => n + g.cpu, 0)),
		mtlvkShared: round((await mtlvkCpu()) - m0),
		programs: Object.fromEntries(
			top.map(([k, g]) => [
				k,
				{ ...g, cpu: round(g.cpu), perMin: perMin(g.cpu) },
			]),
		),
	}),
);
console.log(
	`cgroup ${perMin(cgroupCpu)} s/min of CPU; per program (s/min, processes, started inside):`,
);
for (const [k, g] of top.slice(0, 15))
	console.log(
		`${String(perMin(g.cpu)).padStart(7)} ${String(g.procs).padStart(4)} ${String(g.started).padStart(4)}  ${k}`,
	);

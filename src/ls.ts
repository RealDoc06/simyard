// `simyard ls`: every iOS runtime, whether Apple offers it, it is installed or phones run on it, with device,
// process and memory counts. `listRuntimes` gathers the data; `merge`, `pick` and `formatTable` are pure.
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { compareVersions, type Runtime, RuntimesFile } from "./catalogue.ts";
import * as x86sim from "./x86sim.ts";

export const RUNTIMES_URL =
	"https://raw.githubusercontent.com/RealDoc06/simyard/data/runtimes.json";

type Installed = { version: string; build: string };
type Phone = Pick<
	x86sim.Phone,
	"model" | "build" | "running" | "processes" | "memoryMB"
> & { template?: boolean };

export type Row = {
	name: string;
	version: string;
	build: string;
	beta: boolean;
	state: "available" | "installed" | "running";
	devices: number;
	iphones: number;
	ipads: number;
	// Running phones only; null when none runs.
	processes: number | null;
	ramMB: number | null;
};

// One row per runtime build known to Apple's catalogue or installed locally, newest version first, with the
// phones of each build counted in. Phones on a build that is in neither list are left out.
export function merge(
	catalogue: readonly Runtime[],
	installed: readonly Installed[],
	phones: readonly Phone[],
): Row[] {
	const local = new Set(installed.map((r) => r.build));
	const known = new Set(catalogue.map((r) => r.build));
	const runtimes = [
		...catalogue,
		...installed
			.filter((r) => !known.has(r.build))
			.map((r) => ({ ...r, name: `iOS ${r.version}`, beta: false })),
	];
	return runtimes
		.map(({ name, version, build, beta }): Row => {
			const on = phones.filter((p) => p.build === build && !p.template);
			const running = on.filter((p) => p.running);
			const ipads = on.filter((p) => p.model.startsWith("iPad")).length;
			return {
				name,
				version,
				build,
				beta,
				state: running.length
					? "running"
					: local.has(build)
						? "installed"
						: "available",
				devices: on.length,
				iphones: on.length - ipads,
				ipads,
				processes: running.length
					? running.reduce((n, p) => n + p.processes, 0)
					: null,
				ramMB: running.length
					? running.reduce((n, p) => n + p.memoryMB, 0)
					: null,
			};
		})
		.sort((a, b) => compareVersions(b.version, a.version));
}

// The rows worth showing by default: everything installed or with devices, the newest beta, and the newest
// release of each of the three newest major versions. Expects `merge`'s order (newest first).
export function pick(rows: readonly Row[]): Row[] {
	const keep = new Set<Row>();
	const beta = rows.find((r) => r.beta);
	if (beta) keep.add(beta);
	const majors = new Map<string, Row>();
	for (const r of rows) {
		const major = r.version.split(".")[0] ?? r.version;
		if (!r.beta && !majors.has(major)) majors.set(major, r);
	}
	for (const r of [...majors.values()].slice(0, 3)) keep.add(r);
	return rows.filter(
		(r) => keep.has(r) || r.state !== "available" || r.devices > 0,
	);
}

function formatRam(mb: number | null) {
	if (mb === null) return "-";
	return mb < 1024 ? `${Math.round(mb)} MB` : `${(mb / 1024).toFixed(1)} GB`;
}

// The table `simyard ls` prints: one line per row, columns padded to fit.
export function formatTable(rows: readonly Row[]): string {
	const lines = [
		["RUNTIME", "BUILD", "STATE", "DEVICES", "PROCS", "RAM"],
		...rows.map((r) => {
			const listed = r.state !== "available" || r.devices > 0;
			return [
				r.name,
				r.build,
				r.state,
				listed ? String(r.devices) : "-",
				listed ? String(r.processes ?? 0) : "-",
				formatRam(r.ramMB),
			];
		}),
	];
	const widths = lines[0]?.map((_, i) =>
		Math.max(...lines.map((l) => l[i]?.length ?? 0)),
	);
	return lines
		.map((l) =>
			l
				.map((cell, i) => cell.padEnd(widths?.[i] ?? 0))
				.join("  ")
				.trimEnd(),
		)
		.join("\n");
}

const cachePath = join(x86sim.home, "cache", "runtimes.json");

// Apple's runtimes as published by runtime-watch. Refreshes the local cache when online, falls back to it
// when offline, and to an empty list (with a warning) when neither works.
async function loadCatalogue(): Promise<Runtime[]> {
	try {
		const res = await fetch(RUNTIMES_URL, {
			signal: AbortSignal.timeout(5000),
		});
		if (!res.ok) throw new Error(`${RUNTIMES_URL}: HTTP ${res.status}`);
		const text = await res.text();
		const file = RuntimesFile.assert(JSON.parse(text));
		await mkdir(dirname(cachePath), { recursive: true });
		await writeFile(cachePath, text);
		return file.runtimes;
	} catch (online) {
		try {
			return RuntimesFile.assert(JSON.parse(await readFile(cachePath, "utf8")))
				.runtimes;
		} catch {
			console.error(
				`simyard: Apple's runtime list is unavailable (${online instanceof Error ? online.message : online}); showing local runtimes only`,
			);
			return [];
		}
	}
}

// All rows for `simyard ls`, unfiltered. Asks x86Sim about phones only when a runtime is installed.
export async function listRuntimes(): Promise<Row[]> {
	const [catalogue, installed] = await Promise.all([
		loadCatalogue(),
		x86sim.installedRuntimes(),
	]);
	const phones = installed.length ? await x86sim.phones() : [];
	return merge(catalogue, installed, phones);
}

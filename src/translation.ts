// Keeps a runtime's shared ahead-of-time translation worth having. x86Sim translates what its training profile
// names and leaves the rest to each process, every time it starts. Two things it does not do by itself:
// - A runtime it ships no placement table for (the newest betas) gets none, so none of the runtime's programs
//   and frameworks outside the dyld cache are ever in the image. `ensurePlacement` writes one before the first boot.
// - It builds the image 90 s into the first boot, from what had run by then, and never again. `refreshImage`
//   rebuilds it from the whole profile once a pool template has reached Home.
// pool.ts calls both while no phone on the runtime is running: a new table or image is only picked up by
// processes that start afterwards.
import { existsSync } from "node:fs";
import { readdir, readFile, stat, statfs, writeFile } from "node:fs/promises";
import { availableParallelism } from "node:os";
import { join } from "node:path";
import { cache, data, run } from "./x86sim.ts";

const jitCache = (build: string) => join(cache, `jc-${build}`);
const shippedTables = join(data, "cli/libexec/arm64");

// The file paths (relative to a RuntimeRoot) a placement table lists: the last field of each line.
export function placementKeys(table: string) {
	return table
		.split("\n")
		.flatMap((line) => line.trim().split(/\s+/).at(-1) || [])
		.filter((key) => !key.startsWith("/"));
}

// Writes x86Sim's placement table for a runtime that has none, from the shipped table of another runtime whose
// files this one has the most of (x86Sim reads this runtime's own files at those paths). Returns true when it
// wrote one. Call before the runtime's first boot: a new table makes the existing image and profiles stale.
export async function ensurePlacement(rt: { version: string; build: string }) {
	const table = join(jitCache(rt.build), "placement.txt");
	if ((await stat(table).catch(() => undefined))?.size) return false;
	const shipped = await readdir(shippedTables).catch((): string[] => []);
	// x86Sim copies its own table for this build at boot unless one (even an empty one) is there.
	if (shipped.includes(`placement-${rt.build}.txt`) && !existsSync(table))
		return false;
	const root = join(
		data,
		"runtimes",
		`ios-${rt.version}-${rt.build}-arm64`,
		"RuntimeRoot",
	);
	const ranked = await Promise.all(
		shipped
			.filter((name) => /^placement-.+\.txt$/.test(name))
			.map(async (name) => {
				const path = join(shippedTables, name);
				const keys = placementKeys(await readFile(path, "utf8"));
				return {
					path,
					present: keys.filter((key) => existsSync(join(root, key))).length,
				};
			}),
	);
	const best = ranked.sort((a, b) => b.present - a.present)[0];
	if (!best?.present) return false;
	await run("ctl", ["mkplacement", table, best.path], {
		env: { PLACEMENT_RUNTIME: root },
	});
	return true;
}

// The marker `refreshImage` leaves: this runtime's image was built from a complete boot.
export const imageRefreshed = (build: string) =>
	existsSync(join(jitCache(build), "aot", "simyard-refreshed"));

// Rebuilds the runtime's stale and missing image chunks from every profile recorded so far (`x86sim-aot update`)
// and marks the runtime. `device` is a stopped device folder on that runtime. Takes one to three minutes on eight
// cores; skipped, without the marker, when the disk has under 10 GB free (the image and its chunks can reach 4 GB).
export async function refreshImage(build: string, device: string) {
	const jc = jitCache(build);
	const disk = await statfs(jc);
	if (disk.bavail * disk.bsize < 10e9) return false;
	// One builder per two CPUs: each is a process translating at full speed and x86Sim's own default of 2 leaves
	// most of a host idle while someone waits for the first phone.
	const workers = Math.min(Math.max(availableParallelism() >> 1, 2), 8);
	await run("aot", [
		"--jc",
		jc,
		"--device",
		device,
		"update",
		"--workers",
		String(workers),
	]);
	await writeFile(join(jc, "aot", "simyard-refreshed"), "");
	return true;
}

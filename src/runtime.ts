// `simyard runtime install|rm`: a front for scripts/runtime.sh, which downloads an iOS runtime from Apple and
// serves it from its read-only image. `resolveRuntime` is pure; `installRuntime` is also setup's runtime step.
import { spawn } from "node:child_process";
import { mkdir, realpath, rm } from "node:fs/promises";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { listRuntimes, type Row } from "./ls.ts";
import { busyPhones } from "./pool.ts";
import { cache, home, phones, poolsOn, run } from "./x86sim.ts";

const script = fileURLToPath(new URL("../scripts/runtime.sh", import.meta.url));

// What x86Sim does on the first `take` of a runtime, so a long wait is not mistaken for a hang.
export const FIRST_USE = `The first \`simyard take\` on a new runtime builds x86Sim's code placement, translates the runtime ahead of time
and boots a pool template: about 12 minutes on an 8-core machine (iOS 27.3 beta 2 on devbox: first boot
702 s). Later takes reuse it: about 1 minute from a stopped pool, about 1 s from a warm one.`;

// The runtime a query names: "latest" (the newest Apple offers, betas included), a build ("24B8117") or a
// version ("27.2": its release, else its newest beta). `rows` in `merge`'s order (newest first).
export function resolveRuntime(rows: readonly Row[], query = "latest") {
	const found =
		query === "latest"
			? rows[0]
			: (rows.find((r) => r.build === query) ??
				rows.find((r) => r.version === query && !r.beta) ??
				rows.find((r) => r.version === query));
	if (!found)
		throw new Error(
			`No iOS runtime ${query} in Apple's list (simyard ls --all shows them all)`,
		);
	return found;
}

// Runs scripts/runtime.sh on SIMYARD_HOME with its output on this terminal.
function runtimeScript(action: "install" | "rm", build: string) {
	return new Promise<void>((resolve, reject) => {
		const child = spawn(script, [action, build], {
			env: { ...process.env, SIMYARD_HOME: home },
			stdio: ["ignore", "inherit", "inherit"],
		});
		child.on("error", reject);
		child.on("exit", (code) =>
			code === 0
				? resolve()
				: reject(new Error(`scripts/runtime.sh ${action} ${build} failed`)),
		);
	});
}

// Installs the runtime `query` names unless it is installed. Returns its row and whether it was installed now.
export async function installRuntime(query?: string) {
	const row = resolveRuntime(await listRuntimes(), query);
	if (row.state !== "available") return { row, installed: false };
	await runtimeScript("install", row.build);
	return { row, installed: true };
}

// Removes an installed runtime and what only it can use: its image, overlay and folder, the pools of phones
// that boot it, and the code x86Sim translated for it (cache/jc-BUILD, several GB). Holds take's lock
// (src/pool.ts) throughout, so no take provisions or leases a phone on it meanwhile.
export async function removeRuntime(build: string) {
	await refuseLinkedFolders();
	const dir = join(home, "pool");
	await mkdir(dir, { recursive: true });
	await new Promise<void>((resolve, reject) => {
		const child = spawn(
			"flock",
			[
				"--close",
				"--timeout",
				"1200",
				join(dir, "take.lock"),
				process.execPath,
				fileURLToPath(import.meta.url),
				"rm",
				build,
			],
			{ stdio: ["ignore", "inherit", "inherit"] },
		);
		child.on("error", reject);
		child.on("exit", (code) =>
			code === 0
				? resolve()
				: reject(new Error(`Removing ${build} failed (see above)`)),
		);
	});
}

// The removal itself, under take's lock. Refuses while a phone on the runtime runs or is leased (a stopped
// phone keeps its lease), and never forces x86Sim's pool removal.
async function removeLocked(build: string) {
	const running = (await phones()).filter(
		(p) => p.build === build && p.running,
	);
	if (running.length)
		throw new Error(
			`Phones still run on ${build}: ${running.map((p) => p.name).join(", ")}`,
		);
	const pools = await poolsOn(build);
	for (const pool of pools) {
		const busy = await busyPhones(pool);
		if (busy.length)
			throw new Error(
				`Phones on ${build} are taken: ${busy.join(", ")}. Release them first (simyard release --phone NAME).`,
			);
	}
	for (const pool of pools)
		await run("x86sim", ["pool", "down", "--delete", "--pool", pool]);
	await runtimeScript("rm", build);
	await rm(join(cache, `jc-${build}`), { recursive: true, force: true });
}

// The folders a removal acts through (take's lock, the pools, the runtime, the cache) must each be themselves,
// not a symbolic link or behind one, before anything changes: a linked one would hand another home's pool or
// cache to the removal. scripts/runtime.sh checks its own the same way. Also used by `pool rm` (src/pool.ts).
export async function refuseLinkedFolders(root = home) {
	const real = await realpath(root).catch(() => root);
	for (const folder of [
		"pool",
		"tmp",
		"x86sim",
		"x86sim/data",
		"x86sim/data/var",
		"x86sim/data/var/pool",
		"x86sim/data/runtimes",
		"x86sim/cache",
	]) {
		const path = join(root, folder);
		const resolved = await realpath(path).catch(() => undefined);
		if (resolved !== undefined && resolved !== join(real, folder))
			throw new Error(
				`Refusing to remove through ${path}: it is a symbolic link or behind one.`,
			);
	}
}

if (import.meta.main) {
	const [action, build] = process.argv.slice(2);
	if (action !== "rm" || !build) throw new Error("usage: runtime.ts rm BUILD");
	await removeLocked(build).catch((error: unknown) => {
		console.error(error instanceof Error ? error.message : error);
		process.exit(1);
	});
}

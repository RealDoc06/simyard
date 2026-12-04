// The one place that knows how to call the pinned x86Sim release. CLI commands and the MCP server read devices
// and runtimes through the functions below and never build x86Sim paths or environments themselves.
import { execFile } from "node:child_process";
import { mkdir, readdir, readFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import { type } from "arktype";
import { parseUpstreamPins } from "./upstream.ts";

// Everything simyard keeps on disk: x86Sim, its data, Apple's runtimes, caches.
export const home =
	process.env.SIMYARD_HOME ?? join(homedir(), ".local/share/simyard");

const pins = parseUpstreamPins(
	JSON.parse(
		await readFile(new URL("../upstream.json", import.meta.url), "utf8"),
	),
);
const version = pins.x86sim.release.replace(/^v/, "");
const appImage = join(home, "x86sim", `x86sim-${version}-x86_64.AppImage`);
const data = join(home, "x86sim", "data");

const env = {
	...process.env,
	X86SIM_DATA: data,
	X86SIM_CACHE: join(home, "x86sim", "cache"),
	X86SIM_APPLESIM: join(data, "applesim"),
	X86SIM_DARLING_MODE: "userns",
	TMPDIR: join(home, "tmp"),
	XDG_CONFIG_HOME: join(home, "x86sim", "xdg-config"),
	XDG_CACHE_HOME: join(home, "x86sim", "xdg-cache"),
};

// Runs one of the AppImage's tools and returns its stdout. `tool` is "x86sim" (devices, apps, screen) or "aot"
// (x86sim-aot: start, stop and status of phones). Throws with x86Sim's stderr when the command fails.
export async function run(tool: "x86sim" | "aot", args: readonly string[]) {
	await mkdir(env.TMPDIR, { recursive: true });
	try {
		const { stdout } = await promisify(execFile)(appImage, [tool, ...args], {
			env,
			maxBuffer: 64 * 1024 * 1024,
		});
		return stdout;
	} catch (error) {
		const e = error as { stderr?: string; message: string };
		throw new Error(
			`x86sim ${tool} ${args.join(" ")} failed: ${e.stderr?.trim() || e.message}`,
		);
	}
}

// x86Sim names a runtime's folder `<platform>-<version>-<build>-<arch>`, e.g. ios-27.2-24B8117-arm64.
function parseRuntimeDir(dir: string) {
	const m = /^ios-([\d.]+)-([A-Za-z0-9]+)-arm64$/.exec(dir.trim());
	return m?.[1] && m[2] ? { version: m[1], build: m[2] } : undefined;
}

// iOS runtimes present in x86Sim's runtimes/ folder. Read from the folder names because x86Sim's own listing
// (`device runtimes`) hides a runtime while its image is not mounted, and that is still an installed runtime.
export async function installedRuntimes() {
	const dirs = await readdir(join(data, "runtimes")).catch(() => []);
	return dirs.flatMap((d) => parseRuntimeDir(d) ?? []);
}

// One phone as `x86sim-aot sim status --json` reports it. Only the fields simyard reads.
const Status = type({
	name: "string",
	model: "string",
	// "off" | "starting" | "running" | "stopping" | "unresponsive"
	state: "string",
	// PSS of the phone's own processes, without the GPU helper
	memory_mb: "number",
	// PSS of the GPU helper (mtlvk), shared by `gpu_shared_by` running phones
	gpu_memory_mb: "number | null",
	gpu_shared_by: "number | null",
	processes: "number",
	path: "string",
}).array();

export type Phone = Awaited<ReturnType<typeof phones>>[number];

// Every phone x86Sim knows, with the runtime build it boots and, while running, its memory and process count.
// Samples for about a second (x86Sim measures CPU over that time).
export async function phones() {
	const status = Status.assert(
		JSON.parse(await run("aot", ["sim", "status", "--json"])),
	);
	return Promise.all(
		status.map(async (s) => {
			const dir = await readFile(join(s.path, "runtime"), "utf8").catch(
				() => "",
			);
			return {
				name: s.name,
				model: s.model,
				build: parseRuntimeDir(dir)?.build,
				running: s.state !== "off",
				processes: s.processes,
				// The shared GPU helper split evenly, so a sum over phones counts it once.
				memoryMB:
					s.memory_mb +
					(s.gpu_memory_mb ?? 0) / Math.max(s.gpu_shared_by ?? 1, 1),
			};
		}),
	);
}

// The one place that knows how to call the pinned x86Sim release. CLI commands and the MCP server read devices
// and runtimes through the functions below and never build x86Sim paths or environments themselves.
import { execFile, spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { mkdir, readdir, readFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { type } from "arktype";
import { scheduleIdleFreeze, thawPhone } from "./freeze.ts";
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

const scripts = fileURLToPath(new URL("../scripts/", import.meta.url));
const systemPath = process.env.PATH ?? "/usr/bin:/bin";
const env = {
	...process.env,
	X86SIM_DATA: data,
	X86SIM_DEV_HOME: join(home, "x86sim", "dev"),
	PATH: [
		...(existsSync("/dev/nvidiactl") ? [] : [join(scripts, "cpu-ffmpeg")]),
		systemPath,
		join(home, "tools", "apfs-build"),
		join(home, "tools/debian/usr/bin"),
	].join(":"),
	X86SIM_CACHE: join(home, "x86sim", "cache"),
	X86SIM_APPLESIM: join(data, "applesim"),
	X86SIM_DARLING_MODE: "userns",
	X86SIM_PREFIX: join(scripts, "userns"),
	TMPDIR: join(home, "tmp"),
	XDG_CONFIG_HOME: join(home, "x86sim", "xdg-config"),
	XDG_CACHE_HOME: join(home, "x86sim", "xdg-cache"),
};

// The AppImage and the environment above, for callers that run x86Sim with their own stdio or additions to the
// environment (setup: the Apple sign-in at a terminal, toolchain installs, builds with a relocated toolchain).
export const appImageCommand = { file: appImage, env } as const;

function phoneArg(args: readonly string[]): string | undefined {
	const flagIdx = args.indexOf("--phone");
	if (flagIdx >= 0 && args[flagIdx + 1]) return args[flagIdx + 1];
	if (args[0] === "stop" && args[1]) return args[1];
	return undefined;
}

// Runs one of the AppImage's tools and returns its stdout. `tool` is "x86sim" (devices, apps, screen) or "aot"
// (x86sim-aot: start, stop and status of phones). Throws with x86Sim's stderr when the command fails.
export async function run(tool: "x86sim" | "aot", args: readonly string[]) {
	await mkdir(env.TMPDIR, { recursive: true });
	const target = tool === "x86sim" ? phoneArg(args) : undefined;
	if (target) await thawPhone(target);
	try {
		const { stdout } = await promisify(execFile)(appImage, [tool, ...args], {
			env,
			maxBuffer: 64 * 1024 * 1024,
		});
		if (target && args[0] !== "stop") await scheduleIdleFreeze(target);
		return stdout;
	} catch (error) {
		const e = error as { stderr?: string; message: string };
		throw new Error(
			`x86sim ${tool} ${args.join(" ")} failed: ${e.stderr?.trim() || e.message}`,
		);
	}
}

// Builds the project in `dir` for the simulator with `x86sim dev build` (one build at a time; x86Sim holds the
// lock). `scheme` selects an Xcode scheme. Returns the .app path (x86Sim's last stdout line), or the build log.
export async function devBuild(dir: string, scheme?: string) {
	await mkdir(env.TMPDIR, { recursive: true });
	try {
		const { stdout } = await promisify(execFile)(
			appImage,
			["x86sim", "dev", "build", dir],
			{
				env: scheme ? { ...env, XCODE_SCHEME: scheme } : env,
				maxBuffer: 64 * 1024 * 1024,
			},
		);
		const app = stdout.trim().split("\n").at(-1) ?? "";
		if (!app.endsWith(".app")) return { ok: false, log: stdout } as const;
		return { ok: true, app } as const;
	} catch (error) {
		const e = error as { stdout?: string; stderr?: string; message: string };
		return {
			ok: false,
			log: [e.stdout, e.stderr || e.message].join("\n"),
		} as const;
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
	"input?": "string | null",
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
				input: s.input,
				processes: s.processes,
				// The shared GPU helper split evenly, so a sum over phones counts it once.
				memoryMB:
					s.memory_mb +
					(s.gpu_memory_mb ?? 0) / Math.max(s.gpu_shared_by ?? 1, 1),
			};
		}),
	);
}

// The recorder runs after AppRun has selected and exported the matching release payload.
export function spawnRecorder(phone: string, path: string, logFd: number) {
	const app = process.env.X86SIM_APP;
	if (!app) throw new Error("Missing AppImage environment");
	return spawn(
		join(app, "tools/launcher/target/release/x86sim"),
		[
			"--phone",
			phone,
			"io",
			"recordVideo",
			"--fps",
			"30",
			"--secs",
			"300",
			path,
		],
		{ detached: true, stdio: ["ignore", logFd, logFd] },
	);
}

export function deviceUrl(url: string) {
	const bridge = join(
		env.X86SIM_APPLESIM,
		"Platforms/iphoneos/usr/libexec/CoreSimulatorBridge",
	);
	return existsSync(bridge) ? url : `ls ${url}`;
}

// The AppImage shell sets the same runtime environment as its CLI.
export async function record(phone: string, path?: string) {
	await thawPhone(phone);
	const dir = join(home, "recordings");
	await mkdir(dir, { recursive: true, mode: 0o700 });
	const worker = fileURLToPath(new URL("./record.ts", import.meta.url));
	const args = [
		"shell",
		"-c",
		'exec flock --close "$1" "$2" "$3" "$4" "$5" "$6"',
		"simyard",
		join(dir, `${phone}.lock`),
		process.execPath,
		worker,
		dir,
		phone,
		path ?? "",
	];
	const { stdout } = await promisify(execFile)(appImage, args, {
		env: { ...env, SHELL: "/bin/sh" },
	});
	if (!path) await scheduleIdleFreeze(phone);
	return JSON.parse(stdout) as unknown;
}

// End an outstanding recording before handing the device to another lease.
export async function finishRecording(phone: string) {
	if (existsSync(join(home, "recordings", `${phone}.json`)))
		await record(phone);
}

// Darwin counts the guest-visible GPU socket name including its host path.
export function checkPoolPath(pool: string) {
	const socket = join(
		"/Volumes/SystemRoot",
		data,
		"var",
		`run-a64-${pool}-template`,
		"mtlvk.sock",
	);
	if (Buffer.byteLength(socket) > 103)
		throw new Error(
			`Metal socket exceeds Darwin's 103-byte limit. Use a shorter SIMYARD_HOME: ${socket}`,
		);
}

export async function poolNames() {
	const dir = join(data, "var", "pool");
	if (!existsSync(dir)) return [];
	return (await readdir(dir))
		.filter((n) => /^s[a-f0-9]{7}\.json$/.test(n))
		.map((n) => n.slice(0, -5));
}

export async function mountRuntime(version: string, build: string) {
	const root = join(
		data,
		"runtimes",
		`ios-${version}-${build}-arm64`,
		"RuntimeRoot/System/Library/CoreServices/SystemVersion.plist",
	);
	if (existsSync(root)) return;
	const generic = join(scripts, "runtime.sh");
	if (home !== join(homedir(), ".local/share/simyard"))
		throw new Error(`Mount ${build} in ${home} before taking a phone.`);
	if (existsSync(generic))
		await promisify(execFile)(generic, ["mount", build], { env });
	else if (build === "24B8117")
		await promisify(execFile)(
			join(scripts, "prepare-baseline-runtime.sh"),
			["mount"],
			{ env },
		);
	else
		throw new Error(
			`Runtime ${build} needs scripts/runtime.sh mount ${build}.`,
		);
	if (!existsSync(root))
		throw new Error(`Runtime ${build} is still unavailable after mount`);
}

// Upstream's MCP tools preserve literal text and return the settled screen with the action.
export async function agentAction(name: string, args: Record<string, unknown>) {
	const target = typeof args.phone === "string" ? args.phone : undefined;
	if (target) await thawPhone(target);
	const { Client } = await import("@modelcontextprotocol/sdk/client/index.js");
	const { StdioClientTransport } = await import(
		"@modelcontextprotocol/sdk/client/stdio.js"
	);
	const client = new Client({ name: "simyard", version: "0.0.0" });
	const transport = new StdioClientTransport({
		command: appImage,
		args: ["mcp"],
		env: Object.fromEntries(
			Object.entries(env).filter(
				(entry): entry is [string, string] => typeof entry[1] === "string",
			),
		),
	});
	try {
		await client.connect(transport);
		const result = await client.callTool({ name, arguments: args }, undefined, {
			timeout: 120_000,
		});
		const data = type({
			content: type({ type: "'text'", text: "string" }).array(),
			"isError?": "boolean",
			"structuredContent?": type({ "text?": "string" }),
		}).assert(result);
		const message =
			data.structuredContent?.text ??
			data.content.map((c) => c.text).join("\n");
		if (data.isError) throw new Error(message);
		if (target) await scheduleIdleFreeze(target);
		return message;
	} finally {
		await client.close();
	}
}

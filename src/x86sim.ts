// The one place that knows how to call the pinned x86Sim release. CLI commands and the MCP server read devices
// and runtimes through the functions below and never build x86Sim paths or environments themselves.
import { type ChildProcess, execFile, spawn } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { mkdir, readdir, readFile, realpath } from "node:fs/promises";
import { createConnection } from "node:net";
import { homedir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { fileURLToPath } from "node:url";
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
export const data = join(home, "x86sim", "data");
const cache = join(home, "x86sim", "cache");
const appDir = join(data, "app", version);
const releaseBin = join(appDir, "tools/launcher/target/release");

const scripts = fileURLToPath(new URL("../scripts/", import.meta.url));
const systemPath = process.env.PATH ?? "/usr/bin:/bin";
const basePathEntries = [
	...(existsSync("/dev/nvidiactl") ? [] : [join(scripts, "cpu-ffmpeg")]),
	systemPath,
	join(home, "tools", "apfs-build"),
	join(home, "tools/debian/usr/bin"),
];

// Environment shared by AppImage and direct payload invocations.
// Full visual fidelity is preserved: only disk/AOT/scanout knobs that do not alter what is drawn are tuned.
const env = {
	...process.env,
	X86SIM_DATA: data,
	X86SIM_DEV_HOME: join(home, "x86sim", "dev"),
	PATH: basePathEntries.join(":"),
	X86SIM_CACHE: cache,
	X86SIM_APPLESIM: join(data, "applesim"),
	X86SIM_DARLING_MODE: "userns",
	X86SIM_PREFIX: join(scripts, "userns"),
	TMPDIR: join(home, "tmp"),
	XDG_CONFIG_HOME: join(home, "x86sim", "xdg-config"),
	XDG_CACHE_HOME: join(home, "x86sim", "xdg-cache"),
	// Skip the 90-125 s synchronous app-tier AOT rebuild on install/uninstall; apps still share the runtime AOT image.
	X86SIM_APP_AOT: process.env.X86SIM_APP_AOT ?? "0",
	// Keep the per-device systemd scope (for cgroup.freeze and memory caps) without throttling boot I/O to 40 MB/s.
	X86SIM_IO_MAX: process.env.X86SIM_IO_MAX ?? "1G",
	X86SIM_IO_IOPS: process.env.X86SIM_IO_IOPS ?? "100000",
	X86SIM_CPU_WEIGHT: process.env.X86SIM_CPU_WEIGHT ?? "100",
	// Cap frame ring scanout at 30 Hz (matches v1 30 fps recording cap at native fidelity).
	SIMFB_HZ: process.env.SIMFB_HZ ?? "30",
	// All tools read the shared-memory frame ring; skip the legacy 12.7 MB framebuffer.bgra disk dump every 2 s.
	SIMFB_OUT: process.env.SIMFB_OUT ?? "/dev/null",
	X86SIM_MIN_FREE_MEM: process.env.X86SIM_MIN_FREE_MEM ?? "1G",
	X86SIM_POOL_RESERVE_MB: process.env.X86SIM_POOL_RESERVE_MB ?? "1024",
	X86SIM_AOT_AUTOUPDATE: process.env.X86SIM_AOT_AUTOUPDATE ?? "0",
};

// The AppImage and the environment above, for callers that run x86Sim with their own stdio or additions to the
// environment (setup: the Apple sign-in at a terminal, toolchain installs, builds with a relocated toolchain).
export const appImageCommand = { file: appImage, env } as const;

type ToolName = "x86sim" | "aot" | "mcp";

const toolBinaryNames: Record<ToolName, string> = {
	x86sim: "x86sim",
	aot: "x86sim-aot",
	mcp: "x86sim-mcp",
};

// When the AppImage payload is already unpacked under data/app/<version>, mirror AppRun's exports and run the binary
// directly to avoid mounting the squashfs FUSE image on every CLI or MCP call.
export function resolveToolCommand(
	tool: ToolName,
	args: readonly string[],
	override?: { appDir?: string; data?: string; cache?: string },
): { command: string; args: string[]; env: NodeJS.ProcessEnv } {
	const dir = override?.appDir ?? appDir;
	const root = override?.data ?? data;
	const scratch = override?.cache ?? cache;
	const bin = join(dir, "tools/launcher/target/release", toolBinaryNames[tool]);
	const complete = join(dir, ".complete");
	if (existsSync(complete) && existsSync(bin)) {
		const darlingIdPath = join(dir, "DARLING_ID");
		const darlingId = existsSync(darlingIdPath)
			? readFileSync(darlingIdPath, "utf8").trim()
			: undefined;
		const directEnv: NodeJS.ProcessEnv = {
			...env,
			X86SIM_ROOT: root,
			X86SIM_SCRATCH: scratch,
			X86SIM_APP: dir,
			X86SIM_VERSION: version,
			A64_PREFIX_HEAL: "0",
			PATH: `${join(dir, "bin")}:${env.PATH ?? systemPath}`,
			...(darlingId ? { X86SIM_DARLING_ID: darlingId } : {}),
		};
		return { command: bin, args: [...args], env: directEnv };
	}
	return { command: appImage, args: [tool, ...args], env };
}

// Runs one of the AppImage's tools and returns its stdout. `tool` is "x86sim" (devices, apps, screen) or "aot"
// (x86sim-aot: start, stop and status of phones). Throws with x86Sim's stderr when the command fails.
export async function run(tool: "x86sim" | "aot", args: readonly string[]) {
	await mkdir(env.TMPDIR ?? join(home, "tmp"), { recursive: true });
	const resolved = resolveToolCommand(tool, args);
	try {
		const { stdout } = await promisify(execFile)(
			resolved.command,
			resolved.args,
			{
				env: resolved.env,
				maxBuffer: 64 * 1024 * 1024,
			},
		);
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
	await mkdir(env.TMPDIR ?? join(home, "tmp"), { recursive: true });
	const resolved = resolveToolCommand("x86sim", ["dev", "build", dir]);
	try {
		const { stdout } = await promisify(execFile)(
			resolved.command,
			resolved.args,
			{
				env: scheme ? { ...resolved.env, XCODE_SCHEME: scheme } : resolved.env,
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
export function parseRuntimeDir(dir: string) {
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

export type Phone = {
	name: string;
	model: string;
	build: string | undefined;
	running: boolean;
	input: string | null | undefined;
	processes: number;
	memoryMB: number;
};

// Cached map from Apple model identifier ("iPhone18,1") to display name ("iPhone 17 Pro").
let modelNamesCache: Map<string, string> | undefined;
async function modelNames(): Promise<Map<string, string>> {
	if (modelNamesCache) return modelNamesCache;
	const map = new Map<string, string>();
	try {
		const raw = JSON.parse(
			await readFile(join(data, "cli/lib/devicetypes-a64.json"), "utf8"),
		) as Record<string, { model?: string }>;
		for (const [name, entry] of Object.entries(raw)) {
			if (entry?.model && !map.has(entry.model)) map.set(entry.model, name);
		}
	} catch {
		// Fall back to the raw identifier when the table is not unpacked yet.
	}
	modelNamesCache = map;
	return map;
}

export function defaultDeviceName(folder: string): string {
	const sfx = folder.startsWith("device-a64")
		? folder.slice("device-a64".length)
		: "";
	const trimmed = sfx.replace(/^-+/, "").replace(/[-_]/g, " ").trim();
	if (!trimmed) return "Main device";
	if (trimmed.length <= 2) return `Device ${trimmed.toUpperCase()}`;
	return (trimmed[0]?.toUpperCase() ?? "") + trimmed.slice(1);
}

async function readPssMB(pid: number): Promise<number> {
	const text = await readFile(`/proc/${pid}/smaps_rollup`, "utf8").catch(
		() => "",
	);
	const m = /^Pss:\s+(\d+)\s+kB/m.exec(text);
	return m?.[1] ? Number(m[1]) / 1024 : 0;
}

async function isCgroupFrozen(pid: number): Promise<boolean> {
	const cg = await readFile(`/proc/${pid}/cgroup`, "utf8").catch(() => "");
	const line = cg.split("\n").find((l) => l.startsWith("0::"));
	if (!line) return false;
	const path = line.slice(3).trim();
	if (!path) return false;
	const val = await readFile(
		join("/sys/fs/cgroup", path, "cgroup.freeze"),
		"utf8",
	).catch(() => "");
	return val.trim() === "1";
}

// Probes host/indigohid's input socket (matches x86Sim health.rs) with a short timeout.
async function probeInputSocket(
	sockPath: string,
	timeoutMs = 500,
): Promise<string | undefined> {
	if (!existsSync(sockPath)) {
		const hid = join(
			env.X86SIM_APPLESIM ?? join(data, "applesim"),
			"Library/PrivateFrameworks/SimulatorHID.framework",
		);
		return existsSync(hid) ? undefined : "none: Apple SimulatorHID missing";
	}
	const target = await realpath(sockPath).catch(() => sockPath);
	return new Promise((resolve) => {
		let done = false;
		const finish = (val: string | undefined) => {
			if (done) return;
			done = true;
			clearTimeout(timer);
			socket.destroy();
			resolve(val);
		};
		const socket = createConnection(target);
		const timer = setTimeout(
			() => finish("down: input socket did not answer"),
			timeoutMs,
		);
		let buf = "";
		socket.on("connect", () => {
			socket.write("ping\n");
		});
		socket.on("data", (chunk) => {
			buf += chunk.toString("utf8");
			if (buf.includes("\n")) {
				const reply = buf.trim();
				if (reply === "pong hid=1") finish("ready");
				else if (reply === "pong hid=0")
					finish("socket up, Apple's SimulatorHID not registered");
				else finish(`down: input socket answered ${JSON.stringify(reply)}`);
			}
		});
		socket.on("error", () => finish("down: nothing listens on input socket"));
		socket.on("end", () => finish(undefined));
	});
}

type ProcInfo = {
	pid: number;
	ppid: number;
	comm: string;
	cmdline: string;
};

async function scanProc(): Promise<Map<number, ProcInfo>> {
	const entries = await readdir("/proc").catch(() => []);
	const pids = entries.filter((e) => /^\d+$/.test(e)).map((e) => Number(e));
	const map = new Map<number, ProcInfo>();
	await Promise.all(
		pids.map(async (pid) => {
			const stat = await readFile(`/proc/${pid}/stat`, "utf8").catch(() => "");
			if (!stat) return;
			const open = stat.indexOf("(");
			const close = stat.lastIndexOf(")");
			if (open < 0 || close <= open) return;
			const comm = stat.slice(open + 1, close);
			const fields = stat.slice(close + 2).split(" ");
			const ppid = Number(fields[1] ?? 0);
			let cmdline = "";
			if (
				comm === "launchd_sim" ||
				comm === "darlingserver" ||
				comm === "mtlvk" ||
				comm === "x86sim-boot"
			) {
				cmdline = (
					await readFile(`/proc/${pid}/cmdline`, "utf8").catch(() => "")
				).replace(/\0/g, " ");
			}
			map.set(pid, { pid, ppid, comm, cmdline });
		}),
	);
	return map;
}

// Fast /proc-based status scan matching x86sim-aot sim status without its 1,000 ms CPU sampling sleep.
// Falls back to `x86sim-aot sim status --json` if /proc is unavailable.
export async function phones(): Promise<Phone[]> {
	if (!existsSync("/proc")) {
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
					memoryMB:
						s.memory_mb +
						(s.gpu_memory_mb ?? 0) / Math.max(s.gpu_shared_by ?? 1, 1),
				};
			}),
		);
	}

	const varDir = join(data, "var");
	const dirEntries = await readdir(varDir).catch(() => []);
	const deviceFolders = dirEntries
		.filter((name) => name.startsWith("device-a64"))
		.sort();
	if (!deviceFolders.length) return [];

	const [procs, namesByModel] = await Promise.all([scanProc(), modelNames()]);
	const children = new Map<number, number[]>();
	for (const p of procs.values()) {
		let list = children.get(p.ppid);
		if (!list) {
			list = [];
			children.set(p.ppid, list);
		}
		list.push(p.pid);
	}

	// Pre-read A64_DEVICE from any active x86sim-boot processes.
	const bootingDevices = new Set<string>();
	await Promise.all(
		[...procs.values()]
			.filter((p) => p.comm === "x86sim-boot")
			.map(async (p) => {
				const raw = await readFile(`/proc/${p.pid}/environ`, "utf8").catch(
					() => "",
				);
				for (const kv of raw.split("\0")) {
					if (kv.startsWith("A64_DEVICE=")) {
						const dev = kv.slice("A64_DEVICE=".length);
						bootingDevices.add(dev);
						const real = await realpath(dev).catch(() => "");
						if (real) bootingDevices.add(real);
					}
				}
			}),
	);

	// Track shared mtlvk usage across all running phones so each helper's PSS is split evenly.
	const gpuUsers = new Map<number, number>();
	const gpuPss = new Map<number, number>();

	type Intermediate = {
		name: string;
		model: string;
		build: string | undefined;
		running: boolean;
		input: string | null | undefined;
		processes: number;
		ownMemoryMB: number;
		gpuPid: number | undefined;
	};

	const rawPhones = await Promise.all(
		deviceFolders.map(async (folder): Promise<Intermediate | null> => {
			const devDir = join(varDir, folder);
			if (
				!existsSync(join(devDir, "sim.env")) &&
				!existsSync(join(devDir, "runtime"))
			)
				return null;
			const realDevDir = await realpath(devDir).catch(() => devDir);
			const [nameFile, modelFile, runtimeFile, simEnvFile] = await Promise.all([
				readFile(join(devDir, "name"), "utf8").catch(() => ""),
				readFile(join(devDir, "model"), "utf8").catch(() => ""),
				readFile(join(devDir, "runtime"), "utf8").catch(() => ""),
				readFile(join(devDir, "sim.env"), "utf8").catch(() => ""),
			]);
			const name = nameFile.trim() || defaultDeviceName(folder);
			const modelId =
				simEnvFile
					.split("\n")
					.find((l) => l.startsWith("SIMULATOR_MODEL_IDENTIFIER="))
					?.slice("SIMULATOR_MODEL_IDENTIFIER=".length)
					.trim() ?? "";
			const model =
				modelFile.trim() || namesByModel.get(modelId) || modelId || "iPhone";
			const rtDir = runtimeFile.trim() || "ios-27.2-24B8117-arm64";
			const build = parseRuntimeDir(rtDir)?.build;

			const markers = [
				`/Volumes/SystemRoot${devDir}/data/var/run/launchd_bootstrap.plist`,
				...(realDevDir !== devDir
					? [
							`/Volumes/SystemRoot${realDevDir}/data/var/run/launchd_bootstrap.plist`,
						]
					: []),
			];
			let launchdPid: number | undefined;
			for (const p of procs.values()) {
				if (
					p.comm === "launchd_sim" &&
					markers.some((m) => p.cmdline.includes(m))
				) {
					launchdPid = p.pid;
					break;
				}
			}

			const isBooting =
				bootingDevices.has(devDir) || bootingDevices.has(realDevDir);
			if (!launchdPid) {
				return {
					name,
					model,
					build,
					running: isBooting,
					input: undefined,
					processes: 0,
					ownMemoryMB: 0,
					gpuPid: undefined,
				};
			}

			const pidSet = new Set<number>();
			const stack = [launchdPid];
			while (stack.length) {
				const cur = stack.pop();
				if (cur === undefined || pidSet.has(cur)) continue;
				pidSet.add(cur);
				const kids = children.get(cur);
				if (kids) stack.push(...kids);
			}
			let darlingPid: number | undefined;
			let cur = procs.get(launchdPid)?.ppid ?? 0;
			while (cur > 1) {
				const info = procs.get(cur);
				if (!info) break;
				pidSet.add(cur);
				if (info.comm === "darlingserver") {
					darlingPid = cur;
					break;
				}
				cur = info.ppid;
			}

			let gpuPid: number | undefined;
			if (darlingPid) {
				const rawEnv = await readFile(
					`/proc/${darlingPid}/environ`,
					"utf8",
				).catch(() => "");
				const sock = rawEnv
					.split("\0")
					.find((kv) => kv.startsWith("X86SIM_MTLVK_SOCKET="))
					?.slice("X86SIM_MTLVK_SOCKET=".length);
				if (sock) {
					for (const p of procs.values()) {
						if (p.comm === "mtlvk" && p.cmdline.split(" ").includes(sock)) {
							gpuPid = p.pid;
							break;
						}
					}
				}
			}
			if (gpuPid !== undefined) {
				gpuUsers.set(gpuPid, (gpuUsers.get(gpuPid) ?? 0) + 1);
			}

			const pssValues = await Promise.all([...pidSet].map(readPssMB));
			const ownMemoryMB = pssValues.reduce((sum, v) => sum + v, 0);

			let input: string | undefined;
			if (existsSync(join(devDir, ".home-reached"))) {
				const frozen = darlingPid ? await isCgroupFrozen(darlingPid) : false;
				// Do not block probing simhid.sock on a frozen phone; it is thawed before any action.
				input = frozen
					? "ready"
					: await probeInputSocket(join(devDir, "data/simhid.sock"));
			}

			return {
				name,
				model,
				build,
				running: true,
				input,
				processes: pidSet.size,
				ownMemoryMB,
				gpuPid,
			};
		}),
	);

	await Promise.all(
		[...gpuUsers.keys()].map(async (pid) => {
			gpuPss.set(pid, await readPssMB(pid));
		}),
	);

	return rawPhones
		.filter((p): p is Intermediate => p !== null)
		.map((p) => {
			const gpuShare =
				p.gpuPid !== undefined
					? (gpuPss.get(p.gpuPid) ?? 0) /
						Math.max(gpuUsers.get(p.gpuPid) ?? 1, 1)
					: 0;
			return {
				name: p.name,
				model: p.model,
				build: p.build,
				running: p.running,
				input: p.input,
				processes: p.processes,
				memoryMB: Math.round((p.ownMemoryMB + gpuShare) * 10) / 10,
			};
		});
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
		env.X86SIM_APPLESIM ?? join(data, "applesim"),
		"Platforms/iphoneos/usr/libexec/CoreSimulatorBridge",
	);
	return existsSync(bridge) ? url : `ls ${url}`;
}

// Runs the per-phone recording worker under flock with the unpacked payload environment.
export async function record(phone: string, path?: string) {
	const dir = join(home, "recordings");
	await mkdir(dir, { recursive: true, mode: 0o700 });
	const worker = fileURLToPath(new URL("./record.ts", import.meta.url));
	const lock = join(dir, `${phone}.lock`);
	const resolved = resolveToolCommand("x86sim", []);
	if (existsSync(join(appDir, ".complete")) && existsSync(releaseBin)) {
		const { stdout } = await promisify(execFile)(
			"flock",
			["--close", lock, process.execPath, worker, dir, phone, path ?? ""],
			{ env: resolved.env },
		);
		return JSON.parse(stdout) as unknown;
	}
	const args = [
		"shell",
		"-c",
		'exec flock --close "$1" "$2" "$3" "$4" "$5" "$6"',
		"simyard",
		lock,
		process.execPath,
		worker,
		dir,
		phone,
		path ?? "",
	];
	const { stdout } = await promisify(execFile)(appImage, args, {
		env: { ...env, SHELL: "/bin/sh" },
	});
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

// Persistent JSON-RPC 2.0 client over x86sim-mcp stdio. Kept warm across calls in long-lived MCP sessions and
// unref'd between calls so one-shot CLI invocations exit immediately without leaving stray processes.
type PendingCall = {
	resolve: (result: unknown) => void;
	reject: (error: Error) => void;
	timer: ReturnType<typeof setTimeout>;
};

const McpToolResult = type({
	content: type({ type: "'text'", text: "string" }).array(),
	"isError?": "boolean",
	"structuredContent?": type({ "text?": "string" }),
});

type Refable = { ref?: () => void; unref?: () => void };

class PersistentMcp {
	private child: ChildProcess | null = null;
	private nextId = 1;
	private pending = new Map<number, PendingCall>();
	private stderrTail: string[] = [];
	private exitHooked = false;

	private setReferenced(active: boolean) {
		if (!this.child) return;
		const targets: (Refable | null | undefined)[] = [
			this.child,
			this.child.stdin as unknown as Refable | null,
			this.child.stdout as unknown as Refable | null,
			this.child.stderr as unknown as Refable | null,
		];
		for (const target of targets) {
			if (active) target?.ref?.();
			else target?.unref?.();
		}
	}

	private ensureStarted() {
		if (this.child && this.child.exitCode === null && !this.child.killed)
			return this.child;
		const resolved = resolveToolCommand("mcp", []);
		const child = spawn(resolved.command, resolved.args, {
			env: resolved.env,
			stdio: ["pipe", "pipe", "pipe"],
		});
		this.child = child;
		this.stderrTail = [];

		if (child.stderr) {
			const errLines = createInterface({ input: child.stderr });
			errLines.on("line", (line) => {
				this.stderrTail.push(line);
				if (this.stderrTail.length > 20) this.stderrTail.shift();
			});
		}

		if (child.stdout) {
			const lines = createInterface({ input: child.stdout });
			lines.on("line", (line) => {
				if (!line.trim()) return;
				let msg: {
					id?: number;
					result?: unknown;
					error?: { message?: string };
				};
				try {
					msg = JSON.parse(line) as typeof msg;
				} catch {
					return;
				}
				if (typeof msg.id !== "number") return;
				const req = this.pending.get(msg.id);
				if (!req) return;
				this.pending.delete(msg.id);
				clearTimeout(req.timer);
				if (this.pending.size === 0) this.setReferenced(false);
				if (msg.error)
					req.reject(new Error(msg.error.message || "x86sim-mcp error"));
				else req.resolve(msg.result);
			});
		}

		const failAll = (reason: string) => {
			if (this.child === child) this.child = null;
			for (const [id, req] of this.pending) {
				this.pending.delete(id);
				clearTimeout(req.timer);
				req.reject(new Error(reason));
			}
		};
		child.on("error", (err) => failAll(`x86sim-mcp failed: ${err.message}`));
		child.on("exit", (code, signal) => {
			const tail = this.stderrTail.join("\n").trim();
			failAll(
				`x86sim-mcp exited (${signal ?? code ?? "unknown"})${tail ? `: ${tail}` : ""}`,
			);
		});

		if (!this.exitHooked) {
			this.exitHooked = true;
			process.once("beforeExit", () => this.close());
		}
		return child;
	}

	async call(
		name: string,
		args: Record<string, unknown>,
		timeoutMs = 120_000,
	): Promise<unknown> {
		const child = this.ensureStarted();
		const id = this.nextId++;
		return new Promise((resolve, reject) => {
			const timer = setTimeout(() => {
				this.pending.delete(id);
				if (this.pending.size === 0) this.setReferenced(false);
				reject(new Error(`x86sim-mcp ${name} timed out after ${timeoutMs} ms`));
			}, timeoutMs);
			this.pending.set(id, { resolve, reject, timer });
			this.setReferenced(true);
			const payload = `${JSON.stringify({
				jsonrpc: "2.0",
				id,
				method: "tools/call",
				params: { name, arguments: args },
			})}\n`;
			child.stdin?.write(payload, (err) => {
				if (!err) return;
				const req = this.pending.get(id);
				if (!req) return;
				this.pending.delete(id);
				clearTimeout(req.timer);
				if (this.pending.size === 0) this.setReferenced(false);
				reject(new Error(`x86sim-mcp write failed: ${err.message}`));
			});
		});
	}

	close() {
		const child = this.child;
		this.child = null;
		if (!child) return;
		try {
			child.stdin?.end();
		} catch {
			// Ignore already-closed stdin.
		}
		if (child.exitCode === null && !child.killed) child.kill("SIGTERM");
	}
}

const mcpClient = new PersistentMcp();

// Upstream's MCP tools preserve literal text and return the settled screen with the action.
export async function agentAction(name: string, args: Record<string, unknown>) {
	const result = await mcpClient.call(name, args, 120_000);
	const parsed = McpToolResult.assert(result);
	const message =
		parsed.structuredContent?.text ??
		parsed.content.map((c) => c.text).join("\n");
	if (parsed.isError) throw new Error(message);
	return message;
}

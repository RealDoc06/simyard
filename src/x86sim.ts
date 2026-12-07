// The one place that knows how to call the pinned x86Sim release. CLI commands and the MCP server read devices
// and runtimes through the functions below and never build x86Sim paths or environments themselves.
import { execFile, spawn } from "node:child_process";
import {
	accessSync,
	constants,
	existsSync,
	readFileSync,
	realpathSync,
} from "node:fs";
import { mkdir, readdir, readFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { type } from "arktype";
import { parseUpstreamPins } from "./upstream.ts";

// Everything simyard keeps on disk: x86Sim, its data, Apple's runtimes, caches.
export const defaultHome = join(homedir(), ".local/share/simyard");
// SIMYARD_HOME, absolute (an empty one means the default); scripts get this exact path.
export const home = resolve(process.env.SIMYARD_HOME || defaultHome);

const pins = parseUpstreamPins(
	JSON.parse(
		await readFile(new URL("../upstream.json", import.meta.url), "utf8"),
	),
);
const version = pins.x86sim.release.replace(/^v/, "");
const appImage = join(home, "x86sim", `x86sim-${version}-x86_64.AppImage`);
export const data = join(home, "x86sim", "data");
export const cache = join(home, "x86sim", "cache");
const appDir = join(data, "app", version);
export const payloadReady = join(appDir, ".complete");
export const patchScript = fileURLToPath(
	new URL("../scripts/apply-patches.sh", import.meta.url),
);

// The patch set `apply-patches.sh status` reports: "ok" (installed), "shims-skipped" (the shim patches skipped for
// want of the iOS toolchain; see that script) or "stale" (absent or out of date).
export function patchState() {
	return promisify(execFile)(patchScript, ["status"]).then(
		() => "ok" as const,
		(error: { stdout?: string }) =>
			/^shims \(.*\): skipped$/m.test(error.stdout ?? "")
				? ("shims-skipped" as const)
				: ("stale" as const),
	);
}

const scripts = fileURLToPath(new URL("../scripts/", import.meta.url));
const systemPath = process.env.PATH ?? "/usr/bin:/bin";
const basePathEntries = [
	// A `sudo` that always fails: x86Sim must not gain root through passwordless sudo (see the script).
	join(scripts, "no-sudo"),
	...(existsSync("/dev/nvidiactl") ? [] : [join(scripts, "cpu-ffmpeg")]),
	systemPath,
	join(home, "tools", "apfs-build"),
	join(home, "tools/debian/usr/bin"),
];

const env = {
	...process.env,
	X86SIM_DATA: data,
	X86SIM_DEV_HOME: join(home, "x86sim", "dev"),
	PATH: basePathEntries.join(":"),
	X86SIM_CACHE: cache,
	X86SIM_APPLESIM: join(data, "applesim"),
	X86SIM_DARLING_MODE: "userns",
	X86SIM_PREFIX: join(scripts, "userns"),
	// Older experimental launchers enabled overlays unless explicitly disabled.
	X86SIM_POOL_OVERLAY: process.env.X86SIM_POOL_OVERLAY ?? "0",
	// Which phones are frozen while nobody uses them (patches/0030: no CPU, memory kept, thawed by the next use).
	// "free": pool phones nobody holds, 20 s after their reset. A number of seconds: also a leased phone no
	// command, recording or viewer has used for that long, which then sleeps between actions (its apps make no
	// progress meanwhile, unlike on Apple's simulator, so only on request). 0: none.
	X86SIM_IDLE_FREEZE: process.env.X86SIM_IDLE_FREEZE ?? "free",
	TMPDIR: join(home, "tmp"),
	XDG_CONFIG_HOME: join(home, "x86sim", "xdg-config"),
	XDG_CACHE_HOME: join(home, "x86sim", "xdg-cache"),
};

// The AppImage and the environment above, for callers that run x86Sim with their own stdio or additions to the
// environment (setup: the Apple sign-in at a terminal, toolchain installs, builds with a relocated toolchain).
export const appImageCommand = { file: appImage, env } as const;

type ToolName = "x86sim" | "aot" | "mcp" | "ctl";

const toolBinaryNames: Record<ToolName, string> = {
	x86sim: "x86sim",
	aot: "x86sim-aot",
	mcp: "x86sim-mcp",
	ctl: "x86sim-ctl",
};

// AppRun initializes and repairs the payload. Only bypass it when its pinned
// userns layout is already active. Setup and builds still run through AppRun.
export function resolveToolCommand(
	tool: ToolName,
	args: readonly string[],
	override?: { appDir?: string; data?: string; cache?: string },
): { command: string; args: string[]; env: NodeJS.ProcessEnv } {
	const dir = override?.appDir ?? appDir;
	const root = override?.data ?? data;
	const scratch = override?.cache ?? cache;
	const bin = join(dir, "tools/launcher/target/release", toolBinaryNames[tool]);
	// AppRun has an entry for every tool but x86sim-ctl, which is started from AppRun's shell instead (the same
	// environment, X86SIM_APP included).
	const fallback =
		tool === "ctl"
			? {
					command: appImage,
					args: [
						"shell",
						"-c",
						`exec "$X86SIM_APP/tools/launcher/target/release/${toolBinaryNames.ctl}" "$@"`,
						toolBinaryNames.ctl,
						...args,
					],
					env: { ...env, SHELL: "/bin/sh" },
				}
			: { command: appImage, args: [tool, ...args], env };
	if (process.env.X86SIM_REFRESH_PAYLOAD || !existsSync(join(dir, ".complete")))
		return fallback;
	try {
		accessSync(bin, constants.X_OK);
		const darlingId = readFileSync(join(dir, "DARLING_ID"), "utf8").trim();
		const sameDirectory = (a: string, b: string) =>
			realpathSync(a) === realpathSync(b);
		if (
			!darlingId ||
			existsSync("/run/opengl-driver/share/vulkan/icd.d") ||
			!sameDirectory(
				join(root, "darling-prefix"),
				join(dir, "darling-userns"),
			) ||
			!["cli", "host", "linux", "tools"].every((name) =>
				sameDirectory(join(root, name), join(dir, name)),
			)
		)
			return fallback;
		accessSync(join(root, "darling-prefix/bin/darling"), constants.X_OK);
		if (
			readFileSync(
				join(root, "darling-prefix/.x86sim-complete"),
				"utf8",
			).trim() !== darlingId
		)
			return fallback;
		return {
			command: bin,
			args: [...args],
			env: {
				...env,
				X86SIM_ROOT: root,
				X86SIM_SCRATCH: scratch,
				X86SIM_APP: dir,
				X86SIM_VERSION: version,
				X86SIM_DARLING_ID: darlingId,
				A64_PREFIX_HEAL: "0",
				PATH: `${join(dir, "bin")}:${env.PATH}`,
			},
		};
	} catch {
		return fallback;
	}
}

// Runs one of the AppImage's tools and returns its stdout. `tool` is "x86sim" (devices, apps, screen) or "aot"
// (x86sim-aot: start, stop and status of phones). Throws with x86Sim's stderr when the command fails.
// True when a systemd user manager can be asked for a scope (a login session or a service with a user bus).
const hasUserScopes =
	existsSync(join(process.env.XDG_RUNTIME_DIR ?? "/nonexistent", "bus")) &&
	systemPath.split(":").some((dir) => existsSync(join(dir, "systemd-run")));

// `ownScope` is for commands that can leave helpers running after they return (booting a phone starts the shared
// GPU helper and, with copy-on-write phones, a FUSE mount): they run in their own systemd user scope, so the
// helpers outlive the session that started them (an agent's cgroup scope is killed when the agent ends).
// `lock` is a file the command holds with flock(1) while it runs, waiting for whoever holds it now.
// `env` adds variables for this one command.
export async function run(
	tool: Exclude<ToolName, "mcp">,
	args: readonly string[],
	options: {
		ownScope?: boolean;
		lock?: string;
		env?: Record<string, string>;
	} = {},
) {
	await mkdir(env.TMPDIR, { recursive: true });
	const base = resolveToolCommand(tool, args);
	const command = { ...base, env: { ...base.env, ...options.env } };
	const direct = options.lock
		? {
				...command,
				command: "flock",
				args: [options.lock, command.command, ...command.args],
			}
		: command;
	const resolved =
		options.ownScope && hasUserScopes
			? {
					...direct,
					command: "systemd-run",
					args: [
						"--user",
						"--scope",
						"--quiet",
						"--collect",
						"--slice=x86sim.slice",
						"--",
						direct.command,
						...direct.args,
					],
				}
			: direct;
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

// Keeps `phone` running until the returned function is called, and thaws it first if it was frozen as unused
// (X86SIM_IDLE_FREEZE above). x86Sim's own tools do this for the commands they run; this is for code that talks
// to a phone's files or sockets itself (the Bridge queue, the gateway's input socket, the recorder's start).
export function keepAwake(phone: string) {
	return holdAwake(phone, resolveToolCommand("ctl", ["idle", "hold", phone]));
}

// Runs `x86sim-ctl idle hold` as given and resolves once it says the phone runs (its first line is exactly
// "ready", printed once the kernel reports the phone thawed); the returned function ends the hold. Throws when it
// says anything else or ends without saying so. A launcher without the patch has no such tool and freezes
// nothing: then there is nothing to hold.
export async function holdAwake(
	phone: string,
	tool: { command: string; args: string[]; env: NodeJS.ProcessEnv },
) {
	const child = spawn(tool.command, tool.args, {
		env: tool.env,
		stdio: ["pipe", "pipe", "pipe"],
	});
	let said = "";
	child.stderr.on("data", (chunk) => {
		said += chunk;
	});
	const ready = await new Promise<boolean>((resolve, reject) => {
		let heard = "";
		child.stdout.on("data", (chunk) => {
			heard += chunk;
			if (heard.includes("\n")) resolve(heard.split("\n", 1)[0] === "ready");
		});
		child.once("close", () => resolve(false));
		child.once("error", reject);
	});
	if (!ready) {
		child.kill();
		if (said.includes('unknown tool "idle"')) return () => {};
		throw new Error(
			`Could not wake ${phone}: ${said.trim() || "x86sim-ctl idle hold ended without an answer"}`,
		);
	}
	return () => {
		child.stdin.end();
	};
}

// Starts an x86sim command and does not wait for it or read its result. For work that only prepares a later
// command and may be lost: the caller, a CLI process included, can end before it does.
export function runInBackground(args: readonly string[]) {
	const { command, args: argv, env } = resolveToolCommand("x86sim", args);
	spawn(command, argv, { env, detached: true, stdio: "ignore" })
		.on("error", () => {})
		.unref();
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

export type Phone = Awaited<ReturnType<typeof phones>>[number];

// Every phone x86Sim knows, with the runtime build it boots and, while running, its memory and process count.
// `--sample 0` skips x86Sim's CPU measurement, which simyard does not read and which takes a second
// (patches/0032; a launcher without the patch ignores the flag and takes that second).
export async function phones() {
	const status = Status.assert(
		JSON.parse(await run("aot", ["sim", "status", "--json", "--sample", "0"])),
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

const McpToolResult = type({
	content: type({ type: "'text'", text: "string" }).array(),
	"isError?": "boolean",
	"structuredContent?": type({ "text?": "string" }),
});

async function connectAgent(onClose?: () => void) {
	await mkdir(env.TMPDIR, { recursive: true });
	const resolved = resolveToolCommand("mcp", []);
	const client = new Client({ name: "simyard", version: "0.0.0" });
	if (onClose) client.onclose = onClose;
	try {
		await client.connect(
			new StdioClientTransport({
				command: resolved.command,
				args: resolved.args,
				env: Object.fromEntries(
					Object.entries(resolved.env).filter(
						(entry): entry is [string, string] => typeof entry[1] === "string",
					),
				),
			}),
		);
		return client;
	} catch (error) {
		await client.close();
		throw error;
	}
}

// Each simyard MCP server keeps one upstream session. One-shot CLI commands
// close their own session before returning.
class AgentSession {
	private connection: Promise<Client> | undefined;

	getClient() {
		if (this.connection) return this.connection;
		const forget = () => {
			if (this.connection === connection) this.connection = undefined;
		};
		const connection = connectAgent(forget);
		this.connection = connection;
		void connection.catch(forget);
		return connection;
	}

	async close() {
		const connection = this.connection;
		this.connection = undefined;
		await (await connection?.catch(() => undefined))?.close();
	}
}

let agentSession: AgentSession | undefined;

export function startAgentSession() {
	const session = new AgentSession();
	agentSession = session;
	return async () => {
		if (agentSession === session) agentSession = undefined;
		await session.close();
	};
}

// Upstream's MCP tools preserve literal text and return the screen after an action.
export async function agentAction(name: string, args: Record<string, unknown>) {
	const session = agentSession;
	const client = await (session?.getClient() ?? connectAgent());
	try {
		const result = McpToolResult.assert(
			await client.callTool({ name, arguments: args }, undefined, {
				timeout: 120_000,
			}),
		);
		const message =
			result.structuredContent?.text ??
			result.content.map((item) => item.text).join("\n");
		if (result.isError) throw new Error(message);
		return message;
	} finally {
		if (!session) await client.close();
	}
}

// The AppImage shell sets the same runtime environment as its CLI.
export async function record(phone: string, path?: string) {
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

// The pools whose phones boot runtime `build`, read from the template's `runtime` file or, without one, a
// member's. A pool where neither is readable is an error: it may be on `build`.
export async function poolsOn(build: string) {
	const names = await poolNames();
	const dirs = await readdir(join(data, "var"));
	const builds = await Promise.all(
		names.map(async (name) => {
			const devices = [
				`device-a64-${name}-template`,
				...dirs.filter((d) => d.startsWith(`device-a64-${name}-`)),
			];
			for (const device of devices) {
				const dir = await readFile(
					join(data, "var", device, "runtime"),
					"utf8",
				).catch(() => "");
				const found = parseRuntimeDir(dir)?.build;
				if (found) return found;
			}
			throw new Error(
				`Pool ${name} has no phone that says which runtime it boots. Remove it first: x86sim pool down --delete --pool ${name}`,
			);
		}),
	);
	return names.filter((_, index) => builds[index] === build);
}

export async function mountRuntime(version: string, build: string) {
	const root = join(
		data,
		"runtimes",
		`ios-${version}-${build}-arm64`,
		"RuntimeRoot/System/Library/CoreServices/SystemVersion.plist",
	);
	if (existsSync(root)) return;
	await promisify(execFile)(join(scripts, "runtime.sh"), ["mount", build], {
		env: { ...env, SIMYARD_HOME: home },
	});
	if (!existsSync(root))
		throw new Error(`Runtime ${build} is still unavailable after mount`);
}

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
import { createConnection } from "node:net";
import { homedir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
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
export const payloadReady = join(appDir, ".complete");
export const patchScript = fileURLToPath(
	new URL("../scripts/apply-patches.sh", import.meta.url),
);

export function overlayPatchesInstalled() {
	return promisify(execFile)(patchScript, ["status"]).then(
		() => true,
		() => false,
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
	TMPDIR: join(home, "tmp"),
	XDG_CONFIG_HOME: join(home, "x86sim", "xdg-config"),
	XDG_CACHE_HOME: join(home, "x86sim", "xdg-cache"),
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
	const fallback = { command: appImage, args: [tool, ...args], env };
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
export async function run(
	tool: "x86sim" | "aot",
	args: readonly string[],
	options: { ownScope?: boolean } = {},
) {
	await mkdir(env.TMPDIR, { recursive: true });
	const direct = resolveToolCommand(tool, args);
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
	"id?": "string",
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

// Matches x86Sim's pool::is_template: `<pool>-template` or `<pool>-watch-template` for any known pool.
export function isPoolTemplate(nameOrId: string, pools: readonly string[]) {
	const name = nameOrId.replace(/^device-a64-/, "");
	return pools.some(
		(p) => name === `${p}-template` || name === `${p}-watch-template`,
	);
}

// Every phone x86Sim knows, with the runtime build it boots and, while running, its memory and process count.
// Samples for about a second (x86Sim measures CPU over that time).
export async function phones() {
	const [statusRaw, pools] = await Promise.all([
		run("aot", ["sim", "status", "--json"]),
		poolNames(),
	]);
	const status = Status.assert(JSON.parse(statusRaw));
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
				template: isPoolTemplate(s.id ?? s.name, pools),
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

// Fast 1 ms input health check via host/indigohid's Unix socket (`ping\n` -> `pong hid=1\n`),
// avoiding `x86sim-aot sim status --json`'s 1 s CPU sample on every tap/type/swipe/scroll.
// Returns "ready" when SimulatorHID is registered, undefined when the caller should fall back to `phones()`.
export function probeInputSocket(sockPath: string, timeoutMs = 500) {
	return new Promise<"ready" | undefined>((resolve) => {
		let settled = false;
		const done = (value: "ready" | undefined) => {
			if (settled) return;
			settled = true;
			socket.destroy();
			resolve(value);
		};
		const socket = createConnection(sockPath);
		let buf = "";
		socket.setTimeout(timeoutMs, () => done(undefined));
		socket.on("error", () => done(undefined));
		socket.on("connect", () => socket.write("ping\n"));
		socket.on("data", (chunk) => {
			buf += chunk.toString("utf8");
			const nl = buf.indexOf("\n");
			if (nl >= 0) {
				done(buf.slice(0, nl).trim() === "pong hid=1" ? "ready" : undefined);
			}
		});
		socket.on("end", () =>
			done(buf.trim() === "pong hid=1" ? "ready" : undefined),
		);
	});
}

export async function inputReady(phone: string): Promise<boolean> {
	const sock = join(data, "var", `device-a64-${phone}`, "data", "simhid.sock");
	if (existsSync(sock) && (await probeInputSocket(sock)) === "ready")
		return true;
	const input = (await phones()).find((p) => p.name === phone)?.input;
	if (input && input !== "ready") throw new Error(`${phone}: ${input}`);
	return true;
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

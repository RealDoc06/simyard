// `simyard build`: builds a project directory for the simulator through x86Sim's `dev build` and reads the
// bundle ID of the .app it made. device.ts adds the optional install and launch.
import { execFile } from "node:child_process";
import { mkdir } from "node:fs/promises";
import { join, resolve } from "node:path";
import { promisify } from "node:util";
import { currentToolchain } from "./setup-toolchain.ts";
import { appImageCommand } from "./x86sim.ts";

// The compiler's own diagnostics from a failed build log, so an agent reads a few lines instead of the whole
// log: `file:line:col: error:` lines first, else any other `error:` line, else the log's tail.
export function buildErrors(log: string) {
	// biome-ignore lint/suspicious/noControlCharactersInRegex: ANSI colour codes in the compiler's output
	const lines = log.replace(/\x1b\[[0-9;]*m/g, "").split("\n");
	const unique = (pattern: RegExp) => [
		...new Set(
			lines.filter((l) => pattern.test(l)).map((l) => l.trim().slice(0, 400)),
		),
	];
	const compiler = unique(/:\d+:\d+: (?:fatal )?error: /);
	const other = unique(/(?:^|\s)(?:fatal )?error: /);
	const found = compiler.length ? compiler : other;
	return (found.length ? found : lines.slice(-20)).slice(0, 30).join("\n");
}

// Python's plistlib reads both XML and binary Info.plists (Swift Build writes binary). x86Sim's build needs
// python3 already, so this adds no dependency.
async function bundleId(app: string) {
	const { stdout } = await promisify(execFile)("python3", [
		"-I",
		"-c",
		"import plistlib, sys; print(plistlib.load(open(sys.argv[1], 'rb'))['CFBundleIdentifier'])",
		join(app, "Info.plist"),
	]);
	return stdout.trim();
}

// Builds `dir` with `x86sim dev build` (one build at a time; x86Sim holds the lock), with the app toolchain found
// in simyard's folder or in the user's home (setup-toolchain.ts). Returns the .app path (x86Sim's last stdout
// line), or the build log.
async function devBuild(dir: string, scheme?: string) {
	const { file, env } = appImageCommand;
	await mkdir(env.TMPDIR, { recursive: true });
	try {
		const { stdout } = await promisify(execFile)(
			file,
			["x86sim", "dev", "build", dir],
			{
				env: {
					...env,
					...currentToolchain().env,
					...(scheme && { XCODE_SCHEME: scheme }),
				},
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

// Builds `dir` (a Swift package with xtool.yml, an Xcode project or workspace, or another kind x86Sim knows).
// `scheme` picks an Xcode scheme. Returns the .app's path and bundle ID; throws with the compiler's errors.
export async function build(dir: string, scheme?: string) {
	const result = await devBuild(resolve(dir), scheme);
	if (!result.ok) throw new Error(`build failed:\n${buildErrors(result.log)}`);
	const { app } = result;
	return { app, bundle: await bundleId(app) };
}

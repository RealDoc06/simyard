// `simyard setup` and `simyard runtime`: bring a machine from nothing to ready, one step per line, each step
// skipped when it is already done. CLI only, never MCP tools: `setup xcode` asks for the user's Apple ID.
//
//   simyard setup                  x86Sim AppImage, mount helpers, newest runtime, then the status below
//   simyard setup x86sim|tools     one of those steps alone
//   simyard setup status [--json]  what is ready and what is missing, app toolchain included
//   simyard setup toolchain        Swift, xtool and the rest of x86Sim's app toolchain, under SIMYARD_HOME
//   simyard setup xcode [VERSION] [--password-file FILE]
//                                  Apple sign-in at the terminal, Xcode download, iOS SDK, Apple's input parts
//   simyard runtime install [BUILD|VERSION|latest]   simyard runtime rm BUILD
import { execFile, type StdioOptions, spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { createReadStream, createWriteStream, existsSync } from "node:fs";
import {
	chmod,
	constants,
	copyFile,
	mkdir,
	mkdtemp,
	readdir,
	readFile,
	rename,
	rm,
	statfs,
	writeFile,
} from "node:fs/promises";
import { basename, dirname, join, resolve } from "node:path";
import { createInterface } from "node:readline";
import { pipeline } from "node:stream/promises";
import { fileURLToPath } from "node:url";
import { parseArgs, promisify } from "node:util";
import { type } from "arktype";
import { listRuntimes } from "./ls.ts";
import { FIRST_USE, installRuntime, removeRuntime } from "./runtime.ts";
import { currentToolchain, pathWithout } from "./setup-toolchain.ts";
import { parseUpstreamPins } from "./upstream.ts";
import {
	appImageCommand,
	data,
	home,
	installedRuntimes,
	patchScript,
	patchState,
	payloadReady,
} from "./x86sim.ts";

// Free space every download leaves on SIMYARD_HOME's disk, as scripts/runtime.sh does.
const DISK_FLOOR = 9e9;

// Whether new phones can share blocks with their template: the file system that holds them has reflinks (XFS,
// btrfs), so x86Sim clones a phone without copying it; elsewhere every new phone is a full copy. Probed with a
// real clone, as x86Sim does, in a fresh folder of its own. "unknown" when there is no phone folder yet or the
// probe fails for another reason, its clean-up included. Used by `setup status`.
async function phonesShareBlocks() {
	const phones = join(data, "var");
	if (!existsSync(phones)) return "unknown";
	let dir: string | undefined;
	let shared: "yes" | "no" | "unknown";
	try {
		dir = await mkdtemp(join(phones, ".simyard-clone-probe-"));
		await writeFile(join(dir, "a"), "x");
		await copyFile(
			join(dir, "a"),
			join(dir, "b"),
			constants.COPYFILE_FICLONE_FORCE,
		);
		shared = "yes";
	} catch (error) {
		const code = error instanceof Error && "code" in error ? error.code : "";
		shared = ["ENOTSUP", "EOPNOTSUPP", "EXDEV", "EINVAL", "ENOSYS"].includes(
			String(code),
		)
			? "no"
			: "unknown";
	}
	// A probe that cannot remove its folder says nothing either way, and does not fail the status.
	const removed =
		!dir ||
		(await rm(dir, { recursive: true, force: true }).then(
			() => true,
			() => false,
		));
	return removed ? shared : "unknown";
}

const toolsScript = fileURLToPath(
	new URL("../scripts/setup-tools.sh", import.meta.url),
);

export type Check = {
	step: string;
	state: "ok" | "warn" | "missing";
	detail: string;
	// The command that fixes it; empty when nothing needs doing.
	fix: string;
};

// The `setup status` table: state, step and detail per line, then the fix on its own line when there is one.
export function formatChecks(checks: readonly Check[]) {
	const width = Math.max(...checks.map((c) => c.step.length));
	return checks
		.map(
			(c) =>
				`${c.state.padEnd(7)}  ${c.step.padEnd(width)}  ${c.detail}` +
				(c.fix ? `\n${" ".repeat(width + 11)}fix: ${c.fix}` : ""),
		)
		.join("\n");
}

// The SHA-256 a SHA256SUMS file lists for `file`, or undefined.
export function checksumFor(sums: string, file: string) {
	for (const line of sums.split("\n")) {
		const [hash, name] = line.trim().split(/\s+\*?/);
		if (name === file && hash && /^[0-9a-f]{64}$/.test(hash)) return hash;
	}
}

// One line of `x86sim account login`'s output as simyard shows it: lines about xtool's own sign-in are dropped,
// because simyard keeps xtool out of it (see `login`).
export function loginLine(line: string) {
	return /xtool|^\s*signing:/i.test(line) ? undefined : line;
}

function say(step: string, text: string) {
	console.log(`${step.padEnd(9)} ${text}`);
}

// Runs x86Sim with simyard's environment plus `extra` and returns stdout, also when it exits non-zero (its
// status commands exit 1 to say "not ready" and still print JSON).
async function x86simOutput(
	args: string[],
	extra: Record<string, string> = {},
) {
	const { file, env } = appImageCommand;
	await mkdir(env.TMPDIR, { recursive: true });
	try {
		const { stdout } = await promisify(execFile)(file, ["x86sim", ...args], {
			env: { ...env, ...extra },
			maxBuffer: 16 * 1024 * 1024,
			timeout: 60_000,
		});
		return stdout;
	} catch (error) {
		const e = error as { stdout?: string; message: string };
		if (e.stdout?.trim()) return e.stdout;
		throw new Error(`x86sim ${args.join(" ")} failed: ${e.message}`);
	}
}

// Runs x86Sim on this terminal (a person may answer its prompts). Resolves on exit 0, else throws.
async function x86simAttached(
	args: string[],
	extra: Record<string, string> = {},
	stdio: StdioOptions = "inherit",
	onLine?: (line: string) => void,
) {
	const { file, env } = appImageCommand;
	await mkdir(env.TMPDIR, { recursive: true });
	const child = spawn(file, ["x86sim", ...args], {
		env: { ...env, ...extra },
		stdio,
	});
	if (onLine && child.stdout)
		createInterface({ input: child.stdout }).on("line", onLine);
	const code = await new Promise<number | null>((resolve, reject) => {
		child.on("error", reject);
		child.on("exit", resolve);
	});
	if (code !== 0) throw new Error(`x86sim ${args[0]} ${args[1]} failed`);
}

// --- x86Sim AppImage -----------------------------------------------------------------------------------------

async function releaseChecksum() {
	const pins = parseUpstreamPins(
		JSON.parse(
			await readFile(new URL("../upstream.json", import.meta.url), "utf8"),
		),
	);
	const base = `https://github.com/${pins.x86sim.repo}/releases/download/${pins.x86sim.release}/`;
	const name = basename(appImageCommand.file);
	const res = await fetch(`${base}SHA256SUMS`);
	if (!res.ok) throw new Error(`${base}SHA256SUMS: HTTP ${res.status}`);
	const hash = checksumFor(await res.text(), name);
	if (!hash)
		throw new Error(`SHA256SUMS of ${pins.x86sim.release} lists no ${name}`);
	return { url: base + name, hash, release: pins.x86sim.release };
}

async function sha256(path: string) {
	const hash = createHash("sha256");
	await pipeline(createReadStream(path), hash);
	return hash.digest("hex");
}

// Downloads the pinned x86Sim release AppImage (about 290 MB) and checks it against the release's SHA256SUMS.
// An AppImage already there is checked, never replaced.
async function appImageStep() {
	const path = appImageCommand.file;
	const { url, hash, release } = await releaseChecksum();
	if (existsSync(path)) {
		if ((await sha256(path)) !== hash)
			throw new Error(
				`${path} does not match ${release}'s SHA256SUMS; move it away and run simyard setup again`,
			);
		return say("x86sim", `${release} present, checksum verified: skipped`);
	}
	const res = await fetch(url);
	if (!res.ok || !res.body) throw new Error(`${url}: HTTP ${res.status}`);
	const size = Number(res.headers.get("content-length") ?? 0);
	await mkdir(dirname(path), { recursive: true });
	const disk = await statfs(dirname(path));
	if (disk.bavail * disk.bsize - size < DISK_FLOOR)
		throw new Error(
			`Downloading ${basename(path)} would leave under 9 GB free`,
		);
	say("x86sim", `downloading ${release} (${(size / 1e6).toFixed(0)} MB)`);
	const digest = createHash("sha256");
	const part = `${path}.part`;
	await pipeline(
		res.body,
		async function* (chunks: AsyncIterable<Uint8Array>) {
			for await (const chunk of chunks) {
				digest.update(chunk);
				yield chunk;
			}
		},
		createWriteStream(part),
	);
	if (digest.digest("hex") !== hash) {
		await rm(part);
		throw new Error(`${url} does not match its SHA256SUMS`);
	}
	await chmod(part, 0o755);
	await rename(part, path);
	say("x86sim", `${release} downloaded, checksum verified`);
}

// --- mount helpers, runtime, toolchain -----------------------------------------------------------------------

function toolsStep(check = false) {
	return new Promise<boolean>((resolve, reject) => {
		const child = spawn(toolsScript, check ? ["--check"] : [], {
			env: { ...process.env, SIMYARD_HOME: home },
			stdio: ["ignore", check ? "pipe" : "inherit", "inherit"],
		});
		child.on("error", reject);
		child.on("exit", (code) =>
			check || code === 0
				? resolve(code === 0)
				: reject(new Error("scripts/setup-tools.sh failed")),
		);
	});
}

// The parts of x86Sim's unpacked payload (`data/app/<version>`, at `dir`) a headless iOS host never runs: the
// hub's web inspector and the shims built for tvOS, watchOS and visionOS. darling/, bin/ (x86Sim's boot prep runs
// its ipsw) and the iOS shims stay. AppRun copies the payload again only when it lacks .complete or
// X86SIM_REFRESH_PAYLOAD is set, which brings them back. Returns what it removed, relative to `dir`.
export async function pruneAppPayload(dir: string) {
	const shims = await readdir(join(dir, "host")).catch(() => []);
	const extras = [
		"webinspector",
		...shims.flatMap((shim) =>
			["arm64-tvos", "arm64-watchos", "arm64-xros"].map((os) =>
				join("host", shim, os),
			),
		),
	].filter((path) => existsSync(join(dir, path)));
	for (const path of extras)
		await rm(join(dir, path), { recursive: true, force: true });
	return extras;
}

async function runtimeStep(query?: string) {
	const { row, installed } = await installRuntime(query);
	say(
		"runtime",
		`${row.name} (${row.build}) ${installed ? "installed" : "already installed: skipped"}`,
	);
	if (installed) console.log(FIRST_USE);
}

// Only the fields simyard reads from `x86sim dev status --json`.
const DevStatus = type({
	pieces: type({
		id: "string",
		title: "string",
		state: "string",
		detail: "string",
		fix: "string",
	}).array(),
});

async function devStatus() {
	const out = await x86simOutput(
		["dev", "status", "--json"],
		currentToolchain().env,
	);
	return DevStatus.assert(JSON.parse(out)).pieces;
}

const toolchainPieces = ["swift", "xtool", "sdk", "swiftbuild"];

// Swift, xtool and the rest of x86Sim's app toolchain (`x86sim dev setup toolchain`), skipped when Swift and
// xtool are ready. The iOS SDK comes from Xcode (`setup xcode`).
async function toolchainStep() {
	const { place, env } = currentToolchain();
	const pieces = await devStatus();
	const ready = ["swift", "xtool"].every(
		(id) => pieces.find((p) => p.id === id)?.state === "ok",
	);
	if (ready) return say("toolchain", `ready in ${place.dir}: skipped`);
	say(
		"toolchain",
		`installing into ${place.dir} (Swift, xtool: several minutes)`,
	);
	await x86simAttached(["dev", "setup", "toolchain"], env);
}

// --- Apple sign-in and Xcode ---------------------------------------------------------------------------------

const AccountStatus = type({
	signed_in: "boolean",
	"session_ok?": "boolean | null",
	downloads: "string",
});

// `x86sim account status --json`: asks Apple whether the saved session still works (no sign-in attempt).
async function accountStatus() {
	return AccountStatus.assert(
		JSON.parse(await x86simOutput(["account", "status", "--json"])),
	);
}

function applePartsReady() {
	return existsSync(
		join(
			appImageCommand.env.X86SIM_APPLESIM,
			"Platforms/iphoneos/usr/libexec/CoreSimulatorBridge",
		),
	);
}

// `x86sim account login` with xtool hidden: x86Sim signs xtool in too when it finds it (through a third-party
// anisette service, only needed for real iPhones). With HOME pointing at an empty folder and no xtool on PATH,
// x86Sim finds none, saves the Apple session and reports signing as not set up, which simyard does not show.
// The session lands under simyard's XDG_CONFIG_HOME. Prompts and the password stay between x86Sim and the
// terminal; with `passwordFile`, the Apple ID and the two-factor code come from stdin.
async function login(passwordFile?: string) {
	if (!passwordFile && !process.stdin.isTTY)
		throw new Error(
			"The Apple sign-in needs a terminal, or --password-file FILE with the Apple ID and the two-factor code on stdin",
		);
	const { env } = appImageCommand;
	await mkdir(env.TMPDIR, { recursive: true });
	const empty = await mkdtemp(join(env.TMPDIR, "account-"));
	try {
		await x86simAttached(
			[
				"account",
				"login",
				...(passwordFile ? ["--password-file", resolve(passwordFile)] : []),
			],
			{ HOME: empty, PATH: pathWithout(env.PATH, "xtool") },
			["inherit", "pipe", "inherit"],
			(line) => {
				const shown = loginLine(line);
				if (shown !== undefined) console.log(shown);
			},
		);
	} finally {
		await rm(empty, { recursive: true, force: true });
	}
}

// The Xcode steps: toolchain, sign-in when the session has ended, then x86Sim's download (signature check, iOS
// SDK, Apple's simulator input parts) into SIMYARD_HOME/apple with the archive deleted afterwards. Skipped when
// the SDK and input parts are there and no VERSION is asked for.
async function xcodeStep(version?: string, passwordFile?: string) {
	await toolchainStep();
	const sdk = (await devStatus()).find((p) => p.id === "sdk");
	if (!version && sdk?.state === "ok" && applePartsReady())
		return say(
			"xcode",
			"iOS SDK and Apple's simulator parts in place: skipped",
		);
	const account = await accountStatus();
	if (account.signed_in && account.session_ok)
		say("apple id", "signed in: skipped");
	else {
		say(
			"apple id",
			"sign in to download Xcode (your password goes only to Apple)",
		);
		await login(passwordFile);
	}
	say(
		"xcode",
		"downloading Xcode (about 3 GB of it is used; the archive is deleted after)",
	);
	await x86simAttached(
		[
			"account",
			"download-xcode",
			...(version ? [version] : []),
			"--dir",
			join(home, "apple"),
			"--delete-xip",
		],
		currentToolchain().env,
	);
}

// --- status --------------------------------------------------------------------------------------------------

// What is ready and what is missing, for `setup status` and the end of `setup`. Asks Apple whether the saved
// session works and x86Sim for its toolchain status.
export async function checks(): Promise<Check[]> {
	const list: Check[] = [];
	const add = (
		step: string,
		ok: boolean,
		detail: string,
		fix: string,
		warn = false,
	) =>
		list.push({
			step,
			state: ok ? "ok" : warn ? "warn" : "missing",
			detail,
			fix: ok ? "" : fix,
		});

	const appImage = existsSync(appImageCommand.file);
	add(
		"x86sim",
		appImage,
		appImage ? basename(appImageCommand.file) : "no AppImage",
		"simyard setup",
	);
	const tools = await toolsStep(true);
	add(
		"tools",
		tools,
		tools ? "apfs-fuse, lzfse, fuse-overlayfs" : "runtime helpers missing",
		"simyard setup",
	);

	const [rows, installed] = await Promise.all([
		listRuntimes(),
		installedRuntimes(),
	]);
	const newest = rows[0];
	const names = installed
		.map(
			(r) =>
				`${rows.find((row) => row.build === r.build)?.name ?? `iOS ${r.version}`} (${r.build})`,
		)
		.join(", ");
	const hasNewest = !newest || installed.some((r) => r.build === newest.build);
	add(
		"runtime",
		installed.length > 0 && hasNewest,
		names || "none installed",
		newest
			? `simyard runtime install ${newest.build} (${newest.name})`
			: "simyard runtime install",
		installed.length > 0,
	);
	if (!appImage) return list;

	const patches = await patchState();
	list.push({
		step: "patches",
		state: patches === "ok" ? "ok" : "warn",
		detail: {
			ok: "launcher patches match this checkout",
			"shims-skipped":
				"patches to x86Sim's in-phone libraries skipped: they need the iOS toolchain",
			stale: "optional launcher patches absent or out of date",
		}[patches],
		fix: {
			ok: "",
			"shims-skipped": "simyard setup xcode, then simyard setup patches",
			stale: "simyard setup patches",
		}[patches],
	});

	const shared = await phonesShareBlocks();
	add(
		"phones",
		shared === "yes",
		{
			yes: "new phones share the template's blocks (reflink); phones made before keep their copy",
			no: "each new phone is a full copy of its template (0.5 to 1.5 GB)",
			unknown:
				"unknown whether new phones can share blocks (no phone folder yet, or the probe failed)",
		}[shared],
		"keep SIMYARD_HOME/x86sim/data/var on XFS or btrfs (README, Disk)",
		true,
	);

	add(
		"input",
		applePartsReady(),
		applePartsReady()
			? "Apple's simulator input parts"
			: "Apple's simulator input parts missing (tap, type, swipe)",
		"simyard setup xcode",
	);
	const account = await accountStatus().catch((e: Error) => ({
		signed_in: false,
		session_ok: false,
		downloads: e.message,
	}));
	add(
		"apple id",
		account.signed_in && account.session_ok === true,
		account.downloads,
		"simyard setup xcode (only needed to download Xcode)",
		true,
	);
	const { place } = currentToolchain();
	const pieces = await devStatus().catch(() => []);
	for (const id of toolchainPieces) {
		const p = pieces.find((p) => p.id === id);
		const fix =
			id === "sdk" ? "simyard setup xcode" : "simyard setup toolchain";
		if (p) add(p.id, p.state === "ok", p.detail, fix, p.state === "warn");
		else add(id, false, "unknown to x86Sim", fix);
	}
	list.push({
		step: "location",
		state: "ok",
		detail: `toolchain in ${place.dir}${place.kind === "home" ? " (an earlier install; new installs go under SIMYARD_HOME/toolchain)" : ""}`,
		fix: "",
	});
	return list;
}

// --- commands ------------------------------------------------------------------------------------------------

async function printStatus(json: boolean) {
	const list = await checks();
	console.log(json ? JSON.stringify(list, null, 2) : formatChecks(list));
}

// `simyard setup ...` with the arguments after "setup".
export async function setup(args: string[]) {
	const { values, positionals } = parseArgs({
		args,
		allowPositionals: true,
		options: { json: { type: "boolean" }, "password-file": { type: "string" } },
	});
	const [sub, arg] = positionals;
	switch (sub) {
		case undefined:
			await appImageStep();
			await toolsStep();
			await runtimeStep();
			// (the runtime step had AppRun unpack the payload, if nothing had before)
			if (existsSync(payloadReady))
				await pruneAppPayload(dirname(payloadReady));
			console.log();
			return printStatus(false);
		case "x86sim":
			return appImageStep();
		case "tools":
			return toolsStep();
		case "patches": {
			await appImageStep();
			// AppRun unpacks the payload, or finishes what an earlier run left (the Darling copy, its links), which
			// the patch script's tidy waits for. On a ready home it only renews its marker files: under 1 s.
			const { file, env } = appImageCommand;
			await mkdir(env.TMPDIR, { recursive: true });
			await promisify(execFile)(file, ["version"], { env });
			await pruneAppPayload(dirname(payloadReady));
			const child = spawn(patchScript, ["apply"], {
				env: { ...process.env, SIMYARD_HOME: home },
				stdio: "inherit",
			});
			const code = await new Promise<number | null>((resolve, reject) => {
				child.on("error", reject);
				child.on("exit", resolve);
			});
			if (code !== 0) throw new Error("x86Sim patch setup failed");
			return;
		}
		case "status":
			return printStatus(values.json ?? false);
		case "toolchain":
			return toolchainStep();
		case "xcode":
			return xcodeStep(arg, values["password-file"]);
		default:
			throw new Error(
				`Unknown setup step ${sub}: use status, x86sim, tools, patches, toolchain or xcode`,
			);
	}
}

// `simyard runtime install [BUILD|VERSION|latest]` and `simyard runtime rm BUILD`.
export async function runtime(args: string[]) {
	const [sub, query] = args;
	if (sub === "install") return runtimeStep(query);
	if (sub === "rm" && query) {
		await removeRuntime(query);
		return say("runtime", `${query} removed`);
	}
	throw new Error(
		"usage: simyard runtime install [BUILD|VERSION|latest] | rm BUILD",
	);
}

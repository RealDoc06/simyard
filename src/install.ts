// Installs an app on a phone through x86Sim. Two things x86Sim's own command does not get right for an agent:
// - Translation. x86Sim translates an app ahead of time at every install: it starts a builder container, rewrites
//   the runtime's whole translation image and gives it a new name, which every phone on that runtime then loads.
//   Measured with a tiny app (docs/BENCHMARKS.md): installs of 45 to 281 s against 10 to 62 s without, and the
//   launch that follows is slower, not faster. simyard turns it off for the install command only
//   (X86SIM_APP_AOT=0, `translate` turns it on): an uninstall or a pool reset still cleans up what a translated
//   install left, and patch 0043 makes an untranslated install take the app's earlier translation out.
// - Outcome. x86Sim stops waiting for the phone's answer after 300 s. A phone that has just booted, or a busy
//   host, has answered later than that: the command failed and the app was installed a minute later. `install`
//   then looks for itself whether the phone lists this build, and says "outcome unknown" when it does not, never
//   "failed". The next install of the same app on that phone looks again before it installs anything.
import { mkdir, readdir, readFile, rm, writeFile } from "node:fs/promises";
import { basename, dirname, join, relative, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { z } from "zod";
import { home, run } from "./x86sim.ts";

// x86Sim's two ways of saying it stopped waiting: CoreSimulatorBridge's limit (host/openurl) and the launcher's.
export const unanswered = (message: string) =>
	/did not answer|no answer in \d+ s/.test(message);

// True when every file of the app at `source` is in `installed` with the same bytes. installd may add files.
export async function sameBuild(source: string, installed: string) {
	const entries = await readdir(source, {
		recursive: true,
		withFileTypes: true,
	});
	for (const entry of entries) {
		if (!entry.isFile()) continue;
		const file = join(entry.parentPath, entry.name);
		const [ours, theirs] = await Promise.all([
			readFile(file),
			readFile(join(installed, relative(source, file))).catch(() => undefined),
		]);
		if (!theirs?.equals(ours)) return false;
	}
	return true;
}

// One app of `x86sim listapps --json`, whose `apps` are LaunchServices' apps by bundle ID. Bundle is the app as the
// phone sees it, a file URL under /Volumes/SystemRoot (the host's root inside the phone); Path, where present, is
// the same as a path.
const App = z.object({
	Bundle: z.string().optional(),
	Path: z.string().optional(),
});
const Apps = z.object({ apps: z.record(z.string(), App) });

// The host path of an app in that listing.
export const hostPath = (app: z.infer<typeof App>) =>
	(app.Path ?? (app.Bundle ? fileURLToPath(app.Bundle) : undefined))?.replace(
		/^\/Volumes\/SystemRoot/,
		"",
	);

// Whether the phone's LaunchServices lists an app that is this build. False when the phone does not answer.
async function listed(phone: string, source: string) {
	const apps = await run("x86sim", ["--phone", phone, "listapps", "--json"])
		.then((out) => Apps.parse(JSON.parse(out)).apps)
		.catch(() => ({}));
	for (const app of Object.values(apps)) {
		const path = hostPath(app);
		if (path && basename(path) === basename(source))
			if (await sameBuild(source, path).catch(() => false)) return true;
	}
	return false;
}

// Names the app whose last install on this phone got no answer.
const unansweredMarker = (phone: string) =>
	join(home, "tmp", `install-unanswered-${phone}`);

// Installs the .app or .ipa at `path` on `phone` (x86Sim's name for it) and returns x86Sim's result line.
// Throws "Install outcome unknown" when the phone never answered and does not list the build either.
export async function install(phone: string, path: string, translate = false) {
	const source = resolve(path);
	// An .ipa is converted by x86Sim before it is installed: there is no build here to compare the phone's with.
	const comparable = /\.app\/?$/i.test(source);
	const marker = unansweredMarker(phone);
	if ((await readFile(marker, "utf8").catch(() => "")) === source) {
		await rm(marker, { force: true });
		if (await listed(phone, source))
			return `install ${basename(source)}: installed by the earlier install that got no answer`;
	}
	try {
		const out = await run("x86sim", ["--phone", phone, "install", source], {
			env: {
				X86SIM_APP_AOT: translate ? "1" : (process.env.X86SIM_APP_AOT ?? "0"),
			},
		});
		return out.trim();
	} catch (error) {
		if (!(error instanceof Error) || !unanswered(error.message)) throw error;
		if (comparable) {
			for (const end = Date.now() + 120_000; Date.now() < end; ) {
				if (await listed(phone, source))
					return `install ${basename(source)}: installed (x86Sim stopped waiting for the answer; the phone lists this build)`;
				await delay(5000);
			}
			await mkdir(dirname(marker), { recursive: true });
			await writeFile(marker, source);
		}
		throw new Error(
			`Install outcome unknown: x86Sim stopped waiting for the phone's answer${
				comparable
					? ", and 120 s later the phone does not list this build. It may still finish: install again, which first checks whether this build got installed"
					: ". It may still finish: try launch before installing again"
			}. x86Sim said: ${error.message}`,
		);
	}
}

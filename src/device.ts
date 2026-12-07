// Both front ends dispatch through these validated commands.
import { existsSync } from "node:fs";
import { mkdir } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { z } from "zod";
import { withoutIsland } from "./bridge.ts";
import { build } from "./build.ts";
import { install } from "./install.ts";
import { listRuntimes, pick } from "./ls.ts";
import { phoneName, release, take } from "./pool.ts";
import {
	agentAction,
	deviceUrl,
	home,
	keepAwake,
	phones,
	record,
	run,
	runInBackground,
} from "./x86sim.ts";

const phone = z
	.string()
	.regex(/^[A-Za-z0-9][A-Za-z0-9_-]*$/)
	.optional();
const target = { phone };
const bundle = z.string().regex(/^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$/);
const direction = z.enum(["up", "down", "left", "right"]);
const text = z.string().min(1);
const coord = z.number().nonnegative().optional();
function command<S extends z.ZodRawShape, R>(
	description: string,
	shape: S,
	execute: (args: z.output<z.ZodObject<S>>) => Promise<R>,
) {
	const schema = z.strictObject(shape);
	return {
		description,
		schema,
		run: (input: unknown) => execute(schema.parse(input)),
	};
}
// The screen part of an x86Sim snapshot or action result, with Home's widgets put in their place (homeWidgets).
// Every command that returns a screen goes through this.
export function screenText(output: string) {
	const header = output.match(/^device [^\n]+ · front /m);
	if (header?.index === undefined)
		throw new Error(output.trim() || "x86Sim returned no screen");
	return homeWidgets(output.slice(header.index).trimEnd());
}
// The process that draws Home's widgets, which RunningBoard (and so x86Sim) counts as a foreground app.
const widgetRenderer = /^com\.apple\.chrono\.WidgetRenderer\b/;
// The front apps without the widget renderer; Home (SpringBoard) when nothing else is left. Used for the screen
// text and the gateway's snapshot.
export function frontApps(front: readonly string[]) {
	const apps = front.filter((app) => !widgetRenderer.test(app));
	return apps.length ? apps : ["com.apple.springboard"];
}
// x86Sim reports the widget renderer as the front app on Home and lists the widgets' elements first. This names Home
// as the front and lists the widgets after the home screen's icons; under an app the widgets are covered and dropped.
function homeWidgets(screen: string) {
	const [head = "", ...lines] = screen.split("\n");
	const m = /^(device .+ · front )([^·]+?)((?: · .*)?)$/.exec(head);
	const listed = m?.[2]?.split(", ") ?? [];
	if (!m || !listed.some((app) => widgetRenderer.test(app))) return screen;
	const front = frontApps(listed);
	// Every line that is not an element starts a section ("app X:", "home screen:", "status bar: ...", "busy ...").
	const sections: string[][] = [];
	for (const line of lines)
		if (!/^\s*@e\d+ /.test(line) || !sections.length) sections.push([line]);
		else sections.at(-1)?.push(line);
	const isWidgets = (s: string[]) =>
		/^app com\.apple\.chrono\.WidgetRenderer\S*:$/.test(s[0] ?? "");
	const widgets = sections.filter(isWidgets);
	const rest = sections.filter((s) => !isWidgets(s));
	if (front[0] === "com.apple.springboard") {
		const at = rest.findIndex((s) => s[0] === "home screen:");
		rest.splice(at < 0 ? rest.length : at + 1, 0, ...widgets);
	}
	return [`${m[1]}${front.join(", ")}${m[3]}`, ...rest.flat()].join("\n");
}
// True while a snapshot is not the screen an agent should act on: an app did not answer it (still launching or
// navigating) or the front app is not known yet.
export function unsettled(screen: string) {
	return /^busy \(no answer\):/m.test(screen) || /· front \?$/m.test(screen);
}
// Re-reads the screen once a second while it is unsettled, for up to 30 s, so actions return what follows them.
async function settle(phone: string, screen: string) {
	const deadline = Date.now() + 30_000;
	while (unsettled(screen) && Date.now() < deadline) {
		await delay(1000);
		screen = screenText(await run("x86sim", ["--phone", phone, "snapshot"]));
	}
	return screen;
}
async function action(
	phone: string | undefined,
	name: string,
	args: Record<string, unknown>,
) {
	const selected = await phoneName(phone);
	if (name !== "open_url") {
		const input = (await phones()).find((p) => p.name === selected)?.input;
		if (input && input !== "ready") throw new Error(`${selected}: ${input}`);
	}
	return settle(
		selected,
		screenText(
			await agentAction(name, {
				...args,
				phone: selected,
				after: "full",
			}),
		),
	);
}
// Upstream swipe arguments: a direction from the middle of the screen, or a flick between two points.
export function swipeArgs(
	direction?: string,
	points: (number | undefined)[] = [],
) {
	const [x1, y1, x2, y2] = points;
	if (
		x1 !== undefined &&
		y1 !== undefined &&
		x2 !== undefined &&
		y2 !== undefined &&
		!direction
	)
		return { x1, y1, x2, y2 };
	if (direction && points.every((p) => p === undefined)) return { direction };
	throw new Error("Supply a direction or all of x1, y1, x2 and y2 in points.");
}
type Direction = z.infer<typeof direction>;
type Drag = { x1: number; y1: number; x2: number; y2: number; ms: number };

// Drags for a scroll (`amount` in screens, as x86Sim counts them) or a directional swipe (no amount) that stay in
// the part of the screen above the software keyboard. Undefined when the keyboard is not up (fewer than 10 keys
// on screen, as x86Sim decides) or leaves too little room, so the caller uses x86Sim's own gesture. x86Sim's
// gestures start in the lower half of the screen; with the keyboard up that touch lands on the keyboard and the
// content does not move.
export function keyboardDrags(
	screen: string,
	gesture: { direction: Direction; amount?: number },
): Drag[] | undefined {
	const size = /· (\d+)x(\d+) pt/.exec(screen);
	const keys = [
		...screen.matchAll(/^\s*@e\d+ key\b(.*)\((-?\d+),(-?\d+)\)\s*$/gm),
	].filter((m) => !m[1]?.includes("[offscreen]"));
	if (!size || keys.length < 10) return;
	const [w, h] = [Number(size[1]), Number(size[2])];
	// The highest key's centre, less half a key and the suggestion bar above the keys.
	const top = Math.min(...keys.map((m) => Number(m[3]))) - 72;
	// Below the status bar and navigation bar, as x86Sim's own band (15% of the height).
	const [lo, hi] = [0.15 * h, top - 8];
	if (hi - lo < 60) return;
	const [xl, xm, xr, ym] = [0.15 * w, w / 2, 0.85 * w, (lo + hi) / 2];
	const { direction: d, amount } = gesture;
	const vertical = d === "up" || d === "down";
	if (amount === undefined) {
		// A flick: the finger moves the way the swipe is named.
		const [a, b] = vertical ? [hi, lo] : [xr, xl];
		const flip = d === "down" || d === "right";
		const [from, to] = flip ? [b, a] : [a, b];
		return [
			vertical
				? { x1: xm, y1: from, x2: xm, y2: to, ms: 250 }
				: { x1: from, y1: ym, x2: to, y2: ym, ms: 250 },
		];
	}
	// Scrolling down moves the finger up. x86Sim drags 60% of the screen per screen of `amount`.
	const total = 0.6 * (vertical ? h : w) * Math.min(Math.max(amount, 0.05), 2);
	const band = vertical ? hi - lo : xr - xl;
	const n = Math.min(Math.max(Math.ceil(total / band), 1), 4);
	const step = total / n;
	const drag = (): Drag => {
		switch (d) {
			case "down":
				return { x1: xm, y1: hi, x2: xm, y2: hi - step, ms: 400 };
			case "up":
				return { x1: xm, y1: lo, x2: xm, y2: lo + step, ms: 400 };
			case "right":
				return { x1: xr, y1: ym, x2: xr - step, y2: ym, ms: 400 };
			case "left":
				return { x1: xl, y1: ym, x2: xl + step, y2: ym, ms: 400 };
		}
	};
	return Array.from({ length: n }, drag);
}
// Runs a scroll or directional swipe as drags above the software keyboard when it is up, else `fallback`
// (x86Sim's own gesture). Returns the settled screen either way.
async function clearOfKeyboard(
	phone: string | undefined,
	gesture: { direction: Direction; amount?: number },
	fallback: () => Promise<string>,
) {
	const selected = await phoneName(phone);
	const screen = screenText(
		await run("x86sim", ["--phone", selected, "snapshot"]),
	);
	const drags = keyboardDrags(screen, gesture);
	if (!drags) return fallback();
	const last = drags.pop();
	for (const d of drags)
		await agentAction("swipe", { ...d, phone: selected, after: "none" });
	return action(selected, "swipe", { ...last });
}
export function tapArgs(ref?: string, x?: number, y?: number) {
	if (ref && x === undefined && y === undefined) return { target: ref };
	if (!ref && x !== undefined && y !== undefined) return { x, y };
	throw new Error("Supply one element ref or both x and y in points.");
}
async function waitForApp(
	phone: string,
	bundle: string,
	foreground: boolean,
	initial?: string,
) {
	const deadline = Date.now() + 120_000;
	let current = initial;
	do {
		current ??= screenText(await run("x86sim", ["--phone", phone, "snapshot"]));
		const front = current
			.match(/^device [^\n]+ · front ([^·\n]+)/)?.[1]
			?.trim()
			.split(", ");
		if (front && !unsettled(current) && front.includes(bundle) === foreground)
			return current;
		await delay(500);
		current = undefined;
	} while (Date.now() < deadline);
	throw new Error(
		`Timed out waiting for ${bundle} to ${foreground ? "enter" : "leave"} the foreground`,
	);
}
// An app's first screen read turns the phone's ApplicationAccessibilityEnabled setting on (x86Sim's reader does,
// for the labels) and it stays on, so every app launched afterwards loads about 140 accessibility bundles before
// its first frame: twice the CPU of a launch without, and a longer launch animation (docs/BENCHMARKS.md). Called
// when a launch has settled, this turns the setting off again without the change notification: apps that are
// running keep what they loaded, and the next app shows its first frame before loading the bundles: x86Sim's reader
// with patch 0062 loads them right after that frame, while the app waits to turn active, so the launch's own
// screen read does not wait for them (without 0062 it does). Not waited for: it takes a second or two and nothing
// depends on it.
const accessibilityOffForNextLaunch = (phone: string) =>
	runInBackground([
		"--phone",
		phone,
		"spawn",
		"defaults",
		"write",
		"com.apple.Accessibility",
		"ApplicationAccessibilityEnabled",
		"-bool",
		"false",
	]);

async function app(
	phone: string | undefined,
	bundle_id: string,
	launch: boolean,
) {
	const selected = await phoneName(phone);
	const settled = async (first?: string) => {
		const screen = await waitForApp(selected, bundle_id, launch, first);
		if (launch) accessibilityOffForNextLaunch(selected);
		return screen;
	};
	try {
		const first = screenText(
			await agentAction(launch ? "app_launch" : "app_terminate", {
				phone: selected,
				bundle_id,
				after: "full",
			}),
		);
		return settled(first);
	} catch (error) {
		if (!(error instanceof Error)) throw error;
		// Terminating an app that is not running already has the result asked for.
		if (!launch && error.message.includes("found nothing to terminate"))
			return waitForApp(selected, bundle_id, false);
		if (!error.message.includes("no CoreSimulatorBridge")) throw error;
		if (!launch) {
			// Upstream's app_terminate(signal=kill) also needs the Bridge to list apps.
			// launchctl lists and stops the UIKit job in this device's own bootstrap namespace.
			const onPhone = ["--phone", selected];
			const jobs = await run("x86sim", [
				...onPhone,
				"spawn",
				"launchctl",
				"list",
			]);
			const prefix = `UIKitApplication:${bundle_id}[`;
			const job = jobs
				.split("\n")
				.map((line) => line.trim().split(/\s+/))
				.find(
					([pid, , label]) =>
						pid && /^\d+$/.test(pid) && label?.startsWith(prefix),
				)?.[2];
			if (!job)
				throw new Error(`No running UIKit job for ${bundle_id} on ${selected}`);
			await run("x86sim", [...onPhone, "spawn", "launchctl", "stop", job]);
			return waitForApp(selected, bundle_id, false);
		}
		if (bundle_id !== "com.apple.Preferences") throw error;
		const first = screenText(
			await agentAction("open_url", {
				phone: selected,
				url: "ls App-prefs:",
				after: "full",
			}),
		);
		return settled(first);
	}
}
// Saves the screen of the x86Sim device named `phone` as a PNG at `path`, the way `simctl io screenshot` does:
// without the Dynamic Island, which Apple's recordings keep. While a recording runs the island stays, so the video
// does not lose it for a moment. Used by the screenshot command, gateway and scripts/fidelity-capture.sh.
export async function screenshot(phone: string, path: string) {
	const shot = () => run("x86sim", ["--phone", phone, "screenshot", path]);
	if (existsSync(join(home, "recordings", `${phone}.json`))) return shot();
	const device = (await run("x86sim", ["device", "path", phone])).trim();
	// The island request goes to the phone's queue file, which a frozen phone would not read.
	const sleep = await keepAwake(phone);
	try {
		return await withoutIsland(device, path, shot);
	} finally {
		sleep();
	}
}
export const commands = {
	build: command(
		"Build a project directory for the simulator. Returns the .app path and bundle ID; with run, installs and launches it and returns the settled screen.",
		{
			...target,
			path: text.optional(),
			scheme: text.optional(),
			run: z.boolean().optional(),
		},
		async ({ phone, path, scheme, run: launch }) => {
			const built = await build(path ?? ".", scheme);
			if (!launch) return built;
			await commands.install.run({ phone, path: built.app });
			return app(phone, built.bundle, true);
		},
	),
	ls: command(
		"List available, installed and running runtimes as JSON.",
		{ ...target, all: z.boolean().optional() },
		async ({ phone, all }) => {
			const rows = await listRuntimes();
			if (phone) {
				const selected = await phoneName(phone);
				const build = (await phones()).find((p) => p.name === selected)?.build;
				return rows.filter((r) => r.build === build);
			}
			return all ? rows : pick(rows);
		},
	),
	take: command(
		"Lease a ready device. Returns its phone name and lease expiry.",
		{ ...target, model: text.optional(), runtime: text.optional() },
		take,
	),
	release: command(
		"Return a leased device to its warm pool.",
		target,
		({ phone }) => release(phone),
	),
	screen: command(
		"Read the accessibility screen with stable element refs.",
		target,
		async ({ phone }) =>
			screenText(
				await run("x86sim", ["--phone", await phoneName(phone), "snapshot"]),
			),
	),
	tap: command(
		"Tap an element ref or x,y in points. Returns the settled screen.",
		{
			...target,
			ref: z
				.string()
				.regex(/^@e\d+$/)
				.optional(),
			x: coord,
			y: coord,
		},
		({ phone, ref, x, y }) => action(phone, "tap", tapArgs(ref, x, y)),
	),
	type: command(
		"Type into the focused field. Returns the settled screen.",
		{ ...target, text },
		({ phone, text }) => action(phone, "type", { text }),
	),
	swipe: command(
		"Swipe in a direction, or from x1,y1 to x2,y2 in points. Returns the settled screen.",
		{
			...target,
			direction: z.enum([...direction.options, "home", "back"]).optional(),
			x1: coord,
			y1: coord,
			x2: coord,
			y2: coord,
		},
		({ phone, direction: dir, x1, y1, x2, y2 }) => {
			const args = swipeArgs(dir, [x1, y1, x2, y2]);
			const move = direction.safeParse(dir);
			return move.success
				? clearOfKeyboard(phone, { direction: move.data }, () =>
						action(phone, "swipe", args),
					)
				: action(phone, "swipe", args);
		},
	),
	scroll: command(
		"Scroll by screens. Returns the settled screen.",
		{ ...target, direction, amount: z.number().positive().optional() },
		({ phone, direction, amount }) =>
			clearOfKeyboard(phone, { direction, amount: amount ?? 0.5 }, () =>
				action(phone, "scroll", { direction, amount }),
			),
	),
	install: command(
		"Install a local .app or .ipa. Returns x86Sim's installation result. translate also translates the app's own code ahead of time: the install takes minutes instead of seconds, so only for a large app that starts slowly without it. 'Install outcome unknown' means the phone never answered: install again, it checks first whether the build got installed.",
		{
			...target,
			path: z.string().regex(/\.(app|ipa)\/?$/i),
			translate: z.boolean().optional(),
		},
		async ({ phone, path, translate }) =>
			install(await phoneName(phone), path, translate),
	),
	launch: command(
		"Launch a bundle ID. Returns the settled screen.",
		{ ...target, bundle },
		({ phone, bundle }) => app(phone, bundle, true),
	),
	terminate: command(
		"Terminate a bundle ID. Returns the settled screen.",
		{ ...target, bundle },
		({ phone, bundle }) => app(phone, bundle, false),
	),
	open_url: command(
		"Open a URL on the device. Returns the settled screen.",
		{ ...target, url: z.url().regex(/^[^\s\p{Cc}]+$/u) },
		({ phone, url }) => action(phone, "open_url", { url: deviceUrl(url) }),
	),
	screenshot: command(
		"Save a native-size PNG and return it as an MCP image.",
		{ ...target, path: z.string().regex(/\.png$/i) },
		async ({ phone, path }) => {
			path = resolve(path);
			await mkdir(dirname(path), { recursive: true });
			await screenshot(await phoneName(phone), path);
			return { path };
		},
	),
	record_start: command(
		"Start a native-size MP4 at 30 fps. Returns its path.",
		{ ...target, path: z.string().regex(/\.mp4$/i) },
		async ({ phone, path }) => {
			path = resolve(path);
			await mkdir(dirname(path), { recursive: true });
			return record(await phoneName(phone), path);
		},
	),
	record_stop: command(
		"Finalize the MP4. Returns its path and byte count.",
		target,
		async ({ phone }) => record(await phoneName(phone)),
	),
	logs: command(
		"List device logs, or return recent lines for a bundle.",
		{
			...target,
			bundle: bundle.optional(),
			lines: z.int().min(1).max(10000).optional(),
		},
		async ({ phone, bundle, lines }) => {
			if (lines && !bundle) throw new Error("Specify a bundle with --lines");
			return (
				await run("x86sim", [
					"--phone",
					await phoneName(phone),
					"logs",
					...(bundle ? ["--app", bundle, "--lines", String(lines ?? 100)] : []),
				])
			).trimEnd();
		},
	),
};

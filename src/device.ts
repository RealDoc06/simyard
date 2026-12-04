// Both front ends dispatch through these validated commands.
import { mkdir } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { z } from "zod";
import { listRuntimes, pick } from "./ls.ts";
import { phoneName, release, take } from "./pool.ts";
import { agentAction, deviceUrl, phones, record, run } from "./x86sim.ts";

const phone = z
	.string()
	.regex(/^[A-Za-z0-9][A-Za-z0-9_-]*$/)
	.optional();
const target = { phone };
const bundle = z.string().regex(/^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$/);
const direction = z.enum(["up", "down", "left", "right"]);
const text = z.string().min(1);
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
export function screenText(output: string) {
	const header = output.match(/^device [^\n]+ · front /m);
	if (header?.index === undefined)
		throw new Error(output.trim() || "x86Sim returned no screen");
	return output.slice(header.index).trimEnd();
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
	return screenText(
		await agentAction(name, {
			...args,
			phone: selected,
			after: "full",
		}),
	);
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
		if (front && !front.includes("?") && front.includes(bundle) === foreground)
			return current;
		await delay(500);
		current = undefined;
	} while (Date.now() < deadline);
	throw new Error(
		`Timed out waiting for ${bundle} to ${foreground ? "enter" : "leave"} the foreground`,
	);
}
async function app(
	phone: string | undefined,
	bundle_id: string,
	launch: boolean,
) {
	const selected = await phoneName(phone);
	try {
		const first = screenText(
			await agentAction(launch ? "app_launch" : "app_terminate", {
				phone: selected,
				bundle_id,
				after: "full",
			}),
		);
		return waitForApp(selected, bundle_id, launch, first);
	} catch (error) {
		if (
			!(error instanceof Error) ||
			!error.message.includes("no CoreSimulatorBridge")
		)
			throw error;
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
		return waitForApp(selected, bundle_id, true, first);
	}
}
export const commands = {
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
			x: z.number().nonnegative().optional(),
			y: z.number().nonnegative().optional(),
		},
		({ phone, ref, x, y }) => action(phone, "tap", tapArgs(ref, x, y)),
	),
	type: command(
		"Type into the focused field. Returns the settled screen.",
		{ ...target, text },
		({ phone, text }) => action(phone, "type", { text }),
	),
	swipe: command(
		"Swipe in a direction. Returns the settled screen.",
		{ ...target, direction: z.enum([...direction.options, "home", "back"]) },
		({ phone, direction }) => action(phone, "swipe", { direction }),
	),
	scroll: command(
		"Scroll by screens. Returns the settled screen.",
		{ ...target, direction, amount: z.number().positive().optional() },
		({ phone, direction, amount }) =>
			action(phone, "scroll", { direction, amount }),
	),
	install: command(
		"Install a local .app or .ipa. Returns x86Sim's installation result.",
		{ ...target, path: z.string().regex(/\.(app|ipa)\/?$/i) },
		async ({ phone, path }) =>
			(
				await run("x86sim", [
					"--phone",
					await phoneName(phone),
					"install",
					resolve(path),
				])
			).trim(),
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
			await run("x86sim", [
				"--phone",
				await phoneName(phone),
				"screenshot",
				path,
			]);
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

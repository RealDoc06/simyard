import { z } from "zod";
import { commands, frontApps, screenshot, screenText } from "../device.ts";
import { agentAction, run } from "../x86sim.ts";
import type { Artifacts } from "./artifacts.ts";

export const leaseId = z.string().regex(/^[A-Za-z0-9_-]{1,128}$/);
export const leaseRequest = z.object({
	leaseId: leaseId.optional(),
	session: z.string().optional(),
	tenantId: z.string().optional(),
	runId: z.string().optional(),
	ttlMs: z.int().positive().optional(),
	platform: z.literal("ios").optional(),
	device: z.string().optional(),
	osVersion: z.string().optional(),
	physical: z.literal(false).optional(),
	deviceKey: z.string().optional(),
});

export const commandRequest = z.object({
	command: z.string(),
	session: z.string(),
	positionals: z.array(z.string()).default([]),
	flags: z
		.object({
			leaseId: leaseId.optional(),
			snapshotInteractiveOnly: z.boolean().optional(),
		})
		.optional(),
	meta: z
		.object({
			leaseId: leaseId.optional(),
			uploadedArtifactId: leaseId.optional(),
			tenantId: z.string().optional(),
			runId: z.string().optional(),
			deviceKey: z.string().optional(),
		})
		.optional(),
});

const AxSnapshot = z.object({
	schema: z.literal(1),
	screen: z.tuple([z.number(), z.number()]),
	front: z.array(z.string()),
	elements: z.array(
		z.object({
			ref: z.string().regex(/^e\d+$/),
			role: z.string(),
			label: z.string().optional(),
			value: z.string().optional(),
			id: z.string().optional(),
			enabled: z.boolean().default(true),
			focused: z.boolean().optional(),
			offscreen: z.boolean().optional(),
			covered: z.boolean().optional(),
			frame: z.tuple([z.number(), z.number(), z.number(), z.number()]),
		}),
	),
});
const editableRoles = new Set([
	"textfield",
	"securefield",
	"textview",
	"searchfield",
]);
const controls = new Set([
	"button",
	"icon",
	"link",
	"cell",
	"switch",
	"toggle",
	"key",
	"slider",
	"tab",
	"menuitem",
	"stepper",
]);

export function snapshotResult(input: unknown, interactiveOnly: boolean) {
	const snap = AxSnapshot.parse(input);
	const [width, height] = snap.screen;
	const nodes = snap.elements.flatMap((e, index) => {
		const [x, y, width, height] = e.frame;
		const editable = editableRoles.has(e.role);
		const hittable =
			e.enabled &&
			!e.covered &&
			!e.offscreen &&
			width > 0 &&
			height > 0 &&
			(editable || controls.has(e.role));
		if (interactiveOnly && !hittable) return [];
		return [
			{
				index,
				ref: e.ref,
				type: e.role === "icon" ? "Button" : editable ? "TextField" : e.role,
				label: e.label,
				value: e.value,
				identifier: e.id,
				rect: { x, y, width, height },
				enabled: e.enabled,
				focused: e.focused,
				editable,
				hittable,
			},
		];
	});
	return {
		nodes,
		viewport: { width, height },
		appBundleId: frontApps(snap.front)[0],
	};
}

const coordinate = z.coerce.number().nonnegative();
export function targetArgs(positionals: string[]) {
	const [first, second] = positionals;
	if (first && /^@e\d+$/.test(first)) {
		return { consumed: 1, tap: { ref: first }, target: first };
	}
	if (first?.includes(" ")) {
		const [x, y] = z
			.tuple([coordinate, coordinate])
			.parse(first.trim().split(/\s+/));
		return { consumed: 1, tap: { x, y }, target: `${x} ${y}` };
	}
	const [x, y] = z.tuple([coordinate, coordinate]).parse([first, second]);
	return { consumed: 2, tap: { x, y }, target: `${x} ${y}` };
}

type Command = z.infer<typeof commandRequest>;

export class GatewayError extends Error {
	readonly code: string;
	readonly status: number;
	constructor(code: string, message: string, status = 400) {
		super(message);
		this.code = code;
		this.status = status;
	}
}

function argument(value: string | undefined) {
	return z.string().min(1).parse(value);
}

export async function deviceCommand(
	request: Command,
	phone: string,
	artifacts: Artifacts,
) {
	const { command, session, positionals, flags, meta } = request;
	const [first] = positionals;
	const device = { phone };
	const action = async (name: string, args: Record<string, unknown> = {}) => ({
		screen: screenText(
			await agentAction(name, { phone, after: "full", ...args }),
		),
	});
	const snapshot = async () =>
		snapshotResult(
			JSON.parse(await run("x86sim", ["--phone", phone, "snapshot", "--json"])),
			flags?.snapshotInteractiveOnly ?? false,
		);
	switch (command) {
		case "open": {
			if (!first) return { session };
			const bundle = first === "Settings" ? "com.apple.Preferences" : first;
			const screen = /^[a-z][a-z0-9+.-]*:/i.test(bundle)
				? await commands.open_url.run({ ...device, url: bundle })
				: await commands.launch.run({ ...device, bundle });
			return {
				session,
				appBundleId: bundle,
				screen,
				snapshot: await snapshot(),
			};
		}
		case "snapshot":
			return snapshot();
		case "click":
		case "press": {
			const { tap, consumed } = targetArgs(positionals);
			if (positionals.length !== consumed)
				throw new GatewayError("INVALID_ARGS", "Expected one ref or x and y");
			return { ...tap, screen: await commands.tap.run({ ...device, ...tap }) };
		}
		case "fill": {
			const { target, consumed } = targetArgs(positionals);
			if (positionals.length <= consumed)
				throw new GatewayError(
					"INVALID_ARGS",
					"Fill requires replacement text",
				);
			return action("type", {
				target,
				clear: true,
				text: positionals.slice(consumed).join(" "),
			});
		}
		case "type":
			return {
				screen: await commands.type.run({
					...device,
					text: positionals.join(" "),
				}),
			};
		case "home":
			return action("press", { button: "home" });
		case "swipe": {
			if (positionals.length === 4 || positionals.length === 5) {
				const [x1, y1, x2, y2] = z
					.tuple([coordinate, coordinate, coordinate, coordinate])
					.parse(positionals.slice(0, 4));
				return {
					screen: await commands.swipe.run({ ...device, x1, y1, x2, y2 }),
				};
			}
			return {
				screen: await commands.swipe.run({ ...device, direction: first }),
			};
		}
		case "scroll":
			return {
				screen: await commands.scroll.run({
					...device,
					direction: first,
					amount:
						positionals[1] === undefined ? undefined : Number(positionals[1]),
				}),
			};
		case "screenshot":
			// The lease supplies the resolved phone and the artifact supplies the PNG path.
			return artifacts.screenshot((path) => screenshot(phone, path));
		case "install":
		case "reinstall": {
			const id = argument(meta?.uploadedArtifactId);
			const appPath = argument(positionals.at(-1));
			return artifacts.install(id, async (path) => {
				const output = await commands.install.run({ ...device, path });
				const bundleId = output.match(
					/^install .+ \(([A-Za-z0-9.-]+)\): ok/m,
				)?.[1];
				return {
					app: bundleId ?? appPath,
					appPath,
					platform: "ios",
					bundleId,
				};
			});
		}
		case "terminate":
			return {
				screen: await commands.terminate.run({
					...device,
					bundle: argument(first),
				}),
			};
		case "open_url":
			return {
				screen: await commands.open_url.run({
					...device,
					url: argument(first),
				}),
			};
		case "logs":
			return { output: await commands.logs.run({ ...device, bundle: first }) };
		default:
			throw new GatewayError(
				"UNSUPPORTED_OPERATION",
				`simyard gateway does not support agent-device ${command}`,
			);
	}
}

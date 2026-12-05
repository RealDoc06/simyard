import { expect, test, vi } from "vitest";
import * as device from "../device.ts";
import { Artifacts } from "./artifacts.ts";
import { parseInput } from "./input.ts";
import {
	commandRequest,
	deviceCommand,
	snapshotResult,
	targetArgs,
} from "./rpc.ts";

test("gateway screenshots use the shared capture of the leased phone", async () => {
	using capture = vi.spyOn(device, "screenshot").mockResolvedValue("");
	const request = commandRequest.parse({
		command: "screenshot",
		session: "t3",
	});
	await expect(
		deviceCommand(request, "s48af7e9-1", new Artifacts("/unused")),
	).resolves.toMatchObject({
		artifacts: [{ field: "path", artifactType: "screenshot" }],
	});
	expect(capture).toHaveBeenCalledExactlyOnceWith(
		"s48af7e9-1",
		expect.stringMatching(/^\/unused\/.+\.png$/),
	);
});

test("preserves x86Sim refs and bounds in an interactive agent-device snapshot", () => {
	const request = commandRequest.parse({
		command: "snapshot",
		session: "t3-test",
		flags: { snapshotInteractiveOnly: true },
		meta: { leaseId: "abc123" },
	});
	const input = {
		schema: 1,
		screen: [402, 874],
		front: ["com.example.Counter"],
		elements: [
			{ ref: "e1", role: "text", frame: [2, 4, 50, 12], label: "Counter" },
			{
				ref: "e4",
				role: "textfield",
				frame: [20, 40, 120, 20],
				id: "input",
				label: "Name",
			},
			{
				ref: "e5",
				role: "button",
				frame: [20, 80, 120, 20],
				label: "Hidden",
				offscreen: true,
			},
		],
	};
	expect(
		snapshotResult(input, request.flags?.snapshotInteractiveOnly ?? false),
	).toMatchObject({
		appBundleId: "com.example.Counter",
		viewport: { width: 402, height: 874 },
		nodes: [
			{
				ref: "e4",
				identifier: "input",
				editable: true,
				hittable: true,
				rect: { x: 20, y: 40, width: 120, height: 20 },
			},
		],
	});
	expect(targetArgs(["@e4", "replacement text"])).toEqual({
		consumed: 1,
		tap: { ref: "@e4" },
		target: "@e4",
	});
	expect(targetArgs(["0", "20"])).toMatchObject({
		consumed: 2,
		tap: { x: 0, y: 20 },
	});
	expect(() => targetArgs(["@e"])).toThrow();
});

test("validates tagged touch, keyboard and orientation packets", () => {
	const make = (tag: number, data: unknown) =>
		Buffer.concat([Buffer.from([tag]), Buffer.from(JSON.stringify(data))]);
	expect(parseInput(make(3, { type: "begin", x: 0.21, y: 0.85 }))).toEqual({
		kind: "touch",
		type: "begin",
		x: 0.21,
		y: 0.85,
	});
	expect(parseInput(make(3, { type: "move", x: 1.1, y: 0 }))).toBeUndefined();
	expect(parseInput(make(6, { type: "up", usage: 225 }))).toEqual({
		kind: "key",
		type: "up",
		usage: 225,
	});
	expect(parseInput(make(7, { orientation: "landscape_left" }))).toEqual({
		kind: "orientation",
		orientation: "landscapeLeft",
	});
});

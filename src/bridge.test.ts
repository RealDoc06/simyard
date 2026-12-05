import { expect, test } from "vitest";
import { findAnswer, hasIsland, islandVisible, ringPath } from "./bridge.ts";

test("an answer is found by its request id once its line is complete", () => {
	const log =
		'result aaa {"ok":true}\nresult bbb {"ok":false,"error":"no routine x"}\nresult ccc {"ok":tr';
	expect(findAnswer(log, "bbb")).toEqual({ ok: false, error: "no routine x" });
	expect(findAnswer(log, "ccc")).toBeUndefined();
	expect(findAnswer(log, "zzz")).toBeUndefined();
});
test("the frame ring's guest path maps to the host path", () => {
	const env =
		"SIMFB_HZ=30\nSIMFB_RING=/Volumes/SystemRoot/run/user/1000/x86sim-a64-p1-simfb.ring\n";
	expect(ringPath(env)).toBe("/run/user/1000/x86sim-a64-p1-simfb.ring");
	expect(() => ringPath("SIMFB_HZ=30")).toThrow();
});
test("only models whose capabilities list a Dynamic Island have one", () => {
	const plist = (island: string) =>
		`<?xml version="1.0"?><plist version="1.0"><dict><key>capabilities</key><dict>${island}</dict></dict></plist>`;
	expect(
		hasIsland(plist("<key>DeviceSupportsDynamicIsland</key><true/>")),
	).toBe(true);
	expect(
		hasIsland(plist("<key>DeviceSupportsDynamicIsland</key><false/>")),
	).toBe(false);
	expect(hasIsland(plist(""))).toBe(false);
});
test("an island is seen only as a centred black pill on a lighter background", () => {
	// 200 x 40 strip filled with `background`, with a black box at the given columns and rows.
	const strip = (
		background: number,
		box?: [number, number, number, number],
	) => {
		const pixels = new Uint8Array(200 * 40).fill(background);
		if (box)
			for (let y = box[2]; y < box[3]; y++)
				pixels.fill(0, y * 200 + box[0], y * 200 + box[1]);
		return pixels;
	};
	const island: [number, number, number, number] = [69, 132, 7, 27];
	expect(islandVisible(strip(243, island))).toBe(true);
	expect(islandVisible(strip(28, island))).toBe(true);
	expect(islandVisible(strip(243))).toBe(false);
	// A black screen hides it, and so does a black bar across the whole width or one off centre.
	expect(islandVisible(strip(0, island))).toBe(false);
	expect(islandVisible(strip(243, [0, 200, 7, 27]))).toBe(false);
	expect(islandVisible(strip(243, [90, 180, 7, 27]))).toBe(false);
});

import { expect, test } from "vitest";
import { findAnswer, hasIsland, ringPath } from "./bridge.ts";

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

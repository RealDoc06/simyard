import { expect, test } from "vitest";
import { screenText, swipeArgs, tapArgs, unsettled } from "./device.ts";
import { choosePhone } from "./pool.ts";

test("tap uses snapshot points or a ref and rejects mixed or incomplete coordinates", () => {
	expect(tapArgs("@e7")).toEqual({ target: "@e7" });
	expect(tapArgs(undefined, 0, 20)).toEqual({ x: 0, y: 20 });
	expect(() => tapArgs("@e7", 0, 20)).toThrow();
	expect(() => tapArgs(undefined, 12)).toThrow();
});
test("actions and standalone snapshots have identical text, including references", () => {
	const screen =
		'device qa · 402x874 pt · front Settings\n  @e2 button "General" (22,39)';
	expect(screenText(`tapped @e7\n${screen}\n`)).toBe(screen);
	expect(screenText(screen)).toBe(screen);
	expect(() =>
		screenText("opened Settings; then no snapshot: timeout"),
	).toThrow("timeout");
});
test("only a single lease is implicit and explicit aliases select among leases", () => {
	const qa = { phone: "pool-1", alias: "qa" },
		ipad = { phone: "pool-2" };
	expect(choosePhone([qa])).toBe(qa);
	expect(choosePhone([qa, ipad], "qa")).toBe(qa);
	expect(choosePhone([qa, ipad], "pool-2")).toBe(ipad);
	expect(() => choosePhone([])).toThrow("No phone");
	expect(() => choosePhone([qa, ipad])).toThrow("Several");
	expect(() => choosePhone([qa], "absent")).toThrow("No lease");
});
test("a swipe takes a direction or four points, not both", () => {
	expect(swipeArgs("up")).toEqual({ direction: "up" });
	expect(swipeArgs(undefined, [201, 400, 201, 150])).toEqual({
		x1: 201,
		y1: 400,
		x2: 201,
		y2: 150,
	});
	expect(() => swipeArgs("up", [1, 2, 3, 4])).toThrow();
	expect(() => swipeArgs(undefined, [1, 2])).toThrow();
});
test("a screen is unsettled while an app does not answer or the front app is unknown", () => {
	const head = "device qa · 402x874 pt · front ";
	expect(
		unsettled(
			`${head}com.apple.springboard\nbusy (no answer): com.apple.Preferences\n@e1 icon "Maps" (1,2)`,
		),
	).toBe(true);
	expect(unsettled(`${head}?`)).toBe(true);
	expect(
		unsettled(`${head}com.apple.Preferences\n@e2 button "General" (22,39)`),
	).toBe(false);
});

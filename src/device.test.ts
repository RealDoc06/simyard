import { expect, test } from "vitest";
import {
	keyboardDrags,
	screenText,
	swipeArgs,
	tapArgs,
	unsettled,
} from "./device.ts";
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

test("with the keyboard up, scrolls and swipes stay above it; without it, x86Sim's gesture is used", () => {
	const keys = "qwertyuiopasdfghjkl"
		.split("")
		.map(
			(k, i) =>
				`  @e${i + 10} key "${k}" (${20 + (i % 10) * 40},${i < 10 ? 640 : 694})`,
		);
	const screen = [
		"device qa · 402x874 pt · front com.example.Counter",
		'  @e2 textfield "Type here" [focused] (201,150)',
		...keys,
	].join("\n");
	// keyboard top 640 - 72 = 568; band 131 to 560
	expect(keyboardDrags(screen, { direction: "down", amount: 0.5 })).toEqual([
		{ x1: 201, y1: 560, x2: 201, y2: 560 - 262.2, ms: 400 },
	]);
	const long = keyboardDrags(screen, { direction: "down", amount: 2 });
	expect(long).toHaveLength(3);
	expect(long?.every((d) => d.y2 >= 131 && d.y1 <= 560)).toBe(true);
	expect(keyboardDrags(screen, { direction: "up" })).toEqual([
		{ x1: 201, y1: 560, x2: 201, y2: 131.1, ms: 250 },
	]);
	expect(keyboardDrags(screen, { direction: "right" })?.[0]).toMatchObject({
		x1: 60.3,
		x2: 341.7,
	});
	// nine keys left on screen: x86Sim does not count that as the keyboard
	const nine = screen.replace(
		/(key "\w") \((\d+),640\)/g,
		"$1 [offscreen] ($2,640)",
	);
	expect(keyboardDrags(nine, { direction: "down" })).toBeUndefined();
});

test("Home is the front app with widgets drawn, and the widgets follow its icons", () => {
	const head = "device qa · 402x874 pt · front ";
	const widgets = [
		"app com.apple.chrono.WidgetRenderer-Default:",
		'@e19 text "No Events Today" (75,108)',
	];
	const icons = ["home screen:", '@e1 icon "Maps" (82,200)'];
	const status = "status bar: 9:41";
	expect(
		screenText(
			[
				`${head}com.apple.chrono.WidgetRenderer-Default`,
				...widgets,
				...icons,
				status,
			].join("\n"),
		),
	).toBe(
		[`${head}com.apple.springboard`, ...icons, ...widgets, status].join("\n"),
	);
	// Under an app the widgets are covered.
	const settings = [
		"app com.apple.Preferences:",
		'@e4 button "General" (201,319)',
	];
	expect(
		screenText(
			[
				`${head}com.apple.chrono.WidgetRenderer-Default, com.apple.Preferences`,
				...widgets,
				...settings,
			].join("\n"),
		),
	).toBe([`${head}com.apple.Preferences`, ...settings].join("\n"));
});

import { expect, test } from "vitest";
import { screenText, tapArgs } from "./device.ts";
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

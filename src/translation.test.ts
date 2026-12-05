import { expect, test } from "vitest";
import { closestTable, placementKeys } from "./translation.ts";

test("a placement table's keys are its runtime-relative paths", () => {
	const table = [
		"2ac000000 1c000 19a40 1764460800 System/Library/CoreServices/SpringBoard.app/SpringBoard",
		"2ac030000 8000 5e10 1764460800 usr/libexec/locationd",
		"2f0000000 4000 3000 1764460800 Containers/Bundle/Application/ABC/Counter.app/Counter",
		"2f0010000 4000 3000 1764460800 /absolute/elsewhere",
		"",
	].join("\n");
	expect(placementKeys(table)).toEqual([
		"System/Library/CoreServices/SpringBoard.app/SpringBoard",
		"usr/libexec/locationd",
		"Containers/Bundle/Application/ABC/Counter.app/Counter",
	]);
});

test("the closest table is the same platform's, not the longest", () => {
	// iOS 27.3 beta 2 against x86Sim v0.10.2's shipped tables (iOS 27.0 and 27.2, tvOS, visionOS, watchOS).
	const tables = [
		{ name: "24A434", present: 165, total: 169 },
		{ name: "24B8117", present: 818, total: 825 },
		{ name: "24K150", present: 690, total: 771 },
		{ name: "24N120", present: 1480, total: 1679 },
		{ name: "24S118", present: 763, total: 1127 },
	];
	expect(closestTable(tables)?.name).toBe("24B8117");
	expect(closestTable([{ present: 0, total: 10 }])).toBeUndefined();
});

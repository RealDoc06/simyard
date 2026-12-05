import { expect, test } from "vitest";
import { placementKeys } from "./translation.ts";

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

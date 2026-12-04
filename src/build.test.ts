import { expect, test } from "vitest";
import { buildErrors } from "./build.ts";

test("a failed build reports the compiler's error lines without colour codes or duplicates", () => {
	const log = [
		"== build Counter for arm64-apple-ios-simulator (debug)",
		"[2 / 7] Counter",
		"error: SwiftCompile normal arm64 /p/ContentView.swift failed with a nonzero exit code. Command line: cd /p",
		"/p/ContentView.swift:12:58: \x1b[1;31merror: \x1b[1;39mcannot convert value of type 'String' to expected argument type 'Int'\x1b[0;0m",
		'\x1b[0;36m12 |\x1b[0;0m     Button { count += "x" }',
		"/p/ContentView.swift:12:58: error: cannot convert value of type 'String' to expected argument type 'Int'",
		"error: Build failed",
	].join("\n");
	expect(buildErrors(log)).toBe(
		"/p/ContentView.swift:12:58: error: cannot convert value of type 'String' to expected argument type 'Int'",
	);
});
test("without compiler diagnostics it keeps other error lines, else the log's tail", () => {
	expect(
		buildErrors("linking\nld64.lld: error: undefined symbol: _foo\ndone"),
	).toBe("ld64.lld: error: undefined symbol: _foo");
	expect(buildErrors("one\ntwo\nno scheme named Foo")).toBe(
		"one\ntwo\nno scheme named Foo",
	);
});

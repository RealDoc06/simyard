import { expect, it } from "vitest";
import { parseSsim, passes } from "./fidelity-compare.ts";

it("reads FFmpeg's combined score, including perfect frames", () => {
	expect(parseSsim("n:1 R:0.91 G:0.8 B:1 All:0.903333 (10.15)")).toBe(0.903333);
	expect(parseSsim("All:1.000000 (inf)")).toBe(1);
	expect(() => parseSsim("no frames")).toThrow();
});
it("requires both thresholds, including their boundaries", () => {
	expect(passes(0.01, 0.99, 0.01, 0.99)).toBe(true);
	expect(passes(0.011, 1, 0.01, 0.99)).toBe(false);
	expect(passes(0, 0.989, 0.01, 0.99)).toBe(false);
});

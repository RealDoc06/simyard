import { expect, it } from "vitest";
import {
	animation,
	blurFrames,
	differentShare,
	parseSsim,
	parseSsimFrames,
	passes,
	sharpness,
} from "./fidelity-compare.ts";

it("reads FFmpeg's combined score, including perfect frames", () => {
	expect(parseSsim("n:1 R:0.91 G:0.8 B:1 All:0.903333 (10.15)")).toBe(0.903333);
	expect(parseSsim("All:1.000000 (inf)")).toBe(1);
	expect(() => parseSsim("no frames")).toThrow();
});
it("reads one score per frame from FFmpeg's stats file", () => {
	const log =
		"n:1 R:1 All:0.95 (13.0)\nn:2 R:1 All:1.000000 (inf)\n[Parsed_ssim] SSIM All:0.97 (15)";
	expect(parseSsimFrames(log)).toEqual([0.95, 1]);
});
it("requires both thresholds, including their boundaries", () => {
	expect(passes(0.01, 0.99, 0.01, 0.99)).toBe(true);
	expect(passes(0.011, 1, 0.01, 0.99)).toBe(false);
	expect(passes(0, 0.989, 0.01, 0.99)).toBe(false);
});
it("counts differing pixels inside a region and outside its masks", () => {
	// 2x2 RGB: only the bottom-right pixel differs, by more than the tolerance
	const a = new Uint8Array(12),
		b = new Uint8Array(12);
	b[9] = 10;
	expect(differentShare(a, b, 2, 4, [0, 0, 2, 2])).toBe(0.25);
	expect(differentShare(a, b, 2, 10, [0, 0, 2, 2])).toBe(0);
	expect(differentShare(a, b, 2, 4, [1, 1, 1, 1])).toBe(1);
	expect(differentShare(a, b, 2, 4, [0, 0, 2, 2], [[1, 1, 1, 1]])).toBe(0);
});
it("finds where an animation starts and settles, and how many frames move", () => {
	const still = new Uint8Array(4),
		lit = (v: number) => new Uint8Array(4).fill(v);
	// two still frames, three animation frames of which one repeats its predecessor (dropped), then the final frame
	const frames = [
		still,
		still,
		lit(50),
		lit(50),
		lit(150),
		lit(200),
		lit(200),
		lit(200),
	];
	expect(animation(frames)).toEqual({ start: 2, end: 5, frames: 3, moving: 2 });
	expect(animation([still, still])).toBeUndefined();
});
it("rates a sharp edge above a blurred one", () => {
	const edge = new Uint8Array(25),
		soft = new Uint8Array(25);
	for (let y = 0; y < 5; y++)
		for (let x = 0; x < 5; x++) {
			edge[y * 5 + x] = x < 2 ? 0 : 255;
			soft[y * 5 + x] = x * 60;
		}
	expect(sharpness(edge, 5)).toBeGreaterThan(sharpness(soft, 5));
});
it("counts softened animation frames but not black ones", () => {
	const edge = new Uint8Array(25),
		soft = new Uint8Array(25),
		black = new Uint8Array(25);
	for (let y = 0; y < 5; y++)
		for (let x = 0; x < 5; x++) {
			edge[y * 5 + x] = x < 2 ? 40 : 255;
			soft[y * 5 + x] = 100 + x * 10;
		}
	const frames = [edge, soft, black, edge];
	expect(blurFrames(frames, { start: 1, end: 3 }, 5)).toBe(1);
});

import { expect, test } from "vitest";
import {
	findBehind,
	type Latest,
	parseUpstreamPins,
	renderBody,
} from "./upstream.ts";

const pins = parseUpstreamPins({
	x86sim: { repo: "x86sim/x86sim", release: "v0.10.1" },
	darling: { repo: "x86sim/darling", branch: "x86sim", sha: "aaa" },
	dynarmic: { repo: "x86sim/dynarmic", branch: "x86sim", sha: "bbb" },
	metal2vulkan: { repo: "x86sim/metal2vulkan", branch: "x86sim", sha: "ccc" },
});

const current: Latest = {
	x86sim: "v0.10.1",
	darling: "aaa",
	dynarmic: "bbb",
	metal2vulkan: "ccc",
};

test("reports only the pins that differ, with a compare URL", () => {
	const behind = findBehind(pins, { ...current, x86sim: "v0.10.2" });

	expect(behind).toEqual([
		{
			name: "x86sim",
			repo: "x86sim/x86sim",
			pinned: "v0.10.1",
			latest: "v0.10.2",
			compareUrl: "https://github.com/x86sim/x86sim/compare/v0.10.1...v0.10.2",
		},
	]);
});

test("reports nothing when every pin matches upstream", () => {
	expect(findBehind(pins, current)).toEqual([]);
	expect(renderBody([])).toBe("All upstream pins are current.");
});

test("rejects an upstream.json entry without its pinned value", () => {
	expect(() =>
		parseUpstreamPins({
			x86sim: { repo: "x86sim/x86sim", release: "v0.10.1" },
			darling: { repo: "x86sim/darling", branch: "x86sim" },
			dynarmic: { repo: "x86sim/dynarmic", branch: "x86sim", sha: "bbb" },
			metal2vulkan: {
				repo: "x86sim/metal2vulkan",
				branch: "x86sim",
				sha: "ccc",
			},
		}),
	).toThrow();
});

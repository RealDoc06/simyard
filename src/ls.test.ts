import { expect, test } from "vitest";
import type { Runtime } from "./catalogue.ts";
import { formatTable, merge, pick } from "./ls.ts";

function runtime(name: string, version: string, build: string): Runtime {
	return {
		name,
		version,
		build,
		beta: name.includes("beta"),
		archs: ["arm64"],
		sizeBytes: 1,
	};
}

// Newest first, as runtimes.json lists them.
const catalogue = [
	runtime("iOS 27.3 beta 2", "27.3", "24C5049d"),
	runtime("iOS 27.2", "27.2", "24B8117"),
	runtime("iOS 27.1", "27.1", "24A94425"),
	runtime("iOS 26.5", "26.5", "23F77"),
	runtime("iOS 26.4", "26.4", "23E100"),
	runtime("iOS 18.6", "18.6", "22G86"),
	runtime("iOS 17.5", "17.5", "21F79"),
];

const phone = { processes: 0, memoryMB: 0, running: false };

test("merge sets state and counts devices, processes and RAM per build", () => {
	const rows = merge(
		catalogue,
		[
			{ version: "27.2", build: "24B8117" },
			{ version: "26.4", build: "23E100" },
		],
		[
			{
				...phone,
				model: "iPhone 17 Pro",
				build: "24B8117",
				running: true,
				processes: 60,
				memoryMB: 1000,
			},
			{
				...phone,
				model: "iPad Pro 13-inch (M5)",
				build: "24B8117",
				running: true,
				processes: 50,
				memoryMB: 500,
			},
			{ ...phone, model: "iPhone 17", build: "24B8117" },
			{ ...phone, model: "iPhone 17", build: "23E100" },
			{ ...phone, model: "iPhone 17", build: undefined },
		],
	);
	expect(rows.find((r) => r.build === "24B8117")).toMatchObject({
		state: "running",
		devices: 3,
		iphones: 2,
		ipads: 1,
		processes: 110,
		ramMB: 1500,
	});
	expect(rows.find((r) => r.build === "23E100")).toMatchObject({
		state: "installed",
		devices: 1,
		processes: null,
		ramMB: null,
	});
	expect(rows.find((r) => r.build === "24C5049d")?.state).toBe("available");
});

test("merge excludes pool templates from device counts", () => {
	const rows = merge(
		catalogue.slice(0, 2),
		[{ version: "27.2", build: "24B8117" }],
		[
			{ ...phone, model: "iPhone 17 Pro", build: "24B8117" },
			{ ...phone, model: "iPhone 17 Pro", build: "24B8117", template: true },
			{ ...phone, model: "iPad Pro 11-inch (M5)", build: "24B8117" },
			{
				...phone,
				model: "iPad Pro 11-inch (M5)",
				build: "24B8117",
				template: true,
			},
		],
	);
	expect(rows.find((r) => r.build === "24B8117")).toMatchObject({
		devices: 2,
		iphones: 1,
		ipads: 1,
	});
});

test("merge lists installed runtimes Apple no longer offers, in version order", () => {
	const rows = merge(catalogue, [{ version: "26.9", build: "23X1" }], []);
	expect(rows.map((r) => r.build).slice(2, 5)).toEqual([
		"24A94425",
		"23X1",
		"23F77",
	]);
	expect(rows[3]).toMatchObject({ name: "iOS 26.9", state: "installed" });
});

test("pick keeps the newest beta, three majors' newest releases and anything local", () => {
	const rows = merge(catalogue, [{ version: "17.5", build: "21F79" }], []);
	expect(pick(rows).map((r) => r.name)).toEqual([
		"iOS 27.3 beta 2",
		"iOS 27.2",
		"iOS 26.5",
		"iOS 18.6",
		"iOS 17.5",
	]);
});

test("formatTable pads columns and dashes what does not apply", () => {
	const rows = merge(
		catalogue.slice(0, 2),
		[{ version: "27.2", build: "24B8117" }],
		[
			{
				...phone,
				model: "iPhone 17",
				build: "24B8117",
				running: true,
				processes: 61,
				memoryMB: 1219,
			},
		],
	);
	expect(formatTable(rows)).toBe(
		[
			"RUNTIME          BUILD     STATE      DEVICES  PROCS  RAM",
			"iOS 27.3 beta 2  24C5049d  available  -        -      -",
			"iOS 27.2         24B8117   running    1        61     1.2 GB",
		].join("\n"),
	);
});

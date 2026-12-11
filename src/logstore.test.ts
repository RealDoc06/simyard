import {
	mkdir,
	mkdtemp,
	readdir,
	rm,
	truncate,
	writeFile,
} from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "vitest";
import { trimLogStore } from "./logstore.ts";

test("a book keeps its newest files up to the limit, and the two newest whatever their size", async () => {
	const store = await mkdtemp(join(tmpdir(), "simyard-logstore-"));
	try {
		const file = (n: number) => `${n.toString(16).padStart(16, "0")}.tracev3`;
		const fill = async (book: string, sizes: number[]) => {
			await mkdir(join(store, book));
			for (const [n, size] of sizes.entries())
				await writeFile(join(store, book, file(n + 9)), Buffer.alloc(size));
		};
		await fill("Persist", [40, 40, 40, 40, 40]);
		await fill("Special", [500, 500, 500]);
		await mkdir(join(store, "timesync"));
		await writeFile(join(store, "timesync", file(1)), "boot records");
		await writeFile(join(store, "Persist", "notes.txt"), "not a log file");

		expect(await trimLogStore(store, 100)).toBe(3 * 40 + 500);
		// Counters 9 to 13: three of 40 bytes would pass 100, so the two newest stay.
		expect((await readdir(join(store, "Persist"))).sort()).toEqual([
			file(12),
			file(13),
			"notes.txt",
		]);
		expect((await readdir(join(store, "Special"))).sort()).toEqual([
			file(10),
			file(11),
		]);
		expect(await readdir(join(store, "timesync"))).toEqual([file(1)]);
		expect(await trimLogStore(store, 100)).toBe(0);
	} finally {
		await rm(store, { recursive: true });
	}
});

test("by default a book keeps 8 MB", async () => {
	const store = await mkdtemp(join(tmpdir(), "simyard-logstore-"));
	try {
		await mkdir(join(store, "Persist"));
		// four files of 3 MB, sparse: the two newest (6 MB) stay, a third would pass 8 MB
		const names = [1, 2, 3, 4].map(
			(n) => `${n.toString(16).padStart(16, "0")}.tracev3`,
		);
		for (const name of names) {
			await writeFile(join(store, "Persist", name), "");
			await truncate(join(store, "Persist", name), 3 * 1024 * 1024);
		}
		expect(await trimLogStore(store)).toBe(2 * 3 * 1024 * 1024);
		expect((await readdir(join(store, "Persist"))).sort()).toEqual(
			names.slice(2),
		);
	} finally {
		await rm(store, { recursive: true });
	}
});

test("a phone without a log store has nothing to trim", async () => {
	expect(await trimLogStore(join(tmpdir(), "simyard-no-such-store"))).toBe(0);
});

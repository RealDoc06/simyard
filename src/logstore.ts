import { readdir, rm, stat } from "node:fs/promises";
import { join } from "node:path";
import { data } from "./x86sim.ts";

// A phone's os_log store, `data/var/db/diagnostics`. Apple's logd writes every process's log entries there, in
// numbered files per book, and deletes old ones only at its own limits: about 520 MB of ordinary entries
// (Persist) plus the errors (Special), per phone. simyard keeps less. Nothing simyard shows comes from the store:
// `simyard logs` reads x86Sim's own per-app files in `data/var/log`. Inside the phone the only difference is how
// far back `log show` and OSLogStore reach.
const books = ["Persist", "Special", "Signpost", "HighVolume"];

// What a book keeps: its newest files up to this many bytes, and always the two newest (logd writes to the last).
// The same cap as x86Sim's live trim during a lease, where the patch set has one (patches/0071).
export const bookBytes = 8 * 1024 * 1024;

// Deletes the oldest files of each book of `store` beyond `keep` bytes. Returns the bytes freed. logd finds its
// files by listing the folder each time it purges, so a file that is gone is simply not there for it.
export async function trimLogStore(store: string, keep = bookBytes) {
	let freed = 0;
	for (const book of books) {
		const dir = join(store, book);
		// Named by a counter in hex, 16 digits: sorted by name is sorted by age.
		const names = (await readdir(dir).catch(() => []))
			.filter((n) => /^[0-9a-f]{16}\.tracev3$/.test(n))
			.sort()
			.reverse();
		let kept = 0;
		for (const [index, name] of names.entries()) {
			const file = join(dir, name);
			const size = (await stat(file).catch(() => undefined))?.size ?? 0;
			kept += size;
			// Past the limit once, every older file goes: what stays has no gaps.
			if (index < 2 || kept <= keep) continue;
			await rm(file, { force: true });
			freed += size;
		}
	}
	return freed;
}

// Trims the log store of phone `name` (`s1234567-1`), running or not. Called when the phone is released.
export function trimPhoneLogs(name: string) {
	return trimLogStore(
		join(data, "var", `device-a64-${name}`, "data/var/db/diagnostics"),
	);
}

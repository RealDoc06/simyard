// Calls one of Apple's CoreSimulatorBridge routines inside a running phone, the way CoreSimulator does on a Mac.
// x86Sim's in-device helper (host/openurl, docs/protocols/BRIDGE.md upstream) is the Bridge's client: a request is
// the line `req <id> <json>` renamed into <device>/data/tmp/x86sim-openurl under an flock on `<queue>.lock` once the
// queue is empty, and its answer is the line `result <id> <json>` appended to
// <device>/data/var/log/x86sim-openurl.log. Used by `screenshot` to hide the Dynamic Island as simctl does.
import { execFile } from "node:child_process";
import { randomBytes } from "node:crypto";
import { open, readFile, stat, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { promisify } from "node:util";
import { type } from "arktype";
import { parse as parsePlist } from "plist";

const Answer = type({ ok: "boolean", "error?": "string", "kr?": "number" });

// The answer line for request `id` in the helper's log text, parsed; undefined until it is complete.
export function findAnswer(log: string, id: string) {
	const prefix = `result ${id} `;
	const line = log.split("\n").find((l) => l.startsWith(prefix));
	if (!line) return undefined;
	try {
		return Answer.assert(JSON.parse(line.slice(prefix.length)));
	} catch {
		// read while the helper was still writing the line
		return undefined;
	}
}

// Sends `routine` with integer arguments to the Bridge of the phone whose device folder is `device` and waits up to
// 10 s for its answer. Throws when the routine fails or nothing answers.
export async function bridge(device: string, routine: string, ints: number[]) {
	const queue = join(device, "data/tmp/x86sim-openurl");
	const log = join(device, "data/var/log/x86sim-openurl.log");
	const id = randomBytes(6).toString("hex");
	const start = await stat(log).then(
		(s) => s.size,
		() => 0,
	);
	const staging = `${queue}.new.${process.pid}.${id}`;
	const request = { cmd: "bridge", routine, ints };
	await writeFile(staging, `req ${id} ${JSON.stringify(request)}\n`);
	// The helper takes the queue file whole; wait for an earlier request to be taken, as x86Sim's clients do.
	await promisify(execFile)("flock", [
		`${queue}.lock`,
		"sh",
		"-c",
		'i=0; while [ -e "$1" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done; mv "$2" "$1"',
		"sh",
		queue,
		staging,
	]);
	for (let waited = 0; waited < 10_000; waited += 50) {
		await delay(50);
		const file = await open(log).catch(() => undefined);
		if (!file) continue;
		try {
			const { size } = await file.stat();
			const buffer = Buffer.alloc(Math.max(size - start, 0));
			await file.read(buffer, 0, buffer.length, start);
			const answer = findAnswer(buffer.toString("utf8"), id);
			if (!answer) continue;
			if (!answer.ok || (answer.kr ?? 0) !== 0)
				throw new Error(
					`Bridge ${routine} failed: ${answer.error ?? `kr ${answer.kr}`}`,
				);
			return;
		} finally {
			await file.close();
		}
	}
	throw new Error(`Bridge ${routine}: no answer in 10 s`);
}

// The Linux path of a device's frame ring, from its sim.env (SIMFB_RING, written for the guest under /Volumes/SystemRoot).
export function ringPath(simEnv: string) {
	const value = /^SIMFB_RING=(.+)$/m.exec(simEnv)?.[1]?.trim();
	if (!value) throw new Error("sim.env has no SIMFB_RING");
	return value.replace(/^\/Volumes\/SystemRoot(?=\/)/, "");
}

const Capabilities = type({
	capabilities: { "DeviceSupportsDynamicIsland?": "boolean" },
});

// True when a device's capabilities.plist says its model has a Dynamic Island.
export function hasIsland(capabilities: string) {
	return (
		Capabilities.assert(parsePlist(capabilities)).capabilities
			.DeviceSupportsDynamicIsland === true
	);
}

// The ring's frame counter (header offset 32, x86Sim docs/protocols/SIMFB.md). Also moves the reader stamp
// (want_ns at 48) 3 s ahead, as x86Sim's readers do, so simfb publishes changes at once instead of holding them.
async function frameSeq(ring: string) {
	const file = await open(ring, "r+");
	try {
		const word = Buffer.alloc(8);
		word.writeBigUInt64LE(BigInt(Date.now() + 3000) * 1_000_000n);
		await file.write(word, 0, 8, 48);
		await file.read(word, 0, 8, 32);
		return word.readBigUInt64LE();
	} finally {
		await file.close();
	}
}

// Runs `capture` with the Dynamic Island hidden, as CoreSimulator does for `simctl io screenshot`: suppressed
// through the Bridge, then the next published frame awaited (up to 3 s) so the capture cannot show the old screen.
// Devices without an island run `capture` as is.
export async function withoutIsland<T>(
	device: string,
	capture: () => Promise<T>,
) {
	if (!hasIsland(await readFile(join(device, "capabilities.plist"), "utf8")))
		return capture();
	const ring = ringPath(await readFile(join(device, "sim.env"), "utf8"));
	const before = await frameSeq(ring);
	await bridge(device, "set_dynamic_island_suppressed", [1]);
	try {
		for (let waited = 0; waited < 3000; waited += 50) {
			if ((await frameSeq(ring)) > before) break;
			await delay(50);
		}
		return await capture();
	} finally {
		await bridge(device, "set_dynamic_island_suppressed", [0]);
	}
}

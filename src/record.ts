// Runs under the per-phone flock in x86sim.record, inside the AppImage environment, as `record.ts DIR PHONE PATH
// LEASE` to start (LEASE: the JSON of the lease the recording is for, empty for a phone outside a pool) or
// `record.ts DIR PHONE` to stop. A start leaves `record.ts DIR PHONE "" watch` behind, outside the flock, to end the
// recording with its lease.
// x86Sim's start/stop recorder hardcodes 60 fps. Its underlying recorder accepts --fps.
import { spawn } from "node:child_process";
import { once } from "node:events";
import { open, readFile, rename, rm, stat, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { z } from "zod";
import { leaseEnded, poolDir, RecordedLease } from "./pool.ts";
import { keepAwake, spawnRecorder } from "./x86sim.ts";

const [dir, phone, path, extra] = process.argv.slice(2);
if (!dir || !phone || !process.env.X86SIM_APP)
	throw new Error("Run through simyard record_start or record_stop");
const state = join(dir, `${phone}.json`),
	log = join(dir, `${phone}.log`);
const Recording = z.object({
	pid: z.number(),
	start: z.string(),
	path: z.string(),
	// absent in a recording started before recordings ended with their lease
	lease: RecordedLease.optional(),
});
const stored = await readFile(state, "utf8").catch(
	(err: NodeJS.ErrnoException) => {
		if (err.code !== "ENOENT") throw err;
		return null;
	},
);
const previous = stored ? Recording.parse(JSON.parse(stored)) : null;

async function startTime(pid: number) {
	const line = await readFile(`/proc/${pid}/stat`, "utf8").catch(() => "");
	const fields = line.slice(line.lastIndexOf(")") + 2).split(" ");
	return fields[0] === "Z" ? undefined : fields[19];
}

// How long x86Sim's recorder has to say it records. On devbox the first record_start after a take took 12.0 s and
// later ones 1.3 to 1.8 s, so the former 10 s failed a live case once; 30 s leaves the first start room on a busy
// or slower host without hiding a recorder that never starts.
const startupLimitMs = 30_000;
// How often the watcher looks at the recording's lease: a few seconds of the next holder's screen at most.
const watchEveryMs = 2000;

// Asks the recorder to finish its MP4 and waits until it has. Does nothing when it already ended.
async function stopRecorder(recording: z.infer<typeof Recording>) {
	if ((await startTime(recording.pid)) !== recording.start) return;
	const command = await readFile(
		`/proc/${recording.pid}/cmdline`,
		"utf8",
	).catch(() => "");
	if (
		command.split("\0").includes(recording.path) &&
		command.split("\0").includes("recordVideo")
	) {
		try {
			process.kill(recording.pid, "SIGTERM");
		} catch (error) {
			if (
				!(error instanceof Error && "code" in error && error.code === "ESRCH")
			)
				throw error;
		}
	} else if ((await startTime(recording.pid)) === recording.start)
		throw new Error("Recorded PID belongs to another process");
	for (let i = 0; (await startTime(recording.pid)) === recording.start; i++) {
		if (i >= 600) throw new Error("Recorder is still finalizing the MP4");
		await delay(100);
	}
}

if (extra === "watch") {
	// Ends the recording when its lease ends, so it never films the phone's next holder. The file stays for
	// record_stop (or the next take of the phone) to collect.
	const watched = previous;
	while (watched?.lease && (await startTime(watched.pid)) === watched.start) {
		if (await leaseEnded(poolDir, watched.lease)) {
			await stopRecorder(watched);
			break;
		}
		await delay(watchEveryMs);
	}
} else if (path) {
	const lease = extra ? RecordedLease.parse(JSON.parse(extra)) : undefined;
	if (previous)
		throw new Error("Finish the previous recording with record_stop first");
	// A frozen phone is thawed first (its dropped pages can take 30 s to read back), outside the recorder's own
	// startup limit below. The recorder then keeps the phone awake itself.
	const sleep = await keepAwake(phone);
	const output = await open(log, "w", 0o600);
	const child = spawnRecorder(phone, path, output.fd);
	try {
		await once(child, "spawn");
	} finally {
		await output.close();
	}
	const pid = child.pid;
	if (!pid) throw new Error("Could not start x86Sim's recorder");
	try {
		const start = await startTime(pid);
		const deadline = Date.now() + startupLimitMs;
		for (;;) {
			const message = await readFile(log, "utf8");
			if (child.exitCode !== null || child.signalCode !== null)
				throw new Error(message.trim() || "Recorder exited during startup");
			if (start && message.includes("x86sim: recording ")) {
				await writeFile(
					`${state}.tmp`,
					JSON.stringify({ pid, start, path, lease }),
					{ mode: 0o600 },
				);
				await rename(`${state}.tmp`, state);
				child.unref();
				spawn(
					process.execPath,
					[fileURLToPath(import.meta.url), dir, phone, "", "watch"],
					{ detached: true, stdio: "ignore" },
				).unref();
				console.log(JSON.stringify({ phone, path, fps: 30 }));
				break;
			}
			if (Date.now() >= deadline)
				throw new Error(`Recorder startup timed out: ${message}`);
			await delay(50);
		}
	} catch (error) {
		child.kill("SIGTERM");
		throw error;
	} finally {
		sleep();
	}
} else {
	if (!previous) throw new Error(`No recording for ${phone}`);
	await stopRecorder(previous);
	const message = await readFile(log, "utf8");
	const bytes = (await stat(previous.path).catch(() => null))?.size;
	await rm(state);
	if (!message.includes("x86sim: wrote ") || !bytes)
		throw new Error(message.trim() || "No video written");
	console.log(JSON.stringify({ phone, path: previous.path, bytes }));
}

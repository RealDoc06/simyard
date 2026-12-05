// Times what an agent waits for, through the same `bin/simyard` an agent would call:
//   node scripts/bench-speed.ts OUT_DIR --app PATH.app --bundle ID [--runs 3] [--steps install,launch,frames,take]
//     [--translate]
// install  reinstalls the app over itself, then times two cold launches of it (launch1, launch2) and the three
//          together (total): an install is only as fast as the launch it leaves behind
// launch   terminates the app, then times `launch` until it returns the app's settled screen
// frames   records a cold launch at 30 fps and counts the frames from the first change to the settled app
//          (Apple's simulator: 13 for the launch zoom)
// take     stops the leased phone, then times `take` from the stopped pool (a boot)
// Every sample is one JSON line in OUT_DIR/speed.jsonl with the host's 1-minute load and disk pressure (the share
// of the last 10 s some task waited for I/O) before it, so samples taken on a busy host can be told apart. A
// median/min/max table per step goes to stdout. Needs one phone taken, or none (it takes one). `--translate` makes
// `install` ask for x86Sim's install-time translation.
import { execFile, execFileSync } from "node:child_process";
import { appendFile, mkdir, readFile } from "node:fs/promises";
import { availableParallelism } from "node:os";
import { join, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { parseArgs, promisify } from "node:util";
import { animation } from "./fidelity-compare.ts";

const cli = fileURLToPath(new URL("../bin/simyard", import.meta.url));
const simyard = async (...args: string[]) =>
	(await promisify(execFile)(cli, args, { maxBuffer: 64 << 20 })).stdout;
const load = async () =>
	Number((await readFile("/proc/loadavg", "utf8")).split(" ")[0]);
const ioWait = async () =>
	Number(
		/some avg10=([\d.]+)/.exec(
			await readFile("/proc/pressure/io", "utf8").catch(() => ""),
		)?.[1] ?? Number.NaN,
	);

// Grey frames of a recording at a quarter of its size, as scripts/fidelity-compare.ts scores animations.
function greyFrames(path: string) {
	const size = execFileSync(
		"ffprobe",
		[
			"-v",
			"error",
			"-select_streams",
			"v:0",
			"-show_entries",
			"stream=width,height",
			"-of",
			"csv=p=0",
			path,
		],
		{ encoding: "utf8" },
	);
	const [w = 0, h = 0] = size
		.trim()
		.split(",")
		.map((n) => Math.round(Number(n) / 4));
	const data = execFileSync(
		"ffmpeg",
		[
			"-v",
			"error",
			"-i",
			path,
			"-vf",
			`scale=${w}:${h},format=gray`,
			"-f",
			"rawvideo",
			"pipe:1",
		],
		{ maxBuffer: 1 << 30 },
	);
	const frames: Uint8Array[] = [];
	for (let i = 0; i + w * h <= data.length; i += w * h)
		frames.push(data.subarray(i, i + w * h));
	return frames;
}

const { values, positionals } = parseArgs({
	allowPositionals: true,
	options: {
		app: { type: "string" },
		bundle: { type: "string" },
		runs: { type: "string", default: "3" },
		steps: { type: "string", default: "install,launch,frames" },
		translate: { type: "boolean", default: false },
	},
});
const [outArg] = positionals;
if (!outArg || !values.app || !values.bundle)
	throw new Error(
		"usage: bench-speed.ts OUT_DIR --app PATH.app --bundle ID [--runs N] [--steps install,launch,frames,take] [--translate]",
	);
const out = resolve(outArg);
const { app, bundle } = values;
const runs = Number(values.runs);
await mkdir(out, { recursive: true });

type Sample = {
	step: string;
	run: number;
	value: number;
	load1: number;
	io: number;
};
const samples: Sample[] = [];
// Records one sample: `measure` returns the value itself, or nothing to use its wall time in seconds.
async function sample(
	step: string,
	run: number,
	measure: () => Promise<number | undefined>,
) {
	const [load1, io] = [await load(), await ioWait()];
	const start = performance.now();
	const value = (await measure()) ?? (performance.now() - start) / 1000;
	const row = { step, run, value: Math.round(value * 100) / 100, load1, io };
	samples.push(row);
	await appendFile(
		join(out, "speed.jsonl"),
		`${JSON.stringify({ ...row, at: new Date().toISOString() })}\n`,
	);
	console.error(JSON.stringify(row));
}

let phone = "";
const ensurePhone = async () => {
	const taken = await simyard("screen").then(
		(screen) => /^device (.+?) · /m.exec(screen)?.[1],
		() => undefined,
	);
	if (taken) phone = taken;
	else
		await sample("take", 0, async () => {
			phone = JSON.parse(await simyard("take", "--json")).phone;
			return undefined;
		});
};
await ensurePhone();
// `terminate` itself answers when the app was not running; anything else it throws must stop the run, or the
// next launch would be timed against an app that is still up.
const quit = () => simyard("terminate", "--bundle", bundle);
// Times one launch from a terminated app until `launch` returns the app's settled screen.
const coldLaunch = async (step: string, run: number) => {
	await quit();
	await delay(3000);
	await sample(step, run, async () => {
		const screen = await simyard("launch", "--bundle", bundle);
		if (!screen.includes(bundle))
			throw new Error(`launch returned another app:\n${screen}`);
		return undefined;
	});
};

for (const step of values.steps.split(","))
	for (let run = 1; run <= runs; run++) {
		if (step === "install") {
			const before = samples.length;
			await sample(step, run, async () => {
				await simyard(
					"install",
					"--path",
					app,
					...(values.translate ? ["--translate"] : []),
				);
				return undefined;
			});
			await coldLaunch("launch1", run);
			await coldLaunch("launch2", run);
			const parts = samples.slice(before);
			await sample("total", run, async () =>
				parts.reduce((sum, s) => sum + s.value, 0),
			);
		} else if (step === "launch") await coldLaunch(step, run);
		else if (step === "frames") {
			await quit();
			await delay(3000);
			const video = join(out, `launch-${run}.mp4`);
			await simyard("record_start", "--path", video);
			await delay(1000);
			await simyard("launch", "--bundle", bundle);
			await delay(2000);
			await simyard("record_stop");
			await sample(step, run, async () => animation(greyFrames(video))?.frames);
		} else if (step === "take") {
			await simyard("release", "--phone", phone);
			// Stopped through x86Sim itself: simyard has no command that turns a pool phone off.
			const { run: x86 } = await import("../src/x86sim.ts");
			await delay(5000);
			await x86("x86sim", ["stop", phone]);
			await delay(10_000);
			await sample(step, run, async () => {
				phone = JSON.parse(await simyard("take", "--json")).phone;
				return undefined;
			});
		} else throw new Error(`Unknown step ${step}`);
	}

const median = (v: number[]) => {
	const s = [...v].sort((a, b) => a - b);
	return s[Math.floor(s.length / 2)] ?? Number.NaN;
};
console.log(`host: ${availableParallelism()} CPUs, phone ${phone}`);
console.log("step      n  median     min     max  load1  io%");
for (const step of new Set(samples.map((s) => s.step))) {
	const rows = samples.filter((s) => s.step === step);
	const v = rows.map((s) => s.value);
	console.log(
		[
			step.padEnd(8),
			String(v.length).padStart(2),
			median(v).toFixed(2).padStart(7),
			Math.min(...v)
				.toFixed(2)
				.padStart(7),
			Math.max(...v)
				.toFixed(2)
				.padStart(7),
			median(rows.map((s) => s.load1))
				.toFixed(1)
				.padStart(6),
			median(rows.map((s) => s.io))
				.toFixed(0)
				.padStart(4),
		].join(" "),
	);
}

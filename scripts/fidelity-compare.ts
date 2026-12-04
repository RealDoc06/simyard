// Compares a simyard capture with the reference from Apple's simulator (docs/FIDELITY.md):
//   node scripts/fidelity-compare.ts REF_DIR CANDIDATE_DIR [--regions FILE] [--min-ssim N] [--max-different N]
//     [--tolerance N] [--min-motion-ssim N]
// Every PNG in REF_DIR is scored whole and per named region (FFmpeg SSIM and the share of pixels that differ by
// more than the tolerance), with date-dependent masks hidden in both; every MP4 is aligned on its first changed frame
// and scored frame by frame. Writes CANDIDATE_DIR/report.json and a diff heatmap per file (diff-<name>.png); exits 1
// unless everything passes. The regions come from REF_DIR/regions.json, else scripts/fidelity-regions.json.
import { execFileSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { basename, join } from "node:path";
import { parseArgs } from "node:util";
import { type } from "arktype";

const Rect = type(["number", "number", "number", "number"]);
type Rect = typeof Rect.infer;
const Mask = type({ name: "string", rect: Rect, why: "string" });
type Mask = typeof Mask.infer;
const Regions = type({
	images: type({
		"[string]": { "regions?": { "[string]": Rect }, "masks?": Mask.array() },
	}),
	"videos?": type({ "[string]": { "masks?": Mask.array() } }),
});

export function parseSsim(log: string) {
	const match = /\bAll:(-?\d+(?:\.\d+)?)\s*\(/.exec(log);
	if (!match) throw Error("FFmpeg did not report an SSIM score");
	return Number(match[1]);
}

// FFmpeg's ssim stats_file output: one "n:<frame> ... All:<score> (<dB>)" line per frame, in order.
export function parseSsimFrames(log: string) {
	return [...log.matchAll(/^n:\d+ .*\bAll:(-?\d+(?:\.\d+)?)\s*\(/gm)].map((m) =>
		Number(m[1]),
	);
}

export function passes(
	share: number,
	ssim: number,
	maxShare: number,
	minSsim: number,
) {
	return share <= maxShare && ssim >= minSsim;
}

// Share of the pixels inside `rect` (default: the whole frame) and outside every mask whose R, G or B differs by
// more than `tolerance`. `a` and `b` are packed RGB24 frames `width` pixels wide.
export function differentShare(
	a: Uint8Array,
	b: Uint8Array,
	width: number,
	tolerance: number,
	rect: Rect,
	masks: readonly Rect[] = [],
) {
	const [x0, y0, w, h] = rect;
	let different = 0,
		counted = 0;
	for (let y = y0; y < y0 + h; y++) {
		for (let x = x0; x < x0 + w; x++) {
			if (
				masks.some(
					([mx, my, mw, mh]) =>
						x >= mx && x < mx + mw && y >= my && y < my + mh,
				)
			)
				continue;
			counted++;
			const i = 3 * (y * width + x);
			for (let c = 0; c < 3; c++) {
				if (Math.abs((a[i + c] ?? 0) - (b[i + c] ?? 0)) > tolerance) {
					different++;
					break;
				}
			}
		}
	}
	return counted ? different / counted : 0;
}

// Mean absolute difference of two grey frames, 0 to 255.
export function meanDiff(a: Uint8Array, b: Uint8Array) {
	let sum = 0;
	for (let i = 0; i < a.length; i++) sum += Math.abs((a[i] ?? 0) - (b[i] ?? 0));
	return sum / a.length;
}

// Mean absolute Laplacian of a grey frame: lower when the frame is blurred. Compared between the two recordings
// frame by frame, it shows whether a blur in Apple's animation is also in simyard's.
export function sharpness(frame: Uint8Array, width: number) {
	const height = frame.length / width;
	let sum = 0;
	for (let y = 1; y < height - 1; y++) {
		for (let x = 1; x < width - 1; x++) {
			const i = y * width + x;
			sum += Math.abs(
				4 * (frame[i] ?? 0) -
					(frame[i - 1] ?? 0) -
					(frame[i + 1] ?? 0) -
					(frame[i - width] ?? 0) -
					(frame[i + width] ?? 0),
			);
		}
	}
	return sum / ((width - 2) * (height - 2));
}

// The animation in a recording: `start` is the first frame that differs visibly (mean grey difference above
// `threshold`) from the first frame, `end` the first frame from which every later frame matches the last one, and
// `moving` the frames in between that differ from their predecessor (fewer than Apple's means dropped frames).
export function animation(frames: readonly Uint8Array[], threshold = 1) {
	const first = frames[0],
		last = frames.at(-1);
	if (!first || !last) throw Error("Empty recording");
	const start = frames.findIndex((f) => meanDiff(f, first) > threshold);
	if (start < 0) return undefined;
	let end = frames.length - 1;
	while (end > start && meanDiff(frames[end - 1] ?? last, last) <= threshold)
		end--;
	let moving = 0;
	for (let i = start; i < end; i++)
		if (meanDiff(frames[i] ?? last, frames[i - 1] ?? last) > 0.05) moving++;
	return { start, end, frames: end - start, moving };
}

// How many frames of an animation (from `animation`) are visibly softer than both its first and its settled
// frame (sharpness below 80% of the lower of the two). Dark frames do not count: black is missing content, not blur.
export function blurFrames(
	frames: readonly Uint8Array[],
	anim: { start: number; end: number },
	width: number,
) {
	const before = frames[anim.start - 1] ?? frames[0],
		after = frames[anim.end];
	if (!before || !after) return 0;
	const limit =
		0.8 * Math.min(sharpness(before, width), sharpness(after, width));
	let count = 0;
	for (let i = anim.start; i < anim.end; i++) {
		const f = frames[i];
		if (!f) continue;
		const mean = f.reduce((sum, v) => sum + v, 0) / f.length;
		if (mean > 32 && sharpness(f, width) < limit) count++;
	}
	return count;
}

function fraction(value: string) {
	const n = Number(value);
	if (!value.trim() || !Number.isFinite(n) || n < 0 || n > 1)
		throw Error("Threshold must be between 0 and 1");
	return n;
}

function pngSize(path: string) {
	const png = readFileSync(path);
	if (
		!png.subarray(0, 8).equals(Buffer.from("89504e470d0a1a0a", "hex")) ||
		png.toString("ascii", 12, 16) !== "IHDR"
	)
		throw Error(`${basename(path)} is not a PNG`);
	return { width: png.readUInt32BE(16), height: png.readUInt32BE(20) };
}

function decode(path: string, args: string[], bytes: number) {
	return execFileSync(
		"ffmpeg",
		["-v", "error", "-i", path, ...args, "-f", "rawvideo", "pipe:1"],
		{ maxBuffer: bytes + 1 },
	);
}

// Filter that blacks out the masks, so neither side's masked content counts in SSIM.
function hide(masks: readonly Mask[]) {
	return [
		"format=gbrp",
		...masks.map(
			({ rect: [x, y, w, h] }) => `drawbox=${x}:${y}:${w}:${h}:black:t=fill`,
		),
	].join(",");
}

function ssim(ref: string, candidate: string, prep: string) {
	return execFileSync(
		"ffmpeg",
		[
			"-hide_banner",
			"-nostats",
			"-i",
			ref,
			"-i",
			candidate,
			"-filter_complex",
			`[0:v]${prep}[a];[1:v]${prep}[b];[a][b]ssim=stats_file=-`,
			"-frames:v",
			"1",
			"-f",
			"null",
			"-",
		],
		{
			encoding: "utf8",
			stdio: ["ignore", "pipe", "pipe"],
			maxBuffer: 64 << 20,
		},
	);
}

// Amplified per-pixel difference in grey (white = differs), masks in blue, regions outlined in red. `frames` picks
// the frame of each input to use (default: the first).
function heatmap(
	ref: string,
	candidate: string,
	out: string,
	masks: readonly Mask[],
	regions: Record<string, Rect>,
	frames = [0, 0],
) {
	const [fa, fb] = frames.map((n) => `select=eq(n\\,${n}),`);
	const boxes = [
		...masks.map(
			({ rect: [x, y, w, h] }) => `drawbox=${x}:${y}:${w}:${h}:blue@0.6:t=fill`,
		),
		...Object.values(regions).map(
			([x, y, w, h]) => `drawbox=${x}:${y}:${w}:${h}:red:t=4`,
		),
	];
	execFileSync("ffmpeg", [
		"-v",
		"error",
		"-y",
		"-i",
		ref,
		"-i",
		candidate,
		"-filter_complex",
		[
			`[0:v]${fa}format=gbrp[a];[1:v]${fb}format=gbrp[b]`,
			`[a][b]blend=all_mode=difference,format=gray,lutyuv=y='min(val*8\\,255)',format=rgb24${boxes.map((b) => `,${b}`).join("")}`,
		].join(";"),
		"-frames:v",
		"1",
		out,
	]);
}

type Options = {
	tolerance: number;
	maxShare: number;
	minSsim: number;
	minMotionSsim: number;
};

function compareImage(
	ref: string,
	candidate: string,
	spec: { regions?: Record<string, Rect>; masks?: Mask[] },
	o: Options,
	heat: string,
) {
	const { width, height } = pngSize(ref);
	const next = pngSize(candidate);
	if (width !== next.width || height !== next.height)
		throw Error(
			`Expected ${width}x${height}, got ${next.width}x${next.height}`,
		);
	const masks = spec.masks ?? [];
	const size = width * height * 3;
	const args = ["-frames:v", "1", "-pix_fmt", "rgb24"];
	const a = decode(ref, args, size),
		b = decode(candidate, args, size);
	const rows = Object.entries({
		whole: [0, 0, width, height] as Rect,
		...spec.regions,
	}).map(([region, rect]) => {
		const [x, y, w, h] = rect;
		const share = differentShare(
			a,
			b,
			width,
			o.tolerance,
			rect,
			masks.map((m) => m.rect),
		);
		const score = parseSsim(
			ssim(ref, candidate, `${hide(masks)},crop=${w}:${h}:${x}:${y}`),
		);
		return {
			region,
			ssim: score,
			differentShare: share,
			pass: passes(share, score, o.maxShare, o.minSsim),
		};
	});
	heatmap(ref, candidate, heat, masks, spec.regions ?? {});
	return { masks: masks.map((m) => `${m.name}: ${m.why}`), regions: rows };
}

function greyFrames(path: string, width: number, height: number) {
	const w = Math.round(width / 4),
		h = Math.round(height / 4);
	const data = decode(path, ["-vf", `scale=${w}:${h},format=gray`], 64 << 24);
	const frames: Uint8Array[] = [];
	for (let i = 0; i + w * h <= data.length; i += w * h)
		frames.push(data.subarray(i, i + w * h));
	return { frames, width: w };
}

function videoSize(path: string) {
	const out = execFileSync(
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
	const [width, height] = out.trim().split(",").map(Number);
	if (!width || !height) throw Error(`${basename(path)}: no video stream`);
	return { width, height };
}

function compareVideo(
	ref: string,
	candidate: string,
	spec: { masks?: Mask[] },
	o: Options,
	heat: string,
) {
	const { width, height } = videoSize(ref);
	const next = videoSize(candidate);
	if (width !== next.width || height !== next.height)
		throw Error(
			`Expected ${width}x${height}, got ${next.width}x${next.height}`,
		);
	const masks = spec.masks ?? [];
	const r = greyFrames(ref, width, height),
		c = greyFrames(candidate, width, height);
	const ra = animation(r.frames),
		ca = animation(c.frames);
	if (!ra) throw Error("Reference recording never changes");
	if (!ca) throw Error("Candidate recording never changes");
	// Score from a few frames before the motion to a second after the slower of the two settles.
	const lead = Math.min(5, ra.start, ca.start);
	const span = Math.min(
		Math.max(ra.frames, ca.frames) + 30 + lead,
		r.frames.length - ra.start + lead,
		c.frames.length - ca.start + lead,
	);
	const trim = (from: number) =>
		`trim=start_frame=${from},setpts=PTS-STARTPTS,`;
	const log = execFileSync(
		"ffmpeg",
		[
			"-hide_banner",
			"-nostats",
			"-i",
			ref,
			"-i",
			candidate,
			"-filter_complex",
			`[0:v]${trim(ra.start - lead)}${hide(masks)}[a];[1:v]${trim(ca.start - lead)}${hide(masks)}[b];[a][b]ssim=stats_file=-`,
			"-frames:v",
			String(span),
			"-f",
			"null",
			"-",
		],
		{
			encoding: "utf8",
			stdio: ["ignore", "pipe", "pipe"],
			maxBuffer: 64 << 20,
		},
	);
	const scores = parseSsimFrames(log);
	const frames = scores.map((score, i) => {
		const rf = r.frames[ra.start - lead + i],
			cf = c.frames[ca.start - lead + i];
		return {
			offset: i - lead,
			ssim: score,
			refSharpness: rf ? sharpness(rf, r.width) : Number.NaN,
			candidateSharpness: cf ? sharpness(cf, c.width) : Number.NaN,
		};
	});
	const during = frames.filter(
		(f) => f.offset >= 0 && f.offset < Math.max(ra.frames, ca.frames),
	);
	const settled = frames.filter(
		(f) => f.offset >= Math.max(ra.frames, ca.frames),
	);
	const mean = (xs: number[]) =>
		xs.length ? xs.reduce((s, x) => s + x, 0) / xs.length : Number.NaN;
	// Blur in both: if Apple's animation passes through softened frames, simyard's must too.
	const refBlur = blurFrames(r.frames, ra, r.width),
		candBlur = blurFrames(c.frames, ca, c.width);
	const blurInBoth = refBlur === 0 || candBlur > 0;
	const motionInBoth = ca.moving >= ra.moving - 2;
	const minMotion = Math.min(...during.map((f) => f.ssim));
	const settledSsim = mean(settled.map((f) => f.ssim));
	const pass =
		Math.abs(ra.frames - ca.frames) <= 2 &&
		motionInBoth &&
		blurInBoth &&
		minMotion >= o.minMotionSsim &&
		settledSsim >= o.minSsim;
	// The heatmap shows the animation frame that differs most.
	const worst = during.reduce(
		(w, f) => (f.ssim < w.ssim ? f : w),
		during[0] ?? { offset: 0, ssim: 1 },
	);
	heatmap(ref, candidate, heat, masks, {}, [
		ra.start + worst.offset,
		ca.start + worst.offset,
	]);
	const sample = new Set([
		-lead,
		0,
		2,
		4,
		6,
		8,
		10,
		12,
		15,
		20,
		25,
		30,
		Math.max(ra.frames, ca.frames),
	]);
	return {
		masks: masks.map((m) => `${m.name}: ${m.why}`),
		reference: ra,
		candidate: ca,
		minMotionSsim: minMotion,
		meanMotionSsim: mean(during.map((f) => f.ssim)),
		settledSsim,
		motionInBoth,
		blurInBoth,
		blurFrames: { reference: refBlur, candidate: candBlur },
		worstOffset: worst.offset,
		pass,
		frames: frames.filter((f) => sample.has(f.offset)),
	};
}

function main() {
	const {
		values,
		positionals: [ref, candidate, ...extra],
	} = parseArgs({
		allowPositionals: true,
		options: {
			regions: { type: "string" },
			"min-ssim": { type: "string", default: "0.99" },
			"min-motion-ssim": { type: "string", default: "0.95" },
			"max-different": { type: "string", default: "0.01" },
			tolerance: { type: "string", default: "4" },
		},
	});
	if (!ref || !candidate || extra.length)
		throw Error(
			"Usage: node scripts/fidelity-compare.ts REF CANDIDATE [--regions FILE] [--min-ssim N] [--min-motion-ssim N] [--max-different N] [--tolerance N]",
		);
	const o: Options = {
		minSsim: fraction(values["min-ssim"]),
		minMotionSsim: fraction(values["min-motion-ssim"]),
		maxShare: fraction(values["max-different"]),
		tolerance: Number(values.tolerance),
	};
	if (!Number.isInteger(o.tolerance) || o.tolerance < 0 || o.tolerance > 255)
		throw Error("Tolerance must be an integer between 0 and 255");
	const regionsFile =
		values.regions ??
		(existsSync(join(ref, "regions.json"))
			? join(ref, "regions.json")
			: new URL("./fidelity-regions.json", import.meta.url).pathname);
	const spec = Regions.assert(JSON.parse(readFileSync(regionsFile, "utf8")));
	const files = readdirSync(ref).sort();
	const attempt = <T>(fn: () => T) => {
		try {
			return fn();
		} catch (error) {
			return {
				pass: false,
				error: error instanceof Error ? error.message : String(error),
			};
		}
	};
	const images = Object.fromEntries(
		files
			.filter((f) => /\.png$/i.test(f))
			.map((name) => [
				name,
				attempt(() =>
					compareImage(
						join(ref, name),
						join(candidate, name),
						spec.images[name] ?? {},
						o,
						join(candidate, `diff-${name}`),
					),
				),
			]),
	);
	const videos = Object.fromEntries(
		files
			.filter((f) => /\.mp4$/i.test(f))
			.map((name) => [
				name,
				attempt(() =>
					compareVideo(
						join(ref, name),
						join(candidate, name),
						spec.videos?.[name] ?? {},
						o,
						join(candidate, `diff-${basename(name, ".mp4")}.png`),
					),
				),
			]),
	);
	for (const [name, result] of Object.entries(images)) {
		console.log(name, "masks" in result ? result.masks.join("; ") : "");
		console.table("regions" in result ? result.regions : [result]);
	}
	for (const [name, result] of Object.entries(videos)) {
		console.log(name);
		if ("frames" in result) {
			const { frames, masks: _, ...summary } = result;
			console.table(
				[summary.reference, summary.candidate].map((a, i) => ({
					side: i ? "candidate" : "reference",
					...a,
				})),
			);
			console.table({ ...summary, reference: undefined, candidate: undefined });
			console.table(frames);
		} else console.table([result]);
	}
	const pass = [...Object.values(images), ...Object.values(videos)].every(
		(r) => ("regions" in r ? r.regions.every((x) => x.pass) : r.pass),
	);
	writeFileSync(
		join(candidate, "report.json"),
		`${JSON.stringify({ thresholds: o, regionsFile, pass, images, videos }, null, 2)}\n`,
	);
	console.log(pass ? "PASS" : "FAIL", join(candidate, "report.json"));
	if (!pass) process.exitCode = 1;
}
if (import.meta.main) main();

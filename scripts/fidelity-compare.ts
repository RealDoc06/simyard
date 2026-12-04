import { execFileSync } from "node:child_process";
import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { parseArgs } from "node:util";

export function parseSsim(log: string) {
	const match = /\bAll:(-?\d+(?:\.\d+)?)\s*\(/.exec(log);
	if (!match) throw Error("FFmpeg did not report an SSIM score");
	return Number(match[1]);
}

export function passes(
	share: number,
	ssim: number,
	maxShare: number,
	minSsim: number,
) {
	return share <= maxShare && ssim >= minSsim;
}

function fraction(value: string) {
	const n = Number(value);
	if (!value.trim() || !Number.isFinite(n) || n < 0 || n > 1)
		throw Error("Threshold must be between 0 and 1");
	return n;
}

function frame(path: string) {
	const png = readFileSync(path);
	if (
		!png.subarray(0, 8).equals(Buffer.from("89504e470d0a1a0a", "hex")) ||
		png.toString("ascii", 12, 16) !== "IHDR"
	)
		throw Error("Invalid PNG");
	return { width: png.readUInt32BE(16), height: png.readUInt32BE(20) };
}

function pixels(path: string, size: number) {
	const data = execFileSync(
		"ffmpeg",
		[
			"-v",
			"error",
			"-i",
			path,
			"-frames:v",
			"1",
			"-pix_fmt",
			"rgb24",
			"-f",
			"rawvideo",
			"pipe:1",
		],
		{ maxBuffer: size * 3 },
	);
	if (data.length !== size * 3) throw Error("Unexpected decoded frame size");
	return data;
}

function compare(
	ref: string,
	candidate: string,
	mask: boolean,
	tolerance: number,
) {
	const { width, height } = frame(ref);
	const next = frame(candidate);
	if (width !== next.width || height !== next.height)
		throw Error(
			`Expected ${width}x${height}, got ${next.width}x${next.height}`,
		);
	const size = width * height;
	const a = pixels(ref, size),
		b = pixels(candidate, size);
	// The iPhone clock sits left of the island, in the top 5% of the portrait frame.
	const maskWidth = mask ? Math.round(width * 0.26) : 0;
	const maskHeight = mask ? Math.round(height * 0.05) : 0;
	let different = 0;
	for (let y = 0; y < height; y++) {
		for (let x = y < maskHeight ? maskWidth : 0; x < width; x++) {
			const i = 3 * (y * width + x);
			if (
				[0, 1, 2].some(
					(channel) =>
						Math.abs(a.readUInt8(i + channel) - b.readUInt8(i + channel)) >
						tolerance,
				)
			)
				different++;
		}
	}
	const prep =
		maskWidth && maskHeight
			? `format=gbrp,drawbox=0:0:${maskWidth}:${maskHeight}:black:t=fill`
			: "format=gbrp";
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
			`[0:v]${prep}[a];[1:v]${prep}[b];[a][b]ssim=stats_file=-`,
			"-frames:v",
			"1",
			"-f",
			"null",
			"-",
		],
		{ encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] },
	);
	// stats_file prints per-frame component scores and All, independent of the logger.
	return {
		width,
		height,
		differentShare: different / (size - maskWidth * maskHeight),
		ssim: parseSsim(log),
	};
}

function main() {
	const {
		values,
		positionals: [ref, candidate, ...extra],
	} = parseArgs({
		allowPositionals: true,
		options: {
			"mask-clock": { type: "boolean", default: false },
			"min-ssim": { type: "string", default: "0.99" },
			"max-different": { type: "string", default: "0.01" },
			tolerance: { type: "string", default: "4" },
		},
	});
	if (!ref || !candidate || extra.length)
		throw Error(
			"Usage: node scripts/fidelity-compare.ts REF CANDIDATE [--mask-clock] [--min-ssim N] [--max-different N] [--tolerance N]",
		);
	const minSsim = fraction(values["min-ssim"]),
		maxShare = fraction(values["max-different"]),
		tolerance = Number(values.tolerance);
	if (!Number.isInteger(tolerance) || tolerance < 0 || tolerance > 255)
		throw Error("Tolerance must be an integer between 0 and 255");
	const names = readdirSync(ref)
		.filter((f) => /\.png$/i.test(f))
		.sort();
	if (!names.length) throw Error("No reference PNGs");
	const rows = names.map((name) => {
		try {
			const result = compare(
				join(ref, name),
				join(candidate, name),
				values["mask-clock"],
				tolerance,
			);
			return {
				name,
				...result,
				pass: passes(result.differentShare, result.ssim, maxShare, minSsim),
			};
		} catch (error) {
			return {
				name,
				pass: false,
				error: error instanceof Error ? error.message : String(error),
			};
		}
	});
	console.table(rows);
	writeFileSync(
		join(candidate, "report.json"),
		`${JSON.stringify(
			{
				minSsim,
				maxShare,
				tolerance,
				maskClock: values["mask-clock"],
				images: rows,
			},
			null,
			2,
		)}\n`,
	);
	if (!rows.every((row) => row.pass)) process.exitCode = 1;
}
if (import.meta.main) main();

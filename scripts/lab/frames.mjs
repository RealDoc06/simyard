// node ~/wt/frames.mjs VIDEO...  (cwd ~/wt/b): launch animation frames of each recording, as bench-speed.ts counts them
import { execFileSync } from "node:child_process";
const { animation } = await import(process.cwd() + "/scripts/fidelity-compare.ts");
for (const path of process.argv.slice(2)) {
	const size = execFileSync("ffprobe", ["-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height", "-of", "csv=p=0", path], { encoding: "utf8" });
	const [w = 0, h = 0] = size.trim().split(",").map((n) => Math.round(Number(n) / 4));
	const data = execFileSync("ffmpeg", ["-v", "error", "-i", path, "-vf", `scale=${w}:${h},format=gray`, "-f", "rawvideo", "pipe:1"], { maxBuffer: 1 << 30 });
	const frames = [];
	for (let i = 0; i + w * h <= data.length; i += w * h) frames.push(data.subarray(i, i + w * h));
	console.log(path.split("/").pop(), JSON.stringify(animation(frames)), "of", frames.length);
}

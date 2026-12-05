// node ~/wt/last.mjs A.mp4 B.mp4: mean and largest grey difference (0-255) between the last frames, full size
import { execFileSync } from "node:child_process";
const last = (p) => execFileSync("ffmpeg", ["-v", "error", "-sseof", "-0.2", "-i", p, "-update", "1", "-frames:v", "1", "-vf", "format=gray", "-f", "rawvideo", "pipe:1"], { maxBuffer: 1 << 28 });
const [a, b] = process.argv.slice(2).map(last);
let sum = 0, max = 0, n = Math.min(a.length, b.length), over = 0;
for (let i = 0; i < n; i++) { const d = Math.abs(a[i] - b[i]); sum += d; if (d > max) max = d; if (d > 8) over++; }
console.log(`bytes ${a.length} ${b.length}, mean ${(sum / n).toFixed(4)}, max ${max}, pixels differing by more than 8: ${over}`);

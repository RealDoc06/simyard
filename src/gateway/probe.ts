// Manual integration client. Feed the lease ID from agent-device's connection
// record and normalized coordinates for a control currently on screen.
import { execFile } from "node:child_process";
import { once } from "node:events";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { promisify } from "node:util";
import { WebSocket } from "ws";
import { z } from "zod";
import { home } from "../x86sim.ts";
import { videoTag } from "./avcc.ts";

const startCode = Buffer.from([0, 0, 0, 1]);

// Convert avcC SPS/PPS records or a length-prefixed access unit to Annex B
// for ffmpeg's raw H.264 decoder.
function parameterSets(data: Buffer) {
	const chunks: Buffer[] = [];
	let offset = 6;
	let count = data.readUInt8(5) & 31;
	for (let group = 0; group < 2; group++) {
		for (let i = 0; i < count; i++) {
			const n = data.readUInt16BE(offset);
			offset += 2;
			chunks.push(startCode, data.subarray(offset, offset + n));
			offset += n;
		}
		if (group === 0) count = data.readUInt8(offset++);
	}
	return chunks;
}

function annexB(data: Buffer) {
	const chunks: Buffer[] = [];
	for (let offset = 0; offset < data.length; ) {
		const length = data.readUInt32BE(offset);
		offset += 4;
		if (length > data.length - offset) throw new Error("Truncated AVCC NAL");
		chunks.push(startCode, data.subarray(offset, offset + length));
		offset += length;
	}
	return chunks;
}

async function probe() {
	const [lease, x, y, directory, seconds = "5"] = z
		.tuple([
			z.string().regex(/^[\w-]{1,128}$/),
			z.coerce.number().min(0).max(1),
			z.coerce.number().min(0).max(1),
			z.string().min(1),
			z.string().optional(),
		])
		.parse(process.argv.slice(2));
	const duration = z.coerce.number().min(2).max(60).parse(seconds) * 1000;
	const token =
		process.env.SIMYARD_GATEWAY_TOKEN ??
		(await readFile(join(home, "gateway.token"), "utf8")).trim();
	const port = process.env.SIMYARD_GATEWAY_PORT ?? "7381";
	const base = `127.0.0.1:${port}/v1/leases/${lease}`;
	const headers = { authorization: `Bearer ${token}` };
	const input = new WebSocket(`ws://${base}/input`, { headers });
	const controller = new AbortController();
	const timeout = setTimeout(() => controller.abort(), duration + 12_000);
	let firstFrame = false;
	let frames = 0;
	let touched = false;
	let framesBeforeTouch = 0;
	let collected: Buffer<ArrayBufferLike>[] = [];
	let video: Promise<void> | undefined;
	try {
		const admitted = new Promise<void>((resolve, reject) => {
			input.once("error", reject);
			input.once("close", () =>
				reject(new Error("Input socket closed before admission")),
			);
			input.on("message", (raw) => {
				if (Buffer.isBuffer(raw) && raw[0] === 0x83) resolve();
			});
		});
		const stream = await fetch(`http://${base}/stream`, {
			headers,
			signal: controller.signal,
		});
		if (!stream.ok || !stream.body)
			throw new Error(`Stream returned ${stream.status}`);
		const reader = stream.body.getReader();
		const live = Promise.withResolvers<void>();
		video = (async () => {
			let buffer = Buffer.alloc(0);
			for (;;) {
				const { done, value } = await reader.read();
				if (done) return;
				buffer = Buffer.concat([buffer, value]);
				while (buffer.length >= 5) {
					const length = buffer.readUInt32BE();
					if (length < 1 || length > 16 * 1024 * 1024)
						throw new Error("Invalid AVCC record length");
					if (length + 4 > buffer.length) break;
					const tag = buffer[4];
					const data = buffer.subarray(5, 4 + length);
					buffer = buffer.subarray(4 + length);
					if (tag === videoTag.config) collected.push(...parameterSets(data));
					if (tag === videoTag.key || tag === videoTag.delta) {
						collected.push(...annexB(data));
						frames++;
						firstFrame = true;
						live.resolve();
					}
				}
			}
		})();
		void video.catch(live.reject);
		const aborted = once(controller.signal, "abort").then(() => {
			throw new Error("Timed out waiting for video or input");
		});
		await Promise.race([Promise.all([admitted, live.promise]), aborted]);
		const touch = (type: "begin" | "end") =>
			input.send(
				Buffer.concat([
					Buffer.from([3]),
					Buffer.from(JSON.stringify({ type, x, y })),
				]),
			);
		await delay(duration / 2);
		framesBeforeTouch = frames;
		touch("begin");
		await delay(80);
		touch("end");
		touched = true;
		await delay(duration / 2);
	} finally {
		clearTimeout(timeout);
		controller.abort();
		input.close();
		await video?.catch(() => {});
	}
	if (!firstFrame || !touched || frames <= framesBeforeTouch)
		throw new Error("No picture received after the touch");
	await mkdir(directory, { recursive: true });
	const h264 = join(directory, "stream.h264");
	await writeFile(h264, Buffer.concat(collected));
	collected = [];
	const decode = async (frame: number, name: string) =>
		promisify(execFile)("ffmpeg", [
			"-v",
			"error",
			"-y",
			"-i",
			h264,
			"-vf",
			`select=eq(n\\,${frame})`,
			"-frames:v",
			"1",
			join(directory, name),
		]);
	await decode(0, "before.png");
	await decode(framesBeforeTouch, "during.png");
	await decode(frames - 1, "after.png");
	const [before, after] = await Promise.all([
		readFile(join(directory, "before.png")),
		readFile(join(directory, "after.png")),
	]);
	if (before.equals(after))
		throw new Error("Touch did not visibly change the decoded picture");
	console.log(
		`${frames} native ${before.readUInt32BE(16)}x${before.readUInt32BE(20)} frames, ${framesBeforeTouch} before touch`,
	);
}

if (import.meta.main) await probe();

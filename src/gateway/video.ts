import { spawn } from "node:child_process";
import { once } from "node:events";
import { type FileHandle, open } from "node:fs/promises";
import type { ServerResponse } from "node:http";
import { setTimeout as delay } from "node:timers/promises";
import { FlvAvc, packet, videoTag } from "./avcc.ts";
import type { Display } from "./backend.ts";

class FrameRing {
	private header = Buffer.alloc(192);
	private slotSequence = Buffer.alloc(8);
	private want = Buffer.alloc(8);
	private stampAt = 0;
	private sequence = 0n;
	private pixels: Buffer<ArrayBuffer> = Buffer.alloc(0);
	private file: FileHandle;
	constructor(file: FileHandle) {
		this.file = file;
	}

	async next(width: number, height: number) {
		const now = Date.now();
		if (now >= this.stampAt) {
			this.want.writeBigUInt64LE(BigInt(now + 3000) * 1_000_000n);
			await this.file.write(this.want, 0, 8, 48);
			this.stampAt = now + 500;
		}
		const h = this.header;
		const read = await this.file.read(h, 0, h.length, 0);
		if (read.bytesRead !== h.length || h.toString("ascii", 0, 4) !== "SFBR")
			throw new Error("Invalid x86Sim framebuffer ring");
		const slot = h.readUInt32LE(40);
		if (slot >= Math.min(h.readUInt32LE(8), 4)) return;
		const at = 64 + 32 * slot;
		const seq = h.readBigUInt64LE(at);
		if (!seq || seq === this.sequence) return;
		const stride = h.readUInt32LE(at + 24);
		const slotBytes = h.readUInt32LE(12);
		if (
			h.readUInt32LE(at + 16) !== width ||
			h.readUInt32LE(at + 20) !== height ||
			stride < width * 4 ||
			stride * height > slotBytes ||
			stride * height > 128 * 1024 * 1024
		)
			throw new Error("Unexpected x86Sim framebuffer dimensions");
		const count = stride * height;
		if (this.pixels.length !== count) this.pixels = Buffer.allocUnsafe(count);
		const copied = await this.file.read(
			this.pixels,
			0,
			count,
			4096 + slot * slotBytes,
		);
		await this.file.read(this.slotSequence, 0, 8, at);
		if (
			copied.bytesRead !== count ||
			this.slotSequence.readBigUInt64LE() !== seq
		)
			return;
		this.sequence = seq;
		if (stride !== width * 4) {
			for (let row = 1; row < height; row++)
				this.pixels.copyWithin(
					row * width * 4,
					row * stride,
					row * stride + width * 4,
				);
		}
		return this.pixels.subarray(0, width * height * 4);
	}
}

function rawArgs({ width, height }: Display) {
	return [
		"-hide_banner",
		"-loglevel",
		"error",
		"-f",
		"rawvideo",
		"-pixel_format",
		"bgra",
		"-video_size",
		`${width}x${height}`,
		"-framerate",
		"30",
		"-i",
		"pipe:0",
	];
}

async function jpeg(display: Display, pixels: Buffer, signal: AbortSignal) {
	const child = spawn(
		"ffmpeg",
		[
			...rawArgs(display),
			"-frames:v",
			"1",
			"-threads",
			"1",
			"-q:v",
			"3",
			"-f",
			"mjpeg",
			"pipe:1",
		],
		{ signal, killSignal: "SIGKILL", stdio: ["pipe", "pipe", "ignore"] },
	);
	const done = once(child, "close");
	done.catch(() => {});
	child.stdin.on("error", () => {});
	child.stdin.end(pixels);
	const chunks: Buffer[] = [];
	for await (const chunk of child.stdout) chunks.push(chunk);
	const [code] = await done;
	if (code === 0) return packet(videoTag.seed, Buffer.concat(chunks));
}

// One native-resolution encoder per lease, shared across reconnects and viewers.
// A viewer receives the current GOP so it can decode even when the screen is static.
export class Video {
	private viewers = new Set<ServerResponse>();
	private controller?: AbortController;
	private config: Buffer | undefined;
	private gop: Buffer[] = [];
	private display: Display;
	constructor(display: Display) {
		this.display = display;
	}

	add(res: ServerResponse) {
		res.writeHead(200, {
			"Content-Type": "application/octet-stream",
			"Cache-Control": "no-store",
			"X-Accel-Buffering": "no",
		});
		res.flushHeaders();
		if (this.config && this.gop.length) {
			this.write(res, this.config);
			for (const record of this.gop) this.write(res, record);
		}
		this.viewers.add(res);
		res.once("close", () => {
			this.viewers.delete(res);
			if (!this.viewers.size) this.controller?.abort();
		});
		if (this.controller?.signal.aborted !== false) this.start();
	}

	end(reason: string) {
		this.controller?.abort();
		const end = packet(videoTag.end, Buffer.from(JSON.stringify({ reason })));
		for (const res of this.viewers) {
			if (!res.destroyed) res.end(end);
		}
		this.viewers.clear();
	}

	private write(res: ServerResponse, bytes: Buffer) {
		if (res.destroyed) return;
		if (res.writableLength > 4 * 1024 * 1024) res.destroy();
		else res.write(bytes);
	}

	private broadcast(bytes: Buffer) {
		for (const res of this.viewers) this.write(res, bytes);
	}

	private start() {
		const controller = new AbortController();
		this.controller = controller;
		this.config = undefined;
		this.gop = [];
		void this.encode(controller.signal)
			.catch((error: unknown) => {
				if (!controller.signal.aborted) {
					console.error(
						"simyard gateway video:",
						error instanceof Error ? error.message : error,
					);
					for (const res of this.viewers) res.destroy();
				}
			})
			.finally(() => controller.abort());
	}

	private async encode(signal: AbortSignal) {
		const file = await open(this.display.ring, "r+");
		const ring = new FrameRing(file);
		const local = new AbortController();
		const stop = AbortSignal.any([signal, local.signal]);
		try {
			const child = spawn(
				"ffmpeg",
				[
					...rawArgs(this.display),
					"-an",
					"-c:v",
					"libx264",
					"-preset",
					"ultrafast",
					"-tune",
					"zerolatency",
					"-crf",
					"18",
					"-pix_fmt",
					"yuv420p",
					"-threads",
					"2",
					"-g",
					"30",
					"-flush_packets",
					"1",
					"-flvflags",
					"no_duration_filesize",
					"-f",
					"flv",
					"pipe:1",
				],
				{
					signal: stop,
					killSignal: "SIGKILL",
					stdio: ["pipe", "pipe", "inherit"],
				},
			);
			child.stdin.on("error", () => {});
			const demux = new FlvAvc();
			const output = async () => {
				for await (const chunk of child.stdout) {
					if (stop.aborted) break;
					for (const { tag, bytes } of demux.push(chunk)) {
						if (tag === videoTag.config) {
							this.config = bytes;
							this.gop = [];
						}
						if (tag === videoTag.key) this.gop = [bytes];
						if (tag === videoTag.delta && this.gop.length) this.gop.push(bytes);
						this.broadcast(bytes);
					}
				}
			};
			const exit = once(child, "exit").then(([code]) => {
				if (!stop.aborted) throw new Error(`FFmpeg exited (${code})`);
			});
			await Promise.race([exit, output(), this.feed(ring, child.stdin, stop)]);
		} finally {
			local.abort();
			await file.close();
		}
	}

	private async feed(
		ring: FrameRing,
		stdin: NodeJS.WritableStream,
		signal: AbortSignal,
	) {
		let first = true;
		let keepalive = performance.now() + 1500;
		while (!signal.aborted) {
			const started = performance.now();
			const pixels = await ring.next(this.display.width, this.display.height);
			if (pixels) {
				if (first) {
					first = false;
					void jpeg(this.display, Buffer.from(pixels), signal)
						.then((seed) => {
							if (seed && !signal.aborted) this.broadcast(seed);
						})
						.catch(() => {});
				}
				await new Promise<void>((resolve, reject) => {
					stdin.write(pixels, (error?: Error | null) =>
						error ? reject(error) : resolve(),
					);
				});
			}
			if (started >= keepalive) {
				// Unknown tags are ignored by the panel. Keep its HTTP reader alive
				// while a static screen produces no new frames.
				this.broadcast(packet(0, Buffer.alloc(0)));
				keepalive = started + 1500;
			}
			await delay(
				Math.max(0, Math.ceil(1000 / 30 - (performance.now() - started))),
				undefined,
				{ signal },
			);
		}
	}
}

import { spawn } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { once } from "node:events";
import { createReadStream, createWriteStream } from "node:fs";
import { lstat, mkdir, readdir, realpath, rm } from "node:fs/promises";
import type { IncomingMessage, ServerResponse } from "node:http";
import { basename, join, sep } from "node:path";
import { Transform } from "node:stream";
import { pipeline } from "node:stream/promises";
import { createGunzip } from "node:zlib";

const MiB = 1024 * 1024;
const maxUpload = 128 * MiB;
const maxExpanded = 256 * MiB;

function limit(max: number, hash?: ReturnType<typeof createHash>) {
	let seen = 0;
	return new Transform({
		transform(chunk: Buffer, _encoding, callback) {
			seen += chunk.length;
			if (seen > max) callback(new Error("App upload exceeds the size limit"));
			else {
				hash?.update(chunk);
				callback(null, chunk);
			}
		},
	});
}

async function unpack(path: string, dir: string) {
	await mkdir(dir);
	const tar = spawn(
		"tar",
		[
			"--extract",
			"--file=-",
			"--directory",
			dir,
			"--no-same-owner",
			"--no-same-permissions",
		],
		{ stdio: ["pipe", "ignore", "ignore"] },
	);
	const done = once(tar, "exit");
	done.catch(() => {});
	try {
		await pipeline(
			createReadStream(path),
			createGunzip(),
			limit(maxExpanded),
			tar.stdin,
		);
		const [code] = await done;
		if (code !== 0) throw new Error("Could not extract .app archive");
	} finally {
		tar.kill();
	}
	const entries = await readdir(dir);
	if (entries.length !== 1 || !entries[0]?.endsWith(".app"))
		throw new Error("Upload must contain one .app bundle");
	const app = join(dir, entries[0]);
	if (!(await lstat(app)).isDirectory())
		throw new Error("Expected an .app directory");
	const canonical = await realpath(app);
	// Framework version symlinks are valid, but every link must stay in the app.
	for (const entry of await readdir(app, {
		recursive: true,
		withFileTypes: true,
	})) {
		const entryPath = join(entry.parentPath, entry.name);
		if (
			entry.isSymbolicLink() &&
			!(await realpath(entryPath)).startsWith(canonical + sep)
		)
			throw new Error("App archive contains a link outside the bundle");
		if (!entry.isSymbolicLink() && !entry.isDirectory() && !entry.isFile())
			throw new Error("App archive contains a special file");
	}
	return app;
}

// Agent-device falls back to this raw upload when preflight is absent. Only
// one pending upload is kept per lease, and client paths are never used.
export class Artifacts {
	private upload: { id: string; path: string; dir: string } | undefined;
	private screenshots = new Map<string, string>();
	readonly dir: string;
	constructor(dir: string) {
		this.dir = dir;
	}

	async receive(req: IncomingMessage) {
		const name = req.headers["x-artifact-filename"];
		const kind = req.headers["x-artifact-type"];
		const hash = req.headers["x-artifact-hash"];
		if (
			typeof name !== "string" ||
			basename(name) !== name ||
			!(
				(kind === "app-bundle" && name.endsWith(".app")) ||
				(kind === "file" && name.endsWith(".ipa"))
			) ||
			typeof hash !== "string" ||
			!/^[a-f0-9]{64}$/.test(hash)
		)
			throw new Error("Expected an agent-device .app or .ipa upload");
		if (this.upload) {
			await rm(this.upload.dir, { recursive: true, force: true });
			this.upload = undefined;
		}
		const id = randomUUID();
		const dir = join(this.dir, id);
		await mkdir(dir, { mode: 0o700 });
		const path = join(dir, kind === "file" ? "upload.ipa" : "upload.tar.gz");
		try {
			const digest = createHash("sha256");
			// Keep the request alive long enough to answer with an HTTP error on
			// a limit breach rather than destroying it through pipeline(req,...).
			const bounded = limit(maxUpload, digest);
			const write = pipeline(bounded, createWriteStream(path, { mode: 0o600 }));
			const abort = () => bounded.destroy(new Error("Upload interrupted"));
			req.on("aborted", abort);
			req.pipe(bounded);
			try {
				await write;
			} finally {
				req.unpipe(bounded);
				req.off("aborted", abort);
			}
			if (digest.digest("hex") !== hash)
				throw new Error("Upload checksum mismatch");
			const install =
				kind === "file" ? path : await unpack(path, join(dir, "bundle"));
			if (install !== path) await rm(path);
			this.upload = { id, path: install, dir };
			return id;
		} catch (error) {
			await rm(dir, { recursive: true, force: true });
			throw error;
		}
	}

	async install<T>(id: string, run: (path: string) => Promise<T>) {
		if (this.upload?.id !== id) throw new Error("Upload is absent or expired");
		const artifact = this.upload;
		try {
			return await run(artifact.path);
		} finally {
			await rm(artifact.dir, { recursive: true, force: true });
			this.upload = undefined;
		}
	}

	async screenshot(take: (path: string) => Promise<unknown>) {
		const id = randomUUID();
		const path = join(this.dir, `${id}.png`);
		await take(path);
		this.screenshots.set(id, path);
		if (this.screenshots.size > 4) {
			const oldest = this.screenshots.keys().next().value;
			if (oldest) {
				const stale = this.screenshots.get(oldest);
				this.screenshots.delete(oldest);
				if (stale) await rm(stale, { force: true });
			}
		}
		return {
			artifacts: [
				{ artifactId: id, field: "path", artifactType: "screenshot" },
			],
		};
	}

	async download(res: ServerResponse, id: string) {
		const path = this.screenshots.get(id);
		if (!path) return false;
		const size = (await lstat(path)).size;
		res.writeHead(200, { "Content-Type": "image/png", "Content-Length": size });
		await pipeline(createReadStream(path), res);
		return true;
	}
}

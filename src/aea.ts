// Apple Encrypted Archive (AEA1, symmetric key) read as a stream, so `simyard runtime install` never stores
// the 9 GB download: scripts/runtime.sh pipes this file's output straight into the unpacker.
//
//   AEA_KEY=<base64 key> node src/aea.ts URL SIZE > archive
//
// The format, as Apple's `aea` tool writes it (profile 1: HKDF-SHA256, AES-256-CTR, HMAC-SHA256):
//   header: "AEA1", u32 profile, u32 auth data length, auth data, 32-byte salt
//   root header: its HMAC, 48 encrypted bytes (sizes, segment layout), the first cluster's HMAC
//   clusters: encrypted segment headers, the next cluster's HMAC, one HMAC per segment, then the segments
// Every header and segment is checked against its HMAC before a byte of it is written out.
import { spawnSync } from "node:child_process";
import {
	createDecipheriv,
	createHash,
	createHmac,
	hkdfSync,
} from "node:crypto";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";

type Bytes = AsyncIterable<Uint8Array>;

// Reads exact byte counts from a chunked source; `rest` yields whatever follows.
function reader(source: Bytes) {
	const chunks = source[Symbol.asyncIterator]();
	let held: Buffer = Buffer.alloc(0);
	const view = (chunk: Uint8Array) =>
		Buffer.from(chunk.buffer, chunk.byteOffset, chunk.byteLength);
	return {
		async read(size: number) {
			const parts: Buffer[] = [held];
			let have = held.length;
			while (have < size) {
				const next = await chunks.next();
				if (next.done) throw new Error("The archive ends early");
				parts.push(view(next.value));
				have += next.value.length;
			}
			const all = parts.length === 1 ? held : Buffer.concat(parts);
			held = all.subarray(size);
			return all.subarray(0, size);
		},
		async *rest() {
			if (held.length) yield held;
			for (
				let next = await chunks.next();
				!next.done;
				next = await chunks.next()
			)
				yield view(next.value);
		},
	};
}

function derive(key: Uint8Array, info: string, index?: number, size = 80) {
	const label = Buffer.from(info);
	const suffix = Buffer.alloc(index === undefined ? 0 : 4);
	if (index !== undefined) suffix.writeUInt32LE(index);
	return Buffer.from(
		hkdfSync(
			"sha256",
			key,
			new Uint8Array(),
			Buffer.concat([label, suffix]),
			size,
		),
	);
}

// A derived 80-byte key: 32 for the HMAC, 32 for AES, 16 for the counter. `open` checks, then decrypts.
function sealed(material: Buffer) {
	return (data: Uint8Array, mac: Uint8Array, salt = new Uint8Array()) => {
		const length = Buffer.alloc(8);
		length.writeBigUInt64LE(BigInt(salt.length));
		const expected = createHmac("sha256", material.subarray(0, 32))
			.update(salt)
			.update(data)
			.update(length)
			.digest();
		if (!expected.equals(mac))
			throw new Error("The archive is damaged or the key is wrong");
		return createDecipheriv(
			"aes-256-ctr",
			material.subarray(32, 64),
			material.subarray(64, 80),
		).update(data);
	};
}

const checksumSizes: Record<number, number> = { 0: 0, 1: 8, 2: 32 };

// One LZFSE segment through the reference `lzfse` tool (scripts/setup-tools.sh builds it; Node has no LZFSE).
// Most of a runtime archive is stored as it is, so this runs for a small share of the segments.
function inflate(segment: Uint8Array, size: number) {
	const { status, stdout, error } = spawnSync("lzfse", ["-decode"], {
		input: segment,
		maxBuffer: size,
	});
	if (error || status !== 0 || stdout.length !== size)
		throw new Error(
			error?.message.includes("ENOENT")
				? "The lzfse tool is missing: run simyard setup tools"
				: "The archive is damaged (segment does not decompress)",
		);
	return stdout;
}

// Decrypts `source` with the archive's 32-byte key and yields the plain bytes in order.
export async function* decryptAea(source: Bytes, key: Uint8Array) {
	const { read, rest } = reader(source);
	const header = await read(12);
	if (header.toString("latin1", 0, 4) !== "AEA1")
		throw new Error("Not an Apple Encrypted Archive");
	const profile = header.readUInt32LE(4);
	if ((profile & 0xffffff) !== 1)
		throw new Error(`Unsupported archive profile ${profile & 0xffffff}`);
	const authData = await read(header.readUInt32LE(8));
	const salt = await read(32);
	const mainKey = Buffer.from(
		hkdfSync(
			"sha256",
			key,
			salt,
			Buffer.concat([Buffer.from("AEA_AMK"), header.subarray(4, 8)]),
			key.length,
		),
	);

	const rootMac = await read(32);
	const rootData = await read(48);
	let clusterMac = await read(32);
	const root = sealed(derive(mainKey, "AEA_RHEK"))(
		rootData,
		rootMac,
		Buffer.concat([clusterMac, authData]),
	);
	const fileSize = root.readBigUInt64LE(0);
	const perCluster = root.readUInt32LE(20);
	// "-" stores every segment as it is; "e" compresses the segments that shrink with LZFSE.
	const compression = String.fromCharCode(root.readUInt8(24));
	if (compression !== "-" && compression !== "e")
		throw new Error(`Unsupported archive compression ${compression}`);
	const checksum = root.readUInt8(25);
	const checksumSize = checksumSizes[checksum];
	if (checksumSize === undefined)
		throw new Error(`Unsupported archive checksum ${checksum}`);
	const headerSize = 8 + checksumSize;

	let written = 0n;
	for (let cluster = 0; written < fileSize; cluster++) {
		const clusterKey = derive(mainKey, "AEA_CK", cluster, 32);
		const encryptedHeaders = await read(headerSize * perCluster);
		const nextMac = await read(32);
		const segmentMacs = await read(32 * perCluster);
		const headers = sealed(derive(clusterKey, "AEA_CHEK"))(
			encryptedHeaders,
			clusterMac,
			Buffer.concat([nextMac, segmentMacs]),
		);
		clusterMac = nextMac;
		for (let index = 0; index < perCluster; index++) {
			const at = index * headerSize;
			const plainSize = headers.readUInt32LE(at);
			const storedSize = headers.readUInt32LE(at + 4);
			if (plainSize === 0) continue;
			const stored = sealed(derive(clusterKey, "AEA_SK", index))(
				await read(storedSize),
				segmentMacs.subarray(index * 32, index * 32 + 32),
			);
			const plain =
				storedSize === plainSize ? stored : inflate(stored, plainSize);
			if (
				checksum === 2 &&
				!createHash("sha256")
					.update(plain)
					.digest()
					.equals(headers.subarray(at + 8, at + 40))
			)
				throw new Error("The archive is damaged (segment checksum)");
			written += BigInt(plainSize);
			yield plain;
		}
	}
	// Random padding may follow; reading it also lets the source finish its own checks.
	const padding = createHmac(
		"sha256",
		derive(mainKey, "AEA_PAK").subarray(0, 32),
	);
	let padded = false;
	for await (const chunk of rest()) {
		padding.update(chunk);
		padded = true;
	}
	if (padded && !padding.digest().equals(clusterMac))
		throw new Error("The archive is damaged (padding)");
}

// The bytes at `url`, `size` in all. A dropped connection continues from where it stopped, up to five times
// in a row without progress, `pause` ms longer each time; an answer that brings no bytes counts as one of those.
export async function* download(url: string, size: number, pause = 2000) {
	let received = 0;
	for (let failures = 0; received < size; ) {
		const before = received;
		try {
			const res = await fetch(url, {
				headers: received ? { range: `bytes=${received}-` } : {},
			});
			if (res.status !== (received ? 206 : 200) || !res.body)
				throw new Error(`${url}: HTTP ${res.status}`);
			const range = res.headers.get("content-range");
			if (received && range !== `bytes ${received}-${size - 1}/${size}`)
				throw new Error(`${url}: resumed at the wrong place (${range})`);
			for await (const chunk of res.body) {
				received += chunk.length;
				yield chunk;
			}
			if (received === before) throw new Error(`${url}: no data`);
			failures = 0;
		} catch (error) {
			if (received > before) failures = 0;
			if (++failures > 5) throw error;
			await new Promise((resolve) => setTimeout(resolve, failures * pause));
		}
	}
	if (received !== size)
		throw new Error(`Downloaded ${received} bytes, expected ${size}`);
}

if (import.meta.main) {
	const [url, size] = process.argv.slice(2);
	const key = Buffer.from(process.env.AEA_KEY ?? "", "base64");
	if (!url || !Number(size) || key.length !== 32) {
		console.error("usage: AEA_KEY=<base64 key> node src/aea.ts URL SIZE");
		process.exit(2);
	}
	await pipeline(
		Readable.from(decryptAea(download(url, Number(size)), key)),
		process.stdout,
	);
}

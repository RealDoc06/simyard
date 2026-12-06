import {
	createCipheriv,
	createHash,
	createHmac,
	hkdfSync,
	randomBytes,
} from "node:crypto";
import { createServer, type RequestListener } from "node:http";
import type { AddressInfo } from "node:net";
import { expect, test } from "vitest";
import { decryptAea, download } from "./aea.ts";

// A minimal writer of the same format (profile 1, stored segments, SHA-256 checksums), built from the format
// description in aea.ts. Real proof is Apple's own archive: see docs/BENCHMARKS.md.
function encryptAea(
	plain: Buffer,
	key: Buffer,
	segmentSize: number,
	perCluster: number,
) {
	const hkdf = (
		ikm: Uint8Array,
		salt: Uint8Array,
		info: Buffer,
		size: number,
	) => Buffer.from(hkdfSync("sha256", ikm, salt, info, size));
	const u32 = (n: number) => {
		const b = Buffer.alloc(4);
		b.writeUInt32LE(n);
		return b;
	};
	const none = new Uint8Array();
	const seal = (material: Buffer, data: Buffer) =>
		createCipheriv(
			"aes-256-ctr",
			material.subarray(32, 64),
			material.subarray(64, 80),
		).update(data);
	const mac = (material: Buffer, data: Buffer, salt: Uint8Array = none) => {
		const length = Buffer.alloc(8);
		length.writeBigUInt64LE(BigInt(salt.length));
		return createHmac("sha256", material.subarray(0, 32))
			.update(salt)
			.update(data)
			.update(length)
			.digest();
	};
	const profile = u32(1);
	const authData = Buffer.from("auth");
	const salt = randomBytes(32);
	const mainKey = hkdf(
		key,
		salt,
		Buffer.concat([Buffer.from("AEA_AMK"), profile]),
		32,
	);

	const segments: Buffer[] = [];
	for (let at = 0; at < plain.length; at += segmentSize)
		segments.push(plain.subarray(at, at + segmentSize));
	const clusters: Buffer[][] = [];
	for (let at = 0; at < segments.length; at += perCluster)
		clusters.push(segments.slice(at, at + perCluster));

	// Each cluster's HMAC covers the next cluster's, so build from the last one back.
	const padding = randomBytes(7);
	let nextMac = createHmac(
		"sha256",
		hkdf(mainKey, none, Buffer.from("AEA_PAK"), 80).subarray(0, 32),
	)
		.update(padding)
		.digest();
	const body: Buffer[] = [padding];
	for (let c = clusters.length - 1; c >= 0; c--) {
		const clusterKey = hkdf(
			mainKey,
			none,
			Buffer.concat([Buffer.from("AEA_CK"), u32(c)]),
			32,
		);
		const headers = Buffer.alloc(40 * perCluster);
		const macs = Buffer.alloc(32 * perCluster);
		const sealedSegments = (clusters[c] ?? []).map((segment, i) => {
			const segmentKey = hkdf(
				clusterKey,
				none,
				Buffer.concat([Buffer.from("AEA_SK"), u32(i)]),
				80,
			);
			headers.writeUInt32LE(segment.length, i * 40);
			headers.writeUInt32LE(segment.length, i * 40 + 4);
			createHash("sha256")
				.update(segment)
				.digest()
				.copy(headers, i * 40 + 8);
			const sealedSegment = seal(segmentKey, segment);
			mac(segmentKey, sealedSegment).copy(macs, i * 32);
			return sealedSegment;
		});
		const headerKey = hkdf(clusterKey, none, Buffer.from("AEA_CHEK"), 80);
		const sealedHeaders = seal(headerKey, headers);
		const clusterMac = mac(
			headerKey,
			sealedHeaders,
			Buffer.concat([nextMac, macs]),
		);
		body.unshift(sealedHeaders, nextMac, macs, ...sealedSegments);
		nextMac = clusterMac;
	}
	const root = Buffer.alloc(48);
	root.writeBigUInt64LE(BigInt(plain.length), 0);
	root.writeUInt32LE(segmentSize, 16);
	root.writeUInt32LE(perCluster, 20);
	root.write("-", 24);
	root.writeUInt8(2, 25);
	const rootKey = hkdf(mainKey, none, Buffer.from("AEA_RHEK"), 80);
	const sealedRoot = seal(rootKey, root);
	return Buffer.concat([
		Buffer.from("AEA1"),
		profile,
		u32(authData.length),
		authData,
		salt,
		mac(rootKey, sealedRoot, Buffer.concat([nextMac, authData])),
		sealedRoot,
		nextMac,
		...body,
	]);
}

// The archive in chunks whose edges fall inside headers and segments.
async function* chunked(data: Buffer, size: number) {
	for (let at = 0; at < data.length; at += size)
		yield data.subarray(at, at + size);
}

async function decrypt(archive: Buffer, key: Buffer) {
	const parts: Buffer[] = [];
	for await (const part of decryptAea(chunked(archive, 37), key))
		parts.push(part);
	return Buffer.concat(parts);
}

test("a stream of clusters and segments decrypts to the original bytes", async () => {
	const key = randomBytes(32);
	const plain = randomBytes(1000);
	const archive = encryptAea(plain, key, 64, 4);
	expect((await decrypt(archive, key)).equals(plain)).toBe(true);
});

test("a changed byte or a wrong key is refused", async () => {
	const key = randomBytes(32);
	const archive = encryptAea(randomBytes(300), key, 64, 4);
	const damaged = Buffer.from(archive);
	damaged.writeUInt8(
		damaged.readUInt8(damaged.length - 20) ^ 1,
		damaged.length - 20,
	);
	await expect(decrypt(damaged, key)).rejects.toThrow("damaged");
	await expect(decrypt(archive, randomBytes(32))).rejects.toThrow("damaged");
	await expect(decrypt(archive.subarray(0, 200), key)).rejects.toThrow(
		"ends early",
	);
});

// Serves `handler` on a local port for one test; returns the URL and the number of requests seen.
async function serve(handler: RequestListener) {
	let requests = 0;
	const server = createServer((req, res) => {
		requests++;
		handler(req, res);
	});
	await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
	const { port } = server.address() as AddressInfo;
	return {
		url: `http://127.0.0.1:${port}/runtime`,
		requests: () => requests,
		[Symbol.asyncDispose]: () =>
			new Promise<void>((resolve) => server.close(() => resolve())),
	};
}

const drain = async (chunks: AsyncIterable<Uint8Array>) => {
	let bytes = 0;
	for await (const chunk of chunks) bytes += chunk.length;
	return bytes;
};

test("answers without data use up the retries", async () => {
	await using server = await serve((_, res) => res.end());
	await expect(drain(download(server.url, 10, 0))).rejects.toThrow("no data");
	expect(server.requests()).toBe(6);
});

test("a dropped download resumes at the byte it stopped at, and only there", async () => {
	const body = Buffer.from("0123456789");
	await using good = await serve((req, res) => {
		const from = Number(req.headers.range?.match(/^bytes=(\d+)-$/)?.[1] ?? 0);
		if (!from) {
			res.writeHead(200, { "content-length": 10 });
			res.write(body.subarray(0, 4), () => res.destroy());
			return;
		}
		res.writeHead(206, { "content-range": `bytes ${from}-9/10` });
		res.end(body.subarray(from));
	});
	expect(await drain(download(good.url, 10, 0))).toBe(10);
	await using wrong = await serve((req, res) => {
		if (!req.headers.range) {
			res.writeHead(200, { "content-length": 10 });
			res.write(body.subarray(0, 4), () => res.destroy());
			return;
		}
		res.writeHead(206, { "content-range": "bytes 0-9/10" });
		res.end(body);
	});
	await expect(drain(download(wrong.url, 10, 0))).rejects.toThrow(
		"resumed at the wrong place",
	);
});

// serve-sim sends AVCC records. FFmpeg's FLV muxer already emits complete
// AVC access units, so pipe reads never need to infer frame boundaries.
export const videoTag = { config: 1, key: 2, delta: 3, seed: 4, end: 7 };

export function packet(tag: number, payload: Buffer) {
	const size = Buffer.alloc(5);
	size.writeUInt32BE(payload.length + 1);
	size[4] = tag;
	return Buffer.concat([size, payload]);
}

export class FlvAvc {
	private pending: Buffer = Buffer.alloc(0);
	private header = false;

	push(chunk: Buffer) {
		this.pending = Buffer.concat([this.pending, chunk]);
		const records: { tag: number; bytes: Buffer }[] = [];
		if (!this.header && this.pending.length >= 9) {
			const offset = this.pending.readUInt32BE(5);
			if (this.pending.toString("ascii", 0, 3) !== "FLV" || offset !== 9)
				throw new Error("Invalid FFmpeg FLV header");
			if (this.pending.length < 13) return records;
			this.header = true;
			this.pending = this.pending.subarray(13);
		}
		while (this.header && this.pending.length >= 11) {
			const length = this.pending.readUIntBE(1, 3);
			const end = 11 + length;
			if (this.pending.length < end + 4) break;
			const data = this.pending.subarray(11, end);
			if (
				this.pending[0] === 9 &&
				data.length >= 5 &&
				(data.readUInt8(0) & 15) === 7
			) {
				const tag =
					data[1] === 0
						? videoTag.config
						: data[1] === 1
							? data.readUInt8(0) >>> 4 === 1
								? videoTag.key
								: videoTag.delta
							: undefined;
				if (tag !== undefined)
					records.push({ tag, bytes: packet(tag, data.subarray(5)) });
			}
			this.pending = this.pending.subarray(end + 4);
		}
		return records;
	}
}

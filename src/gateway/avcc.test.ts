import { expect, test } from "vitest";
import { FlvAvc, packet, videoTag } from "./avcc.ts";

function flvTag(type: number, body: number[]) {
	const tag = Buffer.alloc(15 + body.length);
	tag[0] = type;
	tag.writeUIntBE(body.length, 1, 3);
	tag.set(body, 11);
	tag.writeUInt32BE(body.length + 11, 11 + body.length);
	return tag;
}

test("frames length-prefixed AVC configuration and pictures across arbitrary FLV pipe chunks", () => {
	const flv = Buffer.concat([
		Buffer.from("464c5601010000000900000000", "hex"),
		flvTag(18, [1, 2]),
		flvTag(9, [0x17, 0, 0, 0, 0, 1, 66, 0, 50]),
		flvTag(9, [0x17, 1, 0, 0, 0, 0, 0, 0, 1, 0x65]),
		flvTag(9, [0x27, 1, 0, 0, 0, 0, 0, 0, 1, 0x41]),
		flvTag(9, [0x17, 2, 0, 0, 0]),
	]);
	const decoder = new FlvAvc();
	const records = [];
	for (let offset = 0; offset < flv.length; offset += 7)
		records.push(...decoder.push(flv.subarray(offset, offset + 7)));
	expect(records.map(({ tag, bytes }) => [tag, bytes.toString("hex")])).toEqual(
		[
			[videoTag.config, "000000050101420032"],
			[videoTag.key, "00000006020000000165"],
			[videoTag.delta, "00000006030000000141"],
		],
	);
	expect(packet(videoTag.end, Buffer.from("{}")).toString("hex")).toBe(
		"00000003077b7d",
	);
});

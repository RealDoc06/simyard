import { expect, test } from "vitest";
import { isRingDeadlineActive, isSafePhoneCgroup } from "./freeze.ts";

test("isSafePhoneCgroup only permits per-phone scopes inside x86sim.slice", () => {
	expect(
		isSafePhoneCgroup(
			"/user.slice/user-1000.slice/user@1000.service/x86sim.slice/x86sim-12345.scope",
		),
	).toBe(true);
	expect(
		isSafePhoneCgroup(
			"/user.slice/user-1000.slice/user@1000.service/x86sim.slice",
		),
	).toBe(false);
	expect(
		isSafePhoneCgroup(
			"/user.slice/user-1000.slice/user@1000.service/app.slice/t3code.scope",
		),
	).toBe(false);
	expect(
		isSafePhoneCgroup(
			"/user.slice/user-1000.slice/user@1000.service/x86sim.slice/../app.scope",
		),
	).toBe(false);
});

test("isRingDeadlineActive reads v3 simfb want_ns correctly", () => {
	const buf = new Uint8Array(64);
	const view = new DataView(buf.buffer);
	view.setUint32(0, 0x52424653, true); // "SFBR"
	view.setUint32(4, 3, true); // version 3
	view.setBigUint64(48, 2_000_000_000n, true);

	expect(isRingDeadlineActive(buf, 1_000_000_000n)).toBe(true);
	expect(isRingDeadlineActive(buf, 2_000_000_000n)).toBe(false);
	expect(isRingDeadlineActive(buf, 3_000_000_000n)).toBe(false);

	// Version 2 rings have no want_ns field.
	view.setUint32(4, 2, true);
	expect(isRingDeadlineActive(buf, 1_000_000_000n)).toBe(false);

	// Invalid magic returns false.
	view.setUint32(0, 0x12345678, true);
	view.setUint32(4, 3, true);
	expect(isRingDeadlineActive(buf, 1_000_000_000n)).toBe(false);
});

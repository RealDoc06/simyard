import { execFile } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import { expect, test } from "vitest";

// record.ts as x86sim.record starts it, for a phone that is not in a pool (no lease argument). There is no x86Sim in
// the test home, so the start fails at its next step, waking the phone (`x86sim ctl idle hold`): past the argument
// parsing, which is what this checks.
test("starts a recording without a pool lease", async () => {
	const home = await mkdtemp(join(tmpdir(), "simyard-record-"));
	try {
		const worker = new URL("./record.ts", import.meta.url).pathname;
		const run = promisify(execFile)(
			process.execPath,
			[
				worker,
				join(home, "recordings"),
				"no-such-phone",
				join(home, "a.mp4"),
				"",
			],
			{
				env: {
					...process.env,
					SIMYARD_HOME: home,
					X86SIM_APP: join(home, "app"),
				},
			},
		);
		const error = await run.then(
			() => undefined,
			(e: { stderr: string }) => e,
		);
		expect(error?.stderr).not.toMatch(/JSON/);
		expect(error?.stderr).toMatch(/'idle', 'hold', 'no-such-phone'/);
	} finally {
		await rm(home, { recursive: true, force: true });
	}
});

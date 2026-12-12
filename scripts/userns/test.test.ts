import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { expect, it } from "vitest";

// scripts/userns/test.sh needs unprivileged user namespaces. CI enables them before the tests, so there it runs
// (and fails loudly) even if a runner image stops allowing them.
const userns = spawnSync("unshare", ["-r", "-m", "true"]).status === 0;

it.skipIf(!userns && !process.env.CI)(
	"the Darling wrapper's holders see later mounts, spare running phones and do not pile up",
	() => {
		const script = fileURLToPath(new URL("./test.sh", import.meta.url));
		const run = spawnSync("bash", [script], { encoding: "utf8" });
		const lines = run.stdout.trim().split("\n");
		const checks = lines.filter((line) => !line.startsWith("TIME"));
		expect(checks.filter((line) => !line.startsWith("PASS"))).toEqual([]);
		expect(checks).toHaveLength(33);
		expect(run.status).toBe(0);
	},
	120_000,
);

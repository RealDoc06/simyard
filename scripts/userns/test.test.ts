import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { expect, it } from "vitest";

// scripts/userns/test.sh needs unprivileged user namespaces (CI enables them before the tests).
const userns = spawnSync("unshare", ["-r", "-m", "true"]).status === 0;

it.skipIf(!userns)(
	"the Darling wrapper's holders see later mounts, spare running phones and do not pile up",
	() => {
		const script = fileURLToPath(new URL("./test.sh", import.meta.url));
		const run = spawnSync("bash", [script], { encoding: "utf8" });
		const lines = run.stdout.trim().split("\n");
		expect(lines.filter((line) => !line.startsWith("PASS"))).toEqual([]);
		expect(lines).toHaveLength(17);
		expect(run.status).toBe(0);
	},
	60_000,
);

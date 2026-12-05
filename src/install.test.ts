import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "vitest";
import { hostPath, sameBuild, unanswered } from "./install.ts";

test("an install x86Sim stopped waiting for is not a failed one", () => {
	expect(
		unanswered("install tmp/A.app: failed: CoreSimulatorBridge did not answer"),
	).toBe(true);
	expect(unanswered("no answer in 330 s (is the device booted? see x)")).toBe(
		true,
	);
	expect(
		unanswered("install tmp/A.app: failed: MIInstallerErrorDomain 13"),
	).toBe(false);
});

test("an installed copy is this build only with the same bytes in every file", async () => {
	const dir = await mkdtemp(join(tmpdir(), "simyard-install-"));
	try {
		for (const app of ["built", "installed"]) {
			await mkdir(join(dir, app, "Frameworks"), { recursive: true });
			await writeFile(join(dir, app, "Counter"), "code");
			await writeFile(join(dir, app, "Frameworks", "Lib"), "lib");
		}
		// installd's own additions do not count
		await writeFile(join(dir, "installed", "iTunesMetadata.plist"), "x");
		expect(await sameBuild(join(dir, "built"), join(dir, "installed"))).toBe(
			true,
		);
		// same size, other bytes
		await writeFile(join(dir, "built", "Frameworks", "Lib"), "liB");
		expect(await sameBuild(join(dir, "built"), join(dir, "installed"))).toBe(
			false,
		);
	} finally {
		await rm(dir, { recursive: true, force: true });
	}
});

test("the phone's listing names an app by a file URL under the host's root", () => {
	expect(
		hostPath({
			Bundle:
				"file:///Volumes/SystemRoot/home/d/data/Containers/Bundle/Application/7D6B/My%20App.app/",
		}),
	).toBe("/home/d/data/Containers/Bundle/Application/7D6B/My App.app/");
	expect(hostPath({})).toBeUndefined();
});

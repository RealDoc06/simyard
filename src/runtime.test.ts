import { mkdir, mkdtemp, rm, symlink } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "vitest";
import { refuseLinkedFolders } from "./runtime.ts";

test("a removal refuses a home whose pool folder is a link to another home", async () => {
	const dir = await mkdtemp(join(tmpdir(), "simyard-linked-"));
	try {
		const home = join(dir, "home");
		await mkdir(join(home, "x86sim/data/var/pool"), { recursive: true });
		await expect(refuseLinkedFolders(home)).resolves.toBeUndefined();
		await rm(join(home, "x86sim/data/var/pool"), { recursive: true });
		await mkdir(join(dir, "other/pool"), { recursive: true });
		await symlink(join(dir, "other/pool"), join(home, "x86sim/data/var/pool"));
		await expect(refuseLinkedFolders(home)).rejects.toThrow("symbolic link");
	} finally {
		await rm(dir, { recursive: true, force: true });
	}
});

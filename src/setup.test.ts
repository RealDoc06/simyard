import { mkdir, mkdtemp, readdir, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "vitest";
import type { Row } from "./ls.ts";
import { resolveRuntime } from "./runtime.ts";
import {
	checksumFor,
	formatChecks,
	loginLine,
	pruneAppPayload,
} from "./setup.ts";
import {
	pathWithout,
	toolchainEnv,
	toolchainPlace,
} from "./setup-toolchain.ts";

const row = (
	name: string,
	version: string,
	build: string,
	beta = false,
): Row => ({
	name,
	version,
	build,
	beta,
	state: "available",
	devices: 0,
	iphones: 0,
	ipads: 0,
	processes: null,
	ramMB: null,
});
// merge's order: newest version first, a version's release before its betas.
const rows = [
	row("iOS 27.3 beta 2", "27.3", "24C5049d", true),
	row("iOS 27.2", "27.2", "24B8117"),
	row("iOS 27.2 beta 3", "27.2", "24B5070a", true),
	row("iOS 26.5", "26.5", "23F77"),
];

test("runtime queries: latest is the newest incl. betas, a version prefers its release", () => {
	expect(resolveRuntime(rows).build).toBe("24C5049d");
	expect(resolveRuntime(rows, "latest").build).toBe("24C5049d");
	expect(resolveRuntime(rows, "27.2").build).toBe("24B8117");
	expect(resolveRuntime(rows, "27.3").build).toBe("24C5049d");
	expect(resolveRuntime(rows, "24B5070a").build).toBe("24B5070a");
	expect(() => resolveRuntime(rows, "18.0")).toThrow("No iOS runtime 18.0");
	expect(() => resolveRuntime([], "latest")).toThrow();
});

test("the AppImage checksum is read from SHA256SUMS by exact file name", () => {
	const a = "d".repeat(64);
	const sums = `${a}  x86sim-0.10.2-x86_64.AppImage\n${"2".repeat(64)}  x86sim-0.10.2-x86_64.AppImage.zsync\n`;
	expect(checksumFor(sums, "x86sim-0.10.2-x86_64.AppImage")).toBe(a);
	expect(checksumFor(`${a} *x86sim.AppImage`, "x86sim.AppImage")).toBe(a);
	expect(checksumFor(sums, "other.AppImage")).toBeUndefined();
	expect(
		checksumFor("nothex  x86sim.AppImage", "x86sim.AppImage"),
	).toBeUndefined();
});

test("login output drops xtool's sign-in lines and keeps the rest", () => {
	expect(
		loginLine("Signing: xtool gets the same password once, ..."),
	).toBeUndefined();
	expect(
		loginLine("signing (xtool) not signed in: xtool is not installed"),
	).toBeUndefined();
	expect(loginLine("  signing:      off")).toBeUndefined();
	expect(loginLine("Session kept in the Secret Service keyring")).toBe(
		"Session kept in the Secret Service keyring",
	);
});

test("status lines put the fix under the detail only when something is missing", () => {
	expect(
		formatChecks([
			{ step: "x86sim", state: "ok", detail: "x86sim.AppImage", fix: "" },
			{
				step: "apple id",
				state: "warn",
				detail: "expired",
				fix: "simyard setup xcode",
			},
		]),
	).toBe(
		"ok       x86sim    x86sim.AppImage\nwarn     apple id  expired\n                   fix: simyard setup xcode",
	);
});

test("a fresh toolchain goes under SIMYARD_HOME; an earlier one in the home stays found", () => {
	const has =
		(...paths: string[]) =>
		(p: string) =>
			paths.includes(p);
	expect(toolchainPlace("/s", "/home/u", has())).toEqual({
		kind: "simyard",
		dir: "/s/toolchain",
	});
	expect(
		toolchainPlace("/s", "/home/u", has("/home/u/.local/bin/xtool")),
	).toEqual({
		kind: "home",
		dir: "/home/u",
	});
	expect(
		toolchainPlace(
			"/s",
			"/home/u",
			has("/home/u/.local/bin/xtool", "/s/toolchain/.local/bin/xtool"),
		),
	).toEqual({ kind: "simyard", dir: "/s/toolchain" });
});

test("the toolchain environment moves HOME and data, hides rustup, leaves an earlier install alone", () => {
	const exists = (p: string) => p === "/u/.cargo/bin/rustup";
	expect(
		toolchainEnv(
			{ kind: "simyard", dir: "/s/toolchain" },
			"/u/.cargo/bin:/usr/bin",
			exists,
		),
	).toEqual({
		HOME: "/s/toolchain",
		XDG_DATA_HOME: "/s/toolchain/.local/share",
		PATH: "/s/toolchain/.local/bin:/usr/bin",
	});
	expect(toolchainEnv({ kind: "home", dir: "/u" }, "/usr/bin", exists)).toEqual(
		{},
	);
	expect(
		pathWithout(
			"/u/.local/bin::/usr/bin",
			"xtool",
			(p) => p === "/u/.local/bin/xtool",
		),
	).toBe("/usr/bin");
});

test("the payload loses the web inspector and the non-iOS shims, nothing else", async () => {
	const app = await mkdtemp(join(tmpdir(), "simyard-app-"));
	try {
		const files = [
			"webinspector/index.html",
			"host/simax/arm64/libsimax.dylib",
			"host/simax/arm64-tvos/libsimax.dylib",
			"host/simax/arm64-xros/libsimax.dylib",
			"host/openurl/arm64-watchos/openurl",
			"darling/libexec/darling/usr/libexec/darling/libarm64jit.so",
			"bin/ipsw",
		];
		for (const file of files) {
			await mkdir(join(app, file, ".."), { recursive: true });
			await writeFile(join(app, file), "");
		}
		expect((await pruneAppPayload(app)).sort()).toEqual([
			"host/openurl/arm64-watchos",
			"host/simax/arm64-tvos",
			"host/simax/arm64-xros",
			"webinspector",
		]);
		expect((await readdir(app)).sort()).toEqual(["bin", "darling", "host"]);
		expect(await readdir(join(app, "host/simax"))).toEqual(["arm64"]);
		expect(await readdir(join(app, "host/openurl"))).toEqual([]);
		expect(await pruneAppPayload(app)).toEqual([]);
	} finally {
		await rm(app, { recursive: true });
	}
});

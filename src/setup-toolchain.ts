// Where the app toolchain (xtool, rcodesign, ipsw, pymobiledevice3, CocoaPods, Swift Build, the iOS SDK cache)
// lives, and the environment x86Sim's `dev` and `account download-xcode` commands need to find it there.
//
// x86Sim's installer (omarchy-apple-dev install-toolchain.sh --user-only) and x86Sim's dev.rs write under $HOME
// (~/.local/bin, ~/.local/lib, ~/.cache/xtool, ~/.config/xtool, ~/pymobile3-venv, ...) and $XDG_DATA_HOME
// (Swift Build, CocoaPods, device models, xcresulttool). It has no prefix flag, so simyard points HOME and
// XDG_DATA_HOME at <SIMYARD_HOME>/toolchain for those commands. A toolchain an older setup put in the real home
// stays where it is and keeps working.
import { existsSync } from "node:fs";
import { homedir } from "node:os";
import { delimiter, join } from "node:path";
import { appImageCommand, home } from "./x86sim.ts";

// "simyard": <SIMYARD_HOME>/toolchain (fresh installs). "home": the user's own home (an earlier install).
export type ToolchainPlace = { kind: "simyard" | "home"; dir: string };

// Picks the toolchain's home: simyard's folder when xtool is there or nowhere, the user's home when only an
// earlier install there has it.
export function toolchainPlace(
	simyardHome: string,
	userHome: string,
	exists: (path: string) => boolean = existsSync,
): ToolchainPlace {
	const own = join(simyardHome, "toolchain");
	const xtool = (dir: string) => exists(join(dir, ".local/bin/xtool"));
	if (!xtool(own) && xtool(userHome)) return { kind: "home", dir: userHome };
	return { kind: "simyard", dir: own };
}

// Additions to simyard's x86Sim environment for `dev` and `account download-xcode` commands. Empty for a
// toolchain in the user's home. `path` is the PATH they extend; dirs holding `rustup` are left out so the
// installer does not add iOS targets to the user's own Rust (Rust apps are not part of simyard's setup).
export function toolchainEnv(
	place: ToolchainPlace,
	path: string,
	exists: (path: string) => boolean = existsSync,
): Record<string, string> {
	if (place.kind === "home") return {};
	return {
		HOME: place.dir,
		XDG_DATA_HOME: join(place.dir, ".local/share"),
		PATH: [
			join(place.dir, ".local/bin"),
			...pathWithout(path, "rustup", exists).split(delimiter),
		].join(delimiter),
	};
}

// `path` without the directories that hold `tool`. Used to hide xtool from `x86sim account login` and rustup
// from the installer.
export function pathWithout(
	path: string,
	tool: string,
	exists: (path: string) => boolean = existsSync,
) {
	return path
		.split(delimiter)
		.filter((dir) => dir && !exists(join(dir, tool)))
		.join(delimiter);
}

// This machine's toolchain place and its environment additions, for build.ts and setup.ts.
export function currentToolchain() {
	const place = toolchainPlace(home, homedir());
	return {
		place,
		env: toolchainEnv(place, appImageCommand.env.PATH),
	};
}

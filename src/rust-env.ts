// `simyard rust-env`: the environment plain `cargo` needs to build for aarch64-apple-ios-sim with simyard's
// toolchain, as shell exports. For projects that `simyard build` does not build whole, such as a Tauri app whose
// plugins have Swift packages of their own. CLI only, no MCP tool. In a script, on two lines, because
// `eval "$(simyard rust-env)"` succeeds even when the command fails:
//
//   exports=$(simyard rust-env)
//   eval "$exports"
//   cargo build --target aarch64-apple-ios-sim
//
// x86Sim sets the same variables for its own Rust builds (ios_env in its dev/build/rust.rs) and has no command that
// prints them. After an x86Sim update, compare the two.
import { existsSync } from "node:fs";
import { delimiter, join } from "node:path";
import { appImageCommand } from "./x86sim.ts";

// The variables, for x86Sim's dev folder `devHome` and SwiftPM's config folder `configHome`. `path` is the PATH they
// extend and `minOs` the oldest iOS the app runs on. A caller that links by itself uses $CC_aarch64_apple_ios_sim.
export function rustEnv(
	devHome: string,
	configHome: string,
	path: string,
	minOs: string,
) {
	const bundle = join(configHome, "swiftpm/swift-sdks/darwin.artifactbundle");
	const sdk = join(
		bundle,
		"Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk",
	);
	const wrappers = join(devHome, "shims/rust");
	// clang and llvm-ar. Absent when the system had its own Swift before the setup: then they are on PATH already.
	const swift = join(devHome, "swift/usr/bin");
	const cc = join(wrappers, "aarch64-apple-ios-sim-cc");
	const flags = `-isysroot ${sdk}`;
	return {
		// The wrappers (cc, xcrun) read these two. Without X86SIM_DEV_HOME xcrun writes to ~/.local/share/x86sim-dev.
		X86SIM_DEV_HOME: devHome,
		DARWIN_SDK_BUNDLE: bundle,
		IPHONEOS_DEPLOYMENT_TARGET: minOs,
		SDKROOT: sdk,
		CARGO_TARGET_AARCH64_APPLE_IOS_SIM_LINKER: cc,
		CC_aarch64_apple_ios_sim: cc,
		CXX_aarch64_apple_ios_sim: cc,
		AR_aarch64_apple_ios_sim: "llvm-ar",
		CFLAGS_aarch64_apple_ios_sim: flags,
		CXXFLAGS_aarch64_apple_ios_sim: flags,
		BINDGEN_EXTRA_CLANG_ARGS_aarch64_apple_ios_sim: `--target=arm64-apple-ios${minOs}-simulator ${flags}`,
		PATH: [
			wrappers,
			swift,
			...path.split(delimiter).filter((d) => d !== wrappers && d !== swift),
		].join(delimiter),
	};
}

// `vars` as `export NAME='value'` lines for a POSIX shell.
export function shellExports(vars: Record<string, string>) {
	return Object.entries(vars)
		.map(
			([name, value]) => `export ${name}='${value.replaceAll("'", "'\\''")}'`,
		)
		.join("\n");
}

// What `simyard rust-env` prints. Keeps an IPHONEOS_DEPLOYMENT_TARGET that is set (default 17.0, as x86Sim's). Throws
// with the setup step to run when the iOS SDK or x86Sim's wrappers are missing.
export function rustExports() {
	const { X86SIM_DEV_HOME, XDG_CONFIG_HOME } = appImageCommand.env;
	const vars = rustEnv(
		X86SIM_DEV_HOME,
		XDG_CONFIG_HOME,
		process.env.PATH ?? "/usr/bin:/bin",
		process.env.IPHONEOS_DEPLOYMENT_TARGET || "17.0",
	);
	if (!existsSync(vars.SDKROOT))
		throw new Error(`No iOS SDK at ${vars.SDKROOT}: run simyard setup xcode`);
	if (!existsSync(vars.CC_aarch64_apple_ios_sim))
		throw new Error(
			`No compiler wrapper at ${vars.CC_aarch64_apple_ios_sim}: run simyard setup toolchain`,
		);
	return shellExports(vars);
}

import { execFileSync } from "node:child_process";
import { expect, test } from "vitest";
import { rustEnv, shellExports } from "./rust-env.ts";

const sdk =
	"/s/config/swiftpm/swift-sdks/darwin.artifactbundle/Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk";

test("cargo, cc-rs and bindgen get the simulator's linker, compiler and SDK", () => {
	const cc = "/s/dev/shims/rust/aarch64-apple-ios-sim-cc";
	expect(rustEnv("/s/dev", "/s/config", "/usr/bin:/bin", "15.0")).toEqual({
		X86SIM_DEV_HOME: "/s/dev",
		DARWIN_SDK_BUNDLE: "/s/config/swiftpm/swift-sdks/darwin.artifactbundle",
		IPHONEOS_DEPLOYMENT_TARGET: "15.0",
		SDKROOT: sdk,
		CARGO_TARGET_AARCH64_APPLE_IOS_SIM_LINKER: cc,
		CC_aarch64_apple_ios_sim: cc,
		CXX_aarch64_apple_ios_sim: cc,
		AR_aarch64_apple_ios_sim: "llvm-ar",
		CFLAGS_aarch64_apple_ios_sim: `-isysroot ${sdk}`,
		CXXFLAGS_aarch64_apple_ios_sim: `-isysroot ${sdk}`,
		BINDGEN_EXTRA_CLANG_ARGS_aarch64_apple_ios_sim: `--target=arm64-apple-ios15.0-simulator -isysroot ${sdk}`,
		PATH: "/s/dev/shims/rust:/s/dev/swift/usr/bin:/usr/bin:/bin",
	});
});

test("evaluating the exports twice does not grow PATH", () => {
	const once = rustEnv("/s/dev", "/s/config", "/usr/bin", "17.0").PATH;
	expect(rustEnv("/s/dev", "/s/config", once, "17.0").PATH).toBe(once);
});

test("a shell reads back values with spaces, quotes and dollar signs", () => {
	const value = "/a b/it's/$HOME/`id`";
	const out = execFileSync(
		"/bin/sh",
		["-c", `${shellExports({ X: value, Y: "2" })}\nprintf %s "$X|$Y"`],
		{ encoding: "utf8" },
	);
	expect(out).toBe(`${value}|2`);
});

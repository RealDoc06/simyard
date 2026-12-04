import { expect, test } from "vitest";
import { newRuntimes, parseCatalogue } from "./catalogue.ts";

// A hand-written miniature of Apple's index: same shape, made-up identifiers.
function entry(name: string, version: string, build: string, extra = "") {
	return `<dict>
		<key>category</key><string>simulator</string>
		<key>platform</key><string>com.apple.platform.iphoneos</string>
		<key>downloadMethod</key><string>mobileAsset</string>
		<key>name</key><string>${name}</string>
		<key>fileSize</key><integer>8000000000</integer>
		<key>simulatorVersion</key><dict>
			<key>version</key><string>${version}</string>
			<key>buildUpdate</key><string>${build}</string>
		</dict>
		${extra}
	</dict>`;
}

const arm64 = "<key>architectures</key><array><string>arm64</string></array>";

const catalogue = `<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>downloadables</key><array>
	${entry("iOS 26.4 Simulator Runtime", "26.4", "23E100")}
	${entry("iOS 27.9 Simulator Runtime", "27.9", "24J1", arm64)}
	${entry("iOS 27.10 beta Simulator Runtime", "27.10", "24K5001a", arm64)}
	${entry("iOS 27.10 beta 2 Simulator Runtime", "27.10", "24K5002b", arm64)}
	<dict>
		<key>category</key><string>simulator</string>
		<key>platform</key><string>com.apple.platform.watchos</string>
		<key>downloadMethod</key><string>mobileAsset</string>
		<key>name</key><string>watchOS 27.2 Simulator Runtime</string>
		<key>fileSize</key><integer>1</integer>
		<key>simulatorVersion</key><dict>
			<key>version</key><string>27.2</string><key>buildUpdate</key><string>24S1</string>
		</dict>
	</dict>
</array></dict></plist>`;

test("keeps iOS runtimes only, newest first, latest beta ahead of earlier ones", () => {
	const runtimes = parseCatalogue(catalogue);
	expect(runtimes.map((r) => r.name)).toEqual([
		"iOS 27.10 beta 2",
		"iOS 27.10 beta",
		"iOS 27.9",
		"iOS 26.4",
	]);
	expect(runtimes[0]).toEqual({
		version: "27.10",
		build: "24K5002b",
		name: "iOS 27.10 beta 2",
		beta: true,
		archs: ["arm64"],
		sizeBytes: 8000000000,
	});
	expect(runtimes[3]?.archs).toEqual([]);
});

test("rejects a file that is not a catalogue", () => {
	expect(() =>
		parseCatalogue(`<plist version="1.0"><dict></dict></plist>`),
	).toThrow();
});

test("newRuntimes reports builds not seen before", () => {
	const all = parseCatalogue(catalogue);
	expect(newRuntimes(all.slice(1), all).map((r) => r.build)).toEqual([
		"24K5002b",
	]);
});

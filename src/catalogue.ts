// Apple's public simulator catalogue, the one Xcode reads. No Apple ID needed.
// Used by the runtime-watch workflow (publishes runtimes.json) and by `simyard ls`.
import { type } from "arktype";
import { parse as parsePlist } from "plist";

export const CATALOGUE_URL =
	"https://devimages-cdn.apple.com/downloads/xcode/simulators/index2.dvtdownloadableindex";

// Only the fields we read. Entries that do not match (SDKs, old .pkg runtimes) are skipped.
const Downloadable = type({
	category: "'simulator'",
	platform: "'com.apple.platform.iphoneos'",
	downloadMethod: "'mobileAsset'",
	name: "string",
	fileSize: "number",
	simulatorVersion: { version: "string", buildUpdate: "string" },
	"architectures?": "string[]",
});

const Index = type({ downloadables: "unknown[]" });

// One iOS simulator runtime offered by Apple. The same runtime serves iPhone and iPad.
export const Runtime = type({
	version: "string",
	build: "string",
	name: "string",
	beta: "boolean",
	// Empty means Apple did not say (older universal runtimes).
	archs: "string[]",
	sizeBytes: "number",
});
export type Runtime = typeof Runtime.infer;

// The published runtimes.json (branch `data`): written by scripts/runtime-watch.ts, read by `simyard ls`.
export const RuntimesFile = type({
	source: "string",
	runtimes: Runtime.array(),
});

function toRuntime(d: typeof Downloadable.infer): Runtime {
	return {
		version: d.simulatorVersion.version,
		build: d.simulatorVersion.buildUpdate,
		// "iOS 27.3 beta 2 Simulator Runtime" -> "iOS 27.3 beta 2"
		name: d.name.replace(/ Simulator Runtime$/, ""),
		beta: /beta|Release Candidate/.test(d.name),
		archs: d.architectures ?? [],
		sizeBytes: d.fileSize,
	};
}

// Compares dotted versions numerically: 27.10 sorts after 27.9.
export function compareVersions(a: string, b: string) {
	return a.localeCompare(b, undefined, { numeric: true });
}

// Parses the catalogue's XML plist into iOS runtimes, newest first. Within one version, later catalogue
// entries (newer betas, then the release) come first. Throws if the file is not a catalogue at all.
export function parseCatalogue(xml: string): Runtime[] {
	const index = Index.assert(parsePlist(xml));
	return index.downloadables
		.flatMap((entry) => {
			const d = Downloadable(entry);
			return d instanceof type.errors ? [] : [toRuntime(d)];
		})
		.reverse()
		.sort((a, b) => compareVersions(b.version, a.version));
}

// Runtimes in `next` whose build is not in `previous`. Builds are unique per runtime.
export function newRuntimes(
	previous: readonly Runtime[],
	next: readonly Runtime[],
) {
	const known = new Set(previous.map((r) => r.build));
	return next.filter((r) => !known.has(r.build));
}

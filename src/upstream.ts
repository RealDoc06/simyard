// The upstream projects simyard builds on, pinned in upstream.json. The upstream-watch workflow compares
// each pin with the latest upstream value and reports the ones that are behind.
import { type } from "arktype";

// A release-tracked project (x86Sim) is pinned to a release tag.
const ReleasePin = type({ repo: "string", release: "string" });
// A branch-tracked project is pinned to a commit on that branch.
const BranchPin = type({ repo: "string", branch: "string", sha: "string" });

export const UpstreamPins = type({
	x86sim: ReleasePin,
	darling: BranchPin,
	dynarmic: BranchPin,
	metal2vulkan: BranchPin,
});
export type UpstreamPins = typeof UpstreamPins.infer;
export type UpstreamName = keyof UpstreamPins;
export type Latest = { readonly [K in UpstreamName]: string };

export const ISSUE_TITLE = "Upstream updates available";

// Throws if `json` is not a valid upstream.json. Called on the parsed file before anything else.
export function parseUpstreamPins(json: unknown): UpstreamPins {
	return UpstreamPins.assert(json);
}

export type Behind = {
	name: UpstreamName;
	repo: string;
	pinned: string;
	latest: string;
	compareUrl: string;
};

// Lists the projects whose pin differs from the latest upstream value, in upstream.json order.
// `latest` holds a tag for release pins and a commit SHA for branch pins.
export function findBehind(pins: UpstreamPins, latest: Latest): Behind[] {
	// Object.keys loses the key types, but parseUpstreamPins guarantees exactly these four keys.
	const names = Object.keys(pins) as UpstreamName[];
	return names.flatMap((name) => {
		const pin = pins[name];
		const pinned = "release" in pin ? pin.release : pin.sha;
		const now = latest[name];
		if (pinned === now) return [];
		return [
			{
				name,
				repo: pin.repo,
				pinned,
				latest: now,
				compareUrl: `https://github.com/${pin.repo}/compare/${pinned}...${now}`,
			},
		];
	});
}

// Markdown for the rolling issue. Deterministic (no timestamps) so an unchanged state
// produces an identical body and the workflow can skip the edit.
export function renderBody(behind: readonly Behind[]): string {
	if (behind.length === 0) return "All upstream pins are current.";
	const lines = behind.map(
		(b) =>
			`- **${b.name}** (\`${b.repo}\`): \`${b.pinned}\` → \`${b.latest}\` · [compare](${b.compareUrl})`,
	);
	return [
		"Newer upstream versions exist than the ones simyard pins in `upstream.json`:",
		"",
		...lines,
		"",
		"Check the changes, bump the pins, and this issue closes on the next run.",
	].join("\n");
}

// Asks GitHub for the latest value of each pin in upstream.json and prints the report as JSON:
// { behind, title, body }. Used by .github/workflows/upstream-watch.yml. Run with `node scripts/upstream-watch.ts`.
// GITHUB_TOKEN is optional; it only raises the API rate limit. Exits 1 if any API call fails.
import { readFile } from "node:fs/promises";
import { type } from "arktype";
import {
	findBehind,
	ISSUE_TITLE,
	type Latest,
	parseUpstreamPins,
	renderBody,
} from "../src/upstream.ts";

const ReleaseLatest = type({ tag_name: "string" });
const BranchLatest = type({ commit: { sha: "string" } });

// GETs one GitHub REST path and returns the parsed JSON. Throws on any non-2xx status.
async function getJson(path: string): Promise<unknown> {
	const headers: Record<string, string> = {
		Accept: "application/vnd.github+json",
		"X-GitHub-Api-Version": "2022-11-28",
		"User-Agent": "simyard-upstream-watch",
	};
	const token = process.env.GITHUB_TOKEN;
	if (token) headers.Authorization = `Bearer ${token}`;

	const res = await fetch(`https://api.github.com${path}`, { headers });
	if (!res.ok)
		throw new Error(`GET ${path} failed: ${res.status} ${res.statusText}`);
	return res.json();
}

async function latestRelease(repo: string): Promise<string> {
	const body = ReleaseLatest.assert(
		await getJson(`/repos/${repo}/releases/latest`),
	);
	return body.tag_name;
}

async function latestCommit(repo: string, branch: string): Promise<string> {
	const body = BranchLatest.assert(
		await getJson(`/repos/${repo}/branches/${encodeURIComponent(branch)}`),
	);
	return body.commit.sha;
}

async function main() {
	const file = new URL("../upstream.json", import.meta.url);
	const pins = parseUpstreamPins(JSON.parse(await readFile(file, "utf8")));

	const [x86sim, darling, dynarmic, metal2vulkan] = await Promise.all([
		latestRelease(pins.x86sim.repo),
		latestCommit(pins.darling.repo, pins.darling.branch),
		latestCommit(pins.dynarmic.repo, pins.dynarmic.branch),
		latestCommit(pins.metal2vulkan.repo, pins.metal2vulkan.branch),
	]);
	const latest: Latest = { x86sim, darling, dynarmic, metal2vulkan };

	const behind = findBehind(pins, latest);
	const report = { behind, title: ISSUE_TITLE, body: renderBody(behind) };
	process.stdout.write(`${JSON.stringify(report, null, 2)}\n`);
}

main().catch((error: unknown) => {
	console.error(error);
	process.exitCode = 1;
});

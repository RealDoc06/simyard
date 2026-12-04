import { readFile, writeFile } from "node:fs/promises";
import { type } from "arktype";
import {
	CATALOGUE_URL,
	newRuntimes,
	parseCatalogue,
} from "../src/catalogue.ts";

const RuntimeRecord = type({
	version: "string",
	build: "string",
	name: "string",
	beta: "boolean",
	archs: "string[]",
	sizeBytes: "number",
});

const RuntimeFile = type({
	source: "string",
	runtimes: RuntimeRecord.array(),
});

async function main() {
	const outputPath = process.argv[2];
	if (!outputPath)
		throw new Error(
			"Usage: node scripts/runtime-watch.ts <path-to-runtimes.json>",
		);

	const response = await fetch(CATALOGUE_URL);
	if (!response.ok)
		throw new Error(
			`Catalogue request failed: ${response.status} ${response.statusText}`,
		);
	const runtimes = parseCatalogue(await response.text());
	if (runtimes.length === 0)
		throw new Error(
			"Catalogue contained no iOS runtimes; refusing to publish an empty list",
		);

	let previous: typeof runtimes = [];
	try {
		const contents = await readFile(outputPath, "utf8");
		const parsed: unknown = JSON.parse(contents);
		previous = RuntimeFile.assert(parsed).runtimes;
	} catch (error) {
		if (!(error instanceof Error && "code" in error && error.code === "ENOENT"))
			throw error;
	}

	const next = { source: CATALOGUE_URL, runtimes };
	await writeFile(outputPath, `${JSON.stringify(next, null, 2)}\n`);
	console.log(JSON.stringify(newRuntimes(previous, runtimes)));
}

main().catch((error: unknown) => {
	console.error(error);
	process.exitCode = 1;
});

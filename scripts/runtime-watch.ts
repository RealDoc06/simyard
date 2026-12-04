// Fetches Apple's simulator catalogue, rewrites runtimes.json and prints the runtimes that were not in the
// previous file as a JSON array on stdout. Used by .github/workflows/runtime-watch.yml:
//   node scripts/runtime-watch.ts <path-to-runtimes.json>
// The first run (no previous file) prints [], so it does not announce every runtime Apple ever shipped.
import { readFile, writeFile } from "node:fs/promises";
import {
	CATALOGUE_URL,
	newRuntimes,
	parseCatalogue,
	RuntimesFile,
} from "../src/catalogue.ts";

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
		"No iOS runtimes in the catalogue; not publishing an empty list",
	);

const previousText = await readFile(outputPath, "utf8").catch(() => undefined);
const previous = previousText
	? RuntimesFile.assert(JSON.parse(previousText)).runtimes
	: undefined;

const next: typeof RuntimesFile.infer = { source: CATALOGUE_URL, runtimes };
await writeFile(outputPath, `${JSON.stringify(next, null, 2)}\n`);
console.log(JSON.stringify(previous ? newRuntimes(previous, runtimes) : []));

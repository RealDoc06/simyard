// simyard's command line, started by bin/simyard. One function per command; arguments via node:util parseArgs.
import { parseArgs } from "node:util";
import { formatTable, listRuntimes, pick } from "./ls.ts";

const usage = `usage: simyard <command>

  ls [--all] [--json]   iOS runtimes: available at Apple, installed, running, with devices, processes and RAM`;

async function ls(args: string[]) {
	const { values } = parseArgs({
		args,
		options: { all: { type: "boolean" }, json: { type: "boolean" } },
	});
	const all = await listRuntimes();
	const rows = values.all ? all : pick(all);
	console.log(values.json ? JSON.stringify(rows, null, 2) : formatTable(rows));
}

const [command, ...rest] = process.argv.slice(2);
try {
	if (command === "ls") await ls(rest);
	else {
		console.error(usage);
		process.exitCode = command === undefined || command === "help" ? 0 : 2;
	}
} catch (error) {
	console.error(`simyard: ${error instanceof Error ? error.message : error}`);
	process.exitCode = 1;
}

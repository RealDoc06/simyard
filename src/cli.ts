import { type ParseArgsConfig, parseArgs } from "node:util";
import { z } from "zod";
import { commands } from "./device.ts";
import { formatTable } from "./ls.ts";

const [name, ...args] = process.argv.slice(2);
try {
	if (name === "mcp" && !args.length) await (await import("./mcp.ts")).serve();
	else if (name === "setup") await (await import("./setup.ts")).setup(args);
	else if (name === "runtime") await (await import("./setup.ts")).runtime(args);
	else if (name === "pool") {
		const [sub, pool] = args;
		if (sub !== "rm" || !pool) throw new Error("usage: simyard pool rm POOL");
		await (await import("./pool.ts")).removePool(pool);
		console.log(`pool ${pool} removed: the next take builds it again`);
	} else if (name === "gateway" && !args.length)
		await (await import("./gateway/server.ts")).serveGateway();
	else if (!name || ["help", "--help", "-h"].includes(name)) {
		console.log(
			"usage: simyard <command> [--phone NAME] [--json]\n\n" +
				Object.entries(commands)
					.map(([name, cmd]) => name.padEnd(14) + cmd.description)
					.join("\n") +
				"\nmcp           Serve these commands over stdio." +
				"\n\nsetup         Get this machine ready: x86Sim, mount helpers, newest runtime. Also:" +
				"\n              setup status [--json], setup x86sim|tools|patches|toolchain, setup xcode [VERSION] [--password-file FILE]" +
				"\nruntime       runtime install [BUILD|VERSION|latest], runtime rm BUILD" +
				"\npool          pool rm POOL: remove a pool's phones and template; the next take builds them again",
		);
	} else {
		if (!Object.hasOwn(commands, name))
			throw new Error(`Unknown command ${name}`);
		const cmd = commands[name as keyof typeof commands];
		const options: NonNullable<ParseArgsConfig["options"]> = {
			json: { type: "boolean" },
			help: { type: "boolean" },
		};
		const numbers = new Set<string>();
		for (const [key, field] of Object.entries(cmd.schema.shape)) {
			const inner = field instanceof z.ZodOptional ? field.unwrap() : field;
			options[key] = {
				type: inner instanceof z.ZodBoolean ? "boolean" : "string",
			};
			if (inner instanceof z.ZodNumber) numbers.add(key);
		}
		const { values } = parseArgs({ args, options });
		if (values.help)
			console.log(
				cmd.description +
					"\nOptions: " +
					Object.keys(options)
						.map((k) => `--${k}`)
						.join(" "),
			);
		else {
			const { help: _help, json, ...flags } = values;
			const input = Object.fromEntries(
				Object.entries(flags).map(([k, v]) => [
					k,
					numbers.has(k) ? Number(v) : v,
				]),
			);
			if (name === "ls" && !json)
				console.log(formatTable(await commands.ls.run(input)));
			else {
				const result = await cmd.run(input);
				console.log(
					!json && typeof result === "string"
						? result
						: JSON.stringify(result, null, 2),
				);
			}
		}
	}
} catch (error) {
	console.error(`simyard: ${error instanceof Error ? error.message : error}`);
	process.exitCode = 1;
}

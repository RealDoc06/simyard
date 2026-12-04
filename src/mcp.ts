import { readFile } from "node:fs/promises";
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";
import { commands } from "./device.ts";
import { startAgentSession } from "./x86sim.ts";

export async function serve() {
	const server = new McpServer({ name: "simyard", version: "0.0.0" });
	for (const [name, cmd] of Object.entries(commands)) {
		const inputSchema: z.ZodObject = cmd.schema;
		server.registerTool(
			`simyard_${name}`,
			{ description: cmd.description, inputSchema },
			async (args) => {
				const result = await cmd.run(args);
				if (name === "screenshot") {
					const { path } = z.object({ path: z.string() }).parse(result);
					return {
						content: [
							{
								type: "image",
								mimeType: "image/png",
								data: (await readFile(path)).toString("base64"),
							},
							{ type: "text", text: path },
						],
					};
				}
				return {
					content: [
						{
							type: "text",
							text:
								typeof result === "string" ? result : JSON.stringify(result),
						},
					],
				};
			},
		);
	}
	const closeAgent = startAgentSession();
	const closeServer = () => void server.close();
	server.server.onclose = () => {
		process.stdin.off("end", closeServer);
		void closeAgent();
	};
	try {
		await server.connect(new StdioServerTransport());
		process.stdin.once("end", closeServer);
	} catch (error) {
		await closeAgent();
		throw error;
	}
}

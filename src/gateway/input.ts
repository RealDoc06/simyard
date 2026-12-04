import { readFile, realpath } from "node:fs/promises";
import { createConnection } from "node:net";
import type { WebSocket } from "ws";
import { z } from "zod";
import type { Display } from "./backend.ts";

const unit = z.number().min(0).max(1);
const touch = z.object({
	type: z.enum(["begin", "move", "end"]),
	x: unit,
	y: unit,
});
const key = z.object({
	type: z.enum(["down", "up"]),
	usage: z.int().min(4).max(231),
});
const button = z.object({ button: z.enum(["home", "lock", "app_switcher"]) });
const orientation = {
	portrait: "portrait",
	portrait_upside_down: "portraitUpsideDown",
	landscape_left: "landscapeLeft",
	landscape_right: "landscapeRight",
} as const;
const orient = z.object({
	orientation: z.enum([
		"portrait",
		"portrait_upside_down",
		"landscape_left",
		"landscape_right",
	]),
});
// Input packet kinds are independent of the AVCC record tags.
export function parseInput(packet: Buffer) {
	let value: unknown;
	try {
		value = JSON.parse(packet.toString("utf8", 1));
	} catch {
		return;
	}
	switch (packet[0]) {
		case 3: {
			const parsed = touch.safeParse(value);
			if (parsed.success) return { kind: "touch", ...parsed.data } as const;
			break;
		}
		case 4: {
			const parsed = button.safeParse(value);
			if (parsed.success) return { kind: "button", ...parsed.data } as const;
			break;
		}
		case 6: {
			const parsed = key.safeParse(value);
			if (parsed.success) return { kind: "key", ...parsed.data } as const;
			break;
		}
		case 7: {
			const parsed = orient.safeParse(value);
			if (parsed.success)
				return {
					kind: "orientation",
					orientation: orientation[parsed.data.orientation],
				} as const;
		}
	}
}

// A serve-sim input socket stays separate from the video subscription. x86Sim's
// local HID socket accepts the same normalized coordinates in raw screen space.
export async function connectInput(ws: WebSocket, display: Display) {
	const path = await realpath(display.socket);
	if (ws.readyState !== ws.OPEN) return;
	const socket = createConnection(path);
	const keys = new Set<number>();
	const buttons = new Map<string, NodeJS.Timeout>();
	let finger: { x: number; y: number } | undefined;
	let admitted = false;
	let previous: string | undefined;
	let answer = "";
	const send = (line: string) => {
		if (socket.writableLength > 16 * 1024) ws.close(1013, "Input queue full");
		else socket.write(`${line}\n`);
	};
	const screenConfig = async () => {
		const raw = (
			await readFile(display.orientationFile, "utf8").catch(() => "")
		).trim();
		const name =
			Object.entries(orientation).find(([, v]) => v === raw)?.[0] ??
			previous ??
			"portrait";
		if (name === previous || ws.readyState !== ws.OPEN) return;
		previous = name;
		ws.send(
			Buffer.concat([
				Buffer.from([0x82]),
				Buffer.from(
					JSON.stringify({
						width: display.width,
						height: display.height,
						orientation: name,
					}),
				),
			]),
		);
	};
	const poll = setInterval(() => {
		if (admitted) void screenConfig();
		else send("ping");
	}, 500);
	socket.on("connect", () => send("ping"));
	socket.on("data", (chunk: Buffer) => {
		if (admitted) return;
		answer += chunk.toString();
		while (answer.includes("\n")) {
			const end = answer.indexOf("\n");
			const line = answer.slice(0, end).trim();
			answer = answer.slice(end + 1);
			if (line === "pong hid=1" && ws.readyState === ws.OPEN) {
				admitted = true;
				void screenConfig();
				ws.send(Buffer.from([0x83]));
				break;
			}
		}
	});
	socket.on("error", () => ws.close(1011, "Simulator input unavailable"));
	socket.on("close", () => ws.close(1011, "Simulator input closed"));
	ws.on("message", (raw, binary) => {
		if (
			!admitted ||
			ws.readyState !== ws.OPEN ||
			!binary ||
			!Buffer.isBuffer(raw)
		)
			return;
		const input = parseInput(raw);
		if (!input) return;
		switch (input.kind) {
			case "touch": {
				const { type, x, y } = input;
				if (type !== "begin" && !finger) break;
				const margin = (0.04 * display.width) / display.height;
				const edge =
					y >= 1 - margin
						? "bottom"
						: y <= margin
							? "top"
							: x <= 0.04
								? "left"
								: x >= 0.96
									? "right"
									: "none";
				if (type === "begin") {
					if (finger) send(`touch up ${finger.x} ${finger.y}`);
					send(`touch down ${x} ${y} ${edge}`);
				} else send(`touch ${type === "move" ? "move" : "up"} ${x} ${y}`);
				finger = type === "end" ? undefined : { x, y };
				break;
			}
			case "key":
				if (input.type === "down") keys.add(input.usage);
				else keys.delete(input.usage);
				send(`key ${input.type} ${input.usage}`);
				break;
			case "button": {
				const name = input.button;
				if (name === "app_switcher") {
					send("appswitcher");
					break;
				}
				if (buttons.has(name)) break;
				send(`button ${name} down`);
				buttons.set(
					name,
					setTimeout(() => {
						buttons.delete(name);
						send(`button ${name} up`);
					}, 80),
				);
				break;
			}
			case "orientation":
				send(`orientation ${input.orientation}`);
				break;
		}
	});
	ws.once("close", () => {
		clearInterval(poll);
		if (socket.writable) {
			if (finger) send(`touch up ${finger.x} ${finger.y}`);
			for (const usage of keys) send(`key up ${usage}`);
		}
		for (const [name, timer] of buttons) {
			clearTimeout(timer);
			if (socket.writable) send(`button ${name} up`);
		}
		socket.end();
	});
}

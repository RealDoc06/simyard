import { createHash, randomUUID, timingSafeEqual } from "node:crypto";
import { once } from "node:events";
import { constants } from "node:fs";
import { mkdir, mkdtemp, open, rm } from "node:fs/promises";
import {
	createServer,
	type IncomingMessage,
	type ServerResponse,
} from "node:http";
import { join } from "node:path";
import { type WebSocket, WebSocketServer } from "ws";
import { z } from "zod";
import { commands } from "../device.ts";
import { home, keepAwake } from "../x86sim.ts";
import { Artifacts } from "./artifacts.ts";
import { displayFor, type Offer, offers, renew, take } from "./backend.ts";
import { connectInput } from "./input.ts";
import {
	commandRequest,
	deviceCommand,
	GatewayError,
	leaseId,
	leaseRequest,
} from "./rpc.ts";
import { Video } from "./video.ts";

const daemon = "/v1/agent-device";
const media = /^\/v1\/leases\/([\w-]{1,128})(?:\/(renew|stream|input))?$/;
const artifactRoute = /^\/v1\/agent-device\/artifacts\/([\w-]{1,128})$/;
const maxTTL = 10 * 60_000;
const Rpc = z.object({
	jsonrpc: z.literal("2.0"),
	id: z.union([z.string(), z.number(), z.null()]),
	method: z.string(),
	params: z.unknown(),
});

type LeaseRequest = z.infer<typeof leaseRequest>;
type Lease = {
	id: string;
	alias: string;
	phone: string;
	offer: Offer;
	scope: LeaseRequest;
	display: Awaited<ReturnType<typeof displayFor>>;
	video: Video;
	artifacts: Artifacts;
	inputs: Set<WebSocket>;
	tail: Promise<unknown>;
	endsAt: number;
	ttl: number;
	upstreamRefreshAt: number;
	closing: boolean;
};

function reply(res: ServerResponse, data: unknown, status = 200) {
	if (res.destroyed) return;
	res.writeHead(status, {
		"Content-Type": "application/json",
		"Cache-Control": "no-store",
	});
	res.end(JSON.stringify(data));
}

async function body(req: IncomingMessage) {
	const parts: Buffer[] = [];
	let size = 0;
	for await (const chunk of req.iterator({ destroyOnReturn: false })) {
		size += chunk.length;
		if (size > 256 * 1024)
			throw new GatewayError(
				"INVALID_ARGS",
				"Request body exceeds 256 KiB",
				413,
			);
		parts.push(chunk);
	}
	return size === 0
		? {}
		: (JSON.parse(Buffer.concat(parts).toString("utf8")) as unknown);
}

function details(error: unknown) {
	if (error instanceof GatewayError)
		return { code: error.code, message: error.message, status: error.status };
	if (error instanceof z.ZodError || error instanceof SyntaxError)
		return {
			code: "INVALID_ARGS",
			message: "Invalid gateway request",
			status: 400,
		};
	return {
		code: "COMMAND_FAILED",
		message: error instanceof Error ? error.message : "Gateway command failed",
		status: 500,
	};
}

const deviceKey = (lease: Lease) => `ios:mobile:${lease.phone}`;
const describe = (lease: Lease) => ({
	id: lease.phone,
	name: lease.offer.model,
	platform: "ios",
	target: "mobile",
	kind: "simulator",
	booted: true,
	model: lease.offer.model,
	osVersion: lease.offer.version,
	physical: false,
});
function leaseResult(lease: Lease, created = false) {
	return {
		lease: {
			leaseId: lease.id,
			deviceKey: deviceKey(lease),
			device: describe(lease),
			tenantId: lease.scope.tenantId,
			runId: lease.scope.runId,
			leaseProvider: "proxy",
			backend: "ios-instance",
			heartbeatAt: lease.endsAt - lease.ttl,
			expiresAt: lease.endsAt,
		},
		created,
		reused: !created,
	};
}

function enqueue<T>(lease: Lease, task: () => Promise<T>) {
	const next = lease.tail.then(task);
	lease.tail = next.catch(() => {});
	return next;
}

async function readToken() {
	const configured = process.env.SIMYARD_GATEWAY_TOKEN;
	if (configured !== undefined) return configured.trim();
	const file = await open(
		join(home, "gateway.token"),
		constants.O_RDONLY | constants.O_NOFOLLOW,
	);
	try {
		const info = await file.stat();
		if (
			!info.isFile() ||
			(info.mode & 0o777) !== 0o600 ||
			info.uid !== process.getuid?.() ||
			info.size > 4096
		)
			throw new Error(
				"gateway.token must be a regular file owned by you with mode 0600",
			);
		return (await file.readFile("utf8")).trim();
	} finally {
		await file.close();
	}
}

export async function serveGateway() {
	const token = z
		.string()
		.regex(
			/^[!-~]{16,512}$/,
			"Set a gateway token of 16 to 512 printable characters",
		)
		.parse(await readToken());
	const port = z.coerce
		.number()
		.int()
		.min(1)
		.max(65535)
		.parse(process.env.SIMYARD_GATEWAY_PORT ?? 7381);
	const slots = z.coerce
		.number()
		.int()
		.min(1)
		.max(20)
		.parse(process.env.SIMYARD_GATEWAY_MAX_LEASES ?? 1);
	const allowedRuntime = process.env.SIMYARD_GATEWAY_RUNTIME;
	const digest = (value: string) => createHash("sha256").update(value).digest();
	const secret = digest(`Bearer ${token}`);
	const authorized = (req: IncomingMessage) =>
		timingSafeEqual(digest(req.headers.authorization ?? ""), secret);
	const list = async () =>
		(await offers()).filter(
			(offer) =>
				!allowedRuntime ||
				allowedRuntime === offer.version ||
				allowedRuntime === offer.build,
		);
	const leases = new Map<string, Lease>();
	const pending = new Map<string, Promise<Lease>>();
	let stopping = false;

	function active(id: string | undefined) {
		const lease = id ? leases.get(id) : undefined;
		return lease && !lease.closing && lease.endsAt > Date.now()
			? lease
			: undefined;
	}
	function requireLease(id: string | undefined) {
		const lease = active(id);
		if (!lease)
			throw new GatewayError(
				"SESSION_NOT_FOUND",
				"Device lease has ended",
				404,
			);
		return lease;
	}
	function release(lease: Lease, reason: string) {
		if (lease.closing) return lease.tail;
		lease.closing = true;
		lease.video.end(reason);
		for (const socket of lease.inputs) {
			socket.close(4001, reason);
			setTimeout(() => socket.terminate(), 1000).unref();
		}
		return enqueue(lease, async () => {
			try {
				await commands.release.run({ phone: lease.alias });
			} catch (error) {
				if (
					!(
						error instanceof Error &&
						error.message === `No lease for ${lease.alias}.`
					)
				) {
					lease.closing = false;
					lease.endsAt = 0;
					throw error;
				}
			}
			leases.delete(lease.id);
			await rm(lease.artifacts.dir, { recursive: true, force: true });
		});
	}
	async function heartbeat(lease: Lease, requested?: number) {
		return enqueue(lease, async () => {
			requireLease(lease.id);
			if (Date.now() >= lease.upstreamRefreshAt) {
				if (!(await renew(lease.offer, lease.phone, lease.alias))) {
					void release(lease, "Pool lease ended").catch(report);
					throw new GatewayError("SESSION_NOT_FOUND", "Pool lease ended", 404);
				}
				lease.upstreamRefreshAt = Date.now() + maxTTL;
			}
			if (requested) lease.ttl = Math.min(requested, maxTTL);
			lease.endsAt = Date.now() + lease.ttl;
			return leaseResult(lease);
		});
	}
	async function allocate(id: string, scope: LeaseRequest): Promise<Lease> {
		const choices = await list();
		const offer = choices.findLast(
			(o) =>
				o.model === (scope.device ?? "iPhone 17 Pro") &&
				(!scope.osVersion ||
					scope.osVersion === o.version ||
					scope.osVersion === o.build),
		);
		if (!offer)
			throw new GatewayError(
				"INVALID_ARGS",
				"No configured simyard pool matches this model and runtime",
				404,
			);
		const alias = `gateway-${randomUUID()}`;
		const dir = join(home, "gateway");
		await mkdir(dir, { recursive: true, mode: 0o700 });
		const artifacts = new Artifacts(await mkdtemp(join(dir, "lease-")));
		try {
			const { phone, expires } = await take(offer, alias);
			try {
				const display = await displayFor(phone);
				if (display.width % 2 || display.height % 2)
					throw new Error("AVC playback requires even framebuffer dimensions");
				const ttl = Math.min(scope.ttlMs ?? maxTTL, maxTTL);
				const lease: Lease = {
					id,
					alias,
					phone,
					offer,
					scope,
					display,
					artifacts,
					ttl,
					video: new Video(display),
					inputs: new Set(),
					tail: Promise.resolve(),
					endsAt: Date.now() + ttl,
					upstreamRefreshAt: Math.min(
						Date.now() + maxTTL,
						expires * 1000 - maxTTL,
					),
					closing: false,
				};
				leases.set(id, lease);
				return lease;
			} catch (error) {
				await commands.release.run({ phone: alias });
				throw error;
			}
		} catch (error) {
			await rm(artifacts.dir, { recursive: true, force: true });
			throw error;
		}
	}

	function checkScope(lease: Lease, scope: LeaseRequest) {
		if (
			(scope.tenantId !== undefined &&
				scope.tenantId !== lease.scope.tenantId) ||
			(scope.runId !== undefined && scope.runId !== lease.scope.runId) ||
			(scope.deviceKey !== undefined && scope.deviceKey !== deviceKey(lease))
		)
			throw new GatewayError("UNAUTHORIZED", "Lease scope does not match", 403);
	}

	async function rpc(method: string, params: unknown) {
		if (method === "agent_device.command") {
			const request = commandRequest.parse(params);
			const id = request.meta?.leaseId ?? request.flags?.leaseId;
			if (request.command === "devices") {
				const current = active(id);
				return {
					devices: current
						? [describe(current)]
						: (await list()).map((o) => ({
								id: o.pool,
								name: o.model,
								platform: "ios",
								target: "mobile",
								kind: "simulator",
								booted: false,
								osVersion: o.version,
							})),
				};
			}
			if (request.command === "close") {
				const lease = active(id);
				if (lease) {
					checkScope(lease, request.meta ?? {});
					if (request.positionals.length)
						return enqueue(lease, () =>
							deviceCommand(
								{ ...request, command: "terminate" },
								lease.phone,
								lease.artifacts,
							),
						);
					await release(lease, "Returned to the pool");
				}
				return { session: request.session, closed: true };
			}
			const lease = requireLease(id);
			checkScope(lease, request.meta ?? {});
			return enqueue(lease, async () => {
				requireLease(id);
				return deviceCommand(request, lease.phone, lease.artifacts);
			});
		}
		const scope = leaseRequest.parse(params);
		const id = scope.leaseId ?? randomUUID();
		switch (method) {
			case "agent_device.lease.allocate": {
				const current = active(id);
				if (current) {
					checkScope(current, scope);
					return leaseResult(current);
				}
				const inFlight = pending.get(id);
				if (inFlight) {
					const lease = await inFlight;
					checkScope(lease, scope);
					return leaseResult(lease);
				}
				if (leases.has(id) || leases.size + pending.size >= slots || stopping)
					throw new GatewayError(
						"COMMAND_FAILED",
						"No gateway lease slot available",
						409,
					);
				if (scope.deviceKey)
					throw new GatewayError(
						"UNSUPPORTED_OPERATION",
						"Lease by simulator model with --device",
						400,
					);
				const task = allocate(id, scope);
				pending.set(id, task);
				try {
					return leaseResult(await task, true);
				} finally {
					pending.delete(id);
				}
			}
			case "agent_device.lease.heartbeat": {
				const lease = requireLease(id);
				checkScope(lease, scope);
				return heartbeat(lease, scope.ttlMs);
			}
			case "agent_device.lease.release": {
				const lease = leases.get(id) ?? (await pending.get(id));
				if (lease) {
					checkScope(lease, scope);
					await release(lease, "Returned to the pool");
				}
				return { released: true };
			}
			default:
				throw new GatewayError(
					"UNSUPPORTED_OPERATION",
					`Unknown RPC method ${method}`,
					404,
				);
		}
	}

	async function handle(req: IncomingMessage, res: ServerResponse) {
		if (!authorized(req))
			return reply(res, { error: "Invalid gateway bearer token" }, 401);
		if (stopping) return reply(res, { error: "Gateway is shutting down" }, 503);
		const route = (req.url ?? "/").split("?")[0] ?? "/";
		const method = req.method;
		if (method === "GET") {
			if (route === "/v1/identity")
				return reply(res, { name: "simyard", role: "agent" });
			if (route === "/v1/status")
				return reply(res, { devices: [], workers: [] });
			if (route === `${daemon}/health`)
				return reply(res, {
					ok: true,
					service: "agent-device",
					rpcProtocolVersion: 3,
				});
			if (route === "/v1/catalog") {
				const modelRuntimes: Record<string, string[]> = {};
				const modelClasses: Record<string, string> = {};
				for (const { model, version } of await list()) {
					const versions = modelRuntimes[model] ?? [];
					if (!versions.includes(version)) versions.push(version);
					modelRuntimes[model] = versions;
					modelClasses[model] = model.startsWith("iPad") ? "tablet" : "phone";
				}
				return reply(res, {
					platforms: [{ platform: "ios", modelRuntimes, modelClasses }],
				});
			}
			const artifact = artifactRoute.exec(route)?.[1];
			if (artifact) {
				const id = req.headers["x-agent-device-lease-id"];
				const candidates =
					typeof id === "string"
						? [active(id)]
						: [...leases.values()].map((l) => active(l.id));
				for (const lease of candidates) {
					if (lease && (await lease.artifacts.download(res, artifact))) return;
				}
			}
		}
		if (method === "POST" && route === `${daemon}/rpc`) {
			const request = Rpc.parse(await body(req));
			try {
				const data = await rpc(request.method, request.params);
				return reply(res, {
					jsonrpc: "2.0",
					id: request.id,
					result: { ok: true, data },
				});
			} catch (error) {
				const { code, message } = details(error);
				const inactive =
					code === "SESSION_NOT_FOUND" &&
					request.method === "agent_device.lease.heartbeat";
				return reply(res, {
					jsonrpc: "2.0",
					id: request.id,
					error: {
						code: -32000,
						message,
						data: inactive
							? {
									code: "UNAUTHORIZED",
									message,
									details: { reason: "LEASE_NOT_FOUND" },
								}
							: { code, message },
					},
				});
			}
		}
		if (method === "POST" && route === `${daemon}/upload`) {
			const lease = requireLease(
				leaseId.parse(req.headers["x-agent-device-lease-id"]),
			);
			const uploadId = await enqueue(lease, async () => {
				requireLease(lease.id);
				return lease.artifacts.receive(req);
			});
			return reply(res, { ok: true, uploadId });
		}
		const leaseRoute = media.exec(route);
		if (leaseRoute) {
			const [, id, action] = leaseRoute;
			if (method === "GET" && action === "stream") {
				// A viewer that only watches asks for frames through the ring, and only x86Sim's watcher thaws a
				// frozen phone for that. The stream holds the phone awake itself, as the recorder does, so it
				// never serves a frozen phone's last frame: it fails when the phone cannot be woken.
				const sleep = await keepAwake(requireLease(id).phone);
				if (res.destroyed) return sleep();
				res.once("close", sleep);
				return requireLease(id).video.add(res);
			}
			if (method === "POST" && action === "renew")
				return reply(res, await heartbeat(requireLease(id)));
			if (method === "DELETE" && !action) {
				const lease = id ? leases.get(id) : undefined;
				if (lease) await release(lease, "Returned to the pool");
				return reply(res, { released: true });
			}
		}
		reply(res, { error: "Unknown gateway route" }, 404);
	}

	const server = createServer((req, res) => {
		void handle(req, res).catch((error: unknown) => {
			if (res.headersSent) res.destroy();
			else {
				const { code, message, status } = details(error);
				reply(res, { error: { code, message } }, status);
			}
		});
	});
	const ws = new WebSocketServer({ noServer: true, maxPayload: 1024 });
	server.on("upgrade", (req, socket, head) => {
		const match = media.exec((req.url ?? "/").split("?")[0] ?? "/");
		const lease =
			!stopping && match?.[2] === "input" ? active(match[1]) : undefined;
		const auth = authorized(req);
		if (!auth || !lease) {
			socket.end(
				`HTTP/1.1 ${auth ? "404 Not Found" : "401 Unauthorized"}\r\nConnection: close\r\n\r\n`,
			);
			return;
		}
		ws.handleUpgrade(req, socket, head, (client) => {
			lease.inputs.add(client);
			// Touches go straight to the phone's socket: it is awake before the first one is passed on, and stays
			// awake while a viewer can send them.
			const sleep = keepAwake(lease.phone);
			client.on("error", () => client.terminate());
			client.once("close", () => {
				lease.inputs.delete(client);
				void sleep.then(
					(release) => release(),
					() => {},
				);
			});
			void sleep
				.then(() => connectInput(client, lease.display))
				.catch(() => client.close(1011, "Simulator input unavailable"));
		});
	});

	function report(error: unknown) {
		console.error("simyard gateway:", details(error).message);
	}
	const listen = once(server, "listening");
	server.listen(port, "127.0.0.1");
	await listen;
	console.log(`simyard gateway listening on http://127.0.0.1:${port}`);
	const expire = setInterval(() => {
		for (const lease of leases.values()) {
			if (!lease.closing && lease.endsAt <= Date.now())
				void release(lease, "Lease expired").catch(report);
		}
	}, 1000);
	const stopped = once(server, "close");
	let cleanup: Promise<void> | undefined;
	const stop = () => {
		cleanup ??= shutdown();
	};
	const shutdown = async () => {
		stopping = true;
		clearInterval(expire);
		server.close();
		await Promise.allSettled(pending.values());
		await Promise.all(
			[...leases.values()].map((lease) =>
				release(lease, "Gateway stopped").catch(report),
			),
		);
		server.closeAllConnections();
	};
	process.on("SIGINT", stop);
	process.on("SIGTERM", stop);
	try {
		await stopped;
		await cleanup;
	} finally {
		process.off("SIGINT", stop);
		process.off("SIGTERM", stop);
	}
}

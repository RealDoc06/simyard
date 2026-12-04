import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdir } from "node:fs/promises";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { z } from "zod";
import { compareVersions } from "./catalogue.ts";
import {
	scheduleIdleFreeze,
	scheduleReleaseFreeze,
	thawPhone,
} from "./freeze.ts";
import {
	checkPoolPath,
	finishRecording,
	home,
	installedRuntimes,
	mountRuntime,
	poolNames,
	run,
} from "./x86sim.ts";

const Status = z.object({
	free: z.number(),
	// x86Sim's room check: how many more devices fit, one device's estimated cost, memory available now
	room_for: z.number(),
	cost_mb: z.number(),
	mem_available_mb: z.number(),
	members: z.array(
		z.object({
			phone: z.string(),
			state: z.string(),
			holder: z.string().nullable().optional(),
		}),
	),
});
const Taken = z.object({ phone: z.string(), expires: z.number() });
const Selector = z.object({
	model: z.string().default("iPhone 17 Pro"),
	runtime: z.string().optional(),
	phone: z.string().optional(),
});
type Options = z.input<typeof Selector>;
async function pool(name: string, ...args: string[]) {
	return run("x86sim", ["pool", ...args, "--pool", name, "--json"]);
}
async function status(name: string) {
	return Status.parse(JSON.parse(await pool(name, "status")));
}
async function leases() {
	const names = await poolNames();
	const lists = await Promise.all(
		names.map(async (pool) => {
			const { members } = await status(pool);
			return members
				.filter((m) => m.state === "leased" && m.holder?.startsWith("simyard:"))
				.map((m) => ({
					phone: m.phone,
					pool,
					alias: m.holder?.slice("simyard:".length),
				}));
		}),
	);
	return lists.flat();
}

export function choosePhone<
	T extends { phone: string; alias?: string | undefined },
>(members: T[], name?: string) {
	const matches = name
		? members.filter((m) => m.phone === name || m.alias === name)
		: members;
	if (matches.length !== 1 || !matches[0])
		throw new Error(
			matches.length
				? "Several phones are taken. Specify --phone NAME."
				: name
					? `No lease for ${name}.`
					: "No phone is taken. Run simyard take.",
		);
	return matches[0];
}
export async function phoneName(name?: string) {
	const taken = await leases();
	if (name) return taken.find((m) => m.alias === name)?.phone ?? name;
	return choosePhone(taken).phone;
}
export async function release(name?: string) {
	const selected = choosePhone(await leases(), name);
	await thawPhone(selected.phone);
	await finishRecording(selected.phone);
	await pool(selected.pool, "release", selected.phone);
	await scheduleReleaseFreeze(selected.phone, selected.pool);
	return { phone: selected.phone, released: true };
}

// Serialize provision-and-take. Upstream locks the lease itself, but template creation spans multiple commands.
export async function take(options: Options) {
	const dir = join(home, "pool");
	await mkdir(dir, { recursive: true });
	const { stdout } = await promisify(execFile)("flock", [
		"--close",
		join(dir, "take.lock"),
		process.execPath,
		fileURLToPath(import.meta.url),
		JSON.stringify(options),
	]);
	return Taken.parse(JSON.parse(stdout));
}
async function acquire(options: Options) {
	const { model, runtime, phone } = Selector.parse(options);
	const runtimes = (await installedRuntimes()).sort(
		(a, b) =>
			compareVersions(b.version, a.version) ||
			b.build.localeCompare(a.build, "en", { numeric: true }),
	);
	const rt = runtime
		? runtimes.find((r) => r.version === runtime || r.build === runtime)
		: runtimes[0];
	if (!rt)
		throw new Error(
			`No installed runtime${runtime ? ` matching ${runtime}` : ""}.`,
		);
	if (
		phone &&
		(await leases()).some((m) => m.alias === phone || m.phone === phone)
	)
		throw new Error(`Phone ${phone} is already taken`);
	await mountRuntime(rt.version, rt.build);
	// Leave room for x86Sim's "-template" suffix in the guest Metal socket path.
	const id =
		"s" +
		createHash("sha256")
			.update(JSON.stringify([model, rt.build]))
			.digest("hex")
			.slice(0, 7);
	checkPoolPath(id);
	let state = await status(id);
	if (!state.free && state.members.some((m) => m.state === "free")) {
		// Fallback for unpatched x86Sim: thaw any frozen free member so pool status sees it ready.
		const thawed = await Promise.all(
			state.members
				.filter((m) => m.state === "free")
				.map((m) => thawPhone(m.phone)),
		);
		if (thawed.some(Boolean)) state = await status(id);
	}
	if (!state.free && !state.members.some((m) => m.state === "resetting")) {
		const size = state.members.filter((m) => m.state === "leased").length + 1;
		await pool(
			id,
			"up",
			String(Math.max(size, state.members.length)),
			"--model",
			model,
			"--os",
			rt.build,
		);
		const after = await status(id);
		if (!after.free && !after.room_for)
			throw new Error(
				`Not enough memory to boot another ${model}: x86Sim estimates ${Math.round(after.cost_mb)} MB and ${Math.round(after.mem_available_mb)} MB is available. Release and stop another phone first.`,
			);
	}
	const taken = Taken.parse(
		JSON.parse(
			await pool(
				id,
				"take",
				"--holder",
				phone ? `simyard:${phone}` : "simyard:",
				"--wait",
				state.members.some((m) => m.state === "resetting") ? "60" : "0",
			),
		),
	);
	try {
		await thawPhone(taken.phone);
		await finishRecording(taken.phone);
		await scheduleIdleFreeze(taken.phone);
		return taken;
	} catch (error) {
		await pool(id, "release", taken.phone);
		throw error;
	}
}
if (import.meta.main) {
	try {
		console.log(
			JSON.stringify(
				await acquire(Selector.parse(JSON.parse(process.argv[2] ?? "{}"))),
			),
		);
	} catch (error) {
		console.error(error instanceof Error ? error.message : error);
		process.exitCode = 1;
	}
}

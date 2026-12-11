// The gateway uses only configured simyard pools. These paths and the ring
// reader in video.ts describe x86Sim's pinned simulator data layout.
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { z } from "zod";
import { compareVersions } from "../catalogue.ts";
import { poolName } from "../pool.ts";
import {
	finishRecording,
	home,
	installedRuntimes,
	poolNames,
	run,
} from "../x86sim.ts";

const varDir = join(home, "x86sim", "data", "var");
const deviceId = z.string().regex(/^device-a64-[A-Za-z0-9_-]+$/);
const Pool = z.object({
	model: z.string(),
	members: z.record(deviceId, z.unknown()),
});
export type Offer = {
	pool: string;
	model: string;
	version: string;
	build: string;
};

export async function offers(): Promise<Offer[]> {
	const [runtimes, pools] = await Promise.all([
		installedRuntimes(),
		poolNames(),
	]);
	const groups = await Promise.all(
		pools.map(async (pool) => {
			const { model, members } = Pool.parse(
				JSON.parse(
					await readFile(join(varDir, "pool", `${pool}.json`), "utf8"),
				),
			);
			if (!/^(iPhone|iPad)\b/.test(model)) return [];
			const member = Object.keys(members)[0];
			if (!member) return [];
			const runtime = (
				await readFile(join(varDir, member, "runtime"), "utf8")
			).trim();
			const match = runtimes.find(
				({ version, build }) => runtime === `ios-${version}-${build}-arm64`,
			);
			return match && pool === poolName(model, match.build)
				? [{ pool, model, ...match }]
				: [];
		}),
	);
	return groups
		.flat()
		.sort(
			(a, b) =>
				compareVersions(a.version, b.version) ||
				a.build.localeCompare(b.build, "en", { numeric: true }),
		);
}

export type Display = {
	ring: string;
	socket: string;
	orientationFile: string;
	width: number;
	height: number;
};

export async function displayFor(phone: string): Promise<Display> {
	const id = deviceId.parse(
		phone.startsWith("device-") ? phone : `device-a64-${phone}`,
	);
	const device = join(varDir, id);
	const config = await readFile(join(device, "sim.env"), "utf8");
	const value = (key: string) =>
		config.match(new RegExp(`^${key}=([^\\n]+)$`, "m"))?.[1]?.trim();
	const ringName = `x86sim-${id.slice("device-".length)}-simfb.ring`;
	const guest = value("SIMFB_RING");
	const prefix = "/Volumes/SystemRoot";
	const ring =
		guest?.startsWith(`${prefix}/`) && guest.endsWith(`/${ringName}`)
			? guest.slice(prefix.length)
			: join("/dev/shm", ringName);
	const size = z.int().positive().max(8192);
	return {
		ring,
		socket: join(device, "data", "simhid.sock"),
		orientationFile: join(device, "data", "orientation"),
		width: size.parse(Number(value("SIMULATOR_MAINSCREEN_WIDTH"))),
		height: size.parse(Number(value("SIMULATOR_MAINSCREEN_HEIGHT"))),
	};
}

// Use the same holder format as simyard take and release. A gateway request
// leases a ready member atomically, without growing a busy pool. A recording
// left from the phone's last lease is finalized first, as simyard take does.
export async function take(offer: Offer, alias: string) {
	const taken = z
		.object({ phone: z.string(), expires: z.number() })
		.parse(
			JSON.parse(
				await run("x86sim", [
					"pool",
					"take",
					"--pool",
					offer.pool,
					"--holder",
					`simyard:${alias}`,
					"--pid",
					String(process.pid),
					"--wait",
					"60",
					"--json",
				]),
			),
		);
	try {
		await finishRecording(taken.phone);
		return taken;
	} catch (error) {
		await run("x86sim", ["pool", "release", taken.phone, "--pool", offer.pool]);
		throw error;
	}
}
export async function renew(offer: Offer, phone: string, alias: string) {
	const snapshot = z
		.object({
			members: z.array(
				z.object({
					phone: z.string(),
					state: z.string(),
					holder: z.string().nullable().optional(),
				}),
			),
		})
		.parse(
			JSON.parse(
				await run("x86sim", ["pool", "status", "--pool", offer.pool, "--json"]),
			),
		);
	if (
		!snapshot.members.some(
			(m) =>
				m.phone === phone &&
				m.state === "leased" &&
				m.holder === `simyard:${alias}`,
		)
	) {
		return false;
	}
	await run("x86sim", ["pool", "renew", phone, "--pool", offer.pool]);
	return true;
}

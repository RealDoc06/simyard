// ctlboot.ts DEVICE_DIR: boots one device with x86Sim's own boot command, in simyard's environment (home c).
import { spawn } from "node:child_process";
import { resolveToolCommand } from "/home/doc/wt/c/src/x86sim.ts";
const c = resolveToolCommand("x86sim", []);
const child = spawn(c.command.replace(/x86sim$/, "x86sim-ctl"), ["boot"], {
	env: { ...c.env, A64_DEVICE: process.argv[2] },
	stdio: "inherit",
	detached: true,
});
child.unref();

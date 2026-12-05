// node ~/wt/aot.mjs build --full --workers 8   (cwd ~/wt/b, SIMYARD_HOME set)
const { run, cache, data } = await import(process.cwd() + "/src/x86sim.ts");
const jc = process.env.SIMYARD_HOME + "/x86sim/cache/jc-24C5049d";
const t = Date.now();
const r = await run("aot", ["--jc", jc, "--device", data + "/var/device-a64-se841c81-template", ...process.argv.slice(2)]).catch((e) => ({ stdout: "", stderr: String(e) }));
console.log(typeof r === "string" ? r : JSON.stringify(r));
console.log("seconds", (Date.now() - t) / 1000);

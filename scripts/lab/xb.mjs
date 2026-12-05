// node ~/wt/x.mjs TOOL ARGS...   (cwd ~/wt/base, SIMYARD_HOME set): runs an x86Sim tool with simyard env, prints output
const { run } = await import(process.cwd() + "/src/x86sim.ts");
const r = await run(process.argv[2], process.argv.slice(3)).catch((e) => String(e.stderr ?? e));
console.log(typeof r === "string" ? r : JSON.stringify(r));

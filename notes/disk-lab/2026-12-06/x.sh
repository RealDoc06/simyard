#!/bin/sh
# x.sh TOOL ARGS...: run an x86Sim tool (x86sim|aot) in home c with simyard environment
cd ~/wt/c && SIMYARD_HOME=${SIMYARD_HOME:-$HOME/sy/c} exec node -e "
const m = await import(\"./src/x86sim.ts\");
const [tool, ...args] = process.argv.slice(1);
try { process.stdout.write(await m.run(tool, args, {ownScope: process.env.OWN_SCOPE === \"1\"})); } catch (e) { console.error(e.message); process.exit(1); }
" -- "$@"

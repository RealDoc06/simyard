# Lab scripts of the speed work (handover, not product code)

Work in progress kept so it survives the lab VM. Never merge this branch. The scripts ran on the lab VM
(`doc@10.10.10.122`) from `~/wt`, against a simyard tree in `~/wt/<name>` and a home in `~/sy/<name>`
(`SIMYARD_HOME`). Paths inside them are the lab's.

| Script | What it does |
| --- | --- |
| `xb.mjs` | `cd ~/wt/base; SIMYARD_HOME=~/sy/base node ~/wt/xb.mjs x86sim ARGS`: runs an x86Sim tool with simyard's env |
| `psb.py SECONDS` | 0.5 s sampler of every process of the `sy/base` phones: cores, top processes, the scope's `io.pressure` "full", main threads in disk wait. Stops on `/tmp/psb.stop` |
| `bk.py FILE [BUCKET_S]` | `psb.py` output in time buckets |
| `cold2.sh TAG` | `sy/base`: release, pool down, `take` with the sampler, then the first install with the sampler. Logs in `~/logs/base/TAG.*` |
| `cold3.sh TAG` | as `cold2.sh` without the install, with `x86sim-aot` (boot upkeep) held by SIGSTOP until the take returns |
| `up.sh` | `sy/b`: take, install Counter, launch once |
| `lm.py RUNS` | `sy/b`: cold launches of Counter: process appears, `launch` returned, app CPU at 20 s |
| `pair-prep.sh` | `sy/b`: saves the patched and the stock translator to `~/sy/b/tmp/pair/{new,old}.so` and builds the stock translator's image next to the patched one |
| `pair.py RUNS TAG [rec]` | `sy/b`: cold launches with the stock and the patched translator alternating (the `.so` is exchanged before each launch); with `rec` each launch is recorded. Written, never run |
| `frames.mjs VIDEO...` | launch animation frames of recordings, as `scripts/bench-speed.ts` counts them (cwd: a simyard tree) |
| `last.mjs` | difference of the last frames of two recordings |
| `prof2.sh`, `ax.sh`, `ax2.sh`, `fresh2.sh`, `aot.mjs` | launch profile with `x86sim profile`, the accessibility-setting experiments, a fresh-boot launch check, `x86sim-aot` wrapper |

The apps: `~/apps/Counter.app` is `examples/Counter` built on devbox and copied over (the lab has no Swift
toolchain).

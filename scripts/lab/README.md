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

Added in the second round (sync elision, #30, first install):

| Script | What it does |
| --- | --- |
| `sync-pair.sh TAG MODE...` | `sy/base`: per mode (`stock` = `X86SIM_FSYNC=1`, `elide`), pool down, take, filter check on SpringBoard, two installs with installd's own preflight time |
| `sc.py SECONDS` | each second, every thread of the `sy/base` phones: threads in disk wait by system call, threads inside a sync call |
| `sct.py FILE FROM TO` | `sc.py` totals between two times |
| `build46.sh`, `test46.sh` | build and install `~/wt/base`'s patch set into `sy/base`; the Rust unit tests of patch 0046 (needs the home's cmake from `tools/debian`) |
| `verify46.sh` | live checks of 0046: re-clone after a marker from another host boot, screenshots with and without, strace of sync calls, the template |
| `inst-trace.sh TAG` | `sy/base`: take, then strace of installd during the first install |
| `pair3.sh`, `pair3.py` | `sy/b`: stock and fixed #30 translator alternating, then the off switch through `a64-penv` |
| `offsw.sh` | `sy/b`: five launches with `X86SIM_A64_DYLD_CONTAINS=0`, each with a tap and a screen read |
- pair4.py, run4.sh, go4.sh, prep5.sh, buildp30.sh: #30 final pairs (frame ring read directly, one monotonic clock, image check per launch, quiet window).
- test35.sh: unit tests of patch 0046 in a patched launcher source.
- build35.sh, q35.sh, live35.sh: build the reworked 0046 into sy/b, its unit tests, the live checks (stale marker, start, restart, take, killed repair).
- pair35.sh FROM TO, win35.sh: #35 pairs (opt-in off and on alternating: take, first and second install) in two quiet windows.
- fb35.sh, proof35.sh, chain.sh: the #35 fallback (6f23ea1) build, unit tests and live proofs (plain and overlay pool), then the last #35 pair and the #30 rerun.
- prep6.sh, run5.sh, pair5.py: #30 rerun: setup timed with the translator build, retranslation under the new key timed with the peak extra disk, both images pinned (inode and header block count checked per run), 12 pairs with the first side alternating, cold pairs marked.
- q.sh, proof36.sh, proof37.sh, chain2.sh: the quiet-window check before every heavy step; the fallback proofs with simyard pool rm; the chain to pair 5 and the #30 rerun.

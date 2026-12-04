# simyard: project guidelines

These are the standing rules for every agent working in this repo. They come from Doc's decisions; do not
relitigate them. If one turns out to be impossible, stop and say so in `docs/STATUS.md` with the evidence.

## Goal

Lightweight, headless, multi-instance iOS and iPadOS simulators on plain x86-64 Linux, made for coding agents.

Done means: on devbox, through T3 Code, an agent can compile a native iOS/iPadOS app on Linux, run it in a
simulator, drive it, and record the screen. No Mac involved at any point.

## Hard requirements

1. **No Mac in the product.** No macOS VM, no cloud Mac, no remote Mac, no Apple hardware. Linux first; Windows
   through WSL2 or a Linux VM is a later concern.
2. **Open source.** GPL-3.0-or-later, because we build on x86Sim's GPL pieces.
3. **Lightweight.** Many phones on one ordinary machine. A phone nobody is looking at uses about 0 CPU.
4. **Full visual fidelity.** Agents record the screen, and a recording must show what Apple's simulator would
   show. Reduce Motion, Reduce Transparency, dropped blur or animations, and anything else that changes what is
   on screen are NOT allowed as defaults or as hidden optimizations.
5. **30 fps is enough for v1** while recording or watching. Do not spend effort chasing 60.
6. **Latest iOS, betas included.** Default to the newest runtime Apple offers so developers can try features
   before they reach a stable release. The newest runtimes are arm64-only, so arm64 to x86-64 translation is part
   of the design. Older runtimes are a nice-to-have, never a reason to hold back the newest.
7. **Simple visibility.** One command (and one MCP tool, and `--json`) that shows which iOS versions exist at
   Apple, which are installed, which are running, and how many devices and processes each has. Sketch:

   ```
   $ simyard ls
   RUNTIME          STATE        DEVICES  PROCS  RAM
   iOS 27.3 beta 2  available    -        -      -
   iOS 27.2         running      3        212    4.1 GB
   iPadOS 27.2      installed    0        0      -
   iOS 26.4         available    -        -      -
   ```
8. **Agent first.** A small CLI plus an MCP server (about 15 tools, not 100): screen as text with element
   references, tap, type, swipe, scroll, install, launch, terminate, open URL, screenshot, record video, logs,
   device pool take/release, and the listing above. Actions return the screen that follows.
9. **T3 Code integration** on devbox (see below).
10. **Builds on Linux.** Native Swift, SwiftUI and Objective-C apps, including existing Xcode projects, built
    for the simulator on Linux. Reuse xtool or x86Sim's toolchain; do not write a build system.

## Where the lightness may come from

Allowed:

- **Frames on demand.** Nothing is drawn unless a screenshot, a recording or a live viewer asks for it.
  Recording runs at native fidelity, capped at 30 fps.
- **Translate once, share.** Ahead-of-time translation of the arm64 runtime, shared by every phone.
- **One read-only runtime per iOS version**, a thin copy-on-write layer per phone, KSM for identical pages.
- **Fewer background services**, but only ones proven to have no visible or behavioural effect on apps. Prove it
  with a before/after recording and note it in `docs/SERVICES.md`.
- **No hub UI or inspectors** in the default path.
- **Warm pools and snapshots** (for example checkpoint/restore of a booted phone) if they work.
- **Lower render scale** only as an explicit opt-in flag, never the default.

Record real numbers in `docs/BENCHMARKS.md`: RAM for the first phone and for each extra phone, CPU at rest, boot
time, frames per second while recording. First measure stock x86Sim on devbox as the baseline, then beat it.

## Prior art: read before writing code

Booting Apple's simulator runtime on Linux is already solved in the open. Reuse it, pin it, patch it. Do not
re-solve it.

- [x86Sim](https://github.com/x86sim/x86sim) (GPL-3): Darling + dynarmic + metal2vulkan. The base we build on.
  Read `docs/ARCHITECTURE.md`, `docs/METAL.md`, `docs/PARITY.md`. It moves fast (several releases a week), so pin
  versions and keep our changes as a small patch set or thin layer that survives upstream updates.
- [agent-sim](https://github.com/Developing-Gamer/agent-sim) (Apache-2): agent layer on x86Sim. Read
  `docs/BENCHMARKS.md` and `docs/KNOWN_ISSUES.md`. Note which of its savings rely on reduced effects: those are
  off the table for us.
- [xtool](https://github.com/xtool-org/xtool): builds and signs iOS apps on Linux.
- [isim](https://github.com/kolabs-dev/isim): clean-room reimplementation. Not our path (not real iOS), useful
  as a reference for Xcode project building on Linux.
- Darling, dynarmic, metal2vulkan: through x86Sim's forks.

When a fix belongs upstream, write it so it can be sent upstream. Ask Doc before opening issues or PRs on other
people's repos.

## Legal line

- Apple's runtimes, SDKs and Xcode are downloaded by the user's machine from Apple and are never committed,
  never put in releases, CI artifacts or container images. The Actions cache is acceptable; artifacts are not.
- State plainly in the README that Apple's license terms apply to the runtime the user downloads.

## devbox: the machine you are on

- Debian 13, 8 vCPU Ryzen 7 1700 (old, slow cores), about 10 GB RAM, no GPU (CPU drawing), `/dev/kvm` present.
- **Disk is tight: about 28 GB free.** Stock x86Sim wants 45 GB while unpacking. Stream the unpack, delete
  archives as you go, and never let free space drop under 8 GB. If the work cannot fit, stop and tell Doc; do
  not delete anything outside this project to make room.
- This is Doc's daily coding VM. Other projects, `~/actions-runner`, running services and databases are off
  limits. Do not touch Proxmox or any other machine.
- `sudo` works without a password. Use it only for apt packages and the sysctl or namespace settings the
  simulator needs. Write down each use in `docs/STATUS.md` before doing it.
- `/home/doc/code/t3code` is a checkout of upstream T3 Code. Read it to learn how the Device panel and
  `agent-device` discover and drive simulators. Never modify it or push to it.
- A Mac mini exists for reverse engineering only (for example recording what a stock simulator does). It is not
  reachable from here by default; ask Doc when you need something measured on it.

## T3 Code integration

Two layers, in this order:

1. **MCP server** registered with T3 Code on devbox (`t3_mcp_server_update`), so any thread can use simyard.
   Register it only when it works end to end.
2. **Device panel**, if feasible: answer the way T3 Code expects a simulator host to answer (likely a
   `simctl`-compatible surface and `agent-device`), so simyard phones show up there unchanged. If that needs a
   change inside T3 Code, write up the proposal for Doc; do not patch T3 Code.

## CI: free GitHub runners, useful from day one

Public repo, so standard runners are free. Keep them busy with things that matter, and keep PR feedback fast.

- **PR checks** (under 3 minutes): lint, typecheck, unit tests. Path filters, `concurrency` with
  cancel-in-progress, dependency caching.
- **runtime-watch** (daily schedule): read Apple's simulator catalogue, betas included, and publish
  `runtimes.json`. Open an issue when a new iOS runtime appears. `simyard ls` reads the same data. This is useful
  before any simyard build exists.
- **upstream-watch** (daily): new x86Sim, Darling, dynarmic or metal2vulkan releases open an issue or a
  pin-bump PR.
- **boot-smoke** (nightly and manual, not per PR): boot the newest runtime on a Linux runner, take a snapshot, a
  screenshot and a short recording, and write boot time, RAM and fps to the job summary so regressions show up
  over time. Runner disk and the 10 GB cache limit are tight: cache the prepared runtime compressed, free runner
  disk first. Verify current runner limits before designing around them.
- **sample-app**: build the sample SwiftUI app on Linux and run it in the smoke job.
- **release**: tagged builds publish simyard's own binaries.
- macOS runners may be used only to produce reference recordings for fidelity comparison. The product never
  depends on them.

## Code

- Simple first. YAGNI. No abstraction until the second use.
- Our own code (CLI, daemon, MCP server): TypeScript, strict, no `any`, pnpm, inferred types, ArkType or zod at
  the boundaries. Switch language only if the spike shows the control layer must live inside a native component.
  Patches to upstream components stay in upstream's language.
- Tests are focused: unit tests for logic, a few end-to-end tests that boot a phone. No smoke-test sprawl.
- Comments explain how a function or module is used. Keep them in sync with the code.
- Conventional commits (`feat(cli): ...`, `fix(runner): ...`). PR descriptions end with the model and harness
  that made the change.
- Any UI (a viewer page, for example): dark, true black background, white text, dense, no decorative chrome, no
  em dashes, no continuously repainting animations.

## Orchestration and models

The orchestrator thread runs on Claude Fable 5.2. It plans, reviews and integrates; it does not hand out work a
single agent finishes in one pass. Sub-agents run through `delegate_task` on other models, chosen per task so no
single subscription carries the load:

| Work                                                                               | Use                                                         |
| ---------------------------------------------------------------------------------- | ----------------------------------------------------------- |
| Hard systems work: Darling, translation, Metal, memory sharing, checkpoint/restore | GPT Sol or Claude Opus, high effort                         |
| Ordinary implementation: CLI, MCP server, daemon, tests                            | Claude Sonnet or a mid GPT/Gemini model, default effort     |
| Mechanical work: CI YAML, docs, searching code, version bumps                      | Claude Haiku, GPT Luna or a free OpenCode model, low effort |
| Review of risky changes                                                            | a different provider than the author                        |

Call `orchestrator_capabilities` once for the current list. Use the lowest effort that does the job, spread
work across providers, and raise the model only when a cheaper one has failed. When agents run in parallel, give
each its own worktree and state file ownership up front.

## Reporting

Keep `docs/STATUS.md` current: what works, what is being worked on, what is blocked, every sudo use, every
decision and the evidence for it. Doc reads that file, so keep it short and plain.

## Milestones

0. **Repo and CI skeleton.** PR checks, runtime-watch and upstream-watch live.
1. **Baseline.** Stock x86Sim booting the newest iOS runtime on devbox, within the disk budget. Numbers in
   `docs/BENCHMARKS.md`. Decide: thin layer over x86Sim releases, or our own slim runner built from its parts.
2. **Runner.** Headless phones, frames on demand, shared runtime, pool, `simyard ls`. Full fidelity verified
   against a reference recording.
3. **Agent interface.** CLI and MCP server, including recording.
4. **Builds.** Sample SwiftUI app and one real Xcode project compile on Linux and run in a simyard phone
   (iPhone and iPad).
5. **T3 Code.** MCP registered on devbox; Device panel if feasible. End-to-end demo recorded.

# simyard

Lightweight, headless iOS and iPadOS simulators on plain x86-64 Linux, made for coding agents. No Mac.

> **Status: early.** `simyard ls` works; phones are booted with x86Sim directly for now. Progress is tracked in [docs/STATUS.md](docs/STATUS.md).

## What it will do

- Run Apple's real simulator runtime on Linux, newest iOS first, betas included.
- Run many phones on one ordinary machine. A phone nobody is looking at costs about no CPU.
- Keep full visual fidelity, so a recording shows what Apple's simulator would show.
- Give agents a small CLI and MCP server: read the screen as text, tap, type, install, launch, screenshot,
  record, read logs.
- Show at a glance which iOS versions exist, which are installed, and what is running: `simyard ls`.
- Build native Swift, SwiftUI and Objective-C apps on Linux and run them.

## Usage

Needs Node 24 or newer and pnpm. Run `pnpm install`, then `bin/simyard` (or `pnpm link` to put `simyard` on your PATH).

```
$ simyard ls
RUNTIME          BUILD     STATE      DEVICES  PROCS  RAM
iOS 27.3 beta 2  24C5049d  available  -        -      -
iOS 27.2         24B8117   running    1        61     1.2 GB
iOS 26.5         23F77     available  -        -      -
iOS 18.6         22G86     available  -        -      -
```

One row per iOS runtime: `available` at Apple, `installed`, or `running` (at least one phone on it is booted).
DEVICES counts iPhones and iPads on that runtime; PROCS and RAM (summed PSS, GPU helper included) cover running
phones. By default it shows installed runtimes plus the newest beta and the newest releases; `--all` shows
every runtime Apple offers, `--json` prints the same data for scripts. Apple's list is read from this repo's
daily `runtimes.json` and cached for offline use. Files live under `SIMYARD_HOME` (default
`~/.local/share/simyard`).

## Built on

simyard stands on [x86Sim](https://github.com/x86sim/x86sim), which runs Apple's simulator runtimes on Linux
through [Darling](https://github.com/darlinghq/darling), [dynarmic](https://github.com/azahar-emu/dynarmic) and
[metal2vulkan](https://github.com/steelbrain/metal2vulkan). Ideas for the agent interface come from
[agent-sim](https://github.com/Developing-Gamer/agent-sim).

## Apple's software

simyard ships no Apple software. Simulator runtimes are downloaded from Apple onto your own machine and are
never redistributed. Apple's license terms apply to them; check that your use complies.

simyard is an independent project, not affiliated with or endorsed by Apple. iPhone, iPad, iOS, iPadOS and Xcode
are trademarks of Apple Inc.

## License

[GPL-3.0-or-later](LICENSE)

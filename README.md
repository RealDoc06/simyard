# simyard

Lightweight, headless iOS and iPadOS simulators on plain x86-64 Linux, made for coding agents. No Mac.

> **Status: day zero.** Nothing runs yet. Progress is tracked in [docs/STATUS.md](docs/STATUS.md).

## What it will do

- Run Apple's real simulator runtime on Linux, newest iOS first, betas included.
- Run many phones on one ordinary machine. A phone nobody is looking at costs about no CPU.
- Keep full visual fidelity, so a recording shows what Apple's simulator would show.
- Give agents a small CLI and MCP server: read the screen as text, tap, type, install, launch, screenshot,
  record, read logs.
- Show at a glance which iOS versions exist, which are installed, and what is running: `simyard ls`.
- Build native Swift, SwiftUI and Objective-C apps on Linux and run them.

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

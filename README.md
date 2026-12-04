# simyard

Lightweight, headless iOS and iPadOS simulators on plain x86-64 Linux, made for coding agents. No Mac.

> **Status: early.** `simyard ls` works; the CLI and stdio MCP server expose the pinned x86Sim device tools. Progress is tracked in [docs/STATUS.md](docs/STATUS.md).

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

### Lease a device

`simyard take` leases an iPhone 17 Pro on the newest installed runtime. The first call boots a pool template and a phone. Later calls reuse booted phones. Choose a runtime by version or build and a model by its x86Sim name, for example:

```sh
simyard take --runtime 24B8117 --model "iPad Pro 11-inch (M5)" --phone tablet
simyard screen --phone tablet
simyard release --phone tablet
```

The optional name is a lease alias. Device actions also accept an explicit x86Sim device name. With one lease, omit `--phone`. x86Sim leases expire after 30 minutes. Release returns the device to the warm pool with x86Sim's app reset. On devbox, `take` mounts the selected image with `scripts/runtime.sh mount BUILD` when that script is present. The baseline image also supports the original mount script.

### Read and interact

`screen` prints accessibility text with element refs. `tap --ref @e3` or `tap --x 25 --y 90` taps in screen points. Use `type --text "Hello"`, `swipe --direction left` (or `swipe --x1 201 --y1 600 --x2 201 --y2 200`), or `scroll --direction down --amount 1`. Each action returns the settled screen: simyard re-reads it for up to 30 s while the front app is still busy. While the keyboard is up, `scroll` and a directional `swipe` do not move the content behind it (an x86Sim issue); dismiss the keyboard first or swipe between points. Input needs Apple's simulator host components.

### Apps and logs

Use `install --path Example.app` (or an IPA), `launch --bundle com.apple.Preferences`, `open_url --url 'App-prefs:root=General'`, and `terminate --bundle com.apple.Preferences`. With CoreSimulatorBridge unavailable, Settings uses its URL scheme and termination stops the app's UIKit job with the guest's launchctl. `logs` lists job logs. `logs --bundle com.example.App --lines 50` reads recent app output.

### Build and run an app

`simyard build --path DIR` builds a project for the simulator on Linux and prints the `.app` path and bundle
ID. `--run` also installs it on the taken device, launches it and prints the screen that follows. A failed
build prints the compiler's error lines only. It wraps x86Sim's `dev build`, so the same projects work: a Swift
package with `xtool.yml`, an Xcode project or workspace (pick a scheme with `--scheme`), and the other kinds in
x86Sim's [BUILDING-APPS.md](https://github.com/x86sim/x86sim/blob/main/docs/BUILDING-APPS.md). The toolchain and
iOS SDK come from `x86sim dev setup`.

```sh
simyard take
simyard build --path examples/Counter --run
simyard tap --ref @e9
```

[examples/Counter](examples/Counter) is a small SwiftUI app for checking input: a counter button, a text field
that echoes what is typed, and a long list to scroll. Install takes one to two minutes on devbox; see
[BENCHMARKS.md](docs/BENCHMARKS.md).

### Screenshots, recordings and MCP

`screenshot --path screen.png` saves a native-size frame. `record_start --path session.mp4` starts a native-size H.264 recording at 30 fps. `record_stop` finalizes the file. The recorder ends automatically after five minutes. Release finalizes an outstanding recording.

Start an MCP stdio client with command `/absolute/path/to/bin/simyard` and argument `mcp`. The 17 tools match the CLI commands with a `simyard_` prefix. Screenshots return PNG image content. Use a client timeout of 45 minutes for first-time provisioning. CLI commands accept `--json` and `--help`.

### T3 Code Device panel

On the machine running the T3 Code server, start `simyard gateway` with FFmpeg
(`libx264`) on `PATH`. Set `SIMYARD_GATEWAY_TOKEN` or put a private token in
`~/.local/share/simyard/gateway.token` with mode 0600. The gateway listens on
`http://127.0.0.1:7381` and lists models and runtimes with an existing simyard
pool. Warm a pool with `simyard take`, then return the device with
`simyard release`. The gateway leases ready devices and waits up to 60 seconds
when the pool is busy.

Enable **Settings → Labs → Simlock device hosts (alpha)** and **Settings →
Devices → Use devices**. Under **Add source → Simlock pool**, use the loopback
URL, the gateway token, one concurrent lease and a 60-minute maximum lease.
Choose the same T3 Code environment where the gateway runs. **Return device
to the pool** ends the lease.

The stream uses the simulator's native pixels at up to 30 fps. The encoder
runs only while a viewer is connected. `SIMYARD_GATEWAY_PORT` changes the
loopback port, `SIMYARD_GATEWAY_RUNTIME` limits the catalogue to a version or
build, and `SIMYARD_GATEWAY_MAX_LEASES` raises the gateway's default one-device
limit. Agent-device supports snapshots, ref and coordinate taps, fill, app
uploads and opening apps by bundle ID. The live feed needs a WebCodecs-capable
browser context.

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

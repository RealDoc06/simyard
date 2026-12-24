# simyard

Lightweight, headless iOS and iPadOS simulators on plain x86-64 Linux, made for coding agents. No Mac.

simyard ships no Apple software. Apple's simulator runtimes, SDKs and Xcode are downloaded by your own machine
straight from Apple, Apple's license terms apply to them, and they are never redistributed. See
[Apple's software](#apples-software).

> **Status:** phones boot, agents drive them through the CLI or MCP server, and apps build on Linux. Progress is
> tracked in [docs/STATUS.md](docs/STATUS.md).

## What it does

- Runs Apple's real simulator runtime on Linux, newest iOS first, betas included.
- Runs several phones on one ordinary machine.
- Keeps full visual fidelity, so a recording shows what Apple's simulator would show.
- Gives agents a small CLI and MCP server: read the screen as text, tap, type, install, launch, screenshot,
  record, read logs.
- Shows at a glance which iOS versions exist, which are installed, and what is running: `simyard ls`.
- Builds native Swift, SwiftUI and Objective-C apps on Linux and runs them.

## Install

Needs x86-64 Linux with FUSE (`fusermount3`); tested on Debian 13. Also Node 24.2 or newer and pnpm. Disk: a
runtime takes about 9 GB plus up to about 6 GB of translation cache. It is unpacked while it downloads, so
an install needs no more room than the runtime itself, and installs stop rather than leave less than 9 GB
free. Xcode's SDK adds about 5 GB. Each phone is cloned from a template: a full copy (0.5 to 1.5 GB) on ext4,
about 0.1 GB where the phones are on XFS or btrfs (see [Phones that share blocks](#phones-that-share-blocks)).
Past the
system packages below, no sudo: everything goes under `SIMYARD_HOME` (default `~/.local/share/simyard`).

On a fresh Debian 13, as an admin once:

```sh
sudo apt-get install fuse3 build-essential git jq curl python3 zlib1g-dev libbz2-dev ffmpeg dbus-user-session
sudo loginctl enable-linger "$USER"   # phones and runtime mounts outlive the login session
```

`setup patches` builds x86Sim's launchers and needs a current Rust from [rustup](https://rustup.rs) (Debian's is
too old): `curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal`. It also builds x86Sim's translator
with clang and lld: `sudo apt-get install clang lld` (a versioned `clang-19 lld-19` works too), or the Swift
toolchain from `simyard setup toolchain`.

```sh
pnpm install
bin/simyard setup            # x86Sim, mount helpers, the newest iOS runtime, then a status report
bin/simyard setup patches    # simyard's x86Sim patches (launch images, services Apple's simulator runs)
bin/simyard setup xcode      # only to build apps or use tap/type/swipe: Apple sign-in, Xcode download
```

Several homes can share one machine (`SIMYARD_HOME=~/sy/b bin/simyard setup`), each with its own phones and
pools. Keep their paths short: x86Sim's socket paths are limited to 103 bytes.

`pnpm link` puts `simyard` on your PATH. Every step prints one line and is skipped when it is already done, so
running `setup` again is safe and quick.

| Command | What it does |
|---|---|
| `simyard setup` | Downloads the pinned [x86Sim](https://github.com/x86sim/x86sim) release AppImage (about 290 MB) and checks it against the release's `SHA256SUMS`; builds apfs-fuse and lzfse and unpacks fuse-overlayfs into `SIMYARD_HOME/tools` (`scripts/setup-tools.sh`; it names the system packages to ask an admin for if any are missing); installs the newest runtime; prints `setup status`. `setup x86sim` and `setup tools` run one step alone. |
| `simyard setup status [--json]` | What is ready and what is missing, each with the command that fixes it: x86Sim, mount helpers, runtimes, Apple's simulator input parts, the Apple ID session, Swift, xtool, the iOS SDK, Swift Build. |
| `simyard runtime install [BUILD\|VERSION\|latest]` | Downloads an iOS runtime from Apple (about 9 GB), decrypting and unpacking it as it arrives, and serves it from its read-only image (`scripts/runtime.sh`). An interrupted install starts over. `latest` is the newest Apple offers, betas included. The first `take` on a new runtime then needs about 12 minutes (code placement, ahead-of-time translation, first boot); later takes reuse that work. |
| `simyard runtime rm BUILD` | Removes a runtime, the pools of phones on it and the code translated for it (several GB). Refused while a phone on it runs or is leased, and when a folder it acts through is a symbolic link. |
| `simyard setup toolchain` | Swift, xtool, rcodesign, ipsw and the rest of x86Sim's app toolchain, under `SIMYARD_HOME/toolchain`. `setup xcode` runs it first. |
| `simyard setup xcode [VERSION]` | For a person at a terminal: asks for the Apple ID, the password (no echo) and the two-factor code, then downloads Xcode (default: the newest release matching the toolchain), checks Apple's signature, builds the iOS SDK, extracts Apple's simulator input parts and deletes the archive. Skipped when the SDK and input parts are in place and no VERSION is given. |

Notes on `setup xcode`:

- There is no MCP tool for it: agents never get your Apple ID. The password and code go from your terminal to
  x86Sim and to Apple only; they never appear in arguments, logs or files simyard writes. The session is kept
  in the Secret Service keyring when there is one, else in a 0600 file under `SIMYARD_HOME`.
- For a secret store: `--password-file FILE` reads the password from the file's first line; the Apple ID and the
  two-factor code are then read from stdin.
- xtool's own Apple sign-in is skipped on purpose. It goes through a third-party "anisette" service and is only
  needed for real iPhones, which simyard does not use.

### Phones that share blocks

x86Sim clones a phone from its pool's template. On a file system with reflinks (XFS, btrfs) the clone shares the
template's blocks and only what the phone changes takes space; on ext4 every phone is a full copy.
`simyard setup status` says which one applies to new phones in its `phones` row. Nothing else changes: same phones, same files.

On an ext4 machine an admin can give the phones an XFS volume kept in a file. Only phones cloned after that
share blocks. Stop all phones first. The mount hides the phones already in that folder, and they keep their disk
space underneath; to free it remove them before with `simyard runtime rm BUILD`, which also removes the runtime,
so run `simyard runtime install` again before the next `take`.

```sh
fallocate -l 32G ~/.local/share/simyard/phones.img
/usr/sbin/mkfs.xfs ~/.local/share/simyard/phones.img     # package xfsprogs
sudo mount -o loop ~/.local/share/simyard/phones.img ~/.local/share/simyard/x86sim/data/var
sudo chown "$USER": ~/.local/share/simyard/x86sim/data/var
```

Add the mount to `/etc/fstab` to keep it across restarts. `fallocate` reserves the space up front. A sparse file
(`truncate -s 32G`, mounted with `-o loop,discard`) takes space only as phones do, but then a full host disk
shows up inside the volume as stalled or failed writes instead of "disk full". Numbers in `docs/BENCHMARKS.md`,
"Disk: phones".

### List runtimes

```
$ simyard ls
RUNTIME          BUILD     STATE      DEVICES  PROCS  RAM
iOS 27.3 beta 2  24C5049d  installed  0        0      -
iOS 27.2         24B8117   running    1        61     1.2 GB
iOS 26.5         23F77     available  -        -      -
iOS 18.6         22G86     available  -        -      -
```

One row per iOS runtime: `available` at Apple, `installed`, or `running` (at least one phone on it is booted).
DEVICES counts iPhones and iPads on that runtime; PROCS and RAM (summed PSS, GPU helper included) cover running
phones. By default it shows installed runtimes plus the newest beta and the newest releases; `--all` shows
every runtime Apple offers, `--json` prints the same data for scripts. Apple's list is read from this repo's
daily `runtimes.json` and cached for offline use.

### Lease a device

`simyard take` leases an iPhone 17 Pro on the newest installed runtime. The first call boots a pool template and a phone. Later calls reuse booted phones. Choose a runtime by version or build and a model by its x86Sim name, for example:

```sh
simyard take --runtime 24B8117 --model "iPad Pro 11-inch (M5)" --phone tablet
simyard screen --phone tablet
simyard release --phone tablet
```

The optional name is a lease alias. Device actions also accept the x86Sim device name of a leased phone. With one lease, omit `--phone`. x86Sim leases expire 30 minutes after the take; actions do not renew them. An action on a phone whose lease ended (released, expired or reaped) is refused: take another. Release returns the device to the warm pool with x86Sim's app reset. x86Sim's own `pool down --force` drops leases, so use simyard's commands on a pool that is in use. `take` mounts the runtime's image when it is not mounted (after a reboot, for example). x86Sim's own commands (`x86sim pool up`) do not: after a reboot, run `scripts/runtime.sh mount BUILD` before calling x86Sim directly.

New default pools boot with Home Screen widgets and live wallpaper enabled. Existing templates have a widget-free layout,
so the first default `take` after upgrading prepares a fresh template. Set `SIMYARD_LEAN=1` for the CLI, MCP server, or
gateway to use pools without those two features and reuse existing templates. Start the gateway with the same setting
used to warm its pools.

A phone that is free in its pool takes no CPU. With simyard's patches (`simyard setup patches`) it is frozen 20
seconds after its release, and the next `take` thaws it with its memory and clocks as they were. A phone you
hold is not frozen: its apps, timers and downloads run on between your commands, as on Apple's simulator.

`X86SIM_IDLE_FREEZE=<seconds>` in the environment of the CLI, the MCP server or the gateway lets a held phone
sleep between actions too. It is frozen after that many seconds without a command, a recording or a viewer, and
the next command wakes it, about a second slower than on a phone that is awake. Its apps make no progress while
it sleeps, which Apple's simulator does not do to them, so this is off unless you set it. `X86SIM_IDLE_FREEZE=0`
freezes nothing, free phones included. A phone follows the last command that named it, so use one setting for
everything that drives it. `docs/SERVICES.md` says what a freeze changes.

### Read and interact

`screen` prints accessibility text with element refs. `tap --ref @e3` or `tap --x 25 --y 90` taps in screen points. Use `type --text "Hello"`, `swipe --direction left` (or `swipe --x1 201 --y1 600 --x2 201 --y2 200`), or `scroll --direction down --amount 1`. Each action returns the settled screen: simyard re-reads it for up to 30 s while the front app is still busy. A tap on a text field's ref returns once that field has the focus, which takes several seconds for the first keyboard after a boot; if it does not get the focus within the wait (8 s while the app answers, 30 s at most), the tap returns the screen as it is. While the software keyboard is up, `scroll` and a directional `swipe` drag inside the visible part above it (x86Sim's own gestures start on the keyboard there and move nothing). Input needs Apple's simulator host components.

### Apps and logs

Use `install --path Example.app` (or an IPA), `launch --bundle com.apple.Preferences`, `open_url --url 'App-prefs:root=General'`, and `terminate --bundle com.apple.Preferences`. With CoreSimulatorBridge unavailable, Settings uses its URL scheme and termination stops the app's UIKit job with the guest's launchctl. `logs` lists job logs. `logs --bundle com.example.App --lines 50` reads recent app output.

### Build and run an app

`simyard build --path DIR` builds a project for the simulator on Linux and prints the `.app` path and bundle
ID. `--run` also installs it on the taken device, launches it and prints the screen that follows. A failed
build prints the compiler's error lines only. It wraps x86Sim's `dev build`, so the same projects work: a Swift
package with `xtool.yml`, an Xcode project or workspace (pick a scheme with `--scheme`), and the other kinds in
x86Sim's [BUILDING-APPS.md](https://github.com/x86sim/x86sim/blob/main/docs/BUILDING-APPS.md). The toolchain and
iOS SDK come from `simyard setup xcode`. A toolchain an earlier x86Sim setup put in your home (`~/.local/bin/xtool`
and friends) is found there too.

```sh
simyard take
simyard build --path examples/Counter --run
simyard tap --ref @e9
```

A Rust app with a build script of its own around `cargo`, such as a Tauri app whose plugins have Swift packages,
gets the toolchain from `simyard rust-env`. It prints shell exports for `aarch64-apple-ios-sim`: the linker, the C
and C++ compiler for cc-rs, bindgen's arguments, `SDKROOT` and an `xcrun` on `PATH`. To link by hand, call
`$CC_aarch64_apple_ios_sim`. Set `IPHONEOS_DEPLOYMENT_TARGET` first for another minimum than iOS 17.0.

```sh
rustup target add aarch64-apple-ios-sim
exports=$(simyard rust-env)     # on its own line: eval "$(simyard rust-env)" would hide a failure from set -e
eval "$exports"
cargo build --target aarch64-apple-ios-sim
```

[examples/Counter](examples/Counter) is a small SwiftUI app for checking input: a counter button, a text field
that echoes what is typed, and a long list to scroll. Install takes one to two minutes on devbox; see
[BENCHMARKS.md](docs/BENCHMARKS.md).

### Screenshots, recordings and MCP

`screenshot --path screen.png` saves a native-size frame. `record_start --path session.mp4` starts a native-size H.264 recording at 30 fps. `record_stop` finalizes the file. The recorder ends automatically after five minutes, and within a few seconds of its lease ending (released, expired or reaped), so it never films the phone's next holder; `record_stop` still returns that file. Release finalizes an outstanding recording.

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

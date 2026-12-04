# Status

## Blocked / needs Doc
1. **Accept the Apple Developer Agreement (free, one minute).** The Apple ID sign-in on devbox works
   (2026-12-04, two-factor not asked again until 2027-01-03), but Apple refuses the Xcode download list:
   "You are not registered as an Apple Developer". Open https://developer.apple.com/account with the same
   Apple ID and accept the agreement. After that `x86sim account download-xcode 27.2` runs without a Mac.
   Until then phones boot and record but cannot be tapped or typed into, and there is no iOS SDK for builds.

Disk is no longer a blocker: 57 GB free on 2026-12-04.

Details behind item 1:
- Stock x86Sim has no touch or keyboard input without Apple's `SimulatorHID.framework` from Xcode.
  Apple's developer download requires an Apple ID sign-in. Doc reserved
  `~/.local/share/simyard/apple/Xcode_27.2.xip` or `XcodeSystemResources.pkg` in the same folder
  for a later run. The XIP is listed at 2,045,843,072 bytes. Apple's download endpoint redirected
  this host to an authorization page. [Apple release](https://developer.apple.com/news/releases/release-20261029a/)
  [XIP size listing](https://theapplewiki.com/wiki/Xcode)
- `x86sim-ctl xip applesim SOURCE` streams the package directly out of the XIP and writes zero
  bytes of intermediate `XcodeSystemResources.pkg`. It persists the CoreSimulator
  `Versions/A/Resources/Platforms/` subtree, plus `stamp.json` with metadata from CoreSimulator's
  `version.plist` and Xcode's `Contents/version.plist` when present. Its required relative paths
  on each platform are `Library/Frameworks/SimulatorHID.framework/{SimulatorHID,Info.plist}`,
  `usr/libexec/CoreSimulatorBridge`, and `Library/LaunchDaemons/com.apple.CoreSimulator.bridge.plist`.
  The output footprint requires a local Apple archive to measure.
  [Streaming reader](https://github.com/x86sim/x86sim/blob/v0.10.2/tools/launcher/core/src/xip.rs)
  [File selection](https://github.com/x86sim/x86sim/blob/v0.10.2/tools/launcher/core/src/applesim.rs)
- The 24B8117 DMG's full 7-Zip listing contains no SimulatorHID, CoreSimulatorBridge or
  XcodeSystemResources package. The stock extractor accepts an existing package or Xcode bundle.
  No public Apple download for those simulator host parts was found.
- `x86sim wait home` passed on devbox with input unavailable. The pool's source accepts the same
  health state when SpringBoard answers.

## Works
- PR checks (`ci`): lint, typecheck, unit tests on every PR and push to `main`.
- `src/catalogue.ts`: reads Apple's public simulator catalogue (no Apple ID) into a list of iOS runtimes, betas
  included. Checked against the live catalogue on 2026-12-04: 99 iOS runtimes, newest is iOS 27.3 beta 2 (24C5049d).
- `upstream-watch` (daily): compares the pins in `upstream.json` (x86Sim release, Darling, dynarmic and
  metal2vulkan fork heads) with upstream and keeps one rolling issue open while any pin is behind.
- `runtime-watch` (daily): publishes `runtimes.json` on the `data` branch and opens an issue per new iOS runtime.
- x86Sim v0.10.2 and the iOS 27.2 (24B8117) DMG are installed under `~/.local/share/simyard/`.
  A read-only APFS FUSE mount with a writable FUSE overlay exposes the runtime in the stock layout.
  The first headless, high-fidelity boot reached the iPhone 17 Pro home screen in 11 min 56 s.
- Milestone 1 measured cold and AOT boots, single and paired PSS, idle CPU, and native-size CPU
  recording. See [BENCHMARKS.md](BENCHMARKS.md).
- `simyard ls` (`--all`, `--json`): Apple's runtimes, installed ones, running ones with devices, processes, RAM.
- Agent interface (milestone 3): 16 commands, the same in the CLI and in `simyard mcp` (stdio): ls, take,
  release, screen, tap, type, swipe, scroll, install, launch, terminate, open_url, screenshot, record_start,
  record_stop, logs. Checked live on iPhone 17 Pro and iPad Pro 11-inch (iOS 27.2): take from a warm pool
  1.3 s, first take on a cold machine about 11 min (pool template plus first boot), Settings launch with the
  screen that follows 22 to 27 s, native-size PNG and 30 fps MP4.
  Rechecked on `main` after all merges: take from a pool that exists but is stopped (after a reboot) 60 s; one
  taken phone settles at about 1.6 GB.
  Not yet checked: tap, type, swipe, scroll and app install. They need Apple's parts from Xcode (see blocker).
- iOS 27.3 beta 2 (24C5049d), the newest runtime Apple offers, boots to the home screen on stock x86Sim
  v0.10.2 with placement and AOT generated locally: first boot 702 s, AOT boot 115 s, 1,109 MiB idle.
  `scripts/runtime.sh install|mount|unmount|rm BUILD` installs any iOS runtime straight from Apple.
- Swift 6.4.2 toolchain under `~/.local/share/simyard/x86sim/dev`.

## In progress
- Nothing is running. The app toolchain (Swift, xtool, Swift Build for Xcode projects) is installed; only the
  iOS SDK from Xcode is missing.
- Next, once Xcode is downloaded: input check, sample SwiftUI app and a real Xcode project (milestone 4).
- Later: make the cold take and the action round trip faster (each action starts x86Sim's own MCP server once).

## Notes
- **Disk.** Staged extraction and direct DMG mounting fit the 8 GB reserve. The largest pair
  of archive files took 16.61 GB. A plain extraction needs at least 26.50 GB alongside x86Sim
  and its helpers. The second baseline phone was deleted afterwards to regain margin: about 11 GB free.
- **Baseline numbers that matter** (devbox, CPU drawing, old cores): boot with AOT 128 s, first boot 12 min,
  1.19 GB per idle phone, 8% of one core at idle, 30 fps recording at native size. agent-sim's published
  12 to 30 s boots were on faster hosts. Boot time and idle CPU are the first things to attack; warm pools
  hide boot time.
- **boot-smoke, sample-app, release workflows** come with milestones 2 to 4: they need a phone that boots on a
  runner (14 GB disk class, 10 GB cache) and that depends on the compressed runtime image.
- **iPadOS.** Apple ships one iOS simulator runtime that serves both iPhone and iPad. There is no separate iPadOS
  download, so `simyard ls` will show one runtime row and count iPhone and iPad devices under it.
- **devbox.** 9.7 GiB RAM visible, ext4 without reflinks, 12 GB disk-backed swap, KSM off, user namespaces allowed.
- **Recording.** Debian FFmpeg advertises NVENC on this CPU-only host. Filtering the unavailable
  encoder from its capability output let stock x86Sim use libx264 at native resolution. LaunchServices
  opened Settings. Scrolling and keyboard input still need Apple's simulator parts.

- **Apple sign-in.** Automated with x86Sim's own `account login --password-file` and the code on stdin.
  The credentials go through T3 Code's private prompt, never through chat or the repo. The session is a 0600
  file under `~/.local/share/simyard/x86sim/xdg-config`. Apple ended the first web session within two hours;
  signing in again needs the password only (no code until 2027-01-03), so the password prompt comes once more
  right before the Xcode download.

- **Device panel (milestone 5), studied read-only on 2026-12-04.** A fake `xcrun simctl` cannot work: T3 Code's
  local host, its SSH host probe and the `agent-device` daemon each refuse anything that is not macOS, and the
  panel's video and input come from a macOS-only native addon. Two ways in:
  (a) no T3 Code change: T3 Code's alpha "Simlock" device host (Settings, Labs) talks to an HTTP gateway.
  simyard would implement that gateway: catalogue, leases, an agent-device compatible `/rpc`, an H.264 (AVCC)
  stream and a WebSocket for input. Feasible, sizeable, and tied to an alpha feature.
  (b) a small T3 Code change: a generic "HTTP device provider" host modelled on the Simlock one.
  The MCP server does not depend on either. Doc decides when milestone 5 starts; (a) is the default.

## Decisions
- 2026-12-04: build on x86Sim's pieces (GPL-3.0-or-later). Full fidelity, newest iOS incl. betas, 30 fps target.
- 2026-12-04: one package, no workspace, until a second package exists. Node runs the TypeScript directly (no
  build step). Biome for lint and format, Vitest for tests, ArkType at the boundaries.
- 2026-12-04: `runtimes.json` is published on a `data` branch, not in `main`, so the daily job never touches
  `main`'s history.
- 2026-12-04: `upstream-watch` opens an issue, not a pin-bump PR: the repo setting that lets Actions create PRs
  is off and an issue needs no setting change.

- 2026-12-04: **thin layer over pinned x86Sim releases**, not our own runner. Evidence in
  [BENCHMARKS.md](BENCHMARKS.md): stock already shares AOT code and the GPU helper, has a pool and trims idle
  memory. What simyard adds: the runtime served straight from Apple's 8.3 GB image (stock needs 26.5 GB), a
  small agent surface, `simyard ls`, T3 Code integration, and upstreamable patches for idle CPU and for not
  drawing when nobody watches.

## sudo log
- 2026-12-04: `sudo apt-get install -y libimobiledevice-dev libcurl4-openssl-dev python3-venv poppler-utils
  libheif-examples ninja-build`. Build dependencies of xtool and the app toolchain (x86Sim's `dev status` list).
  `usbmuxd` from that list was left out: it is a daemon for real iPhones and simyard does not need it.

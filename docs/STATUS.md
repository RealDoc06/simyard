# Status

## Blocked / needs Doc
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

## In progress
- None.

## Notes
- **Disk.** Staged extraction and direct DMG mounting fit the 8 GB reserve. The largest pair
  of archive files took 16.61 GB. A plain extraction needs at least 26.50 GB alongside x86Sim
  and its helpers. devbox had 9.97 GB free after stopping both phones and unmounting.
- **iOS 27.3 beta.** x86Sim v0.10.2 ships placement tables and training profiles for 27.0, 27.1 and 27.2 only.
  The baseline uses 27.2. Booting 27.3 beta 2 (requirement 6) is a follow-up once the baseline works.
- **boot-smoke, sample-app, release workflows** come with milestones 2 to 4: they need a phone that boots on a
  runner (14 GB disk class, 10 GB cache) and that depends on the compressed runtime image.
- **iPadOS.** Apple ships one iOS simulator runtime that serves both iPhone and iPad. There is no separate iPadOS
  download, so `simyard ls` will show one runtime row and count iPhone and iPad devices under it.
- **devbox.** 9.7 GiB RAM visible, ext4 without reflinks, 12 GB disk-backed swap, KSM off, user namespaces allowed.
- **Recording.** Debian FFmpeg advertises NVENC on this CPU-only host. Filtering the unavailable
  encoder from its capability output let stock x86Sim use libx264 at native resolution. LaunchServices
  opened Settings. Scrolling and keyboard input still need Apple's simulator parts.

## Decisions
- 2026-12-04: build on x86Sim's pieces (GPL-3.0-or-later). Full fidelity, newest iOS incl. betas, 30 fps target.
- 2026-12-04: one package, no workspace, until a second package exists. Node runs the TypeScript directly (no
  build step). Biome for lint and format, Vitest for tests, ArkType at the boundaries.
- 2026-12-04: `runtimes.json` is published on a `data` branch, not in `main`, so the daily job never touches
  `main`'s history.
- 2026-12-04: `upstream-watch` opens an issue, not a pin-bump PR: the repo setting that lets Actions create PRs
  is off and an issue needs no setting change.

## sudo log
- none

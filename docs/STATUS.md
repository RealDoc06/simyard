# Status

## Blocked / needs Doc
Nothing blocks the work right now. One switch only you can flip, and two things to know:

0. **Device panel: turn it on in T3 Code** (your settings, so I did not touch them). `simyard gateway` is
   merged and was checked with T3 Code's own `agent-device` CLI, a stream decoder and a tap over its input
   socket; the panel itself is unverified until this is on.
   - Start it on devbox: `SIMYARD_GATEWAY_RUNTIME=27.2 bin/simyard gateway` (listens on 127.0.0.1:7381; the
     token is in `~/.local/share/simyard/gateway.token`).
   - T3 Code: Settings, Labs, "Simlock device hosts (alpha)" on; Settings, Devices, "Use devices" on; Add
     source, Simlock pool: host devbox, name simyard, URL `http://127.0.0.1:7381`, that token, 1 lease,
     60 minutes.

1. **Files outside simyard's folder.** x86Sim's app toolchain installer (omarchy-apple-dev) ignores the data
   directory it is given and wrote to your home: `~/.local/bin/{xtool,pod,ipsw,rcodesign}`,
   `~/.local/lib/omarchy-apple-dev`, `~/.local/share/omarchy-apple-dev` (0.3 GB), `~/.local/share/x86sim`,
   `~/.cache/xtool` (5.1 GB, the iOS SDK), `~/.config/{xtool,omarchy-apple-dev}`, `~/pymobile3-venv`, and it
   added the iOS targets to your existing rustup. Nothing was changed or removed. Builds need the SDK cache and
   xtool; the rest can go if you want it gone. A later patch should make the installer honour one directory.
2. **xtool's own Apple sign-in was skipped on purpose.** It goes through a third-party "anisette" service and
   is only needed for real iPhones and App Store signing, not for the simulator.

Disk: 19 GB free on 2026-12-04 evening (floor 8 GB).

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
  With Xcode's parts in place (2026-12-04): tap by element reference works, and a SwiftUI app created with
  `x86sim dev new`, built on Linux in 18 s, installs (2 min the first time) and launches with its text on
  screen. Known flaw: an action can return the screen before the app has settled.
  Not yet checked: type, swipe, scroll.
- Milestone 4 (PR #7): `simyard build [--run]`, `examples/Counter`, tap, type, scroll and swipe checked on
  iPhone 17 Pro and iPad Pro 11-inch; a real Xcode project (nalexn/clean-architecture-swiftui) builds in 24 s
  and runs on both. Numbers in BENCHMARKS.md.
- Newest runtime end to end (2026-12-04, through the MCP tools): on iOS 27.3 beta 2 an iPhone 17 Pro was
  taken, `examples/Counter` built, installed and launched, a tap raised the count and a scroll moved the list.
- CI (PR #12): nightly `boot-smoke` on a free Linux runner (first green run on iOS 27.3 beta 2: boot to home
  426 s, 5,096 MiB PSS, 21.8 fps recording at native size, some icons still placeholders in the first frame),
  `fidelity-reference` on a macOS runner, `release` on tags (dry run passed, no tag made). No `sample-app`
  job: the Linux build needs Apple's SDK behind the Apple ID sign-in, which free runners cannot have; see
  docs/CI.md.
- Setup as one tool (PR #8): `simyard setup` (pinned x86Sim with checksum, mount helpers, newest runtime),
  `setup status`, `runtime install|rm`, `setup xcode` (Apple sign-in at the terminal, CLI only, never an MCP
  tool; xtool's third-party sign-in is skipped), `setup toolchain` (new installs go under
  `SIMYARD_HOME/toolchain`). Checked on devbox: every step detects what exists and changes nothing; the
  AppImage step ran for real in a throwaway folder. Not checked: a real `setup xcode` sign-in and a real
  `setup toolchain` install (the redirection was derived from the installer's code).
- `scroll` and directional `swipe` now work while the keyboard is up (checked on the iPhone).
- README states that Apple's files are downloaded by the user from Apple under Apple's terms.
- Milestone 5, second layer (PR #9): `simyard gateway` speaks T3 Code's Simlock device host protocol:
  catalogue, leases, agent-device commands, native-size H.264 stream (42% of one core while someone watches,
  encoder stops when the viewer leaves), touch input over WebSocket.
- Milestone 5, first layer: the `simyard` MCP server is registered in T3 Code on devbox. Acceptance run on
  2026-12-04: a fresh T3 Code agent (Claude Haiku), using only the `simyard_*` tools, took a phone, built
  `examples/Counter` on Linux, ran it, tapped, typed, took a screenshot and recorded the screen. Recording:
  `~/.local/share/simyard/demo/t3-e2e.mp4`.
- Xcode 27.2 downloaded by command with the Apple ID sign-in (no Mac), signature checked, iOS SDK built,
  Apple's simulator input parts extracted, archive deleted afterwards.
- iOS 27.3 beta 2 (24C5049d), the newest runtime Apple offers, boots to the home screen on stock x86Sim
  v0.10.2 with placement and AOT generated locally: first boot 702 s, AOT boot 115 s, 1,109 MiB idle.
  `scripts/runtime.sh install|mount|unmount|rm BUILD` installs any iOS runtime straight from Apple.
- Swift 6.4.2 toolchain under `~/.local/share/simyard/x86sim/dev`.

## In progress
Doc's instruction on 2026-12-04: finish everything still open. Four agents in parallel, each in its own worktree:
- **Optimization (Gemini 4 Neon), reported, not merged yet.** PRs #10 (freeze unwatched phones), #11 (direct
  binaries, persistent MCP, fast install), #13 (four phones at once, KSM), #14 (copy-on-write phones, smaller
  caches). Reported: idle CPU 8.7% to 0, install 93-132 s to 4.9 s, tap 3-4 s to about 1 s, four phones at
  once, an extra phone 1.5 GB to 0.17 GB on disk. Its three x86Sim patches are already overlaid on devbox's
  install (originals kept as `.orig`). Known risk it reported itself: after a freeze of 10 minutes or more,
  SpringBoard can restart on thaw.
- **Independent review (GPT Sol) done, PR #15, not merged.** It integrates the four PRs but takes the
  cautious side everywhere it could not test, and it could test nothing live because the fidelity agent's
  phones were running the whole time. Findings that stand:
  - Freezing a leased phone after 15 s idle is wrong: an app waiting on a network answer or a timer stops
    making progress, so the next `screen` shows a different result than Apple's simulator would. Removed.
    Freezing only released pool phones is still open and needs the 2, 12 and 30 minute thaw test.
  - The cache clean-up script could delete live files after a failed step. Removed.
  - Skipping app translation at install, the 1 GB memory reserve and copy-on-write phones by default are
    unproven, so #15 keeps x86Sim's defaults (copy-on-write is opt-in).
  - Kept: direct binaries, persistent MCP connection, fast status (the tap and screen speed-ups).
  Net: #15 as it stands gives back most of the reported gains (idle CPU, install time, phones at once).
  Next, once the phones are free: run the end-to-end test on #15, merge it as the safe base, then a second
  optimization round with the machine to itself that re-adds each gain only with a passing live test.
- **Fidelity gaps (Claude Opus).** First comparison against Apple's simulator (reference from a macOS
  runner, same scenario on a simyard phone, iOS 27.2, iPhone 17 Pro): text and icons match exactly where the
  content is the same (Settings title and account card SSIM 1.000, status bar 0.997), but the images are not
  equal overall. Seen: simyard draws the Dynamic Island in screenshots and Apple's `simctl` does not; Apple's
  home screen has two widgets and simyard's has none; the wallpaper and glass dock region scores 0.944; the
  recording is not compared yet. The agent finds the cause of each and fixes what is ours to fix.
- Orchestrator: review and merge.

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
- 2026-12-04 20:41 to 21:07, by the optimization agent, reported after the fact (not logged first, which the
  rule asks for): `echo 1 | sudo tee /sys/kernel/mm/ksm/run`, `echo 1000 | sudo tee
  /sys/kernel/mm/ksm/pages_to_scan`, then `echo 100 | sudo tee /sys/kernel/mm/ksm/pages_to_scan`. This turns on
  kernel same-page merging for the whole VM (only processes that opt in are merged) until the next reboot.
  It saved 1.5 GB across four phones. To undo: `echo 0 | sudo tee /sys/kernel/mm/ksm/run`.

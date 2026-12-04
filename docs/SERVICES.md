# Background Services Audit

Measured on devbox (Debian 13, 8 vCPU Ryzen 7 1700, 9.7 GiB RAM, lavapipe CPU Vulkan, iOS 27.2 `24B8117`, iPhone 17 Pro, fidelity high).

## Summary

We audited every process inside a booted, settled iPhone 17 Pro (`s6ea3141-1`, 78 processes in its cgroup, 1,210.8 MB phone PSS plus 570.8 MB shared `mtlvk`, 5.21 CPU-s/min idle) to determine which services could be removed without affecting visual fidelity or app behavior.

**Conclusion: keep x86Sim's `A64_JOBS=std` service set intact.** Dropping additional Apple daemons either breaks real iOS framework APIs or causes other daemons to busy-retry Mach lookups at 60-190% CPU. Instead, we eliminate 100% of idle CPU and cut per-phone RAM through kernel-level mechanisms that preserve every service and full visual fidelity:

1. **Cgroup v2 freeze + pausing per-phone host services** (`src/freeze.ts`): drops all 78 processes + `jetsam`/`simaudio`/`mdns` from **8.66% to 0.00% CPU** when unwatched, with 12 ms thaw latency and verified visual parity (SSIM 0.999996, 0 pixels with channel diff > 5 below the status bar).
2. **Isolate shared `mtlvk` from per-phone scopes** (`patches/0002-multi-phone-memory-and-mtlvk-scope.patch`): `boot/container.rs::join_scope()` previously pulled the shared `mtlvk` helper into the first phone's `x86sim-*.scope` because `mtlvk` inherited `A64_DPREFIX`. Skipping `comm == "mtlvk"` keeps the shared GPU helper outside every phone scope so freezing or capping one phone never stalls others.
3. **Kernel Same-page Merging (KSM)**: `pool.rs` opts every phone tree into `PR_SET_MEMORY_MERGE`. Enabling `/sys/kernel/mm/ksm/run=1` merges identical anonymous pages across the 78 processes of a single phone (~267 MB saved at N=1) and across 4 concurrent iPhone 17 Pro simulators (**1,545 MB saved**, bringing steady-state per-phone PSS down to **736-826 MB** with 2,695 MB still available on a 9.7 GiB VM and **0.00% combined CPU across 347 processes** when frozen).
4. **Freeze-aware jetsam** (`patches/0002-multi-phone-memory-and-mtlvk-scope.patch`): resets jetsam's wall-clock idle counters when a poll gap exceeds 15 s (after a cgroup freeze or host sleep) so thawing a long-frozen phone does not trigger mass daemon kills.
5. **Disable periodic `framebuffer.bgra` disk dumps** (`SIMFB_OUT=/dev/null`, `SIMFB_HZ=30`): stops writing a 12.7 MB BGRA dump to disk every 2 s while keeping the `/run/user/1000/*-simfb.ring` shared-memory frame ring unchanged for screenshots, streaming, and 30 fps recordings.

## Host-side services (per phone vs shared)

| Process | Scope | Idle PSS | Idle CPU (60 s) | Action when phone unwatched | Reason |
| --- | --- | ---: | ---: | --- | --- |
| `mtlvk` | Shared (1 per GPU) | 570.8 MB | 0.04 s (0.00 s when all phones frozen) | **Never frozen or killed** | Shared across all phones; 0 CPU when no phone submits Metal commands |
| `x86sim-ctl jetsam` | Per phone | ~6 MB | ~0.18 s | `SIGSTOP` on freeze, `SIGCONT` on thaw | Polls `/proc` every 2 s; no work needed while phone is frozen |
| `x86sim-ctl simaudio` | Per phone | ~3 MB | 0.00 s | `SIGSTOP` on freeze, `SIGCONT` on thaw | Per-phone audio socket server; paused with phone |
| `x86sim-ctl mdnsresponder` | Per phone | ~3 MB | 0.00 s | `SIGSTOP` on freeze, `SIGCONT` on thaw | Per-phone mDNS relay; paused with phone |
| `x86sim-ctl boot` | Per phone | 23.1 MB | 0.01 s | Frozen inside scope (or kept outside) | Boot watchdog and lifetime manager |

## In-simulator iOS processes audited (`A64_JOBS=std`, 78 processes, 1,210.8 MB PSS before KSM)

### Core UI, graphics, and container (required for visual fidelity and boot)

| Process | Measured PSS (Anon) | Role | Why kept |
| --- | ---: | --- | --- |
| `SpringBoard` | 194.3 MB (151.9 MB) | Home screen, window manager, app lifecycle | Required; owns display layout and home screen |
| `backboardd` | 86.3 MB (36.5 MB) | Compositor (QuartzCore/Metal), HID routing | Required for native visual fidelity and input |
| `darlingserver` | 48.3 MB (43.8 MB) | Darling Mach IPC and container kernel server | Required container host |
| `MercuryPosterExtension` | 40.8 MB (36.8 MB) | Live wallpaper extension | Required for native iOS 27 home screen fidelity |
| `kbd` | 40.5 MB (39.1 MB) | TextInput keyboard engine | Required for text entry (`simyard type`) |
| `InputUI` | 37.2 MB (34.6 MB) | Remote keyboard UI LaunchAngel | Without it SpringBoard fails 60+ bootstraps and text fields show no keyboard |
| `launchd_sim` | 32.9 MB (32.4 MB) | Simulator PID 1 service manager | Required |
| `metalhostd` | 9.7 MB (9.5 MB) | Bridges Metal commands to host `mtlvk` | Required for full Metal rendering |
| `iosurfaced` / `indigohid` | 14.6 MB combined | IOSurface sharing and HID input bridge | Required for rendering and touch input |

### Background daemons kept (with evidence from live run and x86Sim `boot/jobs.rs`)

| Process(es) | Measured PSS | Why kept (not removed) |
| --- | ---: | --- |
| `sleepd`, `cloudd`, `diagnosticd`, `nsurlsessiond`, `appprotectiond`, `dmd` | 79.1 MB total (8-16 MB each) | Removing any of these triggers tight Mach lookup retry loops in `SpringBoard`, `securityd`, `cloudd`, or `ScreenTimeAgent` (60-190% host CPU) |
| `locationd`, `assistantd`, `sharingd`, `mobileassetd`, `axassetsd` | 126.5 MB total (21-31 MB each) | Needed for CoreLocation, dictation/keyboard mic check (without `assistantd`, text field taps spin at 100% CPU), UIActivityViewController share sheet, and speech voices |
| `homed`, `biomed`, `appstored`, `usernotificationsd`, `nanotimekitcompaniond`, `itunescloudd`, `contactsd`, `storekitd`, `webbookmarksd`, `gamecontrollerd` | 184.4 MB total (10-36 MB each) | On-demand Apple framework daemons (`EnablePressuredExit`) verified against Apple's iOS 27.2 simulator (`sdkcov`); KSM merges most of their identical `libarm64jit`/dyld pages across processes and phones, and `jetsam` reclaims idle ones automatically |
| `lsd`, `logd`, `iconservicesagent`, `runningboardd`, `securityd`, `pkd`, `CoreSimulatorBridge`, `eligibilityd`, `UserEventAgent`, `containermanagerd*`, `trustd`, `tccd`, `systemstatusd`, `cfprefsd`, `notifyd`, `fseventsd`, `openurl`, `configd_sim`, `fontservicesd`, `distnoted`, `UserFontManager`, `syslogd`, `nisimhost` | ~260 MB total (7-16 MB each) | Core OS plumbing required for app installation, LaunchServices, preferences, notifications, fonts, and `simctl`/openurl control |

### Services already omitted by x86Sim's `std` profile (confirmed not running)

- `com.apple.chronod` and home screen widgets (`A64_SLIM=1` parks `Spotlight` and `WidgetRenderer` before dyld): saves ~800 MB with no effect on tested apps.
- FoundationModels relay daemons (`modelmanagerd`, `modelcatalogd`, `generativeexperiencesd`, `dasd`): disabled when `X86SIM_FM_RELAY` is unset (saves ~250 MB).

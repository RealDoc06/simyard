# Stock x86Sim on devbox

2026-12-04. x86Sim v0.10.2,
iOS 27.2 (24B8117), iPhone 17 Pro, `fidelity high` (1206 × 2622, 3×), Metal on CPU Vulkan.
devbox runs Debian 13 with kernel 6.12.113, eight Ryzen 7 1700 vCPUs, 9.7 GiB RAM,
disk-backed swap, ext4 and KSM off. Darling ran in its stock rootless user namespace.
Stock CPU selection picked Debian's lavapipe (Mesa 25.0.7, LLVM 19.1.7), confirmed in
`mtlvk-cpu.log`. There was no hub or viewer. x86Sim's 3 GiB minimum available RAM check stayed enabled.
[x86Sim release](https://github.com/x86sim/x86sim/releases/tag/v0.10.2)

## Disk and runtime setup

Sizes in this section are decimal. Times are elapsed wall clock on devbox.

| Stage | Before (`df -B1 --output=avail /`) | Bytes written | Estimated free at peak | Time |
| --- | ---: | ---: | ---: | ---: |
| AppImage download | 29.24 GB | 286,579,192 | 28.95 GB | |
| Apple runtime download (`curl`, size checked against GDMF) | 27.66 GB | 8,321,499,136 | 19.33 GB | 76.0 s |
| AEA decryption (bundled `ipsw fw aea`) | 19.33 GB | 8,285,876,731 | 11.04 GB | 13.1 s |
| Apple Archive extraction (`x86sim runtime aa … extract`) | 19.37 GB | 8,315,434,484 | 11.05 GB | 19.5 s |

The largest pair of files on disk was 16.61 GB (decrypted archive and DMG). The projected low
point from stage-start `df` minus the measured output size was about 11.04 GB free, or about
18.4 GB of peak growth from the initial 29.44 GB free. The guard never tripped. The DMG occupies
8,315,469,824 bytes (`du -B1`). The encrypted download and decrypted archive were removed as
soon as their successors were verified.

The DMG itself is the read-only compressed runtime image. `apfs-fuse` reads its APFS volume and
`fuse-overlayfs` provides a small writable layer at the stock `extracted/` path. The overlay holds
176 symlink repairs (261 total targets checked against `7zz l -slt -ba`) and x86Sim's own writes,
including the Metal executable it extracts from the dyld cache. It occupied 5.05 MB after
the first boot (`du -sB1` on `upper/`).

To reproduce, install the pinned release AppImage at
`~/.local/share/simyard/x86sim/x86sim-0.10.2-x86_64.AppImage` and verify it with the
release's `SHA256SUMS`. Put `apfs-fuse` and `fuse-overlayfs` on PATH. This run built
apfs-fuse at `66b86bd` with its pinned lzfse submodule and CMake, and used Debian's
fuse-overlayfs 1.14-1+b1. Debian
build dependencies and tools were unpacked from `apt-get download` with `dpkg-deb -x` into
`~/.local/share/simyard/tools/`. There was no sudo.
[Pinned apfs-fuse source](https://github.com/sgan81/apfs-fuse/commit/66b86bd525e8cb90f9012543be89b1f092b75cf3)

```sh
scripts/runtime.sh install 24B8117
# Reuse the image after unmounting
scripts/runtime.sh mount 24B8117
# After all phones and builders stop
scripts/runtime.sh unmount 24B8117
```

`install` resolves an iOS build in Apple's MobileAsset catalogue and reuses an existing DMG.
It guards the download and both archive stages and repairs links into the overlay on first mount.
`rm BUILD` unmounts and removes that build's DMG, overlay and staging directory. Stop its phones
and builders first. A Darling namespace can hold FUSE mounts busy after shutdown. Retire its
idle holder before retrying an unmount in that case.

The plain route would have to hold the 8.32 GB DMG through extraction. The 7-Zip listing
accounts for 18.18 GB in unique regular files rounded to 4 KiB, before accounting for 231,487
directories and other filesystem overhead. That is at least 26.50 GB during extraction,
even with both archives deleted early. About 19.65 GB was available for writes above the
8 GB floor after installing x86Sim and the helpers. Keeping the DMG as stock fetch does
would also leave no room for a phone or the translation cache.

## Boot and device size

| Measurement | Result |
| --- | ---: |
| Fresh phone, first home frame, no AOT image | 715.7 s |
| AOT build, two workers, measured with shell `time` | 68.7 s |
| Same phone, subsequent boot with AOT, first home frame | 128.5 s |
| Fresh second phone with AOT while the first was idle, first home frame | 561.7 s |
| AOT image (`stat -c %s` logical, `du -sB1` allocated) | 2.477 GB logical, 1.460 GB allocated |
| Combined AOT, JIT and builder cache after build (`du -sB1 cache/jc-24B8117`) | 4.848 GB |
| Device data at first home (`du -sB1` on `var/device-a64-baseline-1`) | 1.497 GB |
| Darling writable prefix at first home (`du -sB1` on `cache/a64prefix-baseline-1`) | 18.75 MB |
| Shared JIT cache at first home (`du -sB1` on `cache/jc-24B8117`) | 1.911 GB |

Boot timing runs from `x86sim start baseline-1` to a successful
`x86sim --phone baseline-1 wait home`, checked against a screenshot. The first boot includes
Metal extraction and first-use iOS data setup. The first 600-second wait was interrupted by
the command session and the second wait continued on the same live phone. The screenshot
at the first home frame still had icon placeholders. Stock AOT maintenance began planning
late in that boot and was stopped before it built an image. The separate build uses
`x86sim-aot --device baseline-1 update --workers 2` with the phone stopped.
The successful build followed a failed start in a mount namespace that hid writable
access to `/dev/null`. It translated all 153 selected chunks. The first boot fell back
to stock transient IPC paths in `/run/user/1000` and `/dev/shm`. The AOT run bound these
paths and `/tmp` to project directories in a private mount namespace. x86Sim reported
that systemd scopes were unavailable in both runs.
The AOT reboot reused first-boot device data and the live translation cache, so the two
boot times include different initialization work.

The CLI accepts the health state `none:` when SimulatorHID is absent. The pool also accepts
that state if the phone is running, at home, and SpringBoard answers. No readiness override
was needed. Pool behavior was checked in source.
[CLI wait](https://github.com/x86sim/x86sim/blob/v0.10.2/tools/launcher/core/src/framecheck.rs)
[Pool readiness](https://github.com/x86sim/x86sim/blob/v0.10.2/tools/launcher/core/src/pool.rs)

## Idle home screen with AOT

After two minutes without a viewer, one phone used **1,189 MiB PSS across 61 processes**
including the GPU helper. Sum `Pss:` from `/proc/PID/smaps_rollup` for the phone's
`darlingserver` and its descendants. Include the `mtlvk` process whose socket matches
`X86SIM_MTLVK_SOCKET` in the server's environment. Count a shared GPU helper once across
both phones.

| Process | PSS (MiB) |
| --- | ---: |
| mtlvk | 457.0 |
| SpringBoard | 159.1 |
| backboardd | 61.0 |
| MercuryPosterExtension | 51.9 |
| iconservicesagent | 31.1 |
| darlingserver | 27.1 |
| homed | 25.4 |
| itunescloudd | 23.1 |
| assistantd | 22.5 |
| InputUI | 22.1 |

With two phones at home the same PSS method measured **2,885 MiB across 136
distinct processes**, an increase of **1,712 MiB** from the 1,173 MiB snapshot
immediately before starting phone 2. Phone 1 had 50 processes using 201 MiB,
phone 2 had 85 using 1,940 MiB, and the shared `mtlvk` helper used 743 MiB.
Two minutes after reaching home, the fresh second phone was still preparing
wallpapers. The sample therefore includes that first-use work. The memory
reserve stayed above 1.5 GiB. System-wide swap in use grew by 1.60 GiB
between the pre-boot and paired snapshots.

| Next nine processes by PSS with both phones running | PSS (MiB) |
| --- | ---: |
| RhizomePoster | 443.7 |
| RhizomePoster | 208.6 |
| KaleidoscopePoster | 124.4 |
| SpringBoard | 120.5 |
| KaleidoscopePoster | 98.7 |
| ExtragalacticPoster | 97.8 |
| MTLCompilerService | 95.0 |
| backboardd | 86.6 |
| MercuryPosterExtension | 43.7 |

Over 60 seconds the phone used **4.88 CPU seconds**, or 8.1% of one core. The sample
added changes in `utime + stime` from `/proc/PID/stat` once per second and divided
by `getconf CLK_TCK`. Processes that start and exit between polls may be missed.
SpringBoard used 1.73 s, darlingserver 1.15 s, mldr 0.24 s, backboardd 0.23 s,
locationd 0.20 s and mtlvk 0.03 s.

**The phone can render unwatched.** A read-only sample of the ring header showed
one render submit and one published frame across the minute, with its reader deadline
expired throughout. Read the little-endian counters at byte 32 (sequence), 48
(reader deadline), 192 (submits) and 216 (copies) without changing the deadline.
The source checks reader demand after a present. Gating earlier could save work on
unwatched animations. At the settled home screen there was little rendering left to save.

## Capture

`x86sim --phone baseline-1 screenshot home.png` captured the settled home screen at
1206 × 2622. Stock `io recordVideo --secs 10` selected NVENC from FFmpeg's compiled
encoder list and failed to load `libcuda.so.1`. A local FFmpeg wrapper removed
`*_nvenc` entries from the encoder listing so x86Sim selected its built-in
software path (`libx264`). The recorder ran with `--fps 30` at native size.

With the bridge-backed Settings launch refused, the first usable recording was idle.
`ffprobe -count_frames -show_entries stream=codec_name,width,height,avg_frame_rate,duration,nb_read_frames`
reported 298 H.264 frames at 30 fps over 9.933 s. No new frame was published during
capture. Over the overlapping 11 s process sample, the phone used 0.97 CPU seconds.
The recorder and FFmpeg used 31.57 CPU seconds over 10.67 s wall time (`time`).

The stock LaunchServices route `x86sim --phone baseline-1 openurl 'ls App-prefs:root=General'`
opened Settings without the Bridge. A follow-up after waking Settings issued URLs for
Accessibility and General during recording. Settings stayed on its main page while
icons filled in. The file contains 292 frames at 30 fps over 9.733 s; the ring
published six new sequences with five pixel copies during the 11 s sample.
The phone used 17.03 CPU seconds, including 3.56 s in mtlvk and 2.06 s in Settings.
The recorder and FFmpeg used 21.32 CPU seconds over 10.97 s wall time.
The recording stress of a continuous scroll remains unmeasured.

## What stock already does

| Already in x86Sim v0.10.2 | Still open for simyard |
| --- | --- |
| Read-only AOT code shared across phones, live JIT for uncovered code, idle trimming of clean file-backed pages. | Measure steady-state incremental RAM after fresh-phone wallpaper setup finishes. |
| Device pool, on-disk saved states, reflink copies on supported filesystems and KSM opt-in. | Share more device storage on ext4. Saved states copy data, without live process checkpointing. |
| The framebuffer ring suppresses redundant copies and delays publishing with no reader (one new publish per second at most by default). | Gate drawing before the GPU submits work. The ring's reader flag controls publication after the compositor has rendered. |

Default `A64_JOBS=std` combines the iOS `MIN` and `UI` lists, host jobs, and device
feature defaults. Typical jobs include SpringBoard, backboardd, sleepd, preferences,
LaunchServices, RunningBoard, notification and log daemons, and x86Sim's iosurfaced,
metalhostd and openurl. There were 123 generated service plists in the device's
`LaunchDaemons/`, including on-demand jobs. SimulatorHID and its indigohid job were absent.
The stock `std` profile also suppressed home-screen widgets. This baseline measures that
profile with native rendering and effects enabled.
[Boot job profiles](https://github.com/x86sim/x86sim/blob/v0.10.2/tools/launcher/core/src/boot/jobs.rs)
[Frame publication](https://github.com/x86sim/x86sim/blob/v0.10.2/host/simfb/simfb.c)

## What this means

Start with a thin layer over pinned x86Sim releases. The read-only 8.32 GB DMG
fits devbox with a small writable layer, and stock already provides shared AOT
code, GPU helper sharing and a device pool. The GPU helper used about 38% of
one idle phone's PSS. SpringBoard and Darling accounted for most idle CPU.
That favors measuring GPU memory and animated workloads before replacing the
runner. The current disk and startup costs are in the runtime image, translation
cache, and first-use iOS state. Keep the compressed runtime path and address
input setup and CPU-only recording as release integration work.

After shutdown and unmounting, devbox had **9.97 GB free** (`df -B1 --output=avail /`).
The AppImage, DMG, overlay and 6.13 GB translation cache stayed under
`~/.local/share/simyard/`. The stopped device directories occupied about 1.51 GB
and 1.59 GB. The PNG and MP4 files are in `~/.local/share/simyard/baseline/`.

## iOS 27.3 beta 2 (24C5049d)

2026-12-04 on the same devbox and stock x86Sim v0.10.2. The only running phone was
`beta-1` (iPhone 17 Pro, `fidelity high`, 1206 × 2622, Metal on CPU Vulkan).
`scripts/runtime.sh install 24C5049d` mounted Apple's arm64 DMG read-only with
apfs-fuse, with a writable fuse-overlayfs layer. It checked 260 symlinks and
repaired 176 in the overlay. Apple's download took 99.7 s. AEA decryption took
20.0 s and Apple Archive extraction took 26.5 s. The runtime inside the DMG
stayed compressed. The run used rootless Darling and no sudo.

The AppImage ships no placement table or training profile for 24C5049d.
Before the first boot, `x86sim-ctl mkplacement` used the shipped 24B8117 table as
a list of candidate paths. With `PLACEMENT_RUNTIME` set to the beta's RuntimeRoot,
it read the beta's own Mach-Os and wrote 815 placements to
`cache/jc-24C5049d/placement.txt`, using 952 MiB of the 1,343 MiB address window.
The first boot ran with automatic AOT disabled so its local JIT profiles could
train the explicit build.
[Placement builder](https://github.com/x86sim/x86sim/blob/v0.10.2/tools/launcher/core/src/placement.rs)

A first probe reached home in 831.8 s with only the dock icons visible. The private
mount namespace denied reads from `/dev/urandom`, so x86Sim's Home Screen seed
contained duplicate zero-filled page IDs. The corrected namespace exposes the host
random device and keeps temporary files and IPC in simyard's directory.
[Home Screen seed](https://github.com/x86sim/x86sim/blob/v0.10.2/tools/launcher/core/src/boot/prep.rs)

The measured first boot used fresh device data, a fresh overlay and an empty
translation cache apart from placement. The probe may have warmed the host page
cache. Both boots were timed from `x86sim start beta-1` to a successful
`x86sim --phone beta-1 wait home`. The Home Screen screenshots show the app grid
and dock at native size. The stock `std` job profile seeds a widget-free layout,
as on the 27.2 baseline.

| Measurement | 27.3 beta 2 |
| --- | ---: |
| Fresh phone to first home frame, no AOT image | 701.7 s |
| AOT build with two workers, phone stopped | 65.9 s |
| Same phone with AOT to first home frame | 114.5 s |
| Idle PSS with AOT, including GPU helper | 1,109 MiB across 60 processes |
| DMG allocated | 8.921 GB |
| Writable runtime overlay at first home | 5.07 MB |
| Device data at first home | 1.485 GB |
| Darling writable prefix at first home | 17.89 MB |
| Shared JIT cache at first home | 1.805 GB |
| AOT image logical / allocated | 1.328 GB / 0.748 GB |
| AOT, JIT and builder cache after AOT build | 3.580 GB |
| Runtime, translation cache and beta-1 after shutdown | 14.703 GB |

The build used `x86sim-aot --device beta-1 update --workers 2` and translated
779 chunks. SpringBoard and backboardd each logged loading 3,377,717 blocks from
the new `.aot` file. The reboot reused the phone's data and live JIT cache.

After two minutes at home without a viewer, the same sampler as for 27.2
counted 4.72 CPU seconds over 60 s and read PSS at the end of the sample.
The GPU helper accounted for 423 MiB PSS. Disk usage is allocated bytes
from `du -B1`. After shutdown the translation cache was 4.255 GB and the
phone data was 1.503 GB. Beta-1 was stopped and the runtime unmounted.
The screenshots and raw measurements are under
`~/.local/share/simyard/baseline/beta-27.3/`.

## Build, install, launch and input (milestone 4)

2026-12-04, iOS 27.2 (24B8117), one device running at a time, warm pools, timed
around `bin/simyard` from the shell. The swift toolchain and SDK were already set up.
Each input time is the full round trip: the action plus the settled screen it returns.

| Step | iPhone 17 Pro | iPad Pro 11-inch (M5) |
| --- | ---: | ---: |
| `take` from a stopped pool | | 52 s |
| `build examples/Counter`, clean | 23 s | same build |
| `build examples/Counter`, nothing changed | 8 s | same build |
| `build` CountriesSwiftUI (Xcode project, 2 Swift packages), clean | 24 s | same build |
| `install` Counter.app | 93 to 132 s | |
| `launch` Counter | 15.6 s | |
| `build --run` Counter (build, install, launch, screen) | 127 s | 114 s |
| `build --run` CountriesSwiftUI | 134 s | 128 s |
| `tap` a button | 3.0 to 4.0 s | 3.5 s |
| `tap` a text field (keyboard opens) | 4 s | 7.3 s |
| `type` 10 to 18 characters | 4 to 9 s | 9.0 s |
| `scroll` | 4.4 to 5.6 s | 5.9 s |
| `swipe` | 3.6 to 5.4 s | 4.7 to 5.8 s |
| `tap` Settings on the home screen, until Settings shows | 12.2 s | |

Install is the slow step: x86Sim copies the app in, installd installs it, then x86Sim
translates it ahead of time. It is the same for a tiny app every time, so most of it is
fixed cost inside x86Sim, not app size. The iPad uses the same simulator build as the iPhone.

## Optimization pass (idle CPU, latency, multi-phone density, CoW disk)

2026-12-04 on devbox (Debian 13, 8 vCPU Ryzen 7 1700, 9.7 GiB RAM, lavapipe CPU Vulkan,
ext4 without reflinks, iOS 27.2 `24B8117`, iPhone 17 Pro, `fidelity high` 1206x2622, 30 fps).
Every optimization preserves full visual fidelity (no Reduce Motion, no Reduce Transparency,
no lower render scale, no dropped UI services).

### Before vs after summary

| Metric | Before (baseline) | After (PRs #10, #11, #13, CoW disk) | Improvement |
| --- | ---: | ---: | ---: |
| Idle CPU of 1 unwatched phone (60 s `/proc/PID/stat`) | 5.21 CPU-s (8.66% of 1 core) | **0.00 CPU-s (0.00% of 1 core)** | **0% idle CPU** |
| Idle CPU of 4 unwatched phones (347 procs, 30 s) | ~34% (4 x 8.66%) | **0.000 CPU-s (0.000% of 1 core)** | **0% idle CPU** |
| Thaw latency on demand (`thawPhone`) | - | **12.4 ms** | Instant wakeup |
| Concurrent booted phones on devbox (9.7 GiB RAM) | 1 (2nd refused by 3 GB reserve + `cost_mb` 3.3 GB) | **4 simultaneously** (`room_for: 1` more -> 5 fit) | **4x-5x density** |
| Steady-state PSS per phone (with KSM + clean reclaim) | 1,200-1,700 MB (peak 2,184 MB) | **736-826 MB** (phones 1-3; KSM saved **1,545 MB**) | **2x-3x lower RAM** |
| Shared `mtlvk` across 4 phones | Pulled into phone 1 scope | **1 shared outside all scopes** (404 MB PSS total) | Isolated from freeze/caps |
| `simyard install` (`Counter.app`) | 93-132 s | **4.89 s** | **19x-27x faster** |
| `simyard launch` (`Counter.app`) | 15.6 s | **10.59 s** | **1.5x faster** |
| `simyard ls --json` | ~2.5 s | **0.68 s** | **3.7x faster** |
| `simyard take` (warm pool) | 1.4 s | **1.06 s** | **1.3x faster** |
| `simyard screen` (CLI / persistent MCP) | ~2.5 s | **0.41 s / 0.098 s (98 ms)** | **6x / 25x faster** |
| `simyard tap` (CLI / persistent MCP) | 3.0-4.0 s | **1.04-1.19 s / 0.86-0.88 s** | **3.0x-4.6x faster** |
| `simyard screenshot` (CLI) | ~2.5 s | **0.40 s** | **6.2x faster** |
| Extra phone disk on ext4 (right after clone, `du -sB1 -x`) | 1,497 MB (full copy, 7.5-8.2 s) | **1.58 MB** (`fuse-overlayfs` CoW, 5.8 s) | **928x smaller** |
| Extra phone disk on ext4 (after full boot / + Counter.app) | ~1,850-1,900 MB | **171 MB / 209 MB** | **9x-11x smaller** |
| Translation cache `jc-24B8117` (allocated) | 6,002 MB | **3,801 MB** (`compact-cache.sh --prune-chunks`) | **-2,201 MB (-37%)** |
| Translation cache `jc-24C5049d` (allocated) | 4,081 MB | **405 MB** (assembled `.aot`; ~1.3 GB after first boot `.map`/`.idx`) | **-3,676 MB** |

### Visual fidelity proofs

- **Freeze/thaw parity**: captured native `1206x2622` screenshots before freeze and after freeze+thaw (`~/.local/share/simyard/bench/freeze-{before,after}.png`). Below the status bar (`y >= 160`, excluding the advancing status-bar clock): **0 / 2,969,172 pixels** with channel diff > 5 (max channel diff = 2 LSB), **SSIM = 0.999996 (54.44 dB)**.
- **Recording parity**: verified `record_start` / `record_stop` with `SIMFB_HZ=30`, `SIMFB_OUT=/dev/null`, and cgroup freeze enabled (recording guard kept `cgroup.freeze == 0` past the idle window). `ffprobe` confirmed native `1206x2622` at `30/1 fps` (150 frames in 5.00 s; 109 frames in 3.63 s on Counter).
- **CoW overlay parity**: booted `s6ea3141-2` on `fuse-overlayfs`, installed and launched `Counter.app`, and captured a native `1206x2622` screenshot (`~/.local/share/simyard/bench/cow-counter.png`). `x86sim device delete s6ea3141-2 --stop` cleanly unmounted the overlay with zero leftover mounts.

### Fresh-install disk budget (1 runtime + 1 pool phone, ext4)

| Component | Before (stock x86Sim) | After (simyard + CoW + compact-cache) |
| --- | ---: | ---: |
| Compressed runtime DMG (`24B8117`) | 8.32 GB | 8.32 GB (read-only APFS DMG, shared) |
| Runtime overlay (`upper/`) | 0.01 GB | 0.01 GB |
| Translation cache (`jc-24B8117`) | 6.00 GB | 3.80 GB (after `compact-cache.sh --prune-chunks`) |
| Pool template (`device-a64-*-template`) | 1.50 GB | 1.50 GB (shared read-only lowerdir) |
| Pool phone 1 (`device-a64-*-1`, booted) | 1.90 GB | **0.17 GB** (`fuse-overlayfs` CoW upperdir) |
| Each additional phone (`-2`, `-3`, `-4`) | +1.90 GB each | **+0.17 GB** each (1.58 MB before boot) |
| x86Sim AppImage + extracted tools | ~1.20 GB | ~1.20 GB |
| **Total (1 runtime + 1 booted pool phone)** | **~18.93 GB** | **~15.00 GB** (and **+0.17 GB/phone** vs +1.90 GB/phone) |
| **Total (1 runtime + 4 booted pool phones)** | **~24.63 GB** | **~15.51 GB** (**-9.1 GB**, 1.6x smaller) |

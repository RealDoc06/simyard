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

## Idle cost of Home Screen widgets and live wallpaper

On devbox on 2026-12-05, two iPhone 17 Pro pool members used the same iOS 27.2 translation image and
CPU renderer. Each was sampled alone on Home after capturing Settings and waiting 30 s. Six x86Sim
status samples were spaced 20 s apart with the viewer and recorder stopped. Values are median (min–max).

| Metric | Lean opt-out | Default |
|---|---:|---:|
| Phone process PSS (MiB) | 1,102 (929–1,750) | 1,405 (1,351–1,899) |
| Graphics helper PSS (MiB) | 615 (609–617) | 540 (513–543) |
| Phone CPU (% of one core) | 9 (7–24) | 11.5 (10–31) |
| Phone processes | 61 (57–67) | 69.5 (68–71) |

Phone PSS rose by 303 MiB. The graphics helper has its own footprint and is shared by phones using the same GPU.
In the default phone's last process sample, WidgetRenderer and chronod accounted for 96 MiB,
MercuryPoster and PosterBoard for 74 MiB, and the MapKit snapshot service for 76 MiB. The renderer and
poster processes support visible features. x86Sim already reclaims suspended widget extensions, and the
measured process footprint varied during refreshes. The asset and graphics working sets need measurements
across two settled default phones before estimating their incremental cost.

Samples are in `~/.local/share/simyard/fidelity/{lean-27.2,default-27.2}/idle.jsonl`.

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

## Independent review of the performance PRs

Review environment: devbox, Debian 13, eight Ryzen 7 1700 vCPUs, 9.7 GiB RAM,
ext4, lavapipe, x86Sim v0.10.2. The runner retains stock boot admission,
app AOT and frame publication defaults. It leaves released and leased
phones running. The CLI avoids AppImage startup when the pinned payload
is active, resolves leases from the upstream pool state, and reuses the
upstream MCP session while the simyard MCP server stays open.

The earlier optimization pass combined an experimental freezer, lower boot
reserve, modified scheduling and framebuffer defaults, and cache deletion.
Those settings differ from this integration. The table keeps its claims
for comparison. The stock measurements above are historical.

| Metric | Original PR claim | Independent result |
| --- | --- | --- |
| Released / leased idle CPU, 60 s process sample | 8.7% to 0% of one core with cgroup freeze | Pending isolated run. The integration keeps both running. |
| Two-, 12- and 30-minute freeze, Counter state and PIDs | SpringBoard could restart after about 10 minutes | Pending isolated run. Automatic freeze removed. |
| PSS with 1, 2, 3 and 4 phones | 736, 800 and 817 MB for first three; 1,503 MB on the newly frozen fourth | Pending isolated run. |
| Maximum concurrent phones and refusal | 4 booted, estimated room for a fifth | Pending isolated run. The stock 3 GiB reserve and measured-cost check remain. |
| Cold, stopped-pool and warm take | 1.06 s warm | Pending isolated run. |
| Counter install | 93 to 132 s to 4.89 s with app AOT off | Pending isolated run. App AOT remains enabled by default. |
| Counter first and second launch, CPU and scroll with app AOT on/off | 15.6 s to 10.59 s launch | Pending isolated run. |
| Tap round trip, CLI / MCP | 1.04 to 1.19 s / 0.86 to 0.88 s | Pending isolated run. |
| Screen round trip, CLI / MCP | 0.41 s / 0.098 s | Pending isolated run. |
| Extra phone on ext4 at clone, after boot, and after Counter install | 1.58 MB, 171 MB, 209 MB | Pending isolated run. The optional clone now needs one separate snapshot per pool. |
| Cache allocated bytes for 24B8117 / 24C5049d | 6.00 to 3.80 GB / 4.08 to 0.41 GB | No compaction run. The integration removes the deletion script. |
| 30 fps native scroll recording | 30 fps MP4 metadata | Pending frame comparison. A 30 fps container allows repeated source frames. |
| KSM at 100 pages per scan | 1,545 MB merged at four phones | Pending isolated CPU and PSS samples. The integration leaves host KSM settings alone. |

### Copy-on-write host check

An unprivileged fuse-overlayfs fixture on devbox's ext4 mounted an independent
lower, upper and work directory. A write through the merged path left the
lower file intact. SIGKILL of the fixture's FUSE daemon left an ENOTCONN mount.
A normal `fusermount3 -u` detached it, and remounting recovered the completed
write from the upper layer. The fixture establishes behavior for that filesystem
operation. A separate interrupted write left a partial file in the upper, as
on a regular filesystem. A busy mount refused a non-lazy detach. A guest
database interrupted during a write, an unclean host reboot, and app install
and launch timing still need simulator runs.
The patched Rust storage helper passed an isolated clone, stale mount recovery,
snapshot deletion refusal while a clone referred to it, and cleanup.

Run `simyard setup patches` for the optional native changes on Debian 13
with Cargo, CMake, jq and GNU mv with directory exchange. After setup,
`X86SIM_POOL_OVERLAY=1 simyard take` enables FUSE clones on filesystems
without reflinks. The first clone takes one full, separate snapshot of the
stopped template. Further clones in that pool share the snapshot. Recreate
the pool to seed it with new template data. Use pool erase or delete for
those members. Install or remove the patch set with other simulator
commands stopped. Reverting to stock requires removing the FUSE members.

### Capture and idle work

The recorder still samples at 30 fps. Stock simfb queues the latest completed
present for a 60 Hz publication slot by default. Dropping that to 30 Hz can
replace more pending presents before a recorder sees them. The file writer
opens `$SIMFB_OUT.tmp` and renames it over the requested path, so using
`/dev/null` as the output does not reliably suppress temporary file writes.
Stock reader deadlines gate copies to the ring after drawing. An unwatched,
unfrozen phone can still render and composite frames.

The proposed I/O defaults would have raised the read and write bandwidth
cap from 40 MB/s to 1 GB/s, the read IOPS cap from 4,000 to 100,000, and the
CPU weight from 40 to 100 under contention. These settings change when
work completes and can affect frame delivery and other processes on devbox.
The stock values remain.

`X86SIM_APP_AOT=0` skips the install-time update of shared code placement
and app-tier translation. The runtime image remains in use. First launch
and first use can move translation into the foreground. Measuring both
launches and a recorded scroll is needed to choose a default. Background
translation would also touch shared placement and contend with the first
launch. The integration leaves upstream's app AOT and cache upkeep enabled.

The original 1 GiB memory reserve and a GPU helper's PSS divided by the
number of phones do not estimate the next phone's peak allocation. Boots
retain upstream's admission checks. Those checks use current headroom and
measured device cost. They do not measure future host demand or swap pressure.
Stock x86Sim already splits the GPU helper's PSS among its current users.
The proposed denominator added one more user without measuring the helper's
growth. simyard now checks the stock room estimate before growing a full
pool or preparing a new template. This avoids copying a phone for a boot
already expected to be refused.
The original stock launcher returned exit 3 and named the 3.0 GiB floor when
its read-only limits check received a synthetic 900 MiB headroom. This verifies
the refusal path without increasing RAM or swap usage.

KSM is a host setting. x86Sim's pool opts its processes into merging with
`PR_SET_MEMORY_MERGE`, which is harmless when the kernel scanner is off. Linux
`run=0` stops scanning and keeps pages that are already merged. A clean
KSM-off comparison needs freshly started processes.

The original stock MCP binary passed an isolated tool round trip, concurrent
calls against one child, process cleanup and reconnect after transport closure.
This exercised the protocol without opening or driving a phone.

[Frame publication source](https://github.com/x86sim/x86sim/blob/v0.10.2/host/simfb/simfb.c),
[resource scope source](https://github.com/x86sim/x86sim/blob/v0.10.2/tools/launcher/core/src/boot/container.rs),
[pool source](https://github.com/x86sim/x86sim/blob/v0.10.2/tools/launcher/core/src/pool.rs)

## Install, launch and boot waits (speed work)

2026-12-05, lab VM (16 vCPU Xeon E5-2660 v3, 23 GB RAM, Debian 13, one HDD), iPhone 17 Pro, iOS 27.3 beta 2
(24C5049d), `examples/Counter`, widgets and wallpaper on. Timed around `bin/simyard` with
`scripts/bench-speed.ts` and a shell loop. The VM was shared with two other simulator homes all day, so every row
carries the 1-minute load and the disk pressure (`/proc/pressure/io` "some avg10": the share of the last 10 s some
task waited for the disk). Same machine before and after; "before" is `main` at 77ffbb4.

### Install

| | Samples (s) | Load | Disk pressure |
| --- | --- | ---: | ---: |
| Before, `main` | timed out at x86Sim's 120 s twice; 258 to 287 (setup run) | not recorded | not recorded |
| Install-time translation, as `main` does it (`install --translate`) | 217, 281 | 5 to 8 | 0 to 57% |
| Install-time translation, alternating with the row below | 106, 166, 45 | 8 to 11 | 18 to 29% |
| After (default), quiet host | 9.6, 19.5, 12.6 | 2 to 8 | 1 to 21% |
| After (default), alternating with translation | 21.5, 47.5, 62.1 | 11 to 12 | 27 to 50% |
| After (default), busy host | 111.7, 89.7, 64.1 | 20 to 22 | 37 to 41% |

What changed: x86Sim's install-time translation is off unless `install --translate` asks for it; patch 0041
lets an install wait as long as the device needs instead of a fixed 120 s; patch 0042 keeps installd alive
between installs.

- Install-time translation rewrites the runtime's whole image for one app and gives it a new name, so every
  process started afterwards loads a new 1.3 GB file and every recorded profile starts over. The launch after it
  was slower, not faster: 11.3, 41.0, 18.3 and 58.1 s, against 7.9 to 12.2 s without.
- An install is not CPU-bound. Cold, installd logs "Reboot detected" and its first install waited in preflight
  for 11, 14, 57 and 74 s (four cold starts); warm it took 0.02 to 0.04 s (five). x86Sim killed it after 30 to
  60 s idle, so it was cold for most installs. With patch 0042 one installd served 17 installs over 47
  minutes, until the phone was stopped.
- What is left is about 10 s of 2 to 5 s hand-offs between CoreSimulatorBridge, installcoordinationd, installd
  and LaunchServices, and it stretches badly when the disk is busy.

After review (same day):

- The switch is on the install command only, so a release or an uninstall still cleans up what a translated
  install left, and patch 0043 makes a plain install take the app's earlier translation out of the table. Checked
  live: `install --translate` (540 s, load 15, one app row, image `e995110f...`), then a plain install of a build
  with one function changed, same file size, mtime forced equal (150 s, load 23): no app row left, image renamed
  to `fe2a0001...`, the installed copy identical to the changed build, and one tap shows "Count: 2" (the changed
  build adds 2).
- installd gives every install a new container and a new mtime, so a table row never names the new copy by
  path. The row removal is what makes that independent of installd's habits.
- x86Sim stops waiting for the phone after 300 s, and the phone has finished an install after that. `install`
  now checks the phone's own app list against the files it was given and reports "Install outcome unknown" when
  the build is not there 120 s later; the next install of that app checks again before it installs anything. Not
  seen live yet: it needs an install slower than 300 s, which the lab did not produce again.
- `scripts/bench-speed.ts` dropped `--translate` before; it forwards it now and times each install with its two
  launches. The translation rows above came from a shell loop that passed the flag itself.
- Not verified: two phones installing at once and both succeeding (one of two timed out at 301.6 s in review), an
  app of production size, an app extension being activated.

### Take from a stopped pool

2026-12-05 and 06, same lab VM, home on `main`'s patch set, a pool of two stopped phones. The VM was shared, so
every row carries the load and the disk pressure at the start.

| | Take (s) | Phones booted | Load, start to end | Disk pressure |
| --- | ---: | ---: | --- | ---: |
| Before, `main` | 838 | 2, one after the other | not recorded to 37 | not recorded |
| Before, `main` | stopped by hand after 1100 | 1, then waited for the second | 2 to 20 | 14% |
| After | 379 | 1 | 17 to 36 | 51% |
| After | 468 | 1 | 6 to 32 | 71% |
| After, x86Sim's cache upkeep held until the take returned | 480 | 1 | 25 to 25 | 52% |

What changed: `take` asked x86Sim for the whole pool (`pool up N`), and x86Sim boots every stopped phone among
1 to N one after the other and waits for each. It now asks only as far as the first stopped free phone
(`upTo` in `src/pool.ts`), so one phone boots. In the second "before" run the second phone never reached its
home screen (14 minutes in "starting", nearly idle), and the take waited for it.

Where the rest of a boot goes on this VM (0.5 s samples of every process of the phone, with its cgroup's
`io.pressure`):

- No fixed sleep or poll was found on the path. simyard's take has none. x86Sim's `pool up` polls the phone every
  3 s. Its 90 s sleep before the cache upkeep and its prefetch recorder are background threads.
- Every boot has the same shape: about 60 s at 2 to 4 cores, then 255 to 270 s at 0.4 to 1.0 core (three boots,
  load 17 to 36), then about 120 s at 4 to 9 cores until the home screen. An earlier run on this VM at load 0.3
  took 230 s, so the quiet stretch is not caused by the other load.
- In the quiet stretch the phone's processes were stalled on the disk 16 to 64% of the time (`io.pressure`
  "full"), but few of them were in disk wait at any moment (0.1 to 1.6 on average). SpringBoard's own log shows
  it waiting 85 s for backboardd, and backboardd taking 2 to 11 s for single start-up steps while using almost
  no CPU.
- Holding x86Sim's cache upkeep (`x86sim-aot maintain`, which starts 90 s into the boot when the phone looks
  idle, and was in disk wait for 3.6 minutes of one boot) until the phone was ready changed nothing: 480 s.
- Not tested, and the best lead: the runtime is read through two stacked FUSE daemons, `apfs-fuse` under
  `fuse-overlayfs`, and each has one thread. Every lookup and read of every process of every phone queues behind
  those two threads, and time spent waiting for them shows up neither as CPU nor as disk wait in the phone. On
  an idle host a lookup through the stack took 4 us (cached), 147 us (a new missing name) and 237 us (open and
  read a small file), so the stack is not slow by itself; whether it is the queue during a boot needs a boot with
  the two daemons sampled, or a boot on an extracted runtime on the same VM. devbox measured 52 to 190 s for the
  same take with an extracted runtime on an SSD.

### First install after a boot

Same VM and home. installd logs "Reboot detected" when it starts and its own timing for every install
(`mobile_installation.log.0`). An install is two operations, a placeholder and then the app.

| First install after a boot | Total (s) | installd "Preflight/Patch" of the placeholder (s) | Load | Disk pressure |
| --- | ---: | ---: | --- | ---: |
| | 110 | 49.44 | 37 to 18 | about 90% |
| | 59 | 14.54 | 18 | not recorded |
| | 113 | 16.96 | 36 to 32 | 48% |
| | 177 | 55.85 | 32 | 52% |
| Fresh installd process, files cached | not timed | 10.41 | 6 | not recorded |
| Any later install | 10 to 23 | 0.02 to 0.12 | | |

- The time is in two places. In the placeholder's preflight, once per installd process, installd looks for the
  Info.plist of every built-in app and framework of the runtime (about 285 "Info.plist missing" lines: 168
  PrivateFrameworks, 10 Frameworks, 7 CoreServices, the rest `/Applications/*.app`) at about 0.1 core and
  without being in disk wait. And 20 to 32 s pass between the command starting and installd receiving the
  request.
- Nothing was changed. Only a real install starts that scan: uninstalling an app that is not installed starts
  a shorter one (104 lines, 32 s) and the next install still paid in full, and a bundle without an executable is
  refused by x86Sim before installd sees it. Doing it at pool boot would need a real app installed and removed
  on every phone, which either shows an icon for a moment or adds the same seconds to the boot.
- Not tested: whether the scan is slow for the same reason as the boot (the FUSE stack above). 285 lookups at
  the idle-host cost are 0.04 s, so the scan itself is not the cost; what installd waits for between them is
  not known.

## Disk: runtime install

Lab VM (Debian 13, 16 cores, 23 GB RAM, one hard disk shared with other work), iOS 27.3 beta 2 (24C5049d).
Apple's archive is 8,992,587,776 bytes; the image inside is 8,921,275,380 bytes.

| | Before | After |
|---|---|---|
| Most extra disk in use during the install | about 17.9 GB | 8.9 GB |
| Bytes written | about 26.9 GB | 8.9 GB |
| Passes over the data | 3 (download, decrypt, unpack) | 1 |

Before: the old steps kept the encrypted archive beside the decrypted one, then the decrypted one beside the
image. The figures are those file sizes added up; the old install was not run again.

After, measured: `simyard setup` into an empty home on its own 40 GB file system, `df` sampled every second
through the install. Used space only rose and ended at 10.48 GB: the 8.92 GB image plus
1.56 GB of x86Sim and helpers. No sample was above the final state. Download, decrypt and unpack took 5 min 11 s
(29 MB/s, on a hard disk busy with other work).

`src/aea.ts` checks every header and segment against its HMAC and every segment against its SHA-256 before
writing it, as Apple's tool does. A dropped connection resumes with a range request; an interrupted install
starts over, because nothing is kept to resume from.

## Disk: phones

2026-12-05. What one more phone costs on disk, three ways. Lab VM (as above, shared with two other simulator
homes all day, load 20 to 50), iPhone 17 Pro, iOS 27.3 beta 2 (24C5049d).

| Phone's data is | Bytes the phone adds at take | Clone | Result |
|---|---|---|---|
| a full copy on ext4 (stock) | the template's size: 534 MB on the lab, 1.4 GB on devbox | plain copy | works |
| a reflink clone on XFS (stock) | 116 MB (40 minutes after the clone, phone at its home screen) | 86 s | works |
| a fuse-overlayfs mount (patch 0003) | 70 MB | 188 s | never usable |

Method for the reflink row: a home on its own file system with `x86sim/data/var` on an XFS image of its own, so
`df` and the image's allocated bytes are exact. Empty image 67 MB; template 534 MB; template plus the phone
717 MB. x86Sim reports the clone as `(reflink)`. A full copy of that phone would be 570 MB.

After the take every phone grows, whatever it is cloned with:

- On the lab the phone's own bytes went from 116 MB to about 780 MB in the next half hour, almost all of it
  Apple's downloaded assets (`private/var/MobileAsset`, about 960 MB once unpacked), because the lab's template
  had stopped before they arrived.
- On devbox (read only, sizes of existing phones) the template already holds 958 MB of those assets, so a reflink
  clone would share them. A phone up for 15 hours is 2.6 GB against the template's 1.4 GB: 498 MB of system logs
  (`var/db/diagnostics`), 340 MB of further assets (`UAF_LinguisticData`), about 160 MB of wallpaper data.

So sharing blocks removes the copy (0.5 to 1.4 GB per phone) and nothing else. About 1.2 GB per long-lived phone
remains until logs are capped or a released phone is cloned afresh.

Fresh machine, same home, used bytes of its file system: 10.85 GB after `simyard setup`; 13.66 GB with the
template and one phone up for 75 minutes (1.44 GB of translated code, 1.31 GB of phones).

`simyard runtime rm 24C5049d` on that home, phones stopped: 14.05 GB to 2.00 GB used (8.93 GB runtime, 1.34 GB
of translated code, 1.70 GB of phones; the XFS image shrank back to 68 MB through `discard`).

### Reflink phones: more phones, an hour on, first boot

2026-12-06, lab VM, home `~/sy/c` with `x86sim/data/var` on its own XFS image, iPhone 17 Pro, iOS 27.3 beta 2.
Used bytes are the XFS volume's (`df`), so they count shared blocks once.

| Moment | XFS used | What the newest phone owns |
|---|---:|---|
| Template only | 830 MB | |
| Second phone (first clone) just cloned | 834 to 837 MB | 4 to 7 MB |
| Third phone just cloned (second phone booting) | 1,018 MB | about 2 MB |
| Second phone 66 minutes after its home screen | 2,014 MB | about 1.1 GB: 690 MB of assets it downloaded, 112 MB of os_log store |

The third phone never reached its home screen (load 40 that morning; x86Sim gave up after 900 s), so its cost an
hour on was not measured; it would follow the second's, since both start from the same template. The clones took
639 s and 782 s at load 20 to 40, almost all of it x86Sim's `repath` reading the copied files.

So a reflink clone costs almost nothing at take; what a phone costs later is what it writes, the same as a full copy
writes. Two things make most of it: the assets Apple's MobileAsset downloads in the first half hour (absent from a
template stopped before they came) and the os_log store, which grows about 2 MB a minute on an idle phone here.

First boot of a fresh clone of the same template, one phone, nothing else of mine running, in a quiet window
(other agents asked to hold off). The ext4 side is a full copy of the whole XFS phone folder on the home's ext4
file system, with the runtime unmounted and mounted again so Darling makes new namespace holders.

| Phones on | Runtime cache | Clone | Boot to home screen | Total | Bytes added |
|---|---|---:|---:|---:|---:|
| XFS (reflink) | warm | 30 s | 234 s | 264 s | 82 MB |
| XFS (reflink) | after a remount | 46 s | 233 s | 279 s | 84 MB |
| ext4 (full copy) | after a remount | 59 s | 424 s | 483 s | 592 MB |
| ext4 (full copy), after `sync` and load under 4 | after a remount | 38 s | 413 s | 451 s | 593 MB |

One more XFS run, total only: 223 s. XFS booted a fresh clone in 233 s where ext4 needed 413 to 424 s, twice each.
The cause is not established. Bytes added on ext4 are the host file system's, where other homes write too. The
first ext4 run also overlapped the write-back of a 2.1 GB copy, hence the second. A phone already booted once is
not covered here.

### Why not fuse-overlayfs

Patch 0003's copy-on-write phone was booted for the first time here. Inside the phone, Darwin's `statfs` says:

| Phone's data is | `MNT_LOCAL` | type |
|---|---|---|
| a full copy on ext4 | yes | `apfs` |
| a fuse-overlayfs mount | no | `fuse.fuse-overl` |

x86Sim's Darling calls every FUSE volume a network volume that is not APFS. Apple's SQLite then takes its proxy
locking path for every database (`.db-conch` files, locks under `tmp/*/sqliteplocks`; a full copy has `-shm`
files instead). The phone stayed at the Apple logo for 900 s while its data daemon wrote 876 MB for 70 MB of
phone. With the one FUSE comparison in Darling's `libsystem_kernel.dylib` changed on the lab, SQLite locked
normally and the home screen came, after about 18 minutes and with input down. That is not "behaves like a full
copy", so `X86SIM_POOL_OVERLAY=1` is now refused by `simyard take`, and the paragraph on it under "Copy-on-write
host check" above no longer applies. It can come back when Darling reports fuse-overlayfs as a local APFS volume.

Also found on the way: x86Sim's namespace holder (`darling-userns.sh`) keeps the environment of the phone whose
command started it, `A64_DEVICE` included, so x86Sim treats that phone as running for good and refuses to erase,
clone or save it. With simyard that phone is the first one booted on a runtime, normally the template.

Not tested to the end: a full host disk under a sparse XFS image. With the host file system at 0 bytes free, the
`fsync` of a 200 MB write into the volume had not returned after seven minutes, nor a minute after the space was
freed, with no kernel error and the phone still at its home screen. The lab's disk was saturated by other work
(I/O pressure above 90%), so this shows no clean failure and no clean success. Reserve the image with
`fallocate` to stay clear of the question.

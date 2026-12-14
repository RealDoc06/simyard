# Stock x86Sim on devbox

2026-12-04. x86Sim v0.10.2,
iOS 27.2 (24B8117), iPhone 17 Pro, `fidelity high` (1206 × 2622, 3×), Metal on CPU Vulkan.
devbox runs Debian 13 with kernel 6.12.113, eight Ryzen 7 1700 vCPUs, 9.7 GiB RAM,
disk-backed swap, ext4 and KSM off. Darling ran in its stock rootless user namespace.
Stock CPU selection picked Debian's lavapipe (Mesa 25.0.7, LLVM 19.1.7), confirmed in
`mtlvk-cpu.log`. There was no hub or viewer. x86Sim's 3 GiB minimum available RAM check stayed enabled.
[x86Sim release](https://github.com/x86sim/x86sim/releases/tag/v0.10.2)

## Before vs After: Stock x86Sim v0.12.0 vs simyard main (2026-12-14)

Measured back to back on VM 122 (`balloon: 0`, fixed `MemTotal 24,612,916 kB`, 0 drift) with the frozen `lab-final` harness (Run 2, 07:30:15Z to 08:58:55Z UTC, `VERDICT PASS`, 29 valid samples, 1 excluded, bare ext4 home `~/sy/b`, 3 settled phones). Both arms run full visual fidelity: iPhone 17 Pro, iOS 27.3 beta 2 (`24C5049d`), `fidelity high` (1206x2622, 3x), widgets and live wallpaper on, CPU Vulkan (`lavapipe`), native-size 30 fps `libx264` recording. Raw data: `~/.local/share/simyard/bench/lab-final/run/`.

| Metric | Before (Stock x86Sim v0.12.0) | After (simyard main) |
| --- | ---: | ---: |
| RAM: 1st phone total PSS (phone / mtlvk / FUSE), MiB | 2185 (1140 / 610 / 436) | 2392 (1310 / 647 / 436) |
| RAM: 1st phone host MemAvailable drop, MiB | 1783 | 2121 |
| RAM: extra phone PSS (1->2 / 2->3), MiB | 1714 / 711 | 1725 / 1072 |
| RAM: extra phone MemAvailable drop (1->2 / 2->3), MiB | 2133 / 949 | 2162 / 1275 |
| RAM: 3 phones total PSS (MemAvailable left), MiB (GiB) | 4610 (17.4) | 5189 (16.8) |
| CPU at rest: 3 held, host busy (phones / mtlvk), s/min | 19.3 (24.7 / 0.1) | 30.5 (32.6 / 0.1) |
| CPU at rest: 3 released, host busy (phones / mtlvk), s/min | 22.3 (29.1 / 0.1) | 1.1 (0.0 / 0.0) |
| CPU at rest: 3 released, frozen count / time to freeze | 0/3 / n/a | 3/3 / 55 s |
| CPU at rest: 1 held + 2 released, host busy (phones / mtlvk), s/min | 11.9 (19.5 / 0.1) | 24.2 (21.5 / 0.0) |
| Host impact: load1 mean (3 held / 3 rel / 1 held) | 0.14 / 0.54 / 0.50 | 1.46 / 0.16 / 0.54 |
| Host impact: iowait s/min (3 held / 3 rel / 1 held) | 6.3 / 10.7 / 2.7 | 20.0 / 0.9 / 7.5 |
| Boot time: warm 1 phone, n=3, median (min-max) s | 74.6 (69.1-80.0), n=2 | 72.6 (65.9-113.0) |
| Boot time: warm 2nd / 3rd phone, n=1, s | 68.0 / 80.2 | 74.2 / 109.7 |
| Recording: active ring FPS / encoded CFR fps (1206x2622, 30 fps target, n=3), med (min-max) | 4.33 (3.62-8.36) / 30.00 | 3.32 (2.62-3.83) / 30.00 |
| Recording: new ring frames / host cores used (med) | 43 / 4.24 | 33 / 4.06 |
| Agent latency: screen n=3 / tap n=5 / warm launch n=2, med s | 0.79 / 3.18 / 7.55 | 1.08 / 2.00 / 7.61 |
| Disk: fixed home (rt / jc / app / tools / tmpl), GB | 15.47 (8.93 / 4.22 / 1.71 / 0.00 / 0.61) | 15.47 (8.93 / 4.22 / 1.71 / 0.00 / 0.61) |
| Disk: per-phone clone on ext4, settled (start -> end, med of 3), GB | 1.58 (1.52-1.60) -> 1.59 (1.52-1.61) | 1.58 (1.52-1.60) -> 1.58 (1.52-1.60) |
| Disk: live os_log diagnostics growth (held phone 1), MB/hr | +8.7 (20.83 -> 26.22 MB) | -20.1 (28.84 -> 16.60 MB) |
| Disk: total home with 3 phones, GB | 22.64 | 22.62 |

1. **Environment and validity:** VM 122 (`balloon: 0`, `MemTotal 24612916 kB`, 0 drift across 5,306 `host.tsv` rows and 532 `mem.log` lines), kernel `6.12.121+deb13-amd64`, 16 vCPU Xeon E5-2660 v3, rotating disk, bare ext4, KSM `run=0`, THP `[always] madvise never`, iOS 27.3 beta 2 (`24C5049d`), iPhone 17 Pro `fidelity high` (1206x2622 3x, widgets and live wallpaper on, CPU Vulkan `lavapipe`), `X86SIM_AOT_AUTOUPDATE=0`, host `steal` 0.0-0.1% (`steal_hot_s 0`) across all 22 measured windows, AOT image unchanged (`1797222435 1631814152`), `simyard main` `5c3b14eb468a980d1f83e7d7d5368698279306a9`, patch set `simyard-v1:59abac3aea8acffde0838429c2d530a8b997990488090cac6328fdbaebeef3b7` (shims skipped on lab), After runtime `apfs-fuse` + `fuse-overlayfs`. After ran first, then `apply-patches.sh revert` (~10 s, zero compilation) switched to Stock v0.12.0 on the same settled pool (`se841c81`). During the 26 s switch, After's `x86sim ctl idle watch` remained in its 60 s post-stop grace period through `arm-before` start; Stock writes no `.idle.scope`, so it touched no phone and exited on its own ~35 s into `arm-before/boot-1`.
2. **Disk provenance (why the earlier fixed home read 18.4 GB) and live `os_log` cap:** The earlier 18.4 GB fixed home measurement held 2.56 GB of dual v0.10.2/v0.12.0 payloads, a 0.28 GB `tools` build directory, and 0.19 GB of `.orig` backups (removed by PR #67), plus 2.46 GB of unfolded `.bin` JIT training files folded into archives by patch `0070` / PR #69 (`3.77 -> 1.90 GB`). Live `os_log` trimming (patch `0071` / PR #73) enforces an 8 MB/book cap every 10 minutes: After's `-20.1 MB/hr` (`28.84 -> 16.60 MB` over 36.5 min) is active trimming back down to the cap from prior accumulation (~0 MB/hr steady state once at cap), whereas Stock grew continuously (`+8.7 MB/hr`, `20.83 -> 26.22 MB` over 37.3 min).
3. **Diagnostic only (`efb`, VM 122 `balloon: 0`, kernel `6.12.121`, back-to-back instrumented, `n=2` per arm): fresh-clone or erased first-boot penalty:** `i` 259 to 264 s (confounded), `iii` erase+clone 417 to 446 s, `ii` re-clone 525 to 560 s, driven by the `lsd` `.csstore` rebuild plus XFS I/O stalls. Paid once per new pool slot or explicit `--reset erase`, never on a normal `--reset apps` release.
4. **SquashFS (`r22c`):** Evaluated and rejected on VM 122 (`balloon: 0`, kernel `6.12.121`, `~/sy/c`, 1-phone cold-cache `n=3`): `zstd-3` images saved -0.20 GB (128k, 9.12 GB) and +0.04 GB (256k, 8.88 GB) vs Apple's compressed 8.92 GB DMG (install peak 17.80 to 18.04 GB). First launches slowed +26.4% to +87.2% (Settings 44.18 / 65.41 s vs 34.94 s; Counter 9.33 / 11.68 s vs 7.23 s) despite lower FUSE daemon CPU (38 to 40 s vs 100 s); `apfs-fuse` remains default.
5. **Run 1 provenance (archived at `~/.local/share/simyard/bench/lab-final/run1/`, not combined with Run 2):** Run 1 (`VERDICT PASS`, 30/30 valid) ran earlier on the same day while the three pool clones were ~1 hour old. During Run 1 After, all three phones underwent a one-time ~0.85 GB per-phone background disk growth on 1-hour-old clones (0.62-0.82 GB to 1.50-1.58 GB device data, 0.64-0.84 GB to 1.52-1.59 GB total clone, not repeated once settled, where Run 1 Before grew 7-15 MB and Run 2 grew -8 to +7 MB; consistent with Apple's deferred MobileAsset download seen previously on this iOS build, location confirmed afterwards by a counts-only check with the phones off: `AssetsV2` under `data/private/var/MobileAsset` holds 999.8 to 1000.0 MB (1217 to 1224 files) on each member against 131.4 MB (707 files) in the template, +868.4 to +868.6 MB per member, and no bucket outside it differs from the template by more than 80 MB). That confounded Run 1's RAM, held-CPU/iowait, 2nd/3rd-phone boot, and per-phone disk rows, so Run 2 was run unchanged on the now-settled phones and is the sole source of the table above. Run 1 independently replicated the unconfounded wins: 3 released host busy `0.9 vs 10.9 s/min` (`0.0 vs 18.9` phones, `3/3` frozen in `33 s`), tap `2.03 vs 3.00 s`, 1-phone warm boot parity (`72.8 vs 72.4 s`), fixed home `15.47 GB`, and live `os_log` trim (`-9.6 vs +7.8 MB/hr`).
6. **Held-phone RAM and CPU/iowait cost on `simyard main`:** On settled phones with zero disk-growth confound, After used `+207 MiB` total PSS for 1 phone (`+170 MiB` phone PSS, `+8` procs; the 3 `ram-1` snapshots at `+300/+310/+320 s` were `1231 / 1726 / 1310 MiB` during a transient burst) and `+579 MiB` for 3 phones (`214 vs 183` guest processes; `mtlvk` and `FUSE` matched at `1120 vs 1140` and `435 vs 435 MiB`). Between `ram-2` and `ram-3`, Stock shed `-529 MiB` (`-36` procs) on `p1`+`p2` vs `-249 MiB` (`-25` procs) on After, widening `2->3` (`1072 vs 711 MiB`). In held rest windows, After settled to the same quiet floor as Stock between bursts (`3.8 vs 4.1 s/min` on 1 phone, `14.6 vs 12.7 s/min` on 3 phones), but fired heavier periodic background CPU/iowait bursts (`30.5 vs 19.3 s/min` host busy on 3 held; `21.48 s/min` on `p1` alone in `1 held + 2 released` while `p2` and `p3` stayed frozen at `0.01 / 0.01 s/min`). The gap between host busy and phone cgroup CPU in `1 held + 2 released` (`24.2 - 21.5 = +2.7` vs Stock `11.9 - 19.5 = -7.6 s/min`) reflects 100 Hz `/proc/stat` sub-tick undercounting across Stock's 3 awake phones (`-5.3` to `-7.4 s/min`) plus After's host baseline/FUSE/kernel I/O (`+2.6 s/min`). A follow-up 12-minute per-process diagnostic on 3 untouched held phones (`~/.local/share/simyard/bench/lab-held-diag/run/`, `VERDICT PASS`, boots run back-to-back) measured direct resident patch costs of `+219 MiB` across 3 phones (`<0.5 s/min` CPU): patch `0021` (`dasd` `+64` + `spotlightknowledged.updater` `+57 MiB`, truncated to `spotlightknowle` in `comm`), patch `0042` (`installd` + `installcoordinationd` `+56 MiB`, started at boot even without an install and otherwise killed by stock jetsam after 30 s), patch `0020`/`0023` (`splashboardd` `+37 MiB`), and patch `0036` (`x86sim-ctl` `+4 MiB`). On the one After phone whose post-boot wallpaper settled cleanly (`p1`, `+224 MiB` PSS and `12.0 vs 7.5 s/min` CPU vs quiet Stock), the remaining overhead sat in three After-only resident daemons (`itunescloudd`, `AuthenticationServices`, `sensorkitd`, `+132 MiB` across 3 phones), higher `darlingserver` anonymous PSS (`+40 MiB` on `p1`, `+130 MiB` across 3 phones alongside `2.7x` higher jetsam churn), and ~5-minute `dasd`-aligned bursts waking or spawning `searchd`, `biomed`, `assetsd`, `siriactionsd`, `liveactivitiesd`, `mobiletimerd`, `linkd`, `mobileassetd`, and `xpcproxy_sim`; causal attribution of those secondary daemons to `0021` awaits a targeted `0021`-off check. Separately, under that diagnostic's back-to-back boots without a 5-minute settle between phones, `MercuryPosterExtension` + `SpringBoard` + `backboardd` + `mtlvk` kept rendering continuously on 2 of 3 After phones for 18+ minutes (`104-142 s/min` `mtlvk`, `465 MiB/min` `backboardd` writes to `framebuffer.bgra`), whereas all 3 Stock phones ran the same rendering for 5-13 minutes before stopping and Run 2's staggered boots settled all 6 phones cleanly (`mtlvk 0.1 s/min`); that rendering persistence is under separate investigation.
7. **Warm boots (excluded Stock `boot-3` and ~110 s upper tail):** Before's 1-phone warm boot has `n=2` (`69.1, 80.0 s`) because `boot-3` was excluded after stock x86Sim's own `bootwatch` restarted a stalled boot after 171 s with no CPU (`wall_s 242.14 s`, `67.59 s` after restart). After's `113.0 s` (`boot-3`) and `109.7 s` (`scale-p3`) were valid warm boots with normal prefetch (`1132`/`1114 MB`) and 0 HOT kills, matching the ~105-113 s upper tail observed on both arms in Run 1 (`Before boot-3 104.9 s`, `Before scale-p3 111.8 s`, `After boot-3 109.3 s`).
8. **Recording ring FPS and agent latency (`n=3` variance vs real win):** Every recording encoded at `30.00` CFR fps (`298` frames in `9.933 s`, `1206x2622 h264`). Active ring FPS counts on-demand UI animation frames triggered by 3 scripted Settings actions and flipped across runs (`Run 1: 2.72 vs 3.52`, `Run 2: 4.33 vs 3.32`), driven by whether action 2 triggered a full subpage push transition (`+83` frames once in Run 1 After and once in Run 2 Before); recording is at parity. In agent latency, `tap` (`2.00 vs 3.18 s`, `-1.18 s`) is a repeatable win from patch `0032` (`x86sim status --sample 0`), which only action commands call; `screen` (`[1.75, 1.08, 0.62]` vs `[2.49, 0.79, 0.58]`, flipped vs Run 1 `0.77 vs 1.01 s`) and `warm launch` (`[10.16, 5.05]` vs `[10.15, 4.95]`) are at parity.
9. **Known upstream note (non-blocking):** x86Sim `aot_upkeep` (`boot/mod.rs:865-896`) runs `aot maintain` and `status` mid-boot (~90 s in) on both Stock and `main` even with `X86SIM_AOT_AUTOUPDATE=0`.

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
with Cargo, CMake, jq and GNU mv with directory exchange. The translator
patch (`0031`) also builds `libarm64jit.so`: that needs clang (the Swift
toolchain from `simyard setup toolchain` has one) and takes ninja and
Boost's headers from their Debian packages when the system has none. After setup,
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

## Phones nobody uses: frozen, no CPU (2026-12-05)

devbox, iPhone 17 Pro, iOS 27.3 beta 2 (24C5049d), default phone (widgets and live wallpaper on), patches `0030`
and `0031` installed with `simyard setup patches`. CPU is the phone's whole scope (`cpu.stat` of
`x86sim-<pid>.scope`: every guest process and the phone's host helpers) as a share of one core, in 30 s windows.
"Awake" is the same phone held awake with `x86sim-ctl idle hold`, so before and after come from one boot, except in
the first row, whose awake value is the round 2 baseline on a lean phone. How it
works and what a freeze changes: `docs/SERVICES.md`.

By default only a phone that is free in its pool is frozen. A phone someone holds stays awake, so by default its
idle CPU is the "Awake" column; the two "sleeps between actions" rows need `X86SIM_IDLE_FREEZE=120` set by the
user, because a sleeping phone's apps make no progress.

| State | Awake | Left alone |
| --- | --- | --- |
| Released to the pool (default) | 20.2% (round 2 baseline, lean phone) | 0.000% from 30 to 60 s after the release |
| Leased, on Home (default) | 9.1% to 9.8% in quiet windows, 29% over 180 s with a widget refresh | the same: not frozen |
| Leased, on Home, sleeps between actions (opt-in, 120 s) | as above | 0.000% from the freeze on (120 to 150 s after the last use) |
| Leased, inside the Counter app, sleeps between actions (opt-in, 120 s) | 18% to 27%, 26% over 180 s | 0.000% from the freeze on |
| Shared GPU helper, per phone | 0% to 2% | 0.006% to 0.010% |
| Idle watcher, one for all phones | 0.063% (phone held awake, 120 s) | 0.061% (only a frozen phone, 120 s) |

The round 2 baseline for the same states was 9.7% (11.5% with widgets), 30.8% and 20.2%.

What the next use costs: the screen read that thaws a phone took 1.2 s on Home and 2.2 s in Counter (0.6 to
0.7 s on a phone that is awake), and a warm `take` of a frozen pool phone took 1.5 s (1.4 s before). When the
host had dropped the phone's file pages meanwhile, they are read back first: 0.8 to 10.7 s for the first screen
read, depending on how much was dropped (156 to 838 MB noted); 3.8, 7.0 and 9.0 s in the three runs below.

Thaw checks, `scripts/thaw-proof.sh PHONE MINUTES OUT` (Safari on a page that reports the wall clock, a 1 s
timer, the uptime clock and a CSS animation's position; the phone's file pages are pushed out with
`memory.reclaim` while it is frozen; file pages only, so swapped-out anonymous memory and memory pressure that
goes on during the thaw are not covered):

| Frozen | CPU while frozen | SpringBoard | Uptime and animation | Wall clock | Timer | Screenshot | Tap, launch, network |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2 min | 0 usec in 124 s | same process | went on from where they stopped (11.0 s run, 11.0 s counted) | right | 1/s, no replay | same page (SSIM 0.994) | pass |
| 12 min | 0 usec in 725 s | same process | 12.0 s run, 11.9 s counted | right | 1/s, no replay | same page (SSIM 0.989) | pass |
| 30 min | 0 usec in 1804 s | same process | 16.1 s run, 16.0 s counted | right | 1/s, no replay | same page (SSIM 0.992) | pass |

The table is from the first version of the patches. After the review rework (a held phone is not frozen by
default, a freeze counts only once the kernel confirms it) the 2 minute check was run again on the final patch
set: every check passes, 0 usec in 124 s frozen, first screen read 5.0 s.

Who is frozen, checked on one phone after that rework: held and unused for 150 s under the default, still awake.
`X86SIM_IDLE_FREEZE=30` on one command: frozen 42 s after it, 0 usec in 20 s, and the screen read that woke it
took 1.2 s. `X86SIM_IDLE_FREEZE=0` on one command: awake 90 s later, and still awake 100 s after a release.
Released under the default: frozen 32 s after the release, 0 usec in 30 s, and the next warm `take` took 1.5 s.
Stopped 19 s after a release, the moment the watcher is about to freeze it: stopped cleanly, nothing left
frozen. Twenty freezes written to the scope and taken back 20 ms later left the phone answering.

A free phone taken again after the host dropped its pages (frozen, then every file page the kernel gives up
pushed out with `memory.reclaim`, three rounds on one boot): the `take` took 6.3, 4.4 and 2.0 s, because it now
waits until the thawed phone's SpringBoard and input answer, and the first screen read after it worked each time
(9.3, 2.2 and 1.1 s; 0.6 to 0.9 s for the second).

Fidelity after a thaw: an iOS 27.2 phone was frozen for 116 s with its file pages pushed out, thawed, and then
run through `scripts/fidelity-capture.sh` and `scripts/fidelity-compare.ts` against Apple's reference. Every
still region scores what main scored in its last run (`whole` 0.9990, 0.9964 and 0.9990; the three `status-bar`
regions stay under the bar at 0.9848, 0.9894 and 0.9848, as on main), and the Settings launch video scores
0.874 minimum, 0.953 mean and 0.9988 settled against main's 0.871, 0.945 and 0.9987.

Without the two fixes a long freeze failed here: with the file pages dropped and not read back, SpringBoard did
not answer for about 10 s after the thaw and was restarted (150 s frozen); without the frozen clock, uptime and
every animation jump ahead by the time spent frozen. Four freeze, drop, thaw cycles 50 s apart also kept
SpringBoard (first screen 4.8, 2.9, 0.8 and 0.8 s).

### A process that dies in the middle of a freeze or a thaw (2026-12-06)

`scripts/idle-crash-proof.sh CASE OUT`, devbox, iPhone 17 Pro, iOS 27.3 beta 2, default phone, patches `0030`
and `0031` at this PR's head (after the third review), load 4 to 12 from the phone itself. x86Sim stops itself at
a named step (`X86SIM_IDLE_TEST_STOP`); the script kills it there with SIGKILL, or lets it go on later. "Counted"
is the frozen time in the phone's clock record, which the translator takes off the guest's uptime; "held" is the
time from the freeze to the moment `cgroup.events` said the phone runs again.

| Case | What happened | Counted against held | Lease |
| --- | --- | --- | --- |
| `watcher`: watcher killed right after its freeze request (held phone, opt-in 10 s, Safari on the proof page) | The kernel finished the freeze, 0 usec and no timer tick in 45 s, no watcher alive. The screen read that thawed it took 4.7 s; a tap reloaded the page; same SpringBoard; uptime and the animation went on from where they stopped; wall clock right. | 51.56 s against 51.60 s | The holder's, free after the release |
| `taker`: `take` killed after it counted the frozen time, before the thaw (free pool phone, no watcher) | The phone stayed frozen (0 usec in 30 s) under a lease in the dead taker's name. The next `take` freed that lease, reset the phone and handed it out in 3.7 s; screen read and a tap on Settings worked; same SpringBoard. | 36.90 s against 36.93 s | None left |
| `race`: the same with the file pages pushed out (1178 MB to 105 MB), then a `take`, a screen read and a stop of that phone at once | The screen read thawed it and answered in 1 s, then the stop took it down in 1 s. The racing `take` booted the phone again and was then refused by the room rule (below). | 38.67 s against 38.71 s | None left. The next `take` took 2 s; screen read and a tap on Settings worked. |
| `paused-thaw`: a thaw stopped for 6 s after it counted, then let go on | The phone stayed frozen while the thaw stood still; the screen read after it worked. | 12.43 s against 12.50 s | None left |
| `stop-take`: a `take` stopped right before it commits its lease, the phone stopped, the take let go on | The stop finished in 1.3 s while the take waited. The take failed: "was stopped during the take". A hold of the stopped phone failed ("is not running") and did not say `ready`. | | None left |
| `stale-take`: a `take` stopped before it commits, its phone released and taken by someone else, the take let go on | The first take failed: "the phone was taken away during the take". The other's lease untouched, the phone not reset or restarted, the new holder's screen read worked. | | The new holder's |
| `expired-hold`: a lease of 5 s runs out under a live hold (as a recording's) | 19 s past the lease's end and 8 pool commands later the phone was not reset ("in use, reset once it is not"). Once the hold ended, the next pool command reset and freed it. | | Freed after the hold |
| `host-crash`: a free phone frozen in its pool, then every process of it (`cgroup.kill` on its scope) and the watcher killed at once, as a power cut leaves it | Nothing says frozen: `idle status` and x86Sim's status say `off`. The pool file still said `resetting` (a reset that had ended, not yet settled); the next pool command read `free` with no holder. Nothing blocked the next `take`: the room rule refused the boot on memory (cost 4016 MB measured while the phone ran, 6960 MB available), so it was booted with the 2 GB reserve the cost re-measure uses, and the take handed it out 109 s after the first attempt. The new boot's clock started at 0 with no open record; screen read and a tap on Settings worked. | | None left |

Two watchers: a second `x86sim-ctl idle watch` started next to the running one exited 0 in 551 ms, one watcher
left.

The real host restart of devbox (09:05, the same power event as the lab's) left the same kind of state: after it
no phone was listed frozen and no lease blocked a take. The one thing to redo was the runtime's FUSE mount, which
`simyard take` does itself and x86Sim's own `pool up` does not.

The racing `take` in `race` failed with "No room to boot another iPhone 17 Pro" in both runs: it booted the
stopped phone (`pool up`), then read the pool again, found no free phone yet and gave up on the room rule (cost
3963 and 4083 MB plus a 3 GB reserve, against 4236 and 4108 MB available) instead of waiting. In the first run
that `pool up` also made a second clone (`s41120f3-2`, 1.4 GB on disk). This is `src/pool.ts` on main, not the
freeze. Three other failures in the first runs were the script's and are fixed in it: it read the counted time
after the racing take's boot had started the clock again at 0, it read every member of the pool once there were
two, and its `x86` helper printed a hold's `ready` only when the hold ended.

First frames and a countdown, against the same phone when it stayed awake (`frames`: Safari on the proof page
with a square crossing every 2 s and a countdown driven by a 1 s timer; an 8 s recording at 30 fps started 30 s
later, once with the phone awake and once with it frozen for those 30 s, so the recording's start is what
thaws it):

| | Stayed awake | Frozen 33 s, thawed by the recording |
| --- | --- | --- |
| Countdown | 578 to 534 in 43.3 s of host time | 512 to 500 in 45.9 s of host time, 33.5 s of them frozen |
| First new frame in the recording | 0.03 s | 0.03 s |
| New frames in the first 5 s (150 possible) | 147 | 147 |
| Longest stall after the first frame | 0.03 s | 0.03 s |

The countdown loses exactly the time the phone was frozen and nothing else, which is what the opt-in costs an
app with a timer. The round before gave 133 and 149 new frames and stalls of 0.37 and 0.03 s, so differences
between the columns are noise.

`unreset`: a phone given back without a reset (`x86sim pool release --reset none`) was still awake 120 s later
under the default; taken and released again through simyard, it was frozen 34 s after the release.

The cold live suite (`SIMYARD_E2E=1 pnpm test`) on this head: 54 tests passed in 380 s.

After the fourth review, same phone and runtime, load 4 to 14:

| Case | What happened |
| --- | --- |
| `restart-take`: a `take` stopped before it commits, the phone restarted and running again (101.6 s), the take let go on | The take failed: "was restarted during the take" (the boot it checked is gone). No lease left. |
| `no-lock`: the phone's lock file made unreadable | A hold failed ("its lock file: Permission denied") and did not say `ready`; the take failed the same way and left no lease. With the lock back the next take worked, screen read and a tap on Settings. |
| `no-scope`: a phone booted with `X86SIM_IO_MAX=0` (no scope of its own) | A take booted and handed it out, a hold said `ready`, screen read and tap worked. Free and reset for 40 s it was not frozen; the next take took 2.4 s. |
| `reset-fallback`: Counter installed during a lease, SpringBoard stopped, the lease released | The pool called the phone hung, the apps reset fell back to a restart, then removed Counter (gone from `listapps`); a new SpringBoard. The AOT image was not refreshed after that uninstall (a chunk missing from the translation cache, placement unchanged); this is the uninstall's AOT step, not the reset. |
| `lease-record`: a recording started, the lease cut to 10 s, 8 pool commands over 40 s, the recording stopped | Not reset ("in use, reset once it is not"). The video: 1,494 frames over 49.77 s (1,493 at 30 fps), longest gap 0.033 s, longest run of identical frames 0.067 s. Freed once the recording ended. |

`stop-take`, `stale-take`, `expired-hold`, `taker` (37.18 s counted against 37.21 s), `paused-thaw` (14.05 s
against 14.11 s), `host-crash` (booted again and handed out in 124 s) and `unreset` (frozen 32 s after a reset)
passed again on this head.

App launch on a held phone, default settings (`scripts/fidelity-capture.sh`, iOS 27.2, Settings opened from Home,
recorded at 30 fps): 569 frames over 18.93 s, longest gap 0.033 s, longest run of identical frames 0.033 s. The
same recording on `main` without the idle patches (`after-27.2`): 576 frames over 19.17 s, 0.033 s and 0.067 s.
Against Apple's reference both fail the same way (`scripts/fidelity-compare.ts`): the status bar, and a launch
that moves over 58 frames (57 and 70 on `main`) against the reference's 6, minimum motion SSIM 0.889 (0.871 and
0.873 on `main`). One new failing region: Home's icons, 1.1 % of pixels differ (0.37 % on `main`), all in the
calendar icon, which shows today's date. No baseline was recorded again for this head.

The cold live suite after it: 54 tests passed in 366 s.

### Parking free phones in swap (measured, not adopted)

PR #51 (patch 0034, on 0030's freeze) moved a free pool phone's private memory to swap once it had been frozen for
10 minutes, or as soon as a pool needed room, and read it all back before the phone thawed, so a phone that runs
never swaps. devbox, iPhone 17 Pro, iOS 27.2, 2026-12-06 and 07.

| | Parking off | Parking on |
| --- | ---: | ---: |
| Phones booted at once | 2 | 5 (the 6th refused at 10.5 of 12 GB swap) |
| Phones in use (held takes that answer) | 2 | 2 at best (1 before the admission change, which was not proven) |
| A parked phone: in swap / still in RAM | - | 2.1 to 3.0 GB / 0.4 to 0.5 GB (parked in 7 s) |
| Take of a parked phone, first screen | - | 10.4 to 15.4 s, 1.8 to 13.4 s |
| First screen after a parked thaw, before / after reading shared memory back too | - | 22.2 s / 13.5 s |

Seven proofs passed on e0d92ce: the thaw proof with parking, park off against `main`, no take of a phone that
cannot be served, cuts in the middle of a park, a read-back and a stop, recordings after a parked thaw (SSIM 0.993
or better against never parked), parked take timing, and the live e2e suite (61 of 61).

Not adopted because:

- It adds warm spares, not phones in use: two phones are held either way, and a take from a spare is faster than a
  boot, but no extra phone can be used.
- It needs swap, and devbox shares its swap with other work (5 GB of it used by others on 2026-12-07).
- x86Sim v0.12.0 stops a pool's free members itself when a boot or a take needs room (`queue.rs`, `limits.rs`),
  which was the last piece #51 was building.

The branch (`perf/park-main`, head a9a89ce) is kept. In one of five earlier proofs a held phone with Safari in front
came back at the Home screen after a parked thaw (cause not found), so parking a held phone was never the default.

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

### Launch: dyld's image lookup in the translator (measured, not adopted)

PR #30 made the translator run dyld_sim's image lookup (`findImageMappedAt`, the loop over every loaded image)
as one native walk for iOS 27.3 beta 2 (24C5049d) only, under a new code key. Rule set before the rerun: keep it
only if the median from the launch command to the first app frame is at least 10% shorter over all 12 pairs and
over the warm pairs. A pair is cold when it is the first after the boot or after x86Sim's cache upkeep.

2026-12-06, lab VM, `~/sy/b`, one quiet window (16:20 to 16:28), load 3.3 to 8.3, disk pressure 0.2 to 32%. 12
pairs of cold launches of Counter, the side going first alternating, both translation images pinned and checked
per run (the translator log loaded the pinned header's block count in all 24 runs: stock 5,239,948, fixed
5,337,300).

| | Stock (s) | Fixed (s) | Shorter |
| --- | ---: | ---: | ---: |
| Median over the 11 warm pairs | 6.17 | 5.65 | 8.4% |
| Median over all 12 pairs | 6.18 | 5.66 | 8.5% |

Pair 1 (cold) caught only two frames on the stock side, so its first app frame is not known; its launch command
took 25.75 s, and any value above 6.21 s leaves the median as shown. Below 10% on both, so it was not adopted. Its
cost would have been: `simyard setup patches` 861 s with the translator build against 341 s for the launcher
alone, and a retranslation of the runtime under the new key (351 s at load 9 to 11, a second 1.57 GB image beside
the old one until x86Sim's upkeep removes it), for one runtime build.

### Where a cold launch goes (2026-12-07)

Lab VM (16 cores, mostly idle), home `~/sy/b`, `main`'s patch set (0060 skipped: it needs the iOS toolchain), iOS
27.3 beta 2. Cold launches of Counter (a SwiftUI app, outside the dyld shared cache) and Settings (a system app in
it), the app terminated 15 s before each. Timing from 3 alternating launches each at load 2 to 3. The frame ring
was read throughout, and each launch was `simyard launch`, which returns the screen.

**Timeline** (median seconds from the launch command)

| Mark | Counter | Settings | Source |
| --- | ---: | ---: | --- |
| SpringBoard starts on the request | 0.5 to 1.0 | 0.5 to 1.0 | sampler in SpringBoard |
| App process starts | 1.24 | 1.15 | `/proc` start time |
| dyld done, `main` runs | 1.77 | 2.72 | translator log (`dyld_sim prepare done`) |
| Zoom starts on screen | 2.24 | 2.08 | frame ring |
| Zoom ends, launch screen held | about 3.0 | about 2.9 | frame ring |
| First app frame | 6.53 | 8.49 (content), 11.16 (settled) | frame ring |
| `simyard launch` returns | 9.06 | 10.48 | |

Through `x86sim launch` (no Node start, no screen read) the app process starts at 0.6 to 0.7 s instead of 1.1 to
1.3 s. `simyard help` alone takes 0.49 to 0.51 s; the MCP server keeps its session and does not pay it.

**CPU from the launch command to the first app frame** (median seconds, all of the phone's processes)

| Program | Counter | Settings (to settled) |
| --- | ---: | ---: |
| mtlvk (drawing) | 7.07 | 13.77 |
| The app | 6.01 | 12.21 |
| SpringBoard | 2.65 | 3.44 |
| darlingserver | 1.23 | 1.87 |
| backboardd | 0.96 | 1.41 |
| runningboardd | 0.46 | 0.69 |
| All | 23.3 | 39.2 |

- **Translation is not the cost.** The translator's counters (`X86SIM_A64_PROFILE=1`) show 0.2 s of compiling in
  Counter's process (8.3 s of CPU by 10 s) and 0.3 s in Settings'. SpringBoard compiles about 0.01 s per launch;
  backboardd and runningboardd nothing.
- **The ahead-of-time image covers almost all of it.** The translator's `.live` records (blocks run in the last
  session, and how many were translated live): Counter 54,392 and 56; Settings 96,418 and 9,951; SpringBoard
  179,230 and 991.
- **Waiting is small.** The app's main thread from `main` to its first frame is running 85% of the time. It spends
  3 to 4% in Darling's IPC socket, about 3% in FUSE requests and 1 to 4% on futexes. Runqueue wait over all its
  threads is 0.15 to 0.6 s. The first launch after a boot adds disk waits: 3.85 s of page reads for Settings
  (settled at 15.6 s) and 0.54 s of ext4 journal commits for Counter (8.0 s).

**The app's main thread after `main`** (x86Sim's sampler in CPU-time mode, two launches of each app in one boot,
shares of the sampled main-thread CPU). The sampler starts when the translator logs the end of dyld_sim, about
0.45 s after `main`, and runs to the first app frame. About 75 to 80% of that window was sampled as CPU.

| By the library the time is spent in | Counter | Settings |
| --- | ---: | ---: |
| dyld | 30 to 32% | 4% |
| Objective-C runtime | 18 to 19% | 18 to 22% |
| Translator (dispatch and lookups; compiling is about 0.2 s) | 12 to 14% | 11 to 14% |
| CoreFoundation and Foundation | 10 to 11% | 9 to 10% |
| libsystem, malloc, dispatch, xpc | 6 to 7% | 13 to 18% |
| Swift runtime | 6% | 10 to 11% |
| UIKit | 4 to 5% | 6 to 10% |
| SwiftUI and AttributeGraph | 4% | 8 to 14% |
| CoreAnimation, CoreText, Metal | about 1% each or less | about 2% together |

| Inside (inclusive, overlapping) | Counter | Settings |
| --- | ---: | ---: |
| Accessibility bundles (`UIApplication(UIKitApplicationAccessibility)` loading them) | 40% | 4 to 4.5% |
| dyld's image lookups (`findImageMappedAt`) | 19.5% | 2.9% |
| CoreAnimation commit | 15 to 16% | 26 to 36% |
| UIKit layout | 15 to 16% | 27 to 37% |
| AttributeGraph | 7% | 20% |
| Objective-C method lookup slow path (`lookUpImpOrForward`) | 8% | 13% |

- Counter spends 1.35 to 1.42 s here on accessibility bundles, about 21% of its launch, 1.0 to 1.1 s of it inside
  dyld. UIKit loads them at
  launch because application accessibility is on. x86Sim turns it off at boot, and its accessibility shim turns it
  on the first time anything reads an app's element tree; an agent does that at every launch. Apple's simulator
  under UI automation does the same work. It is slow here because dyld walks every loaded image to place an
  address outside the shared cache (`dyld_image_path_containing_address`, `dyld_image_header_containing_address`,
  `objc_enumerateClasses`), and that walk runs translated. Settings lives in the shared cache and pays 0.3 s.
- One-time work is small: Counter's second launch in the same boot used 6% less main-thread CPU, with the same
  split. Settings' second launch used more (9.0 against 6.4 s), with the same split.
- Settings' profile is flat: SwiftUI's update, UIKit layout and CoreAnimation commit, run as translated code.

**Top costs** (Counter, 6.53 s to its first app frame)

| Cost | Seconds | Share |
| --- | ---: | ---: |
| The app's main thread from `main` to its first frame, all told | 4.76 | 73% |
| Accessibility bundles at launch (inside the above), mostly dyld placing addresses | 1.35 to 1.42 | about 21% |
| Translator dispatch and lookups on the main thread (inside the above) | 0.45 | about 7% |
| Launch command until SpringBoard acts (Node start 0.5 s, a new x86Sim MCP process) | 0.5 to 0.9 | 8 to 14% |
| dyld before `main` (1.57 s for Settings) | 0.53 | 8% |
| Disk waits, first launch after a boot only | 0.5 to 3.9 | once |

**Drawing during a launch is not on demand.** One launch of each through `x86sim launch`, 15 s watched, with
nobody reading frames, against the same with a frame reader: mtlvk used 12.47 against 12.37 s (Counter) and
15.32 against 15.33 s (Settings). Nothing asked for frames in the first run, and mtlvk drew all the same.

After the accessibility entry below, nothing measured here clears 15% of the launch without a tie to one runtime
build. A cold launch is as fast as the translator runs UIKit; the next lever is the speed of translated code in
general, which is not on the list now.

### Launch: accessibility bundles after the first frame (measured, not adopted)

PR #31: after a launch settles, simyard writes the phone's `ApplicationAccessibilityEnabled` off again (no change
notification), so the next app shows its first frame before it loads about 140 accessibility bundles. Rule: at least
15% shorter from the launch command to the first app frame, and `launch` returning no later.

2026-12-07, lab VM, `~/sy/b`, `main`'s set with simax 0060 built on devbox, Counter through `simyard launch` with a
frame reader, 6 launches per row, medians. The first two rows alternate in one window (load 1.6 to 9.2); each 0062
row is its own boot (load 1.6 to 8.6). Ten launch-then-tap runs passed on every 0062 build ("Count: 1").

| Setting at launch, reader library | First app frame (s) | `launch` returns (s) |
| --- | ---: | ---: |
| On (today) | 6.24 | 6.99 |
| Off (#31) | 4.78 | 7.93 |
| Off, 0062 a: load after the first commit | 4.71 | 8.00 |
| Off, 0062 b: the same, no app state check | 5.27 | 7.51 |
| Off, 0062 c: load once the app sleeps 150 ms | 5.27 | 7.74 |

- Why: the bundles load either before the first frame (setting on) or at the first screen read, which simax answers
  only once the app is active, at about 6.5 s, and then waits for them. 0062 tried to load them in between, from
  inside the app; that gap cannot be hit reliably: the load either came before the frame and held it back, or not
  early at all.
- A host-triggered load (the reader asks once the app's first frame is on the ring) needs a launcher patch and a way
  to tell the app's first frame on the ring. Estimated return about 6.9 to 7.3 s: at best even with today.
- Not adopted: simyard is agent first and an agent waits on the return, 0.9 to 1.2 s more on every launch. The
  picture gains about half of the launch animation's frames (#31's recordings: 161 to 283 frames before, 101 to 215
  after), still far from Apple's 13, and a phone should not behave differently when someone records.
- Kept: branch `perf/launch-accessibility-later` (2955fec). The three 0062 attempts, the lab scripts (`m12` to
  `m16.sh`) and the runs are on `wip/speed-part3-handover` (`patches-wip/`, `data/launch-l12`, `l14` to `l16`).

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

### First install after a boot: two leads (measured, not adopted)

2026-12-07, lab VM, home `~/sy/b` with #35's set, pool `se841c81`. What is left of the first install after a
boot with #35 is 21 to 52 s, of which installd's scan of every built-in bundle's Info.plist (237,000 file calls,
once per installd process) is 7 to 31 s. Rule set beforehand: keep a change only if the first install is at least
30% shorter in the median over 5 alternating pairs. Neither lead got as far as pairs.

**The runtime mount's lookup cache: already as long as it gets.** fuse-overlayfs 1.13 (Debian's, the one
`scripts/runtime.sh` mounts with no timeout option) replies with `timeout` = 1,000,000,000 s for found and
missing entries and for attributes, and sets `keep_cache` and `cache_readdir`. apfs-fuse under it answers found
entries with 86,400 s and missing ones uncached, but fuse-overlayfs keeps its own node tree above it. Measured on
`extracted/` (the path phones read), 400 PrivateFrameworks Info.plist paths:

| | First lookup | 3 s later | 13 s later |
| --- | ---: | ---: | ---: |
| New missing names | 72 us | 6.3 us | 6.5 us |
| Existing files | 6.0 us | 6.9 us | 7.0 us |

So a longer timeout cannot change anything. The scan costs 30 to 130 us per call, which is Darling's and the
translator's path, not FUSE; if the kernel dropped the cached entries under memory pressure, its 20,000 Info.plist
calls at 72 us would add about 1.5 s. Nothing replaces a runtime under a running phone: `runtime install` moves a
runtime into place only when its build has no folder yet, `runtime rm` refuses while phones run, a newer runtime
is a new folder, and x86Sim's own writes into the runtime (the Metal executable, link repair) go through the
mount, which keeps the cache right.

**Starting the scan before anyone waits: only an install does it.** installd was killed before each try (launchd
starts a new one, which has not scanned), then one request, then a Counter install; the placeholder's
"Preflight/Patch" in installd's log shows whether the scan was still to do:

| Request before the install | Scan lines it caused | Next install's preflight (s) | Load |
| --- | ---: | ---: | ---: |
| none | 0 | 75.46, 42.51 | 42, 34 |
| `listapps` (LaunchServices) | 0 | 7.94 | 29 |
| `get_app_container` of an app that is not installed | 0 | 6.91 | 22 |
| `get_app_container` of Settings | 0 | 6.91 | 16 |
| `uninstall` of an app that is not installed | 104 | 6.35 | 13 |

An install that installd refuses after the scan does start it: a bundle with Settings' bundle ID at version 0
(no code, sent to CoreSimulatorBridge's `install_app`) is refused as a downgrade in preflight, and the next real
install's preflight took 0.02 s. Nothing showed on screen (the frame ring held 0 frames that differ below the
status bar over 150 s, same as a control window) and the app list did not change. But it leaves things a phone
that only booted does not have: installd's log ("Rejecting downgrade of system/internal app
com.apple.Preferences"), an "Unable to Install Settings" error in the phone's own log, and installcoordinationd's
state files (`CoordinatorPriority.plist`, `PromiseStaging/`). Not adopted: a free pool phone must hold nothing a
stock phone would not.

### Boot without sync waits (measured, not adopted)

PR #35 (patch 0046, x86Sim's launcher) let a pool's clones skip `fsync`, `fdatasync` and `sync` through a seccomp
filter, as an opt-in (`SIMYARD_POOL_SKIP_SYNC=1`). Rule set beforehand: merge it as an opt-in only if devbox's SSD
shows at least 20% at the median on the take and on the first install; otherwise park it.

Lab VM (`~/sy/b`, one hard disk shared with other work), 5 alternating pairs, seconds off/on:

| Pair | Take | 1st install | 2nd install |
| --- | --- | --- | --- |
| 1 | 128/78 | 102/56 | 42/10 |
| 2 | 96/63 | 51/26 | 53/7 |
| 3 | 107/61 | 51/25 | 73/7 |
| 4 | 201/355 | 110/91 | 41/19 |
| 5 | 484/143 | 395/119 | 47/14 |
| Median | 128/78 (39%) | 102/56 (45%) | 47/10 (79%) |

devbox (SSD), pool `s41120f3`, iPhone 17 Pro, 27.3 beta 2, 5 alternating pairs, load 1 to 2 at each start, the
filter confirmed active (seccomp mode 2 in SpringBoard) on all 5 "on" boots, the pool stopped between runs:

| Pair | Side | Take (s) | 1st install (s) | 2nd install (s) |
| --- | --- | ---: | ---: | ---: |
| 1 | off | 150 | 135 | 32 |
| 1 | on | 115 | 114 | 16 |
| 2 | on | 110 | 89 | 22 |
| 2 | off | 115 | 98 | 19 |
| 3 | off | 96 | 105 | 16 |
| 3 | on | 108 | 90 | 18 |
| 4 | on | 105 | 95 | 17 |
| 4 | off | 107 | 99 | 29 |
| 5 | off | 113 | 88 | 17 |
| 5 | on | 121 | 101 | 16 |
| Median, off/on | | 113/110 (3%) | 99/95 (4%) | 19/17 (11%) |

It pays on a slow disk and not on an SSD, so it was not adopted. The branch (`perf/boot-elide-sync`) is parked at
a35c68b for the day slow-disk hosts matter.

What it would have cost to carry:

- A gate: a clone that skipped syncs must never boot after a host restart, since its data may be torn. It needed
  a marker per clone holding the host boot id, checked at start, boot, take, `pool up`, save and both copy paths.
- `simyard pool rm`, the only way out after any restart while the option was on, and a hardened pool delete
  (pool lock held throughout, devices found by folder only, lifecycle locks held, an unreadable state refused).
- Six review rounds to get there.
- Limits that stayed open: a phone started by hand in the instant a delete begins, a prefix or run folder left
  by a failed removal (disk only), take saying "No room" after a restart until a lease runs out, and what apps can
  observe while the host is up (`fsync` on a pipe or socket returns 0, write-back errors not reported).

## A held phone at rest (2026-12-07)

Lab VM, x86Sim v0.10.2, iPhone 17 Pro, newest runtime, Counter installed, widgets and live wallpaper on. Two
boots. Each boot settled 10 minutes at Home, then 5 minutes at Home and 5 minutes with Counter in front, nobody
reading frames. CPU is the phone's scope (`cpu.stat`), in s of CPU per minute (60 is one core). Per process,
`scripts/bench-rest.ts` samples every second and counts processes that start and exit inside the window:

```
node scripts/bench-rest.ts PHONE --seconds 300
```

| | Home, boot 1 | Home, boot 2 | Counter, boot 1 | Counter, boot 2 |
| --- | --- | --- | --- | --- |
| Phone scope | 23.4 | 24.7 | 25.7 | 21.6 |
| Covered by the per-process sum | 88% | 89% | 89% | 88% |
| Shared GPU helper (mtlvk), outside the scope | 0.9 | 0.8 | 0.8 | 0.8 |

These numbers hold for the first 20 minutes after a boot only. Later, homed runs away on v0.10.2: rapportd is
missing from its boot set, a known upstream issue fixed in v0.12.0. One held phone on the same lab home, with
`bench-rest.ts --seconds 120` at 10 and 40 minutes after the take (s/min):

| x86Sim | Minutes after take | Phone scope | homed | homed RSS | diagnosticd | darlingserver |
| --- | --- | --- | --- | --- | --- | --- |
| v0.10.2 | 10 | 79.8 | 0.09 | 77 MB | 2.6 | 5.8 |
| v0.10.2 | 40 | 133.8 | 42.7 | 316 to 408 MB in 2 min | 21.1 | 20.7 |
| v0.12.0 | 10 | 78.6 | 0.04 | 81 MB | 2.1 | 4.6 |
| v0.12.0 | 40 | 13.4 | 0.01 | 82 MB | 0.4 | 1.8 |

Neither 10-minute sample is a settled phone like the table above. On v0.10.2 the host was loaded (load 9, a
file copy in the same 2 minutes) and the widget and poster extensions were still busy (34 of the 80 s/min). On
v0.12.0 the take took 390 s, so the sample began about 3 minutes after Home, with STExtractionService
still busy (23 s/min). The 40-minute rows are the change: on v0.10.2 homed itself runs at 43 s/min
and its memory grows by about 45 MB a minute (devbox measured 42 s/min); on v0.12.0 homed is idle, its memory
flat, and the whole phone is at 13 s/min. The v0.12.0 rows ran with `X86SIM_IDLE_FREEZE=0`: with the default, the
phone is frozen once its 30-minute lease runs out, and the 40-minute sample reads 0.

There is no top cause. It is a long tail (s/min, processes seen in 5 minutes in brackets):

| Program | Home 1 | Home 2 | Counter 1 | Counter 2 |
| --- | --- | --- | --- | --- |
| darlingserver (Darling's kernel server) | 2.2 | 2.3 | 2.6 | 2.1 |
| MapKit SnapshotService (a widget's map) | 1.9 | 1.9 (2) | 1.9 | 1.6 |
| SpringBoard | 1.8 | 1.9 | 1.3 | 1.2 |
| managedappdistributiond | 1.6 (14) | 1.8 (16) | 1.6 (14) | 1.6 (13) |
| NewsToday2 widget | 1.6 | 1.6 | 0 | 0 |
| containermanagerd and \_system | 0.9 (4) | 1.1 (7) | 0.1 (2) | 0.1 (2) |
| diagnosticd | 0.7 | 0.8 | 1.7 | 1.1 |
| homed | 0.3 | 0.3 | 2.4 | 1.0 |
| launchd_sim | 0.8 | 0.8 | 0.9 | 0.7 |
| xpcproxy_sim | 0.3 (8) | 0.3 (9) | 0.3 (10) | 0.4 (11) |
| mobileassetd | 0.05 | 0.04 | 0.15 | 0.13 |
| assetsd | 0 | 0 (1) | 0 (1) | 0.4 (1) |

No crash reports in either boot.

Apple's simulator, same runtime, on a 3-core M1 VM (fidelity CI, `rest-cpu` scenario): 69 s/min at Home and
93 s/min with Settings in front. Compare the pattern, not the seconds: the machines and the apps in front differ.
Apple's total is mostly two services that do not run or barely run here (diagnosticd and apsd); every service
in the table above is under 2.5 s/min on ours and none of them is large on both.

Causes, by kind:

- **managedappdistributiond: stock behaviour, left as is.** It starts about every 20 s and exits 0 by itself; it
  is not killed and its log has no error. x86Sim documents the same loop in Apple's simulator once an app is
  installed with simctl (`boot/jobs.rs`: an install's `applicationRegistered` wakes it, it exits at once, launchd
  starts it again). Apple's run above had no app installed, so it does not show there. About 7% of the scope.
- **x86Sim's jetsam of idle daemons: ours, kept.** `jetsam.log` kills clean, idle daemons and suspended
  extensions after 30 to 60 s, and they start again on the next request (32 kills in boot 2's 11 minutes:
  containermanagerd, tccd, trustd, geod, widget extensions and more). Programs it kills that started again inside
  the window used at most 8.5 to 9.5 s/min at Home and 1.4 to 4.2 with Counter; that is an upper bound, since not
  every start is a comeback. It is a RAM saving that costs restarts. How much RAM it holds back is not cheap to get:
  the log does not record the size of what it kills.
- **Memory pressure: not a cause.** The only memory-pressure signal a phone gets is x86Sim's simulated warning:
  the jetsam service touches `var/run/memory_warning_simulation` when an app goes to the background (at most every
  10 s), and the simulator's libdispatch memory-pressure source reports it as a warning, never critical. It does not
  follow host memory. Both boots here and devbox's phones logged one warning each (homed's and assetsd's Core Data
  drop their caches on it). devbox's host is short of memory (4 GB in swap), but the phone is not told; that costs
  time in page faults, not a wrong signal.
- **mobileassetd: idle at rest.** One process all boot, under 0.15 s/min after the 10-minute settle (2.3 s/min in a
  phone measured right after its boot and an install). Its download service is one of jetsam's kills and comes back on the next asset
  query. Its log does not say what it checks.

None of these clears the bar for a fix (30% of the held phone's CPU at rest, or a crash loop).

### Idle daemons kept alive (measured, not adopted)

One boot each, same method, `X86SIM_JETSAM_DAEMONS=0` (extensions and apps are still reclaimed) against the default:

| | Kills off | Kills on (and m17's two boots) |
| --- | --- | --- |
| CPU, Home (s/min) | 19.9 | 31.8 (23.4, 24.7) |
| CPU, Counter in front (s/min) | 23.4 | 23.1 (25.7, 21.6) |
| Scope memory at Home, start (`memory.current`) | 6.06 GB | 4.16 GB |
| of it anonymous, start / end of Counter | 2.03 / 2.10 GB | 1.23 / 1.43 GB |

- Kills off saves 15 to 38% at Home and nothing with an app in front (daemons already get 600 s then).
- It costs 0.7 to 0.8 GB of anonymous memory per phone (+47 to 65%) and 1.9 GB of scope memory.
- The bar was at least 30% less CPU for under 10% more memory, so not adopted. RAM per phone matters more on devbox.
- Apps can notice the kills: a killed daemon takes 0.3 to 0.5 s to reach its `main` again (tccd, containermanagerd,
  trustd, securityd, geod), so the first request after a pause answers that much slower than on Apple's simulator.
  The answer is the same.

### On-demand drawing (measured, not adopted)

Lab, same phone, Home with widgets and wallpaper. x86Sim already skips copying frames nobody reads (simfb "Load 1":
at most one published frame a second); it never skips drawing.

| | Presents | mtlvk CPU |
| --- | --- | --- |
| Held at Home, nobody reading, 120 s | 2 | 0.07 s |
| Counter launch, 20 s, nobody reading | 46 | 13.7 s |
| Counter launch, 20 s, with a reader | 41 | 9.4 s |

Drawing costs about 0.2 to 0.3 s of mtlvk per frame. Not drawing until a reader asks was not adopted:

1. Apps that draw with Metal (games, MapKit, a live wallpaper) get their next drawable only after the compositor
   runs, so throttling it changes their per-frame state: the phone would behave differently when nobody watches.
2. Every `simyard launch` reads frames from its first poll, so a launch with no reader does not happen in simyard.
3. A held idle phone barely draws, so there is almost nothing to save at rest.

x86Sim's copy skipping stays as is.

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

### Phone volume: ext4, XFS or btrfs (R2-1, 2026-12-11 to 12)

Lab VM (rotating disk), home `~/sy/b`, iPhone 17 Pro, iOS 27.3 beta 2 (24C5049d). `x86sim/data/var` is the
home's ext4 root, or a 20 GB image (fallocate, not sparse) with XFS (`-m reflink=1,crc=1`, mounted
`loop,noatime`) or btrfs (mounted `loop,compress=zstd:3,noatime,nodiscard`, autodefrag off). Sequence: the
template's first boot and phone 1 (`pool up 1`), phone 2 420 s after phone 1 reached its home screen, both held
until each holds Apple's assets (about 995 MB of MobileAsset), then a launch check, the speed bench (install and
two launches of a small app), 300 s at rest, release, a warm take, the pool stopped, a take from the stopped pool.
Scripts and logs stay on the lab (`~/wt/r1-tools/r21/`, `~/logs/r21/{ext4,ext4-redo,xfs,btrfs}/`).

Every column is a single run. The first ext4 run is flagged (the lab's balloon moved MemTotal during it) and was
run again; both are shown, so the run-to-run noise is visible.

| Single runs | ext4, flagged | ext4, redo | XFS | btrfs |
|---|---:|---:|---:|---:|
| Template and phone 1 to home screen | 1,357 s | 878 s | 1,079 s | 1,144 s |
| Phone 2 to home screen | 1,179 s | 599 s | 701 s | 660 s |
| Clone of the template (x86Sim erase+clone, phone 1 / 2) | full copy, 26 / 285 s | full copy, 3.8 / 6.0 s (`cp` 1 to 2 s) | reflink, 5.0 / 57 s | reflink, 7.2 / 163 s (`cp` under 1 s) |
| Disk at the end of the hold (template and 2 phones) | 3.80 GB (du) | 3.88 GB (du) | 3.25 GB used, 0.46 GB of it the empty file system | 2.04 GB used |
| Tap, median | 1.9 s | 1.8 s | 2.1 s | 1.8 s |
| Speed bench: install / total | 207 / 230 s | 80 / 105 s | 230 / 287 s | 124 / 143 s |
| iowait, s per min: template / phone 2 / bench / rest | 222 / 269 / 229 / 13 | 149 / 181 / 163 / 30 | 156 / 197 / 321 / 27 | 202 / 244 / 194 / 19 |
| Warm take / take from the stopped pool | 13.9 / 188 s | 5.6 / 127 s | 9.0 / 209 s | 4.7 / 150 s ¹ |
| iowait, s per min: warm take / take from stopped | 113 / 198 | 159 / 129 | 117 / 255 | 90 / 148 ¹ |
| Settings launch, check after the hold | 2 of 2 ok (older script; 1 screen read failed) | 2 of 2 ok | 1 of 2 ok (older script; 1 screen read failed) ² | 1 of 2 ok, the other on its retry ² |
| MemTotal | 13.6 to 25.2 GB | 25.2 GB | 15.5 to 25.2 GB | 25.2 GB |
| MemAvailable (5 s samples) | 5.9 to 23.1 GB | 15.5 to 22.7 GB | 5.7 to 23.1 GB | 15.3 to 23.0 GB |

¹ After 20:35:07 the btrfs run had autodefrag on by mistake (a parsing bug turned it on; fixed since): the warm
take, the dedup pass below (and its volume reading), and the take from the stopped pool ran with it.
² Post-hold failures under load, on XFS right after live dedup (phone 1 screen read "snapshot failed", launch ok;
phone 2 Settings launch failed), and on btrfs with no dedup (phone 1 Settings launch got no answer in 50 s at load1
10 to 16, passed on retry), all came 24 to 43 minutes after the home screen, with the assets complete (on flagged
ext4, phone 1's screen read also failed while both launches passed). The ext4 redo's phones passed at the same age
at load1 1 to 12. Their logs do not name a cause: [#74](https://github.com/RealDoc06/simyard/issues/74).

iowait over the whole run, btrfs against XFS: 7,553 against 7,890 s over the six phases both runs share (leaving out
dedup, autodefrag, and btrfs's launch checks), 8,415 against 8,411 s counting every phase. The reviewer's "4% less
over the whole run" uses the first pair.

The two phones' assets are 99.8% the same bytes (same path and SHA-256 in both) on both runs: 992.9 of 995.2 MB on
the ext4 redo (490 large files hold 984.8 MB; 290 files, 287 small and 3 large, 2.3 MB, differ) and 997.2 of
999.3 MB on btrfs (491 large files hold 989.0 MB; 280 files, 278 small and 2 large, 2.1 MB, differ). One
duperemove pass (`-dr -b 4k`, phones stopped, with autodefrag on ¹) saved 110 MB of btrfs volume and left those
identical files unshared (why is not established), so sharing them is planned through cloning them (reflink
seeding, idea 3), not through dedup afterwards.

How the runs differ:

- XFS and the flagged ext4 run used an older script: only a one-shot screen-and-launch check (no retry, no calm
  step, no second check, no full command logs) and no overlap count; XFS also ran duperemove
  while both phones ran. The btrfs run and the ext4 redo used the same later script: a launch check, a calm step
  and a second check after the hold, the overlap count after the bench, dedup only with the phones stopped and
  only on btrfs.
- ext4 has no reflinks, so x86Sim made full copies, and its volume is the host's root: its disk row is `du` of the
  phones' folders, which counts each copy.
- Load was not the same: the speed bench ran at load1 about 11 to 14 on the ext4 redo, 12 to 14 on btrfs, 8 to 15
  on the flagged ext4 run, 17 to 30 on XFS.

Decision (Neon, reviewer), with its reasons:

- The default stays the host's own file system, with no sudo: ext4 works as it is with full copies, and hosts
  already on btrfs or XFS get reflinks by themselves.
- A btrfs volume is an available opt-in for ext4 hosts (one sudo setup), not recommended: it failed the repeat
  below on installs, so ext4 stays the default, and MobileAsset seeding by reflink (idea 3) is scoped to file
  systems with reflinks (no disk saving on default ext4) rather than paired with a recommended btrfs volume. XFS
  is dropped from the plan: btrfs beat it on disk (37% less), phone 2's boot (6% less), install (46% less), taps
  (14% less), the warm take, the take from the stopped pool and iowait at rest.
- Against ext4, Neon's inference (not measured): 10 to 20% of btrfs's first-boot penalty is real on a rotating disk,
  mainly because a volume inside a file writes twice (XFS in a file was also 23% slower on the template's boot and
  17% on phone 2's); the 55% install gap is mostly run-to-run noise (ext4 itself took 207 s in its flagged run);
  steady-state use shows no penalty.
- Also inferred: the lab's rotating disk does not stand for an SSD's timing; the disk saving does not depend on the
  hardware.
- Autodefrag stays off in the final mount options.
- Final after one short repeat (below): bare ext4 against a tuned btrfs volume (`losetup --direct-io=on`; mounted
  `compress=zstd:1,commit=60,space_cache=v2,noatime,nodiscard`), alternating ext4, btrfs, ext4, btrfs, from an
  existing template: clone, boot to the home screen, three installs of the small app, five taps. btrfs was to stay
  the recommended opt-in if its median phone boot and median install were within 15% of ext4's. It missed on
  installs, so btrfs is an available opt-in, not recommended, ext4 stays the default, and R2-1 is closed.

#### Repeat: ext4 against tuned btrfs (2026-12-13)

Lab VM (rotating disk), home `~/sy/b`, iPhone 17 Pro, iOS 27.3 beta 2 (`24C5049d`), `main` `34b0142`, x86Sim v0.12.0,
patch set `simyard-v1:bc3ebe03` (shims skipped). One phone per cycle, alternating ext4, btrfs, ext4, btrfs
(`repeat-v2.sh`, sha256 `5c233a65`). The btrfs side used a 20 GB `fallocate` image on `/dev/loop1` with
`losetup --direct-io=on`, mounted `compress=zstd:1,commit=60,space_cache=v2,noatime,nodiscard` (no `autodefrag`, no
`discard`). Before every cycle the script waited for `load1 < 4` and dropped page cache (`sync`, then `drop_caches=3`).
AOT was updated once before the run (`1220` of `1220` chunks current) and never rebuilt during it (same image name and
`1029 MB` code size after the run; `1195` of `1218` up to date, `23` stale from new training only). Setup on ext4 (outside all medians): template
first boot and phone 1 in `927.1 s` (clone `34.2 s`). An earlier run that stopped in setup on a script bug took
`989.8 s` (clone `33.3 s`, `MEMTOTAL-CHANGED` `24.41` to `21.48 GB`, `MemAvailable` at least `15.19 GB`; outside all
medians). Logs and files: `~/.local/share/simyard/bench/lab-r21/repeat-v2/`.

| Cycle | Boot, incl. clone (s) | Clone (s) | Installs: run 1 / run 2 / run 3 (s) | Tap med (s) | iowait: boot / bench (s) | Disk at end |
| --- | ---: | ---: | --- | ---: | ---: | --- |
| 1-ext4 | 612.2 | 73.5 | 70.27 / 23.06 / 19.57 | 1.6 | 1,873.1 / 356.0 | du template 621,539,328 B, phone 1,515,913,216 B (2.14 GB) |
| 2-btrfs | 582.4 | 11.7 | 90.82 / 44.56 / 28.03 | 1.6 | 2,118.1 / 570.1 | volume used 1,061,027,840 B (1.06 GB) |
| 3-ext4 | 619.0 | 69.2 | 103.86 / 18.03 / 11.13 | 1.7 | 1,960.5 / 521.5 | du template 621,539,328 B, phone 1,605,988,352 B (2.23 GB) |
| 4-btrfs | 569.2 | 6.1 | 110.13 / 55.10 / 15.06 | 1.6 | 2,118.3 / 635.2 | volume used 620,736,512 B (0.62 GB) |

| True median | ext4 | btrfs | Ratio (btrfs / ext4) |
| --- | ---: | ---: | ---: |
| Boot, incl. clone (`n=2`) | 615.6 s | 575.8 s | 0.935 |
| Post-clone boot (`boot - clone`, `n=2`) | 544.25 s | 566.9 s | 1.042 |
| Cold install, run 1 (`n=2`) | 87.065 s | 100.475 s | 1.154 |
| Warm install, runs 2 and 3 (`n=4`) | 18.80 s | 36.295 s | 1.931 |
| All installs (`n=6`, logged only) | 21.315 s | 49.83 s | 2.338 |

Launches (`n=6`) were close: `launch1` median `8.865 s` on ext4 against `8.45 s` on btrfs; `launch2` `8.365 s` against
`8.415 s`. On btrfs, `volume used` (`df` on the mounted volume, read without `sync` under `commit=60`) started at
`311,812,096 B` (`0.31 GB`) after copying ext4's `var/` (template and pool state) and counts shared extents once after
compression; on ext4, `du` counts two full uncompressed folders.

Verdict: FAIL on the 15% install bar (cold `1.154`, warm `1.931`; boot passed at `0.935`), so the default stays the
host's own file system (ext4), btrfs is an available opt-in rather than recommended, and R2-1 closes.

Memory flag (`FLAGGED`, `MEMTOTAL-CHANGED`): host `MemTotal` moved during setup (`23.63` down to `21.08 GB` at
07:10:42) and climbed during the first 5 min 53 s of cycle 1-ext4's boot (`21.71` at 07:11:50 to `25.20 GB` at
07:17:43), then stayed flat at `25.20 GB` through the rest of cycle 1 and all of cycles 2 to 4. `MemAvailable` stayed
high throughout (`19.60 / 23.06 / 23.04 / 23.06 GB` at cycle start; lowest per cycle `19.34 / 17.47 / 17.58 / 17.90 GB`;
no `MEMAVAILABLE-LOW`), giving no sign that memory pressure slowed cycle 1 (inferred; not measured directly).

Limits of `n`: only two cycles per file system (`n=2` boots, `n=2` cold installs, `n=4` warm installs), all on one
rotating disk. Warm installs on btrfs had wide spread (`15.06` to `55.10 s` against `11.13` to `23.06 s` on ext4), and
large post-boot writes overlapped the bench windows (across the 20 s samples inside each window, host root free dropped
`897 MB` in `bench 1-ext4` and `936 MB` in `bench 3-ext4`; this run's logs do not name the files written, and
attributing them to MobileAsset downloads is inferred from the earlier R2-1 runs above), so the exact `1.931` ratio has
wide uncertainty even though every paired install slot and both bench iowait totals (`570.1` and `635.2 s` against
`356.0` and `521.5 s`) were worse on btrfs. Timing on an SSD was not measured.

### A template that holds Apple's assets (measured, not adopted)

2026-12-06, lab VM, home `~/sy/c` on XFS, iPhone 17 Pro, iOS 27.3 beta 2. The idea: if the pool's template held the
assets iOS downloads by itself, every reflink clone would share them instead of downloading its own 0.7 to 0.9 GB.
Most of that is one asset, `UAF_Siri_Understanding`, 717 MB in six folders.

| Try | Template's assets | Its clone, at its home screen |
|---|---:|---|
| Template waits at its home screen, up to 45 min, until the downloads stop changing (patch 0051 v1) | 262 MB | downloaded the 717 MB itself |
| Template stopped, booted a second time, waits up to 20 min for the Siri asset (patch 0051 v2) | 126 MB, Siri 1 MB | no download in 20 min: 129 MB, Siri 2 MB |
| Pool made from a phone that already held the asset (`pool up --from`, by hand) | 957 MB, Siri 717 MB | no download in 20 min, same 957 MB |

When the download comes, as seen in the asset folders' times (job logs never name the asset):

- MobileAsset fetches the asset's catalog early in a phone's first boot, before the home screen (18:18 in the second
  try's template). A clone gets the template's catalogs renamed `.xml.purged` and fetches them again about 3 min after
  its home screen.
- A 41-byte placeholder folder for the asset comes next.
- The other five folders came 34 to 69 min after that placeholder, in the one run that went long enough (placeholder
  14:38, one folder 15:12, four at 15:46 to 15:47).

So the download looks deferred by a timer, half an hour to an hour after the placeholder, not tied to a boot or a home
screen. That is a reading of file times, not proven: the os_log store would name the daemon (likely `dasd` running a
MobileAsset activity) but was not read.

Release keeps the assets: `release` resets apps, not `private/var/MobileAsset`; only an erase or a fresh clone starts
without them.

Proven but not built: a pool made from a phone that holds the asset (last row). Not built because the asset comes
half an hour to an hour after a phone first runs, and a free phone is paused while idle, so most phones in agent use never
download it. A template that holds it would cost every new pool an hour of waiting, or a pool rebuild, to save what
only long-held phones pay. Parked branches: `perf/template-holds-assets` (571af59, first try) and
`perf/template-second-boot-assets` (1b178e1, second try).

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

### Why not the kernel's overlayfs (measured, not adopted)

2026-12-07, lab VM, Linux 6.12 (Debian 13), ext4. The kernel's own overlayfs is not FUSE, and Debian's kernel lets a
user mount it without sudo inside a user and mount namespace, such as the one x86Sim's Darling holder
(`darling-userns.sh`) already makes. A test mount there works. x86Sim has no overlay pools of its own: the overlay pool
was simyard's patch 0003, on fuse-overlayfs.

`scripts/cow-check.py compare` (on the parked branch `perf/pool-cow-by-default`), with its mount changed to
`mount -t overlay` and run under `unshare -Urm`, does not match a full copy:

| Check | Full copy | Kernel overlay, no privileges |
|---|---|---|
| rename of a directory that came from the template (5 checks; 2 more fail because they follow one) | works | `EXDEV` |
| exchange of two template directories (`RENAME_EXCHANGE`) | works | fails |
| a hard link from the template, after one name is written | one file | two files |
| a reader that opened or mapped a file before its first write | sees the write | keeps the template's bytes |
| `rmdir` of a template directory, then mkdir (without `userxattr`) | works | `EIO` |

The first three need overlayfs's `redirect_dir=on` and `index=on`. The kernel refuses both in a mount without
privileges (`permission denied`; with `userxattr`, "bad option"), because they rely on `trusted.*` xattrs. A phone
on it could get errors APFS never gives, whenever iOS or an app moves a directory that came with the template. Darwin's
`statfs` and a boot were not tried, as the rule stopped at the first failed step.

## A tap returns 1 s sooner (2026-12-05)

devbox, iPhone 17 Pro, iOS 27.3 beta 2 (24C5049d), default phone held awake, Counter in front, patches through
`0033` installed. A tap is `simyard tap --ref` on Counter's button and returns the settled screen that follows.
"MCP" is the command inside one agent session, as the MCP server runs it; "CLI" is a new `bin/simyard` process
per tap.

| | Round 2 baseline | Now |
| --- | --- | --- |
| Tap, MCP | 2.48 s | 1.53 to 1.60 s (6 taps) |
| Tap, CLI | 3.06 s | 2.02 to 2.05 s (5 taps) |
| Screen read, CLI | 1.33 s | 0.51 to 0.57 s (3 reads) |
| Inside a tap: which phones run (x86Sim status) | 1.26 s | 0.27 to 0.31 s |
| Inside a tap: x86Sim's tap and the settled screen | 1.3 s | 1.25 to 1.54 s |

Where the second went: every action first asks x86Sim which phones run, and x86Sim's status measured each
phone's CPU over one second before answering. simyard does not read that number. `sim status --sample 0` (patch
`0032`) answers at once; a launcher without the patch ignores the flag. The screen read is an observation, not
explained by this: `screen` reads the pool's files and goes straight to x86Sim's `snapshot`, without the status.
What made it faster than the round 2 baseline was not measured.

What is left in a tap, and why it stays: x86Sim holds the touch for 80 ms, waits for the screen to change (up
to 600 ms), waits for 350 ms without a change, then reads it. That wait is what makes the returned screen the
one that follows the tap, so it was not shortened. A CLI call adds about 0.45 s of Node start.

Typing after a tap on a text field, on a phone just booted: the first keyboard of a boot comes late. Measured
on Settings' search field right after a boot: the app did not answer for 10 s after the touch, then answered
without a focus for another 3 to 4 s. The tap returned a screen without keyboard and `type` failed with "cannot
type: no focused text field" 3 s later; the keyboard was up 1.2 s after that. The live suite failed on this. Now
a tap on a text field returns once a field has the focus (patch `0033`, as a tap on an app icon already waits
for the app), and `type` waits the same way after a tap by coordinates.
On the next fresh boot the same tap returned after 15.8 s with the keyboard up and `type` worked, and the live suite
passed from a cold start (47 tests, 349 s). A field that takes the focus at once costs the tap one more question
to each app on screen (not timed separately).

Again on `main` with #21 merged (2026-12-06, patch set `d6746074`, load 1.5 to 5.4): tap through MCP 1.53 to
1.64 s (6 taps), through the CLI 1.60 to 2.33 s (5), screen read through the CLI 0.53 to 0.60 s (3); inside a
tap, x86Sim's status 0.28 to 0.35 s and its tap with the settled screen 1.25 to 1.49 s. On a fresh boot (106 s)
the tap on Settings' search field returned after 10.4 s with the keyboard up, and `type` wrote "wifi" into the
focused field in 2.8 s. The cold live suite passed: 61 tests, 349 s.

After the review fixes (the tap waits for its own field, a busy answer counts as none; patch set `43c671e1`): two
fields in a new contact, tap on the second returned in 2.8 s with it focused and only it took the typed text; on a
fresh boot (105 s) the tap on Settings' search field returned after 17.2 s with the keyboard up and `type` took
2.7 s; 5 CLI taps on Counter's button 2.06 to 2.32 s.

## Five phones on one server (2026-12-08, third column 2026-12-09)

The current stock x86Sim v0.12.0 vs simyard main numbers are in [Before vs After](#before-vs-after-stock-x86sim-v0120-vs-simyard-main-2026-12-14); this section is the earlier five-phone comparison.

**Machine:** the lab VM.
- Debian 13 on kernel 6.12.118.
- 16 vCPUs of a Xeon E5-2660 v3.
- 23.5 GiB RAM, with no swap.
- ext4 (no reflink) on one rotating disk.
- KSM off, THP `always`.

**Setup:**
- x86Sim v0.10.2 on iOS 27.3 (24C5049d), iPhone 17 Pro, the default phone (widgets and live wallpaper on).
- One pool (s32191e9) on one home, driven by simyard's CLI from main 868062c.
- Each pass deleted the pool first and made its own template and five clones.
- **stock:** `scripts/apply-patches.sh revert`.
- **main:** `scripts/apply-patches.sh apply`, patch set cbdb5432. The shim patch 0061 was skipped because that home has no iOS toolchain.
- stock ran 19:15 to 22:10, main 22:25 to 01:45 (lab time). No other agent worked on the lab during either pass.
- **v0.12.0 + branch series** (third column): x86Sim v0.12.0 with this branch's patch set at 1ebf2a9 (779df42c; 0060 and 0061 skipped, no iOS toolchain), on home b (pool se841c81), same runtime, model and machine. It ran 07:24 to 10:35 on 2026-12-09 with no other agent on the lab, driven by `pass3.sh` (method below).
- All three passes started at a 5-minute load under 4. All later load is the phones' own, from homed, diagnosticd and darlingserver on every phone (`host.log` samples the top processes every 30 s).

**Raw data:** the samples, logs and scripts are in `~/.local/share/simyard/bench/five-phones/` on devbox. The scripts are `pass.sh`, `mem.mjs`, `hostcpu.mjs` and `summary.mjs`, plus `scripts/bench-rest.ts`; pass three adds `pass3.sh`, `run3.sh`, `mem3.mjs` and `state.mjs`, its data in `v012/`.

| | stock | main | v0.12.0 + branch series |
|---|---|---|---|
| **RAM** (GiB) after 1 / 2 / 3 / 4 / 5 phones at Home: phones' PSS | 1.9 / 3.0 / 4.3 / 7.9 / 10.1 | 1.8 / 3.3 / 6.3 / 7.7 / 12.0 | 3.1 / 3.8 / 4.4 / 6.3 / 7.5 |
| shared GPU helper (mtlvk) PSS | 0.7 / 1.0 / 1.1 / 1.3 / 1.8 | 0.9 / 1.0 / 1.3 / 1.5 / 2.7 | 0.8 / 1.0 / 1.2 / 1.4 / 1.7 |
| host `MemAvailable` (20.4 / 20.2 / 20.6 with no phone) | 17.5 / 15.6 / 14.0 / 10.3 / 6.6 | 17.0 / 14.5 / 11.4 / 9.0 / 4.0 | 16.3 / 15.4 / 13.7 / 11.4 / 9.5 |
| first phone (its PSS + mtlvk) | 2.65 | 2.65 | 4.0 |
| each extra phone (drop in `MemAvailable`) | 1.9 / 1.6 / 3.7 / 3.7 | 2.5 / 3.1 / 2.4 / 5.0 | 0.9 / 1.7 / 2.3 / 1.9 |
| five phones' cgroups: `memory.current` (anon + file) | 15.0 (9.7 + 3.9) | 14.7 (10.4 + 2.5) | 14.0 (6.9 + 5.4) |
| swap used | none (no swap) | none (no swap) | none (no swap) |
| five phones 30 min after the fifth reached Home: PSS / mtlvk / `MemAvailable` / `memory.current` (anon + file) | not taken | not taken | 8.4 / 1.5 / 9.0 / 14.5 (7.2 + 5.5) |
| **CPU at rest**, host busy, s/min (phones / mtlvk): four held, one free (third column: five held) | 557 (533 / 20) | 469 (451 / 10) | 106 (103 / 5) |
| five released | 520 (492 / 26) | 484 (410 / 66) | 3.6 (0 / 0) |
| one held, four released | 402 (400 / 5) | 235 (232 / 0.3) | 22 (17 / 1.1) |
| iowait in those three windows, s/min | 141 / 197 / 18 | 266 / 289 / 18 | 31 / 0.8 / 1.9 |
| seconds from a release until all five are frozen (and until every reset ended) | stock does not freeze | not measured (four not frozen in 16 min) | 38.4 / 48.3 / 37.1 (6.4 / 5.8 / 5.2) |
| **Use**, five held: screen read, one phone after the other, s | 8.0 (failed) / 6.4 / 4.9 / 3.3 / 2.8 | 10.0 / 3.1 / 1.9 / 6.1 / 13.0 (failed) | 10.5 (failed) / 7.0 / 8.0 / 2.0 / 2.0 |
| tap (status bar), one after the other, s | 28.4 / 9.9 / 7.3 / 8.9 / 4.7 | 29.1 / 10.3 / 12.5 / 5.4 / 11.5 | 9.4 / 6.8 / 5.5 / 3.1 / 2.6 |
| five screen reads at once: wall s (host CPU s) | 1.9 (17) | 9.2 (71) | 1.1 (6) |
| five taps at once: wall s (host CPU s) | 4.1 (34) | 10.0 (81), one tap had no screen after it | 3.0 (13) |
| just thawed (all five frozen, taken back, used at once): screen reads / taps, wall s (host CPU s) | not run | not run | 1.0 (6) / 2.6 (12) |
| major page faults in the five phones during those four rounds (held screen, held tap, thawed screen, thawed tap) | not recorded | not recorded | 0 / 1 / 0 / 0 |
| **Disk** (decimal units) a new phone adds at take, MB | 617 / 631 / 726 / 1106 / not measured (take failed) | 582 / 581 / 582 / 659 / not measured (take failed) | 651 / 744 / 645 / 642 / 906 |
| per phone about an hour on, GB | 1.73 / 1.75 / 1.74 / 1.71 / 1.66 | 1.79 / 1.76 / 1.82 / 1.73 / 1.60 | 1.66 / 1.65 / 1.64 / 1.63 / 1.68 |
| fixed part, GB: runtime / translated code / launcher / tools / template | 8.93 / 1.84 / 1.20 / 0.25 / 0.64 | 8.93 / 1.85 / 1.33 / 0.25 / 0.60 | 8.93 / 6.26 / 2.56 / 0.28 / 0.63 (not comparable, see below) |
| **Boot**, empty pool: phone 1 / 2 / 3 / 4 / 5 at Home, s after the first take began | 971 / 1708 / 2541 / 3976 / not reached in the take's 1200 s | 739 / 1420 / 2646 / 4054 / not reached in the take's 1200 s | 1242 / 2253 / 3176 / 4280 / 5674 |
| each take from its start until its phone was at Home, s | 970 / 432 / 508 / 766 / gave up at 1262 | 739 / 379 / 919 / 1084 / gave up at 1346 | 1242 (template 1004 of it) / 711 / 623 / 803 / 1093 |
| stopped pool, same | 228 / 572 / 883 / refused / not tried | 204 / 516 / 774 / 1096 / refused | 160 / 367 / 689 / refused (see below) / not tried |

**How each row was measured:**
- **RAM:**
  - Sampled 5 minutes after each take returned its phone at Home (`mem.mjs`).
  - Phones' PSS: the sum of `smaps_rollup` PSS over every process in each phone's cgroup (its SpringBoard's scope), without mtlvk.
  - mtlvk's PSS is counted once. On stock it runs inside the first phone's scope, so that phone's `memory.current` includes it.
  - The five-phone sample is not a 5-minute one, because the fifth take gave up (see below). It was taken when the five were taken for the use test: stock 21:46, about 65 min after its fifth SpringBoard started; main 01:03, just after the takes thawed the frozen phones.
  - "Each extra phone" is the drop in `MemAvailable` from the sample before. The phones' PSS keeps growing while they run (homed), so later steps include growth of the earlier phones.
- **CPU at rest:**
  - A 10-minute settle, then 5 minutes of `scripts/bench-rest.ts` on every phone at once, with `/proc/stat` for the host.
  - Phones' CPU is the sum of their cgroups, without mtlvk.
  - "Held" is four held and one free in both passes, because the fifth take had given up.
  - On main, phone 5 was frozen during "five released" and "one held". Phones 1 to 4 were not frozen in the 16 minutes after their release (`idle-watch.log` records no freeze until 01:22). A later release froze each of them 30 to 73 s after its last use.
- **Use:**
  - `simyard screen` and `simyard tap --x 330 --y 22`, timed end to end, with the host's busy CPU seconds over each action (`hostcpu.mjs`). That CPU includes the phones' background work.
  - The two failed screen reads were "no process on screen answered" (MercuryPoster, the live wallpaper's poster, did not answer in 6 s).
  - The main tap that failed was carried out, but simyard then got no screen back from the phone ("no app answers").
  - stock used the phones at load 6 to 19; main at load 4 rising to 42.
- **Disk:**
  - `du -sxB1` (allocated bytes) on each phone's own folders only: `var/device-a64-…`, `var/run-a64-…`, `cache/a64prefix-…` and its `.workdir`.
  - It never walks the mounted runtime. du could not read the overlay's `private/work` directory, which belongs to the namespace's root.
  - "About an hour on" is 77 min (stock) or 80 min (main) after the fourth phone reached Home.
  - The fixed part: `data/runtimes/ios-27.3-…` (the disk image plus its writable layer), `cache/jc-24C5049d`, `data/app` (main's includes the stock copies `apply-patches.sh` keeps), `tools`, and the template's device and prefix folders.
- **Boot:**
  - `simyard take`, one after the other, each timed until it returned a phone at Home.
  - The first take from an empty pool includes the template's first boot: the template reached Home at 19:28:50 (stock, take began 19:16:51) and 22:43:15 (main, take began 22:35:25).
  - The fifth take gave up at 1262 s (stock) and 1346 s (main) with "still booting". That phone reached Home later, at a time not recorded.
  - Stopped pool: x86Sim's admission refused the next boot at load 32.4 (stock) and 35.0 (main), against `X86SIM_MAX_LOAD=2x` (32 on 16 CPUs). The memory check never refused.

**Third column: how it differs.** Pass three used the method agreed after the first two, so these cells are not comparable one to one:
- RAM after five phones is a true 5-minute sample here (stock and main: a later one, see above). The fifth phone's sample came 7 min after its Home, not 5: the disk count after its take ran slowly at load 41. The cgroups row uses that sample too.
- "Held" at rest is five held here, four held and one free before.
- The take was followed past simyard's 1200 s if a phone was still booting (it was not needed: every take finished within 1200 s).
- The use test started after a fixed 5 min settle (stock and main: right after the takes), and the releases waited for every reset to end before the 10 min settle.
- Home b is not a fresh home: `cache/jc-24C5049d` also holds the translations of its earlier work on v0.10.2 and v0.12.0, and `data/app` holds both x86Sim versions. The fixed part's translated code and launcher cells are not comparable.
- Disk "about an hour on" is 68 min after the fifth phone reached Home.
- Disk reads per phone could not be measured: the lab's user cgroups have no `io` controller (`cpu memory pids` only). Major faults come from each phone's `memory.stat`.
- The stopped-pool fourth take started at load 33.8. x86Sim's `pool up` booted nothing (no boot log for phone 4 after 08:39). simyard's check after it read the load back under 32 (31.6) and went on to `x86sim pool take`, which gave up after 11.8 s with no free phone; the end of its message was cut by the pass log. The same load refusal as in the first two passes, reached by another path.
- The idle watcher's new skip line shows booting phones held back ("its CPU not measured long enough yet"); none was frozen mid-boot.

**What the numbers point at:**
- Five iOS 27.3 phones on x86Sim v0.10.2 saturate this host at rest, stock or main. Every phone's homed and diagnosticd keep running, and #61 (x86Sim v0.12.0) fixes homed.
- On main, the idle watcher froze booting phones: phone 2 at 362 s, phone 3 at 393 s, phone 5 at 2154 s, mid-boot. That bug is fixed on #61's branch (7cbc7e5), not on main.
- On main, four released phones were held back by their resets and the watcher's busy and health rules on a saturated host; with x86Sim v0.12.0 and the branch series every reset ended in about 6 s and all five phones were frozen 37 to 48 s after a release, at 0 CPU.
- With v0.12.0 and the branch series, five held phones cost 106 s/min of host CPU at rest instead of 469 to 557, and five released cost 3.6.

**Not covered:**
- Five phones at Home 5 minutes after the fifth boot in stock and main, because the fifth take gave up in both passes.
- The fifth phone's boot time and its disk at take, in stock and main.
- Per-phone disk reads (no `io` controller in the user cgroups).
- A stopped-pool boot past the third phone in pass three (load refusal, see above).
- A stopped-pool boot past the third (stock) or fourth (main) phone, because admission refused it.
- One pass of each, on a rotating disk: boots and iowait would differ on an SSD.

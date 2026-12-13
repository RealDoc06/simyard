# Fidelity

AGENTS.md requirement 4: a screenshot or recording from a simyard phone must show what Apple's simulator shows. This
file is how we measure that, what the numbers are, and what still differs.

## Method

1. **Reference.** `fidelity-reference` (manual, macOS runner, Xcode 27.2, iOS 27.2 24B8117, iPhone 17 Pro) runs
   `scripts/ci/reference.sh`: boot, status bar fixed at 9:41, location pinned to Apple Park, then it waits out
   transient state (up to 10 min for the "Optimizing Search and Siri" row, up to 10 min for the Home widgets to
   draw), keeps Settings warm, and captures `home.png`, a 10 s `open-settings.mp4` (Settings opened by
   `App-prefs:`), `settings.png` and `general.png`. Each screenshot is retaken until two captures 2 s apart match.
   `manifest.json` lists every command and whether each wait succeeded.
2. **Candidate.** `scripts/fidelity-capture.sh OUT [DEVICE]` does the same on Linux: a pool phone by default, or a
   named x86Sim device.
3. **Compare.** `node scripts/fidelity-compare.ts REF OUT` scores each PNG whole and per named region (FFmpeg SSIM
   and the share of pixels off by more than 4 levels), with masks from `regions.json`. The recording is aligned on
   its first changed frame and scored frame by frame: animation length, distinct frames, per-frame SSIM, settled
   SSIM, and whether softened (blurred) frames appear on both sides. It writes `report.json` and a heatmap per file
   (`diff-*.png`: white differs, blue masked, red region outlines).

A pass means a viewer could not tell the two apart: per region SSIM at least 0.99 and at most 1% differing pixels;
for the recording, animation length within 2 frames, no fewer distinct frames than Apple minus 2, blur where Apple
blurs, every animation frame at least 0.95 and the settled frames at least 0.99. The report shows the numbers
either way.

Masks, the only content excluded, and why: the Calendar icon and widget (today's date), and the Maps widget (the map
around the phone's region; neither side's widget used the pinned simulated location during the capture).

## Rerun

```sh
gh workflow run fidelity-reference.yml --ref main
gh run download RUN_ID -n fidelity-reference-24B8117 -D ~/.local/share/simyard/fidelity/reference
scripts/fidelity-capture.sh ~/.local/share/simyard/fidelity/candidate          # pool phone
node scripts/fidelity-compare.ts ~/.local/share/simyard/fidelity/reference ~/.local/share/simyard/fidelity/candidate
```

To capture the widget-free pool for comparison:

```sh
SIMYARD_LEAN=1 scripts/fidelity-capture.sh ~/.local/share/simyard/fidelity/lean
node scripts/fidelity-compare.ts ~/.local/share/simyard/fidelity/reference ~/.local/share/simyard/fidelity/lean
```

Images stay under `~/.local/share/simyard/fidelity/`, never in the repo.

## Results (2026-12-04, devbox, CPU drawing)

Reference: run [47430480134](https://github.com/RealDoc06/simyard/actions/runs/47430480134). Its manifest says the
widgets drew after 12 s and the "Optimizing Search and Siri" row was still there after 632 s.

Columns: **before** is the capture made before this work (pool phone, island in screenshots, old capture script);
**pool** is a widget-free pool phone with Island suppression; **full** is a fresh phone with x86Sim's
`widgets` and `wallpaper` features on. SSIM / share of differing pixels, pass at 0.99 / 1%.

| Image | Region | before | pool | full |
|---|---|---|---|---|
| home | whole | 0.961 / 14.4% | 0.964 / 12.9% | **0.996 / 0.44%** pass |
| home | status bar | 0.932 / 20.0% | 0.989 / 0.72% | 0.989 / 0.72% |
| home | widgets | 0.977 / 10.8% | 0.977 / 10.8% | **0.995 / 0.77%** pass |
| home | icons | 0.868 / 46.1% | 0.868 / 46.1% | 0.998 / 1.09% |
| home | wallpaper | 0.997 / 0.44% | 0.997 / 0.44% | 0.997 / 0.03% pass |
| home | search pill | 0.997 / 0% | 0.997 / 0% | 0.997 / 0% pass |
| home | dock | 0.997 / 0.04% | 0.997 / 0.04% | 0.997 / 0.04% pass |
| settings | whole | 0.876 / 15.4% | 0.890 / 14.2% | 0.890 / 14.2% |
| settings | status bar | 0.767 / 20.0% | 0.985 / 0.73% | 0.985 / 0.73% |
| settings | title and account | 1.000 / 0% | 1.000 / 0% | 1.000 / 0% pass |
| settings | rows | 0.809 / 18.6% | 0.809 / 18.6% | 0.809 / 18.6% |
| settings | search bar | 0.973 / 21.7% | 0.973 / 21.7% | 0.973 / 21.7% |
| general | whole | 0.974 / 3.31% | **0.999 / 0.05%** pass | **0.999 / 0.05%** pass |
| general | status bar | 0.767 / 20.0% | 0.985 / 0.73% | 0.985 / 0.73% |
| general | back button | 1.000 / 0% | 1.000 / 0% pass | 1.000 / 0% pass |
| general | header card | 0.982 / 3.64% | 1.000 / 0.01% pass | 1.000 / 0.01% pass |
| general | rows | 0.988 / 2.06% | 1.000 / 0% pass | 1.000 / 0% pass |

Recording (`open-settings.mp4`, Settings warm, opened by `App-prefs:`):

| | Apple | before | pool | full |
|---|---|---|---|---|
| Animation length (frames at 30 fps) | 13 (0.43 s) | 30 | 117 (3.9 s) | 100 (3.3 s) |
| Lowest SSIM during the animation | | 0.886 | 0.755 | 0.756 |
| SSIM after both settle | | 0.957 | 0.957 | 0.956 |
| What a viewer sees | the card zooms out of the icon showing Settings | card zoom, then Settings | black card, black screen ~3.5 s | black card, black screen ~3 s |

The "before" recording used `launch` instead of `App-prefs:`, so it is not the same scenario; it is listed because it
is what the old capture produced.

## Pool verification (2026-12-05, devbox, CPU drawing)

The new iOS 27.2 template and its clone both had `widgets` and `wallpaper` enabled. Maps loaded during the
capture's widget wait. The widget-free opt-out and the new default were captured on the same host and scored
against the same Apple reference. Values are SSIM / share of differing pixels.

| Region | Widget-free pool | New default pool | New default result |
|---|---|---|---|
| Home whole | 0.9643 / 12.86% | 0.9964 / 0.36% | Pass |
| Home widgets | 0.9773 / 10.83% | 0.9952 / 0.77% | Pass |
| Home icons | 0.8685 / 46.07% | 0.9980 / 0.77% | Pass |
| Home wallpaper | 0.9970 / 0.44% | 0.9970 / 0.03% | Pass |
| Home status bar | 0.9894 / 0.72% | 0.9894 / 0.72% | Clock offset (fixed by 0061, below) |
| Settings rows | 0.8091 / 18.55% | 0.8091 / 18.55% | Progress row absent |
| General whole | 0.9990 / 0.05% | 0.9990 / 0.05% | Pass |
| General status bar | 0.9848 / 0.73% | 0.9848 / 0.73% | Clock offset (fixed by 0061, below) |

The new default's URL-launch recording still shows the black card. The comparison found 219 frames of motion
against Apple's 13, with a minimum SSIM of 0.755. The reference video ended before the candidate's settled
interval, so this run has no settled score. The capture and report are in
`~/.local/share/simyard/fidelity/default-27.2/`.

The iOS 27.3 beta 2 pool also rendered both widgets and live wallpaper. Against the 27.2 Apple reference,
Home scored 0.9964 SSIM / 0.33% differing pixels, widgets 0.9952 / 0.77%, icons 0.9980 / 0.65%, and
General 0.9990 / 0.05%. The clock and Settings rows had the same scores as the new 27.2 pool. The black
card recurred by eye and in the URL-launch report. Minimum SSIM was 0.755 across a 481-frame interval,
including the wait for Settings to draw. The reference ended before the candidate's settled interval.
The beta captures and report are in `~/.local/share/simyard/fidelity/default-27.3/`.

The new default added 303 MiB of median phone-process PSS and 2.5 percentage points of one core in the
sequential idle samples. [BENCHMARKS.md](BENCHMARKS.md#idle-cost-of-home-screen-widgets-and-live-wallpaper)
records the sample ranges and the graphics helper separately.

## Launch card and progress row (2026-12-05, devbox, patch set `6c8a33ba`)

Patches 0020 (splashboardd) and 0021 (knowledge services and dasd), pool phones, against the same Apple reference.
**Before** is the 27.2 default pool above. SSIM / share of differing pixels.

| | before 27.2 | after 27.2 | after 27.3 beta 2 |
|---|---|---|---|
| Settings whole | 0.890 / 14.2% | **0.999 / 0.05%** pass | **0.999 / 0.05%** pass |
| Settings rows | 0.809 / 18.6% | **1.000 / 0.00%** pass | **1.000 / 0.00%** pass |
| Home whole | 0.996 / 0.36% | 0.996 / 0.27% | 0.996 / 0.38% |
| General whole | 0.999 / 0.05% | 0.999 / 0.05% | 0.999 / 0.05% |
| "Optimizing" row | absent | present after 637 s | present after 631 s |
| Recording: frames in motion (Apple 13) | 219 | 70 | 53 |
| Recording: lowest SSIM during the zoom | 0.755 | 0.871 | 0.874 |
| Recording: SSIM once settled | (none) | 0.999 | 0.998 |
| Recording: card | black, then black ~3 s | Settings' launch screen, Settings ~1.2 s later | Settings' content |

The recording still fails on length: the zoom runs at this CPU's speed. The captures and reports are in
`~/.local/share/simyard/fidelity/after-27.2/` and `~/.local/share/simyard/fidelity/after-27.3/`.

## Main plus 0023 (2026-12-07, lab, iOS 27.3 beta 2, CPU drawing)

Main (58b4a47) plus patch 0023, shims 0060 and 0061, a pool phone erased, booted once, then booted warm and
captured with host load under 3. Same Apple reference (iOS 27.2). SSIM / share of differing pixels.

| Screen | Whole | Lowest region | Under 0.99 |
|---|---|---|---|
| Home | 0.9969 / 0.30% | widgets 0.9952 / 0.77% | none |
| Settings | 0.9999 / 0.00% | search bar 0.9991 / 0% | none |
| General | 1.0000 / 0.00% | back button 0.9997 / 0% | none |

Masked on Home, as before: the Calendar icon and widget (today's date) and the Maps widget (the host's region).
"Optimizing Search and Siri" was still there after 632 s, as on Apple's (632 s).

Recording (`open-settings.mp4`, Settings warm, opened by `App-prefs:`): 52 frames of motion against Apple's 13,
lowest SSIM during the zoom 0.874, 0.999 once settled, blur on both sides. The card shows Settings' content, as on
Apple's. It fails on length only: the zoom runs at this CPU's speed (item 5). The captures are in
`~/logs/c/fid-6/` on the lab.

A runtime mount that has gone bad shows up first as wrong drawing, not as a failed boot: on a mount over a day old
the clock came out without its narrow space (1 pt right) and a phone first booted on it kept a purple wallpaper
instead of Apple's amber (Home 0.973). The cause was apfs-fuse's inode generation, fixed by #57; a phone erased and
booted on a fresh mount drew Apple's wallpaper again. So a fidelity difference that appears on a mount older than a
day is checked against the mount first (`scripts/runtime.sh unmount` and `mount`, then capture again).

## R1-C: template trim, sign-off for main (2026-12-13, lab, iOS 27.3 beta 2, CPU drawing)

Two questions. Does patch 0072 (trimming a stopped pool template) change what a phone shows? Does merged main still
match Apple's reference?

**How.** Build B: x86Sim v0.12.0, `main` (`01be8a2`) plus patch `0072` at `cbb302a`, with `X86SIM_IDLE_FREEZE=0`
and `X86SIM_AOT_AUTOUPDATE=0`. One template was booted once to Home and stopped. It produced untrimmed clones b1
and b2 (b3 was cloned later from unbooted b2) and, after 0072's trim, clones t1 and t2. Phones ran one at a time
from a cold boot. Captures: Home at 60, 180 and 600 s after Home; Settings at 30 and 180 s after opening it by URL,
with the 10 s `open-settings.mp4`; General at 10 and 60 s. t2 captured Home at 60 and 180 s only. b1's Settings
capture failed on a recorder bug; the remaining phones ran with #76's one-line fix from a lab copy.

For lab-to-lab pairs, a trimmed phone fails a region only when it fails the bar (0.99 / 1%) and differs from a b
phone by more than the worst b-b pair at the same moment. The only mask is the clock, pinned at 9:41 on both sides;
widgets are not masked because all phones ran on the same host and day. The `.aot` image (sha256 `1b7d675f`) stayed
identical throughout; `.map` and `.map.idx` were built by b1's boot and stayed identical after every phone from b1
on.

The lab's MemTotal moved during every phone's run: 6.3 GB on b1 (23.9 to 17.6 GB) and 1.9 to 3.3 GB on the other
four, spanning 17.1 to 23.9 GB across the five phones (flagged). MemAvailable never went under 9.96 GB, so every
phone passed Neon's memory rule (accept at 6 GB or more, flag any MemTotal move).

**0072: dropped ([#72](https://github.com/RealDoc06/simyard/pull/72), closed).** It saves 32,405,784 bytes (32.4 MB)
once per template (475.3 to 442.9 MB, over half of it `var/db/lsd`, 16.7 MB to 12.6 KB) and nothing on clones. It
shows late icons and slower boots:

| | untrimmed | trimmed |
|---|---|---|
| Boot to Home | b1 373 s, b2 555 s, b3 380 s | t1 662 s, t2 698 s |
| Settings at 30 s (b2 and b3 identical) | 1.0000 / 0.00% | t1 whole 0.9907 / 2.38%, rows 0.9848 / 3.21%, search bar 0.9979 / 7.33%: FAIL (icon placeholders) |
| Settings at 180 s | 1.0000 / 0.00% | t1 1.0000 / 0.00% |
| General rows at 10 s, 60 s | 1.0000 / 0.00% | t1 0.9951 / 1.24% FAIL, then 1.0000 |
| Home at 180 s | worst b-b: icons 1.0000 / 0.48%, dock 1.0000 / 0.00%, whole 0.9760 / 7.59% | t2 icons 0.8951 / 41.21%, dock 0.9793 / 8.25%, whole 0.9750 / 9.94% (0.9510 / 17.44% against b2): FAIL; t1 passes |
| Home at 600 s | | t1 passes every region |
| Recording, lowest motion SSIM | b2-b3 0.9060 | t1 0.9027 against b2 (FAIL), 0.9060 against b3 (within floor) |

On b3's saved cache snapshots, 15 new `.isdata` icon files (and 6 metadata/Metal-cache updates) were written
between the Settings open and 30 s later; post-run lab inspection counted 19 icon-cache files in that window on b2
and b3 against 2 on t1 (not saved before device cleanup). This is consistent with removing the LaunchServices
`.csstore` files, though not proven as the only cause (the `.csstore` files had already been rebuilt before Home).
Neon ruled 0072 dropped: slower icon fill-in fails the fidelity rule, and what is left without `var/db/lsd` is too
small to justify a permanent patch.

**Sign-off for main against Apple's reference** (iOS 27.2 24B8117, as above). b1, b2 and b3 are main's path.
Settled moments:

| Screen | Whole | Status bar | Other regions |
|---|---|---|---|
| Home at 180 s and 600 s | 0.9960 to 0.9964 / 0.27 to 0.38% pass | 0.9893 / 0.72% | all pass, lowest widgets 0.9930 / 0.77% |
| Settings at 30 s and 180 s | 0.9990 / 0.05% pass | 0.9848 / 0.73% | all pass |
| General at 10 s and 60 s | 0.9990 / 0.05% pass | 0.9848 / 0.73% | all pass |

The status bar is the clock offset that 0061 fixes (below). 0061 builds an arm64 shim (under `host/openurl/`),
skipped on the lab by `apply-patches.sh` for lack of the iOS toolchain. The differing pixels are only the digits,
x 170 to 268. Shifting the candidate 1 pt (3 px) left drops Settings' 1,492 differing pixels to 0 within the
4-level tolerance, and leaves only minor wallpaper-gradient differences behind the digits on Home (0 differing
pixels on the digits themselves). The scores match devbox's before 0061 (2026-12-04 and 2026-12-05: Home 0.9894 /
0.72%, Settings and General 0.985 / 0.73% and 0.9848 / 0.73%). 0061's fix was measured on the lab on 2026-12-07
(0.998 / 0.00% and 1.000 / 0.00%, below), never yet on devbox; Neon accepted this sign-off for main, with 0061 to be
verified once on devbox where the shim builds.

Two captures are not like for like with the reference:
- **Home at 60 s.** Icons are still drawing: whole 0.9693 to 0.9733, icons 0.9037 / 38.41%, dock 0.9465 to 0.9768.
- **The recording.** It is the first, cold open after boot, while the reference keeps Settings warm. Lowest motion
  SSIM: b2 0.8871, b3 0.8981.

**Still owed** (Neon's ruling), both in the final five-phone run:
- One held phone's Home capture at minute 75 (after 0071's live trim has fired) against its own Home before the
  first trim. It never ran here: `X86SIM_IDLE_FREEZE=0` was set on capture phones, so the idle watcher never
  started.
- A warm, second-open Settings recording.

**Capture timing**, host load (1 min) at each capture:

| Capture | b1 | b2 | b3 | t1 | t2 |
|---|---|---|---|---|---|
| Home 60 s | 24.7 | 21.9 | 22.6 | 21.2 | 24.0 |
| Home 180 s | 17.6 | 14.6 | 15.4 | 15.8 | 18.2 |
| Home 600 s | 8.1 | 6.7 | 3.0 | 4.5 | |
| Settings 30 s | | 10.0 | 7.2 | 6.5 | |
| Settings 180 s | | 6.7 | 4.0 | 5.6 | |
| General 10 s | | 6.9 | 4.7 | 6.0 | |
| General 60 s | | 5.4 | 2.3 | 6.1 | |

- **t1 against b1:** t1 ran lighter at Home.
- **t2 against b2:** t2 ran heavier (24.0 against 21.9, 18.2 against 14.6). So t2's Home result at 180 s leans
  against it.
- **Settings at 30 s:** t1 was the lightest of the three yet the only one to fail. Load does not explain it.
- **AOT maintain:** it finished before Home on every phone.

The captures and scores are in `~/.local/share/simyard/bench/r1c/` on devbox.

## The differences and their causes

1. **Dynamic Island in screenshots. Capture method. Fixed.** Apple's `simctl io screenshot` leaves the island out,
   its `recordVideo` keeps it (both visible in the reference). SpringBoard draws the island into the frame on both
   sides; CoreSimulator asks the Bridge to suppress it around a screenshot (`set_dynamic_island_suppressed`, routine
   1050 in x86Sim's docs/protocols/BRIDGE.md). simyard's `screenshot` now does the same through x86Sim's in-device
   Bridge client (`src/bridge.ts`), waits for the next published frame, captures, and restores the island. Skipped
   during a recording and on models without an island. The gateway now calls the same capture function directly
   with its resolved lease device. On iOS 27.2, a gateway PNG captured with its H.264 viewer connected matched
   the shared screenshot byte for byte. Against Apple General, the raw x86Sim PNG scored 0.767 SSIM / 20.00%
   differing pixels for the status bar. The gateway scored 0.985 / 0.73%, with the clock offset remaining.
   Whole General went from 0.985 / 1.30% to 0.999 / 0.05%. The raw PNG, shared PNG, gateway PNG and reports are
   in `~/.local/share/simyard/fidelity/default-27.2/gateway/`.
2. **Home screen widgets and wallpaper. Enabled by default for new simyard pools.** x86Sim's `widgets` feature is off by
   default (`cli/libexec/arm64/features-def.json`): chronod is not started, WidgetRenderer is parked before dyld
   (`boot/mod.rs`), and a fresh device gets SpringBoard's default layout with the widgets removed
   (`boot/prep.rs`, which also strips widgets from IconState.plist and DesiredIconState.plist at every boot).
   With the feature on, a fresh phone shows Apple's layout and its widgets draw within a minute: home whole 0.996,
   widgets 0.995, icons 0.998. x86Sim's `wallpaper` feature (PosterBoard) is also off by default; SpringBoard then
   shows the poster's saved snapshot, which matches Apple on Home (0.997 either way), but x86Sim notes StandBy's
   blurred backdrop needs it.
   **Earlier cost at rest beside a pool phone (6 samples over 2 min): 1.88 GB PSS and 90 processes with both on,
   0.80 GB and 53 processes without; idle CPU about 9% for both, with occasional widget refresh spikes.** x86Sim
   rates them 750 MB (widgets) and 207 MB (wallpaper). simyard enables both features before the new template's
   first boot. The previous pool ID and its widget-free IconState.plist remain usable with `SIMYARD_LEAN=1`.
   Set the same variable when starting the gateway to offer those pools.
3. **"Optimizing Search and Siri". Fixed (patch 0021).** Settings shows the row from
   `SpotlightKnowledge.PipelineCompleteness`, which asks `com.apple.spotlightknowledged`, the updater's Mach service.
   x86Sim's iOS job set had neither knowledge job, nor `dasd`, which runs the updater's post-install task that first
   computes the completeness (x86Sim started dasd only with its Mac model relay). The patch adds the three jobs and
   keeps the updater and dasd out of x86Sim's idle kill: restarted on demand, the updater answered after Settings had
   gone ("missing sender entitlement"). The updater reports `visibleWithoutPercentage`, level minimal, as on a fresh
   Apple phone, and the row stayed for the capture's whole 637 s wait (Apple's: 632 s). It goes away when dasd's
   8 h completeness task (`settings-ui-pipeline-completeness`, first window 6.4 to 8 h after first boot) finds the
   pipelines done; that was not observed here. The query answers 5 to 20 s after Settings launches on devbox, so the
   capture checks after 20 s. Cost and evidence: [SERVICES.md](SERVICES.md#added-to-x86sims-set).
4. **Wallpaper and glass. No difference.** The low lower-half score was the icon grid sitting where Apple's second
   icon row is (no widgets). Wallpaper 0.997, search pill 0.997, dock glass 0.997 in every column.
5. **Recording. Black card fixed (patch 0020); speed-bound difference open.** SpringBoard asks splashboardd
   (`com.apple.splashboard.launchimage`) for a generated launch image on every launch by URL and every cold launch,
   and waits 2 s. x86Sim's iOS job set had no splashboardd, so the request failed ("cannot get endpoint") and the
   zoom showed a black card, then black until Settings drew. With the job added, x86Sim's idle kill reclaimed
   splashboardd after 30 s and its restart (2.2 to 2.3 s here) still missed the 2 s wait; the patch keeps it
   resident. Logs and recordings of each step (`trace-url`, `fix-url`, `fix2-url`, `fix3-url`) are in
   `~/.local/share/simyard/fidelity/gapA/`. The card now shows Settings' generated launch screen (white), then
   Settings fades in about 1.2 s later. Apple's card shows Settings' content because its
   app draws its first frame inside the 13-frame zoom; here that takes over a second of CPU. Faster first frames
   (translation and drawing speed) would close it, not a service change. A phone's first cold launch after a boot
   still missed the wait while splashboardd started (2.3 s under the JIT); patch 0023 starts it at boot instead of on
   demand as Apple ships it (lab, 5 fresh boots each way: Settings' first launch timed out 5 of 5 before, 0 of 5
   after; [SERVICES.md](SERVICES.md#splashboardd-at-boot)).
   Contacts' first cold launch is not a difference: Apple's own shows a black card too, 72 frames at 30 fps, and its
   SpringBoard logs the same `errSecCSBadResource` on a nib in Contacts' launch storyboard, then "bad launch image"
   (`fidelity-reference` with `scenario: first-launch`, run 47724085283). Apple's Settings shows its white launch
   image on its first cold launch, with no black frame.
   Separately, an accessibility query while Settings was suspended or in the background could kill Settings with
   SIGPIPE: x86Sim's `host/simax/simax.m` answered on a socket the host had already closed. Fixed by patch 0060
   (`SO_NOSIGPIPE` on the reader's connection, written to go upstream). Lab, 2026-12-06: a request left in Settings'
   socket by a client that closed at once, then Settings brought back; stock killed it 3 of 3 times (last exit
   SIGPIPE), patched it kept its pid 20 of 20 times (12 suspended, 8 in the background).

Also found:

- **General's icons.** The old capture took `general.png` while the row icons were still grey placeholders. The
  capture now waits until the screen stops changing; header card and rows went to 1.000.
- **Clock 1 pt to the right. Fixed by patch 0061.** Apple's simulator shows `status_bar --time 9:41` as "9:41"
  followed by U+202F (the space before "AM", kept when the marker is dropped); x86Sim passed "9:41" as given. The
  label was 1.67 pt narrower and the status bar centres it, so the clock sat 1 pt right (x 173 to 268 px against
  Apple's 170 to 265). Not the display: corner radius, periphery insets, safe area and MobileGestalt answers match,
  simfb's mask query is never called, and always-on-time changes nothing. Lab (iOS 27.3), shipped against patched,
  SSIM / differing pixels: Home status bar 0.989 / 0.72% to 0.998 / 0.00%, Settings and General status bar 0.985 /
  0.73% to 1.000 / 0.00%, no region lower. "21:41" now also shows "9:41" as Apple's does. Verified for en_US only;
  ISO dates are left as before (Apple's simctl refused the ones tried).
- **Icon rims.** The fresh default pool passed the icon region at 0.998 SSIM / 0.77% of pixels differing on 27.2
  and 0.998 / 0.65% on 27.3 beta 2. The archived standalone capture scored 0.998 / 1.09%.
- **Launch speed.** Settings opened by URL takes 3 to 4 s to draw on devbox against 0.4 s on the runner; the frames
  in between are what item 5 is about.

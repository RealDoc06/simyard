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
| Home status bar | 0.9894 / 0.72% | 0.9894 / 0.72% | Clock offset |
| Settings rows | 0.8091 / 18.55% | 0.8091 / 18.55% | Progress row absent |
| General whole | 0.9990 / 0.05% | 0.9990 / 0.05% | Pass |
| General status bar | 0.9848 / 0.73% | 0.9848 / 0.73% | Clock offset |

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
3. **"Optimizing Search and Siri". Open.** Apple's fresh simulator showed the row at the end of the 632 s
   wait. The iOS 27.2 Preferences binary calls `SpotlightKnowledge.PipelineCompleteness.currentStatus()` and
   chooses whether to show the row from its progress display state. The framework queries
   `com.apple.spotlightknowledged`. The runtime registers that Mach service in
   `com.apple.spotlightknowledged.updater.plist`, which also declares the Settings pipeline-completeness
   post-install task. Both knowledge jobs ship in 27.2 and 27.3 beta 2. x86Sim omits them from its standard
   jobs, and the 27.2 pool's generated launch directory confirms the omission. The standard job set includes
   `searchd`, `corespotlightservice` and `assistantd`. The updater's background task also needs to be
   scheduled. x86Sim's standard jobs omit the scheduler (`dasd` runs only with its Mac model relay).
   Compare the Settings root and settled recording after both manifests confirm the row is absent.
   Until then, keep reporting the raw scores and flag the first-boot state mismatch. The current reference
   shifts every row below the progress card, so the existing scores are 0.809 SSIM for Settings rows
   and 0.957 for the settled recording.
4. **Wallpaper and glass. No difference.** The low lower-half score was the icon grid sitting where Apple's second
   icon row is (no widgets). Wallpaper 0.997, search pill 0.997, dock glass 0.997 in every column.
5. **Recording. Open.** Apple's warm launch zooms a card showing Settings' saved snapshot and
   settles in 13 frames. simyard's card is black from its first frame, then the screen stays black for about 3 s
   until Settings draws its first frame. Settings stays alive in the background (same process before and after),
   and its snapshots exist in `Library/SplashBoard/Snapshots/com.apple.Preferences`. Both saved AAPL files
   decoded offline using the installed LZFSE and ASTC libraries. They contain legible light and dark Settings
   screens. x86Sim's `linux/arm64jit/astc.cpp` describes the snapshot path through ImageIO's libate decoder,
   which runs on the CPU. SpringBoard also logged a native 1206 × 2622 ASTC decode on 27.2. The archived
   bundle-launch recording shows a populated card on the same renderer. Repeated on the new 27.2 pool phone,
   with the same Settings process before and after each launch:

   | Trigger and preparation | Frames | Minimum animation SSIM | Settled SSIM | Card |
   |---|---:|---:|---:|---|
   | Apple `App-prefs:` after closing Safari | 13 | | | Settings visible |
   | simyard bundle launch from Home | 98 | 0.880 | 0.957 | Settings visible |
   | simyard `App-prefs:` from Home | 102 | 0.755 | 0.957 | Black |
   | simyard `App-prefs:` after closing Safari | 84 | 0.756 | 0.957 | Black |

   The trigger matters on the same renderer, and matching Apple's Safari warm-up leaves the black card.
   The card was also black when sending the URL through `x86sim openurl` (0.756 minimum SSIM) and
   `x86sim open --after none` (0.761). Both bypass the accessibility wait. The regular `open` scored
   0.756 in the same run. The captures and snapshot-file access log are in
   `~/.local/share/simyard/fidelity/url-dispatch-27.2/`.
   Trace the snapshot selected by SpringBoard and its IOSurface on the two launch routes to distinguish
   missing snapshot selection from a missing or invalid texture upload. The recordings, reports and sampled
   frames are in `~/.local/share/simyard/fidelity/default-27.2/launch-paths/`. Apple's 13 frames have no
   softened frame. simyard's slower zoom shows Home softening behind the card.

Also found:

- **General's icons.** The old capture took `general.png` while the row icons were still grey placeholders. The
  capture now waits until the screen stops changing; header card and rows went to 1.000.
- **Clock 1 pt to the right. Open.** In General, the 242 × 120 px clock crop scores 0.973 SSIM at the original
  positions and 1.000 after shifting the candidate crop by 3 px. x86Sim's `SFBDisplayGetMaskPath` returns NULL.
  Apple's SimFramebuffer includes a display-mask query, and the iPhone 17 Pro device type has a framebuffer-mask
  identifier and a 62 pt corner radius. The installed Xcode extraction contains the client framework. The matching
  mask resource is absent. Extract the mask from the user's Xcode package, supply it through simfb, and compare the
  clock again to establish whether that query controls the inset. The 3 px shift was applied only to the diagnostic
  crop.
- **Icon rims.** The fresh default pool passed the icon region at 0.998 SSIM / 0.77% of pixels differing on 27.2
  and 0.998 / 0.65% on 27.3 beta 2. The archived standalone capture scored 0.998 / 1.09%.
- **Launch speed.** Settings opened by URL takes 3 to 4 s to draw on devbox against 0.4 s on the runner; the frames
  in between are what item 5 is about.

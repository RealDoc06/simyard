# Background services

simyard retains x86Sim's standard service set. The roles below are from
the pinned release. The original service inventory in PR #13 was recorded
on one iOS 27.2 phone. It does not show that removing a service preserves
behavior across apps.

| Process or service | Role |
| --- | --- |
| SpringBoard, backboardd, LaunchServices, RunningBoard | Home screen, compositor, input routing and app lifecycle |
| Darling server, launchd_sim | Mach IPC and guest process management |
| Wallpaper extensions, iconservicesagent | Home screen and app icon rendering |
| InputUI, kbd, indigohid | The keyboard and host input |
| iosurfaced, metalhostd, mtlvk | Surface sharing and Metal rendering |
| jetsam | Guest memory-pressure management |
| simaudio, mdnsresponder | Host audio and mDNS relay |
| locationd, assistantd, sharingd, assets and preference daemons | Guest framework behavior and system UI |

The optional launcher patch keeps the GPU helper out of per-phone resource
scopes. Phones sharing that helper keep their graphics service if a single
scope reaches its memory limit. KSM can share anonymous pages across device
processes when the host admin enables it. simyard needs no KSM privileges.

## Frozen while unused

No service is removed to save idle CPU. A phone nobody uses is frozen whole instead (patch `0030`, the cgroup
freezer on the phone's scope): every guest process and the phone's host helpers stop together, memory and open
apps are kept, and the next use thaws it. To the phone it is as if the Mac had slept. Numbers and the 2, 12 and
30 minute thaw checks are in `docs/BENCHMARKS.md`.

- A pool phone nobody holds is frozen 20 s after its reset. A leased phone is frozen after
  `X86SIM_IDLE_FREEZE` seconds (simyard sets 120) without a command, a recording or a viewer. A phone booted
  with `0` is never frozen. One watcher serves every phone and keeps the seconds it was started with, so another
  number of seconds takes effect once no phone runs.
- Every x86Sim command, MCP call, recording, live viewer and the pool's reset holds a shared lock on the phone
  while it runs and thaws it first. The watcher freezes only while it holds that lock exclusively, so a phone
  is never frozen under a command. Status commands (`simyard ls`) neither thaw a phone nor count as use.
- A phone that is busy (over half a core in the last 10 s) is left running until it has gone unused for 5 times
  its freeze time (10 minutes with simyard's 120 s, never less than 5 minutes), and a phone that is not healthy
  is never frozen.
- Uptime stands still while frozen (patch `0031`, in the translator): `mach_absolute_time` and every timer
  deadline built on it leave out the frozen time, as they do on a Mac that slept. Without this a thawed phone
  found every animation and uptime timer minutes late. The wall clock and `mach_continuous_time` keep counting.
  The launcher freezes nothing under a translator without this clock.
- Linux may drop a frozen phone's file pages when the host runs short of memory. Thawed like that, SpringBoard
  did not answer in time and iOS restarted it. The launcher notes the pages a phone had in memory when it
  freezes and reads the missing ones back before the thaw (nothing to read when nothing was dropped). A phone
  thawed like that can still answer late for a few seconds, so the x86Sim command that thawed it asks for the
  screen again for up to 20 s instead of failing (inside x86Sim's snapshot, patch `0030`; simyard's `screen`
  calls it once).
- x86Sim's jetsam helper counts only time the phone ran, so no daemon is killed for time spent frozen. The
  earlier attempt in this repo raced with actions and missed all three points above.

What a freeze changes, and what it does not: nothing is drawn or recorded while a phone is frozen, because a
recording or a viewer keeps it awake, so no capture spans a freeze. The wall clock is right after the thaw.
Timers pick up where they stopped; repeating timers do not replay missed ticks. An app that works by itself
between commands (a long download, a poll loop) makes no progress while frozen, and a network request left open
for minutes can be closed by its server. Set `X86SIM_IDLE_FREEZE=0` for such a run.

## Added to x86Sim's set

Patches `0020` and `0021` add four Apple daemons that x86Sim's iOS job set leaves out. Each one fixes something
visible, so none is trimmed. All four are on demand as Apple ships them. The patches also keep them out of
x86Sim's idle kill (jetsam `RESIDENT`), because a restart took longer than the client's wait. Cost was measured
on one idle iOS 27.2 phone on devbox as PSS and the share of one core over 60 to 120 s
(`~/.local/share/simyard/fidelity/gapB/cost-27.2-resident.jsonl`).

| Service | Why | PSS | CPU at rest |
| --- | --- | ---: | ---: |
| splashboardd | SpringBoard waits 2 s for a generated launch image on every cold launch and every launch by URL. Missing, or restarted after an idle kill (2.2 to 2.3 s here), the wait ran out and the app opened behind a black card | 9.4 MiB | 0.02% |
| spotlightknowledged.updater | Answers Settings' pipeline-completeness query: the "Optimizing Search and Siri" row. Restarted on demand, it answered after Settings had gone, so the row came late or not at all | 16.0 MiB | 0.02% |
| spotlightknowledged | The knowledge daemon the updater's pipelines report on. Started on demand; not running at rest | 0 | 0 |
| dasd | Runs the updater's post-install and 8 h completeness tasks. x86Sim started it only with its Mac model relay | 13.0 MiB | 0.23% |

Total is about 38 MiB per phone, under 3% of the 1,405 MiB median phone PSS in
[BENCHMARKS.md](BENCHMARKS.md). The completeness the row shows is computed by the updater's post-install task,
which dasd runs (the first `calculatedAt` follows that run). With the default idle kill, the updater was started
again for each Settings launch 35 s apart, and one query reached it after Settings had exited ("missing sender
entitlement"); splashboardd missed SpringBoard's wait. A dasd-free setup was not tried.

## Kept between installs

Patch `0042` keeps `installd` and `installcoordinationd` out of x86Sim's idle kill. They are Apple's own install
daemons, already in x86Sim's job set and started by the first install; the patch only stops x86Sim from killing
them after 30 to 60 s idle. Nothing on screen changes. Reason: installd treats every start as a reboot ("main:
Reboot detected") and its first install then waits in preflight: 11, 14, 57 and 74 s over four cold starts on iOS
27.3 beta 2, against 0.02 to 0.04 s over five warm ones. With the patch one installd (same pid) served 17
installs over 47 minutes on the lab VM, gaps up to 7 minutes. Cost once an install has happened, measured on the
lab VM: installd 11.4 MiB PSS, installcoordinationd 11.5 MiB PSS, no CPU at rest. A phone that never installs
does not start them.

[Original service inventory](https://github.com/RealDoc06/simyard/pull/13),
[x86Sim boot jobs](https://github.com/x86sim/x86sim/blob/v0.10.2/tools/launcher/core/src/boot/jobs.rs)

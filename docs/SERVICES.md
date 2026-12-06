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

No service is removed to save idle CPU. A phone that is free in its pool is frozen whole instead (patch `0030`,
the cgroup freezer on the phone's scope): every guest process and the phone's host helpers stop together, memory
is kept, and the next `take` thaws it. To the phone it is as if the Mac had slept. Numbers and the 2, 12 and 30
minute thaw checks are in `docs/BENCHMARKS.md`.

Who is frozen (`X86SIM_IDLE_FREEZE`):

- `free`, simyard's default: only a pool phone that is free and has finished its reset, 20 s after it. No app
  of anyone's runs on such a phone and nobody watches it. A phone whose lease is still present (even if its TTL
  has expired) or one given back without a finished reset (x86Sim's `pool release --reset none`, or a reset that
  failed to uninstall apps or return to Home) counts as held: the watcher never reaps leases or resets phones.
  Expired leases and dead holders are reaped by pool commands (`take`, `status`, `renew`, `up`), as in stock
  x86Sim. simyard always releases with a reset (`take` and `release` pass no reset mode, x86Sim's default is
  `apps`), so only a failed reset leaves such a phone.
- A phone someone holds is never frozen by default. Its apps, timers, downloads and notifications run on between
  commands as on Apple's simulator, and its idle CPU is what it was before these patches.
- A number of seconds is the opt-in "the phone sleeps between actions": a held phone is frozen as well, after
  that long without a command, a recording or a viewer. This changes how apps behave (see below), so it is never
  on unless the user sets it.
- `0` freezes nothing. The setting is kept per phone and follows the last command that named the phone, so `0`
  on any command reaches a phone that is already running; the one watcher per home (enforced by an exclusive
  lock on `var/idle-watch.lock`) reads each phone's setting every second.

How it stays safe:

- Every x86Sim command, MCP call, recording, live viewer, the pool's reset and a stop hold a shared lock on the
  phone while they run, and thaw it first. The watcher freezes only while it holds that lock exclusively and
  looks at the phone again under it, so a phone is never frozen under a command or during its shutdown. Status
  commands (`simyard ls`) neither thaw a phone nor count as use.
- Under that lock the watcher reads the phone's setting, stopping state and its place in its pool again, so a
  command that set `0`, a stop, or a `take` that came while it was probing the phone wins. The pool's health
  probes take the lock shared too and skip probing if acquiring the lock fails, so a phone is never probed
  without the lock and falsely called hung.
- A hold (`x86sim-ctl idle hold`) fails unless the phone is running, not stopping, locked, and reported running
  by the kernel (`cgroup.events`, not the request bit); simyard's own holds (viewer input, the video stream,
  recorder start, the island request) wait for x86Sim's exact `ready` line and fail otherwise. A freeze the
  kernel does not confirm within 5 s is taken back (waiting for `frozen 0` before closing the clock record) and
  tried again later, 30 s to 16 minutes apart, also across a restart of the phone.
- A `take` hands out a phone that answers, or fails. Until handover commits under the pool lock, the lease
  belongs to the taking process itself, so the pool frees it at once if that process dies. A stop marks the boot
  as stopping and invalidates any pending handover; right before committing under the pool lock, `take` verifies
  the pending lease is still its own and that the phone still runs and answers, clearing the pending lease if
  not. A thawed phone whose SpringBoard or input does not answer within 30 s is restarted only if the taker's
  pending lease is still intact and the phone is still running, never clobbering a later holder's lease.
- A process that dies or pauses in the middle leaves nothing wrong. The freeze is open in the clock's record
  from before the request until the kernel says the phone runs again, and a thaw recounts right before writing
  `"0"` to `cgroup.freeze`, so a dead watcher, a dead command, or a thaw paused before unfreezing loses no
  frozen time. `scripts/idle-crash-proof.sh` exercises these crashes and races live.
- A live viewer's video stream holds the phone awake itself. It does not depend on the watcher noticing that
  frames are wanted, so a dead watcher cannot leave a viewer on a frozen phone's last frame.
- A phone that is busy (over half a core in the last 10 s) is left running until it has gone unused for 5 times
  its freeze time (never less than 5 minutes), and a phone that is not healthy is never frozen.
- Uptime stands still while frozen (patch `0031`, in the translator): `mach_absolute_time` and every timer
  deadline built on it leave out the frozen time, as they do on a Mac that slept. Without this a thawed phone
  found every animation and uptime timer minutes late. The wall clock and `mach_continuous_time` keep counting.
  Each step of the record is one write, thaws of one phone go one at a time, and a freeze whose record is
  missing is noticed and counted from then on. The launcher freezes nothing under a translator without this
  clock.
- Linux may drop a frozen phone's file pages when the host runs short of memory. Thawed like that, SpringBoard
  did not answer in time and iOS restarted it. The launcher notes the pages a phone had in memory when it
  freezes and reads the missing ones back before the thaw (nothing to read when nothing was dropped). A phone
  thawed like that can still answer late (12 s and more were measured). So `take` hands a thawed phone on only
  once its SpringBoard and its input answer, and for 30 s after a thaw a screen read that fails is asked again
  and the phone is not called hung, whichever process did the thaw (patch `0030`).
- x86Sim's jetsam helper counts only time the phone ran, so no daemon is killed for time spent frozen. The
  earlier attempt in this repo raced with actions and missed the clock, the pages and the lock.

What a freeze changes for a held phone (the opt-in only): nothing is drawn or recorded while it is frozen,
because a recording or a viewer keeps it awake, so no capture spans a freeze. The wall clock is right after the
thaw. Timers pick up where they stopped; repeating timers do not replay missed ticks. An app that works by
itself between commands (a download, a poll loop, a countdown, a scheduled notification) makes no progress while
frozen and is late by the time frozen afterwards. Checked after 2, 12 and 30 minutes frozen: clocks, a 1 s
timer, a CSS animation, a tap, an app launch and a new network request. Not checked: a network request that is
open across the freeze (its server can close it), a notification that came due while frozen, and watchdogs
other than SpringBoard's. A free pool phone runs no app and has been reset, so none of this reaches it.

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

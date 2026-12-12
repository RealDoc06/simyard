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
  of anyone's runs on such a phone and nobody watches it. A phone whose lease ran out or whose holder died is
  not free yet: it stays awake until a pool command (`take`, `ls` through x86Sim's status, `release`) resets
  it, as before these patches. A phone given back without a finished reset (x86Sim's
  `pool release --reset none`, or a reset that could not remove an app) counts as held, because what its last
  holder left may still run. simyard always releases with a reset (`take` and `release` pass no reset mode,
  x86Sim's default is `apps`), so only a failed reset leaves such a phone. An `apps` reset of a phone that does
  not answer restarts it first and then removes the apps.
- A phone someone holds is never frozen by default. Its apps, timers, downloads and notifications run on between
  commands as on Apple's simulator, and its idle CPU is what it was before these patches.
- A number of seconds is the opt-in "the phone sleeps between actions": a held phone is frozen as well, after
  that long without a command, a recording or a viewer. This changes how apps behave (see below), so it is never
  on unless the user sets it.
- `0` freezes nothing, and so does any value that is not a number of seconds (`1e20` too). The setting is kept per phone and follows the last command that named the phone, so `0`
  on any command reaches a phone that is already running; the one watcher reads each phone's setting every
  second.

How it stays safe:

- Every x86Sim command, MCP call, recording, live viewer, the pool's reset and a stop hold a shared lock on the
  phone while they run, and thaw it first. The watcher freezes only while it holds that lock exclusively and
  looks at the phone again under it, so a phone is never frozen under a command or during its shutdown. Status
  commands (`simyard ls`) neither thaw a phone nor count as use.
- Under that lock the watcher reads the phone's setting and its place in its pool again, so a command that set
  `0` or a `take` that came while it was probing the phone wins. The pool's health probes take the lock shared
  too, so a phone is not frozen under a probe and then called hung.
- A command gets the phone only once the kernel says it runs (`cgroup.events`, not the request bit); simyard's
  own holds (viewer input, the video stream, recorder start, the island request) wait for x86Sim's `ready` line
  and fail otherwise. A freeze the kernel does not confirm within 5 s is taken back and tried again later, 30 s
  to 16 minutes apart, also across a restart of the phone. One that cannot be taken back either is not reported
  as frozen; its record stays open, so a freeze that completes late is still counted at the next thaw.
- A `take` hands out a phone that runs and answers, or fails. Until it is done the lease belongs to the taking
  process itself, so the pool frees it at once if that process dies. Its last step holds the phone, notes the
  boot (its launchd's start), waits until SpringBoard and input answer (up to 30 s), and then, still holding it
  and under the pool's lock, checks that the phone still runs, is that boot, and that the lease is still its
  own. The lease's time counts from there, not from the start of the wait. A stop removes the phone's scope note
  before anything else, so a take does not commit a phone whose stop has begun (one instant aside, see the known
  limits). A take that fails there gives back its own lease and nothing else; it resets and restarts nothing
  (a phone that hangs is restarted by the pool's own health check, as before), and tries another free phone
  before that one again.
- No phone is reset under a live hold because its lease ran out or it looks hung. A command, a recording or a
  viewer that still holds the phone keeps the pool from resetting it; the lease lapses once the hold is gone.
  An explicit `release` resets at once, as before. A device that is gone (a paired watch removed with
  `x86sim device delete`) holds nothing.
- A hold of a phone that is not running fails; it never says `ready`. So does a hold or a thaw the kernel does not
  confirm. `x86sim-ctl idle freeze` freezes only a phone whose SpringBoard and input answer, as the watcher does,
  because a frozen phone counts as healthy in the pool's status. So does a hold that cannot take the
  phone's lock: without it the watcher could freeze the phone under the command.
- A phone booted without a scope (`X86SIM_IO_MAX=0`, or no user systemd) works as before and is never frozen.
- A process that dies in the middle leaves nothing wrong. The freeze is open in the clock's record from before
  the request until the kernel says the phone runs again, so the next thaw counts whatever a dead watcher or a
  dead command left uncounted. The count is repeated as the last thing before the thaw request, so a thaw that
  stood still in between loses nothing. `scripts/idle-crash-proof.sh` kills the watcher right after its freeze
  request and a `take` between counting and thawing, stops a thaw and a take in the middle, and checks what
  the next command finds.
- The watcher only freezes and thaws. It resets no phone and starts nothing, and only one runs per install
  (a lock), however it was started.
- A live viewer's video stream holds the phone awake itself. It does not depend on the watcher noticing that
  frames are wanted, so a dead watcher cannot leave a viewer on a frozen phone's last frame.
- A phone that is busy (over half a core in the last 10 s) is left running until it has gone unused for 5 times
  its freeze time (never less than 5 minutes), and a phone that is not healthy is never frozen.
- Uptime stands still while frozen (patch `0031`, in the translator): `mach_absolute_time` and every timer
  deadline built on it leave out the frozen time, as they do on a Mac that slept. Without this a thawed phone
  found every animation and uptime timer minutes late. The wall clock and `mach_continuous_time` keep counting.
  Each step of the record is one write, thaws of one phone go one at a time, and a freeze whose record is
  missing is noticed and counted from then on. The launcher freezes nothing under a translator without this
  clock. The record (`<device>/.idle.clock`) has two readers: the translator, for every guest process's uptime
  clock and timer deadlines, and `x86sim-ctl idle status`, which prints it. A free phone needs it as much as a
  held one: SpringBoard's own animations, timers and watchdogs run on that clock.
- Linux may drop a frozen phone's file pages when the host runs short of memory. Thawed like that, SpringBoard
  did not answer in time and iOS restarted it. The launcher notes the pages a phone had in memory when it
  freezes and reads the missing ones back before the thaw (nothing to read when nothing was dropped). A phone
  thawed like that can still answer late (12 s and more were measured). So `take` hands a thawed phone on only
  once its SpringBoard and its input answer, and for 30 s after a thaw a screen read that fails is asked again
  and the phone is not called hung, whichever process did the thaw (patch `0030`).
- x86Sim's jetsam helper counts only time the phone ran, so no daemon is killed for time spent frozen. The
  earlier attempt in this repo raced with actions and missed the clock, the pages and the lock.

Known limits, none of them in normal use:

- The clock's record opens just before the freeze request and is stamped again when the kernel confirms it. A
  watcher or command that is kept off the CPU between the two and then dies at exactly that step leaves the
  earlier stamp, so the next thaw also takes off time the phone ran: its uptime clock can step back by that long
  (normally microseconds).
- A hold that comes between the pool's check that an expired lease is unused and the start of its reset worker
  can have that reset (the lease's apps removed, Home) run under it. Without these patches an expired lease was
  reset with no such check at all.
- Until a take is done, its lease is marked with the taking process's id. Two takes inside one process (x86Sim's
  own MCP server) cannot be told apart by it; simyard runs each take in a process of its own.
- x86Sim's own MCP server resolves the implicit phone of `app_launch` once for the hold and once for the call,
  so with phones changing in between it could wake one and act on another. simyard always names the phone.
- A direct `x86sim stop` of a free pool phone that starts in the instant between a take's last check and its
  commit hands out a phone that is stopping; its holder's first command then fails with "is not running". Only an
  explicit stop of a pool phone during someone's take does this; simyard stops phones only through the pool.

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
visible, so none is trimmed. Three are on demand as Apple ships them; splashboardd starts at boot (patch `0023`,
below). The patches also keep them out of x86Sim's idle kill (jetsam `RESIDENT`), because a restart took longer than
the client's wait. Cost was measured on one idle iOS 27.2 phone on devbox as PSS and the share of one core over 60
to 120 s (`~/.local/share/simyard/fidelity/gapB/cost-27.2-resident.jsonl`).

| Service | Why | PSS | CPU at rest |
| --- | --- | ---: | ---: |
| splashboardd | SpringBoard waits 2 s for a generated launch image on every cold launch and every launch by URL. Missing, started by that request, or restarted after an idle kill (2.2 to 2.3 s here), the wait ran out and the app opened behind a black card | 9.4 MiB | 0.02% |
| spotlightknowledged.updater | Answers Settings' pipeline-completeness query: the "Optimizing Search and Siri" row. Restarted on demand, it answered after Settings had gone, so the row came late or not at all | 16.0 MiB | 0.02% |
| spotlightknowledged | The knowledge daemon the updater's pipelines report on. Started on demand; not running at rest | 0 | 0 |
| dasd | Runs the updater's post-install and 8 h completeness tasks. x86Sim started it only with its Mac model relay | 13.0 MiB | 0.23% |

Total is about 38 MiB per phone, under 3% of the 1,405 MiB median phone PSS in
[BENCHMARKS.md](BENCHMARKS.md). The completeness the row shows is computed by the updater's post-install task,
which dasd runs (the first `calculatedAt` follows that run). With the default idle kill, the updater was started
again for each Settings launch 35 s apart, and one query reached it after Settings had exited ("missing sender
entitlement"); splashboardd missed SpringBoard's wait. A dasd-free setup was not tried.

### splashboardd at boot

Apple's job for it carries `MachServices` (`com.apple.splashboard.launchimage`), `EnablePressuredExit` true,
`ExitTimeOut` 1, `POSIXSpawnType` Adaptive and `UserName` mobile, and no `RunAtLoad` or `KeepAlive`: launchd starts it
at the first request. Patch `0023` adds `RunAtLoad` true and `KeepAlive` `{SuccessfulExit: false}`; the rest is as
Apple ships it. Reason: the first request after a boot started the daemon, which took 2.3 s under the JIT (load 25,
lab), so SpringBoard's 2 s wait ran out ("Request to splashboardd has timed out", snapshot error 8) and the first
launch of an app opened behind a black card. Already running it answered in about 0.95 s. Started at load it
aborted in its warm-up in 4 of 5 boots ("Unable to query displays from server"), because the display server did
not answer yet; started on demand after Home it never did (0 of 5). `KeepAlive` started it again 8 to 17 s later and
that start stayed up, 2 to 10 minutes before Home. A clean exit is not restarted.

What the abort leaves: no crash report (nothing new in the phone's `Library/Logs/CrashReporter` or anywhere else
in its data). The only trace is about 50 lines of x86Sim's translator backtrace in the job's own log,
`data/var/log/com.apple.splashboardd.log`, one of the job logs `simyard logs` lists. Apple's simulator writes no
such lines, so a developer reading that log would see them. Not taken: a start from the
launcher's own boot steps once backboardd's display answers, which would remove the abort; launchd's job keys
cannot express that order.

What it does not fix: on devbox (iOS 27.2, under memory pressure) the running daemon answered in 1.46 and 1.75 s,
close to the 2 s limit, and one request timed out at 2.48 s with splashboardd up for minutes and SpringBoard itself
seconds behind. So on a loaded host the wait can still run out. The logs could not say why; next time take
splashboardd's `VmSwap` and `/proc/vmstat` `pswpin` just before and after the launch, and a timestamped `log stream`
of splashboardd.

Cost: the daemon now runs from boot on every phone instead of from the first app launch. Lab, iOS 27.3: PSS 24 to
26 MiB, 0 to 1 tick of CPU in 60 s at rest (under 0.02% of a core). It stays up: launchd may stop it under memory
pressure (`EnablePressuredExit`), x86Sim's idle kill leaves it (`RESIDENT`), and the same process answered
Calendar's first launch 20 minutes after boot. If launchd ever stops it cleanly, the next request starts it on
demand as before.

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

## Trimmed between leases

`simyard release` trims the released phone's os_log store (`/var/db/diagnostics`) to its newest 8 MB per book,
and always keeps a book's two newest files (`src/logstore.ts`). logd keeps running and keeps writing. A patch set
with a live trim in x86Sim's idle watcher (`patches/0071`) applies the same 8 MB cap every 10 minutes during a lease
too; without it the store grows during a lease up to logd's own limits and is trimmed at the release. For the next holder,
`log show` and OSLogStore inside the phone reach less far back into the time before its lease, which a released
phone's reset is meant to put behind it anyway. `simyard logs` reads x86Sim's per-app files, not this store.
Checked live on the lab by trimming to 1 MB per book under a running phone: logd went on writing, `simyard logs`
worked, the home screen was complete.

## Trimmed from the pool template

Once a pool template stops after its first boot and before any clone is copied, `prepare_template` (`patches/0072`)
empties `var/log`, `var/run`, `tmp`, and `var/db/diagnostics`, removes LaunchServices `.csstore` files in `var/db/lsd`,
and deletes the rebuildable Spotlight (`index.spotlightV2`, `CoreSpotlight/Priority`,
`SpotlightKnowledgeEvents/index.V2/embedding_cache`), Core ML (`com.apple.e5rt.e5bundlecache`), and widget timeline
(`SystemData/com.apple.chrono/timelines`) caches. `var/db/uuidtext`, `Containers` (except widget timelines), and
`Library/Preferences` stay intact so clones keep CoW-shared format strings and app/system state. Each clone recreates
its own logs, LaunchServices databases, and caches on boot. Visual check pending (R1-C).

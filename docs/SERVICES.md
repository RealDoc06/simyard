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

The proposed freezer stopped a leased phone after 15 seconds of CLI or MCP
inactivity, and stopped a released phone after pool reset. The activity
marker and frame-ring deadline checks raced with actions and gateway leases.
Freezing stopped guest and selected host tasks while Linux clocks, sockets
and the external encoder continued. Timers could expire, an animation could
skip ahead, and a request could time out. Resetting jetsam when it missed a
poll left other watchdogs and elapsed-time behavior in place. simyard no
longer pauses these processes, and the Device panel and recorder can use
leased phones without needing to coordinate a thaw.

## Opt-in: pool phones skip the wait in sync calls

`SIMYARD_POOL_SKIP_SYNC=1` (patch 0046, off by default) makes `fsync`, `fdatasync` and `sync` return 0 at once in
a pool clone's processes. Darling maps `F_FULLFSYNC` to `fsync` and `F_BARRIERFSYNC` to `fdatasync`, so both are
covered. `syncfs` and `sync_file_range` are left to the kernel: sampled boots never waited in them. Known
differences an app can observe while the host stays up:

- `fsync` on a pipe or socket returns 0 where the kernel returns EINVAL.
- `fsync` on a closed positive descriptor returns 0 where the kernel returns EBADF. A negative descriptor still
  fails with EBADF.
- A disk write error that the kernel would return from `fsync` or `fdatasync` (EIO, ENOSPC at write-back) is hidden:
  the app is told its data is safe. The calls also no longer wait for the data to reach the disk.

After a host restart, clean or not, no such clone boots again: every boot checks a marker beside its folder and
refuses with a message naming its pool. The user then deletes the pool (`x86sim pool down --delete --force --pool
<pool>`, README) and the next take builds it again. Nothing repairs a clone on its own.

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

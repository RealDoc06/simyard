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

[Original service inventory](https://github.com/RealDoc06/simyard/pull/13),
[x86Sim boot jobs](https://github.com/x86sim/x86sim/blob/v0.10.2/tools/launcher/core/src/boot/jobs.rs)

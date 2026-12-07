# GitHub Actions

| Workflow | Trigger (UTC) | Cache | Run by hand |
| --- | --- | --- | --- |
| ci | Code changes on PRs and pushes to main | pnpm store | `pnpm lint && pnpm typecheck && pnpm test` |
| runtime-watch | Daily 04:23 and manual | pnpm store | `gh workflow run runtime-watch.yml` |
| upstream-watch | Daily 05:23 and manual | pnpm store | `gh workflow run upstream-watch.yml` |
| fidelity-reference | Manual | None | `gh workflow run fidelity-reference.yml` (`-f scenario=first-launch`: first cold launches) |
| boot-smoke | Nightly 03:41 and manual | pnpm store and runtime DMG by build | `gh workflow run boot-smoke.yml` |
| release | Tags matching `v*` and manual dry runs | pnpm store | `gh workflow run release.yml -f dry_run=true` |

Runtime-watch publishes Apple's catalogue on the data branch. Upstream-watch checks the pins. Both can open issues. Release tests the checked-out tag and attaches a `pnpm pack` source tarball with generated notes. Manual dry runs list the tarball contents.

## Runner budget

Checked 2026-12-04. Standard public Ubuntu 24.04 runners have 4 CPUs, 16 GB RAM and 14 GB advertised SSD space. Hosted jobs have a 6-hour ceiling and the repository's default cache allowance is 10 GB. Boot-smoke removes preinstalled toolchains first. Staged runtime installation needs about 16.6 GB for two archives plus the installer’s 9 GB reserve. The job caps execution at 100 minutes. [Runner specifications](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) and [Actions limits](https://docs.github.com/en/actions/reference/limits).

Boot-smoke restores only the already-compressed DMG (about 8.3 GB) with an exact build key. The hosted cache entry for 24C5049d is 8,868,243,822 bytes. The translation cache adds about 6 GB, so the runner rebuilds it. Apple's files stay out of artifacts. The job uploads its first home screen and recording. SpringBoard can still be populating app icons at this point. It reports boot to first home frame, phone PSS including the GPU helper, phone process count and decoded frames per ten seconds of capture, expressed as fps. x86Sim timestamps at 30 fps even when encoding falls behind. A stream copy corrects playback duration without changing the frames.

## Fidelity

The free arm64 `xcode-27` runner ships Xcode 27.2 and the iOS 27.2 simulator. The job creates an iPhone 17 Pro, preserves the default appearance and fixes the status bar. The artifact includes three native PNGs, a Settings launch movie and a command manifest. [Runner inventory](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md).

The job waits out transient state first (the "Optimizing Search and Siri" row, blank widgets) and records the outcome in `manifest.json`. How to download, capture on Linux and compare is in [FIDELITY.md](FIDELITY.md).

## Sample app

The public simulator runtime is sufficient to boot a phone. Compiling examples/Counter also needs the iOS SDK from an authenticated Xcode download with Apple ID and two-factor sign-in. A free ephemeral Linux runner has no provisioned SDK or interactive sign-in. A trusted self-hosted Linux runner with the SDK installed could run this job if Doc chooses to provision one.

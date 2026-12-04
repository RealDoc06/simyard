# Status

## Works
- PR checks (`ci`): lint, typecheck, unit tests on every PR and push to `main`.
- `src/catalogue.ts`: reads Apple's public simulator catalogue (no Apple ID) into a list of iOS runtimes, betas
  included. Checked against the live catalogue on 2026-12-04: 99 iOS runtimes, newest is iOS 27.3 beta 2 (24C5049d).

- `upstream-watch` (daily): compares the pins in `upstream.json` (x86Sim release, Darling, dynarmic and
  metal2vulkan fork heads) with upstream and keeps one rolling issue open while any pin is behind.
- `runtime-watch` (daily): publishes `runtimes.json` on the `data` branch and opens an issue per new iOS runtime.

## In progress
- Milestone 1: baseline of stock x86Sim v0.10.2 with iOS 27.2 (24B8117) on devbox, delegated to GPT Sol. It
  runs under a disk guard that stops the work if free space gets near the 8 GB floor.

## Blocked / needs Doc
- Nothing yet. Disk is the likely one, see below.

## Notes
- **Disk.** x86Sim's own docs say the iOS runtime is about 27 GB unpacked (45 GB while unpacking). devbox has
  28 GB free and we keep 8 GB free, so the budget is 20 GB. A plain install cannot fit: x86Sim keeps Apple's
  8 GB disk image and also a 15 to 19 GB unpacked copy. Being tried: serve the runtime read-only from a
  compressed image through FUSE (no root), never holding an unpacked copy. That is also the "one read-only
  runtime per iOS version" design we want anyway.
- **iOS 27.3 beta.** x86Sim v0.10.2 ships placement tables and training profiles for 27.0, 27.1 and 27.2 only.
  The baseline uses 27.2. Booting 27.3 beta 2 (requirement 6) is a follow-up once the baseline works.
- **boot-smoke, sample-app, release workflows** come with milestones 2 to 4: they need a phone that boots on a
  runner (14 GB disk class, 10 GB cache) and that depends on the compressed runtime image.
- **iPadOS.** Apple ships one iOS simulator runtime that serves both iPhone and iPad. There is no separate iPadOS
  download, so `simyard ls` will show one runtime row and count iPhone and iPad devices under it.
- **devbox.** ext4 (no reflinks), 12 GB disk swap almost full, KSM off, user namespaces allowed, 8 GB RAM visible.

## Decisions
- 2026-12-04: build on x86Sim's pieces (GPL-3.0-or-later). Full fidelity, newest iOS incl. betas, 30 fps target.
- 2026-12-04: one package, no workspace, until a second package exists. Node runs the TypeScript directly (no
  build step). Biome for lint and format, Vitest for tests, ArkType at the boundaries.
- 2026-12-04: `runtimes.json` is published on a `data` branch, not in `main`, so the daily job never touches
  `main`'s history.

- 2026-12-04: `upstream-watch` opens an issue, not a pin-bump PR: the repo setting that lets Actions create PRs
  is off and an issue needs no setting change.

## sudo log
- none

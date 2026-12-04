# Status

## Works
- PR checks (`ci`): lint, typecheck, unit tests on every PR and push to `main`.
- `src/catalogue.ts`: reads Apple's public simulator catalogue (no Apple ID) into a list of iOS runtimes, betas
  included. Checked against the live catalogue on 2026-12-04: 99 iOS runtimes, newest is iOS 27.3 beta 2 (24C5049d).

## In progress
- Milestone 0: `runtime-watch` and `upstream-watch` workflows (delegated, one PR each).
- Milestone 1: reading x86Sim's docs and source to plan the baseline boot inside the disk budget.

## Blocked / needs Doc
- Nothing yet. Disk is the likely one, see below.

## Notes
- **Disk.** x86Sim's own docs say the iOS runtime is about 27 GB unpacked (45 GB while unpacking). devbox has
  28 GB free and we keep 8 GB free, so the budget is 20 GB. A plain install cannot fit. Being checked: what the
  27 GB is made of, and whether the read-only runtime can live in a compressed image (squashfs/erofs).
- **iPadOS.** Apple ships one iOS simulator runtime that serves both iPhone and iPad. There is no separate iPadOS
  download, so `simyard ls` will show one runtime row and count iPhone and iPad devices under it.
- **devbox.** ext4 (no reflinks), 12 GB disk swap almost full, KSM off, user namespaces allowed, 8 GB RAM visible.

## Decisions
- 2026-12-04: build on x86Sim's pieces (GPL-3.0-or-later). Full fidelity, newest iOS incl. betas, 30 fps target.
- 2026-12-04: one package, no workspace, until a second package exists. Node runs the TypeScript directly (no
  build step). Biome for lint and format, Vitest for tests, ArkType at the boundaries.
- 2026-12-04: `runtimes.json` is published on a `data` branch, not in `main`, so the daily job never touches
  `main`'s history.

## sudo log
- none

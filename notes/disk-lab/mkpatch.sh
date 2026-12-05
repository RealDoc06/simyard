#!/bin/bash
# mkpatch.sh: write the scratch tree's changes on top of main's patch set as patches/0050 and 0051
S=/tmp/claude-1000/-home-doc--t3-worktrees-simyard-t3-6bb9c130-f0b2285d5aabeb9b/9942c91b-a148-4fce-a6ef-2f539d9ca6a1/scratchpad
W=/home/doc/.t3/worktrees/simyard/t3-6bb9c130-f0b2285d5aabeb9b
{ printf 'Subject: [PATCH] pool: copy-on-write clones by default, without a second copy of the template\n\n'; git -C $S/x diff 7f7cc7b -- tools/launcher/core/src/pool.rs tools/launcher/core/src/pool_overlay.rs; } > $W/patches/0050-pool-cow-by-default-without-second-copy.patch
{ printf 'Subject: [PATCH] devlife: the namespace holder is no device'"'"'s boot process\n\ndarling-userns.sh starts its long-lived holder from the first darling command, with that command'"'"'s environment.\nWhen a device boot is that command the holder carries its A64_DEVICE, so erase, clone, save and upgrade\nrefuse that device ("stop the device first") until the machine restarts.\n\n'; git -C $S/x diff 7f7cc7b -- tools/launcher/core/src/devlife.rs; } > $W/patches/0051-namespace-holder-is-not-a-boot-process.patch
wc -l $W/patches/005*.patch

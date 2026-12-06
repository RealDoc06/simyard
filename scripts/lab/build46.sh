#!/usr/bin/env bash
# build46.sh: build and install the patch set of ~/wt/base into sy/base, then run the two unit tests of patch 0046
cd ~/wt/base; export SIMYARD_HOME=~/sy/base
s=$(date +%s); CARGO_BUILD_JOBS=8 scripts/apply-patches.sh apply 2>&1 | tail -3; echo "APPLY rc=${PIPESTATUS[0]} $(( $(date +%s) - s )) s"
scripts/apply-patches.sh status
T=~/sy/base/tmp/t46; rm -rf $T; mkdir -p $T; cp -a ~/sy/base/src/x86sim/. $T/ 2>/dev/null
cd $T && for p in ~/wt/base/patches/*.patch; do git apply $p || echo "FAIL $p"; done
cd tools/launcher && CARGO_TARGET_DIR=$T/target cargo test --locked --jobs 8 -p x86sim-core --lib -- elided_sync a_phone_is_torn 2>&1 | grep -E "^test |test result|error" | head -12
echo BUILD46DONE

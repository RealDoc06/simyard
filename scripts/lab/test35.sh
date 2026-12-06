#!/usr/bin/env bash
# test35.sh: patch 0046 (fixed) unit tests in the patched launcher source sent from devbox, sy/b build environment
base=~/sy/b; T=$base/tmp/t35; cd $T/tools/launcher
export PATH="$HOME/.cargo/bin:$base/tools/debian/usr/bin:$PATH" LD_LIBRARY_PATH="$base/tools/debian/usr/lib/x86_64-linux-gnu" CMAKE_ROOT="$base/tools/debian/usr/share/cmake-3.31" CARGO_HOME="$base/tools/cargo"
mkdir -p $T/build/release
CARGO_TARGET_DIR=$T/target nice cargo test --locked --jobs 4 -p x86sim-core --lib -- elided_sync a_clone_must_not_boot > $base/tmp/t35.out 2>&1; echo "cargo rc=$?"
grep -E "^test |test result|^error|^warning: unused" $base/tmp/t35.out | head -12
echo TEST35DONE

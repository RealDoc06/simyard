#!/usr/bin/env bash
# test46.sh: the two unit tests of patch 0046, in the patched launcher source sent from devbox, with the build
# environment scripts/apply-patches.sh uses (cmake and its libraries from the home tools folder).
base=~/sy/base; T=$base/tmp/t46s; cd $T/tools/launcher
export PATH="$HOME/.cargo/bin:$base/tools/debian/usr/bin:$PATH" LD_LIBRARY_PATH="$base/tools/debian/usr/lib/x86_64-linux-gnu" CMAKE_ROOT="$base/tools/debian/usr/share/cmake-3.31" CARGO_HOME="$base/tools/cargo"
CARGO_TARGET_DIR=$T/target cargo test --locked --jobs 4 -p x86sim-core --lib -- elided_sync a_phone_is_torn > $base/tmp/t46.out 2>&1; echo "cargo rc=$?"
grep -E "^test |test result|^error" $base/tmp/t46.out | head -12
echo TEST46DONE

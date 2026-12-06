#!/usr/bin/env bash
# build35.sh: sy/b gets main plus the reworked 0046 (no translator patch: the stock translator comes back from .orig)
cd ~/wt/p35; export SIMYARD_HOME=~/sy/b
bin/simyard release > /dev/null 2>&1; sleep 5; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force > /dev/null 2>&1
s=$(date +%s); CARGO_BUILD_JOBS=4 scripts/apply-patches.sh apply 2>&1 | tail -4; echo "APPLY rc=${PIPESTATUS[0]} $(( $(date +%s) - s )) s"
scripts/apply-patches.sh status; echo "status rc=$?"
J=~/sy/b/x86sim/data/app/0.10.2/darling/libexec/darling/usr/libexec/darling/libarm64jit.so; sha256sum $J | cut -c1-8; ls $J.orig 2>&1
echo BUILD35DONE

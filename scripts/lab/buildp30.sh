#!/usr/bin/env bash
# buildp30.sh: build and install the patch set of ~/wt/p30f into ~/sy/b
cd ~/wt/p30f; export SIMYARD_HOME=~/sy/b
s=$(date +%s); CARGO_BUILD_JOBS=8 scripts/apply-patches.sh apply 2>&1 | tail -5; echo "APPLY rc=${PIPESTATUS[0]} $(( $(date +%s) - s )) s"
scripts/apply-patches.sh status; echo "status rc=$?"
J=~/sy/b/x86sim/data/app/0.10.2/darling/libexec/darling/usr/libexec/darling/libarm64jit.so
sha256sum $J $J.orig | cut -c1-8; strings $J | grep -c "findImageMappedAt"
echo BUILDP30DONE

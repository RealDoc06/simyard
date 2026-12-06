#!/usr/bin/env bash
# chain5.sh: #35 final pass on sy/b: the patch's unit tests, then the patch set installed, then proof41.sh.
. ~/wt/q.sh
q; ~/wt/test35.sh
cd ~/wt/p35 && tar xf ~/wt/p35-final.tar
q; s=$(date +%s); CARGO_BUILD_JOBS=4 SIMYARD_HOME=~/sy/b scripts/apply-patches.sh apply 2>&1 | tail -2; echo "APPLY rc=${PIPESTATUS[0]} $(( $(date +%s) - s )) s"
SIMYARD_HOME=~/sy/b scripts/apply-patches.sh status; rc=$?; echo "status rc=$rc"
[ $rc = 0 ] && ~/wt/proof41.sh > ~/wt/proof41.log 2>&1; echo CHAIN5DONE

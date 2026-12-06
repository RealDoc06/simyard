#!/bin/bash
# e2e1.sh WT: one run of the live suite in home c from ~/wt/WT, load and io pressure before and after
cd ~/wt/$1 || exit 2
st() { echo "== $(date +%T) $1 head=$(cat .head) load=$(cut -d" " -f1-3 /proc/loadavg) io=$(awk "/^some/{print \$2}" /proc/pressure/io)"; }
st start
SIMYARD_HOME=~/sy/c SIMYARD_E2E=1 SIMYARD_E2E_APP=~/apps/Counter.app pnpm test src/device.e2e.test.ts; rc=$?
st "end rc=$rc"
exit $rc

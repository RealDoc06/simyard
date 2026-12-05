#!/bin/bash
# e2e.sh: the live suite in home c from ~/wt/d, up to three tries (the shared lab disk makes first boots time out)
cd ~/wt/d
for try in 1 2 3; do
  echo "== $(date +%T) try $try load=$(cut -d" " -f1 /proc/loadavg)"
  if SIMYARD_HOME=~/sy/c SIMYARD_E2E=1 SIMYARD_E2E_APP=~/apps/Counter.app pnpm test src/device.e2e.test.ts; then echo "== $(date +%T) suite passed on try $try"; exit 0; fi
done
exit 1

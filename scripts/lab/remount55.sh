#!/usr/bin/env bash
# remount55.sh: home b gets issue #55's apfs-fuse fix: rebuild (setup-tools.sh from main), then the runtime is
# unmounted and mounted again so it runs the new binary. Only outside other agents' windows, with no home b phone up.
. ~/wt/q.sh; cd ~/wt/pm; export SIMYARD_HOME=$HOME/sy/b
Q=$HOME/quiet-window
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
q; while other; do sleep 30; q; done
for p in $(pgrep -x SpringBoard); do grep -qa sy/b /proc/$p/environ && { echo "home b phone up: not remounting"; exit 1; }; done
echo "speed agent, home b apfs-fuse rebuild and remount (#55), until $(date -d "+15 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT
bash scripts/setup-tools.sh 2>&1 | tail -2; cat $SIMYARD_HOME/tools/apfs-build/patched; echo
bash scripts/runtime.sh unmount 24C5049d && bash scripts/runtime.sh mount 24C5049d && echo remounted
for p in $(pgrep -x apfs-fuse); do tr '\0' ' ' < /proc/$p/cmdline | grep -q sy/b && echo "apfs-fuse $p started $(ps -o lstart= -p $p)"; done
ls $SIMYARD_HOME/x86sim/data/runtimes/ios-27.3-24C5049d-arm64/RuntimeRoot/System/Library/LaunchAngels | head -2
echo R55DONE

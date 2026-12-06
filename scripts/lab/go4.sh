#!/usr/bin/env bash
# go4.sh: waits for x86Sim upkeep on sy/b to end, then runs run4.sh (quiet window, pairs, off switch)
while pgrep -f "[x]86sim-aot.*sy/b" > /dev/null; do sleep 15; done
echo "upkeep done $(date +%H:%M:%S)"; ls ~/sy/b/x86sim/cache/jc-24C5049d/*.aot
~/wt/run4.sh se841c81-1

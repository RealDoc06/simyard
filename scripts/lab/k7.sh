#!/usr/bin/env bash
# k7.sh: stops m7.sh (the phone stays up), then restarts the phone so every process starts without translator settings.
for p in $(pgrep -f "[m]7.sh"); do kill $p; done; sleep 1
cd ~/wt/pm; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
. ~/wt/q.sh; q; s=$(date +%s); timeout 900 node ~/wt/xb.mjs x86sim restart se841c81-1 --wait 600 | tail -2; echo "restart $(( $(date +%s) - s )) s"
for p in $(pgrep -x SpringBoard); do grep -q sy/b /proc/$p/environ && ps -o pid,lstart -p $p; done; echo K7DONE

#!/usr/bin/env bash
# run5.sh: after prep6.sh and x86Sim's boot upkeep, the #30 rerun in a quiet window: 12 pairs (pair5.py).
cd ~/wt/p30f; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0; Q=~/quiet-window
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
while pgrep -f "[x]86sim-aot.*sy/b" > /dev/null; do sleep 15; done; echo "upkeep done $(date +%T)"
while [ -e $Q ] && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; do sleep 60; done
echo "speed agent, #30 12 pairs, until $(date -d "+45 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT
s=$(date +%s); while [ $(( $(date +%s) - s )) -lt 900 ]; do
  awk '{exit !($1 < 8)}' /proc/loadavg && awk -F'[ =]' 'NR==1 {exit !($3 < 15)}' /proc/pressure/io && break; sleep 15; done
echo "window start $(date +%T) after $(( $(date +%s) - s )) s, $(st)"
timeout 2400 python3 ~/wt/pair5.py 12 p6 se841c81-1
echo "window end $(date +%T), $(st)"; echo RUN5DONE

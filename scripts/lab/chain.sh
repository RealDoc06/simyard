#!/usr/bin/env bash
# chain.sh: after proof35.sh, the last #35 pair in a quiet window, then the #30 rerun (prep6.sh, run5.sh).
while ! grep -q PROOF35DONE ~/wt/fb35.log; do sleep 30; done
sleep 900   # 15 min after the proofs before a window
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
while [ -e ~/quiet-window ] && [ $(( $(date +%s) - $(stat -c %Y ~/quiet-window) )) -lt 3600 ]; do sleep 30; done
s=$(date +%s); echo "speed agent, #35 pair 5, until $(date -d @$((s + 2700)) +%H:%M)" > ~/quiet-window
while ! { awk "{exit !(\$1 < 8)}" /proc/loadavg && awk -F"[ =]" "NR==1{exit !(\$3 < 15)}" /proc/pressure/io; } && [ $(( $(date +%s) - s )) -lt 900 ]; do sleep 10; done
echo "window 5 open $(date +%T) after $(( $(date +%s) - s )) s, $(st)"
~/wt/pair35.sh 5 5; rm -f ~/quiet-window; echo "window closed $(date +%T)"
echo CHAIN35DONE
~/wt/prep6.sh; sleep 900; ~/wt/run5.sh

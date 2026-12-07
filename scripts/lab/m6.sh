#!/usr/bin/env bash
# m6.sh: cold6.sh's measuring part again on the phone it took (after k6.sh), in a quiet window of its own.
cd ~/wt/pm; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
P=se841c81-1; L=~/logs/b/l6; Q=~/quiet-window
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
xs() { node ~/wt/xb.mjs x86sim "$@"; }
down() { bin/simyard release > /dev/null 2>&1; sleep 3; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force > /dev/null 2>&1; echo "pool down $(date +%T)"; }
if [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; then echo "window of another agent: $(cat $Q)"; down; exit 1; fi
echo "speed agent, cold launch breakdown, until $(date -d "+35 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT
echo "window start $(date +%T), $(st)"; rm -f $L/*.jsonl $L/raw-*
timeout 900 python3 ~/wt/launch6.py 3 $P dev.simyard.Counter,com.apple.Preferences > $L/timing.jsonl 2> $L/timing.err
echo "timing done $(date +%T), $(st)"
PROF=$L timeout 600 python3 ~/wt/launch6.py 1 $P dev.simyard.Counter,com.apple.Preferences > $L/prof.jsonl 2> $L/prof.err
echo "prof done $(date +%T), $(st)"
xs translator $P clear; xs translator $P show
down; rm -f $Q; trap - EXIT; echo "window end $(date +%T)"
for f in $L/raw-*.txt*; do
  case $f in *.part|*.txt) ;; *) continue;; esac
  b=${f%.part}; b=${b%.txt}
  xs profile --raw "$f" --format text --out "$b.sym.txt" > /dev/null 2>&1
  xs profile --raw "$f" --format gecko --out "$b.gecko.json" > /dev/null 2>&1; echo "symbolicated $f rc=$?"
done
df -h ~ | tail -1; echo M6DONE

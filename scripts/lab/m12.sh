#!/usr/bin/env bash
# m12.sh: PR #31 check on home b (main's set). In one quiet window on a freshly booted phone: 6 launches of Counter
# through `simyard launch` with a frame reader, alternating the accessibility setting off (as #31 leaves it after a
# launch) and on (as the previous launch's screen read leaves it), launch6.py AXOFF=alt. Before the window the phone
# is taken down whenever another agent's window opens, and taken again after it.
. ~/wt/q.sh; cd ~/wt/pm; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
P=se841c81-1; L=~/logs/b/l12; Q=~/quiet-window; mkdir -p $L
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
down() { bin/simyard release --phone $P > /dev/null 2>&1; sleep 3; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force 2>&1 | tail -2
  for p in $(pgrep -x SpringBoard); do grep -q sy/b /proc/$p/environ && echo "STILL UP: SpringBoard $p"; done; echo "pool down $(date +%T)"; }
hold() { while eval "$1"; do other && { echo "window opened: $(cat $Q) ($(date +%T))"; down; return 1; }; sleep 15; done; }
take() {
  q; s=$(date +%s); X86SIM_LIMITS_WAIT=1800 timeout 3000 bin/simyard take > $L/take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, $(st)"
  P=$(grep -o '"phone": "[^"]*"' $L/take.txt | cut -d'"' -f4); echo "phone $P"
  other && { down; return 1; }
  bin/simyard install --phone $P --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
  hold 'pgrep -f "[x]86sim-aot.*sy/b" > /dev/null' || return 1
  e=$(( $(date +%s) + 60 )); hold '[ $(date +%s) -lt $e ]' || return 1
}
echo "start $(date +%T), $(st)"
until take; do q; done
other && { down; exit 1; }
echo "speed agent, PR #31 check, until $(date -d "+25 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT
echo "window start $(date +%T), $(st)"
AXOFF=alt timeout 900 python3 ~/wt/launch6.py 6 $P dev.simyard.Counter > $L/ax.jsonl 2> $L/ax.err
echo "runs done $(date +%T), $(st)"
down; rm -f $Q; trap - EXIT; echo "window end $(date +%T)"
df -h ~ | tail -1; echo M12DONE

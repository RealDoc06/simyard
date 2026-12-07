#!/usr/bin/env bash
# m13.sh: what drawing costs (mtlvk scoping), home b, main's set. On a freshly booted phone left at Home (widgets and
# the default wallpaper as simyard keeps them), once the boot has settled, in one quiet window:
#   1. idle13.py: 120 s nobody reading frames, 60 s with a reader stamping want_ns, 60 s nobody again;
#   2. one launch of Counter through `x86sim launch` with nobody reading, 20 s watched, then the same with a reader
#      (launch6.py, with simfb's counters).
# Starts no earlier than AFTER (15 min after my previous window). Before the window the phone is taken down whenever
# another agent's window opens, and taken again after it.
. ~/wt/q.sh; cd ~/wt/pm; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
P=se841c81-1; L=~/logs/b/l13; Q=~/quiet-window; mkdir -p $L; AFTER=${AFTER:-00:00}
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
down() { bin/simyard release --phone $P > /dev/null 2>&1; sleep 3; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force 2>&1 | tail -2
  for p in $(pgrep -x SpringBoard); do grep -q sy/b /proc/$p/environ && echo "STILL UP: SpringBoard $p"; done; echo "pool down $(date +%T)"; }
hold() { while eval "$1"; do other && { echo "window opened: $(cat $Q) ($(date +%T))"; down; return 1; }; sleep 15; done; }
take() {
  while [ $(date +%s) -lt $(date -d $AFTER +%s) ]; do sleep 15; done
  q; s=$(date +%s); X86SIM_LIMITS_WAIT=1800 timeout 3000 bin/simyard take > $L/take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, $(st)"
  P=$(grep -o '"phone": "[^"]*"' $L/take.txt | cut -d'"' -f4); echo "phone $P"
  other && { down; return 1; }
  bin/simyard install --phone $P --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
  hold 'pgrep -f "[x]86sim-aot.*sy/b" > /dev/null' || return 1
  e=$(( $(date +%s) + 240 )); hold '[ $(date +%s) -lt $e ]' || return 1   # the boot settles
  bin/simyard screen --phone $P > /dev/null 2>&1   # at Home after the install
  e=$(( $(date +%s) + 30 )); hold '[ $(date +%s) -lt $e ]' || return 1
}
echo "start $(date +%T), $(st)"
until take; do q; done
other && { down; exit 1; }
echo "speed agent, mtlvk idle measurement, until $(date -d "+25 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT
echo "window start $(date +%T), $(st)"
timeout 600 python3 ~/wt/idle13.py $P noreader:120,reader:60,noreader:60 > $L/idle.jsonl 2> $L/idle.err
echo "idle done $(date +%T), $(st)"
READER=0 LAUNCHER=x86sim WINDOW=20 timeout 300 python3 ~/wt/launch6.py 1 $P dev.simyard.Counter > $L/noreader.jsonl 2> $L/noreader.err
READER=1 LAUNCHER=x86sim WINDOW=20 timeout 300 python3 ~/wt/launch6.py 1 $P dev.simyard.Counter > $L/reader.jsonl 2> $L/reader.err
echo "launches done $(date +%T), $(st)"
down; rm -f $Q; trap - EXIT; echo "window end $(date +%T)"
df -h ~ | tail -1; echo M13DONE

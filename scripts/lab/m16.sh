#!/usr/bin/env bash
# m16.sh: PR #31 proof, third simax 0062 (loads once the app is idle after its first window; timed log lines), home b, main's set.
# Starts no earlier than AFTER (15 min after my previous window) and never in another agent's window. The simax
# library is swapped only with the pool down; the shipped one is put back at the end. In one window:
#   1. 2 launches of Counter through `x86sim launch` (no screen read) with X86SIM_AX_LOG=1, the setting off, the
#      app's console kept with the frame times (launch6.py XARGS);
#   2. 6 launches through `simyard launch` with the setting off (launch6.py AXOFF=all), then 10 launch-then-tap runs.
. ~/wt/q.sh; cd ~/wt/pm; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
P=se841c81-1; L=~/logs/b/l16; Q=~/quiet-window; mkdir -p $L; AFTER=${AFTER:-00:00}
LIB=~/sy/b/x86sim/data/app/0.10.2/host/simax/arm64/libsimax.dylib
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
down() { bin/simyard release --phone $P > /dev/null 2>&1; sleep 3; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force 2>&1 | tail -2
  for p in $(pgrep -x SpringBoard); do grep -q sy/b /proc/$p/environ && echo "STILL UP: SpringBoard $p"; done; echo "pool down $(date +%T)"; }
hold() { while eval "$1"; do other && { echo "window opened: $(cat $Q) ($(date +%T))"; down; return 1; }; sleep 15; done; }
uses() {  # the simax library home b's phones load next: only with no home b phone up
  for p in $(pgrep -x SpringBoard); do grep -q sy/b /proc/$p/environ && { echo "phone up, not swapping"; exit 1; }; done
  cp "$1" "$LIB.new" && mv -f "$LIB.new" "$LIB"; echo "simax now $(sha256sum < "$LIB" | cut -c1-12) ($1)"; }
take() {
  q; s=$(date +%s); X86SIM_LIMITS_WAIT=1800 timeout 3000 bin/simyard take > $L/take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, $(st)"
  P=$(grep -o '"phone": "[^"]*"' $L/take.txt | cut -d'"' -f4); echo "phone $P"
  other && { down; return 1; }
  bin/simyard install --phone $P --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
  hold 'pgrep -f "[x]86sim-aot.*sy/b" > /dev/null' || return 1
  e=$(( $(date +%s) + 60 )); hold '[ $(date +%s) -lt $e ]' || return 1
}
echo "start $(date +%T), $(st)"
while [ $(date +%s) -lt $(date -d $AFTER +%s) ] || other; do sleep 15; done
echo "clear $(date +%T), $(st)"
trap 'uses ~/wt/shim/libsimax-shipped.dylib; rm -f $Q' EXIT
uses ~/wt/shim/libsimax-0062c.dylib
until take; do q; done
other && { down; exit 1; }
echo "speed agent, PR #31 proof 3, until $(date -d "+30 min" +%H:%M)" > $Q
echo "window start $(date +%T), $(st)"
AXOFF=all LAUNCHER=x86sim WINDOW=22 XARGS="--env X86SIM_AX_LOG=1 --console --console-secs 20" timeout 300 python3 ~/wt/launch6.py 2 $P dev.simyard.Counter > $L/diag.jsonl 2> $L/diag.err
echo "diag done $(date +%T)"
AXOFF=all timeout 900 python3 ~/wt/launch6.py 6 $P dev.simyard.Counter > $L/b.jsonl 2> $L/b.err
echo "launches done $(date +%T), $(st)"
timeout 900 python3 ~/wt/tap14.py 10 $P > $L/tap.jsonl 2> $L/tap.err; tail -1 $L/tap.jsonl
echo "taps done $(date +%T), $(st)"
down; uses ~/wt/shim/libsimax-shipped.dylib; rm -f $Q; trap - EXIT; echo "window end $(date +%T)"
df -h ~ | tail -1; echo M16DONE

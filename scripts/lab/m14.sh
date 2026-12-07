#!/usr/bin/env bash
# m14.sh: proof for PR #31 with simax patch 0062, home b, main's set. Starts only after another agent's window has
# come and gone and 15 min have passed (or after 30 min if none opened). The simax library is swapped only with the
# pool down (shipped one kept as ~/wt/shim/libsimax-shipped.dylib and put back at the end). In one window:
#   A. libsimax with 0060 (main's set): 12 launches of Counter through `simyard launch` with a reader, the setting
#      on (today) and off (#31 as it was) alternating (launch6.py AXOFF=alt);
#   B. libsimax with 0060 + 0062, a new boot: 6 launches with the setting off (AXOFF=all), then 10 launch-then-tap runs.
. ~/wt/q.sh; cd ~/wt/pm; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
P=se841c81-1; L=~/logs/b/l14; Q=~/quiet-window; mkdir -p $L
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
# the other agent's window first, then 15 min without one
e=$(( $(date +%s) + 1800 )); seen=; while [ $(date +%s) -lt $e ] && ! other; do sleep 15; done
other && { seen=1; echo "waiting for: $(cat $Q) ($(date +%T))"; }
while :; do while other; do sleep 30; done; echo "no other window $(date +%T)"; e=$(( $(date +%s) + 900 ))
  while [ $(date +%s) -lt $e ] && ! other; do sleep 15; done; other || break; done
echo "gap done $(date +%T) (a window was seen: ${seen:-no}), $(st)"
[ -e ~/wt/shim/libsimax-shipped.dylib ] || cp -a "$LIB" ~/wt/shim/libsimax-shipped.dylib
trap 'uses ~/wt/shim/libsimax-shipped.dylib; rm -f $Q' EXIT
uses ~/wt/shim/libsimax-0060.dylib
until take; do q; done
other && { down; exit 1; }
echo "speed agent, PR #31 proof, until $(date -d "+40 min" +%H:%M)" > $Q
echo "window start $(date +%T), $(st)"
AXOFF=alt timeout 1200 python3 ~/wt/launch6.py 12 $P dev.simyard.Counter > $L/a.jsonl 2> $L/a.err
echo "A done $(date +%T), $(st)"
down; uses ~/wt/shim/libsimax-0062.dylib
take || { down; exit 1; }
AXOFF=all timeout 900 python3 ~/wt/launch6.py 6 $P dev.simyard.Counter > $L/b.jsonl 2> $L/b.err
echo "B launches done $(date +%T), $(st)"
timeout 900 python3 ~/wt/tap14.py 10 $P > $L/tap.jsonl 2> $L/tap.err; tail -1 $L/tap.jsonl
echo "B taps done $(date +%T), $(st)"
down; uses ~/wt/shim/libsimax-shipped.dylib; rm -f $Q; trap - EXIT; echo "window end $(date +%T)"
df -h ~ | tail -1; echo M14DONE

#!/usr/bin/env bash
# m11.sh: cold launch follow-up on home b (main's set). On a freshly booted phone, in one quiet window:
#   1. x86Sim's sampler (CPU-time mode: kernel.perf_event_paranoid 3 -> 2, back after) in the app from the end of
#      dyld_sim, and in SpringBoard, backboardd and runningboardd: Counter, Settings, Counter, Settings (the first
#      launch of each in this boot, then a second);
#   2. one launch of each through `x86sim launch` with nobody reading frames, 15 s watched;
#   3. the same with a frame reader, as the control.
# Before the window the phone is taken down whenever another agent's window opens, and taken again after it.
. ~/wt/q.sh; cd ~/wt/pm; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
P=se841c81-1; L=~/logs/b/l11; Q=~/quiet-window; mkdir -p $L; AFTER=${AFTER:-00:00}
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
xs() { node ~/wt/xb.mjs x86sim "$@"; }
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
down() { bin/simyard release --phone $P > /dev/null 2>&1; sleep 3; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force 2>&1 | tail -2
  for p in $(pgrep -x SpringBoard); do grep -q sy/b /proc/$p/environ && echo "STILL UP: SpringBoard $p"; done; echo "pool down $(date +%T)"; }
# waits while cond is true, checking other agents' windows every 15 s; 1 when it had to take the phone down
hold() { while eval "$1"; do other && { echo "window opened: $(cat $Q) ($(date +%T))"; down; return 1; }; sleep 15; done; }
take() {
  q; s=$(date +%s); X86SIM_LIMITS_WAIT=1800 timeout 3000 bin/simyard take > $L/take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, $(st)"
  P=$(grep -o '"phone": "[^"]*"' $L/take.txt | cut -d'"' -f4); echo "phone $P"
  other && { down; return 1; }
  bin/simyard install --phone $P --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
  hold 'pgrep -f "[x]86sim-aot.*sy/b" > /dev/null' || return 1
  e=$(( $(date +%s) + 60 )); hold '[ $(date +%s) -lt $e ]' || return 1
  hold '[ $(date +%s) -lt $(date -d $AFTER +%s) ]' || return 1   # 15 min after my last window
}
echo "start $(date +%T), $(st)"
until take; do q; done
other && { down; exit 1; }
echo "speed agent, cold launch follow-up, until $(date -d "+30 min" +%H:%M)" > $Q; trap 'rm -f $Q; sudo sysctl -q kernel.perf_event_paranoid=3' EXIT
echo "window start $(date +%T), $(st)"
sudo sysctl -q kernel.perf_event_paranoid=2; echo "perf_event_paranoid $(cat /proc/sys/kernel/perf_event_paranoid)"
PROF=$L timeout 900 python3 ~/wt/launch6.py 2 $P dev.simyard.Counter,com.apple.Preferences > $L/prof.jsonl 2> $L/prof.err
sudo sysctl -q kernel.perf_event_paranoid=3; echo "prof done $(date +%T), $(st), perf_event_paranoid $(cat /proc/sys/kernel/perf_event_paranoid)"
READER=0 LAUNCHER=x86sim WINDOW=15 timeout 300 python3 ~/wt/launch6.py 1 $P dev.simyard.Counter,com.apple.Preferences > $L/noreader.jsonl 2> $L/noreader.err
READER=1 LAUNCHER=x86sim WINDOW=15 timeout 300 python3 ~/wt/launch6.py 1 $P dev.simyard.Counter,com.apple.Preferences > $L/reader.jsonl 2> $L/reader.err
echo "reader runs done $(date +%T), $(st)"
down; rm -f $Q; trap - EXIT; echo "window end $(date +%T)"
for f in $L/raw-*.txt*; do
  case $f in *.part|*.txt) ;; *) continue;; esac
  b=${f%.part}; b=${b%.txt}
  xs profile --raw "$f" --format text --out "$b.sym.txt" > /dev/null 2>&1
  xs profile --raw "$f" --format gecko --out "$b.gecko.json" > /dev/null 2>&1; echo "symbolicated $f rc=$?"
done
df -h ~ | tail -1; echo M11DONE

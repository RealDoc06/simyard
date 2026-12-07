#!/usr/bin/env bash
# m8.sh: third round (m7.sh with the phone named in every command) of the cold launch breakdown on home b (main's set), without the translator's profile ticks:
# 3 timing runs of Counter and Settings alternating, then one run of each with x86Sim's sampler in CPU-time mode
# (kernel.perf_event_paranoid 3 -> 2 for that run only, then back to 3).
. ~/wt/q.sh; cd ~/wt/pm; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
P=se841c81-1; L=~/logs/b/l8; Q=~/quiet-window; mkdir -p $L
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
xs() { node ~/wt/xb.mjs x86sim "$@"; }
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
down() { bin/simyard release --phone $P > /dev/null 2>&1; sleep 3; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force 2>&1 | tail -2; echo "pool down $(date +%T)"; }
take() {
  q; s=$(date +%s); X86SIM_LIMITS_WAIT=1800 timeout 3000 bin/simyard take > $L/take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, $(st)"
  P=$(grep -o '"phone": "[^"]*"' $L/take.txt | cut -d'"' -f4); echo "phone $P"
  bin/simyard install --phone $P --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
  while pgrep -f "[x]86sim-aot.*sy/b" > /dev/null; do sleep 15; done; sleep 60
}
echo "start $(date +%T), $(st)"; xs translator $P show
take
while other; do down; q; take; done
while [ $(date +%s) -lt $(date -d 03:21 +%s) ]; do sleep 15; done  # 15 min after my last window
other && { down; exit 1; }
echo "speed agent, cold launch breakdown round 3, until $(date -d "+30 min" +%H:%M)" > $Q; trap 'rm -f $Q; sudo sysctl -q kernel.perf_event_paranoid=3' EXIT
echo "window start $(date +%T), $(st)"
timeout 900 python3 ~/wt/launch6.py 3 $P dev.simyard.Counter,com.apple.Preferences > $L/timing.jsonl 2> $L/timing.err
echo "timing done $(date +%T), $(st)"
sudo sysctl -q kernel.perf_event_paranoid=2; echo "perf_event_paranoid $(cat /proc/sys/kernel/perf_event_paranoid)"
PROF=$L timeout 600 python3 ~/wt/launch6.py 1 $P dev.simyard.Counter,com.apple.Preferences > $L/prof.jsonl 2> $L/prof.err
sudo sysctl -q kernel.perf_event_paranoid=3; echo "prof done $(date +%T), $(st), perf_event_paranoid $(cat /proc/sys/kernel/perf_event_paranoid)"
down; rm -f $Q; trap - EXIT; echo "window end $(date +%T)"; for p in $(pgrep -x SpringBoard); do grep -q sy/b /proc/$p/environ && echo "STILL UP: SpringBoard $p"; done
for f in $L/raw-*.txt*; do
  case $f in *.part|*.txt) ;; *) continue;; esac
  b=${f%.part}; b=${b%.txt}
  xs profile --raw "$f" --format text --out "$b.sym.txt" > /dev/null 2>&1
  xs profile --raw "$f" --format gecko --out "$b.gecko.json" > /dev/null 2>&1; echo "symbolicated $f rc=$?"
done
df -h ~ | tail -1; echo M8DONE

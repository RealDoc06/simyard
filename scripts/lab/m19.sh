#!/usr/bin/env bash
# m19.sh RUN on|off PREV_LOG: m17's rest CPU (bench-rest.ts) with x86Sim's idle-daemon kills on (default) or off
# (X86SIM_JETSAM_DAEMONS=0: extensions and apps are still reclaimed), plus the phone scope's memory at the start and
# end of each window (memory.current; anon, file, file_mapped, shmem from memory.stat). Starts 15 min after PREV_LOG
# says "window end" and never in another agent's window. A fresh boot, Counter installed, 10 min to settle at Home
# (the phone is taken down whenever another window opens), then in one window: 300 s at Home; Counter launched,
# 60 s, 300 s with Counter in front.
. ~/wt/q.sh; cd ~/wt/pm; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
RUN=$1; MODE=$2; PREV=$3; P=se841c81-1; L=~/logs/b/l19-$RUN; Q=~/quiet-window; mkdir -p $L
[ "$MODE" = off ] && export X86SIM_JETSAM_DAEMONS=0
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
down() { bin/simyard release --phone $P > /dev/null 2>&1; sleep 3; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force 2>&1 | tail -2
  for p in $(pgrep -x SpringBoard); do grep -q sy/b /proc/$p/environ && echo "STILL UP: SpringBoard $p"; done; echo "pool down $(date +%T)"; }
hold() { while eval "$1"; do other && { echo "window opened: $(cat $Q) ($(date +%T))"; down; return 1; }; sleep 15; done; }
cg() { for p in $(pgrep -x SpringBoard); do grep -q "x86sim-a64-$P-simfb.ring" /proc/$p/environ 2>/dev/null && echo /sys/fs/cgroup$(cut -d: -f3 /proc/$p/cgroup); done | head -1; }
mem() { C=$(cg); echo "$1 $(date +%T) current $(cat $C/memory.current) $(grep -E '^(anon|file|file_mapped|shmem) ' $C/memory.stat | tr '\n' ' ')" >> $L/mem.txt; }
take() {
  q; s=$(date +%s); X86SIM_LIMITS_WAIT=1800 timeout 3000 bin/simyard take > $L/take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, $(st)"
  P=$(grep -o '"phone": "[^"]*"' $L/take.txt | cut -d'"' -f4); echo "phone $P"
  [ -n "$P" ] || { echo "take failed: $(tail -3 $L/take.txt)"; exit 1; }
  for j in $(pgrep -f "[j]etsam"); do grep -q "$P" /proc/$j/environ 2>/dev/null && echo "jetsam pid $j: $(tr '\0' '\n' < /proc/$j/environ | grep '^X86SIM_JETSAM' | tr '\n' ' ')"; done
  other && { down; return 1; }
  bin/simyard install --phone $P --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
  hold 'pgrep -f "[x]86sim-aot.*sy/b" > /dev/null' || return 1
  bin/simyard screen --phone $P > /dev/null 2>&1   # at Home after the install
  e=$(( $(date +%s) + 600 )); hold '[ $(date +%s) -lt $e ]' || return 1   # settles for 10 min
}
echo "run $RUN ($MODE) start $(date +%T), $(st)"
until grep -q "window end" $PREV 2>/dev/null; do sleep 30; done
AFTER=$(( $(date -d "$(grep "window end" $PREV | tail -1 | awk '{print $3}')" +%s) + 900 ))
while [ $(date +%s) -lt $AFTER ] || other; do sleep 15; done
echo "clear $(date +%T), $(st)"
until take; do q; done
other && { down; exit 1; }
echo "speed agent, jetsam $MODE rest CPU and memory, until $(date -d "+15 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT
echo "window start $(date +%T), $(st)"
J=~/sy/b/x86sim/data/var/run-a64-$P/jetsam.log; wc -l < $J > $L/jetsam-start.txt
mem home-start; node ~/wt/bench-rest.ts $P --seconds 300 > $L/home.txt 2> $L/home.err; mem home-end; echo "home done $(date +%T), $(st)"
bin/simyard launch --phone $P --bundle dev.simyard.Counter > /dev/null 2>&1; sleep 60
mem counter-start; node ~/wt/bench-rest.ts $P --seconds 300 > $L/counter.txt 2> $L/counter.err; mem counter-end; echo "counter done $(date +%T), $(st)"
cp $J $L/jetsam.log
down; rm -f $Q; trap - EXIT; echo "window end $(date +%T)"
df -h ~ | tail -1; echo M19DONE

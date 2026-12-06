#!/usr/bin/env bash
# run4.sh PHONE: #30 pairs on sy/b inside a quiet window (~/quiet-window, the lab's rule): 12 alternating cold
# launches timed by pair4.py, then the off switch (X86SIM_A64_DYLD_CONTAINS=stats, 0, 0 for Counter: launch + tap).
cd ~/wt/p30f; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0; phone=$1
J=~/sy/b/x86sim/data/app/0.10.2/darling/libexec/darling/usr/libexec/darling/libarm64jit.so; K=~/sy/b/tmp/pair; Q=~/quiet-window
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
while [ -e $Q ] && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; do echo "window held: $(cat $Q)"; sleep 60; done
echo "speed agent, #30 pairs, until $(date -d "+45 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT
s=$(date +%s); while [ $(( $(date +%s) - s )) -lt 900 ]; do
  awk '{exit !($1 < 8)}' /proc/loadavg && awk -F'[ =]' 'NR==1 {exit !($3 < 15)}' /proc/pressure/io && break; sleep 15; done
echo "window start $(date +%H:%M:%S) after $(( $(date +%s) - s )) s, $(st)"
python3 ~/wt/pair4.py 12 p5 $phone
echo "== off switch $(st)"
cp -a $K/fix.so $J.tmp && mv -f $J.tmp $J
P=~/sy/b/x86sim/cache/a64-penv; [ -e $P ] && cp -a $P $P.keep
for i in stats 0 0; do
  echo "Counter X86SIM_A64_DYLD_CONTAINS=$i" > $P
  bin/simyard terminate --bundle dev.simyard.Counter > /dev/null 2>&1; sleep 5
  out=$(bin/simyard launch --bundle dev.simyard.Counter 2>&1); echo "off $i launch rc=$? count0=$(echo "$out" | grep -c "Count: 0")"
  pid=$(for p in $(pgrep -x Counter); do grep -qs /sy/b/ /proc/$p/environ && echo $p; done | sort -n | tail -1)
  echo "off $i image $(grep -o "fe2a000100[0-9a-f]*\.aot" /proc/$pid/maps | sort -u | tr "\n" " ")"
  ref=$(echo "$out" | grep "id=counter" | grep -o "^@e[0-9]*")
  out=$(bin/simyard tap --ref $ref 2>&1); echo "off $i tap $ref rc=$? count1=$(echo "$out" | grep -c "Count: 1") alive $(kill -0 $pid 2>/dev/null && echo yes || echo no)"
  sleep 3; lg=$(ls -t ~/sy/b/x86sim/cache/a64prefix-$phone/private/var/tmp/x86sim-a64/Counter.*.log | head -1)
  echo "off $i log $(basename "$lg"): findImageMappedAt lines $(grep -c findImageMappedAt "$lg"), last: $(grep findImageMappedAt "$lg" | tail -1 | cut -c1-120)"
done
rm -f $P; [ -e $P.keep ] && mv $P.keep $P
echo "window end $(date +%H:%M:%S), $(st)"
echo RUN4DONE

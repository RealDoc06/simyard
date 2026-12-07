#!/usr/bin/env bash
# m23.sh: erased first boots of home b's phone through `simyard take` (up to 6, 3 per window of at most 45 min,
# 15 min between windows), stopping at the first take that fails. A watcher samples every 10 s: seconds since the
# take, the phone scope's CPU (% of one core), its process count, whether SpringBoard and backboardd run, and the
# newest job log. The first time the phone is idle (under 10% for 30 s) after 150 s without Home, and when a take
# fails, it snapshots the scope's processes (state, wchan, CPU) and SpringBoard's and backboardd's threads.
. ~/wt/q.sh; cd ~/wt/pm; export SIMYARD_HOME=$HOME/sy/b X86SIM_AOT_AUTOUPDATE=0
P=se841c81-1; L=$HOME/logs/b/l23; Q=$HOME/quiet-window; mkdir -p $L
DEV=$SIMYARD_HOME/x86sim/data/var/device-a64-$P
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
down() { bin/simyard release --phone $P > /dev/null 2>&1; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force > /dev/null 2>&1; }
scope() {  # the phone's scope: of its launchd_sim, else of any process whose environment or command names the device
  for p in $(pgrep -x launchd_sim) $(pgrep -u $(id -u)); do
    grep -qa "device-a64-$P" /proc/$p/environ /proc/$p/cmdline 2>/dev/null || continue
    c=$(cut -d: -f3 /proc/$p/cgroup); case $c in */x86sim-*.scope) echo /sys/fs/cgroup$c; return;; esac
  done; }
snap() {  # FILE WHY
  { echo "== $2 at $(date +%T)"; C=$(scope); echo "scope $C"
    for p in $(cat $C/cgroup.procs 2>/dev/null); do ps -o pid=,stat=,wchan:28=,pcpu=,etime=,comm= -p $p; done | sort -k4 -rn | head -60
    for n in SpringBoard backboardd; do for p in $(pgrep -x $n); do grep -qa "device-a64-$P\|$P-simfb" /proc/$p/environ 2>/dev/null || continue
      echo "-- $n $p threads (tid state wchan utime+stime)"; for t in /proc/$p/task/*; do echo "$(basename $t) $(awk '{print $3, $14+$15}' $t/stat) $(cat $t/wchan)"; done | sort -k3 -rn | head -25; done; done
    echo "-- newest job logs"; ls -lt --time-style=+%T $DEV/data/var/log | head -8
    cp $SIMYARD_HOME/x86sim/cache/launcher-boot-device-a64-$P.log $1.launcher.log 2>/dev/null; } > $1 2>&1; }
watch() {  # RUN T0: until the take ends
  local u0 idle=0 snapped=0; C=""
  while [ ! -e $L/run$1.done ]; do
    sleep 10; t=$(( $(date +%s) - $2 )); [ -e "$C/cgroup.procs" ] || C=$(scope)
    u=$(awk '/usage_usec/{print $2}' $C/cpu.stat 2>/dev/null); cpu=-; [ -n "$u" ] && [ -n "$u0" ] && cpu=$(( (u - u0) / 100000 )); u0=$u
    sb=$(pgrep -x SpringBoard | while read p; do grep -qa "$P-simfb" /proc/$p/environ 2>/dev/null && echo $p; done); bb=$(pgrep -x backboardd | while read p; do grep -qa "$P" /proc/$p/environ 2>/dev/null && echo $p; done)
    nl=$(ls -t $DEV/data/var/log 2>/dev/null | head -1)
    echo "$t cpu% ${cpu} procs $(wc -l < $C/cgroup.procs 2>/dev/null) sb ${sb:--} bb ${bb:--} newest $nl" >> $L/run$1.timeline
    if [ "$cpu" != - ] && [ $t -gt 150 ] && [ $cpu -lt 10 ]; then idle=$((idle+1)); else idle=0; fi
    [ $idle -ge 3 ] && [ $snapped = 0 ] && { snap $L/run$1.idle "idle 30 s at $t s"; snapped=1; echo "run $1: idle snapshot at $t s"; }
  done
}
boot() {  # RUN
  down
  # Darling's namespace holder inherits the A64_DEVICE of the boot that started it, and x86sim erase counts it as
  # the device running: stop it (the pool is down; the next boot starts a new one, as after runtime.sh unmount)
  for h in $(pgrep -x sleep); do [ "$(tr '\0' ' ' < /proc/$h/cmdline)" = "sleep 2147483647 " ] && grep -qa "A64_DEVICE=$DEV" /proc/$h/environ 2>/dev/null && kill $h; done
  # our patch 0030's idle watcher keeps the A64_DEVICE of the boot that started it (one for all phones; the next
  # boot starts it again): stopped too while the pool is down
  for h in $(pgrep -x x86sim-ctl); do grep -qa "A64_DEVICE=$DEV" /proc/$h/environ 2>/dev/null && tr '\0' ' ' < /proc/$h/cmdline | grep -q "idle watch" && kill $h; done; sleep 2
  # x86Sim's idle watcher carries the same A64_DEVICE for a while after the pool is down: erase waits it out
  for i in $(seq 1 40); do timeout 120 node ~/wt/xb.mjs x86sim erase $P > $L/run$1.erase 2>&1 && break; sleep 15; done
  grep -q "its next boot is a first boot" $L/run$1.erase || { echo "run $1: erase failed: $(tail -1 $L/run$1.erase | cut -c1-200)"; exit 1; }
  t0=$(date +%s); echo "run $1: erase $(tail -1 $L/run$1.erase | cut -c1-80), take at $(date +%T), load $(cut -d' ' -f1 /proc/loadavg)"
  watch $1 $t0 & w=$!
  timeout 1500 bin/simyard take --json > $L/run$1.take 2>&1; rc=$?
  t=$(( $(date +%s) - t0 ))
  [ $rc = 0 ] || snap $L/run$1.fail "take failed"
  touch $L/run$1.done; wait $w
  echo "run $1: take rc=$rc after $t s, load $(cut -d' ' -f1 /proc/loadavg)"; down; return $rc
}
run=${1:-0}   # runs already done (a restart continues after them)
while [ $run -lt 6 ]; do
  q; while other; do sleep 30; q; done
  echo "speed agent, erased first boots (boot hangs), until $(date -d "+44 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT; ws=$(date +%s)
  echo "window start $(date +%T)"
  while [ $run -lt 6 ] && [ $(( $(date +%s) - ws )) -lt 1200 ]; do   # a boot takes up to 25 min: start none after 20
    other && break; run=$((run+1)); boot $run || { rm -f $Q; echo "window end $(date +%T)"; echo "M23 HANG run $run"; exit 0; }
  done
  rm -f $Q; trap - EXIT; echo "window end $(date +%T)"; [ $run -lt 6 ] && { e=$(( $(date +%s) + 900 )); while [ $(date +%s) -lt $e ]; do sleep 30; done; }
done
echo "M23DONE no hang in $run"

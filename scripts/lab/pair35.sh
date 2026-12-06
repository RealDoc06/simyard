#!/usr/bin/env bash
# pair35.sh FROM TO: on sy/b (build cf22ec0), N pairs alternating opt-in off and on (SIMYARD_POOL_SKIP_SYNC 0/1, order
# flips each pair). Each run: release, pool down, kill this pool's orphan holders, then a take from a stopped pool,
# a first and a second install of Counter. One line per step with load and io pressure; a failed step says so.
. ~/wt/q.sh; cd ~/wt/p35; export SIMYARD_HOME=~/sy/b; from=$1; to=$2; stop=${STOP_AT:-0}
D=~/sy/b/x86sim/data/var/device-a64-se841c81-1
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
orphans() { for p in $(pgrep -f "^sleep 2147483647"); do tr "\0" "\n" < /proc/$p/environ 2>/dev/null | grep -q "^A64_DEVICE=.*se841c81" && kill $p; done; }
down() { bin/simyard release > /dev/null 2>&1; sleep 3; timeout 300 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force > /dev/null 2>&1; sleep 3; orphans; sleep 5; }
run() {
  id=$1-$2; export SIMYARD_POOL_SKIP_SYNC=$2; down
  q; a="$(st)"; s=$(date +%s); timeout 1200 bin/simyard take > /tmp/p35-take.txt 2>&1; rc=$?
  sc=$(for p in $(pgrep -x SpringBoard); do grep -qas "se841c81-1" /proc/$p/environ && grep ^Seccomp: /proc/$p/status | cut -f2; done)
  echo "$id take rc=$rc $(( $(date +%s) - s )) s, seccomp ${sc:-?}, marker $(cut -c1-8 $(dirname $D)/.$(basename $D).unsynced 2>/dev/null || echo none), start $a, end $(st), $(date +%T)"
  [ $rc = 0 ] || { echo "$id take FAILED: $(tail -c 300 /tmp/p35-take.txt | tr "\n" " ")"; return; }
  for k in 1 2; do
    a="$(st)"; s=$(date +%s); timeout 900 bin/simyard install --path ~/apps/Counter.app > /tmp/p35-inst.txt 2>&1; rc=$?
    echo "$id install$k rc=$rc $(( $(date +%s) - s )) s, start $a, end $(st)"
    [ $rc = 0 ] || echo "$id install$k FAILED: $(tail -c 300 /tmp/p35-inst.txt | tr "\n" " ")"
  done
}
echo "start $(date +%T), boot $(cat /proc/sys/kernel/random/boot_id), $(st)"
for i in $(seq $from $to); do [ $stop = 0 ] || [ $(date +%s) -lt $stop ] || { echo "p$i not started: window time"; break; }; if [ $((i % 2)) = 1 ]; then run p$i 0; run p$i 1; else run p$i 1; run p$i 0; fi; done
down; echo "end $(date +%T), $(st)"; echo PAIR35DONE

#!/usr/bin/env bash
# sync-pair.sh TAG MODE...: on sy/base, for each MODE (stock = X86SIM_FSYNC=1, real syncs; elide = the filter on):
# release, pool down, wait for load under 24, take with the sampler, check the filter on SpringBoard, first install
# (with installd own timing), second install. One line per step in ~/logs/base/TAG.log.
cd ~/wt/base; export SIMYARD_HOME=~/sy/base; tag=$1; shift; n=0
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
L=~/sy/base/x86sim/data/var/device-a64-s32191e9-1/data/Library/Logs/MobileInstallation/mobile_installation.log.0
for mode in "$@"; do
  n=$((n + 1)); id=$tag-$n-$mode
  if [ $mode = stock ]; then export X86SIM_FSYNC=1; else unset X86SIM_FSYNC; fi
  bin/simyard release > /dev/null 2>&1; sleep 5; node ~/wt/xb.mjs x86sim pool down --pool s32191e9 --force > /dev/null 2>&1; sleep 10
  for i in $(seq 1 120); do awk "{exit !(\$1 < 24)}" /proc/loadavg && break; sleep 10; done
  rm -f /tmp/psb.stop; (python3 ~/wt/psb.py 1500 > ~/logs/base/$id.take.ps 2>&1 &)
  a="$(st)"; s=$(date +%s); bin/simyard take > /tmp/base-take.txt 2>&1; rc=$?
  echo "$id take rc=$rc $(( $(date +%s) - s )) s, start $a, end $(st), $(date +%H:%M:%S)"
  touch /tmp/psb.stop; sleep 2
  for p in $(pgrep -x SpringBoard); do grep -qs "/sy/base/" /proc/$p/environ && echo "$id SpringBoard $(grep ^Seccomp: /proc/$p/status | tr "\t" " ")"; done
  echo "$id marker: $(cat ~/sy/base/x86sim/data/var/device-a64-s32191e9-1/.unsynced 2>/dev/null || echo none), host boot $(cat /proc/sys/kernel/random/boot_id)"
  [ $rc = 0 ] || continue
  for k in 1 2; do
    a="$(st)"; s=$(date +%s); bin/simyard install --path ~/apps/Counter.app > /tmp/base-inst.txt 2>&1; rc=$?; [ $rc = 0 ] || echo "$id install$k said: $(tail -c 300 /tmp/base-inst.txt | tr "\n" " ")"
    echo "$id install$k rc=$rc $(( $(date +%s) - s )) s, start $a, end $(st), $(grep -a "Install successful" "$L" | tail -2 | grep -o "(Placeholder[^)]*).*Preflight/Patch: [0-9.]*s" | grep -o "Preflight/Patch: [0-9.]*s" | tail -1)"
  done
done
bin/simyard release > /dev/null 2>&1; sleep 5; node ~/wt/xb.mjs x86sim pool down --pool s32191e9 --force > /dev/null 2>&1
echo SYNCPAIRDONE

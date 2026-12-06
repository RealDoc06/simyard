#!/usr/bin/env bash
# proof41.sh: #35 final pass, plain pool se841c81 on sy/b (stopped). `x86sim clone` of a stale member refuses with the
# gate's line and copies nothing; `simyard pool rm` refuses while member 1's lifecycle lock is held (the lock a boot
# takes while it starts; held here by flock so no boot process is running) and changes nothing.
cd ~/wt/p35; export SIMYARD_HOME=~/sy/b; P=se841c81
V=~/sy/b/x86sim/data/var; D=$V/device-a64-$P-1; M1=$V/.device-a64-$P-1.unsynced
X() { timeout 300 node ~/wt/xb.mjs x86sim "$@" 2>&1 | tr "\n" " " | tail -c 400; echo; }
left() { echo "markers $(ls -a $V | grep -c unsynced), folders $(ls $V | grep -c "device-a64-$P"), state $(ls $V/pool | grep -c "^$P\.json")"; }
echo "start $(date +%T), boot $(cat /proc/sys/kernel/random/boot_id)"
echo "before: $(left), marker '$(cat $M1 2>/dev/null || echo none)'"
cp -p $M1 /tmp/p41.marker 2>/dev/null
echo 00000000-0000-0000-0000-000000000000 > $M1
echo "== clone of a stale member"
echo "  $(X --phone $P-1 clone p41stale)"
echo "  device-a64-p41stale: $([ -e $V/device-a64-p41stale ] && echo made || echo none)"
if [ -e /tmp/p41.marker ]; then cp -p /tmp/p41.marker $M1; else rm -f $M1; fi   # test harness: member 1 as it was
echo "== pool rm while member 1's lifecycle lock is held"
flock $D/.lifecycle.lock sleep 40 & sleep 2
echo "  $(bin/simyard pool rm $P 2>&1 | tr "\n" " ")"
echo "  after it: $(left)"
wait
echo "end $(date +%T)"; echo PROOF41DONE

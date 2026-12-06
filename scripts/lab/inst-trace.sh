#!/usr/bin/env bash
# inst-trace.sh TAG: sy/base, pool stopped first. Take (syncs elided, the default for clones), then the first install
# with strace on installd from its start (every thread, wall time of each call), then a second install untraced.
cd ~/wt/base; export SIMYARD_HOME=~/sy/base; tag=$1; O=~/logs/base/$tag; mkdir -p $O
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
bin/simyard release > /dev/null 2>&1; sleep 5; node ~/wt/xb.mjs x86sim pool down --pool s32191e9 --force > /dev/null 2>&1; sleep 8
a="$(st)"; s=$(date +%s); bin/simyard take > $O/take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, start $a, end $(st)"
mine() { for p in $(pgrep -x "$1"); do grep -qs /sy/base/ /proc/$p/environ && echo $p; done; }
echo "installd before: $(mine installd | tr "\n" " ")"
( for i in $(seq 1 1200); do p=$(mine installd | head -1); [ -n "$p" ] && break; sleep 0.1; done
  echo "attach $p at $(date +%T.%N | cut -c1-12)"; exec strace -f -tt -T -s 120 -o $O/installd.strace -p $p ) > $O/attach.txt 2>&1 &
a="$(st)"; s=$(date +%s.%N); bin/simyard install --path ~/apps/Counter.app > $O/inst1.txt 2>&1; rc=$?
echo "install1 rc=$rc $(python3 -c "import time; print(round(time.time() - $s, 1))") s, start $a, end $(st)"; sleep 2; pkill -INT -f "strace -f -tt -T -s 120 -o $O/installd.strace"; sleep 1
cat $O/attach.txt
L=~/sy/base/x86sim/data/var/device-a64-s32191e9-1/data/Library/Logs/MobileInstallation/mobile_installation.log.0
grep -a "Install successful\|Reboot detected" $L | tail -3 | cut -c1-80,150-330
s=$(date +%s.%N); bin/simyard install --path ~/apps/Counter.app > $O/inst2.txt 2>&1; echo "install2 rc=$? $(python3 -c "import time; print(round(time.time() - $s, 1))") s"
echo TRACEDONE

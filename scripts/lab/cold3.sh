#!/usr/bin/env bash
# cold3.sh TAG: as cold2.sh without the install, and x86sim-aot (boot upkeep) of sy/base is held (SIGSTOP) until the
# take has returned: what a boot costs when the upkeep waits for the home screen.
cd ~/wt/base; export SIMYARD_HOME=~/sy/base; tag=$1
bin/simyard release > /dev/null 2>&1; sleep 30; node ~/wt/xb.mjs x86sim pool down --pool s32191e9 --force > /dev/null 2>&1; sleep 10
rm -f /tmp/psb.stop /tmp/hold.stop; (python3 ~/wt/psb.py 1500 > ~/logs/base/$tag.take.ps 2>&1 &)
(while [ ! -e /tmp/hold.stop ]; do for p in $(pgrep -f "x86sim-aot --jc /home/doc/sy/base"); do grep -q "State:.*T" /proc/$p/status 2>/dev/null || { kill -STOP $p && echo "held $p $(date +%H:%M:%S)"; }; done; sleep 0.5; done) &
echo "take start $(date +%H:%M:%S) load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2)"
s=$(date +%s); bin/simyard take > /tmp/base-take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s end $(date +%H:%M:%S) load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2)"
touch /tmp/hold.stop /tmp/psb.stop; sleep 1; pkill -CONT -f "x86sim-aot --jc /home/doc/sy/base"; sleep 2; echo COLDDONE

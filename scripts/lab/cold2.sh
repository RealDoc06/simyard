#!/usr/bin/env bash
# cold2.sh TAG: stop the sy/base pool, then take with the CPU sampler on, then the first install with it on.
cd ~/wt/base; export SIMYARD_HOME=~/sy/base; tag=$1
bin/simyard release > /dev/null 2>&1; sleep 30; node ~/wt/xb.mjs x86sim pool down --pool s32191e9 --force > /dev/null 2>&1; sleep 10
rm -f /tmp/psb.stop; (python3 ~/wt/psb.py 1500 > ~/logs/base/$tag.take.ps 2>&1 &)
echo "take start $(date +%H:%M:%S) load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2)"
s=$(date +%s); bin/simyard take > /tmp/base-take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s end $(date +%H:%M:%S) load $(cut -d" " -f1 /proc/loadavg)"
touch /tmp/psb.stop; sleep 2; rm -f /tmp/psb.stop; (python3 ~/wt/psb.py 900 > ~/logs/base/$tag.inst.ps 2>&1 &)
echo "install start $(date +%H:%M:%S)"; s=$(date +%s); bin/simyard install --path ~/apps/Counter.app 2>&1 | tail -1 | cut -c1-60; echo "install rc=$? $(( $(date +%s) - s )) s end $(date +%H:%M:%S) load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2)"
touch /tmp/psb.stop; sleep 2; echo COLDDONE

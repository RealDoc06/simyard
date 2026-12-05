#!/usr/bin/env bash
# fresh2.sh: from a stopped pool: take, install, launch, tap at once, read again, type. Prints what each returned.
cd ~/wt/b; export SIMYARD_HOME=~/sy/b
bin/simyard release >/dev/null 2>&1; n=0; until node ~/wt/x.mjs x86sim pool status --pool se841c81 2>&1 | grep -q "free and ready\|0 free" || [ $n -ge 40 ]; do sleep 5; n=$((n+1)); done
sleep 20; node ~/wt/x.mjs x86sim pool down --pool se841c81 >/dev/null 2>&1; sleep 5
until [ "$(cut -d. -f1 /proc/loadavg)" -lt 28 ]; do sleep 10; done
bin/simyard take > /dev/null 2>&1; echo "take rc=$? load $(cut -d" " -f1 /proc/loadavg)"
bin/simyard install --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
bin/simyard launch --bundle dev.simyard.Counter > /tmp/b-f.txt 2>&1; echo "launch rc=$? elements $(grep -c "^@e" /tmp/b-f.txt) load $(cut -d" " -f1 /proc/loadavg)"
r=$(grep -m1 id=counter /tmp/b-f.txt | grep -oE "^@e[0-9]+"); bin/simyard tap --ref $r > /tmp/b-f2.txt 2>&1; echo "tap $r rc=$? $(grep -c "^@e" /tmp/b-f2.txt) el: $(grep id=counter /tmp/b-f2.txt | cut -c1-45)"
sleep 4; echo "4 s later: $(bin/simyard screen 2>&1 | grep id=counter | cut -c1-45)"
r=$(bin/simyard screen 2>&1 | grep -m1 id=input | grep -oE "^@e[0-9]+"); bin/simyard tap --ref $r > /dev/null 2>&1; echo "type: $(bin/simyard type --text hello 2>&1 | grep "id=echo" | cut -c1-45)"
echo FRESHDONE

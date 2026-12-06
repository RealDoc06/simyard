#!/usr/bin/env bash
# settle39.sh: after proof39, wait for member 1's reset to end (three equal reads in a row), then stop pool se841c81.
cd ~/wt/p35; export SIMYARD_HOME=~/sy/b; P=se841c81; S=~/sy/b/x86sim/data/var/pool/$P.json
state() { python3 -c "import json; print(json.load(open('$S'))['members']['device-a64-$P-1']['state'])" 2>/dev/null || echo unread; }
n=0; for i in $(seq 1 180); do [ "$(state)" = resetting ] && n=0 || n=$((n+1)); [ $n -ge 3 ] && break; sleep 10; done
echo "member 1 is $(state) at $(date +%T)"
bin/simyard release > /dev/null 2>&1; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool $P --force 2>&1 | tail -1
sleep 5; echo "left: $(ps -eo args | grep -c "[s]e841c81") processes, state $(state)"; echo SETTLE39DONE

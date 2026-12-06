#!/usr/bin/env bash
# proof39.sh: #35 at 4a341c1, the x86Sim layer alone. `x86sim pool down --delete --force` (what `simyard pool rm`
# runs) refuses under the pool lock while a phone runs and while a member is being reset. Pool se841c81 on sy/b.
. ~/wt/q.sh; cd ~/wt/p35; export SIMYARD_HOME=~/sy/b; P=se841c81; S=~/sy/b/x86sim/data/var/pool/$P.json
X() { timeout 300 node ~/wt/xb.mjs x86sim "$@" 2>&1 | tr "\n" " " | tail -c 400; echo; }
orphans() { for p in $(pgrep -f "^sleep 2147483647"); do tr "\0" "\n" < /proc/$p/environ 2>/dev/null | grep -q "^A64_DEVICE=.*$P" && kill $p; done; }
state() { python3 -c "import json; print(json.load(open('$S'))['members']['device-a64-$P-1']['state'])" 2>/dev/null || echo none; }
echo "start $(date +%T), load $(cut -d" " -f1 /proc/loadavg)"
q; echo "template start: $(X --phone $P-template start)"; sleep 20
echo "x86sim delete while the template runs: $(X pool down --delete --force --pool $P)"
echo "template stop: $(X --phone $P-template stop)"; sleep 10; orphans
q; echo "take: $(timeout 3000 bin/simyard take 2>&1 | tr "\n" " ")"
echo "release with a restart reset: $(X pool release $P-1 --pool $P --reset restart)"
echo "member 1 is $(state); x86sim delete now: $(X pool down --delete --force --pool $P)"
for i in $(seq 1 90); do [ "$(state)" = resetting ] || break; sleep 10; done
echo "member 1 is $(state); folders $(ls ~/sy/b/x86sim/data/var | grep -c "device-a64-$P"), state file $([ -e $S ] && echo kept || echo gone)"
bin/simyard release > /dev/null 2>&1; X pool down --pool $P --force > /dev/null; orphans
echo "end $(date +%T)"; echo PROOF39DONE

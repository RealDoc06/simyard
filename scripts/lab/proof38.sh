#!/usr/bin/env bash
# proof38.sh: #35 after the narrow check (4a341c1) on sy/b, pool se841c81 (disposable). A stale clone refuses at
# start and at take (with the rm line) and a take adds no member; save refuses it; pool rm refuses while a phone
# runs and while one is being reset; pool rm with a failure half way, then a retry, leaves nothing; the next take
# builds the pool again. Every heavy step waits for other agents' quiet windows first (q).
. ~/wt/q.sh; cd ~/wt/p35; export SIMYARD_HOME=~/sy/b; P=se841c81
V=~/sy/b/x86sim/data/var; D=$V/device-a64-$P-1; M1=$V/.device-a64-$P-1.unsynced; S=$V/pool/$P.json
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
X() { timeout 300 node ~/wt/xb.mjs x86sim "$@" 2>&1 | tr "\n" " " | tail -c 400; echo; }
orphans() { for p in $(pgrep -f "^sleep 2147483647"); do tr "\0" "\n" < /proc/$p/environ 2>/dev/null | grep -q "^A64_DEVICE=.*$P" && kill $p; done; }
down() { bin/simyard release > /dev/null 2>&1; sleep 3; X pool down --pool $P --force > /dev/null; sleep 3; orphans; }
members() { python3 -c "import json; print(len(json.load(open('$S'))['members']))" 2>/dev/null || echo none; }
markers() { ls -a $V | grep -c "unsynced"; }
left() { echo "markers $(markers), folders $(ls $V | grep -c "device-a64-$P"), state $(ls $V/pool | grep -c "^$P\.json")"; }
take() { q; s=$(date +%s); out=$(timeout 3000 bin/simyard take 2>&1); rc=$?; echo "take rc=$rc $(( $(date +%s) - s )) s, $(st): $(echo "$out" | tr "\n" " " | tail -c 300)"; }
rmpool() { q; s=$(date +%s); out=$(bin/simyard pool rm $P 2>&1); echo "pool rm rc=$? $(( $(date +%s) - s )) s: $(echo "$out" | tr "\n" " " | tail -c 300)"; }
echo "start $(date +%T), boot $(cat /proc/sys/kernel/random/boot_id), $(st)"
down; export SIMYARD_POOL_SKIP_SYNC=1; take
echo "  marker '$(cat $M1 2>/dev/null || echo none)', members $(members)"
down; echo 00000000-0000-0000-0000-000000000000 > $M1
echo "== stale member 1"
echo "  start: $(X --phone $P-1 start)"
for i in 1 2; do echo -n "  simyard $i: "; take; echo "    members $(members)"; done
echo "  save: $(X saved save $P-1 p38stale)"; X saved rm p38stale > /dev/null 2>&1
echo "== in use"
q; echo "  template start: $(X --phone $P-template start)"; sleep 20
echo -n "  while the template runs: "; rmpool
echo "  template stop: $(X --phone $P-template stop)"; sleep 10; orphans
cat /proc/sys/kernel/random/boot_id > $M1   # test harness only: member 1 usable again for the reset case
take; echo "  release with a restart reset: $(X pool release $P-1 --pool $P --reset restart)"; sleep 2
echo -n "  while member 1 is being reset: "; rmpool
for i in $(seq 1 90); do python3 -c "import json,sys; sys.exit(json.load(open('$S'))['members']['device-a64-$P-1']['state'] != 'resetting')" || break; sleep 10; done
down
echo "== a failure half way, then a retry"
echo 00000000-0000-0000-0000-000000000000 > $M1
mkdir -p $D/data/p38ro && touch $D/data/p38ro/f && chmod 555 $D/data/p38ro
echo -n "  first: "; rmpool
echo "    after it: $(left), sim.env $([ -e $D/sim.env ] && echo kept || echo gone), member 1 folder $([ -d $D ] && echo kept || echo gone)"
chmod 755 $D/data/p38ro 2>/dev/null
[ -d $D ] || { rm -f $M1; mkdir -p $M1/x; echo "    a folder put at member 1's marker path"; }
echo -n "  retry: "; rmpool
echo "    after it: $(left)"
echo "== build again"
export SIMYARD_POOL_SKIP_SYNC=0; take
echo "  $(left), members $(members)"
down; echo "end $(date +%T), $(st)"; echo PROOF38DONE

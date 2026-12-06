#!/usr/bin/env bash
# proof37.sh: the rest of the #35 proofs (99052f5 plus the take message fix) on sy/b, pool se841c81, after
# proof36 (refusals, pool rm, overlay scan done). Builds the pool (opt-in on), renew; then with an old boot id in
# member 1's marker two simyard takes fail with the gate's message alone and the member count stays; pool rm with
# the stopped phone still leased; the next take (opt-in off) builds the pool again, renew works, no marker.
. ~/wt/q.sh; cd ~/wt/p35; export SIMYARD_HOME=~/sy/b; P=se841c81
V=~/sy/b/x86sim/data/var; M1=$V/.device-a64-$P-1.unsynced; S=$V/pool/$P.json
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
X() { timeout 300 node ~/wt/xb.mjs x86sim "$@" 2>&1 | tr "\n" " " | tail -c 400; echo; }
orphans() { for p in $(pgrep -f "^sleep 2147483647"); do tr "\0" "\n" < /proc/$p/environ 2>/dev/null | grep -q "^A64_DEVICE=.*$P" && kill $p; done; }
members() { python3 -c "import json; print(len(json.load(open('$S'))['members']))" 2>/dev/null || echo none; }
expires() { python3 -c "import json; m=json.load(open('$S'))['members']['device-a64-$P-1']; print((m.get('lease') or {}).get('expires'))" 2>/dev/null; }
markers() { ls -a $V | grep -c "unsynced"; }
take() { q; s=$(date +%s); out=$(timeout 3000 bin/simyard take 2>&1); rc=$?; echo "take rc=$rc $(( $(date +%s) - s )) s, $(st): $(echo "$out" | tr "\n" " " | tail -c 300)"; }
renew() { a=$(expires); X pool renew $P-1 --pool $P --ttl 3600 > /dev/null; echo "renew: lease expiry $a -> $(expires)"; }
echo "start $(date +%T), boot $(cat /proc/sys/kernel/random/boot_id), $(st)"
export SIMYARD_POOL_SKIP_SYNC=1; take
echo "  marker '$(cat $M1 2>/dev/null || echo none)', members $(members), $(renew)"
echo "  stop the leased phone: $(X --phone $P-1 stop)"; sleep 10; orphans
echo 00000000-0000-0000-0000-000000000000 > $M1
for i in 1 2; do echo -n "  simyard $i: "; take; echo "    members $(members)"; done
q; s=$(date +%s); out=$(bin/simyard pool rm $P 2>&1); echo "  pool rm rc=$? $(( $(date +%s) - s )) s: $(echo "$out" | tr "\n" " " | tail -c 300)"
echo "  after: markers $(markers), folders $(ls $V | grep -c "device-a64-$P"), state $(ls $V/pool | grep -c "^$P")"
export SIMYARD_POOL_SKIP_SYNC=0; take
echo "  markers $(markers), members $(members), $(renew)"
bin/simyard release > /dev/null 2>&1; sleep 3; X pool down --pool $P --force > /dev/null; orphans
echo "end $(date +%T), $(st)"; echo PROOF37DONE

#!/usr/bin/env bash
# proof36.sh: the #35 fallback with `simyard pool rm` (99052f5) on sy/b, pool se841c81 (disposable).
# A take with the opt-in on writes the marker and renew works; with old boot ids in the members' markers, start and
# restart refuse, two simyard takes fail with the gate's message and leave the member count unchanged; pool rm
# refuses while a phone of the pool runs, then removes it although a stopped phone keeps its lease; no marker is
# left; the next take builds the pool and renew works. Then the overlay delete scan with markers beside the folders.
cd ~/wt/p35; export SIMYARD_HOME=~/sy/b; P=se841c81
V=~/sy/b/x86sim/data/var; M1=$V/.device-a64-$P-1.unsynced; M2=$V/.device-a64-$P-2.unsynced; S=$V/pool/$P.json
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
X() { timeout 300 node ~/wt/xb.mjs x86sim "$@" 2>&1 | tr "\n" " " | tail -c 400; echo; }
orphans() { for p in $(pgrep -f "^sleep 2147483647"); do tr "\0" "\n" < /proc/$p/environ 2>/dev/null | grep -q "^A64_DEVICE=.*$P" && kill $p; done; }
guests() { for p in $(pgrep -f "[l]aunchd_sim"); do grep -qas "device-a64-$P-1" /proc/$p/cmdline /proc/$p/environ && echo $p; done | wc -l; }
members() { python3 -c "import json; print(len(json.load(open('$S'))['members']))" 2>/dev/null || echo none; }
markers() { ls -a $V | grep -c "unsynced"; }
take() { s=$(date +%s); out=$(timeout 3000 bin/simyard take 2>&1); rc=$?; echo "take rc=$rc $(( $(date +%s) - s )) s: $(echo "$out" | tr "\n" " " | tail -c 300)"; }
while [ -e ~/quiet-window ] && [ $(( $(date +%s) - $(stat -c %Y ~/quiet-window) )) -lt 3600 ]; do sleep 30; done
echo "start $(date +%T), boot $(cat /proc/sys/kernel/random/boot_id), $(st)"
bin/simyard release > /dev/null 2>&1; sleep 3; X pool down --pool $P --force > /dev/null; sleep 3; orphans
export SIMYARD_POOL_SKIP_SYNC=1; take
echo "  marker '$(cat $M1 2>/dev/null || echo none)', members $(members), $(st)"
for p in $(pgrep -x SpringBoard); do grep -qas "$P-1" /proc/$p/environ && echo "  SpringBoard $(grep ^Seccomp: /proc/$p/status | tr "\t" " ")"; done
echo "  renew: $(X pool renew $P-1 --pool $P --ttl 3600)"
echo "  stop the leased phone: $(X --phone $P-1 stop)"; sleep 10; orphans
for m in $M1 $M2; do echo 00000000-0000-0000-0000-000000000000 > $m; done
echo "  start: $(X --phone $P-1 start)"; sleep 15; echo "    marker '$(cat $M1)', guests $(guests)"
echo "  restart: $(X --phone $P-1 restart)"; sleep 15; echo "    marker '$(cat $M1)', guests $(guests)"
for i in 1 2; do echo -n "  simyard $i: "; take; echo "    members $(members), folders $(ls $V | grep -c "^device-a64-$P-[0-9]*$")"; done
echo "  template start: $(X --phone $P-template start)"
for i in $(seq 1 60); do node ~/wt/xb.mjs aot sim status --json 2>/dev/null | grep -q "\"$P-template\".*\"state\": *\"off\"" || break; sleep 5; done
s=$(date +%s); out=$(bin/simyard pool rm $P 2>&1); echo "  pool rm while the template runs rc=$? $(( $(date +%s) - s )) s: $(echo "$out" | tr "\n" " " | tail -c 300)"
echo "  template stop: $(X --phone $P-template stop)"; sleep 10; orphans
echo "== overlay delete scan, markers here: $(markers)"
F=sfa0e001; echo "{\"pool\":\"$F\",\"model\":\"\",\"cost_mb\":0,\"watch_model\":null,\"members\":{}}" > $V/pool/$F.json; mkdir -p $V/pool/device-a64-$F-template.lower
echo "  delete with hidden markers: $(X pool down --delete --pool $F) lower left $(ls -d $V/pool/device-a64-$F-template.lower 2>/dev/null | wc -l)"
echo "{\"pool\":\"$F\",\"model\":\"\",\"cost_mb\":0,\"watch_model\":null,\"members\":{}}" > $V/pool/$F.json; mkdir -p $V/pool/device-a64-$F-template.lower; touch $V/device-a64-$F-decoy.unsynced
echo "  delete with a marker named like the earlier build's: $(X pool down --delete --pool $F) lower left $(ls -d $V/pool/device-a64-$F-template.lower 2>/dev/null | wc -l)"
rm -rf $V/device-a64-$F-decoy.unsynced $V/pool/device-a64-$F-template.lower $V/pool/$F.json $V/pool/$F.lock
echo "== pool rm, $(st)"
s=$(date +%s); out=$(bin/simyard pool rm $P 2>&1); echo "  pool rm rc=$? $(( $(date +%s) - s )) s: $(echo "$out" | tr "\n" " " | tail -c 300)"
echo "  after: markers $(markers), folders $(ls $V | grep -c "device-a64-$P"), state $(ls $V/pool | grep -c "^$P")"
export SIMYARD_POOL_SKIP_SYNC=0; take
echo "  markers $(markers), members $(members), renew: $(X pool renew $P-1 --pool $P --ttl 900), $(st)"
bin/simyard release > /dev/null 2>&1; sleep 3; X pool down --pool $P --force > /dev/null; orphans
echo "end $(date +%T), $(st)"; echo PROOF36DONE

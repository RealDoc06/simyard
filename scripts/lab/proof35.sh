#!/usr/bin/env bash
# proof35.sh: the #35 fallback on sy/b, pool se841c81 (disposable). Plain pool, then an overlay pool, then plain again:
# a take with the opt-in on writes the marker and renew works; an old boot id in the marker makes start, restart and
# simyard take refuse with the gate's message; the command it names deletes the pool and every marker; the next take
# builds the pool again.
cd ~/wt/p35; export SIMYARD_HOME=~/sy/b; P=se841c81
V=~/sy/b/x86sim/data/var; M=$V/.device-a64-$P-1.unsynced
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
X() { timeout 300 node ~/wt/xb.mjs x86sim "$@" 2>&1 | tr "\n" " " | tail -c 400; echo; }
orphans() { for p in $(pgrep -f "^sleep 2147483647"); do tr "\0" "\n" < /proc/$p/environ 2>/dev/null | grep -q "^A64_DEVICE=.*$P" && kill $p; done; }
down() { bin/simyard release > /dev/null 2>&1; sleep 3; X pool down --pool $P --force > /dev/null; sleep 3; orphans; }
guests() { for p in $(pgrep -f "[l]aunchd_sim"); do grep -qas "device-a64-$P-1" /proc/$p/cmdline /proc/$p/environ && echo $p; done | wc -l; }
markers() { ls -a $V | grep -c "unsynced"; }
take() { s=$(date +%s); out=$(timeout 3000 bin/simyard take 2>&1); rc=$?; echo "take rc=$rc $(( $(date +%s) - s )) s: $(echo "$out" | tr "\n" " " | tail -c 300)"; }
recreate() {  # the README's command
  s=$(date +%s); out=$(node -e 'import("./src/x86sim.ts").then((m) => m.run("x86sim", ["pool", "down", "--delete", "--force", "--pool", process.argv[1]]))' $P 2>&1); rc=$?
  echo "delete rc=$rc $(( $(date +%s) - s )) s: $(echo "$out" | tr "\n" " " | tail -c 200)"
  echo "  after delete: markers $(markers), folders $(ls $V | grep -c "device-a64-$P"), state $(ls ~/sy/b/x86sim/data/var/pool 2>/dev/null | grep -c "^$P"), lower $(ls ~/sy/b/x86sim/data/var/pool 2>/dev/null | grep -c "$P.*lower")"
}
case_() {  # $1: plain or overlay
  echo "== $1, $(st)"
  down; export SIMYARD_POOL_SKIP_SYNC=1; take
  echo "  marker '$(cat $M 2>/dev/null || echo none)', boot $(cat /proc/sys/kernel/random/boot_id), overlay lower $(cat $V/device-a64-$P-1/data.lower 2>/dev/null || echo none), $(st)"
  for p in $(pgrep -x SpringBoard); do grep -qas "$P-1" /proc/$p/environ && echo "  SpringBoard $(grep ^Seccomp: /proc/$p/status | tr "\t" " ")"; done
  echo "  renew: $(X pool renew $P-1 --pool $P --ttl 900)"
  down; echo 00000000-0000-0000-0000-000000000000 > $M
  echo "  start: $(X --phone $P-1 start)"; sleep 15; echo "    marker '$(cat $M)', guests $(guests)"
  echo "  restart: $(X --phone $P-1 restart)"; sleep 15; echo "    marker '$(cat $M)', guests $(guests)"
  echo -n "  simyard "; take
  recreate
}
echo "start $(date +%T), $(st)"
case_ plain
export X86SIM_POOL_OVERLAY=1; case_ overlay; unset X86SIM_POOL_OVERLAY
echo "== plain again, opt-in off, $(st)"
export SIMYARD_POOL_SKIP_SYNC=0; take
echo "  markers $(markers), renew: $(X pool renew $P-1 --pool $P --ttl 900)"
down; echo "end $(date +%T), $(st)"; echo PROOF35DONE

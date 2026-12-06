#!/usr/bin/env bash
# prep6.sh: #30 rerun prep on sy/b. Installs the #30 set (timed: launcher and translator build), retranslates the
# runtime under the new key with no phone running (timed, free disk sampled every 2 s for the peak), pins the new
# image and the stock one in tmp/pair, then takes the phone with the fixed translator and installs Counter.
. ~/wt/q.sh; cd ~/wt/p30f; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
J=~/sy/b/x86sim/data/app/0.10.2/darling/libexec/darling/usr/libexec/darling/libarm64jit.so; K=~/sy/b/tmp/pair; C=~/sy/b/x86sim/cache/jc-24C5049d
D=~/sy/b/x86sim/data/var/device-a64-se841c81-1
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
free() { df -B1M --output=avail ~ | tail -1 | tr -d " "; }
orphans() { for p in $(pgrep -f "^sleep 2147483647"); do tr "\0" "\n" < /proc/$p/environ 2>/dev/null | grep -q "^A64_DEVICE=.*se841c81" && kill $p; done; }
while [ -e ~/quiet-window ] && [ $(( $(date +%s) - $(stat -c %Y ~/quiet-window) )) -lt 3600 ]; do sleep 30; done
bin/simyard release > /dev/null 2>&1; sleep 3; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force > /dev/null 2>&1; sleep 3; orphans
q; a="$(st)"; s=$(date +%s); CARGO_BUILD_JOBS=4 scripts/apply-patches.sh apply 2>&1 | tail -2; echo "setup patches (#30 set, with translator) rc=${PIPESTATUS[0]} $(( $(date +%s) - s )) s, start $a, end $(st)"
scripts/apply-patches.sh status; echo "status rc=$?"; cp -a $J $K/fix.so; sha256sum $J $K/stock.so | cut -c1-8
mount | grep -q sy/b/x86sim/data/runtimes || { echo "runtime not mounted"; exit 1; }
rm -f $K/*068247.aot $C/*068247.aot
q; f0=$(free); min=$f0; a="$(st)"; s=$(date +%s)
node ~/wt/xb.mjs aot --device $D update > ~/logs/b/p6.update-fix.txt 2>&1 & u=$!
while kill -0 $u 2>/dev/null; do f=$(free); [ $f -lt $min ] && min=$f; sleep 2; done
echo "retranslation under the new key $(( $(date +%s) - s )) s, start $a, end $(st), free $f0 MB, lowest $min MB (peak extra $(( f0 - min )) MB), after $(free) MB: $(tail -c 200 ~/logs/b/p6.update-fix.txt | tr "\n" " ")"
ln $C/*068247.aot $K/ && ls -li $K/*.aot
q; a="$(st)"; s=$(date +%s); X86SIM_LIMITS_WAIT=1800 timeout 3000 bin/simyard take > ~/logs/b/p6.take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, start $a, end $(st)"
bin/simyard install --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
df -h ~ | tail -1; echo PREP6DONE

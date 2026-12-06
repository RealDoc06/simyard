#!/usr/bin/env bash
# chain4.sh: the #30 rerun again after pair5.py's crash (fixed translator back in place, take, Counter, run5.sh),
# then #35 at 4a341c1 installed into sy/b once every phone there is off, and its proofs (proof38.sh).
. ~/wt/q.sh; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
J=~/sy/b/x86sim/data/app/0.10.2/darling/libexec/darling/usr/libexec/darling/libarm64jit.so
orphans() { for p in $(pgrep -f "^sleep 2147483647"); do tr "\0" "\n" < /proc/$p/environ 2>/dev/null | grep -q "^A64_DEVICE=.*se841c81" && kill $p; done; }
down() { bin/simyard release > /dev/null 2>&1; sleep 3; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force > /dev/null 2>&1; sleep 5; orphans
  for i in $(seq 1 60); do node ~/wt/xb.mjs aot sim status --json 2>/dev/null | grep -q '"state": *"\(starting\|running\|stopping\|unresponsive\)"' || break; sleep 5; done; }
cd ~/wt/p30f; down
cp -a ~/sy/b/tmp/pair/fix.so $J.tmp && mv -f $J.tmp $J; sha256sum $J | cut -c1-8
q; s=$(date +%s); X86SIM_LIMITS_WAIT=1800 timeout 3000 bin/simyard take > ~/logs/b/p7.take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s"
bin/simyard install --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
sleep 900; ~/wt/run5.sh; echo RUN5CHAINDONE
cd ~/wt/p30f; down; cd ~/wt/p35
tar xf ~/wt/p35-4a341c1.tar
q; s=$(date +%s); CARGO_BUILD_JOBS=4 scripts/apply-patches.sh apply 2>&1 | tail -2; echo "APPLY 4a341c1 rc=${PIPESTATUS[0]} $(( $(date +%s) - s )) s"
scripts/apply-patches.sh status; rc=$?; echo "status rc=$rc"
[ $rc = 0 ] && ~/wt/proof38.sh > ~/wt/proof38.log 2>&1; echo CHAIN4DONE

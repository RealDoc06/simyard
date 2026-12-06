#!/usr/bin/env bash
# chain3.sh: #35 pair 5 in a quiet window, the #30 rerun (prep6.sh, run5.sh), then #35 at 4a341c1 installed into
# sy/b and its proofs (proof38.sh). Heavy steps wait for other agents' windows (q.sh).
. ~/wt/q.sh
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
q; s=$(date +%s); echo "speed agent, #35 pair 5, until $(date -d @$((s + 2700)) +%H:%M)" > ~/quiet-window
while ! { awk "{exit !(\$1 < 8)}" /proc/loadavg && awk -F"[ =]" "NR==1{exit !(\$3 < 15)}" /proc/pressure/io; } && [ $(( $(date +%s) - s )) -lt 900 ]; do sleep 10; done
echo "window 5 open $(date +%T) after $(( $(date +%s) - s )) s, $(st)"
~/wt/pair35.sh 5 5; rm -f ~/quiet-window; echo "window closed $(date +%T)"
echo CHAIN35DONE
~/wt/prep6.sh; sleep 900; ~/wt/run5.sh; echo RUN5CHAINDONE
q; cd ~/wt/p35; export SIMYARD_HOME=~/sy/b
cp scripts/apply-patches.sh /tmp/ap.sh; tar xf ~/wt/p35-4a341c1.tar
s=$(date +%s); CARGO_BUILD_JOBS=4 scripts/apply-patches.sh apply 2>&1 | tail -2; echo "APPLY 4a341c1 rc=${PIPESTATUS[0]} $(( $(date +%s) - s )) s"
scripts/apply-patches.sh status; echo "status rc=$?"
~/wt/proof38.sh > ~/wt/proof38.log 2>&1; echo CHAIN3DONE

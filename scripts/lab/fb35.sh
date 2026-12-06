#!/usr/bin/env bash
# fb35.sh: after win35.sh, the #35 fallback (6f23ea1): install into sy/b (keeping p35's apply-patches.sh from #30),
# the 0046 unit tests in the patched launcher source, then proof35.sh. One heavy step at a time; none while another
# agent's quiet-window file is younger than 60 min.
while ! grep -q WIN35DONE ~/wt/win35.log; do sleep 30; done
quiet() { while [ -e ~/quiet-window ] && [ $(( $(date +%s) - $(stat -c %Y ~/quiet-window) )) -lt 3600 ]; do sleep 30; done; }
quiet; cd ~/wt/p35; export SIMYARD_HOME=~/sy/b
bin/simyard release > /dev/null 2>&1; sleep 3; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force > /dev/null 2>&1
cp scripts/apply-patches.sh /tmp/ap30.sh && tar xf ~/wt/p35-6f23ea1.tar && cp /tmp/ap30.sh scripts/apply-patches.sh
rm -f ~/sy/b/x86sim/data/var/device-a64-*.unsynced   # the earlier build's marker name (cf22ec0), now hidden
s=$(date +%s); CARGO_BUILD_JOBS=4 scripts/apply-patches.sh apply 2>&1 | tail -3; echo "APPLY rc=${PIPESTATUS[0]} $(( $(date +%s) - s )) s"
scripts/apply-patches.sh status; echo "status rc=$?"
cp -r ~/sy/b/tmp/t35fb/. ~/sy/b/tmp/t35/ && sed -i "s/-- elided_sync a_device_boots_only a_copy_/-- elided_sync a_device_boots_only a_pool_delete_retires/" ~/wt/test35.sh
quiet; ~/wt/test35.sh
echo FB35DONE
quiet; ~/wt/proof35.sh

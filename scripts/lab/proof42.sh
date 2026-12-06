#!/usr/bin/env bash
# proof42.sh: proof41's clone check with simctl's argument order (clone DEVICE NEWNAME), then the same clone with
# member 1 not stale, to show the refusal is the gate's and not the arguments'. Clone removed after.
cd ~/wt/p35; export SIMYARD_HOME=~/sy/b; P=se841c81
V=~/sy/b/x86sim/data/var; M1=$V/.device-a64-$P-1.unsynced
X() { timeout 600 node ~/wt/xb.mjs x86sim "$@" 2>&1 | tr "\n" " " | tail -c 400; echo; }
echo "start $(date +%T), marker '$(cat $M1 2>/dev/null || echo none)'"
cp -p $M1 /tmp/p42.marker
echo 00000000-0000-0000-0000-000000000000 > $M1
echo "stale: $(X clone $P-1 p42stale)"
echo "  device-a64-p42stale: $([ -e $V/device-a64-p42stale ] && echo made || echo none)"
cp -p /tmp/p42.marker $M1   # test harness: member 1 as it was
echo "not stale: $(X clone $P-1 p42ok)"
echo "  device-a64-p42ok: $([ -e $V/device-a64-p42ok ] && echo made || echo none)"
[ -e $V/device-a64-p42ok ] && echo "  removed: $(X device delete p42ok)"
echo "end $(date +%T)"; echo PROOF42DONE

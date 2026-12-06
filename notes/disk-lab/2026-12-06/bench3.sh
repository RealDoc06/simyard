#!/bin/bash
# bench3.sh: first boot of a fresh clone of the same template, phones on XFS (reflink) against ext4 (full copy),
# in a quiet window this script opens. Home c, pool s80d8f76 stopped meanwhile; XFS unmounted for the ext4 run.
set -u
export SIMYARD_HOME=~/sy/c
V=$SIMYARD_HOME/x86sim/data/var
IMG=$SIMYARD_HOME/phones-xfs.img
TPL=$SIMYARD_HOME/tmp/tpl
st() { echo "== $(date +%T) load=$(cut -d" " -f1 /proc/loadavg) io=$(sed -n "s/^some avg10=\([0-9.]*\).*/\1/p" /proc/pressure/io) $*"; }
x() { ~/wt/x.sh "$@" 2>&1; }
~/wt/quiet.sh
[ -e ~/quiet-window ] && [ -n "$(find ~/quiet-window -mmin -60)" ] && { st "window of someone else open; stop"; exit 1; }
echo "disk agent: XFS vs ext4 first boot, until $(date -d +45min +%H:%M)" > ~/quiet-window
trap "rm -f ~/quiet-window" EXIT
st "window open"
x x86sim pool down --pool s80d8f76 | tail -1
for i in $(seq 60); do awk "{exit !(\$1 < 4)}" /proc/loadavg && break; sleep 10; done
st "settled"
rm -rf $TPL; mkdir -p $TPL; cp -a $V/device-a64-s80d8f76-template $TPL/
run() { # run POOL: clone the template into POOL and boot one phone, timed
  local p=$1 t0
  cp -a --reflink=auto $TPL/device-a64-s80d8f76-template $V/device-a64-$p-template
  jq ".pool=\"$p\" | .members={}" <<<"$POOLJSON" > $V/pool/$p.json
  st "$p up 1 ($(df --output=fstype $V | tail -1)), used $(df -B1 --output=used $V | tail -1)"
  t0=$SECONDS
  x x86sim pool up 1 --model "iPhone 17 Pro" --os 24C5049d --pool $p --json | grep -vE "^\s*[\[\]{}]" | tail -4
  st "$p up done in $((SECONDS - t0)) s, used $(df -B1 --output=used $V | tail -1)"
  x x86sim pool down --delete --pool $p | tail -1
  rm -f $V/pool/$p.json
}
POOLJSON=$(cat $V/pool/s80d8f76.json)
run s0000f5a
sudo -n umount $V || { st "umount failed"; fuser -vm $V 2>&1 | head; exit 1; }
st "XFS unmounted; under it: $(ls $V | tr "\n" " ")"
mkdir -p $V/pool $V/run
run s0000e4a
sudo -n mount -o loop $IMG $V && st "XFS mounted again: $(ls $V | tr "\n" " ")"
rm -rf $TPL
st done

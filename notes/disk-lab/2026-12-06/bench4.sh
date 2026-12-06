#!/bin/bash
# bench4.sh: first boot of a fresh clone of the same template, phones on XFS (reflink) against ext4 (full copy),
# in a quiet window this script opens. The ext4 side is a full copy of the XFS phone folder (template, pool files,
# run folders), so the two differ only in the file system. x86Sim output kept in ~/logs/c/bench4-*.out.
set -u
V=/home/doc/sy/c/x86sim/data/var
COPY=/home/doc/sy/c/tmp/var-copy
IMG=/home/doc/sy/c/phones-xfs.img
export SIMYARD_HOME=/home/doc/sy/c
st() { echo "== $(date +%T) load=$(cut -d" " -f1 /proc/loadavg) io=$(sed -n "s/^some avg10=\([0-9.]*\).*/\1/p" /proc/pressure/io) $*"; }
x() { ~/wt/x.sh "$@" 2>&1; }
~/wt/quiet.sh
[ -n "$(find ~/quiet-window -mmin -60 2>/dev/null)" ] && { st "window of someone else open; stop"; exit 1; }
echo "disk agent: XFS vs ext4 first boot, until $(date -d +45min +%H:%M)" > ~/quiet-window
trap "rm -f ~/quiet-window" EXIT
st "window open"
x x86sim pool down --pool s80d8f76 | tail -1
for i in $(seq 60); do awk "{exit !(\$1 < 4)}" /proc/loadavg && break; sleep 10; done
st "settled"
run() { # run POOL: clone the template into POOL and boot one phone, timed
  local p=$1 t0 out=~/logs/c/bench4-$1.out
  cp -a --reflink=auto "${V:?}/device-a64-s80d8f76-template" "${V:?}/device-a64-$p-template"
  jq ".pool=\"$p\" | .members={}" "${V:?}/pool/s80d8f76.json" > "${V:?}/pool/$p.json"
  st "$p up 1 on $(df --output=fstype "$V" | tail -1), used $(df -B1 --output=used "$V" | tail -1)"
  t0=$SECONDS
  x x86sim pool up 1 --model "iPhone 17 Pro" --os 24C5049d --pool $p --json > $out
  st "$p up done in $((SECONDS - t0)) s, used $(df -B1 --output=used "$V" | tail -1)"
  grep -E "cloned|home|fail|error|booting" $out | head -5
  x x86sim pool down --delete --pool $p | tail -1
  rm -f "${V:?}/pool/$p.json"
}
run s0000f5b
rm -rf "${COPY:?}"; mkdir -p "${COPY:?}"; cp -a "${V:?}/." "${COPY:?}/"
st "phone folder copied ($(du -sh "$COPY" | cut -f1))"
sudo -n umount "${V:?}" || { st "umount failed"; exit 1; }
st "XFS unmounted; under it before: $(ls -A "$V" | tr "\n" " ")"
rm -rf "${V:?}/pool" "${V:?}/run"
cp -a "${COPY:?}/." "${V:?}/"
run s0000e4b
rm -rf "${V:?}"/device-a64-* "${V:?}"/run-a64-* "${V:?}/pool" "${V:?}/run"
st "ext4 phone folder emptied: $(ls -A "$V" | tr "\n" " ")"
sudo -n mount -o loop "$IMG" "${V:?}" && st "XFS mounted again: $(ls "$V" | tr "\n" " ")"
rm -rf "${COPY:?}"
st done

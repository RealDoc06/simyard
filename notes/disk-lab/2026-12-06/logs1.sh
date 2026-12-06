#!/bin/bash
# logs1.sh: the os_log store trimmed under a running phone (code ~/wt/h). A phone is taken, its store measured,
# `simyard logs` and a screenshot taken; it is released (simyard trims to 64 MB a book), then trimmed further to
# 1 MB a book while it runs, to show logd carries on. Two minutes later: store measured again, taken again, logs
# and screenshot again.
set -u
export SIMYARD_HOME=/home/doc/sy/c
SY=~/wt/h/bin/simyard
OUT=~/logs/c/logs1
mkdir -p $OUT
st() { echo "== $(date +%T) load=$(cut -d" " -f1 /proc/loadavg) $*"; }
store() { local s=/home/doc/sy/c/x86sim/data/var/device-a64-$1/data/var/db/diagnostics b; for b in Persist Special Signpost HighVolume; do printf "%s %s files %s bytes, newest %s; " $b "$(ls $s/$b | grep -c tracev3)" "$(du -sb $s/$b | cut -f1)" "$(ls $s/$b | grep tracev3 | tail -1)"; done; echo; }
~/wt/quiet.sh
st "take"; $SY take --phone lg | tail -3
phone=$(jq -r ".members|to_entries[]|select(.value.lease.holder==\"simyard:lg\")|.key|sub(\"device-a64-\";\"\")" /home/doc/sy/c/x86sim/data/var/pool/s80d8f76.json)
[ -n "$phone" ] || { st "no phone leased; stop"; exit 1; }
st "phone $phone"; store $phone
$SY logs --phone lg 2>&1 | head -5
$SY screenshot --phone lg --path $OUT/before.png 2>&1 | tail -1
st "release (trims to 64 MB a book)"; $SY release --phone lg; store $phone
st "trim to 1 MB a book while it runs"
(cd ~/wt/h && node -e "const m = await import(\"./src/logstore.ts\"); console.log(\"freed\", await m.trimLogStore(\"/home/doc/sy/c/x86sim/data/var/device-a64-$phone/data/var/db/diagnostics\", 1 << 20));")
store $phone
sleep 120
st "two minutes later"; store $phone
$SY take --phone lg | tail -3
$SY logs --phone lg 2>&1 | head -5
$SY screen --phone lg 2>&1 | head -8
$SY screenshot --phone lg --path $OUT/after.png 2>&1 | tail -1
sleep 60; st "three minutes after the trim"; store $phone
$SY release --phone lg
st done

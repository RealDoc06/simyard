#!/bin/bash
# bench2.sh: in home c on its XFS phone volume: fresh clones only (the old members go), a second runtime installed,
# three phones taken (disk right after each clone and after each boot), runtime rm of the second runtime while the
# phones run, an hour of soak (disk every 10 min), then the log store trim of release on p1.
set -u
export SIMYARD_HOME=~/sy/c
V=$SIMYARD_HOME/x86sim/data/var
C=$SIMYARD_HOME/x86sim/cache
SY=~/wt/d/bin/simyard
SYE=~/wt/e/bin/simyard
P=s80d8f76
used() { df -B1 --output=used "$1" | tail -n 1 | tr -d " "; }
st() { echo "== $(date +%T) load=$(cut -d" " -f1-3 /proc/loadavg) io=$(awk "/^some/{print \$2}" /proc/pressure/io) xfs=$(used "$V") root=$(used /) $*"; }
sizes() {
  for d in "$V"/device-a64-*; do
    b=$d/data
    echo "   $(basename "$d") du=$(du -sxB1 "$d" | cut -f1) diagnostics=$(du -sB1 "$b/var/db/diagnostics" 2>/dev/null | cut -f1) uuidtext=$(du -sB1 "$b/var/db/uuidtext" 2>/dev/null | cut -f1) MobileAsset=$(du -sB1 "$b/private/var/MobileAsset" 2>/dev/null | cut -f1)"
  done
}
( prev=""; n=0
  while [ ! -f ~/logs/c/bench2.stop ]; do
    dirs=$(ls -1 "$V" | grep -E "^(device|run)-a64-" | tr "\n" ",")
    n=$((n + 1))
    if [ "$dirs" != "$prev" ] || [ $((n % 15)) = 0 ]; then echo "$(date +%T) load=$(cut -d" " -f1 /proc/loadavg) xfs=$(used "$V") $dirs"; prev=$dirs; fi
    sleep 2
  done ) > ~/logs/c/bench2-trace.log 2>&1 &
trap "touch ~/logs/c/bench2.stop" EXIT
rm -f ~/logs/c/bench2.stop

~/wt/x.sh x86sim pool down --force --pool $P 2>&1 | tail -2
sleep 20
st "pool stopped"; sizes
# fresh clones: the members of the earlier runs go (the template stays)
jq "del(.members[])" "$V/pool/$P.json" > "$V/pool/$P.json.new" && mv "$V/pool/$P.json.new" "$V/pool/$P.json"
rm -rf "$V"/device-a64-$P-[0-9]* "$V"/run-a64-$P-[0-9]*
sync; sleep 5
st "template only"; sizes

st "before runtime install 24B8117"
( time $SY runtime install 24B8117 ) 2>&1 | grep -v "^$" | tail -12
st "after runtime install"
$SY ls | head -12

# holders made from now on carry the mounts of both runtimes
for f in "$C"/userns-*.pid "$C"/simyard-userns/*/userns-*.pid; do
  pid=$(cat "$f" 2>/dev/null) || continue
  [ "$(tr "\0" " " < /proc/$pid/cmdline 2>/dev/null)" = "sleep 2147483647 " ] && kill "$pid" && echo "stopped holder $pid ($f)"
done

for p in p1; do
  t0=$(date +%s)
  out=$($SY take --phone $p 2>&1); rc=$?
  st "take $p rc=$rc elapsed=$(( $(date +%s) - t0 ))s"
  echo "$out" | cut -c1-600
  sizes
  [ $rc = 0 ] || break
done

st "before runtime rm 24B8117"
holder=""
for f in "$C"/userns-*.pid "$C"/simyard-userns/*/userns-*.pid; do
  pid=$(cat "$f" 2>/dev/null) || continue
  [ -r /proc/$pid/mountinfo ] || continue
  echo "   holder $pid ($f): $(grep -c 24B8117 /proc/$pid/mountinfo) mounts of 24B8117, $(grep -c 24C5049d /proc/$pid/mountinfo) of 24C5049d"
  holder=$pid
done
launchd=$(pgrep -f "launchd_sim.*sy/c/" | head -1)
echo "   phone launchd_sim $launchd: $(grep -c 24B8117 /proc/$launchd/mountinfo 2>/dev/null) mounts of 24B8117"
daemons() { echo "   daemons $1: $(pgrep -af "apfs-fuse|fuse-overlayfs" | grep -c "sy/c/.*24B8117") of 24B8117, $(pgrep -af "apfs-fuse|fuse-overlayfs" | grep -c "sy/c/.*24C5049d") of 24C5049d, $(pgrep -af "apfs-fuse|fuse-overlayfs" | grep -vc "sy/c/") of other homes"; }
daemons before
( time $SY runtime rm 24B8117 ) 2>&1 | grep -v "^$" | tail -8
st "after runtime rm"
daemons after
echo "   holder $holder alive: $(kill -0 "$holder" 2>/dev/null && echo yes || echo no); runtimes: $(ls $SIMYARD_HOME/x86sim/data/runtimes | tr "\n" " "); mounts of 24B8117 in the host: $(grep -c "24B8117" /proc/self/mountinfo); cache: $(ls $C | grep -c 24B8117) entries of 24B8117"
$SY ls | head -12
$SY screenshot --phone p1 --path ~/logs/c/bench2-p1-after-rm.png 2>&1 | cut -c1-200

for p in p2 p3; do
  t0=$(date +%s)
  out=$($SY take --phone $p 2>&1); rc=$?
  st "take $p rc=$rc elapsed=$(( $(date +%s) - t0 ))s"
  echo "$out" | cut -c1-600
  sizes
  [ $rc = 0 ] || break
done

for m in 0 10 20 30 40 50 60; do
  [ $m = 0 ] || sleep 600
  st "soak +${m}m"; sizes
done

st "log store: p1 before release"
D=$V/device-a64-$P-1/data/var/db/diagnostics
for b in Persist Special Signpost HighVolume; do echo "   $b: $(ls $D/$b | wc -l) files $(du -sB1 $D/$b | cut -f1) bytes, newest $(ls $D/$b | tail -1)"; done
$SY install --phone p1 --path ~/apps/Counter.app 2>&1 | tail -2 | cut -c1-200
$SY launch --phone p1 --bundle dev.simyard.Counter 2>&1 | head -5 | cut -c1-200
$SY screenshot --phone p1 --path ~/logs/c/bench2-p1-before-release.png 2>&1 | cut -c1-200
$SY logs --phone p1 2>&1 | head -5
$SY logs --phone p1 --bundle dev.simyard.Counter --lines 5 2>&1 | head -12 | cut -c1-200
( time $SYE release --phone p1 ) 2>&1 | grep -v "^$" | tail -4
st "log store: p1 after release"
for b in Persist Special Signpost HighVolume; do echo "   $b: $(ls $D/$b | wc -l) files $(du -sB1 $D/$b | cut -f1) bytes, newest $(ls $D/$b | tail -1)"; done
sleep 600
st "log store: p1 10 min after release"
for b in Persist Special Signpost HighVolume; do echo "   $b: $(ls $D/$b | wc -l) files $(du -sB1 $D/$b | cut -f1) bytes, newest $(ls $D/$b | tail -1)"; done
tail -5 $D/logd.0.log
tail -12 $D/logdata.statistics.0.txt
$SYE take --phone p1 2>&1 | head -3
$SYE install --phone p1 --path ~/apps/Counter.app 2>&1 | tail -2 | cut -c1-200
$SYE launch --phone p1 --bundle dev.simyard.Counter 2>&1 | head -5 | cut -c1-200
$SYE logs --phone p1 2>&1 | head -5
$SYE logs --phone p1 --bundle dev.simyard.Counter --lines 5 2>&1 | head -12 | cut -c1-200
$SYE screenshot --phone p1 --path ~/logs/c/bench2-p1-after-release.png 2>&1 | cut -c1-200
~/wt/x.sh x86sim --phone $P-1 log show --last 2m 2>&1 | tail -3 | cut -c1-200
st done

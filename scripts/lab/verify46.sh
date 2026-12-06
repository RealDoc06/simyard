#!/usr/bin/env bash
# verify46.sh: live checks of patch 0046 on sy/base (pool stopped before): a clone marked under another host boot is
# cloned again; an elided and a real-sync phone show the same app screen; what the guests sync calls are on the
# host (strace); the template boots with real syncs. Results in ~/logs/base/v46.
cd ~/wt/base; export SIMYARD_HOME=~/sy/base
X="node $HOME/wt/xb.mjs x86sim"; V=~/sy/base/x86sim/data/var; D=$V/device-a64-s32191e9-1; O=~/logs/base/v46; mkdir -p $O
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
mine() { for p in $(pgrep -x "$1"); do grep -qs "$2" /proc/$p/environ && echo $p; done; }
down() { bin/simyard release > /dev/null 2>&1; sleep 5; $X pool down --pool s32191e9 --force > /dev/null 2>&1; sleep 8; }
take() { a="$(st)"; s=$(date +%s); bin/simyard take > $O/$1.take.txt 2>&1; echo "$1 take rc=$? $(( $(date +%s) - s )) s, start $a, end $(st); SpringBoard $(grep ^Seccomp: /proc/$(mine SpringBoard /sy/base/ | head -1)/status | tr "\t" " "); marker $(cat $D/.unsynced 2>/dev/null || echo none)"; }
shot() {
  bin/simyard install --path ~/apps/Counter.app > $O/$1.inst.txt 2>&1; echo "$1 install rc=$?"
  bin/simyard launch --bundle dev.simyard.Counter > $O/$1.launch.txt 2>&1; echo "$1 launch rc=$? count0=$(grep -c "Count: 0" $O/$1.launch.txt)"
  $X --phone s32191e9-1 status_bar override --time 9:41 --batteryLevel 100 --batteryState charged > /dev/null 2>&1; sleep 5
  bin/simyard screenshot --path $O/$1.png > /dev/null 2>&1; echo "$1 screenshot rc=$? $(stat -c %s $O/$1.png 2>/dev/null) bytes"
}
trace() {
  pids=""; for n in cfprefsd installd; do for p in $(mine $n /sy/base/); do pids="$pids -p $p"; done; done
  timeout 90 strace -f -T -e trace=fsync,fdatasync,fcntl,sync,syncfs,sync_file_range,msync $pids -o $O/$1.strace 2> /dev/null &
  sleep 3
  $X --phone s32191e9-1 spawn defaults write dev.simyard.synctest k -int $RANDOM > /dev/null 2>&1
  bin/simyard install --path ~/apps/Counter.app > /dev/null 2>&1; sleep 5; pkill -INT -x strace; wait
  echo "$1 strace of$pids: fsync $(grep -c " fsync(" $O/$1.strace), fdatasync $(grep -c " fdatasync(" $O/$1.strace), other fcntl $(grep " fcntl(" $O/$1.strace | grep -v -c "F_GETFD\|F_SETFD\|F_GETFL\|F_SETFL\|F_DUPFD\|F_SETLK\|F_GETLK\|F_OFD_\|F_ADD_SEALS\|F_GET_SEALS")"
}
echo "host boot $(cat /proc/sys/kernel/random/boot_id)"
echo "== 1. a clone marked under another host boot"
echo an-earlier-host-boot > $D/.unsynced; i0=$(stat -c %i $D); n0=$(ls $D/data/Library/Logs/MobileInstallation 2>/dev/null | wc -l)
take reclone; echo "reclone: folder inode $i0 -> $(stat -c %i $D), installd logs $n0 -> $(ls $D/data/Library/Logs/MobileInstallation 2>/dev/null | wc -l)"
shot elide; trace elide
echo "== 2. the same with real syncs"
down; export X86SIM_FSYNC=1; take stock; shot stock; trace stock; unset X86SIM_FSYNC
ffmpeg -v error -i $O/elide.png -i $O/stock.png -lavfi psnr=stats_file=- -f null - 2>&1 | tail -1 | cut -c1-120
echo "== 3. the template"
down; $X start s32191e9-template > $O/tpl.start.txt 2>&1 &
for i in $(seq 1 90); do p=$(mine SpringBoard s32191e9-template | head -1); [ -n "$p" ] && break; sleep 5; done
echo "template SpringBoard pid ${p:-none}: $(grep ^Seccomp: /proc/$p/status 2>/dev/null | tr "\t" " "); marker $(cat $V/device-a64-s32191e9-template/.unsynced 2>/dev/null || echo none)"
$X stop s32191e9-template > /dev/null 2>&1; wait; sleep 10
echo VERIFYDONE

#!/usr/bin/env bash
# m20.sh: home b's runtime overlay daemon (fuse-overlayfs) resident size, open files and node-related counters
# before and after each of two boots (take, then pool down), then after one full walk of the mount (find), for
# issue #55. In one window of its own; never inside another agent's window.
. ~/wt/q.sh; cd ~/wt/pm; export SIMYARD_HOME=$HOME/sy/b X86SIM_AOT_AUTOUPDATE=0
L=$HOME/logs/b/l20; Q=$HOME/quiet-window; mkdir -p $L
R=$HOME/sy/b/x86sim/data/runtimes/ios-27.3-24C5049d-arm64
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
d() { for p in $(pgrep -x fuse-overlayfs); do tr '\0' ' ' < /proc/$p/cmdline | grep -q "$R/extracted" && echo $p; done; }
rd() { p=$(d); echo "$1 $(date +%T) pid $p rss_kb $(awk '/VmRSS/{print $2}' /proc/$p/status) fds $(ls /proc/$p/fd | wc -l) cpu_ticks $(awk '{print $14+$15}' /proc/$p/stat) upper_entries $(find $R/upper | wc -l)" | tee -a $L/daemon.txt; }
down() { timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force 2>&1 | tail -1; }
q; until ! other; do sleep 30; q; done
echo "speed agent, runtime overlay growth (#55), until $(date -d "+40 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT
rd start
for b in 1 2; do
  other && { echo "window opened"; down; exit 1; }
  s=$(date +%s); X86SIM_LIMITS_WAIT=1800 timeout 1500 bin/simyard take > $L/take$b.txt 2>&1; echo "take $b rc=$? $(( $(date +%s) - s )) s"
  rd "booted$b"; bin/simyard release --phone se841c81-1 > /dev/null 2>&1; down; sleep 5; rd "down$b"
done
s=$(date +%s); find "$R/extracted" -xdev > /dev/null 2> $L/find.err; echo "find rc=$? $(( $(date +%s) - s )) s, errors $(wc -l < $L/find.err)"
rd walked
s=$(date +%s); find "$R/extracted" -xdev > /dev/null 2>> $L/find.err; echo "find2 $(( $(date +%s) - s )) s"
rd walked2
rm -f $Q; trap - EXIT; echo M20DONE

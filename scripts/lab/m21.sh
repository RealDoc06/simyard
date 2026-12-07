#!/usr/bin/env bash
# m21.sh: does a walk of a runtime's mounts break the overlay (issue #55)? Home b's fresh mount, no phone running:
# the overlay daemon's lower-layer fd (fd 3: apfs/root) is checked, its resident size and open files read, before
# and after: 1. a find over the raw apfs mount; 2. a find over the overlay (extracted); 3. a second find over each.
# A step that leaves fd 3 unreadable stops the script (the mount then needs runtime.sh unmount/mount).
# In one window of its own; never inside another agent's window.
. ~/wt/q.sh
L=$HOME/logs/b/l21; Q=$HOME/quiet-window; mkdir -p $L
R=$HOME/sy/b/x86sim/data/runtimes/ios-27.3-24C5049d-arm64
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
d() { for p in $(pgrep -x fuse-overlayfs); do tr '\0' ' ' < /proc/$p/cmdline | grep -q "$R/extracted" && echo $p; done; }
rd() { p=$(d); ok=ok; ls /proc/$p/fd/3/ > /dev/null 2>&1 || ok=BROKEN
  echo "$1 $(date +%T) pid $p fd3 $ok ($(readlink /proc/$p/fd/3)) rss_kb $(awk '/VmRSS/{print $2}' /proc/$p/status) fds $(ls /proc/$p/fd | wc -l)" | tee -a $L/daemon.txt
  [ $ok = ok ] || { echo STOP; rm -f $Q; exit 2; }; }
walk() { s=$(date +%s); find "$1" -xdev > $L/$2.list 2> $L/$2.err; echo "$2: rc=$? $(( $(date +%s) - s )) s, $(wc -l < $L/$2.list) entries, $(wc -l < $L/$2.err) errors"; }
q; while other; do sleep 30; q; done
echo "speed agent, runtime mount walk test (#55), until $(date -d "+30 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT
rd start
walk $R/apfs apfs1; rd after-apfs1
walk $R/extracted ovl1; rd after-ovl1
walk $R/apfs apfs2; rd after-apfs2
walk $R/extracted ovl2; rd after-ovl2
echo M21DONE

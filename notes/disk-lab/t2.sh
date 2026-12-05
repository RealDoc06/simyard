#!/bin/bash
# t2.sh: home t, phones on XFS: keep trying the first take until it works (the lab disk is shared), then a second
# phone, with used bytes after each step and for half an hour after
export SIMYARD_HOME=~/sy/t
V=$SIMYARD_HOME/x86sim/data/var
used() { echo "home=$(df -B1 --output=used ~/sy/t | tail -1 | tr -d " ") phones=$(df -B1 --output=used $V | tail -1 | tr -d " ") img=$(du -B1 ~/sy/t/phones.img | cut -f1)"; }
log() { echo "== $(date +%T) load=$(cut -d" " -f1 /proc/loadavg) $(used) $*"; }
for try in 1 2 3 4; do log "take a, try $try"; if ( time ~/wt/sy.sh take --phone a ); then log "a taken"; break; fi; done
du -sxB1 $V/device-a64-* $V/pool ~/sy/t/x86sim/cache
for try in 1 2; do log "take b, try $try"; if ( time ~/wt/sy.sh take --phone b ); then log "b taken"; break; fi; done
du -sxB1 $V/device-a64-* ~/sy/t/x86sim/cache
~/wt/x.sh x86sim pool status 2>&1 | tail -5
for i in 1 2 3 4 5 6; do sleep 300; log "after $((i*5)) more minutes"; done
du -sxB1 $V/device-a64-* ~/sy/t/x86sim/cache; ~/wt/sy.sh ls
log end

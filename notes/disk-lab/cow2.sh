#!/bin/bash
# cow2.sh: in home c, a fresh pool with copy-on-write members: take times and bytes on disk over half an hour
P=s80d8f76; V=~/sy/c/x86sim/data/var
log() { echo "== $(date +%T) load=$(cut -d" " -f1 /proc/loadavg) $*"; }
sy() { ~/wt/sy.sh "$@"; }
xs() { ~/wt/x.sh x86sim "$@"; }
log "1 take a: new template (first boot), then the first copy-on-write member"
time sy take --phone a
~/wt/sizes.sh
ls -la $V/device-a64-$P-template $V/pool
log "2 take b: second copy-on-write member"
time sy take --phone b
~/wt/sizes.sh
log "3 what a full clone copies: cp -a of the shared snapshot"
time cp -a $V/pool/device-a64-$P-template.lower ~/sy/x/copy-probe
rm -rf ~/sy/x/copy-probe
for i in 1 2 3 4 5 6; do sleep 300; log "4 sizes after $((i*5)) more minutes"; ~/wt/sizes.sh; du -sxB1 $V/device-a64-$P-*/data.upper/private/var/MobileAsset 2>/dev/null; done
xs pool status --pool $P | head -12
log end

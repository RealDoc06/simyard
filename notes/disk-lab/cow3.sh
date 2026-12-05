#!/bin/bash
# cow3.sh: behaviour of a copy-on-write phone (b = member 2) in home c: app install, a changed setting,
# restart with its FUSE daemon killed, reset on release, erase
P=s80d8f76; V=~/sy/c/x86sim/data/var; D=$V/device-a64-$P-2
log() { echo "== $(date +%T) load=$(cut -d" " -f1 /proc/loadavg) $*"; }
sy() { ~/wt/sy.sh "$@"; }
xs() { ~/wt/x.sh x86sim "$@"; }
up() { du -sxB1 $D/data.upper | cut -f1; }
ref() { grep -m1 "$1" | grep -o "^@e[0-9]*"; }
log "1 install and drive the Counter app; upper before: $(up)"
sy install --phone b --path ~/apps/Counter.app
s=$(sy launch --phone b --bundle dev.simyard.Counter); echo "$s" | head -4
sy tap --phone b --ref $(echo "$s" | ref id=counter) | grep id=counter
log "2 change a setting: Dark appearance; upper: $(up)"
s=$(sy open_url --phone b --url "App-prefs:root=DISPLAY"); echo "$s" | head -30
r=$(echo "$s" | ref "\"Dark\""); echo "dark ref: $r"
[ -n "$r" ] && sy tap --phone b --ref $r | head -30
sleep 5
find $D/data.upper -newer $D/data.lower -name "*.plist" -path "*Preferences*" -mmin -2 2>/dev/null | head -10
log "3 stop, kill the phone data daemon, start again; upper: $(up)"
xs stop $P-2
pid=$(pgrep -f "fuse-overlayfs.*$D/data\$" | head -1); echo "daemon pid $pid"; kill -9 $pid; sleep 1
ls $D/data 2>&1 | head -2; grep -c "$D/data " /proc/mounts
time xs start $P-2 --wait 900
grep "$D/data " /proc/mounts | cut -c1-80
s=$(sy launch --phone b --bundle dev.simyard.Counter); echo "$s" | head -4
s=$(sy open_url --phone b --url "App-prefs:root=DISPLAY"); echo "$s" | head -30
log "end; upper: $(up)"

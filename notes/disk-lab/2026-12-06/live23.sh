#!/bin/bash
# live23.sh: #23 interrupted installs in a disposable home ~/sy/c/tmp/h1 (sharing home c tools and x86Sim):
# one stopped with TERM, one killed with KILL, then an immediate retry to the end; the image is compared with
# home c image of the same build.
set -u
H=~/sy/c/tmp/h1
B=24C5049d
R=~/wt/f/scripts/runtime.sh
~/wt/quiet.sh
rm -rf $H; mkdir -p $H/x86sim/data
ln -s ~/sy/c/tools $H/tools
ln -s ~/sy/c/x86sim/x86sim-0.10.2-x86_64.AppImage $H/x86sim/
ln -s ~/sy/c/x86sim/data/app $H/x86sim/data/app
export SIMYARD_HOME=$H
S=$H/x86sim/data/runtimes/.install-$B
st() { echo "== $(date +%T) load=$(cut -d" " -f1 /proc/loadavg) $*"; }
writers() { pgrep -af "aea[.]ts|runtime aa|disk-guard" | grep -c "$H" ; }
for sig in TERM KILL; do
  st "install, to be stopped with $sig once 2 GB are unpacked"
  $R install $B > ~/logs/c/live23-$sig.out 2>&1 &
  pid=$!
  until [ "$(du -sB1 $S 2>/dev/null | cut -f1)" -gt 2000000000 ] 2>/dev/null; do sleep 2; kill -0 $pid 2>/dev/null || break; done
  st "staging $(du -sB1 $S | cut -f1) bytes, writers $(writers); kill -$sig $pid"
  kill -$sig $pid
  sleep 3
  st "3 s later: script alive $(kill -0 $pid 2>/dev/null && echo yes || echo no), writers $(writers), staging $( [ -e $S ] && du -sB1 $S | cut -f1 || echo gone)"
  sleep 10
  st "13 s later: writers $(writers), staging $( [ -e $S ] && du -sB1 $S | cut -f1 || echo gone)"
  pgrep -af "aea[.]ts|runtime aa|disk-guard" | grep "$H" | cut -c1-150
done
st "retry at once"
( time $R install $B ) 2>&1 | tail -8
st "retry done: staging $( [ -e $S ] && echo left || echo gone)"
new=$(ls -d $H/x86sim/data/runtimes/ios-*-$B-arm64)/runtime.dmg
old=$(ls -d ~/sy/c/x86sim/data/runtimes/ios-*-$B-arm64)/runtime.dmg
stat -c "%s %n" $new $old
if cmp $new $old; then st "images identical"; else st "images DIFFER"; fi
$R rm $B
st "removed: $(ls $H/x86sim/data/runtimes)"
rm -rf $H
st done

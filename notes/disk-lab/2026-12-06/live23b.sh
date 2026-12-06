#!/bin/bash
# live23b.sh: #23 TERM case again with the exit of the script timed: staging must be gone once it has exited.
set -u
~/wt/quiet.sh
H=~/sy/c/tmp/h1
B=24C5049d
R=~/wt/f/scripts/runtime.sh
rm -rf $H; mkdir -p $H/x86sim/data
ln -s ~/sy/c/tools $H/tools
ln -s ~/sy/c/x86sim/x86sim-0.10.2-x86_64.AppImage $H/x86sim/
ln -s ~/sy/c/x86sim/data/app $H/x86sim/data/app
export SIMYARD_HOME=$H
S=$H/x86sim/data/runtimes/.install-$B
st() { echo "== $(date +%T.%N | cut -c1-12) $*"; }
writers() { pgrep -af "aea[.]ts|runtime aa|disk-guard" | grep -c "$H" ; }
$R install $B > ~/logs/c/live23b-TERM.out 2>&1 &
pid=$!
until [ "$(du -sB1 $S 2>/dev/null | cut -f1)" -gt 2000000000 ] 2>/dev/null; do sleep 2; done
st "staging $(du -sB1 $S | cut -f1) bytes, writers $(writers); kill -TERM $pid"
kill -TERM $pid
while kill -0 $pid 2>/dev/null; do sleep 0.2; done
st "script exited; writers $(writers); staging $( [ -e $S ] && { ls -A $S | wc -l; du -sB1 $S | cut -f1; } | tr "\n" " " || echo gone)"
[ -e $S ] && find $S | head -20
sleep 5
st "5 s later: writers $(writers); staging $( [ -e $S ] && echo present || echo gone)"
cat ~/logs/c/live23b-TERM.out
rm -rf $H

#!/bin/bash
# live32-0.sh: home c back to 24C5049d with a leased phone p2 (after live32 step a removed it).
set -u
export SIMYARD_HOME=~/sy/c
SY=~/wt/f/bin/simyard
st() { echo "== $(date +%T) load=$(cut -d" " -f1 /proc/loadavg) $*"; }
~/wt/quiet.sh; st "install 24C5049d (skipped when installed)"
$SY runtime install 24C5049d 2>&1 | tail -3
~/wt/quiet.sh; st "take p2"
$SY take --phone p2 2>&1 | tail -3
st "took p2"; ls $SIMYARD_HOME/x86sim/data/var

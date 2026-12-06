#!/bin/bash
# live51.sh: patches 0050 and 0051 on home c (code ~/wt/i). The patched launcher is built (4 jobs) and installed,
# the pool is deleted, and one take makes a new template that waits for Apple's assets, then a clone (needs 0050)
# and its boot. The XFS volume, the template's and the phone's assets and logs are sampled for an hour after.
set -u
export SIMYARD_HOME=/home/doc/sy/c PATH=$HOME/.cargo/bin:$PATH CARGO_BUILD_JOBS=4
SY=~/wt/i/bin/simyard
V=/home/doc/sy/c/x86sim/data/var
st() { echo "== $(date +%T) load=$(cut -d" " -f1 /proc/loadavg) xfs=$(df -B1 --output=used $V | tail -1 | tr -d " ") $*"; }
sizes() { local d; for d in $V/device-a64-*; do echo "   ${d##*/} assets=$(du -sm $d/data/private/var/MobileAsset 2>/dev/null | cut -f1)M logs=$(du -sm $d/data/var/db/diagnostics 2>/dev/null | cut -f1)M"; done; }
~/wt/quiet.sh; st "pool down"
~/wt/x.sh x86sim pool down --pool s80d8f76 2>&1 | tail -1
~/wt/quiet.sh; st "build and install the patched launcher"
~/wt/i/scripts/apply-patches.sh apply > ~/logs/c/live51-build.log 2>&1; st "apply-patches rc=$? ($(tail -1 ~/logs/c/live51-build.log))"
~/wt/i/scripts/apply-patches.sh status
~/wt/x.sh x86sim pool down --delete --pool s80d8f76 2>&1 | tail -1
st "pool deleted"; sizes
~/wt/quiet.sh
( while sleep 60; do st trace; sizes; done ) > ~/logs/c/live51-trace.log 2>&1 &
tracer=$!
st "take a (new template, asset wait, clone, boot)"; t0=$SECONDS
$SY take --phone a > ~/logs/c/live51-take.out 2>&1; st "take rc=$? in $((SECONDS - t0)) s"; tail -4 ~/logs/c/live51-take.out; sizes
for m in 15 30 45 60; do sleep 900; st "phone up +${m}m"; sizes; done
kill $tracer
$SY release --phone a
st done

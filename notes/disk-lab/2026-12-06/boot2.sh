#!/bin/bash
# boot2.sh: does a template download Apple's big assets on its second boot? The pool template (booted once, 45
# minutes at home, 262 MB of assets) is booted again and its asset folder sampled for 30 minutes at home.
set -u
export SIMYARD_HOME=/home/doc/sy/c
T=/home/doc/sy/c/x86sim/data/var/device-a64-s80d8f76-template
st() { echo "== $(date +%T) load=$(cut -d" " -f1 /proc/loadavg) assets=$(du -sm $T/data/private/var/MobileAsset | cut -f1)M siri=$(du -sm $T/data/private/var/MobileAsset/AssetsV2/com_apple_MobileAsset_UAF_Siri_Understanding | cut -f1)M $*"; }
~/wt/quiet.sh; st "second boot"
SIMYARD_HOME=/home/doc/sy/c node ~/wt/ctlboot.ts $T > ~/logs/c/boot2-boot.out 2>&1
sleep 30
~/wt/x.sh x86sim --phone s80d8f76-template wait home 1500 2>&1 | tail -1; st "home"
for i in $(seq 30); do sleep 60; st "+${i}m"; done
~/wt/x.sh x86sim stop s80d8f76-template 2>&1 | tail -1; st stopped

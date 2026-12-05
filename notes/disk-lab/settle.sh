#!/bin/bash
# settle.sh NAME MINUTES: boot device NAME, log data size every 60 s, stop it afterwards
name=$1; mins=$2
dev=~/sy/c/x86sim/data/var/device-a64-$name
log=~/logs/c/settle-$name.log
echo "start $(date +%T)" >> $log
OWN_SCOPE=1 ~/wt/x.sh x86sim start $name --wait 900 >> $log 2>&1
echo "home $(date +%T)" >> $log
for i in $(seq 1 $mins); do
  echo "$(date +%T) data=$(du -sxB1 $dev/data 2>/dev/null | cut -f1) assets=$(du -sxB1 $dev/data/private/var/MobileAsset 2>/dev/null | cut -f1) load=$(cut -d" " -f1 /proc/loadavg)" >> $log
  sleep 60
done
~/wt/x.sh x86sim stop $name >> $log 2>&1
echo "stopped $(date +%T)" >> $log

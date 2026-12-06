#!/usr/bin/env bash
# offsw.sh: sy/b, the fixed #30 translator installed. X86SIM_A64_DYLD_CONTAINS=0 for Counter only (a64-penv), with the
# image that holds the shortcut: 5 cold launches, each followed by a tap on the counter and a screen read.
cd ~/wt/p30f; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0; O=~/logs/b/offsw; mkdir -p $O
s=$(date +%s); bin/simyard take > $O/take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, load $(cut -d" " -f1 /proc/loadavg)"
bin/simyard install --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
P=~/sy/b/x86sim/cache/a64prefix-se841c81-1; P=~/sy/b/x86sim/cache/a64-penv; echo "Counter X86SIM_A64_DYLD_CONTAINS=0" > $P
for i in 1 2 3 4 5; do
  bin/simyard terminate --bundle dev.simyard.Counter > /dev/null 2>&1; sleep 5
  bin/simyard launch --bundle dev.simyard.Counter > $O/launch$i.txt 2>&1; rc=$?
  pid=$(pgrep -nx Counter)
  ref=$(grep "id=counter" $O/launch$i.txt | grep -o "^@e[0-9]*")
  [ -n "$ref" ] && bin/simyard tap --ref $ref > $O/tap$i.txt 2>&1; sleep 2; bin/simyard screen > $O/screen$i.txt 2>&1
  echo "run $i launch rc=$rc $(grep -o "\"Count: [0-9]*\"" $O/launch$i.txt | head -1) ref $ref, after tap $(grep -o "\"Count: [0-9]*\"" $O/screen$i.txt | head -1), pid $pid alive $(kill -0 $pid 2>/dev/null && echo yes || echo no), image $(grep -o "[0-9a-f]\{8\}\.aot" /proc/$pid/maps 2>/dev/null | sort -u | tr "\n" " "), load $(cut -d" " -f1 /proc/loadavg)"
  [ $rc = 0 ] || tail -c 400 $O/launch$i.txt
done
rm -f $P
bin/simyard release > /dev/null 2>&1; sleep 5; node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force > /dev/null 2>&1
echo OFFSWDONE

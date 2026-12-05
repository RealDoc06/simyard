#!/usr/bin/env bash
# prof2.sh OUT [simyard|x86sim]: profile a cold launch of Counter on sy/b from as early as x86Sim can attach.
cd ~/wt/b; export SIMYARD_HOME=~/sy/b; P=se841c81-1; out=$1; how=${2:-x86sim}
bin/simyard terminate --bundle dev.simyard.Counter > /dev/null 2>&1; sleep 6; rm -f "$out"
if [ $how = simyard ]; then (bin/simyard launch --bundle dev.simyard.Counter > /dev/null 2>&1 &)
else (node ~/wt/x.mjs x86sim --phone $P launch dev.simyard.Counter > /dev/null 2>&1 &); fi
n=0; until [ -s "$out" ] || [ $n -ge 40 ]; do node ~/wt/x.mjs x86sim profile $P dev.simyard.Counter --secs 10 --format text --top 90 --out "$out" > /dev/null 2>&1; n=$((n+1)); done
head -4 "$out" | cut -c1-140; echo "tries $n load $(cut -d" " -f1 /proc/loadavg)"

#!/usr/bin/env bash
# up.sh: take a phone in sy/b, install Counter, launch it once. Timings to stdout.
cd ~/wt/b; export SIMYARD_HOME=~/sy/b
t() { local s=$(date +%s); "$@" 2>&1 | tail -2 | cut -c1-200; echo "== $1 $2: $(( $(date +%s) - s )) s, load $(cut -d" " -f1 /proc/loadavg)"; }
t bin/simyard take
t bin/simyard install --path ~/apps/Counter.app
t bin/simyard launch --bundle dev.simyard.Counter
echo UPDONE

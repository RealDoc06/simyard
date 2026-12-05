#!/usr/bin/env bash
# ax2.sh MODE...: like ax.sh but through `simyard launch` (which reads the screen at once): launch wall time,
# app CPU when it returned and 8 s later, recording for the frame count.
cd ~/wt/b; export SIMYARD_HOME=~/sy/b; P=se841c81-1; mkdir -p ~/logs/b/ax2; i=0
x() { node ~/wt/x.mjs x86sim --phone $P "$@"; }
cpu() { for p in $(ps -u doc -o pid=,comm= | awk "\$2==\"Counter\"{print \$1}"); do awk "{print (\$14+\$15)/100}" /proc/$p/stat; done | tail -1; }
for mode in "$@"; do
  i=$((i+1)); v=$([ $mode = on ] && echo true || echo false)
  x terminate dev.simyard.Counter > /dev/null 2>&1; sleep 4
  x spawn defaults write com.apple.Accessibility ApplicationAccessibilityEnabled -bool $v > /dev/null 2>&1
  x spawn defaults write com.apple.Accessibility AutomationEnabled -bool $v > /dev/null 2>&1
  bin/simyard record_start --path ~/logs/b/ax2/$i-$mode.mp4 > /dev/null 2>&1; sleep 1
  s=$(date +%s%N); bin/simyard launch --bundle dev.simyard.Counter > /tmp/b-l.txt 2>&1; d=$(( ($(date +%s%N) - s) / 1000000 ))
  c0=$(cpu); sleep 8; c8=$(cpu)
  bin/simyard record_stop > /dev/null 2>&1
  echo "$i $mode: launch ${d} ms, screen $(grep -c "^@e" /tmp/b-l.txt) elements, app cpu at return $c0, 8 s later $c8, load $(cut -d" " -f1 /proc/loadavg)"
done
node ~/wt/frames.mjs ~/logs/b/ax2/*.mp4

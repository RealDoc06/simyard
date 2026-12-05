#!/usr/bin/env bash
# ax.sh MODE...: for each MODE (on|off) a cold launch of Counter through x86Sim directly (no screen read) with the
# device accessibility settings forced to MODE first, recorded. Prints the app CPU seconds 12 s after the launch.
cd ~/wt/b; export SIMYARD_HOME=~/sy/b; P=se841c81-1; mkdir -p ~/logs/b/ax; i=0
x() { node ~/wt/x.mjs x86sim --phone $P "$@"; }
cpu() { for p in $(ps -u doc -o pid=,comm= | awk "\$2==\"Counter\"{print \$1}"); do awk "{print (\$14+\$15)/100}" /proc/$p/stat; done | tail -1; }
for mode in "$@"; do
  i=$((i+1)); v=$([ $mode = on ] && echo true || echo false)
  x terminate dev.simyard.Counter > /dev/null 2>&1; sleep 4
  s=$(date +%s%N)
  x spawn defaults write com.apple.Accessibility ApplicationAccessibilityEnabled -bool $v > /dev/null 2>&1
  x spawn defaults write com.apple.Accessibility AutomationEnabled -bool $v > /dev/null 2>&1
  d=$(( ($(date +%s%N) - s) / 1000000 ))
  bin/simyard record_start --path ~/logs/b/ax/$i-$mode.mp4 > /dev/null 2>&1; sleep 1
  x launch dev.simyard.Counter > /dev/null 2>&1
  sleep 4; c4=$(cpu); sleep 8; c12=$(cpu)
  bin/simyard record_stop > /dev/null 2>&1
  echo "$i $mode: defaults ${d} ms, app cpu 4 s after launch returned $c4, 12 s after $c12, load $(cut -d" " -f1 /proc/loadavg)"
done
node ~/wt/frames.mjs ~/logs/b/ax/*.mp4

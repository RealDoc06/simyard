#!/usr/bin/env bash
# win35.sh: the #35 pairs in two quiet windows (pairs 1-3, then 4-5), by the lab rule: wait while another agent's
# ~/quiet-window is younger than 60 min, create ours, wait for load under 8 and io avg10 under 15 (or 15 min), measure,
# remove the file. A window ends within 45 min (no pair starts after 28 min), 15 min between windows.
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
win() {
  while [ -e ~/quiet-window ] && [ $(( $(date +%s) - $(stat -c %Y ~/quiet-window) )) -lt 3600 ]; do sleep 30; done
  [ -e ~/quiet-window ] && { echo "another window file older than 60 min: $(cat ~/quiet-window)"; }
  s=$(date +%s); echo "speed agent, #35 pairs $1-$2, until $(date -d @$((s + 2700)) +%H:%M)" > ~/quiet-window
  while ! { awk "{exit !(\$1 < 8)}" /proc/loadavg && awk -F"[ =]" "NR==1{exit !(\$3 < 15)}" /proc/pressure/io; } && [ $(( $(date +%s) - s )) -lt 900 ]; do sleep 10; done
  echo "window $1-$2 open $(date +%T) after $(( $(date +%s) - s )) s, $(st)"
  STOP_AT=$((s + 2700 - 1020)) ~/wt/pair35.sh $1 $2
  rm -f ~/quiet-window; echo "window closed $(date +%T), $(( $(date +%s) - s )) s"
}
win 1 3; sleep 900; win 4 5; echo WIN35DONE

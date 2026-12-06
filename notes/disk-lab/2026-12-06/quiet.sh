#!/bin/bash
# quiet.sh: returns once no fresh quiet window of another agent is open on the lab (~/quiet-window younger than
# 60 minutes, not ours). Call before every heavy step.
while [ -n "$(find ~/quiet-window -mmin -60 2>/dev/null)" ] && ! grep -q "disk agent" ~/quiet-window 2>/dev/null; do
  echo "== $(date +%T) quiet window: $(head -c 200 ~/quiet-window); waiting" >&2
  sleep 60
done

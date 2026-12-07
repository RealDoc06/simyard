#!/usr/bin/env bash
# k6.sh: stops cold6.sh and its launch6.py (the phone stays up).
for p in $(pgrep -f "[c]old6.sh") $(pgrep -f "[l]aunch6.py"); do kill $p; done; sleep 2; pgrep -fa "[l]aunch6|[c]old6" || echo stopped

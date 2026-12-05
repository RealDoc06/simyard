#!/bin/bash
# dfwatch.sh MOUNT LOG: sample used bytes every second until LOG.stop exists
while [ ! -e "$2.stop" ]; do echo "$(date +%s) $(df -B1 --output=used "$1" | tail -1)"; sleep 1; done >> "$2"

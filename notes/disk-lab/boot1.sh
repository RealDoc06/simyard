#!/bin/bash
# boot1.sh: start member 1 of home c and report how long it takes to reach the home screen, then statfs and sizes
V=~/sy/c/x86sim/data/var; D=$V/device-a64-s80d8f76-1
echo "== $(date +%T) start"; time ~/wt/x.sh x86sim start s80d8f76-1 --wait 900
echo "== $(date +%T) started"; ~/wt/x.sh aot sim status | head -3
~/wt/din.sh x "perl /Volumes/SystemRoot/home/doc/sy/x/sfs.pl /Volumes/SystemRoot$D/data/Library" 2>&1 | tail -1
du -sxB1 $D/data.upper; ls $D/data.upper/Library/Finance/ $D/data.upper/tmp 2>&1 | head -20; cat /proc/$(pgrep -f "fuse-overlayfs.*$D/data\$" | head -1)/io | grep -E "^(rchar|wchar|write_bytes)"

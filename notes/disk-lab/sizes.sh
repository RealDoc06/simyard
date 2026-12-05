#!/bin/bash
# sizes.sh [HOME]: bytes on disk of every phone part and pool snapshot in a home
v=${1:-$HOME/sy/c}/x86sim/data/var
for d in $v/device-a64-*; do
  for p in data data.upper data.work; do [ -e $d/$p ] && printf "%14s  %s/%s\n" "$(du -sxB1 $d/$p 2>/dev/null | cut -f1)" "$(basename $d)" $p; done
  printf "%14s  %s (all, one file system)\n" "$(du -sxB1 $d 2>/dev/null | cut -f1)" "$(basename $d)"
done
for d in $v/pool/*.lower; do [ -e $d ] && printf "%14s  pool/%s\n" "$(du -sxB1 $d | cut -f1)" "$(basename $d)"; done
grep -c fuse-overlayfs /proc/mounts

#!/usr/bin/env bash
# m22.sh: issue #55's cause, shown with apfs-fuse at the pinned commit built twice with its 24 h entry timeout cut
# to 5 s: "bug" as pinned, "fixed" with the lookup reply zeroed (fuse_entry_param e = {}: generation 0). Each build
# mounts home b's runtime image on a scratch mount point; a shell holds the volume root open (as fuse-overlayfs holds
# its lower dir), then 8 rounds of: wait 6 s, walk a few levels by path, check the held fd still reads. No phone,
# nothing of the live mounts is touched. One window of its own.
. ~/wt/q.sh
B=$HOME/sy/b; T=$B/scratch/apfs55; L=$HOME/logs/b/l22; Q=$HOME/quiet-window; mkdir -p $T $L
D=$B/x86sim/data/runtimes/ios-27.3-24C5049d-arm64/runtime.dmg
export CPATH=$B/tools/debian/usr/include LIBRARY_PATH=$B/tools/debian/usr/lib/x86_64-linux-gnu
export LD_LIBRARY_PATH=$LIBRARY_PATH PATH=$B/tools/debian/usr/bin:$PATH
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
q; while other; do sleep 30; q; done
echo "speed agent, apfs-fuse test build (#55), until $(date -d "+30 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT
build() {  # NAME SED...: a patched copy of the pinned source, built
  rm -rf $T/src-$1 $T/build-$1; cp -a $B/src/apfs-fuse $T/src-$1
  sed -i 's/constexpr double FUSE_TIMEOUT = 86400.0;/constexpr double FUSE_TIMEOUT = 5.0;/' $T/src-$1/apfsfuse/ApfsFuse.cpp
  [ -n "$2" ] && sed -i "$2" $T/src-$1/apfsfuse/ApfsFuse.cpp
  grep -n "FUSE_TIMEOUT = \|fuse_entry_param e" $T/src-$1/apfsfuse/ApfsFuse.cpp
  { cmake -S $T/src-$1 -B $T/build-$1 -DCMAKE_BUILD_TYPE=Release -DUSE_FUSE3=ON && cmake --build $T/build-$1 --target apfs-fuse -j 4; } > $L/build-$1.log 2>&1 || { tail -20 $L/build-$1.log; exit 1; }
}
run() {  # NAME: mount, hold root open, 8 rounds
  M=$T/mnt-$1; mkdir -p $M; $T/build-$1/apfs-fuse -o ro $D $M || exit 1
  exec 3< $M/root; echo "$1: holding $(readlink /proc/$$/fd/3)"
  for i in 1 2 3 4 5 6 7 8; do
    sleep 6; find $M/root -maxdepth 3 > /dev/null 2>&1; ls $M > /dev/null
    if ls /proc/$$/fd/3/ > /dev/null 2>&1; then r=ok; else r="BROKEN ($(ls /proc/$$/fd/3/ 2>&1 | head -1 | sed 's/.*: //'))"; fi
    echo "$1 round $i: held root $r, $(readlink /proc/$$/fd/3)"
  done
  exec 3<&-; fusermount3 -u $M
}
build bug ""; run bug
build fixed 's/fuse_entry_param e;/fuse_entry_param e = {};/'; run fixed
rm -rf $T/src-* $T/build-*; rm -f $Q; trap - EXIT; echo M22DONE

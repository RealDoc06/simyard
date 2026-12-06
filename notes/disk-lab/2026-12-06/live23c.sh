#!/bin/bash
# live23c.sh CODE: #23 re-check (the reviewer recipe). The download worker is paused just before it makes its
# process group (a stand-in setsid stops itself when it starts the writer); the installer is then stopped with
# TERM or KILL and a retry starts at once; the paused worker is resumed. The old worker must never write, and the
# retry must get the lock only after the old writers are gone. The retry is stopped once it writes.
set -u
code=$1
H=~/sy/c/tmp/h1
B=24C5049d
R=$code/scripts/runtime.sh
~/wt/quiet.sh
rm -rf $H; mkdir -p $H/x86sim/data $H/fake
ln -s ~/sy/c/tools $H/tools
ln -s ~/sy/c/x86sim/x86sim-0.10.2-x86_64.AppImage $H/x86sim/
ln -s ~/sy/c/x86sim/data/app $H/x86sim/data/app
cat > $H/fake/setsid <<"S"
#!/bin/sh
case "$*" in *aea.ts*) kill -STOP $$ ;; esac
exec /usr/bin/setsid "$@"
S
chmod +x $H/fake/setsid
export SIMYARD_HOME=$H
S=$H/x86sim/data/runtimes/.install-$B
st() { echo "== $(date +%T.%N | cut -c1-12) load=$(cut -d" " -f1 /proc/loadavg) $*"; }
staging() { [ -e $S ] && du -sB1 $S | cut -f1 || echo gone; }
for sig in TERM KILL; do
  PATH=$H/fake:$PATH $R install $B > ~/logs/c/live23c-$sig.out 2>&1 &
  inst=$!
  until w=$(pgrep -f "^/bin/sh $H/fake/setsid") && [ "$(ps -o stat= -p $w | tr -d " ")" = T ]; do sleep 0.5; done
  st "$sig: worker $w paused before setsid; staging $(staging); kill -$sig installer $inst"
  kill -$sig $inst
  $R install $B > ~/logs/c/live23c-$sig-retry.out 2>&1 &
  retry=$!
  st "$sig: retry $retry started"
  sleep 1; kill -CONT $w 2>/dev/null && st "$sig: old worker resumed" || st "$sig: old worker already gone before resume"
  sleep 2
  st "$sig: old worker $(kill -0 $w 2>/dev/null && echo ALIVE || echo gone); old worker group $(pgrep -g $w 2>/dev/null | wc -l) processes"
  until grep -q Downloading ~/logs/c/live23c-$sig-retry.out; do sleep 0.5; done
  st "$sig: retry has the lock (Downloading), installer $(kill -0 $inst 2>/dev/null && echo ALIVE || echo gone), old worker $(kill -0 $w 2>/dev/null && echo ALIVE || echo gone)"
  until [ "$(staging)" != gone ] && [ "$(staging)" -gt 100000000 ]; do sleep 1; done
  st "$sig: retry writes ($(staging) bytes); stopping it"
  kill -TERM $retry; wait $retry
  st "$sig: retry stopped; staging $(staging); writers $(pgrep -af "aea[.]ts|runtime aa" | grep -c "$H")"
  echo "   installer: $(tr "\n" " " < ~/logs/c/live23c-$sig.out)"
done
rm -rf $H
st done

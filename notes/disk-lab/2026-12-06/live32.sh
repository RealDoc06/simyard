#!/bin/bash
# live32.sh: #32 removal checks in home c (code ~/wt/f).
# a) rm of 24C5049d with stopped leased phones: refused, nothing gone.
# b) rm while a take is in flight: waits for the take, then refuses; the phone stays.
# c) 24B8117 installed with a pool (a reflink copy of the 27.3 template, marked 24B8117) and a cache folder, its
#    mounts pinned by another mount namespace; rm interrupted right after its lazy detach, then retried: only
#    24B8117 processes, mounts, pool and cache go.
set -u
export SIMYARD_HOME=~/sy/c
SY=~/wt/f/bin/simyard
V=$SIMYARD_HOME/x86sim/data/var
C=$SIMYARD_HOME/x86sim/cache
st() { echo "== $(date +%T) load=$(cut -d" " -f1 /proc/loadavg) $*"; }
state() {
  echo "   runtimes: $(ls $SIMYARD_HOME/x86sim/data/runtimes | tr "\n" " ")"
  echo "   pools: $(ls $V/pool | tr "\n" " ")"
  echo "   phones: $(ls $V | grep ^device | tr "\n" " ")"
  echo "   cache jc: $(ls -d $C/jc-* | xargs -n1 basename | tr "\n" " ")"
  echo "   daemons: 24B8117 $(pgrep -af "apfs-fuse|fuse-overlayfs" | grep -c "sy/c/.*24B8117"), 24C5049d $(pgrep -af "apfs-fuse|fuse-overlayfs" | grep -c "sy/c/.*24C5049d"), other homes $(pgrep -af "apfs-fuse|fuse-overlayfs" | grep -vc "sy/c/")"
  echo "   host mounts: 24B8117 $(grep -c "sy/c/.*24B8117" /proc/self/mountinfo), 24C5049d $(grep -c "sy/c/.*24C5049d" /proc/self/mountinfo)"
}

~/wt/quiet.sh
$SY take --phone p2 2>&1 | tail -2; st "a) took p2"
st "a) leases"; grep -E "\"id\"|\"state\"|holder\"" $V/pool/s80d8f76.json
~/wt/x.sh x86sim pool down --force --pool s80d8f76 2>&1 | tail -1
sleep 20
st "phones stopped, leases kept"; grep -E "\"state\"" $V/pool/s80d8f76.json | tr -d " \n"; echo; state
$SY runtime rm 24C5049d; st "a) rm rc=$?"; state

st "b) release p2, take q in the background, rm 5 s later"
$SY release --phone p2; $SY release --phone p3
~/wt/quiet.sh
( $SY take --phone q > ~/logs/c/live32-take.out 2>&1; echo "take rc=$? at $(date +%T)" >> ~/logs/c/live32-take.out ) &
sleep 5
$SY runtime rm 24C5049d; st "b) rm rc=$?"; cat ~/logs/c/live32-take.out; wait; cat ~/logs/c/live32-take.out; state

st "c) install 24B8117"
$SY release --phone q
~/wt/quiet.sh
$SY runtime install 24B8117 2>&1 | tail -3
T=$V/device-a64-sdead001-template
cp -a --reflink=always $V/device-a64-s80d8f76-template $T
echo "ios-27.2-24B8117-arm64" > $T/runtime
jq ".pool=\"sdead001\" | .members={}" $V/pool/s80d8f76.json > $V/pool/sdead001.json
mkdir -p $C/jc-24B8117 && echo x > $C/jc-24B8117/marker
unshare -Urm sleep 3600 &
pin=$!
sleep 2
echo "   pin $pin holds $(grep -c 24B8117 /proc/$pin/mountinfo) mounts of 24B8117"
st "c) before"; state
mkdir -p ~/sy/c/tmp/fakepgrep
cat > ~/sy/c/tmp/fakepgrep/pgrep <<"PG"
#!/bin/sh
# stands in for pgrep during the first rm: when runtime.sh rm asks (right after its lazy detach), it is killed
if /usr/bin/pgrep -f "runtime[.]sh rm" > /dev/null; then /usr/bin/pkill -KILL -f "runtime[.]sh rm"; exit 1; fi
exec /usr/bin/pgrep "$@"
PG
chmod +x ~/sy/c/tmp/fakepgrep/pgrep
PATH=~/sy/c/tmp/fakepgrep:$PATH $SY runtime rm 24B8117; st "c) interrupted rm rc=$?"; state
$SY runtime rm 24B8117; st "c) retry rc=$?"; state
kill $pin; rm -rf ~/sy/c/tmp/fakepgrep
$SY ls | head -4
st done

#!/bin/bash
# live32b.sh: #32 removal checks in home c (code ~/wt/f), after live32-0.sh left 24C5049d with p2 leased.
# a) p2 stopped with `x86sim stop` (its lease stays): rm 24C5049d refuses, nothing gone.
# b) p2 released, take q in the background, rm 5 s later: rm waits for the take lock, then refuses; q stays.
# c) 24B8117 (installed) with a pool (a reflink copy of the 27.3 template, marked 24B8117) and a cache folder,
#    its mounts pinned by another mount namespace; rm interrupted right after its lazy detach, then retried:
#    only 24B8117 processes, mounts, pool and cache go.
set -u
export SIMYARD_HOME=~/sy/c
SY=~/wt/f/bin/simyard
V=$SIMYARD_HOME/x86sim/data/var
C=$SIMYARD_HOME/x86sim/cache
st() { echo "== $(date +%T) load=$(cut -d" " -f1 /proc/loadavg) $*"; }
state() {
  echo "   runtimes: $(ls $SIMYARD_HOME/x86sim/data/runtimes | tr "\n" " ")"
  echo "   pools: $(ls $V/pool | grep json | tr "\n" " ")"
  echo "   phones: $(ls $V | grep ^device | tr "\n" " ")"
  echo "   cache jc: $(ls $C | grep ^jc- | tr "\n" " ")"
  echo "   daemons: 24B8117 $(pgrep -af "apfs-fuse|fuse-overlayfs" | grep -c "sy/c/.*24B8117"), 24C5049d $(pgrep -af "apfs-fuse|fuse-overlayfs" | grep -c "sy/c/.*24C5049d"), other homes $(pgrep -af "apfs-fuse|fuse-overlayfs" | grep -vc "sy/c/")"
  echo "   host mounts: 24B8117 $(grep -c "sy/c/.*24B8117" /proc/self/mountinfo), 24C5049d $(grep -c "sy/c/.*24C5049d" /proc/self/mountinfo)"
}
leases() { jq -c "[.members|to_entries[]|{phone:.key,state:.value.state,holder:.value.lease.holder}]" $V/pool/*.json; }
x() { ~/wt/x.sh "$@" 2>&1 | tail -2; }
pool=$(ls $V | sed -n "s/^device-a64-\(.*\)-template$/\1/p" | head -1)
p2=$(jq -r ".members|to_entries[]|select(.value.lease.holder==\"simyard:p2\")|.key" $V/pool/$pool.json)
st "a) pool $pool, p2 is $p2"; leases
x x86sim stop $p2
st "a) p2 stopped"; x x86sim pool status --pool $pool; leases; state
$SY runtime rm 24C5049d; st "a) rm rc=$?"; state

st "b) release p2, take q in the background, rm 5 s later"
$SY release --phone p2
until x x86sim pool status --pool $pool | grep -q "2 free"; do sleep 10; done
~/wt/quiet.sh
( $SY take --phone q > ~/logs/c/live32-take.out 2>&1; echo "take rc=$? at $(date +%T)" >> ~/logs/c/live32-take.out ) &
sleep 5
$SY runtime rm 24C5049d; st "b) rm rc=$?"; wait; cat ~/logs/c/live32-take.out; leases; state

st "c) 24B8117 pool, cache and pin"
$SY release --phone q
T=$V/device-a64-sdead001-template
cp -a --reflink=always $V/device-a64-$pool-template $T
echo "ios-27.2-24B8117-arm64" > $T/runtime
jq ".pool=\"sdead001\" | .members={}" $V/pool/$pool.json > $V/pool/sdead001.json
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
echo "   pin alive: $(kill -0 $pin && echo yes)"
$SY runtime rm 24B8117; st "c) retry rc=$?"; state
echo "   pin alive: $(kill -0 $pin && echo yes)"
kill $pin; rm -rf ~/sy/c/tmp/fakepgrep
$SY ls | head -4
st done

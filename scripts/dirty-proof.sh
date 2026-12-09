#!/bin/bash
# dirty-proof.sh down|exit|kill|crash|nowatch|spare OUTPUT_DIR: a release's reset does not finish (patches/0034). The last
# holder installed Counter. The member must end dirty and stopped (or dead) without anyone taking it, and the next
# take must get a phone without Counter: the old one made again (a fresh clone), not handed out.
#   down     `pool down --force` right after the release (down stops and marks it under the pool's lock)
#   exit     the release runs in its own systemd unit that ends right after it (the worker dies with the unit); then
#            no pool command at all until the idle watcher (pool::settle) has stopped the phone
#   kill     the reset worker is killed (SIGKILL) while it uninstalls; again only the watcher until it is stopped
#   crash    the phone dies while the worker is about to uninstall (stopped there by X86SIM_IDLE_TEST_STOP); the
#            worker goes on and must leave it dirty, not call it reset
#   nowatch  as exit, with freezing off (X86SIM_IDLE_FREEZE=0: no watcher, nothing stops the dirty phone) and the
#            pool's other phone held: the next take (x86Sim's own, waiting) must make the dirty one again itself,
#            running as it is, under the pool's lock. Measured meanwhile: how long the lock is held, how long a
#            `pool status` waits, and a renew of the other phone asked before its lease ends and answered after it
#            (it must keep the lease)
#   spare    as exit, with the pool's other phone free and clean: the next take gets that one at once and leaves the
#            dirty one as it is (no clone paid)
# After the next take of the same phone: a new data folder, no Counter, not dirty, and its lease's apps at take are
# the new clone's (Counter is not among them, so a reset would remove it). The phone simyard's take gives
# (SIMYARD_HOME's default model and newest runtime). Run from a simyard checkout.
# Output: OUTPUT_DIR/result.txt; exits 1 on a FAIL.
case=${1:?Usage: dirty-proof.sh down|exit|kill|crash|nowatch|spare OUTPUT_DIR}
O=$(realpath -m "${2:?}"); mkdir -p "$O"; : > "$O/result.txt"
SIMYARD=$(pwd)
APP=$SIMYARD/examples/Counter/xtool/Counter.app
x86() { node --input-type=module -e 'import {run} from "./src/x86sim.ts";process.stdout.write(await run(process.argv[1],process.argv.slice(2)))' -- "$@"; }
failed=0
say() { echo "$(date +%T) $*" | tee -a "$O/result.txt"; }
ok() { say "PASS $*"; }
bad() { say "FAIL $*"; failed=1; }
data=$(node --input-type=module -e 'import {data} from "./src/x86sim.ts"; console.log(data)')
V=$data/var
member() { jq -c --arg i "device-a64-$ph" '.members[$i] | {state, dirty, note}' "$V/pool/$P.json"; }
dirty() { [[ $(jq -r --arg i "device-a64-$ph" '.members[$i].dirty // false' "$V/pool/$P.json") == true ]]; }
procs() { pgrep -fc "device-a64-$ph/data/" || true; }
counter() { ls "$V"/device-a64-$ph/data/Containers/Bundle/Application/*/ 2> /dev/null | grep -c Counter.app; }
# (inode and birth time: a freed inode number is often given to the next folder)
folder() { stat -c "%i %W" "$V/device-a64-$ph/data"; }
worker() { pgrep -f "pool _reset $P device-a64-$ph " | head -n 1; }

if [[ $case == nowatch ]]; then
    export X86SIM_IDLE_FREEZE=0
    for w in $(pgrep -f "$data/app/.*x86sim ctl idle watch"); do kill "$w"; done
    say "freezing off, no idle watcher"
fi
p=$(bin/simyard take --json 2> "$O/take1.err" | jq -r .phone)
[[ -n $p ]] || { say "FAIL no phone: $(tail -n 1 "$O/take1.err")"; exit 1; }
ph=$p; P=${ph%-*}
other=
if [[ $case == nowatch || $case == spare ]]; then
    other=$(bin/simyard take --json 2> "$O/take-other.err" | jq -r .phone)
    [[ -n $other ]] && say "the pool's other phone held: $other" || { bad "the other phone: $(tail -n 1 "$O/take-other.err")"; }
fi
if [[ $case == spare && -n $other ]]; then
    bin/simyard release --phone "$other" > /dev/null 2>&1
    for _ in {1..120}; do [[ $(jq -r --arg i "device-a64-$other" '.members[$i].state' "$V/pool/$P.json") == free ]] && break; sleep 2; done
    say "the other phone given back and reset: $(jq -c --arg i "device-a64-$other" '.members[$i] | {state, dirty}' "$V/pool/$P.json")"
    other=
fi
bin/simyard install --phone "$p" --path "$APP" > /dev/null 2>&1
(( $(counter) == 1 )) && ok "taken $p, Counter installed" || { bad "Counter not installed"; exit 1; }
ino0=$(folder)
case $case in
down)
    bin/simyard release --phone "$p" > /dev/null; sleep 2; say "released: $(member)"
    x86 x86sim pool down --pool $P --force > "$O/down.log" 2>&1; say "pool down --force: $(member)"
    dirty && ok "down cut the reset off and marked it dirty, under its lock" || bad "not dirty after down: $(member)"
    ;;
exit | nowatch | spare)
    systemd-run --user --wait --collect --unit=dirty-proof-release --setenv=PATH="$PATH" --setenv=HOME="$HOME" --setenv=SIMYARD_HOME="${SIMYARD_HOME:-}" \
        --setenv=X86SIM_IDLE_FREEZE="${X86SIM_IDLE_FREEZE:-free}" bash -c "cd $SIMYARD && bin/simyard release --phone $p > /dev/null; sleep 2" > /dev/null 2>&1
    say "the release's unit ended: $(member)"
    ;;
kill)
    bin/simyard release --phone "$p" > /dev/null &
    for _ in {1..100}; do w=$(worker); [[ -n $w ]] && break; sleep 0.2; done
    [[ -n ${w:-} ]] || { bad "no reset worker seen"; exit 1; }
    sleep 3
    kill -KILL "$w"; wait
    say "reset worker $w killed: $(member)"
    ;;
crash)
    X86SIM_IDLE_TEST_STOP=reset-uninstall bin/simyard release --phone "$p" > /dev/null
    for _ in {1..300}; do w=$(worker); [[ -n $w && $(awk '{ print $3 }' "/proc/$w/stat" 2> /dev/null) == T ]] && break; sleep 0.2; done
    [[ -n ${w:-} && $(awk '{ print $3 }' "/proc/$w/stat" 2> /dev/null) == T ]] || { bad "the reset worker did not stop before its uninstall"; exit 1; }
    cg=/sys/fs/cgroup$(cat "$V/run-a64-$ph/scope")
    echo 1 > "$cg/cgroup.kill"
    for _ in {1..60}; do [[ $(procs) == 0 ]] && break; sleep 1; done
    say "the phone died ($(procs) processes left) while the worker stood before its uninstall"
    kill -CONT "$w"
    for _ in {1..120}; do kill -0 "$w" 2> /dev/null || break; sleep 1; done
    sed 's/^/    reset: /' "$V/pool/$P.device-a64-$ph.reset.log" | tail -n 3 | tee -a "$O/result.txt"
    x86 x86sim pool status --pool $P --json > /dev/null 2>&1
    dirty && ok "the worker did not call it reset: $(member)" || bad "a crash at the uninstall cleared it: $(member)"
    ;;
esac
if [[ $case == exit || $case == kill ]]; then
    # no pool command from here on: only the watcher (every 30 s)
    for _ in $(seq 1 36); do [[ $(procs) == 0 ]] && break; sleep 5; done
    grep -E "device-a64-$ph" "$V/idle-watch.log" | tail -n 2 | sed 's/^/    watcher: /' | tee -a "$O/result.txt"
fi
if [[ $case == nowatch ]]; then
    sleep 60
    (( $(procs) > 0 )) && say "no watcher: after 60 s the dirty phone still runs ($(procs) processes)" || say "the dirty phone stopped by itself"
elif [[ $case == spare ]]; then
    :
else
    [[ $(procs) == 0 ]] && ok "the dirty phone is stopped, nobody took it: $(member)" || bad "the dirty phone still runs ($(procs) processes): $(member)"
fi
dirty && ok "it is dirty" || bad "not dirty: $(member)"
say "Counter on the dirty phone: $(counter)"
a=$(date +%s)
busy() { flock -n -E 9 "$V/pool/$P.lock" true; [[ $? == 9 ]]; }
if [[ $case == nowatch || $case == spare ]]; then
    # x86Sim's own take, waiting (simyard's would run `pool up` first, which makes it again too)
    [[ $case == nowatch ]] && x86 x86sim pool renew "$other" --pool $P --ttl 8 > /dev/null 2>&1
    x86 x86sim pool take --pool $P --holder simyard:dirty-proof --wait 600 --json > "$O/take2.out" 2> "$O/take2.err" &
    tk=$!
    if [[ $case == nowatch ]]; then
        for _ in {1..300}; do busy && break; sleep 0.1; done
        l0=$(date +%s.%N)
        (while busy; do sleep 0.1; done; date +%s.%N > "$O/lock-free") &
        (while kill -0 $tk 2> /dev/null; do s0=$(date +%s.%N); x86 x86sim pool status --pool $P --json > /dev/null 2>&1; echo "$s0 $(date +%s.%N)"; sleep 1; done) > "$O/status-waits.txt" &
        sleep 2
        r0=$(date +%s.%N)
        x86 x86sim pool renew "$other" --pool $P --ttl 600 > "$O/renew.log" 2>&1
        rr=$?
        r1=$(date +%s.%N)
        # (told now: the take goes on to boot the clone, minutes on a loaded disk)
        for _ in {1..50}; do [[ -s $O/lock-free ]] && break; sleep 0.1; done
        say "the pool's lock held $(awk -v a="$l0" -v b="$(cat "$O/lock-free")" 'BEGIN { printf "%.1f", b - a }') s by the take that made $ph again (stop and clone)"
        say "pool status meanwhile: longest wait $(awk '{ d = $2 - $1; if (d > m) m = d } END { printf "%.1f", m }' "$O/status-waits.txt") s"
        waited=$(awk -v a="$r0" -v b="$r1" 'BEGIN { printf "%.1f", b - a }')
        state=$(jq -r --arg i "device-a64-$other" '.members[$i].state' "$V/pool/$P.json")
        if [[ $rr == 0 && $state == leased ]]; then
            (( ${waited%.*} >= 6 )) && ok "a renew asked 6 s before the lease's end waited $waited s for the lock, past that end, and kept the lease" ||
                say "the renew waited only $waited s: its lease did not end meanwhile (not shown)"
        else
            bad "the renew of $other: rc $rr, $state after waiting $waited s: $(tail -n 1 "$O/renew.log")"
        fi
    fi
    wait $tk
    q=$(sed -n '/^{/,$p' "$O/take2.out" | jq -r .phone)
    wait
else
    q=$(bin/simyard take --json 2> "$O/take2.err" | jq -r .phone)
fi
[[ -n $q ]] && ok "next take: $q after $(($(date +%s) - a)) s" || bad "the next take failed: $(tail -n 1 "$O/take2.err")"
if [[ $case == spare ]]; then
    [[ -n $q && $q != "$ph" ]] && ok "the take got the free $q" || bad "the take gave ${q:-nothing}, not the free phone"
    [[ $(folder) == "$ino0" ]] && dirty && ok "the dirty $ph is as it was (same data folder, dirty): no clone paid for this take" || bad "the dirty $ph was touched: $(member)"
elif [[ $q == "$ph" ]]; then
    (( $(counter) == 0 )) && ok "no Counter on it" || bad "Counter is still on $ph"
    [[ $(folder) != "$ino0" ]] && ok "it is a fresh clone (its data folder is new)" || bad "the same data folder: not made again"
    ! dirty && ok "no longer dirty: $(member)" || bad "still dirty: $(member)"
    apps=$(jq -c --arg i "device-a64-$ph" '.members[$i].lease.apps_at_take' "$V/pool/$P.json")
    grep -q dev.simyard.Counter <<< "$apps" && bad "its lease's apps at take name Counter (of the old phone): $apps" || ok "its lease's apps at take are the new clone's: $apps"
elif [[ -n $q ]]; then
    [[ $case == nowatch ]] && bad "the next take gave $q, not the dirty phone made again"
    bin/simyard screen --phone "$q" > /dev/null 2>&1
    [[ $(ls "$V"/device-a64-$q/data/Containers/Bundle/Application/*/ 2> /dev/null | grep -c Counter.app) == 0 ]] && ok "no Counter on $q" || bad "Counter on $q"
    say "(the dirty $ph is made again by the next up: $(member))"
fi
[[ -n $q ]] && bin/simyard release --phone "$q" > /dev/null 2>&1
[[ -n $other ]] && bin/simyard release --phone "$other" > /dev/null 2>&1
sleep 30
x86 x86sim pool down --pool $P --force > /dev/null 2>&1
say "done (failed=$failed)"
exit $failed

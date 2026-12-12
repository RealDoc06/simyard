#!/bin/bash
# dirty-proof.sh down|exit|kill|crash|nowatch|spare|erasekill|clonekill|statefail OUTPUT_DIR: a release's reset does not
# finish (patches/0034). The last holder installed Counter. The member must end dirty without anyone taking it, and
# stay dirty until `up` has erased it (its folder, Darling prefix and state dir removed) and cloned it again completely:
# the next take gets a phone without Counter, never the old one.
#   down     `pool down --force` right after the release (down stops and marks it under the pool's lock)
#   exit     the release runs in its own systemd unit that ends right after it (the worker dies with the unit)
#   kill     the reset worker is killed (SIGKILL) while it uninstalls
#   crash    the phone dies while the worker is about to uninstall (stopped there by X86SIM_IDLE_TEST_STOP); the
#            worker goes on and must leave it dirty, not call it reset
#   nowatch  as exit, with freezing off (X86SIM_IDLE_FREEZE=0: no watcher) and the pool's other phone held: x86Sim's
#            own take, though it waits, is refused at once ("needs pool up") and leaves the dirty phone as it is, then
#            simyard's take still gets a phone (its `pool up` erases, clones and boots the dirty one)
#   spare    as exit, with the pool's other phone free and clean: the next take gets that one at once and leaves the
#            dirty one as it is (nothing erased for this take)
#   erasekill  as exit with the other phone held, then a `pool up` killed while it erases, after the phone's folder is
#            gone and before its prefix is (stopped there by X86SIM_IDLE_TEST_STOP): still dirty, then as nowatch
#   clonekill  the same, `up` killed in its clone, right after the copy (the template's paths and identity still)
#   statefail  the same, `up`'s last write of the pool's state (dirty off, once the clone is complete) fails: var/pool
#            is made read-only right before it. Still dirty, and the next `up` erases that clone and clones again
#   helper   two phones, one hosting the GPU helper (mtlvk) the other renders through: the host is made dirty and
#            erased (`up` stopped after its clone, before the boot). The helper lives, its files stay, the rest of the
#            host's state dir is gone; the other phone still gives a screenshot and a new screen read; then the host's
#            new clone boots, draws and renders through that same helper
# After the dirty phone is made again (by the take's `pool up`, or by an `up` run here when the take got another phone):
# a new data folder, Darling prefix and state dir (or, when a live GPU helper is hosted there, the same dir with none of
# its other old entries), no Counter, not dirty, and when the take got it, its lease's apps at take are the new clone's.
# Also told: the longest the pool's lock was held during the take. The phone simyard's take
# gives (SIMYARD_HOME's default model and newest runtime). Run from a simyard checkout.
# Output: OUTPUT_DIR/result.txt, and each Counter install's full output in OUTPUT_DIR/install-host.txt (helper) or
# install-taken.txt; exits 1 on a FAIL, 2 when the Counter build is missing (nothing taken), 3 when the two phones a case
# needs cannot be taken (not run). COUNTER_APP: the Counter.app to install (default examples/Counter/xtool/Counter.app).
case=${1:?Usage: dirty-proof.sh down|exit|kill|crash|nowatch|spare|erasekill|clonekill|statefail|helper OUTPUT_DIR}
O=$(realpath -m "${2:?}"); mkdir -p "$O"; : > "$O/result.txt"
SIMYARD=$(pwd)
# The Counter build every case installs; COUNTER_APP names another. Checked before any phone is taken.
APP=${COUNTER_APP:-$SIMYARD/examples/Counter/xtool/Counter.app}
if [[ ! -f $APP/Info.plist ]]; then
    echo "$(date +%T) NOT RUN: no Counter build at $APP (build examples/Counter with xtool, or set COUNTER_APP)" | tee -a "$O/result.txt" >&2
    exit 2
fi
x86() { node --input-type=module -e 'import {run} from "./src/x86sim.ts";process.stdout.write(await run(process.argv[1],process.argv.slice(2)))' -- "$@"; }
failed=0
say() { echo "$(date +%T) $*" | tee -a "$O/result.txt"; }
ok() { say "PASS $*"; }
bad() { say "FAIL $*"; failed=1; }
read -r data cache < <(node --input-type=module -e 'import {data, cache} from "./src/x86sim.ts"; console.log(data, cache)')
V=$data/var
member() { jq -c --arg i "device-a64-$ph" '.members[$i] | {state, dirty, note}' "$V/pool/$P.json"; }
dirty() { [[ $(jq -r --arg i "device-a64-$ph" '.members[$i].dirty // false' "$V/pool/$P.json") == true ]]; }
procs() { pgrep -fc "device-a64-$ph/data/" || true; }
counter() { ls "$V"/device-a64-$ph/data/Containers/Bundle/Application/*/ 2> /dev/null | grep -c Counter.app; }
# a folder's inode and birth time (a freed inode number is often given to the next folder); "-" when it is gone
ident() { stat -c "%i:%W" "$1" 2> /dev/null || echo -; }
# the phone's data folder, its own Darling prefix and its state dir
dirs() { echo "$(ident "$V/device-a64-$ph/data")|$(ident "$cache/a64prefix-$ph")|$(ident "$V/run-a64-$ph")"; }
# the state dir's entries other than a GPU helper's files, as name:inode:birth (an erase keeps the dir of a live helper)
rest() { local f; for f in "$V/run-a64-$ph"/*; do [[ -e $f && ${f##*/} != mtlvk* ]] && echo "${f##*/}:$(ident "$f")"; done; }
worker() { pgrep -f "pool _reset $P device-a64-$ph " | head -n 1; }
# the longest the pool's lock is held while $1 (a pid) runs, in s, into $2
lockwatch() {
    local m=0 t0= t
    while kill -0 "$1" 2> /dev/null; do
        if ! flock -n "$V/pool/$P.lock" true 2> /dev/null; then
            t=$(date +%s.%N); t0=${t0:-$t}
            m=$(awk -v a="$t0" -v b="$t" -v m="$m" 'BEGIN { d = b - a; print (d > m ? d : m) }')
        else
            t0=
        fi
        sleep 0.1
    done
    printf "%.1f\n" "$m" > "$2"
}

# the x86sim process of a `pool up` stopped at a test step (state T)
stopped_up() { for u in $(pgrep -f "x86sim pool up .*--pool $P"); do [[ $(awk '{ print $3 }' "/proc/$u/stat" 2> /dev/null) == T ]] && echo "$u"; done | head -n 1; }
# `pool up` with X86SIM_IDLE_TEST_STOP=$1, until it stops there (up to $2 s); its pid in $u
up_to() {
    X86SIM_IDLE_TEST_STOP=$1 x86 x86sim pool up "${ph##*-}" --pool $P > "$O/up-$1.log" 2>&1 &
    upjob=$!
    for _ in $(seq "$2"); do u=$(stopped_up); [[ -n $u ]] && break; sleep 1; done
    [[ -n $u ]] || { bad "pool up did not reach $1: $(tail -n 1 "$O/up-$1.log")"; exit 1; }
}
release_in_unit() {
    systemd-run --user --wait --collect --unit=dirty-proof-release --setenv=PATH="$PATH" --setenv=HOME="$HOME" --setenv=SIMYARD_HOME="${SIMYARD_HOME:-}" \
        --setenv=X86SIM_IDLE_FREEZE="${X86SIM_IDLE_FREEZE:-free}" bash -c "cd $SIMYARD && bin/simyard release --phone $1 > /dev/null; sleep 2" > /dev/null 2>&1
}
# the pid of the live GPU helper whose files are in phone $1's state dir, if any
helper_of() { local f; for f in "$V"/run-a64-$1/mtlvk*.pid; do [[ -e $f && $(cat "/proc/$(cat "$f")/comm" 2> /dev/null) == mtlvk ]] && cat "$f"; done; }
shot() { x86 x86sim --phone "$1" screenshot "$O/$1.png" > /dev/null 2>&1 && [[ -s $O/$1.png ]]; }
# phone $1 gives a screenshot within $2 s (frames while it boots count)
draws() { local t; for ((t = 0; t < $2; t += 10)); do shot "$1" && return 0; sleep 10; done; return 1; }
# the GPU helper socket phone $1's boot renders through (A64_MTLVK_SOCKET of its processes)
sock_of() { local q; for q in $(pgrep -f "device-a64-$1( |/|$)"); do tr '\0' '\n' < "/proc/$q/environ" 2> /dev/null | sed -n 's/^A64_MTLVK_SOCKET=//p'; done | sort -u | head -n 1; }
if [[ $case == helper ]]; then
    a=$(bin/simyard take --json 2> "$O/take-a.err" | jq -r .phone); b=$(bin/simyard take --json 2> "$O/take-b.err" | jq -r .phone)
    [[ -n $a && -n $b ]] || { bad "two phones (the case is not run): ${a:-none} ${b:-none}: $(tail -n 1 "$O/take-b.err")"; for x in $a $b; do bin/simyard release --phone "$x" > /dev/null 2>&1; done; exit 3; }
    P=${a%-*}; ha=$(helper_of "$a"); hb=$(helper_of "$b")
    if [[ -n $ha && -z $hb ]]; then ph=$a guest=$b hp=$ha; elif [[ -z $ha && -n $hb ]]; then ph=$b guest=$a hp=$hb; else bad "not one shared helper: $a ${ha:-none}, $b ${hb:-none}"; exit 1; fi
    ok "$ph hosts the GPU helper (pid $hp), $guest renders through it"
    bin/simyard install --phone "$ph" --path "$APP" > "$O/install-host.txt" 2>&1
    (( $(counter) == 1 )) && ok "Counter installed on $ph" || bad "Counter not installed"
    dirs0=$(dirs)
    release_in_unit "$ph"; x86 x86sim pool status --pool $P --json > /dev/null 2>&1
    dirty && ok "$ph dirty: $(member)" || { bad "$ph not dirty: $(member)"; exit 1; }
    up_to made-again 900
    kill -0 "$hp" 2> /dev/null && ok "erased and cloned, before its boot: the helper (pid $hp) lives" || bad "the helper died with the erase"
    left=$(ls -A "$V/run-a64-$ph" 2> /dev/null | tr '\n' ' ')
    [[ -n $left && -z $(ls -A "$V/run-a64-$ph" | grep -v '^mtlvk') ]] && ok "the host's state dir keeps only the helper's files: $left" || bad "the host's state dir: $left"
    shot "$guest" && ok "$guest gives a screenshot" || bad "$guest gives no screenshot"
    screen=$(bin/simyard screen --phone "$guest" 2>&1) && ok "$guest gives a new screen read: $(head -n 1 <<< "$screen")" || bad "$guest screen read: $(head -n 1 <<< "$screen")"
    # (one `up` boots one phone at a time: each phone is passed once it draws, not at its Home screen)
    kill -CONT "$u"
    for _ in {1..120}; do dirty || break; sleep 1; done
    ! dirty && ok "$ph made again: $(member)" || bad "$ph still dirty after its clone: $(member)"
    (( $(counter) == 0 )) && ok "no Counter on $ph" || bad "Counter is still on $ph"
    IFS='|' read -r d0 _ _ <<< "$dirs0"; IFS='|' read -r d1 _ _ <<< "$(dirs)"
    [[ $d1 != "$d0" && $d1 != - ]] && ok "a new data folder" || bad "the same data folder"
    # the new clone is the phone booted after the erase (a third phone does not fit next to two on the lab): it must
    # find the helper that outlived the erase and render through it
    draws "$ph" 900 && ok "$ph (its new clone) boots and draws" || bad "$ph drew nothing in 900 s"
    s1=$(sock_of "$ph")
    [[ $s1 == "$V/run-a64-$ph/"mtlvk* ]] && kill -0 "$hp" 2> /dev/null && ok "it renders through the helper that outlived the erase (pid $hp, $s1)" || bad "its helper socket: ${s1:-none} (helper pid $hp $(kill -0 "$hp" 2> /dev/null && echo alive || echo gone))"
    shot "$guest" && ok "$guest still gives a screenshot" || bad "$guest gives no screenshot after the new clone's boot"
    pkill -f "x86sim pool up .*--pool $P" 2> /dev/null; wait
    bin/simyard release --phone "$guest" > /dev/null 2>&1
    sleep 30
    x86 x86sim pool down --pool $P --force > /dev/null 2>&1
    say "done (failed=$failed)"
    exit $failed
fi
if [[ $case == nowatch ]]; then
    export X86SIM_IDLE_FREEZE=0
    for w in $(pgrep -f "$data/app/.*x86sim ctl idle watch"); do kill "$w"; done
    say "freezing off, no idle watcher"
fi
p=$(bin/simyard take --json 2> "$O/take1.err" | jq -r .phone)
[[ -n $p ]] || { say "FAIL no phone: $(tail -n 1 "$O/take1.err")"; exit 1; }
ph=$p; P=${ph%-*}
other=
held_other() { [[ $case == nowatch || $case == spare || $case == *kill || $case == statefail ]]; }
if held_other; then
    other=$(bin/simyard take --json 2> "$O/take-other.err" | jq -r .phone)
    # without it the case proves something else: stop before anything is made dirty (exit 3: not run)
    [[ -n $other ]] && say "the pool's other phone held: $other" || { bad "the other phone (the case is not run): $(tail -n 1 "$O/take-other.err")"; bin/simyard release --phone "$p" > /dev/null 2>&1; exit 3; }
fi
if [[ $case == spare && -n $other ]]; then
    bin/simyard release --phone "$other" > /dev/null 2>&1
    for _ in {1..120}; do [[ $(jq -r --arg i "device-a64-$other" '.members[$i].state' "$V/pool/$P.json") == free ]] && break; sleep 2; done
    say "the other phone given back and reset: $(jq -c --arg i "device-a64-$other" '.members[$i] | {state, dirty}' "$V/pool/$P.json")"
    other=
fi
bin/simyard install --phone "$p" --path "$APP" > "$O/install-taken.txt" 2>&1
(( $(counter) == 1 )) && ok "taken $p, Counter installed" || { bad "Counter not installed"; exit 1; }
dirs0=$(dirs); rest0=$(rest)
case $case in
down)
    bin/simyard release --phone "$p" > /dev/null; sleep 2; say "released: $(member)"
    x86 x86sim pool down --pool $P --force > "$O/down.log" 2>&1; say "pool down --force: $(member)"
    ;;
exit | nowatch | spare | erasekill | clonekill | statefail)
    release_in_unit "$p"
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
    ;;
esac
# (a look at the pool: the worker that is gone is seen, and the member marked)
x86 x86sim pool status --pool $P --json > /dev/null 2>&1
dirty && ok "dirty, nobody took it: $(member)" || bad "not dirty: $(member)"
say "Counter on the dirty phone: $(counter)"
if [[ $case == nowatch ]]; then
    # x86Sim's own take, waiting: only `up` makes a phone of a dirty member, so it is refused at once
    a=$(date +%s)
    x86 x86sim pool take --pool $P --holder simyard:dirty-proof --wait 60 --json > "$O/take-raw.out" 2> "$O/take-raw.err"
    say "x86Sim's own take (wait 60 s), after $(($(date +%s) - a)) s: $(tail -n 1 "$O/take-raw.err")"
    grep -q "needs pool up" "$O/take-raw.err" && (( $(date +%s) - a < 30 )) && ok "refused at once: needs pool up" || bad "not refused at once with needs pool up"
    [[ $(dirs) == "$dirs0" ]] && dirty && ok "the dirty $ph is as it was (same folders, dirty)" || bad "the take touched $ph: $(dirs) $(member)"
fi
case $case in
erasekill)
    up_to erase-folder-gone 600
    [[ ! -e $V/device-a64-$ph && -e $cache/a64prefix-$ph ]] && ok "pool up stopped in its erase: the folder gone, the prefix there" || bad "not between folder and prefix: $(dirs)"
    kill -KILL "$u"; wait $upjob
    dirty && ok "killed there: still dirty, $(dirs)" || bad "killed there: not dirty: $(member)"
    ;;
clonekill)
    up_to clone-copied 900
    kill -KILL "$u"; wait $upjob
    [[ -e $V/device-a64-$ph ]] && dirty && ok "killed after the copy: a half-made folder, still dirty" || bad "after the kill in the clone: $(dirs) $(member)"
    ;;
statefail)
    up_to made-again 900
    dmid=$(dirs)
    chmod a-w "$V/pool"
    kill -CONT "$u"; wait $upjob; rc=$?
    chmod u+w "$V/pool"
    (( rc != 0 )) && dirty && ok "its last state write failed (rc $rc): still dirty with the new clone ($dmid)" || bad "after the failed write: rc $rc, $(member)"
    ;;
esac
a=$(date +%s)
bin/simyard take --json > "$O/take2.out" 2> "$O/take2.err" &
tk=$!
lockwatch $tk "$O/lock-held" &
wait $tk
wait
q=$(jq -r .phone "$O/take2.out" 2> /dev/null)
[[ -n $q ]] && ok "next take: $q after $(($(date +%s) - a)) s (the pool's lock held at most $(cat "$O/lock-held") s at a time)" || bad "the next take failed: $(tail -n 1 "$O/take2.err")"
if [[ $case == spare ]]; then
    [[ -n $q && $q != "$ph" ]] && ok "the take got the free $q" || bad "the take gave ${q:-nothing}, not the free phone"
    [[ $(dirs) == "$dirs0" ]] && dirty && ok "the dirty $ph is as it was (same folders, dirty): nothing erased for this take" || bad "the dirty $ph was touched: $(member)"
else
    if [[ -n $q && $q != "$ph" ]]; then
        bin/simyard screen --phone "$q" > /dev/null 2>&1
        [[ $(ls "$V"/device-a64-$q/data/Containers/Bundle/Application/*/ 2> /dev/null | grep -c Counter.app) == 0 ]] && ok "no Counter on $q" || bad "Counter on $q"
        # the pool's own path for the dirty one: `up` erases and clones it
        x86 x86sim pool up "${ph##*-}" --pool $P > "$O/up.log" 2>&1 && say "pool up ${ph##*-}: $(grep -E "$ph: " "$O/up.log" | tr '\n' ' ')" || bad "pool up: $(tail -n 1 "$O/up.log")"
    fi
    (( $(counter) == 0 )) && ok "no Counter on $ph" || bad "Counter is still on $ph"
    now=$(dirs)
    IFS='|' read -r d0 p0 s0 <<< "$dirs0"
    IFS='|' read -r d1 p1 s1 <<< "$now"
    [[ $d1 != "$d0" && $d1 != - ]] && ok "a new data folder" || bad "the same data folder: $dirs0 -> $now"
    [[ $p1 != "$p0" || $p0 == - ]] && ok "a new Darling prefix ($p0 -> $p1)" || bad "the same Darling prefix: $p0"
    if [[ $s1 != "$s0" || $s0 == - ]]; then ok "a new state dir ($s0 -> $s1)"
    elif hp=$(helper_of "$ph"); [[ -n $hp && -z $(comm -12 <(sort <<< "$rest0") <(rest | sort)) ]]; then
        ok "the state dir kept for the GPU helper (pid $hp) another phone renders through; none of its other entries is the old one"
    else bad "the same state dir: $s0 (helper ${hp:-none}; old entries left: $(comm -12 <(sort <<< "$rest0") <(rest | sort) | tr '\n' ' '))"; fi
    ! dirty && ok "no longer dirty: $(member)" || bad "still dirty: $(member)"
    if [[ $case == statefail ]]; then
        IFS='|' read -r dm pm sm <<< "$dmid"
        [[ $d1 != "$dm" && $p1 != "$pm" ]] && ok "the clone whose write failed was erased and made again" || bad "the clone whose write failed was kept: $dmid -> $now"
    fi
    if [[ $q == "$ph" ]]; then
        apps=$(jq -c --arg i "device-a64-$ph" '.members[$i].lease.apps_at_take' "$V/pool/$P.json")
        grep -q dev.simyard.Counter <<< "$apps" && bad "its lease's apps at take name Counter (of the old phone): $apps" || ok "its lease's apps at take are the new clone's: $apps"
    fi
fi
[[ -n $q ]] && bin/simyard release --phone "$q" > /dev/null 2>&1
[[ -n $other ]] && bin/simyard release --phone "$other" > /dev/null 2>&1
sleep 30
x86 x86sim pool down --pool $P --force > /dev/null 2>&1
say "done (failed=$failed)"
exit $failed

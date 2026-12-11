#!/usr/bin/env bash
# Proves that the idle freeze (patches/0030; docs/SERVICES.md) survives a process that dies in the middle of it:
#   scripts/idle-crash-proof.sh CASE OUTPUT_DIR [simyard take arguments]
# The script takes its own phone and releases it at the end. x86Sim stops itself at a named step when
# X86SIM_IDLE_TEST_STOP is set; the script kills it there (SIGKILL) and checks what the next command finds.
#
#   watcher  The watcher is killed right after it asked the kernel to freeze a held phone showing
#            scripts/thaw-proof.html. No watcher runs afterwards. One screen read must thaw the phone.
#   taker    A free, frozen pool phone: the take that thaws it is killed after it counted the frozen time and
#            before it asked the kernel to thaw. The phone stays frozen under a lease whose holder is dead, and
#            no watcher runs.
#            DROP=1 pushes the phone's file pages out of memory first. RACE=1 then runs a take, a screen read
#            and a stop of that phone at the same moment instead of one take.
#   frames   No kill: the first frames of a recording started on a frozen phone and a running countdown,
#            against the same phone when it stayed awake.
#   paused-thaw   A thaw is stopped for 6 s after it counted the frozen time and then goes on (SIGCONT): the
#            6 s must be counted too.
#   stop-take     A take is stopped right before it commits its lease, the phone is stopped, the take goes on:
#            it must give that phone back, leave no lease on it, and fail or go on with another free phone. Then:
#            a hold of the stopped phone must fail, not say "ready".
#   restart-take  As stop-take, but the phone is restarted: the take must not hand on the new boot on the old
#            boot's answer.
#   stale-take    A take is stopped right before it commits, its phone is released and taken by someone else,
#            the take goes on: it must leave the other's phone and lease alone.
#   stale-boot    A take that waits leases the pool's other phone (stopped for it) and is stopped before it boots
#            it; that lease is released and the phone taken by someone else, who installs Counter; the take goes
#            on: it must not stop, re-clone or boot over the other's phone, nor touch its lease.
#   expired-hold  A lease of 5 s runs out while a hold of the phone is live (as a recording's): pool commands
#            must not reset the phone until the hold ends.
#   host-crash  A free phone frozen in its pool dies with everything of it at once (cgroup.kill on its scope, the
#            watcher killed), as in a power cut of the host: what is left on disk must not show it frozen, block a
#            take or carry frozen time into its next boot.
#   no-lock  The phone's lock file cannot be opened: a hold must fail without saying "ready", and a take must fail
#            and leave no lease.
#   no-scope Run with X86SIM_IO_MAX=0 on a stopped pool: the phone boots without a scope. A take, a hold and a
#            command work; released, it is simply not frozen.
#   reset-fallback  An app is installed during the lease and SpringBoard stops answering; the release's `apps` reset
#            falls back to a restart, which must still remove the app before the phone counts as reset.
#   lease-record  A recording of the proof page runs past the end of a 10 s lease (its hold keeps the phone): the
#            pool must not reset the phone under it, and the video must be whole (frames for its length at 30 fps, no
#            gap, no stretch of identical frames).
#   lease-viewer  A viewer (the script, as x86Sim's own: it keeps the frame ring's want word ahead and holds no
#            lock) looks at the phone past the end of a 10 s lease: the pool must not reset it under the viewer, and
#            must end the lease once the viewer is gone.
#   slow-boot  The pool stopped, a watcher of the script's own whose busy floor is 10 s (X86SIM_IDLE_TEST_BUSY_MIN;
#            300 s by default), so a free member's boot outlasts its limit (5 x 20 s): the booting phone must not be
#            frozen before its first Home, and once free at Home it must be frozen after its limit.
#   no-reset Given back without a reset (x86Sim's `pool release --reset none`): free and not dirty, so frozen as any
#            free phone under the default setting. Taken and released through simyard (a reset): frozen too.
#
# On a host shared with other x86Sim installs, set SIMYARD_HOME; only this install's processes are looked at.
#
# Checked for watcher and taker: the kernel froze the phone and it used no CPU, the next command brings back
# accessibility (a screen read) and input (a tap), the frozen time x86Sim counted is the time the kernel held the
# phone frozen, and no lease is left behind. Exits 1 when a check failed.
set -uo pipefail
case=${1:?Usage: idle-crash-proof.sh watcher|taker|frames|paused-thaw|stop-take|restart-take|stale-take|stale-boot|expired-hold|host-crash|no-lock|no-scope|reset-fallback|lease-record|lease-viewer|slow-boot|no-reset OUTPUT_DIR [take arguments]}
out=$(realpath -m "${2:?}")
shift 2
cd "$(dirname "$0")/.."
mkdir -p "$out/www"
port=${THAW_PROOF_PORT:-18765}
# An x86Sim tool (x86sim, aot, ctl) with simyard's environment; its output streams (a hold's `ready` line)
x86() {
    node --input-type=module -e 'import {spawnSync} from "node:child_process"; import {resolveToolCommand} from "./src/x86sim.ts"; const t = resolveToolCommand(process.argv[1], process.argv.slice(2)); process.exitCode = spawnSync(t.command, t.args, {env: t.env, stdio: "inherit"}).status ?? 1' -- "$@"
}
failed=0
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; failed=1; }
mono() { python3 -c 'import time; print(time.monotonic_ns())'; }
within() { awk -v a="$1" -v b="$2" -v d="$3" 'BEGIN { exit !((a - b < d) && (b - a < d)) }'; }
# The x86Sim processes of this install (simyard's home, SIMYARD_HOME) whose command line matches $1: a host can
# run other installs' phones and watchers, which are left alone
mine() {
    local pid
    for pid in $(pgrep -f -- "$1"); do
        [[ $(readlink "/proc/$pid/exe") == "$data"/* ]] && echo "$pid"
    done
}
# The pid of an x86Sim process of this install (command line matching $1) that stopped itself, waited for up to $2
# seconds
stopped() {
    local pid
    for _ in $(seq 1 $(($2 * 5))); do
        for pid in $(mine "$1"); do
            [[ $(sed 's/.*) //' "/proc/$pid/stat" 2> /dev/null | cut -d ' ' -f 1) == T ]] && { echo "$pid"; return 0; }
        done
        sleep 0.2
    done
    return 1
}

# (x86Sim's data folder of this install: its tools run from it)
data=$(node --input-type=module -e 'import {data} from "./src/x86sim.ts"; console.log(data)')
# This install's watcher stops (its scope with it)
stop_watcher() {
    local pid
    for pid in $(mine 'x86sim ctl idle watch'); do kill "$pid"; done
    sleep 1
}
# The phones this script holds a lease of (simyard take/release through these two), given back if it stops early
: > "$out/owned"
take() { local j; j=$(bin/simyard take "$@") || return; echo "$j"; jq -r .phone <<< "$j" >> "$out/owned"; }
give() { bin/simyard release --phone "$1" && sed -i "/^$1\$/d" "$out/owned"; }
phone=$(take "$@" --json | jq -er .phone) || { echo "FAIL no phone to take"; exit 1; }
pool=${phone%-*}
device=$(x86 aot sim status --json | jq -er --arg p "$phone" '.phones[] | select(.name == $p) | .path')
var=$(dirname "$device")
cg=/sys/fs/cgroup$(cat "$var/run-a64-$phone/scope")
log=$out/server.log
cp scripts/thaw-proof.html "$out/www/"
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$out/www" > "$log" 2>&1 &
server=$!
# On any exit: the page server and other jobs of this script stopped, a lock file made unreadable given back, a
# take stopped at a test step let go, and every lease this script still holds given back
cleanup() {
    kill $server $(jobs -p) 2> /dev/null
    [[ -n ${device:-} && -e $device/.idle.lock ]] && chmod 644 "$device/.idle.lock"
    for p in $(sort -u "$out/owned"); do give "$p" > /dev/null 2>&1; done
}
trap cleanup EXIT

kernel() { grep -qx "frozen $1" "$cg/cgroup.events"; }
cpu() { awk '/usage_usec/ { print $2 }' "$cg/cpu.stat"; }
clock() { od -A n -t u8 -j "$1" -N 8 "$device/.idle.clock" | tr -d ' '; }
ticks() { grep -c 'GET /tick.txt' "$log"; }
last_tick() { grep 'GET /tick.txt' "$log" | tail -n 1 | sed -E 's/.*wall=([0-9.]+)&n=([0-9]+)&up=([0-9.]+)&anim=([0-9.]+).*/\1 \2 \3 \4/'; }
# The phone's place in its pool
member() { jq -c --arg id "device-a64-$phone" '.members[] | select(.id == $id) | {state, holder: .lease.holder, pid: .lease.holder_pid, dirty}' "$var/pool/$pool.json"; }
springboard() {
    for pid in $(cat "$cg/cgroup.procs"); do
        if grep -qa 'SpringBoard.app/SpringBoard' "/proc/$pid/cmdline" 2> /dev/null; then echo "$pid"; return; fi
    done
}
# Notes the moment the kernel lets the phone run again (monotonic ns), and the frozen time counted once the thaw
# closed the clock's record (a later boot starts the clock again at 0), in the background
note_thaw() {
    rm -f "$out/thawed-at" "$out/counted-at"
    (
        until kernel 0; do sleep 0.02; done
        mono > "$out/thawed-at"
        for _ in {1..250}; do [[ $(clock 8) == 0 ]] && break; sleep 0.02; done
        clock 0 > "$out/counted-at"
    ) &
}
# The frozen time x86Sim counted since $1 against the time from $2 (monotonic ns, the freeze) to the thaw
counted() {
    local got want
    for _ in {1..300}; do [[ -s $out/counted-at ]] && break; sleep 0.02; done
    got=$(awk -v a="$(cat "$out/counted-at")" -v b="$1" 'BEGIN { print (a - b) / 1e9 }')
    want=$(awk -v a="$(cat "$out/thawed-at")" -v b="$2" 'BEGIN { print (a - b) / 1e9 }')
    within "$got" "$want" 1 && ok "frozen time counted: $got s, the kernel held it frozen for $want s" || bad "frozen time counted: $got s, the kernel held it frozen for $want s"
    [[ $(clock 8) == 0 ]] && ok "the clock's record is closed" || bad "the clock's record is still open on a phone that runs"
}
open_page() {
    bin/simyard open_url --phone "$phone" --url "http://127.0.0.1:$port/thaw-proof.html$1" > /dev/null 2>&1
    # (up to 5 minutes: on a busy host the page's first tick can take that long)
    for _ in {1..100}; do
        seen=$(ticks)
        sleep 3
        (( $(ticks) - seen >= 2 )) && return 0
    done
    echo "FAIL the page does not tick"
    exit 1
}
# Accessibility and input on Home: the screen is read and a tap on the Settings icon opens Settings
answers() {
    local screen ref
    screen=$(bin/simyard screen --phone "$1" 2>&1) && ok "accessibility answers: $(head -n 1 <<< "$screen")" || { bad "screen read: $(head -n 1 <<< "$screen")"; return; }
    # (right after a boot Home's first screen text lists only the page control: the icons follow)
    for _ in {1..10}; do
        ref=$(grep -o '@e[0-9]* [a-z]* "Settings"' <<< "$screen" | head -n 1 | cut -d ' ' -f 1)
        [[ -n $ref ]] && break
        sleep 3
        screen=$(bin/simyard screen --phone "$1" 2>&1)
    done
    [[ -n $ref ]] || { bad "Home does not list the Settings icon"; return; }
    screen=$(bin/simyard tap --phone "$1" --ref "$ref" 2>&1)
    # (a phone that just booted can take longer to bring Settings up than the tap waits for its screen)
    for _ in {1..10}; do
        head -n 1 <<< "$screen" | grep -q 'front com.apple.Preferences$' && break
        sleep 3
        screen=$(bin/simyard screen --phone "$1" 2>&1)
    done
    if head -n 1 <<< "$screen" | grep -q 'front com.apple.Preferences$'; then
        ok "input answers: a tap on Settings opened it"
    else
        bad "a tap on Settings did not open it: $(head -n 1 <<< "$screen")"
        # (what was on screen, and SpringBoard's side of it)
        echo "$screen" > "$out/fail-screen.txt"
        bin/simyard screenshot --phone "$1" --path "$out/fail.png" > /dev/null 2>&1
        bin/simyard logs --phone "$1" --bundle com.apple.springboard --lines 400 > "$out/fail-springboard.log" 2>&1
    fi
    bin/simyard terminate --phone "$1" --bundle com.apple.Preferences > /dev/null 2>&1
}
# The take stopped at its commit ($taker) has gone on: it gave $phone ($1) back and either failed or took another
# free phone (patches/0030: a take goes on with another), which is given back here
took_other() {
    local other
    # (the test stop fires at each commit: a take that goes on with another phone stops again there)
    while kill -0 "$taker" 2> /dev/null; do pkill -CONT -f 'x86sim pool take --holder simyard:crash-proof'; sleep 1; done
    if wait "$taker"; then
        # (the log has the take's warnings ahead of its JSON)
        other=$(sed -n '/^{/,$p' "$out/taker.log" | jq -r .phone 2> /dev/null)
        [[ -n $other && $other != "$phone" ]] || { bad "the take handed on $1: $(head -c 200 "$out/taker.log")"; return 1; }
        ok "the take gave $1 back and went on with another free phone: $other"
        x86 x86sim pool release "$other" --pool "$pool" > /dev/null 2>&1
    else
        ok "the take failed: $(grep -o 'x86sim pool:.*' "$out/taker.log" | head -n 1 | cut -c 1-160)"
    fi
}
# After the release: the phone is free in its pool, reset, with no lease
released() {
    for _ in {1..150}; do
        # (any pool command settles a finished reset; so does the watcher)
        x86 x86sim pool status --pool "$pool" --json > /dev/null 2>&1
        [[ $(member) == '{"state":"free","holder":null,"pid":null,"dirty":null}' ]] && break
        sleep 2
    done
    [[ $(member) == '{"state":"free","holder":null,"pid":null,"dirty":null}' ]] && ok "no lease left: the phone is free and reset" || bad "pool member after the release: $(member)"
}

# A video's frames: "FRAMES DURATION_S LONGEST_GAP_S LONGEST_IDENTICAL_S" (gap: between two frames' times;
# identical: a run of frames with the same picture, from its first frame's time to the next different one's)
vidstats() {
    paste -d ' ' <(ffprobe -v error -select_streams v -show_entries frame=pts_time -of csv=p=0 "$1") \
        <(ffmpeg -v error -i "$1" -f framemd5 - | grep -v '^#' | awk -F', *' '{ print $6 }') |
        awk 'NR == 1 { t0 = $1; rs = $1 } NR > 1 { g = $1 - p; if (g > gap) gap = g; if ($2 != h) { if ($1 - rs > same) same = $1 - rs; rs = $1 } }
             { p = $1; h = $2; n++ } END { if (p - rs > same) same = p - rs; printf "%d %.2f %.3f %.3f\n", n, p - t0, gap, same }'
}

echo "== $(date +%T) $case on $phone"
case $case in
watcher)
    open_page ""
    read -r wall0 _ up0 anim0 <<< "$(last_tick)"
    sb0=$(springboard)
    # The held phone sleeps after 10 s without a command (the opt-in), and the watcher that freezes it is ours
    export X86SIM_IDLE_FREEZE=10
    bin/simyard screen --phone "$phone" > /dev/null
    stop_watcher
    X86SIM_IDLE_TEST_STOP=freeze-asked x86 ctl idle watch > "$out/watcher.log" 2>&1 &
    pid=$(stopped 'x86sim ctl idle watch' 400) || { echo "FAIL the watcher asked for no freeze: $(tail -n 2 "$out/watcher.log")"; exit 1; }
    f0=$(clock 0); since=$(clock 8)
    kill -KILL "$pid"
    echo "watcher (pid $pid) killed right after its freeze request"
    sleep 2
    kernel 1 && ok "the kernel froze the phone all the same" || bad "the phone is not frozen: $(cat "$cg/cgroup.events" | tr '\n' ' ')"
    (( since > 0 )) && ok "the freeze is open in the clock's record" || bad "the clock's record does not know of the freeze"
    [[ -n $(mine 'x86sim ctl idle watch') ]] && bad "a watcher runs" || ok "no watcher runs"
    cpu0=$(cpu); ticks0=$(ticks)
    sleep 45
    (( $(cpu) == cpu0 && $(ticks) == ticks0 )) && ok "0 usec of CPU and no timer tick in 45 s" || bad "CPU while frozen: $(($(cpu) - cpu0)) usec, $(($(ticks) - ticks0)) ticks"
    note_thaw
    start=$(date +%s%N)
    bin/simyard screen --phone "$phone" > "$out/screen.txt" 2>&1 && ok "accessibility answers: the screen read that thaws it took $((($(date +%s%N) - start) / 1000000)) ms" || bad "the screen read that thaws it: $(head -n 1 "$out/screen.txt")"
    sleep 6
    counted "$f0" "$since"
    read -r wall1 _ up1 anim1 <<< "$(last_tick)"
    ran=$(awk -v a="$wall1" -v b="$wall0" -v c="$(clock 0)" -v d="$f0" 'BEGIN { print a - b - (c - d) / 1e9 }')
    within "$(awk -v a="$up1" -v b="$up0" 'BEGIN { print a - b }')" "$ran" 3 && ok "uptime went on from where it stopped ($up0 -> $up1 s, the phone ran $ran s)" || bad "uptime $up0 -> $up1 s, the phone ran $ran s"
    within "$(awk -v a="$anim1" -v b="$anim0" 'BEGIN { print a - b }')" "$ran" 3 && ok "the animation went on from where it stopped ($anim0 -> $anim1 s)" || bad "animation $anim0 -> $anim1 s"
    within "$wall1" "$(date +%s.%N)" 3 && ok "wall clock is right" || bad "guest wall clock $wall1, host $(date +%s)"
    [[ -n $sb0 && $(springboard) == "$sb0" ]] && ok "SpringBoard is the same process" || bad "SpringBoard restarted (pid $sb0 -> $(springboard))"
    reloads=$(grep -c 'GET /thaw-proof.html' "$log")
    ref=$(grep -o '@e[0-9]* button "refresh"' "$out/screen.txt" | cut -d ' ' -f 1)
    bin/simyard tap --phone "$phone" --ref "$ref" > /dev/null 2>&1
    sleep 3
    (( $(grep -c 'GET /thaw-proof.html' "$log") > reloads )) && ok "input answers: a tap reloaded the page" || bad "tap"
    [[ $(member | jq -r .state) == leased ]] && ok "the lease is its holder's: $(member)" || bad "lease: $(member)"
    unset X86SIM_IDLE_FREEZE
    give "$phone" > /dev/null
    released
    ;;
taker)
    # Settled first: a phone still starting up is not frozen
    for _ in {1..16}; do a=$(cpu); sleep 30; (( ($(cpu) - a) / 300000 < 25 )) && break; done
    sb0=$(springboard)
    give "$phone" > /dev/null
    # (up to 360 s: a busy phone is frozen once 300 s pass without use, whatever its CPU)
    for _ in {1..180}; do sleep 2; kernel 1 && break; done
    kernel 1 || { echo "FAIL the free phone was not frozen: $(member)"; exit 1; }
    sleep 3
    # No watcher from here on: this is about what the next command finds by itself
    stop_watcher
    f0=$(clock 0); since=$(clock 8)
    if [[ ${DROP:-0} == 1 ]]; then
        before=$(awk '$1 == "file" { print int($2 / 1048576) }' "$cg/memory.stat")
        cat "$cg/memory.current" > "$cg/memory.reclaim" 2> /dev/null
        after=$(awk '$1 == "file" { print int($2 / 1048576) }' "$cg/memory.stat")
        (( after < before )) && ok "file pages pushed out while frozen: $before MB -> $after MB" || bad "no file page was pushed out ($before MB -> $after MB)"
    fi
    X86SIM_IDLE_TEST_STOP=thaw-counted x86 x86sim pool take --holder simyard:crash-proof --wait 0 --pool "$pool" --json > "$out/taker.log" 2>&1 &
    pid=$(stopped 'x86sim pool take' 60) || { echo "FAIL the take did not reach the thaw: $(tail -n 2 "$out/taker.log")"; exit 1; }
    [[ $(member | jq -r .pid) == "$pid" ]] && ok "the lease is the taker's own until the take is done: $(member)" || bad "lease during the take: $(member)"
    kill -KILL "$pid"
    echo "taker (pid $pid) killed after it counted the frozen time, before the thaw"
    kernel 1 && ok "the phone is still frozen" || bad "the phone runs: $(cat "$cg/cgroup.events" | tr '\n' ' ')"
    (( $(clock 8) > 0 )) && ok "the freeze is still open in the clock's record ($(awk -v a="$(clock 0)" -v b="$f0" 'BEGIN { print (a - b) / 1e9 }') s counted so far)" || bad "the clock's record is closed on a frozen phone"
    cpu0=$(cpu)
    sleep 30
    (( $(cpu) == cpu0 )) && ok "0 usec of CPU in 30 s" || bad "CPU while frozen: $(($(cpu) - cpu0)) usec"
    note_thaw
    if [[ ${RACE:-0} == 1 ]]; then
        timed() { local s; s=$(date +%s); "${@:2}" > "$out/race-$1.txt" 2>&1; echo "$1: exit $?, $(($(date +%s) - s)) s: $(head -c 150 "$out/race-$1.txt" | head -n 1)"; }
        timed take take "$@" --json &
        timed screen x86 x86sim --phone "$phone" snapshot &
        timed stop x86 x86sim stop "$phone" &
        # (the three, not the page server or the thaw's note)
        for job in $(jobs -p | tail -n 3); do
            wait "$job"
        done
        [[ -s $out/thawed-at ]] && counted "$f0" "$since" || echo "(the stop took the phone down frozen: no thaw to count)"
        jq -e .phone "$out/race-take.txt" > /dev/null 2>&1 && give "$(jq -r .phone "$out/race-take.txt")" > /dev/null 2>&1
        released
        # Whoever won, the next take must hand out a phone that answers
        start=$(date +%s)
        phone2=$(take "$@" --json | jq -er .phone) && ok "the next take: $phone2 in $(($(date +%s) - start)) s" || bad "the next take failed"
    else
        start=$(date +%s%N)
        phone2=$(take "$@" --json | jq -er .phone) && ok "the next take: $phone2 in $((($(date +%s%N) - start) / 1000000)) ms" || bad "the next take failed"
        counted "$f0" "$since"
        [[ -n $sb0 && $(springboard) == "$sb0" ]] && ok "SpringBoard is the same process" || bad "SpringBoard restarted (pid $sb0 -> $(springboard))"
    fi
    [[ -n ${phone2:-} ]] && answers "$phone2"
    phone=${phone2:-$phone}
    give "$phone" > /dev/null 2>&1
    released
    ;;
paused-thaw)
    x86 ctl idle freeze "$phone" > /dev/null && kernel 1 || { echo "FAIL could not freeze"; exit 1; }
    f0=$(clock 0); since=$(clock 8)
    sleep 3
    X86SIM_IDLE_TEST_STOP=thaw-counted x86 ctl idle thaw "$phone" > "$out/thaw.log" 2>&1 &
    pid=$(stopped 'x86sim ctl idle thaw' 30) || { echo "FAIL the thaw did not reach its count"; exit 1; }
    before=$(awk -v a="$(clock 0)" -v b="$f0" 'BEGIN { print (a - b) / 1e9 }')
    sleep 6
    kernel 1 && ok "the phone stayed frozen while the thaw stood still ($before s counted so far)" || bad "the phone runs"
    note_thaw
    kill -CONT "$pid"
    wait %% 2> /dev/null
    sleep 1
    counted "$f0" "$since"
    bin/simyard screen --phone "$phone" > /dev/null 2>&1 && ok "accessibility answers" || bad "screen read after the thaw"
    give "$phone" > /dev/null
    released
    ;;
stop-take | restart-take | stale-take)
    give "$phone" > /dev/null
    released
    resets=$(wc -l < "$var/pool/$pool.device-a64-$phone.reset.log")
    X86SIM_IDLE_TEST_STOP=take-held x86 x86sim pool take --holder simyard:crash-proof --wait 0 --pool "$pool" --json > "$out/taker.log" 2>&1 &
    taker=$!
    pid=$(stopped 'x86sim pool take' 90) || { echo "FAIL the take did not reach its commit: $(tail -n 2 "$out/taker.log")"; exit 1; }
    [[ $(member | jq -r .pid) == "$pid" ]] && ok "the take holds an answering phone and has not committed: $(member)" || bad "lease before the commit: $(member)"
    if [[ $case == restart-take ]]; then
        start=$(date +%s%N)
        x86 x86sim restart "$phone" > /dev/null 2>&1 || bad "restart failed"
        # (the new boot up, so the take finds a phone that runs, only not the boot it checked)
        for _ in {1..90}; do [[ $(x86 aot sim status --json | jq -r --arg p "$phone" '.phones[] | select(.name == $p) | .state') == running ]] && break; sleep 2; done
        ok "restarted and running again after $((($(date +%s%N) - start) / 1000000)) ms while the take waited"
        kill -CONT "$pid"
        took_other "the restarted phone" && grep -q 'was restarted during the take' "$out/taker.log" "$var/pool/$pool.json" && ok "it says why: the boot it checked is gone" || bad "not given back on the boot: $(grep -o 'x86sim pool:.*' "$out/taker.log" | head -n 1)"
        [[ $(member) == '{"state":"free","holder":null,"pid":null,"dirty":null}' ]] && ok "no lease left: $(member)" || bad "pool member: $(member)"
    elif [[ $case == stop-take ]]; then
        start=$(date +%s%N)
        x86 x86sim stop "$phone" > /dev/null 2>&1 && ok "stop finished in $((($(date +%s%N) - start) / 1000000)) ms while the take waited" || bad "stop failed"
        kill -CONT "$pid"
        took_other "the stopped phone"
        [[ $(member) == '{"state":"free","holder":null,"pid":null,"dirty":null}' ]] && ok "no lease left: $(member)" || bad "pool member: $(member)"
        hold=$(x86 ctl idle hold "$phone" < /dev/null 2>&1) && bad "a hold of the stopped phone succeeded: $hold" || ok "a hold of the stopped phone fails: $(grep -o '[^:]* is not running' <<< "$hold" | head -n 1)"
        grep -qx ready <<< "$hold" && bad "the hold said ready" || ok "the hold did not say ready"
    else
        x86 x86sim pool release "$phone" --pool "$pool" > /dev/null 2>&1
        released
        other=$(take "$@" --json | jq -er .phone) && ok "released and taken by someone else: $(member)" || bad "the second take failed"
        resets=$(wc -l < "$var/pool/$pool.device-a64-$phone.reset.log")
        sb0=$(springboard)
        kill -CONT "$pid"
        took_other "the phone someone else took"
        sleep 5
        [[ $(member | jq -r '.state + " " + .holder') == "leased simyard:" ]] && ok "the other's lease is untouched: $(member)" || bad "pool member: $(member)"
        (( $(wc -l < "$var/pool/$pool.device-a64-$phone.reset.log") == resets )) && [[ -n $sb0 && $(springboard) == "$sb0" ]] && ok "the phone was not reset or restarted" || bad "the phone was reset under its new holder"
        bin/simyard screen --phone "$other" > /dev/null 2>&1 && ok "accessibility answers for the new holder" || bad "screen read"
        give "$other" > /dev/null
        released
    fi
    ;;
stale-boot)
    # (this script's phone stays held: the pool's other phone is the only one a take can get)
    om_id=$(jq -r --arg me "device-a64-$phone" '.members | keys[] | select(. != $me)' "$var/pool/$pool.json" | head -n 1)
    [[ -n $om_id ]] || { echo "FAIL the pool has no other member"; exit 1; }
    om_name=${om_id#device-a64-}
    om() { jq -c --arg id "$om_id" '.members[$id] | {state, holder: .lease.holder, dirty}' "$var/pool/$pool.json"; }
    # (one left dirty by an earlier case is erased and made again by `up` first: a take only erases it)
    if [[ $(om | jq -r .dirty) == true || ! -d $var/$om_id ]]; then
        x86 x86sim pool up "${om_name##*-}" --pool "$pool" > "$out/up.log" 2>&1 || { echo "FAIL pool up: $(tail -n 1 "$out/up.log")"; exit 1; }
    fi
    x86 x86sim stop "$om_name" > /dev/null 2>&1
    echo "the other member before the take: $(om)"
    X86SIM_IDLE_TEST_STOP=take-boot x86 x86sim pool take --holder simyard:crash-proof --wait 60 --pool "$pool" --json > "$out/taker.log" 2>&1 &
    taker=$!
    pid=$(stopped 'x86sim pool take' 900) || { echo "FAIL the take did not stop before its boot: $(tail -n 2 "$out/taker.log")"; exit 1; }
    ok "the take leased $om_name (off) and stopped before booting it: $(om)"
    x86 x86sim pool release "$om_name" --pool "$pool" > /dev/null 2>&1
    for _ in {1..60}; do x86 x86sim pool status --pool "$pool" --json > /dev/null 2>&1; [[ $(om | jq -r .state) == free ]] && break; sleep 2; done
    second=$(take "$@" --json | jq -er .phone) || { bad "the second take failed"; exit 1; }
    [[ $second == "$om_name" ]] && ok "released and taken by someone else: $(om)" || bad "the second take got $second"
    bin/simyard install --phone "$second" --path examples/Counter/xtool/Counter.app > /dev/null 2>&1 || bad "install on the new holder's phone"
    cg2=/sys/fs/cgroup$(cat "$var/run-a64-$om_name/scope")
    sb_of() { for p in $(cat "$cg2/cgroup.procs"); do grep -qa 'SpringBoard.app/SpringBoard' "/proc/$p/cmdline" 2> /dev/null && { echo "$p"; return; }; done; }
    sb0=$(sb_of)
    folder0=$(stat -c "%i %W" "$var/$om_id/data")
    kill -CONT "$pid"
    wait "$taker" && bad "the stale take handed on a phone: $(head -c 200 "$out/taker.log")" || ok "the stale take failed: $(grep -o 'x86sim pool:.*' "$out/taker.log" | head -n 1 | cut -c 1-160)"
    [[ $(om | jq -r '.state + " " + .holder') == "leased simyard:" ]] && ok "the other's lease is untouched: $(om)" || bad "pool member: $(om)"
    [[ -n $sb0 && $(sb_of) == "$sb0" && $(stat -c "%i %W" "$var/$om_id/data") == "$folder0" ]] && ok "its phone was not stopped or made again (SpringBoard $sb0, the same data folder)" || bad "its phone: SpringBoard $sb0 -> $(sb_of), data folder $folder0 -> $(stat -c "%i %W" "$var/$om_id/data")"
    x86 x86sim --phone "$second" listapps 2> /dev/null | grep -q dev.simyard.Counter && ok "the new holder's Counter is still there" || bad "the new holder's Counter is gone"
    give "$second" > /dev/null
    give "$phone" > /dev/null
    released
    ;;
expired-hold)
    give "$phone" > /dev/null
    released
    x86 x86sim pool take --holder simyard:crash-proof --ttl 5 --wait 0 --pool "$pool" --json > /dev/null 2>&1 || { echo "FAIL take"; exit 1; }
    resets=$(wc -l < "$var/pool/$pool.device-a64-$phone.reset.log")
    sb0=$(springboard)
    # a hold as simyard's recorder, viewer and island take it (src/x86sim.ts keepAwake): alive while its stdin is open
    mkfifo "$out/hold.in"
    x86 ctl idle hold "$phone" < "$out/hold.in" > "$out/hold.txt" 2>&1 &
    exec 9> "$out/hold.in"
    for _ in {1..50}; do grep -qx ready "$out/hold.txt" && break; sleep 0.2; done
    grep -qx ready "$out/hold.txt" && ok "a hold of the phone is live" || bad "hold: $(cat "$out/hold.txt")"
    [[ -n $(mine 'x86sim ctl idle watch') ]] && ok "a watcher runs" || bad "no watcher runs"
    for _ in {1..8}; do
        sleep 3
        x86 x86sim pool status --pool "$pool" --json > /dev/null 2>&1
    done
    [[ $(member | jq -r .state) == leased ]] && (( $(wc -l < "$var/pool/$pool.device-a64-$phone.reset.log") == resets )) && [[ -n $sb0 && $(springboard) == "$sb0" ]] && ok "19 s past the lease's end, 8 pool commands later: not reset ($(jq -r '.members[].note' "$var/pool/$pool.json"))" || bad "reset under a live hold: $(member)"
    exec 9>&-
    sleep 1
    x86 x86sim pool status --pool "$pool" --json > /dev/null 2>&1
    sleep 2
    [[ $(member | jq -r .state) != leased ]] && ok "the hold gone, the next pool command frees the lease: $(member)" || bad "still leased after the hold ended: $(member)"
    released
    ;;
host-crash)
    give "$phone" > /dev/null
    # (up to 360 s: a busy phone is frozen once 300 s pass without use, whatever its CPU)
    for _ in {1..180}; do sleep 2; kernel 1 && break; done
    kernel 1 || { echo "FAIL the free phone was not frozen: $(member)"; exit 1; }
    sleep 3
    (( $(clock 8) > 0 )) && ok "frozen, its freeze open in the clock's record ($(x86 ctl idle status "$phone" | tail -n 1 | cut -d , -f 1))" || bad "no open freeze in the record"
    stop_watcher
    echo 1 > "$cg/cgroup.kill"
    for _ in {1..60}; do grep -qx 'populated 0' "$cg/cgroup.events" 2> /dev/null && break; [[ -d $cg ]] || break; sleep 1; done
    echo "every process of the phone killed while frozen, its watcher too"
    # (what is left of it, for a failure below: the scope, x86Sim's view, processes naming its dir anywhere)
    { cat "$cg/cgroup.events" 2> /dev/null; x86 aot sim status --json | jq -c --arg p "$phone" '.phones[] | select(.name == $p)'
      ps -eo pid,stat,lstart,cgroup:110,args:200 | grep -F "device-a64-$phone" | grep -v grep; } > "$out/after-kill.txt" 2>&1
    st=$(x86 ctl idle status "$phone" | tail -n 1)
    [[ $st == off* ]] && ok "idle status: $st" || bad "idle status after the crash: $st"
    state=$(x86 aot sim status --json | jq -r --arg p "$phone" '.phones[] | select(.name == $p) | .state')
    [[ $state == off ]] && ok "x86Sim's status: $state" || bad "x86Sim's status after the crash: $state"
    left=$(member)
    # (a reset that ended before the crash is settled by the next pool command, as without a crash)
    x86 x86sim pool status --pool "$pool" --json > /dev/null 2>&1
    [[ $(member) == '{"state":"free","holder":null,"pid":null,"dirty":null}' ]] && ok "nothing held: the crash left $left, the next pool command reads $(member)" || bad "pool member after the crash: $left, then $(member)"
    start=$(date +%s)
    if ! phone2=$(take "$@" --json 2> "$out/take.err" | jq -er .phone); then
        # The pool's room rule counts the cost it measured while the phone ran (it grows in use) plus a 3 GB
        # reserve; on a small host that refuses the boot. That is memory, not state the crash left: boot it with
        # the 2 GB reserve the cost re-measure uses, then take.
        grep -q 'No room to boot' "$out/take.err" || {
            cp "$(grep -o '(see [^)]*)' "$out/take.err" | head -n 1 | cut -c 6- | tr -d ')')" "$out/" 2> /dev/null
            bad "the next take failed: $(grep -v '^ *at ' "$out/take.err" | tail -n 2)"
            exit 1
        }
        echo "the room rule refused the boot: $(grep -o 'x86Sim estimates.*available' "$out/take.err"); booting with a 2 GB reserve"
        x86 x86sim pool up 1 --pool "$pool" --reserve-mb 2048 > /dev/null 2>&1
        phone2=$(take "$@" --json | jq -er .phone) || { bad "the next take failed"; exit 1; }
    fi
    ok "the next take booted it again and handed it out in $(($(date +%s) - start)) s"
    [[ $phone2 == "$phone" ]] || echo "(took $phone2)"
    (( $(clock 0) == 0 && $(clock 8) == 0 )) && ok "the new boot's clock starts at 0 frozen, no open record" || bad "clock of the new boot: $(clock 0) ns frozen, open since $(clock 8)"
    cg=/sys/fs/cgroup$(cat "$var/run-a64-$phone2/scope")
    answers "$phone2"
    phone=$phone2
    give "$phone" > /dev/null
    released
    ;;
no-lock)
    give "$phone" > /dev/null
    released
    chmod 000 "$device/.idle.lock"
    hold=$(x86 ctl idle hold "$phone" < /dev/null 2>&1) && bad "a hold without the lock succeeded: $hold" || ok "a hold without the lock fails: $(head -n 1 <<< "$hold" | cut -c 1-120)"
    grep -qx ready <<< "$hold" && bad "the hold said ready" || ok "the hold did not say ready"
    taken=$(x86 x86sim pool take --holder simyard:crash-proof --wait 0 --pool "$pool" --json 2>&1) && bad "a take without the lock succeeded: $taken" || ok "the take failed: $(grep -o 'x86sim pool:.*' <<< "$taken" | head -n 1 | cut -c 1-160)"
    [[ $(member | jq -r .state) != leased ]] && ok "no lease left: $(member)" || bad "pool member: $(member)"
    chmod 644 "$device/.idle.lock"
    phone2=$(take "$@" --json | jq -er .phone) && ok "with the lock back, the next take: $phone2" || bad "the next take failed"
    answers "$phone2"
    phone=$phone2
    give "$phone" > /dev/null
    released
    ;;
no-scope)
    note=$(cat "$var/run-a64-$phone/scope")
    [[ $note != */x86sim.slice/x86sim-*.scope ]] && ok "booted without a scope (X86SIM_IO_MAX=${X86SIM_IO_MAX:-unset}), its note: $note" || { echo "FAIL the phone has a scope ($note): stop the pool and set X86SIM_IO_MAX=0"; exit 1; }
    ok "the take that booted it handed it out"
    export -f x86; hold=$(timeout 10 bash -c 'x86 "$@"' _ ctl idle hold "$phone" < /dev/null 2>&1); grep -qx ready <<< "$hold" && ok "a hold says ready" || bad "hold: $hold"
    answers "$phone"
    give "$phone" > /dev/null
    released
    sleep 40
    st=$(x86 ctl idle status "$phone" | tail -n 1)
    [[ $st != frozen* ]] && ok "free and reset 40 s, not frozen: $st" || bad "idle status: $st"
    start=$(date +%s%N)
    phone2=$(take "$@" --json | jq -er .phone) && ok "the next take: $phone2 in $((($(date +%s%N) - start) / 1000000)) ms" || bad "the next take failed"
    phone=${phone2:-$phone}
    bin/simyard screen --phone "$phone" > /dev/null 2>&1 && ok "accessibility answers" || bad "screen read"
    give "$phone" > /dev/null
    released
    ;;
reset-fallback)
    app=dev.simyard.Counter
    if jq -e --arg id "device-a64-$phone" --arg a "$app" '.members[] | select(.id == $id) | .lease.apps_at_take | index($a)' "$var/pool/$pool.json" > /dev/null; then
        # (installed before this lease, so the reset would keep it: removed and taken again)
        x86 x86sim --phone "$phone" uninstall "$app" > /dev/null 2>&1
        give "$phone" > /dev/null
        released
        phone=$(take "$@" --json | jq -er .phone) || { echo "FAIL no phone to take"; exit 1; }
        cg=/sys/fs/cgroup$(cat "$var/run-a64-$phone/scope")
    fi
    bin/simyard install --phone "$phone" --path examples/Counter/xtool/Counter.app > /dev/null 2>&1 && ok "$app installed during the lease" || { bad "install failed"; exit 1; }
    sb0=$(springboard)
    kill -STOP "$sb0"
    for _ in {1..30}; do
        sleep 2
        [[ $(x86 x86sim pool status --pool "$pool" --json | jq -r --arg p "$phone" '.members[] | select(.phone == $p) | .hung') == true ]] && break
    done
    [[ $(x86 x86sim pool status --pool "$pool" --json | jq -r --arg p "$phone" '.members[] | select(.phone == $p) | .hung') == true ]] && ok "SpringBoard (pid $sb0) stopped: the pool calls the phone hung" || bad "not hung"
    resets=$(wc -l < "$var/pool/$pool.device-a64-$phone.reset.log")
    give "$phone" > /dev/null
    released
    log=$(tail -n +$((resets + 1)) "$var/pool/$pool.device-a64-$phone.reset.log")
    echo "$log" | sed 's/^/    reset: /'
    grep -qE ': restarted( |$)' <<< "$log" && ok "the apps reset fell back to a restart" || bad "no restart in the reset"
    cg=/sys/fs/cgroup$(cat "$var/run-a64-$phone/scope")
    grep -q "uninstalled $app" <<< "$log" && ok "after the restart the reset removed $app" || bad "$app was not removed"
    ! x86 x86sim --phone "$phone" listapps 2>/dev/null | grep -q "$app" && ok "$app is not installed (listapps)" || bad "$app is still installed"
    sb1=$(springboard)
    [[ -n $sb1 && $sb1 != "$sb0" ]] && ok "SpringBoard is a new process ($sb0 -> $sb1)" || bad "SpringBoard: $sb0 -> $sb1"
    ;;
lease-record)
    open_page ""
    bin/simyard record_start --phone "$phone" --path "$out/lease.mp4" > "$out/record_start.log" 2>&1 || { echo "FAIL record_start: $(tail -n 2 "$out/record_start.log")"; exit 1; }
    rec0=$(date +%s.%N)
    resets=$(wc -l < "$var/pool/$pool.device-a64-$phone.reset.log")
    sb0=$(springboard)
    x86 x86sim pool renew "$phone" --ttl 10 --pool "$pool" > /dev/null 2>&1 || { echo "FAIL the lease could not be cut to 10 s"; exit 1; }
    echo "recording; the lease now ends in 10 s"
    for _ in {1..8}; do sleep 5; x86 x86sim pool status --pool "$pool" --json > /dev/null 2>&1; done
    note=$(jq -r --arg id "device-a64-$phone" '.members[] | select(.id == $id) | .note' "$var/pool/$pool.json")
    [[ $(member | jq -r .state) == leased ]] && (( $(wc -l < "$var/pool/$pool.device-a64-$phone.reset.log") == resets )) && [[ -n $sb0 && $(springboard) == "$sb0" ]] && ok "30 s past the lease's end, 8 pool commands later, recording on: not reset ($note)" || bad "the phone was reset under the recording: $(member)"
    # (recorded until the stop is asked for: the stop's own time, writing the file, is not in the video)
    took=$(awk -v a="$(date +%s.%N)" -v b="$rec0" 'BEGIN { printf "%.2f", a - b }')
    bin/simyard record_stop --phone "$phone" > /dev/null 2>&1 && ok "recording stopped" || bad "record_stop failed"
    read -r n dur gap same <<< "$(vidstats "$out/lease.mp4")"
    echo "video: $n frames over $dur s (recorded for $took s), longest gap $gap s, longest run of identical frames $same s"
    awk -v n="${n:-0}" -v d="${dur:-0}" -v t="$took" 'BEGIN { exit !(n > 0 && d >= t - 3) }' && ok "the video covers the recording ($dur of $took s)" || bad "the video is $dur s of $took s recorded ($n frames)"
    awk -v n="$n" -v d="$dur" 'BEGIN { exit !(n >= d * 30 * 0.95) }' && ok "frames match the length at 30 fps ($n for $dur s)" || bad "too few frames: $n for $dur s"
    awk -v g="$gap" 'BEGIN { exit !(g <= 0.1) }' && ok "no gap (longest $gap s)" || bad "a gap of $gap s"
    awk -v s="$same" 'BEGIN { exit !(s <= 0.5) }' && ok "no frozen stretch (longest identical run $same s)" || bad "a frozen stretch of $same s"
    x86 x86sim pool status --pool "$pool" --json > /dev/null 2>&1
    released
    ;;
lease-viewer)
    ring=$(sed -n 's|^SIMFB_RING=/Volumes/SystemRoot||p' "$device/sim.env" | head -n 1)
    [[ -f $ring ]] || { echo "FAIL no frame ring: $ring"; exit 1; }
    (while :; do
        python3 -c 'import struct, sys, time; f = open(sys.argv[1], "r+b"); f.seek(48); f.write(struct.pack("<Q", int((time.time() + 5) * 1e9)))' "$ring"
        sleep 1
    done) &
    viewer=$!
    resets=$(wc -l < "$var/pool/$pool.device-a64-$phone.reset.log")
    sb0=$(springboard)
    x86 x86sim pool renew "$phone" --ttl 10 --pool "$pool" > /dev/null 2>&1 || { echo "FAIL the lease could not be cut to 10 s"; exit 1; }
    echo "a viewer on; the lease now ends in 10 s"
    for _ in {1..8}; do sleep 5; x86 x86sim pool status --pool "$pool" --json > /dev/null 2>&1; done
    note=$(jq -r --arg id "device-a64-$phone" '.members[] | select(.id == $id) | .note' "$var/pool/$pool.json")
    [[ $(member | jq -r .state) == leased ]] && (( $(wc -l < "$var/pool/$pool.device-a64-$phone.reset.log") == resets )) && [[ -n $sb0 && $(springboard) == "$sb0" ]] && ok "30 s past the lease's end, 8 pool commands later, a viewer on: not reset ($note)" || bad "the phone was reset under its viewer: $(member)"
    kill "$viewer"; wait "$viewer" 2> /dev/null
    sleep 6
    for _ in {1..30}; do x86 x86sim pool status --pool "$pool" --json > /dev/null 2>&1; [[ $(member | jq -r .state) != leased ]] && break; sleep 2; done
    [[ $(member | jq -r .state) != leased ]] && ok "the viewer gone, the lease ended: $(member)" || bad "still leased after the viewer left: $(member)"
    # (the lease ended: nothing of this script's to give back)
    sed -i "/^$phone\$/d" "$out/owned"
    released
    ;;
slow-boot)
    give "$phone" > /dev/null
    released
    x86 x86sim pool down --force --pool "$pool" > /dev/null 2>&1
    start=$(date +%s)
    take "$@" --json > "$out/take.json" &
    taker=$!
    # once a member boots (its scope noted), the watcher the boot started gives way to one of this script's (a
    # watcher with no phone running would end)
    for _ in {1..300}; do compgen -G "$var/run-a64-$pool-*/scope" > /dev/null && break; sleep 1; done
    stop_watcher
    X86SIM_IDLE_TEST_BUSY_MIN=10 x86 ctl idle watch > "$out/watcher.log" 2>&1 &
    sleep 2
    [[ -n $(mine 'x86sim ctl idle watch') ]] && ok "a watcher of this script's runs, busy floor 10 s, $(($(date +%s) - start)) s into the take" || { echo "FAIL no watcher"; exit 1; }
    # every second, each member that has a scope: frozen 0|1
    (
        while :; do
            for f in "$var"/run-a64-"$pool"-*/scope; do
                e=/sys/fs/cgroup$(cat "$f" 2> /dev/null)/cgroup.events
                [[ -r $e ]] && echo "$(date +%s) ${f%/scope} $(grep frozen "$e")"
            done
            sleep 1
        done
    ) > "$out/frozen.log" 2> /dev/null &
    sampler=$!
    wait $taker
    phone2=$(jq -er .phone "$out/take.json") || { kill $sampler; bad "the take that boots failed"; exit 1; }
    home=$(date +%s)
    ok "booted from off and taken in $((home - start)) s: $phone2 (unheld, a free member is frozen about 100 s into a boot)"
    phone=$phone2
    cg=/sys/fs/cgroup$(cat "$var/run-a64-$phone/scope")
    awk -v h="$home" -v d="run-a64-$phone" '$1 < h && index($2, d) && $NF == 1 { n++ } END { exit n > 0 }' "$out/frozen.log" &&
        ok "not frozen before its first Home ($(grep -c "run-a64-$phone " "$out/frozen.log") looks)" || bad "frozen during its boot: $(grep "run-a64-$phone .* 1$" "$out/frozen.log" | head -n 1)"
    kill $sampler
    give "$phone" > /dev/null
    released
    free_at=$(date +%s)
    for _ in {1..120}; do kernel 1 && break; sleep 2; done
    kernel 1 && ok "free at Home: frozen $(($(date +%s) - free_at)) s after it was free" || bad "free at Home and not frozen after 240 s: $(x86 ctl idle status "$phone" | tail -n 1)"
    stop_watcher
    ;;
no-reset)
    x86 x86sim pool release "$phone" --reset none --pool "$pool" > /dev/null 2>&1
    sed -i "/^$phone\$/d" "$out/owned"
    [[ $(member) == '{"state":"free","holder":null,"pid":null,"dirty":null}' ]] && ok "released without a reset, free and not dirty: $(member)" || bad "after release --reset none: $(member)"
    for i in {1..90}; do kernel 1 && break; sleep 2; done
    kernel 1 && ok "frozen as a free phone $((i * 2)) s after it: $(x86 ctl idle status "$phone" | tail -n 1)" || bad "not frozen: $(x86 ctl idle status "$phone" | tail -n 1)"
    again=$(take "$@" --json | jq -er .phone) || { echo "FAIL the take after it"; exit 1; }
    give "$again" > /dev/null
    released
    for i in {1..90}; do kernel 1 && break; sleep 2; done
    kernel 1 && ok "reset by simyard's release, frozen $((i * 2)) s after it was free" || bad "not frozen after a reset: $(member)"
    ;;
frames)
    # One recording of 8 s: the countdown it starts at and how its first frames come. $2 = 1: frozen for 30 s first.
    record() {
        local c0 h0 c1 h1 f0 frozen=0
        sleep 20
        read -r _ c0 _ _ <<< "$(last_tick)"; h0=$(date +%s.%N)
        f0=$(clock 0)
        if [[ $2 == 1 ]]; then
            x86 ctl idle freeze "$phone" > /dev/null && kernel 1 || { echo "FAIL could not freeze"; exit 1; }
            sleep 30
        else
            sleep 30
        fi
        bin/simyard record_start --phone "$phone" --path "$out/$1.mp4" > /dev/null 2>&1 || bad "$1: record_start"
        sleep 8
        bin/simyard record_stop --phone "$phone" > /dev/null 2>&1 || bad "$1: record_stop"
        sleep 2
        read -r _ c1 _ _ <<< "$(last_tick)"; h1=$(date +%s.%N)
        frozen=$(awk -v a="$(clock 0)" -v b="$f0" 'BEGIN { print (a - b) / 1e9 }')
        # the page counts down from 600, one a second by its timer
        echo "$1: countdown $((600 - c0)) -> $((600 - c1)) in $(awk -v a="$h1" -v b="$h0" 'BEGIN { printf "%.1f", a - b }') s of host time, $frozen s of them frozen"
        within "$((c1 - c0))" "$(awk -v a="$h1" -v b="$h0" -v f="$frozen" 'BEGIN { print a - b - f }')" 2 && ok "$1: the countdown ran for exactly the time the phone ran" || bad "$1: the countdown did not follow the time the phone ran"
        # Frames that differ from the one before, per second of the recording (a 40 px square crosses the page every 2 s)
        ffmpeg -hide_banner -loglevel error -i "$out/$1.mp4" -vf "fps=30,scale=300:650,format=gray" -f rawvideo - | python3 -c '
import sys
name, n = sys.argv[1], 300 * 650
data = sys.stdin.buffer.read()
frames = [data[i : i + n] for i in range(0, len(data) - n + 1, n)]
new = [sum(abs(a - b) for a, b in zip(f[::3], p[::3])) > 400 for p, f in zip(frames, frames[1:])]
first = next((i + 1 for i, x in enumerate(new) if x), None)
stall = longest = 0
for x in new[first or 0 :]:
    stall = 0 if x else stall + 1
    longest = max(longest, stall)
per_s = [sum(new[i : i + 30]) for i in range(0, min(len(new), 180), 30)]
print(f"{name}: {len(frames)} frames, first new frame at {(first or 0) / 30:.2f} s, new frames in each of the first seconds {per_s}, longest stall after it {longest / 30:.2f} s")
print(f"STATS {name} {(first or 999) / 30:.2f} {sum(per_s[:5])} {longest / 30:.2f}")
' "$1" | tee -a "$out/frames.txt"
    }
    : > "$out/frames.txt"
    open_page "?fast=1"
    record awake 0
    record thawed 1
    read -r _ _ a_first a_new a_stall <<< "$(grep '^STATS awake' "$out/frames.txt")"
    read -r _ _ t_first t_new t_stall <<< "$(grep '^STATS thawed' "$out/frames.txt")"
    (( ${a_new:-0} > 0 && ${t_new:-0} > 0 )) || { echo "FAIL a recording without a moving frame (awake: ${a_new:-none}, thawed: ${t_new:-none} new frames): nothing to compare"; exit 1; }
    awk -v a="$a_first" -v t="$t_first" 'BEGIN { exit !(t <= a + 1) }' && ok "first new frame: $t_first s into the recording (awake: $a_first s)" || bad "first new frame after a thaw: $t_first s (awake: $a_first s)"
    awk -v a="$a_new" -v t="$t_new" 'BEGIN { exit !(t >= a * 0.8) }' && ok "new frames in the first 5 s: $t_new (awake: $a_new)" || bad "new frames in the first 5 s after a thaw: $t_new (awake: $a_new)"
    awk -v a="$a_stall" -v t="$t_stall" 'BEGIN { exit !(t <= a + 0.5) }' && ok "longest stall: $t_stall s (awake: $a_stall s)" || bad "longest stall after a thaw: $t_stall s (awake: $a_stall s)"
    give "$phone" > /dev/null
    released
    ;;
*)
    echo "FAIL unknown case $case"
    exit 1
    ;;
esac
echo "== $(date +%T) done"
exit $failed

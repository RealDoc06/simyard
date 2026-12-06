#!/usr/bin/env bash
# Proves that the idle freeze (patches/0030; docs/SERVICES.md) survives a process that dies in the middle of it:
#   scripts/idle-crash-proof.sh CASE OUTPUT_DIR [simyard take arguments]
# The script takes its own phone and releases it at the end. x86Sim stops itself at a named step when
# X86SIM_IDLE_TEST_STOP is set; the script kills it there (SIGKILL) and checks what the next command finds.
#
#   watcher      The watcher is killed right after it asked the kernel to freeze a held phone showing
#                scripts/thaw-proof.html. No watcher runs afterwards. One screen read must thaw the phone.
#   taker        A free, frozen pool phone: the take that thaws it is killed after it counted the frozen time and
#                before it asked the kernel to thaw. The phone stays frozen under a lease whose holder is dead, and
#                no watcher runs.
#                DROP=1 pushes the phone's file pages out of memory first. RACE=1 then runs a take, a screen read
#                and a stop of that phone at the same moment instead of one take.
#   frames       No kill: the first frames of a recording started on a frozen phone and a running countdown,
#                against the same phone when it stayed awake.
#   stop-take    Stop runs while a take is waiting on the pool lock to commit its handover; take must fail with no
#                lease left, and idle hold on the stopped phone must fail without printing ready (findings 1 & 2).
#   expired-hold A lease with a live idle hold expires while a watcher runs: the watcher must not reap or reset it,
#                and a second watcher cannot run beside the first (findings 4 & 6).
#   paused-thaw  A thaw paused (SIGSTOP) for 6 s after its first clock write and resumed must count the full frozen
#                time (finding 5).
#   stale-take   A take whose thaw times out after its member was released and leased to someone else must not
#                restart or touch the new holder's phone (finding 3).
#
# Checked for watcher and taker: the kernel froze the phone and it used no CPU, the next command brings back
# accessibility (a screen read) and input (a tap), the frozen time x86Sim counted is the time the kernel held the
# phone frozen, and no lease is left behind. Exits 1 when a check failed.
set -uo pipefail
case=${1:?Usage: idle-crash-proof.sh watcher|taker|frames|stop-take|expired-hold|paused-thaw|stale-take OUTPUT_DIR [take arguments]}
out=$(realpath -m "${2:?}")
shift 2
cd "$(dirname "$0")/.."
mkdir -p "$out/www"
port=${THAW_PROOF_PORT:-18765}
x86() {
    node --input-type=module -e 'import {run} from "./src/x86sim.ts";process.stdout.write(await run(process.argv[1],process.argv.slice(2)))' -- "$@"
}
failed=0
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; failed=1; }
mono() { python3 -c 'import time; print(time.monotonic_ns())'; }
within() { awk -v a="$1" -v b="$2" -v d="$3" 'BEGIN { exit !((a - b < d) && (b - a < d)) }'; }
# The pid of an x86Sim process (command line matching $1) that stopped itself, waited for up to $2 seconds
stopped() {
    local pid
    for _ in $(seq 1 $(($2 * 5))); do
        for pid in $(pgrep -f -- "$1"); do
            [[ $(sed 's/.*) //' "/proc/$pid/stat" 2> /dev/null | cut -d ' ' -f 1) == T ]] && { echo "$pid"; return 0; }
        done
        sleep 0.2
    done
    return 1
}

phone=$(bin/simyard take "$@" --json | jq -er .phone) || { echo "FAIL no phone to take"; exit 1; }
pool=${phone%-*}
device=$(x86 aot sim status --json | jq -er --arg p "$phone" '.[] | select(.name == $p) | .path')
var=$(dirname "$device")
cg=/sys/fs/cgroup$(cat "$var/run-a64-$phone/scope")
log=$out/server.log
cp scripts/thaw-proof.html "$out/www/"
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$out/www" > "$log" 2>&1 &
server=$!
trap 'kill $server 2> /dev/null' EXIT

kernel() { grep -qx "frozen $1" "$cg/cgroup.events"; }
cpu() { awk '/usage_usec/ { print $2 }' "$cg/cpu.stat"; }
clock() { od -A n -t u8 -j "$1" -N 8 "$device/.idle.clock" | tr -d ' '; }
ticks() { grep -c 'GET /tick.txt' "$log"; }
last_tick() { grep 'GET /tick.txt' "$log" | tail -n 1 | sed -E 's/.*wall=([0-9.]+)&n=([0-9]+)&up=([0-9.]+)&anim=([0-9.]+).*/\1 \2 \3 \4/'; }
member() { jq -c '.members[] | {state, holder: .lease.holder, pid: .lease.holder_pid, unreset}' "$var/pool/$pool.json"; }
springboard() {
    for pid in $(cat "$cg/cgroup.procs"); do
        if grep -qa 'SpringBoard.app/SpringBoard' "/proc/$pid/cmdline" 2> /dev/null; then echo "$pid"; return; fi
    done
}
# Notes the moment the kernel lets the phone run again (monotonic ns), in the background
note_thaw() {
    rm -f "$out/thawed-at"
    (until kernel 0; do sleep 0.02; done; mono > "$out/thawed-at") &
}
# The frozen time x86Sim counted since $1 against the time from $2 (monotonic ns, the freeze) to the thaw
counted() {
    local got want
    got=$(awk -v a="$(clock 0)" -v b="$1" 'BEGIN { print (a - b) / 1e9 }')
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
    head -n 1 <<< "$screen" | grep -q 'front com.apple.Preferences$' && ok "input answers: a tap on Settings opened it" || bad "a tap on Settings did not open it: $(head -n 1 <<< "$screen")"
    bin/simyard terminate --phone "$1" --bundle com.apple.Preferences > /dev/null 2>&1
}
# After the release: the phone is free in its pool, reset, with no lease
released() {
    for _ in {1..150}; do
        # (any pool command settles a finished reset; so does the watcher)
        x86 x86sim pool status --pool "$pool" --json > /dev/null 2>&1
        [[ $(member) == '{"state":"free","holder":null,"pid":null,"unreset":null}' ]] && break
        sleep 2
    done
    [[ $(member) == '{"state":"free","holder":null,"pid":null,"unreset":null}' ]] && ok "no lease left: the phone is free and reset" || bad "pool member after the release: $(member)"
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
    systemctl --user stop 'x86sim-idle-*.scope' 2> /dev/null
    X86SIM_IDLE_TEST_STOP=freeze-asked x86 ctl idle watch > "$out/watcher.log" 2>&1 &
    pid=$(stopped 'x86sim-ctl idle watch' 400) || { echo "FAIL the watcher asked for no freeze: $(tail -n 2 "$out/watcher.log")"; exit 1; }
    f0=$(clock 0); since=$(clock 8)
    kill -KILL "$pid"
    echo "watcher (pid $pid) killed right after its freeze request"
    sleep 2
    kernel 1 && ok "the kernel froze the phone all the same" || bad "the phone is not frozen: $(cat "$cg/cgroup.events" | tr '\n' ' ')"
    (( since > 0 )) && ok "the freeze is open in the clock's record" || bad "the clock's record does not know of the freeze"
    pgrep -f 'x86sim-ctl idle watch' > /dev/null && bad "a watcher runs" || ok "no watcher runs"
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
    [[ $(springboard) == "$sb0" ]] && ok "SpringBoard is the same process" || bad "SpringBoard restarted (pid $sb0 -> $(springboard))"
    reloads=$(grep -c 'GET /thaw-proof.html' "$log")
    ref=$(grep -o '@e[0-9]* button "refresh"' "$out/screen.txt" | cut -d ' ' -f 1)
    bin/simyard tap --phone "$phone" --ref "$ref" > /dev/null 2>&1
    sleep 3
    (( $(grep -c 'GET /thaw-proof.html' "$log") > reloads )) && ok "input answers: a tap reloaded the page" || bad "tap"
    [[ $(member | jq -r .state) == leased ]] && ok "the lease is its holder's: $(member)" || bad "lease: $(member)"
    unset X86SIM_IDLE_FREEZE
    bin/simyard release --phone "$phone" > /dev/null
    released
    ;;
taker)
    # Settled first: a phone still starting up is not frozen
    for _ in {1..16}; do a=$(cpu); sleep 30; (( ($(cpu) - a) / 300000 < 25 )) && break; done
    sb0=$(springboard)
    bin/simyard release --phone "$phone" > /dev/null
    for _ in {1..150}; do sleep 2; kernel 1 && break; done
    kernel 1 || { echo "FAIL the free phone was not frozen: $(member)"; exit 1; }
    sleep 3
    # No watcher from here on: it would have the pool reset a phone whose holder died within 10 s, and this is
    # about what the next command finds
    systemctl --user stop 'x86sim-idle-*.scope' 2> /dev/null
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
        timed take bin/simyard take "$@" --json &
        timed screen x86 x86sim --phone "$phone" snapshot &
        timed stop x86 x86sim stop "$phone" &
        # (the three, not the page server or the thaw's note)
        for job in $(jobs -p | tail -n 3); do
            wait "$job"
        done
        [[ -s $out/thawed-at ]] && counted "$f0" "$since" || echo "(the stop took the phone down frozen: no thaw to count)"
        jq -e .phone "$out/race-take.txt" > /dev/null 2>&1 && bin/simyard release --phone "$(jq -r .phone "$out/race-take.txt")" > /dev/null 2>&1
        released
        # Whoever won, the next take must hand out a phone that answers
        start=$(date +%s)
        phone2=$(bin/simyard take "$@" --json | jq -er .phone) && ok "the next take: $phone2 in $(($(date +%s) - start)) s" || bad "the next take failed"
    else
        start=$(date +%s%N)
        phone2=$(bin/simyard take "$@" --json | jq -er .phone) && ok "the next take: $phone2 in $((($(date +%s%N) - start) / 1000000)) ms" || bad "the next take failed"
        counted "$f0" "$since"
        [[ $(springboard) == "$sb0" ]] && ok "SpringBoard is the same process" || bad "SpringBoard restarted (pid $sb0 -> $(springboard))"
    fi
    [[ -n ${phone2:-} ]] && answers "$phone2"
    bin/simyard release --phone "${phone2:-$phone}" > /dev/null 2>&1
    released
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
    awk -v a="$a_first" -v t="$t_first" 'BEGIN { exit !(t <= a + 1) }' && ok "first new frame: $t_first s into the recording (awake: $a_first s)" || bad "first new frame after a thaw: $t_first s (awake: $a_first s)"
    awk -v a="$a_new" -v t="$t_new" 'BEGIN { exit !(t >= a * 0.8) }' && ok "new frames in the first 5 s: $t_new (awake: $a_new)" || bad "new frames in the first 5 s after a thaw: $t_new (awake: $a_new)"
    awk -v a="$a_stall" -v t="$t_stall" 'BEGIN { exit !(t <= a + 0.5) }' && ok "longest stall: $t_stall s (awake: $a_stall s)" || bad "longest stall after a thaw: $t_stall s (awake: $a_stall s)"
    bin/simyard release --phone "$phone" > /dev/null
    released
    ;;
stop-take)
    # Findings 1 & 2: stop during a pending take handover, then hold on the stopped phone.
    bin/simyard release --phone "$phone" > /dev/null
    released
    systemctl --user stop 'x86sim-idle-*.scope' 2> /dev/null
    for _ in {1..30}; do x86 ctl idle freeze "$phone" > /dev/null 2>&1 && kernel 1 && break; sleep 2; done
    kernel 1 && ok "kernel reported frozen 1 before take" || { bad "could not freeze $phone"; exit 1; }
    python3 - "$pool" "$phone" "$var" "$out" << 'PY' || failed=1
import fcntl, json, os, signal, subprocess as sp, sys, time
from pathlib import Path

pool, phone, var, out = sys.argv[1], sys.argv[2], Path(sys.argv[3]), Path(sys.argv[4])
manifest = var / 'pool' / f'{pool}.json'
lock_path = var / 'pool' / f'{pool}.lock'
state = var / f'run-a64-{phone}'
device_name = f'device-a64-{phone}'
failed = 0

def ok(m): print(f'PASS {m}', flush=True)
def bad(m):
    global failed
    failed = 1
    print(f'FAIL {m}', flush=True)

def x86(*args, env_extra=None, timeout=120):
    e = dict(os.environ, **(env_extra or {}))
    return sp.run(
        ['node', '--input-type=module', '-e',
         'import {resolveToolCommand} from "./src/x86sim.ts"; import {spawnSync} from "node:child_process";'
         'const [t,...a]=process.argv.slice(1); const c=resolveToolCommand(t,a);'
         'const r=spawnSync(c.command,c.args,{env:c.env,stdio:"inherit"}); process.exit(r.status??1);',
         *args],
        env=e, capture_output=True, text=True, timeout=timeout,
    )

def member():
    return json.loads(manifest.read_text())['members'][device_name]

def is_frozen():
    cg = Path('/sys/fs/cgroup' + (state / 'scope').read_text().strip())
    return 'frozen 1' in (cg / 'cgroup.events').read_text().splitlines()

def proc_state(p):
    return Path(f'/proc/{p}/stat').read_text().rsplit(')', 1)[1].split()[0]

def wait_for(fn, secs, step=0.1):
    end = time.monotonic() + secs
    while time.monotonic() < end:
        try:
            v = fn()
            if v: return v
        except (FileNotFoundError, ProcessLookupError, ValueError):
            pass
        time.sleep(step)
    raise RuntimeError(f'timeout waiting for {fn.__name__}')

take = sp.Popen(
    ['node', '--input-type=module', '-e',
     'import {resolveToolCommand} from "./src/x86sim.ts"; import {spawnSync} from "node:child_process";'
     'const [t,...a]=process.argv.slice(1); const c=resolveToolCommand(t,a);'
     'const r=spawnSync(c.command,c.args,{env:c.env,stdio:"inherit"}); process.exit(r.status??1);',
     'x86sim', 'pool', 'take', '--pool', pool, '--holder', 'simyard:proof-stop-take', '--wait', '0', '--json'],
    env=dict(os.environ, X86SIM_IDLE_TEST_STOP='thaw-counted'),
    stdout=sp.PIPE, stderr=sp.PIPE, text=True,
)
pid = None
try:
    def stopped_take():
        l = member().get('lease') or {}
        p = l.get('holder_pid')
        if p and l.get('holder') == 'simyard:proof-stop-take' and proc_state(p) == 'T':
            return p
    pid = wait_for(stopped_take, 60)
    with lock_path.open('rb') as lf:
        fcntl.flock(lf, fcntl.LOCK_EX)
        os.kill(pid, signal.SIGCONT)
        wait_for(lambda: not is_frozen(), 20)
        def blocked_on_lock():
            w = Path(f'/proc/{pid}/wchan').read_text().strip()
            return w if 'lock' in w else False
        w = wait_for(blocked_on_lock, 35)
        ok(f'take reached handover while pool lock was held ({w})')
        t0 = time.monotonic()
        stop = x86('x86sim', 'stop', phone, timeout=100)
        def is_off():
            r = x86('aot', 'sim', 'status', '--json')
            row = next(x for x in json.loads(r.stdout) if x['name'] == phone)
            return row['state'] == 'off'
        wait_for(is_off, 35, 0.5)
        if stop.returncode == 0:
            ok(f'stop left device off in {time.monotonic() - t0:.2f}s')
        else:
            bad(f'stop failed exit={stop.returncode}: {stop.stdout or stop.stderr}')
    so, se = take.communicate(timeout=20)
    if take.returncode != 0:
        ok(f'take after stop failed (exit={take.returncode}): {(se or so).strip().splitlines()[-1]}')
    else:
        bad(f'take after stop succeeded (exit=0): {so.strip()}')
    m = member()
    if m.get('lease') is None and m.get('state') == 'free':
        ok('no lease left after aborted handover')
    else:
        bad(f'unexpected member after aborted handover: {m}')
    hold = x86('ctl', 'idle', 'hold', phone, timeout=30)
    if hold.returncode != 0 and 'ready' not in hold.stdout:
        ok(f'hold on stopped phone failed without ready (exit={hold.returncode}): {(hold.stderr or hold.stdout).strip()}')
    else:
        bad(f'hold on stopped phone exit={hold.returncode} stdout={hold.stdout!r} stderr={hold.stderr!r}')
finally:
    if take.poll() is None and pid is not None:
        try:
            os.kill(pid, signal.SIGCONT)
            take.communicate(timeout=15)
        except Exception:
            pass
sys.exit(failed)
PY
    ;;
expired-hold)
    # Findings 4 & 6: expired lease with live hold is never reaped by watcher, and only one watcher runs per home.
    bin/simyard release --phone "$phone" > /dev/null
    released
    # Ensure a watcher is started by taking and releasing once (or check running watcher)
    python3 - "$pool" "$phone" "$var" "$cg" << 'PY' || failed=1
import json, os, signal, subprocess as sp, sys, time
from pathlib import Path

pool, phone, var, cg = sys.argv[1], sys.argv[2], Path(sys.argv[3]), Path(sys.argv[4])
manifest = var / 'pool' / f'{pool}.json'
device_name = f'device-a64-{phone}'
failed = 0

def ok(m): print(f'PASS {m}', flush=True)
def bad(m):
    global failed
    failed = 1
    print(f'FAIL {m}', flush=True)

def x86_cmd(*args):
    return [
        'node', '--input-type=module', '-e',
        'import {resolveToolCommand} from "./src/x86sim.ts"; import {spawnSync} from "node:child_process";'
        'const [t,...a]=process.argv.slice(1); const c=resolveToolCommand(t,a);'
        'const r=spawnSync(c.command,c.args,{env:c.env,stdio:"inherit"}); process.exit(r.status??1);',
        *args,
    ]

def watchers():
    out = []
    for p in Path('/proc').iterdir():
        if not p.name.isdigit(): continue
        try:
            cmd = (p / 'cmdline').read_bytes().split(b'\x00')
            if cmd and cmd[0].endswith(b'/x86sim-ctl') and cmd[1:-1] == [b'idle', b'watch']:
                out.append(int(p.name))
        except Exception:
            pass
    return out

def member():
    return json.loads(manifest.read_text())['members'][device_name]

# Take phone with 3 s TTL (also ensures watcher is spawned if not running)
t = sp.run(x86_cmd('x86sim', 'pool', 'take', '--pool', pool, '--holder', 'simyard:proof-expiry', '--pid', str(os.getpid()), '--ttl', '3', '--wait', '0', '--json'), capture_output=True, text=True, timeout=60)
if t.returncode != 0:
    bad(f'take with 3s ttl failed: {t.stderr or t.stdout}')
    sys.exit(1)

# Wait briefly for watcher to appear, then test single-watcher lock (finding 6)
time.sleep(1.5)
w1 = watchers()
if len(w1) == 1:
    ok(f'one watcher running: {w1}')
else:
    bad(f'expected 1 watcher, found {w1}')

extra = sp.run(x86_cmd('ctl', 'idle', 'watch'), capture_output=True, text=True, timeout=15)
w2 = watchers()
if extra.returncode == 0 and w2 == w1:
    ok(f'second watcher exited immediately under home lock; still 1 watcher: {w2}')
else:
    bad(f'second watcher exit={extra.returncode}, watchers={w2}')

# Hold phone awake past TTL expiry (finding 4)
hold = sp.Popen(x86_cmd('ctl', 'idle', 'hold', phone), stdin=sp.PIPE, stdout=sp.PIPE, stderr=sp.PIPE, text=True)
try:
    line = hold.stdout.readline().strip()
    if line != 'ready':
        bad(f'idle hold did not say ready: {line!r} {hold.stderr.read()}')
        sys.exit(1)
    ok('idle hold printed ready')
    time.sleep(25)
    m = member()
    frozen = 'frozen 1' in (cg / 'cgroup.events').read_text().splitlines()
    alive = hold.poll() is None
    if alive and not frozen and m.get('state') == 'leased' and (m.get('lease') or {}).get('holder') == 'simyard:proof-expiry':
        ok('after 25 s past 3 s TTL, watcher did not reap or reset phone with live hold')
    else:
        bad(f'unexpected state after 25 s: hold_alive={alive} frozen={frozen} member={m}')
finally:
    if hold.stdin:
        hold.stdin.close()
    hold.wait(timeout=15)
    sp.run(x86_cmd('x86sim', 'pool', 'release', phone, '--pool', pool), capture_output=True, text=True, timeout=60)
sys.exit(failed)
PY
    released
    ;;
paused-thaw)
    # Finding 5: pausing a thaw for 6 s after its first clock write and resuming counts the full frozen time.
    bin/simyard release --phone "$phone" > /dev/null
    released
    systemctl --user stop 'x86sim-idle-*.scope' 2> /dev/null
    for _ in {1..30}; do x86 ctl idle freeze "$phone" > /dev/null 2>&1 && kernel 1 && break; sleep 2; done
    kernel 1 && ok "kernel reported frozen 1" || { bad "could not freeze $phone"; exit 1; }
    f0=$(clock 0); since=$(clock 8)
    X86SIM_IDLE_TEST_STOP=thaw-counted x86 ctl idle thaw "$phone" > "$out/thaw.log" 2>&1 &
    thaw_job=$!
    pid=$(stopped 'x86sim-ctl idle thaw' 60) || { bad "idle thaw did not stop at thaw-counted: $(cat "$out/thaw.log")"; exit 1; }
    kernel 1 && ok "kernel stayed frozen at thaw-counted for PID $pid" || bad "phone thawed early"
    sleep 6
    note_thaw
    kill -CONT "$pid"
    wait "$thaw_job"
    rc=$?
    out_txt=$(cat "$out/thaw.log" | tr '\n' ' ')
    (( rc == 0 )) && grep -q 'thawed' "$out/thaw.log" && ok "paused thaw completed: $out_txt" || bad "paused thaw exit=$rc: $out_txt"
    sleep 0.2
    counted "$f0" "$since"
    ;;
stale-take)
    # Finding 3: a timed-out take whose member was released and leased to another holder must not restart it.
    bin/simyard release --phone "$phone" > /dev/null
    released
    systemctl --user stop 'x86sim-idle-*.scope' 2> /dev/null
    for _ in {1..30}; do x86 ctl idle freeze "$phone" > /dev/null 2>&1 && kernel 1 && break; sleep 2; done
    kernel 1 && ok "kernel reported frozen 1" || { bad "could not freeze $phone"; exit 1; }
    sb0=$(springboard)
    [[ -n $sb0 ]] || { bad "could not find SpringBoard pid"; exit 1; }
    python3 - "$pool" "$phone" "$var" "$cg" "$sb0" << 'PY' || failed=1
import json, os, signal, subprocess as sp, sys, time
from pathlib import Path

pool, phone, var, cg, sb0 = sys.argv[1], sys.argv[2], Path(sys.argv[3]), Path(sys.argv[4]), int(sys.argv[5])
manifest = var / 'pool' / f'{pool}.json'
state = var / f'run-a64-{phone}'
device_name = f'device-a64-{phone}'
failed = 0

def ok(m): print(f'PASS {m}', flush=True)
def bad(m):
    global failed
    failed = 1
    print(f'FAIL {m}', flush=True)

def x86_cmd(*args):
    return [
        'node', '--input-type=module', '-e',
        'import {resolveToolCommand} from "./src/x86sim.ts"; import {spawnSync} from "node:child_process";'
        'const [t,...a]=process.argv.slice(1); const c=resolveToolCommand(t,a);'
        'const r=spawnSync(c.command,c.args,{env:c.env,stdio:"inherit"}); process.exit(r.status??1);',
        *args,
    ]

def member():
    return json.loads(manifest.read_text())['members'][device_name]

def is_frozen():
    return 'frozen 1' in (cg / 'cgroup.events').read_text().splitlines()

def sb_pid():
    for pid in (cg / 'cgroup.procs').read_text().splitlines():
        try:
            if b'SpringBoard.app/SpringBoard' in Path(f'/proc/{pid}/cmdline').read_bytes().split(b'\x00')[0]:
                return int(pid)
        except Exception:
            pass
    return None

def wait_for(fn, secs, step=0.1):
    end = time.monotonic() + secs
    while time.monotonic() < end:
        try:
            v = fn()
            if v: return v
        except Exception:
            pass
        time.sleep(step)
    raise RuntimeError(f'timeout waiting for {fn.__name__}')

take1 = None
take1_pid = None
try:
    # Pause SpringBoard so take1 enters await_answer after thawing
    os.kill(sb0, signal.SIGSTOP)
    take1 = sp.Popen(
        x86_cmd('x86sim', 'pool', 'take', '--pool', pool, '--holder', 'simyard:proof-stale-1', '--wait', '0', '--json'),
        stdout=sp.PIPE, stderr=sp.PIPE, text=True,
    )
    def pending_thawed():
        l = member().get('lease') or {}
        if l.get('holder') == 'simyard:proof-stale-1' and l.get('holder_pid') and not is_frozen():
            return int(l['holder_pid'])
    take1_pid = wait_for(pending_thawed, 30)
    # Pause take1 while inside await_answer, resume SpringBoard, hand phone to holder 2
    os.kill(take1_pid, signal.SIGSTOP)
    os.kill(sb0, signal.SIGCONT)
    ok(f'paused take1 (pid {take1_pid}) after thaw with pending lease')
    rel = sp.run(x86_cmd('x86sim', 'pool', 'release', phone, '--reset', 'none', '--pool', pool), capture_output=True, text=True, timeout=30)
    if rel.returncode != 0:
        raise RuntimeError(f'release failed: {rel.stderr or rel.stdout}')
    t2 = sp.run(x86_cmd('x86sim', 'pool', 'take', '--pool', pool, '--holder', 'simyard:proof-stale-2', '--wait', '0', '--json'), capture_output=True, text=True, timeout=60)
    if t2.returncode != 0:
        raise RuntimeError(f'take2 failed: {t2.stderr or t2.stdout}')
    ok('holder 2 leased the phone cleanly')
    # Wait until idle.thawed is >31 s old so take1 immediately times out in await_answer
    thawed_file = state / 'idle.thawed'
    while time.time() - thawed_file.stat().st_mtime < 31.5:
        time.sleep(0.5)
    os.kill(sb0, signal.SIGSTOP)
    os.kill(take1_pid, signal.SIGCONT)
    so, se = take1.communicate(timeout=30)
    os.kill(sb0, signal.SIGCONT)
    if take1.returncode != 0:
        ok(f'stale take1 failed cleanly (exit={take1.returncode}): {(se or so).strip().splitlines()[-1]}')
    else:
        bad(f'stale take1 unexpectedly succeeded: {so.strip()}')
    m = member()
    if m.get('state') == 'leased' and (m.get('lease') or {}).get('holder') == 'simyard:proof-stale-2':
        ok('holder 2 lease is intact (not restarted or cleared)')
    else:
        bad(f'holder 2 lease was disrupted: {m}')
    if sb_pid() == sb0:
        ok('SpringBoard is the same process (no restart queued)')
    else:
        bad(f'SpringBoard changed: {sb0} -> {sb_pid()}')
finally:
    try: os.kill(sb0, signal.SIGCONT)
    except Exception: pass
    time.sleep(1)
    if take1 and take1.poll() is None and take1_pid:
        try:
            os.kill(take1_pid, signal.SIGCONT)
            take1.communicate(timeout=15)
        except Exception:
            pass
    sp.run(x86_cmd('x86sim', 'pool', 'release', phone, '--pool', pool), capture_output=True, text=True, timeout=60)
sys.exit(failed)
PY
    released
    ;;
*)
    echo "FAIL unknown case $case"
    exit 1
    ;;
esac
echo "== $(date +%T) done"
exit $failed

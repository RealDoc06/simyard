#!/usr/bin/env bash
# Proves that a phone frozen as unused (patches/0030, 0031; docs/SERVICES.md) comes back right:
#   scripts/thaw-proof.sh PHONE MINUTES OUTPUT_DIR
# PHONE is a leased phone (simyard take). Safari shows scripts/thaw-proof.html, which reports the guest's wall
# clock, a 1 s timer's count, its uptime clock (performance.now) and the position of a CSS animation to a local
# server every second. The phone is frozen for MINUTES and its file pages are pushed out of memory meanwhile, as a
# host short of memory would (EVICT=0 leaves them; PARK=1 parks the phone instead: its memory goes to swap,
# patches/0034). Then one screen read thaws it. Checked: no CPU and no tick
# while frozen, status commands leave it frozen, SpringBoard is the same process afterwards, uptime and the
# animation went on from where they stopped, the wall clock is right, the timer runs at 1/s, the screenshot shows
# the page it was frozen on, a tap works, Settings launches and example.com loads. Exits 1 when a check failed.
set -uo pipefail
phone=${1:?Usage: thaw-proof.sh PHONE MINUTES OUTPUT_DIR}
minutes=${2:?}
out=$(realpath -m "${3:?}")
cd "$(dirname "$0")/.."
mkdir -p "$out"
port=${THAW_PROOF_PORT:-18765}
x86() {
    node --input-type=module -e 'import {run} from "./src/x86sim.ts";process.stdout.write(await run(process.argv[1],process.argv.slice(2)))' -- "$@"
}
device=$(x86 aot sim status --json | jq -er --arg p "$phone" '.[] | select(.name == $p) | .path')
cg=/sys/fs/cgroup$(cat "$(dirname "$device")/run-a64-$phone/scope")
log=$out/server.log
mkdir -p "$out/www"
cp scripts/thaw-proof.html "$out/www/"
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$out/www" > "$log" 2>&1 &
server=$!
trap 'kill $server 2> /dev/null' EXIT
sleep 1
kill -0 $server 2> /dev/null || { echo "Port $port is taken (THAW_PROOF_PORT picks another): $(tail -n 1 "$log")" >&2; exit 1; }

failed=0
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; failed=1; }
cpu() { awk '/usage_usec/ { print $2 }' "$cg/cpu.stat"; }
ticks() { grep -c 'GET /tick.txt' "$log"; }
last_tick() { grep 'GET /tick.txt' "$log" | tail -n 1 | sed -E 's/.*wall=([0-9.]+)&n=([0-9]+)&up=([0-9.]+)&anim=([0-9.]+).*/\1 \2 \3 \4/'; }
frozen_ns() { od -A n -t u8 -N 8 "$device/.idle.clock" | tr -d ' '; }
file_mb() { awk '$1 == "file" { print int($2 / 1048576) }' "$cg/memory.stat"; }
springboard() {
    for pid in $(cat "$cg/cgroup.procs"); do
        if grep -qa 'SpringBoard.app/SpringBoard' "/proc/$pid/cmdline" 2> /dev/null; then echo "$pid"; return; fi
    done
}
within() { awk -v a="$1" -v b="$2" -v d="$3" 'BEGIN { exit !((a - b < d) && (b - a < d)) }'; }

echo "== $(date +%T) $phone frozen for $minutes min"
bin/simyard terminate --phone "$phone" --bundle com.apple.Preferences > /dev/null 2>&1
bin/simyard open_url --phone "$phone" --url "http://127.0.0.1:$port/thaw-proof.html" > /dev/null 2>&1
# (up to 5 minutes: on a busy host the page's first tick can take that long)
for _ in {1..100}; do
    seen=$(ticks)
    sleep 3
    (( $(ticks) - seen >= 2 )) && break
done
(( $(ticks) - seen >= 2 )) || { echo "FAIL the page does not tick"; exit 1; }
sleep 5
rm -f "$out/before.png" "$out/after.png"
bin/simyard screenshot --phone "$phone" --path "$out/before.png" > /dev/null 2>&1 || { echo "FAIL no screenshot before the freeze"; exit 1; }
read -r wall0 _ up0 anim0 <<< "$(last_tick)"
sb0=$(springboard)
# past the screenshot's frame request: a frozen phone whose frames are wanted is thawed
sleep 4
# (the kernel's word, cgroup.events, not the request in cgroup.freeze)
kernel_frozen() { grep -qx 'frozen 1' "$cg/cgroup.events"; }
x86 ctl idle freeze "$phone" | tail -n 1 || { echo "FAIL the freeze command failed"; exit 1; }
kernel_frozen || { echo "FAIL the kernel did not freeze it: $(tr '\n' ' ' < "$cg/cgroup.events")"; exit 1; }
f0=$(frozen_ns); cpu0=$(cpu); ticks0=$(ticks); t0=$(date +%s)
if [[ ${PARK:-0} == 1 ]]; then
    before=$(($(cat "$cg/memory.current") / 1048576))
    x86 ctl idle park "$phone" | tail -n 1
    swapped=$(($(cat "$cg/memory.swap.current") / 1048576))
    (( swapped > 0 )) && ok "parked: $swapped MB in swap, memory held $before MB -> $(($(cat "$cg/memory.current") / 1048576)) MB" || bad "nothing went to swap: the thaw below proves nothing about a parked phone"
elif [[ ${EVICT:-1} == 1 ]]; then
    before=$(file_mb)
    echo 2G > "$cg/memory.reclaim" 2> /dev/null
    after=$(file_mb)
    (( after < before )) && ok "file pages pushed out while frozen: $before MB -> $after MB" || bad "no file page was pushed out ($before MB -> $after MB): the thaw below proves nothing about dropped pages"
fi
sleep $((minutes * 30))
bin/simyard ls > /dev/null 2>&1
x86 aot sim status --json > /dev/null
kernel_frozen && ok "status commands left it frozen" || bad "a status command thawed it"
sleep $((minutes * 30))
(( $(cpu) == cpu0 )) && ok "0 usec of CPU in $(($(date +%s) - t0)) s frozen" || bad "CPU while frozen: $(($(cpu) - cpu0)) usec"
(( $(ticks) == ticks0 )) && ok "no timer tick while frozen" || bad "$(($(ticks) - ticks0)) ticks while frozen"

start=$(date +%s%N)
ticks1=$(ticks)
bin/simyard screen --phone "$phone" > "$out/screen.txt" 2>&1 || bad "the screen read that thaws it: $(head -n 1 "$out/screen.txt")"
echo "first screen read after the thaw: $((($(date +%s%N) - start) / 1000000)) ms"
sleep 6
# (from the thaw on: missed ticks replayed would show here, before the rate below settles)
since_thaw=$(awk -v a="$(date +%s%N)" -v b="$start" 'BEGIN { print (a - b) / 1e9 }')
r=$(($(ticks) - ticks1))
awk -v r="$r" -v t="$since_thaw" 'BEGIN { exit !(r <= t + 2) }' && ok "no missed tick replayed ($r ticks in the $since_thaw s after the thaw)" || bad "$r ticks in the $since_thaw s after the thaw: missed ticks replayed"
read -r wall1 _ up1 anim1 <<< "$(last_tick)"
frozen=$(awk -v a="$(frozen_ns)" -v b="$f0" 'BEGIN { print (a - b) / 1e9 }')
ran=$(awk -v a="$wall1" -v b="$wall0" -v f="$frozen" 'BEGIN { print a - b - f }')
echo "frozen $frozen s by the launcher's clock; the phone ran $ran s between the two readings"
within "$(awk -v a="$up1" -v b="$up0" 'BEGIN { print a - b }')" "$ran" 3 && ok "uptime went on from where it stopped ($up0 -> $up1 s)" || bad "uptime $up0 -> $up1 s"
within "$(awk -v a="$anim1" -v b="$anim0" 'BEGIN { print a - b }')" "$ran" 3 && ok "the animation went on from where it stopped ($anim0 -> $anim1 s)" || bad "animation $anim0 -> $anim1 s"
within "$wall1" "$(date +%s.%N)" 3 && ok "wall clock is right" || bad "guest wall clock $wall1, host $(date +%s)"
seen=$(ticks); sleep 10
n=$(($(ticks) - seen))
(( n >= 8 && n <= 12 )) && ok "timer runs at 1/s ($n ticks in 10 s)" || bad "timer: $n ticks in 10 s"
[[ -n $sb0 && $(springboard) == "$sb0" ]] && ok "SpringBoard is the same process" || bad "SpringBoard restarted or not seen (pid ${sb0:-none} -> $(springboard))"
bin/simyard screenshot --phone "$phone" --path "$out/after.png" > /dev/null 2>&1 || bad "no screenshot after the thaw"
ssim=$(ffmpeg -hide_banner -i "$out/before.png" -i "$out/after.png" -lavfi ssim -f null - 2>&1 | sed -n 's/.*All:\([0-9.]*\).*/\1/p')
within "${ssim:-0}" 1 0.03 && ok "screenshot shows the page it was frozen on (SSIM $ssim; the text lines differ)" || bad "screenshot SSIM ${ssim:-none}"
reloads=$(grep -c 'GET /thaw-proof.html' "$log")
ref=$(bin/simyard screen --phone "$phone" | grep -o '@e[0-9]* button "refresh"' | cut -d ' ' -f 1)
start=$(date +%s%N)
bin/simyard tap --phone "$phone" --ref "$ref" > /dev/null 2>&1
echo "tap round trip: $((($(date +%s%N) - start) / 1000000)) ms"
sleep 3
(( $(grep -c 'GET /thaw-proof.html' "$log") > reloads )) && ok "a tap reloaded the page" || bad "tap"
bin/simyard launch --phone "$phone" --bundle com.apple.Preferences > "$out/launch.txt" 2>&1
for _ in {1..10}; do
    head -n 1 "$out/launch.txt" | grep -q 'front com.apple.Preferences$' && break
    sleep 3
    bin/simyard screen --phone "$phone" > "$out/launch.txt" 2>&1
done
head -n 1 "$out/launch.txt" | grep -q 'front com.apple.Preferences$' && ok "Settings launched" || bad "Settings launch"
bin/simyard open_url --phone "$phone" --url https://example.com > "$out/web.txt" 2>&1
for _ in {1..12}; do
    grep -q 'Example Domain' "$out/web.txt" && break
    sleep 5
    bin/simyard screen --phone "$phone" > "$out/web.txt" 2>&1
done
grep -q 'Example Domain' "$out/web.txt" && ok "example.com loaded" || bad "example.com did not load"
bin/simyard terminate --phone "$phone" --bundle com.apple.Preferences > /dev/null 2>&1
echo "== $(date +%T) done"
exit $failed

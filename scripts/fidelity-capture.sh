#!/usr/bin/env bash
# Captures the fidelity scenario from a simyard phone, in the state scripts/ci/reference.sh leaves Apple's phone:
#   scripts/fidelity-capture.sh OUTPUT_DIR [DEVICE]
# Without DEVICE it takes an iPhone 17 Pro on iOS 27.2 from the pool (simyard's default output) and releases it
# afterwards. With DEVICE it uses that running x86Sim device, for example one with more features turned on
# (docs/FIDELITY.md). Compare with: node scripts/fidelity-compare.ts REFERENCE_DIR OUTPUT_DIR
set -euo pipefail
out=$(realpath -m "${1:?Usage: fidelity-capture.sh OUTPUT_DIR [DEVICE]}")
cd "$(dirname "$0")/.."
if [[ -n "${2:-}" ]]; then
    phone=$2
else
    phone=$(bin/simyard take --model 'iPhone 17 Pro' --runtime 27.2 --json | jq -er .phone)
    trap 'bin/simyard release --phone "$phone"' EXIT
fi
# x86Sim's tools (x86sim, aot) through simyard's pinned AppImage environment; native runs x86sim on this device.
x86() {
    node --input-type=module -e 'import {run} from "./src/x86sim.ts";process.stdout.write(await run(process.argv[1],process.argv.slice(2)))' -- "$@"
}
native() { x86 x86sim --phone "$phone" "$@"; }
# The accessibility screen. Retried: a busy process on screen (the wallpaper's poster renderer on a phone with
# the live wallpaper) can miss x86Sim's 6 s answer window.
screen() {
    for attempt in {1..10}; do
        native snapshot 2> /dev/null && return 0
        sleep 3
    done
    native snapshot
}
# simyard's screenshot (no Dynamic Island, as simctl) and recorder, for pool phones and other devices alike.
shot() {
    node --input-type=module -e 'import {screenshot} from "./src/device.ts";await screenshot(...process.argv.slice(1))' -- "$phone" "$1"
}
record() {
    node --input-type=module -e 'import {record} from "./src/x86sim.ts";await record(...process.argv.slice(1))' -- "$phone" "$@" > /dev/null
}
# A screenshot once the screen has stopped changing: two captures two seconds apart with equal pixels.
stable_shot() {
    local prev='' sum
    for attempt in {1..30}; do
        shot "$1"
        sum=$(ffmpeg -v error -i "$1" -f md5 -)
        [[ "$sum" == "$prev" ]] && return 0
        prev=$sum
        sleep 2
    done
    echo "$1 never settled" >&2
    return 1
}
# Darkest luma inside a crop (w:h:x:y). A widget that has not drawn yet is a blank white tile.
darkest() {
    ffmpeg -v error -i "$1" -vf "crop=$2,format=yuv444p,signalstats,metadata=print:file=-" -f null - |
        sed -n 's/.*signalstats.YMIN=//p' | head -1
}
mkdir -p "$out"
native status_bar override --time 9:41 --wifiBars 3 --cellularBars 4 --batteryState charged --batteryLevel 100 > /dev/null
# The same simulated location as the reference (Apple Park), for the Maps widget.
native location set 37.3349,-122.0090 > /dev/null
# Wait out "Optimizing Search and Siri" in Settings for up to 10 min, as the reference does (it relaunches Settings
# every 35 s and carries on with the row if it stays); then leave Settings warm at Home. The row comes from a query
# to spotlightknowledged that answers 5-20 s after launch here (under a second on a Mac), so look after 20 s.
start=$SECONDS
# A reused phone can still have Settings open on another page (General, from the last capture).
native terminate com.apple.Preferences > /dev/null 2>&1 || true
while :; do
    native launch com.apple.Preferences > /dev/null
    native wait app 90 > /dev/null
    sleep 20
    screen=$(screen)
    grep -Fq '"General"' <<< "$screen" && ! grep -Fq 'Optimizing' <<< "$screen" && break
    (( SECONDS - start < 600 )) || { echo "Settings still shows Optimizing after $((SECONDS - start)) s" >&2; break; }
    native terminate com.apple.Preferences > /dev/null || true
    sleep 30
done
grep -Fq '"General"' <<< "$screen"
native home > /dev/null
native wait home 90 > /dev/null
# Widgets, when the device has x86Sim's widgets feature on, draw some time after Home appears.
if [[ $(x86 aot --device "$(x86 x86sim device path "$phone")" features get widgets) == on* ]]; then
    start=$SECONDS
    while :; do
        stable_shot "$out/home.png"
        maps=$(darkest "$out/home.png" 400:380:120:320) calendar=$(darkest "$out/home.png" 400:380:690:320)
        (( ${maps%.*} < 128 && ${calendar%.*} < 128 )) && break
        (( SECONDS - start < 600 )) || { echo "Widgets still blank after 10 min" >&2; break; }
        sleep 15
    done
fi
stable_shot "$out/home.png"
# The same launch as the reference recording: Settings warm, opened by its URL scheme.
record "$out/open-settings.mp4"
sleep 1
# Under load the first open can time out inside the phone (POSIX error 60); it is sent again until Settings shows.
for attempt in 1 2 3; do
    native open 'App-prefs:' > /dev/null || true
    sleep 12
    screen=$(screen)
    grep -Fq '"General"' <<< "$screen" && break
done
record
if ! grep -Fq '"General"' <<< "$screen" || grep -Fq '"About"' <<< "$screen"; then
    echo "Expected the Settings root before capturing settings.png" >&2
    exit 1
fi
stable_shot "$out/settings.png"
native tap id:com.apple.settings.general > /dev/null
for attempt in {1..45}; do
    screen | grep -Fq '"About"' && break
    sleep 1
done
screen | grep -Fq '"About"'
stable_shot "$out/general.png"

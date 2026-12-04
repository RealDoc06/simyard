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
# x86Sim's CLI on this device, through simyard's pinned AppImage environment.
native() {
    node --input-type=module -e 'import {run} from "./src/x86sim.ts";process.stdout.write(await run("x86sim",process.argv.slice(1)))' -- --phone "$phone" "$@"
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
# Wait out "Optimizing Search and Siri" in Settings, as the reference does; then leave Settings warm at Home.
start=$SECONDS
while :; do
    native launch com.apple.Preferences > /dev/null
    native wait app 90 > /dev/null
    sleep 5
    screen=$(native snapshot)
    grep -Fq '"General"' <<< "$screen" && ! grep -Fq 'Optimizing' <<< "$screen" && break
    (( SECONDS - start < 900 )) || { echo "Settings still shows Optimizing after 15 min" >&2; exit 1; }
    sleep 30
done
native home > /dev/null
native wait home 90 > /dev/null
# Widgets, when the device has them, draw some time after Home appears.
if [[ -n "$(native snapshot | grep -E 'widget|Widget' || true)" ]]; then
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
native open 'App-prefs:' > /dev/null || native openurl 'App-prefs:' > /dev/null
sleep 12
record
screen=$(native snapshot)
if ! grep -Fq '"General"' <<< "$screen" || grep -Fq '"About"' <<< "$screen"; then
    echo "Expected the Settings root before capturing settings.png" >&2
    exit 1
fi
stable_shot "$out/settings.png"
native tap '"General"' > /dev/null
for attempt in {1..45}; do
    native snapshot | grep -Fq '"About"' && break
    sleep 1
done
native snapshot | grep -Fq '"About"'
stable_shot "$out/general.png"

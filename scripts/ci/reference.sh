#!/usr/bin/env bash
set -euo pipefail
sudo xcode-select -s /Applications/Xcode_27.2.app/Contents/Developer
runtime=com.apple.CoreSimulator.SimRuntime.iOS-27-2
device=com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro
runtimes=$(xcrun simctl list runtimes -j)
build=$(jq -er --arg id "$runtime" 'first(.runtimes[] | select(.identifier == $id and .isAvailable)).buildversion // empty' <<< "$runtimes") || {
    echo "::error::iOS 27.2 is missing from this runner image"
    echo "$runtimes"
    exit 1
}
echo "build=$build" >> "$GITHUB_OUTPUT"
HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen ffmpeg tesseract
phone=$(xcrun simctl create simyard-reference "$device" "$runtime")
trap 'xcrun simctl delete "$phone"' EXIT
mkdir reference
commands="$RUNNER_TEMP/simctl-commands"
# simctl itself sometimes aborts while loading the device set (NSInternalInconsistencyException on a device
# pair); a crash is retried, a command's own failure is not.
simctl() {
    local status
    for attempt in 1 2 3; do
        xcrun simctl "$@" && return 0 || status=$?
        (( status >= 128 )) || return "$status"
        sleep 5
    done
    return "$status"
}
sim() {
    printf 'xcrun simctl' >> "$commands"
    printf ' %q' "$@" >> "$commands"
    printf '\n' >> "$commands"
    simctl "$@"
}
sim boot "$phone"
sim bootstatus "$phone" -b
sim status_bar "$phone" override --time 9:41 --wifiBars 3 --cellularBars 4 --batteryState charged --batteryLevel 100
# The Maps widget shows the area around the phone: pin it to one place on both sides (Apple Park).
sim location "$phone" set 37.3349,-122.0090
# simctl's screenshot once the screen has stopped changing: two captures two seconds apart with equal pixels.
stable_shot() {
    local prev='' sum
    printf 'xcrun simctl io %q screenshot %q  # repeated until two captures 2 s apart match\n' "$phone" "$1" >> "$commands"
    for attempt in {1..30}; do
        simctl io "$phone" screenshot "$1" > /dev/null
        sum=$(ffmpeg -v error -i "$1" -f md5 -)
        [[ "$sum" == "$prev" ]] && return 0
        prev=$sum
        sleep 2
    done
    echo "::error::$1 never settled"
    return 1
}
ocr() { tesseract "$1" stdout --psm 11 2>/dev/null; }
# Darkest luma inside a crop (w:h:x:y). A widget that has not drawn yet is a blank white tile.
darkest() {
    ffmpeg -v error -i "$1" -vf "crop=$2,format=yuv444p,signalstats,metadata=print:file=-" -f null - |
        sed -n 's/.*signalstats.YMIN=//p' | head -1
}
# A fresh phone shows transient state that is not rendering: Settings lists "Optimizing Search and Siri" while
# Siri and Search index, and the home screen's Maps and Calendar widgets are blank until chronod draws them. Wait
# both out (bounded) so the reference shows the settled phone, and record the outcome in the manifest.
settle_start=$SECONDS
optimizing=true
# Each round relaunches Settings; the loop always ends with Settings launched, so it is warm for the recording.
while :; do
    sim launch "$phone" com.apple.Preferences
    sleep 5
    stable_shot "$RUNNER_TEMP/warm.png"
    labels=$(ocr "$RUNNER_TEMP/warm.png")
    if grep -Eq '^General$' <<< "$labels" && ! grep -q 'Optimizing' <<< "$labels"; then
        optimizing=false
        break
    fi
    (( SECONDS - settle_start < 600 )) || break
    sim terminate "$phone" com.apple.Preferences || true
    sleep 30
done
optimizing_s=$((SECONDS - settle_start))
grep -Eq '^General$' <<< "$labels"
# Settings is warm (suspended) for the launch in the recording; a second stock app returns the phone to Home.
sim launch "$phone" com.apple.mobilesafari
sleep 3
sim terminate "$phone" com.apple.mobilesafari
widgets_start=$SECONDS
widgets=false
while (( SECONDS - widgets_start < 600 )); do
    stable_shot reference/home.png
    maps=$(darkest reference/home.png 400:380:120:320)
    calendar=$(darkest reference/home.png 400:380:690:320)
    maps=${maps:-255} calendar=${calendar:-255}
    if (( ${maps%.*} < 128 && ${calendar%.*} < 128 )); then
        widgets=true
        break
    fi
    sleep 15
done
widgets_s=$((SECONDS - widgets_start))
raw="$RUNNER_TEMP/launch.mp4"
log="$RUNNER_TEMP/record.log"
printf 'xcrun simctl io %q recordVideo --codec=h264 %q\n' "$phone" "$raw" >> "$commands"
xcrun simctl io "$phone" recordVideo --codec=h264 "$raw" > "$log" 2>&1 &
recorder=$!
for attempt in {1..60}; do
    grep -q 'Recording started' "$log" && break
    kill -0 "$recorder"
    sleep 1
done
grep -q 'Recording started' "$log"
sleep 1
sim openurl "$phone" 'App-prefs:'
sleep 12
kill -INT "$recorder"
wait "$recorder"
stable_shot reference/settings.png
# XCTest navigates the installed Settings app. simctl captures each screen
# when the test reaches it, on the same device with default appearance.
project="$RUNNER_TEMP/reference-ui"
cp -R scripts/ci/reference-ui "$project"
xcodegen generate --spec "$project/project.yml"
printf 'XCTest General.testOpenGeneral (activate Settings, tap General)\n' >> "$commands"
xcodebuild -quiet -project "$project/Reference.xcodeproj" -scheme Reference \
    -destination "id=$phone" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test &
tests=$!
data="$HOME/Library/Developer/CoreSimulator/Devices/$phone/data"
await_screen() {
    while kill -0 "$tests" 2>/dev/null; do
        for marker in "$data"/Containers/Data/Application/*/tmp/simyard-ready-"$1"; do
            [[ -f "$marker" ]] && return 0
        done
        sleep 1
    done
    echo "::error::XCTest ended before $1 was ready"
    wait "$tests"
    return 1
}
await_screen general
stable_shot reference/general.png
rm "$marker"
wait "$tests"
# simctl's variable-rate video can hold a static final sample for several
# seconds. Materialize its timestamps at 30 fps before trimming to ten seconds.
filter='fps=30,tpad=stop_mode=clone:stop_duration=10'
ffmpeg -v error -i "$raw" -vf "$filter" -t 10 -c:v libx264 -preset ultrafast -crf 0 reference/open-settings.mp4
printf 'ffmpeg -i %q -vf %q -t 10 -c:v libx264 -preset ultrafast -crf 0 reference/open-settings.mp4\n' "$raw" "$filter" >> "$commands"
ffprobe -v error -show_entries stream=duration,nb_frames -of json reference/open-settings.mp4 |
    jq -e '.streams[0] | (.duration|tonumber)==10 and (.nb_frames|tonumber)==300'
cp scripts/fidelity-regions.json reference/regions.json
jq -n --arg xcode "$(xcodebuild -version)" --arg runtimeBuild "$build" --arg deviceType "$device" \
    --arg captured "$(date -u +%FT%TZ)" --argjson optimizingGone "$([[ $optimizing == false ]] && echo true || echo false)" \
    --argjson optimizingWaitS "$optimizing_s" --argjson widgetsRendered "$widgets" --argjson widgetsWaitS "$widgets_s" \
    --rawfile commands "$commands" '{ $xcode, $runtimeBuild, $deviceType, scale: 3, $captured,
        settled: { $optimizingGone, $optimizingWaitS, $widgetsRendered, $widgetsWaitS },
        commands: ($commands | split("\n") | map(select(length > 0))) }' > reference/manifest.json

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
sim() {
    printf 'xcrun simctl' >> "$commands"
    printf ' %q' "$@" >> "$commands"
    printf '\n' >> "$commands"
    xcrun simctl "$@"
}
sim boot "$phone"
sim bootstatus "$phone" -b
sim status_bar "$phone" override --time 9:41 --wifiBars 3 --cellularBars 4 --batteryState charged --batteryLevel 100
# Capture the original Home layout before installing the XCTest helper. Keep
# Settings suspended while a second stock app returns the phone to Home.
sim launch "$phone" com.apple.Preferences
for attempt in {1..10}; do
    sim io "$phone" screenshot "$RUNNER_TEMP/warm.png"
    labels=$(tesseract "$RUNNER_TEMP/warm.png" stdout --psm 11)
    grep -Eq '^General$' <<< "$labels" && break
    sleep 3
done
grep -Eq '^General$' <<< "$labels"
sim launch "$phone" com.apple.mobilesafari
sleep 3
sim terminate "$phone" com.apple.mobilesafari
sleep 5
sim io "$phone" screenshot reference/home.png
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
sim io "$phone" screenshot reference/settings.png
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
sim io "$phone" screenshot reference/general.png
rm "$marker"
wait "$tests"
# simctl's variable-rate video can hold a static final sample for several
# seconds. Materialize its timestamps at 30 fps before trimming to ten seconds.
filter='fps=30,tpad=stop_mode=clone:stop_duration=10'
ffmpeg -v error -i "$raw" -vf "$filter" -t 10 -c:v libx264 -preset ultrafast -crf 0 reference/open-settings.mp4
printf 'ffmpeg -i %q -vf %q -t 10 -c:v libx264 -preset ultrafast -crf 0 reference/open-settings.mp4\n' "$raw" "$filter" >> "$commands"
ffprobe -v error -show_entries stream=duration,nb_frames -of json reference/open-settings.mp4 |
    jq -e '.streams[0] | (.duration|tonumber)==10 and (.nb_frames|tonumber)==300'
jq -n --arg xcode "$(xcodebuild -version)" --arg runtimeBuild "$build" --arg deviceType "$device" \
    --rawfile commands "$commands" '{ $xcode, $runtimeBuild, $deviceType, scale: 3, commands: ($commands | split("\n") | map(select(length > 0))) }' > reference/manifest.json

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
HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen ffmpeg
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
# Warm Settings once so its first-use initialization falls outside the movie.
sim launch "$phone" com.apple.Preferences
sleep 5
sim terminate "$phone" com.apple.Preferences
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
sim launch "$phone" com.apple.Preferences
sleep 10
kill -INT "$recorder"
wait "$recorder"
ffmpeg -v error -i "$raw" -t 10 -c copy reference/open-settings.mp4
printf 'ffmpeg -i %q -t 10 -c copy reference/open-settings.mp4\n' "$raw" >> "$commands"
sim io "$phone" screenshot reference/settings.png
# simctl has no tap command. XCTest taps the named row and holds the screen
# until simctl has captured it on the very same simulator.
project="$RUNNER_TEMP/reference-ui"
cp -R scripts/ci/reference-ui "$project"
xcodegen generate --spec "$project/project.yml"
printf 'XCTest General.testOpenGeneral (tap General, wait for About)\n' >> "$commands"
xcodebuild -quiet -project "$project/Reference.xcodeproj" -scheme Reference \
    -destination "id=$phone" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test &
tests=$!
data="$HOME/Library/Developer/CoreSimulator/Devices/$phone/data"
captured=false
while kill -0 "$tests" 2>/dev/null; do
    for marker in "$data"/Containers/Data/Application/*/tmp/simyard-general-ready; do
        [[ -f "$marker" ]] || continue
        sim io "$phone" screenshot reference/general.png
        rm "$marker"
        captured=true
        break 2
    done
    sleep 1
done
wait "$tests"
[[ $captured == true ]]
jq -n --arg xcode "$(xcodebuild -version)" --arg runtimeBuild "$build" --arg deviceType "$device" \
    --rawfile commands "$commands" '{ $xcode, $runtimeBuild, $deviceType, scale: 3, commands: ($commands | split("\n") | map(select(length > 0))) }' > reference/manifest.json

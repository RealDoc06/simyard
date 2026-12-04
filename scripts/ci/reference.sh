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
sleep 15
sim io "$phone" screenshot reference/home.png
# Signal simctl itself so it writes the MP4 trailer.
printf 'xcrun simctl io %q recordVideo --codec=h264 reference/open-settings.mp4\n' "$phone" >> "$commands"
xcrun simctl io "$phone" recordVideo --codec=h264 reference/open-settings.mp4 &
recorder=$!
sleep 2
sim launch "$phone" com.apple.Preferences
sleep 8
kill -INT "$recorder"
wait "$recorder"
sim io "$phone" screenshot reference/settings.png
sim openurl "$phone" 'App-prefs:root=General'
sleep 4
sim io "$phone" screenshot reference/general.png
swift scripts/ci/reference-screen.swift reference/settings.png 'Settings' 'General'
swift scripts/ci/reference-screen.swift reference/general.png 'General' 'About'
jq -n --arg xcode "$(xcodebuild -version)" --arg runtimeBuild "$build" --arg deviceType "$device" \
    --rawfile commands "$commands" '{ $xcode, $runtimeBuild, $deviceType, scale: 3, commands: ($commands | split("\n") | map(select(length > 0))) }' > reference/manifest.json

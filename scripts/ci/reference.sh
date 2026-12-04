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
# simctl captures the screen but has no tap command. AXe supplies that one input.
axe_dir="$RUNNER_TEMP/axe"
mkdir "$axe_dir"
archive="$axe_dir/axe.tgz"
curl -fsSL --retry 2 -o "$archive" https://github.com/cameroncooke/AXe/releases/download/v2.2.0/AXe-macOS-v2.2.0-universal.tar.gz
echo "456772eeec29cc3a4bcdf7f8fa46dfea39aa5e21350feea027e7e7c2f1c76922  $archive" | shasum -a 256 -c -
tar xzf "$archive" -C "$axe_dir"
axe=$(find "$axe_dir" -type f -name axe | head -1)
test -x "$axe"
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
sim launch "$phone" com.apple.Preferences &
launcher=$!
sleep 8
kill -INT "$recorder"
wait "$recorder"
wait "$launcher"
sim io "$phone" screenshot reference/settings.png
printf 'axe tap --label General --udid %q\n' "$phone" >> "$commands"
"$axe" tap --label General --wait-timeout 30 --udid "$phone"
for attempt in {1..15}; do
    tree=$("$axe" describe-ui --udid "$phone")
    if jq -e '[.. | strings] | index("About") != null' <<< "$tree" > /dev/null; then break; fi
    sleep 2
done
jq -e '[.. | strings] | index("About") != null' <<< "$tree" > /dev/null || { echo "$tree"; exit 1; }
sleep 2
sim io "$phone" screenshot reference/general.png
jq -n --arg xcode "$(xcodebuild -version)" --arg runtimeBuild "$build" --arg deviceType "$device" \
    --rawfile commands "$commands" '{ $xcode, $runtimeBuild, $deviceType, scale: 3, commands: ($commands | split("\n") | map(select(length > 0))) }' > reference/manifest.json

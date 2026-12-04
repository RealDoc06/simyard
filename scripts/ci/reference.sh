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
HOMEBREW_NO_AUTO_UPDATE=1 brew install tesseract ffmpeg
open -g /Applications/Xcode_27.2.app/Contents/Applications/DeviceHub.app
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
# Tesseract reports pixels. AXe takes points on the 3x display.
coords=$(tesseract reference/settings.png stdout --psm 11 tsv |
    awk -F '\t' '$12 == "General" {printf "%d %d", ($7+$9/2)/3, ($8+$10/2)/3; found=1} END {exit !found}')
read -r x y <<< "$coords"
printf 'axe tap -x %s -y %s --udid %q\n' "$x" "$y" "$phone" >> "$commands"
"$axe" tap -x "$x" -y "$y" --udid "$phone"
for attempt in {1..5}; do
    sleep 3
    sim io "$phone" screenshot reference/general.png
    labels=$(tesseract reference/general.png stdout --psm 11)
    if grep -Eiq '^[[:space:]]*About[[:space:]]*$' <<< "$labels"; then break; fi
done
grep -Eiq '^[[:space:]]*About[[:space:]]*$' <<< "$labels" || { echo "$labels"; exit 1; }
jq -n --arg xcode "$(xcodebuild -version)" --arg runtimeBuild "$build" --arg deviceType "$device" \
    --rawfile commands "$commands" '{ $xcode, $runtimeBuild, $deviceType, scale: 3, commands: ($commands | split("\n") | map(select(length > 0))) }' > reference/manifest.json

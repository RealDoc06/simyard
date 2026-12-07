#!/usr/bin/env bash
# The first cold launch of Contacts, then of Settings, on a fresh iPhone 17 Pro (docs/FIDELITY.md, item 3 of round
# 3): each launch recorded, plus SpringBoard's and splashboardd's log lines about launch images, into first-launch/.
set -euo pipefail
sudo xcode-select -s /Applications/Xcode_27.2.app/Contents/Developer
HOMEBREW_NO_AUTO_UPDATE=1 brew install ffmpeg
phone=$(xcrun simctl create simyard-first-launch com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
    com.apple.CoreSimulator.SimRuntime.iOS-27-2)
trap 'xcrun simctl delete "$phone"' EXIT
mkdir first-launch
xcrun simctl boot "$phone"
xcrun simctl bootstatus "$phone" -b
xcrun simctl status_bar "$phone" override --time 9:41 --wifiBars 3 --cellularBars 4 --batteryState charged --batteryLevel 100
start=$(date '+%Y-%m-%d %H:%M:%S')
# Records the app's first launch for 10 s, then returns to Home.
first_launch() {
    local raw="$RUNNER_TEMP/$1.mov" log="$RUNNER_TEMP/$1.log" recorder
    xcrun simctl io "$phone" recordVideo --codec=h264 "$raw" > "$log" 2>&1 &
    recorder=$!
    for attempt in {1..60}; do
        grep -q 'Recording started' "$log" && break
        sleep 1
    done
    grep -q 'Recording started' "$log"
    sleep 1
    xcrun simctl launch "$phone" "$2"
    sleep 10
    kill -INT "$recorder"
    wait "$recorder"
    xcrun simctl io "$phone" screenshot "first-launch/$1.png"
    xcrun simctl terminate "$phone" "$2"
    sleep 3
    # Constant 30 fps, so frames line up with simyard's recordings.
    ffmpeg -v error -i "$raw" -vf fps=30 -c:v libx264 -preset ultrafast -crf 0 "first-launch/$1.mp4"
}
first_launch contacts com.apple.MobileAddressBook
first_launch settings com.apple.Preferences
xcrun simctl spawn "$phone" log show --style compact --info --debug --start "$start" --predicate \
    'process == "splashboardd" OR (process == "SpringBoard" AND (eventMessage CONTAINS[c] "snapshot"
    OR eventMessage CONTAINS[c] "launch image" OR eventMessage CONTAINS[c] "splash" OR eventMessage CONTAINS "errSec"
    OR eventMessage CONTAINS[c] "timed out"))' > first-launch/launch-images.log
grep -c 'errSecCSBadResource' first-launch/launch-images.log || true
grep -c 'bad launch image' first-launch/launch-images.log || true

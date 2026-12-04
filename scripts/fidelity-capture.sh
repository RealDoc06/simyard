#!/usr/bin/env bash
# Run from a simyard checkout with a prepared runtime and simulator input support.
set -euo pipefail
out=$(realpath -m "${1:?Usage: fidelity-capture.sh OUTPUT_DIR [RUNTIME_BUILD]}")
cd "$(dirname "$0")/.."
phone=$(bin/simyard take --model 'iPhone 17 Pro' --runtime "${2:-24B8117}" --json | jq -er .phone)
trap 'bin/simyard release --phone "$phone"' EXIT
sy() { bin/simyard "$1" --phone "$phone" "${@:2}"; }
# Use simyard's pinned AppImage environment for controls without a CLI command.
native() {
    node --input-type=module -e 'import {run} from "./src/x86sim.ts";console.log(await run("x86sim",process.argv.slice(1)))' -- --phone "$phone" "$@"
}
mkdir -p "$out"
# Match the warm Settings launch in the reference.
sy launch --bundle com.apple.Preferences
native home
native wait home 90
native status_bar override --time 9:41 --wifiBars 3 --cellularBars 4 --batteryState charged --batteryLevel 100
sleep 5
sy screenshot --path "$out/home.png"
sy record_start --path "$out/open-settings.mp4"
sleep 2
sy launch --bundle com.apple.Preferences &
launcher=$!
sleep 8
sy record_stop
wait "$launcher"
root=$(sy screen)
if ! grep -Fq '"General"' <<< "$root" || grep -Fq '"About"' <<< "$root"; then
    echo "Expected the Settings root before capturing settings.png" >&2
    exit 1
fi
sy screenshot --path "$out/settings.png"
# Some runtime builds open Settings but ignore the General deep link.
sy open_url --url 'App-prefs:root=General' || echo "Trying the visible General row" >&2
screen=$(sy screen)
if ! grep -Fq '"About"' <<< "$screen"; then
    ref=$(sed -nE '/"General"/s/.*(@e[0-9]+).*/\1/p' <<< "$screen" | head -1)
    sy tap --ref "${ref:?General missing from Settings}"
fi
sy screen | grep -F '"About"' > /dev/null
sy screenshot --path "$out/general.png"

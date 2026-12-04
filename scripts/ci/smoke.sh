#!/usr/bin/env bash
set -euo pipefail
runtime=$1 build=$2
base=$HOME/.local/share/simyard/x86sim
export X86SIM_DATA="$base/data" X86SIM_CACHE="$base/cache" X86SIM_DEV_HOME="$base/dev"
export X86SIM_APPLESIM="$X86SIM_DATA/applesim" X86SIM_PREFIX="$PWD/scripts/userns"
export XDG_CACHE_HOME="$base/xdg-cache" XDG_CONFIG_HOME="$base/xdg-config"
export TMPDIR="$base/../tmp" PATH="$PWD/scripts/cpu-ffmpeg:$PATH"
icds=(/usr/share/vulkan/icd.d/lvp_icd*.json)
export VK_DRIVER_FILES="${icds[0]}"
test -f "$VK_DRIVER_FILES"
app=("$base"/*.AppImage)
sim() { "${app[0]}" x86sim "$@"; }
export PLACEMENT_RUNTIME="$X86SIM_DATA/runtimes/$runtime/RuntimeRoot"
mkdir -p "$X86SIM_CACHE/jc-$build"
SHELL=/bin/bash "${app[0]}" shell -c '
    set -eu
    tables="$X86SIM_ROOT/cli/libexec/arm64"
    if [[ ! -s "$tables/placement-$1.txt" ]]; then
        seed=$(ls -v "$tables"/placement-*.txt | tail -1)
        "$X86SIM_APP/tools/launcher/target/release/x86sim-ctl" mkplacement "$X86SIM_CACHE/jc-$1/placement.txt" "$seed"
        test -s "$X86SIM_CACHE/jc-$1/placement.txt"
    fi
' smoke "$build"
sim device create --model 'iPhone 17 Pro' smoke
sim --phone smoke fidelity high
mkdir smoke
start=$SECONDS
sim start smoke
sim --phone smoke wait home 2400
boot=$((SECONDS - start))
sim --phone smoke snapshot > smoke/snapshot.txt
sim --phone smoke screenshot "$PWD/smoke/home.png"
metrics=$(node --input-type=module -e 'import {phones} from "./src/x86sim.ts";console.log(JSON.stringify((await phones()).find(p => p.name === "smoke" && p.running)))')
sim --phone smoke io recordVideo --fps 30 --secs 10 "$PWD/smoke/home.mp4"
fps=$(ffprobe -v error -select_streams v:0 -count_frames -show_entries stream=nb_read_frames,duration,width,height -of json smoke/home.mp4 |
    jq -er '.streams[0] | select(.width==1206 and .height==2622 and (.duration|tonumber)>8) | (.nb_read_frames|tonumber)/(.duration|tonumber)')
{
    echo "## iPhone 17 Pro ($build)"
    echo "| Boot to home | PSS incl. GPU | Processes | Recorded fps |"
    echo "| --- | --- | --- | --- |"
    jq -er --arg boot "$boot" --arg fps "$fps" '"| \($boot) s | \(.memoryMB|round) MiB | \(.processes) | \($fps) |"' <<< "$metrics"
} | tee -a "$GITHUB_STEP_SUMMARY"
sim stop smoke

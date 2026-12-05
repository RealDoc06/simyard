#!/usr/bin/env bash
# Runs only on the disposable Ubuntu runner.
set -euo pipefail
sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
sudo apt-get update -qq
sudo apt-get install -y --no-install-recommends libfuse2t64 libfuse3-dev fuse3 \
    libbz2-dev libssl-dev zlib1g-dev mesa-vulkan-drivers ffmpeg
src="$RUNNER_TEMP/apfs-fuse"
git clone https://github.com/sgan81/apfs-fuse "$src"
git -C "$src" checkout 66b86bd525e8cb90f9012543be89b1f092b75cf3
git -C "$src" submodule update --init --recursive
cmake -S "$src" -B "$src/build"
cmake --build "$src/build" --target apfs-fuse -j4
# scripts/runtime.sh unpacks the compressed parts of Apple's download with the lzfse tool (src/aea.ts).
cc -O2 -o "$src/build/lzfse" "$src"/3rdparty/lzfse/src/*.c
# fuse-overlayfs with simyard's patches, as scripts/setup-tools.sh builds it: copy-on-write phones need them.
scripts/build-fuse-overlayfs.sh "$RUNNER_TEMP/fuse-overlayfs" "$src/build/fuse-overlayfs"
sudo install "$src/build/apfs-fuse" "$src/build/lzfse" "$src/build/fuse-overlayfs" /usr/local/bin/
base="$HOME/.local/share/simyard/x86sim"
mkdir -p "$base"
tag=$(jq -er .x86sim.release upstream.json)
repo=$(jq -er .x86sim.repo upstream.json)
app=x86sim-${tag#v}-x86_64.AppImage
gh release download "$tag" -R "$repo" -p "$app" -p SHA256SUMS -D "$base"
cd "$base"
awk -v app="$app" '$2 == app || $2 == "*"app' SHA256SUMS | sha256sum -c -
chmod +x "$app"
# Populate the release payload and bundled 7zz even on a DMG cache hit.
X86SIM_DATA="$base/data" X86SIM_CACHE="$base/cache" "./$app" version

#!/usr/bin/env bash
# Puts the rootless helpers scripts/runtime.sh and the phones need under $SIMYARD_HOME/tools, without sudo:
# apfs-fuse built from a pinned commit (reads Apple's runtime image), the lzfse tool from the same checkout
# (src/aea.ts unpacks the compressed parts of Apple's download with it) and fuse-overlayfs built with our
# patches by scripts/build-fuse-overlayfs.sh (the writable layer on top of the runtime and of each phone).
# `simyard setup` runs it; it does nothing when all three are there and fuse-overlayfs is the current build.
# Usage: scripts/setup-tools.sh [--check]   --check: exit 0 when ready, 1 when not, change nothing.
set -euo pipefail

scripts=$(dirname "$(realpath "$0")")
base=${SIMYARD_HOME:-$HOME/.local/share/simyard}
tools=$base/tools
debs=$tools/debian
build=$tools/apfs-build
src=$base/src/apfs-fuse
apfs_repo=https://github.com/sgan81/apfs-fuse
apfs_sha=66b86bd525e8cb90f9012543be89b1f092b75cf3

# The reference LZFSE tool, from the lzfse checkout apfs-fuse pins as a submodule.
build_lzfse() {
    cc -O2 -o "$build/lzfse.new" "$src"/3rdparty/lzfse/src/*.c
    mv -f -- "$build/lzfse.new" "$build/lzfse"
}

# fuse-overlayfs is rebuilt when its build script or a patch changes: the stamp names what the binary was built from.
overlay=$debs/usr/bin/fuse-overlayfs
overlay_want=$(cat "$scripts/build-fuse-overlayfs.sh" "$scripts"/../patches/fuse-overlayfs/* | sha256sum | cut -d ' ' -f 1)
overlay_current() {
    [[ -x $overlay && $(cat "$overlay.stamp" 2> /dev/null) == "$overlay_want" ]]
}
build_overlay() {
    "$scripts/build-fuse-overlayfs.sh" "$base/src/fuse-overlayfs" "$overlay" "$debs/usr"
    echo "$overlay_want" > "$overlay.stamp"
}

# Helpers from an earlier setup: only the two cheap builds can be missing or out of date.
if [[ -x $build/apfs-fuse && -d $debs/usr/include/fuse3 ]]; then
    if [[ ! -x $build/lzfse ]] || ! overlay_current; then
        if [[ ${1:-} == --check ]]; then
            echo "lzfse or the current fuse-overlayfs build is missing from $tools"
            exit 1
        fi
        [[ -x $build/lzfse ]] || build_lzfse
        overlay_current || build_overlay
    fi
    echo "apfs-fuse, lzfse and fuse-overlayfs are in $tools"
    exit 0
fi
if [[ ${1:-} == --check ]]; then
    echo "apfs-fuse is missing from $tools"
    exit 1
fi

# What only an admin can install: FUSE itself, a compiler, and the libraries apfs-fuse links.
missing=()
for tool in fusermount3 cc c++ make git jq curl python3 prlimit flock apt-get dpkg-deb; do
    command -v "$tool" > /dev/null || missing+=("$tool")
done
for header in zlib.h bzlib.h; do
    echo "#include <$header>" | c++ -E -x c++ - > /dev/null 2>&1 || missing+=("$header")
done
if (( ${#missing[@]} )); then
    echo "missing: ${missing[*]}" >&2
    echo "ask an admin for: sudo apt-get install fuse3 build-essential git jq curl python3 util-linux zlib1g-dev libbz2-dev" >&2
    exit 1
fi

# Debian packages, unpacked: no root needed. cmake only when the system has none.
packages=(libfuse3-dev)
cmake=cmake
if ! command -v cmake > /dev/null; then
    packages+=(cmake cmake-data libjsoncpp26 librhash1 libarchive13t64)
    cmake=$debs/usr/bin/cmake
    export LD_LIBRARY_PATH=$debs/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
fi
mkdir -p "$debs"
(cd "$debs" && apt-get download "${packages[@]}")
for deb in "$debs"/*.deb; do
    dpkg-deb -x "$deb" "$debs"
    rm -- "$deb"
done

# apfs-fuse at the pinned commit, with its pinned lzfse submodule, linked against the unpacked libfuse3.
[[ -d $src/.git ]] || git clone --quiet "$apfs_repo" "$src"
git -C "$src" checkout --quiet "$apfs_sha"
git -C "$src" submodule update --init --quiet
export CPATH=$debs/usr/include LIBRARY_PATH=$debs/usr/lib/x86_64-linux-gnu
log=$build.log
if ! { "$cmake" -S "$src" -B "$build" -DCMAKE_BUILD_TYPE=Release -DUSE_FUSE3=ON &&
    "$cmake" --build "$build" --target apfs-fuse -j "$(nproc)"; } > "$log" 2>&1; then
    tail -n 30 "$log" >&2
    exit 1
fi
rm -- "$log"
build_lzfse
build_overlay
echo "apfs-fuse, lzfse and fuse-overlayfs are in $tools"

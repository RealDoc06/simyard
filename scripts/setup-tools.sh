#!/usr/bin/env bash
# Puts the rootless helpers scripts/runtime.sh needs under $SIMYARD_HOME/tools, without sudo: apfs-fuse built
# from a pinned commit (reads Apple's runtime image), the lzfse tool from the same checkout (src/aea.ts unpacks
# the compressed parts of Apple's download with it) and Debian's fuse-overlayfs unpacked from its package (the
# writable layer on top of the runtime and of each phone). Only those three binaries stay, with the hash of the
# patches apfs-fuse was built with: its checkout, its build tree and the packages the build needs (libfuse3's
# headers, cmake when the system has none) live in a scratch folder removed at the end.
# `simyard setup` runs it. When all three are there and apfs-fuse was built with today's patches/apfs-fuse/, it
# only removes what older versions of this script kept; else it builds them again (a mounted runtime keeps the old
# apfs-fuse until `scripts/runtime.sh unmount BUILD` and `mount BUILD`, with no phone on it).
# Usage: scripts/setup-tools.sh [--check]   --check: exit 0 when ready, 1 when not, change nothing.
set -euo pipefail

base=${SIMYARD_HOME:-$HOME/.local/share/simyard}
tools=$base/tools
debs=$tools/debian
build=$tools/apfs-build
apfs_repo=https://github.com/sgan81/apfs-fuse
apfs_sha=66b86bd525e8cb90f9012543be89b1f092b75cf3
apfs_patches=("$(dirname "$(realpath "$0")")"/../patches/apfs-fuse/*.patch)
# Which patches the built apfs-fuse has: their combined hash, kept next to it
patched() { cat "${apfs_patches[@]}" | sha256sum | cut -d' ' -f1; }
ready() {
    [[ -x $build/apfs-fuse && -x $build/lzfse && -x $debs/usr/bin/fuse-overlayfs &&
        $(cat "$build/patched" 2>/dev/null) == "$(patched)" ]]
}

# What older versions of this script kept beside the binaries: apfs-fuse's checkout and build tree, cmake and the
# rest of the packages. ($base/src may hold x86Sim's source cache too: only an empty one goes.)
prune() {
    rm -rf -- "$base/src/apfs-fuse"
    rmdir -- "$base/src" 2> /dev/null || true
    find "$build" -mindepth 1 -maxdepth 1 ! -name apfs-fuse ! -name lzfse ! -name patched -exec rm -rf -- {} +
    find "$debs" -mindepth 1 ! -type d ! -path "$debs/usr/bin/fuse-overlayfs" -delete
    find "$debs" -mindepth 1 -depth -type d -empty -delete
}

if ready; then
    [[ ${1:-} == --check ]] || prune
    echo "apfs-fuse, lzfse and fuse-overlayfs are in $tools"
    exit 0
fi
if [[ ${1:-} == --check ]]; then
    echo "apfs-fuse, lzfse or fuse-overlayfs is missing from $tools, or apfs-fuse lacks a patch"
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

mkdir -p "$base/tmp"
work=$(mktemp -d "$base/tmp/setup-tools.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
src=$work/apfs-fuse

# Debian packages, unpacked: no root needed. cmake only when the system has none.
packages=(fuse-overlayfs libfuse3-dev)
cmake=cmake
if ! command -v cmake > /dev/null; then
    packages+=(cmake cmake-data libjsoncpp26 librhash1 libarchive13t64)
    cmake=$work/debs/usr/bin/cmake
    export LD_LIBRARY_PATH=$work/debs/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
fi
mkdir -p "$work/debs"
(cd "$work/debs" && apt-get download "${packages[@]}")
for deb in "$work"/debs/*.deb; do
    dpkg-deb -x "$deb" "$work/debs"
    rm -- "$deb"
done

# apfs-fuse at the pinned commit with our patches, with its pinned lzfse submodule, linked against the unpacked
# libfuse3; then the reference LZFSE tool from that lzfse checkout.
git clone --quiet "$apfs_repo" "$src"
git -C "$src" checkout --quiet --force "$apfs_sha"
git -C "$src" submodule update --init --quiet
git -C "$src" apply "${apfs_patches[@]}"
export CPATH=$work/debs/usr/include LIBRARY_PATH=$work/debs/usr/lib/x86_64-linux-gnu
if ! { "$cmake" -S "$src" -B "$work/build" -DCMAKE_BUILD_TYPE=Release -DUSE_FUSE3=ON &&
    "$cmake" --build "$work/build" --target apfs-fuse -j "$(nproc)" &&
    cc -O2 -o "$work/build/lzfse" "$src"/3rdparty/lzfse/src/*.c; } > "$work/build.log" 2>&1; then
    tail -n 30 "$work/build.log" >&2
    exit 1
fi

# Only the binaries stay; the hash goes last, so a run cut off half way is not taken for a ready one.
mkdir -p "$build" "$debs/usr/bin"
rm -f -- "$build/patched"
for bin in apfs-fuse lzfse; do
    cp -- "$work/build/$bin" "$build/$bin.new"
    mv -f -- "$build/$bin.new" "$build/$bin"
done
cp -- "$work/debs/usr/bin/fuse-overlayfs" "$debs/usr/bin/fuse-overlayfs.new"
mv -f -- "$debs/usr/bin/fuse-overlayfs.new" "$debs/usr/bin/fuse-overlayfs"
patched > "$build/patched"
prune
echo "apfs-fuse, lzfse and fuse-overlayfs are in $tools"

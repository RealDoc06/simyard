#!/usr/bin/env bash
# Builds fuse-overlayfs from its pinned commit with patches/fuse-overlayfs/*.patch applied. Stock fuse-overlayfs
# differs from one file system in ways a phone can notice (a reader that opened a file before its first write
# keeps reading the old file; a directory that came from the lower layer cannot be renamed); the patches fix
# those, and scripts/cow-check.py compares the result with a full copy. No autotools: patches/fuse-overlayfs/
# config.h stands in for configure. libfuse3 is linked statically from PREFIX (where libfuse3-dev is).
# Usage: scripts/build-fuse-overlayfs.sh SOURCE_DIR OUTPUT [PREFIX]
set -euo pipefail

repo=https://github.com/containers/fuse-overlayfs
sha=33cb788edc05f5e3cbb8a7a241f5a04bee264730 # v1.14
src=$1 out=$2 prefix=${3:-/usr}
patches=$(dirname "$(realpath "$0")")/../patches/fuse-overlayfs

[[ -d $src/.git ]] || git clone --quiet "$repo" "$src"
git -C "$src" checkout --quiet --force "$sha"
for patch in "$patches"/*.patch; do
    git -C "$src" apply "$patch"
done
mkdir -p "$(dirname "$out")"
cc -O2 -I "$patches" -I "$src" -I "$src/lib" -I "$prefix/include/fuse3" -DPKGLIBEXECDIR='"/nonexistent"' \
    -o "$out.new" "$src"/{main,direct,utils,plugin-manager}.c "$src"/lib/{hash,bitrotate}.c \
    -L "$prefix/lib/x86_64-linux-gnu" -l:libfuse3.a -ldl -lpthread
# In one step: a mounted phone keeps the binary it started with.
mv -f -- "$out.new" "$out"

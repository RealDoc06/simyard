#!/usr/bin/env bash
# Build the pinned launchers in scratch space. Exchange the entire release
# directory only after every binary is built and its stock copy is staged.
# A patch that touches linux/arm64jit makes this build the translator too
# (libarm64jit.so, against the dynarmic commit pinned in upstream.json); it
# is installed before the launchers and put back after them on revert, so a
# launcher never runs on a translator older than the one it was built for.
# A patch under host/ changes one of the arm64 iOS dylibs ("shims") x86Sim
# builds on a Mac and ships prebuilt (its build/mac-build-arm64-shims.sh);
# shim_step builds those with the app toolchain, or skips them without it.
# No stock copies are kept: revert, and a translator or shim the patch set
# no longer changes, get upstream's files back from the AppImage simyard
# keeps for its launcher, so apply and revert need it. Once a set is
# fully applied, the .orig copies older versions of this script made and
# the payloads of other x86Sim versions are removed.
set -euo pipefail

scripts=$(dirname "$(realpath "$0")")
repo=$(dirname "$scripts")
# The home as simyard passes it (src/x86sim.ts resolves it and keeps links), and with links resolved: a phone's
# command line may name either
base=$(realpath -m -s -- "${SIMYARD_HOME:-$HOME/.local/share/simyard}")
base_real=$(realpath -m -- "$base")
tag=$(jq -er '.x86sim.release' "$repo/upstream.json")
upstream=$(jq -er '.x86sim.repo' "$repo/upstream.json")
source_cache=$base/src/x86sim
appimage=$base/x86sim/x86sim-${tag#v}-x86_64.AppImage
payload=$base/x86sim/data/app/${tag#v}
release=$payload/tools/launcher/target/release
stamp=$release/.simyard-patches
# x86Sim is one binary since v0.11 (x86sim aot|ctl|mcp|serve)
bins=(x86sim)
patches=("$repo"/patches/*.patch)
launcher_patches=()
shim_patches=()
for patch in "${patches[@]}"; do
    # a shim patch changes nothing outside host/: it may be skipped as a whole
    if grep '^diff --git a/' "$patch" | grep -qv '^diff --git a/host/'; then
        launcher_patches+=("$patch")
    else
        shim_patches+=("$patch")
    fi
done
mapfile -t shims < <(grep -ho '^diff --git a/host/[^/]*' "${shim_patches[@]}" /dev/null | cut -d/ -f3 | sort -u)
shim_stamp=$payload/host/.simyard-shims
# (the same path under the AppImage's usr/share/x86sim, which AppRun copies darling/ from)
jit_path=darling/libexec/darling/usr/libexec/darling/libarm64jit.so
jit=$payload/$jit_path
# tools/dev: the launcher includes its pins.toml, swift-version and gems.lock
sources=(build cli tools/launcher tools/dev)
builds_jit=false
if grep -qs '^diff --git a/linux/arm64jit/' "${patches[@]}"; then
    builds_jit=true
    sources+=(linux/arm64jit)
fi
action=${1:-apply}
case $action in
    check|apply|revert|status) ;;
    *) echo "Usage: $0 [check|apply|revert|status]" >&2; exit 2 ;;
esac
set_hash() {
    printf '%s\n' "$tag"
    for patch in "$@"; do sha256sum < "$patch"; done
}
want="simyard-v1:$(set_hash "${launcher_patches[@]}" | sha256sum | cut -d ' ' -f 1)"
# The shims' stamp: this hash when built, "skipped <hash>" without the toolchain, absent (stock) with no shim patch
want_shims=stock
if (( ${#shim_patches[@]} )); then
    want_shims="simyard-shims-v1:$(set_hash "${shim_patches[@]}" | sha256sum | cut -d ' ' -f 1)"
fi
have_shims=$(cat "$shim_stamp" 2>/dev/null || echo stock)

# The app toolchain's clang, the iOS Simulator SDK and the SDK bundle's ld64.lld (the toolchain's own lld does not
# link for the simulator), where `simyard setup xcode` puts them: x86Sim's dev.rs sdk_bundle() under simyard's
# XDG_CONFIG_HOME (src/x86sim.ts). Sets shim_cc; fails when one is missing.
find_shim_toolchain() {
    local bundle=$base/x86sim/xdg-config/swiftpm/swift-sdks/darwin.artifactbundle clang
    local sdk=$bundle/Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk
    clang=$(printf '%s\n' "$base"/x86sim/dev/toolchains/swift-*/usr/bin/clang | sort -V | tail -n 1)
    [[ -x $clang && -d $sdk && -x $bundle/toolset/bin/ld64.lld ]] || return 1
    shim_cc=("$clang" -target arm64-apple-ios17.0-simulator -isysroot "$sdk" -fuse-ld=lld --ld-path="$bundle/toolset/bin/ld64.lld")
}

# Exits 1 unless the whole set is in place: shim patches skipped for want of the toolchain too (src/x86sim.ts
# patchState shows that as a warning).
if [[ $action == status ]]; then
    have=$(cat "$stamp" 2>/dev/null || echo stock)
    printf 'x86Sim %s, patch set %s\n' "$tag" "$have"
    if [[ $have_shims != stock || $want_shims != stock ]]; then printf 'shims (%s): %s\n' "${shims[*]}" "${have_shims%% *}"; fi
    [[ $have == "$want" && $have_shims == "$want_shims" ]]
    exit
fi

mkdir -p "$base/tmp"
build=
stage=
shim_tree=
stock=
cleanup() {
    if [[ -n $build ]]; then rm -rf -- "$build"; fi
    if [[ -n $stage ]]; then rm -rf -- "$stage"; fi
    if [[ -n $shim_tree ]]; then rm -rf -- "$shim_tree"; fi
    if [[ -n $stock ]]; then rm -rf -- "$stock"; fi
}
trap cleanup EXIT

# Upstream's files at PATHS (under the AppImage's usr/share/x86sim; a pattern too) into $stock/usr/share/x86sim.
extract_stock() {
    [[ -x $appimage ]] || { echo "$appimage is missing: x86Sim's stock files come from it. Run simyard setup x86sim." >&2; exit 1; }
    [[ -n $stock ]] || stock=$(mktemp -d "$base/tmp/stock.XXXXXX")
    local path
    for path in "$@"; do
        (cd "$stock" && "$appimage" --appimage-extract "usr/share/x86sim/$path" > /dev/null)
    done
    stock_root=$stock/squashfs-root/usr/share/x86sim
}
# Puts upstream's copy of payload file $1 (at $2 under the AppImage's usr/share/x86sim) in place, when it differs
replace_stock() {
    [[ -f $2 ]] || { echo "No $2 in $appimage" >&2; exit 1; }
    cmp -s -- "$2" "$1" && return
    cp -- "$2" "$1.new"
    chmod --reference="$1" -- "$1.new"
    mv -f -- "$1.new" "$1"
}
jit_is_stock() {
    extract_stock "$jit_path"
    cmp -s -- "$stock_root/$jit_path" "$jit"
}
# Upstream's shims (the AppImage's payload/host/) into $stock; their paths under payload/ into stock_shims.
extract_shims() {
    extract_stock "payload/host/*"
    [[ -d $stock_root/payload/host ]] || { echo "No payload/host in $appimage" >&2; exit 1; }
    mapfile -d '' stock_shims < <(cd "$stock_root/payload" && find host -type f -print0)
}
# Whether every shim of the payload is upstream's (a folder setup pruned counts as stock)
shims_are_stock() {
    local file
    extract_shims
    for file in "${stock_shims[@]}"; do
        if [[ -f $payload/$file ]] && ! cmp -s -- "$stock_root/payload/$file" "$payload/$file"; then return 1; fi
    done
}

# Whether a process named $1 belongs to this SIMYARD_HOME (its command line names a path under it). Other homes
# on the machine have their own launchers and may keep their phones running.
running_here() {
    local pid
    for pid in $(pgrep -x "$1"); do
        grep -qaF -e "$base/x86sim/" -e "$base_real/x86sim/" "/proc/$pid/cmdline" 2>/dev/null && return 0
    done
    return 1
}
require_stopped() {
    if running_here launchd_sim || running_here x86sim-boot; then
        echo "Stop running simulator devices before changing the x86Sim launchers." >&2
        exit 1
    fi
}
# Whether x86Sim ${tag#v} is what this home launches: AppRun finished its payload, its links point into it (or out of
# data/app), and the Darling copy it makes there after .complete, when Darling runs without root, is finished too.
payload_in_use() {
    local link target
    for link in cli host linux tools tests darling-prefix; do
        [[ -L $base/x86sim/data/$link ]] || continue
        target=$(readlink -- "$base/x86sim/data/$link")
        [[ $target != app/* || $target == "app/${tag#v}/"* ]] || return 1
    done
    # (AppRun makes darling-prefix last, a link or, in old homes, a folder: without it the setup is unfinished)
    [[ -L $base/x86sim/data/darling-prefix || -d $base/x86sim/data/darling-prefix ]] || return 1
    target=$(readlink -- "$base/x86sim/data/darling-prefix" || true)
    [[ $target != "app/${tag#v}/"* || -f $payload/darling/.x86sim-copied ]]
}
# After an apply that put the whole set in place (shim patches skipped for want of the toolchain count as in place
# here, though status exits 1 for them), with no x86Sim process of this home running: the .orig copies older
# versions of this script made, the payloads of other x86Sim versions (AppRun keeps the one before) with their links,
# and the Cargo registry older versions kept in tools/. Under AppRun's launch lock, so no launcher starts meanwhile.
tidy() {
    local shims dir link
    shims=$(cat "$shim_stamp" 2>/dev/null || echo stock)
    [[ $(cat "$stamp" 2>/dev/null) == "$want" && ( $shims == "$want_shims" || $shims == "skipped $want_shims" ) ]] || return 0
    exec 8> "$base/x86sim/data/.launch.lock"
    flock 8
    if running_here launchd_sim || running_here x86sim-boot || running_here x86sim; then
        echo "Old x86Sim files kept while x86Sim runs in this home: apply again with it stopped to remove them"
    elif ! payload_in_use; then
        echo "Old x86Sim files kept: x86Sim ${tag#v} has not finished setting up this home (simyard setup patches does)"
    else
        rm -f -- "$release"/*.orig "$jit.orig"
        find "$payload/host" -name '*.orig' -delete
        [[ -n ${SIMYARD_CARGO_HOME:-} ]] || rm -rf -- "$base/tools/cargo"
        for dir in "$base"/x86sim/data/app/*/; do
            dir=${dir%/}
            [[ ${dir##*/} != "${tag#v}" ]] || continue
            rm -rf -- "$dir"
            # (AppRun's links into it that this version does not make again, such as v0.10's external)
            for link in "$base"/x86sim/data/*; do
                if [[ -L $link && $(readlink -- "$link") == "app/${dir##*/}/"* ]]; then rm -f -- "$link"; fi
            done
            echo "x86Sim ${dir##*/}: removed, this home runs ${tag#v}"
        done
    fi
    exec 8>&-
}

if [[ $action != check ]]; then
    [[ -f $payload/.complete && -d $release ]] || { echo "Run simyard setup patches to initialize the AppImage." >&2; exit 1; }
    [[ -x $appimage ]] || { echo "$appimage is missing: x86Sim's stock files come from it. Run simyard setup x86sim." >&2; exit 1; }
    mkdir -p "$base/x86sim"
    exec 9>"$base/x86sim/.patch.lock"
    flock 9
fi
launchers_current=false
if [[ $action == apply && $(cat "$stamp" 2>/dev/null || true) == "$want" ]]; then
    launchers_current=true
    if [[ $have_shims == "$want_shims" ]] || { [[ $have_shims == "skipped $want_shims" ]] && ! find_shim_toolchain; }; then
        echo "x86Sim patches are current"
        [[ $have_shims != skipped* ]] || echo "shim patches skipped (${shims[*]}): run simyard setup xcode, then apply again"
        tidy
        exit
    fi
fi
# (a patched translator or shim without its stamp is what an apply or a revert that stopped half way leaves: revert
# goes on)
if [[ $action == revert && ! -f $stamp && ! -f $shim_stamp ]] && jit_is_stock && shims_are_stock; then
    echo "x86Sim already uses the stock payload"
    exit
fi
if [[ $action != check ]]; then
    require_stopped
fi

# The x86Sim sources of PATHS at the pinned tag into DIR, from the source cache when it has the tag
sources_into() {
    local dir=$1
    shift
    if git -C "$source_cache" rev-parse --verify --quiet "refs/tags/$tag^{commit}" >/dev/null 2>&1; then
        git -C "$source_cache" archive "refs/tags/$tag" "$@" | tar -xf - -C "$dir"
    else
        "$scripts/disk-guard.sh" "$base" git clone --depth=1 --branch "$tag" --single-branch "https://github.com/$upstream.git" "$dir"
    fi
}

# One shim built from SRC (its host/<name> dir) into OUT, with upstream's flags for it (build/mac-build-arm64-shims.sh
# at the pinned tag). Prints the payload path it replaces.
build_shim() {
    local name=$1 src=$2 out=$3
    case $name in
    simax)
        (cd "$src" && "${shim_cc[@]}" -O1 -Wall -Wno-unused-function -Wno-deprecated-declarations \
            -Wno-unguarded-availability-new -fobjc-arc -dynamiclib -framework Foundation -framework CoreGraphics \
            -framework QuartzCore -framework UIKit -framework WebKit -o "$out" simax.m simax_engines.m simax_unity.m \
            simax_pixels.m simax_actions.m simax_controls.m simax_lists.m) >&2 || return 1
        echo host/simax/arm64/libsimax.dylib ;;
    openurl)
        # compiled and linked apart: with -g, clang's one-step link runs dsymutil, which the toolchain lacks
        (cd "$src" && "${shim_cc[@]}" -c -O1 -g -Wall -Wno-deprecated-declarations -Wno-unused-command-line-argument -fobjc-arc \
            -o "$out.o" openurl.m &&
            "${shim_cc[@]}" -fobjc-arc -framework Foundation -Wl,-sectcreate,__TEXT,__entitlements,openurl.entitlements \
            -o "$out" "$out.o") >&2 || return 1
        echo host/openurl/arm64/openurl ;;
    *)
        echo "No Linux build of host/$name: add its flags from x86Sim's build/mac-build-arm64-shims.sh" >&2
        return 1 ;;
    esac
}

# Upstream's shims back, for a revert, before a new set and when the shim patches were skipped: every file of the
# payload's host/ that differs from the AppImage's, whatever the stamp says (an install cut off half way leaves
# patched shims without it). A folder setup pruned stays pruned.
restore_shims() {
    local file restored=0
    extract_shims
    for file in "${stock_shims[@]}"; do
        if [[ -f $payload/$file ]] && ! cmp -s -- "$stock_root/payload/$file" "$payload/$file"; then
            replace_stock "$payload/$file" "$stock_root/payload/$file"
            restored=$((restored + 1))
        fi
    done
    rm -f -- "$shim_stamp"
    if (( restored )); then echo "x86Sim shims: upstream's again ($restored files)"; fi
}

# The shim patches' part of check, apply and revert. Phones are stopped by the time it installs anything.
shim_step() {
    if [[ $action == revert || $want_shims == stock ]]; then
        if [[ $action != check ]]; then restore_shims; fi
        return
    fi
    if [[ $have_shims == "$want_shims" && $action != check ]]; then return; fi
    if ! find_shim_toolchain; then
        for patch in "${shim_patches[@]}"; do
            echo "skipped $(basename "$patch" .patch): needs the iOS toolchain, run simyard setup xcode and apply again"
        done
        if [[ $action == apply ]]; then
            restore_shims
            echo "skipped $want_shims" > "$shim_stamp"
        fi
        return
    fi
    shim_tree=$(mktemp -d "$base/tmp/shim-build.XXXXXX")
    sources_into "$shim_tree" "${shims[@]/#/host/}"
    local patch name dest built=()
    for patch in "${shim_patches[@]}"; do git -C "$shim_tree" apply "$patch"; done
    for name in "${shims[@]}"; do
        dest=$(build_shim "$name" "$shim_tree/host/$name" "$shim_tree/$name.built")
        built+=("$name.built" "$dest")
    done
    if [[ $action == check ]]; then return; fi
    restore_shims
    set -- "${built[@]}"
    while (( $# )); do
        cp -- "$shim_tree/$1" "$payload/$2.new"
        chmod --reference="$payload/$2" -- "$payload/$2.new"
        mv -f -- "$payload/$2.new" "$payload/$2"
        shift 2
    done
    echo "$want_shims" > "$shim_stamp"
    echo "x86Sim shims built and installed: ${shims[*]}"
}

# Debian PACKAGES, unpacked into $build/debs (gone with the build folder) and put first on PATH: what the build needs
# and the system lacks, without root.
unpack_debs() {
    local deb
    mkdir -p "$build/debs"
    (cd "$build/debs" && apt-get download "$@" >/dev/null)
    for deb in "$build"/debs/*.deb; do
        "$scripts/disk-guard.sh" "$base" dpkg-deb -x "$deb" "$build/debs"
        rm -- "$deb"
    done
    PATH="$build/debs/usr/bin:$PATH"
}

# libarm64jit.so the way upstream's linux/arm64jit/install.sh builds it (clang, ThinLTO), into $build/jit.
# clang comes from the system, from the Swift toolchain simyard setup installs, or from Debian's clang-NN packages
# (the newest; they keep the plain names in /usr/lib/llvm-NN/bin), in that order; ninja and Boost's headers are
# unpacked from their Debian packages into the build directory when the system has none.
build_jit() {
    local toolchain debs=$build/debs wanted=() boost=()
    for toolchain in "$base"/x86sim/dev/toolchains/swift-*/usr/bin $(printf '%s\n' /usr/lib/llvm-*/bin | sort -t- -k2 -n -r); do
        if ! command -v clang++ >/dev/null && [[ -x $toolchain/clang++ ]]; then PATH="$toolchain:$PATH"; fi
    done
    command -v clang++ >/dev/null || { echo "Install clang and lld (or run simyard setup toolchain) to build the translator patch." >&2; exit 1; }
    command -v ld.lld >/dev/null || echo "No ld.lld next to clang: the translator is built without ThinLTO and runs slower. Install lld." >&2
    command -v ninja >/dev/null || wanted+=(ninja-build)
    if [[ ! -f /usr/include/boost/version.hpp ]]; then
        wanted+=("$(apt-cache depends libboost-dev | awk '$1 == "Depends:" { print $2; exit }')")
        boost=(-DBoost_INCLUDE_DIR="$debs/usr/include")
    fi
    if (( ${#wanted[@]} )); then unpack_debs "${wanted[@]}"; fi
    local dynarmic=$build/external/dynarmic
    git init --quiet "$dynarmic"
    "$scripts/disk-guard.sh" "$base" git -C "$dynarmic" fetch --quiet --depth=1 \
        "https://github.com/$(jq -er '.dynarmic.repo' "$repo/upstream.json").git" "$(jq -er '.dynarmic.sha' "$repo/upstream.json")"
    git -C "$dynarmic" checkout --quiet FETCH_HEAD
    "$scripts/disk-guard.sh" "$base" git -C "$dynarmic" submodule update --quiet --init --depth=1
    if ! { cmake -S "$build/linux/arm64jit" -B "$build/jit" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ "${boost[@]}" &&
        "$scripts/disk-guard.sh" "$base" ninja -C "$build/jit" -j "${CARGO_BUILD_JOBS:-2}" arm64jit; } > "$build/jit.log" 2>&1; then
        tail -n 30 "$build/jit.log" >&2
        exit 1
    fi
}

# Launchers current: only the shims can be due (the toolchain arrived, or they changed)
if $launchers_current; then
    shim_step
    tidy
    exit
fi

if [[ $action != revert ]]; then
    export PATH="$HOME/.cargo/bin:$PATH"
    command -v cargo >/dev/null || { echo "Install Rust with rustup to build the x86Sim patches (distribution packages are usually too old)." >&2; exit 1; }
    build=$(mktemp -d "$base/tmp/patch-build.XXXXXX")
    # Cargo's registry goes with the build folder, unless SIMYARD_CARGO_HOME names one to keep
    export CARGO_HOME="${SIMYARD_CARGO_HOME:-$build/cargo}"
    sources_into "$build" "${sources[@]}"
    for patch in "${launcher_patches[@]}"; do
        git -C "$build" apply --check "$patch"
        git -C "$build" apply "$patch"
    done
    # (after the sources: a clone wants an empty folder)
    if ! command -v cmake >/dev/null; then
        unpack_debs cmake cmake-data libjsoncpp26 librhash1 libarchive13t64
        export LD_LIBRARY_PATH="$build/debs/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        CMAKE_ROOT=$(printf '%s\n' "$build"/debs/usr/share/cmake-* | tail -n 1)
        export CMAKE_ROOT
    fi
    args=()
    for bin in "${bins[@]}"; do args+=(--bin "$bin"); done
    "$scripts/disk-guard.sh" "$base" env CARGO_TARGET_DIR="$build/target" \
        cargo build --locked --jobs "${CARGO_BUILD_JOBS:-2}" --release \
        --manifest-path "$build/tools/launcher/Cargo.toml" "${args[@]}"
    if $builds_jit; then build_jit; fi
    if [[ $action == check ]]; then
        shim_step
        exit
    fi
fi

require_stopped

stage=$(mktemp -d "$(dirname "$release")/.simyard-release.XXXXXX")
"$scripts/disk-guard.sh" "$base" cp -a --reflink=auto "$release/." "$stage/"
for bin in "${bins[@]}"; do
    dest=$stage/$bin
    if [[ $action == revert ]]; then
        extract_stock "payload/tools/launcher/target/release/$bin"
        replace_stock "$dest" "$stock_root/payload/tools/launcher/target/release/$bin"
    else
        [[ -x $build/target/release/$bin && -x $dest ]]
        cp -a -- "$build/target/release/$bin" "$dest"
    fi
done
if [[ $action == revert ]]; then
    rm -f -- "$stage/.simyard-patches"
else
    printf '%s\n' "$want" > "$stage/.simyard-patches"
fi
# The stock translator, fetched before the stamp goes in: without it nothing changes
if [[ $action == revert ]] || ! $builds_jit; then
    extract_stock "$jit_path"
    [[ -f $stock_root/$jit_path ]] || { echo "No $jit_path in $appimage" >&2; exit 1; }
fi
require_stopped
if [[ $action == apply ]] && $builds_jit; then
    cp -- "$build/jit/libarm64jit.so" "$jit.new"
    mv -f -- "$jit.new" "$jit"
fi
mv --exchange --no-copy -T -- "$stage" "$release"
# The stock translator again: on revert, or when the patch set no longer touches it.
if [[ $action == revert ]] || ! $builds_jit; then replace_stock "$jit" "$stock_root/$jit_path"; fi
shim_step
if [[ $action == apply ]]; then tidy; fi
echo "x86Sim $action complete"

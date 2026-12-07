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
set -euo pipefail

scripts=$(dirname "$(realpath "$0")")
repo=$(dirname "$scripts")
base=${SIMYARD_HOME:-$HOME/.local/share/simyard}
tag=$(jq -er '.x86sim.release' "$repo/upstream.json")
upstream=$(jq -er '.x86sim.repo' "$repo/upstream.json")
source_cache=$base/src/x86sim
payload=$base/x86sim/data/app/${tag#v}
release=$payload/tools/launcher/target/release
stamp=$release/.simyard-patches
bins=(x86sim x86sim-aot x86sim-ctl x86sim-mcp x86sim-serve)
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
jit=$payload/darling/libexec/darling/usr/libexec/darling/libarm64jit.so
sources=(build cli tools/launcher)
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

if [[ $action == status ]]; then
    have=$(cat "$stamp" 2>/dev/null || echo stock)
    printf 'x86Sim %s, patch set %s\n' "$tag" "$have"
    if [[ $have_shims != stock || $want_shims != stock ]]; then printf 'shims (%s): %s\n' "${shims[*]}" "${have_shims%% *}"; fi
    [[ $have == "$want" && $have_shims == "$want_shims" ]]
    exit
fi

if [[ $action != check ]]; then
    [[ -f $payload/.complete && -d $release ]] || { echo "Run simyard setup patches to initialize the AppImage." >&2; exit 1; }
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
        exit
    fi
fi
# (a patched translator without the stamp is what an apply or a revert that stopped half way leaves: revert goes on)
if [[ $action == revert && ! -f $stamp && ! -f $jit.orig && ! -f $shim_stamp ]]; then
    echo "x86Sim already uses the stock payload"
    exit
fi

# Whether a process named $1 belongs to this SIMYARD_HOME (its command line names a path under it). Other homes
# on the machine have their own launchers and may keep their phones running.
running_here() {
    local pid
    for pid in $(pgrep -x "$1"); do
        grep -qaF "$base/x86sim/" "/proc/$pid/cmdline" 2>/dev/null && return 0
    done
    return 1
}
require_stopped() {
    if running_here launchd_sim || running_here x86sim-boot; then
        echo "Stop running simulator devices before changing the x86Sim launchers." >&2
        exit 1
    fi
}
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

# Upstream's shims back (each .orig), for a revert, before a new set and when the shim patches were skipped
restore_shims() {
    local orig
    while IFS= read -r -d '' orig; do mv -f -- "$orig" "${orig%.orig}"; done < <(find "$payload/host" -name '*.orig' -print0)
    rm -f -- "$shim_stamp"
}

# The shim patches' part of check, apply and revert. Phones are stopped by the time it installs anything.
shim_step() {
    if [[ $action == revert || $want_shims == stock ]]; then
        if [[ $action != check && $have_shims != stock ]]; then
            restore_shims
            echo "x86Sim shims: upstream's again"
        fi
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
        cp -a -- "$payload/$2" "$payload/$2.orig"
        cp -- "$shim_tree/$1" "$payload/$2.new"
        chmod --reference="$payload/$2.orig" -- "$payload/$2.new"
        mv -f -- "$payload/$2.new" "$payload/$2"
        shift 2
    done
    echo "$want_shims" > "$shim_stamp"
    echo "x86Sim shims built and installed: ${shims[*]}"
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
    if (( ${#wanted[@]} )); then
        mkdir -p "$debs"
        (cd "$debs" && apt-get download "${wanted[@]}" >/dev/null)
        for deb in "$debs"/*.deb; do
            "$scripts/disk-guard.sh" "$base" dpkg-deb -x "$deb" "$debs"
            rm -- "$deb"
        done
        PATH="$debs/usr/bin:$PATH"
    fi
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

mkdir -p "$base/tmp"
build=
stage=
shim_tree=
cleanup() {
    if [[ -n $build ]]; then rm -rf -- "$build"; fi
    if [[ -n $stage ]]; then rm -rf -- "$stage"; fi
    if [[ -n $shim_tree ]]; then rm -rf -- "$shim_tree"; fi
}
trap cleanup EXIT
# Launchers current: only the shims can be due (the toolchain arrived, or they changed)
if $launchers_current; then
    shim_step
    exit
fi

if [[ $action != revert ]]; then
    export PATH="$HOME/.cargo/bin:$base/tools/debian/usr/bin:$PATH"
    if [[ -d $base/tools/debian/usr/lib/x86_64-linux-gnu ]]; then
        export LD_LIBRARY_PATH="$base/tools/debian/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    fi
    if [[ -d $base/tools/debian/usr/share/cmake-3.31 ]]; then
        export CMAKE_ROOT="$base/tools/debian/usr/share/cmake-3.31"
    fi
    export CARGO_HOME="${SIMYARD_CARGO_HOME:-$base/tools/cargo}"
    command -v cargo >/dev/null || { echo "Install Rust with rustup to build the x86Sim patches (distribution packages are usually too old)." >&2; exit 1; }
    command -v cmake >/dev/null || { echo "Install CMake to build the x86Sim patches." >&2; exit 1; }

    build=$(mktemp -d "$base/tmp/patch-build.XXXXXX")
    sources_into "$build" "${sources[@]}"
    for patch in "${launcher_patches[@]}"; do
        git -C "$build" apply --check "$patch"
        git -C "$build" apply "$patch"
    done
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
if [[ $action == revert ]] && compgen -G "$base/x86sim/data/var/device-a64-*/data.lower" >/dev/null; then
    echo "Remove copy-on-write pool members with the patched launcher before reverting." >&2
    exit 1
fi

stage=$(mktemp -d "$(dirname "$release")/.simyard-release.XXXXXX")
"$scripts/disk-guard.sh" "$base" cp -a --reflink=auto "$release/." "$stage/"
for bin in "${bins[@]}"; do
    dest=$stage/$bin
    if [[ $action == revert ]]; then
        if [[ -f $dest.orig ]]; then mv -f -- "$dest.orig" "$dest"; fi
    else
        [[ -x $build/target/release/$bin && -x $dest ]]
        if [[ ! -f $dest.orig ]]; then cp -a -- "$dest" "$dest.orig"; fi
        cp -a -- "$build/target/release/$bin" "$dest"
    fi
done
if [[ $action == revert ]]; then
    rm -f -- "$stage/.simyard-patches"
else
    printf '%s\n' "$want" > "$stage/.simyard-patches"
fi
require_stopped
if [[ $action == apply ]] && $builds_jit; then
    if [[ ! -f $jit.orig ]]; then cp -a -- "$jit" "$jit.orig"; fi
    cp -- "$build/jit/libarm64jit.so" "$jit.new"
    mv -f -- "$jit.new" "$jit"
fi
mv --exchange --no-copy -T -- "$stage" "$release"
# The stock translator again: on revert, or when the patch set no longer touches it.
if [[ -f $jit.orig ]] && { [[ $action == revert ]] || ! $builds_jit; }; then
    mv -f -- "$jit.orig" "$jit"
fi
shim_step
echo "x86Sim $action complete"

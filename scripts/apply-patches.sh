#!/usr/bin/env bash
# Build the pinned launchers in scratch space. Exchange the entire release
# directory only after every binary is built and its stock copy is staged.
# A patch that touches linux/arm64jit makes this build the translator too
# (libarm64jit.so, against the dynarmic commit pinned in upstream.json). Both
# are staged first and exchanged under a marker file: an apply or revert that
# stops between the exchanges leaves the marker, `status` then fails, and the
# next apply or revert puts the stock payload back from the .orig copies first.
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
want=$(
    printf '%s\n' "$tag"
    # the translator is built against the pinned dynarmic: a new pin is a new install
    if $builds_jit; then jq -er '.dynarmic.repo, .dynarmic.sha' "$repo/upstream.json"; fi
    for patch in "${patches[@]}"; do sha256sum < "$patch"; done
)
want="simyard-v1:$(printf '%s\n' "$want" | sha256sum | cut -d ' ' -f 1)"

# Present from the first exchange of an apply or revert to its last: launchers and translator may not match.
partial=$payload/.simyard-patches-partial

# Whether the install is whole and the translator is the one this patch set wants (patched with a stock copy kept,
# or stock).
installed_whole() {
    [[ ! -e $partial ]] || return 1
    if $builds_jit; then [[ -f $jit.orig ]]; else [[ ! -f $jit.orig ]]; fi
}

if [[ $action == status ]]; then
    have=$(cat "$stamp" 2>/dev/null || echo stock)
    if [[ -e $partial ]]; then have="$have (an apply or revert did not finish: run apply or revert)"; fi
    printf 'x86Sim %s, patch set %s\n' "$tag" "$have"
    [[ $have == "$want" ]] && installed_whole
    exit
fi

if [[ $action != check ]]; then
    [[ -f $payload/.complete && -d $release ]] || { echo "Run simyard setup patches to initialize the AppImage." >&2; exit 1; }
    mkdir -p "$base/x86sim"
    exec 9>"$base/x86sim/.patch.lock"
    flock 9
fi
if [[ $action == apply && $(cat "$stamp" 2>/dev/null || true) == "$want" ]] && installed_whole; then
    echo "x86Sim patches are current"
    exit
fi
if [[ $action == revert && ! -f $stamp && ! -f $jit.orig && ! -e $partial ]]; then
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
jit_new=
cleanup() {
    if [[ -n $build ]]; then rm -rf -- "$build"; fi
    if [[ -n $stage ]]; then rm -rf -- "$stage"; fi
    # a staged translator that was not installed, or the one it replaced (the stock one stays as .orig)
    if [[ -n $jit_new ]]; then rm -f -- "$jit_new"; fi
}
trap cleanup EXIT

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
    if git -C "$source_cache" rev-parse --verify --quiet "refs/tags/$tag^{commit}" >/dev/null 2>&1; then
        git -C "$source_cache" archive "refs/tags/$tag" "${sources[@]}" | tar -xf - -C "$build"
    else
        "$scripts/disk-guard.sh" "$base" git clone --depth=1 --branch "$tag" --single-branch "https://github.com/$upstream.git" "$build"
    fi
    for patch in "${patches[@]}"; do
        git -C "$build" apply --check "$patch"
        git -C "$build" apply "$patch"
    done
    args=()
    for bin in "${bins[@]}"; do args+=(--bin "$bin"); done
    "$scripts/disk-guard.sh" "$base" env CARGO_TARGET_DIR="$build/target" \
        cargo build --locked --jobs "${CARGO_BUILD_JOBS:-2}" --release \
        --manifest-path "$build/tools/launcher/Cargo.toml" "${args[@]}"
    if $builds_jit; then build_jit; fi
    if [[ $action == check ]]; then exit; fi
fi

require_stopped
if [[ $action == revert ]] && compgen -G "$base/x86sim/data/var/device-a64-*/data.lower" >/dev/null; then
    echo "Remove copy-on-write pool members with the patched launcher before reverting." >&2
    exit 1
fi

# The stock launchers and translator again, from their .orig copies, under the marker. Run again after an
# interruption it goes on: whatever is already back has no .orig left.
restore_stock() {
    : > "$partial"
    stage=$(mktemp -d "$(dirname "$release")/.simyard-release.XXXXXX")
    "$scripts/disk-guard.sh" "$base" cp -a --reflink=auto "$release/." "$stage/"
    for bin in "${bins[@]}"; do
        if [[ -f $stage/$bin.orig ]]; then mv -f -- "$stage/$bin.orig" "$stage/$bin"; fi
    done
    rm -f -- "$stage/.simyard-patches"
    require_stopped
    mv --exchange --no-copy -T -- "$stage" "$release"
    if [[ -f $jit.orig ]]; then mv -f -- "$jit.orig" "$jit"; fi
    rm -f -- "$partial"
}

if [[ $action == revert ]]; then
    restore_stock
    echo "x86Sim revert complete"
    exit
fi
if [[ -e $partial ]]; then
    echo "An earlier apply or revert did not finish: putting the stock payload back first." >&2
    restore_stock
    rm -rf -- "$stage"
fi

stage=$(mktemp -d "$(dirname "$release")/.simyard-release.XXXXXX")
"$scripts/disk-guard.sh" "$base" cp -a --reflink=auto "$release/." "$stage/"
for bin in "${bins[@]}"; do
    dest=$stage/$bin
    [[ -x $build/target/release/$bin && -x $dest ]]
    if [[ ! -f $dest.orig ]]; then cp -a -- "$dest" "$dest.orig"; fi
    cp -a -- "$build/target/release/$bin" "$dest"
done
printf '%s\n' "$want" > "$stage/.simyard-patches"
if $builds_jit; then
    # no .orig: the installed translator is the stock one (restore_stock and the end of an apply keep that true)
    if [[ ! -f $jit.orig ]]; then
        "$scripts/disk-guard.sh" "$base" cp -a -- "$jit" "$jit.orig.tmp"
        mv -f -- "$jit.orig.tmp" "$jit.orig"
    fi
    jit_new=$jit.new
    "$scripts/disk-guard.sh" "$base" cp -- "$build/jit/libarm64jit.so" "$jit_new"
fi
require_stopped
: > "$partial"
if $builds_jit; then mv --exchange --no-copy -T -- "$jit_new" "$jit"; fi
mv --exchange --no-copy -T -- "$stage" "$release"
# the stock translator again when this patch set does not touch it
if ! $builds_jit && [[ -f $jit.orig ]]; then mv -f -- "$jit.orig" "$jit"; fi
rm -f -- "$partial"
echo "x86Sim $action complete"

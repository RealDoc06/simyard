#!/usr/bin/env bash
# Build the pinned launchers in scratch space. Exchange the entire release
# directory only after every binary is built and its stock copy is staged.
# A patch that touches linux/arm64jit makes this build the translator too
# (libarm64jit.so, against the dynarmic commit pinned in upstream.json); both
# swaps are staged ahead of time and rolled back if the second exchange fails,
# so launchers and translator stay matched.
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
    for patch in "${patches[@]}"; do sha256sum < "$patch"; done
)
want="simyard-v1:$(printf '%s\n' "$want" | sha256sum | cut -d ' ' -f 1)"

jit_state_matches() {
    if $builds_jit; then
        [[ -f $jit.orig && ! -f $jit.new ]]
    else
        [[ ! -f $jit.orig && ! -f $jit.new ]]
    fi
}

if [[ $action == status ]]; then
    have=$(cat "$stamp" 2>/dev/null || echo stock)
    printf 'x86Sim %s, patch set %s\n' "$tag" "$have"
    [[ $have == "$want" ]] && jit_state_matches
    exit
fi

if [[ $action != check ]]; then
    [[ -f $payload/.complete && -d $release ]] || { echo "Run simyard setup patches to initialize the AppImage." >&2; exit 1; }
    mkdir -p "$base/x86sim"
    exec 9>"$base/x86sim/.patch.lock"
    flock 9
fi
if [[ $action == apply && $(cat "$stamp" 2>/dev/null || true) == "$want" ]] && jit_state_matches; then
    echo "x86Sim patches are current"
    exit
fi
# (a patched translator without the stamp is what an apply or a revert that stopped half way leaves: revert goes on)
if [[ $action == revert && ! -f $stamp && ! -f $jit.orig && ! -f $jit.new ]]; then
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
jit_orig_tmp=
rollback_jit_orig=false
cleanup() {
    if [[ -n $build ]]; then rm -rf -- "$build"; fi
    if [[ -n $stage ]]; then rm -rf -- "$stage"; fi
    if [[ -n $jit_new ]]; then rm -f -- "$jit_new"; fi
    if [[ -n $jit_orig_tmp ]]; then rm -f -- "$jit_orig_tmp"; fi
    if $rollback_jit_orig; then rm -f -- "$jit.orig"; fi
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
if [[ $action == apply ]] && $builds_jit; then
    if [[ ! -f $jit.orig ]]; then
        jit_orig_tmp=$jit.orig.tmp
        "$scripts/disk-guard.sh" "$base" cp -a -- "$jit" "$jit_orig_tmp"
        mv -f -- "$jit_orig_tmp" "$jit.orig"
        jit_orig_tmp=
        rollback_jit_orig=true
    fi
    jit_new=$jit.new
    "$scripts/disk-guard.sh" "$base" cp -- "$build/jit/libarm64jit.so" "$jit_new"
    require_stopped
    mv --exchange --no-copy -T -- "$jit_new" "$jit"
    if ! mv --exchange --no-copy -T -- "$stage" "$release"; then
        mv --exchange --no-copy -T -- "$jit_new" "$jit" || true
        exit 1
    fi
    rollback_jit_orig=false
else
    require_stopped
    mv --exchange --no-copy -T -- "$stage" "$release"
    # The stock translator again: on revert, or when the patch set no longer touches it.
    if [[ -f $jit.orig ]]; then
        if ! mv -f -- "$jit.orig" "$jit"; then
            mv --exchange --no-copy -T -- "$stage" "$release" || true
            exit 1
        fi
    fi
    rm -f -- "$jit.new"
fi
echo "x86Sim $action complete"

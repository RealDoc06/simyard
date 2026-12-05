#!/usr/bin/env bash
# Build the pinned launchers in scratch space. Exchange the entire release
# directory only after every binary is built and its stock copy is staged.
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

if [[ $action == status ]]; then
    have=$(cat "$stamp" 2>/dev/null || echo stock)
    printf 'x86Sim %s, patch set %s\n' "$tag" "$have"
    [[ $have == "$want" ]]
    exit
fi

if [[ $action != check ]]; then
    [[ -f $payload/.complete && -d $release ]] || { echo "Run simyard setup patches to initialize the AppImage." >&2; exit 1; }
    mkdir -p "$base/x86sim"
    exec 9>"$base/x86sim/.patch.lock"
    flock 9
fi
if [[ $action == apply && $(cat "$stamp" 2>/dev/null || true) == "$want" ]]; then
    echo "x86Sim patches are current"
    exit
fi
if [[ $action == revert && ! -f $stamp ]]; then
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

mkdir -p "$base/tmp"
build=
stage=
cleanup() {
    if [[ -n $build ]]; then rm -rf -- "$build"; fi
    if [[ -n $stage ]]; then rm -rf -- "$stage"; fi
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
        git -C "$source_cache" archive "refs/tags/$tag" build cli tools/launcher | tar -xf - -C "$build"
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
require_stopped
mv --exchange --no-copy -T -- "$stage" "$release"
echo "x86Sim $action complete"

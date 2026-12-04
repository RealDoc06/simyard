#!/usr/bin/env bash
# Reproducibly builds upstreamable patches in patches/*.patch against the read-only x86Sim reference clone and
# overlays only the changed launcher binaries onto the unpacked AppImage payload under
# ~/.local/share/simyard/x86sim/data/app/<version>. Never edits the AppImage or the reference clone.
set -euo pipefail
umask 022

usage() { echo "Usage: $0 [apply|revert|status]" >&2; exit 2; }
action=${1:-apply}
case $action in apply|revert|status) ;; *) usage ;; esac

scripts=$(dirname "$(realpath "$0")")
repo=$(realpath "$scripts/..")
base=${SIMYARD_HOME:-$HOME/.local/share/simyard}
version=$(jq -er '.x86sim.release | ltrimstr("v")' "$repo/upstream.json")
src=$base/src/x86sim
payload=$base/x86sim/data/app/$version
target_dir=$payload/tools/launcher/target/release
stamp=$target_dir/.simyard-patches
guard=$scripts/disk-guard.sh
build_root=$base/tmp/patch-build.$$
bins=(x86sim x86sim-aot x86sim-ctl x86sim-mcp)

shopt -s nullglob
patches=("$repo"/patches/*.patch)

patch_hash() {
    if (( ${#patches[@]} == 0 )); then
        printf 'none\n'
        return
    fi
    sha256sum "${patches[@]}" | sha256sum | awk '{print $1}'
}

case $action in
    status)
        want=$(patch_hash)
        have=$(cat "$stamp" 2>/dev/null || echo "unpatched")
        printf 'version=%s patches=%d want=%s have=%s\n' "$version" "${#patches[@]}" "$want" "$have"
        [[ $want == "$have" ]]
        exit $?
        ;;
    revert)
        for b in "${bins[@]}"; do
            if [[ -f $target_dir/$b.orig ]]; then
                mv -f -- "$target_dir/$b.orig" "$target_dir/$b"
                printf 'Reverted %s\n' "$b"
            fi
        done
        rm -f -- "$stamp"
        exit 0
        ;;
esac

[[ -f $payload/.complete ]] || { echo "apply-patches: unpacked payload missing at $payload" >&2; exit 1; }
[[ -d $src/tools/launcher ]] || { echo "apply-patches: reference clone missing at $src" >&2; exit 1; }
(( ${#patches[@]} > 0 )) || { echo "apply-patches: no patches in $repo/patches" >&2; exit 0; }

want=$(patch_hash)
if [[ -f $stamp && $(cat "$stamp") == "$want" ]]; then
    echo "apply-patches: already up to date ($want)"
    exit 0
fi

export PATH="$HOME/.cargo/bin:$base/tools/debian/usr/bin:$PATH"
if [[ -d $base/tools/debian/usr/lib/x86_64-linux-gnu ]]; then
    export LD_LIBRARY_PATH="$base/tools/debian/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi
if [[ -d $base/tools/debian/usr/share/cmake-3.31 ]]; then
    export CMAKE_ROOT="$base/tools/debian/usr/share/cmake-3.31"
fi
command -v cargo >/dev/null || { echo "apply-patches: cargo not found" >&2; exit 1; }
command -v cmake >/dev/null || { echo "apply-patches: cmake not found" >&2; exit 1; }

target_cache=${CARGO_TARGET_DIR:-$build_root/target}
cleanup() { rm -rf -- "$build_root"; }
trap cleanup EXIT

rm -rf -- "$build_root"
mkdir -p "$build_root/tools"
cp -a "$src/tools/launcher" "$build_root/tools/launcher"
ln -s "$src/build" "$build_root/build"
ln -s "$src/cli" "$build_root/cli"

for p in "${patches[@]}"; do
    printf 'Applying %s\n' "$(basename "$p")"
    patch -d "$build_root" -p1 --batch --forward < "$p"
done

# Build only the changed launcher binaries (not x86sim-serve or Darling), under the disk guard.
args=()
for b in "${bins[@]}"; do
    args+=(--bin "$b")
done
"$guard" "$base" env \
    CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-4}" \
    CARGO_TARGET_DIR="$target_cache" \
    cargo build --manifest-path "$build_root/tools/launcher/Cargo.toml" --release "${args[@]}"

for b in "${bins[@]}"; do
    built=$target_cache/release/$b
    dest=$target_dir/$b
    [[ -x $built ]] || { echo "apply-patches: missing built binary $built" >&2; exit 1; }
    if [[ ! -f $dest.orig ]]; then
        cp -a -- "$dest" "$dest.orig"
    fi
    cp -a -- "$built" "$dest.new"
    mv -f -- "$dest.new" "$dest"
done

printf '%s\n' "$want" > "$stamp"
echo "apply-patches: overlaid ${#bins[@]} patched binaries into $target_dir ($want)"

#!/usr/bin/env bash
set -euo pipefail
umask 022

usage() { echo "Usage: $0 {install|mount|unmount|rm} BUILD" >&2; exit 2; }
fail() { echo "runtime: $*" >&2; exit 1; }

[[ $# == 2 && $2 =~ ^[0-9]+[A-Z][0-9]+[a-z]?$ ]] || usage
action=$1 build=$2
case $action in install|mount|unmount|rm) ;; *) usage ;; esac

# simyard passes its home resolved; unset means the default, as there. Empty or relative is refused: it would
# name a different folder here than in the caller.
base=${SIMYARD_HOME-$HOME/.local/share/simyard}
[[ $base == /* ]] || fail "SIMYARD_HOME must be an absolute path (it is '$base')"
base=$(realpath -m -- "$base")
x86sim=$base/x86sim
scripts=$(dirname "$(realpath "$0")")
x86sim_version=$(jq -er '.x86sim.release | ltrimstr("v")' "$scripts/../upstream.json")
export TMPDIR=$base/tmp X86SIM_DATA=$x86sim/data X86SIM_CACHE=$x86sim/cache
export X86SIM_APPLESIM=$X86SIM_DATA/applesim X86SIM_DARLING_MODE=userns
export XDG_CONFIG_HOME=$x86sim/xdg-config XDG_CACHE_HOME=$x86sim/xdg-cache
export PATH="$base/tools/apfs-build:$base/tools/debian/usr/bin:$PATH"
app=$x86sim/x86sim-$x86sim_version-x86_64.AppImage
bin=$X86SIM_DATA/app/$x86sim_version/bin
store=$X86SIM_DATA/runtimes
staging=$store/.install-$build
guard=$scripts/disk-guard.sh
catalogue=https://devimages-cdn.apple.com/downloads/xcode/simulators/index2.dvtdownloadableindex

# rm acts through these folders. Each must be itself, not a symbolic link or behind one, before anything changes:
# a linked one would hand another home's runtime, mounts or holders to the removal.
if [[ $action == rm ]]; then
    for dir in "$x86sim" "$X86SIM_DATA" "$store" "$X86SIM_CACHE" "$X86SIM_CACHE/simyard-userns" "$TMPDIR"; do
        [[ $(realpath -m -- "$dir") == "$dir" ]] || fail "refusing to remove through $dir: it is a symbolic link or behind one"
    done
fi

mkdir -p "$TMPDIR" "$store"
# Serialize runtime changes on this filesystem, including their disk-space checks.
exec 9>"$TMPDIR/runtime.lock"
flock 9

guarded() { "$guard" "$store" "$@" 9>&-; }

shopt -s nullglob
runtimes=("$store"/ios-*-"$build"-arm64)
case ${#runtimes[@]} in
    0)
        case $action in
            unmount) exit 0 ;;
            rm) rm -rf -- "$staging"; exit 0 ;;
            mount) fail "$build is not installed" ;;
        esac
        version=$(guarded curl -fsSL --retry 2 "$catalogue" | python3 -c '
import plistlib
import re
import sys

build = sys.argv[1]
for entry in plistlib.loads(sys.stdin.buffer.read())["downloadables"]:
    version = entry.get("simulatorVersion", {})
    if (entry.get("category") == "simulator"
        and entry.get("platform") == "com.apple.platform.iphoneos"
        and entry.get("downloadMethod") == "mobileAsset"
        and "arm64" in (entry.get("architectures") or ["arm64"])
        and version.get("buildUpdate") == build
        and re.fullmatch(r"[0-9]+(?:\.[0-9]+)*", version.get("version", ""))):
        print(version["version"])
        break
else:
    raise SystemExit(f"Build {build} is missing from the iOS MobileAsset catalogue")
' "$build")
        runtime=$store/ios-$version-$build-arm64
        ;;
    1)
        runtime=${runtimes[0]}
        version=${runtime##*/ios-}
        version=${version%-"$build"-arm64}
        ;;
    *) fail "multiple runtime directories for $build" ;;
esac
dmg=$runtime/runtime.dmg

space_for() {
    local available writable
    available=$(df -B1 --output=avail -- "$store" | tail -n 1)
    writable=$((available - 9000000000))
    (( writable >= $1 )) ||
        fail "$1 bytes of writes would breach the disk guard ($available bytes free)"
    printf '%d\n' "$writable"
}

# Apple's archive is never stored: the download, its decryption (src/aea.ts) and the unpacking run as one
# pipeline, so an install needs room for the image inside (about the download's size) and nothing else.
# A failed, interrupted or killed install leaves no staging. Its writers stop first (`writer`): they hold the
# runtime lock as long as they run, and die with this script (pdeathsig), so a retry never meets one of them.
writer=
drop_staging() {
    if [[ -n $writer ]]; then
        kill -TERM "$writer" 2>/dev/null || true
        wait "$writer" 2>/dev/null || true
    fi
    rm -rf -- "$staging"
}

make_dmg() {
    rm -rf -- "$staging"
    if [[ -s $dmg ]]; then return; fi
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap drop_staging EXIT
    mkdir -p "$staging"
    local query asset size limit key url
    query=$(jq -nc --arg build "$build" --arg version "$version" '{
        AssetAudience: "02d8e57e-dd1c-4090-aa50-b4ed2aef0062",
        AssetType: "com.apple.MobileAsset.iOSSimulatorRuntime",
        ClientVersion: 2, CertIssuanceDay: "2023-12-10",
        RequestedBuild: $build, Build: $build, BuildVersion: $build,
        SimulatorVersion: $version, ProductVersion: $version
    }')
    asset=$(guarded "$app" x86sim runtime gdmf "$query" |
        jq -ce --arg build "$build" 'first(.Assets[] | select(.Build == $build))') ||
        fail "Apple GDMF returned no asset for $build"
    size=$(jq -er '._DownloadSize | select(type == "number" and . > 0 and floor == .)' <<< "$asset")
    url=$(jq -er '.__BaseURL + .__RelativePath | select(startswith("https://"))' <<< "$asset")
    key=$(jq -er '.ArchiveDecryptionKey' <<< "$asset")
    limit=$(space_for "$size")
    printf 'Downloading iOS %s (%s), %s bytes.\n' "$version" "$build" "$size" >&2
    local started=$SECONDS
    # Not `guarded`: the writers keep the lock's descriptor. The disk guard stops their process group on TERM.
    # shellcheck disable=SC2016
    AEA_KEY=$key setpriv --pdeathsig TERM -- "$guard" "$store" bash -o pipefail -c '
        node "$1" "$2" "$3" |
            prlimit --fsize="$4:$4" -- "$5" x86sim runtime aa /dev/stdin extract "$6"
    ' runtime-install "$scripts/../src/aea.ts" "$url" "$size" "$limit" "$app" "$staging/bundle" &
    writer=$!
    wait "$writer"
    writer=
    printf 'Downloaded and unpacked in %d s.\n' $((SECONDS - started)) >&2
    local dmgs=("$staging"/bundle/AssetData/Restore/*.dmg)
    [[ ${#dmgs[@]} == 1 && -s ${dmgs[0]} ]] || fail "expected one runtime DMG"
    if [[ -d $runtime ]]; then
        mv -T -- "${dmgs[0]}" "$dmg"
    else
        # simyard ls counts runtime directories, so publish the DMG and directory together.
        mkdir -p "$staging/ready"
        mv -T -- "${dmgs[0]}" "$staging/ready/runtime.dmg"
        mv -T -- "$staging/ready" "$runtime"
    fi
    rm -r -- "$staging"
    trap - EXIT HUP INT TERM
    stat -c '%s %n' "$dmg"
}

# Runs a mount daemon in its own systemd user scope when there is a user manager, so the mount outlives the
# session that started it (a terminal, an agent's cgroup scope). Without one it runs as a plain child.
own_scope() {
    if [[ -S ${XDG_RUNTIME_DIR:-/nonexistent}/bus ]] && command -v systemd-run > /dev/null; then
        systemd-run --user --scope --quiet --collect --slice=x86sim.slice -- "$@"
    else
        "$@"
    fi
}

mount_runtime() {
    [[ -s $dmg ]] || fail "$build is not installed"
    mkdir -p "$runtime"/{apfs,extracted,upper,work}
    if ! mountpoint -q "$runtime/apfs"; then
        own_scope apfs-fuse -o "ro,uid=$(id -u),gid=$(id -g)" "$dmg" "$runtime/apfs" 9>&-
    fi
    local profiles=Library/Developer/CoreSimulator/Profiles/Runtimes
    local roots=("$runtime"/apfs/root/"$profiles"/*.simruntime/Contents/Resources/RuntimeRoot)
    [[ ${#roots[@]} == 1 && -d ${roots[0]} ]] || fail "expected one RuntimeRoot in $build"
    root_link=extracted/${roots[0]#"$runtime/apfs/root/"}
    # x86Sim writes the extracted Metal executable into the runtime tree.
    if ! mountpoint -q "$runtime/extracted"; then
        own_scope fuse-overlayfs \
            -o "lowerdir=$runtime/apfs/root,upperdir=$runtime/upper,workdir=$runtime/work" \
            "$runtime/extracted" 9>&-
    fi
}

check_links() {
    # Match the stock fetcher's translation of absolute links inside RuntimeRoot.
    python3 -c '
import os
from pathlib import Path
import sys

root = Path(sys.argv[1])
checked = changed = 0
relative = None
for line in sys.stdin:
    if line.startswith("Path = "):
        relative = Path(line.removeprefix("Path = ").removesuffix("\n"))
    elif relative is not None and line.startswith("Symbolic Link = "):
        target = line.removeprefix("Symbolic Link = ").removesuffix("\n")
        if not target:
            continue
        if relative.is_absolute() or ".." in relative.parts:
            raise SystemExit(f"Unexpected image path: {relative}")
        path = root / relative
        if "/RuntimeRoot/" in str(relative) and target.startswith("/"):
            depth = len(str(relative).split("/RuntimeRoot/", 1)[1].split("/")) - 1
            target = "../" * depth + target.lstrip("/")
        if not path.is_symlink() or os.readlink(path) != target:
            path.unlink(missing_ok=True)
            path.symlink_to(target)
            changed += 1
        if os.readlink(path) != target:
            raise SystemExit(f"Unexpected symlink target at {path}")
        checked += 1
if not checked:
    raise SystemExit("7-Zip returned no symbolic links")
print(f"Verified {checked} symlinks, with {changed} repairs in the overlay.")
' "$runtime/extracted"
}

# Darling's namespace holders (scripts/userns/bin/darling keeps one per mounted runtime) have their own copy of
# this runtime's mounts. That copy keeps the FUSE daemons alive and the image busy after the unmount below. With
# the runtime's phones stopped nothing uses a holder, and Darling starts a new one when it needs one.
stop_holders() {
    local pidfile pid
    for pidfile in "$X86SIM_CACHE"/simyard-userns/"${runtime##*/}"-*/userns-*.pid; do
        pid=$(cat "$pidfile" 2>/dev/null) || continue
        [[ $pid =~ ^[0-9]+$ && -r /proc/$pid/cmdline ]] || continue
        [[ $(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null) == "sleep 2147483647 " ]] || continue
        grep -qF " $runtime/" "/proc/$pid/mountinfo" 2>/dev/null || continue
        kill "$pid" 2>/dev/null || true
    done
}

# This runtime's apfs-fuse and fuse-overlayfs: their mount point is an argument of their own.
stop_daemons() {
    local pid
    for pid in $(pgrep -x 'apfs-fuse|fuse-overlayfs' || true); do
        if tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null | grep -qxF -e "$runtime/apfs" -e "$runtime/extracted"; then
            kill "$pid" 2>/dev/null || true
        fi
    done
}

unmount_runtime() {
    local attempt unmounted=0
    stop_holders
    if mountpoint -q "$runtime/extracted"; then
        if ! fusermount3 -u "$runtime/extracted" 2>/dev/null; then
            fusermount3 -u -z "$runtime/extracted"
        fi
    fi
    if mountpoint -q "$runtime/apfs"; then
        # The overlay daemon can hold the lower mount briefly after unmounting.
        for attempt in 1 2 3 4 5; do
            if fusermount3 -u "$runtime/apfs" 2>/dev/null; then unmounted=1; break; fi
            sleep 1
        done
        if (( !unmounted )); then
            # Still busy: a mount namespace made while this runtime was mounted (a phone or holder of another
            # runtime) has its own copy of the overlay, which keeps the daemons and the image open. Detach here and
            # stop this runtime's daemons; the copies elsewhere go dead, and nothing there uses them.
            fusermount3 -u -z "$runtime/apfs"
        fi
    fi
    # Also when nothing is mounted any more: a removal stopped after its detach left them running.
    stop_daemons
}

case $action in
    install|mount)
        if [[ $action == install ]]; then make_dmg; fi
        mount_runtime
        if [[ $(readlink "$runtime/RuntimeRoot" || true) != "$root_link" ]]; then
            guarded "$bin/7zz" l -slt -ba "$dmg" | check_links
            ln -sfnT -- "$root_link" "$runtime/RuntimeRoot"
        fi
        printf '%s\n' "$runtime/RuntimeRoot"
        ;;
    unmount) unmount_runtime ;;
    rm)
        # The folders above are checked; these are what rm acts through below them (the mounts, the holders).
        doomed=("$runtime" "$staging" "$X86SIM_CACHE/simyard-userns/${runtime##*/}"-*)
        for path in "${doomed[@]}"; do
            [[ ! -L $path ]] || fail "refusing to remove through $path: it is a symbolic link"
        done
        unmount_runtime
        rm -rf -- "${doomed[@]}"
        ;;
esac

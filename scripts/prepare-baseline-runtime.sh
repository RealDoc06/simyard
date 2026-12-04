#!/usr/bin/env bash
set -euo pipefail
umask 022

base=$HOME/.local/share/simyard
export TMPDIR=$base/tmp X86SIM_DATA=$base/x86sim/data X86SIM_CACHE=$base/x86sim/cache
export X86SIM_APPLESIM=$X86SIM_DATA/applesim X86SIM_DARLING_MODE=userns
app=$base/x86sim/x86sim-0.10.2-x86_64.AppImage
bin=$X86SIM_DATA/app/0.10.2/bin
staging=$TMPDIR/runtime
runtime=$X86SIM_DATA/runtimes/ios-27.2-24B8117-arm64
dmg=$runtime/runtime.dmg
root_in_image='Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 27.2.simruntime/Contents/Resources/RuntimeRoot'
guard=$(dirname "$(realpath "$0")")/disk-guard.sh
mkdir -p "$staging" "$runtime"

require_space() {
    local available
    available=$(df -B1 --output=avail -- "$runtime" | tail -n 1)
    printf 'Available: %d bytes. Projected additional writes: %d bytes.\n' "$available" "$1"
    (( available - $1 >= 9000000000 )) || {
        echo 'The stage would run into the disk guard threshold.' >&2
        exit 1
    }
}

make_dmg() {
    [[ ! -e $dmg ]] || return 0
    cd "$staging"
    # GDMF provides this exact build's URL, transfer size and AEA key without Apple sign-in.
    (umask 077; "$app" x86sim runtime gdmf '{"AssetAudience":"02d8e57e-dd1c-4090-aa50-b4ed2aef0062","AssetType":"com.apple.MobileAsset.iOSSimulatorRuntime","ClientVersion":2,"CertIssuanceDay":"2023-12-10","RequestedBuild":"24B8117","Build":"24B8117","SimulatorVersion":"27.2","ProductVersion":"27.2","BuildVersion":"24B8117"}' > asset.json)
    local asset size have key url
    asset=$(jq -ce '.Assets[] | select(.Build == "24B8117")' asset.json)
    size=$(jq -er '._DownloadSize' <<< "$asset")
    if [[ ! -f runtime.aa ]]; then
        have=$(stat -c %s runtime.aar 2>/dev/null || echo 0)
        if (( have != size )); then
            require_space "$((size - have + 8900000000))"
            url=$(jq -er '.__BaseURL + .__RelativePath' <<< "$asset")
            time "$guard" "$runtime" curl -fsS --retry 2 --max-filesize "$size" -C - -o runtime.aar "$url"
        fi
        [[ $(stat -c %s runtime.aar) == "$size" ]]
        stat -c '%s %n' runtime.aar
        mkdir -p decrypted
        require_space 8900000000
        key=$(jq -er '.ArchiveDecryptionKey' <<< "$asset")
        # Bound each large output as well as polling free space.
        time "$guard" "$runtime" prlimit --fsize=8888320000:8888320000 -- "$bin/ipsw" fw aea runtime.aar -b "$key" -o decrypted
        [[ $(head -c 4 decrypted/runtime) == AA01 ]]
        mv -T -- decrypted/runtime runtime.aa
        stat -c '%s %n' runtime.aa
    fi
    rm -f -- runtime.aar asset.json
    require_space 8900000000
    time "$guard" "$runtime" prlimit --fsize=8888320000:8888320000 -- "$app" x86sim runtime aa runtime.aa extract bundle
    local dmgs
    mapfile -d '' -t dmgs < <(find bundle/AssetData/Restore -type f -name '*.dmg' -print0)
    [[ ${#dmgs[@]} == 1 ]]
    mv -T -- "${dmgs[0]}" "$dmg"
    rm -- runtime.aa
    stat -c '%s %n' "$dmg"
}

mount_runtime() {
    mkdir -p "$runtime"/{apfs,extracted,upper,work}
    if ! mountpoint -q "$runtime/apfs"; then
        apfs-fuse -o "ro,uid=$(id -u),gid=$(id -g)" "$dmg" "$runtime/apfs"
    fi
    # apfs-fuse exposes this image's filesystem under root; 7-Zip omits that component.
    test -d "$runtime/apfs/root/$root_in_image"
    # x86Sim's boot extracts Metal.framework's executable into the runtime tree.
    if ! mountpoint -q "$runtime/extracted"; then
        fuse-overlayfs -o "lowerdir=$runtime/apfs/root,upperdir=$runtime/upper,workdir=$runtime/work" "$runtime/extracted"
    fi
    ln -sfnT -- "extracted/$root_in_image" "$runtime/RuntimeRoot"
}

check_links() {
    # Match the stock fetcher's translation of absolute links inside RuntimeRoot.
    python3 -c '
import os
from pathlib import Path
import sys

root = Path(sys.argv[1])
checked = changed = 0
for line in sys.stdin:
    if line.startswith("Path = "):
        relative = Path(line.removeprefix("Path = ").removesuffix("\n"))
    elif line.startswith("Symbolic Link = "):
        target = line.removeprefix("Symbolic Link = ").removesuffix("\n")
        if not target:
            continue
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

case ${1:-} in
    prepare) make_dmg; mount_runtime; "$guard" "$runtime" "$0" check-links ;;
    mount) mount_runtime ;;
    check-links)
        if [[ $# == 2 ]]; then
            check_links < "$2"
        else
            "$bin/7zz" l -slt -ba "$dmg" | check_links
        fi
        ;;
    unmount)
        if mountpoint -q "$runtime/extracted"; then fusermount3 -u "$runtime/extracted"; fi
        if mountpoint -q "$runtime/apfs"; then
            # The overlay daemon can hold the lower mount briefly after unmounting.
            for attempt in 1 2 3 4 5; do
                if fusermount3 -u "$runtime/apfs" 2>/dev/null; then exit 0; fi
                sleep 1
            done
            fusermount3 -u "$runtime/apfs"
        fi
        ;;
    *) echo "Usage: $0 prepare|mount|unmount" >&2; exit 2 ;;
esac

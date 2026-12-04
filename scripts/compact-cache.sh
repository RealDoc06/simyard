#!/usr/bin/env bash
# Compacts x86Sim arm64 JIT/AOT translation caches (`jc-*`) safely on disk:
#   1. Runs `x86sim-aot --jc <dir> gc` to remove dead legacy `.bin` and orphan cache files.
#   2. With `--prune-chunks`, removes build-time `aot/chunks/*.aotc` once an assembled
#      `.aot` + `.map` + `.idx` image exists (never read at runtime; use with
#      X86SIM_AOT_AUTOUPDATE=0 and X86SIM_APP_AOT=0).
set -euo pipefail

usage() {
	echo "Usage: $0 [--prune-chunks] [--dry-run] [BUILD...]" >&2
	exit 2
}

prune_chunks=0
dry_run=0
builds=()
while [[ $# -gt 0 ]]; do
	case "$1" in
		--prune-chunks) prune_chunks=1; shift ;;
		--dry-run) dry_run=1; shift ;;
		-h|--help) usage ;;
		-*) usage ;;
		*) builds+=("$1"); shift ;;
	esac
done

base="${SIMYARD_HOME:-$HOME/.local/share/simyard}"
cache="$base/x86sim/cache"
data="$base/x86sim/data"
scripts="$(dirname "$(realpath "$0")")"
version="$(jq -er '.x86sim.release | ltrimstr("v")' "$scripts/../upstream.json")"
aot_bin="$data/app/$version/tools/launcher/target/release/x86sim-aot"

if [[ ! -d "$cache" ]]; then
	echo "compact-cache: no cache directory at $cache"
	exit 0
fi

targets=()
if [[ ${#builds[@]} -gt 0 ]]; then
	for b in "${builds[@]}"; do
		d="$cache/jc-$b"
		[[ -d "$d" ]] && targets+=("$d")
	done
else
	for d in "$cache"/jc-*; do
		[[ -d "$d" ]] && targets+=("$d")
	done
fi

if [[ ${#targets[@]} -eq 0 ]]; then
	echo "compact-cache: no jc-* directories found under $cache"
	exit 0
fi

total_before=0
total_after=0

for jc in "${targets[@]}"; do
	name="$(basename "$jc")"
	before="$(du -sB1 "$jc" | awk '{print $1}')"
	total_before=$((total_before + before))

	if [[ "$dry_run" == "1" ]]; then
		bin_bytes="$(find "$jc" -maxdepth 1 -name '*.bin' -printf '%s\n' 2>/dev/null | awk '{s+=$1} END{print s+0}')"
		chunk_bytes=0
		if [[ "$prune_chunks" == "1" && -d "$jc/aot/chunks" ]]; then
			chunk_bytes="$(du -sB1 "$jc/aot/chunks" | awk '{print $1}')"
		fi
		echo "$name: current=$((before / 1048576)) MB, legacy .bin=$((bin_bytes / 1048576)) MB, chunks=$((chunk_bytes / 1048576)) MB (dry-run)"
		total_after=$((total_after + before))
		continue
	fi

	build="${name#jc-}"
	dev=""
	for d in "$data"/var/device-a64-*; do
		[[ -f "$d/runtime" ]] || continue
		rt="$(tr -d '\r\n' < "$d/runtime")"
		if [[ "$rt" == *"$build"* && -d "$data/runtimes/$rt/RuntimeRoot/sbin" ]]; then
			dev="$d"
			break
		fi
	done

	if [[ -x "$aot_bin" && -n "$dev" ]]; then
		X86SIM_ROOT="$data" X86SIM_SCRATCH="$cache" "$aot_bin" --device "$dev" --jc "$jc" gc || true
	fi

	# If legacy pre-AOT *.bin files remain after gc while an assembled .aot exists, prune them too.
	has_aot=0
	if compgen -G "$jc/*.aot" >/dev/null; then
		has_aot=1
	fi

	if [[ "$has_aot" == "1" ]]; then
		find "$jc" -maxdepth 1 -type f -name '*.bin' -delete
	fi

	if [[ "$prune_chunks" == "1" && "$has_aot" == "1" && -d "$jc/aot/chunks" ]]; then
		find "$jc/aot/chunks" -type f -name '*.aotc' -delete
	fi

	after="$(du -sB1 "$jc" | awk '{print $1}')"
	total_after=$((total_after + after))
	freed=$((before - after))
	echo "$name: $((before / 1048576)) MB -> $((after / 1048576)) MB (freed $((freed / 1048576)) MB)"
done

total_freed=$((total_before - total_after))
echo "compact-cache: total $((total_before / 1048576)) MB -> $((total_after / 1048576)) MB (freed $((total_freed / 1048576)) MB)"

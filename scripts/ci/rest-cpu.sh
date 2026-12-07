#!/usr/bin/env bash
# What a stock simulator's processes cost at rest, as the reference for simyard's held-phone CPU
# (docs/BENCHMARKS.md): a fresh iPhone 17 Pro settles 10 minutes at Home, then every process under its
# launchd_sim is sampled once a second for 5 minutes at Home and for 5 minutes with Settings in front.
# Output in rest-cpu/: the raw samples, a per-process summary, the services' log lines and crash reports.
set -euo pipefail
sudo xcode-select -s /Applications/Xcode_27.2.app/Contents/Developer
phone=$(xcrun simctl create simyard-rest-cpu com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
    com.apple.CoreSimulator.SimRuntime.iOS-27-2)
trap 'xcrun simctl delete "$phone"' EXIT
mkdir rest-cpu
start=$(date '+%Y-%m-%d %H:%M:%S')
xcrun simctl boot "$phone"
xcrun simctl bootstatus "$phone" -b
{
    echo "machine: $(sysctl -n machdep.cpu.brand_string), $(sysctl -n hw.ncpu) cores, $(($(sysctl -n hw.memsize) >> 30)) GB"
    echo "xcode: $(xcodebuild -version | tr '\n' ' ')"
} > rest-cpu/summary.txt
sleep 600

# Samples for $2 seconds into rest-cpu/$1.tsv (epoch, pid, cpu seconds, command), then appends to the summary each
# command's CPU seconds per minute and how many processes it ran as. A process that starts inside the window counts
# from 0, so restarts show as extra processes with their whole CPU.
sample() {
    local out="rest-cpu/$1.tsv" root
    root=$(pgrep -f "launchd_sim .*$phone" | head -1)
    SECONDS=0
    while (( SECONDS < $2 )); do
        ps -axo pid=,ppid=,time=,comm= | awk -v root="$root" -v now="$(date +%s)" '
            { pid[NR] = $1; parent[$1] = $2; cpu[$1] = $3; $1 = $2 = $3 = ""; sub(/^ +/, ""); name[pid[NR]] = $0 }
            END {
                for (i = 1; i <= NR; i++) {
                    p = pid[i]
                    for (a = p; a != root && a in parent && a > 1; a = parent[a]) {}
                    if (a != root || p == root) continue
                    n = split(cpu[p], t, /[-:]/); s = 0
                    for (j = 1; j <= n; j++) s = s * (j == 2 && cpu[p] ~ /-/ ? 24 : 60) + t[j]
                    printf "%s\t%s\t%.2f\t%s\n", now, p, s, name[p]
                }
            }' >> "$out"
        sleep 1
    done
    {
        echo
        echo "$1: $2 s, CPU seconds per minute, processes, command"
        awk -F'\t' -v window="$2" '
            NR == 1 { first = $1 }
            { if (!($2 in from)) from[$2] = ($1 == first ? $3 : 0); to[$2] = $3; sub(/.*\//, "", $4); name[$2] = $4 }
            END {
                for (p in to) { used[name[p]] += to[p] - from[p]; count[name[p]]++; total += to[p] - from[p] }
                for (c in used) printf "%8.2f %4d  %s\n", used[c] * 60 / window, count[c], c
                printf "%8.2f       TOTAL\n", total * 60 / window
            }' "$out" | sort -rn
    } >> rest-cpu/summary.txt
}
sample home 300
xcrun simctl launch "$phone" com.apple.Preferences
sleep 20
sample settings 300

xcrun simctl spawn "$phone" log show --style compact --info --start "$start" --predicate \
    'process IN {"homed", "assetsd", "diagnosticd", "managedappdistributiond", "containermanagerd", "configd_sim",
    "MercuryPosterExtension"}' > rest-cpu/services.log
mkdir rest-cpu/crashes
find ~/Library/Logs/DiagnosticReports -type f -newermt "$start" -exec cp {} rest-cpu/crashes/ \;
cat rest-cpu/summary.txt >> "$GITHUB_STEP_SUMMARY"

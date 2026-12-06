#!/usr/bin/env bash
# probe40.sh: which request makes installd do its once-per-process scan of every built-in bundle's Info.plist?
# One phone of pool se841c81 (sy/b, #35 set, opt-in on). For each candidate: restart installd, send the candidate,
# then install Counter and read the placeholder's "Preflight/Patch" time in installd's log (short = already scanned).
. ~/wt/q.sh; cd ~/wt/p35; export SIMYARD_HOME=~/sy/b SIMYARD_POOL_SKIP_SYNC=1; P=se841c81
D=~/sy/b/x86sim/data/var/device-a64-$P-1; L=$D/data/Library/Logs/MobileInstallation/mobile_installation.log.0
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
X() { timeout 600 node ~/wt/xb.mjs x86sim --phone $P-1 "$@" 2>&1 | tr "\n" " " | tail -c 200; echo; }
ipids() { for p in $(pgrep -f "RuntimeRoot/usr/libexec/installd"); do grep -qsa "device-a64-$P-1" /proc/$p/environ /proc/$p/cmdline && echo $p; done | tr "\n" " "; }
missing() { grep -ac "Info.plist missing" $L 2>/dev/null || echo 0; }
T() { local s=$(date +%s.%N); "$@" > /tmp/p40.out 2>&1; local rc=$?; printf "rc=%s %.1f s" $rc "$(echo "$(date +%s.%N) - $s" | bc)"; }
round() {
  local name=$1; shift
  echo "== $name ($(date +%T), $(st))"
  local old=$(ipids); [ -n "$old" ] && kill $old; sleep 5
  echo "  installd $old killed; now: '$(ipids)'"
  local m0=$(missing)
  [ $# -gt 0 ] && { echo "  candidate: $(T "$@"): $(tail -c 160 /tmp/p40.out | tr "\n" " ")"; sleep 3; }
  local m1=$(missing); echo "  installd '$(ipids)', missing lines +$((m1 - m0))"
  echo "  install: $(T bin/simyard install --path ~/apps/Counter.app)"
  echo "  missing lines +$(( $(missing) - m1 )); $(grep -a "Preflight/Patch" $L | tail -2 | sed "s/.*Staging/Staging/" | cut -c1-110 | tr "\n" "|")"
  echo "  uninstall: $(T node ~/wt/xb.mjs x86sim --phone $P-1 uninstall dev.simyard.Counter)"
}
echo "start $(date +%T), $(st)"
q; echo "take: $(T bin/simyard take): $(tail -c 120 /tmp/p40.out | tr "\n" " ")"
echo "installd: '$(ipids)', log lines $(wc -l < $L 2>/dev/null), missing $(missing)"
sleep 60
round "nothing (baseline)"
round "nothing again (baseline)"
round "listapps" node ~/wt/xb.mjs x86sim --phone $P-1 listapps --json
round "app_info of a missing app" node ~/wt/xb.mjs x86sim --phone $P-1 get_app_container dev.simyard.none app
round "app_info of a system app" node ~/wt/xb.mjs x86sim --phone $P-1 get_app_container com.apple.Preferences app
round "uninstall of a missing app" node ~/wt/xb.mjs x86sim --phone $P-1 uninstall dev.simyard.none
echo "end $(date +%T), $(st)"; echo PROBE40DONE

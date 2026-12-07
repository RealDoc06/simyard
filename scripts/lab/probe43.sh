#!/usr/bin/env bash
# probe43.sh: lead 2. Does an install installd refuses for a system bundle ID run the scan, leave nothing and show
# nothing? Counter copied with CFBundleIdentifier com.apple.Preferences, sent with x86Sim's install after installd
# restarts; then a real Counter install shows whether the scan is already done. Pool se841c81 on sy/b.
. ~/wt/q.sh; cd ~/wt/p35; export SIMYARD_HOME=~/sy/b SIMYARD_POOL_SKIP_SYNC=1; P=se841c81
D=~/sy/b/x86sim/data/var/device-a64-$P-1; L=$D/data/Library/Logs/MobileInstallation/mobile_installation.log.0; O=~/logs/b/p43
mkdir -p $O; rm -f $O/*
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
X() { timeout 900 node ~/wt/xb.mjs x86sim --phone $P-1 "$@" 2>&1 | tr "\n" " " | tail -c 300; echo; }
ipids() { for p in $(pgrep -f "RuntimeRoot/usr/libexec/installd"); do grep -qsa "device-a64-$P-1" /proc/$p/environ /proc/$p/cmdline && echo $p; done | tr "\n" " "; }
missing() { grep -ac "Info.plist missing" $L 2>/dev/null || echo 0; }
now() { date +%s.%N; }
el() { python3 -c "import sys; print(f'{float(sys.argv[2]) - float(sys.argv[1]):.1f} s')" $1 $(now); }
rm -rf /tmp/p43 && mkdir -p /tmp/p43 && cp -a ~/apps/Counter.app /tmp/p43/Clash.app
python3 - <<'PY'
import plistlib
p = "/tmp/p43/Clash.app/Info.plist"; d = plistlib.load(open(p, "rb")); d["CFBundleIdentifier"] = "com.apple.Preferences"
plistlib.dump(d, open(p, "wb"))
PY
echo "start $(date +%T), $(st)"
q; s=$(now); out=$(bin/simyard take 2>&1); echo "take rc=$? $(el $s): $(echo $out | tail -c 100)"
sleep 90
old=$(ipids); [ -n "$old" ] && kill $old; sleep 5; echo "installd $old killed at $(date +%T), $(st)"
touch $O/mark; sleep 1
node ~/wt/xb.mjs x86sim --phone $P-1 listapps --json > $O/apps-before.json 2>&1
( for i in $(seq 1 40); do node ~/wt/xb.mjs x86sim --phone $P-1 screenshot $O/shot-$i.png > /dev/null 2>&1; sleep 1; done ) &
shots=$!
m0=$(missing); s=$(now); echo "clash install: $(X install /tmp/p43/Clash.app)"; echo "  took $(el $s), missing lines +$(( $(missing) - m0 ))"
grep -a "com.apple.Preferences\|Clash.app" $L | tail -4 | cut -c1-60,100-330
wait $shots
node ~/wt/xb.mjs x86sim --phone $P-1 listapps --json > $O/apps-after.json 2>&1
echo "  listapps same: $(cmp -s $O/apps-before.json $O/apps-after.json && echo yes || echo NO)"
echo "  files changed under data since the clash (not logs): "
find $D/data -newer $O/mark -type f 2>/dev/null | grep -v "/Logs/\|/var/log/\|/os_log\|/diagnostics/\|\.tracev3\|/uuidtext/" | sed "s|$D/data/||" | head -40
echo "  folders made: $(find $D/data -newer $O/mark -type d 2>/dev/null | sed "s|$D/data/||" | head -20 | tr "\n" " ")"
m1=$(missing); s=$(now); echo "real install: $(bin/simyard install --path ~/apps/Counter.app 2>&1 | tail -c 80)"; echo "  took $(el $s), missing lines +$(( $(missing) - m1 ))"
grep -a "Preflight/Patch" $L | tail -2 | sed "s/.*Staging/Staging/" | cut -c1-110
X uninstall dev.simyard.Counter > /dev/null
bin/simyard release > /dev/null 2>&1; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool $P --force > /dev/null 2>&1
echo "end $(date +%T), $(st)"; echo PROBE43DONE

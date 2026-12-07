#!/usr/bin/env bash
# probe45.sh: lead 2, probe44 again with the screen watched on the frame ring (ringwatch.py) and every file's size and
# mtime compared. A minimal bundle with Settings' bundle ID and version 0, sent to CoreSimulatorBridge's
# install_app straight (no x86Sim install steps): installd scans, then refuses the downgrade. Checks: the scan ran,
# phone's files (paths added or removed, against a control window of the same length without the request).
. ~/wt/q.sh; cd ~/wt/p35; export SIMYARD_HOME=~/sy/b SIMYARD_POOL_SKIP_SYNC=1; P=se841c81
D=~/sy/b/x86sim/data/var/device-a64-$P-1; L=$D/data/Library/Logs/MobileInstallation/mobile_installation.log.0; O=~/logs/b/p45
mkdir -p $O; rm -f $O/*
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
ipids() { for p in $(pgrep -f "RuntimeRoot/usr/libexec/installd"); do grep -qsa "device-a64-$P-1" /proc/$p/environ /proc/$p/cmdline && echo $p; done | tr "\n" " "; }
missing() { grep -ac "Info.plist missing" $L 2>/dev/null || echo 0; }
now() { date +%s.%N; }
el() { python3 -c "import sys; print(f'{float(sys.argv[2]) - float(sys.argv[1]):.1f} s')" $1 $(now); }
snap() { find $D/data -xdev -printf "%P\t%y\t%s\t%T@\n" 2>/dev/null | grep -v "^tmp/simyard-warmup" | sort > $O/$1; }
diffsnap() { comm -3 $O/$1 $O/$2 | cut -f1-2 | sed "s/^\t//" | cut -f1 | sort -u | sed "s|^|      |" | grep -v "/Logs/\|^      var/log/\|var/db/diagnostics/\|var/db/uuidtext/" | cut -c1-200; }
# Bridge request through x86Sim's in-device helper, as src/bridge.ts sends it; waits for the answer line.
bridge() {
  local id=$(od -An -tx1 -N6 /dev/urandom | tr -d " \n") q=$D/data/tmp/x86sim-openurl log=$D/data/var/log/x86sim-openurl.log
  echo "req $id $1" > $q.new.$id
  flock $q.lock sh -c 'i=0; while [ -e "$1" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done; mv "$2" "$1"' sh $q $q.new.$id
  for i in $(seq 1 1200); do grep -a "^result $id " $log 2>/dev/null && return; sleep 0.25; done; echo "no answer"
}
echo "start $(date +%T), $(st)"
q; s=$(now); out=$(bin/simyard take 2>&1); echo "take rc=$? $(el $s): $(echo $out | tail -c 100)"
sleep 90
old=$(ipids); [ -n "$old" ] && kill $old; sleep 5; echo "installd $old killed at $(date +%T), $(st)"
W=$D/data/tmp/simyard-warmup; rm -rf $W; mkdir -p $W/Settings.app; : > $W/Settings.app/Settings; chmod 755 $W/Settings.app/Settings
python3 - $W/Settings.app/Info.plist <<'PY'
import plistlib, sys
plistlib.dump({"CFBundleIdentifier": "com.apple.Preferences", "CFBundleExecutable": "Settings", "CFBundleName": "Settings",
  "CFBundlePackageType": "APPL", "CFBundleVersion": "0", "CFBundleShortVersionString": "0", "CFBundleSupportedPlatforms": ["iPhoneSimulator"],
  "MinimumOSVersion": "17.0"}, open(sys.argv[1], "wb"))
PY
snap s0; python3 ~/wt/ringwatch.py $P-1 150 > $O/ring0.txt 2>&1; snap s1
echo "control window, 150 s, no request (files changed, added or removed):"; diffsnap s0 s1; cat $O/ring0.txt
python3 ~/wt/ringwatch.py $P-1 150 > $O/ring.txt 2>&1 & rw=$!; sleep 3
m0=$(missing); s=$(now)
echo "install_app: $(bridge "{\"cmd\":\"bridge\",\"routine\":\"install_app\",\"strings\":[\"/Volumes/SystemRoot$W/Settings.app\"],\"object\":{},\"timeout\":300}" | cut -c1-300)"
echo "  took $(el $s), missing lines +$(( $(missing) - m0 ))"
grep -a "com.apple.Preferences" $L | tail -5 | cut -c1-40,90-300
wait $rw; cat $O/ring.txt
rm -rf $W; snap s2
echo "request window, 150 s (files changed, added or removed):"; diffsnap s1 s2
m1=$(missing); s=$(now); echo "real install: $(bin/simyard install --path ~/apps/Counter.app 2>&1 | tail -c 60)"; echo "  took $(el $s), missing lines +$(( $(missing) - m1 ))"
grep -a "Preflight/Patch" $L | tail -2 | sed "s/.*Staging/Staging/" | cut -c1-110
node ~/wt/xb.mjs x86sim --phone $P-1 uninstall dev.simyard.Counter > /dev/null 2>&1
bin/simyard release > /dev/null 2>&1; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool $P --force > /dev/null 2>&1
echo "end $(date +%T), $(st)"; echo PROBE45DONE

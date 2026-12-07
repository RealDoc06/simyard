#!/usr/bin/env bash
# probe44.sh: lead 2. A minimal bundle with Settings' bundle ID and version 0, sent to CoreSimulatorBridge's
# install_app straight (no x86Sim install steps): installd scans, then refuses the downgrade. Checks: the scan ran,
# the next real install skips it, the screen (30 fps recording, ffmpeg scene changes below the status bar) and the
# phone's files (paths added or removed, against a control window of the same length without the request).
. ~/wt/q.sh; cd ~/wt/p35; export SIMYARD_HOME=~/sy/b SIMYARD_POOL_SKIP_SYNC=1; P=se841c81
D=~/sy/b/x86sim/data/var/device-a64-$P-1; L=$D/data/Library/Logs/MobileInstallation/mobile_installation.log.0; O=~/logs/b/p44
mkdir -p $O; rm -f $O/*
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
ipids() { for p in $(pgrep -f "RuntimeRoot/usr/libexec/installd"); do grep -qsa "device-a64-$P-1" /proc/$p/environ /proc/$p/cmdline && echo $p; done | tr "\n" " "; }
missing() { grep -ac "Info.plist missing" $L 2>/dev/null || echo 0; }
now() { date +%s.%N; }
el() { python3 -c "import sys; print(f'{float(sys.argv[2]) - float(sys.argv[1]):.1f} s')" $1 $(now); }
snap() { find $D/data -xdev -printf "%P\t%y\n" 2>/dev/null | grep -v "^tmp/simyard-warmup" | sort > $O/$1; }
diffsnap() { echo "    added: $(comm -13 $O/$1 $O/$2 | cut -f1 | tr "\n" " " | cut -c1-900)"; echo "    removed: $(comm -23 $O/$1 $O/$2 | cut -f1 | tr "\n" " " | cut -c1-600)"; }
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
snap s0; sleep 40; snap s1
echo "control window, 40 s, no request:"; diffsnap s0 s1
bin/simyard record_start --path $O/rec.mp4 > /dev/null 2>&1; sleep 3
m0=$(missing); s=$(now)
echo "install_app: $(bridge "{\"cmd\":\"bridge\",\"routine\":\"install_app\",\"strings\":[\"/Volumes/SystemRoot$W/Settings.app\"],\"object\":{},\"timeout\":300}" | cut -c1-300)"
echo "  took $(el $s), missing lines +$(( $(missing) - m0 ))"
grep -a "com.apple.Preferences" $L | tail -5 | cut -c1-40,90-300
sleep 5; bin/simyard record_stop > /dev/null 2>&1
rm -rf $W; snap s2
echo "request window:"; diffsnap s1 s2
ffprobe -v error -show_entries format=duration -of csv=p=0 $O/rec.mp4 | sed "s/^/  recording s: /"
ffmpeg -v error -i $O/rec.mp4 -vf "crop=iw:ih-260:0:260,select='gt(scene\,0.0003)',metadata=print" -f null - 2>&1 | grep -c "lavfi.scene_score" | sed "s/^/  frames that change below the status bar: /"
ffmpeg -v error -i $O/rec.mp4 -vf "crop=iw:ih-260:0:260,select='gte(n\,1)',metadata=print" -an -f null - 2>&1 | head -0
ffmpeg -v error -ss 10 -i $O/rec.mp4 -frames:v 1 $O/mid.png
m1=$(missing); s=$(now); echo "real install: $(bin/simyard install --path ~/apps/Counter.app 2>&1 | tail -c 60)"; echo "  took $(el $s), missing lines +$(( $(missing) - m1 ))"
grep -a "Preflight/Patch" $L | tail -2 | sed "s/.*Staging/Staging/" | cut -c1-110
node ~/wt/xb.mjs x86sim --phone $P-1 uninstall dev.simyard.Counter > /dev/null 2>&1
bin/simyard release > /dev/null 2>&1; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool $P --force > /dev/null 2>&1
echo "end $(date +%T), $(st)"; echo PROBE44DONE

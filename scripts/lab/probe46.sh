#!/usr/bin/env bash
# probe46.sh: lead 2 on a phone with no install ever: member 1 erased (its data back to the template's), taken again,
# then only the refused install_app request (probe44's bundle), no real install. Reports what changed in the phone's
# files against a control window of the same length (size and mtime of every file; sha1 of every install-related
# file), the frame ring below the status bar, and the installd log lines it adds.
. ~/wt/q.sh; cd ~/wt/p35; export SIMYARD_HOME=~/sy/b SIMYARD_POOL_SKIP_SYNC=1; P=se841c81
D=~/sy/b/x86sim/data/var/device-a64-$P-1; L=$D/data/Library/Logs/MobileInstallation/mobile_installation.log.0; O=~/logs/b/p46
mkdir -p $O; rm -f $O/*
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
X() { timeout 900 node ~/wt/xb.mjs x86sim "$@" 2>&1 | tr "\n" " " | tail -c 300; echo; }
missing() { grep -ac "Info.plist missing" $L 2>/dev/null || echo 0; }
now() { date +%s.%N; }
el() { python3 -c "import sys; print(f'{float(sys.argv[2]) - float(sys.argv[1]):.1f} s')" $1 $(now); }
state() { python3 -c "import json; print(json.load(open('$HOME/sy/b/x86sim/data/var/pool/$P.json'))['members']['device-a64-$P-1']['state'])"; }
snap() { find $D/data -xdev -printf "%P\t%y\t%s\t%T@\n" 2>/dev/null | grep -v "^tmp/simyard-warmup" | sort > $O/$1
  find $D/data -xdev -type f 2>/dev/null | grep -i "installcoordination\|MobileInstallation\|installd\|LaunchServices\|/lsd\|IconState\|FrontBoard\|SpringBoard" | grep -v "/Logs/" | sort | xargs -d "\n" sha1sum 2>/dev/null | sed "s|$D/data/||" > $O/$1.sha; }
changed() { comm -3 $O/$1 $O/$2 | sed "s/^\t//" | cut -f1 | sort -u; }
bridge() {
  local id=$(od -An -tx1 -N6 /dev/urandom | tr -d " \n") q=$D/data/tmp/x86sim-openurl log=$D/data/var/log/x86sim-openurl.log
  echo "req $id $1" > $q.new.$id
  flock $q.lock sh -c 'i=0; while [ -e "$1" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done; mv "$2" "$1"' sh $q $q.new.$id
  for i in $(seq 1 1200); do grep -a "^result $id " $log 2>/dev/null && return; sleep 0.25; done; echo "no answer"
}
echo "start $(date +%T), $(st)"
q; s=$(now); out=$(bin/simyard take 2>&1); echo "take rc=$? $(el $s): $(echo $out | tail -c 80)"
bin/simyard release > /dev/null 2>&1
q; echo "erase: $(X pool release $P-1 --pool $P --reset erase)"
s=$(now); for i in $(seq 1 180); do sleep 10; X pool status --pool $P --json > /dev/null; [ "$(state)" = free ] && break; done; echo "reset over after $(el $s): $(state)"
q; s=$(now); out=$(bin/simyard take 2>&1); echo "take rc=$? $(el $s): $(echo $out | tail -c 80)"
G=$D/data/Containers/Shared/SystemGroup/systemgroup.com.apple.installcoordinationd/Library/InstallCoordination
echo "InstallCoordination before: $(cd $G && find . | sort | tr "\n" " ")"
echo "installd log: $(wc -l < $L 2>/dev/null || echo none) lines, missing $(missing)"
sleep 60
W=$D/data/tmp/simyard-warmup; rm -rf $W; mkdir -p $W/Settings.app; : > $W/Settings.app/Settings; chmod 755 $W/Settings.app/Settings
python3 - $W/Settings.app/Info.plist <<'PY'
import plistlib, sys
plistlib.dump({"CFBundleIdentifier": "com.apple.Preferences", "CFBundleExecutable": "Settings", "CFBundleName": "Settings",
  "CFBundlePackageType": "APPL", "CFBundleVersion": "0", "CFBundleShortVersionString": "0", "CFBundleSupportedPlatforms": ["iPhoneSimulator"],
  "MinimumOSVersion": "17.0"}, open(sys.argv[1], "wb"))
PY
snap s0; python3 ~/wt/ringwatch.py $P-1 150 > $O/ring0.txt 2>&1; snap s1
echo "control window: $(cat $O/ring0.txt)"
python3 ~/wt/ringwatch.py $P-1 150 > $O/ring.txt 2>&1 & rw=$!; sleep 3
l0=$(wc -l < $L); m0=$(missing); s=$(now)
echo "install_app: $(bridge "{\"cmd\":\"bridge\",\"routine\":\"install_app\",\"strings\":[\"/Volumes/SystemRoot$W/Settings.app\"],\"object\":{},\"timeout\":300}" | cut -c1-200)"
echo "  took $(el $s), $(st), missing lines +$(( $(missing) - m0 ))"
wait $rw; echo "request window: $(cat $O/ring.txt)"
rm -rf $W; snap s2
changed s0 s1 > $O/c01; changed s1 s2 > $O/c12
echo "files changed only in the request window (path, kind, size, mtime):"
comm -13 $O/c01 $O/c12 | while read -r p; do grep -P "^\Q$p\E\t" $O/s2 | head -1 | sed "s|^|  now: |"; grep -qP "^\Q$p\E\t" $O/s1 || echo "    (new)"; done | cut -c1-230
echo "install-related files whose content changed in the request window:"; diff $O/s1.sha $O/s2.sha | sed "s/^/  /"
echo "InstallCoordination after: $(cd $G && find . | sort | tr "\n" " ")"
echo "installd log lines added: $(( $(wc -l < $L) - l0 )), of which not 'Info.plist missing':"
tail -n +$((l0 + 1)) $L | grep -av "Info.plist missing" | cut -c1-24,50-250 | head -20
bin/simyard release > /dev/null 2>&1; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool $P --force > /dev/null 2>&1
echo "end $(date +%T), $(st)"; echo PROBE46DONE

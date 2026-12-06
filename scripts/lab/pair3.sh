#!/usr/bin/env bash
# pair3.sh: sy/b. (1) cold launches of Counter, the stock translator (old.so) and the fixed #30 translator
# (fixed.so, f979dbe) alternating, each launch recorded; (2) the off switch: X86SIM_A64_DYLD_CONTAINS=0 for Counter
# only (a64-penv: not part of the cache key, so the app still loads the image that holds the shortcut), launch + tap.
cd ~/wt/p30f; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
J=~/sy/b/x86sim/data/app/0.10.2/darling/libexec/darling/usr/libexec/darling/libarm64jit.so; K=~/sy/b/tmp/pair; C=~/sy/b/x86sim/cache/jc-24C5049d
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
[ -f $K/fixed.so ] || cp -a $J $K/fixed.so
ls $C/*060047.aot > /dev/null 2>&1 || cp -a $K/*060047.aot $C/
sha256sum $J $K/*.so | cut -c1-12,60-200; ls $C/*.aot | sed "s/.*-//"
a="$(st)"; s=$(date +%s); bin/simyard take > ~/logs/b/p3.take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, start $a, end $(st)"
bin/simyard install --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
python3 ~/wt/pair3.py 12 p4 rec
(cd ~/wt/p30f && node ~/wt/frames.mjs ~/logs/b/pair/p4-*.mp4)
echo "== off switch"
cp -a $K/fixed.so $J.tmp && mv -f $J.tmp $J
P=~/sy/b/x86sim/cache/a64-penv; [ -e $P ] && cp -a $P $P.keep
for i in stats 0 0; do
  echo "Counter X86SIM_A64_DYLD_CONTAINS=$i" > $P
  bin/simyard terminate --bundle dev.simyard.Counter > /dev/null 2>&1; sleep 5
  out=$(bin/simyard launch --bundle dev.simyard.Counter 2>&1); echo "off $i launch rc=$? count0=$(echo "$out" | grep -c "Count: 0")"
  pid=$(pgrep -nx Counter); echo "off $i pid $pid image $(grep -o "[0-9a-f]\{8\}\.aot" /proc/$pid/maps | sort -u | tr "\n" " ") env $(tr "\0" "\n" < /proc/$pid/environ | grep DYLD_CONTAINS)"
  ref=$(echo "$out" | grep "id=counter" | grep -o "^@e[0-9]*")
  out=$(bin/simyard tap --ref $ref 2>&1); echo "off $i tap $ref rc=$? count1=$(echo "$out" | grep -c "Count: 1") alive $(kill -0 $pid 2>/dev/null && echo yes || echo no)"
  sleep 3; lg=$(ls ~/sy/b/x86sim/cache/a64prefix-se841c81-1/private/var/tmp/x86sim-a64/Counter.$pid.log 2>/dev/null); echo "off $i log $(basename "$lg"): findImageMappedAt lines $(grep -c findImageMappedAt "$lg" 2>/dev/null), last: $(grep findImageMappedAt "$lg" 2>/dev/null | tail -1 | cut -c1-120)"
done
rm -f $P; [ -e $P.keep ] && mv $P.keep $P
bin/simyard release > /dev/null 2>&1; sleep 5; node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force > /dev/null 2>&1
sha256sum $J | cut -c1-12
echo PAIR3SHDONE

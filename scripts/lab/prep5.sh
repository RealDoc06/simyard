#!/usr/bin/env bash
# prep5.sh: sy/b. Both AOT images brought up to date first, with no phone running (x86sim-aot update with each
# translator installed; the fixed build's image is new: codegen 0x8247), hard links kept in tmp/pair; then a take
# with the fixed translator and Counter installed.
cd ~/wt/p30f; export SIMYARD_HOME=~/sy/b
J=~/sy/b/x86sim/data/app/0.10.2/darling/libexec/darling/usr/libexec/darling/libarm64jit.so; K=~/sy/b/tmp/pair; C=~/sy/b/x86sim/cache/jc-24C5049d
D=~/sy/b/x86sim/data/var/device-a64-se841c81-1
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
rm -f $C/*068147.aot; mount | grep -q sy/b/x86sim/data/runtimes || exit 1
for v in fix stock; do
  cp -a $K/$v.so $J.tmp && mv -f $J.tmp $J
  for f in $K/*.aot; do [ -e $C/$(basename $f) ] || ln $f $C/; done
  a="$(st)"; s=$(date +%s); node ~/wt/xb.mjs aot --device $D update > ~/logs/b/p5.update-$v.txt 2>&1
  echo "update $v $(( $(date +%s) - s )) s, start $a, end $(st): $(tail -c 300 ~/logs/b/p5.update-$v.txt | tr "\n" " ")"
  k=$([ $v = fix ] && echo 068247 || echo 060047); f=$(ls $C/*fe2a000100$k.aot 2>/dev/null)
  [ -n "$f" ] && { rm -f $K/$(basename $f); ln $f $K/; }
done
cp -a $K/fix.so $J.tmp && mv -f $J.tmp $J
for f in $K/*.aot; do [ -e $C/$(basename $f) ] || ln $f $C/; done
a="$(st)"; s=$(date +%s); X86SIM_LIMITS_WAIT=1800 bin/simyard take > ~/logs/b/p5.take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, start $a, end $(st)"
bin/simyard install --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
ls -la $K; df -h ~ | tail -1
echo PREP5DONE

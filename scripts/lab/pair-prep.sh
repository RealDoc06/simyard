#!/usr/bin/env bash
# pair-prep.sh: in sy/b, build the translation image for the stock translator next to the one for the patched
# translator, so one booted phone can run either translator per app process. Phones of sy/b must be stopped.
set -e
cd ~/wt/b; export SIMYARD_HOME=~/sy/b
J=~/sy/b/x86sim/data/app/0.10.2/darling/libexec/darling/usr/libexec/darling/libarm64jit.so; C=~/sy/b/x86sim/cache/jc-24C5049d; K=~/sy/b/tmp/pair
mkdir -p $K; cp -a $J $K/new.so; cp -a $J.orig $K/old.so
cp -a $C/*8147.aot $K/
cp -a $K/old.so $J.tmp && mv -f $J.tmp $J
node ~/wt/aot.mjs build --full --workers 6 2>&1 | tail -c 300
cp -a $K/*8147.aot $C/
ls -la $C/*.aot | cut -c24-200
echo PREPDONE

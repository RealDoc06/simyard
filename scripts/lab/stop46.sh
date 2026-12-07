#!/usr/bin/env bash
# stop46.sh: what probe46 left on sy/b: its watcher, the lease, the pool phones, the warm-up folder
for p in $(pgrep -f "^python3 /home/doc/wt/ring"); do kill $p; done
cd ~/wt/p35; export SIMYARD_HOME=~/sy/b; bin/simyard release >/dev/null 2>&1
timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force | tail -2
rm -rf ~/sy/b/x86sim/data/var/device-a64-se841c81-1/data/tmp/simyard-warmup
sleep 5; echo "left $(ps -eo args | grep -c "[s]e841c81") processes"
for p in $(pgrep -f "^sleep 2147483647"); do tr "\0" "\n" < /proc/$p/environ 2>/dev/null | grep -q "^A64_DEVICE=.*se841c81" && kill $p && echo "holder $p"; done
grep -o "\"state\": \"[a-z]*\"" ~/sy/b/x86sim/data/var/pool/se841c81.json

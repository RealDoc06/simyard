#!/usr/bin/env bash
# live35.sh: patch 0046 (reworked) on sy/b, disposable pool se841c81. For the opt-in off and on: a stale marker
# beside member 1, then `x86sim start` and `restart` (must leave the marker and start no guest), then a take (its
# pool up must copy the member again before any lease). Then a repair whose copy is paused and whose parent is
# killed: the copy must die, and a second repair must publish a whole folder.
cd ~/wt/p35; export SIMYARD_HOME=~/sy/b
V=~/sy/b/x86sim/data/var; D=$V/device-a64-se841c81-1; M=$D.unsynced
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
X() { timeout 300 node ~/wt/xb.mjs x86sim "$@" 2>&1 | tr "\n" " " | tail -c 300; echo; }
guests() { for p in $(pgrep -f "[l]aunchd_sim"); do grep -qas "device-a64-se841c81-1" /proc/$p/cmdline /proc/$p/environ && echo $p; done | wc -l; }
down() { bin/simyard release > /dev/null 2>&1; sleep 3; X pool down --pool se841c81 --force > /dev/null; }
for optin in 0 1; do
  export SIMYARD_POOL_SKIP_SYNC=$optin; echo "== opt-in $optin, $(st)"
  down; echo stale-boot-id > $M; ino=$(stat -c %i $D)
  echo "start: $(X --phone se841c81-1 start)"; sleep 20; echo "  marker '$(cat $M)', guests $(guests)"
  echo "restart: $(X --phone se841c81-1 restart)"; sleep 20; echo "  marker '$(cat $M)', guests $(guests)"
  s=$(date +%s); out=$(bin/simyard take 2>&1); rc=$?
  echo "take rc=$rc $(( $(date +%s) - s )) s: $(echo "$out" | tr "\n" " " | tail -c 200)"
  echo "  folder inode $ino -> $(stat -c %i $D), marker '$(cat $M 2>/dev/null || echo none)', boot $(cat /proc/sys/kernel/random/boot_id), $(st)"
  for p in $(pgrep -x SpringBoard); do grep -qas "se841c81-1" /proc/$p/environ && echo "  SpringBoard $(grep ^Seccomp: /proc/$p/status | tr "\t" " ")"; done
done
echo "== killed repair, $(st)"
unset SIMYARD_POOL_SKIP_SYNC; down; echo stale-boot-id > $M; ino=$(stat -c %i $D)
(timeout 3600 node ~/wt/xb.mjs x86sim pool up 1 --pool se841c81 > /tmp/live35-up1.txt 2>&1 &)
for i in $(seq 1 600); do cp=$(pgrep -f "^cp -a --reflink=auto .*device-a64-se841c81-template" | head -1); [ -n "$cp" ] && break; sleep 0.5; done
par=$(ps -o ppid= -p $cp | tr -d " "); echo "copy pid $cp, parent $par ($(ps -o comm= -p $par))"
sleep 3; kill -STOP $cp; kill -KILL $par; sleep 2
echo "  copy after its parent died: $(ps -o stat= -p $cp 2>/dev/null || echo gone), marker '$(cat $M)', folder $([ -d $D ] && echo partial || echo none)"
s=$(date +%s); echo "second pool up: $(X pool up 1 --pool se841c81) $(( $(date +%s) - s )) s"
echo "  any copy left: $(pgrep -fc "^cp -a --reflink=auto .*device-a64-se841c81-template"), folder inode $ino -> $(stat -c %i $D), marker '$(cat $M 2>/dev/null || echo none)', $(st)"
diff <(cd ~/sy/b/x86sim/data/var/device-a64-se841c81-template && find . -path ./data/var/log -prune -o -path ./data/var/run -prune -o -path ./data/tmp -prune -o -type f -print | sort) <(cd $D && find . -path ./data/var/log -prune -o -path ./data/var/run -prune -o -path ./data/tmp -prune -o -type f -print | sort) | grep -c "^<" | sed "s/^/  files of the template missing in the copy: /"
down
echo LIVE35DONE

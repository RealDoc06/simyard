#!/usr/bin/env bash
# cold6.sh: where a cold launch goes, on main's set (~/wt/pm), home b. Installs main's patch set, turns the translator's
# profile ticks on for the phone (translator.conf, runtime only: no code or cache key change), takes it, installs
# Counter, then in a quiet window of its own: 3 timing runs of Counter and Settings alternating (launch6.py), then one
# run of each with x86Sim's sampler. Afterwards the setting is removed and the pool taken down; the raw samples are
# symbolicated with the phone off.
. ~/wt/q.sh; cd ~/wt/pm; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
P=se841c81-1; L=~/logs/b/l6; Q=~/quiet-window; mkdir -p $L
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
xs() { node ~/wt/xb.mjs x86sim "$@"; }
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
down() { bin/simyard release > /dev/null 2>&1; sleep 3; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force > /dev/null 2>&1; echo "pool down $(date +%T)"; }
echo "start $(date +%T), $(st), free $(df -BG --output=avail ~ | tail -1)"
if [ "$(cat ~/sy/b/.cold6-set 2>/dev/null)" != "$(cat .main-head)" ]; then
  q; a="$(st)"; s=$(date +%s); CARGO_BUILD_JOBS=4 scripts/apply-patches.sh apply 2>&1 | tail -2
  echo "main's set rc=${PIPESTATUS[0]} $(( $(date +%s) - s )) s, start $a, end $(st)"
  scripts/apply-patches.sh status; cat .main-head > ~/sy/b/.cold6-set  # 0060 (simax) needs the iOS toolchain: skipped on the lab, status says so
fi
xs translator $P set X86SIM_A64_PROFILE=1; xs translator $P show
take() {
  q; s=$(date +%s); X86SIM_LIMITS_WAIT=1800 timeout 3000 bin/simyard take > $L/take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, $(st)"
  bin/simyard install --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
  while pgrep -f "[x]86sim-aot.*sy/b" > /dev/null; do sleep 15; done
  sleep 60; echo "SpringBoard profile ticks: $(grep -c "profile: wall" $(ls -t ~/sy/b/x86sim/cache/a64prefix-$P/private/var/tmp/x86sim-a64/SpringBoard.*.log | head -1))"
}
take
# the phone is up and not measuring: another agent's window takes it down until that window ends
while other; do down; q; take; done
[ -e $Q ] && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ] && { echo "a window file exists: $(cat $Q)"; down; exit 1; }
echo "speed agent, cold launch breakdown, until $(date -d "+40 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT
s=$(date +%s); while [ $(( $(date +%s) - s )) -lt 600 ]; do
  awk '{exit !($1 < 6)}' /proc/loadavg && awk -F'[ =]' 'NR==1 {exit !($3 < 10)}' /proc/pressure/io && break; sleep 15; done
echo "window start $(date +%T) after $(( $(date +%s) - s )) s, $(st)"
timeout 900 python3 ~/wt/launch6.py 3 $P dev.simyard.Counter,com.apple.Preferences > $L/timing.jsonl 2> $L/timing.err
echo "timing done $(date +%T), $(st)"
PROF=$L timeout 600 python3 ~/wt/launch6.py 1 $P dev.simyard.Counter,com.apple.Preferences > $L/prof.jsonl 2> $L/prof.err
echo "prof done $(date +%T), $(st)"
xs translator $P clear; xs translator $P show  # it had none before (checked)
down; rm -f $Q; trap - EXIT; echo "window end $(date +%T)"
for f in $L/raw-*.txt; do
  [ -e "$f" ] || [ -e "$f.part" ] || continue; [ -e "$f" ] || f="$f.part"
  xs profile --raw "$f" --format text --out "${f%.txt*}.sym.txt" > /dev/null 2>&1
  xs profile --raw "$f" --format gecko --out "${f%.txt*}.gecko.json" > /dev/null 2>&1; echo "symbolicated $f rc=$?"
done
df -h ~ | tail -1; echo COLD6DONE

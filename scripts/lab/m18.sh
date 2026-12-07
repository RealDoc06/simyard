#!/usr/bin/env bash
# m18.sh RUN PREV_LOG: m17 with the os_log of the busiest services at rest streamed to files (x86sim log stream
# --process), for their causes; also the phone's jetsam log over the window. Starts 15 min after PREV_LOG says
# "window end" (my previous window) and never in another agent's window. A fresh boot, Counter installed, 10 min to
# settle at Home (the phone is taken down whenever another window opens), then in one window:
#   1. rest17.py, 300 s at Home;  2. Counter launched, 60 s, then rest17.py, 300 s with Counter in front;
#   3. the phone's logs and crash reports kept for the causes.
. ~/wt/q.sh; cd ~/wt/pm; export SIMYARD_HOME=~/sy/b X86SIM_AOT_AUTOUPDATE=0
RUN=$1; PREV=$2; P=se841c81-1; L=~/logs/b/l18-$RUN; Q=~/quiet-window; mkdir -p $L
st() { echo "load $(cut -d" " -f1 /proc/loadavg) io $(head -1 /proc/pressure/io | cut -d" " -f2 | cut -d= -f2)%"; }
other() { [ -e $Q ] && ! grep -q "^speed agent" $Q && [ $(( $(date +%s) - $(stat -c %Y $Q) )) -lt 3600 ]; }
down() { bin/simyard release --phone $P > /dev/null 2>&1; sleep 3; timeout 600 node ~/wt/xb.mjs x86sim pool down --pool se841c81 --force 2>&1 | tail -2
  for p in $(pgrep -x SpringBoard); do grep -q sy/b /proc/$p/environ && echo "STILL UP: SpringBoard $p"; done; echo "pool down $(date +%T)"; }
hold() { while eval "$1"; do other && { echo "window opened: $(cat $Q) ($(date +%T))"; down; return 1; }; sleep 15; done; }
take() {
  q; s=$(date +%s); X86SIM_LIMITS_WAIT=1800 timeout 3000 bin/simyard take > $L/take.txt 2>&1; echo "take rc=$? $(( $(date +%s) - s )) s, $(st)"
  P=$(grep -o '"phone": "[^"]*"' $L/take.txt | cut -d'"' -f4); echo "phone $P"
  other && { down; return 1; }
  bin/simyard install --phone $P --path ~/apps/Counter.app > /dev/null 2>&1; echo "install rc=$?"
  hold 'pgrep -f "[x]86sim-aot.*sy/b" > /dev/null' || return 1
  bin/simyard screen --phone $P > /dev/null 2>&1   # at Home after the install
  e=$(( $(date +%s) + 600 )); hold '[ $(date +%s) -lt $e ]' || return 1   # settles for 10 min
}
echo "run $RUN start $(date +%T), $(st)"
until grep -q "window end" $PREV 2>/dev/null; do sleep 30; done
AFTER=$(( $(date -d "$(grep "window end" $PREV | tail -1 | awk '{print $3}')" +%s) + 900 ))
while [ $(date +%s) -lt $AFTER ] || other; do sleep 15; done
echo "clear $(date +%T), $(st)"
until take; do q; done
other && { down; exit 1; }
echo "speed agent, rest CPU with service logs, until $(date -d "+20 min" +%H:%M)" > $Q; trap 'rm -f $Q' EXIT
echo "window start $(date +%T), $(st)"
for x in managedappdistributiond homed mobileassetd SpringBoard diagnosticd containermanagerd; do
  timeout 680 node ~/wt/xb.mjs x86sim --phone $P log stream --process $x > $L/log-$x.txt 2>&1 &
done
python3 ~/wt/rest17.py $P 300 > $L/home.jsonl 2> $L/home.err; echo "home done $(date +%T), $(st)"
bin/simyard launch --phone $P --bundle dev.simyard.Counter > /dev/null 2>&1; sleep 60
python3 ~/wt/rest17.py $P 300 > $L/counter.jsonl 2> $L/counter.err; echo "counter done $(date +%T), $(st)"
pkill -f "log stream --process" ; sleep 2
cp ~/sy/b/x86sim/data/var/run-a64-$P/jetsam.log $L/jetsam.log
D=~/sy/b/x86sim/cache/a64prefix-$P
tar -C $D -czf $L/phone-logs.tgz --ignore-failed-read private/var/log Library/Logs private/var/mobile/Library/Logs private/var/root/Library/Logs 2>/dev/null
find $D -path '*DiagnosticReports*' -newer $L/take.txt -type f 2>/dev/null | head -200 > $L/crashes.txt; echo "logs kept: $(du -sh $L/phone-logs.tgz | cut -f1), crash reports $(wc -l < $L/crashes.txt)"
down; rm -f $Q; trap - EXIT; echo "window end $(date +%T)"
df -h ~ | tail -1; echo M18DONE

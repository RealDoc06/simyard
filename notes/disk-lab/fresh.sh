#!/bin/bash
# fresh.sh: simyard setup into the empty throwaway home, with a disk sampler
log=~/logs/c/fresh-setup
rm -f $log.df $log.df.stop $log.log
~/wt/dfwatch.sh ~/sy/t $log.df &
cd ~/wt/c
{ date +%T; time SIMYARD_HOME=~/sy/t bin/simyard setup; echo "exit $?"; date +%T; } > $log.log 2>&1
touch $log.df.stop

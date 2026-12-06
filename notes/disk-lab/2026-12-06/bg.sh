#!/bin/bash
# bg.sh NAME COMMAND...: run COMMAND detached, output and timing in ~/logs/c/NAME.log, exit code on its last line
name=$1; shift
setsid -f bash -c "{ echo \"start \$(date +%T) load \$(cut -d\" \" -f1 /proc/loadavg)\"; time \"\$@\"; echo \"exit \$? at \$(date +%T)\"; } > ~/logs/c/$name.log 2>&1" bg "$@" > /dev/null 2>&1 < /dev/null

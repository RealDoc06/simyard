#!/bin/bash
# sy.sh ARGS...: simyard from ~/wt/c in SIMYARD_HOME (default home c)
cd ~/wt/c && SIMYARD_HOME=${SIMYARD_HOME:-$HOME/sy/c} exec bin/simyard "$@"

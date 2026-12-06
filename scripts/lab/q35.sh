#!/usr/bin/env bash
# q35.sh: after build35.sh, the 0046 unit tests (one heavy job at a time)
while ! grep -q BUILD35DONE ~/wt/build35.log; do sleep 15; done
~/wt/test35.sh

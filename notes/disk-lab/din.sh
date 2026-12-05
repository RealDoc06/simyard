#!/bin/bash
# din.sh PHONE CMD: run a shell command in the Darling container of a booted phone of home c
p=$(pgrep -f "^timeout 86400 /home/doc/wt/c/scripts/userns/bin/darling shell" | head -1)
cd / && env -i $(tr "\0" "\n" < /proc/$p/environ | grep -E "^(X86SIM_[A-Z_0-9]*|DPREFIX|HOME|PATH|USER|XDG_[A-Z_]*|A64_DEVICE)=[^ ]*$" | tr "\n" " ") timeout 60 /home/doc/wt/c/scripts/userns/bin/darling shell sh -c "$2"

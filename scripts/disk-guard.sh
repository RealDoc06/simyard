#!/usr/bin/env bash
set -euo pipefail

if (( $# < 2 )); then
    echo "Usage: $0 FILESYSTEM_PATH COMMAND [ARG ...]" >&2
    exit 2
fi

filesystem=$1
shift
minimum=9000000000

check_space() {
    local available
    available=$(df -B1 --output=avail -- "$filesystem" | tail -n 1) || return 1
    if (( available < minimum )); then
        echo "Disk guard: ${available// /} bytes free on $filesystem (need $minimum)" >&2
        return 1
    fi
}

check_space
guard_pid=$$
# With job control off, setsid makes the child PID its process group ID.
set +m
setsid -- "$@" &
command_pid=$!
# The child by its PID first: until it has called setsid its group does not exist, and a KILL then keeps it from
# starting anything. After that the group takes everything it started.
stop_group() { kill -KILL -- "$command_pid" "-$command_pid" 2>/dev/null || true; }
trap 'stop_group; exit 125' USR1
trap 'stop_group; exit 130' INT
trap 'stop_group; exit 143' TERM

(
    while kill -0 "$command_pid" 2>/dev/null; do
        sleep 5
        if ! check_space; then
            kill -USR1 "$guard_pid"
            exit 1
        fi
    done
) &
watch_pid=$!
trap 'kill "$watch_pid" 2>/dev/null || true' EXIT
wait "$command_pid"

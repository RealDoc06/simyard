# q.sh (sourced): q waits while another agent's ~/quiet-window is under 60 min old. Called right before every
# heavy step (boot, take, build, pool rm, translation), never once at the start of a script.
q() {
  while [ -e ~/quiet-window ] && ! grep -q "^speed agent" ~/quiet-window && [ $(( $(date +%s) - $(stat -c %Y ~/quiet-window) )) -lt 3600 ]; do
    [ -n "$qsaid" ] || echo "  waiting for: $(cat ~/quiet-window) ($(date +%T))"; qsaid=1; sleep 30
  done; qsaid=
}

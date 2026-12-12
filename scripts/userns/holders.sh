# Darling namespace holders, sourced (bash) by scripts/userns/bin/darling, scripts/runtime.sh and scripts/userns/test.sh.
# A holder is x86Sim's darling-userns `sleep 2147483647`: it owns an unprivileged user namespace and a mount namespace
# with the Darling tree bind-mounted at /opt/x86sim/darling and a /opt/x86sim/.holder-<Darling id> marker. Every
# Darling command joins the one its pidfile (X86SIM_SCRATCH/userns-<id>.pid) names, with nsenter. A phone's processes
# then leave the holder's mount namespace (darlingserver unshares its own) but stay in its user namespace.
# Reads of /proc use bash builtins: a process may end at any moment, and this runs on every Darling command.

# trim PATH: PATH without trailing slashes, in TRIMMED.
trim() {
	TRIMMED=$1
	while [[ $TRIMMED == */ && $TRIMMED != / ]]; do TRIMMED=${TRIMMED%/}; done
}

# is_holder PID: PID is a holder (its command line and a marker in its namespace).
is_holder() {
	local -a argv=()
	[[ $1 =~ ^[0-9]+$ ]] || return 1
	mapfile -d '' -t argv 2> /dev/null < "/proc/$1/cmdline" || return 1
	[[ ${#argv[@]} == 2 && ${argv[0]} == sleep && ${argv[1]} == 2147483647 ]] || return 1
	compgen -G "/proc/$1/root/opt/x86sim/.holder-*" > /dev/null
}

# holder_id PID: the Darling id of holder PID's marker, in HOLDER_ID (empty when it is gone).
holder_id() {
	local m
	HOLDER_ID=
	for m in "/proc/$1/root/opt/x86sim/.holder-"*; do
		if [[ -e $m ]]; then HOLDER_ID=${m##*/.holder-}; return; fi
	done
}

# env_of PID NAME DEFAULT: NAME in PID's environment, in ENV_VALUE (DEFAULT when unset or PID is gone).
env_of() {
	local -a env=()
	local v
	ENV_VALUE=$3
	mapfile -d '' -t env 2> /dev/null < "/proc/$1/environ" || return 0
	for v in "${env[@]}"; do
		if [[ $v == "$2="* ]]; then ENV_VALUE=${v#"$2="}; return; fi
	done
}

# ns_members PID: the other processes in PID's user namespace (the phones booted in that holder), in MEMBERS.
# Fails, meaning "assume busy", when PID lives but its namespace cannot be read.
ns_members() {
	local q
	MEMBERS=()
	if ! [[ /proc/$1/ns/user -ef /proc/$1/ns/user ]]; then [[ ! -e /proc/$1 ]]; return; fi
	for q in /proc/[0-9]*; do
		if [[ $q != "/proc/$1" && $q/ns/user -ef /proc/$1/ns/user ]]; then MEMBERS+=("${q#/proc/}"); fi
	done
}

# busy PID: a phone runs in holder PID, or that cannot be told.
busy() { ! ns_members "$1" || ((${#MEMBERS[@]} > 0)); }

# recent FILE: FILE was touched in the last 30 s (a command picked that holder and may not have joined it yet).
recent() { [[ -n $(find "$1" -maxdepth 0 -newermt '30 seconds ago' 2> /dev/null) ]]; }

# procs: the `sleep` and `darlingserver` processes, in SLEEPS and SERVERS. One pass over /proc, with builtins: about
# half of what one pgrep costs, and the wrapper needs both lists.
procs() {
	local f c
	SLEEPS=() SERVERS=()
	for f in /proc/[0-9]*; do
		read -r c 2> /dev/null < "$f/comm" || continue
		case $c in
		sleep) SLEEPS+=("${f#/proc/}") ;;
		darlingserver) SERVERS+=("${f#/proc/}") ;;
		esac
	done
}

# home_holders SCRATCH: the holders of one home (SCRATCH: its X86SIM_SCRATCH, the x86Sim cache folder), in HOLDERS:
# those a pidfile under SCRATCH names (x86Sim's userns-<id>.pid, simyard-userns/*/userns-<id>.pid) and orphans
# started with an X86SIM_SCRATCH in SCRATCH whose pidfile was overwritten. Calls procs.
home_holders() {
	local s f p
	local -A seen=()
	trim "$1"
	s=$TRIMMED
	HOLDERS=()
	for f in "$s"/userns-*.pid "$s"/simyard-userns/*/userns-*.pid; do
		if [[ -f $f ]] && read -r p 2> /dev/null < "$f" && [[ $p =~ ^[0-9]+$ ]]; then seen[$p]=1; fi
	done
	procs
	for p in "${SLEEPS[@]}"; do
		env_of "$p" X86SIM_SCRATCH ""
		trim "$ENV_VALUE"
		if [[ $TRIMMED == "$s" || $TRIMMED == "$s/"* ]]; then seen[$p]=1; fi
	done
	for p in "${!seen[@]}"; do
		if is_holder "$p"; then HOLDERS+=("$p"); fi
	done
}

# holder_dir PID SCRATCH: the folder of holder PID's pidfile (its X86SIM_SCRATCH, else SCRATCH), in HOLDER_DIR.
holder_dir() {
	env_of "$1" X86SIM_SCRATCH "$2"
	trim "$ENV_VALUE"
	HOLDER_DIR=$TRIMMED
}

# reap_runtime_holders SCRATCH RUNTIME: before RUNTIME's unmount (scripts/runtime.sh), stops the home's holders that
# hold a private copy of its mounts (an old holder's copy keeps the FUSE daemons alive and the image busy), orphans
# included. A slave holder is left: its copy goes with the host's unmount. So is one a phone runs in, or one picked
# in the last 30 s. Under the wrapper's lock, so it never stops a holder a command is about to join.
reap_runtime_holders() {
	local h root
	mkdir -p "$1/simyard-userns"
	exec 8> "$1/simyard-userns/.holder.lock"
	flock 8
	home_holders "$1"
	for h in "${HOLDERS[@]}"; do
		grep -qF " $2/" "/proc/$h/mountinfo" 2> /dev/null || continue
		root=$(awk '$5 == "/" { print; exit }' "/proc/$h/mountinfo" 2> /dev/null || true)
		[[ $root == *master:* ]] && continue
		busy "$h" && continue
		holder_dir "$h" "$1"
		holder_id "$h"
		recent "$HOLDER_DIR/.picked-$HOLDER_ID" && continue
		kill "$h" 2> /dev/null || true
	done
	exec 8>&-
}

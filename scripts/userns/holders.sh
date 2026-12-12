# Darling namespace holders, sourced (bash) by scripts/userns/bin/darling and scripts/runtime.sh.
# A holder is x86Sim's darling-userns `sleep 2147483647`: it owns an unprivileged user and mount namespace with the
# Darling tree bind-mounted at /opt/x86sim/darling and a /opt/x86sim/.holder-<Darling id> marker. Every Darling
# command joins the one its pidfile (X86SIM_SCRATCH/userns-<id>.pid) names, with nsenter.

# is_holder PID: PID is a holder (its command line and the marker in its namespace).
is_holder() {
	[[ $1 =~ ^[0-9]+$ && $(tr '\0' ' ' 2> /dev/null < "/proc/$1/cmdline") == "sleep 2147483647 " ]] &&
		compgen -G "/proc/$1/root/opt/x86sim/.holder-*" > /dev/null
}

# ns_members PID: the other processes in PID's mount namespace (the phones booted in that holder), one pid per line.
ns_members() {
	local ns
	ns=$(readlink "/proc/$1/ns/mnt" 2> /dev/null) || return 0
	ns=${ns//[/?}
	ns=${ns//]/?}
	find /proc/[0-9]*/ns/mnt -maxdepth 0 -lname "$ns" 2> /dev/null | cut -d/ -f3 | grep -vx -- "$1" || true
}

# home_holders SCRATCH: the holders of one home (SCRATCH is its X86SIM_SCRATCH, the x86Sim cache folder): those a
# pidfile under SCRATCH names (x86Sim's userns-<id>.pid, simyard-userns/*/userns-<id>.pid) and orphans started with an
# X86SIM_SCRATCH in SCRATCH whose pidfile was overwritten. One pid per line.
home_holders() {
	local p e
	{
		cat -- "$1"/userns-*.pid "$1"/simyard-userns/*/userns-*.pid 2> /dev/null || true
		for p in $(pgrep -x sleep || true); do
			while IFS= read -r -d '' e; do
				[[ $e == "X86SIM_SCRATCH=$1" || $e == "X86SIM_SCRATCH=$1/"* ]] && echo "$p"
			done 2> /dev/null < "/proc/$p/environ" || true
		done
	} | sort -un | while read -r p; do if is_holder "$p"; then echo "$p"; fi; done
}

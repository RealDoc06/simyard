#!/bin/bash
# scripts/userns/test.sh: tests of the Darling wrapper (bin/darling) and its holders, without sudo or Darling. It
# re-runs itself in an unprivileged user and mount namespace whose / is made shared (or private for the case that
# needs it), so tmpfs mounts stand in for the volumes and runtimes the host mounts; x86Sim's darling-userns is a
# stand-in that joins the holder its pidfile names with nsenter, as the real one does. One line per check, PASS or
# FAIL; exits 1 on a FAIL. Needs unshare, nsenter, findmnt and flock (util-linux). Run by scripts/userns/test.test.ts.
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")

if [[ ${1:-} != --inside ]]; then
	rc=0
	unshare -r -m --propagation unchanged bash "$0" --inside shared || rc=1
	unshare -r -m --propagation unchanged bash "$0" --inside private || rc=1
	exit $rc
fi
mode=$2
source "$here/holders.sh"
if [[ $mode == shared ]]; then mount --make-rshared /; else mount --make-rprivate /; fi

T=$(mktemp -d)
S=$T/cache R=$T/data ID=testid
fails=0
cleanup() {
	local p
	for p in $(home_holders "$S"); do for m in $(ns_members "$p"); do kill "$m" 2> /dev/null || true; done; kill "$p"; done
	pkill -f "mldr!$S/" 2> /dev/null || true
	umount -R "$T" 2> /dev/null || true
	rm -rf "$T"
}
trap cleanup EXIT
check() { if eval "$2"; then echo "PASS $mode: $1"; else echo "FAIL $mode: $1"; fails=$((fails + 1)); fi; }

# The stand-in Darling tree, x86Sim's darling-userns, a runtime and two devices, A and B.
mkdir -p "$T/app/darling" "$T/app/darling-userns/bin" "$S" "$R/runtimes/rt/RuntimeRoot"
echo "$ID" > "$T/app/darling-userns/.x86sim-complete"
ln -s "$T/app/darling-userns" "$R/darling-prefix"
cat > "$T/app/darling-userns/bin/darling" <<'EOF'
#!/bin/bash
p=$(cat "$X86SIM_SCRATCH/userns-testid.pid")
[[ -e /proc/$p/root/opt/x86sim/.holder-testid ]] || { echo "stand-in: no holder" >&2; exit 1; }
exec nsenter --preserve-credentials -t "$p" -U -m -- "$@"
EOF
chmod +x "$T/app/darling-userns/bin/darling"
device() { mkdir -p "$R/var/device-a64-$1/data/var/run" && echo rt > "$R/var/device-a64-$1/runtime"; }
device A
device B
plist() { echo "$1" > "$R/var/device-a64-B/data/var/run/launchd_bootstrap.plist"; }
# darling PREFIX CMD...: CMD through the wrapper for device PREFIX (A or B)
darling() { local d=$1; shift; X86SIM_ROOT=$R X86SIM_SCRATCH=$S DPREFIX=$S/a64prefix-$d "$here/bin/darling" "$@"; }
holders() { home_holders "$S" | wc -l; }
# phone PREFIX PID: a stand-in for PREFIX's phone (an mldr command line naming the prefix) in holder PID
phone() { nsenter --preserve-credentials -t "$2" -U -m -- bash -c "exec -a 'mldr!$S/a64prefix-$1/bin/launchd_sim' sleep 600" & }
# old_holder DIR: a holder as x86Sim's darling-userns starts one (private propagation) in DIR; prints its pid
old_holder() {
	mkdir -p "$1/userns-opt-$ID/x86sim" && : > "$1/userns-opt-$ID/x86sim/.holder-$ID"
	X86SIM_SCRATCH=$1 setsid unshare -r -m bash -c 'mount --bind "$1" /opt && echo $$ > "$2" && exec sleep 2147483647' \
		sh "$1/userns-opt-$ID" "$1/userns-$ID.pid" < /dev/null > /dev/null 2>&1 &
	for _ in $(seq 50); do [[ -s $1/userns-$ID.pid ]] && break; sleep 0.1; done
	cat "$1/userns-$ID.pid"
}
ns() { readlink "/proc/$1/ns/mnt"; }

if [[ $mode == shared ]]; then
	# A volume mounted on a device's data/var after the holder started is seen by the next command.
	darling B true
	first=$(cat "$S/simyard-userns/main/userns-$ID.pid")
	check "the holder's / is a slave" '[[ $(nsenter --preserve-credentials -t "$first" -U -m findmnt -no PROPAGATION /) == *slave* ]]'
	phone A "$first"
	sleep 0.2
	mount -t tmpfs vol "$R/var/device-a64-B/data/var" && mkdir "$R/var/device-a64-B/data/var/run" && plist volume
	check "a data/var volume mounted later is seen" '[[ $(darling B cat "$R/var/device-a64-B/data/var/run/launchd_bootstrap.plist") == volume ]]'
	check "the same holder serves it, phone A in it untouched" '[[ $(cat "$S/simyard-userns/main/userns-$ID.pid") == "$first" ]] && kill -0 "$first" && [[ -n $(ns_members "$first") ]]'
	umount "$R/var/device-a64-B/data/var"

	# A volume mounted on var/ itself.
	mount -t tmpfs var "$R/var" && device A && device B && plist var
	check "a var/ volume mounted later is seen" '[[ $(darling B cat "$R/var/device-a64-B/data/var/run/launchd_bootstrap.plist") == var ]]'
	umount "$R/var"
	pkill -f "mldr!$S/" || true
	sleep 0.2

	# An old private holder (the old wrapper's key folder) where phone A runs, then a volume for stopped phone B.
	kill "$(cat "$S/simyard-userns/main/userns-$ID.pid")"
	old=$(old_holder "$S/simyard-userns/rt-57")
	phone A "$old"
	sleep 0.2
	mount -t tmpfs vol "$R/var/device-a64-B/data/var" && mkdir "$R/var/device-a64-B/data/var/run" && plist volume
	check "the old holder does not see the volume" '[[ ! -e /proc/$old/root$R/var/device-a64-B/data/var/run/launchd_bootstrap.plist ]]'
	check "B's next command sees it" '[[ $(darling B cat "$R/var/device-a64-B/data/var/run/launchd_bootstrap.plist") == volume ]]'
	check "B ran in a new holder, not the old one" '[[ $(darling B readlink /proc/self/ns/mnt) != "$(ns "$old")" ]]'
	check "the old holder and phone A live on" 'kill -0 "$old" && [[ -n $(ns_members "$old") ]]'
	check "A's commands still reach A's holder" '[[ $(darling A readlink /proc/self/ns/mnt) == "$(ns "$old")" ]]'
	pkill -f "mldr!$S/" || true
	sleep 0.2
	touch -d '1 minute ago' "$S/simyard-userns/rt-57/.picked"
	darling B true
	check "once A stops, the old holder and its folder go" '! kill -0 "$old" 2> /dev/null && [[ ! -e $S/simyard-userns/rt-57 ]]'
	check "one holder left" '[[ $(holders) == 1 ]]'
	umount "$R/var/device-a64-B/data/var"

	# Idle holders of another Darling build (x86Sim's own folder) and an orphan in main are stopped.
	mkdir -p "$S/other"
	other=$(ID=oldid old_holder "$S")
	orphan=$(old_holder "$S/other") && rm -f "$S/other/userns-$ID.pid"
	darling B true
	check "the other build's idle holder and the orphan are stopped" '! kill -0 "$other" 2> /dev/null && ! kill -0 "$orphan" 2> /dev/null'
	check "one holder left" '[[ $(holders) == 1 ]]'

	# Two first boots at once start one holder.
	kill "$(cat "$S/simyard-userns/main/userns-$ID.pid")"
	sleep 0.2
	darling A true & darling B true & wait
	check "two first boots at once: one holder" '[[ $(holders) == 1 ]]'
else
	# No propagation on this host: a holder per view, so a mount made later gets a new holder that sees it.
	darling B true
	check "the host's / is not shared: a view-keyed holder" '[[ $(holders) == 1 && -n $(compgen -G "$S/simyard-userns/view-*") ]]'
	mount -t tmpfs vol "$R/var/device-a64-B/data/var" && mkdir "$R/var/device-a64-B/data/var/run" && plist volume
	touch -d '1 minute ago' "$S"/simyard-userns/view-*/.picked
	check "a data/var volume mounted later is seen" '[[ $(darling B cat "$R/var/device-a64-B/data/var/run/launchd_bootstrap.plist") == volume ]]'
	check "the old view's idle holder is gone" '[[ $(holders) == 1 ]]'
	umount "$R/var/device-a64-B/data/var"
fi
exit $((fails > 0))

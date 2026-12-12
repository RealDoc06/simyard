#!/bin/bash
# scripts/userns/test.sh: tests of the Darling wrapper (bin/darling) and its holders (holders.sh), without sudo or
# Darling. It re-runs itself in an unprivileged user and mount namespace whose / is made shared, then private, so
# tmpfs mounts stand in for the volumes and runtimes the host mounts. x86Sim's darling-userns is a stand-in that
# joins the holder its pidfile names with nsenter, as the real one does. A stand-in phone has Darling's layout: its
# own mount namespace in the holder's user namespace, a `darlingserver` whose first argument is the prefix (and,
# unless told otherwise, $prefix/.init.pid naming it), and a process that names the prefix only in its environment.
# One line per check, PASS or FAIL, and TIME lines; exits 1 on a FAIL. Needs util-linux (unshare, nsenter, flock) and
# python3. Run by scripts/userns/test.test.ts.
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
# On EXIT, also after a FAIL or an error: no holder, phone or folder is left behind.
cleanup() {
	local h m
	set +e
	home_holders "$S"
	for h in "${HOLDERS[@]}"; do
		ns_members "$h" || true
		for m in "${MEMBERS[@]}"; do kill "$m" 2> /dev/null || true; done
		kill "$h" 2> /dev/null || true
	done
	umount -R "$T" 2> /dev/null || true
	rm -rf "$T"
}
trap cleanup EXIT
check() { if eval "$2"; then echo "PASS $mode: $1"; else echo "FAIL $mode: $1"; fails=$((fails + 1)); fi; }

# The stand-in Darling tree, x86Sim's darling-userns, a runtime and devices A to D.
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
for d in A B C D; do device "$d"; done
plist() { echo "$1" > "$R/var/device-a64-B/data/var/run/launchd_bootstrap.plist"; }
bplist=$R/var/device-a64-B/data/var/run/launchd_bootstrap.plist
# darling DEVICE CMD...: CMD through the wrapper for DEVICE's prefix
darling() { local d=$1; shift; X86SIM_ROOT=$R X86SIM_SCRATCH=${SCRATCH:-$S} DPREFIX=$S/a64prefix-$d "$here/bin/darling" "$@"; }
count() { home_holders "$S"; echo "${#HOLDERS[@]}"; }
main() { cat "$S/simyard-userns/main/userns-$ID.pid"; }
userns() { readlink "/proc/$1/ns/user"; }
# phone DEVICE HOLDER [noinit|noserver]: a stand-in phone of DEVICE in HOLDER
phone() {
	local pre=$S/a64prefix-$1
	mkdir -p "$pre"
	printf 'import ctypes, time\nctypes.CDLL(None).prctl(15, b"darlingserver", 0, 0, 0)\ntime.sleep(600)\n' > "$pre/__main__.py"
	nsenter --preserve-credentials -t "$2" -U -m -- unshare -m bash -c '
		if [[ $2 != noserver ]]; then
			(exec -a darlingserver python3 "$1") &
			[[ $2 == noinit ]] || printf "%s" $! > "$1/.init.pid"
		fi
		DPREFIX=$1 A64_DPREFIX=$1 exec sleep 600' sh "$pre" "${3:-}" < /dev/null > /dev/null 2>&1 &
	sleep 0.5
}
# stop HOLDER: the phones in HOLDER end
stop() {
	local m
	ns_members "$1" || true
	for m in "${MEMBERS[@]}"; do kill "$m" 2> /dev/null || true; done
	rm -f "$S"/a64prefix-*/.init.pid
	sleep 0.3
}
# old_holder DIR: a holder as x86Sim's darling-userns starts one (private propagation) in DIR; prints its pid
old_holder() {
	mkdir -p "$1/userns-opt-$ID/x86sim" && : > "$1/userns-opt-$ID/x86sim/.holder-$ID"
	X86SIM_SCRATCH=$1 setsid unshare -r -m bash -c 'mount --bind "$1" /opt && echo $$ > "$2" && exec sleep 2147483647' \
		sh "$1/userns-opt-$ID" "$1/userns-$ID.pid" < /dev/null > /dev/null 2>&1 &
	local p=
	for _ in $(seq 50); do
		read -r p 2> /dev/null < "$1/userns-$ID.pid" && is_holder "$p" && break
		sleep 0.1
	done
	echo "$p"
}
age() { touch -d '1 minute ago' "$@"; }
# alive PID: PID runs (a holder this script started stays its zombie child until bash reaps it)
alive() { ! gone "$1"; }
# timed N DEVICE: milliseconds per wrapper call, the mean of N
timed() {
	local t0 i
	t0=$(date +%s%N)
	for ((i = 0; i < $1; i++)); do darling "$2" true; done
	echo $((($(date +%s%N) - t0) / $1 / 1000000))
}

if [[ $mode == shared ]]; then
	# A volume mounted on a device's data/var after the holder started is seen; a phone in that holder is busy.
	(cd "$T/app" && darling B true)
	first=$(main)
	check "the holder runs in /, not in its caller's folder" '[[ $(readlink "/proc/$first/cwd") == / ]]'
	printf '%s' "$ID" > "$T/app/darling-userns/.x86sim-complete" && printf rt > "$R/var/device-a64-D/runtime"
	echo 08 > "$S/userns-stray.pid"
	check "a Darling id and a device runtime without a newline, and a pidfile holding 08, are read, with no error" '[[ $(darling D readlink /proc/self/ns/user 2>&1) == "$(userns "$first")" ]]'
	echo "$ID" > "$T/app/darling-userns/.x86sim-complete" && echo rt > "$R/var/device-a64-D/runtime"
	rm "$S/userns-stray.pid"
	check "the holder's / is a slave" '[[ $(nsenter --preserve-credentials -t "$first" -U -m findmnt -no PROPAGATION /) == *slave* ]]'
	phone A "$first"
	check "a phone in its own mount namespace counts as busy" 'busy "$first"'
	mount -t tmpfs vol "$R/var/device-a64-B/data/var" && mkdir "$R/var/device-a64-B/data/var/run" && plist volume
	check "a data/var volume mounted later is seen" '[[ $(darling B cat "$bplist") == volume ]]'
	check "the same holder serves it, phone A untouched" '[[ $(main) == "$first" ]] && busy "$first"'
	umount "$R/var/device-a64-B/data/var"
	mount -t tmpfs var "$R/var" && for d in A B C D; do device "$d"; done && plist var
	check "a var/ volume mounted later is seen" '[[ $(darling B cat "$bplist") == var ]]'
	umount "$R/var"
	t0=$(date +%s%N)
	for _ in $(seq 20); do X86SIM_SCRATCH=$S/simyard-userns/main "$R/darling-prefix/bin/darling" true; done
	echo "TIME $mode: x86Sim's darling stand-in alone, for scale: $((($(date +%s%N) - t0) / 20000000)) ms per call"
	echo "TIME $mode: steady state, phone A running: $(timed 20 B) ms per call"
	stop "$first"
	echo "TIME $mode: steady state, no phone: $(timed 20 B) ms per call"

	# An old private holder (the old wrapper's key folder) with phones A (.init.pid), C (a darlingserver whose first
	# argument is the prefix, no .init.pid) and D (no server, the prefix only in its environment); then a volume for B.
	kill "$first"
	old=$(old_holder "$S/simyard-userns/rt-57")
	phone A "$old"
	phone C "$old" noinit
	phone D "$old" noserver
	mount -t tmpfs vol "$R/var/device-a64-B/data/var" && mkdir "$R/var/device-a64-B/data/var/run" && plist volume
	check "the old holder does not see the volume" '[[ ! -e /proc/$old/root$bplist ]]'
	check "B's next command sees it" '[[ $(darling B cat "$bplist") == volume ]]'
	check "B ran in a new holder" '[[ $(darling B readlink /proc/self/ns/user) != "$(userns "$old")" ]]'
	check "A reaches its holder (.init.pid)" '[[ $(darling A readlink /proc/self/ns/user) == "$(userns "$old")" ]]'
	check "C reaches its holder (darlingserver's argument)" '[[ $(darling C readlink /proc/self/ns/user) == "$(userns "$old")" ]]'
	check "D reaches its holder (environment)" '[[ $(darling D readlink /proc/self/ns/user) == "$(userns "$old")" ]]'
	echo "TIME $mode: two holders, three phones: $(timed 10 B) ms per call"
	age "$S/simyard-userns/rt-57/.picked-$ID"
	darling B true
	check "past 30 s the old holder lives on while its phones run" 'alive "$old" && [[ -e $S/simyard-userns/rt-57/userns-$ID.pid ]]'
	stop "$old"
	age "$S/simyard-userns/rt-57/.picked-$ID"
	darling B true
	check "once they stop, the old holder and its folder go" '! alive "$old" && [[ ! -e $S/simyard-userns/rt-57 ]]'
	check "one holder left" '[[ $(count) == 1 ]]'
	umount "$R/var/device-a64-B/data/var"

	# A reused pid: A's .init.pid names C's darlingserver, in another holder. A still reaches its own.
	phone A "$(main)"
	cheld=$(old_holder "$S/simyard-userns/rt-59")
	phone C "$cheld"
	cp "$S/a64prefix-C/.init.pid" "$S/a64prefix-A/.init.pid"
	check "a .init.pid naming another prefix's server is not followed" '[[ $(darling A readlink /proc/self/ns/user) == "$(userns "$(main)")" ]]'
	stop "$cheld"
	stop "$(main)"

	# D, with no server, shows in two holders' environments: an orphan's (no pidfile, the lower pid, scanned first)
	# and one a pidfile names. D reaches the second.
	orphan=$(old_holder "$S/other") && rm -f "$S/other/userns-$ID.pid"
	phone D "$orphan" noserver
	named=$(old_holder "$S/simyard-userns/rt-60")
	phone D "$named" noserver
	check "an unusable holder does not hide a usable one" '[[ $(darling D readlink /proc/self/ns/user) == "$(userns "$named")" ]]'
	stop "$orphan"
	stop "$named"
	age "$S/simyard-userns/rt-59/.picked-$ID" "$S/simyard-userns/rt-60/.picked-$ID" 2> /dev/null || true
	darling B true

	# Two holders name A: an orphan where only A's environment shows, and the one A's darlingserver runs in.
	orphan=$(old_holder "$S/other") && rm -f "$S/other/userns-$ID.pid"
	phone A "$orphan" noserver
	second=$(old_holder "$S/simyard-userns/rt-58")
	phone A "$second"
	check "A reaches the holder its darlingserver runs in" '[[ $(darling A readlink /proc/self/ns/user) == "$(userns "$second")" ]]'
	stop "$orphan"
	stop "$second"
	age "$S/simyard-userns/rt-58/.picked-$ID"
	darling B true
	check "the orphan and the idle old holder are stopped" '! alive "$orphan" && ! alive "$second" && [[ $(count) == 1 ]]'

	# A holder that ends while the wrapper scans does not fail the command.
	ok=1
	for _ in $(seq 10); do
		gone=$(old_holder "$S/gone") && rm -f "$S/gone/userns-$ID.pid"
		darling B true & w=$!
		kill "$gone"
		wait "$w" || ok=
	done
	check "holders ending during the scan do not fail the command" '[[ -n $ok ]]'

	# main is picked, then a volume is mounted before that command's phone has joined: the next command must not stop
	# main (its grace), and gets a holder keyed by the view.
	kill "$(main)"
	sleep 0.2
	rm -rf "$S/simyard-userns/main"
	grace=$(old_holder "$S/simyard-userns/main")
	darling A true
	mount -t tmpfs vol "$R/var/device-a64-B/data/var" && mkdir "$R/var/device-a64-B/data/var/run" && plist volume
	check "a just-picked main is not stopped, B gets a view-keyed holder" '[[ $(darling B cat "$bplist") == volume ]] && alive "$grace" && [[ -n $(compgen -G "$S/simyard-userns/view-*") ]]'
	age "$S/simyard-userns/main/.picked-$ID"
	darling B true
	check "past its grace, the idle stale main is replaced" '! alive "$grace" && [[ $(darling B cat "$bplist") == volume ]]'
	umount "$R/var/device-a64-B/data/var"

	# Grace is per Darling id: an idle holder of another id in main goes although main is picked all the time.
	other=$(ID=oldid old_holder "$S/simyard-userns/main")
	darling B true
	darling B true
	check "another id's idle holder in main is stopped" '! alive "$other" && [[ ! -e $S/simyard-userns/main/userns-oldid.pid ]]'

	# Before a runtime's unmount (runtime.sh): only idle private holders with a copy of its mounts are stopped.
	mount -t tmpfs rt "$R/runtimes/rt/RuntimeRoot"
	busyold=$(old_holder "$S/simyard-userns/r1")
	phone A "$busyold"
	justpicked=$(old_holder "$S/simyard-userns/r2")
	: > "$S/simyard-userns/r2/.picked-$ID"
	idle=$(old_holder "$S/simyard-userns/r3")
	slave=$(main)
	reap_runtime_holders "$S" "$R/runtimes/rt"
	check "the runtime's idle private holder is stopped" '! alive "$idle"'
	check "busy, just-picked and slave holders are left" 'alive "$busyold" && alive "$justpicked" && alive "$slave"'
	stop "$busyold"
	umount "$R/runtimes/rt/RuntimeRoot"

	# A slave holder whose copy of the runtime is private (the host's mount was private when the holder started): the
	# host's unmount does not reach that copy, so it is stopped. The runtime's path has a space (mountinfo escapes it)
	# and is given with a trailing slash.
	for h in $(count > /dev/null; echo "${HOLDERS[@]}"); do kill "$h"; done
	sleep 0.2
	mkdir -p "$R/runtimes/r t/RuntimeRoot"
	mount -t tmpfs rt "$R/runtimes/r t/RuntimeRoot" && mount --make-private "$R/runtimes/r t/RuntimeRoot"
	darling B true
	pinned=$(main)
	age "$S/simyard-userns/main/.picked-$ID"
	reap_runtime_holders "$S" "$R/runtimes/r t/"
	check "a slave holder with a private copy of the runtime (a space in its path) is stopped" '! alive "$pinned"'
	umount "$R/runtimes/r t/RuntimeRoot"

	# Two first boots at once start one holder; a scratch path with a trailing slash is the same home.
	for h in $(count > /dev/null; echo "${HOLDERS[@]}"); do kill "$h"; done
	sleep 0.2
	darling A true & darling B true & wait
	check "two first boots at once: one holder" '[[ $(count) == 1 ]]'
	check "X86SIM_SCRATCH with a trailing slash: the same holder" '[[ $(SCRATCH=$S/ darling B readlink /proc/self/ns/user) == "$(userns "$(main)")" && $(count) == 1 ]]'
else
	# No propagation on this host: main does not see a later mount, so it is replaced while idle, and a holder keyed
	# by the view serves while a phone runs in main.
	darling B true
	# An AOT build (a test prefix, the runtime in A64_RUNTIME) sees a runtime mounted later.
	mount -t tmpfs rt "$R/runtimes/rt/RuntimeRoot" && echo rt > "$R/runtimes/rt/RuntimeRoot/f"
	age "$S/simyard-userns/main/.picked-$ID"
	check "an AOT build sees a runtime mounted later" '[[ $(X86SIM_ROOT=$R X86SIM_SCRATCH=$S DPREFIX=$S/a64testprefix A64_RUNTIME=$R/runtimes/rt/RuntimeRoot "$here/bin/darling" cat "$R/runtimes/rt/RuntimeRoot/f") == rt ]]'
	umount "$R/runtimes/rt/RuntimeRoot"
	age "$S/simyard-userns/main/.picked-$ID"
	darling B true
	first=$(main)
	mount -t tmpfs vol "$R/var/device-a64-B/data/var" && mkdir "$R/var/device-a64-B/data/var/run" && plist volume
	age "$S/simyard-userns/main/.picked-$ID"
	check "idle main that does not see a later mount is replaced" '[[ $(darling B cat "$bplist") == volume ]] && ! alive "$first" && [[ $(count) == 1 ]]'
	busymain=$(main)
	phone A "$busymain"
	phone D "$busymain" noserver
	mount -t tmpfs run "$R/var/device-a64-B/data/var/run" && plist again
	mount -t tmpfs dvol "$R/var/device-a64-D/data/var"
	age "$S/simyard-userns/main/.picked-$ID"
	check "D, starting in a stale main with no server yet, still reaches it" '[[ $(darling D readlink /proc/self/ns/user) == "$(userns "$busymain")" && $(count) == 1 ]]'
	age "$S/simyard-userns/main/.picked-$ID"
	check "with a phone in main, a view-keyed holder serves" '[[ $(darling B cat "$bplist") == again ]] && alive "$busymain" && [[ -n $(compgen -G "$S/simyard-userns/view-*") ]]'
	check "A still reaches main" '[[ $(darling A readlink /proc/self/ns/user) == "$(userns "$busymain")" ]]'
	stop "$busymain"
	umount "$R/var/device-a64-D/data/var"
	umount "$R/var/device-a64-B/data/var/run"
	umount "$R/var/device-a64-B/data/var"
fi
exit $((fails > 0))

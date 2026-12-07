#!/usr/bin/env python3
# tap14.py RUNS PHONE: launch, then tap at once (home b). Each run: terminate Counter, write the phone's app
# accessibility setting off (as PR #31 leaves it), wait 15 s, `simyard launch`, and the moment it returns
# `simyard tap` on the counter button its screen named. Pass: the tap's screen says "Count: 1". One JSON line per run.
import json, os, re, subprocess, sys, time
runs, phone = int(sys.argv[1]), sys.argv[2]
H = os.path.expanduser
env = dict(os.environ, SIMYARD_HOME=H("~/sy/b"))
sy = H("~/wt/pm/bin/simyard")
B = "dev.simyard.Counter"
ok = 0
for r in range(runs):
    subprocess.run([sy, "terminate", "--phone", phone, "--bundle", B], env=env, capture_output=True)
    subprocess.run(["node", H("~/wt/xb.mjs"), "x86sim", "--phone", phone, "spawn", "defaults", "write", "com.apple.Accessibility", "ApplicationAccessibilityEnabled", "-bool", "false"], env=env, capture_output=True)
    time.sleep(15)
    t0 = time.monotonic()
    lo = subprocess.run([sy, "launch", "--phone", phone, "--bundle", B], env=env, capture_output=True, text=True).stdout
    t1 = time.monotonic()
    line = next((l for l in lo.splitlines() if "id=counter" in l), "")
    ref = (re.match(r"^@e\d+", line) or [None])[0]
    to = subprocess.run([sy, "tap", "--phone", phone, "--ref", ref], env=env, capture_output=True, text=True).stdout if ref else ""
    t2 = time.monotonic()
    good = "Count: 1" in to
    ok += good
    print(json.dumps({"run": r + 1, "launch_s": round(t1 - t0, 2), "tap_s": round(t2 - t1, 2), "ref": ref, "launch_line": line[:120],
                      "pass": good, "tap_counter": next((l[:120] for l in to.splitlines() if "id=counter" in l), to[-200:])}), flush=True)
print(f"TAP14DONE {ok}/{runs}", flush=True)

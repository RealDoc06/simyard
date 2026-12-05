#!/usr/bin/env python3
# lm.py RUNS [ENV=VAL...]: cold launches of Counter on the sy/b phone. Per run: seconds until the app process
# exists, until `simyard launch` returns (it reads the screen), the app CPU seconds by then and 20 s after the
# start, and when the app had used 90% of that (its start-up work is over).
import glob, os, subprocess, sys, time
runs = int(sys.argv[1]); hz = os.sysconf("SC_CLK_TCK")
env = dict(os.environ, SIMYARD_HOME=os.path.expanduser("~/sy/b"))
base = "/sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/x86sim.slice"
def procs():
    out = {}
    for scope in glob.glob(base + "/x86sim-*.scope"):
        try: pids = open(scope + "/cgroup.procs").read().split()
        except OSError: continue
        for p in pids:
            try: s = open(f"/proc/{p}/stat").read()
            except OSError: continue
            if s[s.index("(") + 1:s.rindex(")")] != "Counter": continue
            f = s[s.rindex(")") + 2:].split(); out[p] = (int(f[11]) + int(f[12])) / hz
    return out
sy = os.path.expanduser("~/wt/b/bin/simyard")
for r in range(runs):
    subprocess.run([sy, "terminate", "--bundle", "dev.simyard.Counter"], env=env, capture_output=True)
    time.sleep(6)
    old = set(procs()); t0 = time.time()
    p = subprocess.Popen([sy, "launch", "--bundle", "dev.simyard.Counter"], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    appear = ret = cpu_ret = None; trace = []
    while time.time() - t0 < 20:
        cur = {k: v for k, v in procs().items() if k not in old}
        now = time.time() - t0
        if cur:
            if appear is None: appear = now
            trace.append((now, max(cur.values())))
        if ret is None and p.poll() is not None:
            ret = now; cpu_ret = trace[-1][1] if trace else 0
        time.sleep(0.05)
    out = p.communicate()[0].decode()
    total = trace[-1][1] if trace else 0
    t90 = next((t for t, c in trace if c >= 0.9 * total), 0)
    ok = "Count: 0" in out
    load = open("/proc/loadavg").read().split()[0]; io = open("/proc/pressure/io").readline().split()[1]
    print(f"run {r+1}: process {appear or 0:.2f} s, launch returned {ret or 0:.2f} s (cpu {cpu_ret or 0:.2f}), cpu at 20 s {total:.2f}, 90% at {t90:.2f} s, screen {ok}, load {load} io {io}", flush=True)

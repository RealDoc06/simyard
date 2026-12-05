#!/usr/bin/env python3
# pair.py RUNS TAG [rec]: cold launches of Counter on the sy/b phone, the stock (old) and the patched (new)
# translator alternating: libarm64jit.so is exchanged before each launch (the translator is loaded per process and
# each has its own image in the cache). Per run: seconds until `simyard launch` returns, app CPU seconds 20 s after
# the start, which image the app loaded. With "rec" each launch is recorded (frames counted by frames.mjs after).
import glob, os, shutil, subprocess, sys, time
runs = int(sys.argv[1]); tag = sys.argv[2]; rec = len(sys.argv) > 3; hz = os.sysconf("SC_CLK_TCK")
H = os.path.expanduser
env = dict(os.environ, SIMYARD_HOME=H("~/sy/b"))
J = H("~/sy/b/x86sim/data/app/0.10.2/darling/libexec/darling/usr/libexec/darling/libarm64jit.so"); K = H("~/sy/b/tmp/pair")
base = "/sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/x86sim.slice"
def procs():
    out = {}
    for scope in glob.glob(base + "/x86sim-*.scope"):
        try: pids = open(scope + "/cgroup.procs").read().split()
        except OSError: continue
        for p in pids:
            try: s = open(f"/proc/{p}/stat").read(); e = open(f"/proc/{p}/environ", "rb").read()
            except OSError: continue
            if s[s.index("(") + 1:s.rindex(")")] != "Counter" or b"/sy/b/" not in e: continue
            f = s[s.rindex(")") + 2:].split(); out[p] = (int(f[11]) + int(f[12])) / hz
    return out
def image(pid):
    try: m = open(f"/proc/{pid}/maps").read()
    except OSError: return "?"
    return ",".join(sorted({l.rsplit("/", 1)[1][-12:-4] for l in m.splitlines() if l.endswith(".aot")})) or "none"
sy = H("~/wt/p30/bin/simyard")
for r in range(runs):
    v = ("old", "new")[r % 2]
    shutil.copy2(f"{K}/{v}.so", J + ".tmp"); os.replace(J + ".tmp", J)
    subprocess.run([sy, "terminate", "--bundle", "dev.simyard.Counter"], env=env, capture_output=True)
    time.sleep(6)
    video = H(f"~/logs/b/pair/{tag}-{r+1:02d}-{v}.mp4")
    if rec: subprocess.run([sy, "record_start", "--path", video], env=env, capture_output=True); time.sleep(1)
    old = set(procs()); t0 = time.time()
    p = subprocess.Popen([sy, "launch", "--bundle", "dev.simyard.Counter"], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    appear = ret = None; trace = []; img = "?"
    while time.time() - t0 < 20:
        cur = {k: c for k, c in procs().items() if k not in old}
        now = time.time() - t0
        if cur:
            if appear is None: appear = now
            trace.append((now, max(cur.values())))
            if img in ("?", "none"): img = image(max(cur, key=cur.get))
        if ret is None and p.poll() is not None: ret = now
        time.sleep(0.05)
    out = p.communicate()[0].decode()
    if rec: subprocess.run([sy, "record_stop"], env=env, capture_output=True)
    total = trace[-1][1] if trace else 0
    t90 = next((t for t, c in trace if c >= 0.9 * total), 0)
    ok = "Count: 0" in out
    load = open("/proc/loadavg").read().split()[0]; io = open("/proc/pressure/io").readline().split()[1]
    print(f"{tag} {r+1:02d} {v}: launch returned {ret or 0:.2f} s, cpu at 20 s {total:.2f}, 90% at {t90:.2f} s, image {img}, screen {ok}, load {load} io {io}", flush=True)
shutil.copy2(f"{K}/new.so", J + ".tmp"); os.replace(J + ".tmp", J)
print("PAIRDONE", flush=True)

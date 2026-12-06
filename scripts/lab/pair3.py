#!/usr/bin/env python3
import glob, os, re, shutil, subprocess, sys, time
runs = int(sys.argv[1]); tag = sys.argv[2]; rec = len(sys.argv) > 3; hz = os.sysconf("SC_CLK_TCK")
H = os.path.expanduser
env = dict(os.environ, SIMYARD_HOME=H("~/sy/b"))
J = H("~/sy/b/x86sim/data/app/0.10.2/darling/libexec/darling/usr/libexec/darling/libarm64jit.so")
K = H("~/sy/b/tmp/pair")
base = "/sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/x86sim.slice"
sy = H("~/wt/p30f/bin/simyard")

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
    imgs = set()
    for l in m.splitlines():
        mm = re.search(r"([0-9a-f]{8})\.aot", l)
        if mm: imgs.add(mm.group(1))
    return ",".join(sorted(imgs)) or "none"

os.makedirs(H("~/logs/b/pair"), exist_ok=True)
for r in range(runs):
    v = ("old", "fix")[r % 2]
    shutil.copy2(f"{K}/{v}.so", J + ".tmp"); os.replace(J + ".tmp", J)
    subprocess.run([sy, "terminate", "--bundle", "dev.simyard.Counter"], env=env, capture_output=True)
    time.sleep(5)
    video = H(f"~/logs/b/pair/{tag}-{r+1:02d}-{v}.mp4")
    if os.path.exists(video): os.remove(video)
    if rec:
        rs = subprocess.run([sy, "record_start", "--path", video], env=env, capture_output=True, text=True)
        if rs.returncode != 0:
            subprocess.run([sy, "record_stop"], env=env, capture_output=True)
            time.sleep(1)
            rs = subprocess.run([sy, "record_start", "--path", video], env=env, capture_output=True, text=True)
        time.sleep(1.0)
    old = set(procs()); t0 = time.monotonic()
    p = subprocess.Popen([sy, "launch", "--bundle", "dev.simyard.Counter"], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    appear = ret = None; trace = []; img = "?"
    while True:
        cur = {k: c for k, c in procs().items() if k not in old}
        now = time.monotonic() - t0
        if cur:
            if appear is None: appear = now
            trace.append((now, max(cur.values())))
            if img in ("?", "none"): img = image(max(cur, key=cur.get))
        if ret is None and p.poll() is not None: ret = now
        if now >= 20.0 and ret is not None: break
        if now >= 60.0: break
        time.sleep(0.05)
    out = p.communicate()[0].decode("utf-8", "replace")
    if ret is None: ret = time.monotonic() - t0
    if rec:
        time.sleep(0.5)
        subprocess.run([sy, "record_stop"], env=env, capture_output=True)
    total = trace[-1][1] if trace else 0.0
    cpu20 = max((c for t, c in trace if t <= 20.0), default=total)
    t90 = next((t for t, c in trace if c >= 0.9 * cpu20), 0.0) if cpu20 > 0 else 0.0
    ok = "Count: 0" in out
    vsz = os.path.getsize(video) if rec and os.path.exists(video) else 0
    load = open("/proc/loadavg").read().split()[0]
    io = open("/proc/pressure/io").readline().split()[1]
    print(f"{tag} {r+1:02d} {v}: appear {appear or 0:.2f}s, launch {ret:.2f}s, cpu20 {cpu20:.2f}s, t90 {t90:.2f}s, img {img}, ok {ok}, mp4 {vsz}, load {load} io {io}", flush=True)

shutil.copy2(f"{K}/fixed.so", J + ".tmp"); os.replace(J + ".tmp", J)
print("PAIR3DONE", flush=True)

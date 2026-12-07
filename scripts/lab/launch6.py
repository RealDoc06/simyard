#!/usr/bin/env python3
# launch6.py RUNS PHONE BUNDLE[,BUNDLE...]: where a cold launch goes (sy/b). For each run and bundle, in turn: terminate
# the app, wait 15 s, then `simyard launch` while this script watches, all on the host's monotonic clock:
#   - the frame ring (as pair5.py): first change of the screen (SpringBoard's zoom starts) and the first app frame
#     (the first frame from which every later frame matches the settled screen);
#   - the app's process: first seen under its name (new /proc entries, 10 ms poll; start time from its stat) and its main thread's state and wchan every 10 ms;
#   - every process of home b (environ holds /sy/b/): utime+stime every 250 ms, and per-thread run / runqueue time
#     (schedstat) of the busy ones at the start, the first app frame and the end;
#   - the translator's log of the app (dyld_sim prepare done, jitcache load) and the profile ticks
#     (X86SIM_A64_PROFILE=1 in the device's translator.conf) of the app, SpringBoard, backboardd and runningboardd.
# With PROF=DIR: x86Sim's sampler (prof.cpp, as `x86sim profile`) also runs in SpringBoard, backboardd and
# runningboardd from just before the launch and in the app from when it is first seen, until the end; raw files in DIR.
# The app's sampler starts only once its translator log says dyld_sim is done (its SIGUSR1 handler is in place
# by then; a SIGUSR1 before it ends the process).
# READER=0: nobody reads frames (no deadline stamped, the ring is not read). LAUNCHER=x86sim: `x86sim launch`
# (no screen read by the command) instead of `simyard launch`. WINDOW=S: every launch is watched for S seconds.
# AXOFF=all: before every run. AXOFF=alt: before odd runs (1, 3, ...) the phone's ApplicationAccessibilityEnabled is written off without the change
# notification, as PR #31 does after a launch; even runs start with it on, as the previous launch's screen read left it.
# Either way the app's mapped accessibility bundles are counted every 20 ms ("axb": (s, count) at each change).
# "ring": simfb's counters over the watch (presents from backboardd, copies into the ring, superseded).
# XARGS="...": extra `x86sim launch` options before the bundle (LAUNCHER=x86sim), e.g. --env X86SIM_AX_LOG=1 --console
# --console-secs 20; the command's whole output is then kept ("out").
# One JSON line per launch to stdout, then LAUNCH6DONE. Reads only; the phone stays as it was apart from the launches.
import ctypes, glob, json, mmap, os, re, struct, subprocess, sys, time
runs, phone, bundles = int(sys.argv[1]), sys.argv[2], sys.argv[3].split(",")
H = os.path.expanduser
env = dict(os.environ, SIMYARD_HOME=H("~/sy/b"))
sy = H("~/wt/pm/bin/simyard")
LOGS = H(f"~/sy/b/x86sim/cache/a64prefix-{phone}/private/var/tmp/x86sim-a64")
EXE = {"dev.simyard.Counter": "Counter", "com.apple.Preferences": "Preferences"}
KEY = ("SpringBoard", "backboardd", "runningboardd")
HZ = os.sysconf("SC_CLK_TCK")
u32 = lambda b, o: struct.unpack_from("<I", b, o)[0]
u64 = lambda b, o: struct.unpack_from("<Q", b, o)[0]
ring_path = f"/run/user/1000/x86sim-a64-{phone}-simfb.ring"

def rd(p):
    try:
        with open(p, "rb") as f: return f.read()
    except OSError: return None

def stat(pid):
    """(comm, state, utime+stime s, start s since boot) or None"""
    b = rd(f"/proc/{pid}/stat")
    if not b: return None
    i = b.rindex(b")"); f = b[i + 2:].split()
    return b[b.index(b"(") + 1:i].decode(), f[0].decode(), (int(f[11]) + int(f[12])) / HZ, int(f[19]) / HZ

mine = {}  # pid -> is a home b process
def phone_pids():
    out = []
    for d in os.listdir("/proc"):
        if not d.isdigit(): continue
        p = int(d)
        if p not in mine:
            e = rd(f"/proc/{p}/environ"); mine[p] = bool(e and b"/sy/b/" in e)
        if mine[p]: out.append(p)
    return out

def cpu_all(pids):
    r = {}
    for p in pids:
        s = stat(p)
        if s: r[p] = (s[0], s[2])
    return r

def sched(pid):
    """sum over threads of (on-cpu s, runqueue wait s)"""
    run = wait = 0
    try: tids = os.listdir(f"/proc/{pid}/task")
    except OSError: return None
    for t in tids:
        b = rd(f"/proc/{pid}/task/{t}/schedstat")
        if b:
            a = b.split(); run += int(a[0]); wait += int(a[1])
    return run / 1e9, wait / 1e9

def thumb(mm):
    seq, latest = u64(mm, 32), u32(mm, 40)
    o = 64 + 32 * latest
    sseq, w, h, stride = u64(mm, o), u32(mm, o + 16), u32(mm, o + 20), u32(mm, o + 24)
    if not sseq: return None
    base = 4096 + latest * u32(mm, 12)
    px = b"".join(mm[base + y * stride + 1: base + y * stride + w * 4: 32] for y in range(0, h, 8))
    return (sseq, px) if u64(mm, o) == sseq else None

def diff(a, b): return sum(abs(x - y) for x, y in zip(a[::4], b[::4])) / max(1, len(a) // 4)

def profile_ticks(name):
    """(newest log of that program, its text, [(wall s since process start, cpu s, translate s, blocks)])"""
    logs = sorted(glob.glob(f"{LOGS}/{name}.*.log"), key=os.path.getmtime)
    if not logs: return None, "", []
    t = open(logs[-1], errors="replace").read()
    ticks = [tuple(map(float, m)) for m in re.findall(r"profile: wall ([\d.]+)s cpu ([\d.]+)s translate ([\d.]+)s blocks (\d+)", t)]
    return logs[-1], t, ticks

boot = lambda: time.clock_gettime(time.CLOCK_BOOTTIME)
PROF = os.environ.get("PROF")
READER = os.environ.get("READER", "1") != "0"
LAUNCHER = os.environ.get("LAUNCHER", "simyard")
WINDOW = float(os.environ.get("WINDOW", "0"))
def ready_log(exe, since):
    """the app's translator log once it says dyld_sim is done: (path, Darwin pid) or None"""
    for f in sorted(glob.glob(f"{LOGS}/{exe}.*.log"), key=os.path.getmtime, reverse=True)[:2]:
        try:
            if os.path.getmtime(f) >= since and "dyld_sim prepare done" in open(f, errors="replace").read():
                return f, f.rsplit(".", 2)[-2]
        except OSError: pass
def by_gpid(exe, gpid):
    """the host pid of the phone's process named exe whose Darwin pid is gpid"""
    for d in os.listdir("/proc"):
        if d.isdigit() and (stat(int(d)) or ("",))[0] == exe:
            st = (rd(f"/proc/{d}/status") or b"").decode()
            ns = next((l.split()[1:] for l in st.splitlines() if l.startswith("NSpid:")), [])
            if len(ns) >= 2 and ns[-1] == gpid and b"/sy/b/" in (rd(f"/proc/{d}/environ") or b""): return int(d)
diag = []  # (host pid, udid, NSpid, debug dir) of each sampler request
libc = ctypes.CDLL(None, use_errno=True)
def envvar(pid, k):
    for v in (rd(f"/proc/{pid}/environ") or b"").split(b"\0"):
        if v.startswith(k.encode() + b"="): return v.split(b"=", 1)[1].decode()
def prof_req(hpid, body):
    """the request x86sim profile sends (profile.rs request): a file in the phone's debug dir, then SIGUSR1 with the tool value"""
    st = (rd(f"/proc/{hpid}/status") or b"").decode()
    ns = next((l.split()[1:] for l in st.splitlines() if l.startswith("NSpid:")), [])
    udid, d = envvar(hpid, "SIMULATOR_UDID") or "none", envvar(hpid, "X86SIM_A64_DEBUG_DIR") or "/run/user/1000"  # prof.cpp: "none" without one
    diag.append((hpid, udid, ns, d))
    if len(ns) < 2: return None
    path = f"{d}/x86sim-prof-req-{udid}-{ns[-1]}"
    open(path, "w").write(body)
    return path if libc.sigqueue(hpid, 10, ctypes.c_void_p(0x78367331)) == 0 else None
fd = os.open(ring_path, os.O_RDWR); mm = mmap.mmap(fd, 0)
for r in range(runs):
    for bundle in bundles:
        exe = EXE[bundle]
        subprocess.run([sy, "terminate", "--phone", phone, "--bundle", bundle], env=env, capture_output=True)
        ax_off = os.environ.get("AXOFF") == "all" or (os.environ.get("AXOFF") == "alt" and r % 2 == 0)
        if ax_off:
            subprocess.run(["node", H("~/wt/xb.mjs"), "x86sim", "--phone", phone, "spawn", "defaults", "write", "com.apple.Accessibility", "ApplicationAccessibilityEnabled", "-bool", "false"], env=env, capture_output=True)
        time.sleep(15)
        pids = phone_pids()
        keyp = {}
        for p in pids:
            s = stat(p)
            if s and s[0] in KEY: keyp[s[0]] = p
        old = set(os.listdir("/proc"))
        load = open("/proc/loadavg").read().split()[0]
        sched0 = {n: sched(p) for n, p in keyp.items()}
        cpu = [(0.0, cpu_all(pids))]
        frames, last_seq, stamped, app, seen, mt, cand, pend, want_prof, prof_pid = [], 0, 0.0, None, None, [], set(), None, False, None
        raws = {}
        if PROF:
            for n, p in keyp.items():
                raws[n] = f"{PROF}/raw-{n}-{bundle}-{r + 1}.txt"
                prof_req(p, f"start 1000 60 {raws[n]}\n")
            time.sleep(0.5)
        rs0 = struct.unpack_from("<4Q", mm, 192)
        t0 = time.monotonic(); b0 = boot(); w0 = time.time() - 1
        cmd = [sy, "launch", "--phone", phone, "--bundle", bundle] if LAUNCHER == "simyard" else ["node", H("~/wt/xb.mjs"), "x86sim", "--phone", phone, "launch", *os.environ.get("XARGS", "").split(), bundle]
        pr = subprocess.Popen(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        axb, nxt_ax = [], 0.0
        ret = None; nxt_cpu = 0.25; nxt_new = 0.0; nxt_mt = 0.0; sched_ff = None
        while True:
            now = time.monotonic(); t = now - t0
            if READER and now - stamped > 0.5:  # a reader wants frames for 3 s: simfb publishes every change
                mm[48:56] = struct.pack("<Q", time.time_ns() + 3_000_000_000); stamped = now
            if READER and u64(mm, 32) != last_seq:
                f = thumb(mm)
                if f and f[0] != last_seq: last_seq = f[0]; frames.append((time.monotonic() - t0, f[1]))
            if app is None and t >= nxt_new:
                nxt_new = t + 0.01
                cur = set(os.listdir("/proc"))
                cand |= {d for d in cur - old if d.isdigit()}; old = cur
                for d in list(cand):
                    s = stat(int(d))
                    if not s: cand.discard(d); continue
                    if s[0] == exe:  # Darling's loader starts it under another name and renames it
                            e = rd(f"/proc/{d}/environ")
                            if e and b"/sy/b/" in e:
                                app, seen = int(d), t; mine[app] = True; pids.append(app)
                                if PROF:
                                    raws[exe] = f"{PROF}/raw-{exe}-{bundle}-{r + 1}.txt"
                                    want_prof = True; nxt_sig = t
                                break
            if app is not None and t >= nxt_mt:
                nxt_mt = t + 0.01
                s = rd(f"/proc/{app}/task/{app}/stat"); w = rd(f"/proc/{app}/task/{app}/wchan")
                if s: mt.append((round(t, 3), s[s.rindex(b")") + 2:s.rindex(b")") + 3].decode(), (w or b"").decode()))
            if app is not None and t >= nxt_ax:
                nxt_ax = t + 0.02
                n_ax = (rd(f"/proc/{app}/maps") or b"").count(b"AccessibilityBundles")
                if not axb or axb[-1][1] != n_ax: axb.append((round(t, 3), n_ax))
            if want_prof and t >= nxt_sig:  # only after dyld_sim: its translator's SIGUSR1 handler is in place
                nxt_sig = t + 0.01
                rl = ready_log(exe, w0)
                if rl and (hp := by_gpid(exe, rl[1])):
                    pend = prof_req(hp, f"start 1000 60 {raws[exe]}\n"); want_prof = False; prof_pid = hp
                    raws[exe + "_req"] = (round(t, 3), hp, app, rl[1]); nxt_sig = t + 0.05
            elif pend and t >= nxt_sig:  # taken when its request thread runs; asked again once a second
                nxt_sig = t + 0.05
                if not os.path.exists(pend): raws[exe + "_taken"] = round(t, 3); pend = None
                elif t - raws[exe + "_req"][0] > 1 and int(t * 20) % 20 == 0: libc.sigqueue(prof_pid, 10, ctypes.c_void_p(0x78367331))
            if t >= nxt_cpu:
                nxt_cpu = t + 0.25; cpu.append((t, cpu_all(pids)))
            if ret is None and pr.poll() is not None: ret = t
            if t > 120 or (WINDOW and t > WINDOW and ret is not None) or (not WINDOW and ret is not None and t > ret + 4 and frames and t > frames[-1][0] + 4): break
            time.sleep(0.002)
        ring_d = dict(zip(("submits", "superseded", "watchdog", "copied"), (b - a for a, b in zip(rs0, struct.unpack_from("<4Q", mm, 192)))))
        out = pr.communicate()[0].decode("utf-8", "replace")
        if pend and os.path.exists(pend): os.unlink(pend)
        if PROF:
            for n, p in list(keyp.items()) + ([(exe, prof_pid)] if prof_pid else []): prof_req(p, "stop\n")
            time.sleep(3)
        sched1 = {n: sched(p) for n, p in keyp.items()}
        if app: sched1[exe] = sched(app)
        final = frames[-1][1] if frames else b""
        fa = len(frames)
        while fa > 0 and diff(frames[fa - 1][1], final) < 2.0: fa -= 1
        first_app = frames[fa][0] if fa < len(frames) else None
        change = next((frames[i][0] for i in range(1, len(frames)) if diff(frames[i][1], frames[0][1]) >= 2.0), None)
        # cpu per program from t0 to the sample nearest the first app frame, and to the end
        def delta(until):
            a = cpu[0][1]; z = min(cpu, key=lambda c: abs(c[0] - until))[1] if until is not None else cpu[-1][1]
            d = {}
            for p, (n, c) in z.items():
                d[n] = d.get(n, 0) + c - (a[p][1] if p in a else 0)
            return {n: round(v, 2) for n, v in sorted(d.items(), key=lambda x: -x[1]) if v >= 0.05}
        timeline = []  # per 250 ms: cpu of the app, the key programs, and the rest of home b
        for (ta, a), (tb, b) in zip(cpu, cpu[1:]):
            row = {}
            for p, (n, c) in b.items():
                k = n if n in KEY or n == exe else "rest"
                row[k] = row.get(k, 0) + c - (a[p][1] if p in a else 0)
            timeline.append((round(tb, 2), {k: round(v, 2) for k, v in row.items() if v > 0.005}))
        logs = {}
        for n in (exe,) + KEY:
            path, text, ticks = profile_ticks(n)
            m = re.search(r"dyld_sim prepare done at ([\d.]+) ms", text) if n == exe else None
            j = re.search(r"jitcache: loaded (\d+) blocks from (\S+) \(([\d.]+) MB, (\d+) ms\)", text) if n == exe else None
            logs[n] = {"log": os.path.basename(path) if path else None, "ticks": ticks[-6:],
                       **({"dyld_done_ms": float(m.group(1)) if m else None, "jitcache": j.group(0) if j else None} if n == exe else {})}
        s = stat(app) if app else None
        print(json.dumps({"run": r + 1, "bundle": bundle, "t0_mono": t0, "t0_boot": b0, "load": load, "launch_return": ret, "first_change": change,
                          "first_app_frame": first_app, "frames": len(frames), "frame_times": [(round(f[0], 3), round(diff(f[1], final), 1), round(diff(f[1], frames[i - 1][1]), 1) if i else None) for i, f in enumerate(frames)], "app_pid": app, "app_seen": seen,
                          "app_start": round(s[3] - b0, 3) if s else None, "out_ok": "error" not in out.lower(),
                          "cpu_to_first_frame": delta(first_app), "cpu_to_end": delta(None), "cpu_to_return": delta(ret),
                          "ring": ring_d, "ax_off": ax_off, "axb": axb, "mode": {"reader": READER, "launcher": LAUNCHER, "window": WINDOW},
                          "sched": {n: [round(b - a, 2) for a, b in zip(sched0.get(n) or (0, 0), v)] for n, v in sched1.items() if v},
                          "main_thread": mt, "timeline": timeline, "logs": logs, "prof": raws, "prof_diag": diag[-4:], "out": out if os.environ.get("XARGS") else out[-300:]}), flush=True)
print("LAUNCH6DONE", flush=True)

#!/usr/bin/env python3
# idle13.py PHONE PHASE:SECONDS[,PHASE:SECONDS...]: what a held phone of home b draws and what that costs, per phase.
# PHASE is "noreader" (nobody reads the frame ring) or "reader" (want_ns stamped every 0.5 s, as a viewer does).
# Per phase: CPU seconds of every home b program (utime+stime), mtlvk's threads grouped (llvmpipe rasterizer
# threads, m2v-* runtime threads, conn* request threads, the rest), the frame ring's counters (simfb's presents
# from backboardd, copies, superseded) and mtlvk's own counters (SIGUSR1 at both ends: its log's "mtlvk metrics"
# lines). One JSON line per phase. Reads only, apart from the stamps and the two signals.
import glob, json, mmap, os, re, signal, struct, sys, time
phone, phases = sys.argv[1], [(p.split(":")[0], float(p.split(":")[1])) for p in sys.argv[2].split(",")]
HZ = os.sysconf("SC_CLK_TCK")
ring = mmap.mmap(os.open(f"/run/user/1000/x86sim-a64-{phone}-simfb.ring", os.O_RDWR), 0)
STATS = ("submits", "superseded", "watchdog", "copied", "ready_at_submit", "wait_ns", "wait_max_ns", "copy_ns", "copy_max_ns")
def rd(p):
    try:
        with open(p, "rb") as f: return f.read()
    except OSError: return None
def cpu(path):
    b = rd(path)
    if not b: return None
    i = b.rindex(b")"); f = b[i + 2:].split()
    return b[b.index(b"(") + 1:i].decode(), (int(f[11]) + int(f[12])) / HZ
def mine():
    out = []
    for d in os.listdir("/proc"):
        if d.isdigit() and b"/sy/b/" in (rd(f"/proc/{d}/environ") or b""): out.append(int(d))
    return out
def snap():
    progs, mt = {}, {}
    for p in mine():
        c = cpu(f"/proc/{p}/stat")
        if not c: continue
        progs[f"{c[0]}:{p}"] = c[1]
        if c[0] == "mtlvk":
            for t in os.listdir(f"/proc/{p}/task"):
                tc = cpu(f"/proc/{p}/task/{t}/stat")
                if not tc: continue
                g = "llvmpipe" if tc[0].startswith("llvmpipe") else tc[0] if tc[0].startswith(("m2v", "conn")) else "other"
                mt[g] = mt.get(g, 0) + tc[1]
    st = dict(zip(STATS, struct.unpack_from("<9Q", ring, 192)))
    return time.monotonic(), progs, mt, st, struct.unpack_from("<Q", ring, 32)[0]
def mtlvk_metrics(tag):
    for p in mine():
        if (cpu(f"/proc/{p}/stat") or ("",))[0] == "mtlvk":
            log = next((l for l in glob.glob(f"/proc/{p}/fd/*") if os.path.realpath(l).endswith(".log")), None)
            path = os.path.realpath(log) if log else None
            n0 = os.path.getsize(path) if path else 0
            os.kill(p, signal.SIGUSR1); time.sleep(2)
            if not path: return {"tag": tag, "log": None}
            with open(path, errors="replace") as f: f.seek(n0); t = f.read()
            return {"tag": tag, "log": path, "lines": [l for l in t.splitlines() if l.startswith("mtlvk stats: conn") or l.startswith("mtlvk metrics")][-6:]}
for name, secs in phases:
    m0 = mtlvk_metrics(name + " start")
    a = snap(); stamped = 0.0
    while time.monotonic() - a[0] < secs:
        if name == "reader" and time.monotonic() - stamped > 0.5:
            ring[48:56] = struct.pack("<Q", time.time_ns() + 3_000_000_000); stamped = time.monotonic()
            struct.unpack_from("<Q", ring, 32)  # a read
        time.sleep(0.05)
    b = snap()
    m1 = mtlvk_metrics(name + " end")
    dt = b[0] - a[0]
    progs = {k: round(v - a[1].get(k, 0), 2) for k, v in b[1].items() if v - a[1].get(k, 0) >= 0.02}
    agg = {}
    for k, v in progs.items(): agg[k.split(":")[0]] = round(agg.get(k.split(":")[0], 0) + v, 2)
    print(json.dumps({"phase": name, "secs": round(dt, 1), "load": open("/proc/loadavg").read().split()[0],
                      "cpu": dict(sorted(agg.items(), key=lambda x: -x[1])), "total": round(sum(agg.values()), 2),
                      "mtlvk_threads": {k: round(v - a[2].get(k, 0), 2) for k, v in b[2].items()},
                      "ring": {k: b[3][k] - a[3][k] for k in STATS if not k.endswith("max_ns")}, "seq": b[4] - a[4],
                      "metrics": [m0, m1]}), flush=True)
print("IDLE13DONE", flush=True)

#!/usr/bin/env python3
# rest17.py PHONE SECONDS: a held phone's CPU at rest, per program, counting processes that start and exit inside the
# window. Every second it lists the phone's cgroup (the scope of home b's SpringBoard: every guest process and the
# phone's helpers) and reads each process's utime+stime; a process's CPU is its last reading minus its first (0 for one
# started inside the window), so one that exits loses at most its last second. Shared mtlvk lives outside the scope and
# is read on its own. Totals: the scope's own cpu.stat usage over the window, against the per-process sum.
# One JSON line: per program CPU s, s per minute, processes seen, started inside, exited inside; the cgroup total.
import json, os, sys, time
phone, secs = sys.argv[1], float(sys.argv[2])
HZ = os.sysconf("SC_CLK_TCK")
def rd(p):
    try:
        with open(p, "rb") as f: return f.read()
    except OSError: return None
def stat(pid):
    b = rd(f"/proc/{pid}/stat")
    if not b: return None
    i = b.rindex(b")"); f = b[i + 2:].split()
    return b[b.index(b"(") + 1:i].decode(errors="replace"), (int(f[11]) + int(f[12])) / HZ
def scope():
    for d in os.listdir("/proc"):
        if d.isdigit() and (stat(int(d)) or ("",))[0] == "SpringBoard" and b"/sy/b/" in (rd(f"/proc/{d}/environ") or b""):
            return "/sys/fs/cgroup" + rd(f"/proc/{d}/cgroup").decode().strip().split("::", 1)[1]
def usage(cg): return int(next(l.split()[1] for l in rd(f"{cg}/cpu.stat").decode().splitlines() if l.startswith("usage_usec"))) / 1e6
cg = scope()
mtlvk = next((int(d) for d in os.listdir("/proc") if d.isdigit() and (stat(int(d)) or ("",))[0] == "mtlvk" and b"/sy/b/" in (rd(f"/proc/{d}/environ") or b"")), None)
seen = {}   # pid -> [comm, first cpu, last cpu, started inside, alive]
u0, t0, first = usage(cg), time.monotonic(), True
m0 = stat(mtlvk)[1] if mtlvk else 0
while True:
    now = set()
    for l in (rd(f"{cg}/cgroup.procs") or b"").split():
        pid = int(l); s = stat(pid)
        if not s: continue
        now.add(pid)
        if pid not in seen: seen[pid] = [s[0], 0.0 if not first else s[1], s[1], not first, True]
        else: seen[pid][0], seen[pid][2] = s[0], s[1]
    for pid, v in seen.items():
        if v[4] and pid not in now: v[4] = False
    first = False
    if time.monotonic() - t0 >= secs: break
    time.sleep(1.0 - (time.monotonic() - t0) % 1.0)
dt = time.monotonic() - t0; u1 = usage(cg); m1 = stat(mtlvk)[1] if mtlvk else 0
progs = {}
for pid, (comm, a, b, started, alive) in seen.items():
    p = progs.setdefault(comm, {"cpu": 0.0, "procs": 0, "started": 0, "exited": 0})
    p["cpu"] += b - a; p["procs"] += 1; p["started"] += started; p["exited"] += not alive
for p in progs.values(): p["per_min"] = round(p["cpu"] * 60 / dt, 2); p["cpu"] = round(p["cpu"], 2)
top = dict(sorted(progs.items(), key=lambda x: -x[1]["cpu"]))
print(json.dumps({"secs": round(dt, 1), "load": open("/proc/loadavg").read().split()[0], "cgroup": cg,
                  "cgroup_cpu": round(u1 - u0, 2), "cgroup_per_min": round((u1 - u0) * 60 / dt, 2),
                  "sum_procs": round(sum(p["cpu"] for p in progs.values()), 2), "mtlvk": round(m1 - m0, 2), "programs": top}), flush=True)

#!/usr/bin/env python3
# psb.py SECONDS: every 0.5 s, CPU used by each process of the sy/base phones (cores, by name), one line per tick
# with wall time; at the end the totals. Stops early when the file /tmp/psb.stop exists.
import glob, os, sys, time, collections
dur = float(sys.argv[1]); hz = os.sysconf("SC_CLK_TCK")
base = "/sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/x86sim.slice"
def mine(scope):
    try: pids = open(scope + "/cgroup.procs").read().split()[:6]
    except OSError: return False
    for p in pids:
        try:
            if b"/sy/base/" in open(f"/proc/{p}/cmdline", "rb").read(): return True
        except OSError: pass
    return False
last = {}; tot = collections.Counter(); t0 = time.time()
while time.time() - t0 < dur and not os.path.exists("/tmp/psb.stop"):
    cur = {}
    for scope in glob.glob(base + "/x86sim-*.scope"):
        if not mine(scope): continue
        for p in open(scope + "/cgroup.procs").read().split():
            try: s = open(f"/proc/{p}/stat").read()
            except OSError: continue
            f = s[s.rindex(")") + 2:].split(); cur[p] = (s[s.index("(") + 1:s.rindex(")")], int(f[11]) + int(f[12]))
    ev = collections.Counter(); dstate = collections.Counter(); iop = []
    for scope in glob.glob(base + "/x86sim-*.scope"):
        if not mine(scope): continue
        try: iop.append(open(scope + "/io.pressure").read().split("\n")[1].split()[1].split("=")[1])
        except (OSError, IndexError): pass
    for p in cur:
        try:
            s = open(f"/proc/{p}/stat").read(); st = s[s.rindex(")") + 2]
            if st == "D": dstate[cur[p][0]] += 1
        except OSError: pass
    for p, (c, t) in cur.items():
        d = t - last.get(p, (c, t))[1]
        if d > 0: ev[c] += d / hz
    for c, v in ev.items(): tot[c] += v
    if last: print(time.strftime("%H:%M:%S"), f"{sum(ev.values()) / 0.5:.1f}", " ".join(f"{c}:{v / 0.5:.1f}" for c, v in ev.most_common(5) if v >= 0.05), "| iofull", "/".join(iop), "D", sum(dstate.values()), ",".join(c for c, _ in dstate.most_common(3)), flush=True)
    last = cur; time.sleep(0.5)
print("TOTAL", " ".join(f"{c}:{v:.1f}" for c, v in tot.most_common(14)))

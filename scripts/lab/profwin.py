#!/usr/bin/env python3
# profwin.py GECKO RAW T0_MONO FROM TO [THREAD]: a sampler profile (x86sim profile, gecko + raw) cut to a window of
# seconds after the launch command (launch6.py's t0_mono, CLOCK_MONOTONIC like the raw file's sample times).
# Prints, for the thread (default: main) or all threads: CPU ms in the window, the share in the translator, in
# native library functions and in guest code, the top functions by self and by total time, and per 500 ms the
# CPU ms and the frames most present (marks such as UIApplicationMain or CA::Transaction::commit show where they
# first appear).
import json, sys
from collections import Counter
gecko, raw, t0, lo, hi = sys.argv[1], sys.argv[2], float(sys.argv[3]), float(sys.argv[4]), float(sys.argv[5])
want = sys.argv[6] if len(sys.argv) > 6 else "main"
first_ns = {}
for l in open(raw, errors="replace"):
    if l.startswith("S "):
        f = l.split(); tid = int(f[2]); first_ns.setdefault(tid, int(f[1]))
g = json.load(open(gecko))
MARKS = ("UIApplicationMain", "CA::Transaction::commit", "layoutSubviews", "_layoutSublayers", "AG::Graph::", "SwiftUI",
         "dyld4::", "swift_getTypeByMangledName", "swift_conformsToProtocol", "objc_msgSend", "+[", "applicationDidFinishLaunching",
         "scene:willConnectTo", "_UIApplicationMainPreparations", "CFBundle", "dlopen", "NSBundle")
self_c, tot_c, buckets, cat = Counter(), Counter(), {}, Counter()
firsts = {}
n = 0
for th in g["threads"]:
    if want != "all" and th["name"] != want: continue
    st, fr, strs = th["stackTable"], th["frameTable"], th["stringTable"]
    sp, fp = st["schema"]["prefix"], st["schema"]["frame"]
    fl = fr["schema"]["location"]
    ts = th["samples"]["schema"]
    si, ti = ts["stack"], ts["time"]
    tid = int(th["tid"])
    d0 = th["samples"]["data"]
    if not d0 or tid not in first_ns: continue
    off = first_ns[tid] / 1e9 - d0[0][ti] / 1e3 - t0  # gecko ms -> s after the launch command
    for row in d0:
        t = row[ti] / 1e3 + off
        if not lo <= t <= hi or row[si] is None: continue
        n += 1
        names, s = [], row[si]
        while s is not None:
            names.append(strs[fr["data"][st["data"][s][fp]][fl]]); s = st["data"][s][sp]
        leaf = names[0]
        self_c[leaf] += 1
        for x in set(names): tot_c[x] += 1
        cat["translator" if leaf.startswith("[translator") else "native" if leaf.startswith("[native]") else "guest"] += 1
        b = int((t - lo) / 0.5)
        bk = buckets.setdefault(b, Counter()); bk["_n"] += 1
        for m in MARKS:
            if any(m in x for x in names):
                bk[m] += 1; firsts.setdefault(m, round(t, 3))
print(f"{want} {lo}..{hi} s: {n} samples (1 ms CPU each); " + ", ".join(f"{k} {v / max(n, 1):.1%}" for k, v in cat.most_common()))
print("top self:"); [print(f"  {v:5d} {k[:110]}") for k, v in self_c.most_common(18)]
print("top total:"); [print(f"  {v:5d} {k[:110]}") for k, v in tot_c.most_common(30)]
print("first sample with:", firsts)
for b in sorted(buckets):
    bk = buckets[b]; nn = bk.pop("_n")
    print(f"  {lo + b * 0.5:5.1f} s: {nn:4d} ms " + ", ".join(f"{k} {v}" for k, v in bk.most_common(5)))

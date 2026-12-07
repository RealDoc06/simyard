#!/usr/bin/env python3
# profcall.py GECKO RAW T0_MONO FROM TO: main thread, window as profgroup.py. For samples inside dyld_sim (above the
# start_sim root): the first caller outside dyld and libdyld (who asks dyld), and the dyld entry point it called.
# Then inclusive shares of a few symbols (method lookup slow path, dladdr, bundle lookups).
import json, re, sys
from collections import Counter
gecko, raw, t0, lo, hi = sys.argv[1], sys.argv[2], float(sys.argv[3]), float(sys.argv[4]), float(sys.argv[5])
first_ns = {}
for l in open(raw, errors="replace"):
    if l.startswith("S "): f = l.split(); first_ns.setdefault(int(f[2]), int(f[1]))
INCL = ["lookUpImpOrForward", "getMethodNoSuper_nolock", "dladdr", "findImageMappedAt", "_dyld_get_image_header_containing_address",
        "dyld_image_header_containing_address", "CFBundleGetBundleWithIdentifier", "_CFBundleGetBundleWithExecutableURL", "+[NSBundle bundleForClass:]",
        "CFBundleCopyBundleURL", "_CFBundleCreate", "swift_getTypeByMangledName", "swift_conformsToProtocol", "AG::Graph::", "CA::Transaction::commit", "layoutSubviews"]
caller, entry, incl, n = Counter(), Counter(), Counter(), 0
g = json.load(open(gecko))
for th in g["threads"]:
    if th["name"] != "main": continue
    st, fr, strs = th["stackTable"], th["frameTable"], th["stringTable"]
    sp, fp, fl = st["schema"]["prefix"], st["schema"]["frame"], st and fr["schema"]["location"]
    si, ti = th["samples"]["schema"]["stack"], th["samples"]["schema"]["time"]
    d0 = th["samples"]["data"]; tid = int(th["tid"])
    off = first_ns[tid] / 1e9 - d0[0][ti] / 1e3 - t0
    for row in d0:
        t = row[ti] / 1e3 + off
        if not lo <= t <= hi or row[si] is None: continue
        n += 1; names, s = [], row[si]
        while s is not None: names.append(strs[fr["data"][st["data"][s][fp]][fl]]); s = st["data"][s][sp]
        names = [x for x in names if not x.startswith(("start_sim ", "start ("))]
        for k in INCL:
            if any(k in x for x in names): incl[k] += 1
        if names and any(x.endswith("(dyld_sim)") for x in names):
            i = max(j for j, x in enumerate(names) if x.endswith(("(dyld_sim)", "(libdyld.dylib)")))  # outermost dyld frame
            entry[names[i][:90]] += 1
            caller[" <- ".join(x[:70] for x in names[i + 1:i + 4])] += 1
print(f"{n} ms main thread")
print("inclusive:"); [print(f"  {v / n:6.1%} {v:6d}  {k}") for k, v in incl.most_common()]
print("dyld entry (outermost dyld frame):"); [print(f"  {v:6d}  {k}") for k, v in entry.most_common(8)]
print("callers into dyld (3 frames):"); [print(f"  {v:6d}  {k}") for k, v in caller.most_common(12)]

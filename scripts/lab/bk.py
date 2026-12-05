#!/usr/bin/env python3
# bk.py FILE [BUCKET_S]: psb.py output in buckets: time, average cores, top processes
import collections, sys
bs = int(sys.argv[2]) if len(sys.argv) > 2 else 20
rows = [l.split() for l in open(sys.argv[1]) if l[:2].isdigit()]
b = collections.OrderedDict()
for r in rows:
    h, m, s = map(int, r[0].split(":")); t = (h * 3600 + m * 60 + s) // bs * bs
    k = f"{t // 3600:02d}:{t % 3600 // 60:02d}:{t % 60:02d}"
    d = b.setdefault(k, [0, 0, collections.Counter()]); d[0] += float(r[1]); d[1] += 1
    cut = r.index("|") if "|" in r else len(r)
    if cut < len(r):
        d.append(r[cut + 2]); d.append(int(r[cut + 4])); d.append(r[cut + 5] if len(r) > cut + 5 else "")
    for x in r[2:cut]:
        c, v = x.rsplit(":", 1); d[2][c] += float(v)
for k, d in b.items():
    t, n, c = d[:3]; ex = d[3:]
    io = [float(x.split("/")[0]) for x in ex[0::3] if x and x[0].isdigit()]; ds = ex[1::3]; names = collections.Counter(w for x in ex[2::3] for w in x.split(",") if w)
    print(k, f"{t / n:5.1f}", " ".join(f"{a}:{v / n:.1f}" for a, v in c.most_common(4)), "| iofull", f"{sum(io) / max(1, len(io)):.0f}%", "D", f"{sum(ds) / max(1, len(ds)):.1f}", ",".join(a for a, _ in names.most_common(3)))

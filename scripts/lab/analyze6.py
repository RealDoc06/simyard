#!/usr/bin/env python3
# analyze6.py TIMING.jsonl: launch6.py's runs as a timeline per run (seconds from the launch command) and the CPU
# seconds of each program from the launch command to the first app frame, with the app's main thread states.
import json, statistics as S, sys
from collections import Counter
runs = [json.loads(l) for l in open(sys.argv[1]) if l.startswith("{")]
EXE = {"dev.simyard.Counter": "Counter", "com.apple.Preferences": "Preferences"}
for b in EXE:
    rs = [r for r in runs if r["bundle"] == b]
    if not rs: continue
    exe = EXE[b]
    print(f"== {exe}: {len(rs)} runs")
    rows = []
    for r in rs:
        d = r["logs"][exe].get("dyld_done_ms")
        start = r["app_start"]
        rows.append({"proc start": start, "seen": r["app_seen"], "main (dyld done)": start + d / 1000 if d and start is not None else None,
                     "first change": r["first_change"], "first app frame": r["first_app_frame"], "launch returns": r["launch_return"]})
        print(f"  run {r['run']} load {r['load']}: " + ", ".join(f"{k} {v:.2f}" for k, v in rows[-1].items() if v is not None)
              + f"; jitcache {r['logs'][exe].get('jitcache')}")
    print("  median: " + ", ".join(f"{k} {S.median([x[k] for x in rows if x[k] is not None]):.2f}" for k in rows[0]))
    agg = {}
    for r in rs:
        for n, v in r["cpu_to_first_frame"].items(): agg.setdefault(n, []).append(v)
    tot = [sum(r["cpu_to_first_frame"].values()) for r in rs]
    print(f"  cpu to first frame, all home b: median {S.median(tot):.2f} s; by program (median):")
    for n, v in sorted(agg.items(), key=lambda x: -S.median(x[1]))[:12]:
        print(f"    {n:28} {S.median(v):6.2f}  {v}")
    for r in rs:
        print(f"  sched (run s, runqueue wait s) run {r['run']}: {r['sched']}")
        ff = r["first_app_frame"] or 1e9
        mt = [m for m in r["main_thread"] if m[0] <= ff]
        c = Counter((m[1], m[2]) for m in mt)
        print(f"  main thread to first frame, {len(mt)} samples at 10 ms: " + ", ".join(f"{s}/{w or '-'} {n}" for (s, w), n in c.most_common(6)))
        for n, l in r["logs"].items():
            print(f"    ticks {n}: {[(t[0], t[1], t[2]) for t in l['ticks']]}")

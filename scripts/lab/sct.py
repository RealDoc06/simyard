#!/usr/bin/env python3
# sct.py FILE FROM TO: sc.py lines between two HH:MM:SS: thread-seconds in disk wait by syscall, and in sync calls by process
import sys, collections
f, a, b = sys.argv[1:4]; d = collections.Counter(); s = collections.Counter(); n = 0
for l in open(f):
    p = l.split()
    if len(p) < 3 or not (a <= p[0] <= b): continue
    n += 1; i = p.index("|")
    for x in p[3:i]:
        k, v = x.rsplit(":", 1); d[k] += int(v)
    for x in p[i + 2:]:
        k, v = x.rsplit(":", 1); s[k] += int(v)
print(f"{n} ticks with any; disk wait thread-seconds:", " ".join(f"{k}:{v}" for k, v in d.most_common(12)))
print("in sync calls:", " ".join(f"{k}:{v}" for k, v in s.most_common(16)))

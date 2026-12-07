#!/usr/bin/env python3
# ringwatch.py PHONE SECONDS: keeps the phone's frame ring publishing (a reader wants frames) and prints every frame
# whose screen below the status bar differs from the first frame seen (mean green-channel difference over a sampled
# grid, rows below 260 px). The status bar's clock changes once a minute and is left out on purpose.
import mmap, os, struct, sys, time
phone, secs = sys.argv[1], float(sys.argv[2])
u32 = lambda b, o: struct.unpack_from("<I", b, o)[0]
u64 = lambda b, o: struct.unpack_from("<Q", b, o)[0]
mm = mmap.mmap(os.open(f"/run/user/1000/x86sim-a64-{phone}-simfb.ring", os.O_RDWR), 0)
def frame():
    seq, latest = u64(mm, 32), u32(mm, 40)
    o = 64 + 32 * latest
    sseq, w, h, stride = u64(mm, o), u32(mm, o + 16), u32(mm, o + 20), u32(mm, o + 24)
    if not sseq: return None
    base = 4096 + latest * u32(mm, 12)
    px = b"".join(mm[base + y * stride + 1: base + y * stride + w * 4: 32] for y in range(260, h, 8))
    return (sseq, px) if u64(mm, o) == sseq else None
first, last, n, changed, stamped, t0 = None, 0, 0, [], 0.0, time.monotonic()
while time.monotonic() - t0 < secs:
    now = time.monotonic()
    if now - stamped > 0.5:
        mm[48:56] = struct.pack("<Q", time.time_ns() + 3_000_000_000); stamped = now
    if u64(mm, 32) != last:
        f = frame()
        if f and f[0] != last:
            last, n = f[0], n + 1
            first = first or f[1]
            d = sum(abs(a - b) for a, b in zip(f[1], first)) / len(first)
            if d > 0.05: changed.append(f"{now - t0:.2f}s:{d:.2f}")
    time.sleep(0.01)
print(f"ring: {n} frames in {secs:.0f} s, {len(changed)} differ below the status bar: {' '.join(changed[:20])}", flush=True)

#!/usr/bin/env python3
# pair5.py PAIRS TAG PHONE: cold launches of Counter on sy/b, the stock translator (stock.so) and the fixed #30 build
# (fix.so), PAIRS pairs, the side that goes first alternating (odd pairs stock first, even pairs fix first). Times the launch command and the first app frame on the host's monotonic clock: this script
# reads the phone's frame ring itself (no recorder), stamps each new frame when it first sees it, and keeps a thumbnail.
# The first app frame is the first frame from which every later frame matches the settled app screen. Before each run
# both pinned AOT images (tmp/pair) are linked into the cache, replacing whatever file has the name now (x86Sim's
# upkeep deletes or rewrites them); after it, the app must have mapped the pinned file (inode) and the translator log
# must have loaded the pinned header's block count (offset 40), else the run is marked FAIL. A pair is cold when it
# is the first after the boot or when x86Sim's upkeep (x86sim-aot) ran since the previous pair.
import glob, mmap, os, re, shutil, struct, subprocess, sys, time
pairs, tag, phone = int(sys.argv[1]), sys.argv[2], sys.argv[3]
H = os.path.expanduser
env = dict(os.environ, SIMYARD_HOME=H("~/sy/b"))
J = H("~/sy/b/x86sim/data/app/0.10.2/darling/libexec/darling/usr/libexec/darling/libarm64jit.so")
K = H("~/sy/b/tmp/pair"); C = H("~/sy/b/x86sim/cache/jc-24C5049d")
LOGS = H(f"~/sy/b/x86sim/cache/a64prefix-{phone}/private/var/tmp/x86sim-a64")
WANT = {"stock": "060047", "fix": "068247"}
sy = H("~/wt/p30f/bin/simyard")
ring_path = f"/run/user/1000/x86sim-a64-{phone}-simfb.ring"
u32 = lambda b, o: struct.unpack_from("<I", b, o)[0]
u64 = lambda b, o: struct.unpack_from("<Q", b, o)[0]

def thumb(mm):
    """(seq, publish wall ns, thumbnail bytes: the green channel of every 8th pixel of every 8th row) or None"""
    seq, latest = u64(mm, 32), u32(mm, 40)
    o = 64 + 32 * latest
    sseq, t_ns, w, h, stride = u64(mm, o), u64(mm, o + 8), u32(mm, o + 16), u32(mm, o + 20), u32(mm, o + 24)
    if not sseq: return None
    base = 4096 + latest * u32(mm, 12)
    px = b"".join(mm[base + y * stride + 1: base + y * stride + w * 4: 32] for y in range(0, h, 8))
    return (sseq, t_ns, px) if u64(mm, o) == sseq else None

def diff(a, b):
    return sum(abs(x - y) for x, y in zip(a[::4], b[::4])) / max(1, len(a) // 4)

PIN = {v: glob.glob(f"{K}/*-fe2a000100{k}.aot")[0] for v, k in WANT.items()}
INO = {v: os.stat(f).st_ino for v, f in PIN.items()}
BLOCKS = {v: struct.unpack_from("<Q", open(f, "rb").read(48), 40)[0] for v, f in PIN.items()}

def images():
    for v, src in PIN.items():
        dst = f"{C}/{os.path.basename(src)}"
        if not os.path.exists(dst) or os.stat(dst).st_ino != INO[v]:
            os.link(src, dst + ".pin"); os.replace(dst + ".pin", dst)

def upkeep():
    return subprocess.run(["pgrep", "-f", "x86sim-aot.*sy/b"], capture_output=True).returncode == 0

def counter_pid():
    for p in sorted(subprocess.run(["pgrep", "-x", "Counter"], capture_output=True, text=True).stdout.split(), key=int, reverse=True):
        try:
            if b"/sy/b/" in open(f"/proc/{p}/environ", "rb").read(): return p
        except OSError: pass

fd = os.open(ring_path, os.O_RDWR); mm = mmap.mmap(fd, 0)
print(f"ring {ring_path} {u32(mm, 16)}x{u32(mm, 20)}", flush=True)
print(f"pinned {INO} blocks {BLOCKS}", flush=True)
upkept = True  # the first pair after the boot is cold
for r in range(2 * pairs):
    pair = r // 2 + 1
    v = (("stock", "fix") if pair % 2 else ("fix", "stock"))[r % 2]
    if r % 2 == 0: cold, upkept = upkept, False
    images()
    shutil.copy2(f"{K}/{v}.so", J + ".tmp"); os.replace(J + ".tmp", J)
    subprocess.run([sy, "terminate", "--bundle", "dev.simyard.Counter"], env=env, capture_output=True)
    time.sleep(5)
    load = open("/proc/loadavg").read().split()[0]; io = open("/proc/pressure/io").readline().split()[1]
    frames = []; last_seq = 0; stamped = 0.0
    t0 = time.monotonic(); w0 = time.time_ns()
    p = subprocess.Popen([sy, "launch", "--bundle", "dev.simyard.Counter"], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    ret = None
    while True:
        now = time.monotonic()
        if now - stamped > 0.5:  # a reader wants frames for 3 s: simfb publishes every change (Load 1)
            mm[48:56] = struct.pack("<Q", time.time_ns() + 3_000_000_000); stamped = now
        if u64(mm, 32) != last_seq:
            f = thumb(mm)
            if f and f[0] != last_seq:
                last_seq = f[0]; frames.append((time.monotonic() - t0, (f[1] - w0) / 1e9, f[2]))
        if ret is None and p.poll() is not None: ret = time.monotonic() - t0
        t = time.monotonic() - t0
        if ret is not None and t > ret + 3 and frames and t > frames[-1][0] + 3: break
        if t > 180: break
        if upkeep(): upkept = True
        time.sleep(0.005)
    out = p.communicate()[0].decode("utf-8", "replace")
    pid = counter_pid()
    maps = open(f"/proc/{pid}/maps").read() if pid else ""
    img = ",".join(sorted(set(re.findall(r"fe2a000100([0-9a-f]{6})\.aot", maps)))) or "none"
    inos = {int(l.split()[4]) for l in maps.splitlines() if ".aot" in l}
    logline = "none"
    if pid:
        logs = sorted(glob.glob(f"{LOGS}/Counter.*.log"), key=os.path.getmtime)
        if logs:
            m = re.search(r"jitcache: loaded (\d+) blocks from \S*fe2a000100([0-9a-f]{6})\.aot", open(logs[-1], errors="replace").read())
            logline = f"{m.group(2)} ({m.group(1)} blocks)" if m else "no load line"
    final = frames[-1][2] if frames else b""
    first_app = len(frames)
    while first_app > 0 and diff(frames[first_app - 1][2], final) < 2.0: first_app -= 1
    first_app = first_app if first_app < len(frames) else None
    start = next((i for i in range(1, len(frames)) if diff(frames[i][2], frames[0][2]) >= 2.0), None)
    ok = ret is not None and "Count: 0" in out and img == WANT[v] and inos == {INO[v]} and logline == f"{WANT[v]} ({BLOCKS[v]} blocks)"
    fa = frames[first_app] if first_app is not None else (0, 0, b"")
    st = frames[start] if start is not None else (0, 0, b"")
    if upkeep(): upkept = True
    print(f"{tag} pair {pair:02d} {'cold' if cold else 'warm'} {v:5}: {'ok' if ok else 'FAIL'} app frame {fa[0]:.2f} s (published {fa[1]:.2f}), first change {st[0]:.2f} s, launch cmd {(f'{ret:.2f} s' if ret is not None else 'did not return in 180 s')}, "
          f"frames {len(frames)}, img {img} inode {','.join(map(str, inos)) or 'none'}, log {logline}, load {load} io {io}", flush=True)
print("PAIR5DONE", flush=True)

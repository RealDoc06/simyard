#!/usr/bin/env python3
# sc.py SECONDS: every second, for every thread of the sy/base phones: threads in disk wait (state D) by the
# syscall they are in, and threads inside a sync-family syscall in any state. One line per tick that has any.
# Stops early when /tmp/sc.stop exists. Syscall -1 = not in a syscall (a page fault).
import glob, os, sys, time, collections
dur = float(sys.argv[1])
base = "/sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/x86sim.slice"
NAMES = {0: "read", 1: "write", 2: "open", 3: "close", 4: "stat", 5: "fstat", 6: "lstat", 9: "mmap", 17: "pread", 18: "pwrite", 26: "msync", 72: "fcntl", 74: "fsync", 75: "fdatasync", 76: "truncate", 77: "ftruncate", 78: "getdents", 82: "rename", 83: "mkdir", 87: "unlink", 162: "sync", 217: "getdents64", 257: "openat", 262: "newfstatat", 263: "unlinkat", 264: "renameat", 277: "sync_file_range", 285: "fallocate", 306: "syncfs", 316: "renameat2", 332: "statx", -1: "fault"}
SYNC = {26, 74, 75, 162, 277, 306}
def mine(scope):
    try: pids = open(scope + "/cgroup.procs").read().split()[:6]
    except OSError: return False
    for p in pids:
        try:
            if b"/sy/base/" in open(f"/proc/{p}/cmdline", "rb").read(): return True
        except OSError: pass
    return False
t0 = time.time()
while time.time() - t0 < dur and not os.path.exists("/tmp/sc.stop"):
    d = collections.Counter(); sy = collections.Counter(); n = 0
    for scope in glob.glob(base + "/x86sim-*.scope"):
        if not mine(scope): continue
        for p in open(scope + "/cgroup.procs").read().split():
            try: tids = os.listdir(f"/proc/{p}/task"); name = open(f"/proc/{p}/comm").read().strip()
            except OSError: continue
            for t in tids:
                try:
                    s = open(f"/proc/{p}/task/{t}/stat").read(); st = s[s.rindex(")") + 2]
                    c = open(f"/proc/{p}/task/{t}/syscall").read().split()[0]
                except (OSError, IndexError): continue
                n += 1
                if c == "running": continue
                nr = int(c)
                if st == "D": d[NAMES.get(nr, str(nr))] += 1
                if nr in SYNC: sy[f"{name}.{NAMES[nr]}.{st}"] += 1
    if d or sy: print(time.strftime("%H:%M:%S"), n, "D", " ".join(f"{k}:{v}" for k, v in d.most_common(6)), "| sync", " ".join(f"{k}:{v}" for k, v in sy.most_common(8)), flush=True)
    time.sleep(max(0.0, 1.0 - (time.time() - t0) % 1.0))

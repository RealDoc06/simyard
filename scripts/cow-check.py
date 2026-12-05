#!/usr/bin/env python3
"""Checks that a copy-on-write phone behaves like a full copy of its template.

A phone's data is a fuse-overlayfs mount over the template (x86Sim patch 0003). This runs the same file
operations on a plain copy of a fixture tree and on an overlay over it, and compares what each one answered and
what is on disk afterwards, also after a remount. It is how patches/fuse-overlayfs/ was found and is kept honest:
run it after changing those patches or the pinned commit in scripts/build-fuse-overlayfs.sh.

    scripts/cow-check.py compare FUSE_OVERLAYFS DIR    DIR must not exist; exit 0 when the two behave the same

The steps `compare` runs, each in its own process:
    make DIR    build the fixture tree (the "template")
    run DIR     run every check inside DIR and print one JSON object: check name -> answer
    tree DIR    print every path with its type, size and content hash
"""
import ctypes
import errno
import fcntl
import hashlib
import json
import mmap
import os
import socket
import stat
import subprocess
import sys

libc = ctypes.CDLL(None, use_errno=True)
AT_FDCWD = -100
RENAME_NOREPLACE, RENAME_EXCHANGE = 1, 2


def renameat2(a, b, flags):
    r = libc.renameat2(AT_FDCWD, a.encode(), AT_FDCWD, b.encode(), flags)
    return "ok" if r == 0 else errno.errorcode.get(ctypes.get_errno(), str(ctypes.get_errno()))


def sha(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()[:16]


def make(root):
    os.makedirs(root)
    os.chdir(root)
    for name in ["plain", "append", "pwrite", "mmap", "rename", "unlink", "hard", "xattr", "meta", "stale",
                 "stale_mmap", "trunc", "excl", "exch_a", "exch_b", "norep_a", "norep_b", "punch", "lock",
                 "direct", "openunlink", "wal.db", "ro_then_rw", "cfr_src"]:
        with open(name, "wb") as f:
            f.write((name.encode() + b"\n") * 20000)
    os.makedirs("dir/sub/deep")
    for i in range(300):
        with open(f"dir/f{i:03}", "w") as f:
            f.write(str(i))
    with open("dir/sub/deep/x", "w") as f:
        f.write("x")
    os.makedirs("rmdir/a")
    with open("rmdir/a/f", "w") as f:
        f.write("f")
    for d, files in {"mv/a": ["f1", "f2", "sub/g"], "mv/b": ["h"], "mv/c": ["c1", "c2"], "mv/d1": ["one"],
                     "mv/d2": ["two", "s/t"], "mv/e": ["e1"], "mv/keep": ["k"], "mv/open": ["o"]}.items():
        for f in files:
            os.makedirs(os.path.dirname(f"{d}/{f}"), exist_ok=True)
            with open(f"{d}/{f}", "w") as fh:
                fh.write(f"{d}/{f}\n" * 3000)
    for d in ["mv/empty", "mv/empty2"]:
        os.makedirs(d)
    for f in ["mv/file", "mv/file2"]:
        with open(f, "w") as fh:
            fh.write(f)
    os.symlink("plain", "link")
    os.symlink("/nonexistent/abs", "abslink")
    os.chmod("meta", 0o640)
    os.utime("meta", ns=(1_600_000_000_123_456_789, 1_600_000_000_987_654_321))
    with open("sparse", "wb") as f:
        f.truncate(64 << 20)
        f.seek(32 << 20)
        f.write(b"mid")


def attempt(fn):
    try:
        return fn()
    except OSError as e:
        return "E:" + errno.errorcode.get(e.errno, str(e.errno))
    except Exception as e:  # noqa: BLE001
        return "X:" + type(e).__name__ + ":" + str(e)[:80]


def run(root):
    os.chdir(root)
    out = {}

    def check(name, fn):
        out[name] = attempt(fn)

    check("read", lambda: sha("plain"))
    check("readlink", lambda: [os.readlink("link"), os.readlink("abslink"), sha("link")])

    def append():
        with open("append", "ab") as f:
            f.write(b"tail")
        return [os.path.getsize("append"), sha("append")]
    check("append", append)

    def pwrite():
        ino = os.stat("pwrite").st_ino
        fd = os.open("pwrite", os.O_RDWR)
        os.pwrite(fd, b"XYZ", 1000)
        os.fsync(fd)
        os.fdatasync(fd)
        os.close(fd)
        return [sha("pwrite"), os.stat("pwrite").st_ino == ino]
    check("pwrite_ino_stable", pwrite)

    def mmap_shared():
        fd = os.open("mmap", os.O_RDWR)
        m = mmap.mmap(fd, 0, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE)
        m[5000:5005] = b"MMAP!"
        fd2 = os.open("mmap", os.O_RDONLY)
        seen = os.pread(fd2, 5, 5000)
        m.flush()
        m.close()
        os.close(fd)
        os.close(fd2)
        return [seen.decode(), sha("mmap")]
    check("mmap_shared_write", mmap_shared)

    # A reader that opened the file before another descriptor first wrote to it must see the new bytes.
    def stale():
        rd = os.open("stale", os.O_RDONLY)
        before = os.pread(rd, 4, 100_000)
        wr = os.open("stale", os.O_RDWR)
        os.pwrite(wr, b"NEW1", 100_000)
        os.pwrite(wr, b"NEW2", 0)
        os.fsync(wr)
        cached = [os.pread(rd, 4, 100_000).decode(), os.pread(rd, 4, 0).decode()]
        # drop this file's cached pages, as memory pressure would
        os.posix_fadvise(rd, 0, 0, os.POSIX_FADV_DONTNEED)
        os.posix_fadvise(wr, 0, 0, os.POSIX_FADV_DONTNEED)
        uncached = [os.pread(rd, 4, 100_000).decode(), os.pread(rd, 4, 0).decode()]
        size_seen = os.fstat(rd).st_size
        os.ftruncate(wr, 10)
        after_trunc = [os.fstat(rd).st_size, len(os.pread(rd, 100, 0))]
        os.close(rd)
        os.close(wr)
        return {"before": before.decode(errors="replace"), "cached": cached, "uncached": uncached,
                "size": size_seen, "after_trunc": after_trunc}
    check("reader_opened_before_first_write", stale)

    def stale_mmap():
        rd = os.open("stale_mmap", os.O_RDONLY)
        m = mmap.mmap(rd, 0, mmap.MAP_SHARED, mmap.PROT_READ)
        _ = m[0]
        wr = os.open("stale_mmap", os.O_RDWR)
        os.pwrite(wr, b"NEW1", 200_000)
        os.fsync(wr)
        first = m[200_000:200_004].decode()
        os.posix_fadvise(wr, 0, 0, os.POSIX_FADV_DONTNEED)
        second = m[200_000:200_004].decode()
        m.close()
        os.close(rd)
        os.close(wr)
        return [first, second]
    check("mmap_reader_opened_before_first_write", stale_mmap)

    def ro_then_rw():
        # same process keeps a read-only descriptor, a second process writes, the first re-reads after eviction
        rd = os.open("ro_then_rw", os.O_RDONLY)
        os.pread(rd, 10, 0)
        pid = os.fork()
        if pid == 0:
            fd = os.open("ro_then_rw", os.O_WRONLY | os.O_APPEND)
            os.write(fd, b"APPENDED")
            os.fsync(fd)
            os._exit(0)
        os.waitpid(pid, 0)
        size = os.fstat(rd).st_size
        os.posix_fadvise(rd, 0, 0, os.POSIX_FADV_DONTNEED)
        tail = os.pread(rd, 8, size - 8).decode(errors="replace")
        os.close(rd)
        return [size, tail]
    check("reader_sees_append_by_other_process", ro_then_rw)

    def rename():
        os.rename("rename", "renamed")
        os.rename("dir", "dir2")
        return [os.path.exists("rename"), sha("renamed"), len(os.listdir("dir2")), os.path.exists("dir"),
                open("dir2/sub/deep/x").read()]
    check("rename_file_and_dir", rename)
    check("rename_noreplace_existing", lambda: renameat2("norep_a", "norep_b", RENAME_NOREPLACE))
    check("rename_noreplace_new", lambda: renameat2("norep_a", "norep_c", RENAME_NOREPLACE))

    def exchange():
        a, b = sha("exch_a"), sha("exch_b")
        r = renameat2("exch_a", "exch_b", RENAME_EXCHANGE)
        return [r, sha("exch_a") == b, sha("exch_b") == a]
    check("rename_exchange", exchange)

    def unlink():
        os.unlink("unlink")
        gone = not os.path.exists("unlink")
        with open("unlink", "w") as f:
            f.write("new")
        return [gone, open("unlink").read()]
    check("unlink_recreate", unlink)

    def rmdir():
        r1 = attempt(lambda: os.rmdir("rmdir"))
        os.unlink("rmdir/a/f")
        os.rmdir("rmdir/a")
        os.rmdir("rmdir")
        os.mkdir("rmdir")
        return [r1, os.listdir("rmdir")]
    check("rmdir_recreate_is_empty", rmdir)

    def hard():
        os.link("hard", "hard2")
        with open("hard2", "ab") as f:
            f.write(b"via2")
        a, b = os.stat("hard"), os.stat("hard2")
        return [a.st_nlink, b.st_nlink, a.st_ino == b.st_ino, sha("hard") == sha("hard2")]
    check("hardlink", hard)

    def xattr():
        os.setxattr("xattr", "user.test", b"v1")
        os.setxattr("xattr", "user.com.apple.quarantine", b"q")
        got = os.getxattr("xattr", "user.test").decode()
        names = sorted(n for n in os.listxattr("xattr"))
        os.removexattr("xattr", "user.test")
        return [got, names, sorted(os.listxattr("xattr"))]
    check("xattr", xattr)

    def meta():
        st = os.stat("meta")
        first = [stat.S_IMODE(st.st_mode), st.st_atime_ns, st.st_mtime_ns]
        os.chmod("meta", 0o600)
        os.utime("meta", ns=(1_700_000_000_111_111_111, 1_700_000_000_222_222_222))
        st = os.stat("meta")
        return first + [stat.S_IMODE(st.st_mode), st.st_atime_ns, st.st_mtime_ns]
    check("mode_and_times", meta)
    check("chown_self", lambda: os.chown("meta", os.getuid(), os.getgid()))

    def trunc():
        fd = os.open("trunc", os.O_RDWR)
        os.ftruncate(fd, 5)
        os.ftruncate(fd, 1 << 20)
        st = os.fstat(fd)
        data = os.pread(fd, 8, 0)
        os.close(fd)
        return [st.st_size, data.hex()]
    check("truncate", trunc)
    check("o_excl_existing", lambda: os.close(os.open("excl", os.O_CREAT | os.O_EXCL | os.O_WRONLY)))

    def tmpfile():
        fd = os.open(".", os.O_TMPFILE | os.O_RDWR, 0o600)
        os.write(fd, b"tmp")
        os.link(f"/proc/self/fd/{fd}", "from_tmpfile", follow_symlinks=True)
        os.close(fd)
        return open("from_tmpfile").read()
    check("o_tmpfile_linkat", tmpfile)

    def falloc():
        fd = os.open("punch", os.O_RDWR)
        os.posix_fallocate(fd, 0, 4 << 20)
        r = libc.fallocate(fd, 3, ctypes.c_long(0), ctypes.c_long(65536))  # PUNCH_HOLE | KEEP_SIZE
        e = 0 if r == 0 else ctypes.get_errno()
        head = os.pread(fd, 4, 0).hex()
        size = os.fstat(fd).st_size
        os.close(fd)
        return [errno.errorcode.get(e, e), head, size]
    check("fallocate_punch", falloc)

    def sparse():
        st = os.stat("sparse")
        fd = os.open("sparse", os.O_RDONLY)
        data = os.lseek(fd, 0, os.SEEK_DATA)
        hole = os.lseek(fd, data, os.SEEK_HOLE)
        os.close(fd)
        return [st.st_size, st.st_blocks < 1024, data, hole - data <= 1 << 20]
    check("sparse_seek_data_hole", sparse)

    def locks():
        fd = os.open("lock", os.O_RDWR)
        fcntl.flock(fd, fcntl.LOCK_EX)
        fcntl.lockf(fd, fcntl.LOCK_EX, 10, 0)
        r, w = os.pipe()
        pid = os.fork()
        if pid == 0:
            fd2 = os.open("lock", os.O_RDWR)
            a = attempt(lambda: fcntl.flock(fd2, fcntl.LOCK_EX | fcntl.LOCK_NB))
            b = attempt(lambda: fcntl.lockf(fd2, fcntl.LOCK_EX | fcntl.LOCK_NB, 10, 0))
            c = attempt(lambda: fcntl.lockf(fd2, fcntl.LOCK_EX | fcntl.LOCK_NB, 10, 100))
            os.write(w, json.dumps([a, b, c]).encode())
            os._exit(0)
        os.waitpid(pid, 0)
        os.close(fd)
        return json.loads(os.read(r, 1000))
    check("flock_and_posix_locks_conflict", locks)

    def sock():
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.bind("sock")
        s.listen(1)
        c = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        c.connect("sock")
        a, _ = s.accept()
        c.send(b"hi")
        got = a.recv(2).decode()
        mode = stat.S_ISSOCK(os.stat("sock").st_mode)
        for x in (a, c, s):
            x.close()
        return [got, mode]
    check("unix_socket", sock)

    def fifo():
        os.mkfifo("fifo")
        pid = os.fork()
        if pid == 0:
            with open("fifo", "w") as f:
                f.write("through")
            os._exit(0)
        with open("fifo") as f:
            got = f.read()
        os.waitpid(pid, 0)
        return got
    check("fifo", fifo)

    def direct():
        fd = os.open("direct", os.O_RDWR | os.O_DIRECT)
        buf = mmap.mmap(-1, 4096)
        buf.write(b"D" * 4096)
        n = os.pwritev(fd, [buf], 0)
        os.close(fd)
        return [n, open("direct", "rb").read(4).decode()]
    check("o_direct", direct)

    def openunlink():
        fd = os.open("openunlink", os.O_RDWR)
        os.unlink("openunlink")
        os.pwrite(fd, b"still", 0)
        got = os.pread(fd, 5, 0).decode()
        n = os.fstat(fd).st_nlink
        os.close(fd)
        return [got, n, os.path.exists("openunlink")]
    check("write_after_unlink", openunlink)

    def listing():
        names = sorted(os.listdir("dir2"))
        for i in range(0, 300, 3):
            os.unlink(f"dir2/f{i:03}")
        for i in range(50):
            with open(f"dir2/n{i}", "w") as f:
                f.write("n")
        after = sorted(os.listdir("dir2"))
        # remove everything while iterating, as rm -r and NSFileManager do
        removed = 0
        with os.scandir("dir2") as it:
            for e in it:
                if e.is_file():
                    os.unlink(e.path)
                    removed += 1
        return [len(names), len(after), removed, sorted(os.listdir("dir2"))]
    check("readdir", listing)
    check("dir_nlink", lambda: [os.stat(".").st_nlink > 1, os.stat("dir2").st_nlink, os.stat("dir2/sub").st_nlink])
    check("same_device", lambda: len({os.stat(p).st_dev for p in ["plain", "append", "dir2", "from_tmpfile", "."]}))

    def cfr():
        src = os.open("cfr_src", os.O_RDONLY)
        dst = os.open("cfr_dst", os.O_CREAT | os.O_WRONLY, 0o644)
        n = os.copy_file_range(src, dst, 1 << 20)
        os.close(src)
        os.close(dst)
        return [n, sha("cfr_dst") == sha("cfr_src")]
    check("copy_file_range", cfr)

    def sqlite_wal():
        import sqlite3
        if os.path.exists("sq.db"):
            os.unlink("sq.db")
        a = sqlite3.connect("sq.db", isolation_level=None)
        a.execute("pragma journal_mode=wal")
        a.execute("create table t(x)")
        a.execute("insert into t values (1)")
        b = sqlite3.connect("file:sq.db?mode=ro", uri=True)
        n1 = b.execute("select count(*) from t").fetchone()[0]
        a.execute("begin")
        a.executemany("insert into t values (?)", [(i,) for i in range(5000)])
        a.execute("commit")
        a.execute("pragma wal_checkpoint(truncate)")
        n2 = b.execute("select count(*) from t").fetchone()[0]
        ok = b.execute("pragma integrity_check").fetchone()[0]
        a.close()
        b.close()
        return [n1, n2, ok]
    check("sqlite_wal_reader_and_writer", sqlite_wal)

    def walk(top):
        found = []
        for base, dirs, files in os.walk(top):
            found += [os.path.join(base, n) + "/" for n in dirs] + [os.path.join(base, n) for n in files]
        return sorted(found)

    def there_and_back():
        os.rename("mv/a", "mv/a2")
        os.unlink("mv/a2/f1")
        os.unlink("mv/a2/sub/g")
        os.rmdir("mv/a2/sub")
        os.rename("mv/a2", "mv/a")
        return [walk("mv/a"), os.path.exists("mv/a2"), open("mv/a/f2").read()[:8]]
    check("dir_rename_there_and_back", there_and_back)

    def recreate():
        os.rename("mv/b", "mv/b2")
        os.mkdir("mv/b")
        return [walk("mv/b"), walk("mv/b2")]
    check("dir_rename_then_recreate", recreate)

    def dir_exchange():
        os.mkdir("mv/newd")
        with open("mv/newd/n", "w") as f:
            f.write("n")
        r1 = renameat2("mv/newd", "mv/c", RENAME_EXCHANGE)
        r2 = renameat2("mv/d1", "mv/d2", RENAME_EXCHANGE)
        os.unlink("mv/d1/two")
        return [r1, r2, walk("mv/newd"), walk("mv/c"), walk("mv/d1"), walk("mv/d2"), open("mv/d1/s/t").read()[:9]]
    check("dir_exchange", dir_exchange)

    def over_lower():
        with open("mv/newf", "w") as f:
            f.write("newf")
        os.rename("mv/newf", "mv/file")
        got = open("mv/file").read()
        os.unlink("mv/file")
        return [got, os.path.exists("mv/file"), os.path.exists("mv/newf")]
    check("file_renamed_over_template_file_then_unlinked", over_lower)

    def exchange_unlink():
        with open("mv/newg", "w") as f:
            f.write("newg")
        r = renameat2("mv/newg", "mv/file2", RENAME_EXCHANGE)
        got = [open("mv/newg").read(), open("mv/file2").read()]
        os.unlink("mv/newg")
        os.unlink("mv/file2")
        return [r, got, os.path.exists("mv/newg"), os.path.exists("mv/file2")]
    check("file_exchange_then_unlink", exchange_unlink)

    def over_empty():
        os.mkdir("mv/nd")
        os.rename("mv/nd", "mv/empty")
        os.rmdir("mv/empty")
        os.makedirs("mv/nd2/in")
        os.rename("mv/nd2", "mv/empty2")
        return [os.path.exists("mv/empty"), walk("mv/empty2")]
    check("dir_renamed_over_empty_template_dir", over_empty)

    def into_other():
        os.rename("mv/e", "mv/keep/e")
        os.rename("mv/keep", "mv/kept")
        return [walk("mv/kept"), os.path.exists("mv/e"), os.path.exists("mv/keep")]
    check("dir_renamed_into_template_dir", into_other)

    def open_across_rename():
        rd = os.open("mv/open/o", os.O_RDONLY)
        os.rename("mv/open", "mv/opened")
        with open("mv/opened/o", "r+b") as f:
            f.write(b"WROTE")
            f.flush()
            os.fsync(f.fileno())
        os.posix_fadvise(rd, 0, 0, os.POSIX_FADV_DONTNEED)
        got = os.pread(rd, 5, 0).decode()
        os.close(rd)
        return [got, walk("mv/opened")]
    check("reader_follows_renamed_dir", open_across_rename)

    def big_write():
        with open("big", "wb") as f:
            for _ in range(64):
                f.write(b"\0" * (1 << 20))
            f.flush()
            os.fsync(f.fileno())
        return os.path.getsize("big")
    check("write_64mb", big_write)
    return out


def tree(root):
    os.chdir(root)
    for base, dirs, files in sorted(os.walk(".")):
        for n in sorted(dirs + files):
            path = os.path.join(base, n)
            st = os.lstat(path)
            kind = st.st_mode
            # SQLite's -shm index holds random salts: its content differs between two runs on one file system
            body = (sha(path) if stat.S_ISREG(kind) and not n.endswith("-shm")
                    else os.readlink(path) if stat.S_ISLNK(kind) else "")
            print(path, oct(kind), st.st_size if stat.S_ISREG(kind) else "", body)


# Answers that may differ from a full copy, and why that is fine. Any other difference fails the check.
ACCEPTED = {
    "o_tmpfile_linkat": "FUSE has no O_TMPFILE, a Linux-only flag that code built for iOS cannot ask for",
    "sparse_seek_data_hole": "holes are not reported, so a sparse file reads as all data: valid, and nothing is lost",
}


def compare(fuse_overlayfs, work):
    work = os.path.abspath(work)
    template, full, upper, scratch, phone = (os.path.join(work, n) for n in
                                             ("template", "full", "upper", "work", "phone"))

    def step(*args):
        return subprocess.run([sys.executable, os.path.abspath(__file__), *args], check=True,
                              stdout=subprocess.PIPE, text=True).stdout

    def mount():
        subprocess.run([fuse_overlayfs, "-o", f"lowerdir={template},upperdir={upper},workdir={scratch}", phone],
                       check=True)

    def unmount():
        subprocess.run(["fusermount3", "-u", phone], check=True)

    os.makedirs(work)
    step("make", template)
    template_before = step("tree", template)
    subprocess.run(["cp", "-a", template, full], check=True)
    for d in (upper, scratch, phone):
        os.mkdir(d)
    mount()
    try:
        want, got = json.loads(step("run", full)), json.loads(step("run", phone))
        want_tree, got_tree = step("tree", full), step("tree", phone)
        unmount()
        mount()
        remounted_tree = step("tree", phone)
    finally:
        unmount()

    failures = [f"{name}: full copy answered {want[name]!r}, copy-on-write {got[name]!r}"
                for name in want if want[name] != got[name] and name not in ACCEPTED]
    for label, found in [("files left behind", got_tree), ("files after a remount", remounted_tree)]:
        failures += [f"{label}: {line}" for line in sorted(set(found.splitlines()) ^ set(want_tree.splitlines()))]
    if step("tree", template) != template_before:
        failures.append("the template changed")
    for name, why in ACCEPTED.items():
        if want[name] != got[name]:
            print(f"accepted: {name} ({why})")
    print("\n".join(failures) or f"copy-on-write matches a full copy in {len(want)} checks")
    return 1 if failures else 0


if __name__ == "__main__":
    if sys.argv[1] == "compare":
        sys.exit(compare(sys.argv[2], sys.argv[3]))
    elif sys.argv[1] == "run":
        print(json.dumps(run(sys.argv[2]), indent=1, sort_keys=True))
    else:
        {"make": make, "tree": tree}[sys.argv[1]](sys.argv[2])

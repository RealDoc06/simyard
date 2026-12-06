# fusecache.py RUNTIME_DIR: does the runtime mount keep lookups longer than 1 s? Times stat of new missing names
# and of existing Info.plist files through `extracted/` (fuse-overlayfs) and `apfs/` (apfs-fuse): first pass, then
# again 3 s and 10 s later. Cached lookups never reach the daemons and take a few microseconds.
import glob, os, sys, time, uuid
rt = sys.argv[1]
def stat_all(paths):
    t = time.perf_counter()
    for p in paths:
        try: os.stat(p)
        except FileNotFoundError: pass
    return (time.perf_counter() - t) / len(paths) * 1e6
for layer in ("extracted", "apfs/root"):
    root = glob.glob(f"{rt}/{layer}/Library/Developer/CoreSimulator/Profiles/Runtimes/*.simruntime/Contents/Resources/RuntimeRoot")[0]
    fws = sorted(glob.glob(f"{root}/System/Library/PrivateFrameworks/*.framework"))[:400]
    tag = uuid.uuid4().hex[:8]
    missing = [f"{f}/Info.plist.{tag}" for f in fws]
    present = [f"{f}/Info.plist" for f in fws]
    for name, paths in (("missing", missing), ("present", present)):
        a = stat_all(paths); time.sleep(3); b = stat_all(paths); time.sleep(10); c = stat_all(paths)
        print(f"{layer:10} {name:8} {len(paths)} names: first {a:7.1f} us, after 3 s {b:6.1f} us, after 13 s {c:6.1f} us")

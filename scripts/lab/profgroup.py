#!/usr/bin/env python3
# profgroup.py GECKO RAW T0_MONO FROM TO: an app's sampler profile (x86sim profile, gecko + raw) cut to a window of
# seconds after the launch command, main thread only, in two views:
#   - by the leaf's library (self time: where the CPU is spent), grouped;
#   - by area (a sample counts for every area whose frames are in its stack; areas overlap): SwiftUI and its
#     graph, UIKit layout, CoreText and fonts, CoreAnimation commit, Metal, dyld after main, bundle and file loading.
# Plus the top symbols by self time. Sample times come from the raw file (CLOCK_MONOTONIC, as launch6.py's t0).
import json, re, sys
from collections import Counter
gecko, raw, t0, lo, hi = sys.argv[1], sys.argv[2], float(sys.argv[3]), float(sys.argv[4]), float(sys.argv[5])
first_ns = {}
for l in open(raw, errors="replace"):
    if l.startswith("S "):
        f = l.split(); first_ns.setdefault(int(f[2]), int(f[1]))
LEAF = [  # (group, regex on "symbol (library)"), first match wins
    ("translator (dispatch, lookups, compile)", r"^\[translator"),
    ("native functions (memmove, mach_msg, ...)", r"^\[native\]"),
    ("ObjC runtime", r"\((libobjc\.A\.dylib|libobjcMsgSend\.dylib)\)$"),
    ("Swift runtime", r"\((libswiftCore\.dylib|libswift_Concurrency\.dylib)\)$"),
    ("dyld", r"\(dyld_sim\)$"),
    ("SwiftUI and AttributeGraph", r"\((SwiftUI|SwiftUICore|AttributeGraph)\)$"),
    ("UIKit", r"\((UIKitCore|UIFoundation|UIKitServices)\)$"),
    ("CoreText and fonts", r"\((CoreText|libFontParser\.dylib|FontServices|libFontRegistry\.dylib|libGSFont\.dylib)\)$"),
    ("CoreAnimation", r"\(QuartzCore\)$"),
    ("Metal", r"\((Metal|MetalTools|MTLSimDriver|MTLSimImplementation|libMTLCapture\.dylib|MetalPerformanceShaders)\)$"),
    ("CoreFoundation and Foundation", r"\((CoreFoundation|Foundation)\)$"),
    ("libsystem, malloc, dispatch", r"\((libsystem_\w+\.dylib|libdispatch\.dylib|libxpc\.dylib)\)$"),
    ("image decoding (ImageIO, libate, vImage)", r"\((ImageIO|libate\.dylib|vImage|libcompression\.dylib|CoreImage)\)$"),
    ("the app's own code", r"\((Counter|Preferences)\)$"),
]
AREA = [
    ("SwiftUI and its graph", r"\((SwiftUI|SwiftUICore|AttributeGraph)\)$"),
    ("UIKit layout", r"layoutSubviews|_layoutSublayers|layoutSublayersOfLayer|NSISEngine|_updateConstraints|layoutIfNeeded|sizeThatFits"),
    ("CoreText and fonts", r"\((CoreText|libFontParser\.dylib|FontServices|libFontRegistry\.dylib)\)$|CTFont|UIFont"),
    ("CoreAnimation commit", r"CA::Transaction::commit|CA::Context::commit_transaction"),
    ("Metal (device, shaders, pipelines)", r"\((Metal|MetalTools|MTLSimDriver|MTLSimImplementation)\)$|MTLCreateSystemDefaultDevice|newRenderPipeline|newLibrary"),
    ("dyld after main (dlopen, lookups)", r"\(dyld_sim\)$"),
    ("bundles and files (CFBundle, NSBundle, plist)", r"CFBundle|NSBundle|CFPropertyList|_CFURL"),
    ("asset catalogs and images", r"CUICatalog|\(CoreUI\)$|\(ImageIO\)$|UIImage"),
    ("ObjC class setup (+load, +initialize, realize)", r"realizeClass|_class_initialize|load_images|call_load_methods|map_images"),
    ("Swift metadata and conformances", r"swift_getTypeByMangledName|swift_conformsToProtocol|swift_getGenericMetadata|swift_getWitnessTable|swift_getSingletonMetadata"),
]
leaf_c, area_c, sym_c, n = Counter(), Counter(), Counter(), 0
g = json.load(open(gecko))
for th in g["threads"]:
    if th["name"] != "main": continue
    st, fr, strs = th["stackTable"], th["frameTable"], th["stringTable"]
    sp, fp, fl = st["schema"]["prefix"], st["schema"]["frame"], fr["schema"]["location"]
    si, ti = th["samples"]["schema"]["stack"], th["samples"]["schema"]["time"]
    d0 = th["samples"]["data"]
    tid = int(th["tid"])
    if not d0 or tid not in first_ns: continue
    off = first_ns[tid] / 1e9 - d0[0][ti] / 1e3 - t0
    for row in d0:
        t = row[ti] / 1e3 + off
        if not lo <= t <= hi or row[si] is None: continue
        n += 1; names, s = [], row[si]
        while s is not None:
            names.append(strs[fr["data"][st["data"][s][fp]][fl]]); s = st["data"][s][sp]
        leaf = names[0]; sym_c[leaf] += 1
        leaf_c[next((k for k, r in LEAF if re.search(r, leaf)), "other: " + (leaf.rsplit("(", 1)[-1].rstrip(")") if "(" in leaf else leaf))] += 1
        above = [x for x in names if not x.startswith(("start_sim ", "start ("))]  # every stack starts in dyld_sim
        for k, r in AREA:
            if any(re.search(r, x) for x in above): area_c[k] += 1
print(f"main thread {lo:.2f}..{hi:.2f} s: {n} ms of CPU sampled ({n / max(1, (hi - lo) * 1000):.0%} of the window)")
print("by leaf library (self):")
for k, v in leaf_c.most_common(16): print(f"  {v / n:6.1%} {v:6d} ms  {k}")
print("by area (inclusive, overlapping):")
for k, v in area_c.most_common(): print(f"  {v / n:6.1%} {v:6d} ms  {k}")
print("top symbols (self):")
for k, v in sym_c.most_common(15): print(f"  {v / n:6.1%} {v:6d} ms  {k[:120]}")

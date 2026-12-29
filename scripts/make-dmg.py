#!/usr/bin/env python3
"""Writes the .DS_Store that arranges the mounted disk image's window: its size, its background picture, where the icons stand.
Finder would do it by AppleScript, with a window on screen; this writes the same file (one leaf node) without one.
Usage: make-dmg.py <mounted volume> <the picture guide's name>      make-dmg.py --check <a .DS_Store>: lists what is in it"""
import ctypes, plistlib, struct, sys

def alias(path):
    """macOS's own alias record of the file, which is how Finder's settings name a background picture."""
    cs = ctypes.CDLL("/System/Library/Frameworks/CoreServices.framework/CoreServices")
    cs.GetHandleSize.restype = ctypes.c_long; cs.GetHandleSize.argtypes = [ctypes.c_void_p]
    ref, h = ctypes.create_string_buffer(80), ctypes.c_void_p()
    if cs.FSPathMakeRef(path.encode(), ref, None) or cs.FSNewAlias(None, ref, ctypes.byref(h)) or not h: sys.exit("make-dmg: no alias for " + path)
    return ctypes.string_at(ctypes.cast(h, ctypes.POINTER(ctypes.c_void_p))[0], cs.GetHandleSize(h))

def record(name, key, kind, data):
    n = name.encode("utf-16-be")
    return struct.pack(">I", len(n) // 2) + n + key + kind + (struct.pack(">I", len(data)) if kind == b"blob" else b"") + data

def store(records):
    """Finder's format: a buddy allocator holding three blocks: 0 the allocator's own table, 1 the tree's head, 2 its only leaf."""
    records.sort(key=lambda r: (r[0].lower(), r[1]))
    leaf = struct.pack(">II", 0, len(records)) + b"".join(record(*r) for r in records)
    assert len(leaf) <= 4096, "one leaf is all this writes"
    table = struct.pack(">II", 3, 0) + struct.pack(">256I", 2048 | 11, 32 | 5, 4096 | 12, *[0] * 253)
    table += struct.pack(">I", 1) + b"\x04DSDB" + struct.pack(">I", 1)
    for bits in range(32): table += struct.pack(">II", 1, 1 << bits) if 6 <= bits <= 10 or 13 <= bits <= 30 else struct.pack(">I", 0)
    head = struct.pack(">IIIII", 2, 0, len(records), 1, 4096)
    body = b"Bud1" + struct.pack(">III", 2048, len(table), 2048) + bytes(16)
    return b"\0\0\0\1" + body + head.ljust(32, b"\0") + bytes(2048 - 64) + table.ljust(2048, b"\0") + leaf.ljust(4096, b"\0")

def read(d):
    """Any .DS_Store's records, by the same understanding of the format."""
    magic, at, _, again = struct.unpack(">4sIII", d[4:20]); assert magic == b"Bud1" and at == again
    count = struct.unpack(">I", d[at + 4:at + 8])[0]; where = struct.unpack(f">{count}I", d[at + 12:at + 12 + 4 * count])
    p = at + 12 + 4 * ((count + 255) // 256 * 256); n = struct.unpack(">I", d[p:p + 4])[0]; assert n == 1 and d[p + 4:p + 9] == b"\x04DSDB"
    block = lambda i: d[4 + (where[i] & ~31):4 + (where[i] & ~31) + (1 << (where[i] & 31))]
    def node(i):
        b = block(i); last, n = struct.unpack(">II", b[:8]); q = 8
        for _ in range(n):
            if last: yield from node(struct.unpack(">I", b[q:q + 4])[0]); q += 4
            l = struct.unpack(">I", b[q:q + 4])[0]; name = b[q + 4:q + 4 + 2 * l].decode("utf-16-be"); q += 4 + 2 * l
            key, kind = b[q:q + 4], b[q + 4:q + 8]; q += 8
            if kind in (b"blob", b"ustr"): s = struct.unpack(">I", b[q:q + 4])[0] * (2 if kind == b"ustr" else 1); q += 4
            else: s = {b"bool": 1, b"comp": 8, b"dutc": 8}.get(kind, 4)
            yield name, key, kind, b[q:q + s]; q += s
        if last: yield from node(last)
    root, _, total, _, _ = struct.unpack(">5I", block(struct.unpack(">I", d[p + 9:p + 13])[0])[:20])
    got = list(node(root)); assert len(got) == total, (len(got), total)
    return got

if sys.argv[1] == "--check":
    for name, key, kind, data in read(open(sys.argv[2], "rb").read()): print(name, key.decode(), kind.decode(), plistlib.loads(data) if data[:6] == b"bplist" else data.hex())
    sys.exit()
volume, guide = sys.argv[1:]
place = lambda x, y: struct.pack(">IIII", x, y, 0xFFFFFFFF, 0xFFFF0000)
plist = lambda **k: plistlib.dumps(k, fmt=plistlib.FMT_BINARY)
data = store([
    (".", b"bwsp", b"blob", plist(ShowStatusBar=False, ShowToolbar=False, ShowTabView=False, ShowPathbar=False, ShowSidebar=False, ContainerShowSidebar=False,
                                  PreviewPaneVisibility=False, SidebarWidth=180, WindowBounds="{{240, 200}, {640, 468}}")),      # 440 and the title bar
    (".", b"icvp", b"blob", plist(viewOptionsVersion=1, backgroundType=2, backgroundImageAlias=alias(volume + "/.background/background.tiff"), backgroundColorRed=1.0,
                                  backgroundColorGreen=1.0, backgroundColorBlue=1.0, gridOffsetX=0.0, gridOffsetY=0.0, gridSpacing=100.0, arrangeBy="none",
                                  showIconPreview=True, showItemInfo=False, labelOnBottom=True, textSize=12.0, iconSize=88.0, scrollPositionX=0.0, scrollPositionY=0.0)),
    (".", b"icvl", b"type", b"icnv"), (".", b"vSrn", b"long", struct.pack(">I", 1)),
    ("Tacquin.app", b"Iloc", b"blob", place(170, 190)), ("Applications", b"Iloc", b"blob", place(470, 190)), (guide, b"Iloc", b"blob", place(530, 346)),
])
assert len(read(data)) == 7
open(volume + "/.DS_Store", "wb").write(data)

"""The resource size table for the Switch: the game reserves a fixed buffer per RomFS file
(System/Resource/ResourceSizeTable.srsizetable), and a file bigger than its entry fails to load. The PC recomp
answers sizes itself; on the Switch the mod's RomFS needs the table. Starts from Island Editor's table (its bigger
layouts and messages, the same files gyroid ships) and adds gyroid's new files, as Island Editor's build_romfs.py does.
usage: python tools/make_rstb.py <Island Editor's ResourceSizeTable.srsizetable> <gyroid romfs> <out file>"""
import os, struct, sys, zlib

import zstandard

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "..", "Island-editor", "tools"))
import yaz0  # Island Editor's

source, romfs, out = sys.argv[1:4]
d = bytearray(yaz0.decompress(open(source, "rb").read()))
assert d[:4] == b"RSTC"


def index():
    count = struct.unpack_from("<I", d, 4)[0]
    return count, {struct.unpack_from("<I", d, 12 + i * 12)[0]: 12 + i * 12 for i in range(count)}


added = 0
for folder, _, files in os.walk(romfs):
    for name in sorted(files):
        full = os.path.join(folder, name)
        path = os.path.relpath(full, romfs).replace(os.sep, "/")
        data = open(full, "rb").read()
        if path.endswith(".zs"):
            path, data = path[:-3], zstandard.ZstdDecompressor().stream_reader(data).read()
        if path.startswith("Stage/"):  # not in the table: Island Editor's MainField.byml loads without an entry
            continue
        count, at = index()
        crc = zlib.crc32(path.encode())
        if crc in at:
            old = struct.unpack_from("<I", d, at[crc] + 4)[0]
            if old < len(data) + 0x400:
                new = (len(data) + 0x400 + 0x1F) & ~0x1F
                struct.pack_into("<I", d, at[crc] + 4, new)
                print(f"raised {path}: {old} -> {new}")
            continue
        new = (len(data) + 0x2500 + 0x1F) & ~0x1F  # a new file: inserted, the crcs kept sorted
        pos = 12
        while pos < 12 + count * 12 and struct.unpack_from("<I", d, pos)[0] < crc:
            pos += 12
        d[pos:pos] = struct.pack("<III", crc, new, 0)
        struct.pack_into("<I", d, 4, count + 1)
        added += 1
        print(f"new {path}: {new} (file {len(data)})")

os.makedirs(os.path.dirname(out), exist_ok=True)
packed = yaz0.compress(bytes(d))
assert yaz0.decompress(packed) == bytes(d)
open(out, "wb").write(packed)
print(f"{added} new entries -> {out} ({len(packed)} bytes)")

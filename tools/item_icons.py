# List pictures for the items the game has none for (event furniture, shop stands, custom-design clothes and the like:
# in the island editor's item list they were blank). Each picture (a 128x128 PNG with a transparent ground, named by the
# item's model: FtrEventBalloon0.png) goes into a copy of one of the game's own list pictures, under the item's name:
#   Model/Layout_FtrIcon_<name>
# The pictures are photos of the items in the game, so they are kept out of the repository, as the RomFS files are.
#
# usage: python tools/item_icons.py <RomFS dir> <folder of PNGs> <mod folder>
# Needs Pillow and zstandard.
import os
import struct
import sys
from multiprocessing import Pool

import zstandard
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import astc
import swz
from bntx import textures

TEMPLATE = "Layout_FtrIcon_FtrPostSimple"
ASTC_4X4_SRGB = 0x2D06


def rows(picture):
    w, h = picture.size
    data = picture.tobytes()
    return [[tuple(data[(y * w + x) * 4:(y * w + x) * 4 + 4]) for x in range(w)] for y in range(h)]


def make(job):
    romfs, png, out = job
    raw = zstandard.ZstdDecompressor().stream_reader(
        open(os.path.join(romfs, "Model", TEMPLATE + ".Nin_NX_NVN.zs"), "rb").read()).read()
    raw = bytearray(raw)
    base = raw.index(b"BNTX")
    texture, = textures(bytes(raw[base:]))
    assert (texture["w"], texture["h"], texture["mips"], texture["fmt"]) == (128, 128, 2, ASTC_4X4_SRGB), texture
    picture = Image.open(png).convert("RGBA")
    assert picture.size == (128, 128), png
    ends = list(texture["mipoffs"][1:]) + [texture["data"] + texture["size"]]
    for level, (start, end) in enumerate(zip(texture["mipoffs"], ends)):
        size = 128 >> level
        small = picture.convert("RGBa").resize((size, size), Image.LANCZOS).convert("RGBA") if level else picture
        blocks = size // 4
        gobs = texture["bh"]
        while gobs > 0 and blocks <= (8 << gobs) // 2:  # (a smaller mip has smaller blocks)
            gobs -= 1
        region = bytearray(end - start)
        swz.swizzle_into(region, astc.encode(rows(small)), blocks, blocks, 16, gobs)
        raw[base + start:base + end] = region
    name = os.path.splitext(os.path.basename(png))[0]
    path = os.path.join(out, "romfs", "Model", f"Layout_FtrIcon_{name}.Nin_NX_NVN.zs")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(zstandard.ZstdCompressor(level=19).compress(bytes(raw)))
    return name


def main():
    if len(sys.argv) != 4:
        sys.exit("usage: python tools/item_icons.py <RomFS dir> <folder of PNGs> <mod folder>")
    romfs, folder, mod = sys.argv[1:]
    jobs = [(romfs, os.path.join(folder, n), mod) for n in sorted(os.listdir(folder)) if n.endswith(".png")]
    with Pool(min(12, os.cpu_count() or 1)) as pool:
        made = pool.map(make, jobs, 1)
    print(len(made), "list pictures")


if __name__ == "__main__":
    main()

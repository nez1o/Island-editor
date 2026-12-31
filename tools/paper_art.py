# The paper the mod's menus are made of (recomp/gyroid/paper.luau), drawn from nothing here: a crumpled sheet, and a
# second picture with cut pieces (white, for the menus to tint), tape and stickers. Each goes into a copy of one of the
# game's own files with a picture of that size:
#   Model/Layout_IslandPaper_0 (the sheet), Model/Layout_IslandPaper_1 (the pieces)
#
# usage: python tools/paper_art.py <RomFS dir> <mod folder> [folder for PNGs, to look at]
# Needs Pillow and zstandard.
import math
import os
import random
import sys
from multiprocessing import Pool

import zstandard
from PIL import Image, ImageChops, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import astc
import swz
from bntx import textures

TEMPLATE = "Layout_MessageCard_BoardCardBirthday00"
W, H, ASTC_4X4_SRGB = 1230, 780, 0x2D06
# the pieces' places in the second picture: left, top, width, height (paper.luau has the same)
HEAD, STRIP, CHIP = (10, 10, 1210, 140), (10, 170, 1210, 90), (10, 280, 520, 90)
TAPE, LEAF, FLOWER, STITCH = (560, 280, 300, 90), (10, 390, 160, 160), (190, 390, 160, 160), (10, 570, 1210, 12)


def noise(w, h, cell, seed):
    """soft noise, 0 to 255, its bumps about `cell` wide"""
    r = random.Random(seed)
    small = Image.new("L", (w // cell + 3, h // cell + 3))
    small.putdata([r.randrange(256) for _ in range(small.width * small.height)])
    return small.resize((small.width * cell, small.height * cell), Image.BICUBIC).crop((cell, cell, cell + w, cell + h))


def folds(w, h, cell, seed):
    """crumpled paper's light, 128 flat: a surface of leaning facets, lit from the top left. Their shade fades away from
    the creases between them, which stay sharp"""
    r = random.Random(seed)
    nx, ny = w // cell + 4, h // cell + 4
    at = {(i, j): ((i - 1 + r.uniform(-0.45, 0.45)) * cell, (j - 1 + r.uniform(-0.45, 0.45)) * cell, r.gauss(0, 0.32) * cell)
          for j in range(ny) for i in range(nx)}
    flat, creases = Image.new("L", (w, h), 128), Image.new("L", (w, h), 128)
    draw, lines, shades = ImageDraw.Draw(flat), ImageDraw.Draw(creases), {}
    for j in range(ny - 1):
        for i in range(nx - 1):
            q = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
            k = r.randrange(2)
            for t in ((q[k], q[k + 1], q[k + 2]), (q[k], q[k + 2], q[(k + 3) % 4])):
                (x0, y0, z0), (x1, y1, z1), (x2, y2, z2) = (at[c] for c in t)
                area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
                gx = ((z1 - z0) * (y2 - y0) - (z2 - z0) * (y1 - y0)) / area
                gy = ((z2 - z0) * (x1 - x0) - (z1 - z0) * (x2 - x0)) / area
                shade = max(-90, min(90, 62 * (gx * 0.6 + gy * 0.8)))
                draw.polygon([at[c][:2] for c in t], fill=int(128 + shade))
                for m in range(3):
                    shades.setdefault(frozenset((t[m], t[(m + 1) % 3])), []).append(shade)
    for ends, two in shades.items():
        if len(two) == 2 and abs(two[0] - two[1]) > 34 and r.random() < 0.7:
            (x0, y0, _), (x1, y1, _) = (at[c] for c in sorted(ends))
            lines.line((x0, y0, x1, y1), fill=int(128 + 46 * (1 if two[0] > two[1] else -0.8)), width=2)
    away = ImageChops.subtract(flat, flat.filter(ImageFilter.GaussianBlur(cell * 0.42)), 1, 128)
    return ImageChops.add(away.filter(ImageFilter.GaussianBlur(1.1)), creases.filter(ImageFilter.GaussianBlur(1.1)), 1, -128)


def crumple(w, h, seed):
    light = Image.blend(Image.blend(folds(w, h, 210, seed), folds(w, h, 96, seed + 10), 0.42), folds(w, h, 40, seed + 20), 0.2)
    # the creases bend a little: each row and column pushed by soft noise
    wx, wy = noise(w, h, 46, seed + 1), noise(w, h, 46, seed + 2)
    bent, step = [], 10
    for y in range(0, h, step):
        for x in range(0, w, step):
            def to(px, py):
                q = (min(px, w - 1), min(py, h - 1))
                return px + (wx.getpixel(q) - 128) * 0.09, py + (wy.getpixel(q) - 128) * 0.09
            box = (x, y, x + step, y + step)
            bent.append((box, (*to(x, y), *to(x, y + step), *to(x + step, y + step), *to(x + step, y))))
    light = light.transform((w, h), Image.MESH, bent, Image.BICUBIC, fillcolor=128)
    grain = Image.effect_noise((w, h), 20).filter(ImageFilter.GaussianBlur(0.7))
    return ImageChops.add(light, grain, 1, -128)


def paint(light, base, depth):
    """paper of colour `base`: darker (warm) where the light is low, lighter where it is high"""
    bands = []
    for c, warm in zip(base, (0.8, 1.0, 1.25)):
        bands.append(light.point([max(0, min(255, round(c + (v - 128) * depth * (warm if v < 128 else 0.7)))) for v in range(256)]))
    return Image.merge("RGB", bands)


def cut(w, h, inset, radius, rough, seed):
    """a piece's outline, cut or torn by hand: `rough` how far its edge wanders"""
    shape = Image.new("L", (w * 2, h * 2))
    ImageDraw.Draw(shape).rounded_rectangle((inset * 2, inset * 2, (w - inset) * 2, (h - inset) * 2), radius * 2, fill=255)
    shape = shape.resize((w, h), Image.LANCZOS)
    if rough:
        soft = shape.filter(ImageFilter.GaussianBlur(rough))
        wander = Image.blend(noise(w, h, 22, seed), noise(w, h, 6, seed + 1), 0.4)
        shape = ImageChops.add(soft, wander, 1, -128).point([max(0, min(255, (v - 116) * 10)) for v in range(256)])
        inside = Image.new("L", (w, h))
        m = inset + rough * 3
        ImageDraw.Draw(inside).rounded_rectangle((m, m, w - m, h - m), radius, fill=255)
        far = Image.new("L", (w, h))
        ImageDraw.Draw(far).rectangle((2, 2, w - 3, h - 3), fill=255)
        shape = ImageChops.multiply(ImageChops.lighter(shape, inside), far)
    return shape


def piece(rgb, shape, shadow, blur, down, rim=0):
    """the paper cut to `shape`, a pale rim along a torn edge, and its soft shadow under it"""
    w, h = shape.size
    if rim:
        core = shape.filter(ImageFilter.GaussianBlur(rim)).point([max(0, min(255, (v - 150) * 4)) for v in range(256)])
        rgb = Image.composite(rgb, Image.blend(rgb, Image.new("RGB", (w, h), (255, 252, 242)), 0.75), core)
    under = ImageChops.offset(shape, 0, down).filter(ImageFilter.GaussianBlur(blur)).point([v * shadow // 255 for v in range(256)])
    out = Image.new("RGBA", (w, h), (70, 48, 26, 0))
    out.putalpha(under)
    top = rgb.convert("RGBA")
    top.putalpha(shape)
    return Image.alpha_composite(out, top)


def sheet():
    rgb = paint(crumple(W, H, 7), (246, 233, 207), 0.56)
    draw, r = ImageDraw.Draw(rgb), random.Random(3)
    for _ in range(90): # flecks and fibres, as recycled paper has
        x, y = r.randrange(W), r.randrange(H)
        c = r.choice([(214, 190, 152)] * 5 + [(255, 250, 236)] * 4 + [(150, 200, 214), (240, 176, 160), (244, 208, 120)])
        if r.random() < 0.5:
            draw.ellipse((x, y, x + 2, y + 2), fill=c)
        else:
            a = r.uniform(0, math.tau)
            draw.line((x, y, x + 9 * math.cos(a), y + 9 * math.sin(a)), fill=c)
    return piece(rgb, cut(W, H, 14, 26, 5, 21), 120, 6, 2, 3)


def leaf(size):
    s = size * 4
    im, line = Image.new("RGBA", (s, s)), Image.new("RGBA", (s, s))
    d = ImageDraw.Draw(im)
    c, pts = s / 2, []
    for k in range(200): # a plump leaf, its tip at the top right
        t = k / 200 * math.tau
        rad = 0.36 * s * (1 + 0.22 * math.cos(t) ** 5)
        x, y = rad * math.cos(t) * 1.12, rad * math.sin(t) * 0.74
        a = -math.pi / 4
        pts.append((c + x * math.cos(a) - y * math.sin(a), c + x * math.sin(a) + y * math.cos(a)))
    d.polygon(pts, fill=(255, 255, 255, 255))
    f = lambda x, y: (c + (x * 0.7071 + y * 0.7071) * s, c + (-x * 0.7071 + y * 0.7071) * s)
    v = ImageDraw.Draw(im)
    vein, wide = (214, 214, 214, 255), int(s * 0.03)
    v.line([f(-0.5, 0), f(0.3, 0)], fill=vein, width=wide)
    for x in (-0.2, 0.0):
        for way in (-1, 1):
            v.line([f(x, 0), f(x + 0.13, way * 0.14)], fill=vein, width=wide)
    return im.resize((size, size), Image.LANCZOS)


def flower(size):
    s = size * 4
    im = Image.new("RGBA", (s, s))
    d, c = ImageDraw.Draw(im), s / 2
    def dot(x, y, r, col):
        d.ellipse((c + (x - r) * s, c + (y - r) * s, c + (x + r) * s, c + (y + r) * s), fill=col)
    spots = [(0.23 * math.cos(k * math.tau / 5 - math.pi / 2), 0.23 * math.sin(k * math.tau / 5 - math.pi / 2)) for k in range(5)]
    for x, y in spots:
        dot(x, y, 0.185, (255, 255, 255, 255))
    for x, y in spots:
        dot(x, y, 0.15, (246, 158, 172, 255))
    dot(0, 0, 0.15, (250, 208, 92, 255))
    dot(-0.05, 0.01, 0.022, (150, 104, 60, 255))
    dot(0.05, 0.01, 0.022, (150, 104, 60, 255))
    return im.resize((size, size), Image.LANCZOS)


def pieces():
    out = Image.new("RGBA", (W, H), (255, 255, 255, 0))
    light = crumple(W, H, 40)
    white = paint(light, (246, 246, 246), 0.4)
    white = Image.merge("RGB", [white.split()[1]] * 3) # (grey: a tint keeps its colour)
    for at, radius, rough, inset, seed in ((HEAD, 20, 2, 9, 51), (STRIP, 24, 2, 8, 53), (CHIP, 34, 1, 8, 55)):
        x, y, w, h = at
        out.paste(piece(white.crop((x, y, x + w, y + h)), cut(w, h, inset, radius, rough, seed), 105, 4, 2), (x, y))
    x, y, w, h = TAPE # paper tape: stripes, see-through, its ends in teeth
    tape = Image.new("RGBA", (w * 2, h * 2))
    d = ImageDraw.Draw(tape)
    for k in range(-h, w * 2 + h, 56):
        d.polygon([(k, h * 2), (k + 28, h * 2), (k + 28 + h, 0), (k + h, 0)], fill=(222, 222, 222, 225))
    body = Image.new("RGBA", tape.size, (255, 255, 255, 215))
    tape = Image.alpha_composite(body, tape)
    mask, m = Image.new("L", tape.size), 16
    teeth = [(m + (12 if k % 2 else 0), 12 + k * (h * 2 - 24) / 10) for k in range(11)]
    ImageDraw.Draw(mask).polygon(teeth + [(w * 2 - px, py) for px, py in reversed(teeth)], fill=255)
    tape.putalpha(ImageChops.multiply(tape.getchannel("A"), mask))
    out.paste(tape.resize((w, h), Image.LANCZOS), (x, y))
    for at, art in ((LEAF, leaf(140)), (FLOWER, flower(140))): # stickers: a white cut edge and a shadow
        x, y, w, h = at
        card = Image.new("RGBA", (w, h), (255, 255, 255, 0))
        card.paste(art, (10, 10))
        shape = card.getchannel("A")
        full = Image.composite(card.convert("RGB"), Image.new("RGB", (w, h), (255, 255, 255)), shape)
        out.paste(piece(full, shape, 100, 3, 2), (x, y))
    x, y, w, h = STITCH # a pencil's dashes
    dash = Image.new("L", (w * 2, h * 2))
    r = random.Random(5)
    for k in range(12, w * 2 - 40, 44):
        top = h - 3 + r.randrange(-1, 2)
        ImageDraw.Draw(dash).rounded_rectangle((k, top, k + 26, top + 6), 3, fill=255)
    line = Image.new("RGBA", (w, h), (255, 255, 255, 0))
    line.putalpha(dash.resize((w, h), Image.LANCZOS))
    out.paste(line, (x, y))
    return out


def encode(job):
    size, data = job
    w, h = size
    return astc.encode([[tuple(data[(y * w + x) * 4:(y * w + x) * 4 + 4]) for x in range(w)] for y in range(h)])


def bleed(im):
    """clear pixels take the colour beside them: no dark line where the picture is drawn smaller"""
    a = im.getchannel("A")
    soft = im.convert("RGBa").filter(ImageFilter.GaussianBlur(4)).convert("RGBA").convert("RGB")
    rgb = Image.composite(im.convert("RGB"), soft, a.point(lambda v: 255 if v else 0))
    rgb.putalpha(a)
    return rgb


def write(pool, romfs, mod, name, im):
    raw = bytearray(zstandard.ZstdDecompressor().stream_reader(
        open(os.path.join(romfs, "Model", TEMPLATE + ".Nin_NX_NVN.zs"), "rb").read()).read())
    base = raw.index(b"BNTX")
    t, = textures(bytes(raw[base:]))
    assert (t["w"], t["h"], t["mips"], t["fmt"]) == (W, H, 1, ASTC_4X4_SRGB), t
    across, down = (W + 3) // 4, (H + 3) // 4
    data = im.tobytes()
    jobs = [((W, min(20, H - y)), data[y * W * 4:(y + 20) * W * 4]) for y in range(0, H, 20)]
    region = bytearray(t["size"])
    swz.swizzle_into(region, b"".join(pool.map(encode, jobs, 1)), across, down, 16, t["bh"])
    raw[base + t["data"]:base + t["data"] + t["size"]] = region
    path = os.path.join(mod, "romfs", "Model", name + ".Nin_NX_NVN.zs")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(zstandard.ZstdCompressor(level=19).compress(bytes(raw)))


def main():
    if len(sys.argv) < 3:
        sys.exit("usage: python tools/paper_art.py <RomFS dir> <mod folder> [folder for PNGs, to look at]")
    romfs, mod = sys.argv[1:3]
    with Pool(min(8, os.cpu_count() or 1)) as pool:
        for k, draw in enumerate((sheet, pieces)):
            im = bleed(draw())
            if len(sys.argv) > 3:
                im.save(os.path.join(sys.argv[3], f"paper{k}.png"))
            if romfs != "-":
                write(pool, romfs, mod, f"Layout_IslandPaper_{k}", im)
    print("the menus' paper made")


if __name__ == "__main__":
    main()

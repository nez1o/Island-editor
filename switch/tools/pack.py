"""Builds the mods into the module: each .luau file to bytecode with tools/luauc.exe (the console has no Luau compiler),
then module/source/program/files.s, which has them all for host.cpp.
usage: python tools/pack.py [pack.json]
pack.json: {"libs": {"<require name>": "<file.luau>", ...}, "mods": ["<mod folder>", ...]}, paths from switch-lua/.
A mod's romfs/ folder is not built in (Atmosphere's LayeredFS serves it), but the most each of its files can need of the
game's resource heaps is: the game's ResourceSizeTable has only a few hundred bytes to spare, so host.cpp answers the
game's size lookup for them (as the PC recomp's games/acnh/resource_sizes.cpp)."""
import json
import os
import struct
import subprocess
import sys

import zstandard

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
config = json.load(open(sys.argv[1] if len(sys.argv) > 1 else os.path.join(root, "pack.json"), encoding="utf-8"))
out_dir = os.path.join(root, "module", "bytecode")
luauc = os.path.join(root, "tools", "luauc.exe")
entries = []  # (name, kind, bytecode file, size): kind 0 a mod's file, 1 a library, 2 a mod to load (in this order),
# 3 a RomFS file's resource size (no data)


def u16(d, at):
    return struct.unpack_from("<H", d, at)[0]


def u32(d, at):
    return struct.unpack_from("<I", d, at)[0]


def sarc_files(d):
    """(name, start, end) of each file of a SARC archive, or None (Project Dodo's nookkit.cpp sarc_files)"""
    if len(d) < 0x14 or d[:4] != b"SARC" or d[6] != 0xFF or d[7] != 0xFE:
        return None
    hlen, data_off = u16(d, 4), u32(d, 0xC)
    if hlen + 12 > len(d) or d[hlen:hlen + 4] != b"SFAT":
        return None
    slen, n = u16(d, hlen + 4), u16(d, hlen + 6)
    sfnt = hlen + slen + 16 * n
    if sfnt + 8 > len(d) or data_off > len(d):
        return None
    out = []
    for i in range(n):
        node = hlen + slen + 16 * i
        attr = u32(d, node + 4)
        start, end = data_off + u32(d, node + 8), data_off + u32(d, node + 12)
        if start > end or end > len(d):
            return None
        name = ""
        if attr & 0x01000000:
            p = sfnt + 8 + (attr & 0xFFFF) * 4
            if p >= len(d):
                return None
            name = d[p:d.index(b"\0", p)].decode("utf-8", "replace")
        out.append((name, start, end))
    return out


def resource_size(name, data):
    """The most a RomFS file can use of the heap the game makes for it: Project Dodo's nookkit::resource_size (the
    overheads of NookKit's rstb, each at its largest; for models, their FRES contents too)"""
    d = zstandard.ZstdDecompressor().stream_reader(data).read() if data[:4] == b"\x28\xb5\x2f\xfd" else data
    size = ((len(d) + 31) & ~31) + 0x2430  # the archive, its resource objects, a load alignment of 0x2000
    members = sarc_files(d) if name.startswith("Model/") else None
    for member, start, end in members or []:
        length = end - start
        if d[start:start + 8] != b"FRES    " or length < 0xF0:
            if member.endswith(".phive"):
                size += 4 * length  # physics: 3.1 times its size at most in the game's files
            continue

        def inside(at, n):
            return at <= length and n <= length - at

        def r16(at):
            return u16(d, start + at) if inside(at, 2) else 0

        def r32(at):
            return u32(d, start + at) if inside(at, 4) else 0

        def r64(at):
            return r32(at) | r32(at + 4) << 32

        for k in range(4):  # animations: 0x18 and the name of each
            size += r16(0xE2 + k * 2) * 0x98
        files = r64(0xB8)
        for k in range(r16(0xEC)):
            at = r64(files + k * 16)
            if inside(at, 40) and d[start + at:start + at + 4] == b"BNTX":
                size += r32(at + 36) * 0x10
        if r16(0xDC):
            size += 0x18000  # the page-aligned pool, the resident GPU pool and two GPU buffers
        model = r64(0x28)
        for k in range(r16(0xDC)):
            if not inside(model, 0x78):
                break
            size += 0xCC30  # the model and a pool for each of its two GPU buffers
            at = r64(model + 0x38)
            for i in range(r16(model + 0x6C)):
                if not inside(at, 0xA8):
                    break
                # two shader instances and three uniform blocks of Park_UBER; parameters, their values and samplers
                size += 0x1200 + (r16(at + 0x9E) + 31) // 32 * 4 + r16(at + 0xA2) + (r16(at + 0x9C) >> 8) * 16 + 0x57
                at += 0xA8
            at = r64(model + 0x28)
            for i in range(r16(model + 0x6A)):
                if not inside(at, 0x60):
                    break
                size += 0xD800 + (r16(at + 0x5A) >> 8) * 0x290  # the bindings, vertex state, commands; meshes
                at += 0x60
            model += 0x78
    return size


def compile_file(source, target):
    os.makedirs(os.path.dirname(target), exist_ok=True)
    done = subprocess.run([luauc, source, target], capture_output=True, text=True)
    if done.returncode:
        sys.exit(done.stderr.strip() or f"luauc failed on {source}")


for name, path in config["libs"].items():
    target = os.path.join(out_dir, "libs", name.replace("/", "__") + ".luauc")
    compile_file(os.path.normpath(os.path.join(root, path)), target)
    entries.append((name, 1, target, 0))

for folder in config["mods"]:
    folder = os.path.normpath(os.path.join(root, folder))
    mod = os.path.basename(folder)
    if not os.path.isfile(os.path.join(folder, "main.luau")):
        sys.exit(f"{folder} has no main.luau")
    for at, folders, files in os.walk(folder):
        folders.sort()
        for file in sorted(files):
            if not file.endswith(".luau"):
                continue
            name = os.path.relpath(os.path.join(at, file), folder).replace(os.sep, "/")
            target = os.path.join(out_dir, "mods", mod, name[:-len(".luau")] + ".luauc")
            compile_file(os.path.join(at, file), target)
            entries.append((f"mods/{mod}/{name}", 0, target, 0))
    entries.append((mod, 2, None, 0))
    romfs = os.path.join(folder, "romfs")
    for at, folders, files in os.walk(romfs):
        folders.sort()
        for file in sorted(files):
            name = os.path.relpath(os.path.join(at, file), romfs).replace(os.sep, "/")
            name = name[:-3] if name.endswith(".zs") else name  # the game asks without it
            entries.append((name, 3, None, resource_size(name, open(os.path.join(at, file), "rb").read())))

lines = ["// Made by tools/pack.py: the mods as bytecode, for host.cpp. A count, then name, data (both from modkit_files),",
         "// size and kind for each.",
         '    .section .rodata.modkit_files, "a", %progbits',
         "    .balign 16",
         "    .global modkit_files",
         "    .hidden modkit_files",
         "modkit_files:",
         f"    .quad {len(entries)}"]
for k, (name, kind, target, rsize) in enumerate(entries):
    data, size = (f"modkit_data{k} - modkit_files", f"modkit_data{k}_end - modkit_data{k}") if target else ("0", str(rsize))
    lines.append(f"    .quad modkit_name{k} - modkit_files, {data}, {size}, {kind}")
for k, (name, kind, target, _) in enumerate(entries):
    lines.append(f'modkit_name{k}: .asciz "{name}"')
for k, (name, kind, target, _) in enumerate(entries):
    if target:
        lines += ["    .balign 16", f"modkit_data{k}:", f'    .incbin "{target.replace(os.sep, "/")}"', f"modkit_data{k}_end:"]

out = os.path.join(root, "module", "source", "program", "files.s")
open(out, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
size = sum(os.path.getsize(t) for _, _, t, _ in entries if t)
print(f"pack: {sum(1 for e in entries if e[1] == 2)} mods, {sum(1 for e in entries if e[1] == 1)} libraries, "
      f"{size // 1024} KB of bytecode, {sum(1 for e in entries if e[1] == 3)} RomFS sizes -> {out}")

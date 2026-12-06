"""Builds the mods into the module: each .luau file to bytecode with tools/luauc.exe (the console has no Luau compiler),
then module/source/program/files.s, which has them all for host.cpp.
usage: python tools/pack.py [pack.json]
pack.json: {"libs": {"<require name>": "<file.luau>", ...}, "mods": ["<mod folder>", ...]}, paths from switch-lua/."""
import json
import os
import subprocess
import sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
config = json.load(open(sys.argv[1] if len(sys.argv) > 1 else os.path.join(root, "pack.json"), encoding="utf-8"))
out_dir = os.path.join(root, "module", "bytecode")
luauc = os.path.join(root, "tools", "luauc.exe")
entries = []  # (name, kind, bytecode file): kind 0 a mod's file, 1 a library, 2 a mod to load (in this order)


def compile_file(source, target):
    os.makedirs(os.path.dirname(target), exist_ok=True)
    done = subprocess.run([luauc, source, target], capture_output=True, text=True)
    if done.returncode:
        sys.exit(done.stderr.strip() or f"luauc failed on {source}")


for name, path in config["libs"].items():
    target = os.path.join(out_dir, "libs", name.replace("/", "__") + ".luauc")
    compile_file(os.path.normpath(os.path.join(root, path)), target)
    entries.append((name, 1, target))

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
            entries.append((f"mods/{mod}/{name}", 0, target))
    entries.append((mod, 2, None))

lines = ["// Made by tools/pack.py: the mods as bytecode, for host.cpp. A count, then name, data (both from modkit_files),",
         "// size and kind for each.",
         '    .section .rodata.modkit_files, "a", %progbits',
         "    .balign 16",
         "    .global modkit_files",
         "    .hidden modkit_files",
         "modkit_files:",
         f"    .quad {len(entries)}"]
for k, (name, kind, target) in enumerate(entries):
    data, size = (f"modkit_data{k} - modkit_files", f"modkit_data{k}_end - modkit_data{k}") if target else ("0", "0")
    lines.append(f"    .quad modkit_name{k} - modkit_files, {data}, {size}, {kind}")
for k, (name, kind, target) in enumerate(entries):
    lines.append(f'modkit_name{k}: .asciz "{name}"')
for k, (name, kind, target) in enumerate(entries):
    if target:
        lines += ["    .balign 16", f"modkit_data{k}:", f'    .incbin "{target.replace(os.sep, "/")}"', f"modkit_data{k}_end:"]

out = os.path.join(root, "module", "source", "program", "files.s")
open(out, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
size = sum(os.path.getsize(t) for _, _, t in entries if t)
print(f"pack: {sum(1 for e in entries if e[1] == 2)} mods, {sum(1 for e in entries if e[1] == 1)} libraries, "
      f"{size // 1024} KB of bytecode -> {out}")

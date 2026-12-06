"""Copies what the Switch loader's source is into the Island Editor clone (../Island-editor/switch), for a commit there.
usage: python tools/to_repo.py
The builds, the bytecode, files.s (made by pack.py, with this PC's paths), the test bed and Luau's full source stay out.
pack.json paths are moved from this folder's place (the game folder) to the clone's switch/ folder."""
import os
import shutil
import sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
game = os.path.dirname(root)
target = os.path.join(game, "Island-editor", "switch")
if not os.path.isdir(os.path.dirname(target)):
    sys.exit("no Island Editor clone at " + os.path.dirname(target))

skip_dirs = {"build", "deploy", "bytecode", "__pycache__"}
skip_files = {"files.s"}


def copy_tree(source, dest):
    for folder, dirs, files in os.walk(source):
        dirs[:] = [d for d in dirs if d not in skip_dirs]
        out = os.path.join(dest, os.path.relpath(folder, source))
        os.makedirs(out, exist_ok=True)
        for name in files:
            if name not in skip_files:
                shutil.copy2(os.path.join(folder, name), os.path.join(out, name))


if os.path.isdir(target):
    shutil.rmtree(target)
os.makedirs(target)
for name in ["Makefile", "config.json", "config.mk"]:
    os.makedirs(os.path.join(target, "module"), exist_ok=True)
    shutil.copy2(os.path.join(root, "module", name), os.path.join(target, "module", name))
copy_tree(os.path.join(root, "module", "misc"), os.path.join(target, "module", "misc"))
copy_tree(os.path.join(root, "module", "source"), os.path.join(target, "module", "source"))
copy_tree(os.path.join(root, "mods"), os.path.join(target, "mods"))
os.makedirs(os.path.join(target, "tools"))
for name in ["pack.py", "port_modkit.py", "luauc.cpp", "hidden_run.ps1", "to_repo.py", "make_rstb.py"]:
    shutil.copy2(os.path.join(root, "tools", name), os.path.join(target, "tools", name))
for name in ["README.md", ".gitignore"]:
    if os.path.exists(os.path.join(root, name)):
        shutil.copy2(os.path.join(root, name), os.path.join(target, name))

# The licenses of what is built in: Luau's VM (MIT) and Project Dodo's modkit (MIT)
shutil.copy2(os.path.join(root, "third_party", "luau", "LICENSE.txt"), os.path.join(target, "module", "source", "luau", "LICENSE.txt"))
shutil.copy2(os.path.join(game, "ProjectDodo-preview", "LICENSE"), os.path.join(target, "module", "source", "modkit", "LICENSE"))

for name in ["pack.json", "pack-gyroid.json"]:
    text = open(os.path.join(root, name), encoding="utf-8").read()
    text = text.replace('"../ProjectDodo-preview/', '"../../ProjectDodo-preview/').replace('"../mods/gyroid"', '"../recomp/gyroid"')
    open(os.path.join(target, name), "w", encoding="utf-8", newline="\n").write(text)

count = sum(len(files) for _, _, files in os.walk(target))
print(f"to_repo: {count} files -> {target}")

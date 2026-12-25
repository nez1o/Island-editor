"""Makes the release zip: README.txt, then the mod twice, for Atmosphere (atmosphere/contents/<program>/) and for
emulators (Gyroid Lua/): exefs/subsdk9 and main.npdm, then romfs/ (the mods' RomFS files, then modkit/mods.bin).
Every entry has the same date and the files are in a fixed order, so the same files make the same zip.
usage: python tools/make_zip.py <out.zip> <README.txt> <module/deploy> <mods' romfs folder> [date]
The mods' romfs (gyroid's stage edit) is game data and not in the repository: it comes from your own build of it.
date: YYYY-MM-DD (default 2026-01-01), the date every entry gets."""
import os
import sys
import zipfile

out, readme, deploy, romfs = sys.argv[1:5]
date = tuple(int(x) for x in (sys.argv[5] if len(sys.argv) > 5 else "2026-01-01").split("-")) + (0, 0, 0)
module_romfs = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "module", "romfs")  # modkit/mods.bin
roots = ["atmosphere/contents/01006F8002326000", "Gyroid Lua"]


def files_of(base):
    found = []
    for folder, folders, files in os.walk(base):
        folders.sort()
        for f in sorted(files):
            path = os.path.join(folder, f)
            found.append((path, os.path.relpath(path, base).replace(os.sep, "/")))
    return found


def add(z, path, name):
    info = zipfile.ZipInfo(name, date)
    info.compress_type = zipfile.ZIP_DEFLATED
    info.external_attr = 0o644 << 16
    z.writestr(info, open(path, "rb").read())


if not os.path.isfile(os.path.join(module_romfs, "modkit", "mods.bin")):
    sys.exit("no module/romfs/modkit/mods.bin: run tools/pack.py first")
# The services 3.0.3 asks for that exlaunch's own main.npdm lacks: without them a Switch stops the game at the boot
# (2021-0008), and emulators don't show it.
npdm = open(os.path.join(deploy, "main.npdm"), "rb").read()
lacking = [s for s in ["ectx:aw", "mnpp:app", "ngc:u", "ngct:u", "notif:a", "npns:u", "olsc:u"] if npdm.count(s.encode()) < 2]
if lacking:
    sys.exit("main.npdm lacks services the game needs: " + ", ".join(lacking))
with zipfile.ZipFile(out, "w") as z:
    add(z, readme, "README.txt")
    for root in roots:
        for name in ["subsdk9", "main.npdm"]:
            add(z, os.path.join(deploy, name), f"{root}/exefs/{name}")
        for base in [romfs, module_romfs]:
            for path, name in files_of(base):
                add(z, path, f"{root}/romfs/{name}")
with zipfile.ZipFile(out) as z:
    print(len(z.namelist()), "files,", os.path.getsize(out) // 1024, "KB ->", out)

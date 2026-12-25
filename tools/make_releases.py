"""Makes the three downloads of one version of the Luau mod (recomp/gyroid): Project Horizons, Project Dodo and Switch.
usage: python tools/make_releases.py <mods' romfs folder> <switch module/deploy> <out folder> <YYYY-MM-DD>
The mod's files come from the last commit, so nothing uncommitted or private gets in; the version is metadata.json's.
The romfs (modified game data) is not in the repository. Build switch/ of the same commit first (switch/README.md).
Every file has the same date and a fixed order: the same input makes the same zips."""
import io
import json
import os
import subprocess
import sys
import tarfile
import zipfile

romfs, deploy, out, date = sys.argv[1:5]
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
stamp = tuple(int(x) for x in date.split("-")) + (0, 0, 0)

tar = tarfile.open(fileobj=io.BytesIO(subprocess.run(
    ["git", "-c", "core.autocrlf=false", "archive", "HEAD", "recomp/gyroid"], cwd=root, check=True, capture_output=True).stdout))
files = {m.name[len("recomp/"):]: tar.extractfile(m).read() for m in tar if m.isfile()}
del files["gyroid/.modkit"]
if "gyroid/private.luau" in files:
    sys.exit("private.luau is committed: take it out first")
version = json.loads(files["gyroid/metadata.json"])["Version"].removesuffix(".0")
for folder, _, names in os.walk(romfs):
    for name in names:
        path = os.path.join(folder, name)
        inside = os.path.relpath(path, romfs).replace(os.sep, "/")
        if not inside.startswith("modkit/"):  # the Switch's own
            files["gyroid/romfs/" + inside] = open(path, "rb").read()

os.makedirs(out, exist_ok=True)
for platform in ["Horizons", "Dodo"]:
    path = os.path.join(out, f"Island-Editor-v{version}-{platform}.zip")
    with zipfile.ZipFile(path, "w") as z:
        for name in sorted(files):
            info = zipfile.ZipInfo(name, stamp)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, files[name])
    print(f"{len(files)} files -> {path}")
subprocess.run([sys.executable, os.path.join(root, "switch", "tools", "make_zip.py"),
                os.path.join(out, f"Island-Editor-v{version}-Switch.zip"),
                os.path.join(root, "switch", "release", "README.txt"), deploy, romfs, date], check=True)

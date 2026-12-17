#!/usr/bin/env python3
"""Package the Windows build kit: dist/KowloonsGate-<version>-Windows-x64-kit.zip.

The kit is this repository and all of its submodules, tracked files only
(git ls-files --recurse-submodules), plus the player-facing files from
packaging/kit/. It holds NO game code or data: the player's own discs are
recompiled and built on their PC by "Build Kowloon's Gate.bat"
(scripts/install.ps1 -> scripts/setup.ps1). It holds no part of the English
translation either: players supply the translators' patch files themselves.

    python3 scripts/package_kit.py [--out dist] [--tag v0.1.0]

--tag (or GITHUB_REF_NAME on a tag build) must equal v<VERSION>.
Fails if a submodule is not checked out, or if any file looks like game data.
"""
import argparse
import os
import re
import subprocess
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PRODUCT = "KowloonsGate"
TITLE = "Kowloon's Gate Recompiled"

# Paths of THIS repository that must never ship (all are gitignored; this is
# a second line of defence against a forced add).
BANNED_ROOT_DIRS = ("generated/", "disc/", "work/", "saves/", "isos/", "bios/",
                    "prepared_disc/", "cache/", ".cache/", "dist/", "release-stage/",
                    "KowloonsGate/", "toolchain/", "build-")
# Disc images, dumps, memory cards and the game's own file types, anywhere;
# also the English patch (.xdelta) and the layers prepared from it (.kgel).
BANNED_EXT = re.compile(
    r"\.(cue|iso|img|chd|ecm|pbp|ccd|sub|mds|mdf|mcd|mcr|gme|srm|xa|str|vb|vh"
    r"|pak|tbl|tix|tmx|tim|dsc|ovl|xdelta|kgel)$", re.I)
# The game's executable by name (one per disc, all identical), anywhere.
BANNED_NAMES = re.compile(r"(^|/)(SLPS_006\.(69|70|71|72))$", re.I)
# Framework test fixtures (synthetic memory cards, tiny generated images) use
# banned extensions but are not game data.
ALLOWED_PREFIX = ("psxrecomp/runtime/tests/",)
MAX_FILE = 16 * 1024 * 1024
# Zip entries carry a time with no time zone, and unzip treats it as local
# time. Stamped in UTC on the CI runner, every file lands hours in the FUTURE
# west of UTC, and CMake/Ninja then re-run configure forever ("Re-running
# CMake..."). A fixed date in the past avoids that and makes the zip
# reproducible.
ENTRY_TIME = (2000, 1, 1, 0, 0, 0)

KIT_FILES = {  # source in packaging/kit/ -> path in the zip
    "Build Kowloon's Gate.bat": "Build Kowloon's Gate.bat",
    "START_HERE.txt": "START_HERE.txt",
}


def add(z, arcname, data, mode=0o644):
    info = zipfile.ZipInfo(arcname, date_time=ENTRY_TIME)
    info.compress_type = zipfile.ZIP_DEFLATED
    info.external_attr = (mode & 0xFFFF) << 16
    z.writestr(info, data, compresslevel=9)


def git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], check=True,
                          capture_output=True, text=True).stdout


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(ROOT, "dist"))
    ap.add_argument("--tag", default=None)
    a = ap.parse_args()

    version = open(os.path.join(ROOT, "VERSION"), encoding="utf-8").read().strip()
    tag = a.tag
    if tag is None and os.environ.get("GITHUB_REF_TYPE") == "tag":
        tag = os.environ.get("GITHUB_REF_NAME")
    if tag is not None and tag != "v" + version:
        sys.exit(f"package_kit: tag {tag} does not match VERSION {version} (expected v{version})")

    missing = [l for l in git("submodule", "status", "--recursive").splitlines() if l.startswith("-")]
    if missing:
        sys.exit("package_kit: submodules not checked out:\n  " + "\n  ".join(missing))

    files = [f for f in git("ls-files", "--recurse-submodules", "-z").split("\0") if f]
    bad = []
    for f in files:
        if f.startswith(ALLOWED_PREFIX):
            continue
        top_level = not f.startswith(("psxrecomp/", "recomp-ui/"))
        if (top_level and f.startswith(BANNED_ROOT_DIRS)) or BANNED_EXT.search(f) or BANNED_NAMES.search(f):
            bad.append(f)
            continue
        p = os.path.join(ROOT, f)
        if os.path.isfile(p) and os.path.getsize(p) > MAX_FILE:
            bad.append(f"{f} ({os.path.getsize(p)} bytes, over {MAX_FILE})")
    if bad:
        sys.exit("package_kit: refusing to ship:\n  " + "\n  ".join(bad))

    if "recomplauncher.json" not in files:
        sys.exit("package_kit: recomplauncher.json is not tracked; RecompLauncher reads it from the top of the kit")

    rev = {"KowloonsGateRecomp": git("rev-parse", "HEAD").strip()}
    for l in git("submodule", "status", "--recursive").splitlines():
        sha, path = l[1:].split()[:2]
        rev[path] = sha

    name = f"{PRODUCT}-{version}-Windows-x64-kit"
    os.makedirs(a.out, exist_ok=True)
    out = os.path.join(a.out, name + ".zip")
    tmp = out + ".part"
    n = 0
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for f in files:
            p = os.path.join(ROOT, f)
            if os.path.islink(p) or not os.path.isfile(p):
                continue  # submodule gitlinks and deleted-but-tracked paths
            add(z, f"{name}/{f}", open(p, "rb").read(), os.stat(p).st_mode)
            n += 1
        for src, dst in KIT_FILES.items():
            data = open(os.path.join(ROOT, "packaging", "kit", src), "rb").read()
            if src.endswith((".txt", ".bat")):  # CRLF whatever the checkout did
                data = data.replace(b"@VERSION@", version.encode())
                data = data.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
            add(z, f"{name}/{dst}", data)
        add(z, f"{name}/kit-version.txt",
            f"{TITLE} {version}\r\n" +
            "".join(f"{k} {v}\r\n" for k, v in rev.items()))
    os.replace(tmp, out)
    print(f"{out}  ({n} files, {os.path.getsize(out) / 1048576:.1f} MB)")


if __name__ == "__main__":
    main()

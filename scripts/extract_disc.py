#!/usr/bin/env python3
"""Extract the executables this port recompiles from the user's own disc image.

Resolves a .cue to its data track, walks the ISO9660 filesystem, reads
SYSTEM.CNF for the boot executable, and copies out the boot EXE plus every
other file that carries a PS-X EXE header, plus any raw code overlays named
with --extra (fnmatch patterns on the ISO path). Prints one line per file:
    <name> <sha1> <size>
Nothing extracted here may be committed (see scripts/hooks/pre-commit).
"""
import argparse
import fnmatch
import hashlib
import re
import struct
import sys
from pathlib import Path

RAW = 2352


def data_track(cue: Path) -> tuple[Path, int, int]:
    """Return (bin path, sector size, user-data offset) of the first data track."""
    current = None
    for line in cue.read_text(encoding="utf-8", errors="replace").splitlines():
        m = re.match(r'\s*FILE\s+"(.+)"\s+BINARY', line, re.I)
        if m:
            current = cue.parent / m.group(1)
            continue
        m = re.match(r"\s*TRACK\s+\d+\s+(\S+)", line, re.I)
        if m and current is not None:
            mode = m.group(1).upper()
            if mode == "MODE2/2352":
                return current, 2352, 24
            if mode == "MODE1/2352":
                return current, 2352, 16
            if mode in ("MODE1/2048", "MODE2/2048"):
                return current, 2048, 0
    sys.exit(f"extract_disc: no data track found in {cue}")


class Iso:
    def __init__(self, path: Path, sector_size: int, offset: int):
        self.f = open(path, "rb")
        self.ss, self.off = sector_size, offset

    def sector(self, lba: int) -> bytes:
        self.f.seek(lba * self.ss + self.off)
        return self.f.read(2048)

    def read(self, lba: int, size: int) -> bytes:
        out = bytearray()
        for i in range((size + 2047) // 2048):
            out += self.sector(lba + i)
        return bytes(out[:size])

    def files(self):
        pvd = self.sector(16)
        if pvd[1:6] != b"CD001":
            sys.exit("extract_disc: no ISO9660 volume descriptor at sector 16")
        root = pvd[156:190]
        out = []
        self._walk(struct.unpack_from("<I", root, 2)[0], struct.unpack_from("<I", root, 10)[0], "", out)
        return out

    def _walk(self, lba, size, prefix, out):
        data = self.read(lba, size)
        i = 0
        while i < len(data):
            ln = data[i]
            if ln == 0:
                i = (i // 2048 + 1) * 2048
                continue
            rec = data[i:i + ln]
            i += ln
            name = rec[33:33 + rec[32]]
            if name in (b"\x00", b"\x01"):
                continue
            name = name.decode("ascii", "replace").split(";")[0]
            elba, esz = struct.unpack_from("<I", rec, 2)[0], struct.unpack_from("<I", rec, 10)[0]
            full = f"{prefix}/{name}" if prefix else name
            if rec[25] & 2:
                self._walk(elba, esz, full, out)
            else:
                out.append((full, elba, esz))


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("cue", type=Path)
    ap.add_argument("--out", type=Path, required=True, help="output directory (gitignored)")
    ap.add_argument("--extra", action="append", default=[],
                    help="also extract files matching this ISO-path pattern (repeatable)")
    args = ap.parse_args()

    bin_path, ss, off = data_track(args.cue)
    iso = Iso(bin_path, ss, off)
    files = iso.files()
    by_name = {f[0].upper(): f for f in files}

    cnf = by_name.get("SYSTEM.CNF")
    if not cnf:
        sys.exit("extract_disc: SYSTEM.CNF not found")
    text = iso.read(cnf[1], cnf[2]).decode("ascii", "replace")
    m = re.search(r"BOOT\s*=\s*cdrom:\\?([^;\s]+)", text, re.I)
    if not m:
        sys.exit("extract_disc: no BOOT line in SYSTEM.CNF")
    boot = m.group(1).replace("\\", "/").upper()

    wanted = []
    for name, lba, size in files:
        if (name.upper() == boot or iso.sector(lba)[:8] == b"PS-X EXE"
                or any(fnmatch.fnmatchcase(name.upper(), p.upper()) for p in args.extra)):
            wanted.append((name, lba, size))
    if not any(w[0].upper() == boot for w in wanted):
        sys.exit(f"extract_disc: boot executable {boot} not on disc")

    args.out.mkdir(parents=True, exist_ok=True)
    print(f"boot {boot}")
    for name, lba, size in wanted:
        data = iso.read(lba, size)
        dest = args.out / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data)
        print(f"{name} {hashlib.sha1(data).hexdigest()} {size}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

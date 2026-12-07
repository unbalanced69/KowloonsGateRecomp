#!/usr/bin/env python3
"""Reference builder for the Kowloon's Gate English layer (oracle for the C++ preparer).

Given YOUR stock disc image and the matching English patch .xdelta (Hilltop
Works, V1.1), decode the patched image in memory and express it, sector for
sector, as a layer over the stock disc. The translation depends on the patched
disc's exact layout (files after the first grown archive move), not only on
file contents, so the layer reproduces that layout:

  * a patched sector equal to a stock sector (a moved, unchanged file) is a
    remap of that stock sector, so its bytes are never stored;
  * every other sector (changed or added files, directories, the executable)
    is stored as its 2336-byte Mode 2 payload;
  * sectors past the end of the stock disc continue it in order.

Writes the layer resource (format below) and prints its size and SHA-256.
Nothing here is ever committed: the output is derived from the game.

Layer format "KGEL" v2, little endian:
  0  char[4] "KGEL"   4 u32 version=2   8 u32 disc   12 u32 stock_sectors
  16 u32 target_sectors  20 u32 n_ops   24 u32 0     28 u32 0
  n_ops x {u32 lba, u32 count, u32 kind, u32 src_lba, u64 offset}, ascending lba:
    kind 0: lba.. serve stock sectors src_lba..
    kind 1: lba.. serve the payloads at offset (2336-byte Mode 2 sectors)
  Target sectors no op covers are the stock sector at the same LBA.
"""
import argparse
import hashlib
import struct
import sys
import zlib
from pathlib import Path

RAW = 2352


def rint(b, p):
    v = 0
    while True:
        c = b[p]; p += 1
        v = (v << 7) | (c & 0x7F)
        if not c & 0x80:
            return v, p


def code_table():
    NOOP, ADD, RUN, COPY = 0, 1, 2, 3
    t = [(RUN, 0, 0, NOOP, 0, 0)]
    for s in range(0, 18):
        t.append((ADD, s, 0, NOOP, 0, 0))
    for m in range(9):
        t.append((COPY, 0, m, NOOP, 0, 0))
        for s in range(4, 19):
            t.append((COPY, s, m, NOOP, 0, 0))
    for m in range(6):
        for a in range(1, 5):
            for c in range(4, 7):
                t.append((ADD, a, 0, COPY, c, m))
    for m in range(6, 9):
        for a in range(1, 5):
            t.append((ADD, a, 0, COPY, 4, m))
    for m in range(9):
        t.append((COPY, 4, m, ADD, 1, 0))
    return t


TABLE = code_table()


def vcdiff_decode(src: bytes, patch: bytes) -> bytes:
    """RFC 3284 decoder (xdelta3 output: no secondary compression, adler32 per window)."""
    if patch[:3] != b'\xd6\xc3\xc4':
        raise ValueError('not a VCDIFF patch')
    p = 4
    hdr = patch[p]; p += 1
    if hdr & 0x03:
        raise ValueError('secondary compression / custom code table not supported')
    if hdr & 0x04:
        n, p = rint(patch, p); p += n
    out = bytearray()
    win = 0
    while p < len(patch):
        wi = patch[p]; p += 1
        seg = b''
        if wi & 0x03:
            if not wi & 0x01:
                raise ValueError('VCD_TARGET windows not supported')
            slen, p = rint(patch, p); spos, p = rint(patch, p)
            seg = src[spos:spos + slen]
            if len(seg) != slen:
                raise ValueError('patch reads past the end of the source disc')
        _dlen, p = rint(patch, p)
        tlen, p = rint(patch, p)
        if patch[p] != 0:
            raise ValueError('compressed sections not supported')
        p += 1
        ldata, p = rint(patch, p); linst, p = rint(patch, p); laddr, p = rint(patch, p)
        cks = None
        if wi & 0x04:
            cks = int.from_bytes(patch[p:p + 4], 'big'); p += 4
        data = patch[p:p + ldata]; p += ldata
        inst = patch[p:p + linst]; p += linst
        addr = patch[p:p + laddr]; p += laddr
        tgt = bytearray()
        near = [0] * 4; nslot = 0; same = [0] * 768
        dp = ip = ap = 0
        sl = len(seg)
        while ip < len(inst):
            t1, s1, m1, t2, s2, m2 = TABLE[inst[ip]]; ip += 1
            for typ, size, mode in ((t1, s1, m1), (t2, s2, m2)):
                if not typ:
                    continue
                if size == 0:
                    size, ip = rint(inst, ip)
                if typ == 1:
                    tgt += data[dp:dp + size]; dp += size
                elif typ == 2:
                    tgt += data[dp:dp + 1] * size; dp += 1
                else:
                    here = sl + len(tgt)
                    if mode == 0:
                        a, ap = rint(addr, ap)
                    elif mode == 1:
                        v, ap = rint(addr, ap); a = here - v
                    elif mode < 6:
                        v, ap = rint(addr, ap); a = near[mode - 2] + v
                    else:
                        a = same[(mode - 6) * 256 + addr[ap]]; ap += 1
                    near[nslot] = a; nslot = (nslot + 1) % 4
                    same[a % 768] = a
                    if a + size <= sl:
                        tgt += seg[a:a + size]
                    else:
                        for k in range(size):
                            x = a + k
                            tgt.append(seg[x] if x < sl else tgt[x - sl])
        if len(tgt) != tlen:
            raise ValueError(f'window {win}: size mismatch')
        if cks is not None and (zlib.adler32(bytes(tgt)) & 0xFFFFFFFF) != cks:
            raise ValueError(f'window {win}: checksum mismatch (wrong source disc?)')
        out += tgt
        win += 1
    return bytes(out)


class Image:
    def __init__(self, data: bytes):
        self.d = data

    def user(self, lba):
        o = lba * RAW
        return self.d[o + 24:o + 24 + 2048]

    def payload(self, lba):  # 2336 bytes from the subheader on
        o = lba * RAW
        return self.d[o + 16:o + RAW]

    def read(self, lba, size):
        return b''.join(self.user(lba + i) for i in range((size + 2047) // 2048))[:size]

    def files(self, dirs=None):
        pvd = self.user(16)
        if pvd[1:6] != b'CD001':
            raise ValueError('no ISO9660 volume')
        out = {}
        root = pvd[156:190]
        self._walk(struct.unpack_from('<I', root, 2)[0], struct.unpack_from('<I', root, 10)[0], '', out, dirs)
        return out

    def records(self, lba, size):
        """(name, record bytes) of a directory, '.' and '..' included."""
        data = self.read(lba, size)
        out = []
        i = 0
        while i < len(data):
            ln = data[i]
            if ln == 0:
                i = (i // 2048 + 1) * 2048
                continue
            out.append((data[i + 33:i + 33 + data[i + 32]], data[i:i + ln]))
            i += ln
        return out

    def _walk(self, lba, size, prefix, out, dirs=None):
        if dirs is not None:
            dirs[prefix] = (lba, size)
        data = self.read(lba, size)
        i = 0
        while i < len(data):
            ln = data[i]
            if ln == 0:
                i = (i // 2048 + 1) * 2048
                continue
            rec = data[i:i + ln]; i += ln
            name = rec[33:33 + rec[32]]
            if name in (b'\x00', b'\x01'):
                continue
            name = name.decode('ascii', 'replace').split(';')[0]
            elba, esz = struct.unpack_from('<I', rec, 2)[0], struct.unpack_from('<I', rec, 10)[0]
            full = f'{prefix}/{name}' if prefix else name
            if rec[25] & 2:
                self._walk(elba, esz, full, out, dirs)
            else:
                out[full] = (elba, esz)


def delivered(payload: bytes) -> bytes:
    """What a drive hands the console from a Mode 2 payload: the subheader and
    the 2048-byte Form 1 user data, or the 2324-byte Form 2 area. EDC/ECC are
    the disc's own error codes and never reach the game."""
    return payload[:2056] if not payload[2] & 0x20 else payload[:2332]


def payloads_equal(a: Image, la: int, b: Image, lb: int) -> bool:
    oa, ob = la * RAW + 16, lb * RAW + 16
    pa, pb = a.d[oa:oa + 2336], b.d[ob:ob + 2336]
    return pa == pb or delivered(pa) == delivered(pb)


def build(stock_path: Path, patch_path: Path, disc: int, verbose=False):
    """Layer ops that turn the stock disc into the patched disc, sector for sector."""
    stock_bytes = stock_path.read_bytes()
    patched_bytes = vcdiff_decode(stock_bytes, patch_path.read_bytes())
    if len(stock_bytes) % RAW or len(patched_bytes) % RAW:
        raise ValueError('not a raw 2352-byte image')
    stock, patched = Image(stock_bytes), Image(patched_bytes)
    S, T = len(stock_bytes) // RAW, len(patched_bytes) // RAW
    if T < S:
        raise ValueError(f'patched disc is shorter than stock ({T} < {S} sectors)')
    # Where each patched file's sectors came from on the stock disc.
    fs, fp = stock.files(), patched.files()
    cand = [-1] * T
    for name, (pl, ps) in sorted(fp.items()):
        if name in fs:
            sl, ss = fs[name]
            for i in range(min((ps + 2047) // 2048, (ss + 2047) // 2048)):
                if pl + i < T:
                    cand[pl + i] = sl + i
    # Per target sector: ('id',) | ('copy', src) | ('data',)
    ops = []  # [kind, lba, count, src]
    shift = 0
    for t in range(T):
        src = None
        for c in (cand[t], t, t - shift):
            if 0 <= c < S and payloads_equal(stock, c, patched, t):
                src = c
                break
        if src is not None:
            shift = t - src
            if src == t:
                continue
            if ops and ops[-1][0] == 'copy' and ops[-1][1] + ops[-1][2] == t and \
                    ops[-1][3] + ops[-1][2] == src:
                ops[-1][2] += 1
            else:
                ops.append(['copy', t, 1, src])
        else:
            if ops and ops[-1][0] == 'data' and ops[-1][1] + ops[-1][2] == t:
                ops[-1][2] += 1
            else:
                ops.append(['data', t, 1, 0])
    head = 32 + 24 * len(ops)
    table, payload = bytearray(), bytearray()
    off = head
    copied = data_sectors = 0
    for kind, lba, count, src in ops:
        if kind == 'copy':
            table += struct.pack('<IIIIQ', lba, count, 0, src, 0)
            copied += count
        else:
            table += struct.pack('<IIIIQ', lba, count, 1, 0, off)
            for i in range(count):
                payload += patched.payload(lba + i)
            off += 2336 * count
            data_sectors += count
        if verbose:
            print(f'  {kind:4} lba {lba} x{count}' + (f' from {src}' if kind == 'copy' else ''))
    out = struct.pack('<4sIIIIIII', b'KGEL', 2, disc, S, T, len(ops), 0, 0) + table + payload
    assert len(out) == off
    stats = {'ops': len(ops), 'copied': copied, 'data': data_sectors, 'stock': S, 'target': T}
    return bytes(out), patched, stats


def apply_layer(stock_bytes: bytes, layer: bytes):
    """Sector source of every target LBA: (None, payload) or (src, None)."""
    magic, ver, _disc, S, T, n, _, _ = struct.unpack_from('<4sIIIIIII', layer, 0)
    if magic != b'KGEL' or ver != 2:
        raise ValueError('not a KGEL v2 layer')
    src = list(range(S)) + [None] * (T - S)
    data = {}
    p = 32
    for _ in range(n):
        lba, count, kind, s, off = struct.unpack_from('<IIIIQ', layer, p); p += 24
        for i in range(count):
            if kind == 0:
                src[lba + i] = s + i
            else:
                src[lba + i] = None
                data[lba + i] = layer[off + 2336 * i:off + 2336 * (i + 1)]
    return S, T, src, data


def verify(stock_bytes: bytes, patched: Image, layer: bytes) -> int:
    S, T, src, data = apply_layer(stock_bytes, layer)
    stock = Image(stock_bytes)
    bad = 0
    for t in range(T):
        want = patched.payload(t)
        got = data.get(t) if src[t] is None else stock.payload(src[t])
        if got != want and delivered(got) != delivered(want):
            if bad < 20:
                print(f'  sector {t} differs')
            bad += 1
    return bad


def write_image(stock_bytes: bytes, layer: bytes, out: Path):
    """Raw image of stock + layer (local diagnostics only)."""
    S, T, src, data = apply_layer(stock_bytes, layer)

    def bcd(v):
        return (v // 10) * 16 + v % 10
    with open(out, 'wb') as f:
        for t in range(T):
            m = t + 150
            hdr = b'\x00' + b'\xff' * 10 + b'\x00' + bytes([bcd(m // 4500), bcd(m // 75 % 60), bcd(m % 75), 2])
            body = data[t] if src[t] is None else stock_bytes[src[t] * RAW + 16:src[t] * RAW + RAW]
            f.write(hdr + body)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('stock_bin', type=Path)
    ap.add_argument('xdelta', type=Path)
    ap.add_argument('--disc', type=int, required=True)
    ap.add_argument('--out', type=Path)
    ap.add_argument('--image', type=Path, help='also write stock + layer as a raw image (diagnostics)')
    ap.add_argument('-v', '--verbose', action='store_true')
    ap.add_argument('--verify', action='store_true',
                    help='rebuild every patched sector from stock + layer and compare')
    a = ap.parse_args()
    data, patched, st = build(a.stock_bin, a.xdelta, a.disc, a.verbose)
    stock_bytes = a.stock_bin.read_bytes()
    if a.verify:
        bad = verify(stock_bytes, patched, data)
        print(f'verify: {"OK" if not bad else f"{bad} mismatches"}')
        if bad:
            return 1
    print(f'disc {a.disc}: {st["stock"]} -> {st["target"]} sectors, {st["ops"]} ops, '
          f'{st["copied"]} moved, {st["data"]} new/changed; '
          f'layer {len(data)} bytes sha256 {hashlib.sha256(data).hexdigest()}')
    if a.out:
        a.out.write_bytes(data)
    if a.image:
        write_image(stock_bytes, data, a.image)
    return 0


if __name__ == '__main__':
    sys.exit(main())

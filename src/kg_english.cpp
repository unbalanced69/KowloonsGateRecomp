/*
 * Kowloon's Gate English translation (package kg.english).
 *
 * The translation is Hilltop Works' English patch (V1.1): four VCDIFF
 * (.xdelta) patches, one per disc. The player supplies the patch folder; this
 * code never ships any of it, nor any game data.
 *
 * Preparer "kg.english.prepare" (runs in the launcher when the feature is
 * on): for each disc it decodes the player's .xdelta against the player's own
 * stock disc image in memory (every VCDIFF window is checked against its
 * Adler-32, so a wrong source disc is refused) and writes a compact "layer"
 * to the user cache that reproduces the patched disc sector for sector:
 *
 *   - the translation depends on the patched disc's exact layout (every file
 *     after the first archive it grows moves), not only on file contents, so
 *     the layer keeps that layout rather than rearranging files;
 *   - a patched sector the drive would deliver exactly as a stock sector (a
 *     moved, unchanged file) is a remap of that stock sector: never stored;
 *   - every other sector (the executable, grown archives, indexes, the added
 *     XTRA/CODE.DAT, directories) is stored as its 2336-byte Mode 2 payload;
 *   - sectors past the end of the stock disc continue it in order.
 *
 * Sectors compare by what the drive delivers (subheader plus Form 1 user data
 * or the Form 2 area): EDC/ECC never reach the game, and the stock sector's
 * own codes are the correct ones for its content.
 *
 * The layer is byte-identical to tools/english/kg_english_layer.py (the
 * reference, which rebuilds every patched sector from stock + layer and
 * compares); the package manifest pins each layer's size and SHA-256.
 *
 * Plugin "kg.english" (activation): mounts each disc's layer on that disc of
 * the set (psx_mod_remap_disc_sectors_on, psx_mod_replace_disc_sectors_on,
 * psx_mod_append_disc_extent_on), so the right layer follows every disc
 * change. The BIOS loads the changed executable from the layer; the runtime
 * runs its changed pages from the loaded bytes (text source guard).
 *
 * Layer format "KGEL" v2, little endian:
 *   0  "KGEL"  4 u32 version=2  8 u32 disc  12 u32 stock_sectors
 *   16 u32 target_sectors  20 u32 n_ops  24 u32 0  28 u32 0
 *   n_ops x {u32 lba, u32 count, u32 kind, u32 src_lba, u64 offset}, ascending:
 *     kind 0: lba.. serve stock sectors src_lba..
 *     kind 1: lba.. serve the 2336-byte payloads at offset
 *   Sectors no op covers are the stock sector at the same LBA.
 */
#include "mod_packages.h"
#include "mod_plugins.h"

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

extern "C" const char* cdrom_disc_roster_path(int index_1based);
extern "C" int cdrom_disc_roster_count(void);
extern "C" uint32_t mod_runtime_disc_extent_start(void);
extern "C" int mod_runtime_read_disc_extent(uint32_t lba, int raw, uint8_t* bytes, uint32_t size);
extern "C" uint32_t mod_runtime_disc_source_lba(uint32_t lba);

namespace fs = std::filesystem;

namespace {

constexpr int kDiscs = 4;
constexpr uint32_t kRaw = 2352;
constexpr uint32_t kPayload = 2336;
constexpr const char* kPlugin = "kg.english";
constexpr const char* kPreparer = "kg.english.prepare";
constexpr const char* kPatchInput = "patch";

using Bytes = std::vector<uint8_t>;

[[noreturn]] void fail(const std::string& m) { throw std::runtime_error(m); }

fs::path path_from_utf8(const std::string& s) {
    return fs::path(std::u8string(s.begin(), s.end()));
}

std::string utf8(const fs::path& p) {
    const auto s = p.u8string();
    return std::string(s.begin(), s.end());
}

Bytes read_file(const fs::path& p) {
    std::ifstream f(p, std::ios::binary);
    if (!f) fail("cannot open " + utf8(p));
    f.seekg(0, std::ios::end);
    const auto n = static_cast<size_t>(f.tellg());
    f.seekg(0);
    Bytes b(n);
    if (n && !f.read(reinterpret_cast<char*>(b.data()), static_cast<std::streamsize>(n)))
        fail("cannot read " + utf8(p));
    return b;
}

uint32_t le32(const uint8_t* p) {
    return uint32_t(p[0]) | uint32_t(p[1]) << 8 | uint32_t(p[2]) << 16 | uint32_t(p[3]) << 24;
}
void append32(Bytes& b, uint32_t v) { for (int i = 0; i < 4; ++i) b.push_back(uint8_t(v >> (8 * i))); }
void append64(Bytes& b, uint64_t v) { for (int i = 0; i < 8; ++i) b.push_back(uint8_t(v >> (8 * i))); }

/* ---- VCDIFF (RFC 3284), as xdelta3 writes it --------------------------- */

struct Inst { uint8_t type, size, mode; };
struct Code { Inst a, b; };

std::array<Code, 256> code_table() {
    enum { NOOP, ADD, RUN, COPY };
    std::array<Code, 256> t{};
    size_t i = 0;
    t[i++] = {{RUN, 0, 0}, {NOOP, 0, 0}};
    for (int s = 0; s < 18; ++s) t[i++] = {{ADD, uint8_t(s), 0}, {NOOP, 0, 0}};
    for (int m = 0; m < 9; ++m) {
        t[i++] = {{COPY, 0, uint8_t(m)}, {NOOP, 0, 0}};
        for (int s = 4; s < 19; ++s) t[i++] = {{COPY, uint8_t(s), uint8_t(m)}, {NOOP, 0, 0}};
    }
    for (int m = 0; m < 6; ++m)
        for (int a = 1; a < 5; ++a)
            for (int c = 4; c < 7; ++c)
                t[i++] = {{ADD, uint8_t(a), 0}, {COPY, uint8_t(c), uint8_t(m)}};
    for (int m = 6; m < 9; ++m)
        for (int a = 1; a < 5; ++a) t[i++] = {{ADD, uint8_t(a), 0}, {COPY, 4, uint8_t(m)}};
    for (int m = 0; m < 9; ++m) t[i++] = {{COPY, 4, uint8_t(m)}, {ADD, 1, 0}};
    if (i != 256) fail("VCDIFF code table");
    return t;
}

struct Cursor {
    const uint8_t* p; const uint8_t* end;
    uint8_t byte() { if (p >= end) fail("truncated patch"); return *p++; }
    uint64_t integer() {
        uint64_t v = 0;
        for (int n = 0; n < 10; ++n) {
            const uint8_t c = byte();
            v = (v << 7) | (c & 0x7Fu);
            if (!(c & 0x80u)) return v;
        }
        fail("bad integer in patch");
    }
    const uint8_t* take(uint64_t n) {
        if (uint64_t(end - p) < n) fail("truncated patch");
        const uint8_t* r = p; p += n; return r;
    }
};

uint32_t adler32(const uint8_t* d, size_t n) {
    uint32_t a = 1, b = 0;
    while (n) {
        const size_t k = std::min<size_t>(n, 5552);
        for (size_t i = 0; i < k; ++i) { a += d[i]; b += a; }
        a %= 65521; b %= 65521; d += k; n -= k;
    }
    return (b << 16) | a;
}

Bytes vcdiff_decode(const Bytes& src, const Bytes& patch, const PSXRecompV4::ModPrepareProgress& progress,
                    float base, float span) {
    static const auto table = code_table();
    Cursor c{patch.data(), patch.data() + patch.size()};
    if (patch.size() < 5 || patch[0] != 0xD6 || patch[1] != 0xC3 || patch[2] != 0xC4)
        fail("not a VCDIFF (.xdelta) patch");
    c.p += 4;
    const uint8_t hdr = c.byte();
    if (hdr & 0x03) fail("unsupported VCDIFF features (secondary compression / code table)");
    if (hdr & 0x04) c.take(c.integer());
    Bytes out;
    out.reserve(src.size() + src.size() / 16);
    int window = 0;
    while (c.p < c.end) {
        const uint8_t wi = c.byte();
        const uint8_t* seg = nullptr;
        uint64_t sl = 0;
        if (wi & 0x03) {
            if (!(wi & 0x01)) fail("unsupported VCDIFF target-window copy");
            sl = c.integer();
            const uint64_t sp = c.integer();
            if (sp > src.size() || sl > src.size() - sp) fail("patch reads past the end of the disc");
            seg = src.data() + sp;
        }
        c.integer();  // delta length
        const uint64_t tlen = c.integer();
        if (c.byte() != 0) fail("unsupported compressed VCDIFF sections");
        const uint64_t ldata = c.integer(), linst = c.integer(), laddr = c.integer();
        bool has_cks = (wi & 0x04) != 0;
        uint32_t cks = 0;
        if (has_cks) { const uint8_t* k = c.take(4); cks = uint32_t(k[0]) << 24 | uint32_t(k[1]) << 16 | uint32_t(k[2]) << 8 | k[3]; }
        Cursor data{c.take(ldata), nullptr}; data.end = data.p + ldata;
        Cursor inst{c.take(linst), nullptr}; inst.end = inst.p + linst;
        Cursor addr{c.take(laddr), nullptr}; addr.end = addr.p + laddr;
        const size_t t0 = out.size();
        uint64_t near_[4] = {0, 0, 0, 0}; int nslot = 0;
        std::vector<uint64_t> same(768, 0);
        auto run = [&](const Inst& in) {
            if (!in.type) return;
            uint64_t size = in.size ? in.size : inst.integer();
            if (in.type == 1) {
                const uint8_t* d = data.take(size);
                out.insert(out.end(), d, d + size);
            } else if (in.type == 2) {
                const uint8_t v = data.byte();
                out.insert(out.end(), size, v);
            } else {
                const uint64_t here = sl + (out.size() - t0);
                uint64_t a;
                if (in.mode == 0) a = addr.integer();
                else if (in.mode == 1) a = here - addr.integer();
                else if (in.mode < 6) a = near_[in.mode - 2] + addr.integer();
                else a = same[(in.mode - 6) * 256 + addr.byte()];
                near_[nslot] = a; nslot = (nslot + 1) % 4;
                same[a % 768] = a;
                if (a >= here) fail("bad VCDIFF copy address");
                if (a + size <= sl) {
                    out.insert(out.end(), seg + a, seg + a + size);
                } else {
                    for (uint64_t k = 0; k < size; ++k) {
                        const uint64_t x = a + k;
                        out.push_back(x < sl ? seg[x] : out[t0 + (x - sl)]);
                    }
                }
            }
        };
        while (inst.p < inst.end) {
            const Code& code = table[inst.byte()];
            run(code.a);
            run(code.b);
        }
        if (out.size() - t0 != tlen) fail("VCDIFF window size mismatch");
        if (has_cks && adler32(out.data() + t0, tlen) != cks)
            fail("the English patch does not match this disc image (checksum mismatch)");
        ++window;
        if (progress && (window & 7) == 0 &&
            !progress(base + span * float(c.p - patch.data()) / float(patch.size()), "Applying the English patch"))
            fail("canceled");
    }
    return out;
}

/* ---- ISO 9660 over a raw Mode 2 image ------------------------------------ */

struct Image {
    const Bytes& d;
    explicit Image(const Bytes& b) : d(b) {}
    const uint8_t* user(uint32_t lba) const {
        const uint64_t o = uint64_t(lba) * kRaw;
        if (o + kRaw > d.size()) fail("sector beyond the end of the image");
        return d.data() + o + 24;
    }
    const uint8_t* payload(uint32_t lba) const { return user(lba) - 8; }
    Bytes read(uint32_t lba, uint32_t size) const {
        Bytes b;
        b.reserve(size);
        for (uint32_t i = 0; i < (size + 2047) / 2048; ++i) {
            const uint8_t* u = user(lba + i);
            b.insert(b.end(), u, u + std::min<uint32_t>(2048, size - i * 2048));
        }
        return b;
    }
    struct Rec { std::string name; Bytes rec; };
    std::vector<Rec> records(uint32_t lba, uint32_t size) const {
        const Bytes data = read(lba, size);
        std::vector<Rec> out;
        size_t i = 0;
        while (i < data.size()) {
            const uint8_t ln = data[i];
            if (!ln) { i = (i / 2048 + 1) * 2048; continue; }
            if (i + ln > data.size() || ln < 34 || 33u + data[i + 32] > ln) fail("bad directory record");
            out.push_back({std::string(reinterpret_cast<const char*>(&data[i + 33]), data[i + 32]),
                           Bytes(data.begin() + long(i), data.begin() + long(i + ln))});
            i += ln;
        }
        return out;
    }
    using Files = std::map<std::string, std::pair<uint32_t, uint32_t>>;
    void walk(uint32_t lba, uint32_t size, const std::string& prefix, Files& files, Files& dirs) const {
        dirs[prefix] = {lba, size};
        for (const auto& r : records(lba, size)) {
            if (r.name.size() == 1 && (r.name[0] == 0 || r.name[0] == 1)) continue;
            const std::string name = r.name.substr(0, r.name.find(';'));
            const std::string full = prefix.empty() ? name : prefix + "/" + name;
            const uint32_t elba = le32(&r.rec[2]), esz = le32(&r.rec[10]);
            if (r.rec[25] & 2) walk(elba, esz, full, files, dirs);
            else files[full] = {elba, esz};
        }
    }
    void files(Files& files, Files& dirs) const {
        const uint8_t* pvd = user(16);
        if (pvd[0] != 1 || std::memcmp(pvd + 1, "CD001", 5)) fail("no ISO 9660 volume");
        walk(le32(pvd + 156 + 2), le32(pvd + 156 + 10), "", files, dirs);
    }
};

/* What a drive delivers from a Mode 2 payload: the subheader and the Form 1
 * user data, or the Form 2 area. */
size_t delivered(const uint8_t* payload) { return (payload[2] & 0x20) ? 2332 : 2056; }

bool same_sector(const Image& a, uint32_t la, const Image& b, uint32_t lb) {
    const uint8_t* pa = a.payload(la);
    const uint8_t* pb = b.payload(lb);
    if (!std::memcmp(pa, pb, kPayload)) return true;
    const size_t n = delivered(pa);
    return n == delivered(pb) && !std::memcmp(pa, pb, n);
}

Bytes build_layer(const Bytes& stock_bytes, const Bytes& patched_bytes, int disc) {
    if (stock_bytes.size() % kRaw || patched_bytes.size() % kRaw) fail("not a raw 2352-byte image");
    const Image stock(stock_bytes), patched(patched_bytes);
    const uint32_t S = uint32_t(stock_bytes.size() / kRaw), T = uint32_t(patched_bytes.size() / kRaw);
    if (T < S) fail("the patched disc is shorter than the stock disc");
    Image::Files fs, sdirs, fp, pdirs;
    stock.files(fs, sdirs);
    patched.files(fp, pdirs);
    // Where each patched file's sectors came from on the stock disc.
    std::vector<int64_t> cand(T, -1);
    for (const auto& f : fp) {
        const auto st = fs.find(f.first);
        if (st == fs.end()) continue;
        const uint32_t pl = f.second.first, pn = (f.second.second + 2047) / 2048;
        const uint32_t sl = st->second.first, sn = (st->second.second + 2047) / 2048;
        for (uint32_t i = 0; i < std::min(pn, sn); ++i)
            if (uint64_t(pl) + i < T) cand[pl + i] = int64_t(sl) + i;
    }
    struct Op { uint32_t kind, lba, count, src; };
    std::vector<Op> ops;
    int64_t shift = 0;
    for (uint32_t t = 0; t < T; ++t) {
        int64_t src = -1;
        for (const int64_t c : {cand[t], int64_t(t), int64_t(t) - shift})
            if (c >= 0 && c < S && same_sector(stock, uint32_t(c), patched, t)) { src = c; break; }
        if (src >= 0) {
            shift = int64_t(t) - src;
            if (src == t) continue;
            if (!ops.empty() && ops.back().kind == 0 && ops.back().lba + ops.back().count == t &&
                int64_t(ops.back().src) + ops.back().count == src)
                ++ops.back().count;
            else
                ops.push_back({0, t, 1, uint32_t(src)});
        } else if (!ops.empty() && ops.back().kind == 1 && ops.back().lba + ops.back().count == t) {
            ++ops.back().count;
        } else {
            ops.push_back({1, t, 1, 0});
        }
    }
    uint64_t off = 32 + 24 * uint64_t(ops.size());
    Bytes out;
    out.insert(out.end(), {'K', 'G', 'E', 'L'});
    append32(out, 2); append32(out, uint32_t(disc)); append32(out, S); append32(out, T);
    append32(out, uint32_t(ops.size())); append32(out, 0); append32(out, 0);
    for (const auto& op : ops) {
        append32(out, op.lba); append32(out, op.count); append32(out, op.kind);
        append32(out, op.src); append64(out, op.kind ? off : 0);
        if (op.kind) off += uint64_t(kPayload) * op.count;
    }
    out.reserve(size_t(off));
    for (const auto& op : ops)
        if (op.kind)
            for (uint32_t i = 0; i < op.count; ++i)
                out.insert(out.end(), patched.payload(op.lba + i), patched.payload(op.lba + i) + kPayload);
    if (out.size() != off) fail("layer size mismatch");
    return out;
}

/* ---- the player's discs ----------------------------------------------------- */

/* Data track of a single-track MODE2/2352 cue sheet. */
fs::path cue_data_track(const fs::path& cue) {
    std::ifstream f(cue);
    if (!f) fail("cannot open " + utf8(cue));
    std::string line, file;
    bool data = false;
    while (std::getline(f, line)) {
        const auto q1 = line.find('"');
        if (line.find("FILE") != std::string::npos && q1 != std::string::npos) {
            const auto q2 = line.find('"', q1 + 1);
            if (q2 != std::string::npos && file.empty()) file = line.substr(q1 + 1, q2 - q1 - 1);
        }
        if (line.find("TRACK") != std::string::npos && line.find("MODE2/2352") != std::string::npos) data = true;
    }
    if (file.empty() || !data) fail(utf8(cue) + ": expected a MODE2/2352 data track");
    fs::path bin = path_from_utf8(file);
    if (bin.is_relative()) bin = cue.parent_path() / bin;
    return bin;
}

fs::path stock_disc(const PSXRecompV4::ModPrepareContext& ctx, int disc) {
    if (cdrom_disc_roster_count() == kDiscs) {
        if (const char* p = cdrom_disc_roster_path(disc); p && *p) return path_from_utf8(p);
    }
    // Launcher before the roster is mounted: the set game.toml names.
    std::ifstream f(ctx.application_dir / "game.toml");
    std::string line;
    int seen = 0;
    while (std::getline(f, line)) {
        const auto q1 = line.find('"');
        if (line.find(".cue\"") == std::string::npos || q1 == std::string::npos) continue;
        if (line.find("discs") != std::string::npos || line.find('=') != std::string::npos) continue;
        if (++seen == disc) {
            const auto q2 = line.find('"', q1 + 1);
            fs::path p = path_from_utf8(line.substr(q1 + 1, q2 - q1 - 1));
            return p.is_relative() ? ctx.application_dir / p : p;
        }
    }
    if (disc == 1 && !ctx.disc_path.empty()) return ctx.disc_path;
    fail("cannot find disc " + std::to_string(disc) + " of the set (run scripts\\setup.ps1 with all four discs)");
}

fs::path patch_file(const PSXRecompV4::ModPrepareContext& ctx, int disc) {
    const auto it = ctx.inputs.find(kPatchInput);
    if (it == ctx.inputs.end() || it->second.empty())
        fail("choose the folder with the English patch (KowloonsGateEnDisc1..4.xdelta)");
    const fs::path p = it->second / ("KowloonsGateEnDisc" + std::to_string(disc) + ".xdelta");
    if (!fs::exists(p)) fail(utf8(p) + " not found");
    return p;
}

const PSXRecompV4::ModResource* layer_resource(const PSXRecompV4::ModPackage& pkg, int disc) {
    const std::string id = "disc" + std::to_string(disc);
    for (const auto& r : pkg.resources) if (r.id == id) return &r;
    return nullptr;
}

fs::path cache_path(const PSXRecompV4::ModPrepareContext& ctx, int disc) {
    const auto* r = layer_resource(ctx.package, disc);
    const std::string tag = r && r->sha256.size() >= 16 ? r->sha256.substr(0, 16) : "unpinned";
    return ctx.cache_root / "kowloons-gate-english" /
           ("disc" + std::to_string(disc) + "-" + tag + ".kgel");
}

bool cached(const PSXRecompV4::ModPrepareContext& ctx, int disc) {
    const auto* r = layer_resource(ctx.package, disc);
    std::error_code ec;
    const fs::path p = cache_path(ctx, disc);
    return r && fs::is_regular_file(p, ec) && fs::file_size(p, ec) == r->size;
}

bool probe(const PSXRecompV4::ModPrepareContext& ctx, std::map<std::string, fs::path>& out, std::string&) {
    for (int d = 1; d <= kDiscs; ++d) if (!cached(ctx, d)) return false;
    for (int d = 1; d <= kDiscs; ++d) out["disc" + std::to_string(d)] = cache_path(ctx, d);
    return true;
}

bool prepare(const PSXRecompV4::ModPrepareContext& ctx, std::map<std::string, fs::path>& out, std::string& error) {
    try {
        for (int d = 1; d <= kDiscs; ++d) {
            const fs::path dst = cache_path(ctx, d);
            if (!cached(ctx, d)) {
                const float base = float(d - 1) / kDiscs, span = 1.0f / kDiscs;
                if (ctx.progress && !ctx.progress(base, "Reading disc " + std::to_string(d)))
                    fail("canceled");
                const Bytes stock = read_file(cue_data_track(stock_disc(ctx, d)));
                if (stock.size() % kRaw) fail("disc " + std::to_string(d) + " is not a raw 2352-byte image");
                const Bytes patched = vcdiff_decode(stock, read_file(patch_file(ctx, d)), ctx.progress, base, span * 0.8f);
                const Bytes layer = build_layer(stock, patched, d);
                fs::create_directories(dst.parent_path());
                const fs::path tmp = dst.string() + ".part";
                {
                    std::ofstream f(tmp, std::ios::binary | std::ios::trunc);
                    if (!f.write(reinterpret_cast<const char*>(layer.data()), std::streamsize(layer.size())))
                        fail("cannot write " + utf8(tmp));
                }
                fs::rename(tmp, dst);
            }
            out["disc" + std::to_string(d)] = dst;
        }
        if (ctx.progress) ctx.progress(1.0f, "English patch ready");
        return true;
    } catch (const std::exception& e) {
        error = std::string("Kowloon's Gate English: ") + e.what();
        return false;
    }
}

/* ---- activation ---------------------------------------------------------------- */

int s_mounted_layers;  // debug: layers mounted by the last activation

/* One layer op on disc d, split where it crosses the end of the stock image
 * (in place before it, appended from it on). */
bool mount_op(int d, const std::string& id, uint32_t stock, uint32_t kind, uint32_t lba,
              uint32_t count, uint32_t src, uint64_t off, std::string& why) {
    while (count) {
        const uint32_t n = lba < stock ? std::min(count, stock - lba) : count;
        bool ok;
        if (kind == 0) {
            ok = psx_mod_remap_disc_sectors_on(d, lba, src, n) != 0;
        } else if (lba < stock) {
            ok = psx_mod_replace_disc_sectors_on(d, id.c_str(), off, lba, n) != 0;
        } else {
            uint32_t got = 0;
            // The patched directories name these exact LBAs.
            ok = psx_mod_append_disc_extent_on(d, id.c_str(), off, n, &got) && got == lba;
        }
        if (!ok) {
            why = (kind ? "cannot place sectors " : "cannot move sectors ") + std::to_string(lba) +
                  "+" + std::to_string(n) + " on disc " + std::to_string(d);
            return false;
        }
        lba += n; src += n; off += uint64_t(kPayload) * n; count -= n;
    }
    return true;
}

void activate(void) {
    s_mounted_layers = 0;
    const int roster = psx_mod_disc_roster_count();
    if (roster != kDiscs) {
        psx_mod_fail_activation("the English patch needs the four-disc set (run scripts\\setup.ps1 with all four discs)");
        return;
    }
    for (int d = 1; d <= kDiscs; ++d) {
        const std::string id = "disc" + std::to_string(d);
        const uint8_t* bytes = nullptr;
        uint64_t size = 0;
        if (!psx_mod_current_resource_bytes(id.c_str(), &bytes, &size) || size < 32 ||
            std::memcmp(bytes, "KGEL", 4) || le32(bytes + 4) != 2 || int(le32(bytes + 8)) != d) {
            psx_mod_fail_activation(("English layer for disc " + std::to_string(d) + " is missing or invalid").c_str());
            return;
        }
        const uint32_t stock = le32(bytes + 12), nops = le32(bytes + 20);
        if (32 + 24 * uint64_t(nops) > size) { psx_mod_fail_activation("English layer table is truncated"); return; }
        const uint8_t* t = bytes + 32;
        std::string why;
        for (uint32_t i = 0; i < nops; ++i, t += 24) {
            const uint64_t off = uint64_t(le32(t + 16)) | uint64_t(le32(t + 20)) << 32;
            if (!mount_op(d, id, stock, le32(t + 8), le32(t), le32(t + 4), le32(t + 12), off, why)) {
                psx_mod_fail_activation(why.c_str());
                return;
            }
        }
        ++s_mounted_layers;
    }
}

/* "kg_english" reports the mounted layers; "kg_english <lba>" also reports
 * how the mounted disc serves that sector: from the layer ("served", with its
 * header and a hash of its user data) or from stock sector "src". */
int command(const char* args, char* reply, int cap) {
    const uint32_t start = mod_runtime_disc_extent_start();
    if (!args || !*args)
        return std::snprintf(reply, size_t(cap),
                             "{\"layers\":%d,\"mounted_disc\":%d,\"extent_start\":%u}",
                             s_mounted_layers, psx_mod_mounted_disc(), start);
    const uint32_t lba = uint32_t(std::strtoul(args, nullptr, 10));
    uint8_t raw[2352] = {};
    const int served = mod_runtime_read_disc_extent(lba, 1, raw, sizeof raw);
    uint32_t sum = 0;
    for (int i = 24; i < 24 + 2048; ++i) sum = sum * 31u + raw[i];
    return std::snprintf(reply, size_t(cap),
        "{\"lba\":%u,\"served\":%d,\"src\":%u,\"mounted_disc\":%d,\"extent_start\":%u,"
        "\"header\":\"%02X%02X%02X%02X\",\"subheader\":\"%02X%02X%02X%02X\",\"user_hash\":%u}",
        lba, served, served ? lba : mod_runtime_disc_source_lba(lba), psx_mod_mounted_disc(), start, raw[12], raw[13], raw[14], raw[15],
        raw[16], raw[17], raw[18], raw[19], sum);
}

} // namespace

PSX_MOD_CONSTRUCTOR(kg_register_english) {
    (void)psx_mod_register_activation_plugin(kPlugin, activate);
    (void)psx_mod_register_command("kg_english", command);
    (void)PSXRecompV4::mod_register_media_preparer(kPreparer, prepare, probe);
}

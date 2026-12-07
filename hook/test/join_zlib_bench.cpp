// join_zlib_bench.cpp - offline measurement for the multiplayer join freeze (docs\join_freeze.md).
// A join sends the joining client the whole store in ONE update: radiant:start_streaming -> Store::AddStreamer marks
// every object for the new streamer, the next Streamer::Flush 0x519070 encodes them all and Push 0x6A0D20 frames them
// into 16 MB SendQueue buffers; then SendQueue::Flush 0x69E900 deflates each buffer (DeflateBuffer 0x69E210:
// deflate(Z_SYNC_FLUSH) on the connection's one z_stream, level 9) and hands it to the transport - all on the
// simulation thread. The engine's "took N ms to flush streamer" covers only the encode, not this deflate.
//
// Payload: a real save's server_state.bin (the objects a join sends; save mode instead of streaming mode, so DataStores
// are whole LuaObject trees, not the remote VCDIFF form), framed as the streamer frames them (u32 length +
// Update{1: type 4, 104: UpdateObject{1: Object}}), after the save's own AllocObjects Update, cut into buffers the way
// Push does (a new buffer when the back one has less than size + 8 bytes free).
// With the ENGINE's own zlib 1.2.8 (a COPY of stonehearthd.dll mapped with DONT_RESOLVE_DLL_REFERENCES: no DllMain, no
// imports; zlib gets our allocator):
//  1. deflate time and bytes per level 1..9 for the join burst (2 rounds, the faster one counts); then levels 9/6/4/1 for
//     the DataStore half and the rest on their own;
//  2. join-only level: one stream starts at 9 (steady updates from a net_probe capture), switches to L for the burst
//     with the engine's own (unreferenced) deflateParams 0x112A0F0, back to 9 for more steady updates; the client's
//     inflate (inflate(Z_SYNC_FLUSH), as RecvQueue) must give back every buffer / update byte for byte; and whether the
//     compressed steady stream after the burst is the same bytes as an all-9 stream's.
// Usage: join_zlib_bench.exe <server_state.bin> <stonehearthd.dll copy> [net_frames.bin]   exit 0 = all checks passed
#define NOMINMAX
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <vector>
#include <algorithm>

static int g_fail = 0; static long long g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { if (g_fail < 10) { printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } g_fail++; } } while (0)

struct ZStream {                       // zlib 1.2.8 z_stream, Windows x64
    const uint8_t* next_in; uint32_t avail_in; uint32_t total_in;
    uint8_t* next_out; uint32_t avail_out; uint32_t total_out;
    const char* msg; void* state; void* (*zalloc)(void*, unsigned, unsigned); void (*zfree)(void*, void*); void* opaque;
    int32_t data_type; uint32_t adler; uint32_t reserved; uint32_t pad;
};
static_assert(sizeof(ZStream) == 0x58, "z_stream");
typedef int (*deflateInit2_t)(ZStream*, int, int, int, int, int, const char*, int);
typedef int (*deflate_t)(ZStream*, int);
typedef int (*deflateParams_t)(ZStream*, int, int);
typedef int (*inflateInit2_t)(ZStream*, int, const char*, int);
typedef int (*inflate_t)(ZStream*, int);
static void* za(void*, unsigned n, unsigned s) { return calloc(n, s); }
static void zf(void*, void* p) { free(p); }

static deflateInit2_t dInit; static deflate_t dDef; static deflateParams_t dParams; static inflateInit2_t iInit; static inflate_t iInf;
static LARGE_INTEGER g_qpf;
static double now_ms() { LARGE_INTEGER t; QueryPerformanceCounter(&t); return t.QuadPart * 1000.0 / g_qpf.QuadPart; }

static const uint32_t kBuf = 0x1000000, kOut = 0x1001406;   // SendQueue::Buffer raw area / compressed area (net_stream_re_notes 1.2)

static std::vector<uint8_t> read_file(const char* p) {
    std::vector<uint8_t> v;
    if (FILE* f = fopen(p, "rb")) { _fseeki64(f, 0, SEEK_END); v.resize((size_t)_ftelli64(f)); _fseeki64(f, 0, SEEK_SET); if (fread(v.data(), 1, v.size(), f) != v.size()) v.clear(); fclose(f); }
    return v;
}
static void put_varint(std::vector<uint8_t>& o, uint64_t v) { while (v >= 0x80) { o.push_back((uint8_t)(v | 0x80)); v >>= 7; } o.push_back((uint8_t)v); }
static size_t varint_len(uint64_t v) { size_t n = 1; while (v >= 0x80) { v >>= 7; n++; } return n; }

// Push 0x6A0D20: requiredSize = message size + 8; a new buffer when the back one has less free
struct Buffers {
    std::vector<std::vector<uint8_t>> b;
    void push_frame(const uint8_t* msg, size_t n, const uint8_t* prefix, size_t pn) {
        const size_t total = pn + n;
        if (b.empty() || kBuf - b.back().size() < total + 8) { b.emplace_back(); b.back().reserve(kBuf); }
        auto& bb = b.back();
        const uint32_t len = (uint32_t)total;
        bb.insert(bb.end(), (const uint8_t*)&len, (const uint8_t*)&len + 4);
        bb.insert(bb.end(), prefix, prefix + pn);
        bb.insert(bb.end(), msg, msg + n);
    }
};

// one deflate(Z_SYNC_FLUSH) of `in` into a fresh compressed area, as DeflateBuffer does; returns the compressed bytes
static std::vector<uint8_t> deflate_one(ZStream& z, const uint8_t* in, size_t n, uint32_t outCap) {
    std::vector<uint8_t> o(outCap);
    z.next_in = in; z.avail_in = (uint32_t)n; z.next_out = o.data(); z.avail_out = outCap;
    const int r = dDef(&z, 2);
    CHECK(r == 0 && z.avail_in == 0 && z.avail_out > 0, "deflate: r %d, avail_in %u, avail_out %u", r, z.avail_in, z.avail_out);
    o.resize(outCap - z.avail_out);
    return o;
}

// the client side: inflate(Z_SYNC_FLUSH) chunk by chunk; true when every chunk gives back its original bytes
struct Client {
    ZStream z; std::vector<uint8_t> ob;
    Client() : ob(kBuf + 65536) { memset(&z, 0, sizeof(z)); z.zalloc = za; z.zfree = zf; CHECK(iInit(&z, 15, "1.2.8", (int)sizeof(ZStream)) == 0, "inflateInit2_"); }
    bool take(const std::vector<uint8_t>& c, const uint8_t* orig, size_t n) {
        z.next_in = c.data(); z.avail_in = (uint32_t)c.size(); z.next_out = ob.data(); z.avail_out = (uint32_t)ob.size();
        const int r = iInf(&z, 2);
        const size_t got = ob.size() - z.avail_out;
        CHECK(r == 0 || r == -5, "inflate result %d", r);
        return z.avail_in == 0 && got == n && memcmp(ob.data(), orig, n) == 0;
    }
};

int main(int argc, char** argv) {
    if (argc < 3) { printf("usage: join_zlib_bench.exe <server_state.bin> <stonehearthd.dll copy> [net_frames.bin]\n"); return 2; }
    QueryPerformanceFrequency(&g_qpf);
    wchar_t wdll[MAX_PATH]; MultiByteToWideChar(CP_ACP, 0, argv[2], -1, wdll, MAX_PATH);
    HMODULE h = LoadLibraryExW(wdll, nullptr, DONT_RESOLVE_DLL_REFERENCES);
    if (!h) { printf("cannot map the engine DLL copy (%lu)\n", GetLastError()); return 2; }
    uint8_t* base = (uint8_t*)h;
    dInit = (deflateInit2_t)(base + 0x1129D80); dDef = (deflate_t)(base + 0x1128D50); dParams = (deflateParams_t)(base + 0x112A0F0);
    iInit = (inflateInit2_t)(base + 0x112D800); iInf = (inflate_t)(base + 0x112B660);
    // deflateParams 0x112A0F0 (unreferenced in the engine): its first bytes must be the zlib 1.2.8 shape the decompile
    // shows (the hook would check the same bytes); just make sure it is code that starts with the null checks
    printf("deflateParams 0x112A0F0 first bytes: %02X %02X %02X %02X %02X %02X\n", base[0x112A0F0], base[0x112A0F1], base[0x112A0F2], base[0x112A0F3], base[0x112A0F4], base[0x112A0F5]);

    // ---- the join payload from the save
    std::vector<uint8_t> ss = read_file(argv[1]);
    size_t p = 0;
    auto rd32 = [&](uint32_t& v) { if (p + 4 > ss.size()) return false; memcpy(&v, &ss[p], 4); p += 4; return true; };
    uint32_t hdr = 0, allocN = 0, count = 0;
    if (!rd32(hdr) || (p += hdr) > ss.size() || !rd32(allocN) || p + allocN > ss.size()) { printf("bad save header\n"); return 2; }
    const size_t allocAt = p; p += allocN;
    if (!rd32(count)) { printf("bad save count\n"); return 2; }
    Buffers join, joinDs, joinRest;                                          // all; DataStore Lua data only; the rest
    join.push_frame(&ss[allocAt], allocN, nullptr, 0);                       // AllocObjects (Update type 6), as the save holds it
    joinRest.push_frame(&ss[allocAt], allocN, nullptr, 0);
    size_t objs = 0, objBytes = 0, dsBytes = 0, dsCount = 0;
    std::vector<uint8_t> prefix; prefix.reserve(32);
    for (uint32_t i = 0; i < count; i++) {
        uint32_t n; if (!rd32(n) || p + n > ss.size()) break;
        // Update{ 1: type = 4 (08 04), 104: UpdateObject (C2 06 len){ 1: Object (0A len) } }
        const size_t uo = 1 + varint_len(n) + n;
        prefix.clear(); prefix.push_back(0x08); prefix.push_back(0x04); prefix.push_back(0xC2); prefix.push_back(0x06);
        put_varint(prefix, uo); prefix.push_back(0x0A); put_varint(prefix, n);
        join.push_frame(&ss[p], n, prefix.data(), prefix.size());
        // DataStore Lua data: Object field 3 value carries extension 205 (tag 0xEA 0x0C) - count bytes for the report
        const size_t dsBefore = dsCount;
        {   // walk the Object's top-level fields: 1 id, 2 timestamp, 4 type (varints), 3 value (length-delimited)
            const uint8_t* o = &ss[p]; size_t q = 0;
            auto rv = [&](uint64_t& v) { v = 0; int sh = 0; while (q < n) { const uint8_t c = o[q++]; v |= (uint64_t)(c & 0x7F) << sh; if (!(c & 0x80)) return true; sh += 7; } return false; };
            while (q < n) {
                uint64_t tag, v; if (!rv(tag)) break;
                if ((tag & 7) == 0) { if (!rv(v)) break; continue; }
                if ((tag & 7) != 2) break;
                if (!rv(v) || q + v > n) break;
                if ((tag >> 3) == 3 && v >= 2 && o[q] == 0xEA && o[q + 1] == 0x0C) { dsBytes += n; dsCount++; }
                q += (size_t)v;
            }
        }
        (dsCount != dsBefore ? joinDs : joinRest).push_frame(&ss[p], n, prefix.data(), prefix.size());
        objs++; objBytes += n; p += n;
    }
    size_t joinBytes = 0; for (auto& b : join.b) joinBytes += b.size();
    printf("save: %zu objects (of %u), %.1f MB object bytes, AllocObjects %.2f MB; DataStore Lua data ~%zu objects %.1f MB\n",
           objs, count, objBytes / 1048576.0, allocN / 1048576.0, dsCount, dsBytes / 1048576.0);
    printf("join burst: %zu buffers, %.1f MB framed\n\n", join.b.size(), joinBytes / 1048576.0);

    // ---- 1. per level, the whole burst on a fresh stream (2 rounds, faster counts); check one inflate per level
    printf("level | burst ms (best of 2) | ms per MB | out MB | ratio | vs level 9 bytes | inflate ms (client)\n");
    double ms9 = 0, out9 = 0;
    for (int L = 9; L >= 1; L--) {
        double best = 1e18; size_t outBytes = 0; std::vector<std::vector<uint8_t>> packed;
        for (int round = 0; round < 2; round++) {
            ZStream z; memset(&z, 0, sizeof(z)); z.zalloc = za; z.zfree = zf;
            CHECK(dInit(&z, L, 8, 15, 9, 0, "1.2.8", (int)sizeof(ZStream)) == 0, "deflateInit2_ %d", L);
            std::vector<std::vector<uint8_t>> pk; size_t ob = 0;
            const double t0 = now_ms();
            for (auto& b : join.b) { pk.push_back(deflate_one(z, b.data(), b.size(), kOut)); ob += pk.back().size(); }
            const double ms = now_ms() - t0;
            if (ms < best) best = ms;
            outBytes = ob; packed.swap(pk);
            // (no deflateEnd: the engine never ends the stream; the state leaks here, a few hundred KB per round)
        }
        const double t1 = now_ms();
        Client c; size_t same = 0;
        for (size_t i = 0; i < join.b.size(); i++) same += c.take(packed[i], join.b[i].data(), join.b[i].size());
        const double ims = now_ms() - t1;
        CHECK(same == join.b.size(), "level %d: %zu of %zu buffers inflate to the original", L, same, join.b.size());
        if (L == 9) { ms9 = best; out9 = (double)outBytes; }
        printf("%5d | %20.0f | %9.2f | %6.2f | %.4f | %+15.1f %% | %6.0f\n", L, best, best / (joinBytes / 1048576.0), outBytes / 1048576.0,
               (double)outBytes / joinBytes, 100.0 * (outBytes - out9) / out9, ims);
    }
    (void)ms9;
    // the same, for the two halves on their own (a remote join sends the DataStores as VCDIFF deltas, so its burst is the
    // "rest" plus a smaller DataStore part): which half the deflate time sits in
    for (int part = 0; part < 2; part++) {
        Buffers& B = part ? joinRest : joinDs;
        size_t bytes = 0; for (auto& b : B.b) bytes += b.size();
        printf("%s: %zu buffers, %.1f MB:", part ? "rest (no DataStore data)" : "DataStore Lua data only", B.b.size(), bytes / 1048576.0);
        const int lv[4] = { 9, 6, 4, 1 };
        for (int L : lv) {
            double best = 1e18; size_t ob = 0;
            for (int round = 0; round < 2; round++) {
                ZStream z; memset(&z, 0, sizeof(z)); z.zalloc = za; z.zfree = zf;
                CHECK(dInit(&z, L, 8, 15, 9, 0, "1.2.8", (int)sizeof(ZStream)) == 0, "deflateInit2_ %d", L);
                ob = 0; const double t0 = now_ms();
                for (auto& b : B.b) ob += deflate_one(z, b.data(), b.size(), kOut).size();
                best = std::min(best, now_ms() - t0);
            }
            printf("  L%d %.0f ms (%.1f ms/MB, ratio %.3f)", L, best, best / (bytes / 1048576.0), (double)ob / bytes);
        }
        printf("\n");
    }

    // ---- 2. join-only level with the engine's deflateParams, inside one stream with steady updates before and after
    std::vector<uint8_t> cap; std::vector<std::pair<size_t, size_t>> ups;
    if (argc > 3) {
        cap = read_file(argv[3]);
        for (size_t q = 0; q + 8 <= cap.size();) {
            uint32_t mark, len; memcpy(&mark, &cap[q], 4); memcpy(&len, &cap[q + 4], 4);
            if (mark != 0xFFFFFFFEu || q + 8 + len > cap.size()) break;
            ups.push_back({ q + 8, len }); q += 8 + len;
        }
        printf("\nsteady capture: %zu updates, %.1f MB\n", ups.size(), cap.size() / 1048576.0);
    }
    if (!ups.empty()) {
        const size_t pre = std::min<size_t>(200, ups.size() / 2);
        const int burstLevels[4] = { 9, 6, 4, 1 };
        uint64_t postHash9 = 0;
        for (int bl : burstLevels) {
            ZStream z; memset(&z, 0, sizeof(z)); z.zalloc = za; z.zfree = zf;
            CHECK(dInit(&z, 9, 8, 15, 9, 0, "1.2.8", (int)sizeof(ZStream)) == 0, "deflateInit2_ 9");
            Client c; size_t okPre = 0, okBurst = 0, okPost = 0, burstOut = 0, postOut = 0;
            uint64_t postHash = 1469598103934665603ull;   // FNV-1a over the compressed bytes after the burst
            for (size_t i = 0; i < pre; i++) { auto o = deflate_one(z, &cap[ups[i].first], ups[i].second, kOut); okPre += c.take(o, &cap[ups[i].first], ups[i].second); }
            const double t0 = now_ms();
            if (bl != 9) CHECK(dParams(&z, bl, 0) == 0, "deflateParams(%d) before the burst", bl);
            std::vector<std::vector<uint8_t>> pk;
            for (auto& b : join.b) { pk.push_back(deflate_one(z, b.data(), b.size(), kOut)); burstOut += pk.back().size(); }
            if (bl != 9) CHECK(dParams(&z, 9, 0) == 0, "deflateParams(9) after the burst");
            const double burstMs = now_ms() - t0;
            for (size_t i = 0; i < join.b.size(); i++) okBurst += c.take(pk[i], join.b[i].data(), join.b[i].size());
            pk.clear();
            for (size_t i = pre; i < ups.size(); i++) {
                auto o = deflate_one(z, &cap[ups[i].first], ups[i].second, kOut); postOut += o.size();
                for (uint8_t x : o) { postHash ^= x; postHash *= 1099511628211ull; }
                okPost += c.take(o, &cap[ups[i].first], ups[i].second);
            }
            if (bl == 9) postHash9 = postHash;
            CHECK(okPre == pre && okBurst == join.b.size() && okPost == ups.size() - pre, "burst level %d: identical %zu/%zu, %zu/%zu, %zu/%zu", bl, okPre, pre, okBurst, join.b.size(), okPost, ups.size() - pre);
            printf("stream 9 -> burst at %d -> 9: burst %.0f ms (deflate only), %.2f MB out; inflate byte-identical: steady before %zu/%zu, burst %zu/%zu, steady after %zu/%zu;"
                   " steady after: %.2f MB out, %s the all-9 stream's bytes\n",
                   bl, burstMs, burstOut / 1048576.0, okPre, pre, okBurst, join.b.size(), okPost, ups.size() - pre, postOut / 1048576.0,
                   postHash == postHash9 ? "SAME as" : "differs from");
        }
    }
    printf("\n%s: %lld checks, %d failures\n", g_fail ? "FAIL" : "PASS", g_checks, g_fail);
    return g_fail ? 1 : 0;
}

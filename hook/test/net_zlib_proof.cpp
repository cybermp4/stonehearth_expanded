// Proof for net_zlib_level (docs\net_stream.md section 10): with the ENGINE's own zlib 1.2.8 (stonehearthd.dll mapped
// with DONT_RESOLVE_DLL_REFERENCES: no DllMain, no imports; zlib gets our allocator, so no engine CRT state is used),
// the host stream of a real capture (net_frames.bin, net_probe) is
//  - compressed as the host's SendQueue does: deflateInit2_(level, 8, 15, 9, 0) once per connection, then one
//    deflate(Z_SYNC_FLUSH) per update, at level 9 (stock) and at level 6;
//  - decompressed as the client's RecvQueue does: inflateInit2_(15) once, inflate(Z_SYNC_FLUSH) on whatever bytes
//    arrived. Twice: whole chunks, and the chunks cut into random pieces of 1..4096 bytes (network delivery) with a
//    random output space.
// Checks:
//  - every inflated update is byte-identical to the original batch, at both levels and both deliveries;
//  - so the frames, their order and every byte inside them (Update messages, VCDIFF deltas of remote streams
//    included) are the same at level 6 as at level 9;
//  - inflate never returns anything but Z_OK / Z_BUF_ERROR (the only results the client accepts).
// Also: compressed sizes and deflate time per level, and the zlib header bytes (FLEVEL, which inflate ignores).
// Usage: net_zlib_proof.exe <net_frames.bin> [stonehearthd.dll]   Exit code 0 = every check passed.
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <vector>
#include <random>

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
typedef int (*inflateInit2_t)(ZStream*, int, const char*, int);
typedef int (*inflate_t)(ZStream*, int);
static void* za(void*, unsigned n, unsigned s) { return calloc(n, s); }
static void zf(void*, void* p) { free(p); }

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: net_zlib_proof.exe <net_frames.bin> [stonehearthd.dll]\n"); return 2; }
    const wchar_t* dll = L"C:\\Dev\\Stonehearth\\x64\\stonehearthd.dll";
    wchar_t wbuf[MAX_PATH];
    if (argc > 2) { MultiByteToWideChar(CP_ACP, 0, argv[2], -1, wbuf, MAX_PATH); dll = wbuf; }
    HMODULE h = LoadLibraryExW(dll, nullptr, DONT_RESOLVE_DLL_REFERENCES);
    if (!h) { printf("cannot map the engine DLL (%lu)\n", GetLastError()); return 2; }
    uint8_t* base = (uint8_t*)h;
    // the engine's zlib entry points (docs\net_stream_re_notes.md section 2)
    auto dInit = (deflateInit2_t)(base + 0x1129D80);
    auto dDef = (deflate_t)(base + 0x1128D50);
    auto iInit = (inflateInit2_t)(base + 0x112D800);
    auto iInf = (inflate_t)(base + 0x112B660);
    // the capture: per update u32 0xFFFFFFFE, u32 length, bytes
    std::vector<uint8_t> cap;
    if (FILE* f = fopen(argv[1], "rb")) { fseek(f, 0, SEEK_END); cap.resize((size_t)_ftelli64(f)); fseek(f, 0, SEEK_SET); if (fread(cap.data(), 1, cap.size(), f) != cap.size()) cap.clear(); fclose(f); }
    std::vector<std::pair<size_t, size_t>> ups;
    for (size_t p = 0; p + 8 <= cap.size();) {
        uint32_t mark, len; memcpy(&mark, &cap[p], 4); memcpy(&len, &cap[p + 4], 4);
        if (mark != 0xFFFFFFFEu || p + 8 + len > cap.size()) break;
        ups.push_back({ p + 8, len }); p += 8 + len;
    }
    CHECK(!ups.empty(), "read the capture (%zu bytes, %zu updates)", cap.size(), ups.size());
    size_t frames = 0;
    for (auto& u : ups) { for (size_t q = 0; q + 4 <= u.second;) { uint32_t fl; memcpy(&fl, &cap[u.first + q], 4); q += 4 + fl; frames++; } }
    printf("capture: %zu updates, %zu frames, %.1f MB\n", ups.size(), frames, cap.size() / 1048576.0);

    const int levels[2] = { 9, 6 };
    std::vector<std::vector<uint8_t>> packed[2];
    LARGE_INTEGER qpf; QueryPerformanceFrequency(&qpf);
    for (int li = 0; li < 2; li++) {
        ZStream z; memset(&z, 0, sizeof(z)); z.zalloc = za; z.zfree = zf;
        int r = dInit(&z, levels[li], 8, 15, 9, 0, "1.2.8", (int)sizeof(ZStream));
        CHECK(r == 0, "deflateInit2_ level %d = %d", levels[li], r);
        if (r) continue;
        uint64_t in = 0, out = 0; LARGE_INTEGER t0, t1; QueryPerformanceCounter(&t0);
        for (auto& u : ups) {
            std::vector<uint8_t> o(u.second + (u.second >> 12) + (u.second >> 14) + 64);   // >= deflateBound, as the engine's 0x1001406 for 16 MB
            z.next_in = &cap[u.first]; z.avail_in = (uint32_t)u.second; z.next_out = o.data(); z.avail_out = (uint32_t)o.size();
            r = dDef(&z, 2 /* Z_SYNC_FLUSH */);
            CHECK(r == 0 && z.avail_in == 0 && z.avail_out > 0, "level %d deflate: r %d, avail_in %u", levels[li], r, z.avail_in);
            o.resize(o.size() - z.avail_out);
            in += u.second; out += o.size();
            packed[li].push_back(std::move(o));
        }
        QueryPerformanceCounter(&t1);
        const double ms = (t1.QuadPart - t0.QuadPart) * 1000.0 / qpf.QuadPart;
        printf("level %d: %.1f MB -> %.2f MB (ratio %.4f), deflate %.0f ms = %.2f ms per update; zlib header %02X %02X\n", levels[li],
               in / 1048576.0, out / 1048576.0, (double)out / (double)in, ms, ms / ups.size(), packed[li][0][0], packed[li][0][1]);
    }
    // negative control (--corrupt): one flipped byte in the middle of the level 6 stream must make the check fail
    const bool corrupt = argc > 3 && strcmp(argv[3], "--corrupt") == 0;
    if (corrupt && !packed[1].empty()) { auto& c = packed[1][packed[1].size() / 2]; c[c.size() / 2] ^= 0x10; printf("(negative control: one byte of update %zu flipped)\n", packed[1].size() / 2); }
    // the client: inflate the stream, whole chunks and random pieces
    std::mt19937 rng(12345);
    for (int li = 0; li < 2; li++) {
        for (int mode = 0; mode < 2; mode++) {
            LARGE_INTEGER ti0, ti1; QueryPerformanceCounter(&ti0);
            ZStream z; memset(&z, 0, sizeof(z)); z.zalloc = za; z.zfree = zf;
            int r = iInit(&z, 15, "1.2.8", (int)sizeof(ZStream));
            CHECK(r == 0, "inflateInit2_ = %d", r);
            if (r) continue;
            size_t identical = 0;
            for (size_t ui = 0; ui < ups.size(); ui++) {
                const std::vector<uint8_t>& c = packed[li][ui];
                std::vector<uint8_t> got; got.reserve(ups[ui].second);
                size_t pos = 0;
                bool stuck = false;
                while (pos < c.size() && !stuck) {
                    // what "arrived" this time: the rest of the chunk, or a random piece of it
                    const size_t piece = mode == 0 ? c.size() - pos : std::min<size_t>(c.size() - pos, 1 + rng() % 4096);
                    z.next_in = &c[pos]; z.avail_in = (uint32_t)piece;
                    while (z.avail_in > 0) {
                        static uint8_t ob[65536];
                        const uint32_t space = mode == 0 ? (uint32_t)sizeof(ob) : 1 + rng() % (uint32_t)sizeof(ob);
                        z.next_out = ob; z.avail_out = space;
                        const uint32_t inBefore = z.avail_in;
                        r = iInf(&z, 2 /* Z_SYNC_FLUSH, as the client's DecompressStream 0x69E3A0 */);
                        CHECK(r == 0 || r == -5, "level %d inflate result %d", levels[li], r);
                        got.insert(got.end(), ob, ob + (space - z.avail_out));
                        if ((r != 0 && r != -5) || (z.avail_in == inBefore && z.avail_out == space)) { stuck = r != 0 && r != -5; break; }
                    }
                    pos += piece - z.avail_in;
                }
                CHECK(!stuck, "level %d: inflate stopped at update %zu", levels[li], ui);
                // flush out anything left in the window
                for (;;) {                                 // whatever inflate still holds for this update
                    static uint8_t ob[65536];
                    z.next_in = nullptr; z.avail_in = 0; z.next_out = ob; z.avail_out = sizeof(ob);
                    r = iInf(&z, 2);
                    got.insert(got.end(), ob, ob + (sizeof(ob) - z.avail_out));
                    if (z.avail_out != 0) break;
                }
                const bool same = got.size() == ups[ui].second && memcmp(got.data(), &cap[ups[ui].first], got.size()) == 0;
                CHECK(same, "level %d %s: update %zu inflates to %zu bytes, original %zu", levels[li], mode ? "pieces" : "whole", ui, got.size(), ups[ui].second);
                identical += same;
            }
            QueryPerformanceCounter(&ti1);
            printf("level %d, %s delivery: %zu / %zu updates byte-identical to the original (inflate + compare %.2f ms per update)\n", levels[li],
                   mode ? "random-piece" : "whole-chunk", identical, ups.size(), (ti1.QuadPart - ti0.QuadPart) * 1000.0 / qpf.QuadPart / ups.size());
        }
    }
    printf("%s: %lld checks, %d failures\n", g_fail ? "FAIL" : "PASS", g_checks, g_fail);
    return g_fail ? 1 : 0;
}

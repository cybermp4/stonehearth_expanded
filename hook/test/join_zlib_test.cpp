// join_zlib_test.cpp - offline test for join_zlib_level (hook\src\join_zlib.h, docs\join_freeze.md fix A).
// A. The engine binary (a COPY of stonehearthd.dll, mapped with DONT_RESOLVE_DLL_REFERENCES: no DllMain, no imports;
//    zlib gets our allocator): jz::check_image passes, and refuses a one-byte change in each checked piece; DeflateBuffer
//    0x69E210 has exactly one caller, Flush's call at 0x69EE13; nothing in the engine calls deflateParams 0x112A0F0; the
//    zlib 1.2.8 layout the hook reads (state->strm, level +0xAC, strategy +0xB0, the table fields) on a real stream.
// B. The hook's own code with a fake engine: feat_value / on / pick (4 MB threshold, level 0 = untouched, the stream's
//    own level = no switch), deflate_buffer (switch to L, the original, switch back; never on a busy, unknown or stopped
//    stream; strm->msg kept; a failed switch stops the feature), log_this, format_line.
// C. The real thing: one z_stream driven through jz::deflate_buffer with the ENGINE's own DeflateBuffer and deflateParams,
//    the sequence a host sends (steady updates, a join burst of 16 MB buffers + an exact 4 MB and a 4 MB - 1 buffer,
//    steady, a second burst, steady), for several (stream level, strategy, join_zlib_level) cases. Per buffer: the
//    client's inflate (inflate(Z_SYNC_FLUSH) chunk by chunk, as RecvQueue) gives back the original bytes; the stream's
//    level / strategy / table fields and strm->msg equal those of a stream that never switched (later updates compress
//    exactly as before); deflateParams ran exactly twice for every switched buffer and never otherwise; the compressed
//    bytes equal the never-switched stream's for unswitched buffers and an all-L stream's for switched ones (same
//    compress function family: levels 4..9 / 1..3; across families only inflate + state are checked); total_in /
//    total_out equal the sums of the chunks (deflate(Z_BLOCK) inside deflateParams wrote nothing).
// Usage: join_zlib_test.exe <stonehearthd.dll COPY> [server_state.bin net_frames.bin] [--quick | --full]
//   without the two data files: a synthetic payload. --quick (the mutants): 5 MB slices, 20 steady updates per segment.
//   --full: the first burst = every buffer of the save's join payload.
// Exit code 0 = every check passed.
#define NOMINMAX
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <cstddef>
#include <vector>
#include <map>
#include <array>
#include <string>
#include <algorithm>
#include "join_zlib.h"

static int g_fail = 0; static long long g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { if (g_fail < 15) { printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } g_fail++; } } while (0)

// ------------------------------------------------------------------------------------------------ engine zlib
struct ZStream {                       // zlib 1.2.8 z_stream, Windows x64 (uLong = 32 bits)
    const uint8_t* next_in; uint32_t avail_in; uint32_t total_in;
    uint8_t* next_out; uint32_t avail_out; uint32_t total_out;
    const char* msg; void* state; void* (*zalloc)(void*, unsigned, unsigned); void (*zfree)(void*, void*); void* opaque;
    int32_t data_type; uint32_t adler; uint32_t reserved; uint32_t pad;
};
static_assert(sizeof(ZStream) == 0x58, "z_stream");
static_assert(offsetof(ZStream, avail_in) == jz::kStrmAvailIn && offsetof(ZStream, msg) == jz::kStrmMsg && offsetof(ZStream, state) == jz::kStrmState, "offsets");
typedef int (*deflateInit2_t)(ZStream*, int, int, int, int, int, const char*, int);
typedef int (*deflateParams_t)(ZStream*, int, int);
typedef int (*inflateInit2_t)(ZStream*, int, const char*, int);
typedef int (*inflate_t)(ZStream*, int);
static void* za(void*, unsigned n, unsigned s) { return calloc(n, s); }
static void zf(void*, void* p) { free(p); }
static deflateInit2_t dInit; static deflateParams_t dParams; static inflateInit2_t iInit; static inflate_t iInf;
static jz::deflate_buffer_t engDeflateBuffer; static jz::deflate_params_t engParams;
static LARGE_INTEGER g_qpf;
static int64_t qpc_now() { LARGE_INTEGER t; QueryPerformanceCounter(&t); return t.QuadPart; }
static double ms_of(int64_t ticks) { return ticks * 1000.0 / g_qpf.QuadPart; }
static const uint32_t kBuf = 0x1000000, kOut = 0x1001406;   // SendQueue::Buffer raw area / DeflateBuffer's out_cap

static int g_paramCalls;
static int counting_params(void* strm, int level, int strategy) { g_paramCalls++; return engParams(strm, level, strategy); }

static std::vector<uint8_t> read_file(const char* p) {
    std::vector<uint8_t> v;
    if (FILE* f = fopen(p, "rb")) { _fseeki64(f, 0, SEEK_END); v.resize((size_t)_ftelli64(f)); _fseeki64(f, 0, SEEK_SET); if (fread(v.data(), 1, v.size(), f) != v.size()) v.clear(); fclose(f); }
    return v;
}

// ------------------------------------------------------------------------------------------------ A. the binary
static void part_a(uint8_t* base) {
    printf("A. the engine binary\n");
    auto rva = [&](uint32_t r) -> const uint8_t* { return base + r; };
    const char* bad = jz::check_image(rva);
    CHECK(bad == nullptr, "check_image on the real image: %s", bad ? bad : "");
    // refusals: one byte changed in each checked piece (first, middle, last byte) -> check_image names it
    struct Piece { uint32_t rva; size_t n; const char* what; };
    const Piece pieces[] = { { jz::kRvaDeflateBuffer, jz::kDeflateBufferBodyLen, "DeflateBuffer" }, { jz::kRvaFlush, 16, "Flush" },
                             { jz::kRvaDeflate, 16, "deflate" }, { jz::kRvaDeflateParams, jz::kDeflateParamsLen, "deflateParams" },
                             { jz::kRvaDeflateThunk, 5, "deflate thunk" }, { jz::kRvaFlushCall, 5, "Flush's call" },
                             { jz::kRvaDeflateBufferThunk, 5, "DeflateBuffer thunk" } };
    int refused = 0, tried = 0;
    for (const Piece& pc : pieces) {
        const size_t at[3] = { 0, pc.n / 2, pc.n - 1 };
        for (size_t k : at) {
            std::vector<uint8_t> copy(rva(pc.rva), rva(pc.rva) + pc.n + 8);
            copy[k] ^= 0x5A;
            auto mut = [&](uint32_t r) -> const uint8_t* { return r == pc.rva ? copy.data() : base + r; };
            tried++;
            if (jz::check_image(mut)) refused++;
            else printf("  (a change at %s + %zu was not refused)\n", pc.what, k);
        }
    }
    CHECK(refused == tried, "check_image refuses every one-byte change (%d of %d)", refused, tried);
    // callers, over .text (E8 rel32, directly or through one E9 thunk)
    const IMAGE_NT_HEADERS64* nt = (const IMAGE_NT_HEADERS64*)(base + ((const IMAGE_DOS_HEADER*)base)->e_lfanew);
    const IMAGE_SECTION_HEADER* sec = IMAGE_FIRST_SECTION(nt);
    uint32_t textLo = 0, textHi = 0;
    for (unsigned i = 0; i < nt->FileHeader.NumberOfSections; i++)
        if (!memcmp(sec[i].Name, ".text", 6)) { textLo = sec[i].VirtualAddress; textHi = sec[i].VirtualAddress + sec[i].Misc.VirtualSize; }
    CHECK(textHi > textLo, ".text found");
    int dbCalls = 0, dbInFlush = 0, dpCalls = 0, dpThunks = 0;
    for (uint32_t r = textLo; r + 5 <= textHi; r++) {
        const uint8_t* c = base + r;
        if (c[0] == 0xE9 && r + 5 + (uint32_t)*(const int32_t*)(c + 1) == jz::kRvaDeflateParams) dpThunks++;
        if (c[0] != 0xE8) continue;
        uint32_t t = r + 5 + (uint32_t)*(const int32_t*)(c + 1);
        if (t >= textLo && t + 5 <= textHi && base[t] == 0xE9) t = t + 5 + (uint32_t)*(const int32_t*)(base + t + 1);
        if (t == jz::kRvaDeflateBuffer) { dbCalls++; if (r == jz::kRvaFlushCall && r >= jz::kRvaFlush && r < jz::kRvaFlush + jz::kFlushSize) dbInFlush++; else printf("  (DeflateBuffer called at 0x%X)\n", r); }
        if (t == jz::kRvaDeflateParams) { dpCalls++; printf("  (deflateParams called at 0x%X)\n", r); }
    }
    CHECK(dbCalls == 1 && dbInFlush == 1, "DeflateBuffer: one caller, Flush at 0x%X (%d calls, %d there)", jz::kRvaFlushCall, dbCalls, dbInFlush);
    CHECK(dpCalls == 0, "nothing in the engine calls deflateParams (%d calls)", dpCalls);
    printf("  check_image OK, %d one-byte changes refused; DeflateBuffer's only caller = Flush 0x%X; deflateParams: %d calls, %d jump thunk(s)\n",
           refused, jz::kRvaFlushCall, dpCalls, dpThunks);
    // the zlib layout on a real stream
    ZStream z; memset(&z, 0, sizeof(z)); z.zalloc = za; z.zfree = zf;
    CHECK(dInit(&z, 9, 8, 15, 9, 0, "1.2.8", (int)sizeof(ZStream)) == 0, "deflateInit2_");
    const uint8_t* st = (const uint8_t*)z.state;
    int l = -1, s = -1;
    CHECK(st && *(void* const*)st == &z, "state->strm points back at the stream");
    CHECK(jz::read_level(&z, &l, &s) && l == 9 && s == 0, "read_level after deflateInit2_(9, strategy 0): %d / %d", l, s);
    // zlib 1.2.8 configuration_table: {good, lazy, nice, chain} per level; the state's max_lazy +0xA8, good +0xB4, nice +0xB8, chain +0xA4
    const int table[10][4] = { {0,0,0,0}, {4,4,8,4}, {4,5,16,8}, {4,6,32,32}, {4,4,16,16}, {8,16,32,32}, {8,16,128,128}, {8,32,128,256}, {32,128,258,1024}, {32,258,258,4096} };
    for (int L = 1; L <= 9; L++) {
        CHECK(dParams(&z, L, L == 5 ? 1 : 0) == 0, "deflateParams(%d)", L);
        const int* tb = table[L];
        CHECK(*(const int*)(st + 0xAC) == L && *(const int*)(st + 0xB4) == tb[0] && *(const int*)(st + 0xA8) == tb[1] &&
              *(const int*)(st + 0xB8) == tb[2] && *(const int*)(st + 0xA4) == tb[3], "level %d: the state's level and table fields", L);
        CHECK(jz::read_level(&z, &l, &s) && l == L && s == (L == 5 ? 1 : 0), "read_level after deflateParams(%d): %d / %d", L, l, s);
    }
}

// ------------------------------------------------------------------------------------------------ B. the hook's code, fake engine
static std::vector<int> g_ev;          // 1 = DeflateBuffer; 100 + level = deflateParams
static int g_fpCall, g_fpFailCall = -1, g_fpWrongBack;
static const char* const kSentinelMsg = "the stream's own msg";
static int fake_params(void* strm, int level, int strategy) {
    uint8_t* st = *(uint8_t**)((uint8_t*)strm + jz::kStrmState);
    const int call = g_fpCall++;
    g_ev.push_back(100 + level);
    *(const char**)((uint8_t*)strm + jz::kStrmMsg) = "buffer error";   // as deflate(Z_BLOCK)'s Z_BUF_ERROR does
    if (call == g_fpFailCall) return -2;
    *(int32_t*)(st + jz::kStLevel) = (g_fpWrongBack && (call & 1)) ? level + 1 : level;
    *(int32_t*)(st + jz::kStStrategy) = strategy;
    return 0;
}
static int fake_orig(void*, void* strm, const uint8_t*, uint64_t inLen, uint8_t*, int) {
    g_ev.push_back(1);
    *(uint32_t*)((uint8_t*)strm + jz::kStrmAvailIn) = 0;
    return (int)(inLen / 4);
}
struct Fake {
    alignas(8) uint8_t z[0x58]; alignas(8) uint8_t st[0x100];
    Fake(int level, int strategy) {
        memset(z, 0, sizeof(z)); memset(st, 0, sizeof(st));
        *(void**)(z + jz::kStrmState) = st; *(void**)st = z;
        *(const char**)(z + jz::kStrmMsg) = kSentinelMsg;
        *(int32_t*)(st + jz::kStLevel) = level; *(int32_t*)(st + jz::kStStrategy) = strategy;
    }
    int level() const { return *(const int32_t*)(st + jz::kStLevel); }
    int strategy() const { return *(const int32_t*)(st + jz::kStStrategy); }
    const char* msg() const { return *(const char* const*)(z + jz::kStrmMsg); }
};
static int64_t fake_clock() { static int64_t t; return t += 10; }
static std::string evs() { std::string s; for (int e : g_ev) { char b[8]; snprintf(b, sizeof(b), "%s%d", s.empty() ? "" : ",", e); s += b; } return s; }

static void part_b() {
    printf("B. the hook's code (fake engine)\n");
    // feat_value / on
    CHECK(jz::feat_value(-1) == 0 && jz::feat_value(0) == 0 && jz::feat_value(10) == 0 && jz::feat_value(1) == 1 && jz::feat_value(9) == 9, "feat_value: 1..9, else 0");
    CHECK(!jz::on(0) && !jz::on(-1) && !jz::on(10) && jz::on(1) && jz::on(6) && jz::on(9), "on: 1..9 only");
    // pick
    const uint64_t M4 = jz::kMinBytes;
    CHECK(jz::kMinBytes == 4u * 1024 * 1024, "the threshold is 4 MB");
    CHECK(jz::pick(0, 100 << 20, 9, 0) == -1, "pick: level 0 = untouched");
    CHECK(jz::pick(6, M4 - 1, 9, 0) == -1, "pick: 4 MB - 1 = untouched");
    CHECK(jz::pick(6, M4, 9, 0) == 6, "pick: exactly 4 MB switches");
    CHECK(jz::pick(6, 16u << 20, 9, 0) == 6 && jz::pick(1, 16u << 20, 9, 0) == 1 && jz::pick(9, 16u << 20, 6, 0) == 9, "pick: big buffers switch to the feature's level");
    CHECK(jz::pick(6, 16u << 20, 6, 0) == -1 && jz::pick(9, 16u << 20, 9, 0) == -1, "pick: the stream's own level = no switch");
    CHECK(jz::pick(6, 16u << 20, 0, 0) == -1 && jz::pick(6, 16u << 20, 10, 0) == -1 && jz::pick(6, 16u << 20, 9, 5) == -1 && jz::pick(6, 16u << 20, 9, -1) == -1,
          "pick: a level / strategy out of range = untouched");
    CHECK(jz::pick(10, 16u << 20, 9, 0) == -1 && jz::pick(-1, 16u << 20, 9, 0) == -1, "pick: a feature level out of range = untouched");

    const jz::Engine fe = { fake_orig, fake_params };
    uint8_t in[8] = {}, out[8] = {};
    auto run = [&](Fake& f, int feat, uint64_t n, jz::Totals& t, volatile long* stop) {
        g_ev.clear(); g_fpCall = 0;
        return jz::deflate_buffer(fe, feat, t, stop, fake_clock, nullptr, f.z, in, n, out, 8);
    };
    {   // a 4 MB buffer at 6 on a level-9 stream: switch, original, switch back
        Fake f(9, 0); jz::Totals t = {}; volatile long stop = 0;
        const int r = run(f, 6, M4, t, &stop);
        CHECK(evs() == "106,1,109", "4 MB at 6 on 9: deflateParams(6), DeflateBuffer, deflateParams(9) (got %s)", evs().c_str());
        CHECK(r == (int)(M4 / 4), "the original's result is returned");
        CHECK(f.level() == 9 && f.strategy() == 0, "the stream is back at its level");
        CHECK(f.msg() == kSentinelMsg, "strm->msg kept across both switches");
        CHECK(t.switched == 1 && t.failed == 0 && t.big == 1 && t.buffers == 1 && t.level == 6 && t.normal == 9 && t.bigIn == M4 && t.bigOut == M4 / 4 && stop == 0,
              "totals: 1 switched big buffer at 6 (stream 9)");
        CHECK(t.bigTicks > 0 && t.ticks == t.bigTicks, "the buffer's time counted");
    }
    {   // the strategy goes along both ways
        Fake f(9, 1); jz::Totals t = {}; volatile long stop = 0;
        g_ev.clear(); g_fpCall = 0;
        jz::Engine e2 = { fake_orig, [](void* strm, int level, int strategy) { g_ev.push_back(1000 + strategy); return fake_params(strm, level, strategy); } };
        jz::deflate_buffer(e2, 4, t, &stop, fake_clock, nullptr, f.z, in, 16u << 20, out, 8);
        CHECK(evs() == "1001,104,1,1001,109", "strategy 1 passed to both switches (got %s)", evs().c_str());
        CHECK(f.level() == 9 && f.strategy() == 1, "back at 9 / strategy 1");
    }
    struct Case { int level, strategy, feat; uint64_t n; uint32_t availIn; bool badBack; const char* what; };
    const Case untouched[] = {
        { 9, 0, 6, M4 - 1, 0, false, "4 MB - 1" }, { 9, 0, 0, 16u << 20, 0, false, "join_zlib_level 0" },
        { 9, 0, 9, 16u << 20, 0, false, "the stream's own level" }, { 6, 0, 6, 16u << 20, 0, false, "the stream's own level (6)" },
        { 9, 0, 6, 16u << 20, 7, false, "input left in avail_in" }, { 9, 0, 6, 16u << 20, 0, true, "state->strm not the stream" },
        { 0, 0, 6, 16u << 20, 0, false, "stream level 0" }, { 10, 0, 6, 16u << 20, 0, false, "stream level 10" },
        { 9, 5, 6, 16u << 20, 0, false, "strategy 5" }, { 9, 0, 6, 0, 0, false, "an empty buffer" } };
    for (const Case& c : untouched) {
        Fake f(c.level, c.strategy); jz::Totals t = {}; volatile long stop = 0;
        *(uint32_t*)(f.z + jz::kStrmAvailIn) = c.availIn;
        if (c.badBack) *(void**)f.st = nullptr;
        run(f, c.feat, c.n, t, &stop);
        CHECK(evs() == "1", "%s: DeflateBuffer only (got %s)", c.what, evs().c_str());
        CHECK(f.level() == c.level && f.msg() == kSentinelMsg && t.switched == 0 && t.failed == 0 && stop == 0, "%s: stream untouched", c.what);
    }
    {   // an empty buffer is not counted; a 4 MB - 1 one is, but not as big
        Fake f(9, 0); jz::Totals t = {}; volatile long stop = 0;
        run(f, 6, 0, t, &stop); run(f, 6, M4 - 1, t, &stop);
        CHECK(t.buffers == 1 && t.big == 0 && t.in == M4 - 1, "totals: empty not counted, 4 MB - 1 not big");
        // the stream's own level: big, counted, not switched
        Fake g(9, 0); jz::Totals u = {};
        run(g, 9, 16u << 20, u, &stop);
        CHECK(u.big == 1 && u.switched == 0 && u.level == 9 && u.normal == 9, "the stream's own level: a big buffer, no switch");
        // off: not even counted as big (nothing is hooked in the game anyway)
        Fake h(9, 0); jz::Totals w = {};
        run(h, 0, 16u << 20, w, &stop);
        CHECK(w.big == 0 && w.buffers == 1, "join_zlib_level 0: no big buffers");
    }
    {   // the first switch fails: the original still runs, the switch back is still made, the feature stops
        Fake f(9, 0); jz::Totals t = {}; volatile long stop = 0;
        g_fpFailCall = 0; run(f, 6, 16u << 20, t, &stop); g_fpFailCall = -1;
        CHECK(evs() == "106,1,109", "a failed switch: DeflateBuffer and the switch back still run (got %s)", evs().c_str());
        CHECK(t.failed == 1 && t.switched == 0 && stop == 1 && f.level() == 9, "a failed switch is counted and stops the feature");
        run(f, 6, 16u << 20, t, &stop);
        CHECK(evs() == "1", "after a failure: no more switches (got %s)", evs().c_str());
    }
    {   // the switch back leaves another level: the read-back catches it
        Fake f(9, 0); jz::Totals t = {}; volatile long stop = 0;
        g_fpWrongBack = 1; run(f, 6, 16u << 20, t, &stop); g_fpWrongBack = 0;
        CHECK(t.failed == 1 && stop == 1, "a switch back to the wrong level is caught by the read-back");
    }
    {   // a preset stop
        Fake f(9, 0); jz::Totals t = {}; volatile long stop = 1;
        run(f, 6, 16u << 20, t, &stop);
        CHECK(evs() == "1" && t.big == 1, "stopped: no switch, still counted");
    }
    {   // totals over a flush: 4 MB, 16 MB, 1 KB
        Fake f(9, 0); jz::Totals t = {}; volatile long stop = 0;
        run(f, 6, M4, t, &stop); run(f, 6, 16u << 20, t, &stop); run(f, 6, 1024, t, &stop);
        CHECK(t.buffers == 3 && t.big == 2 && t.switched == 2 && t.bigIn == M4 + (16u << 20) && t.in == t.bigIn + 1024 &&
              t.out == M4 / 4 + (4u << 20) + 256 && t.bigOut == t.out - 256, "totals over a flush of three buffers");
        char line[512];
        jz::format_line(line, sizeof(line), 3, t, 4000000, 1000.0);
        const std::string s = line;
        CHECK(s.find("burst 3: 2 buffer(s) >= 4 MB, 20.0 MB -> 5.0 MB") != std::string::npos && s.find("at level 6 (stream level 9, switched back after each)") != std::string::npos &&
              s.find("SendQueue flush 4000 ms total: 3 buffer(s) 20.0 MB -> 5.0 MB") != std::string::npos, "the burst line: %s", line);
        jz::format_line(line, sizeof(line), 3, t, -1, 1000.0);
        CHECK(std::string(line).find("SendQueue flush") == std::string::npos, "no Flush around it: no flush part (%s)", line);
        t.failed = 1;
        jz::format_line(line, sizeof(line), 3, t, -1, 1000.0);
        CHECK(std::string(line).find("FAILED") != std::string::npos, "a failure is in the line");
    }
    CHECK(jz::log_this(1) && jz::log_this(50) && !jz::log_this(51) && jz::log_this(100) && !jz::log_this(150) && jz::log_this(200), "log_this: 1..50, then every 100th");
}

// ------------------------------------------------------------------------------------------------ C. the engine's DeflateBuffer
struct Chunk { const uint8_t* p; uint32_t n; char kind; };   // 's' steady, 'b' 16 MB buffer, 'e' 4 MB edge cases
struct Run {
    std::vector<std::vector<uint8_t>> out; std::vector<std::array<int32_t, 6>> st; std::vector<const char*> msg; std::vector<int> calls;
    jz::Totals t = {}; long stop = 0; uint32_t totalIn = 0, totalOut = 0; int64_t bigTicks = 0;
};
static std::array<int32_t, 6> fields(const ZStream& z) {
    const uint8_t* s = (const uint8_t*)z.state;
    return { *(const int32_t*)(s + 0xAC), *(const int32_t*)(s + 0xB0), *(const int32_t*)(s + 0xA8), *(const int32_t*)(s + 0xB4), *(const int32_t*)(s + 0xB8), *(const int32_t*)(s + 0xA4) };
}
// feat < 0: the stock path (the engine's DeflateBuffer called directly); else through jz::deflate_buffer
static Run run_stream(int level, int strategy, int feat, const std::vector<Chunk>& seq) {
    Run run;
    ZStream z; memset(&z, 0, sizeof(z)); z.zalloc = za; z.zfree = zf;   // the SendQueue constructor: new + memset 0 + deflateInit2_
    CHECK(dInit(&z, level, 8, 15, 9, strategy, "1.2.8", (int)sizeof(ZStream)) == 0, "deflateInit2_(%d, strategy %d)", level, strategy);
    std::vector<uint8_t> obuf(kOut);
    uint8_t tw[16] = {};                                                  // the transport's weak_ptr: only read on an error
    const jz::Engine e = { engDeflateBuffer, counting_params };
    for (const Chunk& c : seq) {
        g_paramCalls = 0;
        const int64_t t0 = qpc_now();
        const int r = feat < 0 ? engDeflateBuffer(tw, &z, c.p, c.n, obuf.data(), (int)kOut)
                               : jz::deflate_buffer(e, feat, run.t, &run.stop, qpc_now, tw, &z, c.p, c.n, obuf.data(), (int)kOut);
        if (c.n >= jz::kMinBytes) run.bigTicks += qpc_now() - t0;
        CHECK(r > 0 && z.avail_in == 0, "DeflateBuffer: %d bytes, avail_in %u", r, z.avail_in);
        run.out.emplace_back(obuf.begin(), obuf.begin() + (r > 0 ? r : 0));
        run.st.push_back(fields(z)); run.msg.push_back(z.msg); run.calls.push_back(g_paramCalls);
    }
    run.totalIn = z.total_in; run.totalOut = z.total_out;
    // (no deflateEnd: the engine never ends the stream)
    return run;
}
struct Client {
    ZStream z; std::vector<uint8_t> ob;
    Client() : ob(kBuf + 65536) { memset(&z, 0, sizeof(z)); z.zalloc = za; z.zfree = zf; CHECK(iInit(&z, 15, "1.2.8", (int)sizeof(ZStream)) == 0, "inflateInit2_"); }
    bool take(const std::vector<uint8_t>& c, const uint8_t* orig, size_t n) {
        z.next_in = c.data(); z.avail_in = (uint32_t)c.size(); z.next_out = ob.data(); z.avail_out = (uint32_t)ob.size();
        const int r = iInf(&z, 2);
        const size_t got = ob.size() - z.avail_out;
        return (r == 0 || r == -5) && z.avail_in == 0 && got == n && memcmp(ob.data(), orig, n) == 0;
    }
};
static int family(int level) { return level >= 4 ? 2 : 1; }   // deflate_slow / deflate_fast (level 0, stored, is never used)

static std::vector<uint8_t> synth(size_t n, uint32_t seed) {   // compressible, entity-like text when no save is given
    static const char* words[] = { "stonehearth:", "entity", "mob", "position", "uri", "component", "inventory", "lua", "data", "item", "x", "y", "z", "true", "false" };
    std::vector<uint8_t> v; v.reserve(n);
    uint32_t s = seed * 2654435761u + 1;
    while (v.size() < n) {
        s = s * 1664525u + 1013904223u;
        const char* w = words[(s >> 16) % 15];
        v.insert(v.end(), w, w + strlen(w));
        char num[16]; const int k = snprintf(num, sizeof(num), "%u,", (s >> 8) % 4096);
        v.insert(v.end(), num, num + k);
    }
    v.resize(n);
    return v;
}

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: join_zlib_test.exe <stonehearthd.dll COPY> [server_state.bin net_frames.bin] [--quick | --full]\n"); return 2; }
    QueryPerformanceFrequency(&g_qpf);
    bool quick = false, full = false; std::vector<const char*> files;
    for (int i = 2; i < argc; i++) { if (!strcmp(argv[i], "--quick")) quick = true; else if (!strcmp(argv[i], "--full")) full = true; else files.push_back(argv[i]); }
    wchar_t wdll[MAX_PATH]; MultiByteToWideChar(CP_ACP, 0, argv[1], -1, wdll, MAX_PATH);
    HMODULE h = LoadLibraryExW(wdll, nullptr, DONT_RESOLVE_DLL_REFERENCES);
    if (!h) { printf("cannot map the engine DLL copy (%lu)\n", GetLastError()); return 2; }
    uint8_t* base = (uint8_t*)h;
    dInit = (deflateInit2_t)(base + 0x1129D80); dParams = (deflateParams_t)(base + jz::kRvaDeflateParams);
    iInit = (inflateInit2_t)(base + 0x112D800); iInf = (inflate_t)(base + 0x112B660);
    engDeflateBuffer = (jz::deflate_buffer_t)(base + jz::kRvaDeflateBuffer); engParams = (jz::deflate_params_t)(base + jz::kRvaDeflateParams);

    part_a(base);
    part_b();

    // ---- C. payload: the save's join burst (framed as the streamer frames it, cut as Push cuts) or a synthetic one
    printf("C. the engine's DeflateBuffer through deflate_buffer, one stream per case%s\n", quick ? " (quick)" : (full ? " (full burst)" : ""));
    std::vector<std::vector<uint8_t>> bufs;           // 16 MB-class send buffers
    std::vector<std::vector<uint8_t>> steadyOwn; std::vector<std::pair<const uint8_t*, uint32_t>> steady;
    std::vector<uint8_t> ss, cap;
    if (files.size() >= 2) {
        ss = read_file(files[0]); cap = read_file(files[1]);
        CHECK(!ss.empty() && !cap.empty(), "read %s and %s", files[0], files[1]);
        size_t p = 0;
        auto rd32 = [&](uint32_t& v) { if (p + 4 > ss.size()) return false; memcpy(&v, &ss[p], 4); p += 4; return true; };
        auto vlen = [](uint64_t v) { size_t n = 1; while (v >= 0x80) { v >>= 7; n++; } return n; };
        auto put = [](std::vector<uint8_t>& o, uint64_t v) { while (v >= 0x80) { o.push_back((uint8_t)(v | 0x80)); v >>= 7; } o.push_back((uint8_t)v); };
        uint32_t hdr = 0, allocN = 0, count = 0;
        if (rd32(hdr) && (p += hdr) <= ss.size() && rd32(allocN) && p + allocN <= ss.size()) {
            auto push = [&](const uint8_t* m, size_t n, const uint8_t* pre, size_t pn) {   // Push 0x6A0D20: a new buffer when size + 8 does not fit
                const size_t total = pn + n;
                if (bufs.empty() || kBuf - bufs.back().size() < total + 8) { bufs.emplace_back(); bufs.back().reserve(kBuf); }
                auto& b = bufs.back(); const uint32_t len = (uint32_t)total;
                b.insert(b.end(), (const uint8_t*)&len, (const uint8_t*)&len + 4); b.insert(b.end(), pre, pre + pn); b.insert(b.end(), m, m + n);
            };
            push(&ss[p], allocN, nullptr, 0); p += allocN;
            std::vector<uint8_t> pre;
            if (rd32(count)) for (uint32_t i = 0; i < count; i++) {
                uint32_t n; if (!rd32(n) || p + n > ss.size()) break;
                pre.clear(); pre.push_back(0x08); pre.push_back(0x04); pre.push_back(0xC2); pre.push_back(0x06);
                put(pre, 1 + vlen(n) + n); pre.push_back(0x0A); put(pre, n);
                push(&ss[p], n, pre.data(), pre.size()); p += n;
            }
        }
        for (size_t q = 0; q + 8 <= cap.size();) {
            uint32_t mark, len; memcpy(&mark, &cap[q], 4); memcpy(&len, &cap[q + 4], 4);
            if (mark != 0xFFFFFFFEu || q + 8 + len > cap.size()) break;
            steady.push_back({ &cap[q + 8], len }); q += 8 + len;
        }
        ss.clear(); ss.shrink_to_fit();                 // framed into bufs; cap stays (steady points into it)
    } else {
        for (uint32_t i = 0; i < 6; i++) bufs.push_back(synth(kBuf - 4096 * (i + 1), i + 1));
        for (uint32_t i = 0; i < 400; i++) steadyOwn.push_back(synth(20000 + (i * 7919) % 90000, 1000 + i));
        for (auto& s : steadyOwn) steady.push_back({ s.data(), (uint32_t)s.size() });
        printf("  (no save given: a synthetic payload)\n");
    }
    // (only a missing payload stops here: part C runs after failures in A / B too, so it shows what it catches on its own)
    const bool payloadOk = bufs.size() >= 5 && steady.size() >= 3 * (quick ? 20 : 100);
    CHECK(payloadOk, "payload: %zu buffers, %zu steady updates", bufs.size(), steady.size());
    if (!payloadOk) { printf("\nFAIL: %lld checks, %d failures\n", g_checks, g_fail); return 1; }
    const int failAB = g_fail;
    const size_t perSeg = quick ? 20 : 100;
    const uint32_t bigN = quick ? (5u << 20) : kBuf;   // quick: 5 MB slices of the buffers (still >= 4 MB)
    auto big = [&](size_t i) { const auto& b = bufs[i]; return Chunk{ b.data(), (uint32_t)std::min<size_t>(b.size(), bigN), 'b' }; };
    std::vector<Chunk> seq;
    size_t si = 0;
    auto steadySeg = [&]() { for (size_t k = 0; k < perSeg; k++, si++) seq.push_back({ steady[si].first, steady[si].second, 's' }); };
    steadySeg();
    const size_t burst1 = full ? bufs.size() : (quick ? 2 : 3);
    for (size_t i = 0; i < burst1; i++) seq.push_back(big(i));
    seq.push_back({ bufs[bufs.size() - 3].data(), jz::kMinBytes, 'e' });            // exactly 4 MB: switched
    seq.push_back({ bufs[bufs.size() - 4].data() + 1, jz::kMinBytes - 1, 'e' });    // 4 MB - 1: not
    steadySeg();
    seq.push_back(big(bufs.size() - 1));
    if (!quick) seq.push_back(big(bufs.size() - 2));
    steadySeg();
    size_t seqBig = 0, seqIn = 0; for (const Chunk& c : seq) { seqBig += c.n >= jz::kMinBytes; seqIn += c.n; }
    printf("  sequence: %zu buffers, %.1f MB (%zu of them >= 4 MB; steady updates %zu)\n", seq.size(), seqIn / 1048576.0, seqBig, 3 * perSeg);

    std::map<std::pair<int, int>, Run> refs;           // (level, strategy) -> the never-switched stream
    auto ref = [&](int level, int strategy) -> const Run& {
        auto it = refs.find({ level, strategy });
        if (it != refs.end()) return it->second;
        Run r = run_stream(level, strategy, -1, seq);
        Client c; size_t same = 0;
        for (size_t i = 0; i < seq.size(); i++) same += c.take(r.out[i], seq[i].p, seq[i].n);
        CHECK(same == seq.size(), "reference stream %d/%d inflates (%zu of %zu)", level, strategy, same, seq.size());
        return refs.emplace(std::make_pair(level, strategy), std::move(r)).first->second;
    };
    struct Case { int n0, s0, feat; const char* what; };
    std::vector<Case> cases = {
        { 9, 0, 6, "Standard stream, join at 6 (the proposed default)" }, { 9, 0, 4, "Standard, join at 4" },
        { 9, 0, 1, "Standard, join at 1 (deflate_fast: a family switch each way)" }, { 9, 0, 9, "Standard, join at 9 (no switch: log only)" },
        { 9, 0, 0, "Standard, join_zlib_level 0 (off)" }, { 6, 0, 9, "Enhanced stream, join at 9 (upward)" },
        { 6, 0, 6, "Enhanced, join at 6 (no switch)" }, { 6, 0, 3, "Enhanced, join at 3 (family switch)" },
        { 1, 0, 6, "net_zlib_level 1 stream, join at 6 (fast -> slow -> fast)" }, { 9, 1, 6, "strategy 1 (Z_FILTERED) stream, join at 6" } };
    if (quick) cases = { cases[0], cases[2], cases[3], cases[4], cases[5], cases[9] };
    for (const Case& k : cases) {
        const Run& R = ref(k.n0, k.s0);
        Run H = run_stream(k.n0, k.s0, k.feat, seq);
        const bool sameFam = jz::on(k.feat) && family(k.feat) == family(k.n0);
        const Run* RF = (jz::on(k.feat) && k.feat != k.n0 && sameFam) ? &ref(k.feat, k.s0) : nullptr;
        Client c;
        size_t inflOk = 0, stOk = 0, msgOk = 0, callsOk = 0, bytesChecked = 0, bytesOk = 0, nSw = 0, nBig = 0;
        uint64_t sumOut = 0, burstOutH = 0, burstOutR = 0;
        bool switchedYet = false;
        for (size_t i = 0; i < seq.size(); i++) {
            const bool isBig = seq[i].n >= jz::kMinBytes;
            const bool sw = jz::on(k.feat) && isBig && k.feat != k.n0;
            nSw += sw; nBig += jz::on(k.feat) && isBig;
            inflOk += c.take(H.out[i], seq[i].p, seq[i].n);
            stOk += H.st[i] == R.st[i];
            msgOk += H.msg[i] == R.msg[i];
            callsOk += H.calls[i] == (sw ? 2 : 0);
            sumOut += H.out[i].size();
            if (isBig) { burstOutH += H.out[i].size(); burstOutR += R.out[i].size(); }
            if (sw) {
                switchedYet = true;
                if (RF) { bytesChecked++; bytesOk += H.out[i] == RF->out[i]; }
            } else if (!switchedYet || sameFam || !jz::on(k.feat)) { bytesChecked++; bytesOk += H.out[i] == R.out[i]; }
        }
        const size_t n = seq.size();
        CHECK(inflOk == n, "%s: the client inflates every buffer to the original (%zu of %zu)", k.what, inflOk, n);
        CHECK(stOk == n, "%s: level / strategy / table fields after every buffer = the never-switched stream's (%zu of %zu)", k.what, stOk, n);
        CHECK(msgOk == n, "%s: strm->msg = the never-switched stream's after every buffer (%zu of %zu)", k.what, msgOk, n);
        CHECK(callsOk == n, "%s: deflateParams twice per switched buffer, never otherwise (%zu of %zu)", k.what, callsOk, n);
        CHECK(bytesOk == bytesChecked, "%s: compressed bytes = the never-switched / all-%d stream's (%zu of %zu checked)", k.what, k.feat, bytesOk, bytesChecked);
        CHECK(H.totalIn == (uint32_t)seqIn && H.totalOut == (uint32_t)sumOut, "%s: total_in / total_out = the chunks' sums (nothing written outside them)", k.what);
        CHECK(H.t.failed == 0 && H.stop == 0 && H.t.switched == nSw && H.t.big == nBig && H.t.buffers == n, "%s: totals (switched %u of %zu, big %u of %zu, failed %u)",
              k.what, H.t.switched, nSw, H.t.big, nBig, H.t.failed);
        printf("  %-62s %2zu switched; big buffers %6.0f ms -> %6.0f ms, %6.2f MB -> %6.2f MB (%+.1f %%); bytes checked %zu/%zu\n",
               k.what, nSw, ms_of(R.bigTicks), ms_of(H.bigTicks), burstOutR / 1048576.0, burstOutH / 1048576.0,
               burstOutR ? 100.0 * ((double)burstOutH - (double)burstOutR) / (double)burstOutR : 0.0, bytesOk, bytesChecked);
    }
    printf("\n%s: %lld checks, %d failures (%d in parts A + B, %d in part C)\n", g_fail ? "FAIL" : "PASS", g_checks, g_fail, failAB, g_fail - failAB);
    return g_fail ? 1 : 0;
}

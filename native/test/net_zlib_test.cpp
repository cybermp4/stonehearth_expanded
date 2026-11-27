// Offline test for net_zlib_level (native\hook\net_zlib.h): the patch site in the REAL engine binary and the patch.
//  1. stonehearthd.dll (default C:\Dev\Stonehearth\x64\stonehearthd.dll; file offset = RVA - 0xC00 in .text):
//     - the 13 stock bytes at 0x69D446 and the mov + call after them;
//     - the call at 0x69D45A goes through its jump thunk to deflateInit2_ 0x1129D80;
//     - the SendQueue constructor 0x69D1A0 (755 bytes) holds exactly one such call;
//     - every other deflateInit2_ caller in .text is listed (not patched; none in the protocol code).
//  2. for every level 1..9: the patch decodes to (level, windowBits 15, method 8); only bytes 1, 8 and 12 change;
//     level 9 = the stock bytes.
//  3. refusals: any one-byte change of the stock bytes, levels 0 / 10 / -1.
//  4. the choice: forced (features.ini 1..9), parse_choice (user_settings.json text), decide (features.ini > benchmark
//     run > saved choice > the default Standard, user 2026-11-26), the netcomp endpoint reply "z<level>".
// Usage: net_zlib_test.exe [stonehearthd.dll]   Exit code 0 = every check passed.
#include <cstdio>
#include <cstring>
#include <vector>
#include "net_zlib.h"

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

int main(int argc, char** argv) {
    const char* path = argc > 1 ? argv[1] : "C:\\Dev\\Stonehearth\\x64\\stonehearthd.dll";
    std::vector<uint8_t> img;
    if (FILE* f = fopen(path, "rb")) { fseek(f, 0, SEEK_END); img.resize((size_t)ftell(f)); fseek(f, 0, SEEK_SET); if (fread(img.data(), 1, img.size(), f) != img.size()) img.clear(); fclose(f); }
    CHECK(!img.empty(), "read %s", path);
    auto at = [&](uint32_t rva) -> const uint8_t* { const size_t o = (size_t)rva - 0xC00; return (rva >= 0xC00 && o + 16 <= img.size()) ? img.data() + o : nullptr; };
    if (!img.empty()) {
        const uint8_t* seq = at(netz::kRvaLevelSeq);
        CHECK(seq && memcmp(seq, netz::kStock, 13) == 0, "the 13 stock bytes at 0x%X", netz::kRvaLevelSeq);
        CHECK(seq && memcmp(seq + 13, netz::kAfter, 8) == 0, "mov rcx,[rsi+90h] + call after them");
        CHECK(netz::call_goes_to_init(at), "the call at 0x%X goes to deflateInit2_ 0x%X", netz::kRvaCall, netz::kRvaDeflateInit2);
        int l, wb, m;
        CHECK(seq && netz::decode(seq, &l, &wb, &m) && l == 9 && wb == 15 && m == 8, "stock decodes to 9 / 15 / 8");
        // every E8 call in .text that reaches deflateInit2_ (directly or through one E9 thunk)
        int inCtor = 0, total = 0;
        const uint32_t textLo = 0x1000, textHi = (uint32_t)img.size() + 0xC00 - 16;
        for (uint32_t r = textLo; r < textHi && r < 0x1B00000; r++) {
            const uint8_t* c = at(r);
            if (!c || c[0] != 0xE8) continue;
            uint32_t t = r + 5 + (uint32_t)*(const int32_t*)(c + 1);
            const uint8_t* j = at(t);
            if (j && j[0] == 0xE9) t = t + 5 + (uint32_t)*(const int32_t*)(j + 1);
            if (t != netz::kRvaDeflateInit2) continue;
            total++;
            if (r >= 0x69D1A0 && r < 0x69D1A0 + 755) inCtor++;
            else printf("  (another deflateInit2_ caller at 0x%X, not patched)\n", r);
        }
        CHECK(inCtor == 1, "exactly one deflateInit2_ call in the SendQueue constructor (%d)", inCtor);
        printf("  deflateInit2_ callers in the binary: %d\n", total);
    }
    // 2. the patch for every level
    for (int level = 1; level <= 9; level++) {
        uint8_t out[13];
        CHECK(netz::make_patch(netz::kStock, level, out), "level %d: patch made", level);
        int l = 0, wb = 0, m = 0;
        CHECK(netz::decode(out, &l, &wb, &m) && l == level && wb == 15 && m == 8, "level %d decodes to %d / %d / %d", level, l, wb, m);
        int changed = 0;
        for (int i = 0; i < 13; i++) if (out[i] != netz::kStock[i]) { changed++; CHECK(i == 1 || i == 8 || i == 12, "level %d: byte %d changed", level, i); }
        if (level == 9) CHECK(changed == 0, "level 9 = the stock bytes");
    }
    // 3. refusals
    uint8_t out[13];
    for (int i = 0; i < 13; i++) {
        uint8_t bad[13]; memcpy(bad, netz::kStock, 13); bad[i] ^= 0x01;
        CHECK(!netz::make_patch(bad, 6, out), "a changed byte %d is refused", i);
    }
    CHECK(!netz::make_patch(netz::kStock, 0, out) && !netz::make_patch(netz::kStock, 10, out) && !netz::make_patch(netz::kStock, -1, out), "levels 0 / 10 / -1 refused");
    // 4. the choice ("Multiplayer compression: Enhanced / Standard")
    for (int v = -3; v <= 12; v++) CHECK(netz::forced(v) == (v >= 1 && v <= 9), "forced(%d)", v);
    struct P { const char* text; int want; } ps[] = {
        { "", -1 },
        { "{\"mods\":{\"stonehearth\":{\"stonehearth_expanded_mem_mode\":1}}}", -1 },
        { "{\"mods\":{\"stonehearth\":{\"stonehearth_expanded_net_compression\":9}}}", 9 },
        { "{\"mods\":{\"stonehearth\":{\"stonehearth_expanded_net_compression\":6}}}", 6 },
        { "{ \"stonehearth_expanded_net_compression\" :\r\n   9 ,", 9 },
        { "\"stonehearth_expanded_net_compression\": 1", -1 },      // only the two values
        { "\"stonehearth_expanded_net_compression\": 69", -1 },
        { "\"stonehearth_expanded_net_compression\": \"6\"", -1 },  // a string is not saved by the page
        { "\"stonehearth_expanded_net_compression\": true", -1 },
        { "\"stonehearth_expanded_net_compression\"", -1 },
        { "\"stonehearth_expanded_net_compression\":", -1 },
        { "\"stonehearth_expanded_net_compression_x\": 9", -1 },    // another key
        { "\"Stonehearth_expanded_net_compression\": 9", -1 },      // case matters, like the page's key
        { "\"shperf_net_compression\": 9", 9 },                     // beta 1's key (the rename, 2026-11-23)  old-name-ok
        { "\"stonehearth_expanded_net_compression\": 6, \"shperf_net_compression\": 9", 6 },   // the new key wins  old-name-ok
    };
    for (const P& p : ps) CHECK(netz::parse_choice(p.text) == p.want, "parse_choice(%s) = %d, want %d", p.text, netz::parse_choice(p.text), p.want);
    const char* from = nullptr;
    // forced in features.ini wins over everything
    for (int f = 1; f <= 9; f++) for (int nu = 0; nu < 2; nu++) for (int s : { -1, 6, 9 }) {
        from = nullptr;
        CHECK(netz::decide(f, nu != 0, s, &from) == f && from && !strcmp(from, "features.ini"), "decide(%d,%d,%d) forced", f, nu, s);
    }
    for (int f : { -1, 0, 10, -7 }) {
        for (int s : { -1, 6, 9, 3 }) {   // a benchmark run: the default, Standard, whatever is saved
            from = nullptr;
            CHECK(netz::decide(f, true, s, &from) == 9 && from && strstr(from, "benchmark"), "decide(%d,bench,%d) = 9", f, s);
        }
        // (exact reasons: with Standard as the default, a lost "saved Standard" branch would still return 9)
        from = nullptr; CHECK(netz::decide(f, false, 9, &from) == 9 && from && !strcmp(from, "Settings: Standard"), "decide(%d,saved 9) = Standard", f);
        from = nullptr; CHECK(netz::decide(f, false, 6, &from) == 6 && from && !strcmp(from, "Settings: Enhanced"), "decide(%d,saved 6) = Enhanced", f);
        from = nullptr; CHECK(netz::decide(f, false, -1, &from) == 9 && from && strstr(from, "nothing saved, Standard (the default)"), "decide(%d,nothing saved) = the default", f);
        from = nullptr; CHECK(netz::decide(f, false, 3, &from) == 9 && from && strstr(from, "nothing saved, Standard (the default)"), "decide(%d,bad saved) = the default", f);
    }
    CHECK(netz::kEnhanced == 6 && netz::kStandard == 9, "Enhanced = 6, Standard = 9 (the stock level)");
    CHECK(netz::kDefault == netz::kStandard, "the default is Standard (user 2026-11-26)");
    // the endpoint reply the page parses with /^z(\d)$/
    for (int v = 1; v <= 9; v++) { char r[16] = {}; netz::reply(v, r, sizeof(r)); char want[4] = { 'z', (char)('0' + v), 0, 0 }; CHECK(!strcmp(r, want), "reply(%d) = %s", v, r); }
    { char r[2] = { 'x', 'x' }; netz::reply(6, r, sizeof(r)); CHECK(r[0] == 'z' && r[1] == 0, "reply truncates into a small buffer"); }
    printf("%s: %d checks, %d failures\n", g_fail ? "FAIL" : "PASS", g_checks, g_fail);
    return g_fail ? 1 : 0;
}

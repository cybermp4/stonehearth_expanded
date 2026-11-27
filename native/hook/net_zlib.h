// net_zlib.h - "Multiplayer compression: Enhanced / Standard" (user decision 2026-11-22: "do a toggle for multiplayer
// compression"). The zlib level of the engine's network send queues. Only remote connections compress (Steam always,
// TCP unless the peer is 127/8 or ::1; single player never), so in practice: what a host spends per remote client
// (docs\net_stream.md section 8: on the 200 save level 9 costs 2.61 ms per tick per remote client, level 6 0.86 ms for
// +1.5 % bytes, level 1 0.45 ms for +19 %).
// Exact for the receiver (section 10, proved on a real capture with the engine's own zlib): inflate reads any level and
// gives the same bytes. Players without Expanded can join as before.
// - The choice: Settings, System tab, our "Stonehearth Expanded" block (mods\stonehearth_expanded_settings\ui\stonehearth_expanded_settings.js),
//   saved on OK as user_settings.json mods.stonehearth.stonehearth_expanded_net_compression = 6 (Enhanced) / 9 (Standard = the base
//   game, the default: user decision 2026-11-26 after the beta 2 play test, was Enhanced). Read once at start: a change
//   applies after a restart.
// - features.ini net_zlib_level: -1 = that choice decides (default), 1..9 = forced (tests). Benchmark runs
//   (SHEXP_NO_USER_SETTINGS=1) do not read the Settings: the default, Standard.
// - GET /stonehearth/ui/stonehearth_expanded_hook/netcomp (brand.h) -> "z<level>": the level this session runs, for the page's
//   "takes effect after restarting" note.
//
// The patch site: SendQueue's constructor 0x69D1A0 calls deflateInit2_ (0x1129D80, through a jump thunk) at 0x69D45A
// with (strm, level 9, method 8 = Z_DEFLATED, windowBits 15, memLevel 9, strategy 0, "1.2.8", 0x58). The compiler loads
// the level into edx and derives the method and windowBits from it:
//   0x69D446  BA 09 00 00 00     mov  edx, 9           level
//   0x69D44B  44 8D 4A 06        lea  r9d, [rdx+6]     windowBits = 15
//   0x69D44F  44 8D 42 FF        lea  r8d, [rdx-1]     method = 8
//   0x69D453  48 8B 8E 90 00 00 00  mov rcx, [rsi+90h] strm
//   0x69D45A  E8 ...             call deflateInit2_
// So the patch rewrites three bytes of those 13 (same length, same instructions): the level, and both displacements,
// 15 - L and 8 - L, so windowBits stays 15 and the method stays 8 for any level 1..9. memLevel is its own immediate
// ([rsp+20h] = 9) and stays.
#pragma once
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <cstdio>
#include <string>

namespace netz {
static const uint32_t kRvaLevelSeq = 0x69D446, kRvaCall = 0x69D45A, kRvaDeflateInit2 = 0x1129D80;
static const uint8_t kStock[13] = { 0xBA, 0x09, 0x00, 0x00, 0x00, 0x44, 0x8D, 0x4A, 0x06, 0x44, 0x8D, 0x42, 0xFF };
static const uint8_t kAfter[8] = { 0x48, 0x8B, 0x8E, 0x90, 0x00, 0x00, 0x00, 0xE8 };   // mov rcx,[rsi+90h]; call
static const int kEnhanced = 6, kStandard = 9;
static const int kDefault = kStandard;   // nothing saved (or not one of the two values), and benchmark runs

// features.ini net_zlib_level: 1..9 = forced; anything else (-1, the default) = the player's choice decides
inline bool forced(int feat) { return feat >= 1 && feat <= 9; }

// The saved choice in user_settings.json's text: "stonehearth_expanded_net_compression" : 6 / 9 (a text search: the file has
// case-duplicate keys, no JSON round trip). -1 = not saved or not one of the two values.
inline int parse_choice(const std::string& t) {
    size_t k = t.find("\"stonehearth_expanded_net_compression\"");
    if (k == std::string::npos) k = t.find("\"shperf_net_compression\"");   // old-name-ok: beta 1 key (the launcher renames it)
    if (k == std::string::npos) return -1;
    size_t p = t.find(':', k);
    if (p == std::string::npos) return -1;
    p = t.find_first_not_of(" \t\r\n", p + 1);
    if (p == std::string::npos) return -1;
    char* end; const long v = strtol(t.c_str() + p, &end, 10);
    if (end == t.c_str() + p) return -1;
    return (v == kEnhanced || v == kStandard) ? (int)v : -1;
}

// The level for this start: features.ini, a benchmark run, the saved choice (-1 = none). *from says why.
inline int decide(int feat, bool noUser, int saved, const char** from) {
    if (forced(feat)) { *from = "features.ini"; return feat; }
    if (noUser) { *from = "benchmark run: Settings not used, Standard (the default)"; return kDefault; }
    if (saved == kStandard) { *from = "Settings: Standard"; return kStandard; }
    if (saved == kEnhanced) { *from = "Settings: Enhanced"; return kEnhanced; }
    *from = "Settings: nothing saved, Standard (the default)";
    return kDefault;
}

// GET .../netcomp: "z<level>" (brand.h's small-string reply)
inline void reply(int running, char* r, size_t cap) { snprintf(r, cap, "z%d", running); }

// the 13 patched bytes for `level`; false when `cur` is not the stock sequence (then nothing may be written)
inline bool make_patch(const uint8_t cur[13], int level, uint8_t out[13]) {
    if (memcmp(cur, kStock, 13) != 0 || level < 1 || level > 9) return false;
    memcpy(out, kStock, 13);
    out[1] = (uint8_t)level;
    out[8] = (uint8_t)(int8_t)(15 - level);
    out[12] = (uint8_t)(int8_t)(8 - level);
    return true;
}

// what the sequence loads (for checks): edx = level, r9d = windowBits, r8d = method; false if it is not this shape
inline bool decode(const uint8_t s[13], int* level, int* windowBits, int* method) {
    if (s[0] != 0xBA || s[5] != 0x44 || s[6] != 0x8D || s[7] != 0x4A || s[9] != 0x44 || s[10] != 0x8D || s[11] != 0x42) return false;
    const int32_t edx = (int32_t)((uint32_t)s[1] | ((uint32_t)s[2] << 8) | ((uint32_t)s[3] << 16) | ((uint32_t)s[4] << 24));
    *level = edx;
    *windowBits = edx + (int8_t)s[8];
    *method = edx + (int8_t)s[12];
    return true;
}

// the call at kRvaCall, followed through one E9 jump thunk, goes to deflateInit2_ (image = the mapped or file bytes,
// rva_to_ptr maps an RVA into them)
template <class F> inline bool call_goes_to_init(F rva_to_ptr) {
    const uint8_t* c = rva_to_ptr(kRvaCall);
    if (!c || c[0] != 0xE8) return false;
    uint32_t t = kRvaCall + 5 + (uint32_t)*(const int32_t*)(c + 1);
    const uint8_t* j = rva_to_ptr(t);
    if (j && j[0] == 0xE9) t = t + 5 + (uint32_t)*(const int32_t*)(j + 1);
    return t == kRvaDeflateInit2;
}
}  // namespace netz

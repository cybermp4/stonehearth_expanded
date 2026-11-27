// discord_core.h - Discord Rich Presence over Discord's local pipe (RPC over IPC), with no engine dependencies, so
// native\test\discord_core_test.cpp can test all of it offline against a fake Discord pipe server.
// Design: docs\discord_presence.md (route chosen by T0, section 11.2: the plain pipe works without any login, also
// for accounts outside the app's team). Included by discord.h (hook glue) and by the test.
//
// What it does:
// - The UI script (stonehearth/ui/stonehearth_expanded/stonehearth_expanded_presence.js) sends the card's texts through the client's UI request
//   dispatcher (brand.h): GET /stonehearth/ui/stonehearth_expanded_hook/presence/<base64url of "key=value" lines>.
//   ui_update() only decodes, copies the fields under a lock and wakes the worker thread: microseconds, no I/O.
// - One background worker thread owns the pipe \\.\pipe\discord-ipc-0..9: handshake, SET_ACTIVITY on change,
//   ping/pong, clear on m=0. It starts with the hook's own start card (start_card(), discord.h install, about 3 s after
//   launch: "Starting the game"), so Discord's own detected "Playing Stonehearth" is replaced early (user, play test
//   2026-11-22). The UI's first update replaces the start card; if none comes within 5 min (the game runs without our
//   UI files), the card is cleared again.
// - Never blocks the game: all pipe I/O is overlapped with short timeouts, on the worker only. Discord not running or
//   gone: the worker tries again every 15 s (no doubling, so a restarted Discord gets the card within 15 s; ten pipe
//   names checked, nothing logged; no busy loop). Discord refusing us (a CLOSE frame during the handshake, or error
//   4006): presence stops for this session and the UI is told ("auth").
// - Rate: an update goes out only when the card changed; at most one per 15 s in steady state, a screen change
//   (menu / loading / game) may go after 5 s, and never more than 3 in 20 s (Discord's limit is 5 per 20 s).
// - Sends ONLY to the local Discord app. No network code. Multiplayer stays on Steam (doc section 6, rule).
// - Join through Discord (doc sections 6.3, 11.3, 15), only with cfg.joinEnabled (the hook's discord_join switch: its
//   default in stonehearth_expanded.cpp, ON since beta 3; discord_join=0 in features.user.ini turns it off). Host: the
//   join secret "1.<Steam ID>.<token>" comes from the engine's
//   own Steam connect string (discord.h reads it on the main thread) and is put on the card only while the UI says
//   Join may be offered (j=1: host, room left, the player's setting) and the engine advertises its game; the host
//   accepts with Discord's own "Invite to Join" (DP8: no game prompt). Joiner: SUBSCRIBE ACTIVITY_JOIN; a valid secret
//   is handed to discord.h, which passes it to the game's own Steam join. Never logged (a secret names a Steam ID).
//   Only on a pipe this Windows account made (join_pipe_trusted): on another account's pipe, presence without Join.
//   With joinEnabled off: no SUBSCRIBE, no secret, exactly as before.
// - The card has one button, "Get Stonehearth Expanded", linking to the project page (kModPageUrl, below); while Join
//   is offered the button is left out [H: Discord may refuse buttons next to a join secret; the join test checks it].
#pragma once
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <limits.h>
#include <string>
#include <vector>
#pragma comment(lib, "advapi32.lib")   // the pipe's owner, the token (join_pipe_trusted)

namespace dsc {

static const char kAppId[] = "1573878851996483634";      // "Stonehearth Expanded" (developer portal; public, not a secret)
static const char kLargeImage[] = "expanded_logo_small";  // art asset key: the Stonehearth Expanded logo (user, 2026-11-23)
static const char kSmallLogo[] = "logo";                  // the "S" (user's first asset): the small image where no weather is
                                                          // shown (start card here; main menu / loading from the UI script)
static const size_t kMaxText = 128;                       // Discord's limit for details / state / hover texts (characters)

// The card's one button (DP7): the project page. THE ONE PLACE for this link: once the Nexus Mods page is public, put
// its URL here instead (user, 2026-11-22: GitHub now, Nexus later), rebuild the hook. Discord: label up to 32
// characters, URL up to 512, http(s) only. Others see the button on your card; Discord asks them before opening it.
static const char kModPageLabel[] = "Get Stonehearth Expanded";
static const char kModPageUrl[] = "https://github.com/cybermp4/stonehearth_expanded";
static_assert(sizeof(kModPageLabel) - 1 <= 32, "Discord: a button label has at most 32 characters");
static_assert(sizeof(kModPageUrl) - 1 <= 512, "Discord: a button URL has at most 512 characters");

struct Config {
    const wchar_t* pipePrefix = L"\\\\.\\pipe\\discord-ipc-";   // + 0..9
    DWORD retryMs = 15000;                                // Discord not found / gone: try again this often (no doubling)
    DWORD startCardTimeoutMs = 300000;                    // the start card with no UI update after this long: cleared
    DWORD ioTimeoutMs = 2000;                             // one write / read
    DWORD readyTimeoutMs = 5000;                          // handshake -> READY
    DWORD replyTimeoutMs = 3000;                          // SET_ACTIVITY -> its reply
    DWORD steadyMs = 15000, urgentMs = 5000;              // minimum spacing of updates (urgent = the screen changed)
    DWORD windowMs = 20000; int windowMax = 3;            // and never more than windowMax in windowMs
    DWORD idleCheckMs = 15000;                            // connected and nothing to send: look at the pipe this often
    bool joinEnabled = false;                             // discord_join=1: join secrets + ACTIVITY_JOIN (set before the worker starts)
    bool testUntrustedPipe = false;                       // test only: treat every pipe as another account's (join_pipe_trusted)
};

static void (*g_log)(const char* fmt, ...) = nullptr;     // set by the glue (hook: logf; test: printf)
#define DSC_LOG(...) do { if (::dsc::g_log) ::dsc::g_log(__VA_ARGS__); } while (0)

// ---------------------------------------------------------------- pure helpers (unit-tested)

// JSON string escaping (RFC 8259); UTF-8 passes through unchanged.
static std::string json_esc(const std::string& s) {
    std::string o; o.reserve(s.size() + 8);
    for (unsigned char c : s) {
        switch (c) {
            case '"': o += "\\\""; break;
            case '\\': o += "\\\\"; break;
            case '\n': o += "\\n"; break;
            case '\r': o += "\\r"; break;
            case '\t': o += "\\t"; break;
            default:
                if (c < 0x20) { char b[8]; snprintf(b, sizeof(b), "\\u%04x", c); o += b; }
                else o += (char)c;
        }
    }
    return o;
}

// Cut to at most maxBytes without splitting a UTF-8 sequence, and drop invalid bytes / control characters, so the
// JSON we send is always valid UTF-8 whatever the UI sent. (maxBytes 128 also keeps it within Discord's 128 characters.)
static std::string utf8_clean(const std::string& s, size_t maxBytes) {
    std::string o;
    size_t i = 0;
    while (i < s.size()) {
        unsigned char c = (unsigned char)s[i];
        size_t len = c < 0x80 ? 1 : (c >> 5) == 0x6 ? 2 : (c >> 4) == 0xE ? 3 : (c >> 3) == 0x1E ? 4 : 0;
        if (len == 0 || i + len > s.size()) { ++i; continue; }                     // invalid lead byte / cut sequence
        bool ok = true;
        for (size_t k = 1; k < len; ++k) if (((unsigned char)s[i + k] >> 6) != 0x2) { ok = false; break; }
        if (!ok) { ++i; continue; }
        if (len == 1 && c < 0x20) { ++i; continue; }                               // no control characters
        if (o.size() + len > maxBytes) break;
        o.append(s, i, len);
        i += len;
    }
    return o;
}

// base64url (RFC 4648 section 5) without padding; '=' padding is accepted. Returns false on a bad character.
static bool b64url_decode(const char* p, size_t n, std::string& out) {
    out.clear();
    uint32_t acc = 0; int bits = 0;
    for (size_t i = 0; i < n; ++i) {
        char c = p[i]; int v;
        if (c >= 'A' && c <= 'Z') v = c - 'A';
        else if (c >= 'a' && c <= 'z') v = c - 'a' + 26;
        else if (c >= '0' && c <= '9') v = c - '0' + 52;
        else if (c == '-') v = 62;
        else if (c == '_') v = 63;
        else if (c == '=') break;
        else return false;
        acc = (acc << 6) | (uint32_t)v; bits += 6;
        if (bits >= 8) { bits -= 8; out += (char)((acc >> bits) & 0xFF); }
    }
    return true;
}

// What the UI script sends (one "key=value" per line; the doc's section 5 / stonehearth_expanded_presence.js).
struct Fields {
    int mode = 1;                 // m: 0 = off (clear the card), 1 = on, 2 = on with town name (the UI applies it)
    std::string screen;           // scr: menu | load | game
    std::string details, state;   // d, s: the two text lines
    std::string largeText;        // lt: hover text of the big image
    std::string smallImage;       // si: asset key of the small image (weather), [a-z0-9_], may be empty
    std::string smallText;        // st: hover text of the small image
    int partyCur = 0, partyMax = 0;   // pc, pm: multiplayer party; pm < 2 = no party shown
    int join = 0;                     // j: 1 = the UI says Join may be offered (host, room left, the player's setting)
};

static bool key_ok(const std::string& k) {
    if (k.empty() || k.size() > 32) return false;
    for (char c : k) if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_')) return false;
    return true;
}

static bool parse_fields(const std::string& text, Fields& f) {
    Fields r;
    bool any = false;
    size_t pos = 0;
    while (pos <= text.size()) {
        size_t nl = text.find('\n', pos);
        std::string line = text.substr(pos, nl == std::string::npos ? std::string::npos : nl - pos);
        pos = nl == std::string::npos ? text.size() + 1 : nl + 1;
        size_t eq = line.find('=');
        if (eq == std::string::npos) continue;
        std::string k = line.substr(0, eq), v = line.substr(eq + 1);
        any = true;
        if (k == "m") r.mode = atoi(v.c_str());
        else if (k == "scr") r.screen = (v == "menu" || v == "load" || v == "game") ? v : std::string();
        else if (k == "d") r.details = utf8_clean(v, kMaxText);
        else if (k == "s") r.state = utf8_clean(v, kMaxText);
        else if (k == "lt") r.largeText = utf8_clean(v, kMaxText);
        else if (k == "si") r.smallImage = key_ok(v) ? v : std::string();
        else if (k == "st") r.smallText = utf8_clean(v, kMaxText);
        else if (k == "pc") r.partyCur = atoi(v.c_str());
        else if (k == "pm") r.partyMax = atoi(v.c_str());
        else if (k == "j") r.join = v == "1" ? 1 : 0;
    }
    if (!any) return false;
    if (r.mode < 0 || r.mode > 2) r.mode = 1;
    if (r.partyMax < 2 || r.partyMax > 64) { r.partyMax = 0; r.partyCur = 0; }
    else { if (r.partyCur < 1) r.partyCur = 1; if (r.partyCur > r.partyMax) r.partyCur = r.partyMax; }
    f = r;
    return true;
}

// The hook's start card (before the game's UI exists; the UI's first update replaces it).
static Fields start_fields() {
    Fields f;
    f.mode = 1; f.screen = "menu"; f.details = "Starting the game"; f.largeText = "Stonehearth Expanded";
    f.smallImage = kSmallLogo; f.smallText = "Stonehearth";
    return f;
}

// ---------------------------------------------------------------- Join (doc section 6.3; used only with joinEnabled)
// The engine's connect string <-> the join secret <-> the joiner's connect string. Everything the engine gets is
// rebuilt here from checked parts: Discord's text never reaches the engine's flag parser (a crafted secret could
// otherwise set any config key).
// An individual account's SteamID64 (universe 1, type 1, instance 1): 76561197960265728 + account id (1 .. 2^32-1),
// always 17 digits.
static bool steam_id_ok(const std::string& s) {
    if (s.size() != 17) return false;
    for (char c : s) if (c < '0' || c > '9') return false;
    const unsigned long long v = _strtoui64(s.c_str(), nullptr, 10);
    return v > 76561197960265728ULL && v <= 76561202255233023ULL;
}
static bool token_ok(const std::string& s) {              // the per-hosting token (a UUID today): letters, digits, '-'
    if (s.size() < 8 || s.size() > 64 || s[0] == '-') return false;
    for (char c : s) if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '-')) return false;
    return true;
}
// SteamHelper+0xF0, built by the engine (0x77a6c0): exactly " --multiplayer.steam.id=x<id> --multiplayer.steam.token=x<uuid>"
// (spaces around it allowed). The engine writes an "x" in front of both values: the in-game check of 2026-11-26 read the
// shape from the running game (id "x" + 17 digits, token "x" + a lowercase 8-4-4-4-12 UUID, 106 characters), and the
// engine's own join reader (0x271d70 -> 0x23caf0) erases the "x" (its constant at RVA 0x1b7cd84) before strtoull(id, 10)
// and hands the token on as it is. So the id is taken with its "x" or as bare digits and kept as the 17 digits; the token
// is kept byte for byte, "x" included (the host checks the joiner's token against its own). Anything else (another flag,
// a missing part, two x): false = no Join offered.
static const char kEngineValuePrefix = 'x';
static bool parse_connect(const std::string& c, std::string& id, std::string& token) {
    static const char kId[] = "--multiplayer.steam.id=", kTok[] = "--multiplayer.steam.token=";
    size_t a = c.find_first_not_of(' ');
    if (a == std::string::npos || c.compare(a, sizeof(kId) - 1, kId) != 0) return false;
    a += sizeof(kId) - 1;
    size_t sp = c.find(' ', a);
    if (sp == std::string::npos) return false;
    std::string i = c.substr(a, sp - a);
    if (!i.empty() && i[0] == kEngineValuePrefix) i.erase(0, 1);   // the engine's form; bare digits are taken too
    size_t b = c.find_first_not_of(' ', sp);
    if (b == std::string::npos || c.compare(b, sizeof(kTok) - 1, kTok) != 0) return false;
    b += sizeof(kTok) - 1;
    size_t e = c.find(' ', b);
    std::string t = c.substr(b, e == std::string::npos ? std::string::npos : e - b);
    if (e != std::string::npos && c.find_first_not_of(' ', e) != std::string::npos) return false;   // nothing after it
    if (!steam_id_ok(i) || !token_ok(t)) return false;
    id = i; token = t;
    return true;
}
static std::string make_secret(const std::string& id, const std::string& token) { return "1." + id + "." + token; }
// "1.<id>.<token>" (version 1; id = the 17 digits, token as the engine wrote it, e.g. "1.<17 digits>.x<uuid>", 57
// characters), at most 128 characters (the Game SDK's secret size)
static bool parse_secret(const std::string& s, std::string& id, std::string& token) {
    if (s.size() > 128 || s.compare(0, 2, "1.") != 0) return false;
    size_t dot = s.find('.', 2);
    if (dot == std::string::npos) return false;
    std::string i = s.substr(2, dot - 2), t = s.substr(dot + 1);
    if (!steam_id_ok(i) || !token_ok(t)) return false;
    id = i; token = t;
    return true;
}
// The joiner's connect string in the engine's own form: the id with its "x" again, the token as the host wrote it, so it
// is the host's string byte for byte (a host string with a bare-digit id comes back with the "x", which the reader erases).
static std::string connect_string(const std::string& id, const std::string& token) {
    return " --multiplayer.steam.id=" + std::string(1, kEngineValuePrefix) + id + " --multiplayer.steam.token=" + token;
}
// The card offers Join: the UI says so (j=1), a party with room is shown, and the engine advertises its game (a secret).
static bool join_offered(const Fields& f, const std::string& secret) {
    return f.join == 1 && !secret.empty() && f.partyMax >= 2 && f.partyCur < f.partyMax;
}

// The activity object for SET_ACTIVITY. Texts shorter than 2 bytes are left out (Discord rejects 1-character fields).
// joinSecret: only from a Client with joinEnabled; "" = no Join (always so with the Join switch off).
static std::string activity_json(const Fields& f, uint64_t startUnix, const std::string& partyId, const std::string& joinSecret = std::string()) {
    auto field = [](std::string& a, const char* name, const std::string& v) {
        if (v.size() < 2) return;
        if (a.size() > 1) a += ',';
        a += "\""; a += name; a += "\":\""; a += json_esc(v); a += "\"";
    };
    std::string a = "{";
    field(a, "details", f.details);
    field(a, "state", f.state);
    if (a.size() > 1) a += ',';
    a += "\"timestamps\":{\"start\":" + std::to_string(startUnix) + "}";
    std::string as = "{\"large_image\":\"" + std::string(kLargeImage) + "\"";
    if (f.largeText.size() >= 2) as += ",\"large_text\":\"" + json_esc(f.largeText) + "\"";
    if (!f.smallImage.empty()) {
        as += ",\"small_image\":\"" + f.smallImage + "\"";                      // key_ok() checked: no escaping needed
        if (f.smallText.size() >= 2) as += ",\"small_text\":\"" + json_esc(f.smallText) + "\"";
    }
    as += "}";
    a += ",\"assets\":" + as;
    if (f.partyMax >= 2 && !partyId.empty())
        a += ",\"party\":{\"id\":\"" + json_esc(partyId) + "\",\"size\":[" + std::to_string(f.partyCur) + "," +
             std::to_string(f.partyMax) + "]}";
    if (!partyId.empty() && join_offered(f, joinSecret)) {
        // Join offered: the secret, and no button [H: Discord may refuse buttons next to a secret, which would lose the
        // whole card; the two-player join test checks whether both could show].
        a += ",\"secrets\":{\"join\":\"" + json_esc(joinSecret) + "\"}";
    } else {
        // the mod-page button, on every other card
        a += ",\"buttons\":[{\"label\":\"" + json_esc(kModPageLabel) + "\",\"url\":\"" + json_esc(kModPageUrl) + "\"}]";
    }
    a += ",\"instance\":false}";
    return a;
}

// Spacing of updates. allow(): may an update go out at `now` (ms)? next_ms(): how long until one may.
struct RateLimiter {
    DWORD steadyMs = 15000, urgentMs = 5000, windowMs = 20000; int windowMax = 3;
    std::vector<uint64_t> sent;                               // send times inside the window
    uint64_t last = 0; bool any = false;
    void prune(uint64_t now) {
        size_t k = 0;
        for (uint64_t t : sent) if (now - t < windowMs) sent[k++] = t;
        sent.resize(k);
    }
    uint64_t wait_ms(uint64_t now, bool urgent) {
        prune(now);
        uint64_t w = 0;
        if (any) {
            uint64_t gap = urgent ? urgentMs : steadyMs;
            if (now - last < gap) w = gap - (now - last);
        }
        if ((int)sent.size() >= windowMax) {
            uint64_t oldest = sent[0];
            for (uint64_t t : sent) if (t < oldest) oldest = t;
            uint64_t w2 = windowMs - (now - oldest);
            if (w2 > w) w = w2;
        }
        return w;
    }
    void note(uint64_t now) { prune(now); sent.push_back(now); last = now; any = true; }
};

static uint64_t unix_now() {
    FILETIME ft; GetSystemTimeAsFileTime(&ft);
    uint64_t t = ((uint64_t)ft.dwHighDateTime << 32) | ft.dwLowDateTime;
    return t / 10000000ULL - 11644473600ULL;
}

// SHEXP_DISCORD_START (set by our launcher in the game's environment: the Unix seconds of the PLAY press, also the
// start of the launcher's own "Starting the game" card). The start card and the menu card then count from it, so the
// elapsed time does not jump at the launcher -> hook handover. Only plain digits, at most 10 min old and at most
// 1 min ahead (clock skew); anything else: 0 = not used.
static uint64_t launcher_start(const wchar_t* s, uint64_t now) {
    if (!s || !*s) return 0;
    uint64_t v = 0;
    for (int i = 0; s[i]; ++i) {
        if (s[i] < L'0' || s[i] > L'9' || i >= 12) return 0;
        v = v * 10 + (uint64_t)(s[i] - L'0');
    }
    return (v + 600 >= now && v <= now + 60) ? v : 0;
}

static std::string random_id(size_t n) {
    static const char kA[] = "abcdefghijklmnopqrstuvwxyz0123456789";
    LARGE_INTEGER q; QueryPerformanceCounter(&q);
    uint64_t x = (uint64_t)q.QuadPart ^ ((uint64_t)GetCurrentProcessId() << 32) ^ 0x9E3779B97F4A7C15ULL;
    std::string s(n, 'x');
    for (size_t i = 0; i < n; ++i) { x ^= x << 13; x ^= x >> 7; x ^= x << 17; s[i] = kA[x % (sizeof(kA) - 1)]; }
    return s;   // only a party id (no secret); xorshift is enough
}

// Minimal lookups in Discord's JSON replies (we only need cmd / evt / nonce / code / message).
static bool json_str(const std::string& j, const char* key, std::string& out) {
    std::string pat = std::string("\"") + key + "\":";
    size_t p = j.find(pat);
    if (p == std::string::npos) return false;
    p += pat.size();
    while (p < j.size() && j[p] == ' ') ++p;
    if (p >= j.size() || j[p] != '"') return false;
    out.clear();
    for (size_t i = p + 1; i < j.size(); ++i) {
        if (j[i] == '\\' && i + 1 < j.size()) { out += j[i + 1]; ++i; continue; }
        if (j[i] == '"') return true;
        out += j[i];
    }
    return false;
}
static int json_int(const std::string& j, const char* key, int def) {
    std::string pat = std::string("\"") + key + "\":";
    size_t p = j.find(pat);
    if (p == std::string::npos) return def;
    return atoi(j.c_str() + p + pat.size());
}
// Text from the pipe for the log (Discord's error messages): at most `max` bytes, control characters as '?', so whatever
// is on the other end of the pipe cannot write long or fake lines into hook.log (security re-check beta 3).
static std::string log_safe(const std::string& s, size_t max = 160) {
    std::string o;
    for (size_t i = 0; i < s.size() && o.size() < max; ++i) { const unsigned char c = (unsigned char)s[i]; o += (c < 0x20 || c == 0x7F) ? '?' : (char)c; }
    if (s.size() > max) o += "...";
    return o;
}

// Join only through a pipe this Windows account (or an elevated process of it) made (security re-check beta 3).
// \\.\pipe\discord-ipc-N can be created by ANY local account while Discord is not running (or before it starts); a
// server that is not Discord could then make the game join a Steam game of its choice with no click in Discord, and
// would get the host's join secret. The owner of a pipe is the account that made it: this user, or
// BUILTIN\Administrators for what an elevated process makes (an elevated Discord). Anything else: presence still works
// on that pipe, Join does not (no SUBSCRIBE, no secret on the card, ACTIVITY_JOIN ignored).
static bool join_owner_ok(PSID owner, PSID user) {
    if (!owner || !IsValidSid(owner)) return false;
    if (user && IsValidSid(user) && EqualSid(owner, user)) return true;
    return IsWellKnownSid(owner, WinBuiltinAdministratorsSid) != FALSE;
}
static bool join_pipe_trusted(HANDLE pipe) {
    // (GetKernelObjectSecurity, not GetSecurityInfo: aclapi.h brings rpcndr.h's "#define small char" into the hook)
    union { SECURITY_DESCRIPTOR_RELATIVE hdr; unsigned char raw[1024]; } sd = {};
    DWORD need = 0;
    if (!GetKernelObjectSecurity(pipe, OWNER_SECURITY_INFORMATION, (PSECURITY_DESCRIPTOR)&sd, sizeof(sd), &need)) return false;
    PSID owner = nullptr; BOOL defaulted = FALSE;
    if (!GetSecurityDescriptorOwner((PSECURITY_DESCRIPTOR)&sd, &owner, &defaulted)) return false;
    bool ok = false;
    HANDLE tok = nullptr;
    if (OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &tok)) {
        union { TOKEN_USER tu; unsigned char raw[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE]; } u = {};
        DWORD len = 0;
        if (GetTokenInformation(tok, TokenUser, &u, sizeof(u), &len)) ok = join_owner_ok(owner, u.tu.User.Sid);
        CloseHandle(tok);
    }
    return ok;
}
// Per-event Join lines: the first 3 of each kind, then every 100th, so a pipe that floods events cannot fill the disk
static bool log_nth(LONG n) { return n <= 3 || n % 100 == 0; }

// ---------------------------------------------------------------- the client (worker thread + pipe)

enum Op : uint32_t { OP_HANDSHAKE = 0, OP_FRAME = 1, OP_CLOSE = 2, OP_PING = 3, OP_PONG = 4 };

struct Stats {                     // for the log and the test
    volatile LONG connectTries = 0, connects = 0, handshakesRefused = 0, sets = 0, clears = 0, errors = 0,
                  pings = 0, disconnects = 0, uiUpdates = 0, uiDropped = 0, startCards = 0, startCardsExpired = 0,
                  subscribes = 0, subscribeErrors = 0, joinsReceived = 0, joinsRefused = 0, joinRequests = 0;
};

class Client {
public:
    Config cfg;
    Stats st;

    // Called on the game's client thread (UI request dispatcher). Copies the fields and wakes the worker; no I/O.
    // Returns the status for the UI: "ok", "auth" (Discord refused this app; presence stopped for the session),
    // "dead" (the worker stopped after an internal error).
    const char* ui_update(const Fields& f) {
        InterlockedIncrement(&st.uiUpdates);
        // Never wait on the worker: it holds the lock only to copy a snapshot (microseconds). If it is not free after a
        // short spin (e.g. the worker died while holding it), drop this update; the UI script repeats its state every
        // 60 s and on every change, so nothing is lost for long and the game thread never blocks.
        bool got = false;
        for (int i = 0; i < 2000 && !got; ++i) { got = TryAcquireSRWLockExclusive(&lock_) != 0; if (!got) YieldProcessor(); }
        if (!got) { InterlockedIncrement(&st.uiDropped); return status(); }
        uiSeen_ = true; startCardActive_ = false;             // the UI took over from the start card
        bool screenChanged = f.screen != want_.screen;
        if (screenChanged || (f.partyMax >= 2) != (want_.partyMax >= 2)) {
            if (f.screen == "game" || want_.screen.empty() || f.screen == "menu") startUnix_ = unix_now();
            if (f.partyMax >= 2 && (want_.partyMax < 2 || screenChanged)) partyId_ = random_id(16);
            urgent_ = true;
        } else if (f.partyMax != want_.partyMax || f.partyCur != want_.partyCur || f.join != want_.join) {
            urgent_ = true;                                   // a party / Join change goes out within 5 s, not 15 (beta 2 M2)
        }
        want_ = f;
        version_++;
        ReleaseSRWLockExclusive(&lock_);
        if (f.mode != 0) start_worker();
        if (evt_) SetEvent(evt_);
        return status();
    }
    // The hook's own first card (discord.h install, on the hook's init thread, ~3 s after launch; not the game thread):
    // starts the worker and shows `f` until the UI's first update. Ignored once the UI has sent anything. Cleared again
    // if no UI update comes within cfg.startCardTimeoutMs. startUnix: the launcher's PLAY time (launcher_start), 0 = now.
    void start_card(const Fields& f, uint64_t startUnix = 0) {
        AcquireSRWLockExclusive(&lock_);                      // the worker holds it for microseconds only
        if (uiSeen_) { ReleaseSRWLockExclusive(&lock_); return; }
        want_ = f;
        startUnix_ = startUnix ? startUnix : unix_now();      // the elapsed time counts from here (the menu keeps it)
        urgent_ = true;
        version_++;
        startCardAt_ = GetTickCount64(); startCardActive_ = true;
        ReleaseSRWLockExclusive(&lock_);
        InterlockedIncrement(&st.startCards);
        start_worker();
        if (evt_) SetEvent(evt_);
    }
    // "okj" = presence works and the Join switch is on (the UI then shows the "Join through Discord" row)
    const char* status() const { return dead_ ? "dead" : (authFailed_ ? "auth" : (cfg.joinEnabled ? "okj" : "ok")); }
    bool connected() const { return pipe_ != INVALID_HANDLE_VALUE; }

    // ---- Join (cfg.joinEnabled only)
    // Called with a validated Steam ID + token when Discord hands this game a join (the worker thread). Set before the
    // worker starts. The receiver must copy and return at once.
    void (*onJoin)(const std::string& steamId, const std::string& token) = nullptr;
    // The host's current join secret ("" = the engine does not advertise its game: no Join). From the main thread
    // (discord.h, about twice a second when it changed); copies and wakes the worker, no I/O.
    void set_join_secret(const std::string& s) {
        if (!cfg.joinEnabled) return;
        AcquireSRWLockExclusive(&lock_);
        bool changed = s != joinSecret_;
        if (changed) { joinSecret_ = s; version_++; urgent_ = true; }
        ReleaseSRWLockExclusive(&lock_);
        if (changed && evt_) SetEvent(evt_);
    }
    // The UI has reported a shell screen (title, mods, ...: scr=menu), not the start card and not a game.
    bool ui_at_title() {
        AcquireSRWLockShared(&lock_);
        bool r = uiSeen_ && want_.screen == "menu" && want_.mode != 0;
        ReleaseSRWLockShared(&lock_);
        return r;
    }

    // Test / shutdown helper: stop the worker (sends a clear if connected) and wait up to waitMs.
    void stop(DWORD waitMs) {
        stopping_ = true;
        if (evt_) SetEvent(evt_);
        if (thread_) { WaitForSingleObject(thread_, waitMs); CloseHandle(thread_); thread_ = nullptr; }
    }
    ~Client() { stop(3000); if (evt_) CloseHandle(evt_); }

private:
    SRWLOCK lock_ = SRWLOCK_INIT;
    Fields want_;                        // what the UI wants shown (under lock_)
    uint64_t version_ = 0;               // bumped on every ui_update (under lock_)
    uint64_t startUnix_ = unix_now();    // timer start (under lock_): game start, then each menu / game switch
    std::string partyId_;                // random per hosted session (under lock_)
    std::string joinSecret_;             // the host's join secret, "" = none (under lock_; joinEnabled only)
    bool urgent_ = false;                // the screen changed since the last send (under lock_)
    bool uiSeen_ = false;                // the UI has sent an update (under lock_)
    bool startCardActive_ = false;       // the start card is showing, no UI update yet (under lock_)
    uint64_t startCardAt_ = 0;           // when start_card() ran (GetTickCount64, under lock_)
    HANDLE evt_ = nullptr, thread_ = nullptr;
    volatile LONG started_ = 0;
    volatile bool stopping_ = false, authFailed_ = false, dead_ = false;
    HANDLE pipe_ = INVALID_HANDLE_VALUE;
    HANDLE ioEvt_ = nullptr;
    int nonce_ = 0;
    std::string lastSent_;               // activity JSON Discord last accepted ("" = nothing / cleared)
    bool clearedSent_ = true;
    RateLimiter rate_;
    uint64_t nextTry_ = 0;
    uint64_t lastErrLog_ = 0;
    bool subsLogged_ = false, joinCardLogged_ = false;   // worker only: the two Join lines are logged once per session
    bool joinPipe_ = false;              // worker only: Join on this connection (joinEnabled + the pipe is this account's)
    bool untrustedLogged_ = false;       // worker only: "another account's pipe" logged once per session

    void start_worker() {
        if (InterlockedCompareExchange(&started_, 1, 0) != 0) return;
        evt_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
        rate_.steadyMs = cfg.steadyMs; rate_.urgentMs = cfg.urgentMs; rate_.windowMs = cfg.windowMs; rate_.windowMax = cfg.windowMax;
        thread_ = CreateThread(nullptr, 64 * 1024, &Client::thread_main, this, STACK_SIZE_PARAM_IS_A_RESERVATION, nullptr);
        if (thread_) SetThreadPriority(thread_, THREAD_PRIORITY_BELOW_NORMAL);
        else { dead_ = true; DSC_LOG("discord: could not start the worker thread (%lu) - presence off", GetLastError()); }
    }

    static DWORD WINAPI thread_main(LPVOID p) {
        Client* c = (Client*)p;
        __try { c->run(); }
        __except (EXCEPTION_EXECUTE_HANDLER) {
            c->dead_ = true;
            DSC_LOG("discord: the worker hit exception 0x%08lX and stopped - presence off for this session (the game is not affected)",
                    GetExceptionCode());
        }
        return 0;
    }

    static uint64_t now_ms() { return GetTickCount64(); }

    // ---- overlapped pipe I/O with timeouts (worker thread only)
    bool io_wait(OVERLAPPED& ov, BOOL started, DWORD timeoutMs, DWORD& done) {
        if (!started && GetLastError() != ERROR_IO_PENDING) return false;
        if (WaitForSingleObject(ov.hEvent, timeoutMs) != WAIT_OBJECT_0) {
            CancelIoEx(pipe_, &ov);
            GetOverlappedResult(pipe_, &ov, &done, TRUE);        // let the cancel finish before ov goes away
            return false;
        }
        return GetOverlappedResult(pipe_, &ov, &done, FALSE) != 0;
    }
    bool write_all(const void* data, DWORD n) {
        const char* p = (const char*)data;
        while (n) {
            OVERLAPPED ov = {}; ov.hEvent = ioEvt_; ResetEvent(ioEvt_);
            DWORD done = 0;
            BOOL r = WriteFile(pipe_, p, n, nullptr, &ov);
            if (!io_wait(ov, r, cfg.ioTimeoutMs, done) || done == 0) return false;
            p += done; n -= done;
        }
        return true;
    }
    bool read_all(void* dst, DWORD n, DWORD timeoutMs) {
        char* p = (char*)dst;
        while (n) {
            OVERLAPPED ov = {}; ov.hEvent = ioEvt_; ResetEvent(ioEvt_);
            DWORD done = 0;
            BOOL r = ReadFile(pipe_, p, n, nullptr, &ov);
            if (!io_wait(ov, r, timeoutMs, done) || done == 0) return false;
            p += done; n -= done;
        }
        return true;
    }
    bool send_frame(uint32_t op, const std::string& json) {
        std::string buf(8 + json.size(), '\0');
        uint32_t hdr[2] = { op, (uint32_t)json.size() };
        memcpy(&buf[0], hdr, 8);
        memcpy(&buf[8], json.data(), json.size());
        return write_all(buf.data(), (DWORD)buf.size());
    }
    // 1 = a frame was read, 0 = none within timeoutMs, -1 = pipe broken / bad frame
    int read_frame(uint32_t& op, std::string& json, DWORD timeoutMs) {
        uint64_t end = now_ms() + timeoutMs;
        for (;;) {
            DWORD avail = 0;
            if (!PeekNamedPipe(pipe_, nullptr, 0, nullptr, &avail, nullptr)) return -1;
            if (avail >= 8) break;
            if (now_ms() >= end) return 0;
            Sleep(10);                                       // worker thread only; short polls while a reply is due
        }
        uint32_t hdr[2];
        if (!read_all(hdr, 8, cfg.ioTimeoutMs) || hdr[1] > 64 * 1024) return -1;
        op = hdr[0];
        json.assign(hdr[1], '\0');
        if (hdr[1] && !read_all(&json[0], hdr[1], cfg.ioTimeoutMs)) return -1;
        return 1;
    }

    void disconnect(const char* why) {
        if (pipe_ == INVALID_HANDLE_VALUE) return;
        CloseHandle(pipe_);
        pipe_ = INVALID_HANDLE_VALUE;
        lastSent_.clear();
        InterlockedIncrement(&st.disconnects);
        DSC_LOG("discord: disconnected (%s)", why);
    }

    // A frame that is not the reply we wait for. Returns false if the connection must close.
    bool handle_other(uint32_t op, const std::string& j) {
        if (op == OP_PING) { InterlockedIncrement(&st.pings); return send_frame(OP_PONG, j); }
        if (op == OP_CLOSE) {
            std::string msg; json_str(j, "message", msg);
            DSC_LOG("discord: Discord closed the connection (code %d, \"%s\")", json_int(j, "code", -1), log_safe(msg).c_str());
            return false;
        }
        std::string evt;
        if (joinPipe_ && op == OP_FRAME && json_str(j, "evt", evt) && evt == "ACTIVITY_JOIN") {
            // a host accepted this player's Ask to Join (or invited them): data.secret. Never logged.
            std::string secret, id, token;
            if (json_str(j, "secret", secret) && parse_secret(secret, id, token) && onJoin) {
                LONG n = InterlockedIncrement(&st.joinsReceived);
                if (log_nth(n)) DSC_LOG("discord: a join came in through Discord - handed to the game (it starts at the title screen) (%ld so far)", n);
                onJoin(id, token);
            } else {
                LONG n = InterlockedIncrement(&st.joinsRefused);
                if (log_nth(n)) DSC_LOG("discord: a join came in through Discord but its secret is not a Stonehearth Expanded join - ignored (%ld so far)", n);
            }
        } else if (joinPipe_ && op == OP_FRAME && evt == "ACTIVITY_JOIN_REQUEST") {
            // someone pressed Ask to Join on this host's card; Discord shows the host its own Invite to Join (no name logged)
            LONG n = InterlockedIncrement(&st.joinRequests);
            if (log_nth(n)) DSC_LOG("discord: someone asked to join through Discord - accept with Discord's own \"Invite to Join\" (%ld so far)", n);
        }
        return true;                                         // other events / stray replies: ignored
    }

    // After READY (joinEnabled only): ACTIVITY_JOIN (this game as a joiner) and ACTIVITY_JOIN_REQUEST (this game as a
    // host: only counted and logged, never answered; the host accepts with Discord's own "Invite to Join", DP8 - the
    // T0 round where Discord showed that button had the host subscribed). An error reply is logged and presence goes on.
    bool subscribe_join() {
        static const char* kEvts[] = { "ACTIVITY_JOIN", "ACTIVITY_JOIN_REQUEST" };
        int took = 0;
        for (const char* evt : kEvts) {
            std::string n = next_nonce();
            std::string j = std::string("{\"cmd\":\"SUBSCRIBE\",\"evt\":\"") + evt + "\",\"nonce\":\"" + n + "\",\"args\":{}}";
            if (!send_frame(OP_FRAME, j)) { disconnect("write failed"); return false; }
            int r = wait_reply(n);
            if (r < 0) return false;
            if (r == 0) { InterlockedIncrement(&st.subscribeErrors); DSC_LOG("discord: Discord refused the %s subscription - Join may not work on this connection", evt); }
            else { InterlockedIncrement(&st.subscribes); ++took; }
        }
        if (took == 2 && !subsLogged_) {
            subsLogged_ = true;
            DSC_LOG("discord join: Discord took both join subscriptions (ACTIVITY_JOIN, ACTIVITY_JOIN_REQUEST)");
        }
        return true;
    }

    // Read frames until the reply with `nonce` arrives. 1 = ok, 0 = error reply (logged), -1 = connection lost.
    int wait_reply(const std::string& nonce) {
        uint64_t end = now_ms() + cfg.replyTimeoutMs;
        for (;;) {
            uint64_t now = now_ms();
            if (now >= end) { disconnect("no reply from Discord in time"); return -1; }
            uint32_t op; std::string j;
            int r = read_frame(op, j, (DWORD)(end - now));
            if (r < 0) { disconnect("pipe closed"); return -1; }
            if (r == 0) continue;
            std::string n;
            if (op == OP_FRAME && json_str(j, "nonce", n) && n == nonce) {
                std::string evt; json_str(j, "evt", evt);
                if (evt != "ERROR") return 1;
                InterlockedIncrement(&st.errors);
                int code = json_int(j, "code", -1);
                std::string msg; json_str(j, "message", msg);
                if (code == 4006) authFailed_ = true;
                if (now_ms() - lastErrLog_ > 60000 || lastErrLog_ == 0) {
                    lastErrLog_ = now_ms();
                    DSC_LOG("discord: Discord answered with error %d (\"%s\")%s", code, log_safe(msg).c_str(),
                            authFailed_ ? " - not authorised: presence off for this session" : "");
                }
                return 0;
            }
            if (!handle_other(op, j)) { disconnect("closed by Discord"); return -1; }
        }
    }

    bool connect_and_handshake() {
        InterlockedIncrement(&st.connectTries);
        for (int i = 0; i < 10 && !stopping_; ++i) {
            wchar_t name[96]; swprintf_s(name, L"%s%d", cfg.pipePrefix, i);
            // SECURITY_IDENTIFICATION: whatever serves the pipe may learn who we are, but cannot act as us (the default
            // would let a server - with Join, one that is not Discord - impersonate the player; Discord never does)
            HANDLE h = CreateFileW(name, GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING,
                                   FILE_FLAG_OVERLAPPED | SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, nullptr);
            if (h == INVALID_HANDLE_VALUE) continue;
            pipe_ = h;
            joinPipe_ = cfg.joinEnabled && !cfg.testUntrustedPipe && join_pipe_trusted(h);   // before any frame is read
            if (cfg.joinEnabled && !joinPipe_ && !untrustedLogged_) {
                untrustedLogged_ = true;
                DSC_LOG("discord join: the Discord pipe was not made by this Windows account - Join off on it (presence goes on)");
            }
            std::string hs = std::string("{\"v\":1,\"client_id\":\"") + kAppId + "\"}";
            if (!send_frame(OP_HANDSHAKE, hs)) { disconnect("handshake write failed"); continue; }
            uint64_t end = now_ms() + cfg.readyTimeoutMs;
            for (;;) {
                uint64_t now = now_ms();
                if (now >= end) { disconnect("no READY from Discord"); break; }
                uint32_t op; std::string j;
                int r = read_frame(op, j, (DWORD)(end - now));
                if (r < 0) { disconnect("pipe closed during the handshake"); break; }
                if (r == 0) continue;
                if (op == OP_CLOSE) {
                    std::string msg; json_str(j, "message", msg);
                    int code = json_int(j, "code", -1);
                    InterlockedIncrement(&st.handshakesRefused);
                    authFailed_ = true;                          // refused (bad app id / not allowed): not again this session
                    DSC_LOG("discord: Discord refused the connection (code %d, \"%s\") - presence off for this session",
                            code, log_safe(msg).c_str());
                    disconnect("refused");
                    return false;
                }
                std::string evt;
                if (op == OP_FRAME && json_str(j, "evt", evt) && evt == "READY") {
                    InterlockedIncrement(&st.connects);
                    DSC_LOG("discord: connected to the Discord app (pipe %d)", i);
                    return true;
                }
                if (op == OP_PING && !send_frame(OP_PONG, j)) { disconnect("pong failed"); break; }
            }
        }
        return false;
    }

    std::string next_nonce() { return std::to_string(++nonce_); }

    bool send_activity(const std::string& activity) {        // "" = clear
        std::string n = next_nonce();
        std::string j = "{\"cmd\":\"SET_ACTIVITY\",\"nonce\":\"" + n + "\",\"args\":{\"pid\":" +
                        std::to_string(GetCurrentProcessId());
        if (!activity.empty()) j += ",\"activity\":" + activity;
        j += "}}";
        if (!send_frame(OP_FRAME, j)) { disconnect("write failed"); return false; }
        int r = wait_reply(n);
        if (r < 0) return false;
        if (activity.empty()) InterlockedIncrement(&st.clears); else InterlockedIncrement(&st.sets);
        if (r == 1 && !joinCardLogged_ && activity.find("\"secrets\":{\"join\":") != std::string::npos) {
            joinCardLogged_ = true;                           // (never the secret itself)
            DSC_LOG("discord join: Discord took the card with a join secret - Ask to Join can show on it");
        }
        lastSent_ = activity;                                 // also after an error reply: not resent until it changes
        clearedSent_ = activity.empty();
        return true;
    }

    // Read whatever Discord sent meanwhile (pings, stray events) without waiting; at most 256 frames per pass, so a pipe
    // that floods frames cannot keep the worker from its own work (the rest is read on the next pass).
    bool drain() {
        for (int k = 0; k < 256; ++k) {
            DWORD avail = 0;
            if (!PeekNamedPipe(pipe_, nullptr, 0, nullptr, &avail, nullptr)) { disconnect("pipe closed"); return false; }
            if (avail < 8) return true;
            uint32_t op; std::string j;
            if (read_frame(op, j, 0) < 0) { disconnect("pipe closed"); return false; }
            if (!handle_other(op, j)) { disconnect("closed by Discord"); return false; }
        }
        return true;
    }

    void run() {
        ioEvt_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
        DWORD waitMs = 0;
        for (;;) {
            if (waitMs) WaitForSingleObject(evt_, waitMs);
            if (stopping_) {
                if (pipe_ != INVALID_HANDLE_VALUE && !clearedSent_) send_activity("");
                disconnect("stopping");
                return;
            }
            Fields f; uint64_t start; std::string party, secret; bool urgent, expired = false;
            AcquireSRWLockExclusive(&lock_);
            if (startCardActive_ && GetTickCount64() - startCardAt_ >= cfg.startCardTimeoutMs) {
                startCardActive_ = false;                     // no UI update after the start card: clear it again
                want_.mode = 0;
                expired = true;
            }
            f = want_; start = startUnix_; party = partyId_; urgent = urgent_; secret = cfg.joinEnabled ? joinSecret_ : std::string();
            ReleaseSRWLockExclusive(&lock_);
            if (expired) {
                InterlockedIncrement(&st.startCardsExpired);
                DSC_LOG("discord: no update from the game's UI %lu s after the start card - card cleared (is the UI's "
                        "presence script missing?)", (unsigned long)(cfg.startCardTimeoutMs / 1000));
            }

            if (authFailed_) { disconnect("not authorised"); waitMs = INFINITE; continue; }
            if (f.mode == 0) {                                // the player turned it off: clear and let go of the pipe
                if (pipe_ != INVALID_HANDLE_VALUE) { if (!clearedSent_) send_activity(""); disconnect("presence turned off"); }
                waitMs = INFINITE;
                continue;
            }
            if (pipe_ == INVALID_HANDLE_VALUE) {
                uint64_t now = now_ms();
                if (now < nextTry_) { waitMs = (DWORD)(nextTry_ - now); continue; }
                if (!connect_and_handshake()) {
                    if (authFailed_) { waitMs = INFINITE; continue; }
                    nextTry_ = now_ms() + cfg.retryMs;          // every 15 s, no doubling (user, play test 2026-11-22)
                    waitMs = cfg.retryMs;
                    continue;
                }
                clearedSent_ = true;
                lastSent_.clear();
                if (joinPipe_ && !subscribe_join()) { nextTry_ = now_ms() + cfg.retryMs; waitMs = cfg.retryMs; continue; }
            }
            if (!drain()) { waitMs = cfg.retryMs; nextTry_ = now_ms() + cfg.retryMs; continue; }

            std::string act = activity_json(f, start, party, joinPipe_ ? secret : std::string());   // the secret only to this account's pipe
            if (act == lastSent_) { waitMs = cfg.idleCheckMs; continue; }
            uint64_t w = rate_.wait_ms(now_ms(), urgent);
            if (w > 0) { waitMs = (DWORD)w; continue; }
            rate_.note(now_ms());
            if (urgent) { AcquireSRWLockExclusive(&lock_); urgent_ = false; ReleaseSRWLockExclusive(&lock_); }
            if (!send_activity(act)) { nextTry_ = now_ms() + cfg.retryMs; waitMs = cfg.retryMs; continue; }
            waitMs = 1;                                       // look again at once: the UI may have sent more meanwhile
        }
    }
};

}   // namespace dsc

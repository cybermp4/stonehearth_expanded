// discord_core.h - Discord Rich Presence over Discord's local pipe (RPC over IPC), with no engine dependencies, so
// native\test\discord_core_test.cpp can test all of it offline against a fake Discord pipe server.
// Design: docs\discord_presence.md (route chosen by T0, section 11.2: the plain pipe works without any login, also
// for accounts outside the app's team). Included by discord.h (hook glue) and by the test.
//
// What it does:
// - The UI script (stonehearth/ui/shperf/shperf_presence.js) sends the card's texts through the client's UI request
//   dispatcher (brand.h): GET /stonehearth/ui/shperf_hook_only/presence/<base64url of "key=value" lines>.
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
// - Sends ONLY to the local Discord app. No network code. Multiplayer stays on Steam (doc section 6, rule); Join is
//   not in this version (it comes after a real two-player join test): no join secret, no join events.
// - The card has one button, "Get Stonehearth Expanded", linking to the project page (kModPageUrl, below).
#pragma once
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <string>
#include <vector>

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

// What the UI script sends (one "key=value" per line; the doc's section 5 / shperf_presence.js).
struct Fields {
    int mode = 1;                 // m: 0 = off (clear the card), 1 = on, 2 = on with town name (the UI applies it)
    std::string screen;           // scr: menu | load | game
    std::string details, state;   // d, s: the two text lines
    std::string largeText;        // lt: hover text of the big image
    std::string smallImage;       // si: asset key of the small image (weather), [a-z0-9_], may be empty
    std::string smallText;        // st: hover text of the small image
    int partyCur = 0, partyMax = 0;   // pc, pm: multiplayer party; pm < 2 = no party shown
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

// The activity object for SET_ACTIVITY. Texts shorter than 2 bytes are left out (Discord rejects 1-character fields).
static std::string activity_json(const Fields& f, uint64_t startUnix, const std::string& partyId) {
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
    // The mod-page button, on every card. No join secret is ever sent in this version (Join is gated off until a real
    // two-player join test, DP8; the UI's j= line is not read here). [H] Whether Discord still shows a button next to
    // a join secret is checked before Join ships (doc section 11.3).
    a += ",\"buttons\":[{\"label\":\"" + json_esc(kModPageLabel) + "\",\"url\":\"" + json_esc(kModPageUrl) + "\"}]";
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

// ---------------------------------------------------------------- the client (worker thread + pipe)

enum Op : uint32_t { OP_HANDSHAKE = 0, OP_FRAME = 1, OP_CLOSE = 2, OP_PING = 3, OP_PONG = 4 };

struct Stats {                     // for the log and the test
    volatile LONG connectTries = 0, connects = 0, handshakesRefused = 0, sets = 0, clears = 0, errors = 0,
                  pings = 0, disconnects = 0, uiUpdates = 0, uiDropped = 0, startCards = 0, startCardsExpired = 0;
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
    const char* status() const { return dead_ ? "dead" : (authFailed_ ? "auth" : "ok"); }
    bool connected() const { return pipe_ != INVALID_HANDLE_VALUE; }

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
            DSC_LOG("discord: Discord closed the connection (code %d, \"%s\")", json_int(j, "code", -1), msg.c_str());
            return false;
        }
        return true;                                         // events / stray replies: ignored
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
                    DSC_LOG("discord: Discord answered with error %d (\"%s\")%s", code, msg.c_str(),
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
            HANDLE h = CreateFileW(name, GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, FILE_FLAG_OVERLAPPED, nullptr);
            if (h == INVALID_HANDLE_VALUE) continue;
            pipe_ = h;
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
                            code, msg.c_str());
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
        lastSent_ = activity;                                 // also after an error reply: not resent until it changes
        clearedSent_ = activity.empty();
        return true;
    }

    // Read whatever Discord sent meanwhile (pings, stray events) without waiting.
    bool drain() {
        for (;;) {
            DWORD avail = 0;
            if (!PeekNamedPipe(pipe_, nullptr, 0, nullptr, &avail, nullptr)) { disconnect("pipe closed"); return false; }
            if (avail < 8) return true;
            uint32_t op; std::string j;
            if (read_frame(op, j, 0) < 0) { disconnect("pipe closed"); return false; }
            if (!handle_other(op, j)) { disconnect("closed by Discord"); return false; }
        }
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
            Fields f; uint64_t start; std::string party; bool urgent, expired = false;
            AcquireSRWLockExclusive(&lock_);
            if (startCardActive_ && GetTickCount64() - startCardAt_ >= cfg.startCardTimeoutMs) {
                startCardActive_ = false;                     // no UI update after the start card: clear it again
                want_.mode = 0;
                expired = true;
            }
            f = want_; start = startUnix_; party = partyId_; urgent = urgent_;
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
            }
            if (!drain()) { waitMs = cfg.retryMs; nextTry_ = now_ms() + cfg.retryMs; continue; }

            std::string act = activity_json(f, start, party);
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

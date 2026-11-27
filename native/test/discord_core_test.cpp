// discord_core_test.cpp - offline test of native\hook\discord_core.h (Discord Rich Presence). No Discord, no game, no
// network: an in-process fake Discord plays the other end of a pipe of its own (\\.\pipe\shexp-dsc-test-0).
// Build + run: native\test\build_discord_core_test.cmd (output in native\build\discord\).
#include "../hook/discord_core.h"
#include <stdarg.h>
#include <atomic>
#include <mutex>
#include <functional>

static int g_fail = 0, g_pass = 0;
#define CHECK(cond, ...) do { if (cond) { ++g_pass; } else { ++g_fail; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

static std::mutex g_logMu; static std::string g_logAll;    // everything the client logged (no secret may be in it)
static void test_log(const char* fmt, ...) {
    char b[1024];
    va_list ap; va_start(ap, fmt); vsnprintf(b, sizeof(b), fmt, ap); va_end(ap);
    printf("    [log] %s\n", b);
    std::lock_guard<std::mutex> l(g_logMu); g_logAll += b; g_logAll += "\n";
}

static std::string b64url(const std::string& s) {
    static const char A[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    std::string o; uint32_t acc = 0; int bits = 0;
    for (unsigned char c : s) { acc = (acc << 8) | c; bits += 8; while (bits >= 6) { bits -= 6; o += A[(acc >> bits) & 63]; } }
    if (bits) o += A[(acc << (6 - bits)) & 63];
    return o;
}

// ------------------------------------------------------------------ unit tests of the pure helpers
static void unit_tests() {
    printf("unit tests\n");
    CHECK(dsc::json_esc("a\"b\\c\n\x01") == "a\\\"b\\\\c\\n\\u0001", "json_esc");
    // utf8_clean: keeps valid UTF-8, drops control / invalid bytes, cuts on a character boundary
    CHECK(dsc::utf8_clean("Oakvale \xC3\x9C" "ber", 128) == "Oakvale \xC3\x9C" "ber", "utf8 keep");
    CHECK(dsc::utf8_clean("a\x01" "b\xFF" "c", 128) == "abc", "utf8 drop control + invalid");
    CHECK(dsc::utf8_clean("ab\xC3\x9C", 3) == "ab", "utf8 cut on boundary");
    CHECK(dsc::utf8_clean("ab\xC3", 128) == "ab", "utf8 truncated sequence dropped");
    std::string longs(300, 'x');
    CHECK(dsc::utf8_clean(longs, 128).size() == 128, "utf8 max 128");
    std::string out;
    CHECK(dsc::b64url_decode("SGVsbG8", 7, out) && out == "Hello", "b64 Hello");
    CHECK(dsc::b64url_decode(b64url("\xC2\xB7?>~").c_str(), b64url("\xC2\xB7?>~").size(), out) && out == "\xC2\xB7?>~", "b64 roundtrip");
    CHECK(!dsc::b64url_decode("ab+c", 4, out), "b64 rejects '+'");

    dsc::Fields f;
    std::string p = "m=2\nscr=game\nd=34 hearthlings \xC2\xB7 Ascendancy\ns=Hosting \xC2\xB7 Summer, day 14\nlt=Stonehearth Expanded\n"
                    "si=rain_chilly\nst=Chilly rain\npc=2\npm=4\nj=1\nzz=ignored";   // j=1: Join wanted, but gated off
    CHECK(dsc::parse_fields(p, f), "parse ok");
    CHECK(f.mode == 2 && f.screen == "game" && f.details == "34 hearthlings \xC2\xB7 Ascendancy" && f.smallImage == "rain_chilly" &&
          f.partyCur == 2 && f.partyMax == 4, "parse fields");
    CHECK(dsc::parse_fields("pm=1\npc=1", f) && f.partyMax == 0 && f.partyCur == 0, "single player: no party");
    CHECK(dsc::parse_fields("pm=4\npc=9", f) && f.partyCur == 4, "party clamp high");
    CHECK(dsc::parse_fields("pm=4\npc=0", f) && f.partyCur == 1, "party clamp low");
    CHECK(dsc::parse_fields("si=Rain!\nscr=elsewhere\nm=7", f) && f.smallImage.empty() && f.screen.empty() && f.mode == 1, "validation");
    CHECK(!dsc::parse_fields("no equals here", f), "garbage rejected");

    dsc::Fields g; dsc::parse_fields(p, g);
    std::string a = dsc::activity_json(g, 1795318061ULL, "abc");
    CHECK(a.find("\"details\":\"34 hearthlings \xC2\xB7 Ascendancy\"") != std::string::npos, "json details: %s", a.c_str());
    CHECK(a.find("\"timestamps\":{\"start\":1795318061}") != std::string::npos, "json start in seconds");
    CHECK(a.find("\"large_image\":\"expanded_logo_small\"") != std::string::npos && a.find("\"small_image\":\"rain_chilly\"") != std::string::npos, "json assets");
    CHECK(a.find("\"party\":{\"id\":\"abc\",\"size\":[2,4]}") != std::string::npos, "json party");
    CHECK(a.find("secrets") == std::string::npos && a.find("join") == std::string::npos, "Join gated off: no join secret even with j=1");
    CHECK(a.find(std::string("\"buttons\":[{\"label\":\"Get Stonehearth Expanded\",\"url\":\"") + dsc::kModPageUrl + "\"}]") != std::string::npos,
          "json mod-page button: %s", a.c_str());
    CHECK(strncmp(dsc::kModPageUrl, "https://", 8) == 0, "mod-page URL is https");
    {   // SHEXP_DISCORD_START from the launcher
        uint64_t now = 1795318061ULL;
        CHECK(dsc::launcher_start(L"1795318001", now) == 1795318001ULL, "launcher start: 1 min old -> used");
        CHECK(dsc::launcher_start(L"1795317462", now) == 1795317462ULL, "launcher start: just under 10 min old -> used");
        CHECK(dsc::launcher_start(L"1795317000", now) == 0, "launcher start: 17 min old -> ignored");
        CHECK(dsc::launcher_start(L"1795318200", now) == 0, "launcher start: 2 min ahead -> ignored");
        CHECK(dsc::launcher_start(L"17953x8001", now) == 0 && dsc::launcher_start(L"", now) == 0 &&
              dsc::launcher_start(nullptr, now) == 0 && dsc::launcher_start(L"-1795318001", now) == 0 &&
              dsc::launcher_start(L"0001795318001", now) == 0 && dsc::launcher_start(L"1795318001 ", now) == 0,
              "launcher start: junk ignored");
        dsc::Fields sf = dsc::start_fields();
        std::string sa = dsc::activity_json(sf, 1795318001ULL, "");
        CHECK(sa == "{\"details\":\"Starting the game\",\"timestamps\":{\"start\":1795318001},\"assets\":{\"large_image\":\"expanded_logo_small\","
                    "\"large_text\":\"Stonehearth Expanded\",\"small_image\":\"logo\",\"small_text\":\"Stonehearth\"},"
                    "\"buttons\":[{\"label\":\"Get Stonehearth Expanded\",\"url\":"
                    "\"https://github.com/cybermp4/stonehearth_expanded\"}],\"instance\":false}",
              "start card JSON exactly as in the doc (section 13): %s", sa.c_str());
    }
    int depth = 0; bool bal = true; bool inStr = false;
    for (size_t i = 0; i < a.size(); ++i) {
        char c = a[i];
        if (inStr) { if (c == '\\') ++i; else if (c == '"') inStr = false; continue; }
        if (c == '"') inStr = true; else if (c == '{' || c == '[') ++depth; else if (c == '}' || c == ']') { if (--depth < 0) bal = false; }
    }
    CHECK(bal && depth == 0 && !inStr, "json balanced");
    dsc::Fields s1; s1.details = "x"; s1.state = "In the main menu";
    std::string a1 = dsc::activity_json(s1, 1, "");
    CHECK(a1.find("details") == std::string::npos && a1.find("\"state\":\"In the main menu\"") != std::string::npos &&
          a1.find("party") == std::string::npos, "1-char field omitted, no party: %s", a1.c_str());
    CHECK(a1.find("\"buttons\":[") != std::string::npos, "the button is on the menu card too");

    dsc::RateLimiter r; r.steadyMs = 15000; r.urgentMs = 5000; r.windowMs = 20000; r.windowMax = 3;
    CHECK(r.wait_ms(1000, false) == 0, "rate: first free");
    r.note(1000);
    CHECK(r.wait_ms(2000, false) == 14000, "rate: steady 15 s");
    CHECK(r.wait_ms(2000, true) == 4000, "rate: urgent 5 s");
    r.note(6000); r.note(11000);
    CHECK(r.wait_ms(16000, true) == 5000, "rate: 3 in 20 s -> wait for the oldest (%llu)", (unsigned long long)r.wait_ms(16000, true));
    CHECK(r.wait_ms(21000, true) == 0, "rate: window passed");

    // Join helpers (doc section 6.3): the engine's connect string -> secret -> the joiner's connect string
    std::string id, tok;
    const std::string conn = " --multiplayer.steam.id=76561198000000002 --multiplayer.steam.token=0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9";
    CHECK(dsc::parse_connect(conn, id, tok) && id == "76561198000000002" && tok == "0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9", "connect string parsed");
    CHECK(dsc::parse_connect(conn + "  ", id, tok) && dsc::parse_connect(conn.substr(1), id, tok), "connect string: spaces around it allowed");
    const char* badConn[] = { "", " ", " --multiplayer.steam.id=76561198000000002", " --multiplayer.steam.token=abcdefgh --multiplayer.steam.id=76561198000000002",
        " --multiplayer.steam.id=76561198000000002 --multiplayer.steam.token=0a1b2c3d --multiplayer.remote_server.enabled=true",
        " --multiplayer.steam.id=7656119800000000x --multiplayer.steam.token=0a1b2c3d", " --multiplayer.steam.id=123 --multiplayer.steam.token=0a1b2c3d",
        " --multiplayer.steam.id=76561198000000002 --multiplayer.steam.token=short", " --multiplayer.steam.id=76561198000000002 --multiplayer.steam.token=-0a1b2c3d",
        " --multiplayer.steam.id=76561198000000002 --multiplayer.steam.token=0a1b2c3d=x", " --multiplayer.steam.id=00000000000000000 --multiplayer.steam.token=0a1b2c3d" };
    for (const char* b : badConn) CHECK(!dsc::parse_connect(b, id, tok), "connect string refused: \"%s\"", b);
    const std::string sec = dsc::make_secret("76561198000000002", "0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9");
    CHECK(sec == "1.76561198000000002.0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9" && sec.size() == 56, "secret 1.<id>.<token> (%zu chars)", sec.size());
    CHECK(dsc::parse_secret(sec, id, tok) && id == "76561198000000002" && tok == "0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9", "secret parsed back");
    const char* badSec[] = { "", "1.", "2.76561198000000002.0a1b2c3d", "1.76561198000000002", "1.76561198000000002.", "1.7656119800000000.0a1b2c3d",
        "1.76561198000000002.0a1b2c3d --multiplayer.foo=1", "1.76561198000000002.0a1b\"2c3d", "1.76561198000000002.0a1b2c3d\n",
        "1.99999999999999999999.0a1b2c3d" };
    for (const char* b : badSec) CHECK(!dsc::parse_secret(b, id, tok), "secret refused: \"%s\"", b);
    CHECK(!dsc::parse_secret("1.76561198000000002." + std::string(120, 'a'), id, tok), "secret over 128 characters refused");
    CHECK(dsc::connect_string("76561198000000002", "0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9") ==
          " --multiplayer.steam.id=x76561198000000002 --multiplayer.steam.token=0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9",
          "a bare-digit id comes back in the engine's form (x + digits; the engine's reader erases the x)");
    // The engine's real form (in-game check 2026-11-26: beta 3 Join was never offered, "the engine's connect string has
    // an unexpected form"). The hook never logs the string, so this sample has the exact shape read from the running
    // game - id "x" + 17 digits, token "x" + a lowercase 8-4-4-4-12 UUID, 106 characters, nothing around it - with
    // made-up values.
    const std::string kEngTok = "x0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9";
    const std::string eng = " --multiplayer.steam.id=x76561198000000002 --multiplayer.steam.token=" + kEngTok;
    CHECK(eng.size() == 106 && kEngTok.size() == 37, "the sample has the game's shape (%zu / %zu characters)", eng.size(), kEngTok.size());
    CHECK(dsc::parse_connect(eng, id, tok) && id == "76561198000000002" && tok == kEngTok,
          "the engine's form parsed: the id without its x, the token as it is (x included)");
    const std::string engSec = dsc::make_secret(id, tok);
    CHECK(engSec == "1.76561198000000002." + kEngTok && engSec.size() == 57, "the engine's form -> secret 1.<17 digits>.x<uuid> (%zu chars)", engSec.size());
    std::string id2, tok2;
    CHECK(dsc::parse_secret(engSec, id2, tok2) && id2 == "76561198000000002" && tok2 == kEngTok, "that secret parsed back on the joiner's side");
    CHECK(dsc::connect_string(id2, tok2) == eng, "the joiner's connect string = the host's, byte for byte (the engine's form)");
    CHECK(dsc::parse_connect(eng + " ", id, tok) && dsc::parse_connect(eng.substr(1), id, tok), "the engine's form: spaces around it allowed");
    const std::string badEng[] = {
        " --multiplayer.steam.id=xx76561198000000002 --multiplayer.steam.token=" + kEngTok,   // two x
        " --multiplayer.steam.id=X76561198000000002 --multiplayer.steam.token=" + kEngTok,    // not the engine's x
        " --multiplayer.steam.id=x --multiplayer.steam.token=" + kEngTok,                     // no digits
        " --multiplayer.steam.id=x7656119800000000 --multiplayer.steam.token=" + kEngTok,     // 16 digits
        " --multiplayer.steam.id=x76561198000000002x --multiplayer.steam.token=" + kEngTok,   // an x after it too
        " --multiplayer.steam.id=x00000000000000000 --multiplayer.steam.token=" + kEngTok,    // not an individual account
        " --multiplayer.steam.id=x76561198000000002 --multiplayer.steam.token=x",              // token too short
        " --multiplayer.steam.id=x76561198000000002 --multiplayer.steam.token=" + kEngTok + " --multiplayer.foo=1" };
    for (const std::string& b : badEng) CHECK(!dsc::parse_connect(b, id, tok), "engine form refused: \"%s\"", b.c_str());
    CHECK(!dsc::parse_secret("1.x76561198000000002." + kEngTok, id, tok), "a secret carries the bare 17 digits only (no x id)");
    // the secret on the card only with j=1, a party with room and the engine's secret; no button then
    dsc::Fields jf; jf.details = "34 hearthlings"; jf.partyCur = 1; jf.partyMax = 4; jf.join = 1;
    std::string ja = dsc::activity_json(jf, 1, "party1", sec);
    CHECK(ja.find("\"secrets\":{\"join\":\"" + sec + "\"}") != std::string::npos && ja.find("buttons") == std::string::npos, "j=1 + room + secret: secrets.join, no button: %s", ja.c_str());
    jf.join = 0;
    CHECK(dsc::activity_json(jf, 1, "party1", sec).find("secrets") == std::string::npos, "j=0: no secret");
    jf.join = 1; jf.partyCur = 4;
    CHECK(dsc::activity_json(jf, 1, "party1", sec).find("secrets") == std::string::npos, "full party: no secret");
    jf.partyCur = 1;
    CHECK(dsc::activity_json(jf, 1, "", sec).find("secrets") == std::string::npos && dsc::activity_json(jf, 1, "party1", "").find("secrets") == std::string::npos,
          "no party id / no engine secret: no secret");
    dsc::Fields pj; dsc::parse_fields("m=1\nscr=game\nd=x y\nj=1", pj);
    dsc::Fields pj0; dsc::parse_fields("m=1\nscr=game\nd=x y\nj=2", pj0);
    CHECK(pj.join == 1 && pj0.join == 0, "j=1 parsed; anything else is 0");
}

// ------------------------------------------------------------------ fake Discord (server side of the pipe)
struct FakeDiscord {
    std::wstring name = L"\\\\.\\pipe\\shexp-dsc-test-0";
    std::atomic<bool> running{false}, stop{false};
    std::atomic<bool> refuse{false}, noReply{false}, sendPing{false}, dropAfterSet{false};
    std::atomic<bool> subscribeError{false}, pushJoinAfterSet{false}, pushJoinRequest{false};
    std::atomic<int> floodAfterSet{0};  // after the next SET: this many ACTIVITY_JOIN frames with a malformed secret
    std::atomic<int> connects{0}, sets{0}, clears{0}, pongs{0}, handshakes{0}, subscribes{0};
    std::mutex mu; std::vector<std::string> activities; std::string lastClientId, lastSubEvt, subEvts;
    std::string joinToPush;            // (under mu) a join secret Discord hands this game right after its SUBSCRIBE reply
    void push_join(HANDLE h) {
        std::string s; { std::lock_guard<std::mutex> l(mu); s = joinToPush; }
        if (!s.empty()) wr(h, dsc::OP_FRAME, "{\"cmd\":\"DISPATCH\",\"data\":{\"secret\":\"" + s + "\"},\"evt\":\"ACTIVITY_JOIN\",\"nonce\":null}");
    }
    std::string last_sub_evt() { std::lock_guard<std::mutex> l(mu); return lastSubEvt; }
    HANDLE thread = nullptr;
    HANDLE cur = INVALID_HANDLE_VALUE;

    static bool rd(HANDLE h, void* d, DWORD n) {
        char* p = (char*)d;
        while (n) { DWORD g = 0; if (!ReadFile(h, p, n, &g, nullptr) || !g) return false; p += g; n -= g; }
        return true;
    }
    static bool wr(HANDLE h, uint32_t op, const std::string& j) {
        std::string b(8 + j.size(), '\0'); uint32_t hd[2] = { op, (uint32_t)j.size() };
        memcpy(&b[0], hd, 8); memcpy(&b[8], j.data(), j.size());
        DWORD d = 0; return WriteFile(h, b.data(), (DWORD)b.size(), &d, nullptr) && d == b.size();
    }
    void serve(HANDLE h) {
        uint32_t hd[2];
        if (!rd(h, hd, 8) || hd[0] != dsc::OP_HANDSHAKE || hd[1] > 65536) return;
        std::string hs(hd[1], '\0'); if (hd[1] && !rd(h, &hs[0], hd[1])) return;
        ++handshakes;
        { std::lock_guard<std::mutex> l(mu); dsc::json_str(hs, "client_id", lastClientId); }
        if (refuse) { wr(h, dsc::OP_CLOSE, "{\"code\":4006,\"message\":\"fake: not authenticated\"}"); FlushFileBuffers(h); return; }
        ++connects;
        wr(h, dsc::OP_FRAME, "{\"cmd\":\"DISPATCH\",\"data\":{\"v\":1},\"evt\":\"READY\",\"nonce\":null}");
        if (sendPing) wr(h, dsc::OP_PING, "{\"p\":7}");
        while (!stop) {
            if (!rd(h, hd, 8) || hd[1] > 65536) return;
            std::string j(hd[1], '\0'); if (hd[1] && !rd(h, &j[0], hd[1])) return;
            if (hd[0] == dsc::OP_PONG) { if (j == "{\"p\":7}") ++pongs; continue; }
            std::string cmd, nonce; dsc::json_str(j, "cmd", cmd); dsc::json_str(j, "nonce", nonce);
            if (cmd == "SET_ACTIVITY") {
                size_t a = j.find("\"activity\":");
                if (a == std::string::npos) ++clears;
                else { ++sets; std::lock_guard<std::mutex> l(mu); activities.push_back(j.substr(a)); }
                if (noReply) continue;
                wr(h, dsc::OP_FRAME, "{\"cmd\":\"SET_ACTIVITY\",\"data\":null,\"evt\":null,\"nonce\":\"" + nonce + "\"}");
                if (dropAfterSet && a != std::string::npos) { dropAfterSet = false; FlushFileBuffers(h); return; }
                if (pushJoinAfterSet && a != std::string::npos) { pushJoinAfterSet = false; push_join(h); }
                if (a != std::string::npos) {
                    int n = floodAfterSet.exchange(0);
                    for (int i = 0; i < n; ++i) wr(h, dsc::OP_FRAME, "{\"cmd\":\"DISPATCH\",\"data\":{\"secret\":\"1.123.abc\"},\"evt\":\"ACTIVITY_JOIN\",\"nonce\":null}");
                }
            } else if (cmd == "SUBSCRIBE") {               // as the real Discord: data.evt in the reply, ERROR on refusal
                ++subscribes;
                std::string evt; dsc::json_str(j, "evt", evt);
                { std::lock_guard<std::mutex> l(mu); lastSubEvt = evt; subEvts += evt + ","; }
                if (subscribeError) wr(h, dsc::OP_FRAME, "{\"cmd\":\"SUBSCRIBE\",\"data\":{\"code\":4000,\"message\":\"fake: no\"},\"evt\":\"ERROR\",\"nonce\":\"" + nonce + "\"}");
                else {
                    wr(h, dsc::OP_FRAME, "{\"cmd\":\"SUBSCRIBE\",\"data\":{\"evt\":\"" + evt + "\"},\"evt\":null,\"nonce\":\"" + nonce + "\"}");
                    if (evt == "ACTIVITY_JOIN") push_join(h);
                    if (evt == "ACTIVITY_JOIN_REQUEST" && pushJoinRequest)
                        wr(h, dsc::OP_FRAME, "{\"cmd\":\"DISPATCH\",\"data\":{\"user\":{\"id\":\"1\",\"username\":\"fake friend\"}},\"evt\":\"ACTIVITY_JOIN_REQUEST\",\"nonce\":null}");
                }
            }
        }
    }
    static DWORD WINAPI main_(LPVOID p) {
        FakeDiscord* f = (FakeDiscord*)p;
        while (!f->stop) {
            HANDLE h = CreateNamedPipeW(f->name.c_str(), PIPE_ACCESS_DUPLEX, PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT,
                                        1, 65536, 65536, 0, nullptr);
            if (h == INVALID_HANDLE_VALUE) { Sleep(20); continue; }
            f->cur = h;
            if (ConnectNamedPipe(h, nullptr) || GetLastError() == ERROR_PIPE_CONNECTED) { if (!f->stop) f->serve(h); }
            DisconnectNamedPipe(h); CloseHandle(h); f->cur = INVALID_HANDLE_VALUE;
        }
        return 0;
    }
    void start() { stop = false; running = true; thread = CreateThread(nullptr, 0, main_, this, 0, nullptr); }
    void shutdown() {
        stop = true;
        HANDLE poke = CreateFileW(name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);   // unblock Connect
        if (poke != INVALID_HANDLE_VALUE) CloseHandle(poke);
        if (cur != INVALID_HANDLE_VALUE) CancelIoEx(cur, nullptr);
        if (thread) CancelSynchronousIo(thread);
        WaitForSingleObject(thread, 3000); CloseHandle(thread); thread = nullptr; running = false;
    }
    std::string last_activity() { std::lock_guard<std::mutex> l(mu); return activities.empty() ? std::string() : activities.back(); }
};

static bool wait_until(DWORD ms, const std::function<bool()>& f) {
    DWORD t0 = GetTickCount();
    while (GetTickCount() - t0 < ms) { if (f()) return true; Sleep(10); }
    return f();
}

static dsc::Config test_cfg() {
    dsc::Config c;
    c.pipePrefix = L"\\\\.\\pipe\\shexp-dsc-test-";
    c.retryMs = 200; c.ioTimeoutMs = 400; c.readyTimeoutMs = 600; c.replyTimeoutMs = 400;
    c.steadyMs = 300; c.urgentMs = 100; c.windowMs = 1500; c.windowMax = 3; c.idleCheckMs = 150;
    return c;
}

static dsc::Fields fields(const char* details, const char* screen = "game", int pc = 0, int pm = 0, int mode = 1) {
    dsc::Fields f; f.mode = mode; f.screen = screen; f.details = details; f.state = "Summer, day 14 \xC2\xB7 2x";
    f.largeText = "Stonehearth Expanded"; f.smallImage = "rain"; f.smallText = "Rain"; f.partyCur = pc; f.partyMax = pm;
    return f;
}

// the game thread's view: every ui_update must return at once, whatever the worker is doing
static double g_maxUiUs = 0;
static const char* timed_update(dsc::Client& c, const dsc::Fields& f) {
    LARGE_INTEGER a, b, fr; QueryPerformanceFrequency(&fr); QueryPerformanceCounter(&a);
    const char* s = c.ui_update(f);
    QueryPerformanceCounter(&b);
    double us = (double)(b.QuadPart - a.QuadPart) * 1e6 / (double)fr.QuadPart;
    if (us > g_maxUiUs) g_maxUiUs = us;
    return s;
}

static void pipe_tests() {
    printf("pipe tests (fake Discord)\n");
    FakeDiscord fd;
    {
        dsc::Client c; c.cfg = test_cfg();
        // 1. Discord not running: quiet retries at a fixed gap (no doubling), no busy loop
        timed_update(c, fields("34 hearthlings \xC2\xB7 Ascendancy"));
        Sleep(1500);
        LONG tries = c.st.connectTries;
        CHECK(tries >= 6 && tries <= 9, "no Discord: %ld connect tries in 1.5 s (want 6..9: one every 200 ms, no doubling)", tries);
        Sleep(1000);
        LONG tries2 = c.st.connectTries - tries;
        CHECK(tries2 >= 4 && tries2 <= 6, "still one try every 200 ms a second later: %ld in 1 s (want 4..6)", tries2);
        CHECK(!c.connected(), "not connected");

        // 2. Discord appears: connect, handshake with our app id, the card goes out
        fd.start();
        CHECK(wait_until(2500, [&] { return fd.sets.load() >= 1; }), "card sent after Discord appeared");
        { std::lock_guard<std::mutex> l(fd.mu); CHECK(fd.lastClientId == dsc::kAppId, "handshake client_id = app id"); }
        std::string act = fd.last_activity();
        CHECK(act.find("34 hearthlings") != std::string::npos && act.find("\"small_image\":\"rain\"") != std::string::npos, "card content: %s", act.c_str());

        // 3. the same card again: nothing is sent
        int s0 = fd.sets;
        for (int i = 0; i < 20; ++i) { timed_update(c, fields("34 hearthlings \xC2\xB7 Ascendancy")); Sleep(10); }
        Sleep(500);
        CHECK(fd.sets == s0, "unchanged card not resent (%d -> %d)", s0, fd.sets.load());

        // 4. a burst of changes: rate-limited, and the last one wins
        int s1 = fd.sets;
        for (int i = 0; i < 10; ++i) { char d[64]; sprintf_s(d, "%d hearthlings \xC2\xB7 Ascendancy", 40 + i); timed_update(c, fields(d)); Sleep(20); }
        Sleep(400);
        CHECK(fd.sets - s1 <= 2, "burst coalesced (%d sends within 0.6 s)", fd.sets - s1);
        CHECK(wait_until(3000, [&] { return fd.last_activity().find("49 hearthlings") != std::string::npos; }), "the last card arrives");

        // 5. multiplayer party
        timed_update(c, fields("49 hearthlings \xC2\xB7 Ascendancy", "game", 2, 4));
        CHECK(wait_until(3000, [&] { return fd.last_activity().find("\"size\":[2,4]") != std::string::npos; }), "party 2 of 4");

        // 6. Discord drops the connection: reconnect and send the card again
        int c0 = fd.connects;
        fd.dropAfterSet = true;
        timed_update(c, fields("50 hearthlings \xC2\xB7 Ascendancy", "game", 2, 4));
        CHECK(wait_until(4000, [&] { return fd.connects > c0 && fd.last_activity().find("50 hearthlings") != std::string::npos && fd.sets > 0; }),
              "reconnected after a drop (connects %d -> %d)", c0, fd.connects.load());

        // 7. ping -> pong (on the next connection)
        fd.sendPing = true; fd.dropAfterSet = true;
        int s7 = fd.sets;
        timed_update(c, fields("51 hearthlings \xC2\xB7 Ascendancy", "game", 2, 4));
        CHECK(wait_until(5000, [&] { return fd.pongs >= 1; }), "pong answered");
        // the card goes out again on the new connection (Discord dropped it with the old one)
        CHECK(wait_until(5000, [&] { return fd.sets >= s7 + 2; }), "card re-sent after the reconnect (%d -> %d)", s7, fd.sets.load());

        // 8. the player turns it off: clear, then let go of the pipe
        int cl0 = fd.clears;
        timed_update(c, fields("51 hearthlings \xC2\xB7 Ascendancy", "game", 0, 0, 0));
        CHECK(wait_until(2000, [&] { return fd.clears > cl0 && !c.connected(); }), "off: cleared + disconnected");
        Sleep(600);
        int cOff = fd.connects;
        Sleep(800);
        CHECK(fd.connects == cOff, "off: no reconnects");

        // 9. back on
        timed_update(c, fields("52 hearthlings \xC2\xB7 Ascendancy"));
        CHECK(wait_until(3000, [&] { return fd.last_activity().find("52 hearthlings") != std::string::npos; }), "on again");

        // 10. Discord stops answering: the worker gives up the connection; the game thread never waits
        fd.noReply = true;
        g_maxUiUs = 0;
        DWORD t0 = GetTickCount();
        int i = 0;
        while (GetTickCount() - t0 < 2000) { char d[64]; sprintf_s(d, "%d hearthlings", 60 + (i++ % 5)); timed_update(c, fields(d)); Sleep(5); }
        CHECK(g_maxUiUs < 2000.0, "ui_update never blocks while Discord hangs (max %.0f us over %d calls)", g_maxUiUs, i);
        CHECK(c.st.disconnects >= 1, "hung Discord -> disconnect (%ld)", c.st.disconnects);
        fd.noReply = false;
        CHECK(wait_until(4000, [&] { return c.connected(); }), "reconnects once Discord answers again");
        CHECK(strcmp(c.status(), "ok") == 0, "status ok");

        // 11. stop (game exit path in the test): a clear goes out
        int cl1 = fd.clears;
        c.stop(2000);
        CHECK(fd.clears > cl1, "clear on stop");
    }
    {
        // 12. Discord refuses the app: stop for the session, tell the UI, no retries
        fd.refuse = true;
        dsc::Client c; c.cfg = test_cfg();
        timed_update(c, fields("34 hearthlings"));
        CHECK(wait_until(2000, [&] { return strcmp(c.status(), "auth") == 0; }), "refused -> status auth");
        LONG t = c.st.connectTries;
        Sleep(1200);
        CHECK(c.st.connectTries == t, "refused -> no more tries (%ld -> %ld)", t, c.st.connectTries);
        CHECK(strcmp(timed_update(c, fields("35 hearthlings")), "auth") == 0, "ui_update reports auth");
        c.stop(1000);
        fd.refuse = false;
    }
    {
        // 13. mode Off from the start: no worker, no pipe access at all
        int h0 = fd.handshakes;
        dsc::Client c; c.cfg = test_cfg();
        timed_update(c, fields("34 hearthlings", "menu", 0, 0, 0));
        Sleep(500);
        CHECK(fd.handshakes == h0 && c.st.connectTries == 0, "Off from the start: Discord never contacted");
    }
    {
        // 14. the hook's start card (play test 2026-11-22): it goes out before the UI exists; the UI's first update
        //     replaces it and keeps its start time (menu -> menu)
        dsc::Client c; c.cfg = test_cfg(); c.cfg.startCardTimeoutMs = 2000;   // longer than the 1.1 s wait below
        int s0 = fd.sets;
        uint64_t play = dsc::unix_now() - 120;              // the launcher's PLAY, 2 min ago (SHEXP_DISCORD_START)
        c.start_card(dsc::start_fields(), play);
        CHECK(wait_until(2000, [&] { return fd.sets > s0 && fd.last_activity().find("\"details\":\"Starting the game\"") != std::string::npos; }),
              "start card sent: %s", fd.last_activity().c_str());
        std::string a0 = fd.last_activity();
        CHECK(a0.find("\"start\":" + std::to_string(play) + "}") != std::string::npos, "start card counts from the launcher's PLAY");
        CHECK(a0.find("\"state\"") == std::string::npos && a0.find("\"large_image\":\"expanded_logo_small\"") != std::string::npos &&
              a0.find("\"small_image\":\"logo\"") != std::string::npos && a0.find("\"buttons\":[") != std::string::npos,
              "start card: one line, the Expanded logo with the S as its badge, the button");
        Sleep(1100);                                        // so a reset start time would show as a different second
        timed_update(c, fields("In the main menu", "menu"));
        CHECK(wait_until(2000, [&] { return fd.last_activity().find("In the main menu") != std::string::npos; }), "the UI's card replaces it");
        auto start_of = [](const std::string& a) { size_t p = a.find("\"start\":"); return p == std::string::npos ? std::string() : a.substr(p, 18); };
        CHECK(!start_of(a0).empty() && start_of(a0) == start_of(fd.last_activity()), "the menu keeps the start time (%s / %s)",
              start_of(a0).c_str(), start_of(fd.last_activity()).c_str());
        c.start_card(dsc::start_fields());                  // after the UI: ignored
        Sleep(400);
        CHECK(fd.last_activity().find("In the main menu") != std::string::npos && c.st.startCards == 1, "start card ignored once the UI has sent");
        Sleep(1300);                                        // past the 2 s start-card timeout: nothing is cleared
        CHECK(c.st.startCardsExpired == 0 && c.connected(), "no expiry once the UI has sent");
        c.stop(2000);
    }
    {
        // 15. a start card with no UI update at all (the game without our UI files): cleared after the timeout, the
        //     pipe let go; a late UI update still works
        dsc::Client c; c.cfg = test_cfg(); c.cfg.startCardTimeoutMs = 700;
        int cl0 = fd.clears;
        c.start_card(dsc::start_fields());
        CHECK(wait_until(1500, [&] { return fd.last_activity().find("Starting the game") != std::string::npos; }), "start card sent (15)");
        CHECK(wait_until(2500, [&] { return c.st.startCardsExpired == 1 && fd.clears > cl0 && !c.connected(); }),
              "no UI update: cleared + disconnected (expired %ld, clears %d -> %d)", c.st.startCardsExpired, cl0, fd.clears.load());
        LONG t0 = c.st.connectTries;
        Sleep(600);
        CHECK(c.st.connectTries == t0, "after the expiry: no reconnect tries (%ld -> %ld)", t0, c.st.connectTries);
        timed_update(c, fields("In the main menu", "menu"));
        CHECK(wait_until(2500, [&] { return c.connected() && fd.last_activity().find("In the main menu") != std::string::npos; }),
              "a late UI update brings the card back");
        c.stop(2000);
    }
    {
        // 16. Discord closes and comes back: the card returns within one retry gap (no doubling)
        dsc::Client c; c.cfg = test_cfg();
        timed_update(c, fields("70 hearthlings"));
        CHECK(wait_until(2000, [&] { return c.connected() && fd.last_activity().find("70 hearthlings") != std::string::npos; }), "connected (16)");
        fd.shutdown();                                      // Discord closes
        CHECK(wait_until(3000, [&] { return !c.connected(); }), "Discord gone -> disconnected");
        Sleep(1500);                                        // several retry gaps with Discord away
        int s0 = fd.sets;
        DWORD back = GetTickCount();
        fd.start();                                         // Discord is back
        CHECK(wait_until(2000, [&] { return fd.sets > s0 && fd.last_activity().find("70 hearthlings") != std::string::npos; }),
              "card back after Discord restarted");
        DWORD took = GetTickCount() - back;
        CHECK(took < 700, "back within one retry gap plus the handshake (%lu ms; the gap is 200 ms here, 15 s in the game)", took);
        c.stop(2000);
    }
    // (the token in the engine's form, "x" + UUID, as the in-game check of 2026-11-26 found it)
    const std::string kHostId = "76561198000000002", kJoinId = "76561198000000001", kTok = "x0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9";
    static std::mutex jm; static std::string gotId, gotTok; static int gotN = 0;
    auto onj = [](const std::string& id, const std::string& t) { std::lock_guard<std::mutex> l(jm); gotId = id; gotTok = t; ++gotN; };
    auto joins = [] { std::lock_guard<std::mutex> l(jm); return gotN; };
    auto has = [&](const char* s) { return fd.last_activity().find(s) != std::string::npos; };
    {
        // 17. the Join switch on (discord_join=1): SUBSCRIBE ACTIVITY_JOIN after READY; a join from Discord reaches the
        //     game's side checked; the host's secret only with j=1 + room + the engine advertising its game; no button then
        { std::lock_guard<std::mutex> l(fd.mu); fd.joinToPush = dsc::make_secret(kHostId, kTok); }
        dsc::Client c; c.cfg = test_cfg(); c.cfg.joinEnabled = true; c.onJoin = onj;
        CHECK(std::string(c.status()) == "okj", "Join switch on: the UI is told \"okj\" (%s)", c.status());
        int sub0 = fd.subscribes;
        { std::lock_guard<std::mutex> l(fd.mu); fd.subEvts.clear(); }
        fd.pushJoinRequest = true;
        timed_update(c, fields("34 hearthlings", "game", 1, 4));
        CHECK(wait_until(2500, [&] { return fd.subscribes >= sub0 + 2; }), "two SUBSCRIBEs after READY (%d)", fd.subscribes - sub0);
        { std::lock_guard<std::mutex> l(fd.mu); CHECK(fd.subEvts == "ACTIVITY_JOIN,ACTIVITY_JOIN_REQUEST,", "subscribed: %s", fd.subEvts.c_str()); }
        CHECK(wait_until(2000, [&] { return c.st.joinRequests == 1; }), "a join request (someone pressed Ask to Join) is counted, never answered");
        fd.pushJoinRequest = false;
        CHECK(wait_until(2000, [&] { return joins() == 1; }), "the join Discord handed this game arrived (%d)", joins());
        { std::lock_guard<std::mutex> l(jm); CHECK(gotId == kHostId && gotTok == kTok, "onJoin gets the checked Steam ID and token"); }
        CHECK(wait_until(2000, [&] { return has("34 hearthlings"); }) && !has("\"secrets\"") && has("\"buttons\":["), "j=0: no secret, the button");
        dsc::Fields hf = fields("35 hearthlings", "game", 1, 4); hf.join = 1;
        timed_update(c, hf);
        CHECK(wait_until(2000, [&] { return has("35 hearthlings"); }) && !has("\"secrets\""), "j=1, but the engine does not advertise its game: no secret");
        c.set_join_secret(dsc::make_secret(kHostId, kTok));
        CHECK(wait_until(2000, [&] { return has("\"secrets\":{\"join\":\"1.76561198000000002.x0a1b2c3d-"); }),
              "j=1 + room + the engine's secret: secrets.join on the card: %s", fd.last_activity().c_str());
        CHECK(!has("\"buttons\"") && has("\"party\":{\"id\":\"") && has("\"size\":[1,4]"), "while Join is offered: the party, no button");
        hf.partyCur = 4; hf.details = "36 hearthlings"; timed_update(c, hf);
        CHECK(wait_until(2000, [&] { return has("36 hearthlings"); }) && !has("\"secrets\"") && has("\"buttons\":["), "full: no secret, the button is back");
        hf.partyCur = 1; hf.details = "37 hearthlings"; timed_update(c, hf);
        CHECK(wait_until(2000, [&] { return has("37 hearthlings") && has("\"secrets\""); }), "room again: the secret is back");
        c.set_join_secret("");
        CHECK(wait_until(2000, [&] { return has("37 hearthlings") && !has("\"secrets\""); }), "the engine stops advertising: the secret goes at once");
        { std::lock_guard<std::mutex> l(fd.mu); fd.joinToPush = "1.123.abc"; }
        LONG ref0 = c.st.joinsRefused;
        fd.pushJoinAfterSet = true;
        timed_update(c, fields("38 hearthlings", "game", 1, 4));
        CHECK(wait_until(2000, [&] { return c.st.joinsRefused > ref0; }) && joins() == 1, "a malformed secret from Discord is refused, onJoin not called");
        { std::lock_guard<std::mutex> l(fd.mu); fd.joinToPush = "1.76561198000000001.0a1b2c3d --multiplayer.foo=1"; }
        fd.pushJoinAfterSet = true;
        timed_update(c, fields("39 hearthlings", "game", 1, 4));
        CHECK(wait_until(2000, [&] { return c.st.joinsRefused > ref0 + 1; }) && joins() == 1, "a secret carrying an extra flag is refused");
        c.stop(2000);
        // the two Join lines the in-game check reads (hook.log), once each for the session, without the secret
        size_t nSubs = 0, nCard = 0;
        {
            std::lock_guard<std::mutex> l(g_logMu);
            for (size_t p = 0; (p = g_logAll.find("Discord took both join subscriptions", p)) != std::string::npos; ++p) ++nSubs;
            for (size_t p = 0; (p = g_logAll.find("Discord took the card with a join secret", p)) != std::string::npos; ++p) ++nCard;
        }
        CHECK(nSubs == 1 && nCard == 1, "logged once each: the subscriptions taken (%zu), the card with Join taken (%zu)", nSubs, nCard);
    }
    {
        // 18. the Join switch off (the default): no SUBSCRIBE, no secret even with j=1 and an engine secret, Discord's
        //     ACTIVITY_JOIN ignored
        { std::lock_guard<std::mutex> l(fd.mu); fd.joinToPush = dsc::make_secret(kHostId, kTok); }
        dsc::Client c; c.cfg = test_cfg(); c.onJoin = onj;
        CHECK(std::string(c.status()) == "ok", "Join switch off: \"ok\" (%s)", c.status());
        int sub0 = fd.subscribes, n0 = joins();
        dsc::Fields hf = fields("41 hearthlings", "game", 1, 4); hf.join = 1;
        c.set_join_secret(dsc::make_secret(kHostId, kTok));
        fd.pushJoinAfterSet = true;
        timed_update(c, hf);
        CHECK(wait_until(2000, [&] { return has("41 hearthlings"); }) && !has("\"secrets\"") && has("\"buttons\":["), "Join switch off: no secret, the button");
        Sleep(300);
        CHECK(fd.subscribes == sub0 && joins() == n0 && c.st.joinsReceived == 0, "Join switch off: no SUBSCRIBE, Discord's join ignored");
        c.stop(2000);
    }
    {
        // 19. Discord refuses the join subscription: presence goes on without Join
        { std::lock_guard<std::mutex> l(fd.mu); fd.joinToPush.clear(); }
        fd.subscribeError = true;
        dsc::Client c; c.cfg = test_cfg(); c.cfg.joinEnabled = true; c.onJoin = onj;
        timed_update(c, fields("42 hearthlings"));
        CHECK(wait_until(2000, [&] { return has("42 hearthlings"); }) && c.st.subscribeErrors == 2, "subscriptions refused: logged, the card still goes out (%ld)", c.st.subscribeErrors);
        fd.subscribeError = false;
        c.stop(2000);
    }
    {
        // 20. a party change goes out after the urgent gap, not the steady one (beta 2 M2: max players 2 -> 3)
        dsc::Client c; c.cfg = test_cfg(); c.cfg.steadyMs = 4000; c.cfg.urgentMs = 100;
        timed_update(c, fields("43 hearthlings", "game", 1, 2));
        CHECK(wait_until(2000, [&] { return has("43 hearthlings") && has("\"size\":[1,2]"); }), "party 1 of 2 (20)");
        DWORD t0 = GetTickCount();
        timed_update(c, fields("43 hearthlings", "game", 1, 3));
        CHECK(wait_until(3000, [&] { return has("\"size\":[1,3]"); }), "max players 3 on the card");
        DWORD took = GetTickCount() - t0;
        CHECK(took < 1500, "the party change went out in %lu ms (urgent gap 100 ms here, 5 s in the game; the steady gap is 4 s here)", took);
        c.stop(2000);
    }
    {
        // 21. a pipe another Windows account made (security re-check beta 3; forced here, the fake server is this account's):
        //     presence goes on, Join does not - no SUBSCRIBE, no secret on the card even with j=1 + room + the engine's
        //     secret, a join pushed by the pipe ignored; logged once
        { std::lock_guard<std::mutex> l(fd.mu); fd.joinToPush = dsc::make_secret(kHostId, kTok); }
        dsc::Client c; c.cfg = test_cfg(); c.cfg.joinEnabled = true; c.cfg.testUntrustedPipe = true; c.onJoin = onj;
        int sub0 = fd.subscribes, n0 = joins();
        dsc::Fields hf = fields("44 hearthlings", "game", 1, 4); hf.join = 1;
        c.set_join_secret(dsc::make_secret(kHostId, kTok));
        fd.pushJoinAfterSet = true;
        timed_update(c, hf);
        CHECK(wait_until(2000, [&] { return has("44 hearthlings"); }) && !has("\"secrets\"") && has("\"buttons\":["),
              "another account's pipe: the card goes out, without a secret: %s", fd.last_activity().c_str());
        Sleep(300);
        CHECK(fd.subscribes == sub0 && joins() == n0 && c.st.joinsReceived == 0, "another account's pipe: no SUBSCRIBE, its join ignored");
        c.stop(2000);
        size_t nLine = 0;
        { std::lock_guard<std::mutex> l(g_logMu); for (size_t p = 0; (p = g_logAll.find("was not made by this Windows account", p)) != std::string::npos; ++p) ++nLine; }
        CHECK(nLine == 1, "logged once (%zu)", nLine);
    }
    {
        // 22. a pipe that floods join events: all counted, the log gets the first 3 and every 100th line only
        { std::lock_guard<std::mutex> l(fd.mu); fd.joinToPush.clear(); }
        size_t logFrom; { std::lock_guard<std::mutex> l(g_logMu); logFrom = g_logAll.size(); }
        dsc::Client c; c.cfg = test_cfg(); c.cfg.joinEnabled = true; c.onJoin = onj;
        int n0 = joins();
        fd.floodAfterSet = 500;
        timed_update(c, fields("45 hearthlings", "game", 1, 4));
        CHECK(wait_until(5000, [&] { return c.st.joinsRefused >= 500; }), "500 flooded joins read and refused (%ld)", c.st.joinsRefused);
        timed_update(c, fields("46 hearthlings", "game", 1, 4));
        CHECK(wait_until(3000, [&] { return has("46 hearthlings"); }), "the worker still sends the card during / after the flood");
        c.stop(2000);
        size_t nLine = 0;
        { std::lock_guard<std::mutex> l(g_logMu); for (size_t p = logFrom; (p = g_logAll.find("is not a Stonehearth Expanded join", p)) != std::string::npos; ++p) ++nLine; }
        CHECK(nLine == 8 && joins() == n0, "the flood left %zu log lines (want 3 + the 100th..500th = 8), onJoin not called", nLine);
    }
    {
        std::lock_guard<std::mutex> l(g_logMu);
        CHECK(g_logAll.find("0a1b2c3d") == std::string::npos && g_logAll.find("7656119800000000") == std::string::npos &&
              g_logAll.find("fake friend") == std::string::npos, "the log never has a join secret, a Steam ID or a requester's name");
    }
    fd.shutdown();
    printf("  max ui_update time over all tests: %.0f us\n", g_maxUiUs);
}

// log_safe (security re-check beta 3): text from the pipe reaches hook.log capped and without control characters
static void log_safe_tests() {
    CHECK(dsc::log_safe("Invalid client ID") == "Invalid client ID", "plain text unchanged");
    CHECK(dsc::log_safe("a\nb\rc\x01\x7F" "d") == "a?b?c??d", "control characters become '?': %s", dsc::log_safe("a\nb\rc\x01\x7F" "d").c_str());
    std::string big(5000, 'x');
    CHECK(dsc::log_safe(big) == std::string(160, 'x') + "...", "capped at 160 bytes + \"...\" (%zu)", dsc::log_safe(big).size());
    CHECK(dsc::log_safe("") == "", "empty stays empty");
}
// join_owner_ok (security re-check beta 3): Join only through a pipe this account (or an elevated process of it) made
static void owner_tests() {
    HANDLE tok = nullptr; OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &tok);
    union { TOKEN_USER tu; unsigned char raw[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE]; } u = {}; DWORD len = 0;
    BOOL gotUser = tok && GetTokenInformation(tok, TokenUser, &u, sizeof(u), &len);
    if (tok) CloseHandle(tok);
    CHECK(gotUser, "this process's user SID");
    if (!gotUser) return;
    PSID me = u.tu.User.Sid;
    unsigned char admins[SECURITY_MAX_SID_SIZE], everyone[SECURITY_MAX_SID_SIZE], system_[SECURITY_MAX_SID_SIZE], users[SECURITY_MAX_SID_SIZE];
    DWORD n1 = sizeof(admins), n2 = sizeof(everyone), n3 = sizeof(system_), n4 = sizeof(users);
    CreateWellKnownSid(WinBuiltinAdministratorsSid, nullptr, admins, &n1);
    CreateWellKnownSid(WinWorldSid, nullptr, everyone, &n2);
    CreateWellKnownSid(WinLocalSystemSid, nullptr, system_, &n3);
    CreateWellKnownSid(WinBuiltinUsersSid, nullptr, users, &n4);
    CHECK(dsc::join_owner_ok(me, me), "a pipe this account made: Join");
    CHECK(dsc::join_owner_ok(admins, me), "a pipe an elevated process made (owner BUILTIN\\Administrators): Join");
    CHECK(!dsc::join_owner_ok(everyone, me), "owner Everyone: no Join");
    CHECK(!dsc::join_owner_ok(users, me), "owner BUILTIN\\Users: no Join");
    CHECK(!dsc::join_owner_ok(system_, me), "owner LocalSystem (a service): no Join");
    CHECK(!dsc::join_owner_ok(nullptr, me), "no owner: no Join");
}

int main() {
    dsc::g_log = &test_log;
    log_safe_tests();
    owner_tests();
    unit_tests();
    pipe_tests();
    printf("\n%d passed, %d failed -> %s\n", g_pass, g_fail, g_fail ? "FAIL" : "PASS");
    return g_fail ? 1 : 0;
}

// brand.h - "hook is loaded" signal for the UI (ui_brand=1; user request 2026-11-18). Included by stonehearth_expanded.cpp.
//
// The patched app.js (patches\smod\stonehearth\ui\root\js\app.js, App._shexpBrand) shows the "STONEHEARTH / EXPANDED"
// logo and lets the Max Citizens slider go to 150 (was 200) only if GET /stonehearth/ui/stonehearth_expanded_hook/ping succeeds. No such
// file exists, so without this DLL the request is a 404 and the UI stays stock. With ui_brand=1 we rewrite exactly that
// path, in place, to an existing tiny file before the client's HTTP route dispatcher sees it.
// Dispatcher FUN_180211890(Client*, const IBrowser::Request&, shared_ptr<HttpDeferred>&) (docs\ui_host_engine_side.md
// section 9): every UI request goes through it, from the Chrome 54 browser and from ShUiHost alike. Request+0x00 =
// std::string path (URL-decoded, query string split off). The new path is shorter, so it fits in the same buffer.
//
// The same dispatcher hook also carries the graphics options (gfx.h, gfx=1): GET /stonehearth/ui/stonehearth_expanded_hook/gfx
// (+ "/<values>") is handed to g_gfxCmd and answered the same way; without gfx=1 it stays a 404 (UI shows no options).
namespace brand {

static const Site kSiteDispatch = { 0x211890, {0x48,0x8B,0xC4,0x4C,0x89,0x40,0x18,0x48,0x89,0x48,0x08,0x53,0x56,0x57,0x41,0x54}, 7,
                                    "Client UI request dispatcher (ui_brand / gfx)" };
typedef uint64_t (*disp_t)(void* client, uint8_t* request, void* deferred);
static disp_t g_orig;
static volatile LONG64 g_served;
static bool g_answerBrand;
static uint8_t* g_eng;
// the engine's Client object, as the dispatcher last saw it (one object for the whole session; gfx.h reads its UI screen
// for the title / loading screen frame cap, menu_fps)
static void* volatile g_client;
// set by gfx::install; may put up to 15 characters of text into `reply` (sent back as the response body)
static void (*g_gfxCmd)(const char* path, size_t n, char* reply, size_t replyCap);
// set by stonehearth_expanded.cpp when ui_host was requested (ui_remote.h uiremote::StatusCode): the interface engine status
// for GET /stonehearth/ui/stonehearth_expanded_hook/uistatus, so app.js can warn when the UI fell back (up to 15 characters)
static void (*g_uiStatus)(char* reply, size_t replyCap);
// set with g_uiStatus (ui_remote.h uiremote::RetryModern): GET /stonehearth/ui/stonehearth_expanded_hook/uiretry forgets a
// remembered Modern-interface failure (the Settings page, when the player picks Modern again); reply "ok" / "none"
static void (*g_uiRetry)(char* reply, size_t replyCap);
// set by discord::install (discord.h, discord=1): Discord Rich Presence. GET /stonehearth/ui/stonehearth_expanded_hook/presence
// [/<base64url payload>] -> status reply (up to 15 characters). The payload carries the card's texts, so this one prefix
// may be up to kPresenceMax long (the others stay under 256).
static void (*g_presenceCmd)(const char* path, size_t n, char* reply, size_t replyCap);
static const size_t kPresenceMax = 2048;
// set by basehash::install (base_hash.h, base_hash_same=1): GET /stonehearth/ui/stonehearth_expanded_hook/hashsame/<mod>/<saved>/
// <loaded> -> "1" when the "Different Mods" window may treat that radiant / stonehearth hash pair as the same mod
static void (*g_hashSameCmd)(const char* path, size_t n, char* reply, size_t replyCap);
// set by stonehearth_expanded.cpp (net_zlib.h netz::reply): GET /stonehearth/ui/stonehearth_expanded_hook/netcomp -> the Settings page's
// "Multiplayer compression" row: "z<level>", the zlib level this session runs
static void (*g_netComp)(char* reply, size_t replyCap);
// set by namesf::install (names_file.h, report_names=1): GET /stonehearth/ui/stonehearth_expanded_hook/names[/<gen>/<part>/
// <parts>/<base64url chunk>] -> "on" / "off" / "ok" / "bad". A part may be up to 1800 characters, so this prefix may also
// be up to kPresenceMax long.
static void (*g_namesCmd)(const char* path, size_t n, char* reply, size_t replyCap);
// set by stonehearth_expanded.cpp (open_url.h openurl::ui_cmd): GET /stonehearth/ui/stonehearth_expanded_hook/open_url/<name> -> one of our
// fixed support links in the default browser. Gets only <name> (the bytes after the prefix); reply "ok" / "dry" / "busy" /
// "refused" / "fail".
static void (*g_openUrlCmd)(const char* name, size_t n, char* reply, size_t replyCap);
// set by stonehearth_expanded.cpp (lua_gc_mode.h): GET /stonehearth/ui/stonehearth_expanded_hook/luagc[/0|/1] -> the Settings page's
// "Lua garbage collector" row: "g<avail><src><choice>"; /0 / /1 = the player's new choice. Gets only the bytes after the prefix.
static void (*g_luaGcCmd)(const char* tail, size_t n, char* reply, size_t replyCap);

// Answer a UI request with a short text body ourselves (docs\ui_host_engine_side.md section 5): build an engine
// rpc::HttpResponse with its own ctor 0x1E2750(out, status, const string& body, const string& mime) and resolve the
// request's HttpDeferred with 0x2322F0 (takes the response by value: the callee destroys it). Both strings stay within
// the 15-character small-string buffer, so no heap memory crosses between our CRT and the engine's. The dispatcher then
// still runs on the rewritten path; its own resolve is ignored because the deferred is already resolved (state 2).
typedef void* (*resp_ctor_t)(void* out, int status, const void* body, const void* mime);
typedef void (*resolve_t)(void* deferred, void* resp);
static void sso(EngString* s, const char* t) {
    memset(s, 0, sizeof(*s));
    size_t n = strlen(t); if (n > 15) n = 15;
    memcpy(s->u.buf, t, n); s->u.buf[n] = 0; s->size = n; s->cap = 15;
}
static void resolve_text(void* deferredSp, const char* text) {
    void* d = deferredSp ? *(void**)deferredSp : nullptr;
    if (!d || !g_eng) return;
    EngString body, mime; sso(&body, text); sso(&mime, "text/plain");
    alignas(16) uint8_t resp[0x90];
    memset(resp, 0, sizeof(resp));
    ((resp_ctor_t)(g_eng + 0x1E2750))(resp, 200, &body, &mime);
    ((resolve_t)(g_eng + 0x2322F0))(d, resp);
}
// every route below starts with kRoute; beta 1 used kOldRoute, which beta 2 still answers (hk_dispatch translates it)
static const char kRoute[] = "/stonehearth/ui/stonehearth_expanded_hook/";
static const char kOldRoute[] = "/stonehearth/ui/shperf_hook_only/";   // old-name-ok (beta 1)
static const char kMagic[] = "/stonehearth/ui/stonehearth_expanded_hook/ping";
static const char kGfx[]   = "/stonehearth/ui/stonehearth_expanded_hook/gfx";
static const char kUi[]    = "/stonehearth/ui/stonehearth_expanded_hook/uistatus";
static const char kUiRetry[] = "/stonehearth/ui/stonehearth_expanded_hook/uiretry";
static const char kVer[]   = "/stonehearth/ui/stonehearth_expanded_hook/version";   // launcher check + version handshake (always answered)
static const char kReady[] = "/stonehearth/ui/stonehearth_expanded_hook/ready";     // title screen up (+ "/game": a save loaded directly)
static const char kPresence[] = "/stonehearth/ui/stonehearth_expanded_hook/presence"; // discord.h (+ "/<payload>")
static const char kHashSame[] = "/stonehearth/ui/stonehearth_expanded_hook/hashsame/"; // base_hash.h (+ "<mod>/<saved>/<loaded>")
static const char kNetComp[] = "/stonehearth/ui/stonehearth_expanded_hook/netcomp"; // net_zlib.h (Settings "Multiplayer compression")
static const char kNames[] = "/stonehearth/ui/stonehearth_expanded_hook/names";       // names_file.h (+ "/<gen>/<part>/<parts>/<chunk>")
static const char kOpenUrl[] = "/stonehearth/ui/stonehearth_expanded_hook/open_url/"; // open_url.h (+ "<name>")
static const char kLuaGc[] = "/stonehearth/ui/stonehearth_expanded_hook/luagc";       // lua_gc_mode.h (+ "/0" or "/1")
static const char kReal[]  = "/stonehearth/ui/root/empty.html";
static_assert(sizeof(kReal) <= sizeof(kMagic) && sizeof(kReal) <= sizeof(kGfx) && sizeof(kReal) <= sizeof(kUi) &&
              sizeof(kReal) <= sizeof(kVer) && sizeof(kReal) <= sizeof(kReady) && sizeof(kReal) <= sizeof(kPresence) &&
              sizeof(kReal) <= sizeof(kHashSame) && sizeof(kReal) <= sizeof(kUiRetry) &&
              sizeof(kReal) <= sizeof(kNames) && sizeof(kReal) <= sizeof(kNetComp) && sizeof(kReal) <= sizeof(kOpenUrl) &&
              sizeof(kReal) <= sizeof(kLuaGc),
              "the replacement must fit in the original buffer");
static_assert(sizeof(kReal) <= sizeof(kOldRoute), "the replacement must fit in an old-route request too");
static_assert(sizeof(kOldRoute) < sizeof(kGfx), "the pre-check lets the old route's shortest requests in");
static_assert(sizeof(kUi) >= sizeof(kGfx) && sizeof(kVer) >= sizeof(kGfx) && sizeof(kReady) >= sizeof(kGfx) &&
              sizeof(kPresence) >= sizeof(kGfx) && sizeof(kHashSame) >= sizeof(kGfx) && sizeof(kUiRetry) >= sizeof(kGfx) &&
              sizeof(kNames) >= sizeof(kGfx) && sizeof(kNetComp) >= sizeof(kGfx) && sizeof(kOpenUrl) >= sizeof(kGfx) &&
              sizeof(kLuaGc) >= sizeof(kGfx),
              "hk_dispatch's length pre-check uses kGfx as the shortest path");
static_assert(sizeof(kNames) - 1 + 1 + 9 + 1 + 2 + 1 + 2 + 1 + 1800 < kPresenceMax, "a names part must fit under kPresenceMax");
static_assert(sizeof(SHEXP_HOOK_VERSION) <= 16, "the version reply must fit the 15-character small-string buffer");
static volatile LONG64 g_verServed, g_readyServed, g_oldRouteServed;

static void answer(uint8_t* req, char* p) {
    memcpy(p, kReal, sizeof(kReal));                            // includes the terminating 0
    *(size_t*)(req + 0x10) = sizeof(kReal) - 1;
}

static uint64_t hk_dispatch(void* client, uint8_t* req, void* deferred) {
    if (client && client != g_client) g_client = client;
    size_t size = *(size_t*)(req + 0x10), cap = *(size_t*)(req + 0x18);
    if (size >= sizeof(kOldRoute) - 1 && size < kPresenceMax && cap >= size) {
        char* const raw = cap > 15 ? *(char**)req : (char*)req;   // the engine's buffer: answer() writes kReal into it
        char* p = raw;
        std::string moved;
        if (memcmp(raw, kOldRoute, sizeof(kOldRoute) - 1) == 0) {
            // the old route of beta 1 / beta 2 (renamed for beta 3): answered as ours for one version, so an old page (the Workshop
            // pop-up script) still finds the hook. The handlers parse the translated copy; answer() writes to raw.
            moved.assign(kRoute, sizeof(kRoute) - 1);
            moved.append(raw + sizeof(kOldRoute) - 1, size - (sizeof(kOldRoute) - 1));
            p = &moved[0]; size = moved.size();
            if (InterlockedIncrement64(&g_oldRouteServed) == 1) logf("ui_brand: a request on the old route (beta 1 / 2) - answered as %s...", kRoute);
        }
        if (size < sizeof(kGfx) - 1) return g_orig(client, req, deferred);
        if (g_presenceCmd && memcmp(p, kPresence, sizeof(kPresence) - 1) == 0 &&
            (size == sizeof(kPresence) - 1 || p[sizeof(kPresence) - 1] == '/')) {
            char reply[16] = {};
            g_presenceCmd(p, size, reply, sizeof(reply));
            if (reply[0]) resolve_text(deferred, reply);
            answer(req, raw);
        } else if (g_namesCmd && memcmp(p, kNames, sizeof(kNames) - 1) == 0 &&
                   (size == sizeof(kNames) - 1 || p[sizeof(kNames) - 1] == '/')) {
            char reply[16] = {};
            g_namesCmd(p, size, reply, sizeof(reply));
            if (reply[0]) resolve_text(deferred, reply);
            answer(req, raw);
        } else if (size >= 256) {
            // only the presence and names prefixes may be this long; everything else keeps the old limit
        } else if (g_answerBrand && size == sizeof(kMagic) - 1 && memcmp(p, kMagic, size) == 0) {
            answer(req, raw);
            if (InterlockedIncrement64(&g_served) == 1) logf("ui_brand: UI asked whether the hook is loaded - answered yes");
        } else if (g_gfxCmd && memcmp(p, kGfx, sizeof(kGfx) - 1) == 0 && (size == sizeof(kGfx) - 1 || p[sizeof(kGfx) - 1] == '/')) {
            char reply[16] = {};
            g_gfxCmd(p, size, reply, sizeof(reply));
            if (reply[0]) resolve_text(deferred, reply);
            answer(req, raw);
        } else if (g_hashSameCmd && size > sizeof(kHashSame) - 1 && memcmp(p, kHashSame, sizeof(kHashSame) - 1) == 0) {
            char reply[16] = {};
            g_hashSameCmd(p, size, reply, sizeof(reply));
            if (reply[0]) resolve_text(deferred, reply);
            answer(req, raw);
        } else if (g_openUrlCmd && size > sizeof(kOpenUrl) - 1 && memcmp(p, kOpenUrl, sizeof(kOpenUrl) - 1) == 0) {
            char reply[16] = {};
            g_openUrlCmd(p + sizeof(kOpenUrl) - 1, size - (sizeof(kOpenUrl) - 1), reply, sizeof(reply));
            if (reply[0]) resolve_text(deferred, reply);
            answer(req, raw);
        } else if (g_uiStatus && size == sizeof(kUi) - 1 && memcmp(p, kUi, size) == 0) {
            char reply[16] = {};
            g_uiStatus(reply, sizeof(reply));
            if (reply[0]) resolve_text(deferred, reply);
            answer(req, raw);
        } else if (g_uiRetry && size == sizeof(kUiRetry) - 1 && memcmp(p, kUiRetry, size) == 0) {
            char reply[16] = {};
            g_uiRetry(reply, sizeof(reply));
            if (reply[0]) resolve_text(deferred, reply);
            answer(req, raw);
        } else if (g_luaGcCmd && memcmp(p, kLuaGc, sizeof(kLuaGc) - 1) == 0 &&
                   (size == sizeof(kLuaGc) - 1 || p[sizeof(kLuaGc) - 1] == '/')) {
            char reply[16] = {};
            g_luaGcCmd(p + sizeof(kLuaGc) - 1, size - (sizeof(kLuaGc) - 1), reply, sizeof(reply));
            if (reply[0]) resolve_text(deferred, reply);
            answer(req, raw);
        } else if (g_netComp && size == sizeof(kNetComp) - 1 && memcmp(p, kNetComp, size) == 0) {
            char reply[16] = {};
            g_netComp(reply, sizeof(reply));
            if (reply[0]) resolve_text(deferred, reply);
            answer(req, raw);
        } else if (size == sizeof(kVer) - 1 && memcmp(p, kVer, size) == 0) {
            // always answered (whatever ui_brand says): the launcher check (stonehearth/ui/stonehearth_expanded/launcher_check.js)
            // tells "no hook" (404) from "hook, this version"; the launcher sees the UI is up (stage UiConnected)
            resolve_text(deferred, SHEXP_HOOK_VERSION);
            answer(req, raw);
            lstatus::stage(lstatus::UiConnected);
            if (InterlockedIncrement64(&g_verServed) == 1) logf("launcher check: the UI asked for the hook version - answered " SHEXP_HOOK_VERSION);
        } else if (memcmp(p, kReady, sizeof(kReady) - 1) == 0 &&
                   (size == sizeof(kReady) - 1 || (size == sizeof(kReady) - 1 + 5 && memcmp(p + sizeof(kReady) - 1, "/game", 5) == 0))) {
            // the title screen is up (or a save loaded without it: ".../ready/game"): the launcher may close
            bool game = size != sizeof(kReady) - 1;
            answer(req, raw);
            lstatus::stage(game ? lstatus::GameReady : lstatus::MenuReady);
            if (InterlockedIncrement64(&g_readyServed) == 1) logf("launcher check: the UI reports %s", game ? "a game loaded" : "the title screen is up");
        }
    }
    return g_orig(client, req, deferred);
}

static bool install(uint8_t* eng, bool answerBrand) {
    g_answerBrand = answerBrand;
    g_eng = eng;
    if (!g_orig)
        install_hook(eng + kSiteDispatch.rva, kSiteDispatch.expect, kSiteDispatch.stolen, (void*)hk_dispatch, kSiteDispatch.name, (void**)&g_orig);
    return g_orig != nullptr;
}

}   // namespace brand

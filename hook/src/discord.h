// discord.h - Discord Rich Presence (docs\discord_presence.md). Hook glue for discord_core.h: the UI request prefix
// /stonehearth/ui/stonehearth_expanded_hook/presence[/<base64url payload>] (brand.h) -> dsc::Client::ui_update.
// Switch: discord=1 in features.ini (default on; 0 = the prefix stays a 404, the UI shows no Discord row and sends
// nothing). SHEXP_NO_USER_SETTINGS=1 (benchmarks, test scripts): answered "off", Discord is never touched.
// The player's own choice (Settings, System tab: On / On, with town name; no Off since the 2026-11-22 play test) lives
// in user_settings.json and is applied by the UI script. Included by stonehearth_expanded.cpp after brand.h.
// install() (the hook's init thread, ~3 s after launch) also sends the start card "Starting the game", so Discord's own
// detected "Playing Stonehearth" is replaced before the game's UI exists (user, play test 2026-11-22). Our launcher's
// own cards ("In the launcher", "Starting the game") use the same fields (docs\discord_presence.md section 13), and its
// PLAY time arrives as SHEXP_DISCORD_START, so the elapsed time carries on across the handover.
//
// Join through Discord (discord_join; ON by default since beta 3, which is the two-player join test: the one line is the
// default in stonehearth_expanded.cpp's feature list; one player turns it off with discord_join=0 in features.user.ini; docs\discord_presence.md
// sections 6.3, 11.3, 15). Multiplayer stays on Steam: Discord only carries the host's Steam ID + token to the game's
// own Steam join. A detour on the SteamHelper callback pump 0x278a20 (the server main loop calls it with the SteamHelper
// singleton; it ends in SteamAPI_RunCallbacks, where Steam's own "Join Game" runs) does both halves, on the main thread:
// - host: SteamHelper+0xF0 is the connect string the engine advertises to Steam (" --multiplayer.steam.id=x<id>
//   --multiplayer.steam.token=x<uuid>", the engine's "x" in front of both values; built by 0x77a6c0 while remote
//   connections are on and there is room, emptied by 0x26f020 otherwise). About twice a second it is read; a
//   well-formed one becomes the join secret (dsc::parse_connect).
// - joiner: a join from Discord (ACTIVITY_JOIN, validated in discord_core.h) waits up to 3 minutes for the title
//   screen, then goes to the engine's own handler 0x271d70 with a GameRichPresenceJoinRequested_t that we build from the
//   checked Steam ID and token, right after Steam's own callbacks: the same call Steam's "Join Game" makes.
//   With discord_join_flash (default on, discord_join_flash.h) the same join also flashes the game window's taskbar
//   button until it is brought up and asks Windows to bring it to the front (release plan item 30).
#include "discord_core.h"
#include "discord_join_flash.h"

namespace discord {

static dsc::Client* g_client;                // heap object, never destroyed (no waiting in DllMain at exit)
static bool g_off;                           // benchmark / test run
static volatile LONG g_firstAsk;
static const char kPrefix[] = "/stonehearth/ui/stonehearth_expanded_hook/presence";

// ---------------------------------------------------------------- Join (discord_join=1 only)
struct JoinRequested { uint64_t steamIdFriend; char connect[256]; };   // GameRichPresenceJoinRequested_t (Steamworks layout)
static_assert(sizeof(JoinRequested) == 264, "GameRichPresenceJoinRequested_t is a CSteamID and char[256]");
static const Site kSiteSteamPump = { 0x278A20, {0x40,0x53,0x48,0x83,0xEC,0x20,0x80,0xB9,0x11,0x01,0x00,0x00,0x00,0x48,0x8B,0xD9}, 6,
                                     "SteamHelper callback pump (Discord Join)" };   // push rbx; sub rsp,20h | cmp byte [rcx+111h],0
static const uint32_t kRvaSteamJoinHandler = 0x271D70;   // the GameRichPresenceJoinRequested_t handler: parses, then connects
static const uint32_t kOffConnectString = 0xF0;          // SteamHelper: std::string, the advertised connect string ("" = not joinable)
static const uint64_t kJoinWaitMs = 180000;              // a join waits this long for the title screen
typedef void (*pump_t)(void* steamHelper);
typedef void (*join_handler_t)(void* steamHelper, JoinRequested* request);
static pump_t g_pumpOrig;
static uint8_t* g_eng;
static SRWLOCK g_joinLock = SRWLOCK_INIT;
static std::string g_pendId, g_pendToken;    // a join from Discord waiting for the title screen (under g_joinLock)
static uint64_t g_pendAt;
static uint64_t g_lastConnectCheck;          // main thread only
static std::string g_lastConnect;            // main thread only
static volatile LONG g_joinFaults;

// discord_core.h's worker: a validated join from Discord. Copy (the main thread hands it on), and with
// discord_join_flash the window flash, which runs on a thread of its own (djflash::on_join never blocks).
static volatile LONG g_pendFlag;             // a join is waiting (lets the main thread skip the lock otherwise)
static void on_discord_join(const std::string& steamId, const std::string& token) {
    AcquireSRWLockExclusive(&g_joinLock);
    g_pendId = steamId; g_pendToken = token; g_pendAt = GetTickCount64();
    InterlockedExchange(&g_pendFlag, 1);
    ReleaseSRWLockExclusive(&g_joinLock);
    djflash::on_join();
}

// Main thread, after Steam's callbacks. Returns true when `out` holds a join to hand to the engine now.
static bool join_tick(void* sh, JoinRequested* out) {
    const uint64_t now = GetTickCount64();
    if (now - g_lastConnectCheck >= 500) {               // the host's side: is the game advertised, and with what?
        g_lastConnectCheck = now;
        const EngString* es = (const EngString*)((const uint8_t*)sh + kOffConnectString);
        std::string c;
        if (es->size <= 300 && es->cap >= es->size && es->cap < (1u << 20)) c.assign(es_data(es), es->size);
        if (c != g_lastConnect) {
            g_lastConnect = c;
            std::string id, token;
            const bool ok = !c.empty() && dsc::parse_connect(c, id, token);
            g_client->set_join_secret(ok ? dsc::make_secret(id, token) : std::string());
            logf("discord join: %s", c.empty() ? "the game is not open to joins now (no Steam connect string)"
                                    : ok ? "the game is open to joins through Steam - Join can be offered on the card"
                                         : "the engine's connect string has an unexpected form - no Join offered");
        }
    }
    if (!g_pendFlag) return false;                       // the usual case: no join waiting
    std::string id, token; bool expired = false;
    AcquireSRWLockExclusive(&g_joinLock);
    if (!g_pendId.empty()) {
        if (now - g_pendAt > kJoinWaitMs) { g_pendId.clear(); g_pendToken.clear(); expired = true; }
        else if (g_client->ui_at_title()) { id.swap(g_pendId); token.swap(g_pendToken); }
    }
    if (g_pendId.empty()) InterlockedExchange(&g_pendFlag, 0);
    ReleaseSRWLockExclusive(&g_joinLock);
    if (expired) logf("discord join: a join from Discord was dropped - the game was not at the title screen within 3 minutes");
    if (id.empty()) return false;
    const std::string cs = dsc::connect_string(id, token);
    if (cs.size() >= sizeof(out->connect)) return false;
    memset(out, 0, sizeof(*out));
    out->steamIdFriend = _strtoui64(id.c_str(), nullptr, 10);
    memcpy(out->connect, cs.data(), cs.size());
    logf("discord join: handing the join to the game's own Steam join (as Steam's \"Join Game\")");
    return true;
}

static void hk_steam_pump(void* sh) {
    g_pumpOrig(sh);                                      // the engine's own pump, Steam's callbacks included
    if (g_joinFaults) return;
    JoinRequested jr;
    bool go = false;
    __try { go = join_tick(sh, &jr); }
    __except (EXCEPTION_EXECUTE_HANDLER) {
        InterlockedIncrement(&g_joinFaults);             // our code only (the engine call is below, outside the guard)
        logf("discord join: exception 0x%08lX in the join check - Join off for this session", GetExceptionCode());
        go = false;
    }
    if (go) ((join_handler_t)(g_eng + kRvaSteamJoinHandler))(sh, &jr);
}

// Called by brand.h's dispatcher hook on the client thread: decode + copy + wake the worker, never any pipe I/O.
static void ui_cmd(const char* path, size_t n, char* reply, size_t cap) {
    const char* status = "off";
    try {
        if (!g_off && g_client) {
            const size_t pl = sizeof(kPrefix) - 1;
            if (n > pl + 1 && path[pl] == '/') {
                std::string raw; dsc::Fields f;
                status = (dsc::b64url_decode(path + pl + 1, n - pl - 1, raw) && dsc::parse_fields(raw, f))
                         ? g_client->ui_update(f) : "bad";
            } else {
                status = g_client->status();
            }
        }
    } catch (...) {
        status = "dead";
    }
    if (InterlockedIncrement(&g_firstAsk) == 1) logf("discord: the UI's presence script is running - answered \"%s\"", status);
    strncpy_s(reply, cap, status, _TRUNCATE);
}

// eng: stonehearthd.dll's base. join: discord_join=1 (the pump detour goes in before the worker starts, so the worker
// never runs with Join half set up). joinFlash: discord_join_flash=1 (only with Join on).
static bool install(uint8_t* eng, bool join, bool joinFlash) {
    wchar_t nu[8];
    g_off = GetEnvironmentVariableW(L"SHEXP_NO_USER_SETTINGS", nu, 8) > 0 && nu[0] == L'1';
    dsc::g_log = &logf;
    if (!g_client) g_client = new dsc::Client();
    brand::g_presenceCmd = &ui_cmd;
    if (join && !g_off && eng && !g_pumpOrig) {
        g_eng = eng;
        g_client->onJoin = &on_discord_join;             // set before the detour can run its first check
        g_client->cfg.joinEnabled = true;
        install_hook(eng + kSiteSteamPump.rva, kSiteSteamPump.expect, kSiteSteamPump.stolen, (void*)hk_steam_pump,
                     kSiteSteamPump.name, (void**)&g_pumpOrig);
        if (!g_pumpOrig) { g_client->cfg.joinEnabled = false; g_client->onJoin = nullptr; }
        logf("discord join (discord_join=1): %s", g_pumpOrig ? "ON - join secrets on the host's card, ACTIVITY_JOIN to the game's Steam join"
                                                            : "OFF (the Steam callback pump was not hooked)");
        djflash::g_on = g_pumpOrig && joinFlash;           // before the worker starts: no join can come in yet
        if (g_pumpOrig)
            logf("discord join flash (discord_join_flash=%d): %s", joinFlash ? 1 : 0,
                 joinFlash ? "ON - a join from Discord flashes the game window's taskbar button and asks Windows to bring it up"
                           : "off - a join from Discord leaves the game window as it is");
    } else if (join && g_off) {
        logf("discord join: off in this run (SHEXP_NO_USER_SETTINGS=1)");
    }
    if (!g_off) {                                          // starts the worker; never in benchmark / test runs
        wchar_t ls[24] = {};
        DWORD n = GetEnvironmentVariableW(L"SHEXP_DISCORD_START", ls, 24);
        uint64_t start = (n > 0 && n < 24) ? dsc::launcher_start(ls, dsc::unix_now()) : 0;
        if (n > 0) logf("discord: SHEXP_DISCORD_START from the launcher %s", start ? "used (the elapsed time continues)" : "ignored (not a recent Unix time)");
        g_client->start_card(dsc::start_fields(), start);
    }
    return true;
}

}   // namespace discord

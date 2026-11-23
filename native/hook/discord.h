// discord.h - Discord Rich Presence (docs\discord_presence.md). Hook glue for discord_core.h: the UI request prefix
// /stonehearth/ui/shperf_hook_only/presence[/<base64url payload>] (brand.h) -> dsc::Client::ui_update.
// Switch: discord=1 in features.ini (default on; 0 = the prefix stays a 404, the UI shows no Discord row and sends
// nothing). SHPERF_NO_USER_SETTINGS=1 (benchmarks, test scripts): answered "off", Discord is never touched.
// The player's own choice (Settings, System tab: On / On, with town name; no Off since the 2026-11-22 play test) lives
// in user_settings.json and is applied by the UI script. Included by shperf_hook.cpp after brand.h.
// install() (the hook's init thread, ~3 s after launch) also sends the start card "Starting the game", so Discord's own
// detected "Playing Stonehearth" is replaced before the game's UI exists (user, play test 2026-11-22). Our launcher's
// own cards ("In the launcher", "Starting the game") use the same fields (docs\discord_presence.md section 13), and its
// PLAY time arrives as SHEXP_DISCORD_START, so the elapsed time carries on across the handover.
#include "discord_core.h"

namespace discord {

static dsc::Client* g_client;                // heap object, never destroyed (no waiting in DllMain at exit)
static bool g_off;                           // benchmark / test run
static volatile LONG g_firstAsk;
static const char kPrefix[] = "/stonehearth/ui/shperf_hook_only/presence";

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

static bool install() {
    wchar_t nu[8];
    g_off = GetEnvironmentVariableW(L"SHPERF_NO_USER_SETTINGS", nu, 8) > 0 && nu[0] == L'1';
    dsc::g_log = &logf;
    if (!g_client) g_client = new dsc::Client();
    brand::g_presenceCmd = &ui_cmd;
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

// platform.h - Linux / Steam Deck (Proton) detection + wine_safe, the hook glue for platform_core.h (what is held off
// under Wine and why: platform_core.h). Included by stonehearth_expanded.cpp after the feature list and logf().
//   - plat_init(): init_thread, right after features.ini (+ features.user.ini) is read and before anything that
//     wine_safe holds off is installed (ui_remote.h Install, discord.h). Reads ntdll's Wine exports, the environment,
//     RtlGetVersion and (under Wine only) the running exe's manifest; logs the platform line(s); applies wine_safe.
//   - plat_summary(f): summary.txt rows platform_* (write_snapshot).
// No Wine: one hook.log line + two summary rows, nothing else changes.
#pragma once
#include "platform_core.h"

static plat::Info g_platInfo;
static plat::Safe g_platSafe;

// An environment variable as text ("" = not set); long values (STEAM_COMPAT_TOOL_PATHS) are read whole.
static std::string plat_env(const char* name, bool* set) {
    char shortBuf[256];
    DWORD n = GetEnvironmentVariableA(name, shortBuf, sizeof(shortBuf));
    *set = n > 0;
    if (n == 0) return std::string();
    if (n < sizeof(shortBuf)) return std::string(shortBuf, n);
    std::string big(n, '\0');                              // n = the size needed, with the terminating 0
    DWORD m = GetEnvironmentVariableA(name, &big[0], n);
    big.resize(m < n ? m : 0);
    return big;
}

// The running exe's manifest (RT_MANIFEST 24, CREATEPROCESS_MANIFEST_RESOURCE_ID 1): heapType SegmentHeap? 1 / 0 / -1
static int plat_exe_segment_heap() {
    HMODULE exe = GetModuleHandleW(nullptr);
    HRSRC r = FindResourceW(exe, MAKEINTRESOURCEW(1), MAKEINTRESOURCEW(24));
    if (!r) return 0;                                      // no manifest: no segment heap asked for
    const DWORD n = SizeofResource(exe, r);
    HGLOBAL g = LoadResource(exe, r);
    const char* p = g ? (const char*)LockResource(g) : nullptr;
    if (!p || !n) return -1;
    return plat::manifest_has_segment_heap(p, n) ? 1 : 0;
}

static void plat_log_line(const char* line) { logf("%s", line); }

static void plat_init() {
    plat::Source s;
    HMODULE nt = GetModuleHandleW(L"ntdll.dll");
    if (nt) {
        s.getVersion = (plat::str_fn)(void*)GetProcAddress(nt, "wine_get_version");
        if (s.getVersion) {                                // the other exports matter only under Wine
            s.getBuildId = (plat::str_fn)(void*)GetProcAddress(nt, "wine_get_build_id");
            s.getHostVersion = (plat::host_fn)(void*)GetProcAddress(nt, "wine_get_host_version");
        }
        typedef LONG(WINAPI * RtlGetVersion_t)(OSVERSIONINFOW*);
        OSVERSIONINFOW vi = {sizeof(vi)};
        auto rtl = (RtlGetVersion_t)(void*)GetProcAddress(nt, "RtlGetVersion");
        if (rtl && rtl(&vi) == 0) { s.winMajor = vi.dwMajorVersion; s.winMinor = vi.dwMinorVersion; s.winBuild = vi.dwBuildNumber; }
    }
    bool fakeSet = false, dataSet = false, toolsSet = false, deckSet = false, osSet = false;
    const std::string fake = plat_env("SHEXP_FAKE_WINE", &fakeSet);
    s.fakeWine = fakeSet ? fake.c_str() : nullptr;
    s.fakeAllowed = !g_playerMode;                         // a developer test switch: dev runs only
    const bool wineish = s.getVersion || (plat::is_one(s.fakeWine) && s.fakeAllowed);
    std::string data, tools, deck, os;
    if (wineish) {                                         // Windows reads nothing more (no new behaviour there)
        data = plat_env("STEAM_COMPAT_DATA_PATH", &dataSet);
        tools = plat_env("STEAM_COMPAT_TOOL_PATHS", &toolsSet);
        deck = plat_env("SteamDeck", &deckSet);
        os = plat_env("SteamOS", &osSet);
        s.compatData = dataSet ? data.c_str() : nullptr;
        s.compatTools = toolsSet ? tools.c_str() : nullptr;
        s.steamDeck = deckSet ? deck.c_str() : nullptr;
        s.steamOs = osSet ? os.c_str() : nullptr;
        s.exeSegmentHeap = plat_exe_segment_heap();
    }
    g_platInfo = plat::detect(s);
    g_platSafe = plat::apply(g_platInfo, g_feat.wineSafe, g_feat.discord, g_feat.discordJoin, g_feat.discordJoinFlash);
    plat::log_block(g_platInfo, g_feat.wineSafe, g_platSafe, &plat_log_line);
}

static void plat_summary(FILE* f) { plat::summary_rows(f, g_platInfo, g_feat.wineSafe, g_platSafe); }

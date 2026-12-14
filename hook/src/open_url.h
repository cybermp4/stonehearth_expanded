// open_url.h - the title screen's support links open in the player's default browser, not in the Steam overlay
// (user 2026-11-23: "if possible can the support links open a browser and not open through steam" ... "the user's
// default browser choice"). Included by stonehearth_expanded.cpp after brand.h; docs\title_corner.md "Links in the browser".
//
// The engine's radiant:open_url_external hands every link to the Steam overlay's browser (ISteamFriends::
// ActivateGameOverlayToWebPage, decompile 0x18026ed00). Our hook-only route instead:
//   GET /stonehearth/ui/stonehearth_expanded_hook/open_url/<name>     (brand.h dispatcher; brand.h passes only <name>)
// The page sends a link NAME, never an address: the address comes from the fixed table below, so no page or mod can
// make the game open any other address, and no address from the page is parsed or passed on. A name must equal one
// of the table's names exactly (same length, same bytes); anything else is refused and logged.
// Replies (the response body, at most 15 characters):
//   "ok"       handed to Windows (ShellExecuteExW "open" on a worker thread: the player's default browser)
//   "dry"      SHEXP_OPEN_URL_DRYRUN=1 (automated tests): checked and logged like "ok", nothing opened
//   "busy"     another link was opened less than kGapMs ago: nothing opened (a double click, or a script in a loop)
//   "refused"  not one of the names: nothing opened
//   "fail"     an earlier open failed in Windows (no browser for https): nothing tried; the page uses the Steam overlay
//   "limit"    kOpenMax links were opened in this game session already: nothing opened; the page uses the Steam
//              overlay (security review 2026-11-23, L3: a script in a loop opens at most kOpenMax browser tabs)
//   "mode dry" / "mode live"   for the name "mode" (tests, before they click: never open a browser in a test that
//              lost its SHEXP_OPEN_URL_DRYRUN on the way to the game); opens nothing
// One log line per request (the refused / busy lines stop after kLogMax each).
//
// The decision part is self-contained (offline test hook\test\open_url_test.cpp); the Windows part is guarded by
// OPENURL_OFFLINE.
#pragma once
#include <cstdint>
#include <cstring>
#include <cstdio>
#ifndef OPENURL_OFFLINE
#include <shellapi.h>        // not in windows.h under WIN32_LEAN_AND_MEAN
#include <objbase.h>
#endif

namespace openurl {

struct Link { const char* name; const char* url; const char* what; };
// The only addresses the game opens this way. Every url: "https://" + one of our hosts + a plain path (letters,
// digits, '_', '-', '/', '.'), checked by the offline test, which also checks that the interface scripts use exactly
// these addresses (title_corner.js LINKS, launcher_check.js LINKS).
static const Link kLinks[] = {
    { "ace_kofi",        "https://ko-fi.com/stonehearth_ace",                   "ACE's Ko-fi (corner icon)" },
    { "ace_discord",     "https://discord.gg/JunvKqqRKc",                       "ACE's Discord (corner icon)" },
    { "project_steam",   "https://steamcommunity.com/id/Cyber_mp4/myworkshopfiles/?appid=253250", "the author's other mods (corner link icon)" },
    { "project_discord", "https://discord.com/invite/GmRGnuyyxT",               "Stonehearth Expanded's Discord (corner link icon)" },
    { "project_kofi",    "https://ko-fi.com/projectcyber",                      "Stonehearth Expanded's Ko-fi (corner link icon)" },
    { "project_page",    "https://github.com/cybermp4/stonehearth_expanded",    "the project page (version line, corner GitHub icon)" },
};
static const int kLinkCount = (int)(sizeof(kLinks) / sizeof(kLinks[0]));
static const size_t kNameMax = 24;          // longer requests are refused without a look at the table
static const uint64_t kGapMs = 2000;        // at most one open per 2 s
static const int kLogMax = 20;              // refused / busy / limit log lines per session (then one "no more" line)
static const int kOpenMax = 20;             // links opened (or dry-run opened) per game session, then "limit"

enum Verdict { Open, Dry, Busy, Refused, Failed, ModeDry, ModeLive, Limited };

// <name> (the bytes after the route prefix) -> index into kLinks, or -1. Exact match only.
static int find(const char* name, size_t n) {
    if (!name || n == 0 || n > kNameMax) return -1;
    for (int i = 0; i < kLinkCount; i++)
        if (strlen(kLinks[i].name) == n && memcmp(kLinks[i].name, name, n) == 0) return i;
    return -1;
}

struct State { uint64_t lastMs = 0; bool any = false; bool shellFailed = false; int opens = 0; };

// The whole decision for one request at time nowMs (milliseconds, any monotonic clock). Only Open and Dry take the
// slot (st.lastMs) and count towards kOpenMax; Refused / Busy / Failed / Limited / the mode question change nothing.
static Verdict decide(State& st, const char* name, size_t n, uint64_t nowMs, bool dry, int* index) {
    int i = find(name, n);
    if (index) *index = i;
    if (name && n == 4 && memcmp(name, "mode", 4) == 0) return dry ? ModeDry : ModeLive;
    if (i < 0) return Refused;
    if (st.shellFailed && !dry) return Failed;
    if (st.opens >= kOpenMax) return Limited;
    if (st.any && nowMs - st.lastMs < kGapMs) return Busy;
    st.any = true; st.lastMs = nowMs; st.opens++;
    return dry ? Dry : Open;
}

static const char* reply_text(Verdict v) {
    switch (v) {
    case Open: return "ok";
    case Dry: return "dry";
    case Busy: return "busy";
    case Failed: return "fail";
    case ModeDry: return "mode dry";
    case ModeLive: return "mode live";
    case Limited: return "limit";
    default: return "refused";
    }
}

// A refused name for the log: at most 32 characters, anything but [a-z0-9_] shown as '?'.
static void printable(const char* s, size_t n, char* out, size_t cap) {
    size_t k = 0;
    for (size_t i = 0; i < n && k + 1 < cap && k < 32; i++) {
        char c = s[i];
        out[k++] = ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_') ? c : '?';
    }
    if (cap) out[k < cap ? k : cap - 1] = 0;
}

#ifndef OPENURL_OFFLINE
// ---- Windows part
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "ole32.lib")
static SRWLOCK g_lock = SRWLOCK_INIT;
static State g_state;
static bool g_dry;
static volatile LONG g_refusals, g_busies, g_opens, g_modes, g_limits;

static DWORD WINAPI open_thread(void* p) {
    int i = (int)(intptr_t)p;
    wchar_t url[128] = {};
    for (size_t k = 0; kLinks[i].url[k] && k + 1 < 128; k++) url[k] = (wchar_t)kLinks[i].url[k];   // ASCII only
    // Microsoft: ShellExecute callers initialize COM (apartment-threaded, no OLE1 DDE); SEE_MASK_NOASYNC because
    // this thread ends right after the call; SEE_MASK_FLAG_NO_UI: no error box over the game.
    HRESULT co = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    SHELLEXECUTEINFOW sei = {};
    sei.cbSize = sizeof(sei);
    sei.fMask = SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI;
    sei.lpVerb = L"open";
    sei.lpFile = url;
    sei.nShow = SW_SHOWNORMAL;
    BOOL ok = ShellExecuteExW(&sei);
    DWORD err = ok ? 0 : GetLastError();
    if (SUCCEEDED(co)) CoUninitialize();
    if (ok) {
        logf("open_url: %s handed to the default browser (%s)", kLinks[i].url, kLinks[i].name);
    } else {
        AcquireSRWLockExclusive(&g_lock); g_state.shellFailed = true; ReleaseSRWLockExclusive(&g_lock);
        logf("open_url: %s could not be opened (ShellExecuteEx error %lu); from now on the links use the Steam overlay",
             kLinks[i].url, err);
    }
    return 0;
}

// brand.h dispatcher: .../open_url/<name> (name = the bytes after the prefix, n of them)
static void ui_cmd(const char* name, size_t n, char* reply, size_t cap) {
    int i = -1;
    AcquireSRWLockExclusive(&g_lock);
    Verdict v = decide(g_state, name, n, GetTickCount64(), g_dry, &i);
    double ago = g_state.any ? (double)(GetTickCount64() - g_state.lastMs) / 1000.0 : 0.0;
    ReleaseSRWLockExclusive(&g_lock);
    if (cap) strcpy_s(reply, cap, reply_text(v));
    switch (v) {
    case Open: {
        HANDLE t = CreateThread(nullptr, 0, open_thread, (void*)(intptr_t)i, 0, nullptr);
        if (t) CloseHandle(t);
        else { strcpy_s(reply, cap, "fail"); logf("open_url: %s: no worker thread (error %lu), not opened", kLinks[i].url, GetLastError()); }
        InterlockedIncrement(&g_opens);
        break;
    }
    case Dry:
        logf("open_url: %s (%s, %s) - dry run (SHEXP_OPEN_URL_DRYRUN=1), not opened", kLinks[i].url, kLinks[i].name, kLinks[i].what);
        break;
    case Busy: {
        LONG k = InterlockedIncrement(&g_busies);
        if (k <= kLogMax) logf("open_url: %s not opened - another link was opened %.1f s ago (one per %.0f s)", kLinks[i].name, ago, kGapMs / 1000.0);
        else if (k == kLogMax + 1) logf("open_url: more 'busy' requests; not logged any more");
        break;
    }
    case Failed:
        logf("open_url: %s not tried - an earlier open failed in Windows; the page uses the Steam overlay", kLinks[i].name);
        break;
    case ModeDry:
    case ModeLive:
        if (InterlockedIncrement(&g_modes) <= kLogMax) logf("open_url: the UI asked for the mode: %s", g_dry ? "dry run" : "live");
        break;
    case Limited: {
        LONG k = InterlockedIncrement(&g_limits);
        if (k <= kLogMax) logf("open_url: %s not opened - %d links were opened in this game session already (the most there "
                               "may be); the page uses the Steam overlay", kLinks[i].name, kOpenMax);
        else if (k == kLogMax + 1) logf("open_url: more requests over the session's limit; not logged any more");
        break;
    }
    default: {
        LONG k = InterlockedIncrement(&g_refusals);
        char shown[40]; printable(name, n, shown, sizeof(shown));
        if (k <= kLogMax) logf("open_url: refused a request for '%s' (%zu bytes): not one of our link names, nothing opened", shown, n);
        else if (k == kLogMax + 1) logf("open_url: more refused requests; not logged any more");
        break;
    }
    }
}

static void install() {
    wchar_t v[8] = {};
    g_dry = GetEnvironmentVariableW(L"SHEXP_OPEN_URL_DRYRUN", v, 8) > 0 && v[0] == L'1';
    logf("open_url (UI route .../open_url/<name>: %d fixed links in the default browser, one per %.0f s, at most %d per "
         "session): ON%s", kLinkCount,
         kGapMs / 1000.0, kOpenMax, g_dry ? " - DRY RUN (SHEXP_OPEN_URL_DRYRUN=1): logged, nothing opened" : "");
}
#endif

}   // namespace openurl

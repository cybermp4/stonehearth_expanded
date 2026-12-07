// platform_core.h - Linux / Steam Deck (Proton) detection and the wine_safe decisions, without any engine dependency
// (the hook glue is platform.h; offline test hook\test\platform_test.cpp, build_platform_test.cmd).
//
// Stonehearth runs on Linux and the Steam Deck only through Proton (Wine). Nothing of ours has been tested there (user
// decision 2026-12-05: "Yes do that and if possible logs for Linux users"), so under Wine the parts that cannot work
// there or are risky are held off by ONE switch, wine_safe (features.ini, default 1; wine_safe=0 lets a Linux player try
// everything), and hook.log / summary.txt say what the system is.
//
// Detection (nothing else is needed, and nothing is changed on Windows):
//   - Wine        ntdll.dll exports wine_get_version (Wine's own marker; Windows never has it)
//   - version     wine_get_version()                    e.g. "9.0"
//   - build       wine_get_build_id() (optional export)  e.g. "wine-9.0 (Proton-9.0-4)"
//   - host        wine_get_host_version(&sys, &release)  e.g. "Linux" "6.1.52-valve16-1-neptune-61"
//   - Proton      STEAM_COMPAT_DATA_PATH or STEAM_COMPAT_TOOL_PATHS in the environment (Steam sets both for a Proton
//                 game; Wine passes the Unix environment on). Only folder NAMES are kept: the last path component of
//                 each ':'-separated tool path ("Proton 9.0 (Beta)", "SteamLinuxRuntime_sniper") and the last two of
//                 the compat data path ("compatdata/253250"). A whole Unix path holds /home/<linux user>, and the bug
//                 report's redaction only knows Windows paths and the Windows user name ("steamuser" under Proton).
//   - Steam Deck  SteamDeck=1 in the environment (Steam sets it on a Deck); SteamOS=1 is noted when present.
//   - fake        SHEXP_FAKE_WINE=1 in a DEV run (a developer test on Windows: the whole wine_safe path without Linux):
//                 the detection reports Wine with version "fake", build "SHEXP_FAKE_WINE", host "Linux fake". The
//                 Proton / Deck hints still come from the real environment. Player installs ignore it (and say so).
// Every string from Wine or the environment is cleaned: printable ASCII only (anything else -> '?'), at most kMaxText.
//
// wine_safe=1 under Wine holds off (each: what it needs that Wine does not have, or why it is risky):
//   - ui_host (Modern interface): ShUiHost.exe is Chromium 156 (CEF) in a second process, frames over a pipe + shared
//     memory, optional GPU frame sharing through D3D11/DXGI interop; never tried under Wine, and a failure there costs
//     the 10 s start-up wait and a warning box. The game uses Classic (Chrome 54, in-process) at once. The UI status
//     code says engine 'c' reason '9' when Modern was asked for, and "l1" at the end whenever wine_safe holds it off,
//     so the Settings page greys Modern out ("untested on Linux / Proton").
//   - discord, discord_join, discord_join_flash: Discord's local IPC is the Windows named pipe \\.\pipe\discord-ipc-N;
//     a Proton game cannot reach the Linux Discord app without a bridge, so the presence card, Join through Discord and
//     the join's window flash have nothing to talk to. Off = no Discord code runs and the Settings row is hidden.
//   - the segment-heap exe edit: nothing to switch in the hook (the launcher owns the edit and skips it under Wine);
//     the hook only logs whether the running exe's manifest has heapType SegmentHeap (Wine uses its own heap anyway).
// Everything else stays as on Windows (reviewed 2026-12-05; the list with reasons is in the README section and
// linux_safe.md): engine patches are plain x64 code, the Lua allocator / heaps use VirtualAlloc / HeapCreate, worker
// threads, SRW locks, file / folder APIs, shared memory (launcher channel), OpenGL (gfx), OpenAL's config redirect
// (al_sources: applies to the game's own OpenAL32.dll, else logs "not installed"), ShellExecuteEx (links), WM_SETICON.
// HeapOptimizeResources (heap_optimize_min) is a no-op under Wine: harmless, left on. CFG / CET are build flags of
// our binaries, not run-time switches (Wine ignores both; the game exe has no CFG anyway).
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace plat {

typedef const char* (__cdecl* str_fn)(void);                                   // wine_get_version / wine_get_build_id
typedef void (__cdecl* host_fn)(const char** sysname, const char** release);   // wine_get_host_version

static const size_t kMaxText = 96;     // cleaned strings (log lines / summary rows) are at most this long
static const int kMaxTools = 4;        // tool names kept from STEAM_COMPAT_TOOL_PATHS

// What the detection reads from the process: the glue (platform.h) fills it from ntdll and the environment; the
// offline test mocks it. Environment values: nullptr = not set.
struct Source {
    str_fn getVersion = nullptr;          // ntdll!wine_get_version (nullptr on Windows)
    str_fn getBuildId = nullptr;          // ntdll!wine_get_build_id (optional)
    host_fn getHostVersion = nullptr;     // ntdll!wine_get_host_version (optional)
    const char* fakeWine = nullptr;       // SHEXP_FAKE_WINE
    bool fakeAllowed = false;             // a dev run (player installs ignore SHEXP_FAKE_WINE)
    const char* compatData = nullptr;     // STEAM_COMPAT_DATA_PATH
    const char* compatTools = nullptr;    // STEAM_COMPAT_TOOL_PATHS
    const char* steamDeck = nullptr;      // SteamDeck
    const char* steamOs = nullptr;        // SteamOS
    unsigned winMajor = 0, winMinor = 0, winBuild = 0;   // RtlGetVersion (what Windows / Wine reports)
    int exeSegmentHeap = -1;              // the running exe's manifest has heapType SegmentHeap: 1 / 0, -1 = not read
};

struct Info {
    bool wine = false;                    // Wine detected (or the dev fake)
    bool fake = false;                    // SHEXP_FAKE_WINE=1 in a dev run
    bool fakeIgnored = false;             // SHEXP_FAKE_WINE=1 in a player install: ignored
    std::string version, build, hostSys, hostRelease;   // cleaned; empty = not reported
    bool proton = false;
    std::string protonData;               // "compatdata/253250" (last two components)
    std::vector<std::string> protonTools; // tool folder names
    bool steamDeck = false, steamOs = false;
    unsigned winMajor = 0, winMinor = 0, winBuild = 0;
    int exeSegmentHeap = -1;
};

// What wine_safe holds off. active: Wine detected and wine_safe=1. ui_host is decided later (the Settings page's
// user_settings.json is read after this), so active alone means "Modern is skipped". The discord flags are true when
// the switch was on and wine_safe turned it off.
struct Safe {
    bool active = false;
    bool discord = false, discordJoin = false, discordJoinFlash = false;
};

// printable ASCII only (anything else -> '?'), at most `max` characters ("..." at the end when cut)
static std::string clean(const char* s, size_t max = kMaxText) {
    std::string r;
    if (!s) return r;
    size_t n = 0;
    while (s[n] && n <= max) n++;          // never reads past max + 1 characters
    const bool cut = n > max;
    if (cut) n = max >= 3 ? max - 3 : 0;
    r.reserve(n + 3);
    for (size_t i = 0; i < n; i++) {
        const unsigned char c = (unsigned char)s[i];
        r += (c >= 0x20 && c < 0x7F) ? (char)c : '?';
    }
    if (cut) r += "...";
    return r;
}

static bool is_sep(char c) { return c == '/' || c == '\\'; }

// The last `parts` components of a path ('/' or '\' separated; trailing separators ignored), joined with '/'.
static std::string path_tail(const std::string& p, int parts) {
    size_t end = p.size();
    while (end > 0 && is_sep(p[end - 1])) end--;
    size_t start = end;
    for (int k = 0; k < parts && start > 0; k++) {
        if (k > 0) { while (start > 0 && is_sep(p[start - 1])) start--; }
        while (start > 0 && !is_sep(p[start - 1])) start--;
    }
    std::string r = p.substr(start, end - start);
    for (char& c : r) if (c == '\\') c = '/';
    // collapse runs of separators inside ("a//b" -> "a/b")
    std::string out;
    for (char c : r) if (!(c == '/' && !out.empty() && out.back() == '/')) out += c;
    return out;
}

// STEAM_COMPAT_TOOL_PATHS: ':'-separated Unix paths -> their last components (empty entries skipped), at most kMaxTools.
// ';' separates too and a lone drive letter is skipped, so a Windows-style list (a developer's fake test, or a shell
// that converted the paths: "C:\x\Proton 9.0;C:\x\SLR") gives the same names.
static std::vector<std::string> tool_names(const char* list) {
    std::vector<std::string> r;
    if (!list) return r;
    std::string s(list), cur;
    for (size_t i = 0; i <= s.size(); i++) {
        if (i == s.size() || s[i] == ':' || s[i] == ';') {
            std::string name = path_tail(cur, 1);
            const bool drive = name.size() == 1 && ((name[0] >= 'A' && name[0] <= 'Z') || (name[0] >= 'a' && name[0] <= 'z'));
            if (!name.empty() && !drive && (int)r.size() < kMaxTools) r.push_back(clean(name.c_str(), 48));
            cur.clear();
        } else cur += s[i];
    }
    return r;
}

static bool is_one(const char* v) { return v && v[0] == '1' && v[1] == 0; }
static bool non_empty(const char* v) { return v && v[0]; }

// A manifest (UTF-8 XML, as the game's and tools\segheap.ps1's) asks for the segment heap: <heapType ...>SegmentHeap</heapType>
static bool manifest_has_segment_heap(const char* p, size_t n) {
    if (!p) return false;
    const std::string m(p, n);
    for (size_t at = m.find("heapType"); at != std::string::npos; at = m.find("heapType", at + 8)) {
        if (at == 0 || m[at - 1] != '<') continue;          // the element, not an attribute or the closing tag
        const size_t gt = m.find('>', at);
        if (gt == std::string::npos) return false;
        if (gt > 0 && m[gt - 1] == '/') continue;           // <heapType/>: empty
        const size_t lt = m.find('<', gt);
        if (lt == std::string::npos) return false;
        std::string v = m.substr(gt + 1, lt - gt - 1);
        const size_t a = v.find_first_not_of(" \t\r\n"), b = v.find_last_not_of(" \t\r\n");
        v = a == std::string::npos ? std::string() : v.substr(a, b - a + 1);
        if (v == "SegmentHeap") return true;
    }
    return false;
}

static Info detect(const Source& s) {
    Info r;
    r.winMajor = s.winMajor; r.winMinor = s.winMinor; r.winBuild = s.winBuild;
    const bool fakeAsked = is_one(s.fakeWine);
    r.fake = fakeAsked && s.fakeAllowed;
    r.fakeIgnored = fakeAsked && !s.fakeAllowed;
    r.wine = s.getVersion != nullptr || r.fake;
    if (!r.wine) return r;                                 // Windows: nothing else is read
    if (r.fake) {
        r.version = "fake"; r.build = "SHEXP_FAKE_WINE"; r.hostSys = "Linux"; r.hostRelease = "fake";
    } else {
        r.version = clean(s.getVersion(), 32);
        if (s.getBuildId) r.build = clean(s.getBuildId());
        if (s.getHostVersion) {
            const char* sys = nullptr; const char* rel = nullptr;
            s.getHostVersion(&sys, &rel);
            r.hostSys = clean(sys, 32); r.hostRelease = clean(rel, 64);
        }
    }
    r.proton = non_empty(s.compatData) || non_empty(s.compatTools);
    if (non_empty(s.compatData)) r.protonData = clean(path_tail(s.compatData, 2).c_str(), 48);
    r.protonTools = tool_names(s.compatTools);
    r.steamDeck = is_one(s.steamDeck);
    r.steamOs = is_one(s.steamOs);
    r.exeSegmentHeap = s.exeSegmentHeap;
    return r;
}

// wine_safe: under Wine with wine_safe=1, the Discord switches go off here (ui_host: Safe::active, see above).
static Safe apply(const Info& in, bool wineSafe, bool& discord, bool& discordJoin, bool& discordJoinFlash) {
    Safe r;
    if (!in.wine || !wineSafe) return r;                   // Windows, or wine_safe=0: nothing changes
    r.active = true;
    r.discord = discord; r.discordJoin = discordJoin; r.discordJoinFlash = discordJoinFlash;
    discord = false; discordJoin = false; discordJoinFlash = false;
    return r;
}

// "ui_host,discord,discord_join,discord_join_flash" (what wine_safe holds off; "" when nothing)
static std::string held_off(const Safe& s) {
    if (!s.active) return std::string();
    std::string r = "ui_host";
    if (s.discord) r += ",discord";
    if (s.discordJoin) r += ",discord_join";
    if (s.discordJoinFlash) r += ",discord_join_flash";
    return r;
}

static std::string tools_text(const Info& in) {
    std::string r;
    for (size_t i = 0; i < in.protonTools.size(); i++) { if (i) r += ", "; r += in.protonTools[i]; }
    return r;
}

static std::string windows_text(const Info& in) {
    char b[48];
    snprintf(b, sizeof(b), "%u.%u build %u", in.winMajor, in.winMinor, in.winBuild);
    return b;
}

typedef void (*line_fn)(const char* line);

// hook.log: Windows = one line; Wine = the block (every line starts with "platform:")
static void log_block(const Info& in, bool wineSafe, const Safe& safe, line_fn out) {
    char b[512];
    if (!in.wine) {
        snprintf(b, sizeof(b), "platform: Windows %s (no Wine)%s", windows_text(in).c_str(),
                 in.fakeIgnored ? "; SHEXP_FAKE_WINE=1 ignored (developer runs only)" : "");
        out(b);
        return;
    }
    snprintf(b, sizeof(b), "platform: Wine detected (%s) - Linux / Steam Deck through Proton is untested",
             in.fake ? "FAKE: SHEXP_FAKE_WINE=1, a developer test on Windows" : "ntdll exports wine_get_version");
    out(b);
    snprintf(b, sizeof(b), "platform:   wine version %s, build \"%s\"", in.version.empty() ? "?" : in.version.c_str(),
             in.build.empty() ? "?" : in.build.c_str());
    out(b);
    snprintf(b, sizeof(b), "platform:   host %s %s", in.hostSys.empty() ? "?" : in.hostSys.c_str(),
             in.hostRelease.empty() ? "?" : in.hostRelease.c_str());
    out(b);
    snprintf(b, sizeof(b), "platform:   Windows version reported by Wine: %s", windows_text(in).c_str());
    out(b);
    if (in.proton) {
        const std::string tools = tools_text(in);
        snprintf(b, sizeof(b), "platform:   Proton yes (compat data %s; tools %s)", in.protonData.empty() ? "-" : in.protonData.c_str(),
                 tools.empty() ? "-" : tools.c_str());
    } else {
        snprintf(b, sizeof(b), "platform:   Proton no (no STEAM_COMPAT_DATA_PATH / STEAM_COMPAT_TOOL_PATHS: Wine without Steam's Proton?)");
    }
    out(b);
    snprintf(b, sizeof(b), "platform:   Steam Deck %s%s", in.steamDeck ? "yes (SteamDeck=1)" : "no", in.steamOs ? ", SteamOS=1" : "");
    out(b);
    snprintf(b, sizeof(b), "platform:   exe segment heap (manifest heapType SegmentHeap): %s - Wine uses its own heap either way",
             in.exeSegmentHeap == 1 ? "yes" : in.exeSegmentHeap == 0 ? "no" : "not read");
    out(b);
    if (!wineSafe) {
        out("platform:   wine_safe=0: nothing switched off - the Modern interface and Discord are tried as on Windows (untested here)");
        return;
    }
    out("platform:   wine_safe=1 (wine_safe=0 in x64\\stonehearth_expanded\\features.user.ini turns all of it back on): switched off:");
    out("platform:     ui_host - the Modern interface (ShUiHost, Chromium 156) is untested under Wine: Classic (Chrome 54) at once");
    std::string d;
    if (safe.discord) d += "discord";
    if (safe.discordJoin) d += d.empty() ? "discord_join" : ", discord_join";
    if (safe.discordJoinFlash) d += d.empty() ? "discord_join_flash" : ", discord_join_flash";
    if (!d.empty()) {
        snprintf(b, sizeof(b), "platform:     %s - Discord's Windows pipe does not reach the Linux Discord app without a bridge", d.c_str());
        out(b);
    }
}

// summary.txt rows (tab-separated, like the rest of the file)
static void summary_rows(FILE* f, const Info& in, bool wineSafe, const Safe& safe) {
    if (!f) return;
    fprintf(f, "platform\t%s\n", in.wine ? "wine" : "windows");
    fprintf(f, "platform_windows\t%u.%u.%u\n", in.winMajor, in.winMinor, in.winBuild);
    if (!in.wine) return;
    auto dash = [](const std::string& s) { return s.empty() ? "-" : s.c_str(); };
    fprintf(f, "platform_wine_version\t%s\n", dash(in.version));
    fprintf(f, "platform_wine_build\t%s\n", dash(in.build));
    const std::string host = in.hostSys.empty() && in.hostRelease.empty() ? std::string() : in.hostSys + " " + in.hostRelease;
    fprintf(f, "platform_host\t%s\n", dash(host));
    fprintf(f, "platform_proton\t%d\n", in.proton ? 1 : 0);
    fprintf(f, "platform_proton_data\t%s\n", dash(in.protonData));
    fprintf(f, "platform_proton_tools\t%s\n", dash(tools_text(in)));
    fprintf(f, "platform_steam_deck\t%d\n", in.steamDeck ? 1 : 0);
    fprintf(f, "platform_steamos\t%d\n", in.steamOs ? 1 : 0);
    fprintf(f, "platform_exe_segment_heap\t%d\n", in.exeSegmentHeap);
    fprintf(f, "platform_wine_safe\t%d\n", wineSafe ? 1 : 0);
    fprintf(f, "platform_wine_safe_off\t%s\n", held_off(safe).c_str());
    if (in.fake) fprintf(f, "platform_fake\t1\n");
}

}   // namespace plat

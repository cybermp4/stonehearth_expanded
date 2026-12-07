// al_sources_core.h - logic of al_sources (features.ini; a fix, 0 = stock): raise OpenAL Soft's source limit for the game.
// Why (session notes music_stops_findings.md, run 20261204_005405): every sf::Sound and sf::Music holds one OpenAL source
// from construction to destruction, and the game's OpenAL Soft 1.15.1 allows 256. In a big town the sound effects reach
// that (255 live after ~50 min at 4x on the 200 save), and the next music / ambient track gets no source: its
// alGenSources fails unchecked, the stream plays into nothing and the music stays silent until Lua picks another track.
// How: OpenAL Soft 1.15.1 reads its config once, lazily, at the first ALC call (alcOpenDevice when the AudioManager is
// made at client start): ReadALConfig asks SHGetSpecialFolderPathA(CSIDL_APPDATA) for a folder and reads
// <folder>\alsoft.ini, then the file named by getenv("ALSOFT_CONF") (its static CRT's copy of the environment, made when
// the DLL loaded: SetEnvironmentVariable from the hook is not seen). device->MaxNoOfSources = the "sources" key of the
// general block (default 256). So the hook wraps openal32.dll's SHGetSpecialFolderPathA import: CSIDL_APPDATA is answered
// with a folder of ours whose alsoft.ini is the user's own %APPDATA%\alsoft.ini copied verbatim (if there is one), then
// "[general]" / "sources = N" (LoadConfigFromFile: a later key replaces an earlier one; a [general] header switches back
// to the general block; a user's ALSOFT_CONF file is read after ours and still wins). Every other folder request passes
// through. OpenAL allocates nothing for the limit itself: a source is made when the game asks for one.
// Here: the ini text, the folder setup, the wrapper and the read-back line (no hook globals; hook\src\al_sources.h is the
// glue, hook\test\al_sources_test.cpp runs this on a copy of the real openal32.dll with OpenAL's null output).
#pragma once
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <string>

namespace als {

typedef BOOL (WINAPI *shgsfp_fn)(HWND hwnd, LPSTR path, int csidl, BOOL create);
static const int kCsidlAppData = 0x001A;                 // CSIDL_APPDATA (low byte; the high bits are CSIDL_FLAG_*)
static const int kLogCalls = 8;                          // wrapper calls logged one by one

struct State {
    shgsfp_fn orig;                                      // the real import (set by the IAT patch before the swap)
    char folder[MAX_PATH];                               // ANSI folder answered for CSIDL_APPDATA ("" = pass through)
    volatile LONG calls, redirected;                     // wrapper calls; CSIDL_APPDATA ones answered with folder
    void (*log)(const char* line);                       // optional: one line per call (the first kLogCalls)
};
static State g_st;

// the alsoft.ini OpenAL reads: the user's file verbatim, then ours
static std::string build_ini(const std::string& user, int n) {
    std::string s = user;
    if (!s.empty() && s.back() != '\n') s += "\r\n";     // a last line without a newline must not swallow our header
    char tail[256];
    snprintf(tail, sizeof(tail), "# Stonehearth Expanded (al_sources): the lines above are a copy of %%APPDATA%%\\alsoft.ini; "
             "the source limit for this game:\r\n[general]\r\nsources = %d\r\n", n);
    s += tail;
    return s;
}

static bool read_file(const wchar_t* path, std::string& out) {
    out.clear();
    if (!path || !path[0]) return false;
    FILE* f = nullptr;
    if (_wfopen_s(&f, path, L"rb") != 0 || !f) return false;
    char buf[4096]; size_t n;
    while ((n = fread(buf, 1, sizeof(buf), f)) > 0) out.append(buf, n);
    fclose(f);
    return true;
}

// ANSI form of a folder that OpenAL can use: <folder>\alsoft.ini must fit ReadALConfig's MAX_PATH buffer and every
// character must survive the ANSI code page (OpenAL opens it with the narrow fopen); else the 8.3 short path
static bool ansi_folder(const wchar_t* dir, char* out, size_t cap) {
    const size_t room = MAX_PATH - sizeof("\\alsoft.ini");
    for (int pass = 0; pass < 2; pass++) {
        wchar_t w[MAX_PATH];
        if (pass == 0) wcscpy_s(w, dir);
        else if (!GetShortPathNameW(dir, w, MAX_PATH)) return false;
        BOOL lost = FALSE;
        const int n = WideCharToMultiByte(CP_ACP, WC_NO_BEST_FIT_CHARS, w, -1, out, (int)cap, nullptr, &lost);
        if (n > 0 && !lost && strlen(out) <= room) return true;
    }
    out[0] = 0;
    return false;
}

// writes <dir>\alsoft.ini (the user's ini + ours) and arms the wrapper's folder; nullptr = done, else why not
static const char* prepare(const wchar_t* dir, const wchar_t* userIni, int n, bool* userCopied) {
    g_st.folder[0] = 0;
    if (userCopied) *userCopied = false;
    if (!dir || !dir[0] || n <= 0) return "no folder / no limit";
    CreateDirectoryW(dir, nullptr);
    std::string user;
    const bool had = read_file(userIni, user);
    const std::string ini = build_ini(had ? user : std::string(), n);
    wchar_t path[MAX_PATH];
    if (swprintf_s(path, L"%s\\alsoft.ini", dir) < 0) return "the folder path is too long";
    FILE* f = nullptr;
    if (_wfopen_s(&f, path, L"wb") != 0 || !f) return "cannot write alsoft.ini in the folder";
    const bool written = fwrite(ini.data(), 1, ini.size(), f) == ini.size();
    fclose(f);
    if (!written) return "cannot write alsoft.ini in the folder";
    char a[MAX_PATH];
    if (!ansi_folder(dir, a, sizeof(a))) return "the folder path does not fit OpenAL (too long, or not in the ANSI code page)";
    strcpy_s(g_st.folder, a);
    if (userCopied) *userCopied = had;
    return nullptr;
}

// the import wrapper (openal32.dll's SHGetSpecialFolderPathA); path is MAX_PATH chars by the API's contract
static BOOL WINAPI hk_shgsfp(HWND hwnd, LPSTR path, int csidl, BOOL create) {
    const LONG k = InterlockedIncrement(&g_st.calls);
    const bool ours = (csidl & 0xFF) == kCsidlAppData && g_st.folder[0] && path;
    BOOL r;
    if (ours) {
        strcpy_s(path, MAX_PATH, g_st.folder);
        InterlockedIncrement(&g_st.redirected);
        r = TRUE;
    } else {
        r = g_st.orig ? g_st.orig(hwnd, path, csidl, create) : FALSE;
    }
    if (g_st.log && k <= kLogCalls) {
        char line[MAX_PATH + 160];
        snprintf(line, sizeof(line), "al_sources: OpenAL asked for a folder (CSIDL 0x%X, call %ld) -> %s%s", csidl, (long)k,
                 ours ? "ours: " : "passed through", ours ? g_st.folder : "");
        g_st.log(line);
    }
    return r;
}

// the read-back line; returns 0 = applied, 1 = too late (the wrapper never answered), 2 = read but not what we asked
static int verdict(int asked, int limit, long redirected, char* buf, size_t cap) {
    if (redirected <= 0) {
        snprintf(buf, cap, "al_sources: too late - OpenAL read its config before the hook (or not through "
                 "SHGetSpecialFolderPathA): the limit stays %d (asked %d)", limit, asked);
        return 1;
    }
    if (limit == asked) {
        snprintf(buf, cap, "al_sources: OpenAL limit %d (asked %d; the config was read through our folder %ld time%s)",
                 limit, asked, redirected, redirected == 1 ? "" : "s");
        return 0;
    }
    snprintf(buf, cap, "al_sources: OpenAL limit %d, asked %d - not applied (the config was read through our folder %ld "
             "time%s; an ALSOFT_CONF file can set its own)", limit, asked, redirected, redirected == 1 ? "" : "s");
    return 2;
}

}  // namespace als

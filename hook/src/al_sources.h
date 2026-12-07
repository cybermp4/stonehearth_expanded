// al_sources.h - al_sources (features.ini; a fix, 0 = stock 256): OpenAL Soft's source limit for the game. Logic, reasons
// and the mechanism: al_sources_core.h; offline test: hook\test\build_al_sources_test.cmd (a copy of the real openal32.dll).
//   - als_install(): init_thread, with the other early installs before mh_early's 3 s wait (~0.25 s after process start).
//     openal32.dll is a static import (stonehearthd.dll -> sfml-audio-2.dll -> OpenAL32.dll), so it is mapped by then,
//     and OpenAL reads its config only at the first ALC call: the AudioManager opens the device at client start, seconds
//     later. Writes the ini folder (player installs: <game>\stonehearth_expanded\openal; dev runs: <main>\runs\_openal),
//     then wraps openal32.dll's SHGetSpecialFolderPathA import.
//   - als_check(): snapshot thread, every pass until the device is open: reads the limit back (ALC_ALL_ATTRIBUTES:
//     mono + stereo sources) and logs one line: applied / too late / not applied. summary.txt rows al_sources_*.
// Included by stonehearth_expanded.cpp after audio_probe.h (aup::read_limit) and patch_iat() / logf().
#pragma once
#include "al_sources_core.h"

static aup::Al g_alsAl;
static bool g_alsOn, g_alsChecked, g_alsUserIni;
static int g_alsLimit = -1, g_alsVerdict = -1;

static void als_log_line(const char* line) { logf("%s", line); }

static void als_install() {
    const int n = g_feat.alSources;
    if (n <= 0) { logf("al_sources: off (OpenAL keeps its stock limit of 256 sources)"); return; }
    HMODULE al = GetModuleHandleA("OpenAL32.dll");
    if (!al) { logf("al_sources: not installed (OpenAL32.dll is not loaded yet)"); return; }
    wchar_t dir[MAX_PATH];
    if (g_shexpDir[0]) swprintf_s(dir, L"%s\\openal", g_shexpDir);   // player install
    else swprintf_s(dir, L"%s\\_openal", kRunsRoot);                  // dev run: <main>\runs\_openal
    // the user's own ini, from the same shell call OpenAL makes (SHELL32 is loaded: openal32.dll and the engine import it)
    wchar_t appdata[MAX_PATH] = {}, userIni[MAX_PATH] = {};
    typedef BOOL (WINAPI *shgsfpw_fn)(HWND, LPWSTR, int, BOOL);
    HMODULE shell = GetModuleHandleA("SHELL32.dll");
    auto shgsfpw = shell ? (shgsfpw_fn)(void*)GetProcAddress(shell, "SHGetSpecialFolderPathW") : nullptr;
    if (shgsfpw && shgsfpw(nullptr, appdata, als::kCsidlAppData, FALSE)) swprintf_s(userIni, L"%s\\alsoft.ini", appdata);
    const char* why = als::prepare(dir, userIni, n, &g_alsUserIni);
    if (why) { logf("al_sources: not installed (%s; folder %ls)", why, dir); return; }
    als::g_st.log = als_log_line;
    // (patch_iat stores the real import in g_st.orig before it swaps the slot: a call in between still has it)
    if (!patch_iat(al, "SHELL32.dll", "SHGetSpecialFolderPathA", (void*)als::hk_shgsfp, (void**)&als::g_st.orig) || !als::g_st.orig) {
        als::g_st.folder[0] = 0;
        logf("al_sources: not installed (no SHGetSpecialFolderPathA import in OpenAL32.dll)");
        return;
    }
#define ALS_P(T, name) (T)(void*)GetProcAddress(al, name)
    g_alsAl.curCtx = ALS_P(aup::cur_ctx_fn, "alcGetCurrentContext");
    g_alsAl.ctxDev = ALS_P(aup::ctx_dev_fn, "alcGetContextsDevice");
    g_alsAl.getInt = ALS_P(aup::get_int_fn, "alcGetIntegerv");
#undef ALS_P
    g_alsOn = true;
    logf("al_sources: ON - OpenAL's config folder for the game is %s (alsoft.ini: %s + sources = %d), %.0f ms after the hook "
         "started; the limit is read back once the audio device is open", als::g_st.folder,
         g_alsUserIni ? "a copy of the user's own %APPDATA%\\alsoft.ini" : "no user alsoft.ini", n, ms_since_start());
}

static int als_read_limit_seh() { __try { return aup::read_limit(g_alsAl); } __except (EXCEPTION_EXECUTE_HANDLER) { return -2; } }

static void als_check() {                                   // snapshot thread
    if (!g_alsOn || g_alsChecked) return;
    const int lim = als_read_limit_seh();
    if (lim < 0) return;                                    // no device / context yet
    g_alsLimit = lim;
    g_alsChecked = true;
    char line[512];
    g_alsVerdict = als::verdict(g_feat.alSources, lim, (long)als::g_st.redirected, line, sizeof(line));
    logf("%s", line);
}

static void als_summary(FILE* f) {                          // summary.txt rows (nothing when off)
    if (g_feat.alSources <= 0) return;
    fprintf(f, "al_sources\t%d\nal_sources_installed\t%d\nal_sources_limit\t%d\nal_sources_verdict\t%d\nal_sources_config_reads\t%ld\n"
               "al_sources_folder_calls\t%ld\nal_sources_user_ini\t%d\n",
            g_feat.alSources, g_alsOn ? 1 : 0, g_alsLimit, g_alsVerdict, (long)als::g_st.redirected, (long)als::g_st.calls,
            g_alsUserIni ? 1 : 0);
}

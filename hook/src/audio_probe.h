// audio_probe.h - audio_probe (features.ini; dev only, 0 = off, nothing installed): OpenAL source accounting for the
// "music stops after long sessions" investigation (session notes music_stops_findings.md section 7). Logic and the
// reasons: audio_probe_core.h; offline test: hook\test\build_audio_probe_test.cmd (the real openal32.dll, null output).
//   - import wrappers in sfml-audio-2.dll (the only module that makes OpenAL sources): alGenSources, alDeleteSources;
//   - every alGenSources call is booked to its first engine return address (RtlCaptureStackBackTrace) and to "music" when
//     an engine frame lies in the music-track constructor 0x7D9A30 (159 bytes, build 1.1.0.949);
//   - hook.log once a minute: live / peak / limit / failed, the music tracks with and without a source, the call sites;
//     the first 10 music tracks without a source as they happen; summary.txt rows.
// Changes nothing the game sees (SFML release and the engine never call alGetError / alIsSource). Logging only.
// Included by stonehearth_expanded.cpp after patch_iat() / logf() / ms_since_start().
#pragma once
#include "audio_probe_core.h"

static aup::Probe* g_aup;                                  // VirtualAlloc'd (zeroed: the id set is 8 KB)
static aup::Al g_aupAl;
static SRWLOCK g_aupLock = SRWLOCK_INIT;
static volatile bool g_aupOn;
static aup::gen_fn g_aupGenOrig;
static aup::del_fn g_aupDelOrig;
static uintptr_t g_aupEngLo, g_aupEngHi;
static int g_aupLimit = -1;
static volatile LONG g_aupMusicFailLogged;
static const uint32_t kAupMusicCtor = 0x7D9A30, kAupMusicCtorLen = 159;

// first engine return address (RVA, 0 = none) and whether any engine frame is in the music-track constructor
static void aup_stack(uint32_t* site, bool* music) {
    void* fr[32];
    const USHORT n = RtlCaptureStackBackTrace(1, 32, fr, nullptr);
    *site = 0; *music = false;
    for (USHORT i = 0; i < n; i++) {
        const uintptr_t a = (uintptr_t)fr[i];
        if (a < g_aupEngLo || a >= g_aupEngHi) continue;
        const uint32_t rva = (uint32_t)(a - g_aupEngLo);
        if (!*site) *site = rva;
        if (rva >= kAupMusicCtor && rva < kAupMusicCtor + kAupMusicCtorLen) { *music = true; break; }
    }
}

static void hk_aup_gen(int n, unsigned* ids) {
    const aup::GenResult g = aup::gen_call(aup::Al{ g_aupGenOrig, g_aupAl.del, g_aupAl.getError, g_aupAl.isSource }, n, ids);
    uint32_t site; bool music;
    aup_stack(&site, &music);
    int64_t live, limitNow;
    AcquireSRWLockExclusive(&g_aupLock);
    if (g.stray) g_aup->strayErr++;
    aup::on_gen(*g_aup, n, ids, g.failed, site, music);
    live = g_aup->live; limitNow = g_aupLimit;
    ReleaseSRWLockExclusive(&g_aupLock);
    if (g.failed && music && InterlockedIncrement(&g_aupMusicFailLogged) <= 10)
        logf("audio_probe: a music / ambient track got NO OpenAL source (%lld live sources we saw made, limit %lld; engine site %x) "
             "- this is the silent-music case", (long long)live, (long long)limitNow, site);
}

static void hk_aup_del(int n, const unsigned* ids) {
    bool valid[aup::kDelBatch];
    const int m = aup::del_check(g_aupAl, n, ids, valid);
    g_aupDelOrig(n, ids);
    AcquireSRWLockExclusive(&g_aupLock);
    for (int i = 0; i < m; i++) aup::on_del(*g_aup, ids[i], valid[i]);
    if (n > m) g_aup->delUnchecked += n - m;
    ReleaseSRWLockExclusive(&g_aupLock);
}

static void aup_install(uint8_t* eng) {
    if (!g_feat.audioProbe) return;
    HMODULE sfml = GetModuleHandleA("sfml-audio-2.dll"), al = GetModuleHandleA("OpenAL32.dll");
    if (!sfml || !al) { logf("audio_probe: OFF (sfml-audio-2.dll %p / OpenAL32.dll %p not loaded)", (void*)sfml, (void*)al); return; }
#define AUP_P(T, name) (T)(void*)GetProcAddress(al, name)
    g_aupAl.del = AUP_P(aup::del_fn, "alDeleteSources");
    g_aupAl.getError = AUP_P(aup::err_fn, "alGetError");
    g_aupAl.isSource = AUP_P(aup::is_fn, "alIsSource");
    g_aupAl.curCtx = AUP_P(aup::cur_ctx_fn, "alcGetCurrentContext");
    g_aupAl.ctxDev = AUP_P(aup::ctx_dev_fn, "alcGetContextsDevice");
    g_aupAl.getInt = AUP_P(aup::get_int_fn, "alcGetIntegerv");
#undef AUP_P
    if (!g_aupAl.del || !g_aupAl.getError || !g_aupAl.isSource) { logf("audio_probe: OFF (OpenAL32.dll exports missing)"); return; }
    g_aup = (aup::Probe*)VirtualAlloc(nullptr, sizeof(aup::Probe), MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!g_aup) { logf("audio_probe: OFF (no memory)"); return; }
    g_aup->musicLo = kAupMusicCtor; g_aup->musicHi = kAupMusicCtor + kAupMusicCtorLen;
    auto nt = (IMAGE_NT_HEADERS64*)(eng + ((IMAGE_DOS_HEADER*)eng)->e_lfanew);
    g_aupEngLo = (uintptr_t)eng; g_aupEngHi = (uintptr_t)eng + nt->OptionalHeader.SizeOfImage;
    // the delete wrapper first: a source made through the new gen wrapper is then always seen when it is deleted
    const bool d = patch_iat(sfml, "OpenAL32.dll", "alDeleteSources", (void*)hk_aup_del, (void**)&g_aupDelOrig) && g_aupDelOrig;
    const bool g = d && patch_iat(sfml, "OpenAL32.dll", "alGenSources", (void*)hk_aup_gen, (void**)&g_aupGenOrig) && g_aupGenOrig;
    g_aupOn = d && g;
    logf("audio_probe (OpenAL sources made / deleted by sfml-audio-2.dll, music-track ctor 0x%X; logging only): %s", kAupMusicCtor,
         g_aupOn ? "ON" : (d ? "OFF (alGenSources import not found; the delete wrapper only counts)" : "OFF (alDeleteSources import not found)"));
}

static int aup_read_limit_seh() { __try { return aup::read_limit(g_aupAl); } __except (EXCEPTION_EXECUTE_HANDLER) { return -2; } }

static void aup_log() {                                     // snapshot thread, every minute
    if (!g_aupOn) return;
    if (g_aupLimit < 0 && g_aup->gensOk > 0) g_aupLimit = aup_read_limit_seh();
    char line[1024], sites[1024];
    AcquireSRWLockExclusive(&g_aupLock);
    aup::format_minute(*g_aup, g_aupLimit, line, sizeof(line));
    aup::format_sites(*g_aup, sites, sizeof(sites));
    g_aup->peakMinute = g_aup->live;
    ReleaseSRWLockExclusive(&g_aupLock);
    logf("%s", line);
    logf("%s", sites);
}

static void aup_summary(FILE* f) {                          // summary.txt rows (nothing when off)
    if (!g_aupOn) return;
    AcquireSRWLockShared(&g_aupLock);
    const aup::Probe& p = *g_aup;
    fprintf(f, "audio_probe\t1\naudio_probe_limit\t%d\naudio_probe_live\t%lld\naudio_probe_peak\t%lld\naudio_probe_gen_ok\t%lld\n"
               "audio_probe_gen_failed\t%lld\naudio_probe_music_ok\t%lld\naudio_probe_music_no_source\t%lld\naudio_probe_del_mine\t%lld\n"
               "audio_probe_del_before\t%lld\naudio_probe_del_invalid\t%lld\naudio_probe_stray_errors\t%lld\n",
            g_aupLimit, (long long)p.live, (long long)p.peak, (long long)p.gensOk, (long long)p.gensFail, (long long)p.musicOk,
            (long long)p.musicFail, (long long)p.delMine, (long long)p.delBefore, (long long)p.delBad, (long long)p.strayErr);
    ReleaseSRWLockShared(&g_aupLock);
}

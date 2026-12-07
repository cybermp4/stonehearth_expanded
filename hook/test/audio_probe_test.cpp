// audio_probe_test.cpp - offline test of hook\src\audio_probe_core.h (audio_probe, dev only).
//   audio_probe_test.exe [openal32.dll]            part A (logic, fakes) + part B (the real OpenAL Soft, null output)
//   audio_probe_test.exe <openal32.dll> --child N  (internal) part C: this process was started with ALSOFT_CONF
//                                                   pointing at "sources = N": the limit must read N and hold
// Part B / C load a COPY of the game's openal32.dll (build_audio_probe_test.cmd copies it) with ALSOFT_DRIVERS=null, so
// no sound device is opened. Exit 0 = every check passed, 1 = a check failed, 2 = could not run.
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string>
#include <vector>
#include "audio_probe_core.h"

static int g_checks = 0, g_fails = 0;
static void ok(bool c, const char* what) {
    g_checks++;
    if (!c) { g_fails++; printf("FAIL: %s\n", what); }
}
static aup::Probe* new_probe() {
    aup::Probe* p = (aup::Probe*)calloc(1, sizeof(aup::Probe));
    p->musicLo = 0x7D9A30; p->musicHi = 0x7D9A30 + 159;
    return p;
}

// ---- part A: fakes ------------------------------------------------------------------------------------------------
static int g_fakeAttrs[16], g_fakeSize;
static void* fk_cur() { return (void*)1; }
static void* fk_dev(void*) { return (void*)2; }
static void fk_getint(void*, int param, int size, int* data) {
    if (param == aup::ALC_ATTRIBUTES_SIZE) { data[0] = g_fakeSize; return; }
    if (param == aup::ALC_ALL_ATTRIBUTES) for (int i = 0; i < size && i < 16; i++) data[i] = g_fakeAttrs[i];
}

// gen_call with a fake alGenSources: g_fkWrite ids are written (OpenAL Soft writes sources[i] only once id i is made),
// then g_fkErr is raised: by the call itself (it failed) or by another thread at the same moment (it did not)
static int g_fkWrite, g_fkErr, g_fkPending, g_fkCalls;
static unsigned g_fkNext = 100;
static void fk_gen(int n, unsigned* ids) {
    g_fkCalls++;
    for (int i = 0; i < n && i < g_fkWrite; i++) ids[i] = g_fkNext++;
    if (g_fkErr) g_fkPending = g_fkErr;
}
static int fk_err() { const int e = g_fkPending; g_fkPending = 0; return e; }

static void part_a_gen() {
    aup::Al al = {};
    al.gen = fk_gen; al.getError = fk_err;
    unsigned ids[4] = { 0xAAAA, 0xBBBB, 0xCCCC, 0xDDDD };
    g_fkWrite = 1; g_fkErr = 0xA004 /*AL_INVALID_OPERATION, another thread's*/;
    aup::GenResult g = aup::gen_call(al, 1, ids);
    ok(!g.failed && ids[0] == 100, "A gen: a source made while another thread raised an AL error -> made, not failed");
    ok(g_fkPending == 0, "A gen: the error after the call is cleared (it is not the next call's stray)");
    g_fkWrite = 0; g_fkErr = 0xA003 /*AL_INVALID_VALUE: the limit*/;
    ids[0] = 0xAAAA;
    g = aup::gen_call(al, 1, ids);
    ok(g.failed && ids[0] == 0xAAAA, "A gen: a failed call -> failed, the caller's id left as it was (as without the wrapper)");
    ok(!g.stray, "A gen: no error pending before -> no stray");
    g_fkWrite = 1; g_fkErr = 0xA005 /*AL_OUT_OF_MEMORY at the 2nd*/;
    ids[0] = 0xAAAA; ids[1] = 0xBBBB; ids[2] = 0xCCCC;
    g = aup::gen_call(al, 3, ids);
    ok(g.failed && ids[0] == 101 && ids[1] == 0xBBBB && ids[2] == 0xCCCC,
       "A gen: failed at the 2nd of 3 -> failed; the 1st id written as the real call writes it, the rest left as they were");
    g_fkPending = 0xA001; g_fkWrite = 1; g_fkErr = 0;
    g = aup::gen_call(al, 1, ids);
    ok(g.stray && !g.failed && ids[0] == 102, "A gen: an error pending before the call -> stray, and the call still made a source");
    const int big = aup::kGenLocal + 1;
    std::vector<unsigned> many(big, 0);
    g_fkWrite = big; g_fkErr = 0; g_fkCalls = 0;
    g = aup::gen_call(al, big, many.data());
    ok(!g.failed && g_fkCalls == 1 && many[big - 1] != 0, "A gen: more than kGenLocal ids -> one real call into the caller's array");
}

static void part_a() {
    aup::Probe& p = *new_probe();
    const unsigned a[3] = { 1, 2, 3 };
    aup::on_gen(p, 3, a, false, 0x7D38F0, false);
    ok(p.live == 3 && p.peak == 3 && p.peakMinute == 3 && p.gensOk == 3, "A: 3 made -> live 3, peak 3");
    ok(p.nSites == 1 && p.sites[0].rva == 0x7D38F0 && p.sites[0].ok == 3, "A: booked to its call site");
    aup::on_gen(p, 1, a, false, 0x7D38F0, false);
    ok(p.nSites == 1 && p.sites[0].ok == 4, "A: the same site again -> the same row");
    ok(p.live == 3, "A: an id already live is not counted twice");
    aup::on_del(p, 2, true);
    ok(p.live == 2 && p.delMine == 1, "A: deleting one we saw made -> live 2");
    aup::on_del(p, 2, true);
    ok(p.live == 2 && p.delBefore == 1, "A: a valid id not in the set -> made before the probe, live unchanged");
    aup::on_del(p, 77, false);
    ok(p.live == 2 && p.delBad == 1, "A: an invalid id -> counted as invalid, live unchanged");
    p.peakMinute = p.live;                                 // (the minute logger resets it)
    const unsigned junk[1] = { 0xDEADBEEF };
    aup::on_gen(p, 1, junk, true, 0x7D9A60, true);
    ok(p.gensFail == 1 && p.musicFail == 1 && p.live == 2, "A: a failed music request -> FAILED + without a source, live unchanged");
    ok(p.bigIds == 0, "A: the ids of a failed call are not read");
    const unsigned four[1] = { 4 };
    aup::on_gen(p, 1, four, false, 0x7D9A60, true);
    ok(p.musicOk == 1 && p.peakMinute == 3 && p.peak == 3, "A: a music track with a source -> music ok; peaks");
    const unsigned big[1] = { 70000 };
    aup::on_gen(p, 1, big, false, 0x1234, false);
    ok(p.bigIds == 1 && p.live == 4, "A: an id >= 65536 -> counted in live");
    aup::on_del(p, 70000, true);
    ok(p.live == 3 && p.delMine == 2, "A: ... and its delete");
    aup::on_gen(p, 1, a, false, 0, false);
    ok(p.noSite == 1, "A: no engine frame -> counted apart");
    for (uint32_t s = 1; s <= 30; s++) aup::on_gen(p, 1, a, false, 0x2000 + s, false);
    ok(p.nSites == aup::kSites && p.siteOverflow == 30 - (aup::kSites - 3), "A: the site table stops at 24 rows, the rest counted");
    char buf[1024];
    aup::format_minute(p, 256, buf, sizeof(buf));
    ok(strstr(buf, "1 without a source") != nullptr && strstr(buf, "OpenAL limit 256") != nullptr, "A: the minute line");
    ok(strstr(buf, "FAILED") == nullptr && strstr(buf, "REFUSED") == nullptr,
       "A: the minute line has no FAILED / REFUSED (ace22_load_check counts those as hook failures)");
    aup::format_sites(p, buf, sizeof(buf));
    ok(strstr(buf, "7d9a60 1/1 (music)") != nullptr && strstr(buf, "7d38f0 4/0") != nullptr, "A: the site line (busiest first, music marked)");
    ok(strstr(buf, "7d38f0") < strstr(buf, "7d9a60"), "A: busiest site first");

    aup::Al al = {};
    al.curCtx = fk_cur; al.ctxDev = fk_dev; al.getInt = fk_getint;
    const int attrs[] = { 0x1007, 44100, aup::ALC_MONO_SOURCES, 255, aup::ALC_STEREO_SOURCES, 1, 0, 0 };
    memcpy(g_fakeAttrs, attrs, sizeof(attrs)); g_fakeSize = 7;
    ok(aup::read_limit(al) == 256, "A: limit = mono + stereo sources");
    const int noStereo[] = { aup::ALC_MONO_SOURCES, 255, 0, 0 };
    memset(g_fakeAttrs, 0, sizeof(g_fakeAttrs)); memcpy(g_fakeAttrs, noStereo, sizeof(noStereo)); g_fakeSize = 3;
    ok(aup::read_limit(al) == -1, "A: no stereo entry -> not read (-1)");
    free(&p);
    part_a_gen();
}

// ---- part B / C: the real OpenAL Soft -------------------------------------------------------------------------------
typedef void* (*alc_open_fn)(const char*);
typedef void* (*alc_create_fn)(void*, const int*);
typedef char (*alc_make_fn)(void*);
typedef void (*alc_destroy_fn)(void*);
typedef char (*alc_close_fn)(void*);
typedef void (*al_sourcei_fn)(unsigned, int, int);

struct Real {
    HMODULE dll = nullptr; aup::Al al = {};
    alc_open_fn open = nullptr; alc_create_fn create = nullptr; alc_make_fn make = nullptr;
    alc_destroy_fn destroy = nullptr; alc_close_fn close = nullptr; al_sourcei_fn sourcei = nullptr;
    void* dev = nullptr; void* ctx = nullptr;
};
static bool load_real(Real& r, const char* path) {
    SetEnvironmentVariableA("ALSOFT_DRIVERS", "null");    // read by the DLL's own CRT when it loads
    SetEnvironmentVariableA("ALSOFT_LOGFILE", nullptr);    // (1.15.1 opens it with fopen "wat": the CRT rejects that)
    r.dll = LoadLibraryA(path);
    if (!r.dll) { printf("cannot load %s (error %lu)\n", path, GetLastError()); return false; }
#define P(T, name) (T)(void*)GetProcAddress(r.dll, name)
    r.al.gen = P(aup::gen_fn, "alGenSources"); r.al.del = P(aup::del_fn, "alDeleteSources");
    r.al.getError = P(aup::err_fn, "alGetError"); r.al.isSource = P(aup::is_fn, "alIsSource");
    r.al.curCtx = P(aup::cur_ctx_fn, "alcGetCurrentContext"); r.al.ctxDev = P(aup::ctx_dev_fn, "alcGetContextsDevice");
    r.al.getInt = P(aup::get_int_fn, "alcGetIntegerv");
    r.open = P(alc_open_fn, "alcOpenDevice"); r.create = P(alc_create_fn, "alcCreateContext");
    r.make = P(alc_make_fn, "alcMakeContextCurrent"); r.destroy = P(alc_destroy_fn, "alcDestroyContext");
    r.close = P(alc_close_fn, "alcCloseDevice"); r.sourcei = P(al_sourcei_fn, "alSourcei");
#undef P
    if (!r.al.gen || !r.al.del || !r.al.getError || !r.al.isSource || !r.al.curCtx || !r.al.ctxDev || !r.al.getInt ||
        !r.open || !r.create || !r.make || !r.destroy || !r.close || !r.sourcei) { printf("missing OpenAL exports\n"); return false; }
    r.dev = r.open(nullptr);
    if (!r.dev) { printf("alcOpenDevice(null output) failed\n"); return false; }
    r.ctx = r.create(r.dev, nullptr);
    if (!r.ctx || !r.make(r.ctx)) { printf("no OpenAL context\n"); return false; }
    return true;
}
static void unload_real(Real& r) {
    if (r.make) r.make(nullptr);
    if (r.ctx) r.destroy(r.ctx);
    if (r.dev) r.close(r.dev);
}
// the hook's wrappers, without the lock and the stack walk
static void w_gen(aup::Probe& p, const aup::Al& al, int n, unsigned* ids, bool music) {
    const aup::GenResult g = aup::gen_call(al, n, ids);
    if (g.stray) p.strayErr++;
    aup::on_gen(p, n, ids, g.failed, music ? 0x7D9A60 : 0x7D38F0, music);
}
static void w_del(aup::Probe& p, const aup::Al& al, int n, const unsigned* ids) {
    bool valid[aup::kDelBatch];
    const int m = aup::del_check(al, n, ids, valid);
    al.del(n, ids);
    for (int i = 0; i < m; i++) aup::on_del(p, ids[i], valid[i]);
    if (n > m) p.delUnchecked += n - m;
}

// fill to the limit + 20; the 20 must fail and be seen as failed
static int fill(aup::Probe& p, const aup::Al& al, int expectLimit, std::vector<unsigned>& made, const char* tag) {
    const int limit = aup::read_limit(al);
    char what[160];
    snprintf(what, sizeof(what), "%s: OpenAL's source limit reads %d (got %d)", tag, expectLimit, limit);
    ok(limit == expectLimit, what);
    if (limit <= 0) return limit;
    for (int i = 0; i < limit + 20; i++) {
        unsigned id = 0xDEADBEEF;
        w_gen(p, al, 1, &id, i == limit + 5);             // one music request after the limit
        if (id != 0xDEADBEEF) made.push_back(id);
    }
    snprintf(what, sizeof(what), "%s: %d made, 20 failed and seen as failed (ok %lld, failed %lld)", tag, limit,
             (long long)p.gensOk, (long long)p.gensFail);
    ok(p.gensOk == limit && p.gensFail == 20, what);
    ok(p.live == limit && p.peak == limit, "B: live = peak = the limit");
    ok(p.musicFail == 1, "B: the music request after the limit -> without a source");
    ok((int)made.size() == limit, "B: a failed call writes no id");
    return limit;
}

static int part_b(const char* dll) {
    Real r;
    if (!load_real(r, dll)) return 2;
    aup::Probe& p = *new_probe();
    std::vector<unsigned> made;
    const int limit = fill(p, r.al, 256, made, "B (stock limit)");
    if (limit > 0) {
        w_del(p, r.al, 10, made.data());
        ok(p.live == limit - 10 && p.delMine == 10, "B: 10 deleted -> live - 10");
        unsigned more[10];
        for (int i = 0; i < 10; i++) w_gen(p, r.al, 1, &more[i], true);
        ok(p.gensOk == limit + 10 && p.musicOk == 10 && p.live == limit, "B: 10 free again -> 10 music tracks get a source");
        unsigned bad = 123456;
        w_del(p, r.al, 1, &bad);
        ok(p.delBad == 1 && p.live == limit, "B: deleting an invalid id -> invalid, live unchanged");
        r.sourcei(999999, 0x1009 /*AL_BUFFER*/, 0);       // an AL error pending (AL_INVALID_NAME) ...
        unsigned one = 0;
        w_gen(p, r.al, 1, &one, false);                    // ... the limit is reached: this call fails
        ok(p.strayErr == 1, "B: a pending error from another call is counted as stray, not as this call's");
        ok(p.gensFail == 21, "B: ... and this call's own failure is still seen");
        for (size_t i = 10; i < made.size(); i++) w_del(p, r.al, 1, &made[i]);   // one at a time, as SFML does
        for (int i = 0; i < 10; i++) w_del(p, r.al, 1, &more[i]);
        ok(p.live == 0 && p.delUnchecked == 0, "B: everything deleted -> live 0");
        unsigned many[aup::kDelBatch + 4];
        for (int i = 0; i < aup::kDelBatch + 4; i++) w_gen(p, r.al, 1, &many[i], false);
        w_del(p, r.al, aup::kDelBatch + 4, many);
        ok(p.delUnchecked == 4 && p.live == 4, "B: one call deleting 20 -> the first 16 checked, 4 counted as unchecked");
    }
    unload_real(r);
    free(&p);
    return 0;
}

static int part_c_child(const char* dll, int expect) {
    Real r;
    if (!load_real(r, dll)) return 2;
    aup::Probe& p = *new_probe();
    std::vector<unsigned> made;
    char tag[64];
    snprintf(tag, sizeof(tag), "C (sources = %d)", expect);
    fill(p, r.al, expect, made, tag);
    if (!made.empty()) w_del(p, r.al, (int)made.size(), made.data());
    unload_real(r);
    free(&p);
    printf("%s: %d checks, %d failed\n", g_fails ? "FAIL" : "PASS", g_checks, g_fails);
    return g_fails ? 1 : 0;
}

// part C: a child with ALSOFT_CONF = an ini "sources = N" (fix (A)'s mechanism; the env is read when the DLL loads)
static void part_c(const char* exe, const char* dll, int n) {
    char tmp[MAX_PATH], ini[MAX_PATH];
    GetTempPathA(MAX_PATH, tmp);
    snprintf(ini, sizeof(ini), "%saudio_probe_test_sources_%d.ini", tmp, n);
    FILE* f = fopen(ini, "wb");
    if (!f) { ok(false, "C: cannot write the ini"); return; }
    fprintf(f, "[general]\r\nsources = %d\r\n", n);
    fclose(f);
    SetEnvironmentVariableA("ALSOFT_CONF", ini);
    char cmd[3 * MAX_PATH];
    snprintf(cmd, sizeof(cmd), "\"%s\" \"%s\" --child %d", exe, dll, n);
    STARTUPINFOA si = { sizeof(si) }; PROCESS_INFORMATION pi = {};
    const BOOL started = CreateProcessA(nullptr, cmd, nullptr, nullptr, FALSE, 0, nullptr, nullptr, &si, &pi);
    SetEnvironmentVariableA("ALSOFT_CONF", nullptr);
    char what[96];
    snprintf(what, sizeof(what), "C: the child with sources = %d ran and passed", n);
    if (!started) { ok(false, what); DeleteFileA(ini); return; }
    WaitForSingleObject(pi.hProcess, 60000);
    DWORD code = 99; GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hProcess); CloseHandle(pi.hThread);
    DeleteFileA(ini);
    ok(code == 0, what);
}

int main(int argc, char** argv) {
    if (argc >= 4 && !strcmp(argv[2], "--child")) return part_c_child(argv[1], atoi(argv[3]));
    part_a();
    if (argc >= 2) {
        const int b = part_b(argv[1]);
        if (b == 2) { printf("could not run part B (see above)\n"); return 2; }
        char exe[MAX_PATH]; GetModuleFileNameA(nullptr, exe, MAX_PATH);
        part_c(exe, argv[1], 1024);
    } else {
        printf("(no openal32.dll given: parts B and C skipped)\n");
    }
    printf("%s: %d checks, %d failed\n", g_fails ? "FAIL" : "PASS", g_checks, g_fails);
    return g_fails ? 1 : 0;
}

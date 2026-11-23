// engine_survey.h - the top items of the full-decompile survey (docs\decompile_survey.md, 2026-11-20), branch engine-survey.
// Every switch is off by default. Logic shared with the offline test lives in engine_survey_core.h.
//
//   calloc_fast=1     #1 CachingAllocator small-pool pop 0x1550540 replaced through its jump thunk 0x7F6D (Allocate 0x1551A80
//                     reaches it with `jb 0x7F6D`): no 0x140-byte stack frame, and a prefetch of the block the next pop of
//                     that size returns. Exact: the same pool, the same loads and stores in the same order, the engine's own
//                     refill (0x62FDA0) when the list is empty. =2 verify: 1 call in 4096 (per thread) runs the engine's pop
//                     and checks p == old head and new head == *p; a mismatch logs and sends every later call to the engine.
//   sstr_memo=1       #3 per-thread memo (256 x 64 B, allocated on a thread's first call) in front of the StaticString intern
//                     0x2D12F0 (entry detour). Exact: the answer depends only on the characters and an interned string is
//                     never freed or changed. =2 verify: 1 hit in 64 (per thread) also calls the engine and compares.
//   exc_census=1      D1: every engine C++ throw (_CxxThrowException 0x12DDC8) by thrown type, thread, server phase and an
//                     8-frame backtrace -> exc_census.tsv (ResolveAlias 0x717D80 in the backtrace is tagged). Observe only.
//   prof_rip_hist=1   D2 (needs native_prof): self samples of AddOpenNode B3B200, Pop B47F70 and rehash B3DD20 by
//                     instruction offset -> rip_hist.tsv (kind rip = the sampled RIP, ret = return address of a call out
//                     of the engine). Observe only. (code: native_prof_thread + rh_* below)
//   ds_census=1       D3 (with dst_share): what a "no entry" miss found in its slot - empty, another key, same hash with
//                     another region - and whether the key had been evicted by another key before (hk_dst_filter).
//   tex_reload_probe=1  #4: names releaseUnusedResources 0x123EE60 frees that addResource 0x123C3F0 asks for again, by
//                     resource type and time since the free -> tex_reload.tsv. Count only, no keep-alive.
// Included by shperf_hook.cpp after the native sampler's NpFrame / np_walk_seh (uses install_hook, alloc_near, the relay
// pools, suspend_others, logf, open_run_file, g_feat, g_engBase, g_serverTid, g_renderTid, g_phaseNow).
#pragma once
#include "engine_survey_core.h"

// ---------------------------------------------------------------------------------------------------------------------
// Redirect one `jmp rel32` (E9) at `site` (which must currently jump to `expectTarget`) to a relay -> detour. Same rules as
// patch_call: only the 4 displacement bytes change, with every other thread suspended outside them.
static bool es_patch_jmp(uint8_t* site, uint8_t* expectTarget, void* detour, const char* name) {
    if (site[0] != 0xE9 || site + 5 + *(const int32_t*)(site + 1) != expectTarget) { logf("REFUSED %s: jump bytes differ", name); return false; }
    RelayPool* pool = nullptr;
    for (int i = 0; i < g_poolN && !pool; i++)
        if (g_pools[i].used + 64 <= kPoolSize && fits_rel32(site + 5, g_pools[i].p) && fits_rel32(site + 5, g_pools[i].p + kPoolSize)) pool = &g_pools[i];
    if (!pool && g_poolN < 8) {
        uint8_t* p = alloc_near(site);
        if (p) { g_pools[g_poolN] = RelayPool{ p, 0 }; pool = &g_pools[g_poolN++]; }
    }
    if (!pool) { logf("REFUSED %s: no near memory", name); return false; }
    uint8_t* relay = pool->p + pool->used; pool->used += 64;
    write_abs_jmp(relay, detour);
    FlushInstructionCache(GetCurrentProcess(), relay, 64);
    const int32_t rel = (int32_t)(relay - (site + 5));
    DWORD oldProt;
    for (int attempt = 0; attempt < 20; attempt++) {
        ThreadSet ts;
        if (suspend_others(ts, site + 1, 4)) {
            VirtualProtect(site, 8, PAGE_EXECUTE_READWRITE, &oldProt);
            memcpy(site + 1, &rel, 4);
            VirtualProtect(site, 8, oldProt, &oldProt);
            FlushInstructionCache(GetCurrentProcess(), site, 5);
            resume_all(ts);
            logf("patched jump %-30s at %p (relay %p)", name, site, relay);
            return true;
        }
        resume_all(ts);
        Sleep(5);
    }
    logf("REFUSED %s: a thread kept executing inside the jump", name);
    return false;
}

// ---------------------------------------------------------------------------------------------------------------------
// #1 calloc_fast
static const uint32_t kRvaCpThunk = 0x7F6D, kRvaCpPop = 0x1550540, kRvaCpPopPath = 0x155081E, kRvaCpRefillCall = 0x1550839,
                      kRvaCpRefillThunk = 0x83A55, kRvaCpRefill = 0x62FDA0;
// the pop path inside 0x1550540 that the fast path replaces (sanity check before patching), up to the refill call's E8
static const uint8_t kCpPopPath[] = { 0x48,0x8B,0x46,0x38, 0x48,0x8B,0x14,0xF8, 0x48,0x8B,0x0A, 0x48,0x85,0xC9, 0x74,0x08,
                                      0x48,0x8B,0x01, 0x48,0x89,0x02, 0xEB,0x0B, 0x48,0x8B,0xCA, 0xE8 };
static const uint8_t kCpPopEntry[16] = { 0x48,0x8B,0xC4,0x55,0x57,0x41,0x54,0x41,0x56,0x41,0x57,0x48,0x8D,0x68,0x98,0x48 };
static const uint8_t kCpRefillEntry[16] = { 0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x6C,0x24,0x10,0x48,0x89,0x74,0x24,0x18,0x57 };
typedef void* (*cp_pop_t)(const uint8_t* self, uint64_t n);
static cp_pop_t g_cpPop;                               // the engine's pop (its entry is untouched)
static cpf_refill_t g_cpRefill;
static bool g_cpOn;
static volatile LONG g_cpOff;                          // verify found a mismatch: every call goes to the engine
static volatile LONG64 g_cpVerified, g_cpRefillSeen, g_cpMismatch;
static thread_local uint32_t t_cpN;
static void* hk_cp_fast(const uint8_t* self, uint64_t n) {
    if (n >= 0x200) return g_cpPop(self, n);           // never from Allocate (it checks first): the engine's assert path
    return cpf_pop(self, n, g_cpRefill);
}
static void* hk_cp_verify(const uint8_t* self, uint64_t n) {
    if (n >= 0x200 || g_cpOff) return g_cpPop(self, n);
    if ((++t_cpN & 4095) != 0) return cpf_pop(self, n, g_cpRefill);
    void** pool = *(void** const*)(*(const uint8_t* const*)(self + 0x38) + n * 8);
    void* h0 = *pool;
    void* p = g_cpPop(self, n);
    const int r = cpf_check(h0, p, *pool);
    InterlockedIncrement64(&g_cpVerified);
    if (r == 1) InterlockedIncrement64(&g_cpRefillSeen);
    else if (r == 2) {
        g_cpOff = 1;
        if (InterlockedIncrement64(&g_cpMismatch) <= 10)
            logf("calloc_fast MISMATCH (size %llu): head before %p, engine returned %p, head after %p, *p %p -> fast path off",
                 (unsigned long long)n, h0, p, *pool, p ? *(void* const*)p : nullptr);
    }
    return p;
}
static void cp_install(uint8_t* eng) {
    const uint8_t* call = eng + kRvaCpRefillCall;
    const uint8_t* rth = eng + kRvaCpRefillThunk;
    const bool ok = !memcmp(eng + kRvaCpPop, kCpPopEntry, 16) && !memcmp(eng + kRvaCpPopPath, kCpPopPath, sizeof(kCpPopPath)) &&
                    call + 5 + *(const int32_t*)(call + 1) == rth && rth[0] == 0xE9 && rth + 5 + *(const int32_t*)(rth + 1) == eng + kRvaCpRefill &&
                    !memcmp(eng + kRvaCpRefill, kCpRefillEntry, 16);
    if (!ok) { logf("REFUSED calloc_fast: the pool pop / refill bytes differ"); return; }
    g_cpPop = (cp_pop_t)(eng + kRvaCpPop);
    g_cpRefill = (cpf_refill_t)(eng + kRvaCpRefill);
    g_cpOn = es_patch_jmp(eng + kRvaCpThunk, eng + kRvaCpPop, g_feat.callocFast >= 2 ? (void*)hk_cp_verify : (void*)hk_cp_fast,
                          "CachingAllocator pop (0x7F6D)");
    logf("calloc_fast (CachingAllocator small-pool pop + one-ahead prefetch): %s", g_cpOn ? (g_feat.callocFast >= 2 ? "ON + verify 1 call in 4096" : "ON") : "OFF (patch failed)");
}

// ---------------------------------------------------------------------------------------------------------------------
// #3 sstr_memo. 0x2D12F0(unused, const char* s) -> the interned string's characters (rcx is never read: the wrappers
// 0x2D1260 / 0x2D12A0 pass a stack slot; the result comes back in rax). Reached through thunk 0x37EF2 and directly.
static const Site kSiteSstr = { 0x2D12F0, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24}, 6, "StaticString::Intern" };
typedef const char* (*sstr_t)(void* unused, const char* s);
static sstr_t g_ssOrig;
static thread_local SsTab* t_ssTab;                    // 1 = no table for this thread (more than 64 threads): pass through
static SsTab* g_ssTabs[64]; static volatile LONG g_ssTabN;
static volatile LONG g_ssOff;
static volatile LONG64 g_ssMismatch;
static __declspec(noinline) SsTab* ss_tab_new() {     // once per thread; kept out of the detour's hit path
    LONG k = InterlockedIncrement(&g_ssTabN) - 1;
    SsTab* t = k < 64 ? (SsTab*)_aligned_malloc(sizeof(SsTab), 64) : nullptr;
    if (!t) { t_ssTab = (SsTab*)1; return t_ssTab; }
    memset(t, 0, sizeof(SsTab));
    g_ssTabs[k] = t; t_ssTab = t;
    return t;
}
static const char* hk_sstr(void* unused, const char* s) {
    SsTab* t = t_ssTab;
    if (!t) t = ss_tab_new();
    if ((uintptr_t)t <= 1 || g_ssOff || !s) return g_ssOrig(unused, s);
    if (const char* r = ss_find(t, s)) {
        t->hits++;
        if (g_feat.sstrMemo >= 2 && ++t->verifyNext >= 64) {
            t->verifyNext = 0; t->verified++;
            const char* eng = g_ssOrig(unused, s);
            if (eng != r) {
                g_ssOff = 1;
                if (InterlockedIncrement64(&g_ssMismatch) <= 10) logf("sstr_memo MISMATCH for \"%.60s\": engine %p, memo %p -> memo off", s, eng, r);
            }
            return eng;
        }
        return r;
    }
    t->misses++;
    const char* r = g_ssOrig(unused, s);
    if (!ss_store(t, s, r)) t->longs++;
    return r;
}

// ---------------------------------------------------------------------------------------------------------------------
// D1 exc_census
static const Site kSiteCxxThrow = { 0x12DDC8, {0x48,0x89,0x5C,0x24,0x10,0x48,0x89,0x74,0x24,0x18,0x55,0x57,0x41,0x56,0x48,0x8B}, 5, "_CxxThrowException (engine CRT)" };
static const uint32_t kRvaResolveAlias = 0x717D80, kResolveAliasLen = 1509;
typedef void (*cxxthrow_t)(void* obj, void* ti);
static cxxthrow_t g_excOrig;
struct ExcKey {
    uint64_t ti, fr[8]; int32_t phase; uint32_t thr;   // thr: 0 server, 1 client / render, 2 other
    bool operator==(const ExcKey& o) const { return !memcmp(this, &o, sizeof(*this)); }
};
struct ExcKeyHash { size_t operator()(const ExcKey& k) const {
    uint64_t h = k.ti * 0x9E3779B97F4A7C15ull ^ ((uint64_t)k.thr << 40 | (uint32_t)k.phase);
    for (uint64_t f : k.fr) { h ^= f; h *= 0xFF51AFD7ED558CCDull; h ^= h >> 31; }
    return (size_t)h; } };
struct ExcAgg { uint64_t n; double firstS, lastS; };
static SRWLOCK g_excLock = SRWLOCK_INIT;
static std::unordered_map<ExcKey, ExcAgg, ExcKeyHash>* g_exc;
static volatile LONG64 g_excTotal, g_excDropped, g_excByThr[3];
static thread_local int t_excIn;
static const size_t kExcMaxKeys = 4000;
static __declspec(noinline) void exc_record(void* ti) {
    ExcKey k; memset(&k, 0, sizeof(k));
    k.ti = (uint64_t)ti;
    void* fr[8] = {};
    const USHORT n = RtlCaptureStackBackTrace(2, 8, fr, nullptr);   // skip exc_record + hk_cxx_throw: [0] = the throw site's return address
    for (USHORT i = 0; i < n && i < 8; i++) k.fr[i] = (uint64_t)fr[i];
    const DWORD tid = GetCurrentThreadId();
    k.thr = tid == g_serverTid ? 0 : tid == g_renderTid ? 1 : 2;
    k.phase = k.thr == 0 ? (int32_t)g_phaseNow : -1;
    InterlockedIncrement64(&g_excTotal); InterlockedIncrement64(&g_excByThr[k.thr]);
    const double now = ms_since_start() / 1000.0;
    AcquireSRWLockExclusive(&g_excLock);
    try {
        auto it = g_exc->find(k);
        if (it != g_exc->end()) { it->second.n++; it->second.lastS = now; }
        else if (g_exc->size() < kExcMaxKeys) g_exc->emplace(k, ExcAgg{ 1, now, now });
        else g_excDropped++;
    } catch (...) { g_excDropped++; }
    ReleaseSRWLockExclusive(&g_excLock);
}
static void hk_cxx_throw(void* obj, void* ti) {        // no try / catch here: the engine's exception unwinds through this frame
    if (!t_excIn) { t_excIn = 1; exc_record(ti); t_excIn = 0; }
    g_excOrig(obj, ti);
}
static void exc_type_name_seh(uint64_t ti, char* out, size_t outLen) {
    __try {
        PVOID base = nullptr;
        if (ti) RtlPcToFileHeader((PVOID)ti, &base);
        exc_type_name_raw((const uint8_t*)ti, (const uint8_t*)base, out, outLen);
    } __except (EXCEPTION_EXECUTE_HANDLER) { strncpy_s(out, outLen, "(unreadable)", _TRUNCATE); }
}
static void es_frame_name(uint64_t a, char* out, size_t outLen) {
    if (a >= g_engBase && a < g_engBase + kEngineSizeOfImage) { sprintf_s(out, outLen, "E:%X", (uint32_t)(a - g_engBase)); return; }
    HMODULE m = nullptr; char path[MAX_PATH] = "?";
    if (GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCSTR)a, &m) && m) {
        GetModuleFileNameA(m, path, MAX_PATH);
        const char* b = strrchr(path, '\\');
        sprintf_s(out, outLen, "%s+%llX", b ? b + 1 : path, (unsigned long long)(a - (uint64_t)m));
    } else sprintf_s(out, outLen, "%llX", (unsigned long long)a);
}
static void exc_dump() {                               // snapshot thread, every minute
    std::vector<std::pair<ExcKey, ExcAgg>> v;
    AcquireSRWLockShared(&g_excLock); v.assign(g_exc->begin(), g_exc->end()); ReleaseSRWLockShared(&g_excLock);
    std::sort(v.begin(), v.end(), [](const std::pair<ExcKey, ExcAgg>& a, const std::pair<ExcKey, ExcAgg>& b) { return a.second.n > b.second.n; });
    std::unordered_map<uint64_t, uint64_t> byType; std::unordered_map<uint64_t, uint64_t> aliasByType;
    FILE* f = open_run_file(L"exc_census.tsv", L"w");
    if (!f) return;
    fprintf(f, "# t_s %.1f throws %lld (server %lld, client %lld, other %lld), distinct keys %zu, dropped %lld\n", ms_since_start() / 1000.0,
            (long long)g_excTotal, (long long)g_excByThr[0], (long long)g_excByThr[1], (long long)g_excByThr[2], v.size(), (long long)g_excDropped);
    fprintf(f, "n\tthread\tphase\tresolve_alias\tfirst_s\tlast_s\ttype\tframes\n");
    static const char* kThr[3] = { "server", "client", "other" };
    for (const auto& e : v) {
        char tn[208]; exc_type_name_seh(e.first.ti, tn, sizeof(tn));
        bool alias = false;
        for (uint64_t a : e.first.fr) if (a >= g_engBase + kRvaResolveAlias && a < g_engBase + kRvaResolveAlias + kResolveAliasLen) alias = true;
        byType[e.first.ti] += e.second.n; if (alias) aliasByType[e.first.ti] += e.second.n;
        fprintf(f, "%llu\t%s\t%s\t%d\t%.1f\t%.1f\t%s\t", (unsigned long long)e.second.n, kThr[e.first.thr],
                e.first.phase >= 0 && e.first.phase < PH_COUNT ? kPhaseNames[e.first.phase] : "-", alias ? 1 : 0, e.second.firstS, e.second.lastS, tn);
        for (int i = 0; i < 8 && e.first.fr[i]; i++) { char fn[96]; es_frame_name(e.first.fr[i], fn, sizeof(fn)); fprintf(f, "%s%s", i ? " " : "", fn); }
        fputc('\n', f);
    }
    fclose(f);
    std::vector<std::pair<uint64_t, uint64_t>> bt(byType.begin(), byType.end());
    std::sort(bt.begin(), bt.end(), [](const std::pair<uint64_t, uint64_t>& a, const std::pair<uint64_t, uint64_t>& b) { return a.second > b.second; });
    char line[700]; size_t k = 0;
    for (size_t i = 0; i < bt.size() && i < 5; i++) {
        char tn[208]; exc_type_name_seh(bt[i].first, tn, sizeof(tn));
        k += (size_t)sprintf_s(line + k, sizeof(line) - k, "%s%s %llu (alias %llu)", i ? ", " : "", tn, (unsigned long long)bt[i].second,
                               (unsigned long long)aliasByType[bt[i].first]);
        if (k > sizeof(line) - 240) break;
    }
    logf("exc_census: %lld throws (server %lld, client %lld, other %lld); top types: %s", (long long)g_excTotal, (long long)g_excByThr[0],
         (long long)g_excByThr[1], (long long)g_excByThr[2], k ? line : "-");
}

// ---------------------------------------------------------------------------------------------------------------------
// D2 prof_rip_hist (sampler thread only: plain counters)
static const uint32_t kRhFn[3] = { 0xB3B200, 0xB47F70, 0xB3DD20 }, kRhLen[3] = { 5108, 3026, 213 };
static const char* const kRhName[3] = { "AddOpenNode", "Pop", "rehash" };
static uint32_t* g_rh[3][2];                           // [function][0 = RIP inside it, 1 = return address (it called out of the engine)]
static uint64_t g_rhSamples, g_rhIn[3][2];
static bool g_rhOn;
static void rh_init() {
    for (int k = 0; k < 3; k++) for (int j = 0; j < 2; j++) { g_rh[k][j] = (uint32_t*)calloc(kRhLen[k], sizeof(uint32_t)); if (!g_rh[k][j]) return; }
    g_rhOn = true;
}
static void rh_add(const NpFrame* fr, const uint64_t* pcs, int n) {
    g_rhSamples++;
    for (int i = 0; i < n; i++) {
        if (fr[i].mod != 0) continue;                  // the leaf-most ENGINE frame = the profile's "self"
        for (int k = 0; k < 3; k++) {
            if (fr[i].fn != kRhFn[k]) continue;
            const uint64_t off = pcs[i] - g_engBase - kRhFn[k];
            if (off < kRhLen[k]) { g_rh[k][i ? 1 : 0][off]++; g_rhIn[k][i ? 1 : 0]++; }
        }
        return;
    }
}
static void rh_dump() {
    FILE* f = open_run_file(L"rip_hist.tsv", L"w");
    if (!f) return;
    fprintf(f, "# t_s %.1f samples %llu; self samples AddOpenNode rip %llu ret %llu, Pop rip %llu ret %llu, rehash rip %llu ret %llu\n",
            ms_since_start() / 1000.0, (unsigned long long)g_rhSamples, (unsigned long long)g_rhIn[0][0], (unsigned long long)g_rhIn[0][1],
            (unsigned long long)g_rhIn[1][0], (unsigned long long)g_rhIn[1][1], (unsigned long long)g_rhIn[2][0], (unsigned long long)g_rhIn[2][1]);
    fprintf(f, "function\tfn_rva\tkind\toffset\taddress_rva\tsamples\tpct_of_function\n");
    for (int k = 0; k < 3; k++) for (int j = 0; j < 2; j++)
        for (uint32_t o = 0; o < kRhLen[k]; o++)
            if (g_rh[k][j][o])
                fprintf(f, "%s\t%X\t%s\t%X\t%X\t%u\t%.2f\n", kRhName[k], kRhFn[k], j ? "ret" : "rip", o, kRhFn[k] + o, g_rh[k][j][o],
                        100.0 * g_rh[k][j][o] / (double)(g_rhIn[k][0] + g_rhIn[k][1]));
    fclose(f);
}

// ---------------------------------------------------------------------------------------------------------------------
// #4 tex_reload_probe (render / loader threads; one lock)
static const Site kSiteResErase = { 0x123D650, {0x40,0x57,0x48,0x83,0xEC,0x40,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6, "ResourceManager name erase (release)" };
static const Site kSiteResAdd   = { 0x123C3F0, {0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x6C,0x24,0x10,0x48,0x89,0x74,0x24,0x18,0x57}, 5, "Horde3D::ResourceManager::addResource" };
static const uint32_t kRvaResRelease = 0x123EE60, kResReleaseLen = 1147;
typedef uint64_t (*reserase_t)(uint64_t map, uint64_t name, uint64_t c, uint64_t d);
typedef uint64_t (*resadd_t)(uint64_t mgr, int type, uint64_t name, uint32_t flags, uint8_t user);
static reserase_t g_resEraseOrig;
static resadd_t g_resAddOrig;
static SRWLOCK g_texLock = SRWLOCK_INIT;
static TexProbe* g_tex;
static uint64_t g_texBits[1024];                       // 64K-bit filter of (type, name) hashes ever freed: adds of other names skip the lock
static volatile LONG64 g_texAdds[33], g_texErase, g_texEraseOther, g_texTypeDisagree;   // adds by type (32 = type >= 32 or < 0)
// The bookkeeping (it allocates, so it may throw bad_alloc) sits in its own frames: the detours below have no EH data, and an
// engine exception from the original unwinds through them untouched.
static __declspec(noinline) void tex_note_free(int type, const char* ch, size_t n, uint64_t h) {
    AcquireSRWLockExclusive(&g_texLock);
    try { g_tex->on_free(type, ch, n, ms_since_start() / 1000.0); } catch (...) {}
    g_texBits[(h >> 6) & 1023] |= 1ull << (h & 63);
    ReleaseSRWLockExclusive(&g_texLock);
}
static __declspec(noinline) void tex_note_add(int type, const char* ch, size_t n) {
    AcquireSRWLockExclusive(&g_texLock);
    try { g_tex->on_add(type, ch, n, ms_since_start() / 1000.0); } catch (...) {}
    ReleaseSRWLockExclusive(&g_texLock);
}
static uint64_t hk_res_erase(uint64_t map, uint64_t name, uint64_t c, uint64_t d) {
    const uint64_t ret = (uint64_t)_ReturnAddress() - g_engBase;
    if (ret >= kRvaResRelease && ret < kRvaResRelease + kResReleaseLen) {   // the delete step of releaseUnusedResources
        const EngString* s = (const EngString*)name;
        const int type = *(const int32_t*)(name - 8);                      // name = resource+0x10, type = resource+8
        if (type != *(const int32_t*)(map - 8)) InterlockedIncrement64(&g_texTypeDisagree);   // the type map node's key (node+0x10)
        const size_t n = s->size > 4096 ? 4096 : s->size;
        const char* ch = es_data(s);
        InterlockedIncrement64(&g_texErase);
        tex_note_free(type, ch, n, tex_fnv(type, ch, n));
    } else InterlockedIncrement64(&g_texEraseOther);
    return g_resEraseOrig(map, name, c, d);
}
static uint64_t hk_res_add(uint64_t mgr, int type, uint64_t name, uint32_t flags, uint8_t user) {
    InterlockedIncrement64(&g_texAdds[type >= 0 && type < 32 ? type : 32]);
    const EngString* s = (const EngString*)name;
    if (s && s->size) {
        const size_t n = s->size > 4096 ? 4096 : s->size;
        const char* ch = es_data(s);
        const uint64_t h = tex_fnv(type, ch, n);
        if (g_texBits[(h >> 6) & 1023] & (1ull << (h & 63))) tex_note_add(type, ch, n);
    }
    return g_resAddOrig(mgr, type, name, flags, user);
}
static void tex_dump() {                               // snapshot thread, every minute
    struct Row { std::string name; int type; uint64_t frees, readds; };
    std::vector<Row> rows; std::vector<std::pair<int, TexType>> types; size_t names = 0, pending = 0; uint64_t dropped, coll;
    AcquireSRWLockShared(&g_texLock);
    for (const auto& e : g_tex->names) { names++; if (e.second.pending) pending++; if (e.second.readds) rows.push_back(Row{ e.second.name, e.second.type, e.second.frees, e.second.readds }); }
    types.assign(g_tex->types.begin(), g_tex->types.end());
    dropped = g_tex->dropped; coll = g_tex->collisions;
    ReleaseSRWLockShared(&g_texLock);
    std::sort(rows.begin(), rows.end(), [](const Row& a, const Row& b) { return a.readds > b.readds; });
    std::sort(types.begin(), types.end(), [](const std::pair<int, TexType>& a, const std::pair<int, TexType>& b) { return a.first < b.first; });
    FILE* f = open_run_file(L"tex_reload.tsv", L"w");
    if (!f) return;
    fprintf(f, "# t_s %.1f release erases %lld (other callers %lld, type disagreements %lld); names %zu (pending %zu, dropped %llu, hash collisions %llu)\n",
            ms_since_start() / 1000.0, (long long)g_texErase, (long long)g_texEraseOther, (long long)g_texTypeDisagree, names, pending,
            (unsigned long long)dropped, (unsigned long long)coll);
    fprintf(f, "type\tadds\tfrees\treadds\treadd_lt_0.1s\tlt_1s\tlt_5s\tlt_30s\tlt_2min\tlt_10min\tlater\n");
    uint64_t totalReadd = 0, totalFree = 0;
    for (const auto& t : types) {
        const int ti = t.first >= 0 && t.first < 32 ? t.first : 32;
        fprintf(f, "%d\t%lld\t%llu\t%llu", t.first, (long long)g_texAdds[ti], (unsigned long long)t.second.frees, (unsigned long long)t.second.readds);
        for (int b = 0; b < TEX_BINS; b++) fprintf(f, "\t%llu", (unsigned long long)t.second.bins[b]);
        fputc('\n', f);
        totalReadd += t.second.readds; totalFree += t.second.frees;
    }
    fprintf(f, "\nreadds\tfrees\ttype\tname (top 60 by re-adds)\n");
    for (size_t i = 0; i < rows.size() && i < 60; i++)
        fprintf(f, "%llu\t%llu\t%d\t%s\n", (unsigned long long)rows[i].readds, (unsigned long long)rows[i].frees, rows[i].type, rows[i].name.c_str());
    fclose(f);
    logf("tex_reload_probe: %llu frees by releaseUnusedResources, %llu re-adds of a freed name (%zu names, %zu pending)",
         (unsigned long long)totalFree, (unsigned long long)totalReadd, names, pending);
}

// ---------------------------------------------------------------------------------------------------------------------
template <class InstTo>                                // instTo = init_thread's install lambda (Site, detour, slot)
static void es_install(uint8_t* eng, InstTo&& instTo) {
    if (!(g_feat.callocFast || g_feat.sstrMemo || g_feat.excCensus || g_feat.profRipHist || g_feat.texReloadProbe)) return;
    g_engBase = (uintptr_t)eng;                         // (normally set already by the job hooks)
    if (g_feat.callocFast) cp_install(eng);
    if (g_feat.sstrMemo) {
        g_ssOrig = (sstr_t)instTo(kSiteSstr, (void*)hk_sstr, (void**)&g_ssOrig);
        logf("sstr_memo (StaticString intern memo, per thread): %s", g_ssOrig ? (g_feat.sstrMemo >= 2 ? "ON + verify 1 hit in 64" : "ON") : "OFF (hook failed)");
    }
    if (g_feat.excCensus) {
        g_exc = new std::unordered_map<ExcKey, ExcAgg, ExcKeyHash>();
        g_exc->reserve(1024);
        g_excOrig = (cxxthrow_t)instTo(kSiteCxxThrow, (void*)hk_cxx_throw, (void**)&g_excOrig);
        logf("exc_census (engine C++ throws by type / thread / phase / backtrace): %s", g_excOrig ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.profRipHist) {
        if (g_feat.nativeProf) rh_init();
        logf("prof_rip_hist (A* AddOpenNode / Pop / rehash self samples by offset): %s", g_rhOn ? "ON" : "OFF (needs native_prof)");
    }
    if (g_feat.texReloadProbe) {
        g_tex = new TexProbe();
        g_resEraseOrig = (reserase_t)instTo(kSiteResErase, (void*)hk_res_erase, (void**)&g_resEraseOrig);   // free side first
        g_resAddOrig = g_resEraseOrig ? (resadd_t)instTo(kSiteResAdd, (void*)hk_res_add, (void**)&g_resAddOrig) : nullptr;
        logf("tex_reload_probe (freed resources asked for again, count only): %s", g_resEraseOrig && g_resAddOrig ? "ON" : "OFF (hook failed)");
    }
}
static void es_log() {                                 // snapshot thread, every minute
    if (g_cpOn && g_feat.callocFast >= 2)
        logf("calloc_fast verify: %lld calls compared (~%lld calls), %lld refills, %lld mismatches%s", (long long)g_cpVerified,
             (long long)g_cpVerified * 4096, (long long)g_cpRefillSeen, (long long)g_cpMismatch, g_cpOff ? " (fast path OFF)" : "");
    if (g_ssOrig) {
        uint64_t h = 0, ph = 0, m = 0, l = 0, v = 0;
        const LONG n = g_ssTabN < 64 ? g_ssTabN : 64;
        for (LONG i = 0; i < n; i++) if (SsTab* t = g_ssTabs[i]) { h += t->hits; ph += t->ptrHits; m += t->misses; l += t->longs; v += t->verified; }
        logf("sstr_memo: %llu hits (%llu interned-pointer), %llu misses (%llu too long), hit rate %.1f %%, %ld threads; verify %llu compared, %lld mismatches%s",
             (unsigned long long)h, (unsigned long long)ph, (unsigned long long)m, (unsigned long long)l, h + m ? 100.0 * h / (h + m) : 0.0, n,
             (unsigned long long)v, (long long)g_ssMismatch, g_ssOff ? " (memo OFF)" : "");
    }
    if (g_excOrig) exc_dump();
    if (g_dscShadow)
        logf("ds_census: no-entry misses %lld = slot empty %lld + another key %lld + same hash, other region %lld; key evicted by another before %lld; evictions %lld",
             (long long)g_dsNoEntry, (long long)g_dscEmpty, (long long)g_dscOther, (long long)g_dscSameHash, (long long)g_dscEvictedBefore, (long long)g_dscEvictions);
    if (g_resAddOrig) tex_dump();
}
static void es_summary(FILE* f) {                      // summary.txt rows
    if (g_cpOn) fprintf(f, "es_calloc_fast\t%d\nes_calloc_verified\t%lld\nes_calloc_mismatch\t%lld\n", g_feat.callocFast, (long long)g_cpVerified, (long long)g_cpMismatch);
    if (g_ssOrig) {
        uint64_t h = 0, ph = 0, m = 0, l = 0, v = 0;
        const LONG n = g_ssTabN < 64 ? g_ssTabN : 64;
        for (LONG i = 0; i < n; i++) if (SsTab* t = g_ssTabs[i]) { h += t->hits; ph += t->ptrHits; m += t->misses; l += t->longs; v += t->verified; }
        fprintf(f, "es_sstr_hits\t%llu\nes_sstr_ptr_hits\t%llu\nes_sstr_misses\t%llu\nes_sstr_long\t%llu\nes_sstr_verified\t%llu\nes_sstr_mismatch\t%lld\n",
                (unsigned long long)h, (unsigned long long)ph, (unsigned long long)m, (unsigned long long)l, (unsigned long long)v, (long long)g_ssMismatch);
    }
    if (g_excOrig) fprintf(f, "es_exc_throws\t%lld\nes_exc_server\t%lld\n", (long long)g_excTotal, (long long)g_excByThr[0]);
    if (g_dscShadow) fprintf(f, "es_ds_noentry_empty\t%lld\nes_ds_noentry_other\t%lld\nes_ds_noentry_samehash\t%lld\nes_ds_evicted_before\t%lld\n",
                             (long long)g_dscEmpty, (long long)g_dscOther, (long long)g_dscSameHash, (long long)g_dscEvictedBefore);
    if (g_resAddOrig) fprintf(f, "es_tex_frees\t%lld\n", (long long)g_texErase);
}

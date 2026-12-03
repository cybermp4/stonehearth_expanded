// trace_client_prune.h - dm trace leak, CLIENT stores (trace_client_prune=1, off by default; branch dm-client-prune,
// memory-flat follow-up D3). Included by stonehearth_expanded.cpp right after tr_registry_tick (uses tr_store_pass,
// tr_store, g_trServerStore, g_trFile; hk_job_queue below it calls tcp_client_tick).
//
// trace_registry=2 prunes expired trace weak_ptrs in the SERVER dm::Store (server thread, frame start). The two client
// stores leak the same way and were only censused (from the server thread): ~1k expired entries / min, ~1 MB / min
// (158k after 2 h in run 20261127_155448; 88.8k at 1017 s in 20261118_065440).
//   store 2 = *(Client+0x90), store 3 = *(Client+0x100): created by the dm::Store ctor 0x3F8EE0 (*store = id,
//   stores[id] = store at engine+0x2627380) in the client setup 0x222E90 (called by the client's restart / load /
//   main-mod paths); the NEW store is registered before the old one is destroyed (0x3FF8C0), so on load / return to
//   menu both pointers change -> re-read and re-validated every pass, never cached.
// Fix: on the CLIENT thread, in the post-call of Client::ProcessJobQueue 0x22B690 (the client main loop calls it only
// while Client+0x448 == 3 (in game), after the message / update flush and before the Lua update and "fire traces";
// no iteration of those containers is in progress there), every 60 s (the first 60 s after the first in-game frame;
// before trace_prune_after s census rows only) both stores'
// tracer lists and object registry are pruned with the same routine as the server store (trp::compact_weak_vec,
// trace_prune_core.h): exact - drops only weak_ptrs whose trace is already destroyed, the way ~weak_ptr does.
// While this is live the server tick no longer censuses stores 2/3 (it would race the compaction); the client pass
// writes their trace_registry.tsv rows (prune=1; one fprintf per row, the CRT stream lock keeps rows whole).
// Store accepted only if: pointer != 0, *(int*)store == id, store == stores[id], id != the server store.
// Byte checks at install (1.1.0.949, read from C:\Dev\Stonehearth\x64\stonehearthd.dll): the client loop's
// Client+0x448 == 3 gate and its call of 0x22B690, the stores' creation and Client+0x90 / +0x100 writes, the Store ctor's
// id / stores[id] writes. The 0x22B690 prologue itself is checked by install_hook (kSiteClientJobQueue).
#pragma once

struct TcpCheck { uint32_t rva; uint8_t n; uint8_t bytes[30]; const char* what; };
static const TcpCheck kTcpChecks[] = {
    { 0x26226C, 10, { 0x41,0x83,0xBD,0x48,0x04,0x00,0x00,0x03, 0x75,0x14 },          // cmp dword [r13+448h],3 ; jne
      "client loop: the Client+0x448 == 3 gate (0x26226C)" },
    { 0x262282, 8, { 0x49,0x8B,0xCD, 0xE8,0xA9,0x61,0xDD,0xFF },                      // mov rcx,r13 ; call 0x38433
      "client loop: the call of Client::ProcessJobQueue (0x262282)" },
    { 0x38433, 5, { 0xE9,0x58,0x32,0x1F,0x00 },                                         // jmp 0x22B690
      "Client::ProcessJobQueue thunk (0x38433)" },
    { 0x222FF3, 13, { 0xBA,0x02,0x00,0x00,0x00, 0x49,0x8B,0xCE, 0xE8,0xF4,0x44,0xE4,0xFF },   // mov edx,2 ; mov rcx,r14 ; call Store ctor
      "client setup: new dm::Store(2) (0x222FF3)" },
    { 0x223005, 14, { 0x4C,0x8B,0xB7,0x90,0x00,0x00,0x00, 0x48,0x89,0x87,0x90,0x00,0x00,0x00 },   // old = [rdi+90h] ; [rdi+90h] = new
      "client setup: Client+0x90 = store 2 (0x223005)" },
    { 0x2230D6, 30, { 0xBA,0x03,0x00,0x00,0x00, 0x49,0x8B,0xCE, 0xE8,0x11,0x44,0xE4,0xFF, 0x48,0x8B,0xF0,
                      0x4C,0x8B,0xB7,0x00,0x01,0x00,0x00, 0x48,0x89,0xB7,0x00,0x01,0x00,0x00 },        // store 3 ; [rdi+100h] = new
      "client setup: new dm::Store(3), Client+0x100 = store 3 (0x2230D6)" },
    { 0x674F4, 5, { 0xE9,0xE7,0x19,0x39,0x00 },                                         // jmp 0x3F8EE0
      "dm::Store ctor thunk (0x674F4)" },
    { 0x3F8F13, 6, { 0x48,0x63,0xFA, 0x48,0x8B,0xF1 },                                  // movsxd rdi,edx (id) ; mov rsi,rcx (this)
      "dm::Store ctor: id / this (0x3F8F13)" },
    { 0x3F8F23, 2, { 0x89,0x39 },                                                       // mov [rcx],edi : *store = id
      "dm::Store ctor: *store = id (0x3F8F23)" },
    { 0x3F9603, 11, { 0x48,0x8D,0x0D,0x76,0xDD,0x22,0x02, 0x48,0x89,0x34,0xF9 },       // lea rcx,[2627380h] ; mov [rcx+rdi*8],rsi
      "dm::Store ctor: stores[id] = store at 0x2627380 (0x3F9603)" },
};
static const uint32_t kTcpOffStore[4] = { 0, 0, 0x90, 0x100 };   // Client+ -> store 2 / 3
static const uint32_t kTcpOffClientState = 0x448;                // == 3: in game (the gate in front of ProcessJobQueue)

static volatile LONG64 g_tcpPasses, g_tcpPrunedTotal, g_tcpFreedTotal, g_tcpRecreated, g_tcpSkipped;
static double g_tcpWalkMsMax;                                    // client thread writes, summary reads (torn read harmless)
static int64_t g_tcpLastMs;                                      // client thread only
static uint64_t g_tcpSeen[4];                                    // client thread only: last store pointer per id

static const char* tcp_validate(const uint8_t* eng) {
    for (const TcpCheck& c : kTcpChecks) if (memcmp(eng + c.rva, c.bytes, c.n) != 0) return c.what;
    return nullptr;
}
// Installer, before the 0x22B690 hook: true = the hook is wanted for trace_client_prune.
static bool tcp_prepare(const uint8_t* eng) {
    if (g_feat.traceClientPrune <= 0) return false;
    if (g_feat.traceRegistry <= 0 || !g_engBase) {
        logf("REFUSED trace_client_prune: needs trace_registry=1 or 2 (engine base + trace_registry.tsv), trace_registry is %d", g_feat.traceRegistry);
        g_feat.traceClientPrune = 0; return false;
    }
    if (const char* bad = tcp_validate(eng)) {
        logf("REFUSED trace_client_prune: %s differs from the 1.1.0.949 build", bad);
        g_feat.traceClientPrune = 0; return false;
    }
    return true;
}
static void tcp_go_live(bool hooked) {
    if (!hooked) g_feat.traceClientPrune = 0;
    MemoryBarrier(); g_tcpLive = hooked;
    logf("dm trace leak fix, client stores 2/3: %s", hooked ? "PRUNE on the client thread (Client::ProcessJobQueue post-call, every 60 s in game)"
                                                            : "OFF (Client::ProcessJobQueue hook failed)");
}

// Client thread, post-call of Client::ProcessJobQueue at nesting depth 0 (hk_job_queue checks the thread and depth).
static void tcp_client_tick(uintptr_t client) {
    if (!g_tcpLive) return;
    int64_t now = (int64_t)ms_since_start();
    if (!g_tcpLastMs) { g_tcpLastMs = now; return; }             // first in-game frame: the first pass 60 s later
    if (now - g_tcpLastMs < 60000) return;
    g_tcpLastMs = now;
    if ((uint32_t)peek_u64_seh(client + kTcpOffClientState) != 3) return;   // the job batch left the game (load / menu)
    const bool prune = now >= (int64_t)g_feat.tracePruneAfterS * 1000;      // before trace_prune_after: census rows only
    const int serverStore = g_trServerStore;
    LARGE_INTEGER q0, q1; QueryPerformanceCounter(&q0);
    TrPassSum sum = {};
    const char* st[4] = { "", "", "", "" };
    double t = now / 1000.0;
    for (int id = 2; id <= 3; id++) {
        uint64_t s = peek_u64_seh(client + kTcpOffStore[id]);
        if (s && g_tcpSeen[id] && s != g_tcpSeen[id]) {
            InterlockedIncrement64(&g_tcpRecreated);
            logf("trace_client_prune: store %d recreated %p -> %p (load / return to menu)", id, (void*)g_tcpSeen[id], (void*)s);
        }
        if (s) g_tcpSeen[id] = s;
        const char* why = !s ? "none" : (uint32_t)peek_u64_seh(s) != (uint32_t)id ? "id differs" : s != tr_store(id) ? "not stores[id]"
                        : id == serverStore ? "is the server store" : nullptr;
        if (why) { st[id] = why; InterlockedIncrement64(&g_tcpSkipped); continue; }
        int failedBefore = sum.walksFailed;
        tr_store_pass(id, s, prune, true, t, &sum);
        st[id] = sum.walksFailed != failedBefore ? "ok (a walk failed)" : "ok";
    }
    if (g_trFile) fflush(g_trFile);
    QueryPerformanceCounter(&q1);
    double ms = ticks_to_ms(q1.QuadPart - q0.QuadPart);
    if (ms > g_tcpWalkMsMax) g_tcpWalkMsMax = ms;
    InterlockedIncrement64(&g_tcpPasses);
    InterlockedAdd64(&g_tcpPrunedTotal, (LONG64)sum.pruned); InterlockedAdd64(&g_tcpFreedTotal, (LONG64)sum.freed);
    logf("trace_client_prune: stores 2/3 pruned %llu entries, freed %llu blocks, walk %.1f ms (max %.1f); %llu entries left (%llu expired); store 2 %s, store 3 %s; total pruned %lld%s",
         (unsigned long long)sum.pruned, (unsigned long long)sum.freed, ms, g_tcpWalkMsMax, (unsigned long long)(sum.entries - sum.pruned),
         (unsigned long long)(sum.expired - sum.pruned), st[2], st[3], (long long)g_tcpPrunedTotal, prune ? "" : " (census only until trace_prune_after)");
}
static void tcp_summary(FILE* f) {
    fprintf(f, "trace_client_prune\t%d\ntrace_client_passes\t%lld\ntrace_client_pruned_total\t%lld\ntrace_client_blocks_freed_total\t%lld\n"
               "trace_client_walk_ms_max\t%.2f\ntrace_client_store_recreated\t%lld\ntrace_client_store_skipped\t%lld\n",
            g_tcpLive ? 1 : 0, (long long)g_tcpPasses, (long long)g_tcpPrunedTotal, (long long)g_tcpFreedTotal, g_tcpWalkMsMax,
            (long long)g_tcpRecreated, (long long)g_tcpSkipped);
}

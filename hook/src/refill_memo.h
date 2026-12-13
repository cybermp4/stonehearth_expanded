// refill_memo.h - skip Horde's render-queue item rewrite when it would write the bytes already there (1.1 B.1, A1 of
// internal RE notes b1_offscreen_figures_re.md).
//
//   refill_memo=1   skip a moving voxel mesh's queue-item refill when its inputs are unchanged
//   refill_memo=2   verify: never skip; on every refill the memo would have skipped, the stock refill runs and every
//                   queue item it writes is byte-compared before / after (summary.txt rm_verify_differ must stay 0;
//                   hook.log "refill_memo verify: MISMATCH")
//
// Where the time goes. The scene's lazy node update (update_nodes 0x127DA40, ~1.9 ms per frame on the 200 save, paid
// by the frame's first scene query: the fog-of-war render) runs SceneNode::update for every dirty node; for a queued
// renderable that stays in the same grid cell with the same queue key it ends in the refill 0x1264F00 (queue change
// 0x125CC50 -> 0x125CD50 -> thunk -> 0x1264F00, mode 0x0C), about half of update_nodes in the 11-19 profiles. The
// refill rewrites, for each render context of the node's material, the node's queue item through the fill dispatch
// 0x127DAD0 -> VoxelMesh fill 0x1309620: with mode 0x0C only item +0x60 (= node +0xD0 flags byte) and the constant
// block (+0x61 count; "worldMat" -> POINTER &node->absTrans, "modelScale" -> pointer model +0x1B8, "bones" -> pointer
// to the model's bone data +0x1F0 with the joint count; each with its uniform location from the material's shader
// combination for those flags). No matrix value is copied: a walking figure's items do not change while it walks.
//
// Why skipping is exact. The written bytes are a function of: node +0xD0, the material (+0xC0) and its context list
// (+0x258 / +0x260, built flag +0x2B0), the model (VoxelMesh +0x1A8), the model's joint vector (+0x1D8 / +0x1E0) and
// bone data pointer (+0x1F0), and the shader / uniform tables behind the location lookup. The memo keeps, per node,
// those values as of the node's last stock refill plus a global epoch that every load / unload of a Material, Code, Shader,
// Pipeline or ShaderState resource (or one of unknown type), every option call that changes the engine config and every
// pipeline resize bumps (h3dLoadResource 0x12334C0, h3dUnloadResource 0x1235D90,
// EngineConfig::setOption 0x122D6B0, h3dResizePipelineBuffers 0x12349B0). A refill is skipped only when: mode 0x0C,
// renderable (+0x111) and queued (+0xA4), the same cell (r8d == +0x98) and key (r9 == &node +0xD8: the stock path's
// own argument), a VoxelMesh (+0x90 == 9) in render mode 1 (+0x114), and every remembered value is equal. A node's
// entry is dropped when it is (re)added to the queue (0x125C4A0, the only way a node gets queue items: its full fill
// is the other writer of these fields), so a reused node address or a re-add never meets an old entry. Everything
// else of SceneNode::update (transforms, boxes, the grid, light listeners) still runs; the draw order is untouched.
// Other node types, render modes and every other refill run stock.
// Stands down when fow_probe / fow_skip are on (they hook the same epoch sites).

namespace rmemo {

static const Site kSiteRefill = { 0x1264F00, {0x40,0x53,0x55,0x56,0x57,0x48,0x81,0xEC,0x98,0x00,0x00,0x00,0x80,0xBA,0x11,0x01}, 5,
                                  "Horde queue item refill (refill_memo)" };
static const Site kSiteQAdd = { 0x125C4A0, {0x48,0x89,0x4C,0x24,0x08,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xAC,0x24,0x60,0xFF}, 5,
                                "Horde queue add (refill_memo)" };
static const Site kSiteFill = { 0x127DAD0, {0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x20,0x48,0x8B,0x41,0x18,0x41,0x8B}, 5,
                                "Horde queue item fill dispatch (refill_memo verify)" };
static const Site kSiteLoad = { 0x12334C0, {0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x74,0x24,0x10,0x57,0x48,0x83,0xEC,0x20,0x48}, 5,
                                "h3dLoadResource (refill_memo epoch)" };
static const Site kSiteUnld = { 0x1235D90, {0x48,0x83,0xEC,0x28,0x8B,0xD1,0x48,0x8B,0x0D,0xDB,0xFC,0x72,0x02,0xE8,0xFE,0x32}, 6,
                                "h3dUnloadResource (refill_memo epoch)" };
static const Site kSiteOpt = { 0x122D6B0, {0x48,0x89,0x5C,0x24,0x18,0x57,0x48,0x83,0xEC,0x30,0x8D,0x5A,0xFF,0x0F,0x29,0x74}, 6,
                               "EngineConfig::setOption (refill_memo epoch)" };
static const Site kSiteRsz = { 0x12349B0, {0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x20,0x8B,0xFA,0x41,0x8B,0xD8,0x8B}, 6,
                               "h3dResizePipelineBuffers (refill_memo epoch)" };

typedef void (*refill_t)(void* q, uint8_t* node, uint64_t cell, uint8_t* key, uint64_t mode);
typedef uint64_t (*gen4_t)(uint64_t a, uint64_t b, uint64_t c, uint64_t d);
typedef uint64_t (*fill_t)(void* sm, uint8_t* node, uint8_t* item, uint64_t ctx, uint64_t mode);
typedef uint64_t (*opt_t)(uint8_t* cfg, int opt, float v);
static refill_t g_refillOrig;
static gen4_t g_qAddOrig, g_loadOrig, g_unldOrig, g_rszOrig;
static fill_t g_fillOrig;
static opt_t g_optOrig;

// resource type by handle (the lookup fow_skip.h uses; checked by its first bytes): only the types the fill reads bump
static const uint32_t kRvaResMan = 0x3965A78, kRvaResolveRes = 0x123F430;
static const uint8_t kResolveResHead[16] = {0x48,0x89,0x5C,0x24,0x08,0x48,0x8B,0xD9,0x89,0x54,0x24,0x10,0x48,0xB9,0xB3,0x01};
typedef uint8_t* (*resolve_res_t)(void* rm, uint32_t handle);
static resolve_res_t g_resolveRes;
static uint8_t* g_eng;

static int g_mode;                                          // 0 off, 1 skip, 2 verify
static DWORD g_tid;                                         // the thread that runs the scene update (first refill)
static volatile LONG g_epoch = 1;

struct Fp {                                                 // the refill's inputs (see the header)
    uint32_t flags, epoch;
    const void *mat, *ctxB, *ctxE, *model, *jointsB, *jointsE, *bones;
    uint8_t built;
};
struct Entry { const uint8_t* node; Fp fp; };
static const uint32_t kSlots = 1u << 14;                    // direct-mapped by node address: a collision is a miss
static Entry* g_tab;

enum Miss { M_NEW, M_CHANGED, M_EPOCH, M_N };
enum Skip { S_MODE, S_NOT_QUEUED, S_CELL_KEY, S_TYPE, S_RMODE, S_THREAD, S_READ, S_N };
static const char* const kMissName[M_N] = { "new", "changed", "epoch" };
static const char* const kSkipName[S_N] = { "mode", "not_queued", "cell_key", "type", "render_mode", "thread", "read_error" };
static uint64_t g_calls, g_hits, g_miss[M_N], g_ineligible[S_N], g_adds, g_epochs;
enum Ev { E_LOAD, E_UNLOAD, E_OPTION, E_RESIZE, E_THREAD, E_N };
static const char* const kEvName[E_N] = { "load", "unload", "option", "resize", "other_thread" };
static uint64_t g_evCalls[E_N], g_evBumps[E_N];
static uint64_t g_vItems, g_vDiffer, g_vRefills;
static int g_vFirstOff = -1;
static bool g_vArm;                                         // verify: inside a stock refill the memo would have skipped

static inline uint32_t slot_of(const uint8_t* node) {
    uint64_t x = (uint64_t)node >> 4;
    x ^= x >> 17; x *= 0x9E3779B97F4A7C15ull;
    return (uint32_t)(x >> 50) & (kSlots - 1);
}
static bool read_fp_raw(const uint8_t* node, Fp& f) {
    memset(&f, 0, sizeof(f));
    f.flags = *(const uint32_t*)(node + 0xD0);
    f.epoch = (uint32_t)g_epoch;
    const uint8_t* m = *(const uint8_t* const*)(node + 0xC0);
    const uint8_t* model = *(const uint8_t* const*)(node + 0x1A8);
    if (!m || !model) return false;
    f.mat = m;
    f.ctxB = *(const void* const*)(m + 0x258); f.ctxE = *(const void* const*)(m + 0x260); f.built = *(const uint8_t*)(m + 0x2B0);
    f.model = model;
    f.jointsB = *(const void* const*)(model + 0x1D8); f.jointsE = *(const void* const*)(model + 0x1E0);
    f.bones = *(const void* const*)(model + 0x1F0);
    return true;
}
static bool read_fp(const uint8_t* node, Fp& f) {
    __try { return read_fp_raw(node, f); } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static inline bool fp_eq(const Fp& a, const Fp& b) {
    return a.flags == b.flags && a.epoch == b.epoch && a.mat == b.mat && a.ctxB == b.ctxB && a.ctxE == b.ctxE && a.built == b.built &&
           a.model == b.model && a.jointsB == b.jointsB && a.jointsE == b.jointsE && a.bones == b.bones;
}
// eligible for the memo (S_N = yes); exceptions handled by the caller
static Skip eligible_raw(const uint8_t* node, uint64_t cell, const uint8_t* key, uint64_t mode) {
    if ((uint32_t)mode != 0x0C) return S_MODE;              // (an int in a 64-bit stack slot)
    if (!node[0x111] || !node[0xA4] || node[0xA5]) return S_NOT_QUEUED;
    if ((uint32_t)cell != *(const uint32_t*)(node + 0x98) || key != node + 0xD8) return S_CELL_KEY;
    if (*(const int*)(node + 0x90) != 9) return S_TYPE;
    if (*(const int*)(node + 0x114) != 1) return S_RMODE;
    return S_N;
}
static Skip eligible(const uint8_t* node, uint64_t cell, const uint8_t* key, uint64_t mode) {
    __try { return eligible_raw(node, cell, key, mode); } __except (EXCEPTION_EXECUTE_HANDLER) { return S_READ; }
}

static void hk_refill(void* q, uint8_t* node, uint64_t cell, uint8_t* key, uint64_t mode) {
    g_calls++;
    if (!g_tid) g_tid = GetCurrentThreadId();
    Skip s = GetCurrentThreadId() == g_tid ? eligible(node, cell, key, mode) : S_THREAD;
    Fp fp;
    if (s == S_N && !read_fp(node, fp)) s = S_READ;
    if (s == S_THREAD) { InterlockedIncrement(&g_epoch); g_evBumps[E_THREAD]++; }   // a refill elsewhere: drop every entry
    if (s != S_N) { g_ineligible[s]++; g_refillOrig(q, node, cell, key, mode); return; }
    Entry& e = g_tab[slot_of(node)];
    if (e.node == node && fp_eq(e.fp, fp)) {
        g_hits++;
        if (g_mode != 2) return;                            // the bytes this refill would write are already there
        g_vRefills++;
        g_vArm = true;
        g_refillOrig(q, node, cell, key, mode);
        g_vArm = false;
        return;
    }
    g_miss[e.node != node ? M_NEW : (e.fp.epoch != fp.epoch ? M_EPOCH : M_CHANGED)]++;
    g_refillOrig(q, node, cell, key, mode);
    // armed by this stock refill, with the inputs as it left them (its context-list getter may build the list lazily)
    Fp after;
    if (read_fp(node, after) && after.epoch == fp.epoch) { e.node = node; e.fp = after; }
    else if (e.node == node) e.node = nullptr;
}
static uint64_t hk_qadd(uint64_t q, uint64_t node, uint64_t c, uint64_t d) {
    g_adds++;
    if (GetCurrentThreadId() == g_tid || !g_tid) {
        Entry& e = g_tab[slot_of((const uint8_t*)node)];
        if (e.node == (const uint8_t*)node) e.node = nullptr;   // its full fill is the other writer: re-arm after the next stock refill
    } else {
        InterlockedIncrement(&g_epoch);                     // (another thread: drop everything rather than touch the table)
    }
    return g_qAddOrig(q, node, c, d);
}
// bytes of a queue item nobody reads: each constant entry (+0x68 + 0x18 k) is { +0 type BYTE, +4 count, +8 pointer,
// +0x10 location } and the fill stores the type as an int and the location as a qword whose upper bytes are whatever
// was on its stack (VoxelMesh fill 0x1309620; read back by the draws 0x1294F70 / 0x1293B60 as byte / u32 / ptr / u32),
// so they differ between any two stock fills
static inline bool padding(int i) {
    if (i < 0x68) return false;
    const int k = (i - 0x68) % 0x18;
    return (k >= 1 && k <= 3) || k >= 0x14;
}
static uint64_t hk_fill(void* sm, uint8_t* node, uint8_t* item, uint64_t ctx, uint64_t mode) {
    if (!g_vArm || GetCurrentThreadId() != g_tid) return g_fillOrig(sm, node, item, ctx, mode);
    uint8_t before[0xB0];
    bool ok = true;
    __try { memcpy(before, item, sizeof(before)); } __except (EXCEPTION_EXECUTE_HANDLER) { ok = false; }
    const uint64_t r = g_fillOrig(sm, node, item, ctx, mode);
    if (!ok) return r;
    g_vItems++;
    int off = -1;
    __try { for (int i = 0; i < 0xB0; i++) if (before[i] != item[i] && !padding(i)) { off = i; break; } } __except (EXCEPTION_EXECUTE_HANDLER) { off = -2; }
    if (off != -1) {
        g_vDiffer++;
        if (g_vFirstOff == -1) g_vFirstOff = off;
        if (g_vDiffer <= 10) {
            int type = -1, rmode = -1;
            __try { type = *(const int*)(node + 0x90); rmode = *(const int*)(node + 0x114); } __except (EXCEPTION_EXECUTE_HANDLER) {}
            logf("refill_memo verify: MISMATCH node %p type %d render mode %d ctx %d: item byte +0x%X changed (%02X -> %02X)",
                 node, type, rmode, (int)(int8_t)(uint8_t)ctx, off, off >= 0 ? before[off] : 0, off >= 0 ? item[off] : 0);
        }
    }
    return r;
}
static void bump(Ev ev) { InterlockedIncrement(&g_epoch); g_epochs++; g_evBumps[ev]++; }
// a load / unload bumps unless the resource is known not to feed the fill: Material 4, Code 5, Shader 6, Pipeline 9
// and ShaderState 13 bump, and so does anything not resolvable
static void res_event(Ev ev, uint32_t handle) {
    g_evCalls[ev]++;
    int type = -1;
    if (g_resolveRes) {
        __try {
            uint8_t* rm = *(uint8_t**)(g_eng + kRvaResMan);
            uint8_t* res = rm ? g_resolveRes(rm, handle) : nullptr;
            if (res) type = *(const int*)(res + 8);
        } __except (EXCEPTION_EXECUTE_HANDLER) { type = -1; }
    }
    if (type == -1 || type == 4 || type == 5 || type == 6 || type == 9 || type == 13) bump(ev);
}
static uint64_t hk_load(uint64_t h, uint64_t data, uint64_t size, uint64_t d) {
    res_event(E_LOAD, (uint32_t)h);
    const uint64_t r = g_loadOrig(h, data, size, d);
    res_event(E_LOAD, (uint32_t)h);                         // (and after: entries armed during the load are dropped too)
    return r;
}
static uint64_t hk_unld(uint64_t h, uint64_t b, uint64_t c, uint64_t d) { res_event(E_UNLOAD, (uint32_t)h); return g_unldOrig(h, b, c, d); }
static uint64_t hk_rsz(uint64_t p, uint64_t w, uint64_t h, uint64_t d) { g_evCalls[E_RESIZE]++; bump(E_RESIZE); return g_rszOrig(p, w, h, d); }
// an option call bumps when the engine config's first 0x100 bytes changed (the combination flag +0x19 among them), or
// when they cannot be read
static uint64_t hk_opt(uint8_t* cfg, int opt, float v) {
    g_evCalls[E_OPTION]++;
    uint8_t before[0x100], after[0x100]; bool ok = cfg != nullptr;
    if (ok) { __try { memcpy(before, cfg, sizeof(before)); } __except (EXCEPTION_EXECUTE_HANDLER) { ok = false; } }
    const uint64_t r = g_optOrig(cfg, opt, v);
    if (ok) { __try { memcpy(after, cfg, sizeof(after)); } __except (EXCEPTION_EXECUTE_HANDLER) { ok = false; } }
    if (!ok || memcmp(before, after, sizeof(before)) != 0) bump(E_OPTION);
    return r;
}

static void summary(FILE* f) {
    if (!g_feat.refillMemo) return;
    fprintf(f, "rm_mode\t%s\nrm_active\t%d\nrm_calls\t%llu\nrm_hits\t%llu\nrm_adds\t%llu\nrm_epochs\t%llu\n", g_mode == 2 ? "verify" : "skip",
            g_refillOrig && g_tab ? 1 : 0, (unsigned long long)g_calls, (unsigned long long)g_hits, (unsigned long long)g_adds, (unsigned long long)g_epochs);
    for (int i = 0; i < M_N; i++) fprintf(f, "rm_miss_%s\t%llu\n", kMissName[i], (unsigned long long)g_miss[i]);
    for (int i = 0; i < S_N; i++) fprintf(f, "rm_ineligible_%s\t%llu\n", kSkipName[i], (unsigned long long)g_ineligible[i]);
    for (int i = 0; i < E_N; i++)
        fprintf(f, "rm_epoch_%s_calls\t%llu\nrm_epoch_%s_bumps\t%llu\n", kEvName[i], (unsigned long long)g_evCalls[i], kEvName[i], (unsigned long long)g_evBumps[i]);
    if (g_mode == 2)
        fprintf(f, "rm_verify_refills\t%llu\nrm_verify_items\t%llu\nrm_verify_differ\t%llu\nrm_verify_first_offset\t%d\n", (unsigned long long)g_vRefills,
                (unsigned long long)g_vItems, (unsigned long long)g_vDiffer, g_vFirstOff);
}
static void install(uint8_t* eng) {
    g_mode = g_feat.refillMemo;
    g_eng = eng;
    if (g_feat.fowSkip || g_feat.fowProbe) { logf("refill_memo: OFF (fow_probe / fow_skip hook the same epoch sites)"); return; }
    if (!memcmp(eng + kRvaResolveRes, kResolveResHead, sizeof(kResolveResHead))) g_resolveRes = (resolve_res_t)(eng + kRvaResolveRes);
    else logf("refill_memo: resource lookup 0x123F430 not as expected: every load / unload bumps the epoch");
    struct H { const Site* s; void* d; void** o; } epochs[] = {
        { &kSiteLoad, (void*)hk_load, (void**)&g_loadOrig }, { &kSiteUnld, (void*)hk_unld, (void**)&g_unldOrig },
        { &kSiteOpt, (void*)hk_opt, (void**)&g_optOrig }, { &kSiteRsz, (void*)hk_rsz, (void**)&g_rszOrig } };
    g_tab = (Entry*)VirtualAlloc(nullptr, sizeof(Entry) * kSlots, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!g_tab) { logf("refill_memo: OFF (no memory for the table)"); return; }
    // the epoch and queue-add hooks first: the refill fast path goes live last, only when they all are in
    for (H& h : epochs) install_hook(eng + h.s->rva, h.s->expect, h.s->stolen, h.d, h.s->name, h.o);
    install_hook(eng + kSiteQAdd.rva, kSiteQAdd.expect, kSiteQAdd.stolen, (void*)hk_qadd, kSiteQAdd.name, (void**)&g_qAddOrig);
    if (!g_loadOrig || !g_unldOrig || !g_optOrig || !g_rszOrig || !g_qAddOrig) {
        logf("refill_memo: OFF (an epoch / queue-add hook did not install; the ones that did only count)"); return;
    }
    if (g_mode == 2) {
        install_hook(eng + kSiteFill.rva, kSiteFill.expect, kSiteFill.stolen, (void*)hk_fill, kSiteFill.name, (void**)&g_fillOrig);
        if (!g_fillOrig) { logf("refill_memo: OFF (verify: the fill dispatch hook did not install)"); return; }
    }
    install_hook(eng + kSiteRefill.rva, kSiteRefill.expect, kSiteRefill.stolen, (void*)hk_refill, kSiteRefill.name, (void**)&g_refillOrig);
    logf("refill_memo: %s (%s; table %u slots, %zu KB)", g_refillOrig ? "ON" : "OFF (refill hook not installed)",
         g_mode == 2 ? "verify: nothing skipped, every refill the memo would skip is byte-compared" : "skip unchanged queue-item refills",
         kSlots, sizeof(Entry) * kSlots / 1024);
}

}  // namespace rmemo

static void rm_summary(FILE* f) { rmemo::summary(f); }

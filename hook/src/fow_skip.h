// fow_skip.h - the fog-of-war render: change tracking (fow_probe) and an exact skip (fow_skip), 1.1 item 24
// (docs\fow_skip_item24.md). Both off by default.
//
//   fow_probe=1   track every input of the fog-of-war render and count the frames in which none changed; render as stock
//   fow_skip=1    on such a frame the render is not run: FogOfWarRT keeps the previous picture (the same pixels); a real
//                 render at least every kRefreshFrames FoW frames as a safety net
//   fow_skip=2    verify: such frames render anyway; the RT is read back before and after and the frames that differ are
//                 counted (any difference = the change tracking is incomplete)
//
// The FoW render 0x888610 (HordeRenderer, this in rsi) sets its ortho camera from the main camera, then calls
// h3dRender(camera, "pipelines/fow.pipeline.xml") at 0x888C3B: Clear, DrawGeometry scene 0 context HEIGHT (terrain,
// trees, buildings, construction height maps), DrawGeometry FOW_RT_EXPLORED (the explored-region instance node in the
// camera's scene). That call is redirected here (patch_call, `mov r8, rsi` stub). Inputs and how each is tracked:
//   camera / target   byte compare with the last real render: camera abs matrix, viewport + ortho planes + output +
//                     occlusion + ortho flag block, output texture; camera + pipeline handles, renderer resolution, RT
//                     width / height and RT parameter (occlusion on = always render)
//   scene nodes       hooks on every path a node enters / leaves / changes in a render queue: gsg node update 0x127D4B0
//                     (every updated node, after its abs transform; flags and transforms mark the subtree dirty),
//                     queue change 0x125CC50 (old and new key material), voxel-mesh queue removal 0x125CBE0, gsg
//                     removal 0x1276D00, gsg add 0x1267D30. A node counts when its scene is drawn by the FoW pipeline and
//                     its material (node +0xC0, key +0xD8, the old key) has a drawn context, or it is a VoxelModelNode
//                     with joints (skinning: its bones change its meshes' vertices) above such a mesh. Lazy updates are
//                     flushed first (update_nodes 0x127DA40 of the drawn scenes, as the render's own scene query does).
//   explored region   the setter 0x88C450 (any call), h3dUnmapNodeParamV 0x1235DE0 on a drawn node
//   uniforms          global uniform setter 0x129F290: the names the FoW shaders declare (fow_track_core.h), by value
//   resources         h3dLoadResource / h3dUnloadResource of materials, shaders, code, pipelines, states, geometry
//   other             h3dResizePipelineBuffers, EngineConfig::setOption (config bytes before / after)
// Anything not known (contexts not seen yet, unbuilt material context list, unreadable node) counts as a change.
// Included by stonehearth_expanded.cpp after render_probe.h (install_hook, patch_call, logf, open_run_file, rprobe label
// and window). The decision / compare / statistics: fow_track_core.h (offline test hook\test\fow_track_test.cpp).
#include "fow_track_core.h"

namespace fows {
using namespace fowt;

static const uint32_t kRefreshFrames = 120;                // skip mode: a real render at least every 120 FoW frames
static const uint32_t kRvaRenderCall = 0x888C3B, kRvaRenderThunk = 0x5671C, kRvaH3dRender = 0x12347D0;
static const uint32_t kRvaSceneMan = 0x3965A70, kRvaResMan = 0x3965A78, kRvaResolveNode = 0x12787B0, kRvaResolveRes = 0x123F430;
static const uint32_t kRvaUpdateNodes = 0x127DA40, kRvaModelVtLea = 0x130B3C4, kRvaModelVt = 0x1CFD060;

// hooked (16 bytes checked; stolen = whole instructions, none RIP-relative)
static const Site kSiteUpd = { 0x127D4B0, {0x48,0x8B,0xC4,0x55,0x57,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x68,0x88,0x48}, 5, "gsg node update (fow)" };
static const Site kSiteSuper = { 0x12726C0, {0x48,0x8B,0xC4,0x48,0x89,0x50,0x10,0x48,0x89,0x48,0x08,0x55,0x56,0x57,0x41,0x54}, 7, "supernode key change (fow)" };
static const Site kSiteQChg = { 0x125CC50, {0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x30,0x80,0xBA,0x11,0x01,0x00,0x00}, 6, "render queue change (fow)" };
static const Site kSiteQRem = { 0x125CBE0, {0x40,0x53,0x48,0x83,0xEC,0x20,0x80,0xBA,0xA4,0x00,0x00,0x00,0x00,0x4C,0x8D,0x82}, 6, "voxel mesh queue removal (fow)" };
static const Site kSiteRem = { 0x1276D00, {0x40,0x55,0x56,0x57,0x48,0x8D,0x6C,0x24,0xA0,0x48,0x81,0xEC,0x60,0x01,0x00,0x00}, 9, "gsg node removal (fow)" };
static const Site kSiteAdd = { 0x1267D30, {0x40,0x55,0x56,0x57,0x48,0x83,0xEC,0x60,0x48,0xC7,0x44,0x24,0x30,0xFE,0xFF,0xFF}, 8, "gsg node add (fow)" };
static const Site kSiteUnmap = { 0x1235DE0, {0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x20,0x8B,0xFA,0x41,0x8B,0xD8,0x8B}, 6, "h3dUnmapNodeParamV (fow)" };
static const Site kSiteExpl = { 0x88C450, {0x48,0x8B,0xC4,0x55,0x56,0x57,0x41,0x56,0x41,0x57,0x48,0x8D,0x68,0xA1,0x48,0x81}, 5, "explored region setter (fow)" };
static const Site kSiteUni = { 0x129F290, {0x48,0x8B,0xC4,0x55,0x48,0x8D,0x68,0xA9,0x48,0x81,0xEC,0xE0,0x00,0x00,0x00,0x48}, 8, "global uniform setter (fow)" };
static const Site kSiteRsz = { 0x12349B0, {0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x20,0x8B,0xFA,0x41,0x8B,0xD8,0x8B}, 6, "h3dResizePipelineBuffers (fow)" };
static const Site kSiteLoad = { 0x12334C0, {0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x74,0x24,0x10,0x57,0x48,0x83,0xEC,0x20,0x48}, 5, "h3dLoadResource (fow)" };
static const Site kSiteUnld = { 0x1235D90, {0x48,0x83,0xEC,0x28,0x8B,0xD1,0x48,0x8B,0x0D,0xDB,0xFC,0x72,0x02,0xE8,0xFE,0x32}, 6, "h3dUnloadResource (fow)" };
static const Site kSiteOpt = { 0x122D6B0, {0x48,0x89,0x5C,0x24,0x18,0x57,0x48,0x83,0xEC,0x30,0x8D,0x5A,0xFF,0x0F,0x29,0x74}, 6, "EngineConfig::setOption (fow)" };
static const Site kSiteDraw = { 0x1295250, {0x48,0x8B,0xC4,0x44,0x89,0x48,0x20,0x4C,0x89,0x40,0x18,0x48,0x89,0x48,0x08,0x55}, 7, "drawRenderables (fow contexts)" };
static const Site* const kSites[] = { &kSiteUpd, &kSiteSuper, &kSiteQChg, &kSiteQRem, &kSiteRem, &kSiteAdd, &kSiteUnmap, &kSiteExpl, &kSiteUni,
                                      &kSiteRsz, &kSiteLoad, &kSiteUnld, &kSiteOpt, &kSiteDraw };
// called, not hooked (checked)
static const uint8_t kUpdateNodesHead[16] = {0x40,0x57,0x48,0x83,0xEC,0x40,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48};
static const uint8_t kResolveNodeHead[13] = {0x40,0x53,0x48,0x83,0xEC,0x20,0x8B,0xDA,0xE8,0x9E,0x11,0xE0,0xFE};
static const uint8_t kResolveResHead[16] = {0x48,0x89,0x5C,0x24,0x08,0x48,0x8B,0xD9,0x89,0x54,0x24,0x10,0x48,0xB9,0xB3,0x01};
// the FoW render keeps the HordeRenderer in rsi up to the call: `mov rsi, rcx` (0x888665), `mov r9d, [rsi+0C8h]` (0x888C1F),
// then `mov edx, edi; mov ecx, [r13+40h]; call h3dRender-thunk` (0x888C35)
static const uint8_t kMovRsi[3] = {0x48,0x8B,0xF1};
static const uint8_t kUseRsi[7] = {0x44,0x8B,0x8E,0xC8,0x00,0x00,0x00};
static const uint8_t kCallSeq[6] = {0x8B,0xD7,0x41,0x8B,0x4D,0x40};

typedef uint64_t (*render_t)(uint64_t cam, uint64_t pipe);
typedef uint64_t (*gen5_t)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t);
typedef uint64_t (*uni_t)(uint64_t r, const char* name, int type, const void* data, int cnt);
typedef uint64_t (*opt_t)(uint8_t* cfg, int opt, float v);
typedef uint64_t (*draw_t)(uint64_t r, uint64_t scene, uint64_t queue, uint64_t mode, const EngString* ctxName, uint64_t ctxId, uint64_t lod);
typedef void (*update_nodes_t)(void* scene);
typedef uint8_t* (*resolve_node_t)(void* sm, int handle);
typedef uint8_t* (*resolve_res_t)(void* rm, uint32_t handle);

static uint8_t* g_eng;
static bool g_on;
static int g_mode = MODE_PROBE;
static volatile DWORD g_tid;                               // the render thread (first caller of the FoW render)
static volatile LONG g_pending;                            // reason bits since the last decision (any thread)
static bool g_inRender, g_inExplSetter;                    // render thread
static render_t g_render;
static gen4_t g_updOrig, g_superOrig, g_qRemOrig, g_remOrig, g_addOrig, g_unmapOrig, g_explOrig, g_rszOrig, g_loadOrig, g_unldOrig;
static gen5_t g_qChgOrig;
static uni_t g_uniOrig;
static opt_t g_optOrig;
static draw_t g_drawOrig;
static update_nodes_t g_updateNodes;
static resolve_node_t g_resolveNode;
static resolve_res_t g_resolveRes;
static void* g_vtModel;

static State g_st;
static IdSet g_ctx, g_scenes;                              // contexts / scenes the FoW pipeline drew (render thread)
static bool g_ctxKnown;
static char g_ctxNames[160];                               // for the log / summary
static GLint g_fbo = -1, g_vp[4];                          // verify: the FoW target as bound during the draw
static GLint g_samples = -1;
static std::vector<float> g_bufA, g_bufB;

// statistics: g_row (render thread), g_run / g_win (under g_lock; the summary thread reads them)
static Stats g_row, g_run, g_win;
static SRWLOCK g_lock = SRWLOCK_INIT;
static int64_t g_rowStart, g_seenWinStart;
static unsigned g_rows;
static FILE* g_tsv;
static uint64_t g_nodeEvents, g_nodeChecked, g_nodeRelevant, g_skinScans;   // render thread (row; reset per row)
static uint64_t g_runNodeEvents, g_runNodeRelevant;
static volatile LONG64 g_otherThreadEvents, g_otherRenders, g_explCalls, g_uniSets, g_resEvents, g_optEvents, g_unknownNodes;
static int g_mismatchLogged;
static uint32_t g_relevantType[64];                        // node type (+0x90) of nodes that flagged R_NODE (render thread)

static int64_t qnow() { LARGE_INTEGER t; QueryPerformanceCounter(&t); return t.QuadPart; }
static double tk_ms(int64_t t) { return (double)t * 1000.0 / (double)g_qpf.QuadPart; }

static void flag(uint32_t bits, bool renderThread) {
    if (!renderThread) { bits |= R_THREAD; InterlockedIncrement64(&g_otherThreadEvents); }
    if (((uint32_t)g_pending & bits) == bits) return;
    InterlockedOr(&g_pending, (LONG)bits);
}

// ---------------------------------------------------------------- engine reads (SEH-guarded by the callers)
static uint8_t* node_of(int h) {                           // client_perf.h node_of: the table index is checked first
    uint8_t* sm = *(uint8_t**)(g_eng + kRvaSceneMan);
    if (!sm || h <= 0) return nullptr;
    uint8_t** b = *(uint8_t***)sm;
    uint8_t** e = *(uint8_t***)(sm + 8);
    size_t idx = (uint32_t)h >> 26;
    if (!b || e < b || idx >= (size_t)(e - b) || !b[idx]) return nullptr;
    return g_resolveNode(sm, h);
}
static void* scene_by_id(int id) {                         // SceneManager +0: vector<Scene*> (0x1278DF0 returns [handle >> 26])
    uint8_t* sm = *(uint8_t**)(g_eng + kRvaSceneMan);
    if (!sm || id < 0) return nullptr;
    uint8_t** b = *(uint8_t***)sm;
    uint8_t** e = *(uint8_t***)(sm + 8);
    if (!b || e < b || (size_t)id >= (size_t)(e - b)) return nullptr;
    return b[id];
}
// 1 = a material with a drawn context (or not known), 0 = a material without one, -1 = not a material resource
static int mat_relevant(const uint8_t* m) {
    if (*(const int*)(m + 8) != 4) return -1;              // Resource +8 = type (4 = Material)
    const bool built = *(const uint8_t*)(m + 0x2B0) != 0;
    const uint8_t* b = *(const uint8_t* const*)(m + 0x258);
    const uint8_t* e = *(const uint8_t* const*)(m + 0x260);
    if (built && (e < b)) return 1;
    return ctx_list_relevant(g_ctx, built, b, built ? (size_t)(e - b) : 0) ? 1 : 0;
}
static bool renderable_relevant(const uint8_t* n, const uint8_t* oldKeyMat) {
    const uint8_t* mats[3] = { *(const uint8_t* const*)(n + 0xC0), *(const uint8_t* const*)(n + 0xD8), oldKeyMat };
    for (const uint8_t* m : mats) {
        if (!m) continue;
        if (mat_relevant(m) != 0) return true;             // relevant, or a pointer that is not a material: unknown
    }
    return false;                                          // no material: in no context bucket, never drawn
}
// a VoxelModelNode's joints feed its meshes' bones (VoxelModelNode::onPostUpdate copies them): any drawn-context mesh
// below it (4 levels, 256 nodes; more = relevant) makes its update relevant
static bool subtree_relevant(const uint8_t* n) {
    g_skinScans++;
    const uint8_t* stack[64]; int depth[64]; int sp = 0, seen = 0;
    stack[sp] = n; depth[sp++] = 0;
    while (sp) {
        const uint8_t* x = stack[--sp]; const int d = depth[sp];
        const uint8_t* const* cb = *(const uint8_t* const* const*)(x + 0x130);
        const uint8_t* const* ce = *(const uint8_t* const* const*)(x + 0x138);
        if (ce < cb || ce - cb > 4096) return true;
        for (const uint8_t* const* c = cb; c < ce; c++) {
            if (++seen > 256) return true;
            const uint8_t* ch = *c;
            if (!ch) continue;
            if (*(const uint8_t*)(ch + 0x111) && renderable_relevant(ch, nullptr)) return true;
            if (d + 1 < 4) { if (sp >= 64) return true; stack[sp] = ch; depth[sp++] = d + 1; }
        }
    }
    return false;
}
// 1 = relevant, 0 = not; unreadable = relevant
static int node_relevant(const uint8_t* n, const uint8_t* oldKeyMat) {
    __try {
        const uint32_t h = *(const uint32_t*)(n + 0x94);
        if (g_scenes.known() && !g_scenes.has((int)(h >> 26))) return 0;
        if (!*(const uint8_t*)(n + 0x111)) {               // not renderable: only a skinned model matters
            if (*(void* const*)n != g_vtModel) return 0;
            if (*(const uint64_t*)(n + 0x1D8) == *(const uint64_t*)(n + 0x1E0)) return 0;   // no joints
            return subtree_relevant(n) ? 1 : 0;
        }
        return renderable_relevant(n, oldKeyMat) ? 1 : 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) { InterlockedIncrement64(&g_unknownNodes); return 1; }
}
// One update reaches three hooks in a row (gsg update, supernode, queue change) with the same node and materials: the
// last answer is kept for exactly that (node, +0xC0, key material, old key material, drawn sets) and reset every frame.
static const uint8_t *g_memoNode, *g_memoC0, *g_memoK0, *g_memoOld;
static int g_memoStamp = -1, g_memoRes;
static void node_event(const uint8_t* n, const uint8_t* oldKeyMat) {
    if (!g_on || !g_tid || !n) return;                     // before the first FoW render: its first render is forced (init)
    const bool rt = GetCurrentThreadId() == g_tid;
    if (rt) g_nodeEvents++;
    if ((uint32_t)g_pending & R_NODE) return;              // this frame renders anyway
    int res;
    if (rt) {
        const uint8_t *c0 = nullptr, *k0 = nullptr;
        __try { c0 = *(const uint8_t* const*)(n + 0xC0); k0 = *(const uint8_t* const*)(n + 0xD8); }
        __except (EXCEPTION_EXECUTE_HANDLER) { InterlockedIncrement64(&g_unknownNodes); flag(R_NODE, true); return; }
        const int stamp = g_ctx.n * 64 + g_scenes.n * 2 + (g_ctx.overflow || g_scenes.overflow ? 1 : 0);
        if (n == g_memoNode && c0 == g_memoC0 && k0 == g_memoK0 && oldKeyMat == g_memoOld && stamp == g_memoStamp) res = g_memoRes;
        else {
            g_nodeChecked++;
            res = node_relevant(n, oldKeyMat);
            g_memoNode = n; g_memoC0 = c0; g_memoK0 = k0; g_memoOld = oldKeyMat; g_memoStamp = stamp; g_memoRes = res;
        }
    } else res = node_relevant(n, oldKeyMat);
    if (!res) return;
    if (rt) {
        g_nodeRelevant++;
        __try { g_relevantType[*(const uint32_t*)(n + 0x90) & 63]++; } __except (EXCEPTION_EXECUTE_HANDLER) {}
    }
    flag(R_NODE, rt);
}

// ---------------------------------------------------------------- hooks
static uint64_t hk_upd(uint64_t gsg, uint64_t node, uint64_t c, uint64_t d) { node_event((const uint8_t*)node, nullptr); return g_updOrig(gsg, node, c, d); }
static uint64_t hk_qchg(uint64_t cache, uint64_t node, uint64_t grid, uint64_t key, uint64_t mode) {
    const uint8_t* oldMat = nullptr;
    if (g_on && key) { __try { oldMat = *(const uint8_t* const*)key; } __except (EXCEPTION_EXECUTE_HANDLER) { oldMat = nullptr; } }
    node_event((const uint8_t*)node, oldMat);
    return g_qChgOrig(cache, node, grid, key, mode);
}
// supernode bookkeeping 0x12726C0(supernodes, node, grid, key*): key changes of nodes merged into a supernode take this
// path instead of the queue change (old key in key*)
static uint64_t hk_super(uint64_t sn, uint64_t node, uint64_t grid, uint64_t key) {
    const uint8_t* oldMat = nullptr;
    if (g_on && key) { __try { oldMat = *(const uint8_t* const*)key; } __except (EXCEPTION_EXECUTE_HANDLER) { oldMat = nullptr; } }
    node_event((const uint8_t*)node, oldMat);
    return g_superOrig(sn, node, grid, key);
}
static uint64_t hk_qrem(uint64_t cache, uint64_t node, uint64_t c, uint64_t d) { node_event((const uint8_t*)node, nullptr); return g_qRemOrig(cache, node, c, d); }
static uint64_t hk_rem(uint64_t gsg, uint64_t node, uint64_t c, uint64_t d) { node_event((const uint8_t*)node, nullptr); return g_remOrig(gsg, node, c, d); }
static uint64_t hk_add(uint64_t gsg, uint64_t node, uint64_t c, uint64_t d) { node_event((const uint8_t*)node, nullptr); return g_addOrig(gsg, node, c, d); }
static uint64_t hk_unmap(uint64_t h, uint64_t p, uint64_t cnt, uint64_t d) {
    if (g_on && g_tid && !g_inExplSetter) {
        const bool rt = GetCurrentThreadId() == g_tid;
        uint8_t* n = nullptr;
        __try { n = node_of((int)h); } __except (EXCEPTION_EXECUTE_HANDLER) { n = nullptr; }
        if (n && node_relevant(n, nullptr)) flag(R_EXPLORED, rt);
    }
    return g_unmapOrig(h, p, cnt, d);
}
static uint64_t hk_expl(uint64_t self, uint64_t region, uint64_t c, uint64_t d) {
    if (!g_on) return g_explOrig(self, region, c, d);
    InterlockedIncrement64(&g_explCalls);
    const bool rt = !g_tid || GetCurrentThreadId() == g_tid;
    flag(R_EXPLORED, rt);
    g_inExplSetter = rt;
    uint64_t r = g_explOrig(self, region, c, d);
    g_inExplSetter = false;
    return r;
}
struct UniSlot { char name[32]; float last[16]; int lastN; };
static UniSlot g_uni[16]; static int g_uniN;
static uint64_t hk_uni(uint64_t r, const char* name, int type, const void* data, int cnt) {
    if (g_on) {
        bool rel = true;
        __try { rel = uniform_relevant(name); } __except (EXCEPTION_EXECUTE_HANDLER) { rel = true; }
        if (rel) {
            InterlockedIncrement64(&g_uniSets);
            const bool rt = g_tid && GetCurrentThreadId() == g_tid;
            int changed = 1;
            if (rt && name) {                              // value slots are render-thread only
                UniSlot* s = nullptr;
                for (int i = 0; i < g_uniN; i++) if (!strcmp(g_uni[i].name, name)) { s = &g_uni[i]; break; }
                if (!s && g_uniN < 16 && strlen(name) < sizeof(s->name)) { s = &g_uni[g_uniN++]; strcpy_s(s->name, name); s->lastN = -1; }
                if (s) { __try { changed = uniform_changed(type, (const float*)data, cnt, s->last, s->lastN); } __except (EXCEPTION_EXECUTE_HANDLER) { changed = 1; s->lastN = -1; } }
            }
            if (changed) flag(R_UNIFORM, rt || !g_tid);
        }
    }
    return g_uniOrig(r, name, type, data, cnt);
}
static uint64_t hk_rsz(uint64_t pipe, uint64_t w, uint64_t h, uint64_t d) {
    if (g_on) flag(R_RESIZE, !g_tid || GetCurrentThreadId() == g_tid);
    return g_rszOrig(pipe, w, h, d);
}
static void res_event(uint32_t handle) {
    if (!g_on) return;
    int type = -1;
    __try {
        uint8_t* rm = *(uint8_t**)(g_eng + kRvaResMan);
        uint8_t* res = rm ? g_resolveRes(rm, handle) : nullptr;
        if (res) type = *(const int*)(res + 8);
    } __except (EXCEPTION_EXECUTE_HANDLER) { type = -1; }
    // 2 Geometry, 4 Material, 5 Code, 6 Shader, 9 Pipeline, 10 VoxelGeometry, 11 InstanceNodeGeometry, 13 ShaderState;
    // unknown = counts. Textures, sounds, fonts, particles: not read by the FoW pass.
    if (type == -1 || type == 2 || type == 4 || type == 5 || type == 6 || type == 9 || type == 10 || type == 11 || type == 13) {
        InterlockedIncrement64(&g_resEvents);
        flag(R_RESOURCE, !g_tid || GetCurrentThreadId() == g_tid);
    }
}
static uint64_t hk_load(uint64_t h, uint64_t data, uint64_t size, uint64_t d) { res_event((uint32_t)h); return g_loadOrig(h, data, size, d); }
static uint64_t hk_unld(uint64_t h, uint64_t b, uint64_t c, uint64_t d) { res_event((uint32_t)h); return g_unldOrig(h, b, c, d); }
static uint64_t hk_opt(uint8_t* cfg, int opt, float v) {
    if (!g_on || !cfg) return g_optOrig(cfg, opt, v);
    uint8_t before[0x40], after[0x40]; bool ok = true;
    __try { memcpy(before, cfg, sizeof(before)); } __except (EXCEPTION_EXECUTE_HANDLER) { ok = false; }
    uint64_t r = g_optOrig(cfg, opt, v);
    if (ok) { __try { memcpy(after, cfg, sizeof(after)); } __except (EXCEPTION_EXECUTE_HANDLER) { ok = false; } }
    if (!ok || memcmp(before, after, sizeof(before)) != 0) {
        InterlockedIncrement64(&g_optEvents);
        flag(R_OPTION, !g_tid || GetCurrentThreadId() == g_tid);
    }
    return r;
}
// drawRenderables(renderer, sceneId, queue, mode, std::string* context, contextId, lod): inside our real FoW render,
// record which scenes / contexts the FoW pipeline draws (and, verify mode, the bound target + viewport)
static void ctx_name(const EngString* s, char* out, size_t n) {
    __try {
        const char* p = es_data(s);
        size_t k = 0;
        for (; k < n - 1 && k < s->size && p[k]; k++) out[k] = p[k];
        out[k] = 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) { strcpy_s(out, n, "?"); }
}
static uint64_t hk_draw(uint64_t r, uint64_t scene, uint64_t queue, uint64_t mode, const EngString* ctxName, uint64_t ctxId, uint64_t lod) {
    if (g_inRender && GetCurrentThreadId() == g_tid) {
        const int id = (int)(int8_t)(uint8_t)ctxId;
        const bool newCtx = !g_ctx.has(id);
        g_ctx.add(id); g_scenes.add((int)(uint32_t)scene);
        if (newCtx) {
            char nm[40] = "?";
            if (ctxName) ctx_name(ctxName, nm, sizeof(nm));
            size_t o = strlen(g_ctxNames);
            if (o + strlen(nm) + 16 < sizeof(g_ctxNames)) sprintf_s(g_ctxNames + o, sizeof(g_ctxNames) - o, "%s%s=%d@scene%d", o ? " " : "", nm, id, (int)(uint32_t)scene);
        }
        if (g_mode == MODE_VERIFY) {
            GLint fb = 0; glGetIntegerv(0x8CA6, &fb);      // GL_DRAW_FRAMEBUFFER_BINDING
            g_fbo = fb; glGetIntegerv(GL_VIEWPORT, g_vp);
            glGetIntegerv(0x80A9, &g_samples);             // GL_SAMPLES of the bound framebuffer
        }
    }
    return g_drawOrig(r, scene, queue, mode, ctxName, ctxId, lod);
}

// ---------------------------------------------------------------- verify read-back (render thread, GL state restored)
typedef void (APIENTRY* bind_fb_t)(GLenum, GLuint);
typedef void (APIENTRY* bind_buf_t)(GLenum, GLuint);
static bind_fb_t p_bindFb; static bind_buf_t p_bindBuf;
static bool rt_read(std::vector<float>& out, int& w, int& h) {
    if (!p_bindFb) { p_bindFb = (bind_fb_t)wglGetProcAddress("glBindFramebuffer"); p_bindBuf = (bind_buf_t)wglGetProcAddress("glBindBuffer"); }
    w = g_vp[2]; h = g_vp[3];
    if (!p_bindFb || g_fbo <= 0 || g_samples != 0 || w <= 0 || h <= 0 || w > 8192 || h > 8192 || g_vp[0] < 0 || g_vp[1] < 0) return false;
    GLint rfb = 0, pack = 0, rowLen = 0, align = 4, skipR = 0, skipP = 0, rbuf = 0;
    glGetIntegerv(0x8CAA, &rfb);                           // GL_READ_FRAMEBUFFER_BINDING
    glGetIntegerv(0x88ED, &pack);                          // GL_PIXEL_PACK_BUFFER_BINDING
    glGetIntegerv(0x0D02, &rowLen); glGetIntegerv(0x0D05, &align); glGetIntegerv(0x0D03, &skipR); glGetIntegerv(0x0D04, &skipP);
    if (pack && !p_bindBuf) return false;
    p_bindFb(0x8CA8, (GLuint)g_fbo);                       // GL_READ_FRAMEBUFFER
    glGetIntegerv(0x0C02, &rbuf);                          // GL_READ_BUFFER of the FoW framebuffer
    if (pack) p_bindBuf(0x88EB, 0);                        // GL_PIXEL_PACK_BUFFER
    glPixelStorei(0x0D02, 0); glPixelStorei(0x0D05, 4); glPixelStorei(0x0D03, 0); glPixelStorei(0x0D04, 0);
    glReadBuffer(0x8CE0);                                  // GL_COLOR_ATTACHMENT0
    out.resize((size_t)w * h * 4);
    for (int k = 0; k < 8 && glGetError() != GL_NO_ERROR; k++) {}   // an older error must not read as ours
    glReadPixels(g_vp[0], g_vp[1], w, h, GL_RGBA, GL_FLOAT, out.data());
    const bool ok = glGetError() == GL_NO_ERROR;
    glReadBuffer((GLenum)rbuf);
    glPixelStorei(0x0D02, rowLen); glPixelStorei(0x0D05, align); glPixelStorei(0x0D03, skipR); glPixelStorei(0x0D04, skipP);
    if (pack) p_bindBuf(0x88EB, (GLuint)pack);
    p_bindFb(0x8CA8, (GLuint)rfb);
    return ok;
}

// ---------------------------------------------------------------- the frame
static bool take_snap(Snap& s, uint64_t cam, uint64_t pipe, const uint8_t* r) {
    __try {
        uint8_t* n = node_of((int)cam);
        if (!n) return false;
        memcpy(s.cam, n + 0x48, 64);                       // abs matrix (after the camera scene's update)
        memcpy(s.cam + 64, n + 0x30C, 0x34);               // viewport x y w h, planes L R B T N F, output index, occlusion, ortho
        memcpy(s.cam + 64 + 0x34, n + 0x1A8, 8);           // output texture
        s.occlusion = *(const int*)(n + 0x338) >= 0;       // -1 = off (getParamI 0x266: ~v >> 31)
        uint32_t* t = (uint32_t*)s.tgt;
        t[0] = (uint32_t)cam; t[1] = (uint32_t)pipe;
        t[2] = *(const uint32_t*)(r + 0x34); t[3] = *(const uint32_t*)(r + 0xA4); t[4] = *(const uint32_t*)(r + 0xA8); t[5] = *(const uint32_t*)(r + 0xC8);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
// the lazy node updates the render's own scene queries would run first (same order: before anything is drawn)
static void flush_updates(int camScene) {
    int ids[10]; int n = 0;
    if (g_scenes.known()) for (int i = 0; i < g_scenes.n; i++) ids[n++] = g_scenes.id[i];
    else ids[n++] = 0;
    bool haveCam = false; for (int i = 0; i < n; i++) haveCam |= ids[i] == camScene;
    if (!haveCam) ids[n++] = camScene;
    for (int i = 0; i < n; i++) if (void* sc = scene_by_id(ids[i])) g_updateNodes(sc);
}
static uint64_t real_render(uint64_t cam, uint64_t pipe, Stats& fr) {
    g_inRender = true;
    const int64_t t0 = qnow();
    uint64_t r = g_render(cam, pipe);
    fr.renderTicks += qnow() - t0;
    g_inRender = false;
    if (!g_ctxKnown && g_ctx.known() && g_scenes.known()) {
        g_ctxKnown = true;
        logf("fow: the FoW pipeline draws %s (%d contexts, %d scenes); tracking from now on", g_ctxNames, g_ctx.n, g_scenes.n);
    }
    return r;
}
static void write_row(int64_t now) {
    const Stats& s = g_row;
    if (!g_tsv) {
        g_tsv = open_run_file(L"fow.tsv", L"w");
        if (g_tsv) {
            fprintf(g_tsv, "t_s\tlabel\tmode\tframes\trendered\tskipped\tunchanged_pct");
            for (int i = 0; i < kReasons; i++) fprintf(g_tsv, "\tr_%s", kReasonName[i]);
            fprintf(g_tsv, "\trender_ms_per_render\tdecide_us_per_frame\tupdate_us_per_frame\tverified\tverify_differ\tverify_read_fail\tverify_max_px"
                           "\tnode_events_per_frame\tnode_checked_per_frame\tnode_relevant_per_frame\tskin_scans_per_frame\n");
        }
    }
    const double fr = s.calls ? (double)s.calls : 1.0, rn = s.rendered ? (double)s.rendered : 1.0;
    if (g_tsv) {
        fprintf(g_tsv, "%.1f\t%s\t%d\t%llu\t%llu\t%llu\t%.1f", ms_since_start() / 1000.0, rprobe::g_label, g_mode, (unsigned long long)s.calls,
                (unsigned long long)s.rendered, (unsigned long long)s.skipped, s.unchanged_pct());
        for (int i = 0; i < kReasons; i++) fprintf(g_tsv, "\t%llu", (unsigned long long)s.reason[i]);
        fprintf(g_tsv, "\t%.3f\t%.1f\t%.1f\t%llu\t%llu\t%llu\t%lld\t%.1f\t%.1f\t%.2f\t%.2f\n", tk_ms(s.renderTicks) / rn, 1000.0 * tk_ms(s.decideTicks) / fr,
                1000.0 * tk_ms(s.updateTicks) / fr, (unsigned long long)s.verified, (unsigned long long)s.verifyDiffer, (unsigned long long)s.verifyReadFail,
                (long long)s.maxDiffPx, g_nodeEvents / fr, g_nodeChecked / fr, g_nodeRelevant / fr, g_skinScans / fr);
        fflush(g_tsv);
    }
    if (++g_rows % 6 == 0) {
        Stats m; AcquireSRWLockShared(&g_lock); m = g_run; ReleaseSRWLockShared(&g_lock);
        char rs[256]; int o = 0; rs[0] = 0;
        for (int i = 0; i < kReasons; i++) if (m.reason[i]) o += sprintf_s(rs + o, sizeof(rs) - o, "%s%s %llu", o ? ", " : "", kReasonName[i], (unsigned long long)m.reason[i]);
        logf("fow %s: run so far %llu FoW frames, %.1f %% unchanged, %llu skipped, %.3f ms per real render; reasons: %s%s",
             g_mode == MODE_SKIP ? "skip" : g_mode == MODE_VERIFY ? "verify" : "probe", (unsigned long long)m.calls, m.unchanged_pct(),
             (unsigned long long)m.skipped, tk_ms(m.renderTicks) / (m.rendered ? (double)m.rendered : 1.0), rs, o ? "" : "-");
        if (g_mode == MODE_VERIFY)
            logf("fow verify: %llu unchanged frames rendered and compared, %llu DIFFERED (max %lld px), %llu not readable",
                 (unsigned long long)m.verified, (unsigned long long)m.verifyDiffer, (long long)m.maxDiffPx, (unsigned long long)m.verifyReadFail);
    }
    g_runNodeEvents += g_nodeEvents; g_runNodeRelevant += g_nodeRelevant;
    g_row = Stats(); g_nodeEvents = g_nodeChecked = g_nodeRelevant = g_skinScans = 0;
    g_rowStart = now;
}
static void account(const Stats& fr, int64_t now) {
    g_row.merge(fr);
    AcquireSRWLockExclusive(&g_lock);
    g_run.merge(fr);
    if (rprobe::g_win != rprobe::WIN_NONE && rprobe::g_winStart != g_seenWinStart) { g_win = Stats(); g_seenWinStart = rprobe::g_winStart; }
    if (rprobe::in_window(now)) g_win.merge(fr);
    ReleaseSRWLockExclusive(&g_lock);
    if (!g_rowStart) g_rowStart = now;
    else if (now - g_rowStart >= 10 * g_qpf.QuadPart) write_row(now);
}
// the redirected h3dRender call of the FoW render (rcx = camera, rdx = pipeline, r8 = the HordeRenderer from rsi)
static uint64_t hk_render(uint64_t cam, uint64_t pipe, uint8_t* r) {
    if (!g_on) return g_render(cam, pipe);
    const DWORD tid = GetCurrentThreadId();
    if (!g_tid) { g_tid = tid; logf("fow: render thread %lu (first fog-of-war render)", (unsigned long)tid); }
    else if (tid != g_tid) { InterlockedIncrement64(&g_otherRenders); return g_render(cam, pipe); }
    const int64_t t0 = qnow();
    g_memoNode = nullptr;
    flush_updates((int)((uint32_t)cam >> 26));
    const int64_t t1 = qnow();
    Snap s;
    const bool snapOk = take_snap(s, cam, pipe, r);
    uint32_t pending = (uint32_t)InterlockedExchange(&g_pending, 0);   // events from here on count for the next frame
    if (!snapOk) pending |= R_CAMERA;
    const Decision d = decide(g_st, s, pending, g_ctxKnown, (Mode)g_mode, kRefreshFrames);
    Stats fr; fr.add(d);
    fr.updateTicks = t1 - t0; fr.decideTicks = qnow() - t0;
    uint64_t ret = 0;
    if (d.act == ACT_RENDER) ret = real_render(cam, pipe, fr);
    else if (d.act == ACT_VERIFY) {
        const int64_t v0 = qnow();
        int w = 0, h = 0, w2 = 0, h2 = 0;
        const bool okA = rt_read(g_bufA, w, h);
        ret = real_render(cam, pipe, fr);
        const bool ok = okA && rt_read(g_bufB, w2, h2) && w == w2 && h == h2;
        Diff df; if (ok) df = compare_rgba(g_bufA.data(), g_bufB.data(), w, h);
        fr.add_verify(ok, df.px);
        fr.verifyTicks = qnow() - v0 - fr.renderTicks;
        if (ok && df.px && g_mismatchLogged < 10) {
            g_mismatchLogged++;
            logf("fow verify: MISMATCH (frame %llu): %lld of %d x %d pixels differ in [%d,%d]-[%d,%d], max |diff| %.4f, %u frames since the last change",
                 (unsigned long long)(g_run.calls + 1), (long long)df.px, w, h, df.x0, df.y0, df.x1, df.y1, df.maxAbs, g_st.sinceRender);
        }
    }
    commit(g_st, d, s);
    account(fr, qnow());
    return ret;
}

// ---------------------------------------------------------------- summary.txt
static void write_keys(FILE* f, const Stats& s, const char* sc) {
    const double fr = s.calls ? (double)s.calls : 1.0, rn = s.rendered ? (double)s.rendered : 1.0;
    fprintf(f, "fow_%s_frames\t%llu\nfow_%s_rendered\t%llu\nfow_%s_skipped\t%llu\nfow_%s_unchanged_pct\t%.2f\n", sc, (unsigned long long)s.calls,
            sc, (unsigned long long)s.rendered, sc, (unsigned long long)s.skipped, sc, s.unchanged_pct());
    for (int i = 0; i < kReasons; i++) fprintf(f, "fow_%s_reason(%s)\t%llu\n", sc, kReasonName[i], (unsigned long long)s.reason[i]);
    fprintf(f, "fow_%s_render_ms_per_render\t%.3f\nfow_%s_render_ms_per_frame\t%.3f\nfow_%s_decide_us_per_frame\t%.1f\nfow_%s_update_us_per_frame\t%.1f\n", sc,
            tk_ms(s.renderTicks) / rn, sc, tk_ms(s.renderTicks) / fr, sc, 1000.0 * tk_ms(s.decideTicks) / fr, sc, 1000.0 * tk_ms(s.updateTicks) / fr);
    if (g_mode == MODE_VERIFY)
        fprintf(f, "fow_%s_verified\t%llu\nfow_%s_verify_differ\t%llu\nfow_%s_verify_read_fail\t%llu\nfow_%s_verify_max_px\t%lld\nfow_%s_verify_ms_per_frame\t%.3f\n",
                sc, (unsigned long long)s.verified, sc, (unsigned long long)s.verifyDiffer, sc, (unsigned long long)s.verifyReadFail, sc, (long long)s.maxDiffPx,
                sc, tk_ms(s.verifyTicks) / fr);
}
static void summary(FILE* f) {
    if (!g_feat.fowSkip && !g_feat.fowProbe) return;
    fprintf(f, "fow_mode\t%s\nfow_active\t%d\nfow_refresh_frames\t%u\nfow_contexts\t%s\n", g_mode == MODE_SKIP ? "skip" : g_mode == MODE_VERIFY ? "verify" : "probe",
            g_on ? 1 : 0, kRefreshFrames, g_ctxNames[0] ? g_ctxNames : "-");
    Stats run, win; LONG w;
    AcquireSRWLockShared(&g_lock); run = g_run; win = g_win; w = rprobe::g_win; ReleaseSRWLockShared(&g_lock);
    write_keys(f, run, "run");
    if (w != rprobe::WIN_NONE && g_seenWinStart) write_keys(f, win, "win");
    fprintf(f, "fow_node_events\t%llu\nfow_node_relevant\t%llu\nfow_unreadable_nodes\t%lld\nfow_other_thread_events\t%lld\nfow_other_thread_renders\t%lld\n"
               "fow_explored_setter_calls\t%lld\nfow_uniform_sets\t%lld\nfow_resource_events\t%lld\nfow_option_events\t%lld\nfow_rt\t%dx%d fbo %d samples %d\n",
            (unsigned long long)g_runNodeEvents, (unsigned long long)g_runNodeRelevant, (long long)g_unknownNodes, (long long)g_otherThreadEvents,
            (long long)g_otherRenders, (long long)g_explCalls, (long long)g_uniSets, (long long)g_resEvents, (long long)g_optEvents, g_vp[2], g_vp[3], (int)g_fbo, (int)g_samples);
    fprintf(f, "fow_node_types_flagged\t");                // Horde node type (+0x90) of the nodes that set "node"
    bool any = false;
    for (int i = 0; i < 64; i++) if (g_relevantType[i]) { fprintf(f, "%s%d:%u", any ? " " : "", i, g_relevantType[i]); any = true; }
    fprintf(f, "%s\n", any ? "" : "-");
}

// ---------------------------------------------------------------- install
static const char* check(uint8_t* e) {
    for (const Site* s : kSites) if (memcmp(e + s->rva, s->expect, 16) != 0) return s->name;
    if (memcmp(e + kRvaUpdateNodes, kUpdateNodesHead, sizeof(kUpdateNodesHead))) return "update_nodes 0x127DA40";
    if (memcmp(e + kRvaResolveNode, kResolveNodeHead, sizeof(kResolveNodeHead))) return "node handle lookup 0x12787B0";
    if (memcmp(e + kRvaResolveRes, kResolveResHead, sizeof(kResolveResHead))) return "resource lookup 0x123F430";
    if (memcmp(e + 0x888665, kMovRsi, sizeof(kMovRsi)) || memcmp(e + 0x888C1F, kUseRsi, sizeof(kUseRsi)) || memcmp(e + 0x888C35, kCallSeq, sizeof(kCallSeq)))
        return "the FoW render's h3dRender call sequence (rsi = HordeRenderer)";
    const uint8_t* th = e + kRvaRenderThunk;
    if (th[0] != 0xE9 || th + 5 + *(const int32_t*)(th + 1) != e + kRvaH3dRender) return "h3dRender thunk 0x5671C";
    const uint8_t* lea = e + kRvaModelVtLea;
    if (lea[0] != 0x48 || lea[1] != 0x8D || lea[2] != 0x05 || lea + 7 + *(const int32_t*)(lea + 3) != e + kRvaModelVt) return "VoxelModelNode vtable (ctor 0x130B3A0)";
    return nullptr;
}
static void install(uint8_t* eng) {
    g_eng = eng;
    g_mode = g_feat.fowSkip >= 2 ? MODE_VERIFY : g_feat.fowSkip == 1 ? MODE_SKIP : MODE_PROBE;
    const char* mode = g_mode == MODE_SKIP ? "fow_skip=1 (skip unchanged frames)" : g_mode == MODE_VERIFY ? "fow_skip=2 (verify)" : "fow_probe=1 (count only)";
    if (const char* bad = check(eng)) {
        logf("fow: STANDS DOWN (%s): %s does not have the expected bytes (other engine build?) - the fog of war renders as stock", mode, bad);
        return;
    }
    g_render = (render_t)(eng + kRvaRenderThunk);
    g_updateNodes = (update_nodes_t)(eng + kRvaUpdateNodes);
    g_resolveNode = (resolve_node_t)(eng + kRvaResolveNode);
    g_resolveRes = (resolve_res_t)(eng + kRvaResolveRes);
    g_vtModel = eng + kRvaModelVt;
    g_bufA.reserve(1); g_bufB.reserve(1);
    // the hooks pass through until g_on; the call redirect (the only one that can change what is drawn) goes last
    struct H { const Site* s; void* d; void** o; } hs[] = {
        { &kSiteUpd, (void*)hk_upd, (void**)&g_updOrig }, { &kSiteSuper, (void*)hk_super, (void**)&g_superOrig }, { &kSiteQChg, (void*)hk_qchg, (void**)&g_qChgOrig }, { &kSiteQRem, (void*)hk_qrem, (void**)&g_qRemOrig },
        { &kSiteRem, (void*)hk_rem, (void**)&g_remOrig }, { &kSiteAdd, (void*)hk_add, (void**)&g_addOrig }, { &kSiteUnmap, (void*)hk_unmap, (void**)&g_unmapOrig },
        { &kSiteExpl, (void*)hk_expl, (void**)&g_explOrig }, { &kSiteUni, (void*)hk_uni, (void**)&g_uniOrig }, { &kSiteRsz, (void*)hk_rsz, (void**)&g_rszOrig },
        { &kSiteLoad, (void*)hk_load, (void**)&g_loadOrig }, { &kSiteUnld, (void*)hk_unld, (void**)&g_unldOrig }, { &kSiteOpt, (void*)hk_opt, (void**)&g_optOrig },
        { &kSiteDraw, (void*)hk_draw, (void**)&g_drawOrig } };
    for (const H& h : hs)
        if (!install_hook(eng + h.s->rva, h.s->expect, h.s->stolen, h.d, h.s->name, h.o)) {
            logf("fow: STANDS DOWN (%s): hook %s was refused - the fog of war renders as stock (the hooks already in place pass through)", mode, h.s->name);
            return;
        }
    g_on = true;
    static const uint8_t kStub[3] = { 0x49, 0x89, 0xF0 };  // mov r8, rsi (the HordeRenderer)
    if (!patch_call(eng + kRvaRenderCall, eng + kRvaRenderThunk, (void*)hk_render, "FoW h3dRender call (fow)", kStub, sizeof(kStub))) {
        g_on = false;
        logf("fow: STANDS DOWN (%s): the FoW render's h3dRender call could not be redirected - stock", mode);
        return;
    }
    logf("fow: %s ON: change tracking of the fog-of-war render (camera, target, %zu hooks; refresh every %u FoW frames in skip mode) -> fow.tsv, summary.txt fow_*",
         mode, sizeof(hs) / sizeof(hs[0]), kRefreshFrames);
}

}  // namespace fows

static void fow_summary(FILE* f) { fows::summary(f); }

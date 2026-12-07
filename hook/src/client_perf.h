// client_perf.h - client / render thread fixes and probes (docs/client_perf_a9_a11.md). Everything is off by default.
//   terrain_recolor_once=1  A11: a progressive terrain colour-map change queues one tile per terrain mesh layer instead
//                           of every tile. Each layer is then re-meshed once with the new palette instead of once per
//                           tile it holds (200 save: 6,530 tiles); the end picture is the same.
//   anim_offscreen_skip=1   A9: an entity's pose step is skipped while its box is outside every perspective camera
//                           rendered in the last 250 ms and outside the sun's shadow cascades. Its animation clock
//                           still runs, so it is at the right point of its animation when it comes back. Visual only.
//   anim_skip_level=N       which scene node's box stands for the entity: -1 auto (default: from the first bone node
//                           its pose moved, the highest ancestor with a box), 0 that bone node, 1.. its parents
//   anim_skip_margin=N      blocks added around that box (default 4): poses an entity a little before it enters view
//   anim_probe=1            A9 structure probe: anim_probe.txt with the scene nodes behind a few animated entities,
//                           the cameras and the sun's shadow matrices (measurement only, changes nothing)
// Horde3D layout in this build (decompile, docs): SceneNode +0x08 relative matrix, +0x48 absolute matrix, +0x88 parent,
// +0x90 type (5 light, 6 camera), +0x94 handle, +0x100 dirty, +0x118 world box (min xyz, max xyz). CameraNode +0x230
// frustum (6 planes: normal xyz, d; then the origin), +0x300 position. LightNode +0x984 directional, +0x9D4 shadow
// split distances, +0x9E4 shadowMats[4].
// SceneManager* at 0x3965A70, resolveNodeHandle 0x12787B0, Frustum::cullBox 0x12A7350 (true = outside).
namespace cperf {

static uint8_t* g_eng;
static int64_t now_qpc() { LARGE_INTEGER t; QueryPerformanceCounter(&t); return t.QuadPart; }

// ---------------------------------------------------------------- A11: terrain re-colour once per layer
// set_terrain_color_map(palette, progressive=true) (vanilla seasons_render_service: at load and at every step of a
// season transition) runs 0xBD6250: every tile of RenderTerrain's tile map (+0xC8) goes into the progressive queue
// (+0x240), then the frame callback is registered (0xBD83C0). Each frame the callback (0xBD8B60) moves ONE tile to the
// dirty list, which holds LAYERS (256x500x256 blocks, constant at 0x2400290; the tile's layer = floor(tile / size)), and
// meshing one entry re-meshes the whole layer (0xBD9340). So vanilla re-meshes every layer once per tile it holds; all
// but the first re-mesh of a layer after the palette change produce the same geometry again. Replacement: insert one
// tile per layer with the engine's own insert (0x6886D0), then register the callback as the original does.
static const Site kSiteTerrQueue = { 0xBD6250, {0x40,0x53,0x55,0x57,0x48,0x83,0xEC,0x30,0x48,0x8B,0xB9,0xC8,0x00,0x00,0x00,0x48}, 8,
                                     "RenderTerrain progressive colour queue (terrain_recolor_once)" };
static const Site kSiteTerrPalette = { 0xBD8990, {0x48,0x81,0xC1,0xA8,0x02,0x00,0x00,0x48,0x3B,0xCA,0x0F,0x85,0x7C,0x05,0x48,0xFF}, 7,
                                       "RenderTerrain set colour map (colour-map log)" };
static const uint32_t kRvaLayerSize = 0x2400290;     // int3 (256, 500, 256)
static const uint32_t kRvaQueueInsert = 0x6886D0;    // unordered_set<Point3>::insert(set, out pair, key, tag)
static const uint32_t kRvaTerrFrameReg = 0xBD83C0;   // registers RenderTerrain's frame callback while there is work
typedef void (*rt_fn_t)(uint8_t* rt);
typedef void (*rt_palette_t)(uint8_t* rt, uint8_t* map);
typedef void (*set_insert_t)(void* set, void* out, const void* key, uint64_t tag);
static rt_fn_t g_queueOrig;
static rt_palette_t g_paletteOrig;
static LONG g_paletteCalls, g_queueCalls;
static uint8_t* g_lastRt;                    // the RenderTerrain seen last (test request only)

static void hk_terr_palette(uint8_t* rt, uint8_t* map) {
    // RenderTerrain +0x2A8 = the colour map (MSVC unordered_map: +0x10 = entry count); the new map has the same layout
    uint64_t before = *(uint64_t*)(rt + 0x2B8), after = map ? *(uint64_t*)(map + 0x10) : 0;
    g_lastRt = rt;
    LONG n = InterlockedIncrement(&g_paletteCalls);
    if (n <= 20)
        logf("terrain colour map set #%ld: %llu entries before, %llu new%s", n, (unsigned long long)before, (unsigned long long)after,
             before == 0 ? " (no colour map before: the terrain was meshed without one, so this palette cannot be the same)" : "");
    g_paletteOrig(rt, map);
}

static size_t g_lastLayers, g_lastTiles;   // for tests
static void hk_terr_queue(uint8_t* rt) {
    uint8_t* head = *(uint8_t**)(rt + 0xC8);
    const int* L = (const int*)(g_eng + kRvaLayerSize);
    if (!head || L[0] <= 0 || L[1] <= 0 || L[2] <= 0) { g_queueOrig(rt); return; }
    std::unordered_set<uint64_t> layers;
    layers.reserve(512);
    size_t tiles = 0;
    set_insert_t ins = (set_insert_t)(g_eng + kRvaQueueInsert);
    for (uint8_t* n = *(uint8_t**)head; n != head; n = *(uint8_t**)n) {
        tiles++;
        const int* t = (const int*)(n + 0x10);   // the tile's Point3 key
        int64_t lx = (int64_t)floor((double)t[0] / (double)L[0]), ly = (int64_t)floor((double)t[1] / (double)L[1]),
                lz = (int64_t)floor((double)t[2] / (double)L[2]);
        uint64_t key = ((uint64_t)(lx & 0x1FFFFF) << 42) | ((uint64_t)(ly & 0x1FFFFF) << 21) | (uint64_t)(lz & 0x1FFFFF);
        if (!layers.insert(key).second) continue;
        uint8_t out[16];
        ins(rt + 0x240, out, n + 0x10, 0);
    }
    ((rt_fn_t)(g_eng + kRvaTerrFrameReg))(rt);
    g_lastLayers = layers.size(); g_lastTiles = tiles; g_lastRt = rt;
    LONG c = InterlockedIncrement(&g_queueCalls);
    if (c <= 20 || c % 100 == 0)
        logf("terrain_recolor_once: colour change #%ld: %zu tiles in %zu layers -> %zu queued (vanilla queues every tile)", c, tiles,
             layers.size(), layers.size());
}

// ---------------------------------------------------------------- A9: skip the pose of entities nobody can see
// Per entity and frame: "update animation" (0xBC1200) -> controller update (0xBC52D0: advances the animation clock) ->
// pose step 0xBC1630(controller, std::function per-bone callback by value): MoveNodes moves every bone node
// (Skeleton = controller+8; bones = unordered_map<string, shared_ptr<RenderNode>> at Skeleton+8, list head at +0x10).
// The pose step owns its std::function argument and destroys it on every return path (impl at +0x38, vtable +0x20 =
// destroy(impl, impl != storage)); a skip does the same.
static const Site kSitePose = { 0xBC1630, {0x48,0x8B,0xC4,0x48,0x89,0x50,0x10,0x53,0x56,0x57,0x48,0x81,0xEC,0xE0,0x00,0x00}, 7,
                                "AnimationController pose step (anim_offscreen_skip / anim_probe)" };
static const Site kSiteRender = { 0x129D870, {0x40,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C}, 5,
                                  "Horde Renderer::render (cameras for anim_offscreen_skip)" };
static const Site kSiteShadow = { 0x12A1C90, {0x48,0x8B,0xC4,0x55,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xA8,0x68}, 6,
                                  "Horde updateShadowMap (sun cascades for anim_offscreen_skip)" };
static const Site kSiteSetMat = { 0x1279B80, {0x8B,0x81,0x90,0x00,0x00,0x00,0x4C,0x8B,0xCA,0x4C,0x8B,0xC1,0x83,0xF8,0x04,0x75}, 6,
                                  "Horde SceneNode::setTransform(matrix) (bone nodes moved by a pose)" };
static const Site kSiteSetTrs = { 0x1279C50, {0x4C,0x89,0x4C,0x24,0x20,0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x54,0x24,0x10,0x55}, 5,
                                  "Horde SceneNode::setTransform(t, r, s) (bone nodes moved by a pose)" };
static const uint32_t kRvaSceneMan = 0x3965A70, kRvaResolveNode = 0x12787B0, kRvaCullBox = 0x12A7350;
typedef void (*pose_t)(uint8_t* ctrl, int64_t* fn);
typedef void (*render_t)(void* r, uint8_t* cam, void* pipe);
typedef void (*shadow_t)(void* r, uint8_t* light, void* p3, float f4, float f5, int i6);
typedef void (*setmat_t)(uint8_t* node, const float* m);
typedef void (*settrs_t)(uint8_t* node, const float* t, const float* r, const float* s);
typedef uint8_t* (*resolve_t)(void* sm, int handle);
typedef char (*cullbox_t)(const void* frustum, const float* box);
static pose_t g_poseOrig;
static render_t g_renderOrig;
static shadow_t g_shadowOrig;
static setmat_t g_setMatOrig;
static settrs_t g_setTrsOrig;

// resolveNodeHandle(sm, h): table = sm->tables[h >> 26] (vector at sm+0, 0x1278DF0), then a binary search of that
// table's sorted (handle, node) pairs (0x1278700; an unknown handle gives null). A table index past the end is an
// engine error (it builds a message and throws on the render thread: run 20261119_095419 hung there), so any int that
// is not known to be a handle is checked here first.
static uint8_t* node_of(int h) {
    uint8_t* sm = *(uint8_t**)(g_eng + kRvaSceneMan);
    if (!sm || h <= 0) return nullptr;
    uint8_t** b = *(uint8_t***)sm;
    uint8_t** e = *(uint8_t***)(sm + 8);
    size_t idx = (uint32_t)h >> 26;
    if (!b || e < b || idx >= (size_t)(e - b) || !b[idx]) return nullptr;
    return ((resolve_t)(g_eng + kRvaResolveNode))(sm, h);
}
static bool box_ok(const float* b) {
    return b[0] <= b[3] && b[1] <= b[4] && b[2] <= b[5] && b[3] - b[0] < 1e6f && b[4] - b[1] < 1e6f && b[5] - b[2] < 1e6f;
}

// test only (terrain_recolor_once with gfx_diag=1): a file terrain_remesh.req in the run folder re-meshes every layer
// with the current palette at once (0xBD7650, the vanilla path of set_terrain_color_map(palette, false)); screenshots
// before and after show whether the fixed progressive pass left exactly what a full re-mesh gives
static int64_t g_remeshCheckT;
static void check_remesh_request(int64_t now) {
    if (now - g_remeshCheckT < g_qpf.QuadPart) return;
    g_remeshCheckT = now;
    wchar_t p[MAX_PATH]; swprintf_s(p, L"%s\\terrain_remesh.req", g_runDir);
    if (GetFileAttributesW(p) == INVALID_FILE_ATTRIBUTES) return;
    _wremove(p);
    if (!g_lastRt) { logf("terrain_remesh.req: no RenderTerrain seen yet"); return; }
    ((rt_fn_t)(g_eng + 0xBD7650))(g_lastRt);
    logf("terrain_remesh.req: every terrain layer marked for re-meshing with the current palette");
}

// cameras rendered recently (render thread only)
struct CamRec { int handle; int64_t t; int64_t renders; void* pipe; };
static CamRec g_cams[8];
static int64_t g_renderSeq;   // + 1 per Renderer::render call
// Frustum at camera +0x230: 6 planes (normal xyz, d; order: 4 sides, near, far), then the origin (run 20261119_100332:
// the main camera's origin = its position). A camera whose planes are not unit normals culls nothing and is ignored.
static bool frustum_ok(const uint8_t* cam) {
    const float* p = (const float*)(cam + 0x230);
    for (int i = 0; i < 6; i++) {
        float l = p[i * 4] * p[i * 4] + p[i * 4 + 1] * p[i * 4 + 1] + p[i * 4 + 2] * p[i * 4 + 2];
        if (!(l > 0.9f && l < 1.1f)) return false;
    }
    return true;
}
// orthographic: both pairs of side planes antiparallel (a perspective camera's side planes meet at its position).
// Two orthographic cameras were seen (run 20261119_100332): the portrait camera (2.5 x 2.5 blocks; it draws entities)
// and the fog-of-war camera (HordeRenderer 0x888610: OrthoI = 1, pipelines/fow.pipeline.xml into "FogOfWarRT", a box
// over the whole explored map, 1,300 x 1,300 blocks on the 200 save; it draws fog-of-war nodes, not entities). Only an
// orthographic camera wider than 512 blocks both ways is ignored; a smaller fog-of-war box (a young colony) is still
// counted, which can only mean fewer skips.
static bool frustum_ortho(const uint8_t* cam) {
    const float* p = (const float*)(cam + 0x230);
    float d01 = p[0] * p[4] + p[1] * p[5] + p[2] * p[6], d23 = p[8] * p[12] + p[9] * p[13] + p[10] * p[14];
    return d01 < -0.999f && d23 < -0.999f;
}
static bool frustum_whole_map(const uint8_t* cam) {   // inside: n.p + d <= 0, so opposite planes span -(d0 + d1)
    const float* p = (const float*)(cam + 0x230);
    return frustum_ortho(cam) && -(p[3] + p[7]) > 512.0f && -(p[11] + p[15]) > 512.0f;
}
// the name of a Horde resource (probe only; the std::string offset in Resource is not verified, so a few offsets are
// tried and read with SEH guards)
static bool safe_read(void* dst, const void* src, size_t n) {
    __try { memcpy(dst, src, n); return true; } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static void resource_name(void* res, char* out, size_t cap) {
    out[0] = 0;
    if (!res) return;
    for (int off = 8; off <= 0x28; off += 8) {
        uint8_t s[32];
        if (!safe_read(s, (uint8_t*)res + off, sizeof(s))) return;
        uint64_t size = *(uint64_t*)(s + 16), capa = *(uint64_t*)(s + 24);
        if (size == 0 || size >= 200 || capa < size || capa > 4096) continue;
        char tmp[208];
        const void* src = capa > 15 ? (const void*)*(const char**)s : (const void*)s;
        if (!safe_read(tmp, src, (size_t)size)) continue;
        tmp[size] = 0;
        bool printable = true;
        for (uint64_t i = 0; i < size; i++) if (tmp[i] < 32 || tmp[i] > 126) { printable = false; break; }
        if (printable) { snprintf(out, cap, "%s (at +0x%X)", tmp, off); return; }
    }
}
// ---------------------------------------------------------------- lights: light_probe (measurement only), light_depth_bounds
// Horde light loop 0x1291C30(renderer, ?, noShadows, std::function<void(const LightNode*, float x, float y, float w,
// float h)>*) (render thread): 0x129C390 collects the lights the scene query on the camera frustum returns (enabled, radius
// +0x97c != 0; directional lights first, then the others sorted by screen coverage, at most EngineConfig +0x24 =
// renderer.max_lights in all), then per light: frustum cull of its box, shadow map if any, uniforms (lightPos +0x920,
// lightRadii = (+0x978, +0x97c)), its screen rect, and the callback. Deferred (Light stage, DoDeferredLightLoop, lambda
// vtable 0x1CF3428): 0x1286400 builds the context name (light context + "_" + pipeline [+ "_INSIDE" when the rect is the
// whole screen]), switches material if it changed, and draws a sphere of radius r2 + 1 at the light (0x1297A10;
// states/voxel/add.state: depth test, back faces culled; _INSIDE: no depth test, front faces culled) into the RGBA32F
// light buffer, reading the RGBA32F depth + normal G-buffers. Forward (Water stage, DoForwardLightLoop, vtable
// 0x1CF33E0): 0x1286930 sets the scissor and draws the water geometry in the light with its context + "_WATER".
static const Site kSiteLightLoop = { 0x1291C30, {0x48,0x8B,0xC4,0x4C,0x89,0x48,0x20,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56}, 7,
                                     "Horde light loop (light_probe)" };
static const Site kSiteLightCollect = { 0x129C390, {0x48,0x8B,0xC4,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D}, 5,
                                        "Horde light collect / sort / max_lights (light_probe)" };
static const Site kSiteLightDeferred = { 0x1286400, {0x48,0x8B,0xC4,0x55,0x48,0x8D,0x68,0xB1,0x48,0x81,0xEC,0xB0,0x00,0x00,0x00,0x48}, 8,
                                         "Horde deferred light draw (light_probe / light_depth_bounds)" };
static const Site kSiteLightForward = { 0x1286930, {0x48,0x8B,0xC4,0x57,0x48,0x81,0xEC,0xE0,0x00,0x00,0x00,0x48,0xC7,0x44,0x24,0x50}, 11,
                                        "Horde forward light draw (light_probe)" };
static const uint32_t kRvaEngineConfig = 0x3965A58, kRvaDeferredLambdaVt = 0x1CF3428, kRvaForwardLambdaVt = 0x1CF33E0;
typedef void (*lightloop_t)(void* r, uint64_t p2, uint64_t noShadows, int64_t* fn);
typedef void (*lightcollect_t)(void* r, uint64_t p2, uint64_t* out, int64_t* in);
typedef void (*lightdraw_t)(void* cap, uint8_t* light, float x, float y, float w, float h);
static lightloop_t g_lightLoopOrig;
static lightcollect_t g_lightCollectOrig;
static lightdraw_t g_lightDefOrig, g_lightFwdOrig;

// GL (render thread, context current); timer queries are core 3.3 / ARB_timer_query, depth bounds is EXT_depth_bounds_test
typedef void (APIENTRY* glGenQueries_t)(GLsizei, GLuint*);
typedef void (APIENTRY* glQueryCounter_t)(GLuint, GLenum);
typedef void (APIENTRY* glGetQueryObjectiv_t)(GLuint, GLenum, GLint*);
typedef void (APIENTRY* glGetQueryObjectui64v_t)(GLuint, GLenum, uint64_t*);
typedef void (APIENTRY* glDepthBoundsEXT_t)(GLclampd, GLclampd);
static glGenQueries_t p_glGenQueries;
static glQueryCounter_t p_glQueryCounter;
static glGetQueryObjectiv_t p_glGetQueryObjectiv;
static glGetQueryObjectui64v_t p_glGetQueryObjectui64v;
static glDepthBoundsEXT_t p_glDepthBoundsEXT;
static const GLenum kGlTimestamp = 0x8E28, kGlQueryResult = 0x8866, kGlQueryAvail = 0x8867, kGlDepthBoundsTest = 0x8890;

// light_depth_bounds: per point light, the depth bounds test keeps only pixels whose stored scene depth lies within the
// depth range of the drawn sphere (radius r2 + 1; the light's attenuation is 0 from r2 on). A rejected pixel's surface is
// farther than r2 from the light, where the shader adds exactly 0 (colour and specular are both x atten), so the picture
// cannot change; it saves the shader run (2 RGBA32F reads, RGBA32F blend) on surfaces seen through the sphere but
// behind it (or, for _INSIDE lights drawn without a depth test, in front of it).
static bool g_dbOn;                      // light_depth_bounds (light_probe: switchable at run time by light_ctl.req)
static int g_dbState;                    // 0 = not looked up, 1 = available, -1 = no glDepthBoundsEXT
static int64_t g_dbSet, g_dbNone;
// light_water_skip (below): features.ini; light_probe's light_ctl.req "water_skip=0|1" switches it at run time
typedef void (*drawgeo_t)(void* r, uint64_t cls, void* ctx, float fs, float fe, int64_t lod, uint64_t p7, uint64_t p8);
static drawgeo_t g_drawGeoOrig;
static bool g_lwOn, g_lwVerify;
static int64_t g_lwVerTot[3];            // light_water_verify since switched on: compared, changed, not checkable
static std::vector<uint8_t> g_lwBufA, g_lwBufB;   // light_water_verify read-backs (freed when it is switched off)
// window depth range of a sphere (view = cam +0x1B0, projection = cam +0x1F0, column-major); false = leave the draw as is
static bool sphere_depth_range(const uint8_t* cam, const float* c, float R, double& zmin, double& zmax) {
    const float* V = (const float*)(cam + 0x1B0);
    const float* P = (const float*)(cam + 0x1F0);
    double zc = (double)V[2] * c[0] + (double)V[6] * c[1] + (double)V[10] * c[2] + V[14];   // view space: camera looks down -z
    auto win = [&](double z, double& out) {
        double w = (double)P[11] * z + P[15];
        if (!(w > 1e-9)) return false;
        out = ((double)P[10] * z + P[14]) / w * 0.5 + 0.5;
        return true;
    };
    double a, b;
    if (!win(zc - R, b)) return false;   // the far side behind the camera: the whole sphere is behind it
    if (!win(zc + R, a)) a = 0.0;        // the near side behind the camera
    if (!(a <= b)) return false;
    zmin = a - 1e-6 < 0.0 ? 0.0 : a - 1e-6;
    zmax = b + 1e-6 > 1.0 ? 1.0 : b + 1e-6;
    return zmin < zmax;
}

// light_probe: per second, for the main pipeline (forward / forward_postprocess) only, written to light_probe.tsv
struct LightStats {
    int64_t frames, defLoops, fwdLoops, otherLoops, defCand, defSel, fwdCand, fwdSel, defDrawn, defInside, fwdDrawn, fwdSkipped;
    double defArea, fwdArea, defRadius;
    int64_t defCpu, fwdCpu, collCpu;
    double gpuFrame, gpuDef, gpuFwd;
    int64_t gpuN, gpuDefN, gpuFwdN, gpuMiss;
    // shadow-map passes in the main view (updateShadowMap 0x12A1C90: one pass = one sun cascade or one lamp cube face,
    // what the engine counts as stat 0x71 "Shadow Passes"), their CPU time, the sun's share, lights that got a pass
    int64_t shPasses, shSun, shLights, shCpu;
};
static LightStats g_ls;
static const uint8_t* g_lpShLast;        // the light of the last shadow pass in this frame (lights counted once each)
static bool g_lpMain;                    // inside Renderer::render with the main pipeline
static int g_lpKind;                     // inside a light loop: 1 deferred, 2 forward
static int64_t g_lpT, g_lpT0, g_lpCtlT;
static FILE* g_lpFile;
static char g_lpPhase[48] = "-";      // light_ctl.req "phase=NAME" (test script: which view / setting the rows belong to)
static const int kLpRing = 8;
static GLuint g_lpQ[kLpRing][6];         // frame begin / end, deferred begin / end, forward begin / end
static uint8_t g_lpQFlags[kLpRing];      // bit 0 frame, 1 deferred, 2 forward
static int64_t g_lpFrameN;
static int g_lpSlot, g_lpGl;             // g_lpGl: 0 not looked up, 1 ok, -1 no timer queries
static struct { void* pipe; bool main; } g_lpPipes[8];
static int g_lpPipeN;

static bool lp_is_main(void* pipe) {
    for (int i = 0; i < g_lpPipeN; i++) if (g_lpPipes[i].pipe == pipe) return g_lpPipes[i].main;
    bool main = false;
    uint8_t s[0x20];
    if (pipe && safe_read(s, (uint8_t*)pipe + 0x10, sizeof(s))) {   // std::string name at +0x10 (anim_probe: pipelines)
        uint64_t size = *(uint64_t*)(s + 0x10), cap = *(uint64_t*)(s + 0x18);
        char name[96] = {0};
        if (size < sizeof(name) && size <= cap) {
            const void* src = cap > 15 ? *(const void**)s : (const void*)((uint8_t*)pipe + 0x10);
            if (safe_read(name, src, (size_t)size)) {
                name[size] = 0;
                main = strstr(name, "pipelines/forward_postprocess.pipeline") || strstr(name, "pipelines/forward.pipeline");
                logf("light_probe: pipeline %s -> %s", name, main ? "main (measured)" : "not measured");
            }
        }
    }
    if (g_lpPipeN < 8) g_lpPipes[g_lpPipeN++] = { pipe, main };
    return main;
}
static void lp_gl_init() {
    g_lpGl = -1;
    p_glGenQueries = (glGenQueries_t)wglGetProcAddress("glGenQueries");
    p_glQueryCounter = (glQueryCounter_t)wglGetProcAddress("glQueryCounter");
    p_glGetQueryObjectiv = (glGetQueryObjectiv_t)wglGetProcAddress("glGetQueryObjectiv");
    p_glGetQueryObjectui64v = (glGetQueryObjectui64v_t)wglGetProcAddress("glGetQueryObjectui64v");
    if (p_glGenQueries && p_glQueryCounter && p_glGetQueryObjectiv && p_glGetQueryObjectui64v) {
        p_glGenQueries(kLpRing * 6, &g_lpQ[0][0]);
        g_lpGl = 1;
    }
    logf("light_probe: GPU timer queries %s", g_lpGl > 0 ? "available" : "NOT available (CPU numbers only)");
}
static void lp_mark(int i) { if (g_lpGl > 0) p_glQueryCounter(g_lpQ[g_lpSlot][i], kGlTimestamp); }
static void lp_collect_slot(int s) {     // results of a frame 8 frames back (normally long done; never waits)
    uint8_t f = g_lpQFlags[s];
    if (!(f & 1)) return;
    g_lpQFlags[s] = 0;
    GLint avail = 0;
    p_glGetQueryObjectiv(g_lpQ[s][1], kGlQueryAvail, &avail);
    if (!avail) { g_ls.gpuMiss++; return; }
    uint64_t t[6] = {0};
    for (int i = 0; i < 6; i++) if ((i < 2 && (f & 1)) || (i >= 2 && i < 4 && (f & 2)) || (i >= 4 && (f & 4))) p_glGetQueryObjectui64v(g_lpQ[s][i], kGlQueryResult, &t[i]);
    g_ls.gpuFrame += (t[1] - t[0]) / 1e6; g_ls.gpuN++;
    if (f & 2) { g_ls.gpuDef += (t[3] - t[2]) / 1e6; g_ls.gpuDefN++; }
    if (f & 4) { g_ls.gpuFwd += (t[5] - t[4]) / 1e6; g_ls.gpuFwdN++; }
}
static int* engine_cfg_int(uint32_t off) {
    uint8_t* cfg = *(uint8_t**)(g_eng + kRvaEngineConfig);
    return cfg ? (int*)(cfg + off) : nullptr;
}
static void lp_control(int64_t now) {    // light_ctl.req in the run folder: "max_lights=N", "depth_bounds=0|1", "phase=NAME" lines
    if (now - g_lpCtlT < g_qpf.QuadPart / 2) return;
    g_lpCtlT = now;
    wchar_t p[MAX_PATH]; swprintf_s(p, L"%s\\light_ctl.req", g_runDir);
    FILE* f = nullptr;
    if (_wfopen_s(&f, p, L"r") != 0) f = nullptr;
    if (!f) return;
    char line[128];
    while (fgets(line, sizeof(line), f)) {
        int v;
        if (sscanf_s(line, "max_lights=%d", &v) == 1) {
            int* ml = engine_cfg_int(0x24);
            if (ml && v >= 0 && v <= 100000) { logf("light_ctl: max_lights %d -> %d", *ml, v); *ml = v; }
        } else if (sscanf_s(line, "max_shadows=%d", &v) == 1) {   // EngineConfig +0x28 (setOption 0x11 stores it unclamped)
            int* ms = engine_cfg_int(0x28);
            if (ms && v >= 0 && v <= 1000) { logf("light_ctl: max_shadows %d -> %d", *ms, v); *ms = v; }
        } else if (!strncmp(line, "phase=", 6)) {
            char* e = line + 6; size_t n = strcspn(e, "\r\n\t ");
            if (n >= sizeof(g_lpPhase)) n = sizeof(g_lpPhase) - 1;
            memcpy(g_lpPhase, e, n); g_lpPhase[n] = 0;
            logf("light_ctl: phase %s", g_lpPhase);
        } else if (sscanf_s(line, "water_skip=%d", &v) == 1) {
            g_lwOn = v != 0;
            logf("light_ctl: water_skip %s%s", g_lwOn ? "on" : "off", g_drawGeoOrig ? "" : " (drawGeometry hook not installed)");
        } else if (sscanf_s(line, "water_verify=%d", &v) == 1) {
            if (g_lwVerify && !v) logf("light_ctl: water_verify off: since on %lld skippable water draws drawn and compared, %lld changed the buffer, "
                                       "%lld not checkable (GL state)", (long long)g_lwVerTot[0], (long long)g_lwVerTot[1], (long long)g_lwVerTot[2]);
            if (!g_lwVerify && v) g_lwVerTot[0] = g_lwVerTot[1] = g_lwVerTot[2] = 0;
            if (!v) { std::vector<uint8_t>().swap(g_lwBufA); std::vector<uint8_t>().swap(g_lwBufB); }
            g_lwVerify = v != 0;
        } else if (sscanf_s(line, "depth_bounds=%d", &v) == 1) {
            g_dbOn = v != 0;
            logf("light_ctl: depth_bounds %s%s", g_dbOn ? "on" : "off", g_lightDefOrig ? "" : " (deferred light hook not installed)");
        }
    }
    fclose(f);
    _wremove(p);
}
static void lp_report(int64_t now) {
    if (!g_lpFile) {
        g_lpFile = open_run_file(L"light_probe.tsv", L"w");
        if (!g_lpFile) return;
        fprintf(g_lpFile, "t_s\tphase\tmax_lights\tdepth_bounds\tframes\tfps\tdef_candidates\tdef_selected\tdef_drawn\tdef_inside\tdef_area_screens\tdef_mean_radius"
                          "\tdef_cpu_ms\tcollect_cpu_ms\tdef_gpu_ms\tfwd_selected\tfwd_drawn\tfwd_cpu_ms\tfwd_gpu_ms\tframe_gpu_ms\tgpu_frames\tgpu_missed"
                          "\tother_loops\tdb_set\tdb_none\twater_skip\tfwd_skipped\tmax_shadows\tshadow_passes\tshadow_sun_passes\tshadow_lights\tshadow_cpu_ms\n");
        int* ml = engine_cfg_int(0x24); int* ms = engine_cfg_int(0x28);
        logf("light_probe: EngineConfig max_lights %d, max_shadows %d (user_settings renderer.max_lights / max_shadows)", ml ? *ml : -1, ms ? *ms : -1);
    }
    const LightStats& s = g_ls;
    double fr = s.frames ? (double)s.frames : 1.0, q = g_qpf.QuadPart / 1000.0;
    int* ml = engine_cfg_int(0x24);
    int* msh = engine_cfg_int(0x28);
    fprintf(g_lpFile, "%.1f\t%s\t%d\t%d\t%lld\t%.1f\t%.1f\t%.1f\t%.1f\t%.2f\t%.3f\t%.2f\t%.3f\t%.3f\t%.3f\t%.1f\t%.1f\t%.3f\t%.3f\t%.3f\t%lld\t%lld\t%lld\t%lld\t%lld\t%d\t%.1f"
                      "\t%d\t%.2f\t%.2f\t%.2f\t%.3f\n",
            (now - g_lpT0) / (double)g_qpf.QuadPart, g_lpPhase, ml ? *ml : -1, g_dbOn ? 1 : 0, (long long)s.frames,
            s.frames * (double)g_qpf.QuadPart / (double)(now - g_lpT), s.defCand / fr, s.defSel / fr, s.defDrawn / fr, s.defInside / fr, s.defArea / fr,
            s.defDrawn ? s.defRadius / s.defDrawn : 0.0, s.defCpu / q / fr, s.collCpu / q / fr, s.gpuDefN ? s.gpuDef / s.gpuDefN : 0.0,
            s.fwdSel / fr, s.fwdDrawn / fr, s.fwdCpu / q / fr, s.gpuFwdN ? s.gpuFwd / s.gpuFwdN : 0.0, s.gpuN ? s.gpuFrame / s.gpuN : 0.0,
            (long long)s.gpuN, (long long)s.gpuMiss, (long long)s.otherLoops, (long long)g_dbSet, (long long)g_dbNone, g_lwOn ? 1 : 0, s.fwdSkipped / fr,
            msh ? *msh : -1, s.shPasses / fr, s.shSun / fr, s.shLights / fr, s.shCpu / q / fr);
    fflush(g_lpFile);
    g_ls = LightStats{};
    g_dbSet = g_dbNone = 0;
}
// hk_render: before / after the original
static bool lp_frame_begin(void* pipe) {
    if (!lp_is_main(pipe)) return false;
    if (!g_lpGl) lp_gl_init();
    int64_t now = now_qpc();
    if (!g_lpT0) { g_lpT0 = g_lpT = now; }
    lp_control(now);
    if (now - g_lpT >= g_qpf.QuadPart) { lp_report(now); g_lpT = now; }
    g_lpSlot = (int)(g_lpFrameN++ % kLpRing);
    if (g_lpGl > 0) lp_collect_slot(g_lpSlot);
    g_lpQFlags[g_lpSlot] = g_lpGl > 0 ? 1 : 0;
    lp_mark(0);
    g_lpMain = true;
    g_lpShLast = nullptr;
    g_ls.frames++;
    return true;
}
static void lp_frame_end() { lp_mark(1); g_lpMain = false; }

// ---------------------------------------------------------------- light_water_skip (exact), light_water_verify
// The Water stage (forward_postprocess pipeline) renders into RGBA8_Water_Temp: DoForwardLightLoop suffix "WATER" calls
// 0x1286930 per light, which draws ALL water in the camera frustum (drawGeometry 0x12935D0 -> a full scene-grid query + the
// draws) with the light's context + "_WATER". materials/water.material.json (no mod overrides it): DIRECTIONAL_LIGHTING_WATER
// = water.state (Replace, depth write), OMNI_LIGHTING_NO_SHADOW_WATER = add_offset.state (Add = ONE,ONE, no depth write),
// both shaders/water_lighting.shader (stock and ACE's copy alike): rgb = colour * length(lightAmbientColor) * (N.L*0.5+0.5),
// alpha = 1. A light's ambient colour is LightNode +0x994 (3 floats; the loop's uniforms 0x128E470: "lightAmbientColor"); no
// animated light of any installed mod sets one (0 of 129), and Light::set_ambient_color is only used on the sky's and the
// portrait's directional lights. So a light with ambient (0,0,0) adds rgb +0 (exact in UNORM) and alpha +1 on fragments
// that the full-screen directional pass before it (directional lights come first in the loop) already wrote with alpha 1
// (same shader, geometry, polygon offset and depth test; it writes depth, so a fragment that passes for the point light
// passed for it) -> clamped to 1: the buffer cannot change. The skip leaves the callback as is (scissor set and reset)
// and only drops its drawGeometry call; the per-light uniforms of the loop still run. Lights with ambient != 0, loops
// without a full-screen directional light first, and every other forward loop (forward.pipeline, portrait) draw as stock.
static const Site kSiteDrawGeo = { 0x12935D0, {0x48,0x8B,0xC4,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x81,0xEC,0xD0}, 6,
                                   "Horde drawGeometry (light_water_skip)" };
static bool g_lwDropDraw;                // set around one forward callback: its drawGeometry call returns at once
static bool g_lwDirSeen;                 // this WATER loop drew a full-screen directional light
static int g_lwQualIdx;                  // qualifying lights so far in this loop (verify picks one)
struct LwStats { int64_t loops, skipped, offDrawn, dir, ambient, noDir, verified, changed, verifyState; };
static LwStats g_lw;
static int64_t g_lwLoopN, g_lwStatT;

static void hk_draw_geo(void* r, uint64_t cls, void* ctx, float fs, float fe, int64_t lod, uint64_t p7, uint64_t p8) {
    if (g_lwDropDraw) { g_lwDropDraw = false; return; }
    g_drawGeoOrig(r, cls, ctx, fs, fe, lod, p7, p8);
}
// the forward lambda's capture: [0] renderer, [1] class, [2] const std::string* suffix (the pipeline command's attribute;
// MSVC layout: SSO buffer or heap pointer at +0, size +0x10, capacity +0x18). Read every call (a few loads): a pipeline
// reload may put another string at the same address.
static bool eng_str_is(const uint8_t* s, const char* want, size_t n) {   // MSVC std::string == want
    if (!s) return false;
    uint64_t size = *(const uint64_t*)(s + 0x10), capa = *(const uint64_t*)(s + 0x18);
    if (size != n || capa < size) return false;
    const char* p = capa > 15 ? *(const char* const*)s : (const char*)s;
    return p && !memcmp(p, want, n);
}
// gfx_light_once (gfx.h light_once_arm): a light drawn with DIRECTIONAL_LIGHTING_FORWARD (its lighting context LightNode
// +0x938 + "_" + the loop's suffix, as 0x1286930 builds it; only forward.pipeline's loop has the default suffix "FORWARD")
// must add once per pixel PER LEVEL OF DETAIL: drawGeometry 0x12935D0 (lod -1, the default) draws the scene twice, a LOD 0
// pass on frustum slice [start, 0.41] and then a LOD 1 pass on [0.39, end], each through 0x1294070, which sets lodLevels
// (0x12A1B90 -> Renderer +0x444) and draws its queue. The voxel forward light shader (dir_lighting_f) scales each
// LOD's light by a distance weight and the two passes add up - so the stencil goes back to 0 before EACH of these passes (hk_geo_queue), not once
// per light: with one clear per light the LOD 0 pass (weight 0 far away) took the pixels of the LOD 1 pass and the far
// terrain went black (round 4, run 20261121_132853). Scissor off for the clear, write mask all ones, clear value 0;
// each restored. Four clears per frame (sun and moon, 2 LODs each).
static const Site kSiteGeoQueue = { 0x1294070, {0x48,0x8B,0xC4,0x44,0x89,0x48,0x20,0x4C,0x89,0x40,0x18,0x89,0x50,0x10,0x55,0x53}, 7,
                                    "Horde geometry queue + draw for one LOD (gfx_light_once)" };
typedef void (*geoq_t)(void* r, uint32_t cls, void* ctx, uint32_t ctxId, float fs, float fe, int lod, uint8_t p8, void* p9);
static geoq_t g_geoQOrig;
static bool g_loInLight;                 // inside an armed light's forward draw (render thread)
static int64_t g_loClears;
static void lo_clear_stencil() {
    GLboolean sc = glIsEnabled(GL_SCISSOR_TEST);
    GLint wm = -1, cv = 0;
    glGetIntegerv(GL_STENCIL_WRITEMASK, &wm);
    glGetIntegerv(GL_STENCIL_CLEAR_VALUE, &cv);
    if (sc) glDisable(GL_SCISSOR_TEST);
    if (wm != -1) glStencilMask(0xFFFFFFFFu);
    if (cv) glClearStencil(0);
    glClear(GL_STENCIL_BUFFER_BIT);
    if (cv) glClearStencil(cv);
    if (wm != -1) glStencilMask((GLuint)wm);
    if (sc) glEnable(GL_SCISSOR_TEST);
    if (++g_loClears == 1) {
        GLint bits = -1, dfb = -1;
        glGetIntegerv(GL_STENCIL_BITS, &bits);
        glGetIntegerv(0x8CA6, &dfb);     // GL_DRAW_FRAMEBUFFER_BINDING
        logf("gfx_light_once: first stencil clear (draw framebuffer %d, %d stencil bits%s; scissor was %s, write mask 0x%X, clear value %d)", dfb, bits,
             bits == 0 ? ": NO stencil buffer, stock lighting" : "", sc ? "on" : "off", (unsigned)wm, cv);
    }
}
// true = this light draws with the armed add_once.state (its LOD passes then clear the stencil first)
static bool lo_before_light(void* cap, const uint8_t* light) {
    if (!g_geoQOrig) return false;       // without the per-LOD clear the stencil test must stay off (stock values)
    if (!eng_str_is(light + 0x938, "DIRECTIONAL_LIGHTING", 20) || !eng_str_is(cap ? ((const uint8_t**)cap)[2] : nullptr, "FORWARD", 7)) return false;
    return gfx::light_once_arm();
}
static void hk_geo_queue(void* r, uint32_t cls, void* ctx, uint32_t ctxId, float fs, float fe, int lod, uint8_t p8, void* p9) {
    if (g_loInLight) lo_clear_stencil();
    g_geoQOrig(r, cls, ctx, ctxId, fs, fe, lod, p8, p9);
}
static bool lw_suffix_is_water(void* cap) {
    const uint8_t* s = cap ? ((const uint8_t**)cap)[2] : nullptr;
    if (!s) return false;
    uint64_t size = *(const uint64_t*)(s + 0x10), capa = *(const uint64_t*)(s + 0x18);
    if (size != 5 || capa < size) return false;
    const char* p = capa > 15 ? *(const char* const*)s : (const char*)s;
    return p && !memcmp(p, "WATER", 5);
}
// 0 = draw as stock, 1 = the draw cannot change the buffer
static int lw_qualifies(void* cap, const uint8_t* light, float x, float y, float w, float h) {
    if (!light || !lw_suffix_is_water(cap)) return 0;
    if (*(const char*)(light + 0x984)) {                       // directional
        if (x == 0.0f && y == 0.0f && w == 1.0f && h == 1.0f) g_lwDirSeen = true;
        g_lw.dir++;
        return 0;
    }
    if (!g_lwDirSeen) { g_lw.noDir++; return 0; }
    const float* amb = (const float*)(light + 0x994);
    if (amb[0] != 0.0f || amb[1] != 0.0f || amb[2] != 0.0f) { g_lw.ambient++; return 0; }
    return 1;
}
// light_water_verify: draw the light anyway and compare its screen rect (+ 4 px) in the bound target before and after
static void lw_verify_draw(void* cap, uint8_t* light, float x, float y, float w, float h) {
    GLint vp[4] = {0}, pack = 0, rowLen = 0, align = 4, rfb = 0, dfb = 0;
    glGetIntegerv(GL_VIEWPORT, vp);
    glGetIntegerv(0x88ED, &pack);        // GL_PIXEL_PACK_BUFFER_BINDING
    glGetIntegerv(0x0D02, &rowLen);      // GL_PACK_ROW_LENGTH
    glGetIntegerv(0x0D05, &align);       // GL_PACK_ALIGNMENT
    glGetIntegerv(0x8CAA, &rfb);         // GL_READ_FRAMEBUFFER_BINDING
    glGetIntegerv(0x8CA6, &dfb);         // GL_DRAW_FRAMEBUFFER_BINDING
    int x0 = vp[0] + (int)floorf(x * vp[2]) - 4, y0 = vp[1] + (int)floorf(y * vp[3]) - 4;
    int x1 = vp[0] + (int)ceilf((x + w) * vp[2]) + 4, y1 = vp[1] + (int)ceilf((y + h) * vp[3]) + 4;
    if (x0 < vp[0]) x0 = vp[0];
    if (y0 < vp[1]) y0 = vp[1];
    if (x1 > vp[0] + vp[2]) x1 = vp[0] + vp[2];
    if (y1 > vp[1] + vp[3]) y1 = vp[1] + vp[3];
    int rw = x1 - x0, rh = y1 - y0;
    if (pack || rowLen || rfb != dfb || rw <= 0 || rh <= 0 || align < 1 || align > 8) {
        g_lw.verifyState++; g_lwVerTot[2]++;
        g_lightFwdOrig(cap, light, x, y, w, h);
        return;
    }
    size_t stride = ((size_t)rw * 4 + align - 1) / align * align, n = stride * rh;
    if (g_lwBufA.size() < n) { g_lwBufA.resize(n); g_lwBufB.resize(n); }
    glReadPixels(x0, y0, rw, rh, GL_RGBA, GL_UNSIGNED_BYTE, g_lwBufA.data());
    g_lightFwdOrig(cap, light, x, y, w, h);
    glReadPixels(x0, y0, rw, rh, GL_RGBA, GL_UNSIGNED_BYTE, g_lwBufB.data());
    int64_t diff = 0;
    for (int row = 0; row < rh; row++) {
        const uint32_t* a = (const uint32_t*)(g_lwBufA.data() + row * stride);
        const uint32_t* b = (const uint32_t*)(g_lwBufB.data() + row * stride);
        for (int i = 0; i < rw; i++) diff += a[i] != b[i];
    }
    g_lw.verified++; g_lwVerTot[0]++;
    if (diff) {
        g_lw.changed++; g_lwVerTot[1]++;
        if (g_lw.changed <= 5)
            logf("light_water_verify: MISMATCH: light %p (radius %.1f) changed %lld of %d pixels in [%d,%d %dx%d]", light, *(float*)(light + 0x97C),
                 (long long)diff, rw * rh, x0, y0, rw, rh);
    }
}
static void lw_loop_begin(int64_t now) {
    g_lwDirSeen = false;
    g_lwQualIdx = 0;
    g_lwLoopN++;
    if (!g_lwStatT) { g_lwStatT = now; return; }
    if (now - g_lwStatT < 60 * g_qpf.QuadPart) return;
    const LwStats& s = g_lw;
    logf("light_water_skip %s: last minute %lld forward loops, %lld water draws skipped (point lights, ambient 0), %lld skippable but drawn "
         "(switch off), drawn as stock: %lld directional, %lld ambient != 0, %lld before a full-screen directional light", g_lwOn ? "on" : "off",
         (long long)s.loops, (long long)s.skipped, (long long)s.offDrawn, (long long)s.dir, (long long)s.ambient, (long long)s.noDir);
    if (g_lwVerify)
        logf("light_water_verify: %lld skippable water draws drawn and compared, %lld changed the buffer, %lld not checkable (GL state)",
             (long long)s.verified, (long long)s.changed, (long long)s.verifyState);
    g_lw = LwStats{};
    g_lwStatT = now;
}

static void hk_light_loop(void* r, uint64_t p2, uint64_t noShadows, int64_t* fn) {
    void* impl = fn ? (void*)fn[7] : nullptr;
    void* vt = impl ? *(void**)impl : nullptr;
    int kind = vt == g_eng + kRvaDeferredLambdaVt ? 1 : vt == g_eng + kRvaForwardLambdaVt ? 2 : 0;
    if (kind == 2 && g_drawGeoOrig) { lw_loop_begin(now_qpc()); g_lw.loops++; }
    if (!g_lpMain) { g_ls.otherLoops++; g_lightLoopOrig(r, p2, noShadows, fn); return; }
    int qi = kind == 1 ? 2 : kind == 2 ? 4 : -1;
    if (qi >= 0) { lp_mark(qi); g_lpQFlags[g_lpSlot] |= (uint8_t)(kind == 1 ? 2 : 4); }
    g_lpKind = kind;
    int64_t t0 = now_qpc();
    g_lightLoopOrig(r, p2, noShadows, fn);
    int64_t dt = now_qpc() - t0;
    g_lpKind = 0;
    if (qi >= 0) lp_mark(qi + 1);
    if (kind == 1) { g_ls.defLoops++; g_ls.defCpu += dt; }
    else if (kind == 2) { g_ls.fwdLoops++; g_ls.fwdCpu += dt; }
    else g_ls.otherLoops++;
}
static void hk_light_collect(void* r, uint64_t p2, uint64_t* out, int64_t* in) {
    int64_t t0 = now_qpc();
    g_lightCollectOrig(r, p2, out, in);
    if (!g_lpMain || !g_lpKind) return;
    g_ls.collCpu += now_qpc() - t0;
    int64_t cand = in ? (in[1] - in[0]) / 0x68 : 0, sel = out ? (int64_t)(out[1] - out[0]) / 8 : 0;
    if (g_lpKind == 1) { g_ls.defCand += cand; g_ls.defSel += sel; } else { g_ls.fwdCand += cand; g_ls.fwdSel += sel; }
}
static void hk_light_def(void* cap, uint8_t* light, float x, float y, float w, float h) {
    if (g_lpMain && g_lpKind == 1 && light) {
        g_ls.defDrawn++;
        g_ls.defInside += (w == 1.0f && h == 1.0f);
        float a = w * h; g_ls.defArea += a < 0.0f ? 0.0f : (a > 1.0f ? 1.0f : a);
        g_ls.defRadius += *(float*)(light + 0x97C);
    }
    bool bounds = false;
    if (g_dbOn && light && !*(char*)(light + 0x984)) {   // point lights only (+0x984: directional)
        if (!g_dbState) {
            p_glDepthBoundsEXT = (glDepthBoundsEXT_t)wglGetProcAddress("glDepthBoundsEXT");
            g_dbState = p_glDepthBoundsEXT ? 1 : -1;
            logf("light_depth_bounds: glDepthBoundsEXT %s", g_dbState > 0 ? "available: on" : "NOT available: off");
        }
        uint8_t* r = cap ? *(uint8_t**)cap : nullptr;
        uint8_t* cam = r ? *(uint8_t**)(r + 0x420) : nullptr;
        double zmin, zmax;
        if (g_dbState > 0 && cam && sphere_depth_range(cam, (const float*)(light + 0x920), *(float*)(light + 0x97C) + 1.0f, zmin, zmax)) {
            glEnable(kGlDepthBoundsTest);
            p_glDepthBoundsEXT(zmin, zmax);
            bounds = true;
            g_dbSet++;
        } else g_dbNone++;
    }
    g_lightDefOrig(cap, light, x, y, w, h);
    if (bounds) glDisable(kGlDepthBoundsTest);
}
static void hk_light_fwd_body(void* cap, uint8_t* light, float x, float y, float w, float h);
static void hk_light_fwd(void* cap, uint8_t* light, float x, float y, float w, float h) {
    if (!(light && g_feat.gfxLightOnce)) { hk_light_fwd_body(cap, light, x, y, w, h); return; }
    g_loInLight = lo_before_light(cap, light);
    hk_light_fwd_body(cap, light, x, y, w, h);
    g_loInLight = false;
}
static void hk_light_fwd_body(void* cap, uint8_t* light, float x, float y, float w, float h) {
    if (g_lpMain && g_lpKind == 2 && light) {
        g_ls.fwdDrawn++;
        float a = w * h; g_ls.fwdArea += a < 0.0f ? 0.0f : (a > 1.0f ? 1.0f : a);
    }
    if (!g_drawGeoOrig || !lw_qualifies(cap, light, x, y, w, h)) { g_lightFwdOrig(cap, light, x, y, w, h); return; }
    // verify: about one light every 16th WATER loop, a different one each time
    if (g_lwVerify && (g_lwLoopN & 15) == 0 && g_lwQualIdx++ == (int)((g_lwLoopN >> 4) % 32)) { lw_verify_draw(cap, light, x, y, w, h); return; }
    if (!g_lwOn) { g_lw.offDrawn++; g_lightFwdOrig(cap, light, x, y, w, h); return; }
    g_lwDropDraw = true;
    g_lightFwdOrig(cap, light, x, y, w, h);
    g_lwDropDraw = false;                // normally already reset by hk_draw_geo
    g_lw.skipped++;
    if (g_lpMain) g_ls.fwdSkipped++;
}

static void hk_render(void* r, uint8_t* cam, void* pipe) {
    bool lp = g_feat.lightProbe && lp_frame_begin(pipe);
    g_renderOrig(r, cam, pipe);
    if (lp) lp_frame_end();
    g_renderSeq++;
    if (g_feat.terrainRecolorOnce && g_feat.gfxDiag) check_remesh_request(now_qpc());
    if (!cam) return;
    int h = *(int*)(cam + 0x94);
    int64_t now = now_qpc();
    int slot = -1, oldest = 0;
    for (int i = 0; i < 8; i++) {
        if (g_cams[i].handle == h) { slot = i; break; }
        if (g_cams[i].t < g_cams[oldest].t) oldest = i;
    }
    if (slot >= 0) { g_cams[slot].t = now; g_cams[slot].renders++; g_cams[slot].pipe = pipe; }
    else g_cams[oldest] = CamRec{ h, now, 1, pipe };
}

// the sun's shadow cascades (render thread only)
static float g_shadowMats[4][16];
static float g_splitDists[4];
static int64_t g_shadowT;
static int g_sunHandle;
static int64_t g_shadowCalls;
static void hk_shadow(void* r, uint8_t* light, void* p3, float f4, float f5, int i6) {
    if (g_lpMain) {                                               // light_probe: shadow passes of the main view
        int64_t t0 = now_qpc();
        g_shadowOrig(r, light, p3, f4, f5, i6);
        g_ls.shCpu += now_qpc() - t0;
        g_ls.shPasses++;
        if (light && *(uint8_t*)(light + 0x984)) g_ls.shSun++;
        if (light != g_lpShLast) { g_ls.shLights++; g_lpShLast = light; }
    } else {
        g_shadowOrig(r, light, p3, f4, f5, i6);
    }
    g_shadowCalls++;
    if (!light || !*(uint8_t*)(light + 0x984)) return;            // directional light (the sun) only
    memcpy(g_shadowMats, light + 0x9E4, sizeof(g_shadowMats));
    memcpy(g_splitDists, light + 0x9D4, sizeof(g_splitDists));
    g_shadowT = now_qpc();
    g_sunHandle = *(int*)(light + 0x94);
}

// does the box (min xyz, max xyz) reach a shadow cascade? Horde matrices are column-major (m[col*4 + row]); the sun is
// orthographic, so the projected x / y bounds of the box are centre +- sum |m| * half extent. A box whose x/y range
// overlaps the cascade's map area can cast a shadow there; depth is not tested (conservative).
static float g_shadowLo = -1.0f, g_shadowHi = 1.0f;   // the map area in projected units ([-1,1] until the probe says [0,1])
static bool in_shadow_cascades(const float* b) {
    float c[3] = { (b[0] + b[3]) * 0.5f, (b[1] + b[4]) * 0.5f, (b[2] + b[5]) * 0.5f };
    float e[3] = { (b[3] - b[0]) * 0.5f, (b[4] - b[1]) * 0.5f, (b[5] - b[2]) * 0.5f };
    for (int k = 0; k < 4; k++) {
        const float* m = g_shadowMats[k];
        bool inside = true;
        for (int row = 0; row < 2 && inside; row++) {
            float p = m[row] * c[0] + m[4 + row] * c[1] + m[8 + row] * c[2] + m[12 + row];
            float r = fabsf(m[row]) * e[0] + fabsf(m[4 + row]) * e[1] + fabsf(m[8 + row]) * e[2];
            if (p + r < g_shadowLo || p - r > g_shadowHi) inside = false;
        }
        if (inside) return true;
    }
    return false;
}

// Per controller (render thread only): poses seen, the Horde handle of the first node its last pose moved, and the
// node standing for the entity (cached, re-chosen every 16 checks). Keyed by controller, checked against its skeleton
// (a new controller at a reused address starts over); entries not seen for a minute are dropped.
struct CtrlSeen { uint8_t* skel; uint32_t poses; int64_t last; int boneH; int entH; uint32_t entAge; };
static std::unordered_map<uint8_t*, CtrlSeen> g_seen;
static int64_t g_seenPurgeT;
static CtrlSeen& seen_of(uint8_t* ctrl, int64_t now) {
    if (now - g_seenPurgeT > 60 * g_qpf.QuadPart) {
        for (auto it = g_seen.begin(); it != g_seen.end();) { if (now - it->second.last > 60 * g_qpf.QuadPart) it = g_seen.erase(it); else ++it; }
        g_seenPurgeT = now;
    }
    uint8_t* skel = *(uint8_t**)(ctrl + 8);
    CtrlSeen& s = g_seen[ctrl];
    if (!s.last || s.skel != skel) s = CtrlSeen{ skel, 0, now, 0, 0, 0 };
    s.last = now;
    return s;
}

// The pose moves the bone nodes with SceneNode::setTransform (matrix 0x1279B80 or t/r/s 0x1279C50); hooks on both note
// the first node a pose moves. (Reading the handle out of the bone's RenderNode was tried first: it sits at a different
// offset per RenderNode kind and the first plausible int is often a node shared by many entities, run 20261119_100332.)
static CtrlSeen* g_cur;                 // controller being posed (skip mode)
static uint8_t* g_probeCtrl;            // controller being posed (probe sample)
static DWORD g_poseTid;                 // the thread running the poses (render thread); setTransform runs on others too
static int g_probeSet[8], g_probeSetN;  // handles set during the probed pose
static void note_set(uint8_t* node) {
    if (!node || GetCurrentThreadId() != g_poseTid) return;
    int h = *(int*)(node + 0x94);
    if (g_cur && !g_cur->boneH) g_cur->boneH = h;
    if (g_probeCtrl) {
        for (int i = 0; i < g_probeSetN; i++) if (g_probeSet[i] == h) return;
        if (g_probeSetN < 8) g_probeSet[g_probeSetN++] = h;
    }
}
// anim_gpu_probe=1 (measurement only): of the poses that run, how many could a GPU pose take over: no blend between two
// animations (controller +0xB0 and +0xFC > 0), no per-bone offsets (+0x100: rotate_bones_to_face etc.), and nothing attached
// to a joint (a joint node the pose moves has Horde children: SceneNode children vector +0x130..+0x138). Every 7th pose
// that runs (on the render thread or replayed from the workers) is classified; per minute in hook.log.
struct GpuProbe { int64_t n, blend, offs, attach, ok, t; };
static GpuProbe g_gp;
static uint32_t g_gpSeq;
static bool g_gpOn, g_gpAttach;
static void gp_note(uint8_t* node) {
    if (!g_gpOn || GetCurrentThreadId() != g_poseTid) return;
    uint8_t** b = *(uint8_t***)(node + 0x130); uint8_t** e = *(uint8_t***)(node + 0x138);
    if (b && e > b) g_gpAttach = true;
}
static bool gp_begin() {
    if (!g_feat.animGpuProbe || (++g_gpSeq % 7) != 0) return false;
    g_gpOn = true; g_gpAttach = false;
    return true;
}
static void gp_end(uint8_t* ctrl, int64_t now) {
    g_gpOn = false;
    bool blend = *(char*)(ctrl + 0xB0) && *(int*)(ctrl + 0xFC) > 0, offs = *(char*)(ctrl + 0x100) != 0;
    g_gp.n++; g_gp.blend += blend; g_gp.offs += offs; g_gp.attach += g_gpAttach; g_gp.ok += !blend && !offs && !g_gpAttach;
    if (!g_gp.t) g_gp.t = now;
    else if (now - g_gp.t > 60 * g_qpf.QuadPart) {
        double n = g_gp.n ? (double)g_gp.n : 1.0;
        logf("anim_gpu_probe: last minute %lld poses sampled: blend %.1f %%, per-bone offsets %.1f %%, something on a joint %.1f %% "
             "-> a GPU pose could take %.1f %%", g_gp.n, 100.0 * g_gp.blend / n, 100.0 * g_gp.offs / n, 100.0 * g_gp.attach / n, 100.0 * g_gp.ok / n);
        g_gp = GpuProbe{}; g_gp.t = now;
    }
}
static void hk_setmat(uint8_t* node, const float* m) { if (g_cur || g_probeCtrl) note_set(node); gp_note(node); g_setMatOrig(node, m); }
static void hk_settrs(uint8_t* node, const float* t, const float* r, const float* s) { if (g_cur || g_probeCtrl) note_set(node); gp_note(node); g_setTrsOrig(node, t, r, s); }

// From the moved bone node up: the highest of it and its first 12 ancestors whose box is valid, not empty and at most
// 96 blocks across, stopping at the first box-less node above a valid one (group nodes carry no box; the scene root
// is handle 1). anim_skip_level >= 0: that many parents above the bone node instead (tests).
static bool climb_box_ok(const float* b) {
    return box_ok(b) && (b[3] - b[0]) + (b[4] - b[1]) + (b[5] - b[2]) > 0.0f && b[3] - b[0] <= 96 && b[4] - b[1] <= 96 && b[5] - b[2] <= 96;
}
static uint8_t* climb(uint8_t* n, int level) {
    if (level >= 0) {
        for (int i = 0; i < level; i++) { uint8_t* p = *(uint8_t**)(n + 0x88); if (!p || *(int*)(p + 0x94) <= 1) break; n = p; }
        return n;
    }
    uint8_t* best = nullptr;
    for (int i = 0; i <= 12 && n && *(int*)(n + 0x94) > 1; i++, n = *(uint8_t**)(n + 0x88)) {
        if (climb_box_ok((const float*)(n + 0x118))) best = n;
        else if (best) break;
    }
    return best;
}
static uint8_t* entity_node(CtrlSeen& s, int level) {
    if (s.entH && (++s.entAge & 15)) { uint8_t* n = node_of(s.entH); if (n) return n; }
    s.entH = 0;
    uint8_t* bone = s.boneH ? node_of(s.boneH) : nullptr;
    if (!bone) return nullptr;
    uint8_t* n = climb(bone, level);
    if (n) s.entH = *(int*)(n + 0x94);
    return n;
}

static int64_t g_poses, g_skips, g_noNode, g_young, g_statT;
static void destroy_fn(int64_t* fn) {
    int64_t* impl = (int64_t*)fn[7];
    if (impl) { typedef void (*del_t)(int64_t*, bool); ((del_t)((void**)*impl)[4])(impl, impl != fn); }
    fn[7] = 0;
}
// the frusta to test, rebuilt after every Renderer::render (so once per frame) and at least every 100 ms: perspective
// cameras rendered in the last 250 ms with a valid frustum
static const uint8_t* g_useFr[8];
static int g_useN;
static int64_t g_useSeq = -1, g_useT;
static void build_cam_list(int64_t now) {
    g_useSeq = g_renderSeq; g_useT = now; g_useN = 0;
    for (const CamRec& c : g_cams) {
        if (!c.handle || now - c.t > g_qpf.QuadPart / 4) continue;
        uint8_t* cam = node_of(c.handle);
        if (!cam || *(int*)(cam + 0x90) != 6 || !frustum_ok(cam) || frustum_whole_map(cam)) continue;
        g_useFr[g_useN++] = cam + 0x230;
    }
}
static bool someone_sees(uint8_t* node, int64_t now) {
    float b[6];
    memcpy(b, node + 0x118, sizeof(b));
    if (!box_ok(b)) return true;
    float m = (float)g_feat.animSkipMargin;
    b[0] -= m; b[1] -= m; b[2] -= m; b[3] += m; b[4] += m; b[5] += m;
    if (g_useSeq != g_renderSeq || now - g_useT > g_qpf.QuadPart / 10) build_cam_list(now);
    if (!g_useN) return true;                                   // nothing rendered lately: do not guess
    for (int i = 0; i < g_useN; i++)
        if (!((cullbox_t)(g_eng + kRvaCullBox))(g_useFr[i], b)) return true;
    if (g_shadowT && now - g_shadowT <= g_qpf.QuadPart / 4 && in_shadow_cascades(b)) return true;
    return false;
}

// ---- probe (anim_probe=1)
static int g_probeSamples;
static FILE* g_probeFile;
static int64_t g_probeStart;
static void probe_dump_node(FILE* f, const char* what, uint8_t* n, int64_t now) {
    const float* b = (const float*)(n + 0x118);
    const float* a = (const float*)(n + 0x48);
    fprintf(f, "    %-8s type %d handle %d box (%.1f %.1f %.1f)-(%.1f %.1f %.1f) %s abs pos (%.1f %.1f %.1f)", what, *(int*)(n + 0x90), *(int*)(n + 0x94),
            b[0], b[1], b[2], b[3], b[4], b[5], box_ok(b) ? "ok" : "INVALID", a[12], a[13], a[14]);
    for (const CamRec& c : g_cams) {
        if (!c.handle) continue;
        uint8_t* cam = node_of(c.handle);
        if (!cam || *(int*)(cam + 0x90) != 6 || !box_ok(b)) continue;
        fprintf(f, " | cam %d %s", c.handle, ((cullbox_t)(g_eng + kRvaCullBox))(cam + 0x230, b) ? "outside" : "INSIDE");
    }
    if (g_shadowT && box_ok(b)) {
        float c3[3] = { (b[0] + b[3]) * 0.5f, (b[1] + b[4]) * 0.5f, (b[2] + b[5]) * 0.5f };
        fprintf(f, " | shadow xy");
        for (int k = 0; k < 4; k++) {
            const float* m = g_shadowMats[k];
            fprintf(f, " [%.2f %.2f]", m[0] * c3[0] + m[4] * c3[1] + m[8] * c3[2] + m[12], m[1] * c3[0] + m[5] * c3[1] + m[9] * c3[2] + m[13]);
        }
    }
    fprintf(f, "\n");
    (void)now;
}
static void probe_sample(uint8_t* ctrl) {
    int64_t now = now_qpc();
    if (!g_probeFile) {
        g_probeFile = open_run_file(L"anim_probe.txt", L"w");
        if (!g_probeFile) { g_probeSamples = 1 << 30; return; }
        fprintf(g_probeFile, "anim_probe: scene nodes behind animated entities (one sample per controller, 60 controllers)\n");
        for (const CamRec& c : g_cams) {
            if (!c.handle) continue;
            uint8_t* cam = node_of(c.handle);
            bool ok = cam && *(int*)(cam + 0x90) == 6 && frustum_ok(cam);
            fprintf(g_probeFile, "camera handle %d rendered %.0f ms ago (%lld renders), node %s type %d pos (%.1f %.1f %.1f) frustum %s\n", c.handle,
                    (now - c.t) * 1000.0 / g_qpf.QuadPart, (long long)c.renders, cam ? "ok" : "GONE", cam ? *(int*)(cam + 0x90) : -1,
                    cam ? *(float*)(cam + 0x300) : 0, cam ? *(float*)(cam + 0x304) : 0, cam ? *(float*)(cam + 0x308) : 0,
                    !cam ? "-" : !ok ? "DEGENERATE (ignored)" : frustum_whole_map(cam) ? "orthographic over the whole map (fog of war, ignored)" : frustum_ortho(cam) ? "orthographic, small (used while recent)" : "perspective (used while recent)");
            if (cam) {
                const float* fr = (const float*)(cam + 0x230);
                fprintf(g_probeFile, "    frustum planes");
                for (int i = 0; i < 6; i++) fprintf(g_probeFile, " [%.3f %.3f %.3f %.1f]", fr[i * 4], fr[i * 4 + 1], fr[i * 4 + 2], fr[i * 4 + 3]);
                fprintf(g_probeFile, " origin (%.1f %.1f %.1f)\n", fr[24], fr[25], fr[26]);
            }
            char pn[256];
            resource_name(c.pipe, pn, sizeof(pn));
            fprintf(g_probeFile, "    pipeline %p name %s\n", c.pipe, pn[0] ? pn : "(not found)");
        }
        fprintf(g_probeFile, "sun handle %d, updateShadowMap calls %lld, shadow data %.0f ms old, split dists %.1f %.1f %.1f %.1f\n", g_sunHandle,
                (long long)g_shadowCalls, g_shadowT ? (now - g_shadowT) * 1000.0 / g_qpf.QuadPart : -1.0, g_splitDists[0], g_splitDists[1], g_splitDists[2],
                g_splitDists[3]);
        for (int k = 0; k < 4; k++) {
            fprintf(g_probeFile, "shadowMat %d:", k);
            for (int i = 0; i < 16; i++) fprintf(g_probeFile, " %.5f", g_shadowMats[k][i]);
            fprintf(g_probeFile, "\n");
        }
    }
    FILE* f = g_probeFile;
    uint8_t* skel = *(uint8_t**)(ctrl + 8);
    fprintf(f, "ctrl %p skeleton %p", ctrl, skel);
    uint8_t* head = skel ? *(uint8_t**)(skel + 0x10) : nullptr;
    uint8_t* first = head ? *(uint8_t**)head : nullptr;
    if (skel) fprintf(f, " bones %llu", (unsigned long long)*(uint64_t*)(skel + 0x18));
    if (first && first != head) {
        const char* name = *(uint64_t*)(first + 0x10 + 24) > 15 ? *(const char**)(first + 0x10) : (const char*)(first + 0x10);
        fprintf(f, " first bone '%.40s'", name);
    }
    fprintf(f, " | nodes moved by its pose:");
    for (int i = 0; i < g_probeSetN; i++) fprintf(f, " %d", g_probeSet[i]);
    fprintf(f, "\n");
    uint8_t* bone = g_probeSetN ? node_of(g_probeSet[0]) : nullptr;
    if (bone) {
        uint8_t* n = bone;
        for (int lvl = 0; n && lvl < 10 && *(int*)(n + 0x94) > 1; lvl++) {
            char what[16]; snprintf(what, sizeof(what), "up %d", lvl);
            probe_dump_node(f, what, n, now);
            n = *(uint8_t**)(n + 0x88);
        }
        uint8_t* chosen = climb(bone, -1);
        fprintf(f, "    auto choice: handle %d, seen by a used camera or the sun: %s\n", chosen ? *(int*)(chosen + 0x94) : -1,
                chosen ? (someone_sees(chosen, now) ? "yes" : "NO (would be skipped)") : "- (never skipped)");
    }
    fflush(f);
    if (++g_probeSamples >= 60) {
        fprintf(f, "done\n");
        fclose(f); g_probeFile = nullptr;
        logf("anim_probe: anim_probe.txt written (60 controllers)");
    }
}

// ---------------------------------------------------------------- Animation "CPU multi-threaded" (anim_mode=1; exact)
// The client frame (0x231000) fires the "render frame start" signal (0x23B160 on renderer +0xA00: every frame callback,
// among them "update animation" 0xBC1200 per animated entity -> controller update 0xBC52D0 -> pose step 0xBC1630), then
// renders. In this mode a pose step due inside that signal is queued instead of run: its std::function argument is moved
// into the queue and the entity is held by a strong reference. When the signal returns, the queued pose steps run on
// worker threads plus the render thread (the engine's own code, unchanged); RenderNode::set_transform (0x873920, the
// only Horde call on that path once the bones exist) is recorded on those threads and the recorded calls are replayed
// on the render thread in the original queue order before the frame renders. So Horde sees the same calls with the same
// matrices in the same order as in the stock game: same picture.
// Thread safety of the pose step off the render thread (decompile): MoveNodes' profiler scope ("ani move nodes",
// 0x7A6C10) is a no-op on threads that never enabled the profiler (thread-local flag); its strings, the controller's
// blend map nodes (0xBC5410) and std::function copies use operator new (CRT heap, thread-safe); the interpolation and
// matrix code is pure; the skeleton's bone map and the animation data are only read; each controller is posed by one
// thread. The exception: Skeleton::get_bone_node creates a missing bone (0xBC7780, Horde node creation). So a
// controller only goes to the workers once a pose on the render thread created nothing for its current (skeleton, bone
// count, animation); a creation on a worker anyway is serialized, logged, and switches the mode off for the session.
// Workers: the "CPU cores used" Auto rule (physical cores - 2, as option 2 / 4 / 6), minus the 2 game threads, max 4;
// fewer than 6 cores = no workers = this mode behaves as CPU (stock). Small batches run inline.
static const Site kSiteUpdAnim = { 0xBC1200, {0x41,0x56,0x48,0x83,0xEC,0x50,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6,
                                   "update animation frame callback (anim_mode)" };
static const Site kSiteSignal = { 0x23B160, {0x40,0x55,0x56,0x57,0x41,0x56,0x41,0x57,0x48,0x83,0xEC,0x60,0x48,0xC7,0x44,0x24}, 6,
                                  "core::Slot<FrameStartInfo>::Signal (anim_mode)" };
static const Site kSiteSetXf = { 0x873920, {0x40,0x53,0x55,0x56,0x57,0x41,0x56,0x48,0x83,0xEC,0x70,0x48,0xC7,0x44,0x24,0x20}, 5,
                                 "RenderNode::set_transform (anim_mode)" };
static const Site kSiteBoneNew = { 0xBC7780, {0x48,0x8B,0xC4,0x48,0x89,0x50,0x10,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24}, 7,
                                   "Skeleton bone creation (anim_mode tripwire)" };
static const uint32_t kRvaLockEntity = 0xBB4AD0;   // weak -> shared_ptr {ptr, control block}
typedef void (*updanim_t)(int64_t* cap, uint64_t a2, uint64_t a3, uint64_t a4);
typedef void (*signal_t)(void* slot, void* info);
typedef void (*setxf_t)(void* self, const float* m);
typedef void* (*bonenew_t)(void* skel, void* out, void* name, uint64_t a4);
typedef void* (*lockent_t)(void* weak, void* out);
static updanim_t g_updAnimOrig;
static signal_t g_signalOrig;
static setxf_t g_setXfOrig;
static bonenew_t g_boneNewOrig;

struct XfRec { void* self; float m[16]; };
struct AmJob {
    uint8_t* ctrl;
    bool gp;                            // anim_gpu_probe: classify this one at replay
    int64_t fn[8];                      // the moved std::function (MSVC: 0x38 bytes storage, impl pointer at [7])
    int64_t fnCopy[8];                  // verify mode: a copy, to pose the controller a second time on the render thread
    bool verify;
    CtrlSeen* seen;                     // anim_offscreen_skip bookkeeping (bone handle noted at replay)
    std::vector<XfRec> rec;
    volatile LONG failed;
};
struct AmCtrl { void* skel; void* anim; uint64_t bones; int64_t last; bool ok; };
struct AmKeep { void* ptr; uint8_t* cb; };
static std::vector<std::unique_ptr<AmJob>> g_amJobs;   // render thread; reused. Stable addresses: a small std::function
                                                       // points into its own storage
static int g_amN;
static std::vector<AmKeep> g_amKeep;
static std::unordered_map<uint8_t*, AmCtrl> g_amCtrl;
static int64_t g_amPurgeT;
static int g_amMode;                    // in effect this frame: 0 CPU (stock), 1 multi-threaded
static bool g_amReady;                  // every hook of this mode installed and the workers started
static bool g_amInSignal, g_amKeepTaken;
static volatile LONG g_amOff;           // a bone was created on a worker, or a pose step threw: off for the session
static int g_amWorkers;                 // started worker threads
static HANDLE g_amStart[4], g_amDone;
static volatile LONG g_amNext, g_amBusy;
static thread_local std::vector<XfRec>* t_amRec;
static SRWLOCK g_amHordeLock = SRWLOCK_INIT;
struct AmStats { int64_t frames, batches, jobs, inlineJobs, sync, xf, created, batchTicks, workTicks, verified, mismatch; };
static int64_t g_amBoneNewCount;        // bone creations on the render thread (a pose that created bones is not a model for the workers)
static std::vector<XfRec> g_amVerifyRec;
static int64_t g_amVerifySeq;
static AmStats g_amSt;
static int64_t g_amStatT;
static const int kAmInlineBelow = 8;    // fewer queued poses than this: run them on the render thread (no handoff)

static void* am_anim_of(uint8_t* ctrl) {
    if (!*(int64_t*)(ctrl + 0xA8)) return nullptr;            // the pose step does nothing (no animation)
    uint8_t* holder = *(uint8_t**)(ctrl + 0xA0);
    uint8_t* inst = holder ? *(uint8_t**)(holder + 8) : nullptr;   // animation instance (time +0x3C)
    return inst ? *(void**)(inst + 0x18) : nullptr;            // its resource (frames, bone names)
}
static uint64_t am_bones_of(uint8_t* ctrl) {
    uint8_t* skel = *(uint8_t**)(ctrl + 8);
    return skel ? *(uint64_t*)(skel + 0x18) : 0;
}
// std::function (MSVC _Func_class) move: a small target lives in the object's own storage (impl == the object) and is
// moved with _Move (vtable slot 1) then destroyed in place (_Delete_this(false), slot 4); a large one is on the heap and
// its pointer just changes owner
static void fn_move(int64_t* dst, int64_t* src) {
    memset(dst, 0, 64);
    int64_t* impl = (int64_t*)src[7];
    if (!impl) return;
    if ((void*)impl == (void*)src) {
        void** vt = *(void***)impl;
        void* moved = ((void* (*)(void*, void*))vt[1])(impl, dst);
        ((void (*)(void*, bool))vt[4])(impl, false);
        dst[7] = (int64_t)moved;
    } else dst[7] = (int64_t)impl;
    src[7] = 0;
}
static void sp_release(uint8_t* cb) {   // std::shared_ptr control block (_Ref_count_base): uses +8, weaks +0xC
    if (!cb) return;
    if (InterlockedDecrement((volatile LONG*)(cb + 8)) == 0) {
        void** vt = *(void***)cb;
        ((void (*)(void*))vt[0])(cb);                      // _Destroy
        if (InterlockedDecrement((volatile LONG*)(cb + 0xC)) == 0) ((void (*)(void*))vt[1])(cb);   // _Delete_this
    }
}

// RenderNode::set_transform: recorded on a thread running a queued pose, else as is
static void hk_setxf(void* self, const float* m) {
    if (std::vector<XfRec>* r = t_amRec) {
        r->emplace_back();
        XfRec& x = r->back();
        x.self = self;
        memcpy(x.m, m, sizeof(x.m));
        return;
    }
    g_setXfOrig(self, m);
}
// bone creation: never expected inside a queued pose (see above); if it happens anyway, one thread at a time, and the
// mode switches off after this frame
static void* hk_bone_new(void* skel, void* out, void* name, uint64_t a4) {
    if (!t_amRec) { g_amBoneNewCount++; return g_boneNewOrig(skel, out, name, a4); }
    InterlockedExchange(&g_amOff, 1);
    InterlockedIncrement64(&g_amSt.created);
    AcquireSRWLockExclusive(&g_amHordeLock);
    void* r = g_boneNewOrig(skel, out, name, a4);
    ReleaseSRWLockExclusive(&g_amHordeLock);
    return r;
}
static bool am_run_seh(AmJob* j) {      // no C++ objects here (__try)
    __try { g_poseOrig(j->ctrl, j->fn); return true; }
    __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static void am_run_jobs() {
    for (;;) {
        LONG i = InterlockedIncrement(&g_amNext) - 1;
        if (i >= g_amN) return;
        AmJob& j = *g_amJobs[i];
        j.rec.clear();
        t_amRec = &j.rec;
        if (!am_run_seh(&j)) { j.failed = 1; InterlockedExchange(&g_amOff, 1); }
        t_amRec = nullptr;
    }
}
static DWORD WINAPI am_worker(LPVOID p) {
    int idx = (int)(intptr_t)p;
    for (;;) {
        WaitForSingleObject(g_amStart[idx], INFINITE);
        am_run_jobs();
        if (InterlockedDecrement(&g_amBusy) == 0) SetEvent(g_amDone);
    }
}
static void am_start_workers() {
    int phys = physical_cores_allowed(nullptr);
    int w = cores_option(0, phys) - 2;
    if (w > 4) w = 4;
    if (w < 0) w = 0;
    if (w) {
        g_amDone = CreateEventW(nullptr, FALSE, FALSE, nullptr);
        for (int i = 0; i < w; i++) {
            g_amStart[i] = CreateEventW(nullptr, FALSE, FALSE, nullptr);
            HANDLE h = CreateThread(nullptr, 256 * 1024, am_worker, (LPVOID)(intptr_t)i, 0, nullptr);
            if (!h) { w = i; break; }
            SetThreadPriority(h, THREAD_PRIORITY_ABOVE_NORMAL);   // the render thread waits for them
            CloseHandle(h);
        }
    }
    g_amWorkers = w;
    logf("anim_mode: physical cores allowed %d -> %d pose worker thread(s)%s", phys, w, w ? "" : " (fewer than 6 cores: multi-threaded = CPU)");
}
static void am_purge(int64_t now) {
    if (now - g_amPurgeT < 10 * g_qpf.QuadPart) return;
    g_amPurgeT = now;
    for (auto it = g_amCtrl.begin(); it != g_amCtrl.end();) { if (now - it->second.last > 10 * g_qpf.QuadPart) it = g_amCtrl.erase(it); else ++it; }
}
// hk_pose: true = queued (the batch runs it); false = run it now (the caller does, then calls am_after_sync)
static bool am_try_queue(uint8_t* ctrl, int64_t* fn, CtrlSeen* seen) {
    if (!g_amMode || !g_amInSignal || !g_amKeepTaken) return false;
    void* anim = am_anim_of(ctrl);
    if (!anim) return false;                                   // nothing to pose: the step only destroys its argument
    auto it = g_amCtrl.find(ctrl);
    if (it == g_amCtrl.end()) return false;
    AmCtrl& c = it->second;
    if (!c.ok || c.anim != anim || c.skel != *(void**)(ctrl + 8) || c.bones != am_bones_of(ctrl)) return false;
    c.last = now_qpc();
    if (g_amN == (int)g_amJobs.size()) g_amJobs.emplace_back(new AmJob());
    AmJob& j = *g_amJobs[g_amN++];
    j.ctrl = ctrl; j.seen = seen; j.failed = 0;
    j.gp = g_feat.animGpuProbe && (++g_gpSeq % 7) == 0;
    j.verify = g_feat.animMtVerify && (++g_amVerifySeq % 50) == 0;
    memset(j.fnCopy, 0, sizeof(j.fnCopy));
    if (j.verify && fn[7]) { void** vt = **(void****)(fn + 7); j.fnCopy[7] = (int64_t)((void* (*)(void*, void*))vt[0])((void*)fn[7], j.fnCopy); }
    fn_move(j.fn, fn);
    return true;
}
static int64_t g_amCreatedBefore;
static void am_before_sync() { g_amCreatedBefore = g_amBoneNewCount; }
static void am_after_sync(uint8_t* ctrl, int64_t now) {    // a pose on the render thread: may the next ones go to a worker?
    if (!g_amMode) return;
    AmCtrl& c = g_amCtrl[ctrl];
    c.skel = *(void**)(ctrl + 8); c.anim = am_anim_of(ctrl); c.bones = am_bones_of(ctrl); c.last = now;
    c.ok = c.anim && g_amBoneNewCount == g_amCreatedBefore;
    g_amSt.sync++;
}
static void am_flush() {                // render thread, right after the "render frame start" signal
    if (!g_amN) return;
    int64_t t0 = now_qpc();
    g_amNext = 0;
    bool par = g_amWorkers > 0 && g_amN >= kAmInlineBelow && !g_amOff;
    if (par) {
        g_amBusy = g_amWorkers;
        for (int i = 0; i < g_amWorkers; i++) SetEvent(g_amStart[i]);
        int64_t w0 = now_qpc();
        am_run_jobs();
        g_amSt.workTicks += now_qpc() - w0;
        WaitForSingleObject(g_amDone, INFINITE);
        g_amSt.batches++;
    } else {
        am_run_jobs();
        g_amSt.inlineJobs += g_amN;
    }
    // replay in queue order (anim_offscreen_skip: the first bone moved names the entity's node, as in a stock pose)
    for (int i = 0; i < g_amN; i++) {
        AmJob& j = *g_amJobs[i];
        if (j.seen) { j.seen->boneH = 0; g_cur = j.seen; }
        if (j.gp) { g_gpOn = true; g_gpAttach = false; }
        for (const XfRec& x : j.rec) g_setXfOrig(x.self, x.m);
        g_cur = nullptr;
        if (j.gp) gp_end(j.ctrl, now_qpc());
        g_amSt.xf += (int64_t)j.rec.size();
        if (j.verify) {                 // the same pose again on the render thread, recorded only: must give the same calls
            g_amVerifyRec.clear();
            t_amRec = &g_amVerifyRec;
            g_poseOrig(j.ctrl, j.fnCopy);
            t_amRec = nullptr;
            bool same = g_amVerifyRec.size() == j.rec.size();
            for (size_t k = 0; same && k < j.rec.size(); k++)
                same = g_amVerifyRec[k].self == j.rec[k].self && !memcmp(g_amVerifyRec[k].m, j.rec[k].m, sizeof(j.rec[k].m));
            g_amSt.verified++;
            if (!same) { g_amSt.mismatch++; if (g_amSt.mismatch <= 5) logf("anim_mode verify: MISMATCH for controller %p (%zu vs %zu set_transform calls)", j.ctrl, j.rec.size(), g_amVerifyRec.size()); }
        }
    }
    g_amSt.jobs += g_amN;
    g_amN = 0;
    g_amSt.batchTicks += now_qpc() - t0;
}
static int am_wanted_mode();            // features.ini anim_mode, else the settings screen (gfx.h)
static void hk_signal(void* slot, void* info) {
    const char* name = slot ? *(const char**)slot : nullptr;
    bool frameStart = name && !strcmp(name, "render frame start");
    if (!frameStart) { g_signalOrig(slot, info); return; }
    int64_t now = now_qpc();
    g_amMode = g_amOff || !g_amWorkers ? 0 : am_wanted_mode();
    g_amInSignal = true;
    g_signalOrig(slot, info);
    g_amInSignal = false;
    am_flush();
    for (const AmKeep& k : g_amKeep) sp_release(k.cb);
    g_amKeep.clear();
    if (g_amMode) {
        g_amSt.frames++;
        am_purge(now);
        if (!g_amStatT) g_amStatT = now;
        else if (now - g_amStatT > 60 * g_qpf.QuadPart) {
            const AmStats& s = g_amSt;
            logf("anim_mode multi-threaded: last minute %lld frames, %lld poses on workers in %lld batches + %lld inline, %lld on the render "
                 "thread (first pose of a skeleton / animation), %lld set_transform replayed, batch %.3f ms per frame (render thread's "
                 "own share %.3f ms), %lld bone creations on a worker%s",
                 s.frames, s.jobs - s.inlineJobs, s.batches, s.inlineJobs, s.sync, s.xf, s.frames ? s.batchTicks * 1000.0 / g_qpf.QuadPart / s.frames : 0.0,
                 s.frames ? s.workTicks * 1000.0 / g_qpf.QuadPart / s.frames : 0.0, s.created, g_amOff ? " - MODE OFF for this session" : "");
            if (s.verified) logf("anim_mode verify: %lld queued poses posed again on the render thread, %lld mismatches", s.verified, s.mismatch);
            g_amSt = AmStats{}; g_amStatT = now;
        }
    }
}
// update animation (per entity per frame): with the mode on, hold the entity until the frame's batch has run
static void hk_upd_anim(int64_t* cap, uint64_t a2, uint64_t a3, uint64_t a4) {
    if (!g_amMode || !g_amInSignal || !cap || !*cap) { g_updAnimOrig(cap, a2, a3, a4); return; }
    AmKeep k{};
    void* sp[2] = { nullptr, nullptr };
    ((lockent_t)(g_eng + kRvaLockEntity))(*(void**)*cap, sp);
    k.ptr = sp[0]; k.cb = (uint8_t*)sp[1];
    if (k.ptr) g_amKeep.push_back(k); else sp_release(k.cb);
    g_amKeepTaken = k.ptr != nullptr;
    g_updAnimOrig(cap, a2, a3, a4);
    g_amKeepTaken = false;
}

static void hk_pose(uint8_t* ctrl, int64_t* fn) {
    int64_t now = now_qpc();
    g_poseTid = GetCurrentThreadId();
    if (g_feat.animProbe && g_probeSamples < 60) {
        if (!g_probeStart) g_probeStart = now;
        // sample from 20 s after the first pose (the save is loaded and running), every 997th call (spread over frames)
        if (now - g_probeStart > 20 * g_qpf.QuadPart && (++g_poses % 997) == 0) {
            g_probeCtrl = ctrl; g_probeSetN = 0;
            g_poseOrig(ctrl, fn);
            g_probeCtrl = nullptr;
            probe_sample(ctrl);
            return;
        }
        g_poseOrig(ctrl, fn);
        return;
    }
    if (!g_feat.animSkip) {
        if (am_try_queue(ctrl, fn, nullptr)) return;
        bool track = g_amMode && g_amInSignal, gp = gp_begin();
        if (track) am_before_sync();
        g_poseOrig(ctrl, fn);
        if (gp) gp_end(ctrl, now);
        if (track) am_after_sync(ctrl, now);
        return;
    }
    if (!g_statT) { g_statT = now; g_poses = 0; }
    else if (now - g_statT > 60 * g_qpf.QuadPart) {
        logf("anim_offscreen_skip: last minute %lld poses, %lld skipped (%.1f %%), %lld in their first 30 poses, %lld without a usable node, %zu controllers tracked, %d cameras tested",
             g_poses, g_skips, g_poses ? 100.0 * g_skips / g_poses : 0.0, g_young, g_noNode, g_seen.size(), g_useN);
        g_poses = g_skips = g_noNode = g_young = 0; g_statT = now;
    }
    g_poses++;
    // never skipped during its first 30 poses: entities posed for a portrait or preview camera (or just created) get
    // their pose before any camera has a say, and the first pose names the node to test
    CtrlSeen& s = seen_of(ctrl, now);
    if (s.poses++ < 30) g_young++;
    else {
        uint8_t* n = entity_node(s, g_feat.animSkipLevel);
        if (!n) g_noNode++;
        else if (!someone_sees(n, now)) { g_skips++; destroy_fn(fn); return; }
    }
    if (am_try_queue(ctrl, fn, &s)) return;                    // anim_mode=1: the batch poses it (boneH noted at replay)
    bool track = g_amMode && g_amInSignal, gp = gp_begin();
    if (track) am_before_sync();
    s.boneH = 0;
    g_cur = &s;
    g_poseOrig(ctrl, fn);
    g_cur = nullptr;
    if (gp) gp_end(ctrl, now);
    if (track) am_after_sync(ctrl, now);
}

static int am_wanted_mode() {          // render thread, once per frame
    if (!g_amReady) return 0;
    if (g_feat.animMode >= 0) return g_feat.animMode == 1 ? 1 : 0;
    AcquireSRWLockShared(&gfx::g_lock);
    int m = gfx::g_opt.anim;
    ReleaseSRWLockShared(&gfx::g_lock);
    return m == 1 ? 1 : 0;
}

// installed at start, before the render thread runs any of these functions
static void install(uint8_t* eng) {
    g_eng = eng;
    if (g_feat.terrainRecolorOnce) {
        install_hook(eng + kSiteTerrQueue.rva, kSiteTerrQueue.expect, kSiteTerrQueue.stolen, (void*)hk_terr_queue, kSiteTerrQueue.name, (void**)&g_queueOrig);
        logf("terrain_recolor_once (progressive colour queue 0xBD6250, one tile per layer): %s", g_queueOrig ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.terrainRecolorOnce || g_feat.clientProbe)
        install_hook(eng + kSiteTerrPalette.rva, kSiteTerrPalette.expect, kSiteTerrPalette.stolen, (void*)hk_terr_palette, kSiteTerrPalette.name, (void**)&g_paletteOrig);
    if (g_feat.animSkip || g_feat.animProbe || g_feat.lightProbe || (g_feat.terrainRecolorOnce && g_feat.gfxDiag))
        install_hook(eng + kSiteRender.rva, kSiteRender.expect, kSiteRender.stolen, (void*)hk_render, kSiteRender.name, (void**)&g_renderOrig);
    g_dbOn = g_feat.lightDepthBounds;
    if (g_feat.lightProbe || g_feat.lightDepthBounds)
        install_hook(eng + kSiteLightDeferred.rva, kSiteLightDeferred.expect, kSiteLightDeferred.stolen, (void*)hk_light_def, kSiteLightDeferred.name,
                     (void**)&g_lightDefOrig);
    if (g_feat.lightProbe && g_renderOrig) {
        install_hook(eng + kSiteLightLoop.rva, kSiteLightLoop.expect, kSiteLightLoop.stolen, (void*)hk_light_loop, kSiteLightLoop.name, (void**)&g_lightLoopOrig);
        install_hook(eng + kSiteLightCollect.rva, kSiteLightCollect.expect, kSiteLightCollect.stolen, (void*)hk_light_collect, kSiteLightCollect.name,
                     (void**)&g_lightCollectOrig);
        install_hook(eng + kSiteLightForward.rva, kSiteLightForward.expect, kSiteLightForward.stolen, (void*)hk_light_fwd, kSiteLightForward.name,
                     (void**)&g_lightFwdOrig);
        // shadow passes per frame (shadow_* columns; measurement only: hk_shadow calls the original unchanged)
        if (!g_shadowOrig)
            install_hook(eng + kSiteShadow.rva, kSiteShadow.expect, kSiteShadow.stolen, (void*)hk_shadow, kSiteShadow.name, (void**)&g_shadowOrig);
    }
    g_lwOn = g_feat.lightWaterSkip;
    g_lwVerify = g_feat.lightWaterVerify;
    if (g_feat.lightWaterSkip || g_feat.lightWaterVerify || (g_feat.lightProbe && g_lightLoopOrig)) {   // the probe: water_skip switchable
        if (!g_lightLoopOrig)
            install_hook(eng + kSiteLightLoop.rva, kSiteLightLoop.expect, kSiteLightLoop.stolen, (void*)hk_light_loop, kSiteLightLoop.name, (void**)&g_lightLoopOrig);
        if (!g_lightFwdOrig)
            install_hook(eng + kSiteLightForward.rva, kSiteLightForward.expect, kSiteLightForward.stolen, (void*)hk_light_fwd, kSiteLightForward.name,
                         (void**)&g_lightFwdOrig);
        if (g_lightLoopOrig && g_lightFwdOrig)
            install_hook(eng + kSiteDrawGeo.rva, kSiteDrawGeo.expect, kSiteDrawGeo.stolen, (void*)hk_draw_geo, kSiteDrawGeo.name, (void**)&g_drawGeoOrig);
        logf("light_water_skip %s, light_water_verify %s (light loop %s, forward draw %s, drawGeometry %s)", g_lwOn ? "on" : "off", g_lwVerify ? "on" : "off",
             g_lightLoopOrig ? "hooked" : "NOT hooked", g_lightFwdOrig ? "hooked" : "NOT hooked", g_drawGeoOrig ? "hooked" : "NOT hooked: off");
    }
    if (g_feat.gfxLightOnce) {                             // gfx.h light_once: the stencil clear before each LOD pass of a light
        if (gfx::light_once_on()) {
            install_hook(eng + kSiteGeoQueue.rva, kSiteGeoQueue.expect, kSiteGeoQueue.stolen, (void*)hk_geo_queue, kSiteGeoQueue.name, (void**)&g_geoQOrig);
            if (g_geoQOrig && !g_lightFwdOrig)
                install_hook(eng + kSiteLightForward.rva, kSiteLightForward.expect, kSiteLightForward.stolen, (void*)hk_light_fwd, kSiteLightForward.name,
                             (void**)&g_lightFwdOrig);
        }
        logf("gfx_light_once: %s (state hooks %s, LOD queue %s, forward light draw %s)", gfx::light_once_on() && g_geoQOrig && g_lightFwdOrig ? "ON" : "OFF",
             gfx::light_once_on() ? "installed" : "NOT installed (needs gfx=1)", g_geoQOrig ? "hooked" : "NOT hooked", g_lightFwdOrig ? "hooked" : "NOT hooked");
    }
    if (g_feat.lightProbe || g_feat.lightDepthBounds)
        logf("light_probe %s (loop %s, collect %s, deferred draw %s, forward draw %s), light_depth_bounds %s", g_feat.lightProbe ? "on" : "off",
             g_lightLoopOrig ? "hooked" : "-", g_lightCollectOrig ? "hooked" : "-", g_lightDefOrig ? "hooked" : "NOT hooked", g_lightFwdOrig ? "hooked" : "-",
             g_dbOn ? "on" : "off");
    if (g_feat.animSkip || g_feat.animProbe) {
        if (!g_shadowOrig)   // (light_probe may have installed it already)
            install_hook(eng + kSiteShadow.rva, kSiteShadow.expect, kSiteShadow.stolen, (void*)hk_shadow, kSiteShadow.name, (void**)&g_shadowOrig);
        install_hook(eng + kSiteSetMat.rva, kSiteSetMat.expect, kSiteSetMat.stolen, (void*)hk_setmat, kSiteSetMat.name, (void**)&g_setMatOrig);
        install_hook(eng + kSiteSetTrs.rva, kSiteSetTrs.expect, kSiteSetTrs.stolen, (void*)hk_settrs, kSiteSetTrs.name, (void**)&g_setTrsOrig);
        if (g_renderOrig && g_shadowOrig && g_setMatOrig && g_setTrsOrig)   // the pose hook last: it needs the others
            install_hook(eng + kSitePose.rva, kSitePose.expect, kSitePose.stolen, (void*)hk_pose, kSitePose.name, (void**)&g_poseOrig);
        if (g_feat.animShadowRange == 0) { g_shadowLo = 0.0f; g_shadowHi = 1.0f; }
        logf("anim_offscreen_skip %s, anim_probe %s (pose step 0xBC1630 %s; level %d, margin %d blocks, shadow map area [%.0f, %.0f])",
             g_feat.animSkip ? "on" : "off", g_feat.animProbe ? "on" : "off", g_poseOrig ? "hooked" : "NOT hooked",
             g_feat.animSkipLevel, g_feat.animSkipMargin, g_shadowLo, g_shadowHi);
    }
    if (g_feat.animMode == 1 || (g_feat.animMode < 0 && g_feat.gfx)) {   // features.ini anim_mode, or the settings screen's "Animation"
        install_hook(eng + kSiteSetXf.rva, kSiteSetXf.expect, kSiteSetXf.stolen, (void*)hk_setxf, kSiteSetXf.name, (void**)&g_setXfOrig);
        install_hook(eng + kSiteBoneNew.rva, kSiteBoneNew.expect, kSiteBoneNew.stolen, (void*)hk_bone_new, kSiteBoneNew.name, (void**)&g_boneNewOrig);
        install_hook(eng + kSiteSignal.rva, kSiteSignal.expect, kSiteSignal.stolen, (void*)hk_signal, kSiteSignal.name, (void**)&g_signalOrig);
        if (!install_hook(eng + kSiteUpdAnim.rva, kSiteUpdAnim.expect, kSiteUpdAnim.stolen, (void*)hk_upd_anim, kSiteUpdAnim.name, (void**)&g_updAnimOrig)
            && gfx::g_animOrig) {                                   // client_probe timed it first: chain behind its timing
            g_updAnimOrig = (updanim_t)gfx::g_animOrig;
            gfx::g_animOrig = (gfx::anim_update_t)hk_upd_anim;
            logf("anim_mode: update animation chained behind client_probe's hook");
        }
        if (!g_poseOrig && !(g_feat.animSkip || g_feat.animProbe))
            install_hook(eng + kSitePose.rva, kSitePose.expect, kSitePose.stolen, (void*)hk_pose, kSitePose.name, (void**)&g_poseOrig);
        g_amReady = g_setXfOrig && g_boneNewOrig && g_signalOrig && g_updAnimOrig && g_poseOrig;
        if (g_amReady) am_start_workers();
        gfx::g_animAvail = g_amReady && g_amWorkers > 0 && g_feat.animMode < 0;   // the settings row (features.ini anim_mode=1 forces it instead)
        if (g_feat.animGpuProbe && !g_setMatOrig) logf("anim_gpu_probe: needs anim_offscreen_skip or anim_probe (setTransform hooks) - things on joints are not counted");
        logf("anim_mode (Animation: CPU multi-threaded) %s%s: %s", g_feat.animMode == 1 ? "forced on by features.ini" : "chosen in the settings screen",
             g_feat.animMtVerify ? ", verify on" : "", g_amReady ? "ready" : "NOT available (a hook failed)");
    }
}

}   // namespace cperf

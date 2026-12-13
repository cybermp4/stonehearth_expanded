// pass_cull.h - exact per-object cull in two render passes that draw nearly every object for nothing (1.1 B.0,
// docs\section_a_fps_load.md "Per-pass draw costs"; RE notes band_cull_re.md).
//
//   pass_cull=1   skip an object in these two passes when it cannot change a pixel
//   pass_cull=2   verify: as 1, and every kVerifyEvery-th pass of each kind is drawn twice on the same target - stock,
//                 the target restored from a read-back, then culled - and the two results compared (summary.txt
//                 pc_*_verify_differ must stay 0; hook.log "pass_cull verify: MISMATCH")
//   shadow_cull=1 (1.1 B.4) the same per object and instanced group in the directional shadow maps: skipped when wholly
//                 outside the cascade's clip box (see "shadow maps" below); 2 = verify per cascade on the depth target
//                 (pc_shadow_verify_differ must stay 0; hook.log "shadow_cull verify: MISMATCH"); 3 = count only
//
// Why it is exact. Horde's scene query (0x1274F50 -> 0x1274420) returns grid CELLS, so a pass on a thin frustum slice
// still queues almost every visible object (draw_probe run 20261211_025048: 1,393 per LOD for a 2 %-deep band).
//   band  `DrawGeometry context="DEFERRED_ALBEDO_LOD" forceLodLevel="-3"` (stage Attributes, target Albedo): shader
//         voxel/deferred_albedo_lod.shader (stock and ACE's port alike), state voxel/add.state (blend ONE, ONE; no
//         depth write). f = clamp((lodLevels.y - d) / lodLevels.w, 0, 1), d = -viewPos.z; for both LOD passes the
//         output is exactly vec4(0, 0, 0, 1) unless lodLevels.z < d < lodLevels.y (Renderer +0x44C / +0x448, the
//         band's near and far edge, set by 0x12A1B90 inside each LOD pass). +0 leaves rgb bit-identical; the alpha
//         (+1) is read by nobody (deferred_composition reads albedo .rgb; the build-mode filter writes rgb). Materials
//         with this context: voxel, structure (that shader) and building_unfocused (the _darkened shader, which can
//         add the grid-line colour outside the band: NEVER culled).
//   fog   `DrawGeometry class="~Translucent" context="FOG"` (stage Fog, target Final): voxel/fog.shader (stock and
//         ACE's port), alpha = clamp(2 z^2 / farPlane^2 - 1, 0, 1) (utilityLib/fog.glsl, same in ACE), state
//         voxel/blend.state (src alpha, 1 - src alpha; no depth write): alpha 0 leaves the target bit-identical, so
//         nothing nearer than farPlane / sqrt 2 (farPlane = the camera's far plane, camera +0x330) changes a pixel.
//         Materials with this context: voxel, structure.
// terrain, tree, glowy_voxel and shiny define neither context themselves: they wrap voxel.material.json as their VOXEL
// sub-material (another mod's terrain and tree wrap its own voxel material, which points both contexts at the same files), so they draw these
// two passes with the same shader and state. That mod's material overrides point both contexts at the same shader / state
// files (checked), so the argument holds with or without it and ACE (no other installed mod overrides the six
// files). Per object: the hook on Horde's per-object draw 0x1294F70 (renderer, device,
// queue item, mask, lod; returns 1 = drawn, 0 = not drawn, which is also its own skip path) reads the item's node
// (item +0), its world box (node +0x118 min, +0x124 max; the engine's own culling box, bones and model scale
// included), both its materials (node +0xC0, the queue key +0xD8: each must be one of those six, by name), and
// the view matrix (camera = renderer +0x420, view at +0x1B0, column-major). Anything not
// readable, not finite or not allowed is drawn. Margins: 0.01 + 1e-4 * |edge| in view-depth units around the band,
// 0.1 % on the fog limit.
// Instanced groups (0x1293B60, one draw for all the nodes of one grid cell + material key, ~85 % of the band pass's
// batches after the object cut): a dynamic group (+0x08 == 0; its nodes = vector<SceneNode*> +0xB0..+0xB8, the
// instance data copied from them) is skipped when EVERY node passes the same test; its instance buffer is uploaded
// by the caller before the call, so the skip leaves nothing pending. Static groups (+0x08 != 0) are drawn.

namespace pcull {

enum Kind { K_NONE = 0, K_BAND = 1, K_FOG = 2, K_SHADOW = 3, K_N = 4 };
static const char* const kKindName[K_N] = { "-", "band", "fog", "shadow" };
static const uint32_t kVerifyEvery = 300;                  // verify mode: one checked pass of each kind per 300

static const Site kSiteItem = { 0x1294F70, {0x48,0x89,0x5C,0x24,0x20,0x56,0x48,0x83,0xEC,0x30,0x49,0x8B,0xD8,0x48,0x8B,0xF2}, 5,
                                "Horde draw one queued object (pass_cull)" };
typedef uint8_t (*item_t)(void* r, void* dev, uint8_t* item, uint32_t mask, int lod);
static item_t g_itemOrig;
// void drawInstanceRenderableItems(renderer, int count, group, uint mask, p5, int lod) (decompile 0x1293B60; called
// once per group at 0x1296001)
static const Site kSiteGroup = { 0x1293B60, {0x48,0x8B,0xC4,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D}, 5,
                                 "Horde draw one instanced group (pass_cull)" };
typedef void (*group_t)(void* r, uint64_t count, uint8_t* grp, uint64_t mask, uint64_t p5, uint64_t lod);
static group_t g_groupOrig;
static int g_mode;                                         // pass_cull: 0 off, 1 cull, 2 cull + verify
static int g_smode;                                        // shadow_cull: 0 off, 1 cull, 2 cull + verify, 3 count only
static uint8_t* g_eng;
static Kind g_armed = K_NONE;                              // inside a band / fog drawGeometry on the render thread
static DWORD g_armTid;

enum Why { W_CULLED, W_KEPT_DEPTH, W_KEPT_MATERIAL, W_NO_NODE, W_BAD_BOX, W_ERROR, W_STATIC, W_N };
static const char* const kWhyName[W_N] = { "culled", "kept_depth", "kept_material", "no_node", "bad_box", "error", "static" };
struct Stats { uint64_t passes, items, why[W_N], groups, gwhy[W_N], instances, instancesCulled, passBatches, groupBatches,
               verified, verifyDiffer, notCheckable, maxDiffPx; double maxAbs; };
static Stats g_st[K_N];
static SRWLOCK g_lock = SRWLOCK_INIT;                       // summary() reads from another thread

// ---------------------------------------------------------------- materials (by name, cached per pass)
static const uint32_t kRvaStatManager = 0x3965A68;          // Horde3D StatManager* (+0 tris, +4 batches)
static inline uint32_t batches_now() {
    const uint32_t* sm = g_eng ? *(uint32_t* volatile*)(g_eng + kRvaStatManager) : nullptr;
    return sm ? sm[1] : 0;
}
struct MatCache { const uint8_t* m[16]; int8_t ok[16]; int n; };
static MatCache g_mc;
static char g_matNames[1024];                               // every material name seen in an armed pass (once)
static int g_matNamesN;
static bool name_allowed(const char* p, size_t n) {
    static const char* const kAllowed[] = { "materials/voxel.material.json", "materials/structure.material.json", "materials/terrain.material.json",
                                            "materials/glowy_voxel.material.json", "materials/shiny.material.json", "materials/tree.material.json" };
    for (const char* a : kAllowed) {
        const size_t an = strlen(a);
        if (n >= an && !memcmp(p + n - an, a, an) && (n == an || p[n - an - 1] == '/')) return true;
    }
    return false;
}
// 1 = an allowed material, 0 = not (or not a material); exceptions handled by the caller
static int mat_ok_raw(const uint8_t* m) {
    if (*(const int*)(m + 8) != 4) return 0;               // Resource +8 = type (4 = Material)
    const EngString* s = (const EngString*)(m + 0x10);     // Resource +0x10 = name
    if (s->size == 0 || s->size > 512 || s->cap < s->size) return 0;
    const char* p = es_data(s);
    const bool ok = name_allowed(p, s->size);
    if (g_matNamesN < 24) {                                 // remember the name (first sight)
        bool seen = false;
        for (const char* q = g_matNames; *q && !seen; ) {
            const char* e = strchr(q, ';'); const size_t len = e ? (size_t)(e - q) : strlen(q);
            seen = len == s->size + 2 && !memcmp(q + 2, p, s->size);
            q = e ? e + 1 : q + len;
        }
        if (!seen) {
            const size_t o = strlen(g_matNames);
            if (o + s->size + 4 < sizeof(g_matNames)) {
                sprintf_s(g_matNames + o, sizeof(g_matNames) - o, "%s%c=%.*s", o ? ";" : "", ok ? '+' : '-', (int)s->size, p);
                g_matNamesN++;
                logf("pass_cull: material %.*s: %s", (int)s->size, p, ok ? "allowed" : "never culled");
            }
        }
    }
    return ok ? 1 : 0;
}
static int mat_ok(const uint8_t* m) {
    if (!m) return 1;                                       // no second material: nothing to check
    for (int i = 0; i < g_mc.n; i++) if (g_mc.m[i] == m) return g_mc.ok[i];
    const int ok = mat_ok_raw(m);
    if (g_mc.n < 16) { g_mc.m[g_mc.n] = m; g_mc.ok[g_mc.n] = (int8_t)ok; g_mc.n++; }
    return ok;
}

// ---------------------------------------------------------------- shadow maps: the cascade's clip box
// updateShadowMap 0x12A1C90 draws each cascade (split) with drawRenderables mode 2 after setting the renderer's
// view-projection matrix (+0xCC; Horde's _viewMat +0x0C, _viewMatInv +0x4C, _projMat +0x8C, _viewProjMat +0xCC,
// _viewProjMatInv +0x10C) and, with more than one cascade, a viewport / scissor quadrant of the shadow atlas. The
// queue comes from a grid query (cells, not objects). Every shadow-casting material in use draws the context
// DIRECTIONAL_SHADOWMAP with voxel/flat_color.shader (gl_Position = viewProjMat * calcWorldPos(vertPos): worldMat or the
// instance transform, bones, modelScale; no vertex offset; stock and ACE's GLSL 4.10 port alike; another mod's shadow
// voxel.material.json points at the same files) and states/voxel/replace.state (no depth clamp in any state file). So an
// object whose world box lies wholly outside the written region (viewport intersected with the scissor box) on one
// side, or wholly beyond the near or far plane while GL_DEPTH_CLAMP is off, rasterises no fragment: skipping it leaves
// the shadow map bit-identical. The region is re-read from GL whenever the matrix changes (once per cascade).
struct ShadowClip { float M[16]; bool valid, ok, zTest; double x0, x1, y0, y1; uint64_t refreshes, unusable; };
static ShadowClip g_sh;
static bool sh_refresh(const uint8_t* r) {
    const float* M = (const float*)(r + 0xCC);
    if (g_sh.valid && !memcmp(g_sh.M, M, sizeof(g_sh.M))) return g_sh.ok;
    memcpy(g_sh.M, M, sizeof(g_sh.M));
    g_sh.valid = true; g_sh.ok = false; g_sh.refreshes++;
    for (int i = 0; i < 16; i++) if (!(fabs((double)M[i]) < 1e7)) { g_sh.unusable++; return false; }
    for (int k = 0; k < 8 && glGetError() != GL_NO_ERROR; k++) {}
    GLint vp[4] = {0, 0, 0, 0}, sb[4] = {0, 0, 0, 0};
    glGetIntegerv(GL_VIEWPORT, vp);
    const GLboolean sc = glIsEnabled(GL_SCISSOR_TEST);
    if (sc) glGetIntegerv(GL_SCISSOR_BOX, sb);
    const GLboolean clamp = glIsEnabled(0x864F);           // GL_DEPTH_CLAMP
    if (glGetError() != GL_NO_ERROR || vp[2] <= 0 || vp[3] <= 0) { g_sh.unusable++; return false; }
    double x0 = -1, x1 = 1, y0 = -1, y1 = 1;                // the viewport in NDC
    if (sc) {
        if (sb[2] <= 0 || sb[3] <= 0) { g_sh.unusable++; return false; }
        x0 = (std::max)(x0, 2.0 * (sb[0] - vp[0]) / vp[2] - 1); x1 = (std::min)(x1, 2.0 * (sb[0] + sb[2] - vp[0]) / vp[2] - 1);
        y0 = (std::max)(y0, 2.0 * (sb[1] - vp[1]) / vp[3] - 1); y1 = (std::min)(y1, 2.0 * (sb[1] + sb[3] - vp[1]) / vp[3] - 1);
        if (!(x0 < x1) || !(y0 < y1)) { g_sh.unusable++; return false; }
    }
    const double mx = 4.0 / vp[2], my = 4.0 / vp[3];       // 2 pixels of margin on every side
    g_sh.x0 = x0 - mx; g_sh.x1 = x1 + mx; g_sh.y0 = y0 - my; g_sh.y1 = y1 + my;
    g_sh.zTest = clamp == GL_FALSE;
    g_sh.ok = true;
    return true;
}
static Why shadow_test(const uint8_t* r, const double mn[3], const double mx[3]) {
    if (!sh_refresh(r)) return W_ERROR;
    const float* M = g_sh.M;                                // column-major: clip_i = sum_j M[j*4+i] p_j
    bool L = true, R = true, B = true, T = true, N = true, F = true;
    for (int c = 0; c < 8; c++) {
        const double px = (c & 1) ? mx[0] : mn[0], py = (c & 2) ? mx[1] : mn[1], pz = (c & 4) ? mx[2] : mn[2];
        const double w = M[3] * px + M[7] * py + M[11] * pz + M[15];
        if (!(w > 1e-6)) return W_KEPT_DEPTH;
        const double x = (M[0] * px + M[4] * py + M[8] * pz + M[12]) / w, y = (M[1] * px + M[5] * py + M[9] * pz + M[13]) / w,
                     z = (M[2] * px + M[6] * py + M[10] * pz + M[14]) / w;
        if (!(x == x) || !(y == y) || !(z == z)) return W_ERROR;
        L = L && x < g_sh.x0; R = R && x > g_sh.x1; B = B && y < g_sh.y0; T = T && y > g_sh.y1;
        N = N && z < -1.0 - 1e-4; F = F && z > 1.0 + 1e-4;
    }
    if (L || R || B || T) return W_CULLED;
    if (g_sh.zTest && (N || F)) return W_CULLED;
    return W_KEPT_DEPTH;
}

// ---------------------------------------------------------------- the per-object decision
static Why decide_node(const uint8_t* r, const uint8_t* node) {
    if (!node) return W_NO_NODE;
    const uint8_t* m0 = *(const uint8_t* const*)(node + 0xC0);
    const uint8_t* m1 = *(const uint8_t* const*)(node + 0xD8);
    if (!m0 || !mat_ok(m0) || !mat_ok(m1)) return W_KEPT_MATERIAL;
    const float* b = (const float*)(node + 0x118);
    double mn[3], mx[3];
    for (int i = 0; i < 3; i++) {
        mn[i] = b[i]; mx[i] = b[3 + i];
        if (!(mn[i] == mn[i]) || !(mx[i] == mx[i]) || fabs(mn[i]) > 1e7 || fabs(mx[i]) > 1e7 || mn[i] > mx[i]) return W_BAD_BOX;
    }
    if (g_armed == K_SHADOW) return shadow_test(r, mn, mx);
    const uint8_t* cam = *(const uint8_t* const*)(r + 0x420);
    if (!cam) return W_ERROR;
    const float* V = (const float*)(cam + 0x1B0);         // view matrix, column-major: view z = row 2
    const double c[3] = { V[2], V[6], V[10] };
    double zlo = V[14], zhi = V[14];
    for (int i = 0; i < 3; i++) {
        if (c[i] >= 0) { zlo += c[i] * mn[i]; zhi += c[i] * mx[i]; }
        else           { zlo += c[i] * mx[i]; zhi += c[i] * mn[i]; }
    }
    if (!(zlo == zlo) || !(zhi == zhi)) return W_ERROR;
    if (g_armed == K_BAND) {
        const double edgeFar = *(const float*)(r + 0x448), edgeNear = *(const float*)(r + 0x44C);
        if (!(edgeFar == edgeFar) || !(edgeNear == edgeNear) || edgeFar <= edgeNear) return W_ERROR;
        const double dmin = -zhi, dmax = -zlo;                // view depth d = -z
        if (dmax < edgeNear - (0.01 + 1e-4 * fabs(edgeNear))) return W_CULLED;
        if (dmin > edgeFar + (0.01 + 1e-4 * fabs(edgeFar))) return W_CULLED;
        return W_KEPT_DEPTH;
    }
    const double farP = *(const float*)(cam + 0x330);
    if (!(farP > 0.0) || farP > 1e7) return W_ERROR;
    const double z2 = zlo * zlo > zhi * zhi ? zlo * zlo : zhi * zhi;   // the largest z^2 over the box
    return z2 < 0.5 * farP * farP * 0.999 ? W_CULLED : W_KEPT_DEPTH;
}
static Why decide(const uint8_t* r, const uint8_t* item) {
    __try { return decide_node(r, *(const uint8_t* const*)item); } __except (EXCEPTION_EXECUTE_HANDLER) { return W_ERROR; }
}
// a dynamic group: culled only when every node is (the first node that is not decides, so drawn groups stop early)
static Why decide_group_raw(const uint8_t* r, const uint8_t* grp, uint64_t count, uint64_t& seen) {
    if (*(const uint8_t*)(grp + 0x08) != 0) return W_STATIC;
    const uint8_t* const* b = *(const uint8_t* const* const*)(grp + 0xB0);
    const uint8_t* const* e = *(const uint8_t* const* const*)(grp + 0xB8);
    if (!b || e <= b || e - b > 65536 || (uint64_t)(e - b) != (uint32_t)count) return W_ERROR;
    for (const uint8_t* const* p = b; p < e; p++) {
        seen++;
        const Why w = decide_node(r, *p);
        if (w != W_CULLED) return w;
    }
    return W_CULLED;
}
static Why decide_group(const uint8_t* r, const uint8_t* grp, uint64_t count, uint64_t& seen) {
    __try { return decide_group_raw(r, grp, count, seen); } __except (EXCEPTION_EXECUTE_HANDLER) { return W_ERROR; }
}
static uint8_t hk_item(void* r, void* dev, uint8_t* item, uint32_t mask, int lod) {
    if (g_armed == K_NONE || GetCurrentThreadId() != g_armTid) return g_itemOrig(r, dev, item, mask, lod);
    Stats& s = g_st[g_armed];
    s.items++;
    const Why w = decide((const uint8_t*)r, item);
    s.why[w]++;
    if (w == W_CULLED && !(g_armed == K_SHADOW && g_smode == 3)) return 0;   // the engine's own "not drawn" (shadow_cull=3: count only)
    return g_itemOrig(r, dev, item, mask, lod);             // (its batches are counted by the caller after the loop)
}
static void hk_group(void* r, uint64_t count, uint8_t* grp, uint64_t mask, uint64_t p5, uint64_t lod) {
    if (g_armed == K_NONE || GetCurrentThreadId() != g_armTid) { g_groupOrig(r, count, grp, mask, p5, lod); return; }
    Stats& s = g_st[g_armed];
    s.groups++;
    s.instances += (uint32_t)count;
    uint64_t seen = 0;
    const Why w = decide_group((const uint8_t*)r, grp, count, seen);
    s.gwhy[w]++;
    if (w == W_CULLED) { s.instancesCulled += (uint32_t)count; if (!(g_armed == K_SHADOW && g_smode == 3)) return; }
    const uint32_t b0 = batches_now();                      // (this one counts its own batches)
    g_groupOrig(r, count, grp, mask, p5, lod);
    const uint32_t b1 = batches_now();
    if (b1 >= b0) s.groupBatches += b1 - b0;
}

// ---------------------------------------------------------------- verify: stock and culled on the same target
typedef void (APIENTRY* bind_fb_t)(GLenum, GLuint);
typedef void (APIENTRY* bind_buf_t)(GLenum, GLuint);
typedef void (APIENTRY* fb_att_t)(GLenum, GLenum, GLenum, GLint*);
static bind_fb_t p_bindFb; static bind_buf_t p_bindBuf; static fb_att_t p_fbAtt;
struct Rt { GLint fbo, tex, level, vp[4]; };
static std::vector<float> g_bufA, g_bufB;
static bool rt_find_procs() {
    if (!p_bindFb) {
        p_bindFb = (bind_fb_t)wglGetProcAddress("glBindFramebuffer"); p_bindBuf = (bind_buf_t)wglGetProcAddress("glBindBuffer");
        p_fbAtt = (fb_att_t)wglGetProcAddress("glGetFramebufferAttachmentParameteriv");
    }
    return p_bindFb && p_bindBuf && p_fbAtt;
}
static bool rt_find(Rt& t) {
    if (!rt_find_procs()) return false;
    for (int k = 0; k < 8 && glGetError() != GL_NO_ERROR; k++) {}
    glGetIntegerv(0x8CA6, &t.fbo);                          // GL_DRAW_FRAMEBUFFER_BINDING
    glGetIntegerv(GL_VIEWPORT, t.vp);
    if (t.fbo <= 0 || t.vp[2] <= 0 || t.vp[3] <= 0 || t.vp[2] > 8192 || t.vp[3] > 8192 || t.vp[0] < 0 || t.vp[1] < 0) return false;
    GLint samples = -1, type = 0, layer = 0, face = 0;
    glGetIntegerv(0x80A9, &samples);                        // GL_SAMPLES
    p_fbAtt(0x8CA9, 0x8CE0, 0x8CD0, &type);                 // DRAW_FRAMEBUFFER, COLOR_ATTACHMENT0, ATTACHMENT_OBJECT_TYPE
    p_fbAtt(0x8CA9, 0x8CE0, 0x8CD1, &t.tex);                // ATTACHMENT_OBJECT_NAME
    p_fbAtt(0x8CA9, 0x8CE0, 0x8CD2, &t.level);              // ATTACHMENT_TEXTURE_LEVEL
    p_fbAtt(0x8CA9, 0x8CE0, 0x8CD3, &face);                 // ATTACHMENT_TEXTURE_CUBE_MAP_FACE
    p_fbAtt(0x8CA9, 0x8CE0, 0x8CD4, &layer);                // ATTACHMENT_TEXTURE_LAYER
    if (glGetError() != GL_NO_ERROR || samples != 0 || type != 0x1702 || t.tex <= 0 || face != 0 || layer != 0) return false;   // GL_TEXTURE
    GLint prev = 0, fmt = 0;
    glGetIntegerv(0x8069, &prev);                           // GL_TEXTURE_BINDING_2D
    glBindTexture(GL_TEXTURE_2D, (GLuint)t.tex);
    const bool bound = glGetError() == GL_NO_ERROR;
    if (bound) glGetTexLevelParameteriv(GL_TEXTURE_2D, t.level, 0x1003, &fmt);   // GL_TEXTURE_INTERNAL_FORMAT
    glBindTexture(GL_TEXTURE_2D, (GLuint)prev);
    if (!bound || glGetError() != GL_NO_ERROR) return false;
    return fmt == 0x8814 || fmt == 0x881A || fmt == 0x8058; // RGBA32F, RGBA16F, RGBA8: exact round trips through float
}
static bool rt_read(const Rt& t, std::vector<float>& out) {
    GLint rfb = 0, pack = 0, rowLen = 0, align = 4, skipR = 0, skipP = 0, rbuf = 0;
    glGetIntegerv(0x8CAA, &rfb); glGetIntegerv(0x88ED, &pack);
    glGetIntegerv(0x0D02, &rowLen); glGetIntegerv(0x0D05, &align); glGetIntegerv(0x0D03, &skipR); glGetIntegerv(0x0D04, &skipP);
    p_bindFb(0x8CA8, (GLuint)t.fbo);                        // GL_READ_FRAMEBUFFER
    glGetIntegerv(0x0C02, &rbuf);                           // GL_READ_BUFFER
    if (pack) p_bindBuf(0x88EB, 0);
    glPixelStorei(0x0D02, 0); glPixelStorei(0x0D05, 4); glPixelStorei(0x0D03, 0); glPixelStorei(0x0D04, 0);
    glReadBuffer(0x8CE0);
    out.resize((size_t)t.vp[2] * t.vp[3] * 4);
    for (int k = 0; k < 8 && glGetError() != GL_NO_ERROR; k++) {}
    glReadPixels(t.vp[0], t.vp[1], t.vp[2], t.vp[3], GL_RGBA, GL_FLOAT, out.data());
    const bool ok = glGetError() == GL_NO_ERROR;
    glReadBuffer((GLenum)rbuf);
    glPixelStorei(0x0D02, rowLen); glPixelStorei(0x0D05, align); glPixelStorei(0x0D03, skipR); glPixelStorei(0x0D04, skipP);
    if (pack) p_bindBuf(0x88EB, (GLuint)pack);
    p_bindFb(0x8CA8, (GLuint)rfb);
    return ok;
}
static bool rt_write(const Rt& t, const std::vector<float>& in) {
    GLint prev = 0, unpack = 0, rowLen = 0, align = 4, skipR = 0, skipP = 0;
    glGetIntegerv(0x8069, &prev); glGetIntegerv(0x88EF, &unpack);   // GL_PIXEL_UNPACK_BUFFER_BINDING
    glGetIntegerv(0x0CF2, &rowLen); glGetIntegerv(0x0CF5, &align); glGetIntegerv(0x0CF3, &skipR); glGetIntegerv(0x0CF4, &skipP);
    if (unpack) p_bindBuf(0x88EC, 0);                       // GL_PIXEL_UNPACK_BUFFER
    glPixelStorei(0x0CF2, 0); glPixelStorei(0x0CF5, 4); glPixelStorei(0x0CF3, 0); glPixelStorei(0x0CF4, 0);
    glBindTexture(GL_TEXTURE_2D, (GLuint)t.tex);
    for (int k = 0; k < 8 && glGetError() != GL_NO_ERROR; k++) {}
    glTexSubImage2D(GL_TEXTURE_2D, t.level, t.vp[0], t.vp[1], t.vp[2], t.vp[3], GL_RGBA, GL_FLOAT, in.data());
    const bool ok = glGetError() == GL_NO_ERROR;
    glBindTexture(GL_TEXTURE_2D, (GLuint)prev);
    glPixelStorei(0x0CF2, rowLen); glPixelStorei(0x0CF5, align); glPixelStorei(0x0CF3, skipR); glPixelStorei(0x0CF4, skipP);
    if (unpack) p_bindBuf(0x88EC, (GLuint)unpack);
    return ok;
}

// ---------------------------------------------------------------- the pass (client_perf.h hk_draw_geo -> g_pcDraw)
static Kind kind_of(const void* ctx, int64_t lod) {
    __try {
        const EngString* s = (const EngString*)ctx;
        if (!s || s->size > 64 || s->cap < s->size) return K_NONE;
        const char* p = es_data(s);
        // lod is an int in a 64-bit stack slot: the upper half is not written (comparing all 64 bits never matched)
        if ((int)lod == -3 && s->size == 19 && !memcmp(p, "DEFERRED_ALBEDO_LOD", 19)) return K_BAND;
        if (s->size == 3 && !memcmp(p, "FOG", 3)) return K_FOG;
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
    return K_NONE;
}
static void armed_draw(Kind k, void* r, uint64_t cls, void* ctx, float fs, float fe, int64_t lod, uint64_t p7, uint64_t p8) {
    g_mc.n = 0;                                             // material verdicts are per pass
    g_armTid = GetCurrentThreadId(); g_armed = k;
    cperf::g_drawGeoOrig(r, cls, ctx, fs, fe, lod, p7, p8);
    g_armed = K_NONE;
}
static void verify_draw(Kind k, void* r, uint64_t cls, void* ctx, float fs, float fe, int64_t lod, uint64_t p7, uint64_t p8) {
    Stats& s = g_st[k];
    Rt t = {};
    if (!rt_find(t) || !rt_read(t, g_bufA)) { s.notCheckable++; armed_draw(k, r, cls, ctx, fs, fe, lod, p7, p8); return; }
    cperf::g_drawGeoOrig(r, cls, ctx, fs, fe, lod, p7, p8);                     // stock
    if (!rt_read(t, g_bufB) || !rt_write(t, g_bufA)) { s.notCheckable++; return; }   // (the stock picture stays)
    armed_draw(k, r, cls, ctx, fs, fe, lod, p7, p8);                            // culled, on the restored target
    if (!rt_read(t, g_bufA)) { s.notCheckable++; return; }
    const int ch = k == K_BAND ? 3 : 4;                     // band: rgb (its alpha is +1 per drawn fragment, unread)
    const size_t px = (size_t)t.vp[2] * t.vp[3];
    uint64_t differ = 0; double maxAbs = 0; size_t first = (size_t)-1;
    const uint32_t* a = (const uint32_t*)g_bufA.data(); const uint32_t* b = (const uint32_t*)g_bufB.data();
    for (size_t i = 0; i < px; i++) {
        bool d = false;
        for (int c = 0; c < ch; c++) if (a[i * 4 + c] != b[i * 4 + c]) {
            d = true;
            const double ad = fabs((double)g_bufA[i * 4 + c] - (double)g_bufB[i * 4 + c]);
            if (ad > maxAbs) maxAbs = ad;
        }
        if (d) { differ++; if (first == (size_t)-1) first = i; }
    }
    s.verified++;
    if (differ) {
        s.verifyDiffer++;
        if (differ > s.maxDiffPx) s.maxDiffPx = differ;
        if (maxAbs > s.maxAbs) s.maxAbs = maxAbs;
        if (s.verifyDiffer <= 10)
            logf("pass_cull verify: MISMATCH in the %s pass: %llu of %zu pixels differ (max |diff| %g; first at %zu,%zu)", kKindName[k],
                 (unsigned long long)differ, px, maxAbs, first % (size_t)t.vp[2], first / (size_t)t.vp[2]);
    }
}
static bool draw(void* r, uint64_t cls, void* ctx, float fs, float fe, int64_t lod, uint64_t p7, uint64_t p8) {
    const Kind k = kind_of(ctx, lod);
    if (k == K_NONE || g_armed != K_NONE) return false;    // not ours: the caller draws as stock
    Stats& s = g_st[k];
    AcquireSRWLockExclusive(&g_lock);                       // (summary() copies under the shared lock)
    s.passes++;
    const uint64_t n = s.passes;
    ReleaseSRWLockExclusive(&g_lock);
    const uint32_t b0 = batches_now();
    if (g_mode == 2 && n % kVerifyEvery == 0) verify_draw(k, r, cls, ctx, fs, fe, lod, p7, p8);
    else armed_draw(k, r, cls, ctx, fs, fe, lod, p7, p8);
    const uint32_t b1 = batches_now();
    if (b1 >= b0) s.passBatches += b1 - b0;
    if (n == 1) logf("pass_cull: first %s pass", kKindName[k]);
    return true;
}

// ---------------------------------------------------------------- shadow maps: the pass (updateShadowMap) and its verify
// void updateShadowMap(renderer, LightNode*, scene, float minDist, float maxDist, int cubeFace) (decompile 0x12A1C90;
// called once per shadow-casting light from 0x12A1B90's caller): armed for the whole call, on the render thread.
static const Site kSiteShadow = { 0x12A1C90, {0x48,0x8B,0xC4,0x55,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xA8,0x68}, 6,
                                  "Horde updateShadowMap (shadow_cull)" };
typedef void (*shadow_t)(void* r, uint8_t* light, void* scene, float minD, float maxD, int face);   // = cperf::shadow_t
static shadow_t g_shadowOrig;
// verify (shadow_cull=2): every kVerifyEvery-th updateShadowMap call, each cascade's drawRenderables (0x1295250, mode 2) is
// run stock, its depth region read back, restored, run culled, read back and compared
static const Site kSiteRend = { 0x1295250, {0x48,0x8B,0xC4,0x44,0x89,0x48,0x20,0x4C,0x89,0x40,0x18,0x48,0x89,0x48,0x08,0x55}, 7,
                                "Horde drawRenderables (shadow_cull verify)" };
typedef void (*rend_t)(void* r, uint64_t scene, void* q, uint64_t mode, void* ctx, uint64_t ctxId, uint64_t lod);
static rend_t g_rendOrig;
static bool g_shVerifyNow;
struct Drt { GLint fbo, tex, level, rect[4]; GLenum fmt, type; size_t bpp; };
static std::vector<uint8_t> g_dA, g_dB;
static bool drt_find(Drt& t) {
    if (!rt_find_procs()) return false;
    for (int k = 0; k < 8 && glGetError() != GL_NO_ERROR; k++) {}
    GLint vp[4] = {0, 0, 0, 0}, sb[4] = {0, 0, 0, 0};
    glGetIntegerv(0x8CA6, &t.fbo); glGetIntegerv(GL_VIEWPORT, vp);
    if (t.fbo <= 0 || vp[2] <= 0 || vp[3] <= 0 || vp[0] < 0 || vp[1] < 0) return false;
    int x0 = vp[0], y0 = vp[1], x1 = vp[0] + vp[2], y1 = vp[1] + vp[3];
    if (glIsEnabled(GL_SCISSOR_TEST)) {
        glGetIntegerv(GL_SCISSOR_BOX, sb);
        x0 = (std::max)(x0, (int)sb[0]); y0 = (std::max)(y0, (int)sb[1]); x1 = (std::min)(x1, (int)(sb[0] + sb[2])); y1 = (std::min)(y1, (int)(sb[1] + sb[3]));
    }
    if (x1 <= x0 || y1 <= y0 || x1 - x0 > 8192 || y1 - y0 > 8192) return false;
    t.rect[0] = x0; t.rect[1] = y0; t.rect[2] = x1 - x0; t.rect[3] = y1 - y0;
    GLint samples = -1, type = 0, layer = 0, face = 0, prev = 0, fmt = 0;
    glGetIntegerv(0x80A9, &samples);                        // GL_SAMPLES
    p_fbAtt(0x8CA9, 0x8D00, 0x8CD0, &type);                 // DRAW_FRAMEBUFFER, DEPTH_ATTACHMENT, OBJECT_TYPE
    p_fbAtt(0x8CA9, 0x8D00, 0x8CD1, &t.tex);
    p_fbAtt(0x8CA9, 0x8D00, 0x8CD2, &t.level);
    p_fbAtt(0x8CA9, 0x8D00, 0x8CD3, &face);
    p_fbAtt(0x8CA9, 0x8D00, 0x8CD4, &layer);
    if (glGetError() != GL_NO_ERROR || samples != 0 || type != 0x1702 || t.tex <= 0 || face != 0 || layer != 0) return false;
    glGetIntegerv(0x8069, &prev);                           // GL_TEXTURE_BINDING_2D
    glBindTexture(GL_TEXTURE_2D, (GLuint)t.tex);
    const bool bound = glGetError() == GL_NO_ERROR;
    if (bound) glGetTexLevelParameteriv(GL_TEXTURE_2D, t.level, 0x1003, &fmt);
    glBindTexture(GL_TEXTURE_2D, (GLuint)prev);
    if (!bound || glGetError() != GL_NO_ERROR) return false;
    // exact round trips: unorm depth as normalised 32-bit integers, float depth as float, packed depth-stencil as 24_8
    if (fmt == 0x81A5 || fmt == 0x81A6 || fmt == 0x81A7 || fmt == 0x1902) { t.fmt = 0x1902; t.type = GL_UNSIGNED_INT; t.bpp = 4; }
    else if (fmt == 0x8CAC) { t.fmt = 0x1902; t.type = GL_FLOAT; t.bpp = 4; }
    else if (fmt == 0x88F0) { t.fmt = 0x84F9; t.type = 0x84FA; t.bpp = 4; }       // DEPTH24_STENCIL8: DEPTH_STENCIL, UNSIGNED_INT_24_8
    else return false;
    return true;
}
static bool drt_read(const Drt& t, std::vector<uint8_t>& out) {
    GLint rfb = 0, pack = 0, rowLen = 0, align = 4, skipR = 0, skipP = 0;
    glGetIntegerv(0x8CAA, &rfb); glGetIntegerv(0x88ED, &pack);
    glGetIntegerv(0x0D02, &rowLen); glGetIntegerv(0x0D05, &align); glGetIntegerv(0x0D03, &skipR); glGetIntegerv(0x0D04, &skipP);
    p_bindFb(0x8CA8, (GLuint)t.fbo);
    if (pack) p_bindBuf(0x88EB, 0);
    glPixelStorei(0x0D02, 0); glPixelStorei(0x0D05, 4); glPixelStorei(0x0D03, 0); glPixelStorei(0x0D04, 0);
    out.resize((size_t)t.rect[2] * t.rect[3] * t.bpp);
    for (int k = 0; k < 8 && glGetError() != GL_NO_ERROR; k++) {}
    glReadPixels(t.rect[0], t.rect[1], t.rect[2], t.rect[3], t.fmt, t.type, out.data());
    const bool ok = glGetError() == GL_NO_ERROR;
    glPixelStorei(0x0D02, rowLen); glPixelStorei(0x0D05, align); glPixelStorei(0x0D03, skipR); glPixelStorei(0x0D04, skipP);
    if (pack) p_bindBuf(0x88EB, (GLuint)pack);
    p_bindFb(0x8CA8, (GLuint)rfb);
    return ok;
}
static bool drt_write(const Drt& t, const std::vector<uint8_t>& in) {
    GLint prev = 0, unpack = 0, rowLen = 0, align = 4, skipR = 0, skipP = 0;
    glGetIntegerv(0x8069, &prev); glGetIntegerv(0x88EF, &unpack);
    glGetIntegerv(0x0CF2, &rowLen); glGetIntegerv(0x0CF5, &align); glGetIntegerv(0x0CF3, &skipR); glGetIntegerv(0x0CF4, &skipP);
    if (unpack) p_bindBuf(0x88EC, 0);
    glPixelStorei(0x0CF2, 0); glPixelStorei(0x0CF5, 4); glPixelStorei(0x0CF3, 0); glPixelStorei(0x0CF4, 0);
    glBindTexture(GL_TEXTURE_2D, (GLuint)t.tex);
    for (int k = 0; k < 8 && glGetError() != GL_NO_ERROR; k++) {}
    glTexSubImage2D(GL_TEXTURE_2D, t.level, t.rect[0], t.rect[1], t.rect[2], t.rect[3], t.fmt, t.type, in.data());
    const bool ok = glGetError() == GL_NO_ERROR;
    glBindTexture(GL_TEXTURE_2D, (GLuint)prev);
    glPixelStorei(0x0CF2, rowLen); glPixelStorei(0x0CF5, align); glPixelStorei(0x0CF3, skipR); glPixelStorei(0x0CF4, skipP);
    if (unpack) p_bindBuf(0x88EC, (GLuint)unpack);
    return ok;
}
static void hk_rend(void* r, uint64_t scene, void* q, uint64_t mode, void* ctx, uint64_t ctxId, uint64_t lod) {
    if (!g_shVerifyNow || g_armed != K_SHADOW || GetCurrentThreadId() != g_armTid) { g_rendOrig(r, scene, q, mode, ctx, ctxId, lod); return; }
    Stats& s = g_st[K_SHADOW];
    Drt t = {};
    if (!drt_find(t) || !drt_read(t, g_dA)) { s.notCheckable++; g_rendOrig(r, scene, q, mode, ctx, ctxId, lod); return; }
    g_armed = K_NONE;
    g_rendOrig(r, scene, q, mode, ctx, ctxId, lod);         // stock
    g_armed = K_SHADOW;
    if (!drt_read(t, g_dB) || !drt_write(t, g_dA)) { s.notCheckable++; return; }   // (the stock shadow map stays)
    g_rendOrig(r, scene, q, mode, ctx, ctxId, lod);         // culled, on the restored region
    if (!drt_read(t, g_dA)) { s.notCheckable++; return; }
    const size_t px = (size_t)t.rect[2] * t.rect[3];
    const uint32_t* a = (const uint32_t*)g_dA.data(); const uint32_t* b = (const uint32_t*)g_dB.data();
    uint64_t differ = 0; size_t first = (size_t)-1; double maxAbs = 0;
    for (size_t i = 0; i < px; i++) if (a[i] != b[i]) {
        differ++;
        if (first == (size_t)-1) first = i;
        const double ad = t.type == GL_FLOAT ? fabs((double)((const float*)a)[i] - (double)((const float*)b)[i])
                                             : fabs((double)(a[i] >> 8) - (double)(b[i] >> 8)) / 16777215.0;
        if (ad > maxAbs) maxAbs = ad;
    }
    s.verified++;
    if (differ) {
        s.verifyDiffer++;
        if (differ > s.maxDiffPx) s.maxDiffPx = differ;
        if (maxAbs > s.maxAbs) s.maxAbs = maxAbs;
        if (s.verifyDiffer <= 10)
            logf("shadow_cull verify: MISMATCH in a shadow cascade: %llu of %zu texels differ (max |depth diff| %g; first at %zu,%zu of %dx%d at %d,%d)",
                 (unsigned long long)differ, px, maxAbs, first % (size_t)t.rect[2], first / (size_t)t.rect[2], t.rect[2], t.rect[3], t.rect[0], t.rect[1]);
    }
}
static void hk_shadow(void* r, uint8_t* light, void* scene, float minD, float maxD, int face) {
    if (g_armed != K_NONE) { g_shadowOrig(r, light, scene, minD, maxD, face); return; }
    Stats& s = g_st[K_SHADOW];
    AcquireSRWLockExclusive(&g_lock);
    s.passes++;
    const uint64_t n = s.passes;
    ReleaseSRWLockExclusive(&g_lock);
    const uint32_t b0 = batches_now();
    g_mc.n = 0; g_sh.valid = false;                         // material verdicts and the clip box are per pass
    g_shVerifyNow = g_smode == 2 && g_rendOrig && n % kVerifyEvery == 0;
    g_armTid = GetCurrentThreadId(); g_armed = K_SHADOW;
    g_shadowOrig(r, light, scene, minD, maxD, face);
    g_armed = K_NONE; g_shVerifyNow = false;
    const uint32_t b1 = batches_now();
    if (b1 >= b0) s.passBatches += b1 - b0;
    if (n == 1) logf("shadow_cull: first shadow map pass");
}

// ---------------------------------------------------------------- summary / install
static void summary(FILE* f) {
    if (!g_feat.passCull && !g_feat.shadowCull) return;
    Stats st[K_N];
    AcquireSRWLockShared(&g_lock); memcpy(st, g_st, sizeof(st)); ReleaseSRWLockShared(&g_lock);
    fprintf(f, "pc_mode\t%s\npc_active\t%d\npc_group_hook\t%d\npc_materials\t%s\n", g_mode == 2 ? "verify" : (g_mode ? "cull" : "off"),
            g_itemOrig && cperf::g_pcDraw ? 1 : 0, g_groupOrig ? 1 : 0, g_matNames[0] ? g_matNames : "-");
    fprintf(f, "pc_shadow_mode\t%s\npc_shadow_active\t%d\npc_shadow_verify_hook\t%d\npc_shadow_clip_refreshes\t%llu\npc_shadow_clip_unusable\t%llu\n",
            g_smode == 3 ? "count" : (g_smode == 2 ? "verify" : (g_smode ? "cull" : "off")), g_itemOrig && g_shadowOrig ? 1 : 0, g_rendOrig ? 1 : 0,
            (unsigned long long)g_sh.refreshes, (unsigned long long)g_sh.unusable);
    for (int k = K_BAND; k < K_N; k++) {
        if (k == K_SHADOW ? !g_smode : !g_mode) continue;
        const Stats& s = st[k];
        const char* kn = kKindName[k];
        fprintf(f, "pc_%s_passes\t%llu\npc_%s_items\t%llu\n", kn, (unsigned long long)s.passes, kn, (unsigned long long)s.items);
        for (int w = 0; w < W_N; w++) fprintf(f, "pc_%s_%s\t%llu\n", kn, kWhyName[w], (unsigned long long)s.why[w]);
        fprintf(f, "pc_%s_groups\t%llu\npc_%s_instances\t%llu\npc_%s_instances_culled\t%llu\n", kn, (unsigned long long)s.groups, kn,
                (unsigned long long)s.instances, kn, (unsigned long long)s.instancesCulled);
        for (int w = 0; w < W_N; w++) fprintf(f, "pc_%s_group_%s\t%llu\n", kn, kWhyName[w], (unsigned long long)s.gwhy[w]);
        fprintf(f, "pc_%s_pass_batches\t%llu\npc_%s_group_batches\t%llu\npc_%s_single_batches\t%llu\n", kn, (unsigned long long)s.passBatches, kn,
                (unsigned long long)s.groupBatches, kn, (unsigned long long)(s.passBatches > s.groupBatches ? s.passBatches - s.groupBatches : 0));
        if (k == K_SHADOW ? g_smode == 2 : g_mode == 2)
            fprintf(f, "pc_%s_verified\t%llu\npc_%s_verify_differ\t%llu\npc_%s_verify_not_checkable\t%llu\npc_%s_verify_max_px\t%llu\npc_%s_verify_max_abs\t%g\n",
                    kn, (unsigned long long)s.verified, kn, (unsigned long long)s.verifyDiffer, kn, (unsigned long long)s.notCheckable, kn,
                    (unsigned long long)s.maxDiffPx, kn, s.maxAbs);
    }
}
static void install(uint8_t* eng) {
    g_eng = eng;
    g_mode = g_feat.passCull;
    g_smode = g_feat.shadowCull;
    if (g_mode && !cperf::g_drawGeoOrig) { logf("pass_cull: band / fog OFF (drawGeometry hook not installed)"); g_mode = 0; }
    if (!g_mode && !g_smode) return;
    install_hook(eng + kSiteItem.rva, kSiteItem.expect, kSiteItem.stolen, (void*)hk_item, kSiteItem.name, (void**)&g_itemOrig);
    if (!g_itemOrig) { logf("pass_cull / shadow_cull: OFF (per-object draw hook not installed)"); return; }
    install_hook(eng + kSiteGroup.rva, kSiteGroup.expect, kSiteGroup.stolen, (void*)hk_group, kSiteGroup.name, (void**)&g_groupOrig);
    if (g_mode) {
        cperf::g_pcDraw = draw;
        logf("pass_cull: ON (%s; cross-fade band DEFERRED_ALBEDO_LOD + fog FOG: objects%s that cannot change a pixel are not drawn)",
             g_mode == 2 ? "verify: every 300th pass of each kind drawn stock and culled on the same target and compared" : "cull",
             g_groupOrig ? " and instanced groups" : " (instanced groups: hook NOT installed, drawn)");
    }
    if (g_smode) {
        if (g_smode == 2)
            install_hook(eng + kSiteRend.rva, kSiteRend.expect, kSiteRend.stolen, (void*)hk_rend, kSiteRend.name, (void**)&g_rendOrig);
        if (cperf::g_shadowOrig) { g_shadowOrig = cperf::g_shadowOrig; cperf::g_scShadow = hk_shadow; }   // client_perf already hooks it (anim_offscreen_skip / light_probe): wrap through its tap
        else install_hook(eng + kSiteShadow.rva, kSiteShadow.expect, kSiteShadow.stolen, (void*)hk_shadow, kSiteShadow.name, (void**)&g_shadowOrig);
        logf("shadow_cull: %s (%s; objects%s wholly outside a shadow cascade's clip box are not drawn)", g_shadowOrig ? "ON" : "OFF (hook not installed)",
             g_smode == 3 ? "count only: nothing skipped" : (g_smode == 2 ? (g_rendOrig ? "verify: every 300th shadow pass compared per cascade"
                                                                                       : "verify hook NOT installed: cull without checks") : "cull"),
             g_groupOrig ? " and instanced groups" : "");
    }
}

}  // namespace pcull

static void pc_summary(FILE* f) { pcull::summary(f); }

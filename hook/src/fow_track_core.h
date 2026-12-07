// fow_track_core.h: the engine-free part of the fog-of-war change tracker (fow_skip.h: fow_probe / fow_skip, 1.1 item 24,
// docs\fow_skip_item24.md): the per-frame decision, the drawn-context relevance test of a material, the uniform name
// list, the verify compare of two read-backs and the statistics. Checked offline by hook\test\fow_track_test.cpp
// (build_fow_track_test.cmd, with mutants).
//
// The rule: the fog-of-war render target (FogOfWarRT) is a pure function of its inputs. A frame may keep the previous
// picture only when NO input changed since the last real render: every change signal (hooks) is a reason bit, and the
// camera / target state is compared byte for byte with the state of the last real render. Anything unknown (contexts
// not seen yet, a material whose context list is not built, an unreadable node) counts as a change.
#pragma once
#include <cstdint>
#include <cstring>

namespace fowt {

enum Mode { MODE_PROBE = 0, MODE_SKIP = 1, MODE_VERIFY = 2 };   // probe: track + count, always render

enum Reason : uint32_t {
    R_INIT = 1u << 0,       // no real render yet, or the contexts / scenes the FoW pipeline draws are not known yet
    R_CAMERA = 1u << 1,     // the FoW camera (abs matrix, ortho box, viewport, output) differs from the last real render
    R_TARGET = 1u << 2,     // pipeline / camera handle, renderer resolution, RT size or RT parameter differs
    R_NODE = 1u << 3,       // a node of a drawn scene with a drawn-context material was added / removed / updated /
                            // re-queued (old or new material), or a skinned model above such a mesh was updated
    R_EXPLORED = 1u << 4,   // the explored-region setter ran, or instance data of a drawn node was unmapped
    R_UNIFORM = 1u << 5,    // a global uniform the FoW shaders declare was set to a new value
    R_RESOURCE = 1u << 6,   // a material / shader / code / pipeline / state / geometry resource was (un)loaded
    R_RESIZE = 1u << 7,     // pipeline buffers resized
    R_OPTION = 1u << 8,     // an engine option changed
    R_THREAD = 1u << 9,     // one of the above came from a thread other than the render thread
    R_OCCLUSION = 1u << 10, // occlusion culling on for the FoW camera (results depend on earlier frames)
    R_REFRESH = 1u << 11,   // safety (skip mode): the most frames without a real render were reached
};
static const int kReasons = 12;
static const char* const kReasonName[kReasons] = { "init", "camera", "target", "node", "explored", "uniform",
                                                   "resource", "resize", "option", "other_thread", "occlusion", "refresh" };

// the state compared byte for byte (zero-filled first, so padding never differs)
struct Snap {
    uint8_t cam[128];   // FoW camera: abs matrix (64), frustum / viewport / output block (52), output texture (8)
    uint8_t tgt[32];    // camera handle, pipeline handle, renderer resolution, RT width / height, RT parameter
    uint8_t occlusion;  // occlusion culling flag of the camera
    Snap() { memset(this, 0, sizeof(*this)); }
};

struct State {
    bool haveRender = false;   // the RT holds the picture of a real render with `last` as its state
    uint32_t sinceRender = 0;  // FoW frames since that render (skipped frames)
    Snap last;
};

enum Action { ACT_RENDER = 0, ACT_SKIP = 1, ACT_VERIFY = 2 };
struct Decision { Action act; uint32_t reasons; bool unchanged; };

// pending = the reason bits the hooks set since the last decision; ctxKnown = the drawn contexts were seen in a real render
inline Decision decide(const State& st, const Snap& s, uint32_t pending, bool ctxKnown, Mode mode, uint32_t refreshFrames) {
    uint32_t r = pending;
    if (!st.haveRender || !ctxKnown) r |= R_INIT;
    if (st.haveRender && memcmp(st.last.cam, s.cam, sizeof(s.cam)) != 0) r |= R_CAMERA;
    if (st.haveRender && memcmp(st.last.tgt, s.tgt, sizeof(s.tgt)) != 0) r |= R_TARGET;
    if (s.occlusion) r |= R_OCCLUSION;
    Decision d = { ACT_RENDER, r, r == 0 };
    if (!d.unchanged) return d;
    if (mode == MODE_SKIP) {
        if (refreshFrames && st.sinceRender >= refreshFrames) d.reasons |= R_REFRESH;
        else d.act = ACT_SKIP;
    } else if (mode == MODE_VERIFY) d.act = ACT_VERIFY;
    return d;
}
// after the frame: a real render (also a verify render) makes `s` the RT's state
inline void commit(State& st, const Decision& d, const Snap& s) {
    if (d.act == ACT_SKIP) { st.sinceRender++; return; }
    st.haveRender = true; st.sinceRender = 0; st.last = s;
}

// small sets: the context ids / scene ids the FoW pipeline drew in its real renders
struct IdSet {
    int n = 0; bool overflow = false; int id[8] = {};
    bool has(int v) const { for (int i = 0; i < n; i++) if (id[i] == v) return true; return false; }
    void add(int v) { if (has(v)) return; if (n < 8) id[n++] = v; else overflow = true; }
    bool known() const { return n > 0 && !overflow; }
};
// a material's context-id list (Horde material +0x258 vector<char>, built lazily: flag +0x2b0)
// true = the material can be drawn by a drawn context (or that is not known)
inline bool ctx_list_relevant(const IdSet& drawn, bool built, const uint8_t* b, size_t n) {
    if (!drawn.known()) return true;
    if (!built || (!b && n) || n > 255) return true;
    for (size_t i = 0; i < n; i++) if (drawn.has((int)(int8_t)b[i])) return true;
    return false;
}

// Global uniforms the stock FoW shaders declare (HEIGHT: shaders/voxel/height.shader + utilityLib/vertCommon.glsl;
// FOW_RT_EXPLORED: shaders/cubemitter.shader + utilityLib/cubemitterCommon.glsl + desaturate.glsl). Only these can
// change the picture through h3dSetGlobalUniform; every other global (light, sky, fog, fowViewMat) is not read there.
static const char* const kFowUniforms[] = { "viewProjMat", "viewMat", "worldMat", "worldNormalMat", "modelScale", "bones",
                                            "cubeBatchTransformArray", "cubeBatchColorArray", "global_desaturate_multiplier" };
inline bool uniform_relevant(const char* name) {
    if (!name) return true;
    for (const char* u : kFowUniforms) if (!strcmp(u, name)) return true;
    return false;
}
// a global uniform set: 1 = changes the FoW input. Type 1 (float) is compared by value with the last value (cnt floats,
// up to 16); any other type of a relevant name counts as a change. last/lastN = the stored value (updated here).
inline int uniform_changed(int type, const float* v, int cnt, float* last, int& lastN) {
    if (type != 1 || !v || cnt < 1 || cnt > 16) { lastN = -1; return 1; }
    const bool same = lastN == cnt && memcmp(last, v, sizeof(float) * (size_t)cnt) == 0;
    memcpy(last, v, sizeof(float) * (size_t)cnt); lastN = cnt;
    return same ? 0 : 1;
}

// verify: two read-backs of the RT (RGBA float, rows bottom-up, w x h); differing pixels (bit-exact) and their box
struct Diff { int64_t px = 0; int x0 = 0, y0 = 0, x1 = -1, y1 = -1; float maxAbs = 0.0f; };
inline Diff compare_rgba(const float* a, const float* b, int w, int h) {
    Diff d;
    for (int y = 0; y < h; y++) {
        const float* ra = a + (size_t)y * w * 4; const float* rb = b + (size_t)y * w * 4;
        for (int x = 0; x < w; x++) {
            if (memcmp(ra + x * 4, rb + x * 4, 16) == 0) continue;
            if (!d.px) { d.x0 = d.x1 = x; d.y0 = d.y1 = y; }
            d.px++;
            if (x < d.x0) d.x0 = x;
            if (x > d.x1) d.x1 = x;
            if (y > d.y1) d.y1 = y;
            for (int c = 0; c < 4; c++) { float e = ra[x * 4 + c] - rb[x * 4 + c]; if (e < 0) e = -e; if (e > d.maxAbs) d.maxAbs = e; }
        }
    }
    return d;
}

// statistics of a span (a 10 s row, the run, the render_probe.req window)
struct Stats {
    uint64_t calls = 0, rendered = 0, skipped = 0, unchanged = 0, verified = 0, verifyDiffer = 0, verifyReadFail = 0;
    uint64_t reason[kReasons] = {};
    int64_t renderTicks = 0, decideTicks = 0, updateTicks = 0, verifyTicks = 0;
    int64_t diffPx = 0, maxDiffPx = 0;
    void add(const Decision& d) {
        calls++;
        if (d.unchanged) unchanged++;
        if (d.act == ACT_SKIP) skipped++; else rendered++;
        for (int i = 0; i < kReasons; i++) if (d.reasons & (1u << i)) reason[i]++;
    }
    void add_verify(bool ok, int64_t px) {
        if (!ok) { verifyReadFail++; return; }
        verified++;
        if (px) { verifyDiffer++; diffPx += px; if (px > maxDiffPx) maxDiffPx = px; }
    }
    void merge(const Stats& o) {
        calls += o.calls; rendered += o.rendered; skipped += o.skipped; unchanged += o.unchanged; verified += o.verified;
        verifyDiffer += o.verifyDiffer; verifyReadFail += o.verifyReadFail;
        for (int i = 0; i < kReasons; i++) reason[i] += o.reason[i];
        renderTicks += o.renderTicks; decideTicks += o.decideTicks; updateTicks += o.updateTicks; verifyTicks += o.verifyTicks;
        diffPx += o.diffPx; if (o.maxDiffPx > maxDiffPx) maxDiffPx = o.maxDiffPx;
    }
    double unchanged_pct() const { return calls ? 100.0 * (double)unchanged / (double)calls : 0.0; }
};

}  // namespace fowt

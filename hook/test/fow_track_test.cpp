// Offline test for the fog-of-war change tracker (hook\src\fow_track_core.h: fow_probe / fow_skip). The frame decision
// (every reason forces a real render; skip / verify only on unchanged frames; the refresh limit), the state a render /
// skip leaves, the drawn-context test of a material, the uniform list and value compare, the verify compare and the
// statistics. Exit code 0 = every check passed.
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>
#include "fow_track_core.h"

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

using namespace fowt;

static Snap snap(uint8_t camByte, uint8_t tgtByte, bool occ = false) {
    Snap s; s.cam[5] = camByte; s.cam[127] = camByte; s.tgt[0] = tgtByte; s.occlusion = occ ? 1 : 0; return s;
}

int main() {
    // ---- no render yet: always a real render (init), in every mode
    {
        State st; Snap a = snap(1, 1);
        for (int m = 0; m < 3; m++) {
            Decision d = decide(st, a, 0, true, (Mode)m, 10);
            CHECK(d.act == ACT_RENDER && (d.reasons & R_INIT) && !d.unchanged, "first frame renders (init) in mode %d", m);
        }
        Decision d = decide(st, a, 0, false, MODE_SKIP, 10);
        CHECK(d.act == ACT_RENDER && (d.reasons & R_INIT), "contexts unknown: init");
    }
    // ---- after a render: the same state and no event = unchanged; the mode decides what happens
    {
        State st; Snap a = snap(1, 1);
        commit(st, decide(st, a, 0, true, MODE_SKIP, 10), a);
        CHECK(st.haveRender && st.sinceRender == 0, "a render makes the RT state known");
        Decision p = decide(st, a, 0, true, MODE_PROBE, 10);
        CHECK(p.unchanged && p.reasons == 0 && p.act == ACT_RENDER, "probe: unchanged frame still renders");
        Decision s = decide(st, a, 0, true, MODE_SKIP, 10);
        CHECK(s.unchanged && s.act == ACT_SKIP, "skip: unchanged frame is skipped");
        Decision v = decide(st, a, 0, true, MODE_VERIFY, 10);
        CHECK(v.unchanged && v.act == ACT_VERIFY, "verify: unchanged frame is verified");
        Decision n = decide(st, a, 0, false, MODE_SKIP, 10);
        CHECK(n.act == ACT_RENDER && (n.reasons & R_INIT), "contexts unknown after a render: still init");
    }
    // ---- every change source forces a real render (skip and verify mode alike)
    {
        State st; Snap a = snap(1, 1);
        commit(st, decide(st, a, 0, true, MODE_SKIP, 10), a);
        Decision c = decide(st, snap(2, 1), 0, true, MODE_SKIP, 10);
        CHECK(c.act == ACT_RENDER && c.reasons == R_CAMERA && !c.unchanged, "camera byte differs: render (camera)");
        Snap last = a; last.cam[127] = 9;
        Decision c2 = decide(st, last, 0, true, MODE_VERIFY, 10);
        CHECK(c2.act == ACT_RENDER && c2.reasons == R_CAMERA, "the last camera byte differs: render, no verify");
        Decision t = decide(st, snap(1, 2), 0, true, MODE_SKIP, 10);
        CHECK(t.act == ACT_RENDER && t.reasons == R_TARGET, "target differs: render (target)");
        for (int i = 0; i < kReasons; i++) {
            const uint32_t bit = 1u << i;
            if (bit == R_INIT || bit == R_CAMERA || bit == R_TARGET || bit == R_OCCLUSION || bit == R_REFRESH) continue;
            Decision e = decide(st, a, bit, true, MODE_SKIP, 10);
            CHECK(e.act == ACT_RENDER && (e.reasons & bit) && !e.unchanged, "pending %s: render", kReasonName[i]);
        }
        Decision o = decide(st, snap(1, 1, true), 0, true, MODE_SKIP, 10);
        CHECK(o.act == ACT_RENDER && (o.reasons & R_OCCLUSION), "occlusion culling on: always render");
        commit(st, o, snap(1, 1, true));
        Decision o2 = decide(st, snap(1, 1, true), 0, true, MODE_SKIP, 10);
        CHECK(o2.act == ACT_RENDER && (o2.reasons & R_OCCLUSION), "occlusion: the same state still renders");
    }
    // ---- a skip keeps the RT state of the last real render: A, skip, B (renders), back to A (renders again)
    {
        State st; Snap a = snap(1, 1), b = snap(2, 1);
        commit(st, decide(st, a, 0, true, MODE_SKIP, 100), a);
        Decision s = decide(st, a, 0, true, MODE_SKIP, 100); commit(st, s, a);
        CHECK(s.act == ACT_SKIP && st.sinceRender == 1 && st.last.cam[5] == 1, "skip: counted, state unchanged");
        Decision db = decide(st, b, 0, true, MODE_SKIP, 100); commit(st, db, b);
        CHECK(db.act == ACT_RENDER && st.sinceRender == 0 && st.last.cam[5] == 2, "B renders and becomes the state");
        Decision da = decide(st, a, 0, true, MODE_SKIP, 100);
        CHECK(da.act == ACT_RENDER && da.reasons == R_CAMERA, "back to A: differs from B, renders");
        // a verify render also becomes the state
        State sv; commit(sv, decide(sv, a, 0, true, MODE_VERIFY, 0), a);
        Decision v = decide(sv, a, 0, true, MODE_VERIFY, 0); commit(sv, v, a);
        CHECK(v.act == ACT_VERIFY && sv.sinceRender == 0 && sv.haveRender, "verify frame resets the frames-since-render count");
    }
    // ---- refresh: at most N skipped frames in a row, then a real render (reason refresh), then skipping again
    {
        const uint32_t N = 5;
        State st; Snap a = snap(1, 1);
        commit(st, decide(st, a, 0, true, MODE_SKIP, N), a);
        int skips = 0; Decision d{};
        for (;;) { d = decide(st, a, 0, true, MODE_SKIP, N); commit(st, d, a); if (d.act != ACT_SKIP) break; if (++skips > 50) break; }
        CHECK(skips == (int)N, "refresh after exactly %u skipped frames (got %d)", N, skips);
        CHECK(d.act == ACT_RENDER && d.reasons == R_REFRESH && d.unchanged, "refresh frame: reason refresh only, still 'unchanged'");
        Decision n = decide(st, a, 0, true, MODE_SKIP, N);
        CHECK(n.act == ACT_SKIP, "after the refresh render: skipping again");
        State s0; commit(s0, decide(s0, a, 0, true, MODE_SKIP, 0), a);
        for (int i = 0; i < 1000; i++) commit(s0, decide(s0, a, 0, true, MODE_SKIP, 0), a);
        CHECK(decide(s0, a, 0, true, MODE_SKIP, 0).act == ACT_SKIP, "refresh 0 = no limit");
        State sv; commit(sv, decide(sv, a, 0, true, MODE_VERIFY, 1), a);
        CHECK(decide(sv, a, 0, true, MODE_VERIFY, 1).reasons == 0, "verify mode: no refresh reason");
    }
    // ---- drawn sets and the material context test
    {
        IdSet s; CHECK(!s.known(), "empty set: not known");
        s.add(3); s.add(3); s.add(7);
        CHECK(s.known() && s.n == 2 && s.has(3) && s.has(7) && !s.has(4), "set: add / has / no duplicates");
        IdSet big; for (int i = 0; i < 9; i++) big.add(i);
        CHECK(big.overflow && !big.known(), "set: a 9th id overflows (= not known)");
        const uint8_t lst[] = { 1, 2, 9, 3 };
        CHECK(ctx_list_relevant(IdSet(), true, lst, 4), "drawn contexts unknown: relevant");
        CHECK(ctx_list_relevant(s, true, lst, 4), "list ending with a drawn id: relevant");
        CHECK(ctx_list_relevant(s, true, lst + 3, 1), "single drawn id: relevant");
        CHECK(!ctx_list_relevant(s, true, lst, 3), "list without a drawn id: not relevant");
        CHECK(!ctx_list_relevant(s, true, lst, 0), "built empty list: not relevant");
        CHECK(ctx_list_relevant(s, false, nullptr, 0), "list not built yet: relevant");
        CHECK(ctx_list_relevant(s, true, lst, 300), "implausible size: relevant");
        CHECK(ctx_list_relevant(big, true, lst, 0), "overflowed drawn set: relevant");
        IdSet neg; neg.add(-1);
        const uint8_t ff[] = { 0xFF };
        CHECK(ctx_list_relevant(neg, true, ff, 1), "ids are signed chars (0xFF = -1)");
    }
    // ---- uniforms
    {
        const char* fow[] = { "viewProjMat", "worldMat", "modelScale", "bones", "cubeBatchColorArray", "global_desaturate_multiplier" };
        for (const char* n : fow) CHECK(uniform_relevant(n), "%s: read by a FoW shader", n);
        const char* other[] = { "lightDir", "fowViewMat", "celestialLightPos", "shadowMats", "cloud_speed", "" };
        for (const char* n : other) CHECK(!uniform_relevant(n), "%s: not read by a FoW shader", n);
        CHECK(uniform_relevant(nullptr), "no name: counts");
        float last[16] = {}; int lastN = -1;
        float one = 1.0f, zero = 0.0f;
        CHECK(uniform_changed(1, &one, 1, last, lastN) == 1, "first set: a change");
        CHECK(uniform_changed(1, &one, 1, last, lastN) == 0, "same float again: no change");
        CHECK(uniform_changed(1, &zero, 1, last, lastN) == 1, "new float: a change");
        CHECK(uniform_changed(1, &zero, 1, last, lastN) == 0, "and the same again: none");
        float two[2] = { 0.0f, 0.0f };
        CHECK(uniform_changed(1, two, 2, last, lastN) == 1, "other count: a change");
        CHECK(uniform_changed(2, two, 1, last, lastN) == 1 && uniform_changed(2, two, 1, last, lastN) == 1, "non-float type: always a change");
        CHECK(uniform_changed(1, &zero, 1, last, lastN) == 1, "after a non-float set the float counts again");
    }
    // ---- verify compare (bit-exact, box, alpha counts)
    {
        const int w = 4, h = 3;
        std::vector<float> a((size_t)w * h * 4, 0.25f), b = a;
        Diff d0 = compare_rgba(a.data(), b.data(), w, h);
        CHECK(d0.px == 0 && d0.x1 < d0.x0, "identical: no pixel differs");
        b[((size_t)(h - 1) * w + (w - 1)) * 4 + 1] = 0.5f;          // last pixel, green
        Diff d1 = compare_rgba(a.data(), b.data(), w, h);
        CHECK(d1.px == 1 && d1.x0 == 3 && d1.x1 == 3 && d1.y0 == 2 && d1.y1 == 2 && std::fabs(d1.maxAbs - 0.25f) < 1e-6f,
              "last pixel differs: 1 px at (3,2), |diff| 0.25 (got %lld px [%d,%d]-[%d,%d] %.3f)", (long long)d1.px, d1.x0, d1.y0, d1.x1, d1.y1, d1.maxAbs);
        b[1 * 4 + 3] = 0.0f;                                       // pixel (1,0), alpha only
        Diff d2 = compare_rgba(a.data(), b.data(), w, h);
        CHECK(d2.px == 2 && d2.x0 == 1 && d2.y0 == 0 && d2.x1 == 3 && d2.y1 == 2, "alpha-only difference counts; box spans both");
        b[((size_t)1 * w + 0) * 4 + 0] = 9.0f;                     // pixel (0,1): left of the first one found
        Diff d3 = compare_rgba(a.data(), b.data(), w, h);
        CHECK(d3.px == 3 && d3.x0 == 0 && d3.x1 == 3 && std::fabs(d3.maxAbs - 8.75f) < 1e-6f, "box grows left; max |diff| 8.75");
        std::vector<float> c = a, e = a; c[0] = 0.0f; e[0] = -0.0f;
        CHECK(compare_rgba(c.data(), e.data(), w, h).px == 1, "+0 vs -0: bit-exact compare sees it");
    }
    // ---- statistics
    {
        Stats s;
        s.add({ ACT_RENDER, R_INIT, false }); s.add({ ACT_SKIP, 0, true }); s.add({ ACT_SKIP, 0, true }); s.add({ ACT_RENDER, R_CAMERA | R_NODE, false });
        CHECK(s.calls == 4 && s.rendered == 2 && s.skipped == 2 && s.unchanged == 2, "stats: frames / rendered / skipped / unchanged");
        CHECK(s.reason[0] == 1 && s.reason[1] == 1 && s.reason[3] == 1 && s.reason[2] == 0, "stats: reason counts per bit");
        CHECK(std::fabs(s.unchanged_pct() - 50.0) < 1e-9, "stats: 50 %% unchanged");
        s.add_verify(true, 0); s.add_verify(true, 12); s.add_verify(false, 0); s.add_verify(true, 3);
        CHECK(s.verified == 3 && s.verifyDiffer == 2 && s.verifyReadFail == 1 && s.maxDiffPx == 12 && s.diffPx == 15, "stats: verify counts");
        Stats t; t.add({ ACT_VERIFY, 0, true }); t.maxDiffPx = 40; t.renderTicks = 5;
        s.renderTicks = 7; s.merge(t);
        CHECK(s.calls == 5 && s.rendered == 3 && s.unchanged == 3 && s.maxDiffPx == 40 && s.renderTicks == 12, "stats: merge");
        CHECK(Stats().unchanged_pct() == 0.0, "stats: empty = 0 %%");
    }
    printf("%d checks, %d failed\n", g_checks, g_fail);
    return g_fail ? 1 : 0;
}

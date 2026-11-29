// client_perf_test.cpp - offline checks of the engine-independent parts of native/hook/client_perf.h:
//  1. in_shadow_cascades (centre +- sum|m| * half extent) against a brute-force projection of the box's 8 corners,
//     for random boxes and random orthographic cascade matrices: the same verdict (both ranges [-1,1] and [0,1]).
//  2. the tile -> layer key of terrain_recolor_once against the engine's floor division (FUN_180362dd0): two tiles
//     share a key exactly when they share a layer (negative coordinates included).
// Build: cl /std:c++17 /EHsc /O2 client_perf_test.cpp
#define NOMINMAX
#include <windows.h>
#include <algorithm>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cmath>
#include <random>
#include <unordered_set>
#include <unordered_map>
#include <string>
#include <GL/gl.h>
#include <vector>
#include <memory>

// --- stubs for what client_perf.h uses from stonehearth_expanded.cpp
static void logf(const char*, ...) {}
static FILE* open_run_file(const wchar_t*, const wchar_t*) { return nullptr; }
struct Site { uint32_t rva; uint8_t expect[16]; uint8_t stolen; const char* name; };
static void* install_hook(uint8_t*, const uint8_t*, size_t, void*, const char*, void** = nullptr) { return nullptr; }
struct Features { bool terrainRecolorOnce = false, animSkip = false, animProbe = false, clientProbe = false, gfxDiag = false;
                  int animSkipLevel = -1, animSkipMargin = 4, animShadowRange = 1;
                  bool lightProbe = false, lightDepthBounds = false, lightWaterSkip = false, lightWaterVerify = false;
                  bool gfx = false; int animMode = -1; bool animMtVerify = false, animGpuProbe = false; };
static Features g_feat;
static int physical_cores_allowed(uint64_t*) { return 8; }
static int cores_option(int, int phys) { int o = phys - 2; o = o >= 8 ? 8 : o >= 6 ? 6 : o >= 4 ? 4 : 2; return o > 6 ? 6 : o; }
namespace gfx { static SRWLOCK g_lock = SRWLOCK_INIT; struct Opt { int anim = 0; }; static Opt g_opt;
                typedef void (*anim_update_t)(void*, void*, void*, void*); static anim_update_t g_animOrig; static bool g_animAvail; }
static LARGE_INTEGER g_qpf;
static wchar_t g_runDir[MAX_PATH] = L".";
#include "../hook/client_perf.h"

static bool brute(const float* b, float lo, float hi) {
    for (int k = 0; k < 4; k++) {
        const float* m = cperf::g_shadowMats[k];
        float mn[2] = { 1e30f, 1e30f }, mx[2] = { -1e30f, -1e30f };
        for (int c = 0; c < 8; c++) {
            float p[3] = { (c & 1) ? b[3] : b[0], (c & 2) ? b[4] : b[1], (c & 4) ? b[5] : b[2] };
            for (int row = 0; row < 2; row++) {
                float v = m[row] * p[0] + m[4 + row] * p[1] + m[8 + row] * p[2] + m[12 + row];
                mn[row] = std::min(mn[row], v); mx[row] = std::max(mx[row], v);
            }
        }
        if (mx[0] >= lo && mn[0] <= hi && mx[1] >= lo && mn[1] <= hi) return true;
    }
    return false;
}

int main() {
    QueryPerformanceFrequency(&g_qpf);
    std::mt19937 rng(12345);
    std::uniform_real_distribution<float> U(-1.0f, 1.0f);
    int fails = 0;
    // 1. shadow cascades: orthographic light matrices (rotation * scale + translation, column-major)
    long agree = 0, disagree = 0, insideCount = 0;
    for (int range = 0; range < 2; range++) {
        cperf::g_shadowLo = range ? -1.0f : 0.0f; cperf::g_shadowHi = 1.0f;
        for (int trial = 0; trial < 200; trial++) {
            for (int k = 0; k < 4; k++) {
                float* m = cperf::g_shadowMats[k];
                float s = 0.002f * (k + 1) * (1.0f + U(rng) * 0.5f);   // ~ 1 / (cascade width in blocks)
                for (int i = 0; i < 12; i++) m[i] = U(rng) * s;
                m[3] = m[7] = m[11] = 0.0f; m[15] = 1.0f;
                m[12] = U(rng) * 0.6f; m[13] = U(rng) * 0.6f; m[14] = U(rng);
            }
            for (int i = 0; i < 1000; i++) {
                float c[3] = { U(rng) * 1500.0f, U(rng) * 200.0f, U(rng) * 1500.0f };
                float e[3] = { std::fabs(U(rng)) * 8.0f + 0.5f, std::fabs(U(rng)) * 8.0f + 0.5f, std::fabs(U(rng)) * 8.0f + 0.5f };
                float b[6] = { c[0] - e[0], c[1] - e[1], c[2] - e[2], c[0] + e[0], c[1] + e[1], c[2] + e[2] };
                bool a = cperf::in_shadow_cascades(b), r = brute(b, cperf::g_shadowLo, cperf::g_shadowHi);
                if (a == r) agree++;
                else {   // allow a disagreement only right at the edge (float rounding)
                    float b2[6]; memcpy(b2, b, sizeof(b2));
                    for (int j = 0; j < 3; j++) { b2[j] -= 0.01f; b2[3 + j] += 0.01f; }
                    if (!brute(b2, cperf::g_shadowLo, cperf::g_shadowHi)) { disagree++; } else agree++;
                }
                insideCount += a;
            }
        }
    }
    printf("shadow cascades: %ld agree, %ld real disagreements, %ld inside  %s\n", agree, disagree, insideCount, disagree ? "FAIL" : "OK");
    fails += disagree != 0;
    // 2. layer keys: same key <=> same floor-divided layer
    const int L[3] = { 256, 500, 256 };
    auto layer = [&](const int* t, int* out) { for (int i = 0; i < 3; i++) out[i] = (int)std::floor((double)t[i] / (double)L[i]); };
    auto key = [&](const int* t) {
        int64_t lx = (int64_t)floor((double)t[0] / (double)L[0]), ly = (int64_t)floor((double)t[1] / (double)L[1]), lz = (int64_t)floor((double)t[2] / (double)L[2]);
        return ((uint64_t)(lx & 0x1FFFFF) << 42) | ((uint64_t)(ly & 0x1FFFFF) << 21) | (uint64_t)(lz & 0x1FFFFF);
    };
    std::uniform_int_distribution<int> T(-4000, 4000), Y(-600, 1200);
    long pairs = 0, bad = 0;
    for (int i = 0; i < 200000; i++) {
        int a[3] = { T(rng) / 32 * 32, Y(rng) / 32 * 32, T(rng) / 32 * 32 }, b[3] = { a[0] + (T(rng) % 300), a[1] + (Y(rng) % 600), a[2] + (T(rng) % 300) };
        int la[3], lb[3]; layer(a, la); layer(b, lb);
        bool same = la[0] == lb[0] && la[1] == lb[1] && la[2] == lb[2];
        bool sameKey = key(a) == key(b);
        pairs++; if (same != sameKey) bad++;
    }
    printf("layer keys: %ld tile pairs, %ld wrong  %s\n", pairs, bad, bad ? "FAIL" : "OK");
    fails += bad != 0;
    // 3. box_ok
    float good[6] = { 0, 0, 0, 1, 1, 1 }, inv[6] = { 1, 0, 0, 0, 1, 1 };
    bool bo = cperf::box_ok(good) && !cperf::box_ok(inv);
    printf("box_ok: %s\n", bo ? "OK" : "FAIL");
    fails += !bo;
    // 4. frustum layout (6 planes at camera +0x230, then the origin) and the orthographic test, with the planes the
    //    probe printed in run 20261119_100332 (normals renormalised: the print rounded them)
    {
        auto cam = [](const float (*pl)[4]) {
            static uint8_t buf[3][0x400]; static int next = 0;
            uint8_t* c = buf[next++ % 3]; memset(c, 0, 0x400);
            float* f = (float*)(c + 0x230);
            for (int i = 0; i < 6; i++) {
                float l = std::sqrt(pl[i][0] * pl[i][0] + pl[i][1] * pl[i][1] + pl[i][2] * pl[i][2]);
                for (int j = 0; j < 3; j++) f[i * 4 + j] = l > 0 ? pl[i][j] / l : 0.0f;
                f[i * 4 + 3] = pl[i][3];
            }
            return c;
        };
        const float fow[6][4] = { {-1,0,0,-934.375f}, {1,0,0,-365.625f}, {0,0,1,-1459.961f}, {0,0,-1,159.961f}, {0,1,0,-446.619f}, {0,-1,0,-679.887f} };
        const float mainc[6][4] = { {0.8f,0.4f,0.6f,-622.261f}, {0.128f,0.352f,-0.9f,330.680f}, {0.789f,-0.516f,-0.3f,22.059f},
                                    {-0.222f,0.971f,0.1f,-210.239f}, {0.742f,0.594f,-0.3f,-243.870f}, {-0.742f,-0.594f,0.3f,-754.117f} };
        const float portrait[6][4] = { {0.8f,0.0f,0.5f,-1.250f}, {-0.846f,0.0f,-0.5f,-1.250f}, {0.042f,-0.997f,-0.1f,1.073f},
                                       {-0.042f,0.997f,0.1f,-3.573f}, {0.531f,0.078f,-0.8f,-2.023f}, {-0.531f,-0.078f,0.8f,-495.978f} };
        const float zero[6][4] = {};
        // fog of war: orthographic over the whole map (ignored); main: perspective; portrait: orthographic but small (used)
        uint8_t* a = cam(fow); bool fowOk = cperf::frustum_ok(a) && cperf::frustum_ortho(a) && cperf::frustum_whole_map(a);
        uint8_t* b = cam(mainc); bool mainOk = cperf::frustum_ok(b) && !cperf::frustum_ortho(b) && !cperf::frustum_whole_map(b);
        uint8_t* c = cam(portrait); bool porOk = cperf::frustum_ok(c) && cperf::frustum_ortho(c) && !cperf::frustum_whole_map(c);
        uint8_t* z = cam(zero); bool zeroOk = !cperf::frustum_ok(z);
        bool ok = fowOk && mainOk && porOk && zeroOk;
        printf("frustum: fog of war whole-map ortho %s, main perspective %s, portrait small ortho %s, zero planes rejected %s  %s\n",
               fowOk ? "yes" : "NO", mainOk ? "yes" : "NO", porOk ? "yes" : "NO", zeroOk ? "yes" : "NO", ok ? "OK" : "FAIL");
        fails += !ok;
    }
    // 5. climb: from the moved bone node to the node standing for the entity (fake scene nodes)
    {
        static uint8_t nodes[8][0x200];
        auto mk = [&](int i, int handle, uint8_t* parent, float x0, float y0, float z0, float x1, float y1, float z1) {
            uint8_t* n = nodes[i]; memset(n, 0, 0x200);
            *(uint8_t**)(n + 0x88) = parent; *(int*)(n + 0x94) = handle;
            float b[6] = { x0, y0, z0, x1, y1, z1 }; memcpy(n + 0x118, b, sizeof(b));
            return n;
        };
        const float I = 3.4e38f;
        uint8_t* root = mk(0, 1, nullptr, I, I, I, -I, -I, -I);
        uint8_t* grp = mk(1, 102, root, I, I, I, -I, -I, -I);
        // a: invalid bone -> mesh box -> group: the mesh
        uint8_t* mesh = mk(2, 101, grp, -131, 45, 793, -129, 48.4f, 794.7f);
        uint8_t* bone = mk(3, 100, mesh, I, I, I, -I, -I, -I);
        bool a = cperf::climb(bone, -1) == mesh;
        // b: valid small bone -> bigger joint -> model -> group: the model
        uint8_t* model = mk(4, 201, grp, 0, 0, 0, 2, 3, 2);
        uint8_t* joint = mk(5, 202, model, 0.5f, 1, 0.5f, 1.5f, 3, 1.5f);
        uint8_t* bone2 = mk(6, 203, joint, 1, 2, 1, 1.2f, 2.2f, 1.2f);
        bool b = cperf::climb(bone2, -1) == model;
        // c: empty box at the origin (the shared node of run 100332) counts as box-less: invalid bone -> empty -> group = none
        uint8_t* empty = mk(7, 704, grp, 0, 0, 0, 0, 0, 0);
        mk(3, 100, empty, I, I, I, -I, -I, -I);
        bool c = cperf::climb(bone, -1) == nullptr;
        // d: a box wider than 96 above a valid one stops the climb
        mk(1, 102, root, 0, 0, 0, 200, 10, 10);
        mk(3, 100, mesh, I, I, I, -I, -I, -I);
        bool d = cperf::climb(bone, -1) == mesh;
        // e: fixed levels
        bool e = cperf::climb(bone2, 0) == bone2 && cperf::climb(bone2, 1) == joint && cperf::climb(bone2, 9) == grp;
        bool ok = a && b && c && d && e;
        printf("climb: mesh %s, model %s, empty box skipped %s, wide box stops %s, levels %s  %s\n", a ? "yes" : "NO", b ? "yes" : "NO",
               c ? "yes" : "NO", d ? "yes" : "NO", e ? "yes" : "NO", ok ? "OK" : "FAIL");
        fails += !ok;
    }
    // 6. light_depth_bounds: the window depth range of a sphere (sphere_depth_range) against a brute-force projection of
    //    points of the sphere (bounds for the drawn radius R + 1, points within the light's reach R), for a perspective and an orthographic camera: every point in front of the near plane and
    //    before the far plane lies inside the range (nothing the light could reach is rejected), and the range is tight
    {
        auto lookat = [](float* V, const float* eye, const float* at) {   // column-major, camera looks down -z
            float f[3] = { at[0] - eye[0], at[1] - eye[1], at[2] - eye[2] };
            float fl = std::sqrt(f[0] * f[0] + f[1] * f[1] + f[2] * f[2]); for (float& x : f) x /= fl;
            float up[3] = { 0, 1, 0 };
            float s[3] = { f[1] * up[2] - f[2] * up[1], f[2] * up[0] - f[0] * up[2], f[0] * up[1] - f[1] * up[0] };
            float sl = std::sqrt(s[0] * s[0] + s[1] * s[1] + s[2] * s[2]); for (float& x : s) x /= sl;
            float u[3] = { s[1] * f[2] - s[2] * f[1], s[2] * f[0] - s[0] * f[2], s[0] * f[1] - s[1] * f[0] };
            float M[16] = { s[0], u[0], -f[0], 0, s[1], u[1], -f[1], 0, s[2], u[2], -f[2], 0,
                            -(s[0] * eye[0] + s[1] * eye[1] + s[2] * eye[2]), -(u[0] * eye[0] + u[1] * eye[1] + u[2] * eye[2]),
                            (f[0] * eye[0] + f[1] * eye[1] + f[2] * eye[2]), 1 };
            memcpy(V, M, sizeof(M));
        };
        long pts = 0, outside = 0, cases = 0, loose = 0, none = 0;
        for (int ortho = 0; ortho < 2; ortho++) {
            alignas(16) static uint8_t cam[0x300];
            float* V = (float*)(cam + 0x1B0); float* P = (float*)(cam + 0x1F0);
            float eye[3] = { 343.0f, 247.1f, 497.6f }, at[3] = { 120.0f, 40.0f, 760.0f };
            lookat(V, eye, at);
            float n = 2.0f, fa = 1200.0f;
            memset(P, 0, 64);
            if (!ortho) { float t = 1.0f / std::tan(0.5f * 45.0f * 3.14159265f / 180.0f);
                          P[0] = t / (16.0f / 9.0f); P[5] = t; P[10] = -(fa + n) / (fa - n); P[11] = -1; P[14] = -2 * fa * n / (fa - n); }
            else { P[0] = 2.0f / 300; P[5] = 2.0f / 170; P[10] = -2.0f / (fa - n); P[14] = -(fa + n) / (fa - n); P[15] = 1; }
            std::uniform_real_distribution<float> D(-1.0f, 1.0f);
            for (int t = 0; t < 4000; t++) {
                // centres along the view, from behind the camera to past the far plane, with lateral spread
                float dist = -20.0f + (t % 400) * 3.2f, c[3];
                float dir[3] = { at[0] - eye[0], at[1] - eye[1], at[2] - eye[2] };
                float dl = std::sqrt(dir[0] * dir[0] + dir[1] * dir[1] + dir[2] * dir[2]);
                for (int i = 0; i < 3; i++) c[i] = eye[i] + dir[i] / dl * dist + D(rng) * 60.0f;
                float R = 1.0f + (D(rng) + 1.0f) * 12.0f;
                double zmin, zmax;
                bool ok = cperf::sphere_depth_range(cam, c, R + 1.0f, zmin, zmax);   // as in game: drawn sphere r2 + 1, light reaches r2
                cases++;
                double lo = 2, hi = -1;
                for (int k = 0; k < 600; k++) {   // points on and in the sphere, plus the two poles along the view axis
                    float p[3];
                    if (k < 2) { float vz[3] = { -V[2], -V[6], -V[10] }; float sgn = k ? 1.0f : -1.0f; for (int i = 0; i < 3; i++) p[i] = c[i] + sgn * (R + 1.0f) * vz[i]; }
                    else { float d[3] = { D(rng), D(rng), D(rng) }; float l = std::sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2]); if (l < 1e-3f) continue;
                           float rr = (k & 1) ? R : R * (D(rng) + 1.0f) * 0.5f; for (int i = 0; i < 3; i++) p[i] = c[i] + d[i] / l * rr; }
                    double z = (double)V[2] * p[0] + (double)V[6] * p[1] + (double)V[10] * p[2] + V[14];
                    double w = (double)P[11] * z + P[15];
                    if (w <= 0) continue;
                    double d = ((double)P[10] * z + P[14]) / w * 0.5 + 0.5;
                    if (d < 0.0 || d > 1.0) continue;   // not in the depth buffer's range
                    lo = std::min(lo, d); hi = std::max(hi, d);   // tightness: the poles of the drawn sphere
                    if (k < 2) continue;
                    pts++;
                    if (ok && (d < zmin || d > zmax)) outside++;   // exactness: points the light reaches
                }
                if (!ok) { none++; continue; }
                if (hi >= lo && ((lo - zmin) > 2e-3 * (zmax - zmin) + 1e-5 || (zmax - hi) > 2e-3 * (zmax - zmin) + 1e-5)) loose++;
            }
        }
        bool ok = outside == 0 && cases > 0 && loose < cases / 50;
        printf("sphere depth range: %ld spheres (%ld left without bounds), %ld points in range, %ld outside the bounds, %ld loose  %s\n",
               cases, none, pts, outside, loose, ok ? "OK" : "FAIL");
        fails += !ok;
    }
    // 7. anim_mode=1 machinery without the engine: std::function move (small target in place, large on the heap),
    //    shared_ptr release, and a batch of fake pose steps (each sets N bone matrices through hk_setxf, as the engine's
    //    RenderNode::set_transform would be reached) run on the workers: the replayed calls must equal a stock run's
    //    calls one for one (same nodes, same matrices, same order), over many frames and batch sizes
    {
        // fake _Func_impl: vtable [0] copy, [1] move, [2] call, [3] type, [4] delete_this(dealloc)
        static int moves, dels, frees;
        struct FakeImpl { void** vt; int64_t payload; };
        static void* vt[6];
        vt[0] = (void*)+[](void* self, void* where) -> void* { FakeImpl* d = where ? (FakeImpl*)where : new FakeImpl; *d = *(FakeImpl*)self; return d; };
        vt[1] = (void*)+[](void* self, void* where) -> void* { moves++; FakeImpl* d = (FakeImpl*)where; *d = *(FakeImpl*)self; return d; };
        vt[4] = (void*)+[](void* self, bool dealloc) { dels++; if (dealloc) { frees++; delete (FakeImpl*)self; } };
        int64_t src[8] = {}, dst[8] = {};
        FakeImpl* inPlace = (FakeImpl*)src; inPlace->vt = vt; inPlace->payload = 42; src[7] = (int64_t)inPlace;
        cperf::fn_move(dst, src);
        bool okSmall = moves == 1 && dels == 1 && dst[7] == (int64_t)dst && ((FakeImpl*)dst)->payload == 42 && src[7] == 0;
        FakeImpl* big = new FakeImpl{ vt, 7 }; int64_t src2[8] = {}, dst2[8] = {}; src2[7] = (int64_t)big;
        cperf::fn_move(dst2, src2);
        bool okBig = moves == 1 && dels == 1 && dst2[7] == (int64_t)big && src2[7] == 0;
        delete big;
        // shared_ptr control block: uses +8, weaks +0xC, vtable [0] destroy, [1] delete_this
        static int destroyed, deleted;
        static void* cbvt[2];
        cbvt[0] = (void*)+[](void*) { destroyed++; };
        cbvt[1] = (void*)+[](void*) { deleted++; };
        alignas(8) uint8_t cb[16] = {}; *(void***)cb = cbvt; *(LONG*)(cb + 8) = 2; *(LONG*)(cb + 0xC) = 1;
        cperf::sp_release(cb); bool okRel1 = destroyed == 0 && *(LONG*)(cb + 8) == 1;
        cperf::sp_release(cb); bool okRel2 = destroyed == 1 && deleted == 1;
        // batch vs stock
        struct FakeCtrl { int id, bones; };
        static std::vector<std::pair<void*, std::vector<float>>> applied;
        cperf::g_setXfOrig = [](void* self, const float* m) { applied.emplace_back(self, std::vector<float>(m, m + 16)); };
        cperf::g_poseOrig = [](uint8_t* ctrl, int64_t* fn) {
            FakeCtrl* c = (FakeCtrl*)ctrl;
            for (int b = 0; b < c->bones; b++) {          // some work, then the bone's matrix, like MoveNodes + set_transform
                float m[16]; double acc = c->id * 0.37 + b;
                for (int k = 0; k < 200; k++) acc = std::sin(acc) * 1.0001 + 0.1;
                for (int k = 0; k < 16; k++) m[k] = (float)(acc + k * 0.5 + c->id);
                cperf::hk_setxf((void*)(intptr_t)(c->id * 1000 + b + 1), m);
            }
            if (fn && fn[7]) { void** v = *(void***)fn[7]; ((void (*)(void*, bool))v[4])((void*)fn[7], (void*)fn[7] != (void*)fn); fn[7] = 0; }
        };
        cperf::am_start_workers();
        std::vector<FakeCtrl> ctrls(300);
        for (int i = 0; i < 300; i++) ctrls[i] = { i, 5 + i % 37 };
        bool same = true; long calls = 0;
        std::mt19937 r2(7);
        for (int frame = 0; frame < 200 && same; frame++) {
            int n = (int)(r2() % 300);                     // 0..299 poses this frame (inline below 8, workers above)
            applied.clear();
            for (int i = 0; i < n; i++) cperf::g_poseOrig((uint8_t*)&ctrls[i], nullptr);
            auto stock = applied;
            applied.clear();
            for (int i = 0; i < n; i++) {
                if (cperf::g_amN == (int)cperf::g_amJobs.size()) cperf::g_amJobs.emplace_back(new cperf::AmJob());
                cperf::AmJob& j = *cperf::g_amJobs[cperf::g_amN++];
                j.ctrl = (uint8_t*)&ctrls[i]; j.seen = nullptr; j.failed = 0; j.verify = false;
                int64_t f[8] = {}; FakeImpl* fi = (FakeImpl*)f; fi->vt = vt; fi->payload = i; f[7] = (int64_t)fi;
                cperf::fn_move(j.fn, f);
            }
            cperf::am_flush();
            same = applied == stock;
            calls += (long)stock.size();
        }
        bool ok = okSmall && okBig && okRel1 && okRel2 && same && cperf::g_amWorkers == 4 && cperf::g_amSt.batches > 0;
        printf("anim_mode: fn move small %s, heap %s; shared_ptr release %s; %d workers, %lld batches + %lld inline poses, %ld set_transform calls replayed "
               "%s the stock order  %s\n", okSmall ? "ok" : "BAD", okBig ? "ok" : "BAD", okRel1 && okRel2 ? "ok" : "BAD", cperf::g_amWorkers,
               (long long)cperf::g_amSt.batches, (long long)cperf::g_amSt.inlineJobs, calls, same ? "identical to" : "DIFFERENT from", ok ? "OK" : "FAIL");
        fails += !ok;
    }
    // 8. light_water_skip: the forward light loop with fake lights, captures and suffix strings (MSVC std::string: SSO
    //    buffer or heap pointer at +0, size +0x10, capacity +0x18). The loop hook resets the "directional seen" state, the
    //    forward callback hook drops only the drawGeometry call of point lights with ambient 0 after a full-screen
    //    directional light in a "WATER" loop; every callback still runs (scissor set / reset).
    {
        struct FakeStr { union { char buf[16]; const char* ptr; }; uint64_t size, cap; };
        auto sso = [](const char* s) { FakeStr f{}; size_t n = strlen(s); memcpy(f.buf, s, n); f.size = n; f.cap = 15; return f; };
        static const char kHeapWater[] = "WATER";
        FakeStr water = sso("WATER"), portrait = sso("PORTRAIT"), longer{}, heapWater{};
        longer.ptr = "WATER_AND_MORE_SUFFIX"; longer.size = strlen(longer.ptr); longer.cap = 31;
        heapWater.ptr = kHeapWater; heapWater.size = 5; heapWater.cap = 31;
        struct L { std::vector<uint8_t> b; float r[4]; };
        auto light = [](bool dir, float a0, float a1, float a2, float x, float y, float w, float h) {
            L l; l.b.assign(0xA00, 0); l.b[0x984] = dir ? 1 : 0;
            float a[3] = { a0, a1, a2 }; memcpy(&l.b[0x994], a, sizeof(a)); l.r[0] = x; l.r[1] = y; l.r[2] = w; l.r[3] = h; return l;
        };
        static int draws, callbacks;
        static std::vector<L>* cur;
        struct FakeImpl { void* vt; };
        static FakeImpl impl;
        static uint8_t vtStore[16];
        cperf::g_eng = vtStore - cperf::kRvaForwardLambdaVt;
        impl.vt = vtStore;
        cperf::g_drawGeoOrig = [](void*, uint64_t, void*, float, float, int64_t, uint64_t, uint64_t) { draws++; };
        cperf::g_lightFwdOrig = [](void*, uint8_t*, float, float, float, float) {   // the engine's callback: scissor, then drawGeometry
            callbacks++; cperf::hk_draw_geo(nullptr, 0, nullptr, 0.0f, 1.0f, 0, 0, 0);
        };
        static void* cap[3];
        cperf::g_lightLoopOrig = [](void*, uint64_t, uint64_t, int64_t*) {
            for (L& l : *cur) cperf::hk_light_fwd(cap, l.b.data(), l.r[0], l.r[1], l.r[2], l.r[3]);
        };
        auto run = [&](FakeStr* suffix, std::vector<L> ls, bool on, int& d, int& c) {
            cap[2] = suffix; cur = &ls; cperf::g_lwOn = on; draws = callbacks = 0;
            int64_t fn[8] = {}; fn[7] = (int64_t)&impl;
            cperf::hk_light_loop(nullptr, 0, 1, fn);
            d = draws; c = callbacks;
        };
        auto D = [&](float a = 0.0f) { return light(true, a, a, a, 0.0f, 0.0f, 1.0f, 1.0f); };
        auto P = [&](float a0 = 0.0f, float a1 = 0.0f, float a2 = 0.0f) { return light(false, a0, a1, a2, 0.3f, 0.4f, 0.05f, 0.06f); };
        struct Case { const char* name; FakeStr* s; std::vector<L> ls; bool on; int draws; };
        Case cases[] = {
            { "water: sun, 3 dark points, 1 point with ambient", &water, { D(0.5f), P(), P(), P(), P(0.1f) }, true, 2 },
            { "water: -0 ambient counts as 0", &water, { D(0.5f), P(-0.0f, 0.0f, -0.0f) }, true, 1 },
            { "water: switch off", &water, { D(0.5f), P(), P() }, false, 3 },
            { "water: points before the sun are drawn", &water, { P(), P(), D(0.5f), P() }, true, 3 },
            { "water: sun not full screen -> nothing skipped", &water, { light(true, 0.5f, 0.5f, 0.5f, 0.0f, 0.0f, 0.5f, 1.0f), P(), P() }, true, 3 },
            { "water: next loop starts without the sun seen", &water, { P(), P() }, true, 2 },
            { "water: heap string", &heapWater, { D(0.5f), P(), P() }, true, 1 },
            { "portrait loop untouched", &portrait, { D(0.5f), P(), P() }, true, 3 },
            { "longer suffix untouched", &longer, { D(0.5f), P(), P() }, true, 3 },
            { "back to water (suffix re-read)", &water, { D(0.0f), P(), P(), P() }, true, 1 },
        };
        bool ok = true;
        for (Case& k : cases) {
            int d = 0, c = 0;
            run(k.s, k.ls, k.on, d, c);
            bool good = d == k.draws && c == (int)k.ls.size() && !cperf::g_lwDropDraw;
            if (!good) printf("  light_water_skip case '%s': %d draws (want %d), %d callbacks (want %zu)\n", k.name, d, k.draws, c, k.ls.size());
            ok &= good;
        }
        printf("light_water_skip: %zu loop cases (suffix SSO / heap / other, directional first or not, ambient 0 / -0 / set, switch off)  %s\n",
               sizeof(cases) / sizeof(cases[0]), ok ? "OK" : "FAIL");
        fails += !ok;
    }
    printf(fails ? "SOME CHECKS FAILED\n" : "ALL OK\n");
    return fails ? 1 : 0;
}

// gfx_transform_test.cpp - offline check of gfx.h's pipeline text rewrite on the real stock pipeline file.
//   gfx_transform_test.exe <forward_postprocess.pipeline.xml> [outDir]
// For several option sets: the rewrite must apply (log says so), keep the XML balanced, scale exactly the 8 render
// targets, retarget FSAA/Composite, add the stage, and leave the text byte-identical when everything is off.
// Build: cl /nologo /std:c++17 /EHsc /O2 gfx_transform_test.cpp opengl32.lib winmm.lib user32.lib gdi32.lib
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstdarg>
#include <string>
#include <vector>
#include <algorithm>
#include <fstream>
#include <sstream>

// --- stubs for what gfx.h uses from stonehearth_expanded.cpp
static std::string g_logText;
static void logf(const char* fmt, ...) { char b[1024]; va_list ap; va_start(ap, fmt); vsnprintf(b, sizeof(b), fmt, ap); va_end(ap); g_logText += b; g_logText += "\n"; }
struct Features { int gfxScale = -999, gfxFps = -999, gfxVsync = -999, gfxParticles = -999, gfxAo = -999; bool gfxDiag = false, clientProbe = false, gfxSeamFill = false, gfxLightOnce = false; };
static Features g_feat;
struct EngString { union { char buf[16]; char* ptr; } u; size_t size; size_t cap; };
static inline const char* es_data(const EngString* s) { return s->cap > 15 ? s->u.ptr : s->u.buf; }
static inline std::string es_copy(const EngString* s) { return std::string(es_data(s), s->size); }
static wchar_t g_runDir[MAX_PATH] = L".";
static LARGE_INTEGER g_qpf;
static volatile DWORD g_renderTid;
static double ms_since_start() { return 0; }
static FILE* open_run_file(const wchar_t*, const wchar_t*) { return nullptr; }
static bool patch_iat(HMODULE, const char*, const char*, void*, void**) { return false; }
struct Site { uint32_t rva; uint8_t expect[16]; uint8_t stolen; const char* name; };
static void* install_hook(uint8_t*, const uint8_t*, size_t, void*, const char*, void** = nullptr) { return nullptr; }
namespace brand { static const char kGfx[] = "/stonehearth/ui/stonehearth_expanded_hook/gfx"; static void (*g_gfxCmd)(const char*, size_t, char*, size_t); }
#include "../hook/gfx.h"

static int count(const std::string& s, const std::string& sub) { int n = 0; for (size_t p = s.find(sub); p != std::string::npos; p = s.find(sub, p + 1)) n++; return n; }

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: gfx_transform_test <pipeline.xml> [outDir]\n"); return 1; }
    std::ifstream f(argv[1], std::ios::binary); std::stringstream ss; ss << f.rdbuf(); std::string in = ss.str();
    std::string outDir = argc > 2 ? argv[2] : "";
    struct Case { const char* name; gfx::Opt o; } cases[] = {
        // Opt = { scale, fps, vsync, particles, ao }  (global illumination: removed 2026-11-20, branch archive/gi)
        { "off", { 100, 0, -1, 0, 0 } }, { "up75", { 75, 0, -1, 0, 0 } }, { "up50", { 50, 0, -1, 0, 0 } }, { "up90", { 90, 0, -1, 0, 0 } },
        { "all50", { 50, 60, 1, 3, 1 } }, { "particles_only", { 100, 0, -1, 2, 0 } }, { "limit_only", { 100, 60, 1, 0, 0 } },
        { "ao", { 100, 0, -1, 0, 1 } }, { "ao_up75", { 75, 0, -1, 0, 2 } }, { "ao_strong", { 100, 0, -1, 0, 3 } } };
    int fails = 0;
    for (auto& c : cases) {
        g_logText.clear();
        std::string x = gfx::is_identity(c.o, gfx::PIPE_HQ) ? in : gfx::transform(in, c.o);
        bool up = gfx::chain_wanted(c.o);
        std::vector<std::string> errs;
        if (count(x, "<Stage") != count(x, "</Stage>")) errs.push_back("Stage tags unbalanced");
        if (count(x, "<Pipeline") != 1 || count(x, "</Pipeline>") != 1) errs.push_back("Pipeline tag");
        if (count(x, "<") != count(x, ">")) errs.push_back("< > unbalanced");
        if (g_logText.find("NOT applied") != std::string::npos) errs.push_back("not applied: " + g_logText);
        char sc[16]; snprintf(sc, sizeof(sc), "scale=\"%.3f\"", c.o.scale / 100.0);
        int nScaled = count(x, sc);
        int wantScaled = 8 + 1 /* ShExpAA */;
        if (c.o.scale < 100 && nScaled != wantScaled) errs.push_back("scaled targets " + std::to_string(nScaled) + " want " + std::to_string(wantScaled));
        if (up && count(x, "target=\"ShExpAA\"") < 2) errs.push_back("FSAA/Composite not retargeted");
        if (up && count(x, "<Stage id=\"ShExpUpscale\">") != 1) errs.push_back("no upscale stage");
        if (!up && count(x, "ShExp") != 0) errs.push_back("unexpected ShExp text");
        if (count(x, "SHEXP_") != (up ? 1 : 0) + (c.o.ao ? 2 : 0)) errs.push_back("unexpected number of our material contexts");
        if (count(x, "<SetUniform") != (c.o.ao ? 1 : 0)) errs.push_back("unexpected number of SetUniform");
        if (count(x, "ShExpGI") != 0 || count(x, "SHEXP_GI") != 0) errs.push_back("GI text (GI was removed)");
        if (gfx::is_identity(c.o, gfx::PIPE_HQ) && x != in) errs.push_back("off text differs");
        // enhanced AO: both DrawQuads of "Collect SSAO" use our contexts, nothing outside that stage changes
        size_t si, ei, sx, ex;
        bool stIn = gfx::find_stage(in, "Collect SSAO", si, ei), stX = gfx::find_stage(x, "Collect SSAO", sx, ex);
        if (!stIn || !stX) errs.push_back("Collect SSAO stage missing");
        else if (c.o.ao) {
            std::string st = x.substr(sx, ex - sx);
            if (count(st, "context=\"SHEXP_SSAO\"") != 1 || count(st, "context=\"SHEXP_AO_APPLY\"") != 1) errs.push_back("AO contexts not in Collect SSAO");
            if (count(x, "context=\"SSAO\"") != 0 || count(st, "context=\"BLUR_SUB\"") != 0) errs.push_back("stock SSAO draws left in");
            std::string want = "uniform=\"shexpAo\" a=\"" + std::to_string(gfx::kAoSteps[c.o.ao].samples) + "\"";
            if (count(st, want) != 1) errs.push_back("AO step uniform missing: " + want);
            if (st.find("<SetUniform") > st.find("<DrawQuad")) errs.push_back("AO step uniform after the first draw");
            if (!up && (x.compare(0, sx, in, 0, si) != 0 || x.compare(ex, std::string::npos, in, ei, std::string::npos) != 0))
                errs.push_back("AO changed text outside Collect SSAO");
        } else if (in.substr(si, ei - si) != x.substr(sx, ex - sx)) errs.push_back("Collect SSAO changed with AO off");
        if (up) {   // every render target the chain switches to or reads must be declared
            for (const char* rt : { "ShExpAA" })
                if (x.find(std::string("\"") + rt + "\"") != std::string::npos && x.find(std::string("id=\"") + rt + "\"") == std::string::npos)
                    errs.push_back(std::string("undeclared target ") + rt);
            if (count(x, "<SwitchTarget target=\"\" />") < 1) errs.push_back("chain never reaches the window");
        }
        printf("%-10s %6zu -> %6zu bytes  %s\n", c.name, in.size(), x.size(), errs.empty() ? "OK" : "FAIL");
        for (auto& e : errs) printf("    %s\n", e.c_str());
        fails += !errs.empty();
        if (!outDir.empty()) { std::ofstream o(outDir + "\\" + c.name + ".pipeline.xml", std::ios::binary); o << x; }
    }
    // low-quality (forward) pipeline: <dir of the first file>\forward.pipeline.xml
    std::string lqPath = std::string(argv[1]); lqPath = lqPath.substr(0, lqPath.find_last_of("\\/") + 1) + "forward.pipeline.xml";
    std::ifstream lf(lqPath, std::ios::binary);
    if (lf) {
        std::stringstream ls; ls << lf.rdbuf(); std::string lin = ls.str();
        for (auto& c : cases) {
            g_logText.clear();
            bool id = gfx::is_identity(c.o, gfx::PIPE_LQ);
            std::string x = id ? lin : gfx::transform(lin, c.o, gfx::PIPE_LQ);
            std::vector<std::string> errs;
            if (count(x, "<Stage") != count(x, "</Stage>")) errs.push_back("Stage tags unbalanced");
            if (count(x, "<") != count(x, ">")) errs.push_back("< > unbalanced");
            if (g_logText.find("NOT applied") != std::string::npos) errs.push_back("not applied: " + g_logText);
            if (!id && count(x, "target=\"ShExpFwd\"") != 2) errs.push_back("Init/Starfield not retargeted");
            if (!id && x.find("<Stage id=\"ShExpUpscale\">") > x.find("<Stage id=\"AlwaysOnTop\">")) errs.push_back("upscale stage not before AlwaysOnTop");
            if (id && x != lin) errs.push_back("off text differs");
            printf("LQ %-7s %6zu -> %6zu bytes  %s\n", c.name, lin.size(), x.size(), errs.empty() ? "OK" : "FAIL");
            for (auto& e : errs) printf("    %s\n", e.c_str());
            fails += !errs.empty();
            if (!outDir.empty()) { std::ofstream o(outDir + "\\lq_" + c.name + ".pipeline.xml", std::ios::binary); o << x; }
        }
        // gfx_seam_fill (fallback renderer white dots, play-test note 9): the 3D part into ShExpFwd, a ShExpSeamFill
        // stage before AlwaysOnTop reading its colour + depth (bufIndex 32); to the window at 100 %, to ShExpSeam (then
        // the upscale reads it) below 100 %. The high-quality pipeline does not change.
        g_feat.gfxSeamFill = true;
        for (int sc : { 100, 75 }) {
            g_logText.clear();
            gfx::Opt o; o.scale = sc;
            bool id = gfx::is_identity(o, gfx::PIPE_LQ);
            std::string x = id ? lin : gfx::transform(lin, o, gfx::PIPE_LQ);
            std::vector<std::string> errs;
            if (id) errs.push_back("seam fill on, but the low-quality pipeline counts as unchanged");
            if (count(x, "<Stage") != count(x, "</Stage>") || count(x, "<") != count(x, ">")) errs.push_back("tags unbalanced");
            if (g_logText.find("NOT applied") != std::string::npos || g_logText.find("seam fill on") == std::string::npos) errs.push_back("log: " + g_logText);
            if (count(x, "target=\"ShExpFwd\"") != 2) errs.push_back("Init/Starfield not retargeted");
            size_t sf = x.find("<Stage id=\"ShExpSeamFill\">"), aot = x.find("<Stage id=\"AlwaysOnTop\">");
            if (count(x, "<Stage id=\"ShExpSeamFill\">") != 1 || !(sf < aot)) errs.push_back("seam fill stage missing or after AlwaysOnTop");
            std::string st = sf == std::string::npos ? "" : x.substr(sf, x.find("</Stage>", sf) - sf);
            if (count(st, "sampler=\"depthTex\" sourceRT=\"ShExpFwd\" bufIndex=\"32\"") != 1 || count(st, "sampler=\"srcTex\" sourceRT=\"ShExpFwd\" bufIndex=\"0\"") != 1 ||
                count(st, "context=\"SHEXP_SEAMFILL\"") != 1) errs.push_back("seam fill stage content");
            char fwd[96]; snprintf(fwd, sizeof(fwd), "id=\"ShExpFwd\" numColBufs=\"1\" depthBuf=\"true\" format=\"RGBA8\" scale=\"%.3f\"", sc / 100.0);
            if (count(x, fwd) != 1) errs.push_back(std::string("target missing: ") + fwd);
            if (sc == 100) {
                if (count(st, "<SwitchTarget target=\"\" />") != 1 || count(x, "ShExpUpscale") != 0 || count(x, "ShExpSeam\"") != 0) errs.push_back("100 %: not straight to the window");
            } else {
                size_t up = x.find("<Stage id=\"ShExpUpscale\">");
                if (count(st, "<SwitchTarget target=\"ShExpSeam\" />") != 1 || count(x, "id=\"ShExpSeam\"") != 1 || !(sf < up && up < aot) ||
                    count(x, "sampler=\"srcTex\" sourceRT=\"ShExpSeam\"") != 1) errs.push_back("75 %: seam fill -> ShExpSeam -> upscale chain");
            }
            printf("LQ seam%-3d %6zu -> %6zu bytes  %s\n", sc, lin.size(), x.size(), errs.empty() ? "OK" : "FAIL");
            for (auto& e : errs) printf("    %s\n", e.c_str());
            fails += !errs.empty();
            if (!outDir.empty()) { std::ofstream f2(outDir + "\\lq_seam" + std::to_string(sc) + ".pipeline.xml", std::ios::binary); f2 << x; }
        }
        { gfx::Opt o; bool hqSame = gfx::is_identity(o, gfx::PIPE_HQ);
          printf("%-62s %s\n", "seam fill on: high-quality pipeline still unchanged", hqSame ? "OK" : "FAIL"); fails += !hqSame; }
        g_feat.gfxSeamFill = false;
        { gfx::Opt o; bool lqId = gfx::is_identity(o, gfx::PIPE_LQ);
          printf("%-62s %s\n", "seam fill off: low-quality pipeline unchanged at 100 %", lqId ? "OK" : "FAIL"); fails += !lqId; }
    } else printf("(no %s: low-quality pipeline not tested)\n", lqPath.c_str());

    // settings: the UI's startup sync vs explicit commands, SHEXP_NO_USER_SETTINGS, VSync only once confirmed
    auto check = [&](const char* what, bool ok) { printf("%-62s %s\n", what, ok ? "OK" : "FAIL"); fails += !ok; };
    auto cmd = [](const char* tail) { std::string p = std::string(brand::kGfx) + tail; char r[16] = {}; gfx::ui_cmd(p.c_str(), p.size(), r, sizeof(r)); };
    gfx::g_noUser = false; gfx::g_opt = gfx::Opt();
    cmd("/sync_s75_f60_v1_p2");
    check("normal start: the UI's saved values apply", gfx::g_opt.scale == 75 && gfx::g_opt.fps == 60 && gfx::g_opt.vsync == 1 && gfx::g_opt.particles == 2);
    gfx::g_noUser = true; gfx::g_opt = gfx::Opt();
    cmd("/sync_s75_f60_v1_p2");
    check("SHEXP_NO_USER_SETTINGS=1: the UI's startup copy is ignored", gfx::g_opt.eq(gfx::Opt()));
    cmd("/s50_f0_v-1_p0");
    check("SHEXP_NO_USER_SETTINGS=1: explicit commands (test scripts) apply", gfx::g_opt.scale == 50 && gfx::g_opt.vsync == -1);
    cmd("");
    check("availability ping changes nothing", gfx::g_opt.scale == 50);
    gfx::g_opt = gfx::Opt();
    cmd("/sync_s100_f0_v-1_p0_a1");
    check("SHEXP_NO_USER_SETTINGS=1: saved enhanced AO ignored (stock SSAO)", gfx::g_opt.ao == 0);
    cmd("/s100_f0_v-1_p0_a1");
    check("explicit command turns enhanced AO on", gfx::g_opt.ao == 1);
    cmd("/a7");
    check("AO step clamped to the strongest (3)", gfx::g_opt.ao == 3);
    { gfx::Opt before = gfx::g_opt;                       // global illumination was removed: an old "g" value is ignored
      cmd("/s100_f0_v-1_p0_a3_g2");
      check("removed GI key in a command is ignored (the rest applies)", gfx::g_opt.eq(before) && gfx::g_opt.ao == 3); }
    { char r[16] = {}; std::string p = brand::kGfx; gfx::ui_cmd(p.c_str(), p.size(), r, sizeof(r));
      check("availability reply: anim flag + Enhanced AO step, no GI", std::string(r) == "anim=0_a" + std::to_string(gfx::kAoOn)); }
    { gfx::Opt o; g_feat.gfxAo = 1; gfx::apply_overrides(o); g_feat.gfxAo = -999;
      check("gfx_ao=1 override (benchmarks may ask for it)", o.ao == 1); }
    { gfx::Opt a, b; a.ao = 1;
      check("AO alone: high-quality pipeline rebuilt, low-quality one not",
            !gfx::same_pipe(a, b, gfx::PIPE_HQ) && gfx::same_pipe(a, b, gfx::PIPE_LQ) && gfx::is_identity(a, gfx::PIPE_LQ)); }
    gfx::g_noUser = false;
    char tmp[MAX_PATH]; GetTempPathA(MAX_PATH, tmp);
    std::string sp = std::string(tmp) + "gfx_test_user_settings.json";
    gfx::g_settingsPath = std::wstring(sp.begin(), sp.end());
    auto readWith = [&](const char* json) { { std::ofstream o(sp, std::ios::binary); o << json; } gfx::Opt o; bool r = gfx::read_settings(o, false); return std::make_pair(r, o); };
    auto r1 = readWith("{ \"renderer\" : { \"enable_vsync\" : false }, \"stonehearth_expanded_gfx\" : { \"render_scale\" : 90, \"fps_limit\" : 0, \"particles\" : 0 } }");
    check("file: stock VSync box (unticked), never confirmed -> not touched", r1.first && r1.second.scale == 90 && r1.second.vsync == -1);
    auto r2 = readWith("{ \"renderer\" : { \"enable_vsync\" : false }, \"stonehearth_expanded_gfx\" : { \"render_scale\" : 100, \"vsync_managed\" : 2 } }");
    check("file: box changed in the settings screen (2) -> box applied (off)", r2.first && r2.second.vsync == 0);
    auto r2b = readWith("{ \"renderer\" : { \"enable_vsync\" : false }, \"stonehearth_expanded_gfx\" : { \"render_scale\" : 100, \"vsync_managed\" : 1 } }");
    check("file: an older build's vsync_managed 1 (any OK) -> VSync left to the driver", r2b.first && r2b.second.vsync == -1);
    auto r2c = readWith("{ \"renderer\" : { \"enable_vsync\" : true }, \"stonehearth_expanded_gfx\" : { \"vsync_managed\" : true } }");
    check("file: vsync_managed true (= 1) -> VSync left to the driver", r2c.first && r2c.second.vsync == -1);
    auto r3 = readWith("{ \"renderer\" : { \"enable_vsync\" : true } }");
    check("file without our block: defaults, VSync not touched", r3.first && r3.second.eq(gfx::Opt()));
    auto r4 = readWith("{ \"stonehearth_expanded_gfx\" : { \"render_scale\" : 100, \"ao_quality\" : 1 } }");
    check("file: an older AO step saved -> Enhanced (kAoOn)", r4.first && r4.second.ao == gfx::kAoOn && r4.second.scale == 100);
    auto r4b = readWith("{ \"stonehearth_expanded_gfx\" : { \"ao_quality\" : 3 } }");
    check("file: AO 3 saved -> Enhanced (kAoOn)", r4b.first && r4b.second.ao == gfx::kAoOn);
    auto r5 = readWith("{ \"stonehearth_expanded_gfx\" : { \"gi_quality\" : 3 } }");
    check("file: a saved gi_quality is ignored (GI removed)", r5.first && r5.second.eq(gfx::Opt()));
    // Animation: CPU multi-threaded by default (user 2026-11-22), a saved CPU (0) kept
    check("Animation default: CPU multi-threaded (Opt().anim == 1)", gfx::Opt().anim == 1);
    auto r6 = readWith("{ \"stonehearth_expanded_gfx\" : { \"render_scale\" : 100, \"particles\" : 1 } }");
    check("file: our block without anim_mode -> multi-threaded", r6.first && r6.second.anim == 1);
    auto r7 = readWith("{ \"stonehearth_expanded_gfx\" : { \"render_scale\" : 100, \"anim_mode\" : 0 } }");
    check("file: a saved anim_mode 0 keeps CPU", r7.first && r7.second.anim == 0);
    DeleteFileA(sp.c_str());

    // gfx_light_once: the state resource check and the arm / disarm logic on a fake ShaderStateResource
    // (+0x8 type, +0x10 name, +0x60 loaded, +0x74 StencilOp, +0x78 StencilFunc, +0x7C StencilRef)
    {
        struct FakeRes { alignas(8) uint8_t b[0xA0]; };
        auto mk = [](FakeRes& r, int type, const char* name) {
            memset(r.b, 0, sizeof(r.b));
            *(int32_t*)(r.b + 8) = type;
            EngString* s = (EngString*)(r.b + 0x10);
            s->u.ptr = (char*)name; s->size = strlen(name); s->cap = s->size;    // all test names are > 15 chars (heap form)
            r.b[0x60] = 1;
        };
        auto fields = [](FakeRes& r) { const int32_t* f = (const int32_t*)(r.b + 0x74); return std::to_string(f[0]) + "/" + std::to_string(f[1]) + "/" + std::to_string(f[2]); };
        FakeRes a, wrongType, other, prefixed;
        mk(a, 13, "states/voxel/add_once.state"); mk(wrongType, 7, "states/voxel/add_once.state");
        mk(other, 13, "states/voxel/add.state"); mk(prefixed, 13, "/stonehearth/data/horde/states/voxel/add_once.state");
        check("light_once: finds add_once.state (type 13, name; also with a path in front)",
              gfx::is_lo_state(&a) && gfx::is_lo_state(&prefixed) && !gfx::is_lo_state(&wrongType) && !gfx::is_lo_state(&other) && !gfx::is_lo_state(nullptr));
        g_feat.gfxLightOnce = true; gfx::g_loHooked = true; gfx::g_loScanned = 1;   // (no resource map here)
        gfx::g_loRes = nullptr;
        check("light_once: nothing loaded -> stock", !gfx::light_once_arm());
        gfx::g_loRes = &a;
        bool on1 = gfx::light_once_arm(); std::string f1 = fields(a);
        bool on2 = gfx::light_once_arm(); std::string f2 = fields(a);
        check("light_once: arms the loaded state once (Keep_Keep_Inc 3 / Equal 1 / ref 0), stays armed", on1 && on2 && f1 == "3/1/0" && f2 == "3/1/0");
        gfx::g_loWant = 0;
        bool off1 = gfx::light_once_arm(); std::string f3 = fields(a);
        gfx::g_loWant = 1;
        bool on3 = gfx::light_once_arm(); std::string f4 = fields(a);
        gfx::g_loWant = -1;
        check("light_once: test request off -> stock values back, on -> armed again", !off1 && f3 == "0/0/0" && on3 && f4 == "3/1/0");
        int32_t* fa = (int32_t*)(a.b + 0x74); fa[0] = fa[1] = fa[2] = 0; a.b[0x60] = 0;
        check("light_once: unloaded resource -> stock, untouched", !gfx::light_once_arm() && fields(a) == "0/0/0");
        a.b[0x60] = 1; fa[0] = 5;
        check("light_once: unexpected stencil values -> refused, untouched", !gfx::light_once_arm() && fields(a) == "5/0/0");
        fa[0] = 0; g_feat.gfxLightOnce = false;
        check("light_once: switch off -> stock, untouched", !gfx::light_once_arm() && fields(a) == "0/0/0");
        g_feat.gfxLightOnce = true;
        gfx::g_origStateDtor = [](void*, uint32_t) {};
        gfx::g_origStateLoad = [](void*, const char*, int) -> uint8_t { return 1; };
        gfx::hk_state_dtor(&other, 1);
        bool keptOnOtherDtor = gfx::g_loRes == &a;
        gfx::hk_state_dtor(&a, 1);
        check("light_once: dtor of another resource keeps it, its own dtor forgets it", keptOnOtherDtor && gfx::g_loRes == nullptr && !gfx::light_once_arm());
        gfx::hk_state_load(&other, "x", 1); bool notOther = gfx::g_loRes == nullptr;
        gfx::hk_state_load(&prefixed, "x", 1);
        check("light_once: load hook records only add_once.state", notOther && gfx::g_loRes == &prefixed);
        gfx::g_loRes = nullptr; gfx::g_loHooked = false; g_feat.gfxLightOnce = false;
    }

    // our shaders compiled? (pre-beta review item 9) shader_missing_programs on a fake ShaderResource: vtable slot 4 =
    // load (directly or through an E9 thunk), +0x68 / +0x70 combinations of 0x130 bytes (+0 = GL program), +0x88 compiled
    {
        static uint8_t fakeLoad[16], otherFn[16], thunk[16];
        memset(fakeLoad, 0xC3, sizeof(fakeLoad)); memset(otherFn, 0xC3, sizeof(otherFn));
        thunk[0] = 0xE9; *(int32_t*)(thunk + 1) = (int32_t)(fakeLoad - (thunk + 5));
        uint8_t* engWas = gfx::g_eng;
        gfx::g_eng = fakeLoad - gfx::kRvaShaderLoad;         // (only compared, never read through)
        void* vtShader[12] = {}; vtShader[4] = fakeLoad;
        void* vtThunk[12] = {}; vtThunk[4] = thunk;
        void* vtOther[12] = {}; vtOther[4] = otherFn;
        alignas(8) static uint8_t combs[3][0x130];
        memset(combs, 0, sizeof(combs));
        alignas(8) uint8_t res[0xD8] = {};
        auto setup = [&](void** vt, int n, bool compiled) {
            *(void***)res = vt; res[0x88] = compiled ? 1 : 0;
            *(uint8_t**)(res + 0x68) = combs[0]; *(uint8_t**)(res + 0x70) = combs[0] + n * 0x130;
        };
        *(uint32_t*)combs[0] = 7; *(uint32_t*)combs[1] = 9; *(uint32_t*)combs[2] = 11;
        setup(vtShader, 3, true);
        check("shader check: 3 combinations with programs -> 0 missing", gfx::shader_missing_programs(res) == 0);
        *(uint32_t*)combs[1] = 0;
        check("shader check: one program 0 (compile failed) -> 1 missing", gfx::shader_missing_programs(res) == 1);
        setup(vtThunk, 3, true);
        check("shader check: load() behind an E9 thunk is recognised", gfx::shader_missing_programs(res) == 1);
        setup(vtShader, 3, false);
        check("shader check: not compiled yet -> not judged", gfx::shader_missing_programs(res) == -1);
        setup(vtOther, 3, true);
        check("shader check: another resource class -> not judged", gfx::shader_missing_programs(res) == -1);
        setup(vtShader, 3, true); *(uint8_t**)(res + 0x70) = combs[0] + 0x100;
        check("shader check: odd combination vector -> not judged", gfx::shader_missing_programs(res) == -1);
        setup(vtShader, 0, true);
        check("shader check: no combinations -> 0 missing", gfx::shader_missing_programs(res) == 0);
        check("shader check: null -> not judged", gfx::shader_missing_programs(nullptr) == -1);
        gfx::g_eng = engWas;
    }

    printf(fails ? "FAILED\n" : "ALL OK\n");
    return fails;
}

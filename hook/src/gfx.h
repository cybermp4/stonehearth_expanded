// gfx.h - graphics options; every option is at its stock value by default (user decisions 2026-11-18: options off;
// later the same day: the settings block is shown by default, gfx=1). Included by stonehearth_expanded.cpp.
//
//   1. Render scale + upscale: the high-quality ("deferred") pipeline renders its 3D buffers at 50..100 %
//      of the window; a new pass upscales the anti-aliased image edge-adaptively to the window (shaders\stonehearth_expanded\easu).
//      The UI is drawn after that, at full resolution. (No sharpening: user decision 2026-11-18, "remove completely".)
//   2. Frame limiter on the render thread (GDI32 SwapBuffers IAT): cap 20..500 FPS with a high-resolution waitable timer.
//   3. VSync: the game's own "Enable VSync" box, applied via wglSwapIntervalEXT. (The engine's own GLFW 3.0 skips the
//      swap interval whenever DWM composition is on, i.e. always on Windows 8+, so the box did nothing and the driver's
//      default applied.) The box is applied only once the player has confirmed the settings screen with our block
//      (stonehearth_expanded_gfx.vsync_managed = 1), so the stock default (box unticked) never switches a driver-default VSync off.
//   4. Particle amount (full / 50 / 25 / 0 % of new particles).
//   5. Enhanced ambient occlusion, a slider (off by default; user 2026-11-18 ~23:45 "Yes, as an option" + "make it a
//      slider"): the stock "Collect SSAO" stage draws with our shaders (shaders\stonehearth_expanded\ssao + ao_blur, applied as a
//      multiply), soft / medium / strong = 8 / 12 / 16 samples (kAoSteps, passed by SetUniform shexpAo). Only has an
//      effect while the game's own Ambient Occlusion is on (high quality + Enable SSAO): the engine switches that stage.
//   (Sharpening, depth of field, colour grading, texture filtering and our own graphics memory line were dropped: user
//   decisions 2026-11-18; mods/stonehearth_expanded_settings shows VRAM + RAM bars instead. Global Illumination was removed 2026-11-20
//   (user, play test: "casts these weird shadows on every entity"); its code is on branch archive/gi. A saved
//   stonehearth_expanded_gfx.gi_quality and the gfx command's _g<n> are ignored.)
//
// Cost with every option at its default: the pipeline text is passed through unchanged, no hook sits on a hot path
// (the particle and icon-size hooks are installed on the render thread the first time those options are used), no
// thread, no files. Per frame only the SwapBuffers wrapper's few compares; once a second a timestamp check of
// user_settings.json (not even that with SHEXP_NO_USER_SETTINGS=1). Frame statistics + test screenshots: gfx_diag=1.
//
// Everything that changes the image is done by rewriting the pipeline XML text that Horde3D parses
// (Horde3D::PipelineResource vtable slot 4 = load(data, size), RVA 0x12C2820): with all options off the text is passed
// through untouched (byte-identical stock pipeline). When an option changes we re-run that load on the render thread
// between frames (release, _loaded = false, load(original text)); stage on/off states set by the engine are restored by
// name. If our material or shaders are not loaded a few frames later, we fall back to the stock pipeline and log it.
//
// Settings: user_settings.json "stonehearth_expanded_gfx": { render_scale, fps_limit, particles, vsync_managed } plus the game's own
// renderer.enable_vsync (written by the settings screen through radiant:set_config, re-read when the file changes);
// features.ini gfx_* keys override them for scripted runs. SHEXP_NO_USER_SETTINGS=1 (bench_run, test scripts): the
// file and the UI's startup sync are ignored, so a player's choices never change a measured run; only gfx_* overrides
// and explicit commands (test scripts) apply. Master switch: features.ini gfx=1.
#include <GL/gl.h>
#pragma comment(lib, "winmm.lib")
#pragma comment(lib, "opengl32.lib")
namespace gfx {

struct Opt {
    int scale = 100;    // 50..100: % of the window per axis for the 3D buffers
    int fps = 0;        // 0 = no cap, else 20..500
    int vsync = -1;     // the game's own "Enable VSync" box (renderer.enable_vsync), applied for real: 0 off, 1 on, -1 unknown
    int particles = 0;  // particle amount: 0 = full (stock), 1 = reduced (50 %), 2 = minimal (25 %), 3 = off
    int ao = 0;         // ambient occlusion: 0 = the game's own SSAO, 1..3 = enhanced (soft / medium / strong; kAoSteps)
    int anim = 1;       // animation: 0 = CPU (stock), 1 = CPU multi-threaded (client_perf.h anim_mode; exact, 6+ cores).
                        // Default multi-threaded since 2026-11-22 (user: all fixes on by default), the same as app.js's
                        // row; a saved 0 keeps CPU. Without pose workers (under 6 cores) it runs as CPU (am_wanted_mode).
    int lod0 = 0;       // distant detail: 0 = the game's two levels of detail (stock), 1 = full detail at every distance
                        // (client_perf.h lod0: one LOD 0 pass instead of the LOD 0 / LOD 1 slices). A look change, off by
                        // default (the user said yes for RC 3, 2026-12-12)
    int fog = -1;       // distance fog (fog_mode): -1 = features.ini gfx_fog_screen, 0 = the game's pass, 1 = one screen pass,
                        // 2 = no distance fog (a test reference only). 0..2 only from test scripts (the gfx command key q);
                        // the settings screen never sends it
    bool pipeEq(const Opt& o) const { return scale == o.scale && ao == o.ao && fog == o.fog; }
    bool eq(const Opt& o) const { return pipeEq(o) && fps == o.fps && vsync == o.vsync && particles == o.particles && anim == o.anim && lod0 == o.lod0; }
};
// The ambient occlusion row offers two choices (user, 2026-11-20): Game default / Enhanced. kAoOn is the step
// "Enhanced" stands for - the only place it is set: the hook sends it to the settings screen with the availability
// ping, and a saved value > 0 (an older step) is read as it. Test scripts (the gfx command, features.ini gfx_ao) can
// still set every step.
static const int kAoOn = 2;    // Enhanced = medium (12 samples; docs\img ao_compare.png) - user decision 2026-11-21

static const uint32_t kRvaPipeVtbl = 0x1CF5D70;         // Horde3D::PipelineResource::vftable
static const uint32_t kRvaPipeLoad = 0x12C2820;         // slot 4: load(const char* data, int size)
static const uint32_t kRvaResMan = 0x3965A78;           // Modules::resMan() pointer (unordered_map<handle, Resource*>)

static SRWLOCK g_lock = SRWLOCK_INIT;
static Opt g_opt;                                       // wanted (settings file + overrides)
static Opt g_applied;                                   // vsync / fps actually in effect (render thread)
// distant detail (Opt.lod0): client_perf.h's drawGeometry + lodLevels hooks read g_lod0 on the render thread; it is
// set there between frames (hk_SwapBuffers) from the wanted value, and only while both hooks are in place. The first
// frames run before the hooks go in, so a saved "Full" is applied again as soon as they are there (until 1.1.1 it was lost)
static volatile LONG g_lod0;
static volatile bool g_lod0Hooked;                           // set by client_perf.h's install (both hooks in place)
static bool lod0_wanted() { return g_feat.gfx && g_feat.gfxLod0 != 0; }   // gfx_lod0=0: kill switch, hooks not installed
static bool lod0_active() { return g_lod0 != 0; }
static bool g_haveFile;
static std::wstring g_settingsPath;
static FILETIME g_settingsTime;
static uint8_t* g_eng;

typedef void (*pipe_dtor_t)(void* self, uint32_t flags);
typedef uint8_t (*pipe_load_t)(void* self, const char* data, int size);
typedef void (*pipe_release_t)(void* self);
static pipe_load_t g_origLoad;
static volatile LONG g_reload;                          // pipeline options changed: rebuild at the next frame
static int g_checkFrames;                               // > 0: frames until the "did our resources load?" check
static bool g_disabled;                                 // fell back to stock after a failed check
static volatile LONG g_vpFixScale = 100;                // render scale of the loaded pipeline, for hk_commit (100 = nothing to fix)
static bool g_noUser;                                   // SHEXP_NO_USER_SETTINGS=1: ignore user_settings.json + the UI's startup sync
static bool g_animAvail;                                // client_perf.h: "Animation: CPU multi-threaded" can run (hooks + 6+ cores)

// ---------------------------------------------------------------- settings
static int clampi(int v, int lo, int hi) { return v < lo ? lo : v > hi ? hi : v; }
static void sanitize(Opt& o) {
    o.scale = clampi(o.scale, 50, 100);
    o.fps = o.fps <= 0 ? 0 : clampi(o.fps, 20, 500); o.vsync = clampi(o.vsync, -1, 1); o.ao = clampi(o.ao, 0, 3);
    o.particles = clampi(o.particles, 0, 3);
    o.anim = clampi(o.anim, 0, 1);
    o.lod0 = clampi(o.lod0, 0, 1);
    o.fog = clampi(o.fog, -1, 2);
}
// tolerant reader for one flat JSON object: "key" : number | true | false
static bool json_int(const std::string& obj, const char* key, int& out) {
    std::string k = std::string("\"") + key + "\"";
    size_t p = obj.find(k); if (p == std::string::npos) return false;
    p = obj.find(':', p + k.size()); if (p == std::string::npos) return false;
    p = obj.find_first_not_of(" \t\r\n", p + 1); if (p == std::string::npos) return false;
    if (obj.compare(p, 4, "true") == 0) { out = 1; return true; }
    if (obj.compare(p, 5, "false") == 0) { out = 0; return true; }
    char* end; long v = strtol(obj.c_str() + p, &end, 10);
    if (end == obj.c_str() + p) return false;
    out = (int)v; return true;
}
static void apply_overrides(Opt& o) {                     // features.ini (scripted runs); -999 = not set
    if (g_feat.gfxScale != -999) o.scale = g_feat.gfxScale;
    if (g_feat.gfxFps != -999) o.fps = g_feat.gfxFps;
    if (g_feat.gfxVsync != -999) o.vsync = g_feat.gfxVsync;
    if (g_feat.gfxParticles != -999) o.particles = g_feat.gfxParticles;
    if (g_feat.gfxAo != -999) o.ao = g_feat.gfxAo;
    if (g_feat.gfxLod0 > 0) o.lod0 = g_feat.gfxLod0;      // (gfx_lod0=0 is the kill switch: lod0_wanted)
    sanitize(o);
}
static void log_opt(const char* what, const Opt& o);
// requireKey: later re-reads only count when the file has our block (the engine may rewrite the file from its own
// config before our radiant:set_config values are in it - that must not switch the options off again)
static bool read_settings(Opt& o, bool requireKey) {
    FILE* f = _wfsopen(g_settingsPath.c_str(), L"rb", _SH_DENYNO);
    if (!f) return false;
    std::string t; char buf[8192]; size_t n;
    while ((n = fread(buf, 1, sizeof(buf), f)) > 0) t.append(buf, n);
    fclose(f);
    size_t last = t.find_last_not_of(" \t\r\n");
    if (last == std::string::npos || t[last] != '}') return false;          // half-written file: try again later
    o = Opt();
    size_t p = t.find("\"stonehearth_expanded_gfx\"");
    if (p == std::string::npos) p = t.find("\"shperf_gfx\"");   // old-name-ok: beta 1 saved it there (the launcher renames it)
    if (p == std::string::npos && requireKey) return false;
    if (p != std::string::npos) {
        size_t a = t.find('{', p), b = a == std::string::npos ? a : t.find('}', a);
        if (a == std::string::npos || b == std::string::npos) return false;
        std::string obj = t.substr(a, b - a + 1);
        json_int(obj, "render_scale", o.scale); json_int(obj, "fps_limit", o.fps);
        json_int(obj, "particles", o.particles);
        json_int(obj, "ao_quality", o.ao);
        o.ao = o.ao > 0 ? kAoOn : 0;                     // two-choice row: a saved older step is Enhanced
                                                          // (a saved gi_quality is ignored: GI was removed)
        json_int(obj, "anim_mode", o.anim);
        json_int(obj, "lod0", o.lod0);
        // the game's own VSync box (GLFW 3.0 never applies it while DWM composition is on, i.e. always since Windows 8):
        // only once the player has CHANGED it in the settings screen (app.js writes vsync_managed 2 then). The stock
        // default is "unticked", and applying that would turn a driver-default VSync off for players who never touched
        // it. An older build wrote 1 on every OK of the settings screen (pre-beta review item 4): 1 is not a choice.
        int managed = 0; json_int(obj, "vsync_managed", managed);
        if (managed >= 2) json_int(t, "enable_vsync", o.vsync);
    }
    apply_overrides(o);
    return true;
}
// Settings screen -> hook: GET /stonehearth/ui/stonehearth_expanded_hook/gfx[/[sync_]s<scale>_f<fps>_v<vsync>_p<particles>]
// (brand.h dispatcher). Without values it is only the "are graphics options available?" ping. "sync_" = the UI's
// startup copy of the saved values (ignored with SHEXP_NO_USER_SETTINGS=1); without it = the player pressed OK /
// Apply, or a test script sets values (always applied).
static void ui_cmd(const char* path, size_t n, char* reply, size_t replyCap) {
    std::string p(path, n);
    size_t slash = p.find('/', sizeof(brand::kGfx) - 1);
    if (slash == std::string::npos) {                    // availability ping; the reply says which optional rows to show
        // "anim=<0|1>_a<Enhanced step>" (fits brand.h's 16-byte reply)
        // "_l1": the distant detail row can run (both of its hooks are in place)
        if (reply && replyCap) snprintf(reply, replyCap, "anim=%d_a%d_l%d", g_animAvail ? 1 : 0, kAoOn, g_lod0Hooked ? 1 : 0);
        logf("gfx: settings screen asked whether the options are available - answered yes (anim=%d, Enhanced AO step %d, distant detail %s)",
             g_animAvail ? 1 : 0, kAoOn, g_lod0Hooked ? "available" : "not available");
        return;
    }
    const char* s = p.c_str() + slash + 1;
    if (strncmp(s, "sync_", 5) == 0) {
        s += 5;
        if (g_noUser) { logf("gfx: settings screen sent the saved values - ignored (SHEXP_NO_USER_SETTINGS=1)"); return; }
    }
    Opt o; { AcquireSRWLockShared(&g_lock); o = g_opt; ReleaseSRWLockShared(&g_lock); }
    while (*s) {
        char k = *s++; char* end; long v = strtol(s, &end, 10);
        if (end == s) break;
        if (k == 's') o.scale = (int)v; else if (k == 'f') o.fps = (int)v;
        else if (k == 'v') { if (v >= 0) o.vsync = (int)v; }   // -1 = the UI did not know it yet: keep ours
        else if (k == 'p') o.particles = (int)v;
        else if (k == 'a') o.ao = (int)v;
        // ('g', the removed global illumination, and any other key: ignored)
        else if (k == 'm') o.anim = (int)v;
        else if (k == 'l') o.lod0 = (int)v;
        else if (k == 'q') o.fog = (int)v;            // test scripts only (fog_on)
        s = end; while (*s == '_') s++;
    }
    apply_overrides(o);
    AcquireSRWLockExclusive(&g_lock);
    bool changed = !o.eq(g_opt), pipe = !o.pipeEq(g_opt);
    g_opt = o;
    ReleaseSRWLockExclusive(&g_lock);
    if (changed) log_opt("settings screen:", o);
    if (pipe && !g_disabled) InterlockedExchange(&g_reload, 1);
}
static void log_opt(const char* what, const Opt& o) {
    logf("gfx: %s render_scale=%d%% fps_limit=%d vsync=%d particles=%d ao_quality=%d anim_mode=%d lod0=%d fog=%d", what, o.scale, o.fps, o.vsync,
         o.particles, o.ao, o.anim, o.lod0, o.fog);
}
static void poll_settings() {                                                // render thread, about once a second
    if (g_noUser) return;
    WIN32_FILE_ATTRIBUTE_DATA a;
    if (!GetFileAttributesExW(g_settingsPath.c_str(), GetFileExInfoStandard, &a)) return;
    if (g_haveFile && CompareFileTime(&a.ftLastWriteTime, &g_settingsTime) == 0) return;
    Opt o;
    bool got = read_settings(o, true);
    g_settingsTime = a.ftLastWriteTime; g_haveFile = true;
    if (!got) return;
    AcquireSRWLockExclusive(&g_lock);
    bool changed = !o.eq(g_opt), pipe = !o.pipeEq(g_opt);
    g_opt = o;
    ReleaseSRWLockExclusive(&g_lock);
    if (changed) log_opt("settings changed:", o);
    if (pipe && !g_disabled) InterlockedExchange(&g_reload, 1);
}

// ---------------------------------------------------------------- pipeline text transform
static bool set_rt_scale(std::string& x, const char* id, const std::string& scale) {
    std::string key = std::string("id=\"") + id + "\"";
    size_t p = x.find(key), lim = x.find("</Setup>");
    if (p == std::string::npos || lim == std::string::npos || p > lim) return false;   // render targets live in <Setup>
    size_t s = x.rfind("<RenderTarget", p), e = x.find("/>", p);
    if (s == std::string::npos || e == std::string::npos || x.find('>', s) < e) return false;   // must be one element
    size_t a = x.find("scale=\"", s);
    if (a != std::string::npos && a < e) { a += 7; size_t b = x.find('"', a); x.replace(a, b - a, scale); }
    else x.insert(e, " scale=\"" + scale + "\" ");
    return true;
}
static bool find_stage(const std::string& x, const char* id, size_t& s, size_t& e) {
    s = x.find(std::string("<Stage id=\"") + id + "\""); if (s == std::string::npos) return false;
    e = x.find("</Stage>", s); if (e == std::string::npos) return false;
    e += 8; return true;
}
// every <SwitchTarget target="" .../> inside [s, e) -> target="<to>"
static int retarget(std::string& x, size_t s, size_t& e, const char* to) {
    int n = 0;
    for (size_t p = x.find("<SwitchTarget", s); p != std::string::npos && p < e; p = x.find("<SwitchTarget", p + 1)) {
        size_t end = x.find("/>", p), t = x.find("target=\"\"", p);
        if (t == std::string::npos || t > end) continue;
        std::string rep = std::string("target=\"") + to + "\"";
        x.replace(t, 9, rep); e += rep.size() - 9; n++;
    }
    return n;
}
// enhanced ambient occlusion steps (the settings slider; index 0 = the game's own pass). Step 2 is the version measured
// first (offline 0.375 + 0.122 ms at 2560x1441). GPU cost per step: docs\graphics_options.md.
struct AoStep { int samples; float radius, strength; };
static const AoStep kAoSteps[4] = { { 0, 0.0f, 0.0f }, { 8, 0.8f, 0.5f }, { 12, 0.9f, 0.65f }, { 16, 1.2f, 0.8f } };
static bool replace_once(std::string& x, size_t s, size_t& e, const std::string& from, const std::string& to) {
    size_t p = x.find(from, s); if (p == std::string::npos || p >= e) return false;
    x.replace(p, from.size(), to); e += to.size() - from.size(); return true;
}

// After the 3D image is complete (anti-aliased in the high-quality pipeline) at the render scale: one edge-adaptive
// upscale pass from `src` to the window. (Depth of field and colour grading were tried and dropped: user 2026-11-18.)
static bool chain_wanted(const Opt& o) { return o.scale < 100; }
static std::string post_chain(const char* src) {
    const char* mat = "materials/stonehearth_expanded_post.material.json";
    return std::string("\n\n      <!-- Stonehearth Expanded: upscale the 3D image to the window (gfx.h) -->\n      <Stage id=\"ShExpUpscale\">\n"
           "         <SwitchTarget target=\"\" />\n"
           "         <BindBuffer sampler=\"srcTex\" sourceRT=\"") + src + "\" bufIndex=\"0\" />\n"
           "         <DrawQuad material=\"" + mat + "\" context=\"SHEXP_EASU\" />\n"
           "         <UnbindBuffers />\n"
           "      </Stage>";
}

// Fallback ("low quality") renderer seam fill (features.ini gfx_seam_fill; play-test note 9, user 2026-11-21 "fix
// it"). forward.pipeline draws the sky first and the terrain over it, with no anti-aliasing stage: single pixels left
// uncovered where voxel faces meet (T-junctions of the greedy-meshed terrain) show the sky or farther terrain as bright
// dots (a minority of the white dots; most are lit twice: gfx_light_once below). With the switch the 3D part goes into
// ShExpFwd (as for render scale), and stonehearth_expanded/seamfill gives each one-pixel hole (a bright outlier behind both
// neighbours along a row or column, the neighbours on one surface) its neighbours' colour; every other pixel is passed
// through. At render scale < 100 % it writes ShExpSeam, which the upscale then reads.
static bool seam_fill() { return g_feat.gfxSeamFill; }
static std::string seam_chain(bool up) {
    const char* mat = "materials/stonehearth_expanded_post.material.json";
    std::string s = std::string("\n\n      <!-- Stonehearth Expanded: fill one-pixel seams between voxel faces (gfx.h) -->\n      <Stage id=\"ShExpSeamFill\">\n"
           "         <SwitchTarget target=\"") + (up ? "ShExpSeam" : "") + "\" />\n"
           "         <BindBuffer sampler=\"srcTex\" sourceRT=\"ShExpFwd\" bufIndex=\"0\" />\n"
           "         <BindBuffer sampler=\"depthTex\" sourceRT=\"ShExpFwd\" bufIndex=\"32\" />\n"
           "         <DrawQuad material=\"" + mat + "\" context=\"SHEXP_SEAMFILL\" />\n"
           "         <UnbindBuffers />\n"
           "      </Stage>";
    return up ? s + post_chain("ShExpSeam") : s;
}

// Distance fog as one screen pass (features.ini gfx_fog_screen; RC 3, user 2026-12-12 "the fog thing we can include
// here for this coming build"). The high-quality pipeline's Fog stage draws every opaque object with a FOG context
// again in the far part of the view (DrawGeometry class="~Translucent" context="FOG" frustum_start="0.7": a scene query
// over the grid cells plus one batch per object; pass_cull.h already skips the objects nearer than farPlane / sqrt 2,
// which cannot change a pixel). Here the stage's DrawGeometry becomes one DrawQuad (stonehearth_expanded/fog_screen):
// the same fog formula (utilityLib/fog.glsl calcFogFac), the same sky colour (SkyTemp, same coordinates), the same
// blend state, but the depth of the pixel's visible surface read from the G-buffer (colour buffer 0 .r = -viewPos.z,
// written by the attribute pass; 0 where nothing was drawn). The one difference: objects whose material has no FOG
// context but writes the G-buffer (buildings: building.material.json) now fade into the fog like the terrain next to
// them. The stage keeps its id, so whatever switches the stock Fog stage off at run time switches this off too. The
// low-quality pipeline (no G-buffer) keeps the stock pass. A shader that does not compile falls back to the stock
// pipeline (g_checkFrames).
static int fog_mode(const Opt& o) { return g_disabled ? 0 : o.fog >= 0 ? o.fog : (g_feat.gfxFogScreen ? 1 : 0); }
static bool fog_on(const Opt& o) { return fog_mode(o) != 0; }
static bool fog_quad(std::string& x, size_t s, size_t& e, bool none) {
    size_t g = x.find("<DrawGeometry", s);
    if (g == std::string::npos || g >= e) return false;
    size_t ge = x.find("/>", g);
    if (ge == std::string::npos || ge >= e) return false;
    ge += 2;
    std::string el = x.substr(g, ge - g);
    if (el.find("context=\"FOG\"") == std::string::npos || el.find("class=\"~Translucent\"") == std::string::npos) return false;
    if (x.find("<DrawGeometry", ge) < e) return false;                     // exactly one draw in the stage
    size_t sky = x.find("sampler=\"skySampler\" sourceRT=\"SkyTemp\"", s);
    if (sky == std::string::npos || sky > g) return false;                 // the sky colour is bound before the draw
    std::string rep = "<BindBuffer sampler=\"depths\" sourceRT=\"GBuffers\" bufIndex=\"0\" />\n"
                      "         <DrawQuad material=\"materials/stonehearth_expanded_post.material.json\" context=\"SHEXP_FOG\" />";
    if (none) rep = "<!-- no distance fog (gfx command q2: a test reference) -->";
    x.replace(g, ge - g, rep); e += rep.size() - (ge - g);
    return true;
}

enum { PIPE_HQ = 0, PIPE_LQ = 1, PIPE_N = 2 };
static const char* kPipeNames[PIPE_N] = { "forward_postprocess", "forward" };

// Returns the text to load; logs what was applied. Any anchor missing -> that option is skipped (stock text for it).
// PIPE_HQ: forward_postprocess (deferred, "high quality"); PIPE_LQ: forward (low quality; render scale).
static std::string transform(const std::string& in, const Opt& o, int kind = PIPE_HQ) {
    std::string x = in;
    bool up = chain_wanted(o);
    char sc[16]; snprintf(sc, sizeof(sc), "%.3f", o.scale / 100.0);
    if (kind == PIPE_LQ) {
        bool seam = seam_fill();
        if (!up && !seam) return x;
        // the low-quality pipeline draws straight into the window: draw the 3D part into ShExpFwd (colour + depth at
        // the render scale) instead, then (seam fill and / or upscale) to the window before the always-on-top widgets
        // and the UI.
        std::string t = x; size_t s, e;
        size_t setupEnd = t.find("</Setup>");
        bool ok = setupEnd != std::string::npos;
        std::string targets = std::string("\n      <RenderTarget id=\"ShExpFwd\" numColBufs=\"1\" depthBuf=\"true\" format=\"RGBA8\" scale=\"") + sc + "\"/>\n";
        if (seam && up) targets += std::string("      <RenderTarget id=\"ShExpSeam\" numColBufs=\"1\" depthBuf=\"false\" format=\"RGBA8\" scale=\"") + sc + "\"/>\n";
        std::string chain = seam ? seam_chain(up) : post_chain("ShExpFwd");
        if (ok) t.insert(setupEnd, targets + "   ");
        ok = ok && find_stage(t, "Init", s, e) && retarget(t, s, e, "ShExpFwd") == 1;
        ok = ok && find_stage(t, "Starfield", s, e) && retarget(t, s, e, "ShExpFwd") == 1;
        size_t aot = ok ? t.find("<Stage id=\"AlwaysOnTop\">") : std::string::npos;
        if (aot != std::string::npos) {
            size_t ls = t.rfind('\n', aot);
            t.insert(ls == std::string::npos ? aot : ls, chain);
        } else ok = false;
        if (ok) { x.swap(t); logf("gfx: low-quality pipeline: render scale %d%%, seam fill %s", o.scale, seam ? "on" : "off"); }
        else logf("gfx: low-quality pipeline: render scale / seam fill NOT applied (pipeline text differs from the stock layout)");
        return x;
    }
    if (up) {
        std::string t = x;
        bool ok = true;
        if (o.scale < 100) {
            static const char* kScaled[] = { "GBuffers", "Final", "Emissive", "Albedo", "RGBA8_DepthAlias_Temp", "RGBA8_Water_Temp",
                                             "RGBA8_Temp", "BlendWeights" };
            for (const char* id : kScaled) if (!set_rt_scale(t, id, sc)) { logf("gfx: render scale: render target %s not found", id); ok = false; }
        }
        size_t setupEnd = t.find("</Setup>");
        std::string targets = std::string("\n      <RenderTarget id=\"ShExpAA\" numColBufs=\"1\" depthBuf=\"false\" format=\"RGBA8\" scale=\"") + sc + "\"/>\n";
        std::string chain = post_chain("ShExpAA");
        if (setupEnd == std::string::npos) ok = false;
        else t.insert(setupEnd, targets + "   ");
        size_t s, e;
        if (ok && find_stage(t, "FSAA", s, e)) { if (retarget(t, s, e, "ShExpAA") != 1) { logf("gfx: FSAA stage: expected one output switch"); ok = false; } }
        else ok = false;
        if (ok && find_stage(t, "Composite", s, e)) {
            if (retarget(t, s, e, "ShExpAA") != 1) { logf("gfx: Composite stage: expected one output switch"); ok = false; }
            else t.insert(e, chain);
        } else ok = false;
        if (ok) { x.swap(t); logf("gfx: pipeline: render scale %d%%", o.scale); }
        else logf("gfx: pipeline: render scale NOT applied (pipeline text differs from the stock layout)");
    }
    if (o.ao) {   // enhanced ambient occlusion: the two DrawQuads of the stock "Collect SSAO" stage use our contexts
        const AoStep& st = kAoSteps[o.ao];
        std::string t = x; size_t s, e;
        bool ok = find_stage(t, "Collect SSAO", s, e)
               && replace_once(t, s, e, "material=\"materials/ssao.material.json\" context=\"SSAO\"",
                               "material=\"materials/stonehearth_expanded_post.material.json\" context=\"SHEXP_SSAO\"")
               && replace_once(t, s, e, "material=\"materials/blur/radial_blur.material.json\" context=\"BLUR_SUB\"",
                               "material=\"materials/stonehearth_expanded_post.material.json\" context=\"SHEXP_AO_APPLY\"");
        size_t open = ok ? t.find('>', s) : std::string::npos;   // the step's values, first thing in the stage
        if (open != std::string::npos && open < e) {
            char su[256];
            snprintf(su, sizeof(su), "\n         <SetUniform material=\"materials/stonehearth_expanded_post.material.json\" uniform=\"shexpAo\" a=\"%d\" b=\"%.2f\" c=\"%.2f\" d=\"0\" />",
                     st.samples, st.radius, st.strength);
            t.insert(open + 1, su);
        } else ok = false;
        if (ok) { x.swap(t); logf("gfx: pipeline: enhanced ambient occlusion, step %d (%d samples, radius %.2f, strength %.2f)", o.ao, st.samples, st.radius, st.strength); }
        else logf("gfx: pipeline: enhanced ambient occlusion NOT applied (stage text differs from the stock layout)");
    }
    if (fog_on(o)) {
        std::string t = x; size_t s, e;
        if (find_stage(t, "Fog", s, e) && fog_quad(t, s, e, fog_mode(o) == 2)) {
            x.swap(t);
            if (fog_mode(o) == 2) logf("gfx: pipeline: NO distance fog (test reference, gfx command q2)");
            else logf("gfx: pipeline: distance fog as one screen pass (fog_screen: the Fog stage reads the G-buffer depth instead of drawing the distant objects again)");
        } else logf("gfx: pipeline: fog_screen NOT applied (Fog stage text differs from the stock layout; the game's fog pass stays)");
    }
    return x;
}

// the low-quality pipeline has no G-buffers (no SSAO): only the render scale and the seam fill switch change it
static bool is_identity(const Opt& o, int kind) { return o.scale == 100 && (kind == PIPE_LQ ? !seam_fill() : o.ao == 0 && !fog_on(o)); }
static bool same_pipe(const Opt& a, const Opt& b, int kind) {
    return (is_identity(a, kind) && is_identity(b, kind)) || (kind == PIPE_LQ ? a.scale == b.scale : a.pipeEq(b));
}

static int pipe_kind(void* res) {
    const EngString* name = (const EngString*)((uint8_t*)res + 0x10);
    if (name->size >= 512) return -1;
    const char* n = es_data(name);
    if (strstr(n, "forward_postprocess.pipeline")) return PIPE_HQ;
    if (strstr(n, "pipelines/forward.pipeline")) return PIPE_LQ;
    return -1;
}

struct Pipe { void* res = nullptr; std::string text; Opt built; };
static Pipe g_pipes[PIPE_N];

static uint8_t hk_load(void* res, const char* data, int size) {
    int kind = (data && size > 0) ? pipe_kind(res) : -1;
    if (kind < 0) return g_origLoad(res, data, size);
    Pipe& pp = g_pipes[kind];
    pp.res = res;
    pp.text.assign(data, size);
    while (!pp.text.empty() && pp.text.back() == '\0') pp.text.pop_back();
    AcquireSRWLockShared(&g_lock); Opt o = g_opt; ReleaseSRWLockShared(&g_lock);
    if (g_disabled) o = Opt();
    pp.built = o;
    if (is_identity(o, kind)) {
        logf("gfx: pipeline %s loaded (stock text, %d bytes)", es_data((const EngString*)((uint8_t*)res + 0x10)), size);
        InterlockedExchange(&g_vpFixScale, 100);
        return g_origLoad(res, data, size);
    }
    std::string x = transform(pp.text, o, kind);
    uint8_t ok = g_origLoad(res, x.c_str(), (int)x.size());
    logf("gfx: pipeline %s loaded with our changes (%zu -> %zu bytes): %s", kPipeNames[kind], pp.text.size(), x.size(), ok ? "OK" : "LOAD FAILED");
    if (x != pp.text) g_checkFrames = 120;                 // verify our material + shaders loaded
    InterlockedExchange(&g_vpFixScale, (ok && x != pp.text) ? o.scale : 100);   // hk_commit: icons keep their screen size
    return ok;
}

// Horde ResourceManager: MSVC unordered_map<uint32 handle, Resource*>, list head node at +0x18;
// node = { next, prev, key (uint32 @+0x10), Resource* (@+0x18) }. Resource: +0x8 type, +0x10 name, +0x60 loaded.
static int resource_state(const char* nameSub, int& loaded) {
    uint8_t* rm = *(uint8_t**)(g_eng + kRvaResMan);
    int found = 0; loaded = 0;
    if (!rm) return 0;
    uint8_t* head = *(uint8_t**)(rm + 0x18);
    if (!head) return 0;                                    // (install_pipeline may run before the map exists)
    int guard = 0;
    for (uint8_t* n = *(uint8_t**)head; n && n != head && guard < 200000; n = *(uint8_t**)n, guard++) {
        uint8_t* r = *(uint8_t**)(n + 0x18);
        if (!r) continue;
        const EngString* nm = (const EngString*)(r + 0x10);
        if (nm->size == 0 || nm->size > 512) continue;
        if (strstr(es_data(nm), nameSub)) { found++; if (*(r + 0x60)) loaded++; }
    }
    return found;
}

// Did our shaders compile? Horde keeps a shader resource "loaded" when the driver rejects its GLSL: the program stays 0
// and every pass with it draws nothing (a black 3D view below 100 % render scale, with Enhanced AO or the seam fill;
// pre-beta review item 9). ShaderResource (0xD8 bytes; decompile): vtable slot 4 = load 0x12EB6E0; +0x68 / +0x70 its
// shader combinations (0x130 bytes each, +0 = the GL program: the compile routine 0x12E93A0 zeroes it, 0x12905D0 sets
// it only on success); +0x88 = compiled (set by 0x12EA440 once it has compiled every combination, also failed ones).
static const uint32_t kRvaShaderLoad = 0x12EB6E0;
static void* follow_thunk(void* p);
static int shader_missing_programs(const uint8_t* r) {   // -1 = not a compiled ShaderResource
    void** vt = r ? *(void** const*)r : nullptr;
    if (!vt || !vt[4]) return -1;
    if (vt[4] != (void*)(g_eng + kRvaShaderLoad) && follow_thunk(vt[4]) != (void*)(g_eng + kRvaShaderLoad)) return -1;
    if (!*(r + 0x88)) return -1;
    const uint8_t* b = *(const uint8_t* const*)(r + 0x68);
    const uint8_t* e = *(const uint8_t* const*)(r + 0x70);
    if (!b || e < b || (e - b) % 0x130 || (e - b) / 0x130 > 4096) return -1;
    int missing = 0;
    for (const uint8_t* c = b; c < e; c += 0x130) if (*(const uint32_t*)c == 0) missing++;
    return missing;
}
static int our_shaders_failed(std::string& firstName) {  // our shaders (shaders/stonehearth_expanded/) with a missing program
    uint8_t* rm = *(uint8_t**)(g_eng + kRvaResMan);
    if (!rm) return 0;
    uint8_t* head = *(uint8_t**)(rm + 0x18);
    if (!head) return 0;
    int failed = 0, guard = 0;
    for (uint8_t* n = *(uint8_t**)head; n && n != head && guard < 200000; n = *(uint8_t**)n, guard++) {
        uint8_t* r = *(uint8_t**)(n + 0x18);
        if (!r || !*(r + 0x60)) continue;
        const EngString* nm = (const EngString*)(r + 0x10);
        if (nm->size == 0 || nm->size > 512 || !strstr(es_data(nm), "shaders/stonehearth_expanded/")) continue;
        if (shader_missing_programs(r) > 0) { if (!failed) firstName = es_data(nm); failed++; }
    }
    return failed;
}

static bool resource_registered(void* res) {             // is this Resource* still in Horde's resource map?
    uint8_t* rm = *(uint8_t**)(g_eng + kRvaResMan);
    if (!rm || !res) return false;
    uint8_t* head = *(uint8_t**)(rm + 0x18);
    if (!head) return false;
    int guard = 0;
    for (uint8_t* n = *(uint8_t**)head; n && n != head && guard < 200000; n = *(uint8_t**)n, guard++)
        if (*(void**)(n + 0x18) == res) return true;
    return false;
}

static pipe_dtor_t g_origDtor;
static void* hk_dtor(void* self, uint32_t flags) {        // vtable slot 0 (scalar deleting destructor)
    for (int k = 0; k < PIPE_N; k++)
        if (self == g_pipes[k].res) { g_pipes[k].res = nullptr; logf("gfx: pipeline %s destroyed (options apply when it is loaded again)", kPipeNames[k]); }
    return ((void* (*)(void*, uint32_t))g_origDtor)(self, flags);
}

// ---------------------------------------------------------------- gfx_light_once (exact; play-test note 9)
// The fallback pipeline (forward.pipeline) lights the scene in a forward light loop: per light, every voxel face in view
// is drawn again (context DIRECTIONAL_LIGHTING_FORWARD, states/voxel/add.state: BlendMode Add, depth test against the
// depth pre-pass, no depth write) and added to the image. Where a large greedy-meshed face meets smaller ones (a
// T-junction), the pixels on the shared edge are covered by BOTH faces at the same depth, so they get every light twice:
// exactly their colour x 2, the "white dots" (315 of the 494 lone bright pixels in run 20261121_124448, 200 save; the
// rest are sky cracks, see seam_fill). The deferred renderer lights each pixel once in screen space and has none.
// Fix: our voxel and structure materials (patches/smod) draw DIRECTIONAL_LIGHTING_FORWARD with
// states/voxel/add_once.state, a byte copy of add.state, so without this switch nothing changes. With it, the hook
// sets that one state resource's stencil test to Equal 0 / Keep_Keep_Inc (Horde reads the fields on every material
// switch, setMaterialRec 0x129FE80), and cperf clears the stencil before each LOD pass (0x1294070) of each light drawn
// with that context: the first face that passes the depth test lights the pixel and sets its stencil to 1, a second
// face of the same LOD at the same depth is rejected. Per light because the game has two directional lights at once
// (sun and moon, sky_renderer add_celestial); per LOD because every object is drawn at LOD 0 and LOD 1 with distance
// weights that add up (the voxel forward light shader scales each LOD's light by it) - one clear per light let the LOD 0 pass (weight 0 far away)
// take the far terrain's pixels and it went black (round 4, run 20261121_132853). Render targets are
// DEPTH24_STENCIL8 (RenderDevice init, GL >= 3) and the window has GLFW's default 8 stencil bits; with no stencil buffer
// the test always passes = stock. The fields are only set from that hook (so only when the clear is in place), and the
// dtor hook forgets the resource. Omni (point) lights use add.state as before.
static const uint32_t kRvaStateVtbl = 0x1CFA6A8;        // Horde3D::ShaderStateResource::vftable
static const uint32_t kRvaStateLoad = 0x12EEFE0;        // slot 4: load(const char* data, int size)
static const uint32_t kRvaStateDtor = 0x12EED70;        // slot 0: scalar deleting destructor
static const int kResTypeState = 13;                    // Resource +0x8 (the ShaderStateResource ctor passes 0xD)
static const char kLoStateName[] = "states/voxel/add_once.state";
static pipe_load_t g_origStateLoad;
static pipe_dtor_t g_origStateDtor;
static bool g_loHooked;                                 // both vtable slots patched (else light_once stays off)
static void* volatile g_loRes;                          // the add_once.state resource (load hook); null after its dtor
static int g_loLogged, g_loScanned;
static int64_t g_loMiss;

static bool is_lo_state(void* res) {
    if (!res || *(const int32_t*)((const uint8_t*)res + 8) != kResTypeState) return false;
    const EngString* nm = (const EngString*)((const uint8_t*)res + 0x10);
    const size_t n = sizeof(kLoStateName) - 1;
    if (nm->size < n || nm->size > 512) return false;
    return !memcmp(es_data(nm) + nm->size - n, kLoStateName, n);
}
static uint8_t hk_state_load(void* res, const char* data, int size) {
    uint8_t ok = g_origStateLoad(res, data, size);
    if (ok && is_lo_state(res)) {
        InterlockedExchangePointer(&g_loRes, res);
        logf("gfx: light_once: %s loaded (%d bytes)", kLoStateName, size);
    }
    return ok;
}
static void* hk_state_dtor(void* self, uint32_t flags) {
    if (self && self == g_loRes) { InterlockedCompareExchangePointer(&g_loRes, nullptr, self); logf("gfx: light_once: %s destroyed", kLoStateName); }
    return ((void* (*)(void*, uint32_t))g_origStateDtor)(self, flags);
}
static void* find_lo_state() {                          // once, in case it loaded before the vtable hook
    uint8_t* rm = *(uint8_t**)(g_eng + kRvaResMan);
    if (!rm) return nullptr;
    uint8_t* head = *(uint8_t**)(rm + 0x18);
    if (!head) return nullptr;
    int guard = 0;
    for (uint8_t* n = *(uint8_t**)head; n && n != head && guard < 200000; n = *(uint8_t**)n, guard++) {
        void* r = *(void**)(n + 0x18);
        if (is_lo_state(r)) return r;
    }
    return nullptr;
}
static bool light_once_on() { return g_feat.gfxLightOnce && g_loHooked; }   // hooks in place (switch on at start)
// tests (gfx_diag=1): a file gfx_light_once.req ("0" / "1") in the run folder switches it at run time, so one paused
// scene can be shot both ways; -1 = as features.ini says
static volatile LONG g_loWant = -1;
static bool light_once_want() { LONG w = g_loWant; return w < 0 ? true : w != 0; }
// render thread, from cperf's forward light hook right before a light is drawn with DIRECTIONAL_LIGHTING_FORWARD.
// true = add_once.state has the stencil test on (the caller then clears the stencil); false = stock lighting.
static bool light_once_arm() {
    if (!light_once_on()) return false;
    uint8_t* r = (uint8_t*)g_loRes;
    if (!r && !g_loScanned) {
        g_loScanned = 1;
        if (void* f = find_lo_state()) { InterlockedCompareExchangePointer(&g_loRes, f, nullptr); r = (uint8_t*)g_loRes; }
    }
    if (!r) {
        if (++g_loMiss == 600 && !(g_loLogged & 1)) {
            g_loLogged |= 1;
            logf("gfx: light_once: %s is not loaded (materials without our patch?): stock lighting", kLoStateName);
        }
        return false;
    }
    if (!*(r + 0x60)) return false;                       // unloaded: initDefault set the stock values again
    int32_t* f = (int32_t*)(r + 0x74);                    // StencilOp, StencilFunc, StencilRef
    bool armed = f[0] == 3 && f[1] == 1 && f[2] == 0;
    if (!light_once_want()) {                             // switched off at run time: add.state's values again
        if (armed) { f[0] = 0; f[1] = 0; f[2] = 0; logf("gfx: light_once: off (test request): %s has the stock values again", kLoStateName); }
        return false;
    }
    if (armed) return true;
    if (f[0] || f[1] || f[2]) {                           // not add.state's values: leave it alone
        if (!(g_loLogged & 2)) { g_loLogged |= 2; logf("gfx: light_once: REFUSED: %s has stencil values %d/%d/%d, expected 0/0/0", kLoStateName, f[0], f[1], f[2]); }
        return false;
    }
    f[0] = 3;                                             // StencilOp Keep_Keep_Inc: glStencilOp(KEEP, KEEP, INCR)
    f[1] = 1;                                             // StencilFunc Equal
    f[2] = 0;                                             // StencilRef 0
    if (!(g_loLogged & 4)) { g_loLogged |= 4; logf("gfx: light_once: on (%s: stencil Equal 0, Keep_Keep_Inc; stencil cleared before each LOD pass of each light)", kLoStateName); }
    return true;
}

static void reload_pipeline(int kind, const char* why) {
    Pipe& pp = g_pipes[kind];
    void* res = pp.res;
    if (!res || pp.text.empty()) return;                   // never loaded through the hook: nothing to rebuild
    if (!resource_registered(res) || !*((uint8_t*)res + 0x60)) { logf("gfx: pipeline %s not active right now (%s)", kPipeNames[kind], why); return; }
    // remember stage on/off states (the engine sets FSAA / Composite / Collect SSAO after loading)
    struct St { std::string name; uint8_t on; };
    std::vector<St> states;
    uint8_t** sb = *(uint8_t***)((uint8_t*)res + 0x98); uint8_t** se = *(uint8_t***)((uint8_t*)res + 0xA0);
    for (uint8_t** p = sb; p && p < se; p += 2)              // vector<shared_ptr<PipelineStage>>: { ptr, ctrl }
        if (*p) states.push_back({ es_copy((const EngString*)*p), *(*p + 0x60) });
    void** vt = *(void***)res;
    ((pipe_release_t)vt[3])(res);                          // release: render targets, stages (keeps the base size)
    *((uint8_t*)res + 0x60) = 0;                           // _loaded = false
    std::string text = pp.text;                            // hk_load assigns pp.text from its argument: pass a copy
    uint8_t ok = ((pipe_load_t)vt[4])(res, text.c_str(), (int)text.size());   // through hk_load
    int restored = 0;
    sb = *(uint8_t***)((uint8_t*)res + 0x98); se = *(uint8_t***)((uint8_t*)res + 0xA0);
    for (uint8_t** p = sb; p && p < se; p += 2) {
        if (!*p) continue;
        std::string n = es_copy((const EngString*)*p);
        for (auto& s : states) if (s.name == n) { *(*p + 0x60) = s.on; restored++; break; }
    }
    logf("gfx: pipeline %s rebuilt (%s): %s, %d of %zu stage states restored", kPipeNames[kind], why, ok ? "OK" : "LOAD FAILED", restored, states.size());
}
static void reload_changed(const char* why) {               // render thread, between frames
    AcquireSRWLockShared(&g_lock); Opt o = g_disabled ? Opt() : g_opt; ReleaseSRWLockShared(&g_lock);
    for (int k = 0; k < PIPE_N; k++) {
        const Opt& b = g_pipes[k].built;
        bool same = same_pipe(o, b, k);
        if (g_pipes[k].res && !same) reload_pipeline(k, why);
    }
}

// ---------------------------------------------------------------- particle amount
// Horde3D::CubemitterNode::update (vfunc_15, 0x12DDCE0) adds rate * dt (and bursts) to an accumulator and calls
// cubemitter_update_and_spawn(node, (int)accumulator) at 0x12E2AB0, which moves the live particles and spawns `count` new
// ones. With the particles setting below "full" every one of those new particles is kept with that probability (cheap
// LCG, render thread only): the average amount is exact even for slow emitters (count mostly 0 or 1), no per-emitter
// state, mods' effects included. Fewer particles = less CPU simulation and smaller instance uploads, not only less GPU.
static const Site kSiteSpawn = { 0x12E2AB0, {0x48,0x8B,0xC4,0x41,0x56,0x48,0x83,0xEC,0x70,0x48,0xC7,0x40,0xB8,0xFE,0xFF,0xFF}, 9,
                                 "cubemitter update+spawn (gfx particles)" };
typedef void (*spawn_t)(void* node, int count);
static spawn_t g_spawnOrig;
static volatile LONG g_particlePct = 100;
static uint32_t g_spawnRng = 0x9E3779B9u;
static void hk_spawn(void* node, int count) {
    LONG pct = g_particlePct;
    if (count > 0 && pct < 100) {
        int keep = 0;
        for (int i = 0; i < count && pct > 0; i++) {
            g_spawnRng = g_spawnRng * 1664525u + 1013904223u;
            if ((LONG)((g_spawnRng >> 8) % 100u) < pct) keep++;
        }
        count = keep;
    }
    g_spawnOrig(node, count);
}

// ---------------------------------------------------------------- fixed-size screen elements at render scale < 100 %
// Task markers / overlays (screenspace_fixedsize), world-space UI, thought bubbles and ACE's shooting stars keep a fixed
// size in screen pixels: their shaders (the only ones with this uniform, stock and ACE) scale by 1 / viewPortSize.
// Renderer::commitGeneralUniforms (0x128D600, egRenderer.cpp) sets viewPortSize = the current viewport (RenderDevice
// +0x4C / +0x50), i.e. the scaled render target, so after the upscale they came out 1/scale times bigger and blurred.
// Post-hook: while a scaled pipeline is loaded and the viewport has the scaled size, send the window size instead.
static const Site kSiteCommit = { 0x128D600, {0x48,0x8B,0xC4,0x55,0x56,0x57,0x41,0x56,0x41,0x57,0x48,0x8D,0xA8,0x08,0xFF,0xFF}, 5,
                                  "Renderer::commitGeneralUniforms (gfx: fixed-size icons at render scale)" };
static const uint32_t kRvaSetShaderConst = 0x12526E0;   // RenderDevice::setShaderConst(rd, loc, type, values, count); 1 = float2
static const uint32_t kRvaRenderDevice = 0x3965A98;     // RenderDevice* (Horde's gRDI)
typedef void (*commit_t)(void* renderer);
typedef void (*setconst_t)(void* rd, int loc, int type, const float* values, uint32_t count);
static commit_t g_commitOrig;
static int g_winW, g_winH;                             // window client size (render thread)
static LONG64 g_vpFixes;                                // render thread only
static void hk_commit(void* renderer) {
    g_commitOrig(renderer);
    LONG s = g_vpFixScale;
    if (s >= 100 || g_winW <= 0 || g_winH <= 0) return;
    uint8_t* cur = *(uint8_t**)((uint8_t*)renderer + 0x428);   // _curShader (ShaderCombination)
    if (!cur) return;
    int loc = *(int*)(cur + 0x14);                             // uniform location of viewPortSize (-1 = shader has none)
    if (loc < 0) return;
    uint8_t* rd = *(uint8_t**)(g_eng + kRvaRenderDevice);
    if (!rd) return;
    int vw = *(int*)(rd + 0x4C), vh = *(int*)(rd + 0x50);
    int ew = (int)(g_winW * s / 100.0), eh = (int)(g_winH * s / 100.0);
    if (abs(vw - ew) > 2 || abs(vh - eh) > 2) return;          // the window, sky or bloom targets: leave it
    float v[2] = { (float)g_winW, (float)g_winH };
    ((setconst_t)(g_eng + kRvaSetShaderConst))(rd, loc, 1, v, 1);
    if (g_vpFixes++ == 0) logf("gfx: fixed-size icons: viewPortSize %dx%d -> window %dx%d (render scale %ld%%)", vw, vh, g_winW, g_winH, s);
}

// The particle and icon-size hooks sit on per-emitter / per-shader paths, so they are only installed once their option
// is used: at start (before the game runs) or later from the render thread between frames, where neither function can
// be running (both are only called on the render thread). With the options at their defaults they are never installed.
static bool g_spawnTried, g_commitTried;
static void ensure_spawn_hook() {
    if (g_spawnTried) return;
    g_spawnTried = true;
    install_hook(g_eng + kSiteSpawn.rva, kSiteSpawn.expect, kSiteSpawn.stolen, (void*)hk_spawn, kSiteSpawn.name, (void**)&g_spawnOrig);
}
static void ensure_commit_hook() {
    if (g_commitTried) return;
    g_commitTried = true;
    install_hook(g_eng + kSiteCommit.rva, kSiteCommit.expect, kSiteCommit.stolen, (void*)hk_commit, kSiteCommit.name, (void**)&g_commitOrig);
}

// ---------------------------------------------------------------- frame limiter / vsync / frame statistics
typedef BOOL (WINAPI* swap_t)(HDC);
typedef BOOL (WINAPI* swapint_t)(int);
typedef PROC (WINAPI* wglgpa_t)(LPCSTR);
static swap_t p_SwapBuffers;
static wglgpa_t p_wglGetProcAddress;
static swapint_t p_swapInterval;                         // the driver's wglSwapIntervalEXT
static volatile LONG g_gameInterval = -100;              // last interval the game asked for (-100 = never)
static volatile LONG64 g_gameIntervalCalls;
static HANDLE g_timer;
static int64_t g_next, g_lastSwap, g_lastPoll;
static int64_t g_frameStart;
// per-minute frame statistics (render thread only)
static std::vector<float> g_ft;                          // frame times (ms) this minute
static double g_waitMs;                                  // limiter wait this minute
static unsigned g_statN;
static int64_t g_minuteStart;
static FILE* g_tsv;

static BOOL WINAPI hk_swapInterval(int interval) {        // what GLFW asks for (logged; overridden when we own vsync)
    InterlockedExchange(&g_gameInterval, interval);
    if (InterlockedIncrement64(&g_gameIntervalCalls) <= 4) logf("gfx: game called wglSwapIntervalEXT(%d)", interval);
    if (g_applied.vsync >= 0 || !p_swapInterval) return TRUE;
    return p_swapInterval(interval);
}
static PROC WINAPI hk_wglGetProcAddress(LPCSTR name) {
    PROC p = p_wglGetProcAddress(name);
    if (p && name && !strcmp(name, "wglSwapIntervalEXT")) { p_swapInterval = (swapint_t)p; return (PROC)hk_swapInterval; }
    return p;
}

static int64_t qpc() { LARGE_INTEGER t; QueryPerformanceCounter(&t); return t.QuadPart; }

// ---- title / loading screen frame cap (menu_fps, user 2026-12-12 "You can do it for rc3";
// written from the engine's bytes, not another mod's code). With no world to show the client loop presents as fast as it can
// (another mod measured 692 FPS and 2.4 cores on the title screen). The engine's current UI screen is Client+0x5FC, set only by
// SetUIScreen (0x180238D90: `cmp edx,[rcx+5FCh]` at +0x1B) and named by the table at 0x1823F30F8 ("title_screen",
// "game_screen", "loading_screen", "mod_sync_screen" = 0..3; _radiant.client.get_current_ui_screen 0x18021E550 reads the
// same field). The Client object comes from the UI request dispatcher (brand.h g_client). Screens 0 / 2 / 3 are capped at
// menu_fps (or the player's own lower limit); the game screen (1) never is. Unknown (no Client seen yet, another engine
// build, a value outside 0..3): no cap.
static bool g_menuCapOk;                                    // the engine's bytes and the name table checked at install
static const uint32_t kRvaSetUIScreen = 0x238D90, kRvaScreenNames = 0x23F30F8;
static const uint8_t kSetUIScreenHead[] = { 0x40,0x57,0x48,0x83,0xEC,0x60,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48,
                                            0x89,0x5C,0x24,0x78,0x41,0x0F,0xB6,0xF8,0x48,0x8B,0xD9,0x3B,0x91,0xFC,0x05,0x00,0x00 };
static int read_ui_screen_seh(const uint8_t* client) {
    __try { return *(const volatile int*)(client + 0x5FC); } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
}
static int ui_screen() {                                    // 0 title, 1 game, 2 loading, 3 mod sync; -1 unknown
    const uint8_t* c = (const uint8_t*)brand::g_client;
    if (!g_menuCapOk || !c) return -1;
    int s = read_ui_screen_seh(c);
    return s >= 0 && s <= 3 ? s : -1;
}
static const char* const kScreenNames[4] = { "title_screen", "game_screen", "loading_screen", "mod_sync_screen" };
static bool screen_names_seh(uint8_t* eng) {
    __try {
        const char* const* t = (const char* const*)(eng + kRvaScreenNames);
        for (int i = 0; i < 4; i++) if (!t[i] || strcmp(t[i], kScreenNames[i]) != 0) return false;
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static bool menu_cap_check(uint8_t* eng) {
    return memcmp(eng + kRvaSetUIScreen, kSetUIScreenHead, sizeof(kSetUIScreenHead)) == 0 && screen_names_seh(eng);
}
static int g_menuScreen = -2;                               // the screen the limiter saw last (-2: none yet)
static int64_t g_menuSince, g_menuFrames;                   // since that screen began: start time, frames

static void wait_until(int64_t target) {
    int64_t now = qpc();
    double ms = (target - now) * 1000.0 / g_qpf.QuadPart;
    if (ms > 1.0 && g_timer) {                              // sleep most of it on a high-resolution timer
        LARGE_INTEGER due; due.QuadPart = -(int64_t)((ms - 0.6) * 10000.0);
        if (SetWaitableTimerEx(g_timer, &due, 0, nullptr, nullptr, nullptr, 0)) WaitForSingleObject(g_timer, 100);
    } else if (ms > 1.5) Sleep((DWORD)(ms - 1.0));
    while (qpc() < target) YieldProcessor();             // last fraction of a millisecond
}

// The game's own "Enable VSync" box, made to work: swap interval 1 when it is ticked, 0 when not (render thread, context
// current). Nothing is called while the setting is unknown (-1).
static void apply_vsync(const Opt& o) {
    if (o.vsync < 0) return;
    if (!p_swapInterval) {                                  // the game never asked: fetch it ourselves
        PROC p = p_wglGetProcAddress ? p_wglGetProcAddress("wglSwapIntervalEXT") : wglGetProcAddress("wglSwapIntervalEXT");
        p_swapInterval = (swapint_t)p;
    }
    if (!p_swapInterval) { logf("gfx: wglSwapIntervalEXT not available: the VSync box cannot be applied"); return; }
    BOOL r = p_swapInterval(o.vsync ? 1 : 0);
    // read it back: if the driver reports what we set but frames still run above the refresh rate, the driver's own
    // settings override the application (e.g. NVIDIA control panel "Vertical sync: Off")
    typedef int (WINAPI* getint_t)();
    static getint_t getInt = (getint_t)(p_wglGetProcAddress ? p_wglGetProcAddress("wglGetSwapIntervalEXT") : wglGetProcAddress("wglGetSwapIntervalEXT"));
    HDC dc = wglGetCurrentDC();
    logf("gfx: VSync %s (the game's own setting)%s; driver reports swap interval %d, context %s, display %d Hz", o.vsync ? "on" : "off",
         r ? "" : " FAILED", getInt ? getInt() : -99, wglGetCurrentContext() ? "current" : "NONE", dc ? GetDeviceCaps(dc, VREFRESH) : -1);
}

static void minute_stats(int64_t now) {
    if (g_ft.empty()) return;
    std::vector<float> v = g_ft; std::sort(v.begin(), v.end());
    double sum = 0; for (float f : v) sum += f;
    double secs = (now - g_minuteStart) / (double)g_qpf.QuadPart;
    auto pct = [&](double q) { return v[(size_t)std::min<double>((double)(v.size() - 1), q * v.size())]; };
    // "1% low" FPS = frame rate of the slowest 1 % of frames
    size_t worst = std::max<size_t>(1, v.size() / 100); double wsum = 0; for (size_t i = v.size() - worst; i < v.size(); i++) wsum += v[i];
    if (++g_statN % 6 == 0)                                // hook.log once a minute, gfx_frames.tsv every 10 s
        logf("gfx frames: %.1f fps avg, frame ms p50 %.2f p95 %.2f p99 %.2f max %.1f, 1%% low %.1f fps, limiter wait %.0f ms/s (%zu frames, %.0f s)",
             v.size() / secs, pct(0.5), pct(0.95), pct(0.99), v.back(), 1000.0 / (wsum / worst), g_waitMs / secs, v.size(), secs);
    if (!g_tsv) { g_tsv = open_run_file(L"gfx_frames.tsv", L"w"); if (g_tsv) fprintf(g_tsv, "t_s\tframes\tfps\tp50_ms\tp95_ms\tp99_ms\tmax_ms\tlow1_fps\twait_ms_per_s\tscale\tfps_limit\tvsync\tparticles\tao\n"); }
    if (g_tsv) {
        Opt o = g_opt;
        fprintf(g_tsv, "%.0f\t%zu\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.1f\t%d\t%d\t%d\t%d\t%d\n", ms_since_start() / 1000.0, v.size(), v.size() / secs,
                pct(0.5), pct(0.95), pct(0.99), v.back(), 1000.0 / (wsum / worst), g_waitMs / secs, o.scale, o.fps, o.vsync,
                o.particles, o.ao);
        fflush(g_tsv);
    }
    g_ft.clear(); g_waitMs = 0; g_minuteStart = now;
}

// Test screenshots of the real frame (3D + UI) right before it is shown: a file "gfx_shot.req" in the run folder holds a
// name; the next frame is read back (glReadPixels of the back buffer) and written as <run>\<name>.bmp, then the request
// file is deleted. Costs one stalled frame per shot; nothing happens without the request file.
static std::string g_shotName;
static void check_shot_request() {
    wchar_t p[MAX_PATH]; swprintf_s(p, L"%s\\gfx_shot.req", g_runDir);
    FILE* f = _wfsopen(p, L"rb", _SH_DENYNO);
    if (!f) return;
    char name[128] = {}; size_t n = fread(name, 1, sizeof(name) - 1, f); fclose(f);
    _wremove(p);
    std::string s(name, n);
    while (!s.empty() && (s.back() == '\r' || s.back() == '\n' || s.back() == ' ')) s.pop_back();
    for (char& c : s) if (!isalnum((unsigned char)c) && c != '_' && c != '-') c = '_';
    if (!s.empty()) g_shotName = s;
}
static void check_light_once_request() {                  // gfx_light_once.req: "0" / "1" (see light_once_want)
    wchar_t p[MAX_PATH]; swprintf_s(p, L"%s\\gfx_light_once.req", g_runDir);
    FILE* f = _wfsopen(p, L"rb", _SH_DENYNO);
    if (!f) return;
    char c = 0; fread(&c, 1, 1, f); fclose(f);
    _wremove(p);
    if (c != '0' && c != '1') return;
    InterlockedExchange(&g_loWant, c - '0');
    logf("gfx: light_once %s requested (test)%s", c == '1' ? "on" : "off", light_once_on() ? "" : " - not active (gfx_light_once=0 at start, or its hooks failed)");
}
static void take_shot(HDC dc) {
    RECT rc; HWND w = WindowFromDC(dc);
    if (!w || !GetClientRect(w, &rc)) return;
    int W = rc.right - rc.left, H = rc.bottom - rc.top;
    if (W <= 0 || H <= 0 || W > 16384 || H > 16384) return;
    typedef void (APIENTRY* bindfb_t)(GLenum, GLuint);
    bindfb_t bindFb = (bindfb_t)wglGetProcAddress("glBindFramebuffer");
    GLint prevRead = 0, prevBuf = 0, prevAlign = 0;
    glGetIntegerv(0x8CAA /* GL_READ_FRAMEBUFFER_BINDING */, &prevRead);
    glGetIntegerv(GL_READ_BUFFER, &prevBuf);
    glGetIntegerv(GL_PACK_ALIGNMENT, &prevAlign);
    if (bindFb) bindFb(0x8CA8 /* GL_READ_FRAMEBUFFER */, 0);
    glReadBuffer(GL_BACK);
    glPixelStorei(GL_PACK_ALIGNMENT, 4);
    int stride = W * 3; stride = (stride + 3) & ~3;
    std::vector<uint8_t> px((size_t)stride * H);
    glReadPixels(0, 0, W, H, 0x80E0 /* GL_BGR */, GL_UNSIGNED_BYTE, px.data());   // rows bottom-up = BMP order
    glPixelStorei(GL_PACK_ALIGNMENT, prevAlign);
    glReadBuffer((GLenum)prevBuf);
    if (bindFb) bindFb(0x8CA8, (GLuint)prevRead);
    wchar_t p[MAX_PATH]; swprintf_s(p, L"%s\\%hs.bmp", g_runDir, g_shotName.c_str());
    FILE* f = _wfsopen(p, L"wb", _SH_DENYNO);
    if (!f) return;
    uint8_t h[54] = { 'B', 'M' }; uint32_t size = 54 + (uint32_t)px.size();
    memcpy(h + 2, &size, 4); h[10] = 54; h[14] = 40; memcpy(h + 18, &W, 4); memcpy(h + 22, &H, 4); h[26] = 1; h[28] = 24;
    fwrite(h, 1, 54, f); fwrite(px.data(), 1, px.size(), f); fclose(f);
    logf("gfx: screenshot %s.bmp (%dx%d)", g_shotName.c_str(), W, H);
}

// ---------------------------------------------------------------- client probes (client_probe=1; measurement only)
// A11: RenderTerrain's per-frame update 0xBD8B60 (this) meshes the tiles on its dirty list (+0x200, count +0x210) and
// moves ONE tile from the progressive colour-map queue (+0x248, count +0x250) onto it; it is only registered while
// there is terrain work. A9: the per-entity "update animation" frame callback 0xBC1200 (AnimationController: poses the
// skeleton, moves the bone nodes). Both run on the render thread. Per second -> client_probe.tsv. Installed at start
// only with the switch; nothing is changed.
static const Site kSiteTerrainFrame = { 0xBD8B60, {0x40,0x56,0x48,0x83,0xEC,0x70,0x48,0x8B,0xF1,0xE8,0x0B,0xDC,0x44,0xFF,0x48,0x8B}, 9,
                                        "RenderTerrain frame update (client_probe)" };
static const Site kSiteAnimUpdate = { 0xBC1200, {0x41,0x56,0x48,0x83,0xEC,0x50,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6,
                                      "update animation (client_probe)" };
typedef void (*terrain_frame_t)(void* rt);
typedef void (*anim_update_t)(void* a, void* b, void* c, void* d);
static terrain_frame_t g_terrainOrig;
static anim_update_t g_animOrig;
struct Probe { int64_t terrTicks = 0, terrMax = 0, animTicks = 0, queue = -1, queueMax = 0, dirtyMax = 0; uint32_t terrCalls = 0, animCalls = 0, frames = 0; };
static Probe g_pr;                                         // render thread only
static int64_t g_prStart;
static FILE* g_prTsv;
static void hk_terrain_frame(void* rt) {
    int64_t q = *(int64_t*)((uint8_t*)rt + 0x250), d = *(int64_t*)((uint8_t*)rt + 0x210);
    int64_t t0 = qpc();
    g_terrainOrig(rt);
    int64_t dt = qpc() - t0;
    g_pr.terrCalls++; g_pr.terrTicks += dt; if (dt > g_pr.terrMax) g_pr.terrMax = dt;
    g_pr.queue = q; if (q > g_pr.queueMax) g_pr.queueMax = q; if (d > g_pr.dirtyMax) g_pr.dirtyMax = d;
}
static void hk_anim_update(void* a, void* b, void* c, void* d) {
    int64_t t0 = qpc();
    g_animOrig(a, b, c, d);
    g_pr.animTicks += qpc() - t0; g_pr.animCalls++;
}
static void probe_frame(int64_t now) {
    g_pr.frames++;
    if (!g_prStart) { g_prStart = now; g_pr = Probe(); return; }
    if (now - g_prStart < g_qpf.QuadPart) return;
    double secs = (now - g_prStart) / (double)g_qpf.QuadPart, ms = 1000.0 / g_qpf.QuadPart, fr = g_pr.frames ? g_pr.frames : 1;
    if (!g_prTsv) {
        g_prTsv = open_run_file(L"client_probe.tsv", L"w");
        if (g_prTsv) fprintf(g_prTsv, "t_s\tfps\tterrain_frames\tterrain_ms_per_s\tterrain_ms_per_frame\tterrain_max_ms\tqueue_tiles\tqueue_max\tdirty_max\tanim_calls_per_frame\tanim_ms_per_s\tanim_ms_per_frame\n");
    }
    if (g_prTsv) {
        fprintf(g_prTsv, "%.0f\t%.1f\t%u\t%.2f\t%.3f\t%.2f\t%lld\t%lld\t%lld\t%.1f\t%.1f\t%.3f\n", ms_since_start() / 1000.0, g_pr.frames / secs,
                g_pr.terrCalls, g_pr.terrTicks * ms / secs, g_pr.terrTicks * ms / fr, g_pr.terrMax * ms, g_pr.queue, g_pr.queueMax, g_pr.dirtyMax,
                g_pr.animCalls / fr, g_pr.animTicks * ms / secs, g_pr.animTicks * ms / fr);
        fflush(g_prTsv);
    }
    g_pr = Probe(); g_prStart = now;
}

static void (*g_onSecond)();                               // geo_cache.h (geo_cache_evict): once a second on the render thread, between frames
static BOOL WINAPI hk_SwapBuffers(HDC dc) {
    if (!g_renderTid) g_renderTid = GetCurrentThreadId();   // the native sampler's client mode (native_prof_client=1)
    int64_t now = qpc();
    if (now - g_lastPoll > g_qpf.QuadPart) {
        g_lastPoll = now; poll_settings();                  // (returns at once with SHEXP_NO_USER_SETTINGS=1)
        if (g_feat.gfxDiag) { check_shot_request(); if (g_feat.gfxLightOnce) check_light_once_request(); }
        if (g_onSecond) g_onSecond();
    }
    if (!g_shotName.empty()) { take_shot(dc); g_shotName.clear(); }
    if (g_reload && !g_disabled && InterlockedExchange(&g_reload, 0)) reload_changed("settings changed");
    if (g_vpFixScale < 100) {                                 // a scaled pipeline is loaded: icons need the size fix
        if (!g_commitTried) ensure_commit_hook();
        // the window size every frame (was once a second: after a resize the icons were wrong for up to 1 s; pre-beta
        // review item 13). WindowFromDC only when the DC changes; GetClientRect is a cheap user32 read.
        static HDC s_dc; static HWND s_wnd;
        if (dc != s_dc) { s_dc = dc; s_wnd = WindowFromDC(dc); }
        RECT rc;
        if (s_wnd && GetClientRect(s_wnd, &rc) && rc.right > 0 && rc.bottom > 0) { g_winW = rc.right; g_winH = rc.bottom; }
    }
    if (g_checkFrames > 0 && --g_checkFrames == 0) {      // did Horde load our material and shaders, and compile them?
        int ml, sl; int mf = resource_state("stonehearth_expanded_post.material", ml), sf = resource_state("shaders/stonehearth_expanded/", sl);
        std::string bad; int failed = our_shaders_failed(bad);
        if (mf && ml == mf && sf && sl == sf && !failed) logf("gfx: our material and %d shader(s) are loaded and compiled", sl);
        else {
            if (failed) logf("gfx: %d of our shader(s) did not compile (first: %s; the driver rejected the GLSL) -> back to the stock pipeline", failed, bad.c_str());
            else logf("gfx: our material (%d/%d loaded) or shaders (%d/%d loaded) did not load -> back to the stock pipeline", ml, mf, sl, sf);
            g_disabled = true;
            reload_changed("fallback to stock");
        }
    }
    AcquireSRWLockShared(&g_lock); Opt o = g_opt; ReleaseSRWLockShared(&g_lock);
    if (o.vsync != g_applied.vsync) { g_applied.vsync = o.vsync; apply_vsync(o); }
    if (o.particles != g_applied.particles) {
        static const LONG kPct[4] = { 100, 50, 25, 0 };
        if (o.particles) ensure_spawn_hook();
        g_applied.particles = o.particles; InterlockedExchange(&g_particlePct, kPct[o.particles]);
        logf("gfx: particles %ld %%%s", kPct[o.particles], (g_spawnOrig || !o.particles) ? "" : " (spawn hook missing: no effect)");
    }
    if (o.fps != g_applied.fps) {
        g_applied.fps = o.fps; g_next = 0;
        logf("gfx: frame limiter %s", o.fps ? (std::to_string(o.fps) + " FPS").c_str() : "off");
    }
    const bool lod0Hooked = g_lod0Hooked;
    const LONG lod0Now = o.lod0 && lod0Hooked ? 1 : 0;      // distant detail: read by client_perf.h's draw hooks (this thread)
    if (o.lod0 != g_applied.lod0 || lod0Now != g_lod0) {    // the second part: the hooks went in after the option was read
        g_applied.lod0 = o.lod0; InterlockedExchange(&g_lod0, lod0Now);
        logf("gfx: distant detail %s", !o.lod0 ? "as the game draws it (LOD 0 near, LOD 1 far)" :
             lod0Hooked ? "full (LOD 0 at every distance)" : "full wanted, its hooks are not in yet: applied once they are");
    }
    int fps = o.fps;                                        // the limit for this frame
    if (g_menuCapOk) {                                      // screens tracked (and logged) also with menu_fps=0, for comparisons
        int scr = ui_screen();
        bool menu = g_feat.menuFps > 0 && (scr == 0 || scr == 2 || scr == 3);
        if (menu && (fps == 0 || fps > g_feat.menuFps)) fps = g_feat.menuFps;
        if (scr != g_menuScreen) {                          // a screen change (rare): one line, with the screen before
            double secs = g_menuSince ? (now - g_menuSince) / (double)g_qpf.QuadPart : 0;
            char before[96] = "";
            if (g_menuScreen >= -1 && secs > 0)
                snprintf(before, sizeof(before), " (the screen before: %lld frames in %.1f s = %.0f FPS)", (long long)g_menuFrames, secs, g_menuFrames / secs);
            const std::string what = menu ? "frames capped at " + std::to_string(fps) + " FPS"
                                           : o.fps ? "the player's limit (" + std::to_string(o.fps) + " FPS)" : std::string("no frame cap");
            logf("gfx: UI screen %s: %s%s", scr >= 0 ? kScreenNames[scr] : "unknown", what.c_str(), before);
            g_menuScreen = scr; g_menuSince = now; g_menuFrames = 0; g_next = 0;
        }
        g_menuFrames++;
    }
    if (fps > 0) {
        int64_t period = g_qpf.QuadPart / fps;
        if (g_next == 0 || now > g_next + period) g_next = now;   // first frame, or more than a frame late: no catch-up burst
        else { wait_until(g_next); g_waitMs += (qpc() - now) * 1000.0 / g_qpf.QuadPart; }
        g_next += period;
    }
    BOOL r = p_SwapBuffers(dc);
    if (g_terrainOrig || g_animOrig) probe_frame(qpc());
    if (g_feat.gfxDiag) {                                    // frame statistics (gfx_frames.tsv, hook.log) for test runs only
        int64_t t = qpc();
        if (g_lastSwap) g_ft.push_back((float)((t - g_lastSwap) * 1000.0 / g_qpf.QuadPart));
        g_lastSwap = t;
        if (!g_minuteStart) g_minuteStart = t;
        else if (t - g_minuteStart >= 10 * g_qpf.QuadPart) minute_stats(t);
    }
    return r;
}

// ---------------------------------------------------------------- install
static void* follow_thunk(void* p) {                    // E9 rel32 thunks in front of the real function
    uint8_t* b = (uint8_t*)p;
    for (int i = 0; i < 3 && b[0] == 0xE9; i++) b = b + 5 + *(int32_t*)(b + 1);
    return b;
}
// Part 1, as early as possible (stonehearth_expanded.cpp init_thread, before mh_early's 3 s wait and before every other hook):
// the settings and the PipelineResource vtable. The engine loads forward_postprocess.pipeline about 5 s after start;
// with mh_early=1 the rest of the hook installs ~5.6 s after start, so a vtable hook installed with the rest missed
// that load (WARNING below) and the high-quality pipeline could never be built or rebuilt with our options
// (playtest.md note 11). The vtable write is a data write, safe at any time; hk_load only needs g_opt.
static int g_pipeHooked;                                    // 0 = not tried, 1 = hooked, -1 = refused
static bool install_pipeline(uint8_t* eng) {
    if (g_pipeHooked) return g_pipeHooked > 0;
    g_pipeHooked = -1;
    g_eng = eng;
    // settings file: the game's root (one level above x64\)
    wchar_t exe[MAX_PATH]; GetModuleFileNameW(nullptr, exe, MAX_PATH);
    std::wstring dir(exe); dir = dir.substr(0, dir.find_last_of(L"\\/"));
    if (dir.size() > 4 && _wcsicmp(dir.c_str() + dir.size() - 4, L"\\x64") == 0) dir.resize(dir.size() - 4);
    g_settingsPath = dir + L"\\user_settings.json";
    wchar_t env[8] = {};
    g_noUser = GetEnvironmentVariableW(L"SHEXP_NO_USER_SETTINGS", env, 8) && env[0] == L'1';
    if (g_noUser) { g_opt = Opt(); apply_overrides(g_opt); logf("gfx: SHEXP_NO_USER_SETTINGS=1: the player's graphics settings are not used (defaults + gfx_* overrides only)"); }
    else if (!read_settings(g_opt, false)) { g_opt = Opt(); apply_overrides(g_opt); logf("gfx: %ls not readable yet: options off until it is", g_settingsPath.c_str()); }
    else { WIN32_FILE_ATTRIBUTE_DATA a; if (GetFileAttributesExW(g_settingsPath.c_str(), GetFileExInfoStandard, &a)) { g_settingsTime = a.ftLastWriteTime; g_haveFile = true; } }
    log_opt("start:", g_opt);

    // pipeline load: vtable slot 4 of Horde3D::PipelineResource
    void** vt = (void**)(eng + kRvaPipeVtbl);
    if (follow_thunk(vt[4]) != eng + kRvaPipeLoad) { logf("gfx: REFUSED: PipelineResource vtable slot 4 is not load()"); return false; }
    DWORD old;
    if (!VirtualProtect(&vt[4], sizeof(void*), PAGE_READWRITE, &old)) return false;
    g_origLoad = (pipe_load_t)vt[4];
    InterlockedExchangePointer(&vt[4], (void*)hk_load);
    VirtualProtect(&vt[4], sizeof(void*), old, &old);
    if (VirtualProtect(&vt[0], sizeof(void*), PAGE_READWRITE, &old)) {   // forget the resource when the engine deletes it
        g_origDtor = (pipe_dtor_t)vt[0];
        InterlockedExchangePointer(&vt[0], (void*)hk_dtor);
        VirtualProtect(&vt[0], sizeof(void*), old, &old);
    }
    if (g_feat.gfxLightOnce) {                            // ShaderStateResource load + dtor (gfx_light_once): dtor first,
        void** sv = (void**)(eng + kRvaStateVtbl);        // a pointer we could not see freed is never used
        if (follow_thunk(sv[4]) != eng + kRvaStateLoad || follow_thunk(sv[0]) != eng + kRvaStateDtor)
            logf("gfx: light_once: REFUSED: ShaderStateResource vtable slots 0 / 4 are not dtor / load()");
        else if (VirtualProtect(&sv[0], sizeof(void*), PAGE_READWRITE, &old)) {
            g_origStateDtor = (pipe_dtor_t)sv[0];
            InterlockedExchangePointer(&sv[0], (void*)hk_state_dtor);
            VirtualProtect(&sv[0], sizeof(void*), old, &old);
            if (VirtualProtect(&sv[4], sizeof(void*), PAGE_READWRITE, &old)) {
                g_origStateLoad = (pipe_load_t)sv[4];
                InterlockedExchangePointer(&sv[4], (void*)hk_state_load);
                VirtualProtect(&sv[4], sizeof(void*), old, &old);
                g_loHooked = true;
            }
        }
        logf("gfx: light_once: state load / dtor hooks %s", g_loHooked ? "installed" : "NOT installed: off");
    }
    // the pipeline may already be loaded (hook injected late): then options apply after the next load / restart
    int loaded; if (resource_state("forward_postprocess.pipeline", loaded) && loaded)
        logf("gfx: WARNING the pipeline was loaded before the hook: render options apply after a restart");
    FILETIME cr, ex, ke, us, now;
    double ageMs = -1;
    if (GetProcessTimes(GetCurrentProcess(), &cr, &ex, &ke, &us)) {
        GetSystemTimeAsFileTime(&now);
        ageMs = (double)(((ULARGE_INTEGER&)now).QuadPart - ((ULARGE_INTEGER&)cr).QuadPart) / 1e4;
    }
    logf("gfx: pipeline load hook installed %.0f ms after process start", ageMs);
    g_pipeHooked = 1;
    return true;
}

// Part 2, with the rest of the hook: timer, SwapBuffers / wglGetProcAddress, particles, icon size, settings screen.
static bool install(uint8_t* eng, HMODULE engMod) {
    if (!install_pipeline(eng)) return false;              // normally done already, at the start of init_thread
    g_applied.fps = 0; g_applied.vsync = -1;               // nothing changed by us yet
    g_timer = CreateWaitableTimerExW(nullptr, nullptr, 0x00000002 /* CREATE_WAITABLE_TIMER_HIGH_RESOLUTION */, TIMER_ALL_ACCESS);
    if (!g_timer) { g_timer = CreateWaitableTimerExW(nullptr, nullptr, 0, TIMER_ALL_ACCESS); timeBeginPeriod(1); }

    bool sw = patch_iat(engMod, "GDI32.dll", "SwapBuffers", (void*)hk_SwapBuffers, (void**)&p_SwapBuffers);
    bool gp = patch_iat(engMod, "OPENGL32.dll", "wglGetProcAddress", (void*)hk_wglGetProcAddress, (void**)&p_wglGetProcAddress);
    if (g_opt.particles) {                                // effective from the first frame
        static const LONG kPct[4] = { 100, 50, 25, 0 };
        ensure_spawn_hook();
        g_applied.particles = g_opt.particles; g_particlePct = kPct[g_opt.particles];
    }
    if (g_opt.scale < 100) ensure_commit_hook();          // the saved render scale applies from the first frame
    if (g_feat.clientProbe) {                             // measurement only (before the render thread runs either function)
        install_hook(eng + kSiteTerrainFrame.rva, kSiteTerrainFrame.expect, kSiteTerrainFrame.stolen, (void*)hk_terrain_frame, kSiteTerrainFrame.name, (void**)&g_terrainOrig);
        install_hook(eng + kSiteAnimUpdate.rva, kSiteAnimUpdate.expect, kSiteAnimUpdate.stolen, (void*)hk_anim_update, kSiteAnimUpdate.name, (void**)&g_animOrig);
        logf("gfx: client_probe: terrain frame update %s, update animation %s -> client_probe.tsv", g_terrainOrig ? "ON" : "MISSING", g_animOrig ? "ON" : "MISSING");
    }
    brand::g_gfxCmd = ui_cmd;
    g_menuCapOk = menu_cap_check(eng);                      // (the screen is tracked and logged also with menu_fps=0)
    if (!g_menuCapOk)
        logf("gfx: menu_fps=%d: NOT applied (SetUIScreen 0x238D90 or the screen-name table 0x23F30F8 is not the expected one: other engine build?)", g_feat.menuFps);
    else if (g_feat.menuFps > 0)
        logf("gfx: menu_fps=%d: title / loading / mod sync screens capped at %d FPS (the game screen never; Client+0x5FC)", g_feat.menuFps, g_feat.menuFps);
    else logf("gfx: menu_fps=0: no title / loading screen cap (screens still logged)");
    logf("gfx: hooks: pipeline load %s, SwapBuffers %s, wglGetProcAddress %s, %s timer; particle hook %s, icon-size hook %s%s",
         "ON", sw ? "ON" : "MISSING", gp ? "ON" : "MISSING", g_timer ? "high-resolution" : "no",
         g_spawnOrig ? "ON" : "on first use", g_commitOrig ? "ON" : "on first use", g_feat.gfxDiag ? "; gfx_diag: frame statistics + test screenshots" : "");
    return sw;
}

}   // namespace gfx

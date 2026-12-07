// name_bubble.h - name_bubble (features.ini; 0 = off, nothing installed; 1 = on): the hearthling name labels of the names
// hotkey (Public release 1.0 item 7) in a modified conversation bubble, in Stonehearth's own font (user 2026-12-04).
// docs\name_bubbles.md has the RE notes; the font: launcher\src\GenFont.cs; the shader: patches\smod_new\...\fonts.
//   - The engine's text labels (RenderNode:add_text_node) all get one material and font, chosen inside
//     h3dAddHudTextNode 0x1230A80 (fonts/toast_text.material.json + fonts/fontdinerdotcom_huggable_regular_20.xml),
//     which passes them to HudTextNodeTpl::HudTextNodeTpl 0x122DF70 (this, name, std::string* text, Resource** material,
//     Resource** font). That constructor is hooked: a text starting with byte 1 (names_client.lua marks its labels so)
//     loses the byte and gets our material and font (fonts/shexp_name_bubble.material.json / .xml, added once with
//     h3dAddResource 0x12309D0, then by handle through the resource manager 0x123F430); the engine's reference counts
//     (Resource +0x58) stay balanced: our resource +1, the stock one -1 in the caller's slots. Every other label (rulers,
//     mining sizes, ACE's overlays) is never touched.
//   - Our resources not loaded (e.g. an archive without them): the byte is still removed and the label keeps the stock
//     font. Without this hook (switch off, no hook) the stock font has no glyph for bytes 1-4 (zero width, nothing
//     drawn): the plain stock label, as before.
//   - Install: every prologue it calls or hooks is compared with build 1.1.0.949 first; any difference -> OFF.
// Counters: hook.log at the first marked label and once a minute when they change; summary.txt rows name_bubble_*.
// Runs on the thread that makes text labels (the client's render thread), like the engine's own h3dAddResource calls.
// Included by stonehearth_expanded.cpp after install_hook() / logf().
#pragma once

namespace nbub {
struct Spec { uint32_t rva; uint8_t expect[16]; uint8_t stolen; const char* name; };
// HudTextNodeTpl::HudTextNodeTpl: mov [rsp+20h],r9 / mov [rsp+18h],r8 / mov [rsp+8],rcx (15 bytes, no RIP-relative) / push rsi
static const Spec kTplCtor = { 0x122DF70, { 0x4C, 0x89, 0x4C, 0x24, 0x20, 0x4C, 0x89, 0x44, 0x24, 0x18, 0x48, 0x89, 0x4C, 0x24, 0x08, 0x56 },
                               15, "HudTextNodeTpl::ctor (name_bubble)" };
// h3dAddResource(int type, const char* name, int flags) -> handle (calls ResourceManager::addResource, which loads it)
static const Spec kAddRes = { 0x12309D0, { 0x48, 0x89, 0x5C, 0x24, 0x08, 0x57, 0x48, 0x83, 0xEC, 0x30, 0x41, 0x8B, 0xD8, 0x8B, 0xF9, 0x48 },
                              0, "h3dAddResource" };
// ResourceManager: handle -> Resource* (0 for a bad handle); the manager pointer lives at 0x3965A78
static const Spec kResolve = { 0x123F430, { 0x48, 0x89, 0x5C, 0x24, 0x08, 0x48, 0x8B, 0xD9, 0x89, 0x54, 0x24, 0x10, 0x48, 0xB9, 0xB3, 0x01 },
                               0, "ResourceManager::resolve" };
static const uint32_t kRvaResMgr = 0x3965A78;
static const int kTypeMaterial = 4, kTypeFont = 15;      // the types h3dAddHudTextNode adds
static const char* const kMaterial = "fonts/shexp_name_bubble.material.json";
static const char* const kFont = "fonts/shexp_name_bubble.xml";
static const char kMarker = '\x01';

typedef void* (*tpl_ctor_fn)(void* self, void* name, uint8_t* text, int64_t* material, int64_t* font);
typedef int (*add_res_fn)(int type, const char* name, int flags);
typedef int64_t (*resolve_fn)(void* mgr, int handle);

// MSVC std::string: 16-byte buffer or pointer at +0, size +0x10, capacity +0x18 (pointer when capacity > 15)
static inline char* str_data(uint8_t* s) { return *(uint64_t*)(s + 0x18) > 15 ? *(char**)s : (char*)s; }
// remove a leading marker in place; true if there was one
static inline bool strip_marker(uint8_t* s) {
    uint64_t n = *(uint64_t*)(s + 0x10);
    char* d = str_data(s);
    if (n < 1 || d[0] != kMarker) return false;
    memmove(d, d + 1, (size_t)(n - 1));
    d[n - 1] = 0;
    *(uint64_t*)(s + 0x10) = n - 1;
    return true;
}
// put `res` into the caller's slot, keeping the engine's counts: the slot held one reference
static inline void swap_res(int64_t* slot, int64_t res) {
    const int64_t old = *slot;
    if (old == res) return;
    *(int32_t*)(res + 0x58) += 1;
    if (old) *(int32_t*)(old + 0x58) -= 1;
    *slot = res;
}
}

static nbub::tpl_ctor_fn g_nbTplOrig;
static nbub::add_res_fn g_nbAdd;
static nbub::resolve_fn g_nbResolve;
static void** g_nbMgr;
static int g_nbMatH = -1, g_nbFontH = -1;                  // -1: not added yet
static bool g_nbOn;
static volatile LONG64 g_nbLabels, g_nbStockFont, g_nbLogged;

static int64_t nb_res(int handle) {
    if (handle <= 0 || !*g_nbMgr) return 0;
    const int64_t r = g_nbResolve(*g_nbMgr, handle);
    return r && *(const uint8_t*)(r + 0x60) ? r : 0;      // +0x60: loaded (h3dIsResLoaded)
}

static void* hk_nb_tpl(void* self, void* name, uint8_t* text, int64_t* material, int64_t* font) {
    if (text && nbub::strip_marker(text)) {
        if (g_nbMatH < 0) {                                // the first marked label: add ours (loads them)
            g_nbMatH = g_nbAdd(nbub::kTypeMaterial, nbub::kMaterial, 0);
            g_nbFontH = g_nbAdd(nbub::kTypeFont, nbub::kFont, 0);
        }
        const int64_t m = nb_res(g_nbMatH), f = nb_res(g_nbFontH);
        if (m && f && material && font) { nbub::swap_res(material, m); nbub::swap_res(font, f); g_nbLabels++; }
        else g_nbStockFont++;
        if (!g_nbLogged) {
            g_nbLogged = 1;
            logf("name_bubble: first marked label: material %s (handle %d), font %s (handle %d) -> %s", nbub::kMaterial, g_nbMatH,
                 nbub::kFont, g_nbFontH, m && f ? "the bubble font" : "NOT LOADED, the stock font");
        }
    }
    return g_nbTplOrig(self, name, text, material, font);
}

static void nb_install(uint8_t* eng) {
    if (!g_feat.nameBubble) { logf("name_bubble: off (name labels keep the game's text font)"); return; }
    for (const nbub::Spec* s : { &nbub::kAddRes, &nbub::kResolve }) {
        if (memcmp(eng + s->rva, s->expect, 16) != 0) { logf("REFUSED name_bubble: %s differs from build 1.1.0.949 -> OFF", s->name); return; }
    }
    g_nbAdd = (nbub::add_res_fn)(eng + nbub::kAddRes.rva);
    g_nbResolve = (nbub::resolve_fn)(eng + nbub::kResolve.rva);
    g_nbMgr = (void**)(eng + nbub::kRvaResMgr);
    const nbub::Spec& t = nbub::kTplCtor;
    g_nbOn = install_hook(eng + t.rva, t.expect, t.stolen, (void*)hk_nb_tpl, t.name, (void**)&g_nbTplOrig) != nullptr;
    logf("name_bubble (name labels in the bubble font, marked by names_client.lua): %s", g_nbOn ? "ON" : "OFF (the hook failed)");
}

static void nb_log() {                                     // snapshot thread, once a minute
    static LONG64 lastL = -1, lastS = -1;
    if (!g_nbOn || (g_nbLabels == lastL && g_nbStockFont == lastS)) return;
    lastL = g_nbLabels; lastS = g_nbStockFont;
    logf("name_bubble: %lld labels in the bubble font, %lld kept the stock font (ours not loaded)", (long long)lastL, (long long)lastS);
}

static void nb_summary(FILE* f) {                          // summary.txt rows (nothing when off)
    if (!g_nbOn) return;
    fprintf(f, "name_bubble\t1\nname_bubble_labels\t%lld\nname_bubble_stock_font\t%lld\nname_bubble_loaded\t%d\n",
            (long long)g_nbLabels, (long long)g_nbStockFont, g_nbMatH > 0 && g_nbFontH > 0 ? 1 : 0);
}

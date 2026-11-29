// base_hash.h - base_hash_same=1 (default on): Expanded's own load gate and "Different Mods" window treat a save's
// radiant / stonehearth hash as the same mod when the save was made with the player's own stock archive or with one of
// our patched builds the launcher installed - and only while the loaded archive is exactly the one the launcher
// installed. Saves and multiplayer joins keep the real hashes (coordinator decision 2026-11-22, option B;
// docs\base_hash_same.md).
//
// Where the hashes come from (decompile; docs\base_hash_same.md section 1):
//   - the engine's hash of a .smod is SHA-256 of the whole file (0x70F3F0); saves store it in server_metadata.json
//     (mods.mods.<name>.hash).
//   - load gate radiant:saved_mods_match_loaded_game = 0x75E6F0: per saved mod, `call 0x1BEF60` (std::string ==) at
//     0x75F26A compares the loaded module's hash (ResourceManager 0x7189D0 + 0x58 map) with the save's "hash"; unequal ->
//     log "Installed mods and saved mods list have different hashes for X" and reason "different_mods". Only that one
//     call is redirected (patch_call); the gate's other checks (missing, disabled, modType, mod order) are untouched.
//   - the window (stonehearth/ui/shell/load_match_mods/load_match_mods.js) compares the same two values in JS; our
//     patched copy asks GET /stonehearth/ui/stonehearth_expanded_hook/hashsame/<mod>/<saved>/<loaded> -> "1" / "0" (brand.h
//     dispatcher). Without the hook that request fails and the window is stock.
//   - the multiplayer join check (0x1F7010) is NOT touched.
//
// What counts as "same" (rule per base package, from the launcher's own records; nothing is guessed):
//   loaded hash == install.json Files[Rel = mods\<mod>.smod].OursSha   (exact-file condition: the archive the engine
//                                                                      hashed is the patched build the launcher installed)
//   and saved hash == payload.json Smods[Mod = <mod>].BaseSha256       (the stock archive the launcher checked) -> 1
//    or saved hash in install.json ...KnownOurs (every patched build the launcher ever installed there)      -> 2
// Files: <game>\stonehearth_expanded\install.json (or install.json.bak) and <game>\stonehearth_expanded\payload\payload.json. No files, no rules:
// the dev copy (smods baked by tools\smod_patch.ps1, no launcher) keeps the stock behaviour.
//
// The decision part below is self-contained (offline test native\test\base_hash_test.cpp); the engine part is guarded
// by BASEHASH_OFFLINE.
#pragma once
#include <string>
#include <vector>
#include <utility>
#include <cstring>
#include <cstdio>
#include <cstdint>

namespace basehash {

// ---- minimal JSON reader (the launcher writes these files with JavaScriptSerializer: plain JSON, \uXXXX escapes)
struct JV {
    enum T { Null, Bool, Num, Str, Arr, Obj } t = Null;
    std::string s;                                    // Str (UTF-8), Num (as written), Bool ("true" / "false")
    std::vector<JV> a;                                // Arr
    std::vector<std::pair<std::string, JV>> o;        // Obj
    const JV* get(const char* k) const {
        if (t != Obj) return nullptr;
        for (auto& kv : o) if (kv.first == k) return &kv.second;
        return nullptr;
    }
    const char* str(const char* k) const { const JV* v = get(k); return v && v->t == Str ? v->s.c_str() : nullptr; }
};
struct JP {
    const char* p; const char* e; int depth = 0;
    void ws() { while (p < e && (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n')) p++; }
    static void put_utf8(std::string& out, unsigned c) {
        if (c < 0x80) out += (char)c;
        else if (c < 0x800) { out += (char)(0xC0 | (c >> 6)); out += (char)(0x80 | (c & 0x3F)); }
        else if (c < 0x10000) { out += (char)(0xE0 | (c >> 12)); out += (char)(0x80 | ((c >> 6) & 0x3F)); out += (char)(0x80 | (c & 0x3F)); }
        else { out += (char)(0xF0 | (c >> 18)); out += (char)(0x80 | ((c >> 12) & 0x3F)); out += (char)(0x80 | ((c >> 6) & 0x3F)); out += (char)(0x80 | (c & 0x3F)); }
    }
    bool hex4(unsigned& v) {
        if (e - p < 4) return false; v = 0;
        for (int i = 0; i < 4; i++) { char c = *p++; v <<= 4;
            if (c >= '0' && c <= '9') v |= c - '0'; else if (c >= 'a' && c <= 'f') v |= c - 'a' + 10; else if (c >= 'A' && c <= 'F') v |= c - 'A' + 10; else return false; }
        return true;
    }
    bool string(std::string& out) {
        if (p >= e || *p != '"') return false; p++;
        while (p < e && *p != '"') {
            if (*p != '\\') { out += *p++; continue; }
            if (++p >= e) return false;
            char c = *p++;
            switch (c) {
                case '"': out += '"'; break; case '\\': out += '\\'; break; case '/': out += '/'; break;
                case 'b': out += '\b'; break; case 'f': out += '\f'; break; case 'n': out += '\n'; break;
                case 'r': out += '\r'; break; case 't': out += '\t'; break;
                case 'u': { unsigned v; if (!hex4(v)) return false;
                    if (v >= 0xD800 && v < 0xDC00 && e - p >= 6 && p[0] == '\\' && p[1] == 'u') {
                        const char* save = p; p += 2; unsigned lo;
                        if (hex4(lo) && lo >= 0xDC00 && lo < 0xE000) v = 0x10000 + ((v - 0xD800) << 10) + (lo - 0xDC00); else p = save;
                    }
                    put_utf8(out, v); break; }
                default: return false;
            }
        }
        if (p >= e) return false;
        p++; return true;
    }
    bool value(JV& v) {
        ws(); if (p >= e || ++depth > 64) return false;
        bool ok = true;
        if (*p == '{') {
            v.t = JV::Obj; p++; ws();
            if (p < e && *p == '}') p++;
            else for (;;) {
                std::pair<std::string, JV> kv; ws();
                if (!string(kv.first)) { ok = false; break; }
                ws(); if (p >= e || *p != ':') { ok = false; break; } p++;
                if (!value(kv.second)) { ok = false; break; }
                v.o.push_back(std::move(kv)); ws();
                if (p < e && *p == ',') { p++; continue; }
                if (p < e && *p == '}') { p++; break; }
                ok = false; break;
            }
        } else if (*p == '[') {
            v.t = JV::Arr; p++; ws();
            if (p < e && *p == ']') p++;
            else for (;;) {
                JV x; if (!value(x)) { ok = false; break; }
                v.a.push_back(std::move(x)); ws();
                if (p < e && *p == ',') { p++; continue; }
                if (p < e && *p == ']') { p++; break; }
                ok = false; break;
            }
        } else if (*p == '"') { v.t = JV::Str; ok = string(v.s); }
        else if (e - p >= 4 && !memcmp(p, "true", 4)) { v.t = JV::Bool; v.s = "true"; p += 4; }
        else if (e - p >= 5 && !memcmp(p, "false", 5)) { v.t = JV::Bool; v.s = "false"; p += 5; }
        else if (e - p >= 4 && !memcmp(p, "null", 4)) { v.t = JV::Null; p += 4; }
        else if (*p == '-' || (*p >= '0' && *p <= '9')) {
            v.t = JV::Num; const char* b = p;
            while (p < e && (*p == '-' || *p == '+' || *p == '.' || *p == 'e' || *p == 'E' || (*p >= '0' && *p <= '9'))) p++;
            v.s.assign(b, p - b);
        } else ok = false;
        depth--;
        return ok;
    }
};
static bool parse(const std::string& text, JV& out) {
    size_t skip = text.size() >= 3 && (uint8_t)text[0] == 0xEF && (uint8_t)text[1] == 0xBB && (uint8_t)text[2] == 0xBF ? 3 : 0;
    JP jp{ text.data() + skip, text.data() + text.size() };
    if (!jp.value(out)) return false;
    jp.ws(); return jp.p == jp.e;
}

// ---- rules
static bool is_hex64(const char* s, size_t n) {
    if (!s || n != 64) return false;
    for (size_t i = 0; i < n; i++) { char c = s[i]; if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) return false; }
    return true;
}
static std::string upper(const char* s, size_t n) {
    std::string r(s, n); for (auto& c : r) if (c >= 'a' && c <= 'f') c = (char)(c - 32); return r;
}
struct Rule {
    std::string mod;                  // "radiant" / "stonehearth"
    std::string cur;                  // install.json OursSha: the patched build installed now (upper-case hex)
    std::string stock;                // payload.json BaseSha256: the player's stock archive the launcher checked
    std::vector<std::string> older;   // install.json KnownOurs without cur: earlier patched builds installed there
};
static const char* const kBaseMods[] = { "radiant", "stonehearth" };

// Rules from the launcher's install.json + installed payload.json text. `note` gets one line per base package.
static std::vector<Rule> build_rules(const std::string& installJson, const std::string& payloadJson, std::string* note) {
    std::vector<Rule> out;
    JV inst, pay;
    if (!parse(installJson, inst) || inst.t != JV::Obj) { if (note) *note += "install.json unreadable; "; return out; }
    if (!parse(payloadJson, pay) || pay.t != JV::Obj) { if (note) *note += "payload.json unreadable; "; return out; }
    const JV* files = inst.get("Files"); const JV* smods = pay.get("Smods");
    for (const char* mod : kBaseMods) {
        std::string rel = std::string("mods\\") + mod + ".smod";
        const JV* rec = nullptr; const JV* spec = nullptr;
        if (files && files->t == JV::Arr)
            for (auto& f : files->a) { const char* r = f.str("Rel"); if (r && _stricmp(r, rel.c_str()) == 0) { rec = &f; break; } }
        if (smods && smods->t == JV::Arr)
            for (auto& s : smods->a) { const char* m = s.str("Mod"); if (m && _stricmp(m, mod) == 0) { spec = &s; break; } }
        const char* cur = rec ? rec->str("OursSha") : nullptr;
        const char* stock = spec ? spec->str("BaseSha256") : nullptr;
        if (!cur || !is_hex64(cur, strlen(cur)) || !stock || !is_hex64(stock, strlen(stock))) {
            if (note) { *note += mod; *note += !rec ? ": no install record; " : !cur ? ": not installed; " : !spec ? ": not in the payload; " : ": bad hash; "; }
            continue;
        }
        Rule r; r.mod = mod; r.cur = upper(cur, 64); r.stock = upper(stock, 64);
        if (r.cur == r.stock) { if (note) { *note += mod; *note += ": installed = stock; "; } continue; }   // nothing patched: stock rules apply
        if (const JV* k = rec->get("KnownOurs"))
            if (k->t == JV::Arr) for (auto& x : k->a)
                if (x.t == JV::Str && is_hex64(x.s.c_str(), x.s.size())) {
                    std::string h = upper(x.s.c_str(), 64);
                    if (h != r.cur && h != r.stock) {
                        bool dup = false; for (auto& o : r.older) dup = dup || o == h;
                        if (!dup) r.older.push_back(h);
                    }
                }
        if (note) {
            char b[200]; sprintf_s(b, "%s: installed build %.8s, same as stock %.8s + %zu earlier build(s); ", mod, r.cur.c_str(), r.stock.c_str(), r.older.size());
            *note += b;
        }
        out.push_back(std::move(r));
    }
    return out;
}

// 0 = not the same; 1 = the save has the player's stock archive's hash; 2 = an earlier patched build the launcher
// installed. Only when `loaded` is exactly the patched build installed now. Case-insensitive hex.
static int same(const std::vector<Rule>& rules, const char* loaded, size_t nl, const char* saved, size_t ns, const Rule** which) {
    if (which) *which = nullptr;
    if (!is_hex64(loaded, nl) || !is_hex64(saved, ns)) return 0;
    std::string L = upper(loaded, nl), S = upper(saved, ns);
    for (auto& r : rules) {
        if (L != r.cur) continue;
        if (which) *which = &r;
        if (S == r.stock) return 1;
        for (auto& o : r.older) if (S == o) return 2;
        return 0;
    }
    return 0;
}

// the window's question: "/stonehearth/ui/stonehearth_expanded_hook/hashsame/<mod>/<saved>/<loaded>" -> same() for that mod only
static const char kUiPrefix[] = "/stonehearth/ui/stonehearth_expanded_hook/hashsame/";
static int ui_decide(const std::vector<Rule>& rules, const char* path, size_t n, const Rule** which, const char** savedOut) {
    if (which) *which = nullptr;
    if (savedOut) *savedOut = nullptr;
    if (n <= sizeof(kUiPrefix) - 1 || memcmp(path, kUiPrefix, sizeof(kUiPrefix) - 1) != 0) return 0;
    const char* p = path + sizeof(kUiPrefix) - 1; const char* e = path + n;
    const char* s1 = (const char*)memchr(p, '/', e - p); if (!s1) return 0;
    const char* s2 = (const char*)memchr(s1 + 1, '/', e - s1 - 1); if (!s2) return 0;
    std::string mod(p, s1 - p);
    const char* saved = s1 + 1; size_t ns = s2 - saved; const char* loaded = s2 + 1; size_t nl = e - loaded;
    const Rule* w; int how = same(rules, loaded, nl, saved, ns, &w);
    if (!how || !w || _stricmp(w->mod.c_str(), mod.c_str()) != 0) return 0;
    if (which) *which = w;
    if (savedOut) *savedOut = saved;
    return how;
}

#ifndef BASEHASH_OFFLINE
// ---- engine part
static std::vector<Rule> g_rules;                    // built once in install(), read-only afterwards
static uint8_t* g_eng;
typedef uint64_t (*streq_t)(uint64_t a, uint64_t b);
static streq_t g_streq;                              // engine 0x1BEF60: bool std::string::operator==(a, b) (AL)
static volatile LONG64 g_gateSame, g_gateCalls, g_uiAsked, g_uiSame;
static SRWLOCK g_logLock = SRWLOCK_INIT;
static std::vector<std::string>* g_logged;           // "gate|mod|saved" / "ui|mod|saved": log each decision once

static void note_once(const char* where, const Rule* r, const char* saved, int how) {
    if (!r) return;
    std::string key = std::string(where) + "|" + r->mod + "|" + upper(saved, 64);
    AcquireSRWLockExclusive(&g_logLock);
    if (!g_logged) g_logged = new std::vector<std::string>();
    bool fresh = true; for (auto& k : *g_logged) fresh = fresh && k != key;
    if (fresh) g_logged->push_back(key);
    ReleaseSRWLockExclusive(&g_logLock);
    if (fresh)
        logf("base_hash_same: %s: %s hash %.8s in the save = %s -> same mod (loaded = installed build %.8s; so far: gate %lld of %lld "
             "compares, window %lld of %lld asks)", where, r->mod.c_str(), saved,
             how == 1 ? "your stock archive" : how == 2 ? "an earlier Expanded build installed here" : "unknown (not the same)",
             r->cur.c_str(), (long long)g_gateSame, (long long)g_gateCalls, (long long)g_uiSame, (long long)g_uiAsked);
}

// redirected `call` at 0x75F26A in the load gate: (loaded module's hash, save's hash)
static uint64_t hk_gate_eq(uint64_t loaded, uint64_t saved) {
    uint64_t r = g_streq(loaded, saved);
    InterlockedIncrement64(&g_gateCalls);
    if ((uint8_t)r) return r;
    const char *lp, *sp; size_t ln, sn;
    if (!lf_nview(loaded, &lp, &ln) || !lf_nview(saved, &sp, &sn)) return r;
    const Rule* w; int how = same(g_rules, lp, ln, sp, sn, &w);
    if (!how) return r;
    InterlockedIncrement64(&g_gateSame);
    note_once("load gate", w, sp, how);
    return 1;                                        // AL = 1: equal
}

// brand.h dispatcher: /stonehearth/ui/stonehearth_expanded_hook/hashsame/<mod>/<saved>/<loaded> -> "1" / "0"
static void ui_cmd(const char* path, size_t n, char* reply, size_t cap) {
    if (cap < 2) return;
    strcpy_s(reply, cap, "0");
    InterlockedIncrement64(&g_uiAsked);
    const Rule* w; const char* saved; int how = ui_decide(g_rules, path, n, &w, &saved);
    if (how) {
        strcpy_s(reply, cap, "1");
        InterlockedIncrement64(&g_uiSame);
        note_once("window", w, saved, how);
    }
}

static std::string read_text(const std::wstring& p) {
    std::string s; FILE* f = _wfsopen(p.c_str(), L"rb", _SH_DENYNO);
    if (!f) return s;
    char b[65536]; size_t k;
    while ((k = fread(b, 1, sizeof(b), f)) > 0 && s.size() < (64u << 20)) s.append(b, k);
    fclose(f); return s;
}
// call target of the E8 at `site`, through one `jmp rel32` thunk
static uint8_t* call_dest(uint8_t* site) {
    if (site[0] != 0xE8) return nullptr;
    uint8_t* t = site + 5 + *(int32_t*)(site + 1);
    if (t[0] == 0xE9) t = t + 5 + *(int32_t*)(t + 1);
    return t;
}

static void install(uint8_t* eng) {
    g_eng = eng;
    wchar_t exe[MAX_PATH]; GetModuleFileNameW(nullptr, exe, MAX_PATH);
    std::wstring root(exe);
    for (int up = 0; up < 2; up++) { size_t s = root.find_last_of(L"\\/"); if (s != std::wstring::npos) root.resize(s); }   // ...\x64\Stonehearth.exe
    std::string inst = read_text(root + L"\\stonehearth_expanded\\install.json");
    std::string pay = read_text(root + L"\\stonehearth_expanded\\payload\\payload.json");
    std::string note;
    if (inst.empty()) inst = read_text(root + L"\\stonehearth_expanded\\install.json.bak");
    if (inst.empty() || pay.empty()) {
        logf("base_hash_same: no launcher install records (%s) -> off, the load gate and window keep the stock rules",
             inst.empty() ? "stonehearth_expanded\\install.json missing" : "stonehearth_expanded\\payload\\payload.json missing");
        return;
    }
    g_rules = build_rules(inst, pay, &note);
    if (g_rules.empty()) { logf("base_hash_same: no patched base package installed (%s) -> off", note.c_str()); return; }
    // the gate's hash compare: call 0x75F26A -> std::string == (0x1BEF60), right after the save's "hash" read
    // (0x75F24D -> 0x1A4DC0) and the loaded-module lookup (0x75F25E -> 0x1EF110)
    uint8_t* site = eng + 0x75F26A;
    if (call_dest(eng + 0x75F24D) != eng + 0x1A4DC0 || call_dest(eng + 0x75F25E) != eng + 0x1EF110 || call_dest(site) != eng + 0x1BEF60) {
        logf("base_hash_same: REFUSED (load gate 0x75E6F0: call sites differ from the 1.1.0.949 build)");
        g_rules.clear(); return;
    }
    g_streq = (streq_t)(eng + 0x1BEF60);
    if (!patch_call(site, site + 5 + *(int32_t*)(site + 1), (void*)hk_gate_eq, "load gate hash compare (0x75F26A)")) { g_rules.clear(); return; }
    brand::g_hashSameCmd = &ui_cmd;
    logf("base_hash_same: ON - %s", note.c_str());
}
#endif

}   // namespace basehash

// Offline test for base_hash_same (native\hook\base_hash.h): the launcher-record JSON reader, the rules built from
// install.json + payload.json, the "same mod" decision and the window's request format.
//   base_hash_test.exe [<install.json> <payload.json>]   (optional real files: their rules are printed and checked)
// Hashes: the stock 1.1.0.949 archives (launcher\src\Known.cs), the dev copy's patched builds of 2026-11-22 and of
// 2026-11-21 (the hashes a save made then stores). Exit code 0 = every check passed.
#define BASEHASH_OFFLINE
#include <windows.h>
#include <cstdio>
#include <string>
#include <vector>
#include "../hook/base_hash.h"

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

static const char* RAD_STOCK = "629C445B38AFC6CE0FFDCD99993F2D24B5F7B33470747671DB6A0F07937D9300";
static const char* SH_STOCK  = "38B4726B75564586EC4BA473EB934D0284D42DA103CF911AA2D0DF3FCDFEE63E";
static const char* RAD_CUR   = "9EDB18FBFC0F3593BF3849F7913CD54202F42719B0129CA11527EADBF035DAD7";
static const char* SH_CUR    = "7A53E99271B550003A86EE4406855C5448F21F6981165EBA42F28FCD12E23509";
static const char* RAD_OLD   = "26CBD555828249FE860CFF1B925F0B8A35EEF2A5ABE6938F472382D8E2F6D70A";
static const char* SH_OLD    = "9B22494546C89CE20E2DFB9C4326EAB5D023972469969A74E38BE68106A40132";
static const char* OTHER     = "0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF";

static std::string lower(const char* s) { std::string r(s); for (auto& c : r) if (c >= 'A' && c <= 'F') c = (char)(c + 32); return r; }
static int same_s(const std::vector<basehash::Rule>& r, const std::string& loaded, const std::string& saved, std::string* mod = nullptr) {
    const basehash::Rule* w; int h = basehash::same(r, loaded.data(), loaded.size(), saved.data(), saved.size(), &w);
    if (mod) *mod = w ? w->mod : "";
    return h;
}
static std::string rd(const char* p) {
    std::string s; FILE* f = nullptr; if (fopen_s(&f, p, "rb") || !f) return s;
    char b[65536]; size_t k; while ((k = fread(b, 1, sizeof(b), f)) > 0) s.append(b, k); fclose(f); return s;
}

// what the launcher's JavaScriptSerializer writes (compact; '\' as "\\", ' as \u0027, non-ASCII as \uXXXX)
static std::string install_json(const char* radCur, const char* shCur, bool radRecord = true) {
    std::string s = "{\"Format\":1,\"Version\":\"0.9.1-beta \\u0027test\\u0027\",\"Mode\":\"expanded\",\"Pending\":null,"
                    "\"InstalledAt\":\"2026-11-22 10:00\",\"ExeStock\":false,\"Files\":[";
    s += "{\"Rel\":\"x64\\\\lua-5.1.5.dll\",\"OursSha\":\"" + std::string(OTHER) + "\",\"OursVersion\":\"0.9.1\",\"KnownOurs\":[\"" + OTHER + "\"]},";
    if (radRecord)
        s += "{\"Rel\":\"mods\\\\radiant.smod\",\"OursSha\":\"" + std::string(radCur) + "\",\"OursVersion\":\"abc\",\"KnownOurs\":[\"" +
             RAD_OLD + "\",\"" + radCur + "\"]},";
    s += "{\"Rel\":\"mods\\\\stonehearth.smod\",\"OursSha\":\"" + std::string(shCur) + "\",\"OursVersion\":\"def\",\"KnownOurs\":[\"" +
         SH_OLD + "\",\"" + lower(SH_OLD) + "\",\"" + shCur + "\"]}";
    s += "],\"Added\":[\"x64\\\\stonehearth_expanded\\\\stonehearth_expanded.dll\"],\"Cache\":{\"mods\\\\stonehearth.smod\":{\"Size\":615393226,\"Ticks\":1,\"Sha\":\"x\"}}}";
    return s;
}
static std::string payload_json(bool withRadiant = true) {
    std::string s = "\xEF\xBB\xBF{ \"Format\" : 1, \"Version\" : \"0.9.1\", \"Built\" : \"2026-11-22\",\n \"Files\" : [ ],\n \"Smods\" : [";
    if (withRadiant)
        s += "{\"Mod\":\"radiant\",\"BaseSha256\":\"" + std::string(RAD_STOCK) + "\",\"BaseSize\":252379,\"Replace\":[{\"Entry\":\"radiant/js/radiant/object.js\","
             "\"BaseSha256\":\"aa\",\"ResultSha256\":\"bb\",\"Diff\":\"smod_diff/radiant/js/radiant/object.js.shdiff\"}],\"Add\":[]},";
    s += "{\"Mod\":\"stonehearth\",\"BaseSha256\":\"" + std::string(SH_STOCK) + "\",\"BaseSize\":615393226,\"Replace\":[],"
         "\"Add\":[{\"Entry\":\"stonehearth/ui/stonehearth_expanded/\",\"File\":null,\"Gen\":null,\"GenBase\":null,\"Sha256\":null},"
         "{\"Entry\":\"stonehearth/ui/x.js\",\"File\":\"smod/x.js\",\"Gen\":\"gen:copy a\",\"GenBase\":{\"a\":\"b\"},\"Sha256\":\"cc\"}]}";
    s += "]\n}\n";
    return s;
}

static void test_json() {
    printf("[json]\n");
    basehash::JV v;
    CHECK(basehash::parse(install_json(RAD_CUR, SH_CUR), v) && v.t == basehash::JV::Obj, "install.json did not parse");
    const char* ver = v.str("Version");
    CHECK(ver && std::string(ver) == "0.9.1-beta 'test'", "\\u0027 escape: got '%s'", ver ? ver : "(null)");
    const basehash::JV* files = v.get("Files");
    CHECK(files && files->t == basehash::JV::Arr && files->a.size() == 3, "Files array");
    CHECK(files && files->a.size() > 1 && files->a[1].str("Rel") && std::string(files->a[1].str("Rel")) == "mods\\radiant.smod", "Rel with \\\\ escape");
    CHECK(basehash::parse(payload_json(), v) && v.get("Smods") && v.get("Smods")->a.size() == 2, "payload.json (BOM, spaces, newlines)");
    basehash::JV u;
    CHECK(basehash::parse("{\"a\":\"\\u00e9\\ud83d\\ude00\\n\",\"b\":[1,-2.5e3,true,false,null]}", u), "unicode / numbers / literals");
    CHECK(u.str("a") && std::string(u.str("a")) == "\xC3\xA9\xF0\x9F\x98\x80\n", "UTF-8 of \\u00e9 + surrogate pair");
    for (const char* bad : { "", "{", "{\"a\":}", "[1,2", "{\"a\":1}x", "{\"a\":\"\\q\"}", "nul" }) {
        basehash::JV w; CHECK(!basehash::parse(bad, w), "should not parse: %s", bad);
    }
    std::string deep(200, '['); deep += std::string(200, ']');
    basehash::JV d; CHECK(!basehash::parse(deep, d), "nesting deeper than 64 is refused");
}

static void test_rules() {
    printf("[rules]\n");
    std::string note;
    auto r = basehash::build_rules(install_json(RAD_CUR, SH_CUR), payload_json(), &note);
    printf("  note: %s\n", note.c_str());
    CHECK(r.size() == 2, "two rules (got %zu)", r.size());
    if (r.size() == 2) {
        CHECK(r[0].mod == "radiant" && r[0].cur == RAD_CUR && r[0].stock == RAD_STOCK, "radiant rule");
        CHECK(r[0].older.size() == 1 && r[0].older[0] == RAD_OLD, "radiant: earlier build = KnownOurs without the current one");
        CHECK(r[1].mod == "stonehearth" && r[1].cur == SH_CUR && r[1].stock == SH_STOCK, "stonehearth rule");
        CHECK(r[1].older.size() == 1 && r[1].older[0] == SH_OLD, "stonehearth: case-duplicate KnownOurs counted once");
    }
    auto r2 = basehash::build_rules(install_json(RAD_CUR, SH_CUR, false), payload_json(), &note);
    CHECK(r2.size() == 1 && r2[0].mod == "stonehearth", "no radiant install record -> stonehearth rule only");
    auto r3 = basehash::build_rules(install_json(RAD_CUR, SH_CUR), payload_json(false), nullptr);
    CHECK(r3.size() == 1 && r3[0].mod == "stonehearth", "radiant not in the payload -> stonehearth rule only");
    auto r4 = basehash::build_rules(install_json(RAD_STOCK, SH_CUR), payload_json(), nullptr);
    CHECK(r4.size() == 1 && r4[0].mod == "stonehearth", "installed = stock -> no rule for that package");
    auto r5 = basehash::build_rules("{\"Files\":[{\"Rel\":\"mods\\\\radiant.smod\",\"OursSha\":\"12\"}]}", payload_json(), nullptr);
    CHECK(r5.empty(), "a malformed OursSha gives no rule");
    CHECK(basehash::build_rules("not json", payload_json(), nullptr).empty(), "unreadable install.json -> no rules");
    CHECK(basehash::build_rules(install_json(RAD_CUR, SH_CUR), "{", nullptr).empty(), "unreadable payload.json -> no rules");
}

static void test_same() {
    printf("[same]\n");
    auto r = basehash::build_rules(install_json(RAD_CUR, SH_CUR), payload_json(), nullptr);
    std::string mod;
    // the engine writes lower-case hex; the launcher upper-case
    CHECK(same_s(r, lower(RAD_CUR), lower(RAD_STOCK), &mod) == 1 && mod == "radiant", "radiant: stock save, our build loaded -> 1");
    CHECK(same_s(r, lower(SH_CUR), lower(SH_STOCK), &mod) == 1 && mod == "stonehearth", "stonehearth: stock save -> 1");
    CHECK(same_s(r, lower(SH_CUR), lower(SH_OLD)) == 2, "stonehearth: save from an earlier build installed here -> 2");
    CHECK(same_s(r, lower(RAD_CUR), lower(RAD_OLD)) == 2, "radiant: earlier build -> 2");
    CHECK(same_s(r, SH_CUR, SH_STOCK) == 1, "upper-case both");
    CHECK(same_s(r, lower(SH_CUR), lower(OTHER)) == 0, "save from an unknown build (not recorded here) -> 0");
    CHECK(same_s(r, lower(SH_STOCK), lower(SH_CUR)) == 0, "stock archive loaded, save from our build -> 0 (loaded must be ours)");
    CHECK(same_s(r, lower(OTHER), lower(SH_STOCK)) == 0, "player-modified archive loaded -> 0 (exact-file condition)");
    CHECK(same_s(r, lower(SH_OLD), lower(SH_STOCK)) == 0, "an earlier build loaded (not the installed one) -> 0");
    CHECK(same_s(r, lower(RAD_CUR), lower(SH_STOCK)) == 0, "radiant loaded, stonehearth's stock hash saved -> 0");
    CHECK(same_s(r, lower(SH_CUR), lower(RAD_OLD)) == 0, "stonehearth loaded, radiant's earlier build saved -> 0");
    CHECK(same_s(r, lower(SH_CUR).substr(0, 63), lower(SH_STOCK)) == 0, "63-character loaded hash -> 0");
    CHECK(same_s(r, lower(SH_CUR), lower(SH_STOCK) + "0") == 0, "65-character saved hash -> 0");
    CHECK(same_s(r, lower(SH_CUR), "") == 0, "empty saved hash (old save without hashes) -> 0");
    std::string bad = lower(SH_STOCK); bad[10] = 'g';
    CHECK(same_s(r, lower(SH_CUR), bad) == 0, "non-hex saved hash -> 0");
    std::vector<basehash::Rule> none;
    CHECK(same_s(none, lower(SH_CUR), lower(SH_STOCK)) == 0, "no rules (dev copy / no launcher) -> 0");
}

static void test_ui() {
    printf("[ui]\n");
    auto r = basehash::build_rules(install_json(RAD_CUR, SH_CUR), payload_json(), nullptr);
    auto ask = [&](const std::string& p) { const basehash::Rule* w; const char* s; return basehash::ui_decide(r, p.data(), p.size(), &w, &s); };
    std::string pre = basehash::kUiPrefix;
    CHECK(ask(pre + "stonehearth/" + lower(SH_STOCK) + "/" + lower(SH_CUR)) == 1, "window: stonehearth stock save -> 1");
    CHECK(ask(pre + "radiant/" + lower(RAD_OLD) + "/" + lower(RAD_CUR)) == 2, "window: radiant earlier build -> 2");
    CHECK(ask(pre + "radiant/" + lower(SH_STOCK) + "/" + lower(SH_CUR)) == 0, "window: mod name does not match the rule -> 0");
    CHECK(ask(pre + "stonehearth/" + lower(SH_CUR) + "/" + lower(SH_STOCK)) == 0, "window: saved / loaded swapped -> 0");
    CHECK(ask(pre + "stonehearth/" + lower(SH_STOCK)) == 0, "window: missing loaded hash -> 0");
    CHECK(ask(pre + "stonehearth") == 0 && ask(pre) == 0, "window: truncated paths -> 0");
    CHECK(ask("/stonehearth/ui/stonehearth_expanded_hook/hashsam/stonehearth/" + lower(SH_STOCK) + "/" + lower(SH_CUR)) == 0, "window: other prefix -> 0");
    CHECK(ask(pre + "stonehearth/" + lower(SH_STOCK) + "/" + lower(SH_CUR) + "/x") == 0, "window: trailing segment -> 0");
    size_t longest = pre.size() + strlen("stonehearth") + 2 + 128;
    CHECK(longest < 256, "longest request %zu < 256 (brand.h dispatcher limit)", longest);
}

int main(int argc, char** argv) {
    test_json(); test_rules(); test_same(); test_ui();
    if (argc >= 3) {
        printf("[real files]\n");
        std::string note; auto r = basehash::build_rules(rd(argv[1]), rd(argv[2]), &note);
        printf("  %zu rule(s): %s\n", r.size(), note.c_str());
        for (auto& x : r) CHECK(same_s(x.mod == "radiant" ? r : r, lower(x.cur.c_str()), lower(x.stock.c_str())) == 1, "%s: stock save -> 1", x.mod.c_str());
    }
    printf("%s: %d checks, %d failed\n", g_fail ? "FAILED" : "PASSED", g_checks, g_fail);
    return g_fail ? 1 : 0;
}

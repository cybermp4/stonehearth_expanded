// open_url_test.cpp - offline test of hook\src\open_url.h (the title screen's links in the default browser):
//   - the fixed table: names [a-z_], unique, short; every address https:// + one of our hosts + a plain path (+ at most one ?key=number)
//   - the name lookup: every name found, and a list of near misses / attacks refused (case, slashes, "..", %-escapes,
//     query / fragment, spaces, NUL, control bytes, whole URLs, other schemes, userinfo@, overlong, prefixes / suffixes)
//   - the decision: one open per 2 s, refused / busy requests do not take the slot, dry run, a Windows failure
//   - the log text of a refused name (only [a-z0-9_], at most 32 characters)
//   - the interface scripts: title_corner.js and launcher_check.js name exactly the table's addresses (LINKS +
//     ROUTE_NAMES), and every table entry is used
// Build: hook\test\build_open_url_test.cmd. Run: hook\build\test\open_url_test.exe [<repo root>]
// Exit code 0 = every check passed.
#define OPENURL_OFFLINE
#include <windows.h>
#include <cstdio>
#include <string>
#include <vector>
#include <map>
#include <regex>
#include <fstream>
#include <sstream>
#include "../src/open_url.h"

static int g_checks, g_fail;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

using namespace openurl;

static bool plain_path_char(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '/' || c == '.';
}

static void test_table() {
    printf("table (%d links)\n", kLinkCount);
    const char* hosts[] = { "ko-fi.com", "discord.gg", "discord.com", "github.com", "steamcommunity.com" };   // (steamcommunity: the author's Workshop page, 2026-12-13)
    for (int i = 0; i < kLinkCount; i++) {
        const Link& l = kLinks[i];
        std::string n = l.name, u = l.url;
        bool nameOk = !n.empty() && n.size() <= kNameMax;
        for (char c : n) nameOk = nameOk && ((c >= 'a' && c <= 'z') || c == '_');
        CHECK(nameOk, "name '%s': [a-z_], 1..%zu characters", l.name, kNameMax);
        for (int j = 0; j < i; j++) {
            CHECK(strcmp(kLinks[j].name, l.name) != 0, "name '%s' twice", l.name);
            CHECK(strcmp(kLinks[j].url, l.url) != 0, "address '%s' twice", l.url);
        }
        CHECK(u.rfind("https://", 0) == 0, "%s: https only", l.url);
        std::string rest = u.size() > 8 ? u.substr(8) : "";
        size_t slash = rest.find('/');
        std::string host = rest.substr(0, slash), path = slash == std::string::npos ? "" : rest.substr(slash);
        // one query is allowed, of the form ?<letters>=<digits> (the Workshop page's ?appid=253250); nothing else after '?'
        size_t qm = path.find('?');
        std::string query = qm == std::string::npos ? "" : path.substr(qm + 1);
        if (qm != std::string::npos) path = path.substr(0, qm);
        bool queryOk = true;
        if (qm != std::string::npos) {
            size_t eq = query.find('=');
            queryOk = eq != std::string::npos && eq > 0 && eq + 1 < query.size();
            for (size_t k = 0; queryOk && k < query.size(); k++) {
                char c = query[k];
                queryOk = k < eq ? (c >= 'a' && c <= 'z') : k == eq ? c == '=' : (c >= '0' && c <= '9');
            }
        }
        CHECK(queryOk, "%s: no query, or one ?<letters>=<digits>", l.url);
        bool known = false;
        for (const char* h : hosts) known = known || host == h;
        CHECK(known, "%s: host '%s' is one of ours", l.url, host.c_str());
        bool pathOk = !path.empty() && path.size() < 100 && path.find("..") == std::string::npos && path.find("//") == std::string::npos;
        for (char c : path) pathOk = pathOk && plain_path_char(c);
        CHECK(pathOk, "%s: plain path (letters, digits, _ - / ., no '..', no '//')", l.url);
        CHECK(u.size() < 100 && u.find('@') == std::string::npos && u.find('%') == std::string::npos &&
              u.find('?') == u.rfind('?') && u.find('#') == std::string::npos && u.find('\\') == std::string::npos,
              "%s: no @ %% # or backslash, at most one ?", l.url);
        CHECK(l.what && l.what[0], "%s: has a description", l.name);
    }
}

static void test_find() {
    printf("name lookup\n");
    for (int i = 0; i < kLinkCount; i++) {
        CHECK(find(kLinks[i].name, strlen(kLinks[i].name)) == i, "'%s' found", kLinks[i].name);
        std::string n = kLinks[i].name;
        std::vector<std::string> misses = {
            n + "/", "/" + n, n + " ", " " + n, n + "x", n.substr(0, n.size() - 1), n + n, n + "/x", "x/" + n,
            "../" + n, n + "/..", "./" + n, n + "?", n + "?u=https://example.com", n + "#", n + "#x", n + "%00", n + "\t",
            n + "\r\n", "%" + n, n + ".", n + ";", n + "&", n + "=", n + "\\", "\\" + n, kLinks[i].url, std::string(kLinks[i].url) + "/",
        };
        std::string up = n; for (auto& c : up) c = (char)toupper((unsigned char)c);
        misses.push_back(up);
        std::string first = n; first[0] = (char)toupper((unsigned char)first[0]); misses.push_back(first);
        std::string esc = n; size_t us = esc.find('_'); if (us != std::string::npos) { esc.replace(us, 1, "%5f"); misses.push_back(esc); esc = n; esc.replace(us, 1, "%5F"); misses.push_back(esc); }
        for (auto& m : misses) CHECK(find(m.data(), m.size()) == -1, "'%s' refused (near '%s')", m.c_str(), n.c_str());
        // the name followed by NUL and more: the length counts, not the C string
        std::string withNul = n; withNul.push_back('\0'); withNul += "x";
        CHECK(find(withNul.data(), withNul.size()) == -1, "'%s' + NUL + x refused", n.c_str());
        // the name with one byte changed at each place (also to a control byte and a high byte)
        for (size_t k = 0; k < n.size(); k++) {
            for (char c : { 'a', 'z', '_', '\x01', '\x7f', '\xc3', '\0' }) {
                if (n[k] == c) continue;
                std::string m = n; m[k] = c;
                CHECK(find(m.data(), m.size()) == -1 || (strlen(kLinks[find(m.data(), m.size())].name) == m.size() &&
                      memcmp(kLinks[find(m.data(), m.size())].name, m.data(), m.size()) == 0), "one byte changed: found only a real name");
            }
        }
    }
    std::vector<std::string> other = {
        "", " ", "/", "..", "../..", "%2e%2e", "https://ko-fi.com/stonehearth_ace", "https://evil.example/", "http://ko-fi.com/projectcyber",
        "javascript:alert(1)", "file:///C:/Windows/System32/calc.exe", "steam://url/SteamWorkshopPage/253250", "//evil.example",
        "https://ko-fi.com@evil.example", "user@ko-fi.com", "ko-fi.com", "calc.exe", "C:\\Windows\\notepad.exe", "\\\\server\\share",
        "cmd", "ms-settings:", "mailto:x@y", "kofi", "discord", "github", "project", "ace", "_", "ace_", "project_",
        std::string(kNameMax, 'a'), std::string(kNameMax + 1, 'a'), std::string(1000, 'a'), std::string(4096, '/'),
    };
    for (auto& m : other) CHECK(find(m.data(), m.size()) == -1, "'%.40s' (%zu bytes) refused", m.c_str(), m.size());
    CHECK(find(nullptr, 5) == -1, "null pointer refused");
    CHECK(find("ace_kofi", 0) == -1, "zero length refused");
    // a real name padded past kNameMax is refused before the table is read
    std::string longName = std::string(kLinks[0].name) + std::string(kNameMax, '_');
    CHECK(find(longName.data(), longName.size()) == -1, "overlong refused");
}

static void test_decide() {
    printf("decision\n");
    const char* k = kLinks[0].name; size_t kn = strlen(k);
    const char* k2 = kLinks[1].name; size_t k2n = strlen(k2);
    State st; int idx = -2;
    CHECK(decide(st, k, kn, 0, false, &idx) == Open && idx == 0, "first request at t=0 opens");
    CHECK(decide(st, k, kn, 1, false, &idx) == Busy, "1 ms later: busy");
    CHECK(decide(st, k2, k2n, 1999, false, &idx) == Busy && idx == 1, "another link 1999 ms later: busy");
    CHECK(decide(st, "nope", 4, 1999, false, &idx) == Refused && idx == -1, "unknown name: refused (even while busy)");
    CHECK(decide(st, k2, k2n, 2000, false, &idx) == Open && idx == 1, "2000 ms later: opens");
    CHECK(decide(st, "nope", 4, 4500, false, &idx) == Refused, "refused at 4500");
    CHECK(decide(st, k, kn, 3999, false, &idx) == Busy, "3999: busy");
    CHECK(decide(st, k, kn, 4000, false, &idx) == Open, "4000: opens (refused + busy requests did not move the slot)");
    for (int t = 4001; t < 6000; t += 97) CHECK(decide(st, k, kn, (uint64_t)t, false, &idx) == Busy, "a burst at %d: busy", t);
    CHECK(decide(st, k, kn, 6000, false, &idx) == Open, "6000: opens (the burst did not move the slot)");
    // dry run: the same rules, never Open
    State d;
    CHECK(decide(d, k, kn, 100, true, &idx) == Dry, "dry: first -> dry");
    CHECK(decide(d, k2, k2n, 600, true, &idx) == Busy, "dry: 0.5 s later -> busy");
    CHECK(decide(d, "x", 1, 700, true, &idx) == Refused, "dry: unknown -> refused");
    CHECK(decide(d, k2, k2n, 2100, true, &idx) == Dry, "dry: 2 s later -> dry");
    // an earlier Windows failure: known names -> Failed (nothing tried, no slot), unknown -> Refused
    State f; f.shellFailed = true;
    CHECK(decide(f, k, kn, 0, false, &idx) == Failed && !f.any, "after a failure: fail, no slot");
    CHECK(decide(f, "x", 1, 0, false, &idx) == Refused, "after a failure: unknown still refused");
    CHECK(decide(f, k, kn, 0, true, &idx) == Dry, "after a failure, dry run: dry");
    // the mode question (tests): exact "mode" only, opens nothing, takes no slot, answered while busy
    State m;
    CHECK(decide(m, "mode", 4, 0, true, &idx) == ModeDry && !m.any && idx == -1, "mode, dry run: 'mode dry', no slot");
    CHECK(decide(m, "mode", 4, 0, false, &idx) == ModeLive && !m.any, "mode, live: 'mode live', no slot");
    decide(m, k, kn, 100, false, &idx);
    CHECK(decide(m, "mode", 4, 200, false, &idx) == ModeLive && m.lastMs == 100, "mode while busy: answered, slot unchanged");
    for (const char* mm : { "Mode", "MODE", "mode/", "/mode", "mode ", "modes", "mod", "mode?x" })
        CHECK(decide(m, mm, strlen(mm), 5000, false, &idx) == Refused, "'%s' refused (not the mode question)", mm);
    std::string mn("mode\0x", 6); CHECK(decide(m, mn.data(), mn.size(), 5000, false, &idx) == Refused, "mode + NUL + x refused");
    CHECK(decide(m, nullptr, 4, 5000, false, &idx) == Refused, "null name refused");
    // the per-session cap (security review L3): kOpenMax opens (dry runs count too), then "limit" for good
    State c; int opened = 0; uint64_t t = 0;
    for (int j = 0; j < kOpenMax; j++, t += kGapMs) opened += decide(c, kLinks[j % kLinkCount].name, strlen(kLinks[j % kLinkCount].name), t, j % 2 == 1, &idx) != Busy;
    CHECK(opened == kOpenMax && c.opens == kOpenMax, "%d opens 2 s apart all go through (%d)", kOpenMax, opened);
    uint64_t lastBefore = c.lastMs;
    CHECK(decide(c, k, kn, t, false, &idx) == Limited && idx == 0, "open %d: limit", kOpenMax + 1);
    CHECK(decide(c, k, kn, t + 3600000, false, &idx) == Limited, "an hour later: still limit (per session, not per time)");
    CHECK(decide(c, k, kn, t + 7200000, true, &idx) == Limited, "dry run: limit too");
    CHECK(c.opens == kOpenMax && c.lastMs == lastBefore, "limit requests take no slot and add nothing");
    CHECK(decide(c, "x", 1, t, false, &idx) == Refused, "over the limit: unknown names still refused");
    CHECK(decide(c, "mode", 4, t, true, &idx) == ModeDry, "over the limit: the mode question still answered");
    State cb; for (int j = 0; j < 500; j++) decide(cb, k, kn, (uint64_t)j * 100, false, &idx);
    CHECK(cb.opens == (kOpenMax < 25 ? kOpenMax : 25), "a script asking every 0.1 s for 50 s: %d opens (one per 2 s = 25, at most %d)", cb.opens, kOpenMax);
    State cf; cf.shellFailed = true; cf.opens = kOpenMax;
    CHECK(decide(cf, k, kn, 0, false, &idx) == Failed, "an earlier Windows failure answers 'fail' first (overlay either way)");
    // replies
    for (Verdict v : { Open, Dry, Busy, Refused, Failed, ModeDry, ModeLive, Limited }) CHECK(strlen(reply_text(v)) <= 15, "reply '%s' fits 15 characters", reply_text(v));
    CHECK(strcmp(reply_text(Open), "ok") == 0 && strcmp(reply_text(Dry), "dry") == 0 && strcmp(reply_text(Busy), "busy") == 0 &&
          strcmp(reply_text(Refused), "refused") == 0 && strcmp(reply_text(Failed), "fail") == 0 &&
          strcmp(reply_text(ModeDry), "mode dry") == 0 && strcmp(reply_text(ModeLive), "mode live") == 0 &&
          strcmp(reply_text(Limited), "limit") == 0, "reply texts the scripts expect");
}

static void test_printable() {
    printf("log text of refused names\n");
    char out[40];
    printable("ace_kofi", 8, out, sizeof(out)); CHECK(strcmp(out, "ace_kofi") == 0, "plain name kept: %s", out);
    printable("<script>%0a\r\n", 13, out, sizeof(out)); CHECK(strcmp(out, "?script??0a??") == 0, "markup / escapes / CR LF -> ?: %s", out);
    std::string longS(500, 'b'); printable(longS.data(), longS.size(), out, sizeof(out)); CHECK(strlen(out) == 32, "cut at 32: %zu", strlen(out));
    printable("a\0b", 3, out, sizeof(out)); CHECK(strcmp(out, "a?b") == 0, "NUL -> ?: %s", out);
    char tiny[4]; printable("abcdef", 6, tiny, sizeof(tiny)); CHECK(strcmp(tiny, "abc") == 0, "small buffer: %s", tiny);
    printable("x", 1, out, 0); CHECK(true, "zero buffer: no write");
}

// key: 'value' pairs of `var <name> = { ... };` in a script (the first such block)
static std::map<std::string, std::string> js_map(const std::string& src, const std::string& var) {
    std::map<std::string, std::string> m;
    size_t at = src.find("var " + var + " = {");
    if (at == std::string::npos) return m;
    size_t end = src.find("};", at);
    std::string block = src.substr(at, end == std::string::npos ? std::string::npos : end - at);
    std::regex pair("([A-Za-z_][A-Za-z0-9_]*)\\s*:\\s*'([^']*)'");
    for (std::sregex_iterator it(block.begin(), block.end(), pair), e; it != e; ++it) m[(*it)[1]] = (*it)[2];
    return m;
}

static std::string read_file(const std::string& p) {
    std::ifstream f(p, std::ios::binary); std::stringstream ss; ss << f.rdbuf(); return ss.str();
}

static void test_scripts(const std::string& root) {
    printf("interface scripts (%s)\n", root.c_str());
    const char* files[] = { "patches\\smod_new\\stonehearth\\ui\\stonehearth_expanded\\title_corner.js", "patches\\smod_new\\stonehearth\\ui\\stonehearth_expanded\\launcher_check.js" };
    std::vector<int> used(kLinkCount, 0);
    for (const char* f : files) {
        std::string src = read_file(root + "\\" + f);
        CHECK(!src.empty(), "%s read", f);
        if (src.empty()) continue;
        auto links = js_map(src, "LINKS"), names = js_map(src, "ROUTE_NAMES");
        CHECK(!links.empty() && !names.empty(), "%s: LINKS and ROUTE_NAMES found", f);
        for (auto& kv : names) {
            int i = find(kv.second.data(), kv.second.size());
            CHECK(i >= 0, "%s: ROUTE_NAMES.%s = '%s' is a hook name", f, kv.first.c_str(), kv.second.c_str());
            CHECK(links.count(kv.first) > 0, "%s: ROUTE_NAMES.%s has a LINKS entry", f, kv.first.c_str());
            if (i >= 0 && links.count(kv.first)) {
                CHECK(links[kv.first] == kLinks[i].url, "%s: %s: script '%s' == hook '%s'", f, kv.first.c_str(), links[kv.first].c_str(), kLinks[i].url);
                used[i]++;
            }
        }
        for (auto& kv : links)
            CHECK(kv.second.empty() || names.count(kv.first) > 0 || kv.first == "nexus",
                  "%s: LINKS.%s ('%s') has a hook name (else it would stay in the Steam overlay)", f, kv.first.c_str(), kv.second.c_str());
        // the route prefix the scripts call is the hook's (brand.h kOpenUrl)
        CHECK(src.find("/stonehearth/ui/stonehearth_expanded_hook/open_url/") != std::string::npos, "%s: calls .../open_url/", f);
    }
    for (int i = 0; i < kLinkCount; i++) CHECK(used[i] >= 1, "hook link '%s' used by a script entry (%d)", kLinks[i].name, used[i]);
    // brand.h's prefix
    std::string brand = read_file(root + "\\hook\\src\\brand.h");
    CHECK(brand.find("kOpenUrl[] = \"/stonehearth/ui/stonehearth_expanded_hook/open_url/\"") != std::string::npos, "brand.h kOpenUrl is the scripts' prefix");
}

int main(int argc, char** argv) {
    std::string root;
    if (argc > 1) root = argv[1];
    else {
        char exe[MAX_PATH]; GetModuleFileNameA(nullptr, exe, MAX_PATH);
        root = exe;
        for (int up = 0; up < 4; up++) root = root.substr(0, root.find_last_of('\\'));   // hook\build\test\x.exe -> repo
    }
    test_table();
    test_find();
    test_decide();
    test_printable();
    test_scripts(root);
    printf("%s: %d of %d checks passed\n", g_fail ? "FAIL" : "PASS", g_checks - g_fail, g_checks);
    return g_fail ? 1 : 0;
}

// tpl_header_test.cpp - offline test of tpl_header_only() (native\hook\tpl_header.h, feature tpl_hdr).
// Build: cl /nologo /std:c++17 /EHsc /O2 /I ..\hook tpl_header_test.cpp
// Usage: tpl_header_test.exe                 synthetic cases only
//        tpl_header_test.exe <list> <outdir>  + every file in <list> (one path per line): writes <outdir>\<n>.json with the
//                                             header-only text and prints "n <tab> bytes in <tab> bytes out <tab> path"
#include "tpl_header.h"
#include <cstdio>
#include <string>
#include <vector>
#include <fstream>
#include <sstream>
#include <chrono>

static int g_fail = 0;
static void expect(const char* name, const std::string& in, const char* want) {   // want == nullptr: must be left unchanged
    std::string s = in;
    size_t n = tpl_header_only(&s[0], s.size());
    std::string got = n ? std::string(s.c_str(), n) : std::string();
    bool ok = want ? (n && got == want) : (n == 0 && s == in);
    if (!ok) { g_fail++; printf("FAIL %-28s got [%s]\n", name, n ? got.c_str() : "(unchanged)"); }
    else printf("ok   %s\n", name);
}

int main(int argc, char** argv) {
    expect("basic", "{\n\t\"header\" : {\n\t\t\"a\" : 1\n\t},\n\t\"data\" : {\"x\" : [1,2,{\"y\":3}]}\n}", "{\"header\" : {\n\t\t\"a\" : 1\n\t}}");
    expect("bom + crlf", "\xEF\xBB\xBF{\r\n\"header\":{\"a\":1},\r\n\"data\":{}}", "{\"header\":{\"a\":1}}");
    expect("braces in strings", "{\"header\":{\"n\":\"a}b{c\",\"m\":\"[x]\"},\"data\":{}}", "{\"header\":{\"n\":\"a}b{c\",\"m\":\"[x]\"}}");
    expect("escaped quotes", "{\"header\":{\"n\":\"say \\\"}\\\" ok\",\"p\":\"\\/r\\/x\\\\\"},\"data\":1}", "{\"header\":{\"n\":\"say \\\"}\\\" ok\",\"p\":\"\\/r\\/x\\\\\"}}");
    expect("nested header", "{\"header\":{\"cost\":{\"a\":[1,{\"b\":2}]}},\"data\":{}}", "{\"header\":{\"cost\":{\"a\":[1,{\"b\":2}]}}}");
    expect("header last key", "{\"header\":{\"a\":1}}", nullptr);             // nothing to gain
    expect("header not first", "{\"data\":{},\"header\":{\"a\":1}}", nullptr);
    expect("header not object", "{\"header\":[1,2],\"data\":{}}", nullptr);
    expect("comment hash", "{\"header\":{\"a\":1 # c\n},\"data\":{}}", nullptr);
    expect("comment slash", "{\"header\":{/* c */\"a\":1},\"data\":{}}", nullptr);
    expect("unbalanced", "{\"header\":{\"a\":{\"b\":1},\"data\":{}", nullptr);
    expect("unterminated string", "{\"header\":{\"a\":\"x},\"data\":{}}", nullptr);
    expect("garbage after header", "{\"header\":{\"a\":1} \"data\":{}}", nullptr);
    expect("not an object", "[{\"header\":{}}]", nullptr);
    expect("empty", "", nullptr);
    expect("header key prefix", "{\"headers\":{\"a\":1},\"data\":{}}", nullptr);
    // damaged files must be left whole (strict validation of the whole text)
    expect("valid, all value kinds", "{\"header\":{\"v\":\"1.0\"},\"data\":{\"a\":[true,false,null,-0.5e+3,0,12,\"\\u00e9\\n\"],\"b\":{}}}",
           "{\"header\":{\"v\":\"1.0\"}}");
    expect("cut off in data", "{\"header\":{\"a\":1},\"data\":{\"x\":{\"y\":1", nullptr);
    expect("cut off mid string", "{\"header\":{\"a\":1},\"data\":{\"x\":\"abc", nullptr);
    expect("missing comma deep", "{\"header\":{\"a\":1},\"data\":{\"x\":{\"y\":1 \"z\":2}}}", nullptr);
    expect("missing colon deep", "{\"header\":{\"a\":1},\"data\":{\"x\" 1}}", nullptr);
    expect("trailing comma", "{\"header\":{\"a\":1},\"data\":[1,2,]}", nullptr);
    expect("trailing comma root", "{\"header\":{\"a\":1},\"data\":{},}", nullptr);
    expect("mismatched brackets", "{\"header\":{\"a\":1},\"data\":[1,2}}", nullptr);
    expect("extra closing", "{\"header\":{\"a\":1},\"data\":{}}}", nullptr);
    expect("garbage after root", "{\"header\":{\"a\":1},\"data\":{}} x", nullptr);
    expect("second header key", "{\"header\":{\"a\":1},\"data\":{},\"header\":{\"a\":2}}", nullptr);
    expect("escaped root key", "{\"header\":{\"a\":1},\"d\\u0061ta\":{}}", nullptr);
    expect("bad escape", "{\"header\":{\"a\":1},\"data\":\"\\x\"}", nullptr);
    expect("raw control char", "{\"header\":{\"a\":1},\"data\":\"a\tb\"}", nullptr);
    expect("bad number", "{\"header\":{\"a\":1},\"data\":01}", nullptr);
    expect("bad literal", "{\"header\":{\"a\":1},\"data\":tru}", nullptr);
    { static const char kNul[] = "{\"header\":{\"a\":1},\"data\":{\"x\":1\0}}";
      expect("NUL inside data", std::string(kNul, sizeof(kNul) - 1), nullptr); }

    if (argc >= 3) {
        std::ifstream list(argv[1]);
        std::string path; int idx = 0, cut = 0, whole = 0, damaged = 0; long long in = 0, out = 0; double ms = 0;
        while (std::getline(list, path)) {
            if (!path.empty() && path.back() == '\r') path.pop_back();
            if (path.empty()) continue;
            std::ifstream f(path, std::ios::binary);
            if (!f) { printf("MISSING\t%s\n", path.c_str()); g_fail++; continue; }
            std::stringstream ss; ss << f.rdbuf(); std::string s = ss.str();
            auto t0 = std::chrono::steady_clock::now();
            size_t n = tpl_header_only(&s[0], s.size());
            ms += std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
            in += (long long)s.size(); out += n ? (long long)n : (long long)s.size();
            if (n) cut++; else whole++;
            printf("%d\t%zu\t%zu\t%s\n", idx, s.size(), n, path.c_str());
            if (n) {
                std::ofstream o(std::string(argv[2]) + "\\" + std::to_string(idx) + ".json", std::ios::binary);
                o.write(s.data(), (std::streamsize)n);
            }
            // damaged copies of the same real file must all be left whole
            {
                std::ifstream f2(path, std::ios::binary); std::stringstream s2; s2 << f2.rdbuf(); const std::string orig = s2.str();
                const size_t cuts[] = { orig.size() / 2, orig.size() * 9 / 10, orig.size() - 3 };   // crash while writing
                for (size_t c : cuts) {
                    std::string t = orig.substr(0, c);
                    if (tpl_header_only(&t[0], t.size()) != 0) { g_fail++; printf("FAIL damaged (cut at %zu) was cut: %s\n", c, path.c_str()); }
                    damaged++;
                }
                size_t comma = orig.find(",\n", orig.size() * 2 / 3);  // one structural comma removed late in the data
                size_t commaCr = orig.find(",\r\n", orig.size() * 2 / 3);
                if (commaCr != std::string::npos && (comma == std::string::npos || commaCr < comma)) comma = commaCr;
                if (comma != std::string::npos) {
                    std::string t = orig; t.erase(comma, 1);
                    if (tpl_header_only(&t[0], t.size()) != 0) { g_fail++; printf("FAIL damaged (comma removed) was cut: %s\n", path.c_str()); }
                    damaged++;
                }
            }
            idx++;
        }
        printf("FILES %d: header-only %d, left whole %d; %.2f MB in -> %.1f KB out; scan + validation %.1f ms (%.0f MB/s)\n",
               idx, cut, whole, in / 1048576.0, out / 1024.0, ms, ms > 0 ? in / 1048576.0 / (ms / 1000.0) : 0.0);
        printf("DAMAGED COPIES %d: all must be left whole (failures counted above)\n", damaged);
    }
    printf(g_fail ? "FAILED %d\n" : "ALL OK\n", g_fail);
    return g_fail ? 1 : 0;
}

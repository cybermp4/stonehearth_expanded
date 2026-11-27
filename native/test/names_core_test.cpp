// names_core_test.cpp - offline test of native\hook\names_core.h + names_file.h (<game>\stonehearth_expanded\names.txt for the
// launcher's bug reports). No game: the hook's request handler runs against a temp folder.
// Build + run: native\test\build_names_core_test.cmd (output in native\build\names\).
// --replay <folder>: also feeds the requests tools\presence_js_test.ps1 -ReplayDir <folder> captured from the real UI
// script (names_paths.txt) through the handler and compares the file with that list (names_expect_hex.txt).
#include <windows.h>
#include <stdio.h>
#include <stdarg.h>
#include <string>
#include <vector>

static std::string g_logText;
static void logf(const char* fmt, ...) {
    char b[1024]; va_list ap; va_start(ap, fmt); vsnprintf(b, sizeof(b), fmt, ap); va_end(ap);
    g_logText += b; g_logText += "\n";
    printf("    [log] %s\n", b);
}
namespace brand { static void (*g_namesCmd)(const char* path, size_t n, char* reply, size_t replyCap); }
#include "../hook/names_file.h"

static int g_fail = 0, g_pass = 0;
#define CHECK(cond, ...) do { if (cond) { ++g_pass; } else { ++g_fail; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

static std::string b64url(const std::string& s) {
    static const char A[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    std::string o; uint32_t acc = 0; int bits = 0;
    for (unsigned char c : s) { acc = (acc << 8) | c; bits += 8; while (bits >= 6) { bits -= 6; o += A[(acc >> bits) & 63]; } }
    if (bits) o += A[(acc << (6 - bits)) & 63];
    return o;
}
static bool req(const char* s, nmf::Req& r) { return nmf::parse_req(s, strlen(s), r); }
static int add(nmf::Assembler& a, const char* s, std::string& out) { nmf::Req r; if (!req(s, r)) return -9; return a.add(r, out); }
static std::string read_file(const std::wstring& p, bool* exists = nullptr) {
    std::string t; FILE* f = nullptr;
    if (_wfopen_s(&f, p.c_str(), L"rb") || !f) { if (exists) *exists = false; return t; }
    if (exists) *exists = true;
    char b[4096]; size_t n;
    while ((n = fread(b, 1, sizeof(b), f)) > 0) t.append(b, n);
    fclose(f);
    return t;
}

// ------------------------------------------------------------------ the pure parts
static void unit_tests() {
    printf("unit tests\n");
    nmf::Req r;
    CHECK(req("5/0/1/", r) && r.gen == 5 && r.part == 0 && r.parts == 1 && r.chunkLen == 0, "empty chunk");
    CHECK(req("123/2/3/QUJD", r) && r.gen == 123 && r.part == 2 && r.parts == 3 && r.chunkLen == 4 && !memcmp(r.chunk, "QUJD", 4), "full path");
    CHECK(req("999999999/63/64/a-_Z9", r), "largest numbers");
    const char* bad[] = { "", "5", "5/0/1", "5/1/1/", "5/0/0/", "5/0/65/", "5/64/64/", "1234567890/0/1/", "a/0/1/",
                          "5/0/1/ab+c", "5/0/1/ab=", "-1/0/1/", "5//1/", "5/0/1/a/b", " 5/0/1/" };
    for (const char* b : bad) CHECK(!req(b, r), "refused: \"%s\"", b);
    std::string big(nmf::kMaxChunk, 'A'), path = "1/0/1/" + big;
    CHECK(nmf::parse_req(path.c_str(), path.size(), r), "chunk of %zu accepted", nmf::kMaxChunk);
    path += "A";
    CHECK(!nmf::parse_req(path.c_str(), path.size(), r), "chunk of %zu refused", nmf::kMaxChunk + 1);

    // Assembler: any order, repeats, a new list drops the old one's parts
    nmf::Assembler a; std::string out;
    CHECK(add(a, "1/1/3/BB", out) == 0 && add(a, "1/0/3/AA", out) == 0, "out of order kept");
    CHECK(add(a, "1/0/3/AA", out) == 0, "same part, same text: fine");
    CHECK(add(a, "1/0/3/XX", out) == -1, "same part, other text: refused");
    CHECK(add(a, "1/2/3/CC", out) == 1 && out == "AABBCC", "complete in order of parts (%s)", out.c_str());
    CHECK(add(a, "1/1/3/BB", out) == 2, "a repeat after completion");
    CHECK(add(a, "2/0/2/DD", out) == 0 && add(a, "3/0/1/EE", out) == 1 && out == "EE", "a new gen drops the unfinished one");
    CHECK(add(a, "3/0/2/FF", out) == 0 && add(a, "3/1/2/GG", out) == 1 && out == "FFGG", "same gen, other part count: a new list");

    // base64url
    std::string d;
    CHECK(nmf::b64url_decode("", d) && d.empty(), "b64 empty");
    CHECK(nmf::b64url_decode("QQ", d) && d == "A" && nmf::b64url_decode("QUI", d) && d == "AB" && nmf::b64url_decode("QUJD", d) && d == "ABC", "b64 1-3 bytes");
    CHECK(!nmf::b64url_decode("Q", d) && !nmf::b64url_decode("QQ==", d) && !nmf::b64url_decode("Q+Q", d), "b64 refused");
    std::string all; for (int i = 0; i < 256; i++) all.push_back((char)i);
    CHECK(nmf::b64url_decode(b64url(all), d) && d == all, "b64 every byte value");

    // UTF-8
    CHECK(nmf::utf8_ok("Bob Ashby") && nmf::utf8_ok("Zo\xC3\xAB") && nmf::utf8_ok("\xE7\x8E\x8B\xE5\xB0\x8F") && nmf::utf8_ok("\xF0\x9F\x98\x80"), "utf8 valid");
    const char* badu[] = { "\xC0\x80", "\xE0\x80\x80", "\xED\xA0\x80", "\xF4\x90\x80\x80", "\x80", "a\xC3", "\xF5\x80\x80\x80", "\xC3\x28" };
    for (const char* b : badu) CHECK(!nmf::utf8_ok(b), "utf8 refused (%02X..)", (unsigned char)b[0]);

    // lines
    size_t refused = 0;
    std::vector<std::string> l = nmf::clean_lines("a\nb\r\n  c \t\n\n\nb\n", &refused);
    CHECK(l.size() == 3 && l[0] == "a" && l[1] == "b" && l[2] == "c" && refused == 0, "split, trim, empty lines, repeats");
    l = nmf::clean_lines("ok\nx\x01y\nbad\xFF\n" + std::string(201, 'n') + "\n" + std::string(200, 'm'), &refused);
    CHECK(l.size() == 2 && l[0] == "ok" && l[1] == std::string(200, 'm') && refused == 3, "control, invalid, too long refused (%zu, %zu)", l.size(), refused);
    std::string many; for (int i = 0; i < 5000; i++) many += "name" + std::to_string(i) + "\n";
    l = nmf::clean_lines(many);
    CHECK(l.size() == nmf::kMaxLines && l.back() == "name3999", "at most %zu names", nmf::kMaxLines);

    // the session's list, the file text
    std::vector<std::string> s = { "a", "b", "c" };
    nmf::merge(s, { "c", "d" });
    CHECK(s.size() == 4 && s[0] == "c" && s[1] == "d" && s[2] == "a" && s[3] == "b", "merge: newest first, older names after");
    CHECK(nmf::file_text({}).empty() && nmf::file_text({ "a", "b" }) == "a\r\nb\r\n", "file text CRLF, no BOM");

    // the file write
    wchar_t tmp[MAX_PATH]; GetTempPathW(MAX_PATH, tmp);
    std::wstring dir = std::wstring(tmp) + L"names_core_unit_" + std::to_wstring(GetCurrentProcessId());
    CreateDirectoryW(dir.c_str(), nullptr);
    std::wstring f = dir + L"\\names.txt";
    DWORD err = 0;
    CHECK(nmf::write_atomic(f, "x\r\n", &err) && read_file(f) == "x\r\n", "write");
    CHECK(nmf::write_atomic(f, "yz\r\n", &err) && read_file(f) == "yz\r\n", "replace");
    CHECK(nmf::write_atomic(f, "", &err) && read_file(f).empty(), "empty file");
    bool ex = true; read_file(f + L".tmp", &ex);
    CHECK(!ex, "no .tmp left");
    CHECK(!nmf::write_atomic(dir + L"\\no_such_dir\\names.txt", "a", &err) && err != 0, "missing folder: false + error %lu", err);
    nmf::write_atomic(f, "old\r\n", &err);
    HANDLE h = CreateFileW(f.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);   // as File.ReadAllText
    CHECK(h != INVALID_HANDLE_VALUE, "open for reading");
    CHECK(!nmf::write_atomic(f, "new\r\n", &err), "while a reader has it open: not replaced (error %lu)", err);
    CloseHandle(h);
    read_file(f + L".tmp", &ex);
    CHECK(read_file(f) == "old\r\n" && !ex, "the old file stays whole, no .tmp left");
    DeleteFileW(f.c_str()); RemoveDirectoryW(dir.c_str());
}

// ------------------------------------------------------------------ the hook's request handler (names_file.h)
static const std::string kP = "/stonehearth/ui/stonehearth_expanded_hook/names";
static std::string ask(const std::string& tail, double* us = nullptr) {
    std::string p = kP + tail; char reply[16] = {};
    LARGE_INTEGER a, b, q; QueryPerformanceCounter(&a);
    namesf::ui_cmd(p.c_str(), p.size(), reply, sizeof(reply));
    QueryPerformanceCounter(&b); QueryPerformanceFrequency(&q);
    if (us) *us = (double)(b.QuadPart - a.QuadPart) * 1e6 / (double)q.QuadPart;
    return reply;
}
static std::string send_list(uint32_t gen, const std::string& text, size_t chunk = 1500) {
    std::string b = b64url(text), last;
    size_t n = b.empty() ? 1 : (b.size() + chunk - 1) / chunk;
    for (size_t i = 0; i < n; i++) {
        last = ask("/" + std::to_string(gen) + "/" + std::to_string(i) + "/" + std::to_string(n) + "/" + b.substr(i * chunk, chunk));
        if (last != "ok") return last;
    }
    return last;
}
static bool wait_file(const std::wstring& f, const std::string& want, DWORD ms = 4000) {
    for (DWORD t = 0; t < ms; t += 20) { if (read_file(f) == want) return true; Sleep(20); }
    return false;
}
static std::string hex_to_bytes(const std::string& h) {
    std::string o;
    for (size_t i = 0; i + 1 < h.size(); i += 2) o.push_back((char)strtoul(h.substr(i, 2).c_str(), nullptr, 16));
    return o;
}

static void handler_tests(const wchar_t* replay) {
    printf("handler tests\n");
    CHECK(ask("") == "off" && ask("/1/0/1/QQ") == "off", "before install (= a dev run): \"off\"");
    wchar_t tmp[MAX_PATH]; GetTempPathW(MAX_PATH, tmp);
    std::wstring dir = std::wstring(tmp) + L"names_core_hook_" + std::to_wstring(GetCurrentProcessId());
    CreateDirectoryW(dir.c_str(), nullptr);
    const std::wstring f = dir + L"\\names.txt";
    DeleteFileW(f.c_str());
    CHECK(namesf::install(dir.c_str()) && brand::g_namesCmd == &namesf::ui_cmd, "install: on, dispatcher set");
    CHECK(ask("") == "on", "the start question: \"on\"");

    CHECK(send_list(7, "Oakvale\nBob Ashby") == "ok" && wait_file(f, "Oakvale\r\nBob Ashby\r\n"), "one list -> names.txt");
    CHECK(ask("/8/0/1/Q+Q") == "bad", "bad chunk: \"bad\"");
    CHECK(ask("/8/1/1/QQ") == "bad" && ask("/8/0/1") == "bad" && ask("/") == "bad", "bad paths: \"bad\"");
    Sleep(100);
    CHECK(read_file(f) == "Oakvale\r\nBob Ashby\r\n", "a bad request leaves the file alone");
    CHECK(send_list(9, "Ann Lee\nOakvale") == "ok" && wait_file(f, "Ann Lee\r\nOakvale\r\nBob Ashby\r\n"), "second list: newest first, the older names kept");

    // parts out of order, a repeat, Zoe with a diaeresis and a CJK name (UTF-8)
    const std::string text = "Zo\xC3\xAB Fenn\n\xE7\x8E\x8B\xE5\xB0\x8F\xE6\x98\x8E\nCara";
    const std::string b = b64url(text);
    const std::string p0 = b.substr(0, 8), p1 = b.substr(8, 8), p2 = b.substr(16);
    CHECK(ask("/10/2/3/" + p2) == "ok" && ask("/10/0/3/" + p0) == "ok" && ask("/10/0/3/" + p0) == "ok" && ask("/10/1/3/" + p1) == "ok" &&
          ask("/10/1/3/" + p1) == "ok", "parts in any order, repeats answered ok");
    CHECK(wait_file(f, "Zo\xC3\xAB Fenn\r\n\xE7\x8E\x8B\xE5\xB0\x8F\xE6\x98\x8E\r\nCara\r\nAnn Lee\r\nOakvale\r\nBob Ashby\r\n"), "UTF-8 names kept as sent");

    // the launcher reads names.txt just when a save sends a list: the write waits and retries
    HANDLE h = CreateFileW(f.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
    CHECK(h != INVALID_HANDLE_VALUE, "launcher-style reader open");
    CHECK(send_list(11, "Dora") == "ok", "list sent while the file is open");
    Sleep(400);
    CloseHandle(h);
    CHECK(wait_file(f, "Dora\r\nZo\xC3\xAB Fenn\r\n\xE7\x8E\x8B\xE5\xB0\x8F\xE6\x98\x8E\r\nCara\r\nAnn Lee\r\nOakvale\r\nBob Ashby\r\n"),
          "written once the reader closed it");

    // the request handler itself is cheap (client thread): parse + copy only
    std::string chunk(1800, 'A'); double us = 0, maxUs = 0;
    for (int i = 0; i < 200; i++) { ask("/" + std::to_string(100 + i) + "/0/2/" + chunk, &us); if (us > maxUs) maxUs = us; }
    CHECK(maxUs < 2000.0, "handler max %.0f us per request (1800-character part)", maxUs);
    printf("    handler: max %.1f us per 1800-character part\n", maxUs);
    CHECK(ask("/400/0/1/" + chunk + "A") == "bad", "an 1801-character part: \"bad\"");

    if (replay && *replay) {
        // the UI script's own requests (tools\presence_js_test.ps1 -ReplayDir): the hook must end up with that list
        std::string paths = read_file(std::wstring(replay) + L"\\names_paths.txt"), hexes = read_file(std::wstring(replay) + L"\\names_expect_hex.txt");
        CHECK(!paths.empty() && !hexes.empty(), "replay files found");
        std::vector<std::string> want; size_t i = 0;
        while (i < hexes.size()) { size_t j = hexes.find('\n', i); if (j == std::string::npos) j = hexes.size(); std::string ln = hexes.substr(i, j - i); if (!ln.empty() && ln.back() == '\r') ln.pop_back(); if (!ln.empty()) want.push_back(hex_to_bytes(ln)); i = j + 1; }
        int sent = 0; bool allOk = true; i = 0;
        while (i < paths.size()) {
            size_t j = paths.find('\n', i); if (j == std::string::npos) j = paths.size();
            std::string ln = paths.substr(i, j - i); if (!ln.empty() && ln.back() == '\r') ln.pop_back();
            if (!ln.empty()) { if (ask("/" + ln) != "ok") allOk = false; sent++; }
            i = j + 1;
        }
        std::string expect;
        for (const std::string& w : want) expect += w + "\r\n";
        bool got = false;
        for (DWORD t = 0; t < 4000 && !got; t += 20) { std::string now = read_file(f); got = now.compare(0, expect.size(), expect) == 0; if (!got) Sleep(20); }
        CHECK(allOk && sent > 1 && want.size() > 100 && got, "replay: %d requests from the UI script -> the file starts with its %zu names", sent, want.size());
        printf("    replay: %d requests, %zu names\n", sent, want.size());
    }

    // hook.log must never get a name
    const char* names[] = { "Oakvale", "Ashby", "Ann Lee", "Fenn", "Cara", "Dora", "Hearthling" };
    bool clean = true;
    for (const char* n : names) if (g_logText.find(n) != std::string::npos) { clean = false; printf("    log has \"%s\"\n", n); }
    CHECK(clean, "hook.log gets counts only, never a name");
    CHECK(namesf::g_failed == 0, "no failed write (%ld)", namesf::g_failed);
    DeleteFileW(f.c_str()); RemoveDirectoryW(dir.c_str());
}

int wmain(int argc, wchar_t** argv) {
    const wchar_t* replay = nullptr;
    for (int i = 1; i + 1 < argc; i++) if (!wcscmp(argv[i], L"--replay")) replay = argv[i + 1];
    unit_tests();
    handler_tests(replay);
    printf("%s: %d passed, %d failed\n", g_fail ? "FAILED" : "PASS", g_pass, g_fail);
    return g_fail ? 1 : 0;
}

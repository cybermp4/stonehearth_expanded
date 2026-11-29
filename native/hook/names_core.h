// names_core.h - the pure parts of names_file.h (<game>\stonehearth_expanded\names.txt for the launcher's bug reports): the request
// path, putting a list's parts together, base64url, the line checks, the session's merged list and the file write.
// No hook or engine code, so native\test\names_core_test.cpp builds it alone.
#pragma once
#include <windows.h>
#include <stdint.h>
#include <string.h>
#include <string>
#include <vector>
#include <unordered_set>

namespace nmf {

static const size_t kMaxChunk = 1800;     // base64url characters per request (the UI sends 1500)
static const uint32_t kMaxParts = 64;     // parts per list: 64 x 1800 base64url = 86 KB of names
static const size_t kMaxLine = 200;       // bytes per name (UTF-8); a longer line is not a name and is left out
static const size_t kMaxLines = 4000;     // names kept for this game session (the newest list first)

// One request: ".../names/<gen>/<part>/<parts>/<chunk>" (the text after ".../names/").
struct Req { uint32_t gen = 0; uint32_t part = 0, parts = 0; const char* chunk = nullptr; size_t chunkLen = 0; };

static bool read_uint(const char*& p, const char* end, uint32_t maxv, uint32_t& out) {
    uint32_t v = 0; int digits = 0;
    while (p < end && *p >= '0' && *p <= '9') {
        if (++digits > 9) return false;
        v = v * 10 + (uint32_t)(*p - '0'); ++p;
    }
    if (!digits || v > maxv) return false;
    out = v; return true;
}
static bool b64url_char(char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_';
}
// gen 0..999999999, 0 <= part < parts <= kMaxParts, chunk: 0..kMaxChunk base64url characters
static bool parse_req(const char* s, size_t n, Req& r) {
    const char* p = s; const char* end = s + n;
    uint32_t gen, part, parts;
    if (!read_uint(p, end, 999999999u, gen) || p >= end || *p++ != '/') return false;
    if (!read_uint(p, end, kMaxParts - 1, part) || p >= end || *p++ != '/') return false;
    if (!read_uint(p, end, kMaxParts, parts) || p >= end || *p++ != '/') return false;
    if (parts < 1 || part >= parts) return false;
    const size_t len = (size_t)(end - p);
    if (len > kMaxChunk) return false;
    for (size_t i = 0; i < len; i++) if (!b64url_char(p[i])) return false;
    r.gen = gen; r.part = part; r.parts = parts; r.chunk = p; r.chunkLen = len;
    return true;
}

// The parts of one list, in any order. A new gen (or part count) starts a new list; the old one's parts are dropped.
class Assembler {
public:
    // 0 = part kept, 1 = list complete (its base64url text in `out`), 2 = a repeat of a complete list, -1 = refused
    int add(const Req& r, std::string& out) {
        if (!started_ || r.gen != gen_ || r.parts != n_) {
            started_ = true; gen_ = r.gen; n_ = r.parts; have_ = 0; done_ = false;
            parts_.assign(n_, std::string()); got_.assign(n_, false);
        }
        if (done_) return 2;
        if (!got_[r.part]) { parts_[r.part].assign(r.chunk, r.chunkLen); got_[r.part] = true; ++have_; }
        else if (parts_[r.part].size() != r.chunkLen || memcmp(parts_[r.part].data(), r.chunk, r.chunkLen) != 0) return -1;
        if (have_ < n_) return 0;
        out.clear();
        for (const std::string& s : parts_) out += s;
        done_ = true;
        parts_.assign(n_, std::string());              // the text is handed on; only the "complete" mark stays
        return 1;
    }
private:
    bool started_ = false, done_ = false;
    uint32_t gen_ = 0, n_ = 0, have_ = 0;
    std::vector<std::string> parts_;
    std::vector<bool> got_;
};

static bool b64url_decode(const std::string& in, std::string& out) {
    out.clear(); out.reserve(in.size() * 3 / 4 + 1);
    uint32_t acc = 0; int bits = 0;
    for (char c : in) {
        int v;
        if (c >= 'A' && c <= 'Z') v = c - 'A';
        else if (c >= 'a' && c <= 'z') v = c - 'a' + 26;
        else if (c >= '0' && c <= '9') v = c - '0' + 52;
        else if (c == '-') v = 62;
        else if (c == '_') v = 63;
        else return false;
        acc = ((acc << 6) | (uint32_t)v) & 0xFFFFFFu; bits += 6;
        if (bits >= 8) { bits -= 8; out.push_back((char)((acc >> bits) & 0xFF)); }
    }
    return in.size() % 4 != 1;                         // one lone character cannot come from whole bytes
}

// strict UTF-8: no overlong forms, no surrogates, nothing above U+10FFFF
static bool utf8_ok(const std::string& s) {
    const unsigned char* p = (const unsigned char*)s.data();
    const size_t n = s.size();
    for (size_t i = 0; i < n;) {
        unsigned c = p[i];
        if (c < 0x80) { i++; continue; }
        int len; unsigned cp;
        if (c >= 0xC2 && c <= 0xDF) { len = 2; cp = c & 0x1F; }
        else if (c >= 0xE0 && c <= 0xEF) { len = 3; cp = c & 0x0F; }
        else if (c >= 0xF0 && c <= 0xF4) { len = 4; cp = c & 0x07; }
        else return false;
        if (i + len > n) return false;
        for (int k = 1; k < len; k++) { if ((p[i + k] & 0xC0) != 0x80) return false; cp = (cp << 6) | (p[i + k] & 0x3F); }
        if ((len == 3 && cp < 0x800) || (len == 4 && (cp < 0x10000 || cp > 0x10FFFF)) || (cp >= 0xD800 && cp <= 0xDFFF)) return false;
        i += len;
    }
    return true;
}

// The names of one list: split at LF, trimmed (spaces, tabs, CR), empty lines and repeats skipped. A line with a control
// character, invalid UTF-8 or more than kMaxLine bytes is left out and counted in *refused.
static std::vector<std::string> clean_lines(const std::string& raw, size_t* refused = nullptr) {
    std::vector<std::string> out;
    std::unordered_set<std::string> seen;
    size_t bad = 0;
    for (size_t i = 0; i <= raw.size();) {
        size_t j = raw.find('\n', i);
        if (j == std::string::npos) j = raw.size();
        size_t a = i, b = j;
        while (a < b && (raw[a] == ' ' || raw[a] == '\t' || raw[a] == '\r')) a++;
        while (b > a && (raw[b - 1] == ' ' || raw[b - 1] == '\t' || raw[b - 1] == '\r')) b--;
        if (b > a) {
            std::string line = raw.substr(a, b - a);
            bool ok = line.size() <= kMaxLine && utf8_ok(line);
            for (size_t k = 0; ok && k < line.size(); k++) { unsigned char c = (unsigned char)line[k]; if (c < 0x20 || c == 0x7F) ok = false; }
            if (!ok) bad++;
            else if (out.size() < kMaxLines && seen.insert(line).second) out.push_back(line);
        }
        i = j + 1;
    }
    if (refused) *refused = bad;
    return out;
}

// This session's names: the newest list first, then the older lists' names it does not have (a player who loads a second
// save keeps the first town's names in the file, as stonehearth.log keeps them too). At most kMaxLines.
static void merge(std::vector<std::string>& session, const std::vector<std::string>& fresh) {
    std::vector<std::string> out;
    std::unordered_set<std::string> seen;
    out.reserve(fresh.size() + session.size());
    for (const std::string& s : fresh) if (out.size() < kMaxLines && seen.insert(s).second) out.push_back(s);
    for (const std::string& s : session) if (out.size() < kMaxLines && seen.insert(s).second) out.push_back(s);
    session.swap(out);
}

// UTF-8 without BOM, one name per line, CRLF
static std::string file_text(const std::vector<std::string>& lines) {
    std::string t;
    for (const std::string& s : lines) { t += s; t += "\r\n"; }
    return t;
}

// names.txt.tmp, then renamed over names.txt: a reader sees the old file or the new one, never half of one
static bool write_atomic(const std::wstring& path, const std::string& text, DWORD* err) {
    const std::wstring tmp = path + L".tmp";
    HANDLE h = CreateFileW(tmp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) { if (err) *err = GetLastError(); return false; }
    DWORD w = 0;
    BOOL ok = text.empty() ? TRUE : WriteFile(h, text.data(), (DWORD)text.size(), &w, nullptr);
    ok = ok && w == (DWORD)text.size();
    DWORD e = ok ? 0 : GetLastError();
    CloseHandle(h);
    if (ok) { ok = MoveFileExW(tmp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING); if (!ok) e = GetLastError(); }
    if (!ok) { DeleteFileW(tmp.c_str()); if (err) *err = e ? e : ERROR_WRITE_FAULT; }
    return ok != FALSE;
}

}   // namespace nmf

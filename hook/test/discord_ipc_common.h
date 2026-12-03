// discord_ipc_common.h - shared bits of the T0 Discord probe and its fake server (docs\discord_presence.md section 11).
// Wire format of Discord's local RPC over IPC (named pipe \\.\pipe\discord-ipc-N), as in Discord's archived
// discord-rpc library (rpc_connection.h / connection_win.cpp / serialization.cpp): an 8-byte header (uint32 opcode,
// uint32 length of the JSON, little-endian), then the JSON. Opcodes: 0 handshake, 1 frame, 2 close, 3 ping, 4 pong.
// Test-only code: nothing here is used by the hook.
#pragma once
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <string>

namespace dipc {

enum Op : uint32_t { OP_HANDSHAKE = 0, OP_FRAME = 1, OP_CLOSE = 2, OP_PING = 3, OP_PONG = 4 };
static const uint32_t kMaxFrame = 64 * 1024;

// Write one frame. Returns false on a pipe error.
static bool write_frame(HANDLE h, uint32_t op, const std::string& json) {
    if (json.size() > kMaxFrame) return false;
    std::string buf(8 + json.size(), '\0');
    uint32_t hdr[2] = { op, (uint32_t)json.size() };
    memcpy(&buf[0], hdr, 8);
    memcpy(&buf[8], json.data(), json.size());
    DWORD done = 0;
    return WriteFile(h, buf.data(), (DWORD)buf.size(), &done, nullptr) && done == buf.size();
}

// Read exactly n bytes (blocking).
static bool read_exact(HANDLE h, void* dst, DWORD n) {
    char* p = (char*)dst;
    while (n) {
        DWORD got = 0;
        if (!ReadFile(h, p, n, &got, nullptr) || got == 0) return false;
        p += got; n -= got;
    }
    return true;
}

// Non-blocking check: 1 = a frame was read into op/json, 0 = nothing waiting yet, -1 = pipe closed / broken / bad frame.
static int poll_frame(HANDLE h, uint32_t& op, std::string& json) {
    DWORD avail = 0;
    if (!PeekNamedPipe(h, nullptr, 0, nullptr, &avail, nullptr)) return -1;
    if (avail < 8) return 0;
    uint32_t hdr[2];
    if (!read_exact(h, hdr, 8)) return -1;
    if (hdr[1] > kMaxFrame) return -1;
    op = hdr[0];
    json.assign(hdr[1], '\0');
    if (hdr[1] && !read_exact(h, &json[0], hdr[1])) return -1;
    return 1;
}

// JSON string escaping (RFC 8259): quotes, backslash, control characters. UTF-8 passes through unchanged.
static std::string esc(const std::string& s) {
    std::string o;
    o.reserve(s.size() + 8);
    for (unsigned char c : s) {
        switch (c) {
            case '"':  o += "\\\""; break;
            case '\\': o += "\\\\"; break;
            case '\n': o += "\\n"; break;
            case '\r': o += "\\r"; break;
            case '\t': o += "\\t"; break;
            default:
                if (c < 0x20) { char b[8]; snprintf(b, sizeof(b), "\\u%04x", c); o += b; }
                else o += (char)c;
        }
    }
    return o;
}

// Minimal lookup of a string value: the first "key":"..." at or after `from`. Good enough for a probe that only
// prints what Discord sends; the hook will use a real (small) parser.
static bool find_str(const std::string& j, const char* key, std::string& out, size_t from = 0, size_t* endPos = nullptr) {
    std::string pat = std::string("\"") + key + "\"";
    size_t p = j.find(pat, from);
    while (p != std::string::npos) {
        size_t q = p + pat.size();
        while (q < j.size() && (j[q] == ' ' || j[q] == '\t' || j[q] == '\r' || j[q] == '\n')) ++q;
        if (q < j.size() && j[q] == ':') {
            ++q;
            while (q < j.size() && (j[q] == ' ' || j[q] == '\t' || j[q] == '\r' || j[q] == '\n')) ++q;
            if (q < j.size() && j[q] == '"') {
                out.clear();
                for (size_t i = q + 1; i < j.size(); ++i) {
                    if (j[i] == '\\' && i + 1 < j.size()) { out += j[i + 1]; ++i; continue; }
                    if (j[i] == '"') { if (endPos) *endPos = i + 1; return true; }
                    out += j[i];
                }
                return false;
            }
            return false;   // not a string value (null, number, object)
        }
        p = j.find(pat, p + 1);
    }
    return false;
}

// Position just after "key": (any value type), or npos.
static size_t find_key(const std::string& j, const char* key, size_t from = 0) {
    std::string pat = std::string("\"") + key + "\"";
    size_t p = j.find(pat, from);
    if (p == std::string::npos) return p;
    size_t q = p + pat.size();
    while (q < j.size() && j[q] != ':') ++q;
    return q < j.size() ? q + 1 : std::string::npos;
}

static uint64_t unix_seconds() {
    FILETIME ft; GetSystemTimeAsFileTime(&ft);
    uint64_t t = ((uint64_t)ft.dwHighDateTime << 32) | ft.dwLowDateTime;   // 100 ns since 1601
    return t / 10000000ULL - 11644473600ULL;
}

static std::string random_token(size_t n) {
    static const char kAlpha[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
    std::string s(n, 'x');
    LARGE_INTEGER qpc; QueryPerformanceCounter(&qpc);
    uint64_t x = (uint64_t)qpc.QuadPart ^ ((uint64_t)GetCurrentProcessId() << 32) ^ 0x9E3779B97F4A7C15ULL;
    for (size_t i = 0; i < n; ++i) {
        x ^= x << 13; x ^= x >> 7; x ^= x << 17;                                   // xorshift64: test data only
        s[i] = kAlpha[x % (sizeof(kAlpha) - 1)];
    }
    return s;
}

}   // namespace dipc

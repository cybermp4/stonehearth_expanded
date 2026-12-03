// tpl_header.h - header-only view of a building template file (feature tpl_hdr, docs\building_templates.md F2).
//
// The engine's template header pass (0x18071de60 -> 0x18071e070, Lua load_custom_building_template_headers) reads every
// template file whole and lets libjson strip and split all of it, although it only converts the top-level "header"
// object to Lua. tpl_header_only() rewrites the file text IN PLACE to {"header":<that object>} so libjson only sees the
// header. It returns the new length, or 0 = leave the text unchanged (the engine then does exactly what it does today).
//
// Only files that are COMPLETELY valid JSON are cut (tpl_json_valid: strict RFC 8259 grammar over the whole text, no
// comments, nothing but whitespace after the root). For a valid file the engine's own pass shows the template with this
// same header, so the list is identical. A damaged file (cut off by a crash while saving, a broken edit, ...) is left
// whole, so it is skipped or shown exactly as without the feature. On top of that the shape must be: optional UTF-8 BOM
// / whitespace, '{', "header" as the FIRST key, its value an object, no second top-level "header" key, no escapes in
// top-level keys. Anything else returns 0.
#pragma once
#include <cstddef>
#include <cstdint>
#include <cstring>

static inline bool tpl_ws(char c) { return c == ' ' || c == '\t' || c == '\r' || c == '\n'; }

static inline const unsigned char* tpl_skip_ws(const unsigned char* p, const unsigned char* e) {
    while (p < e && (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r')) p++;
    return p;
}
static inline bool tpl_digit(unsigned char c) { return c >= '0' && c <= '9'; }
static inline bool tpl_hex(unsigned char c) { return tpl_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'); }

// p at the opening quote; returns the position after the closing quote, or nullptr. *esc = the string had escapes.
static inline const unsigned char* tpl_string(const unsigned char* p, const unsigned char* e, bool* esc) {
    p++;
    while (p < e) {
        const unsigned char c = *p++;
        if (c == '"') return p;
        if (c == '\\') {
            if (p >= e) return nullptr;
            const unsigned char x = *p++;
            *esc = true;
            if (x == 'u') {
                if (e - p < 4 || !tpl_hex(p[0]) || !tpl_hex(p[1]) || !tpl_hex(p[2]) || !tpl_hex(p[3])) return nullptr;
                p += 4;
            } else if (x != '"' && x != '\\' && x != '/' && x != 'b' && x != 'f' && x != 'n' && x != 'r' && x != 't') {
                return nullptr;
            }
        } else if (c < 0x20) {
            return nullptr;                                  // raw control character inside a string
        }
    }
    return nullptr;                                          // unterminated
}

static inline const unsigned char* tpl_number(const unsigned char* p, const unsigned char* e) {
    if (p < e && *p == '-') p++;
    if (p >= e) return nullptr;
    if (*p == '0') p++;
    else if (*p >= '1' && *p <= '9') { while (p < e && tpl_digit(*p)) p++; }
    else return nullptr;
    if (p < e && *p == '.') {
        p++;
        if (p >= e || !tpl_digit(*p)) return nullptr;
        while (p < e && tpl_digit(*p)) p++;
    }
    if (p < e && (*p == 'e' || *p == 'E')) {
        p++;
        if (p < e && (*p == '+' || *p == '-')) p++;
        if (p >= e || !tpl_digit(*p)) return nullptr;
        while (p < e && tpl_digit(*p)) p++;
    }
    return p;
}

// Strict validation of the whole text. Root object only. Also rejects a second top-level "header" key and top-level
// keys with escapes (so "the first header" can't differ from what libjson would pick).
static bool tpl_json_valid(const char* d, size_t n) {
    const unsigned char* p = (const unsigned char*)d;
    const unsigned char* const e = p + n;
    if (n >= 3 && p[0] == 0xEF && p[1] == 0xBB && p[2] == 0xBF) p += 3;
    char stack[512];                                         // '{' or '['; deeper files are left to the engine
    int sp = 0, headers = 0;
    p = tpl_skip_ws(p, e);
    if (p >= e || *p != '{') return false;
value:
    if (p >= e) return false;
    switch (*p) {
    case '{':
        if (sp == (int)sizeof(stack)) return false;
        stack[sp++] = '{';
        p = tpl_skip_ws(p + 1, e);
        if (p < e && *p == '}') { p++; sp--; goto after_value; }
        goto key;
    case '[':
        if (sp == (int)sizeof(stack)) return false;
        stack[sp++] = '[';
        p = tpl_skip_ws(p + 1, e);
        if (p < e && *p == ']') { p++; sp--; goto after_value; }
        goto value;
    case '"': {
        bool esc = false;
        p = tpl_string(p, e, &esc);
        if (!p) return false;
        goto after_value;
    }
    case 't': if (e - p < 4 || memcmp(p, "true", 4) != 0) return false;  p += 4; goto after_value;
    case 'f': if (e - p < 5 || memcmp(p, "false", 5) != 0) return false; p += 5; goto after_value;
    case 'n': if (e - p < 4 || memcmp(p, "null", 4) != 0) return false;  p += 4; goto after_value;
    default:
        p = tpl_number(p, e);
        if (!p) return false;
        goto after_value;
    }
key: {
    if (p >= e || *p != '"') return false;
    const unsigned char* ks = p;
    bool esc = false;
    p = tpl_string(p, e, &esc);
    if (!p) return false;
    if (sp == 1) {
        if (esc) return false;
        if (p - ks == 8 && memcmp(ks, "\"header\"", 8) == 0 && ++headers > 1) return false;
    }
    p = tpl_skip_ws(p, e);
    if (p >= e || *p != ':') return false;
    p = tpl_skip_ws(p + 1, e);
    goto value;
}
after_value:
    p = tpl_skip_ws(p, e);
    if (sp == 0) return p == e;                              // root closed: only whitespace may follow
    if (p >= e) return false;
    if (*p == ',') {
        p = tpl_skip_ws(p + 1, e);
        if (stack[sp - 1] == '{') goto key;
        goto value;
    }
    if (*p == (stack[sp - 1] == '{' ? '}' : ']')) { p++; sp--; goto after_value; }
    return false;
}

static size_t tpl_header_only(char* d, size_t n) {
    size_t i = 0;
    if (n >= 3 && (uint8_t)d[0] == 0xEF && (uint8_t)d[1] == 0xBB && (uint8_t)d[2] == 0xBF) i = 3;
    while (i < n && tpl_ws(d[i])) i++;
    if (i >= n || d[i] != '{') return 0;
    i++;
    while (i < n && tpl_ws(d[i])) i++;
    if (n - i < 8 || memcmp(d + i, "\"header\"", 8) != 0) return 0;
    const size_t keyStart = i;
    i += 8;
    while (i < n && tpl_ws(d[i])) i++;
    if (i >= n || d[i] != ':') return 0;
    i++;
    while (i < n && tpl_ws(d[i])) i++;
    if (i >= n || d[i] != '{') return 0;
    int depth = 0;
    bool inStr = false, closed = false;
    for (; i < n; i++) {
        const char c = d[i];
        if (inStr) {
            if (c == '\\') i++;                      // skip the escaped character
            else if (c == '"') inStr = false;
            continue;
        }
        if (c == '"') inStr = true;
        else if (c == '{' || c == '[') depth++;
        else if (c == '}' || c == ']') {
            if (--depth == 0) { i++; closed = true; break; }
        }
    }
    if (!closed || inStr) return 0;
    size_t j = i;
    while (j < n && tpl_ws(d[j])) j++;
    if (j >= n || (d[j] != ',' && d[j] != '}')) return 0;
    const size_t len = i - keyStart;                 // "header" ... }  (key, colon, object)
    if (len + 2 >= n) return 0;                      // nothing to gain
    if (!tpl_json_valid(d, n)) return 0;             // damaged file: the engine gets it whole, exactly as today
    memmove(d + 1, d + keyStart, len);
    d[0] = '{';
    d[1 + len] = '}';
    d[2 + len] = '\0';
    return len + 2;
}

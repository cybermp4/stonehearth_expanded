// savestat.cpp - bytes per object type in a Stonehearth server_state.bin (dm::Store::Save 0x40FD40 layout):
// varint len + Protocol::Store header, varint len + index message (0x40FF20), varint count, count x (varint len + Protocol::Object).
// Object fields are listed generically (field number, wire type); varint fields with few distinct values are the type.
#include <stdio.h>
#include <stdint.h>
#include <vector>
#include <map>
#include <string>
#include <algorithm>
static bool rv(const uint8_t*& p, const uint8_t* e, uint64_t& v) {
    v = 0; int s = 0;
    while (p < e) { uint8_t b = *p++; v |= (uint64_t)(b & 0x7F) << s; if (!(b & 0x80)) return true; s += 7; if (s > 63) return false; }
    return false;
}
static bool r32(const uint8_t*& p, const uint8_t* e, uint64_t& v) { if (p + 4 > e) return false; v = *(const uint32_t*)p; p += 4; return true; }
int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: savestat server_state.bin\n"); return 1; }
    FILE* f = fopen(argv[1], "rb"); if (!f) { printf("open failed\n"); return 1; }
    _fseeki64(f, 0, SEEK_END); int64_t sz = _ftelli64(f); _fseeki64(f, 0, SEEK_SET);
    std::vector<uint8_t> buf((size_t)sz); fread(buf.data(), 1, (size_t)sz, f); fclose(f);
    const uint8_t* p = buf.data(); const uint8_t* e = p + sz;
    uint64_t l1, l2, n;
    r32(p, e, l1); printf("header %llu bytes\n", (unsigned long long)l1); p += l1;
    r32(p, e, l2); printf("index  %llu bytes\n", (unsigned long long)l2); p += l2;
    r32(p, e, n);  printf("objects %llu, rest %lld bytes\n", (unsigned long long)n, (long long)(e - p));
    // per object: fields
    std::map<int, std::map<uint64_t, uint64_t>> varVals;           // field -> value -> count (capped)
    struct Agg { uint64_t n = 0, bytes = 0, valueBytes = 0, maxBytes = 0; };
    std::vector<std::vector<std::pair<int, uint64_t>>> objVars; objVars.reserve((size_t)n);
    std::vector<uint64_t> objLen, objVal; objLen.reserve((size_t)n); objVal.reserve((size_t)n); std::vector<std::string> kinds; kinds.reserve((size_t)n);
    for (uint64_t i = 0; i < n; i++) {
        uint64_t len; if (!r32(p, e, len) || p + len > e) { printf("bad object %llu\n", (unsigned long long)i); return 1; }
        const uint8_t* q = p; const uint8_t* qe = p + len; p += len;
        std::vector<std::pair<int, uint64_t>> vars; uint64_t vbytes = 0; kinds.push_back("");
        while (q < qe) {
            uint64_t tag; rv(q, qe, tag); int fn = (int)(tag >> 3), wt = (int)(tag & 7);
            if (wt == 0) { uint64_t v; rv(q, qe, v); vars.push_back({ fn, v }); auto& m = varVals[fn]; if (m.size() < 200 || m.count(v)) m[v]++; }
            else if (wt == 2) { uint64_t l; rv(q, qe, l); { const uint8_t* r = q; const uint8_t* re = q + l; char kb[64]; int nk = 0; std::string k = "ld" + std::to_string(fn) + ":"; while (r < re && nk < 3) { uint64_t t2; if (!rv(r, re, t2)) break; int f2 = (int)(t2 >> 3), w2 = (int)(t2 & 7); snprintf(kb, sizeof kb, "%s%d/%d", nk ? "," : "", f2, w2); k += kb; nk++; uint64_t v2; if (w2 == 0) rv(r, re, v2); else if (w2 == 2) { rv(r, re, v2); r += v2; } else if (w2 == 5) r += 4; else if (w2 == 1) r += 8; else break; } kinds.back() = k; } q += l; vbytes += l; }
            else if (wt == 5) q += 4; else if (wt == 1) q += 8; else { printf("wire type %d\n", wt); break; }
        }
        objVars.push_back(vars); objLen.push_back(len); objVal.push_back(vbytes);
    }
    int typeField = -1; size_t best = 1 << 30;
    for (auto& kv : varVals) { printf("varint field %d: %zu distinct values (capped at 200)\n", kv.first, kv.second.size()); if (kv.second.size() < best && kv.second.size() > 1) { best = kv.second.size(); typeField = kv.first; } }
    printf("type field = %d\n", typeField);
    std::map<uint64_t, Agg> by;
    for (size_t i = 0; i < objVars.size(); i++) {
        uint64_t t = ~0ull; for (auto& v : objVars[i]) if (v.first == typeField) t = v.second;
        Agg& a = by[t]; a.n++; a.bytes += objLen[i]; a.valueBytes += objVal[i]; if (objLen[i] > a.maxBytes) a.maxBytes = objLen[i];
    }
    printf("type\tobjects\tMB\tavg_bytes\tmax_bytes\n");
    for (auto& kv : by) printf("%lld\t%llu\t%.2f\t%.0f\t%llu\n", (long long)kv.first, (unsigned long long)kv.second.n, kv.second.bytes / 1048576.0,
                               (double)kv.second.bytes / kv.second.n, (unsigned long long)kv.second.maxBytes);
    for (uint64_t want : { 5ull, 1004ull, 2ull, 1026ull }) { std::map<std::string, Agg> bk; for (size_t i = 0; i < objVars.size(); i++) { uint64_t t = ~0ull; for (auto& v : objVars[i]) if (v.first == typeField) t = v.second; if (t != want) continue; Agg& a = bk[kinds[i]]; a.n++; a.bytes += objLen[i]; if (objLen[i] > a.maxBytes) a.maxBytes = objLen[i]; }
        std::vector<std::pair<std::string, Agg>> v(bk.begin(), bk.end()); std::sort(v.begin(), v.end(), [](auto& a, auto& b) { return a.second.bytes > b.second.bytes; });
        printf("type %llu by value shape (outer field: first inner field/wire):\n", (unsigned long long)want); for (size_t k = 0; k < v.size() && k < 25; k++) printf("  %-40s %9llu objects %8.2f MB avg %6.0f max %llu\n", v[k].first.c_str(), (unsigned long long)v[k].second.n, v[k].second.bytes / 1048576.0, (double)v[k].second.bytes / v[k].second.n, (unsigned long long)v[k].second.maxBytes); }
    // biggest objects
    std::vector<std::pair<uint64_t, size_t>> big; for (size_t i = 0; i < objLen.size(); i++) big.push_back({ objLen[i], i });
    std::sort(big.begin(), big.end(), [](auto& a, auto& b) { return a.first > b.first; });
    printf("largest objects:\n");
    for (size_t k = 0; k < 15 && k < big.size(); k++) {
        printf("  %llu bytes:", (unsigned long long)big[k].first);
        for (auto& v : objVars[big[k].second]) printf(" f%d=%llu", v.first, (unsigned long long)v.second);
        printf("\n");
    }
    return 0;
}

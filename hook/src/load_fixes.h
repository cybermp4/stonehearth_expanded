// load_fixes.h - load-time fixes (docs\load_time.md section 6). Included by stonehearth_expanded.cpp after load_prof.h.
//
// mod_hash_cache=1 | 2 (verify)
//   Every ResourceManager reload (startup, then twice per save load) hashes every mod in full: 0x70F3F0 reads a .smod
//   whole and SHA-256s it, 0x70EB50 walks a folder mod and digests every file. The hash is real data (compared with
//   mod_checksums, served to Lua by radiant:discover_mods_and_version / radiant:get_all_mods, written to every save's
//   server_metadata.json), so the cache returns the engine's own earlier result, never a made-up value. Key: kind + path +
//   fingerprint (a .smod: size and last-write time; a folder: name, size and last-write time of every file below it,
//   junctions followed). Persisted in <game>\stonehearth_expanded_cache\mod_hashes.tsv so startup benefits too. Mode 2 computes the hash
//   anyway on a hit and counts mismatches (expected 0).
//
// canon_memo=1 | 2 (verify)
//   Resource path parsing (0x726960, used by every JSON lookup, override check, mixin and require) calls 0x73D750 =
//   boost::filesystem::relative(p, base), whose weakly_canonical/canonical query the file system once per path component
//   for both paths (the top kernel leaf of the whole load, ~11 s server + ~14 s client on the 200 save). The memo maps
//   (p, base) -> the engine's own result for the whole game session (capped at 150,000 entries). It is NOT emptied at a
//   ResourceManager reload: the result depends only on the two path strings and on junctions/symlinks on disk, and the
//   title screen resolves the same files that the load resolves again seconds later. The returned boost path (a std::wstring) is built with the engine's operator new, so the
//   engine frees it as its own. Mode 2 calls the engine anyway on a hit and compares (expected 0 mismatches).

static const Site kSiteModHashFile = { 0x70F3F0, {0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x53,0x56,0x57,0x48,0x81,0xEC}, 5, "ResourceManager: hash .smod (0x70F3F0)" };
static const Site kSiteModHashDir  = { 0x70EB50, {0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x53,0x56,0x57,0x41,0x54,0x41}, 5, "ResourceManager: hash folder mod (0x70EB50)" };
static const Site kSitePathRelative = { 0x73D750, {0x40,0x53,0x48,0x83,0xEC,0x30,0x45,0x33,0xC9,0xC7,0x44,0x24,0x20,0x00,0x00,0x00}, 6, "path relative() wrapper (0x73D750)" };
static const uint32_t kRvaStrAssign = 0xE56E0;   // std::string::assign(this, const char*, size_t)

typedef uint64_t (*lf_hash_fn_t)(uint64_t out, uint64_t path);
typedef uint64_t (*lf_rel_fn_t)(uint64_t out, uint64_t p, uint64_t base);
typedef uint64_t (*lf_assign_t)(uint64_t self, const char* s, size_t n);
static lf_hash_fn_t g_mhFileOrig, g_mhDirOrig;
static lf_rel_fn_t g_relOrig;
static lf_assign_t g_strAssign;

// MSVC x64 std::basic_string: +0 inline buffer / heap pointer, +0x10 size, +0x18 capacity (inline while capacity < 16 bytes)
static bool lf_wview(uint64_t s, const wchar_t** p, size_t* n) {
    __try {
        size_t sz = *(size_t*)(s + 0x10), cap = *(size_t*)(s + 0x18);
        if (sz > cap || cap > (1u << 20)) return false;
        *p = cap < 8 ? (const wchar_t*)s : *(const wchar_t**)s; *n = sz;
        if (!*p) return false;
        volatile wchar_t c = sz ? (*p)[sz - 1] : 0; (void)c;
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static bool lf_nview(uint64_t s, const char** p, size_t* n) {
    __try {
        size_t sz = *(size_t*)(s + 0x10), cap = *(size_t*)(s + 0x18);
        if (sz > cap || cap > (1u << 24)) return false;
        *p = cap < 16 ? (const char*)s : *(const char**)s; *n = sz;
        if (!*p) return false;
        volatile char c = sz ? (*p)[sz - 1] : 0; (void)c;
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static uint64_t lf_fnv(uint64_t h, const void* d, size_t n) { const uint8_t* b = (const uint8_t*)d; for (size_t i = 0; i < n; i++) { h ^= b[i]; h *= 1099511628211ull; } return h; }
static std::string lf_utf8(const std::wstring& w) {
    if (w.empty()) return std::string();
    int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), nullptr, 0, nullptr, nullptr);
    std::string s(n, '\0'); WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), &s[0], n, nullptr, nullptr); return s;
}

// ---- canon_memo ----------------------------------------------------------------------------------------------------
struct LfKey { uint64_t a, b; bool operator==(const LfKey& o) const { return a == o.a && b == o.b; } };
struct LfKeyHash { size_t operator()(const LfKey& k) const { return (size_t)(k.a ^ (k.b * 0x9E3779B97F4A7C15ull)); } };
static std::unordered_map<LfKey, std::wstring, LfKeyHash>* g_cm;
static SRWLOCK g_cmLock = SRWLOCK_INIT;
static volatile LONG64 g_cmHits, g_cmMiss, g_cmMismatch, g_cmBypass, g_cmClears;
static const size_t kCmMaxEntries = 150000;

static bool lf_make_wstring(uint64_t out, const std::wstring& v) {   // construct a std::wstring in raw memory `out`
    size_t n = v.size();
    if (n < 8) {
        memcpy((void*)out, v.data(), n * sizeof(wchar_t)); ((wchar_t*)out)[n] = 0;
        *(size_t*)(out + 0x10) = n; *(size_t*)(out + 0x18) = 7; return true;
    }
    size_t cap = n | 7;
    if ((cap + 1) * sizeof(wchar_t) > 0xFFF) return false;   // the engine frees >= 4 KB blocks with the aligned scheme: not ours
    static const char kNothrow = 0;
    wchar_t* p = (wchar_t*)g_opNewNothrow((cap + 1) * sizeof(wchar_t), &kNothrow);
    if (!p) return false;
    memcpy(p, v.data(), n * sizeof(wchar_t)); p[n] = 0;
    *(wchar_t**)out = p; *(size_t*)(out + 0x10) = n; *(size_t*)(out + 0x18) = cap;
    return true;
}
static volatile LONG64 g_cmBytes;   // approximate memo size (values + nodes)
static void lf_cm_log(const char* why) {
    logf("canon_memo (%s): hits %lld, misses %lld, mismatches %lld, bypassed %lld, entries %zu (~%.1f MB)", why,
         (long long)g_cmHits, (long long)g_cmMiss, (long long)g_cmMismatch, (long long)g_cmBypass, g_cm ? g_cm->size() : (size_t)0,
         g_cmBytes / 1048576.0);
}
static void lf_cm_reload_note() {   // called once per hashed module; logs at the first one of a reload (calls > 5 s apart)
    static int64_t last;
    if (!g_cm) return;
    LARGE_INTEGER q; QueryPerformanceCounter(&q);
    if (last == 0 || ticks_to_ms(q.QuadPart - last) > 5000) lf_cm_log("ResourceManager reload starts");
    last = q.QuadPart;
}
static uint64_t hk_path_relative(uint64_t out, uint64_t p, uint64_t base) {
    const wchar_t *pp, *bp; size_t pn, bn;
    if (!lf_wview(p, &pp, &pn) || !lf_wview(base, &bp, &bn)) { InterlockedIncrement64(&g_cmBypass); return g_relOrig(out, p, base); }
    static const wchar_t kSep = 0xFFFF;
    LfKey k;
    k.a = lf_fnv(lf_fnv(lf_fnv(14695981039346656037ull, pp, pn * 2), &kSep, 2), bp, bn * 2) ^ (pn << 48);
    k.b = lf_fnv(lf_fnv(lf_fnv(0x84222325CBF29CE4ull, bp, bn * 2), &kSep, 2), pp, pn * 2) ^ (bn << 48);
    std::wstring hitVal; bool hit = false;
    AcquireSRWLockShared(&g_cmLock);
    auto it = g_cm->find(k);
    if (it != g_cm->end()) { hitVal = it->second; hit = true; }
    ReleaseSRWLockShared(&g_cmLock);
    if (hit && g_feat.canonMemo == 1) {
        if (lf_make_wstring(out, hitVal)) {
            LONG64 h = InterlockedIncrement64(&g_cmHits);
            if ((h % 200000) == 0) lf_cm_log("progress");
            return out;
        }
        InterlockedIncrement64(&g_cmBypass);
    }
    uint64_t r = g_relOrig(out, p, base);
    const wchar_t* rp; size_t rn;
    if (!lf_wview(out, &rp, &rn)) { InterlockedIncrement64(&g_cmBypass); return r; }
    if (hit) {   // verify mode
        InterlockedIncrement64(&g_cmHits);
        if (rn != hitVal.size() || memcmp(rp, hitVal.data(), rn * 2) != 0) {
            LONG64 m = InterlockedIncrement64(&g_cmMismatch);
            if (m <= 10) logf("canon_memo MISMATCH #%lld: p=%s base=%s engine=%s memo=%s", (long long)m, lf_utf8(std::wstring(pp, pn)).c_str(),
                              lf_utf8(std::wstring(bp, bn)).c_str(), lf_utf8(std::wstring(rp, rn)).c_str(), lf_utf8(hitVal).c_str());
        }
        return r;
    }
    InterlockedIncrement64(&g_cmMiss);
    AcquireSRWLockExclusive(&g_cmLock);
    if (g_cm->size() < kCmMaxEntries && g_cm->emplace(k, std::wstring(rp, rn)).second) g_cmBytes += 64 + (rn < 8 ? 0 : (rn + 8) * 2);
    ReleaseSRWLockExclusive(&g_cmLock);
    return r;
}

// ---- mod_hash_cache ------------------------------------------------------------------------------------------------
static std::unordered_map<std::string, std::string>* g_mh;   // "F|fp|path" or "D|fp|path" -> hash text
static SRWLOCK g_mhLock = SRWLOCK_INIT;
static bool g_mhLoaded;
static wchar_t g_mhFile[MAX_PATH];
static volatile LONG64 g_mhHits, g_mhMiss, g_mhMismatch, g_mhCalls;
static double g_mhFpMs, g_mhOrigMs;

static void lf_walk(std::wstring& dir, size_t rootLen, int depth, std::vector<std::pair<std::wstring, uint64_t>>& out) {
    if (depth > 64) return;
    size_t keep = dir.size();
    dir += L"\\*";
    WIN32_FIND_DATAW fd;
    HANDLE h = FindFirstFileExW(dir.c_str(), FindExInfoBasic, &fd, FindExSearchNameMatch, nullptr, FIND_FIRST_EX_LARGE_FETCH);
    dir.resize(keep);
    if (h == INVALID_HANDLE_VALUE) return;
    do {
        if (fd.cFileName[0] == L'.' && (!fd.cFileName[1] || (fd.cFileName[1] == L'.' && !fd.cFileName[2]))) continue;
        size_t k2 = dir.size();
        dir += L'\\'; dir += fd.cFileName;
        if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) lf_walk(dir, rootLen, depth + 1, out);
        else {
            uint64_t v = ((uint64_t)fd.nFileSizeHigh << 32 | fd.nFileSizeLow) * 0x9E3779B97F4A7C15ull
                       ^ ((uint64_t)fd.ftLastWriteTime.dwHighDateTime << 32 | fd.ftLastWriteTime.dwLowDateTime);
            out.emplace_back(dir.substr(rootLen), v);
        }
        dir.resize(k2);
    } while (FindNextFileW(h, &fd));
    FindClose(h);
}
static bool lf_fingerprint(const std::wstring& path, bool isDir, uint64_t* fp) {
    if (!isDir) {
        WIN32_FILE_ATTRIBUTE_DATA a;
        if (!GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &a) || (a.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) return false;
        uint64_t h = 14695981039346656037ull;
        h = lf_fnv(h, &a.nFileSizeHigh, 4); h = lf_fnv(h, &a.nFileSizeLow, 4); h = lf_fnv(h, &a.ftLastWriteTime, 8);
        *fp = h; return true;
    }
    std::vector<std::pair<std::wstring, uint64_t>> files; files.reserve(4096);
    std::wstring d = path; while (!d.empty() && (d.back() == L'\\' || d.back() == L'/')) d.pop_back();
    lf_walk(d, d.size(), 0, files);
    std::sort(files.begin(), files.end());
    uint64_t h = 14695981039346656037ull; uint64_t n = files.size();
    h = lf_fnv(h, &n, 8);
    for (auto& f : files) { h = lf_fnv(h, f.first.data(), f.first.size() * 2); h = lf_fnv(h, &f.second, 8); }
    *fp = h; return true;
}
static void lf_mh_load() {   // under the exclusive lock
    if (g_mhLoaded) return;
    g_mhLoaded = true;
    wchar_t exe[MAX_PATH]; GetModuleFileNameW(nullptr, exe, MAX_PATH);
    std::wstring root(exe);
    for (int up = 0; up < 2; up++) { size_t s = root.find_last_of(L"\\/"); if (s != std::wstring::npos) root.resize(s); }   // ...\x64\Stonehearth.exe -> game root
    std::wstring dir = root + L"\\stonehearth_expanded_cache";
    CreateDirectoryW(dir.c_str(), nullptr);
    swprintf_s(g_mhFile, L"%s\\mod_hashes.tsv", dir.c_str());
    FILE* f = _wfsopen(g_mhFile, L"r", _SH_DENYNO);
    size_t n = 0, lines = 0, gone = 0;
    // The file is appended to on every changed mod and was never compacted (1.1 log limits, user 2026-12-08: "rewrite it
    // at start with only the current mods' entries"): per kind + path only the newest line counts (an updated mod appends
    // a new fingerprint; the older one only returns if the mod is rolled back, then it is one re-hash), and a path that
    // no longer exists drops out. Rewritten (temp file + replace) only when something was dropped.
    struct Kept { std::string kind, fp, hash, path; };
    std::vector<Kept> kept;
    std::unordered_map<std::string, size_t> byPath;   // "kind|path" -> index in kept
    if (f) {
        char line[4096];
        while (fgets(line, sizeof(line), f)) {   // kind \t fp \t hash \t path
            char* t1 = strchr(line, '\t'); if (!t1) continue; char* t2 = strchr(t1 + 1, '\t'); if (!t2) continue;
            char* t3 = strchr(t2 + 1, '\t'); if (!t3) continue;
            size_t L = strlen(t3 + 1); while (L && (t3[1 + L - 1] == '\n' || t3[1 + L - 1] == '\r')) L--;
            lines++;
            Kept k{ std::string(line, t1 - line), std::string(t1 + 1, t2 - t1 - 1), std::string(t2 + 1, t3 - t2 - 1), std::string(t3 + 1, L) };
            const std::string pk = k.kind + "|" + k.path;
            auto it = byPath.find(pk);
            if (it != byPath.end()) kept[it->second] = std::move(k);
            else { byPath.emplace(pk, kept.size()); kept.push_back(std::move(k)); }
        }
        fclose(f);
    }
    std::vector<Kept> live;
    live.reserve(kept.size());
    for (Kept& k : kept) {
        static wchar_t wpath[4096];   // (under the exclusive lock)
        const int wn = MultiByteToWideChar(CP_UTF8, 0, k.path.data(), (int)k.path.size(), wpath, 4095);
        if (wn <= 0) { gone++; continue; }
        wpath[wn] = 0;
        if (GetFileAttributesW(wpath) == INVALID_FILE_ATTRIBUTES) { gone++; continue; }
        (*g_mh)[k.kind + "|" + k.fp + "|" + k.path] = k.hash; n++;
        live.push_back(std::move(k));
    }
    if (lines > live.size()) {
        wchar_t tmp[MAX_PATH]; swprintf_s(tmp, L"%s.tmp", g_mhFile);
        bool ok = false;
        if (FILE* w = _wfsopen(tmp, L"w", _SH_DENYWR)) {
            ok = true;
            for (const Kept& k : live) if (fprintf(w, "%s\t%s\t%s\t%s\n", k.kind.c_str(), k.fp.c_str(), k.hash.c_str(), k.path.c_str()) < 0) ok = false;
            if (fclose(w) != 0) ok = false;
        }
        ok = ok && MoveFileExW(tmp, g_mhFile, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
        if (!ok) DeleteFileW(tmp);
        logf("mod_hash_cache: file compacted%s: %zu lines -> %zu (older fingerprints of the same mod %zu, mods no longer there %zu)",
             ok ? "" : " FAILED (kept as it was)", lines, live.size(), lines - kept.size(), gone);
    }
    logf("mod_hash_cache: %zu cached hashes from %ls", n, g_mhFile);
}
static uint64_t lf_mh_common(uint64_t out, uint64_t path, bool isDir) {
    stp_note_first_hash();   // start_probe.h: end of the start-up window
    lf_cm_reload_note();
    lf_hash_fn_t orig = isDir ? g_mhDirOrig : g_mhFileOrig;
    if (!g_feat.modHashCache) return orig(out, path);
    const wchar_t* wp; size_t wn;
    if (!lf_wview(path, &wp, &wn) || !wn || wn > 4000) return orig(out, path);
    std::wstring p(wp, wn);
    LARGE_INTEGER q0, q1, q2; QueryPerformanceCounter(&q0);
    uint64_t fp;
    if (!lf_fingerprint(p, isDir, &fp)) return orig(out, path);
    QueryPerformanceCounter(&q1);
    char fph[24]; sprintf_s(fph, "%016llX", (unsigned long long)fp);
    std::string pu = lf_utf8(p);
    std::string key = std::string(isDir ? "D" : "F") + "|" + fph + "|" + pu;
    std::string cached; bool hit = false;
    AcquireSRWLockExclusive(&g_mhLock);
    lf_mh_load();
    auto it = g_mh->find(key);
    if (it != g_mh->end()) { cached = it->second; hit = true; }
    ReleaseSRWLockExclusive(&g_mhLock);
    double fpMs = ticks_to_ms(q1.QuadPart - q0.QuadPart);
    g_mhFpMs += fpMs; InterlockedIncrement64(&g_mhCalls);
    if (hit && g_feat.modHashCache == 1) {
        *(size_t*)(out + 0x18) = 15; *(size_t*)(out + 0x10) = 0; *(char*)out = 0;   // empty std::string, then the engine's assign
        g_strAssign(out, cached.data(), cached.size());
        InterlockedIncrement64(&g_mhHits);
        logf("mod_hash_cache: hit  %s %s (fingerprint %.1f ms)", isDir ? "folder" : "smod  ", pu.c_str(), fpMs);
        return out;
    }
    uint64_t r = orig(out, path);
    QueryPerformanceCounter(&q2);
    double hashMs = ticks_to_ms(q2.QuadPart - q1.QuadPart); g_mhOrigMs += hashMs;
    const char* hp; size_t hn;
    if (!lf_nview(out, &hp, &hn)) return r;
    std::string h(hp, hn);
    if (hit) {   // verify mode
        InterlockedIncrement64(&g_mhHits);
        bool same = h == cached;
        if (!same) InterlockedIncrement64(&g_mhMismatch);
        logf("mod_hash_cache: %s %s %s (fingerprint %.1f ms, engine hash %.1f ms)", same ? "verified" : "MISMATCH", isDir ? "folder" : "smod  ",
             pu.c_str(), fpMs, hashMs);
        return r;
    }
    InterlockedIncrement64(&g_mhMiss);
    bool zero = h.find_first_not_of('0') == std::string::npos;   // never cache the "00..." placeholder
    if (!zero && h.find_first_of("\t\r\n") == std::string::npos) {
        AcquireSRWLockExclusive(&g_mhLock);
        (*g_mh)[key] = h;
        FILE* f = _wfsopen(g_mhFile, L"a", _SH_DENYWR);
        if (f) { fprintf(f, "%s\t%s\t%s\t%s\n", isDir ? "D" : "F", fph, h.c_str(), pu.c_str()); fclose(f); }
        ReleaseSRWLockExclusive(&g_mhLock);
    }
    logf("mod_hash_cache: miss %s %s (fingerprint %.1f ms, engine hash %.1f ms)", isDir ? "folder" : "smod  ", pu.c_str(), fpMs, hashMs);
    return r;
}
static uint64_t hk_mh_file(uint64_t out, uint64_t path) { return lf_mh_common(out, path, false); }
static uint64_t hk_mh_dir(uint64_t out, uint64_t path) { return lf_mh_common(out, path, true); }

// The Lua DLL's hash gate (hook\lua51\src\lradiant_hookload.c): when our Lua DLL loaded us, its DllMain - before any
// engine code ran - pointed the two hash functions (0x70F3F0, 0x70EB50) at a gate that holds an early hash (bounded)
// until we register. We then register both detours in one call, so both are in at the same moment and before the
// engine's first hash, whatever the timing. A dev start through the injector has no gate: install_hook as before.
typedef int (*lf_gate_t)(void*, void*, void**, void**);
typedef int (*lf_gate_stats_t)(double*, int);
static bool g_lfGate;                                     // the hash hooks went through the gate
static lf_gate_t lf_gate() {
    HMODULE l = GetModuleHandleW(L"lua-5.1.5.dll");
    return l ? (lf_gate_t)GetProcAddress(l, "radiant_hookgate") : nullptr;
}
// open the gate to the engine's own hashes: we will not register now (refused, off, or later at ~3 s); no-op without one
static void lf_gate_release(const char* why) {
    lf_gate_t g = lf_gate();
    if (g && !g_lfGate && g(nullptr, nullptr, nullptr, nullptr)) logf("hash gate (Lua DLL): opened to the engine's own hashes (%s)", why);
}
// the gate's stats (radiant_hookgate_stats, 8 values: see lradiant_hookload.c); false without the export (the stock Lua DLL)
static bool lf_gate_read(double v[8]) {
    HMODULE l = GetModuleHandleW(L"lua-5.1.5.dll");
    lf_gate_stats_t s = l ? (lf_gate_stats_t)GetProcAddress(l, "radiant_hookgate_stats") : nullptr;
    return s && s(v, 8) >= 7;
}
static bool lf_gate_stats(double v[8]) { return lf_gate_read(v) && v[0]; }   // v[0]: armed (both sites point at the gate)
static void lf_gate_report() {
    double v[8] = {};
    if (!lf_gate_read(v)) return;
    if (!v[0]) {                                           // v[7]: why not (nothing was written into the engine)
        const int r = (int)v[7];
        logf("hash gate (Lua DLL): not armed - %s", r == 0 ? "not tried (the Lua DLL did not start this hook: a dev injector start)" :
             r == -1 ? "no stonehearthd.dll" : r == -2 ? "not the 1.1.0.949 engine (headers / TimeDateStamp / SizeOfImage)" :
             r == -3 ? "the bytes at a hash site differ" : r == -4 ? "no near memory / no event" : "unknown reason");
        return;
    }
    logf("hash gate (Lua DLL): %.0f hash calls so far; first %.1f ms after the gate was armed, gate opened at %.1f ms; %.0f call(s) "
         "waited, longest %.1f ms; %.0f timeout(s)", v[1], v[5], v[6], v[2], v[4], v[3]);
}

static void lf_install(uint8_t* eng) {
    if (!g_feat.modHashCache && !g_feat.canonMemo) { lf_gate_release("mod_hash_cache and canon_memo off"); return; }
    g_opNewNothrow = (op_new_nothrow_t)(eng + kRvaOpNewNothrow);
    g_opDelete = (op_delete_t)(eng + kRvaOpDelete);
    g_strAssign = (lf_assign_t)(eng + kRvaStrAssign);
    static const uint8_t kAssignExpect[8] = { 0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x74 };
    if (memcmp(eng + kRvaStrAssign, kAssignExpect, 8) != 0) { logf("REFUSED load fixes: std::string::assign bytes differ"); lf_gate_release("load fixes refused"); return; }
    if (g_feat.canonMemo) g_cm = new std::unordered_map<LfKey, std::wstring, LfKeyHash>();   // before hk_mh_* can run
    g_mh = new std::unordered_map<std::string, std::string>();
    // the hash hooks first (the engine's first mod scan is ~0.15-0.2 s after start); they also log the canon memo stats
    // at each reload, so they are installed for either feature
    lf_gate_t gate = lf_gate();
    double gv[8] = {};
    if (gate && lf_gate_stats(gv)) {
        // armed, so the registration below cannot fail. The "hooked" lines (install_hook's format; launcher\test\
        // start_paths_test.ps1 reads them) go first: a hash held at the gate runs - and logs - the moment we register
        logf("hooked %-34s at %p (stolen %zu, through the Lua DLL's hash gate)", kSiteModHashFile.name, eng + kSiteModHashFile.rva, kSiteModHashFile.stolen);
        logf("hooked %-34s at %p (stolen %zu, through the Lua DLL's hash gate)", kSiteModHashDir.name, eng + kSiteModHashDir.rva, kSiteModHashDir.stolen);
        if (gv[1] > 0) logf("mod hash hooks: both registered at once through the Lua DLL's hash gate (%.0f hash call(s) at the gate so far, the first %.1f ms after arming)", gv[1], gv[5]);
        else logf("mod hash hooks: both registered at once through the Lua DLL's hash gate (no hash call yet)");
        g_lfGate = gate((void*)hk_mh_file, (void*)hk_mh_dir, (void**)&g_mhFileOrig, (void**)&g_mhDirOrig) != 0;
    }
    if (!g_lfGate) {
        install_hook(eng + kSiteModHashFile.rva, kSiteModHashFile.expect, kSiteModHashFile.stolen, (void*)hk_mh_file, kSiteModHashFile.name, (void**)&g_mhFileOrig);
        install_hook(eng + kSiteModHashDir.rva, kSiteModHashDir.expect, kSiteModHashDir.stolen, (void*)hk_mh_dir, kSiteModHashDir.name, (void**)&g_mhDirOrig);
    }
    if (g_feat.canonMemo) {
        if (g_feat.engAlloc) logf("canon_memo: note eng_alloc=1 (strings come from the engine's own operator new, so ownership routing applies)");
        install_hook(eng + kSitePathRelative.rva, kSitePathRelative.expect, kSitePathRelative.stolen, (void*)hk_path_relative, kSitePathRelative.name, (void**)&g_relOrig);
        logf("canon_memo (boost relative() memo for the session, max %zu entries): %s%s", kCmMaxEntries, g_relOrig ? "ON" : "OFF (hook failed)",
             g_feat.canonMemo >= 2 ? " + verify every hit" : "");
    }
    logf("mod_hash_cache (same hash when size/mtime/file list are unchanged): %s%s", !g_feat.modHashCache ? "off (hooks only log canon_memo stats)" :
         (g_mhFileOrig && g_mhDirOrig) ? "ON" : "OFF (hook failed)", g_feat.modHashCache >= 2 ? " + verify every hit" : "");
}

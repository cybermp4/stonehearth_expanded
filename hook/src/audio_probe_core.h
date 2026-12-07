// audio_probe_core.h - logic of audio_probe (features.ini; dev only, 0 = off): OpenAL source accounting for the
// "music stops after long sessions" investigation (session notes music_stops_findings.md, sections 2, 3.3 and 7).
// The game's OpenAL Soft 1.15.1 allows 256 sources; every sf::Sound and sf::Music takes one in its constructor
// (sfml-audio-2.dll SoundSource ctor: alGenSources(1, &m_source), result not checked). The question this answers:
// does normal play reach the limit, and does a music track's source request then fail?
//   - gen(): wraps alGenSources. alGetError before (clears a stray error, counted) and after the real call (clears this
//     call's own error, so the next call's stray count is another call's). Failed or not is read from the ids, not from
//     the error: the real call writes into a zeroed local array, and OpenAL Soft 1.15.1 writes sources[i] only after id
//     i was made (on a failure it deletes the ones before and writes no more), so a zero id = the call failed. The
//     written ids are copied to the caller's array, the unwritten ones are left as they were (what the game sees is the
//     same as without the wrapper). The error is not used for that: SFML's streaming threads call OpenAL at the same
//     time, and a music track without a source makes them raise an error every 10 ms, which an error check after the
//     call would take for this call's failure (run 20261204_005405: 23,859 "failed" after the first real failure, most
//     of them made). Calls asking for more than kGenLocal ids (SFML asks for 1) still use the error check: their counts
//     are upper bounds. Sources made while we watch go into an id set (ids are small in 1.15: thunk index + 1);
//     live = made - deleted of those; peak overall and per minute.
//   - del(): wraps alDeleteSources. alIsSource before the real call: an id we saw made -> live - 1; a valid id made
//     before the probe -> counted apart; an invalid id (0, or the garbage of a failed SoundSource ctor) -> counted apart.
//   - every call is booked to its call site (the first return address inside the engine, as an RVA) and to "music" when
//     any engine frame lies in the music-track constructor (0x7D9A30, 159 bytes; set by the caller).
//   - read_limit(): ALC_ALL_ATTRIBUTES of the current context's device -> ALC_MONO_SOURCES + ALC_STEREO_SOURCES.
// Nothing here changes what the game sees: SFML (release) never calls alGetError or alIsSource, and the engine does not
// import OpenAL. No Windows calls here (the caller passes the OpenAL entry points): audio_probe.h does the import
// wrappers, the stack walk, the lock and the logging; hook\test\audio_probe_test.cpp runs this on the real openal32.dll.
#pragma once
#include <stdint.h>
#include <stdio.h>
#include <string.h>

namespace aup {

typedef void (*gen_fn)(int n, unsigned* ids);             // alGenSources (x64: one calling convention)
typedef void (*del_fn)(int n, const unsigned* ids);       // alDeleteSources
typedef int (*err_fn)();                                  // alGetError
typedef char (*is_fn)(unsigned id);                       // alIsSource (ALboolean = char)
typedef void* (*cur_ctx_fn)();                            // alcGetCurrentContext
typedef void* (*ctx_dev_fn)(void* ctx);                   // alcGetContextsDevice
typedef void (*get_int_fn)(void* dev, int param, int size, int* data);   // alcGetIntegerv

struct Al {
    gen_fn gen; del_fn del; err_fn getError; is_fn isSource;
    cur_ctx_fn curCtx; ctx_dev_fn ctxDev; get_int_fn getInt;
};

static const uint32_t kIds = 1u << 16;
static const int kSites = 24;
static const int kDelBatch = 16;                          // ids checked per alDeleteSources call (SFML deletes 1)
static const int ALC_ATTRIBUTES_SIZE = 0x1002, ALC_ALL_ATTRIBUTES = 0x1003;
static const int ALC_MONO_SOURCES = 0x1010, ALC_STEREO_SOURCES = 0x1011;

struct Site { uint32_t rva; int64_t ok, fail; };

struct Probe {
    int64_t gensOk, gensFail;                             // sources asked for (n per call)
    int64_t strayErr;                                     // an AL error was pending before a gen (another call's)
    int64_t live, peak, peakMinute;                       // made while we watched and not deleted
    int64_t bigIds;                                       // ids >= kIds (not in the set; still counted in live)
    int64_t delMine, delBefore, delBad, delUnchecked;     // alDeleteSources ids, by kind
    int64_t musicOk, musicFail;                           // made from the music-track constructor
    int64_t noSite, siteOverflow;
    uint32_t musicLo, musicHi;                            // RVA range of the music-track constructor
    Site sites[kSites]; int nSites;
    uint8_t mine[kIds / 8];
};

static Site* site_of(Probe& p, uint32_t rva) {
    if (!rva) { return nullptr; }
    for (int i = 0; i < p.nSites; i++) if (p.sites[i].rva == rva) return &p.sites[i];
    if (p.nSites >= kSites) return nullptr;
    Site& s = p.sites[p.nSites++];
    s.rva = rva; s.ok = 0; s.fail = 0;
    return &s;
}

// book one alGenSources call; ids are read only when it succeeded
static void on_gen(Probe& p, int n, const unsigned* ids, bool failed, uint32_t site, bool music) {
    if (n <= 0) return;
    Site* s = site_of(p, site);
    if (!site) p.noSite += n;
    else if (!s) p.siteOverflow += n;
    if (failed) {
        p.gensFail += n;
        if (s) s->fail += n;
        if (music) p.musicFail += n;
        return;
    }
    p.gensOk += n;
    if (s) s->ok += n;
    if (music) p.musicOk += n;
    for (int i = 0; i < n; i++) {
        const unsigned id = ids ? ids[i] : 0;
        if (id >= kIds) { p.bigIds++; p.live++; continue; }
        if (!id) continue;                                  // (never for a success; kept out of live)
        uint8_t& b = p.mine[id >> 3];
        const uint8_t m = (uint8_t)(1u << (id & 7));
        if (!(b & m)) { b |= m; p.live++; }
    }
    if (p.live > p.peak) p.peak = p.live;
    if (p.live > p.peakMinute) p.peakMinute = p.live;
}

// book one id of an alDeleteSources call; valid = alIsSource(id) before the real call
static void on_del(Probe& p, unsigned id, bool valid) {
    if (!valid) { p.delBad++; return; }
    if (id >= kIds) { p.delMine++; if (p.live > 0) p.live--; return; }
    uint8_t& b = p.mine[id >> 3];
    const uint8_t m = (uint8_t)(1u << (id & 7));
    if (b & m) { b &= (uint8_t)~m; p.delMine++; if (p.live > 0) p.live--; }
    else p.delBefore++;
}

// the alGenSources wrapper's work, minus the lock and the stack walk (the caller books under its lock)
struct GenResult { bool failed; bool stray; };
static const int kGenLocal = 64;
static GenResult gen_call(const Al& al, int n, unsigned* ids) {
    GenResult r;
    r.stray = al.getError() != 0;
    if (n <= 0 || n > kGenLocal || !ids) {                // (not SFML's calls) the error decides; racy, see above
        al.gen(n, ids);
        r.failed = al.getError() != 0;
        return r;
    }
    unsigned local[kGenLocal];
    for (int i = 0; i < n; i++) local[i] = 0;
    al.gen(n, local);
    (void)al.getError();                                  // this call's own error (if any) is not the next call's stray
    r.failed = false;
    for (int i = 0; i < n; i++) {
        if (local[i]) ids[i] = local[i];                  // what the real call wrote ...
        else r.failed = true;                             // ... an id it did not write: it failed there
    }
    return r;
}
// alDeleteSources wrapper's work: validity of the first kDelBatch ids before the real call
static int del_check(const Al& al, int n, const unsigned* ids, bool* valid) {
    const int m = !ids || n <= 0 ? 0 : (n < kDelBatch ? n : kDelBatch);
    for (int i = 0; i < m; i++) valid[i] = al.isSource(ids[i]) != 0;
    return m;
}

// OpenAL's source limit for the current context's device (-1: no context / no answer)
static int read_limit(const Al& al) {
    if (!al.curCtx || !al.ctxDev || !al.getInt) return -1;
    void* ctx = al.curCtx();
    if (!ctx) return -1;
    void* dev = al.ctxDev(ctx);
    if (!dev) return -1;
    int size = 0;
    al.getInt(dev, ALC_ATTRIBUTES_SIZE, 1, &size);
    if (size <= 0 || size > 256) return -1;
    int attrs[256];
    memset(attrs, 0, sizeof(attrs));
    al.getInt(dev, ALC_ALL_ATTRIBUTES, size, attrs);
    int mono = -1, stereo = -1;
    for (int i = 0; i + 1 < size && attrs[i]; i += 2) {
        if (attrs[i] == ALC_MONO_SOURCES) mono = attrs[i + 1];
        else if (attrs[i] == ALC_STEREO_SOURCES) stereo = attrs[i + 1];
    }
    if (mono < 0 || stereo < 0) return -1;
    return mono + stereo;
}

// the minute line (hook.log); limit -1 = not read yet
static int format_minute(const Probe& p, int limit, char* buf, size_t cap) {
    return snprintf(buf, cap,
        "audio_probe: %lld live (peak %lld this minute, %lld overall; OpenAL limit %d), alGenSources %lld ok / %lld failed, "
        "music tracks %lld ok / %lld without a source, deleted %lld (+ %lld made before the probe, %lld invalid ids, %lld unchecked), "
        "%lld stray AL errors, %lld ids >= %u, %lld calls without an engine frame",
        (long long)p.live, (long long)p.peakMinute, (long long)p.peak, limit, (long long)p.gensOk, (long long)p.gensFail,
        (long long)p.musicOk, (long long)p.musicFail, (long long)p.delMine, (long long)p.delBefore, (long long)p.delBad,
        (long long)p.delUnchecked, (long long)p.strayErr, (long long)p.bigIds, kIds, (long long)p.noSite);
}
// the call-site table, busiest first (at most 8)
static int format_sites(const Probe& p, char* buf, size_t cap) {
    int order[kSites];
    for (int i = 0; i < p.nSites; i++) order[i] = i;
    for (int i = 1; i < p.nSites; i++) {                  // insertion sort by ok + fail, descending
        const int k = order[i];
        const int64_t v = p.sites[k].ok + p.sites[k].fail;
        int j = i - 1;
        while (j >= 0 && p.sites[order[j]].ok + p.sites[order[j]].fail < v) { order[j + 1] = order[j]; j--; }
        order[j + 1] = k;
    }
    int w = snprintf(buf, cap, "audio_probe sites (engine RVA ok/failed%s):", p.siteOverflow ? ", table full" : "");
    for (int i = 0; i < p.nSites && i < 8 && w > 0 && (size_t)w < cap; i++) {
        const Site& s = p.sites[order[i]];
        const bool music = s.rva >= p.musicLo && s.rva < p.musicHi;
        w += snprintf(buf + w, cap - (size_t)w, " %x %lld/%lld%s", s.rva, (long long)s.ok, (long long)s.fail, music ? " (music)" : "");
    }
    return w;
}

}  // namespace aup

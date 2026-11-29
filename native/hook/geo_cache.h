// geo_cache.h - GeometryCreationUtils' shared-geometry cache (docs\re_client_growth.md 2.1; branch geo-cache-fix):
//   geo_cache_key=1   the insert key bug + a colour-map bypass (correctness + client CPU; NOT a memory fix)
//   geo_cache_evict=1 drop entries nothing but the cache uses (memory)
// Both off by default. Included by stonehearth_expanded.cpp after gfx.h (needs install_hook, patch_call, logf,
// ms_since_start, ticks_to_ms, g_feat, gfx::g_onSecond). The core (namespace geoc, above #ifndef GEOC_TEST) is plain
// logic on raw memory; native\test\geo_cache_test.cpp includes it with GEOC_TEST.
//
// Engine (1.1.0.949; every address below is checked byte for byte at install). All of it runs on the client/render thread.
//   GeometryCreationUtils (0x90 bytes, singleton *0x1823F4F78, getter 0x180220280); +0x50 = the cache, an MSVC
//   unordered_map<Key, shared_ptr<GeometryMap>>: +0x50 max load, +0x58 list head, +0x60 size, +0x68 / +0x70 bucket vector
//   (2 node pointers per bucket: [lo, hi]), +0x80 mask, +0x88 bucket count. Node 0x48 bytes: next, prev, Key {std::string
//   +0x10 (size +0x20, capacity +0x28), hash +0x30}, GeometryMap* +0x38, control block +0x40. Lookup (0x1808606D3) and
//   insert (0x18085B5B0, reads the hash at key+0x20, never re-hashes) compare HASHES only; the node ctor copies string + hash.
//   GetSharedGeometry 0x1808604B0 (rcx utils, rdx shared_ptr<GeometryMap>& out, r8 const Key* key, r9 std::map* materialMap,
//   [rsp+28] std::function* generator, [rsp+30] byte arg6, [rsp+38] dword arg7). Its only caller RenderRenderInfo::
//   RebuildModels 0x180C010C0 passes materialMap = RRI+0x128 (0x180C01AB7 lea r9,[rsi+128h], rsi = this) and a std::function
//   whose lambda (vtable 0x181C54158; _Do_call 0x180C03C50 passes the capture at +8 as rcx to the generator 0x180BFE780)
//   captures the RRI at +8; the std::function's _Impl pointer (+0x38) points at itself (small-buffer storage).
//   GeometryMap = unordered_map<StaticString, GeometryInfo> (BuildGeometryMap 0x18085EE10: one entry per material): +8 list
//   head, +0x10 size; inner node 0x48: next, prev, StaticString +0x10, GeometryInfo +0x18 whose shared_ptr<HordeGeometry>
//   is at node +0x38 / +0x40 (0x18085E980 assigns it at GeometryInfo+0x20). HordeGeometry: vtable 0x181BFEEA8, Horde
//   resource handle at +8 (dtor 0x1808779F0 -> h3dRemoveResource = userRefCount -1).
//
// A) geo_cache_key=1 (exact where it applies; a visual correction vs stock, see below):
//   Bug A: the lookup uses a COPY of the key ([rbp-0x38]) with "color=..," / "material=..," appended per material-map entry
//   (0x180859FB0 / 0x18085A220 append and recompute FNV-1a into +0x20), but the insert after a miss passes the ORIGINAL
//   key (0x180860A46 mov r8,r12). So entities with a material map never hit (re-meshed on every rebuild) and their result
//   overwrites the base-key entry, which an empty-map entity with the same models then hits (geometry built with another
//   entity's material overrides). Fix: the insert call 0x180860A51 goes through a relay stub `lea r9,[rbp-0x38]` to
//   hk_insert, which inserts with the copy when it is the original key with text appended (choose_insert_key), else with
//   the original. The copy is alive and unchanged there (destroyed at 0x180860D30).
//   Bug B: the generator also recolours vertices with RRI+0x138 (unordered_map Color3 -> colour; size at RRI+0x148,
//   0x180BFE81C), which is NOT in the key: stock shares geometry across colour maps for empty-material entities, and with
//   the key fix material entities would share too. Fix: GetSharedGeometry's entry hook (hk_gsg) builds an entity whose
//   colour map is non-empty without the cache - BuildGeometryMap(utils, out, materialMap, generator, arg6, arg7), the exact
//   call a stock miss makes (0x180860A1C..0x180860A41) - and returns (no lookup, no insert). The extended key is used only
//   for calls whose generator is the known lambda for this RRI (gen_rri) with an empty colour map; every other call is stock.
//   Visible change vs stock: entities with a material map or a colour map get the geometry built for them (stock may hand
//   them another entity's). CPU: material-map entities now hit; colour-map entities are built on every rebuild (as stock
//   material-map entities are). Memory: with A alone the cache keeps one entry per (models, materials) combination instead
//   of one per model set (stock overwrote it) - use it with B.
//
// B) geo_cache_evict=1 (memory; nothing that is drawn is touched): every 30 s on the render thread (gfx.h hk_SwapBuffers,
//   once-a-second branch; needs gfx=1, refused otherwise), an entry is dropped when nothing but the cache uses it in two
//   passes in a row (same node, same GeometryMap, same hash): its GeometryMap's control block has one use, each geometry's
//   control block has one use, and no scene node holds the geometry's Horde resource (Resource+0x58 refCount == 0: the
//   VoxelMeshNode ctor 0x181309040 takes that count for its geometry, its dtor gives it back; releaseUnusedResources
//   0x18123EE60 frees a resource when +0x58 and +0x5C are 0). NOTE (deviation from the plan's test): render nodes do NOT
//   hold the shared_ptr<HordeGeometry> - the HordeRenderMesh ctor 0x18089B150 copies it only to read the resource handle and
//   releases it - so "every inner use count is 1" is true for every entry between rebuilds; the resource refCount is what
//   says whether a model is on screen.
//   Erase = MSVC _Erase_bucket + list unlink (no single-node erase exists in the engine), then the engine's own list clear
//   0x180866A30 on a one-node fake list destroys the node: releases the shared_ptr<GeometryMap> (-> the GeometryInfos ->
//   HordeGeometry dtor -> h3dRemoveResource; Horde frees the resource at the frame end), destroys the key string, frees the
//   node, never touches the fake head. Stock releases GeometryMaps the same way on this thread when an insert overwrites an
//   entry (0x180860A6A). A later rebuild of a dropped key re-meshes once (a miss). Any layout surprise: nothing is changed
//   and B turns itself off for the session.
#pragma once
#include <cstdint>
#include <cstddef>
#include <cstring>
#include <vector>
#include <algorithm>

namespace geoc {

// ---- key (GetSharedGeometry's key argument and its extended copy): MSVC std::string + hash
struct Key { union { char buf[16]; char* ptr; } u; uint64_t size, cap, hash; };
static_assert(sizeof(Key) == 0x28, "engine key layout");
inline const char* key_data(const Key* k) { return k->cap > 15 ? k->u.ptr : k->u.buf; }
inline bool key_sane(const Key* k) { return k && k->cap >= 15 && k->size <= k->cap && k->size < (1u << 20) && (k->cap <= 15 || k->u.ptr); }
// The insert after a miss must use the key the lookup used (the extended copy), but only when it really is the original
// key with text appended: ext.size >= orig.size, the first orig.size bytes equal, and equal hashes when nothing was appended.
inline const Key* choose_insert_key(const Key* orig, const Key* ext) {
    if (!key_sane(orig) || !key_sane(ext)) return orig;
    if (ext->size < orig->size) return orig;
    if (orig->size && memcmp(key_data(ext), key_data(orig), (size_t)orig->size) != 0) return orig;
    if (ext->size == orig->size && ext->hash != orig->hash) return orig;
    return ext;
}

// ---- generator check: the std::function RebuildModels passes, for the RRI whose material map this is
// gen: [0] lambda vtable, [1] captured RRI, ..., [7] _Impl (= gen itself). Returns the RRI or nullptr.
inline uint8_t* gen_rri(void* const* gen, const uint8_t* materialMap, const void* lambdaVt) {
    if (!gen || !materialMap || gen[0] != lambdaVt || gen[7] != (const void*)gen) return nullptr;
    uint8_t* rri = (uint8_t*)gen[1];
    if (!rri || rri + 0x128 != materialMap) return nullptr;
    return rri;
}
static const size_t kRriColourSize = 0x148;   // RRI+0x138 colour map (unordered_map), its size

// ---- the cache map (offsets from the unordered_map itself = utils+0x50) and its nodes
enum : size_t { kMapHead = 0x08, kMapSize = 0x10, kMapVec = 0x18, kMapVecEnd = 0x20, kMapMask = 0x30, kMapBuckets = 0x38 };
enum : size_t { kNodeNext = 0x00, kNodePrev = 0x08, kNodeHash = 0x30, kNodeVal = 0x38, kNodeCtrl = 0x40 };
enum : size_t { kGmHead = 0x08, kGmSize = 0x10, kInGeo = 0x38, kInCtrl = 0x40 };   // GeometryMap / its nodes
inline uint8_t* rp(const uint8_t* p, size_t off) { return *(uint8_t* const*)(p + off); }
inline uint64_t rq(const uint8_t* p, size_t off) { return *(const uint64_t*)(p + off); }
inline void wp(uint8_t* p, size_t off, uint8_t* v) { *(uint8_t**)(p + off) = v; }
inline int32_t uses(const uint8_t* ctrl) { return *(const int32_t*)(ctrl + 8); }   // _Ref_count_base::_Uses

inline const char* map_check(const uint8_t* m) {   // nullptr = the layout looks like MSVC's unordered_map
    const uint8_t* head = rp(m, kMapHead);
    const uint64_t nb = rq(m, kMapBuckets), mask = rq(m, kMapMask);
    const uint8_t* vb = rp(m, kMapVec); const uint8_t* ve = rp(m, kMapVecEnd);
    if (!head) return "no list head";
    if (!nb || (nb & (nb - 1)) || mask != nb - 1 || nb > (1ull << 24)) return "bucket count / mask";
    if (!vb || ve < vb || (uint64_t)(ve - vb) != nb * 16) return "bucket vector size";
    if (rq(m, kMapSize) > (1ull << 22)) return "size";
    return nullptr;
}
// every node in list order; false when the list does not come back to the head after exactly size nodes
inline bool walk(const uint8_t* m, std::vector<uint8_t*>& out) {
    out.clear();
    const uint8_t* head = rp(m, kMapHead); const uint64_t size = rq(m, kMapSize);
    uint8_t* prev = (uint8_t*)head;
    for (uint8_t* n = rp(head, kNodeNext); n != head; n = rp(n, kNodeNext)) {
        if (!n || out.size() >= size || rp(n, kNodePrev) != prev) return false;
        out.push_back(n); prev = n;
    }
    return out.size() == size && rp(head, kNodePrev) == prev;
}
// is n inside its bucket's [lo, hi] range (and every node of that range in that bucket)?
inline bool in_bucket(const uint8_t* m, const uint8_t* n) {
    uint8_t* const* vec = (uint8_t* const*)rp(m, kMapVec);
    const uint64_t mask = rq(m, kMapMask), b = rq(n, kNodeHash) & mask;
    const uint8_t* head = rp(m, kMapHead); const uint8_t* lo = vec[2 * b]; const uint8_t* hi = vec[2 * b + 1];
    if (lo == head || hi == head) return false;
    for (const uint8_t* p = lo; p && p != head; p = rp(p, kNodeNext)) {
        if ((rq(p, kNodeHash) & mask) != b) return false;
        if (p == n) return true;
        if (p == hi) return false;
    }
    return false;
}
// MSVC _Hash::erase without the destruction: _Erase_bucket (fix [lo, hi]) then list unlink, --size
inline void unlink_node(uint8_t* m, uint8_t* n) {
    uint8_t* head = rp(m, kMapHead);
    uint8_t** vec = (uint8_t**)rp(m, kMapVec);
    const uint64_t b = rq(n, kNodeHash) & rq(m, kMapMask);
    uint8_t*& lo = vec[2 * b]; uint8_t*& hi = vec[2 * b + 1];
    if (hi == n) { if (lo == n) { lo = head; hi = head; } else hi = rp(n, kNodePrev); }
    else if (lo == n) lo = rp(n, kNodeNext);
    uint8_t* nx = rp(n, kNodeNext); uint8_t* pv = rp(n, kNodePrev);
    wp(pv, kNodeNext, nx); wp(nx, kNodePrev, pv);
    *(uint64_t*)(m + kMapSize) -= 1;
}
// destroy an unlinked node with the engine's list clear (0x180866A30, list* = {head*, size}) on a one-node fake list
struct FakeList { uint8_t* head; uint64_t size; };
template <class ClearFn> inline void destroy_node(uint8_t* n, ClearFn clear) {
    uint8_t* fh[2] = { n, n };                             // fake head node: next, prev (the clear touches only these)
    wp(n, kNodeNext, (uint8_t*)fh); wp(n, kNodePrev, (uint8_t*)fh);
    FakeList fl = { (uint8_t*)fh, 1 };
    clear(&fl);
}

// ---- which entries nothing but the cache uses
struct Why { uint64_t outerUsed = 0, innerUsed = 0, inScene = 0, unknown = 0; };
// geomIdle(const uint8_t* geometry) -> 1 no scene node holds it, 0 one does, -1 unknown. Returns 1 idle, 0 used, -1 unknown.
template <class GeomIdle> inline int entry_idle(const uint8_t* node, GeomIdle geomIdle, Why& why, uint32_t* geoms = nullptr) {
    const uint8_t* gm = rp(node, kNodeVal); const uint8_t* ctrl = rp(node, kNodeCtrl);
    if (!gm || !ctrl) { why.unknown++; return -1; }
    if (uses(ctrl) != 1) { why.outerUsed++; return 0; }
    const uint8_t* ih = rp(gm, kGmHead); const uint64_t isz = rq(gm, kGmSize);
    if (!ih || isz > 4096) { why.unknown++; return -1; }
    uint64_t k = 0; uint32_t g = 0;
    for (const uint8_t* in = rp(ih, kNodeNext); in != ih; in = rp(in, kNodeNext)) {
        if (!in || ++k > isz) { why.unknown++; return -1; }
        const uint8_t* geo = rp(in, kInGeo); const uint8_t* gc = rp(in, kInCtrl);
        if (!geo) continue;                                // no geometry for this material
        if (!gc) { why.unknown++; return -1; }
        if (uses(gc) != 1) { why.innerUsed++; return 0; }
        const int r = geomIdle(geo);
        if (r == 0) { why.inScene++; return 0; }
        if (r < 0) { why.unknown++; return -1; }
        g++;
    }
    if (k != isz) { why.unknown++; return -1; }
    if (geoms) *geoms = g;
    return 1;
}

// ---- two strikes: an entry is dropped when it qualified in the previous pass too (same node, same GeometryMap, same hash)
struct Strike {
    uint64_t node, gm, hash;
    bool operator<(const Strike& o) const { return node != o.node ? node < o.node : gm != o.gm ? gm < o.gm : hash < o.hash; }
    bool operator==(const Strike& o) const { return node == o.node && gm == o.gm && hash == o.hash; }
};
// qual: this pass's idle entries. drop[i] = qual[i] is dropped now; next = the strikes for the next pass (qual minus dropped).
inline void two_strikes(const std::vector<Strike>& qual, std::vector<Strike> prev, std::vector<uint8_t>& drop, std::vector<Strike>& next) {
    std::sort(prev.begin(), prev.end());
    drop.assign(qual.size(), 0); next.clear();
    for (size_t i = 0; i < qual.size(); i++) {
        if (std::binary_search(prev.begin(), prev.end(), qual[i])) drop[i] = 1;
        else next.push_back(qual[i]);
    }
}

struct PassStats {
    uint64_t before = 0, after = 0, idle = 0, dropped = 0, droppedGeoms = 0, struck = 0;
    Why why; bool aborted = false; const char* abortWhy = "";
};
// One pass over the cache map m (utils+0x50). strikes: kept between passes. Nothing is changed when the layout or the list
// looks wrong; a node missing from its bucket range stops the pass before that node (earlier drops are complete).
template <class GeomIdle, class ClearFn>
inline void run_pass(uint8_t* m, std::vector<Strike>& strikes, GeomIdle geomIdle, ClearFn clear, PassStats& st) {
    std::vector<uint8_t*> nodes;
    if (const char* bad = map_check(m)) { st.aborted = true; st.abortWhy = bad; strikes.clear(); return; }
    if (!walk(m, nodes)) { st.aborted = true; st.abortWhy = "list walk"; strikes.clear(); return; }
    st.before = nodes.size();
    std::vector<Strike> qual; std::vector<uint8_t*> qn; std::vector<uint32_t> qg;
    for (uint8_t* n : nodes) {
        uint32_t g = 0;
        if (entry_idle(n, geomIdle, st.why, &g) == 1) {
            qual.push_back({ (uint64_t)n, (uint64_t)rp(n, kNodeVal), rq(n, kNodeHash) }); qn.push_back(n); qg.push_back(g);
        }
    }
    st.idle = qual.size();
    std::vector<uint8_t> drop; std::vector<Strike> next;
    two_strikes(qual, strikes, drop, next);
    for (size_t i = 0; i < qn.size(); i++) {
        if (!drop[i]) continue;
        if (!in_bucket(m, qn[i])) { st.aborted = true; st.abortWhy = "node not in its bucket range"; next.clear(); break; }
        unlink_node(m, qn[i]);
        destroy_node(qn[i], clear);
        st.dropped++; st.droppedGeoms += qg[i];
    }
    strikes.swap(next);
    st.struck = strikes.size();
    st.after = rq(m, kMapSize);
}
}  // namespace geoc

#ifndef GEOC_TEST
// ---- engine glue (render thread)
namespace geoc {
static const uint32_t kRvaGsg = 0x8604B0, kRvaInsertCall = 0x860A51, kRvaInsertThunk = 0x7B517, kRvaInsert = 0x85B5B0,
                      kRvaBgmThunk = 0x7B6E3, kRvaBgm = 0x85EE10, kRvaClear = 0x866A30, kRvaUtils = 0x23F4F78,
                      kRvaResMan = 0x3965A78, kRvaResolveThunk = 0x290A0, kRvaResolve = 0x123F430, kRvaRemove = 0x1234770,
                      kRvaReleaseCheck = 0x123EED9, kRvaVmnHold = 0x13090D5, kRvaGeoDtorVt = 0x877A08, kRvaGeoVt = 0x1BFEEA8,
                      kRvaLambdaVt = 0x1C54158, kRvaDoCallThunk = 0x27D9A, kRvaDoCall = 0xC03C50, kRvaGenThunk = 0x2B1A2,
                      kRvaGen = 0xBFE780, kRvaGenRri = 0xBFE7BA, kRvaGenColour = 0xBFE81C, kRvaRebuildCall = 0xC01AB7,
                      kRvaRebuildThis = 0xC01A3B, kRvaGsgThunk = 0x421D6, kRvaGetterGlobal = 0x220624;
// the 1.1.0.949 bytes (read from C:\Dev\Stonehearth\x64\stonehearthd.dll)
static const uint8_t kGsgA[110] = { 0x48,0x89,0x54,0x24,0x10,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xAC,0x24,0x60,0xFF,0xFF,0xFF,0x48,0x81,0xEC,0xA0,0x01,0x00,0x00,0x48,0xC7,0x45,0x10,0xFE,0xFF,0xFF,0xFF,0x48,0x89,0x9C,0x24,0xE0,0x01,0x00,0x00,0x4D,0x8B,0xF9,0x4D,0x8B,0xE0,0x48,0x8B,0xF2,0x4C,0x8B,0xF1,0x48,0xC7,0x45,0xE0,0x0F,0x00,0x00,0x00,0x48,0xC7,0x45,0xD8,0x00,0x00,0x00,0x00,0xC6,0x45,0xC8,0x00,0x49,0x83,0xCD,0xFF,0x4D,0x8B,0xCD,0x45,0x33,0xC0,0x49,0x8B,0xD4,0x48,0x8D,0x4D,0xC8,0xE8,0x31,0xC4,0x7F,0xFF,0x49,0x8B,0x54,0x24,0x20,0x48,0x89,0x55,0xE8 };
static const uint8_t kGsgB[25] = { 0x48,0x8B,0x55,0xE8,0x48,0x8B,0xB5,0xE8,0x00,0x00,0x00,0x49,0x8B,0x86,0x80,0x00,0x00,0x00,0x48,0x23,0xC2,0x49,0x8B,0x4E,0x68 };
static const uint8_t kGsgC[62] = { 0x8B,0x85,0x10,0x01,0x00,0x00,0x89,0x44,0x24,0x28,0x0F,0xB6,0x85,0x08,0x01,0x00,0x00,0x88,0x44,0x24,0x20,0x4C,0x8B,0x8D,0x00,0x01,0x00,0x00,0x4D,0x8B,0xC7,0x48,0x8B,0xD6,0x49,0x8B,0xCE,0xE8,0x9D,0xAC,0x81,0xFF,0x4D,0x8B,0xC4,0x48,0x8D,0x55,0x30,0x49,0x8D,0x4E,0x50,0xE8,0xC1,0xAA,0x81,0xFF,0x48,0x8B,0x55,0x30 };
static const uint8_t kGsgD[9] = { 0x48,0x8D,0x4D,0xC8,0xE8,0x13,0xA7,0x7A,0xFF };
static const uint8_t kInsertHead[26] = { 0x48,0x89,0x5C,0x24,0x10,0x55,0x56,0x57,0x48,0x83,0xEC,0x30,0x4C,0x8B,0x51,0x18,0x48,0x8B,0xDA,0x4D,0x8B,0x58,0x20,0x49,0x8B,0xF8 };
static const uint8_t kBgmHead[16] = { 0x48,0x8B,0xC4,0x4C,0x89,0x48,0x20,0x48,0x89,0x48,0x08,0x55,0x56,0x57,0x41,0x54 };
static const uint8_t kClearBody[229] = { 0x40,0x56,0x41,0x56,0x41,0x57,0x48,0x83,0xEC,0x20,0x48,0x8B,0x01,0x45,0x33,0xFF,0x4C,0x8B,0xF1,0x48,0x8B,0x30,0x48,0x89,0x00,0x48,0x8B,0x01,0x48,0x89,0x40,0x08,0x4C,0x89,0x79,0x08,0x48,0x3B,0x31,0x0F,0x84,0xC7,0x00,0x00,0x00,0x48,0x89,0x5C,0x24,0x40,0x48,0x89,0x6C,0x24,0x48,0x48,0x89,0x7C,0x24,0x50,0x0F,0x1F,0x40,0x00,0x48,0x8B,0x7E,0x40,0x48,0x8D,0x5E,0x10,0x48,0x8B,0x2E,0x48,0x85,0xFF,0x74,0x2B,0x83,0xC8,0xFF,0xF0,0x0F,0xC1,0x47,0x08,0x83,0xF8,0x01,0x75,0x1E,0x48,0x8B,0x07,0x48,0x8B,0xCF,0xFF,0x10,0x83,0xC8,0xFF,0xF0,0x0F,0xC1,0x47,0x0C,0x83,0xF8,0x01,0x75,0x09,0x48,0x8B,0x07,0x48,0x8B,0xCF,0xFF,0x50,0x08,0x48,0x8B,0x43,0x18,0x48,0x83,0xF8,0x10,0x72,0x33,0x48,0x8B,0x0B,0x48,0xFF,0xC0,0x48,0x3D,0x00,0x10,0x00,0x00,0x72,0x20,0xF6,0xC1,0x1F,0x75,0x78,0x48,0x8B,0x41,0xF8,0x48,0x3B,0xC1,0x73,0x69,0x48,0x2B,0xC8,0x48,0x83,0xF9,0x08,0x72,0x5A,0x48,0x83,0xF9,0x27,0x77,0x4E,0x48,0x8B,0xC8,0xE8,0x90,0xBE,0x79,0xFF,0x48,0xC7,0x43,0x18,0x0F,0x00,0x00,0x00,0x48,0x83,0x7B,0x18,0x10,0x4C,0x89,0x7B,0x10,0x72,0x03,0x48,0x8B,0x1B,0x48,0x8B,0xCE,0x44,0x88,0x3B,0xE8,0x6F,0xBE,0x79,0xFF,0x48,0x8B,0xF5,0x49,0x3B,0x2E,0x0F,0x85,0x5B,0xFF,0xFF,0xFF };
static const uint8_t kResolveHead[16] = { 0x48,0x89,0x5C,0x24,0x08,0x48,0x8B,0xD9,0x89,0x54,0x24,0x10,0x48,0xB9,0xB3,0x01 };
static const uint8_t kRemoveHead[18] = { 0x48,0x83,0xEC,0x28,0x8B,0xD1,0x48,0x8B,0x0D,0xFB,0x12,0x73,0x02,0xE8,0x1E,0x49,0xDF,0xFE };
static const uint8_t kReleaseCheck[14] = { 0x83,0x7A,0x5C,0x00,0x0F,0x85,0x50,0x01,0x00,0x00,0x83,0x7A,0x58,0x00 };
static const uint8_t kVmnHold[22] = { 0x48,0x8B,0x83,0xA0,0x00,0x00,0x00,0x48,0x89,0x87,0xC8,0x01,0x00,0x00,0x48,0x85,0xC0,0x74,0x03,0xFF,0x40,0x58 };
static const uint8_t kGeoDtor[14] = { 0x48,0x8D,0x05,0x99,0x74,0x38,0x01,0x48,0x89,0x01,0x83,0x79,0x08,0x00 };
static const uint8_t kDoCall[29] = { 0x48,0x83,0xEC,0x38,0x41,0x8B,0x00,0x44,0x0F,0xB6,0x41,0x10,0x4C,0x8B,0x49,0x18,0x48,0x8B,0x49,0x08,0x89,0x44,0x24,0x20,0xE8,0x35,0x75,0x42,0xFF };
static const uint8_t kGenRri[3] = { 0x4C,0x8B,0xE1 };
static const uint8_t kGenColour[9] = { 0x49,0x83,0xBC,0x24,0x48,0x01,0x00,0x00,0x00 };
static const uint8_t kRebuildCall[46] = { 0x4C,0x8D,0x8E,0x28,0x01,0x00,0x00,0x44,0x89,0x6C,0x24,0x30,0x44,0x88,0x7C,0x24,0x28,0x48,0x8D,0x85,0x80,0x01,0x00,0x00,0x48,0x89,0x44,0x24,0x20,0x4C,0x8D,0x45,0x20,0x48,0x8D,0x54,0x24,0x78,0x48,0x8B,0xCB,0xE8,0xF1,0x06,0x44,0xFF };
static const uint8_t kGetterGlobal[8] = { 0x48,0x83,0x3D,0x4C,0x49,0x1D,0x02,0x00 };
static const uint8_t kRebuildThis[7] = { 0x48,0x8B,0xB5,0x80,0x02,0x00,0x00 };   // mov rsi,[rbp+280h] (= this) before the call

typedef void (*gsg_t)(void* utils, void* out, const Key* key, uint8_t* mm, void** gen, uint8_t a6, uint32_t a7);
typedef void (*bgm_t)(void* utils, void* out, uint8_t* mm, void** gen, uint8_t a6, uint32_t a7);
typedef void* (*insert_t)(void* map, void* res, const Key* key);
typedef void (*clear_t)(FakeList* list);
typedef void* (*resolve_t)(void* rm, uint32_t handle);
static uint8_t* g_eng;
static gsg_t g_gsgOrig; static bgm_t g_bgm; static insert_t g_insert; static clear_t g_clear; static resolve_t g_resolve;
static const void* g_lambdaVt; static const void* g_geoVt;
static bool g_bypassOn, g_extOn, g_siteOn, g_evictOn;
static DWORD g_tid;                                          // the thread GetSharedGeometry runs on (render thread)
static int g_depth;                                          // inside hk_gsg (render thread)
static bool g_extAllowed;                                    // this call may insert with the extended key
struct Counts { uint64_t calls = 0, bypassed = 0, unverified = 0, misses = 0, insExt = 0, insSame = 0, insRejected = 0, insStock = 0; };
static Counts g_c;                                           // render thread
static volatile LONG64 g_otherThread;
static double g_nextMinute, g_nextPass;
static std::vector<Strike> g_strikes;
static uint64_t g_passes, g_droppedTotal, g_droppedGeomsTotal;
static bool g_tidWarned;

static uint8_t* thunk_target(uint8_t* p) { return p[0] == 0xE9 ? p + 5 + *(const int32_t*)(p + 1) : nullptr; }
static uint8_t* rip_target(uint8_t* insn, size_t dispAt, size_t len) { return insn + len + *(const int32_t*)(insn + dispAt); }
static uint64_t entries() { uint8_t* u = *(uint8_t**)(g_eng + kRvaUtils); return u ? *(const uint64_t*)(u + 0x60) : 0; }

static void minute_maybe() {                                 // render thread
    const double now = ms_since_start();
    if (g_nextMinute == 0) { g_nextMinute = now + 60000.0; return; }
    if (now < g_nextMinute) return;
    g_nextMinute = now + 60000.0;
    const Counts c = g_c; g_c = Counts();
    const uint64_t hits = c.calls - c.bypassed > c.misses ? c.calls - c.bypassed - c.misses : 0;
    logf("geo_cache: 60 s: GetSharedGeometry %llu calls: %llu cache hits, %llu misses (inserted with the material key %llu, base key "
         "(no materials) %llu, key check failed %llu, stock key %llu), %llu built without the cache (colour map), %llu generator not "
         "recognised (stock); %lld calls on another thread (stock); cache entries %llu",
         (unsigned long long)c.calls, (unsigned long long)hits, (unsigned long long)c.misses, (unsigned long long)c.insExt,
         (unsigned long long)c.insSame, (unsigned long long)c.insRejected, (unsigned long long)c.insStock, (unsigned long long)c.bypassed,
         (unsigned long long)c.unverified, (long long)g_otherThread, (unsigned long long)entries());
}

struct DepthGuard {                                          // restores the per-call state on return and on a C++ exception
    bool prev;
    explicit DepthGuard(bool allow) : prev(g_extAllowed) { g_depth++; g_extAllowed = allow; }
    ~DepthGuard() { g_extAllowed = prev; g_depth--; }
};
// GetSharedGeometry's entry (not noexcept: the engine's C++ exceptions pass through)
static void hk_gsg(void* utils, void* out, const Key* key, uint8_t* mm, void** gen, uint8_t a6, uint32_t a7) {
    const DWORD tid = GetCurrentThreadId();
    if (!g_tid) g_tid = tid;
    if (tid != g_tid) { InterlockedIncrement64(&g_otherThread); g_gsgOrig(utils, out, key, mm, gen, a6, a7); return; }
    g_c.calls++;
    bool allowExt = false;
    if (g_bypassOn) {
        const uint8_t* rri = gen_rri(gen, mm, g_lambdaVt);
        if (!rri) g_c.unverified++;
        else if (*(const uint64_t*)(rri + kRriColourSize) != 0) {
            g_c.bypassed++;
            { DepthGuard dg(false); g_bgm(utils, out, mm, gen, a6, a7); }   // what a stock miss builds, without the cache
            minute_maybe();
            return;
        } else allowExt = g_extOn;
    }
    { DepthGuard dg(allowExt); g_gsgOrig(utils, out, key, mm, gen, a6, a7); }
    minute_maybe();
}
// the insert after a miss (0x180860A51; r9 = [rbp-0x38] from the relay stub)
static void* hk_insert(void* map, void* res, const Key* orig, const Key* ext) {
    const Key* use = orig;
    if (g_depth > 0 && GetCurrentThreadId() == g_tid) {
        g_c.misses++;
        if (!g_extAllowed) g_c.insStock++;
        else {
            use = choose_insert_key(orig, ext);
            if (use == orig) g_c.insRejected++;
            else if (ext->size > orig->size) g_c.insExt++;
            else g_c.insSame++;
        }
    }
    return g_insert(map, res, use);
}

// ---- geo_cache_evict
static int geom_idle(const uint8_t* g) {                     // 1 = no scene node holds its Horde resource, 0 = one does, -1 = unknown
    if (*(const void* const*)g != g_geoVt) return -1;
    const uint32_t h = *(const uint32_t*)(g + 8);
    if (!h) return 1;                                        // no Horde resource
    void* rm = *(void**)(g_eng + kRvaResMan);
    if (!rm) return -1;
    const uint8_t* res = (const uint8_t*)g_resolve(rm, h);
    if (!res) return -1;
    return *(const int32_t*)(res + 0x58) == 0 ? 1 : 0;
}
// every pointer the pass reads, read once under SEH first (no C++ objects in this function): a layout we did not expect
// turns B off instead of crashing the game. Bounded by the sizes the containers claim.
static bool probe_seh(const uint8_t* m) {
    __try {
        if (map_check(m)) return false;
        const uint8_t* head = rp(m, kMapHead);
        const uint64_t size = rq(m, kMapSize), nb = rq(m, kMapBuckets);
        uint8_t* const* vec = (uint8_t* const*)rp(m, kMapVec);
        for (uint64_t i = 0; i < 2 * nb; i++) { volatile uint64_t h = rq(vec[i], kNodeHash); (void)h; }
        uint64_t k = 0;
        for (const uint8_t* n = rp(head, kNodeNext); n != head; n = rp(n, kNodeNext)) {
            if (++k > size) return false;
            volatile uint64_t hh = rq(n, kNodeHash); (void)hh;
            const uint8_t* gm = rp(n, kNodeVal); const uint8_t* c = rp(n, kNodeCtrl);
            if (c) { volatile int32_t u = uses(c); (void)u; }
            if (!gm) continue;
            const uint8_t* ih = rp(gm, kGmHead); const uint64_t is = rq(gm, kGmSize);
            if (!ih || is > 4096) continue;                  // entry_idle says "unknown" for these
            uint64_t j = 0;
            for (const uint8_t* in = rp(ih, kNodeNext); in != ih && in && j <= is; in = rp(in, kNodeNext), j++) {
                const uint8_t* g = rp(in, kInGeo); const uint8_t* gc = rp(in, kInCtrl);
                if (g) { volatile uint64_t vt = rq(g, 0), hd = rq(g, 8); (void)vt; (void)hd; }
                if (gc) { volatile int32_t x = uses(gc); (void)x; }
            }
        }
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static void evict_pass() {                                   // render thread, outside GetSharedGeometry
    uint8_t* utils = *(uint8_t**)(g_eng + kRvaUtils);
    if (!utils) return;
    if (!probe_seh(utils + 0x50)) {
        g_evictOn = false; g_strikes.clear();
        logf("geo_cache_evict: OFF for the rest of the session (the cache map did not read as expected; nothing changed)");
        return;
    }
    LARGE_INTEGER a, b; QueryPerformanceCounter(&a);
    PassStats st;
    run_pass(utils + 0x50, g_strikes, geom_idle, [](FakeList* fl) { g_clear(fl); }, st);
    QueryPerformanceCounter(&b);
    g_passes++; g_droppedTotal += st.dropped; g_droppedGeomsTotal += st.droppedGeoms;
    logf("geo_cache_evict: pass %llu: entries %llu -> %llu, dropped %llu (%llu geometries), unused %llu, one strike %llu; in use: "
         "GeometryMap held elsewhere %llu, geometry held elsewhere %llu, geometry in the scene %llu, unknown %llu; %.2f ms; dropped in all %llu (%llu geometries)%s%s",
         (unsigned long long)g_passes, (unsigned long long)st.before, (unsigned long long)st.after, (unsigned long long)st.dropped,
         (unsigned long long)st.droppedGeoms, (unsigned long long)st.idle, (unsigned long long)st.struck, (unsigned long long)st.why.outerUsed,
         (unsigned long long)st.why.innerUsed, (unsigned long long)st.why.inScene, (unsigned long long)st.why.unknown,
         ticks_to_ms(b.QuadPart - a.QuadPart), (unsigned long long)g_droppedTotal, (unsigned long long)g_droppedGeomsTotal,
         st.aborted ? "; ABORTED: " : "", st.aborted ? st.abortWhy : "");
    if (st.aborted) { g_evictOn = false; logf("geo_cache_evict: OFF for the rest of the session (the cache did not look as expected)"); }
}
static void tick() {                                          // gfx.h hk_SwapBuffers, once a second (render thread)
    const DWORD tid = GetCurrentThreadId();
    if (!g_tid) return;                                      // GetSharedGeometry has not run yet: the cache is empty
    if (tid != g_tid) {
        if (!g_tidWarned) { g_tidWarned = true; g_evictOn = false;
            logf("geo_cache_evict: OFF - SwapBuffers runs on thread %lu, GetSharedGeometry on %lu", (unsigned long)tid, (unsigned long)g_tid); }
        return;
    }
    minute_maybe();
    if (!g_evictOn || g_depth) return;
    const double now = ms_since_start();
    if (g_nextPass == 0) { g_nextPass = now + 30000.0; return; }
    if (now < g_nextPass) return;
    g_nextPass = now + 30000.0;
    evict_pass();
}

static const char* validate(uint8_t* e) {                    // nullptr = this is the 1.1.0.949 engine we read
    struct R { uint32_t rva; const uint8_t* b; size_t n; const char* what; };
    const R r[] = {
        { kRvaGsg, kGsgA, sizeof(kGsgA), "GetSharedGeometry prologue + key copy 0x8604B0" },
        { 0x8606C8, kGsgB, sizeof(kGsgB), "GetSharedGeometry lookup 0x8606C8" },
        { 0x860A1C, kGsgC, sizeof(kGsgC), "GetSharedGeometry miss path 0x860A1C" },
        { 0x860D30, kGsgD, sizeof(kGsgD), "GetSharedGeometry key copy dtor 0x860D30" },
        { kRvaInsert, kInsertHead, sizeof(kInsertHead), "shared geometry insert 0x85B5B0" },
        { kRvaBgm, kBgmHead, sizeof(kBgmHead), "BuildGeometryMap 0x85EE10" },
        { kRvaClear, kClearBody, sizeof(kClearBody), "list clear 0x866A30" },
        { kRvaResolve, kResolveHead, sizeof(kResolveHead), "Horde resource lookup 0x123F430" },
        { kRvaRemove, kRemoveHead, sizeof(kRemoveHead), "h3dRemoveResource 0x1234770" },
        { kRvaReleaseCheck, kReleaseCheck, sizeof(kReleaseCheck), "releaseUnusedResources refcount test 0x123EED9" },
        { kRvaVmnHold, kVmnHold, sizeof(kVmnHold), "VoxelMeshNode geometry refcount 0x13090D5" },
        { kRvaGeoDtorVt, kGeoDtor, sizeof(kGeoDtor), "HordeGeometry dtor 0x877A08" },
        { kRvaDoCall, kDoCall, sizeof(kDoCall), "generator lambda _Do_call 0xC03C50" },
        { kRvaGenRri, kGenRri, sizeof(kGenRri), "generator 0xBFE7BA" },
        { kRvaGenColour, kGenColour, sizeof(kGenColour), "generator colour map test 0xBFE81C" },
        { kRvaRebuildCall, kRebuildCall, sizeof(kRebuildCall), "RebuildModels GetSharedGeometry call 0xC01AB7" },
        { kRvaRebuildThis, kRebuildThis, sizeof(kRebuildThis), "RebuildModels 0xC01A3B" },
        { kRvaGetterGlobal, kGetterGlobal, sizeof(kGetterGlobal), "GeometryCreationUtils getter 0x220624" },
    };
    for (const R& x : r) if (memcmp(e + x.rva, x.b, x.n) != 0) return x.what;
    if (thunk_target(e + kRvaInsertThunk) != e + kRvaInsert) return "insert thunk 0x7B517";
    if (thunk_target(e + kRvaBgmThunk) != e + kRvaBgm) return "BuildGeometryMap thunk 0x7B6E3";
    if (thunk_target(e + kRvaResolveThunk) != e + kRvaResolve) return "resource lookup thunk 0x290A0";
    if (thunk_target(e + kRvaDoCallThunk) != e + kRvaDoCall) return "_Do_call thunk 0x27D9A";
    if (thunk_target(e + kRvaGenThunk) != e + kRvaGen) return "generator thunk 0x2B1A2";
    if (thunk_target(e + kRvaGsgThunk) != e + kRvaGsg) return "GetSharedGeometry thunk 0x421D6";
    if (rip_target(e + kRvaRebuildCall + 0x29, 1, 5) != e + kRvaGsgThunk) return "RebuildModels call target 0xC01AE0";
    if (rip_target(e + kRvaGetterGlobal, 3, 8) != e + kRvaUtils) return "GeometryCreationUtils global";
    if (rip_target(e + kRvaRemove + 6, 3, 7) != e + kRvaResMan) return "Horde resource manager global";
    if (rip_target(e + kRvaRemove + 13, 1, 5) != e + kRvaResolveThunk) return "h3dRemoveResource lookup call";
    if (rip_target(e + kRvaGeoDtorVt, 3, 7) != e + kRvaGeoVt) return "HordeGeometry vtable";
    if (((void* const*)(e + kRvaLambdaVt))[2] != (void*)(e + kRvaDoCallThunk)) return "generator lambda vtable 0x1C54158";
    if (rip_target(e + kRvaDoCall + 0x18, 1, 5) != e + kRvaGenThunk) return "_Do_call target";
    if (rip_target(e + kRvaInsertCall - 0x10, 1, 5) != e + kRvaBgmThunk) return "miss path BuildGeometryMap call 0x860A41";
    return nullptr;
}

static void install(uint8_t* eng) {
    const bool key = g_feat.geoCacheKey > 0, ev = g_feat.geoCacheEvict > 0;
    if (!key && !ev) return;
    g_eng = eng;
    if (const char* bad = validate(eng)) {
        logf("REFUSED geo_cache_key / geo_cache_evict: %s differs from the 1.1.0.949 build", bad);
        return;
    }
    g_bgm = (bgm_t)(eng + kRvaBgmThunk); g_insert = (insert_t)(eng + kRvaInsertThunk); g_clear = (clear_t)(eng + kRvaClear);
    g_resolve = (resolve_t)(eng + kRvaResolveThunk); g_lambdaVt = eng + kRvaLambdaVt; g_geoVt = eng + kRvaGeoVt;
    g_bypassOn = key;                                         // read by hk_gsg: set before the hook goes live
    if (!install_hook(eng + kRvaGsg, kGsgA, 5, (void*)hk_gsg, "GetSharedGeometry (geo_cache)", (void**)&g_gsgOrig)) {
        logf("geo_cache_key / geo_cache_evict: OFF (GetSharedGeometry hook refused)");
        return;
    }
    // the insert after a miss: r9 = the extended key copy; the detour uses it only with geo_cache_key (else stock + counts)
    static const uint8_t kStub[4] = { 0x4C, 0x8D, 0x4D, 0xC8 };   // lea r9,[rbp-38h]
    g_extOn = key;                                            // read by hk_gsg / hk_insert: set before the patch goes live
    g_siteOn = patch_call(eng + kRvaInsertCall, eng + kRvaInsertThunk, (void*)hk_insert, "shared geometry insert (geo_cache)", kStub, sizeof(kStub));
    if (!g_siteOn) g_extOn = false;
    if (key)
        logf("geo_cache_key (shared geometry: insert with the material key, colour-map entities built without the cache): %s",
             g_extOn ? "ON" : "colour-map bypass ON, material key OFF (insert call patch refused)");
    else
        logf("geo_cache: GetSharedGeometry counters%s (geo_cache_key=0: stock keys, no bypass)", g_siteOn ? "" : " (no miss counts: insert patch refused)");
    if (ev) {
        if (!g_feat.gfx || !gfx::p_SwapBuffers) logf("REFUSED geo_cache_evict: needs gfx=1 (the pass runs on the render thread from SwapBuffers)");
        else { g_evictOn = true; gfx::g_onSecond = tick;
               logf("geo_cache_evict (drop entries no scene node uses, two passes 30 s apart, render thread): ON"); }
    }
}
}  // namespace geoc
#endif

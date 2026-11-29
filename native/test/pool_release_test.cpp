// pool_release_test.cpp - offline test of prc::release_pool (native\hook\pool_release.h, pool_chunk_release=1) on
// synthetic boost::pools laid out like the engine's luabind holder pools (FUN_18062fda0): [0] free list, [1] newest
// chunk, [2] its size, [3] requested size; blocks from the chunk start, trailer at chunk + size - 16 = (previous chunk,
// previous size), the oldest chunk's trailer (0, 0).
#define PRC_TEST
#include "../hook/pool_release.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <set>
#include <map>
#include <random>

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

struct Synth {
    uint64_t pool[7] = {};
    uint64_t bs = 0, blocks = 0, csize = 0;
    std::vector<uint64_t> chunks;                       // allocation order (oldest first)
    ~Synth() { for (uint64_t c : chunks) if (c) free((void*)c); }
    void make(uint64_t req, uint64_t blocksPerChunk, size_t n) {
        pool[3] = req; bs = prc::block_size(pool); blocks = blocksPerChunk; csize = blocks * bs + 16;
        uint64_t prev = 0, prevSize = 0;
        for (size_t i = 0; i < n; i++) {
            uint64_t c = (uint64_t)malloc((size_t)csize); memset((void*)c, 0xCD, (size_t)csize);
            uint64_t* tr = (uint64_t*)(c + csize - 16); tr[0] = prev; tr[1] = prevSize;
            prev = c; prevSize = csize; chunks.push_back(c);
        }
        pool[1] = prev; pool[2] = prevSize;
    }
    uint64_t block(size_t chunk, uint64_t b) const { return chunks[chunk] + b * bs; }
    void set_free(const std::vector<uint64_t>& nodes) {      // the free list, in this order
        pool[0] = nodes.empty() ? 0 : nodes[0];
        for (size_t i = 0; i < nodes.size(); i++) *(uint64_t*)nodes[i] = i + 1 < nodes.size() ? nodes[i + 1] : 0;
    }
    std::vector<uint64_t> chunk_list() const {                 // walk from the newest
        std::vector<uint64_t> v; uint64_t ck = pool[1], cs = pool[2];
        while (ck && cs > 16 && v.size() < 10000000) { v.push_back(ck); const uint64_t* tr = (const uint64_t*)(ck + cs - 16); ck = tr[0]; cs = tr[1]; }
        return v;
    }
    std::vector<uint64_t> free_list() const {
        std::vector<uint64_t> v; for (uint64_t n = pool[0]; n && v.size() < 100000000; n = *(const uint64_t*)n) v.push_back(n); return v;
    }
};

static void basic() {
    Synth s; s.make(56, 73, 6);                          // 56 B pool, 73 blocks per chunk (4.1 KB), like the engine's
    CHECK(s.bs == 56 && s.csize == 73 * 56 + 16, "block size %llu chunk %llu", (unsigned long long)s.bs, (unsigned long long)s.csize);
    // chunk 0, 2, 4 wholly free; chunk 1 half free; chunk 3 none; chunk 5 all but one
    std::vector<uint64_t> nodes;
    for (uint64_t b = 0; b < 73; b++) { nodes.push_back(s.block(0, b)); nodes.push_back(s.block(2, b)); nodes.push_back(s.block(4, b)); }
    for (uint64_t b = 0; b < 73; b += 2) nodes.push_back(s.block(1, b));
    for (uint64_t b = 1; b < 73; b++) nodes.push_back(s.block(5, b));
    std::mt19937_64 rng(42); std::shuffle(nodes.begin(), nodes.end(), rng);
    s.set_free(nodes);
    std::vector<uint64_t> freed;
    prc::Stats st; prc::release_pool(s.pool, [&](void* c) { freed.push_back((uint64_t)c); }, st);
    CHECK(!st.aborted, "aborted: %s", st.why);
    CHECK(st.freedChunks == 3 && st.freedBytes == 3 * s.csize, "freed %llu chunks %llu bytes", (unsigned long long)st.freedChunks, (unsigned long long)st.freedBytes);
    std::set<uint64_t> fs(freed.begin(), freed.end());
    CHECK(fs == std::set<uint64_t>({ s.chunks[0], s.chunks[2], s.chunks[4] }), "wrong chunks freed");
    auto cl = s.chunk_list();                            // newest first: 5, 3, 1
    CHECK(cl.size() == 3 && cl[0] == s.chunks[5] && cl[1] == s.chunks[3] && cl[2] == s.chunks[1], "chunk list order / content");
    const uint64_t* lastTr = (const uint64_t*)(s.chunks[1] + s.csize - 16);
    CHECK(lastTr[0] == 0 && lastTr[1] == 0, "last trailer not (0, 0)");
    auto fl = s.free_list();
    std::set<uint64_t> want;
    for (uint64_t b = 0; b < 73; b += 2) want.insert(s.block(1, b));
    for (uint64_t b = 1; b < 73; b++) want.insert(s.block(5, b));
    CHECK(std::set<uint64_t>(fl.begin(), fl.end()) == want && fl.size() == want.size(), "free list after: %zu nodes", fl.size());
    // same relative order as before (only the released chunks' blocks left)
    std::vector<uint64_t> expectOrder; for (uint64_t n : nodes) if (want.count(n)) expectOrder.push_back(n);
    CHECK(fl == expectOrder, "free list order changed");
    CHECK(st.freeBefore == nodes.size() && st.freeAfter == want.size(), "stats free %llu -> %llu", (unsigned long long)st.freeBefore, (unsigned long long)st.freeAfter);
    for (uint64_t c : freed) { for (auto& x : s.chunks) if (x == c) x = 0; free((void*)c); }
}

static void unchanged_on(const char* name, void (*corrupt)(Synth&)) {
    Synth s; s.make(48, 1365, 4);
    std::vector<uint64_t> nodes; for (uint64_t b = 0; b < 1365; b++) nodes.push_back(s.block(1, b));   // chunk 1 wholly free
    for (uint64_t b = 0; b < 10; b++) nodes.push_back(s.block(2, b));
    s.set_free(nodes); corrupt(s);
    const uint64_t p0 = s.pool[0], p1 = s.pool[1], p2 = s.pool[2];
    std::vector<uint64_t> trBefore; for (uint64_t c : s.chunks) { const uint64_t* tr = (const uint64_t*)(c + s.csize - 16); trBefore.push_back(tr[0]); trBefore.push_back(tr[1]); }
    std::vector<uint64_t> firstWords; for (uint64_t n : nodes) firstWords.push_back(*(uint64_t*)n);
    size_t freedN = 0; prc::Stats st; prc::release_pool(s.pool, [&](void*) { freedN++; }, st);
    CHECK(st.aborted, "%s: not aborted", name);
    CHECK(freedN == 0 && s.pool[0] == p0 && s.pool[1] == p1 && s.pool[2] == p2, "%s: pool changed", name);
    std::vector<uint64_t> trAfter; for (uint64_t c : s.chunks) { const uint64_t* tr = (const uint64_t*)(c + s.csize - 16); trAfter.push_back(tr[0]); trAfter.push_back(tr[1]); }
    CHECK(trAfter == trBefore, "%s: trailers changed", name);
    std::vector<uint64_t> firstAfter; for (uint64_t n : nodes) firstAfter.push_back(*(uint64_t*)n);
    CHECK(firstAfter == firstWords, "%s: free list links changed", name);
}

static void edge_cases() {
    // a free node outside every chunk -> nothing changes
    unchanged_on("outside", [](Synth& s) { static uint64_t stray[8] = {}; stray[0] = s.pool[0]; s.pool[0] = (uint64_t)stray; });
    // a free node inside a chunk but not on a block boundary
    unchanged_on("misaligned", [](Synth& s) { uint64_t n = s.block(3, 5) + 8; *(uint64_t*)n = s.pool[0]; s.pool[0] = n; });
    // a cycle in the free list
    unchanged_on("cycle", [](Synth& s) { uint64_t last = s.pool[0]; while (*(uint64_t*)last) last = *(uint64_t*)last; *(uint64_t*)last = s.pool[0]; });
    // nothing wholly free: nothing changes, no abort
    {
        Synth s; s.make(56, 73, 3); std::vector<uint64_t> nodes; for (uint64_t b = 1; b < 73; b++) nodes.push_back(s.block(0, b)); s.set_free(nodes);
        const auto before = s.free_list(); size_t n = 0; prc::Stats st; prc::release_pool(s.pool, [&](void*) { n++; }, st);
        CHECK(!st.aborted && n == 0 && s.free_list() == before && s.chunk_list().size() == 3, "no-full case changed something");
    }
    // everything free: the pool ends empty
    {
        Synth s; s.make(56, 73, 3); std::vector<uint64_t> nodes; for (size_t c = 0; c < 3; c++) for (uint64_t b = 0; b < 73; b++) nodes.push_back(s.block(c, b));
        s.set_free(nodes); std::vector<uint64_t> freed; prc::Stats st; prc::release_pool(s.pool, [&](void* c) { freed.push_back((uint64_t)c); }, st);
        CHECK(!st.aborted && freed.size() == 3 && s.pool[0] == 0 && s.pool[1] == 0 && s.pool[2] == 0, "all-free case");
        for (uint64_t c : freed) { for (auto& x : s.chunks) if (x == c) x = 0; free((void*)c); }
    }
    // empty pool
    { uint64_t pool[7] = { 0, 0, 0, 56, 73, 73, 73 }; prc::Stats st; prc::release_pool(pool, [](void*) {}, st); CHECK(!st.aborted && st.pools == 0, "empty pool"); }
    // request sizes round up to 8 (50 -> 56), minimum 8
    { uint64_t p[7] = { 0, 0, 0, 50 }; CHECK(prc::block_size(p) == 56, "50 -> %llu", (unsigned long long)prc::block_size(p)); p[3] = 3; CHECK(prc::block_size(p) == 8, "3 -> 8"); }
}

static void randomized() {
    std::mt19937_64 rng(7);
    for (int round = 0; round < 30; round++) {
        Synth s; const uint64_t blocks = 8 + rng() % 120; const size_t n = 1 + rng() % 800; s.make(40 + 8 * (rng() % 10), blocks, n);
        std::vector<uint64_t> nodes; std::vector<int> fullWant(n, 0);
        for (size_t c = 0; c < n; c++) {
            const int kind = (int)(rng() % 4);           // 0 none, 1 some, 2 all, 3 all but one
            for (uint64_t b = 0; b < blocks; b++) {
                bool f = kind == 2 || (kind == 1 && rng() % 2) || (kind == 3 && b != blocks / 2);
                if (f) nodes.push_back(s.block(c, b));
            }
        }
        // kind 1 may be all free by chance: compute the truth from the node set (chunk of a node: sorted starts)
        std::map<uint64_t, size_t> byStart; for (size_t c = 0; c < n; c++) byStart[s.chunks[c]] = c;
        auto chunkOf = [&](uint64_t nd) { auto it = byStart.upper_bound(nd); --it; return it->second; };
        std::vector<uint64_t> perChunk(n, 0); for (uint64_t nd : nodes) perChunk[chunkOf(nd)]++;
        for (size_t c = 0; c < n; c++) fullWant[c] = perChunk[c] == blocks;
        std::shuffle(nodes.begin(), nodes.end(), rng); s.set_free(nodes);
        std::set<uint64_t> freed; prc::Stats st; prc::release_pool(s.pool, [&](void* c) { freed.insert((uint64_t)c); }, st);
        CHECK(!st.aborted, "round %d aborted: %s", round, st.why);
        std::set<uint64_t> wantFreed; std::vector<uint64_t> wantList;
        for (size_t c = n; c-- > 0;) { if (fullWant[c]) wantFreed.insert(s.chunks[c]); else wantList.push_back(s.chunks[c]); }
        CHECK(freed == wantFreed, "round %d: freed set (%zu vs %zu)", round, freed.size(), wantFreed.size());
        CHECK(s.chunk_list() == wantList, "round %d: chunk list", round);
        std::vector<uint64_t> wantNodes; for (uint64_t nd : nodes) if (!fullWant[chunkOf(nd)]) wantNodes.push_back(nd);
        CHECK(s.free_list() == wantNodes, "round %d: free list", round);
        for (uint64_t c : freed) { for (auto& x : s.chunks) if (x == c) x = 0; free((void*)c); }
    }
}

int main() {
    basic(); edge_cases(); randomized();
    printf("pool_release_test: %d checks, %d failed: %s\n", g_checks, g_fail, g_fail ? "FAIL" : "PASS");
    return g_fail ? 1 : 0;
}

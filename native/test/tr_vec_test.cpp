// tr_vec_test.cpp - offline test of trp::compact_weak_vec (native\hook\trace_prune_core.h): the expired weak_ptr removal
// that trace_registry=2 (server store) and trace_client_prune=1 (client stores 2/3) run on the engine's
// std::vector<std::weak_ptr<Trace>> lists. Synthetic MSVC vectors {begin, end, cap} of weak_ptr {T*, ctrl*} and fake
// _Ref_count_base control blocks {vtbl, uses @8, weaks @0xC} whose vtbl[1] (_Delete_this) counts its calls.
#include "../hook/trace_prune_core.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstddef>
#include <vector>
#include <map>
#include <random>

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

struct FakeCtrl {                        // MSVC _Ref_count_base layout
    uint64_t vtbl;
    volatile long uses, weaks;
    int deletes = 0, destroys = 0;       // test bookkeeping (after the engine fields)
    long usesAtDelete = -1, weaksAtDelete = -1;
};
static_assert(offsetof(FakeCtrl, uses) == 8 && offsetof(FakeCtrl, weaks) == 0xC, "control block layout");

static int g_deleteCalls = 0, g_destroyCalls = 0;
static void fake_destroy(uint64_t ctrl) { g_destroyCalls++; ((FakeCtrl*)ctrl)->destroys++; }
static void fake_delete_this(uint64_t ctrl) {
    FakeCtrl* c = (FakeCtrl*)ctrl; g_deleteCalls++; c->deletes++; c->usesAtDelete = c->uses; c->weaksAtDelete = c->weaks;
}
typedef void (*VFn)(uint64_t);
static VFn g_vtbl[2] = { fake_destroy, fake_delete_this };

static FakeCtrl* new_ctrl(long uses, long weaks) {
    FakeCtrl* c = new FakeCtrl(); c->vtbl = (uint64_t)g_vtbl; c->uses = uses; c->weaks = weaks; return c;
}

struct Vec {                             // vector<weak_ptr<T>> storage + header
    std::vector<uint64_t> mem;           // 2 qwords per element, capacity extra
    uint64_t hdr[3] = {};
    void make(const std::vector<std::pair<uint64_t, FakeCtrl*>>& els, size_t extraCap = 3) {
        mem.assign(2 * (els.size() + extraCap) + 2, 0xCDCDCDCDCDCDCDCDull);
        for (size_t i = 0; i < els.size(); i++) { mem[2 * i] = els[i].first; mem[2 * i + 1] = (uint64_t)els[i].second; }
        hdr[0] = (uint64_t)mem.data(); hdr[1] = (uint64_t)(mem.data() + 2 * els.size()); hdr[2] = (uint64_t)(mem.data() + 2 * (els.size() + extraCap));
    }
    size_t size() const { return (size_t)((uint64_t*)hdr[1] - (uint64_t*)hdr[0]) / 2; }
    uint64_t ptr(size_t i) const { return ((uint64_t*)hdr[0])[2 * i]; }
    FakeCtrl* ctrl(size_t i) const { return (FakeCtrl*)((uint64_t*)hdr[0])[2 * i + 1]; }
};

static void mixed() {
    printf("mixed vector: expired removed, order kept, weaks released\n");
    g_deleteCalls = g_destroyCalls = 0;
    FakeCtrl* L0 = new_ctrl(1, 1); FakeCtrl* E1 = new_ctrl(0, 1); FakeCtrl* L2 = new_ctrl(2, 3); FakeCtrl* E3 = new_ctrl(0, 2);
    FakeCtrl* E5 = new_ctrl(0, 1); FakeCtrl* L6 = new_ctrl(1, 2); FakeCtrl* L7 = new_ctrl(5, 1);
    Vec v; v.make({ { 0x1000, L0 }, { 0x1100, E1 }, { 0x1200, L2 }, { 0x1300, E3 }, { 0x1400, nullptr }, { 0x1500, E5 }, { 0x1600, L6 }, { 0x1700, L7 } });
    const uint64_t begin = v.hdr[0], cap = v.hdr[2];
    trp::Stats st = {}; uint64_t len = 0;
    trp::compact_weak_vec(v.hdr, true, &st, &len);
    CHECK(v.hdr[0] == begin && v.hdr[2] == cap, "begin / capacity changed");
    CHECK(v.size() == 5 && v.hdr[1] == begin + 5 * 16, "size %zu", v.size());
    const uint64_t wantPtr[5] = { 0x1000, 0x1200, 0x1400, 0x1600, 0x1700 };
    FakeCtrl* wantCtrl[5] = { L0, L2, nullptr, L6, L7 };
    for (size_t i = 0; i < 5 && i < v.size(); i++)
        CHECK(v.ptr(i) == wantPtr[i] && v.ctrl(i) == wantCtrl[i], "element %zu = %llx / %p", i, (unsigned long long)v.ptr(i), (void*)v.ctrl(i));
    CHECK(st.entries == 8 && st.expired == 3 && st.pruned == 3 && st.freed == 2 && len == 8,
          "stats entries %llu expired %llu pruned %llu freed %llu len %llu", (unsigned long long)st.entries, (unsigned long long)st.expired,
          (unsigned long long)st.pruned, (unsigned long long)st.freed, (unsigned long long)len);
    CHECK(E1->deletes == 1 && E1->weaks == 0 && E1->weaksAtDelete == 0 && E1->usesAtDelete == 0, "E1: deletes %d weaks %ld (at delete %ld)", E1->deletes, E1->weaks, E1->weaksAtDelete);
    CHECK(E5->deletes == 1 && E5->weaks == 0 && E5->weaksAtDelete == 0, "E5: deletes %d weaks %ld", E5->deletes, E5->weaks);
    CHECK(E3->deletes == 0 && E3->weaks == 1, "E3 (another weak ref outside): deletes %d weaks %ld", E3->deletes, E3->weaks);
    for (FakeCtrl* c : { L0, L2, L6, L7 }) CHECK(c->deletes == 0 && c->destroys == 0, "live entry touched");
    CHECK(L0->uses == 1 && L0->weaks == 1 && L2->uses == 2 && L2->weaks == 3 && L6->uses == 1 && L6->weaks == 2 && L7->uses == 5 && L7->weaks == 1, "live counts changed");
    CHECK(g_deleteCalls == 2 && g_destroyCalls == 0, "delete calls %d destroy calls %d", g_deleteCalls, g_destroyCalls);
    for (FakeCtrl* c : { L0, E1, L2, E3, E5, L6, L7 }) delete c;
}

static void census_only() {
    printf("prune = false: counts only, nothing written\n");
    g_deleteCalls = g_destroyCalls = 0;
    FakeCtrl* L = new_ctrl(1, 1); FakeCtrl* E = new_ctrl(0, 1); FakeCtrl* E2 = new_ctrl(0, 4);
    Vec v; v.make({ { 1, E }, { 2, L }, { 3, E2 }, { 4, nullptr }, { 5, E } });
    std::vector<uint64_t> before = v.mem; uint64_t hdr[3]; memcpy(hdr, v.hdr, sizeof(hdr));
    trp::Stats st = {}; uint64_t len = 7;
    trp::compact_weak_vec(v.hdr, false, &st, &len);
    CHECK(v.mem == before && memcmp(hdr, v.hdr, sizeof(hdr)) == 0, "census changed the vector");
    CHECK(st.entries == 5 && st.expired == 3 && st.pruned == 0 && st.freed == 0 && len == 12, "stats entries %llu expired %llu pruned %llu len %llu",
          (unsigned long long)st.entries, (unsigned long long)st.expired, (unsigned long long)st.pruned, (unsigned long long)len);
    CHECK(E->weaks == 1 && E2->weaks == 4 && L->weaks == 1 && g_deleteCalls == 0, "census changed a control block");
    delete L; delete E; delete E2;
}

static void edges() {
    printf("edges: all expired, none expired, empty, null, bad layout, shared control block\n");
    {   // all expired
        g_deleteCalls = 0;
        std::vector<FakeCtrl*> cs; std::vector<std::pair<uint64_t, FakeCtrl*>> els;
        for (int i = 0; i < 6; i++) { cs.push_back(new_ctrl(0, 1)); els.push_back({ (uint64_t)i, cs.back() }); }
        Vec v; v.make(els); const uint64_t begin = v.hdr[0];
        trp::Stats st = {}; uint64_t len = 0; trp::compact_weak_vec(v.hdr, true, &st, &len);
        CHECK(v.hdr[1] == begin && st.pruned == 6 && st.freed == 6 && g_deleteCalls == 6, "all expired: end %s, pruned %llu freed %llu deletes %d",
              v.hdr[1] == begin ? "= begin" : "!= begin", (unsigned long long)st.pruned, (unsigned long long)st.freed, g_deleteCalls);
        for (FakeCtrl* c : cs) { CHECK(c->deletes == 1, "all expired: deletes %d", c->deletes); delete c; }
    }
    {   // none expired: the memory stays byte-identical
        g_deleteCalls = 0;
        FakeCtrl* a = new_ctrl(1, 1); FakeCtrl* b = new_ctrl(3, 2);
        Vec v; v.make({ { 10, a }, { 11, nullptr }, { 12, b }, { 13, a } });
        std::vector<uint64_t> before = v.mem; const uint64_t end = v.hdr[1];
        trp::Stats st = {}; uint64_t len = 0; trp::compact_weak_vec(v.hdr, true, &st, &len);
        CHECK(v.mem == before && v.hdr[1] == end && st.entries == 4 && st.expired == 0 && len == 4 && g_deleteCalls == 0, "none expired changed something");
        delete a; delete b;
    }
    {   // empty (begin == end) and null begin
        uint64_t buf[4] = {}; uint64_t hdr[3] = { (uint64_t)buf, (uint64_t)buf, (uint64_t)(buf + 4) };
        trp::Stats st = {}; uint64_t len = 0; trp::compact_weak_vec(hdr, true, &st, &len);
        CHECK(hdr[1] == (uint64_t)buf && st.entries == 0 && len == 0, "empty vector");
        uint64_t nul[3] = { 0, 0, 0 }; trp::compact_weak_vec(nul, true, &st, &len);
        CHECK(nul[0] == 0 && nul[1] == 0 && st.entries == 0 && len == 0, "null vector");
    }
    {   // bad layout: end < begin, or an absurd size -> untouched, nothing read through it
        FakeCtrl* e = new_ctrl(0, 1);
        uint64_t buf[4] = { 1, (uint64_t)e, 2, (uint64_t)e };
        uint64_t hdr[3] = { (uint64_t)(buf + 2), (uint64_t)buf, 0 };
        trp::Stats st = {}; uint64_t len = 0; g_deleteCalls = 0;
        trp::compact_weak_vec(hdr, true, &st, &len);
        CHECK(hdr[1] == (uint64_t)buf && st.entries == 0 && g_deleteCalls == 0 && e->weaks == 1, "end < begin was walked");
        uint64_t huge[3] = { (uint64_t)buf, (uint64_t)buf + ((1ull << 26) + 2) * 8, 0 };   // never dereferenced
        trp::compact_weak_vec(huge, true, &st, &len);
        CHECK(st.entries == 0 && g_deleteCalls == 0 && len == 0, "absurd size was walked");
        delete e;
    }
    {   // two weak_ptrs of one trace in one list: both removed, _Delete_this once, at the second
        g_deleteCalls = 0;
        FakeCtrl* e = new_ctrl(0, 2); FakeCtrl* l = new_ctrl(1, 1);
        Vec v; v.make({ { 1, e }, { 2, l }, { 3, e } });
        trp::Stats st = {}; uint64_t len = 0; trp::compact_weak_vec(v.hdr, true, &st, &len);
        CHECK(v.size() == 1 && v.ctrl(0) == l && st.pruned == 2 && st.freed == 1 && e->deletes == 1 && e->weaks == 0 && g_deleteCalls == 1,
              "shared ctrl: size %zu pruned %llu freed %llu deletes %d", v.size(), (unsigned long long)st.pruned, (unsigned long long)st.freed, e->deletes);
        delete e; delete l;
    }
    {   // the TracerBuffered list + the object registry each hold one weak ref of the same trace: freed by the second pass
        g_deleteCalls = 0;
        FakeCtrl* e = new_ctrl(0, 2);
        Vec list, reg; list.make({ { 1, e } }); reg.make({ { 1, e } });
        trp::Stats st = {}; uint64_t len = 0;
        trp::compact_weak_vec(list.hdr, true, &st, &len);
        CHECK(e->weaks == 1 && e->deletes == 0 && list.size() == 0, "list pass: weaks %ld deletes %d", e->weaks, e->deletes);
        trp::compact_weak_vec(reg.hdr, true, &st, &len);
        CHECK(e->weaks == 0 && e->deletes == 1 && reg.size() == 0 && st.freed == 1 && st.pruned == 2, "registry pass: weaks %ld deletes %d", e->weaks, e->deletes);
        delete e;
    }
}

static void fuzz() {
    printf("random vectors vs a reference filter (5000 rounds)\n");
    std::mt19937_64 rng(20261128);
    uint64_t totalPruned = 0, totalFreed = 0;
    for (int round = 0; round < 5000; round++) {
        g_deleteCalls = g_destroyCalls = 0;
        const int nCtrl = 1 + (int)(rng() % 40), n = (int)(rng() % 220);
        std::vector<FakeCtrl*> cs; std::vector<long> outside(nCtrl);
        for (int i = 0; i < nCtrl; i++) {
            bool expired = rng() % 3 != 0;
            cs.push_back(new_ctrl(expired ? 0 : 1 + (long)(rng() % 3), 0));
            outside[i] = (long)(rng() % 3);                    // weak refs held elsewhere (other list / registry / Lua)
        }
        std::vector<std::pair<uint64_t, FakeCtrl*>> els; std::map<FakeCtrl*, long> refs;
        for (int k = 0; k < n; k++) {
            FakeCtrl* c = rng() % 20 == 0 ? nullptr : cs[rng() % nCtrl];
            els.push_back({ 0x10000 + (uint64_t)k, c });
            if (c) refs[c]++;
        }
        for (int i = 0; i < nCtrl; i++) cs[i]->weaks = refs[cs[i]] + outside[i] + (cs[i]->uses > 0 ? 1 : 0);
        std::vector<long> weaks0(nCtrl); for (int i = 0; i < nCtrl; i++) weaks0[i] = cs[i]->weaks;
        std::vector<std::pair<uint64_t, FakeCtrl*>> want; uint64_t wantExpired = 0;
        for (auto& e : els) { if (e.second && e.second->uses == 0) wantExpired++; else want.push_back(e); }
        Vec v; v.make(els, rng() % 5); const uint64_t begin = v.hdr[0], cap = v.hdr[2];
        trp::Stats st = {}; uint64_t len = 0;
        trp::compact_weak_vec(v.hdr, true, &st, &len);
        bool same = v.size() == want.size();
        for (size_t i = 0; same && i < want.size(); i++) same = v.ptr(i) == want[i].first && v.ctrl(i) == want[i].second;
        CHECK(same && v.hdr[0] == begin && v.hdr[2] == cap, "round %d: result differs from the filter (size %zu vs %zu)", round, v.size(), want.size());
        CHECK(st.entries == (uint64_t)n && len == (uint64_t)n && st.expired == wantExpired && st.pruned == wantExpired, "round %d: stats", round);
        int wantFreed = 0;
        for (int i = 0; i < nCtrl; i++) {
            FakeCtrl* c = cs[i];
            if (c->uses == 0 && refs[c] > 0) {
                CHECK(c->weaks == weaks0[i] - refs[c], "round %d: expired ctrl weaks %ld, want %ld", round, c->weaks, weaks0[i] - refs[c]);
                int wantDel = c->weaks == 0 ? 1 : 0; wantFreed += wantDel;
                CHECK(c->deletes == wantDel && (!wantDel || c->weaksAtDelete == 0), "round %d: expired ctrl deletes %d, want %d", round, c->deletes, wantDel);
            } else {
                CHECK(c->weaks == weaks0[i] && c->deletes == 0, "round %d: live / unreferenced ctrl touched", round);
            }
        }
        CHECK((int)st.freed == wantFreed && g_deleteCalls == wantFreed && g_destroyCalls == 0, "round %d: freed %llu deletes %d want %d", round,
              (unsigned long long)st.freed, g_deleteCalls, wantFreed);
        totalPruned += st.pruned; totalFreed += st.freed;
        for (FakeCtrl* c : cs) delete c;
    }
    printf("  fuzz: %llu entries pruned, %llu blocks freed\n", (unsigned long long)totalPruned, (unsigned long long)totalFreed);
}

int main() {
    mixed();
    census_only();
    edges();
    fuzz();
    printf("%s: %d checks, %d failed\n", g_fail ? "FAILED" : "PASS", g_checks, g_fail);
    return g_fail ? 1 : 0;
}

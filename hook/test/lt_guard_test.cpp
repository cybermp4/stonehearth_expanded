// lt_guard_test.cpp - offline test of lt_uaf_guard (hook\src\lt_guard_core.h): the detour bodies of both wrappers
// (utility-changed 0x100AFE0, think-progress 0x100C460) on synthetic LuaThread / wrapper objects, the live set against a
// model, and (with the engine file as argument) every byte the install compares, read from the real stonehearthd.dll, plus
// the call-site inventory the two-wrapper claim rests on; the two-step install on a fake engine (early set, LuaThreads
// before / during the install) and (with the hook source as second argument) where init_thread calls the two steps.
// Build + run + mutants: build_lt_guard_test.cmd.
//   lt_guard_test.exe [path\to\stonehearthd.dll [path\to\stonehearth_expanded.cpp]]   exit 0 = all passed, 1 = a check failed
#include "lt_guard_core.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <vector>
#include <unordered_set>
#include <unordered_map>
#include <random>
#include <thread>
#include <atomic>
#include <memory>
#include <string>
#include <stdexcept>
#include <chrono>
#include <algorithm>
#include <functional>

static int g_checks = 0, g_fail = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; if (g_fail <= 40) { printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } } while (0)

// ---- allocators for the set (plain, and one that fails after a budget)
static void* a_plain(size_t b) { return calloc(1, b); }
static void f_plain(void* p, size_t) { free(p); }
static int g_allocBudget = 1 << 30;
static void* a_budget(size_t b) { if (g_allocBudget-- <= 0) return nullptr; return calloc(1, b); }

// ---- a synthetic engine: LuaThread ctor / dtor and the wrapper's original body
struct FakeThread { uint8_t mem[ltg::kThreadSize]; };
static int32_t g_fakeIdCounter = ltg::kIdCounterStart;     // the engine's DAT_182400A18
static bool g_ctorThrows = false;
static void* fake_ctor(void* self) {
    *(int32_t*)((uint8_t*)self + ltg::kThreadId) = g_fakeIdCounter++;   // the engine takes the id first (0xF85584)
    if (g_ctorThrows) throw std::runtime_error("ctor");
    return self;
}
static int g_dtorCalls = 0;
static void fake_dtor(void*) { g_dtorCalls++; }
struct Call { void* cap; void* L; };
static std::vector<Call> g_calls;
static void fake_notify(void* cap, void* L) { g_calls.push_back({ cap, L }); }
// the think-progress wrapper's original 0x100C460 (lambda, L, state name, luabind::object&): records its arguments only
struct PCall { void* cap; void* L; const char* name; void* obj; };
static std::vector<PCall> g_pcalls;
static void fake_progress(void* cap, void* L, const char* name, void* obj) { g_pcalls.push_back({ cap, L, name, obj }); }
// a page nobody may touch: name / obj pointers into it prove the guard's decision never reads the caller's arguments
static uint8_t* g_noAccess = nullptr;
static const char* na_name() { return (const char*)g_noAccess; }
static void* na_obj() { return g_noAccess + 0x10; }
static int g_progressFaults = 0;
// ltg::progress under SEH: an access violation (the guard read name / obj) counts as a fault and returns -1
static int progress_seh(ltg::Guard& g, void* cap, void* L, const char* name, void* obj) {
    __try { return (int)ltg::progress(g, cap, L, name, obj, fake_progress); }
    __except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH) {
        g_progressFaults++; return -1;
    }
}

struct Cap { uint8_t b[0x50] = {}; void set(void* thread, void* frame) { *(void**)(b + ltg::kCapThread) = thread; *(void**)(b + ltg::kCapFrame) = frame; } };

static std::unique_ptr<ltg::Guard> new_guard(ltg::alloc_fn a = a_plain, size_t cap0 = 16) {
    std::unique_ptr<ltg::Guard> g(new ltg::Guard());
    g->init(cap0, a, f_plain);
    return g;
}
static void do_make(ltg::Guard& g, void* t) { ltg::made(g, t, fake_ctor); }
static void do_free(ltg::Guard& g, void* t, const char* name = "Entity(1, test)") {
    ltg::freed(g, t, *(int32_t*)((uint8_t*)t + ltg::kThreadId), name, strlen(name), 1000, fake_dtor);
}

// 1. the three cases of the wrapper, one by one
static void test_cases() {
    auto g = new_guard();
    FakeThread* a = new FakeThread(); FakeThread* b = new FakeThread();
    do_make(*g, a); do_make(*g, b);
    Cap cap; int frame = 0; void* L = (void*)0x1234;
    // live thread -> the engine's wrapper runs, with the same arguments
    g_calls.clear(); cap.set(a, &frame);
    CHECK(ltg::notify(*g, cap.b, L, fake_notify) == ltg::kLive, "live thread: verdict");
    CHECK(g_calls.size() == 1 && g_calls[0].cap == cap.b && g_calls[0].L == L, "live thread: the original was not called once with (cap, L)");
    // freed thread -> dropped: the original is not called
    do_free(*g, a);
    CHECK(g_dtorCalls >= 1, "the dtor hook calls the engine's dtor");
    g_calls.clear();
    CHECK(ltg::notify(*g, cap.b, L, fake_notify) == ltg::kDead, "freed thread: verdict");
    CHECK(g_calls.empty(), "freed thread: the original ran (must be dropped)");
    CHECK(g->st.util.dropped == 1, "freed thread: dropped counter %lld", (long long)g->st.util.dropped);
    // null capture -> the original (stock's direct-call path)
    g_calls.clear(); cap.set(nullptr, &frame);
    CHECK(ltg::notify(*g, cap.b, L, fake_notify) == ltg::kNull, "null capture: verdict");
    CHECK(g_calls.size() == 1, "null capture: the original must run");
    CHECK(g->st.util.nullCap == 1 && g->st.util.checked == 2 && g->st.util.passedLive == 1, "counters null %lld checked %lld live %lld",
          (long long)g->st.util.nullCap, (long long)g->st.util.checked, (long long)g->st.util.passedLive);
    // the other thread is untouched by a's free
    g_calls.clear(); cap.set(b, &frame);
    CHECK(ltg::notify(*g, cap.b, L, fake_notify) == ltg::kLive && g_calls.size() == 1, "an unrelated live thread stays live");
    // address reuse: a new LuaThread at the freed address is live again
    do_make(*g, a);
    g_calls.clear(); cap.set(a, &frame);
    CHECK(ltg::notify(*g, cap.b, L, fake_notify) == ltg::kLive && g_calls.size() == 1, "reused address: a new thread there must be live");
    CHECK(g->live_count() == 2, "live count %zu", g->live_count());
    // dead ring: the freed thread's id and name
    ltg::DeadRec d = {};
    do_free(*g, b, "Entity(4242, stonehearth:hearthling)");
    CHECK(g->dead_info((uintptr_t)b, &d) && d.id == *(int32_t*)(b->mem + ltg::kThreadId) && !strcmp(d.name, "Entity(4242, stonehearth:hearthling)"),
          "dead ring: id %d name '%s'", d.id, d.name);
    CHECK(!g->dead_info((uintptr_t)0x10, &d), "dead ring: an unknown pointer");
    // a long name is cut, not overrun
    std::string longName(200, 'x');
    FakeThread* c = new FakeThread(); do_make(*g, c); do_free(*g, c, longName.c_str());
    CHECK(g->dead_info((uintptr_t)c, &d) && strlen(d.name) == sizeof(d.name) - 1, "dead ring: long name length %zu", strlen(d.name));
    // after kDeadRing more frees the old record is gone
    std::vector<FakeThread*> many;
    for (uint32_t i = 0; i < ltg::kDeadRing; i++) { FakeThread* t = new FakeThread(); many.push_back(t); do_make(*g, t); do_free(*g, t); }
    CHECK(!g->dead_info((uintptr_t)c, &d), "dead ring: a record older than %u frees must be gone", ltg::kDeadRing);
    CHECK(g->st.eraseMiss == 0 && g->st.dupInsert == 0, "erase misses %lld dup %lld", (long long)g->st.eraseMiss, (long long)g->st.dupInsert);
    // a dtor of a thread the set never had: counted as a miss, nothing else
    FakeThread* stranger = new FakeThread();
    do_free(*g, stranger);
    CHECK(g->st.eraseMiss == 1, "erase miss counted");
    // a ctor that throws: nothing joins the set
    FakeThread* thrower = new FakeThread();
    g_ctorThrows = true; bool threw = false;
    try { do_make(*g, thrower); } catch (const std::exception&) { threw = true; }
    g_ctorThrows = false;
    CHECK(threw && !g->live((uintptr_t)thrower), "a throwing ctor must not add the object");
    for (auto* t : many) delete t;
    delete a; delete b; delete c; delete stranger; delete thrower;
}

// 1b. the think-progress wrapper 0x100C460: the same three cases, the four arguments passed through unchanged, its own
// counters (the utility-changed ones do not move), and a drop that reads neither the state name nor the object
static void test_progress() {
    auto g = new_guard();
    FakeThread* a = new FakeThread(); FakeThread* b = new FakeThread();
    do_make(*g, a); do_make(*g, b);
    Cap cap; int frame = 0; void* L = (void*)0x5678;
    const char* nm = na_name(); void* obj = na_obj();
    // live thread -> the engine's wrapper, with (cap, L, name, obj) exactly
    g_pcalls.clear(); cap.set(a, &frame);
    CHECK(progress_seh(*g, cap.b, L, nm, obj) == ltg::kLive, "progress live: verdict");
    CHECK(g_pcalls.size() == 1 && g_pcalls[0].cap == cap.b && g_pcalls[0].L == L && g_pcalls[0].name == nm && g_pcalls[0].obj == obj,
          "progress live: the original was not called once with (cap, L, name, obj)");
    // freed thread -> dropped, the original not called, name / obj untouched (no-access page)
    do_free(*g, a);
    g_pcalls.clear();
    CHECK(progress_seh(*g, cap.b, L, nm, obj) == ltg::kDead, "progress freed: verdict");
    CHECK(g_pcalls.empty(), "progress freed: the original ran (must be dropped)");
    // the same freed thread through the utility-changed wrapper: dropped too, counted there
    g_calls.clear();
    CHECK(ltg::notify(*g, cap.b, L, fake_notify) == ltg::kDead && g_calls.empty(), "utility path on the same freed thread: dropped");
    // null capture -> the original (stock's direct-call path at 0x100D846)
    g_pcalls.clear(); cap.set(nullptr, &frame);
    CHECK(progress_seh(*g, cap.b, L, nm, obj) == ltg::kNull && g_pcalls.size() == 1 && g_pcalls[0].obj == obj,
          "progress null capture: the original must run with the same arguments");
    // an unrelated live thread
    g_pcalls.clear(); cap.set(b, &frame);
    CHECK(progress_seh(*g, cap.b, L, nm, obj) == ltg::kLive && g_pcalls.size() == 1, "progress: an unrelated live thread");
    // per-path counters
    const ltg::PathStats& p = g->st.prog; const ltg::PathStats& u = g->st.util;
    CHECK(p.checked == 3 && p.passedLive == 2 && p.dropped == 1 && p.nullCap == 1 && p.passedBroken == 0,
          "progress counters: checked %lld live %lld dropped %lld null %lld broken %lld", (long long)p.checked, (long long)p.passedLive,
          (long long)p.dropped, (long long)p.nullCap, (long long)p.passedBroken);
    CHECK(u.checked == 1 && u.dropped == 1 && u.passedLive == 0 && u.nullCap == 0, "utility counters moved by the progress path: checked %lld dropped %lld live %lld null %lld",
          (long long)u.checked, (long long)u.dropped, (long long)u.passedLive, (long long)u.nullCap);
    // untrusted (or a broken set): everything reaches the engine, never a drop
    FakeThread* c = new FakeThread(); do_make(*g, c); do_free(*g, c);
    g->distrust();
    g_pcalls.clear(); cap.set(c, &frame);
    CHECK(progress_seh(*g, cap.b, L, nm, obj) == ltg::kBroken && g_pcalls.size() == 1 && g_pcalls[0].name == nm,
          "progress untrusted: the engine runs");
    CHECK(p.passedBroken == 1 && p.dropped == 1, "progress untrusted: passed %lld dropped %lld", (long long)p.passedBroken, (long long)p.dropped);
    g_allocBudget = 0;
    auto g2 = new_guard(a_budget, 16);
    g_allocBudget = 1 << 30;
    g_pcalls.clear(); cap.set(c, &frame);
    CHECK(g2->set.broken && progress_seh(*g2, cap.b, L, nm, obj) == ltg::kBroken && g_pcalls.size() == 1,
          "progress broken set: the engine runs");
    delete a; delete b; delete c;
}

// 2. random ctor / dtor / notify sequences over a small pool of addresses (heavy reuse), against a model
static void test_model() {
    auto g = new_guard(a_plain, 16);                       // start tiny: growth happens many times
    std::mt19937_64 rng(12345);
    const int kPool = 3000;
    // addresses: a real block per slot, plus clustered fake addresses sharing low bits (stride 0x1D00 and 0x10000)
    std::vector<uint8_t*> pool;
    std::vector<std::unique_ptr<FakeThread>> blocks;
    for (int i = 0; i < kPool / 2; i++) { blocks.emplace_back(new FakeThread()); pool.push_back(blocks.back()->mem); }
    uint8_t* base = (uint8_t*)VirtualAlloc(nullptr, (size_t)(kPool / 2 + 1) * 0x10000, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
    for (int i = 0; i < kPool / 2; i++) pool.push_back(base + (size_t)i * 0x10000);
    std::unordered_set<uintptr_t> model;
    int64_t expDropped[2] = {}, expLive[2] = {}, expNull[2] = {};   // [0] utility-changed, [1] think-progress
    int bad = 0;
    for (int step = 0; step < 400000; step++) {
        uint8_t* t = pool[rng() % pool.size()];
        const int op = (int)(rng() % 10);
        if (op < 3) {                                      // ctor (only on a free address, as the engine does)
            if (!model.count((uintptr_t)t)) { do_make(*g, t); model.insert((uintptr_t)t); }
        } else if (op < 5) {                               // dtor + free
            if (model.count((uintptr_t)t)) { do_free(*g, t); model.erase((uintptr_t)t); }
        } else {                                           // a notification capturing t (1 in 20: null), either wrapper
            Cap cap; const bool null = rng() % 20 == 0; cap.set(null ? nullptr : t, nullptr);
            const int path = (int)(rng() % 2);
            g_calls.clear(); g_pcalls.clear();
            const ltg::Verdict v = path == 0 ? ltg::notify(*g, cap.b, nullptr, fake_notify)
                                             : (ltg::Verdict)progress_seh(*g, cap.b, nullptr, na_name(), na_obj());
            const size_t ran = path == 0 ? g_calls.size() : g_pcalls.size(), other = path == 0 ? g_pcalls.size() : g_calls.size();
            const ltg::Verdict want = null ? ltg::kNull : model.count((uintptr_t)t) ? ltg::kLive : ltg::kDead;
            if (v != want || ran != (want == ltg::kDead ? 0u : 1u) || other != 0) {
                if (bad++ < 5) printf("model step %d path %d: verdict %d want %d, calls %zu / %zu\n", step, path, v, want, ran, other);
            }
            if (want == ltg::kDead) expDropped[path]++; else if (want == ltg::kLive) expLive[path]++; else expNull[path]++;
        }
    }
    CHECK(bad == 0, "model: %d verdicts differ", bad);
    CHECK(g->live_count() == model.size(), "model: live %zu vs %zu", g->live_count(), model.size());
    const ltg::PathStats* ps[2] = { &g->st.util, &g->st.prog };
    for (int k = 0; k < 2; k++)
        CHECK(ps[k]->dropped == expDropped[k] && ps[k]->passedLive == expLive[k] && ps[k]->nullCap == expNull[k] &&
              ps[k]->checked == expDropped[k] + expLive[k],
              "model counters path %d: dropped %lld/%lld live %lld/%lld null %lld/%lld checked %lld", k, (long long)ps[k]->dropped,
              (long long)expDropped[k], (long long)ps[k]->passedLive, (long long)expLive[k], (long long)ps[k]->nullCap, (long long)expNull[k],
              (long long)ps[k]->checked);
    CHECK(g->st.eraseMiss == 0 && g->st.dupInsert == 0, "model: erase misses %lld dup %lld", (long long)g->st.eraseMiss, (long long)g->st.dupInsert);
    for (uint8_t* t : pool) CHECK(g->live((uintptr_t)t) == (model.count((uintptr_t)t) != 0), "model: final membership of %p", (void*)t);
    printf("model: 400000 steps, %zu live at the end, set capacity %zu; utility-changed %lld drops, %lld live, %lld null; "
           "think-progress %lld drops, %lld live, %lld null\n", model.size(), g->set.cap, (long long)expDropped[0], (long long)expLive[0],
           (long long)expNull[0], (long long)expDropped[1], (long long)expLive[1], (long long)expNull[1]);
    VirtualFree(base, 0, MEM_RELEASE);
}

// 3. the set alone: many keys, deletes in random order, every slot empty at the end
static void test_set() {
    ltg::PtrSet s; s.init(16, a_plain, f_plain);
    std::mt19937_64 rng(777);
    std::vector<uintptr_t> keys;
    std::unordered_set<uintptr_t> model;
    for (int i = 0; i < 200000; i++) {
        uintptr_t k = (uintptr_t)(rng() & 0x00007FFFFFFFFFF0ull) | 0x10;   // 16-aligned, non-zero
        if (i % 3 == 0) k = 0x200000000ull + (uintptr_t)(i % 5000) * 0x1D00;  // clustered, with repeats
        int r = s.insert(k);
        const bool fresh = model.insert(k).second;
        if (r != (fresh ? 1 : 0)) { CHECK(false, "set insert %d for fresh=%d", r, fresh); break; }
        keys.push_back(k);
    }
    CHECK(s.n == model.size(), "set size %zu vs %zu", s.n, model.size());
    std::shuffle(keys.begin(), keys.end(), rng);
    int bad = 0;
    for (size_t i = 0; i < keys.size(); i++) {
        const uintptr_t k = keys[i];
        const bool want = model.erase(k) != 0;
        if (s.erase(k) != want) bad++;
        if (i % 997 == 0)                                  // spot-check membership of everything still in
            for (int j = 0; j < 50; j++) { size_t x = rng() % keys.size(); if (s.contains(keys[x]) != (model.count(keys[x]) != 0)) bad++; }
    }
    CHECK(bad == 0, "set: %d wrong answers during deletes", bad);
    size_t used = 0; for (size_t i = 0; i < s.cap; i++) used += s.slots[i] != 0;
    CHECK(s.n == 0 && used == 0, "set: n %zu, %zu slots still used", s.n, used);
    CHECK(!s.contains(0) && s.insert(0) == -1 && !s.erase(0), "set: key 0 is never a member");
}

// 4. no memory: the set breaks, and from then on every notification goes to the engine (never a drop on a stale set)
static void test_broken() {
    g_allocBudget = 1;                                     // the initial table only
    auto g = new_guard(a_budget, 16);
    std::vector<std::unique_ptr<FakeThread>> ts;
    for (int i = 0; i < 9; i++) { ts.emplace_back(new FakeThread()); do_make(*g, ts.back().get()); }   // the 9th needs a grow
    CHECK(g->set.broken, "the failed grow must mark the set broken");
    Cap cap; g_calls.clear();
    cap.set(ts.back().get(), nullptr);                     // made after the break: not in the set
    CHECK(ltg::notify(*g, cap.b, nullptr, fake_notify) == ltg::kBroken && g_calls.size() == 1, "broken set: a thread made after the break must reach the engine");
    FakeThread freedOne; do_make(*g, &freedOne); do_free(*g, &freedOne);
    g_calls.clear(); cap.set(&freedOne, nullptr);
    CHECK(ltg::notify(*g, cap.b, nullptr, fake_notify) == ltg::kBroken && g_calls.size() == 1, "broken set: everything goes to the engine");
    CHECK(g->st.util.dropped == 0 && g->st.util.passedBroken == 2, "broken set: dropped %lld passed %lld", (long long)g->st.util.dropped, (long long)g->st.util.passedBroken);
    // init failure: broken from the start
    g_allocBudget = 0;
    auto g2 = new_guard(a_budget, 16);
    CHECK(g2->set.broken, "init failure: broken");
    FakeThread t2; cap.set(&t2, nullptr); g_calls.clear();
    CHECK(ltg::notify(*g2, cap.b, nullptr, fake_notify) == ltg::kBroken && g_calls.size() == 1, "init failure: the engine runs");
    g_allocBudget = 1 << 30;
}

// 5. the install precondition: every LuaThread made so far went through the ctor hook
static void test_all_tracked() {
    CHECK(ltg::all_tracked(1, 0), "counter 1, none seen");
    CHECK(ltg::all_tracked(5, 4), "counter 5, 4 seen");
    CHECK(!ltg::all_tracked(5, 3), "counter 5, 3 seen: one made before the hook");
    CHECK(!ltg::all_tracked(2, 0), "counter 2, none seen");
    // the fake engine: the hook sees every ctor -> the counter agrees
    auto g = new_guard();
    g_fakeIdCounter = ltg::kIdCounterStart;
    std::vector<std::unique_ptr<FakeThread>> ts;
    for (int i = 0; i < 7; i++) { ts.emplace_back(new FakeThread()); do_make(*g, ts.back().get()); }
    CHECK(ltg::all_tracked(g_fakeIdCounter, g->st.made), "fake engine: counter %d made %lld", g_fakeIdCounter, (long long)g->st.made);
    fake_ctor(new FakeThread());                           // one made without the hook
    CHECK(!ltg::all_tracked(g_fakeIdCounter, g->st.made), "fake engine: an untracked ctor must be seen");
}

// 5b. the minute check (lt_guard.h ltg_log): gap = (counter - start) - (made + threw); the same non-zero gap twice in a
// row -> distrust -> every notification goes to the engine
static void test_gap() {
    CHECK(!ltg::gap_stable(0, 0), "gap 0, 0: fine");
    CHECK(!ltg::gap_stable(1, 0), "gap 1 once (a ctor in flight): fine");
    CHECK(!ltg::gap_stable(0, 1), "gap back to 0: fine");
    CHECK(!ltg::gap_stable(2, 1), "gap 2 after 1: not yet");
    CHECK(!ltg::gap_stable(-1, 1), "gap -1 after 1: not yet");
    CHECK(ltg::gap_stable(1, 1), "gap 1 twice: untracked");
    CHECK(ltg::gap_stable(-1, -1), "gap -1 twice: untracked");
    auto g = new_guard();
    g_fakeIdCounter = ltg::kIdCounterStart;
    auto gap = [&]() { return (int64_t)g_fakeIdCounter - ltg::kIdCounterStart - (g->st.made + g->st.ctorThrew); };
    std::vector<std::unique_ptr<FakeThread>> ts;
    for (int i = 0; i < 5; i++) { ts.emplace_back(new FakeThread()); do_make(*g, ts.back().get()); }
    CHECK(gap() == 0, "five ctors: gap %lld", (long long)gap());
    // a ctor that throws took its id: counted, so the gap stays 0
    FakeThread thrower; g_ctorThrows = true; bool threw = false;
    try { do_make(*g, &thrower); } catch (const std::exception&) { threw = true; }
    g_ctorThrows = false;
    CHECK(threw && g->st.ctorThrew == 1 && gap() == 0, "throwing ctor: threw %lld gap %lld", (long long)g->st.ctorThrew, (long long)gap());
    CHECK(!g->live((uintptr_t)&thrower), "throwing ctor: not live");
    // one made without the hook: gap 1 in every sample from now on
    FakeThread stray; fake_ctor(&stray);
    int64_t before = 0; bool fired = false;
    for (int minute = 0; minute < 2; minute++) { const int64_t now = gap(); if (!g->untrusted && ltg::gap_stable(now, before)) { g->distrust(); fired = true; } before = now; }
    CHECK(fired && g->untrusted, "untracked ctor: distrusted after two samples");
    Cap cap; g_calls.clear();
    cap.set(&stray, nullptr);                              // not in the set: would have been dropped
    CHECK(ltg::notify(*g, cap.b, nullptr, fake_notify) == ltg::kBroken && g_calls.size() == 1, "untrusted: the untracked thread reaches the engine");
    do_free(*g, ts[0].get()); cap.set(ts[0].get(), nullptr); g_calls.clear();
    CHECK(ltg::notify(*g, cap.b, nullptr, fake_notify) == ltg::kBroken && g_calls.size() == 1, "untrusted: everything goes to the engine");
    CHECK(g->st.util.dropped == 0 && g->st.util.passedBroken == 2, "untrusted: dropped %lld passed %lld", (long long)g->st.util.dropped, (long long)g->st.util.passedBroken);
}

// 5c. the install (ltg::install_set + may_hook_wrappers) on a fake engine whose LuaThread ctor / dtor go through the guard
// only once their hook is in: early install then LuaThreads (the fix), LuaThreads then the install (night run 5 item 18a:
// 5 made before the ctor hook -> refused), and ctors / dtors that race the install
struct FakeEngine {
    ltg::Guard* g = nullptr;
    bool ctorHooked = false, dtorHooked = false, failDtor = false, failCtor = false;
    std::vector<std::string> order;                        // the install steps, in the order they ran
    std::function<void()> afterFirstHook;                  // another OS thread, right after the first hook went in
    std::function<void()> whileCtorHookGoesIn;             // another OS thread, while the ctor hook is being written
    void make(FakeThread* t) { if (ctorHooked) ltg::made(*g, t, fake_ctor); else fake_ctor(t); }
    void destroy(FakeThread* t) {
        if (dtorHooked) ltg::freed(*g, t, *(int32_t*)(t->mem + ltg::kThreadId), "Entity(7, x)", 12, 0, fake_dtor); else fake_dtor(t);
    }
};
static bool fe_hook_dtor(void* c) {
    FakeEngine* e = (FakeEngine*)c; e->order.push_back("dtor");
    if (e->failDtor) return false;
    e->dtorHooked = true;
    if (e->order.size() == 1 && e->afterFirstHook) e->afterFirstHook();
    return true;
}
static bool fe_hook_ctor(void* c) {
    FakeEngine* e = (FakeEngine*)c; e->order.push_back("ctor");
    if (e->failCtor) return false;
    if (e->whileCtorHookGoesIn) e->whileCtorHookGoesIn();
    e->ctorHooked = true;
    if (e->order.size() == 1 && e->afterFirstHook) e->afterFirstHook();
    return true;
}
static int32_t fe_counter(void* c) { ((FakeEngine*)c)->order.push_back("counter"); return g_fakeIdCounter; }
static ltg::SetResult fe_install(FakeEngine& e, ltg::Guard& g, int32_t* id, ltg::alloc_fn a = a_plain) {
    e.g = &g;
    const ltg::SetOps ops = { &e, fe_hook_dtor, fe_hook_ctor, fe_counter };
    return ltg::install_set(g, 16, a, f_plain, ops, id);
}
static void test_install() {
    const std::vector<std::string> kOrder = { "dtor", "ctor", "counter" };
    // A. the fix: the set goes in first (counter at its start), the LuaThreads come later
    {
        g_fakeIdCounter = ltg::kIdCounterStart;
        auto g = new_guard(); FakeEngine e; int32_t id = -1;
        const ltg::SetResult r = fe_install(e, *g, &id);
        CHECK(r == ltg::kSetOn && id == ltg::kIdCounterStart && ltg::may_hook_wrappers(r), "early install: result %d id %d", (int)r, id);
        CHECK(e.order == kOrder, "early install: dtor hook, ctor hook, then the counter");
        // then a game's worth of LuaThreads: made, freed, notified through both wrappers, against a model
        std::vector<std::unique_ptr<FakeThread>> pool;
        for (int i = 0; i < 400; i++) pool.emplace_back(new FakeThread());
        std::unordered_set<FakeThread*> live;
        std::mt19937 rng(11);
        int wrong = 0; size_t engineCalls = 0, drops = 0;
        g_calls.clear(); g_pcalls.clear();
        for (int k = 0; k < 40000; k++) {
            FakeThread* t = pool[rng() % pool.size()].get();
            const unsigned op = rng() % 4;
            if (op == 0) { if (!live.count(t)) { e.make(t); live.insert(t); } }
            else if (op == 1) { if (live.count(t)) { e.destroy(t); live.erase(t); } }
            else {
                Cap cap; cap.set(t, nullptr);
                const bool isLive = live.count(t) != 0;
                const size_t before = g_calls.size() + g_pcalls.size();
                const ltg::Verdict v = op == 2 ? ltg::notify(*g, cap.b, nullptr, fake_notify)
                                               : ltg::progress(*g, cap.b, nullptr, "ready", nullptr, fake_progress);
                const size_t ran = g_calls.size() + g_pcalls.size() - before;
                if (isLive ? (v != ltg::kLive || ran != 1) : (v != ltg::kDead || ran != 0)) wrong++;
                engineCalls += ran; if (v == ltg::kDead) drops++;
            }
        }
        CHECK(wrong == 0, "early install: %d notifications decided against the model", wrong);
        CHECK(drops > 0 && engineCalls > 0, "early install: both outcomes exercised (drops %zu, engine %zu)", drops, engineCalls);
        CHECK(g->live_count() == live.size() && g->st.eraseMiss == 0 && g->st.dupInsert == 0,
              "early install: live %zu model %zu erase misses %lld", g->live_count(), live.size(), (long long)g->st.eraseMiss);
        const int64_t gap = (int64_t)g_fakeIdCounter - ltg::kIdCounterStart - (g->st.made + g->st.ctorThrew);
        CHECK(gap == 0 && !g->untrusted, "early install: the minute check sees gap %lld", (long long)gap);
        g_calls.clear(); g_pcalls.clear();
    }
    // B. night run 5 item 18a: 5 LuaThreads made before the hooks -> refused, exactly as logged (counter 6, 0 seen), and
    // the wrappers stay stock: each of those live threads would look freed to the set
    {
        g_fakeIdCounter = ltg::kIdCounterStart;
        auto g = new_guard(); FakeEngine e; int32_t id = -1;
        std::vector<std::unique_ptr<FakeThread>> early;
        for (int i = 0; i < 5; i++) { early.emplace_back(new FakeThread()); e.make(early.back().get()); }
        const ltg::SetResult r = fe_install(e, *g, &id);
        CHECK(r == ltg::kSetUntracked && id == 6 && g->st.made == 0 && !ltg::may_hook_wrappers(r),
              "late install: result %d id %d seen %lld (want refused, 6, 0)", (int)r, id, (long long)g->st.made);
        Cap cap; cap.set(early[2].get(), nullptr);
        CHECK(g->check(cap.b, g->st.util) == ltg::kDead, "late install: a live thread made before the hook looks freed (why it refuses)");
        // threads made after the refused install are tracked, but the wrappers never go in: stock for all of them
        FakeThread later; e.make(&later);
        CHECK(g->live((uintptr_t)&later) && !ltg::may_hook_wrappers(r), "late install: hooks keep the set, wrappers stay stock");
    }
    // C. one LuaThread made and freed before the install: nothing live is missing, but the counter cannot tell -> refused
    {
        g_fakeIdCounter = ltg::kIdCounterStart;
        auto g = new_guard(); FakeEngine e; int32_t id = -1;
        FakeThread t; e.make(&t); e.destroy(&t);
        const ltg::SetResult r = fe_install(e, *g, &id);
        CHECK(r == ltg::kSetUntracked && !ltg::may_hook_wrappers(r), "made + freed before: result %d", (int)r);
    }
    // D. a ctor on another OS thread while the ctor hook is written (it misses the hook, its id is taken) -> refused
    {
        g_fakeIdCounter = ltg::kIdCounterStart;
        auto g = new_guard(); FakeEngine e; int32_t id = -1;
        FakeThread t; e.whileCtorHookGoesIn = [&]() { e.make(&t); };
        const ltg::SetResult r = fe_install(e, *g, &id);
        CHECK(r == ltg::kSetUntracked && id == 2 && !g->live((uintptr_t)&t), "ctor during the ctor hook: result %d id %d", (int)r, id);
    }
    // E. a LuaThread made and freed right after the first hook (between the two): refused. Dtor first is what makes this
    // safe: with the ctor hook first, its entry would stay in the set after the free (a freed thread that looks live)
    {
        g_fakeIdCounter = ltg::kIdCounterStart;
        auto g = new_guard(); FakeEngine e; int32_t id = -1;
        FakeThread t; e.afterFirstHook = [&]() { e.make(&t); e.destroy(&t); };
        const ltg::SetResult r = fe_install(e, *g, &id);
        CHECK(r == ltg::kSetUntracked && !g->live((uintptr_t)&t), "make + free between the hooks: result %d live %d", (int)r,
              (int)g->live((uintptr_t)&t));
    }
    // F. failures: nothing after the failed step, never the wrappers
    {
        g_fakeIdCounter = ltg::kIdCounterStart;
        auto g = new_guard(); FakeEngine e; int32_t id = -1; e.failDtor = true;
        const ltg::SetResult r = fe_install(e, *g, &id);
        CHECK(r == ltg::kSetDtorFailed && e.order == std::vector<std::string>{ "dtor" } && !ltg::may_hook_wrappers(r), "dtor hook fails: %d", (int)r);
    }
    {
        g_fakeIdCounter = ltg::kIdCounterStart;
        auto g = new_guard(); FakeEngine e; int32_t id = -1; e.failCtor = true;
        const ltg::SetResult r = fe_install(e, *g, &id);
        CHECK(r == ltg::kSetCtorFailed && e.order.size() == 2 && !ltg::may_hook_wrappers(r), "ctor hook fails: %d", (int)r);
    }
    {
        g_fakeIdCounter = ltg::kIdCounterStart;
        std::unique_ptr<ltg::Guard> g(new ltg::Guard()); FakeEngine e; int32_t id = -1;
        g_allocBudget = 0;
        const ltg::SetResult r = fe_install(e, *g, &id, a_budget);
        g_allocBudget = 1 << 30;
        CHECK(r == ltg::kSetNoMemory && e.order.empty() && !ltg::may_hook_wrappers(r), "no memory: %d, %zu steps", (int)r, e.order.size());
    }
    CHECK(!ltg::may_hook_wrappers(ltg::kSetNotTried), "never tried (switch off, bytes differ): no wrappers");
    // G. a ctor already past the hook's bytes when it went in, taking its id after the counter read: the install passes,
    // the minute check (two samples with the same gap) then hands everything to the engine
    {
        g_fakeIdCounter = ltg::kIdCounterStart;
        auto g = new_guard(); FakeEngine e; int32_t id = -1;
        const ltg::SetResult r = fe_install(e, *g, &id);
        FakeThread inflight; fake_ctor(&inflight);         // finishes without the hook
        int64_t before = 0; bool fired = false;
        for (int minute = 0; minute < 2; minute++) {
            const int64_t now = (int64_t)g_fakeIdCounter - ltg::kIdCounterStart - (g->st.made + g->st.ctorThrew);
            if (!g->untrusted && ltg::gap_stable(now, before)) { g->distrust(); fired = true; }
            before = now;
        }
        Cap cap; cap.set(&inflight, nullptr); g_calls.clear();
        CHECK(r == ltg::kSetOn && fired && ltg::notify(*g, cap.b, nullptr, fake_notify) == ltg::kBroken && g_calls.size() == 1,
              "in-flight ctor across the install: result %d, distrusted %d", (int)r, (int)fired);
        g_calls.clear();
    }
}

// 6. several OS threads at once (the lock): readers never see a live thread as freed
static void test_threads() {
    auto g = new_guard(a_plain, 16);
    std::vector<std::unique_ptr<FakeThread>> stable;
    for (int i = 0; i < 64; i++) { stable.emplace_back(new FakeThread()); do_make(*g, stable.back().get()); }
    std::atomic<int> wrong(0); std::atomic<bool> stop(false);
    std::vector<std::thread> ws;
    for (int w = 0; w < 3; w++)
        ws.emplace_back([&, w]() {                         // churn: make / free their own addresses (forces growth and shifts)
            std::vector<std::unique_ptr<FakeThread>> mine;
            for (int i = 0; i < 300; i++) mine.emplace_back(new FakeThread());
            std::mt19937 r(w);
            for (int k = 0; k < 60000; k++) {
                FakeThread* t = mine[r() % mine.size()].get();
                if (g->live((uintptr_t)t)) ltg::freed(*g, t, 0, nullptr, 0, 0, fake_dtor); else ltg::made(*g, t, fake_ctor);
            }
            for (auto& t : mine) if (g->live((uintptr_t)t.get())) ltg::freed(*g, t.get(), 0, nullptr, 0, 0, fake_dtor);
        });
    std::thread reader([&]() {
        std::mt19937 r(99);
        while (!stop) {
            Cap cap; cap.set(stable[r() % stable.size()].get(), nullptr);
            if (g->check(cap.b, g->st.util) != ltg::kLive) wrong++;
        }
    });
    for (auto& t : ws) t.join();
    stop = true; reader.join();
    CHECK(wrong == 0, "threads: %d live checks came back not live", wrong.load());
    CHECK(g->live_count() == stable.size(), "threads: live %zu", g->live_count());
    CHECK(g->st.foreign > 0, "threads: ctor / dtor off the first thread must be counted");
}

// 7. what a check costs (informational)
static void bench() {
    auto g = new_guard(a_plain, 4096);
    std::vector<std::unique_ptr<FakeThread>> ts;
    for (int i = 0; i < 1000; i++) { ts.emplace_back(new FakeThread()); do_make(*g, ts.back().get()); }
    std::vector<Cap> caps(1024);
    for (size_t i = 0; i < caps.size(); i++) caps[i].set(ts[i % ts.size()].get(), nullptr);
    const int n = 4000000; volatile int sink = 0;
    auto t0 = std::chrono::high_resolution_clock::now();
    for (int i = 0; i < n; i++) sink += g->check(caps[i & 1023].b, g->st.util);
    auto t1 = std::chrono::high_resolution_clock::now();
    printf("bench: %.1f ns per notification check (1000 live threads)\n", std::chrono::duration<double, std::nano>(t1 - t0).count() / n);
}

// ---- 8. the real engine file: every byte the install compares, the thunk targets, the id counter's start value
static std::vector<uint8_t> g_file;
static bool rva_off(uint32_t rva, size_t len, size_t* off) {
    const uint8_t* b = g_file.data();
    const uint32_t pe = *(const uint32_t*)(b + 0x3C);
    const uint16_t ns = *(const uint16_t*)(b + pe + 6), opt = *(const uint16_t*)(b + pe + 20);
    const uint8_t* sec = b + pe + 24 + opt;
    for (int i = 0; i < ns; i++, sec += 40) {
        const uint32_t va = *(const uint32_t*)(sec + 12), rsz = *(const uint32_t*)(sec + 16), raw = *(const uint32_t*)(sec + 20);
        if (rva >= va && rva + len <= va + rsz) { *off = raw + (rva - va); return *off + len <= g_file.size(); }
    }
    return false;
}
static bool file_eq(uint32_t rva, const uint8_t* bytes, size_t len) {
    size_t off; if (!rva_off(rva, len, &off)) return false;
    return memcmp(g_file.data() + off, bytes, len) == 0;
}
static uint32_t rel32_target(uint32_t rva) {               // E8 / E9 rel32 at rva
    size_t off; if (!rva_off(rva, 5, &off)) return 0;
    return rva + 5 + *(const int32_t*)(g_file.data() + off + 1);
}
static int op_at(uint32_t rva) { size_t off; return rva_off(rva, 1, &off) ? g_file[off] : -1; }
static uint32_t jcc32_target(uint32_t rva) {               // 0F 8x rel32 at rva
    size_t off; if (!rva_off(rva, 6, &off)) return 0;
    return rva + 6 + *(const int32_t*)(g_file.data() + off + 2);
}
// every E8 / E9 rel32 in the executable sections whose target is `to` (the same byte scan as the RE's xref list: a
// non-instruction byte pattern would show up here too, so the pinned lists below are exactly what the scan found)
static std::vector<uint32_t> rel32_sites(uint32_t to, bool callsOnly) {
    std::vector<uint32_t> r;
    const uint8_t* b = g_file.data();
    const uint32_t pe = *(const uint32_t*)(b + 0x3C);
    const uint16_t ns = *(const uint16_t*)(b + pe + 6), opt = *(const uint16_t*)(b + pe + 20);
    const uint8_t* sec = b + pe + 24 + opt;
    for (int i = 0; i < ns; i++, sec += 40) {
        const uint32_t vsz = *(const uint32_t*)(sec + 8), va = *(const uint32_t*)(sec + 12), rsz = *(const uint32_t*)(sec + 16),
                       raw = *(const uint32_t*)(sec + 20), ch = *(const uint32_t*)(sec + 36);
        if (!(ch & 0x20000000)) continue;
        const uint32_t len = rsz < vsz ? rsz : vsz;
        for (uint32_t k = 0; k + 5 <= len; k++) {
            const uint8_t op = b[raw + k];
            if (op != 0xE8 && (callsOnly || op != 0xE9)) continue;
            if (va + k + 5 + *(const int32_t*)(b + raw + k + 1) == to) r.push_back(va + k);
        }
    }
    return r;
}
static bool same_list(std::vector<uint32_t> got, std::vector<uint32_t> want) {
    std::sort(got.begin(), got.end()); std::sort(want.begin(), want.end()); return got == want;
}
static std::string hex_list(const std::vector<uint32_t>& v) {
    std::string s; char t[16];
    for (uint32_t x : v) { sprintf_s(t, "%s0x%X", s.empty() ? "" : " ", x); s += t; }
    return s;
}
// the 8-byte absolute pointers to imagebase + rva anywhere in the file (vtables, tables)
static int abs_ptr_count(uint32_t rva) {
    const uint8_t* b = g_file.data(); const uint32_t pe = *(const uint32_t*)(b + 0x3C);
    const uint64_t want = *(const uint64_t*)(b + pe + 24 + 24) + rva;   // OptionalHeader.ImageBase (PE32+)
    int n = 0;
    for (size_t k = 0; k + 8 <= g_file.size(); k++) if (*(const uint64_t*)(b + k) == want) n++;
    return n;
}
static void test_file(const char* path) {
    FILE* f = nullptr;
    if (fopen_s(&f, path, "rb") || !f) { CHECK(false, "cannot open %s", path); return; }
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    g_file.resize((size_t)sz); fread(g_file.data(), 1, g_file.size(), f); fclose(f);
    const uint8_t* b = g_file.data(); const uint32_t pe = *(const uint32_t*)(b + 0x3C);
    const uint32_t tds = *(const uint32_t*)(b + pe + 8), soi = *(const uint32_t*)(b + pe + 24 + 56);
    CHECK(tds == 0x5C33BC76 && soi == 0x03B31000, "engine build: stamp %08X size %08X", tds, soi);
    const ltg::SiteSpec* sites[4] = { &ltg::kSiteCtor, &ltg::kSiteDtor, &ltg::kSiteNotify, &ltg::kSiteProgress };
    for (const ltg::SiteSpec* s : sites) CHECK(file_eq(s->rva, s->expect, 16), "prologue of %s (0x%X) differs from the file", s->name, s->rva);
    for (size_t i = 0; i < ltg::kSpanCount; i++) {
        const ltg::Span& s = ltg::kSpans[i];
        CHECK(file_eq(s.rva, s.bytes, s.len), "%s (%u bytes) differs from the file", s.what, (unsigned)s.len);
    }
    CHECK(sizeof(ltg::kWrapBody) == 0x100B0A5 - 0x100AFE0, "wrapper body length %zu", sizeof(ltg::kWrapBody));
    // the calls inside the wrapper and _Destroy, and where their thunks lead
    CHECK(rel32_target(0x100B00B) == 0x337A3 && rel32_target(0x337A3) == 0xF8CC90, "wrapper -> is_running thunk -> 0xF8CC90");
    CHECK(rel32_target(0x100B064) == 0x3B868 && rel32_target(0x3B868) == 0xF8CAC0, "wrapper -> post thunk -> 0xF8CAC0");
    CHECK(rel32_target(0xF18E22) == 0x46E25 && rel32_target(0x46E25) == ltg::kSiteDtor.rva, "_Destroy -> dtor thunk -> 0xF85AE0");
    // the ctor's id counter: both rip-relative operands point at kRvaIdCounter, whose static value is the start value
    CHECK(0xF85584 + 6 + *(const int32_t*)(ltg::kCtorIdBytes + 2) == ltg::kRvaIdCounter, "ctor mov eax,[id counter]");
    CHECK(0xF8558D + 6 + *(const int32_t*)(ltg::kCtorIdBytes + 11) == ltg::kRvaIdCounter, "ctor inc [id counter]");
    size_t off;
    CHECK(rva_off(ltg::kRvaIdCounter, 4, &off) && *(const int32_t*)(g_file.data() + off) == ltg::kIdCounterStart, "id counter start value");
    // _Destroy frees exactly the LuaThread size after the dtor
    CHECK(*(const uint32_t*)(ltg::kDestroyBody + 24) == ltg::kThreadSize, "_Destroy frees 0x%X bytes", *(const uint32_t*)(ltg::kDestroyBody + 24));

    // ---- the think-progress wrapper 0x100C460
    // the hook steals whole instructions: the prologue is four 5-byte home stores (mov [rsp+20h],r9 first)
    const ltg::SiteSpec& sp = ltg::kSiteProgress;
    CHECK((sp.stolen == 5 || sp.stolen == 10 || sp.stolen == 15) && !memcmp(sp.expect, ltg::kProgEntry, 16),
          "progress: stolen %u must end on an instruction boundary of the home stores", (unsigned)sp.stolen);
    CHECK(sizeof(ltg::kProgEntry) == 0x40 && ltg::kProgEntry[0x3D] == 0x4C && ltg::kProgEntry[0x3E] == 0x8B && ltg::kProgEntry[0x3F] == 0xF1,
          "progress entry ends with mov r14,rcx");
    // the thread test: [r14+40h], null -> 0x100D846, is_running thunk, running -> 0x100D846
    CHECK(op_at(0x100CF82) == 0x0F && jcc32_target(0x100CF82) == 0x100D846, "progress: null capture -> direct call 0x100D846");
    CHECK(op_at(0x100CF8B) == 0xE8 && rel32_target(0x100CF8B) == 0x337A3 && rel32_target(0x337A3) == 0xF8CC90,
          "progress -> is_running thunk -> 0xF8CC90");
    CHECK(op_at(0x100CF92) == 0x0F && jcc32_target(0x100CF92) == 0x100D846, "progress: running -> direct call 0x100D846");
    CHECK(ltg::kProgTest[0] == 0x49 && ltg::kProgTest[1] == 0x8B && ltg::kProgTest[2] == 0x4E && ltg::kProgTest[3] == (uint8_t)ltg::kCapThread,
          "progress: the tested capture is lambda + kCapThread");
    // the post path: 0xFFD260 (lambda 93ed80a8), thunk 0x12B34 -> 0xFF73C0, post thunk -> 0xF8CAC0 on [r14+40h], epilogue
    CHECK(op_at(0x100D81E) == 0xE8 && rel32_target(0x100D81E) == 0xFFD260, "progress post: 0xFFD260 builds the posted lambda");
    CHECK(op_at(0x100D82D) == 0xE8 && rel32_target(0x100D82D) == 0x12B34 && rel32_target(0x12B34) == 0xFF73C0, "progress post: thunk 0x12B34 -> 0xFF73C0");
    CHECK(op_at(0x100D838) == 0x49 && ltg::kProgPost[0x3E] == (uint8_t)ltg::kCapThread, "progress post: into [r14 + kCapThread]");
    CHECK(op_at(0x100D83C) == 0xE8 && rel32_target(0x100D83C) == 0x3B868 && rel32_target(0x3B868) == 0xF8CAC0, "progress post -> post thunk -> 0xF8CAC0");
    CHECK(op_at(0x100D841) == 0xE9 && rel32_target(0x100D841) == 0x100DFCB, "progress post -> epilogue 0x100DFCB");
    // the only way in: one jmp from _Do_call 0x1086440 (no call, no ILT thunk, no pointer to it); the same for 0x100AFE0
    {
        const std::vector<uint32_t> inP = rel32_sites(0x100C460, false), inU = rel32_sites(0x100AFE0, false);
        CHECK(same_list(inP, { 0x108644A }), "progress wrapper entries: %s (want 0x108644A only)", hex_list(inP).c_str());
        CHECK(same_list(inU, { 0x1086307 }), "utility wrapper entries: %s (want 0x1086307 only)", hex_list(inU).c_str());
        CHECK(abs_ptr_count(0x100C460) == 0 && abs_ptr_count(0x100AFE0) == 0, "an absolute pointer to a wrapper body");
        // the _Do_call is reached through its ILT thunk 0x6E2B8, which one vtable slot holds
        CHECK(same_list(rel32_sites(0x1086440, false), { 0x6E2B8 }) && abs_ptr_count(0x6E2B8) == 1 && abs_ptr_count(0x1086440) == 0,
              "the _Do_call 0x1086440: one ILT thunk 0x6E2B8, one pointer to it");
    }
    // the inventory behind "these two wrappers are every closure with a captured LuaThread" (docs\stock_bug_guards.md):
    // get_current_thread's call sites (only 0x104F81B and 0x10500E0 store the result into a callback), the is_running and
    // post call sites (all others read ExecutionFrame+0x48 / ExecutionUnit+0x40), and the coroutine status helper (only
    // LuaThread's own code calls it: no is_running inlined anywhere else)
    {
        const std::vector<uint32_t> gct = rel32_sites(0x79BC7, true);
        CHECK(rel32_target(0x79BC7) == 0xF8B730 && same_list(gct, { 0xF8B936, 0x100FB8D, 0x101C730, 0x1031671, 0x103B192, 0x104F81B,
              0x10500E0, 0x105262E, 0x105EBC7, 0x1082F2F }), "get_current_thread call sites: %s", hex_list(gct).c_str());
        const std::vector<uint32_t> isr = rel32_sites(0x337A3, true);
        CHECK(same_list(isr, { 0xF41F5F, 0xF44D2E, 0xF58474, 0xF6142A, 0xF7FE21, 0x1007D50, 0x100B00B, 0x100C76C, 0x100CF8B,
              0x100FB7D, 0x101C720, 0x103165D, 0x104139B, 0x1049706, 0x104CBAC, 0x104F1DA, 0x1052617, 0x105EBA2, 0x107EA6D }),
              "is_running call sites: %s", hex_list(isr).c_str());
        const std::vector<uint32_t> post = rel32_sites(0x3B868, true);
        CHECK(same_list(post, { 0xF4316A, 0xF45BB3, 0x100B064, 0x100D83C, 0x103172E, 0x103184F, 0x1036288, 0x1074436 }),
              "post call sites: %s", hex_list(post).c_str());
        CHECK(rel32_sites(0xF8CC90, true).empty() && rel32_sites(0xF8CAC0, true).empty() && rel32_sites(0xF8B730, true).empty(),
              "a direct call (not through the thunk) to is_running / post / get_current_thread");
        const std::vector<uint32_t> st = rel32_sites(0x59165, true);
        bool inside = rel32_target(0x59165) == 0xF8B6A0 && !st.empty();
        for (uint32_t s : st) inside = inside && s >= 0xF85560 && s < 0xF96910;
        CHECK(inside, "coroutine status helper 0xF8B6A0 called outside LuaThread: %s", hex_list(st).c_str());
    }
    printf("file: %s checked (4 prologues, %zu spans, thunk targets, id counter, wrapper entries, call-site inventory)\n", path, ltg::kSpanCount);
}

// ---- 9. where the hook calls the two install steps (hook\src\stonehearth_expanded.cpp, init_thread): step 1 once, at the
// function's top level (not under a start-mode branch), after the engine checks and before the first wait; step 2 once,
// after it. (Night run 5 item 18a: step 1 used to come after the wait, and a fast load beat it.)
static size_t count_of(const std::string& s, const std::string& what) {
    size_t n = 0;
    for (size_t p = s.find(what); p != std::string::npos; p = s.find(what, p + 1)) n++;
    return n;
}
static void test_source(const char* path) {
    FILE* f = nullptr;
    if (fopen_s(&f, path, "rb") || !f) { CHECK(false, "cannot open %s", path); return; }
    std::string s;
    { char buf[65536]; size_t k; while ((k = fread(buf, 1, sizeof(buf), f)) > 0) s.append(buf, k); }
    fclose(f);
    const std::string kSet = "\n    ltg_install_set((uint8_t*)eng, ", kWrap = "\n    ltg_install_wrappers((uint8_t*)eng);";
    const size_t pInit = s.find("static DWORD WINAPI init_thread(LPVOID) {");
    const size_t pEnd = pInit == std::string::npos ? std::string::npos : s.find("\nBOOL APIENTRY DllMain(", pInit);
    CHECK(pInit != std::string::npos && pEnd != std::string::npos, "source: init_thread not found");
    if (pInit == std::string::npos || pEnd == std::string::npos) return;
    const std::string body = s.substr(pInit, pEnd - pInit);
    const size_t pEng = body.find("g_engBase = (uintptr_t)eng;");
    const size_t pSet = body.find(kSet), pWrap = body.find(kWrap);
    const size_t pWait = pEng == std::string::npos ? std::string::npos : body.find("Sleep(", pEng);
    CHECK(count_of(s, "ltg_install_set(") == 1 && count_of(body, kSet) == 1, "source: step 1 (ltg_install_set) must be called once, "
          "at init_thread's top level (%zu calls in the file)", count_of(s, "ltg_install_set("));
    CHECK(count_of(s, "ltg_install_wrappers(") == 1 && count_of(body, kWrap) == 1, "source: step 2 (ltg_install_wrappers) must be called once");
    CHECK(count_of(s, "ltg_install(") == 0, "source: the old one-step ltg_install is still called");
    CHECK(pEng != std::string::npos && pWait != std::string::npos && pSet != std::string::npos && pEng < pSet && pSet < pWait,
          "source: step 1 must come after the engine checks (g_engBase) and before init_thread's first wait (engine %zu, step 1 %zu, "
          "wait %zu)", pEng, pSet, pWait);
    CHECK(pWrap != std::string::npos && pWait != std::string::npos && pWrap > pWait, "source: step 2 comes after the wait");
    CHECK(s.find("#include \"lt_guard.h\"") < pInit, "source: lt_guard.h is included before init_thread");
    printf("source: %s checked (step 1 before the first wait, step 2 after it)\n", path);
}

int main(int argc, char** argv) {
    g_noAccess = (uint8_t*)VirtualAlloc(nullptr, 4096, MEM_RESERVE | MEM_COMMIT, PAGE_NOACCESS);
    if (!g_noAccess) { printf("no-access page: VirtualAlloc failed\n"); return 1; }
    test_cases();
    test_progress();
    test_model();
    test_set();
    test_broken();
    test_all_tracked();
    test_gap();
    test_install();
    test_threads();
    CHECK(g_progressFaults == 0, "the think-progress decision read the caller's name / obj %d time(s) (no-access page)", g_progressFaults);
    if (argc > 1) test_file(argv[1]); else printf("file: no engine path given, byte checks skipped\n");
    if (argc > 2) test_source(argv[2]); else printf("source: no stonehearth_expanded.cpp path given, install placement not checked\n");
    bench();
    printf("%d checks, %d failures\n", g_checks, g_fail);
    printf(g_fail ? "RESULT: FAIL\n" : "RESULT: PASS\n");
    return g_fail ? 1 : 0;
}

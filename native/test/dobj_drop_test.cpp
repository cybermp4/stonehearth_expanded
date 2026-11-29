// Offline test for dobj_drop_last (native\hook\dobj_drop.h): the DataObject cache drop waits for the last streaming
// client, so several clients share one encode again; every client still gets exactly what stock sends.
// The test builds fake engine memory: a Simulation block with the client vector at +0x12F0..0x12F8 (shared_ptr pairs)
// and RemoteClient blocks (streamer pointer at +0xC0, session state at +0x60). It then runs the engine's send loop
// around the REAL header functions, as the hook does: per client last_streaming() + the SendState, per DataStore save
// drop_now().
// Model of the engine (docs\net_stream.md, docs\re_base_memory.md):
//  - a modify sets the object's dirty flag and puts it into the changed set of every client that has a streamer;
//  - SendClientUpdates visits the clients in vector order;
//  - a client is sent to only if it has a streamer and its session state is 1, and (flow control) it is not paused;
//    one paused keeps its changed set;
//  - SaveValue mode 2: if dirty, encode the current version into the cache and clear dirty; the client receives the
//    cache; a drop empties the cache and sets dirty.
// Policies, each run on the same random stream:
//  - STOCK: no drop.
//  - EACH: dobj_cache_drop=2 alone, a drop after every save.
//  - LAST: with dobj_drop_last.
// Checks:
//  (a) every value a client receives is the object's current version, under every policy (exactness);
//  (b) LAST never encodes more than EACH, and with every client streaming and none paused LAST encodes exactly as
//      often as STOCK (one encode per change for all clients);
//  (c) with no client paused, LAST holds no cache after the iteration (the memory fix stays: as EACH);
//  (d) LAST never holds more caches than STOCK;
//  (e) with one client, LAST behaves exactly as EACH (single player unchanged).
// Configurations: 1 / 2 / 3 clients; a joining client (a streamer, session not 1) or one without a streamer, at the end
// and in the middle; random flow-control pauses; a send from outside the loop (an unknown client: drop at once).
// Exit code 0 = every check passed. Mutants (build_dobj_drop_test.cmd makes them from the real header text) must
// exit 1.
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <vector>
#include <set>
#include <string>
#include "dobj_drop.h"

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { if (g_fail < 12) { printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } g_fail++; } } while (0)

struct Rng { uint64_t s; explicit Rng(uint64_t x) : s(x * 2654435761ull + 1) {} uint32_t next() { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return (uint32_t)s; }
             int in(int a, int b) { return a + (int)(next() % (uint32_t)(b - a + 1)); } };

enum Policy { STOCK, EACH, LAST };
struct ClientCfg { bool streamer; int session; };

struct Result { long long encodes = 0, maxHeld = 0, heldAfterQuietIters = 0, received = 0; std::vector<std::string> log; };

static Result run(Policy pol, const std::vector<ClientCfg>& cfg, uint64_t seed, int iters, int nobj, int pausePct, bool outsideSends) {
    Result R;
    // fake engine memory
    std::vector<std::vector<uint8_t>> clients(cfg.size(), std::vector<uint8_t>(0x100, 0));
    static uint64_t fakeStreamer = 0x1234;
    for (size_t i = 0; i < cfg.size(); i++) {
        *(uint64_t*)(clients[i].data() + dobjdrop::kClientStreamer) = cfg[i].streamer ? (uint64_t)&fakeStreamer : 0;
        *(int32_t*)(clients[i].data() + dobjdrop::kClientSession) = cfg[i].session;
    }
    std::vector<uint64_t> vec;   // shared_ptr<RemoteClient> pairs: raw, control block
    for (auto& c : clients) { vec.push_back((uint64_t)c.data()); vec.push_back(0xC0FFEE); }
    std::vector<uint8_t> sim(0x1400, 0);
    *(uint64_t*)(sim.data() + dobjdrop::kSimClientsBegin) = (uint64_t)vec.data();
    *(uint64_t*)(sim.data() + dobjdrop::kSimClientsEnd) = (uint64_t)(vec.data() + vec.size());
    // objects
    std::vector<int> version(nobj, 0), cache(nobj, -1);
    std::vector<char> dirty(nobj, 1);
    std::vector<std::set<int>> changed(cfg.size());
    dobjdrop::SendState st;
    Rng rng(seed);
    auto save = [&](int o, std::vector<int>& got) {       // SaveValue mode 2 + hk_dobj_save's drop decision
        if (dirty[o]) { cache[o] = version[o]; dirty[o] = 0; R.encodes++; }
        got.push_back(cache[o]);
        if (dobjdrop::drop_now(pol != STOCK, pol == LAST, st)) { cache[o] = -1; dirty[o] = 1; }
    };
    for (int it = 0; it < iters; it++) {
        // the tick: random modifies
        int nmod = rng.in(0, nobj);
        for (int k = 0; k < nmod; k++) {
            int o = rng.in(0, nobj - 1);
            version[o]++; dirty[o] = 1;
            for (size_t c = 0; c < cfg.size(); c++) if (cfg[c].streamer) changed[c].insert(o);
        }
        bool anyPaused = false;
        std::vector<char> paused(cfg.size(), 0);
        for (size_t c = 0; c < cfg.size(); c++) { paused[c] = rng.in(1, 100) <= pausePct; anyPaused |= paused[c] != 0; }
        // SendClientUpdates: hk_send_client around each per-client send
        for (size_t c = 0; c < cfg.size(); c++) {
            uint64_t raw = vec[2 * c];
            const dobjdrop::SendScope scope(st, dobjdrop::last_streaming((uint64_t)sim.data(), raw));   // as hk_send_client
            if (!paused[c] && dobjdrop::is_streaming(raw)) {
                std::vector<int> got;
                std::vector<int> order(changed[c].begin(), changed[c].end());
                for (int o : order) save(o, got);
                for (size_t k = 0; k < order.size(); k++) {
                    CHECK(got[k] == version[order[k]], "policy %d seed %llu iter %d client %zu object %d: got %d, current %d",
                          (int)pol, (unsigned long long)seed, it, c, order[k], got[k], version[order[k]]);
                    R.log.push_back(std::to_string(it) + ":" + std::to_string(c) + ":" + std::to_string(order[k]) + "=" + std::to_string(got[k]));
                }
                R.received += (long long)order.size();
                changed[c].clear();
            }
        }
        CHECK(st.depth == 0 && st.last, "policy %d seed %llu iter %d: the send state is restored after the loop", (int)pol, (unsigned long long)seed, it);
        // a save from outside the client loop (not a client of the vector): drops at once under LAST too
        if (outsideSends && nobj > 0 && rng.in(1, 4) == 1) {
            int o = rng.in(0, nobj - 1);
            static uint8_t stranger[0x100];
            *(uint64_t*)(stranger + dobjdrop::kClientStreamer) = (uint64_t)&fakeStreamer;
            *(int32_t*)(stranger + dobjdrop::kClientSession) = 1;
            const dobjdrop::SendScope scope(st, dobjdrop::last_streaming((uint64_t)sim.data(), (uint64_t)stranger));
            std::vector<int> got;
            save(o, got);
            CHECK(got[0] == version[o], "outside send: got %d, current %d", got[0], version[o]);
            if (pol == LAST) CHECK(cache[o] == -1, "outside send: the cache is dropped at once");
        }
        long long held = 0;
        for (int o = 0; o < nobj; o++) held += cache[o] != -1;
        if (held > R.maxHeld) R.maxHeld = held;
        if (!anyPaused) R.heldAfterQuietIters += held;
    }
    return R;
}

// The engine throws through a client's send (a C++ exception, caught somewhere above SendClientUpdates): the scope
// must put the send state back, or the hook would keep every cache for the rest of the game. Two streaming clients;
// in the first iteration client 0's send throws after its first save; then 30 quiet iterations that change every
// object: at the end the state is "outside any send" and no cache is held.
static void throw_scenario() {
    static uint64_t fakeStreamer = 0x1234;
    std::vector<std::vector<uint8_t>> clients(2, std::vector<uint8_t>(0x100, 0));
    std::vector<uint64_t> vec;
    for (auto& c : clients) {
        *(uint64_t*)(c.data() + dobjdrop::kClientStreamer) = (uint64_t)&fakeStreamer;
        *(int32_t*)(c.data() + dobjdrop::kClientSession) = 1;
        vec.push_back((uint64_t)c.data()); vec.push_back(0xC0FFEE);
    }
    std::vector<uint8_t> sim(0x1400, 0);
    *(uint64_t*)(sim.data() + dobjdrop::kSimClientsBegin) = (uint64_t)vec.data();
    *(uint64_t*)(sim.data() + dobjdrop::kSimClientsEnd) = (uint64_t)(vec.data() + vec.size());
    const int nobj = 10;
    std::vector<int> version(nobj, 0), cache(nobj, -1);
    std::vector<char> dirty(nobj, 1);
    dobjdrop::SendState st;
    struct EngineThrow {};
    int thrown = 0;
    for (int it = 0; it < 31; it++) {
        for (int o = 0; o < nobj; o++) { version[o]++; dirty[o] = 1; }
        try {
            for (size_t c = 0; c < 2; c++) {
                const dobjdrop::SendScope scope(st, dobjdrop::last_streaming((uint64_t)sim.data(), vec[2 * c]));
                for (int o = 0; o < nobj; o++) {
                    if (dirty[o]) { cache[o] = version[o]; dirty[o] = 0; }
                    CHECK(cache[o] == version[o], "throw scenario iter %d: client %zu got an old value", it, c);
                    if (dobjdrop::drop_now(true, true, st)) { cache[o] = -1; dirty[o] = 1; }
                    if (it == 0 && c == 0 && o == 0) { thrown++; throw EngineThrow(); }
                }
            }
        } catch (const EngineThrow&) {}
        CHECK(st.depth == 0 && st.last, "throw scenario iter %d: the send state is restored (depth %d, last %d)", it, st.depth, (int)st.last);
    }
    int held = 0;
    for (int o = 0; o < nobj; o++) held += cache[o] != -1;
    CHECK(thrown == 1, "throw scenario: the send threw once");
    CHECK(held == 0, "throw scenario: %d caches still held after the throw (drops stopped)", held);
}

int main() {
    throw_scenario();
    struct Conf { const char* name; std::vector<ClientCfg> c; };
    const ClientCfg S{ true, 1 }, JOIN{ true, 0 }, NOSTR{ false, 1 };
    std::vector<Conf> confs = {
        { "1 client (single player)", { S } },
        { "2 clients", { S, S } },
        { "3 clients", { S, S, S } },
        { "2 streaming + a joining one at the end", { S, S, JOIN } },
        { "2 streaming + one without a streamer at the end", { S, S, NOSTR } },
        { "a joining one in the middle", { S, JOIN, S } },
        { "3 streaming + a joining first", { JOIN, S, S, S } },
    };
    long long encStock = 0, encEach = 0, encLast = 0;
    for (auto& cf : confs) {
        int nstream = 0;
        for (auto& c : cf.c) nstream += c.streamer && c.session == 1;
        for (int pausePct : { 0, 15 }) {
            for (uint64_t seed = 1; seed <= 60; seed++) {
                const int iters = 120, nobj = 12;
                const bool outside = seed % 3 == 0;
                Result a = run(STOCK, cf.c, seed, iters, nobj, pausePct, outside);
                Result b = run(EACH, cf.c, seed, iters, nobj, pausePct, outside);
                Result l = run(LAST, cf.c, seed, iters, nobj, pausePct, outside);
                encStock += a.encodes; encEach += b.encodes; encLast += l.encodes;
                CHECK(a.log == l.log && b.log == l.log, "%s seed %llu: a client got different values or order", cf.name, (unsigned long long)seed);
                CHECK(l.encodes <= b.encodes, "%s seed %llu pause %d: LAST encodes %lld > EACH %lld", cf.name, (unsigned long long)seed, pausePct, l.encodes, b.encodes);
                if (pausePct == 0 && !outside)
                    CHECK(l.encodes == a.encodes, "%s seed %llu: LAST encodes %lld, STOCK %lld (one encode per change)", cf.name, (unsigned long long)seed, l.encodes, a.encodes);
                if (pausePct == 0)
                    CHECK(l.heldAfterQuietIters == 0, "%s seed %llu: LAST holds %lld caches after iterations (memory fix lost)", cf.name, (unsigned long long)seed, l.heldAfterQuietIters);
                CHECK(l.maxHeld <= a.maxHeld, "%s seed %llu pause %d: LAST holds up to %lld caches, STOCK %lld", cf.name, (unsigned long long)seed, pausePct, l.maxHeld, a.maxHeld);
                if (nstream == 1) CHECK(l.encodes == b.encodes && l.maxHeld == b.maxHeld, "%s seed %llu: one streaming client: LAST differs from EACH", cf.name, (unsigned long long)seed);
                if (nstream >= 2 && pausePct == 0 && !outside && a.encodes > 0)
                    CHECK(b.encodes > a.encodes, "%s seed %llu: EACH should re-encode per client (%lld vs %lld)", cf.name, (unsigned long long)seed, b.encodes, a.encodes);
            }
        }
    }
    printf("encodes over all runs: STOCK %lld, EACH %lld, LAST %lld\n", encStock, encEach, encLast);
    printf("%s: %d checks, %d failures\n", g_fail ? "FAIL" : "PASS", g_checks, g_fail);
    return g_fail ? 1 : 0;
}

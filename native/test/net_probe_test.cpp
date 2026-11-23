// Offline test for the engine-free core of net_probe (native\hook\net_probe_core.h): the per-update batching of the
// host's frames (a BeginUpdate closes the previous update; each frame = 4-byte little-endian length + bytes, as in the
// SendQueue buffer), the frame-type slots, the capture window and the FNV-1a hash (reference vectors).
// Exit code 0 = every check passed.
#include <cstdio>
#include <cstring>
#include <string>
#include "net_probe_core.h"

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

static std::vector<uint8_t> frame(const char* s) {
    const uint32_t n = (uint32_t)strlen(s);
    std::vector<uint8_t> v = { (uint8_t)n, (uint8_t)(n >> 8), (uint8_t)(n >> 16), (uint8_t)(n >> 24) };
    v.insert(v.end(), s, s + n);
    return v;
}
static std::vector<uint8_t> cat(std::initializer_list<std::vector<uint8_t>> parts) {
    std::vector<uint8_t> r; for (auto& p : parts) r.insert(r.end(), p.begin(), p.end()); return r;
}

int main() {
    // FNV-1a 64 reference values
    CHECK(netpc::fnv1a((const uint8_t*)"", 0) == 0xcbf29ce484222325ull, "fnv1a('') = the offset basis");
    CHECK(netpc::fnv1a((const uint8_t*)"a", 1) == 0xaf63dc4c8601ec8cull, "fnv1a('a')");
    CHECK(netpc::fnv1a((const uint8_t*)"foobar", 6) == 0x85944171f73967e8ull, "fnv1a('foobar')");

    // batching: Begin(1) .. End(9) + replies, next Begin closes it
    netpc::Batcher b;
    std::vector<uint8_t> done;
    struct F { int type; const char* bytes; };
    const F upd1[] = { { 1, "B1" }, { 2, "T1" }, { 4, "obj-a" }, { 4, "obj-b" }, { 9, "E1" }, { 0, "reply" } };
    for (auto& f : upd1) CHECK(!b.add(f.type, (const uint8_t*)f.bytes, (uint32_t)strlen(f.bytes), done), "no batch before the next Begin (%s)", f.bytes);
    CHECK(b.add(1, (const uint8_t*)"B2", 2, done), "the next Begin closes the batch");
    CHECK(done == cat({ frame("B1"), frame("T1"), frame("obj-a"), frame("obj-b"), frame("E1"), frame("reply") }), "batch 1 bytes = frames with lengths, in order");
    CHECK(b.cur == frame("B2"), "the new batch starts with its Begin");
    done.clear();
    CHECK(!b.add(9, (const uint8_t*)"", 0, done), "an empty frame");
    CHECK(b.cur == cat({ frame("B2"), frame("") }), "an empty frame is a length of 0");
    // a Begin into an empty batcher does not produce an empty batch
    netpc::Batcher e;
    CHECK(!e.add(1, (const uint8_t*)"B", 1, done) && done.empty(), "first Begin: no batch");
    // a large frame: length bytes
    std::string big(70000, 'x');
    netpc::Batcher g;
    g.add(4, (const uint8_t*)big.data(), (uint32_t)big.size(), done);
    CHECK(g.cur.size() == big.size() + 4 && g.cur[0] == (70000 & 0xFF) && g.cur[1] == ((70000 >> 8) & 0xFF) && g.cur[2] == 1 && g.cur[3] == 0, "70000-byte frame length");

    // type slots
    CHECK(netpc::type_slot(1) == 1 && netpc::type_slot(9) == 9 && netpc::type_slot(15) == 15, "known slots");
    CHECK(netpc::type_slot(0) == 0 && netpc::type_slot(-1) == 0 && netpc::type_slot(16) == 0 && netpc::type_slot(1000) == 0, "other slot");

    // capture window
    netpc::Window w; w.start_s = 300; w.length_s = 60;
    CHECK(!w.in(299.9) && w.in(300) && w.in(359.9) && !w.in(360) && w.over(360) && !w.over(359), "window [300, 360)");
    netpc::Window off; off.start_s = 0; off.length_s = 0;
    CHECK(!off.in(0) && !off.in(10), "length 0: no capture");

    printf("%s: %d checks, %d failures\n", g_fail ? "FAIL" : "PASS", g_checks, g_fail);
    return g_fail ? 1 : 0;
}

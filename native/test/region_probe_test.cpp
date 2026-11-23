// Offline test for the engine-free core of region_probe (native\hook\region_probe.h, rgpc): reading a Boxed<Region3i>'s
// cube bytes (vector begin / end at boxed+0x28 / +0x30) and telling an equal region from a changed one.
// Fake engine memory: a Boxed block whose vector points at an array of Cube<int,3> (min x y z, max x y z, tag).
// Exit code 0 = every check passed.
#define REGION_PROBE_CORE_ONLY
#include <cstdio>
#include <cstring>
#include <vector>
#include "region_probe.h"

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

struct Cube { int32_t min[3], max[3], tag; };
static_assert(sizeof(Cube) == 28, "Cube<int,3>");
struct FakeBoxed { uint8_t raw[0x40]; };
static void point(FakeBoxed& b, const void* begin, const void* end) {
    memset(b.raw, 0, sizeof(b.raw));
    *(uint64_t*)(b.raw + rgpc::kCubesBegin) = (uint64_t)begin;
    *(uint64_t*)(b.raw + rgpc::kCubesEnd) = (uint64_t)end;
}

int main() {
    std::vector<Cube> cubes = { { {0, 0, 0}, {4, 1, 4}, 0 }, { {4, 0, 0}, {8, 1, 2}, 7 } };
    FakeBoxed b;
    point(b, cubes.data(), cubes.data() + cubes.size());
    const rgpc::Snap s0 = rgpc::snap(b.raw);
    CHECK(s0.ok && s0.n == 56, "two cubes read (%zu bytes)", s0.n);
    // the same content (a modify that wrote the same region): equal
    std::vector<Cube> same = cubes;
    point(b, same.data(), same.data() + same.size());
    CHECK(rgpc::equal(s0, rgpc::snap(b.raw)), "same cubes, new storage: equal");
    // one coordinate changed: not equal
    same[1].max[2] = 3;
    CHECK(!rgpc::equal(s0, rgpc::snap(b.raw)), "a changed coordinate: not equal");
    same[1].max[2] = 2; same[0].tag = 1;
    CHECK(!rgpc::equal(s0, rgpc::snap(b.raw)), "a changed tag: not equal");
    same[0].tag = 0;
    CHECK(rgpc::equal(s0, rgpc::snap(b.raw)), "changed back: equal");
    // one more cube: not equal; the same cubes in another order (the wire bytes differ too): not equal
    std::vector<Cube> more = cubes; more.push_back({ {9, 9, 9}, {10, 10, 10}, 0 });
    point(b, more.data(), more.data() + more.size());
    CHECK(!rgpc::equal(s0, rgpc::snap(b.raw)), "an added cube: not equal");
    std::vector<Cube> swapped = { cubes[1], cubes[0] };
    point(b, swapped.data(), swapped.data() + swapped.size());
    CHECK(!rgpc::equal(s0, rgpc::snap(b.raw)), "another cube order: not equal (as the bytes sent)");
    // empty regions: equal to each other, not to a non-empty one
    point(b, nullptr, nullptr);
    const rgpc::Snap e0 = rgpc::snap(b.raw);
    CHECK(e0.ok && e0.n == 0, "empty region read");
    CHECK(rgpc::equal(e0, rgpc::snap(b.raw)) && !rgpc::equal(e0, s0), "empty = empty, empty != two cubes");
    // not a vector: not ok, never equal
    point(b, cubes.data() + 2, cubes.data());
    CHECK(!rgpc::snap(b.raw).ok && !rgpc::equal(rgpc::snap(b.raw), rgpc::snap(b.raw)), "end before begin: unreadable, not equal");
    point(b, nullptr, cubes.data());
    CHECK(!rgpc::snap(b.raw).ok, "null begin with an end: unreadable");
    // the hash: FNV-1a 64 of the bytes, xor the length
    const uint8_t a = 'a';
    CHECK(rgpc::hash_bytes(&a, 1) == (0xaf63dc4c8601ec8cull ^ 1ull), "hash of 'a'");
    printf("%s: %d checks, %d failures\n", g_fail ? "FAIL" : "PASS", g_checks, g_fail);
    return g_fail ? 1 : 0;
}

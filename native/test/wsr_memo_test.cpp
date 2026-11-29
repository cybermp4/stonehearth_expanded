// Offline test for wsr_memo_core.h (wsr_memo: memo in front of 0x696C70, entity region -> world space).
// A fake engine with the real Region<double,3> layout drives wsr_call with a reference "0x696C70" that, like the real one,
// is a pure function of (input region, world transform, model origin). Random ops between calls:
//   edit a region in place (same pointer; the churn bumped or NOT bumped), move / rotate an entity, move / rotate its
//   parent (the child's world transform changes, its own fields do not), re-parent, change the model origin, drop / add
//   the mob, free an entity and reuse its address for another one, call with another region of the same entity.
// Checks after every call: mode 1 result == reference (header, cubes field-wise, read-only flag), mode 2 result ==
// reference and 0 mismatches, every shared_ptr use count back at its baseline, the slot accounting consistent.
// Cube padding (+0x34..0x37) is garbage in rotated answers and in inputs, as in the engine; mode 2 must see padding-only
// differences (counted apart, not as mismatches) - the byte-wise compare of 76c25be..4c36849 failed on exactly those.
// Build: cl /O2 /EHsc /std:c++17 wsr_memo_test.cpp /I ..\hook   Run: wsr_memo_test.exe [ops] [seed]
#define _USE_MATH_DEFINES
#include <stdio.h>
#include <stddef.h>
#include <stdlib.h>
#include <math.h>
#include <vector>
#include "wsr_memo_core.h"

static uint32_t g_rng = 12345;
static uint32_t rnd(uint32_t n) { g_rng = g_rng * 1103515245u + 12345u; return (g_rng >> 8) % n; }

// ---- fake Region<double,3> (0x30 bytes) -------------------------------------------------------------------------------
struct Cube { double mn[3], mx[3]; uint32_t tag; uint32_t pad; };   // like the engine's: an int tag, then 4 padding bytes
static_assert(sizeof(Cube) == 0x38 && offsetof(Cube, tag) == 0x30, "cube");
// The engine's rotate helpers build each answer cube in a stack buffer and never write its padding, so a rotated answer
// carries stack garbage there (different on every call); the fakes model that with a separate generator.
static uint32_t g_garb = 0xC0FFEE;
static uint32_t garbage() { g_garb ^= g_garb << 13; g_garb ^= g_garb >> 17; g_garb ^= g_garb << 5; return g_garb; }
struct Region { uint32_t churn, tag; Cube* b; Cube* e; Cube* c; uint64_t pad; uint8_t flag; uint8_t pad2[7]; };
static_assert(sizeof(Region) == 0x30 && offsetof(Region, b) == 8 && offsetof(Region, flag) == 0x28, "region");
static void* f_regcopy(void* out, const void* src) {      // copy constructor: exact capacity, flag 0
    Region* o = (Region*)out; const Region* s = (const Region*)src;
    o->churn = s->churn; o->tag = s->tag;
    size_t n = (size_t)(s->e - s->b);
    o->b = n ? (Cube*)malloc(n * sizeof(Cube)) : nullptr; o->e = o->b + n; o->c = o->e;
    if (n) memcpy(o->b, s->b, n * sizeof(Cube));
    o->flag = 0;
    return out;
}
static void* f_regassign(void* dst, const void* src) {    // operator=: reuses capacity, copies the flag
    Region* d = (Region*)dst; const Region* s = (const Region*)src;
    d->churn = s->churn; d->tag = s->tag;
    size_t n = (size_t)(s->e - s->b);
    if ((size_t)(d->c - d->b) < n) { free(d->b); d->b = (Cube*)malloc(n * sizeof(Cube)); d->c = d->b + n; }
    if (n) memcpy(d->b, s->b, n * sizeof(Cube));
    d->e = d->b + n;
    d->flag = s->flag;
    return dst;
}
static void region_free(Region& r) { free(r.b); r.b = r.e = r.c = nullptr; }
static bool region_same(const Region& a, const Region& b) {   // field-wise: the padding is not part of the answer
    if (a.churn != b.churn || a.tag != b.tag || a.flag != b.flag || (a.e - a.b) != (b.e - b.b)) return false;
    for (ptrdiff_t i = 0; i < a.e - a.b; i++)
        if (memcmp(a.b[i].mn, b.b[i].mn, sizeof(a.b[i].mn)) || memcmp(a.b[i].mx, b.b[i].mx, sizeof(a.b[i].mx)) || a.b[i].tag != b.b[i].tag) return false;
    return true;
}

// ---- fake shared_ptr control blocks and entities / mobs ----------------------------------------------------------------
struct Ctrl { int uses, weaks; };                         // shared_ptr uses (+8) and weak refs (+0xC), kept apart
static void f_release(uint64_t ctrl) { if (ctrl) ((Ctrl*)ctrl)->uses--; }
static void f_wrelease(uint64_t ctrl) { if (ctrl) ((Ctrl*)ctrl)->weaks--; }
struct Entity;
struct Mob {                                               // only the offsets the memo and the fakes read
    uint8_t raw[0x260];
    Entity* parent;                                        // (the real one: weak_ptr at +0x190)
    double* origin() { return (double*)(raw + WSR_MOB_ORIGIN); }
    double* pos() { return (double*)(raw + 0x1F8); }
    double& yaw() { return *(double*)(raw + 0x210); }      // the fake orientation: one angle in the quaternion slot
};
struct Entity { Mob* mob; Ctrl mobCtrl, entCtrl; };
static void* f_getmob(void* entity, uint64_t* sp) {
    Entity* e = (Entity*)entity;
    sp[0] = (uint64_t)e->mob; sp[1] = e->mob ? (uint64_t)&e->mobCtrl : 0;
    if (e->mob) e->mobCtrl.uses++;
    return sp;
}
// world transform: position (3 doubles at +0) and "quaternion" (here yaw at +0x18, the rest 0) composed up the chain
static void* f_worldxf(void* mobp, uint8_t* xf, uint64_t* parentSp) {
    Mob* m = (Mob*)mobp;
    double p[3] = { m->pos()[0], m->pos()[1], m->pos()[2] }, yaw = m->yaw();
    for (Entity* a = m->parent; a && a->mob; a = a->mob->parent) {
        const double c = cos(a->mob->yaw()), s = sin(a->mob->yaw());
        const double x = p[0] * c - p[2] * s, z = p[0] * s + p[2] * c;
        p[0] = x + a->mob->pos()[0]; p[1] += a->mob->pos()[1]; p[2] = z + a->mob->pos()[2];
        yaw += a->mob->yaw();
    }
    memset(xf, 0, 0x50);
    memcpy(xf, p, 24); memcpy(xf + 0x18, &yaw, 8);
    // like 0xACAC50: the parent comes back as a WEAK reference (its weak count goes up, its use count does not)
    Entity* par = m->parent;
    parentSp[0] = (uint64_t)par; parentSp[1] = par ? (uint64_t)&par->entCtrl : 0;
    if (par) par->entCtrl.weaks++;
    return xf;
}
// the reference 0x696C70: out = in rotated by the yaw rounded to 90 degrees, translated by floor(position) minus the
// rotated origin; no mob = copy; releases the entity shared_ptr it got by value
static uint64_t f_orig(uint64_t out, uint64_t in, uint64_t spp, uint64_t) {
    Entity* e = *(Entity**)spp; Ctrl* ec = *(Ctrl**)(spp + 8);
    const Region* r = (const Region*)in;
    if (!e->mob) { f_regcopy((void*)out, r); if (ec) ec->uses--; return out; }
    uint8_t xf[0x50]; uint64_t ps[2];
    f_worldxf(e->mob, xf, ps);
    f_wrelease(ps[1]);                                     // 0x696C70 drops the parent weak_ptr (+0xC only)
    double p[3], yaw; memcpy(p, xf, 24); memcpy(&yaw, xf + 0x18, 8);
    int q = ((int)floor(yaw / (M_PI / 2) + 0.5) % 4 + 4) % 4;
    const double* o = e->mob->origin();
    double ox = o[0], oz = o[2];
    for (int i = 0; i < q; i++) { double t = ox; ox = -oz; oz = t; }
    const double off[3] = { floor(p[0]) - floor(ox - 0.5), floor(p[1]) - floor(o[1]), floor(p[2]) - floor(oz - 0.5) };
    f_regcopy((void*)out, r);
    Region* ro = (Region*)out;
    for (Cube* c = ro->b; c != ro->e; c++) {
        for (int i = 0; i < q; i++) {
            double a0 = c->mn[0], a2 = c->mn[2], b0 = c->mx[0], b2 = c->mx[2];
            c->mn[0] = -b2; c->mx[0] = -a2; c->mn[2] = a0; c->mx[2] = b0;
        }
        if (q) c->pad = garbage();                         // rotated: a fresh cube, its padding never written (engine 0x698620)
        for (int k = 0; k < 3; k++) { c->mn[k] += off[k]; c->mx[k] += off[k]; }
    }
    if (ec) ec->uses--;
    return out;
}

// ---- the world ---------------------------------------------------------------------------------------------------------
static const int NE = 48, NR = 3;
static Entity* g_ent[NE];
static Region g_reg[NE][NR];                               // each entity owns NR regions (stable pointers, edited in place)
static void random_region(Region& r) {
    region_free(r);
    const int n = 1 + (int)rnd(rnd(8) == 0 ? 70 : 6);       // sometimes over WSR_MAXCUBES
    r.b = (Cube*)malloc(n * sizeof(Cube)); r.e = r.b + n; r.c = r.e;
    for (int i = 0; i < n; i++) {
        for (int k = 0; k < 3; k++) { r.b[i].mn[k] = (double)(int)rnd(20) - 10; r.b[i].mx[k] = r.b[i].mn[k] + 1 + rnd(3); }
        r.b[i].tag = rnd(3); r.b[i].pad = garbage();
    }
    r.churn = rnd(1000); r.tag = rnd(4); r.flag = (uint8_t)rnd(2);
}
static Entity* new_entity() {
    Entity* e = (Entity*)calloc(1, sizeof(Entity));
    e->mob = (Mob*)calloc(1, sizeof(Mob));
    for (int k = 0; k < 3; k++) e->mob->pos()[k] = (double)(int)rnd(100) + rnd(4) * 0.25;
    e->mob->yaw() = rnd(4) * (M_PI / 2) + (rnd(5) == 0 ? 0.3 : 0.0);
    if (rnd(3) == 0) e->mob->origin()[0] = 0.5, e->mob->origin()[2] = 0.5;
    return e;
}
static void mutate() {
    Entity* e = g_ent[rnd(NE)];
    switch (rnd(10)) {
    case 0: { Region& r = g_reg[rnd(NE)][rnd(NR)]; if (r.e != r.b) { r.b[rnd((uint32_t)(r.e - r.b))].mx[1] += 1; if (rnd(2)) r.churn++; } break; }   // in place, churn maybe unchanged
    case 1: if (e->mob) e->mob->pos()[rnd(3)] += rnd(2) ? 1.0 : 0.25; break;
    case 2: if (e->mob) e->mob->yaw() += M_PI / 2; break;
    case 3: if (e->mob && e->mob->parent && e->mob->parent->mob) e->mob->parent->mob->pos()[0] += 1; break;   // parent moves
    case 4: if (e->mob) {                                   // re-parent (never into a cycle: the engine's tree has none)
        Entity* p = rnd(2) ? g_ent[rnd(NE)] : nullptr;
        for (Entity* a = p; a; a = a->mob ? a->mob->parent : nullptr) if (a == e) { p = nullptr; break; }
        e->mob->parent = p;
        } break;
    case 5: if (e->mob) e->mob->origin()[rnd(3)] = rnd(2) * 0.5; break;
    case 6: if (e->mob) { e->mob = nullptr; } else { e->mob = (Mob*)calloc(1, sizeof(Mob)); } break;   // (leaks the mob: test only)
    case 7: {                                               // free + reuse the address: same pointer, another entity
        const int i = (int)rnd(NE); Entity* old = g_ent[i];
        for (int j = 0; j < NE; j++) if (g_ent[j]->mob && g_ent[j]->mob->parent == old) g_ent[j]->mob->parent = nullptr;
        Entity* fresh = new_entity(); *old = *fresh; free(fresh);
        for (int k = 0; k < NR; k++) random_region(g_reg[i][k]);
        break; }
    case 8: random_region(g_reg[rnd(NE)][rnd(NR)]); break;
    case 9: { Region& r = g_reg[rnd(NE)][rnd(NR)]; if (r.e != r.b) r.b[rnd((uint32_t)(r.e - r.b))].pad = garbage(); break; }   // padding only: same answer
    default: break;
    }
}

int main(int argc, char** argv) {
    const int ops = argc > 1 ? atoi(argv[1]) : 400000;
    g_rng = argc > 2 ? (uint32_t)atoi(argv[2]) : 12345;
    // "oldbug": the parent weak_ptr released as a shared_ptr (the bug of 76c25be that crashed the game) - must FAIL
    const bool oldbug = argc > 3 && !strcmp(argv[3], "oldbug");
    const WsrApi api = { f_getmob, f_worldxf, f_regcopy, f_regassign, f_release, f_orig, oldbug ? f_release : f_wrelease };
    for (int mode = 1; mode <= 2; mode++) {
        for (int i = 0; i < NE; i++) { g_ent[i] = new_entity(); for (int k = 0; k < NR; k++) random_region(g_reg[i][k]); }
        WsrSlot* slots = (WsrSlot*)calloc(WSR_SLOTS, sizeof(WsrSlot));
        WsrStats st; memset(&st, 0, sizeof(st));
        uint64_t calls = 0;
        for (int op = 0; op < ops; op++) {
            if (rnd(4) == 0) mutate();
            const int i = (int)rnd(NE), k = (int)rnd(NR);
            Entity* e = g_ent[i];
            auto counts = [](int& u, int& w) {            // every entity's and mob's control block (parents included)
                u = w = 0;
                for (int j = 0; j < NE; j++) { u += g_ent[j]->entCtrl.uses + g_ent[j]->mobCtrl.uses; w += g_ent[j]->entCtrl.weaks + g_ent[j]->mobCtrl.weaks; }
            };
            int uses0, weaks0; counts(uses0, weaks0);
            uint64_t sp[2] = { (uint64_t)e, (uint64_t)&e->entCtrl };
            e->entCtrl.uses++;                             // the caller's by-value copy, released by the callee
            Region got, want; memset(&got, 0xCD, sizeof(got)); memset(&want, 0xCD, sizeof(want));
            uint64_t sp2[2] = { (uint64_t)e, (uint64_t)&e->entCtrl };
            const uint64_t r = wsr_call(api, slots, st, mode, (uint64_t)&got, (uint64_t)&g_reg[i][k], (uint64_t)sp);
            e->entCtrl.uses++;
            f_orig((uint64_t)&want, (uint64_t)&g_reg[i][k], (uint64_t)sp2, 0);
            calls++;
            if (r != (uint64_t)&got) { printf("FAIL op %d: return value\n", op); return 1; }
            if (!region_same(got, want)) {
                printf("FAIL mode %d op %d: entity %d region %d: memo %u cubes churn %u / reference %u cubes churn %u\n", mode, op, i, k,
                       (unsigned)(got.e - got.b), got.churn, (unsigned)(want.e - want.b), want.churn);
                return 1;
            }
            int uses1, weaks1; counts(uses1, weaks1);
            if (uses1 != uses0 || weaks1 != weaks0) {
                printf("FAIL mode %d op %d: reference counts (uses %d -> %d, weaks %d -> %d)\n", mode, op, uses0, uses1, weaks0, weaks1);
                return 1;
            }
            region_free(got); region_free(want);
        }
        uint64_t used = 0, cubes = 0, cap = 0;
        for (uint32_t s = 0; s < WSR_SLOTS; s++) {
            if (slots[s].used) { used++; cubes += slots[s].ncubes + wsr_ncubes(slots[s].out); }
            cap += slots[s].capBytes;
        }
        if (used != st.slotsUsed || cubes != st.cubesStored || cap != st.capBytes) {
            printf("FAIL mode %d: accounting (slots %llu/%llu cubes %llu/%llu cap %llu/%llu)\n", mode, (unsigned long long)used,
                   (unsigned long long)st.slotsUsed, (unsigned long long)cubes, (unsigned long long)st.cubesStored, (unsigned long long)cap,
                   (unsigned long long)st.capBytes);
            return 1;
        }
        if (mode == 2 && st.mismatch) { printf("FAIL mode 2: %llu mismatches\n", (unsigned long long)st.mismatch); return 1; }
        // the garbage padding must have been exercised: every padding-only difference is one the byte-wise compare of the
        // first in-game verify (20261123_035950) counted as a mismatch
        if (mode == 2 && !st.padOnly) { printf("FAIL mode 2: no padding-only differences (the garbage-padding path was not exercised)\n"); return 1; }
        if (mode == 2) printf("mode 2: %llu padding-only differences (the old byte-wise compare would have counted them as mismatches)\n",
                              (unsigned long long)st.padOnly);
        printf("mode %d ok: %llu calls, %llu hits (%.1f %%), misses: no entry %llu, other key %llu, region %llu, transform %llu, origin %llu; "
               "pass: no mob %llu, big %llu, budget %llu; verified %llu, mismatches %llu; slots %llu, cubes %llu, capacity %.1f KB\n",
               mode, (unsigned long long)calls, (unsigned long long)st.hits, 100.0 * st.hits / calls, (unsigned long long)st.noEntry,
               (unsigned long long)st.otherKey, (unsigned long long)st.regionChanged, (unsigned long long)st.xfChanged,
               (unsigned long long)st.originChanged, (unsigned long long)st.passNoMob, (unsigned long long)st.passBig,
               (unsigned long long)st.passBudget, (unsigned long long)st.verified, (unsigned long long)st.mismatch,
               (unsigned long long)st.slotsUsed, (unsigned long long)st.cubesStored, st.capBytes / 1024.0);
    }
    printf("PASS\n");
    return 0;
}

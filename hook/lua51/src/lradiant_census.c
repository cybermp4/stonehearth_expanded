/*
** [perf] Heap census for the stonehearth_expanded hook (export radiant_heapcensus; diagnostic: runs only when the hook's
** lua_heap_census switch calls it, which is off by default). docs\lua_heap_census.md.
**
** Walks EVERY collectable object of a global_State (g->rootgc, which also holds the userdata after the main thread, and
** the string table) and groups them, so two censuses of one run show what grows:
**   - tables WITH a metatable: by the metatable, named from package.loaded / the globals (two levels deep), e.g. a
**     radiant class instance's metatable is its class = the module's return value (unclasslib: setmetatable(obj, class));
**   - tables WITHOUT one: by key shape (up to 4 of the smallest string keys, "#" when it also has an array part or
**     other keys), e.g. "{_duration,_expire_time,_fn,_repeating}";
**   - Lua closures: by definition site (Proto source:linedefined) - this is what a table-only census cannot see
**     (closures, their upvalues, objects only C++ / the registry hold);
**   - C closures: by function (module+RVA); userdata: by metatable name + the C++ type of a luabind holder (RTTI);
**   - totals for protos, upvalues, threads, strings.
** Read-only: nothing in Lua is written or allocated (the census's own maps are malloc'd outside Lua's accounting), no
** Lua function is called, so no GC step can run during the walk. Objects found dead while the collector sweeps (the
** "other" white) are skipped and never followed. The incremental collector only (gckind KGC_INC).
** The caller must hold the state: the hook calls it on the server thread from the idle GC loop's call site, where no
** Lua code runs.
*/

#define lradiant_census_c
#define LUA_CORE

#include <stdio.h>
#include <stdarg.h>
#include <string.h>
#include <string>
#include <vector>
#include <unordered_map>
#include <algorithm>
#include <windows.h>

#include "lua.h"
#include "lobject.h"
#include "lstate.h"
#include "lgc.h"
#include "lfunc.h"
#include "lstring.h"
#include "ltable.h"

extern const Node *luai_dummynode (void);   /* ltable.c */

namespace {

struct Agg { unsigned long long n, bytes, extra; };

struct PtrHash { size_t operator()(const void *p) const { return std::hash<const void *>()(p); } };
struct ClosKey { const void *src; int line; bool operator==(const ClosKey &o) const { return src == o.src && line == o.line; } };
struct ClosKeyHash { size_t operator()(const ClosKey &k) const { return std::hash<const void *>()(k.src) * 31 + (size_t)k.line; } };
struct UdKey { const void *mt; unsigned long long vt; size_t len; bool operator==(const UdKey &o) const { return mt == o.mt && vt == o.vt && len == o.len; } };
struct UdKeyHash { size_t operator()(const UdKey &k) const { return std::hash<const void *>()(k.mt) * 131 + (size_t)(k.vt * 31) + k.len; } };

static size_t table_bytes (const Table *t) {
  size_t b = sizeof(Table) + sizeof(TValue) * (size_t)t->sizearray;
  if (t->node != luai_dummynode()) b += sizeof(Node) * (size_t)sizenode(t);
  return b;
}

static size_t proto_bytes (const Proto *p) {
  return sizeof(Proto) + sizeof(Instruction) * (size_t)p->sizecode + sizeof(TValue) * (size_t)p->sizek +
         sizeof(Proto *) * (size_t)p->sizep + sizeof(int) * (size_t)p->sizelineinfo +
         sizeof(LocVar) * (size_t)p->sizelocvars + sizeof(TString *) * (size_t)p->sizeupvalues;
}

/* a table's string-keyed entries (live values only), for naming and shapes */
template <class F> static void each_string_key (const Table *t, F f) {
  if (t->node == luai_dummynode()) return;
  int n = sizenode(t);
  for (int i = 0; i < n; i++) {
    const Node *nd = &t->node[i];
    if (!ttisnil(gval(nd)) && ttisstring(gkey(nd))) { if (!f(rawtsvalue(gkey(nd)), gval(nd))) return; }
  }
}

/* key shape of a table without a metatable: up to 4 of the smallest string keys among the first 16 seen */
static std::string shape_of (const Table *t) {
  const char *keys[16]; int nk = 0; bool other = t->sizearray > 0;
  if (t->node != luai_dummynode()) {
    int n = sizenode(t);
    for (int i = 0; i < n; i++) {
      const Node *nd = &t->node[i];
      if (ttisnil(gval(nd))) continue;
      if (ttisstring(gkey(nd))) { if (nk < 16) keys[nk++] = getstr(rawtsvalue(gkey(nd))); }
      else other = true;
    }
  }
  std::sort(keys, keys + nk, [](const char *a, const char *b) { return strcmp(a, b) < 0; });
  std::string s = "{";
  for (int i = 0; i < nk && i < 4; i++) { if (i) s += ','; s.append(keys[i], strnlen(keys[i], 40)); }
  if (nk > 4) s += ",..";
  s += '}';
  if (other) s += '#';
  if (nk == 0 && !other) s = "{} (empty)";
  return s;
}

/* name a table: package.loaded[mod] -> "mod", package.loaded[mod][k] -> "mod.k"; then the globals, two levels */
static void name_tables (lua_State *L, std::unordered_map<const void *, std::string, PtrHash> &names) {
  global_State *g = G(L);
  if (!ttistable(&g->l_registry)) return;
  const Table *reg = hvalue(&g->l_registry);
  const Table *loaded = nullptr;
  each_string_key(reg, [&](const TString *k, const TValue *v) {
    if (strcmp(getstr(k), "_LOADED") == 0 && ttistable(v)) { loaded = hvalue(v); return false; }
    return true;
  });
  auto add_level2 = [&](const Table *root, const std::string &prefix) {
    each_string_key(root, [&](const TString *k, const TValue *v) {
      if (ttistable(v)) {
        const Table *t = hvalue(v);
        std::string nm = prefix.empty() ? std::string(getstr(k)) : prefix + "." + getstr(k);
        if (names.find(t) == names.end()) names[t] = nm;
        each_string_key(t, [&](const TString *k2, const TValue *v2) {
          if (ttistable(v2) && names.find(hvalue(v2)) == names.end()) names[hvalue(v2)] = nm + "." + getstr(k2);
          return true;
        });
      }
      return true;
    });
  };
  if (loaded) add_level2(loaded, "");
  const TValue *gtv = gt(g->mainthread);
  if (ttistable(gtv)) add_level2(hvalue(gtv), "_G");
}

/* the C++ type of a luabind holder: payload[0] = instance_holder*, its vtable's RTTI complete object locator (MSVC x64) */
static int rtti_holder_name (const void *payload, size_t len, unsigned long long *vt_out, char *out, size_t outLen) {
  out[0] = 0; *vt_out = 0;
  if (len < 8) return 0;
  __try {
    unsigned long long holder = *(const unsigned long long *)payload;
    if (holder < 0x10000 || (holder & 7)) return 0;
    unsigned long long vt = *(const unsigned long long *)holder;
    if (vt < 0x10000 || (vt & 7)) return 0;
    *vt_out = vt;
    unsigned long long col = *(const unsigned long long *)(vt - 8);
    if (*(const unsigned int *)col != 1) return 0;
    unsigned long long base = col - *(const unsigned int *)(col + 0x14);
    const char *nm = (const char *)(base + *(const unsigned int *)(col + 0xC) + 0x10);
    size_t i = 0; for (; i + 1 < outLen && nm[i]; i++) out[i] = nm[i];
    out[i] = 0;
    return 1;
  } __except (EXCEPTION_EXECUTE_HANDLER) { out[0] = 0; return 0; }
}

static std::string module_rva (const void *f) {
  HMODULE h = nullptr; char path[MAX_PATH]; path[0] = 0;
  if (!GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCSTR)f, &h) || !h) {
    char b[40]; snprintf(b, sizeof(b), "%p", f); return b;
  }
  GetModuleFileNameA(h, path, MAX_PATH);
  const char *base = strrchr(path, '\\'); base = base ? base + 1 : path;
  char b[MAX_PATH + 40]; snprintf(b, sizeof(b), "%s+0x%llX", base, (unsigned long long)((const char *)f - (const char *)h));
  return b;
}

struct Out {
  std::string s;
  void line (const char *fmt, ...) {
    char b[1024]; va_list ap; va_start(ap, fmt); int n = vsnprintf(b, sizeof(b), fmt, ap); va_end(ap);
    if (n > 0) s.append(b, (size_t)(n < (int)sizeof(b) ? n : (int)sizeof(b) - 1));
    s += '\n';
  }
};

static double mb (unsigned long long b) { return (double)b / 1048576.0; }

template <class K, class H> static std::vector<std::pair<K, Agg>> top_of (const std::unordered_map<K, Agg, H> &m, int top) {
  std::vector<std::pair<K, Agg>> v(m.begin(), m.end());
  std::sort(v.begin(), v.end(), [](const std::pair<K, Agg> &a, const std::pair<K, Agg> &b) { return a.second.n > b.second.n; });
  if ((int)v.size() > top) v.resize((size_t)top);
  return v;
}

static int census (lua_State *L, char *buf, int cap, int top) {
  global_State *g = G(L);
  if (g->gckind != KGC_INC) return -2;
  LARGE_INTEGER q0, q1, qf; QueryPerformanceCounter(&q0); QueryPerformanceFrequency(&qf);
  const bool sweeping = g->gcstate == GCSsweepstring || g->gcstate == GCSsweep;
  std::unordered_map<const void *, Agg, PtrHash> byMt;      /* tables with a metatable */
  std::unordered_map<std::string, Agg> byShape;               /* tables without */
  std::unordered_map<ClosKey, Agg, ClosKeyHash> byProto;      /* Lua closures */
  std::unordered_map<const void *, Agg, PtrHash> byCfn;       /* C closures */
  std::unordered_map<UdKey, Agg, UdKeyHash> byUd;             /* userdata */
  std::unordered_map<unsigned long long, std::string> vtName;
  byMt.reserve(8192); byShape.reserve(65536); byProto.reserve(65536); byCfn.reserve(4096); byUd.reserve(4096);
  unsigned long long nT = 0, bT = 0, nLc = 0, bLc = 0, nCc = 0, bCc = 0, nU = 0, bU = 0, nP = 0, bP = 0, nUv = 0, bUv = 0;
  unsigned long long nTh = 0, bTh = 0, nS = 0, bS = 0, nDead = 0, nOther = 0;
  for (GCObject *o = g->rootgc; o != nullptr; o = o->gch.next) {
    if (sweeping && isdead(g, o)) { nDead++; continue; }
    switch (o->gch.tt) {
      case LUA_TTABLE: {
        const Table *t = gco2h(o); size_t b = table_bytes(t); nT++; bT += b;
        if (t->metatable) { Agg &a = byMt[t->metatable]; a.n++; a.bytes += b; }
        else { Agg &a = byShape[shape_of(t)]; a.n++; a.bytes += b; }
        break;
      }
      case LUA_TFUNCTION: {
        const Closure *c = gco2cl(o);
        if (c->c.isC) { size_t b = (size_t)sizeCclosure(c->c.nupvalues); nCc++; bCc += b; Agg &a = byCfn[(const void *)c->c.f]; a.n++; a.bytes += b; }
        else {
          size_t b = (size_t)sizeLclosure(c->l.nupvalues); nLc++; bLc += b;
          const Proto *p = c->l.p;
          ClosKey k = { p ? (const void *)p->source : nullptr, p ? p->linedefined : -1 };
          Agg &a = byProto[k]; a.n++; a.bytes += b; a.extra += c->l.nupvalues;
        }
        break;
      }
      case LUA_TUSERDATA: {
        const Udata *u = rawgco2u(o); size_t b = sizeof(Udata) + u->uv.len; nU++; bU += b;
        unsigned long long vt = 0; char nm[256];
        if (rtti_holder_name(u + 1, u->uv.len, &vt, nm, sizeof(nm)) && vtName.find(vt) == vtName.end()) vtName[vt] = nm;
        UdKey k = { u->uv.metatable, vt, u->uv.len };
        Agg &a = byUd[k]; a.n++; a.bytes += b;
        break;
      }
      case LUA_TPROTO: nP++; bP += proto_bytes(gco2p(o)); break;
      case LUA_TUPVAL: nUv++; bUv += sizeof(UpVal); break;
      case LUA_TTHREAD: { const lua_State *th = gco2th(o); nTh++; bTh += sizeof(lua_State) + sizeof(TValue) * (size_t)th->stacksize + sizeof(CallInfo) * (size_t)th->size_ci; break; }
      default: nOther++; break;
    }
  }
  for (int i = 0; i < g->strt.size; i++)
    for (GCObject *o = g->strt.hash[i]; o != nullptr; o = o->gch.next) {
      if (sweeping && isdead(g, o)) { nDead++; continue; }
      nS++; bS += sizestring(&rawgco2ts(o)->tsv);
    }
  /* values the registry holds DIRECTLY (luaL_ref from C++: event listeners, engine callbacks, traces, ...), grouped the
  ** same way: what only C++ keeps alive shows here (a cycle through a registry ref is invisible to the collector) */
  std::unordered_map<ClosKey, Agg, ClosKeyHash> regProto;
  std::unordered_map<const void *, Agg, PtrHash> regMt, regCfn, regUd;
  std::unordered_map<std::string, Agg> regShape, regOther;
  unsigned long long nReg = 0;
  if (ttistable(&g->l_registry)) {
    const Table *reg = hvalue(&g->l_registry);
    auto addv = [&](const TValue *v) {
      if (ttisnil(v)) return;
      nReg++;
      if (ttisfunction(v)) {
        const Closure *c = clvalue(v);
        if (c->c.isC) { Agg &a = regCfn[(const void *)c->c.f]; a.n++; a.bytes += (size_t)sizeCclosure(c->c.nupvalues); }
        else { const Proto *p = c->l.p; ClosKey k = { p ? (const void *)p->source : nullptr, p ? p->linedefined : -1 };
               Agg &a = regProto[k]; a.n++; a.bytes += (size_t)sizeLclosure(c->l.nupvalues); a.extra += c->l.nupvalues; }
      }
      else if (ttistable(v)) { const Table *t = hvalue(v); if (t->metatable) { Agg &a = regMt[t->metatable]; a.n++; a.bytes += table_bytes(t); }
                               else { Agg &a = regShape[shape_of(t)]; a.n++; a.bytes += table_bytes(t); } }
      else if (ttisuserdata(v)) { const Udata *u = rawuvalue(v); Agg &a = regUd[u->uv.metatable]; a.n++; a.bytes += sizeof(Udata) + u->uv.len; }
      else { Agg &a = regOther[ttisstring(v) ? "string" : ttisboolean(v) ? "boolean" : ttisnumber(v) ? "number" : ttisthread(v) ? "thread" : "other"]; a.n++; }
    };
    for (int i = 0; i < reg->sizearray; i++) addv(&reg->array[i]);
    if (reg->node != luai_dummynode()) { int nn = sizenode(reg); for (int i = 0; i < nn; i++) addv(gval(&reg->node[i])); }
  }
  std::unordered_map<const void *, std::string, PtrHash> names; names.reserve(16384);
  name_tables(L, names);
  QueryPerformanceCounter(&q1);
  const double walkMs = (double)(q1.QuadPart - q0.QuadPart) * 1000.0 / (double)qf.QuadPart;

  Out out;
  out.line("# heap census: gcstate %d, totalbytes %.1f MB, walk %.0f ms; objects %llu (dead skipped %llu, other %llu)", (int)g->gcstate,
           mb(g->totalbytes), walkMs, nT + nLc + nCc + nU + nP + nUv + nTh + nS, nDead, nOther);
  out.line("total\ttables\t%llu\t%.2f", nT, mb(bT));
  out.line("total\tlua_closures\t%llu\t%.2f", nLc, mb(bLc));
  out.line("total\tc_closures\t%llu\t%.2f", nCc, mb(bCc));
  out.line("total\tuserdata\t%llu\t%.2f", nU, mb(bU));
  out.line("total\tprotos\t%llu\t%.2f", nP, mb(bP));
  out.line("total\tupvalues\t%llu\t%.2f", nUv, mb(bUv));
  out.line("total\tthreads\t%llu\t%.2f", nTh, mb(bTh));
  out.line("total\tstrings\t%llu\t%.2f", nS, mb(bS));
  out.line("total\tregistry_values\t%llu\t0", nReg);
  out.line("section\tkey\tcount\tmb\textra");
  auto mtName = [&](const void *mtp) -> std::string {   /* a metatable's name; unnamed: its __index's name, else a few keys */
    auto it = names.find(mtp);
    if (it != names.end()) return it->second;
    if (!mtp) return "no mt";
    const Table *mt = (const Table *)mtp; std::string idx;
    each_string_key(mt, [&](const TString *k, const TValue *v) {
      if (strcmp(getstr(k), "__index") == 0 && ttistable(v)) { auto j = names.find(hvalue(v)); if (j != names.end()) idx = j->second; return false; }
      return true;
    });
    return idx.empty() ? "mt?" + shape_of(mt) : "mt(__index " + idx + ")";
  };
  auto closName = [](const ClosKey &k) -> std::string {
    const TString *src = (const TString *)k.src;
    return std::string(src ? getstr(src) : "?") + ":" + std::to_string(k.line);
  };
  for (auto &e : top_of(byMt, top)) out.line("table_mt\t%s\t%llu\t%.3f\t", mtName(e.first).c_str(), e.second.n, mb(e.second.bytes));
  for (auto &e : top_of(byShape, top)) out.line("table_shape\t%s\t%llu\t%.3f\t", e.first.c_str(), e.second.n, mb(e.second.bytes));
  for (auto &e : top_of(byProto, top))
    out.line("lua_closure\t%s\t%llu\t%.3f\tupvalues %llu", closName(e.first).c_str(), e.second.n, mb(e.second.bytes), e.second.extra);
  for (auto &e : top_of(byCfn, top / 2)) out.line("c_closure\t%s\t%llu\t%.3f\t", module_rva(e.first).c_str(), e.second.n, mb(e.second.bytes));
  for (auto &e : top_of(byUd, top / 2)) {
    auto vn = vtName.find(e.first.vt);
    out.line("userdata\t%s | %s | len %zu\t%llu\t%.3f\t", e.first.mt ? mtName(e.first.mt).c_str() : "no mt",
             vn != vtName.end() ? vn->second.c_str() : "-", e.first.len, e.second.n, mb(e.second.bytes));
  }
  /* the registry's own values (each counted once more here: a view, not extra objects) */
  for (auto &e : top_of(regProto, top))
    out.line("reg_lua_closure\t%s\t%llu\t%.3f\tupvalues %llu", closName(e.first).c_str(), e.second.n, mb(e.second.bytes), e.second.extra);
  for (auto &e : top_of(regMt, top / 2)) out.line("reg_table_mt\t%s\t%llu\t%.3f\t", mtName(e.first).c_str(), e.second.n, mb(e.second.bytes));
  for (auto &e : top_of(regShape, top / 2)) out.line("reg_table_shape\t%s\t%llu\t%.3f\t", e.first.c_str(), e.second.n, mb(e.second.bytes));
  for (auto &e : top_of(regCfn, top / 4)) out.line("reg_c_closure\t%s\t%llu\t%.3f\t", module_rva(e.first).c_str(), e.second.n, mb(e.second.bytes));
  for (auto &e : top_of(regUd, top / 4)) out.line("reg_userdata\t%s\t%llu\t%.3f\t", mtName(e.first).c_str(), e.second.n, mb(e.second.bytes));
  for (auto &e : top_of(regOther, 10)) out.line("reg_other\t%s\t%llu\t0\t", e.first.c_str(), e.second.n);
  int n = (int)out.s.size();
  if (n >= cap) n = cap - 1;
  if (n < 0) return -3;
  memcpy(buf, out.s.data(), (size_t)n); buf[n] = 0;
  return n;
}

}  /* namespace */

/* one census of L's global_State into buf (text, NUL-terminated; cut at cap - 1); returns the length, -1 bad arguments,
** -2 not the incremental collector, -3 no room, -4 an exception (nothing written then) */
extern "C" int radiant_heapcensus (lua_State *L, char *buf, int cap, int top) {
  if (!L || !buf || cap < 2) return -1;
  if (top < 10) top = 10;
  try { return census(L, buf, cap, top); }
  catch (...) { buf[0] = 0; return -4; }
}

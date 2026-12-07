/*
** $Id: lapi.c,v 2.55.1.5 2008/07/04 18:41:18 roberto Exp $
** Lua API
** See Copyright Notice in lua.h
*/


#include <assert.h>
#include <math.h>
#include <stdarg.h>
#include <string.h>
#include <intrin.h>  /* [perf] cpcall_reuse: _InterlockedCompareExchange */

#define lapi_c
#define LUA_CORE

#include "lua.h"

#include "lapi.h"
#include "ldebug.h"
#include "ldo.h"
#include "lfunc.h"
#include "lgc.h"
#include "lmem.h"
#include "lobject.h"
#include "lstate.h"
#include "lstring.h"
#include "ltable.h"
#include "ltm.h"
#include "lundump.h"
#include "lvm.h"



const char lua_ident[] =
  "$Lua: " LUA_RELEASE " " LUA_COPYRIGHT " $\n"
  "$Authors: " LUA_AUTHORS " $\n"
  "$URL: www.lua.org $\n";



#define api_checknelems(L, n)	api_check(L, (n) <= (L->top - L->base))

#define api_checkvalidindex(L, i)	api_check(L, (i) != luaO_nilobject)

#define api_incr_top(L)   {api_check(L, L->top < L->ci->top); L->top++;}



static TValue *index2adr (lua_State *L, int idx) {
  if (idx > 0) {
    TValue *o = L->base + (idx - 1);
    api_check(L, idx <= L->ci->top - L->base);
    if (o >= L->top) return cast(TValue *, luaO_nilobject);
    else return o;
  }
  else if (idx > LUA_REGISTRYINDEX) {
    api_check(L, idx != 0 && -idx <= L->top - L->base);
    return L->top + idx;
  }
  else switch (idx) {  /* pseudo-indices */
    case LUA_REGISTRYINDEX: return registry(L);
    case LUA_ENVIRONINDEX: {
      Closure *func = curr_func(L);
      sethvalue(L, &L->env, func->c.env);
      return &L->env;
    }
    case LUA_GLOBALSINDEX: return gt(L);
    default: {
      Closure *func = curr_func(L);
      idx = LUA_GLOBALSINDEX - idx;
      return (idx <= func->c.nupvalues)
                ? &func->c.upvalue[idx-1]
                : cast(TValue *, luaO_nilobject);
    }
  }
}


static Table *getcurrenv (lua_State *L) {
  if (L->ci == L->base_ci)  /* no enclosing function? */
    return hvalue(gt(L));  /* use global table as environment */
  else {
    Closure *func = curr_func(L);
    return func->c.env;
  }
}


void luaA_pushobject (lua_State *L, const TValue *o) {
  setobj2s(L, L->top, o);
  api_incr_top(L);
}


LUA_API int lua_checkstack (lua_State *L, int size) {
  int res = 1;
  lua_lock(L);
  if (size > LUAI_MAXCSTACK || (L->top - L->base + size) > LUAI_MAXCSTACK)
    res = 0;  /* stack overflow */
  else if (size > 0) {
    luaD_checkstack(L, size);
    if (L->ci->top < L->top + size)
      L->ci->top = L->top + size;
  }
  lua_unlock(L);
  return res;
}


LUA_API void lua_xmove (lua_State *from, lua_State *to, int n) {
  StkId f, t;
  if (from == to) return;
  lua_lock(to);
  api_checknelems(from, n);
  api_check(from, G(from) == G(to));
  api_check(from, to->ci->top - to->top >= n);
  f = from->top;
  t = to->top = to->top + n;
  while (--n >= 0) setobj2s(to, --t, --f);
  from->top = f;
  lua_unlock(to);
}


LUA_API lua_CFunction lua_atpanic (lua_State *L, lua_CFunction panicf) {
  lua_CFunction old;
  lua_lock(L);
  old = G(L)->panic;
  G(L)->panic = panicf;
  lua_unlock(L);
  return old;
}


LUA_API lua_State *lua_newthread (lua_State *L) {
  lua_State *L1;
  lua_lock(L);
  luaC_checkGC(L);
  L1 = luaE_newthread(L);
  setthvalue(L, L->top, L1);
  api_incr_top(L);
  lua_unlock(L);
  luai_userstatethread(L, L1);
  return L1;
}



/*
** basic stack manipulation
*/


LUA_API int lua_gettop (lua_State *L) {
  return cast_int(L->top - L->base);
}


LUA_API void lua_settop (lua_State *L, int idx) {
  lua_lock(L);
  if (idx >= 0) {
    api_check(L, idx <= L->stack_last - L->base);
    while (L->top < L->base + idx)
      setnilvalue(L->top++);
    L->top = L->base + idx;
  }
  else {
    api_check(L, -(idx+1) <= (L->top - L->base));
    L->top += idx+1;  /* `subtract' index (index is negative) */
  }
  lua_unlock(L);
}


LUA_API void lua_remove (lua_State *L, int idx) {
  StkId p;
  lua_lock(L);
  p = index2adr(L, idx);
  api_checkvalidindex(L, p);
  while (++p < L->top) setobjs2s(L, p-1, p);
  L->top--;
  lua_unlock(L);
}


LUA_API void lua_insert (lua_State *L, int idx) {
  StkId p;
  StkId q;
  lua_lock(L);
  p = index2adr(L, idx);
  api_checkvalidindex(L, p);
  for (q = L->top; q>p; q--) setobjs2s(L, q, q-1);
  setobjs2s(L, p, L->top);
  lua_unlock(L);
}


LUA_API void lua_replace (lua_State *L, int idx) {
  StkId o;
  lua_lock(L);
  /* explicit test for incompatible code */
  if (idx == LUA_ENVIRONINDEX && L->ci == L->base_ci)
    luaG_runerror(L, "no calling environment");
  api_checknelems(L, 1);
  o = index2adr(L, idx);
  api_checkvalidindex(L, o);
  if (idx == LUA_ENVIRONINDEX) {
    Closure *func = curr_func(L);
    api_check(L, ttistable(L->top - 1)); 
    func->c.env = hvalue(L->top - 1);
    luaC_barrier(L, func, L->top - 1);
  }
  else {
    setobj(L, o, L->top - 1);
    if (idx < LUA_GLOBALSINDEX)  /* function upvalue? */
      luaC_barrier(L, curr_func(L), L->top - 1);
  }
  L->top--;
  lua_unlock(L);
}


LUA_API void lua_pushvalue (lua_State *L, int idx) {
  lua_lock(L);
  setobj2s(L, L->top, index2adr(L, idx));
  api_incr_top(L);
  lua_unlock(L);
}



/*
** access functions (stack -> C)
*/


LUA_API int lua_type (lua_State *L, int idx) {
  StkId o = index2adr(L, idx);
  return (o == luaO_nilobject) ? LUA_TNONE : ttype(o);
}


LUA_API const char *lua_typename (lua_State *L, int t) {
  UNUSED(L);
  return (t == LUA_TNONE) ? "no value" : luaT_typenames[t];
}


LUA_API int lua_iscfunction (lua_State *L, int idx) {
  StkId o = index2adr(L, idx);
  return iscfunction(o);
}


LUA_API int lua_isnumber (lua_State *L, int idx) {
  TValue n;
  const TValue *o = index2adr(L, idx);
  return tonumber(o, &n);
}


LUA_API int lua_isstring (lua_State *L, int idx) {
  int t = lua_type(L, idx);
  return (t == LUA_TSTRING || t == LUA_TNUMBER);
}


LUA_API int lua_isuserdata (lua_State *L, int idx) {
  const TValue *o = index2adr(L, idx);
  return (ttisuserdata(o) || ttislightuserdata(o));
}


LUA_API int lua_rawequal (lua_State *L, int index1, int index2) {
  StkId o1 = index2adr(L, index1);
  StkId o2 = index2adr(L, index2);
  return (o1 == luaO_nilobject || o2 == luaO_nilobject) ? 0
         : luaO_rawequalObj(o1, o2);
}


LUA_API int lua_equal (lua_State *L, int index1, int index2) {
  StkId o1, o2;
  int i;
  lua_lock(L);  /* may call tag method */
  o1 = index2adr(L, index1);
  o2 = index2adr(L, index2);
  i = (o1 == luaO_nilobject || o2 == luaO_nilobject) ? 0 : equalobj(L, o1, o2);
  lua_unlock(L);
  return i;
}


LUA_API int lua_lessthan (lua_State *L, int index1, int index2) {
  StkId o1, o2;
  int i;
  lua_lock(L);  /* may call tag method */
  o1 = index2adr(L, index1);
  o2 = index2adr(L, index2);
  i = (o1 == luaO_nilobject || o2 == luaO_nilobject) ? 0
       : luaV_lessthan(L, o1, o2);
  lua_unlock(L);
  return i;
}



LUA_API lua_Number lua_tonumber (lua_State *L, int idx) {
  TValue n;
  const TValue *o = index2adr(L, idx);
  if (tonumber(o, &n))
    return nvalue(o);
  else
    return 0;
}


LUA_API lua_Integer lua_tointeger (lua_State *L, int idx) {
  TValue n;
  const TValue *o = index2adr(L, idx);
  if (tonumber(o, &n)) {
    lua_Integer res;
    lua_Number num = nvalue(o);
    lua_number2integer(res, num);
    return res;
  }
  else
    return 0;
}


LUA_API int lua_toboolean (lua_State *L, int idx) {
  const TValue *o = index2adr(L, idx);
  return !l_isfalse(o);
}


LUA_API const char *lua_tolstring (lua_State *L, int idx, size_t *len) {
  StkId o = index2adr(L, idx);
  if (!ttisstring(o)) {
    lua_lock(L);  /* `luaV_tostring' may create a new string */
    if (!luaV_tostring(L, o)) {  /* conversion failed? */
      if (len != NULL) *len = 0;
      lua_unlock(L);
      return NULL;
    }
    luaC_checkGC(L);
    o = index2adr(L, idx);  /* previous call may reallocate the stack */
    lua_unlock(L);
  }
  if (len != NULL) *len = tsvalue(o)->len;
  return svalue(o);
}


LUA_API size_t lua_objlen (lua_State *L, int idx) {
  StkId o = index2adr(L, idx);
  switch (ttype(o)) {
    case LUA_TSTRING: return tsvalue(o)->len;
    case LUA_TUSERDATA: return uvalue(o)->len;
    case LUA_TTABLE: return luaH_getn(hvalue(o));
    case LUA_TNUMBER: {
      size_t l;
      lua_lock(L);  /* `luaV_tostring' may create a new string */
      l = (luaV_tostring(L, o) ? tsvalue(o)->len : 0);
      lua_unlock(L);
      return l;
    }
    default: return 0;
  }
}


LUA_API lua_CFunction lua_tocfunction (lua_State *L, int idx) {
  StkId o = index2adr(L, idx);
  return (!iscfunction(o)) ? NULL : clvalue(o)->c.f;
}


LUA_API void *lua_touserdata (lua_State *L, int idx) {
  StkId o = index2adr(L, idx);
  switch (ttype(o)) {
    case LUA_TUSERDATA: return (rawuvalue(o) + 1);
    case LUA_TLIGHTUSERDATA: return pvalue(o);
    default: return NULL;
  }
}


LUA_API lua_State *lua_tothread (lua_State *L, int idx) {
  StkId o = index2adr(L, idx);
  return (!ttisthread(o)) ? NULL : thvalue(o);
}


LUA_API const void *lua_topointer (lua_State *L, int idx) {
  StkId o = index2adr(L, idx);
  switch (ttype(o)) {
    case LUA_TTABLE: return hvalue(o);
    case LUA_TFUNCTION: return clvalue(o);
    case LUA_TTHREAD: return thvalue(o);
    case LUA_TUSERDATA:
    case LUA_TLIGHTUSERDATA:
      return lua_touserdata(L, idx);
    default: return NULL;
  }
}



/*
** push functions (C -> stack)
*/


LUA_API void lua_pushnil (lua_State *L) {
  lua_lock(L);
  setnilvalue(L->top);
  api_incr_top(L);
  lua_unlock(L);
}


LUA_API void lua_pushnumber (lua_State *L, lua_Number n) {
  lua_lock(L);
  setnvalue(L->top, n);
  api_incr_top(L);
  lua_unlock(L);
}


LUA_API void lua_pushinteger (lua_State *L, lua_Integer n) {
  lua_lock(L);
  setnvalue(L->top, cast_num(n));
  api_incr_top(L);
  lua_unlock(L);
}


LUA_API void lua_pushlstring (lua_State *L, const char *s, size_t len) {
  lua_lock(L);
  luaC_checkGC(L);
  setsvalue2s(L, L->top, luaS_newlstr(L, s, len));
  api_incr_top(L);
  lua_unlock(L);
}


LUA_API void lua_pushstring (lua_State *L, const char *s) {
  if (s == NULL)
    lua_pushnil(L);
  else
    lua_pushlstring(L, s, strlen(s));
}


LUA_API const char *lua_pushvfstring (lua_State *L, const char *fmt,
                                      va_list argp) {
  const char *ret;
  lua_lock(L);
  luaC_checkGC(L);
  ret = luaO_pushvfstring(L, fmt, argp);
  lua_unlock(L);
  return ret;
}


LUA_API const char *lua_pushfstring (lua_State *L, const char *fmt, ...) {
  const char *ret;
  va_list argp;
  lua_lock(L);
  luaC_checkGC(L);
  va_start(argp, fmt);
  ret = luaO_pushvfstring(L, fmt, argp);
  va_end(argp);
  lua_unlock(L);
  return ret;
}


LUA_API void lua_pushcclosure (lua_State *L, lua_CFunction fn, int n) {
  Closure *cl;
  lua_lock(L);
  luaC_checkGC(L);
  api_checknelems(L, n);
  cl = luaF_newCclosure(L, n, getcurrenv(L));
  cl->c.f = fn;
  L->top -= n;
  while (n--)
    setobj2n(L, &cl->c.upvalue[n], L->top+n);
  setclvalue(L, L->top, cl);
  lua_assert(iswhite(obj2gco(cl)));
  api_incr_top(L);
  lua_unlock(L);
}


LUA_API void lua_pushboolean (lua_State *L, int b) {
  lua_lock(L);
  setbvalue(L->top, (b != 0));  /* ensure that true is 1 */
  api_incr_top(L);
  lua_unlock(L);
}


LUA_API void lua_pushlightuserdata (lua_State *L, void *p) {
  lua_lock(L);
  setpvalue(L->top, p);
  api_incr_top(L);
  lua_unlock(L);
}


LUA_API int lua_pushthread (lua_State *L) {
  lua_lock(L);
  setthvalue(L, L->top, L);
  api_incr_top(L);
  lua_unlock(L);
  return (G(L)->mainthread == L);
}



/*
** get functions (Lua -> stack)
*/


LUA_API void lua_gettable (lua_State *L, int idx) {
  StkId t;
  lua_lock(L);
  t = index2adr(L, idx);
  api_checkvalidindex(L, t);
  luaV_gettable(L, t, L->top - 1, L->top - 1);
  lua_unlock(L);
}


LUA_API void lua_getfield (lua_State *L, int idx, const char *k) {
  StkId t;
  TValue key;
  lua_lock(L);
  t = index2adr(L, idx);
  api_checkvalidindex(L, t);
  setsvalue(L, &key, luaS_new(L, k));
  luaV_gettable(L, t, &key, L->top);
  api_incr_top(L);
  lua_unlock(L);
}


LUA_API void lua_rawget (lua_State *L, int idx) {
  StkId t;
  lua_lock(L);
  t = index2adr(L, idx);
  api_check(L, ttistable(t));
  setobj2s(L, L->top - 1, luaH_get(hvalue(t), L->top - 1));
  lua_unlock(L);
}


LUA_API void lua_rawgeti (lua_State *L, int idx, int n) {
  StkId o;
  lua_lock(L);
  o = index2adr(L, idx);
  api_check(L, ttistable(o));
  setobj2s(L, L->top, luaH_getnum(hvalue(o), n));
  api_incr_top(L);
  lua_unlock(L);
}


LUA_API void lua_createtable (lua_State *L, int narray, int nrec) {
  lua_lock(L);
  luaC_checkGC(L);
  sethvalue(L, L->top, luaH_new(L, narray, nrec));
  api_incr_top(L);
  lua_unlock(L);
}


LUA_API int lua_getmetatable (lua_State *L, int objindex) {
  const TValue *obj;
  Table *mt = NULL;
  int res;
  lua_lock(L);
  obj = index2adr(L, objindex);
  switch (ttype(obj)) {
    case LUA_TTABLE:
      mt = hvalue(obj)->metatable;
      break;
    case LUA_TUSERDATA:
      mt = uvalue(obj)->metatable;
      break;
    default:
      mt = G(L)->mt[ttype(obj)];
      break;
  }
  if (mt == NULL)
    res = 0;
  else {
    sethvalue(L, L->top, mt);
    api_incr_top(L);
    res = 1;
  }
  lua_unlock(L);
  return res;
}


LUA_API void lua_getfenv (lua_State *L, int idx) {
  StkId o;
  lua_lock(L);
  o = index2adr(L, idx);
  api_checkvalidindex(L, o);
  switch (ttype(o)) {
    case LUA_TFUNCTION:
      sethvalue(L, L->top, clvalue(o)->c.env);
      break;
    case LUA_TUSERDATA:
      sethvalue(L, L->top, uvalue(o)->env);
      break;
    case LUA_TTHREAD:
      setobj2s(L, L->top,  gt(thvalue(o)));
      break;
    default:
      setnilvalue(L->top);
      break;
  }
  api_incr_top(L);
  lua_unlock(L);
}


/*
** set functions (stack -> Lua)
*/


LUA_API void lua_settable (lua_State *L, int idx) {
  StkId t;
  lua_lock(L);
  api_checknelems(L, 2);
  t = index2adr(L, idx);
  api_checkvalidindex(L, t);
  luaV_settable(L, t, L->top - 2, L->top - 1);
  L->top -= 2;  /* pop index and value */
  lua_unlock(L);
}


LUA_API void lua_setfield (lua_State *L, int idx, const char *k) {
  StkId t;
  TValue key;
  lua_lock(L);
  api_checknelems(L, 1);
  t = index2adr(L, idx);
  api_checkvalidindex(L, t);
  setsvalue(L, &key, luaS_new(L, k));
  luaV_settable(L, t, &key, L->top - 1);
  L->top--;  /* pop value */
  lua_unlock(L);
}


LUA_API void lua_rawset (lua_State *L, int idx) {
  StkId t;
  lua_lock(L);
  api_checknelems(L, 2);
  t = index2adr(L, idx);
  api_check(L, ttistable(t));
  {
    TValue *slot = luaH_set(L, hvalue(t), L->top-2);
    setobj2t(L, slot, L->top-1);
    luaC_barriertslot(L, hvalue(t), L->top-1, slot);  /* [perf] slot-precise in gen mode (registry) */
  }
  L->top -= 2;
  lua_unlock(L);
}


LUA_API void lua_rawseti (lua_State *L, int idx, int n) {
  StkId o;
  lua_lock(L);
  api_checknelems(L, 1);
  o = index2adr(L, idx);
  api_check(L, ttistable(o));
  {
    TValue *slot = luaH_setnum(L, hvalue(o), n);
    setobj2t(L, slot, L->top-1);
    /* [perf] gen mode: a young value stored into the registry (luaL_ref) dirties only its slot's card or the small hash
    ** part, instead of making the whole ~2 M-slot table re-traversed by the next two young collections (lgc.c) */
    luaC_barriertslot(L, hvalue(o), L->top-1, slot);
  }
  L->top--;
  lua_unlock(L);
}


LUA_API int lua_setmetatable (lua_State *L, int objindex) {
  TValue *obj;
  Table *mt;
  lua_lock(L);
  api_checknelems(L, 1);
  obj = index2adr(L, objindex);
  api_checkvalidindex(L, obj);
  if (ttisnil(L->top - 1))
    mt = NULL;
  else {
    api_check(L, ttistable(L->top - 1));
    mt = hvalue(L->top - 1);
  }
  switch (ttype(obj)) {
    case LUA_TTABLE: {
      luaC_wkmeta(L, hvalue(obj));  /* [perf] GC 2a: a black weak table is filed for atomic() (its mode may change) */
      hvalue(obj)->metatable = mt;
      if (mt)
        luaC_objbarriert(L, hvalue(obj), mt);
      break;
    }
    case LUA_TUSERDATA: {
      luaC_sepsetmt(L, rawuvalue(obj));  /* [perf] item 21: keeps atomic()'s decision for a dead one */
      uvalue(obj)->metatable = mt;
      luaC_sepnote(G(L), rawuvalue(obj), mt);  /* [perf] item 21: pin for the next atomic() */
      if (mt)
        luaC_objbarrier(L, rawuvalue(obj), mt);
      break;
    }
    default: {
      G(L)->mt[ttype(obj)] = mt;
      break;
    }
  }
  L->top--;
  lua_unlock(L);
  return 1;
}


LUA_API int lua_setfenv (lua_State *L, int idx) {
  StkId o;
  int res = 1;
  lua_lock(L);
  api_checknelems(L, 1);
  o = index2adr(L, idx);
  api_checkvalidindex(L, o);
  api_check(L, ttistable(L->top - 1));
  switch (ttype(o)) {
    case LUA_TFUNCTION:
      clvalue(o)->c.env = hvalue(L->top - 1);
      break;
    case LUA_TUSERDATA:
      uvalue(o)->env = hvalue(L->top - 1);
      luaC_sepnote(G(L), rawuvalue(o), hvalue(L->top - 1));  /* [perf] item 21: pin for the next atomic() */
      break;
    case LUA_TTHREAD:
      sethvalue(L, gt(thvalue(o)), hvalue(L->top - 1));
      break;
    default:
      res = 0;
      break;
  }
  if (res) luaC_objbarrier(L, gcvalue(o), hvalue(L->top - 1));
  L->top--;
  lua_unlock(L);
  return res;
}


/*
** `load' and `call' functions (run Lua code)
*/


#define adjustresults(L,nres) \
    { if (nres == LUA_MULTRET && L->top >= L->ci->top) L->ci->top = L->top; }


#define checkresults(L,na,nr) \
     api_check(L, (nr) == LUA_MULTRET || (L->ci->top - L->top >= (nr) - (na)))
	

LUA_API void lua_call (lua_State *L, int nargs, int nresults) {
  StkId func;
  lua_lock(L);
  api_checknelems(L, nargs+1);
  checkresults(L, nargs, nresults);
  func = L->top - (nargs+1);
  luaD_call(L, func, nresults);
  adjustresults(L, nresults);
  lua_unlock(L);
}



/*
** Execute a protected call.
*/
struct CallS {  /* data to `f_call' */
  StkId func;
  int nresults;
};


static void f_call (lua_State *L, void *ud) {
  struct CallS *c = cast(struct CallS *, ud);
  luaD_call(L, c->func, c->nresults);
}



LUA_API int lua_pcall (lua_State *L, int nargs, int nresults, int errfunc) {
  struct CallS c;
  int status;
  ptrdiff_t func;
  lua_lock(L);
  api_checknelems(L, nargs+1);
  checkresults(L, nargs, nresults);
  if (errfunc == 0)
    func = 0;
  else {
    StkId o = index2adr(L, errfunc);
    api_checkvalidindex(L, o);
    func = savestack(L, o);
  }
  c.func = L->top - (nargs+1);  /* function to be called */
  c.nresults = nresults;
  status = luaD_pcall(L, f_call, &c, savestack(L, c.func), func);
  adjustresults(L, nresults);
  lua_unlock(L);
  return status;
}


/*
** Execute a protected C call.
*/
struct CCallS {  /* data to `f_Ccall' */
  lua_CFunction func;
  void *ud;
  Closure *cl;  /* [perf] cpcall_reuse: the cached closure this call runs on (lua_cpcall releases it), or NULL */
};


static void f_Ccall (lua_State *L, void *ud) {
  struct CCallS *c = cast(struct CCallS *, ud);
  Closure *cl;
  cl = luaF_newCclosure(L, 0, getcurrenv(L));
  cl->c.f = c->func;
  setclvalue(L, L->top, cl);  /* push function */
  api_incr_top(L);
  setpvalue(L->top, c->ud);  /* push only argument */
  api_incr_top(L);
  luaD_call(L, L->top - 2, 0);
}


/*
** [perf] cpcall_reuse (export radiant_cpcall_reuse; stonehearth_expanded feature cpcall_reuse; GC-timing class):
** f_Ccall above makes a new C closure for every lua_cpcall (the engine: ~1,900 per server tick, ExecutionFrame
** ProtectedCall + the event dispatcher, docs\lb_census_item23.md). Mode 1 runs the call on a cached closure of the
** calling Lua thread instead. registry[light userdata &cpc_key] holds the anchor: a weak-keyed table
** { [thread] = slots }, slots = up to CPC_SLOTS closures of that thread (one hash key in the registry; nothing else
** there changes, no luaL_ref). A thread's entry goes when the thread is collected, so a coroutine dropped while
** suspended inside a cpcall (Coco) takes its busy closures with it.
** Per call the slot's closure gets this call's function and exactly the environment f_Ccall would give it
** (getcurrenv, set with lua_setfenv's barrier); it is pushed and called the same way. After the call, also after a Lua
** error (lua_cpcall releases it once luaD_pcall returns) and when an engine C++ exception passes through (released in a
** catch, then rethrown), it is idle again: its function is cpc_idle and its environment the registry, so it keeps
** nothing alive. A busy closure is never shared: a nested cpcall on the thread takes its next
** idle slot; when all CPC_SLOTS are busy the call makes its own closure as before.
** Same function, argument, environment, stack, error value and status. The only difference the called code could see is
** the closure's identity (debug.getinfo(level, 'f') on the C frame; game code reads only source / line there). Fewer
** closures -> fewer allocations -> GC steps at other moments (GC-timing class). Mode 2 = count only: the original path,
** with the call / nesting counters. radiant_cpcall_stats gives the counters of one OS thread (the hook: server thread).
*/
#define CPC_SLOTS	8
#define CPC_FIRST	2  /* array slots of a thread's new slot table (deeper nesting grows it) */
#define CPC_THREADS	16

int luai_cpcall_reuse = 0;  /* 0 = original, 1 = cached closures, 2 = original + counters */
static char cpc_key;  /* registry key of the anchor table (its address, as a light userdata) */

typedef struct CpcStats {
  volatile long tid;  /* OS thread id (claimed once) */
  unsigned long long calls, reused, created, fallback, nested, depthmax, threads;
} CpcStats;
static CpcStats cpc_stats[CPC_THREADS + 1];  /* [CPC_THREADS]: shared by any further threads */
static thread_local CpcStats *cpc_mine;
static thread_local int cpc_depth;  /* lua_cpcall calls active on this OS thread (counters only) */

extern "C" __declspec(dllimport) unsigned long __stdcall GetCurrentThreadId (void);

static CpcStats *cpc_thread_stats (void) {
  if (cpc_mine == NULL) {
    long tid = (long)GetCurrentThreadId();
    int i;
    cpc_mine = &cpc_stats[CPC_THREADS];
    for (i = 0; i < CPC_THREADS; i++) {
      long t = cpc_stats[i].tid;
      if (t == 0) t = _InterlockedCompareExchange(&cpc_stats[i].tid, tid, 0);
      if (t == 0 || t == tid) { cpc_mine = &cpc_stats[i]; break; }
    }
  }
  return cpc_mine;
}


static int cpc_idle (lua_State *L) {  /* the function of an idle cached closure (never called by the API) */
  UNUSED(L);
  return 0;
}


/* the anchor of this Lua universe (made on first use: a table whose metatable is { __mode = "k" }), or NULL when the
** registry key holds something else. Nothing here runs a GC step (no luaC_checkGC): the new objects are white and
** reachable from the registry (with its barrier) before the next step can run. */
static Table *cpc_anchor (lua_State *L) {
  Table *reg = hvalue(registry(L));
  const TValue *o;
  TValue k;
  setpvalue(&k, cast(void *, &cpc_key));
  o = luaH_get(reg, &k);
  if (ttistable(o))
    return hvalue(o);
  if (!ttisnil(o))  /* someone else's value under our key: no reuse */
    return NULL;
  {
    Table *a = luaH_new(L, 0, 0);
    Table *mt = luaH_new(L, 0, 1);
    TValue key, v;
    TValue *slot;
    setsvalue(L, &key, G(L)->tmname[TM_MODE]);
    setsvalue(L, &v, luaS_newliteral(L, "k"));
    slot = luaH_set(L, mt, &key);  /* (luaH_set clears mt's cached "no metamethod" flags) */
    setobj2t(L, slot, &v);
    a->metatable = mt;
    sethvalue(L, &v, a);
    slot = luaH_set(L, reg, &k);
    setobj2t(L, slot, &v);
    luaC_barriertslot(L, reg, &v, slot);  /* as lua_rawset into the registry (registry cards) */
    return a;
  }
}


/* an idle cached closure of the calling Lua thread (made on first use), or NULL when all its slots are busy */
static Closure *cpc_acquire (lua_State *L, CpcStats *st) {
  Table *a = cpc_anchor(L);
  Table *s;
  const TValue *o;
  TValue tk;
  int i;
  if (a == NULL) {
    st->fallback++;
    return NULL;
  }
  setthvalue(L, &tk, L);
  o = luaH_get(a, &tk);
  if (ttistable(o))
    s = hvalue(o);
  else {  /* this thread's first cpcall: its slot table */
    TValue v;
    TValue *slot;
    s = luaH_new(L, CPC_FIRST, 0);
    sethvalue(L, &v, s);
    slot = luaH_set(L, a, &tk);
    setobj2t(L, slot, &v);
    luaC_barriert(L, a, &v);
    st->threads++;
  }
  for (i = 1; i <= CPC_SLOTS; i++) {
    const TValue *c = luaH_getnum(s, i);
    if (ttisnil(c)) {  /* a new slot: its closure is made now (what f_Ccall makes every call) */
      Closure *cl = luaF_newCclosure(L, 0, hvalue(registry(L)));
      TValue v;
      TValue *slot;
      cl->c.f = cpc_idle;
      setclvalue(L, &v, cl);
      slot = luaH_setnum(L, s, i);
      setobj2t(L, slot, &v);
      luaC_barriert(L, s, &v);
      st->created++;
      return cl;
    }
    if (ttisfunction(c) && clvalue(c)->c.isC && clvalue(c)->c.f == cpc_idle) {
      st->reused++;
      return clvalue(c);
    }
  }
  st->fallback++;
  return NULL;
}


/* a cached closure is idle again: no function of the caller's, no environment kept alive */
static void cpc_release (lua_State *L, Closure *cl) {
  Table *reg = hvalue(registry(L));
  cl->c.f = cpc_idle;
  cl->c.env = reg;
  luaC_objbarrier(L, cl, reg);
}


static void f_Ccall_reuse (lua_State *L, void *ud) {
  struct CCallS *c = cast(struct CCallS *, ud);
  Table *env = getcurrenv(L);  /* what f_Ccall gives the new closure */
  Closure *cl = cpc_acquire(L, cpc_thread_stats());
  if (cl != NULL) {
    c->cl = cl;  /* busy from here on (its function is no longer cpc_idle) */
    cl->c.f = c->func;
    cl->c.env = env;
    luaC_objbarrier(L, cl, env);  /* as lua_setfenv */
  }
  else {
    cl = luaF_newCclosure(L, 0, env);
    cl->c.f = c->func;
  }
  setclvalue(L, L->top, cl);  /* push function */
  api_incr_top(L);
  setpvalue(L->top, c->ud);  /* push only argument */
  api_incr_top(L);
  luaD_call(L, L->top - 2, 0);
}


LUA_API int lua_cpcall (lua_State *L, lua_CFunction func, void *ud) {
  struct CCallS c;
  int status;
  lua_lock(L);
  c.func = func;
  c.ud = ud;
  c.cl = NULL;
  if (luai_cpcall_reuse == 0)
    status = luaD_pcall(L, f_Ccall, &c, savestack(L, L->top), 0);
  else {
    CpcStats *st = cpc_thread_stats();
    st->calls++;
    if (cpc_depth > 0) st->nested++;
    if ((unsigned long long)++cpc_depth > st->depthmax) st->depthmax = (unsigned long long)cpc_depth;
    try {
      status = luaD_pcall(L, luai_cpcall_reuse == 1 ? f_Ccall_reuse : f_Ccall, &c, savestack(L, L->top), 0);
    }
    catch (...) {  /* an engine C++ exception passing through (luaD_rawrunprotected rethrows those): release, pass it on */
      cpc_depth--;
      if (c.cl != NULL) cpc_release(L, c.cl);
      throw;
    }
    cpc_depth--;
    if (c.cl != NULL) cpc_release(L, c.cl);  /* also after a Lua error (luaD_pcall returned its status) */
  }
  lua_unlock(L);
  return status;
}


/* [perf] cpcall_reuse switch (0 off, 1 on, 2 count only); returns the old mode. Set by the stonehearth_expanded hook at
** start; a change takes effect with the next lua_cpcall (a call in flight releases its closure either way). */
LUA_API int radiant_cpcall_reuse (int mode) {
  int o = luai_cpcall_reuse;
  luai_cpcall_reuse = (mode == 1 || mode == 2) ? mode : 0;
  return o;
}


/* [perf] cpcall_reuse counters of OS thread `tid' (0 = the calling thread): out[0..6] = calls, reused (an existing
** cached closure), created (a slot's closure made), fallback (all slots busy: own closure), nested (another cpcall
** active on the OS thread), deepest nesting, Lua threads given a slot table. Plain counters written by their thread only
** (a racy read is fine for a log). Returns how many values were written (0 = no such thread). */
LUA_API int radiant_cpcall_stats (unsigned long tid, unsigned long long *out, int n) {
  int i, k = 0;
  if (tid == 0) tid = GetCurrentThreadId();
  for (i = 0; i < CPC_THREADS; i++) {
    if ((unsigned long)cpc_stats[i].tid == tid) {
      const CpcStats *s = &cpc_stats[i];
      unsigned long long v[7];
      v[0] = s->calls; v[1] = s->reused; v[2] = s->created; v[3] = s->fallback; v[4] = s->nested; v[5] = s->depthmax;
      v[6] = s->threads;
      for (k = 0; k < n && k < 7; k++) out[k] = v[k];
      break;
    }
  }
  return k;
}


LUA_API int lua_load (lua_State *L, lua_Reader reader, void *data,
                      const char *chunkname) {
  ZIO z;
  int status;
  lua_lock(L);
  if (!chunkname) chunkname = "?";
  luaZ_init(L, &z, reader, data);
  status = luaD_protectedparser(L, &z, chunkname);
  lua_unlock(L);
  return status;
}


LUA_API int lua_dump (lua_State *L, lua_Writer writer, void *data) {
  int status;
  TValue *o;
  lua_lock(L);
  api_checknelems(L, 1);
  o = L->top - 1;
  if (isLfunction(o))
    status = luaU_dump(L, clvalue(o)->l.p, writer, data, 0);
  else
    status = 1;
  lua_unlock(L);
  return status;
}


LUA_API int  lua_status (lua_State *L) {
  return L->status;
}


/*
** Garbage-collection function
*/

LUA_API int lua_gc (lua_State *L, int what, int data) {
  int res = 0;
  global_State *g;
  lua_lock(L);
  g = G(L);
  switch (what) {
    case LUA_GCSTOP: {
      g->GCthreshold = MAX_LUMEM;
      break;
    }
    case LUA_GCRESTART: {
      g->GCthreshold = g->totalbytes;
      break;
    }
    case LUA_GCCOLLECT: {
      luaC_fullgc(L);
      break;
    }
    case LUA_GCCOUNT: {
      /* GC values are expressed in Kbytes: #bytes/2^10 */
      res = cast_int(g->totalbytes >> 10);
      break;
    }
    case LUA_GCCOUNTB: {
      res = cast_int(g->totalbytes & 0x3ff);
      break;
    }
    case LUA_GCSTEP: {
      lu_mem a = (cast(lu_mem, data) << 10);
      if (g->gcgate) {  /* [Radiant] gate closed: no work. The original returns an
                        ** unset register here, which holds `what' (5) - reproduced. */
        res = what;
        break;
      }
#if defined(RADIANT_LUA_GENGC)
      luaC_genapply(L);  /* [perf] the player's choice (lgc.c gen_applymode): the engine's idle-time step is a safe point */
      if (g->gckind == KGC_GENMINOR) {  /* [perf] gen mode: finalizer batch or young collection; 1 = nothing left now */
        res = luaC_genstep(L);
        break;
      }
#endif
      if (a <= g->totalbytes)
        g->GCthreshold = g->totalbytes - a;
      else
        g->GCthreshold = 0;
      g->gcstepidle = 1;  /* [perf] GC step probe: these steps are the engine's idle-time loop */
      while (g->GCthreshold <= g->totalbytes) {
        luaC_step(L);
        if (g->gcstate == GCSpause) {  /* end of cycle? */
          res = 1;  /* signal it */
          break;
        }
      }
      g->gcstepidle = 0;
      break;
    }
    /* [perf] the engine sets both once per state from its config (lua.gc_step_pause, default 125; lua.gc_step_mul, default
    ** 400; ScriptHost init). RADIANT_LUA_GCPAUSE / RADIANT_LUA_GCSTEPMUL (hook features lua_gc_pause / lua_gc_stepmul)
    ** replace the value set, for tuning: shorter cycles finalize dead luabind objects sooner, and their engine side (A*
    ** listeners, ...) works until they are finalized (docs\lua_generational_gc.md, 200 save). Unset: unchanged. */
    case LUA_GCSETPAUSE: {
      int o = luai_gcenv_int("RADIANT_LUA_GCPAUSE", 0);
      res = g->gcpause;
      g->gcpause = o > 0 ? o : data;
      break;
    }
    case LUA_GCSETSTEPMUL: {
      int o = luai_gcenv_int("RADIANT_LUA_GCSTEPMUL", 0);
      res = g->gcstepmul;
      g->gcstepmul = o > 0 ? o : data;
      break;
    }
    case LUA_GCGATE: {  /* [Radiant] open (0) / close (non-zero) the GC gate; returns 0 */
      g->gcgate = cast_byte(data);
      break;
    }
    case LUA_GCDUE: {  /* [perf] read only: does the collector have work? (lua.h) */
      res = (g->gcstate != GCSpause || g->totalbytes >= g->GCthreshold) ? 1 : 0;
      break;
    }
    default: res = -1;  /* invalid option */
  }
  lua_unlock(L);
  return res;
}



/*
** miscellaneous functions
*/


LUA_API int lua_error (lua_State *L) {
  lua_lock(L);
  api_checknelems(L, 1);
  luaG_errormsg(L);
  lua_unlock(L);
  return 0;  /* to avoid warnings */
}


LUA_API int lua_next (lua_State *L, int idx) {
  StkId t;
  int more;
  lua_lock(L);
  t = index2adr(L, idx);
  api_check(L, ttistable(t));
  more = luaH_next(L, hvalue(t), L->top - 1);
  if (more) {
    api_incr_top(L);
  }
  else  /* no more elements */
    L->top -= 1;  /* remove key */
  lua_unlock(L);
  return more;
}


LUA_API void lua_concat (lua_State *L, int n) {
  lua_lock(L);
  api_checknelems(L, n);
  if (n >= 2) {
    luaC_checkGC(L);
    luaV_concat(L, n, cast_int(L->top - L->base) - 1);
    L->top -= (n-1);
  }
  else if (n == 0) {  /* push empty string */
    setsvalue2s(L, L->top, luaS_newlstr(L, "", 0));
    api_incr_top(L);
  }
  /* else n == 1; nothing to do */
  lua_unlock(L);
}


LUA_API lua_Alloc lua_getallocf (lua_State *L, void **ud) {
  lua_Alloc f;
  lua_lock(L);
  if (ud) *ud = G(L)->ud;
  f = G(L)->frealloc;
  lua_unlock(L);
  return f;
}


LUA_API void lua_setallocf (lua_State *L, lua_Alloc f, void *ud) {
  lua_lock(L);
  G(L)->ud = ud;
  G(L)->frealloc = f;
  lua_unlock(L);
}


/* [Radiant] second allocator: shares `ud' with frealloc (the original writes the same slot) */
LUA_API lua_Alloc2 lua_getalloc2f (lua_State *L, void **ud) {
  lua_Alloc2 f;
  lua_lock(L);
  if (ud) *ud = G(L)->ud;
  f = G(L)->frealloc2;
  lua_unlock(L);
  return f;
}


LUA_API void lua_setalloc2f (lua_State *L, lua_Alloc2 f, void *ud) {
  lua_lock(L);
  G(L)->ud = ud;
  G(L)->frealloc2 = f;
  lua_unlock(L);
}


/* [Radiant] per-thread GC hook (this lua_State only; new threads start without one) */
LUA_API void lua_setGChook (lua_State *L, lua_GCHook hook) {
  L->gchook = hook;
}


LUA_API void *lua_newuserdata (lua_State *L, size_t size) {
  Udata *u;
  lua_lock(L);
  luaC_checkGC(L);
  u = luaS_newudata(L, size, getcurrenv(L));
  setuvalue(L, L->top, u);
  api_incr_top(L);
  lua_unlock(L);
  return u + 1;
}




static const char *aux_upvalue (StkId fi, int n, TValue **val) {
  Closure *f;
  if (!ttisfunction(fi)) return NULL;
  f = clvalue(fi);
  if (f->c.isC) {
    if (!(1 <= n && n <= f->c.nupvalues)) return NULL;
    *val = &f->c.upvalue[n-1];
    return "";
  }
  else {
    Proto *p = f->l.p;
    if (!(1 <= n && n <= p->sizeupvalues)) return NULL;
    *val = f->l.upvals[n-1]->v;
    return getstr(p->upvalues[n-1]);
  }
}


LUA_API const char *lua_getupvalue (lua_State *L, int funcindex, int n) {
  const char *name;
  TValue *val;
  lua_lock(L);
  name = aux_upvalue(index2adr(L, funcindex), n, &val);
  if (name) {
    setobj2s(L, L->top, val);
    api_incr_top(L);
  }
  lua_unlock(L);
  return name;
}


LUA_API const char *lua_setupvalue (lua_State *L, int funcindex, int n) {
  const char *name;
  TValue *val;
  StkId fi;
  lua_lock(L);
  fi = index2adr(L, funcindex);
  api_checknelems(L, 1);
  name = aux_upvalue(fi, n, &val);
  if (name) {
    L->top--;
    setobj(L, val, L->top);
    luaC_barrier(L, clvalue(fi), L->top);
  }
  lua_unlock(L);
  return name;
}


/*
** [perf] fast_ref (lauxlib.c luaL_ref / luaL_unref when luai_fastref is set; export radiant_fastref, stonehearth_expanded feature
** fast_ref): the same reference algorithm without the API round trips. The original does 4 (ref) / 3 (unref) table
** lookups through lua_rawgeti / lua_rawseti / lua_tointeger / lua_objlen, two of them for the free-list key 0 in the
** hash part. Here every slot is looked up once and written through the pointer the lookup returned: luaH_getnum has no
** side effects and a store into an existing slot does not move any slot, so luaH_setnum would return the same pointer.
** A missing key goes through luaH_setnum (newkey / rehash) exactly as before, and then nothing found earlier is reused.
** Same values stored in the same slots in the same order with the same barriers -> the same refs and the same table.
** luabind makes one ref per luabind::object (save encoding: ~30 % of the Lua data conversion, docs\save_time.md).
*/
int luai_fastref = 0;

int luaA_ref (lua_State *L, int t) {
  Table *h;
  const TValue *p0, *o;
  TValue n;
  int ref;
  lua_lock(L);
  if (ttisnil(L->top - 1)) {  /* lua_isnil(L, -1) */
    L->top--;
    lua_unlock(L);
    return -1;  /* LUA_REFNIL (lauxlib.h) */
  }
  if (!(t > 0 || t <= LUA_REGISTRYINDEX)) t = cast_int(L->top - L->base) + t + 1;  /* abs_index */
  o = index2adr(L, t);
  api_check(L, ttistable(o));
  h = hvalue(o);
  p0 = luaH_getnum(h, 0);  /* t[FREELIST_REF] */
  o = p0;
  if (tonumber(o, &n)) {  /* lua_tointeger */
    lua_Integer res;
    lua_Number num = nvalue(o);
    lua_number2integer(res, num);
    ref = (int)res;
  }
  else ref = 0;
  if (ref != 0) {  /* t[0] is a number or numeric string: an existing slot, p0 */
    const TValue *pr = luaH_getnum(h, ref);
    TValue v;
    setobj(L, &v, pr);  /* the next free element */
    setobj2t(L, cast(TValue *, p0), &v);  /* t[FREELIST_REF] = t[ref] */
    luaC_barriertslot(L, h, &v, cast(TValue *, p0));
    {
      TValue *slot = (pr != luaO_nilobject) ? cast(TValue *, pr) : luaH_setnum(L, h, ref);
      setobj2t(L, slot, L->top - 1);  /* t[ref] = value */
      luaC_barriertslot(L, h, L->top - 1, slot);
    }
  }
  else {
    ref = (int)(size_t)luaH_getn(h);  /* lua_objlen */
    ref++;
    {
      TValue *slot = luaH_setnum(L, h, ref);
      setobj2t(L, slot, L->top - 1);
      luaC_barriertslot(L, h, L->top - 1, slot);
    }
  }
  L->top--;
  lua_unlock(L);
  return ref;
}

void luaA_unref (lua_State *L, int t, int ref) {
  if (ref >= 0) {
    Table *h;
    const TValue *o, *p0, *pr;
    TValue v;
    TValue *slot;
    lua_lock(L);
    if (!(t > 0 || t <= LUA_REGISTRYINDEX)) t = cast_int(L->top - L->base) + t + 1;  /* abs_index */
    o = index2adr(L, t);
    api_check(L, ttistable(o));
    h = hvalue(o);
    p0 = luaH_getnum(h, 0);
    setobj(L, &v, p0);  /* old free-list head */
    pr = luaH_getnum(h, ref);
    slot = (pr != luaO_nilobject) ? cast(TValue *, pr) : luaH_setnum(L, h, ref);
    setobj2t(L, slot, &v);  /* t[ref] = t[FREELIST_REF] */
    luaC_barriertslot(L, h, &v, slot);
    setnvalue(&v, cast_num(ref));
    /* t[FREELIST_REF] = ref: p0 is still that slot if it existed and t[ref] did not need a new key */
    slot = (p0 != luaO_nilobject && pr != luaO_nilobject) ? cast(TValue *, p0) : luaH_setnum(L, h, 0);
    setobj2t(L, slot, &v);
    luaC_barriertslot(L, h, &v, slot);
    lua_unlock(L);
  }
}


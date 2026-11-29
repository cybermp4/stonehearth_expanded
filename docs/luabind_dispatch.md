# luabind dispatch caching (roadmap section 3)

Status 2026-11-21: **measured, no-go: `lbd_cache` stays 0** (code kept; `=2` stays as the census tool). The key is exact in
game (0 mismatches over 11.6 M verified calls), but caching cannot pay: the overload scoring it could skip is ~0.04 ms/tick
on the 200 save (upper bound), and computing the key costs more than that (section 5). Offline test passes on both
lua-5.1.5.dll builds; the coordinator's review findings (report thread reading dead objects, unlocked sort, test coverage,
census bias) are fixed.
Code: `native\hook\lbd_cache.h` (own header), `native\test\lbd_cache_test.cpp`. Branch `luabind-dispatch`.

## 1. How a Lua -> C++ call goes through luabind (engine build)

The engine links luabind *master after 0.9.1* (source of 0.9.1 in `third_party\re_src\luabind-0.9.1`; differences seen in the
decompile: `instance_holder` has only `pointee_const` at +8, `get(cast_graph const&, class_id)` takes the casts from the
object's `class_rep` at +0x78, `luabind::object` carries a second registry ref for the thread at +0xC).

- Every bound function is a C closure: `f` = `function_object::entry` (one `entry_point<T>` per C++ signature type),
  upvalue 1 = userdata holding the `function_object*`, upvalue 2 = lightuserdata `&function_tag` (0x1839628F8).
  `make_function_aux` = 0x10E0A70.
- `function_object` (+0 vtable [0 dtor, 1 `call(L, ctx)`, 2 `format_signature`], +8 `entry`, +0x10 `std::string name`,
  +0x30 `next`, +0x38 `keepalive`), then `f` (+0x48) and the policies.
- Overloads: `add_overload(context, name, fn)` (0x10E0470) links the existing luabind function `context[name]` as
  `fn->next` (keepalive = its closure) and stores `fn` as `context[name]`: the **newest registration is the head**. A derived
  class's `context[name]` lookup falls through `__index` to the base class, so a derived chain continues into the base
  chain.
- A call runs `head->entry` (e.g. 0xEB7ED0 for `AStarPathFinder::add_destination`): `invoke_context ctx` (best_score
  INT_MAX at +0, candidates[10] at +8, candidate_index at +0x58), then `invoke<T>(head)` (e.g. 0xE61DE0):
  1. arity check (`lua_gettop` against the signature), then every argument's converter `match` -> score (sum, -1 = no);
  2. update ctx (`score < best`: best = score, candidates = [self]; `score == best`: append);
  3. `next->call(L, ctx)` - the next overload (vtable slot 1, e.g. 0xE62020) does 1-3 recursively;
  4. on the way back: if `score == best && candidate_index == 1`, convert the arguments and call the C++ function.
  `entry_point` wraps this in `try/catch(...)` -> `handle_exception_aux` (0x10E3930) -> `lua_error`; no unique best ->
  `invoke_context::format_error` + `lua_error`.
- So **every overload of a name is scored on every call**, the winner included; a single-overload function only pays its
  own argument checks, which its conversion needs anyway.

What scoring reads (static audit of all 2,110 invoker functions `function_object_impl<...>::..._h1_*`: the calls before
the `next->call`): `lua_gettop`, `lua_type`, `lua_isnumber` (enum / numeric converters, 83 invokers), `get_instance`
0x10DA210 (`lua_touserdata` + `lua_getmetatable` + `metatable[1] == get_instance_value` 0x10DA2C0), the object_rep's
holder pointer and `pointee_const` byte, and `holder->get(casts, target)` (`pointer_holder<P>`: P's own class id -> 0;
held pointer null / weak_ptr expired -> distance 0; else `cast_graph::cast(ptr, static id, target, dynamic_id,
dynamic_ptr)`, cached by luabind on (src, target, dynamic_id, offset)). Const-reference parameters add 10 for a
non-const instance. No converter in a scoring path reads table contents, string contents beyond `lua_isnumber`, or
number values.

## 2. Cost (measurements)

- Whole-thread native profile (`native_prof=2`), 200 save, run 20261119_224528 (747.9 s, 436,027 server-thread samples,
  ~19 ticks/s): 1 % of the samples is 7.5 s of server-thread time over 748 s = 10 ms per second = **~0.53 ms per tick**
  (the same conversion as `ipf_cost.md`). Every row of luabind's argument machinery is small: `get_instance` 0x10DA210
  0.43 % self, invoker self rows 0.15-0.28 % each (only three above the 0.11 % listing cut-off), no
  `pointer_holder::get` / `cast_graph::cast` row above 0.11 %. These rows cover all calls; overload caching can remove
  only the part spent scoring the overloads *before* the winner.
- The big luabind costs found earlier are elsewhere (`ai_cost.md` 1a: new object_rep / finalizers / `luabind::object`
  handles / class lookups ~4.8 %), and caching the overload choice does not touch them.
- Expected value before measuring (coordinator's review, agreed): mode 1 likely saves 0-0.2 ms/tick on the 200 save.
- In-game census (`lbd_cache=2`): section 5.

### Go / no-go (written before the census run)

- **Go** to a mode-1 run only if the census, over the 15-min measure window on the 200 save at 1x, shows an estimated
  server-thread saving of **>= 0.5 ms/tick** after subtracting mode 1's own costs (key + lookup per call, plus the
  dispatcher's ~10 ns that the census cannot measure). Otherwise `lbd_cache` stays off (code kept, documented).
- A clean census validates only the **key** (0 mismatches = the learned winner is the full scoring's winner). It does not
  exercise mode 1's skip path in game. Before any default: a short mode-1 run with `lbd_srv_mismatches` (sampled checks)
  = 0 and `lbd_srv_slot_bad` = 0, then the benchmark set (200 + 100 saves 15 min at 1x, one 4x run, base-game column).

## 3. Design (exact)

`lbd_cache=2` (verify / census, no behaviour change):
- Post-hook on `add_overload`: for a new head (fn->next set) whose closure `f` is its own entry (checked), record the
  chain (up to 12 elements; each element's own closure from its predecessor's keepalive, checked: upvalue 1 = the
  element, `f` = its entry or our dispatcher, same environment as the head), patch the head closure's `f` to
  `dispatch()`, and give the head's next (elem1) a per-object shadow vtable [dtor, `elem_thunk`, format_signature,
  original vtable, magic] (vt[-1] = the original's RTTI locator). At registration the record also copies what the report
  needs (head vtable RVA, the elements' RTTI name pointers into the engine image, registering thread, Lua state
  generation), so the report thread never touches engine objects: chains outlive their Lua state (the title screen's
  states die at load). A registration that does not make a chain clears any stale record at that address.
- `dispatch()` counts and runs the engine entry. `elem_thunk()` finds the running head through `lua_upvalueindex(1)`
  (the C closure being called is the head's), checks it is that head's elem1, computes the key, runs the real chain and
  then reads the final ctx: the full scoring's winner. New key -> stored; known key -> compared (`lbd_*_mismatches`).
- What crosses frames: (a) dispatch -> thunk: the head pointer and the start time (verify mode) or the key's address
  (mode 1), in thread-local variables. The thunk reads them at its entry, inside the head's scoring: no Lua code and no
  yield run in between (scoring calls only the API functions of section 1), so Coco coroutines cannot interleave, and
  dispatch clears them before every call. (b) The thunk learns **after** the real chain returns, i.e. after the winner's
  C++ call, which can run Lua, re-enter the same chain and yield (Coco keeps the C stack). What it uses then is still
  valid: the key is in the thunk's own frame (verify) or in dispatch's frame below it (mode 1), both on this
  coroutine's C stack until they return; `ctx` is in the head's entry_point frame below; the chain record is never
  freed; and the cache is looked up again (nested calls may have inserted entries meanwhile). A cast-graph change during
  the call (epoch read before the call) discards the result.

`lbd_cache=1` (active): `dispatch()` computes the key; for a learned winner W > 0 it writes W's own closure into the C
call frame's function slot (`L->base - 1`, checked: equal to `L->ci->func`, tt function, value = the head closure) and
calls W's own `entry_point`. That is the engine's code with the engine's try/catch, yield and error behaviour, and it
scores W and the overloads after W exactly as before; only overloads 0..W-1, whose scores are known to be worse for this
key, are not scored again. A miss, W = 0, no unique winner, an uncacheable key or a failed slot check takes the full
engine path (a miss is learned by the thunk). 1 in 256 skip-eligible calls also takes the full path and is checked.
A mismatch marks the key "never skip" (and is logged).

The key (equal keys give equal scores for every overload, by section 1): argument count; per argument `lua_type`;
strings: `lua_isnumber`; luabind instances: holder vtable (= holder type P = static class id), `pointee_const`,
`class_rep`, and the inputs of `pointer_holder::get`: held pointer null / weak_ptr expired, `dynamic_id`,
`dynamic_ptr - ptr` (luabind's own cast-cache key). Holder layouts by the holder vtable's RTTI name: `weak_ptr` /
`shared_ptr` (P 16 bytes: weak +0x20, dynamic_id +0x28, dynamic_ptr +0x30) or `auto_ptr` / raw pointer (8 bytes: +0x18 /
+0x20 / +0x28), checked against the decompiled `get` of weak_ptr<Entity> (0x62F7B0), auto_ptr<Point3> (0x855900) and
shared_ptr<AIContext> (0xF841E0); any other holder -> no key. Other userdata: its metatable pointer. More than 8
arguments -> no key.
Invalidation: `cast_graph::impl::insert` (0x10D9210; it clears luabind's own cast cache at impl+0x18) bumps a global
epoch; entries of an older epoch are ignored. Class registration is the only caller.

Visible difference in mode 1: while W runs, `debug.getinfo(level, "f")` of that C frame returns W's closure instead of
the head's (same name, same upvalues layout, same environment). Nothing in the game reads it (C frames have no source
info; error messages and tracebacks are the same).

Thread safety: each Lua state has its own function objects; a chain records the thread of its first call and only that
thread uses the cache (others: full path, `lbd_*_foreign_thread`). Registration is under an SRW lock, released in a
`__finally` (also when a Lua error unwinds out of an API call); an access violation while reading engine objects is
caught and the Lua stack top restored. The key's reads of engine memory (object_rep, holder, weak_ptr control block) are
guarded the same way on every call: a fault means "no key" (the engine's full path) and counts in `lbd_key_faults`.
The head -> chain table is insert / update-only (value before key); a registration that makes no chain at an address
with a record clears it (`lbd_reg_cleared`). The report (every 10 s on the snapshot thread) sorts a copy of the call
counts taken under the lock, prints RTTI names only if registration found them NUL-terminated inside stonehearthd.dll's
image, and writes nothing unless the install succeeded. The tables (head -> chain, holder kinds; ~288 KiB) are
allocated by `install()`, so an unused hook costs no memory.

### Census output (`lbd_cache=2`)

- `summary.txt`: `lbd_srv_*` = chains called on the server Lua thread (the hook's `g_serverTid`), `lbd_all_*` = every
  thread. `*_est_skip_saving_ms` = skippable scorings (sum of the winner's position over the calls) x (the chain's mean
  head-scoring interval - `lbd_head_floor_ns`); the interval runs from dispatch's timestamp to the thunk's first
  instruction, and the floor (the smallest interval seen, an arity mismatch) removes the part every call pays anyway
  (entry_point prologue, ctx, the virtual call). `*_est_mode1_cost_ms` = calls x (key + lookup); the dispatcher's own
  ~10 ns per call is not measured. Both are whole-run totals (loading included).
- `lbd_timeline.tsv`: cumulative server-thread totals every 10 s with the `t_s` clock of `timeline.tsv`; the measure
  window is the difference of the rows at its bounds.
- `lbd_chains.tsv`: per chain (thread, Lua state generation, positions, costs, the elements' RTTI names).

## 4. Offline test (`native\test\lbd_cache_test.cpp`)

luabind emulation with the engine's layouts (static_asserts), real `luabind::detail::pointer_holder<P, void const>` RTTI
names, luabind's add_overload / invoke semantics, **one entry_point per function object** (each checks that it was given
its own object: catches a wrong entry or a wrong closure on the skip path), and function objects deleted by the
function metatable's `__gc` at `lua_close` (through the shadow vtable's destructor slot) into a LIFO free list, like the
engine's pooled allocators (with the Windows heap's randomized buckets no address was ever reused). 13 chains (23 registrations):
classes with inheritance distance, const instances, null and unique_ptr holders (no key), alive and expired weak_ptrs
(the expired holder keeps a stale non-null `dynamic_ptr`), **a dynamic offset that changes the winner** (chain `off`),
**an expiry that changes the winner** (chain `exp`: expired -> ambiguous), numeric strings / enums, pointer parameters
accepting nil, foreign userdata, a yielding overload (inside coroutines), C++ throws and Lua errors on alternate calls
(learned on the others, then hit on the skip path), recursion back into the same chain, a derived class chain continuing
into its base chain, and a cast-graph epoch bump every 5,000 calls. Per mode: three random sequences of 300k calls; two
Lua states on two threads at once, one thread then a third state after closing its first (freed objects, reused
addresses), and a reporter thread writing summary / chain table / timeline all the time.

Results (2026-11-21, both `C:\Dev\Stonehearth\x64\lua-5.1.5.original.dll` and our `lua-5.1.5.dll`): **PASS**
- mode 2: identical results, identical overload trace and identical scoring count as the cache-off reference; 0
  mismatches on the exact chains (incl. `off` / `exp`); the planted non-exact converter (a table-content check, chain
  `neg`) **detected** (~2,600 mismatches per sequence); 11-21k entries invalidated by the epoch bumps.
- mode 1: identical results on every exact chain; ~141k skips per sequence, and the scorings saved (reference count -
  run count, e.g. 176,362) equal the overloads the dispatcher skipped (176,362) in every sequence; 0 slot refusals; 0
  wrong entries; the 1-in-256 check caught the planted converter (2-9 times per sequence), after which that key never
  skips.
- lifecycle (one thread, mode 1): state 2 reused 34 of state 1's 35 function-object addresses; 12 of its first
  registrations (no chain) landed on a dead chain head's address and all 12 stale records were cleared
  (`lbd_reg_cleared`); results identical to the reference.
- key fault: a luabind userdata whose holder points into unmapped memory gives "no key", `lbd_key_faults` 1, the Lua
  stack unchanged.

## 5. In-game runs

### Census (`lbd_cache=2`), run 20261121_112628 (`lbd_census_200`)

Setup: main 3ef2c58 with the hook built from main at 08:06 (includes 2ac989c), 200 save (1794936607895), 1x, settle
30 s, measure 600 s (elapsed 78-678 s), 0 asserts, no script-error note. It is not a speed run: mode 2 adds a thunk, a
key and four `rdtsc` per overloaded call (the bench row reads 18.96 t/s, lua_update 16.25 ms/tick). The window numbers
below are the `lbd_timeline.tsv` rows at 78 s and 673 s (595 s, 11,293 ticks).

**Exactness (whole run).**
- Server Lua thread: 63 chains called, 10,507,393 calls, 10,476,417 verified, **0 mismatches**. Also 0 key failures,
  0 foreign-thread calls, 0 calls without a unique winner and 0 full caches; 159 keys learned.
- All threads: 552 heads patched (5,698 registrations), 98 chains called, 11,759,010 calls, 11,595,553 verified,
  **0 mismatches**. The client state had 132,414 key failures (more than 8 arguments or an unknown holder); those take
  the full path.
- Registration and fault counters: `lbd_key_faults`, `lbd_reg_faults`, bad closure, bad environment, long chains and
  table full are all 0. `lbd_cast_inserts` is 76 (class registration, each an epoch bump).
- The key (section 3) gives the full scoring's winner on every call checked in game.

**Cost and benefit over the window (server thread):**

| | value |
|---|---|
| overloaded calls | 9,392,487 = 832 / tick |
| winner at position 0 (nothing to skip) | 4,161,714 (44 %) |
| skippable scorings | 6,521,971 (0.69 per call) |
| head scoring interval, mean | 62.0 ns |
| key, mean (mode 1 pays it on every call) | 80.7 ns |
| lookup, mean | 29.5 ns |
| est. saving (upper bound) | 423.7 ms = **0.038 ms/tick** |
| est. mode-1 cost (key + lookup + 10 ns dispatcher) | 1,129 ms = 0.100 ms/tick |
| **net** | **-705 ms = -0.063 ms/tick** |

- **Floor caveat.** `lbd_head_floor_ns` came out as 0.2 ns, which is one `rdtsc` tick (0.213 ns/tick). `rdtsc` is not
  serializing, so on the shortest path (an arity mismatch, a few dozen instructions) the two reads overlap out of order.
  The floor subtraction therefore removes almost nothing, and the saving above is an upper bound: it still includes the
  entry prologue and ctx setup, which mode 1 also pays.
- **Best case per chain (whole run, `lbd_chains.tsv`, loading included).**
  - All 63 server chains together: 457.6 ms saved against 1,244.6 ms of key + lookup + dispatcher.
  - Only 16 chains save more than they cost. Caching just those would gain at most 119 ms over the run's 11,820
    ticks, about 0.01 ms/tick.
  - Biggest chains:
    - `listen`: 2.49 M calls, 16 % skippable.
    - `set_think_output`: 1.91 M calls; head scoring 34 ns against key 42 ns + lookup 17 ns.
    - Also `listen_once`, `get`, `__init`, `reject`, `trigger_async`, `trigger`.
  - The costliest head scoring is `__sub` (Point3 subtraction): 219 ns, 183 k calls, 40 ms over the run.
- **Why it cannot pay.**
  - The key needs the same API calls as the scoring: `lua_type` per argument, `touserdata`, and the holder and
    `class_rep` reads for luabind instances. So computing it costs about as much as scoring one overload.
  - The chains are short (2-3 overloads; the winner is at position 0.69 on average).
  - All overload scoring of overloaded calls is about (calls + skippable) x 62 ns = 0.09 ms/tick, 0.5 % of lua_update.
    Even a free cache could save at most 0.04 ms/tick, a twelfth of the 0.5 ms/tick threshold.
  - This matches the section 2 profile, where no luabind argument-machinery row is large. luabind's real cost is object
    creation, finalizers, `luabind::object` handles and class lookups (`ai_cost.md` 1a), and overload choice does not
    touch it.

**Decision (go / no-go of section 2): no-go.**
- `lbd_cache` stays 0. The code stays: it is off, allocates nothing and installs no hook when 0.
- No mode-1 run and no benchmark set: both were gated on a go.
- Roadmap section 3, "luabind dispatch caching": measured, no gain.

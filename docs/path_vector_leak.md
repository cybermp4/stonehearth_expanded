# The "0x58cce0" memory owner: leaked follow-path movers (MT A* chat, 2026-11-28) - offline RE; fix F1 built (section 8), in-game check pending
The coordinator's task, for Beta 4 (the user: all memory fixes that pass). `memory_flat_plan.md` section 5 (branch
memory-flat 1991841) lists `engine stl_vector_shared 0x58cce0` as the biggest engine-side live owner: +1.73 MB/min
over run 20261127_221420 (M1: 200 save, 1x, shipped defaults, segment heap, `native_heap=256`, 80 min).
- Sources: that run's sampled heap stacks, the decompile (Ghidra export), the stock Lua (stonehearth.smod 1.1.0.949),
  ACE 0.9.6.22 and our `stonehearth_expanded_ace`. No game launch, no build.
- The native ownership details come from a decompile pass (a subagent of this chat). The stack analysis, the before /
  after comparison and the Lua cycle were done and checked here.

**Answer.**
- The owner is **path-follow movers that are never freed**: every movement's C++ `FollowPath`, its two point vectors
  and the `Path` it holds.
- The cause is **our own PATCH 53 `path_points_reuse`** (stonehearth_expanded_ace, on by default since Beta 3). Its
  callback keeps the mover in an upvalue. The engine roots that callback in the Lua registry, so the mover, its
  callback and everything the callback captures form a cycle the Lua GC cannot see.
- **Fix (exact, Lua, in PATCH 53 itself):** hold the mover weakly.
- **Immediate safe step:** PATCH 53 off by default (= ACE's own code) until the fix is tested.
- **Expected saving:** ~2.7 MB/min of engine heap (measured), plus the Lua data each leaked mover pins (action instance,
  points table, closures; ~1-3 MB/min, estimate).

## 1. What 0x58cce0 is
`stl_vector_shared_58cce0` is `allocator<T>::allocate(n)` for a **24-byte T**: `n * 0x18` bytes, with the
32-byte-aligned path for blocks of 4 KB and more [C].
- Identical code folding makes every `vector` of 24-byte elements in the engine share it. The memory plan's owner rule
  stops at the first engine frame, so it books all of them to this one function.
- The real owners are its callers. Here, every one of them is a `vector<Point3f>`; the engine's Point3f is 3 doubles,
  24 bytes.

## 2. Who grows it (sampled stacks, run 20261127_221420, live MB 621 s -> 4,859 s)
`0x58cce0` stacks in all: **68.3 -> 258.1 MB = +2.69 MB/min**, linear, never freed.

| MB/min | live MB | chain (innermost first, below the allocator) | what it is |
|---|---|---|---|
| **1.21** | 19.3 -> 104.8 | 0xB2FD70 <- 0xB290B0 <- 0x17F6F50 <- **FollowPath::start 0x17FA8E0** <- luabind <- Lua | FollowPath+0x110: its copy of the Path's points |
| **0.73** | 32.8 -> 84.1 | 0xB8D160 <- **Path ctor 0xB8D270** <- 0xB35825 <- AStarPathFinder OnSolved 0xB36AB0 <- A* Work (job phase) | the A* solution Path |
| 0.26 | 3.5 -> 21.5 | 0x58C4E0 <- 0xB2E870 <- 0xB8E850 <- 0x17F6F50 <- FollowPath::start | FollowPath+0xF8: pruned points |
| 0.22 | 5.6 -> 21.0 | Path ctor <- OnSolved <- an ItemPathFinder (0xB5D71F) | the solution Path |
| 0.17 | 6.1 -> 18.3 | Path ctor <- 0xB8D0E6 <- combine 0xB8D790 <- 0x17F4BF0 <- FollowPath::start | the combined Path the mover keeps |
| 0.09 | 1.0 -> 7.3 | Path ctor <- 0x17EE705 <- DirectPathFinder::get_path 0x17EE9B0 <- Lua | a direct path, then followed |

**The rates match one to one:**
- the Paths, 0.73 + 0.22 + 0.17 + 0.09 = **1.21 MB/min**;
- the movers' copies of their Paths' points, **1.21 MB/min**.

So only Paths attached to live movers stay. A* solutions that no mover used are freed. The GC runs; the movers are
reachable.

**Before PATCH 53 (control).** memattr2_200 (20261119_164441, 11-19, the same setup on that day's build) is from before
PATCH 53 existed (added 2026-11-21, ceaa001).
- There the FollowPath chain grew **0.04 MB/min** (0 -> 0.8 MB) instead of 1.21.
- Its A* Path chain grew 0.88 MB/min, but with no matching mover copy. So those Paths were held elsewhere [I]:
  probably the solutions of that build's zombie restock directors and pathfinders, which PATCH 11 / 17 removed since.
- The builds and the ACE versions (0.9.6.21b vs 0.9.6.22) differ, so this is a strong pointer, not a proof. The
  measurement (section 6) closes it.

## 3. How a FollowPath lives and dies (decompile)
- **Class [C].** `_radiant.sim.FollowPath` is registered in the `_radiant.sim` module function 0xEC0E50.
  - The luabind constructor 0xE45030 takes `(weak_ptr<Entity>, double, shared_ptr<Path>)`. The userdata holds a
    `shared_ptr<FollowPath>`.
  - Object 0x130 bytes; ctor 0x17F2D50, dtor 0x17F3110.
  - There is no `destroy` method and no custom `__gc`. Every setter, `start` and `stop` return `shared_from_this()`,
    so a chained `FollowPath(...):set_*():start()` makes several owning userdata (the extra ones are garbage at once).
  - Stock `stonehearth/ai/lib/follow_path.lua` returns this C++ class: `use_cpp_follow_path` defaults to true.
- **Members [C].**

  | offset | member |
  |---|---|
  | +0x40 | `shared_ptr<Path>` |
  | +0x70 / +0x80 / +0x90 / +0xA0 | the arrived / aborted / unstick / **pursuing_changed** callbacks, as `luabind::object` (a registry ref each) |
  | +0xB0 | the game-loop listener |
  | +0xF8 | pruned points, `vector<Point3f>` |
  | +0x110 | a copy of the Path's points, `vector<Point3f>` |

- **Running [C].** `start` registers `radiant.on_game_loop("follow path", cclosure)`. The closure carries `this` as a
  light userdata: no ownership. Each tick holds a `shared_from_this` temporary for that tick only.
- **Ending [C].** stop (0x17FB520), arrived (0x17F4360) and aborted (0x17F4270) all destroy the listener (0x17F4070).
  **None releases the callbacks, the Path or the vectors; only the destructor does.**
- **No native container [C].** `shared_ptr<FollowPath>` appears only in luabind wrappers. There is no Simulation list,
  per-entity map, Mob property, dm::Store or datastore; the Mob only gets MoveTo / TurnTo lambdas with a point.
- **So a FollowPath lives exactly as long as some Lua userdata holding it.** Its four callbacks are registry refs. They
  are GC roots for as long as the mover lives, so anything they reach stays alive.
- **Path [C].**
  - 0x58 bytes, made by make_shared; points `vector<Point3f>` at +0x08. It holds only weak refs.
  - OnSolved 0xB4D7E0 hands a copy to the Lua `solved_cb` and keeps one as the pathfinder's `solution` (one per
    pathfinder, released by its dtor 0xB381E0).
  - `combine` 0xB8D790 returns a new Path that the mover keeps at +0x40 [C].

## 4. The cycle: PATCH 53 `path_points_reuse`
ACE's `follow_path_action:run` (`monkey_patches/ace_follow_path_action.lua:129-134`) makes the mover and registers
`pursuing_changed_cb`. PATCH 53 replaces that run, line for line except its cache
(`stonehearth_expanded_ace_server.lua:5170-5179`, 92394b1):
```lua
local points_mover, mover_points   -- (PATCH 53: the mover's path points, read once per mover)
local pursuing_changed_cb = function()
   if self._mover then
      ...
      if points_mover == self._mover then points = mover_points ... else
         points = self._mover:get_path_points()
         points_mover, mover_points = self._mover, points          -- the closure now holds the mover
      end
...
self._mover = FollowPath(entity, speed, path) ... :set_pursuing_changed_cb(pursuing_changed_cb) ...
```
The cycle runs through the engine:

```
FollowPath+0xA0 (luabind::object: a registry ref, a GC root)
  -> pursuing_changed_cb
  -> upvalue points_mover
  -> the mover userdata
  -> shared_ptr<FollowPath>
  -> FollowPath
```

- The stock action's `stop` (`follow_path_action.lua:289-290`) does `self._mover:stop(); self._mover = nil`. That
  clears the action's reference, but **not the upvalue**.
- The callback fires once at the start of every walk, so **every mover that walked at least one step leaks**, together
  with:
  - its Path (+0x40);
  - its two vectors;
  - the Lua points table (`mover_points`);
  - everything the closure captures: `self` (the action instance), `ai`, `entity`, the ladder helper closure, and the
    other three callbacks' closures, which are roots of the same mover.
- **Without PATCH 53 (ACE as shipped)** the closure reaches the mover only through `self._mover`, and stop clears that.
  So the GC frees the mover once stop has run. That is the 0.04 MB/min of 11-19: movers whose stop never ran.
- **Why the offline test missed it.** `tools\luarun\tests\path_points_reuse_test.lua` fakes the mover as a Lua table
  that stores the callback in a field (`self.pursuing = f`). Lua's GC collects such cycles. The engine instead holds
  the callback from C++ in the registry, where the GC cannot see the cycle.

## 5. Fix
### F1 (recommended; exact; Lua, in PATCH 53): hold the mover weakly
```lua
local mover_ref = setmetatable({}, { __mode = 'v' })   -- PATCH 53: weak; the engine roots this callback (registry ref)
local mover_points
local pursuing_changed_cb = function()
   if self._mover then
      local points
      if mover_ref.m == self._mover then
         points = mover_points
         on_reuse(self._mover, points)
      else
         points = self._mover:get_path_points()
         mover_ref.m, mover_points = self._mover, points
      end
      ...
```
- **Identity.** The identity test compares the same userdata as today: `self._mover`, the one Lua stored. So the patch
  still reads each mover's points once, as it does now.
- **Collection.** After stop, `self._mover = nil` leaves the mover only in the weak table, so the GC collects the
  userdata. Its `__gc` drops the `shared_ptr` and `~FollowPath` unrefs the four callbacks. Then the closure, its
  `mover_points` (which does not reference the mover) and the action instance go too.
- **Risk: low.** It is a Lua change in our own mod, same answers. A weak table entry can only be cleared once the mover
  is unreachable, and then the callback can no longer run for it.
- **Test (offline, before the slot).** Extend `path_points_reuse_test.lua` with an engine-like fake: the mover is a
  `newproxy(true)` userdata whose callbacks live in a strong "REGISTRY" table, released only by the proxy's `__gc`.
  Then for each scenario: stop, `self._mover = nil`, `collectgarbage('collect')` twice, and the mover's `__gc` must
  have run.
  - It must **fail** with today's PATCH 53 (the leak reproduced) and **pass** with F1 and with PATCH 53 off.
  - Plus the existing A-D cases, unchanged.

### F0 (immediate, zero risk): PATCH 53 off by default
`mods.stonehearth.stonehearth_expanded_path_points_reuse` default 1 -> 0. That is ACE's own run, as before 11-21. It
costs only PATCH 53's CPU saving: one `get_path_points` table per step instead of per mover. **Beta 3 ships with the
leak**, so if Beta 4 cannot take F1 with its test, it should take F0.

### F2 (optional, native, defensive; not for Beta 4 without its check): release the callbacks at stop
After stop's listener destroy (0x17FB520), set +0x70 / +0x80 / +0x90 / +0xA0 to nil with the engine's own setter
0x17FA630. That breaks any such cycle, from any mod.
- Only stop qualifies. In the abort path the abort callback raises a Lua error (`ai:abort` -> `lua_error`) before the
  listener is destroyed, so clearing there would leave a ticking mover with no callbacks.
- Risk: a mover that is stopped and then started again would lose its callbacks. Before F2, scan stock / ACE / our
  mods for any stop -> start of the same mover. Not needed once F1 is in.

## 6. Measurement (one slot)
- **Offline first:** the extended `path_points_reuse_test.lua` (F1 fails-before / passes-after), `check_manifests`,
  the ACE span audit unchanged.
- **One run, the M1 setup with F1 merged:** 200 save, 1x, segment heap, `native_heap=256`, **40 min** (the growth is
  linear from minute 10).
  - Pass: the `FollowPath::start` chain (0xB290B0 / 0xB2E870) and the Path chains grow **<= ~0.1 MB/min**, against
    1.21 / 0.26 / 1.21. Use `tools\mem_attribution.ps1`, or the small grouping in section 2: the stacks below
    0x58cce0 by caller.
  - Read also:
    - private MB per minute and the Lua slab's live-after-GC slope (against M1's ~2.9 MB/min), to measure the Lua part
      this doc only estimates;
    - `path_points_reuse` stats lines (reused > 0: the patch still works);
    - 0 asserts / script errors.
- **Optional probe** (a dev mod, no behaviour change): wrap `_radiant.sim.FollowPath`'s constructor to put every mover
  in a weak-key table, and log the live count after a full `collectgarbage` every 5 min. It is bounded (~ walking
  hearthlings) with F1, and grows ~linearly with today's PATCH 53. That counts the leak directly.
- About 45 min of slot. It can share a run with other Beta 4 memory checks, since it reads its own stacks.

## 7. Open points
- The FollowPath objects themselves (0x130 B) show in no sampled stack. That size is inside luabind's pooled range
  (0x21-0x1FF), so their memory most likely appears as luabind pool chunk growth. The probe above would count them
  directly.
- The stack-1 rate implies ~50k leaked points a minute (1.21 MB / 24 B), i.e. on the order of a thousand movers a
  minute at 1x on the 200 save. The probe gives the real count.
- After an outside `ai:abort` the engine may not always run the action's Lua stop. That is the residual stock leak (the
  0.04 MB/min) and is not touched by F1.

## 8. F1 built (2026-11-28, branch path-points-weak, from main dfd258c)
**Code** (`mods/stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua`, PATCH 53, still on by default, still
exact):
- The pursuing callback keeps the mover in `points_ref = setmetatable({}, { __mode = 'v' })` instead of the strong
  `points_mover` upvalue.
- The identity test is the same: `points_ref.mover == self._mover`, the userdata Lua stored. So it still makes one
  `get_path_points` per mover.
- `mover_points` stays a plain upvalue: a table of points that does not reference the mover.

**Diagnostic:** `mods.stonehearth.stonehearth_expanded_mover_census = 1` (off by default; it follows the switch rule
of our mods).
- Every mover PATCH 53's run makes goes into a weak-key table. Every 5 min (real time) one line:
  `path_points_reuse: mover census: N alive of M made`.
- N counts the movers something still keeps alive. That includes ones already unreachable that the GC has not yet
  collected, so N lags a little.
- It sees only the movers of the patched run, so it needs PATCH 53 on. Cost: one table write per walk, one pass over
  the table per 5 min.

**Test** (`tools\luarun\tests\path_points_reuse_test.lua`, new section E):
- The engine-like mover is a `newproxy` userdata.
  - Its callbacks sit in a strong `REGISTRY[id]` until its `__gc`, as luabind registry refs in FollowPath+0x70..+0xA0
    do.
  - Its state is keyed by id, so the harness never holds the userdata.
- Six scenarios (walk, ladder, arrived at once, grid-location stop, abort, a second mover replacing the first). After
  run, the stock `stop` and two full collects, every mover's `__gc` must have run. Checked for:
  - ACE's run;
  - PATCH 53 mode 1 and mode 2, which must also make the same calls as ACE;
  - the census, which must report 0 alive of all made, and must be off by default.
- **Before the fix**, today's PATCH 53 fails E on both Lua DLLs:
  `E mode 1 walk: 1 of 1 movers never collected (a callback the engine roots keeps them alive)`. ACE's run passes.
- **With F1** sections A-E PASS on both Lua DLLs (`lua-5.1.5.dll`, `lua-5.1.5.original.dll`) with both ACE extracts
  (0.9.6.21b and the loaded 0.9.6.22): `E mode 1 / 2 ok (6 scenarios, 7 movers, all collected)`.
- The shared `aoc_fixes_regress.sh` already has the PATCH 53 line (`path_points_reuse_test`, same arguments). The whole
  regression was run from this branch on copies of both DLLs (results in the commit message).

**In-game check (one slot, ~45 min).** The M1 setup (200 save, 1x, segment heap, shipped defaults) on main + this
branch:
- switches `native_heap=256` (`-Set`) and `mods.stonehearth.stonehearth_expanded_mover_census = 1` (user_settings,
  run-only);
- a 40-min window.

Pass:
- the stacks below 0x58cce0 through `FollowPath::start` (0xB290B0 / 0xB2E870) and the Path constructor grow
  <= ~0.1 MB/min (M1: 1.21 / 0.26 / 1.21);
- the census's "alive" stays roughly flat while "made" grows;
- 0 asserts / script errors;
- `path_points_reuse` still reports reuse.

Read also the Lua slab live-after-GC slope against M1 (~2.9 MB/min).

## 9. In-game check: PASS (2026-11-28 09:04-09:45, run 20261128_090416)
Main 58d48f0 + this branch's ACE mod file (48264750; the dev copy's own file BAAA80FB restored and re-checked after),
hardened build (hook C7389D0D, Lua DLL 4D5BEEC9).
- Run settings: 200 save, 1x, segment-heap exe, player defaults (-Playtest + every packaging\features.player.ini key),
  `native_heap=256`, `mods.stonehearth.stonehearth_expanded_mover_census = 1` (run-only), 40-min window.
- 0 asserts, 0 unknown script errors, and PATCH 53 still reports reuse.

Window 10 -> 40 min:

| | M1 (20261127_221420, before) | F1 (20261128_090416) |
|---|---|---|
| all 0x58cce0 stacks | +2.69 MB/min | **+0.45 MB/min** |
| FollowPath::start vectors (+0x110, +0xF8) | +1.47 MB/min | **-0.05 MB/min** (1.5 -> 0.0 MB) |
| Path ctor chains | +1.21 MB/min | +0.50 MB/min |
| mover census | - | **alive 889 -> 253 while made 11,378 -> 69,997** |
| private MB | +17.38 MB/min | **+8.77 MB/min** |

- **The movers are freed now.** Their vectors and the Paths they held went with them.
- **What is left: 0.50 MB/min of A\* solution Paths** (OnSolved 0xB36AB0) with no mover copy. That is the older
  retention also seen on 11-19 (0.88 MB/min), most likely `solution` members of pathfinders that stay alive [I].
  A separate item, not PATCH 53.
- **The private-MB slope halved.** The builds of the two runs differ (M1 ran on the 11-27 evening build), so not all of
  the -8.6 MB/min is F1. The native vectors alone are -2.7 MB/min; the rest fits the Lua side and the luabind pool
  chunks the leaked movers pinned (FollowPath objects, their callbacks' closures, the action instances).

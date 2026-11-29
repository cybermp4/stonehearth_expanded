# CPU candidates found 2026-11-18 morning (static, from the best-config profile)

Source: native profile run 20261118_032204 (100 save, cube fix + destination memo + every fix on, `native_prof=3`,
482k server-thread samples), ranked with `tools\native_prof_names.ps1`, callers from the named decompile.

## 1. Resource manager: path canonicalization asks the file system on every call (~1.9 % of the server thread)
- About 1.8 % of all server samples end in `ntdll!NtQueryAttributesFile` (leaf `ntdll+166B70`). Self time sits in two
  boost::filesystem helpers that call `GetFileAttributesW`: `0x14B8A10` 1.12 % (under `canonical 0x14B3130`) and
  `0x14B8710` (status) 0.73 %.
- Chain: `boost::filesystem::relative 0x14B7BE0` (incl 1.91 %) -> `weakly_canonical 0x14B9420` -> `canonical` -> one file
  attribute query per path component. Only caller of `relative`: the wrapper `0x73D750`, called only by
  `str_stonehearth_726960` (incl 1.94 %): a path that does not start with `stonehearth/` or `radiant/` is joined with the
  resource root (`resource_manager+8`) and made relative to it.
- Callers of `0x726960`: `resources_expected_script_path_to_end_with_7165f0` (incl 1.68 %; Lua script path lookups),
  `resources_overriding_path_70fd10` (incl 1.28 %; resource lookups with mod overrides), `0x725640`, `0x72D860`.
- `0x7165F0` also takes the resource-manager mutex (`resource_manager+0x450`-area lock; the client/UI thread uses the
  same lock): pair `mtx_do_lock <- 0x7165F0` = 1.57 % of the server thread waiting.
- Fix idea (exact): memoize `0x726960` per (input path, root) on the server thread - mod files don't change during a
  session (dev hot-reload `enable_flush_and_load` would have to clear it). Bigger: a server-side cache in front of
  `0x7165F0` / `0x70FD10` keyed on the request string, which would also skip the mutex wait (roadmap section 4,
  "Resource manager mutex: 3.4 %"). Needs: the exact signatures/outputs of both (std::string out-params) and which Lua
  calls drive them (Lua sampler stacks of the same run).
- Expected gain: ~2 % (file checks) up to ~5 % with the mutex (100 save), more in phases with lots of AI thinking.

## 2. Entity region to world space, rebuilt on every call (1.32 % of the server thread incl, 100 save)
- `FUN_180696c70(out, ?, entity)`: takes an entity's region component (`0x1806262c0`), its mob transform (position
  `+0x1C0..+0x1D0`, facing rounded to 90 degrees), rotates + translates a copy (`0x18036f730` ...) and returns a new
  region. Called from `str_movement_helpers_b2b420` (pathfinding / movement helpers). In run 20261118_072707 it was the
  biggest allocator of 256 B - 1 KB blocks (2.5 GB in 12 min under `0x1802EC7A0 < translated < 0x180696C70`), i.e. a
  fresh region copy per call for entities that mostly don't move (items, structures).
- Idea: memo per (entity, region version, transform) -> world region, invalidated by the region's churn counter and
  the mob's transform. Needs the region version source (Region+0 churn) and the callers' lifetime rules for the
  returned region - a candidate, not a plan yet.

## 3. Known, owned elsewhere
- `AddOpenNode 0xB3B200` 4.9 % self / 14.1 % incl: A* hot loop, `re_astar_hotloop.md` item 9 (MT A* session).
- Heap: `_malloc_base` 1.9 % + `_free_base` 1.1 % + CachingAllocator 1.1 % self; memory section (allocation churn).
- `ntdll` leaves: `ZwDelayExecution` 7.5 % = idle sleep (not work); `NtWaitForAlertByThreadId` 3.6 % = lock waits
  (mostly the resource-manager mutex above).

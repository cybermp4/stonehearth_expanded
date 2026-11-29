# Save load time: where it goes and what to fix

Branch `load-time` (worktree `C:\Dev\StonehearthPerf-load`), 2026-11-18. The question: why does loading a big save take about
2 minutes? Saves: the 100-hearthling save `1794936544755` and the 200-hearthling save `1794936607895`, dev copy
`C:\Dev\Stonehearth` with ACE and the usual ~60 workshop mods. The branch adds the measuring tools and four load fixes (section 6), on by default since
2026-11-18 (user OK).

## 1. Summary

- A big save takes about **115 s** from the click to the game page: about **80 s of engine work** plus a fixed **35 s
  loading-screen timer** (stock `loading.html` waits 0.7 x the load time, at most 35 s, after the engine is done).
  The base game was 3-6 s slower in the two older single runs and the same within 1 s in the profiled runs (none of our
  fixes touch loading). **The 200 save loads as fast as the 100 save**: the cost is the mods,
  not the colony.
- The engine work is mostly done twice per load and partly three times per launch. The client and then the server
  each rebuild the one shared resource index, and each rebuild **SHA-256-hashes every mod** (about 2 GB). Then every mod's
  Lua init runs again for the new session, although it already ran for the title screen.
- On the server's critical path (200 save, click to `finished loading game`, 79 s): **25 s waiting for the shared
  ResourceManager lock** (first on the client's reload, then on the client's catalog build), **17 s Lua material-subset
  hashing**, **11 s path canonicalisation** (boost `canonical`, one file-system query per path component, per resource
  lookup), **7 s mod hashing**, 3 s reading the save. The client meanwhile spends 14 s on path canonicalisation (under that
  lock), 7 s hashing, and 33 s on idle-time Lua GC.
- Four fixes, all keeping identical results and helping the base game too (section 6): release the loading screen when
  the client is ready, cache path canonicalisation, exact fast material subsets, cache the mod hashes. **Measured in game
  (section 7): click to playable 126-128 s -> 41-43 s on the 100 and 200 saves, startup 51 s -> 27-28 s, 0 mismatches in
  the verify run.** All four are ON by default since 2026-11-18 (user OK).

## 2. Timeline of one load (game log, 70 past benchmark runs)

`tools\load_times.ps1` reads the milestones from every run folder that has a copy of the game log. Medians, seconds:

| save, build | runs | launch -> load request | request -> server `Loading save` | store load (`dm.store took`) | -> `finished loading game` | -> `Changed UI Screen after load` | **request -> UI screen** |
|---|---|---|---|---|---|---|---|
| 100, ours | 36 | 45.3 | 19.5 | 2.8 | 53.0 | 4.8 | **79.9** (74.8-96.7) |
| 100, base game | 1 | 48.1 | 20.6 | 3.1 | 57.3 | 4.9 | **85.9** |
| 200, ours | 33 | 44.8 | 19.3 | 3.0 | 53.9 | 5.3 | **81.4** (77.2-92.7) |
| 200, base game | 1 | 48.5 | 19.9 | 3.0 | 56.6 | 5.3 | **84.9** |

What the player sees is longer: after `Changed UI Screen after load` the loading screen waits another 35 s (section 3)
before the game UI is built. Example, run `20261118_095424` (100 save): request 09:55:07, finished 09:56:22, UI screen
09:56:27, navigation to the game page 09:57:02 (hook log `ui_host: navigate ... index.html`). That is **115 s** from the click
to the game page, of which 80 s is engine work and 35 s is the loading-screen timer.

Main facts:
- **The 200 save loads as fast as the 100 save.** The time does not scale with the colony. It is a fixed cost of the mods
  (resource index, Lua scripts, catalogs), not of the entities. The store itself (`dm.store`) takes only about 3 s.
- The base game was 3-6 s slower in these single runs (79.9 vs 85.9, 81.4 vs 84.9), but the profiled runs (section 4b)
  show the same time and the same profile for both builds, so this is run-to-run noise: none of our fixes touch loading.
- The server spends the load in two long steps of its main loop (hook `timeline.tsv`, every run the same shape):
  one `ProcessMessages` call of about 10 s (the load request), then one loop iteration of 63-72 s that none of the
  hooked loop phases (messages, tick, jobs, GC) sees: the load runs outside them.
- The same mod initialisation already ran once at startup for the title screen (launch -> load request: 45 s,
  the server logs `Modules have been modified by the user!`, catalog and ACE monkey patching before the menu). The load
  throws the title-screen Lua states away (hook `mem_timeline.tsv`: server Lua 1195 MB -> 0.7 MB, client 1158 -> 0.7 MB)
  and does it all again: the client reloads resources (+7 s), then the server (+17 s), then the Lua init.

## 3. The loading-screen timer (35 s of pure waiting)

Stock `stonehearth/ui/root/loading.html` (in `stonehearth.smod`, lines 197-246): once the client reports progress > 99 %,
the page counts one tick per second and calls `radiant:reload_browser` (which loads the game page) only when
`ticksAt100 > ticksSpentLoading * 0.7`. `ticksSpentLoading` counts seconds spent loading, capped at 50 (`MAX_TICKS_SPENT_LOADING`).
Every load longer than 50 s therefore waits **35 s** after the engine is done. The comment calls it "game warm up time".

What happens during those 35 s (run `20261118_095424`, hook `mem_timeline.tsv`, 10 s samples): the client builds the
render resources of the world (GL buffers 42 -> 11,413 -> 24,844, Horde resources 93 -> 5,425 -> 11,394). Both are flat from the
sample 11 s after `Changed UI Screen after load` onwards. The server is paused (0 game ticks, it only runs the idle GC).
So about **24 of the 35 s are pure waiting** with nothing left to build.

AOC (V-158, `ui/loading/loading.html` override) releases the page once an RPC confirms the player's town exists, plus a
few seconds of settling. It keeps the stock timer as the upper limit and claims "20-24 s faster".

## 4. The engine's load path (static RE of the decompile)

Full call chain with RVAs: side-session note `engine_load_path.md`. In short (RVAs, image base 0x180000000):

1. **Client thread**, `radiant:client:load_game` handler `0x225420` logs `loading save`, then `0x21D080` runs a full
   **ResourceManager reload #1** (`0x72B5A0`) and only then sends `radiant:server:restart` to the server. The
   ResourceManager is one process-wide object (`0x7189D0`, global `0x262A0B8`) shared by both threads, and the reload holds
   its recursive mutex (`ResMgr+0x450`) the whole time. That is the server's 10 s inside `ProcessMessages`: it waits on that
   lock (inferred), and the restart request only arrives after the reload anyway.
2. **Server thread**, `Step 0x76BD30`: after `ProcessMessages`, state 2 calls **`LoadGame 0x774710`**, the 63-72 s
   iteration. It runs `ShutdownGame 0x7841B0` (Lua `radiant:shut_down`, destroy all entities, clear the store, and an
   unconditional **ResourceManager reload #2**), creates a new store and a new server Lua host, logs `Loading save`,
   `require radiant.server`, then **`dm::Store::Load 0x408D60`** (protobuf, `server_state.bin`, about 3 s).
3. `GameLoaded 0x76CFA0`: terrain and nav grid, then **`ScriptHost::LoadGame 0xC61BF0`**, the Lua restore in this order:
   restore C++ components, datastore controllers, a full GC, **"Creating modules -- this will start up services"
   (`0xC596A0`: every mod's server init: ACE catalog, crafter_info, monkey patching, ...)**, restore on datastores,
   missing components, activate, post_activate, post_create, then `radiant:game_loaded` and `finished loading game`.
4. The client rebuilds its own Lua side (`0x2166A0`: client mods, the client ACE catalog) in parallel with step 3, then on
   the first update after the load creates the render entities of every object (`0x2156E0`) and logs
   `Changed UI Screen after load`.

**Every ResourceManager reload hashes every mod in full.** Per module (`0x7282A0`): a `.smod` is read whole into memory and
SHA-256'd (`0x70F3F0`: stonehearth.smod alone is 615 MB), a folder mod is walked and every file fed into one digest in 1 MB
reads (`0x70EB50`: the ACE folder is 887 MB in 26,395 files). With the workshop items that is roughly 1.5-2.3 GB per
reload, three times per launch-and-load (startup, reload #1, reload #2). The hash is used: it is compared with
`mod_checksums` (`Modules have been modified by the user!`), served to Lua (`radiant:discover_mods_and_version`,
`radiant:get_all_mods`) and written to every save's `server_metadata.json` (`"hash"` per mod). A fix must therefore return
the identical value (a cache keyed by size and modification time), never a constant. Each reload also empties the JSON cache,
so every JSON file is parsed and mixed in again by whichever thread asks first.

`error parsing json: (long) will truncate 10.9`: not a parse error. libjson's `as_int` (`0x2A5AC0` via `0x2C04C0`) warns
when a value with a fraction is read as an integer and truncates it (10.9 -> 10). Three lines per start, negligible cost; a
mod data quirk (candidate: `"ilevel": 10.9` in ACE `silver_shield.json`), not a load-time item.

## 4b. CPU profile of the load (both threads)

Runs (worktree build, `load_prof=90`, 2 ms sampling of the server and client threads with native and Lua stacks):

| run | save, build | result |
|---|---|---|
| `20261118_104636` | 100, ours | load fine; afterwards the known "UI stuck" state (558 DOM nodes, `jobConstants` missing) |
| `20261118_105300` | 200, ours | load fine; crashed about 8 s after the UI screen change (see "Profiler crash" below) |
| `20261118_105520` | 100, base game | crashed during the Lua restore (same cause) |
| `20261118_105704` | 200, base game | complete |

Seconds per cost bucket, from the click (`loading save`) to `finished loading game` (`tools\load_prof_buckets.ps1`;
each sample goes to the first matching bucket, seconds = share x window length):

| bucket | server, 200 ours | server, 200 base | server, 100 ours | client, 200 ours | client, 200 base |
|---|---|---|---|---|---|
| window | 78.7 s | 79.8 s | 66.9 s | 78.7 s | 79.8 s |
| **waiting on the ResourceManager lock** (`mtx_do_lock`) | **24.8** | **24.3** | **25.3** | 0.9 | 1.0 |
| **material subsets** (Lua: `material.lua` -> `radiant.util.hash_str` / `power_set`) | **16.9** | **18.2** | **16.2** | - | - |
| **path canonicalisation** (`boost::filesystem::relative/weakly_canonical/canonical`) | **10.8** | **10.8** | 5.1 | **14.3** | **13.8** |
| **mod hashing** (reload: `0x70EB50` / `0x70F3F0`, OpenSSL digest + file reads) | **6.8** | **6.8** | 6.8 | **6.6** | **6.5** |
| store load (`dm::Store::Load 0x408D60`) | 3.1 | 3.0 | 2.8 | - | - |
| JSON load + parse (`0x723D40` family) | 1.4 | 1.3 | 0.4 | 2.1 | 2.1 |
| reload rest (manifests, mixintos, overrides) | 0.6 | 0.6 | 0.6 | 0.9 | 0.8 |
| idle-time Lua GC (`0xC74010`) | 0.2 | 0.2 | 0.4 | 33.0 | 35.9 |
| rendering (Horde, GL driver) | - | - | - | 9.8 | 9.3 |
| other Lua | 7.1 | 7.0 | 3.5 | 3.6 | 3.2 |
| other native | 7.2 | 7.4 | 5.8 | 7.6 | 7.3 |

Base game and our build look the same: none of our fixes touch loading.

What the buckets are:
- **Lock waits (server, ~25 s).** The ResourceManager mutex `ResMgr+0x450` is one process-wide lock. Callers of the
  server's waits (`tools\load_prof_callers.ps1 -Frame '^mtx_do_lock$'`): 12 % of the window in `ProcessMessages`
  (`0x724860` from the RPC router: the client's reload #1, about 7-10 s), 18 % in the Lua restore (`require_script` /
  `0x7165F0` from `data_store_initializing_controller 0xAB3940`, about 14 s). In that second part the client builds its
  catalog (ACE `catalog_lib.lua:148` -> `resources.lua:28 load_json`), and each `load_json` holds the lock while the
  engine canonicalises paths and parses the file. The server's own Lua init waits for every one of those.
- **Material subsets (server, 16-18 s per load, 12.4 s more at startup).** Stock `stonehearth/components/material/material.lua`
  (`generate_subset_cache`) builds, for every distinct sorted tag list, the power set of its tags and hashes every subset
  string with `radiant.util.hash_str` (`radiant/lib/util.lua:75`: a Lua loop over every 3 bytes with `string.byte` and
  `math.fmod`). The ACE catalog service (`catalog_service.lua:108` -> `material.lua:33`) does this for every catalog entry
  on the server, at the title screen and again at every load. `util.lua:75` alone is 14.5 % self time of the server's Lua phase.
- **Path canonicalisation (server 11 s, client 14 s per load; client 15 s + server 4 s at startup).** Every one of the
  `NtQueryAttributesFile` calls (the top kernel leaf on both threads) comes from one chain:
  `0x726960` (resource path parsing, called by `overriding_path 0x70FD10`, `LookupJson 0x723D40`, `0x71ED20`,
  `require_script 0x7165F0`) -> `0x73D750` (wrapper) -> `boost::filesystem::relative 0x14B7BE0` -> `weakly_canonical 0x14B9420`
  -> `canonical 0x14B3130` -> one file-system query per path component, for both paths, on every resource lookup.
  AOC counted about 20 `ZwQueryAttributesFile` calls per entity file; this is where they come from.
- **Mod hashing (6.6 s client + 6.8 s server per load).** Reload #1 (client) and reload #2 (server) each hash all mods
  again (section 4). The server waits for the client's one.
- **Client idle-time GC (33-36 s).** While the server loads, the client renders the loading screen and fills every frame's
  spare time with Lua GC steps (`0xC74010`). It does not block the server on a 4+ core machine, but on the dual-core
  minimum spec it competes with the server thread (and CEF) for the second core.

After the engine reports 100 % (base 200 run, client timeline in `load_report.txt`): the client applies the world update
(`end_update 0x21B6E0`, render entity creation `0xBB3BF0`, message processing) for about 8 s after
`Changed UI Screen after load`, then renders steadily (Horde `render_scene` about 50 %, the same profile as in play). The
stock loading screen releases about 27 s after that.

The 200 save is not slower than the 100 save because none of the big buckets depend on the number of entities: they
depend on the number of mods, catalog entries and material tag lists.

**Profiler crash (cause confirmed, fixed, not yet re-tested in game).** The first version read the frozen thread's Lua
stack with `lua_getinfo`, whose `currentpc()` writes `ci->savedpc = L->savedpc`. A thread frozen inside `luaD_poscall`
(after `L->ci--`, before `L->savedpc` is restored) then resumes its caller at the callee's pc. Evidence:
- Dumps (`%LOCALAPPDATA%\CrashDumps\Stonehearth.exe.32356.dmp`, `.26288.dmp`, read with `tools\dumpthreads\dumpthreads.cpp`):
  - 32356 (200 ours): CLIENT thread 19404, our `lua-5.1.5.dll+0x1E44B` in `luaV_execute`: `OP_SETUPVAL` with upvalue index
    435 (Lua 5.1 allows at most 60), so the instruction word is not valid bytecode for any function. `uv->v` is NULL, so
    the write faults at 0.
  - 26288 (100 base): SERVER thread 31616, original dll `+0x1CAA8`, the same handler pattern for `OP_GETUPVAL`:
    `GETUPVAL 4 1` (instruction 0x800104) on a closure with fewer than 2 upvalues, so it reads a garbage UpVal at 0xC.
  - Both mean the pc does not belong to the running closure.
  - The profiler thread was asleep in `Sleep` in both dumps. That is expected: the bad write happens during an earlier
    sample, and the crash comes after the thread resumes.
  - The minidumps contain no heap, so `ci->savedpc` itself cannot be read.
  - None of the 8 older crash dumps without the profiler has this signature.
- Offline repro (`tools\dumpthreads\race_repro.cpp`, no game): thread A runs Lua calls; thread B suspends it, walks its
  stack and resumes it.
  - With `lua_getinfo`: 2,301 (our dll) and 1,113 (original dll) impossible `attempt to perform arithmetic on a nil value`
    errors in 20 s.
  - With the read-only CallInfo walk that `lp_lua_seh` now uses: 0 errors in about 600,000 samples. Plain suspend and
    resume: also 0.

## 5. What AOC does for load time

Read-only review of AOC 0.97.1 (notes: side-session note `aoc_load_time.md`). By AOC's own numbers on its test saves
(38 s load, 21 s game start):

| AOC fix | What | AOC's claim | Applies to |
|---|---|---|---|
| V-158 | loading screen released when the town exists, not after the 35 s timer | 20-24 s | vanilla + ACE |
| V-1124 | finished catalog stored in `saved_objects`, keyed by the engine's per-mod content hash; replayed on the next start (both VMs) | 11 s of a 38 s load, 11 s of a 21 s start | ACE only, single player |
| V-785 / V-790 | catalog build resolves manifest aliases without the native `convert_to_canonical_path`; skips non-entity aliases | 4.5 s / 1.4 s (before V-1124) | ACE only |
| V-1125 / V-1130 / V-789 / V-788 / V-529 / V-1126 | recipe, game-master node and crafter files from a record; material subset hashes built incrementally | about 2-5 s together | ACE only, mostly single player |
| V-902, V-252 | entity restore: attribute cascade once in dependency order; no `get_json` per unit | not measured | ACE |
| V-801, V-872, V-1118, V-075, V-150 | work moved to after the load (shop paths, character sheet, terrain palette, save list, template list) | moves cost, does not save it | mixed |

AOC also adds cost: it holds every menu load 1.45 s for a music fade, and requires about 650 patch modules at every
session start (never measured). Its record-based fixes are Lua-side, ACE-specific and switched off in multiplayer.
AOC's notes also say that each entity file costs about 20 `ZwQueryAttributesFile` calls in `convert_to_canonical_path`
and that the client catalog is on the critical path because the server waits on the resource lock.

## 6. Fix candidates (ranked by time saved per load, 200 save)

The savings are estimates from the buckets above. They overlap through the lock (a faster client catalog also shortens
the server's waits), so they do not add up exactly. All four keep the game's results identical, and all four help the
base game and every mod set, not only ACE.

| # | fix | where | expected saving | risk |
|---|---|---|---|---|
| 1 | **Release the loading screen when the client has caught up**, not after the fixed 0.7 x load time (max 35 s) | UI: `stonehearth/ui/root/loading.html`, shipped in our smod patch | **20-27 s of what the player waits** (engine time unchanged) | low: the game is paused, the stock timer stays as the upper limit |
| 2 | **Cache path canonicalisation**: memo of `0x73D750` (`boost::filesystem::relative`) keyed by (path, base), emptied on every `ResourceManager::Reload 0x72B5A0` | hook | server 11 s + most of its 14 s lock wait in the Lua restore -> **about 15-20 s per load**; up to 15 s of client work at startup (client catalog); also faster `convert_to_canonical_path` in play | low-medium: a junction or symlink changed during a session would be missed; verify mode compares every hit with the engine's own result |
| 3 | **Exact fast material subsets**: same keys, less work: each subset string is built once from its parent subset and its hash continues from the parent's state (own implementation in `material.lua`, written from the stock code; AOC's V-529 is described as doing something similar, but no AOC code was used) | smod patch | **about 13-16 s per load** and about 10 s at startup (server, critical path) | low: verify mode compares every key with the stock code |
| 4 | **Mod hash cache**: `0x70F3F0` (.smod) / `0x70EB50` (folder) return the cached hash when size and modification time (and, for folders, the file listing) are unchanged; persisted to a small file | hook | **about 13 s per load** (client reload #1, which the server waits for, plus server reload #2); several seconds at startup | low: same value as the engine computes; the only miss is an edit that keeps size and modification time |

Smaller or later items:
- **One reload instead of two.** Reload #1 (client, `0x21D080`) and reload #2 (server, `ShutdownGame 0x7841B0`) rebuild
  the same shared ResourceManager back to back. After fix 4, a reload costs about 2-3 s, so skipping one saves only that,
  and the reload semantics (saved mod list, hot-loaded manifests) need a play test. Low priority.
- **Client idle GC during the load** (33-36 s of a core). It matters only on a dual-core machine. A lower GC budget for
  the client while it is in the loading state would free that core for the server. Measure on a 2-core affinity run first.
- **JSON parsing under the lock**: `LookupJson 0x7238D0` parses a cache miss while holding `ResMgr+0x450`. After fix 2
  this is about 2 s per thread, so it is not worth an engine change now.
- `error parsing json: (long) will truncate`: no time cost (section 4).

### The loading screen: what to do instead of AOC's V-158

AOC asks the server once a second whether the player's town exists, then waits 3 s and the music fade. The town exists as
soon as the server has loaded, so this is effectively "a fixed 5-9 s after 100 %". On AOC's small test save that is enough.
On our saves the client is still applying the world update for about 8 s after 100 %, so the game page (and its UI boot)
would start while the client thread is busy. That costs no correctness (the game is paused), but the first seconds would
stutter and the page boot would compete with the update. It also needs a server-side call handler.

Better: the loading page asks the CLIENT. After progress 100 it sends a trivial request to the client every 250 ms and
releases once 2-3 replies in a row come back within about 100 ms (the client thread is no longer busy), with a minimum of
about 2 s after 100 % and the stock timer as the upper limit. No server code, works for the base game and any mod set,
and adapts to the save size. To check first: that these requests are answered on the client thread between frames (the
hook's client job-queue drain suggests so), and the reply times during the 8 s update window. One run then compares the
time to the game page and the first in-game frame times with stock. If AOC is installed, its own `loading.html`
override wins, so there is no conflict.

## 7. Results: the four fixes in the game (2026-11-18, 12:12-12:26)

Branch build 208d3d2 (main 9417d94 merged). Smods built from the branch's `patches\smod` (main's patches + `material.lua` +
`loading.html`). One run each with `bench_run.ps1` (5 s settle, 20 s measure; only the load counts). Batch log
`runs\_load_fix_batch.log`, rows in `runs\load_results.tsv`.
- **Verify run** `20261118_121251`: `mod_hash_cache=2`, `canon_memo=2`, `stonehearth_expanded_fast_material=2`. Results:
  - mod hashes: 113 cache misses at startup (filling the cache), then **152 verified, 0 mismatches**;
  - canonical paths: **0 mismatches** (14,717 hits checked by the start of the load's first reload; a mismatch logs a line
    of its own, and there was none);
  - material subsets: **2,500 tag lists verified in game, 0 mismatches**;
  - no asserts, no Lua script errors.

Seconds, from the game log (`tools\load_times.ps1`). "Click -> game page" uses `bench_run`'s UI-ready poll (3 s
resolution, DOM >= 5,000 nodes):

| run | build | launch -> load request | click -> server `Loading save` | store load | Lua restore | -> UI screen | click -> UI screen | **click -> game page** |
|---|---|---|---|---|---|---|---|---|
| `20261118_122301` base_100 | base game | 50.7 | 20.2 | 3.0 | 58.9 | 5.1 | 87.1 | **128** |
| `20261118_121559` nofix_100 | ours, fixes off | 51.0 | 20.4 | 3.1 | 56.9 | 5.1 | 85.5 | **126** |
| `20261118_121929` fix_100 | ours, all four fixes on | **27.1** | **3.1** | 3.2 | **21.0** | 5.0 | **32.4** | **41** |
| `20261118_122115` fix_200 | ours, all four fixes on | **28.0** | **3.0** | 3.3 | **22.3** | 5.5 | **34.2** | **43** |

- **Click to playable: 126-128 s -> 41-43 s (-67 %).** The engine part (click -> UI screen) went from 85-87 s to
  32-34 s, and the loading screen now releases 3.8-4.1 s after 100 % instead of 35 s. The release record shows the client
  answering slowly at first (650-1,020 ms), then within 2-19 ms, so the probe does wait for the client.
- **Startup (launch -> title screen auto-load): 51 s -> 27-28 s**, mostly from the cached mod hashes (the cache file is
  read at the first reload) and the path memo. The material fix also helps here, because the title screen builds the
  catalog too.
- The request -> `Loading save` step (the two ResourceManager reloads) went from 20 s to 3 s.
- Memory: peak private bytes 6.37 GB with the fixes vs 6.43 GB without (100 save); the path memo holds about 9 MB.
- No asserts or Lua script errors in any run. The ticks/s figures of these runs (20 s windows) say nothing about speed.

Switches (all ON by default since 2026-11-18, user OK; `bench_run -Vanilla` turns the hook ones off and uses the original smods):

| fix | switch | where |
|---|---|---|
| mod hash cache | `mod_hash_cache=1` (default; 0 = off, 2 = verify) | `native\features.ini` (hook) |
| path memo | `canon_memo=1` (default; 0 = off, 2 = verify) | `native\features.ini` (hook) |
| fast material subsets | on unless `"stonehearth_expanded_fast_material" : 0` (2 = verify) | `user_settings.json` -> `mods.stonehearth`; needs the smods built from this branch's `patches\smod` |
| loading screen release | on unless `"stonehearth_expanded_loading_release" : 0` | `user_settings.json` -> `mods.stonehearth`; same smods |

`bench_run.ps1 -StonehearthMods "stonehearth_expanded_fast_material=1,stonehearth_expanded_loading_release=1"` sets the two user_settings switches for
one run and restores the file afterwards (with the defaults on, it is only needed for 0 = off or 2 = verify).

## Tools

- `native\hook\load_prof.h` (feature `load_prof=N`): from hook init until N s after the first game tick, samples the server
  and client threads (always) and any other thread using >= 50 ms CPU per second, every 2 ms: native stack (own .pdata walk,
  every loaded module) plus the Lua stack of the thread's last `lua_State` when the stack is inside the Lua dll. Writes
  `load_threads.tsv` (per-thread CPU per second), `load_samples.tsv`, `load_stacks.tsv`, `load_lua.tsv`, `load_modules.tsv`.
- `tools\load_prof_report.ps1 -RunDir <run>`: phases from the game log, per phase and thread CPU, top engine functions
  (inclusive and self), top Lua functions/files, a pruned top-down call tree, and 5 s timelines of the server and client
  threads (wait share, most specific busy functions, top Lua file).
- `tools\load_prof_buckets.ps1 -RunDir <run> -From hh:mm:ss.f -To hh:mm:ss.f`: the cost-bucket table of section 4b.
- `tools\load_prof_callers.ps1 -RunDir <run> -Frame <regex>`: which callers lead to a function (e.g. `ntdll\+166B70` =
  `NtQueryAttributesFile`, `^mtx_do_lock$`).
- `tools\load_times.ps1`: load milestones of every run folder (table in section 2).
- `tools\bench_run.ps1 -ResultsFile <tsv>`: keeps load-profile runs out of `runs\bench_results.tsv`.
- `tools\dumpthreads\dumpthreads.cpp`: minidump reader that lists every thread with its RIP and stack candidates, plus
  the exception registers. `tools\dumpthreads\race_repro.cpp`: offline test of reading a frozen thread's Lua stack.
  Build both with `cl /O2 /EHa`.

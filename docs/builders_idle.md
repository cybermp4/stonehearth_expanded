# Idle builders and removed ladders (roadmap section 10) - 2026-11-18

Status: code analysis done, in-game evidence pending (probe `mods\stonehearth_expanded_buildprobe` rides along in the combined
100 / 200 runs). Nothing here changes behaviour yet; every fix below needs the user's play test before it is on.
Sources: stock 1.1.0.949 (`stonehearth.smod`), ACE 0.9.6.21b, AOC 0.97.1 notes (read only, `references\aoc.zip`).

## How a builder picks work (ACE `fabricate_chunk_action.lua`)
A building is split into chunks. A builder's decision runs in this order, and a failure anywhere throws the whole
decision away (the chunk it tried is skipped on the next try, or after 5 s by a failsafe timer):
1. **find chunk** - item finder: the nearest reachable chunk of the player that advertises standing spots;
2. **material** - one material of that chunk, picked at random weighted by what the chunk still needs;
3. **material banked** (ACE) - wait until exactly that material is stored at the building;
4. **path** to the chunk (A*, time-sliced);
5. **work permit** - the chunk takes at most ceil(blocks placeable now / 8) builders;
6. walk there, place blocks (walls: one column per trip; volumes: within 3 blocks).

## Candidate causes of "standing idle while another places a block"
| # | cause | kind | evidence so far |
|---|---|---|---|
| A | **Permit reap timer restarted by every builder who steps off** (`chunk_permits.lua:75-83`): one shared 0.75 s timer per chunk, destroyed and re-created on each `release`, and the reap frees ALL stepped-off spots at once. While builders keep stepping off a busy chunk, spots freed long ago stay blocked, and waiting builders are refused (step 5) and go idle. | stock bug | code; AOC v929 fixes it ("another builder stepping off later no longer extends that wait"). Probe measures `held_until_reaped` and `denied_only_held`. |
| B | Few builders per chunk: ceil(volume / 8); a wall's current rows often allow 1-2 | stock rule | AOC v914 (1 per 4 blocks) "made no difference" in their build test |
| C | Walls are built one column per trip, then the builder searches again (steps 1-5) | stock rule | AOC v918: 3.6 instead of 2.0 blocks per trip |
| D | Material wait: the randomly picked material is not banked yet, so the builder waits up to 5 s, then drops the chunk even if another of its materials is banked | ACE rule | code; probe logs idle builders at `mat_wait` with `NOTbanked` |
| E | Builders cross to another building whose free spots others will take first (63 % of such trips laid nothing in AOC's test) | ACE rule | AOC v910_far_fix |
| F | Lag: steps 1 / 4 take seconds under load (A* time-sliced, job phase over its deadline) | load | probe histograms `find_chunk`, `path` (real seconds); 100 vs 200 save |
Dead code noticed: the "evict a farther builder" path never stops anyone (`self._started` is never set in the vanilla or
ACE fabricate action), so an evicting builder just joins over the cap (AOC v907 changes the comparison).

How the probe tells them apart (snapshot every 10 s, histograms every 60 s, game log category `stonehearth_expanded_buildprobe`):
idle builders at `permit_denied` with `denied_only_held` > 0 and long `held_until_reaped` -> A; at `permit_denied` on
chunks without held spots -> B; at `mat_wait ... NOTbanked` -> D; at `find_chunk` / `path` for seconds with free slots
(`used < slots`) -> F.

## Evidence: combined run 20261118_111946 (100 save, 15 min, probe riding along)
81 builders; 94 snapshots (every 10 s); on average ~5 builders idle in a snapshot that had any (max 23).
| measure | value | reads as |
|---|---|---|
| permit denied / granted | **13,713 / 5,453** | chunks are usually at their builder cap (B): a builder is refused, drops the chunk (21,181 rejects) and searches again |
| denials only because of stepped-off builders' held spots | 53 of 13,713 | cause A is minor here |
| held spot until freed (`held_until_reaped`) | avg 0.05 s, max 0.5 s (3,062) | the shared-timer extension (A) does not build up in this save |
| idle builders by stage (all snapshots) | find_chunk 185 (avg 0.7 s), path 61 (1.1 s), mat_wait 36 (**7.3 s**, all NOT banked), stopped 41, permit 2 | most idle time is the search loop; the long waits are ACE's material wait (D) |
| `find_chunk` time (27,783 searches) | avg 0.24 s; 1,728 at 1-2 s, 332 at 2-5 s, 89 at 5-14 s | lag (F) on ~1.5 % of searches |
| `path` time (19,166) | avg 0.21 s; 341 at 2-5 s | lag (F) |
| material wait (26,462) | 26,216 immediate, 1,567 waited (149 for 2-5 s) | D: few but long |
| scaffolding ladders | 533 recomputes: 617 kept, 249 dropped, 350 new; **267 standing building ladders torn down** | ladder churn exists (ladder_keep would address it) |
| "confused" back-offs | 3 (abort reasons are compiled out of the engine) | negligible |
Conclusion for this save: builders idle mainly because of the game's rules (B: builder cap per chunk -> refuse /
reject / search again; D: ACE waits for one specific material), with lag (F) stretching a small share of searches to
seconds. The stock reap-timer bug (A) is real but small here, so `permit_reap` alone will not change much. Not yet
measured on the 200 save.

## Evidence: final combined runs (all switches incl. ai_rp=1, probe riding along)
| | 100 save (131447) | 200 save (123634) | 200 save, 4 A* workers (125708) |
|---|---|---|---|
| builders / idle per snapshot (avg, max) | 81 / 3.8, 25 | 180 / **61.2, 166** | 180 / 49.8, 160 |
| builder spots (slots) / used, avg | 33.3 / 16.0 | 30.4 / 15.8 | 30.5 / 18.9 |
| snapshots with >= 10 idle AND free spots | 1 of 69 | **41 of 89** | 37 of 88 |
| permit denied / granted | 15,800 / 5,588 | **26,124 / 4,901** | 23,620 / 4,882 |
| denials only from held spots (cause A) | 80 | 177 | 93 |
| `find_chunk` avg (tail) | 0.24 s (2,441 >= 1 s) | **0.65 s** (10,631 >= 1 s, max 65 s) | 0.59 s (9,350 >= 1 s) |
| `path` avg (tail) | 0.16 s | 0.37 s (3,471 >= 1 s) | 0.47 s (3,964 >= 1 s) |
| think -> run avg | 0.20 s | 0.88 s | 0.72 s |
| sampled idle builders by stage | find 138, path 47, mat 20 | **path 501, find 382**, mat 73 | path 448, find 427, mat 79 |
| standing building ladders torn down | 292 | 236 | 240 |
Reading: on the 100 save builders are rarely idle. On the 200 save a third of the builders stand idle at any moment,
and in half of the snapshots ten or more are idle while pieces still have free spots. The building offers only ~30
builder spots for 180 builders (B), and the builders who try go round the decision loop: find a piece (0.65 s average,
seconds under load), path to it, and then 5 of 6 are refused because the piece is full, so they start over. Idle
builders are caught in that loop (path / find stages), i.e. B amplified by lag (F): every refused attempt costs an
item search and an A* search. Cause A (reap timer) is under 1 % of the denials; D (stone not delivered yet) is small.
Next fix, built (`skip_full_chunks`, below): check right after a piece is found whether this builder could get a spot
at all, before the material wait and the path search.

## Fix `skip_full_chunks` (ACE, behaviour change: play test first; in stonehearth_expanded_acefix PATCH 7 since 2026-11-19)
**Moved 2026-11-19** from stonehearth_expanded_buildfix to stonehearth_expanded_acefix (user rule: every ACE-specific change in that one mod;
nothing ACE-specific baked into stonehearth.smod). Switch now: `mods.stonehearth.stonehearth_expanded_skip_full_chunks = 1`. Same check,
same offline results (skip_full_chunks_test.lua: 47,710 of 200,000 cases skipped, 0 that a path would get; 50,000 found
callbacks 0 bad). Text below describes the buildfix version.
Written from the stock / ACE files and the probe data only. The chunk finder's found callback (ACE
`fabricate_chunk_action.lua:37-100`, copied verbatim except the marked lines) first asks the chunk the stock permit
question (`can_acquire_permit`) with the shortest path this builder could possibly have: the straight-line distance
from where it stands to the chunk's adjacent region, minus 2 blocks. The engine's `Path::get_path_length` sums the
straight steps of the path, so no real path is shorter, and the stock answer only gets harder with a longer path: a
"no" means stock would refuse the permit after the material wait and the path search too (given the same permits). The
chunk is then skipped without side effects (not marked as found), the finder goes on to the next chunk, and the chunk
is offered again when a spot frees (chunk_permits triggers a lease-release "reconsider"). Chunks below the cap, the
builder's own permit, and builders that could still win the stock "much closer than the nearest builder" rule go
through unchanged. What changes: the decision is taken at find time, so a spot freed during the seconds of material
wait / path search is not waited for, and builders go to the next piece with room instead.
Offline test `tools\luarun\tests\skip_full_chunks_test.lua`: A) 200,000 random permit states / positions / regions /
paths with the real stock `chunk_permits.lua`: 47,710 skipped, 190,840 paths checked, **0 that would have got the
permit**; 99 % of the attempts stock refuses for the shortest path are caught before the path search. B) the real ACE
file patched through the mod vs unpatched: 38,017 found callbacks identical to stock, 11,983 skipped without side
effects, 0 bad, 0 errors. Switch: `mods.stonehearth_expanded_buildfix.skip_full_chunks = false`. Log lines: `skip_full_chunks:
installed (N through stonehearth_expanded_acefix's hook, N own copy)`, `... patched code is running`, a counter line every 2,000 skips.

**First play test (2026-11-18, 200 save): it stood down** (`skip_full_chunks: NOT installed (FabricateChunk is not the
ACE 0.9.6.21b one)`). Our own `stonehearth_expanded_acefix` (PATCH 4, `fabricate_chunk_once`, always deployed in the dev copy) already
replaces the same ACE function at ACE's required_loaded, so the span guard saw that mod's function and correctly refused
to overwrite it; the offline test had not loaded stonehearth_expanded_acefix. Fix: stonehearth_expanded_acefix's found callback now asks an optional
class hook `_stonehearth_expanded_skip_chunk(action, chunk, entity)` right after its found-chunk check (nil unless stonehearth_expanded_buildfix sets
it, so stonehearth_expanded_acefix alone behaves exactly as before; `_stonehearth_expanded_skip_hook = true` marks the version that has it).
skip_full_chunks sets only that hook when stonehearth_expanded_acefix patched the class, and keeps its own verbatim copy for a plain ACE.
Same check, same counters. Offline test part C (real stonehearth_expanded_acefix loaded): install goes through the hook; stonehearth_expanded_acefix
without the hook = stock for a found chunk; with it, 50,000 found callbacks give exactly the own copy's answers (38,172
taken, 11,828 skipped), a skipped chunk leaves stonehearth_expanded_acefix's think-once flag unset, 0 bad, 0 errors. Needs the new
stonehearth_expanded_acefix deployed in the dev copy for the second play test.

## Ladder removed while still needed (second section-10 item)
`scaffolding.lua:290-345` `_update_required_ladders` runs after every change of the scaffolding's collision shape (every
block placed on it, debounced by a 0 ms real-time timer): it destroys ALL of the scaffolding's ladder requests
(`_clear_ladders`) and requests new ladders at the low corner of each top section. When a section grows or splits, its
corner moves: the ladder in use loses its last request and is torn down, and a new one is ordered a block or two away.
A builder up on the scaffolding is then stranded until the new ladder stands ("stuck builders ... remove a ladder they
still need"). AOC v913 keeps a ladder that still reaches the top of its section. Separate cause from the idle builders
(it is shape bookkeeping, not work assignment), but it adds idle time on the same buildings.

## Walled-in builders (user request 2026-11-18: "hearthlings building and deleting temporary ladders if they become
## stuck mid build ... where a window will be placed later ... in the U gap")
The game never frees a hearthling that stands on a VALID spot it cannot leave: `check_stuck_when_idle_action.lua` /
`physics_service.lua:129-200` only "unstick" an entity standing INSIDE something (bump up or fall), and only every 1-2 game
hours while idle. A builder in the gap left for a window (wall on both sides, a drop of 2+ blocks in front and behind)
stands there until something else changes. Nothing in vanilla or ACE builds a ladder for it (AOC V-906 does after an
hour without a way home).

Fix `trapped_ladder` (stonehearth_expanded_buildfix, NEW behaviour, play test first): every 10 s of game time (real time at 1x; the check stands still while paused, pre-beta review 2026-11-22), each citizen that has not
moved since the last check gets a small walk test (flood fill over spots it can step to, up / down at most one block,
stop at 12 spots or at any ladder in reach). Walled in after 2 checks at the same spot (idle; 6 checks = a minute for a
hearthling showing another status) -> a `common`-category ladder request in the free column next to it with the top
rung one block below its feet (shortest such column; walls rule out the sides of a window gap). The ladder can be built
from its top, so the walled-in hearthling builds it downwards itself; any worker can also build it from the ground.
When the hearthling stands off the ladder column below the spot or 3+ blocks away (or after a game day), the request is
released and the ladder builder takes the ladder down. Requests live in the mod's saved variables (survive save /
load). Offline test `tools\luarun\tests\trapped_ladder_test.lua`: window gap -> one ladder in front of / behind the gap,
top one below the feet; released after leaving; none on open ground or with a ladder in reach; busy hearthling after a
minute; timeout.

Pre-beta review changes (2026-11-22, `prebeta_review_lua.md` items 4 and 5; branch trapped-ladder-fix):
- **Game time, not real time (item 5):** the check runs on radiant's game-state clock
  (`radiant.gamestate.set_interval`, 10 s; `radiant/server.lua:83-91`: 1000 ms per real second at 1x, faster at
  higher speeds, stopped while paused).
  - Before, the check ran on the real-time clock, so a pause of a minute or more counted as "standing still". A
    builder working in place in a small walled-in spot then got a ladder it did not need.
  - At 1x the check runs as often as before. At higher speeds the thresholds (2 checks idle, 6 checks busy) are
    reached in the same game time.
- **No rescue ladder stays for good (item 4).** The rescue's request is a stock
  `stonehearth:build:ladder_builder:destructor`, kept in the ladder builder's own saved handles. Stock has nothing that
  reaps an orphaned request. Three changes:
  - **The fix does not run in a session** (switched off, AOC installed, `get_ladder_base` missing): the rescues an
    earlier session saved are released at `radiant:game_loaded`, with a log line "released N rescue ladder
    request(s) saved by an earlier session (why)". The store is only read, never created.
  - **A rescue on a fresh ladder is `user_removable`:**
    - "fresh" means no ladder builder stands at its base yet (`ladder_manager._sv.ladder_builders[base]`);
    - the ladder then has the stock "Remove ladder" command, also in a game without our code (Play stock, an older
      save);
    - a ladder that already stands at the base (a building's, a player's) gets a plain request, as before, so its own
      user extension is never replaced (stock `add_point` asserts / releases there).
    - When the fix releases such a rescue, it undoes the user extension first: the field is cleared, and the Remove
      command too if another request still holds the ladder.
    - So the ladder ends exactly as after a plain request's release: torn down from the bottom, without the "removed
      by a player" overlay (`user_requested_removal` untouched).
  - **The player removes the rescue ladder:** the stock command destroys the request, so the fix sees a request
    without a builder. It drops the rescue and requests no new ladder for that hearthling until it has moved (runtime
    only).
- **Offline:** `trapped_ladder_test.lua` now models the stock ladder manager / builder / request handle. It covers the
  5 original cases and the new 6-9 (pause, user_removable and its release, player removal, release at load / kept
  when on / nothing created), on both Lua DLLs.
  - Mutations, each caught: `rt` (real-time clock), `no_standdown`, `no_user_clear`, `no_hold`, `always_user`.
  - `buildfix_bake_test.lua` stubs the game-state clock (one check timer on it, none on real time).
  - All other buildfix tests pass on both DLLs: builder_cap, permit_reap, ladder_keep, path_restart_scaled,
    unveil_when_clear, chunk_batch, speed_scaled_waits, skip_full_chunks.

Cheaper flood, same decisions (2026-11-22; branch trapped-ladder-cheap):
- **Why:** the scaling study (`docs\scaling_study.md`, scale_*_4x on main d7f4224) measured trapped_ladder growing
  faster than the town: 4x 0.16 / 0.47 / 1.02 / 1.81 ms per tick at 105 / 205 / 305 / 405 citizens (k 1.77).
  - The cause: every citizen standing still for two checks is flooded again at every check. A starved A* leaves more
    of them standing.
  - The 405 run's profile (`runs\20261122_112435\lua_funcs_all.tsv`): `trapped_area` 8.4 s (the walk and its
    standable checks), `has_ladder_at` 5.8 s (an entity query per probed point), `key` 1.1 s (string keys).
- **What changed** (`trapped_area`; the result is exactly the first version's, all checks are queries of the same
  moment):
  - **No ladder queries in a big area.** The walk runs on standable checks alone. A walk that passes 12 spots is "not
    trapped" whatever ladders are near, so it makes no entity query. Only a walk that ends small then asks for a
    ladder at its probed points (each once). The first version asked at every probe while walking.
  - **A witness instead of a new walk.** A walk that passed 12 spots keeps how it found its first 12: the spot each
    was found from, the direction and the level. At the next check from the same spot, that is checked again: the
    levels tried before are still not standable, and the found level still is.
    - If it holds, the walk would find the same spots again (each from an earlier one, by the same first standable
      level), so it would pass 12 again: "not trapped".
    - Otherwise a full walk runs. The witness lives in the watch record, so it ends when the hearthling moves.
  - **Numeric spot keys** instead of strings, and **one scratch point** for the probes instead of a `Point3` per
    probe.
- **Effect, offline (open ground, a hearthling standing still):** 20 standable + 20 entity queries per check before,
  12.1 standable + 0 entity queries now. Fewer allocations and no string keys as well. The in-game number comes with the
  next scaling or benchmark run.
- **Why not a per-spot cache that is invalidated on world changes (the first idea):**
  - Standability changes without any event Lua could follow: doors, placed items, building chunks being filled,
    scaffolding coming and going, ladders, terrain edits. Stock Lua has no server-side terrain or collision change
    event, so such a cache could not be exact.
  - The engine itself knows: its nav-grid tiles are re-marked on every collision change (the hook already sees these
    tile notifications for `sensor_tile_skip`). A native per-tile change counter exposed to Lua would allow an exact
    skip: no walk at all while the tiles around a spot are unchanged.
  - That is native work (hook + verify mode), so it is proposed as a follow-up, not built here.
- **Offline:** `trapped_ladder_test.lua` sections 10-11.
  - 10: the first version's flood, re-typed as the reference, against the new one. 3,000 random multi-level worlds
    with ladders; 1- and 2-high entities (with 1-high, the step up and the step down can both be standable). A fresh
    walk, then 12 checks while blocks and ladders change near the standing hearthling, the witness kept. All 39,000
    results are equal, 32,172 of them with a witness from the last check.
  - 11: the query counts above.
  - New mutations, each caught: `no_level_check`, `no_witness_target`, `no_ladder_small`, `witness_always`. The
    earlier 5 are caught too, and cases 1-9 still pass. Both Lua DLLs.
  - The other buildfix tests pass on both DLLs.

## Where the ideas came from (AOC rule, 2026-11-18: never copy or adapt AOC code)
No AOC code was opened for this section; only lines of AOC's `README.md` (its list of fixes) were read, on 2026-11-18
17:40. All fix code was written from the stock `stonehearth.smod` / ACE files and the offline tests.
- `permit_reap` (cause A): my first read of `chunk_permits.lua` noted only the 0.75 s hold. That the shared timer is
  restarted by every release came from AOC's README entry V-929, then checked in the stock code.
- `trapped_ladder`: the user's request. AOC's README entry V-906 describes a similar rescue (a ladder next to the
  hearthling, taken down once it is down or after a day). Ours detects differently (a local walk test after 20 s, not
  an hour without a path home) and places the top rung under the hearthling's feet so it can build the ladder itself.
- `ladder_keep`: the idea is AOC's README entry V-913; the code is our own on stock `scaffolding.lua`.
- `builder_cap`: the user's pick (2026-11-19) of the levers measured here; AOC's README entry V-914 lists a 1-per-4 cap
  (and says it made no difference for them). The code is a one-line formula change written on stock `chunk.lua`.

## Fix plan (each one off until the user's play test)
- **trapped_ladder** (above): what the user asked for.
- A: per-builder release deadline (each stepped-off spot freed 0.75 s after ITS release; same 0.75 s grace for the
  builder who stepped off). Small, stock file `chunk_permits.lua`, runtime patch in a gameplay mod (`stonehearth_expanded_buildfix`,
  separate from the perf mods so benchmarks stay clean) + patch text for the ACE dev. Offline test
  `permit_reap_test.lua` (stock delay reproduced; exact timing; identical to stock when releases do not overlap).
- D, E: only if the probe shows them; ACE-side patches.
- Scaffolding ladders (`ladder_keep`, parked, opt-in `mods.stonehearth_expanded_buildfix.ladder_keep = true`): keep an existing ladder
  that still reaches the top of its walkable section; only sections without one get a new ladder. Offline test
  `ladder_keep_test.lua`: same ladders as stock on fresh scaffolding, always exactly one ladder per section, 20,851 vs
  497,487 ladders torn down / flipped over 60,000 shape changes. Not what the user asked for; kept for later.
- Once tested, the Lua fixes are baked into `stonehearth.smod` (`tools\smod_patch.ps1`), user decision 2026-11-18.
  **Done 2026-11-19** (branch buildfix-bake; user: "if the tests are good you can default them and then just run a
  test afterwards"): trapped_ladder + permit_reap on by default (both play tests: 0 errors, every rescue ladder
  released), skip_full_chunks opt-in like ladder_keep (play test 2: no gain for players). Baked as
  `stonehearth/stonehearth_expanded/buildfix_server.lua` (patches\smod_add.txt + the require list in the patched
  stonehearth_server.lua). The baked copy is no mod, so trapped_ladder keeps its saved rescues in a datastore at
  `stonehearth._sv.stonehearth_expanded_buildfix` (as stonehearth's services do); a deployed dev copy does nothing next to it.
  Offline: `tools\luarun\tests\buildfix_bake_test.lua` (defaults, saved data, dev copy next to the baked one, dev mod
  alone, reloaded save, before radiant:init) + the four fix tests.
  Save compatibility: `stonehearth._sv.stonehearth_expanded_buildfix` is a plain datastore (`radiant.create_datastore()`, no
  controller, no URI) holding plain tables, numbers, Point3 and the stock `stonehearth:build:ladder_builder:destructor`
  controllers (stonehearth/services/server/build/ladder_builder_destructor.lua) - nothing under stonehearth/stonehearth_expanded/.
  Stock stonehearth_server.lua / stonehearth_client.lua only read `stonehearth._sv[name]` for their own services, and no
  stock or ACE code loops over `stonehearth._sv`, so a stock install carries the key along and ignores it; plain
  datastores in saved variables are a stock pattern (bulletin_board_service.lua keeps one per player). Only effect
  without our package: a rescue ladder still requested at save time stays standing (nothing releases its request).

## Play test 1 (2026-11-18, 200 save, `runs\playtest_20261118_184300`)
Dev copy at main 06d93f0 (aifix + tracefix baked in), stonehearth_expanded_buildfix + probe deployed; trapped_ladder and permit_reap
on, ladder_keep off, **skip_full_chunks NOT active** (stood down, see its section: the old stonehearth_expanded_acefix had no hook
yet). The save loaded at 17:21 but sat paused; the real play window is 18:26:45-18:42:38 (94 probe snapshots), about
the same length as a benchmark. Night fell from ~18:38 (asleep 34 -> 140), same save start as the benchmark runs.
0 script errors.

User: builders "do attempt to free themselves which is nice but the lag is so bad on 200 there are still idle builders."

**trapped_ladder:** 51 requests for 46 hearthlings at 41 spots; 49 released (all "left the spot"), 2 still open at
the end. Time from request to release: 13 within 10 s, 16 in 11-30 s, 9 in 31-60 s, 10 in 1-2 min, 1 after 441 s
(median 30 s). The probe counted 25 standing `common`-category ladders (the category the rescue uses) taken down
afterwards, so roughly half the requests got a ladder that stood and was used; the other half left before it stood
(most of the 10-second ones).
One spot came up 5 times (-153, 61, 740) and a few others 2-3 times: high up in the same building, which fits
builders stranded on scaffolding whose ladder had just been torn down (226 standing building ladders were torn down
in the window, as in the benchmarks; ladder_keep would address that) rather than real window gaps. No wrong
behaviour seen: every request was released, nothing piled up.

**Idle builders** (`tools\buildprobe_sum.ps1 <buildprobe.txt>` for all three, whole probe window):
| | play test (fixes, no skip) | 200 benchmark 123634 (no gameplay fixes) | 200, 4 A* workers 125708 |
|---|---|---|---|
| idle builders per snapshot (avg, max) | 52.0, 132 | 59.2, 166 | 47.7, 160 |
| builder spots / used (avg) | 32.7 / 13.1 | 29.8 / 15.6 | 29.3 / 18.3 |
| snapshots with >= 10 idle AND free spots | 50 of 94 | 41 of 92 | 37 of 92 |
| permit denied / granted | 18,482 / 4,476 (80 % refused) | 26,124 / 4,901 (84 %) | 23,620 / 4,882 (83 %) |
| denials only from held spots | 101 | 177 | 93 |
| chunk searches / path searches | 44,683 / 22,958 | 51,898 / 31,025 | 48,971 / 28,502 |
| `find_chunk` avg / `path` avg | 0.67 s / 0.44 s | 0.65 s / 0.37 s | 0.59 s / 0.47 s |
| sampled idle builders by stage | find 464, path 452, mat 74 | path 501, find 382, mat 73 | path 448, find 427, mat 79 |
| game clock per real second | 101.8 | 100.0 | 98.8 |
Reading: the idle-builder picture is the same as without the fixes (within the run-to-run spread of the two
benchmark runs), as expected: the fix aimed at it (skip_full_chunks) was not running, and permit_reap addresses cause
A, under 1 % of the refusals. Builders still stand in the find / path loop and 4 of 5 attempts are refused at the
permit. The game clock moved at the benchmark pace, so the lag the user saw is the 200 save's normal load, not the
fixes. Next: a second play test with skip_full_chunks active (stonehearth_expanded_acefix with the hook is now in the dev copy),
only if the user wants one.

## Why free pieces sit empty: probe v4, run 20261118_231703 (200 save, 15 min hands-off, no buildfix, 19.02 t/s)
`tools\buildprobe_sum.ps1`: per snapshot 51 idle builders, 7.7 pieces with free spots and nobody on them:
| reason (last 1-2 min of that piece) | per snapshot | share |
|---|---|---|
| worked recently (a builder started on it, then left) | 5.6 | **73 %** |
| attempts failed at the path step | 1.5 | 19 % |
| other (offered, dropped elsewhere) | 0.5 | 7 % |
| never offered / no material / refused | 0.0 / 0.0 / 0.0 | 0 |
So the empty pieces are **not neglected**: they are found and offered, and mostly sit empty only between one builder's
turn and the next. Material is not the problem on this save (99.7 % of material checks immediate). Idle builders at
the piece search: 13.6 searching, 4.7 waiting ACE's 2.5 s retry, 0.5 not thinking.

**Where builder time goes** (whole run): 44,832 decision starts -> 43,176 pieces offered -> 40,974 path searches ->
only 20,913 reach the permit step (**about half of all attempts die at the path step**) -> 16,372 refused (piece full)
/ 4,541 granted -> 4,123 builds started. About **10 attempts per build turn**, each costing a piece search (0.60 s
average) and a path search (0.49 s average, never over 5 s: ACE's 5 s failsafe from the moment the piece was found
rejects the attempt). On the empty pieces the path step is worse: 13,717 of 18,752 path attempts failed. From the
A* probe of the same save (pathprobe_200), searches to building pieces end 55 % solved, 15 % exhausted (no path), 22 %
stopped (the 5 s failsafe or another branch) and 8 % because the piece finished meanwhile.

Verdict: idle builders on the 200 save are the decision loop, not missing work: most attempts fail at the path step or
are refused at a full piece, and every attempt costs about a second of searching. Open question: why half the path
searches to pieces fail (standing spot not reachable - e.g. reserved by other builders, or needs a ladder -, the A* step
limit, or the 5 s failsafe cutting slow searches). Next probe: the path outcome per attempt (solved / exhausted /
failsafe / stopped, and how long it ran).

## Why path searches to pieces fail: probe v5, run 20261119_013219 (200 save, 15 min, baked buildfix on, 19.10 t/s)
(trapped_ladder + permit_reap active, unlike the v4 run; idle builders 46.6 per snapshot vs 51.0 - within run spread.)
39,818 builder path searches to their offered piece (`tools\buildprobe_sum.ps1`):
| outcome | share | avg time | reads as |
|---|---|---|---|
| solved | **59 %** | 0.39 s | |
| stopped (the AI dropped the branch, before the 5 s failsafe) | **16 %** | **3.35 s** | slow searches overtaken by another decision |
| cut by ACE's 5 s failsafe | 3 % | 4.91 s | slow searches |
| exhausted, piece farther than 48 cells | 6 % | 1.35 s | long routes that fail (A* limits / unreachable at range) |
| exhausted, other | 4 % | 1.61 s | |
| exhausted under 0.1 s | 3 % | 0.01 s | bursts (829 in one minute) |
| exhausted, no standing spot left | 2 % | 1.51 s | spots all taken / reserved meanwhile |
| piece gone (finished meanwhile) | 6 % | 1.57 s | normal |
So the "half die at the path step" splits into: **slow searches dropped (~19 %)**, **no path (~15 %, mostly far
pieces)** and pieces finished meanwhile (6 %). Full-spot reservations are only 2 %. Whole attempt funnel this run:
42,151 offers -> 39,818 path searches -> 23,557 solved -> 18,279 refused (piece full) / 5,278 granted -> 4,500 builds:
**refused-because-full (43 % of offers) is still the single biggest loss**, path failures 41 %, ~9 attempts per build.
Idle builders at the piece search: 11.3 searching, **11.4 waiting ACE's 2.5 s retry** after trying every piece they
reach (4.7 in the v4 run).
Levers (all behaviour changes, play test needed): the per-piece builder cap (`chunk.lua:_update_max_workers`,
ceil(volume / 8)) behind the refusals; the fixed 2.5 s retry wait (wake on a freed spot instead); faster A* overall
(cancellation storms, nested ipf A*) for the slow-search share. Nothing exact.

## Play test 2 (2026-11-18, 200 save, `runs\playtest_20261118_191450`, hook run 20261118_190315)
Same as test 1 plus **skip_full_chunks active** (`installed (1 through stonehearth_expanded_acefix's hook, 0 own copy)`, running from
19:06:05, last counter 11,376 offered / 6,913 full / 6,000 skipped / 0 errors); dev copy at main 561bfd1 (grid_trace now
applies at load). About 9.5 minutes of play (the user stepped away near the end, no visual verdict). trapped_ladder
fired once (released after 20 s). 0 CHECKs, 0 script errors.

Same 9.5-minute window from the first snapshot with builders, all four runs (`tools\buildprobe_sum.ps1 <file> <from> <to>`;
ticks/s from the hook timelines):
| | test 2 (skip on) | test 1 (skip off) | 123634 no gameplay fixes | 125708 no fixes, 4 A* workers |
|---|---|---|---|---|
| idle builders per snapshot (avg, max) | 60.9, 170 | 63.2, 132 | 67.1, 166 | 43.3, 160 |
| building (avg) | 18.2 | 15.6 | 18.3 | 25.2 |
| permit refused / granted | **2,226** / 3,054 (42 % refused) | 8,471 / 3,303 (72 %) | 10,766 / 3,556 (75 %) | 12,463 / 3,687 (77 %) |
| path searches / chunk searches | **5,280** / 17,281 | 11,774 / 27,208 | 14,322 / 29,357 | 16,150 / 30,369 |
| `find_chunk` avg | **1.09 s** | 0.61 s | 0.64 s | 0.50 s |
| material waits | **3,983** | 2,657 | 2,437 | 2,508 |
| builder runs started (`think_to_run` n) | 2,904 | 3,078 | 3,372 | 3,234 |
| snapshots with >= 10 idle AND free spots | 51 of 57 | 44 of 57 | 38 of 57 | 28 of 57 |
| sampled idle builders by stage | find 276, path 271, mat 117 | path 327, find 265, mat 74 | path 336, find 231, mat 73 | find 267, path 262, mat 79 |
| ticks/s (hook timeline) | 17.87 (jobs 21.0, Lua 19.7 ms/tick) | 18.15 (jobs 22.3, Lua 18.5) | - | - |
Reading: skip_full_chunks does exactly what it was built for: refusals at the permit -74 %, path searches -55 %, chunk
searches -37 % against test 1. But that does **not** turn into fewer idle builders, more building or a faster game.
The waiting moved instead of going away: when every piece is full the chunk finder now runs out of pieces and waits for
ACE's 2.5 s retry (find_chunk average 0.61 -> 1.09 s, idle samples move from "path" to "find"), and builders spread to
pieces whose stone is not delivered yet (material waits +50 %). Builder runs started and permits granted are the lowest
of the four runs (-6 to -8 % against test 1, -10 to -17 % against the benchmarks), so building may even be slightly
slower; ticks/s within noise (jobs -1.3 ms/tick, Lua +1.2 ms/tick). The cap stays the limit: ~40-60 builder spots for 180
builders. Verdict: **not worth baking** (park it, off by default); trapped_ladder and permit_reap behaved in both
tests (0 errors, every rescue released) and are the bake candidates.

## Fix `builder_cap` (on by default, prepared 2026-11-19 for play test 3; user: "Raise builder cap")
What it changes: `chunk.lua:552-556 Chunk:_update_max_workers` sets how many builders one building piece takes at once:
one per 8 blocks still to build in the piece's current layer band (`build_height` rows: 3 / 6 / 7 by city tier), rounded
up, recomputed after every block. A wall's band mostly allows 1-2. `mods.stonehearth_expanded_buildfix.builder_cap = N` makes it one
per N blocks (`true` = 4, double stock; 8 = stock, nothing patched). Same formula, same callers, stock `ChunkPermits`
unchanged: raising the cap on a full piece fires stock's "reconsider" so a waiting builder hears a spot is free.
Standing spots still limit a piece with 16+ blocks left in its band (each builder reserves its spot); below 16 stock
reserves no spots, so there the cap is the only limit. Off by default (a behaviour change), stands down with AOC, and
patches only if the function is exactly the stock one (source file + line span). Code: `stonehearth_expanded_buildfix_server.lua`
`fix_builder_cap`; log lines `builder_cap: applied`, `patched code is running (one builder per N blocks)`, every 5,000
cap updates `N cap updates, M differ from stock`.

Offline test `tools\luarun\tests\builder_cap_test.lua` (real stock chunk.lua + chunk_permits.lua, both Lua DLLs): off by
default and for 8 / bad values / AOC (function untouched); `true` gives ceil(volume / 4) for every band volume 0-2,000
(never below stock; 1,996 of 2,001 volumes get more); 3 and 5 likewise; a moved function is not patched; on a 12-block
band stock refuses the 3rd builder, the fix lets it in, refuses the 4th and fires one reconsider. The other buildfix
tests (bake, permit_reap, skip_full_chunks, ladder_keep, trapped_ladder) still pass.

Why it may not help (said before testing): AOC's README says its 1-per-4 change "made no difference" in their build
test, and the probe v5 run (200 save, 20261119_013219) shows only **15.2 of 28.6 builder spots in use** on average: the
refusals (18,279 vs 5,278 granted, 43 % of offers) pile up on the pieces builders reach first while other pieces have
room but no path, no material or no standing spot yet. More spots on the popular pieces is what this tests.

What to compare (same save, same probe, against probe v5 = baked buildfix, stock cap; 15 min):
| | probe v5 (stock cap) | builder_cap = 4 |
|---|---|---|
| builder spots / in use (avg) | 28.5 / 15.0 | **52.0 / 19.7** |
| idle builders (avg, max) / building (avg) | 48.1, 153 / 16.3 | 53.2, 155 / **21.3** |
| permit refused / granted | 18,279 / 5,278 | 23,365 / 5,446 |
| builds started (`think_to_run` n) | 4,500 | **5,046** |
| path searches: solved / no standing spot left | 23,557 (59 %) / 987 | 28,811 (62 %) / 816 |
| idle at find_chunk: searching / 2.5 s retry wait | 11.6 / 11.7 | 13.6 / 7.9 |
| chunk searches / find_chunk avg / think_to_run max | 42,151 / 0.70 s / 46.6 s | 49,047 / 0.55 s / 12.4 s |
| walled-in rescues (trapped_ladder) / script errors | 62 / 0 | 52 / 1 (cy_firefly_plus alias, unrelated) |
| ticks/s, Lua update total | 19.10, 261.3 s | 19.11, 264.6 s |
Good result: more builds started and more building per snapshot, refusals down, no rise in stuck or crowded builders
(no-spot path failures, held spots). Kit: `tools\buildfix_playtest.ps1 -On -BuilderCap 4` (needs stonehearth.smod
rebuilt with this version), `-Off` afterwards; docs\buildfix_playtest.md.

### Result: buildcap4_200 (2026-11-19, run 20261119_064215, probe `runs\playtest_20261119_065854`, 200 save, 1x, 15 min)
Windows: the first 15 minutes from the first probe snapshot in both runs (same save, same start game time 15,118,722;
v5 01:33:21-01:48:21, cap4 06:43:20-06:58:20), table above. Log: `builder_cap: applied`, `patched code is running (one
builder per 4 blocks)`, 3,137 of the first 5,000 cap updates differ from stock.
Reading: the raised cap nearly doubles the spots on offer (28.5 -> 52.0) but builders fill only part of them: spots in use
+31 % (15.0 -> 19.7) and builders building per snapshot +31 % (16.3 -> 21.3); builds started +12 % (4,500 -> 5,046);
fewer builders wait in ACE's 2.5 s retry (11.7 -> 7.9) and the longest think-to-run wait drops from 46.6 to 12.4 s.
Refusals at the permit did NOT fall: 18,279 -> 23,365, because builders cycle faster (49k vs 42k chunk searches) and still
converge on the nearest pieces. No sign of crowding or stuck builders: path failures for lack of a standing spot fell (987
-> 816), walled-in rescues fell (62 -> 52), no new script errors; game speed unchanged (19.11 vs 19.10 t/s). Caveats: one
run each (these counters vary about 10-17 % run to run, so +12 % builds is at the edge; +31 % building is clear); in the
cap4 run the engine's door_frc was off (dev copy's acefix predates the door_refresh_active flag; fixed in 05e0087), which
slows A* a little and works against cap4. Verdict: a moderate gain with no visible downside in a hands-off run; whether
it looks right (crowding on walls, builders blocking each other) needs the user's play test before it can be a default.

## Lever `speed_scaled_waits` (PARKED 2026-11-19: off, both versions built less at 4x; see the runs below)
The 4x builder probe pair (runs 20261119_053658 / 055339) showed builds per game hour 3.5-6x below 1x: each tick covers 4x
the game time while the job budget per tick stays the same, and the builder chain waits in REAL time - ACE's 2.5 s finder
retry and 5 s failsafe (`fabricate_chunk_action.lua:11-12`) and the stock 0.75 s permit hold (`chunk_permits.lua:5`). At 4x
each of those costs a builder 4x the game time. `mods.stonehearth.stonehearth_expanded_speed_scaled_waits = 1` divides all three by the
current game speed when it is above 1x, so they last the same game time as at 1x (4x: retry 625 ms, failsafe 1.25 s, hold
187.5 ms). At 1x, paused, or with the switch off: unchanged (stock values). ACE parts in `stonehearth_expanded_acefix` PATCH 8 (the timers
inside PATCH 4's FabricateChunk), the hold in `stonehearth_expanded_buildfix` permit_reap (stock code; only when permit_reap is on).
Log: `stonehearth_expanded_acefix: speed_scaled_waits: applied` / `patched code is running (speed 4: 5000 ms -> 1250 ms)`,
`stonehearth_expanded_buildfix: permit_reap: speed_scaled_waits on`. Offline `speed_scaled_waits_test.lua` (real ACE fabricate action +
stock chunk_permits, both Lua DLLs): off / 1x / paused stock, 2x halves, 4x quarters. Behaviour change above 1x only (a
shorter failsafe drops a slow think chain sooner in real time - the same game time as at 1x): play test at 4x first.

### Run v1: probe4x_waits_200 (run 20261119_101447, 4x, builder_cap 2 + floor + waits on) vs probe4x_floor_200 (055339)
| | floor (waits off) | waits v1 (all three scaled) |
|---|---|---|
| builds started (think_to_run n) | 4,018 | **3,436 (-14 %)** |
| chunk searches / AI rejects | 25.2k / 17.3k | 50.8k / 44.8k |
| path searches stopped before done (po_stopped) | 7,093 | **29,175** |
| path time: avg / max; share 1-5 s | 0.48 s / 5.0 s; 17 % | 0.13 s / 1.0 s; 0 % |
| material waits over 1 s | 298 | 0 (max 0.9 s) |
| permits granted / denied only by held spots | 4,119 / 146 | 3,550 / 144 |
| item finder ms/tick, ticks/s, Lua >= 100 ms | 3.17, 15.45, 215 | 6.6, 15.77, 168 |

The failsafe (5 s -> 1.25 s) bounds the builder's think chain - material wait plus the A* path search to the piece - and
that runs on a real-time job budget per tick, no faster at 4x: 17 % of the paths at floor needed 1-5 s and were all cut,
so builders dropped the piece, searched again and doubled the finder load. The permit hold covers the builder's re-think
after each piece (finder + path, also real time); spots denied only because of held spots stayed at ~145 either way, so
scaling it had nothing to win. **v2 (same switch): only the 2.5 s retry scales** - a pure wait for the world to change
(materials arriving, pieces freeing up), which at 4x does happen 4x faster in real time. The failsafe and the permit hold
stay in real time at every speed (`stonehearth_expanded_buildfix` permit_reap no longer reads the switch). Log at 4x:
`speed_scaled_waits: patched code is running (speed 4: 2500 ms -> 625 ms)`. Offline `speed_scaled_waits_test.lua`
updated (failsafe 5000 at every speed; hold 750 with the switch on at 4x). Cost to watch in the rerun: idle builders
re-search 4x as often in real time (the item finder ms/tick). Rerun: probe4x_retry_200 against probe4x_floor_200.

### Run v2: probe4x_retry_200 (run 20261119_121613, 4x, =2 + floor + waits v2 = retry only) - PARKED
Same save and switches as probe4x_floor_200 (055339) apart from tonight's exact defaults (clock_wrap_fix: values identical
before a 32-bit wrap; terrain_recolor_once: client; building_cost_cache: exact, 0 mismatches; presence_teardown: error
path only). The failsafe is back in real time (path max 4.7 s, 464 failsafe cuts as at floor).
| | trim8 (053658) | floor (055339) | waits v1 (101447) | retry v2 (121613) |
|---|---|---|---|---|
| builds started (think_to_run n) | 2,672 | **4,018** | 3,436 | **2,646** |
| chunks found / paths solved | 17.4k / 5.6k | 25.2k / 10.1k | 50.8k / 10.9k | 19.1k / 6.9k |
| permits granted / denied | 2,759 / 2,834 | 4,119 / 6,017 | 3,550 / 7,359 | 2,722 / 4,130 |
| item finder / A* / jobs ms per tick | 2.5 / 6.6 / 11.6 | **3.2 / 10.0** / 16.4 | **6.6 / 9.1** / 18.7 | **7.2 / 8.5** / 18.5 |
| ticks/s | 17.93 | 15.45 | 15.77 | 15.93 |

Reading: with the switch on (v1 and v2), the item finder costs twice as much per tick. A faster retry restarts the chunk
search 4x as often in real time for every builder who found nothing. A* time per tick goes down in both, and in v2 solved
paths drop by a third. Both run as jobs: the jobs time per tick rose only ~2 ms while the finder took ~4 ms more, so the extra
finder work came largely out of A*'s share (A* -1.5 ms per tick), i.e. the extra finder searches take
budget from the path searches builders need. The builds follow paths: 2,646 builds is the trim8 level. One run per setup,
so the spread at 4x is unknown, but both switched-on runs show the same finder cost, which is the mechanism, not noise.
Verdict: **parked**. The code stays in stonehearth_expanded_acefix PATCH 8, off by default; don't switch it on for play tests. A repeat of
probe4x_floor_200 would measure the 4x spread; it is not needed for this decision, only if 4x builder work continues.
Lesson for 4x: anything that adds item-finder or A* work per real second at 4x competes for the same job budget, so a
"same game time" wait can still cost builds.

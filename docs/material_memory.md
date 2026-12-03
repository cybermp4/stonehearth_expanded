# Material tag subsets: memory (AOC V-1220), 2026-11-23
AI chat, branch material-mem. Background:
- AOC 0.97.2 reports that with many animal mods the game's feed items hold over a million material-tag combinations (2^n
  subsets per item), about 300 MB in a large town (docs\aoc_0979_changes.md, V-1220).
- Our `stonehearth_expanded_fast_material` (patches\smod\stonehearth\components\material\material.lua, docs\load_time.md section 6)
  builds the same subsets faster, but keeps all of them.
- AOC was read only to understand the report; no AOC code is used.

## 1. Where the memory is
Three structures hold the subsets. Only stock and ACE read them: a grep of all 71 mods of the 200 save for
`material_subsets`, `contains_all_parts`, `get_num_subparts` and `materials_to_matching` found no other reader.

| structure | made by | holds | read by |
|---|---|---|---|
| `SUBSETS_CACHE[hash]` | material.lua | one hash table of all 2^n - 1 subset ids per tag set | `contains_all_parts` (rawget); `pairs()` in the catalog init and stock desires_tracker:130 |
| `material_subsets_list` | material.lua | `radiant.keys()` of that table, a NEW array per Material object | stock inventory.lua:1181, restock_director.lua:804; ACE ace_inventory.lua:312, restock_director.lua:1168 (only `#list` and `rawget(list, i)`) |
| `_materials_to_matching_uris` | ACE catalog_service.lua:24-41 (stock has the same) | for EVERY subset id of every catalog entry, a table of the entry's iconic uri and alias | only by key: ACE ace_craft_order.lua:369, 432, ace_farming_service.lua:224, find_field_to_fertilize_with_quality_fertilizer.lua:23; stock craft_order.lua:218. Each iterates one id's uris for an order-free result (any match, a count, min / max) |

The catalog makes one Material object per entry: an entry's `material_tags` array is its own cache key in
`get_material_object`, so the per-object lists repeat for every entry of a tag set.

## 2. Measured offline on the 200 save (1794936607895)
Method:
- the `material_tags` of every entity file of the 71 mods in its mod_order (dev copy + Workshop; reads only);
- mixins are not merged, and 10 local building-template mods were not found, so this is a lower bound;
- fed through the real material.lua and the real ACE catalog_service.lua by `material_memory_test.lua`, with Lua
  memory measured after initialize.

Results:
- 5,821 catalog entries, 2,562 distinct tag sets.
- The largest tag set is ACE's hearth fodder: 16 tags, 65,535 subsets. Next come 13, 12 (x4) and 11 (x7) tags.
- SUBSETS_CACHE: 361,718 subset ids, ~14.0 MB (estimate).
- Lists: one per object gives 490,351 ids, ~10.3 MB; one per tag set gives 361,718 ids, ~5.7 MB.
- The catalog map: 250,518 ids with 547,452 uri entries.
- **Lua memory right after the catalog's initialize (measured): ACE 73.5 MB, lazy map 25.2 MB, so -48.3 MB.**
- The census line (section 4) gives the real numbers in game, mixins included.

**In game (run 20261123_120007, 200 save, main 6c1a592, census + verify):**
- 2,804 tag sets; **the largest has 20 tags** (mixins add tags: 2^20 - 1 = 1,048,575 subsets for one item).
- **2,170,889 subset ids**; 6,097 Material objects; 2,804 shared lists (1,694,407 ids).
- Estimate: 83.1 MB of subset tables + 27.2 MB of lists. List-sharing verify: 6,097 objects, 0 mismatches.
- The catalog map was not measured: PATCH 77 did not apply in that run. It holds one table per distinct subset id of
  every entry, so it is several times the offline 48 MB; AOC reports ~300 MB for such towns.

## 3. The fixes (both exact, on by default)
### F1: stonehearth_expanded_ace PATCH 77 `catalog_lazy_materials`
Switch: `mods.stonehearth.stonehearth_expanded_catalog_lazy_materials`; 0 = off, 2 = verify.
- `initialize` is ACE's code (catalog_service.lua:6-48), except one step. Each entry with materials is recorded
  (alias, iconic uri, Material object) in load order, instead of looping over all its subsets.
- An id's uri table is built the first time it is looked up, from the same Material subset tables. It goes entry by
  entry in load order, with the iconic uri first, as ACE does, and is then kept in the map.
- An id that no entry has stays nil, and so do `nil` and NaN keys. So every lookup returns the same uris, inserted in
  the same order, and therefore in the same `pairs()` order.
- The subset tables never change after they are made, and nobody iterates the map itself.
- **Applied through a manifest override shim** (beta 3).
  - The code lives in `mods\stonehearth_expanded_ace\services\server\catalog\catalog_service_shim.lua`.
  - The mod's manifest overrides `stonehearth/services/server/catalog/catalog_service.lua` with it.
  - The shim requires ACE's own file by ACE's path (`stonehearth_ace.services.server.catalog.catalog_service`, not
    overridden), patches its `initialize` and returns ACE's class. `create_service` gets that class in place of ACE's.
- **Why not from the mod's server script.** Stonehearth's `radiant:init` makes every service right after stonehearth's
  own server script, before any later mod's server script loads. Both tries in beta 2 were too late:
  - at `stonehearth_ace:server:required_loaded` (run 20261123_120007);
  - when the file loads (run 20261123_123453; the first Material at 12:34:56, our file at 12:35:13).
  - Both logged "the catalog service was made before this patch could apply". Beta 2 shipped with the patch inert.
  - The rule: a mod script can patch what is made after it loads (classes ACE wraps later, datastores restored later),
    never a service. For a service, use a manifest override like this one, or code in stonehearth's own server script
    (baked).
- **Override precedence** (engine 0x71C030 `resources_to_overrides_for`):
  - each mod's `overrides` entries are written into one map with `map[key] = value`, so the last mod to load wins;
  - our mod depends on ACE and loads after it (position 37 against ACE's 18 in the 20261123 runs' mod list);
  - to confirm in game: the shim's "(manifest override shim)" log line.
- It stands down if `initialize` / the getter is not ACE 0.9.6.21b's (0.9.6.22 has the same file). ACE's class is then
  returned unchanged.
- **The shim never raises** (beta 3 security re-check, finding 1, 2026-11-26). Our override replaces the stock path, so
  if ACE's file failed to load (an ACE update that moves or drops it), the game could not load at all. The game's
  require (radiant/lib/env.lua) answers nil for a module it cannot find and raises for one that fails while loading;
  both count as "did not load". The class comes from the first of these that loads:
  1. ACE's file by ACE's path (as before; the only case in which the patch applies);
  2. the file ACE's own manifest names for the stock path (`radiant.resources.load_manifest('stonehearth_ace')`,
     `file(...)` or a resolved `/stonehearth_ace/...` path; a target with `..`, or anything but a plain file of ACE,
     is never required). The patch stands down (its span check does not match a moved file);
  3. our copy of the stock catalog service, `stock_catalog_service.lua` next to the shim: the smod's patched file with
     the lazy map, one change (Material by its full name). ACE's catalog additions are missing, but the game loads;
  4. if even that fails, a class whose `initialize` does nothing.
  - In every case but 1, one line names the case and why: `catalog_lazy_materials: NOT applied (ACE's catalog service
    did not load (...): the STOCK catalog service is used so the game loads; ...) (manifest override shim)`.
  - The tail (switch, install, log) runs in a pcall too.
- Disabling stonehearth_expanded_ace removes the override with it, so nothing ACE is baked into stonehearth.smod.
- Verify (2): ACE's full map is built as well. Every lookup is answered from it and compared with the lazy table, with
  mismatches logged and at most one count line a minute.
- Cost: a first lookup scans the ~5.8k recorded entries, ~0.5 ms. The game looks up a few hundred ids: recipe
  ingredient materials and the fertilizer material.

### F1 for stock games: our baked stock catalog_service.lua (same switch, `mods.stonehearth.stonehearth_expanded_catalog_lazy_materials`)
- The stock file has the same map (stock catalog_service.lua:6-44).
- A patched copy, patches\smod\stonehearth\services\server\catalog\catalog_service.lua, adds the same lazy map and
  verify mode. It adds lines only: no stock line is removed, so the .shdiff carries only our lines.
- ACE games load ACE's own file (ACE's manifest override), so this copy only runs without ACE.
- One census line at the end of initialize: mode, entries, the time initialize took (`_host:get_realtime_us`), and in
  verify mode the stock map's size.

### F2: material.lua `stonehearth_expanded_material_list_share`
Switch: `mods.stonehearth.stonehearth_expanded_material_list_share`; 0 = stock, 2 = verify.
- One `material_subsets_list` is kept per subset table and handed to every Material object of that tag set: same ids,
  same order. The list is a pure function of the shared table, and every reader only reads it.
- Verify (2): a stock list is made for every object as well, and the two are compared.

### Not changed: SUBSETS_CACHE itself
- A lazy membership test (are F's tags a subset of T's tags) is not provably the same answer. Stock answers
  `contains_all_parts` by a ~32-bit `hash_str` of the subset string, so a rare hash collision answers "true" in stock,
  and a tag test would differ there.
- `pairs()` readers (the catalog init, desires_tracker) also need the real table.

### Census (material.lua, every mode)
- One `stonehearth_expanded_material census:` line in stonehearth.log at game load: tag sets (largest), subset ids, Material objects,
  lists made, and estimated MB.

## 4. Tests
- `tools\luarun\tests\material_memory_test.lua`. The entries file is a dump of a save's material tags, made by a scratch
  script. Run it on copies of the Lua DLLs: luarun locks the DLL it loads.
  - A: list sharing in modes 0 / 1 / 2. Every object's list equals `radiant.keys(subsets)` in order. Shared per tag set
    in 1 / 2, not in 0. Verify: 5,821 objects, 0 mismatches.
  - B: F1 runs in the shim; the mod file leaves the catalog alone; applied by default; off with 0; on a moved
    `initialize` ACE's class is returned unchanged.
  - C: F1 against ACE's own `initialize` on the same feed.
    - Every other field is equal.
    - **All 250,518 ids** give the same uris in the same `pairs()` order, and the same table on a second lookup.
    - Missing ids, nil and NaN give nil.
  - D: verify mode answers with ACE's tables, 0 mismatches.
  - E: the patched stock catalog_service in modes 1 / 0 / 2 against the original stock file on the same feed: the same
    tables, every id the same uris in the same order, the census line, no mismatch.
  - Result 2026-11-23: **PASS on our Lua DLL and the original one**. Five mutations fail it (noiconic, reverse,
    misstable, onelist, stocknoiconic). Arguments: `<material.lua> <ACE catalog_service.lua> <mod file>
    <catalog_service_shim.lua> <entries tsv> <stock catalog_service.lua> <patched stock catalog_service.lua> [mutation]`.
- `tools\luarun\tests\fast_material_test.lua` (the existing subset test) still passes on both DLLs: 2,632 real tag
  lists, 0 differ.
- `tools\luarun\tests\catalog_shim_fallback_test.lua` (2026-11-26): the shim's loading chain, with require modelled on
  the game's (caller's mod, full name, radiant.lib; nil for a missing module).
  - A: ACE's file present: ACE's class, applied as before (off with 0), lookups equal ACE's own map; no manifest read,
    no stock copy loaded, one load line.
  - B: ACE's module missing, its manifest names the same file: our stock copy; it initializes on a feed, every id gives
    ACE's uris, every stock method is there; one line naming the case.
  - C: ACE's file moved (manifest names a new one, as `file(...)` and as a resolved path): that class, unpatched; a
    moved file that raises gives the stock copy.
  - D: ACE's require raising, or returning a non-table: stock. E: ACE not loaded (load_manifest raises, no overrides,
    no entry): stock. F: 8 bad targets (`..`, another mod's path, spaces, quotes, empty): never required, stock.
  - G: the stock copy failing too: the do-nothing class, no error. H: a log that raises, radiant.util / resources /
    log missing: no error.
  - I: the copy equals the smod's patched file apart from its 5-line header and the full Material name.
  - Result 2026-11-26: **PASS on ACE 0.9.6.21b and 0.9.6.22, our Lua DLL and the original one**. Eight mutations fail
    it (nopcall, nomanifest, nostock, anytarget, patchanyway, silent, copydrift, relmaterial). Arguments:
    `<catalog_service_shim.lua> <ACE catalog_service.lua> <ACE manifest.json> <stock_catalog_service.lua>
    <patched stock catalog_service.lua> <material.lua> [mutation]`.

## 5. In-game check (needs a slot)
- Beta 2 runs 20261123_120007 and _123453: the census worked and list sharing verified (0 mismatches), but PATCH 77 was
  inert (section 3).
- **Beta 3, with the shim (2026-11-26).** Main e8326f8 + the dev copy synced from it; 200 save at 4x; 3-min windows;
  `-Playtest -SegmentHeap`; the base game with `-Vanilla`. Runs 20261126_135841 (verify), _140317 (off), _140745 (on),
  _141217 (base game).
  - **The shim applied** ("applied (manifest override shim)"): our override wins over ACE's for the same file.
  - **ACE's map in game: 1,463,297 ids, 2,221,849 uri entries** (from the verify run).
  - Verify: 1,293 lookups (19 distinct ids) compared in the window, 0 mismatches.
  - The census as in beta 2: 2,804 tag sets (largest 20 tags), 2,170,889 subset ids.

  | run | Lua server MB at t 200-211 s | private MB at t 200-211 s | Lua peak | private peak | ticks/s |
  |---|---|---|---|---|---|
  | off (0, ACE's map) | 1,313-1,409 | 7,303-7,366 | 1,444.5 | 7,454.7 | 15.44 |
  | **on (1, lazy)** | **1,003-1,035** | **6,765-6,797** | **1,122.1** | **6,889.3** | 15.31 |
  | verify (2, both) | 1,314-1,393 | 7,356-7,418 | 1,456.0 | 7,509.3 | 15.92 |
  | base game | 1,190-1,261 | 7,854-7,893 | 1,725.8 | 8,503.4 | 10.0 |

  - **On against off: about -300 to -370 MB of Lua heap and -540 to -570 MB private** at the same time after the load.
    Peaks: -322 MB Lua, -565 MB private. Ticks per second are the same within noise.
  - The catalog's initialize, on against verify (verify also builds ACE's map, so it stands in for off):
    - first load: 12.8 s against 14.7 s;
    - second load: 2.5 s against 3.5 s;
    - so about 2 s and 1 s of load time saved. Most of the first 12.8 s is the 2.17 M subset ids themselves (material.lua,
      the same in every mode).
  - These are single runs; the Lua heap moves with the GC sawtooth, so read the ranges, not single samples.

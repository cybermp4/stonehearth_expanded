# Material tag subsets: memory (AOC V-1220), 2026-11-23
AI chat, branch material-mem. Background:
- AOC 0.97.2 reports that with many animal mods the game's feed items hold over a million material-tag combinations (2^n
  subsets per item), about 300 MB in a large town (docs\aoc_0979_changes.md, V-1220).
- Our `shperf_fast_material` (patches\smod\stonehearth\components\material\material.lua, docs\load_time.md section 6)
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
Switch: `mods.stonehearth.shperf_catalog_lazy_materials`; 0 = off, 2 = verify.
- `initialize` is ACE's code (catalog_service.lua:6-48), except one step. Each entry with materials is recorded
  (alias, iconic uri, Material object) in load order, instead of looping over all its subsets.
- An id's uri table is built the first time it is looked up, from the same Material subset tables. It goes entry by
  entry in load order, with the iconic uri first, as ACE does, and is then kept in the map.
- An id that no entry has stays nil, and so do `nil` and NaN keys. So every lookup returns the same uris, inserted in
  the same order, and therefore in the same `pairs()` order.
- The subset tables never change after they are made, and nobody iterates the map itself.
- **Applied when the mod file loads, not at `stonehearth_ace:server:required_loaded`.**
  - Stonehearth's `radiant:init` handler makes the services, the catalog among them, before `radiant:required_loaded`.
  - The first in-game check (run 20261123_120007, main 6c1a592) had it at required_loaded and logged "the catalog
    service was made before this patch could apply" (fixed in the follow-up commit).
  - Mod server scripts load before `radiant:init`.
- It stands down if the catalog service exists already, or if `initialize` / the getter is not ACE 0.9.6.21b's.
- Verify (2): ACE's full map is built as well. Every lookup is answered from it and compared with the lazy table, with
  mismatches logged and at most one count line a minute.
- Cost: a first lookup scans the ~5.8k recorded entries, ~0.5 ms. The game looks up a few hundred ids: recipe
  ingredient materials and the fertilizer material.

### F1 for stock games: our baked stock catalog_service.lua (same switch, `mods.stonehearth.shperf_catalog_lazy_materials`)
- The stock file has the same map (stock catalog_service.lua:6-44).
- A patched copy, patches\smod\stonehearth\services\server\catalog\catalog_service.lua, adds the same lazy map and
  verify mode. It adds lines only: no stock line is removed, so the .shdiff carries only our lines.
- ACE games load ACE's own file (ACE's manifest override), so this copy only runs without ACE.
- One census line at the end of initialize: mode, entries, the time initialize took (`_host:get_realtime_us`), and in
  verify mode the stock map's size.

### F2: material.lua `shperf_material_list_share`
Switch: `mods.stonehearth.shperf_material_list_share`; 0 = stock, 2 = verify.
- One `material_subsets_list` is kept per subset table and handed to every Material object of that tag set: same ids,
  same order. The list is a pure function of the shared table, and every reader only reads it.
- Verify (2): a stock list is made for every object as well, and the two are compared.

### Not changed: SUBSETS_CACHE itself
- A lazy membership test (are F's tags a subset of T's tags) is not provably the same answer. Stock answers
  `contains_all_parts` by a ~32-bit `hash_str` of the subset string, so a rare hash collision answers "true" in stock,
  and a tag test would differ there.
- `pairs()` readers (the catalog init, desires_tracker) also need the real table.

### Census (material.lua, every mode)
- One `shperf_material census:` line in stonehearth.log at game load: tag sets (largest), subset ids, Material objects,
  lists made, and estimated MB.

## 4. Tests
- `tools\luarun\tests\material_memory_test.lua <material.lua> <ACE catalog_service.lua> <mod file> <entries tsv>`. The
  entries file is a dump of a save's material tags, made by a scratch script.
  - A: list sharing in modes 0 / 1 / 2. Every object's list equals `radiant.keys(subsets)` in order. Shared per tag set
    in 1 / 2, not in 0. Verify: 5,821 objects, 0 mismatches.
  - B: F1 stand-downs.
  - C: F1 against ACE's own `initialize` on the same feed.
    - Every other field is equal.
    - **All 250,518 ids** give the same uris in the same `pairs()` order, and the same table on a second lookup.
    - Missing ids, nil and NaN give nil.
  - D: verify mode answers with ACE's tables, 0 mismatches.
  - E: the patched stock catalog_service in modes 1 / 0 / 2 against the original stock file on the same feed: the same
    tables, every id the same uris in the same order, the census line, no mismatch.
  - Result 2026-11-23: **PASS on our Lua DLL and the original one**. Five mutations fail it (noiconic, reverse,
    misstable, onelist, stocknoiconic). Arguments: `<material.lua> <ACE catalog_service.lua> <mod file> <entries tsv>
    <stock catalog_service.lua> <patched stock catalog_service.lua> [mutation]`.
- `tools\luarun\tests\fast_material_test.lua` (the existing subset test) still passes on both DLLs: 2,632 real tag
  lists, 0 differ.

## 5. In-game check (needs a slot)
- One 200-save load with `shperf_catalog_lazy_materials = 2` and `shperf_material_list_share = 2`: verify counts 0
  mismatches; the census line gives the in-game numbers.
- Then a plain "on" run: Lua heap at load against the existing benchmark.

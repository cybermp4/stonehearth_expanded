# C.1 catalog cache: research notes (2026-12-11, read-only)

Scope: roadmap_1.1.md section C item 1. Nothing was built, launched or edited. Tags: **[code]** read in the source,
**[log]** from run 20261211_112642 `stonehearth.log`, **[decomp]** from the RE notes, **[inferred]** = not checked,
**[AOC]** = AOC's own header text, read only to compare ideas (no AOC code used or quoted).

Sources read: stock Lua `C:\Dev\lt_main\stock\stonehearth\...` and `C:\Dev\lt_main\radiant\radiant\...` (luarun extract of
stonehearth.smod / radiant.smod); ACE `C:\Dev\ace_workshop_0.9.6.23\stonehearth_ace\...`. ACE's `catalog_lib.lua`
(md5 e38fec63...) and `services/server/catalog/catalog_service.lua` (md5 e8b906f6...) are byte-identical in 0.9.6.21b, .22,
.22b, .22c, .23 and the OneDrive reference copy. User mods: Lua/JS/manifest files of all 61 Workshop archives except
ACE, extracted to the scratchpad, plus the cy_* folders under the live `mods\` and the dev copy `C:\Dev\Stonehearth\mods`
(grep only).

## 0. Short version

- There are **4 builds per launch + load, not 3**: the client also builds at the title screen. Its title build is
  short because the shared ResourceManager's JSON cache is warm from the server's title build. In the log, ~274
  "has no materials" lines per build: client title 11:27:00.59-01.05, client load 11:27:07.40-09.28 **[log]**. The
  roadmap's "client 8.7 s" is the span from the first to the last client line, so it covers both builds. Estimate
  from the line spans: client title ~0.7 s, client load ~2.8 s **[inferred]**. The server's figures are measured:
  13,133 ms at the title, 2,903 ms at the load (census line) **[log]**.
- The catalog is a pure function of: the RM's resolved JSON, the manifests' alias lists, `SALE_MULTIPLIER`, and the
  catalog code. One exception: the order matters in several outputs, and it comes from deterministic Lua 5.1 hash
  order. This holds in base, ACE and every mod set scanned. **Only two mods touch the build:**
  - **ACE** replaces `catalog_lib` (manifest override).
  - **AOC** adds 4 entity scripts through ACE's `catalog_scripts.json`.
  - lostems (client) only edits the finished client catalog afterwards. creative_mode and cy_weapon_expansion only
    read it at runtime.
- Recommended: an **output cache with recorded construction order**. Replay goes through the real callbacks and
  ACE's own alternate-uri functions. It plugs into the 3 entry points we already own (or can bake): the stock
  server service, the ACE shim and the stock client service. The key comes from the hook. A full deep-compare
  verify mode runs the stock build next to the replay.
- Biggest caveats:
  1. JSON that the build used to warm is loaded cold later. lostems' client patch alone re-loads every catalog uri,
     and AOC keeps a separate record just for that.
  2. With AOC enabled, the cache must stand down (AOC's catalog scripts); AOC's own V-1124 runs then.
  3. Per-entry field order (pairs inside one entry) cannot be reproduced. No reader of it was found.

## 1. Where the catalog is built

### 1.1 Stock code **[code]**
- `stonehearth/lib/catalog/catalog_lib.lua`
  - `load_catalog(catalog, added_cb)`, lines 23-51:
    - for each mod in `radiant.resources.get_mod_list()` order: `load_manifest(mod)`;
    - `aliases = merge(manifest.aliases, manifest.deprecated_aliases)`;
    - **`for alias in pairs(aliases)`**: `_load_entity_json(mod..':'..alias)`;
    - for entities: `_update_catalog_data`, then `added_cb(full_alias, result)`.
  - `_load_json` (64-74): `convert_to_canonical_path(full_alias)`. If the path ends in `.json`, it calls
    `radiant.resources.load_json(path)`. So EVERY `.json` alias of every mod is loaded in full: recipes, buffs and
    so on, not only entities.
  - `_add_catalog_description` (93-224):
    - `shallow_copy(base_data)`, then fields from `entity_data` and `components`;
    - recursion for `entity_forms.iconic_form` / `ghost_form`, with the parent's partial data as base;
    - `_is_deprecated` reads the manifest;
    - **the entry is inserted at the end (line 221)**, so iconic and ghost entries come before their root;
    - returns `nil` for an alias already in the catalog.
- `services/server/catalog/catalog_service.lua` `initialize` (6-44). It builds `_catalog`. Its callback fills:
  - `_shop_buyable_items` (rawset);
  - `_likeable_items` (array, `table.insert`);
  - `_all_entity_uris[alias] = alias` (also for a nil result);
  - one `Material` per entry with materials (`get_material_object`, which fills material.lua's `SUBSETS_CACHE`);
  - `_materials_to_matching_uris`.
- `services/client/catalog_client/catalog_client_service.lua` (5-12): `self._sv.catalog = {}`, then
  `load_catalog(self._sv.catalog)` with no callback. Being in `_sv`, the catalog is remoted to the UI
  (`ui/game/traces/catalog.js`).
- `radiant/modules/resources.lua`:
  - `load_json` (23-40) keeps every converted table in a Lua-side `cached_json[uri]`, on top of the engine's C++
    JSON cache;
  - `load_manifest` (42-51) is cached per Lua state.
  - `radiant.entities.get_entity_data` (`entities.lua` 640-667) reads through that cache (`ENTITY_DATA_CACHE`).

### 1.2 ACE **[code]**
- ACE's manifest overrides `stonehearth/lib/catalog/catalog_lib.lua`, `stonehearth/services/server/catalog/catalog_service.lua`
  and `ui/game/traces/catalog.js`. The client service is NOT overridden: ACE only mixes `get_catalog_data` into it
  (`monkey_patches/ace_catalog_client_service.lua`).
- ACE `catalog_lib.lua` `load_catalog`, lines 32-135:
  - reads `stonehearth_ace/scripts/catalog_scripts.json` and **`require`s** every enabled `entity_scripts` /
    `type_scripts` entry (37-61);
  - resets the module-local `_all_alternate_uris = {}` (63);
  - runs the same mod/alias loop;
  - entity scripts run per entity with `(catalog, full_alias, json, DEFAULT_CATALOG_DATA)`, type scripts per alias
    with the json and its type (86-100);
  - **post-processing** (104-127) links alternate iconic groups. It inserts into `_all_alternate_uris` while
    iterating it with `pairs` (undefined order in Lua, but deterministic).
- At module load (line 6), ACE also reads `stonehearth_ace/lib/catalog/catalog_logging.json`.
- ACE `_add_catalog_description` (177-563): **the entry is inserted first (line 183)**, then the iconic and ghost
  forms, so ACE's insertion order differs from stock. Extra reads:
  - `load_json` for every buff uri in `get_buffs`. It runs `pairs(buff_data)`, so the order of the buff array
    follows the JSON table's pairs order;
  - food, pet food and animal feed `food` / `ground_form` JSON, and drink JSON including subcontainers;
  - `Region3:load` for `collision_size` (a `Point3` userdata);
  - `log:error('%s has no materials')` for mods not listed in catalog_logging.json.
- ACE fields per entry, on top of stock's:
  - shop and identity: rarity, sellable_only_if_wanted, alternate_uris, alternate_iconic_uris (post), is_placeable;
  - equipment: equipment_types (set), equipment_ilevel, injected_buffs;
  - storage and size: max_stacks, is_storage, fuel_capacity / storage_capacity, collision_size, warmth_radius,
    max_length;
  - buffs and combat: buffs, max_health, menace, sight_range, combat_range, combat_reach, inflictable_debuffs;
  - re-embarkation: reembark_max_count, remove, remove_uri;
  - consumables: consumable_effects, consumable_after_effects, unlocks_crop, consumable_buffs;
  - food and drink: food_servings, food_satisfaction, food_quality, food_attributes, is_pet_food, is_animal_feed,
    drink_servings, drink_satisfaction, drink_quality, drink_attributes;
  - other: is_buildable, fence_length, species_name, fuel_amount.
  - Stock fields: display_name, description, net_worth, sell_cost, rarity, shopkeeper_level, icon, category,
    is_item, materials, player_id, subject_override, deprecated, root_entity_uri, iconic_uri,
    equipment_required_level, equipment_roles, appeal, reembark_version, workshop_equivalents, combat_damage,
    combat_armor.
- ACE's callback `result` adds `specific_buyable`, and its server service adds `_shop_specific_buyable_items`.
- Alternate groups: `set_alternate_uris` (569-589) and `_set_alternate_uris` (591-598) are called through the module
  table, so they can be wrapped. They write the shared group table, the module map and `catalog_data.alternate_uris`.
  Entries in one group **share one table**. Readers: `radiant.entities.get_alternate_uris` / `get_alternate_iconic_uris`
  (`ace_entities.lua` 855-862), used by the place/build AI actions, `ace_job_info_controller.lua:68` and
  `ace_player_jobs_controller.lua:70,127`. Nothing outside catalog_lib calls `catalog_lib.get_alternate_uris`
  (ACE + 71 mods grep).

### 1.3 Entry points and triggers
| build | trigger | callback |
|---|---|---|
| server, title screen (13.1 s) | server Lua host at startup -> `stonehearth_server.lua` `radiant:init` (82-92) -> `create_service('catalog')` -> `initialize` | yes |
| client, title screen (~0.7 s) | client Lua host at startup -> `stonehearth_client.lua` `radiant:init` (44-53) -> `catalog_client` | no |
| client, load (~2.8 s) | client `load_game` -> RM reload #1 -> new client Lua -> `radiant:init` | no |
| server, load (2.9 s) | `LoadGame` -> RM reload #2 -> new server Lua -> `ScriptHost::LoadGame` "Creating modules" -> `radiant:init` | yes |

- `SERVICE_CREATION_ORDER` (`stonehearth/data/constants.json`): server `catalog` is 13th, before
  `world_generation` (24th); client `catalog_client` is 13th **[code]**.
- `world_generation` applies the biome's `applied_manifests` (`_radiant.res.apply_manifest`) in its `initialize`
  for loaded games (38-51, 90-96), so after the server catalog **[code]**.
- The RM is one process-wide object shared by both threads (load_time.md section 4). The client's load build can
  therefore overlap the server's restore **[inferred]**.
- Saves record `mods.hot_loaded_manifest_order` (e.g. `biomorph_land/biomorph_land_selected/manifest.json`; it
  mixes into catalog entities such as rabbit_statue and boulders) **[code: server_metadata.json]**.
- The engine function writing that key (`client_core_hot_loaded_manifest_order` 0x1F7010) reads it from
  ResourceManager+0x58 **[decomp]**.
- **Not checked: whether a load re-applies those manifests before the catalog builds.** If it does, the load-time
  catalog differs from the title-screen one.
- No mod found calls `load_catalog` itself (except AOC).

### 1.4 JSON read per build
- Per mod: one manifest (Lua cache).
- Per alias: canonical path, plus a full `load_json` (engine parse, mixins, Lua conversion, Lua cache) for every
  `.json` alias. stonehearth has ~3,344 aliases and ACE ~5,363 (manifest count).
- Per entity: its iconic and ghost JSON. ACE adds buff, food, drink and container JSON.
- AOC counted ~12k native resolutions per client session **[AOC]**.
- The census counts **5,103 entries that reach the callback with materials**. The whole catalog (iconic, ghost,
  no-material entries) is larger **[inferred]**.

## 2. What a cache must reproduce

### 2.1 Outputs
1. **The catalog table.**
   - Content: per-entry fields as above; values are strings, numbers, booleans, tables, and a `Point3` (ACE).
   - **Table sharing:**
     - iconic and ghost entries copy the parent's partial data, so they share its sub-tables (materials arrays and
       others);
     - alternate groups are shared tables;
     - in stock, sub-tables are the same objects as `radiant.resources`' cached JSON (materials, equipment_roles,
       workshop_equivalents, remove lists).
   - **Top-level insertion order:** pairs order reaches the UI. ACE's `catalog.js:46` runs `radiant.each` over
     the whole catalog.
2. **Server callback lists:**
   - `_shop_buyable_items` and ACE `_shop_specific_buyable_items`: **pairs order matters**. `shop.lua:220-232` and
     `traveler_component.lua:276-288` build arrays from pairs and pick randomly from them.
   - `_likeable_items`: array; random picks in `appeal_component.lua:174`.
   - `_all_entity_uris`: pairs in creative_mode `creative_mode_call_handler.lua:367`.
   - `_materials`: the Material objects, which also fill `SUBSETS_CACHE`.
   - `_materials_to_matching_uris`: already lazy, rebuilt from the entry order (PATCH 77 / baked stock patch).
   - The **callback sequence** includes the nil results for duplicates.
3. **ACE module state:**
   - the private `_all_alternate_uris` and its group tables (only readable through `catalog_lib.get_alternate_uris`);
   - each group's insertion order, since `products` sets are iterated with pairs.
4. **ACE catalog scripts** (`catalog_scripts.json`, mixin target):
   - the require-time side effects and the per-entity / per-alias calls;
   - ACE ships the file empty;
   - in the scanned set, only AOC fills it: `aoc/data/v785/catalog_scripts_mixin.json` with 4 scripts. These are
     AOC seams: alias resolution (V-785), config reserve (V-786), material subsets (V-529), templates (V-791);
   - skipping them changes AOC's behaviour.
5. **Global side effects of the stock build that later code relies on:**
   - `radiant.resources` `cached_json` and the engine's C++ JSON cache hold every alias, iconic, ghost and buff JSON;
   - `canon_memo` (session-wide) holds their paths;
   - `ENTITY_DATA_CACHE` fills on first use.
   - **Later readers then hit warm caches**:
     - lostems' client patch (`lostems_client.lua:52-72`) calls `get_entity_data(alias)` for every catalog key.
       It takes 0.38 / 0.43 s warm **[log]**; cold, it would redo most of the client build's JSON work.
     - shop and traveler call `get_net_worth(uri)` for every buyable uri.
     - The save restore loads the entities in the save.
   - With a cache, these loads move to the first reader. They do not go away.
   - AOC keeps a separate `v1365_lostems_skins.json` record (file name seen only), which fits this.
6. **Log lines:** about 274 ACE `has no materials` errors per build **[log]**. They vanish on a cache hit (cosmetic).

### 2.2 Order and determinism
- Lua 5.1 string hashes depend only on content (no seed), so the stock build is deterministic for identical inputs.
  Two exceptions:
  - tables keyed by table objects (ACE `checked`, the catalog's `_materials` keyed by tag tables). These are only
    used for membership or `rawget`;
  - the shared-RM race if a manifest is hot-loaded during a build (1.3) **[inferred]**.
- Replaying the **same insertion sequence into a fresh table** gives the same layout, and so the same pairs order.
- **Per-entry layout cannot be rebuilt from a snapshot.**
  - Lua 5.1 `t.k = nil` on an absent key creates a node (`luaV_settable` -> `luaH_set`).
  - ACE assigns many fields that may be nil (`catalog_data.max_stacks = ...`).
  - So an entry's pairs order depends on the exact assignment history.
  - No code found iterates an entry's fields (grep in stock, ACE and the 71 mods: only `ipairs` over arrays). The
    UI reads fields by name.
  - JSON-derived maps inside entries (e.g. `equipment_types`) are read by key only.
  - So: reproduce content, sharing, and the order of every table that is iterated; report the per-entry order
    in verify mode without certifying it.

## 3. Existing pieces in our repo **[code]**
- `patches\smod\stonehearth\services\server\catalog\catalog_service.lua` (baked; base games): `catalog_lazy_materials`
  with modes 0 / 1 / 2. It records alias, iconic and Material in load order, and its census line times `initialize`.
- `mods\stonehearth_expanded_ace\services\server\catalog\catalog_service_shim.lua` (338 lines; manifest override
  of the stock server service path):
  - it requires ACE's class, span-checks `initialize` 6-48 (`debug.getinfo` works in game) and replaces it with
    ACE's code plus the lazy map;
  - the fallbacks are `stock_catalog_service.lua`, then a no-op class.
  - **This is the server/ACE plug-in point** (its `catalog_lib.load_catalog(self._catalog, cb)` call, ~line 202).
- Docs:
  - `docs\material_memory.md`, F1. The note that most of the first 12.8 s is subsets contradicts the 2.5-2.9 s warm
    build, which includes all Materials. So Materials take <= ~2.9 s and the rest of the title build is cold
    paths and files **[inferred]**.
  - `docs\load_time.md`: sections 4/4b (RM lock, canon, JSON cache flushed per reload) and section 5 (AOC V-1124).
  - `docs\section_a_fps_load.md`: start -> load request ~19 s, request -> playable ~25 s.
- Hook:
  - `hook\src\load_fixes.h` `mod_hash_cache`:
    - it returns the engine's own SHA-256 text per module;
    - key: kind + path + fingerprint (`.smod`: size + mtime; folder: listing of every file's size and mtime);
    - it persists to `<game>\stonehearth_expanded_cache\mod_hashes.tsv`.
    - It does not yet keep a per-reload "module list with hashes" for Lua.
  - `canon_memo`: session-wide, never emptied at a reload.
  - `hook\src\lua_native.h` `hk_load` can put C closures into a module's table when that chunk loads. This is the
    way to give Lua a `key()` function.
  - `hook\src\json_cache.h`: the engine JSON cache (rm+0x518) holds ~180-210 MB of parsed trees in play.
- Tests to build on: `tools\luarun\tests\material_memory_test.lua` and `catalog_shim_fallback_test.lua`, both run on
  both Lua DLLs.
- Storage API (stock `radiant/modules/mods.lua` 23-37): `_host:read_object / write_object / remove_object /
  enum_objects(modname, path)`. Files land in `<game>\saved_objects\<mod>\<path>.json`. In the dev copy, AOC's
  records sit there: `v1124_catalog_server.json` 4.8 MB, `_client` 4.6 MB, with `_b` slots in the live folder.

## 4. Design sketch

### 4.1 Key (all must match; any change = stock build + new record)
- K1: our cache format and code version.
- K2: side (server / client). It can be dropped later if verify shows the two sides record the same thing.
- K3: the ordered `get_mod_list()`, each name bound to the engine content hash, type and path of its module in the
  **current RM reload**.
  - Supplied by the hook: record the (path, hash) list per reload, both on cache hits and engine hashes, and keep
    the last completed reload.
  - This covers every mod's JSON, mixins, overrides, catalog_scripts mixins, constants and our patched smods /
    stonehearth_expanded_ace.
  - Alternative without the hook: AOC's notes say `radiant:discover_mods_and_version` (server) and
    `radiant:get_all_mods` (client) answer synchronously **[AOC; unverified]**.
- K4: the RM's hot-loaded manifest list at build start (RM+0x58 **[decomp, offset to confirm]**). It is empty today
  at the title screen. It must also be unchanged at build end; otherwise do not record.
- K5: engine build (the hook's existing 1.1.0.949 check) and Lua DLL identity (ours or the original), because the
  pairs order depends on the VM's table code.
- K6: values read from outside the files: `stonehearth.constants.shop.SALE_MULTIPLIER` as Lua sees it at build
  time, plus the config read-set of the build (keys read via `get_config` / `get_global_config` during recording,
  stored with their values and compared on use; empty for stock and ACE).
- Not in the key: language (the catalog holds i18n keys), the save, our other switches (lazy materials works on
  the replayed callbacks).

### 4.2 Stand-down rules (stock build, nothing recorded, one log line with the reason)
- No hook `key()`.
- An unknown catalog_lib or service (span or md5 check: stock 1.1, ACE e38fec63).
- Any enabled catalog script. **Today that means every AOC game** (until D.0 decides).
- A hot-loaded manifest in the RM.
- A duplicate mod name or a module without a hash.
- The build raised an error.
- The encoder met an unknown value type (a function, userdata other than Point3, NaN key).
- The recorded insertion count does not equal the final key count (a `rawset` bypass).

### 4.3 Recording (miss): the stock build runs unchanged, lightly watched
- Catalog insertion order: a temporary metatable `{__newindex = log + rawset}` on the catalog table (removed after).
  `__newindex` fires exactly once per new key. In Lua 5.1, `luaV_settable` calls `luaH_set` before the metamethod,
  so the node layout equals an unwatched build. Prove this on both DLLs offline.
- Callback sequence: our service wraps `added_cb` and logs (alias, nil or flags, entry).
- ACE: wrap `catalog_lib.set_alternate_uris` / `_set_alternate_uris` and log the calls in order.
- After the build:
  - walk the graph from the catalog, the logs and the alternate groups;
  - give every table an id (sharing kept);
  - store per table its keys in pairs order.
- Encode into one object:
  - a string table;
  - numbers as `%.17g` strings (exact round trip; libjson's number output is not relied on);
  - Point3 as a tagged triple;
  - tables as flat integer arrays;
  - the catalog insertion list, the callback list and the alternate-call list;
  - the key text and counts.
- Write the record into the older of 2 slots per side (`saved_objects\stonehearth_expanded\catalog_<side>_a/_b`
  plus a small index), then read it back once and compare. This meets the user's "last 2 mod sets" decision by
  overwriting, and `remove_object` exists for clean-up.
- Size: AOC's records for the same ACE set are 4.6-4.8 MB per side. A string table plus integer arrays should be
  about 2-4 MB per side **[estimate; measure on the first record]**.

### 4.4 Replay (hit)
1. Decode the record. Build every table, then fill fields in the stored order.
2. Insert the entries into the service's catalog table (`_catalog` / `_sv.catalog`) in the recorded order.
3. ACE:
   - run the logged `set_alternate_uris` calls through ACE's own functions;
   - mirror the 20-line post-processing (104-127), with module-map writes through `_set_alternate_uris`;
   - iterate a mirror map built by the same insertion sequence, to copy ACE's insert-while-iterating behaviour.
4. Prologue: read `catalog_scripts.json` as ACE does; with no enabled script, nothing needs `require`.
5. Server only: call the **real callback** in the recorded order with rebuilt `result` structs (or nil). Stock,
   ACE and our lazy-map lists, and the Material objects, are then made by the original code.
6. Log one census line: hit or miss, key, entries, ms.

### 4.5 Plug-in points
- Server, ACE game: the shim's `initialize`. Server, base game: the baked patched `catalog_service.lua`.
- Client, both: a new baked patch of `stonehearth/services/client/catalog_client/catalog_client_service.lua`. ACE
  does not override this file.
- One shared baked module (e.g. `stonehearth/lib/catalog/stonehearth_expanded_catalog_cache.lua`) that the hook
  equips with `key()`.
- Switch `mods.stonehearth.stonehearth_expanded_catalog_cache`: 0 = off, 1 = on, 2 = verify. A hook-side key
  switch would also go into `packaging\features.player.ini`, plus a `-Check` of the smod diffs.

### 4.6 Validation
- **Offline (luarun):**
  - Fixture: a JSON-input dump from one game run (every `load_json` result, the alias lists, the mod list), plus
    synthetic cases (alternate merges, duplicate aliases, nil results, Point3, floats such as `quality - 0.1*n`,
    strings with quotes, `\0` and UTF-8).
  - Run the real stock / ACE catalog_lib and the 3 services twice: a plain build, then
    record -> encode -> decode -> replay.
  - Deep compare:
    - content, and the identity graph as a bijection;
    - pairs order of the catalog, both buyable sets, all_entity_uris, likeable, every alternate group, and
      `get_alternate_uris` for every uri;
    - lazy-map lookups for every material id;
    - the Material ids.
  - Per-entry order: reported only.
  - Run on both Lua DLLs.
  - Mutations that must fail: drop an entry, swap two insertions, split a shared table, round a float, drop a nil
    callback, drop an alternate call.
- **In game (mode 2):**
  - Replay first into scratch tables (it writes ACE's module map) and snapshot `get_alternate_uris`.
  - Then run the stock build into the live tables (it resets the module map) and compare everything as offline.
  - Log mismatch counts. The game keeps the stock result.
  - Runs: the 200 save (ACE and the mods), a base-game run (no ACE), and one MP session (host + joined client).
    Biomorph or another hot-manifest save settles the open point in 1.3.
- **Timing (after 0 mismatches):** "on" runs against the existing benchmark. Measure the whole of game start ->
  load request and request -> playable, not only the census line (2.1 item 5), plus the first shop / traveler
  stall and the Lua / engine JSON-cache memory.

### 4.7 Risks
- **Moved cost:**
  - cold JSON for the first later readers: lostems, the shop / traveler scans of the buyable set, the restore's
    paths (canon_memo is no longer warmed at the title);
  - possibly an in-game stall at the first shop.
  - Upside: less Lua `cached_json` and fewer engine JSON trees (memory).
- **Stale key:** `mod_hash_cache` trusts size + mtime. An edit that keeps both already gives a stale mod hash;
  with the catalog cache it now also gives a stale catalog. An optional canary would rebuild a few entries from
  JSON on a hit (not for entries in ACE alternate groups, because of module state).
- **AOC:** the cache stands down whenever AOC's catalog scripts are enabled. Making ours overtake AOC's V-1124
  needs D.0 work: AOC's scripts are also install seams for AOC's other patches.
- **Runtime additions:** none found. ACE, the 71 mods and our mods only write the catalog inside catalog_lib.
  Only lostems changes the client catalog afterwards, and it runs after the build either way.
- **Identity with the JSON cache is lost:** entries' sub-tables become private copies. This only matters to a
  mutator (none found), or as a `_materials` key, which gives an equal Material object at a little more memory.
- **The ACE post-processing quirk** (insert while iterating) must be mirrored exactly. Verify mode covers it.
- **Shared-RM race and hot-loaded manifests:** guarded by K4 and the check at build end.
- **Storage:**
  - `write_object` speed and limits on a multi-MB object are untested;
  - a torn write gives a parse failure, which counts as a miss;
  - a hook-native binary store (temp file + `MoveFileEx`, like `mod_hashes.tsv`) is the fallback if reading the
    JSON costs too much.
- **Expected gain:** at most ~19 s of build time per launch + load (13.1 + ~0.7 + ~2.8 + 2.9). Minus:
  - Material creation, which stays in the server builds (<= ~2.9 s each);
  - replay cost (~0.1-0.3 s per build **[estimate]**);
  - the moved JSON (lostems alone ~2-3 s on the client).
  - A realistic net is **-8 to -12 s to the load request and -2 to -4 s per load [estimate]**. It must be measured.

## 5. Open points to check
1. Does the engine re-apply `hot_loaded_manifest_order` before the load-time catalog builds? Confirm RM+0x58 and how
   it is cleared at a reload.
2. The real per-build split on the client (add census lines to the client service), and how much of the 13.1 s is
   Material objects versus cold paths and files.
3. `write_object` / `read_object` time for ~3 MB, and whether `_host` takes an explicit mod name for both VMs.
4. ~~Whether `radiant:get_all_mods` / `discover_mods_and_version` are synchronous in Lua~~ yes, both at once (section 8, Open 1).
5. AOC interplay for D.0: which of its 4 catalog scripts must still run when our cache replays.

## 7. Probe result (2026-12-11, run 20261211_171845, 200 save, ACE + the user's ~110 mods, 4x)

Measured with `json_cache=3` + the dev-only mod `tools\probe_mods\shexp_catalog_probe` (`tools\catalog_probe_report.ps1`;
the split by side / phase came from a scratch script over the same files). The first try (run 20261211_171127) missed the
title build: the JSON hook was installed 5.5 s after start, behind ~200 other hooks (~27 ms each); in mode 3 it now goes first.

| | |
|---|---|
| builds | server title 13,757 ms; client title 578 ms; client load 2,139 ms; server load 2,245 ms |
| files first loaded by the server title build | 21,389 paths, **9,380 ms** in the engine's cold get-or-load (file read + parse) |
| of those, asked for again during start-up | 15,010 paths, 7,083 ms cold - almost all by **lostems** (its "Client catalog patching" re-loads every catalog uri on the client: 11,990 requests in 0.5 s at the title, the same again at the load) |
| asked for again only in the game | 2,551 paths, 1,001 ms cold (engine 819 ms: entities in the save; server Lua 2,860 ms counted where also asked at the title) |
| never asked for again | 3,828 paths, 1,296 ms cold |
| the build's own work (not JSON) | 13,757 - 9,380 = ~4.4 s |

What a cache would save (estimate from these numbers, to be measured end to end):
- **Start-up, without lostems:** ~12 s of the 13.8 s (only ~1.7 s of the cold JSON is asked for again at the title, by
  the engine and server Lua).
- **Start-up, with lostems (the user's mod set):** ~6-7 s: lostems pulls 6.9 s of that JSON in right away, cold instead
  of from the client build's warm copies.
- **Each load:** the two load builds (~4.4 s together) minus ~1 s of JSON that moves into the load (plus lostems'
  re-reads, which then convert to Lua instead of hitting Lua's cache): ~2-3 s.
**Worth it: yes** (6-12 s off every start, 2-3 s off every load; base game 0 s today because it has no cache either).
Next: the recorder / replay (section 4) with the offline deep compare, then a verify mode run, then an end-to-end timing
against these numbers.

## 8. Implementation (2026-12-11, offline only; switch default OFF, nothing run in game yet)

Code:
- The module: `patches\smod\stonehearth\services\client\catalog_client\catalog_client_service.lua` (the smod diffs cannot
  add files; ACE does not override this file, so it is the one catalog file every game loads unchanged). The client
  service calls it, and the class carries it as `stonehearth_expanded_catalog_cache`.
- Server plug-ins: our patched stock `catalog_service.lua` (`stonehearth_expanded_catalog_load`) and the ACE shim
  (`catalog_service_shim.lua`, `catalog_load`) require the client service file and call
  `cache.load_catalog('server', catalog_lib, catalog, cb)`; without it, the stock call as before.
- Switch `mods.stonehearth.stonehearth_expanded_catalog_cache`: 0 / unset = off (exactly the stock call, nothing read or
  written), 1 = on, 2 = verify.

How it works (section 4, with these choices):
- **Catalog code pinned:** load_catalog's file picks the flavour (stock / ACE); every function of the module table
  must be that file's with the known line span (stock: 6 functions; ACE 0.9.6.23 e38fec63: 14), and every known one
  must be there. A wrapper by another mod, another ACE version or a missing function -> stock build.
- **Key:** format, side, flavour, `SALE_MULTIPLIER` (%.17g), `get_mod_list()` and `native_key()` (each mod's content
  hash, hot-loaded manifests, engine build, Lua DLL). **`native_key` does not exist yet**, so the cache stands down
  everywhere today ("no mod hashes from the hook"). The key is read again after a recording build; a change -> not
  recorded.
- **Recording build (miss):** the stock build runs with a `__newindex` watch on the catalog (Lua 5.1 creates the node
  before the metamethod, so the layout equals an unwatched build: the offline test compares pairs order with the plain
  build), the callback wrapped (alias, result, catalog inserts before it, and what it reads: materials and iconic uri),
  and ACE's `_set_alternate_uris` wrapped (every write in order). Checks: every catalog key went through the watch,
  nothing the callback read changed afterwards.
- **Encoding:** one string table (escaped to printable ASCII without `% | " \`) and one comma list of integer codes:
  points, every table once (shared tables stay shared; pairs order kept), the catalog in insertion order, the callbacks
  and the alternate writes. Numbers as their `%.17g` text (round trip checked; inf / -inf / nan by name; -0 kept). Only
  strings, numbers, booleans, tables and Point3 (checked by `Point3(x, y, z) == v`) are accepted; anything else -> not
  recorded. ACE's group tables are built by history on replay (their content is not stored).
- **Self-check before writing:** the encoded record is decoded and replayed into scratch tables (ACE's
  `_set_alternate_uris` replaced by the same 3 lines on a map of our own) and compared with the real build: content,
  table sharing (one to one), pairs order of the catalog and every alternate group, the callback list, every uri's
  alternate group. Any mismatch -> not recorded (logged with the first difference).
- **Storage:** `radiant.mods.write_object` -> `saved_objects\stonehearth\stonehearth_expanded_catalog_<side>_a / _b`
  plus `_index` (key and lengths per slot, the slot for the next record). The slot is dropped from the index before it is
  rewritten, the record is read back and compared, and only then indexed; a hit moves "next" to the other slot, so the
  two most recently used mod sets stay (the user's "last 2"). A torn or unreadable record = a miss.
  The three storage closures call `radiant.mods.*_object` as a plain call: the engine takes the module name 3 stack
  levels up, and a Lua tail call (`return f()`) leaves a "(tail call)" frame there. The first offline run caught this.
- **Replay (hit):** ACE's history first (every logged `_set_alternate_uris` call through ACE's own function, with an
  empty catalog so no entry is touched; a mirror map receives the same inserts), then ACE's post-processing
  (`catalog_lib.lua` 104-124) on the mirror with each group's recorded iconic group. Then the catalog entries in
  insertion order, each recorded callback right after the insert it followed. The service's own callback makes the
  Material objects and lists.
- **Verify (2):** the record is replayed into scratch tables first (through ACE's own map, which the stock build then
  starts over), then the stock build runs for the game and both are compared as in the self-check; one log line with the
  counts. Without a record, verify mode records.
- **Stands down** (stock build, one log line): no key; unknown catalog code; ACE catalog scripts enabled (AOC); a
  second build in one Lua state (every build counts, also with the switch off); a non-empty catalog table or one with a
  metatable.

Offline test `tools\luarun\tests\catalog_cache_test.lua` (stock's and ACE 0.9.6.23's real `catalog_lib.lua`, ACE's
server catalog service through our shim, our patched stock server service, the client service; every alias of the stock
and ACE manifests from the extracted files, file(...) resolved, mixins not applied; plus a made-up mod with the hard
cases):

| flavour / side | entries | record (strings + codes) | replay (offline) |
|---|---|---|---|
| stock server | 2,276 | 0.36 + 0.32 MB | 0.02 s |
| stock client | 2,276 | 0.36 + 0.26 MB | 0.02 s |
| ACE server | 7,862 | 1.32 + 1.51 MB | 0.11 s |
| ACE client | 7,862 | 1.32 + 1.28 MB | 0.23 s |

332 checks pass: off / record / replay / verify give the same catalog (content, sharing, pairs order), the same server
lists (buyable sets and their order, likeable, all_entity_uris and its order, Material count, every lazy material lookup
and its order) and the same ACE alternate group for every uri; the stand-downs; other mod sets (slot b, then the older
slot overwritten); a key change during the build; a record that reads back different; a torn record.

Open, in this order:
1. ~~The key~~ **done 2026-12-12 (977fa0cc, 5e89a54c): the key is Lua, no hook code.** Probe runs
   `runs\20261212_000141` / `_000456` (dev-only probe `tools\probe_mods\shexp_modhash_probe`):
   - server: `radiant:discover_mods_and_version` answers a Lua `_radiant.call` at once (~1 ms) with
     `{ mods = { [name] = { hash (40 hex), modType, clientOnly, steamFileId, title, visibility } }, version =
     '1.1.0.949', mod_order (75), client_only_mods, hot_loaded_manifest_order }`;
     `radiant:get_all_mods` cannot dispatch on the server (the probe file failed to load on that call);
   - client: `radiant:get_all_mods` answers at once (~2 ms) with every INSTALLED mod (117 here, not only the 75
     loaded): `{ name, hash, modType, userEnabled, status, flag, hasBuildingTemplates, steamFileId, title }`;
     `discover_mods_and_version` never answers on the client.
   - Key now: Stonehearth Expanded's version (version.json: our Lua DLL and code), the engine version (server), and
     `name=hash/type` for every mod of `get_mod_list()` in order; on the client every installed copy of a name
     (cy_bard is installed twice: a `mods\` folder and a Workshop copy), sorted. Stock build on: a hot-loaded
     manifest, a loaded mod without a hash, no answer at once, no version.json. `M.native_key` (a hook key) still
     overrides, for the offline tests.
2. Verify mode in game on the 200 save (ACE + the user's mods), a base-game run and an MP join.
   - **Run 1, 2026-12-12 00:13** (`runs\_c1_verify\20261212_001317_noaoc`, switch 2, ACE + ~110 user mods, no AOC):
     server title build recorded (stock 13177 ms, 11841 entries, 32411 tables, 6407 callbacks, 192 alternate
     writes, record 1.9 + 2.9 MB, encode 187 ms, check 213 ms, write 34 ms); the load build verified against it:
     32412 tables, **0 mismatches, 0 callback mismatches**, replay 156 ms vs stock build 2186 ms (warm). Client:
     stood down (two installed copies of cy_bard), fixed in 5e89a54c. Game checks all PASS (0 asserts, 0 JS
     errors), 15.04 t/s.
   - **Run 2, 2026-12-12 00:19** (`runs\_c1_verify\20261212_001943_noaoc`, after 5e89a54c): the server's title
     build was a miss (stonehearth.smod had been rebuilt, so its content hash and the key changed: as it should) and
     recorded slot b; the client's title build (591 ms) recorded slot a. At the load both verified: **client 26,005
     tables, server 32,412 tables, 0 mismatches, 0 callback mismatches** (replay 143 / 156 ms vs stock 2,156 / 2,215
     ms warm). All game checks PASS, 15.0 t/s.
3. "On" timing against section 7 (start -> load request, request -> playable, first shop, Lua / JSON memory).
   - **Done 2026-12-12 00:45-01:02** (`runs\_c1_timing\*`, game runs 20261212_004518 .. _005908; 200 save, ACE + the
     user's ~110 mods, 4x, 120 s each, back to back, warm file cache; `tools\load_times.ps1`; base-game column from
     `docs\section_a_fps_load.md`):

     | 200 save | base game | cache off (2 runs) | cache on, a hit (2 runs) |
     |---|---|---|---|
     | game start -> load request | 41.7 s | 19.0 / 18.7 s | **16.1 / 15.4 s** |
     | load request -> playable | 75.4 / 73.9 s | 24.6 / 24.6 s | 24.5 / 23.9 s |
     | private memory at ~180-190 s | | 6,500 / 6,449 MB | **6,248 / 6,253 MB** |
     | ticks/s; Lua updates >= 100 ms | | 14.97 / 15.09; 37 / 42 | 15.05 / 15.11; 36 / 36 |

     The builds: server title 12.4 s (stock, cold) -> replay 2.4-2.5 s (with its 6,407 callbacks: Material objects,
     shop and lazy lists); client title 0.59 s -> 0.13 s; server load 2.2 s -> 1.8 s; client load 2.2 s -> 0.13 s. The
     first run after a mod change records (a miss): 20.7 s to the load request (+1.9 s over off: encode / check /
     write ~0.4 s per side, and that run came right after the smod rebuild).
     **Worth it: yes.** -3.1 s (16 %) on every start, -0.4 s on every load, ~200-250 MB less memory (inferred: the
     ~21,000 catalog JSON files the stock title build parses into the engine's JSON cache are no longer loaded),
     no change to the tick rate or long Lua updates. Cost: up to 4 records in `saved_objects\stonehearth\` (~4.8 MB
     each). Less than section 7's estimate of 6-7 s at the start: the rest of the title start runs alongside.
   - Still open before default-on: a game without ACE (stock flavour: offline tests only so far), an MP join, and
     the user's yes (it writes cache files).

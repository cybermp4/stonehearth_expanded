-- stonehearth_expanded_ace PATCH 77 catalog_lazy_materials (exact; on by default, off: mods.stonehearth.stonehearth_expanded_catalog_lazy_materials
-- = 0; 2 = verify; docs\material_memory.md). Loaded through this mod's manifest override of
-- stonehearth/services/server/catalog/catalog_service.lua (ACE overrides the same path; this mod loads after ACE).
--
-- Why an override: stonehearth's radiant:init makes every service, the catalog among them, right after stonehearth's
-- own server script, before any later mod's server script loads. So no code in stonehearth_expanded_ace_server.lua can
-- run before the catalog's initialize (in-game runs 20261123_120007 and _123453: "the catalog service was made before
-- this patch could apply", at required_loaded and at file load alike). This file is what create_service requires: it
-- loads ACE's own file by ACE's path (not overridden), patches it, and returns ACE's class.
--
-- ACE's CatalogService:initialize (catalog_service.lua:6-48) fills _materials_to_matching_uris at load. For EVERY subset
-- id of every catalog entry's material tags (2^n - 1 per entry) it makes or extends a table of the entry's iconic uri and
-- alias. The 200 save has items with 20 tags (2,170,889 subset ids in game). The map is only read by key, through
-- get_materials_to_matching_uris()[id]: ACE's craft orders (ace_craft_order.lua:369, 432), its fertilizer range
-- (ace_farming_service.lua:224, find_field_to_fertilize_with_quality_fertilizer.lua:23) and stock craft_order.lua:218.
-- Each iterates the one id's uris for an order-free result (any match, a count, min / max).
-- With the switch on, initialize is ACE's code except that each entry with materials is recorded (alias, iconic uri,
-- Material object) in load order instead. An id's uri table is built the first time it is looked up, from the same
-- Material subset tables, entry by entry in load order (iconic uri first, as ACE does), and then kept. An id that no
-- entry has stays nil. So every lookup returns a table with the same uris, inserted in the same order. The Material
-- subset tables never change after they are made (material.lua). 2 = verify: ACE's full map is built as well, every
-- lookup is answered from it, and the lazy table is compared with it each time (mismatches logged; at most one count
-- line a minute). A census line at the end of initialize gives the entries, the time it took, and in verify mode ACE's
-- map size. If ACE's file is not the 0.9.6.21b / 0.9.6.22 one (same code in both; span check), ACE's class is returned
-- unchanged.
--
-- This file never raises (beta 3 security re-check, finding 1): the game cannot load without a catalog service, and an
-- ACE update could move or drop ACE's file. The game's require (radiant/lib/env.lua) answers nil for a module it cannot
-- find and raises for one that fails while loading; both count as "did not load" here. The class comes from the first
-- of these that loads, and when it is not case 1 one log line names the case and why:
--   1. ACE's file by ACE's own path (as before; the only case in which the patch can apply);
--   2. the file ACE's own manifest names for the stock path (an ACE update that moved its file; the patch then stands
--      down, its span check does not match a moved file);
--   3. our copy of the stock catalog service (stock_catalog_service.lua; ACE's file and its manifest target both failed,
--      or ACE is not loaded at all): the game loads, ACE's catalog additions are missing in it;
--   4. if even that fails, a class whose initialize does nothing (the game's own errors follow, but not from here).
local ACE_FILE = 'stonehearth_ace/services/server/catalog/catalog_service.lua'
local ACE_MODULE = 'stonehearth_ace.services.server.catalog.catalog_service'
local STOCK_PATH = 'stonehearth/services/server/catalog/catalog_service.lua'    -- the path ACE's and our manifest override
local STOCK_COPY = 'stonehearth_expanded_ace.services.server.catalog.stock_catalog_service'

local function log(msg)   -- (never lets a log problem break the catalog's load)
   pcall(function()
      radiant.log.write_('stonehearth_expanded_ace', 0, (('stonehearth_expanded_ace: ' .. tostring(msg)):gsub('%%', '%%%%')))
   end)
end
local function short(s)
   s = tostring(s)
   return #s > 200 and (s:sub(1, 197) .. '...') or s
end
-- a module that loads as a table, or nil and why not (a raised error or another value)
local function try_require(name)
   local ok, m = pcall(require, name)
   if ok and type(m) == 'table' then
      return m
   end
   return nil, ok and ('it returned a ' .. type(m)) or short(m)
end
-- the module ACE's own manifest names for the stock catalog path, or nil and why not
local function ace_manifest_module()
   local ok, manifest = pcall(function() return radiant.resources.load_manifest('stonehearth_ace') end)
   if not ok or type(manifest) ~= 'table' or type(manifest.overrides) ~= 'table' then
      return nil, 'ACE\'s manifest is not readable'
   end
   local target = manifest.overrides[STOCK_PATH]
   if type(target) ~= 'string' then
      return nil, 'ACE\'s manifest has no override of ' .. STOCK_PATH
   end
   -- "file(services/...)" as written in ACE's manifest.json, or a path the engine has already resolved ("/stonehearth_ace/...")
   local rel = target:match('^%s*file%((.-)%)%s*$') or target:match('^%s*/?stonehearth_ace/(.-)%s*$')
   if not rel or rel == '' then
      return nil, 'ACE\'s override target ' .. short(target) .. ' is not a file of ACE'
   end
   if rel:find('..', 1, true) then
      return nil, 'ACE\'s override target ' .. short(target) .. ' is not a plain file of ACE'
   end
   rel = rel:gsub('^[%./]+', ''):gsub('%.lua$', '')
   if rel == '' or not rel:match('^[%w_/]+$') then
      return nil, 'ACE\'s override target ' .. short(target) .. ' is not a plain file of ACE'
   end
   return 'stonehearth_ace.' .. (rel:gsub('/', '.'))
end

local CS, CS_SOURCE, CS_WHY
do
   local why_ace, why_manifest, why_stock
   CS, why_ace = try_require(ACE_MODULE)
   CS_SOURCE = 'ace'
   if not CS then
      local target, why = ace_manifest_module()
      if target and target ~= ACE_MODULE then
         CS, why_manifest = try_require(target)
         if CS then
            CS_SOURCE = 'manifest'
            CS_WHY = string.format('ACE\'s catalog service did not load from %s (%s); loaded %s, the file ACE\'s manifest names',
                  ACE_MODULE, tostring(why_ace), tostring(target))
         else
            why_manifest = target .. ': ' .. tostring(why_manifest)
         end
      else
         why_manifest = target and 'it names the same file' or why
      end
      if not CS then
         CS, why_stock = try_require(STOCK_COPY)
         CS_SOURCE = 'stock'
         CS_WHY = string.format('ACE\'s catalog service did not load (%s: %s; ACE\'s manifest: %s): the STOCK catalog service '
               .. 'is used so the game loads; ACE\'s catalog additions are missing in this game', ACE_MODULE, tostring(why_ace),
               tostring(why_manifest))
         if not CS then
            CS_SOURCE = 'none'
            CS_WHY = CS_WHY .. string.format('; our stock copy did not load either (%s): a catalog service that does nothing',
                  tostring(why_stock))
            local ok, cls = pcall(function() return class() end)
            CS = ok and type(cls) == 'table' and cls or {}
            CS.initialize = function() end
         end
      end
   end
end
local okl, catalog_lib = pcall(require, 'stonehearth.lib.catalog.catalog_lib')   -- the module ACE's file uses
if not okl or type(catalog_lib) ~= 'table' then
   catalog_lib = nil
end
-- the catalog cache (roadmap 1.1 C.1; off by default) lives in stonehearth.smod's client catalog service file (which
-- explains it); without it, ACE's build as before
local function catalog_load(catalog, added_cb)
   local ok, ccs = pcall(require, 'stonehearth.services.client.catalog_client.catalog_client_service')
   local cache = ok and type(ccs) == 'table' and ccs.stonehearth_expanded_catalog_cache
   if type(cache) == 'table' and type(cache.load_catalog) == 'function' then
      return cache.load_catalog('server', catalog_lib, catalog, added_cb)
   end
   return catalog_lib.load_catalog(catalog, added_cb)
end
local function same_span(fn, file, first, last)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string' and info.source:find(file, 1, true) ~= nil
         and info.linedefined == first and info.lastlinedefined == last
end
local function mode_setting()   -- our switch rule: off 0 / false / "off", on 1 / true / "on", 2 = verify, unset = 1
   local ok, v = pcall(function() return radiant.util.get_global_config('mods.stonehearth.stonehearth_expanded_catalog_lazy_materials', nil) end)
   if not ok or v == nil then
      return 1
   end
   local s = type(v) == 'string' and v:lower():match('^%s*(.-)%s*$') or v
   if s == false or s == 0 or s == '0' or s == 'false' or s == 'off' then
      return 0
   elseif s == true or s == 1 or s == '1' or s == 'true' or s == 'on' then
      return 1
   elseif s == 2 or s == '2' then
      return 2
   end
   log('setting mods.stonehearth.stonehearth_expanded_catalog_lazy_materials = ' .. tostring(v) .. ' is not a switch value (off: false / 0 / "0" / '
         .. '"false" / "off"; on: true / 1 / "1" / "true" / "on"; 2 = verify); its default (1) is used')
   return 1
end
local function now_us()
   local ok, t = pcall(function() return _host:get_realtime_us() end)
   return ok and type(t) == 'number' and t or nil
end
local function same_keys(a, b)
   if a == nil or b == nil then
      return a == nil and b == nil
   end
   for k in pairs(a) do
      if b[k] == nil then return false end
   end
   for k in pairs(b) do
      if a[k] == nil then return false end
   end
   return true
end

local function install(mode)
   if type(CS) ~= 'table' or not same_span(CS.initialize, ACE_FILE, 6, 48) or not same_span(CS.get_materials_to_matching_uris, ACE_FILE, 58, 60) then
      return 'CatalogService is not the ACE 0.9.6.21b / 0.9.6.22 one (' .. ACE_FILE .. ':6-48, 58-60); ACE\'s class is used unchanged'
   end
   if type(catalog_lib) ~= 'table' or type(catalog_lib.load_catalog) ~= 'function' then
      return 'catalog_lib.load_catalog not found; ACE\'s class is used unchanged'
   end
   local verify = mode == 2
   local n = { entries = 0, built = 0, missing = 0, checked = 0, bad = 0 }
   rawset(CS, '_stonehearth_expanded_catalog_lazy_stats', n)                         -- (offline test)
   local announced, last_report = false, nil
   local function report()
      local ok, t = pcall(radiant.get_realtime)
      if not ok or type(t) ~= 'number' or (last_report and t - last_report < 60) then
         return
      end
      last_report = t
      log(string.format('catalog_lazy_materials: %d catalog entries with materials; %d ids looked up (%d with uris, %d without)%s',
            n.entries, n.built + n.missing, n.built, n.missing,
            verify and string.format('; verify: %d lookups compared, %d mismatches', n.checked, n.bad) or ''))
   end

   -- ACE's catalog_service.lua:6-48, with the map built on demand (the loop of lines 29-41 replaced)
   CS.initialize = function(self)
      local t0 = now_us()
      -- Create a new catalog every time in case the json changed.
      self._catalog = {}
      self._shop_buyable_items = {}
      self._shop_specific_buyable_items = {}
      self._likeable_items = {}  -- Items that can be chosen to like/love/dislike by the appeal system.
      self._materials = {}
      self._all_entity_uris = {}

      local rec_alias, rec_iconic, rec_material, count = {}, {}, {}, 0
      local full = verify and {} or nil                              -- verify: ACE's own map, as ACE builds it

      catalog_load(self._catalog, function(full_alias, result)
         if result and result.catalog_data then
            if result.buyable then
               rawset(self._shop_buyable_items, full_alias, true)
            end
            if result.specific_buyable then
               rawset(self._shop_specific_buyable_items, full_alias, true)
            end
            if result.likeable then
               table.insert(self._likeable_items, full_alias)
            end
            if result.catalog_data.materials then
               local material_object = self:get_material_object(result.catalog_data.materials)
               count = count + 1
               rec_alias[count] = full_alias
               rec_iconic[count] = result.catalog_data.iconic_uri or false
               rec_material[count] = material_object
               if full then
                  for material_id, _ in pairs(material_object.material_subsets) do
                     local entry = full[material_id]
                     if not entry then
                        entry = {}
                        full[material_id] = entry
                     end
                     if result.catalog_data.iconic_uri then
                        entry[result.catalog_data.iconic_uri] = true
                     end
                     entry[full_alias] = true
                  end
               end
            end
         end

         self._all_entity_uris[full_alias] = full_alias
      end)
      n.entries = count

      local built, misses = {}, {}
      local function build(material_id)                        -- the uris of every recorded entry that has this id
         local entry
         for i = 1, count do
            if rawget(rawget(rec_material[i], 'material_subsets'), material_id) then
               entry = entry or {}
               local iconic = rec_iconic[i]
               if iconic then
                  entry[iconic] = true
               end
               entry[rec_alias[i]] = true
            end
         end
         return entry
      end
      local function lookup(material_id)
         if not announced then
            announced = true
            log('catalog_lazy_materials: patched code is running (first material id looked up)')
         end
         if material_id == nil or material_id ~= material_id then  -- map[nil] / map[NaN] read nil in ACE's map too
            return nil
         end
         local entry = built[material_id]
         if entry == nil and not misses[material_id] then
            entry = build(material_id)
            if entry then
               built[material_id] = entry
               n.built = n.built + 1
            else
               misses[material_id] = true
               n.missing = n.missing + 1
            end
         end
         return entry
      end
      if verify then
         -- every lookup goes through __index (nothing is stored in the map) and is answered with ACE's table
         self._materials_to_matching_uris = setmetatable({}, { __index = function(_, material_id)
               local mine = lookup(material_id)
               local ace = full[material_id]
               n.checked = n.checked + 1
               if not same_keys(mine, ace) then
                  n.bad = n.bad + 1
                  if n.bad <= 20 then
                     log(string.format('catalog_lazy_materials: VERIFY mismatch for material id %s', tostring(material_id)))
                  end
               end
               report()
               return ace
            end })
      else
         self._materials_to_matching_uris = setmetatable({}, { __index = function(map, material_id)
               local entry = lookup(material_id)
               if entry ~= nil then
                  rawset(map, material_id, entry)                   -- the next lookup is a plain read
               end
               report()
               return entry
            end })
      end
      -- census: the entries, the time initialize took, and in verify mode ACE's map size
      local census = ''
      if full then
         local ids, uris = 0, 0
         for _, e in pairs(full) do
            ids = ids + 1
            for _ in pairs(e) do uris = uris + 1 end
         end
         census = string.format('; verify: ACE\'s map has %d ids, %d uri entries', ids, uris)
      end
      local t1 = now_us()
      log(string.format('catalog_lazy_materials: %d catalog entries with materials recorded; initialize %s%s', count,
            (t0 and t1) and string.format('%.0f ms', (t1 - t0) / 1000) or '(no clock)', census))
   end
   return nil
end

pcall(function()   -- (nothing below may keep the catalog service from being made)
   rawset(CS, '_stonehearth_expanded_catalog_source', CS_SOURCE)                    -- (offline test)
   if CS_SOURCE ~= 'ace' then
      local result = 'NOT applied (' .. tostring(CS_WHY) .. ')'
      rawset(CS, '_stonehearth_expanded_catalog_lazy_result', result)               -- (offline test)
      log('catalog_lazy_materials: ' .. result .. ' (manifest override shim)')
      return
   end
   local mode = mode_setting()
   if mode == 1 or mode == 2 then
      local ok, why = pcall(install, mode)
      local result = (not ok and ('NOT applied (error: ' .. tostring(why) .. ')')) or (why and ('NOT applied (' .. why .. ')'))
            or ('applied' .. (mode == 2 and ' (VERIFY: ACE\'s full map answers; the lazy one is compared on every lookup)' or ''))
      rawset(CS, '_stonehearth_expanded_catalog_lazy_result', result)               -- (offline test)
      log('catalog_lazy_materials: ' .. result .. ' (manifest override shim)')
   else
      rawset(CS, '_stonehearth_expanded_catalog_lazy_result', 'off')
      log('catalog_lazy_materials: off (mods.stonehearth.stonehearth_expanded_catalog_lazy_materials = 0; default 1, 2 = verify)')
   end
end)

return CS

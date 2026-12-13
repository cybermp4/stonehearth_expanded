-- stonehearth_expanded_ace: a copy of the stock catalog service as our stonehearth.smod ships it
-- (patches\smod\stonehearth\services\server\catalog\catalog_service.lua, with the [stonehearth_expanded] lazy material map), used only
-- by catalog_service_shim.lua when ACE's catalog service does not load (case 3 there), so the game still loads. One
-- change: Material is required by its full name (a relative name would be looked up in this mod). tools\luarun\tests\
-- catalog_shim_fallback_test.lua checks that this file stays the same as the smod one apart from these lines.
local Material = require 'stonehearth.components.material.material'   -- [stonehearth_expanded] full name (was 'components.material.material')
local catalog_lib = require 'stonehearth.lib.catalog.catalog_lib'

local CatalogService = class()

-- [stonehearth_expanded] lazy material id -> uris map (memory; StonehearthPerf docs\material_memory.md; exact, on by
-- default). The stock initialize below made, for EVERY subset id of every catalog entry's material tags (2^n - 1 per
-- entry), a table of the entry's iconic uri and alias. The map is read only by key (craft_order.lua:218), one id's uris,
-- for an order-free result. With the switch on, each entry with materials is recorded (alias, iconic uri, Material
-- object) in load order instead, and an id's uri table is built the first time it is looked up, from the same Material
-- subset tables, entry by entry in load order (iconic uri first, as below), and kept; an id no entry has stays nil. Same
-- uris, inserted in the same order. ACE games use ACE's own catalog_service (stonehearth_expanded_ace PATCH 77 does the
-- same there). Switch in user_settings.json: "mods" : { "stonehearth" : { "stonehearth_expanded_catalog_lazy_materials" : 0 } } =
-- stock, 2 = verify (the stock map is built too, every lookup is answered from it and compared; mismatches logged).
-- A census line at the end of initialize gives the mode, the entries and the time it took.
-- [stonehearth_expanded] the catalog cache (roadmap 1.1 C.1; off by default) lives in the client catalog service file
-- (stonehearth/services/client/catalog_client/catalog_client_service.lua, which explains it); without it, the stock build.
local function stonehearth_expanded_catalog_load(catalog, added_cb)
   local ok, ccs = pcall(require, 'stonehearth.services.client.catalog_client.catalog_client_service')
   local cache = ok and type(ccs) == 'table' and ccs.stonehearth_expanded_catalog_cache
   if type(cache) == 'table' and type(cache.load_catalog) == 'function' then
      return cache.load_catalog('server', catalog_lib, catalog, added_cb)
   end
   return catalog_lib.load_catalog(catalog, added_cb)
end
local function stonehearth_expanded_lazy_mode()
   local v = radiant.util.get_global_config('mods.stonehearth.stonehearth_expanded_catalog_lazy_materials', nil)
   local s = type(v) == 'string' and v:lower():match('^%s*(.-)%s*$') or v
   if v == nil then
      return 1
   elseif s == false or s == 0 or s == '0' or s == 'false' or s == 'off' then
      return 0
   elseif s == true or s == 1 or s == '1' or s == 'true' or s == 'on' then
      return 1
   elseif s == 2 or s == '2' then
      return 2
   end
   radiant.log.write_('stonehearth', 0, '%s', 'setting mods.stonehearth.stonehearth_expanded_catalog_lazy_materials = ' .. tostring(v) ..
         ' is not a switch value (off: false / 0 / "0" / "false" / "off"; on: true / 1 / "1" / "true" / "on"; 2 = verify); its default (1) is used')
   return 1
end
local function stonehearth_expanded_now_us()
   local ok, t = pcall(function() return _host:get_realtime_us() end)
   return ok and type(t) == 'number' and t or nil
end
local function stonehearth_expanded_same_keys(a, b)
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
local function stonehearth_expanded_lazy_map(count, rec_alias, rec_iconic, rec_material, full)
   local built, misses = {}, {}
   local checked, bad = 0, 0
   local function build(material_id)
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
      if material_id == nil or material_id ~= material_id then   -- map[nil] / map[NaN] read nil in the stock map too
         return nil
      end
      local entry = built[material_id]
      if entry == nil and not misses[material_id] then
         entry = build(material_id)
         if entry then
            built[material_id] = entry
         else
            misses[material_id] = true
         end
      end
      return entry
   end
   if full then
      return setmetatable({}, { __index = function(_, material_id)
            local mine, ref = lookup(material_id), full[material_id]
            checked = checked + 1
            if not stonehearth_expanded_same_keys(mine, ref) then
               bad = bad + 1
               if bad <= 20 then
                  radiant.log.write_('stonehearth', 0, '%s', 'stonehearth_expanded_catalog_lazy_materials: VERIFY mismatch for material id ' .. tostring(material_id))
               end
            end
            if checked % 1000 == 0 then
               radiant.log.write_('stonehearth', 0, '%s', 'stonehearth_expanded_catalog_lazy_materials: verify ' .. checked .. ' lookups compared, ' .. bad .. ' mismatches')
            end
            return ref
         end })
   end
   return setmetatable({}, { __index = function(map, material_id)
         local entry = lookup(material_id)
         if entry ~= nil then
            rawset(map, material_id, entry)                   -- the next lookup is a plain read
         end
         return entry
      end })
end

function CatalogService:initialize()
   local stonehearth_expanded_mode = stonehearth_expanded_lazy_mode()
   local stonehearth_expanded_t0 = stonehearth_expanded_now_us()
   local rec_alias, rec_iconic, rec_material, rec_count = {}, {}, {}, 0
   -- Create a new catalog every time in case the json changed.
   self._catalog = {}
   self._shop_buyable_items = {}
   self._likeable_items = {}  -- Items that can be chosen to like/love/dislike by the appeal system.
   self._materials = {}
   self._all_entity_uris = {}
   self._materials_to_matching_uris = {} -- Map of material id -> uris that provide that material

   stonehearth_expanded_catalog_load(self._catalog, function(full_alias, result)
      if result and result.catalog_data then
         if result.buyable then
            rawset(self._shop_buyable_items, full_alias, true)
         end
         if result.likeable then
            table.insert(self._likeable_items, full_alias)
         end
         if result.catalog_data.materials then
            local material_object = self:get_material_object(result.catalog_data.materials)
            rec_count = rec_count + 1
            if stonehearth_expanded_mode >= 1 then
               rec_alias[rec_count] = full_alias
               rec_iconic[rec_count] = result.catalog_data.iconic_uri or false
               rec_material[rec_count] = material_object
            end
            if stonehearth_expanded_mode ~= 1 then
            for material_id, _ in pairs(material_object.material_subsets) do
               local entry = self._materials_to_matching_uris[material_id]
               if not entry then
                  entry = {}
                  self._materials_to_matching_uris[material_id] = entry
               end
               -- Make sure to cache both the iconic and root uri since inventory trackers
               -- use the uri of the entity's current entity form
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
   local census = ''
   if stonehearth_expanded_mode >= 1 then
      local full = stonehearth_expanded_mode == 2 and self._materials_to_matching_uris or nil
      if full then
         local ids, uris = 0, 0
         for _, e in pairs(full) do
            ids = ids + 1
            for _ in pairs(e) do uris = uris + 1 end
         end
         census = string.format('; verify: the stock map has %d ids, %d uri entries', ids, uris)
      end
      self._materials_to_matching_uris = stonehearth_expanded_lazy_map(rec_count, rec_alias, rec_iconic, rec_material, full)
   end
   local t1 = stonehearth_expanded_now_us()
   radiant.log.write_('stonehearth', 0, '%s', string.format('stonehearth_expanded_catalog_lazy_materials: mode %d; %d catalog entries with materials; initialize %s%s',
         stonehearth_expanded_mode, rec_count, (stonehearth_expanded_t0 and t1) and string.format('%.0f ms', (t1 - stonehearth_expanded_t0) / 1000) or '(no clock)', census))
end

function CatalogService:get_catalog()
   return self._catalog
end

function CatalogService:get_all_entity_uris()
   return self._all_entity_uris
end

function CatalogService:get_materials_to_matching_uris()
   return self._materials_to_matching_uris
end

---Returns a table (keyed by uri) of an instance of every item in the world which is stockable.  These
-- are all the entities mentioned in the manifest of every mod which have the stonehearth:net_worth
-- entity data where shop_info.sellable = true.
function CatalogService:get_shop_buyable_items()
   return self._shop_buyable_items
end

-- Items that can be chosen to like/love/dislike by the appeal system.
function CatalogService:get_likeable_items()
   return self._likeable_items
end

function CatalogService:get_catalog_data(uri)
   return rawget(rawget(self, '_catalog'), uri)  -- hotspot
end

function CatalogService:is_item(uri)
   if self._catalog[uri] == nil then
      return false
   end
   local catalog_data = self._catalog[uri]
   return catalog_data.is_item == true
end

function CatalogService:is_material(uri, desired_materials)
   -- Hotspot
   local catalog_data = rawget(rawget(self, '_catalog'), uri)
   if not catalog_data then
      return false
   end
   local materials = rawget(catalog_data, 'materials')
   if not materials then
      return false
   end
   local material = self:get_material_object(materials)
   local lookup = self:get_material_object(desired_materials)
   return material:contains_all_parts(lookup)
end

function CatalogService:get_material_object(material_str)
   local material = rawget(self._materials, material_str)
   if not material then
      material = Material(material_str)
      rawset(self._materials, material_str, material)
   end
   return material
end

function CatalogService:is_category(uri, category)
   if self._catalog[uri] == nil then
      return false
   end
   local catalog_data = self._catalog[uri]
   return catalog_data.category == category
end

return CatalogService

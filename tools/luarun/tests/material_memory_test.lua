-- material_memory_test.lua - offline test of the other mod's twin memory fixes (2026-11-23, docs\material_memory.md):
--   F2 material.lua stonehearth_expanded_material_list_share: one material_subsets_list per subset table, handed to every object of
--      that tag set (stock: a new radiant.keys() array per object);
--   F1 stonehearth_expanded_ace PATCH 77 catalog_lazy_materials: ACE's catalog material id -> uris map built per id on its
--      first lookup instead of for every subset of every entry at load.
-- Runs the real files: our patched material.lua, the Workshop ACE 0.9.6.21b catalog_service.lua (under its real name, for
-- the span check), the whole mod file; the catalog is fed from a tag dump of a real save's mods (one line per catalog
-- entry: alias, iconic uri or -, array / string, tags in file order).
--  A  F2: in modes 0 / 1 / 2 every object's list equals radiant.keys(its subset table) id for id, in order; objects of one
--     tag set share one list in 1 / 2 and not in 0; verify finds 0 mismatches; the census line counts what was made
--  B  F1 (in the manifest-override shim; the mod file leaves the catalog alone) applied by default on the real ACE file;
--     off with 0; stands down on a moved initialize (ACE's class returned unchanged)
--  C  F1 vs ACE's own initialize on the same feed: every other field equal; for EVERY id of ACE's map the lazy lookup
--     gives the same uris in the same pairs() order (and the same table on a second lookup); ids no entry has, nil and NaN
--     give nil without error; the memory after initialize (collectgarbage count) for both
--  D  verify mode: every lookup answered with ACE's table, 0 mismatches; a planted difference is found
--  E  the stock (no-ACE) catalog_service patched in our baked stonehearth.smod, modes 1 / 0 / 2, against the original
--     stock file on the same feed: the same tables, every id the same uris in the same order, census line, no mismatch
-- Usage: luarun.exe <lua dll> material_memory_test.lua <material.lua> <ACE catalog_service.lua> <stonehearth_expanded_ace_server.lua>
--        <catalog_service_shim.lua> <entries tsv> <stock catalog_service.lua> <patched stock catalog_service.lua> [mutation]
--   mutation = noiconic  F1 drops the iconic uri: must FAIL;  reverse  F1 builds in reverse entry order: must FAIL
--   mutation = misstable F1 answers {} for an id no entry has: must FAIL;  onelist  F2 hands one list to every object: must FAIL
--   mutation = stocknoiconic  the stock patch drops the iconic uri: must FAIL
local MAT_PATH, CS_PATH, MOD_PATH, SHIM_PATH, ENTRIES_PATH, STOCK_CS_PATH, PATCHED_CS_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6], arg[7], arg[8]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MAT_SRC, MOD_SRC, SHIM_SRC, PCS_SRC = read(MAT_PATH), read(MOD_PATH), read(SHIM_PATH), read(PATCHED_CS_PATH)
local function mutate(which, from, to)
   local src = which == 'mat' and MAT_SRC or which == 'pcs' and PCS_SRC or which == 'shim' and SHIM_SRC or MOD_SRC
   local s, e = src:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   src = src:sub(1, s - 1) .. to .. src:sub(e + 1)
   if which == 'mat' then MAT_SRC = src elseif which == 'pcs' then PCS_SRC = src elseif which == 'shim' then SHIM_SRC = src else MOD_SRC = src end
end
if MUTATION == 'noiconic' then mutate('shim', '               if iconic then\n                  entry[iconic] = true\n               end\n', '')
elseif MUTATION == 'reverse' then mutate('shim', '         for i = 1, count do\n            if rawget(rawget(rec_material[i]', '         for i = count, 1, -1 do\n            if rawget(rawget(rec_material[i]')
elseif MUTATION == 'misstable' then mutate('shim', '               misses[material_id] = true\n               n.missing = n.missing + 1\n', '               misses[material_id] = true\n               n.missing = n.missing + 1\n               entry = {}\n')
elseif MUTATION == 'onelist' then mutate('mat', '   local list = LIST_CACHE[hash]\n', '   local list = LIST_CACHE[1]\n   hash = 1\n')
elseif MUTATION == 'stocknoiconic' then mutate('pcs', '            if iconic then\n               entry[iconic] = true\n            end\n', '')
elseif MUTATION then error('unknown mutation') end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; if fails <= 30 then print('FAIL: ' .. m) end end end

-- the feed
local ENTRIES = {}
for line in read(ENTRIES_PATH):gmatch('[^\n]+') do
   local alias, iconic, kind, tags = line:match('^([^\t]+)\t([^\t]+)\t([^\t]+)\t(.*)$')
   if alias then
      local t = {}
      for tag in tags:gmatch('%S+') do t[#t + 1] = tag end
      ENTRIES[#ENTRIES + 1] = { alias = alias, iconic = iconic ~= '-' and iconic or nil, materials = kind == 'array' and t or tags,
                                buyable = #ENTRIES % 3 == 0, likeable = #ENTRIES % 5 == 0, specific = #ENTRIES % 7 == 0 }
   end
end
assert(#ENTRIES > 100, 'entries file too small')

-- stock radiant functions the files use (radiant/lib/util.lua, radiant/modules/... as in stock)
local util = {}
function util.power_set(s)
   local t = {{}}
   for i = 1, #s do for j = 1, #t do t[#t+1] = {s[i], unpack(t[j])} end end
   if #t > 0 then table.remove(t, 1) end
   return t
end
function util.hash_str(text)
   local counter = 1
   local len = string.len(text)
   for i = 1, len, 3 do
      counter = math.fmod(counter*8161, 4294967279) + (string.byte(text,i)*16776193) +
         ((string.byte(text,i+1) or (len-i+256))*8372226) + ((string.byte(text,i+2) or (len-i+256))*3932164)
   end
   return math.fmod(counter, 4294967291)
end
function util.split_string(s) local r = {}; for w in s:gmatch('%S+') do r[#r + 1] = w end return r end
function util.is_string(s) return type(s) == 'string' end
local function keys(t) local r = {}; for k in pairs(t) do table.insert(r, k) end return r end
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...)
      local o = setmetatable({}, cls)
      if cls.__init then cls.__init(o, ...) end
      return o
   end })
end

local W
local function world(config)
   W = { log = {}, config = config or {}, listen_once = {}, modules = {} }
   _G.class = class
   _G.stonehearth_expanded_ace, _G.aoc = nil, nil
   _G.radiant = {
      class = class, keys = keys, size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end,
      log = { write_ = function(_, _, fmt, m) W.log[#W.log + 1] = (fmt == '%s' and m) or tostring(fmt) end,
              create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end },
      util = setmetatable({ get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
                            get_config = function(_, d) return d end }, { __index = util }),
      get_realtime = function() return 0 end,
      events = { listen = function() return { destroy = function() end } end,
                 listen_once = function(_, ev, fn) W.listen_once[#W.listen_once + 1] = { ev = ev, fn = fn } end },
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.modules[p] end },
   }
   _G.stonehearth = {}
   W.Material = assert(loadstring(MAT_SRC, '@stonehearth/components/material/material.lua'))()
   W.catalog_lib = { load_catalog = function(catalog, cb)
         for _, e in ipairs(ENTRIES) do
            local data = { materials = e.materials, iconic_uri = e.iconic }
            catalog[e.alias] = data
            cb(e.alias, { catalog_data = data, buyable = e.buyable, specific_buyable = e.specific, likeable = e.likeable })
         end
         return catalog
      end }
   local REQ = { ['stonehearth.components.material.material'] = W.Material, ['components.material.material'] = W.Material,
                 ['stonehearth.lib.catalog.catalog_lib'] = W.catalog_lib }
   _G.require = function(name) local m = REQ[name]; if m == nil then error('unexpected require ' .. tostring(name)) end return m end
   W.CS = assert(loadstring(read(CS_PATH), '@stonehearth_ace/services/server/catalog/catalog_service.lua'))()
   W.modules['stonehearth.services.server.catalog.catalog_service'] = W.CS
   REQ['stonehearth_ace.services.server.catalog.catalog_service'] = W.CS   -- what the shim requires
   W.modules['stonehearth.lib.catalog.catalog_lib'] = W.catalog_lib
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function apply_mod()
   -- the mod file itself leaves the catalog alone (the catalog is made before it loads) ...
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace_server.lua'))()
   expect(stonehearth_expanded_ace._fixes.catalog_lazy_materials == nil and not has('catalog_lazy_materials'),
          'the mod file does not touch the catalog')
   -- ... and PATCH 77 applies in the shim, which the manifest override makes the catalog service module
   local cls = assert(loadstring(SHIM_SRC, '@stonehearth_expanded_ace/services/server/catalog/catalog_service_shim.lua'))()
   expect(cls == W.CS, 'the shim returns the ACE class')
   local result = rawget(W.CS, '_stonehearth_expanded_catalog_lazy_result')
   expect(has('catalog_lazy_materials: ' .. tostring(result)), 'the shim logs its result')
   return result
end

-- A: F2 -------------------------------------------------------------------------------------------------------------
for _, mode in ipairs({ 0, 1, 2 }) do
   world({ ['mods.stonehearth.stonehearth_expanded_material_list_share'] = mode })
   local by_hash, objs = {}, {}
   for i, e in ipairs(ENTRIES) do
      local m = W.Material(e.materials)
      objs[i] = m
      local ref = keys(m.material_subsets)
      local list = m.material_subsets_list
      local same = #ref == #list
      for j = 1, #ref do if not same then break end same = ref[j] == list[j] end
      expect(same, 'A mode ' .. mode .. ': the list is radiant.keys(subsets), in order (entry ' .. i .. ')')
      local first = by_hash[m:get_id()]
      if first then
         if mode == 0 then expect(first.material_subsets_list ~= list or #list == 0, 'A mode 0: a new list per object')
         else expect(first.material_subsets_list == list, 'A mode ' .. mode .. ': one list per tag set') end
      else
         by_hash[m:get_id()] = m
      end
   end
   local empty = W.Material('')
   expect(type(empty.material_subsets_list) == 'table' and #empty.material_subsets_list == 0, 'A an empty material keeps an empty list')
   local line = W.Material._stonehearth_expanded_census_line()
   expect(line:find('tag sets', 1, true) ~= nil and line:find('[list sharing mode ' .. mode .. ']', 1, true) ~= nil, 'A census line: ' .. line)
   expect(not has('MISMATCH'), 'A mode ' .. mode .. ': no mismatch logged')
   if mode == 2 then expect(line:find('verify: ' .. #ENTRIES .. ' objects compared, 0 mismatches', 1, true) ~= nil, 'A verify counted every object: ' .. line) end
   print('  ' .. line)
   expect(#W.listen_once == 1 and W.listen_once[1].ev == 'radiant:game_loaded', 'A census registered for game load')
end

-- B: F1 stand-downs -------------------------------------------------------------------------------------------------
world({})
expect(apply_mod() == 'applied', 'B applied by default on the real ACE file')
world({ ['mods.stonehearth.stonehearth_expanded_catalog_lazy_materials'] = 0 })
expect(apply_mod():find('off', 1, true) ~= nil, 'B off with 0')
world({})
local moved = W.CS.initialize
W.CS.initialize = function(...) return moved(...) end
expect(apply_mod():find('not the ACE', 1, true) ~= nil, 'B stands down on a moved initialize')
world({})
local before_init = W.CS.initialize
expect(apply_mod() == 'applied' and W.CS.initialize ~= before_init, 'B the shim replaces initialize')

-- C: F1 against ACE's own map ---------------------------------------------------------------------------------------
local function ordered(t) local r = {}; for k in pairs(t) do r[#r + 1] = k end return table.concat(r, '\1') end
collectgarbage('collect')
world({})
collectgarbage('collect'); local m0 = collectgarbage('count')
local ref = W.CS(); ref:initialize()
collectgarbage('collect'); local ref_kb = collectgarbage('count') - m0
local ref_map = ref:get_materials_to_matching_uris()
local ref_ids, ref_uris = 0, 0
for _, e in pairs(ref_map) do ref_ids = ref_ids + 1; ref_uris = ref_uris + radiant.size(e) end
local REF = ref
local ref_fields = { catalog = ref._catalog, buy = ref._shop_buyable_items, spec = ref._shop_specific_buyable_items,
                     like = ref._likeable_items, all = ref._all_entity_uris }
-- the same feed, patched (a fresh world: fresh material caches, as in a new game)
world({})
expect(apply_mod() == 'applied', 'C applied')
collectgarbage('collect'); local m1 = collectgarbage('count')
local lazy = W.CS(); lazy:initialize()
collectgarbage('collect'); local lazy_kb = collectgarbage('count') - m1
local map = lazy:get_materials_to_matching_uris()
expect(radiant.size(lazy._catalog) == radiant.size(ref_fields.catalog), 'C same catalog entries')
expect(ordered(lazy._shop_buyable_items) == ordered(ref_fields.buy) and ordered(lazy._shop_specific_buyable_items) == ordered(ref_fields.spec),
       'C same shop tables')
expect(table.concat(lazy._likeable_items, '\1') == table.concat(ref_fields.like, '\1') and ordered(lazy._all_entity_uris) == ordered(ref_fields.all),
       'C same likeable / all-uri tables')
local checked, bad_set, bad_order = 0, 0, 0
for id, e in pairs(ref_map) do
   local mine = map[id]
   checked = checked + 1
   if not mine or radiant.size(mine) ~= radiant.size(e) then bad_set = bad_set + 1
   else
      for k in pairs(e) do if not mine[k] then bad_set = bad_set + 1; break end end
      if ordered(mine) ~= ordered(e) then bad_order = bad_order + 1 end
   end
   if mine then expect(map[id] == mine and rawget(map, id) == mine, 'C a second lookup gives the same table') end
end
expect(bad_set == 0, 'C every id: the same uris (' .. bad_set .. ' differ of ' .. checked .. ')')
expect(bad_order == 0, 'C every id: the same pairs() order (' .. bad_order .. ' differ)')
for _, id in ipairs({ 1, 2, 12345, 4294967290, -1, 0.5 }) do
   if ref_map[id] == nil then expect(map[id] == nil, 'C an id no entry has gives nil (' .. id .. ')') end
end
local okn, vn = pcall(function() return map[nil] end)
expect(okn and vn == nil, 'C map[nil] is nil without an error')
local okq, vq = pcall(function() return map[0/0] end)
expect(okq and vq == nil, 'C map[NaN] is nil without an error')
expect(lazy:get_materials_to_matching_uris() == map, 'C the getter returns the map')
print(string.format('  ACE map: %d ids, %d uri entries; Lua memory right after initialize (before any lookup): ACE %.1f MB, lazy %.1f MB; then all %d ids looked up',
      ref_ids, ref_uris, ref_kb / 1024, lazy_kb / 1024, checked))

-- D: verify mode -----------------------------------------------------------------------------------------------------
world({ ['mods.stonehearth.stonehearth_expanded_catalog_lazy_materials'] = 2 })
expect((apply_mod() or ''):find('^applied') ~= nil, 'D applied in verify mode')
local v = W.CS(); v:initialize()
local vmap = v:get_materials_to_matching_uris()
local n_ids = 0
for id, e in pairs(ref_map) do
   n_ids = n_ids + 1
   local got = vmap[id]
   expect(got ~= nil and radiant.size(got) == radiant.size(e), 'D verify answers with ACE\'s table')
   if n_ids >= 5000 then break end
end
expect(vmap[12345] == nil or ref_map[12345] ~= nil, 'D verify: a missing id is nil')
local c = rawget(W.CS, '_stonehearth_expanded_catalog_lazy_stats')
expect(c.checked >= n_ids and c.bad == 0, 'D verify: ' .. tostring(c.checked) .. ' lookups compared, ' .. tostring(c.bad) .. ' mismatches')
expect(rawget(vmap, next(ref_map)) == nil, 'D verify stores nothing in the map (every lookup is compared)')

-- E: the stock (no-ACE) catalog_service, patched in our baked stonehearth.smod, against the original stock file ---------
local function load_stock(src, name)
   _G._host = nil
   return assert(loadstring(src, '@' .. name))()
end
world({})
local SREF = load_stock(read(STOCK_CS_PATH), 'stonehearth/services/server/catalog/catalog_service.lua')()
SREF:initialize()
local sref_map = SREF:get_materials_to_matching_uris()
for _, mode in ipairs({ 1, 0, 2 }) do
   world({ ['mods.stonehearth.stonehearth_expanded_catalog_lazy_materials'] = mode })
   local sp = load_stock(PCS_SRC, 'stonehearth/services/server/catalog/catalog_service.lua')()
   sp:initialize()
   local smap = sp:get_materials_to_matching_uris()
   expect(ordered(sp._shop_buyable_items) == ordered(SREF._shop_buyable_items) and table.concat(sp._likeable_items, '\1') == table.concat(SREF._likeable_items, '\1')
          and ordered(sp._all_entity_uris) == ordered(SREF._all_entity_uris), 'E mode ' .. mode .. ': same shop / likeable / all-uri tables')
   local sbad_set, sbad_order, sn = 0, 0, 0
   for id, e in pairs(sref_map) do
      sn = sn + 1
      if mode == 2 and sn > 5000 then break end
      local mine = smap[id]
      if not mine or radiant.size(mine) ~= radiant.size(e) then sbad_set = sbad_set + 1
      else
         for k in pairs(e) do if not mine[k] then sbad_set = sbad_set + 1; break end end
         if ordered(mine) ~= ordered(e) then sbad_order = sbad_order + 1 end
      end
   end
   expect(sbad_set == 0 and sbad_order == 0, 'E mode ' .. mode .. ': every id gives the same uris in the same order (' .. sbad_set .. ' / ' .. sbad_order .. ' differ of ' .. sn .. ')')
   expect(smap[12345] == nil or sref_map[12345] ~= nil, 'E mode ' .. mode .. ': a missing id is nil')
   local okn2 = pcall(function() return smap[nil], smap[0/0] end)
   expect(okn2, 'E mode ' .. mode .. ': nil / NaN keys read without an error')
   expect(has('stonehearth_expanded_catalog_lazy_materials: mode ' .. mode .. ';'), 'E mode ' .. mode .. ': census line')
   expect(not has('VERIFY mismatch'), 'E mode ' .. mode .. ': no verify mismatch')
   if mode == 0 then expect(getmetatable(smap) == nil, 'E mode 0: the stock plain table') end
   if mode == 2 then expect(has('verify: the stock map has'), 'E mode 2: the census counts the stock map') end
   for _, l in ipairs(W.log) do if l:find('stonehearth_expanded_catalog_lazy_materials: mode', 1, true) then print('  ' .. l) end end
end

print(string.format('material_memory_test: %s (%d failures)%s', fails == 0 and 'PASS' or 'FAIL', fails, MUTATION and (' [mutation ' .. MUTATION .. ']') or ''))
os.exit(fails == 0 and 0 or 1)

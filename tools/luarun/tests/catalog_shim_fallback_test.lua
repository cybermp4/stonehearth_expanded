-- catalog_shim_fallback_test.lua - offline test of the PATCH 77 manifest override shim's loading chain (beta 3 security
-- re-check, finding 1; 2026-11-26): the shim never raises and always returns a catalog service class.
-- Runs the real shim, the real Workshop ACE catalog_service.lua (under its real chunk name, or a moved one), our stock copy
-- (stonehearth_expanded_ace/services/server/catalog/stock_catalog_service.lua), the patched stock file of our
-- stonehearth.smod and our patched material.lua. require is modelled on the game's (radiant/lib/env.lua): the caller's
-- mod first, then the full name, then radiant.lib; a module it cannot find is nil (not an error); one that raises while
-- loading raises. ACE's manifest override value is read from the extract's manifest.json.
--  A  ACE's file present: ACE's class returned, patched as before ('applied'; 'off' with 0), lookups equal ACE's own map;
--     no manifest read, no stock copy loaded, one load line
--  B  ACE's module missing (nil), ACE's manifest names the same file: our stock copy; it initializes on the feed, every id
--     gives ACE's uris, it has every stock method; one line naming the stock case
--  C  ACE's file moved (missing; ACE's manifest names a new file, as "file(...)" and as a resolved path): that file's
--     class, unpatched (the patch stands down); a manifest target that raises -> stock
--  D  ACE's require raising, or returning a non-table -> stock
--  E  ACE not loaded (load_manifest raises / no overrides / no entry) -> stock
--  F  manifest targets outside ACE or with ".." are never required -> stock
--  G  the stock copy failing too -> a class whose initialize does nothing; no error
--  H  a broken log, radiant.util / radiant.resources / radiant.log missing: no error, the same class
--  I  the stock copy equals the smod's patched file apart from its header and the full Material name
-- Usage: luarun.exe <lua dll> catalog_shim_fallback_test.lua <catalog_service_shim.lua> <ACE catalog_service.lua>
--        <ACE manifest.json> <stock_catalog_service.lua> <patched stock catalog_service.lua> <material.lua> [mutation]
--   mutations (each must FAIL): nopcall (require unguarded), nomanifest (no manifest fallback), nostock (no stock fallback),
--   anytarget (manifest target not checked), patchanyway (the patch tries a non-ACE class), silent (no line for a fallback),
--   copydrift (the stock copy differs from the smod file), relmaterial (the copy requires Material by the relative name)
local SHIM_PATH, ACE_PATH, MANIFEST_PATH, COPY_PATH, PATCHED_PATH, MAT_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6], arg[7]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SHIM_SRC, ACE_SRC, COPY_SRC, PATCHED_SRC, MAT_SRC = read(SHIM_PATH), read(ACE_PATH), read(COPY_PATH), read(PATCHED_PATH), read(MAT_PATH)
local ACE_OVERRIDE = read(MANIFEST_PATH):match('"stonehearth/services/server/catalog/catalog_service%.lua"%s*:%s*"([^"]+)"')
assert(ACE_OVERRIDE, 'ACE manifest has no catalog_service override')
local function mutate(which, from, to)
   local src = which == 'shim' and SHIM_SRC or COPY_SRC
   local s, e = src:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   src = src:sub(1, s - 1) .. to .. src:sub(e + 1)
   if which == 'shim' then SHIM_SRC = src else COPY_SRC = src end
end
if MUTATION == 'nopcall' then mutate('shim', 'local ok, m = pcall(require, name)', 'local ok, m = true, require(name)')
elseif MUTATION == 'nomanifest' then mutate('shim', 'local target, why = ace_manifest_module()', 'local target, why = nil, \'mutated\'')
elseif MUTATION == 'nostock' then mutate('shim', 'CS, why_stock = try_require(STOCK_COPY)', 'CS, why_stock = nil, \'mutated\'')
elseif MUTATION == 'anytarget' then
   mutate('shim', "   if rel:find('..', 1, true) then\n", "   if false then\n")
   mutate('shim', "   if rel == '' or not rel:match('^[%w_/]+$') then\n", "   if rel == '' then\n")
   mutate('shim', "or target:match('^%s*/?stonehearth_ace/(.-)%s*$')", "or target:match('^%s*/?[%w_]+/(.-)%s*$')")
elseif MUTATION == 'patchanyway' then mutate('shim', "   if CS_SOURCE ~= 'ace' then\n", "   if false then\n")
elseif MUTATION == 'silent' then mutate('shim', "      log('catalog_lazy_materials: ' .. result .. ' (manifest override shim)')\n      return\n", "      return\n")
elseif MUTATION == 'copydrift' then mutate('copy', 'entry[full_alias] = true', 'entry[full_alias] = full_alias')
elseif MUTATION == 'relmaterial' then mutate('copy', "local Material = require 'stonehearth.components.material.material'", "local Material = require 'components.material.material'")
elseif MUTATION then error('unknown mutation') end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; if fails <= 40 then print('FAIL: ' .. m) end end end

local ACE_MODULE = 'stonehearth_ace.services.server.catalog.catalog_service'
local STOCK_COPY = 'stonehearth_expanded_ace.services.server.catalog.stock_catalog_service'
local MAT_MODULE = 'stonehearth.components.material.material'
local LIB_MODULE = 'stonehearth.lib.catalog.catalog_lib'
local ALLOWED = { [ACE_MODULE] = true, [STOCK_COPY] = true, [MAT_MODULE] = true, [LIB_MODULE] = true }

-- the feed: a few catalog entries (string and array tags, with and without an iconic uri, no materials)
local ENTRIES = {
   { alias = 'm:log', iconic = 'm:log:iconic', materials = 'wood resource' },
   { alias = 'm:stone', materials = { 'stone', 'resource' } },
   { alias = 'm:plank', iconic = 'm:plank:iconic', materials = 'wood refined resource', buyable = true },
   { alias = 'm:statue', materials = nil, likeable = true },
   { alias = 'm:berry', iconic = 'm:berry:iconic', materials = 'food berry raw_food', specific = true },
   { alias = 'm:bread', materials = 'food baked prepared_food' },
   { alias = 'm:oak', iconic = 'm:oak:iconic', materials = 'wood resource oak' },
}

-- stock radiant functions material.lua uses (radiant/lib/util.lua, as in stock)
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
-- opts: ace = 'present' | 'missing' | 'raise' | 'true'; moved = { module, chunk, kind = 'ok' | 'raise' };
-- manifest = 'real' | 'raise' | 'nooverrides' | 'noentry' | <override string>; stock = 'ok' | 'raise'; config
local function world(opts)
   opts = opts or {}
   W = { log = {}, requested = {}, cache = {}, manifest_reads = 0, config = opts.config or {}, opts = opts }
   _G.class = class
   _G.radiant = {
      class = class, keys = keys, size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end,
      log = { write_ = function(_, _, fmt, m) W.log[#W.log + 1] = (fmt == '%s' and m) or tostring(fmt) end,
              create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end },
      util = setmetatable({ get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
                          { __index = util }),
      events = { listen = function() return { destroy = function() end } end, listen_once = function() end },
      get_realtime = function() return 0 end,
      resources = { load_manifest = function(mod)
         W.manifest_reads = W.manifest_reads + 1
         assert(mod == 'stonehearth_ace', 'unexpected manifest ' .. tostring(mod))
         local m = opts.manifest or 'real'
         if m == 'raise' then error('no such mod: stonehearth_ace') end
         if m == 'nooverrides' then return { info = {} } end
         if m == 'noentry' then return { overrides = { ['stonehearth/x.lua'] = 'file(x.lua)' } } end
         return { overrides = { ['stonehearth/services/server/catalog/catalog_service.lua'] = m == 'real' and ACE_OVERRIDE or m } }
      end },
   }
   W.catalog_lib = { load_catalog = function(catalog, cb)
         for _, e in ipairs(ENTRIES) do
            local data = { materials = e.materials, iconic_uri = e.iconic }
            catalog[e.alias] = data
            cb(e.alias, { catalog_data = data, buyable = e.buyable, specific_buyable = e.specific, likeable = e.likeable })
         end
         return catalog
      end }
   local function chunk(src, name) return function() return assert(loadstring(src, name))() end end
   local loaders = {
      [MAT_MODULE] = chunk(MAT_SRC, '@stonehearth/components/material/material.lua'),
      [LIB_MODULE] = function() return W.catalog_lib end,
   }
   local ace = opts.ace or 'present'
   if ace == 'present' then loaders[ACE_MODULE] = chunk(ACE_SRC, '@stonehearth_ace/services/server/catalog/catalog_service.lua')
   elseif ace == 'raise' then loaders[ACE_MODULE] = function() error('stonehearth_ace/services/server/catalog/catalog_service.lua:12: boom') end
   elseif ace == 'true' then loaders[ACE_MODULE] = function() return true end end
   if opts.moved then
      loaders[opts.moved.module] = opts.moved.kind == 'raise' and function() error('moved file: boom') end
            or chunk(ACE_SRC, opts.moved.chunk)
   end
   if (opts.stock or 'ok') == 'ok' then
      loaders[STOCK_COPY] = chunk(COPY_SRC, '@stonehearth_expanded_ace/services/server/catalog/stock_catalog_service.lua')
   else
      loaders[STOCK_COPY] = function() error('stock copy: boom') end
   end
   local function host_require(name)
      if W.cache[name] ~= nil then return W.cache[name] end
      local l = loaders[name]
      if not l then return nil end                                       -- the game: nil for a module it cannot find
      local m = l()
      W.cache[name] = m
      return m
   end
   W.host_require = host_require
   _G.require = function(s)                                              -- radiant/lib/env.lua's order
      W.requested[#W.requested + 1] = s
      local info = debug.getinfo(2, 'S')
      local modname = info and info.source and info.source:sub(1, 1) == '@' and info.source:match('@([^/\\]*)')
      local m = modname and host_require(modname .. '.' .. s)
      if not m then m = host_require(s) end
      if not m then m = host_require('radiant.lib.' .. s) end
      return m
   end
end
local function load_lines()
   local r = {}
   for _, l in ipairs(W.log) do if l:find('catalog_lazy_materials:', 1, true) and not l:find('recorded;', 1, true) then r[#r + 1] = l end end
   return r
end
local function load_shim(tag)
   local fn, err = loadstring(SHIM_SRC, '@stonehearth_expanded_ace/services/server/catalog/catalog_service_shim.lua')
   assert(fn, err)
   local ok, cls = pcall(fn)
   expect(ok, tag .. ': the shim does not raise (' .. tostring(cls) .. ')')
   expect(ok and type(cls) == 'table', tag .. ': the shim returns a table')
   if not ok or type(cls) ~= 'table' then return nil, nil, '(the shim raised)' end
   for _, name in ipairs(W.requested) do   -- (ours, the stock ones ACE's file uses, or a plain module of ACE's own)
      local ace_own = type(name) == 'string' and name:match('^stonehearth_ace%.[%w_%.]+$') and not name:find('..', 1, true)
      expect(ALLOWED[name] or ace_own, tag .. ': only ACE\'s own or allowed modules are required (' .. tostring(name) .. ')')
   end
   return cls, rawget(cls, '_stonehearth_expanded_catalog_source'), tostring(rawget(cls, '_stonehearth_expanded_catalog_lazy_result'))
end
local function one_line(tag, needle)
   local lines = load_lines()
   expect(#lines == 1, tag .. ': one load line (' .. #lines .. ')')
   expect(lines[1] and lines[1]:find(needle, 1, true) ~= nil, tag .. ': the line names the case [' .. needle .. ']: ' .. tostring(lines[1]))
   return lines[1]
end
local function ordered(t) local r = {}; for k in pairs(t or {}) do r[#r + 1] = k end table.sort(r) return table.concat(r, ' ') end
-- ACE's own map on the feed (a fresh world, ACE's class as it is)
world({})
local REF_CS = W.host_require(ACE_MODULE)
local ref = REF_CS(); ref:initialize()
local REF_MAP, REF_IDS = {}, {}
for id, e in pairs(ref:get_materials_to_matching_uris()) do REF_MAP[id] = ordered(e); REF_IDS[#REF_IDS + 1] = id end
assert(#REF_IDS > 10, 'feed too small')
local same_lookups_body
local function same_lookups(cs, tag)
   local ok, err = pcall(same_lookups_body, cs, tag)
   expect(ok, tag .. ': the class answers like a catalog service (' .. tostring(err) .. ')')
end
same_lookups_body = function(cs, tag)
   local inst = cs()
   local ok, err = pcall(inst.initialize, inst)
   expect(ok, tag .. ': initialize runs on the feed (' .. tostring(err) .. ')')
   if not ok then return end
   local map = inst:get_materials_to_matching_uris()
   local bad = 0
   for _, id in ipairs(REF_IDS) do if ordered(map[id]) ~= REF_MAP[id] then bad = bad + 1 end end
   expect(bad == 0, tag .. ': every id gives ACE\'s uris (' .. bad .. ' differ)')
   expect(map[12345] == nil and map[-1] == nil, tag .. ': an id no entry has is nil')
   expect(radiant.size(inst:get_all_entity_uris()) == #ENTRIES, tag .. ': every entry listed')
   expect(inst:is_material('m:plank', 'wood refined') == true and not inst:is_material('m:stone', 'wood'), tag .. ': is_material')
end
local STOCK_METHODS = { 'initialize', 'get_catalog', 'get_all_entity_uris', 'get_materials_to_matching_uris', 'get_shop_buyable_items',
                        'get_likeable_items', 'get_catalog_data', 'is_item', 'is_material', 'get_material_object', 'is_category' }

-- A: ACE present -----------------------------------------------------------------------------------------------------
world({})
local cs, src, result = load_shim('A')
expect(cs == W.cache[ACE_MODULE], 'A: ACE\'s class returned')
expect(src == 'ace' and result == 'applied', 'A: applied on ACE\'s file: ' .. tostring(src) .. ' / ' .. result)
expect(W.manifest_reads == 0 and W.cache[STOCK_COPY] == nil, 'A: no manifest read, no stock copy loaded')
one_line('A', 'catalog_lazy_materials: applied (manifest override shim)')
expect(not table.concat(W.log, '\n'):find('did not load', 1, true), 'A: no fallback line')
if cs then same_lookups(cs, 'A') end
world({ config = { ['mods.stonehearth.stonehearth_expanded_catalog_lazy_materials'] = 0 } })
cs, src, result = load_shim('A off')
expect(cs == W.cache[ACE_MODULE] and src == 'ace' and result == 'off', 'A: off with 0: ' .. result)
if cs then expect(cs.initialize == REF_CS.initialize or debug.getinfo(cs.initialize, 'S').linedefined == 6, 'A off: ACE\'s initialize') end

-- B: ACE's module missing, ACE's manifest names the same file -> our stock copy ------------------------------------------
world({ ace = 'missing' })
cs, src, result = load_shim('B')
expect(cs ~= nil and cs == W.cache[STOCK_COPY], 'B: our stock copy returned')
expect(src == 'stock', 'B: source stock: ' .. tostring(src))
expect(result:find('NOT applied', 1, true) and result:find('STOCK catalog service', 1, true) and result:find('it returned a nil', 1, true)
       and result:find('it names the same file', 1, true), 'B: the result names the case and why: ' .. result)
one_line('B', 'the STOCK catalog service is used so the game loads')
if cs then
   for _, m in ipairs(STOCK_METHODS) do expect(type(cs[m]) == 'function', 'B: stock method ' .. m) end
   same_lookups(cs, 'B')
   expect(table.concat(W.log, '\n'):find('stonehearth_expanded_catalog_lazy_materials: mode 1', 1, true), 'B: the copy\'s own lazy map ran (mode 1 census)')
end

-- C: ACE's file moved; ACE's manifest names the new one -------------------------------------------------------------
for _, form in ipairs({ 'file(services/server/catalog_v2/catalog_service.lua)', '/stonehearth_ace/services/server/catalog_v2/catalog_service.lua' }) do
   world({ ace = 'missing', manifest = form,
           moved = { module = 'stonehearth_ace.services.server.catalog_v2.catalog_service', chunk = '@stonehearth_ace/services/server/catalog_v2/catalog_service.lua' } })
   cs, src, result = load_shim('C ' .. form)
   expect(cs ~= nil and cs == W.cache['stonehearth_ace.services.server.catalog_v2.catalog_service'], 'C: the moved file\'s class (' .. form .. ')')
   expect(src == 'manifest', 'C: source manifest: ' .. tostring(src))
   expect(result:find('NOT applied', 1, true) and result:find('the file ACE\'s manifest names', 1, true), 'C: stands down, names the case: ' .. result)
   one_line('C', 'the file ACE\'s manifest names')
   if cs then expect(debug.getinfo(cs.initialize, 'S').source:find('catalog_v2', 1, true), 'C: initialize unpatched (ACE\'s moved one)') end
   if cs then same_lookups(cs, 'C') end
end
world({ ace = 'missing', manifest = 'file(services/server/catalog_v2/catalog_service.lua)',
        moved = { module = 'stonehearth_ace.services.server.catalog_v2.catalog_service', kind = 'raise' } })
cs, src, result = load_shim('C raise')
expect(cs ~= nil and cs == W.cache[STOCK_COPY] and src == 'stock', 'C: a moved file that raises -> stock: ' .. tostring(src))
expect(result:find('catalog_v2.catalog_service: ', 1, true) and result:find('boom', 1, true), 'C: why names the moved file: ' .. result)
one_line('C raise', 'STOCK catalog service')

-- D: ACE's require raising / returning a non-table ------------------------------------------------------------------
world({ ace = 'raise' })
cs, src, result = load_shim('D raise')
expect(cs ~= nil and cs == W.cache[STOCK_COPY] and src == 'stock', 'D: raising -> stock: ' .. tostring(src))
expect(result:find('boom', 1, true), 'D: why has ACE\'s error: ' .. result)
one_line('D raise', 'STOCK catalog service')
if cs then same_lookups(cs, 'D') end
world({ ace = 'true' })
cs, src, result = load_shim('D true')
expect(cs ~= nil and cs == W.cache[STOCK_COPY] and src == 'stock' and result:find('it returned a boolean', 1, true), 'D: non-table -> stock: ' .. result)

-- E: ACE not loaded / manifest without the override -----------------------------------------------------------------
for _, m in ipairs({ 'raise', 'nooverrides', 'noentry' }) do
   world({ ace = 'missing', manifest = m })
   cs, src, result = load_shim('E ' .. m)
   expect(cs ~= nil and cs == W.cache[STOCK_COPY] and src == 'stock', 'E ' .. m .. ': stock: ' .. tostring(src))
   expect(result:find(m == 'raise' and 'manifest is not readable' or m == 'nooverrides' and 'manifest is not readable' or 'has no override', 1, true),
          'E ' .. m .. ': why: ' .. result)
   one_line('E ' .. m, 'STOCK catalog service')
end

-- F: targets outside ACE are never required -------------------------------------------------------------------------
for _, t in ipairs({ 'file(services/../../stonehearth_expanded_ace/evil.lua)', 'file(../stonehearth/services/server/catalog/catalog_service.lua)',
                     '/stonehearth_expanded_ace/services/server/catalog/catalog_service_shim.lua', 'file(services/server/catalog/catalog service.lua)',
                     'file(services/server/catalog/catalog_service.lua\'); x(\')', '/other_mod/services/server/catalog/catalog_service.lua', 'file()', 'x' }) do
   world({ ace = 'missing', manifest = t })
   cs, src, result = load_shim('F ' .. t)
   expect(cs ~= nil and cs == W.cache[STOCK_COPY] and src == 'stock', 'F: ' .. t .. ' -> stock: ' .. tostring(src))
   expect(result:find('is not a', 1, true) and result:find('file of ACE', 1, true), 'F: why: ' .. result)
end

-- G: the stock copy failing too -------------------------------------------------------------------------------------
world({ ace = 'missing', stock = 'raise' })
cs, src, result = load_shim('G')
expect(cs ~= nil and src == 'none' and type(cs.initialize) == 'function', 'G: a stub class: ' .. tostring(src))
expect(result:find('stock copy did not load either', 1, true) and result:find('stock copy: boom', 1, true), 'G: why: ' .. result)
one_line('G', 'a catalog service that does nothing')
if cs then local ok = pcall(function() local o = cs(); o:initialize() end); expect(ok, 'G: the stub initializes without error') end

-- H: environment problems -------------------------------------------------------------------------------------------
world({})
radiant.log.write_ = function() error('log broken') end
cs, src, result = load_shim('H log')
expect(cs == W.cache[ACE_MODULE] and result == 'applied', 'H: a broken log: ACE class, applied: ' .. result)
world({})
radiant.util = nil
cs, src, result = load_shim('H util')
expect(cs == W.cache[ACE_MODULE] and result == 'applied', 'H: radiant.util missing: default on: ' .. result)
world({ ace = 'missing' })
radiant.resources = nil
cs, src, result = load_shim('H resources')
expect(cs ~= nil and cs == W.cache[STOCK_COPY] and src == 'stock', 'H: radiant.resources missing -> stock: ' .. tostring(src))
world({})
W.host_require(MAT_MODULE)                                              -- (material.lua makes its logger at load)
radiant.log = nil
cs, src, result = load_shim('H nolog')
expect(cs == W.cache[ACE_MODULE] and result == 'applied', 'H: radiant.log missing: ACE class, applied: ' .. result)

-- I: the stock copy is the smod's patched file ----------------------------------------------------------------------
do
   local body = COPY_SRC:gsub('^\n*', '')
   local header = 0
   while body:match('^%-%- [^\n]*\n') and header < 10 do body = body:gsub('^%-%- [^\n]*\n', '', 1); header = header + 1 end
   local first, rest = body:match('^([^\n]*)\n(.*)$')
   local pfirst, prest = PATCHED_SRC:match('^([^\n]*)\n(.*)$')
   expect(header == 5, 'I: a 5-line header (' .. header .. ')')
   expect(first and first:match("^local Material = require 'stonehearth%.components%.material%.material'") ~= nil, 'I: Material by its full name: ' .. tostring(first))
   expect(pfirst == "local Material = require 'components.material.material'", 'I: the smod file requires Material relatively: ' .. tostring(pfirst))
   expect(rest == prest, 'I: the rest of the copy equals the smod\'s patched file')
end

print(string.format('catalog_shim_fallback_test: %s (%d failures)%s', fails == 0 and 'PASS' or 'FAIL', fails, MUTATION and (' [mutation ' .. MUTATION .. ']') or ''))
os.exit(fails == 0 and 0 or 1)

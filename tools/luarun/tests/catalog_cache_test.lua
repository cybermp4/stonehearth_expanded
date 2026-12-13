-- catalog_cache_test.lua - offline test of the catalog cache (roadmap 1.1 C.1, 2026-12-11), the module in our patched
-- stonehearth/services/client/catalog_client/catalog_client_service.lua, through the 3 places that use it: that client
-- service, our patched stock server service (base game) and stonehearth_expanded_ace's catalog service shim (ACE games).
-- The real catalog code runs on real data: stock's and ACE 0.9.6.23's catalog_lib.lua, ACE's server catalog service, and
-- every alias of stock's and ACE's manifests read from the extracted files (file(...) resolved, mixins NOT applied), plus a
-- made-up mod "shexp_test" with the hard cases: strings with | % " \ \0 newline and UTF-8 bytes, floats that need 17
-- digits, -0, 5e-324, 1e309 (inf), a deprecated alias, a duplicate entry (a callback with nil), alternate builder chains
-- that merge groups, alternates with iconic forms, a builder uri that is not in the catalog, injected buffs, a collision
-- region (a Point3). "A fresh Lua state" = new module instances, a new Lua JSON cache (JSON tables copied anew, as the
-- engine converts them anew), the same saved objects. Saved objects are kept as deep copies (the engine writes JSON).
--  per flavour (stock, ace) and side (server, client):
--   P  switch off: the stock build; nothing read or written
--   R  on, first run: the stock build, recorded (log line), same result as P (the watch changes nothing, pairs order included)
--   H  on, next run (a new Lua state): replayed (log line), same result as P: the catalog (content, table sharing, pairs
--      order), the server lists (buyable sets and their pairs order, likeable list, all_entity_uris and its pairs order,
--      number of Material objects, every lazy material lookup and its pairs order), ACE's alternate groups for every uri
--      (content, sharing, pairs order)
--   V  verify: same result as P, log line with 0 mismatches
--  stand-downs (stock build, same result as P, nothing new recorded): no hook key; a catalog_lib function wrapped by another
--  mod; ACE catalog scripts enabled; a second build in one Lua state; the key changing during the build; a record that
--  does not read back the same (removed); a torn record (miss, then recorded again); other mods (a miss into slot b, then
--  slot a overwritten by a third key, the newest two kept)
-- Usage: luarun.exe <lua dll> catalog_cache_test.lua <client service> <stock stonehearth dir> <ACE dir> <server service>
--        <shim> [mutation]
--   mutations (each must FAIL): order (entries replayed in reverse), post (no ACE post-processing), share (shared tables
--   encoded as copies), float (%.14g numbers), cbpos (callback positions off), nowatch (insertion order not logged), idx
--   (index key not checked), anyflavour (catalog_lib not checked), scripts (ACE catalog scripts not checked)
local CLIENT_PATH, STOCK_DIR, ACE_DIR, SERVER_PATH, SHIM_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
-- chunk names with forward slashes, as the game has them (run_tests.ps1 passes backslashes)
local function slashes(p)
   return p and (p:gsub('\\', '/')) or nil
end
CLIENT_PATH, STOCK_DIR, ACE_DIR, SERVER_PATH, SHIM_PATH = slashes(CLIENT_PATH), slashes(STOCK_DIR), slashes(ACE_DIR), slashes(SERVER_PATH), slashes(SHIM_PATH)
local function read(p)
   local f = io.open(p, 'rb')
   if not f then
      return nil
   end
   local s = f:read('*a')
   f:close()
   return (s:gsub('\r', ''))
end
local CLIENT_SRC = assert(read(CLIENT_PATH), 'client service')
local MUTATIONS = {
   order = { '      for i = 1, rec.nentries do\n         catalog[rec.ent_key[i]] = rec.ent_val[i]\n',
             '      for i = rec.nentries, 1, -1 do\n         catalog[rec.ent_key[i]] = rec.ent_val[i]\n' },
   post = { '         for _, alternates in pairs(mirror) do\n', '         for _, alternates in pairs({}) do\n' },
   share = { '            local id = TI[v]\n', '            local id = nil\n' },
   float = { "      local txt = string.format('%.17g', n)\n", "      local txt = string.format('%.14g', n)\n" },
   cbpos = { '            cb(rec.cb_alias[ci], rec.cb_result[ci], i)\n', '            cb(rec.cb_alias[ci], rec.cb_result[ci], i + 1)\n' },
   nowatch = { '         order[#order + 1] = k\n', '' },
   idx = { '         if type(e) == \'table\' and e.key == plan.key then\n', '         if type(e) == \'table\' then\n' },
   anyflavour = { "               if not (i and type(i.source) == 'string'", "               if false and not (i and type(i.source) == 'string'" },
   scripts = { '         if scripts then\n            return nil, \'ACE catalog scripts enabled', '         if false then\n            return nil, \'ACE catalog scripts enabled' },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation')
   local s, e = CLIENT_SRC:find(m[1], 1, true)
   assert(s, 'mutation did not apply: ' .. MUTATION)
   CLIENT_SRC = CLIENT_SRC:sub(1, s - 1) .. m[2] .. CLIENT_SRC:sub(e + 1)
end
-- the game's sandbox (radiant/lib/check_sandbox.lua): no upvalue / hook / registry access
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local passed, failed = 0, 0
local function expect(c, m)
   if c then
      passed = passed + 1
   else
      failed = failed + 1
      if failed <= 40 then
         print('FAIL: ' .. m)
      end
   end
end

------------------------------------------------------------------------------------------------------------------------
-- JSON (our own reader: objects keep file order, \u escapes as UTF-8)
local function utf8(c)
   if c < 0x80 then
      return string.char(c)
   elseif c < 0x800 then
      return string.char(0xC0 + math.floor(c / 64), 0x80 + c % 64)
   end
   return string.char(0xE0 + math.floor(c / 4096), 0x80 + math.floor(c / 64) % 64, 0x80 + c % 64)
end
local ESC = { n = '\n', t = '\t', r = '\r', b = '\b', f = '\f' }
local function json_decode(s)
   local pos = 1
   local function ws()
      pos = s:find('[^ \t\r\n]', pos) or (#s + 1)
   end
   local value
   local function str()
      local out, i = {}, pos + 1
      while true do
         local j = s:find('["\\]', i)
         if not j then
            error('open string')
         end
         out[#out + 1] = s:sub(i, j - 1)
         if s:sub(j, j) == '"' then
            pos = j + 1
            return table.concat(out)
         end
         local e = s:sub(j + 1, j + 1)
         if e == 'u' then
            out[#out + 1] = utf8(tonumber(s:sub(j + 2, j + 5), 16))
            i = j + 6
         else
            out[#out + 1] = ESC[e] or e
            i = j + 2
         end
      end
   end
   function value()
      ws()
      local c = s:sub(pos, pos)
      if c == '{' then
         local t = {}
         pos = pos + 1
         ws()
         if s:sub(pos, pos) == '}' then
            pos = pos + 1
            return t
         end
         while true do
            ws()
            local k = str()
            ws()
            assert(s:sub(pos, pos) == ':', 'json: : expected')
            pos = pos + 1
            t[k] = value()
            ws()
            local d = s:sub(pos, pos)
            pos = pos + 1
            if d == '}' then
               return t
            end
            assert(d == ',', 'json: , expected')
            ws()
            if s:sub(pos, pos) == '}' then   -- (a trailing comma)
               pos = pos + 1
               return t
            end
         end
      elseif c == '[' then
         local t = {}
         pos = pos + 1
         ws()
         if s:sub(pos, pos) == ']' then
            pos = pos + 1
            return t
         end
         while true do
            t[#t + 1] = value()
            ws()
            local d = s:sub(pos, pos)
            pos = pos + 1
            if d == ']' then
               return t
            end
            assert(d == ',', 'json: , expected in array')
            ws()
            if s:sub(pos, pos) == ']' then
               pos = pos + 1
               return t
            end
         end
      elseif c == '"' then
         return str()
      elseif s:sub(pos, pos + 3) == 'true' then
         pos = pos + 4
         return true
      elseif s:sub(pos, pos + 4) == 'false' then
         pos = pos + 5
         return false
      elseif s:sub(pos, pos + 3) == 'null' then
         pos = pos + 4
         return nil
      end
      local num = assert(s:match('^-?[%d%.eE+-]+', pos), 'json: value expected')
      pos = pos + #num
      return assert(tonumber(num), 'json: bad number')
   end
   local v = value()
   return v
end

------------------------------------------------------------------------------------------------------------------------
-- the made-up mod (paths are canonical: /shexp_test/<file>)
local function region(x, y, z)
   return { { min = { x = 0, y = 0, z = 0 }, max = { x = x, y = y, z = z } } }
end
local function forms(name, extra)
   local f = { iconic_form = '/shexp_test/' .. name .. '_iconic.json', ghost_form = '/shexp_test/' .. name .. '_ghost.json',
               placeable_on_ground = true }
   for k, v in pairs(extra or {}) do
      f[k] = v
   end
   return f
end
local function entity(cat, worth, comps, ed)
   local e = { type = 'entity', entity_data = { ['stonehearth:catalog'] = cat }, components = comps or {} }
   if worth then
      e.entity_data['stonehearth:net_worth'] = worth
   end
   for k, v in pairs(ed or {}) do
      e.entity_data[k] = v
   end
   return e
end
local VIRTUAL = {}
local TEST_MANIFEST = { info = { name = 'shexp_test' }, aliases = {}, deprecated_aliases = { old_weird = 'file(weird.json)' } }
local function add(alias, name, json, iconic)
   TEST_MANIFEST.aliases[alias] = 'file(' .. name .. '.json)'
   VIRTUAL['/shexp_test/' .. name .. '.json'] = json
   if iconic then
      VIRTUAL['/shexp_test/' .. name .. '_iconic.json'] = entity({ display_name = name .. ' iconic', material_tags = 'iconic ' .. name })
      VIRTUAL['/shexp_test/' .. name .. '_ghost.json'] = entity({ display_name = name .. ' ghost' })
   end
end
add('weird', 'weird', entity({ display_name = 'a|b%c"d\\e\0f\ng\255h\195\169', description = '', icon = '/shexp_test/x.png',
      category = 'test', material_tags = 'wood test|x', is_item = true }, { value_in_gold = 0.1, rarity = 'rare',
      shop_info = { buyable = true, shopkeeper_level = 2 } }, { ['stonehearth:entity_forms'] = forms('weird'),
      region_collision_shape = { region = region(2, 3, 1) } }, { ['stonehearth:appeal'] = { appeal = 3 } }), true)
add('floats', 'floats', entity({ display_name = 'floats', material_tags = { 'stone', 'test' } },
      { value_in_gold = 0.30000000000000004 }, { ['stonehearth:material'] = { tags = 'stone test float' } },
      { ['stonehearth:appeal'] = { appeal = -0 }, ['stonehearth:combat:weapon_data'] = { base_damage = 5e-324 },
        ['stonehearth:combat:armor_data'] = { base_damage_reduction = 123456789012345678 } }))
add('huge', 'huge', entity({ display_name = 'huge' }, { value_in_gold = tonumber('1e309'), shop_info = { buyable = true } }))
add('dup_root', 'dup', entity({ display_name = 'dup', material_tags = 'dup' }))
add('weird2', 'weird2', entity({ display_name = 'w2', material_tags = 'wood test' }, nil,
      { ['stonehearth:entity_forms'] = { iconic_form = 'shexp_test:dup_root', placeable_on_walls = true } }))
add('buff_a', 'buff_a', { type = 'buff', display_name = 'buff a', axis = 'positive' })
add('equip', 'equip', entity({ display_name = 'equip', material_tags = 'equipment test' }, { value_in_gold = 7 },
      { ['stonehearth:equipment_piece'] = { slot = 'mainhand', required_job_level = 2, roles = 'combat', ilevel = 3,
        injected_buffs = { 'shexp_test:buff_a', { uri = 'shexp_test:buff_a', stacks = 2 } } } }))
-- builder chains: 2 <- 1, 4 <- 3, 1 <- 4 (merges once both have groups), 6 <- 5, 5 <- 6, missing <- 7
local chains = { alt1 = 'alt2', alt3 = 'alt4', alt4 = 'alt1', alt5 = 'alt6', alt6 = 'alt5', alt7 = 'missing', alt8 = 'alt2' }
for i = 1, 8 do
   local name = 'alt' .. i
   local b = chains[name]
   add(name, name, entity({ display_name = name, material_tags = 'alt test', alternate_builder_uri = b and ('shexp_test:' .. b) },
         { value_in_gold = i, shop_info = { buyable = i % 2 == 0 } }, { ['stonehearth:entity_forms'] = forms(name) },
         { ['stonehearth:appeal'] = { appeal = i - 4 } }), true)
end
add('missing_file', 'nowhere', nil)

------------------------------------------------------------------------------------------------------------------------
-- files: aliases resolved through the manifests, file(...) inside JSON made absolute (as the engine does)
local MOD_DIRS = { stonehearth = STOCK_DIR, stonehearth_ace = ACE_DIR }
local FILES = {}        -- canonical path -> decoded table or false (the engine's JSON cache; survives Lua states)
local bad_files = 0
local function dir_of(p)
   return p:match('^(.*)/[^/]*$') or ''
end
local function normalize(p)
   local parts = {}
   for seg in p:gmatch('[^/]+') do
      if seg == '..' then
         parts[#parts] = nil
      elseif seg ~= '.' then
         parts[#parts + 1] = seg
      end
   end
   return '/' .. table.concat(parts, '/')
end
local function fs_path(canon)
   local mod, rest = canon:match('^/([^/]+)(/.*)$')
   local dir = mod and MOD_DIRS[mod]
   return dir and (dir .. rest) or nil
end
local function exists(canon)
   if VIRTUAL[canon] then
      return true
   end
   local p = fs_path(canon)
   local f = p and io.open(p, 'rb')
   if f then
      f:close()
      return true
   end
   return false
end
local function with_json_ext(canon)
   if canon:match('%.[%w]+$') then
      return canon
   end
   local last = canon:match('([^/]+)$')
   local cand = canon .. '/' .. (last or '') .. '.json'
   return exists(cand) and cand or canon
end
local MANIFESTS = {}
local function manifest(mod)
   if MANIFESTS[mod] == nil then
      if mod == 'shexp_test' then
         MANIFESTS[mod] = TEST_MANIFEST
      else
         local src = MOD_DIRS[mod] and read(MOD_DIRS[mod] .. '/manifest.json')
         local ok, m = pcall(json_decode, src or '')
         MANIFESTS[mod] = ok and type(m) == 'table' and m or false
      end
   end
   return MANIFESTS[mod] or nil
end
local function canonical(uri, depth)
   if type(uri) ~= 'string' then
      return nil
   end
   depth = depth or 0
   if depth > 8 then
      return nil
   end
   local mod, alias = uri:match('^([%w_]+):(.+)$')
   if mod then
      local m = manifest(mod)
      local v = m and ((m.aliases and m.aliases[alias]) or (m.deprecated_aliases and m.deprecated_aliases[alias]))
      if type(v) ~= 'string' then
         return nil
      end
      local rel = v:match('^file%((.-)%)$')
      if rel then
         return with_json_ext(normalize('/' .. mod .. '/' .. rel))
      elseif v:sub(1, 1) == '/' then
         return with_json_ext(normalize(v))
      end
      return canonical(v, depth + 1)
   end
   return with_json_ext(normalize(uri:sub(1, 1) == '/' and uri or ('/' .. uri)))
end
local function absolutize(t, dir)
   for k, v in pairs(t) do
      if type(v) == 'string' then
         local rel = v:match('^file%((.-)%)$')
         if rel then
            t[k] = with_json_ext(normalize(dir .. '/' .. rel))
         end
      elseif type(v) == 'table' then
         absolutize(v, dir)
      end
   end
end
local function file_json(canon)
   local f = FILES[canon]
   if f == nil then
      f = false
      if VIRTUAL[canon] ~= nil then
         f = VIRTUAL[canon]
      else
         local p = fs_path(canon)
         local src = p and read(p)
         if src then
            local ok, j = pcall(json_decode, src)
            if ok and type(j) == 'table' then
               absolutize(j, dir_of(canon))
               f = j
            else
               bad_files = bad_files + 1
            end
         end
      end
      FILES[canon] = f
   end
   return f or nil
end
local function deepcopy(t)
   if type(t) ~= 'table' then
      return t
   end
   local c = {}
   for k, v in pairs(t) do
      c[k] = deepcopy(v)
   end
   return c
end

------------------------------------------------------------------------------------------------------------------------
-- the engine around the catalog code
local SETTINGS, LOG, STORE = {}, {}, {}
local IO = { reads = 0, writes = 0, removes = 0 }
local NATIVE = { key = 'mods-v1', calls = 0, change_after = nil }
local CORRUPT_WRITE = false
local P3EQ = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
local function Point3(x, y, z)
   local u = newproxy(true)
   local mt = getmetatable(u)
   mt.__index = { x = x or 0, y = y or 0, z = z or 0 }
   mt.__eq = P3EQ
   return u
end
local function Region3()
   local r = {}
   function r:load(cubes)
      self.cubes = cubes
   end
   function r:get_bounds()
      local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
      for _, c in ipairs(self.cubes or {}) do
         lo = { math.min(lo[1], c.min.x), math.min(lo[2], c.min.y), math.min(lo[3], c.min.z) }
         hi = { math.max(hi[1], c.max.x), math.max(hi[2], c.max.y), math.max(hi[3], c.max.z) }
      end
      return { get_size = function() return Point3(hi[1] - lo[1], hi[2] - lo[2], hi[3] - lo[3]) end }
   end
   return r
end
_radiant = { om = { Entity = {} }, csg = { Point3 = Point3, Region3 = Region3 } }
_host = { get_realtime_us = function() return os.clock() * 1e6 end }
function string:split(sep, max)
   local out, start, n = {}, 1, 1
   while true do
      local a, b = self:find(sep, start, true)
      if not a or (max and n > max) then
         break
      end
      out[n] = self:sub(start, a - 1)
      start, n = b + 1, n + 1
   end
   out[n] = self:sub(start)
   return out
end
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls) return setmetatable({}, cls) end })
end
_G.class = class
local NOLOG = setmetatable({}, { __index = function() return function() end end })
local MOD_LIST = {}
local LUA_JSON = {}    -- radiant.resources' cached_json (per Lua state)
radiant = {
   log = { create_logger = function() return NOLOG end,
           write_ = function(_, _, fmt, ...) LOG[#LOG + 1] = string.format(fmt, ...) end },
   util = {
      merge_into_table = function(a, b)
         for k, v in pairs(b) do
            a[k] = v
         end
         return a
      end,
      split_string = function(s)
         local t = {}
         for w in s:gmatch('%S+') do
            t[#t + 1] = w
         end
         return t
      end,
      is_string = function(s) return type(s) == 'string' end,
      get_global_config = function(k, d)
         local v = SETTINGS[k]
         if v == nil then
            return d
         end
         return v
      end,
   },
   shallow_copy = function(t)
      local c = {}
      for k, v in pairs(t) do
         c[k] = v
      end
      return c
   end,
   resources = {
      get_mod_list = function() return MOD_LIST end,
      load_manifest = function(mod) return assert(manifest(mod), 'no manifest ' .. tostring(mod)) end,
      convert_to_canonical_path = function(uri) return canonical(uri) end,
      load_json = function(uri)
         if uri == nil then   -- (ACE data without its mixins can lack a buff uri)
            return nil
         end
         local c = LUA_JSON[uri]
         if c == nil then
            local canon = canonical(uri)
            c = canon and deepcopy(file_json(canon)) or false
            LUA_JSON[uri] = c
         end
         return c or nil
      end,
   },
   mods = {},
}
local function caller_is_stonehearth()   -- radiant.mods.* take the module name 3 levels up (__get_current_module_name(3))
   local info = debug.getinfo(3, 'S')
   return info and type(info.source) == 'string' and info.source:find('stonehearth/services/client/catalog_client/', 1, true) ~= nil
end
function radiant.mods.read_object(name)
   expect(caller_is_stonehearth(), 'read_object called from ' .. tostring(debug.getinfo(2, 'S').source))
   IO.reads = IO.reads + 1
   return deepcopy(STORE[name])
end
function radiant.mods.write_object(name, obj)
   expect(caller_is_stonehearth(), 'write_object called from ' .. tostring(debug.getinfo(2, 'S').source))
   IO.writes = IO.writes + 1
   local c = deepcopy(obj)
   if CORRUPT_WRITE and type(c.strings) == 'string' then
      c.strings = c.strings:sub(1, -3) .. 'X|'
   end
   STORE[name] = c
end
function radiant.mods.remove_object(name)
   IO.removes = IO.removes + 1
   STORE[name] = nil
end
stonehearth = { constants = { shop = { SALE_MULTIPLIER = 0.65 } } }

local function Material(str)
   local tags = type(str) == 'string' and radiant.util.split_string(str) or str
   local m = { material_subsets = {} }
   for _, t in ipairs(tags) do
      m.material_subsets[t] = true
   end
   m.material_subsets[table.concat(tags, '+')] = true
   return m
end

-- a fresh Lua state: new module instances, a new Lua JSON cache
local LOADED
local FILES_SRC = {}
local function load_file(path, ...)
   local src = FILES_SRC[path]
   if not src then
      src = path == CLIENT_PATH and CLIENT_SRC or assert(read(path), 'cannot read ' .. path)
      FILES_SRC[path] = src
   end
   return assert(loadstring(src, '@' .. path))(...)
end
local FLAVOUR
local function lib_path()
   return FLAVOUR == 'ace' and (ACE_DIR .. '/lib/catalog/catalog_lib.lua') or (STOCK_DIR .. '/lib/catalog/catalog_lib.lua')
end
local REQUIRE_PATHS
local function fresh_state(flavour, extra_mod)
   FLAVOUR = flavour
   LOADED, LUA_JSON = {}, {}
   MOD_LIST = flavour == 'ace' and { 'stonehearth', 'stonehearth_ace', 'shexp_test' } or { 'stonehearth', 'shexp_test' }
   if extra_mod then
      MOD_LIST[#MOD_LIST + 1] = extra_mod
   end
   REQUIRE_PATHS = {
      ['stonehearth.lib.catalog.catalog_lib'] = lib_path(),
      ['stonehearth.services.client.catalog_client.catalog_client_service'] = CLIENT_PATH,
      ['stonehearth_ace.services.server.catalog.catalog_service'] = ACE_DIR .. '/services/server/catalog/catalog_service.lua',
   }
end
function require(name)
   if LOADED[name] ~= nil then
      return LOADED[name]
   end
   local v
   if name == 'components.material.material' or name == 'stonehearth.components.material.material' then
      v = Material
   elseif REQUIRE_PATHS[name] then
      v = load_file(REQUIRE_PATHS[name])
   else
      v = {}   -- (catalog scripts named by a test)
   end
   LOADED[name] = v
   return v
end
local function cache_module()
   local ccs = require('stonehearth.services.client.catalog_client.catalog_client_service')
   local m = ccs.stonehearth_expanded_catalog_cache
   m.native_key = function()
      NATIVE.calls = NATIVE.calls + 1
      if NATIVE.change_after and NATIVE.calls > NATIVE.change_after then
         return NATIVE.key .. '-changed'
      end
      return NATIVE.key
   end
   return m
end

------------------------------------------------------------------------------------------------------------------------
-- running a build and taking its result
local function run(flavour, side, opts)
   opts = opts or {}
   fresh_state(flavour, opts.extra_mod)
   NATIVE.calls = 0
   local m = cache_module()
   if opts.no_key then
      m.native_key = nil
   end
   if opts.prepare then
      opts.prepare()
   end
   local lib = require('stonehearth.lib.catalog.catalog_lib')
   if opts.wrap then
      local orig = lib._add_catalog_description
      lib._add_catalog_description = function(...) return orig(...) end
   end
   local log_from = #LOG + 1
   local r = { lib = lib }
   if side == 'client' then
      local C = require('stonehearth.services.client.catalog_client.catalog_client_service')
      local svc = setmetatable({ __saved_variables = { get_data = function() return {} end } }, C)
      svc:initialize()
      r.catalog = svc._sv.catalog
      if opts.twice then
         svc:initialize()
         r.catalog = svc._sv.catalog
      end
   else
      local C = flavour == 'ace' and load_file(SHIM_PATH) or load_file(SERVER_PATH)
      local svc = C()
      svc:initialize()
      if opts.twice then
         svc:initialize()
      end
      r.svc = svc
      r.catalog = svc._catalog
   end
   r.log = {}
   for i = log_from, #LOG do
      r.log[#r.log + 1] = LOG[i]
   end
   r.logtext = table.concat(r.log, '\n')
   -- ACE's alternate groups for every uri in sight
   if flavour == 'ace' then
      r.alt = {}
      local seen = {}
      local function add(u)
         if type(u) == 'string' and not seen[u] then
            seen[u] = true
            r.alt[#r.alt + 1] = { u, lib.get_alternate_uris(u) }
         end
      end
      local keys = {}
      for k in pairs(r.catalog) do
         keys[#keys + 1] = k
      end
      table.sort(keys)
      for _, k in ipairs(keys) do
         add(k)
         add(r.catalog[k].iconic_uri)
      end
      for _, b in pairs(chains) do
         add('shexp_test:' .. b)
      end
   end
   return r
end

-- our own deep compare: content, sharing (one to one), pairs order of the ordered tables
local function diff(pairs_list, is_ordered)
   local ab, ba, todo = {}, {}, {}
   local n = { bad = 0, tables = 0, other_order = 0 }
   local function note(where, msg)
      n.bad = n.bad + 1
      if n.bad <= 3 then
         n.first = (n.first and (n.first .. ' | ') or '') .. tostring(where) .. ': ' .. msg
      end
   end
   local function cmp(a, b, where, ord)
      if type(a) ~= type(b) then
         return note(where, type(a) .. ' vs ' .. type(b))
      end
      if type(a) == 'table' then
         if ab[a] or ba[b] then
            if ab[a] ~= b then
               note(where, 'sharing differs')
            end
            return
         end
         ab[a], ba[b] = b, a
         todo[#todo + 1] = { a, b, where, ord }
      elseif type(a) == 'number' then
         if not ((a == b and (a ~= 0 or 1 / a == 1 / b)) or (a ~= a and b ~= b)) then
            note(where, string.format('%.17g vs %.17g', a, b))
         end
      elseif type(a) == 'userdata' then
         if not (a.x == b.x and a.y == b.y and a.z == b.z) then
            note(where, 'points differ')
         end
      elseif a ~= b then
         note(where, tostring(a) .. ' vs ' .. tostring(b))
      end
   end
   for _, p in ipairs(pairs_list) do
      cmp(p[1], p[2], p[3], p[4])
   end
   local i = 1
   while i <= #todo do
      local a, b, where, ord = todo[i][1], todo[i][2], todo[i][3], todo[i][4]
      n.tables = n.tables + 1
      local ka, kb = {}, {}
      for k in pairs(a) do
         ka[#ka + 1] = k
      end
      for k in pairs(b) do
         kb[#kb + 1] = k
      end
      if #ka ~= #kb then
         note(where, #ka .. ' vs ' .. #kb .. ' keys')
      end
      local same_order = #ka == #kb
      for j = 1, #ka do
         if ka[j] ~= kb[j] then
            same_order = false
         end
         local w = rawget(b, ka[j])
         if w == nil then
            note(where, 'key ' .. tostring(ka[j]) .. ' missing')
         else
            cmp(a[ka[j]], w, where, is_ordered and is_ordered(a, ka[j]))
         end
      end
      if not same_order then
         if ord then
            note(where, 'pairs order differs')
         else
            n.other_order = n.other_order + 1
         end
      end
      i = i + 1
   end
   return n
end
-- every part of a result that the game can see, with the tables whose pairs order matters marked
local function parts(r)
   local p = { { r.catalog, 'catalog', true } }
   local groups = {}
   if r.alt then
      for _, e in ipairs(r.alt) do
         p[#p + 1] = { e[2], 'alt ' .. e[1], true }
         if e[2] then
            groups[e[2]] = true
         end
      end
   end
   if r.svc then
      local s = r.svc
      p[#p + 1] = { s._shop_buyable_items, 'buyable', true }
      p[#p + 1] = { s._shop_specific_buyable_items or false, 'specific buyable', true }
      p[#p + 1] = { s._likeable_items, 'likeable', true }
      p[#p + 1] = { s._all_entity_uris, 'all_entity_uris', true }
      local nm = 0
      for _ in pairs(s._materials) do
         nm = nm + 1
      end
      p[#p + 1] = { nm, 'Material objects' }
      local ids, seen = {}, {}
      for _, mat in pairs(s._materials) do
         for id in pairs(mat.material_subsets) do
            if not seen[id] then
               seen[id] = true
               ids[#ids + 1] = id
            end
         end
      end
      table.sort(ids)
      local lazy = {}
      for _, id in ipairs(ids) do
         lazy[#lazy + 1] = s._materials_to_matching_uris[id] or false
      end
      p[#p + 1] = { lazy, 'lazy material lookups', true }
      groups[lazy] = 'children'
   end
   return p, groups
end
local function same_result(a, b, label)
   local pa, ga = parts(a)
   local pb = parts(b)
   local list = {}
   for i = 1, #pa do
      list[i] = { pa[i][1], pb[i] and pb[i][1], label .. ': ' .. pa[i][2], pa[i][3] }
   end
   -- alternate groups (wherever they hang) and the lazy uri tables keep their pairs order too; entries' fields need not
   local n = diff(list, function(t, k)
      local v = t[k]
      return ga[t] == 'children' or (type(v) == 'table' and ga[v] == true)
   end)
   expect(n.bad == 0, label .. ': ' .. n.bad .. ' differences (' .. tostring(n.first) .. ')')
   return n
end
local function has(r, pat, label)
   expect(r.logtext:find(pat) ~= nil, label .. ': log lacks "' .. pat .. '"; log: ' .. r.logtext:sub(1, 600))
end
local function count_store()
   local n = 0
   for _ in pairs(STORE) do
      n = n + 1
   end
   return n
end

------------------------------------------------------------------------------------------------------------------------
local t_start = os.clock()
local summary = {}
for _, flavour in ipairs({ 'stock', 'ace' }) do
   for _, side in ipairs({ 'server', 'client' }) do
      local L = flavour .. ' ' .. side
      STORE, NATIVE.key, NATIVE.change_after, CORRUPT_WRITE = {}, 'mods-v1', nil, false
      SETTINGS['mods.stonehearth.stonehearth_expanded_catalog_cache'] = 0
      local io0 = IO.reads + IO.writes
      local t0 = os.clock()
      local P = run(flavour, side)
      local tp = os.clock() - t0
      expect(IO.reads + IO.writes == io0, L .. ' P: switch off read or wrote saved objects')
      expect(next(P.catalog) ~= nil, L .. ' P: empty catalog')
      SETTINGS['mods.stonehearth.stonehearth_expanded_catalog_cache'] = nil   -- unset = on (default since 2026-12-12)
      t0 = os.clock()
      local R = run(flavour, side)
      local tr = os.clock() - t0
      has(R, 'stock build .*recorded in slot a', L .. ' R')
      same_result(P, R, L .. ' R vs P')
      t0 = os.clock()
      local H = run(flavour, side)
      local th = os.clock() - t0
      has(H, 'replayed record a', L .. ' H')
      same_result(P, H, L .. ' H vs P')
      SETTINGS['mods.stonehearth.stonehearth_expanded_catalog_cache'] = 2
      local V = run(flavour, side)
      has(V, 'verify of record a: %d+ tables compared, 0 mismatches, 0 callback mismatches', L .. ' V')
      same_result(P, V, L .. ' V vs P')
      SETTINGS['mods.stonehearth.stonehearth_expanded_catalog_cache'] = 1
      local entries = 0
      for _ in pairs(P.catalog) do
         entries = entries + 1
      end
      local rec = STORE['stonehearth_expanded_catalog_' .. side .. '_a']
      summary[#summary + 1] = string.format('%s: %d entries; stock build %.2f s, recording build %.2f s, replay %.2f s; record %d + %d bytes',
            L, entries, tp, tr, th, rec and #rec.strings or 0, rec and #rec.codes or 0)

      -- stand-downs
      local before = count_store()
      local D = run(flavour, side, { no_key = true })
      has(D, 'stock build %(no mod hashes %(radiant:', L .. ' no key (no engine answer offline)')
      same_result(P, D, L .. ' no key')
      D = run(flavour, side, { wrap = true })
      has(D, 'stock build %(catalog_lib%._add_catalog_description is not', L .. ' wrapped')
      same_result(P, D, L .. ' wrapped')
      if flavour == 'ace' then
         D = run(flavour, side, { prepare = function()
            LUA_JSON['stonehearth_ace/scripts/catalog_scripts.json'] = { entity_scripts = { ['shexp_test.no_script'] = true } }
         end })
         has(D, 'stock build %(ACE catalog scripts enabled %(shexp_test%.no_script%)', L .. ' scripts')
         same_result(P, D, L .. ' scripts')
      end
      D = run(flavour, side, { twice = true })
      has(D, 'stock build %(a second build in this Lua state%)', L .. ' twice')
      expect(count_store() == before, L .. ' stand-downs wrote saved objects')

      -- other mods: a miss into slot b; a third key overwrites slot a (the older); the second key still replays
      NATIVE.key = 'mods-v2'
      D = run(flavour, side)
      has(D, 'no record for these mods%); recorded in slot b', L .. ' v2')
      same_result(P, D, L .. ' v2')
      NATIVE.key = 'mods-v3'
      D = run(flavour, side)
      has(D, 'recorded in slot a', L .. ' v3')
      NATIVE.key = 'mods-v2'
      D = run(flavour, side)
      has(D, 'replayed record b', L .. ' v2 again')
      NATIVE.key = 'mods-v1'
      D = run(flavour, side)
      has(D, 'recorded in slot a', L .. ' v1 again (slot a, v3, was the older: v2 replayed last)')
      -- the key changing during the build: not recorded
      NATIVE.key, NATIVE.change_after = 'mods-v4', 1
      D = run(flavour, side)
      has(D, 'not recorded: the key changed during the build', L .. ' key change')
      same_result(P, D, L .. ' key change')
      NATIVE.change_after = nil
      -- a record that does not read back the same: removed, not in the index
      CORRUPT_WRITE = true
      D = run(flavour, side)
      has(D, 'not recorded: the record did not read back the same', L .. ' corrupt write')
      CORRUPT_WRITE = false
      D = run(flavour, side)
      has(D, 'no record for these mods%); recorded', L .. ' after corrupt write')
      -- a torn record: a miss, then recorded again
      local idx = STORE['stonehearth_expanded_catalog_' .. side .. '_index']
      local slot = idx and ((idx.a and idx.a.key == 'mods-v4') and 'a' or 'b')
      local o = STORE['stonehearth_expanded_catalog_' .. side .. '_' .. tostring(slot)]
      expect(o ~= nil, L .. ' torn: no record for mods-v4')
      if o then
         o.codes = o.codes:sub(1, #o.codes - 5)
      end
      D = run(flavour, side)
      has(D, 'unreadable or torn%); recorded', L .. ' torn')
      same_result(P, D, L .. ' torn')
      D = run(flavour, side)
      has(D, 'replayed record', L .. ' after torn')
      same_result(P, D, L .. ' after torn')
   end
end

------------------------------------------------------------------------------------------------------------------------
-- the key from the engine's own mod hashes (2026-12-12; no hook key): stand-ins for radiant:discover_mods_and_version
-- (server) and radiant:get_all_mods (client) with the answer shapes the probe runs logged in game
-- (runs\20261212_000141 / _000456)
local ENGINE = {}
local function engine_hash(name)
   return string.format('%08x', #name * 7919 + ((name == 'shexp_test') and ENGINE.gen or 0)) .. name
end
_radiant.call = function(name)
   local d = {}
   function d:done(fn)
      if ENGINE.silent then
         return d
      end
      if name == 'radiant:discover_mods_and_version' then
         local mods = { not_loaded = { hash = 'ffff', modType = 3, clientOnly = false } }
         for _, n in ipairs(MOD_LIST) do
            if n ~= ENGINE.missing then
               mods[n] = { hash = engine_hash(n), modType = 0, clientOnly = false, steamFileId = '', title = n, visibility = 0 }
            end
         end
         fn({ mods = mods, version = '1.1.0.949', mod_order = MOD_LIST, client_only_mods = {},
              hot_loaded_manifest_order = ENGINE.hot or {} })
      elseif name == 'radiant:get_all_mods' then
         local list = { { name = 'not_loaded', hash = 'ffff', modType = 3, userEnabled = false, status = 0 } }
         for _, n in ipairs(MOD_LIST) do
            if n ~= ENGINE.missing then
               list[#list + 1] = { name = n, hash = engine_hash(n), modType = 3, userEnabled = true, status = 0, flag = 0 }
            end
         end
         if ENGINE.dup then   -- a second installed copy of one mod (12-12 verify run: cy_bard), first or last in the list
            table.insert(list, ENGINE.dup_first and 1 or #list + 1,
                  { name = ENGINE.dup, hash = ENGINE.dup_hash or 'abcd', modType = 3, userEnabled = true, status = 0 })
         end
         fn(list)
      else
         error('could not dispatch ' .. tostring(name))
      end
      return d
   end
   return d
end
local function erun(side, xv)   -- no hook key; xv: Stonehearth Expanded's version (false: no version.json)
   return run('stock', side, { no_key = true, prepare = function()
      LUA_JSON['stonehearth/stonehearth_expanded/version.json'] = xv ~= false and { version = xv or '1.1.0-rc1' } or false
   end })
end
for _, side in ipairs({ 'server', 'client' }) do
   local L = 'engine key ' .. side
   STORE, ENGINE = {}, { gen = 1 }
   SETTINGS['mods.stonehearth.stonehearth_expanded_catalog_cache'] = 0
   local P = run('stock', side)
   SETTINGS['mods.stonehearth.stonehearth_expanded_catalog_cache'] = 1
   local D = erun(side)
   has(D, 'stock build .*recorded in slot a', L .. ' first build')
   same_result(P, D, L .. ' first build')
   D = erun(side)
   has(D, 'replayed record a', L .. ' same mods')
   same_result(P, D, L .. ' same mods')
   ENGINE.gen = 2                                   -- one mod's content changed: another hash
   D = erun(side)
   has(D, 'no record for these mods%); recorded in slot b', L .. ' a mod changed')
   same_result(P, D, L .. ' a mod changed')
   ENGINE.gen = 1
   D = erun(side)
   has(D, 'replayed record a', L .. ' the first mods again')
   D = erun(side, '1.1.0-rc2')                      -- another Stonehearth Expanded version
   has(D, 'no record for these mods%); recorded', L .. ' another Expanded version')
   local before = count_store()
   ENGINE.missing = 'shexp_test'
   D = erun(side)
   has(D, 'stock build %(no mod hashes %(no content hash for mod shexp_test%)', L .. ' a mod without a hash')
   same_result(P, D, L .. ' a mod without a hash')
   ENGINE.missing = nil
   if side == 'server' then
      ENGINE.hot = { 'shexp_test' }
      D = erun(side)
      has(D, 'stock build %(no mod hashes %(a hot%-loaded manifest%)', L .. ' a hot-loaded manifest')
      ENGINE.hot = nil
   end
   ENGINE.silent = true
   D = erun(side)
   has(D, 'stock build %(no mod hashes %(radiant:[%w_:]+: no answer at once%)', L .. ' no answer at once')
   ENGINE.silent = nil
   D = erun(side, false)
   has(D, 'stock build %(no mod hashes %(no Stonehearth Expanded version%)', L .. ' no version')
   same_result(P, D, L .. ' no version')
   expect(count_store() == before, L .. ' stand-downs wrote saved objects')
   if side == 'client' then   -- two installed copies of one mod: both hashes in the key, in any list order
      ENGINE.dup = 'shexp_test'
      D = erun(side)
      has(D, 'no record for these mods%); recorded', L .. ' a second copy of a mod')
      same_result(P, D, L .. ' a second copy of a mod')
      ENGINE.dup_first = true
      D = erun(side)
      has(D, 'replayed record', L .. ' the second copy listed first')
      ENGINE.dup_hash = 'abce'
      D = erun(side)
      has(D, 'no record for these mods%); recorded', L .. ' the second copy changed')
      ENGINE.dup, ENGINE.dup_first, ENGINE.dup_hash = nil, nil, nil
   end
end
_radiant.call = nil
print(string.format('json files that did not parse: %d (left out, as missing files)', bad_files))
for _, s in ipairs(summary) do
   print(s)
end
print(string.format('%d passed, %d failed (%.1f s)', passed, failed, os.clock() - t_start))
os.exit(failed == 0 and 0 or 1)

-- Offline test for the RC 3 round-3 package P5 bakes in the building components (base-game fixes baked into our patched
-- stonehearth.smod copies; patches\smod\stonehearth\..., keeping every stock line number):
--   components/building2/building.lua           fixture_cost_guard (_on_fixture_changed), remove_blueprint_guard
--                                               (remove_blueprint), support_union_add (_set_as_support, switch),
--                                               building_undo_cap (end_undo_transaction + restore, switch)
--   components/building2/scaffolding/scaffolding_region.lua   scaffolding_chunk_gone (activate)
--   components/building2/scaffolding/scaffolding.lua          scaffolding_maps_restore (restore)
--   components/building2/blueprints/blueprint.lua             blueprint_region_once (diff, switch)
--   components/building2/plan/nodes/new_mining_node.lua       dig_node_covered (start + restore, switch)
-- The REAL stock and patched files run (each whole, in a chunk named like the game file) on stand-in csg types,
-- entities, events and the REAL helper patches\smod_new\stonehearth\stonehearth_expanded\baked.lua:
--  A. each file: stock's line count, only the expected lines differ;
--  B. stock and patched on the same inputs: the same results where stock works, the fix where stock fails / differs;
--  C. switch off ("0" / false): the patched file does what stock does;
--  D. (the pinned mod fixes on these files are checked by baked_lines_test and by unveil_rescue_test, ladder_keep_test
--     and chunk_batch_test run on the patched files);
--  E. each patched slot: the helper's slot check at the first game loop says "on" / "off"; a twin patch file's function
--     (a chunk named like <mod>/patches/<twin file>) in the slot is replaced by ours; another function is left and said;
--     a function made by loadstring (the game's sandbox drops chunk names) is left;
--  F. mutations of the patched code (each must make a check fail).
-- Usage: luarun.exe <lua dll> building_bakes_test.lua <stock stonehearth dir> <patched dir (patches\smod)> <baked.lua>
local STOCK_DIR, PATCHED_DIR, BAKED_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILES = {
   building = 'components/building2/building.lua',
   sr = 'components/building2/scaffolding/scaffolding_region.lua',
   sc = 'components/building2/scaffolding/scaffolding.lua',
   bp = 'components/building2/blueprints/blueprint.lua',
   mn = 'components/building2/plan/nodes/new_mining_node.lua',
}
local STOCK, PATCHED = {}, {}
for k, rel in pairs(FILES) do STOCK[k] = read(STOCK_DIR .. '/' .. rel); PATCHED[k] = read(PATCHED_DIR .. '/stonehearth/' .. rel) end
local BAKED_SRC = read(BAKED_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local checks, fails, quiet = 0, 0, nil
local function expect(c, m)
   if quiet then if not c then quiet.n = quiet.n + 1 end return c end
   checks = checks + 1
   if not c then fails = fails + 1; print('FAIL: ' .. m) end
   return c
end
local function mutate(src, from, to)
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   return src:sub(1, s - 1) .. to .. src:sub(e + 1)
end
local mutations = {}
local function mutant(name, fn)                      -- fn runs checks on mutated code: at least one must fail
   quiet = { n = 0 }
   local ok, err = pcall(fn)
   local n = quiet.n
   quiet = nil
   mutations[#mutations + 1] = string.format('%s: %s', name, not ok and ('error (' .. tostring(err):sub(1, 80) .. ')') or (n .. ' checks failed'))
   expect(not ok or n > 0, 'F: the mutation "' .. name .. '" is caught')
end

-- A: the files ------------------------------------------------------------------------------------------------------------
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; if t[#t] == '' then t[#t] = nil end; return t end
local EXPECTED_LINES = {
   building = '27,28,29,147,150,258,266,391,394,496,500,1008,1009,1012',
   sr = '29,61,70', sc = '19,41,92', bp = '13,117,128,129,138,146,166,213,218',
   mn = '3,5,6,13,19,31,35,48,50,59,61,67',
}
for k in pairs(FILES) do
   local s, p = lines_of(STOCK[k]), lines_of(PATCHED[k])
   expect(#s == #p, 'A: ' .. k .. ': stock\'s line count (' .. #s .. ' / ' .. #p .. ')')
   local differ = {}
   for i = 1, math.max(#s, #p) do if s[i] ~= p[i] then differ[#differ + 1] = i end end
   expect(table.concat(differ, ',') == EXPECTED_LINES[k], 'A: ' .. k .. ': only lines ' .. EXPECTED_LINES[k] .. ' differ (' .. table.concat(differ, ',') .. ')')
   for i, l in ipairs(p) do
      if s[i] ~= l then expect(not l:find('[^\32-\126]') and l:find('[stonehearth_expanded]', 1, true), 'A: ' .. k .. ':' .. i .. ' is ASCII and marked') end
   end
end

-- csg stand-ins: points, cubes, voxel-set regions --------------------------------------------------------------------------
local P3mt = {}
P3mt.__index = P3mt
local function P3(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, P3mt) end
P3mt.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3mt.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3mt.__unm = function(a) return P3(-a.x, -a.y, -a.z) end
P3mt.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3mt.__tostring = function(a) return '(' .. a.x .. ',' .. a.y .. ',' .. a.z .. ')' end
local C3mt = {}
C3mt.__index = C3mt
local function C3(a, b)
   if a == nil then return setmetatable({ min = P3(), max = P3() }, C3mt) end
   return setmetatable({ min = P3(a.x, a.y, a.z), max = P3(b.x, b.y, b.z) }, C3mt)
end
function C3mt:get_area() local s = self.max - self.min; if s.x <= 0 or s.y <= 0 or s.z <= 0 then return 0 end return s.x * s.y * s.z end
function C3mt:inflated(d) return C3(self.min - d, self.max + d) end
local Rmt = {}
Rmt.__index = Rmt
local function rk(x, y, z) return x .. ',' .. y .. ',' .. z end
local function newR() return setmetatable({ v = {}, n = 0 }, Rmt) end
function Rmt:_set(x, y, z) local k = rk(x, y, z); if not self.v[k] then self.v[k] = { x, y, z }; self.n = self.n + 1 end end
function Rmt:_has(x, y, z) return self.v[rk(x, y, z)] ~= nil end
function Rmt:add_cube(c)
   for x = c.min.x, c.max.x - 1 do for y = c.min.y, c.max.y - 1 do for z = c.min.z, c.max.z - 1 do self:_set(x, y, z) end end end
   return self
end
local function R3(c) local r = newR(); if c then r:add_cube(c) end return r end
function Rmt:add_region(o) for _, p in pairs(o.v) do self:_set(p[1], p[2], p[3]) end return self end
function Rmt:subtract_region(o)
   for k, p in pairs(self.v) do if o:_has(p[1], p[2], p[3]) then self.v[k] = nil; self.n = self.n - 1 end end
   return self
end
function Rmt:duplicate() local r = newR(); for k, p in pairs(self.v) do r.v[k] = { p[1], p[2], p[3] } end; r.n = self.n; return r end
Rmt.__add = function(a, b) return a:duplicate():add_region(b) end
Rmt.__sub = function(a, b) return a:duplicate():subtract_region(b) end
function Rmt:translated(d) local r = newR(); for _, p in pairs(self.v) do r:_set(p[1] + d.x, p[2] + d.y, p[3] + d.z) end return r end
function Rmt:intersect_region(o) local r = newR(); for _, p in pairs(self.v) do if o:_has(p[1], p[2], p[3]) then r:_set(p[1], p[2], p[3]) end end return r end
function Rmt:intersect_cube(c) return self:intersect_region(R3(c)) end
function Rmt:intersects_region(o) for _, p in pairs(self.v) do if o:_has(p[1], p[2], p[3]) then return true end end return false end
function Rmt:get_area() return self.n end
function Rmt:empty() return self.n == 0 end
function Rmt:clear() self.v = {}; self.n = 0 end
function Rmt:copy_region(o) self:clear(); return self:add_region(o) end
function Rmt:optimize() end
function Rmt:set_tag() end
function Rmt:get_bounds()
   if self.n == 0 then return C3() end
   local a, b
   for _, p in pairs(self.v) do
      if not a then a = P3(p[1], p[2], p[3]); b = P3(p[1] + 1, p[2] + 1, p[3] + 1)
      else
         a.x, a.y, a.z = math.min(a.x, p[1]), math.min(a.y, p[2]), math.min(a.z, p[3])
         b.x, b.y, b.z = math.max(b.x, p[1] + 1), math.max(b.y, p[2] + 1), math.max(b.z, p[3] + 1)
      end
   end
   return C3(a, b)
end
function Rmt:key()
   local t = {}
   for k in pairs(self.v) do t[#t + 1] = k end
   table.sort(t)
   return table.concat(t, ';')
end
local function cube_r(x0, y0, z0, x1, y1, z1) return R3(C3(P3(x0, y0, z0), P3(x1, y1, z1))) end
local Point3 = setmetatable({ zero = P3(0, 0, 0), unit_z = P3(0, 0, 1) }, { __call = function(_, x, y, z) return P3(x, y, z) end })
local Region3 = setmetatable({}, { __call = function(_, c) if getmetatable(c) == Rmt then return c:duplicate() end return R3(c) end })
local Cube3 = setmetatable({}, { __call = function(_, a, b) return C3(a, b) end })

-- maps (the engine's number / point maps): get of a missing key throws, as stock relies on (building_service.lua:122-126)
local function newmap()
   local m = { t = {} }
   function m:contains(k) return self.t[k] ~= nil end
   function m:get(k) if self.t[k] == nil then error('map: no key ' .. tostring(k)) end return self.t[k] end
   function m:remove(k) self.t[k] = nil end
   function m:add(k, v) self.t[k] = v end
   function m:each() return pairs(self.t) end
   function m:clear() self.t = {} end
   return m
end

-- the world: log, settings, game loop, events, entities -------------------------------------------------------------------
local W
local UNLISTEN = {}
local EV = { UNLISTEN = UNLISTEN }
function EV.listen(obj, ev, a, b)
   local fn = type(a) == 'function' and a or function(...) return b(a, ...) end
   local e = { fn = fn, alive = true }
   W.listeners[obj] = W.listeners[obj] or {}
   local l = W.listeners[obj][ev] or {}
   W.listeners[obj][ev] = l
   l[#l + 1] = e
   W.listens = W.listens + 1
   return { destroy = function() e.alive = false end }
end
function EV.listen_once(obj, ev, a, b)
   return EV.listen(obj, ev, function(...) if b then b(a, ...) else a(...) end return UNLISTEN end)
end
function EV.trigger(obj, ev, ...)
   local l = W.listeners[obj] and W.listeners[obj][ev]
   if not l then return end
   local copy = {}
   for i, e in ipairs(l) do copy[i] = e end
   for _, e in ipairs(copy) do if e.alive and e.fn(...) == UNLISTEN then e.alive = false end end
end
function EV.trigger_async(obj, ev, ...) W.queue[#W.queue + 1] = { obj, ev, { ... }, select('#', ...) }; W.async[#W.async + 1] = ev end
local function deliver()
   local n = 0
   while #W.queue > 0 and n < 1000 do
      n = n + 1
      local q = table.remove(W.queue, 1)
      EV.trigger(q[1], q[2], unpack(q[3], 1, q[4]))
   end
end
local function count(list, v) local n = 0; for _, x in ipairs(list) do if x == v then n = n + 1 end end return n end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end

local function ent(o)
   W.next_id = W.next_id + 1
   local e = o or {}
   e.id, e.valid, e.comps = W.next_id, true, e.comps or {}
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_component(n) if not self.valid then error('invalid entity') end return self.comps[n] end
   e.get = e.get_component
   function e:add_component(n) if not self.valid then error('invalid entity') end self.comps[n] = self.comps[n] or {}; return self.comps[n] end
   return e
end

local nolog = setmetatable({}, { __index = function() return function() end end })
local RCMT = { __call = function(self, ...)
   local o = setmetatable({}, self)
   o.__classname = self.__classname
   if o.__init then o:__init(...) end
   return o
end }
local function reset(config)
   W = { log = {}, config = config or {}, loop = {}, queue = {}, async = {}, listeners = {}, listens = 0, marks = 0,
         next_id = 100, digs = 0, terrain = newR(), bedrock = newR(), zones = {}, status = 'BUILDING', baked = nil }
   _G.radiant = {
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn end,
      events = EV, is_server = true,
      empty = function(t) return next(t) == nil end,
      size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end,
      alloc_region3 = function() local b = { r = newR(), adds = 0 }
         local cursor = { clear = function() b.r:clear() end, add_region = function(_, r) b.adds = b.adds + 1; b.r:add_region(r) end }
         function b:modify(fn) fn(cursor) end
         function b:get() return self.r end
         return b end,
      alloc_number_map = newmap,
      class = function(...)
         local c = {}
         c.__index, c.__class = c, c
         for _, x in ipairs({ ... }) do
            if type(x) == 'string' then c.__classname = 'stonehearth:' .. x
            else for k, v in pairs(x) do if type(v) == 'function' then c[k] = v end end end
         end
         return setmetatable(c, RCMT)
      end,
      entities = {
         get_player_id = function() return 'player_1' end,
         get_world_grid_location = function(e) return e.location end,
         destroy_entity = function(e) W.destroy_zone(e, false) end,
      },
      terrain = { intersect_region = function(r) return W.terrain:intersect_region(r) end },
   }
   _G.class = function() local c = {}; c.__index = c; return c end
   _G._radiant = { csg = { Point3 = Point3, Region3 = Region3, Cube3 = Cube3, Color4 = function() return {} end, Point2 = function() return {} end, Region2 = function() return {} end },
                   sim = { alloc_point2_map = newmap }, dm = { TraceCategories = {} } }
   _G.stonehearth = {
      constants = { item_quality = { KEY_SEPARATOR = '+' },
                    building = { building_status = { PAUSED = 'PAUSED', BUILDING = 'BUILDING' },
                                 block_kinds = { BLOCK = 0, ROOF = 1, TERRAIN = 2, WALL_N = 3, WALL_E = 4, WALL_S = 5, WALL_W = 6 } } },
      town = { get_town = function() return { get_mining_zones = function() return W.zones end } end },
      mining = { dig_region = function(_, player_id, region, purpose, options) return W.dig_region(region) end },
   }
end

-- the helper (one module per game Lua state) and the files ------------------------------------------------------------------
local function fresh_baked() W.baked = assert(loadstring(BAKED_SRC, '@stonehearth/stonehearth_expanded/baked.lua'))() return W.baked end
local function game_loop() local l = W.loop; W.loop = {}; for _, f in ipairs(l) do f() end end
local BASE_STUBS = {}
local function load_file(src, key, stubs)
   local real = require
   _G.require = function(name)
      if name == 'stonehearth.stonehearth_expanded.baked' then
         if W.baked then return W.baked end
         if W.require_throws then error("module 'stonehearth.stonehearth_expanded.baked' not found") end
         return nil                                   -- the game's require: nil for a missing module (radiant lib/env.lua)
      end
      if stubs and stubs[name] ~= nil then return stubs[name] end
      return {}
   end
   local ok, res = pcall(function() return assert(loadstring(src, '@stonehearth/' .. FILES[key]))() end)
   _G.require = real
   assert(ok, res)
   return res
end

-- ===== building.lua =====================================================================================================
local function new_building(B)
   local b = setmetatable({ _entity = ent(), _sv = { item_cost = {}, blueprints = newmap(), _supported_regions = {},
         support_region = radiant.alloc_region3(), _op_stack = {}, _current_op = 0, version = 1 },
         __saved_variables = { mark_changed = function() W.marks = W.marks + 1 end } }, B)
   b.get_costs = function() return {}, {} end
   return b
end

-- B: fixture_cost_guard, remove_blueprint_guard (no switch: they also run without the helper)
local function check_guards(src, is_patched, with_helper, tag)
   reset()
   if with_helper then fresh_baked() end
   local B = load_file(src, 'building')
   local b = new_building(B)
   b._sv.item_cost['stonehearth:chair+1'] = 2
   b:_on_fixture_changed('stonehearth:chair', 1)
   expect(b._sv.item_cost['stonehearth:chair+1'] == 1 and count(W.async, 'stonehearth:build2:costs_changed') == 1 and W.marks == 1,
          tag .. ': a listed fixture counts down, signals, marks')
   local ok = pcall(b._on_fixture_changed, b, 'stonehearth:table', 2)
   if is_patched then
      expect(ok and b._sv.item_cost['stonehearth:table+2'] == nil and count(W.async, 'stonehearth:build2:costs_changed') == 2
             and W.marks == 2 and b._sv.item_cost['stonehearth:chair+1'] == 1, tag .. ': an unlisted fixture: no error, no count, still signals')
      expect(not with_helper or has('fixture_cost_guard: '), tag .. ': fixture_cost_guard ran line')
   else
      expect(not ok, tag .. ': stock throws on an unlisted fixture')
   end
   W.marks = 0
   b._sv.blueprints:add(5, 'bp5')
   b:remove_blueprint(5)
   expect(not b._sv.blueprints:contains(5) and W.marks == 1, tag .. ': a held blueprint is removed, marked')
   ok = pcall(b.remove_blueprint, b, 9)
   if is_patched then
      expect(ok and W.marks == 1, tag .. ': an unknown bid: no error, nothing marked')
      expect(not with_helper or has('remove_blueprint_guard: '), tag .. ': remove_blueprint_guard ran line')
   else
      expect(not ok, tag .. ': stock throws on an unknown bid')
   end
end
check_guards(STOCK.building, false, true, 'B stock')
check_guards(PATCHED.building, true, true, 'B patched')
check_guards(PATCHED.building, true, false, 'B patched without the helper')
-- every patched file loads without the helper, whether the game's require answers nil or a require throws
for key in pairs(FILES) do
   for _, throws in ipairs({ false, true }) do
      reset(); W.require_throws = throws
      local ok, err = pcall(load_file, PATCHED[key], key, key == 'bp' and {} or nil)
      expect(ok and #W.loop == 0, 'B: ' .. key .. ' loads without the helper (require ' .. (throws and 'throws' or 'gives nil') .. ') ' .. tostring(err))
   end
end
mutant('fixture_cost_guard: count down a missing key', function()
   check_guards(mutate(PATCHED.building, 'if self._sv.item_cost[cost_lookup] then', 'if true then'), true, true, 'F')
end)
mutant('remove_blueprint_guard: no contains test', function()
   check_guards(mutate(PATCHED.building, 'if not self._sv.blueprints:contains(bid) then', 'if false then'), true, true, 'F')
end)

print("## support")
-- B/C: support_union_add, random set / replace / remove sequences against the union of all saved regions
local function rand_region(rng)
   local x, z, w, d = rng(0, 6), rng(0, 6), rng(1, 3), rng(1, 3)
   return cube_r(x, 0, z, x + w, rng(1, 2), z + d)
end
local function lcg(seed) local s = seed * 7919 + 1; return function(a, b) s = (s * 16807) % 2147483647; return a + s % (b - a + 1) end end   -- (exact in doubles)
local function run_support(src, config, seed, steps)
   reset(config)
   fresh_baked()
   local B = load_file(src, 'building')
   local b = new_building(B)
   local rng, out, ok_all = lcg(seed), {}, true
   for _ = 1, steps do
      local bid = rng(1, 6)
      if rng(1, 4) == 1 then
         b:_remove_as_support(bid)
      else
         local data = { get_bid = function() return bid end }
         b:_set_as_support(data, rand_region(rng))
      end
      local union = newR()
      for _, r in pairs(b._sv._supported_regions) do union:add_region(r) end
      ok_all = ok_all and union:key() == b._sv.support_region:get():key()
      out[#out + 1] = b._sv.support_region:get():key()
   end
   return out, b._sv.support_region.adds, ok_all
end
do
   local total_s, total_p = 0, 0
   for seed = 1, 12 do
      local s, sa, sok = run_support(STOCK.building, {}, seed, 60)
      local p, pa, pok = run_support(PATCHED.building, {}, seed, 60)
      local o, oa, ook = run_support(PATCHED.building, { ['mods.stonehearth.stonehearth_expanded_support_union_add'] = '0' }, seed, 60)
      expect(sok and pok and ook, 'B: support union = union of the saved regions after every step (seed ' .. seed .. ')')
      expect(table.concat(s, '|') == table.concat(p, '|'), 'B: stock and patched support unions equal (seed ' .. seed .. ')')
      expect(oa == sa and table.concat(o, '|') == table.concat(s, '|'), 'C: switch "0": stock\'s adds (seed ' .. seed .. ': ' .. oa .. ' / ' .. sa .. ')')
      total_s, total_p = total_s + sa, total_p + pa
   end
   expect(total_p < total_s, 'B: fewer region adds (' .. total_p .. ' vs stock ' .. total_s .. ')')
   -- a template placement: M new structures in a row, stock 1 + 2 + ... + M adds, patched M
   for _, v in ipairs({ { STOCK.building, 55 }, { PATCHED.building, 10 } }) do
      reset(); fresh_baked()
      local b = new_building(load_file(v[1], 'building'))
      for bid = 1, 10 do b:_set_as_support({ get_bid = function() return bid end }, cube_r(bid, 0, 0, bid + 1, 1, 1)) end
      expect(b._sv.support_region.adds == v[2] and b._sv.support_region:get():get_area() == 10, 'B: 10 new structures: ' .. v[2] .. ' adds (' .. b._sv.support_region.adds .. ')')
   end
   expect(has('support_union_add: '), 'B: support_union_add ran line')
end
mutant('support_union_add: incremental add on a replaced bid', function()
   local src = mutate(PATCHED.building, 'self._sv._supported_regions[data:get_bid()] == nil and not world_shape:empty()', 'not world_shape:empty()')
   for seed = 1, 6 do local _, _, ok = run_support(src, {}, seed, 60); expect(ok, 'F') end
end)

print("## undo")
-- B/C: building_undo_cap. Ops record into a world list; StartOp is the file's own.
local OPC = setmetatable({}, { __call = function(_, uri, data, e)
   local op = { _name = 'op', id = data.id }
   function op:apply() W.state[#W.state + 1] = '+' .. self.id end
   function op:undo() W.state[#W.state + 1] = '-' .. self.id; return nil end
   return op
end })
local UNDO_STUBS = { ['components.building2.new_structure_op'] = OPC }
local function edit(b, n, id0)
   b:begin_undo_transaction()
   local added = {}
   for i = 1, n do added[i] = { id = id0 + i, get_uri = function() return 'u' end } end
   b:commit_transaction({}, added, {})
   b:end_undo_transaction()
end
local function done_steps(b)
   local n = 0
   for i = 1, math.min(b._sv._current_op, #b._sv._op_stack) do if b._sv._op_stack[i]._name == 'start' then n = n + 1 end end
   return n
end
local function consistent(b)
   local st, cur = b._sv._op_stack, b._sv._current_op
   if #st == 0 then return cur == 0 end
   return st[1]._name == 'start' and cur >= 0 and cur <= #st and (st[cur + 1] == nil or st[cur + 1]._name == 'start')
end
local function sig(b, from)                              -- the stack as names and ids, from an index on
   local t = {}
   for i = from or 1, #b._sv._op_stack do local op = b._sv._op_stack[i]; t[#t + 1] = op._name .. (op.id or '') end
   return table.concat(t, ' ')
end
-- one random session on stock and patched together; it ends early when an undo goes past the oldest kept step (stock
-- could still go on there) or when a check fails (a broken stack could make stock's clear_undone loop forever)
local function undo_session(psrc, seed, steps, config, keep)
   keep = keep or 50
   reset(config); fresh_baked()
   local SB, PB = load_file(STOCK.building, 'building', UNDO_STUBS), load_file(psrc, 'building', UNDO_STUBS)
   local sb, pb = new_building(SB), new_building(PB)
   local rng = lcg(seed)
   local sstate, pstate = {}, {}
   local function on(b, st, f, ...) W.state = st; return f(b, ...) end
   local id = 0
   for _ = 1, steps do
      local r = rng(1, 10)
      if r <= 6 then
         local n = rng(0, 3)
         on(sb, sstate, edit, n, id); on(pb, pstate, edit, n, id); id = id + 10
      elseif r <= 9 then
         local before = pb._sv._current_op
         local okp = pcall(on, pb, pstate, pb.undo)
         if not expect(okp, 'B: undo never throws (seed ' .. seed .. ')') then return false end
         if before == 0 then
            return expect(pb._sv._current_op == 0 and #pstate == #sstate, 'B: an undo past the oldest kept step does nothing (seed ' .. seed .. ')')
         end
         on(sb, sstate, sb.undo)
      else
         on(sb, sstate, sb.redo); on(pb, pstate, pb.redo)
      end
      local ok = expect(table.concat(sstate, ',') == table.concat(pstate, ','), 'B: undo cap: the same world after every step (seed ' .. seed .. ')')
         and expect(consistent(pb), 'B: undo cap: the stack starts with a step and _current_op ends one (seed ' .. seed .. ')')
         and expect(done_steps(pb) <= keep, 'B: undo cap: never more than ' .. keep .. ' done steps (seed ' .. seed .. ')')
         and expect(sig(pb) == sig(sb, #sb._sv._op_stack - #pb._sv._op_stack + 1), 'B: undo cap: the kept stack is the newest end of stock\'s (seed ' .. seed .. ')')
         and expect(#sb._sv._op_stack - sb._sv._current_op == #pb._sv._op_stack - pb._sv._current_op, 'B: undo cap: the same redo ops (seed ' .. seed .. ')')
      if not ok then return false end
   end
   return true
end
do
   -- the cap itself: 60 edits, then 50 undos work, the 51st stops
   reset(); fresh_baked()
   local S, P = load_file(STOCK.building, 'building', UNDO_STUBS), load_file(PATCHED.building, 'building', UNDO_STUBS)
   local sb, pb = new_building(S), new_building(P)
   W.state = {}
   for i = 1, 60 do edit(sb, 2, i * 10); edit(pb, 2, i * 10) end
   expect(done_steps(sb) == 60 and done_steps(pb) == 50 and #pb._sv._op_stack == 150 and pb._sv._current_op == 150,
          'B: 60 edits: stock keeps 60 steps, patched the newest 50 (150 ops)')
   expect(has('building_undo_cap: '), 'B: building_undo_cap ran line')
   local sst, pst = {}, {}
   for _ = 1, 50 do W.state = sst; sb:undo(); W.state = pst; pb:undo() end
   expect(table.concat(sst, ',') == table.concat(pst, ',') and pb._sv._current_op == 0, 'B: 50 undos: the same undone ops, then at the start')
   W.state = pst
   local ok = pcall(pb.undo, pb)
   expect(ok and pb._sv._current_op == 0 and #pst == 100, 'B: the 51st undo stops cleanly')
   for _ = 1, 50 do W.state = sst; sb:redo(); W.state = pst; pb:redo() end
   expect(table.concat(sst, ',') == table.concat(pst, ',') and pb._sv._current_op == 150, 'B: 50 redos: the same')
   -- random sessions
   for seed = 1, 30 do undo_session(PATCHED.building, seed, 400) end
   -- the user's Building Expansion unlock / merge: a fresh history (_op_stack = {}, _current_op = 0), then capped alike
   reset(); fresh_baked()
   pb = new_building(load_file(PATCHED.building, 'building', UNDO_STUBS))
   W.state = {}
   W.state = {}
   for i = 1, 70 do edit(pb, 1, i * 10) end
   pb._sv._op_stack = {}; pb._sv._current_op = 0
   for i = 1, 55 do edit(pb, 1, 1000 + i * 10) end
   expect(done_steps(pb) == 50 and pb._sv._current_op == 100 and consistent(pb), 'B: after a history reset (Building Expansion unlock) new edits are capped alike')
   -- C: switch off: stock's stack
   reset({ ['mods.stonehearth.stonehearth_expanded_building_undo_cap'] = false }); fresh_baked()
   pb = new_building(load_file(PATCHED.building, 'building', UNDO_STUBS))
   W.state = {}
   for i = 1, 70 do edit(pb, 1, i * 10) end
   expect(done_steps(pb) == 70 and #pb._sv._op_stack == 140, 'C: switch off: all 70 steps kept, as stock')
end
print("## load trim")
-- the load trim: a save made by stock (no cap: an old save, or one made with the switch off), loaded by stock and by
-- the patched file
local function saved(S, as, done, undone, level_ops)
   local b = new_building(S)
   W.state = {}
   local id = 0
   for _ = 1, done + undone do edit(b, 2, id); id = id + 10 end
   for _ = 1, undone do b:undo() end
   if level_ops then
      b._sv.version = nil
      table.insert(b._sv._op_stack, 3, { __classname = 'stonehearth:NewStructureOp', _name = 'op', id = 'L', _data = { __classname = 'stonehearth:LevelData' }, undo = function() end, apply = function() end })
      b._sv._current_op = b._sv._current_op + 1
   end
   return setmetatable(b, as)
end
local function load_trim(psrc, config, keep)              -- keep = nil: no cap expected (switch off)
   local results = {}
   for _, case in ipairs({ { 80, 0 }, { 70, 15 }, { 30, 40 }, { 50, 5 }, { 51, 3 }, { 0, 0 }, { 0, 4 }, { 60, 0, true }, { 55, 6, true } }) do
      reset(config); fresh_baked()
      local S, P = load_file(STOCK.building, 'building', UNDO_STUBS), load_file(psrc, 'building', UNDO_STUBS)
      local sb, pb = saved(S, S, case[1], case[2], case[3]), saved(S, P, case[1], case[2], case[3])
      local redo_before = {}
      for i = pb._sv._current_op + 1, #pb._sv._op_stack do redo_before[#redo_before + 1] = pb._sv._op_stack[i] end
      sb:restore(); pb:restore()
      local tag = string.format('B load (%d done, %d undone%s%s)', case[1], case[2], case[3] and ', old version' or '', keep and '' or ', switch off')
      local want = math.min(case[1], keep or math.huge)
      expect(done_steps(pb) == want and consistent(pb) and pb._sv.version == sb._sv.version, tag .. ': ' .. want .. ' done steps kept (' .. done_steps(pb) .. ')')
      expect(sig(pb) == sig(sb, #sb._sv._op_stack - #pb._sv._op_stack + 1), tag .. ': the newest end of stock\'s loaded stack')
      local same_redo = #pb._sv._op_stack - pb._sv._current_op == #redo_before
      for i, op in ipairs(redo_before) do same_redo = same_redo and pb._sv._op_stack[pb._sv._current_op + i] == op end
      expect(same_redo, tag .. ': every redo op kept, in order')
      local sst, pst = {}, {}
      for _ = 1, case[2] do W.state = sst; sb:redo(); W.state = pst; pb:redo() end
      for _ = 1, want + case[2] do W.state = sst; sb:undo(); W.state = pst; pb:undo() end
      expect(#pst > 0 or want + case[2] == 0, tag .. ': the steps did something')
      expect(table.concat(sst, ',') == table.concat(pst, ','), tag .. ': redo and undo of the kept steps as stock')
      W.state = pst
      local n = #pst
      expect(pcall(pb.undo, pb) and pb._sv._current_op == 0 and #pst == n, tag .. ': an undo past them does nothing')
      results[#results + 1] = #pb._sv._op_stack
   end
   return results
end
load_trim(PATCHED.building, {}, 50)
reset(); fresh_baked()
do
   local P = load_file(PATCHED.building, 'building', UNDO_STUBS)
   local pb = saved(load_file(STOCK.building, 'building', UNDO_STUBS), P, 80, 0)
   pb:restore()
   expect(has('building_undo_cap: a loaded building kept'), 'B: building_undo_cap ran line (load)')
   local before = #W.log
   pb = saved(load_file(STOCK.building, 'building', UNDO_STUBS), P, 20, 3)
   pb:restore()
   expect(#W.log == before and #pb._sv._op_stack == 69, 'B: a loaded building within the cap is left as it is, no line')
end
do
   local off = load_trim(PATCHED.building, { ['mods.stonehearth.stonehearth_expanded_building_undo_cap'] = 'off' }, nil)
   expect(off[1] == 240, 'C: switch "off": a loaded 80-step history stays whole (' .. tostring(off[1]) .. ' ops)')
   for seed = 1, 4 do undo_session(PATCHED.building, seed, 300, { ['mods.stonehearth.stonehearth_expanded_building_undo_cap'] = 'off' }, math.huge) end
end
mutant('building_undo_cap: keep 49', function()
   local src = mutate(PATCHED.building, 'local stonehearth_expanded_undo_steps = 50', 'local stonehearth_expanded_undo_steps = 49')
   load_trim(src, {}, 50)
end)
mutant('building_undo_cap: keep 51', function()
   local src = mutate(PATCHED.building, 'local stonehearth_expanded_undo_steps = 50', 'local stonehearth_expanded_undo_steps = 51')
   load_trim(src, {}, 50)
end)
mutant('building_undo_cap: trim the newest end', function()
   local src = mutate(PATCHED.building, 'local first = starts[#starts - keep + 1] local kept = {} for i = first, #stack do kept[#kept + 1] = stack[i] end',
                      'local first = starts[#starts - keep + 1] local kept = {} for i = 1, #stack - first + 1 do kept[#kept + 1] = stack[i] end')
   for seed = 1, 5 do undo_session(src, seed, 400) end
end)
mutant('building_undo_cap: _current_op not lowered', function()
   local src = mutate(PATCHED.building, 'sv._current_op = cur - (first - 1)', 'sv._current_op = cur')
   for seed = 1, 5 do undo_session(src, seed, 400) end
end)
mutant('building_undo_cap: redo ops dropped at load', function()
   local src = mutate(PATCHED.building, 'for i = first, #stack do kept[#kept + 1] = stack[i] end', 'for i = first, cur do kept[#kept + 1] = stack[i] end')
   load_trim(src, {}, 50)
end)
mutant('building_undo_cap: no trim at load', function()
   local src = mutate(PATCHED.building, "stonehearth_expanded_baked.on('building_undo_cap') and stonehearth_expanded_trim_undo(self._sv, stonehearth_expanded_undo_steps) > 0 then stonehearth_expanded_baked.ran('building_undo_cap', 'a loaded", "false and stonehearth_expanded_trim_undo(self._sv, stonehearth_expanded_undo_steps) > 0 then stonehearth_expanded_baked.ran('building_undo_cap', 'a loaded")
   load_trim(src, {}, 50)
end)
mutant('building_undo_cap: no trim after an edit', function()
   local src = mutate(PATCHED.building, "stonehearth_expanded_baked.on('building_undo_cap') and stonehearth_expanded_trim_undo(self._sv, stonehearth_expanded_undo_steps) > 0 then stonehearth_expanded_baked.ran('building_undo_cap', 'a building edit", "false and stonehearth_expanded_trim_undo(self._sv, stonehearth_expanded_undo_steps) > 0 then stonehearth_expanded_baked.ran('building_undo_cap', 'a building edit")
   for seed = 1, 3 do undo_session(src, seed, 400) end
end)

print("## sr")
-- ===== scaffolding_region.lua: scaffolding_chunk_gone ====================================================================
local function check_sr(src, is_patched, tag)
   for _, case in ipairs({ 'valid', 'gone', 'invalid', 'not loading' }) do
      reset(); fresh_baked()
      local SR = load_file(src, 'sr', { ['stonehearth.lib.build_util'] = {} })
      local chunk = ent({ comps = { ['stonehearth:build2:chunk'] = { kind = 'chunk' } } })
      local me = ent({ comps = { destination = {}, ['stonehearth:build2:chunk'] = {} } })
      local o = setmetatable({ _entity = me, _sv = {} }, SR)
      local calls = {}
      o._on_chunk_dst_updated = function() calls[#calls + 1] = 'chunk' end
      o._on_scaffolding_chunk_dst_updated = function() calls[#calls + 1] = 'scaffolding' end
      if case == 'valid' or case == 'not loading' then o._sv._building_chunk_entity = chunk
      elseif case == 'invalid' then chunk.valid = false; o._sv._building_chunk_entity = chunk end
      local l0 = W.listens
      local ok = pcall(o.activate, o, case ~= 'not loading')
      local seen = table.concat(calls, ',') .. ' listens ' .. (W.listens - l0)
      if case == 'valid' then
         expect(ok and seen == 'chunk,scaffolding listens 2' and o._building_chunk_c and o._building_chunk_c.kind == 'chunk', tag .. ': a loaded region with its chunk: listeners and updates (' .. seen .. ')')
      elseif case == 'not loading' then
         expect(ok and seen == ' listens 0', tag .. ': not loading: nothing')
      elseif is_patched then
         expect(ok and seen == ' listens 0' and has('scaffolding_chunk_gone: '), tag .. ': chunk ' .. case .. ': no error, no listeners, ran line')
      else
         expect(not ok, tag .. ': stock stops on a ' .. case .. ' chunk')
      end
   end
end
check_sr(STOCK.sr, false, 'B stock region')
check_sr(PATCHED.sr, true, 'B patched region')
mutant('scaffolding_chunk_gone: no validity test', function()
   check_sr(mutate(PATCHED.sr, 'if not (self._sv._building_chunk_entity and self._sv._building_chunk_entity:is_valid()) then', 'if not self._sv._building_chunk_entity then'), true, 'F')
end)

-- ===== scaffolding.lua: scaffolding_maps_restore =========================================================================
local function check_sc(src, is_patched, tag)
   for _, case in ipairs({ 'server', 'server with maps', 'client' }) do
      reset(); fresh_baked()
      radiant.is_server = case ~= 'client'
      local SC = load_file(src, 'sc', {})
      local maps = case == 'server with maps' and { newmap(), newmap() } or {}
      local o = setmetatable({ _entity = ent(), _listeners = {}, _sv = { _ladders = maps[1], _ladder_mask = maps[2],
            _incomplete_chunks = {}, _scaffolding_chunks = {}, normal = P3() } }, SC)
      o:restore()
      local ok1 = pcall(o._clear_ladders, o)
      local ok2 = pcall(o.destroy, o)
      if case == 'client' then
         expect(o._sv._ladders == nil and o._sv._ladder_mask == nil and ok2, tag .. ': client: no maps made (no _radiant.sim there)')
      elseif case == 'server with maps' then
         expect(ok1 and ok2 and o._sv._ladders == maps[1] and o._sv._ladder_mask == maps[2], tag .. ': saved maps kept as they are')
      elseif is_patched then
         expect(ok1 and ok2 and o._sv._ladders and o._sv._ladder_mask and has('scaffolding_maps_restore: '), tag .. ': loaded without maps: empty maps, destroy works, ran line')
      else
         expect(not ok1 and not ok2, tag .. ': stock throws in destroy / _clear_ladders')
      end
   end
   radiant.is_server = true
end
check_sc(STOCK.sc, false, 'B stock scaffolding')
check_sc(PATCHED.sc, true, 'B patched scaffolding')
mutant('scaffolding_maps_restore: also on the client', function()
   check_sc(mutate(PATCHED.sc, 'if radiant.is_server and not (', 'if not ('), true, 'F')
end)
mutant('scaffolding_maps_restore: only the ladders map', function()
   check_sc(mutate(PATCHED.sc, 'self._sv._ladder_mask = self._sv._ladder_mask or _radiant.sim.alloc_point2_map()', ''), true, 'F')
end)

print("## bp")
-- ===== blueprint.lua: blueprint_region_once ==============================================================================
local BS = setmetatable({}, { __call = function(_, bid, r0, region, vis, opts) return { bid = bid, region = region, vis = vis, opts = opts } end })
local BF = setmetatable({}, { __call = function(_, bid, uri, q, placement) return { bid = bid, uri = uri, q = q, placement = placement } end })
local BP_STUBS = {
   ['components.building2.blueprints.blueprint_fixture'] = BF, ['components.building2.blueprints.blueprint_structure'] = BS,
   ['lib.building.fixture_data'] = { URI = 'fixture' }, ['lib.building.room_data'] = { URI = 'room' },
   ['lib.building.roof_data'] = { URI = 'roof' }, ['lib.building.wall_data'] = { URI = 'wall' },
   ['lib.building.road_data'] = { URI = 'road' }, ['lib.building.blocks_data'] = { URI = 'blocks' },
   ['lib.building.fixture_utils'] = {},
}
local function ser(v, seen)
   local t = type(v)
   if t ~= 'table' then return tostring(v) end
   if getmetatable(v) == Rmt then return 'R[' .. v:key() .. ']' end
   if getmetatable(v) == P3mt then return tostring(v) end
   local keys = {}
   for k in pairs(v) do keys[#keys + 1] = k end
   table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
   local out = {}
   for _, k in ipairs(keys) do if type(v[k]) ~= 'function' then out[#out + 1] = tostring(k) .. '=' .. ser(v[k]) end end
   return '{' .. table.concat(out, ',') .. '}'
end
local function mkdata(uri, bid, empty, extra)
   local d = extra or {}
   function d:get_uri() return uri end
   function d:get_bid() return bid end
   function d:get_world_real_region() W.rr = W.rr + 1; if empty then return newR() end return cube_r(bid, 0, 0, bid + 1, 2, 1) end
   function d:get_world_origin() return P3(bid, 0, 0) end
   function d:get_normal() return P3(0, 0, 1) end
   function d:get_start() return P3(bid, 0, 0) end
   function d:get_end() return P3(bid + 1, 0, 0) end
   function d:get_world_shape() return cube_r(bid, 0, 0, bid + 2, 1, 1) end
   return d
end
local function wall_map(walls)
   return { each = function() local i = 0; return function() i = i + 1; if i == 1 then return 'k', walls end end end }
end
local function wall(id, empty)
   local w = mkdata('wall', id, empty)
   function w:get_wall_id() return id end
   return w
end
local function all_data()
   local K = stonehearth.constants.building.block_kinds
   local list = {
      mkdata('room', 1, false, { get_wall_map = function() return wall_map({ wall(11), wall(12, true) }) end }),
      mkdata('roof', 2, false, { get_wall_map = function() return wall_map({ wall(21) }) end }),
      mkdata('roof', 3, true, { get_wall_map = function() return wall_map({}) end }),
      mkdata('fixture', 4, false, { get_rotation = function() return 90 end, get_owner_bid = function() return 1 end,
             get_owner_sub_bid = function() return 11 end, get_bounds = function() return 'b' end,
             get_direction = function() return P3(1, 0, 0) end, get_fixture_uri = function() return 'f' end, get_quality = function() return 2 end }),
      mkdata('wall', 5), mkdata('road', 6), mkdata('road', 7, true),
   }
   for i, kind in ipairs({ K.BLOCK, K.ROOF, K.TERRAIN, K.WALL_N, K.WALL_E, K.WALL_S, K.WALL_W }) do
      list[#list + 1] = mkdata('blocks', 30 + i, false, { get_kind = function() return kind end })
   end
   list[#list + 1] = mkdata('blocks', 40, true, { get_kind = function() return K.BLOCK end })
   return list
end
local function run_bp(src, config)
   reset(config); fresh_baked()
   W.rr = 0
   local Bp = load_file(src, 'bp', BP_STUBS)
   local out = {}
   for _, d in ipairs(all_data()) do
      local o = setmetatable({ _sv = { data = d } }, Bp)
      local added, fixtures = {}, {}
      o:diff(added, {}, {}, nil, fixtures)
      out[#out + 1] = ser(added) .. ser(fixtures)
   end
   return table.concat(out, '\n'), W.rr
end
do
   local s, sn = run_bp(STOCK.bp, {})
   local p, pn = run_bp(PATCHED.bp, {})
   local o, on_ = run_bp(PATCHED.bp, { ['mods.stonehearth.stonehearth_expanded_blueprint_region_once'] = 0 })
   expect(s == p, 'B: blueprint diff: the same structures, regions, view and structure options')
   expect(pn < sn and pn == 17, 'B: blueprint diff: each region built once (' .. pn .. ' vs stock ' .. sn .. ')')
   expect(o == s and on_ == sn, 'C: switch 0: stock\'s region builds (' .. on_ .. ')')
   run_bp(PATCHED.bp, {})
   expect(has('blueprint_region_once: '), 'B: blueprint_region_once ran line')
end
mutant('blueprint_region_once: a wall gets the structure region', function()
   local src = mutate(PATCHED.bp, 'Region3(), stonehearth_expanded_wall_region or wall:get_world_real_region(), vis_options, {', 'Region3(), stonehearth_expanded_region or wall:get_world_real_region(), vis_options, {')
   expect(run_bp(src, {}) == run_bp(STOCK.bp, {}), 'F')
end)

print("## mn")
-- ===== new_mining_node.lua: dig_node_covered =============================================================================
local CONST = { mining = { purpose = { BUILDING = 'building' } } }
local LANDMARK = { intersect_with_terrain_bounds_and_remove_bedrock = function(r) return r - W.bedrock end }
local function setup_mining()
   W.make_zone = function(region_w)
      local loc = region_w:get_bounds().min
      local z = ent({ location = P3(loc.x, loc.y, loc.z) })
      local mz = { region = region_w:translated(-z.location), enabled = true, selectable = true }
      function mz:get_region() return { get = function() return mz.region end } end
      function mz:set_enabled(e) self.enabled = e end
      function mz:set_selectable(s) self.selectable = s; return self end
      z.comps['stonehearth:mining_zone'] = mz
      W.zones[z:get_id()] = z
      return z
   end
   W.dig_region = function(region)
      W.digs = W.digs + 1
      local r = LANDMARK.intersect_with_terrain_bounds_and_remove_bedrock(region)
      local t = W.terrain:intersect_region(r)
      r = r:intersect_cube(t:get_bounds())
      for _, z in pairs(W.zones) do r:subtract_region(z.comps['stonehearth:mining_zone'].region:translated(z.location)) end
      if r:empty() then return nil end
      W.made = W.made + 1
      return W.make_zone(r)
   end
   W.destroy_zone = function(z, dug)
      if not z.valid then return end
      if dug then W.terrain:subtract_region(z.comps['stonehearth:mining_zone'].region:translated(z.location)) end
      W.zones[z:get_id()] = nil                       -- the town lets go on pre_destroy (town.lua:1052-1065)
      z.valid = false
      EV.trigger(z, 'radiant:entity:destroy', { entity = z, entity_id = z:get_id() })
   end
   W.made = 0
end
local function new_node(src, config)
   reset(config); fresh_baked(); setup_mining()
   local N = load_file(src, 'mn', { constants = CONST, ['lib.landmark.landmark_lib'] = LANDMARK })
   local building = ent({ comps = { ['stonehearth:build2:building'] = { get_building_status = function() return W.status end } } })
   local node = N(building)
   W.completes = 0
   EV.listen(node, 'stonehearth:build2:plan:node_complete', function() W.completes = W.completes + 1 end)
   return node, N
end
local function own_zones(node) local t = {}; for _, z in pairs(node._mining_zones) do t[#t + 1] = z end return t end
local function ground_left(regions) local n = 0; for _, r in ipairs(regions) do n = n + W.terrain:intersect_region(r):get_area() end return n end
-- each scenario returns a short trace string; expected traces for stock and for the fix
local SCEN = {}
SCEN.normal = function(src, cfg)
   local node = new_node(src, cfg)
   local r = cube_r(0, 0, 0, 4, 2, 4)
   W.terrain:add_region(r)
   node:add_terrain_region(r); node:start(); deliver()
   local t = 'made ' .. W.made .. ' done ' .. W.completes
   for _, z in ipairs(own_zones(node)) do W.destroy_zone(z, true) end
   deliver()
   return t .. ' / done ' .. W.completes .. ' left ' .. ground_left({ r })
end
SCEN.ground_gone = function(src, cfg)
   local node = new_node(src, cfg)
   node:add_terrain_region(cube_r(0, 0, 0, 4, 2, 4)); node:start(); deliver()
   return 'made ' .. W.made .. ' done ' .. W.completes
end
SCEN.bedrock_only = function(src, cfg)
   local node = new_node(src, cfg)
   local r = cube_r(0, 0, 0, 4, 2, 4)
   W.terrain:add_region(r); W.bedrock:add_region(r)
   node:add_terrain_region(r); node:start(); deliver()
   return 'made ' .. W.made .. ' done ' .. W.completes
end
local function covered(src, cfg, opts)
   local node = new_node(src, cfg)
   local r = cube_r(0, 0, 0, 4, 2, 4)
   W.terrain:add_region(r)
   local covers = {}
   if opts.two then
      covers[1] = W.make_zone(cube_r(0, 0, 0, 2, 2, 4)); covers[2] = W.make_zone(cube_r(2, 0, 0, 4, 2, 4))
   else
      covers[1] = W.make_zone(r)
   end
   covers[1].comps['stonehearth:mining_zone']:set_enabled(false)  -- a paused designation of the player's
   if opts.paused then W.status = 'PAUSED' end
   node:add_terrain_region(r); node:start(); deliver()
   local t = 'made ' .. W.made .. ' done ' .. W.completes
   if opts.destroy_node then node:destroy() end
   W.destroy_zone(covers[1], opts.dug); deliver()
   t = t .. ' / made ' .. W.made .. ' done ' .. W.completes
   if covers[2] then W.destroy_zone(covers[2], opts.dug); deliver(); t = t .. ' / made ' .. W.made .. ' done ' .. W.completes end
   local mine = own_zones(node)
   if opts.paused and mine[1] then t = t .. ' enabled ' .. tostring(mine[1].comps['stonehearth:mining_zone'].enabled) end
   for _, z in ipairs(mine) do W.destroy_zone(z, true) end
   deliver()
   return t .. ' / done ' .. W.completes .. ' left ' .. ground_left({ r })
end
SCEN.covered_removed = function(src, cfg) return covered(src, cfg, {}) end
SCEN.covered_dug = function(src, cfg) return covered(src, cfg, { dug = true }) end
SCEN.covered_two = function(src, cfg) return covered(src, cfg, { two = true }) end
SCEN.covered_paused = function(src, cfg) return covered(src, cfg, { paused = true }) end
SCEN.covered_node_destroyed = function(src, cfg) return covered(src, cfg, { destroy_node = true }) end
SCEN.partly_covered = function(src, cfg)
   local node = new_node(src, cfg)
   local a, b = cube_r(0, 0, 0, 2, 2, 2), cube_r(5, 0, 5, 7, 2, 7)
   W.terrain:add_region(a); W.terrain:add_region(b)
   local cover = W.make_zone(b)
   node:add_terrain_region(a); node:add_terrain_region(b); node:start(); deliver()
   local t = 'made ' .. W.made .. ' listens ' .. W.listens
   for _, z in ipairs(own_zones(node)) do W.destroy_zone(z, true) end
   deliver()
   W.destroy_zone(cover, false); deliver()
   return t .. ' / done ' .. W.completes .. ' made ' .. W.made
end
local function restored(src, cfg, opts)
   local node = new_node(src, cfg)
   local r = cube_r(0, 0, 0, 4, 2, 4)
   if opts.ground then W.terrain:add_region(r) end
   node:add_terrain_region(r)
   if opts.zones then node:start() end
   W.listeners = { [node] = W.listeners[node], [radiant] = W.listeners[radiant] }   -- as loaded: the old listeners are gone
   node._traces = nil                                -- as loaded: no traces
   W.digs = 0
   node:restore(opts.running)
   local t = 'digs in restore ' .. W.digs
   deliver()
   t = t .. ' / made ' .. W.made .. ' done ' .. W.completes
   for _, z in ipairs(own_zones(node)) do W.destroy_zone(z, true) end
   deliver()
   return t .. ' / done ' .. W.completes
end
SCEN.restored_stuck_no_ground = function(src, cfg) return restored(src, cfg, { running = true }) end
SCEN.restored_stuck_ground = function(src, cfg) return restored(src, cfg, { running = true, ground = true }) end
SCEN.restored_running = function(src, cfg) return restored(src, cfg, { running = true, ground = true, zones = true }) end
SCEN.restored_not_running = function(src, cfg) return restored(src, cfg, { running = false }) end
local MINING_EXPECT = {
   normal = { 'made 1 done 0 / done 1 left 0' },
   ground_gone = { 'made 0 done 0', 'made 0 done 1' },
   bedrock_only = { 'made 0 done 0', 'made 0 done 1' },
   covered_removed = { 'made 0 done 0 / made 0 done 0 / done 0 left 32', 'made 0 done 0 / made 1 done 0 / done 1 left 0' },
   covered_dug = { 'made 0 done 0 / made 0 done 0 / done 0 left 0', 'made 0 done 0 / made 0 done 1 / done 1 left 0' },
   covered_two = { 'made 0 done 0 / made 0 done 0 / made 0 done 0 / done 0 left 32', 'made 0 done 0 / made 0 done 0 / made 1 done 0 / done 1 left 0' },
   covered_paused = { 'made 0 done 0 / made 0 done 0 / done 0 left 32', 'made 0 done 0 / made 1 done 0 enabled false / done 1 left 0' },
   covered_node_destroyed = { 'made 0 done 0 / made 0 done 0 / done 0 left 32' },
   partly_covered = { 'made 1 listens 3 / done 1 made 1' },
   restored_stuck_no_ground = { 'digs in restore 0 / made 0 done 0 / done 0', 'digs in restore 0 / made 0 done 1 / done 1' },
   restored_stuck_ground = { 'digs in restore 0 / made 0 done 0 / done 0', 'digs in restore 0 / made 1 done 0 / done 1' },
   restored_running = { 'digs in restore 0 / made 1 done 0 / done 1' },
   restored_not_running = { 'digs in restore 0 / made 0 done 0 / done 0' },
}
local function check_mining(src, which, tag, cfg)        -- which = 1: stock's traces, 2: the fix's
   for name, want in pairs(MINING_EXPECT) do
      local ok, got = pcall(SCEN[name], src, cfg or {})
      local w = want[which] or want[1]
      expect(ok and got == w, tag .. ': ' .. name .. ': ' .. w .. ' (' .. tostring(got) .. ')')
   end
end
check_mining(STOCK.mn, 1, 'B stock mining')
check_mining(PATCHED.mn, 2, 'B patched mining')
check_mining(PATCHED.mn, 1, 'C switch "false" mining', { ['mods.stonehearth.stonehearth_expanded_dig_node_covered'] = 'false' })
do
   SCEN.ground_gone(PATCHED.mn, {})
   expect(has('dig_node_covered: a building dig step found no ground'), 'B: dig_node_covered ran line (no ground)')
   SCEN.covered_removed(PATCHED.mn, {})
   expect(has('dig_node_covered: a building dig step whose ground lies under'), 'B: dig_node_covered ran line (covered)')
end
mutant('dig_node_covered: no ground test', function()
   check_mining(mutate(PATCHED.mn, 'if not left then stonehearth_expanded_baked.ran(', 'if false then stonehearth_expanded_baked.ran('), 2, 'F')
end)
mutant('dig_node_covered: new zones of a paused building not paused', function()
   check_mining(mutate(PATCHED.mn, 'then self:set_paused(true) end end', 'then end end'), 2, 'F')
end)
mutant('dig_node_covered: dig inside restore', function()
   check_mining(mutate(PATCHED.mn, 'then self:_stonehearth_expanded_defer() end   -- [stonehearth_expanded] dig_node_covered: a running', 'then self:start() end   -- [stonehearth_expanded] dig_node_covered: a running'), 2, 'F')
end)
mutant('dig_node_covered: go on after the first of two covering zones', function()
   check_mining(mutate(PATCHED.mn, "k:find('stonehearth_expanded_wait_', 1, true) == 1 then return end", "k:find('stonehearth_expanded_wait_', 1, true) == 1 then end"), 2, 'F')
end)

print("## E")
-- ===== E: the slots ======================================================================================================
local SLOTS = {
   { 'building', 'fixture_cost_guard', '_on_fixture_changed', 'v1548_errguards.lua', false },
   { 'building', 'remove_blueprint_guard', 'remove_blueprint', 'v1548_errguards.lua', false },
   { 'building', 'support_union_add', '_set_as_support', 'v392_supportunion.lua', true },
   { 'building', 'building_undo_cap', 'restore', nil, true },
   { 'building', 'building_undo_cap', 'end_undo_transaction', nil, true },
   { 'sr', 'scaffolding_chunk_gone', 'activate', 'v1556_errguards2.lua', false },
   { 'sc', 'scaffolding_maps_restore', 'restore', 'v478_fix.lua', false },
   { 'bp', 'blueprint_region_once', 'diff', 'v404_blueprintdiff.lua', true },
   { 'mn', 'dig_node_covered', 'start', 'v978_digcovered.lua', true },
   { 'mn', 'dig_node_covered', 'restore', 'v978_digcovered.lua', true },
}
local STUBS = { building = UNDO_STUBS, sr = {}, sc = {}, bp = BP_STUBS, mn = { constants = CONST, ['lib.landmark.landmark_lib'] = LANDMARK } }
local TWIN_DIR = '@mods/aoc/patches/'                      -- where a twin patch file's chunks come from
for _, s in ipairs(SLOTS) do
   local key, name, field, twin, switch = s[1], s[2], s[3], s[4], s[5]
   local tag = 'E ' .. name .. ' ' .. field
   reset(); fresh_baked(); setup_mining()
   local C = load_file(PATCHED[key], key, STUBS[key])
   local ours = rawget(C, field)
   game_loop()
   expect(has('baked: ' .. name .. ': on (' .. (switch and '' or 'no switch; ') .. field .. ', stonehearth/' .. FILES[key]), tag .. ': "on ... in its slot" at the first game loop')
   local other = assert(loadstring('return function() end', twin and (TWIN_DIR .. twin) or '@mods/other_mod/x.lua'))()
   C[field] = other
   EV.trigger(radiant, 'radiant:required_loaded')
   game_loop()
   if twin then
      expect(rawget(C, field) == ours and has(name .. ': on (') and has('took it back'), tag .. ': the twin\'s function is replaced by ours')
   else
      expect(rawget(C, field) == other and has(name .. ': NOT in its slot'), tag .. ': another function is left, said')
   end
   C[field] = assert(loadstring('return function() end'))()            -- no chunk name: the game's loadstring
   local sandboxed = C[field]
   W.log = {}
   EV.trigger(radiant, 'radiant:required_loaded')
   game_loop()
   expect(rawget(C, field) == sandboxed and has(name .. ': NOT in its slot'), tag .. ': a function without a file name is left')
   if switch then
      reset({ ['mods.stonehearth.stonehearth_expanded_' .. name] = false }); fresh_baked(); setup_mining()
      load_file(PATCHED[key], key, STUBS[key])
      game_loop()
      expect(has('baked: ' .. name .. ': off (mods.stonehearth.stonehearth_expanded_' .. name .. ' = false'), tag .. ': switch off: "off" line')
   end
end

for _, m in ipairs(mutations) do print('mutation ' .. m) end
print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails) os.exit(1) end
print('PASS')

-- Offline test for the other mod's gameplay fixes, server stock half, in stonehearth_expanded_bugfix_server.lua
-- (our notes, branch other-gp-stock), on the real stock 1.1.0.949 files loaded under their real
-- names (so the span checks see stock code), and for the template part on ACE's copy of template_utils.lua too. Each
-- part: switch off = stock's bug, default = fixed; a changed stock file stands the fix down; a stand-in for the other mod's fix of
-- the same bug (our own wrapper, in a chunk named like the other mod's file) in the slot stands ours down; the other mod's global alone
-- (the other mod installs after our file load) does not.
--  A trap_spawn_ground     trapping_grounds_component.lua _get_actual_spawn_location on a model terrain with a tree
--                          crown: stock returns the spot under the crown (the animal is lifted onto it); fixed: the
--                          nearest pulled-back spot on the straight walk that lifts it by less than 2; none: nil; a
--                          flat spot or a 1-block step: stock's spot
--  B shuffle_list_uniform  radiant/lib/util.lua shuffle_list on 3 items over every draw sequence: stock's 27 sequences
--                          give uneven orders; fixed: 6 sequences, each order once; the same number of draws; the
--                          default generator when none is given
--  C scenario_random_order scenario_index.lua _sort_scenarios: stock leaves the 'random' scenarios in selection order;
--                          fixed: every order of them over the index generator's draws, the sorted part unchanged
--  D storm_pick_town       thunderstorm.lua / titanstorm.lua _select_random_player_character with towns of 2 and 3 (and
--                          an NPC population): stock draws 3..5 give A1, A2, B1; fixed B1, B2, B3; one town: stock's picks
--  E stairs_hole_keep      stairs_data.lua + building_data.lua: a hole cut into stairs (add_hole), a copy (set_style),
--                          a turned placement (dangerous_rotate), and the template import StairsData_FromJson (stock and
--                          ACE template_utils.lua): stock drops the hole each time; fixed keeps it
--  E2 stairs_material_change (no other mod twin) stairs_data.lua value_equals through the real commit gate (stock building.lua
--                          Building:commit_transaction + mutate_op.lua): a new material (set_brushes, as
--                          set_stairs_brush_command) on plain and holed stairs: stock drops it, fixed keeps it (also
--                          with the hole, the style and undo); the same material again is no edit; with the other mod's fix
--                          (stand-in) in the slot first or wrapped over ours afterwards, the material is kept too
-- Usage: luarun.exe <lua dll> stock_other_gameplay_test.lua <stock stonehearth dir> <stock radiant dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation = trap_lift | trap_pullback | shuffle_range | scenario_shuffle | storm_skip | stairs_new | stairs_rotate |
--              stairs_template | stairs_material | other_pair  (each must FAIL)
local K, RAD, ACE, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local print = print   -- radiant/lib/util.lua (loaded below) replaces the global print with the game's logger
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILES = {
   { 'trapping', K .. '/components/trapping/trapping_grounds_component.lua', '@stonehearth/components/trapping/trapping_grounds_component.lua', 'stonehearth.components.trapping.trapping_grounds_component' },
   { 'scenario', K .. '/services/server/world_generation/scenario_index.lua', '@stonehearth/services/server/world_generation/scenario_index.lua', 'stonehearth.services.server.world_generation.scenario_index' },
   { 'thunder', K .. '/data/weather/thunderstorm/thunderstorm.lua', '@stonehearth/data/weather/thunderstorm/thunderstorm.lua', 'stonehearth.data.weather.thunderstorm.thunderstorm' },
   { 'titan', K .. '/data/weather/titanstorm/titanstorm.lua', '@stonehearth/data/weather/titanstorm/titanstorm.lua', 'stonehearth.data.weather.titanstorm.titanstorm' },
   { 'building_data', K .. '/lib/building/building_data.lua', '@stonehearth/lib/building/building_data.lua', 'stonehearth.lib.building.building_data' },
   { 'stairs', K .. '/lib/building/stairs_data.lua', '@stonehearth/lib/building/stairs_data.lua', 'stonehearth.lib.building.stairs_data' },
   { 'template', K .. '/lib/building/template_utils.lua', '@stonehearth/lib/building/template_utils.lua', 'stonehearth.lib.building.template_utils' },
}
local SRC = {}
for _, f in ipairs(FILES) do SRC[f[1]] = read(f[2]) end
local UTIL_SRC = read(RAD .. '/lib/util.lua')
local ACE_TEMPLATE_SRC = read(ACE .. '/lib/building/template_utils.lua')
local MOD_SRC = read(MOD_PATH)
local BUILDING_SRC = read(K .. '/components/building2/building.lua')     -- (E2: the commit gate)
local MUTATE_OP_SRC = read(K .. '/components/building2/mutate_op.lua')
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, true), 'mutation is not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   trap_lift = { 'if spot == nil or animal == nil or lift(animal, spot) < TRAP_LIFT then', 'if true then' },
   trap_pullback = { 'if cand and lift(animal, cand) < TRAP_LIFT then', 'if false then' },
   shuffle_range = { 'local j = rng:get_int(1, i)                    -- [stonehearth_expanded]', 'local j = rng:get_int(1, #list)                    -- [stonehearth_expanded]' },
   scenario_shuffle = { 'for k = #places, 2, -1 do', 'for k = 0, 2, -1 do' },
   storm_skip = { '               else\n                  for _, citizen in pop:get_citizens():each() do',
                  '               end\n               do\n                  for _, citizen in pop:get_citizens():each() do' },
   stairs_new = { 'fixtures, masks, masked, supports, supported, adjacent, color_region, invalid_placement,\n            hole_region)',
                  'fixtures, masks, masked, supports, supported, adjacent, color_region, invalid_placement)' },
   stairs_rotate = { 'self.adjacent, new_color_region, self.invalid_placement,\n            new_hole_region)',
                     'self.adjacent, new_color_region, self.invalid_placement)' },
   stairs_template = { '            data.hole_region = hole\n            gp_ran(', '            local _ = hole\n            gp_ran(' },
   stairs_material = { 'if self.stairs_brush ~= other.stairs_brush then', 'if false then' },
   other_pair = { "local other_mod = PAIRS.pair('trap_spawn_ground', TG._get_actual_spawn_location)", 'local other_mod = nil' },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   mutate(m[1], m[2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m) if c then passes = passes + 1 else fails = fails + 1; print('FAIL: ' .. m) end end
local function auto()
   return setmetatable({}, { __index = function(t, k) local v = auto(); rawset(t, k, v); return v end, __call = function() return auto() end })
end
local LOGGER = setmetatable({}, { __index = function() return function(self) return self end end })
local function mixin(into, from) for k, v in pairs(from) do if type(v) == 'function' then into[k] = v end end return into end
local CLASS_MT = { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then o:__init(...) end; return o end }
local function rclass(...)
   local c = {}
   c.__index = c
   for _, b in ipairs({ ... }) do if type(b) == 'table' then mixin(c, b) end end
   return setmetatable(c, CLASS_MT)
end

-- points and regions (as far as these files use them)
local P3, P2 = {}, {}
local Point3, Point2
P3.__index = function(p, k) if k == 'xz' then return Point2(p.x, p.z) end return P3[k] end
P3.__sub = function(a, b) return Point3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3.__add = function(a, b) return Point3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__unm = function(a) return Point3(-a.x, -a.y, -a.z) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__tostring = function(a) return string.format('(%g,%g,%g)', a.x, a.y, a.z) end
function P3.to_closest_int(a) return Point3(math.floor(a.x + 0.5), math.floor(a.y + 0.5), math.floor(a.z + 0.5)) end
Point3 = setmetatable({}, { __call = function(_, x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end })
Point3.zero = Point3(0, 0, 0)
P2.__index = P2
P2.__eq = function(a, b) return a.x == b.x and a.y == b.y end
P2.__sub = function(a, b) return Point2(a.x - b.x, a.y - b.y) end
Point2 = setmetatable({}, { __call = function(_, x, y) return setmetatable({ x = x, y = y }, P2) end })
Point2.zero = Point2(0, 0)
local R3 = {}
R3.__index = R3
local Region3
Region3 = setmetatable({}, { __call = function(_, cube)
   local r = setmetatable({ cubes = {} }, R3)
   if cube then r.cubes[1] = cube end
   return r
end })
function R3:empty() return #self.cubes == 0 end
function R3:equals(o)
   if #self.cubes ~= #o.cubes then return false end
   for i, c in ipairs(self.cubes) do if c ~= o.cubes[i] then return false end end
   return true
end
function R3:duplicate() local r = Region3(); for i, c in ipairs(self.cubes) do r.cubes[i] = c end; return r end
function R3:add_region(o) for _, c in ipairs(o.cubes) do self.cubes[#self.cubes + 1] = c end end
function R3:intersect_region() return self:duplicate() end
function R3:load(json) self.cubes = {}; for i, c in ipairs(json or {}) do self.cubes[i] = c end end
function R3:translated() return self:duplicate() end
function R3:get_bounds() return { get_size = function() return Point3(1, 1, 1) end } end
R3.__sub = function(a) return a:duplicate() end
local function Cube3(a, b) return { min = a, max = b, translated = function(self) return self end } end

local W
local function world(opts)
   opts = opts or {}
   W = { log = {}, config = opts.config or {}, modules = {}, draws = 0 }
   W.rng = { get_int = function(_, a, b)
                W.draws = W.draws + 1
                W.ranges = W.ranges or {}
                W.ranges[#W.ranges + 1] = { a, b }
                if W.next_int then return W.next_int(a, b) end
                return a
             end }
   _G.stonehearth_expanded_bugfix, _G.aoc, _G.stonehearth_ace = nil, nil, nil
   _G.StairsData_FromJson, _G.BuildingData_FromJson = nil, nil
   _G.class = function() return rclass() end
   _G.checkers = {}
   _G.__get_current_module_name = function() return 'stonehearth' end
   _G._radiant = { csg = { Point3 = Point3, Point2 = Point2, Region3 = Region3, Cube3 = Cube3, Color4 = auto(), PolygonBuilder = auto(), Quaternion = auto(), Rect2 = auto() },
                   om = auto(), dm = auto(), sim = auto(),
                   math = { get_default_rng = function() return W.rng end } }
   local listeners = {}
   _G.radiant = {
      class = rclass, mixin = mixin,
      log = { create_logger = function() return LOGGER end,
              write_ = function(cat, _, text) if cat == 'stonehearth_expanded_bugfix' then W.log[#W.log + 1] = text end end,
              write = function() end },
      util = nil,
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.modules[p] end },
      resources = { get_mod_list = function() return { 'stonehearth' } end, load_json = function() return auto() end,
                    load_manifest = function(name) return { info = { namespace = name } } end },
      events = { listen = function(obj, ev, a, b) listeners[#listeners + 1] = { obj = obj, ev = ev, fn = b and function(...) return b(a, ...) end or a }; return { destroy = function() end } end,
                 listen_once = function() return { destroy = function() end } end, trigger = function() end, trigger_async = function() end },
      create_datastore = function() return { mark_changed = function() end } end,
      on_game_loop = function() return { destroy = function() end } end,
      on_game_loop_once = function() end,
      set_realtime_interval = function() return { destroy = function() end } end,
      get_realtime = function() return 0 end,
      gamestate = { now = function() return 0 end },
      size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
      keys = function(t) local r = {} for k in pairs(t) do r[#r + 1] = k end return r end,
      array_append = function(a, b) for _, v in ipairs(b) do a[#a + 1] = v end return a end,
      shallow_copy = function(t) local r = {} for k, v in pairs(t) do r[k] = v end return r end,
      entities = { get_world_grid_location = function(e) return e.loc end, get_entity = function() return nil end },
      terrain = { get_direct_path_end_point = function(from, to) return W.dpe and W.dpe(from, to) or Point3(to.x, 0, to.z) end,
                  get_standable_point = function(_, p) return W.stand and W.stand(p) or p end },
      is_server = true,
   }
   radiant.util = assert(loadstring(opts.util_src or UTIL_SRC, '@radiant/lib/util.lua'))()
   radiant.util.get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end
   radiant.util.get_config = function(_, d) return d end
   radiant.util.format_string = string.format
   W.region_utils = { rotate = function(r, degrees) local o = r:duplicate(); o.rotated = degrees; return o end }
   W.wall_utils = { rotate_point = function(p) return Point2(p.x, p.y) end }
   local REQ = {
      ['lib.building.region_utils'] = W.region_utils, ['stonehearth.lib.building.region_utils'] = W.region_utils,
      ['lib.building.wall_utils'] = W.wall_utils, ['stonehearth.lib.building.wall_utils'] = W.wall_utils,
   }
   _G.require = function(name)
      local m = REQ[name] or W.modules[name] or W.modules['stonehearth.' .. name]
      if m == nil then m = auto() end
      return m
   end
   W.modules['stonehearth.lib.building.wall_utils'] = W.wall_utils
   _G.stonehearth = { constants = auto(), population = { get_all_populations = function() return W.pops or {} end },
                      building = auto(), player = auto() }
   for _, f in ipairs(FILES) do
      local src = opts.src and opts.src[f[1]] or SRC[f[1]]
      if f[1] == 'template' and opts.ace_template then
         W.modules[f[4]] = assert(loadstring(ACE_TEMPLATE_SRC, '@stonehearth_ace/lib/building/template_utils.lua'))()
      else
         W.modules[f[4]] = assert(loadstring(src, f[3]))()
      end
      if f[1] == 'stairs' then
         W.modules[f[4]].compute_collision_shape = function() return Region3(Cube3(Point3(0, 0, 0), Point3(3, 4, 1))) end
      end
   end
   if opts.other_first then opts.other_first() end
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   _G.aoc = opts.other_mod
   for _, l in ipairs(listeners) do if l.obj == radiant and l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function off(name) return { ['mods.stonehearth_expanded_bugfix.' .. name] = false } end
local function mod(key) for _, f in ipairs(FILES) do if f[1] == key then return W.modules[f[4]] end end end
local function ran(name) local GP = stonehearth_expanded_bugfix._other_gameplay; return GP and GP.n[name] or 0 end

-- A. trap_spawn_ground ---------------------------------------------------------------------------------------------------
-- a tree crown over x 9..15 (z any): the standable point there is y 6 (its top); a 1-block step at z >= 20
local function stand(p)
   if p.x >= 9 and p.x <= 15 and p.z < 20 then return Point3(p.x, 6, p.z) end
   if p.z >= 20 then return Point3(p.x, p.y + 1, p.z) end
   return Point3(p.x, p.y, p.z)
end
local function trap_case(cfg, src, crown_from)
   world({ config = cfg, src = src })
   W.stand = function(p)
      if crown_from and p.x >= crown_from and p.z < 20 then return Point3(p.x, 6, p.z) end
      return stand(p)
   end
   local TG = mod('trapping')
   local tg = setmetatable({}, TG)
   local trap = { loc = Point3(0, 0, 0) }
   local animal = {}
   local r = {}
   r.crown = tg:_get_actual_spawn_location(trap, Point3(14, 0, 0), animal)
   r.flat = tg:_get_actual_spawn_location(trap, Point3(5, 0, 12), animal)
   r.step = tg:_get_actual_spawn_location(trap, Point3(3, 0, 25), animal)
   r.n = ran('trap_spawn_ground')
   return r
end
local As, Af = trap_case(off('trap_spawn_ground')), trap_case({})
expect(As.crown and As.crown.x == 14 and stand(As.crown).y - As.crown.y == 6, 'A stock: the spot under the crown comes back (lifted 6 blocks)')
expect(Af.crown and Af.crown.x == 8 and Af.crown.z == 0 and stand(Af.crown).y - Af.crown.y < 2,
       'A fixed: the first pulled-back spot on the straight walk that lifts less than 2: ' .. tostring(Af.crown))
expect(Af.n >= 1 and has('trap_spawn_ground: patched code is running'), 'A fixed: logged')
expect(Af.flat and Af.flat.x == 5 and Af.flat.z == 12 and Af.step and Af.step.z == 25 and As.step and As.step.z == 25,
       'A: a flat spot and a 1-block step are stock\'s spots')
local An = trap_case({}, nil, 4)
expect(An.crown == nil, 'A fixed: every spot on the way lifts the animal: no spot this try (nil)')
expect(has('trap_spawn_ground: applied'), 'A: applied line')
local Ac = trap_case({}, { trapping = '\n' .. SRC.trapping })
expect(has('trap_spawn_ground: NOT applied (TrappingGroundsComponent _get_actual_spawn_location') and Ac.crown and Ac.crown.x == 14,
       'A: a changed trapping_grounds_component.lua stands the fix down (stock behaviour)')

-- B. shuffle_list_uniform -------------------------------------------------------------------------------------------------
-- every draw sequence of the generator: an odometer over the ranges the shuffle asks for
local function all_orders(shuffle, use_default)
   local counts, seqs, draws_per = {}, 0, nil
   local digits = {}
   while true do
      local pos = 0
      local ranges = {}
      W.next_int = function(a, b)
         pos = pos + 1
         ranges[pos] = b - a + 1
         return a + (digits[pos] or 0)
      end
      W.draws = 0
      local list = { 'a', 'b', 'c' }
      if use_default then shuffle(list) else shuffle(list, W.rng) end
      draws_per = draws_per or W.draws
      assert(draws_per == W.draws, 'a different number of draws')
      local key = table.concat(list)
      counts[key] = (counts[key] or 0) + 1
      seqs = seqs + 1
      -- next digits
      local i = pos
      while i >= 1 do
         digits[i] = (digits[i] or 0) + 1
         if digits[i] < ranges[i] then break end
         digits[i] = 0
         i = i - 1
      end
      if i < 1 then break end
   end
   W.next_int = nil
   return counts, seqs, draws_per
end
local function shuffle_case(cfg, src)
   world({ config = cfg, util_src = src })
   local counts, seqs, draws = all_orders(radiant.util.shuffle_list, false)
   local dcounts = all_orders(radiant.util.shuffle_list, true)
   local orders, min, max = 0, math.huge, 0
   for _, c in pairs(counts) do orders = orders + 1; min = math.min(min, c); max = math.max(max, c) end
   local dorders = 0
   for _ in pairs(dcounts) do dorders = dorders + 1 end
   return { orders = orders, min = min, max = max, seqs = seqs, draws = draws, dorders = dorders }
end
local Bs, Bf = shuffle_case(off('shuffle_list_uniform')), shuffle_case({})
expect(Bs.seqs == 27 and Bs.orders == 6 and Bs.min == 4 and Bs.max == 5 and Bs.draws == 3,
       string.format('B stock: 27 draw sequences give the 6 orders 4 or 5 times each (got %d seqs, %d..%d)', Bs.seqs, Bs.min, Bs.max))
expect(Bf.seqs == 6 and Bf.orders == 6 and Bf.min == 1 and Bf.max == 1 and Bf.draws == 3,
       string.format('B fixed: 6 draw sequences, each order once, 3 draws as stock (got %d seqs, %d..%d, %d draws)', Bf.seqs, Bf.min, Bf.max, Bf.draws))
expect(Bf.dorders == 6, 'B fixed: without a generator the default one is used')
expect(has('shuffle_list_uniform: applied'), 'B: applied line')
local Bc = shuffle_case({}, '\n' .. UTIL_SRC)
expect(has('shuffle_list_uniform: NOT applied (radiant.util.shuffle_list is not the stock one') and Bc.seqs == 27,
       'B: a changed util.lua stands the fix down')

-- C. scenario_random_order -----------------------------------------------------------------------------------------------
local function scenario_case(cfg)
   world({ config = cfg })
   local SI = mod('scenario')
   local cats = { big = { priority = 2 }, small = { priority = 1 }, rnd = { priority = 'random' } }
   local function S(name, cat, w) return { name = name, category = cat, size = { width = 2, length = 2 }, weight = w or 1 } end
   local seen, all_same_sorted, draws = {}, true, nil
   local index_rng = { get_int = function(_, a, b) return W.rng:get_int(a, b) end }
   local digits = {}
   local seqs = 0
   while true do
      local pos, ranges = 0, {}
      local stock_default_draws = 0
      W.next_int = function(a, b)
         pos = pos + 1
         ranges[pos] = b - a + 1
         return a + (digits[pos] or 0)
      end
      local si = setmetatable({ _categories = cats, _rng = index_rng }, SI)
      -- stock's ignored radiant.util.shuffle draws from the default generator: those draws go elsewhere here
      _radiant.math.get_default_rng = function() return { get_int = function(_, a) stock_default_draws = stock_default_draws + 1; return a end } end
      local res = si:_sort_scenarios({ S('x', 'rnd'), S('s1', 'big'), S('y', 'rnd'), S('s2', 'small'), S('z', 'rnd') })
      _radiant.math.get_default_rng = function() return W.rng end
      all_same_sorted = all_same_sorted and res[1].name == 's1' and res[2].name == 's2' and #res == 5
      seen[res[3].name .. res[4].name .. res[5].name] = true
      draws = pos
      seqs = seqs + 1
      local i = pos
      while i >= 1 do
         digits[i] = (digits[i] or 0) + 1
         if digits[i] < ranges[i] then break end
         digits[i] = 0
         i = i - 1
      end
      if i < 1 then break end
   end
   W.next_int = nil
   local orders = 0
   for _ in pairs(seen) do orders = orders + 1 end
   return { orders = orders, sorted = all_same_sorted, draws = draws, seqs = seqs, xyz = seen.xyz, n = ran('scenario_random_order') }
end
local Cs, Cf = scenario_case(off('scenario_random_order')), scenario_case({})
expect(Cs.sorted and Cs.orders == 1 and Cs.xyz and Cs.draws == 0, 'C stock: the random scenarios always come in selection order (x, y, z), no draw on the index generator')
expect(Cf.sorted and Cf.orders == 6 and Cf.seqs == 6 and Cf.draws == 2, 'C fixed: all 6 orders over the index generator\'s 2 draws, sorted part unchanged (' .. Cf.orders .. ' orders)')
expect(Cf.n >= 1 and has('scenario_random_order: applied'), 'C: applied, logged')
world({ src = { scenario = '\n' .. SRC.scenario } })
expect(has('scenario_random_order: NOT applied (ScenarioIndex:_sort_scenarios is not the stock one'), 'C: a changed scenario_index.lua stands the fix down')

-- D. storm_pick_town -------------------------------------------------------------------------------------------------------
local function pop(names, npc)
   local list = {}
   for i, n in ipairs(names) do list[i] = { name = n } end
   return { is_npc = function() return npc == true end, get_citizen_count = function() return #list end,
            get_citizens = function() return { each = function() local i = 0; return function() i = i + 1; if list[i] then return i, list[i] end end end } end }
end
local function storm_case(cfg, pops, key)
   world({ config = cfg })
   W.pops = pops
   local cls = mod(key)
   local obj = setmetatable({}, cls)
   local picks = {}
   local total = 0
   for _, p in ipairs(pops) do if not p.is_npc() then total = total + p.get_citizen_count() end end
   for d = 1, math.max(total, 1) do
      W.next_int = function(a) return d end
      W.draws = 0
      local c = obj:_select_random_player_character()
      picks[#picks + 1] = (c and c.name or 'nil') .. (W.draws == 1 and '' or '!')
   end
   W.next_int = nil
   return table.concat(picks, ',')
end
for _, key in ipairs({ 'thunder', 'titan' }) do
   local towns = function() return { pop({ 'A1', 'A2' }), pop({ 'B1', 'B2', 'B3' }), pop({ 'N1', 'N2', 'N3', 'N4' }, true) } end
   local s = storm_case(off('storm_pick_town'), towns(), key)
   local f = storm_case({}, towns(), key)
   expect(s == 'A1,A2,A1,A2,B1', 'D ' .. key .. ' stock: strikes meant for town B land in town A: ' .. s)
   expect(f == 'A1,A2,B1,B2,B3', 'D ' .. key .. ' fixed: each draw picks its own citizen, one draw each: ' .. f)
   local one = function() return { pop({ 'A1', 'A2', 'A3' }), pop({ 'N1' }, true) } end
   expect(storm_case(off('storm_pick_town'), one(), key) == storm_case({}, one(), key), 'D ' .. key .. ': one town: the same picks as stock')
   expect(storm_case({}, { pop({}, false) }, key) == 'nil', 'D ' .. key .. ': no citizens: stock\'s code')
end
expect(has('storm_pick_town: applied'), 'D: applied line')
world({ src = { titan = '\n' .. SRC.titan } })
expect(has('storm_pick_town: NOT applied (_select_random_player_character is not the stock one'), 'D: a changed titanstorm.lua stands the fix down')

-- E. stairs_hole_keep -----------------------------------------------------------------------------------------------------
local function stairs(SD)
   return SD('b1', 7, Point2(0, 0), Point2(3, 1), Point3(10, 0, 10), 4, 1, 'block', SD.EAST, 'brush')
end
local function stairs_case(cfg, ace_template)
   world({ config = cfg, ace_template = ace_template })
   local SD = mod('stairs')
   local s = stairs(SD)
   local r = {}
   local holed = s:add_hole(Cube3(Point3(11, 1, 10), Point3(12, 2, 11)))
   r.hole = not holed.hole_region:empty()
   local styled = holed:set_style('free')
   r.copy = not styled.hole_region:empty() and styled.style == 'free'
   local turned = holed:add_hole(Cube3(Point3(11, 1, 10), Point3(12, 2, 11)))
   turned:dangerous_rotate(Point3(10, 0, 10), 90)
   r.turned = not turned.hole_region:empty() and turned.hole_region.rotated == 90 and turned.facing == SD.SOUTH
   local json = { bid = 1, origin = { x = 0, y = 0, z = 0 }, fixtures = {}, masks = {}, masked = {}, supported = {}, supports = {},
                  adjacent = {}, hole_region = { { min = { x = 1, y = 1, z = 0 }, max = { x = 2, y = 2, z = 1 } } }, color_region = {},
                  p1 = { x = 0, y = 0 }, p2 = { x = 3, y = 1 }, height = 4, stride = 1, style = 'block', facing = { x = 1, y = 0 },
                  stairs_brush = 'brush' }
   local data = StairsData_FromJson(json, 'b1', { [1] = 9 })
   r.template = data and not data.hole_region:empty() and data.bid == 9
   local plain = StairsData_FromJson(setmetatable({ hole_region = {} }, { __index = json }), 'b1', { [1] = 9 })
   r.plain = plain and plain.hole_region:empty()
   r.n = ran('stairs_hole_keep')
   return r
end
local Es, Ef, Ea = stairs_case(off('stairs_hole_keep')), stairs_case({}), stairs_case({}, true)
expect(not Es.hole and not Es.copy and not Es.turned and not Es.template, 'E stock: the hole is dropped by add_hole, every copy, the turn and the template import')
expect(Ef.hole and Ef.copy and Ef.turned, 'E fixed: a hole cut into stairs is kept, also by a copy and a turned placement')
expect(Ef.template and Ef.plain and Ea.template and Ea.plain, 'E fixed: the template import (stock and ACE template_utils.lua) gives the stairs their hole')
expect(Ef.n >= 1 and has('stairs_hole_keep: applied') and has('stairs_hole_keep: template part on'), 'E: applied lines')
world({ src = { stairs = '\n' .. SRC.stairs } })
expect(has('stairs_hole_keep: NOT applied (StairsData _new / dangerous_rotate'), 'E: a changed stairs_data.lua stands the fix down')
expect(has('stairs_material_change: NOT applied (StairsData:value_equals is not the stock one'), 'E2: a changed stairs_data.lua stands the fix down')

-- E2. stairs_material_change ----------------------------------------------------------------------------------------------
-- The server's path of a material picked for placed stairs: set_stairs_brush_command -> mutation_utils.set_stairs_brushes
-- (stairs:set_brushes(brush):deferred_build()) -> the building keeps it only if it is not :equals the old data (stock
-- building.lua Building:commit_transaction, run here on a one-blueprint building with stock mutate_op.lua).
-- The other mod's stand-in (our own wrapper, in a chunk named like the other mod's file): the copy keeps the hole it had or was given.
local V520_STAND_IN = 'local C = ...\nlocal inner = C._new\nC._new = function(self, params)\n'
      .. '   local hole = (params and params.hole_region) or self.hole_region\n'
      .. '   local copy = inner(self, params)\n   if copy and hole then copy.hole_region = hole end\n   return copy\nend\n'
local function v520_stand_in() assert(loadstring(V520_STAND_IN, '@aoc/patches/v520_stairshole.lua'))(mod('stairs')) end
local function material_case(cfg, opts)
   opts = opts or {}
   world({ config = cfg, other_first = opts.other_first })
   if opts.other_after then opts.other_after() end
   local SD = mod('stairs')
   W.modules['components.building2.mutate_op'] = assert(loadstring(MUTATE_OP_SRC, '@stonehearth/components/building2/mutate_op.lua'))()
   local Building = assert(loadstring(BUILDING_SRC, '@stonehearth/components/building2/building.lua'))()
   local bp = { updates = 0, data = stairs(SD):deferred_build() }
   function bp:update_data(d) self.data = d; self.updates = self.updates + 1 end
   stonehearth.building = { get_data = function() return bp.data end, get_blueprint = function() return bp end }
   local b = setmetatable({ _sv = { _op_stack = {} } }, Building)
   local function commit(new) b:commit_transaction({ [7] = new }, {}, {}) end
   local r = {}
   commit(bp.data:set_brushes('stone'):deferred_build())
   r.plain = bp.data.stairs_brush == 'stone'
   local op = b._sv._op_stack[#b._sv._op_stack]
   if op then
      op:undo()
      local undone = bp.data.stairs_brush
      op:apply()
      r.undo = undone == 'brush' and bp.data.stairs_brush == 'stone'
   end
   commit(bp.data:add_hole(Cube3(Point3(11, 1, 10), Point3(12, 2, 11))):deferred_build())
   r.hole = not bp.data.hole_region:empty()
   commit(bp.data:set_brushes('clay'):deferred_build())
   r.holed = bp.data.stairs_brush == 'clay'
   commit(bp.data:set_style('free'):deferred_build())
   r.style = bp.data.style == 'free'
   r.kept = bp.data.stairs_brush == 'clay' and (not bp.data.hole_region:empty()) == r.hole   -- (the hole as before the style)
   local before = bp.updates
   commit(bp.data:set_brushes('clay'):deferred_build())
   r.same = bp.updates == before
   r.n = ran('stairs_material_change')
   return r
end
local Ms, Mf = material_case(off('stairs_material_change')), material_case({})
local Mh = material_case(off('stairs_hole_keep'))
expect(not Ms.plain and Ms.hole and not Ms.holed and Ms.style and Ms.same, 'E2 stock: the new material is dropped (plain and holed stairs); the hole and the style change are kept')
expect(Mf.plain and Mf.undo and Mf.hole and Mf.holed and Mf.style and Mf.kept, 'E2 fixed: the new material is kept, plain and holed, through the style change; undo puts the old one back')
expect(Mf.same, 'E2 fixed: the same material again is no edit')
expect(Mf.n >= 1 and has('stairs_material_change: on') and has('stairs_material_change: applied'), 'E2: applied lines')
expect(Mh.plain and not Mh.hole and Mh.holed and Mh.style, 'E2: with stairs_hole_keep off the material is kept (the hole is not)')

-- The other mod: its fix of the bug already in the slot (the other mod first): ours stands down; the other mod's global alone: ours applies
local function twin_stand_in(file, module_key, method)
   return function()
      local src = 'local C, m = ...\nlocal inner = C[m]\nC[m] = function(...) return inner(...) end\n'
      assert(loadstring(src, '@aoc/patches/' .. file))(W.modules[module_key], method)
   end
end
local OTHER_CASES = {
   { 'trap_spawn_ground', 'v1519_trapspawn.lua', 'stonehearth.components.trapping.trapping_grounds_component', '_get_actual_spawn_location' },
   { 'scenario_random_order', 'v582_scenarioshuffle.lua', 'stonehearth.services.server.world_generation.scenario_index', '_sort_scenarios' },
   { 'storm_pick_town', 'v611_stormpick.lua', 'stonehearth.data.weather.titanstorm.titanstorm', '_select_random_player_character' },
   { 'stairs_hole_keep', 'v520_stairshole.lua', 'stonehearth.lib.building.stairs_data', '_new' },
}
for _, c in ipairs(OTHER_CASES) do
   world({ other_first = twin_stand_in(c[2], c[3], c[4]) })
   expect(has(c[1] .. ': NOT applied (another mod\'s fix of this bug holds'), c[1] .. ': the other mod\'s twin in the slot: ours stands down (one fix)')
end
world({ other_first = function()
   local src = 'local U = ...\nlocal inner = U.shuffle_list\nU.shuffle_list = function(...) return inner(...) end\n'
   assert(loadstring(src, '@aoc/patches/v581_shuffle.lua'))(radiant.util)
end })
expect(has('shuffle_list_uniform: NOT applied (another mod\'s fix of this bug holds'), 'shuffle_list_uniform: the other mod\'s fix in the slot: ours stands down')
world({ other_mod = {} })
expect(has('trap_spawn_ground: applied') and has('shuffle_list_uniform: applied') and has('scenario_random_order: applied')
       and has('storm_pick_town: applied') and has('stairs_hole_keep: applied') and has('stairs_material_change: applied'),
       'the other mod installed (global only): ours applies')
-- E2 with the other mod's fix (no twin of stairs_material_change): in the slot first (our stairs_hole_keep stands down for it), or
-- wrapped over ours afterwards: the material and the hole are kept either way
local Ma1 = material_case({}, { other_first = v520_stand_in })
expect(has('stairs_hole_keep: NOT applied (another mod\'s fix of this bug holds') and has('stairs_material_change: applied'),
       'E2 + the other mod\'s fix first: our hole fix stands down, the material fix applies')
expect(Ma1.plain and Ma1.undo and Ma1.hole and Ma1.holed and Ma1.style and Ma1.kept and Ma1.same, 'E2 + the other mod\'s fix first: material and hole kept')
local Ma2 = material_case({}, { other_after = v520_stand_in })
expect(has('stairs_hole_keep: applied') and has('stairs_material_change: applied'), 'E2 + the other mod\'s fix after ours: both of ours applied')
expect(Ma2.plain and Ma2.undo and Ma2.hole and Ma2.holed and Ma2.style and Ma2.kept and Ma2.same, 'E2 + the other mod\'s fix after ours: material and hole kept')

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAILED') os.exit(1) else print('PASS') end

-- Offline test for stonehearth_expanded_ace building_cost_cache (PATCH 6, switch mods.stonehearth.stonehearth_expanded_building_cost_cache).
-- Loads the real ACE 0.9.6.21b monkey_patches/ace_building.lua (workshop 1577375188), mixes it into a fake stock Building
-- (stock _calculate_remaining_resource_cost reproduced from building.lua:267-281), then:
--  A. switch 0 / unset: not applied, functions untouched
--  B. switch 1, random sequences (register / unregister / bank / spend / structure progress -> recalculation / new
--     resource_cost table as get_costs / new registered table as activate / queries with no entity, an entity without
--     and with its own registration): every query returns exactly ACE's
--     result: the same object when nothing is needed, else the same keys and values (==, bit-identical floats; costs
--     include fractions) in the same pairs() order; the cache is actually reused (builds << calls)
--  C. switch 2 (verify): same sequences, 0 mismatches logged; a deliberate stale cache (registered table written
--     behind the wrappers' back) is caught and logged, and ACE's result is what the caller gets; v2 (no per-call cost
--     check): an unknown in-place write to resource_cost (no installed mod does this) is caught by verify mode too
--  D. an ace_building.lua whose function spans moved: not applied
--  E. timing (informational): ACE vs cached per call with 12 materials x 60 registrations
-- Usage: luarun.exe <lua dll> building_cost_cache_test.lua <ACE ace_building.lua> <stonehearth_expanded_ace_server.lua> [seeds] [steps]
local ACE_PATH, MOD_PATH = arg[1], arg[2]
local SEEDS, STEPS = tonumber(arg[3] or '200'), tonumber(arg[4] or '3000')
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACE_SRC, MOD_SRC = read(ACE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local ACE_NAME = '@stonehearth_ace/monkey_patches/ace_building.lua'

local function make_rng(seed)
   local s = seed % 2147483647; if s <= 0 then s = s + 2147483646 end
   return function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
end

local W
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local any = setmetatable({}, { __index = function() return function() return {} end end })

local function world(mode, ace_src)
   W = { log = {}, listen = {} }
   _G.stonehearth_expanded_ace = nil
   _G.class = class
   _G._radiant = { csg = { Point3 = setmetatable({}, { __call = function() return {} end }), Region3 = {}, Cube3 = {}, Color4 = {} },
                   math = { get_default_rng = function() return {} end } }
   _G.stonehearth = { constants = { building = { plan_job_status = {}, building_status = {} } } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d)
                  if k == 'mods.stonehearth.stonehearth_expanded_building_cost_cache' and mode ~= nil then return mode end
                  -- PATCH 36 building_leftovers (on by default since 2026-11-22) wraps Building:_on_plan_complete; off
                  -- here so the "untouched" checks see PATCH 6 alone (building_leftovers_test covers the two together)
                  if k == 'mods.stonehearth.stonehearth_expanded_building_leftovers' then return 0 end
                  -- PATCH 195 material_release_costs_changed (other0992-fixes, on by default) wraps unregister_material_to_be_banked
                  -- (it accepts PATCH 6's wrapper); off here for the same reason (ace_other0992_fixes_test covers the two together)
                  if k == 'mods.stonehearth.stonehearth_expanded_material_release_costs_changed' then return 0 end
                  return d
               end,
               is_number = function(v) return type(v) == 'number' end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function() end, trigger = function() end },
      entities = { get_item_quality = function(item) return item.quality or 1 end },
      set_realtime_timer = function() return { destroy = function() end } end,
   }
   -- fake stock Building: building.lua:267-281 _calculate_remaining_resource_cost; the rest unused here
   local B = {}
   function B:_calculate_remaining_resource_cost()
      local remaining_cost = {}
      for bid, costs in pairs(self._sv._remaining_resource_costs) do
         for mat, count in pairs(costs) do
            local total = remaining_cost[mat]
            if not total then
               total = 0
               remaining_cost[mat] = 0
            end
            remaining_cost[mat] = total + count
         end
      end
      self._sv.resource_cost = remaining_cost
      self.__saved_variables:mark_changed()
   end
   local real_require = require
   _G.require = function(p)
      if p == 'stonehearth.components.building2.building' then return B end
      return any
   end
   local Ace = assert(loadstring(ace_src or ACE_SRC, ACE_NAME))()
   _G.require = real_require
   for k, v in pairs(Ace) do                                        -- radiant.mixin: functions copied into the class
      if type(v) == 'function' then B[k] = v end
   end
   W.B, W.ace_get = B, B.get_remaining_resource_cost
   W.orig = {}
   for k, v in pairs(B) do W.orig[k] = v end
   radiant.mods = { require = function(p)
      if p == 'stonehearth.components.building2.building' then return B end
      return nil
   end, load_script = function() error('not stubbed') end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local function entity(id) return { get_id = function() return id end } end
local function item(stacks, q)
   return { quality = q, get_component = function(_, c) if c == 'stonehearth:stacks' and stacks then return { get_stacks = function() return stacks end } end end }
end
local function building()
   local b = setmetatable({ _sv = { resource_cost = {}, _banked_resources = {}, _remaining_resource_costs = {} },
                            _entity = { id = 'bldg' }, __saved_variables = { mark_changed = function() end },
                            _registered_materials_to_be_banked = {}, _registered_materials_by_entity = {} }, { __index = W.B })
   return b
end
local MATS = { 'wood', 'stone', 'clay', 'iron', 'glass', 'wool', 'gold', 'cloth' }
local function pairs_list(t)
   local l = {}
   for k, v in pairs(t) do l[#l + 1] = k; l[#l + 1] = v end
   return l
end
local function same(want, got, b)
   if want == b._sv.resource_cost or got == b._sv.resource_cost then return want == got end
   local a, c = pairs_list(want), pairs_list(got)
   if #a ~= #c then return false end
   for i = 1, #a do if a[i] ~= c[i] then return false end end     -- same keys, values and order
   return true
end

-- one random sequence on one building; query() compares (B) or just calls (C)
local function run_sequence(seed, steps, query)
   local rnd = make_rng(seed)
   local b = building()
   local ents = {}
   for i = 1, 40 do ents[i] = entity(1000 + i) end
   for bid = 1, 3 do
      local costs = {}
      for m = 1, 1 + rnd(5) do costs[MATS[rnd(#MATS)]] = rnd(200) + (rnd(3) == 1 and rnd(9) / 10 or 0) end
      b._sv._remaining_resource_costs[bid] = costs
   end
   b:_calculate_remaining_resource_cost()
   for _ = 1, steps do
      local op = rnd(100)
      if op <= 25 then
         local e = ents[rnd(#ents)]
         b:register_material_to_be_banked(e, MATS[rnd(#MATS)], item(rnd(4) == 1 and nil or rnd(40)))
      elseif op <= 40 then
         local e = ents[rnd(#ents)]
         if rnd(2) == 1 then b:unregister_material_to_be_banked(e:get_id()) else b:unregister_material_to_be_banked(e:get_id(), MATS[rnd(#MATS)]) end
      elseif op <= 50 then
         local e = ents[rnd(#ents)]
         if rnd(2) == 1 then b:try_bank_resource(item(rnd(20), rnd(3)), e:get_id()) else b:try_bank_resource(item(rnd(20)), MATS[rnd(#MATS)]) end
      elseif op <= 53 then
         b:spend_banked_resource(MATS[rnd(#MATS)], rnd(10))
      elseif op <= 62 then                                            -- structure progress -> stock + ACE recalculation
         local costs = b._sv._remaining_resource_costs[rnd(3)]
         local m = MATS[rnd(#MATS)]
         if costs[m] then
            costs[m] = costs[m] - rnd(5) * (rnd(4) == 1 and 0.3 or 1)
            if costs[m] <= 0 then costs[m] = nil end
         elseif rnd(4) == 1 then
            costs[m] = rnd(50) + rnd(7) / 10
         end
         b:_calculate_remaining_resource_cost()
      elseif op <= 64 then                                            -- get_costs: a brand new resource_cost table
         local t = {}
         for m = 1, rnd(6) - 1 do t[MATS[rnd(#MATS)]] = rnd(300) + rnd(9) / 10 end
         b._sv.resource_cost = t
      elseif op <= 65 then                                            -- activate: a brand new registered table
         b._registered_materials_to_be_banked = {}
         b._registered_materials_by_entity = {}
      elseif op <= 68 then                                            -- (v1 only: unknown in-place writer of resource_cost)
         if W.unknown_writes then
            local m = MATS[rnd(#MATS)]
            b._sv.resource_cost[m] = rnd(2) == 1 and (rnd(100) + rnd(3) / 7) or nil
         end
      else
         local e
         local r = rnd(10)
         if r == 1 then e = nil
         elseif r <= 4 then                                           -- an entity with a registration, if any
            local id = next(b._registered_materials_by_entity)
            e = id and entity(id) or ents[rnd(#ents)]
         else e = ents[rnd(#ents)] end
         query(b, e)
      end
   end
   return b
end

-- A
world(nil)
expect(has('building_cost_cache: applied'), 'A: on by default (since 2026-11-19)')
expect(not has('verify mode on'), 'A: default is not verify mode')
expect(W.B.get_remaining_resource_cost ~= W.ace_get, 'A: patched by default')
world(0)
expect(has('building_cost_cache: NOT applied (switched off (mods.stonehearth.stonehearth_expanded_building_cost_cache = 0; 1 on, 2 verify))'), 'A: off with 0')
for k, v in pairs(W.orig) do expect(W.B[k] == v, 'A: untouched with 0 ' .. k) end
world(false)
expect(has('building_cost_cache: NOT applied (switched off'), 'A: off with false')
for k, v in pairs(W.orig) do expect(W.B[k] == v, 'A: untouched with false ' .. k) end
world('x')
expect(has('building_cost_cache: applied') and not has('verify mode on'), 'A: an unreadable value counts as the default (on)')
print('A ok')

-- B
world(1)
expect(has('building_cost_cache: applied'), 'B: applied')
expect(W.B.get_remaining_resource_cost ~= W.ace_get, 'B: patched')
local queries, empties, own_q = 0, 0, 0
for seed = 1, SEEDS do
   run_sequence(seed, STEPS, function(b, e)
      local want = W.ace_get(b, e)
      local got = b:get_remaining_resource_cost(e)
      queries = queries + 1
      if want == b._sv.resource_cost then empties = empties + 1 end
      if e and b._registered_materials_by_entity[e:get_id()] then own_q = own_q + 1 end
      if not same(want, got, b) then
         local function d(t) local p = {} for k, v in pairs(t) do p[#p + 1] = k .. '=' .. string.format('%.17g', v) end return table.concat(p, ',') end
         error(string.format('FAILED: B seed %d query %d: ACE {%s} cached {%s}', seed, queries, d(want), d(got)))
      end
   end)
end
expect(count('building_cost_cache: patched code is running') == 1, 'B: running logged once')
print(string.format('B ok (%d seeds, %d queries identical incl. order; %d empty, %d by a hauler with its own registration)',
      SEEDS, queries, empties, own_q))

-- B2: reuse - many queries between two changes build the cache once
world(1)
do
   local b = building()
   b._sv._remaining_resource_costs[1] = { wood = 500, stone = 300 }
   b:_calculate_remaining_resource_cost()
   for i = 1, 50 do b:register_material_to_be_banked(entity(i), i % 2 == 0 and 'wood' or 'stone', item(3)) end
   local n0 = 0
   for i = 1, 20000 do b:get_remaining_resource_cost(entity(10000 + i % 180)) end
   for i = 1, 300000 - 20000 do b:get_remaining_resource_cost(entity(10000 + i % 180)) end
   expect(has('building_cost_cache: 100000 calls, 1 cache builds'), 'B2: one build for 300000 queries without changes')
   print('B2 ok (' .. (function() for _, l in ipairs(W.log) do if l:find('300000 calls', 1, true) then return l end end return '?' end)() .. ')')
end

-- C
world(2)
expect(has('building_cost_cache: verify mode on'), 'C: verify on')
local cq = 0
for seed = 1, math.max(20, math.floor(SEEDS / 4)) do
   run_sequence(seed + 5000, STEPS, function(b, e)
      local want = W.ace_get(b, e)
      local got = b:get_remaining_resource_cost(e)                -- verify mode returns ACE's result
      cq = cq + 1
      expect(same(want, got, b), 'C: verify mode returns ACE result')
   end)
end
expect(not has('MISMATCH'), 'C: no mismatches')
do                                                                 -- stale cache behind the wrappers' back
   local b = building()
   b._sv._remaining_resource_costs[1] = { wood = 10 }
   b:_calculate_remaining_resource_cost()
   b:register_material_to_be_banked(entity(1), 'wood', item(4))
   local r1 = b:get_remaining_resource_cost(entity(2))
   expect(r1.wood == 6, 'C: first query')
   b._registered_materials_to_be_banked.wood[3] = 5                -- unknown writer: not seen by the cache
   local r2 = b:get_remaining_resource_cost(entity(2))
   expect(r2.wood == 1, 'C: caller gets ACE result (10 - 4 - 5)')
   expect(count('building_cost_cache: MISMATCH 1 ') == 1, 'C: stale cache caught')
   b._sv.resource_cost.wood = 20                                   -- unknown in-place cost write (v2 does not check)
   local r3 = b:get_remaining_resource_cost(entity(2))
   expect(r3.wood == 20 - 4 - 5, 'C: caller gets ACE result after an unknown cost write')
   expect(count('building_cost_cache: MISMATCH 2 ') == 1, 'C: unknown cost write caught by verify mode')
end
print(string.format('C ok (%d verified queries, 0 mismatches; a stale cache is caught)', cq))

-- D
local moved = ACE_SRC:gsub('function AceBuilding:get_remaining_resource_cost%(entity%)', '-- moved\nfunction AceBuilding:get_remaining_resource_cost(entity)', 1)
world(1, moved)
expect(has('building_cost_cache: NOT applied (Building cost functions are not the ACE 0.9.6.21b ones'), 'D: moved function not patched')
for k, v in pairs(W.orig) do expect(W.B[k] == v, 'D: untouched ' .. k) end
print('D ok')

-- E (informational)
world(1)
do
   local b = building()
   local costs = {}
   for m = 1, 8 do costs[MATS[m]] = 400 end
   for m = 1, 4 do costs['extra' .. m] = 300 end
   b._sv._remaining_resource_costs[1] = costs
   b:_calculate_remaining_resource_cost()
   for i = 1, 720 do b:register_material_to_be_banked(entity(i), i <= 480 and MATS[(i % 8) + 1] or ('extra' .. (i % 4 + 1)), item(2)) end
   local N = 20000
   local t0 = os.clock()
   for i = 1, N do W.ace_get(b, entity(5000 + i % 180)) end
   local t1 = os.clock()
   for i = 1, N do b:get_remaining_resource_cost(entity(5000 + i % 180)) end
   local t2 = os.clock()
   print(string.format('E: 12 materials, 720 registrations: ACE %.1f us/call, cached %.1f us/call (%.0fx)',
         (t1 - t0) / N * 1e6, (t2 - t1) / N * 1e6, (t1 - t0) / math.max(t2 - t1, 1e-9)))
end
print('PASS')

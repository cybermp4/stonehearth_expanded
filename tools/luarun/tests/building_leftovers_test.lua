-- Offline test for stonehearth_expanded_ace building_leftovers (PATCH 36, opt-in, gameplay; catalogue F5).
-- Loads the real ACE 0.9.6.21b monkey_patches/ace_building.lua (try_bank_resource, spend_banked_resource,
-- get_resource_delivery_entity, _calculate_remaining_resource_cost and _on_plan_complete run as they are; the stock
-- functions ACE calls back are faked), then stonehearth_expanded_ace with PATCH 6 (building_cost_cache, on by default)
-- applying as in the game, which wraps try_bank_resource:
--  A. on by default; at 0: not applied; ACE clears the bank and nothing is dropped; PATCH 6 applied
--  B. on: both PATCH 6 and PATCH 36 report "applied". 500 random buildings: each material's cost is delivered in items
--     of the game's default stack sizes (60 for wood / stone, 120 for clay / thatch) until ACE stops banking it (cost
--     covered), then a random amount is spent (sometimes more than banked). ACE's _on_plan_complete still runs with its
--     side effects; afterwards exactly the stacks left come back, as full default items plus at most one partial item
--     holding the rest, spilled at the delivery area; nothing for counts of 0 or below or materials without a default
--     resource; one log line per building with leftovers
--  C. no delivery entity, bad data, or the spill failing part-way: ACE's function still runs; nothing dropped, and the
--     items made before the failure are destroyed
--  D. moved: not applied
--  E. Building Expansion's wrapper (cy_build_expansion's edit / shell-first file) in the slot first: applied, leftovers
--     back; another file's wrapper: not applied; the mod's wrapper over ours: leftovers back
--  F. another mod loaded first (D.0, 2026-12-12): stand-ins of ours in the other mod's file names (v908_bankreturn.lua: notes
--     each delivery in _sv._aoc_v908 and gives the noted stacks back at plan completion, then clears the notes;
--     v679_release_signal.lua: another bug's wrapper of the plan completion). Ours takes try_bank_resource back (ACE's
--     own function from ACE's module, under PATCH 6's writer: the order), goes over the twin's / the twin's completion wrapper,
--     which still runs; the stacks left come back once: all from ours on a new building, the twin's notes from an old save
--     through the twin and only the rest through ours, all through ours when the twin does not run; ACE's try_bank_resource
--     moved in ACE's module: NOT applied, the twin keeps both slots
-- Usage: luarun.exe <lua dll> building_leftovers_test.lua <ACE ace_building.lua> <stonehearth_expanded_ace_server.lua>
local ACE_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACE_SRC, MOD_SRC = read(ACE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function rec(...) local t = {} for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end W.calls[#W.calls + 1] = table.concat(t, ' ') end
-- the default resource items and how many stacks one holds (the game's sizes)
local RES = { wood = { uri = 'test:log', stacks = 60 }, stone = { uri = 'test:stone', stacks = 60 },
              clay = { uri = 'test:clay_brick', stacks = 120 }, thatch = { uri = 'test:thatch', stacks = 120 } }

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {}, config = opts.config or {}, spilled = {}, next_id = 0, made = {} }
   _G.stonehearth_expanded_ace = nil
   _G.class = class
   local function any() return setmetatable({}, { __index = function() return function() end end, __call = function() return {} end }) end
   _G._radiant = { math = { get_default_rng = function() return {} end }, csg = { Point3 = any(), Region3 = any(), Cube3 = any(), Color4 = any() } }
   local B = {}
   W.B = B
   _G.require = function(p)
      if p == 'stonehearth.components.building2.building' then return B end
      return any()
   end
   local resources = { gold = {} }
   for m, r in pairs(RES) do resources[m] = { default_resource = r.uri } end
   _G.stonehearth = { constants = { resources = resources } }
   _G.radiant = {
      class = function() return any() end,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               is_number = function(v) return type(v) == 'number' end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function() end },
      entities = {
         get_item_quality = function() return 1 end,
         get_player_id = function() return 'player_1' end,
         get_world_grid_location = function(e) return e._placed end,
         create_entity = function(uri)
            W.next_id = W.next_id + 1
            local max
            for _, r in pairs(RES) do if r.uri == uri then max = r.stacks end end
            local id = W.next_id
            local e = { _uri = uri, _stacks = max }
            e.get_id = function() return id end
            e.is_valid = function() return not e._destroyed end
            e.get_component = function(_, n)
               if n == 'stonehearth:stacks' then
                  return { get_stacks = function() return e._stacks end,
                           set_stacks = function(_, s) if s > max then s = max end; e._stacks = s end }
               end
            end
            W.made[#W.made + 1] = e
            return e
         end,
         destroy_entity = function(e) e._destroyed = true; rec('destroy_entity', e._uri or e._name) end,
         output_spawned_items = function(items, location, min_r, max_r, options)
            if W.fail_spill then error('spill failed (test)') end
            local list = {}
            for _, it in pairs(items) do
               it._placed = location
               list[#list + 1] = it
            end
            W.spilled[#W.spilled + 1] = { items = list, location = location, radius = max_r, spill = options and options.spill_fail_items }
         end,
      },
      terrain = { get_standable_point = function(p) return 'standable(' .. tostring(p) .. ')' end },
      mods = { require = function(p)
         if p == 'stonehearth.components.building2.building' then return B end
         if p == 'stonehearth_ace.monkey_patches.ace_building' then return W.AceMod end
         return nil
      end },
   }
   -- the stock functions ACE keeps as _ace_old_ (faked): plan completion, and the stock cost recount from the full cost
   function B:_on_plan_complete() rec('stock_on_plan_complete') end
   function B:_calculate_remaining_resource_cost()
      self._sv.resource_cost = {}
      for m, c in pairs(self._full_cost or {}) do self._sv.resource_cost[m] = c end
   end
   -- a wrapper of _on_plan_complete defined in another mod's file, as Building Expansion's (it calls what it found)
   W.wrap = function(file)
      assert(loadstring('local B, rec = ...\nlocal old = B._on_plan_complete\nB._on_plan_complete = function(self) rec("cy_wrapper"); return old(self) end',
            '@' .. file))(B, rec)
   end
   local Ace = assert(loadstring(opts.src or ACE_SRC, '@stonehearth_ace/monkey_patches/ace_building.lua'))()
   for k, v in pairs(Ace) do if type(v) == 'function' then B[k] = v end end
   -- the parts of _on_plan_complete outside this fix (not checked by PATCH 6)
   function B:_destroy_resource_collection_tasks() rec('destroy_tasks') end
   function B:get_building_quality() return 2 end
   function B:_destroy_resource_delivery_entity() rec('destroy_delivery'); self._sv._resource_delivery_entity = nil end
   W.ace_complete = B._on_plan_complete
   W.Ace, W.AceMod = Ace, Ace                             -- ACE's module as radiant.mods.require gives it
   if opts.ace_bank_moved then                            -- (part F) ACE's try_bank_resource not at its lines in ACE's module
      W.AceMod = {}
      for k, v in pairs(Ace) do W.AceMod[k] = v end
      W.AceMod.try_bank_resource = assert(loadstring('return function() end', '@stonehearth_ace/monkey_patches/ace_building.lua'))()
   end
   if opts.pre_wrap then                                  -- a mod's wrapper in the slot before ours applies (part E)
      W.wrap(opts.pre_wrap)
   end
   -- (part F) another mod loaded first: stand-ins of ours defined in the other mod's file names (only the file name is read by the fix)
   if opts.v908 then
      assert(loadstring([[
local B, W, rec = ...
local old_bank, old_done = B.try_bank_resource, B._on_plan_complete
B.try_bank_resource = function(self, item, material)
   local r = old_bank(self, item, material)
   if r then
      local sc = item:get_component('stonehearth:stacks')
      local all = self._sv._aoc_v908 or {}
      self._sv._aoc_v908 = all
      all[material] = all[material] or {}
      table.insert(all[material], { uri = 'noted', stacks = sc and sc:get_stacks() or 1, quality = 1 })
   end
   return r
end
B._on_plan_complete = function(self)
   rec('v908_complete')
   if not W.v908_off then
      for m, list in pairs(self._sv._aoc_v908 or {}) do
         local s = 0
         for _, n in ipairs(list) do s = s + n.stacks end
         local b = self._sv._banked_resources[m]
         local back = math.min(math.floor(b and b.count or 0), s)
         if back > 0 then W.v908_back = W.v908_back + back end
      end
      self._sv._aoc_v908 = nil
   end
   return old_done(self)
end]], '@aoc/patches/v908_bankreturn.lua'))(B, W, rec)
   end
   if opts.v679 then
      assert(loadstring('local B, rec = ...\nlocal old = B._on_plan_complete\nB._on_plan_complete = function(self) rec("v679_complete"); return old(self) end',
            '@aoc/patches/v679_release_signal.lua'))(B, rec)
   end
   W.v908_back, W.v908_off = 0, false
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local function building(cost, with_delivery)
   local delivery = with_delivery and {
      is_valid = function() return true end,
      get_component = function(_, n) return { get_region = function() return { get = function() return { get_bounds = function()
         return { min = { x = 0, z = 0 }, max = { x = 9, z = 6 }, get_centroid = function() return 'centroid' end } end } end } end } end,
   } or nil
   local b = setmetatable({ _entity = { _name = 'building' }, __saved_variables = { mark_changed = function() end },
                            _registered_materials_to_be_banked = {}, _registered_materials_by_entity = {},
                            _full_cost = cost,
                            _sv = { _banked_resources = {}, resource_cost = {}, _resource_delivery_entity = delivery } }, { __index = W.B })
   for m, c in pairs(cost) do b._sv.resource_cost[m] = c end
   return b
end
-- haulers deliver items of the game's stack size until ACE stops banking that material (its cost is covered)
local function deliver(b, material)
   local stacks = RES[material] and RES[material].stacks or 10
   local item = { get_component = function(_, n) if n == 'stonehearth:stacks' then return { get_stacks = function() return stacks end } end end }
   local delivered = 0
   while b:try_bank_resource(item, material) do delivered = delivered + stacks end
   return delivered
end

-- A
world()
expect(has('building_leftovers: applied'), 'A: applied by default')
expect(W.B._on_plan_complete ~= W.ace_complete, 'A: default -> patched')
world({ config = { ['mods.stonehearth.stonehearth_expanded_building_leftovers'] = 0 } })
expect(has('building_leftovers: NOT applied (off'), 'A: 0 -> off')
expect(has('building_cost_cache: applied'), 'A: PATCH 6 applies (on by default)')
local b0 = building({ wood = 100 }, true)
deliver(b0, 'wood')
W.B._on_plan_complete(b0)
expect(next(b0._sv._banked_resources) == nil and #W.spilled == 0, 'A: ACE clears the bank, nothing dropped')

-- B
local ON = { ['mods.stonehearth.stonehearth_expanded_building_leftovers'] = 1 }
world({ config = ON })
expect(has('building_cost_cache: applied') and has('building_leftovers: applied'), 'B: PATCH 6 and PATCH 36 both applied')
local seed = 2718
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
local MATS = { 'wood', 'stone', 'clay', 'thatch', 'gold' }
local with_leftovers, partials = 0, 0
for round = 1, 500 do
   W.calls, W.spilled, W.made = {}, {}, {}
   local cost = {}
   for _, m in ipairs(MATS) do if rnd(2) == 1 then cost[m] = rnd(400) end end
   local bd = building(cost, true)
   local left = {}
   for m in pairs(cost) do
      local delivered = deliver(bd, m)
      expect(delivered >= cost[m] and delivered < cost[m] + (RES[m] and RES[m].stacks or 10), 'B: ACE banks until the cost is covered')
      bd:spend_banked_resource(m, rnd(delivered + 30) - 1)       -- sometimes more than banked
      left[m] = bd._sv._banked_resources[m].count
   end
   W.B._on_plan_complete(bd)
   expect(table.concat(W.calls, '|'):find('destroy_tasks|destroy_delivery|stock_on_plan_complete', 1, true),
         'B: round ' .. round .. ': ACE\'s function ran: ' .. table.concat(W.calls, '|'))
   expect(next(bd._sv._banked_resources) == nil and bd._sv.quality == 2, 'B: bank cleared, quality kept')
   local expected_stacks, any = {}, false
   for m, l in pairs(left) do
      if RES[m] and l > 0 then expected_stacks[RES[m].uri] = (expected_stacks[RES[m].uri] or 0) + l; any = true end
   end
   if any then
      with_leftovers = with_leftovers + 1
      expect(#W.spilled == 1, 'B: round ' .. round .. ': one spill')
      local s = W.spilled[1]
      local got, partial_per_uri = {}, {}
      for _, it in ipairs(s.items) do
         got[it._uri] = (got[it._uri] or 0) + it._stacks
         local full
         for _, r in pairs(RES) do if r.uri == it._uri then full = r.stacks end end
         if it._stacks < full then
            partial_per_uri[it._uri] = (partial_per_uri[it._uri] or 0) + 1
            partials = partials + 1
         end
      end
      for uri, st in pairs(expected_stacks) do
         expect(got[uri] == st, string.format('B: round %d: %s: %s stacks back, %d left', round, uri, tostring(got[uri]), st))
         expect((partial_per_uri[uri] or 0) <= 1, 'B: at most one partial item per material')
      end
      for uri in pairs(got) do expect(expected_stacks[uri], 'B: nothing for materials without leftovers') end
      expect(s.location == 'standable(centroid)' and s.radius == 2 and s.spill == true, 'B: at the delivery area, spilled')
   else
      expect(#W.spilled == 0, 'B: round ' .. round .. ': nothing to drop')
   end
end
expect(with_leftovers > 200 and partials > 200, string.format('B: leftovers (%d buildings, %d partial items)', with_leftovers, partials))
expect(count('stacks of unused delivered material') == with_leftovers, 'B: one log line per building with leftovers')

-- C
world({ config = ON })
W.calls, W.spilled = {}, {}
local nd = building({ wood = 100 }, false)
deliver(nd, 'wood')
W.B._on_plan_complete(nd)
expect(#W.spilled == 0 and table.concat(W.calls, '|'):find('stock_on_plan_complete', 1, true), 'C: no delivery entity: ACE ran, nothing dropped')
W.calls, W.spilled = {}, {}
local bad = building({}, true)
bad._sv._banked_resources = { wood = { count = 'x' } }
W.B._on_plan_complete(bad)
expect(#W.spilled == 0 and table.concat(W.calls, '|'):find('stock_on_plan_complete', 1, true), 'C: bad data: ACE ran, nothing dropped')
W.calls, W.spilled, W.made = {}, {}, {}
local f = building({ wood = 200, stone = 70 }, true)
deliver(f, 'wood'); deliver(f, 'stone')
W.fail_spill = true
W.B._on_plan_complete(f)
W.fail_spill = false
local alive = 0
for _, e in ipairs(W.made) do if not e._destroyed then alive = alive + 1 end end
expect(#W.made > 0 and alive == 0 and table.concat(W.calls, '|'):find('stock_on_plan_complete', 1, true)
      and has('could not drop the leftovers'), 'C: a failing spill leaves no made items behind (' .. alive .. ' of ' .. #W.made .. ')')

-- D
world({ config = ON, src = '\n' .. ACE_SRC })
expect(has('building_leftovers: NOT applied (Building is not the ACE 0.9.6.21b one'), 'D: moved')
expect(W.B._on_plan_complete == W.ace_complete, 'D: untouched')

-- E. Building Expansion (cy_build_expansion, user 2026-12-06) wraps _on_plan_complete on the same event: its wrapper in
-- the slot before ours (either of its two files, / or \ in the path) is accepted, and the leftovers come back with the
-- mod's wrapper and ACE's function both run; a wrapper from another file still stands ours down; the mod's wrapper
-- going over ours (the other load order) gives the same result
local function wood_round(label)
   W.calls, W.spilled = {}, {}
   local be = building({ wood = 100 }, true)
   expect(deliver(be, 'wood') == 120, label .. ': 2 items of 60 delivered')
   be:spend_banked_resource('wood', 50)
   W.B._on_plan_complete(be)
   local calls = table.concat(W.calls, '|')
   expect(calls:find('cy_wrapper', 1, true) and calls:find('stock_on_plan_complete', 1, true), label .. ': the mod\'s wrapper and ACE\'s function ran: ' .. calls)
   local back = 0
   for _, s in ipairs(W.spilled) do for _, it in ipairs(s.items) do back = back + it._stacks end end
   expect(#W.spilled == 1 and back == 70, label .. ': the 70 stacks left come back (' .. back .. ')')
end
for _, file in ipairs({ 'cy_build_expansion/scripts/cy_shell_first_server.lua', 'cy_build_expansion\\scripts\\cy_building_edit_server.lua' }) do
   world({ config = ON, pre_wrap = file })
   expect(has('building_leftovers: applied') and has('over Building Expansion'), 'E: applied over the mod\'s wrapper (' .. file .. ')')
   wood_round('E (' .. file .. ')')
end
world({ config = ON, pre_wrap = 'other_mod/scripts/cy_shell_first_server.lua' })
expect(has('building_leftovers: NOT applied (Building is not the ACE 0.9.6.21b one'), 'E: another mod\'s wrapper: stands down')
world({ config = ON })
expect(has('building_leftovers: applied') and not has('over Building Expansion'), 'E: ACE\'s own function: the usual line')
W.wrap('cy_build_expansion/scripts/cy_building_edit_server.lua')
wood_round('E (the mod after ours)')

-- F. another mod loaded first
local function f_round(label, pre_noted, want_ours, want_v908)
   W.calls, W.spilled, W.v908_back = {}, {}, 0
   local bf = building({ wood = 100 }, true)
   if pre_noted then bf._sv._aoc_v908 = { wood = { { uri = 'noted', stacks = pre_noted, quality = 1 } } } end
   expect(deliver(bf, 'wood') == 120, label .. ': 2 items of 60 delivered')
   bf:spend_banked_resource('wood', 50)                        -- 70 left
   W.B._on_plan_complete(bf)
   local calls = table.concat(W.calls, '|')
   expect(calls:find('stock_on_plan_complete', 1, true), label .. ': ACE\'s function ran: ' .. calls)
   local back = 0
   for _, s in ipairs(W.spilled) do for _, it in ipairs(s.items) do back = back + it._stacks end end
   expect(back == want_ours and W.v908_back == want_v908,
         string.format('%s: ours dropped %d (want %d), the twin gave back %d (want %d)', label, back, want_ours, W.v908_back, want_v908))
   return calls, bf
end
world({ config = ON, v908 = true })
expect(has('building_leftovers: applied') and has('another mod loaded first: ours took Building:try_bank_resource from its fix of the same bug (v908_bankreturn.lua)')
      and has('over another mod\'s plan completion wrapper (v908_bankreturn.lua), which runs under ours'), 'F: applied over the twin, the take logged')
expect(has('building_cost_cache: applied'), 'F: PATCH 6 applied after it')
expect(_G.stonehearth_expanded_ace._building_cost_under.try_bank_resource == W.Ace.try_bank_resource,
      'F: PATCH 6\'s writer wraps ACE\'s own try_bank_resource (ours put it back first: the order)')
local cf = f_round('F (new building)', nil, 70, 0)
expect(cf:find('v908_complete', 1, true), 'F: the twin\'s completion wrapper still ran (under ours)')
local _, bold = f_round('F (old save, the twin noted 60)', 60, 10, 60)
expect(bold._sv._aoc_v908 == nil and has('stacks noted by another mod\'s fix before this boot came back through that fix; ours drops the other 10'),
      'F: old notes: the twin gave 60 back, ours the other 10, one log line')
f_round('F (old save, the twin noted 200 > left)', 200, 0, 70)
W.v908_off = true
f_round('F (old save, the twin not running)', 60, 70, 0)
W.v908_off = false
world({ config = ON, v679 = true })
expect(has('building_leftovers: applied') and has('over another mod\'s plan completion wrapper (v679_release_signal.lua)')
      and not has('ours took'), 'F: over the twin alone (the twin off): applied, nothing taken')
local c679 = f_round('F (the twin under ours)', nil, 70, 0)
expect(c679:find('v679_complete', 1, true), 'F: the twin\'s wrapper still ran')
world({ config = ON, v908 = true, ace_bank_moved = true })
expect(has('building_leftovers: NOT applied (another mod\'s fix of this bug holds try_bank_resource and ACE\'s function is not ace_building.lua:180-224: that fix is the one used)'),
      'F: ACE\'s try_bank_resource moved: NOT applied, the twin does the fix')
local gi = debug.getinfo(W.B._on_plan_complete, 'S')
expect(gi.source:find('v908_bankreturn', 1, true), 'F: the twin keeps the plan completion slot')
f_round('F (refused: the twin alone)', nil, 0, 70)

print(string.format('PASS (%d of 500 buildings had leftovers; %d partial items)', with_leftovers, partials))

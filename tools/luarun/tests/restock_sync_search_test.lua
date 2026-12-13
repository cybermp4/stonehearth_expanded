-- Offline test for stonehearth_expanded_ace restock_sync_search (PATCH 14, opt-in; our catalogue C1) and its diagnostic count, through
-- PATCH 5's copy of _generate_next_errand. Loads the REAL workshop ACE 0.9.6.21b restock_director.lua and
-- nearby_item_search.lua with fake game services. The item selection (_get_next_restockable_item) is stubbed per
-- director to hand out one target item.
--  A. a target whose crate is out of the world: ACE's NearbyItemSearch finishes inside its constructor. Fix off: the
--     finished search stays the "running" search (as ACE), the next _generate_next_errand returns before choosing an
--     item, the count is logged. Fix on: the field stays empty and the next call chooses again
--  B. a target in the world: the search keeps running after the constructor, stored as ACE does, in both modes, no count
--  C. PATCH 14 without PATCH 5: not applied
--  E. PATCH 193 restock_extra_items_compact (other0992-fixes): of four extra items found, one destroyed and
--     one taken by another errand before the search ends: ACE's trim leaves holes, so the errand's list (ipairs) has one
--     item and the fourth is not marked as covered; compacted: both remaining items, in order, both covered; the same
--     space lease (1 + 2) in both. Without PATCH 5: not applied
--  F. another mod loaded first (stand-ins for the twins): PATCH 5 takes the twin's slot, 14 / 15 / 193 apply with it
-- Usage: luarun.exe <lua dll> restock_sync_search_test.lua <ACE restock_director.lua> <ACE nearby_item_search.lua>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = nocompact   PATCH 193 never compacts: must FAIL
local RD_PATH, NIS_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local RD_SRC, NIS_SRC, MOD_SRC = read(RD_PATH), read(NIS_PATH), read(MOD_PATH)
if MUTATION == 'nocompact' then
   local a, b = MOD_SRC:find('if RESTOCK_SYNC.compact then', 1, true)
   assert(a and not MOD_SRC:find('if RESTOCK_SYNC.compact then', b + 1, true), 'nocompact mutation did not apply')
   MOD_SRC = MOD_SRC:sub(1, a - 1) .. 'if false then' .. MOD_SRC:sub(b + 1)
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, loop = {}, timers = {}, now = 1000 }
local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function timer_obj(fn) local t = { fn = fn, alive = true }; function t:destroy() self.alive = false; self.fn = nil end; return t end
local NEXT_ID = 900
local function entity(loc)
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, valid = true, comps = {}, loc = loc }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get(n) return self.comps[n] end
   function e:get_component(n) return self.comps[n] end
   return e
end
local PQ = class()
function PQ:__init() self.items = {} end
function PQ:push(p, v) self.items[#self.items + 1] = { p, v } end
function PQ:get_size() return #self.items end
local ItemSearch = class()
function ItemSearch:__init() end
function ItemSearch:add_found_cb() return self end
function ItemSearch:add_exhausted_cb() return self end
function ItemSearch:destroy() end

_G.class = class
_G._radiant = {
   csg = { Point3 = setmetatable({}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end }) },
   sim = { topology = { are_connected = function() return true end },
           create_item_filter_finder = function() local f = {}; function f:set_added_cb() return self end; function f:set_reappraise_cb() return self end; function f:start() return self end; function f:destroy() end; return f end,
           create_item_finder = function() local f = {}; function f:set_source() return self end; function f:set_should_sort() return self end; function f:set_max_distance() return self end; return f end },
   queue = { PriorityQueue = PQ },
}
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_restock_sync_search' and W.fix ~= nil then return W.fix end if k == 'mods.stonehearth.stonehearth_expanded_restock_uncover' and W.uncover ~= nil then return W.uncover end if k == 'mods.stonehearth.stonehearth_expanded_restock_extra_items_compact' and W.compact ~= nil then return W.compact end return d end },
   events = { listen = function(src, ev, a, b)
                 if src == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                 return { destroy = function() end } end,
              trigger_async = function() end, trigger = function() end },
   entities = { exists = function(e) return e ~= nil and e.valid end, exists_in_world = function(e) return e ~= nil and e.loc ~= nil end,
                get_world_location = function(e) return e and e.loc end, get_item_quality = function() return 1 end,
                create_entity = function() return entity({ x = 0, y = 0, z = 0 }) end, destroy_entity = function(e) e.valid = false end,
                get_player_id = function() return 'player_1' end, is_material = function() return false end },
   terrain = { is_supported = function() return true end, place_entity_at_exact_location = function() end },
   gamestate = { now = function() return W.now * 1000 end },
   on_game_loop_once = function(_, fn) local t = timer_obj(fn); W.loop[#W.loop + 1] = t; return t end,
   set_realtime_interval = function(_, ms, fn) local t = timer_obj(fn); W.timers[#W.timers + 1] = t; return t end,
   get_realtime = function() return W.now end,
   size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
}
local constants = { inventory = { restock_director = { FAILED_ITEM_REQUEUE_SHORT_DELAY = '1m', FAILED_ITEM_REQUEUE_DELAY = '5m',
                      FAILED_ITEM_REQUEUE_BATCH_SIZE = 10, MAX_EXTRA_ITEMS = 4, ERRAND_CONSIDER_LEASE_DURATION_MS = 1000,
                      ITEM_RATING_CACHE_RESET_INTERVAL_SEC = 60, ERRAND_VALIDITY_CACHE_EXPIRY_SEC = 5, MIN_CONCURRENT_ERRAND_LIMIT = 2 },
                    MAX_SIGNIFICANT_PATH_LENGTH = 64, MAX_COUNT_FOR_NOVEL_ITEMS = 2, MIN_COUNT_FOR_PLENTIFUL_ITEMS = 10 },
                    ai = { RESERVATION_LEASE_NAME = 'ai_reservation' } }
_G.stonehearth = {
   constants = { item_quality = { NORMAL = 1 } },
   ai = { filter_from_key = function(_, ns, key, fn) return fn end, create_spatial_cache = function() return { destroy = function() end } end,
          fast_call_filter_fn = function(_, fn, e) return fn(e) end },
   calendar = { get_elapsed_time = function() return W.now end, set_timer = function(_, name, d, fn) local t = timer_obj(fn); W.timers[#W.timers + 1] = t; return t end,
                parse_duration = function() return 10800 end },
   catalog = { get_catalog_data = function() return { is_item = true } end },
   town = { get_town = function() return { get_task_group = function() return { get_workers = function() return { 1, 2, 3 } end, get_disabled_workers = function() return {} end } end } end },
}
local real_require = require
local function load_classes(nis_src)
   local NIS
   _G.require = function(p)
      if p == 'stonehearth.constants' then return constants end
      if p == 'stonehearth.components.material.material' then return function() return { get_id = function() return 1 end } end end
      if p == 'stonehearth.components.item_finder.item_search' then return ItemSearch end
      if p == 'stonehearth.services.server.inventory.nearby_item_search' then return NIS end
      return real_require(p)
   end
   NIS = assert(loadstring(nis_src or NIS_SRC, '@stonehearth_ace/services/server/inventory/nearby_item_search.lua'))()
   local RD = assert(loadstring(RD_SRC, '@stonehearth_ace/services/server/inventory/restock_director.lua'))()
   _G.require = real_require
   return RD, NIS
end
local function apply(RD, NIS, fix)
   W.log, W.fix = {}, fix
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { require = function(p)
      if p == 'stonehearth.services.server.inventory.restock_director' then return RD end
      if p == 'stonehearth.services.server.inventory.nearby_item_search' then return NIS end
      if p == 'stonehearth.constants' then return constants end
      return nil
   end, load_script = function() error('not stubbed') end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- world
local function storage_comp(opts)
   return { get_filter = function() return nil end, is_public = function() return true end, get_type = function() return 'stockpile' end,
            get_ignore_restock = function() return false end, get_prioritize_restocking_high_quality = function() return false end,
            get_passed_items = function() return {} end, get_input_bin_priority = function() return 0 end, is_empty = function() return false end,
            eval_best_passing_item = function() end,
            reserve_space = function(_, _, _, n) W.reserved = n; if n and W.no_room then return nil end local l = {}; function l:destroy() end; return l end }
end
local dest = entity({ x = 5, y = 0, z = 5 }); dest.comps['stonehearth:storage'] = storage_comp()
local crate = entity(nil); crate.comps['stonehearth:storage'] = storage_comp()   -- a crate out of the world (carried)
local CONTAINER = {}
local inventory = { get_player_id = function() return 'player_1' end, get_item_tracker = function() return {} end,
   get_all_public_storage = function() return { [dest.id] = dest } end, get_all_items = function() return {} end,
   container_for = function(_, item) return CONTAINER[item] end }
local function director(RD, target)
   local d = RD(inventory, false, function(s) return s ~= nil end)
   d._stonehearth_expanded_picks = 0
   d._rate_errand = function() return 0.5 end                    -- ACE errand rating: not under test
   d._get_next_restockable_item = function(self)
      self._stonehearth_expanded_picks = self._stonehearth_expanded_picks + 1
      return target, dest, function() return true end
   end
   return d
end

-- A (PATCH 15 restock_uncover, on by default, set off: A / B check PATCH 14 alone against ACE)
W.uncover = 0
for _, fix in ipairs({ false, true }) do
   local RD, NIS = load_classes()
   apply(RD, NIS, fix and 1 or 0)
   expect(has('restock_cache_leak: applied'), 'A: PATCH 5 applied')
   expect(has(fix and 'restock_sync_search: applied' or 'restock_sync_search: NOT applied (off'), 'A: PATCH 14 install line')
   local target = entity(nil)
   CONTAINER[target] = crate
   local d = director(RD, target)
   d:_generate_next_errand()
   expect(d._stonehearth_expanded_picks == 1, 'A: first call picks the target')
   expect(d._failed_items[target:get_id()] == target, 'A: ACE marked the out-of-world target failed')
   expect(has('restock_sync_search: a nearby-item search finished inside its constructor (1 times)'), 'A: count logged')
   if fix then
      expect(d._active_nearby_item_search == nil, 'A fix on: no finished search stored')
      d:_generate_next_errand()
      expect(d._stonehearth_expanded_picks == 2, 'A fix on: the next call chooses again')
   else
      expect(d._active_nearby_item_search ~= nil and d._active_nearby_item_search._done_cb == nil, 'A fix off: the finished search is stored (as ACE)')
      d:_generate_next_errand()
      expect(d._stonehearth_expanded_picks == 1, 'A fix off: the next call returns before choosing (stuck, as ACE)')
   end
end
print('A ok (out-of-world target: off = ACE stuck + counted; on = the director goes on)')

-- B
for _, fix in ipairs({ false, true }) do
   local RD, NIS = load_classes()
   apply(RD, NIS, fix and 1 or 0)
   local target = entity({ x = 1, y = 0, z = 1 })
   local d = director(RD, target)
   d:_generate_next_errand()
   expect(d._active_nearby_item_search ~= nil and d._active_nearby_item_search._done_cb ~= nil, 'B: the running search is stored')
   expect(not has('restock_sync_search: a nearby-item search finished'), 'B: no count for a search that keeps running')
end
print('B ok')

-- D: PATCH 15 restock_uncover (catalogue C2): a search that made no errand leaves its target marked as covered
for _, uncover in ipairs({ false, true }) do
   local RD, NIS = load_classes()
   W.uncover = uncover and 1 or 0
   apply(RD, NIS, 0)   -- PATCH 14 (on by default) set off: D checks PATCH 15 alone
   expect(has(uncover and 'restock_uncover: applied' or 'restock_uncover: NOT applied (off'), 'D: PATCH 15 install line')
   -- D1: out of the world (the search ends in its constructor, ACE marks the target failed)
   local t1 = entity(nil)
   CONTAINER[t1] = crate
   local d1 = director(RD, t1)
   local id1 = d1._current_errand_id
   d1:_generate_next_errand()
   expect(d1._errands[id1] == nil, 'D1: no errand')
   if uncover then
      expect(d1._covered_items[t1:get_id()] == nil, 'D1 on: the target is released')
   else
      expect(d1._covered_items[t1:get_id()] == id1, 'D1 off: the target stays covered by an errand that does not exist (ACE)')
   end
   expect(has('restock_uncover: a restock search ended without an errand (1 times)'), 'D1: counted')
   -- D2: in the world, but the destination has no room left when the errand is made
   W.no_room = true
   local t2 = entity({ x = 2, y = 0, z = 2 })
   local d2 = director(RD, t2)
   local id2 = d2._current_errand_id
   d2:_generate_next_errand()
   d2._active_nearby_item_search:_done_searching()
   W.no_room = false
   expect(d2._errands[id2] == nil and d2._active_nearby_item_search == nil, 'D2: no errand, search done')
   expect((d2._covered_items[t2:get_id()] == nil) == uncover, 'D2: covered mark ' .. (uncover and 'released' or 'kept (ACE)'))
   -- (2026-12-12, as the other mod's fix) on: the released target goes on the failed list, so ACE's requeue tries it again
   expect((d2._failed_items[t2:get_id()] == t2) == uncover, 'D2: on the failed list ' .. (uncover and '(on)' or 'not (ACE)'))
   -- D3: an errand is made: nothing to release, not counted
   local t3 = entity({ x = 3, y = 0, z = 3 })
   local d3 = director(RD, t3)
   local id3 = d3._current_errand_id
   d3:_generate_next_errand()
   d3._active_nearby_item_search:_done_searching()
   expect(d3._errands[id3] ~= nil and d3._covered_items[t3:get_id()] == id3, 'D3: errand made, target covered by it')
   expect(not has('restock_uncover: a restock search ended without an errand (3 times)'), 'D3: not counted')
end
W.uncover = nil
print('D ok (no errand made: off = target stays taken (ACE), counted; on = released; errand made: unchanged)')

-- E: PATCH 193 (on by default; set 0 for ACE's list)
for _, compact in ipairs({ false, true }) do
   local RD, NIS = load_classes()
   W.compact = compact and 1 or 0
   apply(RD, NIS, 0)
   expect(has(compact and 'restock_extra_items_compact: applied' or 'restock_extra_items_compact: NOT applied (off'), 'E: PATCH 193 install line')
   local target = entity({ x = 1, y = 0, z = 1 })
   local d = director(RD, target)
   d._is_higher_priority_for_item = function() return true end   -- (ACE's priority check: not under test)
   d._is_restockable_predicate = function() return true end       -- (ACE's item predicate: not under test)
   local id = d._current_errand_id
   d:_generate_next_errand()
   local search = d._active_nearby_item_search
   local i1, i2, i3, i4 = entity({ x = 2, y = 0, z = 2 }), entity({ x = 3, y = 0, z = 3 }), entity({ x = 4, y = 0, z = 4 }), entity({ x = 5, y = 0, z = 5 })
   search:_add_result(i1); search:_add_result(i2); search:_add_result(i3)
   i2.valid = false                                               -- destroyed meanwhile
   d._covered_items[i3:get_id()] = 77                             -- taken by another errand meanwhile
   W.reserved = nil
   search:_add_result(i4)                                         -- the 4th (MAX_EXTRA_ITEMS): the search is done
   local errand = d._errands[id]
   expect(errand ~= nil and d._active_nearby_item_search == nil, 'E: the errand is made')
   local seen = {}
   for _, it in ipairs(errand.extra_items) do seen[#seen + 1] = it == i1 and 'i1' or it == i4 and 'i4' or '?' end
   local listed = table.concat(seen, ',')
   expect(W.reserved == 3, 'E: the space lease is 1 + 2 items in both (' .. tostring(W.reserved) .. ')')
   expect(d._covered_items[i3:get_id()] == 77, 'E: the other errand keeps its item')
   if compact then
      local n = stonehearth_expanded_ace._restock_extra_items_compact
      expect(listed == 'i1,i4' and d._covered_items[i1:get_id()] == id and d._covered_items[i4:get_id()] == id and n and n.compacted == 1 and n.moved == 1,
             'E on: the errand lists both remaining items in order, both covered (' .. listed .. ')')
   else
      expect(listed == 'i1' and d._covered_items[i1:get_id()] == id and d._covered_items[i4:get_id()] == nil,
             'E off (ACE): the list stops at the first hole: one item listed, the fourth not covered (' .. listed .. ')')
   end
end
W.compact = nil
do                                                                -- without PATCH 5: not applied; the other mod's fix named when it holds the slot
   local RD, NIS = load_classes('\n' .. NIS_SRC)
   apply(RD, NIS, 1)
   expect(has('restock_extra_items_compact: NOT applied (needs restock_cache_leak (PATCH 5)'), 'E: needs PATCH 5')
end
print('E ok (trim holes: off = ACE, one item listed, one uncovered; on = compacted)')

-- F (2026-12-12, D.0): another mod loaded first. Stand-ins (our own counting pass-throughs in chunks named like the other mod's files): the twin
-- on _generate_next_errand, the twins on NearbyItemSearch.__init. PATCH 5 takes the slot (the twin never called) and
-- goes over the __init chain (it runs); PATCH 14 / 15 / 193 apply with it; F1: the trim holes compacted as in E; F2: no
-- room: the target released and on the failed list as in D2. Another mod's _generate_next_errand: not applied, and
-- PATCH 193 names the other mod only when the twin holds the slot
do
   local calls = {}
   local function wrap(T, name, file)
      T[name] = assert(loadstring('local f, c, k = ...; return function(...) c[k] = (c[k] or 0) + 1; return f(...) end',
                                  '@aoc/patches/' .. file))(T[name], calls, file)
   end
   local RD, NIS = load_classes()
   wrap(RD, '_generate_next_errand', 'v567_restockholes.lua')
   wrap(NIS, '__init', 'v417_fix.lua'); wrap(NIS, '__init', 'v334_searchowner.lua')
   apply(RD, NIS, 1)
   expect(has('restock_cache_leak: applied') and has('restock_cache_leak: on (another mod loaded first: ours replaced its fix of the same bug in RestockDirector._generate_next_errand') and has('; over its wrappers on NearbyItemSearch.__init (another bug\'s fix, kept)')
          and has('restock_sync_search: applied') and has('restock_uncover: applied') and has('restock_extra_items_compact: applied'),
          'F: PATCH 5 takes the slot from the twin, over the __init chain; 14 / 15 / 193 applied')
   local target = entity({ x = 1, y = 0, z = 1 })
   local d = director(RD, target)
   d._is_higher_priority_for_item = function() return true end
   d._is_restockable_predicate = function() return true end
   local id = d._current_errand_id
   d:_generate_next_errand()
   local search = d._active_nearby_item_search
   local i1, i2, i4 = entity({ x = 2, y = 0, z = 2 }), entity({ x = 3, y = 0, z = 3 }), entity({ x = 5, y = 0, z = 5 })
   local i3 = entity({ x = 4, y = 0, z = 4 })
   search:_add_result(i1); search:_add_result(i2); search:_add_result(i3)
   i2.valid = false
   d._covered_items[i3:get_id()] = 77
   search:_add_result(i4)
   local errand = d._errands[id]
   local seen = {}
   for _, it in ipairs(errand and errand.extra_items or {}) do seen[#seen + 1] = it == i1 and 'i1' or it == i4 and 'i4' or '?' end
   expect(errand ~= nil and table.concat(seen, ',') == 'i1,i4' and d._covered_items[i4:get_id()] == id, 'F1: errand made through ours, compacted (' .. table.concat(seen, ',') .. ')')
   W.no_room = true
   local t2 = entity({ x = 6, y = 0, z = 6 })
   local d2 = director(RD, t2)
   local id2 = d2._current_errand_id
   d2:_generate_next_errand()
   d2._active_nearby_item_search:_done_searching()
   W.no_room = false
   expect(d2._errands[id2] == nil and d2._covered_items[t2:get_id()] == nil and d2._failed_items[t2:get_id()] == t2, 'F2: no room: released, on the failed list')
   expect((calls['v567_restockholes.lua'] or 0) == 0 and (calls['v334_searchowner.lua'] or 0) == 2 and (calls['v417_fix.lua'] or 0) == 2,
          string.format('F: the twin never called (%d), the __init chain ran under ours (the twin %d, the twin %d)',
                calls['v567_restockholes.lua'] or 0, calls['v334_searchowner.lua'] or 0, calls['v417_fix.lua'] or 0))
   RD, NIS = load_classes()
   RD._generate_next_errand = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/rd.lua'))(RD._generate_next_errand)
   apply(RD, NIS, 1)
   expect(has('restock_cache_leak: NOT applied (RestockDirector._generate_next_errand is not the ACE') and has('restock_extra_items_compact: NOT applied (needs restock_cache_leak (PATCH 5)'),
          'F: another mod\'s _generate_next_errand: not applied')
end
print('F ok (the other mod first: the twin\'s slot taken, the twins __init chain kept; 14 / 15 / 193 with it)')

-- C
local RD, NIS = load_classes('\n' .. NIS_SRC)
apply(RD, NIS, 1)
expect(has('restock_cache_leak: NOT applied') and has('restock_sync_search: NOT applied (needs restock_cache_leak (PATCH 5)'), 'C: needs PATCH 5')
print('C ok')
print('PASS')

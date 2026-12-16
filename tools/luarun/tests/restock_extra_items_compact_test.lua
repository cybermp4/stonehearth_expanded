-- Offline test for stonehearth_expanded_ace restock_extra_items_compact (PATCH 193, on by default; exact). Loads the REAL Workshop
-- ACE restock_director.lua and nearby_item_search.lua with fake game services. The item selection
-- (_get_next_restockable_item) is stubbed per director to hand out one target item.
--  A. of four extra items found, one destroyed and one taken by another errand before the search ends: ACE's trim leaves
--     holes, so the errand's list (ipairs) has one item and the fourth is not marked as covered; compacted: both remaining
--     items, in order, both covered; the same space lease (1 + 2) in both
--  B. nothing to trim: the same errand as ACE, nothing counted
--  C. another mod loaded first (our own pass-through stand-ins): its wrappers on NearbyItemSearch.__init keep running under
--     ours; its fix of the same bug on _generate_next_errand: ours stays out
--  D. a moved ACE function: not applied
-- (Until 1.1.1 this file was restock_sync_search_test.lua and also checked PATCH 5 / 14 / 15: ACE 0.9.6.23b has those fixes.)
-- Usage: luarun.exe <lua dll> restock_extra_items_compact_test.lua <ACE restock_director.lua> <ACE nearby_item_search.lua>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = nocompact   PATCH 193 never compacts: must FAIL
local RD_PATH, NIS_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local RD_SRC, NIS_SRC, MOD_SRC = read(RD_PATH), read(NIS_PATH), read(MOD_PATH)
if MUTATION == 'nocompact' then
   local a, b = MOD_SRC:find('trim(items, exclusion_filter)', 1, true)
   assert(a and not MOD_SRC:find('trim(items, exclusion_filter)', b + 1, true), 'nocompact mutation did not apply')
   MOD_SRC = MOD_SRC:sub(1, a - 1) .. 'local _' .. MOD_SRC:sub(b + 1)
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
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_restock_extra_items_compact' and W.compact ~= nil then return W.compact end return d end },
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
local function apply(RD, NIS)
   W.log = {}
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


-- one errand with four nearby items; spoil: the second destroyed, the third taken by another errand while the search runs.
-- Returns the director, the errand id, the errand, the four items and the listed ones as text
local function one_errand(RD, spoil)
   local target = entity({ x = 1, y = 0, z = 1 })
   local d = director(RD, target)
   d._is_higher_priority_for_item = function() return true end   -- (ACE's priority check: not under test)
   d._is_restockable_predicate = function() return true end       -- (ACE's item predicate: not under test)
   local id = d._current_errand_id
   d:_generate_next_errand()
   local search = d._active_nearby_item_search
   local items = {}
   for i = 1, 4 do items[i] = entity({ x = i + 1, y = 0, z = i + 1 }) end
   for i = 1, 3 do search:_add_result(items[i]) end
   if spoil then
      items[2].valid = false
      d._covered_items[items[3]:get_id()] = 77
   end
   W.reserved = nil
   search:_add_result(items[4])                                   -- the 4th (MAX_EXTRA_ITEMS): the search is done
   local errand = d._errands[id]
   expect(errand ~= nil and d._active_nearby_item_search == nil, 'the errand is made')
   local seen = {}
   for _, it in ipairs(errand.extra_items) do
      for i = 1, 4 do if items[i] == it then seen[#seen + 1] = 'i' .. i end end
   end
   return d, id, errand, items, table.concat(seen, ',')
end

-- A (on by default; set 0 for ACE's list), B
for _, mode in ipairs({ 0, 1, 'default' }) do
   local RD, NIS = load_classes()
   local on = mode ~= 0
   W.compact = mode ~= 'default' and mode or nil
   apply(RD, NIS)
   expect(has(on and 'restock_extra_items_compact: applied' or 'restock_extra_items_compact: NOT applied (off'), 'A: install line (' .. tostring(mode) .. ')')
   local d, id, errand, items, listed = one_errand(RD, true)
   expect(W.reserved == 3, 'A: the space lease is 1 + 2 items in both (' .. tostring(W.reserved) .. ')')
   expect(d._covered_items[items[3]:get_id()] == 77, 'A: the other errand keeps its item')
   local n = stonehearth_expanded_ace._restock_extra_items_compact
   if on then
      expect(listed == 'i1,i4' and d._covered_items[items[1]:get_id()] == id and d._covered_items[items[4]:get_id()] == id and n and n.compacted == 1 and n.moved == 1,
             'A on: the errand lists both remaining items in order, both covered (' .. listed .. ')')
   else
      expect(listed == 'i1' and d._covered_items[items[1]:get_id()] == id and d._covered_items[items[4]:get_id()] == nil,
             'A off (ACE): the list stops at the first hole: one item listed, the fourth not covered (' .. listed .. ')')
   end
   local d2, id2, _, items2, listed2 = one_errand(RD, false)
   expect(listed2 == 'i1,i2,i3,i4' and W.reserved == 5 and (not on or (n.compacted == 1 and n.moved == 1)), 'B: nothing to trim: all four, as ACE (' .. listed2 .. ', ' .. tostring(W.reserved) .. ')')
   for i = 1, 4 do expect(d2._covered_items[items2[i]:get_id()] == id2, 'B: item ' .. i .. ' covered') end
end
W.compact = nil
print('A, B ok (trim holes: off = ACE, one item listed, one uncovered; on = both; nothing to trim: as ACE)')

-- C
do
   local calls = {}
   local function wrap(T, name, file)
      T[name] = assert(loadstring('local f, c, k = ...; return function(...) c[k] = (c[k] or 0) + 1; return f(...) end',
                                  '@aoc/patches/' .. file))(T[name], calls, file)
   end
   local RD, NIS = load_classes()
   wrap(NIS, '__init', 'v417_fix.lua'); wrap(NIS, '__init', 'v334_searchowner.lua')
   apply(RD, NIS)
   expect(has('restock_extra_items_compact: applied'), 'C: applied over the wrappers on __init')
   local _, _, _, _, listed = one_errand(RD, true)
   expect(listed == 'i1,i4' and calls['v417_fix.lua'] == 1 and calls['v334_searchowner.lua'] == 1, 'C: compacted, the other wrappers ran (' .. listed .. ')')
   RD, NIS = load_classes()
   wrap(RD, '_generate_next_errand', 'v567_restockholes.lua')
   local init = NIS.__init
   apply(RD, NIS)
   expect(has('restock_extra_items_compact: NOT applied (another mod\'s fix of this bug holds') and NIS.__init == init, 'C: its fix of the same bug: ours stays out')
   RD, NIS = load_classes()
   RD._generate_next_errand = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/rd.lua'))(RD._generate_next_errand)
   init = NIS.__init
   apply(RD, NIS)
   expect(has('restock_extra_items_compact: NOT applied (the restock errand functions are not the ACE') and NIS.__init == init, 'C: an unknown _generate_next_errand: not applied')
end
print('C ok (the other mod first: its __init wrappers kept, its own fix left alone)')

-- D
do
   local RD, NIS = load_classes('\n' .. NIS_SRC)
   local init = NIS.__init
   apply(RD, NIS)
   expect(has('restock_extra_items_compact: NOT applied (the restock errand functions are not the ACE') and NIS.__init == init, 'D: moved -> not applied')
end
print('D ok')
print('PASS')

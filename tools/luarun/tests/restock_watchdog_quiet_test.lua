-- Offline test for stonehearth_expanded_ace restock_watchdog_quiet (PATCH 22; GAMEPLAY, opt-in). Loads the REAL workshop ACE
-- 0.9.6.21b restock_director.lua and the REAL watchdog (ace_inventory.lua's _create_restock_directors, which makes the
-- two directors and their 30-min watchdog intervals) in a fake world (inventory with 3 public stockpiles, calendar,
-- events, timers). Every case advances the clock past 3 game hours without a success and fires the RESTOCK watchdog:
--  A. applied by default; off (set to 0): has_items_in_queue / take_errand_to_consider untouched; ACE reboots a director with untaken errands
--  B. on:
--     1 errands no hauler ever asked for (another faction's director)            -> not rebooted, logged
--     2 the same, but a hauler asked for an errand 1 game hour ago               -> rebooted (ACE)
--     3 main queues empty, reconsider items, failed-item requeue timer pending   -> not rebooted (INPUT_BIN case)
--     4 main queues empty, reconsider items, nothing left that could run         -> rebooted (wedged)
--     5 main queues empty, a finished nearby search left stored (C1)            -> rebooted; a running search -> not
--     6 main-queue items, no errands                                             -> rebooted
--     7 a success within 3 game hours                                            -> not rebooted (ACE), patch silent
--     8 nothing queued at all                                                    -> not rebooted (ACE), returns false
--     9 take_errand_to_consider passes arguments and all three results through and stamps the director
--  C. with PATCH 20 (restock_probe) on as well: both apply, the probe's take wrapper is wrapped
--  D. a moved ACE function: not applied
-- Usage: luarun.exe <lua dll> restock_watchdog_quiet_test.lua <ACE restock_director.lua> <ACE ace_inventory.lua>
--        <stonehearth_expanded_ace_server.lua>
local RD_PATH, INV_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local RD_SRC, INV_SRC, MOD_SRC = read(RD_PATH), read(INV_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, listeners = {}, loop = {}, timers = {}, intervals = {}, now = 100000 }
local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function timer_obj(fn) local t = { fn = fn, alive = true }; function t:destroy() self.alive = false; self.fn = nil end; return t end
local NEXT_ID = 500
local LOC = { x = 0, y = 0, z = 0 }
local function entity()
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, valid = true, comps = {} }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get(n) return self.comps[n] end
   function e:get_component(n) return self.comps[n] end
   e.comps.mob = { get_world_location = function() return LOC end }
   return e
end
local PQ = class()
function PQ:__init() self.items = {} end
function PQ:push(p, v) self.items[#self.items + 1] = { p, v } end
function PQ:get_size() return #self.items end
function PQ:pop() return table.remove(self.items) end
function PQ:top() local x = self.items[#self.items]; return x and x[1], x and x[2] end

_G.class = class
_G._radiant = {
   csg = { Point3 = setmetatable({}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end }) },
   sim = { topology = { are_connected = function() return true end },
           create_item_filter_finder = function()
              local f = {}
              function f:set_added_cb() return self end
              function f:set_reappraise_cb() return self end
              function f:start() return self end
              function f:destroy() end
              return f
           end },
   queue = { PriorityQueue = PQ },
}
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end,
           write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },   -- formats like radiant
   util = { get_global_config = function(k, d)
               if k == 'mods.stonehearth.stonehearth_expanded_restock_watchdog_quiet' and W.mode ~= nil then return W.mode end
               if k == 'mods.stonehearth.stonehearth_expanded_restock_probe' and W.probe ~= nil then return W.probe end
               return d end },
   events = {
      listen = function(src, ev, a, b)
         local fn = b and function(...) return b(a, ...) end or a
         local l = { src = src, ev = ev, fn = fn, alive = true }
         function l:destroy() self.alive = false; self.fn = nil end
         W.listeners[#W.listeners + 1] = l
         if src == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = fn end
         return l
      end,
      trigger_async = function() end,
      trigger = function() end,
   },
   entities = { exists = function(e) return e ~= nil and e.valid end, exists_in_world = function(e) return e ~= nil and e.valid end,
                get_world_location = function() return LOC end, get_item_quality = function() return 1 end,
                create_entity = function() return entity() end, destroy_entity = function(e) e.valid = false end,
                get_player_id = function() return 'player_1' end, is_material = function() return false end },
   terrain = { is_supported = function() return true end, place_entity_at_exact_location = function() end },
   gamestate = { now = function() return W.now * 1000 end },
   on_game_loop_once = function(_, fn) local t = timer_obj(fn); W.loop[#W.loop + 1] = t; return t end,
   set_realtime_interval = function(_, ms, fn) local t = timer_obj(fn); W.timers[#W.timers + 1] = t; return t end,
   get_realtime = function() return W.now end,
   size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
}
local DUR = { ['3h'] = 10800, ['30m'] = 1800 }
local constants = { inventory = { restock_director = { FAILED_ITEM_REQUEUE_SHORT_DELAY = '5m', FAILED_ITEM_REQUEUE_DELAY = '10m',
                      FAILED_ITEM_REQUEUE_BATCH_SIZE = 30, MAX_EXTRA_ITEMS = 3, ERRAND_CONSIDER_LEASE_DURATION_MS = 1000,
                      ITEM_RATING_CACHE_RESET_INTERVAL_SEC = 60, ERRAND_VALIDITY_CACHE_EXPIRY_SEC = 20, MIN_CONCURRENT_ERRAND_LIMIT = 10,
                      types = { RESTOCK = 'restock', INPUT_BIN = 'input_bin' } },
                    MAX_SIGNIFICANT_PATH_LENGTH = 1000, MAX_COUNT_FOR_NOVEL_ITEMS = 0, MIN_COUNT_FOR_PLENTIFUL_ITEMS = 20 },
                    ai = { RESERVATION_LEASE_NAME = 'ai_reservation' } }
_G.stonehearth = {
   constants = { item_quality = { NORMAL = 1 } },
   ai = { filter_from_key = function(_, ns, key, fn) return fn end,
          create_spatial_cache = function() return { destroy = function() end } end,
          clear_fast_call_cache = function() end,
          fast_call_filter_fn = function(_, fn, e) return fn(e) end },
   calendar = { get_elapsed_time = function() return W.now end,
                parse_duration = function(_, s) return assert(DUR[s], 'duration ' .. tostring(s)) end,
                set_timer = function(_, name, d, fn) local t = timer_obj(fn); W.timers[#W.timers + 1] = t; return t end,
                set_interval = function(_, name, d, fn) local t = timer_obj(fn); t.name = name; W.intervals[#W.intervals + 1] = t; return t end },
   catalog = { get_catalog_data = function() return { is_item = true } end },
}
local real_require = require
local function stub_require(RD)
   return function(p)
      if p == 'stonehearth.constants' then return constants end
      if p == 'stonehearth.components.material.material' then return function() return { get_id = function() return 1 end } end end
      if p == 'stonehearth.services.server.inventory.nearby_item_search' then return class() end
      if p == 'stonehearth.services.server.inventory.restock_director' then return RD end
      if p == 'stonehearth.services.server.inventory.inventory' then return {} end
      if p == 'stonehearth.lib.entity_forms.entity_forms_lib' then return {} end
      return real_require(p)
   end
end
local function load_rd(src)
   _G.require = stub_require(nil)
   local RD = assert(loadstring(src or RD_SRC, '@stonehearth_ace/services/server/inventory/restock_director.lua'))()
   _G.require = real_require
   RD._generate_next_errand = function() end                     -- stub: nothing to restock
   return RD
end
local function load_inventory(RD)
   _G.require = stub_require(RD)
   local AceInventory = assert(loadstring(INV_SRC, '@stonehearth_ace/monkey_patches/ace_inventory.lua'))()
   _G.require = real_require
   return AceInventory
end
local function apply(RD, mode, probe)
   W.log, W.mode, W.probe = {}, mode, probe
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { require = function(p) if p == 'stonehearth.services.server.inventory.restock_director' then return RD end return nil end,
                    load_script = function() error('not stubbed') end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function run_loop() local q = W.loop; W.loop = {}; for _, t in ipairs(q) do if t.alive and t.fn then local fn = t.fn; t.fn = nil; fn() end end end

-- world: an inventory with 3 public stockpiles (the RESTOCK director takes them; INPUT_BIN has none)
local function storage()
   local s = entity()
   s.comps['stonehearth:storage'] = { get_filter = function() return nil end, is_public = function() return true end,
      get_type = function() return 'stockpile' end, get_ignore_restock = function() return false end,
      get_prioritize_restocking_high_quality = function() return false end, get_passed_items = function() return {} end }
   return s
end
local STORAGES = { storage(), storage(), storage() }
local function new_inventory()
   local inv = { _restock_directors = {}, _restock_director_watchdogs = {} }
   function inv:get_player_id() return 'player_9' end
   function inv:get_item_tracker() return {} end
   function inv:get_all_public_storage() local t = {} for _, s in ipairs(STORAGES) do t[s.id] = s end return t end
   function inv:get_all_items() return {} end
   function inv:container_for() return nil end
   function inv:get_restock_director(type_id) return self._restock_directors[type_id] end
   return inv
end
local function lease() local l = { alive = true }; function l:destroy() self.alive = false end; return l end
local function add_errand(d, id)
   d._errands[id] = { id = id, main_item = entity(), extra_items = {}, storage = STORAGES[1], storage_space_lease = lease() }
end
-- a fresh pair of directors made by ACE's real _create_restock_directors; returns the inventory, the RESTOCK director and
-- its watchdog callback
local function world(AceInventory)
   W.intervals, W.loop = {}, {}
   local inv = new_inventory()
   AceInventory._create_restock_directors(inv)
   run_loop()                                                       -- the construction's errand timer runs (no errand)
   local dog
   for _, t in ipairs(W.intervals) do if t.name == 'restock director watchdog' and not dog then dog = t.fn end end
   local d = inv._restock_directors.restock
   assert(d and dog and d._director_name == 'RESTOCK', 'world: ACE made the RESTOCK director and its watchdog')
   return inv, d, dog
end
local function fire(inv, d, dog, hours)                             -- returns true if ACE's watchdog rebooted d
   W.now = W.now + (hours or 3.01) * 3600
   dog()
   return inv._restock_directors.restock ~= d
end

-- A
local RDd = load_rd()
local hd, td = RDd.has_items_in_queue, RDd.take_errand_to_consider
apply(RDd, nil)
expect(has('restock_watchdog_quiet: applied') and RDd.has_items_in_queue ~= hd and RDd.take_errand_to_consider ~= td, 'A: applied by default')
local RD0 = load_rd()
local h0, t0 = RD0.has_items_in_queue, RD0.take_errand_to_consider
apply(RD0, 0)
expect(has('restock_watchdog_quiet: NOT applied (off (mods.stonehearth.stonehearth_expanded_restock_watchdog_quiet = 0; default 1))')
       and RD0.has_items_in_queue == h0 and RD0.take_errand_to_consider == t0, 'A: off when set to 0, untouched')
local INV0 = load_inventory(RD0)
do
   local inv, d, dog = world(INV0)
   add_errand(d, 1)
   d._restockable_items_queue:push(1, entity())
   expect(fire(inv, d, dog), 'A: ACE reboots a director with untaken errands and queue items after 3 h')
end
print('A ok')

-- B
local RD = load_rd()
apply(RD, 1)
expect(has('restock_watchdog_quiet: applied'), 'B: applied')
local INV = load_inventory(RD)
local hauler = entity()
do -- 1
   local inv, d, dog = world(INV)
   add_errand(d, 1); add_errand(d, 2)
   d._restockable_items_queue:push(1, entity())
   W.log = {}
   expect(not fire(inv, d, dog), 'B1: errands nobody asked for -> not rebooted')
   expect(has('restock_watchdog_quiet: RESTOCK director of player_9 not rebooted (2 errands no hauler asked for in its life); 1 times'), 'B1: logged')
   expect(not fire(inv, d, dog, 0.5), 'B1: still not rebooted at the next check')
end
do -- 2
   local inv, d, dog = world(INV)
   W.now = W.now + 2.5 * 3600
   expect(d:take_errand_to_consider(hauler) == nil, 'B2: a hauler asks (no errand yet)')
   add_errand(d, 1)
   d._restockable_items_queue:push(1, entity())
   expect(fire(inv, d, dog, 0.6), 'B2: asked 0.6 game h ago, 3.1 h without success -> rebooted (ACE)')
end
do -- 3
   local inv, d, dog = world(INV)
   local item = entity()
   d._reconsidering_items[item:get_id()] = item
   d._failed_item_requeue_timer = stonehearth.calendar:set_timer('requeue failed restock items', '10m', function() end)
   W.log = {}
   expect(not fire(inv, d, dog), 'B3: main queues empty, requeue timer pending -> not rebooted')
   expect(has('not rebooted (main queues empty, still working: 0 errands, requeue timer)'), 'B3: logged')
end
do -- 4
   local inv, d, dog = world(INV)
   local item = entity()
   d._reconsidering_items[item:get_id()] = item
   expect(fire(inv, d, dog), 'B4: wedged (nothing left that could run) -> rebooted')
end
do -- 5
   local inv, d, dog = world(INV)
   local item = entity()
   d._reconsidering_items[item:get_id()] = item
   d._active_nearby_item_search = { destroy = function() end }      -- finished inside its constructor, left stored (C1)
   expect(fire(inv, d, dog), 'B5: a finished search left stored -> rebooted')
   local inv2, d2, dog2 = world(INV)
   d2._reconsidering_items[item:get_id()] = item
   d2._active_nearby_item_search = { _done_cb = function() end, destroy = function() end }
   expect(not fire(inv2, d2, dog2), 'B5: a running search -> not rebooted')
end
do -- 6
   local inv, d, dog = world(INV)
   d._restockable_items_queue:push(1, entity())
   expect(fire(inv, d, dog), 'B6: main-queue items and no errand -> rebooted')
end
do -- 7
   local inv, d, dog = world(INV)
   add_errand(d, 1)
   d._restockable_items_queue:push(1, entity())
   W.log = {}
   expect(not fire(inv, d, dog, 2.9), 'B7: a success within 3 h -> not rebooted (ACE)')
   expect(d:has_items_in_queue() == true and not has('restock_watchdog_quiet:'), 'B7: ACE answer kept, patch silent')
end
do -- 8
   local inv, d, dog = world(INV)
   expect(not fire(inv, d, dog) and d:has_items_in_queue() == false, 'B8: nothing queued -> not rebooted, false')
end
do -- 9
   local RDt = load_rd()
   local seen
   RDt.take_errand_to_consider = function(self, e, m) seen = { self, e, m }; return 'id7', 'errand7', 0.25 end
   apply(RDt, 1)                                                  -- (type check only on take: PATCH 20 may wrap it)
   local INVt = load_inventory(RDt)
   local _, d = world(INVt)
   W.now = W.now + 5
   local a, b, c = d:take_errand_to_consider(hauler, 7)
   expect(a == 'id7' and b == 'errand7' and c == 0.25 and seen[1] == d and seen[2] == hauler and seen[3] == 7, 'B9: pass-through')
   expect(rawget(d, '_stonehearth_expanded_asked_at') == W.now, 'B9: stamped with the calendar time')
end
expect(not has('restock_watchdog_quiet: error'), 'B: no errors')
print('B ok')

-- C
local RDC = load_rd()
apply(RDC, 1, 1)
expect(has('restock_probe: applied') and has('restock_watchdog_quiet: applied'), 'C: both applied')
do
   local INVC = load_inventory(RDC)
   local inv, d, dog = world(INVC)
   expect(d:take_errand_to_consider(hauler) == nil and rawget(d, '_stonehearth_expanded_asked_at') == W.now, 'C: the take goes through both wrappers')
   add_errand(d, 1)
   d._restockable_items_queue:push(1, entity())
   expect(not fire(inv, d, dog, 2.0), 'C: asked 2 h ago, no success for 2 h -> not rebooted')
end
print('C ok')

-- D
local RDm = load_rd('\n' .. RD_SRC)
local hm = RDm.has_items_in_queue
apply(RDm, 1)
expect(has('restock_watchdog_quiet: NOT applied (RestockDirector is not the ACE 0.9.6.21b one') and RDm.has_items_in_queue == hm, 'D: moved -> not applied')
print('D ok')
print('PASS')

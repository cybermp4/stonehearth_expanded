-- Offline test for stonehearth_expanded_ace restock_probe (PATCH 20; diagnostic, logging only). Loads the REAL workshop ACE
-- 0.9.6.21b services/server/inventory/restock_director.lua twice (once plain, once with the probe) in a fake world
-- (inventory with 3 public storages, events, timers, topology, a town with a restock task group), then:
--  A. off by default: not applied, the eight ACE functions untouched
--  B. 300 random sequences of take / start / give up / finish / mark failed / storage full / lease expiry / new errand
--     on a plain and a probed director: identical results (errand id, score, started), identical errand tables
--     (executor, lease) and identical events after every step
--  C. a scripted sequence gives the expected counters in the 5-min report: takes with / without an errand, the re-check
--     (leased in thought / started, unreachable), takers, start ok / refused, gave up in thought / after start with the
--     time since the take, finished, failed by cause (invalid, timeout, cancelled, storage full), the live director's
--     errands, cap and workers; a rebooted director counts on its 'old' line
--  D. a moved ACE function: not applied
-- Usage: luarun.exe <lua dll> restock_probe_test.lua <ACE restock_director.lua> <stonehearth_expanded_ace_server.lua>
local RD_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local RD_SRC, MOD_SRC = read(RD_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, listeners = {}, loop = {}, timers = {}, now = 1000, unreach = {}, ev = {}, live = {} }
local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function timer_obj(fn) local t = { fn = fn, alive = true }; function t:destroy() self.alive = false; self.fn = nil end; return t end
local NEXT_ID = 500
local LOC = { x = 0, y = 0, z = 0 }
function LOC:distance_to_squared() return 4 end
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
function PQ:top() local x = self.items[#self.items]; return x and x[2] end

_G.class = class
_G._radiant = {
   csg = { Point3 = setmetatable({}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end }) },
   sim = { topology = { are_connected = function(a, b) return not (W.unreach[a] or W.unreach[b]) end },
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
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d)
               if k == 'mods.stonehearth.stonehearth_expanded_restock_probe' and W.mode ~= nil then return W.mode end
               if k == 'mods.stonehearth.stonehearth_expanded_restock_probe_sample' and W.sample ~= nil then return W.sample end
               -- on by default since 2026-11-22 and wrapping the same director (take_errand_to_consider,
               -- mark_errand_failed, the shared caches): off, so the probe is compared with ACE's director alone
               if k == 'mods.stonehearth.stonehearth_expanded_restock_shared_cache' or k == 'mods.stonehearth.stonehearth_expanded_restock_watchdog_quiet'
                     or k == 'mods.stonehearth.stonehearth_expanded_restock_wake_on_space' then return 0 end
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
      trigger_async = function(src, ev, a, b)
         local t = W.ev[src] or {}
         W.ev[src] = t
         t[#t + 1] = ev .. ' ' .. tostring(a) .. ' ' .. tostring(b and b.id)
      end,
      trigger = function() end,
   },
   entities = { exists = function(e) return e ~= nil and e.valid end, exists_in_world = function(e) return e ~= nil and e.valid end,
                get_world_location = function() return LOC end, get_item_quality = function() return 1 end,
                create_entity = function() return entity() end, destroy_entity = function(e) e.valid = false end,
                get_player_id = function() return 'player_1' end, is_material = function() return false end,
                get_world_grid_location = function() return LOC end },
   terrain = { is_supported = function() return true end, place_entity_at_exact_location = function() end },
   gamestate = { now = function() return W.now * 1000 end },
   on_game_loop_once = function(_, fn) local t = timer_obj(fn); W.loop[#W.loop + 1] = t; return t end,
   set_realtime_interval = function(_, ms, fn) local t = timer_obj(fn); W.timers[#W.timers + 1] = t; return t end,
   get_realtime = function() return W.now end,
   size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
}
local constants = { inventory = { restock_director = { FAILED_ITEM_REQUEUE_SHORT_DELAY = '1m', FAILED_ITEM_REQUEUE_DELAY = '5m',
                      FAILED_ITEM_REQUEUE_BATCH_SIZE = 10, MAX_EXTRA_ITEMS = 4, ERRAND_CONSIDER_LEASE_DURATION_MS = 1000,
                      ITEM_RATING_CACHE_RESET_INTERVAL_SEC = 60, ERRAND_VALIDITY_CACHE_EXPIRY_SEC = 5, MIN_CONCURRENT_ERRAND_LIMIT = 2,
                      types = { RESTOCK = 'restock', INPUT_BIN = 'input_bin' } },
                    MAX_SIGNIFICANT_PATH_LENGTH = 64, MAX_COUNT_FOR_NOVEL_ITEMS = 2, MIN_COUNT_FOR_PLENTIFUL_ITEMS = 10 },
                    ai = { RESERVATION_LEASE_NAME = 'ai_reservation' } }
local WORKERS = {}
local TG = { get_workers = function() return WORKERS end, get_disabled_workers = function() return { [1] = true } end }
_G.stonehearth = {
   constants = { item_quality = { NORMAL = 1 } },
   ai = { filter_from_key = function(_, ns, key, fn) return fn end,
          create_spatial_cache = function() return { destroy = function() end } end,
          clear_fast_call_cache = function() end,
          fast_call_filter_fn = function(_, fn, e) return fn(e) end },
   calendar = { get_elapsed_time = function() return W.now end,
                set_timer = function(_, name, d, fn) local t = timer_obj(fn); W.timers[#W.timers + 1] = t; return t end,
                parse_duration = function() return 10800 end },
   catalog = { get_catalog_data = function() return { is_item = true } end },
   town = { get_town = function() return { get_task_group = function(_, name) assert(name == 'stonehearth:task_groups:restock'); return TG end } end },
}
local real_require = require
local function stub_require(p)
   if p == 'stonehearth.constants' then return constants end
   if p == 'stonehearth.components.material.material' then return function() return { get_id = function() return 1 end } end end
   if p == 'stonehearth.services.server.inventory.nearby_item_search' then return class() end
   return real_require(p)
end
local function load_rd(src)
   _G.require = stub_require
   local RD = assert(loadstring(src or RD_SRC, '@stonehearth_ace/services/server/inventory/restock_director.lua'))()
   _G.require = real_require
   RD._generate_next_errand = function() end                     -- stub: nothing to restock
   return RD
end
local function apply(RD, mode, sample)
   W.log, W.mode, W.sample = {}, mode, sample
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { require = function(p) if p == 'stonehearth.services.server.inventory.restock_director' then return RD end return nil end,
                    load_script = function() error('not stubbed') end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- world
local function storage()
   local s = entity()
   s.comps['stonehearth:storage'] = { get_filter = function() return nil end, is_public = function() return true end,
      get_type = function() return 'stockpile' end, get_ignore_restock = function() return false end,
      get_prioritize_restocking_high_quality = function() return false end, get_passed_items = function() return {} end }
   return s
end
local STORAGES = { storage(), storage(), storage() }
local inventory = { get_player_id = function() return 'player_1' end, get_item_tracker = function() return {} end,
   get_all_public_storage = function() local t = {} for _, s in ipairs(STORAGES) do t[s.id] = s end return t end,
   get_all_items = function() return {} end, container_for = function() return nil end,
   get_restock_director = function(_, type_id) return W.live[type_id] end }
local function predicate(storage_comp) return storage_comp ~= nil end
local HAULERS = { entity(), entity(), entity(), entity() }
for i, h in ipairs(HAULERS) do WORKERS[i] = h end
W.unreach[HAULERS[4]] = true                                       -- hauler 4 is in another topology region
local function fire_fullness(s, full)
   for _, l in ipairs(W.listeners) do if l.alive and l.src == s and l.ev == 'stonehearth:storage:fullness_changed' then l.fn(full) end end
end
local function lease() local l = { alive = true }; function l:destroy() self.alive = false end; return l end
local function new_director(RD)
   local d = RD(inventory, false, predicate)
   d._is_restockable_predicate = function() return true end       -- instance stubs (both directors alike)
   d._on_item_added = function() end
   d._rate_errand_for_entity_location = function(_, errand) return errand.id / 100 end
   return d
end
local function add_errand(d, id, item, st)
   d._errands[id] = { id = id, main_item = item, extra_items = {}, storage = st, item_location = LOC,
                      filter_fn = function() return true end, filter_key = d._storage_filters[st:get_id()],
                      storage_space_lease = lease(), score = 0.5 }
end
local function sig(d)
   local ids = {}
   for id in pairs(d._errands) do ids[#ids + 1] = id end
   table.sort(ids)
   local out = {}
   for _, id in ipairs(ids) do
      local e = d._errands[id]
      out[#out + 1] = id .. ':' .. (e.executor and e.executor.id or '-') .. ':' .. tostring(e.lease_expiry)
            .. (e.should_restock_listeners and ':L' or '')
   end
   local failed = {}
   for id in pairs(d._failed_items) do failed[#failed + 1] = id end
   table.sort(failed)
   return table.concat(out, ' ') .. ' | failed ' .. table.concat(failed, ',') .. ' | ev ' .. table.concat(W.ev[d] or {}, ';')
end

-- A
local RD0 = load_rd()
local names = { 'take_errand_to_consider', 'give_up_on_errand', 'mark_errand_failed', 'try_start_errand', 'finish_errand',
                '_on_errand_failed', '_get_max_errands', '_are_reachable' }
local before = {}
for _, n in ipairs(names) do before[n] = RD0[n] end
apply(RD0, nil)
expect(has('restock_probe: NOT applied (off (diagnostic, opt-in: mods.stonehearth.stonehearth_expanded_restock_probe = 1))'), 'A: off by default')
for _, n in ipairs(names) do expect(RD0[n] == before[n], 'A: ' .. n .. ' untouched') end
print('A ok')

-- B
local RDS = load_rd()
local RDP = load_rd()
apply(RDP, 1, 3)
expect(has('restock_probe: applied') and has('restock_probe: on (1 in 3 considers without an errand'), 'B: applied')
local ops_run = { take = 0, got = 0, start = 0, give = 0, finish = 0, mark = 0, full = 0 }
for seed = 1, 300 do
   local s = seed
   local function rnd(n) s = (s * 16807) % 2147483647; return s % n + 1 end
   W.ev = {}
   local ds, dp = new_director(RDS), new_director(RDP)
   W.live.restock = dp
   local next_id = 1
   local function both_add()
      local item = entity()
      if rnd(6) == 1 then W.unreach[item] = true end               -- an item cut off from its storage: invalid at consider
      local st = STORAGES[rnd(3)]
      add_errand(ds, next_id, item, st)
      add_errand(dp, next_id, item, st)
      next_id = next_id + 1
   end
   for _ = 1, 3 do both_add() end
   for step = 1, 60 do
      local op = rnd(10)
      local h = HAULERS[rnd(4)]
      local id = rnd(next_id)
      local a, b
      if op <= 3 then
         ops_run.take = ops_run.take + 1
         local i1, e1, s1 = ds:take_errand_to_consider(h)
         local i2, e2, s2 = dp:take_errand_to_consider(h)
         a, b = tostring(i1) .. ' ' .. tostring(e1 and e1.id) .. ' ' .. tostring(s1), tostring(i2) .. ' ' .. tostring(e2 and e2.id) .. ' ' .. tostring(s2)
         if i1 then ops_run.got = ops_run.got + 1 end
      elseif op == 4 then
         ops_run.start = ops_run.start + 1
         a, b = tostring(ds:try_start_errand(h, id)), tostring(dp:try_start_errand(h, id))
      elseif op == 5 then
         ops_run.give = ops_run.give + 1
         a, b = tostring((ds:give_up_on_errand(h, id))), tostring((dp:give_up_on_errand(h, id)))
      elseif op == 6 then
         ops_run.finish = ops_run.finish + 1
         a, b = tostring((ds:finish_errand(h, id))), tostring((dp:finish_errand(h, id)))
      elseif op == 7 then
         ops_run.mark = ops_run.mark + 1
         if rnd(2) == 1 then                                        -- a started errand with should_restock listeners
            if ds._errands[id] then ds._errands[id].should_restock_listeners = {} end
            if dp._errands[id] then dp._errands[id].should_restock_listeners = {} end
         end
         a, b = tostring((ds:mark_errand_failed(id))), tostring((dp:mark_errand_failed(id)))
      elseif op == 8 then
         ops_run.full = ops_run.full + 1
         fire_fullness(STORAGES[rnd(3)], rnd(2) == 1)
         a, b = '', ''
      elseif op == 9 then
         W.now = W.now + rnd(3) * 0.6                               -- leases (1 s) expire
         a, b = '', ''
      else
         both_add()
         a, b = '', ''
      end
      expect(a == b, 'B: same result (seed ' .. seed .. ' step ' .. step .. ' op ' .. op .. '): ' .. a .. ' vs ' .. b)
      local sa, sb = sig(ds), sig(dp)
      expect(sa == sb, 'B: same state (seed ' .. seed .. ' step ' .. step .. ' op ' .. op .. ')\n  plain:  ' .. sa .. '\n  probed: ' .. sb)
   end
   for _, l in ipairs(W.listeners) do l:destroy() end
   W.listeners = {}
end
expect(ops_run.got > 500 and ops_run.start > 500 and ops_run.finish > 500 and ops_run.mark > 500, 'B: the sequences exercise every call')
expect(not has('probe error'), 'B: no probe errors')
print(string.format('B ok: %d takes (%d with an errand), %d starts, %d give-ups, %d finishes, %d marks, %d fullness events; identical',
      ops_run.take, ops_run.got, ops_run.start, ops_run.give, ops_run.finish, ops_run.mark, ops_run.full))

-- C
local RDC = load_rd()
apply(RDC, 1, 1)
W.ev, W.unreach = {}, { [HAULERS[4]] = true }
local d = new_director(RDC)
W.live.restock = d
local I = { entity(), entity(), entity(), entity(), entity() }
add_errand(d, 1, I[1], STORAGES[1])
add_errand(d, 2, I[2], STORAGES[2])
add_errand(d, 3, I[3], STORAGES[3])
local h1, h2, h3, h4 = HAULERS[1], HAULERS[2], HAULERS[3], HAULERS[4]
W.now = 2000
expect(d:take_errand_to_consider(h1) == 3, 'C: h1 takes errand 3 (best score)')
expect(d:take_errand_to_consider(h2) == 2, 'C: h2 takes errand 2')
expect(d:take_errand_to_consider(h3) == 1, 'C: h3 takes errand 1')
expect(d:take_errand_to_consider(h4) == nil, 'C: h4 gets none (1-3 leased in thought)')
W.now = 2000.02
expect(d:try_start_errand(h1, 3) == true, 'C: h1 starts 3 (0.02 s after its take)')
W.now = 2000.3
d:give_up_on_errand(h2, 2)                                        -- in thought, 0.3 s after the take
d:give_up_on_errand(h4, 1)                                        -- h4 does not hold 1: not held
W.now = 2003
expect(d:try_start_errand(h2, 3) == false, 'C: h2 refused (h1 started 3)')
expect(d:take_errand_to_consider(h4) == nil, 'C: h4 none: 3 started; 1 (lease expired) and 2 (given up) unreachable for h4')
d:finish_errand(h1, 3)                                             -- success
d:finish_errand(h1, 3)                                             -- gone already: ACE returns, not counted
d._errands[1].should_restock_listeners = {}
d:mark_errand_failed(1)                                            -- restock cancelled
add_errand(d, 4, I[4], STORAGES[1])
expect(d:take_errand_to_consider(h3) == 4, 'C: h3 takes 4')       -- (2 is open as well; 4 has the higher score)
d:mark_errand_failed(4)                                            -- consider timeout (in thought)
add_errand(d, 5, I[5], STORAGES[2])
W.unreach[I[5]] = true                                             -- item 5 cut off: invalid at consider
expect(d:take_errand_to_consider(h3) == 2, 'C: h3 takes 2; 5 failed as invalid')
add_errand(d, 6, entity(), STORAGES[3])
fire_fullness(STORAGES[3], true)                                   -- storage 3 full: errand 6 fails (other)
d:give_up_on_errand(h3, 2)                                        -- in thought, 0 s after its take
W.live.restock = nil                                               -- rebooted (ACE's watchdog replaced it)
expect(d:take_errand_to_consider(h1) == 2, 'C: h1 takes 2 on the old director')
d:give_up_on_errand(h1, 2)
W.live.restock = d
W.now = 2030
W.log = {}
stonehearth_expanded_ace._restock_probe_report()
local line = has('restock_probe: RESTOCK player_1, last')
expect(line, 'C: live report line')
for _, part in ipairs({
      'consider 7 (errand 5, none 2: no errands 0; 1 in 1 checked, 2 calls: errands leased in thought 3 / started 1, unreachable 2, open 0)',
      'takers 3', 'start 1 ok / 1 refused (since take <0.05 s 1, <0.5 s 0, <5 s 0, <50 s 0, more 0)',
      'gave up 2 in thought (since take <0.05 s 1, <0.5 s 1, <5 s 0, <50 s 0, more 0) / 0 after start / 1 not held',
      'finished 1', 'failed: invalid 1, consider timeout 1, restock cancelled 1, other 1',
      'errands now 1 (untaken 1, oldest untaken first seen 0 s ago), cap 3 (restock workers 4, haul off 1)',
      'total finished 1, started 1' }) do
   expect(line:find(part, 1, true), 'C: report has "' .. part .. '"\n  line: ' .. line)
end
local old = has('restock_probe: RESTOCK player_1 old, last')
expect(old and old:find('consider 1 (errand 1, none 0', 1, true) and old:find('gave up 1 in thought', 1, true)
      and old:find('not live', 1, true), 'C: old line: ' .. tostring(old))
W.log = {}
W.now = 2400
stonehearth_expanded_ace._restock_probe_scan()
stonehearth_expanded_ace._restock_probe_report()
line = has('restock_probe: RESTOCK player_1, last 370 s')
expect(line and line:find('consider 0 (errand 0', 1, true) and line:find('oldest untaken first seen 370 s ago', 1, true)
      and line:find('total finished 1, started 1', 1, true), 'C: the next window starts at 0, totals and ages kept: ' .. tostring(line))
expect(not has('probe error'), 'C: no probe errors')
for _, l in ipairs(W.listeners) do l:destroy() end
print('C ok')

-- D
local RDm = load_rd('\n' .. RD_SRC)
local tm = RDm.take_errand_to_consider
apply(RDm, 1)
expect(has('restock_probe: NOT applied (RestockDirector is not the ACE 0.9.6.21b one') and RDm.take_errand_to_consider == tm, 'D: moved -> not applied')
print('D ok')
print('PASS')

-- Offline test for the nearby_search_early_finish guards (opt-in; our finding under catalogue C11, not the other mod's fix):
-- stonehearth_expanded_ace PATCH 37 on ACE 0.9.6.21b's nearby_item_search.lua (on top of PATCH 5's __init wrapper; the REAL
-- ACE restock_director.lua is loaded so PATCH 5 applies) and its stock twin in stonehearth_expanded_bugfix on the stock 1.1.0.949 file.
-- Uses the real stock components/item_finder/item_search.lua and the real NearbyItemSearch, with a fake native item
-- finder that answers during start() (items found, ran out) or later, one answer per step. (The engine's finder never
-- answers during start(), it only schedules its work: those answers exercise the guard's safety net, whose count stays 0
-- in game; the own-storage and out-of-the-world cases are the ones the game has.) Then:
--  A. ACE: on by default, at 0 not applied; stock: off by default, not applied
--  B. 3,000 random searches (source in / out of the world, a storage itself or not, items found during start or later,
--     finders that run out during start or later or never, max results 1-4, covered / rejected items, ACE ratings, the
--     timeout or the director's destroy at a random step), each run with the guard off and on with the same answers:
--     the done callback comes once, at the same step, with the same results. On: after the search ended (done or
--     destroyed) no item finder and no timeout is alive at any step, no item finder is made, and the result list the
--     callback got never changes. Off: the leftovers, the item finders made after the end and the late additions to
--     the result list happen (counted, must occur), and the guard's counters are non-zero exactly in those searches
--  C. moved / the other file (ACE under the stock guard) / ACE's __init replaced: not applied; the other mod (stock): applied; ACE without
--     PATCH 5 (no restock director): applied on ACE's own __init
--  C2. another mod loaded first (stand-ins for the twins): the twin's slot taken back, the chain kept under ours
-- Usage: luarun.exe <lua dll> nearby_search_early_finish_test.lua ace <stock item_search.lua> <ACE nearby_item_search.lua>
--          <stonehearth_expanded_ace_server.lua> <ACE restock_director.lua>
--        luarun.exe <lua dll> nearby_search_early_finish_test.lua stock <stock item_search.lua> <stock nearby_item_search.lua>
--          <stonehearth_expanded_bugfix_server.lua> <ACE nearby_item_search.lua>
local MODE, IS_PATH, NIS_PATH, MOD_PATH, EXTRA_PATH = arg[1], arg[2], arg[3], arg[4], arg[5]
local ACE = MODE == 'ace'
assert(ACE or MODE == 'stock', 'first argument: ace or stock')
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local IS_SRC, NIS_SRC, MOD_SRC, EXTRA_SRC = read(IS_PATH), read(NIS_PATH), read(MOD_PATH), read(EXTRA_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local NIS_NAME = ACE and '@stonehearth_ace/services/server/inventory/nearby_item_search.lua' or '@stonehearth/services/server/inventory/nearby_item_search.lua'
local SWITCH = ACE and 'mods.stonehearth.stonehearth_expanded_nearby_search_early_finish' or 'mods.stonehearth_expanded_bugfix.nearby_search_early_finish'
local TAG = ACE and 'stonehearth_expanded_ace' or 'stonehearth_expanded_bugfix'

local W = { log = {}, ents = {}, finders = {}, now = 1000, loop = {} }
local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function timer_obj(fn) local t = { fn = fn, alive = true }; function t:destroy() self.alive = false end; return t end
local NEXT_ID = 1000
local function entity(loc)
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, valid = true, comps = {}, loc = loc }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_component(n) return self.comps[n] end
   W.ents[e.id] = e
   return e
end

-- the fake native item finder: answers from the scenario's plan for its kind (ground filter or storage filter); the
-- answers marked sync at the front of the plan come during start(), the rest one per driver step
local function deliver(f)
   local ev = table.remove(f.queue, 1)
   if ev.type == 'found' then f.found(ev.item) else f.exhausted() end
end
local function create_item_finder(src, _, _, filter_key)
   local f = { alive = true, filter_key = filter_key }
   function f:set_source() return self end
   function f:set_should_sort() return self end
   function f:set_max_distance() return self end
   function f:get_start_location() return src.loc end
   function f:set_found_cb(cb) self.found = cb; return self end
   function f:set_exhausted_cb(cb) self.exhausted = cb; return self end
   function f:set_reappraise_cb() return self end
   function f:start()
      local plan = W.plan[self.filter_key == W.ground_key and 'ground' or 'storage']
      self.queue = {}
      for i, ev in ipairs(plan) do self.queue[i] = ev end
      while self.alive and self.queue[1] and self.queue[1].sync do deliver(self) end
      return self
   end
   function f:destroy() self.alive = false end
   W.finders[#W.finders + 1] = f
   if W.ended then W.late_created = W.late_created + 1 end
   return f
end

local PQ = class()
function PQ:__init() self.items = {} end
function PQ:push(p, v) self.items[#self.items + 1] = { p, v } end
function PQ:get_size() return #self.items end
_G.class = class
_G._radiant = {
   csg = { Point3 = setmetatable({}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end }) },
   sim = { topology = { are_connected = function() return true end },
           create_item_filter_finder = function() local f = {}; function f:set_added_cb() return self end; function f:set_reappraise_cb() return self end; function f:start() return self end; function f:destroy() end; return f end,
           create_item_finder = create_item_finder },
   queue = { PriorityQueue = PQ },
}
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) local v = W.config and W.config[k]; if v == nil then return d end return v end },
   events = { listen = function(src, ev, a, b)
                 if src == radiant and (ev == 'stonehearth_ace:server:required_loaded' or ev == 'radiant:required_loaded') then W.apply_fns[#W.apply_fns + 1] = function() (b or a)(a) end end
                 return { destroy = function() end } end,
              trigger_async = function() end, trigger = function() end },
   entities = { exists = function(e) return e ~= nil and e.valid end, get_entity = function(id) return W.ents[id] end,
                get_world_location = function(e) return e and e.loc end, get_world_grid_location = function(e) return e and e.loc end,
                get_item_quality = function() return 1 end, get_player_id = function() return 'player_1' end },
   terrain = { is_supported = function() return true end, place_entity_at_exact_location = function() end },
   shallow_copy = function(t) local c = {} for k, v in pairs(t) do c[k] = v end return c end,
   size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
   gamestate = { now = function() return W.now * 1000 end },
   on_game_loop_once = function(name, fn) W.loop[#W.loop + 1] = { name = name, fn = fn }; return timer_obj(fn) end,
   set_realtime_interval = function(_, _, fn) return timer_obj(fn) end,
   get_realtime = function() return W.now end,
}
local constants = { inventory = { restock_director = { FAILED_ITEM_REQUEUE_SHORT_DELAY = '1m', FAILED_ITEM_REQUEUE_DELAY = '5m',
                      FAILED_ITEM_REQUEUE_BATCH_SIZE = 10, MAX_EXTRA_ITEMS = 4, ERRAND_CONSIDER_LEASE_DURATION_MS = 1000,
                      ITEM_RATING_CACHE_RESET_INTERVAL_SEC = 60, ERRAND_VALIDITY_CACHE_EXPIRY_SEC = 5, MIN_CONCURRENT_ERRAND_LIMIT = 2 },
                    MAX_SIGNIFICANT_PATH_LENGTH = 64, MAX_COUNT_FOR_NOVEL_ITEMS = 2, MIN_COUNT_FOR_PLENTIFUL_ITEMS = 10 },
                    ai = { RESERVATION_LEASE_NAME = 'ai_reservation' } }
_G.stonehearth = {
   constants = { item_quality = { NORMAL = 1 } },
   ai = { filter_from_key = function(_, ns, key, fn) return fn end, create_spatial_cache = function() return { destroy = function() end } end,
          fast_call_filter_fn = function(_, fn, e) return fn(e) end, can_acquire_ai_lease = function() return true end },
   catalog = { get_catalog_data = function() return { is_item = true } end },
   town = { get_town = function() return { get_task_group = function() return { get_workers = function() return { 1, 2, 3 } end, get_disabled_workers = function() return {} end } end } end },
   calendar = { get_elapsed_time = function() return W.now end,
                set_timer = function(_, name, d, fn) local t = timer_obj(fn); W.timer = t; return t end,
                parse_duration = function() return 10800 end },
}

-- one class set: the real ItemSearch, the real NearbyItemSearch (and in ACE mode the real ACE restock director), then
-- the mod applied with the guard off / on. Returns NIS and the guard's counters (nil when off).
local real_require = require
local function load_set(opts)
   opts = opts or {}
   local IS, NIS, RD
   _G.require = function(p)
      if p == 'constants' or p == 'stonehearth.constants' then return constants end
      if p == 'stonehearth.components.item_finder.item_search' or p == 'components.item_finder.item_search' then return IS end
      if p == 'stonehearth.services.server.inventory.nearby_item_search' then return NIS end
      if p == 'stonehearth.components.material.material' then return function() return { get_id = function() return 1 end } end end
      return real_require(p)
   end
   IS = assert(loadstring(IS_SRC, '@stonehearth/components/item_finder/item_search.lua'))()
   local nis_name = opts.nis_name or NIS_NAME
   NIS = assert(loadstring(opts.nis_src or NIS_SRC, nis_name))()
   if opts.init then NIS.__init = opts.init end
   if opts.pre then opts.pre(NIS) end
   if ACE and not opts.no_rd then
      RD = assert(loadstring(EXTRA_SRC, '@stonehearth_ace/services/server/inventory/restock_director.lua'))()
   end
   _G.require = real_require
   -- off: both guards are on by default since 2026-11-22, so off is set explicitly (ACE 0, the stock twin false); unset
   -- only with opts.default
   local off_value = nil
   if not opts.default then off_value = ACE and 0 or false end
   W.log, W.config = {}, { [SWITCH] = opts.on and (ACE and 1 or true) or off_value }
   _G.stonehearth_expanded_ace, _G.stonehearth_expanded_bugfix = nil, nil
   _G.aoc = opts.other_mod
   W.apply_fns = {}
   W.loop = {}
   radiant.mods = { require = function(p)
      if p == 'stonehearth.services.server.inventory.restock_director' then return RD end
      if p == 'stonehearth.services.server.inventory.nearby_item_search' then return NIS end
      if p == 'stonehearth.constants' then return constants end
      return nil
   end, load_script = function(p) error('not stubbed: ' .. tostring(p)) end }
   assert(loadstring(MOD_SRC, ACE and '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua' or '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, fn in ipairs(W.apply_fns) do fn() end
   if opts.post then opts.post(NIS) end
   local g = ACE and stonehearth_expanded_ace or stonehearth_expanded_bugfix
   return NIS, g._nearby_search_early_finish, W.log
end
local function has(log, s) for _, l in ipairs(log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m, log) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(log or W.log, ' / '), 2) end end

local function storage(items)
   local s = { items = items }
   function s:is_public() return true end
   function s:is_empty() return #self.items == 0 end
   function s:get_items() local t = {} for _, it in ipairs(self.items) do t[it.id] = it end return t end
   function s:eval_best_passing_item(filter_fn, cb)
      for _, it in ipairs(self.items) do if filter_fn(it) and cb(it.id, it) then return it end end
   end
   return s
end

-- a scenario, built the same way (same entity ids) for each run
local NOSYNC = false                                -- B2: the engine's finder (never answers during start())
local function scenario(seed)
   local s = seed
   local function rnd(k) s = (s * 16807) % 2147483647; return s % k + 1 end
   NEXT_ID, W.ents = 1000, {}
   local sc = {}
   sc.src = entity(rnd(10) > 1 and { x = 0, y = 0, z = 0 } or nil)
   local items = {}
   for i = 1, 8 do
      local it = entity({ x = i, y = 0, z = 0 })
      it.match, it.ok = rnd(5) > 1, rnd(7) > 1
      local r = rnd(5)
      it.rating = (r <= 3 and nil) or (r == 4 and 1.5) or (rnd(9) / 10)
      items[i] = it
   end
   sc.excl = {}
   for _, it in ipairs(items) do if rnd(10) == 1 then sc.excl[it.id] = true end end
   local function some()
      local t = {}
      for _, it in ipairs(items) do if rnd(3) == 1 then t[#t + 1] = it end end
      return t
   end
   if rnd(5) <= 2 then sc.src.comps['stonehearth:storage'] = storage(some()) end
   local sync = rnd(3) > 1 and not NOSYNC           -- answers at the front come during start()
   local g = {}
   for _, i in ipairs({ rnd(8), rnd(8), rnd(8), rnd(8), rnd(8), rnd(8) }) do
      if items[i].match then g[#g + 1] = { type = 'found', item = items[i], sync = sync and rnd(3) > 1 } end
   end
   if rnd(5) > 1 then g[#g + 1] = { type = 'exhausted', sync = sync and rnd(2) == 1 } end
   local st = {}
   for _ = 1, rnd(4) - 1 do
      local c = entity({ x = 9, y = 0, z = rnd(5) })
      c.comps['stonehearth:storage'] = storage(some())
      st[#st + 1] = { type = 'found', item = c, sync = rnd(2) == 1 and not NOSYNC }
   end
   if rnd(5) > 1 then st[#st + 1] = { type = 'exhausted', sync = rnd(2) == 1 and not NOSYNC } end
   sc.plan = { ground = g, storage = st }
   sc.max = rnd(4)
   sc.timeout_step = rnd(3) == 1 and rnd(15) or nil
   sc.destroy_step = rnd(12) == 1 and rnd(15) or nil
   sc.event_seed = rnd(100000)
   sc.filter = function(item) return item.match end
   sc.incl = function(item) return item.ok end
   sc.rating = function(item) return item.rating end
   return sc
end
local function ids(t) local o = {} for i = 1, #t do o[i] = t[i] and t[i].id or 'nil' end return table.concat(o, ',') end

-- one run: construct, then one answer (or the timeout / destroy) per step; leaks are looked at between steps
local function run(NIS, seed)
   local sc = scenario(seed)
   W.finders, W.timer, W.ended, W.late_created, W.plan = {}, nil, false, 0, sc.plan
   W.ground_key = tostring(sc.filter)
   local r = { calls = 0, leak = false, grew = false }
   local nis
   local function boundary()
      if not W.ended then return end
      for _, f in ipairs(W.finders) do if f.alive then r.leak = true end end
      local t = nis and rawget(nis, '_timeout_timer')
      if t and t.alive then r.leak = true end
      if r.ref and #r.ref ~= r.n then r.grew = true end
   end
   W.step = 0
   nis = NIS('player_1', sc.src, sc.filter, sc.incl, sc.excl, sc.max, function(res)
      r.calls = r.calls + 1
      r.step, r.snap, r.ref, r.n = W.step, ids(res), res, #res
      W.ended = true
   end, ACE and sc.rating or nil)
   boundary()
   local es = sc.event_seed
   local function ernd(k) es = (es * 16807) % 2147483647; return es % k + 1 end
   for step = 1, 40 do
      W.step = step
      if sc.destroy_step == step then
         W.ended = true
         nis:destroy()
      elseif sc.timeout_step == step and W.timer and W.timer.alive then
         W.timer.alive = false
         W.timer.fn()
      else
         local cand = {}
         for _, f in ipairs(W.finders) do if f.alive and f.queue and f.queue[1] then cand[#cand + 1] = f end end
         if #cand == 0 and not (sc.timeout_step and sc.timeout_step > step) and not (sc.destroy_step and sc.destroy_step > step) then
            break
         end
         if #cand > 0 then deliver(cand[ernd(#cand)]) end
      end
      boundary()
   end
   r.late_created = W.late_created
   return r
end

-- A
do
   local _, nd, logd = load_set({ default = true })
   expect(nd ~= nil and has(logd, 'nearby_search_early_finish: applied'), 'A: applied by default', logd)
end
local _, n0, log0 = load_set()
if ACE then
   expect(n0 == nil and has(log0, 'nearby_search_early_finish: NOT applied (off (' .. SWITCH .. ' = 0; default 1)'), 'A: off with 0', log0)
else
   expect(n0 == nil and has(log0, 'nearby_search_early_finish: NOT applied (off (' .. SWITCH .. ' = false; default true)'), 'A: off with false', log0)
end
if ACE then expect(has(log0, 'restock_cache_leak: applied'), 'A: PATCH 5 applied (its __init wrapper is under test too)', log0) end

-- B
local NIS_OFF = load_set({ on = false })
local NIS_ON, N, log_on = load_set({ on = true })
expect(N ~= nil and has(log_on, TAG .. ': nearby_search_early_finish: applied'), 'B: applied', log_on)
if ACE then expect(has(log_on, 'restock_cache_leak: applied'), 'B: with PATCH 5', log_on) end
local tally = { done = 0, leak = 0, late = 0, grew = 0, counted = 0, ended_in_ctor = 0 }
for seed = 1, 3000 do
   local before = N.late + N.skipped + N.timers
   local a = run(NIS_OFF, seed * 7919)
   local b = run(NIS_ON, seed * 7919)
   local d = N.late + N.skipped + N.timers - before
   expect(a.calls <= 1 and a.calls == b.calls and a.step == b.step and a.snap == b.snap,
         string.format('B: seed %d: the same done callback (off: %d calls step %s [%s]; on: %d calls step %s [%s])',
               seed, a.calls, tostring(a.step), tostring(a.snap), b.calls, tostring(b.step), tostring(b.snap)), log_on)
   expect(not b.leak and not b.grew and b.late_created == 0,
         string.format('B: seed %d: on: nothing alive after the end, no late item finder, no late result (leak %s, grew %s, late %d)',
               seed, tostring(b.leak), tostring(b.grew), b.late_created), log_on)
   local off_bug = a.leak or a.late_created > 0
   expect((d > 0) == off_bug, string.format('B: seed %d: counters %d <-> off leftovers %s / late item finders %d', seed, d, tostring(a.leak), a.late_created), log_on)
   if a.calls == 1 then tally.done = tally.done + 1 end
   if a.step == 0 then tally.ended_in_ctor = tally.ended_in_ctor + 1 end
   if a.leak then tally.leak = tally.leak + 1 end
   if a.late_created > 0 then tally.late = tally.late + 1 end
   if a.grew then tally.grew = tally.grew + 1 end
   if d > 0 then tally.counted = tally.counted + 1 end
end
expect(tally.done > 1500 and tally.ended_in_ctor > 300 and tally.leak > 200 and tally.late > 30 and tally.grew >= (ACE and 3 or 30),   -- ACE drops repeated items (_result_ids)
      string.format('B: coverage (%d done, %d ended in the constructor, off: %d with leftovers, %d with item finders made after the end, %d with late results)',
            tally.done, tally.ended_in_ctor, tally.leak, tally.late, tally.grew), log_on)
expect(N.searches == 3000 and N.late > 0 and N.skipped > 0 and N.timers > 0,
      string.format('B: counters (%d searches, %d late, %d skipped, %d timers)', N.searches, N.late, N.skipped, N.timers), log_on)
expect(has(log_on, 'nearby_search_early_finish: 1 nearby-item searches so far') or has(log_on, 'nearby-item searches so far'), 'B: counter line', log_on)
if ACE then expect(has(log_on, 'nearby_search_early_finish: patched code is running'), 'B: first-run line', log_on) end

-- B2: as the engine: no answer during start(). The own-storage and out-of-the-world cases still leave work behind off, and
-- the guard counts them; its "destroyed at once" count stays 0
NOSYNC = true
local late0, skipped0, timers0 = N.late, N.skipped, N.timers
local b2 = { leak = 0, late = 0 }
for seed = 1, 1500 do
   local before = N.late + N.skipped + N.timers
   local a = run(NIS_OFF, seed * 6007)
   local b = run(NIS_ON, seed * 6007)
   local d = N.late + N.skipped + N.timers - before
   expect(a.calls == b.calls and a.step == b.step and a.snap == b.snap, 'B2: seed ' .. seed .. ': the same done callback', log_on)
   expect(not b.leak and not b.grew and b.late_created == 0, 'B2: seed ' .. seed .. ': on: nothing left behind', log_on)
   expect((d > 0) == (a.leak or a.late_created > 0), 'B2: seed ' .. seed .. ': counted exactly where off leaves work behind', log_on)
   if a.leak then b2.leak = b2.leak + 1 end
   if a.late_created > 0 then b2.late = b2.late + 1 end
end
expect(N.late == late0 and N.skipped > skipped0 and N.timers > timers0 and b2.leak > 50 and b2.late > 10,
      string.format('B2: engine-like: %d destroyed at once (must be 0), %d not started, %d timeouts removed; off: %d left work behind, %d made an item search after the end',
            N.late - late0, N.skipped - skipped0, N.timers - timers0, b2.leak, b2.late), log_on)
B2_TEXT = string.format('engine-like: %d not started, %d timeouts removed, 0 destroyed at once', N.skipped - skipped0, N.timers - timers0)
NOSYNC = false

-- C
local _, nm, logm = load_set({ on = true, nis_src = '\n' .. NIS_SRC })
expect(nm == nil and has(logm, 'nearby_search_early_finish: NOT applied (NearbyItemSearch is not the ' .. (ACE and 'ACE 0.9.6.21b' or 'stock') .. ' one'), 'C: moved', logm)
if ACE then
   local _, nn, logn = load_set({ on = true, no_rd = true })
   expect(nn ~= nil and has(logn, 'restock_cache_leak: NOT applied') and has(logn, 'nearby_search_early_finish: applied'), 'C: without PATCH 5: applied on ACE\'s own __init', logn)
   local _, nr, logr = load_set({ on = true, init = function() end })
   expect(nr == nil and has(logr, 'restock_cache_leak: NOT applied') and has(logr, 'nearby_search_early_finish: NOT applied (NearbyItemSearch is not the ACE'), 'C: __init replaced', logr)
else
   local _, na, loga = load_set({ on = true, other_mod = {} })
   expect(na ~= nil and has(loga, 'nearby_search_early_finish: applied'), 'C: the other mod: applied (the other mod has no fix of this bug)', loga)
   local _, nx, logx = load_set({ on = true, nis_src = EXTRA_SRC, nis_name = '@stonehearth_ace/services/server/inventory/nearby_item_search.lua' })
   expect(nx == nil and has(logx, 'nearby_search_early_finish: NOT applied (NearbyItemSearch is not the stock one') and has(logx, 'ACE games: stonehearth_expanded_ace'), 'C: ACE file under the stock guard', logx)
end

-- C2 (2026-12-12): another mod loaded first (stand-ins: our own counting pass-throughs in chunks named like the other mod's files): the twin on
-- _exhausted_ground_item_finder, the twins on __init and _cleanup, the twin on destroy, the twins on _search.
-- Applied: the twin's slot holds ACE's lines again (the twin never called), the chain stays and runs under ours; 600 searches
-- as in B against the same chain with ours off: the same done callback, nothing left behind. Another mod on
-- _exhausted_ground_item_finder: not applied
if ACE then
   local function other_chain(NIS, calls)
      local function wrap(name, file)
         NIS[name] = assert(loadstring('local f, c, k = ...; return function(...) c[k] = (c[k] or 0) + 1; return f(...) end',
                                       '@aoc/patches/' .. file))(NIS[name], calls, file)
      end
      wrap('_exhausted_ground_item_finder', 'v1448_restock_done.lua')
      wrap('__init', 'v417_fix.lua'); wrap('__init', 'v334_searchowner.lua')
      wrap('destroy', 'v417_fix.lua')
      wrap('_search', 'v334_searchowner.lua'); wrap('_search', 'v832_sharedground.lua')
      wrap('_cleanup', 'v417_fix.lua'); wrap('_cleanup', 'v334_searchowner.lua')
   end
   local calls = {}
   local NIS_A, NA, loga = load_set({ on = true, other_mod = {}, pre = function(NIS) other_chain(NIS, calls) end })
   expect(NA ~= nil and has(loga, 'nearby_search_early_finish: applied') and has(loga, '; another mod loaded first: ACE\'s _exhausted_ground_item_finder put back in place of its fix of the same bug')
          and has(loga, '; over another mod\'s wrappers (another bug\'s fix, kept)'), 'C2: applied over the chain, the twin\'s slot taken', loga)
   local NIS_AOFF = load_set({ on = false, other_mod = {}, pre = function(NIS) other_chain(NIS, {}) end })
   local c2 = { leak = 0, counted = 0 }
   for seed = 1, 600 do
      local before = NA.late + NA.skipped + NA.timers
      local a = run(NIS_AOFF, seed * 104729)
      local b = run(NIS_A, seed * 104729)
      expect(a.calls == b.calls and a.step == b.step and a.snap == b.snap, 'C2: seed ' .. seed .. ': the same done callback', loga)
      expect(not b.leak and not b.grew and b.late_created == 0, 'C2: seed ' .. seed .. ': on: nothing left behind', loga)
      if a.leak or a.late_created > 0 then c2.leak = c2.leak + 1 end
      if NA.late + NA.skipped + NA.timers > before then c2.counted = c2.counted + 1 end
   end
   expect((calls['v1448_restock_done.lua'] or 0) == 0 and (calls['v832_sharedground.lua'] or 0) > 0
          and (calls['v334_searchowner.lua'] or 0) > 0 and (calls['v417_fix.lua'] or 0) > 0 and c2.leak > 20 and c2.counted == c2.leak,
          string.format('C2: the twin never called (%d), the chain runs under ours (the twin %d, the twin %d, the twin %d); off left work behind in %d, ours counted %d',
                calls['v1448_restock_done.lua'] or 0, calls['v832_sharedground.lua'] or 0, calls['v334_searchowner.lua'] or 0,
                calls['v417_fix.lua'] or 0, c2.leak, c2.counted), loga)
   local _, nx, logx = load_set({ on = true, other_mod = {}, pre = function(NIS)
         NIS._exhausted_ground_item_finder = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/nis.lua'))(NIS._exhausted_ground_item_finder)
      end })
   expect(nx == nil and has(logx, 'nearby_search_early_finish: NOT applied (NearbyItemSearch is not the ACE'), 'C2: another mod: not applied', logx)
   B2_TEXT = B2_TEXT .. string.format('; the other mod first: the twin taken, over the twins, %d of 600 searches left work behind off', c2.leak)
end

-- C3 (2026-12-12): ours first (the load order changes from boot to boot; the 03:17 in-game boot): the other mod's fix (a
-- stand-in put in after our apply) installs on ACE's lines after ours, the chain does not (the other mod's own checks skip it). At
-- the first game loop ours puts ACE's lines back in the twin's slot; then 200 searches as in B: the same done callback as
-- ACE's own, nothing left behind, the twin never called. Nothing in the slot at the loop: logged, slot left alone
if ACE then
   local calls3 = {}
   local function fire_loop()
      local fired = 0
      for _, l in ipairs(W.loop) do
         if tostring(l.name):find('nearby_search_early_finish', 1, true) then l.fn(); fired = fired + 1 end
      end
      return fired
   end
   local NIS_B, NB, logb = load_set({ on = true, other_mod = {}, post = function(NIS)
         NIS._exhausted_ground_item_finder = assert(loadstring('local f, c = ...; return function(...) c.n = (c.n or 0) + 1; return f(...) end',
                                                               '@aoc/patches/v1448_restock_done.lua'))(NIS._exhausted_ground_item_finder, calls3)
      end })
   expect(NB ~= nil and has(logb, 'nearby_search_early_finish: applied') and not has(logb, 'put back in place of its fix of the same bug'),
          'C3: applied, nothing taken at load', logb)
   expect(fire_loop() == 1 and has(logb, 'nearby_search_early_finish: with another mod\'s fix present: its fix installed after ours; ACE\'s _exhausted_ground_item_finder put back in its place'), 'C3: the first game loop took the twin\'s slot', logb)
   local NIS_BOFF = load_set({ on = false })
   for seed = 1, 200 do
      local a = run(NIS_BOFF, seed * 7919)
      local b = run(NIS_B, seed * 7919)
      expect(a.calls == b.calls and a.step == b.step and a.snap == b.snap, 'C3: seed ' .. seed .. ': the same done callback', logb)
      expect(not b.leak and not b.grew and b.late_created == 0, 'C3: seed ' .. seed .. ': on: nothing left behind', logb)
   end
   expect((calls3.n or 0) == 0, 'C3: the twin never called after the first game loop (' .. tostring(calls3.n) .. ' calls)', logb)
   local NIS_C, NC, logc = load_set({ on = true, other_mod = {} })
   local before = NIS_C._exhausted_ground_item_finder
   expect(fire_loop() == 1 and NIS_C._exhausted_ground_item_finder == before and has(logc, 'nearby_search_early_finish: with another mod\'s fix present: its fix is not in _exhausted_ground_item_finder'),
          'C3: no the twin at the first game loop: the slot left alone', logc)
   local _, ND, logd = load_set({ on = true })
   expect(#W.loop == 0 or fire_loop() == 0, 'C3: without the other mod no first-game-loop step', logd)
   B2_TEXT = B2_TEXT .. '; ours first: the twin installed after ours taken at the first game loop'
end

print(string.format('PASS %s (' .. B2_TEXT .. '; %d searches: %d ended in the constructor; off: %d left an item finder or timeout running, %d made item finders after the end, %d added late results; on: none, counted in %d)',
      MODE, 3000, tally.ended_in_ctor, tally.leak, tally.late, tally.grew, tally.counted))

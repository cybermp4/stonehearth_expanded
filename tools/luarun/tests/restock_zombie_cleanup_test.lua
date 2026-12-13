-- Offline test for stonehearth_expanded_ace restock_zombie_cleanup (PATCH 11; exact). Loads the REAL workshop ACE 0.9.6.21b
-- services/server/inventory/restock_director.lua with fake game services (inventory with 3 public storages, events,
-- timers, item finder, priority queues), then:
--  A. on by default (switch unset); = 0 / false / '0': not applied, destroy untouched
--  B. on: a director with one taken and one untaken errand is destroyed (as ACE's watchdog does): census line, not freed
--     while it has errands; the real fullness listener still fails its errand when a storage fills (ACE behaviour kept);
--     the taken errand finishing on the old director (ACE's finish_errand) sets its errand timer -> still not freed; once
--     the timer has run and no errand is left -> its 3 fullness listeners are removed, and it is garbage-collected
--     (weak table); firing fullness events afterwards reaches nothing (it had no errands to touch)
--  C. a director destroyed with no errands is freed at once
--  D. verify mode: nothing freed, idle directors watched; one that gets an errand again is logged as a VIOLATION
--  E. a moved ACE function: not applied
-- Errand generation (_generate_next_errand) is stubbed to "nothing to restock" so the timer's callback ends there.
-- Usage: luarun.exe <lua dll> restock_zombie_cleanup_test.lua <ACE restock_director.lua> <stonehearth_expanded_ace_server.lua>
local RD_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local RD_SRC, MOD_SRC = read(RD_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, listeners = {}, loop = {}, timers = {}, now = 1000 }
local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function timer_obj(fn) local t = { fn = fn, alive = true }; function t:destroy() self.alive = false; self.fn = nil end; return t end
local NEXT_ID = 500
local function entity(opts)
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, valid = true, comps = {} }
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
function PQ:pop() return table.remove(self.items) end
function PQ:top() local x = self.items[#self.items]; return x and x[2] end

_G.class = class
_G._radiant = {
   csg = { Point3 = setmetatable({}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end }) },
   sim = { topology = { are_connected = function() return true end },
           create_item_filter_finder = function(src, key)
              local f = { cbs = {} }
              function f:set_added_cb(cb) self.cbs.added = cb; return self end
              function f:set_reappraise_cb(cb) self.cbs.re = cb; return self end
              function f:start() return self end
              function f:destroy() self.cbs = nil end
              return f
           end },
   queue = { PriorityQueue = PQ },
}
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_restock_zombie_cleanup' and W.mode ~= nil then return W.mode end if k == 'mods.stonehearth.stonehearth_expanded_restock_shared_cache' and W.shared ~= nil then return W.shared end return d end },
   events = {
      listen = function(src, ev, a, b)
         local fn = b and function(...) return b(a, ...) end or a
         local l = { src = src, ev = ev, fn = fn, alive = true }
         function l:destroy() self.alive = false; self.fn = nil end
         W.listeners[#W.listeners + 1] = l
         if src == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = fn end
         return l
      end,
      trigger_async = function(src, ev, ...) W.async = (W.async or 0) + 1 end,
      trigger = function() end,
   },
   entities = { exists = function(e) return e ~= nil and e.valid end, exists_in_world = function(e) return e ~= nil and e.valid end,
                get_world_location = function() return { x = 0, y = 0, z = 0 } end, get_item_quality = function() return 1 end,
                create_entity = function() return entity() end, destroy_entity = function(e) e.valid = false end,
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
                      ITEM_RATING_CACHE_RESET_INTERVAL_SEC = 60, ERRAND_VALIDITY_CACHE_EXPIRY_SEC = 5, MIN_CONCURRENT_ERRAND_LIMIT = 2,
                      types = { RESTOCK = 'restock', INPUT_BIN = 'input_bin' } },
                    MAX_SIGNIFICANT_PATH_LENGTH = 64, MAX_COUNT_FOR_NOVEL_ITEMS = 2, MIN_COUNT_FOR_PLENTIFUL_ITEMS = 10 },
                    ai = { RESERVATION_LEASE_NAME = 'ai_reservation' } }
_G.stonehearth = {
   constants = { item_quality = { NORMAL = 1 } },
   ai = { filter_from_key = function(_, ns, key, fn) local k = ns .. '|' .. key; W.filters = W.filters or {}; if not W.filters[k] then W.filters[k] = fn end return W.filters[k] end,
          create_spatial_cache = function(_, fn) W.caches = W.caches or {}; if not W.caches[fn] then W.caches[fn] = true; W.n_caches = (W.n_caches or 0) + 1 end return { destroy = function() end } end,
          clear_fast_call_cache = function(_, fn) W.cleared = (W.cleared or 0) + 1 end,
          fast_call_filter_fn = function(_, fn, e) return fn(e) end },
   calendar = { get_elapsed_time = function() return W.now end, set_timer = function(_, name, d, fn) local t = timer_obj(fn); W.timers[#W.timers + 1] = t; return t end,
                parse_duration = function() return 10800 end },
   catalog = { get_catalog_data = function() return { is_item = true } end },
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
local function apply(RD, mode)
   W.log, W.mode = {}, mode
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { require = function(p) if p == 'stonehearth.services.server.inventory.restock_director' then return RD end return nil end,
                    load_script = function() error('not stubbed') end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function live_listeners(ev) local n = 0 for _, l in ipairs(W.listeners) do if l.alive and l.ev == ev then n = n + 1 end end return n end
local function run_loop() local q = W.loop; W.loop = {}; for _, t in ipairs(q) do if t.alive and t.fn then local fn = t.fn; t.fn = nil; fn() end end end

-- world: an inventory with 3 public storages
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
   get_all_items = function() return {} end, container_for = function() return nil end }
local function predicate(storage_comp) return storage_comp ~= nil end
local function fire_fullness(s, full)
   for _, l in ipairs(W.listeners) do if l.alive and l.src == s and l.ev == 'stonehearth:storage:fullness_changed' then l.fn(full) end end
end
local function lease() local l = { alive = true }; function l:destroy() self.alive = false end; return l end
local function errand(executor, st)
   local item = entity(); item.valid = false                     -- the item is gone: finish/fail skip its re-queue
   return { main_item = item, extra_items = {}, storage = st, executor = executor, storage_space_lease = lease() }
end

-- A
local RD0 = load_rd()
local d0 = RD0.destroy
apply(RD0, nil)
expect(has('restock_zombie_cleanup: applied') and RD0.destroy ~= d0, 'A: on by default')
for _, off in ipairs({ 0, false, '0' }) do
   local RDo = load_rd()
   local doff = RDo.destroy
   apply(RDo, off)
   expect(has('restock_zombie_cleanup: NOT applied (off (mods.stonehearth.stonehearth_expanded_restock_zombie_cleanup = 0; 1 on (default) / 2 verify))') and RDo.destroy == doff, 'A: off with ' .. tostring(off))
end
print('A ok')

-- B
local RD = load_rd()
apply(RD, 1)
expect(has('restock_zombie_cleanup: applied'), 'B: applied')
local probe = setmetatable({}, { __mode = 'v' })
do
   local dir = RD(inventory, false, predicate)
   expect(live_listeners('stonehearth:storage:fullness_changed') == 3, 'B: 3 fullness listeners')
   local worker = entity()
   local e_taken, e_untaken = errand(worker, STORAGES[1]), errand(nil, STORAGES[2])
   dir._errands[1], dir._errands[2] = e_taken, e_untaken
   dir:destroy()
   expect(has('RESTOCK director destroyed: errands 1 taken / 1 untaken') and has('fullness listeners 3'), 'B: census line')
   expect(live_listeners('stonehearth:storage:fullness_changed') == 3, 'B: not freed while it has errands')
   fire_fullness(STORAGES[2], true)                               -- ACE: a full storage fails the old director's errand
   expect(dir._errands[2] == nil and not e_untaken.storage_space_lease.alive, 'B: the fullness listener still fails errands')
   stonehearth_expanded_ace._restock_zombie_check()
   expect(live_listeners('stonehearth:storage:fullness_changed') == 3, 'B: errand timer pending -> not freed')
   run_loop()                                                     -- the errand timer runs (generation: nothing)
   dir:finish_errand(worker, 1)                                   -- the taken errand finishes on the old director
   expect(dir._errands[1] == nil and not e_taken.storage_space_lease.alive and dir._generate_on_next_frame_timer, 'B: ACE finish_errand on the old director')
   stonehearth_expanded_ace._restock_zombie_check()
   expect(live_listeners('stonehearth:storage:fullness_changed') == 3, 'B: still not freed (timer pending)')
   run_loop()
   stonehearth_expanded_ace._restock_zombie_check()
   expect(live_listeners('stonehearth:storage:fullness_changed') == 0, 'B: idle -> its 3 fullness listeners removed')
   probe[1] = dir
end
for i = 1, 3 do fire_fullness(STORAGES[i], true) end            -- reaches nothing now
for _ = 1, 3 do collectgarbage('collect') end
expect(probe[1] == nil, 'B: the old director was garbage-collected')
stonehearth_expanded_ace._restock_zombie_census()
expect(has('restock_zombie_cleanup: 1 reboots; old directors still in memory 0 (idle 0); freed 1 (3 listeners); 0 violations'), 'B: census')
print('B ok (kept while busy, ACE behaviour unchanged; freed and collected once idle)')

-- C
do
   local dir2 = RD(inventory, true, predicate)
   dir2:destroy()
end
expect(live_listeners('stonehearth:storage:fullness_changed') == 0, 'C: no errands -> freed at once')
print('C ok')

-- D
local RDv = load_rd()
apply(RDv, 2)
expect(has('restock_zombie_cleanup: verify mode on'), 'D: verify line')
local dv = RDv(inventory, false, predicate)
dv:destroy()
stonehearth_expanded_ace._restock_zombie_check()
expect(live_listeners('stonehearth:storage:fullness_changed') == 3, 'D: verify frees nothing')
dv._errands[7] = errand(nil, STORAGES[3])                        -- would be a bug in the idle rule
stonehearth_expanded_ace._restock_zombie_check()
expect(has('restock_zombie_cleanup: VIOLATION 1: old RESTOCK director became active again'), 'D: violation logged')
for _, l in ipairs(W.listeners) do l:destroy() end
print('D ok')

-- E
local RDm = load_rd('\n' .. RD_SRC)
local dm = RDm.destroy
apply(RDm, 1)
expect(has('restock_zombie_cleanup: NOT applied (RestockDirector is not the ACE 0.9.6.21b one') and RDm.destroy == dm, 'E: moved')
expect(has('differs: destroy, _on_storage_added, _on_storage_removed, _ensure_stopped, _mark_ready_to_generate_new_errands)'), 'E: the moved functions named')
print('E ok')

-- E2 (2026-12-12): another mod loaded first holds _on_storage_removed with the twin (a stand-in: our own pass-through in a chunk
-- named like the other mod's file): accepted; another mod's function there: not applied, named
do
   local RDa = load_rd()
   RDa._on_storage_removed = assert(loadstring('local f = ...; return function(self, ...) return f(self, ...) end',
         '@aoc/patches/v1021_wins.lua'))(RDa._on_storage_removed)
   local da = RDa.destroy
   apply(RDa, 1)
   expect(has('restock_zombie_cleanup: applied') and RDa.destroy ~= da
          and has('restock_zombie_cleanup: _on_storage_removed is another mod\'s copy (v1021_wins.lua): accepted'), 'E2: the twin accepted')
   local before = live_listeners('stonehearth:storage:fullness_changed')
   local dir3 = RDa(inventory, false, predicate)
   expect(live_listeners('stonehearth:storage:fullness_changed') == before + 3, 'E2: 3 fullness listeners')
   dir3:destroy()
   expect(live_listeners('stonehearth:storage:fullness_changed') == before, 'E2: no errands -> freed at once, over the twin')
   local RDx = load_rd()
   RDx._on_storage_removed = assert(loadstring('local f = ...; return function(self, ...) return f(self, ...) end',
         '@other_mod/restock.lua'))(RDx._on_storage_removed)
   local dx = RDx.destroy
   apply(RDx, 1)
   expect(has('NOT applied (RestockDirector is not the ACE 0.9.6.21b one (restock_director.lua:113-135, 366-401, 438-527; differs: _on_storage_removed)')
          and RDx.destroy == dx, 'E2: another mod\'s _on_storage_removed: not applied')
   for _, l in ipairs(W.listeners) do l:destroy() end
end
print('E2 ok')

-- E3 (2026-12-12): the other mod's game-session set: the twin on destroy (a stand-in: our own pass-through in a chunk named like the other mod's
-- file) and the twin on _on_storage_removed: applied; an idle old director is freed through the twin's destroy, and no
-- fast-call FRC is emptied (the twin hands the predicate to the next director); without the twin one is
do
   W.shared = 0                                                   -- PATCH 17 off: its shared key would skip the FRC anyway
   local RDa = load_rd()
   local mk = 'local f = ...; return function(self, ...) return f(self, ...) end'
   RDa.destroy = assert(loadstring(mk, '@aoc/patches/v167_share.lua'))(RDa.destroy)
   RDa._on_storage_removed = assert(loadstring(mk, '@aoc/patches/v1021_wins.lua'))(RDa._on_storage_removed)
   apply(RDa, 1)
   expect(has('restock_zombie_cleanup: applied') and has('restock_zombie_cleanup: destroy is another mod\'s wrapper (v167_share.lua): accepted'), 'E3: applied over the twins')
   local before, cleared = live_listeners('stonehearth:storage:fullness_changed'), W.cleared or 0
   local d = RDa(inventory, false, predicate)
   d:destroy()
   expect(live_listeners('stonehearth:storage:fullness_changed') == before and (W.cleared or 0) == cleared, 'E3: freed, no FRC emptied ('
          .. tostring((W.cleared or 0) - cleared) .. ')')
   local RDb = load_rd()
   apply(RDb, 1)
   local d2 = RDb(inventory, false, predicate)
   d2:destroy()
   expect((W.cleared or 0) == cleared + 1, 'E3: without the twin the old predicate\'s FRC is emptied (' .. tostring((W.cleared or 0) - cleared) .. ')')
   for _, l in ipairs(W.listeners) do l:destroy() end
   W.shared = nil
end
print('E3 ok')

-- E4 (2026-12-12; in game 04:04 with the other mod first the twin's destroy wrapper made PATCH 11 stand down): the other mod's fix (another
-- bug, stand-in) outermost on destroy over the twins on _on_storage_removed: applied; an idle old director is freed
-- through both wrappers; no fast-call FRC is emptied (the twin may sit under the twin)
do
   W.shared = 0
   local RDa = load_rd()
   local mk = 'local f = ...; return function(self, ...) return f(self, ...) end'
   RDa.destroy = assert(loadstring(mk, '@aoc/patches/v167_share.lua'))(RDa.destroy)
   RDa.destroy = assert(loadstring(mk, '@aoc/patches/v439_handoff.lua'))(RDa.destroy)
   RDa._on_storage_removed = assert(loadstring(mk, '@aoc/patches/v1021_wins.lua'))(RDa._on_storage_removed)
   apply(RDa, 1)
   expect(has('restock_zombie_cleanup: applied') and has('restock_zombie_cleanup: destroy is another mod\'s wrapper (v439_handoff.lua'), 'E4: applied over the twins')
   local before, cleared = live_listeners('stonehearth:storage:fullness_changed'), W.cleared or 0
   local d = RDa(inventory, false, predicate)
   d:destroy()
   expect(live_listeners('stonehearth:storage:fullness_changed') == before and (W.cleared or 0) == cleared, 'E4: freed, no FRC emptied ('
          .. tostring((W.cleared or 0) - cleared) .. ')')
   for _, l in ipairs(W.listeners) do l:destroy() end
   W.shared = nil
end
print('E4 ok')

-- F: PATCH 17 restock_shared_cache. Off: every director (a reboot = a new one) registers its own predicate and native
-- cache. On: directors of one (player, inventory, type) share one predicate and cache; RESTOCK and INPUT_BIN differ;
-- PATCH 11 does not empty a shared predicate's fast-call FRC (the live director uses it)
local function reboots(shared, n, pre)
   local R = load_rd()
   if pre then pre(R) end
   W.shared, W.filters, W.caches, W.n_caches, W.cleared = shared, {}, {}, 0, 0
   apply(R, 1)
   local preds = {}
   for i = 1, n do
      local d = R(inventory, false, predicate)
      preds[#preds + 1] = d._is_restockable_predicate
      d:destroy()                                                -- ACE's watchdog reboot; no errands -> freed at once
   end
   local bin = R(inventory, true, predicate)
   local bin_pred = bin._is_restockable_predicate
   bin:destroy()
   for _, l in ipairs(W.listeners) do l:destroy() end
   W.shared = nil
   return preds, bin_pred
end
local p_off, b_off = reboots(0, 4)                               -- PATCH 17 is on by default: off set explicitly
expect(W.n_caches == 5 and p_off[1] ~= p_off[2] and W.cleared == 5, 'F off: 4 + 1 directors, 5 caches, each own predicate, 5 FRCs emptied: ' .. tostring(W.n_caches) .. ' / ' .. tostring(W.cleared))
local p_on, b_on = reboots(1, 4)
expect(has('restock_shared_cache: applied') and has('restock_shared_cache: 1 restock directors started on a shared cache key (stonehearth_expanded_restock:player_1:RESTOCK:'), 'F on: install + key line')
expect(p_on[1] == p_on[2] and p_on[2] == p_on[4] and b_on ~= p_on[1], 'F on: one predicate per type')
expect(W.n_caches == 2, 'F on: 2 native caches (RESTOCK, INPUT_BIN) instead of 5: ' .. tostring(W.n_caches))
expect(W.cleared == 0, 'F on: shared FRC not emptied by PATCH 11')
print('F ok (off: a cache per reboot; on: one shared cache per type, FRC kept)')
-- F2 (2026-12-12): another mod loaded first: its fix wraps __init and destroy (stand-ins: our own pass-throughs in a chunk named
-- like the other mod's file): PATCH 17 applied (accepted), one predicate per type as above; another mod's __init: not applied
do
   local mk = 'local f = ...; return function(self, ...) return f(self, ...) end'
   local p_v, b_v = reboots(1, 4, function(R)
      R.__init = assert(loadstring(mk, '@aoc/patches/v167_share.lua'))(R.__init)
      R.destroy = assert(loadstring(mk, '@aoc/patches/v167_share.lua'))(R.destroy)
   end)
   expect(has('restock_shared_cache: applied') and has('restock_shared_cache: on (another mod loaded first: its fix of the same bug wraps RestockDirector.__init'), 'F2: applied over the twin')
   expect(p_v[1] == p_v[2] and p_v[2] == p_v[4] and b_v ~= p_v[1] and W.n_caches == 2, 'F2: one predicate per type, 2 caches (' .. tostring(W.n_caches) .. ')')
   reboots(1, 1, function(R) R.__init = assert(loadstring(mk, '@other_mod/rd.lua'))(R.__init) end)
   expect(has('restock_shared_cache: NOT applied (RestockDirector is not the ACE'), 'F2: another mod\'s __init: not applied')
end
print('F2 ok (over the other mod\'s fix)')
-- F3 (2026-12-12; in game 04:04 with the other mod first the twin's __init wrapper made PATCH 17 stand down): the other mod's fix handoff or
-- its fix rating cache (bugfixes.lua), each another bug (stand-ins), outermost on __init over the twin: applied, one predicate
-- per type as above
do
   local mk = 'local f = ...; return function(self, ...) return f(self, ...) end'
   for _, outer in ipairs({ { 'v439_handoff.lua', 'handoff (v439_handoff.lua)' }, { 'bugfixes.lua', 'rating cache (bugfixes.lua)' } }) do
      local p_v, b_v = reboots(1, 4, function(R)
         R.__init = assert(loadstring(mk, '@aoc/patches/v167_share.lua'))(R.__init)
         R.__init = assert(loadstring(mk, '@aoc/patches/' .. outer[1]))(R.__init)
         R.destroy = assert(loadstring(mk, '@aoc/patches/v439_handoff.lua'))(R.destroy)
      end)
      expect(has('restock_shared_cache: applied') and has('restock_shared_cache: on (another mod loaded first: its ' .. outer[2]), 'F3: applied over ' .. outer[1])
      expect(p_v[1] == p_v[2] and p_v[2] == p_v[4] and b_v ~= p_v[1] and W.n_caches == 2, 'F3: ' .. outer[1] .. ': one predicate per type, 2 caches ('
             .. tostring(W.n_caches) .. ')')
   end
end
print('F3 ok (over the other mod\'s fixes on __init)')
print('PASS')

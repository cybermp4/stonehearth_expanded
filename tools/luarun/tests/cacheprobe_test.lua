-- Offline test for mods\stonehearth_expanded_cacheprobe (spatial cache probe). Loads the REAL stock
--   stonehearth/services/server/ai/ai_service.lua (stonehearth.smod 1.1.0.949)
-- against a fake engine (_radiant.sim.create_spatial_cache / reconsider_entities record every call, FilterResultCache
-- stub, inventory with containers, real-time intervals) and drives the AiService methods the probe wraps.
--  1. Observes only: the same random op sequence (filter_from_key, create_spatial_cache, reconsider_entity with and
--     without parents / containers, reconsider listeners, game loops, time) runs in a world without and one with the
--     probe; the trace of everything the engine and the listeners see (native calls with their arguments, returned
--     filter functions and destructors, listener calls, errors) must be identical.
--  2. Counts: a scripted scenario with known answers (caches, use buckets, filters, namespaces, reconsidered entities,
--     reasons, checks pushed).
-- Usage: luarun.exe <lua dll> cacheprobe_test.lua <stonehearth dir> <stonehearth_expanded_cacheprobe_server.lua> [ops] [seed]
--   <stonehearth dir>: the extracted stonehearth.smod root (contains stonehearth\services\server\ai\ai_service.lua)
local SH, PROBE = arg[1], arg[2]
local OPS, SEED = tonumber(arg[3] or '20000'), tonumber(arg[4] or '11')
assert(SH and PROBE, 'usage: see header')
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local function read(p)
   local f = assert(io.open(p, 'rb'), p)
   local s = f:read('*a')
   f:close()
   return (s:gsub('\r', ''))
end
local AI_SRC = read(SH .. '/stonehearth/services/server/ai/ai_service.lua')
local PROBE_SRC = read(PROBE)
local real_require = require

local function make_rng(seed)
   local s = seed % 2147483647; if s <= 0 then s = s + 2147483646 end
   return function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
end

-- one world -----------------------------------------------------------------------------------------------------------
local W
local function new_world(with_probe)
   W = { trace = {}, log = {}, clock = 1000, timers = {}, fnid = {}, nfn = 0, entities = {} }
   local function T(s) W.trace[#W.trace + 1] = s end
   local function fid(fn)
      if fn == nil then return 'nil' end
      local id = W.fnid[fn]
      if not id then W.nfn = W.nfn + 1; id = 'F' .. W.nfn; W.fnid[fn] = id end
      return id
   end
   W.fid = fid
   local nolog = {}
   for _, k in ipairs({ 'spam', 'debug', 'detail', 'info', 'warning', 'error', 'write' }) do nolog[k] = function() end end
   nolog.set_prefix = function(self) return self end
   local function class()
      local c = {}
      c.__index = c
      return c
   end
   _G.stonehearth_expanded_cacheprobe = nil
   _G.radiant = {
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_config = function(_, d) return d end },
      class = class,
      lib = { Destructor = function(fn) return { destroy = fn } end },
      xpcall = function(fn) local ok, e = pcall(fn); if not ok then T('xpcall error ' .. tostring(e)) end end,
      entities = {
         get_player_id = function(e) return e.player end,
         get_parent = function(e) return e.parent end,
      },
      _root_entity_id = 1,
      get_realtime = function() return W.clock end,
      events = { listen = function(obj, ev, fn) if ev == 'radiant:required_loaded' then W.required_loaded = fn end end },
      on_game_loop_once = function(name, fn) W.loop_once = fn end,
      set_realtime_interval = function(name, ms, fn)
         local t = { next = W.clock + ms / 1000, ms = ms, fn = fn }
         W.timers[#W.timers + 1] = t
         return t
      end,
   }
   _G._radiant = {
      sim = {
         FilterResultCache = setmetatable({ INVALIDATE_ON_MOVE = 1, INVALIDATE_ON_PLAYER_ID_CHANGED = 2 }, { __call = function() return {} end }),
         create_spatial_cache = function(fn, key, desc) T('native create_spatial_cache ' .. fid(fn) .. ' ' .. tostring(desc)) end,
         reconsider_entities = function(t)
            local ids = {}
            for id, msg in pairs(t) do ids[#ids + 1] = string.format('%d:%s', id, tostring(msg.reason)) end
            table.sort(ids)
            T('native reconsider_entities ' .. table.concat(ids, ','))
         end,
      },
      ai = { CompoundAction = {} },
   }
   _G._radiant_ai_ALL_PLACEHOLDERS = {}
   local inv = { container_for = function(_, e) return e.container end }
   _G.stonehearth = { debug = false, inventory = { get_inventory = function(_, pid) return pid == 'p1' and inv or nil end } }
   require = function(name)
      if name == 'stonehearth.constants' then return { ai = { RESERVATION_LEASE_NAME = 'lease' } } end
      return {}
   end
   local AiService = assert(loadstring(AI_SRC, '@stonehearth/services/server/ai/ai_service.lua'))()
   require = real_require
   local ai = setmetatable({ _sv = {}, _single_entity_reconsider_callbacks = {}, _reconsidered_entities = {}, _reconsider_callbacks = {},
                             _next_reconsider_callback_id = 1 }, AiService)
   _G.stonehearth.ai = ai
   W.ai = ai
   if with_probe then
      assert(loadstring(PROBE_SRC, '@stonehearth_expanded_cacheprobe/stonehearth_expanded_cacheprobe_server.lua'))()
      W.required_loaded()
      W.loop_once()                                         -- the first game loop
   end
   -- entities: 30 items, some in containers of player p1, some with parents
   for i = 1, 40 do
      local e = { id = 100 + i, player = (i % 3 == 0) and 'p2' or 'p1' }
      function e:get_id() return self.id end
      function e:is_valid() return not self.dead end
      function e:get_component() return nil end
      W.entities[i] = e
   end
   for i = 1, 40 do
      local e = W.entities[i]
      if i % 4 == 0 then e.container = W.entities[(i % 7) + 1] end
      if i % 5 == 0 then e.parent = W.entities[(i % 9) + 1] end
   end
end
local function advance(sec)                                  -- fires the intervals in time order, at their own times
   local target = W.clock + sec
   while true do
      local first
      for _, t in ipairs(W.timers) do
         if t.next <= target and (not first or t.next < first.next) then first = t end
      end
      if not first then break end
      W.clock = first.next
      first.next = first.next + first.ms / 1000
      first.fn()
   end
   W.clock = target
end

-- 1. observes only -------------------------------------------------------------------------------------------------------
local NS = { 'stonehearth:pickup_item_with_uri', 'food_filter', 'stonehearth:fabricate_structure', 'stonehearth_ace:hunt', 'restock_director', 'stonehearth:craft_item' }
local function run_ops(with_probe, seed)
   new_world(with_probe)
   local rnd = make_rng(seed)
   local ai = W.ai
   local fns = {}
   local listeners = {}
   for i = 1, OPS do
      local op = rnd(100)
      if op <= 25 then
         local ns, key = NS[rnd(#NS)], 'k' .. rnd(12)
         local fn = ai:filter_from_key(ns, key, function(item) return item.id % 2 == 0 end)
         fns[#fns + 1] = fn
         W.trace[#W.trace + 1] = 'ffk ' .. ns .. ' ' .. key .. ' -> ' .. W.fid(fn)
      elseif op <= 45 and #fns > 0 then
         local fn = fns[rnd(#fns)]
         local d = ai:create_spatial_cache(fn, tostring(rnd(3)), 'desc' .. rnd(5))
         W.trace[#W.trace + 1] = 'csc ' .. W.fid(fn) .. ' -> ' .. type(d) .. ' ' .. type(d and d.destroy)
         if d then d:destroy() end
      elseif op <= 75 then
         local e = W.entities[rnd(40)]
         if rnd(20) == 1 then e.dead = true elseif rnd(20) == 1 then e.dead = nil end
         ai:reconsider_entity(e, 'reason' .. rnd(6), rnd(3) == 1)
      elseif op <= 80 then
         local n = #listeners + 1
         listeners[n] = ai:on_reconsider_entity('l' .. n, function(msg) W.trace[#W.trace + 1] = 'listener ' .. n .. ' ' .. msg.entity:get_id() end)
      elseif op <= 82 and #listeners > 0 then
         local k = rnd(#listeners)
         if listeners[k] then listeners[k]:destroy(); listeners[k] = false end
      elseif op <= 95 then
         ai:_on_game_loop()
      else
         advance(rnd(40))
      end
   end
   ai:_on_game_loop()
   return W.trace
end
local base = run_ops(false, SEED)
local probed = run_ops(true, SEED)
assert(#base == #probed, string.format('observes only: trace lengths differ (%d vs %d)', #base, #probed))
for i = 1, #base do
   if base[i] ~= probed[i] then error(string.format('observes only: trace differs at %d:\n  stock: %s\n  probe: %s', i, base[i], probed[i])) end
end
local errs = 0
for _, l in ipairs(W.log) do if l:find('probe error', 1, true) then errs = errs + 1 end end
assert(errs == 0, 'probe errors: ' .. table.concat(W.log, ' / '))
local minutes = 0
for _, l in ipairs(W.log) do if l:find('cacheprobe: min ', 1, true) then minutes = minutes + 1 end end
print(string.format('1 ok: %d ops, %d engine-visible events identical without / with the probe; %d minute lines, 0 probe errors', OPS, #base, minutes))

-- 2. counts --------------------------------------------------------------------------------------------------------------
new_world(true)
local ai = W.ai
local A = ai:filter_from_key('ns_a', 'k1', function() return true end)
local B = ai:filter_from_key('ns_a', 'k2', function() return true end)
local C = ai:filter_from_key('ns_b', 'k1', function() return true end)
assert(ai:filter_from_key('ns_a', 'k1', function() return false end) == A, 'same key returns the same filter')
ai:create_spatial_cache(A, 'a', 'find food')
ai:create_spatial_cache(B, 'b', 'find food')
ai:create_spatial_cache(C, 'c', 'restock')
advance(30)
ai:create_spatial_cache(A, 'a', 'find food')               -- A used again at +30 s
for i = 1, 5 do ai:reconsider_entity(W.entities[i], 'picked up', false) end   -- 1-5; 4's container is 5 (p1), queued first -> 5 entries
ai:reconsider_entity(W.entities[3], 'picked up', false)     -- duplicate: ignored by stock
ai:_on_game_loop()
advance(31)                                                 -- t = 61: first minute line
local minline, reasons
for _, l in ipairs(W.log) do
   if l:find('cacheprobe: min ', 1, true) then minline = l end
   if l:find('cacheprobe: reasons ', 1, true) then reasons = l end
end
assert(minline, 'minute line')
assert(minline:find('caches 3 (+3) used_1m 3 used_5m 3', 1, true), minline)                -- B, C at exactly 60 s count
assert(minline:find('filters 3 (+3)', 1, true), minline)
assert(minline:find('reconsider flushes 1 entities 5', 1, true), minline)
assert(minline:find('checks_pushed 15', 1, true), minline)                   -- 5 entities x 3 caches
assert(reasons and reasons:find('picked up=4', 1, true) and reasons:find('picked up(also triggering container)=1', 1, true), tostring(reasons))
advance(300)                                                -- t = 361: no use for 5+ min; census at 300 s
local census, nsA, desc
for _, l in ipairs(W.log) do
   if l:find('cacheprobe: census ', 1, true) then census = l end
   if l:find('cacheprobe: ns ns_a ', 1, true) then nsA = l end
   if l:find('cacheprobe: desc find food ', 1, true) then desc = l end
end
assert(census and census:find('census caches 3 in 2 namespaces, 2 descriptions; filters 3', 1, true), tostring(census))
assert(nsA and nsA:find('caches 2 used_5m 2 new_searches 1', 1, true), tostring(nsA))   -- census at t=300: A used at 30
assert(desc and desc:find('caches 2', 1, true), tostring(desc))
local last
for _, l in ipairs(W.log) do if l:find('cacheprobe: min ', 1, true) then last = l end end
assert(last:find('used_5m 0 used_15m 3 unused_15m 0', 1, true), last)
advance(900)
for _, l in ipairs(W.log) do if l:find('cacheprobe: min ', 1, true) then last = l end end
assert(last:find('used_15m 0 unused_15m 3', 1, true), last)
print('2 ok: caches, use buckets, filters, namespaces, descriptions, reconsiders, reasons, checks pushed')
print('PASS')

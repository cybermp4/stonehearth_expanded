-- Offline test for stonehearth_expanded_buildfix permit_reap (docs\builders_idle.md, cause A).
-- Loads the stock chunk_permits.lua twice (stock / patched by stonehearth_expanded_buildfix_server.lua) under a fake real-time clock.
--  1. example: two builders step off 0.5 s apart -> stock keeps the first spot blocked until 0.75 s after the SECOND
--     release; the fix frees it 0.75 s after its own.
--  2. random sequences (acquire / release / revoke / can_acquire / time) on the fixed version: every stepped-off spot is
--     freed exactly 0.75 s after its last release unless its builder took it back or it was revoked; no errors.
--  3. random sequences where at most one spot is stepped-off at a time: stock and fixed give identical event logs.
-- Usage: luarun.exe <lua dll> permit_reap_test.lua <stock chunk_permits.lua> <stonehearth_expanded_buildfix_server.lua> [seeds] [steps]
local PERMITS_PATH, MOD_PATH = arg[1], arg[2]
local SEEDS, STEPS = tonumber(arg[3] or '300'), tonumber(arg[4] or '400')
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
local PSRC, MSRC = read(PERMITS_PATH), read(MOD_PATH)

local function make_rng(seed)
   local s = seed % 2147483647; if s <= 0 then s = s + 2147483646 end
   return function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
end

local function world(patched, opts)
   opts = opts or {}
   local W = { now = 0, timers = {}, nt = 0, log = {}, loop = {} }
   local function L(...) W.log[#W.log + 1] = string.format('%.3f ', W.now) .. table.concat({ ... }, ' ') end
   _G.radiant = {
      class = function()
         local c = {}; c.__index = c
         return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
      end,
      log = { create_logger = function() local lg = {}; local f = function() return lg end; lg.info, lg.debug, lg.detail = f, f, f; return lg end,
              write_ = function(_, _, m) L('LOG', m) end },
      set_realtime_timer = function(reason, ms, fn)
         W.nt = W.nt + 1
         local t = { due = W.now + ms / 1000, fn = fn, alive = true, n = W.nt }
         W.timers[#W.timers + 1] = t
         return { destroy = function() t.alive = false end }
      end,
      size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end,
      empty = function(t) return next(t) == nil end,
      shallow_copy = function(t) local r = {}; for k, v in pairs(t) do r[k] = v end; return r end,
      events = {
         trigger_async = function(obj, ev, a) L('ASYNC', ev, tostring(a)) end,
         trigger_lease_released = function(chunk, id, name) L('RECONSIDER', tostring(id)) end,
         listen = function(obj, ev, a, b) W.required_loaded = function() b(a) end end,
      },
      util = { get_global_config = function(k, d) return d end },
      on_game_loop_once = function(name, fn) W.loop[#W.loop + 1] = { name = name, fn = fn } end,
   }
   _G.stonehearth = { ai = { RESERVATION_LEASE_NAME = 'ai_reservation' } }
   local CP = assert(loadstring(PSRC, '@stonehearth/components/building2/plan/chunk_permits.lua'))()
   radiant.mods = { require = function() return CP end }
   W.CP = CP
   if opts.before then
      opts.before(CP, W)
   end
   local function logged(s)
      for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end
      return false
   end
   if patched then
      _G.stonehearth_expanded_buildfix = nil
      _G.aoc = opts.other_mod and {} or nil
      assert(loadstring(MSRC, '@stonehearth_expanded_buildfix_server.lua'))()
      W.required_loaded()
      if opts.other_mod then
         assert(logged('permit_reap: waits for the first game loop'), 'the other mod: not deferred: ' .. table.concat(W.log, ' / '))
         W.before_loop = { release = CP.release, acquire = CP.acquire }
         for _, l in ipairs(W.loop) do
            if l.name:find('permit_reap', 1, true) then l.fn() end
         end
      end
      local want = opts.expect or (opts.other_mod and 'permit_reap: applied at the first game loop' or 'permit_reap: applied')
      assert(logged(want), 'expected "' .. want .. '": ' .. table.concat(W.log, ' / '))
      W.log = {}
      _G.aoc = nil
   end
   function W.advance(dt)                                   -- fire due timers in (due, creation) order
      local target = W.now + dt
      while true do
         local best
         for _, t in ipairs(W.timers) do
            if t.alive and t.due <= target and (not best or t.due < best.due or (t.due == best.due and t.n < best.n)) then best = t end
         end
         if not best then break end
         best.alive = false
         W.now = best.due
         best.fn()
      end
      W.now = target
   end
   local chunk = { get_id = function() return 77 end }
   setmetatable(chunk, { __tostring = function() return 'chunk77' end })
   W.p = CP(chunk)
   W.workers = {}
   for i = 1, 6 do local w = { get_id = function() return i end }; W.workers[i] = w end
   return W
end

local function holders(W)
   local ids = {}
   for id in pairs(W.p._workers) do ids[#ids + 1] = id end
   table.sort(ids)
   return table.concat(ids, ',')
end

-- 1. example ---------------------------------------------------------------------------------------------------------
for _, patched in ipairs({ false, true }) do
   local W = world(patched)
   W.p:set_max_workers(2)
   W.p:acquire(W.workers[1], 10); W.p:acquire(W.workers[2], 10)
   W.p:release(W.workers[1])
   W.advance(0.5)
   W.p:release(W.workers[2])
   W.advance(0.3)                                           -- t = 0.8
   local at08 = holders(W)
   W.advance(0.5)                                           -- t = 1.3
   print(string.format('example (%s): holders at 0.8 s = {%s}, at 1.3 s = {%s}; worker 3 may join at 0.8 s: %s',
      patched and 'fixed' or 'stock', at08, holders(W), tostring(at08 ~= '1,2')))
   if patched then assert(at08 == '2', 'fixed: worker 1 must be freed at 0.75 s') else assert(at08 == '1,2', 'stock: expected the delay') end
end

-- 2. property of the fixed version ----------------------------------------------------------------------------------
local checks = 0
local function property(seed, opts)
   local rnd = make_rng(seed)
   local W = world(true, opts)
   W.p:set_max_workers(rnd(4))
   local free_at = {}                                       -- id -> time its spot must be gone (if still released)
   for step = 1, STEPS do
      local op, w = rnd(10), W.workers[rnd(6)]
      local id = w:get_id()
      if op <= 3 then
         if W.p:can_acquire_permit(w, rnd(50)) then W.p:acquire(w, rnd(50)); free_at[id] = nil end
      elseif op <= 6 then
         if W.p._workers[id] and not W.p._released_permits[id] then W.p:release(w); free_at[id] = W.now + 0.75 end
         if W.p._released_permits[id] and free_at[id] == nil then free_at[id] = W.now + 0.75 end
      elseif op == 7 then
         W.p:revoke(w); free_at[id] = nil
      elseif op == 8 then
         W.p:set_max_workers(rnd(5))
      else
         W.advance(rnd(5) * 0.1)
      end
      for i, t in pairs(free_at) do
         local held = W.p._workers[i] ~= nil
         if W.now >= t - 1e-9 then
            assert(not held, string.format('seed %d step %d: worker %d still held %.3f s after its release', seed, step, i, W.now - t + 0.75))
            free_at[i] = nil
         else
            assert(held, string.format('seed %d step %d: worker %d freed early', seed, step, i))
         end
         checks = checks + 1
      end
   end
   return W
end
for seed = 1, SEEDS do
   property(seed)
end
print(string.format('property: %d seeds x %d steps, %d checks, every stepped-off spot freed exactly 0.75 s after its own release', SEEDS, STEPS, checks))

-- 3. stock == fixed when at most one spot is stepped-off at a time ---------------------------------------------------
local same = 0
for seed = 1, SEEDS do
   local logs = {}
   for k, patched in ipairs({ false, true }) do
      local rnd = make_rng(seed)
      local W = world(patched)
      W.p:set_max_workers(1 + rnd(3))
      for step = 1, STEPS do
         local op, w = rnd(10), W.workers[rnd(6)]
         local id = w:get_id()
         if op <= 3 then
            local ok = W.p:can_acquire_permit(w, rnd(50))
            if ok then W.p:acquire(w, rnd(50)) end
            W.log[#W.log + 1] = 'can ' .. id .. ' ' .. tostring(ok)
         elseif op <= 6 then
            if W.p._workers[id] and next(W.p._released_permits) == nil then W.p:release(w) end
         elseif op == 7 then
            W.p:revoke(w)
         else
            W.advance(rnd(5) * 0.1)
         end
         W.log[#W.log + 1] = 'holders ' .. holders(W)
      end
      local kept = {}
      for _, l in ipairs(W.log) do if not l:find(' LOG ', 1, true) then kept[#kept + 1] = l end end   -- the fix's own log line
      logs[k] = table.concat(kept, '\n')
   end
   if logs[1] == logs[2] then same = same + 1 elseif same + 3 > seed then
      local a, b = {}, {}
      for l in logs[1]:gmatch('[^\n]+') do a[#a + 1] = l end
      for l in logs[2]:gmatch('[^\n]+') do b[#b + 1] = l end
      for i = 1, math.max(#a, #b) do if a[i] ~= b[i] then print("seed " .. seed .. " line " .. i .. ": stock=" .. tostring(a[i]) .. " fixed=" .. tostring(b[i])); break end end
   end
end
print(string.format('non-overlapping releases: %d of %d seeds identical to stock', same, SEEDS))
if same ~= SEEDS then os.exit(1) end

-- 4. The other mod installed (D.0): ours goes in at the first game loop over the other mod's fix release and keeps the other mod's fix acquire.
-- Stand-ins: our own one-line pass-throughs to the stock functions, in chunks named like the other mod's files.
local function twin_standins(CP)
   CP.release = assert(loadstring('local f = ...; return function(self, worker) return f(self, worker) end',
         '@aoc/patches/v929_permitreap.lua'))(CP.release)
   CP.acquire = assert(loadstring('local f = ...; return function(self, worker, cost) return f(self, worker, cost) end',
         '@aoc/patches/v907_permits.lua'))(CP.acquire)
end
local other_n = 0
for seed = 1, math.min(SEEDS, 60) do
   local W = property(seed, { other_mod = true, before = twin_standins })
   assert(W.CP.release ~= W.before_loop.release, 'the other mod: release not taken from the twin')
   assert(W.CP.acquire == W.before_loop.acquire, 'the other mod: the twin acquire not kept')
   other_n = other_n + 1
end
do   -- The other mod installed, stock slots (the twins switched off): ours at the first game loop
   local W = world(true, { other_mod = true })
   assert(W.CP.acquire == W.before_loop.acquire, 'the other mod, stock slots: acquire replaced')
end
do   -- The other mod installed, release from another mod: ours stays out, that release untouched
   local other
   local W = world(true, { other_mod = true, expect = 'permit_reap: NOT applied at the first game loop (ChunkPermits.release is not the stock one',
      before = function(CP)
         other = assert(loadstring('local f = ...; return function(self, w) return f(self, w) end', '@other_mod/permits.lua'))(CP.release)
         CP.release = other
      end })
   assert(W.CP.release == other, 'a release of another mod was replaced')
end
do   -- 's file without the other mod installed: not accepted
   local W = world(true, { expect = 'permit_reap: NOT applied (ChunkPermits.release is not the stock one', before = twin_standins })
end
print(string.format('the other mod: %d seeds of the property on the other mod\'s stand-ins (applied at the first game loop, the twin kept); other-mod / no-the other mod cases ok', other_n))

-- 5. a stock shared timer armed before the fix (a release before the install): taken over, every spot freed
do
   local W = world(true, { before = function(CP, W0)
      W0.pre = true
   end })
   -- arm stock's shared timer by hand (as stock release does), then release another builder with the fix
   W.p:set_max_workers(4)
   W.p:acquire(W.workers[1], 10); W.p:acquire(W.workers[2], 10)
   local stock_timer = radiant.set_realtime_timer('chunk permit reap', 750, function() W.p:_reap_permits() end)
   W.p._reap_timer = stock_timer
   W.p._released_permits[1] = true
   W.advance(0.3)
   W.p:release(W.workers[2])
   assert(W.p._reap_timer ~= stock_timer, 'stock timer kept')
   W.advance(0.5)                                            -- t = 0.8: stock's timer would have fired at 0.75; it was cancelled
   assert(W.p._workers[1] ~= nil and W.p._workers[2] ~= nil, 'freed before their own timers')
   W.advance(0.3)                                            -- t = 1.1: both timers (armed at 0.3) fired at 1.05
   assert(W.p._workers[1] == nil and W.p._workers[2] == nil, 'not freed 0.75 s after the take-over: ' .. holders(W))
   assert(W.p._reap_timer == nil, 'field not emptied after the last timer')
   -- destroy cancels every builder's timer
   W.p:acquire(W.workers[3], 10); W.p:release(W.workers[3])
   W.p:destroy()
   for _, t in ipairs(W.timers) do assert(not t.alive, 'a reap timer still armed after destroy') end
   W.advance(1)
   assert(W.p._workers[3] ~= nil, 'a timer fired after destroy')
   print('take-over of a stock timer armed before the install: ok; destroy cancels every timer: ok')
end
print('PASS')

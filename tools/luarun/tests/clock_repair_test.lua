-- Offline test for stonehearth_expanded_bugfix clock_repair (our words; written from the stock files only).
-- Loads the REAL radiant time_tracker_controller.lua (radiant.smod 1.1.0.949) and stonehearth_expanded_bugfix_server.lua, drives the
-- real-time tracker the way radiant.tick_realtime does (radiant/modules/timer.lua, copied minus its log line) with a fake
-- engine clock: _host:get_realtime() = (ms of uptime mod 2^32) / 1000, as the engine computes it.
--  A. no wrap: random timer workloads with random frame lengths: stock and patched give the identical fire log
--  B. a live wrap (60 s before the PC's 2nd 49.7-day boundary): stock stalls every real-time timer (0 fires after the
--     wrap); patched holds the step back and keeps firing; one log line
--  C. a save made after the wrap (stalled tracker), loaded with the repair: resumes once at its last processed bucket,
--     the backoff chain fires again at once, and a 120 s timer set 30 s before the wrap fires 90 s after the resume
--  D. guard off / moved stock function: not applied (the other mod installed, its fix of this bug not in the slot: applied; other_best_of_test)
-- Usage: luarun.exe <lua dll> clock_repair_test.lua <stock time_tracker_controller.lua> <stonehearth_expanded_bugfix_server.lua>
local TT_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local TT_SRC, MOD_SRC = read(TT_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local TWO32 = 4294967296

local function make_rng(seed)
   local s = seed % 2147483647; if s <= 0 then s = s + 2147483646 end
   return function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
end

local W
local function world(opts)
   opts = opts or {}
   W = { log = {}, ev = {}, fires = {} }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod and {} or nil
   _G.class = function()
      local c = {}; c.__index = c
      return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
   end
   local NPT = class()                                                -- stand-in for the engine's NonPersistentTimer
   function NPT:__init(fn, now, duration, repeating) self._fn, self._dur, self._rep, self._expire, self._active = fn, duration, repeating, now + duration, true end
   function NPT:is_active() return self._active end
   function NPT:get_expire_time() return self._expire end
   function NPT:get_reason() return 'test' end
   function NPT:fire(now) if self._rep then self._expire = now + self._dur else self._active = false end; self._fn(now) end
   _G._radiant = { sim = { NonPersistentTimer = NPT } }
   _G.radiant = {
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_bugfix.clock_repair' and opts.off then return false end return d end },
      xpcall = function(f) local ok, e = pcall(f); if not ok then error(e) end end,
      inc2d = function() end,
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.required_loaded = function() b(a) end end end },
   }
   local TT = assert(loadstring(opts.moved and ('-- moved\n' .. TT_SRC) or TT_SRC, '@radiant/controllers/time_tracker_controller.lua'))()
   radiant.mods = { require = function(p) if p == 'radiant.controllers.time_tracker_controller' then return TT end return nil end }
   W.TT, W.stock_inc = TT, TT.increment_now
   function W.apply() assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))(); W.required_loaded() end
   if opts.patched then W.apply() end
   W.tt = setmetatable({ _sv = {} }, TT); W.tt:initialize(); W.tt:create('realtime', 0.05)   -- radiant/server.lua:79
end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- the engine clock and one game session's radiant.tick_realtime
local function clock(startMs) return { full = startMs, get_realtime = function(self) return (self.full % TWO32) / 1000 end } end
local function session(c)
   local last_system_time = nil
   return function()
      local system_time = c:get_realtime()
      if last_system_time == nil then last_system_time = system_time end
      local delta = system_time - last_system_time
      W.tt:increment_now(delta)
      last_system_time = system_time
   end
end
local function timer(reason, sec, repeating, fn)
   return W.tt:set_timer(reason, sec, function(now)
         W.fires[reason] = (W.fires[reason] or 0) + 1
         W.ev[#W.ev + 1] = string.format('%s %.6f', reason, now)
         if fn then fn(now) end
      end, repeating, false)
end
local function chain() timer('chain', 0.25, false, chain) end           -- an AI backoff: radiant.set_realtime_timer(250)

-- A: no wrap, random workloads: identical fire logs
local function run_a(patched, seed)
   world({ patched = patched })
   local rnd = make_rng(seed)
   local c = clock(TWO32 * 1.25 + rnd(100000)); local tick = session(c)
   chain(); timer('interval', 1.0, true)
   for i = 1, 3000 do
      if rnd(10) == 1 then timer('r' .. rnd(5), (rnd(3000) - 1) / 1000, rnd(4) == 1) end
      c.full = c.full + 39 + rnd(32)
      tick()
   end
   return table.concat(W.ev, '\n'), #W.ev
end
local events = 0
for seed = 1, 40 do
   local s, n = run_a(false, seed)
   local p = run_a(true, seed)
   expect(s == p, 'A: stock and patched fire logs differ (seed ' .. seed .. ')')
   expect(stonehearth_expanded_bugfix._clock_held == nil and stonehearth_expanded_bugfix._clock_repaired == nil, 'A: no hold / repair on a consistent tracker')
   events = events + n
end
print(string.format('A ok: 40 random workloads without a wrap, %d timer fires, stock = patched', events))

-- B: a live wrap
local function run_b(patched)
   world({ patched = patched })
   local c = clock(2 * TWO32 - 60000); local tick = session(c)
   chain(); timer('interval', 1.0, true)
   local before
   for i = 0, 11999 do
      if i == 1200 then before = { chain = W.fires.chain or 0, interval = W.fires.interval or 0 } end   -- the wrap: frame 1200
      tick(); c.full = c.full + 50
   end
   return before, { chain = (W.fires.chain or 0) - before.chain, interval = (W.fires.interval or 0) - before.interval }
end
local sb, sa = run_b(false)
local pb, pa = run_b(true)
print(string.format('B stock:   chain %d before the wrap, %d after (9 min); interval %d / %d', sb.chain, sa.chain, sb.interval, sa.interval))
print(string.format('B patched: chain %d before the wrap, %d after (9 min); interval %d / %d', pb.chain, pa.chain, pb.interval, pa.interval))
expect(sa.chain == 0 and sa.interval == 0, 'B: stock should stall')
expect(pb.chain == sb.chain and pa.chain > 1600 and pa.interval > 480, 'B: patched should keep firing')
expect(stonehearth_expanded_bugfix._clock_held == 1 and stonehearth_expanded_bugfix._clock_repaired == nil, 'B: one hold, no repair')
local holdLines = 0
for _, l in ipairs(W.log) do if l:find('clock_repair: real time stepped back 4294967', 1, true) then holdLines = holdLines + 1 end end
expect(holdLines == 1, 'B: one hold log line')
print('B ok: patched keeps every real-time timer running across the wrap')

-- C: a save made after the wrap, loaded with the repair
world({})
local c = clock(2 * TWO32 - 60000); local tick = session(c)
chain(); timer('interval', 1.0, true)
local longAt
for i = 0, 2399 do                                                    -- wrap at 1200, stalled for 60 s
   if i == 600 then timer('long', 120, false) end                     -- 30 s before the wrap
   tick(); c.full = c.full + 50
end
expect((W.fires.chain or 0) > 0 and W.fires.long == nil, 'C: chain ran before the wrap')
local stalledChain = W.fires.chain
local sv = W.tt._sv
expect(sv._last_bucket_processed > math.floor(sv._now / sv._bucket_size) + 1, 'C: the tracker is stalled (now behind its buckets)')
W.tt = setmetatable({ _sv = sv }, W.TT); W.tt:restore()               -- "load" the save: same _sv, restore()
W.apply()                                                             -- the repair, then a new session
tick = session(c)
local firstChainAfter, longFrame
for i = 2400, 11999 do
   local beforeChain, beforeLong = W.fires.chain, W.fires.long
   tick(); c.full = c.full + 50
   if not firstChainAfter and W.fires.chain ~= beforeChain then firstChainAfter = i end
   if not longFrame and W.fires.long ~= beforeLong then longFrame = i end
end
print(string.format('C: chain resumed at frame %s (repair at 2400), fired %d times after; the 120 s timer set 30 s before the wrap fired at frame %s (expected ~%d)',
      tostring(firstChainAfter), W.fires.chain - stalledChain, tostring(longFrame), 2400 + 90 * 20))
expect(stonehearth_expanded_bugfix._clock_repaired == 1 and stonehearth_expanded_bugfix._clock_held == nil, 'C: repaired once, nothing held')
expect(firstChainAfter and firstChainAfter <= 2400 + 6, 'C: the chain fires again at once')
expect(W.fires.chain - stalledChain > 1800, 'C: the chain keeps firing')
expect(longFrame and math.abs(longFrame - (2400 + 1800)) <= 3, 'C: the pre-wrap 120 s timer fires 90 s after the resume')
local repLine = false
for _, l in ipairs(W.log) do if l:find('clock_repair: ', 1, true) and l:find('resumed at', 1, true) then repLine = true end end
expect(repLine, 'C: one repair log line')
print('C ok: a stalled save resumes at its last processed bucket')

-- D
world({ patched = true, off = true }); expect(W.TT.increment_now == W.stock_inc, 'D: off')
local found = false; for _, l in ipairs(W.log) do if l:find('clock_repair: NOT applied (off', 1, true) then found = true end end; expect(found, 'D: off logged')
world({ patched = true, other_mod = true }); expect(W.TT.increment_now ~= W.stock_inc, 'D: the other mod installed, its fix not in the slot: ours applies (the other mod\'s pin then skips its own; other_best_of_test)')
world({ patched = true, moved = true }); expect(W.TT.increment_now == W.stock_inc, 'D: moved')
found = false; for _, l in ipairs(W.log) do if l:find('clock_repair: NOT applied (TimeTracker is not the stock one', 1, true) then found = true end end; expect(found, 'D: moved logged')
world({ patched = true }); found = false; for _, l in ipairs(W.log) do if l == 'stonehearth_expanded_bugfix: clock_repair: applied' then found = true end end; expect(found, 'D: applied logged')
print('D ok')
print('PASS')

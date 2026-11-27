-- Offline test for stonehearth_expanded_bugfix sleep_interrupted_rest (on by default, gameplay; AOC list V-958, catalogue E8).
-- Loads the real stock 1.1.0.949 ai/observers/sleepiness_observer.lua (start_sleeping, resume_sleeping, finish_sleeping,
-- _update_sleepiness run as they are; bed, attribute and thought helpers stubbed), optionally with ACE 0.9.6.21b's
-- mixin (monkey_patches/ace_sleepiness_observer.lua), then:
--  A. on by default; set false: not applied
--  B. on, 2,000 random steps (lie down, sleep some hours, stop, stop again without lying down, resume after a "load"):
--     every finish that follows a lie-down gives the same sleepiness, thoughts and event as stock; a finish without a
--     new lie-down (the interrupted chain) changes nothing in the patched one, while stock rests from the old start
--  C. AOC / moved: not applied
-- Usage: luarun.exe <lua dll> sleep_interrupted_rest_test.lua <stock sleepiness_observer.lua> <ACE ace_sleepiness_observer.lua>
--        <stonehearth_expanded_bugfix_server.lua>
local STOCK_PATH, ACE_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, ACE_SRC, MOD_SRC = read(STOCK_PATH), read(ACE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function rec(...) local t = {} for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end W.calls[#W.calls + 1] = table.concat(t, ' ') end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {}, config = opts.config or {}, now = 0 }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.aoc
   _G.class = class
   _G._radiant = { math = { get_default_rng = function() return { get_int = function() return 1 end } end }, csg = { Point3 = {}, Cube3 = {} } }
   _G.stonehearth = { calendar = { get_elapsed_time = function() return W.now end },
                      terrain = { is_sheltered = function() return true end },
                      constants = { sleep = { HOURLY_SLEEPINESS = 1, SLEEP_ON_GROUND_DURATION_MULTIPLIER = 1.5 },
                                    score = { shelter = { COMFY_BED_THRESHOLD = 10 } } } }
   _G.radiant = {
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function(_, ev) rec('event', ev) end },
      entities = { get_world_grid_location = function() return 'here' end,
                   remove_thought = function(_, t) rec('remove_thought', t) end },
      math = { round = function(x) return math.floor(x + 0.5) end },
      get_realtime = function() return 0 end,
      mods = { require = function(p)
         if p == 'stonehearth.ai.observers.sleepiness_observer' then return W.SO end
         return nil
      end },
   }
   _G.require = function(p)
      if p == 'constants' then return stonehearth.constants end
      if p == 'ai.lib.raycast_lib' then return {} end
      if p == 'stonehearth.ai.observers.sleepiness_observer' then return W.SO end
      error('unexpected require ' .. tostring(p))
   end
   W.SO = assert(loadstring(opts.src or STOCK_SRC, '@stonehearth/ai/observers/sleepiness_observer.lua'))()
   if opts.ace then
      local Ace = assert(loadstring(ACE_SRC, '@stonehearth_ace/monkey_patches/ace_sleepiness_observer.lua'))()
      for k, v in pairs(Ace) do if type(v) == 'function' then W.SO[k] = v end end
   end
   W.stock_update = W.SO._update_sleepiness
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local function observer()
   local res = { v = 50 }
   local o = setmetatable({ _sv = {}, _entity = { get_component = function() return nil end },
                            __saved_variables = { mark_changed = function() end },
                            _expendable_resources_component = { get_value = function() return res.v end,
                                                                 set_value = function(_, _, v) res.v = v end } }, W.SO)
   -- (initialize only sets the two fields to nil and makes timers; nothing to do here)
   o._log = nolog
   -- helpers outside this fix: fixed answers, recorded thoughts
   function o:_get_sleep_duration() return 3600 end
   function o:_get_rested_sleepiness() return 0 end
   function o:_add_finished_sleeping_thoughts(bed) rec('finished_thoughts', tostring(bed)) end
   o._res = res
   return o
end

-- A
world()
expect(has('sleep_interrupted_rest: applied') and W.SO._update_sleepiness ~= W.stock_update, 'A: applied by default')
world({ config = { ['mods.stonehearth_expanded_bugfix.sleep_interrupted_rest'] = false } })
expect(has('sleep_interrupted_rest: NOT applied (off (mods.stonehearth_expanded_bugfix.sleep_interrupted_rest = false; default true))'), 'A: off when set false')
expect(W.SO._update_sleepiness == W.stock_update, 'A: untouched')

-- B
local ON = { ['mods.stonehearth_expanded_bugfix.sleep_interrupted_rest'] = true }
for _, with_ace in ipairs({ false, true }) do
   local seed = with_ace and 17 or 71
   local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
   -- the same random steps on a stock and a patched observer, in two worlds with one clock each
   local ops = {}
   for i = 1, 2000 do ops[i] = { kind = rnd(10), dt = rnd(7200), sleepy = rnd(100) } end
   local function play(config)
      world({ config = config, ace = with_ace })
      local o = observer()
      local out = {}
      local lay_since_finish = false
      for i, op in ipairs(ops) do
         W.now = W.now + op.dt
         W.calls = {}
         if op.kind <= 3 then
            o._res.v = op.sleepy                                    -- sleepiness went up meanwhile
            o:start_sleeping(nil)
            lay_since_finish = true
         elseif op.kind <= 6 then
            o:finish_sleeping()                                     -- a sleep action's stop()
            out[i] = { v = o._res.v, calls = table.concat(W.calls, '|'), fresh = lay_since_finish }
            lay_since_finish = false
         elseif op.kind == 7 and o._sv.started_sleeping_time then
            local left = o:resume_sleeping(nil)                     -- after a load, mid-sleep
            out[i] = { resume = left }
         else
            o._res.v = op.sleepy
         end
      end
      return out
   end
   local stock, patched = play({ ['mods.stonehearth_expanded_bugfix.sleep_interrupted_rest'] = false }), play(ON)
   local same, refused, stale_rest = 0, 0, 0
   for i = 1, #ops do
      local a, b = stock[i], patched[i]
      if a and a.resume ~= nil then
         -- resumes happen only while a start is set in both (patched clears only at a finish)
      elseif a then
         if b.fresh then
            same = same + 1
            expect(a.v == b.v and a.calls == b.calls, string.format('B: step %d (%s): a finish after lying down is as stock\n stock: %s %s\n ours:  %s %s',
                  i, with_ace and 'ACE' or 'stock', tostring(a.v), a.calls, tostring(b.v), b.calls))
         else
            refused = refused + 1
            expect(not b.calls:find('finished_thoughts', 1, true) and not b.calls:find('finished_sleeping', 1, true),
                  'B: step ' .. i .. ': a finish without lying down gives no thoughts / event: ' .. b.calls)
            if a.calls:find('finished_thoughts', 1, true) then stale_rest = stale_rest + 1 end
         end
      end
   end
   expect(same > 250 and refused > 250 and stale_rest > 100, string.format('B: cases covered (%d same, %d refused, stock rested %d times without lying down)',
         same, refused, stale_rest))
   expect(has('sleep_interrupted_rest: patched code is running'), 'B: first-run line')
   local n = stonehearth_expanded_bugfix._sleep_interrupted_rest
   expect(n.not_rest == stale_rest, string.format('B: the counter matches the rests stock gave without lying down (%d / %d)',
         n.not_rest, stale_rest))
   expect(has('were not counted as rest'), 'B: counter line written')
end

-- C
world({ config = ON, aoc = {} })
expect(W.SO._update_sleepiness == W.stock_update and has('sleep_interrupted_rest: NOT applied (AOC'), 'C: AOC')
world({ config = ON, src = '\n' .. STOCK_SRC })
expect(W.SO._update_sleepiness == W.stock_update and has('sleep_interrupted_rest: NOT applied (SleepinessObserver is not the stock one'), 'C: moved')

print('PASS')

-- Offline test for stonehearth_expanded_bugfix sleep_interrupted_rest (on by default, gameplay; catalogue E8).
-- Loads the real stock 1.1.0.949 ai/observers/sleepiness_observer.lua (start_sleeping, resume_sleeping, finish_sleeping,
-- _update_sleepiness run as they are; bed, attribute and thought helpers stubbed), optionally with ACE 0.9.6.21b's
-- mixin (monkey_patches/ace_sleepiness_observer.lua), then:
--  A. on by default; set false: not applied
--  B. on, 2,000 random steps (lie down, sleep some hours, stop, stop again without lying down, resume after a "load"):
--     every finish that follows a lie-down gives the same sleepiness, thoughts and event as stock; a finish without a
--     new lie-down (the interrupted chain) changes nothing in the patched one, while stock rests from the old start
--  C. moved: not applied; the other mod installed without its fix in the slot: applied (no stand-down since D.0)
--  D. (D.0 2026-12-12) ACE: a stale start of an old save (start time, no asleep flag) is no rest; a sleep across a save is
--  E. (D.0) the other mod first: its fix in finish_sleeping (a stand-in: our own pass-through named like its file) is replaced
--     by the function under it (ACE's from ACE's module / stock's captured at file load) and never called
-- Usage: luarun.exe <lua dll> sleep_interrupted_rest_test.lua <stock sleepiness_observer.lua> <ACE ace_sleepiness_observer.lua>
--        <stonehearth_expanded_bugfix_server.lua> [mutation: stale | take958 | capture]
local STOCK_PATH, ACE_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, ACE_SRC, MOD_SRC = read(STOCK_PATH), read(ACE_PATH), read(MOD_PATH)
local MUTATIONS = {
   stale = { "if sv.started_sleeping_time ~= nil and sv.asleep ~= true and type(self.is_asleep) == 'function' then", 'if false then' },
   take958 = { "local took_v958 = PAIRS.holds(SO.finish_sleeping, 'v958_sleepreset.lua')", 'local took_v958 = false' },
   capture = { '      stonehearth_expanded_bugfix._sleep_stock_finish = SO.finish_sleeping\n', '' },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local i, j = MOD_SRC:find(m[1], 1, true)
   assert(i, 'mutation anchor not found: ' .. MUTATION)
   MOD_SRC = MOD_SRC:sub(1, i - 1) .. m[2] .. MOD_SRC:sub(j + 1)
end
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
   _G.aoc = opts.other_mod
   _G.stonehearth_ace = opts.ace and {} or nil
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
         if p == 'stonehearth_ace.monkey_patches.ace_sleepiness_observer' then return W.ACE end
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
      local Ace = assert(loadstring(opts.ace_src or ACE_SRC, '@stonehearth_ace/monkey_patches/ace_sleepiness_observer.lua'))()
      W.ACE = Ace
      for k, v in pairs(Ace) do if type(v) == 'function' then W.SO[k] = v end end
   end
   W.stock_update = W.SO._update_sleepiness
   W.stock_finish = W.SO.finish_sleeping
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   if opts.before_apply then opts.before_apply() end              -- (the other mod's install, after our file load)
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
world({ config = ON, other_mod = {} })
expect(W.SO._update_sleepiness ~= W.stock_update and has('sleep_interrupted_rest: applied') and not has('with the other mod'),
       'C: the other mod installed, its fix not in the slot (off): ours applies')
world({ config = ON, src = '\n' .. STOCK_SRC })
expect(W.SO._update_sleepiness == W.stock_update and has('sleep_interrupted_rest: NOT applied (SleepinessObserver is not the stock one'), 'C: moved')

-- D (D.0 2026-12-12): ACE, a stale start of a save made without the fix
for _, cfg in ipairs({ ON, { ['mods.stonehearth_expanded_bugfix.sleep_interrupted_rest'] = false } }) do
   local fixed = cfg == ON
   world({ config = cfg, ace = true })
   W.now = 100000
   local o = observer()
   o._sv.started_sleeping_time, o._sv.sleep_duration, o._sv.asleep = 10000, 3600, nil   -- old save: start kept, not asleep
   o._res.v = 80
   W.calls = {}
   o:finish_sleeping()                                              -- the first stop after loading, without lying down
   if fixed then
      expect(o._res.v == 80 and not table.concat(W.calls, '|'):find('finished_thoughts', 1, true) and o._sv.started_sleeping_time == nil
             and stonehearth_expanded_bugfix._sleep_interrupted_rest.stale == 1,
             'D: ACE, a stale start of an old save: no rest, no thoughts, start cleared (' .. o._res.v .. ', ' .. table.concat(W.calls, '|') .. ')')
   else
      expect(o._res.v == 0 and table.concat(W.calls, '|'):find('finished_thoughts', 1, true), 'D: stock + ACE: the stale start gives a full rest')
   end
   world({ config = cfg, ace = true })
   W.now = 100000
   o = observer()
   o._sv.started_sleeping_time, o._sv.sleep_duration, o._sv.asleep = 100000 - 1800, 3600, true   -- asleep across the save
   o._res.v = 80
   W.calls = {}
   o:finish_sleeping()
   expect(o._res.v == 40 and table.concat(W.calls, '|'):find('finished_thoughts', 1, true),
          'D: ACE, a sleep across a save (asleep flag kept): half a sleep, as stock (' .. o._res.v .. ', ' .. tostring(fixed) .. ')')
end
world({ config = ON })
W.now = 100000
local od = observer()
od._sv.started_sleeping_time, od._sv.sleep_duration = 10000, 3600
od._res.v = 80
od:finish_sleeping()
expect(od._res.v == 0, 'D: without ACE (no saved flag) an old save\'s stale start still counts once, as before')

-- E (D.0): the other mod first, its fix in finish_sleeping
local function v958(prev, asked)
   return assert(loadstring('local prev, asked = ...; return function(...) asked.n = asked.n + 1; return prev(...) end',
         '@aoc/patches/v958_sleepreset.lua'))(prev, asked)
end
for _, with_ace in ipairs({ true, false }) do
   local asked = { n = 0 }
   world({ config = ON, other_mod = {}, ace = with_ace, before_apply = function() W.SO.finish_sleeping = v958(W.SO.finish_sleeping, asked) end })
   local want = with_ace and rawget(W.ACE, 'finish_sleeping') or W.stock_finish
   expect(W.SO.finish_sleeping == want and W.SO._update_sleepiness ~= W.stock_update
          and has('; with the other mod: ours replaced its fix (v958_sleepreset.lua, the same fix) in finish_sleeping'),
          'E (' .. (with_ace and 'ACE' or 'stock') .. '): ours takes finish_sleeping from the twin (the function under it is back)')
   local o = observer()
   W.now = 1000
   o:start_sleeping(nil)
   W.now = 1000 + 3600
   o:finish_sleeping()
   o:finish_sleeping()
   expect(asked.n == 0 and o._res.v == 0, 'E (' .. (with_ace and 'ACE' or 'stock') .. '): the twin never called; the sleep rests as stock')
end
local shifted = '\n' .. ACE_SRC
local asked = { n = 0 }
world({ config = ON, other_mod = {}, ace = true, ace_src = shifted, before_apply = function() W.SO.finish_sleeping = v958(W.SO.finish_sleeping, asked) end })
expect(has('sleep_interrupted_rest: NOT applied (the other mod\'s fix holds SleepinessObserver:finish_sleeping') and W.SO._update_sleepiness == W.stock_update,
       'E: the twin over a changed ACE function: ours stands down, the twin does the fix')

print('PASS')

-- Offline test for stonehearth_expanded_bugfix cooldown_stall (on by default; our catalogue B4; written from the stock file only).
-- Loads the REAL stock wait_for_global_attack_cooldown_action.lua (stonehearth.smod 1.1.0.949) twice: once as stock, once
-- patched by stonehearth_expanded_bugfix_server.lua with mods.stonehearth_expanded_bugfix.cooldown_stall = true. Fake combat service (set_timer records
-- timers), combat state (cooldown end time) and game clock (radiant.gamestate.now).
--  A. 2,000 random waits whose timer fires on time or late: stock and patched make the same set_timer calls (reason,
--     duration), set the think output the same way, no extra timers, no log lines
--  B. the timer fires early (still in cooldown): stock logs its error and stays unready with no timer left (the stall);
--     patched re-arms a timer for exactly the time left (+ stock's epsilon), becomes ready when that fires after the end;
--     several early fires in a row; one log line for the first
--  C. the cooldown is extended while waiting: patched waits for the new end
--  D. stop_thinking after a re-arm destroys the re-armed timer (nothing fires later)
--  E. on by default; set false / moved stock function: not applied, stock untouched (the other mod installed, its fix of this bug not in the slot: applied; other_best_of_test)
-- Usage: luarun.exe <lua dll> cooldown_stall_test.lua <stock wait_for_global_attack_cooldown_action.lua> <stonehearth_expanded_bugfix_server.lua>
local ACT_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACT_SRC, MOD_SRC = read(ACT_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local ACT_NAME = '@stonehearth/ai/actions/combat/wait_for_global_attack_cooldown_action.lua'
local EPS = 0.000001

local W = { log = {}, now = 0, cd_end = 0, timers = {}, ready = 0, stock_errors = 0 }
local function class() local c = {}; c.__index = c; return c end
_G.radiant = {
   class = class,
   log = { create_logger = function() return { error = function() W.stock_errors = W.stock_errors + 1 end } end,
           write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   gamestate = { now = function() return W.now end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_bugfix.cooldown_stall' and W.switch ~= nil then return W.switch end return d end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end end },
}
local STATE = {
   in_cooldown = function(_, name) return name == 'global_attack_recovery' and W.now < W.cd_end end,
   get_cooldown_end_time = function(_, name) if name == 'global_attack_recovery' and W.now < W.cd_end then return W.cd_end end return nil end,
}
_G.stonehearth = { combat = {
   get_combat_state = function() return STATE end,
   set_timer = function(_, reason, duration, fn)
      local t = { reason = reason, duration = duration, at = W.now + duration, fn = fn, alive = true }
      W.timers[#W.timers + 1] = t
      t.destroy = function(self) self.alive = false end
      return t
   end } }
local AI = { set_think_output = function() W.ready = W.ready + 1 end }
local function load_action(src) return assert(loadstring(src or ACT_SRC, ACT_NAME))() end
local function apply(cls, opts)
   opts = opts or {}
   W.log, W.switch = {}, opts.switch
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   radiant.mods = { load_script = function(p) if p:find('wait_for_global_attack_cooldown_action', 1, true) then return cls end error('not stubbed ' .. p) end,
                    require = function() return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local Stock = load_action()
local stock_start = Stock.start_thinking
local Patched = load_action()
apply(Patched, { switch = true })
expect(has('cooldown_stall: applied'), 'applied with the switch')
expect(Patched.start_thinking ~= stock_start, 'patched')

-- one wait: start at now, cooldown end at cd_end; fire each live timer at (its time + late); returns a trace
local function run(cls, start, cd_end, lates, extend)
   W.now, W.cd_end, W.timers, W.ready, W.stock_errors = start, cd_end, {}, 0, 0
   local a = setmetatable({}, cls)
   a:start_thinking(AI, 'unit', {})
   local trace, i = {}, 0
   while true do
      local t
      for _, x in ipairs(W.timers) do if x.alive and not x.fired then t = x end end
      if not t then break end
      i = i + 1
      if i > 20 then error('too many timers') end
      trace[#trace + 1] = string.format('%s|%.9f', t.reason, t.duration)
      if extend and i == 1 then W.cd_end = W.cd_end + extend end
      W.now = t.at + (lates[i] or 0)
      t.fired = true
      t.fn()
   end
   return table.concat(trace, ';'), W.ready, W.stock_errors, a
end

-- A
local seed = 4242
local function rnd(n) seed = (seed * 16807) % 2147483647; return seed % n + 1 end
for k = 1, 2000 do
   local start = rnd(100000)
   local cd = (rnd(5) == 1) and 0 or rnd(3000)                 -- some waits start with the cooldown already over
   local late = (rnd(2) == 1) and 0 or rnd(200)
   local s1, r1, e1 = run(Stock, start, start + cd, { late })
   local s2, r2, e2 = run(Patched, start, start + cd, { late })
   expect(s1 == s2 and r1 == r2 and e1 == 0 and e2 == 0, string.format('A %d: stock %s/%d, patched %s/%d', k, s1, r1, s2, r2))
end
expect(not has('cooldown_stall: the recovery timer fired'), 'A: no log line on time')
print('A ok (2000 on-time / late waits identical to stock)')

-- B
local s1, r1, e1 = run(Stock, 1000, 1500, { -50 })
expect(r1 == 0 and e1 == 1, 'B: stock stalls (no think output, its error logged): ' .. s1 .. ' ready ' .. r1 .. ' errors ' .. e1)
local s2, r2, e2 = run(Patched, 1000, 1500, { -50, 0 })
expect(r2 == 1 and e2 == 0, 'B: patched becomes ready: ' .. s2)
local d2 = s2:match(';[^|]*|([%d%.]+)$')
expect(d2 and math.abs(tonumber(d2) - (50 + EPS)) < 1e-6, 'B: re-armed for the time left + epsilon: ' .. s2)
local s3, r3 = run(Patched, 1000, 1500, { -50, -20, -5, 0 })
expect(r3 == 1 and select(2, s3:gsub(';', '')) == 3, 'B: three early fires, then ready: ' .. s3)
expect(count('cooldown_stall: the recovery timer fired before the cooldown ended') == 1, 'B: one log line for the first')
print('B ok (stock stalls; patched waits the rest and becomes ready)')

-- C
local s4, r4 = run(Patched, 1000, 1500, { 0, 0 }, 300)
expect(r4 == 1 and s4:find(';', 1, true), 'C: extended cooldown waited out: ' .. s4)
local s5, r5, e5 = run(Stock, 1000, 1500, { 0 }, 300)
expect(r5 == 0 and e5 == 1, 'C: stock stalls on an extended cooldown')
print('C ok')

-- D
W.now, W.cd_end, W.timers, W.ready = 1000, 1500, {}, 0
local a = setmetatable({}, Patched)
a:start_thinking(AI, 'unit', {})
local t1 = W.timers[1]
W.now = t1.at - 40; t1.fired = true; t1.fn()
local t2 = W.timers[2]
expect(t2 and t2.alive and a._timer == t2, 'D: the re-armed timer is the action\'s timer')
a:stop_thinking(AI, 'unit', {})
expect(not t2.alive and a._timer == nil, 'D: stop_thinking destroys the re-armed timer')
print('D ok')

-- E
local D0 = load_action()
local d0_start = D0.start_thinking
apply(D0, {})
expect(has('cooldown_stall: applied') and D0.start_thinking ~= d0_start, 'E: applied by default')
expect(select(2, run(D0, 1000, 1500, { -50, 0 })) == 1, 'E: default = patched (waits the rest)')
local Off = load_action()
apply(Off, { switch = false })
expect(has('cooldown_stall: NOT applied (off (mods.stonehearth_expanded_bugfix.cooldown_stall = false; default true))') and Off.start_thinking ~= nil, 'E: off when set false')
expect(select(2, run(Off, 1000, 1500, { -50 })) == 0, 'E: off = stock (stalls)')
local A2 = load_action()
local a2_start = A2.start_thinking
apply(A2, { switch = true, other_mod = true })
expect(has('cooldown_stall: applied') and A2.start_thinking ~= a2_start, 'E: the other mod installed, its fix not in the slot: ours applies (other_best_of_test)')
local Moved = load_action('\n' .. ACT_SRC)
local moved_start = Moved.start_thinking
apply(Moved, { switch = true })
expect(has('cooldown_stall: NOT applied (WaitForGlobalAttackCooldown is not the stock one') and Moved.start_thinking == moved_start, 'E: moved -> not applied')
print('E ok')
print('PASS')

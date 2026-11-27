-- Offline test for stonehearth_expanded_ace calorie_hourly_ace (PATCH 24, GAMEPLAY, opt-in; docs\hunger_combat.md section 13).
-- Loads the real stock consumption_component.lua (1.1.0.949) and the real ACE 0.9.6.21b
-- monkey_patches/ace_consumption_component.lua (mixed in as radiant.mixin does), a fake calendar whose timers behave as
-- stock's (set_interval takes 3 parameters, a randomized '30m+30m' is rolled once per timer, a repeating timer re-arms at
-- now + duration, timers fire at most once per tick, timers made while firing wait for the next tick), loads
-- stonehearth_expanded_ace, then:
--  A. off: 300 hearthlings, 100 game hours: ~1.386 firings per hearthling per game hour (the stock bug reproduced)
--  B. on, camp placed: first firing 1801-3600 game s after activate, then every game hour (gaps 3600 s + at most one
--     tick); mean rate 0.98-1.0 per game hour; the once-per-game-day log line says ~1.0
--  C. on, camp not placed (ACE's path): no firings until this player's camp is placed (another player's camp does
--     nothing); then the same timing as B; ACE's own listener is gone (one listener per hearthling)
--  D. destroy before the first firing: never fires; destroy from inside the burn (a death): no firing after it; the
--     live-timer count goes back to 0
--  E. an ace_consumption_component.lua whose activate moved: not applied, activate untouched
-- Usage: luarun.exe <lua dll> calorie_hourly_ace_test.lua <stock consumption_component.lua>
--        <ACE ace_consumption_component.lua> <stonehearth_expanded_ace_server.lua>
local STOCK_PATH, ACE_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, ACE_SRC, MOD_SRC = read(STOCK_PATH), read(ACE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local TICK = 22                                         -- game s per tick (4x at ~16 ticks/s: 200 ms / 9)
local seed = 4242
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end

local function parse(d)
   if type(d) == 'number' then return d end
   if d == '30m+30m' then return 1800 + rnd(1800) end   -- stock parse_duration: base + random part, rolled per call
   if d == '1h' then return 3600 end
   error('test calendar: unknown duration ' .. tostring(d))
end
local function new_timer(dur, fn, repeating)
   local t = { expire = W.now + dur, dur = dur, fn = fn, repeating = repeating, active = true }
   function t:destroy() self.active = false end
   if W.firing then W.pending[#W.pending + 1] = t else W.timers[#W.timers + 1] = t end
   return t
end
local function advance(seconds)
   local stop = W.now + seconds
   while W.now < stop do
      W.now = W.now + TICK
      W.firing, W.pending = true, {}
      local keep = {}
      for _, t in ipairs(W.timers) do
         if t.active and t.expire <= W.now then
            if t.repeating then t.expire = W.now + t.dur else t.active = false end
            t.fn()
         end
         if t.active then keep[#keep + 1] = t end
      end
      for _, t in ipairs(W.pending) do if t.active then keep[#keep + 1] = t end end
      W.timers, W.firing = keep, false
   end
end

local function world(mode, ace_src)
   W = { log = {}, listen = {}, now = 0, timers = {}, pending = {}, camp = {}, pop_listeners = {} }
   _G.stonehearth_expanded_ace = nil
   _G.class = class
   _G._radiant = { csg = { Point3 = setmetatable({}, { __call = function() return {} end }), Region3 = {}, Cube3 = {}, Color4 = {} },
                   math = { get_default_rng = function() return {} end } }
   local population = {}
   _G.stonehearth = {
      constants = { building = { plan_job_status = {}, building_status = {} },
                    food = { HUNGRY = 1, FAMISHED = 0, MALNOURISHED = -10, HOURLY_ENERGY_LOSS = 1, HOURLY_HP_LOSS = 5 },
                    drink_satiety = {} },
      calendar = {
         set_timer = function(_, reason, d, fn) return new_timer(parse(d), fn, false) end,
         set_interval = function(_, reason, d, fn) return new_timer(parse(d), fn, true) end,   -- 3 parameters, as stock
         get_elapsed_time = function() return W.now end,
      },
      population = population,
      inventory = { get_inventory = function() return nil end },
   }
   function population:get_population(player_id)
      return { is_camp_placed = function() return W.camp[player_id] == true end }
   end
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_calorie_hourly_ace' then return mode end return d end,
               is_number = function(v) return type(v) == 'number' end },
      events = { listen = function(obj, ev, a, b)
                    if obj == radiant then
                       W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end }
                       return { destroy = function() end }
                    end
                    if obj == population then
                       local l = { ev = ev, fn = b and function(args) b(a, args) end or a, active = true }
                       W.pop_listeners[#W.pop_listeners + 1] = l
                       return { destroy = function() l.active = false end }
                    end
                    return { destroy = function() end }
                 end,
                 trigger_async = function() end, trigger = function() end },
      entities = { get_entity_data = function() return nil end, get_player_id = function(e) return e:get_player_id() end },
      set_realtime_timer = function() return { destroy = function() end } end,
   }
   local C = assert(loadstring(STOCK_SRC, '@stonehearth/components/consumption/consumption_component.lua'))()
   local real_require = require
   _G.require = function(p) if p == 'stonehearth.components.consumption.consumption_component' then return C end return real_require(p) end
   local Ace = assert(loadstring(ace_src or ACE_SRC, '@stonehearth_ace/monkey_patches/ace_consumption_component.lua'))()
   _G.require = real_require
   for k, v in pairs(Ace) do if type(v) == 'function' then C[k] = v end end   -- radiant.mixin
   W.C, W.ace_activate = C, C.activate
   radiant.mods = { require = function(p)
      if p == 'stonehearth.components.consumption.consumption_component' then return C end
      return nil
   end, load_script = function() error('not stubbed') end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
   -- test-only stubs on the class (after the patch): what activate touches besides the timer, and a burn counter
   C._on_max_calories_changed = function() end
   C._on_hourly = function(self)
      self.fired[#self.fired + 1] = W.now
      if self.die_at_firing and #self.fired == self.die_at_firing then self:destroy_timer() end
   end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function find(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local function hearthling(player)
   local e = { player = player or 'player_1' }
   function e:get_player_id() return self.player end
   function e:get_component() return { get_value = function() return 0 end } end
   local c = setmetatable({ _entity = e, _sv = {}, fired = {} }, { __index = W.C })
   function c:destroy_timer()   -- as stock's destroy for the timer, plus ACE's for its camp listener
      if self._hour_listener then self._hour_listener:destroy(); self._hour_listener = nil end
      if self._camp_placed_listener then self._camp_placed_listener:destroy(); self._camp_placed_listener = nil end
   end
   c.activated_at = W.now
   c:activate()
   return c
end
local function camp_placed(player)
   W.camp[player] = true
   for _, l in ipairs(W.pop_listeners) do if l.active and l.ev == 'stonehearth:population:camp_placed' then l.fn({ player_id = player }) end end
end
local function rate(list, hours) local n = 0 for _, c in ipairs(list) do n = n + #c.fired end return n / #list / hours end
local function check_hourly(c, from, label)
   expect(#c.fired >= 2, label .. ': fired at least twice')
   local first = c.fired[1] - from
   expect(first >= 1801 and first <= 3600 + TICK, string.format('%s: first firing %d s after the start (1801-3600)', label, first))
   for i = 2, #c.fired do
      local gap = c.fired[i] - c.fired[i - 1]
      expect(gap >= 3600 and gap <= 3600 + TICK, string.format('%s: gap %d s at firing %d (3600-%d)', label, gap, i, 3600 + TICK))
   end
end
local function check_spread(list, from, label)   -- the first delay is rolled per hearthling ('30m+30m'), not a fixed hour
   local lo, hi = math.huge, -math.huge
   for _, c in ipairs(list) do local f = c.fired[1] - from; lo = math.min(lo, f); hi = math.max(hi, f) end
   expect(lo < 2200 and hi > 3200, string.format('%s: first firings spread %d-%d s (expected below 2200 and above 3200)', label, lo, hi))
   return lo, hi
end
local function day_lines()
   local out = {}
   for _, l in ipairs(W.log) do
      local per = l:match('([%d%.]+) per timer per game hour')
      if per then out[#out + 1] = { line = l, per = tonumber(per), live = tonumber(l:match('(%d+) live timers')) } end
   end
   return out
end

-- A: off
world(0)
expect(has('calorie_hourly_ace: NOT applied (off'), 'A: off')
expect(W.C.activate == W.ace_activate, 'A: activate untouched')
W.camp.player_1 = true
local list = {}
for i = 1, 300 do list[i] = hearthling() end
advance(100 * 3600)
local r = rate(list, 100)
expect(r > 1.30 and r < 1.47, string.format('A: stock rate %.3f per game hour (expected ~1.386)', r))
print(string.format('A ok (off: %.3f firings per hearthling per game hour, the stock bug)', r))

-- B: on, camp placed
world(1)
expect(has('calorie_hourly_ace: applied'), 'B: applied')
expect(W.C.activate ~= W.ace_activate, 'B: activate patched')
W.camp.player_1 = true
list = {}
for i = 1, 300 do list[i] = hearthling() end
advance(100 * 3600)
r = rate(list, 100)
for i, c in ipairs(list) do check_hourly(c, 0, 'B hearthling ' .. i) end
local blo, bhi = check_spread(list, 0, 'B')
expect(r >= 0.98 and r <= 1.0, string.format('B: rate %.3f per game hour (0.98-1.0)', r))
expect(has('calorie_hourly_ace: patched code is running'), 'B: first-run line')
local day = find('per timer per game hour')
local per = day and tonumber(day:match('([%d%.]+) per timer per game hour'))
expect(per and per > 0.97 and per <= 1.01, 'B: day line ~1.0: ' .. tostring(day))
print(string.format('B ok (on: %.3f per game hour; first firings %d-%d s, then every 3600-%d s; day line: %s)', r, blo, bhi, 3600 + TICK, day))

-- C: on, camp not placed yet (ACE's path)
world(1)
list = {}
for i = 1, 50 do list[i] = hearthling() end
local n_listeners = 0
for _, l in ipairs(W.pop_listeners) do if l.active then n_listeners = n_listeners + 1 end end
expect(n_listeners == 50, 'C: one camp listener per hearthling (ACE\'s replaced, not added to): ' .. n_listeners)
advance(10 * 3600)
for _, c in ipairs(list) do expect(#c.fired == 0, 'C: no firing before the camp') end
camp_placed('player_2')
advance(5 * 3600)
for _, c in ipairs(list) do expect(#c.fired == 0, 'C: another player\'s camp does nothing') end
local placed_at = W.now
camp_placed('player_1')
advance(50 * 3600)
for i, c in ipairs(list) do check_hourly(c, placed_at, 'C hearthling ' .. i) end
check_spread(list, placed_at, 'C')
n_listeners = 0
for _, l in ipairs(W.pop_listeners) do if l.active then n_listeners = n_listeners + 1 end end
expect(n_listeners == 0, 'C: listeners gone after the camp')
print(string.format('C ok (no firing before this player\'s camp; then %.3f per game hour, hourly)', rate(list, 50)))

-- D: destroy
world(1)
W.camp.player_1 = true
local early = hearthling()
advance(1000)
early:destroy_timer()
local dying = hearthling()
dying.die_at_firing = 3
local first_die = hearthling()
first_die.die_at_firing = 1                   -- destroyed inside the one-shot (the interval is armed before the burn)
local other = hearthling()
local survivor = hearthling()
advance(20 * 3600)
expect(#early.fired == 0, 'D: destroyed before the first firing: never fired')
expect(#dying.fired == 3, 'D: destroyed inside its 3rd burn: no firing after it (' .. #dying.fired .. ')')
expect(#first_die.fired == 1, 'D: destroyed inside its first burn (the one-shot): no firing after it (' .. #first_die.fired .. ')')
other:destroy_timer()
advance(30 * 3600)
local dl = day_lines()
expect(#dl >= 2, 'D: two day lines while the survivor lives (' .. #dl .. ')')
local last = dl[#dl]
expect(last.live == 1, 'D: live count back to the survivor alone: ' .. last.line)
-- 1-4 timers: each window can count one firing more or less per timer than its timer-hours (phase), so +-10 % here;
-- the stock rate (1.386) stays far outside. D2 checks the tight bound with 100 timers.
for _, d in ipairs(dl) do expect(d.per > 0.9 and d.per <= 1.1, 'D: day line ~1.0 with deaths in the window: ' .. d.line) end
survivor:destroy_timer()
local before = #W.log
advance(48 * 3600)
for i = before + 1, #W.log do expect(not W.log[i]:find('firings in', 1, true), 'D: no day line once nothing fires') end
expect(#other.fired >= 15 and #other.fired <= 21, 'D: other fired hourly until destroyed (' .. #other.fired .. ')')
print('D ok (early destroy: 0 firings; death in the 1st / 3rd burn: 1 / 3; day lines with deaths: '
      .. table.concat((function() local t = {} for _, d in ipairs(dl) do t[#t + 1] = string.format('%.3f (%d live)', d.per, d.live) end return t end)(), ', ') .. ')')

-- D2: births and deaths inside a measured day do not skew the day line
world(1)
W.camp.player_1 = true
list = {}
for i = 1, 100 do list[i] = hearthling() end
advance(30 * 3600)
for i = 1, 50 do list[i]:destroy_timer() end
advance(10 * 3600)
for i = 1, 50 do list[#list + 1] = hearthling() end
advance(60 * 3600)
dl = day_lines()
expect(#dl >= 3, 'D2: day lines (' .. #dl .. ')')
for _, d in ipairs(dl) do expect(d.per > 0.95 and d.per <= 1.01, 'D2: day line ~1.0 with births / deaths: ' .. d.line) end
print('D2 ok (day lines with 50 deaths and 50 births: '
      .. table.concat((function() local t = {} for _, d in ipairs(dl) do t[#t + 1] = string.format('%.3f', d.per) end return t end)(), ', ') .. ')')

-- E: moved
world(1, '\n' .. ACE_SRC)
expect(has('calorie_hourly_ace: NOT applied (ConsumptionComponent:activate is not the ACE 0.9.6.21b one'), 'E: not applied when moved')
expect(W.C.activate == W.ace_activate, 'E: untouched')
print('E ok')
print('PASS')

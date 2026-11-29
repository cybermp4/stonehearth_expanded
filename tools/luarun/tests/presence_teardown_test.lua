-- Offline test for stonehearth_expanded_ace presence_teardown (PATCH 9, error path only; AOC list V-111, catalogue H1).
-- Loads the real ACE 0.9.6.21b monkey_patches/ace_presence_service.lua (workshop 1577375188), mixes it into a fake stock
-- PresenceService, loads stonehearth_expanded_ace, then:
--  A. applied; with the presence component there, 2,000 random states (is_multiplayer true / false / nil, set in
--     between): the patched function returns exactly ACE's value every time
--  B. the error paths (ACE raises; checked with pcall): component gone, entity invalid (its get_component raises, as the
--     engine's does), no presence entity, no _sv: the patched one answers the last value it returned, or false if it
--     never answered; one log line for the first time, not one per call
--  C. an ace_presence_service.lua whose function moved: not applied, ACE's function untouched
-- Usage: luarun.exe <lua dll> presence_teardown_test.lua <ACE ace_presence_service.lua> <stonehearth_expanded_ace_server.lua>
local ACE_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACE_SRC, MOD_SRC = read(ACE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local ACE_NAME = '@stonehearth_ace/monkey_patches/ace_presence_service.lua'

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end

local function world(ace_src)
   W = { log = {}, listen = {} }
   _G.stonehearth_expanded_ace = nil
   _G.class = class
   _G._radiant = { csg = { Point3 = setmetatable({}, { __call = function() return {} end }), Region3 = {}, Cube3 = {}, Color4 = {} },
                   math = { get_default_rng = function() return {} end } }
   _G.stonehearth = { constants = { building = { plan_job_status = {}, building_status = {} } } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) return d end, is_number = function(v) return type(v) == 'number' end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function() end, trigger = function() end },
      entities = {},
      set_realtime_timer = function() return { destroy = function() end } end,
   }
   local PS = {}                                                   -- stock PresenceService (no is_multiplayer)
   function PS:set_multiplayer(enabled)
      self._sv._presence_entity:get_component('stonehearth:presence')._sv.is_multiplayer = enabled
   end
   local Ace = assert(loadstring(ace_src or ACE_SRC, ACE_NAME))()
   for k, v in pairs(Ace) do if type(v) == 'function' then PS[k] = v end end   -- radiant.mixin
   W.PS, W.ace = PS, PS.is_multiplayer
   radiant.mods = { require = function(p)
      if p == 'stonehearth.services.server.presence.presence_service' then return PS end
      return nil
   end, load_script = function() error('not stubbed') end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- a presence entity as the engine has it: get_component raises once the entity is invalid
local function presence_entity(mp)
   local comp = { _sv = { is_multiplayer = mp } }
   local e = { valid = true, comp = comp }
   function e:is_valid() return self.valid end
   function e:get_component(n)
      if not self.valid then error("std::logic_error: 'invalid reference in native get_component'") end
      if n == 'stonehearth:presence' then return self.comp end
      return nil
   end
   return e
end
local function service(mp) return setmetatable({ _sv = { _presence_entity = presence_entity(mp) } }, { __index = W.PS }) end

-- A
world()
expect(has('presence_teardown: applied'), 'A: applied')
expect(W.PS.is_multiplayer ~= W.ace, 'A: patched')
local s = service(false)
local seed, n = 12345, 0
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
local VALUES = { true, false, nil }
for i = 1, 2000 do
   s:set_multiplayer(VALUES[rnd(3)])
   local want = W.ace(s)
   local got = s:is_multiplayer()
   expect(want == got, string.format('A: step %d: ACE %s, patched %s', i, tostring(want), tostring(got)))
   n = n + 1
end
expect(not has('presence_teardown: is_multiplayer asked'), 'A: no guard line on the normal path')
print(string.format('A ok (%d answers identical to ACE)', n))

-- B
local function teardown_case(name, break_it, last)
   local sv = service(last)
   if last ~= 'never' then
      expect(sv:is_multiplayer() == last, 'B: ' .. name .. ': normal answer first')
   end
   break_it(sv)
   expect(not pcall(W.ace, sv), 'B: ' .. name .. ': ACE raises')
   local ok, got = pcall(sv.is_multiplayer, sv)
   local want = false
   if last ~= 'never' and last then want = last end
   expect(ok and got == want, string.format('B: %s: patched answers %s (got %s %s)', name, tostring(want), tostring(ok), tostring(got)))
end
teardown_case('component gone after a multiplayer answer', function(sv) sv._sv._presence_entity.comp = nil end, true)
teardown_case('component gone after a single-player answer', function(sv) sv._sv._presence_entity.comp = nil end, false)
teardown_case('entity invalid', function(sv) sv._sv._presence_entity.valid = false end, true)
teardown_case('no presence entity', function(sv) sv._sv._presence_entity = nil end, false)
teardown_case('no _sv', function(sv) sv._sv = nil end, true)
teardown_case('never answered before', function(sv) sv._sv._presence_entity.comp = nil end, 'never')
local gone = service(false)
gone._sv._presence_entity.comp = nil
for i = 1, 500 do gone:is_multiplayer() end
expect(count('presence_teardown: is_multiplayer asked without a presence component') == 1, 'B: one log line for 506 guarded calls')
print('B ok (component gone, entity invalid, no entity, no _sv, never answered: last answer or false; ACE raises in each)')

-- C
world('\n' .. ACE_SRC)
expect(has('presence_teardown: NOT applied (is_multiplayer is not the ACE 0.9.6.21b one'), 'C: not applied when moved')
expect(W.PS.is_multiplayer == W.ace, 'C: untouched')
print('C ok')
print('PASS')

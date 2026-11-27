-- Offline test for stonehearth_expanded_ace heal_effect_stop (PATCH 19, opt-in, visual). Loads the REAL workshop ACE 0.9.6.21b
-- ai/actions/combat/execute_heal_action.lua and ai/actions/health/heal_entity_adjacent_with_magic_action.lua, with fake
-- combat service, effect managers and game timers.
--  A. off by default: not applied
--  B. on, ranged heal: ACE's _heal runs (the heal is applied); the target's endless effect of the heal's target effect name
--     gets a stop at its JSON's latest end time (1200 ms); a finite effect, another name and another entity are untouched;
--     the timer stops it; a second heal does not schedule the same effect twice; an effect stopped meanwhile is left alone
--  C. on, magic heal with a custom target effect from medic_capabilities
--  D. moved ACE functions: not applied
-- Usage: luarun.exe <lua dll> heal_effect_stop_test.lua <ACE execute_heal_action.lua> <ACE heal_entity_adjacent_with_magic_action.lua>
--        <stonehearth_expanded_ace_server.lua>
local R_PATH, M_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local R_SRC, M_SRC, MOD_SRC = read(R_PATH), read(M_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, timers = {}, healed = 0, mgrs = {} }
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
_G.class = class
_G._radiant = { om = { Entity = {} }, csg = { Point3 = setmetatable({}, { __call = function() return {} end }) }, math = { get_default_rng = function() return {} end } }
_G.stonehearth = { calendar = { parse_duration = function() return 43200 end, debug_game_seconds_to_realtime = function(_, s) return s * 1000 end },
   constants = { effects = { SINGLE_TARGET_HEAL = 'stonehearth:effects:heal:single_target' } },
   combat = { apply_buffs = function() end, calculate_healing = function() return 10 end, heal = function() W.healed = W.healed + 1; return true end },
}
local JSON = { ['stonehearth:effects:heal:single_target'] = { tracks = { a = { type = 'cubemitter', loop = true, start_time = 0, end_time = 1000 },
                                                                        b = { type = 'cubemitter', loop = true, start_time = 400, end_time = 1200 } } },
               ['test:effects:tome_heal'] = { tracks = { a = { type = 'cubemitter', loop = true, end_time = 3000 } } } }
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_heal_effect_stop' and W.on ~= nil then return W.on end return d end, is_number = function(v) return type(v) == 'number' end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                 return { destroy = function() end } end, trigger_async = function() end },
   resources = { load_json = function(p) return JSON[p] end },
   gamestate = { set_timer = function(name, ms, fn) local t = { ms = ms, fn = fn }; W.timers[#W.timers + 1] = t; return t end },
   effects = { get_effect_mgr = function(e) local m = W.mgrs[e]; if not m then m = { _effects = {} }; W.mgrs[e] = m end; return m end },
}
local real_require = require
local function load(src, name)
   _G.require = function(p)
      if p == 'stonehearth.services.server.combat.heal_context' then return function() return {} end end
      if p == 'stonehearth.constants' then return stonehearth.constants end
      if p == 'stonehearth_ace.ai.lib.healing_lib' then return { get_conditions_needing_cure = function() return {} end, cure_conditions = function() end, heal_target = function() W.healed = W.healed + 1 end } end
      return real_require(p)
   end
   local cls = assert(loadstring(src, name))()
   _G.require = real_require
   return cls
end
local function apply(Ranged, Magic, on)
   W.log, W.on = {}, on
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { load_script = function(p)
      if p:find('execute_heal_action', 1, true) then return Ranged end
      if p:find('heal_entity_adjacent_with_magic', 1, true) then return Magic end
      error('not stubbed ' .. p) end, require = function() return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function entity() local e = { valid = true }; function e:is_valid() return self.valid end; function e:add_component() return { start_cooldown = function() end } end; return e end
local function effect(target, name, finite)
   local mgr = radiant.effects.get_effect_mgr(target)
   local eff = { _name = name, _effect_path = name, _finish_timer = finite and {} or nil, stopped = 0 }
   function eff:stop() self.stopped = self.stopped + 1; mgr._effects[self] = nil end
   mgr._effects[eff] = true
   return eff
end
local function loadR(pre) return load((pre or '') .. R_SRC, '@stonehearth_ace/ai/actions/combat/execute_heal_action.lua') end
local function loadM(pre) return load((pre or '') .. M_SRC, '@stonehearth_ace/ai/actions/health/heal_entity_adjacent_with_magic_action.lua') end

-- A
local R0, M0 = loadR(), loadM()
local r0 = R0._heal
apply(R0, M0, nil)
expect(has('heal_effect_stop: NOT applied (off') and R0._heal == r0, 'A: off by default')
print('A ok')

-- B
local R, M = loadR(), loadM()
apply(R, M, 1)
expect(has('heal_effect_stop: applied'), 'B: applied')
local healer, target, other = entity(), entity(), entity()
local endless = effect(target, 'stonehearth:effects:heal:single_target')
local finite = effect(target, 'stonehearth:effects:heal:single_target', true)
local other_name = effect(target, 'stonehearth:effects:sleep')
local other_entity = effect(other, 'stonehearth:effects:heal:single_target')
local self_r = setmetatable({ _heal_info = {} }, { __index = R })
self_r:_heal(healer, target, {})
expect(W.healed == 1, 'B: ACE heal applied')
expect(#W.timers == 1 and W.timers[1].ms == 1200, 'B: one stop at 1200 ms (latest end time): ' .. tostring(W.timers[1] and W.timers[1].ms))
self_r:_heal(healer, target, {})
expect(#W.timers == 1, 'B: the same effect is not scheduled twice')
W.timers[1].fn()
expect(endless.stopped == 1 and finite.stopped == 0 and other_name.stopped == 0 and other_entity.stopped == 0, 'B: only the endless heal effect of the target stopped')
expect(has('heal_effect_stop: 1 endless heal effects stopped after their end time'), 'B: log line')
local again = effect(target, 'stonehearth:effects:heal:single_target')
self_r:_heal(healer, target, {})
again:stop()                                                     -- stopped by someone else first
W.timers[2].fn()
expect(again.stopped == 1, 'B: an effect stopped meanwhile is left alone')
print('B ok')

-- C
W.timers = {}
local t2 = entity()
local tome = effect(t2, 'test:effects:tome_heal')
local self_m = setmetatable({}, { __index = M })
local okm, errm = pcall(M._heal, self_m, healer, t2, { target_effect = 'test:effects:tome_heal' })
expect(#W.timers == 1 and W.timers[1].ms == 3000, 'C: custom target effect stopped at 3000 ms' .. (okm and '' or (' (ACE _heal raised: ' .. tostring(errm) .. ')')))
W.timers[1].fn()
expect(tome.stopped == 1, 'C: stopped')
print('C ok')

-- D
local Rm, Mm = loadR('\n'), loadM('\n')
local rm = Rm._heal
apply(Rm, Mm, 1)
expect(has('heal_effect_stop: NOT applied (HealRangedInSight._heal is not the ACE 0.9.6.21b one') and Rm._heal == rm, 'D: moved')
print('D ok')
print('PASS')

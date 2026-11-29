-- Offline test for stonehearth_expanded_ace cleric_heal_unstick (PATCH 104, on by default, ends a stuck state only).
-- Loads the REAL workshop ACE ai/actions/combat/execute_heal_action.lua and ai/actions/health/
-- heal_entity_adjacent_with_magic_action.lua (0.9.6.21b and 0.9.6.22 have the same lines), with a fake combat service,
-- effects and game timers. Each heal's run is a coroutine: its stonehearth:run_effect wait is a yield (the thread is
-- suspended), resumed when the "effect finishes", or never (stuck).
--  A. on by default: applied; run / stop of both classes wrapped
--  B. a heal that finishes: ACE's run as before (cooldown, effects, impact timer, heal, run_effect); the watchdog (30 s,
--     game timer) is destroyed when the run returns; firing it anyway aborts nothing
--  C. a stuck ranged heal: at 30 s the run is aborted (ai:abort, once) and logged with the healer's effects; then the
--     engine's stop runs ACE's stop (effects stopped, assisting off)
--  D. a heal preempted mid-animation: stop ends the watchdog; no abort later
--  E. a stuck magic heal (bed patient): aborted, logged with the medic cast effect
--  F. an instance run again: the old watchdog goes; a healer gone by 30 s: no abort
--  G. off with mods.stonehearth.stonehearth_expanded_cleric_heal_unstick = 0; moved ACE functions: not applied (functions unchanged)
--  H. mutations of the fix (stop or the return no longer end the watchdog): B / D catch them
-- Usage: luarun.exe <lua dll> cleric_heal_unstick_test.lua <ACE execute_heal_action.lua>
--        <ACE heal_entity_adjacent_with_magic_action.lua> <stonehearth_expanded_ace_server.lua>
local R_PATH, M_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local R_SRC, M_SRC, MOD_SRC = read(R_PATH), read(M_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local W = { log = {}, gtimers = {}, ctimers = {}, healed = 0, effects = {}, mgrs = {}, assisting = {}, cooldowns = 0 }
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function timer_list(key)   -- the list is looked up at each call (reset() replaces it)
   return function(...)   -- radiant.gamestate.set_timer(name, ms, fn) and stonehearth.combat:set_timer(name, ms, fn)
      local a, ms, fn = { ... }, nil, nil
      for i = 1, select('#', ...) do
         if type(a[i]) == 'number' then ms, fn = a[i], a[i + 1]; break end
      end
      local t = { ms = ms, fn = fn, destroyed = false }
      function t:destroy() self.destroyed = true end
      function t:fire() if not self.destroyed then self.destroyed = true; self.fn() end end
      local list = W[key]; list[#list + 1] = t
      return t
   end
end
_G.class = class
_G._radiant = { om = { Entity = {} }, csg = { Point3 = setmetatable({}, { __call = function() return {} end }) }, math = { get_default_rng = function() return {} end } }
_G.stonehearth = {
   constants = { effects = { IN_PROGRESS_HEAL_CAST = 'test:in_progress_cast', IN_PROGRESS_HEAL = 'test:in_progress',
                             SINGLE_TARGET_HEAL = 'test:single_target', CAST_HEAL = 'combat_1h_heal' },
                 effect_times = { SINGLE_TARGET_HEAL_CAST_TIME = 2200 } },
   calendar = { parse_duration = function() return 28800 end, debug_game_seconds_to_realtime = function(_, s) return s * 1000 end },
   combat = { get_main_weapon = function() return { is_valid = function() return true end } end,
              in_range_and_has_line_of_sight = function() return true end,
              start_cooldown = function() W.cooldowns = W.cooldowns + 1 end,
              set_assisting = function(_, e, v) W.assisting[e] = v end,
              apply_buffs = function() end, calculate_healing = function() return 10 end,
              heal = function() W.healed = W.healed + 1; return true end },
}
local function effect_obj(e, name)
   local eff = { _name = name, stopped = 0, _running = true, _finish_timer = {} }
   function eff:stop() self.stopped = self.stopped + 1 end
   W.effects[#W.effects + 1] = eff
   local mgr = W.mgrs[e]
   if not mgr then mgr = { _effects = {} }; W.mgrs[e] = mgr end
   mgr._effects[eff] = true
   return eff
end
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_cleric_heal_unstick' and W.on ~= nil then return W.on end return d end,
            is_number = function(v) return type(v) == 'number' end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                 return { destroy = function() end } end, trigger_async = function() end },
   gamestate = { set_timer = timer_list("gtimers"), now = function() return 1000 end },
   effects = { run_effect = effect_obj, get_effect_mgr = function(e) return W.mgrs[e] end },
   entities = { turn_to_face = function() end,
                has_buff = function(e, b) return b == 'stonehearth:buffs:hidden:needs_medical_attention' and e.bedridden == true end,
                add_buff = function() end, get_player_id = function() return 'player_1' end },
}
stonehearth.combat.set_timer = timer_list("ctimers")
local real_require = require
local function load(src, name)
   _G.require = function(p)
      if p == 'stonehearth.services.server.combat.heal_context' then return function() return {} end end
      if p == 'stonehearth.constants' then return stonehearth.constants end
      if p == 'stonehearth_ace.ai.lib.healing_lib' then
         return { get_conditions_needing_cure = function() return {} end, cure_conditions = function() end,
                  heal_target = function() W.healed = W.healed + 1 end }
      end
      return real_require(p)
   end
   local cls = assert(loadstring(src, name))()
   _G.require = real_require
   return cls
end
local function apply(Ranged, Magic, on, mod_src)
   W.log, W.on = {}, on
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { load_script = function(p)
      if p:find('execute_heal_action', 1, true) then return Ranged end
      if p:find('heal_entity_adjacent_with_magic', 1, true) then return Magic end
      error('not stubbed ' .. p) end, require = function() return nil end }
   assert(loadstring(mod_src or MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function entity(name)
   local e = { valid = true, name = name }
   function e:is_valid() return self.valid end
   function e:get_component(c)
      if c == 'stonehearth:job' then
         return { get_curr_job_controller = function() return { get_medic_capabilities = function() return self.caps end } end }
      end
   end
   function e:add_component() return { start_cooldown = function() W.cooldowns = W.cooldowns + 1 end } end
   return setmetatable(e, { __tostring = function(s) return '(' .. s.name .. ')' end })
end
-- the AI side: one "thread" per run; ai:execute(run_effect) yields until resumed (the effect's finish timer)
local function fake_ai()
   local ai = { aborted = {}, executed = {} }
   function ai:set_status_text_key() end
   function ai:unprotect_argument() end
   function ai:execute(name, args) self.executed[#self.executed + 1] = name .. ' ' .. tostring(args and args.effect); coroutine.yield('suspended') end
   function ai:abort(msg) self.aborted[#self.aborted + 1] = msg end   -- (from a timer: outside the thread, as the engine allows)
   return ai
end
local function start(Class, inst, ai, e, args)
   local co = coroutine.create(function() Class.run(inst, ai, e, args) end)
   local ok, why = coroutine.resume(co)
   assert(ok, 'run raised: ' .. tostring(why))
   return co
end
local function watchdogs() local l = {} for _, t in ipairs(W.gtimers) do if t.ms == 30000 then l[#l + 1] = t end end return l end
local function loadR(pre) return load((pre or '') .. R_SRC, '@stonehearth_ace/ai/actions/combat/execute_heal_action.lua') end
local function loadM(pre) return load((pre or '') .. M_SRC, '@stonehearth_ace/ai/actions/health/heal_entity_adjacent_with_magic_action.lua') end
local function reset() W.gtimers, W.ctimers, W.effects, W.mgrs, W.healed, W.cooldowns, W.assisting = {}, {}, {}, {}, 0, 0, {} end

local function case_finishes(R, tag)   -- B: returns true when the fixed run behaves
   reset()
   local healer, patient = entity('cleric'), entity('patient')
   local inst = setmetatable({ _heal_info = { effect = 'combat_1h_heal', time_to_impact = 2200 } }, { __index = R })
   local ai = fake_ai()
   local co = start(R, inst, ai, healer, { target = patient })
   expect(coroutine.status(co) == 'suspended' and ai.executed[1] == 'stonehearth:run_effect combat_1h_heal', tag .. ': ACE run waits in run_effect')
   expect(W.cooldowns == 1 and W.assisting[healer] == true and #W.effects == 2 and #W.ctimers == 1, tag .. ': ACE run as before (cooldown, assisting, 2 effects, impact timer)')
   local wd = watchdogs()
   expect(#wd == 1 and not wd[1].destroyed, tag .. ': one 30 s watchdog while it runs')
   W.ctimers[1]:fire()
   expect(W.healed == 1, tag .. ': the heal lands (ACE impact timer)')
   assert(coroutine.resume(co))                                        -- the effect finished: run returns
   expect(coroutine.status(co) == 'dead', tag .. ': run returned')
   if not wd[1].destroyed then return false end
   wd[1]:fire()
   return #ai.aborted == 0
end
local function case_preempted(R, tag)   -- D: returns true when the fixed run behaves
   reset()
   local healer, patient = entity('cleric'), entity('patient')
   local inst = setmetatable({ _heal_info = { effect = 'combat_1h_heal', time_to_impact = 2200 } }, { __index = R })
   local ai = fake_ai()
   start(R, inst, ai, healer, { target = patient })                    -- (the thread is then dropped, as a preemption does)
   R.stop(inst, ai, healer, { target = patient })
   expect(W.assisting[healer] == false and W.effects[1].stopped == 1 and W.effects[2].stopped == 1, tag .. ': ACE stop ran')
   local wd = watchdogs()
   if not wd[1].destroyed then return false end
   wd[1]:fire()
   return #ai.aborted == 0
end

-- A
local R, M = loadR(), loadM()
local r_run, r_stop, m_run, m_stop = R.run, R.stop, M.run, M.stop
apply(R, M, nil)
expect(has('cleric_heal_unstick: applied') and has('cleric_heal_unstick: on'), 'A: on by default')
expect(R.run ~= r_run and R.stop ~= r_stop and M.run ~= m_run and M.stop ~= m_stop, 'A: run / stop of both classes wrapped')
print('A ok')

-- B
expect(case_finishes(R, 'B'), 'B: watchdog gone after the run returned, no abort')
expect(has('cleric_heal_unstick: patched code is running'), 'B: first-run line')
print('B ok')

-- C
reset()
local healer, patient = entity('cleric'), entity('patient')
local inst = setmetatable({ _heal_info = { effect = 'combat_1h_heal', time_to_impact = 2200 } }, { __index = R })
local ai = fake_ai()
local co = start(R, inst, ai, healer, { target = patient })
local anim = effect_obj(healer, 'combat_1h_heal'); anim._running = false   -- the animation's effect: finished, never resumed
W.ctimers[1]:fire()
local wd = watchdogs()
expect(#wd == 1 and wd[1].ms == 30000, 'C: watchdog of 30 s (game timer)')
wd[1]:fire()
expect(#ai.aborted == 1 and ai.aborted[1]:find('still running after 30 s', 1, true), 'C: aborted once: ' .. tostring(ai.aborted[1]))
local line = has('cleric_heal_unstick: ranged heal of (patient) by (cleric) still running after 30 s (heal effect combat_1h_heal; healer effects: ')
expect(line and line:find('combat_1h_heal (finished)', 1, true) and line:find('aborted (1 so far)', 1, true), 'C: log line with the healer effects: ' .. tostring(line))
expect(stonehearth_expanded_ace._cleric_heal_unstick.aborted == 1, 'C: counted')
R.stop(inst, ai, healer, { target = patient })                         -- the engine unwinds the aborted frame
expect(W.assisting[healer] == false and W.effects[1].stopped == 1 and W.effects[2].stopped == 1, 'C: ACE stop after the abort')
expect(coroutine.status(co) == 'suspended', 'C: (the engine drops the thread)')
print('C ok')

-- D
expect(case_preempted(R, 'D'), 'D: stop ended the watchdog, no abort later')
print('D ok')

-- E
reset()
local medic, bedded, bed = entity('medic'), entity('bedded'), entity('bed')
medic.caps = { cast_effect = 'test:cast_long', time_to_impact = 1500, health_healed = 50, cooldown = 1000 }
bedded.bedridden = true
function bed:get_component(c) if c == 'stonehearth:mount' then return { get_user = function() return bedded end } end end
local minst = setmetatable({}, { __index = M })
local mai = fake_ai()
start(M, minst, mai, medic, { container = bed })
expect(mai.executed[1] == 'stonehearth:run_effect test:cast_long', 'E: ACE magic run waits in run_effect')
W.ctimers[1]:fire()
expect(W.healed == 1, 'E: the magic heal lands')
watchdogs()[1]:fire()
expect(#mai.aborted == 1, 'E: aborted')
expect(has('cleric_heal_unstick: magic heal of (bed) by (medic) still running after 30 s (heal effect test:cast_long;'), 'E: log line')
M.stop(minst, mai, medic, { container = bed })
print('E ok')

-- F
reset()
local again = setmetatable({ _heal_info = { effect = 'combat_1h_heal', time_to_impact = 2200 } }, { __index = R })
local fai = fake_ai()
start(R, again, fai, healer, { target = patient })                     -- a run whose frame was dropped without stop
start(R, again, fai, healer, { target = patient })                     -- the same instance runs again
local two = watchdogs()
expect(#two == 2 and two[1].destroyed and not two[2].destroyed, 'F: the old watchdog goes with the new run')
two[1]:fire()
expect(#fai.aborted == 0, 'F: the old one aborts nothing')
healer.valid = false
two[2]:fire()
expect(#fai.aborted == 0, 'F: a healer gone by then: no abort')
healer.valid = true
print('F ok')

-- G
local Ro, Mo = loadR(), loadM()
local ro, mo = Ro.run, Mo.run
apply(Ro, Mo, 0)
expect(has('cleric_heal_unstick: NOT applied (off') and Ro.run == ro and Mo.run == mo, 'G: off with the switch = 0')
local Rm, Mm = loadR('\n'), loadM()
local rm = Rm.run
apply(Rm, Mm, nil)
expect(has('cleric_heal_unstick: NOT applied (HealRangedInSight run / stop are not the ACE') and Rm.run == rm, 'G: moved ranged functions')
local Rk, Mk = loadR(), loadM('\n')
local mk = Mk.run
apply(Rk, Mk, nil)
expect(has('cleric_heal_unstick: NOT applied (HealEntityAdjacentWithMagic run / stop are not the ACE') and Mk.run == mk, 'G: moved magic functions')
print('G ok')

-- H: the checks above catch a broken fix
local function mutate(from, to)
   local s, k = MOD_SRC:gsub(from, to, 1)
   assert(k == 1, 'mutation anchor not found: ' .. from)
   return s
end
local stop_anchor = "Class%.stop = function%(self, ai, entity, args%)\n         end_watch%(self, rawget%(self, '_stonehearth_expanded_heal_watch'%)%)\n"
local ret_anchor = "         ace_run%(self, ai, entity, args%)\n         end_watch%(self, w%)"
local Rh1, Mh1 = loadR(), loadM()
apply(Rh1, Mh1, nil, mutate(stop_anchor, 'Class.stop = function(self, ai, entity, args)\n'))
expect(has('cleric_heal_unstick: applied') and not case_preempted(Rh1, 'H1'), 'H: a stop that keeps the watchdog is caught (D)')
local Rh2, Mh2 = loadR(), loadM()
apply(Rh2, Mh2, nil, mutate(ret_anchor, '         ace_run(self, ai, entity, args)'))
expect(has('cleric_heal_unstick: applied') and not case_finishes(Rh2, 'H2'), 'H: a return that keeps the watchdog is caught (B)')
print('H ok')
print('PASS')

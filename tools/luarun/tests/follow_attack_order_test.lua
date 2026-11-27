-- Offline test for stonehearth_expanded_ace PATCH 38 follow_attack_order (GAMEPLAY, opt-in; play-test note 29). Loads the
-- REAL Workshop ACE find_target_observer.lua, the REAL stock combat_server_commands_service.lua (with the real
-- combat_commands_lib; its task creation stubbed) and the REAL stonehearth_expanded_ace_server.lua, in a fake world (sight
-- sensor, aggro table, combat state, AI task group, game clock and timers). An archer sees a near goblin (8 blocks) and
-- a far one (21 blocks); by score its own target is the near one.
--  A. on by default; off (0): the observer is unchanged; with an attack order on the far goblin it still takes the near one
--  B. on:
--     1 an individual attack order on the far goblin (the real _issue_move_event): the observer re-checks at once and
--       takes the far goblin as its target (primary target + its attack task); log line
--     2 the near goblin hits the archer: the ordered target stays (mandatory, no 2x switch test)
--     3 the ordered goblin dies (aggro table remove): normal choice at once (the near goblin)
--     4 the order is cancelled: within the 1 s check, normal choice resumes
--     5 a party attack order (no individual command): followed
--     6 an individual move command with a party attack order: not followed (the individual command overrides)
--     7 passive stance: not followed (no own target, as ACE)
--     8 with PATCH 23 stale_target_drop_ace on too: the ordered goblin out of sight stays the target past the grace
--       time; after the order is cancelled the out-of-sight goblin is dropped
--     9 ranged shots counted (ordered vs others), one log line a minute at most
--  C. stand-downs: the stock observer file and a moved ACE observer -> not applied
-- Usage: luarun.exe <lua dll> follow_attack_order_test.lua <ACE find_target_observer.lua> <stock find_target_observer.lua>
--        <stock combat_server_commands_service.lua> <stock combat_commands_lib.lua> <stonehearth_expanded_ace_server.lua>
local ACE_PATH, STOCK_PATH, CSCS_PATH, CCL_PATH, ACEFIX_PATH = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACE_SRC, STOCK_SRC, CSCS_SRC, CCL_SRC, ACEFIX_SRC = read(ACE_PATH), read(STOCK_PATH), read(CSCS_PATH), read(CCL_PATH), read(ACEFIX_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, t = 100000, rt = 1000, timers = {}, entities = {}, stance = 'aggressive' }
local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
nolog.set_prefix = function() return nolog end
nolog.set_entity = function() return nolog end

local P = {}
P.__index = P
local function pt(x, y, z) return setmetatable({ x = x, y = y or 0, z = z or 0 }, P) end
function P:distance_to(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end
function P:distance_to_squared(o) local d = self:distance_to(o); return d * d end
local Point3 = setmetatable({}, { __call = function(_, a, b, c) if type(a) == 'table' then return pt(a.x, a.y, a.z) end return pt(a, b, c) end })
local Entity = {}

local NEXT_ID = 1000
local function entity(name, at)
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, name = name, valid = true, at = at, comps = {}, is_entity = true }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_component(n) return self.comps[n] end
   function e:add_component(n) return self.comps[n] end
   e.comps.mob = { get_world_grid_location = function() return e.at end }
   setmetatable(e, { __tostring = function(s) return s.name end })
   W.entities[e.id] = e
   return e
end

local constants = { combat = { NOT_WITHIN_LEASH_PENALTY_MULTIPLIER = 10, FOCUS_FIRE_MAX_MULTIPLIER = 2.0, MIN_MENACE_FOR_COMBAT = 0.01,
                               CHANGE_TARGET_THRESHOLD_PLAYER = 2.0, CHANGE_TARGET_THRESHOLD_NPC = 1.2 } }
_G.class = class
_G._radiant = { csg = { Point3 = Point3 }, om = { Entity = Entity } }
_G.radiant = {
   class = class,
   validator = { expect_argument_types = function() end },
   log = { create_logger = function() return nolog end, write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },
   util = { get_config = function(_, d) return d end,
            get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end,
            is_a = function(o, cls) return cls == Entity and type(o) == 'table' and o.is_entity == true end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and (ev == 'radiant:required_loaded' or ev == 'stonehearth_ace:server:required_loaded') then W.required_loaded = function() b(a) end end
                 return { destroy = function() end } end,
              listen_once = function() return { destroy = function() end } end,
              trigger_async = function() end },
   entities = { get_sight_sensor = function(e) return e.sensor end,
                get_world_location = function(e) return e.at end,
                get_entity = function(id) return W.entities[id] end,
                has_property = function() return false end,
                exists_in_world = function(e) return e.valid and not e.off_world end,
                trace_grid_location = function(e) local tr = {}; function tr:on_changed(fn) e.moved = fn; return self end; function tr:destroy() end; return tr end },
   gamestate = { now = function() return W.t end,
                 set_timer = function(_, ms, fn)
                    local tm = { at = W.t + ms, fn = fn, alive = true }
                    function tm:destroy() self.alive = false end
                    W.timers[#W.timers + 1] = tm
                    return tm
                 end },
   set_realtime_interval = function() return { destroy = function() end } end,
   assert = function(c, f, ...) if not c then error(string.format(f or "assert", ...), 2) end end,
   get_realtime = function() return W.rt end,
}
local function advance(ms)                                         -- move the game clock, firing due timers in order
   local target_t = W.t + ms
   while true do
      local best
      for _, tm in ipairs(W.timers) do if tm.alive and tm.at <= target_t and (not best or tm.at < best.at) then best = tm end end
      if not best then break end
      W.t = best.at
      best.alive = false
      best.fn()
   end
   W.t = target_t
end
_G.stonehearth = {
   constants = constants,
   player = { is_npc = function() return false end, are_entities_hostile = function() return true end },
   combat = { get_stance = function() return W.stance end,
              set_primary_target = function(_, e, t) e.combat_state.primary = t end,
              get_assaulting = function() return false end },
}
local real_require = require
local function with_requires(map, fn)
   _G.require = function(p) local v = map[p]; if v ~= nil then return v end return real_require(p) end
   local ok, r = pcall(fn)
   _G.require = real_require
   assert(ok, r)
   return r
end
local CCL = assert(loadstring(CCL_SRC, '@stonehearth/lib/combat_commands/combat_commands_lib.lua'))()
local function load_cscs()
   return with_requires({ ['lib.entity_forms.entity_forms_lib'] = {}, ['lib.combat_commands.combat_commands_lib'] = CCL },
      function() return assert(loadstring(CSCS_SRC, '@stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua'))() end)
end
local function load_observer(src, chunk)
   return with_requires({ ['stonehearth.constants'] = constants }, function() return assert(loadstring(src, chunk))() end)
end
-- the service instance (the real class; task creation stubbed: no AI tasks here)
local function service(CSCS)
   local svc = setmetatable({ _sv = { individual_commands = {}, party_commands = {}, individual_markers = {}, party_markers = {} },
                              __saved_variables = { mark_changed = function() end }, _tasks_by_entity = {} }, CSCS)
   svc._issue_command_to_unit = function() end
   stonehearth.combat_server_commands = svc
   return svc
end
local AR = { _shoot = function(self, attacker, target) W.shot = (W.shot or 0) + 1; return 'shot' end }
local function apply(FTO, CSCS, cfg)
   W.log, W.cfg = {}, cfg or {}
   _G.aoc = nil
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { load_script = function(uri)
                       if uri == 'stonehearth:observers:find_target' or uri == 'stonehearth/ai/observers/find_target_observer.lua' then return FTO end
                       if uri == 'stonehearth/ai/actions/combat/attack_ranged_action.lua' then return AR end
                       error('not stubbed ' .. tostring(uri)) end,
                    require = function(p)
                       if p == 'stonehearth.services.server.combat_server_commands.combat_server_commands_service' then return CSCS end
                       return nil end }
   assert(loadstring(ACEFIX_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- an archer with its sensor, aggro table, combat state and AI task group; an observer of class FTO on it; two goblins
local function world(FTO)
   W.timers = {}
   W.stance = 'aggressive'
   local unit = entity('archer', pt(0, 0, 0))
   unit.sight = {}
   local traces = {}
   unit.sensor = { contains_contents = function(_, id) return unit.sight[id] == true end,
                   trace_contents = function() local tr = {}; function tr:on_added(fn) traces.added = fn; return self end
                                                function tr:on_removed(fn) traces.removed = fn; return self end
                                                function tr:destroy() end; return tr end }
   local entries = {}
   local aggro = { get_entries = function() return entries end,
                   get_value = function(_, t) local e = entries[t:get_id()]; return e and e.value end,
                   contains = function(_, t) return t ~= nil and entries[t:get_id()] ~= nil end }
   unit.combat_state = { get_primary_target = function(self) return self.primary end, get_leash_data = function() return nil end }
   unit.tasks = {}
   local ai = { get_task_group = function()
      return { create_task = function(_, name, args)
         local task = { args = args, destroyed = false }
         function task:once() return self end
         function task:notify_completed() return self end
         function task:start() unit.tasks[#unit.tasks + 1] = self; return self end
         function task:get_args() return self.args end
         function task:destroy() self.destroyed = true end
         return task end } end }
   unit.comps['stonehearth:target_tables'] = { get_target_table = function() return aggro end }
   unit.comps['stonehearth:combat_state'] = unit.combat_state
   unit.comps['stonehearth:ai'] = ai
   local obs = setmetatable({ _sv = {} }, FTO)
   obs:initialize()
   obs:create(unit)
   obs:activate()
   obs:post_activate()
   local w = { unit = unit, obs = obs }
   function w.see(t)
      if not entries[t:get_id()] then
         entries[t:get_id()] = { entity = t, value = t.menace }
         obs:_on_target_table_changed({ 'modify', t:get_id(), t })
      end
      unit.sight[t:get_id()] = true
      traces.added(t:get_id(), t)
   end
   function w.lose(t) unit.sight[t:get_id()] = nil; traces.removed(t:get_id()) end
   function w.hit(t, damage)
      entries[t:get_id()].value = entries[t:get_id()].value + damage
      obs:_on_target_table_changed({ 'modify', t:get_id(), t })
   end
   function w.die(t)
      t.valid = false
      entries[t:get_id()] = nil
      obs:_on_target_table_changed({ 'remove', t:get_id(), t })
   end
   function w.primary() return unit.combat_state.primary end
   function w.task() local tk = unit.tasks[#unit.tasks]; return tk and not tk.destroyed and tk.args.target or nil end
   w.near = entity('near goblin', pt(8, 0, 0)); w.near.menace = 5        -- score 5 / 8 = 0.625
   w.far = entity('far goblin', pt(21, 0, 0)); w.far.menace = 5          -- score 5 / 21 = 0.238
   w.see(w.near); w.see(w.far)
   expect(w.primary() == w.near and w.task() == w.near, 'setup: the own target is the near goblin')
   return w
end
local function order(svc, unit, target, party)   -- the real _issue_move_event, as attack_target_entity / party commands call it
   if party then
      svc:_issue_move_event(unit, target, 'stonehearth:party_unit_attack_entity', 'party', party)
   else
      svc:_issue_move_event(unit, target, 'stonehearth:unit_attack_entity', 'individual', nil)
   end
end

-- PATCH 23 stale_target_drop_ace and PATCH 68 swimming_target_skip (on by default since 2026-11-22) wrap the same
-- observer's target score / sensor handler: off here except in B8 (PATCH 23 with this one), so A is ACE's observer
-- and B1-B7 / B9 this patch alone, as before
local ON = { ['mods.stonehearth.stonehearth_expanded_follow_attack_order'] = 1,
             ['mods.stonehearth.stonehearth_expanded_stale_target_drop_ace'] = 0, ['mods.stonehearth.stonehearth_expanded_swimming_target_skip'] = 0 }

-- A: on by default; off with 0
do
   local Fd, Cd = load_observer(ACE_SRC, '@stonehearth_ace/ai/observers/find_target_observer.lua'), load_cscs()
   local fd, id = Fd._find_target, Cd._issue_move_event
   apply(Fd, Cd, {})
   expect(has('follow_attack_order: applied') and Fd._find_target ~= fd and Cd._issue_move_event ~= id, 'A: applied by default')
   local F0, C0 = load_observer(ACE_SRC, '@stonehearth_ace/ai/observers/find_target_observer.lua'), load_cscs()
   local f0, i0 = F0._find_target, C0._issue_move_event
   apply(F0, C0, { ['mods.stonehearth.stonehearth_expanded_follow_attack_order'] = 0,
                   ['mods.stonehearth.stonehearth_expanded_stale_target_drop_ace'] = 0, ['mods.stonehearth.stonehearth_expanded_swimming_target_skip'] = 0 })
   expect(has('follow_attack_order: NOT applied (off (mods.stonehearth.stonehearth_expanded_follow_attack_order = 0; default 1))')
          and F0._find_target == f0 and C0._issue_move_event == i0, 'A: off with 0, nothing wrapped')
   local svc = service(C0)
   local w = world(F0)
   order(svc, w.unit, w.far)
   w.obs:_check_for_target()
   expect(w.primary() == w.near and w.task() == w.near, 'A: with an order on the far goblin, stock ACE still takes the near one')
end
print('A ok')

-- B: on
local F, C = load_observer(ACE_SRC, '@stonehearth_ace/ai/observers/find_target_observer.lua'), load_cscs()
apply(F, C, ON)
expect(has('follow_attack_order: applied') and has('follow_attack_order: on ('), 'B: applied')
do -- 1, 2, 3
   local svc = service(C)
   local w = world(F)
   W.log = {}
   order(svc, w.unit, w.far)
   expect(w.primary() == w.far and w.task() == w.far, 'B1: the order on the far goblin is taken at once (primary + task)')
   expect(has('follow_attack_order: a unit took its attack order target as its own (archer -> far goblin); 1 times'), 'B1: logged')
   w.hit(w.near, 40)                                                  -- near: 45 / 8 = 5.6, far 0.24
   expect(w.primary() == w.far and w.task() == w.far, 'B2: a near goblin that hits us does not take over (mandatory target)')
   w.die(w.far)
   expect(w.primary() == w.near and w.task() == w.near, 'B3: the ordered goblin died: the near one at once')
end
do -- 4
   local svc = service(C)
   local w = world(F)
   order(svc, w.unit, w.far)
   expect(w.primary() == w.far, 'B4: following')
   svc._sv.individual_commands[w.unit:get_id()] = nil                -- cancelled (as _abort_previous_command does)
   advance(500)
   expect(w.primary() == w.far, 'B4: not yet (the check runs once a game second)')
   advance(700)
   expect(w.primary() == w.near and w.task() == w.near, 'B4: cancelled -> normal choice within 1 s')
   advance(5000)
   expect(w.primary() == w.near, 'B4: and it stays')
end
do -- 5, 6
   local svc = service(C)
   local w = world(F)
   local party = entity('party', pt(0, 0, 0))
   order(svc, w.unit, w.far, party)
   expect(w.primary() == w.far and w.task() == w.far, 'B5: a party attack order is followed')
   svc._sv.individual_commands[w.unit:get_id()] = { entity = w.unit, command_type = 'stonehearth:move_unit_to_location', target = pt(50, 0, 0) }
   advance(1100)
   expect(w.primary() == w.near, 'B6: an individual move command overrides the party attack: not followed')
end
do -- 7
   local svc = service(C)
   local w = world(F)
   W.stance = 'passive'
   order(svc, w.unit, w.far)
   expect(w.primary() == nil and w.task() == nil, 'B7: passive: no own target, order not followed')
end
do -- 8: with PATCH 23
   local F2, C2 = load_observer(ACE_SRC, '@stonehearth_ace/ai/observers/find_target_observer.lua'), load_cscs()
   apply(F2, C2, { ['mods.stonehearth.stonehearth_expanded_follow_attack_order'] = 1, ['mods.stonehearth.stonehearth_expanded_stale_target_drop_ace'] = 1,
                   ['mods.stonehearth.stonehearth_expanded_swimming_target_skip'] = 0 })
   expect(has('stale_target_drop_ace: applied') and has('follow_attack_order: applied'), 'B8: both applied')
   local svc = service(C2)
   local w = world(F2)
   order(svc, w.unit, w.far)
   expect(w.primary() == w.far, 'B8: following')
   w.far.at = pt(60, 0, 0)
   w.lose(w.far)
   advance(30000)                                                     -- PATCH 23 grace is 10 s
   expect(w.primary() == w.far and w.task() == w.far, 'B8: the ordered goblin out of sight stays the target past the grace')
   svc._sv.individual_commands[w.unit:get_id()] = nil
   advance(1100)
   expect(w.primary() == w.near, 'B8: order cancelled: the out-of-sight goblin goes, the near one is taken')
end
do -- 9: shot counts
   local svc = service(C)
   local w = world(F)
   order(svc, w.unit, w.far)
   W.log = {}
   expect(AR._shoot({}, w.unit, w.far, {}) == 'shot', 'B9: _shoot passes through')
   expect(has('follow_attack_order: ranged shots by units following an attack order: 1 at the ordered target, 0 at others'), 'B9: first line at once')
   AR._shoot({}, w.unit, w.near, {})
   AR._shoot({}, w.unit, w.far, {})
   expect(not has('2 at the ordered target'), 'B9: no second line within a minute')
   W.rt = W.rt + 61
   AR._shoot({}, w.unit, w.far, {})
   expect(has('3 at the ordered target, 1 at others'), 'B9: next line after a minute')
   local other = entity('other archer', pt(0, 0, 0))
   W.log = {}
   AR._shoot({}, other, w.near, {})
   W.rt = W.rt + 61
   AR._shoot({}, other, w.near, {})
   expect(not has('at others'), 'B9: a unit without an order is not counted')
end
print('B ok')

-- C: stand-downs
do
   local Fs, Cs = load_observer(STOCK_SRC, '@stonehearth/ai/observers/find_target_observer.lua'), load_cscs()
   local fs = Fs._find_target
   apply(Fs, Cs, ON)
   expect(has('follow_attack_order: NOT applied (FindTargetObserver is not the ACE') and Fs._find_target == fs, 'C: the stock observer -> not applied')
   local Fm = load_observer('\n' .. ACE_SRC, '@stonehearth_ace/ai/observers/find_target_observer.lua')
   local fm = Fm._find_target
   apply(Fm, load_cscs(), ON)
   expect(has('follow_attack_order: NOT applied (FindTargetObserver is not the ACE') and Fm._find_target == fm, 'C: a moved ACE observer -> not applied')
end
print('C ok')
print('PASS')

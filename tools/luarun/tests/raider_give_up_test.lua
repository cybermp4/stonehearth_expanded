-- Offline test for stonehearth_expanded_bugfix raider_give_up (on by default, gameplay; dev-comment bug #7). Loads the REAL stock
-- raid_timeout_observer.lua, the REAL Workshop ACE depart_visible_area_action.lua (its give_up_after default; ACE replaces
-- the stock action) and the REAL stonehearth_expanded_bugfix_server.lua. Fake calendar (game seconds, timers), AI task group,
-- effects, terrain and entities.
--  A. on by default; set false: not applied; a raider whose depart task cannot finish stays forever (the bug)
--  B. on: the give-up timer is armed when the depart task is created (1 d = 86400 game s, from the ACE action's default);
--     before it runs out nothing happens; at the deadline the raider is removed with the depart effect on a transient
--     proxy at its spot (the proxy goes when the effect ends); log line
--  C. a raider that leaves normally (destroyed, observer destroyed) cancels the timer: nothing later; a raider that is
--     no longer an NPC (a player's entity) is never removed; a load (post_activate with departing set) continues the
--     saved deadline instead of starting a new day
--  D. stand-downs: a moved observer file -> not applied (the other mod installed: applied, the other mod has no fix of this bug; best-of)
-- Usage: luarun.exe <lua dll> raider_give_up_test.lua <stock raid_timeout_observer.lua>
--        <ACE depart_visible_area_action.lua> <stonehearth_expanded_bugfix_server.lua>
local RTO_PATH, DVA_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local RTO_SRC, DVA_SRC, MOD_SRC = read(RTO_PATH), read(DVA_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, t = 1000, timers = {}, destroyed = {}, effects = {}, created = {} }
local function class() local c = {}; c.__index = c; return c end
local NEXT_ID = 500
local function entity(name, player)
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, name = name, valid = true, player = player, comps = {}, at = { x = 5, y = 1, z = 7 } }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_component(n) return self.comps[n] end
   function e:add_component(n) return self.comps[n] end
   setmetatable(e, { __tostring = function(s) return s.name end })
   return e
end
local function timer(dur, fn)
   local tm = { at = W.t + dur, fn = fn, alive = true }
   function tm:destroy() self.alive = false end
   W.timers[#W.timers + 1] = tm
   return tm
end
local function advance(s)
   local target = W.t + s
   while true do
      local best
      for _, tm in ipairs(W.timers) do if tm.alive and tm.at <= target and (not best or tm.at < best.at) then best = tm end end
      if not best then break end
      W.t = best.at; best.alive = false; best.fn()
   end
   W.t = target
end
_G.class = class
_G.radiant = {
   class = class,
   log = { create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end,
           write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },
   util = { get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end
                 return { destroy = function() end } end },
   bind = function(obj, name) return function(...) return obj[name](obj, ...) end end,
   entities = {
      get_world_grid_location = function(e) return e.at end,
      trace_location = function() local tr = {}; function tr:on_changed() return self end; function tr:push_object_state() return self end; function tr:destroy() end; return tr end,
      create_entity = function(uri, o) local p = entity(uri, nil); p.uri = uri; W.created[#W.created + 1] = p; return p end,
      destroy_entity = function(e) e.valid = false; W.destroyed[#W.destroyed + 1] = e end,
   },
   terrain = { place_entity_at_exact_location = function(e, loc) e.at = loc end },
   effects = { run_effect = function(e, name)
      local eff = { on = e, name = name }
      function eff:set_finished_cb(fn) self.finished = fn; return self end
      W.effects[#W.effects + 1] = eff
      return eff end },
}
_G.stonehearth = {
   ai = { PREV = {}, ARGS = {}, ENTITY = {}, create_compound_action = function(cls) local b = { _base_action = cls }; function b:execute() return self end; return b end },
   calendar = {
      get_elapsed_time = function() return W.t end,
      parse_duration = function(_, s) local n, u = tostring(s):match('^(%d+)([dhms])$'); local m = { d = 86400, h = 3600, m = 60, s = 1 }; return tonumber(n) * m[u] end,
      set_timer = function(_, reason, dur, fn) return timer(dur, fn) end,
      set_persistent_timer = function(_, reason, dur, fn) return timer(3600, fn) end,
   },
   player = { is_npc = function(_, e) return e.player ~= 'player_1' end },
}
local function load_rto(src) return assert(loadstring(src or RTO_SRC, '@stonehearth/ai/observers/raid_timeout_observer.lua'))() end
local DVA = assert(loadstring(DVA_SRC, '@stonehearth_ace/ai/actions/depart_visible_area_action.lua'))()
local function apply(RTO, cfg, other_mod)
   W.log, W.cfg = {}, cfg or {}
   _G.aoc = other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   radiant.mods = { load_script = function(p) if p == 'stonehearth/ai/actions/depart_visible_area_action.lua' then return DVA end error('not stubbed ' .. p) end,
                    require = function(p) if p == 'stonehearth.ai.observers.raid_timeout_observer' then return RTO end return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- a raider whose depart task never finishes (walled in): the task exists, nothing ever destroys the raider
local function raider(RTO, player, sv)
   W.timers, W.destroyed, W.effects, W.created = {}, {}, {}, {}
   local e = entity('goblin thief', player or 'goblins')
   local tasks = {}
   e.comps['stonehearth:ai'] = { get_task_group = function() return { create_task = function(_, name)
      local t = { name = name }; function t:start() tasks[#tasks + 1] = self; return self end; function t:destroy() self.destroyed = true end; return t end } end }
   e.comps['stonehearth:attributes'] = { get_attribute = function() return nil end }
   local obs = setmetatable({ _sv = sv or {}, __saved_variables = { mark_changed = function() end } }, RTO)
   if not sv then obs:initialize(); obs:create(e) end
   return { e = e, obs = obs, tasks = tasks }
end
local function removed(e) for _, d in ipairs(W.destroyed) do if d == e then return true end end return false end

-- A: off
do
   local Rd = load_rto()
   local cd = Rd._create_depart_task
   apply(Rd, {})
   expect(has('raider_give_up: applied') and Rd._create_depart_task ~= cd, 'A: applied by default')
   local R0 = load_rto()
   local c0, d0 = R0._create_depart_task, R0._destroy_task
   apply(R0, { ['mods.stonehearth_expanded_bugfix.raider_give_up'] = false })
   expect(has('raider_give_up: NOT applied (off (mods.stonehearth_expanded_bugfix.raider_give_up = false; default true))') and R0._create_depart_task == c0 and R0._destroy_task == d0, 'A: off when set false')
   local r = raider(R0)
   r.obs:_on_timer_expire()                                             -- the raid timer ran out: depart
   expect(#r.tasks == 1 and r.tasks[1].name == 'stonehearth:depart_visible_area' and r.obs._sv.departing, 'A: stock depart task')
   advance(5 * 86400)
   expect(not removed(r.e) and r.e.valid, 'A: a stuck raider stays (5 days later)')
end
print('A ok')

-- B / C: on
local R = load_rto()
apply(R, { ['mods.stonehearth_expanded_bugfix.raider_give_up'] = true })
expect(has('raider_give_up: applied') and has('raider_give_up: on (a departing raider still here after 1d is removed'), 'B: applied (1d from the ACE action)')
do -- B
   local r = raider(R)
   r.obs:_on_timer_expire()
   expect(#r.tasks == 1 and r.obs._sv.departing and r.obs._sv.stonehearth_expanded_give_up_at == W.t + 86400, 'B: depart task as stock, deadline saved')
   advance(86400 - 10)
   expect(not removed(r.e), 'B: nothing before the deadline')
   W.log = {}
   advance(20)
   expect(removed(r.e), 'B: removed at the deadline')
   local proxy = W.created[1]
   expect(proxy and proxy.uri == 'stonehearth:object:transient' and proxy.at == r.e.at, 'B: a transient proxy at its spot')
   expect(#W.effects == 1 and W.effects[1].on == proxy and W.effects[1].name == 'stonehearth:effects:fursplosion_effect', 'B: the depart effect on the proxy')
   W.effects[1].finished()
   expect(not proxy.valid, 'B: the proxy goes when the effect ends')
   expect(has('raider_give_up: a departing raider still here after 1d was removed (goblin thief'), 'B: logged')
end
print('B ok')
do -- C1: leaves normally
   local r = raider(R)
   r.obs:_on_timer_expire()
   advance(3600)
   r.e.valid = false                                                     -- the depart chain destroyed it
   r.obs:destroy()                                                       -- (its observer is destroyed with it)
   local alive = 0 for _, tm in ipairs(W.timers) do if tm.alive then alive = alive + 1 end end
   expect(alive == 0, "C1: the observer's destroy cancelled the give-up timer (" .. alive .. ' left)')
   advance(2 * 86400)
   expect(#W.destroyed == 0 and #W.effects == 0, 'C1: a raider that left normally: nothing later')
end
do -- C2: not an NPC
   local r = raider(R, 'player_1')
   r.obs:_on_timer_expire()
   advance(2 * 86400)
   expect(not removed(r.e) and r.e.valid, "C2: a player's entity is never removed")
end
do -- C3: a load continues the saved deadline
   local r = raider(R)
   r.obs:_on_timer_expire()
   local sv = r.obs._sv
   advance(50000)
   for _, tm in ipairs(W.timers) do tm.alive = false end                 -- the game was saved and closed: no timers
   local loaded = raider(R, nil, sv)
   loaded.e = sv.entity
   loaded.obs:post_activate()                                            -- departing: stock re-creates the depart task
   advance(86400 - 50000 - 10)
   expect(not removed(sv.entity), 'C3: not before the original deadline')
   advance(20)
   expect(removed(sv.entity), 'C3: removed at the original deadline (not a new day after the load)')
end
do -- C4: a raider saved by beta 1 (its deadline under the old name, the rename 2026-11-23) keeps that deadline
   local r = raider(R)
   r.obs:_on_timer_expire()
   local sv = r.obs._sv
   sv.shperf_give_up_at, sv.stonehearth_expanded_give_up_at = sv.stonehearth_expanded_give_up_at, nil   -- old-name-ok
   advance(50000)
   for _, tm in ipairs(W.timers) do tm.alive = false end
   local loaded = raider(R, nil, sv)
   loaded.e = sv.entity
   loaded.obs:post_activate()
   expect(sv.shperf_give_up_at == nil and sv.stonehearth_expanded_give_up_at ~= nil, 'C4: the beta 1 deadline moved to the new name')   -- old-name-ok
   advance(86400 - 50000 - 10)
   expect(not removed(sv.entity), 'C4: not before the beta 1 deadline')
   advance(20)
   expect(removed(sv.entity), 'C4: removed at the beta 1 deadline')
end
print('C ok')

-- D: stand-downs
do
   local Rm = load_rto('\n' .. RTO_SRC)
   local cm = Rm._create_depart_task
   apply(Rm, { ['mods.stonehearth_expanded_bugfix.raider_give_up'] = true })
   expect(has('raider_give_up: NOT applied (RaidTimeoutObserver is not the stock one') and Rm._create_depart_task == cm, 'D: moved -> not applied')
   local Ra = load_rto()
   local ca = Ra._create_depart_task
   apply(Ra, { ['mods.stonehearth_expanded_bugfix.raider_give_up'] = true }, true)
   expect(has('raider_give_up: applied') and Ra._create_depart_task ~= ca, 'D: the other mod -> applied (the other mod has no fix of this bug)')
end
print('D ok')
print('PASS')

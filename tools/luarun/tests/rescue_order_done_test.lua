-- Offline test for stonehearth_expanded_bugfix rescue_order_done (on by default, GAMEPLAY / visual; play test 2026-11-22 row 34: "the revive
-- icon remained on the hearthling even after being fully recovered"). Loads the REAL stock
-- combat_server_commands_service.lua and combat_commands_lib.lua, and the REAL stonehearth_expanded_bugfix_server.lua. Fake world: a
-- soldier (AI with the combat task groups, a party member with a party) and a downed hearthling of the same player whose
-- incapacitation state the test moves (awaiting rescue, carried, recuperating, normal, dead).
--  A. on by default; set false: not applied; the stock gap reproduced: after the rescue order's task completes, the rescue effect
--     still runs on the hearthling, the order is still saved, the soldier's party orders are not given back, and after a
--     load (a new service on the same saved data) the effect runs again and the order's task is created again
--  B. on:
--     1. the task completes -> effect stopped, order and task record cleared, party orders given back (stock's check runs)
--     2. the hearthling is rescued by someone else (recuperating) -> the open order is cancelled with stock's cancel
--        (task destroyed, effect stopped, party orders back); a state change while still down keeps the order
--     3. it dies (state dead) and it is destroyed -> the order is cancelled
--     4. a save that holds a finished order: one game loop after the load the order is gone and its effect stopped; a save
--        whose hearthling is still down keeps its order (and the effect), and a later recovery ends it
--     5. a new order for the soldier (a move) replaces the rescue order: stock's handling, and a later recovery of the
--        hearthling changes nothing
--     6. move and attack orders finish exactly as in stock
--  C. stand-downs: a moved stock file -> not applied (the other mod installed: applied, the other mod has no fix of this bug; best-of)
-- Usage: luarun.exe <lua dll> rescue_order_done_test.lua <stock combat_server_commands_service.lua>
--        <stock combat_commands_lib.lua> <stonehearth_expanded_bugfix_server.lua>
local SVC_PATH, LIB_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SVC_SRC, LIB_SRC, MOD_SRC = read(SVC_PATH), read(LIB_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, listeners = {}, queue = {}, once = {}, loops = {}, effects = {}, tasks = {}, party_applied = 0 }
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end

local P = {}
P.__index = P
local function pt(x, y, z) return setmetatable({ x = x, y = y or 0, z = z or 0 }, P) end
function P:distance_to(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end

local Entity = { name = 'Entity' }
local NEXT_ID = 100
local function entity(name, at)
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, name = name, valid = true, at = at or pt(0, 0, 0), comps = {}, is_entity_ = true, player = 'player_1' }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_component(n) return self.comps[n] end
   function e:add_component(n) return self.comps[n] end
   function e:get_player_id() return self.player end
   setmetatable(e, { __tostring = function(s) return s.name end })
   return e
end

local function listen(obj, ev, a, b)
   local l = { obj = obj, ev = ev, self_ = b and a or nil, fn = b or a, dead = false }
   function l:destroy() self.dead = true end
   W.listeners[#W.listeners + 1] = l
   return l
end
local function emit(obj, ev, args)
   local ls = {}
   for _, l in ipairs(W.listeners) do if not l.dead and l.obj == obj and l.ev == ev then ls[#ls + 1] = l end end
   for _, l in ipairs(ls) do if l.self_ then l.fn(l.self_, args) else l.fn(args) end end
end
local function flush() while #W.queue > 0 do local q = table.remove(W.queue, 1); emit(q[1], q[2], q[3]) end end
local function loops() while #W.loops > 0 do table.remove(W.loops, 1)() end end
local function live_listeners(obj, ev) local n = 0 for _, l in ipairs(W.listeners) do if not l.dead and l.obj == obj and l.ev == ev then n = n + 1 end end return n end

-- effects: one record per run_effect; live while not stopped
local function effects_on(ghost, uri) local n = 0 for _, e in ipairs(W.effects) do if e.ghost == ghost and e.uri == uri and not e.stopped then n = n + 1 end end return n end
-- tasks: the AI's task groups make them; :start() records them, :destroy() kills them
local function new_task(entity_, action, args)
   local t = { entity = entity_, action = action, args = args, destroyed = false }
   function t:once() return self end
   function t:notify_completed(fn) self.done_fn = fn; return self end
   function t:start() W.tasks[#W.tasks + 1] = self; return self end
   function t:destroy() self.destroyed = true end
   return t
end
local function live_tasks(entity_, action) local n = 0 for _, t in ipairs(W.tasks) do if t.entity == entity_ and t.action == action and not t.destroyed then n = n + 1 end end return n end
local function last_task(entity_, action) for i = #W.tasks, 1, -1 do local t = W.tasks[i]; if t.entity == entity_ and t.action == action and not t.destroyed then return t end end end

_G.class = class
_G._radiant = { csg = { Point3 = pt }, om = { Entity = Entity } }
local function is_entity(x) return type(x) == 'table' and x.is_entity_ == true end
_G.radiant = {
   class = class,
   _root_entity = entity('root'),
   log = { create_logger = function() return nolog end, write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },
   util = { get_config = function(_, d) return d end,
            get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end,
            is_a = function(x, cls) if cls == Entity then return is_entity(x) end return false end },
   validator = { expect_argument_types = function() end, expect = { table = { types = function() end } }, optional = function() end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and (ev == 'radiant:required_loaded' or ev == 'stonehearth_ace:server:required_loaded') then W.required_loaded = function() b(a) end end
                 return listen(obj, ev, a, b) end,
              listen_once = function(obj, ev, fn) W.once[#W.once + 1] = { obj = obj, ev = ev, fn = fn }; return { destroy = function() end } end,
              trigger_async = function(obj, ev, args) W.queue[#W.queue + 1] = { obj, ev, args } end,
              trigger = function(obj, ev, args) emit(obj, ev, args) end },
   effects = { run_effect = function(ghost, uri)
                  local e = { ghost = ghost, uri = uri, stopped = false }
                  function e:stop() self.stopped = true end
                  W.effects[#W.effects + 1] = e
                  return e end },
   entities = { destroy_entity = function(e) e.valid = false end,
                distance_between = function(a, b) local pa = is_entity(a) and a.at or a; local pb = is_entity(b) and b.at or b; return pa:distance_to(pb) end,
                get_entity = function(id) return W.by_id and W.by_id[id] end,
                get_player_id = function(e) return e.player end,
                get_world_grid_location = function(e) return e.at end,
                is_entity = is_entity,
                set_display_name = function() end, set_description = function() end },
   on_game_loop_once = function(_, fn) W.loops[#W.loops + 1] = fn end,
}
local function fire_once(ev) local fs = {} for i = #W.once, 1, -1 do if W.once[i].ev == ev then fs[#fs + 1] = W.once[i].fn; table.remove(W.once, i) end end
   for i = #fs, 1, -1 do fs[i]() end end   -- registration order
_G.stonehearth = {
   presence = { get_color_integer = function() return 0 end },
   combat = { set_primary_target = function() end, get_default_defense_radius = function() return 10 end },
}
local real_require = require
local function load_svc(src)
   local CC = assert(loadstring(LIB_SRC, '@stonehearth/lib/combat_commands/combat_commands_lib.lua'))()
   _G.require = function(p)
      if p == 'lib.combat_commands.combat_commands_lib' then return CC end
      if p == 'lib.entity_forms.entity_forms_lib' then
         return { place_ghost_entity = function(uri, _, player_id, placement)   -- a banner for location orders
            local g = entity('banner', placement.location)
            g.comps['stonehearth:banner'] = { set_owner = function(c, o) c.owner = o; return c end }
            g.comps.render_info = { set_model_variant = function() end }
            return g end }
      end
      return real_require(p) end
   local CSC = assert(loadstring(src or SVC_SRC, '@stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua'))()
   _G.require = real_require
   return CSC
end
local function apply(CSC, cfg, other_mod)
   W.log, W.cfg = {}, cfg or {}
   _G.aoc = other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   radiant.mods = { load_script = function(p) error('not stubbed ' .. tostring(p)) end,
                    require = function(p) if p == 'stonehearth.services.server.combat_server_commands.combat_server_commands_service' then return CSC end return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- the world: a soldier in a party and a downed hearthling (state 'awaiting_rescue')
local function downed(name)
   local h = entity(name, pt(10, 0, 0))
   h.state = 'awaiting_rescue'
   h.comps['stonehearth:incapacitation'] = {
      is_incapacitated = function() return h.state ~= 'normal' end,
      is_rescued = function() return h.state == 'recuperating' end,
      clear_rescue_task = function() return false end,
      _sv = { sm = { get_current_state = function() return h.state end } },
   }
   return h
end
local function set_state(h, state)   -- stock fires stonehearth:entity:incapacitate_state_changed (async) on each way out
   h.state = state
   radiant.events.trigger_async(h, 'stonehearth:entity:incapacitate_state_changed', { entity = h })
end
local function world()
   W.listeners, W.queue, W.once, W.loops, W.effects, W.tasks, W.party_applied = {}, {}, {}, {}, {}, {}, 0
   local soldier = entity('soldier', pt(0, 0, 0))
   local party = entity('party')
   soldier.comps['stonehearth:party_member'] = { get_party = function() return party end }
   soldier.comps['stonehearth:ai'] = { has_task_group = function() return true end,
                                       get_task_group = function() return { create_task = function(_, action, args) return new_task(soldier, action, args) end } end }
   local hurt = downed('hurt')
   W.by_id = { [soldier.id] = soldier, [hurt.id] = hurt }
   return soldier, hurt, party
end
local function service(CSC, sv)
   local s = setmetatable({}, CSC)
   s.__saved_variables = { get_data = function() return sv end, mark_changed = function() end }
   s.apply_party_commands_to_entity = function() W.party_applied = W.party_applied + 1 end   -- (spy: stock's gives party orders back)
   s:initialize()
   stonehearth.combat_server_commands = s
   return s
end
local RESCUE_FX = 'stonehearth:effects:rescue_effect'
local function order(s, soldier, hurt)
   s:rescue_target(nil, nil, soldier, hurt)
   return last_task(soldier, 'stonehearth:rescue_citizen')
end
local function complete(t) t.done_fn() end
-- a load: a fresh Lua state (the class loaded again), the service made on the same saved data (stonehearth's radiant:init),
-- the mod applied (radiant:required_loaded), then radiant:game_loaded and a game loop
local function load_again(cfg, sv)
   W.once, W.loops = {}, {}
   for _, e in ipairs(W.effects) do e.stopped = true end              -- effects do not survive a load
   for _, t in ipairs(W.tasks) do t.destroyed = true end              -- nor do tasks
   for _, l in ipairs(W.listeners) do l.dead = true end               -- nor do listeners
   local CSC = load_svc()
   local s = service(CSC, sv)
   apply(CSC, cfg)
   fire_once('radiant:game_loaded')
   loops()
   return s
end

-- A: off - the stock gap
local function off_cfg() return { ['mods.stonehearth_expanded_bugfix.rescue_order_done'] = false } end
do
   local CSC = load_svc()
   apply(CSC, {})
   expect(has('rescue_order_done: applied'), 'A: applied by default')
   CSC = load_svc()
   apply(CSC, off_cfg())
   expect(has('rescue_order_done: NOT applied (off (mods.stonehearth_expanded_bugfix.rescue_order_done = false; default true))'), 'A: off when set false')
   local soldier, hurt = world()
   local sv = {}
   local s = service(CSC, sv)
   local t = order(s, soldier, hurt)
   expect(t and effects_on(hurt, RESCUE_FX) == 1, 'A: the order runs the rescue effect on the hearthling')
   hurt.state = 'recuperating'
   complete(t)
   expect(effects_on(hurt, RESCUE_FX) == 1, 'A (stock): after the rescue the effect still runs on the hearthling')
   expect(sv.individual_commands[soldier.id] and sv.individual_commands[soldier.id].command_type == 'stonehearth:rescue_target', 'A (stock): the order is still saved')
   expect(W.party_applied == 0, 'A (stock): the party orders are not given back')
   hurt.state = 'normal'

   load_again(off_cfg(), sv)
   expect(effects_on(hurt, RESCUE_FX) == 1, 'A (stock): after a load the effect runs again on the recovered hearthling')
   expect(live_tasks(soldier, 'stonehearth:rescue_citizen') == 1, 'A (stock): after a load the order\'s task is made again')
end
print('A ok')

local function on_cfg() return { ['mods.stonehearth_expanded_bugfix.rescue_order_done'] = true } end
local function fresh()
   local CSC = load_svc()
   apply(CSC, on_cfg())
   expect(has('rescue_order_done: applied'), 'B: applied')

   return CSC
end

-- B1: the order's task completes
do
   local CSC = fresh()
   local soldier, hurt = world()
   local sv = {}
   local s = service(CSC, sv)
   local t = order(s, soldier, hurt)
   expect(effects_on(hurt, RESCUE_FX) == 1, 'B1: the order runs the rescue effect')
   hurt.state = 'recuperating'                                       -- the soldier put the hearthling in bed
   complete(t)
   expect(effects_on(hurt, RESCUE_FX) == 0, 'B1: the effect is stopped when the rescue is done')
   expect(sv.individual_commands[soldier.id] == nil and sv.individual_markers[soldier.id] == nil, 'B1: order and marker cleared')
   expect(s._tasks_by_entity[soldier.id] == nil, 'B1: task record cleared')
   expect(W.party_applied == 1, 'B1: stock\'s check gives the party orders back')
   expect(has('rescue_order_done: soldier finished a rescue order; its icon on hurt was removed'), 'B1: logged')
   set_state(hurt, 'recuperating'); flush()                          -- the state event that follows changes nothing
   expect(W.party_applied == 1 and #W.log >= 1, 'B1: nothing more')
   load_again(on_cfg(), sv)
   expect(effects_on(hurt, RESCUE_FX) == 0 and live_tasks(soldier, 'stonehearth:rescue_citizen') == 0, 'B1: nothing comes back after a load')
end
print('B1 ok')

-- B2: rescued by someone else; a state change while still down keeps the order
do
   local CSC = fresh()
   local soldier, hurt = world()
   local sv = {}
   local s = service(CSC, sv)
   local t = order(s, soldier, hurt)
   set_state(hurt, 'rescuing'); flush()                              -- (carried: still down)
   expect(sv.individual_commands[soldier.id] and not t.destroyed and effects_on(hurt, RESCUE_FX) == 1, 'B2: still down -> order kept')
   set_state(hurt, 'recuperating'); flush()                          -- someone else put the hearthling in bed
   expect(sv.individual_commands[soldier.id] == nil and t.destroyed, 'B2: the open order is cancelled (task destroyed)')
   expect(effects_on(hurt, RESCUE_FX) == 0, 'B2: the effect is stopped')
   expect(W.party_applied == 1, 'B2: party orders given back (stock\'s cancel)')
   expect(live_listeners(hurt, 'stonehearth:entity:incapacitate_state_changed') == 0, 'B2: no listener left')
   expect(has('rescue_order_done: a rescue order of soldier ended: hurt is no longer down'), 'B2: logged')
end
print('B2 ok')

-- B3: the hearthling dies, or is destroyed
do
   for _, how in ipairs({ 'dead', 'destroyed' }) do
      local CSC = fresh()
      local soldier, hurt = world()
      local sv = {}
      local s = service(CSC, sv)
      local t = order(s, soldier, hurt)
      if how == 'dead' then set_state(hurt, 'dead') else hurt.valid = false; radiant.events.trigger_async(hurt, 'stonehearth:entity:incapacitate_state_changed', {}) end
      flush()
      expect(sv.individual_commands[soldier.id] == nil and t.destroyed, 'B3 ' .. how .. ': the order is cancelled')
   end
end
print('B3 ok')

-- B4: saves that hold rescue orders
do
   local CSC = fresh()
   local soldier, hurt = world()
   local sv = {}
   local s = service(CSC, sv)
   local t = order(s, soldier, hurt)
   -- a save made with the fix off after the rescue: the finished order is saved
   hurt.state = 'normal'
   load_again(on_cfg(), sv)
   expect(sv.individual_commands[soldier.id] == nil, 'B4: a finished order in the save is gone one game loop after the load')
   expect(effects_on(hurt, RESCUE_FX) == 0 and live_tasks(soldier, 'stonehearth:rescue_citizen') == 0, 'B4: its effect stopped and its task destroyed')
   expect(has('rescue_order_done: a rescue order of soldier ended: hurt is no longer down'), 'B4: logged')
   -- a save whose hearthling is still down keeps its order; its recovery later ends it
   local soldier2, hurt2 = world()
   local sv2 = {}
   local s2 = service(CSC, sv2)
   order(s2, soldier2, hurt2)
   load_again(on_cfg(), sv2)
   expect(sv2.individual_commands[soldier2.id] and effects_on(hurt2, RESCUE_FX) == 1 and live_tasks(soldier2, 'stonehearth:rescue_citizen') == 1,
          'B4: a hearthling still down keeps its order, effect and task after the load')
   set_state(hurt2, 'recuperating'); flush()
   expect(sv2.individual_commands[soldier2.id] == nil and effects_on(hurt2, RESCUE_FX) == 0, 'B4: its recovery after the load ends the order')
end
print('B4 ok')

-- B5: a new order replaces the rescue order
do
   local CSC = fresh()
   local soldier, hurt = world()
   local sv = {}
   local s = service(CSC, sv)
   local t = order(s, soldier, hurt)
   s:move_to_target_location(nil, nil, soldier, { location = pt(5, 0, 5), rotation = 0 }, { banner = 'stonehearth:individual_command_marker' })
   expect(t.destroyed and effects_on(hurt, RESCUE_FX) == 0, 'B5: stock ends the rescue order when a new one comes')
   local move = sv.individual_commands[soldier.id]
   expect(move and move.command_type == 'stonehearth:move_unit_to_location', 'B5: the move order is current')
   set_state(hurt, 'recuperating'); flush()
   expect(sv.individual_commands[soldier.id] == move, 'B5: the hearthling\'s recovery leaves the move order alone')
   expect(live_listeners(hurt, 'stonehearth:entity:incapacitate_state_changed') == 0, 'B5: no listener left')
end
print('B5 ok')

-- B6: move and attack orders finish as in stock (same records with the fix on and off)
do
   local function run(cfg)
      local CSC = load_svc()
      apply(CSC, cfg)
      local soldier, hurt = world()
      local enemy = entity('enemy', pt(3, 0, 0)); enemy.player = 'goblins'
      local sv = {}
      local s = service(CSC, sv)
      s:move_to_target_location(nil, nil, soldier, { location = pt(0, 0, 0), rotation = 0 }, { banner = 'b' })
      local t1 = last_task(soldier, 'stonehearth:goto_location_ignoring_threats')
      t1.done_fn()
      local after_move = sv.individual_commands[soldier.id] == nil and sv.individual_markers[soldier.id] == nil
      s:attack_target_entity(nil, nil, soldier, enemy)
      local t2 = last_task(soldier, 'stonehearth:combat:attack_after_cooldown_ignoring_threats')
      t2.done_fn()                                                    -- the enemy is still alive: attacked again
      local again = live_tasks(soldier, 'stonehearth:combat:attack_after_cooldown_ignoring_threats')
      enemy.valid = false
      last_task(soldier, 'stonehearth:combat:attack_after_cooldown_ignoring_threats').done_fn()
      return string.format('%s %d %s %d', tostring(after_move), again, tostring(sv.individual_commands[soldier.id] == nil), W.party_applied)
   end
   local off, on = run(off_cfg()), run(on_cfg())
   expect(off == on, 'B6: move / attack orders the same as stock (' .. off .. ' vs ' .. on .. ')')
end
print('B6 ok')

-- C: stand-downs
do
   local CSC = load_svc('\n' .. SVC_SRC)
   apply(CSC, on_cfg())
   expect(has('rescue_order_done: NOT applied (CombatServerCommandsService is not the stock one'), 'C: moved stock file -> not applied')
   local CSC2 = load_svc()
   apply(CSC2, on_cfg(), true)
   expect(has('rescue_order_done: applied'), 'C: the other mod -> applied (the other mod has no fix of this bug)')
end
print('C ok')

-- D: the other mod (0.99.7) loaded first: its fix wraps _cancel_order_on_entity (release its hold, then the function it found);
-- ours only calls it, so the wrapper is accepted; any other mod in that slot still makes ours stand down (the other mod review
-- 2026-12-11)
do
   local CSC = load_svc()
   local stock_cancel = CSC._cancel_order_on_entity
   CSC._cancel_order_on_entity = assert(loadstring([[
      local stock = ...
      return function(self, entity, ...) return stock(self, entity, ...) end
   ]], '@aoc/patches/v1534_civmove.lua'))(stock_cancel)
   apply(CSC, on_cfg(), true)
   expect(has('rescue_order_done: applied'), 'D: the other mod\'s twin wrapper in the cancel slot -> applied')
   local CSC2 = load_svc()
   CSC2._cancel_order_on_entity = assert(loadstring('return function(self, entity) end', '@other_mod/patch.lua'))()
   apply(CSC2, on_cfg(), true)
   expect(has('rescue_order_done: NOT applied (CombatServerCommandsService is not the stock one'), 'D: another mod in the cancel slot -> not applied')
end
print('D ok')
print('PASS')

-- Offline test for stonehearth_expanded_bugfix party_attack_hostile_only (on by default, GAMEPLAY; user decision 2026-11-23; the rule of
-- ACE upstream commit 05448f85, MIT). Loads the REAL stock combat_server_commands_service.lua and combat_commands_lib.lua
-- (the order really runs: _issue_party_event, the members' tasks, the marker), for the ACE runs the REAL ACE 0.9.6.21b
-- ace_combat_server_commands_service.lua mixed in (before and after our required_loaded handler), and the REAL
-- stonehearth_expanded_bugfix_server.lua. A party of two soldiers (player_1) is ordered to attack:
--  A. switch off = stock: its own soldier, a friendly unit (player_2), a tree, furniture, a neutral critter, a hostile tent
--     (no health) and the party itself all get the order (each member gets an attack task on it)
--  B. default: those are refused (no task, no order saved, no marker); a hostile goblin with health gets exactly stock's
--     order; arguments that are not entities raise stock's validator error as before
--  C. a target destroyed after the client sent the order, and a destroyed party: refused, no error (our check comes before
--     the component reads, unlike upstream's :80-81 vs :86); stock sends the members after the destroyed target / raises
--     for the destroyed party
--  D. ACE 0.9.6.21b mixed in (it does not override the function): the same results, in both patch orders
--  E. ACE shipping its own version (a function from ACE's monkey patch file): patched before us -> NOT applied (span);
--     patched after us -> the first game loop logs that ours is replaced; a moved stock file -> NOT applied; the other mod: applied; off
-- Usage: luarun.exe <lua dll> stock_batch5_behaviour_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutations (each must FAIL): any_target (the hostile check removed), unkillable (the health check removed),
--   valid_late (the validity check removed: the component reads hit a destroyed target), late_check (the first-game-loop
--   check does not notice a replacement)
local K, ACE, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SVC_FILE = 'services/server/combat_server_commands/combat_server_commands_service.lua'
local SVC_SRC = read(K .. '/' .. SVC_FILE)
local LIB_SRC = read(K .. '/lib/combat_commands/combat_commands_lib.lua')
local ACE_SRC = read(ACE .. '/monkey_patches/ace_combat_server_commands_service.lua')
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, true), 'mutation is not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
if MUTATION == 'any_target' then mutate('if not stonehearth.player:are_entities_hostile(party, target_entity) then', 'if false then')
elseif MUTATION == 'unkillable' then mutate('elseif not target_killable then', 'elseif false then')
elseif MUTATION == 'valid_late' then mutate('if not party:is_valid() or not target_entity:is_valid() then', 'if false then')
elseif MUTATION == 'late_check' then mutate('if CSC.party_attack_target_entity ~= party_attack_target_entity then', 'if false then')
elseif MUTATION then error('unknown mutation ' .. tostring(MUTATION)) end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) end end

local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'always' }) do nolog[k] = function() return nolog end end
local Entity = { name = 'Entity' }
local function is_entity(x) return type(x) == 'table' and x.is_entity_ == true end

local W
local function entity(name, player, opts)
   opts = opts or {}
   W.next_id = W.next_id + 1
   local e = { id = W.next_id, name = name, player = player, valid = true, comps = {}, is_entity_ = true, uri = 'test:' .. name }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_uri() return self.uri end
   function e:get_component(n)
      if not self.valid then error('invalid entity ' .. self.name .. ': get_component') end   -- (a destroyed entity)
      return self.comps[n]
   end
   function e:add_component(n) return self:get_component(n) end
   if opts.health then
      e.comps['stonehearth:expendable_resources'] = { get_value = function(_, r) if r == 'health' then return opts.health end end }
   end
   W.by_id[e.id] = e
   return e
end
local HOSTILE = { ['player_1|goblins'] = true, ['goblins|player_1'] = true }
local function world(opts)
   opts = opts or {}
   W = { log = {}, cfg = opts.config or {}, next_id = 100, by_id = {}, tasks = {}, effects = {}, loops = {}, listeners = {} }
   _G.stonehearth_expanded_bugfix, _G.aoc, _G.stonehearth_ace = nil, opts.other_mod, opts.ace and {} or nil
   _G.class = class
   _G._radiant = { csg = { Point3 = function(x, y, z) return { x = x, y = y, z = z } end }, om = { Entity = Entity } }
   _G.radiant = {
      class = class,
      _root_entity = { is_entity_ = true },
      log = { create_logger = function() return nolog end, write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },
      util = { get_config = function(_, d) return d end,
               get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end,
               is_a = function(x, cls) if cls == Entity then return is_entity(x) end return false end,
               is_string = function(x) return type(x) == 'string' end },
      validator = { expect_argument_types = function(types, ...)       -- radiant's validator: an 'Entity' argument must be one
                       local args = { ... }
                       for i, t in ipairs(types) do
                          if t == 'Entity' and not is_entity(args[i]) then error('validation failed: argument ' .. i .. ' is not an Entity') end
                       end
                    end, expect = { table = { types = function() end } }, optional = function() end },
      events = { listen = function(obj, ev, a, b) W.listeners[#W.listeners + 1] = { obj = obj, ev = ev, a = a, b = b }; return { destroy = function() end } end,
                 listen_once = function() return { destroy = function() end } end,
                 trigger_async = function() end, trigger = function() end },
      effects = { run_effect = function(ghost, uri) local e = { ghost = ghost, uri = uri }; function e:stop() self.stopped = true end; W.effects[#W.effects + 1] = e; return e end },
      entities = { destroy_entity = function(e) e.valid = false end, get_entity = function(id) return W.by_id[id] end,
                   get_player_id = function(e) return e.player end, get_work_player_id = function(e) return e.player end,
                   is_entity = function(e) return radiant.util.is_a(e, Entity) end,
                   set_display_name = function() end, set_description = function() end },
      on_game_loop_once = function(_, fn) W.loops[#W.loops + 1] = fn end,
      mods = { load_script = function() return nil end,
               require = function(p) if p == 'stonehearth.services.server.combat_server_commands.combat_server_commands_service' then return W.CSC end return nil end },
      resources = { get_mod_list = function() return { 'stonehearth' } end, load_manifest = function(n) return { info = { namespace = n } } end },
   }
   _G.stonehearth = {
      presence = { get_color_integer = function() return 0 end },
      combat = { set_primary_target = function() end, get_default_defense_radius = function() return 10 end },
      player = { are_entities_hostile = function(_, a, b) return HOSTILE[tostring(a.player) .. '|' .. tostring(b.player)] == true end },
      client_state = { get_client_gameplay_setting = function(_, _, _, _, default) return default end },
   }
   local CC = assert(loadstring(LIB_SRC, '@stonehearth/lib/combat_commands/combat_commands_lib.lua'))()
   local real_require = require
   _G.require = function(p)
      if p == 'lib.combat_commands.combat_commands_lib' then return CC end
      if p == 'lib.entity_forms.entity_forms_lib' then return {} end
      if p == 'stonehearth.services.server.combat_server_commands.combat_server_commands_service' then return W.CSC end
      return real_require(p)
   end
   W.CSC = assert(loadstring(opts.src or SVC_SRC, '@stonehearth/' .. SVC_FILE))()
   local function mix(src, name)
      local Ace = assert(loadstring(src, '@stonehearth_ace/monkey_patches/' .. name))()
      for k, v in pairs(Ace) do if k ~= '__index' then W.CSC[k] = v end end   -- radiant.mixin
   end
   if opts.ace == 'before' then mix(ACE_SRC, 'ace_combat_server_commands_service.lua') end
   if opts.future_ace == 'before' then mix(opts.future_src, 'ace_combat_server_commands_service.lua') end
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listeners) do
      if l.obj == radiant and l.ev == 'radiant:required_loaded' then if l.b then l.b(l.a) else l.a() end end
   end
   if opts.ace == 'after' then mix(ACE_SRC, 'ace_combat_server_commands_service.lua') end
   if opts.future_ace == 'after' then mix(opts.future_src, 'ace_combat_server_commands_service.lua') end
   while #W.loops > 0 do table.remove(W.loops, 1)() end                -- the first game loop
   _G.require = real_require
   -- the service and the party: two soldiers with the combat task groups
   local s = setmetatable({}, W.CSC)
   local sv = {}
   s.__saved_variables = { get_data = function() return sv end, mark_changed = function() end }
   s:initialize()
   stonehearth.combat_server_commands = s
   local party = entity('party', 'player_1')
   local members = {}
   for i = 1, 2 do
      local m = entity('soldier' .. i, 'player_1', { health = 100 })
      m.comps['stonehearth:ai'] = { has_task_group = function() return true end,
         get_task_group = function() return { create_task = function(_, action, args)
            local t = { member = m, action = action, args = args }
            function t:once() return self end
            function t:notify_completed() return self end
            function t:start() W.tasks[#W.tasks + 1] = self; return self end
            function t:destroy() self.destroyed = true end
            return t end } end }
      members[m.id] = m
   end
   party.comps['stonehearth:party'] = { each_member = function() return pairs(members) end, get_party_size = function() return 2 end }
   W.service, W.party, W.members = s, party, members
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
-- the targets, made in the current world
local TARGETS = {
   own_unit = function() return entity('own_soldier', 'player_1', { health = 100 }) end,
   friendly_unit = function() return entity('friend', 'player_2', { health = 100 }) end,
   tree = function() return entity('oak_tree', '') end,
   furniture = function() return entity('chair', 'player_1') end,
   critter = function() return entity('deer', 'animals', { health = 20 }) end,
   hostile_tent = function() return entity('goblin_tent', 'goblins') end,
   party_itself = function() return W.party end,
   hostile_goblin = function() return entity('goblin', 'goblins', { health = 50 }) end,
}
-- order the party to attack; the result: what the members got, the saved orders and the marker
local function order(target_name, opts)
   world(opts)
   local target = TARGETS[target_name]()
   local ok, err = pcall(W.service.party_attack_target_entity, W.service, nil, nil, W.party, target)
   local tasks = {}
   for _, t in ipairs(W.tasks) do
      if not t.destroyed then tasks[#tasks + 1] = t.member.name .. ':' .. t.action .. '->' .. tostring(t.args.target and t.args.target.name) end
   end
   table.sort(tasks)
   local saved = 0
   for _ in pairs(W.service._sv.party_commands) do saved = saved + 1 end
   local marker = W.service._sv.party_markers[W.party:get_id()]
   return { ok = ok, err = tostring(err), tasks = table.concat(tasks, ', '), saved = saved, marker = marker and marker.event_type or 'none',
            effects = #W.effects, n = rawget(stonehearth_expanded_bugfix, '_party_attack_hostile_only') }
end
local OFF = { ['mods.stonehearth_expanded_bugfix.party_attack_hostile_only'] = false }
local REFUSED = { 'own_unit', 'friendly_unit', 'tree', 'furniture', 'critter', 'hostile_tent', 'party_itself' }
local function issued(r) return r.ok and r.saved == 2 and r.marker == 'stonehearth:party_unit_attack_entity' and r.tasks:find('stonehearth:combat:attack_after_cooldown_ignoring_threats', 1, true) ~= nil end
local function nothing(r) return r.ok and r.tasks == '' and r.saved == 0 and r.marker == 'none' and r.effects == 0 end

-- ACE 0.9.6.22 ships the same rule itself (its own party_attack_target_entity: hostile and with health)
local ACE_OWNS = ACE_SRC:find('function AceCombatServerCommandsService:party_attack_target_entity', 1, true) ~= nil
for _, ace in ipairs({ false, 'before', 'after' }) do
   local tag = ace and (' (ACE ' .. (ACE_OWNS and '0.9.6.22' or '0.9.6.21b') .. ' mixed in ' .. ace .. ')') or ''
   if ace and ACE_OWNS then
      -- ours stands down (ACE patched before us) or is replaced (after us); ACE's own version refuses the same orders
      for _, name in ipairs(REFUSED) do
         for _, cfg in ipairs({ OFF, {} }) do
            local r = order(name, { config = cfg, ace = ace })
            expect(nothing(r), 'B' .. tag .. ': ACE refuses the order on the ' .. name .. ' itself: ' .. r.tasks .. ' / ' .. r.marker .. ' ' .. r.err)
         end
      end
      expect(issued(order('hostile_goblin', { ace = ace })), 'B' .. tag .. ': a hostile goblin with health is attacked')
      world({ ace = ace })
      if ace == 'before' then
         expect(has('party_attack_hostile_only: NOT applied (CombatServerCommandsService:party_attack_target_entity is not the stock one'),
                'D' .. tag .. ': ours stands down (span)')
      else
         expect(has('party_attack_hostile_only: replaced after it was applied'), 'D' .. tag .. ': ours is replaced by ACE\'s, logged')
      end
   else
   -- A / B
   for _, name in ipairs(REFUSED) do
      local s = order(name, { config = OFF, ace = ace })
      expect(issued(s), 'A' .. tag .. ' stock: the party is sent to attack the ' .. name .. ': ' .. s.tasks .. ' ' .. s.err)
      local f = order(name, { ace = ace })
      expect(nothing(f) and f.n and f.n.refused == 1, 'B' .. tag .. ': the order on the ' .. name .. ' is refused: ' .. f.tasks .. ' / ' .. f.marker .. ' ' .. f.err)
   end
   local s, f = order('hostile_goblin', { config = OFF, ace = ace }), order('hostile_goblin', { ace = ace })
   expect(issued(s) and issued(f) and f.tasks == s.tasks and f.saved == s.saved and f.marker == s.marker and f.effects == s.effects and f.n.refused == 0,
          'B' .. tag .. ': a hostile goblin with health gets exactly stock\'s order: ' .. f.tasks .. ' / ' .. s.tasks)
   -- C: destroyed after the client sent the order
   local function destroyed_target(cfg)
      world({ config = cfg, ace = ace })
      local g = TARGETS.hostile_goblin()
      g.valid = false
      local ok, err = pcall(W.service.party_attack_target_entity, W.service, nil, nil, W.party, g)
      local live = 0
      for _, t in ipairs(W.tasks) do if not t.destroyed then live = live + 1 end end
      return ok, tostring(err), live
   end
   local sok, _, slive = destroyed_target(OFF)
   local fok, ferr, flive = destroyed_target({})
   expect(sok and slive == 2, 'C' .. tag .. ' stock: the members are sent after a destroyed target (' .. slive .. ' tasks)')
   expect(fok and flive == 0 and stonehearth_expanded_bugfix._party_attack_hostile_only.gone == 1, 'C' .. tag .. ': a destroyed target is refused without an error: ' .. ferr)
   local function destroyed_party(cfg)
      world({ config = cfg, ace = ace })
      local g = TARGETS.hostile_goblin()
      W.party.valid = false
      return pcall(W.service.party_attack_target_entity, W.service, nil, nil, W.party, g)
   end
   local pok = destroyed_party(OFF)
   local qok, qerr = destroyed_party({})
   expect(not pok, 'C' .. tag .. ' stock: a destroyed party raises')
   expect(qok, 'C' .. tag .. ': a destroyed party is refused without an error: ' .. tostring(qerr))
   -- arguments that are not entities: stock's validator, as before
   for _, cfg in ipairs({ OFF, {} }) do
      world({ config = cfg, ace = ace })
      local ok, err = pcall(W.service.party_attack_target_entity, W.service, nil, nil, W.party, { name = 'not an entity' })
      expect(not ok and tostring(err):find('validation failed: argument 2', 1, true), 'B' .. tag .. ': a target that is not an entity: stock\'s validator error (' .. tostring(err) .. ')')
   end
   world({ ace = ace })
   expect(has('party_attack_hostile_only: applied') and not has('replaced after it was applied'), 'D' .. tag .. ': applied (ACE 0.9.6.21b does not override it)')
   end
end
order('own_unit', {})
expect(has('party_attack_hostile_only: a party attack order on test:own_soldier (player_1) refused: not hostile to the party') and
       has('party_attack_hostile_only: patched code is running'), 'B: the refusal is logged')
order('hostile_tent', {})
expect(has('refused: cannot be killed (no health)'), 'B: an unkillable target is logged as such')

-- E. stand-downs
local FUTURE = 'local C = class()\nfunction C:party_attack_target_entity(session, response, party, target_entity)\n   FUTURE_CALLS = (FUTURE_CALLS or 0) + 1\nend\nreturn C\n'
world({ future_ace = 'before', future_src = FUTURE })
expect(has('party_attack_hostile_only: NOT applied (CombatServerCommandsService:party_attack_target_entity is not the stock one'),
       'E: ACE shipping its own version, patched before us: not applied (span)')
world({ future_ace = 'after', future_src = FUTURE })
expect(has('party_attack_hostile_only: replaced after it was applied (ACE\'s own version or another mod\'s): that one is in use'),
       'E: ACE shipping its own version, patched after us: the first game loop logs that ours is replaced')
W.service:party_attack_target_entity(nil, nil, W.party, TARGETS.own_unit())
expect(rawget(_G, 'FUTURE_CALLS') == 1 and #W.tasks == 0, 'E: ACE\'s version is the one called')
world({ src = '\n' .. SVC_SRC })
expect(has('party_attack_hostile_only: NOT applied (CombatServerCommandsService:party_attack_target_entity is not the stock one'), 'E: a moved stock file: not applied')
world({ other_mod = {} })
expect(has('party_attack_hostile_only: applied'), 'E: the other mod: applied (the other mod has no fix of this bug)')
world({ config = OFF })
expect(has('party_attack_hostile_only: NOT applied (off (mods.stonehearth_expanded_bugfix.party_attack_hostile_only = false; default true)'), 'E: off when set false')
world({ config = { ['mods.stonehearth_expanded_bugfix.party_attack_hostile_only'] = 'off' } })
expect(has('party_attack_hostile_only: NOT applied (off'), 'E: off when set "off"')

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

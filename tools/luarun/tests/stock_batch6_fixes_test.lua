-- Offline test for the stonehearth_expanded_bugfix the other mod list fixes of 2026-11-26 (batch 6, stock code; all on by default):
--  commands_restore_state   stock commands_component.lua restore: a base command keeps its saved enabled / locked
--                                 state and event data (stock: back to the default, plus a warning per command)
--  titan_summon_cancel      stock wait_for_requirements_met_encounter.lua: the cancellation event is heard on the
--                                 player's game master too (where the titan summon is sent), also when the game master
--                                 appears only at game load; stop() removes both listeners
--  player_color_release     stock client_state_service.lua: a colour change moves the booking; joins never run out
--  backpack_unload_wait     stock fill_storage_from_backpack_action.lua: the unload loop waits 5 s, and ends at
--                                 once when no backpack item fits the storage (run through the real loop_action.lua,
--                                 placeholders.lua and pickup_item_type_from_backpack think; 1.1 item 19) (the stock twin
--                                 of stonehearth_expanded_ace PATCH 35)
--  dispatch_abandon_keep    stock dispatch_quest_encounter.lua: an abandon request for a quest without an abandon
--                                 edge keeps the quest; with an edge as stock (the dialog halves: the UI tests)
-- Runs the real stock 1.1.0.949 files under their real names (span checks) and the whole stonehearth_expanded_bugfix file.
-- Usage: luarun.exe <lua dll> stock_batch6_fixes_test.lua <stock stonehearth dir> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutations (each must FAIL): cmdkeep (a base command's saved values dropped again), gmlisten (no game-master listener),
--   nodrop (stop() leaves the game-master listener), defer (no listener when the game master comes at load),
--   colormove (the old colour stays booked), leavefree (a player who leaves keeps the colour), rebuild (no rebuild when
--   no colour is free), unload (the loop keeps 2 s), abandonkeep (an abandon deletes the quest again), nofit (the unload
--   loop waits out its timeout when no backpack item fits the storage), nofilterarg (no filter in the loop's arguments),
--   fitalways (the loop ends while an item still fits), v838_over (with the other mod, the other mod's fix makes our loop 30 s again),
--   v838_later (with the other mod, applied at once: another mod loaded first keeps its 30 s)
local K, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   cmdkeep = { '            local command = self._sv.commands[uri]                    -- [stonehearth_expanded] a base command, already added\n            if command then',
               '            local command = nil\n            if command then' },
   gmlisten = { '         if game_master then\n            listen_on_game_master(self, game_master)', '         if game_master then\n            local _ = nil' },
   nodrop = { '   WRM.stop = function(self, ...)\n      drop_extra(self)', '   WRM.stop = function(self, ...)\n      local _ = drop_extra' },
   defer = { '               if gm then\n                  listen_on_game_master(self, gm)', '               if gm then\n                  local _ = nil' },
   colormove = { '            if owner == player_id and name ~= color_name then          -- [stonehearth_expanded] the colour this player had',
                 '            if false then' },
   leavefree = { '            if owner == player_id then                                  -- [stonehearth_expanded] stock frees the client state\'s name only (\'\')',
                 '            if false then' },
   rebuild = { '         rebuild(self)                                                  -- [stonehearth_expanded] leaked bookings of players not here',
               '         local _ = rebuild' },
   unload = { '      params.break_timeout = wait_ms\n', '' },
   v838_over = { "args.name == 'empty backpack' and args.break_timeout == wait_ms then", 'false then' },
   v838_later = { "   if PAIRS.installed() then\n      return PAIRS.later('backpack_unload_wait'", "   if false then\n      return PAIRS.later('backpack_unload_wait'" },
   abandonkeep = { '      if type(info) == \'table\' and not info.abandon_out_edge then', '      if false then' },
   dq_over = { 'return same_span(fn, DISPATCH_FILE, 124, 131) or twin_file(fn) ~= nil', 'return same_span(fn, DISPATCH_FILE, 124, 131)' },
   dq_later = { "   if PAIRS.installed() and PAIRS.ace() then\n      return PAIRS.later('dispatch_abandon_keep'", "   if false then\n      return PAIRS.later('dispatch_abandon_keep'" },
   nofit = { '         return stock_condition(ai, entity, args) or none_fit(ai, args)\n', '         return stock_condition(ai, entity, args)\n' },
   nofilterarg = { '         if okp and ph ~= nil then params[FILTER] = ph end\n', '' },
   fitalways = { '            if not okf or fits then\n               return false\n            end\n         end\n         n.none_fit', '            if false then\n               return false\n            end\n         end\n         n.none_fit' },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local W
local function expect(c, m)
   if c then passes = passes + 1 else fails = fails + 1; print('FAIL: ' .. m) end
end
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local function deep_copy(t) if type(t) ~= 'table' then return t end local r = {}; for k, v in pairs(t) do r[k] = deep_copy(v) end return r end
local COMMAND_JSON = {
   ['cmd:a'] = { name = 'a', description = 'A on', disabled_description = 'A off' },
   ['cmd:b'] = { name = 'b', description = 'B on', default_enabled = false, disabled_description = 'B off' },
   ['cmd:extra'] = { name = 'extra', description = 'X on', disabled_description = 'X off' },
}
local COLOR_DATA = {}
for i = 1, 8 do COLOR_DATA['c' .. i] = { r = i, g = i, b = i } end
local SRC = {
   CC = { K .. '/components/commands/commands_component.lua', 'stonehearth/components/commands/commands_component.lua' },
   WRM = { K .. '/services/server/game_master/controllers/encounters/wait_for_requirements_met_encounter.lua',
           'stonehearth/services/server/game_master/controllers/encounters/wait_for_requirements_met_encounter.lua' },
   CSS = { K .. '/services/server/client_state/client_state_service.lua', 'stonehearth/services/server/client_state/client_state_service.lua' },
   CS = { K .. '/services/server/client_state/client_state.lua', 'stonehearth/services/server/client_state/client_state.lua' },
   FILL = { K .. '/ai/actions/fill_storage_from_backpack_action.lua', 'stonehearth/ai/actions/fill_storage_from_backpack_action.lua' },
   CAF = { K .. '/services/server/ai/compound_action_factory.lua', 'stonehearth/services/server/ai/compound_action_factory.lua' },
   DQ = { K .. '/services/server/game_master/controllers/encounters/dispatch_quest_encounter.lua',
          'stonehearth/services/server/game_master/controllers/encounters/dispatch_quest_encounter.lua' },
}
for k, v in pairs(SRC) do v[3] = read(v[1]) end
-- one unload loop as the game runs it: stock loop_action.lua (start_thinking, the break condition after every iteration,
-- the break_timeout timer) with its arguments replaced from the action's own (the real placeholders.lua; the replace of
-- ai_service.lua 403-422); each iteration: stock pickup_item_type_from_backpack's think on the think-time backpack (an item
-- that passes the filter: out of the backpack into the hands), then the walk and drop planned at once (the hands empty).
-- Returns { done = the loop's think output came at once, kept = iterations kept, timer = a break_timeout still running }
local LOOP_RUN = {}
local function loop_replace(ca, args)
   local out = {}
   for name, value in pairs(args) do
      if type(value) == 'table' and value.__placeholder ~= nil then
         out[name] = value:__eval(ca)
      elseif type(value) == 'table' and getmetatable(value) == nil then
         out[name] = loop_replace(ca, value)
      else
         out[name] = value
      end
   end
   return out
end
local function run_loop(factory, filter_fn, materials)
   local R = { done = false }
   local looper
   for _, a in ipairs(factory._activity_sequence) do if a.name == 'stonehearth:loop' then looper = a.args.looper end end
   local chain = setmetatable({}, { __index = function() return function(s) return s end end })
   local saved_logger, saved_get_config = radiant.log.create_logger, radiant.util.get_config
   radiant.log.create_logger = function() return chain end
   radiant.util.get_config = function(k, d) if k == 'enable_cpp_compound_action' then return false end return d end
   local Pick = LOOP_RUN.Pick or assert(loadstring(LOOP_RUN.pick_src, '@stonehearth/ai/actions/pickup_item_type_from_backpack_action.lua'))()
   LOOP_RUN.Pick = Pick
   local LA = assert(loadstring(LOOP_RUN.loop_src, '@stonehearth/ai/actions/loop_action.lua'))()
   local fill_ca = { _get_args = function() return { filter_fn = filter_fn, storage = 'the storage' } end,
                     _get_argument_template = function() return {} end }
   local ai_service = stonehearth.ai
   local saved = { ai_service.get_next_object_id, ai_service.add_ai_graph_node, ai_service.get_previous_compound_action,
                   ai_service.replace_placeholders, ai_service.create_compound_action_node, radiant.set_realtime_timer }
   local next_id = 0
   ai_service.get_next_object_id = function() next_id = next_id + 1; return next_id end
   ai_service.add_ai_graph_node = function() end
   ai_service.get_previous_compound_action = function() return fill_ca end
   ai_service.replace_placeholders = loop_replace
   ai_service.create_compound_action_node = function()
      return { start_thinking = function(_, action_ai, entity, args)
                  local out
                  local step = { CURRENT = action_ai.CURRENT, set_think_output = function(_, o) out = o end, protect_argument = function() end }
                  local pick = setmetatable({}, Pick)
                  pick:start_thinking(step, entity, { filter_fn = filter_fn, description = 'items to restock' })
                  if out then
                     action_ai.CURRENT.carrying = nil              -- (drop_carrying_in_storage: walk + drop planned)
                     action_ai:set_think_output({})
                  end
               end,
               stop_thinking = function() end, destroy = function() end }
   end
   radiant.set_realtime_timer = function(_, ms, fn)
      local t = { ms = ms, fn = fn }
      R.timer = t
      return { destroy = function() t.dead = true end }
   end
   local items = {}
   for k, m in ipairs(materials) do items['i' .. k] = { material = m } end
   local state = { storage = { items = items, remove_item = function(s, id) s.items[id] = nil end } }
   local la = LA('citizen', 'route', nil)
   local ok, err = pcall(la.start_thinking, la, { CURRENT = state, set_think_output = function() R.done = true end }, 'citizen', { looper = looper })
   ai_service.get_next_object_id, ai_service.add_ai_graph_node, ai_service.get_previous_compound_action,
      ai_service.replace_placeholders, ai_service.create_compound_action_node, radiant.set_realtime_timer = unpack(saved)
   radiant.log.create_logger, radiant.util.get_config = saved_logger, saved_get_config
   if not ok then error(err, 0) end
   R.kept = la._loop_count
   if R.timer and R.timer.dead then R.timer = nil end
   R.left = 0
   for _ in pairs(items) do R.left = R.left + 1 end
   return R
end
LOOP_RUN.loop_src = read(K .. '/ai/actions/loop_action.lua')
LOOP_RUN.pick_src = read(K .. '/ai/actions/pickup_item_type_from_backpack_action.lua')
LOOP_RUN.ph_src = read(K .. '/services/server/ai/placeholders.lua')

-- events: obj -> event -> listeners
local function trigger(obj, ev, args)
   local list = {}
   for _, l in ipairs(W.events) do if l.alive and l.obj == obj and l.ev == ev then list[#list + 1] = l end end
   for _, l in ipairs(list) do
      if l.once then l.alive = false end
      l.fn(args)
   end
end
local function alive(obj, ev) local n = 0; for _, l in ipairs(W.events) do if l.alive and l.obj == obj and l.ev == ev then n = n + 1 end end return n end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, events = {}, config = opts.config or {}, warnings = 0, destroyed = 0, gm = {}, pops = {}, presence = {}, loop = {} }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod
   _G.stonehearth_ace = opts.ace
   _G.class = class
   _G.ClientStateService = nil
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = function(x, y, z) return { x = x, y = y, z = z } end, Point2 = function() return {} end } }
   local placeholder = setmetatable({}, { __index = function(t, k) return t end })
   local logger = setmetatable({}, { __index = function(t, k)
      if k == 'warning' then return function(_, fmt) if tostring(fmt):find('already exists', 1, true) then W.warnings = W.warnings + 1 end end end
      return function() end
   end })
   _G.require = function(p)
      if p == 'lib.game_master.game_master_lib' then
         return { destroy_node = function() W.destroyed = W.destroyed + 1 end }
      end
      error('unexpected require ' .. tostring(p))
   end
   _G.stonehearth = {
      ai = { NIL = 'NIL', UP = placeholder, ARGS = placeholder, ENTITY = placeholder, CURRENT = placeholder,
             create_activity = function(_, name, args) return { name = name, args = args } end },
      population = { get_population = function(_, pid) W.pops[pid] = W.pops[pid] or { name = 'pop ' .. pid }; return W.pops[pid] end },
      game_master = { get_game_master = function(_, pid) return W.gm[pid] end },
      town = { get_town = function() return { is_town_suspended = function() return false end } end },
      calendar = { set_interval = function() return { destroy = function() end } end },
      bulletin_board = { remove_bulletin = function(_, b) b.removed = true end },
      presence = { update_presence_for_player = function(_, pid, d) W.presence[pid] = d end },
   }
   if opts.real_placeholders then                                    -- (placeholders.lua: the game's Lua placeholders)
      local PH = assert(loadstring(LOOP_RUN.ph_src, '@stonehearth/services/server/ai/placeholders.lua'))()
      for k, v in pairs(PH) do if k ~= 'INVALID_PLACEHOLDER' then stonehearth.ai[k] = v end end
   end
   _G.radiant = {
      class = class, validator = { expect_argument_types = function() end },
      deep_copy = deep_copy,
      log = { create_logger = function() return logger end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               to_point3 = function(c) return c and { x = c.r, y = c.g, z = c.b } end },
      entities = { get_json = function(comp) return comp._json end },
      resources = { load_json = function(uri) return COMMAND_JSON[uri] end },
      create_controller = function(name, pid, color)                -- the real client_state.lua controller
         assert(name == 'stonehearth:client_state', 'unexpected controller ' .. tostring(name))
         local st = setmetatable({ _sv = {} }, { __index = W.CS })
         st:initialize()
         st:create(pid, color)
         return st
      end,
      events = {
         listen = function(obj, ev, a, b)
            if obj == radiant and ev == 'radiant:required_loaded' then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
            return { destroy = function() end }
         end,
         listen_once = function(obj, ev, fn)
            local l = { obj = obj, ev = ev, fn = fn, alive = true, once = true }
            W.events[#W.events + 1] = l
            return { destroy = function() l.alive = false end }
         end,
         trigger = trigger,
      },
      get_realtime = function() return 0 end,
      on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn; return { destroy = function() end } end,
   }
   local function load(key) return assert(loadstring(SRC[key][3], '@' .. SRC[key][2]))() end
   W.CC = load('CC')
   W.WRM = load('WRM')
   load('CSS'); W.CSS = rawget(_G, 'ClientStateService')
   W.CS = load('CS')
   W.DQ = load('DQ')
   local CAF = load('CAF')
   stonehearth.ai.create_compound_action = function(_, cls) return CAF(cls) end
   W.factory = load('FILL')
   for _, a in ipairs(W.factory._activity_sequence) do
      if a.name == 'stonehearth:loop' then W.params = a.args.looper:get_args() end
   end
   W.marked = 0
   W.RD = { mark_errand_failed = function() W.marked = W.marked + 1 end }
   W.stock = { restore = W.CC.restore, create = W.WRM._create_cancellation_listener, stop = W.WRM.stop,
               set_color = W.CSS.set_color_command, next_color = W.CSS._get_next_unused_color, remove = W.CSS.remove_player }
   radiant.mods = {
      require = function(p)
         if p == 'stonehearth.components.commands.commands_component' then return W.CC end
         if p == 'stonehearth.services.server.game_master.controllers.encounters.wait_for_requirements_met_encounter' then return W.WRM end
         if p == 'stonehearth.services.server.client_state.client_state_service' then return W.CSS end
         if p == 'stonehearth.services.server.inventory.restock_director' then return W.RD end
         if p == 'stonehearth.services.server.game_master.controllers.encounters.dispatch_quest_encounter' then return W.DQ end
         return nil
      end,
      load_script = function(p)
         if p == 'stonehearth/ai/actions/fill_storage_from_backpack_action.lua' then return W.factory end   -- (ACE's file in ACE games)
         return nil
      end,
   }
   if opts.before_load then opts.before_load() end
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do l.fn() end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

-- commands_restore_state --------------------------------------------------------------------------------------------
local function commands_case(restore)
   local comp = setmetatable({ _sv = {}, __saved_variables = { mark_changed = function() end }, _json = { commands = { 'cmd:a', 'cmd:b' } } },
                             { __index = W.CC })
   comp:initialize()
   comp:add_command('cmd:extra')                                      -- a command a script added (not a base command)
   comp._sv.commands['cmd:a'].enabled = false                        -- a script disabled and locked it
   comp._sv.commands['cmd:a'].locked_value = 'lock'
   comp._sv.commands['cmd:a'].previous_value = 'prev'
   comp._sv.commands['cmd:a'].event_data = { used = 1 }
   comp._sv.commands['cmd:b'].enabled = true                         -- default off, switched on
   comp._sv.commands['cmd:extra'].enabled = false
   comp._sv.commands['cmd:gone'] = { enabled = false }               -- its JSON no longer exists
   comp._sv = deep_copy(comp._sv)                                     -- as loaded from the save
   W.warnings = 0
   restore(comp)
   local c = comp._sv.commands
   return { a = c['cmd:a'], b = c['cmd:b'], extra = c['cmd:extra'], gone = c['cmd:gone'], warnings = W.warnings }
end
world()
expect(has('commands_restore_state: applied'), 'the twin: applied by default')
do
   local s, f = commands_case(W.stock.restore), commands_case(W.CC.restore)
   expect(s.a.enabled == true and s.a.locked_value == nil and s.a.event_data == nil and s.b.enabled == false and s.warnings == 2,
          'the twin: stock: base commands back to the default, two "already exists" warnings (' .. tostring(s.a.enabled) .. ', ' .. s.warnings .. ')')
   expect(f.a.enabled == false and f.a.locked_value == 'lock' and f.a.previous_value == 'prev' and f.a.event_data and f.a.event_data.used == 1
          and f.a.description == 'A off', 'the twin: fixed: a keeps disabled, locked, its data and the disabled description (' .. tostring(f.a.enabled) .. ', ' .. tostring(f.a.description) .. ')')
   expect(f.b.enabled == true and f.b.description == 'B on', 'the twin: fixed: b keeps its switched-on state (' .. tostring(f.b.enabled) .. ')')
   expect(s.extra.enabled == false and f.extra.enabled == false and s.gone == nil and f.gone == nil, 'the twin: a script-added command kept and a missing one dropped, as stock')
   expect(f.warnings == 0, 'the twin: fixed: no "already exists" warnings (' .. f.warnings .. ')')
   local n = stonehearth_expanded_bugfix._commands_restore_state
   expect(n and n.kept == 2 and n.not_default == 2, 'the twin: counted (kept ' .. tostring(n and n.kept) .. ', not default ' .. tostring(n and n.not_default) .. ')')
end
world({ config = { ['mods.stonehearth_expanded_bugfix.commands_restore_state'] = false } })
expect(has('commands_restore_state: NOT applied (off') and W.CC.restore == W.stock.restore, 'the twin: off with false')
do   -- a changed file: stands down
   local saved = SRC.CC[3]
   SRC.CC[3] = '\n' .. saved
   world()
   expect(has('commands_restore_state: NOT applied (CommandsComponent restore / add_command are not the stock ones'), 'the twin: a changed file stands it down')
   SRC.CC[3] = saved
end

-- titan_summon_cancel -------------------------------------------------------------------------------------------------
local INFO = { cancellation_event = 'stonehearth:summon_titan', requirements = { x = {} }, recheck_delay = '5m' }
local function wait_case(opts)
   W.destroyed = 0
   if opts.no_gm then W.gm.p1 = nil else W.gm.p1 = W.gm.p1 or { name = 'gm p1' } end
   local enc = setmetatable({ _sv = {}, __saved_variables = { mark_changed = function() end } }, { __index = W.WRM })
   enc:initialize()
   local ctx = { player_id = 'p1', encounter = {}, parent_node = {}, arc = { trigger_next_encounter = function() end } }
   if opts.restore then
      enc._sv.ctx, enc._sv._info, enc._sv.delay = ctx, deep_copy(opts.info or INFO), '5m'
      enc:restore()
   else
      enc:start(ctx, deep_copy(opts.info or INFO))
   end
   return enc
end
world()
expect(has('titan_summon_cancel: applied'), 'the twin: applied by default')
do
   W.WRM._create_cancellation_listener, W.WRM.stop = W.stock.create, W.stock.stop   -- stock first
   local e = wait_case({})
   trigger(W.gm.p1, 'stonehearth:summon_titan')
   expect(W.destroyed == 0 and not e._sv._cancellation_event_happened, 'the twin: stock: the summon on the game master cancels nothing')
   trigger(W.pops.p1, 'stonehearth:summon_titan')
   expect(W.destroyed == 1, 'the twin: stock: an event on the population cancels')
end
world()
do
   local e = wait_case({})
   expect(alive(W.gm.p1, 'stonehearth:summon_titan') == 1 and alive(W.pops.p1, 'stonehearth:summon_titan') == 1, 'the twin: fixed: a listener on each')
   trigger(W.gm.p1, 'stonehearth:summon_titan')
   expect(W.destroyed == 1 and e._sv._cancellation_event_happened, 'the twin: fixed: the summon on the game master cancels the wait (' .. W.destroyed .. ')')
   expect(alive(W.gm.p1, 'stonehearth:summon_titan') == 0 and alive(W.pops.p1, 'stonehearth:summon_titan') == 0, 'the twin: fixed: both listeners gone after it')
   trigger(W.pops.p1, 'stonehearth:summon_titan')
   expect(W.destroyed == 1, 'the twin: fixed: cancelled once')
   expect(has('titan_summon_cancel: stonehearth:summon_titan on the game master of p1 cancelled a wait'), 'the twin: one log line')
   e = wait_case({})                                                  -- the population fires first: the game master one goes too
   trigger(W.pops.p1, 'stonehearth:summon_titan')
   expect(W.destroyed == 1 and alive(W.gm.p1, 'stonehearth:summon_titan') == 0, 'the twin: fixed: population first: cancelled once, game-master listener gone')
   e = wait_case({})                                                  -- stopped before the summon: nothing left
   e:stop()
   expect(alive(W.gm.p1, 'stonehearth:summon_titan') == 0 and alive(W.pops.p1, 'stonehearth:summon_titan') == 0, 'the twin: fixed: stop() removes both')
   trigger(W.gm.p1, 'stonehearth:summon_titan')
   expect(W.destroyed == 0, 'the twin: fixed: a stopped wait is not cancelled again')
   e = wait_case({ restore = true, no_gm = true })                    -- restored while the game master is not there yet
   expect(alive(radiant, 'radiant:game_loaded') == 1 and alive(W.pops.p1, 'stonehearth:summon_titan') == 1, 'the twin: fixed: restore without a game master: waits for game load')
   W.gm.p1 = { name = 'gm p1 (loaded)' }
   trigger(radiant, 'radiant:game_loaded')
   expect(alive(W.gm.p1, 'stonehearth:summon_titan') == 1, 'the twin: fixed: the game-master listener made at game load')
   trigger(W.gm.p1, 'stonehearth:summon_titan')
   expect(W.destroyed == 1, 'the twin: fixed: a restored wait is cancelled by the summon')
   e = wait_case({ info = { requirements = { x = {} }, recheck_delay = '5m' } })   -- no cancellation event: no listeners
   expect(alive(W.gm.p1, 'stonehearth:summon_titan') == 0 and alive(W.pops.p1, 'stonehearth:summon_titan') == 0, 'the twin: no cancellation event: no listener')
   local n = stonehearth_expanded_bugfix._titan_summon_cancel
   expect(n and n.cancelled == 2 and n.deferred == 1, 'the twin: counted (' .. tostring(n and n.cancelled) .. ' / ' .. tostring(n and n.deferred) .. ')')
end
world({ config = { ['mods.stonehearth_expanded_bugfix.titan_summon_cancel'] = 'off' } })
expect(has('titan_summon_cancel: NOT applied (off'), 'the twin: off with "off"')

-- player_color_release ------------------------------------------------------------------------------------------------
local function service()
   local svc = setmetatable({ __saved_variables = { mark_changed = function() end, get_data = function(self) self.d = self.d or {}; return self.d end } },
                            { __index = W.CSS })
   svc._sv = { client_states = {}, _colors = {}, _initialized = true }
   svc._color_data = COLOR_DATA
   return svc
end
local function used_names(svc) local r = {}; for _, st in pairs(svc._sv.client_states) do r[#r + 1] = st:get_color_name() or '?' end table.sort(r); return table.concat(r, ',') end
local function free_name(svc)                                         -- a colour no player here uses (as the picker offers)
   for n = 8, 1, -1 do
      local name = 'c' .. n
      local taken = false
      for _, st in pairs(svc._sv.client_states) do if st:get_color_name() == name then taken = true end end
      if not taken and not svc._sv._colors[name] then return name end
   end
   return nil                                                          -- (none free: the picker offers no other colour)
end
-- each round: a player joins, maybe picks another colour, and leaves
local function churn(svc, rounds, change)
   for i = 1, rounds do
      local pid = 'guest' .. i
      local ok, err = pcall(svc.add_player, svc, pid)
      if not ok then return 'join ' .. i .. ': ' .. tostring(err) end
      local pick = change and free_name(svc)
      if pick then svc:set_color_command({ player_id = pid }, {}, pick) end
      svc:remove_player(pid)
   end
   return 'ok'
end
local function bookings(svc, pid) local r = {}; for name, owner in pairs(svc._sv._colors) do if owner == pid then r[#r + 1] = name end end table.sort(r); return r end
world()
expect(has('player_color_release: applied'), 'the twin: applied by default')
do
   W.CSS.set_color_command, W.CSS._get_next_unused_color, W.CSS.remove_player = W.stock.set_color, W.stock.next_color, W.stock.remove   -- stock first
   local r1, r2 = churn(service(), 9, false), churn(service(), 9, true)
   expect(r1:find('table index is nil', 1, true) ~= nil and r2:find('table index is nil', 1, true) ~= nil,
          'the twin: stock: 8 players who joined and left (with or without a colour change), the 9th join raises (' .. r1 .. ' / ' .. r2 .. ')')
end
world()
do
   local f = service()
   local r = churn(f, 20, false) .. ' / ' .. churn(f, 20, true)
   expect(r == 'ok / ok', 'the twin: fixed: 40 players joined and left, half with a colour change: no error (' .. r .. ')')
   local booked = 0
   for _ in pairs(f._sv._colors) do booked = booked + 1 end
   expect(booked == 0, 'the twin: fixed: nothing left booked once everyone left (' .. booked .. ')')
   local one = service()                                              -- one join and leave, no colour change: freed at once
   one:add_player('solo')
   local had = #bookings(one, 'solo')
   one:remove_player('solo')
   local left = 0
   for _ in pairs(one._sv._colors) do left = left + 1 end
   expect(had == 1 and left == 0, 'the twin: fixed: a player who leaves frees the colour at once (' .. had .. ' / ' .. left .. ')')
   -- a present player who changes colour keeps exactly one booking, the new one
   f:add_player('host')
   local first = bookings(f, 'host')
   local target = first[1] == 'c5' and 'c6' or 'c5'
   f:set_color_command({ player_id = 'host' }, {}, target)
   local mine = bookings(f, 'host')
   expect(#first == 1 and #mine == 1 and mine[1] == target and f._sv.client_states.host:get_color_name() == target and W.presence.host ~= nil,
          'the twin: fixed: the change moves the booking (' .. table.concat(first, ',') .. ' -> ' .. table.concat(mine, ',') .. ')')
   f:add_player('guest')
   expect(bookings(f, 'guest')[1] ~= target, 'the twin: fixed: the next join does not get the host\'s new colour')
   -- a save with leaked bookings (from before the fix): the join rebuilds them first
   local leaked = service()
   for i = 1, 8 do leaked._sv._colors['c' .. i] = 'left' .. i end
   local ok, err = pcall(leaked.add_player, leaked, 'newcomer')
   expect(ok and leaked._sv.client_states.newcomer ~= nil and has('bookings of players no longer here released'),
          'the twin: fixed: all 8 leaked: the join rebuilds and gets a colour (' .. tostring(err) .. ')')
   -- 8 players here, a 9th joins: a colour is shared instead of the error
   local full = service()
   for i = 1, 8 do full:add_player('p' .. i) end
   ok, err = pcall(full.add_player, full, 'p9')
   expect(ok and full._sv.client_states.p9 ~= nil and has('no free player colour left; c1 is shared'), 'the twin: fixed: a 9th player: c1 shared, no error (' .. tostring(err) .. ')')
   local held = 0
   for i = 1, 8 do held = held + #bookings(full, 'p' .. i) end
   expect(held == 8, 'the twin: the 8 others keep their bookings (' .. held .. ')')
end
world({ config = { ['mods.stonehearth_expanded_bugfix.player_color_release'] = 0 } })
expect(has('player_color_release: NOT applied (off'), 'the twin: off with 0')

-- backpack_unload_wait ------------------------------------------------------------------------------------------------
world()
expect(has('backpack_unload_wait: applied') and W.params.break_timeout == 5000, 'C5: applied by default, 5 s (' .. tostring(W.params.break_timeout) .. ')')
do
   local items = {}
   local ai = { CURRENT = { storage = { items = items } } }
   expect(W.params.break_condition(ai) == true, 'C5: the break condition still answers "empty" for an empty backpack')
   items.x = true
   expect(W.params.break_condition(ai) == false, 'C5: and "not empty" for a filled one')
   W.RD:mark_errand_failed(1)
   expect(W.marked == 1 and stonehearth_expanded_bugfix._backpack_unload_wait.errand_failures == 1, 'C5: errand failures counted, the call goes on')
end
-- the loop ends at once when no item left in the think-time backpack fits the storage (a leftover the storage does not
-- take); not while one still fits; an empty backpack as stock
do
   local WOOD = function(e) return e.material == 'wood' end
   world({ real_placeholders = true })
   local R = run_loop(W.factory, WOOD, { 'wood', 'stone', 'wood' })
   expect(R.done and R.kept == 2 and R.timer == nil and R.left == 1, 'C5: a leftover that does not fit: the loop ends at once after both woods (done '
          .. tostring(R.done) .. ', kept ' .. tostring(R.kept) .. ', timer ' .. tostring(R.timer and R.timer.ms) .. ')')
   expect(stonehearth_expanded_bugfix._backpack_unload_wait.none_fit == 1 and has('(1 loops ended at once: no item left in the backpack fits that storage)'),
          'C5: counted, the minute line')
   R = run_loop(W.factory, WOOD, { 'wood', 'wood' })
   expect(R.done and R.kept == 2 and R.timer == nil and R.left == 0, 'C5: an emptied backpack: ends at once as stock')
   R = run_loop(W.factory, WOOD, { 'stone', 'wood', 'stone', 'wood', 'wood' })
   expect(R.done and R.kept == 3 and R.left == 2, 'C5: leftovers among the items: every wood planned first (kept ' .. tostring(R.kept) .. ')')
   expect(has('backpack_unload_wait: on (each item of a backpack unload may take 5 s to plan, stock: 2 s; the loop ends at once when no backpack item fits the storage; restock errand failures counted)'),
          'C5: the on line')
   world({ real_placeholders = true, config = { ['mods.stonehearth_expanded_bugfix.backpack_unload_wait'] = false } })
   R = run_loop(W.factory, WOOD, { 'wood', 'stone', 'wood' })
   expect(not R.done and R.timer and R.timer.ms == 2000, 'C5: off: stock waits out its 2 s for the leftover')
end
world({ config = { ['mods.stonehearth_expanded_bugfix.backpack_unload_wait'] = 12 } })
expect(W.params.break_timeout == 12000, 'C5: a number of seconds (12 s): ' .. tostring(W.params.break_timeout))
world({ config = { ['mods.stonehearth_expanded_bugfix.backpack_unload_wait'] = false } })
expect(W.params.break_timeout == 2000 and has('backpack_unload_wait: NOT applied (off'), 'C5: off: stock\'s 2 s')
do   -- ACE's override (another file) is what the stock path loads in ACE games: stands down
   local saved = SRC.FILL[2]
   SRC.FILL[2] = 'stonehearth_ace/ai/actions/fill_storage_from_backpack_action.lua'
   world()
   expect(W.params.break_timeout == 2000 and has('backpack_unload_wait: NOT applied (the backpack unload loop is not the stock one'),
          'C5: ACE\'s file loaded: stands down (PATCH 35 does it there)')
   SRC.FILL[2] = saved
end
-- D.0 (the user 2026-12-11: our 5 s replaces the other mod's 30 s): with the other mod installed decided at the first game loop; ours goes over
-- the other mod's fix on LooperAction:get_break_timeout for our loop only. The stand-ins: stock's get_break_timeout (134-137, its
-- two lines) and, for the twin, our own one-line raise to 30 s for "empty backpack" loops in a chunk named like the other mod's file.
do
   local LA, raised
   local function stock_la()
      LA = { get_break_timeout = assert(loadstring(string.rep('\n', 133) .. 'return function(self)\nassert(self._args.break_timeout)\nreturn self._args.break_timeout\nend',
                                                   '@stonehearth/ai/actions/loop_action.lua'))() }
      raised = { n = 0 }
   end
   local function v838()
      LA.get_break_timeout = assert(loadstring('local inner, c = ...\nreturn function(self, ...) local t = inner(self, ...) if self._args.name == "empty backpack" and t < 30000 then c.n = c.n + 1 return 30000 end return t end',
                                               '@aoc/patches/v838_backpackloop.lua'))(LA.get_break_timeout, raised)
   end
   local function hook_require()
      local req = radiant.mods.require
      radiant.mods.require = function(p) if p == 'stonehearth.ai.actions.loop_action' then return LA end return req(p) end
   end
   local function timeout(name, t) return LA.get_break_timeout({ _args = { name = name, break_timeout = t } }) end
   local function loops() for _, fn in ipairs(W.loop) do fn() end end
   -- E1 another mod loaded first: the twin is on get_break_timeout before ours loads
   stock_la()
   world({ other_mod = {}, before_load = function() hook_require(); v838() end })
   local rd_mark = W.RD.mark_errand_failed
   expect(has('backpack_unload_wait: another mod is installed: decided at the first game loop') and W.params.break_timeout == 2000,
          'C5 the other mod first: decided at the first game loop, nothing before (' .. tostring(W.params.break_timeout) .. ')')
   loops()
   expect(W.params.break_timeout == 5000 and timeout('empty backpack', 5000) == 5000 and raised.n == 0,
          'C5 the other mod first: our loop keeps our 5 s over the twin (' .. tostring(timeout('empty backpack', 5000)) .. ', the twin raised ' .. raised.n .. ')')
   expect(timeout('empty backpack', 2000) == 30000 and timeout('other', 1000) == 1000,
          'C5 the other mod first: another "empty backpack" loop still goes to the twin, other loops unchanged')
   expect(has('ours goes over the other mod\'s fix (v838_backpackloop.lua)') and has('backpack_unload_wait: applied at the first game loop'),
          'C5 the other mod first: the over line and the applied line')
   expect(W.RD.mark_errand_failed == rd_mark and has('restock errand failures not counted (the other mod)'), 'C5 the other mod: no counting wrapper on mark_errand_failed')
   -- E2 ours first: the other mod installs the twin after our file, before the first game loop
   stock_la()
   world({ other_mod = {}, before_load = hook_require })
   v838()
   loops()
   expect(W.params.break_timeout == 5000 and timeout('empty backpack', 5000) == 5000 and raised.n == 0,
          'C5 ours first: our 5 s over the twin (' .. tostring(timeout('empty backpack', 5000)) .. ')')
   -- E3 the other mod without the twin (its kill switch): applied, get_break_timeout left stock's
   stock_la()
   local stock_fn = LA.get_break_timeout
   world({ other_mod = {}, before_load = hook_require })
   loops()
   expect(W.params.break_timeout == 5000 and LA.get_break_timeout == stock_fn and not has('ours goes over the other mod\'s fix'),
          'C5 the other mod, the twin off: applied, get_break_timeout untouched')
   -- E4 switch off with the other mod: nothing
   stock_la()
   v838()
   local v838_fn = LA.get_break_timeout
   world({ other_mod = {}, before_load = hook_require, config = { ['mods.stonehearth_expanded_bugfix.backpack_unload_wait'] = false } })
   loops()
   expect(W.params.break_timeout == 2000 and LA.get_break_timeout == v838_fn and has('backpack_unload_wait: NOT applied (off'),
          'C5 the other mod, switch off: the twin left alone')
end

-- dispatch_abandon_keep ---------------------------------------------------------------------------------------------
local function quest_case(abandon)
   local q = setmetatable({ _sv = {}, __saved_variables = { mark_changed = function() end } }, { __index = W.DQ })
   q:initialize()
   local bulletin = { removed = false }
   local next_triggered = 0
   q._sv.ctx = { player_id = 'p1', arc = { trigger_next_encounter = function() next_triggered = next_triggered + 1 end } }
   q._sv._info = { title = 'quest', requirements = { {} }, abandon_out_edge = abandon }
   q._sv.bulletin = bulletin
   local ok, err = pcall(q._on_abandon, q, {}, {})
   return { ok = ok, err = err, removed = bulletin.removed, kept = q._sv.bulletin == bulletin, out_edge = q._sv.resolved_out_edge, next = next_triggered }
end
world()
expect(has('dispatch_abandon_keep: applied'), 'the twin: applied by default')
do
   local none, edge = quest_case(nil), quest_case('abandoned')
   expect(none.ok and not none.removed and none.kept and none.out_edge == nil and none.next == 0,
          'the twin: fixed: a quest without an abandon edge is kept (bulletin there, no edge, arc not moved)')
   expect(has('dispatch_abandon_keep: an abandon request for a quest without an abandon edge (quest) kept the quest'), 'the twin: one log line')
   expect(edge.ok and edge.removed and not edge.kept and edge.out_edge == 'abandoned' and edge.next == 1,
          'the twin: a quest with an abandon edge: abandoned as stock (bulletin removed, the edge taken)')
   expect(stonehearth_expanded_bugfix._dispatch_abandon_keep.kept == 1, 'the twin: counted')
end
world({ config = { ['mods.stonehearth.stonehearth_expanded_dispatch_abandon_keep'] = 0 } })
do
   local none = quest_case(nil)
   expect(has('dispatch_abandon_keep: NOT applied (off') and none.removed and not none.kept and none.next == 0,
          'the twin: off with 0: stock deletes the quest (bulletin removed, the arc stays)')
end
world({ config = { ['mods.stonehearth.stonehearth_expanded_dispatch_abandon_keep'] = 'maybe' } })
expect(has('dispatch_abandon_keep: applied') and has('mods.stonehearth.stonehearth_expanded_dispatch_abandon_keep = maybe is not a switch value'),
       'the twin: a junk setting: the default (on) with one log line')
do   -- a changed file: stands down
   local saved = SRC.DQ[3]
   SRC.DQ[3] = '\n' .. saved
   world()
   expect(has('dispatch_abandon_keep: NOT applied (DispatchQuest:_on_abandon is not the stock one'), 'the twin: a changed file stands it down')
   SRC.DQ[3] = saved
end


-- with the other mod (D.0, 2026-12-11): ours goes over the other mod's fix (and the twin, another bug) in either load order; with ACE at
-- the first game loop. The other mod's functions are stand-ins of our own (one-line wrappers counting their calls, in chunks named
-- like the other mod's patch files; nothing of the other mod's code).
local function twin_like(file, inner, key)
   return assert(loadstring('local inner, W, key = ...; return function(...) W.other_mod[key] = (W.other_mod[key] or 0) + 1; return inner(...) end',
                            '@aoc/patches/' .. file))(inner, W, key)
end
local function abandon_pair(tag, keys)
   W.other_mod = {}
   local none = quest_case(nil)
   local passed_none = 0
   for _, k in ipairs(keys) do passed_none = passed_none + (W.other_mod[k] or 0) end
   local edge = quest_case('abandoned')
   expect(none.ok and none.kept and not none.removed and none.next == 0 and passed_none == 0,
          tag .. ': a quest without an abandon edge: ours keeps it, the other mod\'s wrappers not reached')
   local all = edge.ok and edge.removed and edge.out_edge == 'abandoned' and edge.next == 1
   for _, k in ipairs(keys) do all = all and W.other_mod[k] == 1 end
   expect(all, tag .. ': a quest with an abandon edge passes on through the other mod\'s wrappers to stock\'s')
end
world({ other_mod = {}, before_load = function() W.other_mod = {}; W.DQ._on_abandon = twin_like('v547_dispatch_abandon.lua', W.DQ._on_abandon, 'v547') end })
expect(has('dispatch_abandon_keep: ours goes over the other mod\'s _on_abandon (v547_dispatch_abandon.lua)') and has('dispatch_abandon_keep: applied'),
       'the twin the other mod first, no ACE: ours goes over the twin at apply')
abandon_pair('the twin the other mod first, no ACE', { 'v547' })
world({ other_mod = {} })
expect(has('dispatch_abandon_keep: applied') and not has('goes over the other mod'), 'the twin ours first, no ACE: applied over stock (the twin\'s own check then skips)')
local function ace_case(setup)
   world({ other_mod = {}, ace = {} })
   local stock = W.DQ._on_abandon
   local at_apply = has('dispatch_abandon_keep: another mod is installed: decided at the first game loop') and not has('dispatch_abandon_keep: applied')
         and W.DQ._on_abandon == stock
   W.other_mod = {}
   setup(stock)                                                       -- The other mod installs inside ACE's event
   for _, fn in ipairs(W.loop) do fn() end
   return at_apply
end
expect(ace_case(function(stock)
   W.DQ._on_abandon = twin_like('v546_onceonly.lua', stock, 'v546')
   W.DQ._on_abandon = twin_like('v547_dispatch_abandon.lua', W.DQ._on_abandon, 'v547')
end), 'the twin with ACE: nothing at apply (the twin finds stock\'s at its install), decided at the first game loop')
expect(has('dispatch_abandon_keep: ours goes over the other mod\'s _on_abandon (v547_dispatch_abandon.lua)')
       and has('dispatch_abandon_keep: applied at the first game loop'), 'the twin with ACE: ours goes over the twin over the twin')
abandon_pair('the twin with ACE', { 'v547', 'v546' })
ace_case(function(stock) W.DQ._on_abandon = twin_like('v546_onceonly.lua', stock, 'v546') end)
expect(has('dispatch_abandon_keep: ours goes over the other mod\'s _on_abandon (v546_onceonly.lua)'), 'the twin with ACE, the twin off: ours goes over the twin')
abandon_pair('the twin with ACE, the twin off', { 'v546' })
ace_case(function(stock) W.DQ._on_abandon = twin_like('../../other_mod/x.lua', stock, 'other') end)
expect(has('dispatch_abandon_keep: NOT applied at the first game loop (_on_abandon is held by'), 'the twin with ACE, another mod in the slot: ours stays out')

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
os.exit(fails == 0 and 0 or 1)

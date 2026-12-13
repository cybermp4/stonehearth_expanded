-- Offline test for stonehearth_expanded_bugfix order_hold (on by default, GAMEPLAY: move orders; Public release 1.0 item
-- 18, user yes 2026-12-04). Runs the REAL texts at their own lines: stock 1.1.0.949 run_to_location_ignoring_threats_action.lua
-- through the stock compound_action_factory.lua, and stock ai_component.lua:244-253 (add_action, LEAVE_SITE's hook), in a
-- mock world. The engine side is mocked: start_thinking / start / run / stop as the execution frame calls them, ai:execute
-- (each idle advances the real-time clock) and ai:abort (throws, as the engine unwinds).
--  A. on by default: applied ("order_hold: on"), the stock move action's priority (factory and class) raised from 0 to 1
--  B. the stand-still action is given once to an entity given the stock move action (add_action), to no other
--  C. ready at once for a combat order (reason 'combat command'), not for another reason
--  D. a hold: run idles in place (hold_position, no status text) until 30 real s after the order's first hold, then
--     aborts (never returns: the task is not completed); not ready again for that order; ready again for a new order
--  E. replaced before the limit (stop while running): counted as ended; the same order's later hold keeps the budget
--  F. off switch / a changed move action / no add_action hook: NOT applied, priorities untouched, no action given (the other mod: applied)
-- Usage: luarun.exe <lua dll> order_hold_test.lua <stock stonehearth dir> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutations (each must FAIL): no_raise, class_only, any_reason, think_ignores_limit, no_abort, keeps_old_order,
--   default_off, ignores_shape, raise_without_hook
local K, BF_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. p); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BF_SRC = read(BF_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local MUT = {
   no_raise = "   RUN.priority, base.priority = 1, 1      -- (the compound copies its class's priority when made: both)",
   class_only = "   RUN.priority, base.priority = 1, 1      -- (the compound copies its class's priority when made: both)",
   any_reason = "      if args.reason ~= OH.REASON then\n         return\n      end\n      local st = OH.state_for(entity, args)",
   think_ignores_limit = "      if st.expired or (st.since and radiant.get_realtime() - st.since >= OH.HOLD_S) then",
   no_abort = "      ai:abort('stonehearth_expanded order_hold: the order path was not ready in ' .. OH.HOLD_S .. ' s; back to work, the order still waits (as stock)')",
   keeps_old_order = "   if st == nil or st.key ~= key or (rec ~= nil and st.rec ~= nil and st.rec ~= rec) then",
   default_off = "   if config('order_hold', true) ~= true then",
   ignores_shape = "   if RUN.does ~= OH.DOES or RUN.priority ~= 0 or type(base) ~= 'table' or base.priority ~= 0 or type(seq) ~= 'table'\n         or #seq ~= 1 or type(seq[1]) ~= 'table' or seq[1].name ~= 'stonehearth:goto_location' then",
   raise_without_hook = "   local LS = stonehearth_expanded_bugfix._leave_site\n   local hooked, why = LS.hook()",
}
local MUT_TO = {
   no_raise = "",
   class_only = "   base.priority = 1",
   any_reason = "      local st = OH.state_for(entity, args)",
   think_ignores_limit = "      if false then",
   no_abort = "",
   keeps_old_order = "   if st == nil then",
   default_off = "   if config('order_hold', false) ~= true then",
   ignores_shape = "   if type(base) ~= 'table' then",
   raise_without_hook = "   RUN.priority, base.priority = 1, 1\n   local LS = stonehearth_expanded_bugfix._leave_site\n   local hooked, why = LS.hook()",
}
if MUTATION then
   local from = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   BF_SRC, n = BF_SRC:gsub(from:gsub('%p', '%%%0'), (MUT_TO[MUTATION]:gsub('%%', '%%%%')))
   assert(n == 1, 'mutation did not apply: ' .. MUTATION .. ' (' .. n .. ')')
end

local failures = 0
local function expect(c, what) if not c then failures = failures + 1; print('FAIL: ' .. what) end end

local PM = {}
local P3
PM.__index = { distance_to = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end }
PM.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3 = function(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
local Point3 = setmetatable({}, { __call = function(_, x, y, z) return P3(x, y, z) end })

local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end
local function lines_of(path) local t = {}; for l in (read(path) .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; return t end
local function load_file(path, chunkname) return assert(loadstring(table.concat(lines_of(path), '\n'), '@' .. chunkname))() end
-- only the given line spans of a file, at their own lines, under its game chunk name
local function at_lines(path, chunkname, header, spans)
   local lines = lines_of(path)
   local out = { header }
   local last = 0
   for _, s in ipairs(spans) do if s[2] > last then last = s[2] end end
   for i = 2, last do out[i] = '' end
   for _, s in ipairs(spans) do for i = s[1], s[2] do out[i] = lines[i] end end
   out[#out + 1] = 'return ' .. header:match('^local (%w+)')
   return assert(loadstring(table.concat(out, '\n'), '@' .. chunkname))()
end

local RUN_FILE = 'stonehearth/ai/actions/combat/run_to_location_ignoring_threats_action.lua'
local URI = 'stonehearth:actions:combat:run_to_location_ignoring_threats_action'
local W
local function world(opts)
   opts = opts or {}
   W = { log = {}, cfg = opts.cfg or {}, now = 1000, next_id = 0, tasks = {} }
   function W.entity()
      W.next_id = W.next_id + 1
      local e = { id = W.next_id, valid = true }
      function e:get_id() return self.id end
      function e:is_valid() return self.valid end
      return e
   end
   _G.class = class
   _G._radiant = { csg = { Point3 = Point3 }, om = { Entity = {} } }
   local logger = {}
   for _, n in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'set_entity' }) do logger[n] = function() return logger end end
   W.modules = {}
   _G.radiant = {
      class = class,
      log = { create_logger = function() return logger end, write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = function() end },
      util = { get_global_config = function(key, d)
                  local short = key:gsub('^mods%.stonehearth_expanded_bugfix%.', '')
                  local v = W.cfg[short]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end },
      events = { listen = function(o, ev, a, b)
                    if ev == 'radiant:required_loaded' then W.bf_required_loaded = function() b(a) end end
                    return { destroy = function() end } end,
                 listen_once = function() return { destroy = function() end } end, trigger_async = function() end, trigger = function() end },
      get_realtime = function() return W.now end,
      set_realtime_timer = function() return { destroy = function() end } end,
      set_realtime_interval = function() return { destroy = function() end } end,
      on_game_loop_once = function() end,
      gamestate = { set_timer = function() return { destroy = function() end } end, now = function() return 0 end },
      resources = { load_json = function() return nil end },
      entities = {},
      mods = { load_script = function(p) local v = W.scripts[p]; if v == nil then error('not stubbed ' .. p) end return v end,
               require = function(name) return W.modules[name] end },
   }
   local ARGS = setmetatable({}, { __index = function(_, k) return 'ARGS.' .. k end })
   _G.stonehearth = {
      ai = { create_activity = function(_, name, args) return { name = name, args = args or {} } end, ARGS = ARGS,
             PREV = setmetatable({}, { __index = function(_, k) return 'PREV.' .. k end }) },
      combat_server_commands = { _tasks_by_entity = W.tasks },
   }
   local Factory = assert(loadstring(read(K .. '/services/server/ai/compound_action_factory.lua'), '@stonehearth/services/server/ai/compound_action_factory.lua'))()
   stonehearth.ai.create_compound_action = function(_, cls) return Factory(cls) end
   W.RUN = load_file(K .. '/ai/actions/combat/run_to_location_ignoring_threats_action.lua', RUN_FILE)
   if opts.changed_run then W.RUN:execute('stonehearth:idle', {}) end      -- (another mod added a step)
   W.scripts = { [RUN_FILE] = W.RUN }
   if not opts.no_aic then
      W.AIC = at_lines(K .. '/components/ai/ai_component.lua', 'stonehearth/components/ai/ai_component.lua', 'local AIComponent = {}', { { 244, 253 } })
      W.AIC.__index = W.AIC
      function W.AIC:_add_action_internal(uri) self.actions[#self.actions + 1] = uri end
      function W.AIC:add_custom_action(ctor) self.custom[#self.custom + 1] = ctor end
      W.modules['stonehearth.components.ai.ai_component'] = W.AIC
   end
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   assert(loadstring(BF_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.bf_required_loaded()
   _G.aoc = nil
   W.OH = stonehearth_expanded_bugfix._order_hold
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function aic() local refs = {}; return setmetatable({ actions = {}, custom = {}, _log = radiant.log.create_logger(),
   _ref_counts = { add_ref = function(_, u) refs[u] = (refs[u] or 0) + 1; return refs[u] end } }, W.AIC) end
-- the engine's calls on one instance of the stand-still action
local function new_ai()
   local ai = { out = 0, executed = {} }
   function ai:set_think_output() self.out = self.out + 1 end
   function ai:execute(name, args) self.executed[#self.executed + 1] = { name = name, args = args }; W.now = W.now + 4 end
   function ai:abort(msg) self.aborted = msg; error({ abort = msg }) end
   return ai
end
local function hold_of(unit)
   local c = aic()
   c:add_action(URI)
   return c.custom[1]
end
local function order(unit, spot)                       -- a stock order record for the unit (as _issue_command_to_unit)
   W.tasks[unit:get_id()] = { data = { target = spot, command_type = 'stonehearth:move_unit_to_location' } }
   return { location = spot, reason = 'combat command' }
end
local function think(H, unit, args) local inst, ai = setmetatable({}, H), new_ai(); H.start_thinking(inst, ai, unit, args); return inst, ai end
local function run_to_end(H, inst, ai, unit, args)    -- start + run (to its abort) + stop, as the engine calls them
   H.start(inst, ai, unit, args)
   local ok, err = pcall(H.run, inst, ai, unit, args)
   H.stop(inst, ai, unit, args)
   return ok, err
end

-- A ------------------------------------------------------------------------------------------------------------------
world()
expect(has('order_hold: applied'), 'A: applied')
expect(has('order_hold: on (a unit given a move order stands still while its path is planned, at most 30 s)'), 'A: the on line')
expect(W.RUN.priority == 1 and W.RUN._base_action.priority == 1, 'A: the move action\'s priority raised to 1 (factory '
       .. tostring(W.RUN.priority) .. ', class ' .. tostring(W.RUN._base_action.priority) .. ')')
expect(#W.RUN._activity_sequence == 1 and W.RUN._activity_sequence[1].name == 'stonehearth:goto_location', 'A: the move action\'s step unchanged')

-- B ------------------------------------------------------------------------------------------------------------------
local x = aic()
x:add_action(URI); x:add_action(URI)
local H = x.custom[1]
expect(#x.custom == 1 and H == W.OH.action and x.actions[1] == URI, 'B: the stand-still action given once with the move action (' .. #x.custom .. ')')
expect(H and H.does == 'stonehearth:goto_location_ignoring_threats' and H.priority == 0 and H.args.reason == 'string', 'B: the action does the move order, priority 0')
local y = aic(); y:add_action('stonehearth:actions:combat:attack_after_cooldown')
expect(#y.custom == 0, 'B: other actions: as stock')

-- C ------------------------------------------------------------------------------------------------------------------
local u1 = W.entity()
local args1 = order(u1, P3(10, 0, 10))
local _, ai = think(H, u1, args1)
expect(ai.out == 1, 'C: ready at once for a combat order')
local _, ai2 = think(H, u1, { location = P3(10, 0, 10), reason = 'leave the build site' })
expect(ai2.out == 0, 'C: not for another reason')

-- D ------------------------------------------------------------------------------------------------------------------
local inst, aiD = think(H, u1, args1)
local ok, err = run_to_end(H, inst, aiD, u1, args1)
expect(not ok and type(err) == 'table' and aiD.aborted and aiD.aborted:find('not ready in 30 s', 1, true), 'D: the hold aborts at the limit (' .. tostring(aiD.aborted) .. ')')
local idles = 0
for _, e in ipairs(aiD.executed) do
   if e.name == 'stonehearth:idle' and e.args.hold_position == true and e.args.set_status_text == false then idles = idles + 1 end
end
expect(idles == #aiD.executed and idles >= 7 and idles <= 8, 'D: it idled in place until 30 s (' .. idles .. ' idles of ' .. #aiD.executed .. ')')
expect(W.OH.held == 1 and W.OH.expired == 1 and W.OH.ended == 0, 'D: counted as one hold at the limit')
local _, aiD2 = think(H, u1, args1)
expect(aiD2.out == 0, 'D: not ready again for that order')
local args2 = order(u1, P3(10, 0, 10))                    -- the player orders the same spot again: a new order record
local _, aiD3 = think(H, u1, args2)
expect(aiD3.out == 1, 'D: ready again for a new order')
local args3 = order(u1, P3(30, 0, 5))
local _, aiD4 = think(H, u1, args3)
expect(aiD4.out == 1, 'D: ready for a new spot')
expect(has('order_hold: 1 move orders held their unit while the path was planned: 0 ended by the order run (or another task), 1 hit the 30 s limit'), 'D: the report line')

-- E ------------------------------------------------------------------------------------------------------------------
local u2 = W.entity()
local argsE = order(u2, P3(-5, 0, 0))
local instE, aiE = think(H, u2, argsE)
H.start(instE, aiE, u2, argsE)
W.now = W.now + 2                                          -- the order run is ready after 2 s and replaces the hold
H.stop(instE, aiE, u2, argsE)
expect(W.OH.ended == 1 and W.OH.waits[2] == 1, 'E: replaced after 2 s: counted as ended (<5 s)')
W.now = W.now + 20                                         -- the order run aborts later (blocked); the order thinks again
local _, aiE2 = think(H, u2, argsE)
expect(aiE2.out == 1, 'E: the same order may hold again within its budget')
W.now = W.now + 10
local _, aiE3 = think(H, u2, argsE)
expect(aiE3.out == 0, 'E: not past the order\'s 30 s budget')

-- F ------------------------------------------------------------------------------------------------------------------
for _, case in ipairs({ { what = 'off', opts = { cfg = { order_hold = false } }, line = 'order_hold: NOT applied (off (mods.stonehearth_expanded_bugfix.order_hold = false; default true))' },
                        { what = 'changed move action', opts = { changed_run = true }, line = 'order_hold: NOT applied (the move order action is not the stock one' },
                        { what = 'no add_action hook', opts = { no_aic = true }, line = 'order_hold: NOT applied (AIComponent.add_action is not the stock one' } }) do
   world(case.opts)
   expect(has(case.line), 'F ' .. case.what .. ': the NOT applied line')
   expect(W.RUN.priority == 0 and W.RUN._base_action.priority == 0, 'F ' .. case.what .. ': priorities untouched')
   if W.AIC then
      local z = aic(); z:add_action(URI)
      expect(#z.custom == 0, 'F ' .. case.what .. ': no stand-still action given')
   end
end
world({ other_mod = true })
expect(has('order_hold: applied'), 'F the other mod: applied (the other mod has no fix of this bug)')

if failures == 0 then print('PASS order_hold_test' .. (MUTATION and (' (mutation ' .. MUTATION .. ' NOT caught)') or '')) else print(failures .. ' FAILED') end

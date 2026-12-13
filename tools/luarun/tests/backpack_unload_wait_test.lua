-- Offline test for stonehearth_expanded_ace backpack_unload_wait (PATCH 35, opt-in, gameplay; catalogue
-- C5). Builds the real ACE 0.9.6.21b ai/actions/fill_storage_from_backpack_action.lua with the real stock 1.1.0.949
-- services/server/ai/compound_action_factory.lua (the loop parameters are the table stock loop_action.lua reads at every
-- start_thinking, :153), then:
--  A. on by default (5,000 ms); at 0: the loop keeps ACE's 2000 ms
--  B. on (1): 5,000 ms; a number of seconds (15): 15,000 ms; the loop's name and steps unchanged, its break condition
--     answers as ACE's (wrapped to count, first-run line); restock errand failures counted and passed on, counter line
--  C. a loop that is not ACE's (other timeout or name, or ACE's file shifted): not applied, untouched
--  D. the loop ends at once when no item left in the backpack fits the storage (1.1 item 19: leftovers of the bugfix's
--     backpack_to_storage); not while one still fits; off: ACE's 2 s wait. Run through the real stock loop_action.lua,
--     placeholders.lua and pickup_item_type_from_backpack think (ACE's monkey patch changes only its run)
-- Usage: luarun.exe <lua dll> backpack_unload_wait_test.lua <ACE fill_storage_from_backpack_action.lua>
--        <stock compound_action_factory.lua> <stonehearth_expanded_ace_server.lua> <stock loop_action.lua>
--        <stock pickup_item_type_from_backpack_action.lua> <stock placeholders.lua> [mutation]
--   mutations (each must FAIL): nofit, nofilterarg, fitalways, v838_over (with the other mod, the other mod's fix makes our loop 30 s
--   again), v838_later (with the other mod, applied at once: another mod loaded first keeps its 30 s)
local ACE_PATH, CAF_PATH, MOD_PATH, LOOP_PATH, PICK_PATH, PH_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6], arg[7]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACE_SRC, CAF_SRC, MOD_SRC = read(ACE_PATH), read(CAF_PATH), read(MOD_PATH)
local MUT = {
   nofit = { '         return ace_condition(ai, entity, args) or none_fit(ai, args)\n', '         return ace_condition(ai, entity, args)\n' },
   nofilterarg = { '         if okp and ph ~= nil then params[FILTER] = ph end\n', '' },
   fitalways = { '            if not okf or fits then\n               return false\n            end\n         end\n         n.none_fit', '            if false then\n               return false\n            end\n         end\n         n.none_fit' },
   v838_over = { "args.name == 'empty backpack' and args.break_timeout == wait_ms then", 'false then' },
   v838_later = { "   if rawget(_G, OTHER_MOD) ~= nil and type(radiant.on_game_loop_once) == 'function' then\n      radiant.on_game_loop_once('stonehearth_expanded_ace backpack_unload_wait",
                  "   if false then\n      radiant.on_game_loop_once('stonehearth_expanded_ace backpack_unload_wait" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local i, j = MOD_SRC:find(m[1], 1, true)
   assert(i and not MOD_SRC:find(m[1], j + 1, true), 'mutation did not apply: ' .. MUTATION)
   MOD_SRC = MOD_SRC:sub(1, i - 1) .. m[2] .. MOD_SRC:sub(j + 1)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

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
LOOP_RUN.loop_src, LOOP_RUN.pick_src, LOOP_RUN.ph_src = read(LOOP_PATH), read(PICK_PATH), read(PH_PATH)

local W
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, config = opts.config or {}, loop = {} }
   _G.stonehearth_expanded_ace = nil
   _G.aoc = opts.other_mod
   _G.class = class
   _G._radiant = { om = { Entity = 'Entity' } }
   local placeholder = setmetatable({}, { __index = function(t, k) return t end })
   _G.stonehearth = { ai = { NIL = 'NIL', UP = placeholder, ARGS = placeholder, ENTITY = placeholder, CURRENT = placeholder,
                             create_activity = function(_, name, args) return { name = name, args = args } end } }
   if opts.real_placeholders then                                    -- (placeholders.lua: the game's Lua placeholders)
      local PH = assert(loadstring(LOOP_RUN.ph_src, '@stonehearth/services/server/ai/placeholders.lua'))()
      for k, v in pairs(PH) do if k ~= 'INVALID_PLACEHOLDER' then stonehearth.ai[k] = v end end
   end
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end },
      mods = { load_script = function(p)
         if p == 'stonehearth/ai/actions/fill_storage_from_backpack_action.lua' then return W.factory end
         error('unexpected load_script ' .. tostring(p))
      end, require = function(p)
         if p == 'stonehearth.services.server.inventory.restock_director' then return W.RD end
         if p == 'stonehearth.ai.actions.loop_action' then return opts.la end
         return nil
      end },
      get_realtime = function() return 0 end,
      on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn; return { destroy = function() end } end,
   }
   local CAF = assert(loadstring(CAF_SRC, '@stonehearth/services/server/ai/compound_action_factory.lua'))()
   stonehearth.ai.create_compound_action = function(_, cls) return CAF(cls) end
   W.factory = assert(loadstring(opts.ace_src or ACE_SRC, '@stonehearth_ace/ai/actions/fill_storage_from_backpack_action.lua'))()
   for _, a in ipairs(W.factory._activity_sequence) do
      if a.name == 'stonehearth:loop' then W.params = a.args.looper:get_args(); W.steps = #a.args.looper:get_activity_sequence() end
   end
   W.cond = W.params.break_condition
   W.marked = ''
   W.RD = { mark_errand_failed = function(self, id) W.marked = (W.marked == '' and '' or (W.marked .. ',')) .. tostring(id) end }
   if opts.before_load then opts.before_load() end
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- A
world()
expect(has('backpack_unload_wait: applied'), 'A: applied by default')
expect(W.params.break_timeout == 5000, 'A: default -> 5 s')
world({ config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 0 } })
expect(W.params.break_timeout == 2000 and W.params.name == 'empty backpack', 'A: 0 -> ACE\'s loop: 2000 ms')
expect(has('backpack_unload_wait: NOT applied (off'), 'A: 0 -> off')

-- B
world({ config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 1 } })
expect(has('backpack_unload_wait: applied'), 'B: applied')
expect(W.params.break_timeout == 5000, 'B: 5 s by default')
expect(W.params.name == 'empty backpack' and W.steps >= 3, 'B: the rest of the loop unchanged')
-- the break condition is ACE's, wrapped only to count and log once: same answers
local ai_full = { CURRENT = { storage = { items = { a = 1 } } } }
local ai_empty = { CURRENT = { storage = { items = {} } } }
expect(W.params.break_condition(ai_full) == W.cond(ai_full) and W.params.break_condition(ai_empty) == W.cond(ai_empty),
      'B: the break condition answers as ACE\'s')
expect(has('backpack_unload_wait: patched code is running'), 'B: first-run line')
-- restock errand failures are counted and passed on
local rd = setmetatable({}, { __index = W.RD })
rd:mark_errand_failed(7)
rd:mark_errand_failed(8)
expect(W.marked == '7,8' and stonehearth_expanded_ace._backpack_unload_wait.errand_failures == 2, 'B: failures passed on and counted')
expect(has('restock errands failed (timed out) meanwhile'), 'B: counter line')
world({ config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 15 } })
expect(W.params.break_timeout == 15000, 'B: 15 s')

-- C
world({ config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 1 }, ace_src = ACE_SRC:gsub('break_timeout = 2000', 'break_timeout = 3000') })
expect(has('backpack_unload_wait: NOT applied (the backpack unload loop is not the ACE 0.9.6.21b one'), 'C: changed timeout -> not applied')
expect(W.params.break_timeout == 3000, 'C: untouched')
world({ config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 1 }, ace_src = ACE_SRC:gsub("name = 'empty backpack'", "name = 'other'") })
expect(has('backpack_unload_wait: NOT applied'), 'C: other loop -> not applied')
world({ config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 1 }, ace_src = '\n' .. ACE_SRC })
expect(has('backpack_unload_wait: NOT applied (the backpack unload loop is not the ACE 0.9.6.21b one'), 'C: shifted source -> not applied')
expect(W.params.break_timeout == 2000 and W.params.break_condition == W.cond, 'C: shifted source: untouched')

-- D
do
   local WOOD = function(e) return e.material == 'wood' end
   world({ real_placeholders = true })
   local R = run_loop(W.factory, WOOD, { 'wood', 'stone', 'wood' })
   expect(R.done and R.kept == 2 and R.timer == nil and R.left == 1, 'D: a leftover that does not fit: the loop ends at once after both woods (done '
          .. tostring(R.done) .. ', kept ' .. tostring(R.kept) .. ')')
   expect(stonehearth_expanded_ace._backpack_unload_wait.none_fit == 1 and has('(1 loops ended at once: no item left in the backpack fits that storage)'),
          'D: counted, the minute line')
   R = run_loop(W.factory, WOOD, { 'wood', 'wood' })
   expect(R.done and R.kept == 2 and R.left == 0, 'D: an emptied backpack: ends at once as ACE')
   R = run_loop(W.factory, WOOD, { 'stone', 'wood', 'stone', 'wood', 'wood' })
   expect(R.done and R.kept == 3 and R.left == 2, 'D: leftovers among the items: every wood planned first')
   expect(has('backpack_unload_wait: on (each item of a backpack unload may take 5 s to plan, ACE: 2 s; the loop ends at once when no backpack item fits the storage; restock errand failures counted)'),
          'D: the on line')
   world({ real_placeholders = true, config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 0 } })
   R = run_loop(W.factory, WOOD, { 'wood', 'stone', 'wood' })
   expect(not R.done and R.timer and R.timer.ms == 2000, 'D: off: ACE waits out its 2 s for the leftover')
end

-- E: D.0 (the user 2026-12-11: our 5 s replaces the other mod's 30 s). With the other mod installed PATCH 35 goes in at the first game loop,
-- over the other mod's fix on LooperAction:get_break_timeout, for our loop only. The class is the real stock loop_action.lua; the
-- stand-in is our own one-line raise to 30 s for "empty backpack" loops, in a chunk named like the other mod's file.
do
   local LA, raised
   local function stock_la()
      radiant.class = class
      LA = assert(loadstring(LOOP_RUN.loop_src, '@stonehearth/ai/actions/loop_action.lua'))()
      raised = { n = 0 }
   end
   local function v838()
      LA.get_break_timeout = assert(loadstring('local inner, c = ...\nreturn function(self, ...) local t = inner(self, ...) if self._args.name == "empty backpack" and t < 30000 then c.n = c.n + 1 return 30000 end return t end',
                                               '@aoc/patches/v838_backpackloop.lua'))(LA.get_break_timeout, raised)
   end
   local function timeout(args) return LA.get_break_timeout(setmetatable({ _args = args }, LA)) end
   local function loops() for _, fn in ipairs(W.loop) do fn() end end
   local function cases(label)
      expect(W.params.break_timeout == 5000 and timeout(W.params) == 5000 and raised.n == 0,
             label .. ': our loop keeps our 5 s over the twin (' .. tostring(timeout(W.params)) .. ', the twin raised ' .. raised.n .. ')')
      expect(timeout({ name = 'empty backpack', break_timeout = 2000 }) == 30000 and timeout({ name = 'other', break_timeout = 1000 }) == 1000,
             label .. ': another "empty backpack" loop still goes to the twin, other loops unchanged')
   end
   -- E1 another mod loaded first
   stock_la()
   local opts = { other_mod = {}, before_load = v838 }
   opts.la = LA
   world(opts)
   local rd_mark = W.RD.mark_errand_failed
   expect(has('backpack_unload_wait: on (another mod is installed: ours goes in at the first game loop') and W.params.break_timeout == 2000,
          'E1: the other mod installed: nothing before the first game loop (' .. tostring(W.params.break_timeout) .. ')')
   loops()
   cases('E1 the other mod first')
   expect(has('; ours goes over another mod\'s fix (v838_backpackloop.lua), which would make it 30 s') and has('restock errand failures not counted (another mod)')
          and W.RD.mark_errand_failed == rd_mark, 'E1: the over line, no counting wrapper with the other mod')
   -- E2 ours first: the other mod installs the twin after our file, before the first game loop
   stock_la()
   opts = { other_mod = {} }
   opts.la = LA
   world(opts)
   v838()
   loops()
   cases('E2 ours first')
   -- E3 the other mod without the twin (its kill switch): applied, get_break_timeout left stock's
   stock_la()
   local stock_fn = LA.get_break_timeout
   opts = { other_mod = {} }
   opts.la = LA
   world(opts)
   loops()
   expect(W.params.break_timeout == 5000 and LA.get_break_timeout == stock_fn and not has('ours goes over another mod\'s fix (v838_backpackloop.lua)'),
          'E3: the twin off: applied, get_break_timeout untouched')
   -- E4 switch off with the other mod: the twin left alone
   stock_la()
   v838()
   local v838_fn = LA.get_break_timeout
   opts = { other_mod = {}, config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 0 } }
   opts.la = LA
   world(opts)
   loops()
   expect(W.params.break_timeout == 2000 and LA.get_break_timeout == v838_fn and has('backpack_unload_wait: NOT applied (off'),
          'E4: switch off with the other mod: the twin left alone')
   _G.aoc = nil
end

print('PASS' .. (MUTATION and (' [mutation ' .. MUTATION .. ']') or ''))

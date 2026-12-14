-- Offline test for stonehearth_expanded_bugfix ingredient_search_busy (GitHub issue #19, 1.1.1). Loads the real stock
-- 1.1.0.949 components/crafter/crafter_component.lua (its chunk name as in game, so the span check reads it) and
-- stonehearth_expanded_bugfix, then:
--  A. applied, with its "on" line
--  B. one timeout per AI state, patched vs stock: a crafter that runs a task (a restock errand; feeding a trough) keeps
--     looking (no abort event, counted, one log line naming what it runs); idle (stonehearth:idle, :idle:bored deeper
--     down, :idle:breathe), free time, the top frame alone, its own ingredient pickup (stonehearth:collect_ingredient),
--     no AI, an AI without a run stack and a run stack that raises: the abort event exactly as stock
--  C. the real timer: stock's _on_started_looking_for_ingredients starts its interval (a fake calendar), firings while
--     busy send nothing, the next firing with the crafter idle sends stock's abort; _clean_up_timer still ends it; the
--     cap: a third busy firing of one clock goes to stock (counted), a new clock skips again from 0
--  D. log lines: the first 5 skips and every 100th, one minute line a minute
--  E. off: not applied; another crafter component (ACE-style override of the function): stands down, untouched
-- Usage: luarun.exe <lua dll> ingredient_search_busy_test.lua <stock crafter_component.lua> <stonehearth_expanded_bugfix_server.lua>
local STOCK_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, MOD_SRC = read(STOCK_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W
local function class() local c = {}; c.__index = c; return c end
local NOOP = setmetatable({}, { __index = function() return function(self) return self end end })

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, events = {}, config = opts.config or {}, now = 1000, intervals = {} }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = nil
   _G.class = class
   _G._radiant = { math = { get_default_rng = function() return NOOP end } }
   _G.require = function(p)
      if p == 'services.server.town.orchestrators.craft_items_orchestrator' then return {} end
      if p == 'constants' then return { crafting = { ITEM_QUALITY_CHANCES = {}, SEARCH_FOR_INGREDIENTS_TIMEOUT = '45m+5m' } } end
      error('unexpected require ' .. tostring(p))
   end
   _G.stonehearth = { calendar = { set_interval = function(_, name, period, fn)
      local t = { name = name, period = period, fn = fn, live = true }
      t.destroy = function() t.live = false end
      W.intervals[#W.intervals + 1] = t
      return t
   end } }
   _G.radiant = {
      class = class,
      get_realtime = function() return W.now end,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = function() return NOOP end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function(obj, ev, args) W.events[#W.events + 1] = { obj = obj, ev = ev, ing = args and args.ingredient } end },
      mods = { load_script = function() error('unexpected load_script') end,
               require = function(p)
                  if p == 'stonehearth.components.crafter.crafter_component' then return W.CC end
                  return nil
               end },
   }
   W.CC = assert(loadstring(STOCK_SRC, '@stonehearth/components/crafter/crafter_component.lua'))()
   if opts.override then
      W.CC._abort_looking_for_ingredient = assert(loadstring('return function(self, ingredient) return "other" end',
            '@stonehearth_ace/monkey_patches/ace_crafter_component.lua'))()
   end
   W.orig = W.CC._abort_looking_for_ingredient
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- a run stack of activities, as _radiant.ai.ExecutionFrameStack answers (get_size, get(i):get_activity())
local function stack(list, raises)
   return { get_size = function() if raises then error('stack gone') end return #list end,
            get = function(_, i) return { get_activity = function() return list[i + 1] end } end }
end
local BUSY_RESTOCK = { 'stonehearth:top', 'task_group:3212', 'stonehearth:execute_restock_errand', 'stonehearth:pickup_item',
                       'stonehearth:goto_entity', 'stonehearth:follow_path' }
local BUSY_TROUGH = { 'stonehearth:top', 'stonehearth:work', 'task_group:3206', 'stonehearth_ace:feed_pasture_trough',
                      'stonehearth:goto_entity', 'stonehearth:follow_path' }
local IDLE = { 'stonehearth:top', 'stonehearth:idle', 'stonehearth:idle:bored', 'stonehearth:wander' }
local IDLE_DEEP = { 'stonehearth:top', 'stonehearth:idle', 'stonehearth:idle:bored', 'stonehearth:goto_location', 'stonehearth:follow_path' }
local BREATHE = { 'stonehearth:top', 'stonehearth:idle:breathe' }
local TOP_ONLY = { 'stonehearth:top' }
local FREE_TIME = { 'stonehearth:top', 'stonehearth:free_time', 'task_group:4134', 'stonehearth:admire_fire', 'stonehearth:admire_fire_adjacent' }
local COLLECTING = { 'stonehearth:top', 'stonehearth:work', 'task_group:3221', 'stonehearth:crafting', 'task_group:4624',
                     'stonehearth:collect_ingredient', 'stonehearth:pickup_ingredient', 'stonehearth:pickup_item_made_of' }

local function crafter(ai_state)
   local e = { _name = 'crafter' }
   local ai
   if ai_state == 'no_ai' then
      ai = nil
   elseif ai_state == 'no_stack' then
      ai = {}
   elseif ai_state == 'raises' then
      ai = { _run_stack = stack({}, true) }
   else
      ai = { _run_stack = stack(ai_state) }
   end
   function e:get_component(n) if n == 'stonehearth:ai' then return ai end end
   function e:is_valid() return true end
   return setmetatable({ _entity = e }, { __index = W.CC })
end
local function abort(fn, inst)
   W.events = {}
   local ok, err = pcall(fn, inst, { material = 'wood resource' })
   local names = {}
   for _, ev in ipairs(W.events) do names[#names + 1] = ev.ev end
   return ok, err, table.concat(names, '|')
end

-- A
world()
expect(has('ingredient_search_busy: applied'), 'A: applied')
expect(has('ingredient_search_busy: on ('), 'A: its "on" line')
expect(W.CC._abort_looking_for_ingredient ~= W.orig, 'A: the function is wrapped')

-- B
local ABORT = 'stonehearth:entity:abort_looking_for_ingredients'
for _, case in ipairs({ { 'restock errand', BUSY_RESTOCK, 'execute_restock_errand' }, { 'trough', BUSY_TROUGH, 'feed_pasture_trough' } }) do
   local inst = crafter(case[2])
   local ok1, _, s1 = abort(W.orig, inst)
   expect(ok1 and s1 == ABORT, 'B ' .. case[1] .. ': stock aborts (' .. s1 .. ')')
   local before = stonehearth_expanded_bugfix._ingredient_search_busy.skipped
   local ok2, err2, s2 = abort(W.CC._abort_looking_for_ingredient, inst)
   expect(ok2 and s2 == '', 'B ' .. case[1] .. ': patched keeps looking (' .. tostring(err2) .. ' ' .. s2 .. ')')
   expect(stonehearth_expanded_bugfix._ingredient_search_busy.skipped == before + 1, 'B ' .. case[1] .. ': counted')
   expect(has('runs ' .. 'task_group:3212') or has(case[3]), 'B ' .. case[1] .. ': the log names what it runs')
end
expect(has('still looks for wood resource'), 'B: the log names the ingredient')
for _, case in ipairs({ { 'idle', IDLE, 'passed' }, { 'idle deeper down', IDLE_DEEP, 'passed' }, { 'breathe', BREATHE, 'passed' },
                        { 'top frame alone', TOP_ONLY, 'passed' }, { 'picking up its ingredient', COLLECTING, 'passed' },
                        { 'free time', FREE_TIME, 'passed' }, { 'no AI', 'no_ai', 'unknown' }, { 'no run stack', 'no_stack', 'unknown' },
                        { 'run stack raises', 'raises', 'unknown' } }) do
   local inst = crafter(case[2])
   local ok1, _, s1 = abort(W.orig, inst)
   local n = stonehearth_expanded_bugfix._ingredient_search_busy
   local before = n[case[3]]
   local ok2, err2, s2 = abort(W.CC._abort_looking_for_ingredient, inst)
   expect(ok1 and ok2 and s1 == s2 and s2 == ABORT, 'B ' .. case[1] .. ': as stock (' .. tostring(err2) .. ' stock ' .. s1 .. ' ours ' .. s2 .. ')')
   expect(n[case[3]] == before + 1, 'B ' .. case[1] .. ': counted as ' .. case[3])
end
expect(W.events[1].ing and W.events[1].ing.material == 'wood resource', 'B: the ingredient goes along as stock')

-- C: the real timer of stock's _on_started_looking_for_ingredients
world()
local ai_list = BUSY_RESTOCK
local e = { _name = 'crafter' }
function e:get_component(n) if n == 'stonehearth:ai' then return { _run_stack = stack(ai_list) } end end
local inst = setmetatable({ _entity = e }, { __index = W.CC })
inst:_on_started_looking_for_ingredients({ ingredient = { material = 'stone resource' } })
inst:_on_started_looking_for_ingredients({ ingredient = { material = 'stone resource' } })   -- a second start of thinking
expect(#W.intervals == 1 and W.intervals[1].period == '45m+5m', 'C: one stock interval, kept over the second start')
local t = W.intervals[1]
W.events = {}
t.fn(); t.fn()
expect(#W.events == 0, 'C: two firings while it runs a restock errand: nothing sent')
ai_list = IDLE
t.fn()
expect(#W.events == 1 and W.events[1].ev == ABORT and W.events[1].ing.material == 'stone resource', 'C: idle at the next firing: stock\'s abort')
inst:_clean_up_timer()
expect(not t.live and inst._missing_ingredient_timer == nil, 'C: _clean_up_timer still ends it')
-- the cap: busy at three firings of one clock
ai_list = BUSY_TROUGH
inst:_on_started_looking_for_ingredients({ ingredient = { material = 'wood resource' } })
expect(#W.intervals == 2, 'C cap: a new clock')
t = W.intervals[2]
local n = stonehearth_expanded_bugfix._ingredient_search_busy
W.events = {}
t.fn(); t.fn()
expect(#W.events == 0 and n.capped == 0, 'C cap: two busy firings skipped')
t.fn()
expect(#W.events == 1 and W.events[1].ev == ABORT and W.events[1].ing.material == 'wood resource' and n.capped == 1,
      'C cap: the third busy firing of the same clock goes to stock (' .. #W.events .. ' events, capped ' .. n.capped .. ')')
expect(has('(1 of 2 in this search') and has('(2 of 2 in this search'), 'C cap: the log counts the skips of the search')
t.fn()
expect(#W.events == 2 and n.capped == 2, 'C cap: and every busy firing after it')
inst:_clean_up_timer()
inst:_on_started_looking_for_ingredients({ ingredient = { material = 'wood resource' } })
expect(#W.intervals == 3, 'C cap: the next search gets a new clock')
W.events = {}
W.intervals[3].fn()
expect(#W.events == 0 and n.capped == 2, 'C cap: a new clock skips again from 0')

-- D: log lines (a new clock each firing, as many searches)
world()
local busy = crafter(BUSY_RESTOCK)
for _ = 1, 120 do busy._missing_ingredient_timer = {}; abort(W.CC._abort_looking_for_ingredient, busy) end
expect(count('still looks for') == 6, 'D: 5 + the 100th skip logged, got ' .. count('still looks for'))
expect(count('ingredient_search_busy: 1 ingredient search timeouts skipped') == 1 and count('timeouts skipped') == 1, 'D: one minute line in the same minute')
W.now = W.now + 61
busy._missing_ingredient_timer = {}
abort(W.CC._abort_looking_for_ingredient, busy)
expect(count('ingredient_search_busy: 121 ingredient search timeouts skipped') == 1, 'D: the next minute line counts on')

-- F: the game's clock is a C++ (luabind) object, and luabind's == raises "No such operator defined" for a class without
-- one. In game (the reporter's save, 2026-12-14) a crafter's next search compared its new clock with the last one: a script
-- error at every busy firing, before the count and before stock. Two clock objects of one crafter, busy at each firing.
world()
local base = newproxy(true)
getmetatable(base).__eq = function() error('No such operator defined') end
local function cclock() return newproxy(base) end   -- (shares base's metatable, so Lua calls its __eq)
local b2 = crafter(BUSY_RESTOCK)
b2._missing_ingredient_timer = cclock()
local okf1, errf1, sf1 = abort(W.CC._abort_looking_for_ingredient, b2)
expect(okf1 and sf1 == '', 'F: the first clock, busy: skipped (' .. tostring(errf1) .. ')')
b2._missing_ingredient_timer = cclock()
local okf2, errf2, sf2 = abort(W.CC._abort_looking_for_ingredient, b2)
expect(okf2 and sf2 == '', 'F: a new clock object, busy: no error, skipped (' .. tostring(errf2) .. ')')
local okf3, errf3, sf3 = abort(W.CC._abort_looking_for_ingredient, b2)
local okf4, errf4, sf4 = abort(W.CC._abort_looking_for_ingredient, b2)
expect(okf3 and sf3 == '' and okf4 and sf4 == ABORT, 'F: the new clock gets its own 2 skips, then stock (' .. tostring(errf3) .. ' ' .. tostring(errf4) .. ' ' .. tostring(sf4) .. ')')

-- E
world({ config = { ['mods.stonehearth_expanded_bugfix.ingredient_search_busy'] = false } })
expect(W.CC._abort_looking_for_ingredient == W.orig and has('ingredient_search_busy: NOT applied (off'), 'E: off')
world({ override = true })
expect(W.CC._abort_looking_for_ingredient == W.orig and has('ingredient_search_busy: NOT applied (CrafterComponent._abort_looking_for_ingredient is not the stock one'),
      'E: another crafter component: stands down')

print('PASS')

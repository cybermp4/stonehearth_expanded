-- Offline test for stonehearth_expanded_bugfix feed_data_missing (error path only; catalogue G3).
-- Loads the real stock 1.1.0.949 ai/actions/pasture_animal/eat_feed_adjacent_action.lua and ACE 0.9.6.21b's stop wrapper
-- (monkey_patches/ace_eat_feed_adjacent_action.lua), then stonehearth_expanded_bugfix:
--  A. food with feed data (with and without effect_loops, stacks or not, ACE wrapper or not): run + stop make the same
--     calls in the same order as stock
--  B. food without feed data (the seed): stock raises indexing the nil data; patched aborts via ai:abort before
--     touching the food (no status text, no effect); stop then does nothing (stock's and ACE's); one log line per uri
--  C. off / moved: not applied (the other mod installed, its fix of this bug not in the slot: applied; other_best_of_test)
-- Usage: luarun.exe <lua dll> feed_data_missing_test.lua <stock eat_feed_adjacent_action.lua> <ACE ace_eat_feed_adjacent_action.lua>
--        <stonehearth_expanded_bugfix_server.lua>
local STOCK_PATH, ACE_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, ACE_SRC, MOD_SRC = read(STOCK_PATH), read(ACE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W
local function class() local c = {}; c.__index = c; return c end
local function rec(...) local t = {} for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end W.calls[#W.calls + 1] = table.concat(t, ' ') end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {}, config = opts.config or {}, data = {} }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod
   _G.class = class
   _G._radiant = { om = { Entity = 'Entity' } }
   _G.item_quality_lib = { apply_random_quality = function() rec('apply_quality') end, get_max_random_quality = function() return 3 end }
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end },
      entities = {
         get_entity_data = function(e, key) return W.data[e] and W.data[e][key] end,
         destroy_entity = function(e) rec('destroy', e._name) end,
         add_buff = function(e, b) rec('add_buff', b) end,
      },
      mods = { require = function(p)
         if p == 'stonehearth.ai.actions.pasture_animal.eat_feed_adjacent_action' then return W.EFA end
         return nil
      end, load_script = function() error('not stubbed') end },
   }
   W.EFA = assert(loadstring(opts.src or STOCK_SRC, '@stonehearth/ai/actions/pasture_animal/eat_feed_adjacent_action.lua'))()
   _G.require = function(p)
      if p == 'stonehearth.ai.actions.pasture_animal.eat_feed_adjacent_action' then return W.EFA end
      if p == 'stonehearth_ace.lib.item_quality.item_quality_lib' then return {} end   -- (ACE 0.9.6.22 requires it)
      error('unexpected require ' .. tostring(p))
   end
   if opts.ace then
      local Ace = assert(loadstring(ACE_SRC, '@stonehearth_ace/monkey_patches/ace_eat_feed_adjacent_action.lua'))()
      for k, v in pairs(Ace) do if type(v) == 'function' then W.EFA[k] = v end end
   end
   W.stock_run = W.EFA.run
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local function ai()
   return { set_status_text_key = function(_, k) rec('status', k) end,
            execute = function(_, n, a) rec('execute', n, a.effect, a.times) end,
            unprotect_argument = function(_, e) rec('unprotect', e._name) end,
            abort = function(_, why) rec('abort', why) end }
end
local function animal()
   local res = { modify_value = function(_, k, v) rec('modify', k, v) end }
   local e = { _name = 'sheep' }
   function e:add_component(n) if n == 'stonehearth:expendable_resources' then return res end end
   function e:get_component(n) if n == 'stonehearth:equipment' then return nil end end
   function e:get_player_id() return 'player_1' end
   return e
end
local function food(name, data, stacks)
   local f = { _name = name }
   function f:get_uri() return 'test:' .. name end
   function f:get_component(n)
      if n == 'stonehearth:stacks' and stacks then
         return { consume_stack = function() stacks = stacks - 1; rec('consume') end, get_stacks = function() return stacks end }
      end
   end
   W.data[f] = data and { ['stonehearth:animal_feed'] = data } or nil
   return f
end
local function eat(run, f)
   W.calls = {}
   local inst = setmetatable({}, W.EFA)
   local a, e, args = ai(), animal(), { food = f }
   local ok, err = pcall(run, inst, a, e, args)
   inst.stop(inst, a, e, args)
   return ok, err, table.concat(W.calls, '|')
end

-- A
for _, with_ace in ipairs({ false, true }) do
   world({ ace = with_ace })
   expect(has('feed_data_missing: applied'), 'A: applied')
   local cases = {
      { 'grass', { calorie_gain = 10, effect_loops = 2 }, nil },
      { 'hay', { calorie_gain = 5 }, 3 },
      { 'bale', { calorie_gain = 7, effect_loops = 1, applied_buffs = { 'b1' } }, 1 },
   }
   for _, c in ipairs(cases) do
      world({ ace = with_ace })
      local ok1, e1, c1 = eat(W.stock_run, food(c[1], c[2], c[3]))
      world({ ace = with_ace })
      local ok2, e2, c2 = eat(W.EFA.run, food(c[1], c[2], c[3]))
      expect(ok1 and ok2, 'A: no errors: ' .. tostring(e1) .. ' / ' .. tostring(e2))
      expect(c1 == c2, 'A: ' .. c[1] .. (with_ace and ' (ACE)' or '') .. ': same calls\n stock: ' .. c1 .. '\n ours:  ' .. c2)
   end
end

-- B
for _, with_ace in ipairs({ false, true }) do
   world({ ace = with_ace })
   local ok1, e1 = eat(W.stock_run, food('seed', nil))
   expect(not ok1 and tostring(e1):find('_animal_feed_data', 1, true), 'B: stock raises: ' .. tostring(e1))
   local ok2, e2, c2 = eat(W.EFA.run, food('seed', nil))
   expect(ok2, 'B: patched does not raise: ' .. tostring(e2))
   expect(c2 == 'abort stonehearth_expanded_bugfix: food has no stonehearth:animal_feed data', 'B: only the abort, food untouched: ' .. c2)
   eat(W.EFA.run, food('seed', nil))
   expect(count('feed_data_missing: ') == 2, 'B: one line per uri (applied + one)')     -- 'applied' line + one food line
   -- a reused instance that still holds feed data from an earlier run (whose stop raised before clearing it): the seed
   -- must not be eaten by stop, as in stock (run's :14 assigns nil before raising)
   for _, run in ipairs({ W.stock_run, W.EFA.run }) do
      W.calls = {}
      local inst = setmetatable({ _animal_feed_data = { calorie_gain = 5, effect_loops = 1 } }, W.EFA)
      local a, e, args = ai(), animal(), { food = food('seed', nil) }
      pcall(run, inst, a, e, args)
      inst.stop(inst, a, e, args)
      local c = table.concat(W.calls, '|')
      expect(not c:find('destroy', 1, true) and not c:find('modify', 1, true) and inst._animal_feed_data == nil,
            'B: reused instance: the seed is not eaten (' .. (run == W.stock_run and 'stock' or 'patched') .. '): ' .. c)
   end
end

-- C
world({ config = { ['mods.stonehearth_expanded_bugfix.feed_data_missing'] = false } })
expect(W.EFA.run == W.stock_run and has('feed_data_missing: NOT applied (off'), 'C: off')
world({ other_mod = {} })
expect(W.EFA.run ~= W.stock_run and has('feed_data_missing: applied'), 'C: the other mod installed, its fix not in the slot: ours applies (other_best_of_test)')
world({ src = '\n' .. STOCK_SRC })
expect(W.EFA.run == W.stock_run and has('feed_data_missing: NOT applied (EatFeedAdjacent is not the stock one'), 'C: moved')

print('PASS')

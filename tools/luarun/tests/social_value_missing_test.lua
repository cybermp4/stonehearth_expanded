-- Offline test for stonehearth_expanded_bugfix social_value_missing (error path only; catalogue E16).
-- Loads the real stock 1.1.0.949 ai/actions/conversation/conversation_initiate_action.lua (start_thinking, stop_thinking,
-- _on_social_attr_changed run as they are) with fake entities, components and ai, then:
--  A. 1,500 random entities with the value (social or animal_social, in a conversation or not, a target or not, values
--     around the threshold and 0): start_thinking, 6 value changes, the retry timer firing, stop_thinking: the same ai
--     calls in the same order as stock, the same timers made and destroyed
--  B. a social creature without the resource (no expendable_resources component, or no social_satisfaction in it): stock
--     raises at the first think; patched: debug progress "dead", no think output, nothing else; one that had its think
--     output set and then lost the value gets it cleared; one log line the first time, not the second
--  C. an entity with no social component: the same as stock (stock's own "dead" answer)
--  D. off / the other mod / moved: not applied
-- Usage: luarun.exe <lua dll> social_value_missing_test.lua <stock conversation_initiate_action.lua> <stonehearth_expanded_bugfix_server.lua>
local STOCK_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, MOD_SRC = read(STOCK_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local FILE = 'stonehearth/ai/actions/conversation/conversation_initiate_action.lua'

local W
local function class() local c = {}; c.__index = c; return c end
local function rec(...) local t = {} for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end W.calls[#W.calls + 1] = table.concat(t, ' ') end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {}, config = opts.config or {}, listeners = {}, timers = {}, loop = {} }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod
   _G.class = class
   _G._radiant = { om = { Entity = 'Entity' } }
   _G.stonehearth = {
      constants = { conversation = { MAX_LONELINESS_TALK_RETRY_INTERVAL = '1h' } },
      calendar = { set_interval = function(_, name, d, fn)
         local t = { fn = fn, alive = true }
         function t:destroy() rec('timer_destroy'); self.alive = false end
         W.timers[#W.timers + 1] = t
         rec('timer', name, d)
         return t
      end },
   }
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b)
         if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end }; return { destroy = function() end } end
         local l = { fn = a, alive = true }
         function l:destroy() rec('listener_destroy'); self.alive = false end
         W.listeners[#W.listeners + 1] = l
         rec('listen', ev)
         return l
      end },
      on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn; return { destroy = function() end } end,
      mods = { load_script = function(p) assert(p == FILE, 'unexpected load_script ' .. tostring(p)); return W.IC end, require = function() return nil end },
   }
   W.IC = assert(loadstring(opts.src or STOCK_SRC, '@' .. FILE))()
   W.stock_changed = W.IC._on_social_attr_changed
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- an entity: kind = 'social' | 'animal' | 'none'; res = 'value' | 'no_value' | 'no_component'
local function entity(spec)
   local e = { _name = 'critter', spec = spec, comps = {} }
   local social = { get_talk_threshold = function() return spec.threshold end,
                    get_citizen_to_talk_to = function() return spec.target end }
   if spec.kind == 'social' then e.comps['stonehearth:social'] = social elseif spec.kind == 'animal' then e.comps['stonehearth:animal_social'] = social end
   if spec.conversation ~= nil then e.comps['stonehearth:conversation'] = { is_in_conversation = function() return spec.conversation end } end
   if spec.res ~= 'no_component' then
      e.comps['stonehearth:expendable_resources'] = {
         get_value = function(_, k) assert(k == 'social_satisfaction'); if spec.res == 'value' then return spec.value end return nil end,
         get_min_value = function() return 0 end }
   end
   function e:get_component(n) return self.comps[n] end
   setmetatable(e, { __tostring = function() return 'critter' end })
   return e
end
local function ai()
   return { set_debug_progress = function(_, s) rec('progress', s) end, set_think_output = function() rec('think_output') end,
            clear_think_output = function() rec('clear_think_output') end, set_utility = function(_, u) rec('utility', string.format('%.4f', u)) end }
end
-- one life of an action instance: start_thinking, value changes (through the listener), the retry timer, stop_thinking
local function life(spec, changes)
   W.calls, W.listeners, W.timers = {}, {}, {}
   local inst = setmetatable({}, W.IC)
   local e, a = entity(spec), ai()
   local ok, err = pcall(function()
      W.IC.start_thinking(inst, a, e, {})
      for _, c in ipairs(changes) do
         if c.value ~= nil then spec.value = c.value end
         if c.res then spec.res = c.res end
         if c.target ~= nil then spec.target = c.target or nil end
         if c.timer then
            for _, t in ipairs(W.timers) do if t.alive then t.fn() end end
         else
            for _, l in ipairs(W.listeners) do if l.alive then l.fn() end end
         end
      end
      W.IC.stop_thinking(inst, a, e, {})
   end)
   return ok, (not ok) and tostring(err) or '', table.concat(W.calls, '|')
end

-- A / C
world()
expect(has('social_value_missing: applied'), 'A: applied')
expect(W.IC._on_social_attr_changed ~= W.stock_changed, 'A: replaced')
local seed = 2718
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
local zero_timers = 0
for i = 1, 1500 do
   local kinds = { 'social', 'animal', 'none' }
   local function mkspec()
      return { kind = kinds[rnd(3)], res = 'value', value = (rnd(4) == 1) and 0 or rnd(100), threshold = 40,
               conversation = ({ true, false, nil })[rnd(3)], target = (rnd(3) > 1) and { _name = 'friend' } or nil }
   end
   local s1 = mkspec()
   local changes = {}
   for j = 1, 6 do
      changes[j] = { value = (rnd(4) == 1) and 0 or rnd(100), timer = rnd(5) == 1 }
      if rnd(4) == 1 then changes[j].target = false end   -- the friend went away (nil: unchanged)
   end
   local function copy(t) local c = {} for k, v in pairs(t) do c[k] = v end return c end
   local function copies(cs) local o = {} for k, v in ipairs(cs) do o[k] = copy(v) end return o end
   local s2 = copy(s1)
   local inst_stock = W.IC._on_social_attr_changed
   W.IC._on_social_attr_changed = W.stock_changed
   local ok1, e1, c1 = life(s1, copies(changes))
   W.IC._on_social_attr_changed = inst_stock
   local ok2, e2, c2 = life(s2, copies(changes))
   expect(ok1 and ok2 and c1 == c2, string.format('A/C: case %d (%s): same as stock\n stock: %s %s\n ours:  %s %s', i, s1.kind, tostring(ok1), c1, tostring(ok2), c2))
   if c1:find('timer zero satisfaction', 1, true) then zero_timers = zero_timers + 1 end
end
expect(zero_timers > 20, 'A: the zero-satisfaction timer path was covered (' .. zero_timers .. ')')
expect(not has('social_value_missing: critter'), 'A: no log line while every value is there')

-- B
for _, res in ipairs({ 'no_component', 'no_value' }) do
   for _, kind in ipairs({ 'social', 'animal' }) do
      world()
      local spec = { kind = kind, res = res, threshold = 40, conversation = false, target = { _name = 'friend' } }
      W.IC._on_social_attr_changed, W.patched = W.stock_changed, W.IC._on_social_attr_changed
      local ok1, e1 = life({ kind = kind, res = res, threshold = 40, conversation = false, target = { _name = 'friend' } }, {})
      expect(not ok1 and (e1:find('compare', 1, true) or e1:find('index', 1, true)), 'B: stock raises (' .. res .. ', ' .. kind .. '): ' .. e1)
      W.IC._on_social_attr_changed = W.patched
      local ok2, e2, c2 = life(spec, { {}, {} })
      expect(ok2 and c2 == 'listen stonehearth:expendable_resource_changed:social_satisfaction|progress dead: no social_satisfaction resource.|'
            .. 'progress dead: no social_satisfaction resource.|progress dead: no social_satisfaction resource.|listener_destroy',
            'B: patched (' .. res .. ', ' .. kind .. '): ' .. tostring(e2) .. ' ' .. c2)
      expect(count('lacks the social_satisfaction resource, so it does not start talks') == 1, 'B: one log line for three checks')
   end
end
-- the value goes away after the think output was set: cleared
world()
local spec = { kind = 'social', res = 'value', value = 10, threshold = 40, conversation = false, target = { _name = 'friend' } }
local ok, e, c = life(spec, { { res = 'no_value' } })
expect(ok and c == 'listen stonehearth:expendable_resource_changed:social_satisfaction|progress satisfaction = 10; threshold = 40|think_output|utility 0.7500|'
      .. 'progress dead: no social_satisfaction resource.|clear_think_output|listener_destroy', 'B: set, then the value went: cleared: ' .. tostring(e) .. ' ' .. c)
expect(stonehearth_expanded_bugfix._social_value_missing == 1, 'B: counted')

-- D
world({ config = { ['mods.stonehearth_expanded_bugfix.social_value_missing'] = false } })
expect(W.IC._on_social_attr_changed == W.stock_changed and has('social_value_missing: NOT applied (off'), 'D: off')
world({ other_mod = {} })
expect(W.IC._on_social_attr_changed == W.stock_changed and has('social_value_missing: another mod is installed: decided at the first game loop')
       and not has('social_value_missing: applied') and #W.loop >= 1, 'D: the other mod: nothing at apply (the other mod\'s fix finds stock\'s at its install)')
world({ src = '\n' .. STOCK_SRC })
expect(W.IC._on_social_attr_changed == W.stock_changed and has('social_value_missing: NOT applied (InitiateConversation is not the stock one'), 'D: moved')

-- E. with the other mod (D.0, 2026-12-11): at the first game loop ours goes over the other mod's fix (the twin) and the twin (another bug).
-- The other mod's functions are stand-ins of our own (one-line wrappers counting their calls, in chunks named like the other mod's patch
-- files; nothing of the other mod's code).
local function twin_like(file, inner, key)
   return assert(loadstring('local inner, W, key = ...; return function(...) W.other_mod[key] = (W.other_mod[key] or 0) + 1; return inner(...) end',
                            '@aoc/patches/' .. file))(inner, W, key)
end
local function other_world(setup)
   world({ other_mod = {} })
   W.other_mod = {}
   setup(W.stock_changed)                                            -- The other mod installs after our apply
   for _, fn in ipairs(W.loop) do fn() end
end
local VALUE = { kind = 'social', res = 'value', value = 10, threshold = 40, conversation = false, target = { _name = 'friend' } }
local function copy(t) local c = {} for k, v in pairs(t) do c[k] = v end return c end
world()
W.IC._on_social_attr_changed = W.stock_changed
local _, _, stock_value = life(copy(VALUE), { { value = 0 }, {} })
other_world(function(stock)
   W.IC._on_social_attr_changed = twin_like('v971_lonelyretry.lua', stock, 'v971')
   W.IC._on_social_attr_changed = twin_like('v1120_dashguards.lua', W.IC._on_social_attr_changed, 'v1123')
end)
expect(has('social_value_missing: ours goes over the other mod\'s _on_social_attr_changed (v1120_dashguards.lua)')
       and has('social_value_missing: applied at the first game loop'), 'E1: ours goes over the twin over the twin')
local ok1, e1, c1 = life({ kind = 'social', res = 'no_value', threshold = 40, conversation = false, target = { _name = 'friend' } }, { {} })
expect(ok1 and c1 == 'listen stonehearth:expendable_resource_changed:social_satisfaction|progress dead: no social_satisfaction resource.|'
       .. 'progress dead: no social_satisfaction resource.|listener_destroy' and (W.other_mod.v1123 or 0) == 0 and (W.other_mod.v971 or 0) == 0,
       'E1: a creature without the resource: ours answers, the other mod\'s wrappers not reached: ' .. tostring(e1) .. ' ' .. c1)
local ok2, e2, c2 = life(copy(VALUE), { { value = 0 }, {} })
expect(ok2 and c2 == stock_value and W.other_mod.v1123 == 3 and W.other_mod.v971 == 3,
       'E1: a creature with the value passes on through the twins to stock\'s: ' .. tostring(e2) .. '\n stock: ' .. stock_value .. '\n ours:  ' .. c2
       .. ' (' .. tostring(W.other_mod.v1123) .. '/' .. tostring(W.other_mod.v971) .. ')')
other_world(function() end)
expect(has('social_value_missing: applied at the first game loop') and not has('ours goes over the other mod'), 'E2: the other mod\'s off: ours over stock\'s')
other_world(function(stock) W.IC._on_social_attr_changed = twin_like('v971_lonelyretry.lua', stock, 'v971') end)
expect(has('social_value_missing: ours goes over the other mod\'s _on_social_attr_changed (v971_lonelyretry.lua)'), 'E3: the twin off: ours over the twin')
other_world(function(stock) W.IC._on_social_attr_changed = twin_like('../../other_mod/x.lua', stock, 'other') end)
expect(has('social_value_missing: NOT applied at the first game loop (_on_social_attr_changed / start_thinking held by'), 'E4: another mod: ours stays out')
world({ other_mod = {}, config = { ['mods.stonehearth_expanded_bugfix.social_value_missing'] = false } })
expect(has('social_value_missing: NOT applied (off') and not has('social_value_missing: another mod is installed'), 'E5: off with the other mod: nothing deferred')

print('PASS')

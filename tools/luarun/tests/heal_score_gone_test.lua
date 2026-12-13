-- Offline test for stonehearth_expanded_bugfix heal_score_gone (error path only; catalogue E16).
-- Loads the real stock 1.1.0.949 stonehearth/ai/observers/find_healable_target_observer.lua (its _update_target_score,
-- _calculate_target_cost_benefit and _update_highest_scored_target run as they are) and stonehearth_expanded_bugfix, then:
--  A. applied; 3,000 random steps (set / remove table values, sight in / out, suspended, no mob, leash on / off,
--     invalid targets, re-scores): wherever stock's _update_target_score works, patched leaves the very same state
--     (scored table, highest target, highest score)
--  B. a value removed before its async 'modify' arrives, patient in sight: stock raises "arithmetic on nil"; patched
--     scores it 0, one log line for the first time, not one per call
--  C. off by setting, the other mod installed, moved stock function: not applied
--  D. (with an ACE mixin file that has its own _calculate_target_cost_benefit, ACE 0.9.6.22) the same A and B with ACE's
--     function mixed in, as ACE does: ACE still raises on a missing value, the guard applies, and wherever ACE's works the
--     state is the same. ACE 0.9.6.21b's mixin has no such function: D is skipped (stock's function runs there).
-- Usage: luarun.exe <lua dll> heal_score_gone_test.lua <stock find_healable_target_observer.lua> <stonehearth_expanded_bugfix_server.lua>
--        [<ACE ace_find_healable_target_observer.lua>]
local STOCK_PATH, MOD_PATH, ACE_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, MOD_SRC = read(STOCK_PATH), read(MOD_PATH)
local ACE_SRC = ACE_PATH and read(ACE_PATH)
local ACE_HAS_SCORE = ACE_SRC ~= nil and ACE_SRC:find('function AceFindHealableTargetObserver:_calculate_target_cost_benefit', 1, true) ~= nil
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local STOCK_NAME = '@stonehearth/ai/observers/find_healable_target_observer.lua'

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end

local PM = {}
PM.__index = PM
local function P(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
function PM:distance_to(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, config = opts.config or {} }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod
   _G.class = class
   _G._radiant = { csg = { Point3 = function(p) return P(p.x, p.y, p.z) end } }
   _G.require = function(p)
      if p == 'constants' or p == 'stonehearth.constants' then return { combat = { NOT_WITHIN_LEASH_PENALTY_MULTIPLIER = 0.5 } } end
      if p == 'stonehearth.ai.observers.find_healable_target_observer' then return W.FHT end
      error('unexpected require ' .. tostring(p))
   end
   _G.radiant = {
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end },
      entities = { is_entity_suspended = function(e) return e._suspended end,
                   get_world_location = function(e) return e._loc end },
      mods = { require = function(p)
         if p == 'stonehearth.ai.observers.find_healable_target_observer' then return W.FHT end
         return nil
      end, load_script = function() error('not stubbed') end },
   }
   W.FHT = assert(loadstring(opts.src or STOCK_SRC, STOCK_NAME))()
   if opts.ace then   -- ACE's mixin: its _calculate_target_cost_benefit replaces stock's (ACE 0.9.6.22)
      local A = assert(loadstring(opts.ace_src or ACE_SRC, '@stonehearth_ace/monkey_patches/ace_find_healable_target_observer.lua'))()
      W.FHT._calculate_target_cost_benefit = A._calculate_target_cost_benefit
   end
   W.stock_uts = W.FHT._update_target_score
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- a healer observer instance with fake parts; `env` holds the shared world state
local function observer(env)
   local o = setmetatable({ _entity = { _loc = P(0, 0, 0) }, _scored_targets = {}, _highest_score = 0, _highest_scored_target = nil }, W.FHT)
   o._target_table = { get_value = function(_, t) return env.values[t] end }
   o._sight_sensor = { contains_contents = function(_, id) return env.seen[id] == true end }
   o._combat_state = { get_primary_target = function() return env.primary end,
                       get_leash_data = function() return env.leash end }
   return o
end
local function target(id)
   local t = { _id = id, _valid = true, _loc = P(id, 0, id % 3) }
   function t:get_id() return self._id end
   function t:is_valid() return self._valid end
   function t:get_component(n) if n == 'mob' and not self._nomob then return { get_world_grid_location = function() return t._loc end } end end
   return t
end
local function state(o)
   local ids = {}
   for id in pairs(o._scored_targets) do ids[#ids + 1] = id end
   table.sort(ids)
   local parts = {}
   for _, id in ipairs(ids) do parts[#parts + 1] = id .. '=' .. string.format('%.6f', o._scored_targets[id].score) end
   return table.concat(parts, ',') .. '|' .. tostring(o._highest_scored_target and o._highest_scored_target._id) .. '|' .. string.format('%.6f', o._highest_score)
end

-- A and B, with stock's scoring function or (D) ACE 0.9.6.22's
local function cases_ab(tag, wopts)
   world(wopts)
   expect(has('heal_score_gone: applied'), tag .. 'A: applied')
   expect(W.FHT._update_target_score ~= W.stock_uts, tag .. 'A: patched')
   local seed = 2024
   local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
   local env = { values = {}, seen = {}, primary = nil, leash = nil }
   local targets = {}
   for i = 1, 6 do targets[i] = target(i) end
   local stock_o, patched_o = observer(env), observer(env)
   local compared, raised = 0, 0
   for step = 1, 3000 do
      local t = targets[rnd(6)]
      local r = rnd(10)
      if r <= 3 then env.values[t] = rnd(100)
      elseif r == 4 then env.values[t] = nil
      elseif r == 5 then env.seen[t._id] = not env.seen[t._id]
      elseif r == 6 then t._suspended = rnd(4) == 1
      elseif r == 7 then env.leash = rnd(2) == 1 and { center = P(0, 0, 0), cube = { get_closest_point = function(_, p) return P(0, p.y, 0) end } } or nil
      elseif r == 8 then env.primary = rnd(3) == 1 and t or nil
      elseif r == 9 then t._nomob = rnd(5) == 1
      end
      if rnd(40) == 1 then t._valid = not t._valid end
      -- re-score t on both
      local ok1 = pcall(W.stock_uts, stock_o, t._id, t)
      local before = state(patched_o)
      local ok2, e2 = pcall(W.FHT._update_target_score, patched_o, t._id, t)
      expect(ok2, tag .. 'A: patched never raises: ' .. tostring(e2))
      if ok1 then
         compared = compared + 1
         expect(state(stock_o) == state(patched_o), tag .. 'A: step ' .. step .. ': same state\n stock: ' .. state(stock_o) .. '\n ours:  ' .. state(patched_o))
      else
         raised = raised + 1
         -- stock raised: the patched one scored 0; resync the stock copy from the patched state for the next steps
         stock_o._scored_targets = {}
         for id, e in pairs(patched_o._scored_targets) do stock_o._scored_targets[id] = { target = e.target, score = e.score } end
         stock_o._highest_scored_target, stock_o._highest_score = patched_o._highest_scored_target, patched_o._highest_score
         expect(patched_o._scored_targets[t._id].score == 0, tag .. 'A: the gone value scored 0')
      end
   end
   expect(compared > 2000 and raised > 10, tag .. string.format('A: both cases covered (%d compared, %d stock errors)', compared, raised))

   -- B: the race itself
   world(wopts)
   local env2 = { values = {}, seen = { [1] = true } }
   local pat = target(1)
   local o = observer(env2)
   local ok, err = pcall(W.stock_uts, o, 1, pat)
   expect(not ok and tostring(err):find('arithmetic', 1, true), tag .. 'B: stock raises: ' .. tostring(err))
   o = observer(env2)
   W.FHT._update_target_score(o, 1, pat)
   W.FHT._update_target_score(o, 1, pat)
   expect(o._scored_targets[1].score == 0, tag .. 'B: scored 0')
   expect(count('heal_score_gone: a healer re-scored a patient no longer in its list') == 1, tag .. 'B: one log line')

   return compared, raised
end
local compared, raised = cases_ab('')
local ace_part = ''
if ACE_HAS_SCORE then
   local c2, r2 = cases_ab('D (ACE 0.9.6.22): ', { ace = true })
   expect(has('heal_score_gone: applied'), "D: applied with ACE's scoring function")
   ace_part = string.format("; with ACE 0.9.6.22's scoring function: %d compared, %d where ACE raised", c2, r2)
   world({ ace = true, ace_src = '\n' .. ACE_SRC })
   expect(W.FHT._update_target_score == W.stock_uts and has('heal_score_gone: NOT applied (FindHealableTargetObserver is not the stock one'), 'D: a moved ACE function -> not applied')
end

-- C
world({ config = { ['mods.stonehearth_expanded_bugfix.heal_score_gone'] = false } })
expect(W.FHT._update_target_score == W.stock_uts and has('heal_score_gone: NOT applied (off'), 'C: off')
world({ other_mod = {} })   -- since best-of-2 ours runs with the other mod too (the other mod's scorer in the slot: other_best_of2_bf_test)
expect(W.FHT._update_target_score ~= W.stock_uts and has('heal_score_gone: applied') and not has('heal_score_gone: NOT applied'), 'C: the other mod -> ours runs')
world({ src = '\n' .. STOCK_SRC })
expect(W.FHT._update_target_score == W.stock_uts and has('heal_score_gone: NOT applied (FindHealableTargetObserver is not the stock one'), 'C: moved')

print(string.format('PASS (%d steps compared, %d where stock raised%s)', compared, raised, ace_part))

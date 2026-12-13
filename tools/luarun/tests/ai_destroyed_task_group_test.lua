-- Offline test for stonehearth_expanded_bugfix ai_destroyed_task_group (default on; written from the stock files only). Loads the REAL
-- stock ai_component.lua, ai_injector.lua and reference_counter.lua (stonehearth.smod 1.1.0.949), once as stock and once
-- patched by stonehearth_expanded_bugfix_server.lua. Fake engine pieces: AI thread / action index objects, task groups (instantiate,
-- add_worker, destroy recorded), the observers component and remove_component (recorded).
--  A. 2,000 random add / remove sequences on a live AI component (two injectors with overlapping task groups, plus direct
--     add / remove calls): stock and patched make the same task group calls in the same order and give the same counts
--  B. the rs4x3_200 order: AI injected, the AI component destroyed, then the injector destroyed (a buff removed by the
--     buffs component's destroy): stock throws "attempt to index field '_ref_counts' (a nil value)" and never reaches
--     the injector's observers / components; patched returns, removes them as a normal destroy does, makes no task
--     group call, one log line for the 1st and every 100th
--  C. switched off (= false) / moved stock function: not applied, stock untouched (the other mod installed: applied, the other mod has no fix of this bug; best-of)
-- Usage: luarun.exe <lua dll> ai_destroyed_task_group_test.lua <stock ai_component.lua> <stock ai_injector.lua>
--        <stock reference_counter.lua> <stonehearth_expanded_bugfix_server.lua>
local AIC_PATH, INJ_PATH, RC_PATH, MOD_PATH = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local AIC_SRC, INJ_SRC, RC_SRC, MOD_SRC = read(AIC_PATH), read(INJ_PATH), read(RC_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, trace = {} }
local function t(s) W.trace[#W.trace + 1] = s end
local function new_class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...)
      local o = setmetatable({}, cls)
      if cls.__init then cls.__init(o, ...) end
      return o
   end })
end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'write' }) do nolog[k] = function() return nolog end end
nolog.set_entity = function() return nolog end
nolog.set_prefix = function() return nolog end
_G.class = new_class
_G.radiant = {
   class = new_class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_config = function(_, d) return d end,
            get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_bugfix.ai_destroyed_task_group' and W.switch ~= nil then return W.switch end return d end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end
                 return { destroy = function() end } end },
   resources = { load_json = function() return {} end },
}
local function engine_obj() return setmetatable({}, { __index = function() return function() end end }) end
_G._radiant = { ai = { LuaThread = function() return engine_obj() end, ActionIndex = function() return engine_obj() end,
                       ExecutionFrameStack = function() return engine_obj() end, ExecutionFrame = {} } }
local tg_ids = 0
_G.stonehearth = { tasks = { instantiate_task_group = function(_, uri)
   tg_ids = tg_ids + 1
   local id = tg_ids
   t('instantiate ' .. uri .. ' #' .. id)
   return { add_worker = function() t('add_worker #' .. id) end, destroy = function() t('tg destroy #' .. id) end }
end } }

local real_require = require
local function load_world()
   local RC = assert(loadstring(RC_SRC, '@stonehearth/lib/reference_counter/reference_counter.lua'))()
   _G.require = function(p)
      if p == 'lib.reference_counter.reference_counter' then return RC end
      if p == 'components.ai.execution_frame' then return {} end
      return real_require(p)
   end
   local AIC = assert(loadstring(AIC_SRC, '@stonehearth/components/ai/ai_component.lua'))()
   local INJ = assert(loadstring(INJ_SRC, '@stonehearth/services/server/ai/ai_injector.lua'))()
   _G.require = real_require
   return AIC, INJ
end
local function apply(AIC, opts)
   opts = opts or {}
   W.log, W.switch = {}, opts.switch
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   radiant.mods = { require = function(p) if p == 'stonehearth.components.ai.ai_component' then return AIC end return nil end,
                    load_script = function(p) error('not stubbed ' .. p) end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- an entity with a real AI component (the class's own __init / initialize) and fake observers / remove_component
local function make_entity(AIC)
   local e = { id = 77 }
   local aic = setmetatable({}, AIC)
   aic.__saved_variables = { mark_changed = function() end }
   aic._sv = {}
   aic._entity = e
   AIC.__init(aic)
   aic:initialize()
   local obs = { add_observer = function(_, u) t('add_observer ' .. u) end, remove_observer = function(_, u) t('remove_observer ' .. u) end }
   function e:is_valid() return true end
   function e:is_initializing_components() return false end
   function e:get_id() return self.id end
   function e:add_component(name)
      if name == 'stonehearth:ai' then return aic end
      if name == 'stonehearth:observers' then return obs end
      t('add_component ' .. name)
      return {}
   end
   function e:remove_component(name) t('remove_component ' .. name) end
   return e, aic
end
local AI1 = { task_groups = { 'tg:alert', 'tg:shared' }, observers = { 'obs:o1' }, components = { 'comp:c1' } }
local AI2 = { task_groups = { 'tg:shared', 'tg:other' } }

-- A
local SAIC, SINJ = load_world()
local PAIC, PINJ = load_world()
local stock_remove = PAIC.remove_personal_task_group
apply(PAIC, {})
expect(has('ai_destroyed_task_group: applied') and PAIC.remove_personal_task_group ~= stock_remove, 'applied by default')
local function scenario(AIC, INJ, seed)
   W.trace, tg_ids = {}, 0
   local s = seed
   local function rnd(n) s = (s * 16807) % 2147483647; return s % n + 1 end
   local e, aic = make_entity(AIC)
   local inj = {}
   local uris = { 'tg:alert', 'tg:shared', 'tg:other' }
   for _ = 1, 40 do
      local op = rnd(6)
      if op == 1 then inj[#inj + 1] = INJ(e, AI1)
      elseif op == 2 then inj[#inj + 1] = INJ(e, AI2)
      elseif op == 3 and #inj > 0 then table.remove(inj, rnd(#inj)):destroy()
      elseif op == 4 then aic:add_personal_task_group(uris[rnd(3)])
      elseif op == 5 then aic:remove_personal_task_group(uris[rnd(3)])
      end
   end
   local counts = {}
   for _, u in ipairs(uris) do counts[#counts + 1] = u .. '=' .. aic._ref_counts:get_ref_count(u) .. (aic._personal_task_groups[u] and '+' or '-') end
   return table.concat(W.trace, ' | ') .. ' || ' .. table.concat(counts, ' ')
end
local made, destroyed = 0, 0
for seed = 1, 2000 do
   local a, b = scenario(SAIC, SINJ, seed), scenario(PAIC, PINJ, seed)
   expect(a == b, 'A: same calls and counts (seed ' .. seed .. ')\n  stock:   ' .. a .. '\n  patched: ' .. b)
   made = made + select(2, a:gsub('instantiate ', ''))
   destroyed = destroyed + select(2, a:gsub('tg destroy ', ''))
end
expect(made > 2000 and destroyed > 1000, 'A: the sequences create and destroy task groups: ' .. made .. ' / ' .. destroyed)
print(string.format('A: %d task groups instantiated, %d destroyed, identical', made, destroyed))
expect(count('ai_destroyed_task_group: task group') == 0, 'A: no log lines on a live component')
print('A ok')

-- B
local function destroy_order(AIC, INJ)
   W.trace, tg_ids = {}, 0
   local e, aic = make_entity(AIC)
   local inj = INJ(e, AI1)
   aic:destroy()                                    -- the engine destroys the AI component first
   W.trace = {}
   local ok, err = pcall(inj.destroy, inj)          -- then the buffs component removes the buff with injected AI
   return ok, err, table.concat(W.trace, ' | ')
end
local ok, err, tr = destroy_order(SAIC, SINJ)
expect(not ok and tostring(err):find("attempt to index field '_ref_counts' (a nil value)", 1, true), 'B: stock throws: ' .. tostring(err))
expect(tostring(err):find('ai_component.lua:267', 1, true), 'B: at line 267: ' .. tostring(err))
expect(tr == '', 'B: stock reaches no observer / component removal: ' .. tr)
W.log = {}
local ok2, err2, tr2 = destroy_order(PAIC, PINJ)
expect(ok2, 'B: patched does not throw: ' .. tostring(err2))
expect(tr2 == 'remove_observer obs:o1 | remove_component comp:c1', 'B: patched finishes the injector destroy, no task group call: ' .. tr2)
expect(count('ai_destroyed_task_group: task group') == 1 and has('(1 times)'), 'B: one log line for the first')
for _ = 1, 49 do destroy_order(PAIC, PINJ) end    -- AI1 has 2 task groups: 2 calls per destroy
expect(count('ai_destroyed_task_group: task group') == 2 and has('(100 times)'), 'B: the 100th is logged')
print('B ok')

-- C
local OAIC = load_world()
local off_fn = OAIC.remove_personal_task_group
apply(OAIC, { switch = false })
expect(has('ai_destroyed_task_group: NOT applied (off (mods.stonehearth_expanded_bugfix.ai_destroyed_task_group = false))') and OAIC.remove_personal_task_group == off_fn, 'C: off')
local AAIC = load_world()
local twin_fn = AAIC.remove_personal_task_group
apply(AAIC, { other_mod = true })
expect(has('ai_destroyed_task_group: applied') and AAIC.remove_personal_task_group ~= twin_fn, 'C: the other mod: applied (the other mod has no fix of this bug)')
local saved = AIC_SRC
AIC_SRC = '\n' .. saved
local MAIC = load_world()
AIC_SRC = saved
local moved_fn = MAIC.remove_personal_task_group
apply(MAIC, {})
expect(has('ai_destroyed_task_group: NOT applied (AIComponent is not the stock one') and MAIC.remove_personal_task_group == moved_fn, 'C: moved -> not applied')
print('C ok')
print('PASS')

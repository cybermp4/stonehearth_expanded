-- Offline test for stonehearth_expanded_ace ai_destroyed_task_group (PATCH 21; default on, error path only; written from the stock
-- and ACE files only). Loads ACE's REAL class library (stonehearth_ace/radiant/lib/unclasslib.lua, which stores a class's
-- own destroy as __user_destroy behind its wrapper) and, under it, the REAL stock ai_component.lua, ai_injector.lua and
-- reference_counter.lua (stonehearth.smod 1.1.0.949). Fake engine pieces as in ai_destroyed_task_group_test.lua.
--  A. under ACE's class library stonehearth_expanded_bugfix's guard stands down (its check of AIComponent.destroy fails, as in every
--     ACE game) and acefix's applies
--  B. 2,000 random add / remove sequences on a live AI component: stock and patched make the same task group calls in
--     the same order and give the same counts
--  C. the rs4x3_200 order (AI component destroyed, then the buff's injector): stock throws "attempt to index field
--     '_ref_counts' (a nil value)" at line 267 inside the injector's __user_destroy; patched returns and finishes the
--     injector's destroy; one log line for the 1st and every 100th
--  D. switched off (= 0 / false) / no ACE class library / another guard already wraps the function /
--     moved stock function: not applied, untouched
-- Usage: luarun.exe <lua dll> ai_destroyed_task_group_ace_test.lua <stock ai_component.lua> <stock ai_injector.lua>
--        <stock reference_counter.lua> <ACE unclasslib.lua> <stonehearth_expanded_ace_server.lua> <stonehearth_expanded_bugfix_server.lua>
local AIC_PATH, INJ_PATH, RC_PATH, UCL_PATH, ACEFIX_PATH, BUGFIX_PATH = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local AIC_SRC, INJ_SRC, RC_SRC, UCL_SRC = read(AIC_PATH), read(INJ_PATH), read(RC_PATH), read(UCL_PATH)
local ACEFIX_SRC, BUGFIX_SRC = read(ACEFIX_PATH), read(BUGFIX_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, trace = {} }
local function t(s) W.trace[#W.trace + 1] = s end
local function plain_class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...)
      local o = setmetatable({}, cls)
      if cls.__init then cls.__init(o, ...) end
      return o
   end })
end
-- ACE's class library: defines the globals class / typeof / classof / implements / is_a / shared
assert(loadstring(UCL_SRC, '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
local ACE_CLASS = _G.class
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'write' }) do nolog[k] = function() return nolog end end
nolog.set_entity = function() return nolog end
nolog.set_prefix = function() return nolog end
_G.radiant = {
   class = plain_class,
   log = { create_logger = function() return nolog end,
           write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },   -- formats like radiant
   util = { get_config = function(_, d) return d end,
            get_global_config = function(k, d)
               if (k == 'mods.stonehearth.stonehearth_expanded_ai_destroyed_task_group' or k == 'mods.stonehearth_expanded_bugfix.ai_destroyed_task_group')
                     and W.switch ~= nil then return W.switch end
               return d
            end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and (ev == 'radiant:required_loaded' or ev == 'stonehearth_ace:server:required_loaded') then
                    W.required_loaded = function() b(a) end
                 end
                 return { destroy = function() end } end },
   resources = { load_json = function() return {} end },
   set_realtime_interval = function() return { destroy = function() end } end,
   get_realtime = function() return 0 end,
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
local function load_world(ace, aic_src)
   _G.class = ace and ACE_CLASS or plain_class
   local RC = assert(loadstring(RC_SRC, '@stonehearth/lib/reference_counter/reference_counter.lua'))()
   _G.require = function(p)
      if p == 'lib.reference_counter.reference_counter' then return RC end
      if p == 'components.ai.execution_frame' then return {} end
      return real_require(p)
   end
   local AIC = assert(loadstring(aic_src or AIC_SRC, '@stonehearth/components/ai/ai_component.lua'))()
   local INJ = assert(loadstring(INJ_SRC, '@stonehearth/services/server/ai/ai_injector.lua'))()
   _G.require = real_require
   return AIC, INJ
end
local function apply(src, chunk, AIC, opts)
   opts = opts or {}
   W.log, W.switch = {}, opts.switch
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil
   radiant.mods = { require = function(p) if p == 'stonehearth.components.ai.ai_component' then return AIC end return nil end,
                    load_script = function(p) error('not stubbed ' .. p) end }
   assert(loadstring(src, chunk))()
   W.required_loaded()
   _G.aoc = nil
end
local function apply_acefix(AIC, opts) apply(ACEFIX_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua', AIC, opts) end
local function apply_bugfix(AIC, opts) apply(BUGFIX_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua', AIC, opts) end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- an entity with a real AI component made by its (ACE) class, and fake observers / remove_component
local function make_entity(AIC)
   local e = { id = 77 }
   local aic = AIC()
   aic.__saved_variables = { mark_changed = function() end }
   aic._sv = {}
   aic._entity = e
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
local SAIC, SINJ = load_world(true)
local PAIC, PINJ = load_world(true)
expect(rawget(PAIC, 'destroy') == nil and type(rawget(PAIC, '__user_destroy')) == 'function', 'A: ACE stores destroy as __user_destroy')
local stock_remove = PAIC.remove_personal_task_group
apply_bugfix(PAIC)
expect(has('ai_destroyed_task_group: NOT applied (AIComponent is not the stock one') and PAIC.remove_personal_task_group == stock_remove,
       'A: bugfix stands down under ACE (as in game)')
apply_acefix(PAIC)
expect(has('ai_destroyed_task_group: applied') and PAIC.remove_personal_task_group ~= stock_remove, 'A: acefix applies under ACE')
print('A ok')

-- B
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
W.log = {}
local made, destroyed = 0, 0
for seed = 1, 2000 do
   local a, b = scenario(SAIC, SINJ, seed), scenario(PAIC, PINJ, seed)
   expect(a == b, 'B: same calls and counts (seed ' .. seed .. ')\n  stock:   ' .. a .. '\n  patched: ' .. b)
   made = made + select(2, a:gsub('instantiate ', ''))
   destroyed = destroyed + select(2, a:gsub('tg destroy ', ''))
end
expect(made > 2000 and destroyed > 1000, 'B: the sequences create and destroy task groups: ' .. made .. ' / ' .. destroyed)
expect(count('ai_destroyed_task_group: task group') == 0, 'B: no log lines on a live component')
print(string.format('B ok: %d task groups instantiated, %d destroyed, identical', made, destroyed))

-- C
local function destroy_order(AIC, INJ)
   W.trace, tg_ids = {}, 0
   local e, aic = make_entity(AIC)
   local inj = INJ(e, AI1)
   aic:destroy()                                    -- ACE's wrapper -> stock __user_destroy: _ref_counts = nil
   expect(aic._ref_counts == nil, 'C: the AI component is destroyed')
   W.trace = {}
   local ok, err = pcall(inj.destroy, inj)          -- then the buffs component removes the buff with injected AI
   return ok, err, table.concat(W.trace, ' | ')
end
local ok, err, tr = destroy_order(SAIC, SINJ)
expect(not ok and tostring(err):find("attempt to index field '_ref_counts' (a nil value)", 1, true)
       and tostring(err):find('ai_component.lua:267', 1, true), 'C: stock throws at 267: ' .. tostring(err))
expect(tr == '', 'C: stock reaches no observer / component removal: ' .. tr)
W.log = {}
local ok2, err2, tr2 = destroy_order(PAIC, PINJ)
expect(ok2, 'C: patched does not throw: ' .. tostring(err2))
expect(tr2 == 'remove_observer obs:o1 | remove_component comp:c1', 'C: patched finishes the injector destroy, no task group call: ' .. tr2)
expect(count('ai_destroyed_task_group: task group') == 1 and has('(1 times)'), 'C: one log line for the first')
for _ = 1, 49 do destroy_order(PAIC, PINJ) end    -- AI1 has 2 task groups: 2 calls per destroy
expect(count('ai_destroyed_task_group: task group') == 2 and has('(100 times)'), 'C: the 100th is logged')
print('C ok')

-- D
for _, off in ipairs({ 0, false }) do
   local OAIC = load_world(true)
   local fn = OAIC.remove_personal_task_group
   apply_acefix(OAIC, { switch = off })
   expect(has('ai_destroyed_task_group: NOT applied (off (mods.stonehearth.stonehearth_expanded_ai_destroyed_task_group = 0))')
          and OAIC.remove_personal_task_group == fn, 'D: off with ' .. tostring(off))
end
local AAIC = load_world(true)
local afn = AAIC.remove_personal_task_group
apply_acefix(AAIC, { other_mod = true })
expect(has('ai_destroyed_task_group: applied') and AAIC.remove_personal_task_group ~= afn, 'D: the other mod: applied (the other mod has no fix of this bug)')
local NAIC = load_world(false)                       -- no ACE class library: bugfix's guard is the one
local nfn = NAIC.remove_personal_task_group
apply_acefix(NAIC)
expect(has("ai_destroyed_task_group: NOT applied (AIComponent's destroy is not behind ACE's class library") and NAIC.remove_personal_task_group == nfn,
       'D: no ACE class library -> acefix stands down')
apply_bugfix(NAIC)
expect(has('ai_destroyed_task_group: applied') and NAIC.remove_personal_task_group ~= nfn, 'D: ... and bugfix applies there')
local WAIC = load_world(true)
local wrapped_by_other = WAIC.remove_personal_task_group
WAIC.remove_personal_task_group = function(self, uri) return wrapped_by_other(self, uri) end
local wfn = WAIC.remove_personal_task_group
apply_acefix(WAIC)
expect(has('ai_destroyed_task_group: NOT applied (AIComponent is not the stock one') and WAIC.remove_personal_task_group == wfn,
       'D: already wrapped by another guard -> not applied')
local MAIC = load_world(true, '\n' .. AIC_SRC)
local mfn = MAIC.remove_personal_task_group
apply_acefix(MAIC)
expect(has('ai_destroyed_task_group: NOT applied (AIComponent is not the stock one') and MAIC.remove_personal_task_group == mfn, 'D: moved -> not applied')
print('D ok')
print('PASS')

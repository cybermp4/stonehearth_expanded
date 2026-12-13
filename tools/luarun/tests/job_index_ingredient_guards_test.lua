-- Offline test for stonehearth_expanded_ace job_index_not_entity (PATCH 32) and ingredient_no_conversation (PATCH 33),
-- both error path only (the twin, catalogue E16). Loads the real ACE 0.9.6.21b
-- monkey_patches/ace_player_service.lua (mixed into a fake stock PlayerService) and ai/actions/collect_ingredient.lua (its
-- compound action factory, with a fake ai builder), then:
--  A. get_job_index: a live entity (with and without a population override) and no entity give ACE's answers; a
--     destroyed entity, a string, a table: ACE raises, patched answers the player's own index; one log line
--  B. _stop_searching: crafters with a conversation component (talking or not, at the root or mounted): the same
--     events and calls as ACE, in the same order; a crafter without one: ACE raises, patched acts as "not talking"
--     (at the root: both events + clear_think_output; mounted: nothing); one log line
--  C. moved functions: not applied
--  D. another mod loaded first (the twin stand-in): ours over it, nothing reaches it; another mod's function: not applied
--  E. another mod loaded first (the twin stand-in): ours over it, nothing without the component reaches it; another mod: not applied
-- Usage: luarun.exe <lua dll> job_index_ingredient_guards_test.lua <ACE ace_player_service.lua> <ACE collect_ingredient.lua>
--        <stonehearth_expanded_ace_server.lua>
local PS_PATH, CI_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local PS_SRC, CI_SRC, MOD_SRC = read(PS_PATH), read(CI_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function rec(...) local t = {} for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end W.calls[#W.calls + 1] = table.concat(t, ' ') end

-- engine entities are userdata: newproxy gives one with its own metatable (get_type_id for radiant.util.is_a)
local ENTITY_TYPE = 77
local EntityClass = newproxy(true)
getmetatable(EntityClass).__index = { get_type_id = function() return ENTITY_TYPE end }
local function new_entity(name, comps, valid)
   local e = newproxy(true)
   local st = { name = name, comps = comps or {}, valid = valid ~= false }
   getmetatable(e).__index = {
      get_type_id = function() return ENTITY_TYPE end,
      is_valid = function() return st.valid end,
      get_component = function(_, n)
         if not st.valid then error("std::logic_error: 'invalid reference in native get_component'") end
         return st.comps[n]
      end,
   }
   getmetatable(e).__tostring = function() return 'entity ' .. name end
   return e, st
end
local ROOT = new_entity('root')

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {} }
   _G.stonehearth_expanded_ace = nil
   _G.class = class
   _G._radiant = { om = { Entity = EntityClass } }
   local PS = {}
   W.PS = PS
   local factory
   local builder = setmetatable({}, { __index = function(t, k) return function(self, ...) return self end end })
   _G.stonehearth = {
      population = { get_population = function(_, pid) return { get_job_index = function(_, ov) return 'index:' .. pid .. ':' .. tostring(ov) end } end },
      ai = { NIL = 'NIL', ARGS = setmetatable({}, { __index = function(_, k) return 'ARG:' .. k end }),
             ENTITY = { get_component = function() return 'crafter' end },
             create_compound_action = function(_, cls) factory = setmetatable({ _base_action = cls }, { __index = builder }); return factory end },
   }
   _G.require = function(p)
      if p == 'stonehearth.services.server.player.player_service' then return PS end
      if p == 'stonehearth.components.workshop.ingredient_list' then return {} end
      error('unexpected require ' .. tostring(p))
   end
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(_, d) return d end,
               is_a = function(var, cls)                       -- as radiant lib/util.lua:196-206 for userdata
                  if type(var) == 'userdata' then return type(cls) == 'userdata' and var:get_type_id() == cls.get_type_id() end
                  return type(var) == cls
               end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function(obj, ev) rec('trigger', tostring(obj), ev) end },
      entities = { get_root_entity = function() return ROOT end,
                   get_parent = function(e) return W.parents[e] end },
      mods = { require = function(p)
         if p == 'stonehearth.services.server.player.player_service' then return PS end
         return nil
      end, load_script = function(p)
         if p == 'stonehearth/ai/actions/collect_ingredient.lua' then return W.factory end
         error('unexpected load_script ' .. tostring(p))
      end },
   }
   W.parents = {}
   local Ace = assert(loadstring(opts.ps_src or PS_SRC, '@stonehearth_ace/monkey_patches/ace_player_service.lua'))()
   for k, v in pairs(Ace) do if type(v) == 'function' then PS[k] = v end end
   W.ace_get = PS.get_job_index
   W.factory = assert(loadstring(opts.ci_src or CI_SRC, '@stonehearth_ace/ai/actions/collect_ingredient.lua'))()
   W.CI = W.factory._base_action
   W.ace_stop = W.CI._stop_searching
   if opts.pre then opts.pre(PS) end
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
   W.svc = setmetatable({}, { __index = PS })
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local SESSION = { player_id = 'player_1' }

-- A
world()
expect(has('job_index_not_entity: applied'), 'A: applied')
local function job(ov) return { get_population_override = function() return ov end } end
local live = new_entity('citizen', { ['stonehearth:job'] = job('rayyas') })
local plain = new_entity('citizen2', { ['stonehearth:job'] = job(nil) })
for _, e in ipairs({ live, plain, false }) do
   local arg = e or nil
   local a = W.ace_get(W.svc, SESSION, {}, arg)
   local b = W.PS.get_job_index(W.svc, SESSION, {}, arg)
   expect(a.job_index == b.job_index, 'A: same answer as ACE: ' .. tostring(a.job_index) .. ' / ' .. tostring(b.job_index))
end
expect(W.PS.get_job_index(W.svc, SESSION, {}, live).job_index == 'index:player_1:rayyas', 'A: the override is used')
local dead = new_entity('dead', {}, false)
for _, bad in ipairs({ dead, 'object://game/123', { id = 5 } }) do
   expect(not pcall(W.ace_get, W.svc, SESSION, {}, bad), 'A: ACE raises for ' .. type(bad))
   local r = W.PS.get_job_index(W.svc, SESSION, {}, bad)
   expect(r.job_index == 'index:player_1:nil', 'A: patched answers the player\'s own index for ' .. type(bad))
end
expect(count('job_index_not_entity: the job index was asked for') == 1, 'A: one log line')

-- B
local function stop(fn, crafter, at_root)
   W.calls = {}
   W.parents[crafter] = at_root and ROOT or new_entity('chair')
   local inst = setmetatable({ _entity = crafter, _ai = { clear_think_output = function() rec('clear_think_output') end } }, W.CI)
   local ok, err = pcall(fn, inst, 'wood')
   return ok, err, table.concat(W.calls, '|')
end
world()
expect(has('ingredient_no_conversation: applied'), 'B: applied')
for _, talking in ipairs({ false, true }) do
   for _, at_root in ipairs({ true, false }) do
      local conv = { get_target = function() return talking and 'friend' or nil end }
      local crafter = new_entity('crafter', { ['stonehearth:conversation'] = conv })
      local ok1, e1, c1 = stop(W.ace_stop, crafter, at_root)
      local ok2, e2, c2 = stop(W.CI._stop_searching, crafter, at_root)
      expect(ok1 and ok2 and c1 == c2, string.format('B: talking=%s root=%s: same as ACE\n ACE:  %s\n ours: %s', tostring(talking), tostring(at_root), c1, c2))
   end
end
local loner = new_entity('golem', {})
expect(not pcall(W.ace_stop, setmetatable({ _entity = loner, _ai = {} }, W.CI), 'wood'), 'B: ACE raises without a conversation component')
local ok, err, c = stop(W.CI._stop_searching, loner, true)
expect(ok and c == 'trigger entity golem stonehearth:entity:stopped_looking_for_ingredients|trigger entity golem stonehearth:stop_missing_ingredient_timer|clear_think_output',
      'B: at the root it acts as not talking: ' .. tostring(err) .. ' ' .. c)
ok, err, c = stop(W.CI._stop_searching, loner, false)
expect(ok and c == '', 'B: mounted: nothing: ' .. c)
-- the same calls ACE makes for a crafter that has a conversation component and no target
local quiet = new_entity('golem', { ['stonehearth:conversation'] = { get_target = function() return nil end } })
local _, _, c_ace = stop(W.ace_stop, quiet, true)
local _, _, c_ours = stop(W.CI._stop_searching, loner, true)
expect(c_ace == c_ours, 'B: identical to ACE with a component and no target\n ACE:  ' .. c_ace .. '\n ours: ' .. c_ours)
expect(count('ingredient_no_conversation: crafter') == 1, 'B: one log line')

-- C
world({ ps_src = '\n' .. PS_SRC, ci_src = '\n' .. CI_SRC })
expect(has('job_index_not_entity: NOT applied (get_job_index is not the ACE 0.9.6.21b one'), 'C: job index moved')
expect(has('ingredient_no_conversation: NOT applied (CollectIngredient is not the ACE 0.9.6.21b one'), 'C: collect moved')
expect(W.PS.get_job_index == W.ace_get and W.CI._stop_searching == W.ace_stop, 'C: untouched')

-- D (2026-12-12): another mod loaded first holds get_job_index with its fix (a stand-in: our own pass-through in a chunk named
-- like the other mod's file, counting the non-entity values that reach it): ours goes over it, so nothing bad reaches it; another
-- mod's function there: not applied
local reached = 0
world({ pre = function(PS)
   PS.get_job_index = assert(loadstring('local f, note = ...; return function(self, session, response, entity, ...) '
         .. 'if entity ~= nil and type(entity) ~= "userdata" then note() end; return f(self, session, response, entity, ...) end',
         '@aoc/patches/v1186_guards3.lua'))(PS.get_job_index, function() reached = reached + 1 end)
   W.other_get = PS.get_job_index
end })
expect(has('job_index_not_entity: applied') and W.PS.get_job_index ~= W.other_get
       and has('job_index_not_entity: another mod loaded first: its guard (v1186_guards3.lua) stays under ours'), 'D: applied over the twin')
for _, bad in ipairs({ new_entity('dead2', {}, false), 'object://game/123', { id = 5 } }) do
   expect(W.PS.get_job_index(W.svc, SESSION, {}, bad).job_index == 'index:player_1:nil', 'D: own index for ' .. type(bad))
end
expect(W.PS.get_job_index(W.svc, SESSION, {}, live).job_index == 'index:player_1:rayyas', 'D: a live entity as before')
expect(reached == 0, 'D: nothing that is not an entity reached the twin (' .. reached .. ')')
world({ pre = function(PS)
   PS.get_job_index = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/player.lua'))(PS.get_job_index)
end })
expect(has('job_index_not_entity: NOT applied (get_job_index is not the ACE 0.9.6.21b one'), 'D: another mod: not applied')

-- E (2026-12-12): another mod loaded first holds _stop_searching with its fix (a stand-in: our own pass-through in a chunk named
-- like the other mod's file, counting the crafters without a conversation component that reach it): ours goes over it; nothing
-- without the component reaches it, the calls with it go through it unchanged; another mod's function: not applied
local v1148_bare, v1148_calls = 0, 0
world({ pre = function()
   W.CI._stop_searching = assert(loadstring('local f, note = ...; return function(self, ...) note(self); return f(self, ...) end',
         '@aoc/patches/v1145_dashguards2.lua'))(W.CI._stop_searching, function(self)
            v1148_calls = v1148_calls + 1
            if self._entity:get_component('stonehearth:conversation') == nil then v1148_bare = v1148_bare + 1 end
         end)
end })
expect(has('ingredient_no_conversation: applied') and has('ingredient_no_conversation: another mod loaded first: its guard (v1145_dashguards2.lua) stays under ours'), 'E: applied over the twin')
do
   local crafter = new_entity('crafter', { ['stonehearth:conversation'] = { get_target = function() return nil end } })
   local ok1, _, c1 = stop(W.ace_stop, crafter, true)
   local ok2, _, c2 = stop(W.CI._stop_searching, crafter, true)
   expect(ok1 and ok2 and c1 == c2 and v1148_calls == 1, 'E: with the component: as ACE, through the twin (' .. v1148_calls .. ')')
   local ok3, err3, c3 = stop(W.CI._stop_searching, new_entity('golem', {}), true)
   expect(ok3 and c3:find('clear_think_output', 1, true) and v1148_bare == 0, 'E: without it: ours answers, the twin not reached (' .. v1148_bare .. ') ' .. tostring(err3))
end
world({ pre = function()
   W.CI._stop_searching = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/collect.lua'))(W.CI._stop_searching)
end })
expect(has('ingredient_no_conversation: NOT applied (CollectIngredient is not the ACE 0.9.6.21b one'), 'E: another mod: not applied')

print('PASS')

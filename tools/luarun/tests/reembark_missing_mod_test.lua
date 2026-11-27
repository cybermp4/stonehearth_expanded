-- Offline test for stonehearth_expanded_ace reembark_missing_mod (PATCH 31, error path only; AOC list V-1147, catalogue
-- E16). Loads the real ACE 0.9.6.21b monkey_patches/ace_game_creation_service.lua (workshop 1577375188), mixes it into a
-- fake stock GameCreationService, loads stonehearth_expanded_ace, then calls ACE's _apply_reembark_settings_to_citizen
-- with re-embark citizen specs against a fake world where some uris are defined and some come from a missing mod
-- (creating / promoting / adding an undefined one raises, as the engine does):
--  A. applied; 500 random specs with only defined uris: the same calls in the same order as ACE, and ACE gets the
--     very same spec table
--  B. undefined trait (array and map form), equipment (string and table form), current_job, job_levels: ACE raises;
--     patched: no error, every defined uri still applied in ACE's order, one log line per undefined uri (not per
--     citizen), the caller's spec table unchanged
--  C. 500 random mixed specs: patched == ACE run on the spec with the undefined uris removed by hand
--  D. a moved ACE function: not applied
-- Usage: luarun.exe <lua dll> reembark_missing_mod_test.lua <ACE ace_game_creation_service.lua> <stonehearth_expanded_ace_server.lua>
local ACE_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACE_SRC, MOD_SRC = read(ACE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local ACE_NAME = '@stonehearth_ace/monkey_patches/ace_game_creation_service.lua'

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function rec(...) local t = {} for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end W.calls[#W.calls + 1] = table.concat(t, ' ') end

local DEFINED = {}
for _, u in ipairs({ 'stonehearth:traits:brave', 'stonehearth:traits:clumsy', 'stonehearth:traits:glutton',
                     'stonehearth:jobs:footman', 'stonehearth:jobs:carpenter', 'stonehearth:jobs:archer',
                     'stonehearth:weapons:sword', 'stonehearth:armor:leather', 'stonehearth_ace:armor:cloak',
                     'stonehearth:jobs:worker' }) do DEFINED[u] = true end
local MISSING = { 'gone_mod:traits:lucky', 'gone_mod:traits:shy', 'gone_mod:jobs:bard', 'gone_mod:weapons:lute', 'gone_mod:armor:hat' }

local function component(name)
   return setmetatable({}, { __index = function(_, m)
      return function(_, ...)
         if name == 'stonehearth:traits' and m == 'add_trait' then
            local uri, args = ...
            if not DEFINED[uri] then error("attempt to index field '_json' (a nil value)") end
            rec('add_trait', uri, args and args.flag or '-', args and args.pet_id_map and 'pets' or '-')
            return
         end
         if name == 'stonehearth:job' and m == 'promote_to' then
            local uri = ...
            if not DEFINED[uri] then error("'gone_mod' has no alias named 'jobs:bard' in the manifest.") end
         end
         if name == 'stonehearth:job' and m == 'get_controller' then rec('get_controller', ...); return nil end
         if name == 'stonehearth:equipment' and m == 'has_item_type' then return true end
         local args = { ... }
         for i, a in ipairs(args) do if type(a) == 'table' then args[i] = 'table' end end
         rec(name .. ':' .. m, unpack(args))
      end
   end })
end
local function new_entity(uri)
   local e = { _uri = uri, _comps = {} }
   function e:add_component(n) self._comps[n] = self._comps[n] or component(n); return self._comps[n] end
   function e:get_component(n) return self:add_component(n) end
   function e:get_player_id() return 'player_1' end
   function e:set_debug_text(t) rec('debug_text', t) end
   function e:get_id() return 7 end
   return e
end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {} }
   _G.stonehearth_expanded_ace = nil
   _G.class = class
   _G._radiant = { csg = { Point2 = {}, Point3 = {} }, math = { get_default_rng = function() return {} end } }   -- (math: ACE 0.9.6.22's file-level rng)
   local GCS = {}
   W.GCS = GCS
   _G.require = function(p)
      if p == 'stonehearth.constants' then return { game_creation = { num_starting_citizens = 7 } } end
      if p == 'stonehearth_ace.lib.item_quality.item_quality_lib' then return { apply_quality = function() rec('apply_quality') end } end
      if p == 'stonehearth.services.server.population.population_faction' then return {} end   -- (ACE 0.9.6.22 requires it)
      if p == 'stonehearth.services.server.game_creation.game_creation_service' then return GCS end
      error('unexpected require ' .. tostring(p))
   end
   _G.stonehearth = { catalog = { get_catalog_data = function(_, uri) return DEFINED[uri] and {} or nil end },
                      player = { get_default_base_job = function(_, pid) assert(pid == 'player_1'); return 'stonehearth:jobs:worker' end } }
   _G.radiant = {
      class = class,
      validator = {},
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(_, d) return d end, is_string = function(v) return type(v) == 'string' end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end },
      shallow_copy = function(t) local c = {} for k, v in pairs(t) do c[k] = v end return c end,
      resources = {
         convert_to_canonical_path = function(uri)
            if DEFINED[uri] then return '/' .. uri:gsub(':', '/') .. '.json' end
            if uri:find('^gone_mod:traits') then error("no mod named 'gone_mod'") end    -- one kind raises, one answers nil
            return nil
         end,
         load_json = function(uri) if DEFINED[uri] then return {} end return nil end,
      },
      entities = {
         create_entity = function(uri)
            if not DEFINED[uri] then error("'gone_mod' has no alias in the manifest.") end
            rec('create_entity', uri)
            return new_entity(uri)
         end,
         get_component_data = function(uri)
            if not DEFINED[uri] then error("'gone_mod' has no alias in the manifest.") end
            return { slot = uri:find('armor') and 'torso' or 'mainhand' }
         end,
      },
      mods = { require = function(p)
         if p == 'stonehearth.services.server.game_creation.game_creation_service' then return GCS end
         return nil
      end },
   }
   local Ace = assert(loadstring(opts.ace_src or ACE_SRC, ACE_NAME))()
   for k, v in pairs(Ace) do if type(v) == 'function' then GCS[k] = v end end   -- radiant.mixin
   W.ace_apply = GCS._apply_reembark_settings_to_citizen
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
   W.svc = setmetatable({ _reembark_pets = { player_1 = {} } }, { __index = GCS })
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local SESSION = { player_id = 'player_1' }

-- the calls, with each run of add_trait calls sorted: ACE adds map-form traits in pairs() order, which is arbitrary
-- (the spec comes from decoded JSON) and differs between two tables with the same keys (the cleaned copy); it can even
-- change with the allocator's addresses on the game's Lua DLL
local function normalized(calls)
   local out, run_ = {}, {}
   local function flush() table.sort(run_); for _, c in ipairs(run_) do out[#out + 1] = c end; run_ = {} end
   for _, c in ipairs(calls) do
      if c:find('add_trait ', 1, true) == 1 then run_[#run_ + 1] = c else flush(); out[#out + 1] = c end
   end
   flush()
   return table.concat(out, '|')
end
local function run(apply, spec)
   W.calls = {}
   local ok, err = pcall(apply, W.svc, SESSION, 'stonehearth:kingdoms:ascendancy', new_entity('citizen'), spec)
   return ok, err, normalized(W.calls)
end

local seed = 31337
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
local DEF_TRAITS = { 'stonehearth:traits:brave', 'stonehearth:traits:clumsy', 'stonehearth:traits:glutton' }
local DEF_JOBS = { 'stonehearth:jobs:footman', 'stonehearth:jobs:carpenter', 'stonehearth:jobs:archer' }
local DEF_EQ = { 'stonehearth:weapons:sword', 'stonehearth:armor:leather', 'stonehearth_ace:armor:cloak' }
local function pick(list, missing_rate, kind)
   if missing_rate > 0 and rnd(missing_rate) == 1 then
      local m = {}
      for _, u in ipairs(MISSING) do if u:find(kind, 1, true) then m[#m + 1] = u end end
      return m[rnd(#m)]
   end
   return list[rnd(#list)]
end
-- a random spec; returns it and the same spec with the undefined uris removed by hand
local function random_spec(missing_rate)
   local spec = { name = 'Citizen' .. rnd(100), attributes = { body = rnd(6), spirit = rnd(6), mind = rnd(6) },
                  customization = { hair = 'h' .. rnd(3) } }
   local clean = { name = spec.name, attributes = spec.attributes, customization = spec.customization }
   local nt = rnd(4) - 1
   if nt > 0 then
      if rnd(2) == 1 then
         spec.traits, clean.traits = {}, {}
         for i = 1, nt do
            local u = pick(DEF_TRAITS, missing_rate, 'traits')
            spec.traits[#spec.traits + 1] = u
            if DEFINED[u] then clean.traits[#clean.traits + 1] = u end
         end
      else
         spec.traits, clean.traits = {}, {}
         for i = 1, nt do
            local u = pick(DEF_TRAITS, missing_rate, 'traits')
            local args = { flag = 'f' .. i }
            spec.traits[u] = args
            if DEFINED[u] then clean.traits[u] = args end
         end
      end
   end
   if rnd(2) == 1 then
      spec.equipment, clean.equipment = {}, {}
      for i = 1, rnd(3) do
         local u = pick(DEF_EQ, missing_rate, rnd(2) == 1 and 'weapons' or 'armor')
         local e = rnd(2) == 1 and u or { uri = u, name = 'item' }
         spec.equipment[#spec.equipment + 1] = e
         if DEFINED[u] then clean.equipment[#clean.equipment + 1] = e end
      end
   end
   if rnd(2) == 1 then
      local u = pick(DEF_JOBS, missing_rate, 'jobs')
      spec.current_job = u
      clean.current_job = DEFINED[u] and u or 'stonehearth:jobs:worker'      -- a missing job becomes the base job
   end
   if rnd(2) == 1 then
      spec.job_levels, clean.job_levels = {}, {}
      for i = 1, rnd(2) do
         local u = pick(DEF_JOBS, missing_rate, 'jobs')
         spec.job_levels[u] = rnd(3)
         if DEFINED[u] then clean.job_levels[u] = spec.job_levels[u] end
      end
   end
   if rnd(3) == 1 then spec.allowed_jobs = { 'stonehearth:jobs:footman' }; clean.allowed_jobs = spec.allowed_jobs end
   return spec, clean
end

-- A: only defined uris
world()
expect(has('reembark_missing_mod: applied'), 'A: applied')
expect(W.GCS._apply_reembark_settings_to_citizen ~= W.ace_apply, 'A: patched')
local passed_spec
local inner = W.ace_apply
for i = 1, 500 do
   local spec = random_spec(0)
   local ok1, e1, c1 = run(W.ace_apply, spec)
   local ok2, e2, c2 = run(W.GCS._apply_reembark_settings_to_citizen, spec)
   expect(ok1 and ok2, 'A: no errors: ' .. tostring(e1) .. ' / ' .. tostring(e2))
   expect(c1 == c2, 'A: spec ' .. i .. ' same calls\n ACE:  ' .. c1 .. '\n ours: ' .. c2)
end
expect(not has('is not defined by any installed mod'), 'A: no log line')
expect(stonehearth_expanded_ace._reembark_missing_mod.specs == 0, 'A: no spec copied')

-- B: each kind of undefined uri
local CASES = {
   { name = 'trait array', spec = { traits = { 'stonehearth:traits:brave', 'gone_mod:traits:lucky', 'stonehearth:traits:clumsy' } } },
   { name = 'trait map', spec = { traits = { ['gone_mod:traits:shy'] = { flag = 'x' }, ['stonehearth:traits:glutton'] = { flag = 'y' } } } },
   { name = 'all traits missing', spec = { traits = { 'gone_mod:traits:lucky' } } },
   { name = 'equipment string', spec = { equipment = { 'stonehearth:weapons:sword', 'gone_mod:weapons:lute' } } },
   { name = 'equipment table', spec = { equipment = { { uri = 'gone_mod:armor:hat' }, { uri = 'stonehearth:armor:leather' } } } },
   { name = 'current job', spec = { current_job = 'gone_mod:jobs:bard', job_levels = { ['stonehearth:jobs:archer'] = 2 } } },
   { name = 'job levels', spec = { job_levels = { ['gone_mod:jobs:bard'] = 2, ['stonehearth:jobs:archer'] = 3 } } },
}
for _, case in ipairs(CASES) do
   world()
   local spec = case.spec
   spec.name, spec.attributes, spec.customization = 'Bob', { body = 1, spirit = 2, mind = 3 }, {}
   local before = {}
   for k, v in pairs(spec) do before[k] = v end
   local ok1 = run(W.ace_apply, spec)
   expect(not ok1, 'B: ' .. case.name .. ': ACE raises')
   local ok2, e2, c2 = run(W.GCS._apply_reembark_settings_to_citizen, spec)
   expect(ok2, 'B: ' .. case.name .. ': patched does not raise: ' .. tostring(e2))
   for k, v in pairs(before) do expect(spec[k] == v, 'B: ' .. case.name .. ': the caller\'s spec is unchanged (' .. k .. ')') end
   expect(count('is not defined by any installed mod') >= 1, 'B: ' .. case.name .. ': logged')
   -- a second citizen with the same uri: no second log line
   local lines = count('is not defined by any installed mod')
   run(W.GCS._apply_reembark_settings_to_citizen, spec)
   expect(count('is not defined by any installed mod') == lines, 'B: ' .. case.name .. ': one line per uri, not per citizen')
   if case.name == 'trait array' then
      expect(c2:find('add_trait stonehearth:traits:brave', 1, true) and c2:find('add_trait stonehearth:traits:clumsy', 1, true)
            and c2:find('brave.*clumsy'), 'B: defined traits added in order: ' .. c2)
   end
   if case.name == 'current job' then
      local last
      for job in c2:gmatch('stonehearth:job:promote_to ([^ |]+)') do last = job end
      expect(last == 'stonehearth:jobs:worker' and c2:find('promote_to stonehearth:jobs:archer', 1, true), 'B: the citizen ends as the base job, after its job levels: ' .. c2)
   end
   if case.name == 'trait map' then
      expect(c2:find('add_trait stonehearth:traits:glutton y pets', 1, true), 'B: map form keeps the args and the pet map: ' .. c2)
   end
end

-- C: random mixed specs vs ACE on the hand-cleaned spec
world()
local copies = 0
for i = 1, 500 do
   local spec, clean = random_spec(3)
   local ok1, e1, c1 = run(W.ace_apply, clean)
   local ok2, e2, c2 = run(W.GCS._apply_reembark_settings_to_citizen, spec)
   expect(ok1, 'C: ACE on the cleaned spec works: ' .. tostring(e1))
   expect(ok2, 'C: patched works: ' .. tostring(e2))
   expect(c1 == c2, 'C: spec ' .. i .. ' same calls as ACE on the cleaned spec\n ACE:  ' .. c1 .. '\n ours: ' .. c2)
end
expect(stonehearth_expanded_ace._reembark_missing_mod.specs > 50, 'C: the random specs hit the missing case')

-- D: moved
world({ ace_src = '\n' .. ACE_SRC })
expect(has('reembark_missing_mod: NOT applied (the re-embark functions are not the ACE 0.9.6.21b ones'), 'D: moved -> not applied')
expect(W.GCS._apply_reembark_settings_to_citizen == W.ace_apply, 'D: untouched')

print('PASS')

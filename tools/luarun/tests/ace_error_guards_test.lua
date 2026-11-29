-- Offline test for stonehearth_expanded_ace workshop_gone_crafter (PATCH 12) and spawn_missing_uri (PATCH 13), both error path only.
-- Loads the REAL workshop ACE 0.9.6.21b monkey_patches/ace_workshop_component.lua and ace_entities.lua and mixes them in
-- (as ACE does), once guarded and once not, then compares:
--  A. available_for_work: every combination of crafting in progress / fuel consumer / a crafter already at the
--     workshop (same, other, none) / matching order, for a valid crafter: the same answer as ACE; for a destroyed crafter:
--     ACE's answer where ACE answers, false where ACE raises (and ACE does raise in those cases)
--  B. spawn_items: tables with only defined uris -> exactly ACE's items; a table with an undefined uri -> ACE raises, the
--     guard spawns the defined ones and logs the uri once (not again on the next call)
--  C. moved ACE functions: not applied
-- Usage: luarun.exe <lua dll> ace_error_guards_test.lua <ACE ace_workshop_component.lua> <ACE ace_entities.lua>
--        <stonehearth_expanded_ace_server.lua>
local WS_PATH, ENT_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local WS_SRC, ENT_SRC, MOD_SRC = read(WS_PATH), read(ENT_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {} }
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local MISSING = { ['stonehearth:resources:bone'] = true, ['test:nowhere'] = true }
local NEXT = 0
local function make_entity(uri)
   NEXT = NEXT + 1
   local e = { id = NEXT, uri = uri, valid = true }
   function e:get_id() if not self.valid then error("std::logic_error: 'invalid reference in native get_id'") end return self.id end
   function e:is_valid() return self.valid end
   function e:get_component(n) if not self.valid then error("std::logic_error: 'invalid reference in native get_component'") end return self.comps and self.comps[n] end
   function e:get_player_id() return 'player_1' end
   return e
end
_G.class = class
_G._radiant = { math = { get_default_rng = function() return { get_int = function() return 1 end } end }, csg = { Point3 = setmetatable({}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end }), Cube3 = {}, Region3 = {} } }
_G.stonehearth = { constants = { item_quality = { bonuses = { appeal = {} } }, town_progression = { bonuses = { VITALITY_PLANT_APPEAL_MULTIPLIER = 1, VITALITY_PLANTER_APPEAL_ADDITION = 0 } } } }
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) return d end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                 return { destroy = function() end } end },
   resources = { convert_to_canonical_path = function(uri) if MISSING[uri] then return nil end return '/x/' .. tostring(uri) .. '.json' end,
                 load_json = function(uri) if MISSING[uri] then return nil end return {} end },
   terrain = { find_placement_point = function() return { x = 0, y = 0, z = 0 } end, place_entity = function() end },
}
local function fresh_entities()
   return {
      create_entity = function(uri) if MISSING[uri] then error("std::exception: ''stonehearth' has no alias named '" .. tostring(uri) .. "' in the manifest.'") end return make_entity(uri) end,
      get_entity_data = function() return nil end, apply_item_quality_bonus = function() end,
   }
end
local real_require = require
local item_quality_lib = { apply_quality = function() end, get_max_random_quality = function() return 3 end }
local function stub_require(p)
   if p == 'stonehearth.constants' then return stonehearth.constants end
   if p == 'stonehearth_ace.lib.item_quality.item_quality_lib' then return item_quality_lib end
   return {}
end
local function load_entities()
   local E = fresh_entities()
   radiant.entities = E
   _G.require = stub_require
   local ace = assert(loadstring(ENT_SRC, '@stonehearth_ace/monkey_patches/ace_entities.lua'))()
   _G.require = real_require
   for k, v in pairs(ace) do if type(v) == 'function' then E[k] = v end end   -- ACE's mixin into radiant.entities
   return E
end
local function load_workshop(src)
   local Stock = { restore = function() end, activate = function() end, run_effect = function() end, stop_running_effect = function() end }
   radiant.mods = { require = function() return Stock end }
   local ace = assert(loadstring(src or WS_SRC, '@stonehearth_ace/monkey_patches/ace_workshop_component.lua'))()
   for k, v in pairs(ace) do if type(v) == 'function' then Stock[k] = v end end
   return Stock
end
local function apply(WC)
   W.log = {}
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { require = function(p) if p == 'stonehearth.components.workshop.workshop_component' then return WC end return nil end,
                    load_script = function() error('not stubbed') end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- A
local Plain = load_workshop()
local ace_available = Plain.available_for_work
local WC = load_workshop()
load_entities()
apply(WC)
expect(has('workshop_gone_crafter: applied'), 'A: applied')
local consumer = { reserve_fuel = function(self, user) local id = user:get_id(); return self.ok end }
local cases, raised = 0, 0
for _, progress in ipairs({ false, true }) do
   for _, has_consumer in ipairs({ false, true }) do
      for _, fuel_ok in ipairs({ false, true }) do
         for _, at in ipairs({ 'none', 'same', 'other' }) do
            for _, order_match in ipairs({ false, true }) do
               for _, valid in ipairs({ true, false }) do
                  local crafter = make_entity('test:crafter')
                  local order = { get_id = function() return order_match and 1 or 2 end }
                  crafter.comps = { ['stonehearth:crafter'] = { get_current_order = function() return order end } }
                  local other = make_entity('test:other')
                  local sv = { crafting_progress = progress or nil, order = { get_id = function() return 1 end } }
                  if at == 'same' then sv.crafter = crafter elseif at == 'other' then sv.crafter = other end
                  local cons = has_consumer and setmetatable({ ok = fuel_ok }, { __index = consumer }) or nil
                  local self = { _sv = sv, _consumer_component = cons }
                  crafter.valid = valid
                  local ok1, r1 = pcall(ace_available, self, crafter)
                  local ok2, r2 = pcall(WC.available_for_work, self, crafter)
                  expect(ok2, 'A: the guarded call never raises')
                  if valid then
                     expect(ok1 and r1 == r2, string.format('A: valid crafter, progress %s consumer %s fuel %s at %s order %s: ACE %s, guarded %s',
                           tostring(progress), tostring(has_consumer), tostring(fuel_ok), at, tostring(order_match), tostring(r1), tostring(r2)))
                  elseif ok1 then
                     expect(r1 == r2, 'A: destroyed crafter where ACE answers: same answer')
                  else
                     raised = raised + 1
                     expect(r2 == false, 'A: destroyed crafter where ACE raises: false')
                  end
                  cases = cases + 1
               end
            end
         end
      end
   end
end
expect(raised > 0 and has('workshop_gone_crafter: a destroyed crafter asked for a workshop'), 'A: ACE raised in some cases and the guard logged')
print(string.format('A ok (%d cases; ACE raised in %d of them, the guard answered false there)', cases, raised))

-- B
local function spawn_ace(uris)
   local E = load_entities()
   local ok, items = pcall(E.spawn_items, uris, { x = 0, y = 0, z = 0 }, 1, 3, {}, false)
   local n = 0
   if ok then for _ in pairs(items) do n = n + 1 end end
   return ok, n
end
local E = load_entities()
local WC2 = load_workshop()
apply(WC2)                                                       -- applies spawn_missing_uri to this radiant.entities
expect(has('spawn_missing_uri: applied'), 'B: applied')
local function spawn_guarded(uris)
   local ok, items = pcall(radiant.entities.spawn_items, uris, { x = 0, y = 0, z = 0 }, 1, 3, {}, false)
   local n = 0
   if ok then for _ in pairs(items) do n = n + 1 end end
   return ok, n
end
local good = { ['stonehearth:resources:wood:oak_log'] = 2, ['stonehearth:food:berries'] = { [1] = 1, [2] = 2 } }
local guarded = radiant.entities
local okA, nA = spawn_ace(good)
radiant.entities = guarded
local okG, nG = spawn_guarded(good)
expect(okA and okG and nA == 5 and nG == 5, string.format('B: defined uris: ACE %d, guarded %d items', nA, nG))
local bad = { ['stonehearth:resources:bone'] = 3, ['stonehearth:resources:wood:oak_log'] = 1 }
local okA2 = spawn_ace(bad)
radiant.entities = guarded
local okG2, nG2 = spawn_guarded(bad)
expect(not okA2, 'B: ACE raises on the undefined uri')
expect(okG2 and nG2 == 1, 'B: guarded spawns the defined one: ' .. tostring(nG2))
spawn_guarded(bad)
expect(count("spawn_missing_uri: stonehearth:resources:bone is not defined by any installed mod") == 1, 'B: one log line per uri')
print('B ok (defined uris as ACE; undefined uri left out, the rest spawned, logged once)')

-- C
local Moved = load_workshop('\n' .. WS_SRC)
local moved_fn = Moved.available_for_work
load_entities()
apply(Moved)
expect(has('workshop_gone_crafter: NOT applied (available_for_work is not the ACE 0.9.6.21b one') and Moved.available_for_work == moved_fn, 'C: workshop moved')
radiant.entities.spawn_items = function() end
apply(load_workshop())
expect(has('spawn_missing_uri: NOT applied (radiant.entities.spawn_items is not the ACE 0.9.6.21b one'), 'C: spawn moved')
print('C ok')
print('PASS')

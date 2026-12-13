-- Offline test for stonehearth_expanded_ace training_target_in_reach (PATCH 214, on by default; roadmap 1.1 "Cleric
-- trains on a sheep that is far away", the user's report 2026-12-09).
-- Loads the REAL Workshop ACE ai/actions/training/train_attack_adjacent_action.lua (0.9.6.21b-0.9.6.23: the same
-- _attack_once, :88-138) and the mod's server file; ACE's run loop is driven with a fake AI, combat service and
-- entities with positions. A round = one pass of ACE's _attack_once (heal effect or attack, combat idle, the
-- training_performed event). The loop ends when the dummy is switched off after `rounds` rounds (ACE's own stop).
--  A. on by default: applied, _attack_once wrapped
--  B. a target that stays in reach (melee dummy; a cleric with a ranged rod): every round is played, nothing ended
--  C. a sheep that walks away after round 1 (melee): round 2 is not played, the loop ends, counted and logged
--  D. the sheep already gone when the wait ends (round 1): no round played
--  E. ranged: ACE's in_range says no but the ground distance is within range + 2 -> played (a spot ACE's move picked
--     a little lower); past range + 2 -> ended; ACE's in_range yes (higher ground, elevation bonus) although the ground
--     distance is past range + 2 -> played
--  F. melee: 3D distance past ACE's maximum but the ground distance within it (a spot dropped by get_standable_point)
--     -> played
--  G. the reach cannot be told (no weapon data, no location, the check raises): ACE's round as before
--  H. off with mods.stonehearth.stonehearth_expanded_training_target_in_reach = 0; another _attack_once (moved lines):
--     not applied, ACE's function untouched
--  I. mutation (the wrapper never ends a round): C catches it
-- Usage: luarun.exe <lua dll> training_reach_test.lua <ACE train_attack_adjacent_action.lua> <stonehearth_expanded_ace_server.lua>
local TAA_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local TAA_SRC, MOD_SRC = read(TAA_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local W = { log = {} }
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function dist3(a, b) local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end

_G.class = class
_G._radiant = { om = { Entity = {} }, csg = { Point3 = setmetatable({}, { __call = function() return {} end }) },
                math = { get_default_rng = function() return {} end } }
_G.stonehearth = {
   combat = {
      get_main_weapon = function(_, e) if W.weapon_raises then error('weapon lookup failed') end return e.weapon end,
      get_combat_actions = function(_, e, kind)
         if kind == 'stonehearth:combat:healing_spells' and e.healer then return { heal = { effect = 'combat_1h_heal' } } end
         return {}
      end,
      choose_attack_action = function(_, _, types) return types.heal end,
      get_melee_range = function(_, _, data, _) if not data.reach then return nil, nil end local ideal = data.reach + 1; return ideal, ideal + 2 end,   -- stand-in (stock: nil without reach)
      get_weapon_range = function(_, _, weapon) return weapon.data.range end,
      in_range = function(_, a, t, weapon)                                                                     -- ACE's has an elevation term
         if W.in_range ~= nil then return W.in_range end
         return dist3(a.loc, t.loc) <= weapon.data.range
      end,
   },
}
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_training_target_in_reach' and W.on ~= nil then return W.on end return d end,
            is_number = function(v) return type(v) == 'number' end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                 return { destroy = function() end }
              end,
              trigger_async = function(e, ev) if ev == 'stonehearth_ace:training_performed' then W.performed = W.performed + 1 end end },
   get_realtime = function() return W.clock end,
   entities = {
      turn_to_face = function() end,
      get_entity_data = function(weapon, key) return key == 'stonehearth:combat:weapon_data' and weapon and weapon.data or nil end,
      get_world_grid_location = function(e) return e.loc end,
      distance_between = function(a, b) return dist3(a.loc, b.loc) end,
   },
}
local function load_taa(src)
   return assert(loadstring(src or TAA_SRC, '@stonehearth_ace/ai/actions/training/train_attack_adjacent_action.lua'))()
end
local function apply(TAA, on, mod_src)
   W.log, W.on, W.clock = {}, on, 0
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { load_script = function(p)
      if p:find('train_attack_adjacent', 1, true) then return TAA end
      error('not stubbed ' .. p) end, require = function() return nil end }
   assert(loadstring(mod_src or MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local function entity(name, loc, extra)
   local e = { name = name, loc = loc, valid = true }
   for k, v in pairs(extra or {}) do e[k] = v end
   function e:is_valid() return self.valid end
   function e:get_component(c)
      if c == 'stonehearth:job' then
         return { is_trainable = function() return true end, get_training_enabled = function() return true end,
                  get_job_uri = function() return 'stonehearth:jobs:cleric' end, get_current_job_level = function() return 1 end }
      elseif c == 'stonehearth_ace:training_dummy' and self.dummy then
         return self.dummy
      elseif c == 'stonehearth:expendable_resources' then
         return { get_value = function() return 100 end }
      end
   end
   return setmetatable(e, { __tostring = function(s) return '(' .. s.name .. ')' end })
end
local ROD = { data = { reach = 1.8 } }                 -- melee
local STAFF = { data = { range = 15 } }               -- ranged
-- one training run: ACE's run over its _attack_once loop; move(round) is called after each round's combat idle
local function run(TAA, trainee, target, rounds, move)
   W.performed, W.rounds = 0, 0
   local played = 0
   target.dummy = { enabled = true,
                    get_enabled = function(d) return d.enabled end,
                    can_train_entity_level = function() return 2 end,
                    set_in_combat = function() end }
   local ai = {}
   function ai:unprotect_argument() end
   function ai:abort(m) error('aborted: ' .. tostring(m)) end
   function ai:execute(name, args)
      if name == 'stonehearth:run_effect' or name == 'stonehearth:combat:attack_ranged' or name == 'stonehearth:combat:attack_melee_adjacent' then
         played = played + 1
      elseif name == 'stonehearth:combat:idle' then
         if move then move(played, target, trainee) end
         if played >= rounds then target.dummy.enabled = false end   -- ACE's own stop: the dummy is switched off
      end
   end
   local inst = setmetatable({}, { __index = TAA })
   TAA.run(inst, ai, trainee, { target = target })
   return played
end
local function counted() local n = stonehearth_expanded_ace and stonehearth_expanded_ace._training_target_in_reach; return n and n.ended or 0 end

-- A
local T = load_taa()
local ace_fn = T._attack_once
apply(T)
expect(has('training_target_in_reach: on') and T._attack_once ~= ace_fn, 'A: applied, _attack_once wrapped')
print('A ok (on by default, applied)')
-- B
local function melee_trainee(loc) return entity('footman', loc, { weapon = ROD }) end
local function cleric(loc) return entity('cleric', loc, { weapon = STAFF, healer = true }) end
local p = run(T, melee_trainee({ x = 0, y = 0, z = 0 }), entity('dummy', { x = 2, y = 0, z = 0 }), 3)
expect(p == 3 and W.performed == 3 and counted() == 0, 'B: melee dummy in reach: 3 rounds, nothing ended (' .. p .. ')')
p = run(T, cleric({ x = 0, y = 0, z = 0 }), entity('sheep', { x = 10, y = 0, z = 0 }), 3)
expect(p == 3 and counted() == 0, 'B: cleric with a ranged rod, sheep at 10 of 15: 3 rounds')
print('B ok (targets in reach: every round played)')
-- C
p = run(T, melee_trainee({ x = 0, y = 0, z = 0 }), entity('sheep', { x = 2, y = 0, z = 0 }), 5,
        function(round, target) if round == 1 then target.loc = { x = 30, y = 0, z = 4 } end end)
expect(p == 1 and W.performed == 1 and counted() == 1, 'C: the sheep walked off after round 1: round 2 not played, ended once (' .. p .. ')')
expect(has('training_target_in_reach: patched code is running') and has('training_target_in_reach: 1 trainings ended because the target was out of reach')
       and has('(footman) -> (sheep)'), 'C: logged')
p = run(T, cleric({ x = 0, y = 0, z = 0 }), entity('sheep', { x = 5, y = 0, z = 0 }), 5,
        function(round, target) if round == 2 then target.loc = { x = 40, y = 0, z = 0 } end end)
expect(p == 2 and counted() == 2, 'C: the cleric case (the report): 2 rounds, then the sheep across the river ends it')
print('C ok (a target that walks away ends the training)')
-- D
local sheep = entity('sheep', { x = 50, y = 0, z = 0 })
p = run(T, cleric({ x = 0, y = 0, z = 0 }), sheep, 5)
expect(p == 0 and W.performed == 0 and counted() == 3, 'D: gone during the wait: no round played')
print('D ok (gone by the end of the wait: no round)')
-- E
W.in_range = false
p = run(T, cleric({ x = 0, y = 0, z = 0 }), entity('sheep', { x = 16.5, y = 0, z = 0 }), 2)
expect(p == 2 and counted() == 3, 'E: ACE in_range no, ground 16.5 <= 15 + 2: played')
p = run(T, cleric({ x = 0, y = 0, z = 0 }), entity('sheep', { x = 17.5, y = 0, z = 0 }), 2)
expect(p == 0 and counted() == 4, 'E: ground 17.5 > 17: ended')
W.in_range = true
p = run(T, cleric({ x = 0, y = 8, z = 0 }), entity('sheep', { x = 19, y = 0, z = 0 }), 2)
expect(p == 2 and counted() == 4, 'E: ACE in_range yes (higher ground) at ground 19: played')
W.in_range = nil
print('E ok (ranged: ACE\'s rule or ground range + 2)')
-- F
p = run(T, melee_trainee({ x = 0, y = -4, z = 0 }), entity('dummy', { x = 2.5, y = 0, z = 0 }), 2)   -- reach 2.8 + 2 = 4.8; 3D 4.7
expect(p == 2 and counted() == 4, 'F: melee 3D within the maximum: played')
p = run(T, melee_trainee({ x = 0, y = -6, z = 0 }), entity('dummy', { x = 2.5, y = 0, z = 0 }), 2)   -- 3D 6.5 > 4.8, ground 2.5
expect(p == 2 and counted() == 4, 'F: melee 3D past the maximum, ground within: played')
p = run(T, melee_trainee({ x = 0, y = 0, z = 0 }), entity('dummy', { x = 5, y = 0, z = 0 }), 2)
expect(p == 0 and counted() == 5, 'F: melee ground 5 > 4.8: ended')
print('F ok (melee: ACE\'s maximum in 3D or on the ground)')
-- G
local loose = entity('footman', { x = 0, y = 0, z = 0 }, { weapon = { data = {} } })   -- no range, no reach
p = run(T, loose, entity('sheep', { x = 40, y = 0, z = 0 }), 1)
expect(p == 1 and counted() == 5, 'G: weapon without reach: ACE\'s round (' .. p .. ')')
local nowhere = cleric(nil)
p = run(T, nowhere, entity('sheep', { x = 40, y = 0, z = 0 }), 1)
expect(p == 1 and counted() == 5, 'G: no location: ACE\'s round')
-- (get_main_weapon raising: our check is skipped; ACE's own lookups raise as they would without us)
local okw, errw
W.weapon_raises = true
okw, errw = pcall(run, T, cleric({ x = 0, y = 0, z = 0 }), entity('sheep', { x = 40, y = 0, z = 0 }), 1)
W.weapon_raises = nil
expect(not okw and tostring(errw):find('weapon lookup failed', 1, true) and counted() == 5, 'G: the check raising: not counted, ACE\'s code runs (its own error)')
print('G ok (reach unknown or the check failing: ACE\'s round)')
-- H
T = load_taa()
ace_fn = T._attack_once
apply(T, 0)
expect(T._attack_once == ace_fn and has('stonehearth_expanded_training_target_in_reach = 0; default 1'), 'H: off: not wrapped, logged')
p = run(T, cleric({ x = 0, y = 0, z = 0 }), entity('sheep', { x = 50, y = 0, z = 0 }), 2)
expect(p == 2, 'H: off: ACE casts at the far sheep (the bug)')
T = load_taa('\n' .. TAA_SRC)
ace_fn = T._attack_once
apply(T)
expect(T._attack_once == ace_fn and has('is not the ACE 0.9.6.21b-0.9.6.23 one'), 'H: moved lines: not applied')
print('H ok (off: ACE as is; another ACE function: not applied)')
-- I
local mutated = MOD_SRC:gsub('if ok and near == false then', 'if false then', 1)
T = load_taa()
apply(T, nil, mutated)
p = run(T, melee_trainee({ x = 0, y = 0, z = 0 }), entity('sheep', { x = 2, y = 0, z = 0 }), 5,
        function(round, target) if round == 1 then target.loc = { x = 30, y = 0, z = 4 } end end)
expect(p == 5, 'I: the mutation plays every round (so C catches it): ' .. p)
print('I ok (mutation: the wrapper never ends a round -> C fails)')
print('PASS')

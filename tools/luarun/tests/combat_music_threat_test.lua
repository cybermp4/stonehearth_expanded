-- Offline test for stonehearth_expanded_bugfix combat_music_threat (opt-in, audio; catalogue B11 / the twin / the ACE "combat music
-- without a fight" report). Loads the REAL stock population_faction.lua (1.1.0.949) and, for the ACE runs, mixes in the
-- REAL ACE 0.9.6.21b ace_population_faction.lua (its _on_combat_started), with stand-in entities, events and timers. The
-- combat music follows the threat datastore: stock client plays it while in_combat and threat > 0, ACE while in_combat
-- and threat > 0.109; both stop it at the low mark (0.05 / 0.11).
--  A. stock, goblin camp in view (3 tents + 2 workers): a hearthling shying away from a worker (engagement report) turns
--     in_combat on (threat 40.3) although nobody fights; after the workers go out of sight the 3 tents (0.3) keep it on
--  B. fixed, same: threat 0 (tents have no AI, workers have no combat job and fight no one), the report is ignored
--  C. fixed: a worker that attacks (primary target set) counts at once (it is watched), its assault turns in_combat on;
--     when it drops its target the threat falls back to 0 and in_combat goes off
--  D. stock vs fixed: a goblin soldier fights and dies; the camp's tents stay in view: stock keeps in_combat on (0.3),
--     fixed turns it off
--  E. stock vs fixed: a non-hostile critter fighting back a hunter while a hostile soldier stands in view (no fight with
--     it): stock turns in_combat on, fixed ignores the report; a report by the soldier itself still counts
--  F. "log" mode: stock values, the log names what would not be counted / ignored, no watchers installed
--  G. on by default; off when set to false; a moved stock function: not applied
--  H. ACE's _on_combat_started (real file) under the fix: A-E and I give the fixed results
--  I. fixed: a monster whose tuning sets no job (the monster mixin's empty job component: zombies, wolves, ogres) counts
--     while idle and between targets, is not watched, and in_combat goes off when it dies
-- Usage: luarun.exe <lua dll> combat_music_threat_test.lua <stock population_faction.lua> <ACE ace_population_faction.lua>
--        <stonehearth_expanded_bugfix_server.lua>
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'music_test_lib.lua')
local PF_SRC, ACE_SRC, MOD_SRC = L.read(arg[1]), L.read(arg[2]), L.read(arg[3])
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W
local HOSTILE = { goblins = true, undead = true }
local function world(mode)
   W = { log = {}, entities = {}, mode = mode }
   W.E, W.C = L.events(), L.clock()
   _G.class = L.class
   _G._radiant = { math = { get_default_rng = function() return {} end } }
   _G.require = function(path)
      if path == 'lib.math.integer_gaussian_random' or path == 'stonehearth.lib.math.integer_gaussian_random' then
         return function() return {} end
      end
      if path == 'constants' then return {} end
      if path == 'stonehearth.services.server.population.population_faction' then return W.PF end
      error('unexpected require ' .. tostring(path))
   end
   _G.stonehearth = {
      player = { are_player_ids_hostile = function(_, a, b) return a ~= b and (HOSTILE[a] or HOSTILE[b]) or false end },
      combat = { is_in_combat = function(_, e) return e.target ~= nil end },
   }
   _G.radiant = {
      events = { listen = W.E.listen, trigger = W.E.trigger, trigger_async = W.E.trigger_async, UNLISTEN = W.E.UNLISTEN },
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = function() return L.nolog() end },
      util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_bugfix.combat_music_threat' then return W.mode end return d end },
      mods = { require = function(p) assert(p == 'stonehearth.services.server.population.population_faction'); return W.PF end },
      entities = {
         get_player_id = function(e) return e.player end,
         get_attribute = function(e, name, default) if name == 'menace' and e.menace then return e.menace end return default end,
         get_entity = function(id) return W.entities[id] end,
      },
      set_realtime_timer = function(_, ms, fn) return W.C.set(ms, fn) end,
      size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
      empty = function(t) return next(t) == nil end,
   }
end
local function load_pf(with_ace)
   W.PF = assert(loadstring(PF_SRC, '@stonehearth/services/server/population/population_faction.lua'))()
   if with_ace then
      local Ace = assert(loadstring(ACE_SRC, '@stonehearth_ace/monkey_patches/ace_population_faction.lua'))()
      for k, v in pairs(Ace) do if k ~= "__index" then W.PF[k] = v end end   -- radiant.mixin copies the functions
   end
end
local function apply_mod()
   _G.stonehearth_expanded_bugfix = nil
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_bugfix/stonehearth_expanded_bugfix_server.lua'))()
   return stonehearth_expanded_bugfix._fixes.combat_music_threat()
end
local next_id = 100
local function entity(uri, player, opts)
   next_id = next_id + 1
   local e = { id = next_id, uri = uri, player = player, ai = opts.ai, roles = opts.roles, job = opts.job, menace = opts.menace, valid = true }
   function e:is_valid() return self.valid end
   function e:get_id() return self.id end
   function e:get_uri() return self.uri end
   function e:get_component(name)
      if name == 'stonehearth:ai' then return self.ai and {} or nil end
      if name == 'stonehearth:job' and self.roles then   -- (the monster mixin gives every monster one, job uri or not)
         local roles, job = self.roles, self.job
         return { has_role = function(_, r) return roles[r] end, get_job_uri = function() return job end }
      end
      return nil
   end
   W.entities[e.id] = e
   return e
end
local function tent() return entity('stonehearth:monsters:goblins:goblin_tent', 'goblins', {}) end
local function worker() return entity('stonehearth:monsters:goblins:goblin', 'goblins', { ai = true, job = 'stonehearth:jobs:npc:worker', roles = { worker_job = true }, menace = 20 }) end
local function soldier() return entity('stonehearth:monsters:goblins:goblin', 'goblins', { ai = true, job = 'stonehearth:jobs:npc:footman', roles = { footman_job = true, combat = true }, menace = 50 }) end
local function critter() return entity('stonehearth:critters:deer', 'animals', { ai = true, menace = 0.001 }) end
local function citizen() return entity('stonehearth:humans:female_1', 'player_1', { ai = true, job = 'stonehearth:jobs:worker', roles = { worker_job = true } }) end
-- a monster whose tuning sets no job: the monster mixin's job component, no job uri, no roles (zombies, wolves, ogres ...)
local function zombie() return entity('stonehearth:monsters:zombie', 'undead', { ai = true, roles = {}, menace = 22 }) end

local function datastore(data)
   local ds = { data = data }
   function ds:get_data() return self.data end
   function ds:set_data(d) self.data = d end
   return ds
end
local function faction()
   local pop = setmetatable({}, W.PF)
   pop._sv = { player_id = 'player_1', is_npc = false, threat_data = datastore({ threat_level = 0, in_combat = false }) }
   pop._global_vision, pop._entity_hostility, pop._update_threat_timers, pop._next_update_threat_timer_id = {}, {}, {}, 0
   pop._log = L.nolog()
   pop:_create_combat_listener()
   return pop
end
local SPOTTER = 1
local function see(pop, e) pop:_on_seen_by(SPOTTER, e.id, e) end
local function unsee(pop, e) pop:_on_unseen_by(SPOTTER, e.id); W.C.advance(10001) end   -- stock waits 10 s (realtime)
local function engaged(pop, e) W.E.trigger_async(pop, 'stonehearth:population:engaged_in_combat', { entity = e, entity_id = e.id }); W.E.flush() end
local function kill(pop, e) e.valid = false; W.entities[e.id] = nil; pop:_on_global_vision_entity_destroyed(e.id) end
local function set_target(e, t) e.target = t; W.E.trigger(e, 'stonehearth:combat:in_combat_changed', { in_combat = t ~= nil }) end
local function state(pop) return pop._sv.threat_data:get_data() end
local function near(a, b) return math.abs(a - b) < 1e-6 end

local function camp_scenario(label, expect_fixed)
   local pop = faction()
   local tents, workers = { tent(), tent(), tent() }, { worker(), worker() }
   for _, t in ipairs(tents) do see(pop, t) end
   for _, w in ipairs(workers) do see(pop, w) end
   engaged(pop, workers[1])                         -- a hearthling shied away from the worker (set_panicking_from)
   local s1 = state(pop)
   for _, w in ipairs(workers) do unsee(pop, w) end -- the workers flee out of sight; the tents stay in view
   local s2 = state(pop)
   if not expect_fixed then
      L.expect(s1.in_combat == true and near(s1.threat_level, 40.3), label .. ': stock turns in_combat on at threat 40.3 (' .. tostring(s1.in_combat) .. ', ' .. s1.threat_level .. ')', W.log)
      L.expect(s2.in_combat == true and near(s2.threat_level, 0.3), label .. ': stock keeps it on with the tents (0.3)', W.log)
   else
      L.expect(s1.in_combat == false and near(s1.threat_level, 0), label .. ': fixed: threat 0, in_combat off (' .. tostring(s1.in_combat) .. ', ' .. s1.threat_level .. ')', W.log)
      L.expect(s2.in_combat == false and near(s2.threat_level, 0), label .. ': fixed: stays off', W.log)
   end
   return pop
end

local function fighting_worker_scenario(label)
   local pop = faction()
   local t, w, c = tent(), worker(), citizen()
   see(pop, t); see(pop, w)
   L.expect(near(state(pop).threat_level, 0), label .. ': passive worker + tent: 0')
   set_target(w, c)                                  -- the worker picks a fight: counted at once (watched)
   L.expect(near(state(pop).threat_level, 20), label .. ': fighting worker counts (' .. state(pop).threat_level .. ')', W.log)
   engaged(pop, w)                                   -- its assault on the hearthling
   L.expect(state(pop).in_combat == true, label .. ': its assault turns in_combat on', W.log)
   set_target(w, nil)                                -- it gives up
   L.expect(near(state(pop).threat_level, 0) and state(pop).in_combat == false, label .. ': back to 0, in_combat off', W.log)
   unsee(pop, w)
   L.expect(W.E.count(w, 'stonehearth:combat:in_combat_changed') == 0, label .. ': the watch ends when it leaves global vision')
end

local function soldier_dies_scenario(label, expect_fixed)
   local pop = faction()
   local tents, s = { tent(), tent(), tent() }, soldier()
   for _, t in ipairs(tents) do see(pop, t) end
   see(pop, s)
   set_target(s, citizen())
   engaged(pop, s)
   L.expect(state(pop).in_combat == true and state(pop).threat_level >= 50, label .. ': a real fight: in_combat on', W.log)
   kill(pop, s)
   local st = state(pop)
   if expect_fixed then
      L.expect(st.in_combat == false and near(st.threat_level, 0), label .. ': fixed: the fight is over, in_combat off', W.log)
   else
      L.expect(st.in_combat == true and near(st.threat_level, 0.3), label .. ': stock: the tents keep it on (0.3)', W.log)
   end
end

local function critter_scenario(label, expect_fixed)
   local pop = faction()
   local s, d = soldier(), critter()
   see(pop, s)                                       -- a goblin soldier stands in view, no fight with it
   engaged(pop, d)                                   -- a hunted deer fights back
   local st = state(pop)
   if expect_fixed then
      L.expect(st.in_combat == false, label .. ': fixed: a non-hostile report is ignored', W.log)
      set_target(s, citizen()); engaged(pop, s)
      L.expect(state(pop).in_combat == true, label .. ': fixed: the soldier attacking still turns it on', W.log)
   else
      L.expect(st.in_combat == true, label .. ': stock: the deer turns in_combat on (soldier in view)', W.log)
   end
end

local function zombie_scenario(label)
   local pop = faction()
   local z = zombie()
   see(pop, z)                                       -- an undead raider in view, no target yet
   L.expect(near(state(pop).threat_level, 22), label .. ': a monster with an empty job component counts while idle (' .. state(pop).threat_level .. ')', W.log)
   set_target(z, citizen()); engaged(pop, z)         -- it attacks
   L.expect(state(pop).in_combat == true, label .. ': its assault turns in_combat on', W.log)
   set_target(z, nil)                                -- between targets (its victim fled / died)
   L.expect(near(state(pop).threat_level, 22) and state(pop).in_combat == true, label .. ': between targets it still counts, in_combat stays on', W.log)
   L.expect(W.E.count(z, 'stonehearth:combat:in_combat_changed') == 0, label .. ': a job-less monster is not watched')
   kill(pop, z)
   L.expect(state(pop).in_combat == false, label .. ': dead: in_combat off', W.log)
end

-- A: stock
world(true); load_pf(false)
camp_scenario('A', false)
soldier_dies_scenario('D stock', false)
critter_scenario('E stock', false)
print('A ok (stock: passive camp 40.3 -> in_combat on, tents 0.3 keep it on; D/E stock reproduced)')

-- B-E fixed
world(true); load_pf(false)
local rb = apply_mod(); L.expect(rb == nil, 'B: applied: ' .. tostring(rb), W.log)
camp_scenario('B', true)
L.expect(L.has(W.log, 'engagement by stonehearth:monsters:goblins:goblin (goblins) [non-combat job, not fighting] ignored (threat: stock 40.3, counted 0.0; left out: 2x stonehearth:monsters:goblins:goblin [non-combat job, not fighting], 3x stonehearth:monsters:goblins:goblin_tent [no AI])'), 'B: the worker report is logged as ignored, with what was left out', W.log)
L.expect(L.has(W.log, 'stock threat 0.1 not counted; non-fighters: 1x stonehearth:monsters:goblins:goblin_tent [no AI]'), 'B: the first left-out hostile is logged', W.log)
print('B ok (fixed: passive camp -> threat 0, the report ignored, logged)')
fighting_worker_scenario('C')
print('C ok (a fighting worker counts at once, then drops out; watch removed)')
soldier_dies_scenario('D', true)
print('D ok (stock: tents keep in_combat on after the fight; fixed: off)')
critter_scenario('E', true)
print('E ok (stock: a hunted deer turns it on; fixed: ignored, the soldier still counts)')
zombie_scenario('I')
print("I ok (a monster with the mixin's empty job component counts idle and between targets)")

-- F: log mode
world('log'); load_pf(false)
L.expect(apply_mod() == nil, 'F: applied', W.log)
camp_scenario('F', false)
do   -- no watchers in log mode (stock never recounts on combat state)
   local pop, w = faction(), worker()
   see(pop, w)
   L.expect(W.E.count(w, 'stonehearth:combat:in_combat_changed') == 0, 'F: no watch in log mode')
end
L.expect(L.has(W.log, 'passed on (log only)') and L.has(W.log, 'kept (log only)'), 'F: logs what it would change', W.log)
print('F ok (log mode: stock values, differences logged)')

-- G: off / moved
world(nil); load_pf(false)
local r = apply_mod()
L.expect(r == nil, 'G: applied by default: ' .. tostring(r), W.log)
world(false); load_pf(false)
r = apply_mod()
L.expect(type(r) == 'string' and r:find('off (mods.stonehearth_expanded_bugfix.combat_music_threat = false; default true', 1, true), 'G: off when set to false: ' .. tostring(r))
world(true); load_pf(false)
local moved = W.PF._update_threat_level
W.PF._update_threat_level = assert(loadstring('return function(self) end', '@stonehearth/services/server/population/population_faction.lua'))()
r = apply_mod()
L.expect(type(r) == 'string' and r:find('not the stock one', 1, true), 'G: moved function: ' .. tostring(r))
W.PF._update_threat_level = moved
print('G ok (on by default; off when set to false; stands down on a changed function)')

-- H: ACE's _on_combat_started
world(true); load_pf(true)
local info = debug.getinfo(W.PF._on_combat_started, 'S')
L.expect(info.source:find('ace_population_faction.lua', 1, true) and info.linedefined == 623, 'H: ACE handler mixed in')
world(true); load_pf(true)
camp_scenario('H ace stock', false)
world(true); load_pf(true)
L.expect(apply_mod() == nil, 'H: applied with ACE', W.log)
camp_scenario('H', true)
fighting_worker_scenario('H')
soldier_dies_scenario('H', true)
critter_scenario('H', true)
zombie_scenario('H')
print('H ok (ACE handler: same stock bug, same fixed results)')
print('ALL OK')

-- Offline test for stonehearth_expanded_bugfix animal_despawn (on by default, old-save tagging opt-in; docs\animal_despawn.md; written from the stock files only).
-- Loads the REAL stock files (stonehearth.smod 1.1.0.949): game_master_lib.lua (create_citizens), bait_trap_component.lua
-- (trigger / release), pet_component.lua (convert_to_pet / release_pet), despawn_action.lua and the despawn chain's
-- add_buff_on_expire.lua, once as stock and once patched by stonehearth_expanded_bugfix_server.lua (applied at file load). Engine
-- stand-ins: entities with a buff count per uri, a game clock that expires despawn:after_day after 24 h and then runs the
-- real add_buff_on_expire script, and an idle step that offers the injected despawn action like idle:bored does.
--  A. hunt: an NA rabbit hunt (npc 'animals', from_population 2-3, leash 50) - every member tagged once, same calls as
--     stock otherwise; despawned only after 24 h at an idle moment; held while it has a combat target; other npc players,
--     no ctx, an already tagged animal (hunting_for_all_v2) untouched; stock: never despawns
--  B. trap: a trapping critter caught (stock listener strips its despawn) and freed when the zone goes: stock roams for
--     good, patched despawns at its next idle; a tamed one is not tagged; caught after a load (buff kept): held in the
--     trap, and once tamed the buff is gone (stock: the new pet vanishes at its next idle)
--  C. released pet: stock's own tag and 24 h path unchanged; re-tamed after the 24 h: stock vanishes, patched keeps it
--  D. guard: pasture-tagged animal held; freed pasture animal (player-owned, no tag) and a never-claimed pasture animal
--     still despawn; a non-animal (cy_expedition's returning citizen) despawns as stock
--  E. old saves: report only by default; opt-in tags the untagged hunt party members and free critters, never a wild
--     animal, a trapped critter or a pet; the census counts each kind
--  F. master switch off / one part off / AOC in the mod list / AOC global at required_loaded / moved stock function
--  G1 (in A): a create_camp encounter's citizens for npc 'animals' (care_cats' lost pit rabbit) are not tagged and stay;
--     create_mission / script hunts are still tagged
--  G2 (in D): an animal with a town task requested on it (a hunt mark; the REAL stock task_tracker_component.lua
--     has_any_task) is held until the mark goes; stock despawns it under the mark
-- Usage: luarun.exe <lua dll> animal_despawn_test.lua <extracted stonehearth.smod root> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation = no_camp_skip   create_camp citizens tagged again: must FAIL
--   mutation = no_task_hold   the guard ignores town tasks: must FAIL
local ROOT, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILES = {
   G = 'stonehearth/lib/game_master/game_master_lib.lua',
   B = 'stonehearth/components/trapping/bait_trap_component.lua',
   P = 'stonehearth/components/pet/pet_component.lua',
   D = 'stonehearth/ai/actions/trapping/despawn_action.lua',
   X = 'stonehearth/data/buffs/scripts/add_buff_on_expire.lua',
   T = 'stonehearth/components/task_tracker/task_tracker_component.lua',
}
local SRC = {}
for k, p in pairs(FILES) do SRC[k] = read(ROOT .. '/' .. p) end
local MOD_SRC = read(MOD_PATH)
do
   local pat, rep
   if MUTATION == 'no_camp_skip' then
      pat, rep = " and not ad_camp_member%(ctx%) then", ' then'
   elseif MUTATION == 'no_task_hold' then
      pat, rep = 'if okt and marked then', 'if false then'
   elseif MUTATION then
      error('unknown mutation ' .. MUTATION)
   end
   if pat then
      local n
      MOD_SRC, n = MOD_SRC:gsub(pat, rep)
      assert(n == 1, MUTATION .. ' mutation did not apply (' .. n .. ')')
   end
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local AFTER_DAY, DESPAWN = 'stonehearth:buffs:despawn:after_day', 'stonehearth:buffs:despawn'
local W = { log = {}, trace = {}, cfg = {}, mods = { 'radiant', 'stonehearth' }, now = 0, next_id = 1000, ents = {} }
local function t(s) W.trace[#W.trace + 1] = s end
local function noop() end
local LISTENER = { destroy = noop }

-- Point3 / Cube3 -------------------------------------------------------------------------------------------------------
local P3 = {}
P3.__index = P3
P3.__add = function(a, b) return setmetatable({ x = a.x + b.x, y = a.y + b.y, z = a.z + b.z }, P3) end
P3.__tostring = function(a) return string.format('(%d,%d,%d)', a.x, a.y, a.z) end
local function Point3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end
local function class() local c = {}; c.__index = c; return c end
_G.class = class
local RNG = { n = 0 }
function RNG:get_int(a, b) self.n = self.n + 1; return a + (self.n % (b - a + 1)) end
function RNG:get_real(a, b) return a end
_G._radiant = {
   math = { get_default_rng = function() return RNG end },
   om = { Entity = {}, Mob = { NONE = 0 } },
   csg = { Point3 = setmetatable({ zero = Point3(0, 0, 0) }, { __call = function(_, ...) return Point3(...) end }),
           Cube3 = function(a, b) return { min = a, max = b } end },
}

-- entities -------------------------------------------------------------------------------------------------------------
local ROOT_ENTITY = { id = 1, root = true }
local Ent = {}
Ent.__index = Ent
local function component_stub(e, name)
   if name == 'stonehearth:equipment' then
      local eq = { items = {} }
      function eq:equip_item(item) self.items[item.uri] = item; t('equip ' .. e.id .. ' ' .. item.uri) end
      function eq:unequip_item(uri) local i = self.items[uri]; self.items[uri] = nil; return i end
      function eq:has_item_type(uri) return self.items[uri] end
      return eq
   elseif name == 'mob' then
      return { ct = 1, get_mob_collision_type = function(self) return self.ct end,
               set_mob_collision_type = function(self, c) self.ct = c end,
               get_world_grid_location = function() return e.loc end }
   elseif name == 'stonehearth:leash' then
      return { create_leash = function(_, o, a, b) t('leash ' .. e.id .. ' ' .. tostring(o) .. ' ' .. a) end }
   elseif name == 'render_info' then
      return { set_model_variant = noop, set_scale = noop }
   elseif name == 'stonehearth:pet' then
      local pc = setmetatable({ _entity = e, _sv = {}, __saved_variables = { mark_changed = noop } }, W.Pclass)
      pc._setting_owner = false
      W.Pclass.initialize(pc)
      return pc
   elseif name == 'stonehearth:pet_owner' then
      return { remove_pet = noop, add_pet = noop }
   end
   return { name = name }
end
function Ent:get_id() return self.id end
function Ent:is_valid() return self.valid end
function Ent:get_player_id() return self.player end
function Ent:get_uri() return self.uri end
function Ent:get_debug_text() return '' end
function Ent:set_debug_text() end
function Ent:get_component(name) return self.comps[name] end
function Ent:add_component(name)
   local c = self.comps[name]
   if not c then c = component_stub(self, name); self.comps[name] = c end
   return c
end
local function new_entity(uri, player, opts)
   W.next_id = W.next_id + 1
   local e = setmetatable({ id = W.next_id, uri = uri, player = player or 'animals', buffs = {}, comps = {}, valid = true }, Ent)
   if not (opts and opts.no_ai) then e.comps['stonehearth:ai'] = {} end
   W.ents[e.id] = e
   return e
end
local function buffs(e) return e.buffs end
local function has(e, uri) return (e.buffs[uri] or 0) > 0 end

_G.radiant = {
   class = class,
   log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
           write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = noop },
   assert = function(c, msg) if not c then error(msg, 2) end return c end,
   util = { table_tostring = tostring, get_global_config = function(k, d)
         local v = W.cfg[k:gsub('^mods%.stonehearth_expanded_bugfix%.', '')]
         if v == nil then return d end
         return v
      end },
   resources = { get_mod_list = function() return W.mods end,
                 load_manifest = function(name) return { info = { namespace = name } } end },
   events = { listen = function(obj, ev, a, b)
         if obj == radiant and ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end
         elseif obj == radiant and ev == 'radiant:game_loaded' then W.game_loaded = a end
         return LISTENER
      end, trigger_async = noop },
   effects = { run_effect = function() return { set_finished_cb = noop } end },
   entities = {
      create_entity = function(uri) return new_entity(uri, 'player_1', { no_ai = true }) end,
      get_root_entity = function() return ROOT_ENTITY end,
      get_parent = function(e) return e.parent end,
      get_world_grid_location = function(e) return e.loc end,
      is_owned_by_non_npc = function(e) return e.player == 'player_1' end,
      set_player_id = function(e, p) if type(p) == 'table' then p = 'player_1' end e.player = p end,
      set_entity_name = noop, set_description = noop, set_custom_name = noop,
      get_entity_data = function() return nil end,
      exists = function(e) return e ~= nil and e.valid end,
      add_child = function(parent, e) e.parent = parent; t('add_child ' .. e.id .. ' -> ' .. parent.id) end,
      add_buff = function(e, uri)
         if not (e and e.valid) then return end
         e.buffs[uri] = (e.buffs[uri] or 0) + 1
         if uri == AFTER_DAY and e.buffs[uri] == 1 then e.expire = W.now + 24 end
         t('add_buff ' .. e.id .. ' ' .. uri)
      end,
      has_buff = function(e, uri) return (e.buffs[uri] or 0) > 0 end,
      remove_buff = function(e, uri, all)
         if not (e and e.valid) then return end
         if all == nil then all = true end
         local n = e.buffs[uri] or 0
         if n == 0 then return end
         if all or n == 1 then e.buffs[uri] = nil else e.buffs[uri] = n - 1 end
         if uri == AFTER_DAY and not e.buffs[uri] then e.expire = nil end
         t('remove_buff ' .. e.id .. ' ' .. uri)
      end,
      destroy_entity = function(e) e.valid = false; t('destroy ' .. e.id) end,
   },
   terrain = {
      find_placement_point = function(loc) return loc end,
      place_entity = function(e, loc) e.loc = loc; e.parent = ROOT_ENTITY; t('place ' .. e.id .. ' ' .. tostring(loc)) end,
      find_closest_standable_point_to = function(origin) return origin end,
      get_terrain_component = function() return { get_bounds = function() return { min = Point3(-500, 0, -500), max = Point3(500, 60, 500) } end } end,
      get_entities_in_cube = function()
         local r = {}
         for id, e in pairs(W.ents) do if e.valid and (e.parent or e.loc) then r[id] = e end end
         return r
      end,
   },
}
local TOWN = { remove_pet = noop, add_pet = noop, get_banner = noop }
_G.stonehearth = {
   combat = { set_leash = function(_, e, o, r) t('set_leash ' .. e.id .. ' ' .. r) end,
              get_primary_target = function(_, e) return e.target end },
   town = { get_town = function() return TOWN end },
   population = { get_population = function() return { get_pet_names = function() return nil end } end },
   catalog = { get_catalog_data = function() return { description = 'd' } end },
   calendar = { set_interval = function(_, name, dur, fn) W.interval = { name = name, dur = dur, fn = fn }; return LISTENER end },
   unit_control = { _sv = { unit_controllers = {} } },
}
_G.require = function(name)
   if name == 'lib.i18n.i18n' then return function() return {} end end
   error('not stubbed: require ' .. name)
end

-- loading stock and patched copies ------------------------------------------------------------------------------------
local function load_stock(k, prefix) return assert(loadstring((prefix or '') .. SRC[k], '@' .. FILES[k]))() end
local OnExpire = load_stock('X')
local function apply(opts)
   opts = opts or {}
   W.log, W.cfg, W.required_loaded, W.game_loaded = {}, opts.cfg or { animal_despawn = true }, nil, nil
   -- raid_count_after_load (on by default since 2026-11-22) wraps create_citizens too: off here, this test checks animal_despawn alone
   if W.cfg.raid_count_after_load == nil then W.cfg.raid_count_after_load = false end
   W.mods = opts.mods or { 'radiant', 'stonehearth' }
   local m = { G = load_stock('G', opts.moved == 'G' and '\n'), B = load_stock('B', opts.moved == 'B' and '\n'),
               P = load_stock('P', opts.moved == 'P' and '\n'), D = load_stock('D', opts.moved == 'D' and '\n') }
   m.stock = { cc = m.G.create_citizens, rel = m.B.release, ctp = m.P.convert_to_pet, st = m.D.start_thinking, run = m.D.run }
   radiant.mods = {
      require = function(name)
         if name == 'stonehearth.lib.game_master.game_master_lib' then return m.G end
         if name == 'stonehearth.components.trapping.bait_trap_component' then return m.B end
         if name == 'stonehearth.components.pet.pet_component' then return m.P end
         return nil
      end,
      load_script = function(p) if p == FILES.D then return m.D end error('not stubbed ' .. p) end,
   }
   _G.aoc = nil
   _G.stonehearth_expanded_bugfix = nil
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   m.AD = stonehearth_expanded_bugfix._animal_despawn
   if opts.aoc_global then _G.aoc = {} end
   if W.required_loaded then W.required_loaded() end
   _G.aoc = nil
   W.Pclass = m.P
   return m
end
local function hasl(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function countl(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, msg) if not c then error('FAILED: ' .. msg .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- the 24 h clock (stock buff timer + the real add_buff_on_expire script) and one idle moment (idle:bored)
local function advance(hours)
   W.now = W.now + hours
   for _, e in pairs(W.ents) do
      if e.valid and e.expire and e.expire <= W.now and has(e, AFTER_DAY) then
         e.buffs[AFTER_DAY], e.expire = nil, nil
         local buff = { is_duration_expired = function() return true end,
                        get_json = function() return { buff_added_on_expire = DESPAWN } end }
         OnExpire.on_buff_removed(setmetatable({}, OnExpire), e, buff)
      end
   end
end
local function idle(m, e)
   if not e.valid then return 'gone' end
   if not has(e, DESPAWN) then return 'no despawn action' end
   local inst = setmetatable({}, m.D)
   local ready = false
   local ai = { set_think_output = function() ready = true end,
                execute = function(_, what) if what == 'stonehearth:destroy_entity' then radiant.entities.destroy_entity(e) end end }
   m.D.start_thinking(inst, ai, e, { hold_position = false })
   if not ready then return 'held' end
   m.D.run(inst, ai, e, {})
   return e.valid and 'still here' or 'despawned'
end

local RABBIT_HUNT = { from_population = { role = 'rabbit', location = { x = 0, z = 0 }, min = 2, max = 3, range = 5 },
                      combat_leash_range = 50 }
local function population() return { create_new_citizen = function(_, role) return new_entity('stonehearth:' .. role, 'animals') end } end
local function hunt(m, ctx, info)
   W.trace = {}
   RNG.n = 0
   local members = m.G.create_citizens(population(), info or RABBIT_HUNT, Point3(140, 10, -20), ctx)
   local tr = {}
   for _, s in ipairs(W.trace) do if not s:find('add_buff', 1, true) then tr[#tr + 1] = (s:gsub('%d%d%d%d', 'ID')) end end
   return members, table.concat(tr, ' | ')
end

-- A. hunt animals -----------------------------------------------------------------------------------------------------
local D0 = apply({ cfg = {} })                                       -- no setting: on by default
expect(hasl('animal_despawn: applied at load (hunt applied; trap applied; pet applied; guard applied)')
       and D0.G.create_citizens ~= D0.stock.cc and D0.D.start_thinking ~= D0.stock.st, 'A: applied by default')
local S = apply({ cfg = { animal_despawn = false } })                -- master switch off: the stock functions
expect(hasl('animal_despawn: NOT applied (off (mods.stonehearth_expanded_bugfix.animal_despawn = false; default true))'), 'A: off when set false')
expect(S.G.create_citizens == S.stock.cc and S.B.release == S.stock.rel and S.P.convert_to_pet == S.stock.ctp
       and S.D.start_thinking == S.stock.st and S.D.run == S.stock.run, 'A: off = nothing replaced')
local M = apply()
expect(hasl('animal_despawn: applied at load (hunt applied; trap applied; pet applied; guard applied)'), 'A: all parts applied')
expect(M.G.create_citizens ~= M.stock.cc and M.B.release ~= M.stock.rel and M.P.convert_to_pet ~= M.stock.ctp
       and M.D.start_thinking ~= M.stock.st, 'A: patched')
local CTX_NA = { npc_player_id = 'animals', encounter_name = 'rabbit_hunt' }
for i = 1, 200 do
   local sm, st = hunt(S, CTX_NA)
   local pm, pt = hunt(M, CTX_NA)
   expect(#sm == #pm and #pm >= 2 and #pm <= 3, 'A: same member count (' .. i .. ')')
   expect(st == pt, 'A: same calls as stock besides the tag (' .. i .. ')\n  stock:   ' .. st .. '\n  patched: ' .. pt)
   for j, e in ipairs(pm) do
      expect(e.buffs[AFTER_DAY] == 1 and not has(e, DESPAWN), 'A: member tagged once (' .. i .. ')')
      expect(not has(sm[j], AFTER_DAY), 'A: stock does not tag')
   end
end
expect(countl('animal_despawn: hunt animal') == 1 + math.floor(M.AD.n.hunt / 100) and hasl('; 1 tagged)') and hasl('; 100 tagged)'),
       'A: log 1st and every 100th')
-- 24 h path
local pm = hunt(M, CTX_NA)
local sm = hunt(S, CTX_NA)
advance(23)
expect(idle(M, pm[1]) == 'no despawn action' and pm[1].valid, 'A: alive after 23 h')
advance(1)
expect(has(pm[1], DESPAWN) and not has(pm[1], AFTER_DAY), 'A: after 24 h the stock script adds the plain despawn buff')
pm[1].target = new_entity('stonehearth:archer', 'player_1')
expect(idle(M, pm[1]) == 'held', 'A: held while it has a combat target')
pm[1].target = nil
expect(idle(M, pm[1]) == 'despawned', 'A: despawned at its next idle moment')
expect(idle(M, pm[2]) == 'despawned', 'A: the second one too')
advance(1000)
expect(idle(S, sm[1]) == 'no despawn action' and sm[1].valid, 'A: stock hunt animal stays for good')
-- not tagged: other npc players, no ctx, already tagged
local g = hunt(M, { npc_player_id = 'goblins' })
local n = hunt(M, nil)
expect(not has(g[1], AFTER_DAY) and not has(n[1], AFTER_DAY), 'A: other npc / no ctx untouched')
-- G1: care_cats' (Workshop 2976091472) spawn_lost_pit is "encounter_type": "create_camp" with "npc_player_id": "animals";
-- create_camp_encounter.lua:51 sets ctx.npc_player_id and the arc puts the encounter in ctx.encounter (arc.lua:394), whose
-- saved info holds the type (encounter.lua:153-155). Its rabbit is not tagged; hunts (create_mission, The Hunter's script)
-- still are.
do
   local function enc(etype) return { _sv = { _info = { encounter_type = etype } } } end
   local camp = hunt(M, { npc_player_id = 'animals', encounter_name = 'spawn_lost_pit', encounter = enc('create_camp') })
   local mission = hunt(M, { npc_player_id = 'animals', encounter_name = 'rabbit_hunt', encounter = enc('create_mission') })
   local script = hunt(M, { npc_player_id = 'animals', encounter_name = 'boar_hunt', encounter = enc('script') })
   expect(not has(camp[1], AFTER_DAY) and not has(camp[1], DESPAWN), 'A (G1): create_camp citizens not tagged')
   expect(has(mission[1], AFTER_DAY) and has(script[1], AFTER_DAY), 'A (G1): create_mission / script hunts still tagged')
   advance(100)
   expect(idle(M, camp[1]) == 'no despawn action' and camp[1].valid, 'A (G1): the camp rabbit stays (the mod removes it itself)')
   expect(idle(M, mission[1]) == 'despawned' and idle(M, script[1]) == 'despawned', 'A (G1): the hunt animals go after 24 h')
end
-- an animal that already carries the buff when stock returns it (stock's own game-mode add_buffs override, lines
-- 352-358, run on a tuning file): not added a second time
do
   radiant.resources.load_json = function() return {} end
   stonehearth.game_creation = { get_game_mode_json = function()
      return { monster_tuning_overrides = { default = { add_buffs = { AFTER_DAY } } } }
   end }
   local info = { tuning = 'file(x.json)', from_population = { role = 'deer', min = 1, max = 1 } }
   local s = hunt(S, CTX_NA, info)
   local d = hunt(M, CTX_NA, info)
   expect(s[1].buffs[AFTER_DAY] == 1 and d[1].buffs[AFTER_DAY] == 1, 'A: already tagged by stock: one stack, not two')
   radiant.resources.load_json, stonehearth.game_creation = nil, nil
end
print('A ok')

-- B. trap critters ----------------------------------------------------------------------------------------------------
local function critter() -- TrappingGroundsComponent:_create_critter: player 'critters' + the plain despawn buff
   local c = new_entity('stonehearth:rabbit', 'critters')
   radiant.entities.add_buff(c, DESPAWN)
   radiant.terrain.place_entity(c, Point3(10, 5, 10))
   return c
end
local function trap(m)
   local tr = new_entity('stonehearth:trapper:snare_trap', 'player_1', { no_ai = true })
   tr.loc, tr.parent = Point3(12, 5, 10), ROOT_ENTITY
   local comp = setmetatable({ _entity = tr, _sv = { is_armed = true }, __saved_variables = { mark_changed = noop } }, m.B)
   return tr, comp
end
local function caught(m, c, keep_buff)
   local tr, comp = trap(m)
   comp:trigger(c)                                     -- real stock trigger: child of the trap, snared
   if not keep_buff then radiant.entities.remove_buff(c, DESPAWN, true) end   -- stock trapped-listener (line 549)
   return tr, comp
end
for _, m in ipairs({ S, M }) do
   W.Pclass = m.P
   local c = critter()
   local tr, comp = caught(m, c)
   expect(c.parent == tr and has(c, 'stonehearth:buffs:snared') and not has(c, DESPAWN), 'B: caught, despawn stripped')
   comp:release()                                      -- zone removed (_destroy_traps) / trap killed / re-armed
   expect(c.parent == ROOT_ENTITY and not has(c, 'stonehearth:buffs:snared'), 'B: freed into the world')
   if m == S then
      advance(1000)
      expect(idle(S, c) == 'no despawn action' and c.valid, 'B: stock: a freed critter roams for good')
   else
      expect(has(c, DESPAWN) and c.buffs[DESPAWN] == 1, 'B: patched: tagged at release')
      expect(idle(M, c) == 'despawned', 'B: patched: despawns at its next idle moment')
   end
end
expect(countl('freed from a trap, tagged') == 1, 'B: one log line')
-- tamed (stock _tame_target: convert_to_pet, set_owner, then release): not tagged, stays
do
   W.Pclass = M.P
   local c = critter()
   local tr, comp = caught(M, c)
   local pet = c:add_component('stonehearth:pet')
   pet:convert_to_pet('player_1')
   comp:release()
   expect(c.player == 'player_1' and not has(c, DESPAWN) and not has(c, AFTER_DAY), 'B: tamed: no tag')
   advance(48)
   expect(idle(M, c) == 'no despawn action' and c.valid, 'B: tamed pet stays')
end
-- caught after a save/load: the trapped-listener is gone, the critter keeps its despawn buff
for _, m in ipairs({ S, M }) do
   W.Pclass = m.P
   local c = critter()
   local tr, comp = caught(m, c, true)
   expect(has(c, DESPAWN) and c.parent == tr, 'B: caught after a load keeps the buff')
   if m == M then expect(idle(M, c) == 'held', 'B: patched: held while in the trap') end
   local pet = c:add_component('stonehearth:pet')
   pet:convert_to_pet('player_1')
   comp:release()
   if m == S then
      expect(has(c, DESPAWN) and idle(S, c) == 'despawned', 'B: stock: the new pet vanishes at its next idle')
   else
      expect(not has(c, DESPAWN) and idle(M, c) == 'no despawn action' and c.valid, 'B: patched: buff removed, pet stays')
   end
end
expect(countl('still had a despawn buff; removed') == 1, 'B: pet log line')
print('B ok')

-- C. released pets ----------------------------------------------------------------------------------------------------
for _, m in ipairs({ S, M }) do
   W.Pclass = m.P
   local p = new_entity('stonehearth:pets:collie', 'animals')
   radiant.terrain.place_entity(p, Point3(0, 5, 0))
   local pc = p:add_component('stonehearth:pet')
   pc:convert_to_pet('player_1')
   pc:release_pet()                                    -- the Release command / owner gone
   expect(p.player == 'animals' and has(p, AFTER_DAY), 'C: stock tags a released pet (24 h)')
   advance(24)
   expect(idle(m, p) == 'despawned', 'C: released pet despawns after 24 h (stock and patched)')
   -- released, then re-tamed after the 24 h (the plain buff is there)
   local q = new_entity('stonehearth:pets:kitten', 'animals')
   radiant.terrain.place_entity(q, Point3(0, 5, 0))
   local qc = q:add_component('stonehearth:pet')
   qc:convert_to_pet('player_1')
   qc:release_pet()
   advance(24)
   expect(has(q, DESPAWN), 'C: expired')
   qc:convert_to_pet('player_1')
   if m == S then
      expect(idle(S, q) == 'despawned', 'C: stock: the re-tamed pet vanishes')
   else
      expect(not has(q, DESPAWN) and not has(q, AFTER_DAY) and q.valid, 'C: patched: re-tamed pet keeps nothing, stays')
   end
end
print('C ok')

-- D. guard ------------------------------------------------------------------------------------------------------------
do
   local a = new_entity('stonehearth:sheep', 'player_1')        -- claimed for a pasture after its 24 h (stale buff)
   radiant.terrain.place_entity(a, Point3(3, 5, 3))
   a:add_component('stonehearth:equipment'):equip_item(new_entity('stonehearth:pasture_equipment:tag', 'player_1', { no_ai = true }))
   radiant.entities.add_buff(a, DESPAWN)
   expect(idle(M, a) == 'held', 'D: pasture-tagged animal held')
   local s2 = new_entity('stonehearth:sheep', 'player_1')
   radiant.terrain.place_entity(s2, Point3(3, 5, 3))
   s2:add_component('stonehearth:equipment'):equip_item(new_entity('stonehearth:pasture_equipment:tag', 'player_1', { no_ai = true }))
   radiant.entities.add_buff(s2, DESPAWN)
   expect(idle(S, s2) == 'despawned', 'D: stock: the pasture animal vanishes')
   -- freed from a pasture (stock free_animal: tag gone, player id kept, despawn:after_day) and never-claimed spawn
   local f = new_entity('stonehearth:sheep', 'player_1')
   radiant.terrain.place_entity(f, Point3(3, 5, 3))
   radiant.entities.add_buff(f, AFTER_DAY)
   local u = new_entity('stonehearth:sheep', 'player_1')
   radiant.terrain.place_entity(u, Point3(4, 5, 3))
   radiant.entities.add_buff(u, AFTER_DAY)
   advance(24)
   expect(idle(M, f) == 'despawned' and idle(M, u) == 'despawned', 'D: player-owned animals stock despawns still go')
   -- a non-animal with the plain buff (cy_expedition: citizens returning from an expedition)
   local h = new_entity('stonehearth:humans:male', 'player_1')
   h.comps['stonehearth:job'] = {}
   radiant.terrain.place_entity(h, Point3(0, 5, 0))
   h.target = new_entity('x', 'goblins')
   radiant.entities.add_buff(h, DESPAWN)
   expect(idle(M, h) == 'despawned', 'D: non-animal runs stock unchanged (even with a target)')
   -- carried / mounted: not directly in the world
   local c = new_entity('stonehearth:rabbit', 'animals')
   c.parent, c.loc = new_entity('stonehearth:humans:male', 'player_1', { no_ai = true }), Point3(0, 6, 0)
   radiant.entities.add_buff(c, DESPAWN)
   expect(idle(M, c) == 'held', 'D: not directly in the world: held')
   c.parent = ROOT_ENTITY
   expect(idle(M, c) == 'despawned', 'D: back in the world: despawned')
   -- G2: marked for hunting (ACE's / The Hunter's hunt_entity -> TaskTracker:request_task sets task_player_id); the REAL
   -- stock has_any_task reads it
   local TT = load_stock('T')
   local function marked()
      local r = new_entity('stonehearth:deer', 'animals')
      radiant.terrain.place_entity(r, Point3(20, 5, 20))
      r.comps['stonehearth:task_tracker'] = setmetatable({ _sv = { task_player_id = 'player_1', task_category = 'hunt',
                                                                   task_activity_name = 'hunter:hunt_animal' } }, TT)
      radiant.entities.add_buff(r, DESPAWN)
      return r
   end
   local r, rs = marked(), marked()
   expect(idle(S, rs) == 'despawned', 'D (G2): stock: despawned under the hunt mark')
   expect(idle(M, r) == 'held' and r.valid, 'D (G2): marked for hunting: held')
   r.comps['stonehearth:task_tracker']._sv.task_player_id = nil  -- the mark cancelled or the hunt done (cancel_current_task)
   expect(idle(M, r) == 'despawned', 'D (G2): the mark gone: despawned at its next idle')
end
expect(hasl('not despawned (') and hasl('(1 holds)'), 'D: hold log line')
print('D ok')

-- E. old saves and the census -----------------------------------------------------------------------------------------
local function world_for_old_save()
   W.ents = {}
   local members = {}
   local party = new_entity('stonehearth:prototypes:party', 'animals', { no_ai = true })
   for i = 1, 4 do
      local e = new_entity('stonehearth:deer', 'animals')
      radiant.terrain.place_entity(e, Point3(150 + i, 5, 0))
      members[e.id] = { entity = e }
   end
   local tagged = next(members)
   radiant.entities.add_buff(members[tagged].entity, AFTER_DAY)       -- one already tagged (new save)
   local pc = { each_member = function()
      local id, entry
      return function() id, entry = next(members, id); return id, entry and entry.entity end
   end }
   party.comps['stonehearth:party'] = pc
   stonehearth.unit_control._sv.unit_controllers = { animals = { _sv = { parties = { [1000] = party } } } }
   local wild = {}
   for i = 1, 5 do
      local e = new_entity('stonehearth:rabbit', 'animals')
      radiant.terrain.place_entity(e, Point3(-200 + i, 5, 40))
      wild[#wild + 1] = e
   end
   local free = new_entity('stonehearth:squirrel', 'critters')
   radiant.terrain.place_entity(free, Point3(20, 5, 20))
   local intrap = new_entity('stonehearth:squirrel', 'critters')
   intrap.parent, intrap.loc = new_entity('stonehearth:trapper:snare_trap', 'player_1', { no_ai = true }), Point3(22, 5, 20)
   local pet = new_entity('stonehearth:pets:collie', 'player_1')
   radiant.terrain.place_entity(pet, Point3(0, 5, 0))
   pet:add_component('stonehearth:pet')._sv.is_pet = true
   return members, wild, free, intrap, pet
end
do   -- the old-save cleanup is on by default since 2026-11-22 (user); off (= false) reports only
   local m = apply({ cfg = { animal_despawn_old_saves = false } })
   local members, wild, free, intrap, pet = world_for_old_save()
   W.game_loaded()
   expect(hasl('this save holds 3 untagged hunt animals from before the fix; left alone (off: mods.stonehearth_expanded_bugfix.animal_despawn_old_saves = false; default true)'), 'E: report only when off')
   local n = 0
   for _, entry in pairs(members) do n = n + (has(entry.entity, AFTER_DAY) and 1 or 0) end
   expect(n == 1 and not has(free, DESPAWN), 'E: nothing tagged when off')
end
do
   local m = apply()
   local members, wild, free, intrap, pet = world_for_old_save()
   W.game_loaded()
   expect(hasl('old save: 3 hunt animals tagged (despawn in 24 h), 1 free trap critters tagged'), 'E: tags by default')
   for _, entry in pairs(members) do expect(entry.entity.buffs[AFTER_DAY] == 1, 'E: default: every member tagged once') end
   expect(has(free, DESPAWN) and not has(intrap, DESPAWN) and next(pet.buffs) == nil, 'E: default: free critter tagged, trapped one and pet not')
end
do
   local m = apply({ cfg = { animal_despawn = true, animal_despawn_old_saves = true, animal_despawn_census = 2 } })
   local members, wild, free, intrap, pet = world_for_old_save()
   W.game_loaded()
   expect(hasl('old save: 3 hunt animals tagged (despawn in 24 h), 1 free trap critters tagged'), 'E: opt-in tags')
   for _, entry in pairs(members) do expect(entry.entity.buffs[AFTER_DAY] == 1, 'E: every member tagged once') end
   expect(has(free, DESPAWN) and not has(intrap, DESPAWN), 'E: free critter tagged, trapped one not')
   for _, e in ipairs(wild) do expect(next(e.buffs) == nil, 'E: wild animals untouched') end
   expect(next(pet.buffs) == nil, 'E: pet untouched')
   expect(W.interval and W.interval.dur == '120m', 'E: census every 2 game hours')
   expect(hasl('census: 12 animals with AI in the world: hunt 4 (4 tagged), trap critters 2 (1 tagged, 1 in traps), released pets 0 (0 tagged), other tagged 0, pets 1, wild untagged 5'),
          'E: census counts')
   advance(24)
   for _, entry in pairs(members) do idle(m, entry.entity) end
   idle(m, free)
   W.interval.fn()
   expect(hasl('census: 7 animals with AI in the world: hunt 0 (0 tagged), trap critters 1 (0 tagged, 1 in traps), released pets 0 (0 tagged), other tagged 0, pets 1, wild untagged 5'),
          'E: census after the despawns')
end
print('E ok')

-- F. switches and stand-downs -----------------------------------------------------------------------------------------
do
   local m = apply({ cfg = { animal_despawn = true, animal_despawn_trap = false } })
   expect(hasl('trap off (mods.stonehearth_expanded_bugfix.animal_despawn_trap = false)') and m.B.release == m.stock.rel
          and m.G.create_citizens ~= m.stock.cc, 'F: one part off')
   m = apply({ mods = { 'radiant', 'stonehearth', 'aoc' } })
   expect(hasl('animal_despawn: NOT applied (AOC is installed)') and m.G.create_citizens == m.stock.cc
          and m.D.start_thinking == m.stock.st, 'F: AOC in the mod list')
   m = apply({ aoc_global = true })
   expect(hasl('AOC is installed (not in the mod list at load): every part now passes straight through to stock'),
          'F: AOC global backstop')
   -- the wrappers stay (ACE may have wrapped them) but act as stock: no hunt tag, no trap tag, no pet clean-up, no hold
   W.Pclass = m.P
   local hm = hunt(m, CTX_NA)
   expect(not has(hm[1], AFTER_DAY), 'F: backstop: hunt not tagged')
   local c = critter()
   local tr, comp = caught(m, c)
   comp:release()
   expect(not has(c, DESPAWN), 'F: backstop: freed critter not tagged')
   local q = critter()
   local pc = q:add_component('stonehearth:pet')
   pc:convert_to_pet('player_1')
   expect(has(q, DESPAWN) and idle(m, q) == 'despawned', 'F: backstop: new pet keeps the stock buff and goes as in stock')
   for _, k in ipairs({ 'G', 'B', 'P', 'D' }) do
      m = apply({ moved = k })
      expect(hasl('is not the stock one'), 'F: moved ' .. k .. ' -> refused')
   end
   m = apply({ moved = 'G' })
   expect(m.G.create_citizens == m.stock.cc and m.B.release ~= m.stock.rel, 'F: a moved file only stops its own part')
end
print('F ok')
print('PASS')

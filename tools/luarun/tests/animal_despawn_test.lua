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
--  F. master switch off / one part off / the other mod in the mod list / the other mod global at required_loaded (both: every part in and
--     acting since best-of-2) / moved stock function
--  V. with the other mod in an ACE game: at the first game loop the two mission role classes get ACE's Mission:_create_party back
--     from the other mod's fix (its twin of the hunt part); not without the other mod, without ACE, with the twin absent, with the switch or
--     the hunt part off, with ACE's file moved; another function in a role slot is left
--  G1 (in A): a create_camp encounter's citizens for npc 'animals' (care_cats' lost pit rabbit) are not tagged and stay;
--     create_mission / script hunts are still tagged
--  G2 (in D): an animal with a town task requested on it (a hunt mark; the REAL stock task_tracker_component.lua
--     has_any_task) is held until the mark goes; stock despawns it under the mark
--  L. the Settings toggle (1.1, user 2026-12-04): the master switch is read LIVE by the TAGGING parts. Off at load:
--     every part is put in; hunt / trap pass straight through (S below is that copy: the "stock" side of every tagging
--     expectation of A-B runs through the off wrappers, and its calls match a copy where nothing is put in, R), while the
--     pet clean-up and the guard stay on (review 2026-12-04: B-D check S keeps the animals as patched does, and R, pure
--     stock, is the stock side there); turned off mid-game: no new tags, the pet clean-up and the holds stay, tagged
--     animals keep stock's buff and leave by stock's chain when nothing holds them; tagged while on, then switched off:
--     caught after a load it is held in the trap and once tamed keeps nothing, a hunt animal marked for a hunt is held;
--     on again: tagged again; off at load then on: works without a reload; switch words ("off" / "0" / "on") as the
--     server's rule; unset = the REAL defaults.json (ON); a defaults.json saying false: off; defaults.json unreadable:
--     on; old-save clean-up skipped at a load with the switch off
--  H. (with The Hunter's and Hunter Tweaks' folders) Hunter Tweaks (cy_hunter_changes, the user's own mod) next to ours:
--     the REAL wild_game_spawn_script.lua of The Hunter (its 9 hunts from its own JSON, member counts from the files),
--     the REAL cy_wild_game_spawn.lua / cy_dog_companion.lua and The Hunter's dog_companion_component.lua. With both
--     mods every hunt animal carries ONE despawn:after_day (Hunter Tweaks tags the lists, ours only the lone animals its
--     loop skips: stock register_entities stores a kind with one member as the entity itself); Hunter Tweaks alone (ours
--     switched off, live) leaves those lone animals; The Hunter without Hunter Tweaks: ours tags all; the mod in the list
--     but its function not in the slot: ours as usual; a Workshop path with backslashes: recognised; the hunt part off:
--     nothing taken; a released dog companion gets the base game's (and the mod's) tag, never ours
-- Usage: luarun.exe <lua dll> animal_despawn_test.lua <extracted stonehearth.smod root> <stonehearth_expanded_bugfix_server.lua>
--        [mutation or ""] [<The Hunter>/services/server/game_master/controllers/scripts/wild_game_spawn_script.lua
--        <Hunter Tweaks>/manifest.json]   (H runs only with those two)
--   mutation = no_camp_skip   create_camp citizens tagged again: must FAIL
--   mutation = no_task_hold   the guard ignores town tasks: must FAIL
--   mutation = no_live_read   the wrappers ignore the switch after load (AD.active = AD.on): must FAIL
--   mutation = off_at_load    the old load-time switch (off at load = nothing put in): must FAIL
--   mutation = default_ignored  defaults.json not read (the default is always on): must FAIL
--   mutation = old_save_ungated  the old-save clean-up runs with the switch off: must FAIL
--   mutation = pet_gated      the pet clean-up reads the switch again (off: a tagged new pet keeps its buff): must FAIL
--   mutation = guard_gated    the guard reads the switch again (off: no holds for tagged animals): must FAIL
--   mutation = v502_any       the first-loop take replaces any non-ACE function, not only the twin's: must FAIL
--   mutation = v502_unswitched  the take ignores the master switch: must FAIL
--   mutation = v502_no_ace    the take runs without ACE too: must FAIL
--   mutation = cy_double      with Hunter Tweaks ours tags inside The Hunter's spawn too (two tags): must FAIL
--   mutation = cy_no_leftover with Hunter Tweaks ours does not tag the animals it leaves untagged: must FAIL
--   mutation = cy_any_fn      the first-loop take wraps any function in The Hunter's slot, not only Hunter Tweaks': must FAIL
local ROOT, MOD_PATH, MUTATION, HUNTER_SPAWN_PATH, CY_MANIFEST_PATH = arg[1], arg[2], arg[3], arg[4], arg[5]
if MUTATION == '' then MUTATION = nil end
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
-- the REAL package defaults next to the mod (baked as stonehearth/stonehearth_expanded/defaults.json)
local DEFAULTS_PATH = MOD_PATH:gsub('[^/\\]+$', 'defaults.json')
local FILE_DEFAULT = (read(DEFAULTS_PATH):match('"animal_despawn"%s*:%s*(%a+)'))
assert(FILE_DEFAULT == 'true' or FILE_DEFAULT == 'false', 'defaults.json: no animal_despawn boolean')
FILE_DEFAULT = FILE_DEFAULT == 'true'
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
   elseif MUTATION == 'no_live_read' then
      pat, rep = "return AD.on and config%('animal_despawn', AD.default%) == true", 'return AD.on'
   elseif MUTATION == 'off_at_load' then
      pat, rep = '   AD.default, AD.default_src = AD.read_default%(%)\n',
                 "   AD.default, AD.default_src = AD.read_default()\n   if config('animal_despawn', AD.default) ~= true then return 'off' end\n"
   elseif MUTATION == 'default_ignored' then
      pat, rep = "return d.animal_despawn, 'defaults.json'", "return true, 'defaults.json'"
   elseif MUTATION == 'old_save_ungated' then
      pat, rep = '      if AD.active%(%) then\n         AD.on_game_loaded%(%)', '      if true then\n         AD.on_game_loaded()'
   elseif MUTATION == 'pet_gated' then
      pat, rep = 'if AD.on and e and e:is_valid%(%) and ad_tagged%(e%) then', 'if AD.active() and e and e:is_valid() and ad_tagged(e) then'
   elseif MUTATION == 'guard_gated' then
      pat, rep = 'if AD.on and entity and entity:is_valid%(%) and ad_is_animal%(entity%) then',
                 'if AD.active() and entity and entity:is_valid() and ad_is_animal(entity) then'
   elseif MUTATION == 'v502_any' then
      pat, rep = "if PAIRS.holds%(fn, 'v502_huntleave.lua'%) then", 'if fn ~= base then'
   elseif MUTATION == 'v502_unswitched' then
      pat, rep = '   if not AD.active%(%) then\n      return \'switched off', "   if false then\n      return 'switched off"
   elseif MUTATION == 'v502_no_ace' then
      pat, rep = "   if rawget%(_G, 'stonehearth_ace'%) == nil then\n      return 'with the other mod, no ACE", "   if false then\n      return 'with the other mod, no ACE"
   elseif MUTATION == 'cy_double' then
      pat, rep = 'if cy and cy%.ctx == ctx then', 'if false then'
   elseif MUTATION == 'cy_no_leftover' then
      pat, rep = 'radiant%.entities%.add_buff%(e, AD%.AFTER_DAY%)\n               ours = ours %+ 1', 'ours = ours + 1'
   elseif MUTATION == 'cy_any_fn' then
      pat, rep = 'if not AD%.cy_holds%(cy_fn%) then', "if type(cy_fn) ~= 'function' then"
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
function RNG:get_int(a, b)
   if self.force == 'min' then return a elseif self.force == 'max' then return b end   -- H: a hunt's smallest / largest party
   self.n = self.n + 1; return a + (self.n % (b - a + 1))
end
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
   on_game_loop_once = function(name, fn) W.loops[#W.loops + 1] = { name = name, fn = fn }; return LISTENER end,
   util = { table_tostring = tostring, get_global_config = function(k, d)
         local v = W.cfg[k:gsub('^mods%.stonehearth_expanded_bugfix%.', '')]
         if v == nil then return d end
         return v
      end,
      is_a = function(v) return type(v) == 'userdata' end,   -- (H: register_entities' Entity check; H's entities are userdata)
      get_config = function() return nil end },
   mixin = function(cls, mixin) for k, v in pairs(mixin) do if type(v) == 'function' then cls[k] = v end end end,   -- radiant/lib/util.lua
   math = { round = function(x) return math.floor(x + 0.5) end },
   bind = function(obj, name) return function(...) return obj[name](obj, ...) end end,
   resources = { get_mod_list = function() return W.mods end,
                 load_manifest = function(name) return { info = { namespace = name } } end,
                 -- the package defaults (the REAL file's value unless a test says otherwise); any other path: {}
                 load_json = function(path)
                    if path ~= 'stonehearth/stonehearth_expanded/defaults.json' then return {} end
                    W.defaults_read = (W.defaults_read or 0) + 1
                    if W.defaults == 'unreadable' then error('invalid file path ' .. path) end
                    if W.defaults ~= nil then return { animal_despawn = W.defaults } end
                    return { animal_despawn = FILE_DEFAULT, unreachable_storage_warning = false, kite_finish = false }
                 end },
   events = { listen = function(obj, ev, a, b)
         -- (obj: radiant, or the copy's own radiant, a proxy of it: see apply)
         local is_radiant = obj == radiant or (type(obj) == 'table' and rawget(obj, 'util') ~= nil and obj.events == radiant.events)
         if is_radiant and ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end
         elseif is_radiant and ev == 'radiant:game_loaded' then W.game_loaded = a end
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
   calendar = { set_interval = function(_, name, dur, fn) W.interval = { name = name, dur = dur, fn = fn }; return LISTENER end,
                -- T: the generator's spawn timer (the delay it was booked with)
                set_persistent_timer = function(_, name, delay, cb)
                   return { name = name, delay = delay, cb = cb, destroy = function(self) self.dead = true end }
                end,
                _debug_format_time = function() return '' end, _debug_format_date = function() return '' end },
   unit_control = { _sv = { unit_controllers = {} } },
}
_G.require = function(name)
   if name == 'lib.i18n.i18n' then return function() return {} end end
   error('not stubbed: require ' .. name)
end

-- loading stock and patched copies ------------------------------------------------------------------------------------
local function load_stock(k, prefix) return assert(loadstring((prefix or '') .. SRC[k], '@' .. FILES[k]))() end
local OnExpire = load_stock('X')
-- a function defined at ACE's mission.lua 186-235 (moved: one line lower), and one from a chunk named like the other mod's file
local function mission_fn(moved)
   local pad = string.rep('\n', moved and 186 or 185)
   return assert(loadstring(pad .. 'return function(self, ctx, info)' .. string.rep('\n', 49) .. 'return "ace" end',
         '@stonehearth_ace/services/server/game_master/controllers/missions/mission.lua'))()
end
local V502_FN = assert(loadstring('return function(self, ctx, info) return "v502" end', '@C:/w/253250/3783969029/aoc/patches/v502_huntleave.lua'))()
local OTHER_TWIN_FN = assert(loadstring('return function(self, ctx, info) return "other" end', '@C:/w/253250/3783969029/aoc/patches/v999_other.lua'))()
-- the first-game-loop callbacks of animal_despawn (with the other mod); stonehearth_ace (ACE) present while they run
local function run_ad_loops(ace)
   if ace then _G.stonehearth_ace = {} end
   for _, l in ipairs(W.loops) do
      if l.name:find('animal_despawn', 1, true) then l.fn() end
   end
   _G.stonehearth_ace = nil
end
local function apply(opts)
   opts = opts or {}
   W.log, W.cfg, W.required_loaded, W.game_loaded = {}, opts.cfg or { animal_despawn = true }, nil, nil
   W.defaults, W.defaults_read = opts.defaults, 0
   -- raid_count_after_load (on by default since 2026-11-22) wraps create_citizens too: off here, this test checks animal_despawn alone
   if W.cfg.raid_count_after_load == nil then W.cfg.raid_count_after_load = false end
   W.mods = opts.mods or { 'radiant', 'stonehearth' }
   local m = { G = load_stock('G', opts.moved == 'G' and '\n'), B = load_stock('B', opts.moved == 'B' and '\n'),
               P = load_stock('P', opts.moved == 'P' and '\n'), D = load_stock('D', opts.moved == 'D' and '\n') }
   m.stock = { cc = m.G.create_citizens, rel = m.B.release, ctp = m.P.convert_to_pet, st = m.D.start_thinking, run = m.D.run }
   -- V (best-of-2 (b)): ACE's Mission:_create_party (a stand-in at ACE's span) and the two role classes that copied
   -- it; opts.v502: the other mod's fix holds both role slots (a stand-in from a chunk named like the other mod's patch file, nothing of
   -- the other mod's code); opts.raid_fn: another function in raid_crops_mission's slot
   m.Mission = { _create_party = mission_fn(opts.mission_moved) }
   local role_fn = opts.v502 and V502_FN or m.Mission._create_party
   m.Spawn = { _create_party = role_fn }
   m.Raid = { _create_party = opts.raid_fn or role_fn }
   local MIS = 'stonehearth.services.server.game_master.controllers.missions.'
   W.loops = {}
   radiant.mods = {
      require = function(name)
         if name == 'stonehearth.lib.game_master.game_master_lib' then return m.G end
         if name == 'stonehearth.components.trapping.bait_trap_component' then return m.B end
         if name == 'stonehearth.components.pet.pet_component' then return m.P end
         if name == MIS .. 'mission' then return m.Mission end
         if name == MIS .. 'spawn_enemies_mission' then return m.Spawn end
         if name == MIS .. 'raid_crops_mission' then return m.Raid end
         return nil
      end,
      load_script = function(p) if p == FILES.D then return m.D end error('not stubbed ' .. p) end,
   }
   _G.aoc = nil
   _G.stonehearth_expanded_bugfix = nil
   -- each copy reads its OWN settings (m.cfg; the master switch is read live, so S (off) and M (on) must not share one
   -- user_settings table): the copy runs in an environment whose radiant.util.get_global_config reads m.cfg
   local cfg = W.cfg
   m.cfg = cfg
   local util = setmetatable({ get_global_config = function(k, d)
      local v = cfg[k:gsub('^mods%.stonehearth_expanded_bugfix%.', '')]
      if v == nil then return d end
      return v
   end }, { __index = radiant.util })
   local env = setmetatable({ radiant = setmetatable({ util = util }, { __index = radiant }) }, { __index = _G })
   local chunk = assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))
   setfenv(chunk, env)
   chunk()
   m.AD = env.stonehearth_expanded_bugfix._animal_despawn
   if opts.other_global then _G.aoc = {} end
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
local function hunt(m, ctx, info, keep_buffs)
   W.trace = {}
   RNG.n = 0
   local members = m.G.create_citizens(population(), info or RABBIT_HUNT, Point3(140, 10, -20), ctx)
   local tr = {}
   for _, s in ipairs(W.trace) do if keep_buffs or not s:find('add_buff', 1, true) then tr[#tr + 1] = (s:gsub('%d%d%d%d', 'ID')) end end
   return members, table.concat(tr, ' | ')
end

-- A. hunt animals -----------------------------------------------------------------------------------------------------
expect(FILE_DEFAULT == true, 'A: defaults.json animal_despawn is true (ON: the behaviour since 2026-11-22, user; the Settings row\'s default)')
local D0 = apply({ cfg = {} })                                       -- no setting: on by default (defaults.json)
expect(hasl('animal_despawn: applied at load (hunt applied; trap applied; pet applied; guard applied); switch on')
       and D0.G.create_citizens ~= D0.stock.cc and D0.D.start_thinking ~= D0.stock.st and D0.AD.active(), 'A: applied and on by default')
-- R: nothing put in (every part switched off): the pure stock functions, the reference for S. (Until best-of-2 R was
-- "the other mod in the mod list"; with the other mod every part goes in now, see F and V.)
local R = apply({ cfg = { animal_despawn = true, animal_despawn_hunt = false, animal_despawn_trap = false,
                          animal_despawn_pet = false, animal_despawn_guard = false } })
expect(R.G.create_citizens == R.stock.cc and R.B.release == R.stock.rel and R.P.convert_to_pet == R.stock.ctp
       and R.D.start_thinking == R.stock.st and R.D.run == R.stock.run, 'A: R = the stock functions')
-- S: master switch off at load (the Settings toggle, read live): every part is put in; hunt and trap pass straight
-- through. S is the "stock" side of the tagging comparisons below (A, B's release), so they check that off tags as
-- stock does. The pet clean-up and the guard stay on with the switch off (review 2026-12-04): there (B after a load,
-- C, D) R is the stock side and S must keep the animal as M does.
local S = apply({ cfg = { animal_despawn = false } })
expect(hasl('animal_despawn: applied at load (hunt applied; trap applied; pet applied; guard applied); switch off (no new tags and no old-save clean-up until it is turned on; the pet clean-up and the guard stay on for animals already tagged)'),
       'A: off at load: put in, switched off')
expect(S.G.create_citizens ~= S.stock.cc and S.B.release ~= S.stock.rel and S.P.convert_to_pet ~= S.stock.ctp
       and S.D.start_thinking ~= S.stock.st and S.D.run ~= S.stock.run and not S.AD.active(), 'A: off at load: the wrappers are in, inactive')
local M = apply()
expect(hasl('animal_despawn: applied at load (hunt applied; trap applied; pet applied; guard applied); switch on'), 'A: all parts applied')
expect(M.G.create_citizens ~= M.stock.cc and M.B.release ~= M.stock.rel and M.P.convert_to_pet ~= M.stock.ctp
       and M.D.start_thinking ~= M.stock.st, 'A: patched')
local CTX_NA = { npc_player_id = 'animals', encounter_name = 'rabbit_hunt' }
for i = 1, 50 do   -- off: exactly stock's calls, buffs included
   local rm, rt = hunt(R, CTX_NA, nil, true)
   local sm, st = hunt(S, CTX_NA, nil, true)
   expect(#rm == #sm and rt == st, 'A: switched off = the same calls as stock, buffs included (' .. i .. ')\n  stock: ' .. rt .. '\n  off:   ' .. st)
end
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
   local real_load_json = radiant.resources.load_json
   radiant.resources.load_json = function() return {} end
   stonehearth.game_creation = { get_game_mode_json = function()
      return { monster_tuning_overrides = { default = { add_buffs = { AFTER_DAY } } } }
   end }
   local info = { tuning = 'file(x.json)', from_population = { role = 'deer', min = 1, max = 1 } }
   local s = hunt(S, CTX_NA, info)
   local d = hunt(M, CTX_NA, info)
   expect(s[1].buffs[AFTER_DAY] == 1 and d[1].buffs[AFTER_DAY] == 1, 'A: already tagged by stock: one stack, not two')
   radiant.resources.load_json, stonehearth.game_creation = real_load_json, nil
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
-- caught after a save/load: the trapped-listener is gone, the critter keeps its despawn buff (R: stock; S: switched
-- off, the pet clean-up and the guard still on; M: on)
for _, m in ipairs({ R, S, M }) do
   W.Pclass = m.P
   local c = critter()
   local tr, comp = caught(m, c, true)
   local who = m == R and 'stock' or m == S and 'switched off' or 'patched'
   expect(has(c, DESPAWN) and c.parent == tr, 'B: caught after a load keeps the buff')
   if m ~= R then expect(idle(m, c) == 'held', 'B: ' .. who .. ': held while in the trap') end
   local pet = c:add_component('stonehearth:pet')
   pet:convert_to_pet('player_1')
   comp:release()
   if m == R then
      expect(has(c, DESPAWN) and idle(R, c) == 'despawned', 'B: stock: the new pet vanishes at its next idle')
   else
      expect(not has(c, DESPAWN) and idle(m, c) == 'no despawn action' and c.valid, 'B: ' .. who .. ': buff removed, pet stays')
   end
end
expect(countl('still had a despawn buff; removed') == 2, 'B: pet log line (switched off and patched: one each)')
print('B ok')

-- C. released pets (R: stock; S: switched off, the pet clean-up still on; M: on) ------------------------------------
for _, m in ipairs({ R, S, M }) do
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
   if m == R then
      expect(idle(R, q) == 'despawned', 'C: stock: the re-tamed pet vanishes')
   else
      expect(not has(q, DESPAWN) and not has(q, AFTER_DAY) and q.valid,
             'C: ' .. (m == S and 'switched off' or 'patched') .. ': re-tamed pet keeps nothing, stays')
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
   expect(idle(R, s2) == 'despawned', 'D: stock: the pasture animal vanishes')
   local s3 = new_entity('stonehearth:sheep', 'player_1')
   radiant.terrain.place_entity(s3, Point3(3, 5, 3))
   s3:add_component('stonehearth:equipment'):equip_item(new_entity('stonehearth:pasture_equipment:tag', 'player_1', { no_ai = true }))
   radiant.entities.add_buff(s3, DESPAWN)
   expect(idle(S, s3) == 'held' and s3.valid, 'D: switched off: the guard still holds the pasture animal')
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
   local r, rs, ro = marked(), marked(), marked()
   expect(idle(R, rs) == 'despawned', 'D (G2): stock: despawned under the hunt mark')
   expect(idle(S, ro) == 'held' and ro.valid, 'D (G2): switched off: still held under the hunt mark')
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
   local m = apply({ cfg = { animal_despawn = true, animal_despawn_old_saves = false } })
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
   -- best-of-2 (b): with the other mod (in the mod list at load, or its global only at required_loaded) every part goes in and
   -- acts: the other mod has no twin of the trap / pet / guard parts, and its twin of the hunt part (the twin, ACE missions only) is
   -- taken out at the first game loop (V below). No "another mod is installed" stand-down, no backstop.
   m = apply({ mods = { 'radiant', 'stonehearth', 'aoc' } })
   expect(hasl('animal_despawn: applied at load (hunt applied; trap applied; pet applied; guard applied); switch on')
          and m.G.create_citizens ~= m.stock.cc and m.D.start_thinking ~= m.stock.st and not hasl('another mod is installed'),
          'F: the other mod in the mod list: applied')
   m = apply({ other_global = true })
   expect(hasl('animal_despawn: applied at load') and not hasl('passes straight through') and m.AD.active(),
          'F: the other mod global at required_loaded: applied, no backstop')
   W.Pclass = m.P
   local hm = hunt(m, CTX_NA)
   expect(has(hm[1], AFTER_DAY), 'F: with the other mod: hunt animal tagged')
   local c = critter()
   local tr, comp = caught(m, c)
   comp:release()
   expect(has(c, DESPAWN), 'F: with the other mod: freed critter tagged')
   local q = critter()
   local pc = q:add_component('stonehearth:pet')
   pc:convert_to_pet('player_1')
   expect(not has(q, DESPAWN) and idle(m, q) == 'no despawn action', 'F: with the other mod: a new pet drops the despawn buff')
   for _, k in ipairs({ 'G', 'B', 'P', 'D' }) do
      m = apply({ moved = k })
      expect(hasl('is not the stock one'), 'F: moved ' .. k .. ' -> refused')
   end
   m = apply({ moved = 'G' })
   expect(m.G.create_citizens == m.stock.cc and m.B.release ~= m.stock.rel, 'F: a moved file only stops its own part')
end
print('F ok')

-- V. The other mod's fix (best-of-2 (b)): at the first game loop, in an ACE game with the other mod, the two mission role classes get
-- ACE's own Mission:_create_party back where the twin's function holds them; nothing else is touched -------------------
do
   local OTHER_MODS = { 'radiant', 'stonehearth', 'aoc' }
   local function v_loops() local n = 0 for _, l in ipairs(W.loops) do if l.name:find('animal_despawn', 1, true) then n = n + 1 end end return n end
   -- V1: ACE + the other mod, the twin in both role slots: taken back, ours tags those hunts
   local m = apply({ mods = OTHER_MODS, v502 = true })
   expect(v_loops() == 1 and m.Spawn._create_party == V502_FN, 'V1: one first-loop callback, the twin still in place before it')
   run_ad_loops(true)
   expect(m.Spawn._create_party == m.Mission._create_party and m.Raid._create_party == m.Mission._create_party
          and hasl('animal_despawn: with the other mod: ours took Mission:_create_party back from the other mod\'s fix (v502_huntleave.lua) on spawn_enemies_mission, raid_crops_mission'),
          'V1: ACE + the other mod: both role slots get ACE\'s Mission:_create_party back, logged')
   expect(has(hunt(m, CTX_NA)[1], AFTER_DAY), 'V1: hunt animals still tagged by ours')
   -- V2: the same with the other mod's global only at required_loaded
   m = apply({ other_global = true, v502 = true })
   run_ad_loops(true)
   expect(m.Spawn._create_party == m.Mission._create_party and m.Raid._create_party == m.Mission._create_party, 'V2: the other mod global only: taken back too')
   -- V3: no other mod: no first-loop callback, the slots are not read
   m = apply({ v502 = true })
   expect(v_loops() == 0, 'V3: no other mod: no first-loop callback')
   -- V4: the other mod without ACE (the twin is ACE only): nothing taken
   m = apply({ mods = OTHER_MODS, v502 = true })
   run_ad_loops(false)
   expect(m.Spawn._create_party == V502_FN and hasl('animal_despawn: with the other mod, no ACE: the other mod\'s fix is ACE only, nothing to take'),
          'V4: the other mod, no ACE: left alone')
   -- V5: the twin off or skipped: ACE's own function in the slots: nothing to take
   m = apply({ mods = OTHER_MODS })
   run_ad_loops(true)
   expect(m.Spawn._create_party == m.Mission._create_party and hasl('the other mod\'s fix does not hold Mission:_create_party (off or skipped): nothing to take'),
          'V5: the twin not there: nothing to take')
   -- V6: the master switch off at the first game loop: the twin stays
   m = apply({ mods = OTHER_MODS, v502 = true })
   m.cfg.animal_despawn = false
   run_ad_loops(true)
   expect(m.Spawn._create_party == V502_FN and m.Raid._create_party == V502_FN and hasl('the other mod\'s fix left in place (switched off'),
          'V6: switch off at the first game loop: the twin stays')
   -- V7: the hunt part off: the twin stays
   m = apply({ mods = OTHER_MODS, v502 = true, cfg = { animal_despawn = true, animal_despawn_hunt = false } })
   run_ad_loops(true)
   expect(m.Spawn._create_party == V502_FN and hasl('the other mod\'s fix left in place (the hunt part is not in'), 'V7: hunt part off: the twin stays')
   -- V8: Mission:_create_party not ACE's span: the twin stays
   m = apply({ mods = OTHER_MODS, v502 = true, mission_moved = true })
   run_ad_loops(true)
   expect(m.Spawn._create_party == V502_FN and hasl('is not ACE\'s'), 'V8: moved ACE file: the twin stays')
   -- V9: another file of the other mod in one role slot: that slot is left, the other taken
   m = apply({ mods = OTHER_MODS, v502 = true, raid_fn = OTHER_TWIN_FN })
   run_ad_loops(true)
   expect(m.Spawn._create_party == m.Mission._create_party and m.Raid._create_party == OTHER_TWIN_FN
          and hasl('raid_crops_mission:_create_party is neither ACE\'s nor the other mod\'s fix (left as it is)'),
          'V9: another function in one slot: only the twin\'s slot taken')
end
print('V ok')

-- L. the Settings toggle: read live ------------------------------------------------------------------------------------
local function pasture_animal()   -- a pasture-tagged animal with a stale despawn buff (the guard holds it)
   local a = new_entity('stonehearth:sheep', 'player_1')
   radiant.terrain.place_entity(a, Point3(3, 5, 3))
   a:add_component('stonehearth:equipment'):equip_item(new_entity('stonehearth:pasture_equipment:tag', 'player_1', { no_ai = true }))
   radiant.entities.add_buff(a, DESPAWN)
   return a
end
local function freed_critter(m)
   W.Pclass = m.P
   local c = critter()
   local tr, comp = caught(m, c)
   comp:release()
   return c
end
local function retamed(m)   -- a critter caught after a load (buff kept), then tamed
   W.Pclass = m.P
   local c = critter()
   local tr, comp = caught(m, c, true)
   c:add_component('stonehearth:pet'):convert_to_pet('player_1')
   comp:release()
   return c
end
do
   local L = apply()
   expect(L.AD.active(), 'L: on')
   local before = hunt(L, CTX_NA)                        -- tagged while on
   expect(has(before[1], AFTER_DAY), 'L: on: tagged')
   local tc = freed_critter(L)                           -- a freed critter tagged while on
   expect(has(tc, DESPAWN), 'L: on: a freed critter is tagged')
   -- turned off mid-game (the Settings page's OK writes the key; nothing reloads)
   L.cfg.animal_despawn = false
   expect(not L.AD.active(), 'L: off: inactive at once')
   local h = hunt(L, CTX_NA)
   expect(not has(h[1], AFTER_DAY) and not has(h[1], DESPAWN), 'L: off: a new hunt animal is not tagged')
   local c = freed_critter(L)
   expect(not has(c, DESPAWN), 'L: off: a freed critter is not tagged')
   local q = retamed(L)
   expect(not has(q, DESPAWN) and idle(L, q) == 'no despawn action' and q.valid, 'L: off: the pet clean-up stays (the new pet keeps nothing)')
   local a = pasture_animal()
   local held0 = L.AD.n.held
   expect(idle(L, a) == 'held' and a.valid and L.AD.n.held == held0 + 1, 'L: off: the guard still holds (the pasture animal stays)')
   -- review 2026-12-04: tagged while on, then switched off. The critter tagged at its release is caught after a load
   -- (the trapped-listener gone: it keeps OUR buff): held in the trap, and once tamed it keeps nothing and stays
   do
      local tr, comp = caught(L, tc, true)
      expect(has(tc, DESPAWN) and tc.parent == tr and idle(L, tc) == 'held', 'L: tagged, then off: held while in the trap')
      tc:add_component('stonehearth:pet'):convert_to_pet('player_1')
      comp:release()
      expect(not has(tc, DESPAWN) and not has(tc, AFTER_DAY) and idle(L, tc) == 'no despawn action' and tc.valid,
             'L: tagged, then off: tamed, it keeps nothing and stays')
   end
   advance(24)
   -- the hunt animal tagged while on, marked for a hunt after its 24 h (switch off): held until the mark goes
   expect(has(before[2], DESPAWN), 'L: tagged, then off: the 24 h ran out (plain despawn buff)')
   before[2].comps['stonehearth:task_tracker'] = setmetatable({ _sv = { task_player_id = 'player_1', task_category = 'hunt',
                                                                         task_activity_name = 'hunter:hunt_animal' } }, load_stock('T'))
   expect(idle(L, before[2]) == 'held' and before[2].valid, 'L: tagged, then off: marked for a hunt: held')
   before[2].comps['stonehearth:task_tracker']._sv.task_player_id = nil
   expect(idle(L, before[2]) == 'despawned', 'L: tagged, then off: the mark gone: leaves by stock\'s chain')
   expect(has(before[1], DESPAWN) and idle(L, before[1]) == 'despawned', 'L: off: an animal tagged before still leaves by stock\'s chain')
   -- on again
   L.cfg.animal_despawn = true
   h = hunt(L, CTX_NA)
   expect(has(h[1], AFTER_DAY), 'L: on again: tagged')
   c = freed_critter(L)
   expect(has(c, DESPAWN), 'L: on again: a freed critter is tagged')
   q = retamed(L)
   expect(not has(q, DESPAWN) and q.valid, 'L: on again: the new pet keeps nothing')
   a = pasture_animal()
   expect(idle(L, a) == 'held' and a.valid, 'L: on again: the pasture animal is held')
end
do   -- off at load, turned on in the game: works without a reload
   local O = apply({ cfg = { animal_despawn = false } })
   expect(not has(hunt(O, CTX_NA)[1], AFTER_DAY), 'L: off at load: not tagged')
   O.cfg.animal_despawn = true
   expect(has(hunt(O, CTX_NA)[1], AFTER_DAY), 'L: off at load, then on: tagged without a reload')
   local a = pasture_animal()
   expect(idle(O, a) == 'held', 'L: off at load, then on: the guard holds')
end
do   -- the server's switch words (user_settings.json written by hand): off / on, anything else = the default (logged once)
   local m = apply({ cfg = { animal_despawn = false } })
   for _, v in ipairs({ 'off', '0', 0, 'false', ' Off ' }) do
      m.cfg.animal_despawn = v
      expect(not m.AD.active() and not has(hunt(m, CTX_NA)[1], AFTER_DAY), 'L: ' .. string.format('%q', tostring(v)) .. ' is off')
   end
   for _, v in ipairs({ 'on', '1', 1, 'true', true }) do
      m.cfg.animal_despawn = v
      expect(m.AD.active() and has(hunt(m, CTX_NA)[1], AFTER_DAY), 'L: ' .. string.format('%q', tostring(v)) .. ' is on')
   end
   m.cfg.animal_despawn = 'maybe'
   expect(m.AD.active() == FILE_DEFAULT and countl('setting mods.stonehearth_expanded_bugfix.animal_despawn = maybe is not a switch value') == 1,
          'L: a word that is no switch value: the default, logged')
   m.AD.active()
   expect(countl('animal_despawn = maybe is not') == 1, 'L: logged once')
end
do   -- unset: the package default from defaults.json (read once, at load)
   local m = apply({ cfg = {} })
   expect(W.defaults_read >= 1 and m.AD.default == FILE_DEFAULT and m.AD.default_src == 'defaults.json'
          and hasl('unset: ' .. tostring(FILE_DEFAULT) .. ', defaults.json)'), 'L: unset = the REAL defaults.json, named in the log')
   expect(has(hunt(m, CTX_NA)[1], AFTER_DAY) == FILE_DEFAULT, 'L: unset: tagged as defaults.json says')
   m = apply({ cfg = {}, defaults = false })              -- a package that ships it off
   expect(not m.AD.active() and not has(hunt(m, CTX_NA)[1], AFTER_DAY), 'L: defaults.json false, unset: off')
   m.cfg.animal_despawn = true
   expect(has(hunt(m, CTX_NA)[1], AFTER_DAY), 'L: defaults.json false, saved true: on (the player\'s choice wins)')
   m = apply({ cfg = {}, defaults = 'unreadable' })
   expect(m.AD.active() and has(hunt(m, CTX_NA)[1], AFTER_DAY) and hasl('unset: true, defaults.json not readable: on)'),
          'L: defaults.json unreadable: on (the default since 2026-11-22), logged')
end
do   -- old saves: no clean-up at a load with the switch off; on: as before
   local m = apply({ cfg = { animal_despawn = false } })
   local members, wild, free = world_for_old_save()
   W.game_loaded()
   local n = 0
   for _, entry in pairs(members) do n = n + (has(entry.entity, AFTER_DAY) and 1 or 0) end
   expect(n == 1 and not has(free, DESPAWN) and hasl('animal_despawn: switched off (Settings > Gameplay); no old-save clean-up at this load')
          and not hasl('old save:'), 'L: switched off at load: no old-save clean-up')
end
print('L ok')

-- H needs The Hunter's and Hunter Tweaks' folders --------------------------------------------------------------------
if not (HUNTER_SPAWN_PATH and CY_MANIFEST_PATH) then
   print('H skipped (no Hunter / Hunter Tweaks folders given)')
   print('PASS')
   return
end
-- a small JSON reader for the mods' data files (objects, arrays, strings, numbers, true / false / null)
local function json_decode(s)
   local pos = 1
   local function ws() pos = s:find('[^ \t\r\n]', pos) or #s + 1 end
   local function str()
      local out, i = {}, pos + 1
      while true do
         local c = s:sub(i, i)
         assert(c ~= '', 'json: open string')
         if c == '"' then pos = i + 1; return table.concat(out) end
         if c == '\\' then out[#out + 1] = s:sub(i + 1, i + 1); i = i + 2
         else out[#out + 1] = c; i = i + 1 end
      end
   end
   local value
   value = function()
      ws()
      local c = s:sub(pos, pos)
      if c == '{' or c == '[' then
         local tb, obj = {}, c == '{'
         pos = pos + 1
         ws()
         if s:sub(pos, pos) == (obj and '}' or ']') then pos = pos + 1; return tb end
         while true do
            if obj then
               ws()
               local k = str()
               ws()
               assert(s:sub(pos, pos) == ':', 'json: : expected at ' .. pos)
               pos = pos + 1
               tb[k] = value()
            else
               tb[#tb + 1] = value()
            end
            ws()
            local d = s:sub(pos, pos)
            pos = pos + 1
            if d == (obj and '}' or ']') then return tb end
            assert(d == ',', 'json: , expected at ' .. pos)
         end
      elseif c == '"' then
         return str()
      elseif s:find('^true', pos) then pos = pos + 4; return true
      elseif s:find('^false', pos) then pos = pos + 5; return false
      elseif s:find('^null', pos) then pos = pos + 4; return nil
      end
      local num = assert(s:match('^-?[%d%.eE+-]+', pos), 'json: value expected at ' .. pos)
      pos = pos + #num
      return tonumber(num)
   end
   return value()
end
local HUNTER_ROOT = (HUNTER_SPAWN_PATH:gsub('\\', '/'):gsub('/services/server/game_master/controllers/scripts/wild_game_spawn_script%.lua$', ''))
local CY_ROOT = (CY_MANIFEST_PATH:gsub('\\', '/'):gsub('/manifest%.json$', ''))
local HUNTER_MODS = { 'radiant', 'stonehearth', 'hunter' }
local CY_MODS = { 'radiant', 'stonehearth', 'hunter', 'cy_hunter_changes' }

-- H. Hunter Tweaks (cy_hunter_changes) next to ours ------------------------------------------------------------------
local HSRC = { W = read(HUNTER_SPAWN_PATH), D = read(HUNTER_ROOT .. '/components/dog_companion/dog_companion_component.lua') }
local CSRC = { W = read(CY_ROOT .. '/monkey_patches/cy_wild_game_spawn.lua'), D = read(CY_ROOT .. '/monkey_patches/cy_dog_companion.lua') }
-- the chunk names its two patch files get (the mod's own path; or a Workshop folder, with backslashes)
local CY_CHUNK = { W = 'cy_hunter_changes/monkey_patches/cy_wild_game_spawn.lua', D = 'cy_hunter_changes/monkey_patches/cy_dog_companion.lua' }
local CY_WORKSHOP = {
   W = 'C:\\Program Files (x86)\\Steam\\steamapps\\workshop\\content\\253250\\3761607718\\cy_hunter_changes\\monkey_patches\\cy_wild_game_spawn.lua',
   D = 'C:\\Program Files (x86)\\Steam\\steamapps\\workshop\\content\\253250\\3761607718\\cy_hunter_changes\\monkey_patches\\cy_dog_companion.lua' }
local WGS_NAME = 'hunter.services.server.game_master.controllers.scripts.wild_game_spawn_script'
local DCC_NAME = 'hunter.components.dog_companion.dog_companion_component'
-- The Hunter's 9 hunts, from its own encounter files
local HUNTS, lone_capable = {}, 0
for _, kind in ipairs({ 'boar', 'caribou', 'deer', 'duckduck', 'fox', 'ostrich', 'rabbit', 'racoon', 'squirrel' }) do
   local j = json_decode(read(HUNTER_ROOT .. '/data/gm/campaigns/hunter/arcs/encounters/' .. kind .. '_hunt.json'))
   local mission = j.script_info and j.script_info.data and j.script_info.data.mission
   assert(j.encounter_type == 'script' and j.script_info.script == 'hunter:game_master:script:wild_game_spawn' and mission
          and mission.npc_player_id == 'animals' and mission.ctx_entity_registration_path, kind .. '_hunt.json: not The Hunter\'s wild game spawn')
   local lone = false
   for _, member in pairs(mission.members) do if member.from_population.min == 1 then lone = true end end
   lone_capable = lone_capable + (lone and 1 or 0)
   HUNTS[#HUNTS + 1] = { kind = kind, mission = mission }
end
expect(#HUNTS == 9 and lone_capable == 6, 'H: The Hunter\'s 9 hunts, 6 of them can spawn a single animal (' .. lone_capable .. ')')
-- engine entities are userdata (stock register_entities stores a kind with one member as the entity itself, and Hunter
-- Tweaks' loop skips what is not a table): the hunt animals here are proxies of the test's entities
local function as_userdata(e)
   local p = newproxy(true)
   local mt = getmetatable(p)
   mt.__index, mt.__newindex = e, e
   mt.__tostring = function() return 'entity ' .. e.id end
   return p
end
local real_population = stonehearth.population
stonehearth.population = { get_population = function() return {
   get_pet_names = function() return nil end,
   create_new_citizen = function(_, role) return as_userdata(new_entity('stonehearth:' .. role, 'animals')) end } end }
stonehearth.unit_control.get_controller = function() return { create_party = function()
   local members = {}
   return { members = members, get_component = function(_, name)
      if name == 'stonehearth:party' then return { add_member = function(_, e) members[#members + 1] = e end } end
   end }
end } end
stonehearth.inventory = { get_inventory = function() return nil end }
stonehearth.bulletin_board = { post_bulletin = function()
   local b = {}
   function b:set_data() return self end
   function b:set_active_duration() return self end
   return b
end }
radiant.entities.set_attribute = noop
-- The Hunter's two classes for copy m; opts.cy: Hunter Tweaks' patches go in (its server.lua: at radiant:required_loaded,
-- with ACE at ACE's required_loaded; both before the first game loop; 'workshop': from a Workshop path); then the first
-- game loop. opts.no_hunter: The Hunter's script cannot be found.
local function hunter_world(m, opts)
   opts = opts or {}
   local real_require = _G.require
   _G.require = function(name)
      if name == 'stonehearth.constants' then return {} end
      if name == 'stonehearth.lib.game_master.game_master_lib' then return m.G end
      if name == 'hunter.call_handlers.resource_call_handler' then return { hunt_entity = noop } end
      if name == 'stonehearth_ace.monkey_patches.ace_pet_component' then return nil end
      return real_require(name)
   end
   local WGS = assert(loadstring(HSRC.W, '@hunter/services/server/game_master/controllers/scripts/wild_game_spawn_script.lua'))()
   local DCC = assert(loadstring(HSRC.D, '@hunter/components/dog_companion/dog_companion_component.lua'))()
   _G.require = real_require
   local base = radiant.mods.require
   radiant.mods.require = function(name)
      if name == WGS_NAME then if opts.no_hunter then return nil end return WGS end
      if name == DCC_NAME then return DCC end
      return base(name)
   end
   local own = WGS._spawn_commence
   if opts.cy then
      for _, f in ipairs({ 'W', 'D' }) do
         assert(loadstring(CSRC[f], '@' .. (opts.cy == 'workshop' and CY_WORKSHOP or CY_CHUNK)[f]))().apply_patch()
      end
   end
   run_ad_loops(false)
   return WGS, DCC, own
end
-- one of The Hunter's hunts as its wild_game_spawn script runs it once a place is found (force: the smallest / the
-- largest party its file allows); returns the party's members
local function hunter_spawn(WGS, h, force)
   RNG.force = force
   local inst = setmetatable({ _sv = {} }, WGS)
   local ctx = { player_id = 'player_1', enemy_location = Point3(100, 10, 100), encounter_name = h.kind .. '_hunt' }
   inst:_spawn_commence(ctx, h.mission)
   RNG.force = nil
   return inst._sv.party.members, ctx
end
-- every hunt with its smallest and its largest party: the despawn:after_day count per animal must be want(lone)
local function check_hunts(WGS, want, label)
   local lone_n, many_n = 0, 0
   for _, h in ipairs(HUNTS) do
      for _, force in ipairs({ 'min', 'max' }) do
         local members = hunter_spawn(WGS, h, force)
         local lone = #members == 1
         if lone then lone_n = lone_n + 1 else many_n = many_n + #members end
         expect(#members >= 1, label .. ': ' .. h.kind .. ' hunt spawned')
         for _, e in ipairs(members) do
            local n = e.buffs[AFTER_DAY] or 0
            expect(n == want(lone) and not has(e, DESPAWN),
                   label .. ': ' .. h.kind .. ' hunt of ' .. #members .. ': ' .. n .. ' tags (want ' .. want(lone) .. ')')
         end
      end
   end
   return lone_n, many_n
end
local function one() return 1 end
local function cy_alone(lone) return lone and 0 or 1 end
do   -- H1: both mods: one tag per animal; Hunter Tweaks tags its lists, ours the lone animals
   local m = apply({ mods = CY_MODS })
   local WGS = hunter_world(m, { cy = true })
   expect(WGS._spawn_commence == m.AD.cy_wrap
          and hasl('animal_despawn: with Hunter Tweaks (cy_hunter_changes): it tags The Hunter\'s hunt animals itself (cy_hunter_changes/monkey_patches/cy_wild_game_spawn.lua), so ours stands down there and tags only the ones it leaves untagged'),
          'H1: with Hunter Tweaks: its slot wrapped at the first game loop, logged')
   local lone_n, many_n = check_hunts(WGS, one, 'H1 (both mods)')
   expect(lone_n == 6 and m.AD.n.cy_hunts == 18 and m.AD.n.cy_ours == lone_n and m.AD.n.cy_theirs == many_n,
          'H1: counts (' .. m.AD.n.cy_hunts .. ' hunts, ' .. m.AD.n.cy_theirs .. ' by Hunter Tweaks, ' .. m.AD.n.cy_ours .. ' by ours)')
   expect(hasl('animal_despawn: The Hunter\'s hunt boar_hunt: 0 animals tagged by Hunter Tweaks, 1 by ours (left untagged by it); 1 hunts so far (0 / 1)'),
          'H1: the first hunt logged')
   local lone = hunter_spawn(WGS, HUNTS[1], 'min')
   local many = hunter_spawn(WGS, HUNTS[1], 'max')
   advance(23)
   expect(idle(m, lone[1]) == 'no despawn action' and idle(m, many[1]) == 'no despawn action', 'H1: there after 23 h')
   advance(1)
   expect(idle(m, lone[1]) == 'despawned' and idle(m, many[1]) == 'despawned', 'H1: both leave after 24 h at an idle moment')
   expect(hunt(m, CTX_NA)[1].buffs[AFTER_DAY] == 1, 'H1: everything else as usual: a base-game hunt animal tagged by ours, once')
   -- H2: switched off (live) = Hunter Tweaks alone: its lists tagged, a lone animal left untagged (what ours adds)
   m.cfg.animal_despawn = false
   check_hunts(WGS, cy_alone, 'H2 (Hunter Tweaks alone: ours switched off)')
   m.cfg.animal_despawn = true
   check_hunts(WGS, one, 'H2 (ours on again)')
end
do   -- H3: The Hunter without Hunter Tweaks: ours tags every hunt animal; switched off: none (The Hunter alone)
   local m = apply({ mods = HUNTER_MODS })
   local WGS, _, own = hunter_world(m)
   local cy_loops = 0
   for _, l in ipairs(W.loops) do if l.name:find('Hunter Tweaks', 1, true) then cy_loops = cy_loops + 1 end end
   expect(cy_loops == 0 and WGS._spawn_commence == own and not hasl('with Hunter Tweaks'), 'H3: no Hunter Tweaks: nothing taken')
   check_hunts(WGS, one, 'H3 (The Hunter, ours)')
   m.cfg.animal_despawn = false
   check_hunts(WGS, function() return 0 end, 'H3 (The Hunter alone: ours switched off)')
end
do   -- H4: Hunter Tweaks in the mod list, its function not in the slot: ours as usual
   local m = apply({ mods = CY_MODS })
   local WGS, _, own = hunter_world(m)
   expect(WGS._spawn_commence == own and m.AD.cy_wrap == nil
          and hasl('animal_despawn: Hunter Tweaks (cy_hunter_changes) is in the mod list, but The Hunter\'s WildGameSpawn:_spawn_commence is not its function (hunter/services/server/game_master/controllers/scripts/wild_game_spawn_script.lua:91-97): ours tags those hunt animals as usual'),
          'H4: its function not in the slot: left, logged')
   check_hunts(WGS, one, 'H4 (ours as usual)')
end
do   -- H5: its patch from a Workshop folder (backslashes): recognised
   local m = apply({ mods = CY_MODS })
   local WGS = hunter_world(m, { cy = 'workshop' })
   expect(WGS._spawn_commence == m.AD.cy_wrap and hasl('so ours stands down there'), 'H5: a Workshop path: recognised')
   check_hunts(WGS, one, 'H5')
end
do   -- H6: the hunt part off: nothing taken (Hunter Tweaks alone)
   local m = apply({ mods = CY_MODS, cfg = { animal_despawn = true, animal_despawn_hunt = false } })
   local WGS = hunter_world(m, { cy = true })
   expect(m.AD.cy_wrap == nil and debug.getinfo(WGS._spawn_commence, 'S').source:find('cy_wild_game_spawn', 1, true)
          and hasl('the hunt part is not in ('), 'H6: hunt part off: Hunter Tweaks\' function left in the slot')
   check_hunts(WGS, cy_alone, 'H6 (the hunt part off)')
end
do   -- H7: The Hunter's script not found: logged, nothing taken
   local m = apply({ mods = CY_MODS })
   hunter_world(m, { no_hunter = true })
   expect(m.AD.cy_wrap == nil and hasl('is not its function (The Hunter\'s script not found: nil): ours tags those hunt animals as usual'),
          'H7: no Hunter script: logged')
end
do   -- H8: a released dog companion: the base game's release_pet tags it (and Hunter Tweaks), ours never
   local PARTS_OFF = { animal_despawn = true, animal_despawn_hunt = false, animal_despawn_trap = false, animal_despawn_pet = false,
                       animal_despawn_guard = false }
   local function released(m, cy)
      local _, DCC = hunter_world(m, { cy = cy })
      W.Pclass = m.P
      local owner = new_entity('stonehearth:humans:male', 'player_1')
      local dog = new_entity('hunter:dog_companion', 'player_1')
      radiant.terrain.place_entity(dog, Point3(2, 5, 2))
      dog:add_component('stonehearth:pet'):convert_to_pet('player_1')
      setmetatable({ _entity = owner, _sv = { _companion = dog } }, DCC):destroy()   -- the hunter is gone: The Hunter releases its dog
      return dog
   end
   for _, cy in ipairs({ false, true }) do
      local stock = released(apply({ mods = cy and CY_MODS or HUNTER_MODS, cfg = PARTS_OFF }), cy)
      local ours = released(apply({ mods = cy and CY_MODS or HUNTER_MODS }), cy)
      local want = cy and 2 or 1
      expect(stock.player == 'animals' and stock.buffs[AFTER_DAY] == want and ours.buffs[AFTER_DAY] == want,
             'H8: released dog companion' .. (cy and ' (with Hunter Tweaks: its tag and the base game\'s)' or ' (the base game\'s tag)') ..
             ': ours adds none (' .. tostring(stock.buffs[AFTER_DAY]) .. ' / ' .. tostring(ours.buffs[AFTER_DAY]) .. ')')
   end
end
stonehearth.population = real_population
print('H ok')
print('PASS')

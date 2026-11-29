-- Offline test for stonehearth_expanded_ace PATCH 90-96 (ACE behaviour fixes the user approved on 2026-11-23, all on by
-- default) and PATCH 97 (the ACE twin of stonehearth_expanded_bugfix faction_destroyed_listeners, error path), on the real Workshop ACE
-- 0.9.6.21b files and the stock files they patch, loaded under their real names so the span checks see the real code.
-- Each case runs ACE's code (switch 0) and the patched code (default) on the same mocks; a changed ACE file (every line
-- one lower) must stand the fix down with its reason:
--  90 shepherd_promote_once     promote to shepherd (ACE base_job / crafting_job / stock shepherd / ace_shepherd, ACE's
--                               class library): ACE makes the XP listeners twice (double XP) and one set outlives the
--                               demote; fixed: one set, single XP, none left after demote, the animals freed as ACE
--  91 healing_tracker_per_item  the stock inventory tracker with ACE's patch and ACE's healing tracker: two potions of one
--                               kind: ACE tracks one and loses the kind when that one goes; fixed: both, the other stays
--  92 damage_received_target    a pavise holder hit / a net-trapped attacker: ACE uses the attacker's received modifiers;
--                               fixed: the target's; a target without attributes: no modifier
--  93 feed_quality_key          premium feed: ACE never raises the animal's quality; fixed: it gets the rolled quality
--                               (ACE's real item_quality_lib), the feed buff as ACE; feed without chances as ACE
--  94 pet_activate_not_iconic   a loaded cabbageling moved to town: ACE puts its item form down (ghost), the pet stays;
--                               fixed: the pet itself moves; not restoring: as ACE
--  95 hunt_toggle               a hunter waiting with "avoid hunting": switching it off: ACE nothing, fixed: the hunt with
--                               ACE's own filter; switching it on again: ACE offers the hunt, fixed: not; without the
--                               property as ACE; the AI service's filter_from_key restored
--  96 egg_hunt_duration         the four Firstbloom egg hunts (durations read from ACE's real data files): ACE 16 h for
--                               quest / hard; fixed 12 h / 10 h; easy 16 h and practice 8 h as ACE; together with PATCH 100
--  97 faction_destroyed_combat  an engagement report for a destroyed population: ACE raises; fixed: ignored; a live
--                               population as ACE
-- Also: the mod file compiles (Lua 5.1 allows 200 locals in its main chunk) and every fix is in APPLY and ORDER.
-- Usage: luarun.exe <lua dll> ace_batch5_behaviour_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = promote2 | trackerkey | received | feedkey | iconic | huntnot | huntrestore | eggdur | faction
--              | nostanddown | alwaysstanddown | shepver | dmgver | feedver
--              (each removes one essential part of one fix): must FAIL
local K, A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   promote2 = { '      self:_ace_old_promote_craft(json_path)\n   end\n', '      self:_ace_old_promote_craft(json_path)\n      self:_ace_old_promote_shep(json_path)\n   end\n' },
   trackerkey = { '      return tostring(entity:get_id())\n', '      return key\n' },
   received = { "local target_attributes_component = target:get_component('stonehearth:attributes')", "local target_attributes_component = attacker:get_component('stonehearth:attributes')" },
   feedkey = { "radiant.entities.get_entity_data(args.food, 'stonehearth:animal_feed')   -- [stonehearth_expanded]", "radiant.entities.get_entity_data(args.food, 'stonehearth_ace:animal_feed')   -- [stonehearth_expanded]" },
   iconic = { 'radiant.terrain.place_entity(self._entity, location, { force_iconic = false })', 'radiant.terrain.place_entity(self._entity, location)' },
   huntnot = { "            if not properties_comp:has_property('avoid_hunting') then\n               n.offered", "            if properties_comp:has_property('avoid_hunting') then\n               n.offered" },
   huntrestore = { "      svc.filter_from_key = before                                 -- the service's own method again\n      if not ok then\n         error(err, 0)\n      end\n      local listener",
                   "      if not ok then\n         error(err, 0)\n      end\n      local listener" },
   eggdur = { "         if duration == nil and type(info.eggs.duration) == 'string' then", '         if false then' },
   faction = { '      if self._sv.threat_data == nil then                              -- destroyed (population_faction.lua:243-246)\n         ran()\n         n.ignored',
               '      if false then\n         ran()\n         n.ignored' },
   -- the ACE 0.9.6.22 stand-down of the double fixes 91 / 94 / 95 / 96 (fails with the 0.9.6.22 extract / the 0.9.6.21b one only)
   nostanddown = { "   if v and (compare_versions(v, '0.9.6.22') or -1) >= 0 then\n", "   if false then\n" },
   alwaysstanddown = { "   if v and (compare_versions(v, '0.9.6.22') or -1) >= 0 then\n", "   if v then\n" },
   -- 90 / 92 / 93 say why they stand down on 0.9.6.22 (each fails with the 0.9.6.22 extract only: the span check alone
   -- still stands it down, with the old "not the ACE 0.9.6.21b one")
   shepver = { "   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 promotes once itself", "   local ace_fixed = nil   -- (ACE 0.9.6.22 promotes once itself" },
   dmgver = { "   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 reads the target's", "   local ace_fixed = nil   -- (ACE 0.9.6.22 reads the target's" },
   feedver = { "   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 reads 'stonehearth:animal_feed'", "   local ace_fixed = nil   -- (ACE 0.9.6.22 reads 'stonehearth:animal_feed'" },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m)
   if c then passes = passes + 1; print('PASS: ' .. (m:match('^[^\n]*'))) else fails = fails + 1; print('FAIL: ' .. m) end
end
local function ace_class_lib(ace_dir)
   local names = { 'class', 'typeof', 'classof', 'implements', 'is_a', 'shared' }
   local saved = {}
   for _, k in ipairs(names) do saved[k] = rawget(_G, k) end
   assert(loadstring(read(ace_dir .. '/radiant/lib/unclasslib.lua'), '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
   local c = rawget(_G, 'class')
   for _, k in ipairs(names) do rawset(_G, k, saved[k]) end
   return c
end
local ACE_CLASS = ace_class_lib(A)
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then cls.__init(o, ...) end; return o end })
end
local function nop_logger()
   return setmetatable({}, { __index = function(t, k)
      if k == 'set_entity' or k == 'set_prefix' then return function(self) return self end end
      if k == 'is_enabled' then return function() return false end end
      return function() end
   end })
end
local function mixin(into, from) for k, v in pairs(from) do if type(v) == 'function' then into[k] = v end end end   -- radiant.mixin
local function noop() end
local SV = { mark_changed = noop }

local P3 = {}
P3.__index = P3
local function Point3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end
P3.__sub = function(a, b) return Point3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3.__add = function(a, b) return Point3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__tostring = function(a) return string.format('(%d,%d,%d)', a.x, a.y, a.z) end
P3.zero = Point3(0, 0, 0)

local CONSTANTS = { exp = {}, item_quality = { NORMAL = 1, FINE = 2, EXCELLENT = 3, MASTERWORK = 4 }, crafting = {},
                    attribute_effects = { MUSCLE_MELEE_MULTIPLIER = 0, MUSCLE_MELEE_MULTIPLIER_BASE = 0 } }
local W
local function call(s) W.calls[#W.calls + 1] = s end
local function stub() return setmetatable({}, { __index = function() return function(self) return self end end }) end
local function ent(name, extra)
   local e = extra or {}
   e._name = name
   W.n = W.n + 1
   e._id = e._id or (1000 + W.n)
   if e._valid == nil then e._valid = true end
   e._comps = e._comps or {}
   function e:get_id() return self._id end
   function e:is_valid() return self._valid end
   if not e.get_component then function e:get_component(n) return self._comps[n] end end
   if not e.add_component then function e:add_component(n) local c = self._comps[n]; if c == nil then c = stub(); self._comps[n] = c end; return c end end
   function e:remove_component(n) self._comps[n] = nil end
   function e:get_uri() return self._uri or ('test:' .. self._name) end
   function e:get_player_id() return self._player or 'A' end
   return e
end
local function citizens_of(list)
   return { get_citizens = function()
      return { each = function() local i = 0; return function() i = i + 1; local c = list[i]; if c then return c:get_id(), c end end end }
   end }
end
local function string_map()                                          -- _radiant.sim.alloc_string_map: string keys only
   local m = { d = {} }
   function m:contains(k) return self.d[k] ~= nil end
   function m:get(k) return self.d[k] end
   function m:add(k, v) assert(type(k) == 'string', 'string map key must be a string'); self.d[k] = v end
   function m:remove(k) self.d[k] = nil end
   function m:each() return pairs(self.d) end
   return m
end
local function alive(obj, ev)
   local c = 0
   for _, l in ipairs(W.listeners) do if l.alive and (obj == nil or l.obj == obj) and (ev == nil or l.ev == ev) then c = c + 1 end end
   return c
end
local function fire(obj, ev, args)
   local list = {}
   for _, l in ipairs(W.listeners) do if l.alive and l.obj == obj and l.ev == ev then list[#list + 1] = l end end
   for _, l in ipairs(list) do l.fn(args) end
end
-- ACE's own version (the extract's stonehearth_ace/version.json), served by radiant.resources.load_json: the double fixes
-- 91 / 94 / 95 / 96 stand down on 0.9.6.22 (ACE fixed them itself); NO_VERSION = true serves none (unreadable: ours applies)
local ACE_VERSION = read(A .. '/version.json'):match('"version"%s*:%s*"([^"]+)"')
assert(ACE_VERSION, 'no version in ' .. A .. '/version.json')
local ACE22 = ACE_VERSION ~= nil and ACE_VERSION:match('^0%.9%.6%.22%a*$') ~= nil   -- 0.9.6.22 and its hotfixes (0.9.6.22b), as the mod's compare_versions
local NO_VERSION = false
local STOOD = 'stands down: ACE 0.9.6.22 fixed it (ACE version ' .. ACE_VERSION .. ')'
local function world(config)
   W = { log = {}, modules = {}, calls = {}, config = config or {}, n = 0, seq = {}, listeners = {}, filters = {},
         json = { ['stonehearth_ace/version.json'] = (not NO_VERSION) and { version = ACE_VERSION } or nil } }
   _G.stonehearth_expanded_ace, _G.aoc = nil, nil
   _G.class = class
   local rng = { get_int = function(_, a) local v = table.remove(W.seq, 1); if v == nil then return a end return v end,
                 get_real = function(_, a) return a end }
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = Point3, Region3 = function() return {} end, Cube3 = function(a, b) return { min = a, max = b } end },
                   math = { get_default_rng = function() return rng end }, sim = { alloc_string_map = string_map } }
   local REQ = { ['stonehearth.constants'] = CONSTANTS, ['stonehearth.lib.game_master.game_master_lib'] = {},
                 ['stonehearth.lib.entity_forms.entity_forms_lib'] = { get_in_world_form = function(e) return e end, get_forms = function(e) return e end },
                 ['stonehearth.lib.math.integer_gaussian_random'] = function() return {} end }
   local function host_require(name)
      local m = REQ[name]
      if m == nil then m = W.modules[name] end
      return m
   end
   local function listen(obj, ev, a, b)
      local l = { obj = obj, ev = ev, alive = true }
      if b then l.fn = function(...) return b(a, ...) end else l.fn = a end
      W.listeners[#W.listeners + 1] = l
      return { destroy = function() l.alive = false end }
   end
   _G.radiant = {
      class = class, mixin = mixin,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = nop_logger },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               is_a = function(v) return getmetatable(v) == P3 end, is_number = function(v) return type(v) == 'number' end,
               table_tostring = function(t) return tostring(t) end },
      get_realtime = function() return 0 end,
      bind = function(obj, name) return function(...) return obj[name](obj, ...) end end,
      math = { round = function(x) return math.floor(x + 0.5) end },
      events = { listen = listen, listen_once = listen, trigger = function(obj, ev) call('trigger ' .. ev) end,
                 trigger_async = function(obj, ev) call('trigger_async ' .. ev) end },
      on_game_loop_once = function() return { destroy = noop } end,
      effects = { run_effect = function(e, name) call('run_effect ' .. e._name .. ' ' .. name); return { set_finished_cb = function(self) return self end } end },
      entities = {
         get_entity_data = function(e, key) return e._data and e._data[key] end,
         is_material = function(e, m) return e._materials ~= nil and e._materials[m] == true end,
         get_player_id = function(e) return e:get_player_id() end,
         get_work_player_id = function(e) return e:get_player_id() end,
         get_json = function() return nil end,
         get_parent = function(e) return e._parent end,
         get_world_location = function(e) local mob = e:get_component('mob'); return mob and rawget(mob, 'loc') end,
         get_world_grid_location = function(e) local mob = e:get_component('mob'); return mob and rawget(mob, 'loc') end,
         exists = function(e) return e ~= nil and e:is_valid() end,
         add_buff = function(e, buff) call('add_buff ' .. e._name .. ' ' .. buff) end,
         destroy_entity = function(e) call('destroy ' .. e._name); e._valid = false end,
         create_entity = function(uri) call('create ' .. uri); return ent('made:' .. uri, { _uri = uri }) end,
         distance_between = function() return 100 end,
      },
      terrain = {
         find_placement_point = function(loc) return loc end,
         get_point_on_terrain = function(p) return Point3(p.x, 5, p.z) end,
         find_closest_standable_point_to = function(loc) if loc == nil then error('No matching overload found, candidates: is_standable(Entity, Point3)') end return loc end,
         get_entities_in_cube = function() return {} end,
         -- radiant/modules/terrain.lua:66-117: force_iconic unless options.force_iconic == false
         place_entity = function(e, loc, options)
            local placed = e
            if not options or options.force_iconic ~= false then
               local forms = e:get_component('stonehearth:entity_forms')
               local iconic = forms and forms:get_iconic_entity()
               if iconic then placed = iconic end
            end
            placed._placed = loc
            call('place ' .. placed._name .. ' ' .. tostring(loc))
            return placed
         end,
      },
      resources = { load_json = function(p) return W.json[p] end },
      mods = { require = host_require, load_script = function(p) return W.modules[p] end },
   }
   local AI = {}                                                      -- the AI service's class: filter_from_key as stock (548-565)
   function AI:filter_from_key(namespace, key, fn)
      local ns = W.filters[namespace]
      if not ns then ns = {}; W.filters[namespace] = ns end
      local f = ns[key]
      if not f then f = fn; ns[key] = f end
      return f
   end
   function AI:create_compound_action(cls) local f = { _base_action = cls }; function f:execute() return self end; return f end
   function AI.BACK(n) return setmetatable({}, { __index = function(_, k) return 'BACK(' .. n .. ').' .. k end }) end
   AI.ENTITY = 'ENTITY'
   _G.stonehearth = {
      constants = CONSTANTS,
      ai = setmetatable({}, { __index = AI }),
      calendar = { get_elapsed_time = function() return 100 end,
                   set_persistent_timer = function(_, name, duration) W.timer = duration; return { destroy = noop } end },
      town = { get_town = function() return { get_landing_location = function() return W.landing end, remove_placement_slot_entity = noop,
                                              get_max_item_quality = function() return 3 end } end },
      population = { get_population = function(_, pid) return W.pops and W.pops[pid] end },
      terrain = { get_territory = function() return { get_region = function() return { get_bounds = function() return { min = { x = 0, y = 0 }, max = { x = 100, y = 100 } } end } end } end },
      unit_control = { get_party_for_entity_command = function() return nil end },
      combat_server_commands = { clear_entity_of_combat_commands = noop },
      combat = { get_main_weapon = function(_, e) return e._weapon end },
      game_master = {},
   }
   _G.require = function(s)                                           -- radiant/lib/env.lua:45-74
      local info = debug.getinfo(2, 'S')
      local modname = info and type(info.source) == 'string' and info.source:match('^@([^/\\]*)')
      local m = modname and host_require(modname .. '.' .. s)
      if m == nil then m = host_require(s) end
      if m == nil then m = host_require('radiant.lib.' .. s) end
      return m
   end
end
local function load(path, name, src) return assert(loadstring(src or read(path), '@' .. name))() end
local function shifted(path) return '\n' .. read(path) end
local function load_mod()
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   return stonehearth_expanded_ace._fixes
end
local function logs() return table.concat(W.log, ' / ') end
local function outcome(ok, err)
   if ok then return 'ok' end
   if type(err) == 'table' and err.abort then return 'abort: ' .. err.abort end
   return 'error: ' .. tostring(err)
end
local function off(key) return { ['mods.stonehearth.' .. key] = 0 } end
local function is_off(status) return type(status) == 'string' and status:find('off', 1, true) == 1 end
local function stood_down(status) return type(status) == 'string' and status:find('not the ACE 0.9.6.21b one', 1, true) ~= nil end
-- 90 / 92 / 93 on 0.9.6.22: ACE's version says why (STOOD); with the version unreadable the span check still stands
-- them down (stood_down). A changed ACE file: either, as the version decides.
local function stood_down_any(status) return status == STOOD or stood_down(status) end
local function by_span_without_version(case, ...)   -- the same case with ACE's version unreadable
   NO_VERSION = true
   local ok, r = pcall(case, ...)
   NO_VERSION = false
   assert(ok, r)
   return r
end

-- the file compiles: Lua 5.1 allows a function (the main chunk too) at most 200 local variables -----------------------------
do
   local fn, err = loadstring(MOD_SRC, '=mod')
   local free = 0
   if fn then
      local body = MOD_SRC:gsub('\nreturn stonehearth_expanded_ace%s*$', '\n')
      for k = 1, 200 do
         local extra = {}
         for i = 1, k do extra[i] = 'local __probe' .. i .. ' = ' .. i end
         if not loadstring(body .. '\n' .. table.concat(extra, '\n') .. '\n', '=probe') then break end
         free = k
      end
   end
   expect(fn ~= nil and free >= 10, 'the mod file compiles, its main chunk has ' .. (200 - free) .. ' locals (' .. free .. ' free): ' .. tostring(err))
end

-- 90 ----------------------------------------------------------------------------------------------------------------------
local SHEP_ACE = 'stonehearth_ace/monkey_patches/ace_shepherd.lua'
local function shepherd_case(config, ace_src)
   world(config)
   _G.class = ACE_CLASS                                               -- as in game: ACE's class library builds all four
   local BJ = load(A .. '/jobs/base_job.lua', 'stonehearth_ace/jobs/base_job.lua')   -- (overrides stonehearth/jobs/base_job.lua)
   W.modules['stonehearth.jobs.base_job'] = BJ
   local CJ = load(A .. '/jobs/crafting_job.lua', 'stonehearth_ace/jobs/crafting_job.lua')
   W.modules['stonehearth.jobs.crafting_job'] = CJ
   local SC = load(K .. '/jobs/shepherd/shepherd.lua', 'stonehearth/jobs/shepherd/shepherd.lua')
   W.modules['stonehearth.jobs.shepherd.shepherd'] = SC
   local ACES = load(A .. '/monkey_patches/ace_shepherd.lua', SHEP_ACE, ace_src)
   _G.class = class
   mixin(SC, ACES)
   local status = load_mod().shepherd_promote_once()
   W.json['jobs/shepherd/shepherd_description.json'] = { xp_rewards = { tame_animal = 10 }, crafter = {}, max_level = 6, level_data = {},
                                                          commands = { add_on_promote = { 'cmd:shepherd' }, remove_on_demote = { 'cmd:shepherd' } } }
   local r = { status = status, xp = 0, commands = 0, freed = 0 }
   local hearthling = ent('hearthling')
   hearthling._comps['stonehearth:commands'] = { add_command = function() r.commands = r.commands + 1 end, remove_command = function() r.commands = r.commands - 1 end }
   hearthling._comps['stonehearth:crafter'] = { set_json = noop, demote = noop }
   local tag = ent('tag', { _comps = { ['stonehearth:shepherded_animal'] = { free_animal = function() r.freed = r.freed + 1 end } } })
   local sheep = ent('sheep', { _comps = { ['stonehearth:equipment'] = { has_item_type = function() return tag end } } })
   local job = setmetatable({ _sv = { _entity = hearthling, last_gained_lv = 1, attained_perks = {}, is_combat_class = false },
                              __saved_variables = SV, _job_component = { add_exp = function(_, xp) r.xp = r.xp + xp end } }, { __index = SC })
   r.promote = outcome(pcall(job.promote, job, 'jobs/shepherd/shepherd_description.json'))
   r.listeners = alive(hearthling)
   fire(hearthling, 'stonehearth:tame_animal', {})
   r.xp_promoted = r.xp
   r.commands_promoted = r.commands
   job._sv.trailed_animals = { [sheep:get_id()] = sheep }
   r.demote = outcome(pcall(job.demote, job))
   r.left = alive(hearthling)
   fire(hearthling, 'stonehearth:tame_animal', {})
   r.xp_after = r.xp - r.xp_promoted
   return r
end
do
   local ace, fix = shepherd_case(off('stonehearth_expanded_shepherd_promote_once')), shepherd_case({})
   if ace.listeners == 5 and ace.xp_promoted == 10 then   -- ACE 0.9.6.22 promotes once itself: ours stands down there
      expect(ACE22, '90: ACE promotes once itself only in 0.9.6.22 (extract ' .. ACE_VERSION .. ')')
      expect(is_off(ace.status) and fix.status == STOOD, '90: ACE 0.9.6.22 fixed it: ours stands down by ACE\'s version: ' .. tostring(fix.status))
      local nv = by_span_without_version(shepherd_case, {})
      expect(stood_down(nv.status), '90: ACE 0.9.6.22, its version unreadable: the span check stands it down: ' .. tostring(nv.status))
      ace = fix                                                       -- (ACE's own code in both runs: the fixed checks below)
   else
      expect(is_off(ace.status) and fix.status == nil, '90: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
      expect(ace.promote == 'ok' and ace.listeners == 10 and ace.xp_promoted == 20 and ace.commands_promoted == 2,
             '90: ACE: two sets of listeners, double XP, the command added twice (' .. ace.promote .. ', ' .. ace.listeners .. ' listeners, XP ' .. ace.xp_promoted .. ')')
      expect(ace.demote == 'ok' and ace.left == 5 and ace.xp_after == 10, '90: ACE: after demote one set stays and keeps giving XP (' .. ace.left .. ' listeners, XP ' .. ace.xp_after .. ')')
   end
   expect(fix.promote == 'ok' and fix.listeners == 5 and fix.xp_promoted == 10 and fix.commands_promoted == 1,
          '90: fixed: one set, single XP, the command once (' .. fix.promote .. ', ' .. fix.listeners .. ' listeners, XP ' .. fix.xp_promoted .. ')')
   expect(fix.demote == 'ok' and fix.left == 0 and fix.xp_after == 0 and fix.freed == 1 and ace.freed == 1,
          '90: fixed: nothing left after demote, the following animal freed as ACE (' .. fix.left .. ' listeners, XP ' .. fix.xp_after .. ', freed ' .. fix.freed .. ')')
   local sd = shepherd_case({}, shifted(A .. '/monkey_patches/ace_shepherd.lua'))
   expect(stood_down_any(sd.status), '90: a changed ACE file stands it down: ' .. tostring(sd.status))
end

-- 91 ----------------------------------------------------------------------------------------------------------------------
local HEAL = 'stonehearth_ace/services/server/inventory/healing_item_tracker.lua'
local function tracker_case(config, ace_src)
   world(config)
   local IT = load(K .. '/services/server/inventory/inventory_tracker.lua', 'stonehearth/services/server/inventory/inventory_tracker.lua')
   mixin(IT, load(A .. '/monkey_patches/ace_inventory_tracker.lua', 'stonehearth_ace/monkey_patches/ace_inventory_tracker.lua'))
   W.modules['stonehearth.services.server.inventory.inventory_tracker'] = IT
   local cached = {}
   W.modules['stonehearth_ace.ai.lib.healing_lib'] = { cache_healing_item = function(uri) cached[uri] = true end }
   local HIT = load(A .. '/services/server/inventory/healing_item_tracker.lua', HEAL, ace_src)
   W.modules['stonehearth_ace.services.server.inventory.healing_item_tracker'] = HIT
   local status = load_mod().healing_tracker_per_item()
   radiant._root_entity_id = 1
   local root = ent('root', { _id = 1 })
   local chest = ent('private_chest', { _comps = { ['stonehearth:storage'] = { is_public = function() return false end } } })
   local function item(name, parent, healing)
      return ent(name, { _uri = 'stonehearth_ace:consumables:healing_tonic', _materials = { healing_item = healing ~= false },
                         _comps = { mob = { get_parent = function() return parent end } } })
   end
   local tracker = setmetatable({ _sv = { controller = setmetatable({}, { __index = HIT }), _ids_to_keys = {}, tracking_data = string_map() },
                                  __saved_variables = SV }, { __index = IT })
   local function tracked()
      local names = {}
      for _, e in tracker:get_tracking_data():each() do names[#names + 1] = e._name end
      table.sort(names)
      return table.concat(names, ',')
   end
   local p1, p2 = item('tonic1', root), item('tonic2', root)
   local r = { status = status }
   r.add = outcome(pcall(function()
      tracker:add_item(p1)
      tracker:add_item(p2)
      tracker:add_item(item('stashed', chest), chest)               -- in a private storage: not tracked
      tracker:add_item(item('bread', root, false))                  -- not a healing item
   end))
   r.both = tracked()
   r.remove = outcome(pcall(tracker.remove_item, tracker, p2:get_id()))   -- tonic2 used
   r.after = tracked()
   r.cached = cached['stonehearth_ace:consumables:healing_tonic'] == true
   return r
end
do
   local ace = tracker_case(off('stonehearth_expanded_healing_tracker_per_item'))
   expect(is_off(ace.status), '91: switch 0 off: ' .. tostring(ace.status))
   if ace.both == 'tonic1,tonic2' then   -- ACE 0.9.6.22 keys by entity id itself: ours stands down there
      expect(ACE22, '91: ACE tracks every tonic itself only in 0.9.6.22 (extract ' .. ACE_VERSION .. ')')
      expect(ace.add == 'ok' and ace.remove == 'ok' and ace.after == 'tonic1', '91: ACE 0.9.6.22 tracks every tonic itself (' .. ace.both .. ' / ' .. ace.after .. ')')
      local own = tracker_case({})
      expect(own.status == STOOD and own.both == 'tonic1,tonic2' and own.after == 'tonic1', '91: ACE 0.9.6.22: ours stands down by default: ' .. tostring(own.status))
      NO_VERSION = true   -- the cases below test our code: on 0.9.6.22 only with ACE's version unreadable (ours applies)
   else
      expect(not ACE22, '91: ACE 0.9.6.22 tracks every tonic itself')
      expect(ace.add == 'ok' and ace.both == 'tonic2' and ace.remove == 'ok' and ace.after == '',
             '91: ACE: one tonic per kind tracked, and none once that one is used (' .. ace.both .. ' / ' .. ace.after .. ')')
   end
   local fix = tracker_case({})
   expect(fix.status == nil, '91: on by default: ' .. tostring(fix.status))
   expect(fix.add == 'ok' and fix.both == 'tonic1,tonic2' and fix.remove == 'ok' and fix.after == 'tonic1' and fix.cached and ace.cached,
          '91: fixed: both tracked, the other stays when one is used; the uri still cached (' .. fix.both .. ' / ' .. fix.after .. ')')
   local sd = tracker_case({}, shifted(A .. '/services/server/inventory/healing_item_tracker.lua'))
   expect(stood_down(sd.status), '91: a changed ACE file stands it down: ' .. tostring(sd.status))
   NO_VERSION = false
end

-- 92 ----------------------------------------------------------------------------------------------------------------------
local COMBAT = 'stonehearth_ace/monkey_patches/ace_combat_service.lua'
local function damage_case(config, ace_src)
   world(config)
   local CS = {}                                                      -- the stock combat service (only ACE's function runs here)
   W.modules['stonehearth.services.server.combat.combat_service'] = CS
   mixin(CS, load(A .. '/monkey_patches/ace_combat_service.lua', COMBAT, ace_src))
   local status = load_mod().damage_received_target()
   local svc = setmetatable({ calculate_total_armor = function() return 5 end, is_killable_target_of_type = function() return false end }, { __index = CS })
   local sword = ent('sword', { _data = { ['stonehearth:combat:weapon_data'] = { base_damage = 20 } } })
   local function attrs(values)
      return { get_attribute = function(_, name, default) local v = values[name]; if v == nil then return default end return v end }
   end
   local function unit(name, received)
      return ent(name, { _weapon = sword, _comps = { ['stonehearth:attributes'] = attrs({ multiplicative_dmg_received_modifier = received }) } })
   end
   local function hit(attacker, target)
      local ok, d = pcall(svc._calculate_damage, svc, attacker, target, {}, 'base_damage')
      return ok and d or ('error: ' .. tostring(d))
   end
   local plain, pavise, netted = unit('footman', 1), unit('pavise_holder', 0.4), unit('netted_goblin', 1.2)
   return { status = status, on_pavise = hit(plain, pavise), by_pavise = hit(pavise, plain), by_netted = hit(netted, plain),
            on_netted = hit(plain, netted), plain = hit(plain, plain), no_attrs = hit(netted, ent('training_dummy')) }
end
do
   local ace, fix = damage_case(off('stonehearth_expanded_damage_received_target')), damage_case({})
   if ace.on_pavise == 6 then   -- ACE 0.9.6.22 reads the target's modifier itself: ours stands down there
      expect(ACE22, '92: ACE reads the target\'s modifier itself only in 0.9.6.22 (extract ' .. ACE_VERSION .. ')')
      expect(is_off(ace.status) and fix.status == STOOD, '92: ACE 0.9.6.22 fixed it: ours stands down by ACE\'s version: ' .. tostring(fix.status))
      local nv = by_span_without_version(damage_case, {})
      expect(stood_down(nv.status), '92: ACE 0.9.6.22, its version unreadable: the span check stands it down: ' .. tostring(nv.status))
      ace = { plain = fix.plain, no_attrs = 18 }                     -- (the old ACE answers for the shared check below)
   else
      expect(is_off(ace.status) and fix.status == nil, '92: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
      expect(ace.on_pavise == 15 and ace.by_pavise == 6 and ace.by_netted == 18 and ace.on_netted == 15,
             '92: ACE: the attacker\'s received modifier (on pavise ' .. tostring(ace.on_pavise) .. ', by pavise ' .. tostring(ace.by_pavise)
             .. ', by netted ' .. tostring(ace.by_netted) .. ', on netted ' .. tostring(ace.on_netted) .. ')')
   end
   expect(fix.on_pavise == 6 and fix.by_pavise == 15 and fix.by_netted == 15 and fix.on_netted == 18,
          '92: fixed: the target\'s (on pavise ' .. tostring(fix.on_pavise) .. ', by pavise ' .. tostring(fix.by_pavise)
          .. ', by netted ' .. tostring(fix.by_netted) .. ', on netted ' .. tostring(fix.on_netted) .. ')')
   expect(ace.plain == 15 and fix.plain == 15 and ace.no_attrs == 18 and fix.no_attrs == 15,
          '92: plain units the same; a target without attributes: no received modifier (' .. tostring(ace.no_attrs) .. ' / ' .. tostring(fix.no_attrs) .. ')')
   local sd = damage_case({}, shifted(A .. '/monkey_patches/ace_combat_service.lua'))
   expect(stood_down_any(sd.status), '92: a changed ACE file stands it down: ' .. tostring(sd.status))
end

-- 93 ----------------------------------------------------------------------------------------------------------------------
local FEED_ACE = 'stonehearth_ace/monkey_patches/ace_eat_feed_adjacent_action.lua'
local function feed_case(config, with_chances, ace_src)
   world(config)
   local EFA = load(K .. '/ai/actions/pasture_animal/eat_feed_adjacent_action.lua', 'stonehearth/ai/actions/pasture_animal/eat_feed_adjacent_action.lua')
   W.modules['stonehearth.ai.actions.pasture_animal.eat_feed_adjacent_action'] = EFA
   -- (before ACE's file: ACE 0.9.6.22 requires the quality lib when the file loads)
   W.modules['stonehearth_ace.lib.item_quality.item_quality_lib'] = load(A .. '/lib/item_quality/item_quality_lib.lua', 'stonehearth_ace/lib/item_quality/item_quality_lib.lua')
   mixin(EFA, load(A .. '/monkey_patches/ace_eat_feed_adjacent_action.lua', FEED_ACE, ace_src))
   local status = load_mod().feed_quality_key()
   local feed = { calorie_gain = 75, effect_loops = 4, applied_buffs = { 'stonehearth_ace:buffs:hearth_fodder' } }
   if with_chances then feed.quality_chances = { { 4, 0.02 }, { 3, 0.08 }, { 2, 0.1 } } end   -- as hearth_fodder_ground.json:43-58
   local sheep = ent('sheep')
   function sheep:add_component(n)
      if n == 'stonehearth:item_quality' then
         local c = { initialize_quality = function(_, q) sheep._quality = q end, get_quality = function() return sheep._quality end }
         self._comps[n] = c
         return c
      end
      local c = self._comps[n]; if c == nil then c = stub(); self._comps[n] = c end; return c
   end
   local food = ent('hearth_fodder', { _data = { ['stonehearth:animal_feed'] = feed } })
   local action = setmetatable({ _animal_feed_data = feed }, { __index = EFA })
   local result = outcome(pcall(EFA.stop, action, { unprotect_argument = noop }, sheep, { food = food }))
   return { status = status, result = result, quality = sheep._quality, calls = table.concat(W.calls, ',') }
end
do
   local ace, fix = feed_case(off('stonehearth_expanded_feed_quality_key'), true), feed_case({}, true)
   if ace.quality ~= nil then   -- ACE 0.9.6.22 reads the right data key itself: ours stands down there
      expect(ACE22, '93: ACE reads the right feed key itself only in 0.9.6.22 (extract ' .. ACE_VERSION .. ')')
      expect(is_off(ace.status) and fix.status == STOOD, '93: ACE 0.9.6.22 fixed it: ours stands down by ACE\'s version: ' .. tostring(fix.status))
      local nv = by_span_without_version(feed_case, {}, true)
      expect(stood_down(nv.status), '93: ACE 0.9.6.22, its version unreadable: the span check stands it down: ' .. tostring(nv.status))
   else
      expect(is_off(ace.status) and fix.status == nil, '93: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
      expect(ace.result == 'ok' and ace.quality == nil, '93: ACE: premium feed leaves the animal\'s quality alone (' .. ace.result .. ', ' .. tostring(ace.quality) .. ')')
   end
   expect(fix.result == 'ok' and fix.quality == 3, '93: fixed: the rolled quality, capped at the town\'s max (' .. fix.result .. ', ' .. tostring(fix.quality) .. ')')
   expect(ace.calls == fix.calls and fix.calls:find('add_buff sheep stonehearth_ace:buffs:hearth_fodder', 1, true) and fix.calls:find('destroy hearth_fodder', 1, true),
          '93: the feed buff and the stock stop as ACE\n   ACE: ' .. ace.calls .. '\n   fix: ' .. fix.calls)
   local ace_n, fix_n = feed_case(off('stonehearth_expanded_feed_quality_key'), false), feed_case({}, false)
   expect(ace_n.result == 'ok' and fix_n.result == 'ok' and fix_n.quality == nil and fix_n.calls == ace_n.calls, '93: feed without quality chances as ACE')
   local sd = feed_case({}, true, shifted(A .. '/monkey_patches/ace_eat_feed_adjacent_action.lua'))
   expect(stood_down_any(sd.status), '93: a changed ACE file stands it down: ' .. tostring(sd.status))
end

-- 94 ----------------------------------------------------------------------------------------------------------------------
local PET_ACE = 'stonehearth_ace/monkey_patches/ace_pet_component.lua'
local function pet_case(config, restoring, ace_src)
   world(config)
   local PC = { activate = function() call('stock activate') end }    -- the stock pet component (its activate only records)
   W.modules['stonehearth.components.pet.pet_component'] = PC
   mixin(PC, load(A .. '/monkey_patches/ace_pet_component.lua', PET_ACE, ace_src))
   local status = load_mod().pet_activate_not_iconic()
   W.landing = Point3(0, 1, 0)
   local iconic = ent('cabbageling_iconic')
   local pet = ent('cabbageling', { _comps = { mob = { loc = Point3(30, 1, 30) }, ['stonehearth:entity_forms'] = { get_iconic_entity = function() return iconic end } } })
   local comp = setmetatable({ _entity = pet, _sv = { owner = ent('owner') }, _is_restore = restoring }, { __index = PC })
   local result = outcome(pcall(comp.activate, comp))
   return { status = status, result = result, pet = tostring(pet._placed), iconic = tostring(iconic._placed), calls = table.concat(W.calls, ',') }
end
do
   local ace = pet_case(off('stonehearth_expanded_pet_activate_not_iconic'), true)
   expect(is_off(ace.status), '94: switch 0 off: ' .. tostring(ace.status))
   if ace.pet == '(0,1,0)' then   -- ACE 0.9.6.22 places the pet itself (force_iconic = false): ours stands down there
      expect(ACE22, '94: ACE moves the pet itself only in 0.9.6.22 (extract ' .. ACE_VERSION .. ')')
      expect(ace.result == 'ok' and ace.iconic == 'nil', '94: ACE 0.9.6.22 moves the pet itself (' .. ace.pet .. ' / ' .. ace.iconic .. ')')
      local own = pet_case({}, true)
      expect(own.status == STOOD and own.result == 'ok' and own.pet == '(0,1,0)' and own.iconic == 'nil', '94: ACE 0.9.6.22: ours stands down by default: ' .. tostring(own.status))
      NO_VERSION = true   -- the cases below test our code: on 0.9.6.22 only with ACE's version unreadable (ours applies)
   else
      expect(not ACE22, '94: ACE 0.9.6.22 moves the pet itself')
      expect(ace.result == 'ok' and ace.iconic == '(0,1,0)' and ace.pet == 'nil', '94: ACE: the item form is put down in town, the pet stays (' .. ace.iconic .. ' / ' .. ace.pet .. ')')
   end
   local fix = pet_case({}, true)
   expect(fix.status == nil, '94: on by default: ' .. tostring(fix.status))
   expect(fix.result == 'ok' and fix.pet == '(0,1,0)' and fix.iconic == 'nil' and fix.calls:find('stock activate', 1, true),
          '94: fixed: the pet itself moves, no item form put down (' .. fix.pet .. ' / ' .. fix.iconic .. ')')
   local ace_n, fix_n = pet_case(off('stonehearth_expanded_pet_activate_not_iconic'), false), pet_case({}, false)
   expect(ace_n.calls == 'stock activate' and fix_n.calls == ace_n.calls, '94: not restoring: as ACE (' .. fix_n.calls .. ')')
   local sd = pet_case({}, true, shifted(A .. '/monkey_patches/ace_pet_component.lua'))
   expect(stood_down(sd.status), '94: a changed ACE file stands it down: ' .. tostring(sd.status))
   NO_VERSION = false
end

-- 95 ----------------------------------------------------------------------------------------------------------------------
local HUNT = 'stonehearth_ace/ai/actions/hunt_action.lua'
local function hunt_case(config, avoid, ace_src)
   world(config)
   local factory = load(A .. '/ai/actions/hunt_action.lua', HUNT, ace_src)
   W.modules['stonehearth_ace:actions:combat:hunt'] = factory
   local HA = factory._base_action
   local status = load_mod().hunt_toggle()
   local props = { avoid = avoid }
   local hunter = ent('trapper', { _comps = { ['stonehearth:properties'] = { has_property = function(_, p) return p == 'avoid_hunting' and props.avoid end } } })
   local outputs = {}
   local ai = { set_think_output = function(_, o) outputs[#outputs + 1] = o end }
   local action = setmetatable({}, { __index = HA })
   local r = { status = status }
   r.start = outcome(pcall(action.start_thinking, action, ai, hunter, { category = 'hunting' }))
   r.restored = rawget(stonehearth.ai, 'filter_from_key') == nil
   r.at_start = #outputs
   props.avoid = false; fire(hunter, 'stonehearth_ace:avoid_hunting_changed')
   r.after_off = #outputs
   props.avoid = true; fire(hunter, 'stonehearth_ace:avoid_hunting_changed')
   r.after_on = #outputs
   local cached = W.filters['stonehearth_ace:hunt'] and W.filters['stonehearth_ace:hunt']['A:hunting']
   r.filter_ok = #outputs > 0 and type(cached) == 'function' and outputs[1].hunt_filter_fn == cached and outputs[1].owner_player_id == 'A'
   r.stop = outcome(pcall(action.stop_thinking, action, ai, hunter, {}))
   r.left = alive(hunter, 'stonehearth_ace:avoid_hunting_changed')
   return r
end
do
   local ace = hunt_case(off('stonehearth_expanded_hunt_toggle'), true)
   expect(is_off(ace.status), '95: switch 0 off: ' .. tostring(ace.status))
   if ace.after_off == 1 then   -- ACE 0.9.6.22's listener has the condition the right way round: ours stands down there
      expect(ACE22, '95: ACE offers the hunt itself only in 0.9.6.22 (extract ' .. ACE_VERSION .. ')')
      expect(ace.start == 'ok' and ace.at_start == 0 and ace.after_on == 1, '95: ACE 0.9.6.22: "avoid hunting" off offers the hunt itself ('
             .. ace.at_start .. ' / ' .. ace.after_off .. ' / ' .. ace.after_on .. ')')
      local own = hunt_case({}, true)
      expect(own.status == STOOD and own.after_off == 1 and own.after_on == 1 and own.left == 0, '95: ACE 0.9.6.22: ours stands down by default: ' .. tostring(own.status))
      NO_VERSION = true   -- the cases below test our code: on 0.9.6.22 only with ACE's version unreadable (ours applies)
   else
      expect(not ACE22, '95: ACE 0.9.6.22 offers the hunt itself')
      expect(ace.start == 'ok' and ace.at_start == 0 and ace.after_off == 0 and ace.after_on == 1,
             '95: ACE: "avoid hunting" off does nothing, on again offers the hunt (' .. ace.at_start .. ' / ' .. ace.after_off .. ' / ' .. ace.after_on .. ')')
   end
   local fix = hunt_case({}, true)
   expect(fix.status == nil, '95: on by default: ' .. tostring(fix.status))
   expect(fix.start == 'ok' and fix.at_start == 0 and fix.after_off == 1 and fix.after_on == 1 and fix.filter_ok,
          '95: fixed: off offers the hunt with ACE\'s own filter, on again offers nothing more (' .. fix.at_start .. ' / ' .. fix.after_off .. ' / ' .. fix.after_on .. ')')
   expect(fix.restored and fix.stop == 'ok' and fix.left == 0 and ace.left == 0, '95: filter_from_key restored; stop_thinking removes the wait listener')
   local ace_f, fix_f = hunt_case(off('stonehearth_expanded_hunt_toggle'), false), hunt_case({}, false)
   expect(ace_f.at_start == 1 and fix_f.at_start == 1 and fix_f.after_off == 1 and fix_f.after_on == 1 and fix_f.filter_ok and ace_f.filter_ok,
          '95: a hunter without the property: the hunt at once, as ACE')
   local sd = hunt_case({}, true, shifted(A .. '/ai/actions/hunt_action.lua'))
   expect(stood_down(sd.status), '95: a changed ACE file stands it down: ' .. tostring(sd.status))
   NO_VERSION = false
end

-- 96 ----------------------------------------------------------------------------------------------------------------------
local EGG = 'stonehearth_ace/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua'
local QUESTS = A .. '/data/gm/campaigns/firstbloom/arcs/trigger/encounters/'
local function hunt_info(file)                                       -- the durations as the real data file has them
   local block = assert(read(QUESTS .. file):match('"firstbloom:egg_hunt_info"%s*:%s*(%b{})'), file)
   local eggs = assert(block:match('"eggs"%s*:%s*(%b{})'), file)
   local top = block:gsub('"eggs"%s*:%s*%b{}', ''):match('"duration"%s*:%s*"([^"]+)"')
   return { duration = top, eggs = { duration = eggs:match('"duration"%s*:%s*"([^"]+)"'), amount = 1, uri = 'egg', hidden_uris = { wild = { 'egg:wild' } } } }
end
local function duration_case(config, file, ace_src)
   world(config)
   local EH = load(A .. '/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua', EGG, ace_src)
   W.modules['stonehearth_ace.services.server.game_master.controllers.encounters.firstbloom.egg_hunt_encounter'] = EH
   local fixes = load_mod()
   local s78 = fixes.egg_hunt_nil_spot()
   local status = fixes.egg_hunt_duration()
   W.seq = { 6, 1, 10, 20 }                                           -- the one egg: placement 6 (wild), kind 1, x 10, z 20
   local hunt = setmetatable({ _sv = { eggs = {} }, __saved_variables = SV }, { __index = EH })
   local result = outcome(pcall(hunt.start, hunt, { player_id = 'A' }, hunt_info(file)))
   return { status = status, s78 = s78, result = result, timer = W.timer, eggs = #hunt._sv.eggs }
end
do
   local ace = duration_case(off('stonehearth_expanded_egg_hunt_duration'), 'egg_hunt_quest.json')
   expect(is_off(ace.status), '96: switch 0 off: ' .. tostring(ace.status))
   -- ACE 0.9.6.22 moved the duration to the top of the quest data: ACE reads it itself, ours stands down there (it would
   -- do nothing: it reads the top first); PATCH 100 applies on both versions
   local data_fixed = hunt_info('egg_hunt_quest.json').duration ~= nil
   local quest_ace = data_fixed and '12h' or '16h'
   if data_fixed then
      expect(ACE22, '96: the quest data has the duration at the top only in 0.9.6.22 (extract ' .. ACE_VERSION .. ')')
      local own = duration_case({}, 'egg_hunt_quest.json')
      expect(own.status == STOOD and own.result == 'ok' and own.timer == '12h' and own.s78 == nil,
             '96: ACE 0.9.6.22: ours stands down by default, ACE reads 12h itself; PATCH 100 applied: ' .. tostring(own.status) .. ' / ' .. tostring(own.timer))
      NO_VERSION = true   -- the cases below test our code: on 0.9.6.22 only with ACE's version unreadable (ours applies)
   else
      expect(not ACE22, '96: ACE 0.9.6.22 has the duration at the top of the quest data')
   end
   local fix = duration_case({}, 'egg_hunt_quest.json')
   expect(fix.status == nil, '96: on by default: ' .. tostring(fix.status))
   expect(ace.result == 'ok' and ace.timer == quest_ace and fix.result == 'ok' and fix.timer == '12h' and fix.eggs == 1
          and fix.s78 == nil,
          '96 (egg_hunt_quest.json): ACE ' .. quest_ace .. ', fixed 12h; PATCH 100 applied too'
          .. ', the egg placed (' .. tostring(ace.timer) .. ' / ' .. tostring(fix.timer) .. ' / ' .. tostring(fix.s78) .. ')')
   for _, c in ipairs({ { 'egg_hunt_quest_hard.json', data_fixed and '10h' or '16h', '10h' }, { 'egg_hunt_quest_easy.json', '16h', '16h' },
                        { 'practice_egg_hunt.json', '8h', '8h' } }) do
      local a, f = duration_case(off('stonehearth_expanded_egg_hunt_duration'), c[1]), duration_case({}, c[1])
      expect(a.timer == c[2] and f.timer == c[3], '96 (' .. c[1] .. '): ACE ' .. tostring(a.timer) .. ', fixed ' .. tostring(f.timer) .. ' (want ' .. c[2] .. ' / ' .. c[3] .. ')')
   end
   local sd = duration_case({}, 'egg_hunt_quest.json', shifted(A .. '/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua'))
   expect(stood_down(sd.status), '96: a changed ACE file stands it down: ' .. tostring(sd.status))
   NO_VERSION = false
end

-- 97 ----------------------------------------------------------------------------------------------------------------------
local FACTION = 'stonehearth_ace/monkey_patches/ace_population_faction.lua'
local function faction_case(config, destroyed, ace_src)
   world(config)
   local PF = {}                                                      -- the stock population faction (only ACE's handler runs)
   W.modules['stonehearth.services.server.population.population_faction'] = PF
   mixin(PF, load(A .. '/monkey_patches/ace_population_faction.lua', FACTION, ace_src))
   local status = load_mod().faction_destroyed_combat()
   local set = {}
   local threat = { get_data = function() return { threat_level = 0.5, in_combat = false } end, set_data = function(_, d) set[#set + 1] = d end }
   local listener_gone = false
   local pop = setmetatable({ _sv = { player_id = 'B', is_npc = false, threat_data = (not destroyed) and threat or nil },
                              _combat_listener = { destroy = function() listener_gone = true end } }, { __index = PF })
   local result = outcome(pcall(pop._on_combat_started, pop, { entity = ent('goblin', { _player = 'goblins' }) }))
   return { status = status, result = result, set = #set, in_combat = set[1] and set[1].in_combat, listener_gone = listener_gone,
            n = stonehearth_expanded_ace._faction_destroyed_combat, log = logs() }
end
do
   local ace, fix = faction_case(off('stonehearth_expanded_faction_destroyed_combat'), true), faction_case({}, true)
   expect(is_off(ace.status) and fix.status == nil, '97: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result:find("attempt to index field 'threat_data'", 1, true), '97: ACE: a report for a destroyed population raises: ' .. ace.result)
   expect(fix.result == 'ok' and fix.n.ignored == 1 and fix.log:find('faction_destroyed_combat: an engagement report for the removed population B ignored', 1, true),
          '97: fixed: ignored, one log line (' .. fix.result .. ')')
   local ace_l, fix_l = faction_case(off('stonehearth_expanded_faction_destroyed_combat'), false), faction_case({}, false)
   expect(ace_l.result == 'ok' and fix_l.result == 'ok' and ace_l.set == 1 and fix_l.set == 1 and ace_l.in_combat and fix_l.in_combat
          and ace_l.listener_gone and fix_l.listener_gone, '97: a live population as ACE (threat set, in combat, listener released)')
   local sd = faction_case({}, true, shifted(A .. '/monkey_patches/ace_population_faction.lua'))
   expect(stood_down(sd.status), '97: a changed ACE file stands it down: ' .. tostring(sd.status))
end

-- registration: every fix of this batch is in APPLY and ORDER --------------------------------------------------------------
do
   world({})
   local fixes = load_mod()
   local order_block = MOD_SRC:match('local ORDER = (%b{})') or ''
   local missing = {}
   for _, name in ipairs({ 'shepherd_promote_once', 'healing_tracker_per_item', 'damage_received_target', 'feed_quality_key',
                           'pet_activate_not_iconic', 'hunt_toggle', 'egg_hunt_duration', 'faction_destroyed_combat',
                           'water_rain_evaporate', 'craft_order_self_list' }) do
      if type(fixes[name]) ~= 'function' or not order_block:find("'" .. name .. "'", 1, true) then missing[#missing + 1] = name end
   end
   expect(#missing == 0, 'all in APPLY and ORDER (missing: ' .. table.concat(missing, ', ') .. ')')
end

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

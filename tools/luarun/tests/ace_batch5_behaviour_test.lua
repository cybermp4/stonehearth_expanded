-- Offline test for stonehearth_expanded_ace PATCH 97 (the ACE twin of stonehearth_expanded_bugfix
-- faction_destroyed_listeners, error path; on by default), on the real Workshop ACE 0.9.6.21b file it patches, loaded under
-- its real name so the span check sees the real code. The case runs ACE's code (switch 0) and the patched code (default)
-- on the same mocks; a changed ACE file (every line one lower) must stand the fix down with its reason:
--  97 faction_destroyed_combat  an engagement report for a destroyed population: ACE raises; fixed: ignored; a live
--                               population as ACE
-- (PATCH 90-96, the ACE behaviour fixes of 2026-11-23, were removed on 2026-12-06: ACE 0.9.6.22 fixes them itself.)
-- Also: the mod file compiles (Lua 5.1 allows 200 locals in its main chunk) and every fix is in APPLY and ORDER.
-- Usage: luarun.exe <lua dll> ace_batch5_behaviour_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = faction   (removes the essential part of the fix): must FAIL
local K, A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   faction = { '      if self._sv.threat_data == nil then                              -- destroyed (population_faction.lua:243-246)\n         ran()\n         n.ignored',
               '      if false then\n         ran()\n         n.ignored' },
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
local function string_map()                                          -- _radiant.sim.alloc_string_map: string keys only
   local m = { d = {} }
   function m:contains(k) return self.d[k] ~= nil end
   function m:get(k) return self.d[k] end
   function m:add(k, v) assert(type(k) == 'string', 'string map key must be a string'); self.d[k] = v end
   function m:remove(k) self.d[k] = nil end
   function m:each() return pairs(self.d) end
   return m
end
local function world(config)
   W = { log = {}, modules = {}, calls = {}, config = config or {}, n = 0, seq = {}, listeners = {}, filters = {},
         json = {} }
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
   for _, name in ipairs({ 'faction_destroyed_combat', 'water_rain_evaporate', 'craft_order_self_list' }) do
      if type(fixes[name]) ~= 'function' or not order_block:find("'" .. name .. "'", 1, true) then missing[#missing + 1] = name end
   end
   expect(#missing == 0, 'all in APPLY and ORDER (missing: ' .. table.concat(missing, ', ') .. ')')
end

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

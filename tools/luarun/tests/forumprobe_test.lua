-- Offline test for the dev check probe mods\stonehearth_expanded_forumprobe (tools\forum_game_test.ps1), so the game slot is not spent on
-- a probe mistake. An ACE game as on the dev copy, with the REAL stock walk_in_formation_action.lua,
-- add_citizen_encounter.lua and game_master_lib.lua (destroy_node), the REAL Workshop ACE add_lone_wanderer.lua and
-- feed_pasture_adjacent_action.lua, the REAL stonehearth_expanded_bugfix and stonehearth_expanded_ace, and the probe's own files. The
-- location searcher is a stand-in that calls the bound callback the way the engine's does (check_location, then
-- set_location); the engine's topology / placement calls throw on a nil location as their bindings do.
--  with the switches on: setup logs the immigrant / wanderer starts, the feed check (inside the pasture: true), the
--  formation count (a 0/0 case: 0 NaN to the caller); the searchers' callbacks place both newcomers (one next step each);
--  finish adds the broken blueprint entry and pauses; check lists the services; the log lines forum_game_test.ps1 parses
--  with the switches off: no immigrant (stock's callback throws), the wanderer arrives (ACE 0.9.6.23b keeps the fallback
--  spot itself), the feed outside, 1 NaN to the caller
-- Usage: luarun.exe <lua dll> forumprobe_test.lua <extracted stonehearth.smod root> <Workshop ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> <mods\stonehearth_expanded_forumprobe dir>
local ROOT, ACE_ROOT, BUGFIX_PATH, ACEMOD_PATH, PROBE_DIR = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
-- the server services stock creates after building, read from stock's own data/constants.json (SERVICE_CREATION_ORDER):
-- the probe's list must be exactly these (its first version also listed 'weights' / 'idle', a constants block)
local STOCK_AFTER_BUILDING = {}
do
   local c = read(ROOT .. '/stonehearth/data/constants.json')
   local s = assert(c:find('"building": "services.server.building.building_service"', 1, true), 'server building service not in constants.json')
   local e = assert(c:find(']', s, true))
   for name in c:sub(s, e):gmatch('{%s*"([%w_]+)"%s*:%s*"services%.server%.') do
      if name ~= 'building' then STOCK_AFTER_BUILDING[#STOCK_AFTER_BUILDING + 1] = name end
   end
   assert(#STOCK_AFTER_BUILDING > 0, 'no services after building in constants.json')
end
local F = {
   formation = 'stonehearth/ai/actions/walk_in_formation_action.lua',
   add_citizen = 'stonehearth/services/server/game_master/controllers/encounters/add_citizen_encounter.lua',
   gml = 'stonehearth/lib/game_master/game_master_lib.lua',
   wanderer = 'stonehearth_ace/data/gm/campaigns/game_events/arcs/trigger/game_events/encounters/add_lone_wanderer.lua',
   feed = 'stonehearth_ace/ai/actions/feed_pasture_adjacent_action.lua',
}
local SRC = { formation = read(ROOT .. '/' .. F.formation), add_citizen = read(ROOT .. '/' .. F.add_citizen), gml = read(ROOT .. '/' .. F.gml),
              wanderer = read(ACE_ROOT .. '/data/gm/campaigns/game_events/arcs/trigger/game_events/encounters/add_lone_wanderer.lua'),
              feed = read(ACE_ROOT .. '/ai/actions/feed_pasture_adjacent_action.lua'),
              probe = read(PROBE_DIR .. '/stonehearth_expanded_forumprobe_server.lua'), arc = read(PROBE_DIR .. '/probe_arc.lua'),
              node = read(PROBE_DIR .. '/probe_node.lua'), calls = read(PROBE_DIR .. '/forumprobe_calls.lua'),
              bugfix = read(BUGFIX_PATH), acemod = read(ACEMOD_PATH) }
local MAN = read(PROBE_DIR .. '/manifest.json')
assert(MAN:find('"probe_arc": "file(probe_arc.lua)"', 1, true) and MAN:find('"probe_node": "file(probe_node.lua)"', 1, true)
       and MAN:find('"finish"', 1, true) and MAN:find('"controller": "file(forumprobe_calls.lua)"', 1, true), 'probe manifest')
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W
local function noop() end
local SV = { mark_changed = noop }
local P3 = {}
P3.__index = P3
P3.__tostring = function(p) return string.format('(%g,%g,%g)', p.x, p.y, p.z) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__add = function(a, b) return setmetatable({ x = a.x + b.x, y = a.y + b.y, z = a.z + b.z }, P3) end
local function Point3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end
function P3:distance_to(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end
local C3 = {}
C3.__index = C3
local function Cube3(a, b) return setmetatable({ min = a, max = b or a }, C3) end
function C3:translated(o) return Cube3(self.min + o, self.max + o) end
function C3:contains(p) return p.x >= self.min.x and p.x < self.max.x and p.y >= self.min.y and p.y < self.max.y and p.z >= self.min.z and p.z < self.max.z end
function C3:inflated() return self end
local function class()
   local c = {}; c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local function new_entity(uri, loc, player)
   W.next_id = W.next_id + 1
   local e = { id = W.next_id, uri = uri, loc = loc, player = player or 'player_1', valid = true, comps = {} }
   function e:is_valid() return self.valid end
   function e:get_id() return self.id end
   function e:get_uri() return self.uri end
   function e:get_component(n) return self.comps[n] end
   function e:add_component(n) self.comps[n] = self.comps[n] or {}; return self.comps[n] end
   function e:get(n) return self.comps[n] end
   e.comps['stonehearth:ai'] = { get_task_group = function() return { create_task = function() local t = {}; function t:once() return self end; function t:start() return self end; return t end } end }
   e.comps['stonehearth:job'] = { promote_to = noop }
   W.ents[e.id] = e
   return e
end

local function world(on)
   W = { log = {}, rl = {}, next_id = 100, ents = {}, cfg = {}, speed = nil }
   for _, k in ipairs({ 'formation_speed_nan', 'blueprint_fixup_nil', 'blueprint_bid_ge', 'immigrant_fallback_restore', 'pasture_feed_spot' }) do
      W.cfg['mods.stonehearth_expanded_bugfix.' .. k] = on
   end
   W.cfg['mods.stonehearth_expanded_forumprobe.phase'] = 'setup'
   _G.class = class
   _G.stonehearth_ace = {}
   _G._radiant = { om = { Entity = {} }, csg = { Point3 = setmetatable({ zero = Point3(0, 0, 0) }, { __call = function(_, ...) return Point3(...) end }), Cube3 = Cube3 },
                   math = { get_default_rng = function() return { get_int = function(_, a) return a end } end },
                   sim = { topology = {
                      are_connected = function(a, b) if b == nil then error('No matching overload found, candidates: are_connected(Point3, Point3, int)') end return true end,
                      are_strictly_connected = function(a, b) if b == nil then error('No matching overload found, candidates: are_strictly_connected(Point3, Point3, int)') end return true end } } }
   local controllers = {}
   _G.radiant = {
      class = class,
      log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = noop },
      util = { get_global_config = function(k, d) local v = W.cfg[k]; if v == nil then return d end return v end,
               is_instance = function(o) return type(o) == 'table' and getmetatable(o) ~= nil end,
               table_indexof = function(t, x) for i, v in ipairs(t) do if v == x then return i end end return 0 end },
      resources = { get_mod_list = function() return { 'radiant', 'stonehearth', 'stonehearth_ace' } end,
                    load_manifest = function(n) return { info = { namespace = n } } end },
      events = { listen = function(o, e, a, b) if o == radiant then W.rl[#W.rl + 1] = { ev = e, run = function() if b then b(a) else a() end end } end return { destroy = noop } end,
                 trigger_async = noop },
      bind = function(o, n) return function(...) return o[n](o, ...) end end,
      create_controller = function(name, ...)
         if name == 'stonehearth:game_master:util:choose_location_outside_town' then
            local mn, mx, cb = ...
            local s = { cb = cb, destroy = noop }
            W.searchers = W.searchers or {}
            W.searchers[#W.searchers + 1] = s
            return s
         end
         local cls = controllers[name]
         assert(cls, 'unexpected controller ' .. tostring(name))
         local o = setmetatable({ _sv = {}, __saved_variables = SV }, cls)
         if o.initialize then o:initialize() end
         if o.activate then o:activate() end
         return o
      end,
      entities = {
         get_world_grid_location = function(e) return e.loc end,
         get_world_location = function(e) return e.loc end,
         get_world_speed = function(e) return e.speed end,
         get_player_id = function(e) return e.player end,
         create_entity = function(uri, opts) return new_entity(uri, nil) end,
         destroy_entity = function(e) e.valid = false end,
         is_material = function(e, m) return m == 'animal_feed' and e.uri == 'stonehearth:resources:fodder_bag' end,
         to_world_speed = function(s) return s * 2 end,
      },
      terrain = {
         get_terrain_component = function() return { get_bounds = function() return { min = Point3(-500, 0, -500), max = Point3(500, 80, 500) } end } end,
         get_point_on_terrain = function(p) return Point3(p.x, 20, p.z) end,
         find_placement_point = function(p) return Point3(p.x, p.y, p.z), true end,
         get_entities_in_cube = function() local r = {}; for id, e in pairs(W.ents) do if e.valid then r[id] = e end end; return r end,
         place_entity = function(e, loc) if loc == nil then error('No matching overload found, candidates: place_entity(Entity, Point3)') end e.loc = loc end,
         place_entity_at_exact_location = function(e, loc) if loc == nil then error('No matching overload found') end e.loc = loc end,
      },
      mods = {},
   }
   local pop = { create_new_citizen = function() return new_entity('stonehearth:humans:male', nil) end, show_notification_for_citizen = noop }
   local citizen = new_entity('stonehearth:humans:female', Point3(0, 20, 0))
   local citizens = { each = function() local done; return function() if done then return nil end done = true; return citizen:get_id(), citizen end end }
   _G.stonehearth = {
      player = { get_non_npc_players = function() return { player_1 = {} } end, are_player_ids_hostile = function() return false end,
                 get_default_base_job = function() return 'stonehearth:jobs:worker' end },
      terrain = { get_territory = function() return { get_centroid = function() return { x = 10, y = -4 } end } end, get_sight_radius = function() return 32 end },
      town = { get_town = function() return { get_landing_location = function() return Point3(3, 15, 7) end, get_citizens = function() return citizens end } end },
      population = { get_population = function() return pop end },
      game_speed = { set_game_speed = function(_, s, u) W.speed = { s, u } return true end },
      building = { _sv = { _next_id = 12, blueprints = (function()
         local good = new_entity('bp'); good.comps['stonehearth:build2:blueprint'] = { get_bid = function() return 3 end }
         local m = { list = { { 3, good } } }
         function m:each() local i = 0; return function() i = i + 1; local x = self.list[i]; if x then return x[1], x[2] end end end
         function m:add(k, e) self.list[#self.list + 1] = { k, e } end
         return m end)() } },
      seasons = {}, weather = {}, chat = {}, traveler = {},
      ai = { create_compound_action = function(_, cls) local f = { _base_action = cls }; function f:execute() return self end; return f end, PREV = {} },
   }
   _G.require = function(name)
      if name == 'constants' then return { patrolling = { MAX_PATROL_SPEED = 3 } } end
      if name == 'ai.actions.patrol_helpers' then return { get_next_path_point = function(e) return e.wp end } end
      if name == 'lib.i18n.i18n' then return function() return { format_string = function(_, s) return s end } end end
      if name == 'stonehearth.lib.game_master.game_master_lib' then return W.GML end
      if name == 'stonehearth_ace.lib.item_quality.item_quality_lib' then return { copy_quality = noop } end
      error('not stubbed: require ' .. name)
   end
   W.GML = assert(loadstring(SRC.gml, '@' .. F.gml))()
   W.WF = assert(loadstring(SRC.formation, '@' .. F.formation))()
   W.AC = assert(loadstring(SRC.add_citizen, '@' .. F.add_citizen))()
   W.LW = assert(loadstring(SRC.wanderer, '@' .. F.wanderer))()
   W.FP = assert(loadstring(SRC.feed, '@' .. F.feed))()
   controllers['stonehearth:game_master:encounters:add_citizen'] = W.AC
   controllers[F.wanderer] = W.LW
   controllers['stonehearth_expanded_forumprobe:probe_arc'] = assert(loadstring(SRC.arc, '@stonehearth_expanded_forumprobe/probe_arc.lua'))()
   controllers['stonehearth_expanded_forumprobe:probe_node'] = assert(loadstring(SRC.node, '@stonehearth_expanded_forumprobe/probe_node.lua'))()
   radiant.mods.require = function(p)
      if p == 'stonehearth.services.server.game_master.controllers.encounters.add_citizen_encounter' then return W.AC end
      if p == 'stonehearth_ace.lib.item_quality.item_quality_lib' then return { copy_quality = noop } end
      return nil
   end
   radiant.mods.load_script = function(p)
      if p == F.formation then return W.WF end
      if p == F.wanderer then return W.LW end
      if p == 'stonehearth:actions:shepherd:feed_pasture_adjacent' or p == 'stonehearth/ai/actions/feed_pasture_adjacent_action.lua' then return W.FP end
      error('not stubbed load_script ' .. tostring(p))
   end
   -- a pasture of the player without feed
   local pasture = new_entity('stonehearth:shepherd_pasture', Point3(100, 20, 200))
   pasture.comps['stonehearth:shepherd_pasture'] = { feed = nil, get_size = function() return { x = 10, z = 8 } end,
      get_animal_feed_uri = function() return 'stonehearth:resources:fodder_bag' end, get_animal_feed_material = function() return 'animal_feed' end,
      get_feed = function(self) return self.feed end, set_feed = function(self, f) self.feed = f end,
      get_center_point = function() return Point3(105, 20, 204) end, _destroy_existing_feed = function(self) self.feed = nil end }
   W.pasture = pasture
   _G.aoc, _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace, _G.stonehearth_expanded_forumprobe = nil, nil, nil, nil
   assert(loadstring(SRC.bugfix, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.rl) do if l.ev == 'radiant:required_loaded' then l.run() end end
   W.rl = {}
   assert(loadstring(SRC.acemod, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   for _, l in ipairs(W.rl) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.run() end end
end
local function probe(phase)
   W.cfg['mods.stonehearth_expanded_forumprobe.phase'] = phase
   _G.stonehearth_expanded_forumprobe = nil
   W.rl = {}
   assert(loadstring(SRC.probe, '@stonehearth_expanded_forumprobe/stonehearth_expanded_forumprobe_server.lua'))()
   for _, l in ipairs(W.rl) do if l.ev == 'radiant:game_loaded' then l.run() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function drive_searchers()                    -- the engine's searcher: check a spot, then set it
   for _, s in ipairs(W.searchers or {}) do
      local ok, good = pcall(s.cb, 'check_location', Point3(90, 20, 90))
      if ok and good then pcall(s.cb, 'set_location', Point3(90, 20, 90)) end
   end
end
local function formation_case()                     -- leader and member both at their waypoints (0/0)
   local leader = { loc = Point3(10, 0, 10), speed = 2, is_valid = function() return true end }
   leader.wp = leader.loc
   local a = setmetatable({}, W.WF._base_action)
   a._entity, a._leader, a._leader_waypoint, a._member_waypoint = { loc = Point3(12, 0, 10) }, leader, leader.loc, Point3(12, 0, 10)
   a._max_patrol_speed = 6
   return W.WF._base_action._get_intercept_speed(a)
end

for _, on in ipairs({ true, false }) do
   local tag = on and 'on' or 'off'
   world(on)
   probe('setup')
   expect(has('stonehearth_expanded_forumprobe: phase setup (player player_1)') and has('stonehearth_expanded_forumprobe: setup running'), tag .. ': setup ran')
   expect(count('FAILED') == 0 or not on, tag .. ': no probe step failed')
   expect(has('formation setup: counting intercept speeds'), tag .. ': formation counting')
   expect(has('immigrant setup: search started (fallback spot (10,20,-4) cleared, as a load leaves it)'), tag .. ': immigrant started, field cleared')
   expect(has('wanderer setup: search started (fallback spot nil cleared, as a load leaves it)'), tag .. ': wanderer started (ACE 0.9.6.23b has no such field: it works the spot out when asked)')
   expect(has('feed check: carried feed at (-497,20,-497)') and has('inside the pasture: ' .. tostring(on)), tag .. ': feed check line')
   local s = formation_case()
   drive_searchers()
   if on then
      expect(s == 6, 'on: the 0/0 case gets the cap')
      expect(count('stonehearth_expanded_forumprobe: immigrant next step') == 1 and has('immigrant_fallback_restore: an immigrant search resumed after a load'), 'on: the immigrant arrives once')
      expect(count('stonehearth_expanded_forumprobe: wanderer next step') == 1, 'on: the wanderer arrives once (ACE 0.9.6.23b itself)')
      expect(has('pasture_feed_spot_ace: ') and has('would have dropped feed outside'), 'on: PATCH 55 moved the feed')
   else
      expect(s ~= s, 'off: stock gives NaN')
      expect(count('immigrant next step') == 0, 'off: no immigrant arrives (stock\'s callback throws)')
      expect(count('wanderer next step') == 1, 'off: the wanderer arrives (ACE 0.9.6.23b itself)')
   end
   stonehearth_expanded_forumprobe.finish()
   expect(has(string.format('formation counts: 1 intercept speeds, %d NaN reached the caller', on and 0 or 1)), tag .. ': formation counts line')
   expect(has('finish: broken blueprint entry added (key 1003,') and has('1 good entries; _next_id 12)'), tag .. ': broken entry added')
   expect(has('finish done; game paused (ok)') and W.speed and W.speed[1] == 0 and W.speed[2] == true, tag .. ': paused as a player request')
   probe('check')
   expect(has('check: services after building present: ' .. table.concat(STOCK_AFTER_BUILDING, ',') .. '; missing: none'), tag .. ': services line (stock\'s list after building)')
   expect(has('check: building service made, entries without a blueprint component: 1, _next_id 12') and has('stonehearth_expanded_forumprobe: check done'), tag .. ': building line')
end
print('PASS')

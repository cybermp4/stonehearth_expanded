-- Offline test for stonehearth_expanded_ace PATCH 219 mine_ladders_bottom_up (1.1.1, GitHub #19, the user's request
-- 2026-12-14). Real files under their real names: ACE's ace_mining_zone_component.lua (its destroy() calls the
-- _destroy_ladders the fix replaces and pins), stock's build_util, stock's LadderManager / LadderBuilder /
-- LadderBuilderDestructor with ACE's ladder manager and ladder builder patches mixed in (requests, ACE's "Remove ladder",
-- the teardown and the builder's end are the real ones). The build service's remove_ladder_command is stock's
-- (build_service.lua:1513-1524), retyped.
-- The world: a mine cut into rock (town at y 13) with two ledges; three ladders of a mining zone (owner the zone entity,
-- category 'building' as ACE's): L1 from the floor (y 1) to ledge B, L2 from B (y 5) to ledge C, L3 from C (y 9) to the
-- town; L4 is held by this zone and another one.
-- Cases:
--   wiring      in LATE_FIXES / ORDER / APPLY, default on, ACE's destroy() reaches the wrapper
--   end         the zone ends with mined items lying there: no ladder taken down, each keeps its request, tagged, with
--               ACE's "Remove ladder" (the request its user extension); L4: the zone's request let go, the other's stays
--   loot        while items lie: nothing; once fetched: the lowest (L1) only
--   order       L2 waits until L1 is gone (not while L1 is being taken down), then L3; then the group ends
--   loot cap    items still lying after two game days: the lowest comes down anyway
--   let go      a ladder another request holds too: only ours goes, no "being removed" mark, the next comes at once
--   stop        a removal not done in a game day: the rest stay, untagged, with "Remove ladder"
--   setting     ACE's setting off at the zone's end: ACE's own code (all three at once); turned off while waiting: the
--               rest stay
--   load        the waiting ladders and the one being taken down are adopted from their tags; the order goes on
--   load off    the fix switched off: the saved waiting ladders come down at the load as ACE does
--   pin         ACE's file changed (one line lower): stands down, ACE's own code runs, the saved ones come down
--   hanging     at a load: a mine ladder hanging half removed that nobody reaches (path search exhausted) is kept: one
--               request at its height, "Remove ladder", no removal mark; a reachable one is left to its teardown; a
--               player's ('common') ladder is not looked at; a search with no answer in a game hour is dropped
-- Usage: luarun.exe <lua dll> mine_ladders_bottom_up_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = nolowest | noloot | nowait | nokeep | nooverlay | nopin | nooff | noadopt | noletgo | nolootcap | nostop
--              (each removes one essential part of the fix): must FAIL
local K, A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   nolowest = { '         return fa.y < fb.y\n', '         return fa.y > fb.y\n' },
   noloot = { '   if items > 0 and now() - g.since < LOOT_WAIT then\n', '   if false then\n' },
   nolootcap = { '   if items > 0 and now() - g.since < LOOT_WAIT then\n', '   if items > 0 then\n' },
   nowait = { '      if valid(g.removing) then\n', '      if false then\n' },
   nokeep = { '               elseif hanging(b) then\n', '               elseif false then\n' },
   nooverlay = { "   b._sv.user_requested_removal = ''                                 -- (the overlay", "   -- (the overlay" },
   nopin = { 'not same_span(MZ._destroy_ladders, ML_FILE, 26, 46)', 'false' },
   nooff = { '   if setting == false then\n', '   if false then\n' },
   noadopt = { "      if held(s.handle) and t.zone and type(t.box) == 'table' then\n", '      if false then\n' },
   noletgo = { '   local alone = b:get_num_handles() == 1\n   if alone then', '   local alone = true\n   if alone then' },
   nostop = { '         if now() - (g.removing_since or now()) < GONE_WAIT then\n', '         if true then\n' },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
do   -- the fixes' functions also from LATE_FIXES (test-only line; the file is not changed)
   local hook = 'stonehearth_expanded_ace._fixes = APPLY   -- (offline tests)\n'
   local s, e = MOD_SRC:find(hook, 1, true)
   assert(s, 'the _fixes line of the mod file was not found')
   MOD_SRC = MOD_SRC:sub(1, e) .. 'stonehearth_expanded_ace._late_test = LATE_FIXES\nstonehearth_expanded_ace._order_test = ORDER\n'
         .. MOD_SRC:sub(e + 1)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m)
   if c then passes = passes + 1; print('PASS: ' .. (m:match('^[^\n]*'))) else fails = fails + 1; print('FAIL: ' .. m) end
end
local function class()
   local c = {}
   c.__index = c
   return c
end
local function nop_logger()
   return setmetatable({}, { __index = function(t, k)
      if k == 'set_entity' or k == 'set_prefix' then return function(self) return self end end
      if k == 'is_enabled' then return function() return false end end
      return function() end
   end })
end
local function mixin(into, from) for k, v in pairs(from) do if type(v) == 'function' then into[k] = v end end end
local function noop() end
local function ds() return { mark_changed = noop } end

-- Point3 / Cube3 / regions -----------------------------------------------------------------------------------------------
local P3 = {}
P3.__index = P3
local Point3
P3.__sub = function(a, b) return Point3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3.__add = function(a, b) return Point3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__tostring = function(a) return string.format('(%d,%d,%d)', a.x, a.y, a.z) end
function P3:key_value() return self.x .. ',' .. self.y .. ',' .. self.z end
Point3 = setmetatable({}, { __call = function(_, x, y, z)
   if type(x) == 'table' then return setmetatable({ x = x.x, y = x.y, z = x.z }, P3) end
   return setmetatable({ x = x, y = y, z = z }, P3)
end })
Point3.zero, Point3.one, Point3.unit_y = Point3(0, 0, 0), Point3(1, 1, 1), Point3(0, 1, 0)
local function Cube3(a, b) return { min = a, max = b } end
local function key(x, y, z) return x .. ',' .. y .. ',' .. z end
local function pkey(p) return key(p.x, p.y, p.z) end
local REG = {}
REG.__index = REG
local function region() return setmetatable({ pts = {} }, REG) end
function REG:clear() self.pts = {} end
function REG:add_point(p) self.pts[pkey(p)] = Point3(p) end
function REG:subtract_point(p) self.pts[pkey(p)] = nil end
function REG:contains(p) return self.pts[pkey(p)] ~= nil end
function REG:add_region(r) for k, p in pairs(r.pts) do self.pts[k] = Point3(p) end end
function REG:translated(d) local r = region(); for _, p in pairs(self.pts) do r:add_point(p + d) end; return r end
function REG:get_area() local n = 0; for _ in pairs(self.pts) do n = n + 1 end; return n end
function REG:empty() return next(self.pts) == nil end
function REG:get_bounds()
   local mn, mx
   for _, p in pairs(self.pts) do
      if not mn then mn, mx = Point3(p), Point3(p) end
      mn.x, mn.y, mn.z = math.min(mn.x, p.x), math.min(mn.y, p.y), math.min(mn.z, p.z)
      mx.x, mx.y, mx.z = math.max(mx.x, p.x), math.max(mx.y, p.y), math.max(mx.z, p.z)
   end
   if not mn then return Cube3(Point3(0, 0, 0), Point3(0, 0, 0)) end
   return Cube3(mn, mx + Point3.one)
end
local function boxed_region()
   local r = region()
   return { modify = function(_, fn) fn(r) end, get = function() return r end }
end

-- the world ---------------------------------------------------------------------------------------------------------------
local W
local function solid(x, y, z) return W.solid[key(x, y, z)] == true end
local function fill(x0, x1, y0, y1, z0, z1, v)
   for x = x0, x1 do for y = y0, y1 do for z = z0, z1 do W.solid[key(x, y, z)] = v ~= false or nil end end end
end
local function ent(name, o)
   local e = o or {}
   W.n = W.n + 1
   e._id = e._id or (100 + W.n)
   e._name = name
   e._valid = true
   e._comps = e._comps or {}
   function e:get_id() return self._id end
   function e:is_valid() return self._valid end
   function e:get_uri() return self._uri or ('test:' .. self._name) end
   function e:get_player_id() return self._player or '' end
   function e:get_component(n) return self._comps[n] end
   function e:get(n) return self._comps[n] end
   function e:add_component(n)
      local c = self._comps[n]
      if not c then
         c = { _name = n }
         if n == 'stonehearth:ladder' then
            function c:set_normal(v) self.normal = v; return self end
            function c:set_desired_height(h) self.desired = h; return self end
            function c:get_desired_height() return self.desired or 0 end
         elseif n == 'vertical_pathing_region' then
            function c:set_region(r) self.region = r; return self end
            function c:get_region() return self.region end
         elseif n == 'stonehearth:commands' then
            c.cmds = {}
            function c:add_command(u) if self.cmds[u] then W.dup_cmd = (W.dup_cmd or 0) + 1; return nil end; self.cmds[u] = true; return true end
            function c:has_command(u) return self.cmds[u] == true end
            function c:remove_command(u) self.cmds[u] = nil end
         end
         setmetatable(c, { __index = function(_, k) return function(self) return self end end })   -- other calls chain
         self._comps[n] = c
      end
      return c
   end
   function e:set_debug_text() end
   W.by_id[e._id] = e
   return e
end
local function place(e, p) e._loc = Point3(p); W.placed[e._id] = e end

local function world(config)
   W = { solid = {}, n = 0, by_id = {}, placed = {}, log = {}, config = config or {}, citizens = {}, tasks = 0, now = 1000,
         loop_once = {}, loaded = {}, intervals = {}, modules = {}, ace_setting = true, reach = {}, searches = {}, removes = 0 }
   _G.stonehearth_expanded_ace, _G.aoc = nil, nil
   _G.class = class
   _G.checks = noop
   _G._radiant = { csg = { Point3 = Point3, Cube3 = Cube3, Region3 = region, Color3 = {}, Point2 = {}, Rect2 = {}, Region2 = {}, Quaternion = {} },
                   voxel = {}, physics = { Physics = { CLIP_SOLID = 1 } }, om = { Mob = { HUMANOID = 1 }, Entity = 'Entity' },
                   math = { get_default_rng = function() return { get_int = function(_, a) return a end } end },
                   sim = { topology = { are_connected = function() return false end }, alloc_region3 = boxed_region,
                           get_entity_reach = function() return 4, 1 end } }
   local CONTROLLERS = {}
   local function create_controller(name, ...)
      local cls = assert(CONTROLLERS[name], 'no controller ' .. tostring(name))
      local o = setmetatable({ _sv = {}, __saved_variables = ds() }, { __index = cls })
      if o.initialize then o:initialize() end
      if o.create then o:create(...) end
      if o.activate then o:activate() end
      local user_destroy = cls.destroy
      o.destroy = function(self)
         if self._dead then return end
         self._dead = true
         if user_destroy then user_destroy(self) end
         setmetatable(self, nil)
         self.destroy = noop
      end
      return o
   end
   _G.radiant = {
      class = class, mixin = mixin, is_server = true, _root_entity_id = 1,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = nop_logger },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               merge_into_table = function(a, b) for k, v in pairs(b or {}) do a[k] = v end; return a end,
               is_string = function(v) return type(v) == 'string' end, is_a = function() return true end },
      get_realtime = function() return 0 end,
      create_controller = create_controller,
      on_game_loop_once = function(_, fn) W.loop_once[#W.loop_once + 1] = fn; return { destroy = noop } end,
      events = { listen = function() return { destroy = noop } end,
                 listen_once = function(obj, ev, fn) if ev == 'radiant:game_loaded' then W.loaded[#W.loaded + 1] = fn end; return { destroy = noop } end,
                 trigger = noop, trigger_async = noop },
      effects = { run_effect = function() W.effects = (W.effects or 0) + 1; return { stop = function() W.effects = W.effects - 1 end } end },
      terrain = {
         in_bounds = function(p) return p.y >= 0 end,
         is_blocked = function(p) return solid(p.x, p.y, p.z) end,
         is_standable = function(p) return not solid(p.x, p.y, p.z) and solid(p.x, p.y - 1, p.z) end,
         get_entities_at_point = function(p)
            local out = {}
            if solid(p.x, p.y, p.z) then out[1] = W.root end
            for id, e in pairs(W.placed) do if e._valid and e._loc == p then out[id] = e end end
            return out
         end,
         get_entities_in_cube = function(c, filter)
            local out = {}
            for id, e in pairs(W.placed) do
               local p = e._loc
               if e._valid and p.x >= c.min.x and p.x < c.max.x and p.y >= c.min.y and p.y < c.max.y and p.z >= c.min.z and p.z < c.max.z
                     and (not filter or filter(e)) then
                  out[id] = e
               end
            end
            return out
         end,
         place_entity_at_exact_location = function(e, p) place(e, p) end,
      },
      entities = {
         create_entity = function(uri, o)
            local owner = o and o.owner
            local pl = type(owner) == 'string' and owner or (type(owner) == 'table' and owner:get_player_id()) or ''
            return ent(uri, { _uri = uri, _player = pl })
         end,
         destroy_entity = function(e) e._valid = false; W.placed[e._id] = nil end,
         get_world_grid_location = function(e) return e._loc and Point3(e._loc) end,
         get_world_location = function(e) return e._loc and Point3(e._loc) end,
         get_player_id = function(e) return e:get_player_id() end,
         get_entity = function(id) return W.by_id[id] end,
         get_entity_data = function(e, k) return e._data and e._data[k] end,
      },
      mods = { require = function(n) return W.modules[n] end, load_script = function(n) return W.modules[n] end },
   }
   _G.require = function(n)
      local m = W.modules[n] or W.modules['stonehearth.' .. n] or W.modules[n:gsub('^stonehearth%.', '')]
      if m == nil then error('test require: no module ' .. tostring(n)) end
      return m
   end
   W.modules['constants'] = { construction = {} }
   W.modules['lib.csg.csg_lib'] = {}
   W.modules['stonehearth.lib.csg.csg_lib'] = {}
   W.modules['stonehearth.lib.landmark.landmark_lib'] = {}
   W.modules['lib.building.fixture_utils'] = {}
   local function load(path, name, src) return assert(loadstring(src or read(path), '@' .. name))() end
   W.load = load
   local BU = load(K .. '/lib/build_util.lua', 'stonehearth/lib/build_util.lua')
   W.modules['lib.build_util'] = BU
   W.modules['stonehearth.lib.build_util'] = BU
   local LM = load(K .. '/services/server/build/ladder_manager.lua', 'stonehearth/services/server/build/ladder_manager.lua')
   local LB = load(K .. '/services/server/build/ladder_builder.lua', 'stonehearth/services/server/build/ladder_builder.lua')
   local LBD = load(K .. '/services/server/build/ladder_builder_destructor.lua', 'stonehearth/services/server/build/ladder_builder_destructor.lua')
   mixin(LM, load(A .. '/monkey_patches/ace_ladder_manager.lua', 'stonehearth_ace/monkey_patches/ace_ladder_manager.lua'))
   mixin(LB, load(A .. '/monkey_patches/ace_ladder_builder.lua', 'stonehearth_ace/monkey_patches/ace_ladder_builder.lua'))
   CONTROLLERS['stonehearth:build:ladder_builder'] = LB
   CONTROLLERS['stonehearth:build:ladder_builder:destructor'] = LBD
   local lm = setmetatable({ _sv = {}, __saved_variables = ds() }, { __index = LM })
   lm:initialize()
   W.LM = lm
   local town = { get_task_group = function() return true end, set_requested_task = noop,
                  get_banner = function() return W.banner end,
                  create_task_for_group = function()
                     W.tasks = W.tasks + 1
                     local t = {}
                     function t:set_source() return self end
                     function t:start() return self end
                     function t:destroy() W.tasks = W.tasks - 1 end
                     return t
                  end }
   local pop = { get_citizens = function() local list = W.citizens
                    return { each = function() local i = 0; return function() i = i + 1; if list[i] then return list[i]:get_id(), list[i] end end end } end }
   _G.stonehearth = {
      build = { _sv = { ladder_manager = lm },
                request_ladder_to = function(self, ...) return self._sv.ladder_manager:request_ladder_to(...) end,
                remove_ladder_command = function(self, session, response, ladder_entity)   -- stock build_service.lua:1513-1524
                   W.removes = W.removes + 1
                   local ladder = ladder_entity:get_component('stonehearth:ladder')
                   if ladder then
                      local base = radiant.entities.get_world_grid_location(ladder_entity)
                      self._sv.ladder_manager:remove_user_extension(base, session.player_id)
                   end
                   return true
                end },
      town = { get_town = function() return town end },
      population = { get_population = function(_, p) if p == 'player_1' then return pop end return nil end },
      ai = { reconsider_entity = noop },
      calendar = { set_interval = function(_, reason, d, fn)
                      local t = { fn = fn, alive = true }
                      function t:destroy() self.alive = false end
                      W.intervals[#W.intervals + 1] = t
                      return t
                   end,
                   get_elapsed_time = function() return W.now end },
      presence = { get_color_integer = function() return 0 end },
      client_state = { get_client_gameplay_setting = function(_, player, mod, k, default)
                          if mod == 'stonehearth_ace' and k == 'auto_remove_mining_zone_ladders' then return W.ace_setting end
                          return default
                       end },
   }
   W.root = ent('root', { _id = 1 })
   W.by_id[1] = W.root
   -- the rock (town at y 13), the mine dug out of it (x -3..3, z -3..3, y 1..12), ledge B (z 1..3, top 5), ledge C (z 2..3,
   -- top 9)
   fill(-12, 12, 0, 12, -12, 12)
   fill(-3, 3, 1, 12, -3, 3, false)
   fill(-3, 3, 1, 4, 1, 3)
   fill(-3, 3, 5, 8, 2, 3)
   W.T = ent('T', { _player = 'player_1' })
   W.T._comps['stonehearth:pathfinder'] = { find_path_to_entity = function(_, from, target, solved, exhausted)
      local s = { from = from, target = target, solved = solved, exhausted = exhausted }
      W.searches[#W.searches + 1] = s
      local r = W.reach[target]
      if r == true then solved() elseif r == false then exhausted() end      -- nil: no answer yet
      return { destroy = function() s.destroyed = true end }
   end }
   place(W.T, Point3(8, 13, 8))
   W.citizens = { W.T }
   W.banner = ent('banner', { _player = 'player_1' })
   place(W.banner, Point3(9, 13, 9))
end

-- ACE's mining zone component on a stock-like class (ACE mixes its monkey patch into stock's class the same way)
local MZ_NAME = 'stonehearth_ace/monkey_patches/ace_mining_zone_component.lua'
local function load_mz(shift)
   local MZ = class()
   MZ.__user_destroy = noop
   W.modules['stonehearth.components.mining_zone.mining_zone_component'] = MZ
   local src = read(A .. '/monkey_patches/ace_mining_zone_component.lua')
   if shift then src = '\n' .. src end
   mixin(MZ, W.load(nil, MZ_NAME, src))
   W.MZ = MZ
   return MZ
end
local function load_mod()
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   return stonehearth_expanded_ace
end
local function apply()
   local m = load_mod()
   local fn = m._late_test.mine_ladders_bottom_up
   assert(type(fn) == 'function', 'no fix mine_ladders_bottom_up')
   W.status = fn()
   W.S = m._mine_ladders
   W.order = m._order_test
   W.fixes = m._fixes
   return W.status
end
local function flush()
   local l = W.loop_once
   W.loop_once = {}
   for _, fn in ipairs(l) do fn() end
end
local function tick(n)
   flush()
   for _ = 1, n or 1 do
      W.now = W.now + 600
      local live
      for _, t in ipairs(W.intervals) do if t.alive then live = t end end
      if live then live.fn() end
   end
end
local function logged(pat) for _, l in ipairs(W.log) do if l:find(pat, 1, true) then return true end end return false end
local function last_log(pat) local r; for _, l in ipairs(W.log) do if l:find(pat, 1, true) then r = l end end return r end
local function builder_at(p) return W.LM._sv.ladder_builders[p:key_value()] end
local function teardown(b)                                          -- the workers' teardown, rung by rung
   local guard = 0
   while b.vpr_is_empty and not b:vpr_is_empty() and guard < 100 do
      b:shrink_ladder('up', 1)
      b:_update_build_mode()
      guard = guard + 1
   end
end
local function mode(p) local b = builder_at(p); return b and b:get_build_mode() end
local function removing(p) local b = builder_at(p); return b ~= nil and b._sv.user_requested_removal ~= '' and b:get_build_mode() == 'teardown'
   and b:_get_climb_to() == nil end
local function stands(p)   -- built, no removal asked, held by a request at its height
   local b = builder_at(p)
   if not b then return false end
   local l = b:get_ladder()
   local area = l:get_component('vertical_pathing_region'):get_region():get():get_area()
   local c = b:_get_climb_to()
   return area > 0 and c ~= nil and c.y + 1 == area and b._sv.user_requested_removal == ''
end
local function tags()
   local out = {}
   for _, b in pairs(W.LM._sv.ladder_builders) do
      for _, h in ipairs(b._sv.ladder_handles) do
         local t = h._sv._stonehearth_expanded_mine_ladder
         if t then out[#out + 1] = { h = h, t = t, b = b } end
      end
   end
   return out
end
local function has_cmd(p)
   local b = builder_at(p)
   local cc = b and b:get_ladder():get_component('stonehearth:commands')
   return cc ~= nil and cc:has_command('stonehearth:commands:remove_ladder')
end

local F1, F2, F3, F4 = Point3(0, 1, 0), Point3(-1, 5, 1), Point3(-2, 9, 2), Point3(2, 1, -2)
local function mine(opts)   -- the zone, its three ladders (built) and L4 (also another zone's); items lying on the floor
   opts = opts or {}
   world(opts.config)
   load_mz(opts.shift)
   apply()
   local zone = ent('zone', { _player = 'player_1' })
   place(zone, Point3(0, 0, 0))
   local zr = boxed_region()
   zr:modify(function(r) for x = -3, 3 do for y = 1, 12 do for z = -3, 3 do r:add_point(Point3(x, y, z)) end end end end)
   local zc = setmetatable({ _entity = zone, _sv = { region = zr, _ladder_handles = {} }, __saved_variables = ds() }, { __index = W.MZ })
   local function req(top, n)
      local h = W.LM:request_ladder_to(zone, top, n, {})
      table.insert(zc._sv._ladder_handles, h)
      return h
   end
   W.h1 = req(Point3(0, 4, 0), Point3(0, 0, -1))
   W.h2 = req(Point3(-1, 8, 1), Point3(0, 0, -1))
   W.h3 = req(Point3(-2, 12, 2), Point3(0, 0, -1))
   W.h4 = req(Point3(2, 6, -2), Point3(0, 0, 1))
   W.other = W.LM:request_ladder_to(ent('zone2', { _player = 'player_1' }), Point3(2, 6, -2), Point3(0, 0, 1), {})
   for _, b in pairs(W.LM._sv.ladder_builders) do b:insta_build() end
   W.items = {}
   for i = 1, (opts.items or 2) do
      local it = ent('stone' .. i, { _data = { ['stonehearth:item'] = { clearable = true } } })
      it._comps.mob = { get_parent = function() return W.root end }
      place(it, Point3(i - 2, 1, -1))
      W.items[i] = it
   end
   W.zc, W.zone = zc, zone
   return zc
end
local function end_zone() W.zc:destroy() end                         -- ACE's destroy (:20-24) -> _destroy_ladders
local function fetch_items() for _, it in ipairs(W.items) do radiant.entities.destroy_entity(it) end end
local function reload(config, shift)                                -- a load: the save's state, a fresh mod and classes
   W.config = config or {}
   W.intervals, W.loop_once, W.loaded = {}, {}, {}
   load_mz(shift)
   apply()
   for _, fn in ipairs(W.loaded) do fn() end
   flush()
end

-- wiring ----------------------------------------------------------------------------------------------------------------
do
   mine()
   expect(W.status == nil and logged('mine_ladders_bottom_up: on ('), 'wiring: applied, its "on" line (' .. tostring(W.status) .. ')')
   local ord, after
   for i, n in ipairs(W.order or {}) do if n == 'mine_ladders_bottom_up' then ord = i end; if n == 'egg_hunt_ladders' then after = i end end
   expect(ord and after and ord == after + 1 and W.fixes and W.fixes.mine_ladders_bottom_up ~= nil,
         'wiring: in ORDER after egg_hunt_ladders, and in APPLY')
   expect(W.MZ.destroy ~= nil and W.MZ._destroy_ladders ~= nil and W.MZ._ace_old_destroy == W.MZ.__user_destroy,
         'wiring: ACE\'s destroy() in place, its _destroy_ladders replaced')
end

-- end / loot / order ----------------------------------------------------------------------------------------------------
do
   mine()
   end_zone()
   expect(stands(F1) and stands(F2) and stands(F3) and W.removes == 0, 'end: no ladder taken down at the zone\'s end')
   local t = tags()
   expect(#t == 3, 'end: the three requests tagged (' .. #t .. ')')
   expect(builder_at(F1)._sv.user_extension_handle == W.h1 and has_cmd(F1) and has_cmd(F2) and has_cmd(F3),
         'end: each the user extension (ACE\'s hack) with "Remove ladder"')
   expect(builder_at(F4) and #builder_at(F4)._sv.ladder_handles == 1 and builder_at(F4)._sv.ladder_handles[1] == W.other and stands(F4),
         'end: L4: the zone\'s request let go, the other zone\'s holds it')
   expect(W.zc._sv._ladder_handles == nil, 'end: the zone\'s list cleared (as ACE)')
   expect(logged('its 3 ladder(s) come down the lowest first') and logged('(2 lie there now'), 'end: logged ('
         .. tostring(last_log('come down')) .. ')')
   tick(3)
   expect(stands(F1) and stands(F2) and stands(F3) and W.removes == 0 and logged('3 ladder(s) wait while 2 mined item(s) lie'),
         'loot: nothing while the items lie')
   fetch_items()
   tick(1)
   expect(removing(F1) and stands(F2) and stands(F3) and W.removes == 1, 'loot: fetched: the lowest (L1) only ('
         .. tostring(last_log('takes down')) .. ')')
   expect(#tags() == 2 and tags()[1].t.removing == builder_at(F1):get_ladder():get_id(), 'order: the others\' tags name the one being taken down')
   tick(3)
   expect(removing(F1) and stands(F2) and W.removes == 1, 'order: L2 waits while L1 is being taken down')
   teardown(builder_at(F1))
   expect(builder_at(F1) == nil, 'order: L1 gone (the builder\'s own end)')
   tick(1)
   expect(removing(F2) and stands(F3) and W.removes == 2, 'order: then L2')
   teardown(builder_at(F2)); tick(1)
   expect(removing(F3) and W.removes == 3, 'order: then L3')
   teardown(builder_at(F3)); tick(1)
   expect(next(W.S.groups) == nil and logged('all its ladders are down') and #tags() == 0, 'order: the group ends')
   tick(1)
   local live = 0
   for _, iv in ipairs(W.intervals) do if iv.alive then live = live + 1 end end
   expect(live == 0, 'order: the check timer stops')
   expect(stands(F4), 'order: L4 (the other zone\'s) still stands')
end

-- loot cap --------------------------------------------------------------------------------------------------------------
do
   mine()
   end_zone()
   tick(6 * 24 * 2 - 2)
   expect(stands(F1) and W.removes == 0, 'loot cap: still waiting just before two game days')
   tick(3)
   expect(removing(F1) and stands(F2) and W.removes == 1, 'loot cap: after two game days the lowest comes down anyway')
end

-- let go ----------------------------------------------------------------------------------------------------------------
do
   mine({ items = 0 })
   end_zone()
   local crafter = W.LM:request_ladder_to('player_1', Point3(0, 4, 0), Point3(0, 0, -1), { category = 'common' })
   tick(1)
   local b1 = builder_at(F1)
   expect(b1 and #b1._sv.ladder_handles == 1 and b1._sv.ladder_handles[1] == crafter and stands(F1),
         'let go: L1 is held by another request: ours let go, the ladder stands, no "being removed" mark')
   tick(1)
   expect(removing(F2) and W.removes == 1, 'let go: the next (L2) at the next check, not waiting for L1 (' .. tostring(last_log('lets go of')) .. ')')
end

-- stop ------------------------------------------------------------------------------------------------------------------
do
   mine({ items = 0 })
   end_zone()
   tick(1)
   expect(removing(F1), 'stop: L1 being taken down')
   tick(6 * 24 + 1)
   expect(next(W.S.groups) == nil and #tags() == 0 and stands(F2) and stands(F3) and has_cmd(F2) and W.removes == 1,
         'stop: not done in a game day: the rest stay, untagged, with "Remove ladder" (' .. tostring(last_log('was not taken down')) .. ')')
end

-- setting ---------------------------------------------------------------------------------------------------------------
do
   mine()
   W.ace_setting = false
   end_zone()
   expect(next(W.S.groups) == nil and #tags() == 0 and has_cmd(F1) and stands(F1), 'setting: ACE\'s setting off at the end: ACE\'s own code (they stay, with "Remove ladder")')
   mine({ items = 0 })
   W.ace_setting = true
   end_zone()
   W.ace_setting = false
   tick(1)
   expect(next(W.S.groups) == nil and #tags() == 0 and stands(F1) and stands(F2) and stands(F3) and W.removes == 0,
         'setting: turned off while they wait: all stay')
end

-- load ------------------------------------------------------------------------------------------------------------------
do
   mine({ items = 0 })
   end_zone()
   tick(1)
   expect(removing(F1) and #tags() == 2, 'load: saved with L1 being taken down, L2 and L3 waiting')
   reload()
   expect(W.S.n.adopted == 2 and W.S.groups[W.zone:get_id()] and W.S.groups[W.zone:get_id()].removing ~= nil,
         'load: both adopted, with the one being taken down (' .. tostring(last_log('loaded game holds')) .. ')')
   tick(2)
   expect(removing(F1) and stands(F2), 'load: L2 still waits for L1')
   teardown(builder_at(F1)); tick(1)
   expect(removing(F2) and stands(F3), 'load: then L2')
end
do
   mine({ items = 0 })
   end_zone()
   reload({ ['mods.stonehearth.stonehearth_expanded_mine_ladders_bottom_up'] = 0 })
   expect(type(W.status) == 'string' and W.status:find('off', 1, true) == 1, 'load off: not applied (' .. tostring(W.status) .. ')')
   expect(#tags() == 0 and removing(F1) and removing(F2) and removing(F3) and logged('3 mine ladder(s) saved waiting come down now'),
         'load off: the saved ones come down at the load as ACE does')
end

-- pin -------------------------------------------------------------------------------------------------------------------
do
   mine({ items = 0 })
   end_zone()
   reload(nil, true)
   expect(type(W.status) == 'string' and W.status:find('not ACE', 1, true), 'pin: stands down on a changed ACE file (' .. tostring(W.status) .. ')')
   expect(#tags() == 0 and removing(F1) and removing(F2) and removing(F3), 'pin: the saved ones come down at the load')
   mine({ shift = true })
   end_zone()
   expect(removing(F1) and removing(F2) and removing(F3) and #tags() == 0, 'pin: a zone ending: ACE\'s own code (all at once)')
end

-- hanging ---------------------------------------------------------------------------------------------------------------
do
   mine({ items = 0 })
   W.ace_setting = false
   W.MZ._destroy_ladders(W.zc)                                       -- (nothing: ACE's setting-off branch; then ACE's own:)
   for _, p in ipairs({ F1, F2, F3 }) do
      local b = builder_at(p)
      stonehearth.build:remove_ladder_command({ player_id = 'player_1' }, nil, b:get_ladder())   -- ACE's auto-remove (:36)
   end
   local player_ladder = W.LM:request_ladder_to('player_1', Point3(3, 4, 0), Point3(0, 0, -1), { category = 'common', user_removable = true })
   player_ladder:get_builder():insta_build()
   stonehearth.build:remove_ladder_command({ player_id = 'player_1' }, nil, player_ladder:get_builder():get_ladder())
   expect(removing(F1) and removing(F2) and removing(F3) and removing(Point3(3, 1, 0)), 'hanging: four ladders half removed in the save')
   W.reach[builder_at(F1)._sv.ladder_dst_proxy] = false               -- L1, L2: nobody reaches them; L3: reached
   W.reach[builder_at(F2)._sv.ladder_dst_proxy] = false
   W.reach[builder_at(F3)._sv.ladder_dst_proxy] = true
   W.ace_setting = true
   local area1 = builder_at(F1):get_ladder():get_component('vertical_pathing_region'):get_region():get():get_area()
   reload()
   expect(#W.searches == 3, 'hanging: three searches, the player\'s own ladder not looked at (' .. #W.searches .. ')')
   expect(W.searches[1] and W.searches[1].from == Point3(9, 13, 9), 'hanging: from the town banner')
   expect(stands(F1) and stands(F2) and W.S.n.kept == 2, 'hanging: the two nobody reaches are kept, standing at their height ('
         .. tostring(last_log('is kept')) .. ')')
   local b1 = builder_at(F1)
   expect(#b1._sv.ladder_handles == 1 and b1._sv.user_extension_handle == b1._sv.ladder_handles[1] and has_cmd(F1)
         and b1:get_ladder():get_component('vertical_pathing_region'):get_region():get():get_area() == area1,
         'hanging: one request at its height, "Remove ladder", no rung lost')
   expect(b1._sv.user_requested_removal == '' and (W.dup_cmd or 0) == 0, 'hanging: no removal mark, no duplicate command')
   expect(removing(F3) and removing(Point3(3, 1, 0)), 'hanging: the reached one and the player\'s go on being removed')
   stonehearth.build:remove_ladder_command({ player_id = 'player_1' }, nil, b1:get_ladder())
   expect(removing(F1), 'hanging: "Remove ladder" on a kept one takes it down again')
end
do
   mine({ items = 0 })
   W.ace_setting = false
   W.MZ._destroy_ladders(W.zc)
   stonehearth.build:remove_ladder_command({ player_id = 'player_1' }, nil, builder_at(F1):get_ladder())
   W.ace_setting = true
   reload()                                                           -- (W.reach empty: the search does not answer)
   expect(#W.S.searches == 1, 'no answer: the search waits')
   tick(5)
   expect(#W.S.searches == 1 and removing(F1), 'no answer: still waits within a game hour')
   tick(2)
   expect(#W.S.searches == 0 and W.searches[1].destroyed and removing(F1) and logged('no answer in a game hour'),
         'no answer: dropped after a game hour, the ladder left as it is')
end

print(string.format('%s: %d passed, %d failed', fails == 0 and 'PASS' or 'FAIL', passes, fails))
os.exit(fails == 0 and 0 or 1)

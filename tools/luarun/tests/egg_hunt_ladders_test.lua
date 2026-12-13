-- Offline test for stonehearth_expanded_ace PATCH 200 egg_hunt_ladders (the user's request 2026-12-05: a Firstbloom egg
-- ordered collected that no hearthling can reach gets one ladder, as mining does). Real files under their real names:
-- ACE's TransformComponent (its _create_transform_tasks is what the fix wraps and pins), stock's build_util
-- (get_ladder_base, get_min_ladder_height), stock's LadderManager / LadderBuilder / LadderBuilderDestructor with ACE's
-- ladder manager and ladder builder patches mixed in (the requests, their release and the teardown are the real ones).
-- The world is a block grid (ground at y = 0) with plateaus, a pit and a low ledge; the topology is a model of the
-- engine's: standable cells joined by steps of one block (level, one up, one down) and by finished ladders (foot to the
-- cell above the top rung on the wall side); an egg counts as reached when its own cell or a level neighbour is.
-- Cases:
--   wiring           in LATE_FIXES / ORDER / APPLY, default on, tools\playtest.ps1 turns it on
--   unreachable      plateau edge egg A: no request after one check, exactly one after two (foot below the edge, top rung
--                    one below the egg's cell, normal away from the cliff), none more after further checks
--   interior         plateau egg B 5 blocks from every edge: one ladder at the nearest edge, the walked box holds the egg
--   pit              egg C at the bottom of a pit: one ladder on the pit floor up to one below the rim
--   reachable        egg E on the ground: never a request
--   no answer        while the topology call throws: no ladder (a throw is no "no")
--   reach            egg D on a 3-high ledge edge (in reach from the ground below, stock's pick-up ladder rule): none
--   building site    egg F on an unfinished building: none;   water   egg W whose every foot is in water: none
--   other player     an egg owned by another player: not taken up
--   cap              a 4th unreachable egg waits while 3 egg ladders stand; gets its ladder after one is released
--   release          collected egg A: kept while a hearthling stands on its plateau, released once it is down (the real
--                    builder goes to teardown and is destroyed when the rungs are gone); cancelled egg B and the hunt's
--                    end (eggs C, J destroyed): released; nothing tagged is left
--   vanished         a ladder destroyed under a wanted egg: a second request (MAX_PER_EGG 2), not a third
--   load             a load adopts the saved request of a wanted egg (no second ladder), releases the one whose egg is
--                    gone (after its hearthling is down) and a stale duplicate; with the switch off every saved one is
--                    released at the load and _create_transform_tasks stays ACE's
--   pin              a changed ACE file (one line lower) stands the fix down, and saved requests are released at the load
--   order only       the order is the only trigger (the user 2026-12-05: no ladder before the egg was found and ordered
--                    collected), each in a world of its own on plateau A's top (unreachable, a ladder spot exists):
--                    R0 ACE's data: the 9 hidden containers carry the egg-hunt script and no request_action, the plain
--                       egg a request_action, none auto_request
--                    R1 a hidden container, not ordered or with the player's id on it: no record, no reachability
--                       question about it, no ladder; revealed (a new plain egg, not ordered): none; that egg ordered:
--                       one after two checks
--                    R2 a plain egg nobody ordered (made / loaded: _create_transform_tasks as post_activate, again and
--                       again): no record, no question, no ladder
--                    R3 ordered, one "nobody reaches it" check, cancelled: the record goes at once, no further question,
--                       no ladder
--                    R3b ordered, one check, cancelled and ordered again before the next check: the new order needs two
--                       checks of its own (ACE's code before 2026-12-05 kept the old strike: a ladder after one)
--                    R4 ordered and unreachable: none after one check, one after two, still exactly one after 30 more,
--                       and no further reachability question while its request stands
--                    R5 a load: a saved request whose egg is not ordered in the save is released, never adopted, and
--                       the egg gets no new one
-- Usage: luarun.exe <lua dll> egg_hunt_ladders_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = strikes | noguard | nocap | noadopt | noreach | nosite | notag | nocancel | offwrap | nopin | owner | throwno
--              | noaction | noorder | nocancelall | nodrop | onlyone | adoptunordered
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
   strikes = { 'local STRIKES = 2 ', 'local STRIKES = 1 ' },
   noguard = { '      elseif not up_there(rec) then\n', '      elseif true then\n' },
   nocap = { '   if ladders_of(player) >= MAX_LADDERS then\n', '   if false then\n' },
   noadopt = { '      if player and keeps_ladder(s.handle) and not (rec and rec.handle) then\n', '      if false then\n' },
   noreach = { '               if cur.d == 0 and rungs < egg_min then\n', '               if false then\n' },
   nosite = { '   if on_building_site(loc) then\n', '   if false then\n' },
   notag = { '   h._sv[EL_TAG] = { egg = rec.id', '   h._sv.x = { egg = rec.id' },
   nocancel = { "      return to_release(rec, 'its collection was cancelled')\n", "      return\n" },
   offwrap = { "   if not opted_in('stonehearth_expanded_egg_hunt_ladders', 1) then\n", "   if false then\n" },
   nopin = { 'not same_span(TC._create_transform_tasks, EL_FILE, 141, 168)', 'false' },
   owner = { "      if owner ~= nil and owner ~= '' and owner ~= player then\n", "      if false then\n" },
   throwno = { '      local ok, r = pcall(topo.are_connected, c, target)\n      if ok then\n         answered = true\n',
               '      local ok, r = pcall(topo.are_connected, c, target)\n      answered = true\n      if ok then\n' },
   -- the order is the only trigger
   noaction = { '   if type(data) ~= \'table\' or data.transform_script ~= EL_SCRIPT or not data.request_action then\n',
                '   if type(data) ~= \'table\' or data.transform_script ~= EL_SCRIPT then\n' },
   noorder = { "   if type(p) == 'string' and p ~= '' then\n      return p\n   end\n   return nil\n", "   return 'player_1'\n" },
   nocancelall = { "      rec.strikes = 0\n      if rec.handle then\n         start()                                                      -- the next check releases its ladder\n      else\n         S.eggs[id] = nil                                             -- no ladder: nothing left to do for it\n      end\n",
                   "      start()\n",
                   "   local player = wanted(egg)\n   if not player then\n      return to_release(rec, 'its collection was cancelled')\n   end\n",
                   "   local player = wanted(egg) or rec.player\n" },
   nodrop = { "      rec.strikes = 0\n      if rec.handle then\n         start()                                                      -- the next check releases its ladder\n      else\n         S.eggs[id] = nil                                             -- no ladder: nothing left to do for it\n      end\n",
              "      start()\n" },
   adoptunordered = { '      local player = egg and valid(egg) and wanted(egg)\n', '      local player = egg and valid(egg) and (wanted(egg) or t.player)\n' },
   onlyone = { "         log('egg_hunt_ladders: the ladder of egg ' .. tostring(rec.id) .. ' is gone (taken down or destroyed)')\n      end\n      return\n   end\n",
               "         log('egg_hunt_ladders: the ladder of egg ' .. tostring(rec.id) .. ' is gone (taken down or destroyed)')\n      end\n   end\n" },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
   if m[3] then mutate(m[3], m[4]) end
end
do   -- the fixes' functions also from LATE_FIXES (test-only line; the file is not changed)
   local hook = 'stonehearth_expanded_ace._fixes = APPLY   -- (offline tests)\n'
   local s, e = MOD_SRC:find(hook, 1, true)
   assert(s, 'the _fixes line of the mod file was not found')
   MOD_SRC = MOD_SRC:sub(1, e) .. 'stonehearth_expanded_ace._late_test = LATE_FIXES\n' .. MOD_SRC:sub(e + 1)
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

-- Point3 / Cube3 ----------------------------------------------------------------------------------------------------------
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
local UP = Point3.unit_y
local function key(x, y, z) return x .. ',' .. y .. ',' .. z end
local function pkey(p) return key(p.x, p.y, p.z) end

-- regions (alloc_region3): a set of points ------------------------------------------------------------------------------
local REG = {}
REG.__index = REG
local function region()
   return setmetatable({ pts = {} }, REG)
end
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
local function boxed_region()   -- _radiant.sim.alloc_region3()
   local r = region()
   return { modify = function(_, fn) fn(r) end, get = function() return r end }
end

-- the world ---------------------------------------------------------------------------------------------------------------
local W
local SIZE = 24
local function solid(x, y, z) return W.solid[key(x, y, z)] == true end
local function fill(x0, x1, y0, y1, z0, z1, v)
   for x = x0, x1 do for y = y0, y1 do for z = z0, z1 do W.solid[key(x, y, z)] = v ~= false or nil end end end
   W.version = W.version + 1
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
            function c:set_desired_height(h) self.desired = h; W.version = W.version + 1; return self end
            function c:get_desired_height() return self.desired or 0 end
         elseif n == 'vertical_pathing_region' then
            function c:set_region(r) self.region = r; return self end
            function c:get_region() return self.region end
         elseif n == 'mob' then
            function c:get_allow_vertical_adjacent() return self.vertical == true end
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

-- topology model: labels the standable cells joined by steps (level / one up / one down) and finished ladders
local function standable(x, y, z) return not solid(x, y, z) and solid(x, y - 1, z) end
local function ladder_links()
   local links = {}
   local lm = W.LM
   for _, b in pairs(lm._sv.ladder_builders) do
      local l = b._sv.ladder
      if l and l:is_valid() then
         local vpr = l:get_component('vertical_pathing_region'):get_region():get()
         local desired = l:get_component('stonehearth:ladder'):get_desired_height()
         local area = vpr:get_area()
         if area > 0 and area >= desired then
            local base = l._loc
            local n = l:get_component('stonehearth:ladder').normal
            local top = Point3(base.x, base.y + area - 1, base.z)
            local exit = top + UP - n
            links[#links + 1] = { pkey(base), pkey(exit) }
         end
      end
   end
   return links
end
local function labels()
   local stamp = W.version .. ':' .. #ladder_links()
   if W.lab and W.lab_stamp == stamp then return W.lab end
   local lab, color = {}, 0
   local extra = {}
   for _, l in ipairs(ladder_links()) do
      extra[l[1]] = extra[l[1]] or {}; table.insert(extra[l[1]], l[2])
      extra[l[2]] = extra[l[2]] or {}; table.insert(extra[l[2]], l[1])
   end
   for x = -SIZE, SIZE do for z = -SIZE, SIZE do for y = 1, 14 do
      if standable(x, y, z) and not lab[key(x, y, z)] then
         color = color + 1
         local q = { { x, y, z } }
         lab[key(x, y, z)] = color
         local h = 1
         while h <= #q do
            local c = q[h]; h = h + 1
            local function try(nx, ny, nz)
               local k = key(nx, ny, nz)
               if math.abs(nx) <= SIZE and math.abs(nz) <= SIZE and not lab[k] and standable(nx, ny, nz) then
                  lab[k] = color; q[#q + 1] = { nx, ny, nz }
               end
            end
            for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
               for dy = -1, 1 do try(c[1] + d[1], c[2] + dy, c[3] + d[2]) end
            end
            for _, k in ipairs(extra[key(c[1], c[2], c[3])] or {}) do
               local a, b, cc = k:match('^(-?%d+),(-?%d+),(-?%d+)$')
               try(tonumber(a), tonumber(b), tonumber(cc))
            end
         end
      end
   end end end
   W.lab, W.lab_stamp = lab, stamp
   return lab
end
local function are_connected(unit, target)
   W.topo_calls = W.topo_calls + 1
   W.topo_by[target] = (W.topo_by[target] or 0) + 1                   -- (questions about each egg)
   if W.topo_throws and getmetatable(target) ~= P3 then error('topology not ready (test)') end   -- (calls about an egg)
   local lab = labels()
   local u = lab[pkey(unit._loc)]
   if not u then return false end
   if type(target) == 'table' and getmetatable(target) == P3 then
      return lab[pkey(target)] == u
   end
   local p = target._loc
   for _, d in ipairs({ Point3(0, 0, 0), Point3(1, 0, 0), Point3(-1, 0, 0), Point3(0, 0, 1), Point3(0, 0, -1) }) do
      if lab[pkey(p + d)] == u then return true end
   end
   return false
end

local function world(config)
   W = { solid = {}, version = 0, n = 0, by_id = {}, placed = {}, log = {}, config = config or {}, citizens = {}, tasks = 0,
         loop_once = {}, loaded = {}, intervals = {}, topo_calls = 0, topo_by = {}, modules = {} }
   _G.stonehearth_expanded_ace, _G.aoc = nil, nil
   _G.class = class
   _G.checks = noop
   _G._radiant = { csg = { Point3 = Point3, Cube3 = Cube3, Region3 = region, Color3 = {}, Point2 = {}, Rect2 = {}, Region2 = {}, Quaternion = {} },
                   voxel = {}, physics = { Physics = { CLIP_SOLID = 1 } }, om = { Mob = { HUMANOID = 1 }, Entity = 'Entity' },
                   math = { get_default_rng = function() return { get_int = function(_, a) return a end } end },
                   sim = { topology = { are_connected = are_connected }, alloc_region3 = boxed_region,
                           get_entity_reach = function() return 4, 1 end } }
   local CONTROLLERS = {}
   W.controllers = CONTROLLERS
   local function create_controller(name, ...)
      local cls = assert(CONTROLLERS[name], 'no controller ' .. tostring(name))
      local o = setmetatable({ _sv = {}, __saved_variables = ds() }, { __index = cls })
      if o.initialize then o:initialize() end
      if o.create then o:create(...) end
      if o.activate then o:activate() end
      local user_destroy = cls.destroy
      o.destroy = function(self)                                       -- a destroyed controller has no methods left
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
               is_string = function(v) return type(v) == 'string' end },
      get_realtime = function() return 0 end,
      create_controller = create_controller,
      on_game_loop_once = function(_, fn) W.loop_once[#W.loop_once + 1] = fn; return { destroy = noop } end,
      events = { listen = function() return { destroy = noop } end,
                 listen_once = function(obj, ev, fn) if ev == 'radiant:game_loaded' then W.loaded[#W.loaded + 1] = fn end; return { destroy = noop } end,
                 trigger = noop, trigger_async = noop },
      effects = { run_effect = function() return { stop = noop } end },
      terrain = {
         in_bounds = function(p) return p.y >= 0 end,
         is_blocked = function(p) return solid(p.x, p.y, p.z) end,
         is_standable = function(p) return standable(p.x, p.y, p.z) end,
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
         create_entity = function(uri, o) local e = ent(uri, { _uri = uri, _player = o and type(o.owner) == 'string' and o.owner or '' }); return e end,
         destroy_entity = function(e) e._valid = false; W.placed[e._id] = nil; W.version = W.version + 1 end,
         get_world_grid_location = function(e) return e._loc and Point3(e._loc) end,
         get_player_id = function(e) return e:get_player_id() end,
         get_entity = function(id) return W.by_id[id] end,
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
   W.modules['lib.building.fixture_utils'] = {}
   W.modules['stonehearth_ace.lib.transform.transform_lib'] = {}
   W.modules['stonehearth.lib.loot_table.loot_table'] = {}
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
      build = { _sv = { ladder_manager = lm }, request_ladder_to = function(self, ...) return self._sv.ladder_manager:request_ladder_to(...) end },
      town = { get_town = function() return town end },
      population = { get_population = function(_, p) if p == 'player_1' then return pop end return nil end },
      ai = { reconsider_entity = noop },
      calendar = { set_interval = function(_, reason, d, fn)
                      local t = { fn = fn, alive = true }
                      function t:destroy() self.alive = false end
                      W.intervals[#W.intervals + 1] = t
                      return t
                   end },
      presence = { get_color_integer = function() return 0 end },
      client_state = {},
   }
   W.root = ent('root', { _id = 1 })                                  -- the terrain's entity (radiant._root_entity_id)
   W.by_id[1] = W.root
   -- the terrain: ground y 0; plateaus / pit / ledge (see the header)
   fill(-SIZE, SIZE, 0, 0, -SIZE, SIZE)
   fill(5, 9, 1, 5, -2, 2)             -- A: top 6
   fill(10, 20, 1, 6, 10, 20)          -- B: top 7
   fill(-24, -12, 1, 4, -24, -12)      -- C: raised ground, top 5 ...
   fill(-19, -17, 1, 4, -19, -17, false)   -- ... with a 3x3 pit down to y 1
   fill(-10, -6, 1, 3, 8, 12)          -- D: a 3-high ledge, top 4
   fill(-4, 0, 1, 5, 14, 18)           -- F: top 6 (a building site on it)
   fill(18, 22, 1, 5, -12, -8)         -- W: top 6, water all around its foot
   fill(-2, 2, 1, 5, -22, -18)         -- J: top 6
   for x = 17, 23 do for z = -13, -7 do
      if x == 17 or x == 23 or z == -13 or z == -7 then
         local water = ent('water', { _comps = { ['stonehearth:water'] = {} } })
         place(water, Point3(x, 1, z))
      end
   end end
   local site = ent('structure', { _comps = { ['stonehearth:build2:structure'] = { get_owning_building = function()
         return W.building end } } })
   W.building = ent('building', { _comps = { ['stonehearth:build2:building'] = { completed = function() return W.building_done == true end } } })
   place(site, Point3(-2, 5, 16))
   -- hearthlings of player_1: G on the ground, T on the raised ground around the pit, U the collector
   W.G = ent('G', { _player = 'player_1' }); place(W.G, Point3(-5, 1, -5))
   W.T = ent('T', { _player = 'player_1' }); place(W.T, Point3(-14, 5, -14))
   W.U = ent('U', { _player = 'player_1' }); place(W.U, Point3(-6, 1, -6))
   W.citizens = { W.G, W.T, W.U }
end

local EGG_DATA = { command = 'stonehearth_ace:commands:transform:firstbloom:collect_egg', transform_uri = '', kill_entity = true,
                   request_action = 'stonehearth_ace:transform', request_action_overlay_effect = 'stonehearth:effects:loot_effect',
                   transforming_worker_effect = 'carry_pickup', auto_request = false,
                   transform_script = 'stonehearth_ace:scripts:transform:firstbloom:egg_hunt' }
local TC_NAME = 'stonehearth_ace/components/transform/transform_component.lua'
local function load_tc(shift)
   local src = read(A .. '/components/transform/transform_component.lua')
   if shift then src = '\n' .. src end
   local TC = W.load(nil, TC_NAME, src)
   W.modules['stonehearth_ace.components.transform.transform_component'] = TC
   W.TC = TC
   return TC
end
local function load_mod()
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   return stonehearth_expanded_ace
end
local function apply()
   local m = load_mod()
   local fn = m._late_test.egg_hunt_ladders
   assert(type(fn) == 'function', 'no fix egg_hunt_ladders')
   W.status = fn()
   W.S = m._egg_ladders
   return W.status
end
-- an egg at p with ACE's transform component; owner: its player id ('' as ACE makes them)
local function egg(name, p, owner, sv)
   local e = ent(name, { _player = owner or '' })
   e:add_component('mob').vertical = true                            -- placed_object mixin: allow_vertical_adjacent
   place(e, p)
   local tc = setmetatable({ _entity = e, _sv = sv or { option_overrides = {}, _is_transformable_player_id = false }, __saved_variables = ds(),
                             _transform_data = EGG_DATA, _all_transform_data = EGG_DATA }, { __index = W.TC })
   e._comps['stonehearth_ace:transform'] = tc
   return e
end
local function order(e, player)                                     -- the "Collect egg" command (or its cancel)
   local tc = e:get_component('stonehearth_ace:transform')
   tc._sv._is_transformable_player_id = player or false               -- what _set_transformable stores, then:
   tc:_create_transform_tasks()
end
local function flush()
   local l = W.loop_once
   W.loop_once = {}
   for _, fn in ipairs(l) do fn() end
end
local function tick(n)
   flush()
   for _ = 1, n or 1 do
      local live
      for _, t in ipairs(W.intervals) do if t.alive then live = t end end
      if live then live.fn() end
   end
end
local function builders()
   local out = {}
   for k, b in pairs(W.LM._sv.ladder_builders) do out[#out + 1] = b end
   return out
end
local function n_builders() return #builders() end
local function tagged()
   local out = {}
   for _, b in ipairs(builders()) do
      for _, h in ipairs(b._sv.ladder_handles) do
         local t = h._sv._stonehearth_expanded_egg_ladder
         if t then out[#out + 1] = { h = h, t = t, b = b } end
      end
   end
   return out
end
local function request_of(e)
   for _, r in ipairs(tagged()) do if r.t.egg == e:get_id() then return r end end
   return nil
end
local function n_requests_of(e)
   local c = 0
   for _, r in ipairs(tagged()) do if r.t.egg == e:get_id() then c = c + 1 end end
   return c
end
local function build_all()
   for _, b in ipairs(builders()) do if b.insta_build then b:insta_build() end end
   W.version = W.version + 1
end
local function teardown(b)                                          -- the workers' teardown, rung by rung
   local guard = 0
   while b.vpr_is_empty and not b:vpr_is_empty() and guard < 100 do
      b:shrink_ladder('up', 1)
      b:_update_build_mode()
      guard = guard + 1
   end
   W.version = W.version + 1
end
local function logged(pat) for _, l in ipairs(W.log) do if l:find(pat, 1, true) then return true end end return false end
local function move(c, p) c._loc = Point3(p); W.version = W.version + 1 end

-- wiring ------------------------------------------------------------------------------------------------------------------
do
   local function listed(pat) return MOD_SRC:find(pat, 1, true) ~= nil end
   expect(listed("                'egg_hunt_ladders',\n") and listed('   egg_hunt_ladders      = LATE_FIXES.egg_hunt_ladders,\n')
         and listed('LATE_FIXES.egg_hunt_ladders = (function()'), 'egg_hunt_ladders is in LATE_FIXES, ORDER and APPLY')
   local okp, ps = pcall(read, 'tools/playtest.ps1')
   expect(okp and ps:find("stonehearth_expanded_egg_hunt_ladders = '1'", 1, true) ~= nil, 'tools\\playtest.ps1 turns egg_hunt_ladders on')
   local fn, err = loadstring(MOD_SRC, '=mod')
   expect(fn ~= nil, 'the mod file compiles: ' .. tostring(err))
end

-- main world: requests, cap, release ----------------------------------------------------------------------------------------
world()
local TC0 = load_tc()
local inner = TC0._create_transform_tasks
expect(apply() == nil, 'default on: applied (' .. tostring(W.status) .. ')')
expect(TC0._create_transform_tasks ~= inner, '_create_transform_tasks is wrapped')
local eA = egg('eggA', Point3(5, 6, 0))          -- plateau A, west edge
local eB = egg('eggB', Point3(15, 7, 15))        -- plateau B centre
local eC = egg('eggC', Point3(-18, 1, -18))      -- pit floor
local eD = egg('eggD', Point3(-10, 4, 10))       -- 3-high ledge edge
local eE = egg('eggE', Point3(0, 1, -10))        -- the ground
local eF = egg('eggF', Point3(-2, 6, 16))        -- building site on plateau F
local eW = egg('eggW', Point3(20, 6, -10))       -- plateau W, water at every foot
local eK = egg('eggK', Point3(9, 6, 0), 'player_2')   -- plateau A east edge, another player's egg
for _, e in ipairs({ eA, eB, eC, eD, eE, eF, eW, eK }) do order(e, 'player_1') end
expect(W.tasks == 8, 'ACE made the 8 transform tasks (' .. W.tasks .. ')')
local n_eggs = 0
for _ in pairs(W.S.eggs) do n_eggs = n_eggs + 1 end
expect(n_eggs == 7, '7 eggs noted (the other player\'s egg not): ' .. n_eggs)
expect(logged('egg_hunt_ladders: patched code is running'), 'logs "patched code is running"')
W.topo_throws = true                             -- a topology call about the egg that throws is no answer: never a "no"
tick(3)
expect(n_builders() == 0, 'the topology throws: no ladder after 3 checks (' .. n_builders() .. ')')
W.topo_throws = false
tick(1)
expect(n_builders() == 0, 'one check: no ladder yet (' .. n_builders() .. ')')
tick(1)
local rA, rB, rC = request_of(eA), request_of(eB), request_of(eC)
expect(rA and rB and rC and #tagged() == 3, 'two checks: one request each for A, B, C (' .. #tagged() .. ' requests)')
if rA then
   local b = rA.b
   local ladder = b._sv.ladder
   expect(ladder._loc == Point3(4, 1, 0) and rA.h:get_climb_to() == Point3(4, 5, 0)
         and ladder:get_component('stonehearth:ladder').normal == Point3(-1, 0, 0) and ladder:get_player_id() == 'player_1',
         'A: foot (4,1,0), up to (4,5,0) (one below the egg, one out), normal away from the cliff, the player\'s ladder: '
         .. tostring(ladder._loc) .. ' ' .. tostring(rA.h:get_climb_to()) .. ' ' .. tostring(ladder:get_component('stonehearth:ladder').normal))
   expect(b:get_category() == 'common' and b:get_build_mode() == 'build', 'A: a common ladder in build mode (' .. tostring(b:get_category()) .. ', ' .. tostring(b:get_build_mode()) .. ')')
end
if rB then
   local base, to = rB.b._sv.ladder._loc, rB.h:get_climb_to()
   local n = rB.b._sv.ladder:get_component('stonehearth:ladder').normal
   local exit = to + UP - n
   expect(base.y == 1 and to.y == 6 and exit.y == 7 and exit.x >= 10 and exit.x <= 20 and exit.z >= 10 and exit.z <= 20
         and (math.abs(exit.x - 15) == 5 or math.abs(exit.z - 15) == 5),
         'B: one ladder at the nearest edge (5 steps from the egg), 6 rungs up to the plateau: ' .. tostring(base) .. ' -> ' .. tostring(to) .. ' exit ' .. tostring(exit))
   local bx = rB.t.box
   expect(bx and bx.x0 <= 15 and bx.x1 >= 15 and bx.z0 <= 15 and bx.z1 >= 15 and bx.y0 == 7, 'B: the walked box holds the egg')
end
if rC then
   local base, to = rC.b._sv.ladder._loc, rC.h:get_climb_to()
   expect(base.y == 1 and to.y == 4 and base.x >= -19 and base.x <= -17 and base.z >= -19 and base.z <= -17,
         'C: a ladder on the pit floor up to one below the rim: ' .. tostring(base) .. ' -> ' .. tostring(to))
end
expect(not request_of(eD) and logged('within reach from the ground below'), 'D (3-high ledge, in reach from below): no ladder, logged')
expect(not request_of(eE), 'E (reachable): no ladder')
expect(not request_of(eF) and logged('unfinished building'), 'F (unfinished building): no ladder, logged')
expect(not request_of(eW) and logged('no ladder spot'), 'W (every foot in water): no ladder, logged')
expect(not request_of(eK), 'K (another player\'s egg): no ladder')
tick(3)
expect(#tagged() == 3 and n_requests_of(eA) == 1 and n_requests_of(eB) == 1 and n_requests_of(eC) == 1, 'three more checks: still one request per egg')
-- the cap
local eJ = egg('eggJ', Point3(0, 6, -20))
order(eJ, 'player_1')
tick(3)
expect(not request_of(eJ) and logged('3 egg ladders stand already'), 'cap: J waits while 3 egg ladders stand')
-- built: A reachable; the collector climbs up, collects (the egg is destroyed)
build_all()
expect(are_connected(W.G, eA), 'A reachable over its finished ladder (topology model)')
move(W.U, Point3(6, 6, 0))
radiant.entities.destroy_entity(eA)
tick(1)
expect(request_of(eA) ~= nil and rA.b:get_ladder():get_component('stonehearth:ladder'):get_desired_height() > 0,
      'A collected, the collector still up there: its ladder stays')
tick(2)
expect(request_of(eA) ~= nil, '... for as long as it stays up there')
expect(not request_of(eJ), 'cap: J still waits (A\'s ladder still stands)')
move(W.U, Point3(-6, 1, -6))
tick(1)
expect(request_of(eA) == nil and rA.b:get_build_mode() == 'teardown' and rA.b:get_ladder():get_component('stonehearth:ladder'):get_desired_height() == 0,
      'collector down: A\'s request released, its ladder goes to teardown (' .. tostring(rA.b:get_build_mode()) .. ')')
expect(logged('released the ladder of egg ' .. eA:get_id()), 'the release is logged')
teardown(rA.b)
local gone = true
for _, b in ipairs(builders()) do if b == rA.b then gone = false end end
expect(gone, 'A\'s ladder builder is destroyed once the rungs are down')
tick(1)
expect(request_of(eJ) ~= nil, 'cap: J gets its ladder once A\'s came down')
-- cancel B
order(eB, false)
expect(W.S.eggs[eB:get_id()] ~= nil, 'cancelled B: still tracked until the next check')
tick(1)
expect(request_of(eB) == nil, 'B\'s collection cancelled: its request released')
-- the hunt ends: C and J destroyed
radiant.entities.destroy_entity(eC)
radiant.entities.destroy_entity(eJ)
tick(1)
expect(#tagged() == 0, 'hunt over (C, J destroyed): no egg request left (' .. #tagged() .. ')')
local left = 0
for _ in pairs(W.S.eggs) do left = left + 1 end
expect(left == 4 and #W.S.out == 0, 'still tracked: D, E, F, W (wanted, no ladder); no release waiting (' .. left .. ', ' .. #W.S.out .. ')')
-- the building is finished: F gets its ladder an hour later
W.building_done = true
tick(14)
expect(request_of(eF) ~= nil, 'F: its building finished, a ladder after the hour\'s wait')

-- a ladder that vanished under a wanted egg: one more, not two ------------------------------------------------------------------
world()
load_tc()
apply()
local eV = egg('eggV', Point3(5, 6, 0))
order(eV, 'player_1')
tick(2)
local r1 = request_of(eV)
expect(r1 ~= nil, 'vanished: first ladder')
if r1 then r1.b:destroy_immediately() end
tick(1)
tick(2)
local r2 = request_of(eV)
expect(r2 ~= nil and r2.b ~= (r1 and r1.b) and n_requests_of(eV) == 1, 'vanished: a second ladder after the first was destroyed')
if r2 then r2.b:destroy_immediately() end
tick(4)
expect(request_of(eV) == nil and logged('ladders already'), 'vanished: no third ladder (2 per egg)')

-- load ---------------------------------------------------------------------------------------------------------------------
local function saved_world()
   world()
   load_tc()
   apply()
   local a = egg('eggA', Point3(5, 6, 0))
   local b = egg('eggB', Point3(15, 7, 15))
   order(a, 'player_1'); order(b, 'player_1')
   tick(2)
   build_all()
   move(W.U, Point3(15, 7, 14))                                     -- on plateau B
   radiant.entities.destroy_entity(b)
   tick(1)                                                          -- B waits for U
   return a, b
end
local function reload(config)                                      -- a load: the save's state, a fresh mod and fresh classes
   W.config = config or {}
   W.intervals, W.loop_once, W.loaded = {}, {}, {}
   load_tc()
   apply()
   for _, e in pairs(W.by_id) do                                    -- the restored eggs' post_activate
      local tc = e._valid and e:get_component('stonehearth_ace:transform')
      if tc then
         local nt = setmetatable({ _entity = e, _sv = tc._sv, __saved_variables = ds(), _transform_data = EGG_DATA, _all_transform_data = EGG_DATA },
                                 { __index = W.TC })
         e._comps['stonehearth_ace:transform'] = nt
         nt:_create_transform_tasks()
      end
   end
   for _, fn in ipairs(W.loaded) do fn() end
end
do
   local a, b = saved_world()
   expect(request_of(a) and request_of(b), 'load: the save holds the requests of A (wanted) and B (egg gone, waiting)')
   reload()
   expect(W.S.eggs[a:get_id()] and W.S.eggs[a:get_id()].handle and #W.S.out == 1, 'load: A\'s request adopted, B\'s waits for its release')
   tick(3)
   expect(n_requests_of(a) == 1 and request_of(b) ~= nil, 'load: no second ladder for A; B\'s kept while U is up there')
   move(W.U, Point3(-6, 1, -6))
   tick(1)
   expect(n_requests_of(a) == 1 and request_of(b) == nil, 'load: B\'s released once U is down')
   radiant.entities.destroy_entity(a)
   tick(1)
   expect(#tagged() == 0, 'load: A collected after the load: released')
end
do
   local a, b = saved_world()
   reload({ ['mods.stonehearth.stonehearth_expanded_egg_hunt_ladders'] = 0 })
   expect(type(W.status) == 'string' and W.status:find('off', 1, true) == 1, 'switch off: not applied (' .. tostring(W.status) .. ')')
   expect(W.TC._create_transform_tasks == nil or not W.S or next(W.S.eggs) == nil, 'switch off: no egg taken up')
   expect(#tagged() == 0 and logged('released 2 egg ladder request(s) saved by an earlier session'), 'switch off: both saved requests released at the load')
end
do
   local a = saved_world()
   local extra = W.LM:request_ladder_to('player_1', Point3(4, 4, 0), Point3(-1, 0, 0), { category = 'common' })
   extra._sv._stonehearth_expanded_egg_ladder = { egg = a:get_id(), player = 'player_1', box = request_of(a).t.box }
   reload()
   move(W.U, Point3(-6, 1, -6))
   tick(1)
   expect(n_requests_of(a) == 1, 'load: a stale second request for A is released, one stays (' .. n_requests_of(a) .. ')')
end

-- the order is the only trigger (the user 2026-12-05: no ladder before the egg was found and ordered collected) -----------
do   -- R0: ACE's own data
   local names = { 'bark', 'basket', 'buried', 'leaves', 'mug', 'planter_pot', 'sack', 'stone', 'urn' }
   local bad = {}
   for _, n in ipairs(names) do
      local okr, j = pcall(read, A .. '/entities/gizmos/firstbloom/hunt_egg_' .. n .. '/hunt_egg_' .. n .. '.json')
      if not okr or not j:find('"transform_script": "stonehearth_ace:scripts:transform:firstbloom:egg_hunt"', 1, true)
            or j:find('"request_action"', 1, true) or not j:find('"auto_request": false', 1, true) then
         bad[#bad + 1] = n
      end
   end
   local okp, jp = pcall(read, A .. '/entities/gizmos/firstbloom/hunt_egg/hunt_egg.json')
   expect(#bad == 0 and okp and jp:find('"request_action": "stonehearth_ace:transform"', 1, true) ~= nil and jp:find('"auto_request": false', 1, true) ~= nil,
         'R0 ACE data: the 9 hidden containers have the egg-hunt script and no request_action, the plain egg has one, none auto_request (bad: '
         .. table.concat(bad, ', ') .. ')')
end
-- ACE's hunt_egg_basket.json transform data (the 9 containers differ only in the effect / command text)
local HIDDEN_DATA = { transform_uri = 'stonehearth_ace:gizmos:firstbloom:hunt_egg', command = 'stonehearth_ace:commands:transform:firstbloom:reveal',
                      transform_effect = 'stonehearth:effects:poof_effect', transform_script = 'stonehearth_ace:scripts:transform:firstbloom:egg_hunt',
                      auto_request = false }
local function order_world()
   world()
   load_tc()
   apply()
   return W.S
end
local function made(e) e:get_component('stonehearth_ace:transform'):_create_transform_tasks() end   -- (post_activate: made / loaded)
local function noted(e) return W.S.eggs[e:get_id()] ~= nil end
local function asked(e) return W.topo_by[e] or 0 end
do   -- R1: hidden containers
   order_world()
   local function hidden(name, p)
      local e = egg(name, p)
      local tc = e:get_component('stonehearth_ace:transform')
      tc._transform_data, tc._all_transform_data, tc._compiled_options = HIDDEN_DATA, HIDDEN_DATA, nil
      return e
   end
   local h1 = hidden('basket', Point3(5, 6, 0))                      -- plateau A's top, nobody reaches it
   local h2 = hidden('urn', Point3(7, 6, 1))
   made(h1)
   made(h2)
   order(h2, 'player_1')                                             -- even with the player's id on it
   tick(6)
   expect(not noted(h1) and not noted(h2) and asked(h1) == 0 and asked(h2) == 0 and n_builders() == 0,
         'R1 hidden containers (not ordered / with the player\'s id): no record, no reachability question, no ladder ('
         .. tostring(noted(h1)) .. ' ' .. tostring(noted(h2)) .. ', questions ' .. asked(h1) .. ' ' .. asked(h2) .. ', ladders ' .. n_builders() .. ')')
   h1._valid = false                                                 -- revealed: ACE makes a plain egg in its place
   W.placed[h1._id] = nil
   local p = egg('revealed', Point3(5, 6, 0))
   made(p)
   tick(4)
   expect(not noted(p) and asked(p) == 0 and n_builders() == 0, 'R1 the revealed egg, not ordered yet: none (' .. asked(p) .. ' questions, ' .. n_builders() .. ' ladders)')
   order(p, 'player_1')
   tick(1)
   local one = n_builders()
   tick(1)
   expect(one == 0 and n_requests_of(p) == 1 and n_builders() == 1, 'R1 the revealed egg ordered: none after one check, one after two (' .. one .. ', ' .. n_builders() .. ')')
end
do   -- R2: a plain egg nobody ordered
   order_world()
   local e = egg('unordered', Point3(5, 6, 0))
   made(e)
   tick(3)
   made(e)                                                           -- (as a load: post_activate again)
   tick(5)
   expect(not noted(e) and asked(e) == 0 and n_builders() == 0,
         'R2 a plain egg nobody ordered: no record, no reachability question, no ladder (' .. asked(e) .. ' questions, ' .. n_builders() .. ' ladders)')
end
do   -- R3: cancelled before the second check
   order_world()
   local e = egg('cancelled', Point3(5, 6, 0))
   order(e, 'player_1')
   tick(1)
   local q1 = asked(e)
   order(e, false)                                                   -- the order cancelled
   local gone = not noted(e)
   tick(6)
   expect(q1 > 0 and gone and asked(e) == q1 and n_builders() == 0,
         'R3 ordered, one check, cancelled: the record goes at once, no question after, no ladder (questions ' .. q1 .. ' -> ' .. asked(e)
         .. ', record gone ' .. tostring(gone) .. ', ladders ' .. n_builders() .. ')')
end
do   -- R3b: cancelled and ordered again between two checks
   order_world()
   local e = egg('reordered', Point3(5, 6, 0))
   order(e, 'player_1')
   tick(1)
   order(e, false)
   order(e, 'player_1')
   tick(1)
   local after_one = n_builders()
   tick(1)
   expect(after_one == 0 and n_requests_of(e) == 1 and n_builders() == 1,
         'R3b cancelled and ordered again before the next check: the new order needs two checks of its own (after one: '
         .. after_one .. ', after two: ' .. n_builders() .. ')')
end
do   -- R4: ordered and unreachable twice -> one ladder
   order_world()
   local e = egg('ordered', Point3(5, 6, 0))
   order(e, 'player_1')
   tick(1)
   local after_one = n_builders()
   tick(1)
   local after_two, q2 = n_requests_of(e), asked(e)
   tick(30)
   expect(after_one == 0 and after_two == 1 and n_requests_of(e) == 1 and n_builders() == 1,
         'R4 ordered and unreachable: none after one check, one after two, exactly one after 30 more (' .. after_one .. ', '
         .. after_two .. ', ' .. n_requests_of(e) .. ')')
   expect(asked(e) == q2 and not logged('can reach egg ' .. e:get_id() .. '; no ladder'),
         'R4 while its ladder request stands the egg is not checked again (questions ' .. q2 .. ' -> ' .. asked(e) .. ')')
end
do   -- R5: a load with a saved request whose egg is not ordered (the order gone from the save's state)
   local a = saved_world()
   a:get_component('stonehearth_ace:transform')._sv._is_transformable_player_id = false
   reload()
   local adopted, q0 = W.S.eggs[a:get_id()] ~= nil, asked(a)
   tick(2)
   local left = n_requests_of(a)
   tick(6)
   expect(not adopted and left == 0 and n_requests_of(a) == 0 and asked(a) == q0,
         'R5 a load: the saved request of an egg not ordered is released, not adopted, no new one, no question about it (adopted '
         .. tostring(adopted) .. ', requests ' .. left .. ' -> ' .. n_requests_of(a) .. ', questions after the load ' .. (asked(a) - q0) .. ')')
end

-- pin ----------------------------------------------------------------------------------------------------------------------
do
   world()
   load_tc(true)
   local st = apply()
   expect(type(st) == 'string' and st:find('is not ACE', 1, true) ~= nil, 'a changed ACE file: stands down (' .. tostring(st) .. ')')
   expect(#W.loaded == 1, 'stood down: saved requests are released at the load')
end
-- switch off from the start: ACE's function stays
do
   world({ ['mods.stonehearth.stonehearth_expanded_egg_hunt_ladders'] = 0 })
   local TC = load_tc()
   local orig = TC._create_transform_tasks
   apply()
   expect(TC._create_transform_tasks == orig, 'switch off: _create_transform_tasks is ACE\'s')
   local e = egg('eggOff', Point3(5, 6, 0))
   order(e, 'player_1')
   tick(4)
   expect(n_builders() == 0, 'switch off: no ladder for an unreachable egg')
end

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAILED') else print('PASS (0 failures)') end

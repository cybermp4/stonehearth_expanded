-- Offline test for the B8 fix in patches\smod\stonehearth\services\client\subterranean_view\subterranean_view_service.lua
-- (AOC list V-1111: slice / x-ray stack overflow for an entity standing on its own child). Loads the real stock
-- 1.1.0.949 file and our patched copy, each with and without ACE 0.9.6.21b's mixin
-- (monkey_patches/ace_subterranean_view_service.lua, its terrain_slice_buildings setting off and on), builds scenes of
-- entities (parent chains, locations, solid / platform / no collision, terrain blocks, visible or not), then:
--  A. the loop scene (an entity on the terrain, out of the visible volume, standing on its own solid child): stock
--     overflows ("stack overflow"); patched answers false, logs one line, and later questions work
--  B. 600 random scenes, every entity asked: wherever stock gives an answer, patched gives the same one (stock and
--     ACE variants); wherever stock overflows, patched gives a boolean
--  C. support searches (calls with ignore_entities) go straight to the stock body: no bookkeeping left behind
-- Usage: luarun.exe <lua dll> xray_self_support_test.lua <stock subterranean_view_service.lua> <patched copy>
--        <ACE ace_subterranean_view_service.lua>
local STOCK_PATH, PATCHED_PATH, ACE_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, PATCHED_SRC, ACE_SRC = read(STOCK_PATH), read(PATCHED_PATH), read(ACE_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local LOG = {}
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end

-- points
local PM = {}
PM.__index = PM
local function P(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
PM.__sub = function(a, b) return P(a.x - b.x, a.y - b.y, a.z - b.z) end
PM.__tostring = function(a) return a.x .. ',' .. a.y .. ',' .. a.z end
function PM:get_xyz() return self.x, self.y, self.z end

local SCENE                                          -- the current scene
local SOLID, PLATFORM, NONE = 'solid', 'platform', 'none'

_G.class = class
_G._radiant = { csg = { Point3 = setmetatable({ unit_y = P(0, 1, 0) }, { __call = function(_, x, y, z) return P(x, y, z) end }),
                        Cube3 = {}, Region3 = {} },
                om = { RegionCollisionShape = { SOLID = SOLID, PLATFORM = PLATFORM, NONE = NONE } },
                dm = { TraceCategories = {} } }
_G.radiant = {
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) LOG[#LOG + 1] = m end },
   terrain = {
      is_terrain = function(p) return SCENE.terrain_blocks[tostring(p)] == true end,
      get_entities_at_point = function(p)
         local r = {}
         for _, e in ipairs(SCENE.entities) do
            if e._world and tostring(e._world) == tostring(p) then r[e._id] = e end
         end
         return r
      end,
   },
   mods = {},
}
_G.require = function(p)
   if p == 'constants' then return {} end
   if p == 'lib.csg.csg_lib' then return {} end
   error('unexpected require ' .. tostring(p))
end
_G.stonehearth_ace = { gameplay_settings = { get_gameplay_setting = function() return SCENE.ace_slice_buildings end } }

-- load a service class: stock or patched, with or without ACE's mixin
local function service(src, with_ace)
   _G.SubterraneanViewService = nil
   local SVS = assert(loadstring(src, '@stonehearth/services/client/subterranean_view/subterranean_view_service.lua'))()
   SVS = SVS or _G.SubterraneanViewService
   if with_ace then
      radiant.mods.require = function() return SVS end
      local Ace = assert(loadstring(ACE_SRC, '@stonehearth_ace/monkey_patches/ace_subterranean_view_service.lua'))()
      for k, v in pairs(Ace) do if type(v) == 'function' then SVS[k] = v end end   -- radiant.mixin (functions, also the saved old one)
   end
   function SVS:_is_in_visible_volume(location) return SCENE.visible[tostring(location)] == true end
   return setmetatable({}, SVS)
end

-- entities
local function entity(id)
   local e = { _id = id, _comps = {} }
   function e:get_id() return self._id end
   function e:get_component(name) return self._comps[name] end
   e.__tostring = nil
   return e
end
local function make_scene(spec)
   local terrain = entity(0)
   terrain._comps.terrain = {}
   SCENE = { entities = {}, terrain_blocks = spec.terrain_blocks or {}, visible = spec.visible or {}, ace_slice_buildings = spec.ace }
   local by_id = { [0] = terrain }
   for _, d in ipairs(spec.entities) do
      local e = entity(d.id)
      by_id[d.id] = e
      SCENE.entities[#SCENE.entities + 1] = e
   end
   for _, d in ipairs(spec.entities) do
      local e = by_id[d.id]
      e._world = d.at and P(d.at[1], d.at[2], d.at[3]) or nil
      local parent = d.parent and by_id[d.parent] or nil
      e._comps.mob = { get_parent = function() return parent end,
                       get_world_grid_location = function() return e._world end }
      if d.rcs and d.rcs ~= NONE then
         e._comps.region_collision_shape = { get_region_collision_type = function() return d.rcs end }
      end
      if d.building then e._comps['stonehearth:building'] = {} end
   end
   return SCENE
end
local function ask(svc, e)
   local ok, r = pcall(svc._calculate_visible, svc, e)
   if ok then return r end
   if tostring(r):find('stack overflow', 1, true) then return 'overflow' end
   error('unexpected error: ' .. tostring(r))
end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(LOG, ' / '), 2) end end

-- A: the loop scene. Entity 1 on the terrain at (0,5,0), not visible; its child 2 (solid) sits at (0,4,0) under it.
local LOOP = { entities = { { id = 1, parent = 0, at = { 0, 5, 0 } }, { id = 2, parent = 1, at = { 0, 4, 0 }, rcs = SOLID } } }
for _, with_ace in ipairs({ false, true }) do
   for _, ace_setting in ipairs({ false, true }) do
      if with_ace or not ace_setting then
         LOOP.ace = ace_setting
         local scene = make_scene(LOOP)
         local stock = service(STOCK_SRC, with_ace)
         local r_stock = ask(stock, scene.entities[1])
         LOG = {}
         local patched = service(PATCHED_SRC, with_ace)
         local r = ask(patched, scene.entities[1])
         local label = (with_ace and 'ACE' or 'stock') .. (with_ace and (' setting ' .. tostring(ace_setting)) or '')
         if with_ace and ace_setting then
            -- ACE's own path (slice buildings on) never searches supports: no loop in stock either
            expect(r_stock == false and r == false, 'A: ' .. label .. ': both answer false')
         else
            expect(r_stock == 'overflow', 'A: ' .. label .. ': stock overflows (' .. tostring(r_stock) .. ')')
            expect(r == false, 'A: ' .. label .. ': patched answers false (' .. tostring(r) .. ')')
            local lines = 0
            for _, l in ipairs(LOG) do if l:find('depends on itself', 1, true) then lines = lines + 1 end end
            expect(lines == 1, 'A: ' .. label .. ': one log line')
            expect(next(patched._stonehearth_expanded_visible_busy) == nil, 'A: ' .. label .. ': nothing left marked busy')
            expect(ask(patched, scene.entities[2]) == false and ask(patched, scene.entities[1]) == false, 'A: later questions work')
            -- the same scene with the entity visible: stock and patched both true (no support search)
            scene.visible['0,5,0'] = true
            expect(ask(stock, scene.entities[1]) == true and ask(patched, scene.entities[1]) == true, 'A: visible entity -> true')
         end
      end
   end
end

-- B: random scenes
local seed = 9001
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
local stats = { asked = 0, overflow = 0, same = 0 }
local RCS = { SOLID, PLATFORM, NONE, NONE }
for round = 1, 600 do
   local n = rnd(7)
   local spec = { entities = {}, terrain_blocks = {}, visible = {} }
   for id = 1, n do
      local parent = 0
      if id > 1 and rnd(3) == 1 then parent = rnd(id - 1) end         -- parents come first: a tree, no parent loop
      local at = { rnd(2) - 1, rnd(4), rnd(2) - 1 }
      if rnd(8) == 1 then parent, at = nil, nil end                   -- not in the world (no parent, no location)
      spec.entities[id] = { id = id, parent = parent, at = at, rcs = RCS[rnd(4)], building = rnd(12) == 1 }
   end
   for x = 0, 1 do for y = 0, 4 do for z = 0, 1 do
      if rnd(5) == 1 then spec.terrain_blocks[x .. ',' .. y .. ',' .. z] = true end
      if rnd(4) == 1 then spec.visible[x .. ',' .. y .. ',' .. z] = true end
   end end end
   -- make the self-support case common: sometimes put a child right under its parent
   if n >= 2 and rnd(2) == 1 then
      local c = spec.entities[n]
      local par = spec.entities[rnd(n - 1)]
      if par.at and par.parent ~= nil then
         c.parent = par.id
         c.at = { par.at[1], par.at[2] - 1, par.at[3] }
         c.rcs = SOLID
      end
   end
   for _, with_ace in ipairs({ false, true }) do
      spec.ace = with_ace and rnd(2) == 1
      local scene = make_scene(spec)
      local stock, patched = service(STOCK_SRC, with_ace), service(PATCHED_SRC, with_ace)
      for _, e in ipairs(scene.entities) do
         if e._world or e._comps.mob:get_parent() == nil then
            stats.asked = stats.asked + 1
            local a, b = ask(stock, e), ask(patched, e)
            if a == 'overflow' then
               stats.overflow = stats.overflow + 1
               expect(type(b) == 'boolean', 'B: round ' .. round .. ': patched answers a boolean where stock overflows')
            else
               stats.same = stats.same + 1
               expect(a == b, string.format('B: round %d entity %d (%s): stock %s, patched %s', round, e._id,
                     with_ace and 'ACE' or 'stock', tostring(a), tostring(b)))
            end
            expect(next(patched._stonehearth_expanded_visible_busy or {}) == nil, 'B: nothing left marked busy')
         end
      end
   end
end
expect(stats.overflow > 20 and stats.same > 1000, string.format('B: the scenes cover both cases (%d asked, %d overflow, %d same)',
      stats.asked, stats.overflow, stats.same))

-- C: a support search call goes straight to the body
-- (entity 1 is on the terrain; with both entities already in ignore_entities, its support search tests nothing and
-- starts no fresh search, so no bookkeeping may appear)
local scene = make_scene(LOOP)
local patched = service(PATCHED_SRC, false)
local ignore = { [1] = true, [2] = true }
expect(patched:_calculate_visible(scene.entities[1], ignore) == false, 'C: support search answers')
expect(patched._stonehearth_expanded_visible_busy == nil, 'C: no bookkeeping for a support search started by the caller')

print(string.format('PASS (%d entities asked: %d where stock overflows, %d answered the same)', stats.asked, stats.overflow, stats.same))

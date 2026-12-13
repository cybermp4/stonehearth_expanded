-- Offline test for the RC 3 round-3 package P5 bakes in the building libraries (base-game fixes baked into our patched
-- stonehearth.smod copies; patches\smod\stonehearth\lib\building\..., keeping every stock line number):
--   mutation_utils.lua       add_hole_guard (add_hole)
--   fixture_utils.lua        fixture_no_mob (get_bounds_from_uri, get_cutter_from_uri, bounds_origin_from_entity,
--                            model_origin_from_entity)
--   roof_data.lua            roof_shape_once (__init + _new, switch), roof_mask_once (__init + deferred_build, switch)
--   perimeter_wall_data.lua  wall_rotate_paint (rotate, switch)
--   road_data.lua            road_fixture_origin (add_hole / extrude through _reflow_blocks)
--   fixture_data.lua         fixture_direction_copy (rotate, translate_to_and_rotate, dangerous_rotate)
--   template_utils.lua       template_alias_guard (load_template_as_temp)
-- The REAL stock and patched files run (each whole, in a chunk named like the game file), with the REAL stock
-- building_data.lua, region_utils.lua and wall_utils.lua under them, on stand-in csg types, a stand-in building service
-- and the REAL helper patches\smod_new\stonehearth\stonehearth_expanded\baked.lua:
--  A. each file: stock's line count, only the expected lines differ, changed lines ASCII and marked;
--  B. stock and patched on the same inputs: the same results where stock works, the fix where stock fails / differs;
--  C. switch off: the patched file does what stock does;
--  D. (no pinned mod fix sits on these files: baked_lines_test checks that);
--  E. each patched slot: "on" / "off" at the first game loop; a twin patch file's function in the slot is replaced by
--     ours; another function, or one made by loadstring (no file name in the game), is left and said;
--  F. mutations of the patched code (each must make a check fail).
-- The wall map under the roof is a stand-in whose apply_mask sets each wall's mask to its shape within the mask (as
-- WallMap:apply_mask, wall_map.lua:161-189, and PerimeterWallData:dangerous_set_mask, perimeter_wall_data.lua:174-175,
-- do: a wall's shape does not depend on its mask, so masking again with the same mask gives the same walls).
-- Usage: luarun.exe <lua dll> building_lib_bakes_test.lua <stock stonehearth dir> <patched dir (patches\smod)> <baked.lua>
local STOCK_DIR, PATCHED_DIR, BAKED_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILES = {
   mu = 'lib/building/mutation_utils.lua', fu = 'lib/building/fixture_utils.lua', roof = 'lib/building/roof_data.lua',
   pwd = 'lib/building/perimeter_wall_data.lua', road = 'lib/building/road_data.lua', fd = 'lib/building/fixture_data.lua',
   tu = 'lib/building/template_utils.lua',
}
local STOCK, PATCHED = {}, {}
for k, rel in pairs(FILES) do STOCK[k] = read(STOCK_DIR .. '/' .. rel); PATCHED[k] = read(PATCHED_DIR .. '/stonehearth/' .. rel) end
local LIB = {}
for _, n in ipairs({ 'building_data', 'region_utils', 'wall_utils' }) do LIB[n] = read(STOCK_DIR .. '/lib/building/' .. n .. '.lua') end
local BAKED_SRC = read(BAKED_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local checks, fails, quiet = 0, 0, nil
local function expect(c, m)
   if quiet then if not c then quiet.n = quiet.n + 1 end return c end
   checks = checks + 1
   if not c then fails = fails + 1; print('FAIL: ' .. m) end
   return c
end
local function mutate(src, from, to)
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   return src:sub(1, s - 1) .. to .. src:sub(e + 1)
end
local mutations = {}
local function mutant(name, fn)
   quiet = { n = 0 }
   local ok, err = pcall(fn)
   local n = quiet.n
   quiet = nil
   mutations[#mutations + 1] = string.format('%s: %s', name, not ok and ('error (' .. tostring(err):sub(1, 80) .. ')') or (n .. ' checks failed'))
   expect(not ok or n > 0, 'F: the mutation "' .. name .. '" is caught')
end

-- A: the files ------------------------------------------------------------------------------------------------------------
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; if t[#t] == '' then t[#t] = nil end; return t end
local EXPECTED_LINES = {
   mu = '15,1097,1099,1107', fu = '12,134,136,163,165,168,177,180,188',
   roof = '12,21,22,211,219,224,236,247,248,252,564,615,617,620,641,643', pwd = '18,19,323,324,326',
   road = '13,52,53,128,190', fd = '16,25,203,370,385', tu = '23,401,414,422,430,431,434',
}
for k in pairs(FILES) do
   local s, p = lines_of(STOCK[k]), lines_of(PATCHED[k])
   expect(#s == #p, 'A: ' .. k .. ': stock\'s line count (' .. #s .. ' / ' .. #p .. ')')
   local differ = {}
   for i = 1, math.max(#s, #p) do if s[i] ~= p[i] then differ[#differ + 1] = i end end
   expect(table.concat(differ, ',') == EXPECTED_LINES[k], 'A: ' .. k .. ': only lines ' .. EXPECTED_LINES[k] .. ' differ (' .. table.concat(differ, ',') .. ')')
   for i, l in ipairs(p) do
      if s[i] ~= l then expect(not l:find('[^\32-\126]') and l:find('[stonehearth_expanded]', 1, true), 'A: ' .. k .. ':' .. i .. ' is ASCII and marked') end
   end
end

-- csg stand-ins --------------------------------------------------------------------------------------------------------------
local function nz(v) if v == 0 then return 0 end return v end
local function rot2(x, z, deg)                            -- quarter turns: (x, z) -> (-z, x) per 90
   local steps = math.floor(((deg % 360) + 360) % 360 / 90 + 0.5) % 4
   for _ = 1, steps do x, z = -z, x end
   return nz(x), nz(z)
end
local P2mt, P3mt, P3m = {}, {}, {}
local function P2(x, y) return setmetatable({ x = x or 0, y = y or 0 }, P2mt) end
local function P3(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, P3mt) end
P2mt.__index = {}
P2mt.__add = function(a, b) return P2(a.x + b.x, a.y + b.y) end
P2mt.__sub = function(a, b) return P2(a.x - b.x, a.y - b.y) end
P2mt.__unm = function(a) return P2(-a.x, -a.y) end
P2mt.__eq = function(a, b) return a.x == b.x and a.y == b.y end
P2mt.__tostring = function(a) return '(' .. nz(a.x) .. ',' .. nz(a.y) .. ')' end
P3mt.__index = function(t, k) if k == 'xz' then return P2(t.x, t.z) end return P3m[k] end
P3mt.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3mt.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3mt.__unm = function(a) return P3(-a.x, -a.y, -a.z) end
P3mt.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3mt.__tostring = function(a) return '(' .. nz(a.x) .. ',' .. nz(a.y) .. ',' .. nz(a.z) .. ')' end
function P3m:rotated(deg) local x, z = rot2(self.x, self.z, deg); return P3(x, self.y, z) end
function P3m:to_closest_int() return P3(math.floor(self.x + 0.5), math.floor(self.y + 0.5), math.floor(self.z + 0.5)) end
function P3m:translated(d) return self + d end
-- the engine hands out a new point for each Point3.zero / unit_x / unit_z (stock changes Point3.zero's copy in place,
-- fixture_data.lua:89-110)
local Point3 = setmetatable({}, { __call = function(_, x, y, z) return P3(x, y, z) end,
   __index = function(_, k) if k == 'zero' then return P3() elseif k == 'unit_z' then return P3(0, 0, 1) elseif k == 'unit_x' then return P3(1, 0, 0) elseif k == 'unit_y' then return P3(0, 1, 0) end end })
local Point2 = setmetatable({}, { __call = function(_, x, y) return P2(x, y) end, __index = function(_, k) if k == 'zero' then return P2() end end })
local C3mt = {}
C3mt.__index = C3mt
local function C3(a, b) return setmetatable({ min = P3(a.x, a.y, a.z), max = P3(b.x, b.y, b.z) }, C3mt) end
function C3mt:translated(d) return C3(self.min + d, self.max + d) end
function C3mt:get_size() return self.max - self.min end
function C3mt:get_centroid() return P3((self.min.x + self.max.x) / 2, (self.min.y + self.max.y) / 2, (self.min.z + self.max.z) / 2) end
function C3mt:get_area() local s = self.max - self.min; return math.max(0, s.x) * math.max(0, s.y) * math.max(0, s.z) end
local Rmt = {}
Rmt.__index = Rmt
local function rk(x, y, z) return nz(x) .. ',' .. nz(y) .. ',' .. nz(z) end
local function newR() return setmetatable({ v = {}, n = 0 }, Rmt) end
function Rmt:_set(x, y, z) local k = rk(x, y, z); if not self.v[k] then self.v[k] = { nz(x), nz(y), nz(z) }; self.n = self.n + 1 end end
function Rmt:_has(x, y, z) return self.v[rk(x, y, z)] ~= nil end
local function asR(o) if getmetatable(o) == C3mt then local r = newR(); r:add_cube(o); return r end return o end
function Rmt:add_cube(c)
   for x = c.min.x, c.max.x - 1 do for y = c.min.y, c.max.y - 1 do for z = c.min.z, c.max.z - 1 do self:_set(x, y, z) end end end
   return self
end
function Rmt:add_region(o) for _, p in pairs(asR(o).v) do self:_set(p[1], p[2], p[3]) end return self end
function Rmt:subtract_region(o)
   o = asR(o)
   for k, p in pairs(self.v) do if o:_has(p[1], p[2], p[3]) then self.v[k] = nil; self.n = self.n - 1 end end
   return self
end
function Rmt:duplicate() local r = newR(); for k, p in pairs(self.v) do r.v[k] = { p[1], p[2], p[3] } end; r.n = self.n; return r end
Rmt.__add = function(a, b) return a:duplicate():add_region(b) end
Rmt.__sub = function(a, b) return a:duplicate():subtract_region(b) end
function Rmt:translated(d) local r = newR(); for _, p in pairs(self.v) do r:_set(p[1] + d.x, p[2] + d.y, p[3] + d.z) end return r end
function Rmt:rotated(deg) local r = newR(); for _, p in pairs(self.v) do local x, z = rot2(p[1], p[3], deg); r:_set(x, p[2], z) end return r end
function Rmt:extruded(axis, neg, pos)
   assert(axis == 'y')
   local r = newR()
   for _, p in pairs(self.v) do for dy = -neg, pos do r:_set(p[1], p[2] + dy, p[3]) end end
   return r
end
function Rmt:intersect_region(o) o = asR(o); local r = newR(); for _, p in pairs(self.v) do if o:_has(p[1], p[2], p[3]) then r:_set(p[1], p[2], p[3]) end end return r end
function Rmt:intersects_region(o) for _, p in pairs(self.v) do if o:_has(p[1], p[2], p[3]) then return true end end return false end
function Rmt:get_area() return self.n end
function Rmt:empty() return self.n == 0 end
function Rmt:optimize() end
function Rmt:set_tag() end
function Rmt:load(json) for _, c in ipairs(json or {}) do self:add_cube(C3(c.min, c.max)) end return self end
function Rmt:equals(o) return self:key() == o:key() end
function Rmt:get_bounds()
   if self.n == 0 then return C3(P3(), P3()) end
   local a, b
   for _, p in pairs(self.v) do
      if not a then a = P3(p[1], p[2], p[3]); b = P3(p[1] + 1, p[2] + 1, p[3] + 1)
      else
         a.x, a.y, a.z = math.min(a.x, p[1]), math.min(a.y, p[2]), math.min(a.z, p[3])
         b.x, b.y, b.z = math.max(b.x, p[1] + 1), math.max(b.y, p[2] + 1), math.max(b.z, p[3] + 1)
      end
   end
   return C3(a, b)
end
function Rmt:key() local t = {}; for k in pairs(self.v) do t[#t + 1] = k end; table.sort(t); return table.concat(t, ';') end
local function cube_r(x0, y0, z0, x1, y1, z1) local r = newR(); return r:add_cube(C3(P3(x0, y0, z0), P3(x1, y1, z1))) end
local Region3 = setmetatable({}, { __call = function(_, c) local r = newR(); if c then r:add_region(c) end return r end })
local Cube3 = setmetatable({}, { __call = function(_, a, b) return C3(a, b) end })
-- 2D: cells, rects, polygons made of rects
local R2mt = {}
R2mt.__index = R2mt
local function newR2() return setmetatable({ v = {}, n = 0 }, R2mt) end
function R2mt:_set(x, y) local k = nz(x) .. ',' .. nz(y); if not self.v[k] then self.v[k] = { x, y }; self.n = self.n + 1 end end
function R2mt:add_cube(r) for x = r.min.x, r.max.x - 1 do for y = r.min.y, r.max.y - 1 do self:_set(x, y) end end return self end
function R2mt:each_cube()
   local list = {}
   for _, p in pairs(self.v) do list[#list + 1] = p end
   table.sort(list, function(a, b) return a[1] < b[1] or (a[1] == b[1] and a[2] < b[2]) end)
   local i = 0
   return function() i = i + 1; local p = list[i]; if p then return { min = P2(p[1], p[2]), max = P2(p[1] + 1, p[2] + 1) } end end
end
function R2mt:optimize() end
function R2mt:load(json) for _, c in ipairs(json or {}) do self:add_cube({ min = c.min, max = c.max }) end return self end
function R2mt:get_bounds()
   local a, b
   for _, p in pairs(self.v) do
      if not a then a = P2(p[1], p[2]); b = P2(p[1] + 1, p[2] + 1)
      else a.x, a.y = math.min(a.x, p[1]), math.min(a.y, p[2]); b.x, b.y = math.max(b.x, p[1] + 1), math.max(b.y, p[2] + 1) end
   end
   a, b = a or P2(), b or P2()
   return { min = a, max = b, get_size = function() return b - a end, get_centroid = function() return P2((a.x + b.x) / 2, (a.y + b.y) / 2) end }
end
function R2mt:key() local t = {}; for k in pairs(self.v) do t[#t + 1] = k end; table.sort(t); return table.concat(t, ';') end
local Polymt = {}
Polymt.__index = Polymt
local function Poly(rects) return setmetatable({ rects = rects }, Polymt) end
function Polymt:to_region() local r = newR2(); for _, q in ipairs(self.rects) do r:add_cube({ min = P2(q[1], q[2]), max = P2(q[3], q[4]) }) end return r end
function Polymt:equals(o) return self:to_region():key() == o:to_region():key() end
function Polymt:get_bounds() return self:to_region():get_bounds() end
function Polymt:translated(d) local t = {}; for i, q in ipairs(self.rects) do t[i] = { q[1] + d.x, q[2] + d.y, q[3] + d.x, q[4] + d.y } end return Poly(t) end
function Polymt:num_edges() return 4 end
function Polymt:edge_at(i)
   local b = self:get_bounds()
   local c = { b.min, P2(b.max.x, b.min.y), b.max, P2(b.min.x, b.max.y) }
   return { start = c[i + 1], fin = c[(i + 1) % 4 + 1] }
end
function Polymt:simplified()                              -- a new polygon; here also a smaller one, so a shape kept from
   local t = {}                                          -- the old polygon would show
   for i, q in ipairs(self.rects) do t[i] = { q[1], q[2], q[3] - 1, q[4] } end
   return Poly(t)
end
function Polymt:key() return self:to_region():key() end
local function PolygonBuilder()
   local pts = {}
   local b = {}
   function b:add_point(p) pts[#pts + 1] = p; return self end
   function b:build()
      local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
      for _, p in ipairs(pts) do x0, y0, x1, y1 = math.min(x0, p.x), math.min(y0, p.y), math.max(x1, p.x), math.max(y1, p.y) end
      return Poly({ { x0, y0, x1, y1 } })
   end
   return b
end

-- the world --------------------------------------------------------------------------------------------------------------
local W
local nolog = setmetatable({}, { __index = function() return function() end end })
local RCMT = { __call = function(self, ...)
   local o = setmetatable({}, self)
   if o.__init then o:__init(...) end
   return o
end }
local function deep_copy(t) if type(t) ~= 'table' or getmetatable(t) then return t end local c = {}; for k, v in pairs(t) do c[k] = deep_copy(v) end return c end
local function shallow_copy(t) local c = {}; for k, v in pairs(t) do c[k] = v end return c end
local function reset(config)
   W = { log = {}, config = config or {}, loop = {}, listeners = {}, baked = nil, paints = 0, masks_applied = 0, next_bid = 500,
         bdata = {}, mutated = {}, removed = {}, added = {}, created = 0, destroyed = 0 }
   _G.radiant = {
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               split_string = function(s, sep) local t = {}; for p in (s .. sep):gmatch('(.-)' .. sep) do t[#t + 1] = p end return t end },
      on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn end,
      events = { listen = function(obj, ev, fn) W.listeners[ev] = W.listeners[ev] or {}; table.insert(W.listeners[ev], fn); return { destroy = function() end } end },
      is_server = true,
      empty = function(t) return next(t) == nil end,
      size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end,
      keys = function(t) local k = {}; for x in pairs(t) do k[#k + 1] = x end return k end,
      first_key = function(t) return (next(t)) end,
      append_map = function(a, b) for k, v in pairs(b) do a[k] = v end return a end,
      deep_copy = deep_copy, shallow_copy = shallow_copy,
      class = function(...)
         local c = {}
         c.__index = c
         for _, x in ipairs({ ... }) do if type(x) == 'table' then for k, v in pairs(x) do if type(v) == 'function' and k ~= '__index' then c[k] = v end end end end
         return setmetatable(c, RCMT)
      end,
      alloc_point3_map = function() return {} end,
      entities = {
         create_entity = function(uri)
            W.created = W.created + 1
            local bc = { parts = 0, finished = false }
            function bc:set_template_id(id) self.template = id end
            function bc:add_data(d) self.parts = self.parts + 1 end
            function bc:finish() self.finished = true end
            W.bc = bc
            local e = { uri = uri, valid = true }
            function e:get(n) return bc end
            function e:get_id() return 4242 end
            return e
         end,
         destroy_entity = function(e) W.destroyed = W.destroyed + 1; e.valid = false end,
      },
      resources = {
         convert_to_canonical_path = function(uri) return W.canonical and W.canonical[uri] end,
         load_json = function(uri) local j = W.jsons and W.jsons[uri]; if j == nil then error('could not load ' .. tostring(uri)) end return j end,
      },
   }
   _G._radiant = { csg = { Point3 = Point3, Point2 = Point2, Region3 = Region3, Cube3 = Cube3, Region2 = function() return newR2() end,
                           Rect2 = function(a, b) return { min = a, max = b } end, PolygonBuilder = PolygonBuilder,
                           Color4 = function() return {} end, Quaternion = function() return {} end },
                   om = { Entity = {} },
                   voxel = { NineGridBrush = { Front = 1, Back = 2, Left = 4, Right = 8 }, create_nine_grid_brush = function(n) return W.new_brush(n) end } }
   _G.stonehearth = {
      constants = { construction = { brushes = { roof = { set = { patterns = { peak = { type = 'peaked' }, peak2 = { type = 'peaked' }, flat = { type = 'flat' } } } } } } },
      building = {
         has_data = function(_, bid) return W.bdata[bid] ~= nil end,
         get_data = function(_, bid) local d = W.bdata[bid]; assert(d, 'no data for bid ' .. tostring(bid)); return d end,
         mutate_data = function(_, d) W.mutated[#W.mutated + 1] = d end,
         add_data = function(_, d) W.added[#W.added + 1] = d end,
         remove_data = function(_, d) W.removed[#W.removed + 1] = d end,
         get_next_bid = function() W.next_bid = W.next_bid + 1; return W.next_bid end,
         set_next_bid = function(_, n) W.next_bid = n end,
         get_all_mutation_data = function() return {}, {}, {} end,
      },
   }
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function fresh_baked() W.baked = assert(loadstring(BAKED_SRC, '@stonehearth/stonehearth_expanded/baked.lua'))() return W.baked end
local function game_loop() local l = W.loop; W.loop = {}; for _, f in ipairs(l) do f() end end
-- loads a file: lib.building.<x> resolves to the given overrides, then the stock helpers, then stubs
local function load_file(src, key, stubs, transform)
   local real = require
   local cache = {}
   local function req(name)
      if name == 'stonehearth.stonehearth_expanded.baked' then return W.baked end   -- nil when not loaded: the game's require
      if stubs and stubs[name] ~= nil then return stubs[name] end
      local lib = name:match('^lib%.building%.(.+)$')
      if lib and LIB[lib] then
         if cache[name] == nil then cache[name] = assert(loadstring(LIB[lib], '@stonehearth/lib/building/' .. lib .. '.lua'))() end
         return cache[name]
      end
      return {}
   end
   _G.require = req
   if transform then src = transform(src) end
   local ok, res = pcall(function() return assert(loadstring(src, '@stonehearth/' .. FILES[key]))() end)
   _G.require = real
   assert(ok, res)
   return res
end

-- ===== mutation_utils.lua: add_hole_guard ================================================================================
-- the deformation machinery past the empty-check (:697-699) is out of scope: a test hook at :700 runs the op on the datum
local function mu_hook(src)
   return mutate(src, 'if radiant.empty(datum) then\n      return\n   end\n   local all_displaced = {}\n',
                 'if radiant.empty(datum) then\n      return\n   end\n   local all_displaced = {} if TEST_MUTATE then return TEST_MUTATE(op_fn, datum, ...) end\n')
end
local function hole_data(bid)
   local d = { bid = bid }
   function d:add_hole(h) return { hole_of = bid, hole = h }, nil end
   return d
end
local function run_mu(src, present, bids)
   reset(); fresh_baked()
   local M = load_file(src, 'mu', nil, mu_hook)
   for _, b in ipairs(present) do W.bdata[b] = hole_data(b) end
   _G.TEST_MUTATE = function(op_fn, datum, ...) local t = {}; for b in pairs(datum) do t[#t + 1] = b end; table.sort(t); W.datum = table.concat(t, ','); return op_fn(datum, ...) end
   local set = {}
   for _, b in ipairs(bids) do set[b] = true end
   W.datum = nil
   local ok = pcall(M.add_hole, set, 'cube')
   local cut = {}
   for _, m in ipairs(W.mutated) do cut[#cut + 1] = m.hole_of end
   table.sort(cut)
   return ok, table.concat(cut, ','), W.datum
end
local function check_mu(src, is_patched, tag)
   local ok, cut = run_mu(src, { 1, 2, 3 }, { 1, 2, 3 })
   expect(ok and cut == '1,2,3', tag .. ': all structures there: each gets the hole (' .. cut .. ')')
   ok, cut = run_mu(src, { 1, 3 }, { 1, 2, 3 })
   if is_patched then
      expect(ok and cut == '1,3' and has('add_hole_guard: '), tag .. ': one structure gone: the others get the hole, ran line (' .. cut .. ')')
   else
      expect(not ok and cut == '', tag .. ': stock: one structure gone: the whole edit fails')
   end
   local datum
   ok, cut, datum = run_mu(src, {}, { 7 })
   expect(ok == is_patched and cut == '' and datum == nil, tag .. ': all gone: ' .. (is_patched and 'nothing happens' or 'stock fails'))
end
check_mu(STOCK.mu, false, 'B stock mutation_utils')
check_mu(PATCHED.mu, true, 'B patched mutation_utils')
mutant('add_hole_guard: datum of all bids', function()
   check_mu(mutate(PATCHED.mu, 'local datum = _get_datum(stonehearth_expanded_with_data(bids))', 'local datum = _get_datum(bids)'), true, 'F')
end)

-- ===== fixture_utils.lua: fixture_no_mob ==================================================================================
local RCS = { region = { { min = { x = 0, y = 0, z = 0 }, max = { x = 3, y = 2, z = 1 } } } }
local CUTTER = { { min = { x = -1, y = 0 }, max = { x = 1, y = 3 } } }
local FU_JSONS = {
   ['f:rcs_mob_origin'] = { components = { region_collision_shape = RCS, mob = { region_origin = { x = 1, y = 0, z = 0 }, model_origin = { x = 0.5, y = 0, z = -0.5 } } } },
   ['f:rcs_mob_plain'] = { components = { region_collision_shape = RCS, mob = { mob_collision_type = 'clutter' } } },
   ['f:rcs_nomob'] = { components = { region_collision_shape = RCS } },
   ['f:portal_nomob'] = { components = { ['stonehearth:portal'] = { cutter = CUTTER } } },
   ['f:portal_mob_plain'] = { components = { ['stonehearth:portal'] = { cutter = CUTTER }, mob = {} } },
   ['f:nocomp'] = {},
   ['f:nocomp_twin'] = { components = { mob = {} } },
}
local function show(v) if type(v) == 'table' and getmetatable(v) == Rmt then return 'R[' .. v:key() .. ']' end return tostring(v) end
local function run_fu(src, fn, uri, rot)
   reset(); fresh_baked()
   W.jsons = FU_JSONS
   local F = load_file(src, 'fu')
   local ok, res
   if fn == 'get_bounds_from_uri' or fn == 'get_cutter_from_uri' then ok, res = pcall(F[fn], uri, rot)
   else ok, res = pcall(F[fn], { get_uri = function() return uri end }) end
   return ok, ok and show(res) or tostring(res)
end
local FU_CASES = {   -- function, uri without a mob, the same fixture with a mob that has no origin fields
   { 'get_bounds_from_uri', 'f:rcs_nomob', 'f:rcs_mob_plain' },
   { 'get_cutter_from_uri', 'f:portal_nomob', 'f:portal_mob_plain' },
   { 'bounds_origin_from_entity', 'f:rcs_nomob', 'f:rcs_mob_plain' },
   { 'bounds_origin_from_entity', 'f:nocomp', 'f:nocomp_twin' },
   { 'model_origin_from_entity', 'f:rcs_nomob', 'f:rcs_mob_plain' },
   { 'model_origin_from_entity', 'f:nocomp', 'f:nocomp_twin' },
}
local function check_fu(src, is_patched, tag)
   for _, c in ipairs(FU_CASES) do
      for _, rot in ipairs({ 0, 90, 180, 270 }) do
         local ok_s, with_origin = run_fu(STOCK.fu, c[1], 'f:rcs_mob_origin', rot)
         local ok_p, with_origin_p = run_fu(src, c[1], 'f:rcs_mob_origin', rot)
         expect(ok_s and ok_p and with_origin == with_origin_p, tag .. ': ' .. c[1] .. ' with a mob origin: as stock')
         local ok1, plain = run_fu(src, c[1], c[3], rot)
         local ok2, nomob = run_fu(src, c[1], c[2], rot)
         if is_patched then
            expect(ok1 and ok2 and plain == nomob, tag .. ': ' .. c[1] .. ' ' .. c[2] .. ' rot ' .. rot .. ': no mob = a mob without origins (' .. nomob .. ' / ' .. plain .. ')')
         else
            expect(ok1 and not ok2, tag .. ': ' .. c[1] .. ' ' .. c[2] .. ': stock stops with a script error')
         end
         if c[1]:find('entity') then break end
      end
   end
   if is_patched then
      run_fu(src, 'get_bounds_from_uri', 'f:rcs_nomob', 0)
      expect(has('fixture_no_mob: '), tag .. ': fixture_no_mob ran line')
   end
end
check_fu(STOCK.fu, false, 'B stock fixture_utils')
check_fu(PATCHED.fu, true, 'B patched fixture_utils')
mutant('fixture_no_mob: bounds index the missing mob', function()
   check_fu(mutate(PATCHED.fu, 'fixture_utils.rotate_region(region, rotation, stonehearth_expanded_mob and stonehearth_expanded_mob.region_origin)   -- [stonehearth_expanded] fixture_no_mob: stock indexed',
                   'fixture_utils.rotate_region(region, rotation, stonehearth_expanded_mob.region_origin)   -- [stonehearth_expanded] fixture_no_mob: stock indexed'), true, 'F')
end)
mutant('fixture_no_mob: bounds origin without the components test', function()
   check_fu(mutate(PATCHED.fu, "local stonehearth_expanded_mob = json.components and json.components['mob'] if not stonehearth_expanded_mob and",
                   "local stonehearth_expanded_mob = json.components['mob'] if not stonehearth_expanded_mob and"), true, 'F')
end)

-- ===== roof_data.lua: roof_shape_once, roof_mask_once ====================================================================
local function fake_wall(p1, p2, height, wb, cb, mask)
   local w = { p1 = p1, p2 = p2, height = height, wb = wb, cb = cb, mask = mask or newR() }
   function w:shape()
      local r = newR()
      local x0, x1, z0, z1 = math.min(p1.x, p2.x), math.max(p1.x, p2.x), math.min(p1.y, p2.y), math.max(p1.y, p2.y)
      for x = x0, math.max(x0, x1 - 1) do for z = z0, math.max(z0, z1 - 1) do for y = 0, height - 1 do r:_set(x, y, z) end end end
      return r
   end
   function w:with(o) return fake_wall(o.p1 or self.p1, o.p2 or self.p2, o.height or self.height, o.wb or self.wb, o.cb or self.cb, o.mask or self.mask) end
   function w:get_region() return self:shape() - self.mask end
   function w:get_cost() return {}, {} end
   function w:get_wall_id() return 0 end
   function w:ser() return tostring(self.p1) .. tostring(self.p2) .. self.height .. tostring(self.wb) .. tostring(self.cb) .. 'm' .. self.mask:key() end
   return w
end
local WMmt = {}
WMmt.__index = WMmt
local WallMap = setmetatable({}, { __call = function(_, room_id, total_mask, walls) return setmetatable({ room_id = room_id, total_mask = total_mask or newR(), walls = walls or {} }, WMmt) end })
local function wm_map(self, f) local c = WallMap(self.room_id, self.total_mask); for i, w in ipairs(self.walls) do c.walls[i] = f(w) end return c end
function WMmt:each() local i = 0; return function() i = i + 1; if i == 1 and #self.walls > 0 then return 'k', self.walls end end end
function WMmt:add_wall(building_id, p1, p2, offset, height, wb, cb) local w = fake_wall(p1, p2, height, wb, cb); self.walls[#self.walls + 1] = w; return w end
function WMmt:apply_mask(mask)
   W.masks_applied = W.masks_applied + 1
   local c = wm_map(self, function(w) return w:with({ mask = w:shape():intersect_region(mask) }) end)
   c.total_mask = mask:duplicate()
   return c
end
function WMmt:apply_brushes(wb, cb) return wm_map(self, function(w) return w:with({ wb = wb or w.wb, cb = cb or w.cb }) end) end
function WMmt:apply_polygon(per) return wm_map(self, function(w) return w:with({}) end) end
function WMmt:adjust_all_wall_height(h) return wm_map(self, function(w) return w:with({ height = h }) end) end
function WMmt:add_hole() return wm_map(self, function(w) return w:with({}) end) end
function WMmt:paint() return wm_map(self, function(w) return w:with({}) end) end
function WMmt:ser() local t = { 'T' .. self.total_mask:key() }; for _, w in ipairs(self.walls) do t[#t + 1] = w:ser() end return table.concat(t, '|') end
local function new_brush(name)
   local b = { name = name, slope = 1, flags = 0 }
   function b:set_slope(s) self.slope = s; return self end
   function b:set_flat_mode(f) self.flat = f; return self end
   function b:set_max_height(h) self.max = h; return self end
   function b:set_y_offset(y) self.yoff = y; return self end
   function b:set_gradient_flags(f) self.flags = f; return self end
   function b:set_clip_whitespace() return self end
   function b:set_grid_shape(fp) self.fp = fp; return self end
   function b:paint_once()                                  -- a shape that depends on every brush input
      W.paints = W.paints + 1
      local r = newR()
      for _, p in pairs(self.fp.v) do
         local h = self.flat and 1 or (1 + ((p[1] * 3 + p[2] * 5 + self.flags) % ((self.max or 0) + 1)) * self.slope + (self.yoff or 0) + #self.name % 2)
         for y = 2, h + 1 do r:_set(p[1], y, p[2]) end   -- above the walls' feet, as a roof sits on its walls
      end
      return r
   end
   return b
end
local ROOF_STUBS = { ['lib.csg.csg_lib'] = { get_contiguous_regions = function(r) return { r } end }, ['lib.building.wall_map'] = WallMap, ['lib.build_util'] = {} }
local function ser_opts(o)
   local g = {}
   for k, v in pairs(o.gradient) do g[#g + 1] = k .. '=' .. tostring(v) end
   table.sort(g)
   return table.concat(g, ',') .. ' m' .. o.margin.left .. o.margin.right .. o.margin.front .. o.margin.back .. ' h' .. o.max_height .. ' y' .. o.y_offset .. ' s' .. o.slope .. ' d' .. tostring(o.drop_walls)
end
local function ser_roof(r)
   return table.concat({ 'rs ' .. r.roof_shape:key(), 'sh ' .. r.shape:key(), 'rg ' .. (r.region and r.region:key() or '-'),
      'tm ' .. (r.total_mask and r.total_mask:key() or '-'), 'wm ' .. r.wall_map:ser(), 'op ' .. ser_opts(r.options),
      'cr ' .. r.color_region:key(), 'hr ' .. r.hole_region:key(), 'or ' .. tostring(r.origin), 'pe ' .. r.perimeter:key(),
      'br ' .. tostring(r.roof_brush) .. tostring(r.wall_brush) .. tostring(r.column_brush) }, '\n')
end
local ROOF_STEPS = {
   { 'make', function(R) return R.Make(1, 10, P3(0, 0, 0), P3(6, 0, 4), nil, false, 'peak', 'wb', 'cb') end },
   { 'move', function(R, r) return r:move(P3(1, 0, 0)):deferred_build() end },
   { 'margins', function(R, r) local o = deep_copy(r.options); o.margin.left = 2; return r:apply_options(o):deferred_build() end },
   { 'same options, copied', function(R, r) return r:apply_options(r.options):deferred_build() end },
   { 'gradient on', function(R, r) return r:set_gradient('left', true):deferred_build() end },
   { 'gradient off', function(R, r) return r:set_gradient('front', false):deferred_build() end },
   { 'a false gradient value', function(R, r) local o = deep_copy(r.options); o.gradient.right = false; o.slope = 2; return r:apply_options(o):deferred_build() end },
   { 'same options with a false gradient value', function(R, r) local o = deep_copy(r.options); o.gradient.front = false; return r:apply_options(o):deferred_build() end },
   { 'no drop walls', function(R, r) return r:set_has_drop_walls(false):deferred_build() end },
   { 'drop walls', function(R, r) return r:set_has_drop_walls(true):deferred_build() end },
   { 'offset', function(R, r) return r:adjust_offset(1):deferred_build() end },
   { 'height', function(R, r) return r:adjust_height(-1):deferred_build() end },
   { 'roof brush', function(R, r) return r:set_brushes('peak2', nil, nil):deferred_build() end },
   { 'roof brush, nothing else', function(R, r) return r:_new({ roof_brush = 'peak' }):deferred_build() end },
   { 'flat brush', function(R, r) return r:set_brushes('flat'):deferred_build() end },
   { 'flat again', function(R, r) return r:_new({}):deferred_build() end },
   { 'peaked again', function(R, r) return r:set_brushes('peak'):deferred_build() end },
   { 'walls again', function(R, r) local o = deep_copy(r.options); o.max_height = 3; o.drop_walls = true; return r:apply_options(o):deferred_build() end },
   { 'wall brushes', function(R, r) return r:set_brushes(nil, 'wb2', 'cb2'):deferred_build() end },
   { 'paint', function(R, r) return r:paint(cube_r(1, 0, 0, 3, 3, 2)):deferred_build() end },
   { 'hole', function(R, r) return r:add_hole(C3(P3(2, 0, 1), P3(3, 9, 2))):deferred_build() end },
   { 'simplify, then an edit', function(R, r) r:dangerous_simplify_perimeter(); return r:_new({}):deferred_build() end },
   { 'build twice', function(R, r) return r:deferred_build():deferred_build() end },
   { 'masked by another structure', function(R, r) return r:_new({ masks = { [99] = true } }):deferred_build() end },
   { 'mask gone', function(R, r) return r:_new({ masks = {} }):deferred_build() end },
   { 'wall map changed before the first build', function(R, r) local n = r:_new({}); n.wall_map = n.wall_map:adjust_all_wall_height(2); return n:deferred_build() end },
   { 'template copy without its shape', function(R, r) local n = r:_new({}); n.roof_shape = nil; n.roof_shape = n:compute_collision_shape(); return n:_new({}):deferred_build() end },
}
local function run_roof(src, config)
   reset(config); fresh_baked()
   W.new_brush = new_brush
   W.bdata[99] = { get_world_mask = function() return cube_r(0, 0, 0, 3, 9, 2) end }
   local R = load_file(src, 'roof', ROOF_STUBS)
   local out, r = {}, nil
   for _, s in ipairs(ROOF_STEPS) do
      local p0, m0 = W.paints, W.masks_applied
      local ok, res = pcall(s[2], R, r)
      if not ok then out[#out + 1] = s[1] .. ' ERROR ' .. tostring(res); break end
      r = res
      out[#out + 1] = { name = s[1], ser = ser_roof(r), paints = W.paints - p0, masks = W.masks_applied - m0 }
   end
   return out
end
local OFF_SHAPE = { ['mods.stonehearth.stonehearth_expanded_roof_shape_once'] = '0' }
local OFF_MASK = { ['mods.stonehearth.stonehearth_expanded_roof_mask_once'] = false }
local OFF_BOTH = { ['mods.stonehearth.stonehearth_expanded_roof_shape_once'] = 'off', ['mods.stonehearth.stonehearth_expanded_roof_mask_once'] = 0 }
local function check_roof(src, tag, expect_fewer)
   local s, p = run_roof(STOCK.roof, {}), run_roof(src, {})
   local sp, pp, sm, pm = 0, 0, 0, 0
   for i = 1, #ROOF_STEPS do
      local a, b = s[i], p[i]
      if type(a) ~= 'table' or type(b) ~= 'table' then expect(false, tag .. ': step ' .. i .. ' ran: ' .. tostring(a) .. ' / ' .. tostring(b)); break end
      expect(a.ser == b.ser, tag .. ': ' .. a.name .. ': the same roof as stock')
      sp, pp, sm, pm = sp + a.paints, pp + b.paints, sm + a.masks, pm + b.masks
   end
   if expect_fewer then
      expect(pp < sp and pm < sm, string.format('%s: fewer roof shapes (%d vs stock %d) and wall map maskings (%d vs %d)', tag, pp, sp, pm, sm))
   end
   return s, p, sp, pp, sm, pm
end
do
   local s, p, sp, pp, sm, pm = check_roof(PATCHED.roof, 'B roof', true)
   local by = {}
   for i, step in ipairs(s) do if type(step) == 'table' and type(p[i]) == 'table' then by[step.name] = { step.paints, p[i].paints, step.masks, p[i].masks } end end
   local function want(name, sp_, pp_) local b = by[name]; expect(b and b[1] == sp_ and b[2] == pp_, 'B roof: ' .. name .. ': ' .. sp_ .. ' / ' .. pp_ .. ' shapes (' .. (b and (b[1] .. ' / ' .. b[2]) or '-') .. ')') end
   want('make', 1, 1)
   want('move', 1, 0)
   want('margins', 2, 1)
   want('same options, copied', 1, 0)
   want('a false gradient value', 2, 2)
   want('same options with a false gradient value', 2, 2)
   want('roof brush', 1, 1)
   want('roof brush, nothing else', 1, 1)
   want('simplify, then an edit', 1, 1)
   want('template copy without its shape', 3, 2)
   expect(by['masked by another structure'] and by['masked by another structure'][4] == 2 and by['wall map changed before the first build'][4] == 2,
          'B roof: a roof with masks, or a wall map changed before its first build, is masked again')
   expect(by['move'] and by['move'][3] == 2 and by['move'][4] == 1, 'B roof: a new roof without masks: one masking (stock two)')
   local o = run_roof(PATCHED.roof, OFF_BOTH)
   local same = true
   for i, step in ipairs(o) do same = same and type(step) == 'table' and step.ser == s[i].ser and step.paints == s[i].paints and step.masks == s[i].masks end
   expect(same, 'C roof: both switches off: stock\'s shapes and maskings, step for step')
   local a = run_roof(PATCHED.roof, OFF_SHAPE)
   local b = run_roof(PATCHED.roof, OFF_MASK)
   local ok_a, ok_b = true, true
   for i, step in ipairs(s) do
      ok_a = ok_a and type(a[i]) == 'table' and a[i].ser == step.ser and a[i].paints == step.paints and a[i].masks == p[i].masks
      ok_b = ok_b and type(b[i]) == 'table' and b[i].ser == step.ser and b[i].masks == step.masks and b[i].paints == p[i].paints
   end
   expect(ok_a and ok_b, 'C roof: each switch alone turns only its own part off')
   run_roof(PATCHED.roof, {})
   expect(has('roof_shape_once: ') and has('roof_mask_once: '), 'B roof: both ran lines')
end
mutant('roof_shape_once: another roof brush allowed', function()
   check_roof(mutate(PATCHED.roof, 'if roof_brush ~= self.roof_brush or type(options.gradient)', 'if type(options.gradient)'), 'F')
end)
mutant('roof_shape_once: false gradient values allowed', function()
   check_roof(mutate(PATCHED.roof, 'for _, v in pairs(options.gradient) do if not v then return nil end end', ''), 'F')
end)
mutant('roof_shape_once: the perimeter it was made from not checked', function()
   check_roof(mutate(PATCHED.roof, 'and rawequal(made[2], perimeter) and', 'and'), 'F')
end)
mutant('roof_mask_once: masks of its own ignored', function()
   check_roof(mutate(PATCHED.roof, 'stonehearth_expanded_fresh[self] == self.wall_map and self.total_mask:empty()', 'stonehearth_expanded_fresh[self] == self.wall_map'), 'F')
end)

-- ===== perimeter_wall_data.lua: wall_rotate_paint ==========================================================================
local PWD_STUBS = { ['services.server.build.voxel_brush_util'] = {}, ['lib.build_util'] = {} }
local function load_pwd(src, config)
   reset(config); fresh_baked()
   local PWD = load_file(src, 'pwd', PWD_STUBS)
   W.bdata[7] = { get_world_origin = function() return P3(0, 0, 0) end }   -- the room the walls belong to
   PWD.__init = function(self, building_id, wall_id, room_id, p1, p2, offset, height, brush, column_brush, fixtures, total_mask, color_region, hole_region)
      self.building_id, self.wall_id, self.room_id, self.p1, self.p2, self.offset, self.height = building_id, wall_id, room_id, p1, p2, offset, height
      self.brush, self.column_brush, self.fixtures, self.total_mask = brush, column_brush, fixtures or {}, total_mask or newR()
      self.color_region, self.hole_region, self.origin = color_region or newR(), hole_region or newR(), Point3.zero
   end
   return PWD
end
local function fixture_at(id)
   W.bdata[id] = { rotate = function(_, point) return { turned = id, about = tostring(point) } end }
end
local WALLS = {
   { P2(0, 0), P2(6, 0), cube_r(1, 0, 0, 3, 2, 1), cube_r(4, 1, 0, 5, 3, 1) },
   { P2(2, 1), P2(2, 6), cube_r(2, 0, 2, 3, 1, 4), newR() },
   { P2(-3, 4), P2(2, 4), newR(), cube_r(-2, 0, 4, 1, 4, 5) },
   { P2(1, 1), P2(4, 1), newR(), newR() },
}
local function wall_of(PWD, i)
   local w = WALLS[i]
   return PWD(1, 30 + i, 7, w[1], w[2], 0, 4, 'b', 'c', { [700 + i] = true }, nil, w[4]:duplicate(), w[3]:duplicate())
end
local function ser_wall(w) return tostring(w.p1) .. tostring(w.p2) .. ' h' .. w.hole_region:key() .. ' c' .. w.color_region:key() end
local function check_pwd(src, is_patched, tag, config)
   for i = 1, #WALLS do
      for _, point in ipairs({ false, P2(3, 4), P2(0, 0) }) do
         local PS = load_pwd(STOCK.pwd, config)
         fixture_at(700 + i)
         local ws = wall_of(PS, i)
         local rs = ws:rotate(90, point or nil)
         local fix_s = W.mutated[1] and W.mutated[1].about
         local PP = load_pwd(src, config)
         fixture_at(700 + i)
         local wp = wall_of(PP, i)
         local rp = wp:rotate(90, point or nil)
         local fix_p = W.mutated[1] and W.mutated[1].about
         local pt = point or P2((wp.p1.x + wp.p2.x) / 2, (wp.p1.y + wp.p2.y) / 2)
         local dr = wp:dangerous_rotate(90, pt)
         local t = tag .. ' wall ' .. i .. (point and (' about ' .. tostring(point)) or '')
         expect(rs.p1 == rp.p1 and rs.p2 == rp.p2 and fix_s == fix_p, t .. ': end points and fixtures as stock')
         local empty = WALLS[i][3]:empty() and WALLS[i][4]:empty()
         if is_patched and not empty then
            expect(rp.hole_region:key() == dr.hole_region:key() and rp.color_region:key() == dr.color_region:key(), t .. ': holes and paint turned as dangerous_rotate turns them')
            expect(WALLS[i][3]:empty() or rp.hole_region:key() ~= WALLS[i][3]:key(), t .. ': the holes moved with the wall')
         else
            expect(rawequal(rp.hole_region, wp.hole_region) and rawequal(rp.color_region, wp.color_region), t .. ': the wall\'s own regions (as stock)')
         end
         expect(rawequal(rs.hole_region, ws.hole_region), t .. ': stock keeps the holes where they were')
         if not point then
            local r4 = wp
            for _ = 1, 4 do r4 = r4:rotate(90) end
            expect(ser_wall(r4) == ser_wall(wp), t .. ': four turns: back where it was (' .. ser_wall(r4) .. ')')
         end
      end
   end
end
check_pwd(PATCHED.pwd, true, 'B walls')
check_pwd(PATCHED.pwd, false, 'C walls (switch off)', { ['mods.stonehearth.stonehearth_expanded_wall_rotate_paint'] = '0' })
do
   load_pwd(PATCHED.pwd); fixture_at(701)
   local PP = load_pwd(PATCHED.pwd)
   fixture_at(701)
   wall_of(PP, 1):rotate(90)
   expect(has('wall_rotate_paint: '), 'B walls: wall_rotate_paint ran line')
end
mutant('wall_rotate_paint: turned about the wrong point', function()
   check_pwd(mutate(PATCHED.pwd, 'return region_utils.rotate(region, 90, -Point3(point.x, 0, point.y)) end', 'return region_utils.rotate(region, 90, Point3(point.x, 0, point.y)) end'), true, 'F')
end)
mutant('wall_rotate_paint: turned the other way', function()
   check_pwd(mutate(PATCHED.pwd, 'return region_utils.rotate(region, 90, -Point3(point.x, 0, point.y)) end', 'return region_utils.rotate(region, 270, -Point3(point.x, 0, point.y)) end'), true, 'F')
end)

-- ===== road_data.lua: road_fixture_origin ===============================================================================
local function components(region)                         -- flood fill; the piece with the lowest x first
   local left, out = region:duplicate(), {}
   while not left:empty() do
      local start
      for _, p in pairs(left.v) do if not start or p[1] < start[1] or (p[1] == start[1] and (p[3] < start[3] or (p[3] == start[3] and p[2] < start[2]))) then start = p end end
      local piece, todo = newR(), { start }
      left:subtract_region(cube_r(start[1], start[2], start[3], start[1] + 1, start[2] + 1, start[3] + 1))
      while #todo > 0 do
         local p = table.remove(todo)
         piece:_set(p[1], p[2], p[3])
         for _, d in ipairs({ { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }) do
            local x, y, z = p[1] + d[1], p[2] + d[2], p[3] + d[3]
            if left:_has(x, y, z) then left:subtract_region(cube_r(x, y, z, x + 1, y + 1, z + 1)); todo[#todo + 1] = { x, y, z } end
         end
      end
      out[#out + 1] = piece
   end
   return out
end
local ROAD_STUBS = { ['services.server.build.voxel_brush_util'] = {}, ['lib.csg.csg_lib'] = { get_contiguous_regions = components }, ['lib.build_util'] = {} }
local function run_road(src, server)
   reset(); fresh_baked()
   radiant.is_server = server
   local RD = load_file(src, 'road', ROAD_STUBS)
   local road = RD(1, 20, cube_r(0, 0, 0, 7, 1, 2), P3(10, 0, 20), 'brush', { [801] = true, [802] = true }, {})
   W.bdata[20] = road
   local function fixture(id, origin)
      local f = { origin = origin, owner_bid = 20 }
      function f:get_support_bounds() return C3(P3(0, 0, 0), P3(1, 1, 1)) end
      function f:get_origin() return self.origin end
      function f:get_world_origin() return W.bdata[self.owner_bid]:get_world_origin() + self.origin end
      function f:get_direction() return P3(0, 0, 1) end
      function f:move_to(bid, o, dir, sub) return { id = id, bid = bid, origin = o } end
      function f:remove() return { removed = id } end
      W.bdata[id] = f
   end
   fixture(801, P3(5, 0, 1))
   fixture(802, P3(1, 0, 0))
   local ok, new_road, new_datum = pcall(road.add_hole, road, C3(P3(13, 0, 20), P3(14, 1, 22)))
   radiant.is_server = true
   if not ok then return 'ERROR ' .. tostring(new_road) end
   local out = { 'kept ' .. new_road.blocks:key(), 'fixtures ' .. table.concat(radiant.keys(new_road.fixtures), ',') }
   for bid, d in pairs(new_datum) do
      out[#out + 1] = 'new ' .. bid .. ' at ' .. tostring(d.origin) .. ' ' .. d.blocks:key()
      for _, m in ipairs(W.mutated) do
         if m.bid == bid then out[#out + 1] = 'fixture ' .. m.id .. ' world ' .. tostring(d.origin + m.origin) end
      end
   end
   return table.concat(out, ' / ')
end
do
   local s, p = run_road(STOCK.road, true), run_road(PATCHED.road, true)
   expect(p:find('fixture 801 world (15,0,21)', 1, true) and p:find('fixtures 802', 1, true), 'B road: a fixture on the split-off piece keeps its world place (' .. p .. ')')
   expect(not s:find('fixture 801 world (15,0,21)', 1, true) and s:find('fixture 801', 1, true), 'B road: stock moved it elsewhere (' .. s .. ')')
   expect(s:gsub('fixture 801 world %b()', '') == p:gsub('fixture 801 world %b()', ''), 'B road: the roads themselves as stock')
   expect(run_road(STOCK.road, false) == run_road(PATCHED.road, false), 'B road: on the client (no fixture moves) as stock')
   run_road(PATCHED.road, true)
   expect(has('road_fixture_origin: '), 'B road: road_fixture_origin ran line')
end
mutant('road_fixture_origin: the fixture origin twice', function()
   local src = mutate(PATCHED.road, '-new_data:get_origin() + stonehearth_expanded_fixture:get_world_origin()', '-new_data:get_origin() + stonehearth_expanded_fixture:get_origin() + stonehearth_expanded_fixture:get_origin()')
   expect(run_road(src, true):find('fixture 801 world (15,0,21)', 1, true), 'F')
end)

-- ===== fixture_data.lua: fixture_direction_copy ===========================================================================
local FD_STUBS = { ['lib.building.fixture_utils'] = { get_cutter_from_uri = function() return newR() end, get_bounds_from_uri = function() return cube_r(0, 0, 0, 1, 2, 1) end,
                    get_placement_from_uri = function() return true, false end, is_portal = function() return false end, get_grid_align_from_uri = function() return nil end }, constants = {}, ['lib.build_util'] = {} }
local DIRS = { { 0, 0, 1 }, { 0, 0, -1 }, { 1, 0, 0 }, { -1, 0, 0 } }
local function run_fd(src)
   reset(); fresh_baked()
   local FD = load_file(src, 'fd', FD_STUBS)
   local out = {}
   for _, d in ipairs(DIRS) do
      for _, op in ipairs({ 'rotate', 'translate_to_and_rotate', 'dangerous_rotate' }) do
         local dir = P3(d[1], d[2], d[3])
         local f = FD(1, 900, 'stonehearth:chair', 1, -1, P3(2, 0, 3), dir, nil, nil, 0)
         local g
         if op == 'rotate' then g = f:rotate(P2(1, 1))
         elseif op == 'translate_to_and_rotate' then g = f:translate_to_and_rotate(P3(4, 0, 4))
         else
            local before = f.direction
            f:dangerous_rotate(P3(0, 0, 0), 180)
            g = { direction = f.direction }
            f = { direction = before }
         end
         out[#out + 1] = op .. ' ' .. table.concat(d, ',') .. ': new ' .. tostring(g.direction) .. ' old ' .. tostring(f.direction) .. (rawequal(f.direction, g.direction) and ' shared' or '')
      end
   end
   return out
end
do
   local s, p = run_fd(STOCK.fd), run_fd(PATCHED.fd)
   for i, line in ipairs(p) do
      local d = DIRS[math.floor((i - 1) / 3) + 1]
      local new_s, new_p = s[i]:match('new (%b())'), line:match('new (%b())')
      expect(new_s == new_p, 'B fixture: ' .. line .. ': the turned direction as stock (' .. tostring(new_s) .. ')')
      expect(line:find('old (' .. table.concat(d, ',') .. ')', 1, true) and not line:find('shared', 1, true), 'B fixture: ' .. line .. ': the old data keeps its direction')
   end
   expect(s[1]:find('shared', 1, true) or not s[1]:find('old (0,0,1)', 1, true), 'B fixture: stock turned the old data\'s direction (' .. s[1] .. ')')
end
mutant('fixture_direction_copy: the point itself', function()
   local src = mutate(PATCHED.fd, 'local new_direction = Point3(direction.x, direction.y, direction.z)', 'local new_direction = direction')
   for i, line in ipairs(run_fd(src)) do expect(not line:find('shared', 1, true), 'F') end
end)

-- ===== template_utils.lua: template_alias_guard ===========================================================================
local function stub_class(make) return setmetatable({}, { __call = function(_, ...) return make(...) end }) end
local TU_STUBS = {
   ['lib.building.fixture_data'] = stub_class(function(building_id, bid, uri)
      radiant.resources.load_json(uri)                     -- FixtureData:__init reads the uri's json (fixture_utils.lua:16-22)
      return { bid = bid, uri = uri, get_bid = function() return bid end, get_uri = function() return 'fixture' end }
   end),
   ['lib.building.road_data'] = stub_class(function(building_id, bid) if W.bad_road then error('bad road part') end return { bid = bid, get_bid = function() return bid end } end),
   ['lib.building.mutation_utils'] = {}, ['lib.entity_forms.entity_forms_lib'] = {}, ['lib.build_util'] = {},
   ['lib.building.fixture_utils'] = {}, ['lib.building.region_utils'] = {},
}
for _, n in ipairs({ 'roof_data', 'room_data', 'stairs_data', 'wall_data', 'blocks_data', 'perimeter_wall_data', 'wall_map' }) do TU_STUBS['lib.building.' .. n] = stub_class(function() return {} end) end
local function part(cls, bid, uri)
   return { __classname = cls, bid = tostring(bid), uri = uri, origin = { x = 0, y = 0, z = 0 }, direction = { x = 0, y = 0, z = 1 }, owner_bid = '-1',
            fixtures = {}, masks = {}, masked = {}, supported = {}, supports = {}, adjacent = {}, hole_region = {}, color_region = {}, blocks = {}, rotation = '0' }
end
local TEMPLATES = {
   good = { part('stonehearth:RoadData', 1), part('stonehearth:FixtureData', 2, 'stonehearth:furniture:chair') },
   missing = { part('stonehearth:RoadData', 1), part('stonehearth:FixtureData', 2, 'stonehearth:furniture:chair'), part('stonehearth:FixtureData', 3, 'gone_mod:lamp') },
   bad_part = { part('stonehearth:RoadData', 1), part('stonehearth:FixtureData', 2, 'stonehearth:furniture:chair') },
   path_uri = { part('stonehearth:RoadData', 1), part('stonehearth:FixtureData', 2, 'stonehearth/entities/chair/chair.json') },
}
local function run_tu(src, which)
   reset(); fresh_baked()
   W.canonical = { ['stonehearth:furniture:chair'] = 'stonehearth/entities/furniture/chair/chair.json' }
   W.jsons = { ['stonehearth:furniture:chair'] = { components = {} }, ['stonehearth/entities/chair/chair.json'] = { components = {} } }
   W.bad_road = which == 'bad_part'
   local T = load_file(src, 'tu', TU_STUBS)
   T.load_template_data = function() return { header = { version = '1.0.0' }, data = TEMPLATES[which] } end
   local ok, res = pcall(T.load_template_as_temp, which, 1000)
   return { ok = ok, err = not ok and tostring(res) or nil, created = W.created, destroyed = W.destroyed, parts = W.bc and W.bc.parts or 0, finished = W.bc and W.bc.finished or false }
end
local function check_tu(src, is_patched, tag)
   for _, which in ipairs({ 'good', 'path_uri' }) do
      local r = run_tu(src, which)
      expect(r.ok and r.created == 1 and r.destroyed == 0 and r.parts == 2 and r.finished, tag .. ': ' .. which .. ': loads, as stock (' .. tostring(r.err) .. ')')
   end
   local r = run_tu(src, 'missing')
   if is_patched then
      expect(not r.ok and r.created == 0 and r.err:find('gone_mod:lamp', 1, true) and has('template_alias_guard: '), tag .. ': a missing item: an error naming it, no temp building made (' .. tostring(r.err) .. ')')
   else
      expect(not r.ok and r.created == 1 and r.destroyed == 0, tag .. ': stock: a missing item: an error and the temp building left')
   end
   r = run_tu(src, 'bad_part')
   if is_patched then
      expect(not r.ok and r.created == 1 and r.destroyed == 1 and r.err:find('bad road part', 1, true), tag .. ': a part that fails: the temp building destroyed, the error passed on (' .. tostring(r.err) .. ')')
   else
      expect(not r.ok and r.created == 1 and r.destroyed == 0, tag .. ': stock: a part that fails: the temp building left')
   end
end
check_tu(STOCK.tu, false, 'B stock template')
check_tu(PATCHED.tu, true, 'B patched template')
mutant('template_alias_guard: temp building not destroyed', function()
   check_tu(mutate(PATCHED.tu, 'if not stonehearth_expanded_loaded then radiant.entities.destroy_entity(building) if', 'if not stonehearth_expanded_loaded then if'), true, 'F')
end)
mutant('template_alias_guard: a uri without an alias counts as missing', function()
   check_tu(mutate(PATCHED.tu, 'local ok, loaded = pcall(radiant.resources.load_json, json.uri) if not ok or loaded == nil then return json.uri end', 'return json.uri'), true, 'F')
end)

-- every patched file loads without the helper (the game's require gives nil for a missing module)
for key in pairs(FILES) do
   reset()
   local stubs = ({ roof = ROOF_STUBS, pwd = PWD_STUBS, road = ROAD_STUBS, fd = FD_STUBS, tu = TU_STUBS })[key]
   local ok, err = pcall(load_file, PATCHED[key], key, stubs)
   expect(ok and #W.loop == 0, 'B: ' .. key .. ' loads without the helper ' .. tostring(err))
end

-- ===== E: the slots ======================================================================================================
local SLOTS = {
   { 'mu', 'add_hole_guard', nil, 'add_hole', 'v1556_errguards2.lua', false },
   { 'fu', 'fixture_no_mob', nil, 'get_bounds_from_uri', nil, false },
   { 'fu', 'fixture_no_mob', nil, 'get_cutter_from_uri', nil, false },
   { 'fu', 'fixture_no_mob', nil, 'bounds_origin_from_entity', 'v1548_errguards.lua', false },
   { 'fu', 'fixture_no_mob', nil, 'model_origin_from_entity', nil, false },
   { 'roof', 'roof_shape_once', nil, '__init', 'v403_roofshape.lua', true },
   { 'roof', 'roof_shape_once', nil, '_new', 'v403_roofshape.lua', true },
   { 'roof', 'roof_mask_once', nil, 'deferred_build', 'v366_roofmask.lua', true },
   { 'pwd', 'wall_rotate_paint', nil, 'rotate', 'v365_rotatefix.lua', true },
   { 'road', 'road_fixture_origin', nil, 'add_hole', 'v515_roadreflow.lua', false },
   { 'road', 'road_fixture_origin', nil, 'extrude', 'v515_roadreflow.lua', false },
   { 'fd', 'fixture_direction_copy', nil, 'dangerous_rotate', 'v521_fixturedirection.lua', false },
   { 'fd', 'fixture_direction_copy', nil, 'translate_to_and_rotate', 'v521_fixturedirection.lua', false },
   { 'fd', 'fixture_direction_copy', nil, 'rotate', 'v521_fixturedirection.lua', false },
   { 'tu', 'template_alias_guard', nil, 'load_template_as_temp', 'template_dep_guard.lua', false },
}
local STUBS_OF = { roof = ROOF_STUBS, pwd = PWD_STUBS, road = ROAD_STUBS, fd = FD_STUBS, tu = TU_STUBS }
local TWIN_DIR = '@mods/aoc/patches/'
for _, s in ipairs(SLOTS) do
   local key, name, field, twin, switch = s[1], s[2], s[4], s[5], s[6]
   local tag = 'E ' .. name .. ' ' .. field
   reset(); fresh_baked()
   local C = load_file(PATCHED[key], key, STUBS_OF[key])
   local ours = rawget(C, field)
   game_loop()
   expect(ours and has('baked: ' .. name .. ': on (' .. (switch and '' or 'no switch; ') .. field .. ', stonehearth/' .. FILES[key]), tag .. ': "on ... in its slot" at the first game loop')
   local other = assert(loadstring('return function() end', twin and (TWIN_DIR .. twin) or '@mods/other_mod/x.lua'))()
   C[field] = other
   for _, fn in ipairs(W.listeners['radiant:required_loaded'] or {}) do fn() end
   game_loop()
   if twin then
      expect(rawget(C, field) == ours and has('took it back'), tag .. ': the twin\'s function is replaced by ours')
   else
      expect(rawget(C, field) == other and has(name .. ': NOT in its slot'), tag .. ': another function is left, said')
   end
   local sandboxed = assert(loadstring('return function() end'))()
   C[field] = sandboxed
   W.log = {}
   for _, fn in ipairs(W.listeners['radiant:required_loaded'] or {}) do fn() end
   game_loop()
   expect(rawget(C, field) == sandboxed and has(name .. ': NOT in its slot'), tag .. ': a function without a file name is left')
   if switch then
      reset({ ['mods.stonehearth.stonehearth_expanded_' .. name] = false }); fresh_baked()
      load_file(PATCHED[key], key, STUBS_OF[key])
      game_loop()
      expect(has('baked: ' .. name .. ': off (mods.stonehearth.stonehearth_expanded_' .. name .. ' = false'), tag .. ': switch off: "off" line')
   end
end

for _, m in ipairs(mutations) do print('mutation ' .. m) end
print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails) os.exit(1) end
print('PASS')

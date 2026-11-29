-- Offline test for stonehearth_expanded_buildfix ladder_keep (docs\builders_idle.md, ladder item).
-- Loads the stock scaffolding.lua twice (stock / patched by stonehearth_expanded_buildfix_server.lua) with stand-in csg types and a
-- stand-in ladder service, then walks random scaffolding top shapes (one-block-deep row: runs of different heights,
-- gaps / dips like the one in front of a window, and a random internal split of each run into cubes, as Region3's cube
-- decomposition changes when blocks are added).
--  A. no ladders yet: the fix requests exactly the ladders stock requests (same points, same order);
--  B. after every change: each walkable section has exactly one ladder that reaches its top, no ladder serves nothing
--     (both versions); counts the ladders each version drops (= torn down) and requests.
-- Usage: luarun.exe <lua dll> ladder_keep_test.lua <stock scaffolding.lua> <stonehearth_expanded_buildfix_server.lua> [seeds] [steps]
local SC_PATH, MOD_PATH = arg[1], arg[2]
local SEEDS, STEPS = tonumber(arg[3] or '300'), tonumber(arg[4] or '200')
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
local SSRC, MSRC = read(SC_PATH), read(MOD_PATH)

local function make_rng(seed)
   local s = seed % 2147483647; if s <= 0 then s = s + 2147483646 end
   return function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
end

local function P3(x, y, z) return { x = x, y = y, z = z } end
local function P2(x, y) return { x = x, y = y } end
local function C3(a, b) return { min = a, max = b } end
local function new_map()
   local m = { d = {} }
   local function k(p) return p.x .. ',' .. p.y end
   function m:add(p, v) self.d[k(p)] = { key = p, v = v } end
   function m:remove(p) self.d[k(p)] = nil end
   function m:contains(p) return self.d[k(p)] ~= nil end
   function m:get(p) local e = self.d[k(p)]; return e and e.v end
   function m:clear() self.d = {} end
   function m:each()
      local ks = {}
      for kk in pairs(self.d) do ks[#ks + 1] = kk end
      table.sort(ks)
      local i = 0
      return function() i = i + 1; local e = ks[i] and self.d[ks[i]]; if e then return e.key, e.v end end
   end
   return m
end

local W                                                   -- current world (stock or fixed)
local function setup(patched)
   W = { req = 0, drop = 0, log = {} }
   _G.class = function() local c = {}; c.__index = c; return c end
   _G._radiant = { csg = { Point2 = P2, Point3 = P3, Cube3 = C3, Region2 = {}, Region3 = {} }, dm = { TraceCategories = {} },
                   sim = { alloc_point2_map = new_map } }
   local real_require = require
   _G.require = function(name)
      if name == 'stonehearth.lib.build_util' or name == 'lib.csg.csg_lib' then return {} end
      return real_require(name)
   end
   _G.radiant = {
      log = { create_logger = function() local lg = {}; local f = function() return lg end; lg.info, lg.debug, lg.detail, lg.spam = f, f, f, f; return lg end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      entities = { get_world_grid_location = function() return P3(0, 0, 0) end },
      util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_buildfix.ladder_keep' then return true end; return d end },
      events = { listen = function(o, ev, a, b) W.required_loaded = function() b(a) end end },
   }
   _G.stonehearth = { build = { request_ladder_to = function(self, owner, point, normal, opts)
      W.req = W.req + 1
      local r = { p = P3(point.x, point.y, point.z), alive = true }
      function r:get_climb_to() return self.p end
      function r:destroy() if self.alive then self.alive = false; W.drop = W.drop + 1 end end
      return r
   end } }
   local SC = assert(loadstring(SSRC, '@stonehearth/components/building2/scaffolding/scaffolding.lua'))()
   _G.require = real_require
   radiant.mods = { require = function(name)
      if name == 'stonehearth.components.building2.scaffolding.scaffolding' then return SC end
      return nil
   end }
   if patched then
      _G.stonehearth_expanded_buildfix = nil
      assert(loadstring(MSRC, '@stonehearth_expanded_buildfix_server.lua'))()
      W.required_loaded()
      local ok = false
      for _, l in ipairs(W.log) do if l:find('ladder_keep: applied', 1, true) then ok = true end end
      assert(ok, 'ladder_keep not applied: ' .. table.concat(W.log, ' / '))
   end
   local top = { cubes = {} }
   function top:translated() return self end
   function top:each_cube() local i = 0; return function() i = i + 1; return self.cubes[i] end end
   local rgn = { peel = function() return top end }
   local entity = { get_component = function() return { get_region = function() return { get = function() return rgn end } end } end }
   local s = setmetatable({ _entity = entity, _sv = { normal = P3(0, 0, 1), _ladders = new_map(), _ladder_mask = new_map() } }, SC)
   return s, top
end

-- shapes: heights per column (0 = no scaffolding), each run of equal height split into random cubes
local N = 14
local function cubes_of(h, rnd)
   local cubes = {}
   local x = 0
   while x < N do
      if h[x] == 0 then x = x + 1
      else
         local x1 = x
         while x1 + 1 < N and h[x1 + 1] == h[x] do x1 = x1 + 1 end
         local a = x
         while a <= x1 do                                 -- random split of the run [x, x1]
            local b = math.min(x1, a + rnd(x1 - a + 1) - 1)
            cubes[#cubes + 1] = C3(P3(a, h[x] - 1, 0), P3(b + 1, h[x], 1))
            a = b + 1
         end
         x = x1 + 1
      end
   end
   -- the engine hands cubes in no particular order; stock sorts them
   for i = #cubes, 2, -1 do local j = rnd(i); cubes[i], cubes[j] = cubes[j], cubes[i] end
   return cubes
end

local function sections(cubes)                          -- the stock rule, independently
   local s = {}
   for i, c in ipairs(cubes) do s[i] = c end
   table.sort(s, function(a, b) return a.min.x < b.min.x end)
   local res, cur = {}, {}
   for i, c in ipairs(s) do
      cur[#cur + 1] = c
      local n = s[i + 1]
      local boundary = (not n) or n.min.y > c.min.y + 1 or n.min.y + 1 < c.min.y or c.max.x ~= n.min.x
      if boundary then res[#res + 1] = cur; cur = {} end
   end
   return res
end

local function check(s, top, label)
   local secs = sections(top.cubes)
   local live = {}
   for _, lh in s._sv._ladders:each() do if lh.alive then live[#live + 1] = lh:get_climb_to() end end
   assert(#live == #secs, string.format('%s: %d ladders for %d sections', label, #live, #secs))
   for _, sec in ipairs(secs) do
      local n = 0
      for _, p in ipairs(live) do
         for _, c in ipairs(sec) do
            if p.y == c.min.y and p.x >= c.min.x and p.x < c.max.x then n = n + 1; break end
         end
      end
      assert(n == 1, string.format('%s: a section has %d ladders reaching its top', label, n))
   end
end

-- A. fresh scaffolding: same requests
for seed = 1, SEEDS do
   local out = {}
   for k, patched in ipairs({ false, true }) do
      local rnd = make_rng(seed)
      local s, top = setup(patched)
      local h = {}
      for x = 0, N - 1 do h[x] = (rnd(5) == 1) and 0 or rnd(6) end
      top.cubes = cubes_of(h, rnd)
      s:_update_required_ladders()
      local pts = {}
      for _, lh in s._sv._ladders:each() do local p = lh:get_climb_to(); pts[#pts + 1] = p.x .. ',' .. p.y .. ',' .. p.z end
      out[k] = table.concat(pts, ' ') .. ' req=' .. W.req
   end
   assert(out[1] == out[2], 'seed ' .. seed .. ': fresh requests differ: ' .. out[1] .. ' | ' .. out[2])
end
print(string.format('A. fresh scaffolding: %d seeds, fixed requests the same ladders as stock', SEEDS))

-- B. changing shapes
local tot = { { req = 0, drop = 0 }, { req = 0, drop = 0 } }
local steps = 0
for seed = 1, SEEDS do
   for k, patched in ipairs({ false, true }) do
      local rnd = make_rng(seed)
      local s, top = setup(patched)
      local h = {}
      for x = 0, N - 1 do h[x] = (rnd(5) == 1) and 0 or rnd(3) end
      top.cubes = cubes_of(h, rnd)
      s:_update_required_ladders()
      W.req, W.drop = 0, 0
      for step = 1, STEPS do
         local r = rnd(10)
         if r <= 6 then                                   -- a column of scaffolding rises (blocks placed)
            local x = rnd(N) - 1
            if h[x] > 0 and h[x] < 12 then h[x] = h[x] + 1 end
         elseif r <= 7 then                               -- a gap fills / a dip forms (window piece lags)
            local x = rnd(N) - 1
            h[x] = (h[x] == 0) and (rnd(3)) or h[x]
         end                                              -- else: same shape, new internal cube split only
         top.cubes = cubes_of(h, rnd)
         s:_update_required_ladders()
         check(s, top, string.format('%s seed %d step %d', patched and 'fixed' or 'stock', seed, step))
         if k == 2 then steps = steps + 1 end
      end
      tot[k].req = tot[k].req + W.req
      tot[k].drop = tot[k].drop + W.drop
   end
end
print(string.format('B. %d shape changes: every section always has exactly one ladder reaching its top (stock and fixed)', steps))
print(string.format('   ladders dropped (torn down / flipped): stock %d, fixed %d;  ladders requested: stock %d, fixed %d',
   tot[1].drop, tot[2].drop, tot[1].req, tot[2].req))
assert(tot[2].drop < tot[1].drop, 'the fix should drop fewer ladders')
print('PASS')

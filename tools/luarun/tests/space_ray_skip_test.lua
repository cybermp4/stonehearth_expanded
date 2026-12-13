-- Offline test for stonehearth_expanded_aifix space_ray_skip (exact; on by default; the other mod idea v1326, clean-room;
-- our notes item 1). Loads stock's REAL ai/observers/open_space_observer.lua twice under its own name (S =
-- stock, F = with the REAL stonehearth_expanded_aifix_server.lua applied as the baked file), and gives both the same mock
-- engine: a voxel nav grid and _physics:shoot_ray on one line walker (start block first, end block last; "keep the
-- blocked block" false: the open blocks up to the first blocked one, the last of them or nil), every call traced.
--  A  applied by default; off with false; a moved stock function; the other mod with stock in the slot: applied
--  B  random worlds and hearthlings (head blocks inside walls, in the open, at corners, fractional points): for every
--     sample the result of _raycast_base (nil, or the 8 vertices bit for bit), of _estimate_open_space (volume, apex),
--     and the engine calls are stock's - the same calls in the same order, but for a blocked start only the first of
--     stock's four axis rays; counters (samples, blocked starts)
--  C  verify = true: stock's result returned, 0 mismatches
-- Usage: luarun.exe <lua dll> space_ray_skip_test.lua <stock open_space_observer.lua> <stonehearth_expanded_aifix_server.lua>
--        [seeds] [mutation]
--   mutations (each must FAIL): neg_ray, skip_open, z_order
local OS_PATH, MOD_PATH = arg[1], arg[2]
local SEEDS = tonumber(arg[3] or '') or 80
local MUTATION = (arg[4] ~= nil and arg[4] ~= '' and arg[4] ~= '-') and arg[4] or nil
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local OS_SRC, MOD_SRC = read(OS_PATH), read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, true), 'mutation anchor not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   neg_ray = { "location + self._x_ray_neg, false, 0)   -- [changed] after the test", "location + self._x_ray_pos, false, 0)" },
   skip_open = { "if not vertex_0 then                                                                    -- [changed] tested first",
                 "if not vertex_0 or vertex_0.x % 3 == 0 then" },
   z_order = { "      local vertex_90  = physics:shoot_ray(location, location + self._z_ray_pos, false, 0)   -- [changed] after the test\n" ..
               "      local vertex_180 = physics:shoot_ray(location, location + self._x_ray_neg, false, 0)   -- [changed] after the test\n",
               "      local vertex_180 = physics:shoot_ray(location, location + self._x_ray_neg, false, 0)\n" ..
               "      local vertex_90  = physics:shoot_ray(location, location + self._z_ray_pos, false, 0)\n" },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m) if c then passes = passes + 1 else fails = fails + 1; if fails <= 25 then print('FAIL: ' .. m) end end end
local function rng_new(seed)
   local s = seed % 2147483647
   if s <= 0 then s = s + 2147483646 end
   local r = {}
   function r.next() s = (s * 16807) % 2147483647; return s end
   function r.int(a, b) return a + r.next() % (b - a + 1) end
   function r.real() return r.next() / 2147483647 end
   return r
end
local function num(v)
   if type(v) ~= 'number' then return type(v) .. ':' .. tostring(v) end
   if v ~= v then return 'nan' end
   if v == 0 and 1 / v < 0 then return '-0' end
   return string.format('%.17g', v)
end

-- Point3: a mutable value (stock writes vertex_180.x etc.); + makes a new point
local P3 = {}
P3.__index = P3
local function new_point(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, P3) end
P3.__add = function(a, b) return new_point(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__tostring = function(p) return '(' .. num(p.x) .. ',' .. num(p.y) .. ',' .. num(p.z) .. ')' end
function P3:get_xyz() return self.x, self.y, self.z end
function P3:set(x, y, z) self.x, self.y, self.z = x, y, z end
local Point3 = setmetatable({ zero = new_point(0, 0, 0) }, { __call = function(_, x, y, z) return new_point(x, y, z) end })

-- the engine ---------------------------------------------------------------------------------------------------------------
local W = { trace = {}, blocked = {} }
local function key(x, y, z) return x .. ',' .. y .. ',' .. z end
local function eround(v) return math.floor(v + 0.5) end
local function walk(a, b, visit)
   local sx, sy, sz = eround(a.x), eround(a.y), eround(a.z)
   local ex, ey, ez = eround(b.x), eround(b.y), eround(b.z)
   local dx, dy, dz = ex - sx, ey - sy, ez - sz
   local n = math.max(math.abs(dx), math.abs(dy), math.abs(dz))
   for i = 0, n do
      local x, y, z = sx, sy, sz
      if n > 0 then
         x, y, z = sx + math.floor(dx * i / n + 0.5), sy + math.floor(dy * i / n + 0.5), sz + math.floor(dz * i / n + 0.5)
      end
      if visit(x, y, z) then return end
   end
end
local physics = {}
function physics:shoot_ray(a, b, keep_blocked, grid)
   W.trace[#W.trace + 1] = 'ray ' .. tostring(a) .. ' ' .. tostring(b) .. ' ' .. tostring(keep_blocked) .. ' ' .. tostring(grid)
   local last
   walk(a, b, function(x, y, z)
      if W.blocked[key(x, y, z)] then
         if keep_blocked then last = new_point(x, y, z) end
         return true
      end
      last = new_point(x, y, z)
      return false
   end)
   return last
end

local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls) return setmetatable({}, cls) end })
end
local CONSTANTS = { space = { BASE_RAYCAST_RADIUS = 7, APEX_RAYCAST_HEIGHT = 3, SAMPLING_PERIOD = '5m+5m' } }
local RAYCAST_LIB = { get_raycast_offset = function() return new_point(0, 2, 0) end }
local function polygon_area(v)   -- shoelace on x / z
   local a = 0
   for i = 1, #v do
      local p, q = v[i], v[i % #v + 1]
      a = a + p.x * q.z - q.x * p.z
   end
   return math.abs(a) / 2
end

local function new_env(config, opts)
   opts = opts or {}
   -- the fix is off by default since the 405 verify run (nothing to save); these tests model it switched on unless the
   -- config says otherwise or opts.default_switch asks for the real default
   if not opts.default_switch then
      local switched = {}
      for k, v in pairs(config or {}) do switched[k] = v end
      if switched['mods.stonehearth_expanded_aifix.space_ray_skip'] == nil then
         switched['mods.stonehearth_expanded_aifix.space_ray_skip'] = true
      end
      config = switched
   end
   local env = setmetatable({}, { __index = _G })
   env._G = env
   W.log = {}
   env._physics = physics
   env._radiant = { csg = { Point3 = Point3, Point2 = Point3 }, math = { calculate_xz_polygon_area = polygon_area } }
   env.class = class
   env.require = function(p)
      if p == 'constants' then return CONSTANTS end
      if p == 'ai.lib.raycast_lib' then return RAYCAST_LIB end
      error('unexpected require ' .. tostring(p))
   end
   local cls
   env.radiant = {
      class = class,
      log = { write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end,
              create_logger = function() return setmetatable({}, { __index = function() return function(self) return self end end }) end },
      util = { get_global_config = function(k, d) local v = (config or {})[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end },
      events = { listen = function(obj, ev, a, b)
                    if ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end
                    return { destroy = function() end }
                 end },
      mods = { require = function(p)
                  if p == 'stonehearth.ai.observers.open_space_observer' then return cls end
                  return nil
               end,
               load_script = function() return nil end },
   }
   env.stonehearth = {}
   cls = setfenv(assert(loadstring((opts.prefix or '') .. OS_SRC, '@stonehearth/ai/observers/open_space_observer.lua')), env)()
   local stock_fn = cls._raycast_base
   env.aoc = opts.other_mod and {} or nil
   setfenv(assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/aifix_server.lua')), env)()
   W.required_loaded()
   env.aoc = nil
   return cls, env.stonehearth_expanded_aifix, stock_fn
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function observer(cls)
   local o = cls()
   o._sv = { _entity = { name = 'h' } }
   o:activate()
   return o
end
local function enc_vertices(v)
   if v == nil then return 'nil' end
   local out = {}
   for i = 1, 8 do out[i] = v[i] and tostring(v[i]) or 'nil' end
   return table.concat(out, ' ') .. ' n=' .. #v
end

-- A -----------------------------------------------------------------------------------------------------------------------
local Stock = new_env({ ['mods.stonehearth_expanded_aifix.space_ray_skip'] = false })
expect(has('space_ray_skip: NOT applied (off (default; on: mods.stonehearth_expanded_aifix.space_ray_skip = true))'), 'A: off')
expect(debug.getinfo(Stock._raycast_base, 'S').linedefined == 129, 'A: off: stock function kept')
local Default = new_env(nil, { default_switch = true })
expect(has('space_ray_skip: NOT applied (off (default; on: mods.stonehearth_expanded_aifix.space_ray_skip = true))'), 'A: off by default')
expect(debug.getinfo(Default._raycast_base, 'S').linedefined == 129, 'A: off by default: stock function kept')
local Fixed, MOD = new_env()
expect(has('space_ray_skip: applied'), 'A: applied when switched on')
expect(MOD._space_ray_skip and Fixed._raycast_base == MOD._space_ray_skip.raycast_base, 'A: replaced')
new_env(nil, { other_mod = true })
expect(has('space_ray_skip: applied'), 'A: the other mod installed, its fix not in the slot: ours applies (other_best_of_test)')
new_env(nil, { prefix = '\n' })
expect(has('space_ray_skip: NOT applied (OpenSpaceObserver._raycast_base is not the stock one'), 'A: moved')
print('A ok')

-- B -----------------------------------------------------------------------------------------------------------------------
local function build_world(r)
   W.blocked = {}
   local size = r.int(6, 24)
   for x = -size, size do
      for z = -size, size do
         for y = -2, 0 do W.blocked[key(x, y, z)] = true end
         local roll = r.int(1, 100)
         if roll <= 8 then for y = 1, r.int(1, 6) do W.blocked[key(x, y, z)] = true end      -- walls, trees
         elseif roll <= 10 then W.blocked[key(x, r.int(2, 4), z)] = true end                -- a ceiling block
      end
   end
   if r.int(1, 3) == 1 then   -- a room
      local x0, z0, w, d = r.int(-size, 0), r.int(-size, 0), r.int(2, 9), r.int(2, 9)
      for x = x0, x0 + w do for z = z0, z0 + d do
         if x == x0 or x == x0 + w or z == z0 or z == z0 + d then for y = 1, 4 do W.blocked[key(x, y, z)] = true end end
         W.blocked[key(x, 5, z)] = true
      end end
   end
   return size
end
local samples, blocked_starts = 0, 0
local S_COUNT = { samples = 0, skipped = 0 }
for seed = 1, SEEDS do
   local r = rng_new(seed * 13 + 5)
   local size = build_world(r)
   local so, fo = observer(Stock), observer(Fixed)
   for i = 1, 60 do
      local loc = new_point(r.int(-size, size), r.int(0, 4), r.int(-size, size))
      if i % 7 == 0 then loc = new_point(loc.x + r.real() - 0.5, loc.y + r.real() - 0.5, loc.z + r.real() - 0.5) end
      local origin = loc + new_point(0, 2, 0)
      W.trace = {}
      local sv = so:_raycast_base(origin)
      local st = W.trace
      W.trace = {}
      local fv = fo:_raycast_base(origin)
      local ft = W.trace
      samples = samples + 1
      local label = string.format('B seed %d sample %d at %s', seed, i, tostring(origin))
      expect(enc_vertices(sv) == enc_vertices(fv), label .. ': vertices ' .. enc_vertices(sv) .. ' / ' .. enc_vertices(fv))
      if sv == nil then
         blocked_starts = blocked_starts + 1
         expect(#st == 4 and #ft == 1 and ft[1] == st[1], label .. ': blocked start: only the first axis ray (' .. #st .. ' / ' .. #ft .. ')')
      else
         local same = #st == #ft
         for k = 1, #st do same = same and st[k] == ft[k] end
         expect(same and #st == 8, label .. ': stock\'s 8 engine calls in stock\'s order')
      end
      -- the whole estimate
      W.trace = {}
      local v1, b1, a1 = so:_estimate_open_space(loc)
      local v2, b2, a2 = fo:_estimate_open_space(loc)
      expect(num(v1) == num(v2) and enc_vertices(b1) == enc_vertices(b2) and tostring(a1) == tostring(a2), label .. ': estimate ' .. num(v1) .. ' / ' .. num(v2))
   end
end
local SR = MOD._space_ray_skip
expect(SR.samples == 2 * samples and SR.skipped == 2 * blocked_starts, string.format('B: counters %d / %d (want %d / %d)', SR.samples, SR.skipped, 2 * samples, 2 * blocked_starts))
expect(blocked_starts > samples / 20 and blocked_starts < samples * 0.8, string.format('B: coverage: %d of %d samples with a blocked start', blocked_starts, samples))
print(string.format('B ok: %d samples, %d with a blocked start (%.1f %%: 3 of 9 rays saved each)', samples, blocked_starts, 100 * blocked_starts / samples))

-- C: verify ---------------------------------------------------------------------------------------------------------------
local Verify, VMOD = new_env({ ['mods.stonehearth_expanded_aifix.verify'] = true })
expect(has('space_ray_skip: applied'), 'C: applied')
do
   local r = rng_new(77)
   local size = build_world(r)
   local so, vo = observer(Stock), observer(Verify)
   for i = 1, 400 do
      local origin = new_point(r.int(-size, size), r.int(2, 6), r.int(-size, size))
      expect(enc_vertices(so:_raycast_base(origin)) == enc_vertices(vo:_raycast_base(origin)), 'C: stock\'s result ' .. i)
   end
   local V = VMOD._space_ray_skip
   expect(V.verified == 400 and V.mismatches == 0 and V.skipped > 0, string.format('C: %d compared, %d mismatches, %d skipped', V.verified, V.mismatches, V.skipped))
end
print('C ok')

if fails > 0 then
   print(string.format('FAILED (%d failures, %d checks passed)', fails, passes))
   os.exit(1)
end
print(string.format('PASS (0 failures, %d checks)', passes))

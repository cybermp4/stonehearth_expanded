-- Offline test for stonehearth_expanded_ace PATCH 116 field_sky_rays (exact, a performance change; the other mod idea v1482,
-- clean-room; our notes item 2). Loads stock's REAL ai/lib/raycast_lib.lua and ACE's REAL
-- monkey_patches/ace_raycast_lib.lua + ace_terrain_service.lua under their own names (mixed in as ACE does), and the whole
-- stonehearth_expanded_ace server file. The engine is a mock: a voxel world with a nav grid (blocked blocks), entities per
-- block (terrain = the root entity, crops, trees, others; get_entities_at_point gives a fresh table, so pairs runs in the
-- same order every call), and ONE line walker used by both _physics:walk_line and _physics:shoot_ray, as the engine does
-- (our notes: 0xB2FA80 behind both; the start block first, the end block last). The engine's point rounding
-- is floor(v + 0.5); Point3:to_closest_int rounds halves away from zero (a different rule on purpose: the patch must not
-- depend on the two agreeing).
--  A  applied by default; the class function is seen by the terrain service instance
--  B  random worlds: every get_sky_visibility (distances nil / 100 / others, many ray sets) and every is_sight_blocked
--     (any points, blocked starts, start = end) gives ACE's answer bit for bit (NaN too), and the trace of
--     get_entities_at_point / ignore-function calls (block, entity, order, count) is ACE's; the counters add up; case
--     coverage: open, stopped, walked on (an ignored block, then a stop or the end)
--  C  NUM_SUNLIGHT_CHECK_ANGLES 3 / 1 (NaN) / 7.5 / not a number (ACE's error)
--  D  verify mode (2): ACE's answers, 0 mismatches
--  E  stand-downs: switch 0, a moved ACE / stock function; shoot_ray_filtered replaced after the load: ACE's code
-- Usage: luarun.exe <lua dll> field_sky_rays_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [seeds] [mutation]
--   mutations (each must FAIL): reeval_q, open_shortcut, keep_true_b, ray_angle, no_stop_check, over156, over1482
local STOCK, ACE, MOD_PATH = arg[1], arg[2], arg[3]
local SEEDS = tonumber(arg[4] or '') or 60
local MUTATION = (arg[5] ~= nil and arg[5] ~= '' and arg[5] ~= '-') and arg[5] or nil
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local RL_SRC = read(STOCK .. '/ai/lib/raycast_lib.lua')
local ACE_RL_SRC = read(ACE .. '/monkey_patches/ace_raycast_lib.lua')
local ACE_TS_SRC = read(ACE .. '/monkey_patches/ace_terrain_service.lua')
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, true), 'mutation anchor not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   reeval_q = { "            if first then                              -- q, the first blocked block (known: go on)\n", "            if false then\n" },
   open_shortcut = { "      SKY.walked = SKY.walked + 1", "      do return q:to_closest_int() ~= destination_point:to_closest_int() end\n      SKY.walked = SKY.walked + 1" },
   keep_true_b = { "local result = physics:shoot_ray(source_point, destination_point, false, 0)", "local result = physics:shoot_ray(source_point, destination_point, true, 0)" },
   ray_angle = { "local pi_coeff = i / num_angles", "local pi_coeff = (i + 0.001) / num_angles" },
   no_stop_check = { "if stops_at(q, ignore_entity_fn) then", "if true then" },
   over156 = { "   local over_v156 = twin_holds(ace_blocked, 'v156_ray.lua')\n", "   local over_v156 = false\n" },
   over1482 = { "   local over_v1482 = twin_holds(ace_vis, 'v1482_skyrays.lua')\n", "   local over_v1482 = false\n" },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m) if c then passes = passes + 1 else fails = fails + 1; if fails <= 25 then print('FAIL: ' .. m) end end end

-- deterministic RNG (LCG)
local function rng_new(seed)
   local s = seed % 2147483647
   if s <= 0 then s = s + 2147483646 end
   local r = {}
   function r.next() s = (s * 16807) % 2147483647; return s end
   function r.int(a, b) return a + r.next() % (b - a + 1) end
   function r.real() return r.next() / 2147483647 end
   return r
end
local function num(v)   -- bit-exact text: -0 and NaN apart
   if type(v) ~= 'number' then return type(v) .. ':' .. tostring(v) end
   if v ~= v then return 'nan' end
   if v == 0 and 1 / v < 0 then return '-0' end
   return string.format('%.17g', v)
end

-- Point3 (the engine's is a value type; + and * give new points, == compares coordinates)
local P3 = {}
P3.__index = P3
local function new_point(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, P3) end
P3.__add = function(a, b) return new_point(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__sub = function(a, b) return new_point(a.x - b.x, a.y - b.y, a.z - b.z) end
P3.__mul = function(a, k) return new_point(a.x * k, a.y * k, a.z * k) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__tostring = function(p) return '(' .. num(p.x) .. ',' .. num(p.y) .. ',' .. num(p.z) .. ')' end
local function half_away(v) if v < 0 then return -math.floor(-v + 0.5) end return math.floor(v + 0.5) end
function P3:to_closest_int() return new_point(half_away(self.x), half_away(self.y), half_away(self.z)) end
function P3:get_xyz() return self.x, self.y, self.z end
function P3:set(x, y, z) self.x, self.y, self.z = x, y, z end
local Point3 = setmetatable({ zero = new_point(0, 0, 0) }, { __call = function(_, x, y, z) return new_point(x, y, z) end })

local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end

-- the world --------------------------------------------------------------------------------------------------------------
local ROOT = 1
local W
local function key(x, y, z) return x .. ',' .. y .. ',' .. z end
local function eround(v) return math.floor(v + 0.5) end   -- the engine's conversion of a point to a block
local function walk(a, b, visit)                          -- the ONE line walker: start first, end last, no block twice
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
local function blocked(x, y, z) return W.blocked[key(x, y, z)] == true end
local physics = {}
function physics:is_blocked(p, grid)
   assert(grid == 0, 'grid 0')
   W.cost.is_blocked = W.cost.is_blocked + 1
   return blocked(eround(p.x), eround(p.y), eround(p.z))
end
function physics:walk_line(a, b, fn, grid)
   assert(grid == 0, 'grid 0')
   W.cost.walk_line = W.cost.walk_line + 1
   walk(a, b, function(x, y, z)
      W.cost.callbacks = W.cost.callbacks + 1
      return fn(new_point(x, y, z)) == true
   end)
end
function physics:shoot_ray(a, b, keep_blocked, grid)
   assert(grid == 0, 'grid 0')
   W.cost.shoot_ray = W.cost.shoot_ray + 1
   local last
   walk(a, b, function(x, y, z)
      if blocked(x, y, z) then
         if keep_blocked then last = new_point(x, y, z) end
         return true
      end
      last = new_point(x, y, z)
      return false
   end)
   return last
end
local function get_entities_at_point(p)
   local x, y, z = eround(p.x), eround(p.y), eround(p.z)
   W.trace[#W.trace + 1] = 'E ' .. key(x, y, z)
   local out = {}
   for _, rec in ipairs(W.ents[key(x, y, z)] or {}) do out[rec.id] = rec.e end
   return out
end

local function build_world(seed)
   local r = rng_new(seed * 31 + 7)
   W.blocked, W.ents = {}, {}
   local nid = 1000
   local function add(x, y, z, kind, solid)
      local k = key(x, y, z)
      if solid then W.blocked[k] = true end
      local list = W.ents[k] or {}
      W.ents[k] = list
      if kind == 'terrain' then
         table.insert(list, r.int(1, #list + 1), { id = ROOT, e = { id = ROOT, kind = 'terrain' } })
      elseif kind then
         nid = nid + r.int(1, 97)
         table.insert(list, r.int(1, #list + 1), { id = nid, e = { id = nid, kind = kind, ignore = r.int(0, 1) == 1 } })
      end
   end
   local size = r.int(14, 40)
   for x = -size, size do
      for z = -size, size do
         local h = r.int(0, 2)
         for y = -2, h do add(x, y, z, 'terrain', true) end
         local roll = r.int(1, 100)
         if roll <= 12 then                       -- a crop (solid or not)
            add(x, h + 1, z, 'crop', r.int(0, 2) > 0)
            if r.int(1, 4) == 1 then add(x, h + 1, z, 'crop', true) end
            if r.int(1, 6) == 1 then add(x, h + 1, z, 'other', true) end
         elseif roll <= 15 then                   -- a tree
            local th = r.int(3, 9)
            for y = h + 1, h + th do add(x, y, z, 'tree', true) end
            for dx = -1, 1 do for dz = -1, 1 do if r.int(1, 2) == 1 then add(x + dx, h + th + 1, z + dz, 'leaf', true) end end end
         elseif roll <= 17 then                   -- blocked, nothing there (a building region)
            add(x, h + 1 + r.int(0, 6), z, nil, true)
         elseif roll <= 19 then                   -- an entity that does not block
            add(x, h + 1, z, 'other', false)
         elseif roll <= 21 then                   -- a roof over the field
            for y = h + 5, h + 6 do add(x, y, z, r.int(1, 3) == 1 and 'crop' or 'roof', true) end
         elseif roll == 22 then                   -- terrain floating above (an overhang)
            add(x, h + r.int(4, 30), z, 'terrain', true)
         end
      end
   end
   W.size = size
   return r
end

-- the scripts ------------------------------------------------------------------------------------------------------------
local function new_env(config, opts)
   opts = opts or {}
   W = { log = {}, trace = {}, config = config or {}, rt = 0,
         cost = { is_blocked = 0, walk_line = 0, callbacks = 0, shoot_ray = 0 } }
   _G.stonehearth_expanded_ace, _G.stonehearth_expanded_bugfix, _G.aoc = nil, nil, opts.other_mod and {} or nil
   _G.class = class
   _G._physics = physics
   _G._radiant = { csg = { Point3 = Point3, Cube3 = function(p) return { p = p } end }, om = { Entity = 'Entity' } }
   local C = { raycast = { STANDING_RAYCAST_HEIGHT = 2, SLEEPING_RAYCAST_HEIGHT = 1 }, terrain = { NUM_SUNLIGHT_CHECK_ANGLES = 6 } }
   W.C = C
   local mods = {}
   _G.require = function(p)
      if p == 'constants' then return C end
      if p == 'stonehearth.lib.csg.csg_lib' then return {} end
      if p == 'stonehearth.ai.lib.raycast_lib' then return mods.RL end
      error('unexpected require ' .. tostring(p))
   end
   _G.stonehearth = { constants = C }
   _G.radiant = {
      class = class,
      _root_entity_id = ROOT,
      validator = {},
      terrain = { get_entities_at_point = get_entities_at_point },
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end,
              create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end },
      util = { get_global_config = function(k, dflt) local v = W.config[k]; if v == nil then return dflt end return v end },
      events = { UNLISTEN = {}, listen = function() return { destroy = function() end } end },
      on_game_loop_once = function() return { destroy = function() end } end,
      get_realtime = function() return W.rt end,
      mods = { require = function(p)
                  if p == 'stonehearth.ai.lib.raycast_lib' then return mods.RL end
                  if p == 'stonehearth.services.server.terrain.terrain_service' then return mods.TS end
                  if p == 'stonehearth_ace.monkey_patches.ace_raycast_lib' then return mods.ACER end
                  if p == 'stonehearth_ace.monkey_patches.ace_terrain_service' then return mods.ACET end
                  return nil
               end,
               load_script = function() return nil end },
   }
   mods.RL = assert(loadstring((opts.rl_prefix or '') .. RL_SRC, '@stonehearth/ai/lib/raycast_lib.lua'))()
   local ace_rl = assert(loadstring((opts.ace_rl_prefix or '') .. ACE_RL_SRC, '@stonehearth_ace/monkey_patches/ace_raycast_lib.lua'))()
   local ace_ts = assert(loadstring((opts.ace_ts_prefix or '') .. ACE_TS_SRC, '@stonehearth_ace/monkey_patches/ace_terrain_service.lua'))()
   mods.TS = class()
   function mods.TS:get_entities_at_point() end   -- (a stock method; the class is otherwise not needed)
   for k, v in pairs(ace_rl) do if type(v) == 'function' then mods.RL[k] = v end end   -- radiant.mixin
   for k, v in pairs(ace_ts) do if type(v) == 'function' then mods.TS[k] = v end end
   stonehearth.terrain = mods.TS()
   W.RL, W.TS = mods.RL, mods.TS
   W.ace_blocked, W.ace_vis, W.filtered = mods.RL.is_sight_blocked, mods.TS.get_sky_visibility, mods.RL.shoot_ray_filtered
   mods.ACER, mods.ACET = ace_rl, ace_ts
   -- The other mod's install first: its fixes in the slots (stand-ins: our own pass-throughs named like its files)
   W.slot_calls = { blocked = 0, vis = 0 }
   local function stand_in(file, prev, counter)
      return assert(loadstring('local prev, c, k = ...; return function(...) c[k] = c[k] + 1; return prev(...) end', '@' .. file))(prev, W.slot_calls, counter)
   end
   if opts.slot_blocked then mods.RL.is_sight_blocked = stand_in(opts.slot_blocked, mods.RL.is_sight_blocked, 'blocked') end
   if opts.slot_vis then mods.TS.get_sky_visibility = stand_in(opts.slot_vis, mods.TS.get_sky_visibility, 'vis') end
   W.slot_blocked_fn, W.slot_vis_fn = mods.RL.is_sight_blocked, mods.TS.get_sky_visibility
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace_server.lua'))()
   W.status = stonehearth_expanded_ace._fixes.field_sky_rays()
   W.SKY = stonehearth_expanded_ace._field_sky_rays
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end

-- reference: ACE's functions only (ACE's get_sky_visibility calls raycast_lib.is_sight_blocked: ACE's there)
local function ref_call(fn)
   local cur = W.RL.is_sight_blocked
   W.RL.is_sight_blocked = W.ace_blocked
   local ok, a = pcall(fn)
   W.RL.is_sight_blocked = cur
   return ok, a
end
local function run(fn)
   W.trace = {}
   local c0 = {}
   for k, v in pairs(W.cost) do c0[k] = v end
   local ok, res = fn()
   local t = W.trace
   W.trace = {}
   local d = {}
   for k, v in pairs(W.cost) do d[k] = v - c0[k] end
   return ok, res, t, d
end
local function same_trace(a, b)
   if #a ~= #b then return false, 'length ' .. #a .. ' vs ' .. #b end
   for i = 1, #a do if a[i] ~= b[i] then return false, 'at ' .. i .. ': ' .. a[i] .. ' vs ' .. b[i] end end
   return true
end

local IGNORE = {
   none = nil,
   crop = function(entity) W.trace[#W.trace + 1] = 'I ' .. entity.id; return entity.kind == 'crop' end,   -- the farm's
   random = function(entity) W.trace[#W.trace + 1] = 'I ' .. entity.id; return entity.ignore end,
   all = function(entity) W.trace[#W.trace + 1] = 'I ' .. entity.id; return true end,
}
local IGNORE_NAMES = { 'none', 'crop', 'random', 'all' }
local TOTAL = { ref = { callbacks = 0, shoot_ray = 0, is_blocked = 0, walk_line = 0 }, fast = { callbacks = 0, shoot_ray = 0, is_blocked = 0, walk_line = 0 } }

local function compare(label, ref_fn, fast_fn, count)
   local ok1, r1, t1, d1 = run(function() return ref_call(ref_fn) end)
   local ok2, r2, t2, d2 = run(function() return pcall(fast_fn) end)
   expect(ok1 == ok2, label .. ': raised ' .. tostring(ok1) .. ' / ' .. tostring(ok2) .. ' (' .. tostring(r1) .. ' / ' .. tostring(r2) .. ')')
   if ok1 and ok2 then
      expect(num(r1) == num(r2) and type(r1) == type(r2), label .. ': ACE ' .. num(r1) .. ', patched ' .. num(r2))
   elseif not ok1 and not ok2 then
      expect(tostring(r1):match('[^:]*$') == tostring(r2):match('[^:]*$'), label .. ': the same error (' .. tostring(r1) .. ' / ' .. tostring(r2) .. ')')
   end
   local same, why = same_trace(t1, t2)
   expect(same, label .. ': entity / ignore-function calls differ: ' .. tostring(why))
   if count then
      for k in pairs(TOTAL.ref) do TOTAL.ref[k] = TOTAL.ref[k] + d1[k]; TOTAL.fast[k] = TOTAL.fast[k] + d2[k] end
   end
   return r1
end

-- A ----------------------------------------------------------------------------------------------------------------------
new_env()
expect(W.status == nil, 'A: applied by default: ' .. tostring(W.status))
expect(has('field_sky_rays: on (') and not has('does not see'), 'A: the on line, the instance sees the class function')
expect(stonehearth.terrain.get_sky_visibility == W.SKY.sky_visibility and W.RL.is_sight_blocked == W.SKY.sight_blocked, 'A: both functions replaced')
print('A ok')

-- B ----------------------------------------------------------------------------------------------------------------------
local seen_vis = {}
for seed = 1, SEEDS do
   new_env()
   local r = build_world(seed)
   local S = W.SKY
   local function rpoint(frac)
      local x, y, z = r.int(-W.size, W.size), r.int(-1, 12), r.int(-W.size, W.size)
      if frac then return Point3(x + r.real() * 2 - 1, y + r.real() * 2 - 1, z + r.real() * 2 - 1) end
      return Point3(x, y, z)
   end
   -- the farm's calls: a field's centre line, location + (x, 2, z)
   for f = 1, 6 do
      local base = Point3(r.int(-W.size, W.size - 8), r.int(-1, 3), r.int(-W.size, W.size - 8))
      local sx = r.int(1, 8)
      for z = 0, r.int(1, 10) - 1 do
         local loc = base + Point3(math.floor(sx / 2), 2, z)
         local v = compare(string.format('B seed %d field %d z %d', seed, f, z),
               function() return W.ace_vis(stonehearth.terrain, loc, nil, IGNORE.crop) end,
               function() return stonehearth.terrain:get_sky_visibility(loc, nil, IGNORE.crop) end, true)
         seen_vis[num(v)] = true
      end
   end
   -- other distances (more ray sets than are kept), other ignore functions
   for i = 1, 30 do
      local loc = rpoint(i % 3 == 0)
      local d = ({ nil, 100, 20, 37.5, 0, -15, 3, 250 })[r.int(1, 8)]
      if i > 20 then d = r.int(1, 60) + 0.25 end
      local ig = IGNORE[IGNORE_NAMES[r.int(1, 4)]]
      compare(string.format('B seed %d vis %d (d %s)', seed, i, tostring(d)),
            function() return W.ace_vis(stonehearth.terrain, loc, d, ig) end,
            function() return stonehearth.terrain:get_sky_visibility(loc, d, ig) end)
   end
   -- is_sight_blocked on any two points
   for i = 1, 120 do
      local a = rpoint(i % 2 == 0)
      local b = (i % 17 == 0) and a or (i % 5 == 0 and (a + Point3(r.int(-3, 3), r.int(-3, 3), r.int(-3, 3)))) or rpoint(i % 3 ~= 0)
      if i % 11 == 0 then   -- start on a blocked block
         for k2 in pairs(W.blocked) do local x, y, z = k2:match('(-?%d+),(-?%d+),(-?%d+)'); if r.int(1, 50) == 1 then a = Point3(tonumber(x), tonumber(y), tonumber(z)); break end end
      end
      local ig = IGNORE[IGNORE_NAMES[r.int(1, 4)]]
      compare(string.format('B seed %d ray %d %s -> %s', seed, i, tostring(a), tostring(b)),
            function() return W.ace_blocked(a, b, ig) end,
            function() return W.RL.is_sight_blocked(a, b, ig) end)
   end
   expect(S.open + S.stopped + S.walked + S.ace == S.calls, string.format('B seed %d: counters add up (%d+%d+%d+%d vs %d)', seed, S.open, S.stopped, S.walked, S.ace, S.calls))
   expect(S.ace == 0 and S.sets <= 16, 'B seed ' .. seed .. ': no ACE fallback, at most 16 ray sets kept (' .. S.ace .. ', ' .. S.sets .. ')')
   W.COV = W.COV or {}
   TOTAL.open = (TOTAL.open or 0) + S.open
   TOTAL.stopped = (TOTAL.stopped or 0) + S.stopped
   TOTAL.walked = (TOTAL.walked or 0) + S.walked
end
local nvis = 0
for _ in pairs(seen_vis) do nvis = nvis + 1 end
expect(TOTAL.open > 100 and TOTAL.stopped > 100 and TOTAL.walked > 50, string.format('B: coverage: %d open, %d stopped, %d walked on', TOTAL.open, TOTAL.stopped, TOTAL.walked))
expect(nvis >= 5, 'B: field visibilities of at least 5 different values (' .. nvis .. ')')
print(string.format('B ok: %d open, %d stopped, %d walked on; field workload: ACE %d engine->Lua callbacks + %d walk_line, patched %d callbacks + %d walk_line + %d shoot_ray (%d is_blocked calls vs %d)',
      TOTAL.open, TOTAL.stopped, TOTAL.walked, TOTAL.ref.callbacks, TOTAL.ref.walk_line, TOTAL.fast.callbacks, TOTAL.fast.walk_line,
      TOTAL.fast.shoot_ray, TOTAL.fast.is_blocked, TOTAL.ref.is_blocked))

-- C: other angle counts ------------------------------------------------------------------------------------------------
for _, n in ipairs({ 3, 1, 7.5, 2, 'x' }) do
   new_env()
   build_world(5)
   W.C.terrain.NUM_SUNLIGHT_CHECK_ANGLES = n
   for i = 1, 10 do
      local loc = Point3(i - 5, 3, 2 * i - 10)
      compare('C angles ' .. tostring(n) .. ' ' .. i,
            function() return W.ace_vis(stonehearth.terrain, loc, nil, IGNORE.crop) end,
            function() return stonehearth.terrain:get_sky_visibility(loc, nil, IGNORE.crop) end)
   end
end
print('C ok')

-- D: verify mode ----------------------------------------------------------------------------------------------------------
new_env({ ['mods.stonehearth.stonehearth_expanded_field_sky_rays'] = 2 })
expect(W.status == nil and has('VERIFY'), 'D: verify mode on')
build_world(9)
for i = 1, 40 do
   local loc = Point3(i % 13 - 6, 3, (i * 7) % 19 - 9)
   local ok1, want = ref_call(function() return W.ace_vis(stonehearth.terrain, loc, nil, IGNORE.random) end)
   local got = stonehearth.terrain:get_sky_visibility(loc, nil, IGNORE.random)
   expect(ok1 and num(want) == num(got), 'D: ACE\'s answer ' .. i)
end
expect(W.SKY.verified > 100 and W.SKY.mismatches == 0 and W.SKY.vis_verified == 40 and W.SKY.vis_mismatches == 0,
      string.format('D: %d rays compared, %d mismatches, %d checks, %d mismatches', W.SKY.verified, W.SKY.mismatches, W.SKY.vis_verified, W.SKY.vis_mismatches))
print('D ok')

-- E: stand-downs ----------------------------------------------------------------------------------------------------------
for _, case in ipairs({
      { cfg = { ['mods.stonehearth.stonehearth_expanded_field_sky_rays'] = 0 }, want = 'off (' },
      { cfg = { ['mods.stonehearth.stonehearth_expanded_field_sky_rays'] = 'off' }, want = 'off (' },
      { opts = { ace_rl_prefix = '\n' }, want = 'are not ACE' },
      { opts = { ace_ts_prefix = '\n' }, want = 'are not ACE' },
      { opts = { rl_prefix = '\n' }, want = 'are not ACE' } }) do
   new_env(case.cfg, case.opts)
   expect(type(W.status) == 'string' and W.status:find(case.want, 1, true) ~= nil, 'E: not applied: ' .. tostring(W.status))
   expect(W.RL.is_sight_blocked == W.ace_blocked and W.TS.get_sky_visibility == W.ace_vis, 'E: untouched (' .. case.want .. ')')
end
new_env(nil, { other_mod = true })
expect(W.status == nil and W.RL.is_sight_blocked ~= W.ace_blocked, 'E: the other mod installed, its fixes not in the slots: ours applies (' .. tostring(W.status) .. '; other_best_of_test)')
new_env()
build_world(3)
W.RL.shoot_ray_filtered = function(a, b, fn) return W.filtered(a, b, fn) end   -- someone replaces the walker later
for i = 1, 10 do
   local loc = Point3(i - 5, 3, 4 - i)
   compare('E replaced walker ' .. i,
         function() W.RL.shoot_ray_filtered = W.filtered; local v = W.ace_vis(stonehearth.terrain, loc, nil, IGNORE.crop); return v end,
         function() W.RL.shoot_ray_filtered = function(a, b, fn) return W.filtered(a, b, fn) end
                    return stonehearth.terrain:get_sky_visibility(loc, nil, IGNORE.crop) end)
end
expect(W.SKY.ace == 50 and W.SKY.open == 0, 'E: replaced walker: ACE\'s is_sight_blocked ran (' .. W.SKY.ace .. ')')
print('E ok')

-- F: D.0 (2026-12-12): the other mod installs first; ours goes over its fixes (the same speed-up) -----------------------------
local V156, V1482 = 'aoc/patches/v156_ray.lua', 'aoc/patches/v1482_skyrays.lua'
new_env(nil, { other_mod = true, slot_blocked = V156, slot_vis = V1482 })
expect(W.status == nil and W.RL.is_sight_blocked == W.SKY.sight_blocked and stonehearth.terrain.get_sky_visibility == W.SKY.sky_visibility,
       'F: both the other mod stand-ins in the slots: ours goes over them (' .. tostring(W.status) .. ')')
expect(has('; with another mod\'s fix present: ours goes over its ray fix (v156_ray.lua) and sky-rays fix (v1482_skyrays.lua), the same speed-up'),
       'F: the other mod\'s part of the on line')
build_world(5)
for i = 1, 30 do
   local loc = Point3(i % 11 - 5, 3, (i * 5) % 17 - 8)
   compare('F ' .. i, function() return W.ace_vis(stonehearth.terrain, loc, nil, IGNORE.crop) end,
           function() return stonehearth.terrain:get_sky_visibility(loc, nil, IGNORE.crop) end)
end
expect(W.slot_calls.vis == 0 and W.slot_calls.blocked == W.SKY.ace, string.format('F: the other mod\'s functions only in the fallbacks (the twin %d calls, the twin %d = ours\' ACE fallbacks %d)',
       W.slot_calls.vis, W.slot_calls.blocked, W.SKY.ace))
local okn = pcall(stonehearth.terrain.get_sky_visibility, stonehearth.terrain, Point3(0, 3, 0), 'far', IGNORE.none)
expect(W.slot_calls.vis == 1, 'F: a non-number distance: the function under ours (the twin) answers (' .. W.slot_calls.vis .. ', ' .. tostring(okn) .. ')')
new_env(nil, { other_mod = true, slot_blocked = V156 })
expect(W.status == nil and has('ours goes over its ray fix (v156_ray.lua), the same') and not has('sky-rays fix ('), 'F: the twin alone: ours goes over it')
new_env(nil, { other_mod = true, slot_vis = V1482 })
expect(W.status == nil and has('ours goes over its sky-rays fix (v1482_skyrays.lua), the same') and not has('ray fix (v156_ray.lua)'), 'F: the twin alone: ours goes over it')
new_env({ ['mods.stonehearth.stonehearth_expanded_field_sky_rays'] = 2 }, { other_mod = true, slot_blocked = V156, slot_vis = V1482 })
expect(W.status == nil and has('verify compares with that mod\'s answers'), 'F: verify mode says it compares with the other mod\'s answers')
for _, case in ipairs({ { opts = { other_mod = true, slot_blocked = V156, ace_rl_prefix = '\n' }, what = 'changed ACE raycast file under the twin' },
                        { opts = { other_mod = true, slot_vis = V1482, ace_ts_prefix = '\n' }, what = 'changed ACE terrain file under the twin' },
                        { opts = { other_mod = true, slot_blocked = 'other_mod/ray.lua' }, what = 'another mod in the ray slot' },
                        { opts = { other_mod = true, slot_vis = 'other_mod/sky.lua' }, what = 'another mod in the sky slot' } }) do
   new_env(nil, case.opts)
   expect(type(W.status) == 'string' and W.status:find('are not ACE', 1, true) ~= nil and W.RL.is_sight_blocked == W.slot_blocked_fn,
          'F: ' .. case.what .. ': stands down (' .. tostring(W.status) .. ')')
end
print('F ok')

if fails > 0 then
   print(string.format('FAILED (%d failures, %d checks passed)', fails, passes))
   os.exit(1)
end
print(string.format('PASS (0 failures, %d checks)', passes))

-- Offline test for stonehearth_expanded_buildfix chunk_batch (on by default since 2026-11-22; #11 in docs\building_templates.md).
-- Runs the REAL stock 1.1.0.949 files (plan/chunk.lua, plan/nodes/new_chunk_node.lua, scaffolding/scaffolding.lua,
-- scaffolding/scaffolding_set.lua, scaffolding/scaffolding_region.lua) on stand-in csg types (voxel sets, clamped to a
-- world box) and stand-in entities / events, once stock and once with stonehearth_expanded_buildfix_server.lua's chunk_batch applied,
-- on the same generated cases.
-- Cases: houses on uneven ground, 1-2 storeys, every wall split into pieces (window gaps: a low piece under the window
-- and a high one over it), each piece with a scaffolding slab in front projected down to the ground (as plan_job.lua
-- _compute_single_scaffolding_region: up to the piece top - 2), so the cubes of one house face share a scaffolding
-- structure and split where the ground steps. Some slabs are 2-3 deep (volume-shaped scaffolding chunks). 2-3 stages;
-- between stages some blocks are built (walls and scaffolding) and some pieces finish (their chunk_done runs stock's
-- clean-up), the same in both runs. The batched runs set builder_cap (on by default since 2026-11-22, it changes the
-- chunks' worker cap) off, so they compare chunk_batch alone against stock.
--  A. switched off (chunk_batch = false): nothing replaced, says why; on by default: applied; on: applied (every span
--     guard matches the stock files)
--  B. after every NewChunkNode:start, and again after all async events are delivered: the state of every entity
--     (each chunk's destination / reserved / adjacent / remaining / allowed mask / material counts / worker cap / flags,
--     each scaffolding region, each scaffolding's incomplete and scaffolding chunk lists and regions, each structure's
--     clip mask and desired shape) is equal between stock and batched, and the same (entity, event) pairs fired
--  C. the batched run makes fewer chunk updates inside NewChunkNode:start (counts reported)
--  D. mutations must fail B: (1) no update when the stage is spawned, (2) volume-shaped chunks noted too (updated at
--     the end), (3) noted chunks updated at the end even when they turned volume-shaped
--  E. a moved span (one line added above NewChunkNode:start): not applied
--  F. a window layout under all 6 spawn orders (used by D: where WHEN a volume-shaped chunk is updated matters)
--  G. one stage the size of the 100 save's 92 + 90 one: equal, and the update count
--  H. an error inside NewChunkNode:start: the same error, its traceback logged, the state still equal, the batch ended
--  I. stacked with band_catch_up (it replaces Chunk:_update_allowed_mask, which chunk_batch checks), both on, in the
--     mod's order (band_catch_up first) and the other (ORDER swapped in the source): both log "applied" in that order;
--     the slot holds band_catch_up's function, recorded on the class over stock's; band_catch_up still catches up (a
--     tall-piece case where 7 rows are built at once: stock's band waits one band up, band_catch_up's starts at the
--     lowest block left; the band_catch_up-alone run differs from stock's there); chunk_batch still batches exactly
--     (every snapshot equal to the band_catch_up-alone run, on that case and 20 random ones, with fewer chunk updates in
--     start). A foreign _update_allowed_mask over stock's or over band_catch_up's, a record not ours, a record of a
--     foreign stock function: chunk_batch stands down. Five mutations of the mod's stacking code must be caught.
-- Usage: luarun.exe <lua dll> chunk_batch_test.lua <stock building2 dir> <stonehearth_expanded_buildfix_server.lua> [cases]
local DIR, MOD_PATH = arg[1], arg[2]
local CASES = tonumber(arg[3] or '40')
local function read(p) local f = assert(io.open(p, 'rb'), p); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SRC = {
   chunk = read(DIR .. '/plan/chunk.lua'),
   ncn = read(DIR .. '/plan/nodes/new_chunk_node.lua'),
   sc = read(DIR .. '/scaffolding/scaffolding.lua'),
   ss = read(DIR .. '/scaffolding/scaffolding_set.lua'),
   sr = read(DIR .. '/scaffolding/scaffolding_region.lua'),
}
local MOD_SRC = read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- game sandbox

local failures = 0
local function check(ok, msg) if not ok then failures = failures + 1; print('FAIL ' .. msg) end; return ok end

-- csg stand-ins ----------------------------------------------------------------------------------------------------------
local LO, HI, YLO, YHI = -24, 72, -8, 24                 -- world box: every coordinate is clamped into it
local function clamp(v, a, b) if v < a then return a elseif v > b then return b end return v end

local P3mt = {}
P3mt.__index = P3mt
local function P3(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, P3mt) end
P3mt.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3mt.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3mt.__unm = function(a) return P3(-a.x, -a.y, -a.z) end
P3mt.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3mt.__tostring = function(a) return a.x .. ',' .. a.y .. ',' .. a.z end
function P3mt:distance_to_squared(b) local dx, dy, dz = self.x - b.x, self.y - b.y, self.z - b.z; return dx * dx + dy * dy + dz * dz end
local function P2(x, y) return { x = x, y = y } end

local C3mt = {}
C3mt.__index = C3mt
local function C3(a, b, tag)
   if a == nil then return setmetatable({ min = P3(), max = P3(), tag = 0 }, C3mt) end
   if getmetatable(a) == C3mt then
      return setmetatable({ min = P3(a.min.x, a.min.y, a.min.z), max = P3(a.max.x, a.max.y, a.max.z), tag = a.tag }, C3mt)
   end
   return setmetatable({ min = P3(a.x, a.y, a.z), max = P3(b.x, b.y, b.z), tag = tag or 0 }, C3mt)
end
function C3mt:get_size() return P3(self.max.x - self.min.x, self.max.y - self.min.y, self.max.z - self.min.z) end
function C3mt:get_area()
   local s = self:get_size()
   if s.x <= 0 or s.y <= 0 or s.z <= 0 then return 0 end
   return s.x * s.y * s.z
end
function C3mt:translated(d) local c = C3(self); c.min = c.min + d; c.max = c.max + d; return c end
function C3mt:contains(p)
   return p.x >= self.min.x and p.x < self.max.x and p.y >= self.min.y and p.y < self.max.y and p.z >= self.min.z and p.z < self.max.z
end
local function huge(c)
   return c.min.x < LO or c.max.x > HI + 1 or c.min.y < YLO or c.max.y > YHI + 1 or c.min.z < LO or c.max.z > HI + 1
end
C3mt.__tostring = function(c) return '[' .. tostring(c.min) .. '..' .. tostring(c.max) .. ']' end

local Rmt = {}
Rmt.__index = Rmt
local function key(x, y, z) return x .. ',' .. y .. ',' .. z end
local function newR() return setmetatable({ v = {}, n = 0 }, Rmt) end
local function R3(c)
   local r = newR()
   if c ~= nil then
      if huge(c) then r.lazy = C3(c)                    -- a clipper reaching to +-INFINITY: membership only
      else r:add_cube(c) end
   end
   return r
end
function Rmt:_mut() assert(not self.frozen, 'Region3.zero modified'); assert(not self.lazy, 'lazy region modified') end
function Rmt:_set(x, y, z, tag)
   local k = key(x, y, z)
   if self.v[k] == nil then self.n = self.n + 1 end
   self.v[k] = { x, y, z, tag or 0 }
end
function Rmt:_has(x, y, z)
   if self.lazy then return self.lazy:contains(P3(x, y, z)) end
   return self.v[key(x, y, z)] ~= nil
end
function Rmt:contains(p) return self:_has(p.x, p.y, p.z) end
function Rmt:add_cube(c)
   self:_mut()
   for x = clamp(c.min.x, LO, HI + 1), clamp(c.max.x, LO, HI + 1) - 1 do
      for y = clamp(c.min.y, YLO, YHI + 1), clamp(c.max.y, YLO, YHI + 1) - 1 do
         for z = clamp(c.min.z, LO, HI + 1), clamp(c.max.z, LO, HI + 1) - 1 do
            self:_set(x, y, z, c.tag)
         end
      end
   end
   return self
end
function Rmt:add_region(r)
   self:_mut(); assert(not r.lazy)
   for _, p in pairs(r.v) do self:_set(p[1], p[2], p[3], p[4]) end
   return self
end
function Rmt:subtract_region(r)
   self:_mut()
   for k, p in pairs(self.v) do if r:_has(p[1], p[2], p[3]) then self.v[k] = nil; self.n = self.n - 1 end end
   return self
end
function Rmt:subtract_cube(c) return self:subtract_region(R3(c)) end
function Rmt:duplicate()
   local r = newR()
   if self.lazy then r.lazy = C3(self.lazy); return r end
   for k, p in pairs(self.v) do r.v[k] = { p[1], p[2], p[3], p[4] } end
   r.n = self.n
   return r
end
Rmt.__sub = function(a, b) return a:duplicate():subtract_region(b) end
Rmt.__add = function(a, b) return a:duplicate():add_region(b) end
function Rmt:translated(d)
   local r = newR()
   if self.lazy then r.lazy = self.lazy:translated(d); return r end
   for _, p in pairs(self.v) do r:_set(p[1] + d.x, p[2] + d.y, p[3] + d.z, p[4]) end
   return r
end
function Rmt:intersect_region(o)
   local r = newR()
   for _, p in pairs(self.v) do if o:_has(p[1], p[2], p[3]) then r:_set(p[1], p[2], p[3], p[4]) end end
   return r
end
function Rmt:intersect_cube(c) return self:intersect_region(R3(c)) end
function Rmt:intersects_region(o)
   for _, p in pairs(self.v) do if o:_has(p[1], p[2], p[3]) then return true end end
   return false
end
function Rmt:get_area() assert(not self.lazy); return self.n end
function Rmt:empty() return self.n == 0 end
function Rmt:get_bounds()
   if self.n == 0 then return C3() end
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
function Rmt:optimize() end
function Rmt:optimize_by_merge() end
function Rmt:force_optimize() end
function Rmt:sort() end
function Rmt:clear() self:_mut(); self.v = {}; self.n = 0 end
function Rmt:copy_region(r) self:_mut(); self.v = {}; self.n = 0; return self:add_region(r) end
function Rmt:get_tag(p) local e = self.v[key(p.x, p.y, p.z)]; return e and e[4] or 0 end
function Rmt:set_tag(t) self:_mut(); for _, p in pairs(self.v) do p[4] = t end end
function Rmt:peel(d)                                     -- the layer facing -d (peel(0,1,0) = the bottom)
   local r = newR()
   for _, p in pairs(self.v) do
      if not self:_has(p[1] - d.x, p[2] - d.y, p[3] - d.z) then r:_set(p[1], p[2], p[3], p[4]) end
   end
   return r
end
function Rmt:project_onto_xz_plane()
   local r = newR()
   for _, p in pairs(self.v) do r:_set(p[1], 0, p[3], p[4]) end
   return r
end
function Rmt:lift(y0, y1)
   local r = newR()
   for _, p in pairs(self.v) do for y = y0, y1 - 1 do r:_set(p[1], y, p[3], p[4]) end end
   return r
end
function Rmt:extruded(axis, a, b)
   local r = newR()
   for _, p in pairs(self.v) do
      for o = -a, b do
         if axis == 'x' then r:_set(p[1] + o, p[2], p[3], p[4])
         elseif axis == 'y' then r:_set(p[1], p[2] + o, p[3], p[4])
         else r:_set(p[1], p[2], p[3] + o, p[4]) end
      end
   end
   return r
end
local CENTER = 4
function Rmt:get_adjacent(flags)
   local r = newR()
   local D = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 0, 1, 0 }, { 0, -1, 0 } }
   for _, p in pairs(self.v) do
      for _, d in ipairs(D) do
         local x, y, z = p[1] + d[1], p[2] + d[2], p[3] + d[3]
         if not self:_has(x, y, z) then r:_set(x, y, z, 0) end
      end
      if flags % (2 * CENTER) >= CENTER then r:_set(p[1], p[2], p[3], 0) end
   end
   return r
end
function Rmt:_sorted()
   local l = {}
   for _, p in pairs(self.v) do l[#l + 1] = p end
   table.sort(l, function(a, b)
      if a[2] ~= b[2] then return a[2] < b[2] end
      if a[3] ~= b[3] then return a[3] < b[3] end
      return a[1] < b[1]
   end)
   return l
end
function Rmt:get_closest_point(q)
   local best, bd
   for _, p in ipairs(self:_sorted()) do
      local d = (p[1] - q.x) ^ 2 + (p[2] - q.y) ^ 2 + (p[3] - q.z) ^ 2
      if not bd or d < bd then best, bd = P3(p[1], p[2], p[3]), d end
   end
   return best or P3(q.x, q.y, q.z)
end
function Rmt:each_cube()                                 -- per layer: x runs of one tag, merged along z into rectangles
   local cubes, used = {}, {}
   for _, p in ipairs(self:_sorted()) do
      local x, y, z, t = p[1], p[2], p[3], p[4]
      if not used[key(x, y, z)] then
         local x1 = x
         while self.v[key(x1 + 1, y, z)] and not used[key(x1 + 1, y, z)] and self.v[key(x1 + 1, y, z)][4] == t do x1 = x1 + 1 end
         local z1 = z
         while true do
            local ok = true
            for xx = x, x1 do
               local e = self.v[key(xx, y, z1 + 1)]
               if not e or used[key(xx, y, z1 + 1)] or e[4] ~= t then ok = false; break end
            end
            if not ok then break end
            z1 = z1 + 1
         end
         for xx = x, x1 do for zz = z, z1 do used[key(xx, y, zz)] = true end end
         cubes[#cubes + 1] = C3(P3(x, y, z), P3(x1 + 1, y + 1, z1 + 1), t)
      end
   end
   local i = 0
   return function() i = i + 1; return cubes[i] end
end
function Rmt:str()
   if self.lazy then return 'lazy' .. tostring(self.lazy) end
   local l = {}
   for _, p in ipairs(self:_sorted()) do l[#l + 1] = p[1] .. ',' .. p[2] .. ',' .. p[3] .. '#' .. p[4] end
   return '{' .. table.concat(l, ' ') .. '}'
end
local Region3 = setmetatable({}, { __call = function(_, c) return R3(c) end })
Region3.zero = newR()
Region3.zero.frozen = true

local function new_map()                                 -- _radiant.sim.alloc_point2_map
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

-- world: entities, events, traces ----------------------------------------------------------------------------------------
local W                                                   -- the current run's world
local function new_trace() local t = {}; function t:on_changed(fn) self.fn = fn; return self end; function t:destroy() end; return t end
local function new_box() local b = { r = newR() }; function b:get() return self.r end; function b:modify(fn) fn(self.r) end; return b end

local Destination = {}
Destination.__index = Destination
function Destination:get_region() return self.region end
function Destination:set_region(b) self.region = b; return self end
function Destination:get_reserved() return self.reserved end
function Destination:set_reserved(b) self.reserved = b; return self end
function Destination:get_adjacent() return self.adjacent end
function Destination:set_adjacent(b) self.adjacent = b; return self end
function Destination:trace_region() return new_trace() end
function Destination:trace_reserved() return new_trace() end
local RCS = {}
RCS.__index = RCS
function RCS:get_region() return self.box end
function RCS:set_region(b) self.box = b; return self end
function RCS:trace_region() return new_trace() end
function RCS:get_region_collision_type() return self.type end

local SOLID, PLATFORM = 1, 2
local Ent = {}
Ent.__index = Ent
function Ent:get_id() return self.id end
function Ent:get_uri() return self.uri end
function Ent:is_valid() return self.valid end
function Ent:get_component(n) return self.comps[n] end
Ent.get = Ent.get_component

local CLASSES                                             -- per run: component name -> Lua class
local function add_lua_component(e, name, cls)
   local o = setmetatable({ _entity = e, _sv = {} }, cls)
   e.comps[name] = o
   e.order[#e.order + 1] = name
   if o.initialize then o:initialize() end
   if o.create then o:create() end
   if o.activate then o:activate(false) end
   return o
end
function Ent:add_component(n)
   if self.comps[n] then return self.comps[n] end
   return add_lua_component(self, n, assert(CLASSES[n], 'no class for ' .. n))
end
local function new_entity(uri, rcs_type)
   W.next_id = W.next_id + 1
   local e = setmetatable({ id = W.next_id, uri = uri, valid = true, comps = {}, order = {} }, Ent)
   W.ents[e.id] = e
   e.comps.destination = setmetatable({}, Destination)
   e.comps.destination:set_region(new_box())
   e.comps.region_collision_shape = setmetatable({ box = new_box(), type = rcs_type }, RCS)
   return e
end

local listeners = setmetatable({}, { __mode = 'k' })
local function obj_label(o)
   if type(o) == 'table' and o.get_id then return 'e' .. o:get_id() end
   return W.labels[o] or '?'
end
local events = {}
function events.listen(obj, ev, self_, fn)
   local l = { self_ = self_, fn = fn, alive = true }
   function l:destroy() self.alive = false end
   W.listeners[obj] = W.listeners[obj] or {}
   W.listeners[obj][ev] = W.listeners[obj][ev] or {}
   table.insert(W.listeners[obj][ev], l)
   return l
end
function events.listen_once(obj, ev, self_, fn)
   local l = events.listen(obj, ev, self_, fn)
   l.once = true
   return l
end
function events.trigger_async(obj, ev, ...)
   W.queue[#W.queue + 1] = { obj = obj, ev = ev, args = { ... }, n = select('#', ...) }
   local k = obj_label(obj) .. '|' .. ev
   W.fired[k] = (W.fired[k] or 0) + 1
end
local function deliver_all()
   local guard = 0
   while W.qhead <= #W.queue do
      guard = guard + 1
      assert(guard < 200000, 'event storm')
      local m = W.queue[W.qhead]
      W.qhead = W.qhead + 1
      local ls = W.listeners[m.obj] and W.listeners[m.obj][m.ev]
      if ls then
         local copy = {}
         for i, l in ipairs(ls) do copy[i] = l end
         for _, l in ipairs(copy) do
            if l.alive then
               if l.once then l.alive = false end
               l.fn(l.self_, unpack(m.args, 1, m.n))
            end
         end
      end
   end
end

local function loc_of(e) local l = e.loc or P3(); return P3(l.x, l.y, l.z) end
local entities = {}
function entities.get_world_grid_location(e) return loc_of(e) end
function entities.get_player_id() return 'player_1' end
function entities.get_entity(id) return W.ents[id] end
function entities.get_world_bounds(e) return e.comps.region_collision_shape.box:get():get_bounds():translated(loc_of(e)) end
function entities.create_entity(uri)
   if uri == 'stonehearth:build2:entities:chunk' then
      local e = new_entity(uri, 0)
      add_lua_component(e, 'stonehearth:build2:chunk', CLASSES['stonehearth:build2:chunk'])
      return e
   elseif uri == 'stonehearth:build2:entities:scaffolding' then
      local e = new_entity(uri, PLATFORM)
      add_lua_component(e, 'stonehearth:build2:structure', CLASSES['stonehearth:build2:structure'])
      return e
   end
   error('unknown uri ' .. tostring(uri))
end
function entities.destroy_entity(e)
   if not e.valid then return end
   e.valid = false
   for i = #e.order, 1, -1 do
      local c = e.comps[e.order[i]]
      if c.destroy then c:destroy() end
   end
   W.placed[e.id] = nil
end
local terrain = {}
function terrain.place_entity_at_exact_location(e, p) e.loc = P3(p.x, p.y, p.z); W.placed[e.id] = e end
function terrain.get_entities_in_cube(cube, filter)
   local ids = {}
   for id in pairs(W.placed) do ids[#ids + 1] = id end
   table.sort(ids)
   local res = {}
   for _, id in ipairs(ids) do
      local e = W.placed[id]
      if e.valid then
         local b = entities.get_world_bounds(e)
         local hit = b:get_area() > 0 and b.min.x < cube.max.x and cube.min.x < b.max.x and b.min.y < cube.max.y
               and cube.min.y < b.max.y and b.min.z < cube.max.z and cube.min.z < b.max.z
         if hit and (not filter or filter(e)) then res[id] = e end
      end
   end
   return res
end

-- the structure component (stand-in; stock structure.lua:415-428 for the clip functions)
local FakeStructure = {}
FakeStructure.__index = FakeStructure
function FakeStructure:initialize() self._sv._clip_mask = newR(); self._sv.desired = newR(); self._sv.from_base = false end
function FakeStructure:set_data(building, id, origin, region, opts) self._sv.building = building; self._sv.from_base = opts and opts.is_built_from_base or false end
function FakeStructure:update_clip_mask(m) self._sv._clip_mask = m end
function FakeStructure:get_clip_mask() return self._sv._clip_mask end
function FakeStructure:clip_chunk_destination(chunk_dst, chunk_offset)
   if self._sv._clip_mask:get_area() == 0 then return chunk_dst end
   return chunk_dst - self._sv._clip_mask:translated(chunk_offset)
end
function FakeStructure:add_desired_region(r) self._sv.desired:add_region(r) end
function FakeStructure:get_desired_shape_region() return self._sv.desired:duplicate() end
function FakeStructure:is_built_from_base() return self._sv.from_base end
function FakeStructure:get_owning_building() return self._sv.building end

local ChunkPermits = {}
ChunkPermits.__index = ChunkPermits
setmetatable(ChunkPermits, { __call = function(cls, e) return setmetatable({ max = nil }, cls) end })
function ChunkPermits:set_max_workers(n) self.max = n end
function ChunkPermits:destroy() end

local function make_class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end

local CONFIG
local function setup_globals()
   _G.class = make_class
   _G._radiant = {
      csg = { Point2 = P2, Point3 = P3, Cube3 = C3, Region3 = Region3, Region2 = {}, Color4 = function() return {} end,
              AdjacencyFlags = { ALL_EDGES = 1, CENTER = CENTER } },
      dm = { TraceCategories = { ASYNC_TRACE = 1, SYNC_TRACE = 2 } },
      sim = { alloc_region3 = new_box, alloc_point2_map = new_map },
      math = { get_default_rng = function() return { get_int = function(_, a) return a end } end },
      om = { RegionCollisionShape = { SOLID = SOLID, PLATFORM = PLATFORM, NONE = 0 } },
   }
   _G.radiant = {
      is_server = true,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      entities = entities, terrain = terrain, events = events,
      set_realtime_timer = function() return { destroy = function() end } end,
      size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end,
      empty = function(t) return next(t) == nil end,
      shallow_copy = function(t) local r = {}; for k, v in pairs(t) do r[k] = v end; return r end,
      class = function() return make_class() end,
      util = { get_global_config = function(k, d) local v = CONFIG[k]; if v == nil then return d end; return v end },
      mods = { require = function(name) return W.mods[name] end },
   }
   _G.stonehearth = {
      debug_shapes = { show_box = function() return nil end, destroy_box = function() end },
      constants = { construction = { NO_MATERIAL_TAG = 0 }, building = { build_height = { TIER_1 = 3, TIER_2 = 6, TIER_3 = 7 } } },
      population = { get_population = function() return { get_city_tier = function() return 1 end } end },
      build = { request_ladder_to = function() return { get_climb_to = function() return nil end, destroy = function() end } end },
      game_speed = { add_pause_request = function() end },
   }
end

-- load the stock classes (fresh per run: the fix replaces class functions) and, if asked, stonehearth_expanded_buildfix
local function load_world(opts)
   W = { next_id = 0, ents = {}, placed = {}, listeners = {}, queue = {}, qhead = 1, fired = {}, log = {}, labels = {},
         updates = 0, in_window = false, mods = {} }
   setup_globals()
   local build_util = { tag_to_material = function(t) return 'm' .. tostring(t) end }
   local loaded = {}
   local real_require = require
   _G.require = function(name)
      if name == 'components.building2.plan.chunk_permits' then return ChunkPermits end
      if name == 'lib.worker.worker_permit_manager' or name == 'lib.csg.csg_lib' then return {} end
      if name == 'lib.build_util' or name == 'stonehearth.lib.build_util' then return build_util end
      if name == 'constants' then return { construction = { MAX_DEFAULT_MULTI_BLOCK_DISTANCE = 4 } } end
      if name == 'stonehearth.components.building2.plan.chunk' then return loaded.chunk end
      return real_require(name)
   end
   local function load(k, name, src)
      loaded[k] = assert(loadstring(src or SRC[k], '@stonehearth/components/building2/' .. name))()
   end
   load('chunk', 'plan/chunk.lua')
   load('sc', 'scaffolding/scaffolding.lua')
   load('sr', 'scaffolding/scaffolding_region.lua')
   load('ss', 'scaffolding/scaffolding_set.lua')
   load('ncn', 'plan/nodes/new_chunk_node.lua', opts.ncn_src)
   _G.require = real_require
   CLASSES = {
      ['stonehearth:build2:chunk'] = loaded.chunk,
      ['stonehearth:build2:scaffolding'] = loaded.sc,
      ['stonehearth:build2:scaffolding_region'] = loaded.sr,
      ['stonehearth:build2:structure'] = FakeStructure,
   }
   W.mods['stonehearth.components.building2.plan.nodes.new_chunk_node'] = loaded.ncn
   W.mods['stonehearth.components.building2.scaffolding.scaffolding'] = loaded.sc
   W.mods['stonehearth.components.building2.scaffolding.scaffolding_set'] = loaded.ss
   W.mods['stonehearth.components.building2.scaffolding.scaffolding_region'] = loaded.sr
   W.mods['stonehearth.components.building2.plan.chunk'] = loaded.chunk
   W.stock_start = loaded.ncn.start
   W.stock_update = loaded.sc._update_clip_mask
   W.stock_mask = loaded.chunk._update_allowed_mask
   CONFIG = opts.config or {}
   if opts.mod_src then
      _G.stonehearth_expanded_buildfix = nil
      assert(loadstring(opts.mod_src, '@stonehearth_expanded_buildfix_server.lua'))()
      local ls = W.listeners[radiant] and W.listeners[radiant]['radiant:required_loaded']
      assert(ls and ls[1], 'stonehearth_expanded_buildfix did not listen for required_loaded')
      if opts.before_apply then opts.before_apply(loaded) end           -- (I: another mod's change before ours apply)
      ls[1].fn(ls[1].self_)
   end
   if opts.no_count then                                                -- (I: a fix applied later must see stock's spans)
      return loaded
   end
   -- count chunk updates made inside NewChunkNode:start (installed after the fix, so its span guards see stock)
   local stock_osu = loaded.chunk._on_structure_updated
   loaded.chunk._on_structure_updated = function(self, ...)
      if W.in_window then W.updates = W.updates + 1 end
      return stock_osu(self, ...)
   end
   return loaded
end
local function applied_line()
   for _, l in ipairs(W.log) do if l:find('chunk_batch: ', 1, true) and not l:find('patched code', 1, true) then return l end end
   return '(no chunk_batch line)'
end

-- generated cases ----------------------------------------------------------------------------------------------------------
local function make_rng(seed)
   local s = seed % 2147483647; if s <= 0 then s = s + 2147483646 end
   return function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
end

-- a case is a pure description (numbers only), replayed identically in both runs
local function gen_case(seed)
   local rnd = make_rng(seed * 7919 + 13)
   local c = { ground = {}, pieces = {}, stages = {}, progress = {} }
   for tx = 0, 12 do c.ground[tx] = {}; for tz = 0, 12 do c.ground[tx][tz] = (rnd(6) == 1) and 1 or 0 end end   -- mostly flat, some steps
   local function g(x, z) return c.ground[math.floor((x + 8) / 4) % 13][math.floor((z + 8) / 4) % 13] end
   local x0, z0 = 4, 4
   local wx, wz = 8 + rnd(14), 6 + rnd(9)
   local base = 0
   for x = x0 - 1, x0 + wx do for z = z0 - 1, z0 + wz do base = math.max(base, g(x, z)) end end
   local floors = (rnd(3) == 1) and 1 or 2
   local H = 3 + rnd(3)
   local faces = {                                        -- x / z range of the wall line, outward normal
      { n = P3(0, 0, -1), fixed = z0, along = 'x', a = x0, b = x0 + wx - 1 },
      { n = P3(0, 0, 1), fixed = z0 + wz - 1, along = 'x', a = x0, b = x0 + wx - 1 },
      { n = P3(-1, 0, 0), fixed = x0, along = 'z', a = z0 + 1, b = z0 + wz - 2 },
      { n = P3(1, 0, 0), fixed = x0 + wx - 1, along = 'z', a = z0 + 1, b = z0 + wz - 2 },
   }
   for f = 1, floors do
      local y0 = base + (f - 1) * H
      for fi, face in ipairs(faces) do
         c.structures = c.structures or {}
         local sid = #c.structures + 1
         local so = face.along == 'x' and P3(face.a, y0, face.fixed) or P3(face.fixed, y0, face.a)
         c.structures[sid] = { origin = so }
         local s = face.a
         while s <= face.b do
            local w = math.min(face.b - s + 1, rnd(3))
            local parts = {}
            if w <= 2 and H >= 4 and rnd(2) == 1 then   -- a window: a low and a high piece, a gap between
               local low = rnd(2)
               parts[1] = { y = y0, h = low }
               parts[2] = { y = y0 + low + 2, h = H - low - 2 }
            else
               parts[1] = { y = y0, h = H }
            end
            for _, part in ipairs(parts) do
               if part.h > 0 then
                  local p = { structure = sid, w = w, h = part.h, along = face.along, n = face.n, tags = {} }
                  p.origin = face.along == 'x' and P3(s, part.y, face.fixed) or P3(face.fixed, part.y, s)
                  for i = 1, w * part.h do p.tags[i] = 4 + rnd(2) end
                  -- scaffolding: the slab in front, up to the piece top - 2, projected to the ground
                  if part.h >= 2 and rnd(8) ~= 1 then
                     local top = part.y + part.h - 2
                     if top <= part.y then top = part.y + 1 end
                     local depth = (w >= 2 and rnd(5) == 1) and (1 + rnd(2)) or 1      -- sometimes 2-3 deep: volume-shaped
                     local cols = {}
                     for i = 0, w - 1 do
                        for d = 1, depth do
                           local x = face.along == 'x' and (s + i) or (face.fixed + face.n.x * d)
                           local z = face.along == 'x' and (face.fixed + face.n.z * d) or (s + i)
                           cols[#cols + 1] = { x = x, z = z, y0 = g(x, z), y1 = top }
                        end
                     end
                     p.scaffolding = cols
                  end
                  c.pieces[#c.pieces + 1] = p

               end
            end
            s = s + w
         end
      end
   end
   local perm = {}                                      -- chunk ids in random order (NewChunkNode walks pairs())
   for i = 1, #c.pieces do perm[i] = i end
   for i = #perm, 2, -1 do local j = rnd(i); perm[i], perm[j] = perm[j], perm[i] end
   for i, p in ipairs(c.pieces) do p.id = 1000 + perm[i] * 7 end
   -- stages: a random split of the pieces into 2-3 consecutive groups (first floor mostly first)
   local nst = 1 + rnd(2)
   local order = {}
   for i = 1, #c.pieces do order[i] = i end
   for i = #order, 2, -1 do local j = rnd(i); if c.pieces[order[i]].origin.y == c.pieces[order[j]].origin.y or rnd(4) == 1 then order[i], order[j] = order[j], order[i] end end
   table.sort(order, function(a, b)
      local ya, yb = c.pieces[a].origin.y, c.pieces[b].origin.y
      if ya ~= yb then return ya < yb end
      return a < b
   end)
   local per = math.ceil(#order / nst)
   for st = 1, nst do
      c.stages[st] = {}
      for i = (st - 1) * per + 1, math.min(#order, st * per) do c.stages[st][#c.stages[st] + 1] = order[i] end
   end
   -- progress after each stage: per structure a few bottom rows built, some scaffolding blocks, some pieces finished
   for st = 1, nst do c.progress[st] = { rows = rnd(H + 2) - 1, scaff = rnd(4) - 1, finish = rnd(3) - 1, pick = rnd(1000) } end
   return c
end

-- replay a case in the current world; returns the snapshots after each stage (right after start, after events)
local snapshot
local function run_case(c, L)
   local building = new_entity('stonehearth:build2:building', 0)
   W.labels[building] = 'building'
   local ss = setmetatable({ _entity = building, _sv = {} }, L.ss)
   ss:initialize(); ss:create(building)
   building.comps['stonehearth:build2:building'] = { get_scaffolding_set = function() return ss end }
   local structures = {}
   for sid, s in ipairs(c.structures) do
      local e = new_entity('wall', SOLID)
      add_lua_component(e, 'stonehearth:build2:structure', FakeStructure)
      e.comps['stonehearth:build2:structure']:set_data(building, sid, s.origin, newR(), {})
      terrain.place_entity_at_exact_location(e, s.origin)
      structures[sid] = e
   end
   local shots = {}
   local nodes = {}
   for st, list in ipairs(c.stages) do
      local node = L.ncn(building)
      W.labels[node] = 'node' .. st
      nodes[st] = node
      for _, pi in ipairs(list) do
         local p = c.pieces[pi]
         local r = newR()
         local i = 0
         for yy = 0, p.h - 1 do
            for ww = 0, p.w - 1 do
               i = i + 1
               local x, z = (p.along == 'x') and ww or 0, (p.along == 'x') and 0 or ww
               r:_set(x, yy, z, p.tags[i])
            end
         end
         local sw, rid
         if p.scaffolding then
            sw = newR()
            for _, col in ipairs(p.scaffolding) do for y = col.y0, col.y1 - 1 do sw:_set(col.x, y, col.z, 0) end end
            if sw:empty() then sw = nil else rid = ss:get_next_region_id() end
         end
         local sorigin = structures[p.structure].loc
         local str_e = structures[p.structure]
         str_e.comps['stonehearth:build2:structure']:add_desired_region(r:translated(p.origin - sorigin))
         node:add_chunk(p.id, str_e, r, P3(p.origin.x, p.origin.y, p.origin.z), rid, sw, sw and P3(p.n.x, p.n.y, p.n.z))
      end
      W.in_window = true
      if W.inject then                                   -- H: an error inside start() is caught here, as the engine would
         local ok, e = pcall(node.start, node)
         W.start_errors[#W.start_errors + 1] = ok and "ok" or tostring(e)
      else
         node:start()
      end
      W.in_window = false
      local a = snapshot()
      deliver_all()
      local b = snapshot()
      shots[#shots + 1] = { a = a, b = b, stage = st }
      -- progress (outside NewChunkNode:start, the same in both runs): built blocks, then the updates the async
      -- structure-destination trace would make, then the events
      local pr = c.progress[st]
      local rnd = make_rng(pr.pick + st * 31)
      local ids = {}
      for id in pairs(W.ents) do ids[#ids + 1] = id end
      table.sort(ids)
      for _, id in ipairs(ids) do
         local e = W.ents[id]
         local cc = e.valid and e.comps['stonehearth:build2:chunk']
         if cc and cc._sv._owning_structure and cc._sv._owning_structure:is_valid() then
            local is_scaff = e.comps['stonehearth:build2:scaffolding_region'] ~= nil
            local n = is_scaff and pr.scaff or pr.rows
            if pr.finish > 0 and not is_scaff and rnd(4) == 1 then n = 99 end
            if n > 0 then
               local owner = cc._sv._owning_structure
               local done = owner:get('destination'):get_region():get()
               local off = cc._sv._structure_offset
               local rem = cc._sv._remaining_l
               local b0 = rem:get_bounds().min.y
               for _, p in pairs(rem.v) do
                  if p[2] < b0 + n then done:_set(p[1] + off.x, p[2] + off.y, p[3] + off.z, p[4]) end
               end
            end
         end
      end
      for _, id in ipairs(ids) do
         local e = W.ents[id]
         local cc = e.valid and e.comps['stonehearth:build2:chunk']
         if cc and cc._sv._owning_structure and cc._sv._owning_structure:is_valid() then cc:_on_structure_updated() end
      end
      deliver_all()
   end
   return shots
end

local function sorted_keys(t)
   local l = {}
   for k in pairs(t) do l[#l + 1] = k end
   table.sort(l, function(a, b) return tostring(a) < tostring(b) end)
   return l
end
local function rstr(r) return r and r:str() or 'nil' end
snapshot = function()
   local out = {}
   local ids = sorted_keys(W.ents)
   for _, id in ipairs(ids) do
      local e = W.ents[id]
      local L = { 'e' .. id .. ' ' .. e.uri .. ' valid=' .. tostring(e.valid) .. ' at=' .. tostring(e.loc) }
      local d = e.comps.destination
      L[#L + 1] = 'dst=' .. rstr(d.region and d.region:get()) .. ' res=' .. rstr(d.reserved and d.reserved:get())
            .. ' adj=' .. rstr(d.adjacent and d.adjacent:get())
      L[#L + 1] = 'rcs=' .. rstr(e.comps.region_collision_shape.box:get())
      local cc = e.comps['stonehearth:build2:chunk']
      if cc then
         local sv = cc._sv
         local mc = {}
         for _, k in ipairs(sorted_keys(cc._material_counts or {})) do mc[#mc + 1] = tostring(k) .. '=' .. cc._material_counts[k] end
         local cd = {}
         for _, k in ipairs(sorted_keys(cc._cumulative_material_distributions or {})) do
            local v = cc._cumulative_material_distributions[k]
            cd[#cd + 1] = tostring(k) .. '=' .. string.format('%.6f-%.6f', v.start, v.finish)
         end
         L[#L + 1] = string.format('chunk mode=%s rem=%s allowed=%s off=%s last=%s wait=%s/%s paused=%s bh=%s max=%s mc=%s cd=%s desired=%s mat=%s',
               tostring(sv._mode), rstr(sv._remaining_l), tostring(sv._allowed_mask), tostring(sv._structure_offset),
               tostring(sv._last_bottom), tostring(sv._wait_for_updates), tostring(sv._waiting_for_update), tostring(sv._paused),
               tostring(sv._build_height), tostring(cc._permits.max), table.concat(mc, ','), table.concat(cd, ','),
               rstr(sv._desired_region_l), rstr(sv._material_region_l))
      end
      local sr = e.comps['stonehearth:build2:scaffolding_region']
      if sr then
         L[#L + 1] = string.format('sregion final=%s h=%s bh=%s bc=%s', rstr(sr._sv._final_region), tostring(sr._sv._current_height_w),
               tostring(sr._sv._build_height), tostring(sr._sv._building_chunk_entity and sr._sv._building_chunk_entity:get_id()))
      end
      local fs = e.comps['stonehearth:build2:structure']
      if fs then L[#L + 1] = 'structure clip=' .. rstr(fs._sv._clip_mask) .. ' desired=' .. rstr(fs._sv.desired) end
      local sc = e.comps['stonehearth:build2:scaffolding']
      if sc then
         local inc = {}
         for _, bid in ipairs(sorted_keys(sc._sv._incomplete_chunks)) do inc[#inc + 1] = tostring(bid) .. ':' .. table.concat(sc._sv._incomplete_chunks[bid], '/') end
         local scs = {}
         for _, sid in ipairs(sorted_keys(sc._sv._scaffolding_chunks)) do scs[#scs + 1] = tostring(sid) end
         local rg = {}
         for _, rid in ipairs(sorted_keys(sc._sv._regions)) do rg[#rg + 1] = tostring(rid) .. '=' .. rstr(sc._sv._regions[rid]) end
         L[#L + 1] = 'scaffolding inc=' .. table.concat(inc, ',') .. ' chunks=' .. table.concat(scs, ',') .. ' regions=' .. table.concat(rg, ',')
      end
      out[#out + 1] = table.concat(L, '\n  ')
   end
   local fired = {}
   for _, k in ipairs(sorted_keys(W.fired)) do fired[#fired + 1] = k end
   return { state = table.concat(out, '\n'), fired = table.concat(fired, ' '), updates = W.updates, nfired = (function()
      local n = 0; for _, v in pairs(W.fired) do n = n + v end; return n end)() }
end

local function first_diff(a, b)
   local la, lb = {}, {}
   for l in (a .. '\n'):gmatch('(.-)\n') do la[#la + 1] = l end
   for l in (b .. '\n'):gmatch('(.-)\n') do lb[#lb + 1] = l end
   for i = 1, math.max(#la, #lb) do
      if la[i] ~= lb[i] then
         local ctx = ''
         for j = i, 1, -1 do if (la[j] or ''):match('^e%d') then ctx = la[j]; break end end
         return string.format('line %d (%s):\n    stock:   %s\n    batched: %s', i, ctx, (la[i] or '<none>'):sub(1, 300), (lb[i] or '<none>'):sub(1, 300))
      end
   end
end

-- compare stock with one patched variant over all cases; returns mismatches, update counts, chunk / scaffolding counts.
-- worlds (I): { ref = fn() -> world in place of stock, test = fn(mod_src) -> world in place of chunk_batch alone,
-- after_ref / after_test = fn() run after each case's run in that world }
local function compare(mod_src, cases, quiet, gen, worlds)
   local bad, up_s, up_b, ev_s, ev_b, nchunks, nscaff, volume_cases = 0, 0, 0, 0, 0, 0, 0, 0
   local tot = { starts = 0, noted = 0, at_once = 0, flushed = 0, skipped = 0 }
   for seed = 1, cases do
      local c = (gen or gen_case)(seed)
      local L1 = worlds and worlds.ref() or load_world({})
      local s1 = run_case(c, L1)
      if worlds and worlds.after_ref then worlds.after_ref() end
      local L2 = worlds and worlds.test(mod_src)
            or load_world({ mod_src = mod_src, config = { ['mods.stonehearth_expanded_buildfix.chunk_batch'] = true, ['mods.stonehearth_expanded_buildfix.builder_cap'] = false } })
      if seed == 1 and not quiet then
         check(applied_line():find('chunk_batch: applied', 1, true) ~= nil, 'A: chunk_batch not applied: ' .. applied_line())
         check(L2.ncn.start ~= W.stock_start and L2.sc._update_clip_mask ~= W.stock_update, 'A: functions not replaced')
      end
      local s2 = run_case(c, L2)
      if worlds and worlds.after_test then worlds.after_test() end
      local stats = stonehearth_expanded_buildfix and stonehearth_expanded_buildfix._chunk_batch_stats   -- (nil: not applied, I)
      for k in pairs(tot) do tot[k] = tot[k] + (stats and stats[k] or 0) end
      for i = 1, #s1 do
         for _, ph in ipairs({ 'a', 'b' }) do
            local x, y = s1[i][ph], s2[i][ph]
            if x.state ~= y.state or x.fired ~= y.fired then
               bad = bad + 1
               if not quiet and bad <= 3 then
                  print(string.format('  case %d stage %d (%s): %s', seed, i, ph == 'a' and 'after start' or 'after events',
                        x.state ~= y.state and first_diff(x.state, y.state) or ('fired: ' .. x.fired:sub(1, 200) .. ' / ' .. y.fired:sub(1, 200))))
               end
            end
         end
      end
      up_s = up_s + s1[#s1].a.updates
      up_b = up_b + s2[#s2].a.updates
      ev_s = ev_s + s1[#s1].b.nfired
      ev_b = ev_b + s2[#s2].b.nfired
      local nv = 0
      for _, p in ipairs(c.pieces) do
         nchunks = nchunks + 1
         if p.scaffolding then
            nscaff = nscaff + 1
            local xs, zs = {}, {}
            for _, col in ipairs(p.scaffolding) do xs[col.x] = true; zs[col.z] = true end
            if radiant.size(xs) > 1 and radiant.size(zs) > 1 then nv = nv + 1 end
         end
      end
      if nv > 0 then volume_cases = volume_cases + 1 end
      if not quiet and seed == cases then
         stats = tot
         print(string.format('  batched totals: %d stage starts, %d noted, %d at once, %d updated at the end, %d skipped',
               stats.starts, stats.noted, stats.at_once, stats.flushed, stats.skipped))
      end
   end
   return bad, up_s, up_b, ev_s, ev_b, nchunks, nscaff, volume_cases, tot
end

-- A. switched off / on by default ---------------------------------------------------------------------------------------
do
   local L = load_world({ mod_src = MOD_SRC, config = { ['mods.stonehearth_expanded_buildfix.chunk_batch'] = false } })
   check(L.ncn.start == W.stock_start and L.sc._update_clip_mask == W.stock_update, 'A: replaced although off')
   check(applied_line():find('NOT applied (off (mods.stonehearth_expanded_buildfix.chunk_batch = false; default true)', 1, true) ~= nil, 'A: off line: ' .. applied_line())
   print('A switched off: ' .. applied_line())
   L = load_world({ mod_src = MOD_SRC })
   check(applied_line():find('chunk_batch: applied', 1, true) ~= nil and L.ncn.start ~= W.stock_start and L.sc._update_clip_mask ~= W.stock_update,
         'A: not applied by default: ' .. applied_line())
   print('A default: ' .. applied_line())
end

-- B / C. stock vs batched ------------------------------------------------------------------------------------------------
do
   local t0 = os.clock()
   local bad, up_s, up_b, ev_s, ev_b, nchunks, nscaff, vcases = compare(MOD_SRC, CASES)
   check(bad == 0, string.format('B: %d stage snapshots differ', bad))
   check(up_b < up_s, string.format('C: batched made %d chunk updates in NewChunkNode:start, stock %d', up_b, up_s))
   print(string.format('B %d cases (%d pieces, %d with scaffolding, %d cases with volume-shaped scaffolding): %s', CASES, nchunks,
         nscaff, vcases, bad == 0 and 'all stage snapshots equal (after start and after events)' or (bad .. ' differ')))
   print(string.format('C chunk updates inside NewChunkNode:start: stock %d, batched %d (%.1fx fewer); async events %d -> %d  (%.1f s)',
         up_s, up_b, up_s / math.max(1, up_b), ev_s, ev_b, os.clock() - t0))
end

-- F (used by D). The layout where WHEN a volume-shaped scaffolding chunk is updated matters ---------------------------------
-- One house face (z = 4, outward -z), flat ground. A: a 2-wide piece over a window (y 3-5) with a 2-deep scaffolding slab
-- (volume-shaped; it already holds blocks up to y 3 when spawned). C: the full-height piece next to it, with scaffolding
-- in the same structure (its slab is 2 deep as well: a scaffolding structure is one front plane). B: the 1-high piece under the window, no scaffolding, solid, right behind A's slab. A volume
-- chunk's adjacency leaves out the solid chunks placed so far, so in stock A's slab keeps B's cells if B is placed after
-- the last cube of the structure. All 6 spawn orders (the ids decide NewChunkNode's pairs() order).
local function hand_case(perm)
   local c = { ground = {}, pieces = {}, stages = { { 1, 2, 3 } }, structures = { { origin = P3(4, 0, 4) } },
               progress = { { rows = 0, scaff = 0, finish = 0, pick = 1 } } }
   for tx = 0, 12 do c.ground[tx] = {}; for tz = 0, 12 do c.ground[tx][tz] = 0 end end
   local function piece(x, y, w, h, depth)
      local p = { structure = 1, w = w, h = h, along = 'x', n = P3(0, 0, -1), tags = {}, origin = P3(x, y, 4) }
      for i = 1, w * h do p.tags[i] = 5 end
      if depth then
         local cols, top = {}, math.max(y + h - 2, y + 1)
         for i = 0, w - 1 do for d = 1, depth do cols[#cols + 1] = { x = x + i, z = 4 - d, y0 = 0, y1 = top } end end
         p.scaffolding = cols
      end
      return p
   end
   c.pieces[1] = piece(6, 3, 2, 3, 2)                     -- A
   c.pieces[2] = piece(8, 0, 2, 6, 2)                     -- C (2 deep too: same front plane, so the same structure)
   c.pieces[3] = piece(6, 0, 2, 1, nil)                   -- B
   for i = 1, 3 do c.pieces[i].id = 1000 + perm[i] * 7 end
   return c
end
local PERMS = { { 1, 2, 3 }, { 1, 3, 2 }, { 2, 1, 3 }, { 2, 3, 1 }, { 3, 1, 2 }, { 3, 2, 1 } }
local function hand_gen(i) return hand_case(PERMS[i]) end
do
   local bad = compare(MOD_SRC, #PERMS, true, hand_gen)
   check(bad == 0, string.format('F: %d snapshots of the window layout differ', bad))
   print(string.format('F window layout, 6 spawn orders: %s', bad == 0 and 'stock and batched equal' or (bad .. ' differ')))
end

-- D. mutations -----------------------------------------------------------------------------------------------------------
do
   local function mutate(from, to, label, need_random, need_hand)
      local s, n = MOD_SRC:gsub(from, to, 1)
      assert(n == 1, 'mutation pattern not found: ' .. label)
      local bad_r = compare(s, CASES, true)
      local bad_h = compare(s, #PERMS, true, hand_gen)
      if need_random then check(bad_r > 0, 'D: mutation not detected in the random cases: ' .. label) end
      if need_hand then check(bad_h > 0, 'D: mutation not detected in the window layout: ' .. label) end
      print(string.format('D mutation %-48s random cases: %s; window layout: %s', label,
            bad_r > 0 and ('detected (' .. bad_r .. ')') or 'not detected', bad_h > 0 and ('detected (' .. bad_h .. ')') or 'not detected'))
   end
   mutate('\n         flush%(list%)\n', '\n', 'no update when the stage is spawned', true, false)
   mutate('if cc:_get_normal%(%) == nil then', 'if false then', 'volume-shaped chunks noted too', false, true)
   mutate('if cc:_get_normal%(%) ~= nil then', 'if true then', 'noted chunks updated even when volume-shaped', false, true)
end

-- G. one big stage, the size of the 100 save's 92 + 90 one: a two-storey face of 30 one-wide pieces per floor, all with
-- scaffolding in one structure; the first floor rises 4 rows (its scaffolding grows), then the second floor's 30 pieces
-- and their scaffolding (ground to the upper top - 2, the same front plane and base) are spawned in one stage
do
   local function big_case()
      local c = { ground = {}, pieces = {}, stages = { {}, {} }, structures = { { origin = P3(0, 0, 4) }, { origin = P3(0, 6, 4) } },
                  progress = { { rows = 4, scaff = 2, finish = 0, pick = 7 }, { rows = 0, scaff = 0, finish = 0, pick = 9 } } }
      for tx = 0, 12 do c.ground[tx] = {}; for tz = 0, 12 do c.ground[tx][tz] = 0 end end
      for f = 1, 2 do
         for x = 0, 29 do
            local y = (f - 1) * 6
            local p = { structure = f, w = 1, h = 6, along = 'x', n = P3(0, 0, -1), tags = {}, origin = P3(x, y, 4) }
            for i = 1, 6 do p.tags[i] = 4 + (x + i) % 2 end
            p.scaffolding = { { x = x, z = 3, y0 = 0, y1 = y + 4 } }
            c.pieces[#c.pieces + 1] = p
            p.id = 1000 + ((x * 37 + f * 11) % 61) * 7 + f
            table.insert(c.stages[f], #c.pieces)
         end
      end
      return c
   end
   local t0 = os.clock()
   local bad, up_s, up_b = compare(MOD_SRC, 1, true, big_case)
   check(bad == 0, string.format('G: %d snapshots of the big stage differ', bad))
   check(up_b * 3 < up_s, string.format('G: batched %d chunk updates, stock %d (want 3x fewer)', up_b, up_s))
   print(string.format('G big stage (2 x 30 pieces, one structure): %s; chunk updates inside NewChunkNode:start stock %d, batched %d (%.1fx fewer)  (%.1f s)',
         bad == 0 and 'equal' or (bad .. ' differ'), up_s, up_b, up_s / math.max(1, up_b), os.clock() - t0))
end

-- H. an error inside NewChunkNode:start (injected at the 5th scaffolding add_region of the run): the same error comes
-- out, its traceback is logged, the updates noted before it still run (the state equals stock's at the error), and the
-- later stages are batched as usual (the batch ended)
do
   local function run_inj(mod_src)
      local L = load_world(mod_src and { mod_src = mod_src, config = { ['mods.stonehearth_expanded_buildfix.chunk_batch'] = true, ['mods.stonehearth_expanded_buildfix.builder_cap'] = false } } or {})
      local stock_add, calls = L.ss.add_region, 0
      L.ss.add_region = function(...)
         calls = calls + 1
         if calls == 5 then error('injected at add_region 5') end
         return stock_add(...)
      end
      W.inject, W.start_errors = true, {}
      local shots = run_case(gen_case(3), L)
      return shots, W.start_errors, W.log
   end
   local s1, e1 = run_inj(nil)
   local s2, e2, log2 = run_inj(MOD_SRC)
   local stats = stonehearth_expanded_buildfix._chunk_batch_stats
   check(e1[1] ~= 'ok' and e1[1]:find('injected at add_region 5', 1, true) ~= nil, 'H: the error was not raised in stage 1 (stock): ' .. tostring(e1[1]))
   check(e2[1] == e1[1], 'H: batched raised ' .. tostring(e2[1]) .. ', stock ' .. tostring(e1[1]))
   local logged = false
   for _, l in ipairs(log2) do if l:find('chunk_batch: error inside NewChunkNode:start (raised again): ', 1, true) and l:find('injected', 1, true) then logged = true end end
   check(logged, 'H: traceback not logged')
   local bad = 0
   for i = 1, #s1 do
      for _, ph in ipairs({ 'a', 'b' }) do
         if s1[i][ph].state ~= s2[i][ph].state or s1[i][ph].fired ~= s2[i][ph].fired then
            bad = bad + 1
            if bad == 1 then print('  H stage ' .. i .. ': ' .. (first_diff(s1[i][ph].state, s2[i][ph].state) or 'fired differs')) end
         end
      end
   end
   check(bad == 0, string.format('H: %d snapshots differ after the error', bad))
   check(stats.starts == #s1, string.format('H: %d batched starts for %d stages (the batch did not end?)', stats.starts, #s1))
   print(string.format('H error in start (stage 1 of %d): same error, traceback logged, %s, %d batched starts',
         #s1, bad == 0 and 'stock and batched equal' or (bad .. ' differ'), stats.starts))
end

-- E. moved span ----------------------------------------------------------------------------------------------------------
do
   local L = load_world({ mod_src = MOD_SRC, config = { ['mods.stonehearth_expanded_buildfix.chunk_batch'] = true, ['mods.stonehearth_expanded_buildfix.builder_cap'] = false }, ncn_src = '\n' .. SRC.ncn })
   check(L.ncn.start == W.stock_start, 'E: replaced although the span moved')
   check(applied_line():find('new_chunk_node.lua:start span differs', 1, true) ~= nil, 'E: line: ' .. applied_line())
   print('E moved span: ' .. applied_line())
end

-- I. stacked with band_catch_up -------------------------------------------------------------------------------------------
-- band_catch_up (GAMEPLAY, off by default) replaces Chunk:_update_allowed_mask, which chunk_batch checks; until 2026-12-05
-- band_catch_up on (it applies first) made chunk_batch stand down ("chunk.lua spans differ", night test item 8).
local STACK_SHARED = '_stonehearth_expanded_update_allowed_mask'
local STACK_CASES = math.min(CASES, 20)
local function stack_cfg(batch, band)
   return { ['mods.stonehearth_expanded_buildfix.chunk_batch'] = batch, ['mods.stonehearth_expanded_buildfix.band_catch_up'] = band,
            ['mods.stonehearth_expanded_buildfix.builder_cap'] = false }
end
local function fix_line(name)
   for i, l in ipairs(W.log) do
      if l:find(name .. ': applied', 1, true) or l:find(name .. ': NOT applied', 1, true) then return l, i end
   end
   return '(no ' .. name .. ' line)', nil
end
local function plain_sub(src, from, to)
   local s, n = src:gsub(from:gsub('%p', '%%%0'), (to:gsub('%%', '%%%%')), 1)
   assert(n == 1, 'pattern not found: ' .. from)
   return s
end
-- One structure (z = 4, outward -z), flat ground, band 3 (tier 1); every piece 2 wide with a 1-deep scaffolding slab in
-- the same scaffolding structure. Stage 1 spawns A and C (10 high); then 7 rows of each are built at once and each gets
-- one structure update: stock moves the band from y 0-3 to 3-6, which holds no block left (7-9 are), and the piece
-- waits for good; band_catch_up starts the band at 7. Stage 2 spawns B (10 high) and its scaffolding, which re-updates A's
-- and C's scaffolding chunks (batched), then B is caught up the same way; stage 3 spawns D (4 high).
local function tall_case()
   local c = { ground = {}, pieces = {}, stages = { { 1, 2 }, { 3 }, { 4 } }, structures = { { origin = P3(4, 0, 4) } },
               progress = { { rows = 7, scaff = 2, finish = 0, pick = 3 }, { rows = 7, scaff = 1, finish = 0, pick = 5 },
                            { rows = 0, scaff = 0, finish = 0, pick = 7 } } }
   for tx = 0, 12 do c.ground[tx] = {}; for tz = 0, 12 do c.ground[tx][tz] = 0 end end
   local function piece(x, h, id)
      local p = { structure = 1, w = 2, h = h, along = 'x', n = P3(0, 0, -1), tags = {}, origin = P3(x, 0, 4), id = id, scaffolding = {} }
      for i = 1, 2 * h do p.tags[i] = 4 + i % 2 end
      for i = 0, 1 do p.scaffolding[#p.scaffolding + 1] = { x = x + i, z = 3, y0 = 0, y1 = math.max(h - 2, 1) } end
      return p
   end
   c.pieces[1] = piece(4, 10, 1011)                       -- A
   c.pieces[2] = piece(8, 10, 1004)                       -- C
   c.pieces[3] = piece(6, 10, 1018)                       -- B
   c.pieces[4] = piece(10, 4, 1025)                       -- D
   return c
end

-- every check of I on one version of the mod; returns the problems found (none = all good). quick: no random cases.
local function stack_check(src, quick)
   local problems = {}
   local function want(ok, msg) if not ok then problems[#problems + 1] = msg end; return ok end
   local orders = { { label = 'band_catch_up first (the mod\'s order)', src = src },
                    { label = 'chunk_batch first', src = plain_sub(src, "'band_catch_up', 'chunk_batch'", "'chunk_batch', 'band_catch_up'") } }
   local info = {}
   -- 1. both on: both applied (in the order given), band_catch_up's function in the slot, recorded as ours over stock's
   for oi, o in ipairs(orders) do
      local L = load_world({ mod_src = o.src, config = stack_cfg(true, true) })
      local lb, ib = fix_line('band_catch_up')
      local lc, ic = fix_line('chunk_batch')
      want(lb:find('band_catch_up: applied', 1, true) ~= nil, o.label .. ': ' .. lb)
      want(lc:find('chunk_batch: applied', 1, true) ~= nil, o.label .. ': ' .. lc)
      want(ib and ic and ((oi == 1) == (ib < ic)), o.label .. ': the two applied in the other order')
      local rec = rawget(L.chunk, STACK_SHARED)
      want(L.chunk._update_allowed_mask ~= W.stock_mask and type(rec) == 'table' and rec.stock == W.stock_mask
            and type(rec.ours) == 'table' and rec.ours[L.chunk._update_allowed_mask] == 'band_catch_up',
            o.label .. ': the slot does not hold band_catch_up\'s function recorded over stock\'s')
      want(L.ncn.start ~= W.stock_start and L.sc._update_clip_mask ~= W.stock_update, o.label .. ': chunk_batch\'s functions are not in place')
      info[#info + 1] = o.label .. ': ' .. lb:match('band_catch_up: .*') .. ', ' .. lc:match('chunk_batch: .*')
   end
   -- 2. each keeps its behaviour: band_catch_up catches the tall pieces up (its run differs from stock's there); with
   --    chunk_batch on too every snapshot equals the run with band_catch_up alone, with fewer chunk updates in start
   local caught = { ref = 0, test = 0 }
   local function counter(key)
      return function()
         local n = stonehearth_expanded_buildfix and stonehearth_expanded_buildfix._band_catch_up
         caught[key] = caught[key] + (n and n.caught_up or 0)
      end
   end
   local function band_alone() return load_world({ mod_src = src, config = stack_cfg(false, true) }) end
   local bad_sb = compare(src, 1, true, tall_case, { ref = function() return load_world({}) end, test = band_alone })
   want(bad_sb > 0, 'tall case: band_catch_up alone ends as stock (no catch-up in the case?)')
   for _, o in ipairs(orders) do
      local worlds = { ref = band_alone, test = function(s) return load_world({ mod_src = s, config = stack_cfg(true, true) }) end,
                       after_ref = counter('ref'), after_test = counter('test') }
      local r0, t0 = caught.ref, caught.test
      local bad, up_a, up_b, _, _, _, _, _, tot = compare(o.src, 1, true, tall_case, worlds)
      want(bad == 0, string.format('%s, tall case: %d snapshots differ from band_catch_up alone', o.label, bad))
      want(up_b < up_a and tot.flushed > 0, string.format('%s, tall case: %d chunk updates in start (band_catch_up alone %d), %d updated at the end',
            o.label, up_b, up_a, tot.flushed))
      want(caught.test - t0 > 0 and caught.test - t0 == caught.ref - r0, string.format('%s, tall case: band_catch_up caught up %d times, alone %d',
            o.label, caught.test - t0, caught.ref - r0))
      info[#info + 1] = string.format('%s, tall case: equal to band_catch_up alone (%d catch-ups in both), chunk updates in start %d -> %d',
            o.label, caught.test - t0, up_a, up_b)
      if not quick then
         r0, t0 = caught.ref, caught.test
         local bad_r, ur_a, ur_b = compare(o.src, STACK_CASES, true, nil, worlds)
         want(bad_r == 0, string.format('%s, %d random cases: %d snapshots differ from band_catch_up alone', o.label, STACK_CASES, bad_r))
         want(ur_b < ur_a, string.format('%s, random cases: %d chunk updates in start, band_catch_up alone %d', o.label, ur_b, ur_a))
         want(caught.test - t0 == caught.ref - r0, string.format('%s, random cases: band_catch_up caught up %d times, alone %d',
               o.label, caught.test - t0, caught.ref - r0))
         info[#info + 1] = string.format('%s, %d random cases: equal to band_catch_up alone (%d catch-ups in both), chunk updates in start %d -> %d',
               o.label, STACK_CASES, caught.test - t0, ur_a, ur_b)
      end
   end
   -- 3. foreign changes: chunk_batch stands down, NewChunkNode:start stays stock's
   local foreign, foreign2 = function() end, function() end
   local function stood_down(L, label, reason)
      local r = L.ncn.start == W.stock_start and L.sc._update_clip_mask == W.stock_update
      want(r and type(reason) == 'string', label .. ': chunk_batch applied (' .. tostring(reason) .. ')')
      return reason
   end
   -- a. a foreign _update_allowed_mask over stock's (band_catch_up off)
   local L = load_world({ mod_src = src, config = stack_cfg(true, false), before_apply = function(l) l.chunk._update_allowed_mask = foreign end })
   local la = fix_line('chunk_batch')
   stood_down(L, 'foreign over stock\'s', la:match('NOT applied %((.*)%)$'))
   want(la:find('_update_allowed_mask span differs', 1, true) ~= nil, 'foreign over stock\'s: ' .. la)
   -- b. band_catch_up applied, then a foreign one over it, then chunk_batch applies
   L = load_world({ mod_src = src, config = stack_cfg(false, true), no_count = true })
   L.chunk._update_allowed_mask = foreign
   CONFIG['mods.stonehearth_expanded_buildfix.chunk_batch'] = true
   local rb = stonehearth_expanded_buildfix._fixes.chunk_batch()
   stood_down(L, 'foreign over band_catch_up\'s', rb)
   want(type(rb) == 'string' and rb:find('something other than band_catch_up', 1, true) ~= nil, 'foreign over band_catch_up\'s: ' .. tostring(rb))
   -- c. a record that is not ours (no ours list), stock's in the slot
   L = load_world({ mod_src = src, config = stack_cfg(true, false), before_apply = function(l) l.chunk[STACK_SHARED] = { stock = l.chunk._update_allowed_mask } end })
   local lcr = fix_line('chunk_batch')
   stood_down(L, 'a record not ours', lcr:match('NOT applied %((.*)%)$'))
   want(lcr:find('is not our record', 1, true) ~= nil, 'a record not ours: ' .. lcr)
   -- d. a record whose "stock" is foreign, naming the foreign function in the slot as its own
   L = load_world({ mod_src = src, config = stack_cfg(true, false), before_apply = function(l)
         l.chunk._update_allowed_mask = foreign2
         l.chunk[STACK_SHARED] = { stock = foreign, ours = { [foreign2] = 'band_catch_up' } }
      end })
   local ld = fix_line('chunk_batch')
   stood_down(L, 'a record of a foreign stock', ld:match('NOT applied %((.*)%)$'))
   want(ld:find('_update_allowed_mask span differs', 1, true) ~= nil, 'a record of a foreign stock: ' .. ld)
   info[#info + 1] = 'foreign _update_allowed_mask over stock\'s / over band_catch_up\'s, a record not ours, a record of a foreign stock: chunk_batch stands down'
   return problems, info
end
do
   local t0 = os.clock()
   local problems, info = stack_check(MOD_SRC, false)
   for _, p in ipairs(problems) do check(false, 'I: ' .. p) end
   for _, l in ipairs(info) do print('I ' .. l) end
   print(string.format('I stacked with band_catch_up: %s  (%.1f s)', #problems == 0 and 'all checks pass' or (#problems .. ' problems'), os.clock() - t0))
   -- mutations of the mod: each must be caught by the checks above
   local MUT = {
      { 'chunk_batch accepts any _update_allowed_mask', '   if mask_shared and slot_mask ~= mask_shared.stock and mask_shared.ours[slot_mask] == nil then', '   if false then' },
      { 'band_catch_up records nothing', '   Chunk[ALLOWED_MASK_SHARED] = shared\n', '\n' },
      { 'chunk_batch wants stock\'s in the slot (the old check)', 'same_span(mask_shared and mask_shared.stock or slot_mask, CHUNK_FILE, 203, 215)', 'same_span(slot_mask, CHUNK_FILE, 203, 215)' },
      { 'chunk_batch takes any record', "   if mask_shared ~= nil and (type(mask_shared) ~= 'table' or type(mask_shared.ours) ~= 'table') then", '   if false then' },
      { 'band_catch_up records itself as stock', '   shared = shared or { stock = stock_mask, ours = {} }', '   shared = shared or { stock = Chunk._update_allowed_mask, ours = {} }' },
   }
   for _, m in ipairs(MUT) do
      local ok, p = pcall(stack_check, plain_sub(MOD_SRC, m[2], m[3]), true)
      local caught = not ok or #p > 0
      check(caught, 'I: mutation not caught: ' .. m[1])
      print(string.format('I mutation %-56s %s', m[1], caught and ('caught (' .. (ok and (#p .. ' problems; first: ' .. p[1]:sub(1, 90)) or ('error: ' .. tostring(p):sub(1, 90))) .. ')') or 'NOT CAUGHT'))
   end
end

print(failures == 0 and 'ALL OK' or ('FAILED: ' .. failures))

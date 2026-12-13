-- Offline test for stonehearth_expanded_bugfix territory_batch (on by default; docs\building_templates.md "T1"). Loads the REAL stock
-- lib/player/territory.lua and lib/algorithms/convex_hull.lua (stonehearth.smod 1.1.0.949) and runs the same scripted
-- world twice, once stock and once with stonehearth_expanded_bugfix_server.lua's territory_batch applied, and compares everything a
-- reader or the engine can see.
-- The csg stand-ins are ORDER-SENSITIVE on purpose: Region2 keeps its cubes in insertion order, optimize() merges in list
-- order, and the centroid sums floats in list order. So a rebuild in another order, or an incremental add onto a stale
-- region, gives a different snapshot (mutations M3 / M4 below prove it).
-- The engine part is emulated as decompiled (docs\server_phases.md section 2):
-- - a trace flush runs in rounds;
-- - the terrain service's world-entity callbacks (terrain_service.lua:183-213, re-typed here) fire in round 1;
-- - objects changed during a round fire their ASYNC traces in the next round of the same flush (the fix's private
--   datastore);
-- - after the flush comes the client send (snapshot + changed flags);
-- - then the game loop.
--  A. on by default; set false / a moved stock function / no TraceCategories: not applied (the other mod installed: applied, the other mod has no fix of this bug; best-of)
--  B. 300 random scripts (2 players + an NPC + the total territory; structures, buildings that toggle active, territory
--     banners, plain entities; 6 flushes each with removals of valid and destroyed entities, adds, active toggles and
--     readers interleaved, sometimes a cascade round): every reader result, every end-of-flush snapshot (region cubes in
--     order, hull points in order, centroid bits, changed flag) equal; rebuild counts
--  C. one burst of 300 structures removed in one round (the failed-plan case): equal, rebuilds 600 -> 2
--  E. destroy() of a territory that waits: rebuilt first, equal to stock at that moment
--  L. the batch trace never fires (engine assumption broken): LATE logged at the game loop, rebuilt there, from then on
--     stock behaviour, every later point equal
--  D. mutations, each must be caught: M1 the batch trace does nothing; M2 readers do not rebuild first; M3 the rebuild
--     goes through a re-made structures table (other pairs order); M4 add_entity does not rebuild first
-- Usage: luarun.exe <lua dll> territory_batch_test.lua <extracted stonehearth.smod root> <stonehearth_expanded_bugfix_server.lua>
local ROOT, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local TFILE, HFILE = 'stonehearth/lib/player/territory.lua', 'stonehearth/lib/algorithms/convex_hull.lua'
local T_SRC, H_SRC, MOD_SRC = read(ROOT .. '/' .. TFILE), read(ROOT .. '/' .. HFILE), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local function noop() end
local function expect(c, m) if not c then error('FAILED: ' .. m, 2) end end

-- csg stand-ins ---------------------------------------------------------------------------------------------------------
local P2 = {}
P2.__index = P2
local function Point2(a, b)
   if type(a) == 'table' then return setmetatable({ x = a.x, y = a.y }, P2) end
   return setmetatable({ x = a, y = b }, P2)
end
P2.__eq = function(a, b) return a.x == b.x and a.y == b.y end
function P2:key_value() return self.x * 100003 + self.y end
function P2:distance_to(o) local dx, dy = self.x - o.x, self.y - o.y; return math.sqrt(dx * dx + dy * dy) end
function P2:to_closest_int() return Point2(math.floor(self.x + 0.5), math.floor(self.y + 0.5)) end
local R2 = {}
R2.__index = R2
local function Region2() return setmetatable({ cubes = {} }, R2) end
local function r2_of(list) local r = Region2(); for _, c in ipairs(list) do r.cubes[#r.cubes + 1] = { c[1], c[2], c[3], c[4] } end return r end
function R2:add_region(o) for _, c in ipairs(o.cubes) do self.cubes[#self.cubes + 1] = { c[1], c[2], c[3], c[4] } end end
function R2:clear() self.cubes = {} end
function R2:to_int() return r2_of(self.cubes) end
function R2:add_point(p) self.cubes[#self.cubes + 1] = { p.x, p.y, p.x + 1, p.y + 1 } end
function R2:optimize()   -- order-dependent merge (see the header)
   local out = {}
   for _, c in ipairs(self.cubes) do
      local done = false
      for _, o in ipairs(out) do
         if c[1] >= o[1] and c[2] >= o[2] and c[3] <= o[3] and c[4] <= o[4] then done = true break end
         if c[2] == o[2] and c[4] == o[4] and (c[1] == o[3] or c[3] == o[1]) then
            o[1], o[3] = math.min(o[1], c[1]), math.max(o[3], c[3]); done = true break
         end
         if c[1] == o[1] and c[3] == o[3] and (c[2] == o[4] or c[4] == o[2]) then
            o[2], o[4] = math.min(o[2], c[2]), math.max(o[4], c[4]); done = true break
         end
      end
      if not done then out[#out + 1] = { c[1], c[2], c[3], c[4] } end
   end
   self.cubes = out
end
function R2:each_cube()
   local i = 0
   return function()
      i = i + 1
      local c = self.cubes[i]
      if c then return { min = Point2(c[1], c[2]), max = Point2(c[3], c[4]) } end
   end
end
function R2:get_centroid()   -- float sums in list order
   local sx, sy, a = 0, 0, 0
   for _, c in ipairs(self.cubes) do
      local w = (c[3] - c[1]) * (c[4] - c[2]) / 7.3
      sx, sy, a = sx + (c[1] + c[3]) * w / 2.9, sy + (c[2] + c[4]) * w / 3.1, a + w
   end
   if a == 0 then return Point2(0, 0) end
   return Point2(sx / a * 1.45, sy / a * 1.55)
end
local R3 = {}
R3.__index = R3
local function Region3(list) return setmetatable({ cubes = list }, R3) end
function R3:duplicate() return Region3(self.cubes) end
function R3:set_tag() end
function R3:get() return self end
function R3:translated(p)
   local out = {}
   for _, c in ipairs(self.cubes) do out[#out + 1] = { c[1] + p.x, c[2] + p.z, c[3] + p.x, c[4] + p.z } end
   return Region3(out)
end
function R3:project_onto_xz_plane() return r2_of(self.cubes) end

-- one world (stock or patched) -------------------------------------------------------------------------------------------
local W
local function new_world(opts)
   W = { log = {}, cfg = opts.cfg or {}, listeners = {}, loop_once = {}, ds_traces = {}, rebuilds = 0, now = 0, opts = opts }
   _G.aoc = opts.other_mod and {} or nil
   _G._radiant = { csg = { Point2 = Point2, Cube2 = {}, Region2 = Region2,
                           get_triangle_winding = function(a, b, c) return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) end },
                   dm = opts.no_tc and {} or { TraceCategories = { ASYNC_TRACE = 1, SYNC_TRACE = 2 } }, om = { Entity = {} } }
   local hull = assert(loadstring(H_SRC, '@' .. HFILE))()
   _G.require = function(name)
      if name == 'lib.algorithms.convex_hull' then return hull end
      error('not stubbed: require ' .. name)
   end
   _G.radiant = {
      class = function() local c = {}; c.__index = c; c.__class = c; return c end,
      log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.cfg[(k:gsub('^mods%.stonehearth_expanded_bugfix%.', ''))]; if v == nil then return d end return v end },
      resources = { get_mod_list = function() return { 'radiant', 'stonehearth' } end, load_manifest = function(n) return { info = { namespace = n } } end },
      events = { listen = function(o, e, a, b)
            if e == 'radiant:required_loaded' then W.required_loaded = function() b(a) end return end
            if type(e) ~= 'string' or e:sub(1, 8) == 'radiant:' then return end
            local l = W.listeners[o] or {}; W.listeners[o] = l
            local h = { fn = a }
            l[#l + 1] = h
            return { destroy = function() h.dead = true end }
         end },
      entities = {
         get_entity_data = function(e, k) if k == 'stonehearth:territory' and e.kind == 'banner' then return { marks_territory = true } end end,
         get_world_grid_location = function(e) return e.loc end,
      },
      get_realtime = function() return W.now end,
      on_game_loop_once = function(_, fn) W.loop_once[#W.loop_once + 1] = fn end,
      create_datastore = function()
         local ds = { changed = false }
         function ds:mark_changed() self.changed = true end
         function ds:trace_data(_, cat)
            assert(cat == 1, 'the batch trace must be ASYNC')
            local t = {}
            function t:on_changed(fn) W.ds_traces[#W.ds_traces + 1] = { ds = ds, fn = fn }; return self end
            return t
         end
         return ds
      end,
   }
   _G.stonehearth = {}
   local T = assert(loadstring((opts.moved and '\n' or '') .. T_SRC, '@' .. TFILE))()
   radiant.mods = { require = function(n) if n == 'stonehearth.lib.player.territory' then return T end return nil end,
                    load_script = function() return nil end }
   W.T = T
   if opts.patched then
      _G.stonehearth_expanded_bugfix = nil
      local src = MOD_SRC
      for _, m in ipairs(opts.mutations or {}) do
         local n
         src, n = src:gsub(m[1], m[2])
         assert(n == 1, 'mutation did not apply: ' .. m[1])
      end
      assert(loadstring(src, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
      W.required_loaded()
   end
   local stock_recalc = T._recalculate_region_and_hull
   T._recalculate_region_and_hull = function(self) W.rebuilds = W.rebuilds + 1; return stock_recalc(self) end
   local function territory(pid)
      local ds = { changed = false }
      function ds:mark_changed() self.changed = true end
      local t = setmetatable({ __saved_variables = ds, _sv = {} }, T)
      t:initialize(pid)
      return t
   end
   W.terr = { player_1 = territory('player_1'), player_2 = territory('player_2'), npc = territory('npc') }
   W.total = territory('all_players')
   W.ents = {}
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

-- entities
local function make_entity(spec)
   local e = { id = spec.id, kind = spec.kind, pid = spec.pid, valid = true, active = spec.active, comps = {} }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_uri() return self.kind == 'structure' and 'stonehearth:build2:entities:structure' or 'x:' .. self.kind end
   function e:get_component(n) return self.comps[n] end
   function e:get(n) return self.comps[n] end
   if spec.kind == 'structure' then
      e.comps['stonehearth:build2:structure'] = { get_desired_shape_region = function() return Region3(spec.cubes) end,
                                                  get_origin = function() return spec.origin end }
   elseif spec.kind == 'building' then
      e.comps['stonehearth:building'] = { is_active = function() return e.active end,
                                          get_building_envelope = function() return Region3(e.env) end }
      e.env = spec.cubes
   elseif spec.kind == 'banner' then
      e.loc = spec.origin
      e.comps['region_collision_shape'] = { get_region = function() return Region3(spec.cubes) end }
   end
   return e
end
-- terrain_service.lua:183-213 (re-typed: the callers the engine trace runs)
local NPC = { npc = true }
local function on_added(e)
   local t = W.terr[e.pid]
   t:add_entity(e)
   if not NPC[e.pid] then W.total:add_entity(e) end
end
local function on_removed(id, e)
   if e and e:is_valid() then
      W.terr[e.pid]:remove_entity(id)
   else
      for _, pid in ipairs({ 'player_1', 'player_2', 'npc' }) do W.terr[pid]:remove_entity(id) end
   end
   W.total:remove_entity(id)
end

-- snapshots
local function snap_r(r) local s = {}; for _, c in ipairs(r.cubes) do s[#s + 1] = table.concat(c, ',') end return table.concat(s, ';') end
local function snap_h(h) local s = {}; for _, p in ipairs(h) do s[#s + 1] = p.x .. ',' .. p.y end return table.concat(s, ';') end
local function snap_c(p) return string.format('%.17g,%.17g', p.x, p.y) end
local NAMES = { 'player_1', 'player_2', 'npc', 'total' }
local function terr(name) return name == 'total' and W.total or W.terr[name] end
local function snap_world(tag)   -- what the client send / a save sees: _sv as is, plus the changed flag
   local out = {}
   for _, n in ipairs(NAMES) do
      local t = terr(n)
      out[#out + 1] = tag .. ' ' .. n .. ' R[' .. snap_r(t._sv._region) .. '] H[' .. snap_h(t._sv._convex_hull) .. '] C[' ..
                      snap_c(t._sv._region:get_centroid()) .. '] changed=' .. tostring(t.__saved_variables.changed)
      t.__saved_variables.changed = false
   end
   return table.concat(out, '\n')
end

-- scripted worlds -------------------------------------------------------------------------------------------------------
local function gen_script(seed, opts)
   math.randomseed(seed)
   opts = opts or {}
   local S, id, live = { ents = {}, flushes = {} }, 100, {}
   local function rect()
      local x, z = math.random(-60, 60), math.random(-60, 60)
      local w, d = math.random(1, 9), math.random(1, 9)
      return { x, z, x + w, z + d }
   end
   local function new_spec(kind)
      id = id + 1
      local pids = { 'player_1', 'player_1', 'player_2', 'npc' }
      local spec = { id = id, kind = kind, pid = pids[math.random(#pids)], active = math.random() < 0.7,
                     origin = { x = math.random(-20, 20), y = 0, z = math.random(-20, 20) }, cubes = {} }
      for _ = 1, math.random(1, 3) do spec.cubes[#spec.cubes + 1] = rect() end
      return spec
   end
   local kinds = { 'structure', 'structure', 'structure', 'building', 'banner', 'plain' }
   for _ = 1, opts.initial or math.random(10, 60) do
      local s = new_spec(kinds[math.random(#kinds)]); S.ents[#S.ents + 1] = s; live[#live + 1] = s.id
   end
   for _ = 1, opts.flushes or 6 do
      local rounds = { {} }
      if math.random() < 0.3 then rounds[2] = {} end
      for r, ops in ipairs(rounds) do
         for _ = 1, (opts.burst and r == 1) and opts.burst or math.random(0, 25) do
            local p = math.random()
            if p < 0.45 and #live > 0 then
               local k = math.random(#live)
               ops[#ops + 1] = { 'remove', live[k], math.random() < 0.3 }      -- id, destroyed (invalid) entity
               table.remove(live, k)
            elseif p < 0.6 then
               local s = new_spec(kinds[math.random(#kinds)]); ops[#ops + 1] = { 'add', s }; live[#live + 1] = s.id
            elseif p < 0.7 and #live > 0 then
               ops[#ops + 1] = { 'toggle', live[math.random(#live)] }
            else
               local rd = { 'get_region', 'get_centroid', 'get_convex_hull' }
               ops[#ops + 1] = { 'read', NAMES[math.random(#NAMES)], rd[math.random(#rd)] }
            end
         end
      end
      S.flushes[#S.flushes + 1] = { rounds = rounds, batch_first = math.random() < 0.5 }
   end
   return S
end

local function run(S, opts)
   new_world(opts)
   local rec = {}
   local by_id = {}
   for _, s in ipairs(S.ents) do local e = make_entity(s); by_id[s.id] = e; on_added(e) end
   rec[#rec + 1] = snap_world('init')
   local function fire_batch()
      for _, t in ipairs(W.ds_traces) do
         if t.ds.changed and not W.opts.no_batch_fire then t.ds.changed = false; t.fn() end
      end
   end
   local function pending() for _, t in ipairs(W.ds_traces) do if t.ds.changed and not W.opts.no_batch_fire then return true end end return false end
   for fi, f in ipairs(S.flushes) do
      local r = 1
      while true do
         local ops = f.rounds[r]
         local batch_now = r > 1 and pending()
         if batch_now and f.batch_first then fire_batch() end
         for _, op in ipairs(ops or {}) do
            if op[1] == 'remove' then
               local e = by_id[op[2]]
               if e then
                  if op[3] then e.valid = false end
                  on_removed(e.id, op[3] and nil or e)
                  by_id[op[2]] = nil
               end
            elseif op[1] == 'add' then
               local e = make_entity(op[2]); by_id[op[2].id] = e; on_added(e)
            elseif op[1] == 'toggle' then
               local e = by_id[op[2]]
               if e and e.kind == 'building' then
                  e.active = not e.active
                  for _, h in ipairs(W.listeners[e] or {}) do if not h.dead then h.fn() end end
               end
            elseif op[1] == 'read' then
               local t = terr(op[2])
               local v = t[op[3]](t)
               if op[3] == 'get_region' then rec[#rec + 1] = 'read ' .. op[2] .. ' R[' .. snap_r(v) .. '] C[' .. snap_c(v:get_centroid()) .. ']'
               elseif op[3] == 'get_centroid' then rec[#rec + 1] = 'read ' .. op[2] .. ' c=' .. v.x .. ',' .. v.y
               else rec[#rec + 1] = 'read ' .. op[2] .. ' H[' .. snap_h(v) .. ']' end
            end
         end
         if batch_now and not f.batch_first then fire_batch() end
         r = r + 1
         if not f.rounds[r] and not pending() then break end
      end
      rec[#rec + 1] = snap_world('flush ' .. fi)         -- the client send at the next frame start
      local once = W.loop_once; W.loop_once = {}
      for _, fn in ipairs(once) do fn() end               -- the next game loop
      rec[#rec + 1] = snap_world('loop ' .. fi)
   end
   return rec, W.rebuilds
end
local function first_diff(a, b)
   for i = 1, math.max(#a, #b) do if a[i] ~= b[i] then return i, a[i], b[i] end end
end
local ON = { territory_batch = true }

-- A --------------------------------------------------------------------------------------------------------------------
do
   new_world({ patched = true, cfg = {} })
   expect(has('territory_batch: applied') and not has('territory_batch: NOT applied ('), 'A: applied by default')
   new_world({ patched = true, cfg = { territory_batch = false } })
   expect(has('territory_batch: NOT applied (off (mods.stonehearth_expanded_bugfix.territory_batch = false; default true))'), 'A: off when set false')
   new_world({ patched = true, cfg = ON, other_mod = true })
   expect(has('territory_batch: applied'), 'A: the other mod: applied (the other mod has no fix of this bug)')
   new_world({ patched = true, cfg = ON, moved = true })
   expect(has('territory_batch: NOT applied (Territory is not the stock one (' .. TFILE .. ' remove_entity :94-103))'), 'A: moved span')
   new_world({ patched = true, cfg = ON, no_tc = true })
   expect(has('territory_batch: NOT applied (no _radiant.dm.TraceCategories.ASYNC_TRACE)'), 'A: no TraceCategories')
   new_world({ patched = true, cfg = ON })
   expect(has('territory_batch: applied'), 'A: applied when on')
   print('A on by default; set false / the other mod / moved span / no TraceCategories: not applied; on: applied')
end

-- B --------------------------------------------------------------------------------------------------------------------
local tot_s, tot_p, reads, points = 0, 0, 0, 0
for seed = 1, 300 do
   local S = gen_script(seed)
   local a, ra = run(S, {})
   local b, rb = run(S, { patched = true, cfg = ON })
   local i, x, y = first_diff(a, b)
   expect(not i, 'B: seed ' .. seed .. ' differs at record ' .. tostring(i) .. ':\n  stock:   ' .. tostring(x) .. '\n  patched: ' .. tostring(y))
   expect(not has('LATE'), 'B: no LATE (seed ' .. seed .. ')')
   tot_s, tot_p, points = tot_s + ra, tot_p + rb, points + #a
   for _, l in ipairs(a) do if l:sub(1, 5) == 'read ' then reads = reads + 1 end end
end
print(string.format('B 300 random scripts: %d compared points (%d reader results, the rest end-of-flush / game-loop snapshots) all equal; territory rebuilds stock %d, batched %d',
   points, reads, tot_s, tot_p))

-- C --------------------------------------------------------------------------------------------------------------------
do
   local S = gen_script(4242, { initial = 400, flushes = 1, burst = 0 })
   -- one round that removes 300 live structures (valid entities), readers in the middle
   local ops = {}
   local n = 0
   for _, s in ipairs(S.ents) do
      if s.kind == 'structure' and n < 300 then ops[#ops + 1] = { 'remove', s.id, false }; n = n + 1
         if n % 97 == 0 then ops[#ops + 1] = { 'read', 'total', 'get_region' } end end
   end
   S.flushes = { { rounds = { ops }, batch_first = false } }
   local a, ra = run(S, {})
   local b, rb = run(S, { patched = true, cfg = ON })
   local i, x, y = first_diff(a, b)
   expect(not i, 'C: differs at ' .. tostring(i) .. ':\n  ' .. tostring(x) .. '\n  ' .. tostring(y))
   -- count only the burst's rebuilds (the initial adds rebuild nothing in either)
   print(string.format('C one burst of %d structures removed in one round: equal; territory rebuilds stock %d, batched %d', n, ra, rb))
   expect(rb <= 10 and ra >= 300, "C: rebuilds stock " .. ra .. ", batched " .. rb)
end

-- E --------------------------------------------------------------------------------------------------------------------
do
   local function scen(patched)
      new_world(patched and { patched = true, cfg = ON } or {})
      local es = {}
      for i = 1, 20 do
         local e = make_entity({ id = 500 + i, kind = 'structure', pid = 'player_1', origin = { x = i, y = 0, z = -i },
                                 cubes = { { i, i, i + 3, i + 2 }, { -i, 0, -i + 4, 5 } } })
         es[i] = e; on_added(e)
      end
      for i = 1, 7 do on_removed(es[i].id, es[i]) end      -- round 1, no batch round yet
      W.terr.player_1:destroy()
      return (snap_world('destroyed'):match('^[^\n]*'))   -- the destroyed territory only (the total one still waits for its batch)
   end
   local a, b = scen(false), scen(true)
   expect(a == b, 'E: destroy while waiting:\n' .. a .. '\n' .. b)
   print('E destroy() of a waiting territory: rebuilt first, equal to stock')
end

-- L --------------------------------------------------------------------------------------------------------------------
do
   local S = gen_script(77, { flushes = 6 })
   S.flushes[1].rounds[1][#S.flushes[1].rounds[1] + 1] = { 'remove', S.ents[1].id, false }
   for _, s in ipairs(S.ents) do if s.kind == 'structure' then table.insert(S.flushes[1].rounds[1], 1, { 'remove', s.id, false }); break end end
   local a = run(S, {})
   local b = run(S, { patched = true, cfg = ON, no_batch_fire = true })
   expect(has('territory_batch: LATE - '), 'L: LATE logged')
   -- the first end-of-flush snapshot may differ (that is the late case); from the first game loop on everything is equal
   local k
   for i, l in ipairs(a) do if l:sub(1, 6) == 'loop 1' then k = i break end end
   expect(k, 'L: loop 1 record')
   local diff_before = false
   for i = 1, k - 1 do if a[i] ~= b[i] then diff_before = true end end
   local function strip(s) return (s:gsub(" changed=%a+", "")) end
   expect(strip(a[k]) == strip(b[k]), "L: the game-loop rebuild gives stock's state:\n  " .. a[k] .. "\n  " .. b[k])
   for i = k + 1, #a do expect(a[i] == b[i], 'L: after the LATE game loop record ' .. i .. ' differs:\n  ' .. tostring(a[i]) .. '\n  ' .. tostring(b[i])) end
   print('L the batch trace never fires: LATE logged at the game loop, rebuilt there, stock behaviour after it, all later points equal' ..
         (diff_before and ' (the flush-1 send saw the late state, as expected)' or ''))
end

-- D --------------------------------------------------------------------------------------------------------------------
local MUT = {
   { 'M1 the batch trace does nothing', { { 'if rebuild_waiting%(%) then\n            note%(%)', 'if false then\n            note()' } } },
   { 'M2 readers do not rebuild first', { { 'if waiting%[self%] then\n            stats%.for_reader', 'if false then\n            stats.for_reader' } } },
   { 'M3 rebuild through a re-made structures table', { { '      territory:_recalculate_region_and_hull%(%)\n',
      '      local s, c, ids = territory._sv._structures, {}, {}\n      for id in pairs(s) do ids[#ids + 1] = id end\n      table.sort(ids)\n      for _, id in ipairs(ids) do c[id] = s[id] end\n      territory._sv._structures = c\n      territory:_recalculate_region_and_hull()\n' } } },
   { 'M4 add_entity does not rebuild first', { { "'get_convex_hull', '_get_footprint_hull', '_on_entity_changed'", "'get_convex_hull', '_on_entity_changed'" } } },
}
for _, m in ipairs(MUT) do
   local caught
   for seed = 1, 300 do
      local S = gen_script(seed)
      local a = run(S, {})
      local b = run(S, { patched = true, cfg = ON, mutations = m[2] })
      if first_diff(a, b) then caught = seed break end
   end
   expect(caught, 'D: mutation not caught: ' .. m[1])
   print(string.format('D mutation %-48s caught (seed %d)', m[1], caught))
end
print('ALL OK')

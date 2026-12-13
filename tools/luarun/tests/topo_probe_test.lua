-- Offline test for stonehearth_expanded_bugfix topo_probe (diagnostic, logging only, OFF by default; Public release 1.0
-- item 18: why an order spot is "not connected"). Runs the REAL stock wait_until_reachable.lua (so the span guard
-- 12-28 is the game's), wrapped by the bugfix, next to an untouched reference copy. The engine side is mocked on a cell
-- grid: cells a unit can stand on, and per cell a nav subspace with a colour (or uncoloured, or none). Topology:
-- point form = both cells need a subspace, uncoloured = connected (non-strict), else equal colours; entity form
-- (unit, proxy) = the unit's cell against the proxy's cell, clipped to a cell the unit can stand on; strict = both
-- coloured and equal. The probe's A* is a mock pathfinder the test answers (solved with a path / exhausted / never).
--  A. off by default / a changed start_thinking: NOT applied with its line, nothing wrapped (the other mod, opted in: applied)
--  B. on: applied + the on line; start_thinking wrapped; the heartbeat guard; a connected order, a wait for something
--     else than the unit's order spot, a unit without an order: no probe
--  C. cut off: the unit in a 4x4 pocket, the spot in the town: CUT OFF, the pocket ENCLOSED 16 cells with its box,
--     the locked door and the ladder in the box, the line runs, A* exhausted; pathfinder + proxy destroyed; the game
--     loop listener gone when idle
--  D. a stale colour split on open ground, A* solved: REACHABLE, the A* path's step across colours (20 -> 21), the walk
--     met and its own step across colours
--  E. unit off the nav grid; F. spot not standable for the unit (the order's question clips it away; the point form
--     would say connected)
--  G. connected by the probe start (the colours were mended before the probe ran): no A*
--  H. walkable: the walk met, A* exhausted; I. A* no answer: ends after 25 s, the pathfinder destroyed
--  J. limits: already queued, cooldown 120 s, queue 6, NPC 4 per 5 min
--  K. a probe error: logged, counted, pathfinder + proxy destroyed, stock's wait unchanged
--  L. TP.check_orders: the order scan line, the scan proxy destroyed
--  M. the report line with the topology-processed heartbeat (count, longest gap)
--  N. stock's wait unchanged: the think output set when the topology connects, as the reference
--  O. with combat_order_probe on too: both applied, the probe accepts its wrapper, both count
--  P. the per-loop budget: engine calls per loop capped, and the real-time slice ends a loop's work
-- Usage: luarun.exe <lua dll> topo_probe_test.lua <stock stonehearth dir> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutations (each must FAIL): default_on, no_guard_check, note_first, keeps_pf, keeps_proxy, no_bisect, verdict_swap,
--   no_cooldown, ignores_span, no_enclosed, no_budget, no_clock, keeps_loop, point_order_form
local K, BF_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. p); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BF_SRC = read(BF_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local MUT = {
   default_on = { "config('topo_probe', false)", "config('topo_probe', true)" },
   no_guard_check = { "   if self._guard == nil or entity == nil then                -- stock :13-16: connected, the think output is set", "   if entity == nil then" },
   note_first = { "      return tp_after(self, entity, args, prev(self, ai, entity, args, ...))", "      tp_after(self, entity, args); return prev(self, ai, entity, args, ...)" },
   keeps_pf = { "      local ok, err = pcall(function() pf:destroy() end)", "      local ok, err = true, nil" },
   keeps_proxy = { "      local ok, err = pcall(radiant.entities.destroy_entity, job.proxy)", "      local ok, err = true, nil" },
   no_bisect = { "      if topo.are_connected(U, get(mid), 0) then lo = mid else hi = mid end", "      if topo.are_connected(U, get(mid), 0) then hi = mid else lo = mid end" },
   verdict_swap = { "      elseif job.astar == 'solved' then v = 'reachable'", "      elseif job.astar == 'exhausted' then v = 'reachable'" },
   no_cooldown = { "   if last ~= nil and now - last < TP.COOLDOWN_S then", "   if false then" },
   ignores_span = { "   if not same_span(prev, TP.FILE, 12, 28) and not", "   if false and not" },
   no_enclosed = { "            s.state = 'enclosed'", "            s.state = 'cap'" },
   no_budget = { "   if TP.calls_left <= 0 then return false end", "   if false then return false end" },
   no_clock = { "      if tp_clock() >= TP.slice_end then", "      if false then" },
   keeps_loop = { "      pcall(function() l:destroy() end)", "      local _ = l" },
   point_order_form = { "   job.order_form = topo.are_connected(unit, job.proxy) and true or false", "   job.order_form = topo.are_connected(unit, S) and true or false" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   BF_SRC, n = BF_SRC:gsub(m[1]:gsub('%p', '%%%0'), (m[2]:gsub('%%', '%%%%')))
   assert(n == 1, 'mutation did not apply: ' .. MUTATION .. ' (' .. n .. ')')
end

local failures = 0
local function expect(c, what) if not c then failures = failures + 1; print('FAIL: ' .. what) end end

local PM = {}
local P3
PM.__index = { distance_to = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end }
PM.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
PM.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
PM.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
P3 = function(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
local Point3 = setmetatable({ zero = P3(0, 0, 0) }, { __call = function(_, x, y, z) return P3(x, y, z) end })
local function key(p) return p.x .. ',' .. p.y .. ',' .. p.z end

local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end
local function lines_of(path) local t = {}; for l in (read(path) .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; return t end
local function load_file(path, chunkname, line1)
   local src = lines_of(path)
   if line1 then src[1] = line1 end
   return assert(loadstring(table.concat(src, '\n'), '@' .. chunkname))()
end

local MOVE = 'stonehearth:move_unit_to_location'
local W
local function world(opts)
   opts = opts or {}
   W = { log = {}, cfg = opts.cfg or { topo_probe = true }, now = 1000, host = 5000, host_step = 0, next_id = 0, created = {}, pfs = {},
         stand = {}, sub = {}, things = {}, loops = {}, topo = {}, stand_calls = 0, stand_error_after = nil, scripts = {} }
   local root = { root = true, is_entity = true }
   function root:get_id() return 1 end
   function root:is_valid() return true end
   function W.entity(kind, loc)
      W.next_id = W.next_id + 1
      local e = { id = W.next_id, kind = kind, loc = loc, valid = true, comps = {}, is_entity = true }
      function e:get_id() return self.id end
      function e:is_valid() return self.valid end
      function e:get_component(n) return self.comps[n] end
      setmetatable(e, { __tostring = function() return kind .. e.id end })
      return e
   end
   function W.unit(loc, npc)
      local u = W.entity('unit', loc)
      u.npc = npc
      u.comps['stonehearth:ai'] = { get_status_text_key = function() return 'status.idle' end }
      return u
   end
   -- cells x0..x1, z0..z1 at height y: standable, a subspace of colour c ('u' = uncoloured)
   function W.field(x0, x1, z0, z1, y, c)
      for x = x0, x1 do for z = z0, z1 do local k = key(P3(x, y, z)); W.stand[k] = true; W.sub[k] = c end end
   end
   local function conn(p, q)
      local a, b = W.sub[key(p)], W.sub[key(q)]
      if a == nil or b == nil then return false end
      if a == 'u' or b == 'u' then return true end
      return a == b
   end
   local function cell(v) return getmetatable(v) == PM and v or v.loc end
   _G.class = class
   _G._host = { get_realtime = function() return W.host end }
   _G._radiant = {
      csg = { Point3 = Point3, Cube3 = function(a, b) return { min = a, max = b } end },
      om = { Entity = {} },
      sim = {
         alloc_region3 = function()
            local r = { points = {} }
            function r:modify(fn) fn({ add_point = function(_, p) r.points[#r.points + 1] = p end }) end
            return r
         end,
         create_astar_path_finder = function(entity, desc)
            local pf = { entity = entity, desc = desc }
            function pf:set_source(p) self.src = P3(p.x, p.y, p.z); return self end
            function pf:set_solved_cb(fn) self.solved = fn; return self end
            function pf:set_search_exhausted_cb(fn) self.exhausted = fn; return self end
            function pf:add_destination(d) self.dst = d; return self end
            function pf:start() self.started = true; return self end
            function pf:destroy() self.destroyed = (self.destroyed or 0) + 1 end
            W.pfs[#W.pfs + 1] = pf
            return pf
         end,
         topology = {
            are_connected = function(a, b, grid)
               if getmetatable(a) ~= PM and getmetatable(b) ~= PM then           -- entity form: the proxy's cell, clipped
                  if b.loc == nil or W.stand[key(b.loc)] ~= true then return false end
                  return conn(a.loc, b.loc)
               end
               return conn(cell(a), cell(b))
            end,
            are_strictly_connected = function(p, q)
               local a, b = W.sub[key(p)], W.sub[key(q)]
               return a ~= nil and a ~= 'u' and a == b
            end,
            on_topology_processed = function(_, fn) local g = { fn = fn }; function g:destroy() self.dead = true end; W.topo[#W.topo + 1] = g; return g end,
         },
      },
   }
   local logger = {}
   for _, n in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'set_entity' }) do logger[n] = function() return logger end end
   local validator = { expect_argument_types = function() end, expect = { table = { types = function() end } }, optional = function(t) return t end }
   _G.radiant = {
      class = class,
      _root_entity = root,
      validator = validator,
      mixin = function() end,
      log = { create_logger = function() return logger end, write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = function() end },
      util = { get_global_config = function(k, d)
                  local short = k:gsub('^mods%.stonehearth_expanded_bugfix%.', '')
                  local v = W.cfg[short]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end,
               is_a = function(v, cls) if cls == Point3 then return getmetatable(v) == PM end return type(v) == 'table' and v.is_entity == true end,
               is_string = function(v) return type(v) == 'string' end },
      events = { listen = function(o, ev, a, b)
                    if ev == 'radiant:required_loaded' then W.bf_required_loaded = function() b(a) end end
                    return { destroy = function() end } end,
                 listen_once = function() return { destroy = function() end } end,
                 trigger_async = function() end, trigger = function() end },
      get_realtime = function() return W.now end,
      set_realtime_timer = function() return { destroy = function() end } end,
      set_realtime_interval = function() return { destroy = function() end } end,
      on_game_loop = function(_, cb) local l = { cb = cb }; function l:destroy() self.dead = true end; W.loops[#W.loops + 1] = l; return l end,
      on_game_loop_once = function() end,
      gamestate = { set_timer = function() return { destroy = function() end } end, now = function() return 0 end },
      resources = { load_json = function() return nil end },
      terrain = {
         is_standable = function(entity, p)
            W.stand_calls = W.stand_calls + 1
            W.host = W.host + W.host_step
            if W.stand_error_after and W.stand_calls >= W.stand_error_after then error('standable exploded') end
            return W.stand[key(p)] == true
         end,
         get_entities_in_cube = function(cube)
            local out = {}
            for _, e in ipairs(W.things) do
               local p = e.loc
               if p.x >= cube.min.x and p.x < cube.max.x and p.y >= cube.min.y and p.y < cube.max.y and p.z >= cube.min.z and p.z < cube.max.z then out[e.id] = e end
            end
            return out
         end,
      },
      entities = {
         create_entity = function(uri, options)
            local e = W.entity('proxy', nil)
            e.uri, e.options = uri, options
            W.created[#W.created + 1] = e
            return e
         end,
         destroy_entity = function(e) e.valid = false; e.destroyed = (e.destroyed or 0) + 1 end,
         add_child = function(parent, child, location) child.parent = parent; child.loc = P3(location.x, location.y, location.z) end,
         get_world_grid_location = function(e) return e.loc end,
         get_player_id = function() return 'player_1' end,
         is_entity = function(e) return type(e) == 'table' and e.is_entity == true end,
      },
      mods = { load_script = function(p) local v = W.scripts[p]; if v == nil then error('not stubbed ' .. p) end return v end,
               require = function() return nil end },
   }
   _G.stonehearth = {
      constants = {},
      combat_server_commands = { _tasks_by_entity = {} },
      player = { is_npc = function(_, e) return e.npc == true end },
      client_state = { get_client_gameplay_setting = function() return true end },
   }
   local wur_path, wur_chunk = K .. '/ai/actions/wait_until_reachable.lua', 'stonehearth/ai/actions/wait_until_reachable.lua'
   W.WUR = load_file(wur_path, wur_chunk, opts.changed_wur and 'local _ = nil\nlocal Entity = _radiant.om.Entity' or nil)
   W.WUR_REF = load_file(wur_path, wur_chunk)
   W.wur_orig = W.WUR.start_thinking
   W.scripts[wur_chunk] = W.WUR
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   assert(loadstring(BF_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.bf_required_loaded()
   _G.aoc = nil
   W.TP = stonehearth_expanded_bugfix._topo_probe
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function count_lines(s) local c = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then c = c + 1 end end return c end
local function tick(n) for _ = 1, n or 1 do W.now = W.now + 0.05; local ls = {}; for i, l in ipairs(W.loops) do ls[i] = l end; for _, l in ipairs(ls) do if not l.dead then l.cb() end end end end
local function live_loops() local c = 0; for _, l in ipairs(W.loops) do if not l.dead then c = c + 1 end end return c end
local function fire_topo() for _, g in ipairs(W.topo) do if not g.dead then g.fn() end end end
-- a unit with a move order to `spot`, and stock's wait for the order's proxy (patched and reference copies)
local function order(u, spot, opts)
   opts = opts or {}
   stonehearth.combat_server_commands._tasks_by_entity[u.id] = { data = { entity = u, command_type = MOVE, target = P3(spot.x, spot.y, spot.z) } }
   local dest = W.entity('dest', opts.dest_at or P3(spot.x, spot.y, spot.z))
   local ai, ai_ref = { out = 0 }, { out = 0 }
   function ai:set_think_output() self.out = self.out + 1 end
   ai_ref.set_think_output = ai.set_think_output
   local inst, ref = W.WUR(), W.WUR_REF()
   inst:start_thinking(ai, u, { entity = dest })
   ref:start_thinking(ai_ref, u, { entity = dest })
   return { inst = inst, ref = ref, ai = ai, ai_ref = ai_ref, dest = dest }
end
local function path_of(pts) return { get_path_length = function() return #pts end, get_points = function() return pts end } end
local function all_closed()
   for _, pf in ipairs(W.pfs) do if pf.destroyed ~= 1 then return false end end
   for _, p in ipairs(W.created) do if p.valid or p.destroyed ~= 1 then return false end end
   return true
end
local function probe_line() for _, l in ipairs(W.log) do if l:find('topo_probe: #', 1, true) then return l end end return '' end
local function town()                                     -- the town: x 5..40, z 0..10 at y 10, colour 2
   W.field(5, 40, 0, 10, 10, 2)
end

-- A ------------------------------------------------------------------------------------------------------------------
for _, case in ipairs({ { what = 'default', opts = { cfg = {} }, line = 'topo_probe: NOT applied (off (diagnostic, opt-in: mods.stonehearth_expanded_bugfix.topo_probe = true; default false))' },
                        { what = 'changed', opts = { changed_wur = true }, line = 'topo_probe: NOT applied (WaitUntilReachable:start_thinking is not the stock one (stonehearth/ai/actions/wait_until_reachable.lua:12-28; or combat_order_probe_reach\'s wrapper of it))' } }) do
   world(case.opts)
   expect(has(case.line), 'A ' .. case.what .. ': the NOT applied line')
   expect(W.WUR.start_thinking == W.wur_orig and #W.topo == 0, 'A ' .. case.what .. ': nothing wrapped, no heartbeat')
end
world({ other_mod = true })
expect(has('topo_probe: applied'), 'the other mod: opted in, applied (a diagnostic; the other mod has no twin)')

-- B ------------------------------------------------------------------------------------------------------------------
world()
expect(has('topo_probe: applied'), 'B: applied')
expect(has('topo_probe: on (diagnostic: why an order spot is not connected: A*, a line and a walk per unit; a report every 5 min)'), 'B: the on line')
expect(W.WUR.start_thinking ~= W.wur_orig and W.WUR.start_thinking == W.TP.wur_start, 'B: start_thinking wrapped')
expect(#W.topo == 1, 'B: the heartbeat guard')
town()
local ub = W.unit(P3(10, 10, 5))
local ob = order(ub, P3(30, 10, 5))
expect(ob.ai.out == 1 and W.TP.busy() == 0 and #W.pfs == 0, 'B: a connected order: think output, no probe')
W.field(0, 3, 0, 3, 10, 1)
local ub2 = W.unit(P3(1, 10, 1))
order(ub2, P3(30, 10, 5), { dest_at = P3(31, 10, 5) })
expect(W.TP.busy() == 0, 'B: a wait for something else than the order spot: no probe')
local ub3 = W.unit(P3(2, 10, 2))
local dest3 = W.entity('dest', P3(30, 10, 5))
W.WUR():start_thinking({ set_think_output = function() end }, ub3, { entity = dest3 })
expect(W.TP.busy() == 0, 'B: a unit without an order: no probe')
tick(3)
expect(#W.pfs == 0 and probe_line() == '', 'B: nothing probed')

-- C ------------------------------------------------------------------------------------------------------------------
world()
town()
W.field(0, 3, 0, 3, 10, 1)                                -- the pocket (x 4 is a gap)
local door = W.entity('door', P3(4, 10, 1))
door.comps['stonehearth:door'] = { is_lockable = function() return true end, is_locked = function() return true end }
local ladder = W.entity('ladder', P3(2, 10, 2))
ladder.comps['stonehearth:ladder'] = {}
local far_door = W.entity('door', P3(30, 10, 9))
far_door.comps['stonehearth:door'] = { is_lockable = function() return true end, is_locked = function() return false end }
W.things = { door, ladder, far_door }
local uc = W.unit(P3(1, 10, 1))
local oc = order(uc, P3(30, 10, 5))
expect(oc.ai.out == 0 and oc.inst._guard ~= nil and W.TP.busy() == 1, 'C: the order waits; queued')
tick()
expect(#W.pfs == 1 and W.pfs[1].started and W.pfs[1].src == P3(1, 10, 1) and W.pfs[1].dst and W.pfs[1].dst.loc == P3(30, 10, 5), 'C: the A* from the unit to a proxy at the spot')
local pc = W.pfs[1].dst
expect(pc.options and pc.options.destination_region and pc.options.destination_region == pc.options.adjacent_region and #pc.options.destination_region.points == 1, 'C: the proxy has the one-cell region')
W.pfs[1].exhausted()
tick()
local lc = probe_line()
expect(lc:find('CUT OFF (a side is enclosed and the A* found no path)', 1, true), 'C: CUT OFF (' .. lc .. ')')
expect(lc:find('unit side ENCLOSED 16 cells, box (0,10,0)-(3,10,3), doors 1 (locked 1), ladders 1 in its box', 1, true), 'C: the enclosed pocket, its door and ladder')
expect(lc:find('A* exhausted after', 1, true) and lc:find('topology at the start: unit cell coloured (standable yes), spot cell coloured (standable yes), connected no (strict no), the order\'s question no', 1, true), 'C: A* and the answers')
expect(lc:find(': u2@(1,1) s13@(5,2)', 1, true), 'C: the line runs')
expect(lc:find('#1 unit', 1, true) and lc:find(MOVE .. ' (individual) (wait) at (1,10,1) -> spot (30,10,5) (29 blocks), status status.idle', 1, true), 'C: the head')
expect(all_closed(), 'C: the pathfinder and the proxy destroyed')
expect(live_loops() == 0, 'C: no game-loop listener once idle')
expect(W.TP.win.cut_off == 1 and W.TP.win.probes == 1, 'C: counted')
expect(oc.ai.out == oc.ai_ref.out and oc.inst._guard ~= nil, 'C: stock\'s wait unchanged')

-- D ------------------------------------------------------------------------------------------------------------------
world()
W.field(0, 20, 0, 10, 10, 1)
W.field(21, 40, 0, 10, 10, 2)                             -- one open field, a stale colour split at x 20 | 21
local ud = W.unit(P3(2, 10, 5))
order(ud, P3(35, 10, 5))
tick()
local pts = {}
for x = 2, 35 do pts[#pts + 1] = P3(x, 10, 5) end
W.pfs[1].solved(path_of(pts))
tick()
local ld = probe_line()
expect(ld:find('REACHABLE (the A* found a path: a topology artefact)', 1, true), 'D: REACHABLE (' .. ld .. ')')
expect(ld:find('A* solved in ', 1, true) and ld:find(', length 34; its path: step 19 of 34, (20,10,5) -> (21,10,5), crosses colours (cells coloured / coloured, the topology connects them: no)', 1, true), 'D: the A* path\'s step across colours')
expect(ld:find('; MET, a walk of ', 1, true) and ld:find(' cells: step ', 1, true) and ld:find(', (20,10,5) -> (21,10,5), crosses colours', 1, true), 'D: the walk met, its step across colours')
expect(all_closed(), 'D: closed')

-- E ------------------------------------------------------------------------------------------------------------------
world()
town()
local ue = W.unit(P3(1, 12, 1))
order(ue, P3(30, 10, 5))
tick()
W.pfs[1].exhausted()
tick()
expect(probe_line():find('UNIT OFF THE NAV GRID (no subspace at its cell)', 1, true) and probe_line():find('unit cell no_subspace (standable no)', 1, true), 'E: unit off the nav grid (' .. probe_line() .. ')')

-- F ------------------------------------------------------------------------------------------------------------------
world()
W.field(0, 40, 0, 10, 10, 1)
W.stand[key(P3(30, 10, 5))] = nil                         -- the spot: a subspace, but not standable for the unit
local uf = W.unit(P3(1, 10, 1))
local of = order(uf, P3(30, 10, 5))
expect(of.inst._guard ~= nil, 'F: the order waits (the clip leaves nothing)')
tick()
expect(#W.pfs == 1, 'F: probed')
W.pfs[1].exhausted()
tick()
expect(probe_line():find('SPOT NOT STANDABLE for the unit', 1, true) and probe_line():find('spot cell coloured (standable no), connected yes', 1, true), 'F: spot not standable (' .. probe_line() .. ')')

-- G ------------------------------------------------------------------------------------------------------------------
world()
W.field(0, 20, 0, 10, 10, 1)
W.field(21, 40, 0, 10, 10, 2)
local ug = W.unit(P3(2, 10, 5))
order(ug, P3(35, 10, 5))
W.field(21, 40, 0, 10, 10, 1)                             -- mended before the probe runs
tick()
expect(probe_line():find('CONNECTED BY THE PROBE START', 1, true) and #W.pfs == 0 and all_closed(), 'G: connected by the probe start, no A* (' .. probe_line() .. ')')

-- H / I --------------------------------------------------------------------------------------------------------------
world()
W.field(0, 20, 0, 10, 10, 1)
W.field(21, 40, 0, 10, 10, 2)
order(W.unit(P3(2, 10, 5)), P3(35, 10, 5))
tick()
W.pfs[1].exhausted()
tick()
expect(probe_line():find('WALKABLE (the walk met, the A* found no path', 1, true) and probe_line():find('; MET, a walk of ', 1, true), 'H: walkable (' .. probe_line() .. ')')
world()
W.field(0, 20, 0, 10, 10, 1)
W.field(21, 40, 0, 10, 10, 2)
order(W.unit(P3(2, 10, 5)), P3(35, 10, 5))
tick(2)
expect(probe_line() == '' and W.TP.busy() == 1, 'I: still waiting for the A*')
W.now = W.now + 25
tick()
expect(probe_line():find('A* no answer within 25 s', 1, true) and all_closed() and W.TP.busy() == 0, 'I: no answer, closed (' .. probe_line() .. ')')
W.pfs[1].solved(path_of({ P3(2, 10, 5) }))                -- a late answer after the close: ignored
expect(count_lines('topo_probe: #') == 1 and W.TP.errors == 0, 'I: a late answer ignored')

-- J ------------------------------------------------------------------------------------------------------------------
world()
town()
W.field(0, 3, 0, 3, 10, 1)
local uj = W.unit(P3(1, 10, 1))
order(uj, P3(30, 10, 5))
order(uj, P3(30, 10, 5))
expect(W.TP.busy() == 1 and W.TP.win.dup == 1, 'J: already queued')
tick()
W.pfs[1].exhausted()
tick()
order(uj, P3(30, 10, 5))
expect(W.TP.busy() == 0 and W.TP.win.cooldown == 1, 'J: cooldown')
W.now = W.now + 121
order(uj, P3(30, 10, 5))
expect(W.TP.busy() == 1, 'J: after the cooldown')
world()
town()
W.field(0, 3, 0, 3, 10, 1)
for i = 1, 8 do order(W.unit(P3(1, 10, 1)), P3(30, 10, 5)) end
expect(W.TP.busy() == 6 and W.TP.win.queue_full == 2, 'J: queue of 6')
world()
town()
W.field(0, 3, 0, 3, 10, 1)
for i = 1, 5 do order(W.unit(P3(1, 10, 1), true), P3(30, 10, 5)) end
expect(W.TP.busy() == 4 and W.TP.win.npc_cap == 1, 'J: 4 NPC units')
for _ = 1, 40 do
   tick()
   for _, pf in ipairs(W.pfs) do if not pf.answered then pf.answered = true; pf.exhausted() end end
end
expect(W.TP.busy() == 0 and count_lines('topo_probe: #') == 4 and probe_line():find(' [NPC] at ', 1, true), 'J: the NPC probes ran')

-- K ------------------------------------------------------------------------------------------------------------------
world()
town()
W.field(0, 3, 0, 3, 10, 1)
local uk = W.unit(P3(1, 10, 1))
local ok_ = order(uk, P3(30, 10, 5))
W.stand_error_after = W.stand_calls + 3                   -- the line's first cell
tick()
expect(has('topo_probe: probe error (the game is unaffected): ') and has('standable exploded'), 'K: logged')
expect(W.TP.win.error == 1 and #W.pfs == 1 and all_closed() and W.TP.busy() == 0, 'K: counted, closed')
expect(probe_line():find('probe error', 1, true), 'K: the probe line')
W.stand_error_after = nil
W.field(0, 40, 0, 10, 10, 2)
W.field(0, 3, 0, 3, 10, 2)
fire_topo()
expect(ok_.ai.out == 1 and ok_.ai_ref.out == 1, 'K: stock\'s wait unchanged')

-- L ------------------------------------------------------------------------------------------------------------------
world()
town()
W.field(0, 3, 0, 3, 10, 1)
for _, p in ipairs({ P3(1, 10, 1), P3(2, 10, 2), P3(10, 10, 5) }) do
   local u = W.unit(p)
   stonehearth.combat_server_commands._tasks_by_entity[u.id] = { data = { entity = u, command_type = MOVE, target = P3(30, 10, 5), party = {} } }
end
local msg = W.TP.check_orders()
expect(msg == 'order scan: 3 units with an order spot, 2 not connected (topology), 2 queued for a probe' and has('topo_probe: ' .. msg), 'L: the scan (' .. tostring(msg) .. ')')
expect(#W.created == 1 and W.created[1].destroyed == 1 and W.TP.busy() == 2, 'L: the scan proxy destroyed, 2 queued')
tick()
expect(W.TP.running[1] and W.TP.running[1].kind == MOVE .. ' (party)' and W.TP.running[1].why == 'scan', 'L: kind and source')

-- M ------------------------------------------------------------------------------------------------------------------
world()
W.now = 2000
fire_topo()
W.now = 2007
fire_topo()
W.now = 2010
fire_topo()
W.TP.report()
expect(has('topo_probe: last ') and has('topology-processed signal 3 times (longest gap 7.0 s, the last 0.0 s ago)'), 'M: the report with the heartbeat')
expect(has(': 0 order waits seen, 0 probed (not probed: cooldown 0, NPC cap 0, queue full 0, already queued 0; waiting 0, running 0): unit off the nav grid 0'), 'M: the counts')

-- N ------------------------------------------------------------------------------------------------------------------
world()
W.field(0, 20, 0, 10, 10, 1)
W.field(21, 40, 0, 10, 10, 2)
local on = order(W.unit(P3(2, 10, 5)), P3(35, 10, 5))
expect(on.ai.out == 0 and on.ai_ref.out == 0, 'N: both wait')
W.field(21, 40, 0, 10, 10, 1)
fire_topo()
expect(on.ai.out == 1 and on.ai_ref.out == 1 and on.inst._guard == nil and on.ref._guard == nil, 'N: both connected later, as stock')

-- O ------------------------------------------------------------------------------------------------------------------
world({ cfg = { topo_probe = true, combat_order_probe = true } })
expect(has('combat_order_probe_reach: applied') and has('topo_probe: applied'), 'O: both applied')
expect(W.WUR.start_thinking == W.TP.wur_start, 'O: the probe wraps the reach wrapper')
town()
W.field(0, 3, 0, 3, 10, 1)
order(W.unit(P3(1, 10, 1)), P3(30, 10, 5))
local OP = stonehearth_expanded_bugfix._combat_order_probe
expect(OP.reach.win.waiting == 1 and W.TP.busy() == 1, 'O: both count')

-- P ------------------------------------------------------------------------------------------------------------------
world()
W.field(0, 60, 0, 150, 10, 1)
W.field(61, 150, 0, 150, 10, 2)
order(W.unit(P3(0, 10, 0)), P3(150, 10, 150))
local before = W.stand_calls
tick()
local used = W.stand_calls - before
expect(used > 100 and used <= W.TP.TICK_CALLS + 20, 'P: the engine calls of one loop capped (' .. used .. ')')
W.host_step = 0.0001                                      -- 0.1 ms per engine call: the 4 ms slice ends the loop's work
before = W.stand_calls
tick()
used = W.stand_calls - before
expect(used > 0 and used <= 100, 'P: the real-time slice (' .. used .. ')')

if failures == 0 then print('PASS topo_probe_test' .. (MUTATION and (' (mutation ' .. MUTATION .. ' NOT caught)') or '')) else print(failures .. ' FAILED') end

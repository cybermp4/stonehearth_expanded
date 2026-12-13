-- Offline test for stonehearth_expanded_bugfix chase_continue_path (the twin) and chase_far_route (the twins), both on by
-- default (gameplay; our notes, branch other-gp-stock), written from the stock file only. Loads the
-- REAL stock chase_entity_action.lua (stonehearth.smod 1.1.0.949) with the fake world of chase_repath_test.lua (points,
-- paths, direct / A* path finders, follow_path movers, target traces, an AI thread in a coroutine), plus ground speed
-- (radiant.terrain.get_movement_speed_modifier) and hostility.
--  A. chase_continue_path: a walker at the end of a partial path whose next part is found: stock builds the next mover on
--     the OLD path (it arrives at once); fixed: on the found path; a found path that ends where the walker stands: the
--     chase ends (stock: the old path again); switch off: stock
--  B. chase_far_route: a far (> 16 blocks) hostile chase starts ONE background A* when the run starts; a route through
--     firm ground that is >= 15 % faster than the straight line through mud is taken (old mover stopped, walker resumed,
--     new mover on the route); a target move near the route's end keeps the route; a move far from it: stock's re-aim
--  C. at most one route search per 4 s; a pending search is not doubled; exhausted: dropped; given up after 10 s
--  D. no faster route (no mud): the straight line is kept; near targets and non-hostile chases: no search; a solve outside
--     the leash: ignored; stop during a search stops it and a late solve changes nothing; the callbacks hold no path finder;
--     the far (16) and near-the-end (8) distances at their exact edges
--  E. switches off, a changed stock file, the other mod with ACE (the other mod's chase family runs: both stand down), the other mod without ACE (applied)
--  F. walk_time on random game-like paths (block-to-block steps, height changes, long straight or 45-degree steps) over
--     random ground (roads, crops, ground slower than the floor, a non-number answer) equals a reference that integrates
--     the ground pace exactly between half-block crossings; random far chases take the route exactly when the reference
--     says it is at least 15 % faster
-- Usage: luarun.exe <lua dll> chase_route_test.lua <stock chase_entity_action.lua> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation = continue_assign | continue_here | route_gain | route_keep | route_hostile | route_speed | route_destroy |
--              route_interval | ace_row | route_half | route_cut | route_floor | route_far | route_far_edge | route_stale
--              (each must FAIL)
local ACT_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACT_SRC, MOD_SRC = read(ACT_PATH), read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, true), 'mutation is not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   continue_assign = { 'self._path = path                               -- [stonehearth_expanded] stock: the next mover gets the old path', '' },
   continue_here = { 'return nil                                   -- [stonehearth_expanded] nothing left to walk', '' },
   route_gain = { 'if not t_route or (t_straight and t_route > ROUTE_GAIN * t_straight) then', 'if true then' },
   route_keep = { 'return nil                                -- [stonehearth_expanded] keep walking the faster route', 'return path' },
   route_hostile = { 'return stonehearth.player:are_entities_hostile(entity, target) == true', 'return true' },
   route_speed = { 'local speed = tonumber(radiant.terrain.get_movement_speed_modifier(spot))', 'local speed = 1' },
   route_destroy = { '         pcall(pf.stop, pf)\n      end\n      self._stonehearth_expanded_route_path = nil', '      end\n      self._stonehearth_expanded_route_path = nil' },
   route_interval = { 'if since and now - since < ROUTE_INTERVAL_MS then', 'if false then' },
   ace_row = { "chase_far_route = R('ace', 'the twins'", "chase_far_route = R('pair', 'the twins'" },
   route_half = { 'blocks = blocks + piece_len * 0.5 * (from_pace + at_pace)', 'blocks = blocks + piece_len * from_pace' },
   route_cut = { 'local pieces = math.max(1, math.ceil(math.max(math.abs(dx), math.abs(dz))))', 'local pieces = 1' },
   route_floor = { 'if not (speed >= SLOWEST_GROUND) then', 'if speed < 0 then' },
   route_far = { 'if not (a and b) or ground_gap_sq(a, b) <= ROUTE_FAR_SQ then', 'if not (a and b) then' },
   route_far_edge = { 'if not (a and b) or ground_gap_sq(a, b) <= ROUTE_FAR_SQ then', 'if not (a and b) or ground_gap_sq(a, b) < ROUTE_FAR_SQ then' },
   route_stale = { 'ground_gap_sq(finish, target_loc) <= ROUTE_STALE_SQ', 'ground_gap_sq(finish, target_loc) <= ROUTE_FAR_SQ' },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   mutate(m[1], m[2])
end
local real_getupvalue = debug.getupvalue   -- the test's own check (D); the code under test runs without it, as in the game
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local ACT_NAME = '@stonehearth/ai/actions/chase_entity_action.lua'

-- points and paths
local P3 = {}
P3.__index = P3
local function P(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
function P3.distance_to_squared(a, b) return (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2 end
function P3.distance_to(a, b) return math.sqrt(P3.distance_to_squared(a, b)) end
function P3.to_closest_int(a) return P(math.floor(a.x + 0.5), math.floor(a.y + 0.5), math.floor(a.z + 0.5)) end
local function path(tag, ...)
   local pts = { ... }
   local s, f = pts[1], pts[#pts]
   local len = 0
   for i = 2, #pts do len = len + pts[i - 1]:distance_to(pts[i]) end
   return { tag = tag, get_start_point = function() return s end, get_finish_point = function() return f end,
            get_distance = function() return s:distance_to(f) end, get_path_length = function() return len end,
            get_points = function() return pts end }
end

local W = {}
local function reset()
   W.log, W.now, W.astars, W.movers, W.traces, W.direct, W.resumed, W.ready, W.leash_out = {}, 0, {}, {}, {}, nil, 0, 0, nil
   W.astar_fail, W.speed, W.hostile = nil, nil, true
end
reset()
local ROOT = { root = true }
local function entity(id, loc)
   local e = { id = id, loc = loc, valid = true }
   function e:is_valid() return self.valid end
   function e:get_id() return self.id end
   function e:add_component(n)
      if n == 'mob' then return { get_world_location = function() return e.loc end } end
      return { set_current_path = function() end }
   end
   function e:get_component() return nil end
   return e
end
local nolog = setmetatable({}, { __index = function() return function() end end })
local function class() local c = {}; c.__index = c; return c end
_G._radiant = {
   csg = { Point3 = P },
   om = { Entity = {} },
   sim = {
      Path = {},
      create_direct_path_finder = function(ent)
         local d = { ent = ent }
         function d:set_reversible_path() return self end
         function d:set_destination_entity(t) self.dest = t; return self end
         function d:set_end_location(l) self.dest = l; return self end
         function d:set_start_location() return self end
         function d:get_path() return W.direct and W.direct(self.ent, self.dest) or nil end
         return d
      end,
      create_astar_path_finder = function(ent, name)
         local a = { ent = ent, name = name, dests = {} }
         function a:set_solved_cb(fn) self.cb = fn end
         function a:set_search_exhausted_cb(fn) self.ecb = fn end
         function a:add_destination(d)
            if W.astar_fail then W.astar_fail = nil; error('add_destination failed (test)', 0) end
            self.dests[#self.dests + 1] = d
         end
         function a:set_source(s) self.source = s end
         function a:start() self.started = true end
         function a:stop() self.stopped = true end
         W.astars[#W.astars + 1] = a
         return a
      end,
   },
}
local function routes(name)   -- the A* searches of one name
   local r = {}
   for _, a in ipairs(W.astars) do if a.name == name then r[#r + 1] = a end end
   return r
end
local function mover(ent, speed, p)
   local m = { path = p }
   for _, k in ipairs({ 'set_stop_distance', 'set_move_on_current_gameloop', 'set_arrived_cb', 'set_aborted_cb', 'set_unstick_cb', 'set_pursuing_changed_cb' }) do
      m[k] = function(self, v) self[k] = v; return self end
   end
   function m:start() self.started = true end
   function m:stop() self.stopped = true end
   W.movers[#W.movers + 1] = m
   return m
end
package.preload['ai.lib.follow_path'] = function() return mover end
_G.radiant = {
   class = class,
   size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   gamestate = { now = function() return W.now end },
   util = { get_global_config = function(k, d)
               local v = W.cfg and W.cfg[(k:gsub('^mods%.stonehearth_expanded_bugfix%.', ''))]
               if v == nil then return d end
               return v
            end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end
                 return { destroy = function() end }
              end },
   check = { is_entity = function() end },
   effects = { run_effect = function() return { set_cleanup_on_finish = function(s) return s end, stop = function() end } end },
   terrain = { get_movement_speed_modifier = function(p) return W.speed and W.speed(p) or 1 end },
   entities = {
      get_parent = function() return ROOT end,
      get_root_entity = function() return ROOT end,
      exists_in_world = function(e) return e.valid end,
      exists = function(e) return e and e.valid end,
      get_world_grid_location = function(e) return e.loc end,
      get_world_speed = function() return 1 end,
      distance_between = function(a, b)
         local pa = rawget(a, 'loc') or a
         local pb = rawget(b, 'loc') or b
         return pa:distance_to(pb)
      end,
      trace_grid_location = function(e)
         local t = {}
         function t:on_changed(fn) self.fn = fn; return self end
         function t:on_destroyed(fn) self.dfn = fn; return self end
         function t:push_object_state() return self end
         function t:destroy() self.dead = true end
         W.traces[#W.traces + 1] = { e = e, t = t }
         return t
      end,
   },
}
_G.stonehearth = {
   ai = { NIL = {} },
   combat = { is_point_outside_leash = function(_, ent, p) return W.leash_out ~= nil and W.leash_out(p) or false end },
   physics = { unstick_entity = function() end },
   player = { are_entities_hostile = function() return W.hostile end },
}

local function load_action(src) return assert(loadstring(src or ACT_SRC, ACT_NAME))() end
local function apply(cls, opts)
   opts = opts or {}
   W.log, W.cfg = {}, opts.cfg or {}
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_ace = opts.ace and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   radiant.mods = { load_script = function(p) if p:find('chase_entity_action', 1, true) then return cls end error('not stubbed ' .. p) end,
                    require = function(p) if p:find('chase_entity_action', 1, true) then return cls end return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.required_loaded()
   _G.aoc, _G.stonehearth_ace = nil, nil
   W.cfg = {}
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local fails, passes = 0, 0
local function expect(c, m) if c then passes = passes + 1 else fails = fails + 1; print('FAIL: ' .. m) end end
local function st() return stonehearth_expanded_bugfix._other_gameplay.route end

-- a chase: the walker at `from`, the target at `to`; W.direct decides the first path (a direct one, else the stock A*,
-- which the test solves with `first`)
local function start_chase(cls, from, to, first)
   local walker = entity(1, from)
   local target = entity(2, to)
   local ai = { CURRENT = { location = from } }
   function ai:set_think_output() W.ready = W.ready + 1 end
   function ai:set_debug_progress() end
   function ai:set_status_text_key() end
   function ai:reject(r) W.rejected = r end
   function ai:abort(r) error('abort: ' .. tostring(r), 0) end
   function ai:suspend() coroutine.yield('suspended') end
   function ai:resume() W.resumed = W.resumed + 1 end
   local act = setmetatable({}, cls)
   local args = { target = target, stop_distance = 1 }
   act:start_thinking(ai, walker, args)
   local think = routes('chase entity')[1]
   if think then think.cb(first) end
   assert(W.ready == 1, 'setup: ready')
   act:start(ai, walker, args)
   act:stop_thinking(ai, walker, args)
   local co = coroutine.create(function() act:run(ai, walker, args) end)
   local okc, why = coroutine.resume(co)
   assert(okc and why == 'suspended', 'setup: running ' .. tostring(why))
   local trace
   for _, tr in ipairs(W.traces) do if tr.e == target then trace = tr.t end end
   local c = { walker = walker, target = target, ai = ai, act = act, co = co, args = args }
   function c.move(loc) target.loc = loc; trace.fn() end
   function c.resume() local ok2, w = coroutine.resume(co); assert(ok2, w); return w end
   function c.mover() return W.movers[#W.movers] end
   return c
end

-- A. chase_continue_path (the twin) ------------------------------------------------------------------------------------------
-- no direct path to the target itself (a wall in the way); direct paths to its older spots exist
local function partial_case(cls)
   reset()
   W.direct = function(ent, dest) if rawget(dest, 'loc') then return nil end return path('to' .. dest.x .. ',' .. dest.z, ent.loc, dest) end
   local c = start_chase(cls, P(0, 0, 0), P(10, 0, 0), path('P1', P(0, 0, 0), P(9, 0, 0)))
   local r = {}
   c.walker.loc = P(3, 0, 0)
   c.move(P(10, 0, 4))                     -- re-aim: a direct path to that spot (pathA), history cleared
   r.a = c.act._path and c.act._path.tag
   c.move(P(10, 0, 5))                     -- 1 block: no re-aim, the spot goes into the history (the next run is partial)
   c.resume()                              -- the mover on pathA, partial
   r.mover_a = c.mover().path.tag
   c.walker.loc = P(10, 0, 4)              -- arrived at pathA's end
   c.mover().set_arrived_cb()              -- the arrival asks for the next part: a direct path to (10, 0, 5)
   local w = c.resume()
   r.next = c.mover().path.tag
   r.movers = #W.movers
   r.alive = w == 'suspended'
   return r, c
end
do
   local Stock = load_action()
   local s = partial_case(Stock)
   expect(s.a == 'to10,4' and s.mover_a == 'to10,4' and s.next == 'to10,4' and s.alive,
          'A stock: the arrival finds the next part, but the next mover walks the OLD path (' .. tostring(s.next) .. ')')
   local Act = load_action()
   apply(Act, {})
   expect(has('chase_continue_path: on (') and has('chase_continue_path: applied'), 'A: applied by default, load line')
   local f = partial_case(Act)
   expect(f.a == 'to10,4' and f.mover_a == 'to10,4' and f.next == 'to10,5' and f.alive,
          'A fixed: the next mover walks the found next part (' .. tostring(f.next) .. ')')
   expect(has('chase_continue_path: patched code is running'), 'A fixed: logged')
   -- the found next part ends where the walker stands: nothing to walk
   local function here_case(cls)
      reset()
      W.direct = function(ent, dest) if rawget(dest, 'loc') then return nil end return path('to' .. dest.x .. ',' .. dest.z, ent.loc, dest) end
      local c = start_chase(cls, P(0, 0, 0), P(10, 0, 0), path('P1', P(0, 0, 0), P(9, 0, 0)))
      c.walker.loc = P(3, 0, 0)
      c.move(P(10, 0, 4))
      c.move(P(10, 0, 5))
      c.resume()
      c.walker.loc = P(10, 0, 5)           -- the walker stands on the target's older spot already
      local movers = #W.movers
      c.mover().set_arrived_cb()
      local w = c.resume()
      return { dead = coroutine.status(c.co) == 'dead', new = #W.movers - movers, w = w }
   end
   local hs, hf = here_case(load_action()), here_case(Act)
   expect(not hs.dead and hs.new == 1, 'A stock: a next part that ends where the walker stands: one more mover on the old path')
   expect(hf.dead and hf.new == 0, 'A fixed: a next part that ends where the walker stands: the chase ends (the AI thinks again)')
   local Off = load_action()
   apply(Off, { cfg = { chase_continue_path = false } })
   expect(has('chase_continue_path: NOT applied (off (mods.stonehearth_expanded_bugfix.chase_continue_path = false'), 'A: switch off')
   local o = partial_case(Off)
   expect(o.next == 'to10,4', 'A off: stock behaviour (' .. tostring(o.next) .. ')')
end
print('A done')

-- B. chase_far_route (the twin) ------------------------------------------------------------------------------------------------
-- mud on the straight line (x 5..35, |z| <= 2: speed 0.5); the route over (20, 0, 10) is firm ground (speed 1)
local function mud(p) if p.x >= 5 and p.x <= 35 and math.abs(p.z) <= 2 then return 0.5 end return 1 end
local function straight(ent, dest) local to = rawget(dest, 'loc') or dest; return path('S', ent.loc, to) end
local ROUTE = function() return path('R', P(0, 0, 0), P(20, 0, 10), P(40, 0, 0)) end
local function far_chase(cls, opts)
   opts = opts or {}
   reset()
   W.speed = opts.speed or mud
   W.direct = straight
   if opts.hostile == false then W.hostile = false end
   W.astar_fail = opts.fail
   return start_chase(cls, P(0, 0, 0), opts.to or P(40, 0, 0))
end
local Act = load_action()
apply(Act, {})
expect(has('chase_far_route: on (a hostile chase more than 16 blocks away') and has('chase_far_route: applied'), 'B: applied by default, load line')
do
   local GP = stonehearth_expanded_bugfix._other_gameplay
   local tr, ts = GP.walk_time(ROUTE()), GP.walk_time(path('S', P(0, 0, 0), P(40, 0, 0)))
   expect(math.abs(tr - 2 * math.sqrt(500)) < 1e-9 and math.abs(ts - 40) < 1e-9, string.format('B: walk times on firm ground %.3f (route) / %.3f (straight)', tr, ts))
   W.speed = mud
   tr, ts = GP.walk_time(ROUTE()), GP.walk_time(path('S', P(0, 0, 0), P(40, 0, 0)))
   -- straight: the mud blocks x = 5..35 (31 of them) at pace 2, x = 1..4 and 36..39 at pace 1, the two ends half each
   expect(math.abs(tr - 2 * math.sqrt(500)) < 1e-9 and math.abs(ts - 71) < 1e-9, string.format('B: walk times %.3f (route) / %.3f (straight through the mud)', tr, ts))
   expect(GP.walk_time(path('one', P(3, 0, 3))) == 0 and GP.walk_time({ get_points = function() return {} end }) == nil
          and GP.walk_time({ get_points = function() error('no points (test)') end }) == nil, 'B: one point: 0; no points or an error: nil')
   W.speed = nil
end
local c = far_chase(Act)
local R = routes('chase entity route')
expect(#R == 1 and R[1].started and R[1].dests[1] == c.target and c.mover().path.tag == 'S', 'B: the run starts one background route search; the walker walks the straight line meanwhile')
expect(has('chase_far_route: 1 route searches started'), 'B: log line')
W.now = 300
expect(R[1].cb(ROUTE()) == true, 'B: solved cb returns true')
expect(R[1].stopped and W.movers[1].stopped and W.resumed == 1 and c.act._path.tag == 'R' and st().taken == 1, 'B: the faster route is taken: old mover stopped, walker resumed')
expect(c.act._mover_stop_time == 300 and next(c.act._target_location_history) == nil, 'B: stock\'s restart state')
expect(has('chase_far_route: patched code is running'), 'B: logged')
c.resume()
expect(c.mover().path.tag == 'R' and c.mover().started, 'B: a new mover on the route')
c.walker.loc = P(5, 0, 3)
c.move(P(42, 0, 1))                                   -- near the route's end: keep it
expect(c.act._path.tag == 'R' and W.resumed == 1 and st().kept_route == 1, 'B: a target move near the route\'s end keeps the route')
W.now = 5000
c.move(P(40, 0, 15))                                  -- 15 blocks from the route's end: stock's re-aim (straight)
expect(c.act._path.tag == 'S' and W.resumed == 2 and st().kept_route == 1, 'B: a move far from the route\'s end: stock\'s re-aim')
c.resume()
R = routes('chase entity route')
expect(#R == 2 and R[2].started, 'B: and a new route search (4 s after the last)')
print('B done')

-- C. timing ------------------------------------------------------------------------------------------------------------------
W.now = 6000
c.move(P(40, 0, 20))
c.resume()
expect(#routes('chase entity route') == 2, 'C: a pending search is not doubled')
R[2].ecb()
expect(R[2].stopped and rawget(c.act, '_stonehearth_expanded_route') == nil, 'C: exhausted: stopped and dropped')
W.now = 7000
c.move(P(40, 0, 25))
c.resume()
expect(#routes('chase entity route') == 2, 'C: not again within 4 s of the last start')
W.now = 9100
c.move(P(40, 0, 30))
c.resume()
R = routes('chase entity route')
expect(#R == 3 and R[3].started, 'C: again 4 s after the last start')
W.now = 19000
c.move(P(40, 0, 35))
c.resume()
expect(#routes('chase entity route') == 3 and not R[3].stopped, 'C: still pending at 9.9 s')
W.now = 19100
c.move(P(40, 0, 40))
c.resume()
R = routes('chase entity route')
expect(R[3].stopped and #R == 4 and rawget(c.act, '_stonehearth_expanded_route') == R[4], 'C: given up after 10 s, the next one starts')
R[3].cb(ROUTE())
expect(c.act._path.tag == 'S' and rawget(c.act, '_stonehearth_expanded_route') == R[4], 'C: a late solve of the given-up search changes nothing')
print('C done')

-- D. when it does nothing ------------------------------------------------------------------------------------------------------
do
   local d = far_chase(Act, { speed = function() return 1 end })
   local DR = routes('chase entity route')
   DR[1].cb(ROUTE())
   expect(W.resumed == 0 and d.act._path.tag == 'S' and not W.movers[1].stopped and st().kept_straight >= 1, 'D: no mud: the straight line is kept (the route is not 15 % faster)')
   far_chase(Act, { to = P(15, 0, 5) })
   expect(#routes('chase entity route') == 0, 'D: a target within 16 blocks: no route search')
   far_chase(Act, { hostile = false })
   expect(#routes('chase entity route') == 0, 'D: a non-hostile chase (a pet, a follower): no route search')
   d = far_chase(Act)
   W.leash_out = function(p) return p.x >= 40 end
   routes('chase entity route')[1].cb(ROUTE())
   expect(W.resumed == 0 and d.act._path.tag == 'S', 'D: a route outside the leash: ignored')
   W.leash_out = nil
   d = far_chase(Act)
   local pf = routes('chase entity route')[1]
   d.act:stop(d.ai, d.walker, {})
   expect(pf.stopped, 'D: stop during a search stops it')
   local movers = #W.movers
   pf.cb(ROUTE())
   expect(#W.movers == movers and W.resumed == 0, 'D: a late solve changes nothing')
   local function holds(fn, target, depth, seen)
      seen = seen or {}
      if seen[fn] then return false end
      seen[fn] = true
      for i = 1, 255 do
         local name, v = real_getupvalue(fn, i)
         if name == nil then break end
         if rawequal(v, target) then return true end
         if type(v) == 'function' and depth > 0 and holds(v, target, depth - 1, seen) then return true end
      end
      return false
   end
   far_chase(Act)
   pf = routes('chase entity route')[1]
   expect(pf.cb and pf.ecb and not holds(pf.cb, pf, 4) and not holds(pf.ecb, pf, 4), 'D: the search\'s callbacks hold no path finder')
   far_chase(Act, { fail = true })
   expect(has('chase_far_route: a route search failed to start: add_destination failed (test)'), 'D: a failed start is logged, the chase goes on')
   -- the two distances at their exact edges (across the ground; the height difference does not count)
   far_chase(Act, { to = P(16, 0, 0) })
   expect(#routes('chase entity route') == 0, 'D: a target exactly 16 blocks away: no route search (more than 16 needed)')
   far_chase(Act, { to = P(16, 0, 1) })
   expect(#routes('chase entity route') == 1, 'D: a target just over 16 blocks away: a route search')
   far_chase(Act, { to = P(12, 20, 0) })
   expect(#routes('chase entity route') == 0, 'D: a target 20 blocks up and 12 across: not far (height left out)')
   d = far_chase(Act)
   routes('chase entity route')[1].cb(ROUTE())
   d.resume()
   d.walker.loc = P(5, 0, 3)
   local kept = st().kept_route
   d.move(P(48, 0, 0))                                   -- exactly 8 blocks from the route's end (40, 0, 0)
   expect(d.act._path.tag == 'R' and st().kept_route == kept + 1, 'D: a target exactly 8 blocks from the route\'s end: the route is kept')
   d.move(P(48, 0, 1))                                   -- just over 8
   expect(d.act._path.tag == 'S' and st().kept_route == kept + 1, 'D: a target just over 8 blocks from the route\'s end: stock\'s re-aim')
end
print('D done')

-- E. switches, stock check, the other mod ------------------------------------------------------------------------------------------------
do
   local Off = load_action()
   apply(Off, { cfg = { chase_far_route = false } })
   expect(has('chase_far_route: NOT applied (off (mods.stonehearth_expanded_bugfix.chase_far_route = false'), 'E: switch off')
   far_chase(Off)
   expect(#routes('chase entity route') == 0, 'E off: no route search (stock)')
   local moved = load_action('\n' .. ACT_SRC)
   local fns = { moved._try_recalculate_path, moved._should_start, moved._destroy_path_finder }
   apply(moved, {})
   expect(has('chase_far_route: NOT applied (ChaseEntity is not the stock one') and has('chase_continue_path: NOT applied (')
          and moved._should_start == fns[2] and moved._destroy_path_finder == fns[3], 'E: a changed chase_entity_action.lua: both stand down')
   local A2 = load_action()
   local f2 = { A2._try_recalculate_path, A2._should_start, A2._destroy_path_finder }
   apply(A2, { other_mod = true, ace = true })
   expect(has('chase_far_route: NOT applied (another mod is installed') and has('chase_continue_path: NOT applied (another mod is installed')
          and A2._should_start == f2[2] and A2._destroy_path_finder == f2[3],
          'E: the other mod with ACE (the other mod\'s fixes family runs): both stand down, slots untouched')
   local A3 = load_action()
   local f3 = A3._should_start
   apply(A3, { other_mod = true })
   expect(has('chase_far_route: applied') and has('chase_continue_path: applied') and A3._should_start ~= f3, 'E: the other mod without ACE (no other mod twin): both applied')
   local A4 = load_action()
   apply(A4, { cfg = { chase_repath = false } })
   expect(has('chase_far_route: applied') and has('chase_continue_path: applied'), 'E: chase_repath off: both applied over stock\'s _try_recalculate_path')
   local s4 = partial_case(A4)
   expect(s4.next == 'to10,5', 'E: chase_repath off: the continue fix works alone')
end
print('E done')

-- F. walk_time on random game-like paths, and the decisions it leads to --------------------------------------------------------
do
   local Act6 = load_action()
   apply(Act6, {})
   local GP = stonehearth_expanded_bugfix._other_gameplay
   math.randomseed(20261212)
   local rnd = math.random
   local function closest(v) return math.floor(v + 0.5) end
   -- ground: one speed per column (x, z), from random patches (roads 1.2, crops 0.5, gates 0.2, ground below the 0.1
   -- floor, a non-number answer), 1 elsewhere; a spot is looked up by the block it rounds to
   local KINDS = { 1.2, 1.2, 0.5, 0.5, 0.4, 0.2, 0.05, 0, 'x' }
   local function ground(slow_at)
      local patches = {}
      for i = 1, rnd(2, 10) do
         local x0, z0 = rnd(-40, 40), rnd(-40, 40)
         patches[i] = { x0, z0, x0 + rnd(0, 12), z0 + rnd(0, 12), KINDS[rnd(1, #KINDS)] }
      end
      if slow_at then                                  -- a slow field of random size around this spot, last: on top
         local rx, rz = rnd(2, 12), rnd(2, 12)
         patches[#patches + 1] = { slow_at.x - rx, slow_at.z - rz, slow_at.x + rx, slow_at.z + rz, ({ 0.5, 0.4, 0.2 })[rnd(1, 3)] }
      end
      return function(p)
         local x, z, s = closest(p.x), closest(p.z), 1
         for _, q in ipairs(patches) do
            if x >= q[1] and x <= q[3] and z >= q[2] and z <= q[4] then s = q[5] end
         end
         return s
      end
   end
   -- the reference, exact per segment: the ground under a straight segment can only change where x or z passes a half
   -- block (the lookup rounds to the nearest block), so each segment is split at those crossings and every part is
   -- walked at the pace found at its own midpoint (seconds per block = 1 / speed; speed below 0.1 = 0.1, no number = 1)
   local function pace_here(speed, x, y, z)
      local v = tonumber(speed(P(x, y, z)))
      if v == nil then return 1 end
      return 1 / math.max(v, 0.1)
   end
   local function half_block_cuts(from, to, cuts)    -- segment fractions where one coordinate passes k + 0.5
      if from == to then return end
      for k = math.ceil(math.min(from, to) - 0.5), math.floor(math.max(from, to) - 0.5) do
         local t = (k + 0.5 - from) / (to - from)
         if t > 0 and t < 1 then cuts[#cuts + 1] = t end
      end
   end
   local function reference(pts, speed)
      local sum, seg = 0, 1
      while pts[seg + 1] do
         local p, q = pts[seg], pts[seg + 1]
         local ex, ey, ez = q.x - p.x, q.y - p.y, q.z - p.z
         local seg_len = math.sqrt(ex * ex + ey * ey + ez * ez)
         local cuts = { 0, 1 }
         half_block_cuts(p.x, q.x, cuts)
         half_block_cuts(p.z, q.z, cuts)
         table.sort(cuts)
         for j = 2, #cuts do
            local t0, t1 = cuts[j - 1], cuts[j]
            if t1 > t0 then
               local tm = (t0 + t1) / 2
               sum = sum + (t1 - t0) * seg_len * pace_here(speed, p.x + ex * tm, p.y + ey * tm, p.z + ez * tm)
            end
         end
         seg = seg + 1
      end
      return sum
   end
   -- what the engine's path finders give: one block per step, to any of the 8 columns around, up 1 or down 1 to 3
   local function steps_path(n)
      local x, y, z = rnd(-30, 30), rnd(-5, 5), rnd(-30, 30)
      local pts = { P(x, y, z) }
      for i = 1, n do
         local dx, dz = 0, 0
         while dx == 0 and dz == 0 do dx, dz = rnd(-1, 1), rnd(-1, 1) end
         local r = rnd(1, 10)
         local dy = (r <= 6 and 0) or (r <= 8 and 1) or (r == 9 and -1) or -rnd(2, 3)
         x, y, z = x + dx, y + dy, z + dz
         pts[#pts + 1] = P(x, y, z)
      end
      return pts
   end
   -- hand-made paths: straight or 45-degree steps of up to 12 blocks
   local function long_path(n)
      local DX, DZ = { 1, -1, 0, 0, 1, 1, -1, -1 }, { 0, 0, 1, -1, 1, -1, 1, -1 }
      local x, y, z = rnd(-30, 30), 0, rnd(-30, 30)
      local pts = { P(x, y, z) }
      for i = 1, n do
         local len, dir = rnd(1, 12), rnd(1, 8)
         x, y, z = x + DX[dir] * len, y + rnd(-1, 1), z + DZ[dir] * len
         pts[#pts + 1] = P(x, y, z)
      end
      return pts
   end
   local bad, worst = 0, 0
   for c = 1, 300 do
      local speed = ground()
      W.speed = speed
      local pts = (c % 4 == 0) and long_path(rnd(1, 6)) or steps_path(rnd(1, 80))
      local got, want = GP.walk_time(path('F', unpack(pts))), reference(pts, speed)
      local err = math.abs(got - want) / math.max(1, want)
      if not (err < 1e-9) then
         bad = bad + 1
         if bad <= 3 then print(string.format('  F: path %d (%d points): walk_time %.6f, reference %.6f', c, #pts, got, want)) end
      end
      if err > worst then worst = err end
   end
   expect(bad == 0, string.format('F: walk_time equals the reference on 300 random paths (%d differ, worst relative error %.2g)', bad, worst))
   -- far chases over random ground: the straight line as a direct path finder gives it, the A* route via a random spot
   local function line_pts(a, b)
      local n = math.max(math.abs(b.x - a.x), math.abs(b.z - a.z))
      local pts = { P(a.x, 0, a.z) }
      for i = 1, n do
         pts[#pts + 1] = P(closest(a.x + (b.x - a.x) * i / n), 0, closest(a.z + (b.z - a.z) * i / n))
      end
      return pts
   end
   local CHASES = 150
   local agree, took_n, kept_n, ties = 0, 0, 0, 0
   for c = 1, CHASES do
      local to = P((rnd(0, 1) == 0 and -1 or 1) * rnd(17, 40), 0, rnd(-20, 20))
      local mid = P(closest(to.x / 2), 0, closest(to.z / 2))
      local speed = ground(rnd(1, 3) > 1 and mid or nil)
      local ch = far_chase(Act6, { speed = speed, to = to })
      W.direct = function(ent, dest) return path('S', unpack(line_pts(ent.loc, rawget(dest, 'loc') or dest))) end
      local side = rnd(4, 25) * (rnd(0, 1) == 0 and -1 or 1)   -- around the middle, off to one side
      local via = P(mid.x - closest(to.z * side / 40), 0, mid.z + closest(to.x * side / 40))
      local rp = line_pts(ch.walker.loc, via)
      local tail = line_pts(via, to)
      for i = 2, #tail do rp[#rp + 1] = tail[i] end
      local want_r, want_s = reference(rp, speed), reference(line_pts(ch.walker.loc, to), speed)
      local search = routes('chase entity route')[1]
      local before = st().taken
      if search then search.cb(path('R', unpack(rp))) end
      local took = st().taken > before
      if math.abs(want_r - 0.85 * want_s) < 1e-6 * want_s then
         ties = ties + 1                                -- on the line itself: either answer is right
      elseif search and took == (want_r <= 0.85 * want_s) then
         agree = agree + 1
         if took then took_n = took_n + 1 else kept_n = kept_n + 1 end
      elseif agree + ties == c - 1 then
         print(string.format('  F: chase %d: route %.3f, straight %.3f, took %s', c, want_r, want_s, tostring(took)))
      end
   end
   expect(agree + ties == CHASES and took_n >= 10 and kept_n >= 10,
          string.format('F: %d random far chases decide as the reference: %d took the route, %d kept the straight line (%d on the line)',
                CHASES, took_n, kept_n, ties))
   W.speed = nil
   print(string.format('  F: %d chases took the route, %d kept the straight line, %d on the line', took_n, kept_n, ties))
end
print('F done')

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAILED') os.exit(1) else print('PASS') end

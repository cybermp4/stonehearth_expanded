-- Offline test for stonehearth_expanded_bugfix chase_repath (on by default, gameplay; play-test note 28; written from the stock file only).
-- Loads the REAL stock chase_entity_action.lua (stonehearth.smod 1.1.0.949) with a fake world: points, paths, a direct
-- path finder (W.direct decides), A* path finders (recorded; the test solves them), a fake follow_path mover, target
-- grid traces, and an AI thread (run inside a coroutine; ai:suspend yields, ai:resume is counted and the test resumes).
--  A. on by default; set false / a moved stock function / a bad number: not applied, stock untouched (the other mod without ACE: applied)
--  B. stock (off): the target goes round a corner (no direct path) far from the path's end: no new search, the walker
--     keeps the old path
--  C. on: the same move starts ONE background A* (a second move while it runs starts none); when it solves, the old
--     mover is stopped, the walker resumed and a new mover follows the new path; the history is cleared
--  D. on: no re-plan when the target stays within 4 blocks of the path's end, when the walker is within 2 blocks of the
--     end, or when a direct path exists (stock's own restart then)
--  E. on: at most one re-plan start per 2 s of game simulation per chase
--  F. on: destroy (stop) during a search stops it, and a late solve changes nothing; a solved path outside the leash is
--     ignored
--  G. on with a number: the distance in blocks
--  H. on (pre-beta review item 9): a search that ends without a path (exhausted), fails to start, or neither solves
--     nor exhausts within 10 s is stopped and dropped; the chase re-plans again 2 s later, and a late solve of the
--     dropped search changes nothing
-- Usage: luarun.exe <lua dll> chase_repath_test.lua <stock chase_entity_action.lua> <stonehearth_expanded_bugfix_server.lua>
local ACT_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACT_SRC, MOD_SRC = read(ACT_PATH), read(MOD_PATH)
local real_getupvalue = debug.getupvalue   -- the test's own check (I); the code under test runs without it, as in the game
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
local function path(tag, s, f)
   return { tag = tag, get_start_point = function() return s end, get_finish_point = function() return f end,
            get_distance = function() return s:distance_to(f) end, get_path_length = function() return s:distance_to(f) end,
            get_points = function() return { s, f } end }
end

local W = {}
local function reset()
   W.log, W.now, W.astars, W.movers, W.traces, W.direct, W.resumed, W.ready, W.leash_out = {}, 0, {}, {}, {}, nil, 0, 0, nil
   W.astar_fail = nil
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
               if k == 'mods.stonehearth_expanded_bugfix.chase_repath' and W.switch ~= nil then return W.switch end
               -- the other chase fixes over the same slot (chase_far_route, chase_continue_path) have their own test
               -- (chase_route_test.lua); off here, so this test sees chase_repath alone
               if k == 'mods.stonehearth_expanded_bugfix.chase_far_route' or k == 'mods.stonehearth_expanded_bugfix.chase_continue_path' then return false end
               return d
            end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end
                 return { destroy = function() end }
              end },
   check = { is_entity = function() end },
   effects = { run_effect = function() return { set_cleanup_on_finish = function(s) return s end, stop = function() end } end },
   entities = {
      get_parent = function() return ROOT end,
      get_root_entity = function() return ROOT end,
      exists_in_world = function(e) return e.valid end,
      exists = function(e) return e and e.valid end,
      get_world_grid_location = function(e) return e.loc end,
      get_world_speed = function() return 1 end,
      distance_between = function(a, b)
         local pa = a.loc or a
         local pb = b.loc or b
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
}

local function load_action() return assert(loadstring(ACT_SRC, ACT_NAME))() end
local function apply(cls, opts)
   opts = opts or {}
   W.log, W.switch = {}, opts.switch
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   radiant.mods = { load_script = function(p) if p:find('chase_entity_action', 1, true) then return cls end error('not stubbed ' .. p) end,
                    require = function() return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- a chase in progress: the walker at `at` on an A* path P1 (0,0,0) -> (9,0,0) towards a target at (10,0,0)
local function start_chase(cls, at)
   local walker = entity(1, P(0, 0, 0))
   local target = entity(2, P(10, 0, 0))
   local ai = { CURRENT = { location = P(0, 0, 0) } }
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
   expect(#W.astars == 1 and W.astars[1].name == 'chase entity', 'setup: stock A* for the first path')
   local p1 = path('P1', P(0, 0, 0), P(9, 0, 0))
   W.astars[1].cb(p1)
   expect(W.ready == 1, 'setup: ready')
   act:start(ai, walker, args)
   act:stop_thinking(ai, walker, args)
   local co = coroutine.create(function() act:run(ai, walker, args) end)
   local okc, why = coroutine.resume(co)
   expect(okc and why == 'suspended' and #W.movers == 1 and W.movers[1].path == p1, 'setup: running on P1 ' .. tostring(why))
   walker.loc = at or P(3, 0, 0)
   local trace
   for _, tr in ipairs(W.traces) do if tr.e == target then trace = tr.t end end
   local c = { walker = walker, target = target, ai = ai, act = act, co = co, p1 = p1 }
   function c.move(loc) target.loc = loc; trace.fn() end
   function c.resume() local ok2, w = coroutine.resume(co); return ok2, w end
   return c
end

-- A
do
   local D0 = load_action()
   local f0 = D0._try_recalculate_path
   apply(D0, {})
   expect(has('chase_repath: applied') and has('chase_repath: on (re-plan when the target is more than 4 blocks')
          and D0._try_recalculate_path ~= f0, 'A: applied by default')
   local Stock = load_action()
   local f = Stock._try_recalculate_path
   apply(Stock, { switch = false })
   expect(has('chase_repath: NOT applied (off (mods.stonehearth_expanded_bugfix.chase_repath = false; default true, or the distance in blocks, at least 2))') and Stock._try_recalculate_path == f, 'A: off when set false')
   apply(Stock, { switch = true, other_mod = true })
   expect(has('chase_repath: applied') and Stock._try_recalculate_path ~= f, 'A: the other mod without ACE: applied (the other mod installs its fix in ACE games only)')
   -- the switch rule of all our mods (pre-beta review 2026-11-22): 1 / "on" = on (4 blocks), "0" / "off" = off, a number
   -- below 2 other than 0 / 1 is not a value: the default (on) with one log line
   for _, v in ipairs({ '0', ' Off ' }) do
      local S = load_action(); local fs = S._try_recalculate_path
      apply(S, { switch = v })
      expect(has('chase_repath: NOT applied (off') and S._try_recalculate_path == fs, 'A: ' .. v .. ' = off')
   end
   for _, v in ipairs({ 1, 'on', '1' }) do
      local S = load_action()
      apply(S, { switch = v })
      expect(has('chase_repath: on (re-plan when the target is more than 4 blocks') and has('chase_repath: applied'), 'A: ' .. tostring(v) .. ' = on (4 blocks)')
   end
   local S15 = load_action()
   apply(S15, { switch = 1.5 })
   expect(has('setting mods.stonehearth_expanded_bugfix.chase_repath = 1.5 is not a switch value') and has('chase_repath: on (re-plan when the target is more than 4 blocks'),
         'A: 1.5 (below 2) = the default with one log line')
   local moved = assert(loadstring('\n' .. ACT_SRC, ACT_NAME))()
   local fm = moved._try_recalculate_path
   apply(moved, { switch = true })
   expect(has('is not the stock one') and moved._try_recalculate_path == fm, 'A: moved')
end
print('A ok')

-- B: stock
do
   reset()
   local c = start_chase(load_action())
   c.move(P(10, 0, 12))
   c.move(P(10, 0, 14))
   expect(#W.astars == 1 and #W.movers == 1 and not W.movers[1].stopped and W.resumed == 0, 'B: stock keeps the old path')
end
print('B ok')

local Act = load_action()
apply(Act, { switch = true })
expect(has('chase_repath: applied') and has('chase_repath: on (re-plan when the target is more than 4 blocks'), 'applied')

-- C
do
   reset()
   local c = start_chase(Act)
   c.move(P(10, 0, 12))
   expect(#W.astars == 2 and W.astars[2].name == 'chase entity repath' and W.astars[2].started and W.astars[2].dests[1] == c.target, 'C: one background A* to the target')
   expect(has('chase_repath: 1 background re-plans started'), 'C: log line')
   c.move(P(10, 0, 14))
   expect(#W.astars == 2, 'C: no second search while one runs')
   expect(not W.movers[1].stopped, 'C: the walker keeps walking meanwhile')
   local p2 = path('P2', P(3, 0, 0), P(10, 0, 13))
   W.now = 300
   expect(W.astars[2].cb(p2) == true, 'C: solved cb returns true')
   expect(W.astars[2].stopped and W.movers[1].stopped and W.resumed == 1, 'C: old mover stopped, walker resumed')
   expect(c.act._path == p2 and next(c.act._target_location_history) == nil and c.act._mover_stop_time == 300, 'C: new path, history cleared')
   local ok2, w = c.resume()
   expect(ok2 and w == 'suspended' and #W.movers == 2 and W.movers[2].path == p2 and W.movers[2].started, 'C: a new mover on the new path')
end
print('C ok')

-- D
do
   reset()
   local c = start_chase(Act)
   c.move(P(11, 0, 3))                                         -- 3.6 blocks from the end
   expect(#W.astars == 1, 'D: target near the end: no re-plan')
   reset()
   c = start_chase(Act, P(8, 0, 0))                            -- the walker 1 block from the end
   c.move(P(10, 0, 12))
   expect(#W.astars == 1, 'D: walker near the end: no re-plan')
   reset()
   c = start_chase(Act)
   W.direct = function(ent, dest) if dest == c.target then return path('D', ent.loc, P(10, 0, 11)) end end
   c.move(P(10, 0, 12))
   expect(#W.astars == 1 and W.movers[1].stopped and W.resumed == 1 and c.act._path.tag == 'D', 'D: a direct path: stock restart, no A*')
end
print('D ok')

-- E
do
   reset()
   local c = start_chase(Act)
   W.now = 1000
   c.move(P(10, 0, 12))
   expect(#W.astars == 2, 'E: first re-plan')
   W.astars[2].cb(path('P2', P(3, 0, 0), P(10, 0, 11)))
   c.resume()
   W.now = 2500                                                -- 1.5 s later
   c.move(P(30, 0, 30))
   expect(#W.astars == 2, 'E: not again within 2 s')
   W.now = 3100
   c.move(P(30, 0, 33))
   expect(#W.astars == 3, 'E: again after 2 s')
end
print('E ok')

-- F
do
   reset()
   local c = start_chase(Act)
   c.move(P(10, 0, 12))
   local pf = W.astars[2]
   c.act:stop(c.ai, c.walker, {})
   expect(pf.stopped, 'F: stop during a search stops it')
   local movers = #W.movers
   pf.cb(path('late', P(3, 0, 0), P(10, 0, 12)))
   expect(#W.movers == movers and W.resumed == 0, 'F: a late solve changes nothing')
   reset()
   c = start_chase(Act)
   c.move(P(10, 0, 12))
   W.leash_out = function(p) return p.z >= 11 end
   W.astars[2].cb(path('far', P(3, 0, 0), P(10, 0, 11)))
   expect(not W.movers[1].stopped and W.resumed == 0 and c.act._path == c.p1, 'F: outside the leash: ignored')
end
print('F ok')

-- G
do
   local Act6 = load_action()
   apply(Act6, { switch = 6 })
   expect(has('chase_repath: on (re-plan when the target is more than 6 blocks'), 'G: number mode')
   reset()
   local c = start_chase(Act6)
   c.move(P(9, 0, 5))                                          -- 5 blocks from the end
   expect(#W.astars == 1, 'G: within 6: no re-plan')
   c.move(P(9, 0, 7))                                          -- 7 blocks
   expect(#W.astars == 2, 'G: past 6: re-plan')
end
print('G ok')

-- H: searches that never solve
do
   -- H1 exhausted (the target briefly out of reach)
   reset()
   local c = start_chase(Act)
   W.now = 1000
   c.move(P(10, 0, 12))
   local pf = W.astars[2]
   expect(#W.astars == 2 and type(pf.ecb) == 'function', 'H1: the re-plan has an exhausted callback')
   W.now = 1500
   pf.ecb()
   expect(pf.stopped and rawget(c.act, '_stonehearth_expanded_repath') == nil, 'H1: exhausted: stopped and dropped')
   expect(has('chase_repath: 1 background re-plans ended without a path (1 exhausted, 0 timed out after 10 s, 0 failed to start); the chase may re-plan again after 2 s'), 'H1: log line')
   W.now = 3000                                                -- 1.5 s after the exhaust (2 s after the start)
   c.move(P(10, 0, 14))
   expect(#W.astars == 2, 'H1: not again within 2 s of the exhaust')
   W.now = 3600
   c.move(P(10, 0, 15))
   expect(#W.astars == 3 and W.astars[3].started and W.astars[3].dests[1] == c.target, 'H1: the chase re-plans again')
   pf.cb(path('late', P(3, 0, 0), P(10, 0, 12)))
   expect(not W.movers[1].stopped and W.resumed == 0 and c.act._path == c.p1, 'H1: a late solve of the dropped search changes nothing')
   W.astars[3].cb(path('P3', P(3, 0, 0), P(10, 0, 15)))
   expect(W.movers[1].stopped and W.resumed == 1 and c.act._path.tag == 'P3', 'H1: the new search switches the walker')
   W.astars[3].ecb()
   expect(rawget(c.act, '_stonehearth_expanded_repath') == nil and W.resumed == 1, 'H1: an exhaust after the solve changes nothing')

   -- H2 neither solved nor exhausted: given up after 10 s (a fresh copy: the log counts are per applied guard)
   local ActH2 = load_action()
   apply(ActH2, { switch = true })
   reset()
   c = start_chase(ActH2)
   W.now = 1000
   c.move(P(10, 0, 12))
   pf = W.astars[2]
   W.now = 10900                                               -- 9.9 s
   c.move(P(10, 0, 14))
   expect(#W.astars == 2 and not pf.stopped and rawget(c.act, '_stonehearth_expanded_repath') == pf, 'H2: still running at 9.9 s')
   W.now = 11000                                               -- 10 s
   c.move(P(10, 0, 15))
   expect(pf.stopped and rawget(c.act, '_stonehearth_expanded_repath') == nil and #W.astars == 2, 'H2: given up at 10 s, no new start in the same call')
   expect(has('(0 exhausted, 1 timed out after 10 s, 0 failed to start)'), 'H2: log line')
   W.now = 12500
   c.move(P(10, 0, 16))
   expect(#W.astars == 2, 'H2: not again within 2 s')
   W.now = 13000
   c.move(P(10, 0, 17))
   expect(#W.astars == 3 and W.astars[3].started, 'H2: the chase re-plans again')
   pf.cb(path('late', P(3, 0, 0), P(10, 0, 12)))
   expect(not W.movers[1].stopped and W.resumed == 0, 'H2: a late solve of the given-up search changes nothing')
   pf.ecb()
   expect(rawget(c.act, '_stonehearth_expanded_repath') == W.astars[3], 'H2: a late exhaust of the given-up search does not drop the new one')

   -- H3 the search fails to start
   local ActH3 = load_action()
   apply(ActH3, { switch = true })
   reset()
   c = start_chase(ActH3)
   W.now = 1000
   W.astar_fail = true
   c.move(P(10, 0, 12))
   pf = W.astars[2]
   expect(pf.stopped and rawget(c.act, '_stonehearth_expanded_repath') == nil, 'H3: failed start: stopped and dropped')
   expect(has('1 failed to start: add_destination failed (test)'), 'H3: log line with the error')
   W.now = 3000
   c.move(P(10, 0, 14))
   expect(#W.astars == 3 and W.astars[3].started, 'H3: the chase re-plans again 2 s later')
end
print('H ok')

-- I. a search's callbacks never hold its path finder: the engine keeps them in the Lua registry until the path finder's
--    destructor, so a path finder in their upvalues kept itself, the callbacks and the chase alive for good (Beta 4 heap
--    census, run 20261128_073657: bugfix_server.lua:1540 / :1546 closures + AStarPathFinder userdata ~1.7k per hour)
do
   local function holds(fn, target, depth, seen)   -- target in fn's upvalues, or in those of functions it holds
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
   local ActI = load_action()
   apply(ActI, { switch = true })
   reset()
   local c = start_chase(ActI)
   W.now = 1000
   c.move(P(10, 0, 12))
   local pf = W.astars[2]
   expect(pf ~= nil and pf.cb ~= nil and pf.ecb ~= nil, 'I: a background search with both callbacks')
   expect(not holds(pf.cb, pf, 4) and not holds(pf.ecb, pf, 4), 'I: neither callback (nor a function they hold) has the path finder as an upvalue')
   W.now = 1500
   pf.ecb()
   expect(pf.stopped and rawget(c.act, '_stonehearth_expanded_repath') == nil, 'I: exhausted: stopped, the chase lets go of it')
   -- the next search (a new number): its callbacks hold neither path finder; the first one's late callbacks do nothing
   W.now = 3600
   c.move(P(10, 0, 15))
   local pf2 = W.astars[#W.astars]
   expect(pf2 ~= pf and pf2.started and rawget(c.act, '_stonehearth_expanded_repath') == pf2, 'I: the next search')
   expect(not holds(pf2.cb, pf2, 4) and not holds(pf2.ecb, pf2, 4) and not holds(pf2.cb, pf, 4) and not holds(pf2.ecb, pf, 4), 'I: the next search\'s callbacks hold no path finder')
   pf.ecb(); pf.cb(path('late', P(3, 0, 0), P(10, 0, 12)))
   expect(rawget(c.act, '_stonehearth_expanded_repath') == pf2 and W.resumed == 0 and c.act._path == c.p1, 'I: late callbacks of the first search change nothing')
   pf2.cb(path('I2', P(3, 0, 0), P(10, 0, 15)))
   expect(pf2.stopped and rawget(c.act, '_stonehearth_expanded_repath') == nil and W.resumed == 1 and c.act._path.tag == 'I2', 'I: the next search\'s solve switches the walker and lets go of it')
end
print('I ok')
print('PASS')

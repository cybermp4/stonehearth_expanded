-- Offline test for stonehearth_expanded_ace PATCH 53 path_points_reuse (exact; opt-in until measured; docs\ai_cost.md
-- section 3 item 4). Loads the REAL radiant/modules/log.lua (fake _host), the REAL stock follow_path_action.lua with the
-- REAL Workshop ACE ace_follow_path_action.lua mixed in as ACE does (radiant.mixin: functions only), and the REAL
-- stonehearth_expanded_ace_server.lua. Fake mover (as the engine's FollowPath: get_path_points returns a new table of new
-- points on every call), pathfinder component (the stock set_current_path copy), posture, ladders, effects.
--  A. on by default; off (0): ACE's run is kept
--  B. on (1) and verify (2), for each scenario (a walk, a walk over a ladder up and down, arrived at once, a grid-location
--     callback that stops the walk, a mover abort, a mover replaced by a second run, the first mover's callback firing
--     late during the second run, log levels 0 and SPAM, every other category at the other level): the
--     current-path copies the client sees, the postures, turns, ladder queries, ai calls and log lines are the same as
--     ACE's; get_path_points: ACE once per callback, on once per mover, verify once per callback (as ACE)
--  C. verify catches a mover whose points change after it was made (a mismatch is logged); on (1) then follows the
--     points it read first (what the patch assumes: they never change)
--  D. stand-downs: the stock run (no ACE), a moved ACE file, the other mod
--  E. no leaked movers with an engine-like mover: callbacks rooted in a fake registry until the mover's __gc, as the
--     engine's FollowPath holds them (2026-11-28, docs\path_vector_leak.md). ACE's run, on (1) and verify (2): after the
--     stock stop and a full collect every mover is gone; same calls as ACE; the mover census (switch, off by default)
--     counts 0 alive. The first PATCH 53 (a strong mover upvalue) failed E: "1 of 1 movers never collected"
-- Usage: luarun.exe <lua dll> path_points_reuse_test.lua <log.lua> <stock follow_path_action.lua>
--        <ACE ace_follow_path_action.lua> <stonehearth_expanded_ace_server.lua>
local LOG_PATH, FPA_PATH, ACE_PATH, MOD_PATH = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local LOG_SRC, FPA_SRC, ACE_SRC, MOD_SRC = read(LOG_PATH), read(FPA_PATH), read(ACE_PATH), read(MOD_PATH)
local getinfo = debug.getinfo
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
-- The game's loadstring (stonehearthd 0xC68890): bytecode is refused, and it calls luaL_loadstring, so a chunk name
-- given as the second argument is DROPPED (the chunk's source is its text). The first version of this test used the
-- standard loadstring, which keeps the name; in game the patch then stood down ("category c.follow_path", verify run
-- 2026-11-22). The test loads the real files under their engine names with LOADSTRING; the code under test only sees
-- the game's version.
local LOADSTRING = loadstring
_G.loadstring = function(s)
   if type(s) == 'string' and s:sub(1, 1) == '\27' then return nil, 'Loading lua byte code not supported.' end
   return LOADSTRING(s)
end

local W = { level = 0, cat_levels = {}, lines = {}, trace = {}, gets = 0, modlog = {} }
local function T(s) W.trace[#W.trace + 1] = s end
_G.__get_current_module_name = function(depth)   -- radiant/lib/env.lua's, line for line
   local info = getinfo(depth, 'S')
   if not info.source or info.source:sub(1, 1) ~= '@' then return nil end
   return info.source:match('@([^/\\]*)')
end
-- level per category: W.cat_levels first (B gives every category but ACE's the other level), else W.level
_G._host = { get_log_level = function(_, cat) local l = W.cat_levels[cat]; if l ~= nil then return l end return W.level end,
             log = function(_, cat, level, text) W.lines[#W.lines + 1] = cat .. '|' .. level .. '|' .. text end }
local P3 = {}
P3.__index = P3
local function pt(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__add = function(a, b) return pt(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__tostring = function(p) return string.format('(%d,%d,%d)', p.x, p.y, p.z) end
function P3:scaled(s) return pt(self.x * s, self.y * s, self.z * s) end
local function key(p) return p and tostring(p) or 'nil' end
local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls) return setmetatable({}, cls) end }) end
local ROOT = { name = 'root' }
local LADDERS = {}                                                   -- 'x,z' -> normal
local MOVERS = {}
-- the engine's FollowPath: get_path_points makes a new table of new points on every call
local FollowPath = setmetatable({}, { __call = function(_, entity, speed, path)
   local m = { path = path, index = path.start_index or 2, stop_i = #path.points, entity = entity, speed = speed }
   MOVERS[#MOVERS + 1] = m
   function m:set_stop_distance(d) T('stop_distance ' .. tostring(d)); return self end
   function m:set_arrived_cb(f) self.arrived = f; return self end
   function m:set_aborted_cb(f) self.aborted = f; return self end
   function m:set_unstick_cb(f) self.unstick = f; return self end
   function m:set_pursuing_changed_cb(f) self.pursuing = f; return self end
   function m:set_speed(s) T('speed ' .. s) end
   function m:start() T('mover start'); if path.at_once then self.arrived() end; return self end
   function m:stop() T('mover stop') end
   function m:get_path_points()
      W.gets = W.gets + 1
      local out = {}
      for i, p in ipairs(self.path.points) do out[i] = pt(p.x, p.y, p.z) end
      if self.path.drift and W.gets > 3 then out[#out] = pt(99, 99, 99) end   -- C: points that change (never in game)
      return out
   end
   function m:get_current_path_index() return self.index end
   function m:get_stop_index() return self.stop_i end
   return m
end })
local build_util = { rotation_to_normal = function(r) return pt(0, 0, 1) end,
                     normal_to_rotation = function(n) return n.x * 90 + n.z * 180 end }
local function path(points, extra)
   local p = { points = points }
   for k, v in pairs(extra or {}) do p[k] = v end
   function p:is_empty() return #self.points == 0 end
   return setmetatable(p, { __tostring = function() return '[path ' .. #points .. ']' end })
end
_G.class = class
_G._radiant = { sim = { Path = {} }, csg = { Point3 = pt, Cube3 = {}, construct_cube3 = function(a, b) return { min = a, max = b } end } }
_G.radiant = {
   class = class,
   mixin = function(cls, mixin) for k, v in pairs(mixin) do if type(v) == 'function' then cls[k] = v end end end,
   util = { get_config = function(_, d) return d end, get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and (ev == 'radiant:required_loaded' or ev == 'stonehearth_ace:server:required_loaded') then W.required_loaded = function() b(a) end end
                 if obj ~= radiant then T('listen ' .. ev) end
                 return { destroy = function() T('unlisten ' .. ev) end } end },
   entities = {
      exists_in_world = function() return true end,
      get_parent = function() return ROOT end,
      get_root_entity = function() return ROOT end,
      get_world_speed = function() return 3 end,
      get_posture = function() return 'stonehearth:walk' end,
      turn_to = function(e, deg) T('turn_to ' .. deg) end,
      trace_grid_location = function(e) local tr = {}; function tr:on_changed(f) W.grid_cb = f; return self end
                                         function tr:push_object_state() return self end; function tr:destroy() T('grid trace destroy') end; return tr end,
   },
   terrain = { get_entities_in_cube = function(cube)
      local a, b = cube.min, cube.max
      local n = LADDERS[a.x .. ',' .. a.z]
      T('ladder query ' .. key(a) .. '-' .. key(b))
      if n then return { [1] = { get_component = function(_, c) if c == 'stonehearth:ladder' then return { get_normal = function() return n end } end end } } end
      return {} end },
   effects = { run_effect = function(e, name) T('effect ' .. name); return { set_cleanup_on_finish = function(s) return s end, stop = function() T('effect stop') end } end },
}
_G.stonehearth = { ai = { NIL = {} }, physics = { unstick_entity = function() T('unstick') end } }
local function new_log()
   local Log = assert(LOADSTRING(LOG_SRC, '@radiant/modules/log.lua'))()
   radiant.log = setmetatable({ write_ = function(_, _, f, ...) W.modlog[#W.modlog + 1] = string.format(f, ...) end }, { __index = Log })
end
local real_require = require
local function load_fpa(with_ace, ace_src)
   _G.require = function(p)
      if p == 'lib.build_util' or p == 'stonehearth.lib.build_util' then return build_util end
      if p == 'ai.lib.follow_path' or p == 'stonehearth.ai.lib.follow_path' then return W.FP or FollowPath end
      return real_require(p) end
   local FPA = assert(LOADSTRING(FPA_SRC, '@stonehearth/ai/actions/follow_path_action.lua'))()
   if with_ace then radiant.mixin(FPA, assert(LOADSTRING(ace_src or ACE_SRC, '@stonehearth_ace/monkey_patches/ace_follow_path_action.lua'))()) end
   _G.require = real_require
   return FPA
end
local function apply(FPA, cfg, other_mod)
   W.modlog, W.cfg = {}, cfg or {}
   _G.aoc = other_mod and {} or nil
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { load_script = function(p) if p == 'stonehearth/ai/actions/follow_path_action.lua' then return FPA end error('not stubbed ' .. tostring(p)) end,
                    require = function(p)
                       if p == 'stonehearth.lib.build_util' then return build_util end
                       if p == 'stonehearth.ai.lib.follow_path' then return W.FP or FollowPath end
                       return nil end }
   assert(LOADSTRING(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.modlog) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.modlog, ' / '), 2) end end

-- an entity with the stock pathfinder component's set_current_path (a copy of points index..stop) and a posture component
local function make_entity()
   local e = { name = 'worker' }
   local pf = {}
   function pf:set_current_path(points, index, stop_index)
      if points then
         local keep = {}
         for i = index, stop_index do keep[#keep + 1] = key(points[i]) end
         T('current_path ' .. table.concat(keep, ' '))
      else
         T('current_path nil')
      end
      return self
   end
   function pf:set_mover(m) T('set_mover ' .. tostring(m ~= nil)); return self end
   local posture = { set_posture = function(_, p) T('set_posture ' .. p) end, unset_posture = function(_, p) T('unset_posture ' .. p) end }
   e.comps = { ['stonehearth:pathfinder'] = pf, ['stonehearth:posture'] = posture }
   function e:add_component(n) return self.comps[n] end
   function e:get_component(n) return self.comps[n] end
   function e:is_valid() return true end
   return e
end
-- run one follow_path: the fake ai's suspend walks the mover (index 2 .. stop), each step a pursuing-changed callback
local function walk(FPA, p, opts)
   opts = opts or {}
   W.trace, W.lines, W.gets, W.grid_cb, MOVERS, W.stale_done = {}, {}, 0, nil, {}, false
   local entity = make_entity()
   local a = FPA()
   local ai = {}
   function ai:suspend(why)
      T('suspend ' .. why)
      local m = MOVERS[#MOVERS]
      if opts.stale and #MOVERS >= 2 and not W.stale_done then   -- the first mover's callback fires late, in the second run
         W.stale_done = true
         T('stale callback')
         MOVERS[1].pursuing()
      end
      for i = m.index + 1, m.stop_i do
         m.index = i
         m.pursuing()
         if opts.grid_stop and i == opts.grid_stop then if W.grid_cb() then end; return end
         if opts.abort_at and i == opts.abort_at then local ok, err = pcall(m.aborted, 'blocked'); T('abort ' .. tostring(err):gsub('^.-:%d+: ', '')); return end
      end
      m.arrived()
   end
   function ai:resume(why) T('resume ' .. why) end
   function ai:abort(why) error('abort: ' .. why) end
   function ai:set_debug_progress() end
   a._entity = entity
   a:start(ai, entity, {})
   local args = { path = p, stop_distance = 0 }
   if opts.grid_stop then args.grid_location_changed_cb = function() return true end end
   local ok, err = pcall(a.run, a, ai, entity, args)
   if not ok then T('ERROR ' .. tostring(err):gsub('^.-:%d+: ', '')) end
   if opts.second then                                              -- the same action runs again with a new mover
      a._entity = entity
      a:start(ai, entity, {})
      ok, err = pcall(a.run, a, ai, entity, { path = opts.second, stop_distance = 0 })
      if not ok then T('ERROR2 ' .. tostring(err):gsub('^.-:%d+: ', '')) end
   end
   return table.concat(W.trace, '\n'), table.concat(W.lines, '\n'), W.gets
end

local function line(n, z) local t = {} for i = 1, n do t[i] = pt(i, 10, z or 0) end return t end
local ladder_pts = { pt(1, 10, 5), pt(2, 10, 5), pt(2, 11, 5), pt(2, 12, 5), pt(3, 12, 5), pt(3, 11, 5), pt(4, 11, 5) }
LADDERS['2,5'] = pt(1, 0, 0)
LADDERS['3,5'] = pt(0, 0, -1)
local SCEN = {
   { 'walk', function() return path(line(12)) end },
   { 'ladder', function() return path(ladder_pts) end },
   { 'at_once', function() return path(line(1), { at_once = true, start_index = 1 }) end, },
   { 'grid_stop', function() return path(line(8)) end, { grid_stop = 5 } },
   { 'abort', function() return path(line(9)) end, { abort_at = 4 } },
   { 'second_mover', function() return path(line(6)) end, { second = path(line(7, 3)) } },
   { 'stale_callback', function() return path(line(6)) end, { second = path(line(7, 3)), stale = true } },
   { 'empty', function() return path({}) end },
}

-- A: on by default; off with 0
do
   new_log()
   local Fd = load_fpa(true)
   local rd = Fd.run
   apply(Fd, {})
   expect(has('path_points_reuse: applied') and Fd.run ~= rd, 'A: applied by default')
   new_log()
   local F0 = load_fpa(true)
   local r0 = F0.run
   apply(F0, { ['mods.stonehearth.stonehearth_expanded_path_points_reuse'] = 0 })
   expect(has('path_points_reuse: NOT applied (off (mods.stonehearth.stonehearth_expanded_path_points_reuse = 0; default 1; 2 = verify))') and F0.run == r0, 'A: off with 0')
end
print('A ok')

-- B: on / verify vs ACE, levels 0 and SPAM
for _, level in ipairs({ 0, 9 }) do
   for _, mode in ipairs({ 1, 2 }) do
      W.level = level
      -- the categories a wrongly made logger would have get the other level: its log lines would then differ from ACE's
      W.cat_levels = { ['stonehearth_expanded_ace.follow_path'] = 9 - level, ['c.follow_path'] = 9 - level }
      new_log()
      local FA = load_fpa(true)                                     -- ACE's run
      new_log()
      local FP = load_fpa(true)
      apply(FP, { ['mods.stonehearth.stonehearth_expanded_path_points_reuse'] = mode })
      expect(has('path_points_reuse: applied') and FP.run ~= FA.run, 'B: applied (mode ' .. mode .. ')')
      for _, s in ipairs(SCEN) do
         local name, mk, opts = s[1], s[2], s[3]
         local ta, la, ga = walk(FA, mk(), opts)
         local tp, lp, gp = walk(FP, mk(), opts)
         local tag = string.format('B level %d mode %d %s', level, mode, name)
         expect(ta == tp, tag .. ': same calls\n--- ACE\n' .. ta .. '\n--- patched\n' .. tp)
         expect(la == lp, tag .. ': same log lines\n--- ACE\n' .. la .. '\n--- patched\n' .. lp)
         local movers = (opts and opts.second) and 2 or 1
         if name == 'stale_callback' then movers = 3 end   -- the late callback reads the second mover's points again (its cache is the first mover's)
         if name == 'empty' or name == 'at_once' then movers = 0 end   -- no step callback at all (an empty path; arrived at once)
         if mode == 1 then
            expect(gp == movers, string.format('%s: get_path_points %d times (ACE %d), expected once per mover (%d)', tag, gp, ga, movers))
         else
            expect(gp == ga, string.format('%s: verify reads them on every step, as ACE (%d, ACE %d)', tag, gp, ga))
         end
         if name == 'walk' then expect(ga == 11, tag .. ': ACE reads them on every step (' .. ga .. ')') end
         if name == 'ladder' then expect(ta:find('set_posture stonehearth:climb_ladder_up', 1, true) and ta:find('set_posture stonehearth:climb_ladder_down', 1, true) and ta:find('turn_to', 1, true), tag .. ': the ladder postures and turns are exercised') end
         if name == 'walk' and level == 9 then expect(la:find('stonehearth_ace.follow_path|8|following path', 1, true), tag .. ': the ACE log lines (category stonehearth_ace.follow_path) are exercised: ' .. la) end
      end
      local st = stonehearth_expanded_ace._path_points_reuse
      if mode == 2 then expect(st.checked > 0 and st.differ == 0, 'B verify: steps checked, none differ') end
      print(string.format('B level %d mode %d ok (%d scenarios)', level, mode, #SCEN))
   end
end
expect(has('path_points_reuse: patched code is running'), 'B: first-run line')

-- C: verify catches changing points
do
   W.level, W.cat_levels = 0, {}
   new_log()
   local FV = load_fpa(true)
   apply(FV, { ['mods.stonehearth.stonehearth_expanded_path_points_reuse'] = 2 })
   W.modlog = {}
   walk(FV, path(line(8), { drift = true }))
   local st = stonehearth_expanded_ace._path_points_reuse
   expect(st.differ > 0 and has("path_points_reuse VERIFY: a mover's path points changed after it was made"), 'C: verify logs a change (' .. st.differ .. ')')
end
print('C ok')

-- D: stand-downs
do
   new_log()
   local Fs = load_fpa(false)
   local rs = Fs.run
   apply(Fs, { ['mods.stonehearth.stonehearth_expanded_path_points_reuse'] = 1 })
   expect(has("path_points_reuse: NOT applied (FollowPathAction:run is not ACE 0.9.6.21b's") and Fs.run == rs, 'D: stock run (no ACE) -> not applied')
   new_log()
   local Fm = load_fpa(true, '\n' .. ACE_SRC)
   local rm = Fm.run
   apply(Fm, { ['mods.stonehearth.stonehearth_expanded_path_points_reuse'] = 1 })
   expect(has("path_points_reuse: NOT applied (FollowPathAction:run is not ACE 0.9.6.21b's") and Fm.run == rm, 'D: moved ACE file -> not applied')
   new_log()
   local Fa = load_fpa(true)
   local ra = Fa.run
   apply(Fa, { ['mods.stonehearth.stonehearth_expanded_path_points_reuse'] = 1 }, true)
   expect(has('path_points_reuse: NOT applied (another mod is installed)') and Fa.run == ra, 'D: the other mod -> not applied')
end
print('D ok')

-- E: no leaked movers, with an engine-like mover (2026-11-28, docs\path_vector_leak.md). The engine's FollowPath holds
-- its four callbacks as luabind::object, i.e. Lua REGISTRY refs (FollowPath+0x70..+0xA0, released only by ~FollowPath),
-- and the Lua userdata holds the shared_ptr<FollowPath>. A callback that can reach the mover therefore keeps it alive
-- for ever: the registry is a root the collector cannot see through. The fake above stores the callbacks in a plain Lua
-- field, which the collector can see, so it never showed that. Model here:
--   - the mover is a newproxy userdata;
--   - its callbacks sit in the strong REGISTRY[id] until the proxy's __gc;
--   - its state is keyed by id, so nothing in the harness holds the userdata.
-- After run (and a second run that replaces the mover), the stock stop and two full collects, every mover's __gc must
-- have run. The first PATCH 53 (a strong points_mover upvalue in the pursuing callback) fails this; ACE's run passes.
local REGISTRY, ESTATE, GCED, EMOVERS = {}, {}, {}, {}
local next_mover_id = 0
local EngineFollowPath = setmetatable({}, { __call = function(_, entity, speed, p)
   next_mover_id = next_mover_id + 1
   local id = next_mover_id
   local ud = newproxy(true)
   local mt = getmetatable(ud)
   REGISTRY[id] = {}
   ESTATE[id] = { path = p, index = p.start_index or 2, stop_i = #p.points }
   EMOVERS[#EMOVERS + 1] = id
   local m = {}                                                     -- (methods close over id and p, never over ud)
   function m.set_stop_distance(self, d) T('stop_distance ' .. tostring(d)); return self end
   function m.set_arrived_cb(self, f) REGISTRY[id].arrived = f; return self end
   function m.set_aborted_cb(self, f) REGISTRY[id].aborted = f; return self end
   function m.set_unstick_cb(self, f) REGISTRY[id].unstick = f; return self end
   function m.set_pursuing_changed_cb(self, f) REGISTRY[id].pursuing = f; return self end
   function m.set_speed(self, s) T('speed ' .. s) end
   function m.start(self) T('mover start'); if p.at_once then REGISTRY[id].arrived() end; return self end
   function m.stop(self) T('mover stop') end
   function m.get_path_points(self)
      W.gets = W.gets + 1
      local out = {}
      for i, q in ipairs(ESTATE[id].path.points) do out[i] = pt(q.x, q.y, q.z) end
      return out
   end
   function m.get_current_path_index(self) return ESTATE[id].index end
   function m.get_stop_index(self) return ESTATE[id].stop_i end
   mt.__index = m
   mt.__gc = function() REGISTRY[id] = nil; GCED[id] = true end    -- ~FollowPath: the registry refs go
   return ud
end })
-- one action run (two with opts.second), then the stock stop, as the AI does when the action ends
local function walk_engine(FPA, p, opts)
   opts = opts or {}
   W.trace, W.lines, W.gets, W.grid_cb, EMOVERS = {}, {}, 0, nil, {}
   local entity = make_entity()
   local a = FPA()
   local ai = {}
   function ai:suspend(why)
      T('suspend ' .. why)
      local id = EMOVERS[#EMOVERS]
      local st, cb = ESTATE[id], REGISTRY[id]
      for i = st.index + 1, st.stop_i do
         st.index = i
         cb.pursuing()
         if opts.grid_stop and i == opts.grid_stop then W.grid_cb(); return end
         if opts.abort_at and i == opts.abort_at then local ok, err = pcall(cb.aborted, 'blocked'); T('abort ' .. tostring(err):gsub('^.-:%d+: ', '')); return end
      end
      cb.arrived()
   end
   function ai:resume(why) T('resume ' .. why) end
   function ai:abort(why) error('abort: ' .. why) end
   function ai:set_debug_progress() end
   a._entity = entity
   a:start(ai, entity, {})
   local args = { path = p, stop_distance = 0 }
   if opts.grid_stop then args.grid_location_changed_cb = function() return true end end
   local ok, err = pcall(a.run, a, ai, entity, args)
   if not ok then T('ERROR ' .. tostring(err):gsub('^.-:%d+: ', '')) end
   if opts.second then
      a._entity = entity
      a:start(ai, entity, {})
      ok, err = pcall(a.run, a, ai, entity, { path = opts.second, stop_distance = 0 })
      if not ok then T('ERROR2 ' .. tostring(err):gsub('^.-:%d+: ', '')) end
   end
   ok, err = pcall(a.stop, a, ai, entity, args)
   if not ok then T('STOP ERROR ' .. tostring(err):gsub('^.-:%d+: ', '')) end
   local ids = {}
   for i, id in ipairs(EMOVERS) do ids[i] = id end
   return table.concat(W.trace, '\n'), ids
end
local function leaked(ids)
   collectgarbage('collect'); collectgarbage('collect')
   local n = 0
   for _, id in ipairs(ids) do if not GCED[id] then n = n + 1 end end
   return n
end
local ESCEN = {
   { 'walk', function() return path(line(12)) end },
   { 'ladder', function() return path(ladder_pts) end },
   { 'at_once', function() return path(line(1), { at_once = true, start_index = 1 }) end },
   { 'grid_stop', function() return path(line(8)) end, { grid_stop = 5 } },
   { 'abort', function() return path(line(9)) end, { abort_at = 4 } },
   { 'second_mover', function() return path(line(6)) end, { second = path(line(7, 3)) } },
}
do
   W.level, W.cat_levels = 0, {}
   W.FP = EngineFollowPath
   new_log()
   local FA = load_fpa(true)                                        -- ACE's run: its movers must be collected
   for _, s in ipairs(ESCEN) do
      local _, ids = walk_engine(FA, s[2](), s[3])
      local n = leaked(ids)
      expect(#ids > 0 and n == 0, string.format('E ACE %s: %d of %d movers not collected (the harness itself leaks)', s[1], n, #ids))
   end
   for _, mode in ipairs({ 1, 2 }) do
      new_log()
      local FA2 = load_fpa(true)
      new_log()
      local FP = load_fpa(true)
      apply(FP, { ['mods.stonehearth.stonehearth_expanded_path_points_reuse'] = mode, ['mods.stonehearth.stonehearth_expanded_mover_census'] = 1 })
      expect(has('path_points_reuse: applied') and FP.run ~= FA2.run, 'E: applied (mode ' .. mode .. ')')
      local made = 0
      for _, s in ipairs(ESCEN) do
         local ta = walk_engine(FA2, s[2](), s[3])
         local tp, ids = walk_engine(FP, s[2](), s[3])
         made = made + #ids
         local tag = string.format('E mode %d %s', mode, s[1])
         expect(ta == tp, tag .. ': same calls as ACE\n--- ACE\n' .. ta .. '\n--- patched\n' .. tp)
         local n = leaked(ids)
         expect(n == 0, string.format('%s: %d of %d movers never collected (a callback the engine roots keeps them alive)', tag, n, #ids))
      end
      local census = stonehearth_expanded_ace._mover_census
      expect(census ~= nil, 'E: mover census on (mods.stonehearth.stonehearth_expanded_mover_census = 1)')
      local live, total = census()
      expect(live == 0 and total == made, string.format('E mode %d: census %d alive of %d made (expected 0 of %d)', mode, live, total, made))
      print(string.format('E mode %d ok (%d scenarios, %d movers, all collected)', mode, #ESCEN, made))
   end
   new_log()
   local FN = load_fpa(true)
   apply(FN, {})                                                    -- census off by default
   expect(stonehearth_expanded_ace._mover_census == nil, 'E: mover census off by default')
   W.FP = nil
end
print('E ok')
print('PASS')

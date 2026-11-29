-- Offline test for mods\stonehearth_expanded_buildprobe v5 (path outcomes): the REAL stock find_path_to_reachable_entity.lua and
-- chunk_permits.lua, a stub pathfinder component (the probe wraps its find_path_to_entity) and stub builder actions.
-- Each builder is offered a chunk and its path search ends one way; the minute line must count:
--   solved 1 | exhausted: no standing spot 1, under 0.1 s 1, farther than 48 cells 1, other 1 | failsafe 1 |
--   stopped 1 | piece gone 1 ; a path search by a non-builder is not counted. Debug lib stripped as in the game.
-- Usage: luarun.exe <lua dll> buildprobe_path_test.lua <stock chunk_permits.lua> <stock find_path_to_reachable_entity.lua>
--        <stonehearth_expanded_buildprobe_server.lua>
local CP_PATH, FPRE_PATH, PROBE_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local LOG, LISTEN, LOOP, INTERVALS = {}, {}, {}, {}
local CLOCK = 100
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam' }) do nolog[k] = function() return nolog end end
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) LOG[#LOG + 1] = m end },
   get_realtime = function() return CLOCK end,
   size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
   empty = function(t) return next(t) == nil end,
   events = { listen = function(o, ev, a, b) if o == radiant then LISTEN[ev] = b or a end; return { destroy = function() end } end,
              listen_once = function(o, ev, self_, fn) o._pre = o._pre or {}; local r = { fn = fn, self_ = self_, alive = true }
                 o._pre[#o._pre + 1] = r; return { destroy = function() r.alive = false end } end,
              trigger_async = function() end, trigger_lease_released = function() end },
   on_game_loop_once = function(_, fn) LOOP[#LOOP + 1] = fn end,
   set_realtime_interval = function(_, ms, fn) INTERVALS[#INTERVALS + 1] = fn; return { destroy = function() end } end,
   set_realtime_timer = function() return { destroy = function() end } end,
   util = { get_global_config = function(_, d) return d end },
   entities = { local_to_world = function(region) return region end, get_world_grid_location = function(e) return e.loc end,
                exists = function(e) return e ~= nil and e.alive end },
}
_G._radiant = { sim = { Path = {} }, om = { Entity = {} }, csg = { Point3 = {}, Color4 = {} } }
_G.stonehearth = { constants = { construction = { NO_MATERIAL = 'no_material' } }, calendar = { get_elapsed_time = function() return 5 end } }

local function P(x, y, z) return { x = x, y = y, z = z } end
local function action(name)
   local c = class()
   c.name = name
   for _, m in ipairs({ 'start_thinking', 'start', 'stop', 'on_reject', 'stop_thinking' }) do c[m] = function() end end
   return c
end
local Fab, Sel, Wait, Permit = action('fabricate chunk'), action('select'), action('wait'), action('permit')
local FPRE = assert(loadstring(read(FPRE_PATH), '@stonehearth/ai/actions/find_path_to_reachable_entity.lua'))()
local CP = assert(loadstring(read(CP_PATH), '@stonehearth/components/building2/plan/chunk_permits.lua'))()
-- stub pathfinder component: remembers each search's callbacks
local PFC = class()
local SEARCHES = {}
function PFC:find_path_to_entity(location, item, solved_cb, exhausted_cb, managed)
   local s = { item = item, solved = solved_cb, exhausted = exhausted_cb, alive = true }
   SEARCHES[#SEARCHES + 1] = s
   return { destroy = function() s.alive = false end }
end
radiant.mods = {
   load_script = function(uri)
      local m = { ['stonehearth:actions:fabricate_chunk'] = Fab, ['stonehearth:actions:select_material_from_chunk'] = Sel,
                  ['stonehearth_ace:actions:fabrication:wait_for_building_material_banked'] = Wait,
                  ['stonehearth:actions:find_path_to_reachable_entity'] = FPRE, ['stonehearth:actions:get_chunk_work_permit'] = Permit }
      return assert(m[uri], 'not stubbed')
   end,
   require = function(p)
      if p:find('chunk_permits', 1, true) then return CP end
      if p:find('pathfinder_component', 1, true) then return PFC end
      return nil
   end,
}
assert(loadstring(read(PROBE_PATH), '@stonehearth_expanded_buildprobe_server.lua'))()
LISTEN['radiant:required_loaded']()
for _, fn in ipairs(LOOP) do fn() end
local installed
for _, l in ipairs(LOG) do if l:find('installed', 1, true) then installed = l end end
assert(installed and installed:find('path_outcomes=1', 1, true), 'not installed: ' .. tostring(installed))

local building = { is_valid = function() return true end, get_component = function(_, n)
   if n == 'stonehearth:build2:building' then return { has_banked_resource = function() return true end } end end }
local function entity(id, comps, loc)
   local e = { id = id, comps = comps or {}, loc = loc, alive = true }
   function e:get_id() return self.id end
   function e:is_valid() return self.alive end
   function e:get(n) return self.comps[n] end
   function e:get_component(n) return self.comps[n] end
   function e:add_component(n)
      if n == 'stonehearth:pathfinder' then self._pfc = self._pfc or PFC(); return self._pfc end
   end
   return e
end
local function chunk(id, x)
   local e = entity(id)
   local adj = { area = 12 }
   adj.get_area = function() return adj.area end
   adj.get_bounds = function() return { min = P(x, 0, 0), max = P(x + 2, 1, 2) } end
   e.comps['destination'] = { get_adjacent = function() return { get = function() return adj end } end }
   e.comps['stonehearth:build2:chunk'] = { _sv = { _remaining_l = { get_area = function() return 10 end } } }
   e.adj = adj
   return e
end
local IDLE_AI = { get_status_text_key = function() return 'stonehearth:ai.actions.status_text.idle' end }
local function ai_for(b) return { CURRENT = { location = b.loc }, unprotect_argument = function() end, protect_argument = function() end,
   set_think_output = function() end, reject = function() end } end

local function start_path(b, ch)                         -- builder b: piece offered, material banked, path search started
   local fab = Fab()
   fab:start_thinking(nil, b, {})
   Sel():start_thinking(nil, b, { chunk = ch })
   Wait():start_thinking(nil, b, { building = building, material = 'stone' })
   local a = FPRE()
   local ai = ai_for(b)
   a:start_thinking(ai, b, { destination = ch })
   return a, ai, SEARCHES[#SEARCHES]
end

local n = 0
local function nb() n = n + 1; return entity(n, { ['stonehearth:ai'] = IDLE_AI }, P(0, 0, 0)) end
-- 1 solved after 0.5 s
local a1, ai1, s1 = start_path(nb(), chunk(101, 5)); CLOCK = CLOCK + 0.5
s1.solved({ get_start_point = function() return P(0, 0, 0) end })
-- 2 exhausted, no standing spot left
local c2 = chunk(102, 5); local a2, ai2, s2 = start_path(nb(), c2); CLOCK = CLOCK + 1; c2.adj.area = 0; s2.exhausted()
-- 3 exhausted at once
local a3, ai3, s3 = start_path(nb(), chunk(103, 5)); s3.exhausted()
-- 4 exhausted after 1 s, far away
local a4, ai4, s4 = start_path(nb(), chunk(104, 60)); CLOCK = CLOCK + 1; s4.exhausted()
-- 5 exhausted after 1 s, near
local a5, ai5, s5 = start_path(nb(), chunk(105, 5)); CLOCK = CLOCK + 1; s5.exhausted()
-- 6 cut by the failsafe: stop_thinking 5 s after the chunk was found
local a6, ai6, s6 = start_path(nb(), chunk(106, 5)); CLOCK = CLOCK + 5; a6:stop_thinking(ai6, nil, {})
-- 7 stopped after 1 s
local a7, ai7, s7 = start_path(nb(), chunk(107, 5)); CLOCK = CLOCK + 1; a7:stop_thinking(ai7, nil, {})
-- 8 piece gone while searching
local c8 = chunk(108, 5); local a8, ai8, s8 = start_path(nb(), c8); CLOCK = CLOCK + 0.25
for _, r in ipairs(c8._pre or {}) do if r.alive then r.fn(r.self_) end end
-- 9 a non-builder's path search (no chunk offered first): not counted
local other = entity(99, { ['stonehearth:ai'] = IDLE_AI }, P(0, 0, 0))
local a9 = FPRE(); local ai9 = ai_for(other); a9:start_thinking(ai9, other, { destination = chunk(109, 5) }); a9:stop_thinking(ai9, nil, {})

for i = 1, 6 do INTERVALS[1]() end                           -- one minute of snapshots
local line
for _, l in ipairs(LOG) do
   if l:find('path outcomes', 1, true) then line = l end
   assert(not l:find('failed', 1, true) and not l:find('probe error', 1, true), 'probe error: ' .. l)
end
print(line)
assert(line, 'no path outcomes line')
local want = { 'solved 1 (avg 0.50s', 'no standing spot left 1 (avg 1.00s', 'under 0.1 s 1 (avg 0.00s', 'farther than 48 cells 1 (avg 1.00s',
               'other 1 (avg 1.00s', 'cut by the 5 s failsafe 1 (avg 5.00s', 'stopped otherwise 1 (avg 1.00s', 'piece gone 1 (avg 0.25s',
               '| other 0' }
for _, w in ipairs(want) do assert(line:find(w, 1, true), 'missing "' .. w .. '" in: ' .. line) end
print('PASS')

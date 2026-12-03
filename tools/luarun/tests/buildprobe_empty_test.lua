-- Offline test for mods\stonehearth_expanded_buildprobe v4 ("free pieces nobody works on"): loads the probe with stub builder actions
-- and the REAL stock chunk_permits.lua, drives builders through the chain, and checks the snapshot's 'empty:' line:
--   chunk A: offered, material not banked, failsafe reject at the material wait -> no_material
--   chunk B: offered, material banked, path started, reject at the path step     -> no_path
--   chunk C: offered, path, permit granted, started                              -> worked_recently
--   chunk D: never offered                                                       -> not_offered (material banked)
--   chunk E: never offered, its material not banked                              -> not_offered (none banked)
--   idle builders at find_chunk: one searching (_chunk_if set), one waiting ACE's retry, one not thinking
-- The debug library is stripped to what the game's sandbox keeps (check_sandbox.lua).
-- Usage: luarun.exe <lua dll> buildprobe_empty_test.lua <stock chunk_permits.lua> <stonehearth_expanded_buildprobe_server.lua>
local CP_PATH, PROBE_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local LOG, LISTEN, LOOP, INTERVALS = {}, {}, {}, {}
local CLOCK = 100
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
_G.radiant = {
   class = class,
   log = { create_logger = function() local l = {}; local f = function() return l end; l.info, l.debug, l.detail, l.spam = f, f, f, f; return l end,
           write_ = function(_, _, m) LOG[#LOG + 1] = m end },
   get_realtime = function() return CLOCK end,
   size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
   empty = function(t) return next(t) == nil end,
   events = { listen = function(o, ev, a, b) if o == radiant then LISTEN[ev] = b or a end; return { destroy = function() end } end,
              trigger_async = function() end, trigger_lease_released = function() end },
   on_game_loop_once = function(_, fn) LOOP[#LOOP + 1] = fn end,
   set_realtime_interval = function(_, ms, fn) INTERVALS[#INTERVALS + 1] = fn; return { destroy = function() end } end,
   set_realtime_timer = function() return { destroy = function() end } end,
   util = { get_global_config = function(_, d) return d end },
   entities = {
      local_to_world = function(region, entity) return region end,
      get_world_grid_location = function(e) return e.loc end,
   },
}
_G.stonehearth = { constants = { construction = { NO_MATERIAL = 'no_material' } }, calendar = { get_elapsed_time = function() return 5 end } }

local function P(x, y, z) return { x = x, y = y, z = z } end
local function region(area, box) return { get_area = function() return area end, get_bounds = function() return box end, empty = function() return area == 0 end } end

-- stub actions (only the methods the probe wraps)
local function action(name)
   local c = class()
   c.name = name
   for _, m in ipairs({ 'start_thinking', 'start', 'stop', 'on_reject', 'stop_thinking' }) do c[m] = function() end end
   return c
end
local Fab, Sel, Wait, Path, Permit = action('fabricate chunk'), action('select'), action('wait'), action('path'), action('permit')
local CP = assert(loadstring(read(CP_PATH), '@stonehearth/components/building2/plan/chunk_permits.lua'))()
radiant.mods = {
   load_script = function(uri)
      local m = { ['stonehearth:actions:fabricate_chunk'] = Fab, ['stonehearth:actions:select_material_from_chunk'] = Sel,
                  ['stonehearth_ace:actions:fabrication:wait_for_building_material_banked'] = Wait,
                  ['stonehearth:actions:find_path_to_reachable_entity'] = Path, ['stonehearth:actions:get_chunk_work_permit'] = Permit }
      return assert(m[uri], 'not stubbed')
   end,
   require = function(p) if p:find('chunk_permits', 1, true) then return CP end return nil end,
}

assert(loadstring(read(PROBE_PATH), '@stonehearth_expanded_buildprobe_server.lua'))()
LISTEN['radiant:required_loaded']()
for _, fn in ipairs(LOOP) do fn() end
assert(#INTERVALS == 1, 'snapshot interval')

-- world: one building, banked: stone yes, clay no
local BANKED = { stone = true }
local building = { is_valid = function() return true end, get_component = function(_, n)
   if n == 'stonehearth:build2:building' then return { has_banked_resource = function(_, m) return BANKED[m] or false end } end end }
local function entity(id, comps, loc)
   local e = { id = id, comps = comps or {}, loc = loc }
   function e:get_id() return self.id end
   function e:is_valid() return true end
   function e:get(n) return self.comps[n] end
   function e:get_component(n) return self.comps[n] end
   return e
end
local function chunk(id, mat, box)
   local e = entity(id)
   local permits = CP(e)
   permits._max_workers = 2
   local cc = { _sv = { _remaining_l = region(10) }, _material_counts = { [mat] = 10 }, _permits = permits }
   function cc:get_owning_building() return building end
   function cc:can_acquire_work_permit(w, cost) return permits:can_acquire_permit(w, cost) end
   e.comps['stonehearth:build2:chunk'] = cc
   local adj = region(12, box)
   e.comps['destination'] = { get_adjacent = function() return { get = function() return adj end } end }
   permits._chunk = e
   permits:can_acquire_permit(entity(999), 0)        -- the probe learns permits objects from these calls
   return e
end
local A = chunk(501, 'clay', { min = P(10, 0, 0), max = P(12, 1, 2) })
local Bc = chunk(502, 'stone', { min = P(20, 0, 0), max = P(22, 1, 2) })
local C = chunk(503, 'stone', { min = P(30, 0, 0), max = P(32, 1, 2) })
local D = chunk(504, 'stone', { min = P(40, 5, 0), max = P(42, 6, 2) })
local E = chunk(505, 'clay', { min = P(50, 0, 0), max = P(52, 1, 2) })

local IDLE_AI = { get_status_text_key = function() return 'stonehearth:ai.actions.status_text.idle' end }
local function builder(id, x) return entity(id, { ['stonehearth:ai'] = IDLE_AI }, P(x, 0, 0)) end
local b1, b2, b3, b4, b5, b6 = builder(1, 0), builder(2, 0), builder(3, 0), builder(4, 38), builder(5, 0), builder(6, 0)
local function attempt(b, ch, banked, upto)
   local fab = Fab()
   fab:start_thinking(nil, b, {})
   Sel():start_thinking(nil, b, { chunk = ch })
   Wait():start_thinking(nil, b, { building = building, material = banked and 'stone' or 'clay' })
   if upto == 'mat' then fab:on_reject(nil, b, {}); return end
   Path():start_thinking(nil, b, { destination = ch })
   if upto == 'path' then fab:on_reject(nil, b, {}); return end
   Permit():start_thinking(nil, b, { chunk = ch, item_path_length = 1, chunk_path_length = 1 })
   fab:start(nil, b, {})
end
attempt(b1, A, false, 'mat')
attempt(b2, Bc, true, 'path')
attempt(b3, C, true, 'run')
-- idle builders at find_chunk in three states
local f4 = Fab(); f4:start_thinking(nil, b4, {}); f4._chunk_if = {}
local f5 = Fab(); f5:start_thinking(nil, b5, {}); f5._retry_timer = {}
local f6 = Fab(); f6:start_thinking(nil, b6, {})
-- b1..b3 back at find_chunk, not thinking
for _, b in ipairs({ b1, b2, b3 }) do Fab():start_thinking(nil, b, {}) end

INTERVALS[1]()                                             -- one snapshot
local empty, ex
for _, l in ipairs(LOG) do
   if l:find('buildprobe:   empty:', 1, true) then empty = l end
   if l:find('buildprobe:   empty_ex:', 1, true) then ex = l end
   assert(not l:find('failed', 1, true) and not l:find('probe error', 1, true), 'probe error: ' .. l)
end
print(empty)
print(ex)
assert(empty, 'no empty line')
local want = 'empty: 5 chunks with free spots and nobody on them: not_offered 2 (some material banked 1, none banked 1, unknown 0;'
assert(empty:find(want, 1, true), 'counts: ' .. empty)
assert(empty:find('no_material 1 no_path 1 denied 0 worked_recently 1 other 0', 1, true), 'classes: ' .. empty)
assert(empty:find('idle at find_chunk: searching 1, finder exhausted (retry wait) 1, not thinking 4', 1, true), 'find_chunk split: ' .. empty)
assert(ex:find('504:not_offered', 1, true) and ex:find('banked1/1', 1, true) and ex:find('505:not_offered', 1, true)
       and ex:find('banked0/1', 1, true), 'examples: ' .. ex)
assert(ex:find('504:not_offered rem10/adj12/max2 off0 nb0 mf0 path0 pf0 ok0 den0 run0 banked1/1 d5 dy5', 1, true), 'distance/height for D: ' .. ex)   -- b4 at x 38: 2 across, 5 up
print('PASS')

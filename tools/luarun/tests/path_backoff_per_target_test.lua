-- Offline test for stonehearth_expanded_bugfix path_backoff_per_target (on by default, gameplay timing; catalogue D1).
-- Loads the real stock 1.1.0.949 ai/actions/find_path_to_entity.lua (start_thinking, _start_pathfinder, stop_thinking run
-- as they are) with a fake pathfinder that succeeds for reachable destinations and exhausts for the others, and records
-- the wait each start_thinking asks for before its search (the backoff timer), then:
--  A. on by default; set false: not applied
--  B. one instance, one destination asked again and again (any mix of failures and successes): the waits are exactly
--     stock's
--  C. one instance, 4,000 random thinks over 12 destinations: every wait equals the backoff of that destination's own
--     history (count x 50 ms + the random part, at most 30 s); stock's wait follows the instance's whole history; after
--     a run of unreachable items, a reachable one waits 0 in the patched version and long in stock
--  D. more than 256 failing destinations: the memory starts over (never a longer wait than stock); destroyed
--     destinations are dropped once the memory passes 32; an instance that never fails keeps no memory; the counter line
--  E. The other mod / moved: not applied
-- Usage: luarun.exe <lua dll> path_backoff_per_target_test.lua <stock find_path_to_entity.lua> <stonehearth_expanded_bugfix_server.lua>
local STOCK_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, MOD_SRC = read(STOCK_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local FILE = 'stonehearth/ai/actions/find_path_to_entity.lua'

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local FRACTION = 0.5                                           -- the fake rng's get_real(lo, hi) answer: lo + 0.5 (hi - lo)

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, config = opts.config or {}, waits = {}, timer = nil }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod
   _G.class = class
   _G._radiant = { sim = { Path = 'Path' }, om = { Entity = 'Entity' },
                   math = { get_default_rng = function() return { get_real = function(_, lo, hi) return lo + FRACTION * (hi - lo) end } end } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end },
      get_realtime = function() return 0 end,
      set_realtime_timer = function(_, ms, fn)
         W.waits[#W.waits + 1] = ms
         local t = { fn = fn, destroy = function(self) self.dead = true end }
         W.timer = t
         return t
      end,
      entities = { trace_grid_location = function() return { on_changed = function(self) return self end, destroy = function() end } end },
      mods = { load_script = function(p) assert(p == FILE); return W.FPE end, require = function() return nil end },
   }
   W.FPE = assert(loadstring(opts.src or STOCK_SRC, '@' .. FILE))()
   W.stock_start = W.FPE.start_thinking
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local function dest(id, reachable)
   return { _id = id, reachable = reachable, get_id = function(self) return self._id end, is_valid = function(self) return self.gone ~= true end }
end
local function instance()
   local inst = setmetatable({}, W.FPE)
   inst:__init()
   return inst
end
-- one think: start_thinking, fire the backoff timer, the search answers, stop_thinking; returns the wait asked for
local function think(inst, d)
   local ai = { CURRENT = { location = 'here', location_changed = true },
                set_debug_progress = function() end, reject = function() end,
                set_think_output = function() end, clear_think_output = function() end }
   local entity = { add_component = function() return {
      find_path_to_entity = function(_, from, to, on_success, on_exhausted)
         if to.reachable then
            on_success({ get_start_point = function() return 'a' end })
         else
            on_exhausted()
         end
         return { destroy = function() end, stop = function() end }
      end } end }
   inst._start_debug_timer = function() end
   W.FPE.start_thinking(inst, ai, entity, { destination = d })
   local wait = W.waits[#W.waits]
   W.timer.fn()
   W.FPE.stop_thinking(inst, ai, entity, { destination = d })
   return wait
end
local function backoff(count) return math.min(30000, count * 50 * (1 + FRACTION)) end

-- A
world()
expect(has('path_backoff_per_target: applied') and W.FPE.start_thinking ~= W.stock_start, 'A: applied by default')
world({ config = { ['mods.stonehearth_expanded_bugfix.path_backoff_per_target'] = false } })
expect(has('path_backoff_per_target: NOT applied (off (mods.stonehearth_expanded_bugfix.path_backoff_per_target = false; default true))'), 'A: off when set false')
expect(W.FPE.start_thinking == W.stock_start, 'A: untouched')

-- B / C
local ON = { config = { ['mods.stonehearth_expanded_bugfix.path_backoff_per_target'] = true } }
local OFF = { config = { ['mods.stonehearth_expanded_bugfix.path_backoff_per_target'] = false } }
local seed = 1234
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
-- B: one destination
for round = 1, 50 do
   local pattern = {}
   for i = 1, 40 do pattern[i] = rnd(4) == 1 end
   world(OFF); local s = instance(); local ws = {}
   for i = 1, 40 do ws[i] = think(s, dest(7, pattern[i])) end
   world(ON); local p = instance(); local wp = {}
   for i = 1, 40 do wp[i] = think(p, dest(7, pattern[i])) end
   for i = 1, 40 do expect(ws[i] == wp[i], 'B: one destination: the same waits as stock (' .. ws[i] .. ' / ' .. wp[i] .. ')') end
end
-- C: many destinations
world(ON)
expect(has('path_backoff_per_target: applied'), 'C: applied')
local REACH = {}
for id = 1, 12 do REACH[id] = id <= 3 end                          -- 1-3 reachable, 4-12 unreachable
local ops = {}
for i = 1, 4000 do ops[i] = rnd(12) end
local p = instance()
local model = {}
local reachable_after_failures, max_stock_wait_reachable = 0, 0
for i, id in ipairs(ops) do
   local w = think(p, dest(id, REACH[id]))
   expect(w == backoff(model[id] or 0), string.format('C: think %d dest %d: wait %s, expected %s', i, id, tostring(w), tostring(backoff(model[id] or 0))))
   if REACH[id] then model[id] = 0 else model[id] = (model[id] or 0) + 1 end
end
local n_on = stonehearth_expanded_bugfix._path_backoff_per_target
expect(n_on.shorter > 300 and n_on.starts == 4000, string.format("C: the counter saw the shorter waits (%d of %d)", n_on.shorter, n_on.starts))
world(OFF)
local s = instance()
local stock_count = 0
for i, id in ipairs(ops) do
   local w = think(s, dest(id, REACH[id]))
   expect(w == backoff(stock_count), 'C: stock waits follow the instance history')
   if REACH[id] then
      if stock_count > 0 then reachable_after_failures = reachable_after_failures + 1 end
      if w > max_stock_wait_reachable then max_stock_wait_reachable = w end
      stock_count = 0
   else
      stock_count = stock_count + 1
   end
end
expect(reachable_after_failures > 300 and max_stock_wait_reachable > 500,
      string.format('C: stock made reachable items wait after failures %d times (up to %d ms); patched: 0 ms',
            reachable_after_failures, max_stock_wait_reachable))

-- D: memory limit
world(ON)
local q = instance()
for id = 1000, 1300 do think(q, dest(id, false)) end
expect((q._stonehearth_expanded_backoff_size or 0) <= 256, 'D: at most 256 destinations remembered (' .. tostring(q._stonehearth_expanded_backoff_size) .. ')')
local w = think(q, dest(1300, false))
expect(w <= backoff(2), 'D: after the restart a destination waits at most what it would have')
-- an instance that never fails keeps no memory
local r = instance()
for i = 1, 20 do think(r, dest(i, true)) end
expect(rawget(r, '_stonehearth_expanded_backoff') == nil, 'D: no memory for an instance whose searches all succeed')
-- destroyed destinations are dropped once the memory passes 32
local g = instance()
local dests = {}
for i = 1, 40 do dests[i] = dest(2000 + i, false); think(g, dests[i]) end
for i = 1, 30 do dests[i].gone = true end
think(g, dest(3000, false))
local left = 0
for _ in pairs(g._stonehearth_expanded_backoff) do left = left + 1 end
expect(left == 11 and g._stonehearth_expanded_backoff_size == 11, 'D: destroyed destinations dropped (' .. left .. ' left, size ' .. tostring(g._stonehearth_expanded_backoff_size) .. ')')
-- the counter line (first decision; the stubbed clock stands still, so only one)
local lines = 0
for _, l in ipairs(W.log) do if l:find('path_backoff_per_target: %d+ searches so far') then lines = lines + 1 end end
expect(lines == 1 and stonehearth_expanded_bugfix._path_backoff_per_target.shorter >= 0, 'D: one counter line (' .. lines .. ')')

-- E
world({ config = ON.config, other_mod = {} })
expect(W.FPE.start_thinking == W.stock_start and has('path_backoff_per_target: NOT applied (another mod is installed'), 'E: the other mod')
world({ config = ON.config, src = '\n' .. STOCK_SRC })
expect(W.FPE.start_thinking == W.stock_start and has('path_backoff_per_target: NOT applied (FindPathToEntity is not the stock one'), 'E: moved')

print(string.format('PASS (stock made reachable items wait after failures %d times, up to %d ms)', reachable_after_failures, max_stock_wait_reachable))

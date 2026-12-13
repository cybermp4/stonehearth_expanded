-- Offline test for stonehearth_expanded_buildfix path_restart_scaled (on by default since 2026-11-22, gameplay above 1x; docs\hunger_combat.md 9).
-- Loads the REAL stock find_path_to_entity.lua (stonehearth.smod 1.1.0.949) twice, stock and patched, with a fake
-- pathfinder component, position trace and game speed. A searcher thinks (start_thinking -> backoff timer -> pathfinder)
-- and walks a random path one cell per step while the search runs; every search start is recorded with its start cell.
--  A. switched off (path_restart_scaled = false; the other buildfix fixes off): not applied; default: applied
--  B. on, at 1x and paused, 300 random walks x 120 steps: the same search starts at the same cells as stock
--  C. on, at 2x and 4x: a search restarts only once the searcher is more than 2 x speed cells from its start, from the
--     cell where it first got that far; fewer restarts than stock; one log line
--  D. after a solve no restart (the trace is gone), as stock; stop_thinking cleans up as stock
--  E. moved stock function: not applied (the other mod installed: applied, the other mod's fix is off by default)
-- Usage: luarun.exe <lua dll> path_restart_scaled_test.lua <stock find_path_to_entity.lua> <stonehearth_expanded_buildfix_server.lua>
local FPE_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FPE_SRC, MOD_SRC = read(FPE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local FPE_NAME = '@stonehearth/ai/actions/find_path_to_entity.lua'

local W = { log = {}, speed = 1 }
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function pt(x, y, z)
   local p = { x = x, y = y, z = z }
   function p:distance_to(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end
   return p
end
_G._radiant = { sim = { Path = {} }, om = { Entity = {} }, math = { get_default_rng = function() return { get_real = function(_, a) return a end } end } }
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d)
      local key = k:gsub('^mods%.stonehearth_expanded_buildfix%.', '')
      if key == 'permit_reap' or key == 'trapped_ladder' or key == 'builder_cap' or key == 'chunk_batch' or key == 'unveil_once'
         or key == 'unveil_when_clear' then return false end
      if key == 'path_restart_scaled' and W.switch ~= nil then return W.switch end
      return d
   end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'radiant:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                 return { destroy = function() end } end },
   entities = {
      get_world_grid_location = function(e) return e.loc and pt(e.loc.x, e.loc.y, e.loc.z) or nil end,
      trace_grid_location = function(e)
         local t = { alive = true }
         function t:on_changed(fn) self.fn = fn; W.trace = self; return self end
         function t:destroy() self.alive = false end
         return t
      end,
   },
   set_realtime_timer = function(_, ms, fn) local t = { fn = fn, alive = true }; function t:destroy() self.alive = false end; W.timers[#W.timers + 1] = t; return t end,
   on_game_loop_once = function() end,
   set_realtime_interval = function() return { destroy = function() end } end,
}
_G.stonehearth = { game_speed = { get_game_speed = function() return W.speed end }, ai = {}, calendar = {} }
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local function load_fpe(src) return assert(loadstring(src or FPE_SRC, FPE_NAME))() end
local function apply(cls, opts)
   opts = opts or {}
   W.log, W.switch = {}, opts.switch
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_buildfix = nil
   radiant.mods = { load_script = function(p) if p:find('find_path_to_entity', 1, true) then return cls end error('not stubbed ' .. p) end,
                    require = function() return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/buildfix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end

-- one search while the searcher walks; returns the list of search start cells ("x,y,z;...") and the action
local function walk(cls, seed, steps, solve_at)
   W.timers, W.trace, W.searches = {}, nil, {}
   local s = seed
   local function rnd(n) s = (s * 16807) % 2147483647; return s % n + 1 end
   local e = { loc = { x = 0, y = 0, z = 0 } }
   function e:is_valid() return true end
   function e:add_component() return { find_path_to_entity = function(_, from, dest, ok, ex)
      local r = { from = from, ok = ok, ex = ex, alive = true }
      function r:destroy() self.alive = false end
      W.searches[#W.searches + 1] = r
      return r
   end } end
   local dest = { is_valid = function() return true end }
   local out = {}
   local ai = { CURRENT = { location = pt(0, 0, 0), location_changed = false },
                set_debug_progress = function() end, set_think_output = function(_, o) out.path = o end,
                clear_think_output = function() end, reject = function() out.rejected = true end }
   local a = setmetatable({}, cls)
   a:__init()
   a:start_thinking(ai, e, { destination = dest })
   for _, t in ipairs(W.timers) do if t.alive then t.alive = false; t.fn() end end   -- the backoff timer (0 ms)
   for i = 1, steps do
      if solve_at == i then
         local last = W.searches[#W.searches]
         last.ok({ get_start_point = function() return 'p' end })
      end
      local d = rnd(6)
      local l = e.loc
      e.loc = { x = l.x + (d == 1 and 1 or d == 2 and -1 or 0), y = l.y, z = l.z + (d == 3 and 1 or d == 4 and -1 or 0) }
      if d >= 5 then e.loc.x = e.loc.x + 1 end                              -- a drift so walks get far
      if W.trace and W.trace.alive then W.trace.fn() end
   end
   local starts = {}
   for _, r in ipairs(W.searches) do starts[#starts + 1] = string.format('%d,%d,%d', r.from.x, r.from.y, r.from.z) end
   return table.concat(starts, ';'), a, ai, out
end

local Stock = load_fpe()
local stock_fn = Stock._on_position_changed

-- A
local Off = load_fpe()
local off_fn = Off._on_position_changed
apply(Off, { switch = false })
expect(has('path_restart_scaled: NOT applied (off (mods.stonehearth_expanded_buildfix.path_restart_scaled = false; default true))'), 'A: switch off')
expect(Off._on_position_changed == off_fn and not has('path_restart_scaled: applied'), 'A: not applied')
local Def = load_fpe()
local def_fn = Def._on_position_changed
apply(Def, {})
expect(has('path_restart_scaled: applied') and Def._on_position_changed ~= def_fn, 'A: applied by default')
print('A ok')

local P = load_fpe()
apply(P, { switch = true })
expect(has('path_restart_scaled: applied'), 'applied with the switch')
expect(P._on_position_changed ~= stock_fn, 'patched')

-- B
local n = 0
for _, sp in ipairs({ 1, 0 }) do
   W.speed = sp
   for seed = 1, 300 do
      local s1 = walk(Stock, seed, 120)
      local s2 = walk(P, seed, 120)
      expect(s1 == s2, string.format('B: speed %d seed %d: stock %s, patched %s', sp, seed, s1, s2))
      n = n + 1
   end
end
expect(not has('path_restart_scaled: patched code is running'), 'B: no running line at 1x / paused')
print(string.format('B ok (%d walks at 1x / paused: the same search starts as stock)', n))

-- C
for _, sp in ipairs({ 2, 4 }) do
   W.speed = sp
   local fewer = 0
   for seed = 1, 200 do
      local s1 = walk(Stock, seed, 120)
      local s2 = walk(P, seed, 120)
      local cells = {}
      for c in s2:gmatch('[^;]+') do local x, y, z = c:match('(-?%d+),(-?%d+),(-?%d+)'); cells[#cells + 1] = pt(tonumber(x), tonumber(y), tonumber(z)) end
      for i = 2, #cells do
         local d = cells[i]:distance_to(cells[i - 1])
         expect(d > 2 * sp and d <= 2 * sp + 1.5, string.format('C: speed %d seed %d: restart %d at %.2f cells', sp, seed, i, d))
      end
      local n1 = select(2, s1:gsub(';', '')) + 1
      if #cells < n1 then fewer = fewer + 1 end
      expect(#cells <= n1, 'C: never more restarts than stock')
   end
   expect(fewer > 150, string.format('C: speed %d: fewer restarts than stock in most walks (%d of 200)', sp, fewer))
end
expect(count('path_restart_scaled: patched code is running') == 1, 'C: one running line')
print('C ok (2x / 4x: restarts only past 4 / 8 cells, fewer than stock)')

-- D
W.speed = 4
local s3 = walk(P, 7, 120, 3)
local s4 = walk(Stock, 7, 120, 3)
expect(s3 == s4 and not s3:find(';', 1, true), 'D: no restart after a solve (as stock): ' .. s3 .. ' / ' .. s4)
local _, a, ai = walk(P, 9, 5)
a:stop_thinking(ai, nil, {})
expect(not W.trace.alive and not W.searches[#W.searches].alive, 'D: stop_thinking cleans up')
print('D ok')

-- E
local A2 = load_fpe()
apply(A2, { switch = true, other_mod = true })
expect(has('path_restart_scaled: applied'), 'E: the other mod installed: applied (the other mod\'s fix is off by default; on, its pin skips while ours holds the slot)')
local Moved = load_fpe('\n' .. FPE_SRC)
local moved_fn = Moved._on_position_changed
apply(Moved, { switch = true })
expect(has('path_restart_scaled: NOT applied (FindPathToEntity is not the stock one') and Moved._on_position_changed == moved_fn, 'E: moved')
print('E ok')
print('PASS')

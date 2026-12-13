-- Offline test for stonehearth_expanded_bugfix ladder_worker_unplaced (error path only; catalogue F8).
-- Loads the real stock 1.1.0.949 ai/actions/build_ladder_adjacent_action.lua and teardown_ladder_adjacent_action.lua with
-- a fake ladder (base / top cells, grows or shrinks two blocks per step), then stonehearth_expanded_bugfix:
--  A. a worker in the world, 400 random cases (at the base, at the top, next to it, away from it, perk or not, ladder
--     already finished, ladder heights): run makes the same calls in the same order as stock, for both actions
--  B. a worker not in the world: stock raises indexing the nil location; patched aborts before touching the ladder,
--     one log line (first time and every 100th)
--  C. off: not applied (the other mod installed, its fix of this bug not in the slot: applied; other_best_of_test); one action moved: the other one is still guarded (logged); both moved: not applied
-- Usage: luarun.exe <lua dll> ladder_worker_unplaced_test.lua <stock build_ladder_adjacent_action.lua>
--        <stock teardown_ladder_adjacent_action.lua> <stonehearth_expanded_bugfix_server.lua>
local BUILD_PATH, TEAR_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BUILD_SRC, TEAR_SRC, MOD_SRC = read(BUILD_PATH), read(TEAR_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local BUILD_FILE, TEAR_FILE = 'stonehearth/ai/actions/build_ladder_adjacent_action.lua', 'stonehearth/ai/actions/teardown_ladder_adjacent_action.lua'

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function rec(...) local t = {} for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end W.calls[#W.calls + 1] = table.concat(t, ' ') end

local PM = {}
PM.__index = PM
local function P(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
PM.__add = function(a, b) return P(a.x + b.x, a.y + b.y, a.z + b.z) end
PM.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
PM.__tostring = function(a) return a.x .. ',' .. a.y .. ',' .. a.z end
function PM:is_adjacent_to(o)
   local d = math.abs(self.x - o.x) + math.abs(self.y - o.y) + math.abs(self.z - o.z)
   return d == 1 and self.y == o.y
end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {}, config = opts.config or {} }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod
   _G.class = class
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = setmetatable({ unit_y = P(0, 1, 0) }, { __call = function(_, x, y, z) return P(x, y, z) end }) } }
   _G.require = function(p)
      if p == 'services.server.build.ladder_builder' then return {} end
      error('unexpected require ' .. tostring(p))
   end
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end },
      entities = { get_world_grid_location = function(e) return e._loc end,
                   turn_to_face = function(e, t) rec('turn_to_face', t._name) end },
      mods = { load_script = function(p)
         if p == BUILD_FILE then return W.BLA end
         if p == TEAR_FILE then return W.TLA end
         error('unexpected load_script ' .. tostring(p))
      end, require = function() return nil end },
   }
   W.BLA = assert(loadstring(opts.build_src or BUILD_SRC, '@' .. BUILD_FILE))()
   W.TLA = assert(loadstring(opts.tear_src or TEAR_SRC, '@' .. TEAR_FILE))()
   W.stock_build, W.stock_tear = W.BLA.run, W.TLA.run
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- a ladder: base cell, height (blocks), target height for build ('build' finishes at target, 'teardown' at 0)
local function ladder_parts(base, height, target)
   local ladder = { _name = 'ladder' }
   local comp = { get_base = function() return base end, get_top = function() return base + P(0, height, 0) end }
   function ladder:add_component(n) rec('add_component', n); return comp end
   local builder = {
      is_ladder_finished = function(_, mode) if mode == 'build' then return height >= target end return height <= 0 end,
      get_ladder = function() return ladder end,
      grow_ladder = function(_, dir, n) rec('grow', dir, n); height = math.min(target, height + n) end,
      shrink_ladder = function(_, dir, n) rec('shrink', dir, n); height = math.max(0, height - n) end,
      get_vpr_top = function() return P(0, height, 0) end,
   }
   local proxy = { get_ladder_builder = function() return builder end }
   local lbe = { get_component = function(_, n) assert(n == 'stonehearth:ladder_dst_proxy'); return proxy end }
   return lbe
end
local function worker(loc, perk)
   local e = { _name = 'worker', _loc = loc }
   function e:get_component(n)
      if n == 'stonehearth:job' then return { curr_job_has_perk = function() return perk end } end
   end
   return e
end
local function ai()
   return { execute = function(_, n, a) rec('execute', n, a.effect) end,
            abort = function(_, why) rec('abort', why); error('ABORT: ' .. why) end,           -- stock abort unwinds the run
            unprotect_argument = function(_, e) rec('unprotect', e._name) end }
end
local function run(fn, lbe, w)
   W.calls = {}
   local ok, err = pcall(fn, {}, ai(), w, { ladder_builder_entity = lbe })
   local e = (not ok) and tostring(err) or ''
   if e:find('ABORT: ', 1, true) then e = 'abort' end
   return ok, e, table.concat(W.calls, '|')
end

-- A
local seed = 99
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
world()
expect(has('ladder_worker_unplaced: applied'), 'A: applied')
expect(stonehearth_expanded_bugfix._ladder_guarded[W.BLA.run] == W.stock_build and stonehearth_expanded_bugfix._ladder_guarded[W.TLA.run] == W.stock_tear,
      'A: each guard is recorded with the stock run it calls (for stonehearth_expanded_ace miner_near_ladder)')
for i = 1, 400 do
   local base = P(rnd(5), rnd(5), rnd(5))
   local height, target = rnd(8) - 1, rnd(10)
   local spots = { base, base + P(1, 0, 0), base + P(0, height, 0), base + P(0, height, 1), base + P(3, 0, 0) }
   local spot = spots[rnd(#spots)]
   local perk = rnd(2) == 1
   for _, which in ipairs({ 'build', 'tear' }) do
      local s_fn = which == 'build' and W.stock_build or W.stock_tear
      local p_fn = which == 'build' and W.BLA.run or W.TLA.run
      local ok1, e1, c1 = run(s_fn, ladder_parts(base, height, target), worker(spot, perk))
      local ok2, e2, c2 = run(p_fn, ladder_parts(base, height, target), worker(spot, perk))
      expect(ok1 == ok2 and e1 == e2 and c1 == c2, string.format('A: case %d %s: same as stock\n stock: %s %s %s\n ours:  %s %s %s', i, which,
            tostring(ok1), e1, c1, tostring(ok2), e2, c2))
   end
end

-- B
world()
for _, which in ipairs({ 'build', 'tear' }) do
   local s_fn = which == 'build' and W.stock_build or W.stock_tear
   local p_fn = which == 'build' and W.BLA.run or W.TLA.run
   local ok1, e1 = run(s_fn, ladder_parts(P(0, 0, 0), 2, 6), worker(nil, false))
   expect(not ok1 and e1:find("location", 1, true), 'B: ' .. which .. ': stock raises on the nil location: ' .. e1)
   local ok2, e2, c2 = run(p_fn, ladder_parts(P(0, 0, 0), 2, 6), worker(nil, false))
   expect(e2 == 'abort' and c2 == 'abort stonehearth_expanded_bugfix: ladder worker is not in the world', 'B: ' .. which .. ': patched aborts first: ' .. c2)
end
expect(count('a ladder while not in the world; aborted instead of a script error (1 times)') == 1 and count('while not in the world') == 1, 'B: one log line for the first time, not the second')

-- C
world({ config = { ['mods.stonehearth_expanded_bugfix.ladder_worker_unplaced'] = false } })
expect(W.BLA.run == W.stock_build and has('ladder_worker_unplaced: NOT applied (off'), 'C: off')
world({ other_mod = {} })
expect(W.BLA.run ~= W.stock_build and has('ladder_worker_unplaced: applied'), 'C: the other mod installed, its fix not in the slot: ours applies (other_best_of_test)')
world({ build_src = '\n' .. BUILD_SRC })
expect(W.BLA.run == W.stock_build and W.TLA.run ~= W.stock_tear and has('ladder_worker_unplaced: only part applied (build: not the stock one') and has('ladder_worker_unplaced: applied'), 'C: build moved -> teardown still guarded')
world({ tear_src = '\n' .. TEAR_SRC })
expect(W.BLA.run ~= W.stock_build and W.TLA.run == W.stock_tear and has('only part applied (tear down: not the stock one'), 'C: teardown moved -> build still guarded')
world({ build_src = '\n' .. BUILD_SRC, tear_src = '\n' .. TEAR_SRC })
expect(W.BLA.run == W.stock_build and W.TLA.run == W.stock_tear and has('ladder_worker_unplaced: NOT applied (neither ladder action guarded'), 'C: both moved -> not applied')

print('PASS')

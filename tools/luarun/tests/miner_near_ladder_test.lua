-- Offline test for stonehearth_expanded_ace miner_near_ladder (PATCH 34, opt-in, gameplay; catalogue F7).
-- Loads the real ACE 0.9.6.21b monkey_patches/ace_dig_adjacent_action.lua mixed into a fake stock DigAdjacent, with a
-- fake mining zone, ladder and pathfinder, and stonehearth:build_ladder_adjacent acting as stock's run does (it aborts,
-- unwinding the dig, unless the worker is at or next to the ladder's base or top), then:
--  A. on by default; with the switch at 0: not applied
--  B. on, 3,000 random cases (block in reach or not, ladder or not, worker at the ladder base / top / next to it / far,
--     a path to another block or not): wherever the worker is at the ladder, or there is no ladder to build, the
--     patched function makes the same calls and returns the same values as ACE's; with the worker far from the
--     ladder, ACE's run aborts the dig and the patched one walks on to the next block (or returns nil, nil as ACE does
--     when there is no path / block)
--  C. moved, or stock BuildLadderAdjacent:run not in force: not applied; under stonehearth_expanded_bugfix's ladder guard: applied
--  D. the once-per-minute counter line
--  E. another mod loaded first (the twins stand-ins): ours takes the slot, the twin never called; another mod: not applied
-- Usage: luarun.exe <lua dll> miner_near_ladder_test.lua <ACE ace_dig_adjacent_action.lua> <stonehearth_expanded_ace_server.lua>
--        <stock build_ladder_adjacent_action.lua>
local ACE_PATH, MOD_PATH, BUILD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACE_SRC, MOD_SRC, BUILD_SRC = read(ACE_PATH), read(MOD_PATH), read(BUILD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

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
   return self.y == o.y and math.abs(self.x - o.x) + math.abs(self.z - o.z) == 1
end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {}, config = opts.config or {}, now = 0 }
   _G.stonehearth_expanded_ace = nil
   _G.stonehearth_expanded_bugfix = opts.bugfix
   _G.class = class
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = P }, math = { get_default_rng = function() return {} end } }   -- (math: ACE 0.9.6.22's file-level rng)
   _G.require = function(p)
      if p == 'stonehearth.lib.build_util' or p == 'stonehearth_ace.lib.item_quality.item_quality_lib' then return {} end
      if p == 'services.server.build.ladder_builder' then return {} end
      if p == 'stonehearth.lib.game_master.game_master_lib' then return {} end   -- (ACE 0.9.6.22 requires it)
      error('unexpected require ' .. tostring(p))
   end
   _G.stonehearth = { mining = { get_block_to_mine = function(_, loc, zone) return W.case.blocks[tostring(loc)], 'region@' .. tostring(loc) end } }
   _G.radiant = {
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end },
      entities = { get_world_grid_location = function(e) return W.case.worker end },
      get_realtime = function() return W.now end,
      class = class,
      mods = { require = function(p)
         if p == 'stonehearth.ai.actions.mining.dig_adjacent_action' then return W.DA end
         return nil
      end, load_script = function(p)
         if p == 'stonehearth/ai/actions/build_ladder_adjacent_action.lua' then return W.BLA end
         error('unexpected load_script ' .. tostring(p))
      end },
   }
   -- stock BuildLadderAdjacent (its run must be in force: the patch copies its adjacency test)
   W.BLA = assert(loadstring(BUILD_SRC, '@stonehearth/ai/actions/build_ladder_adjacent_action.lua'))()
   if opts.build_run then W.BLA.run = opts.build_run(W.BLA.run) end
   local DA = {}
   function DA:_is_eligible_block(block) return block ~= nil end
   function DA:_reserve_blocks(region) rec('reserve', region) end
   W.DA = DA
   local Ace = assert(loadstring(opts.src or ACE_SRC, '@stonehearth_ace/monkey_patches/ace_dig_adjacent_action.lua'))()
   for k, v in pairs(Ace) do if type(v) == 'function' then DA[k] = v end end
   W.ace_move = DA._move_to_next_available_block
   if opts.pre_da then opts.pre_da(DA) end
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- one case: worker location, ladder (base, top) or none, blocks by adjacent location, path finish or none
local function make_case(rnd)
   local c = { blocks = {} }
   c.cur = P(0, 10, 0)
   if rnd(3) == 1 then c.blocks[tostring(c.cur)] = 'block_here' end
   c.worker = P(rnd(5) - 3, 10, rnd(5) - 3)
   if rnd(3) ~= 1 then
      local base = P(rnd(5) - 3, 10, rnd(5) - 3)
      c.ladder = { base = base, top = base + P(0, rnd(6), 0) }
      if rnd(3) == 1 then c.worker = base + ({ P(1, 0, 0), P(0, 0, 0), P(0, 0, -1) })[rnd(3)] end   -- at the base
      if rnd(6) == 1 then c.worker = c.ladder.top end                                             -- at the top
      c.no_ladder_entity = rnd(10) == 1
   end
   if rnd(4) ~= 1 then
      c.finish = P(rnd(9), 10, 5)
      if rnd(4) ~= 1 then c.blocks[tostring(c.finish)] = 'block_there' end
   end
   return c
end
local function at_ladder(c)
   if not c.ladder or c.no_ladder_entity then return false end
   local l = c.worker
   return l:is_adjacent_to(c.ladder.base) or l == c.ladder.base or l:is_adjacent_to(c.ladder.top) or l == c.ladder.top
end
local function run(fn, c)
   W.case, W.calls = c, {}
   local ladder_entity = (c.ladder and not c.no_ladder_entity) and {
      is_valid = function() return true end,
      get_component = function(_, n) if n == 'stonehearth:ladder' then
         return { get_base = function() return c.ladder.base end, get_top = function() return c.ladder.top end } end end,
      add_component = function(self, n) return self:get_component(n) end,
   } or nil
   local builder = c.ladder and { get_ladder = function() return ladder_entity end, get_ladder_proxy = function() return 'proxy' end } or nil
   local zone_comp = { get_closest_ladder_handle = function() return builder and { get_builder = function() return builder end } or nil end }
   local zone = { is_valid = function() return true end, get_component = function(_, n) return zone_comp end }
   local entity = { get_component = function(_, n)
      return { find_path_to_entity_sync = function()
         rec('find_path')
         return c.finish and { get_finish_point = function() return c.finish end } or nil
      end } end }
   local ai = { execute = function(_, name, args)
      rec('execute', name)
      if name == 'stonehearth:build_ladder_adjacent' then
         -- stock BuildLadderAdjacent:run: abort unless at or next to the base or top
         if not at_ladder(c) then error('ABORT: Not adjacent to ladder') end
      end
   end }
   local ok, a, b = pcall(fn, setmetatable({}, { __index = W.DA }), ai, entity, zone, c.cur, 2)
   local res = ok and (tostring(a) .. '/' .. tostring(b)) or ('error: ' .. tostring(a):gsub('^.-ABORT', 'ABORT'))
   return res, table.concat(W.calls, '|')
end

-- A
world()
expect(has('miner_near_ladder: applied'), 'A: applied by default')
expect(W.DA._move_to_next_available_block ~= W.ace_move, 'A: default -> patched')
world({ config = { ['mods.stonehearth.stonehearth_expanded_miner_near_ladder'] = 0 } })
expect(has('miner_near_ladder: NOT applied (off'), 'A: 0 -> off')
expect(W.DA._move_to_next_available_block == W.ace_move, 'A: untouched')

-- B
world({ config = { ['mods.stonehearth.stonehearth_expanded_miner_near_ladder'] = 1 } })
expect(has('miner_near_ladder: applied'), 'B: applied')
local seed = 4711
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
local same, rescued, ace_aborts = 0, 0, 0
for i = 1, 3000 do
   local c = make_case(rnd)
   local r1, c1 = run(W.ace_move, c)
   local r2, c2 = run(W.DA._move_to_next_available_block, c)
   if r1:find('ABORT: Not adjacent', 1, true) then ace_aborts = ace_aborts + 1 end
   local block_here = c.blocks[tostring(c.cur)] ~= nil
   if block_here or not c.ladder or at_ladder(c) then
      same = same + 1
      expect(r1 == r2 and c1 == c2, string.format('B: case %d: as ACE\n ACE:  %s  %s\n ours: %s  %s', i, r1, c1, r2, c2))
   else
      rescued = rescued + 1
      expect(r1:find('ABORT: Not adjacent', 1, true), 'B: case ' .. i .. ': ACE aborts the dig for a far ladder: ' .. r1)
      expect(not r2:find('error', 1, true) and not c2:find('build_ladder_adjacent', 1, true), 'B: case ' .. i .. ': ours does not try the far ladder: ' .. r2 .. ' ' .. c2)
      -- ours then does what ACE does after the ladder step
      local c_noladder = {}
      for k, v in pairs(c) do c_noladder[k] = v end
      c_noladder.ladder = nil
      local r3, c3 = run(W.ace_move, c_noladder)
      expect(r2 == r3 and c2 == c3, 'B: case ' .. i .. ': then the same as ACE without a ladder\n ACE:  ' .. r3 .. ' ' .. c3 .. '\n ours: ' .. r2 .. ' ' .. c2)
   end
end
expect(same > 1000 and rescued > 300 and ace_aborts == rescued, string.format('B: cases covered (%d as ACE, %d far-ladder digs kept, ACE aborted %d)', same, rescued, ace_aborts))

-- D: the counter line (written at the first decision, then at most once per real-time minute)
expect(has('miner_near_ladder: a miner out of blocks built the zone ladder from beside it'), 'D: counter line written')
local lines_before = 0
for _, l in ipairs(W.log) do if l:find('miner_near_ladder: a miner out of blocks', 1, true) then lines_before = lines_before + 1 end end
expect(lines_before == 1, 'D: one line while the clock stood still (' .. lines_before .. ')')

-- C
local ON = { ['mods.stonehearth.stonehearth_expanded_miner_near_ladder'] = 1 }
world({ config = ON, src = '\n' .. ACE_SRC })
expect(has('miner_near_ladder: NOT applied (_move_to_next_available_block is not the ACE 0.9.6.21b one'), 'C: moved')
expect(W.DA._move_to_next_available_block == W.ace_move, 'C: untouched')
-- stock's build run replaced by something else: the copied adjacency test may be wrong, so stand down
world({ config = ON, build_run = function(stock) return function(...) return stock(...) end end })
expect(has('miner_near_ladder: NOT applied (BuildLadderAdjacent:run in force is not the stock one'), 'C: build run replaced -> not applied')
expect(W.DA._move_to_next_available_block == W.ace_move, 'C: untouched (build run replaced)')
-- under stonehearth_expanded_bugfix's ladder guard (the guard calls stock's run): applied
local bf = { _ladder_guarded = {} }
world({ config = ON, bugfix = bf, build_run = function(stock)
   local guard = function(...) return stock(...) end
   bf._ladder_guarded[guard] = stock
   return guard
end })
expect(has('miner_near_ladder: applied'), 'C: under stonehearth_expanded_bugfix\'s guard -> applied')

-- E (2026-12-12): another mod loaded first: its copy holds _move_to_next_available_block and its guard wraps stock's
-- BuildLadderAdjacent:run (stand-ins: our own functions in chunks named like the other mod's files; the twin one counts its calls):
-- ours takes the slot (the twin never called) and decides as in B; another mod in either slot: not applied
local v979_calls = 0
local function v979(DA)
   DA._move_to_next_available_block = assert(loadstring('local f, note = ...; return function(...) note(); return f(...) end',
         '@aoc/patches/v979_ladderadjacent.lua'))(DA._move_to_next_available_block, function() v979_calls = v979_calls + 1 end)
end
local function v1120(stock) return assert(loadstring('local f = ...; return function(...) return f(...) end', '@aoc/patches/v1120_dashguards.lua'))(stock) end
world({ config = ON, pre_da = v979, build_run = v1120 })
expect(has('miner_near_ladder: applied') and has('; another mod loaded first: ours replaced its copy (the same fix)') and has('; another mod\'s guard on BuildLadderAdjacent:run stays'), 'E: applied over the twins')
seed = 4711
local e_rescued = 0
for i = 1, 600 do
   local c = make_case(rnd)
   local r2, c2 = run(W.DA._move_to_next_available_block, c)
   if not (c.blocks[tostring(c.cur)] ~= nil or not c.ladder or at_ladder(c)) then
      e_rescued = e_rescued + 1
      expect(not r2:find('error', 1, true) and not c2:find('build_ladder_adjacent', 1, true), 'E: case ' .. i .. ': ours does not try the far ladder: ' .. r2)
   end
end
expect(v979_calls == 0 and e_rescued > 50, 'E: the twin never called (' .. v979_calls .. '), far-ladder digs kept (' .. e_rescued .. ')')
world({ config = ON, pre_da = function(DA)
   DA._move_to_next_available_block = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/dig.lua'))(DA._move_to_next_available_block) end })
expect(has('miner_near_ladder: NOT applied (_move_to_next_available_block is not the ACE 0.9.6.21b one'), 'E: another mod\'s dig function: not applied')
world({ config = ON, build_run = function(stock) return assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/ladder.lua'))(stock) end })
expect(has('miner_near_ladder: NOT applied (BuildLadderAdjacent:run in force is not the stock one'), 'E: another mod\'s build run: not applied')

print(string.format('PASS (%d cases as ACE, %d far-ladder digs kept that ACE aborted)', same, rescued))

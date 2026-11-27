-- Offline test for baking mods\stonehearth_expanded_buildfix into stonehearth.smod (stonehearth/stonehearth_expanded/buildfix_server.lua):
--  A. baked copy, default settings: permit_reap and trapped_ladder applied, ladder_keep opt-in (not applied), builder_cap
--     on by default (since 2026-11-22; this world has no chunk.lua, so it says Chunk not found; builder_cap = false: off),
--     no skip_full_chunks (moved to stonehearth_expanded_ace 2026-11-19: nothing ACE-specific is baked); trapped_ladder
--     keeps its saved data in a datastore at stonehearth._sv.stonehearth_expanded_buildfix (the baked copy is no mod, so the engine
--     gives it no saved variables of its own)
--  B. a deployed dev copy loaded after the baked one: "already loaded (baked copy)", same table, no second listener
--  C. the dev mod alone: its own (engine) saved variables, stonehearth._sv untouched
--  D. a saved game loaded with the baked copy: the stored rescues are picked up again
--  E. baked copy before stonehearth's radiant:init (no stonehearth._sv): trapped_ladder stands down and says why
-- Usage: luarun.exe <lua dll> buildfix_bake_test.lua <stock chunk_permits.lua> <stonehearth_expanded_buildfix_server.lua>
local CP_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local CP_SRC, MOD_SRC = read(CP_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W
local function world(with_sv, cfg)
   W = { log = {}, listen = {}, loop = {}, intervals = 0, rt_intervals = 0, cfg = cfg or {} }
   local function class()
      local c = {}
      c.__index = c
      return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
   end
   local nolog = {}
   for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning' }) do nolog[k] = function() return nolog end end
   _G.stonehearth_expanded_buildfix = nil
   _G.aoc = nil
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 listen_once = function(obj, ev, fn) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = fn } end end,
                 trigger_async = function() end, trigger_lease_released = function() end },
      on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn end,
      -- trapped_ladder's check runs on the game state clock since the pre-beta review (2026-11-22, item 5)
      gamestate = { set_interval = function() W.intervals = W.intervals + 1; return { destroy = function() end } end },
      set_realtime_interval = function() W.rt_intervals = W.rt_intervals + 1; return { destroy = function() end } end,
      set_realtime_timer = function() return { destroy = function() end } end,
      get_realtime = function() return 0 end,
      size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
      create_datastore = function()
         local d = { data = {}, changed = 0 }
         function d:get_data() return self.data end
         function d:mark_changed() self.changed = self.changed + 1 end
         return d
      end,
   }
   local CP = assert(loadstring(CP_SRC, '@stonehearth/components/building2/plan/chunk_permits.lua'))()
   radiant.mods = { require = function(p)
      if p == 'stonehearth.components.building2.plan.chunk_permits' then return CP end
      if p == 'stonehearth.lib.build_util' then return { get_ladder_base = function() end } end
      return nil
   end, load_script = function() error('not stubbed') end }
   _G._radiant = { csg = { Point3 = function(x, y, z) return { x = x, y = y, z = z } end } }
   _G.stonehearth = { calendar = { parse_duration = function() return 86400 end } }
   if with_sv then stonehearth._sv = with_sv end
end
local function load(chunkname) return assert(loadstring(MOD_SRC, chunkname))() end
local function required_loaded() for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local BAKED, DEV = '@stonehearth/stonehearth_expanded/buildfix_server.lua', '@stonehearth_expanded_buildfix/stonehearth_expanded_buildfix_server.lua'

-- A
world({})
local t = load(BAKED)
expect(t == stonehearth_expanded_buildfix and stonehearth_expanded_buildfix._baked == true, 'A: baked flag')
required_loaded()
for _, fn in ipairs(W.loop) do fn() end
expect(has('permit_reap: applied'), 'A: permit_reap applied')
expect(has('trapped_ladder: applied'), 'A: trapped_ladder applied')
expect(has('ladder_keep: NOT applied (off (opt-in'), 'A: ladder_keep opt-in')
expect(has('builder_cap: NOT applied (Chunk not found)'), 'A: builder_cap on by default (no Chunk in this world)')
expect(not has('skip_full_chunks') and stonehearth_expanded_buildfix._fixes.skip_full_chunks == nil, 'A: no skip_full_chunks in buildfix')
local ds = stonehearth._sv.stonehearth_expanded_buildfix
expect(ds and ds.get_data and stonehearth_expanded_buildfix._sv == ds:get_data() and type(ds:get_data().rescues) == 'table', 'A: saved data in stonehearth._sv')
expect(W.intervals == 1 and W.rt_intervals == 0, 'A: one trapped-ladder check timer, on the game state clock')
print('A ok: ' .. table.concat(W.log, ' / '))
-- B (same world: a dev copy deployed next to the baked one)
local n_listen = #W.listen
local t2 = load(DEV)
expect(t2 == t, 'B: same table')
expect(has('already loaded (baked copy), this copy does nothing'), 'B: guard message')
expect(#W.listen == n_listen, 'B: no second listener')
print('B ok')
-- C
world({})
local t3 = load(DEV)
expect(t3._baked == false, 'C: not baked')
local mod_sv = radiant.create_datastore()
t3.__saved_variables = mod_sv                    -- what the engine gives a mod's server_init_script table
required_loaded()
expect(has('trapped_ladder: applied'), 'C: trapped_ladder applied')
expect(stonehearth._sv.stonehearth_expanded_buildfix == nil and stonehearth_expanded_buildfix._sv == mod_sv:get_data(), 'C: mod saved variables used')
print('C ok')
-- D
local saved = radiant.create_datastore()
saved:get_data().rescues = { [42] = { spot = { x = 1, y = 2, z = 3 }, since = 5 } }
world({ stonehearth_expanded_buildfix = saved })
load(BAKED)
required_loaded()
expect(has('trapped_ladder: applied') and stonehearth_expanded_buildfix._sv.rescues[42] ~= nil, 'D: stored rescues picked up')
print('D ok')
-- F: a game saved by beta 1 (the store under its old name, the rename 2026-11-23): moved to the new name, rescues kept
local saved_b1 = radiant.create_datastore()
saved_b1:get_data().rescues = { [7] = { spot = { x = 4, y = 5, z = 6 }, since = 9 } }
world({ shperf_buildfix = saved_b1 })                                                             -- old-name-ok
load(BAKED)
required_loaded()
expect(stonehearth._sv.stonehearth_expanded_buildfix == saved_b1 and stonehearth._sv.shperf_buildfix == nil, 'F: beta 1 store moved to the new name')   -- old-name-ok
expect(has('trapped_ladder: applied') and stonehearth_expanded_buildfix._sv.rescues[7] ~= nil, 'F: beta 1 rescues picked up')
print('F ok')
-- E
world(nil)
load(BAKED)
required_loaded()
expect(has('trapped_ladder: NOT applied (no saved variables'), 'E: stands down without stonehearth._sv')
print('E ok')
-- A, switch off: builder_cap = false
world({}, { ['mods.stonehearth_expanded_buildfix.builder_cap'] = false })
load(BAKED)
required_loaded()
expect(has('builder_cap: NOT applied (off'), 'A: builder_cap = false: off')
print('A (off) ok')
print('PASS')

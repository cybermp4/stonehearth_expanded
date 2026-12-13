-- Offline test for stonehearth_expanded_buildfix builder_cap (on by default since 2026-11-22): the per-piece builder cap in stock chunk.lua.
-- Loads the real stock chunk.lua (1.1.0.949) with stubs for its file-level requires, then:
--  A. builder_cap = false: off, Chunk._update_max_workers untouched (still the stock function); default settings: applied
--     (one builder per 4 blocks)
--  B. builder_cap = 8 (stock), bad values (0, 65, 'abc'): not applied, function untouched, says why (the other mod installed: applied, the other mod's fix is off by default)
--  C. builder_cap = true: one builder per 4 blocks; for every band volume 0-2000 the cap passed to set_max_workers is
--     ceil(volume / 4); the stock function on the same input passes ceil(volume / 8); never lower than stock
--  D. builder_cap = 3 and = 5: ceil(volume / N); "patched code is running" logged once
--  E. a chunk.lua whose _update_max_workers moved (one line added above it): not applied
--  F. the cap reaches the real stock ChunkPermits: raising it on a full piece triggers stock's "reconsider" (a waiting
--     builder is told a spot is free), and a builder refused under the stock cap is let in under the raised one
-- Usage: luarun.exe <lua dll> builder_cap_test.lua <stock chunk.lua> <stock chunk_permits.lua> <stonehearth_expanded_buildfix_server.lua>
local CHUNK_PATH, CP_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local CHUNK_SRC, CP_SRC, MOD_SRC = read(CHUNK_PATH), read(CP_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local CHUNK_NAME = '@stonehearth/components/building2/plan/chunk.lua'

local W
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end

local function world(settings, chunk_src, with_other)
   W = { log = {}, listen = {}, reconsider = 0 }
   _G.stonehearth_expanded_buildfix = nil
   _G.aoc = with_other and {} or nil
   _G.class = class
   _G._radiant = { csg = { Point3 = function(x, y, z) return { x = x, y = y, z = z } end, Color4 = {}, Cube3 = {}, Region3 = {},
                           AdjacencyFlags = {} },
                   dm = { TraceCategories = {} }, math = { get_default_rng = function() return {} end } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d)
         local v = settings[k:gsub('^mods%.stonehearth_expanded_buildfix%.', '')]
         if v == nil then return d end
         return v
      end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function() end,
                 trigger_lease_released = function() W.reconsider = W.reconsider + 1 end },
      on_game_loop_once = function() end,
      set_realtime_interval = function() return { destroy = function() end } end,
      set_realtime_timer = function() return { destroy = function() end } end,
      get_realtime = function() return 0 end,
      size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
      empty = function(t) return next(t) == nil end,
      shallow_copy = function(t) local r = {} for k, v in pairs(t) do r[k] = v end return r end,
      create_datastore = function() local d = { data = {} } function d:get_data() return self.data end function d:mark_changed() end return d end,
   }
   _G.stonehearth = { _sv = {}, ai = { RESERVATION_LEASE_NAME = 'ai_reservation' },
                      calendar = { parse_duration = function() return 86400 end } }
   local CP = assert(loadstring(CP_SRC, '@stonehearth/components/building2/plan/chunk_permits.lua'))()
   local real_require = require
   _G.require = function(p)
      if p == 'components.building2.plan.chunk_permits' then return CP end
      if p == 'lib.worker.worker_permit_manager' then return {} end
      if p == 'lib.build_util' then return {} end
      if p == 'constants' then return { construction = { MAX_DEFAULT_MULTI_BLOCK_DISTANCE = 4 } } end
      return real_require(p)
   end
   local Chunk = assert(loadstring(chunk_src or CHUNK_SRC, CHUNK_NAME))()
   _G.require = real_require
   radiant.mods = { require = function(p)
      if p == 'stonehearth.components.building2.plan.chunk' then return Chunk end
      if p == 'stonehearth.components.building2.plan.chunk_permits' then return CP end
      if p == 'stonehearth.lib.build_util' then return { get_ladder_base = function() end } end
      return nil
   end, load_script = function() error('not stubbed') end }
   W.Chunk, W.CP, W.stock_fn = Chunk, CP, Chunk._update_max_workers
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_buildfix/stonehearth_expanded_buildfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- a chunk with a band of `volume` blocks left; records what reaches set_max_workers
local function fake_chunk(volume)
   local got = {}
   local self = { _sv = { _allowed_mask = { mask = true },
                          _remaining_l = { intersect_cube = function(_, m)
                             assert(m and m.mask, 'intersect with the allowed mask')
                             return { get_area = function() return volume end }
                          end } },
                  _permits = { set_max_workers = function(_, n) got[#got + 1] = n end } }
   return self, got
end
local function cap_of(fn, volume)
   local self, got = fake_chunk(volume)
   fn(self)
   assert(#got == 1, 'one set_max_workers call')
   return got[1]
end

-- A
world({ builder_cap = false })
expect(has('builder_cap: NOT applied (off (default on; off: mods.stonehearth_expanded_buildfix.builder_cap = false; on: mods.stonehearth_expanded_buildfix.builder_cap = <blocks per builder 2-64, stock 8>; true / 1 = 4))'), 'A: switch off: not applied')
expect(W.Chunk._update_max_workers == W.stock_fn, 'A: stock function untouched')
for v = 0, 100 do expect(cap_of(W.stock_fn, v) == math.ceil(v / 8), 'A: stock is ceil(volume / 8) at ' .. v) end
world({})
expect(has('builder_cap: applied') and W.Chunk._update_max_workers ~= W.stock_fn and stonehearth_expanded_buildfix._builder_cap_per == 4, 'A: applied by default (4 blocks per builder)')
print('A ok')

-- B
-- the switch rule of all our mods (pre-beta review 2026-11-22): 0 / "0" / "off" / false = off, 1 / "1" / "on" / true = on
-- (4 blocks), 2-64 (or the same as a string) = blocks per builder, anything else = the default (4) with one log line
for _, case in ipairs({ { 8, 'builder_cap = 8 is stock, nothing to change' }, { '8', 'builder_cap = 8 is stock, nothing to change' },
                        { 0, 'off (default on' }, { '0', 'off (default on' }, { ' Off ', 'off (default on' }, { 'false', 'off (default on' } }) do
   world({ builder_cap = case[1] })
   expect(has('builder_cap: NOT applied (' .. case[2]), 'B: ' .. tostring(case[1]))
   expect(W.Chunk._update_max_workers == W.stock_fn, 'B: untouched with ' .. tostring(case[1]))
   expect(not has('is not a switch value'), 'B: no warning with ' .. tostring(case[1]))
end
for _, v in ipairs({ 1, '1', 'on', ' TRUE ' }) do
   world({ builder_cap = v })
   expect(has('builder_cap: applied') and stonehearth_expanded_buildfix._builder_cap_per == 4 and not has('is not a switch value'), 'B: ' .. tostring(v) .. ' = on (4 blocks)')
end
world({ builder_cap = '6' })
expect(has('builder_cap: applied') and stonehearth_expanded_buildfix._builder_cap_per == 6, 'B: "6" = 6 blocks per builder')
for _, bad in ipairs({ 65, -3, 1.5, 'abc', 'yes' }) do
   world({ builder_cap = bad })
   expect(has('setting mods.stonehearth_expanded_buildfix.builder_cap = ' .. tostring(bad) .. ' is not a switch value'), 'B: ' .. tostring(bad) .. ': one log line')
   expect(has('builder_cap: applied') and stonehearth_expanded_buildfix._builder_cap_per == 4, 'B: ' .. tostring(bad) .. ' = the default (on, 4 blocks)')
end
world({ builder_cap = true }, nil, true)
expect(has('builder_cap: applied'), 'B: the other mod installed: applied (the other mod\'s fix is off by default; on, its pin skips while ours holds the slot)')
expect(W.Chunk._update_max_workers ~= W.stock_fn, 'B: applied with the other mod')
print('B ok')

-- C
world({ builder_cap = true })
expect(has('builder_cap: applied'), 'C: applied')
expect(W.Chunk._update_max_workers ~= W.stock_fn and stonehearth_expanded_buildfix._builder_cap_per == 4, 'C: patched, 4 blocks per builder')
local more = 0
for v = 0, 2000 do
   local new, old = cap_of(W.Chunk._update_max_workers, v), cap_of(W.stock_fn, v)
   expect(new == math.ceil(v / 4), 'C: ceil(volume / 4) at ' .. v)
   expect(old == math.ceil(v / 8) and new >= old, 'C: never below stock at ' .. v)
   if new > old then more = more + 1 end
end
expect(count('builder_cap: patched code is running (one builder per 4 blocks)') == 1, 'C: running logged once')
expect(has('builder_cap: 5000 cap updates') == false, 'C: no summary before 5000 updates')
for _ = 1, 5000 - 2001 do cap_of(W.Chunk._update_max_workers, 3) end
expect(has('builder_cap: 5000 cap updates, '), 'C: summary at 5000 updates')
print(string.format('C ok (%d of 2001 volumes get a higher cap)', more))

-- D
for _, per in ipairs({ 3, 5 }) do
   world({ builder_cap = per })
   for v = 0, 500 do expect(cap_of(W.Chunk._update_max_workers, v) == math.ceil(v / per), 'D: per ' .. per .. ' at ' .. v) end
   expect(count('builder_cap: patched code is running (one builder per ' .. per .. ' blocks)') == 1, 'D: running logged once')
end
print('D ok')

-- E
local moved = CHUNK_SRC:gsub('function Chunk:_update_max_workers%(%)', '-- moved\nfunction Chunk:_update_max_workers()', 1)
world({ builder_cap = true }, moved)
expect(has('builder_cap: NOT applied (Chunk is not the stock one'), 'E: moved function not patched')
print('E ok')

-- F: a wall band of 12 blocks: stock cap 2, builder_cap = true gives 3
world({ builder_cap = true })
local function worker(id) return { get_id = function() return id end } end
local function permits_for(fn, volume)
   local chunk_entity = { get_id = function() return 77 end }
   local p = W.CP(chunk_entity)
   local self = fake_chunk(volume)
   self._permits = p
   fn(self)
   return p, self
end
local ps = permits_for(W.stock_fn, 12)
expect(ps._max_workers == 2, 'F: stock cap 2')
expect(ps:can_acquire_permit(worker(1), 10) and (ps:acquire(worker(1), 10) or true), 'F: stock 1st')
expect(ps:can_acquire_permit(worker(2), 10) and (ps:acquire(worker(2), 10) or true), 'F: stock 2nd')
expect(not ps:can_acquire_permit(worker(3), 10), 'F: stock refuses the 3rd builder')
local pn, selfn = permits_for(W.stock_fn, 12)
pn:acquire(worker(1), 10); pn:acquire(worker(2), 10)
W.reconsider = 0
W.Chunk._update_max_workers(selfn)                     -- the next block placed recomputes the cap with the fix
expect(pn._max_workers == 3, 'F: raised cap 3')
expect(W.reconsider == 1, 'F: raising the cap on a full piece triggers stock reconsider')
expect(pn:can_acquire_permit(worker(3), 10), 'F: 3rd builder let in')
pn:acquire(worker(3), 10)
expect(not pn:can_acquire_permit(worker(4), 10), 'F: 4th refused')
print('F ok')
print('PASS')

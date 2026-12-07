-- Offline test for stonehearth_expanded_buildfix dig_unstick (on by default since 2026-12-06; plan item 31, the "bottom
-- floor not dug until the game is loaded again" report). Loads the real stock dig_adjacent_action.lua (1.1.0.949: its
-- _reserve_blocks / _release_blocks are wrapped) with stand-ins for a dig zone (mining_zone_component.lua:175-205
-- reserve_region / unreserve_region in local coordinates, the destination's reserved / region / adjacent boxed regions,
-- _on_region_changed / _update_adjacent_full counted), the town list of dig zones and the game state clock.
--  A. on by default (applied, one 60 s game-state timer); switched off: not applied, stock functions kept; stock
--     functions moved: not applied;
--  B. claim tracking: a claim is recorded with its zone and time; released: gone; a refused claim: none; a second claim
--     over an unreleased one: only the new one is tracked;
--  C. a stalled zone (block count unchanged): refreshed after 3 unchanged checks, not before; claims older than 2 game
--     minutes and claimed blocks nobody tracks are given back, a younger claim is kept; the stale dig forgets its claim
--     (a late release does not take back another dig's claim); _on_region_changed and _update_adjacent_full run once;
--     one log line with the numbers;
--  D. a zone whose block count changes every check, a disabled zone, an empty zone: never refreshed;
--  E. a zone that stays stalled: refreshed again after 6, 12, then 30 checks;
--  F. a removed zone's state is dropped.
-- Usage: luarun.exe <lua dll> dig_unstick_test.lua <stock dig_adjacent_action.lua> <stonehearth_expanded_buildfix_server.lua> [mutation]
--   mutations (each must FAIL): default_off, no_age, keep_stale_record, stall_at_once, no_full_adjacent, no_backoff
local DIG_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local DIG_SRC, MOD_SRC = read(DIG_PATH), read(MOD_PATH)
local MUT = {
   default_off = { "config('dig_unstick', true)", "config('dig_unstick', false)" },
   no_age = { "            if now - c.at < DIG_CLAIM_MAX_MS then", "            if true then" },
   keep_stale_record = { "               if action._reserved_blocks == c.region then\n                  action._reserved_blocks = nil", "               if false then\n                  action._reserved_blocks = nil" },
   stall_at_once = { "local DIG_STALL_CHECKS = 3", "local DIG_STALL_CHECKS = 1" },
   no_full_adjacent = { "      mz:_update_adjacent_full()\n", "\n" },
   no_backoff = { "      s.wait = DIG_AGAIN_CHECKS[math.min(s.refreshes, #DIG_AGAIN_CHECKS)]", "      s.wait = DIG_STALL_CHECKS" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   MOD_SRC, n = MOD_SRC:gsub(m[1]:gsub('%p', '%%%0'), (m[2]:gsub('%%', '%%%%')))
   assert(n == 1, 'mutation did not apply: ' .. MUTATION)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local function expect(c, m) if not c then error('FAILED: ' .. m, 2) end end

-- Point3 / Region3 stand-ins (a region = a set of single blocks)
local P3mt = {}
P3mt.__index = P3mt
local function P3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3mt) end
P3mt.__unm = function(p) return P3(-p.x, -p.y, -p.z) end
P3mt.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3mt.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3mt.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3mt.__tostring = function(p) return p.x .. ',' .. p.y .. ',' .. p.z end
local Rmt = {}
Rmt.__index = Rmt
local function R(points)
   local r = setmetatable({ s = {} }, Rmt)
   for _, p in ipairs(points or {}) do r.s[tostring(p)] = p end
   return r
end
function Rmt:add_region(o) for k, p in pairs(o.s) do self.s[k] = p end end
function Rmt:subtract_region(o) for k in pairs(o.s) do self.s[k] = nil end end
function Rmt:intersects_region(o) for k in pairs(o.s) do if self.s[k] then return true end end return false end
function Rmt:translated(d) local out = R(); for _, p in pairs(self.s) do local q = p + d; out.s[tostring(q)] = q end return out end
function Rmt:get_area() local n = 0; for _ in pairs(self.s) do n = n + 1 end return n end
function Rmt:empty() return next(self.s) == nil end
function Rmt:has(p) return self.s[tostring(p)] ~= nil end
Rmt.__sub = function(a, b) local out = R(); out:add_region(a); out:subtract_region(b); return out end
local function boxed(r) local b = { r = r }; function b:get() return self.r end; function b:modify(f) f(self.r) end; return b end

local W
local function zone_entity(id, loc, blocks)
   local z = { id = id, loc = loc, valid = true, enabled = true, region_changed = 0, full_adjacent = 0 }
   z.dest = { reserved = boxed(R()), region = boxed(R(blocks)), adjacent = boxed(R()) }
   function z.dest:get_reserved() return self.reserved end
   function z.dest:get_region() return self.region end
   function z.dest:get_adjacent() return self.adjacent end
   z.zone_region = boxed(R(blocks))
   z.mz = {}
   function z.mz:get_region() return z.zone_region end
   function z.mz:get_enabled() return z.enabled end
   function z.mz:_on_region_changed() z.region_changed = z.region_changed + 1 end
   function z.mz:_update_adjacent_full() z.full_adjacent = z.full_adjacent + 1 end
   -- stock mining_zone_component.lua:175-205
   function z.mz:reserve_region(region)
      local local_region = region:translated(-z.loc)
      if local_region:intersects_region(z.dest.reserved:get()) then return false end
      z.dest.reserved:modify(function(c) c:add_region(local_region) end)
      return true
   end
   function z.mz:unreserve_region(region)
      local local_region = region:translated(-z.loc)
      z.dest.reserved:modify(function(c) c:subtract_region(local_region) end)
   end
   function z:get_id() return self.id end
   function z:is_valid() return self.valid end
   function z:get_component(name) if name == 'destination' then return self.dest elseif name == 'stonehearth:mining_zone' then return self.mz end end
   function z:add_component(name) return self:get_component(name) end
   return z
end

local function world(cfg, dig_src)
   W = { log = {}, cfg = cfg or {}, now = 0, zones = {}, timers = {} }
   local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls) return setmetatable({}, cls) end }) end
   _G._radiant = { om = { Entity = {} }, csg = { Point3 = P3, Region3 = function() return R() end } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(key, d) local v = W.cfg[(key:gsub('^mods%.stonehearth_expanded_buildfix%.', ''))]; if v == nil then return d end return v end },
      events = { listen = function(o, ev, a, b) if ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end end,
                 listen_once = function() end },
      gamestate = { now = function() return W.now end,
                    set_interval = function(reason, ms, fn) W.timers[#W.timers + 1] = { reason = reason, ms = ms, fn = fn }; return { destroy = function() end } end },
      set_realtime_timer = function() return { destroy = function() end } end,
      entities = { get_world_grid_location = function(e) return e.loc end, get_player_id = function() return 'player_1' end },
   }
   W.DA = assert(loadstring(dig_src or DIG_SRC, '@stonehearth/ai/actions/mining/dig_adjacent_action.lua'))()
   W.stock_reserve, W.stock_release = W.DA._reserve_blocks, W.DA._release_blocks
   radiant.mods = { require = function(p)
      if p == 'stonehearth.ai.actions.mining.dig_adjacent_action' then return W.DA end
      return nil
   end, load_script = function() return nil end }
   _G.stonehearth = { town = { _sv = { towns = { player_1 = { get_mining_zones = function() return W.zones end } } } },
                      calendar = { parse_duration = function() return 86400 end, get_elapsed_time = function() return 0 end },
                      constants = {} }
   _G.stonehearth_expanded_buildfix = nil
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_buildfix_server.lua'))()
   stonehearth_expanded_buildfix.__saved_variables = { get_data = function() return {} end, mark_changed = function() end }
   W.required_loaded()
   W.du = stonehearth_expanded_buildfix._dig_unstick
   for _, t in ipairs(W.timers) do if t.reason:find('dig unstick', 1, true) then W.timer = t end end
   function W.tick(n) for _ = 1, n or 1 do W.now = W.now + 60000; W.timer.fn() end end
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function dig(zone) local a = setmetatable({}, W.DA); return a end
local function nclaims() local n = 0; for _ in pairs(W.du.claims) do n = n + 1 end return n end

-- A. switch
world({})
expect(has('dig_unstick: applied') and W.DA._reserve_blocks ~= W.stock_reserve and W.DA._release_blocks ~= W.stock_release, 'A: on by default')
expect(W.timer and W.timer.ms == 60000, 'A: one 60 s game-state timer')
world({ dig_unstick = false })
expect(has('dig_unstick: NOT applied (off (mods.stonehearth_expanded_buildfix.dig_unstick = false; default true)'), 'A: the off line')
expect(W.DA._reserve_blocks == W.stock_reserve and W.DA._release_blocks == W.stock_release and W.timer == nil, 'A: off: stock functions, no timer')
world({}, (DIG_SRC:gsub('\nfunction DigAdjacent:_reserve_blocks%(', '\n-- moved\nfunction DigAdjacent:_reserve_blocks(', 1)))
expect(has('dig_unstick: NOT applied (DigAdjacent:_reserve_blocks / _release_blocks are not the stock ones'), 'A: moved stock function: not applied')
expect(W.DA._reserve_blocks == W.stock_reserve, 'A: moved: nothing wrapped')
print('A. on by default (60 s game-state timer); off: stock kept; moved stock functions: not applied')

-- B. claim tracking through the real stock functions
world({})
local zone = zone_entity(7, P3(100, 10, 100), { P3(0, 0, 0), P3(1, 0, 0), P3(2, 0, 0), P3(3, 0, 0) })
W.zones[7] = zone
local a = dig(zone)
W.now = 5000
expect(a:_reserve_blocks(R({ P3(100, 10, 100) }), zone) == true, 'B: reserve')
local c = W.du.claims[a]
expect(c and c.zone == 7 and c.at == 5000 and c.region == a._reserved_blocks, 'B: claim recorded with zone and time')
a:_release_blocks(zone)
expect(W.du.claims[a] == nil and zone.dest.reserved:get():empty(), 'B: released: record gone, block free')
local b = dig(zone)
b:_reserve_blocks(R({ P3(101, 10, 100) }), zone)
expect(a:_reserve_blocks(R({ P3(101, 10, 100) }), zone) == false and W.du.claims[a] == nil, 'B: refused claim: no record')
b:_reserve_blocks(R({ P3(102, 10, 100) }), zone)                      -- stock overwrites its handle to 101 (leaked in stock)
expect(W.du.claims[b].region:has(P3(102, 10, 100)) and not W.du.claims[b].region:has(P3(101, 10, 100)), 'B: only the newer claim is tracked')
expect(zone.dest.reserved:get():has(P3(1, 0, 0)) and zone.dest.reserved:get():has(P3(2, 0, 0)), 'B: both blocks claimed in the zone (one leaked)')
print('B. claims tracked with zone and time; release drops them; a refused claim is not tracked; an overwritten one is untracked')

-- C. a stalled zone
world({})
zone = zone_entity(7, P3(100, 10, 100), { P3(0, 0, 0), P3(1, 0, 0), P3(2, 0, 0), P3(3, 0, 0) })
W.zones[7] = zone
local old, young, other = dig(zone), dig(zone), dig(zone)
W.now = 0
old:_reserve_blocks(R({ P3(100, 10, 100) }), zone)                     -- local 0,0,0, made at 0
zone.dest.reserved:modify(function(cur) cur:add_region(R({ P3(3, 0, 0) })) end)   -- a claim nobody tracks
W.tick(1)                                                                -- 60 s: first look (state made)
W.tick(2)                                                                -- 180 s: 2 unchanged
expect(zone.region_changed == 0 and W.du.n.refreshed == 0, 'C: not refreshed before 3 unchanged checks')
young:_reserve_blocks(R({ P3(101, 10, 100) }), zone)                    -- local 1,0,0, made at 180 s
W.tick(1)                                                                -- 240 s: 3 unchanged -> refresh
expect(W.du.n.refreshed == 1 and zone.region_changed == 1 and zone.full_adjacent == 1, 'C: refreshed once after 3 unchanged checks')
local res = zone.dest.reserved:get()
expect(not res:has(P3(0, 0, 0)) and not res:has(P3(3, 0, 0)), 'C: the old claim and the untracked one are freed')
expect(res:has(P3(1, 0, 0)), 'C: the young claim is kept')
expect(W.du.claims[old] == nil and old._reserved_blocks == nil, 'C: the stale dig forgot its claim')
expect(W.du.claims[young] ~= nil, 'C: the young claim is still tracked')
other:_reserve_blocks(R({ P3(100, 10, 100) }), zone)                    -- another dig takes the freed block
old:_release_blocks(zone)                                                -- the stale dig's late release
expect(zone.dest.reserved:get():has(P3(0, 0, 0)), 'C: a late release did not take back the other dig\'s claim')
expect(has('dig_unstick: dig zone 7 stalled (4 block(s) left, unchanged for 3 checks): 2 stale claimed block(s) freed'), 'C: the log line')
print('C. stalled zone: refreshed after 3 unchanged checks; stale / untracked claims freed, a young one kept; late release harmless')

-- D. zones that are not stalled
world({})
local busy = zone_entity(1, P3(0, 0, 0), { P3(0, 0, 0), P3(1, 0, 0), P3(2, 0, 0), P3(3, 0, 0), P3(4, 0, 0), P3(5, 0, 0), P3(6, 0, 0), P3(7, 0, 0), P3(8, 0, 0), P3(9, 0, 0), P3(10, 0, 0) })
local off = zone_entity(2, P3(0, 0, 0), { P3(0, 0, 0) })
off.enabled = false
local empty = zone_entity(3, P3(0, 0, 0), {})
W.zones[1], W.zones[2], W.zones[3] = busy, off, empty
for i = 0, 9 do
   busy.zone_region:get():subtract_region(R({ P3(i, 0, 0) }))             -- one block dug per check
   W.tick(1)
end
expect(W.du.n.refreshed == 0 and busy.region_changed == 0 and off.region_changed == 0 and empty.region_changed == 0, 'D: busy / disabled / empty zones never refreshed')
print('D. a zone being dug, a disabled zone and an empty zone are never refreshed')

-- E. a zone that stays stalled
world({})
zone = zone_entity(9, P3(0, 0, 0), { P3(0, 0, 0), P3(1, 0, 0) })
W.zones[9] = zone
local at = {}
for i = 1, 1 + 3 + 6 + 12 + 30 + 30 do
   W.tick(1)
   if zone.region_changed > #at then at[#at + 1] = i end
end
expect(#at == 5 and at[1] == 4 and at[2] == 10 and at[3] == 22 and at[4] == 52 and at[5] == 82,
   'E: refreshes at checks 4, 10, 22, 52, 82 (got ' .. table.concat(at, ' ') .. ')')
print('E. still stalled: refreshed again after 6, 12, then every 30 checks')

-- F. a removed zone
W.zones[9] = nil
W.tick(1)
expect(W.du.state[9] == nil, 'F: the removed zone\'s state is dropped')
expect(W.du.n.errors == 0, 'F: no errors (' .. W.du.n.errors .. ')')
print('F. a removed zone\'s state is dropped; no errors')
print('PASS')

-- Offline test for stonehearth_expanded_ace PATCH 69 water_merge_level (on by default since 2026-12-05, was opt-in; catalogue
-- G7; moved from stonehearth_expanded_bugfix 2026-11-22). Loads the real stock 1.1.0.949
-- stonehearth/services/server/hydrology/hydrology_service.lua (merge_water_bodies, _pre_merge_fixup, _order_entities and
-- _merge_water_bodies_impl run as they are), its class built by ACE 0.9.6.21b's own class library (radiant/lib/
-- unclasslib.lua, as in an ACE game), and stonehearth_expanded_ace (applied on ACE's required_loaded event), with fake water
-- bodies: a top layer at base + index, a water level inside it, remove_water lowers the level and drops to the layer
-- below only if there is one (index > 0); a body that cannot drop stands for ACE's infinite world-edge water, which
-- ignores removals (in stock games _can_equalize_water_levels would not even pick such a pair). merge_with is FAKED: it
-- asserts, like WaterComponent:_merge_regions, when the top layers differ and the merge is not uneven, but the real
-- uneven merge is not run, so this checks the guard's dispatch, not the water state afterwards. Then:
--  A. 2,000 random merges of bodies at the same water level: wherever stock merges, patched makes the same calls with
--     the same arguments and leaves the same water levels
--  B. a body that cannot lower: stock raises the assert (and the next try raises again); patched merges it unevenly
--     (merge_with gets true), one log line, and the next normal merge is not uneven
--  C. bounded merges (allow_uneven_top_layers = true): no fixup, the same calls as stock
--  D. on by default; off by setting (0 / "0" / false / "off"); the other mod; moved: not applied. Without ACE (the mod loaded, ACE's event never fired):
--     nothing changes. stonehearth_expanded_bugfix (optional 4th argument) no longer has the guard, also with its old key set
-- Usage: luarun.exe <lua dll> water_merge_level_test.lua <stock hydrology_service.lua> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [<stonehearth_expanded_bugfix_server.lua>]
local STOCK_PATH, ACE_DIR, MOD_PATH, BUGFIX_PATH = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, MOD_SRC = read(STOCK_PATH), read(MOD_PATH)
local BUGFIX_SRC = BUGFIX_PATH and read(BUGFIX_PATH)
local SWITCH = 'mods.stonehearth.stonehearth_expanded_water_merge_level'
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local STOCK_NAME = '@stonehearth/services/server/hydrology/hydrology_service.lua'

local W
-- ACE's class library, loaded once from the Workshop file under its real name; the globals it sets are put back
local ACE_CLASS
do
   local names = { 'class', 'typeof', 'classof', 'implements', 'is_a', 'shared' }
   local saved = {}
   for _, k in ipairs(names) do saved[k] = rawget(_G, k) end
   assert(loadstring(read(ACE_DIR .. '/radiant/lib/unclasslib.lua'), '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
   ACE_CLASS = rawget(_G, 'class')
   for _, k in ipairs(names) do rawset(_G, k, saved[k]) end
end
local class = ACE_CLASS
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local HYDRO = { STOP_FLOW_THRESHOLD = 0.01, MERGE_VOLUME_THRESHOLD = 1, MIN_FLOW_RATE = 0.1, MERGE_ELEVATION_THRESHOLD = 0.1 }
local function rec(...) local t = {} for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end W.calls[#W.calls + 1] = table.concat(t, ' ') end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {}, config = opts.config or {} }
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil
   _G.aoc = opts.other_mod
   _G.class = class
   _G.HydrologyService = nil
   _G._radiant = { csg = { Point3 = {}, Cube3 = {}, Region3 = {} }, dm = { TraceCategories = {} } }
   _G.require = function(p)
      if p == 'constants' then return { hydrology = HYDRO } end
      if p == 'lib.csg.csg_lib' or p == 'services.server.hydrology.channel_manager' then return {} end
      error('unexpected require ' .. tostring(p))
   end
   _G.stonehearth = { constants = { hydrology = HYDRO } }
   _G._host = { report_error = function(_, m) rec('report_error', m) end }
   _G.radiant = {
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function(_, ev) rec('event', ev) end },
      mods = { require = function(p)
         if p == 'stonehearth.services.server.hydrology.hydrology_service' then return W.HS end
         return nil
      end, load_script = function() error('not stubbed') end },
   }
   local r = assert(loadstring(opts.src or STOCK_SRC, STOCK_NAME))()
   W.HS = r or _G.HydrologyService
   W.stock = { merge = W.HS.merge_water_bodies, fixup = W.HS._pre_merge_fixup, impl = W.HS._merge_water_bodies_impl }
   function W.HS:destroy_water_body(e) rec('destroy', e._name) end
   if opts.bugfix then
      assert(loadstring(BUGFIX_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
      for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
   else
      assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
      if not opts.no_ace then                                       -- (ACE's event: only an ACE game fires it)
         for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
      end
   end
   W.svc = W.HS()
   W.svc.__saved_variables = { mark_changed = function() rec('mark_changed') end }
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- a fake water body: base y, top layer index, water level (base + index <= level < base + index + 1), area
local function body(name, base, index, level, area)
   local b = { _name = name, base = base, index = index, level = level, area = area }
   local comp = {}
   b.comp = comp
   function comp:get_top_layer_elevation() return b.base + b.index end
   function comp:get_water_level() return b.level end
   comp._sv = { _top_layer = { get = function() return { get_area = function() return b.area end } end } }
   function comp:remove_water(v)
      rec('remove_water', b._name, string.format('%.4f', v))
      local new = b.level - v / b.area
      while new < b.base + b.index and b.index > 0 do b.index = b.index - 1 end
      if new < b.base + b.index then new = b.base + b.index end              -- a one-layer body cannot go lower
      b.level = new
   end
   function comp:get_location() return { y = b.base } end
   function comp:get_region() return { get = function() return { get_area = function() return b.area * (b.index + 1) end } end } end
   function comp:merge_with(mergee, allow)
      local other = mergee:add_component('stonehearth:water')
      rec('merge_with', b._name, mergee._name, tostring(allow), self:get_top_layer_elevation(), other:get_top_layer_elevation())
      if not allow and self:get_top_layer_elevation() ~= other:get_top_layer_elevation() then
         error('assertion failed!')                                           -- _merge_regions' "layers must be at same level"
      end
   end
   function b:add_component(n) assert(n == 'stonehearth:water'); return comp end
   return b
end
local function snapshot(a, c) return string.format('%s:%d/%.4f %s:%d/%.4f', a._name, a.base + a.index, a.level, c._name, c.base + c.index, c.level) end

-- A: random equal-level merges
local seed = 777
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
local function frac() return (rnd(1000) - 1) / 1000 end
local function random_pair()
   local top = rnd(6) + 2
   local base1, base2 = rnd(top + 1) - 1, rnd(top) - 1          -- base1 == top: a one-layer body
   local lvl = top + frac() * 0.999
   local i1 = top - base1
   local i2 = top - base2
   if rnd(2) == 1 then i2 = i2 - 1 end                                         -- different top layers, same-ish level
   if i2 < 0 then i2 = 0 end
   return { 'a', base1, i1, lvl, rnd(20) }, { 'b', base2, i2, base2 + i2 + frac() * 0.999, rnd(20) }
end
local merged, asserted = 0, 0
local OFF = { config = { [SWITCH] = 0 } }      -- stock: the patch off
local ONW = { config = { [SWITCH] = 1 } }      -- the patch switched on
for round = 1, 2000 do
   local s1, s2 = random_pair()
   world(OFF)
   local a1, b1 = body(unpack(s1)), body(unpack(s2))
   local ok1 = pcall(W.stock.merge, W.svc, a1, b1, false)
   local c1, snap1 = table.concat(W.calls, '|'), snapshot(a1, b1)
   world(ONW)
   local a2, b2 = body(unpack(s1)), body(unpack(s2))
   local ok2, e2 = pcall(W.HS.merge_water_bodies, W.svc, a2, b2, false)
   local c2, snap2 = table.concat(W.calls, '|'), snapshot(a2, b2)
   expect(ok2, 'A: round ' .. round .. ': patched never raises: ' .. tostring(e2))
   if ok1 then
      merged = merged + 1
      expect(c1 == c2, 'A: round ' .. round .. ': same calls\n stock: ' .. c1 .. '\n ours:  ' .. c2)
      expect(snap1 == snap2, 'A: same levels')
      expect(rawget(W.svc, '_stonehearth_expanded_merge_uneven') == nil, 'A: no uneven flag left')
   else
      asserted = asserted + 1
      expect(c2:find('merge_with %a+ %a+ true'), 'A: round ' .. round .. ': stock asserted, patched merged unevenly: ' .. c2)
   end
end
expect(merged > 500 and asserted > 50, string.format('A: both cases covered (%d merged, %d stock asserts)', merged, asserted))

-- B: the one-layer body
world(OFF)
local film, pond = body('film', 5, 0, 5.02, 4), body('pond', 0, 4, 4.99, 30)
local ok = pcall(W.stock.merge, W.svc, film, pond, false)
expect(not ok, 'B: stock asserts')
expect(not pcall(W.stock.merge, W.svc, film, pond, false), 'B: and again on the next try (every water tick)')
world(ONW)
film, pond = body('film', 5, 0, 5.02, 4), body('pond', 0, 4, 4.99, 30)
W.HS.merge_water_bodies(W.svc, film, pond, false)
expect(table.concat(W.calls, '|'):find('merge_with pond film true', 1, true) or table.concat(W.calls, '|'):find('merge_with film pond true', 1, true),
      'B: merged unevenly: ' .. table.concat(W.calls, '|'))
expect(count('stonehearth_expanded_ace: water_merge_level: two water bodies at one level could not be lined up') == 1, 'B: one log line')
W.calls = {}
local x, y = body('x', 0, 3, 3.5, 10), body('y', 0, 3, 3.6, 10)
W.HS.merge_water_bodies(W.svc, x, y, false)
expect(table.concat(W.calls, '|'):find('false', 1, true), 'B: the next normal merge is not uneven: ' .. table.concat(W.calls, '|'))

-- C: bounded merges
for round = 1, 200 do
   local s1, s2 = random_pair()
   world(OFF)
   local a1, b1 = body(unpack(s1)), body(unpack(s2))
   pcall(W.stock.merge, W.svc, a1, b1, true)
   local c1 = table.concat(W.calls, '|')
   world(ONW)
   local a2, b2 = body(unpack(s1)), body(unpack(s2))
   pcall(W.HS.merge_water_bodies, W.svc, a2, b2, true)
   expect(c1 == table.concat(W.calls, '|'), 'C: bounded merge same calls')
end

-- D
local TAG = 'stonehearth_expanded_ace: water_merge_level: '
world()
expect(W.HS._pre_merge_fixup ~= W.stock.fixup and has(TAG .. 'applied') and has(TAG .. 'on (a merge'), 'D: on by default (since 2026-12-05)')
for _, v in ipairs({ 0, '0', false, 'off' }) do
   world({ config = { [SWITCH] = v } })
   expect(W.HS._pre_merge_fixup == W.stock.fixup and has(TAG .. 'NOT applied (off (' .. SWITCH .. ' = 0; default 1))'), 'D: off by setting ' .. tostring(v))
end
world({ other_mod = {} })   -- The other mod installed, the switch at its default (on)
expect(W.HS._pre_merge_fixup == W.stock.fixup and has(TAG .. 'NOT applied (another mod is installed)'), 'D: the other mod')
world({ config = ONW.config, src = '\n' .. STOCK_SRC })
expect(W.HS._pre_merge_fixup == W.stock.fixup and has(TAG .. 'NOT applied (HydrologyService is not the stock one'), 'D: moved')
world({ config = ONW.config, no_ace = true })
expect(W.HS._pre_merge_fixup == W.stock.fixup and W.HS._merge_water_bodies_impl == W.stock.impl and not has('water_merge_level'), 'D: without ACE nothing changes')
world(ONW)
expect(has(TAG .. 'applied') and has(TAG .. 'on (a merge'), 'D: switched on: applied')
if BUGFIX_SRC then
   world({ bugfix = true, config = { ['mods.stonehearth_expanded_bugfix.water_merge_level'] = true } })
   expect(W.HS._pre_merge_fixup == W.stock.fixup and W.HS._merge_water_bodies_impl == W.stock.impl and not has('water_merge_level'),
         'D: stonehearth_expanded_bugfix no longer has the guard, also with its old key set')
end

print(string.format('PASS (%d stock merges identical, %d stock asserts merged unevenly)', merged, asserted))

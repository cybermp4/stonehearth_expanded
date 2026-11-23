-- Offline test for the B10 V-469 fix in patches\smod\stonehearth\components\building2\client_building.lua (client,
-- error path only). Loads the real stock 1.1.0.949 file and our patched copy and runs ClientBuilding's client_activate /
-- destroy against fake traces and a fake event bus, then:
--  A. terrain already there, or terrain ready before the building goes: both versions place the active-building
--     entity once, at the same point, and destroy it once (identical call logs)
--  B. the building destroyed while the client still waits for the terrain (a load), then terrain ready: stock calls
--     place_entity_at_exact_location with the cleared (nil) entity, which raises; patched has dropped the listener:
--     no call, no error
--  C. several buildings, random orders of activate / destroy / terrain ready: patched never raises, places only live
--     buildings, and leaves no terrain listener behind
-- Usage: luarun.exe <lua dll> client_building_terrain_test.lua <stock client_building.lua> <patched client_building.lua>
local STOCK_PATH, PATCHED_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, PATCHED_SRC = read(STOCK_PATH), read(PATCHED_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function rec(...) local t = {} for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end W.calls[#W.calls + 1] = table.concat(t, ' ') end

local function trace_obj()
   local t = {}
   for _, m in ipairs({ 'on_added', 'on_removed', 'on_changed', 'push_object_state' }) do t[m] = function(self) return self end end
   t.destroy = function() end
   return t
end
local function world(src)
   W = { calls = {}, listeners = {}, next_entity = 0 }
   _G.class = class
   _G._radiant = { dm = { TraceCategories = {} }, csg = { Point3 = { zero = 'origin' }, Region3 = {}, Cube3 = {}, Color4 = {} } }
   _G.require = function(p)
      if p == 'lib.building.fixture_data' then return {} end
      error('unexpected require ' .. tostring(p))
   end
   _G.radiant = {
      is_server = false,
      log = { create_logger = function() return nolog end },
      alloc_number_map = function() return { trace_changes = function() return trace_obj() end } end,
      entities = {
         create_entity = function(uri)
            W.next_entity = W.next_entity + 1
            local id = W.next_entity
            local comp = setmetatable({}, { __index = function() return function() end end })
            rec('create', id)
            return { _id = id, get = function() return comp end }
         end,
         destroy_entity = function(e) rec('destroy', e._id) end,
      },
      terrain = { place_entity_at_exact_location = function(e, p)
         if e == nil then error('No matching overload found, candidates: place_entity_at_exact_location(Entity, Point3)') end
         rec('place', e._id, p)
      end },
      events = {
         UNLISTEN = 'UNLISTEN',
         listen = function(obj, ev, a, b)
            local l = { ev = ev, fn = b and function(...) return b(a, ...) end or a, alive = true }
            W.listeners[#W.listeners + 1] = l
            return { destroy = function() l.alive = false end }
         end,
      },
   }
   radiant.events.listen_once = function(object, event, obj, method)        -- as radiant/modules/events.lua:155-164
      return radiant.events.listen(object, event, function(...)
            if method then method(obj, ...) else obj(...) end
            return radiant.events.UNLISTEN
         end)
   end
   W.CB = assert(loadstring(src, '@stonehearth/components/building2/client_building.lua'))()
end
local function fire(ev)
   for _, l in ipairs(W.listeners) do
      if l.alive and l.ev == ev then
         if l.fn() == 'UNLISTEN' then l.alive = false end
      end
   end
end
local function building()
   local b = setmetatable({ _sv = { blueprints = radiant.alloc_number_map(), player_id = 'player_1', support_region = { trace = function() return trace_obj() end } },
                            __saved_variables = { get_data = function() return { player_id = 'player_1' } end, trace_data = function() return trace_obj() end } },
                          W.CB)
   return b
end
local function expect(c, m) if not c then error('FAILED: ' .. m, 2) end end
local function live_terrain_listeners()
   local n = 0
   for _, l in ipairs(W.listeners) do if l.alive and l.ev == 'radiant:client:terrain_ready' then n = n + 1 end end
   return n
end
local function scenario(src, steps)
   world(src)
   local b
   radiant._root_entity = steps.root and {} or nil
   b = building()
   b:client_activate()
   local ok, err = true, nil
   for _, s in ipairs(steps) do
      if s == 'terrain' then
         ok, err = pcall(fire, 'radiant:client:terrain_ready')
         if not ok then break end
      elseif s == 'destroy' then
         b:destroy()
      end
   end
   return ok, err, table.concat(W.calls, '|')
end

-- A
for _, steps in ipairs({ { root = true, 'destroy' }, { 'terrain', 'destroy' }, { 'terrain', 'terrain', 'destroy' } }) do
   local ok1, e1, c1 = scenario(STOCK_SRC, steps)
   local ok2, e2, c2 = scenario(PATCHED_SRC, steps)
   expect(ok1 and ok2, 'A: no errors: ' .. tostring(e1) .. ' / ' .. tostring(e2))
   expect(c1 == c2, 'A: same calls\n stock: ' .. c1 .. '\n ours:  ' .. c2)
   expect(c2:find('place 1 origin', 1, true), 'A: placed once: ' .. c2)
end

-- B
local ok1, e1 = scenario(STOCK_SRC, { 'destroy', 'terrain' })
expect(not ok1 and tostring(e1):find('No matching overload', 1, true), 'B: stock raises at terrain ready: ' .. tostring(e1))
local ok2, e2, c2 = scenario(PATCHED_SRC, { 'destroy', 'terrain' })
expect(ok2 and not c2:find('place', 1, true), 'B: patched: no place, no error: ' .. tostring(e2) .. ' ' .. c2)
expect(live_terrain_listeners() == 0, 'B: no terrain listener left')
-- the listener goes with destroy itself (not only because listen_once ends it at terrain ready)
for _, src in ipairs({ STOCK_SRC, PATCHED_SRC }) do
   world(src)
   radiant._root_entity = nil
   local b = building()
   b:client_activate()
   expect(live_terrain_listeners() == 1, 'B: waiting for the terrain: one listener')
   b:destroy()
   if src == STOCK_SRC then
      expect(live_terrain_listeners() == 1, 'B: stock keeps the listener after destroy')
   else
      expect(live_terrain_listeners() == 0, 'B: patched drops the listener in destroy, before terrain ready')
   end
end

-- C
local seed = 3
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
for round = 1, 300 do
   world(PATCHED_SRC)
   radiant._root_entity = nil
   local blds, alive, ids = {}, {}, {}
   for i = 1, rnd(4) do
      blds[i] = building(); blds[i]:client_activate(); alive[i] = true
      ids[i] = blds[i]._building_active_entity._id
   end
   local terrain_fired = false
   local alive_at_terrain = {}
   for step = 1, 6 do
      local i = rnd(#blds)
      if rnd(3) == 1 and not terrain_fired then
         for k = 1, #blds do alive_at_terrain[k] = alive[k] end
         local ok = pcall(fire, 'radiant:client:terrain_ready')
         expect(ok, 'C: terrain ready never raises')
         terrain_fired = true
      elseif alive[i] then
         blds[i]:destroy(); alive[i] = false
         if not terrain_fired then
            local n_alive = 0
            for k = 1, #blds do if alive[k] then n_alive = n_alive + 1 end end
            expect(live_terrain_listeners() == n_alive, 'C: one listener per building still waiting, after each destroy')
         end
      end
   end
   if not terrain_fired then
      for k = 1, #blds do alive_at_terrain[k] = alive[k] end
      expect(pcall(fire, 'radiant:client:terrain_ready'), 'C: late terrain ready never raises')
   end
   expect(live_terrain_listeners() == 0, 'C: no terrain listener left after terrain ready')
   local calls = table.concat(W.calls, '|') .. '|'
   for k = 1, #blds do
      local _, places = calls:gsub('place ' .. ids[k] .. ' ', '')
      expect(places == (alive_at_terrain[k] and 1 or 0), string.format('C: building %d placed %d times (alive at terrain ready: %s)',
            k, places, tostring(alive_at_terrain[k])))
   end
end

print('PASS')

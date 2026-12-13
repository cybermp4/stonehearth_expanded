-- Offline test for stonehearth_expanded_ace field_season_listener (PATCH 217, on by default; the other mod's fix; the user's yes
-- 2026-12-12 by the rule "yes if that is what ACE meant").
-- ACE's real FarmerField functions (monkey_patches/ace_farmer_field_component.lua 0.9.6.23: _create_climate_listeners 742-764,
-- _destroy_climate_listeners 766-779, _update_season 806-824) are loaded at their own line numbers in a chunk named like
-- ACE's file, into a class the mod sees; the mod is loaded from its file and applied as in game (ACE's required_loaded).
-- The seasons service fires 'stonehearth:seasons:changed' on itself, as ACE's seasons_service.lua:323/355/431 do.
--  A. ACE as shipped: a season change reaches no field (its listener is on `radiant`), the field keeps its first season;
--  B. ours: every season change reaches the field once (sunlight / humidity follow), `radiant` events do not; ACE's own
--     first _update_season call, its weather listener and its sunlight timer as before;
--  C. ACE's _destroy_climate_listeners removes ours; making the listeners again leaves exactly one season listener;
--  D. switch 0: off, ACE's function in its slot; another mod's function in the slot: stands down; no class: stands down;
--  E. The other mod first (a pass-through in a chunk named like the other mod's v254_field.lua over ACE's): ours takes the slot over ACE's
--     function as it was when the mod file loaded, the stand-in is never called; the other mod first over another mod's function:
--     The other mod's kept; the other mod installed, ours first: applied, nothing taken;
--  F. the published counters, the log lines, ORDER and APPLY.
-- Usage: luarun.exe <lua dll> field_season_listener_test.lua <ACE stonehearth_ace dir> <stonehearth_expanded_ace_server.lua>
--        [mutation]   mutation = object | take | atload | over156 (each must FAIL)
local A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local FF_FILE = 'stonehearth_ace/monkey_patches/ace_farmer_field_component.lua'
local FF_MOD = 'stonehearth.components.farmer_field.farmer_field_component'
local FF_LINES = {}
for l in (read(A .. '/monkey_patches/ace_farmer_field_component.lua') .. '\n'):gmatch('([^\n]*)\n') do FF_LINES[#FF_LINES + 1] = l end
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   object = { "      self._season_listener = radiant.events.listen(seasons, 'stonehearth:seasons:changed', function()",
              "      self._season_listener = radiant.events.listen(radiant, 'stonehearth:seasons:changed', function()" },
   take = { '         ace, took = at_load, true\n      elseif', '         ace, took = now, true\n      elseif' },
   over156 = { "      elseif rawget(_G, OTHER_MOD) ~= nil and twin_holds(now, 'v156_probe.lua') then", "      elseif false then" },
   atload = { "      if rawget(_G, OTHER_MOD) ~= nil and twin_holds(now, 'v254_field.lua') and type(at_load) == 'function' then",
              "      if rawget(_G, OTHER_MOD) ~= nil and twin_holds(now, 'v254_field.lua') then" },
}
if MUTATION then
   assert(MUTATIONS[MUTATION], 'unknown mutation ' .. MUTATION)
   mutate(MUTATIONS[MUTATION][1], MUTATIONS[MUTATION][2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end

-- ACE's three functions at their own lines (line 1 binds the class; the rest of the file is blank lines). The lines are
-- found by name, so any ACE 0.9.6.21b-0.9.6.23 layout loads (0.9.6.21b-0.9.6.22b: 3 lines earlier).
local function line_of(text)
   local at
   for i, l in ipairs(FF_LINES) do if l:find(text, 1, true) == 1 then assert(not at, 'twice: ' .. text); at = i end end
   return assert(at, 'not in ACE\'s ace_farmer_field_component.lua: ' .. text)
end
local function end_of(first) for i = first + 1, #FF_LINES do if FF_LINES[i]:find('^end') then return i end end error('no end after ' .. first) end
local C1 = line_of('function AceFarmerFieldComponent:_create_climate_listeners()')
local D1 = line_of('function AceFarmerFieldComponent:_destroy_climate_listeners()')
local U1 = line_of('function AceFarmerFieldComponent:_update_season()')
local C2, D2, U2 = end_of(C1), end_of(D1), end_of(U1)
local function ace_chunk()
   local out = { 'local AceFarmerFieldComponent = ...' }
   for i = 2, math.max(C2, D2, U2) do
      out[i] = ((i >= C1 and i <= C2) or (i >= D1 and i <= D2) or (i >= U1 and i <= U2)) and FF_LINES[i] or ''
   end
   return table.concat(out, '\n')
end
local ACE_SRC = ace_chunk()
local function load_ff()
   local FF = {}
   assert(loadstring(ACE_SRC, '@' .. FF_FILE))(FF)
   return FF
end

-- events: listeners per (object, event); trigger calls them in order
local W = { log = {} }
local LISTENERS = {}
local function listen(obj, ev, a, b)
   local fn = b and function(...) return b(a, ...) end or a
   local rec = { obj = obj, ev = ev, fn = fn, alive = true }
   LISTENERS[#LISTENERS + 1] = rec
   if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() fn() end end
   return { destroy = function() rec.alive = false end }
end
local function trigger(obj, ev)
   local n = 0
   for _, r in ipairs(LISTENERS) do if r.alive and r.obj == obj and r.ev == ev then n = n + 1; r.fn() end end
   return n
end
local function alive(obj, ev)
   local n = 0
   for _, r in ipairs(LISTENERS) do if r.alive and r.obj == obj and r.ev == ev then n = n + 1 end end
   return n
end
local SEASONS = { current = { sunlight = 1, humidity = 0 } }
function SEASONS:get_current_season() return self.current end
local timers = 0
_G._radiant = { csg = { Point3 = setmetatable({}, { __call = function() return {} end }) } }
_G.stonehearth = { seasons = SEASONS,
                   calendar = { set_interval = function() timers = timers + 1; local t = { alive = true }; t.destroy = function() t.alive = false end; return t end },
                   constants = { farming = { SUNLIGHT_CHECK_FREQUENCY = '3h' } } }
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local FF_OURS
_G.radiant = {
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_field_season_listener' and W.on ~= nil then return W.on end return d end,
            is_number = function(v) return type(v) == 'number' end, is_string = function(v) return type(v) == 'string' end },
   events = { listen = listen, trigger = function() end, trigger_async = function() end },
   get_realtime = function() return 0 end,
   mods = { require = function(p) if p == FF_MOD and FF_OURS then return FF_OURS end return nil end,
            load_script = function(p) error('not stubbed ' .. tostring(p)) end },
}
_G.class = function() local c = {}; c.__index = c; return c end

local function apply(o)
   o = o or {}
   W.log, W.on = {}, o.on
   LISTENERS = {}
   _G.stonehearth_expanded_ace = nil
   _G.aoc = o.other_mod and {} or nil
   FF_OURS = (not o.no_class) and load_ff() or nil
   if o.before then o.before(FF_OURS) end
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   if o.between then o.between(FF_OURS) end
   W.required_loaded()
   return FF_OURS
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function fn_in(chunk, inner) return assert(loadstring('local f = ...; return function(...) if f then return f(...) end end', '@' .. chunk))(inner) end
local function src_of(fn) local i = type(fn) == 'function' and debug.getinfo(fn, 'S'); return i and i.source or tostring(fn) end

-- a field: ACE's functions, its own climate update recorded
local function new_field(FF)
   local f = setmetatable({ _sv = {}, updates = 0 }, { __index = FF })
   f._update_weather = function() end
   f._check_sky_visibility = function() end
   f._update_climate = function(self) self.updates = self.updates + 1 end
   return f
end
local SPRING, SUMMER, AUTUMN, WINTER = { sunlight = 1, humidity = 0.2 }, { sunlight = 1.3, humidity = 0 }, { sunlight = 0.9, humidity = 0.4 }, { sunlight = 0.5, humidity = 0.1 }

-- A: ACE as shipped ------------------------------------------------------------------------------------------------------
do
   LISTENERS = {}
   local FF = load_ff()
   SEASONS.current = SPRING
   local f = new_field(FF)
   f:_create_climate_listeners()
   SEASONS.current = SUMMER
   local reached = trigger(SEASONS, 'stonehearth:seasons:changed')
   expect(reached == 0 and f._season_sunlight == SPRING.sunlight and f._season_humidity == SPRING.humidity,
          'A: ACE as shipped: the season change reaches no field, it keeps spring (' .. reached .. ', ' .. tostring(f._season_sunlight) .. ')')
   expect(alive(radiant, 'stonehearth:seasons:changed') == 1, 'A: ACE\'s listener sits on radiant')
end

-- B / C: ours --------------------------------------------------------------------------------------------------------------
do
   SEASONS.current = SPRING
   local FF = apply({})
   expect(has('field_season_listener: on (farm fields follow the season change; ACE listened on the wrong object)') and not has('another mod loaded first'),
          'B: applied, its line')
   expect(src_of(FF._create_climate_listeners):find('stonehearth_expanded_ace', 1, true) ~= nil, 'B: the slot holds ours')
   local fields = {}
   for i = 1, 5 do fields[i] = new_field(FF); fields[i]:_create_climate_listeners() end
   local first_ok = true
   for _, f in ipairs(fields) do if f._season_sunlight ~= SPRING.sunlight or f.updates ~= 1 then first_ok = false end end
   expect(first_ok, 'B: ACE\'s own first _update_season call (spring, one climate update per field)')
   expect(timers == 5 + 1 and alive(radiant, 'stonehearth_ace:weather_state_started') == 5 and alive(radiant, 'stonehearth:seasons:changed') == 0
          and alive(SEASONS, 'stonehearth:seasons:changed') == 5,
          string.format('B: per field one sunlight timer, the weather listener on radiant, the season listener on the seasons service (%d %d %d %d)',
                timers, alive(radiant, 'stonehearth_ace:weather_state_started'), alive(radiant, 'stonehearth:seasons:changed'), alive(SEASONS, 'stonehearth:seasons:changed')))
   local seq_ok = true
   for _, s in ipairs({ SUMMER, AUTUMN, WINTER, SPRING }) do
      SEASONS.current = s
      if trigger(SEASONS, 'stonehearth:seasons:changed') ~= 5 then seq_ok = false end
      for _, f in ipairs(fields) do if f._season_sunlight ~= s.sunlight or f._season_humidity ~= s.humidity then seq_ok = false end end
   end
   expect(seq_ok and fields[1].updates == 5, 'B: four season changes reach every field once each; sunlight / humidity follow (' .. fields[1].updates .. ' updates)')
   expect(trigger(radiant, 'stonehearth:seasons:changed') == 0, 'B: an event on radiant reaches no field')
   local n = stonehearth_expanded_ace._field_season_listener
   expect(n and n.moved == 5 and n.no_listener == 0, 'B: counters (' .. tostring(n and n.moved) .. ')')
   expect(has('field_season_listener: patched code is running'), 'B: the first-run line')
   -- C: destroy / make again
   fields[1]:_destroy_climate_listeners()
   expect(alive(SEASONS, 'stonehearth:seasons:changed') == 4 and fields[1]._season_listener == nil, 'C: ACE\'s destroy removes ours')
   fields[2]:_create_climate_listeners()
   expect(alive(SEASONS, 'stonehearth:seasons:changed') == 4 and alive(radiant, 'stonehearth:seasons:changed') == 0,
          'C: making the listeners again leaves exactly one season listener per field')
end

-- D: switch 0 / another mod's function / no class -------------------------------------------------------------------------
do
   local ace_fn
   local FF = apply({ on = 0, before = function(F) ace_fn = F._create_climate_listeners end })
   expect(FF._create_climate_listeners == ace_fn and has('stonehearth_expanded_field_season_listener = 0; default 1'), 'D: switch 0: off, ACE\'s function in the slot')
   local other
   FF = apply({ before = function(F) other = fn_in('other_mod/field.lua', F._create_climate_listeners); F._create_climate_listeners = other end })
   expect(FF._create_climate_listeners == other and has('FarmerFieldComponent:_create_climate_listeners is not the ACE 0.9.6.21b-0.9.6.23 one'),
          'D: another mod\'s function in the slot: stands down')
   apply({ no_class = true })
   expect(has('no FarmerFieldComponent class'), 'D: no class: stands down')
end

-- E: the other mod --------------------------------------------------------------------------------------------------------------------
do
   local calls, stand_in = 0, nil
   SEASONS.current = SPRING
   local FF = apply({ other_mod = true, between = function(F)                  -- The other mod's install after our file loaded
      local inner = F._create_climate_listeners
      stand_in = fn_in('aoc/patches/v254_field.lua', function(...) calls = calls + 1; return inner(...) end)
      F._create_climate_listeners = stand_in
   end })
   expect(FF._create_climate_listeners ~= stand_in and src_of(FF._create_climate_listeners):find('stonehearth_expanded_ace', 1, true) ~= nil
          and has('another mod loaded first: ours took FarmerFieldComponent:_create_climate_listeners from its fix of the same bug (v254_field.lua)'),
          'E: the other mod first: ours takes the twin\'s slot, said in the log')
   local f = new_field(FF)
   f:_create_climate_listeners()
   SEASONS.current = WINTER
   trigger(SEASONS, 'stonehearth:seasons:changed')
   expect(calls == 0 and f._season_sunlight == WINTER.sunlight, 'E: the other mod first: the field follows the season, the stand-in never called (' .. calls .. ')')
   FF = apply({ other_mod = true, before = function(F) F._create_climate_listeners = fn_in('other_mod/field.lua', F._create_climate_listeners) end,
                between = function(F) stand_in = fn_in('aoc/patches/v254_field.lua', F._create_climate_listeners); F._create_climate_listeners = stand_in end })
   expect(FF._create_climate_listeners == stand_in and has('another mod\'s fix holds it and ACE\'s was not there when this file loaded: the other mod\'s fix of this bug is the one used'),
          'E: the other mod first over another mod\'s function: the other mod\'s fix kept, said in the log')
   FF = apply({ other_mod = true })
   expect(src_of(FF._create_climate_listeners):find('stonehearth_expanded_ace', 1, true) ~= nil and has('field_season_listener: on (') and not has('another mod loaded first'),
          'E: the other mod installed, ours first: applied, nothing taken')
   -- The other mod's fix (a different fix) wraps ACE's function and calls it through: ours runs over it, the twin kept; installed
   -- before our file loaded (as in the game run 20261212_130727) and after it
   for _, when in ipairs({ 'before', 'between' }) do
      local v156_calls, v156 = 0, nil
      SEASONS.current = SPRING
      local opts = { other_mod = true }
      opts[when] = function(F)
         local inner = F._create_climate_listeners
         v156 = fn_in('aoc/patches/v156_probe.lua', function(self, ...) v156_calls = v156_calls + 1; self._inner_wrap_seen = true; return inner(self, ...) end)
         F._create_climate_listeners = v156
      end
      FF = apply(opts)
      expect(FF._create_climate_listeners ~= v156 and src_of(FF._create_climate_listeners):find('stonehearth_expanded_ace', 1, true) ~= nil
             and has('another mod loaded first: ours runs over its fix of another bug (v156_probe.lua, kept)'),
             'E2 (' .. when .. '): the other mod\'s fix in the slot: ours runs over it, said in the log')
      local g = new_field(FF)
      g:_create_climate_listeners()
      SEASONS.current = WINTER
      trigger(SEASONS, 'stonehearth:seasons:changed')
      expect(v156_calls == 1 and g._inner_wrap_seen == true and g._season_sunlight == WINTER.sunlight,
             'E2 (' .. when .. '): the twin still runs once (' .. v156_calls .. ') and the field follows the season')
   end
end

-- F: the fix is in the mod's lists
expect(MOD_SRC:find("'field_season_listener', 'stack_expiry_modifiers' }", 1, true) ~= nil
       and MOD_SRC:find('   field_season_listener = LATE_FIXES.field_season_listener,', 1, true) ~= nil, 'F: field_season_listener in ORDER and APPLY')

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))

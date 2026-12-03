-- Offline test for stonehearth_expanded_bugfix threat_menace_listener (on by default: an AI decision change, user yes
-- 2026-11-28; Beta 4 heap census, run 20261128_073657: avoid_threatening_entities_observer.lua:248 listeners
-- 4.0k -> 6.6k in 30 min). Loads the REAL stock avoid_threatening_entities_observer.lua and the REAL
-- stonehearth_expanded_bugfix_server.lua with a fake event system; the observer's _check_avoid_entity and
-- _is_threatening are recorded / decided by the test (instance fields).
--  A. off (switch false), the stock leak and its effect reproduced: after the threat leaves sight its menace listener is
--     still live and a menace change still makes the citizen check avoiding it; every new sighting adds another one
--  B. on by default: a watched threat's menace change works as in stock; leaving sight takes the listener down (no more checks); a
--     new sighting makes exactly one; the observer's destroy takes everything down; the location trace as stock
--  C. a moved stock function / AOC -> not applied; D. ACE's class library (destroy as __user_destroy) -> applied
-- Usage: luarun.exe <lua dll> threat_menace_listener_test.lua <stock avoid_threatening_entities_observer.lua> <stonehearth_expanded_bugfix_server.lua>
local OBS_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local OBS_SRC, MOD_SRC = read(OBS_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, listeners = {}, traces = {}, cfg = {} }
local function class()
   local c = {}; c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then o:__init(...) end; return o end })
end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
nolog.set_prefix = function() return nolog end
nolog.set_entity = function() return nolog end
local NEXT_ID = 100
local function entity(name)
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, name = name, valid = true }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   return e
end
local function listen(obj, ev, a, b)
   local l = { obj = obj, ev = ev, self_ = b and a or nil, fn = b or a, dead = false }
   function l:destroy() self.dead = true end
   W.listeners[#W.listeners + 1] = l
   return l
end
local function emit(obj, ev, args)
   for _, l in ipairs(W.listeners) do
      if not l.dead and l.obj == obj and l.ev == ev then if l.self_ then l.fn(l.self_, args) else l.fn(args) end end
   end
end
local MENACE = 'stonehearth:attribute_changed:menace'
local function live_menace(t) local n = 0 for _, l in ipairs(W.listeners) do if not l.dead and l.ev == MENACE and (not t or l.obj == t) then n = n + 1 end end return n end
local function live_traces() local n = 0 for _, t in ipairs(W.traces) do if not t.dead then n = n + 1 end end return n end
_G.class = class
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },
   util = { get_config = function(_, d) return d end,
            get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and (ev == 'radiant:required_loaded' or ev == 'stonehearth_ace:server:required_loaded') then W.required_loaded = function() b(a) end end
                 return listen(obj, ev, a, b) end,
              listen_once = function() return { destroy = function() end } end,
              trigger_async = function() end, trigger = function(obj, ev, args) emit(obj, ev, args) end },
   entities = { get_attribute = function() return 0 end,
                trace_grid_location = function(e)
                   local tr = { owner = e, dead = false }
                   function tr:on_changed(fn) self.fn = fn; return self end
                   function tr:destroy() self.dead = true end
                   W.traces[#W.traces + 1] = tr
                   return tr
                end },
   math = { INFINITY = 1e30 },
   set_realtime_interval = function() return { destroy = function() end } end,
   get_realtime = function() return 0 end,
}
_G.stonehearth = { constants = {} }
local function load_obs(src)
   local ATE = assert(loadstring(src or OBS_SRC, '@stonehearth/ai/observers/avoid_threatening_entities_observer.lua'))()
   assert(type(ATE) == 'table' and ATE._observe_threat, 'stock AvoidThreateningEntities')
   return ATE
end
local function apply(ATE, cfg, aoc)
   W.log, W.cfg = {}, cfg or {}
   _G.aoc = aoc and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   radiant.mods = { load_script = function(p) error('not stubbed ' .. tostring(p)) end,
                    require = function(p) if p == 'stonehearth.ai.observers.avoid_threatening_entities_observer' then return ATE end return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local ON = { ['mods.stonehearth_expanded_bugfix.threat_menace_listener'] = true }
-- an observer without its engine traces (activate's sensor / panic / amenity parts are not needed here)
local function observer(ATE)
   W.listeners, W.traces = {}, {}
   local citizen = entity('citizen')
   local o = setmetatable({ _sv = { _entity = citizen }, _entity = citizen, _entity_traces = {}, _threats = {}, _entity_hostility = {} }, ATE)
   o.checks = {}
   o._check_avoid_entity = function(self, t) self.checks[#self.checks + 1] = t end
   o._is_threatening = function() return true end
   return o
end

-- A. off: the stock leak and what the leaked listeners still do
do
   local ATE = load_obs()
   local stock_observe = ATE._observe_threat
   apply(ATE, { ['mods.stonehearth_expanded_bugfix.threat_menace_listener'] = false })
   expect(has('threat_menace_listener: NOT applied (off (mods.stonehearth_expanded_bugfix.threat_menace_listener = false; default true))') and ATE._observe_threat == stock_observe, 'A: off, stock untouched')
   local o, t = observer(ATE), entity('goblin')
   o:_observe_threat(t)
   expect(live_menace(t) == 1 and live_traces() == 1, 'A: watching: one menace listener, one location trace')
   o:_unobserve_threat(t:get_id())
   expect(live_menace(t) == 1 and live_traces() == 0, 'A: left sight: the location trace goes, the menace listener stays (the leak)')
   emit(t, MENACE)
   expect(#o.checks == 1 and o.checks[1] == t, 'A: a menace change of a threat out of sight still makes the citizen check avoiding it')
   o:_observe_threat(t); o:_unobserve_threat(t:get_id()); o:_observe_threat(t)
   expect(live_menace(t) == 3, 'A: every sighting adds one')
   o.checks = {}
   emit(t, MENACE)
   expect(#o.checks == 3, 'A: one check per past sighting')
   o:destroy()
   expect(live_menace(t) == 3, 'A: the observer\'s destroy leaves them all')
end
print('A ok')

-- B. on by default
do
   local ATE = load_obs()
   apply(ATE)
   expect(has('threat_menace_listener: applied'), 'B: applied by default')
   local o, t, u = observer(ATE), entity('goblin'), entity('wolf')
   o:_observe_threat(t)
   expect(live_menace(t) == 1 and live_traces() == 1 and o._threats[t:get_id()] ~= nil, 'B: watching: as stock (one listener, one trace, a tracker)')
   expect(has('threat_menace_listener: patched code is running: 1 menace listeners kept'), 'B: log line')
   emit(t, MENACE)
   expect(#o.checks == 1 and o.checks[1] == t, 'B: a watched threat\'s menace change: the check as in stock')
   o:_observe_threat(t)
   expect(live_menace(t) == 1, 'B: observing a watched threat again makes nothing (stock)')
   o:_unobserve_threat(t:get_id())
   expect(live_menace(t) == 0 and live_traces() == 0 and o._threats[t:get_id()] == nil, 'B: left sight: the listener goes with the trace')
   emit(t, MENACE)
   expect(#o.checks == 1, 'B: no check for a threat out of sight')
   o:_observe_threat(t); o:_observe_threat(u)
   expect(live_menace(t) == 1 and live_menace(u) == 1, 'B: a new sighting makes exactly one')
   o:destroy()
   expect(live_menace() == 0 and live_traces() == 0, 'B: the observer\'s destroy takes everything down')
   expect(radiant.events.listen ~= nil and radiant.events.listen(entity('x'), 'e', function() end) ~= nil, 'B: radiant.events.listen restored')
end
print('B ok')

-- C. moved stock function / AOC
do
   local moved = OBS_SRC:gsub('function AvoidThreateningEntities:_unobserve_threat%(id%)', '\nfunction AvoidThreateningEntities:_unobserve_threat(id)', 1)
   local ATE = load_obs(moved)
   local so = ATE._observe_threat
   apply(ATE, ON)
   expect(has('threat_menace_listener: NOT applied (AvoidThreateningEntities is not the stock one') and ATE._observe_threat == so, 'C: moved -> not applied')
   local ATE2 = load_obs()
   local so2 = ATE2._observe_threat
   apply(ATE2, ON, true)
   expect(has('threat_menace_listener: NOT applied (AOC is installed)') and ATE2._observe_threat == so2, 'C: AOC -> not applied')
end
print('C ok')

-- D. ACE's class library: destroy at __user_destroy
do
   local ATE = load_obs()
   rawset(ATE, '__user_destroy', ATE.destroy)
   ATE.destroy = function(self) return ATE.__user_destroy(self) end
   apply(ATE, ON)
   expect(has('threat_menace_listener: applied'), 'D: applied with ACE\'s class library')
   local o, t = observer(ATE), entity('goblin')
   o:_observe_threat(t)
   o:destroy()
   expect(live_menace() == 0, 'D: destroy takes the listener down')
end
print('D ok')
print('PASS')

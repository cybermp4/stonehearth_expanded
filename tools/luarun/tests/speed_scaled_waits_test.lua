-- Offline test for the opt-in speed_scaled_waits (stonehearth_expanded_ace PATCH 8; switch mods.stonehearth.stonehearth_expanded_speed_scaled_waits
-- = 1): ACE's real-time 2.5 s builder retry is divided by the game speed above 1x; the 5 s failsafe and the 0.75 s permit
-- hold stay in real time (v2, 2026-11-19, after probe4x_waits_200: scaling those cut A* path searches).
--  A. ACE fabricate chunk (real workshop file, patched by stonehearth_expanded_ace PATCH 4): failsafe 5000 ms after a found chunk
--     at every speed / switch; retry 2500 ms after the finder is exhausted; switch off (any speed), or on at speed 0 / 1:
--     2500; on at 2x / 4x: 1250 / 625
--  B. stock chunk_permits.lua with stonehearth_expanded_buildfix permit_reap: the per-spot hold 750 ms, switch on or off, any speed
-- Usage: luarun.exe <lua dll> speed_scaled_waits_test.lua <stock chunk_permits.lua> <ACE fabricate_chunk_action.lua>
--        <stonehearth_expanded_ace_server.lua> <stonehearth_expanded_buildfix_server.lua>
local PERMITS_PATH, FAB_PATH, ACEFIX_PATH, BUILDFIX_PATH = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local PSRC, FSRC, ASRC, BSRC = read(PERMITS_PATH), read(FAB_PATH), read(ACEFIX_PATH), read(BUILDFIX_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { switch = 0, speed = 1, timers = {}, log = {}, listen = {} }
local function class()
   local c = {}; c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
_G._radiant = { om = { Entity = {} } }
_G.radiant = {
   class = class,
   log = { create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end,
           write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end,
   empty = function(t) return next(t) == nil end,
   shallow_copy = function(t) local r = {}; for k, v in pairs(t) do r[k] = v end; return r end,
   events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[ev] = function() (b or a)(a) end end end,
              trigger_async = function() end, trigger_lease_released = function() end },
   util = { get_global_config = function(k, d)
      if k == 'mods.stonehearth.stonehearth_expanded_speed_scaled_waits' then return W.switch end
      if k == 'mods.stonehearth_expanded_buildfix.trapped_ladder' then return false end
      -- builder_cap / chunk_batch / band_catch_up / dig_unstick (on by default) need chunk.lua / new_chunk_node.lua /
      -- dig_adjacent_action.lua, not stubbed here: their error lines would name this file (speed_scaled_waits_test.lua)
      -- and match B's "no speed_scaled_waits line" check
      if k == 'mods.stonehearth_expanded_buildfix.builder_cap' or k == 'mods.stonehearth_expanded_buildfix.chunk_batch'
         or k == 'mods.stonehearth_expanded_buildfix.band_catch_up' or k == 'mods.stonehearth_expanded_buildfix.dig_unstick' then return false end
      return d end },
   on_game_loop_once = function() end,
   set_realtime_timer = function(name, ms, fn) W.timers[#W.timers + 1] = { name = name, ms = ms }; return { destroy = function() end } end,
   entities = { local_to_world = function(r) return r end },
}
_G.stonehearth = { game_speed = { get_game_speed = function() return W.speed end },
   ai = { RESERVATION_LEASE_NAME = 'ai_reservation', filter_from_key = function(_, _, _, fn) return fn end,
          create_compound_action = function(_, cls) local o = { _base_action = cls }; function o:execute() return self end; return o end } }
local PH = setmetatable({}, { __index = function(t) return t end, __call = function(t) return t end })
stonehearth.ai.BACK = function() return PH end
stonehearth.ai.PREV, stonehearth.ai.ENTITY = PH, PH
local CP = assert(loadstring(PSRC, '@stonehearth/components/building2/plan/chunk_permits.lua'))()
local CURRENT_FAB
radiant.mods = { require = function(p) if tostring(p):find('chunk_permits', 1, true) then return CP end error('not stubbed: ' .. tostring(p)) end,
                 load_script = function(uri) if tostring(uri):find('fabricate_chunk', 1, true) then return CURRENT_FAB end error('not stubbed') end }
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

-- A: ACE waits through stonehearth_expanded_ace PATCH 4 / 8
local function ace_waits(switch, speed)
   W.switch, W.speed, W.log = switch, speed, {}
   CURRENT_FAB = assert(loadstring(FSRC, '@stonehearth_ace/ai/actions/fabrication/fabricate_chunk_action.lua'))()
   _G.stonehearth_expanded_ace = nil
   assert(loadstring(ASRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.listen['stonehearth_ace:server:required_loaded']()
   local cls = CURRENT_FAB._base_action
   local self = setmetatable({ _found_chunks = {}, _location = { x = 0, y = 0, z = 0 }, _filter_fn = 'f', _work_player_id = 'p' }, cls)
   local found_cb, opts
   local entity = { get_id = function() return 1 end, add_component = function() return { find_reachable_entity_type = function(_, l, f, cb, o)
      found_cb, opts = cb, o; return { destroy = function() end } end } end }
   local ai = { set_think_output = function() end, clear_think_output = function() end, reject = function() end }
   cls._start_item_finder(self, ai, entity, { owner_player_id = 'p' })
   W.timers = {}
   local cc = { get_owning_building = function() return 'b' end }
   found_cb({ get_id = function() return 7 end, get_component = function() return cc end })
   opts.exhausted_cb()
   local fs, rt
   for _, t in ipairs(W.timers) do
      if t.name == 'fabricate chunk failsafe' then fs = t.ms elseif t.name == 'fabricate chunk retry' then rt = t.ms end
   end
   return fs, rt
end
local cases = { { 0, 4, 5000, 2500 }, { 1, 1, 5000, 2500 }, { 1, 0, 5000, 2500 }, { 1, 2, 5000, 1250 }, { 1, 4, 5000, 625 } }
for _, c in ipairs(cases) do
   local fs, rt = ace_waits(c[1], c[2])
   expect(fs == c[3] and rt == c[4], string.format('A: switch %d speed %d: failsafe %s retry %s (want %d / %d)', c[1], c[2], tostring(fs), tostring(rt), c[3], c[4]))
   expect(has(c[1] == 1 and 'speed_scaled_waits: applied' or 'speed_scaled_waits: NOT applied (off'), 'A: install line')
end
expect(has('speed_scaled_waits: patched code is running (speed 4: 2500 ms -> 625 ms)'), 'A: running line at 4x')
print('A ok (failsafe / retry: off 5000/2500, on 1x 5000/2500, paused 5000/2500, 2x 5000/1250, 4x 5000/625)')

-- B: permit hold through stonehearth_expanded_buildfix permit_reap
local function reap_ms(switch, speed)
   W.switch, W.speed, W.log = switch, speed, {}
   CP = assert(loadstring(PSRC, '@stonehearth/components/building2/plan/chunk_permits.lua'))()
   _G.stonehearth_expanded_buildfix = nil
   assert(loadstring(BSRC, '@stonehearth_expanded_buildfix/stonehearth_expanded_buildfix_server.lua'))()
   W.listen['radiant:required_loaded']()
   expect(has('permit_reap: applied'), 'B: permit_reap applied')
   local p = CP({ get_id = function() return 9 end })
   p:set_max_workers(2)
   local w = { get_id = function() return 3 end }
   p:acquire(w, 5)
   W.timers = {}
   p:release(w)
   return W.timers[1] and W.timers[1].ms
end
expect(reap_ms(0, 4) == 750, 'B: off at 4x: 750')
expect(reap_ms(1, 1) == 750, 'B: on at 1x: 750')
expect(reap_ms(1, 0) == 750, 'B: on paused: 750')
expect(reap_ms(1, 4) == 750 and not has('speed_scaled_waits'), 'B: on at 4x: 750 (not scaled)')
print('B ok (permit hold 750 ms: off, on at 1x, paused, on at 4x)')
print('PASS')

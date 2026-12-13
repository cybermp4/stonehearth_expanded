-- Offline test for stonehearth_expanded_bugfix speed_cap (opt-in; play-test note 26, docs\speed_cap.md; written from the stock and ACE
-- files only). Loads the REAL stock game_speed_service.lua + game_speed_call_handler.lua (stonehearth.smod 1.1.0.949) and
-- ACE's monkey patch ace_game_speed_service.lua (workshop 1577375188), creates the service the way stonehearth's
-- radiant:init does (instance + datastore + initialize), loads stonehearth_expanded_bugfix_server.lua, fires radiant:required_loaded,
-- applies ACE's mixin (after ours, or before with ace = 'first'), and runs the first game loop. Requests go through the
-- real call handler (set_player_game_speed, dm_pause_game, dm_resume_game) as the UI sends them; the engine is a fake
-- _radiant.call that records radiant:game:set_game_speed. Town size = fake non-NPC populations.
--  A. switch off = stock: 300 random op sequences (requests 0-4, host / non-host with anarchy on and off, dialog
--     pauses, town sizes 0-250, the 1 s check) give the same engine calls, speeds and return values as without the mod,
--     stock and ACE service; no widget field (the wrappers are installed but pass everything: the switch is read live,
--     beta 3); a stale field from a save is removed
--  B. on, town never above 80: the same 300 sequences are identical to stock (the wrappers are transparent)
--  C. on, random towns 0-250: after every op the engine speed, curr_speed and the requested speed respect the cap of the
--     town at that moment (0 always allowed); each op with a step-down or clamp is checked against a reference
--  D. clamp: 81-100 -> top speed 2, 101+ -> 1, exactly 80 / 100 are not above; 3 -> 2; pause passes; log lines
--  E. step-down: running at 4x, the town grows to 81 -> one step to 2x (once; widget data: stepdowns, last_*); to 101 ->
--     1x; ACE's speed-changed event fires with the new speed; paused / dialog-paused: no engine call, the requested speed
--     is lowered so unpause / dialog resume come back at the cap
--  F. re-enable: the town shrinks -> max_speed rises / disappears, faster requests pass again; no automatic speed-up
--  G. loading a save at 4x: big town -> saved speed lowered quietly (no step-down count, engine stays paused until load
--     complete), then 1x; ACE load-paused stays paused; small town -> 4x as stock; stale widget data reset
--  H. what is counted follows "Enable Client Game Speed Control" (the service's anarchy_enabled, user decision note 26):
--     on (stock default): the sum of all non-NPC player towns (NPC populations not counted); off: only the host's town
--     (_radiant.sim.get_host_player_id()) - other towns may grow without a cap, the host's growth steps down; switching
--     the option in game (set_anarchy_enabled_command) changes the count at the next check, both ways; no host id or a
--     host without a population -> the sum; single player: the same count with the option on and off; widget data
--     count_mode / towns; log lines; non-host requests without anarchy still ignored (stock)
--  I. custom thresholds; population errors -> no cap (requests pass, one log line); stand-downs: the other mod, moved stock
--     function, instance already patched, bad thresholds, is_anarchy_enabled not stock; ACE mixed in before our
--     required_loaded
--  J. the switch read live (Settings page "Speed limit by town size", user decision 2026-11-26): on -> off in a capped
--     game lifts the cap at the next request (4x passes) and at the next check (field removed, no step-down); off -> on
--     caps again (running at 4x: one step-down with fresh widget data); switched while dialog-paused: the resume applies
--     it; off at load: a 4x save loads at 4x as stock, then switching on steps down; log lines once per change; stock
--     and ACE service
-- Usage: luarun.exe <lua dll> speed_cap_test.lua <stock game_speed_service.lua> <stock game_speed_call_handler.lua>
--        <ACE ace_game_speed_service.lua> <stonehearth_expanded_bugfix_server.lua>
local GS_PATH, HANDLER_PATH, ACE_PATH, MOD_PATH = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local GS_SRC, HANDLER_SRC, ACE_SRC, MOD_SRC = read(GS_PATH), read(HANDLER_PATH), read(ACE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local GS_MODULE = 'stonehearth.services.server.game_speed.game_speed_service'
local GS_NAME = '@stonehearth/services/server/game_speed/game_speed_service.lua'
local ACE_NAME = '@stonehearth_ace/monkey_patches/ace_game_speed_service.lua'

local W
function _G.class()                                    -- unclasslib's essentials: instances use the class as metatable
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls) return setmetatable({}, cls) end })
end
local function deferred(value) return { done = function(self, cb) cb(value); return self end } end
_G._radiant = {
   call = function(fn, speed)
      if fn == 'radiant:game:set_game_speed' then
         W.engine[#W.engine + 1] = speed
         W.engine_speed = speed
         return deferred({})
      elseif fn == 'radiant:game:get_game_speed' then
         return deferred({ game_speed = W.engine_speed })
      end
      error('unexpected _radiant.call ' .. tostring(fn))
   end,
   sim = { get_authenticated_client_count = function() return 1 end,
           get_host_player_id = function() return W.host end },
}
_G.radiant = {
   log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end,
           create_logger = function() return { debug = function() end, error = function() end } end },
   util = { get_global_config = function(k, d) local v = W.cfg[k]; if v == nil then return d end return v end },
   events = {
      listen = function(obj, ev, a, b)
         if obj == radiant and ev == 'radiant:required_loaded' then W.required_loaded[#W.required_loaded + 1] = function() b(a) end end
      end,
      trigger = function(_, ev, data) W.events[#W.events + 1] = ev .. '=' .. tostring(data and data.speed) end,
   },
   on_game_loop_once = function(_, fn) W.loop_once[#W.loop_once + 1] = fn end,
   set_realtime_interval = function(_, ms, fn) W.interval, W.interval_ms = fn, ms; return { destroy = function() W.interval = nil end } end,
   mixin = function(cls, mixin) for k, v in pairs(mixin) do if type(v) == 'function' then cls[k] = v end end end,
   validator = { is_host_player = function(session) return session.host end,
                 expect = { num = { nonnegative = function(v) assert(type(v) == 'number' and v >= 0, 'expected nonnegative') end } } },
}

local function loop()
   local l = W.loop_once
   W.loop_once = {}
   for _, f in ipairs(l) do f() end
end

-- o: mod (load stonehearth_expanded_bugfix), on (switch), cfg (extra config), ace (true = mixin after our required_loaded, 'first' =
-- before), sv (saved data = a loaded save), pops, other mod, gs_src, prepatch, ace_load_paused, anarchy, host (the host's
-- player id, default 'player_1'; '' = none), before_loop (fn(GSS, svc) run just before the first game loop)
local function world(o)
   o = o or {}
   W = { log = {}, cfg = {}, engine = {}, engine_speed = 1, events = {}, loop_once = {}, required_loaded = {}, marks = 0,
         pops = o.pops or { player_1 = 0 }, ace_load_paused = o.ace_load_paused, host = o.host or 'player_1' }
   for _, k in ipairs({ 'missing_effect', 'clock_repair', 'death_effect_unplaced', 'ai_destroyed_task_group' }) do
      W.cfg['mods.stonehearth_expanded_bugfix.' .. k] = false
   end
   -- on by default since 2026-11-22 (user): a world without `on` sets it off explicitly (the stock comparisons);
   -- `default` leaves it unset
   if o.on then W.cfg['mods.stonehearth_expanded_bugfix.speed_cap'] = true elseif not o.default then W.cfg['mods.stonehearth_expanded_bugfix.speed_cap'] = false end
   for k, v in pairs(o.cfg or {}) do W.cfg[k] = v end
   _G.aoc = o.other_mod and {} or nil
   _G.GameSpeedService = nil
   local GSS = assert(loadstring(o.gs_src or GS_SRC, GS_NAME))()
   package.loaded[GS_MODULE] = GSS
   local sv = o.sv or {}
   local svc = GSS()
   svc.__saved_variables = { get_data = function() return sv end, mark_changed = function() W.marks = W.marks + 1 end }
   svc._sv = sv
   local population = {
      get_non_npc_populations = function()
         if W.pop_error then error('population boom') end
         local r = {}
         for id, n in pairs(W.pops) do r[id] = { get_citizen_count = function() return n end } end
         return r
      end,
      get_all_populations = function() error('the cap must count non-NPC players only') end,
   }
   _G.stonehearth = { game_speed = svc, population = population, client_state = {
      get_client_gameplay_setting = function(_, _, mod, key, d) if mod == 'stonehearth_ace' and key == 'load_paused' then return W.ace_load_paused end return d end } }
   svc:initialize()                                    -- radiant:init creates the services before radiant:required_loaded
   if o.anarchy == false then svc:set_anarchy_enabled(false) end
   W.svc, W.sv, W.GSS = svc, sv, GSS
   W.handler = assert(loadstring(HANDLER_SRC, '@stonehearth/call_handlers/game_speed_call_handler.lua'))()()
   local ace = o.ace and assert(loadstring(ACE_SRC, ACE_NAME))() or nil
   if o.ace == 'first' then radiant.mixin(GSS, ace) end
   if o.mod then
      _G.stonehearth_expanded_bugfix = nil
      assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
      if o.prepatch then rawset(svc, 'set_game_speed', function(self, ...) return GSS.set_game_speed(self, ...) end) end
      for _, f in ipairs(W.required_loaded) do f() end
   end
   if o.ace and o.ace ~= 'first' then radiant.mixin(GSS, ace) end   -- ACE's own required_loaded (stonehearth_ace_server.lua:330)
   if o.before_loop then o.before_loop(GSS, svc) end
   loop()                                              -- first game loop: stock's load pause, then our install
   _G.aoc = nil
   return W
end

local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function req(speed, host) return W.handler:set_player_game_speed({ host = host ~= false, player_id = 'player_1' }, {}, speed) end
local function tick() if W.interval then W.interval() end end
local function load_complete() return W.svc:on_game_load_complete_command({ player_id = 'player_1' }, {}) end
local function last_engine() return W.engine[#W.engine] end
local function cap_of(n, no4, no2) no4, no2 = no4 or 80, no2 or 100; if n > no2 then return 1 elseif n > no4 then return 2 end return nil end
local function info() return W.sv.stonehearth_expanded_speed_cap end
local function town() local t = 0 for _, n in pairs(W.pops) do t = t + n end return t end

-- random op sequences -----------------------------------------------------------------------------------------------------
local seed = 9001
local function rnd(n) seed = (seed * 16807) % 2147483647; return seed % n + 1 end
local SPEEDS = { 0, 1, 2, 4, 4, 2, 3 }
local function make_ops(max_town, len)
   local ops = {}
   for i = 1, len do
      local k = rnd(12)
      if k <= 5 then ops[i] = { 'req', SPEEDS[rnd(#SPEEDS)], rnd(4) > 1 }
      elseif k <= 7 then ops[i] = { 'pop', rnd(max_town + 1) - 1 }
      elseif k <= 9 then ops[i] = { 'tick' }
      elseif k == 10 then ops[i] = { 'dm_pause' }
      elseif k == 11 then ops[i] = { 'dm_resume' }
      else ops[i] = { 'dm_clear' } end
   end
   return ops
end
local function do_op(op)
   local session = { host = true, player_id = 'player_1' }
   if op[1] == 'req' then return req(op[2], op[3])
   elseif op[1] == 'pop' then W.pops.player_1 = op[2]
   elseif op[1] == 'tick' then tick()
   elseif op[1] == 'dm_pause' then return W.handler:dm_pause_game(session)
   elseif op[1] == 'dm_resume' then return W.handler:dm_resume_game(session)
   elseif op[1] == 'dm_clear' then return W.handler:dm_clear_pause_requests(session) end
end
local function snap(ret)
   return string.format('%s|%s|%s|%s|%s', table.concat(W.engine, ','), tostring(W.sv.curr_speed),
         tostring(W.sv._user_requested_speed), tostring(ret), table.concat(W.events, ','))
end
local function trace(o, ops)
   world(o)
   local out = { snap() }
   for _, op in ipairs(ops) do out[#out + 1] = snap(do_op(op)) end
   return table.concat(out, '\n'), W
end
local function saved_4x(pop_extra)
   return { _initialized = true, anarchy_enabled = true, _user_requested_speed = 4, curr_speed = 4, default_game_speed = 1,
            stonehearth_expanded_speed_cap = pop_extra }
end

-- A ------------------------------------------------------------------------------------------------------------------------
for k = 1, 300 do
   local ops = make_ops(250, 40)
   local base = { ace = (k % 2 == 0) or nil, anarchy = (k % 5 == 0) and false or nil, load = (k % 3 == 0) }
   local function with(extra) local o = { sv = base.load and saved_4x() or nil } for a, b in pairs(base) do o[a] = b end for a, b in pairs(extra) do o[a] = b end return o end
   local s1 = trace(with({}), ops)
   local s2, w2 = trace(with({ mod = true }), ops)
   expect(s1 == s2, 'A ' .. k .. ': off differs from stock\n' .. s1 .. '\n----\n' .. s2)
   expect(w2.sv.stonehearth_expanded_speed_cap == nil and rawget(w2.svc, 'set_game_speed') ~= nil and w2.interval ~= nil,
          'A ' .. k .. ': off: no widget field, wrappers installed (transparent; the switch is read live)')
end
world({ mod = true, sv = saved_4x({ stepdowns = 3, max_speed = 1, population = 150 }) })
expect(info() == nil, 'A: a stale widget field from a save is removed when off')
expect(has('speed_cap: off in the settings now (mods.stonehearth_expanded_bugfix.speed_cap = false); installs at the first game loop anyway (4x off above 80, 2x off above 100 hearthlings) and caps once switched on')
       and has("speed_cap: installed, off in the settings (stock service; mods.stonehearth_expanded_bugfix.speed_cap = false; read live)")
       and not has('speed_cap: switched off in the settings'), 'A: off log lines')
world({ mod = true, default = true, pops = { player_1 = 150 } })
expect(has('speed_cap: on (stock service; 4x off above 80, 2x off above 100 hearthlings'), 'A: on by default (since 2026-11-22)')
req(4); expect(last_engine() == 1, 'A: on by default: 150 hearthlings, 4x asked -> 1x')
print('A ok (off = stock: 300 random sequences, stock and ACE service)')

-- B ------------------------------------------------------------------------------------------------------------------------
for k = 1, 300 do
   local ops = make_ops(80, 40)
   local base = { ace = (k % 2 == 0) or nil, anarchy = (k % 5 == 0) and false or nil, load = (k % 3 == 0) }
   local function with(extra) local o = { sv = base.load and saved_4x() or nil } for a, b in pairs(base) do o[a] = b end for a, b in pairs(extra) do o[a] = b end return o end
   local s1 = trace(with({}), ops)
   local s2, w2 = trace(with({ mod = true, on = true }), ops)
   expect(s1 == s2, 'B ' .. k .. ': on with a town <= 80 differs from stock\n' .. s1 .. '\n----\n' .. s2)
   expect(w2.sv.stonehearth_expanded_speed_cap and w2.sv.stonehearth_expanded_speed_cap.max_speed == nil and rawget(w2.svc, 'set_game_speed') ~= nil,
          'B ' .. k .. ': installed, no cap')
end
print('B ok (on, town <= 80: 300 random sequences identical to stock)')

-- C ------------------------------------------------------------------------------------------------------------------------
local checked, stepped = 0, 0
for k = 1, 300 do
   local ops = make_ops(250, 60)
   world({ mod = true, on = true, ace = (k % 2 == 0) or nil, anarchy = (k % 5 == 0) and false or nil,
           sv = (k % 3 == 0) and saved_4x() or nil })
   if W.sv._initialized and W.svc._wait_for_game_loaded_command then load_complete() end
   for i, op in ipairs(ops) do
      local before_engine = #W.engine
      local before_steps = info().stepdowns
      do_op(op)
      local cap = cap_of(town())
      if cap then
         for j = before_engine + 1, #W.engine do
            expect(W.engine[j] <= cap, string.format('C %d/%d: engine speed %s above the cap %d (town %d)', k, i, tostring(W.engine[j]), cap, town()))
         end
         -- a processed request sets curr_speed itself (a refused one - dialog pause, non-host - leaves it to the check)
         if op[1] == 'req' and #W.engine > before_engine then
            expect(W.sv.curr_speed <= cap, string.format('C %d/%d: curr_speed %s above the cap %d', k, i, tostring(W.sv.curr_speed), cap))
         end
         if op[1] == 'tick' then
            expect(W.sv.curr_speed <= cap and W.sv._user_requested_speed <= cap, string.format(
                   'C %d/%d: curr %s / requested %s above the cap %d after a check', k, i, tostring(W.sv.curr_speed),
                   tostring(W.sv._user_requested_speed), cap))
            checked = checked + 1
         end
      end
      if info().stepdowns > before_steps then
         stepped = stepped + 1
         expect(op[1] == 'tick' and info().stepdowns == before_steps + 1 and last_engine() == cap and info().last_to == cap
                and info().last_population == town(), string.format('C %d/%d: step-down data', k, i))
      end
      if op[1] == 'tick' or (op[1] == 'req' and #W.engine > before_engine and op[2] > 0) then
         expect(info().population == town() and info().max_speed == cap, string.format('C %d/%d: published town', k, i))
      end
   end
end
expect(stepped > 50, 'C: step-downs happened (' .. stepped .. ')')
print(string.format('C ok (300 random sequences, towns 0-250: %d checks under a cap, %d step-downs, all within the cap)', checked, stepped))

-- D ------------------------------------------------------------------------------------------------------------------------
for _, ace in ipairs({ false, true }) do
   world({ mod = true, on = true, ace = ace or nil })
   expect(has(ace and "speed_cap: on (ACE's patch of the service; 4x off above 80, 2x off above 100 hearthlings; counting all player towns together (1); town now 0, top speed any)"
              or 'speed_cap: on (stock service; 4x off above 80, 2x off above 100 hearthlings; counting all player towns together (1); town now 0, top speed any)'), 'D: on log line')
   expect(W.interval_ms == 1000, 'D: 1 s check')
   local cases = { { 80, 4, 4 }, { 81, 4, 2 }, { 81, 3, 2 }, { 81, 2, 2 }, { 81, 1, 1 }, { 100, 4, 2 }, { 101, 4, 1 },
                   { 101, 2, 1 }, { 250, 4, 1 }, { 250, 0, 0 }, { 0, 4, 4 }, { 90, 0.5, 0.5 } }
   for _, c in ipairs(cases) do
      W.pops.player_1 = c[1]
      local ok = req(c[2])
      expect(ok == true and last_engine() == c[3] and W.sv.curr_speed == c[3] and W.sv._user_requested_speed == c[3],
             string.format('D: town %d asks %s -> %s (got %s)', c[1], tostring(c[2]), tostring(c[3]), tostring(last_engine())))
      expect(info().population == c[1] and info().max_speed == cap_of(c[1]) and info().no_4x_above == 80 and info().no_2x_above == 100,
             'D: widget data for town ' .. c[1])
      if ace then expect(W.events[#W.events] == 'stonehearth:game_speed:changed=' .. tostring(c[3]), 'D: ACE event with the clamped speed') end
   end
   expect(has('speed_cap: speed 4 asked for with 81 hearthlings: set to 2 (1 times)'), 'D: clamp log')
   expect(has('speed_cap: speed 4 asked for with 101 hearthlings: set to 1'), 'D: clamp log 1x')
   expect(has('speed_cap: 81 hearthlings: top speed 2x') and has('speed_cap: 101 hearthlings: top speed 1x'), 'D: cap change log')
   expect(info().stepdowns == 0, 'D: clamps are not step-downs')
end
print('D ok (clamp: 81-100 -> 2x, 101+ -> 1x, 80 / 100 not above, pause passes; stock and ACE)')

-- E ------------------------------------------------------------------------------------------------------------------------
for _, ace in ipairs({ false, true }) do
   world({ mod = true, on = true, ace = ace or nil, pops = { player_1 = 70 } })
   req(4)
   tick()
   expect(last_engine() == 4 and info().stepdowns == 0, 'E: 70 at 4x runs')
   W.pops.player_1 = 81
   local n = #W.engine
   tick()
   expect(#W.engine == n + 1 and last_engine() == 2 and W.sv.curr_speed == 2 and W.sv._user_requested_speed == 2, 'E: 81 -> one step to 2x')
   local i = info()
   expect(i.stepdowns == 1 and i.last_from == 4 and i.last_to == 2 and i.last_population == 81 and i.last_limit == 80, 'E: widget step-down data')
   if ace then expect(W.events[#W.events] == 'stonehearth:game_speed:changed=2', 'E: ACE speed-changed event') end
   tick(); tick()
   expect(#W.engine == n + 1 and info().stepdowns == 1, 'E: once')
   W.pops.player_1 = 101
   tick()
   expect(last_engine() == 1 and info().stepdowns == 2 and info().last_from == 2 and info().last_to == 1 and info().last_limit == 100, 'E: 101 -> 1x')
   expect(count('speed_cap: the town grew to') == 2 and has('speed_cap: the town grew to 81 hearthlings (above 80): speed 4 -> 2 (step-down 1)'), 'E: log')
   -- 81 -> 101 at once from 4x: one step straight to 1x
   world({ mod = true, on = true, ace = ace or nil, pops = { player_1 = 10 } })
   req(4); W.pops.player_1 = 150; tick()
   expect(last_engine() == 1 and info().stepdowns == 1 and info().last_from == 4 and info().last_limit == 100, 'E: 4x -> 1x in one step')
   -- running at an allowed speed: nothing
   world({ mod = true, on = true, ace = ace or nil, pops = { player_1 = 90 } })
   req(2); n = #W.engine; tick()
   expect(#W.engine == n and info().stepdowns == 0, 'E: 2x at 90 stays')
   -- paused by the player at 4x
   world({ mod = true, on = true, ace = ace or nil, pops = { player_1 = 50 } })
   req(4); req(0); W.pops.player_1 = 90; n = #W.engine; tick()
   expect(#W.engine == n and W.sv.curr_speed == 0 and W.sv._user_requested_speed == 0 and info().stepdowns == 0, 'E: paused: no engine call')
   req(4)
   expect(last_engine() == 2, 'E: unpause at 4x (the pause toggle sends the last speed) -> 2x')
   -- dialog pause at 4x
   world({ mod = true, on = true, ace = ace or nil, pops = { player_1 = 50 } })
   req(4)
   W.handler:dm_pause_game({ host = true })
   expect(last_engine() == 0, 'E: dialog pause')
   W.pops.player_1 = 120; n = #W.engine; tick()
   expect(#W.engine == n and W.sv._user_requested_speed == 1 and info().stepdowns == 0, 'E: dialog-paused: request lowered, no engine call')
   W.handler:dm_resume_game({ host = true })
   expect(last_engine() == 1 and W.sv.curr_speed == 1, 'E: dialog resume at the cap')
end
print('E ok (step-down once per crossing, 4x -> 2x -> 1x; paused / dialog-paused resume at the cap; stock and ACE)')

-- F ------------------------------------------------------------------------------------------------------------------------
for _, ace in ipairs({ false, true }) do
   world({ mod = true, on = true, ace = ace or nil, pops = { player_1 = 120 } })
   req(4)
   expect(last_engine() == 1 and info().max_speed == 1, 'F: 120 -> 1x')
   W.pops.player_1 = 90; tick()
   expect(info().max_speed == 2 and last_engine() == 1 and W.sv.curr_speed == 1, 'F: shrink to 90: 2x allowed again, no automatic speed-up')
   req(2); expect(last_engine() == 2, 'F: 2x passes at 90')
   req(4); expect(last_engine() == 2, 'F: 4x still clamped at 90')
   W.pops.player_1 = 80; tick()
   expect(info().max_speed == nil and info().population == 80 and last_engine() == 2, 'F: 80: no cap, no automatic speed-up')
   req(4); expect(last_engine() == 4, 'F: 4x passes at 80')
end
print('F ok (re-enable when the town shrinks; no automatic speed-up)')

-- G ------------------------------------------------------------------------------------------------------------------------
for _, ace in ipairs({ false, true }) do
   world({ mod = true, on = true, ace = ace or nil, ace_load_paused = false, pops = { player_1 = 200 },
           sv = saved_4x({ stepdowns = 7, max_speed = 2, population = 90 }) })
   expect(table.concat(W.engine, ',') == '1,0', 'G: load: one tick at 1x, then paused (stock), engine untouched by the cap')
   expect(W.sv.curr_speed == 1 and W.sv._user_requested_speed == 1 and info().stepdowns == 0 and info().max_speed == 1, 'G: saved speed lowered quietly, stale data reset')
   expect(has('speed_cap: the save loads with 200 hearthlings: saved speed 4 -> 1'), 'G: load log')
   load_complete()
   expect(last_engine() == 1, 'G: load complete -> 1x (' .. table.concat(W.engine, ',') .. ')')
   world({ mod = true, on = true, ace = ace or nil, ace_load_paused = false, pops = { player_1 = 40 }, sv = saved_4x() })
   load_complete()
   expect(table.concat(W.engine, ',') == '1,0,4', 'G: small town loads at 4x as stock')
end
world({ mod = true, on = true, ace = true, ace_load_paused = true, pops = { player_1 = 200 }, sv = saved_4x() })
load_complete()
expect(table.concat(W.engine, ',') == '1,0' and W.sv.curr_speed == 0 and W.sv._user_requested_speed == 1, 'G: ACE load-paused stays paused')
req(4); expect(last_engine() == 1, 'G: ACE load-paused, unpause at 4x -> 1x')
-- the wrapped load complete lowers a request even if the 1 s check has not run (town grew between)
world({ mod = true, on = true, pops = { player_1 = 50 }, sv = saved_4x() })
W.pops.player_1 = 95
load_complete()
expect(last_engine() == 2 and W.sv._user_requested_speed == 2, 'G: load complete lowers the request itself')
print('G ok (loading a 4x save: big town -> 1x quietly, small town -> 4x; ACE load-paused)')

-- H ------------------------------------------------------------------------------------------------------------------------
local function anarchy(on)                             -- the in-game Multiplayer settings dialog (multiplayer_menu.js:222)
   W.svc:set_anarchy_enabled_command({ player_id = 'player_1' }, { resolve = function() end }, on)
end
for _, ace in ipairs({ false, true }) do
   -- option on (the stock default for a new game): all player towns together
   world({ mod = true, on = true, ace = ace or nil, pops = { player_1 = 50, player_2 = 40 } })
   expect(W.svc:is_anarchy_enabled() == true, 'H: a new game has the option on (stock default)')
   req(4)
   expect(last_engine() == 2 and info().population == 90 and info().count_mode == 'all' and info().towns == 2,
          'H on: two towns 50 + 40 = 90 -> 2x')
   expect(has('speed_cap: counting all player towns together (2): 90 hearthlings'), 'H on: log line')
   W.pops.player_3 = 11; tick()
   expect(info().population == 101 and last_engine() == 1 and info().towns == 3, 'H on: a third town: 101 -> 1x')
   -- option off (only the host controls the speed): the host's town only
   world({ mod = true, on = true, ace = ace or nil, anarchy = false, pops = { player_1 = 50, player_2 = 40 } })
   req(4)
   expect(last_engine() == 4 and info().population == 50 and info().count_mode == 'host' and info().towns == 2,
          'H off: the host has 50 -> 4x (the other town not counted)')
   expect(has("speed_cap: counting the host's town (player_1): 50 hearthlings"), 'H off: log line')
   W.pops.player_2 = 500; tick()
   expect(last_engine() == 4 and info().population == 50 and info().max_speed == nil and info().stepdowns == 0,
          'H off: another town grows to 500: no cap')
   W.pops.player_1 = 81; tick()
   expect(last_engine() == 2 and info().population == 81 and info().stepdowns == 1 and info().last_population == 81,
          'H off: the host grows to 81 -> one step to 2x')
   -- the host switches the option on in game: the next check counts all towns (581) -> 1x
   anarchy(true); tick()
   expect(info().count_mode == 'all' and info().population == 581 and last_engine() == 1 and info().stepdowns == 2,
          'H: option switched on in game -> all towns 581 -> 1x')
   -- and off again: the host's 81 -> 2x allowed again, no automatic speed-up
   anarchy(false); tick()
   expect(info().count_mode == 'host' and info().population == 81 and info().max_speed == 2 and last_engine() == 1,
          'H: option switched off again -> host 81, 2x allowed, no speed-up')
   req(2); expect(last_engine() == 2, 'H: 2x passes again')
   expect(count('speed_cap: counting') == 3, 'H: one log line per change of what is counted')
end
-- non-host requests without anarchy: stock ignores them; the host's are clamped
world({ mod = true, on = true, anarchy = false, pops = { player_1 = 150 } })
req(4, false)
expect(table.concat(W.engine, ',') == '', 'H: non-host without anarchy: stock ignores the request')
req(4, true)
expect(last_engine() == 1, 'H: host request clamped')
-- no host id, or a host without a population: the sum
world({ mod = true, on = true, anarchy = false, host = '', pops = { player_1 = 50, player_2 = 40 } })
req(4); expect(last_engine() == 2 and info().count_mode == 'all' and info().population == 90, 'H: no host id -> the sum')
world({ mod = true, on = true, anarchy = false, host = 'player_9', pops = { player_1 = 50, player_2 = 40 } })
req(4); expect(last_engine() == 2 and info().count_mode == 'all' and info().population == 90, 'H: host without a town -> the sum')
-- what is counted changes while the number stays the same (the other town is empty): the widget still learns the mode
world({ mod = true, on = true, pops = { player_1 = 90, player_2 = 0 } })
expect(info().count_mode == 'all' and info().population == 90, 'H: same number, option on')
local marks = W.marks
anarchy(false); tick()
expect(info().count_mode == 'host' and info().population == 90 and W.marks > marks, 'H: same number, option off -> mode republished')
-- single player: the same count with the option on and off
for _, opt in ipairs({ true, false }) do
   world({ mod = true, on = true, anarchy = opt, pops = { player_1 = 90 } })
   req(4)
   expect(last_engine() == 2 and info().population == 90 and info().towns == 1, 'H: single player, option ' .. tostring(opt))
end
-- a two-player save loaded at 4x with the option off: the host's town decides (like the 200 save: 205 + absent 47)
local sv2 = saved_4x(); sv2.anarchy_enabled = false
world({ mod = true, on = true, anarchy = false, pops = { player_1 = 75, steam_1 = 47 }, sv = sv2 })
load_complete()
expect(last_engine() == 4 and info().population == 75 and info().count_mode == 'host', 'H: loaded save, option off: host 75 -> 4x')
local sv3 = saved_4x()
world({ mod = true, on = true, pops = { player_1 = 75, steam_1 = 47 }, sv = sv3 })
load_complete()
expect(last_engine() == 1 and info().population == 122, 'H: loaded save, option on: 75 + 47 = 122 -> 1x')
print('H ok (count follows "Enable Client Game Speed Control": on = all towns, off = the host\'s town; in-game switch both ways; fallbacks; single player)')

-- I ------------------------------------------------------------------------------------------------------------------------
world({ mod = true, on = true, cfg = { ['mods.stonehearth_expanded_bugfix.speed_cap_4x_off_above'] = 40, ['mods.stonehearth_expanded_bugfix.speed_cap_2x_off_above'] = 60 },
        pops = { player_1 = 41 } })
req(4); expect(last_engine() == 2, 'I: custom 40 -> 2x at 41')
W.pops.player_1 = 61; req(4); expect(last_engine() == 1 and info().no_4x_above == 40 and info().no_2x_above == 60, 'I: custom 60 -> 1x at 61')
world({ mod = true, on = true, pops = { player_1 = 150 } })
W.pop_error = true
req(4); tick()
expect(last_engine() == 4 and count('speed_cap: set_game_speed failed (no cap this time)') == 1 and has('speed_cap: check failed'), 'I: population error -> no cap, logged')
for _ = 1, 10 do req(4); tick() end
expect(count('failed (no cap this time)') == 3, 'I: at most 3 error lines')
world({ mod = true, on = true, other_mod = true, pops = { player_1 = 150 }, sv = saved_4x({ stepdowns = 1 }) })
expect(has('speed_cap: NOT applied (another mod is installed)') and info() == nil and rawget(W.svc, 'set_game_speed') == nil, 'I: the other mod')
world({ mod = true, on = true, gs_src = '\n' .. GS_SRC, pops = { player_1 = 150 } })
expect(has('speed_cap: NOT installed (GameSpeedService is neither the stock one') and info() == nil and rawget(W.svc, 'set_game_speed') == nil, 'I: moved')
req(4); expect(last_engine() == 4, 'I: moved -> stock behaviour')
world({ mod = true, on = true, pops = { player_1 = 150 },
        before_loop = function(GSS) GSS.is_anarchy_enabled = function() return true end end })
expect(has('speed_cap: NOT installed (GameSpeedService:is_anarchy_enabled is not the stock one') and info() == nil
       and rawget(W.svc, 'set_game_speed') == nil, 'I: is_anarchy_enabled replaced -> not installed')
req(4); expect(last_engine() == 4, 'I: is_anarchy_enabled replaced -> stock behaviour')
world({ mod = true, on = true, prepatch = true, pops = { player_1 = 150 } })
expect(has('speed_cap: NOT installed (the game speed service is already patched by something else)') and info() == nil, 'I: pre-patched instance')
-- the switch rule of all our mods (pre-beta review 2026-11-22): a threshold that is not a number = its default, with one
-- log line; a negative number is still refused
world({ mod = true, on = true, cfg = { ['mods.stonehearth_expanded_bugfix.speed_cap_4x_off_above'] = 'abc' } })
expect(has('setting mods.stonehearth_expanded_bugfix.speed_cap_4x_off_above = abc is not a number; its default (80) is used')
       and not has('speed_cap: NOT applied (bad thresholds'), 'I: junk threshold = the default with one log line')
world({ mod = true, on = true, cfg = { ['mods.stonehearth_expanded_bugfix.speed_cap_4x_off_above'] = ' 90 ' } })
expect(not has('is not a number') and not has('speed_cap: NOT applied (bad thresholds'), 'I: " 90 " is a number')
world({ mod = true, on = true, cfg = { ['mods.stonehearth_expanded_bugfix.speed_cap_4x_off_above'] = -5 } })
expect(has('speed_cap: NOT applied (bad thresholds') and W.interval == nil, 'I: bad thresholds')
world({ mod = true, on = true, ace = 'first', pops = { player_1 = 150 } })
expect(has("speed_cap: on (ACE's patch of the service"), 'I: ACE mixed in before our required_loaded')
req(4); expect(last_engine() == 1 and W.events[#W.events] == 'stonehearth:game_speed:changed=1', 'I: ACE first, clamped')
print('I ok (custom thresholds, population errors, stand-downs, ACE mixin order)')

-- J ------------------------------------------------------------------------------------------------------------------------
-- the Settings page saves the switch with radiant:set_config; the server's get_config reads the same process-wide config
local function switch(on) W.cfg['mods.stonehearth_expanded_bugfix.speed_cap'] = on end
for _, ace in ipairs({ false, true }) do
   -- on -> off in a capped game: the next request passes, the next check removes the widget field, no step-down
   world({ mod = true, on = true, ace = ace or nil, pops = { player_1 = 150 } })
   req(4)
   expect(last_engine() == 1 and info().max_speed == 1, 'J: capped at 150')
   switch(false)
   req(4)
   expect(last_engine() == 4 and W.sv.curr_speed == 4 and info() == nil, 'J: switched off -> 4x passes at the next request, field removed')
   W.pops.player_1 = 250; tick(); tick()
   expect(last_engine() == 4 and info() == nil, 'J: off: the town grows to 250, no step-down')
   expect(count('speed_cap: switched off in the settings (mods.stonehearth_expanded_bugfix.speed_cap): no cap') == 1, 'J: one off line')
   -- off -> on while running at 4x: capped again at the next check, one step-down with fresh widget data
   switch(true); tick()
   expect(last_engine() == 1 and W.sv.curr_speed == 1 and W.sv._user_requested_speed == 1 and info() and info().max_speed == 1
          and info().stepdowns == 1 and info().last_from == 4 and info().last_to == 1 and info().last_population == 250,
          'J: switched on at 4x -> one step-down to 1x')
   if ace then expect(W.events[#W.events] == 'stonehearth:game_speed:changed=1', 'J: ACE event') end
   tick(); expect(info().stepdowns == 1, 'J: once')
   expect(count('speed_cap: switched on in the settings (mods.stonehearth_expanded_bugfix.speed_cap): capped again') == 1, 'J: one on line')
   -- switched while dialog-paused (the Settings window is opened from the paused game menu): the resume applies it
   world({ mod = true, on = true, ace = ace or nil, pops = { player_1 = 150 } })
   req(4)
   W.handler:dm_pause_game({ host = true })
   switch(false)
   W.handler:dm_resume_game({ host = true })
   expect(last_engine() == 1 and info() == nil, 'J: off while paused: resumes at the requested 1x (no speed-up), field removed')
   req(4); expect(last_engine() == 4, 'J: then 4x passes')
   W.handler:dm_pause_game({ host = true })
   switch(true)
   W.handler:dm_resume_game({ host = true })
   expect(last_engine() == 1 and info() and info().max_speed == 1, 'J: on while paused at 4x: the resume comes back capped at 1x')
   -- off at load: a 4x save loads at 4x as stock; switching on later steps down
   world({ mod = true, ace = ace or nil, ace_load_paused = false, pops = { player_1 = 200 }, sv = saved_4x() })
   load_complete()
   expect(table.concat(W.engine, ',') == '1,0,4' and info() == nil, 'J: off at load: 4x save loads at 4x (stock)')
   switch(true); tick()
   expect(last_engine() == 1 and info().stepdowns == 1 and info().population == 200, 'J: switched on later -> step-down to 1x')
   -- a pause request while off -> on refreshes the widget field (the speed buttons follow without the game running)
   world({ mod = true, ace = ace or nil, pops = { player_1 = 150 } })
   expect(info() == nil, 'J: off: no field')
   switch(true); req(0)
   expect(info() and info().max_speed == 1 and last_engine() == 0, 'J: switched on, a pause request publishes the cap')
end
print('J ok (switch read live: off lifts at the next request / check, on caps again with one step-down, dialog pause / resume, off at load)')
print('PASS')

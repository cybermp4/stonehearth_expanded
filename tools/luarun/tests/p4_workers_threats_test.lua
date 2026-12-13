-- p4_workers_threats_test.lua - offline test of the RC 3 round 3 package P4 bakes in the work permits and the threat
-- observer (patches\smod\stonehearth\..., each through patches\smod_new\stonehearth\stonehearth_expanded\baked.lua):
--   permit_wake               lib/worker/worker_permit_manager.lua _expire_work_permits / _start_expire_timer
--   threat_hostility_recheck  ai/observers/avoid_threatening_entities_observer.lua _add_amenity_trace
--   threat_menace_listener    ai/observers/avoid_threatening_entities_observer.lua _observe_threat
-- In a model of the game's sandbox, the stock and the patched files loaded whole under their game names:
--  A. the file shape (line count, changed lines, function heads / ends at stock's lines, the require line);
--  B. stock vs patched on the same inputs: equal except the intended change, and the change happens; the slot lines;
--     without the helper (require raises, or answers nil as the game's does) the patched file acts as stock;
--  C. the switch off (false / 0 / "off"): stock's behaviour, an "off (" slot line;
--  D. the real stonehearth_expanded_bugfix_server.lua over the patched files: permit_earliest_expiry and
--     threat_menace_listener stand down (nothing replaced), with and without the other mod; over the stock files they
--     still apply;
--  E. a function from a chunk named like the twin file put in the slot before the first game loop is replaced by ours;
--     one from any other file is left, said;
--  F. each mutation must FAIL.
-- Usage: luarun.exe <lua dll> p4_workers_threats_test.lua <stock stonehearth dir> <patched dir (patches\smod)> <baked.lua>
--        <stonehearth_expanded_bugfix_server.lua> [<ACE stonehearth_ace dir>] [mutation]
--   mutation = lt_only | no_rearm | assert_kept | latest | no_recheck | menace_location | no_marker_permit
--              | no_marker_threat | wrong_twin
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'p4_bakes_lib.lua')
local MUT = { lt_only = true, no_rearm = true, assert_kept = true, latest = true, no_recheck = true, menace_location = true,
              no_marker_permit = true, no_marker_threat = true, wrong_twin = true }
local A = L.args(MUT)
local expect = L.expect
local PERMIT = 'lib/worker/worker_permit_manager.lua'
local THREAT = 'ai/observers/avoid_threatening_entities_observer.lua'
local M = A.mutation
if M == 'lt_only' then
   L.SRC[PERMIT] = L.mutate(L.patched(PERMIT), 'if permit.expire_time and (permit.expire_time < now or (stonehearth_expanded_on and permit.expire_time == now)) then',
                            'if permit.expire_time and (permit.expire_time < now) then')
elseif M == 'no_rearm' then
   L.SRC[PERMIT] = L.mutate(L.patched(PERMIT), 'end if stonehearth_expanded_on and valid_count >= self._max_workers', 'end if false and valid_count >= self._max_workers')
elseif M == 'assert_kept' then
   L.SRC[PERMIT] = L.mutate(L.patched(PERMIT), 'if stonehearth_expanded_on then self:_stop_expire_timer() else assert(not self._expire_timer) end',
                            'assert(not self._expire_timer)')
elseif M == 'latest' then
   L.SRC[PERMIT] = L.mutate(L.patched(PERMIT), 'math.min(duration, permit.expire_time - now)', 'math.max(duration, permit.expire_time - now)')
elseif M == 'no_recheck' then
   L.SRC[THREAT] = L.mutate(L.patched(THREAT), "a diplomacy change classified the units in sight again') self:_on_courage_changed() end",
                            "a diplomacy change classified the units in sight again') end")
elseif M == 'menace_location' then
   L.SRC[THREAT] = L.mutate(L.patched(THREAT), 'and menace_trace or location_trace)', 'and location_trace or location_trace)')
elseif M == 'no_marker_permit' then
   L.SRC[PERMIT] = L.mutate(L.patched(PERMIT), 'WorkerPermitManager._stonehearth_expanded_baked_permit_wake = WorkerPermitManager._start_expire_timer', '')
elseif M == 'no_marker_threat' then
   L.SRC[THREAT] = L.mutate(L.patched(THREAT), 'AvoidThreateningEntities._stonehearth_expanded_baked_threat_menace_listener = AvoidThreateningEntities._observe_threat', '')
elseif M == 'wrong_twin' then
   L.SRC[PERMIT] = L.mutate(L.patched(PERMIT), "{ 'v973_permitearly.lua' }", "{ 'v973_permitearlier.lua' }")
end
L.sandbox()

-- A ---------------------------------------------------------------------------------------------------------------------
L.shape(PERMIT, '2,29,36,52,55,143,150,161', { { 27, 54 }, { 142, 160 }, { 112, 133 }, { 78, 110 } })
L.shape(THREAT, '2,124,128,252,257', { { 120, 127 }, { 235, 256 }, { 258, 265 }, { 74, 82 } })

-- the permit world ---------------------------------------------------------------------------------------------------------
local W
local ENT = 0
local function ent(name)
   ENT = ENT + 1
   local e = { _name = name, _id = ENT, valid = true }
   function e:get_id() return self._id end
   function e:is_valid() return self.valid end
   return e
end
local function permit_world(which, cfg, helper)
   W = L.world({ cfg = cfg })
   W.helper = helper
   W.now, W.timers, W.calls = 0, {}, {}
   W.st.calendar = {
      get_elapsed_time = function() return W.now end,
      realtime_to_game_seconds = function(_, s) return s end,
      set_timer = function(_, reason, d, fn)
         local t = { at = W.now + d, fn = fn, alive = true }
         W.timers[#W.timers + 1] = t
         return { destroy = function() t.alive = false end }
      end,
   }
   W.st.ai = { reconsider_entity = function(_, e, why) W.calls[#W.calls + 1] = string.format('%s at %g', why, W.now) end }
   W.WPM = L.load(W, which, PERMIT)
   W.modules['stonehearth.lib.worker.worker_permit_manager'] = W.WPM
   return W
end
local function run_timers(until_t)
   while true do
      local best
      for _, t in ipairs(W.timers) do
         if t.alive and t.at <= until_t and (best == nil or t.at < best.at) then best = t end
      end
      if not best then break end
      best.alive = false
      W.now = best.at
      best.fn()
   end
   W.now = until_t
end
local OFF = { ['mods.stonehearth.stonehearth_expanded_permit_wake'] = false }

-- scenario 1: two released permits; the project frees a place when the first ends (stock: the last)
local function two_released(which, cfg, helper)
   permit_world(which, cfg, helper)
   local m = W.WPM(ent('zone'), 2)
   local w1, w2 = ent('w1'), ent('w2')
   m:begin_working(w1); m:begin_working(w2)
   W.calls = {}
   W.now = 0; m:end_working(w1)                 -- ends at 4
   W.now = 3.5; m:end_working(w2)               -- ends at 7.5
   run_timers(20)
   return table.concat(W.calls, ', ')
end
-- scenario 2: the permit the timer waits for is renewed meanwhile: the next released one still frees the place
local function renewed(which, cfg, helper)
   permit_world(which, cfg, helper)
   local m = W.WPM(ent('zone'), 2)
   local w1, w2 = ent('w1'), ent('w2')
   m:begin_working(w1); m:begin_working(w2)
   W.calls = {}
   W.now = 0; m:end_working(w1)                 -- 4
   W.now = 1; m:end_working(w2)                 -- 5
   W.now = 2; m:begin_working(w1)               -- renewed: no expiry
   run_timers(30)
   return table.concat(W.calls, ', ')
end
local function safe(fn, ...)
   local ok, r = pcall(fn, ...)
   return ok and r or ('ERROR ' .. tostring(r))
end

-- B: permits
local s1, p1 = safe(two_released, 'stock'), safe(two_released, 'patched')
expect(s1 == 'work is now available at 7.5', 'permit B: stock frees the place at the last permit: ' .. s1)
expect(p1 == 'work is now available at 4', 'permit B: patched frees it when the first released permit ends: ' .. p1)
W.game_loop()
expect(W.has('baked: permit_wake: on (_expire_work_permits, stonehearth/' .. PERMIT .. ':27-54: in its slot)')
       and W.has('baked: permit_wake: on (_start_expire_timer, stonehearth/' .. PERMIT .. ':142-160: in its slot)'), 'permit B: slot lines: ' .. W.dump())
expect(W.has('baked: permit_wake: a full work project kept its timer for its released permits after a permit check (the first time)'),
       'permit B: the ran line')
local s2, p2 = safe(renewed, 'stock'), safe(renewed, 'patched')
expect(s2 == '', 'permit B: stock stays full until someone asks (no timer left): ' .. s2)
expect(p2 == 'work is now available at 5', 'permit B: patched sets the timer again for the next released permit: ' .. p2)
for _, h in ipairs({ 'raise', 'nil' }) do
   expect(safe(two_released, 'patched', nil, h) == s1 and safe(renewed, 'patched', nil, h) == s2, 'permit B: helper ' .. h .. ': as stock')
end
-- C: switch off
for _, v in ipairs({ false, 0, 'off' }) do
   local cfg = { ['mods.stonehearth.stonehearth_expanded_permit_wake'] = v }
   expect(safe(two_released, 'patched', cfg) == s1 and safe(renewed, 'patched', cfg) == s2, 'permit C: off (' .. tostring(v) .. '): as stock')
end
W.game_loop()
expect(W.has('baked: permit_wake: off (mods.stonehearth.stonehearth_expanded_permit_wake = off: stock\'s code runs; _start_expire_timer'), 'permit C: off slot line')

-- B / C: random sequences. Off: the same calls and timers as stock. On: never an error, and a full project with a released
-- permit always has its timer (stock loses it: counted, so the test sees the bug it fixes)
local function random_run(which, cfg, seed)
   permit_world(which, cfg)
   local r = L.lcg(seed)
   local m = W.WPM(ent('zone'), 1 + r(3))
   local ws = {}
   for i = 1, 4 do ws[i] = ent('w' .. i) end
   local lost = 0
   local trace = {}
   for step = 1, 60 do
      local op, w = r(5), ws[r(4)]
      if op == 1 then trace[#trace + 1] = 'b' .. tostring(m:begin_working(w))
      elseif op == 2 then m:end_working(w); trace[#trace + 1] = 'e'
      elseif op == 3 then trace[#trace + 1] = 'a' .. tostring(m:is_work_available(w))
      else run_timers(W.now + r(6) - 1 + (r(2) == 1 and 0.5 or 0)) end
      local n, released = 0, false
      for _, p in pairs(m._work_permits) do n = n + 1; if p.expire_time then released = true end end
      if n >= m._max_workers and released and not m._expire_timer then lost = lost + 1 end
   end
   return table.concat(trace, ' ') .. ' | ' .. table.concat(W.calls, ', '), lost
end
local stock_lost, on_lost, differ = 0, 0, 0
for seed = 1, 300 do
   local okS, ts, ls = pcall(random_run, 'stock', nil, seed)
   local okO, to = pcall(random_run, 'patched', OFF, seed)
   local okP, tp, lp = pcall(random_run, 'patched', nil, seed)
   expect(okS and okO and ts == to, 'permit C: random ' .. seed .. ': off = stock (' .. tostring(ts) .. ' / ' .. tostring(to) .. ')')
   expect(okP, 'permit B: random ' .. seed .. ': on never raises: ' .. tostring(tp))
   if okS then stock_lost = stock_lost + ls end
   if okP then on_lost = on_lost + lp; if tp ~= ts then differ = differ + 1 end end
end
expect(stock_lost > 0, 'permit B: random: stock loses the timer of a full project (' .. stock_lost .. ')')
expect(on_lost == 0, 'permit B: random: patched never does (' .. on_lost .. ')')
expect(differ > 0, 'permit B: random: the fix changes some runs (' .. differ .. ')')

-- E: permits
permit_world('patched')
local ours_start, ours_expire = W.WPM._start_expire_timer, W.WPM._expire_work_permits
W.WPM._start_expire_timer = L.twin_fn('v973_permitearly.lua')
W.WPM._expire_work_permits = L.twin_fn('v622_permitwake.lua')
W.game_loop()
expect(W.WPM._start_expire_timer == ours_start and W.has('baked: permit_wake: on (_start_expire_timer, stonehearth/' .. PERMIT .. ':142-160: took it back from'),
       'permit E: the twin of _start_expire_timer is replaced: ' .. W.dump())
expect(W.WPM._expire_work_permits == ours_expire and W.has('baked: permit_wake: on (_expire_work_permits, stonehearth/' .. PERMIT .. ':27-54: took it back from'),
       'permit E: the twin of _expire_work_permits is replaced')
permit_world('patched')
local other = L.other_fn('mods/some_mod/permits.lua')
W.WPM._start_expire_timer = other
W.game_loop()
expect(W.WPM._start_expire_timer == other and W.has('baked: permit_wake: NOT in its slot: _start_expire_timer is held by mods/some_mod/permits.lua'),
       'permit E: another mod\'s function is left, said')

-- D: permits, the bugfix file over the patched file and over stock's
for _, other_mod in ipairs({ false, true }) do
   permit_world('patched')
   local st, ex, en = W.WPM._start_expire_timer, W.WPM._expire_work_permits, W.WPM.end_working
   L.bugfix(W, other_mod)
   W.required_loaded()
   W.game_loop()
   expect(W.has('permit_earliest_expiry: NOT applied (stands down: baked into the stock file (stonehearth/' .. PERMIT .. ':143-150, switch mods.stonehearth.stonehearth_expanded_permit_wake))'),
          'permit D: the bugfix fix stands down (other mod: ' .. tostring(other_mod) .. '): ' .. W.dump())
   expect(W.WPM._start_expire_timer == st and W.WPM._expire_work_permits == ex and W.WPM.end_working == en, 'permit D: nothing replaced')
   expect(W.has('baked: permit_wake: on (_start_expire_timer'), 'permit D: the baked slot line says on')
end
permit_world('patched')
L.bugfix(W)
W.required_loaded()
do
   local m = W.WPM(ent('zone'), 2)
   local w1, w2 = ent('w1'), ent('w2')
   m:begin_working(w1); m:begin_working(w2)
   W.calls = {}
   W.now = 0; m:end_working(w1); W.now = 3.5; m:end_working(w2)
   run_timers(20)
   expect(table.concat(W.calls, ', ') == 'work is now available at 4', 'permit D: with the bugfix loaded the baked fix runs: ' .. table.concat(W.calls, ', '))
end
permit_world('stock')
L.bugfix(W)
W.required_loaded()
expect(W.has('permit_earliest_expiry: applied') or W.has('permit_earliest_expiry: on'), 'permit D: over the stock file the bugfix fix still applies: ' .. W.dump())

-- the threat world ----------------------------------------------------------------------------------------------------
local function point(x)
   return { x = x, distance_to_squared = function(self, o) return (self.x - o.x) * (self.x - o.x) end }
end
local function threat_world(which, cfg, helper)
   W = L.world({ cfg = cfg })
   W.helper = helper
   W.listeners, W.traces, W.hostile, W.panics = {}, {}, {}, {}
   W.listen = function(obj, ev, a, b)
      local l = { obj = obj, ev = ev, self_ = b and a or nil, fn = b or a, dead = false }
      function l:destroy() self.dead = true end
      W.listeners[#W.listeners + 1] = l
      return l
   end
   W.radiant.math = { INFINITY = 1e30 }
   W.ents = {}
   W.radiant.entities = {
      get_attribute = function(e, name, d) local v = e.attrs and e.attrs[name]; if v == nil then return d end return v end,
      get_entity_data = function() return nil end,
      get_entity = function(id) return W.ents[id] end,
      trace_grid_location = function(e)
         local tr = { owner = e, dead = false }
         function tr:on_changed(fn) self.fn = fn; return self end
         function tr:destroy() self.dead = true end
         W.traces[#W.traces + 1] = tr
         return tr
      end,
   }
   W.pop = { name = 'pop' }
   W.st.population = { get_population = function() return W.pop end }
   W.st.player = { are_entities_hostile = function(_, a, b) return W.hostile[a._id] == true end,
                   are_entities_friendly = function(_, a, b) return W.hostile[a._id] ~= true end }
   W.st.combat = { get_panicking_from = function(_, e) return W.panic end,
                   set_panicking_from = function(_, e, t) W.panic = t; W.panics[#W.panics + 1] = t._name end }
   W.ATE = L.load(W, which, THREAT)
   W.modules['stonehearth.ai.observers.avoid_threatening_entities_observer'] = W.ATE
   return W
end
local function emit(obj, ev)
   for _, l in ipairs(W.listeners) do
      if not l.dead and l.obj == obj and l.ev == ev then if l.self_ then l.fn(l.self_) else l.fn() end end
   end
end
local MENACE = 'stonehearth:attribute_changed:menace'
local function live(ev, obj) local n = 0 for _, l in ipairs(W.listeners) do if not l.dead and l.ev == ev and (obj == nil or l.obj == obj) then n = n + 1 end end return n end
local function creature(name, x, attrs)
   local e = ent(name)
   e.attrs = attrs
   e.mob = { get_world_location = function() return point(x) end }
   function e:get_component(n) if n == 'mob' then return self.mob end return nil end
   W.ents[e._id] = e
   return e
end
-- a citizen with the real activate: sensor, courage / panic / amenity / player id traces
local function citizen(in_sight)
   local c = creature('citizen', 0, { courage = 1 })
   local sensor = { contents = {} }
   for _, t in ipairs(in_sight) do sensor.contents[t._id] = t end
   function sensor:each_contents() return pairs(self.contents) end
   function sensor:trace_contents()
      local tr = {}
      function tr:on_added(fn) sensor.added = fn; return self end
      function tr:on_removed(fn) sensor.removed = fn; return self end
      function tr:push_object_state() for id in pairs(sensor.contents) do sensor.added(id) end return self end
      function tr:destroy() end
      return tr
   end
   c.sensor = sensor
   function c:add_component(n) assert(n == 'sensor_list'); return { get_sensor = function(_, s) assert(s == 'sight'); return sensor end } end
   local o = L.new(W.ATE, { _sv = {} })
   o:create(c)
   o:activate()
   return o, c
end

-- scenario: a goblin in sight is neutral, then diplomacy makes it hostile, then neutral again
local function diplomacy(which, cfg, helper)
   threat_world(which, cfg, helper)
   local g = creature('goblin', 5, { menace = 5 })
   local o = citizen({ g })
   local out = { 'watched ' .. tostring(o._threats[g._id] ~= nil) }
   W.hostile[g._id] = true
   emit(W.pop, 'stonehearth:amenity_changed')
   out[#out + 1] = 'hostile: watched ' .. tostring(o._threats[g._id] ~= nil) .. ' panics ' .. table.concat(W.panics, ',')
   W.panic = nil
   W.hostile[g._id] = false
   emit(W.pop, 'stonehearth:amenity_changed')
   out[#out + 1] = 'peace: watched ' .. tostring(o._threats[g._id] ~= nil) .. ' menace listeners ' .. live(MENACE, g)
   return table.concat(out, ' | ')
end
local td_stock, td_patched = safe(diplomacy, 'stock'), safe(diplomacy, 'patched')
expect(td_stock == 'watched false | hostile: watched false panics  | peace: watched false menace listeners 0',
       'threat B: stock does not look at the goblin again after the diplomacy change: ' .. td_stock)
expect(td_patched == 'watched false | hostile: watched true panics goblin | peace: watched false menace listeners 0',
       'threat B: patched watches the now-hostile goblin and flees, and lets it go at peace: ' .. td_patched)
W.game_loop()
expect(W.has('baked: threat_hostility_recheck: on (_add_amenity_trace, stonehearth/' .. THREAT .. ':120-127: in its slot)')
       and W.has('baked: threat_menace_listener: on (_observe_threat, stonehearth/' .. THREAT .. ':235-256: in its slot)'), 'threat B: slot lines: ' .. W.dump())
expect(W.has('baked: threat_hostility_recheck: a diplomacy change classified the units in sight again (the first time)'), 'threat B: ran line')
-- hostile from the start, then peace: stock keeps watching it (and its menace listener) until it leaves sight
local function peace(which, cfg)
   threat_world(which, cfg)
   local g = creature('goblin', 5, { menace = 5 })
   W.hostile[g._id] = true
   local o = citizen({ g })
   local before = live(MENACE, g)
   W.panic = nil
   W.hostile[g._id] = false
   emit(W.pop, 'stonehearth:amenity_changed')
   return string.format('before %d watched %s menace %d', before, tostring(o._threats[g._id] ~= nil), live(MENACE, g))
end
expect(safe(peace, 'stock') == 'before 1 watched true menace 1', 'threat B: stock keeps a goblin made peaceful: ' .. safe(peace, 'stock'))
expect(safe(peace, 'patched') == 'before 1 watched false menace 0', 'threat B: patched lets it go: ' .. safe(peace, 'patched'))
-- an amenity change before the sensor exists: nothing (as stock)
do
   threat_world('patched')
   local o = L.new(W.ATE, { _sv = { _entity = creature('c', 0, {}) }, _entity_hostility = { x = true } })
   o:_add_amenity_trace()
   local ok, err = pcall(emit, W.pop, 'stonehearth:amenity_changed')
   expect(ok and next(o._entity_hostility) == nil, 'threat B: an amenity change before the sensor: only the cache cleared: ' .. tostring(err))
end

-- menace listener: observed, then out of sight
local function menace(which, cfg, helper)
   threat_world(which, cfg, helper)
   local g = creature('goblin', 5, { menace = 5 })
   W.hostile[g._id] = true
   local o, c = citizen({ g })
   local n1 = live(MENACE, g)
   c.sensor.contents[g._id] = nil
   c.sensor.removed(g._id)
   local n2 = live(MENACE, g)
   W.checks = 0
   local stock_check = o._check_avoid_entity
   o._check_avoid_entity = function(self, t) W.checks = W.checks + 1 end
   emit(g, MENACE)
   local checks = W.checks
   c.sensor.contents[g._id] = g
   c.sensor.added(g._id); c.sensor.contents[g._id] = nil; c.sensor.removed(g._id); c.sensor.contents[g._id] = g; c.sensor.added(g._id)
   local n3 = live(MENACE, g)
   o:destroy()
   local n4 = live(MENACE, g)
   local loc = 0
   for _, t in ipairs(W.traces) do if not t.dead then loc = loc + 1 end end
   return string.format('%d %d checks %d %d %d loc %d', n1, n2, checks, n3, n4, loc)
end
local tm_stock, tm_patched = safe(menace, 'stock'), safe(menace, 'patched')
expect(tm_stock == '1 1 checks 1 3 3 loc 0', 'threat B: stock leaks the menace listener (one per sighting, kept after destroy): ' .. tm_stock)
expect(tm_patched == '1 0 checks 0 1 0 loc 0', 'threat B: patched keeps one with its threat and takes it down with it: ' .. tm_patched)
for _, h in ipairs({ 'raise', 'nil' }) do
   expect(safe(menace, 'patched', nil, h) == tm_stock and safe(diplomacy, 'patched', nil, h) == td_stock, 'threat B: helper ' .. h .. ': as stock')
end
-- C: the two switches
local TOFF = { ['mods.stonehearth.stonehearth_expanded_threat_menace_listener'] = 'off' }
expect(safe(menace, 'patched', TOFF) == tm_stock and safe(diplomacy, 'patched', TOFF) == td_patched:gsub('listeners 0$', 'listeners 1'),
       'threat C: menace listener off: as stock; the recheck still runs (and leaves the stock leak)')
W.game_loop()
expect(W.has('baked: threat_menace_listener: off (mods.stonehearth.stonehearth_expanded_threat_menace_listener = off'), 'threat C: off slot line')
local HOFF = { ['mods.stonehearth.stonehearth_expanded_threat_hostility_recheck'] = 0 }
expect(safe(diplomacy, 'patched', HOFF) == td_stock and safe(menace, 'patched', HOFF) == tm_patched, 'threat C: recheck off: as stock; the listener fix still runs')

-- E: threats
threat_world('patched')
local ours_obs, ours_am = W.ATE._observe_threat, W.ATE._add_amenity_trace
W.ATE._observe_threat = L.twin_fn('v120_wins.lua')
W.ATE._add_amenity_trace = L.twin_fn('v534_threat_revalidate.lua')
W.game_loop()
expect(W.ATE._observe_threat == ours_obs and W.ATE._add_amenity_trace == ours_am and W.count('took it back from') == 2, 'threat E: both twins replaced: ' .. W.dump())
threat_world('patched')
local other_obs = L.other_fn('mods/some_mod/threats.lua')
W.ATE._observe_threat = other_obs
W.game_loop()
expect(W.ATE._observe_threat == other_obs and W.has('baked: threat_menace_listener: NOT in its slot: _observe_threat is held by mods/some_mod/threats.lua'), 'threat E: another mod left')

-- D: threats
for _, other_mod in ipairs({ false, true }) do
   threat_world('patched')
   local obs, unobs, destroy = W.ATE._observe_threat, W.ATE._unobserve_threat, W.ATE.destroy
   L.bugfix(W, other_mod)
   W.required_loaded()
   W.game_loop()
   expect(W.has('threat_menace_listener: NOT applied (stands down: baked into the stock file (stonehearth/' .. THREAT .. ':252, switch mods.stonehearth.stonehearth_expanded_threat_menace_listener))'),
          'threat D: the bugfix fix stands down (other mod: ' .. tostring(other_mod) .. '): ' .. W.dump())
   expect(W.ATE._observe_threat == obs and W.ATE._unobserve_threat == unobs and W.ATE.destroy == destroy, 'threat D: nothing replaced')
end
threat_world('stock')
L.bugfix(W)
W.required_loaded()
expect(W.has('threat_menace_listener: applied'), 'threat D: over the stock file the bugfix fix still applies: ' .. W.dump())

if A.ace then
   -- ACE 0.9.6.23 replaces neither file nor any of these functions (its manifest and monkey patches)
   local manifest = L.read(A.ace .. '/manifest.json')
   expect(not manifest:find('worker_permit_manager', 1, true) and not manifest:find('avoid_threatening_entities_observer', 1, true),
          'ACE: neither file is overridden')
end
L.finish()

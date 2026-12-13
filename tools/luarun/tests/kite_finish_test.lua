-- Offline test for stonehearth_expanded_bugfix kite_finish (GAMEPLAY OPTION, ON by default since 2026-12-05 from defaults.json; Public release 1.0
-- item 29, user yes 2026-12-04). Runs the REAL texts at their own lines (so the span guards are the game's): stock
-- 1.1.0.949 attack_ranged_action.lua (whole file; for an ACE game with ACE 0.9.6.22c's ace_attack_ranged_action.lua mixed
-- in as ACE's monkey patching does), the stock and ACE combat_idle_kite_action.lua through the stock
-- compound_action_factory.lua, in a mock world. An untouched reference copy of AttackRanged runs on a twin action, and
-- with the hold off (or not applying) both must make the same think outputs and timers.
--  A. off when defaults.json says false or cannot be read (unset setting): applied (ready, "off now"), and every kite start +
--     attack think gives the reference's think outputs / timers at once (stock and ACE game, stock and ACE kite);
--     defaults.json true -> on; defaults.json unreadable -> off
--  B. on (the ready line's text): a kite walk with the target within 10 blocks holds the next attack's think output (a
--     grid-location trace + a target-switch listener on the unit); the kite's stop wakes it one game loop later (not
--     inside the stop), once, and takes the timer / trace / listener down; the first hold writes the minute line
--  C. the 1.5 s limit (a combat timer of 1500 ms; 3 s before the 2026-12-05 trim) wakes it while the walk still runs;
--     the later stop changes nothing
--  D. one hold per shot: the next walk after a hold holds nothing until AttackRanged:run began (pass-through: its error
--     / results unchanged); then the next walk holds again
--  E. a target farther than 10 blocks (or gone): no hold
--  F. stop_thinking of the held attack: the wake sets nothing; stock's stop_thinking ran (its _attack_types cleared)
--  G. an attack waiting for its weapon cooldown (stock's 1 s retry timer) when the walk starts: the retry is held, the
--     wake thinks again (output if ready, else stock's next 1 s retry)
--  H. the setting turned off during a hold: the hold runs to its end; the next walk holds nothing
--  I. changed AttackRanged spans / a kite class with a start of its own (not the probe's): NOT applied, untouched (the other mod installed: applied)
--  The trims of 2026-12-05 (play test; notes kite_review_20261205.md), stock and ACE kite:
--  J. (1) a step that puts the unit 12 blocks from its target ends the hold (woken one game loop later, not inside the
--     trace; timer / trace / listener down; still one hold per shot); 11.9 blocks or a target that follows: held; a
--     target gone: a step does not release
--  K. (2) a walk that stays within 12 blocks ends its hold at 1.5 game s
--  L. (3a) 'stonehearth:combat:primary_target_changed' on the unit with another (or no) primary target ends the hold;
--     the event with the same target or on another entity: held
--  M. (3b) a step outside the unit's leash ends the hold; outside at the walk's start: no hold, nothing set up; a combat
--     service without is_entity_outside_leash: held, no error
--  N. (4) a target whose main weapon has a range (a bow; reach + range like ACE's young ent): no hold, counted; a sword,
--     no weapon, an invalid weapon, no weapon data: held
-- Usage: luarun.exe <lua dll> kite_finish_test.lua <stock stonehearth dir> <ACE dir> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutations (each must FAIL): never_holds, no_owed, no_limit, wake_in_stop, stop_keeps_wait, far_held, run_keeps_owed,
--   default_on, ignores_span; trims: no_clear, long_limit, no_switch, switch_any, no_leash, start_outside_held,
--   ranged_held, trace_kept
local K, A, BF_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. p); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BF_SRC = read(BF_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local MUT = {
   never_holds = "      if holds[id] then\n         local w = waiting[self]",
   no_owed = "      holds[id] = nil\n      owed[id] = true\n",
   no_limit = "      hold.timer = stonehearth.combat:set_timer('stonehearth_expanded_bugfix kite_finish limit', KF.HOLD_MS,",
   wake_in_stop = "         radiant.on_game_loop_once('stonehearth_expanded_bugfix kite_finish wake', function()",
   stop_keeps_wait = "      local w = waiting[self]\n      if w then\n         w.live = false\n         waiting[self] = nil\n      end\n      return stock_stop(self, ai, entity, args)",
   far_held = "      if not el or not tl or el:distance_to(tl) > KF.NEAR then",
   run_keeps_owed = "      owed[entity:get_id()] = nil\n      return prev_run(self, ai, entity, args, ...)",
   default_on = "   if ok and type(d) == 'table' and type(d.kite_finish) == 'boolean' then\n      return d.kite_finish\n   end\n   return false",
   ignores_span = "   if not same_span(AR._choose_attack_action, KF.ATTACK_FILE, 48, 63) or not same_span(AR.stop_thinking, KF.ATTACK_FILE, 65, 72)",
   no_clear = "      if el and tl and el:distance_to(tl) >= KF.CLEAR then",
   long_limit = "local KF = { HOLD_MS = 1500,",
   no_switch = "      if holds[id] == hold and stonehearth.combat:get_primary_target(entity) ~= hold.target then",
   switch_any = "      if holds[id] == hold and stonehearth.combat:get_primary_target(entity) ~= hold.target then",
   no_leash = "      if outside_leash(entity) then\n         return release(id, hold, 'by_leash')",
   start_outside_held = "      if outside_leash(entity) then                       -- already outside",
   ranged_held = "      return type(data) == 'table' and data.range ~= nil",
   trace_kept = "      for _, key in ipairs({ 'timer', 'trace', 'switch' }) do",
}
local MUT_TO = {
   never_holds = "      if false then\n         local w = waiting[self]",
   no_owed = "      holds[id] = nil\n",
   no_limit = "      hold.timer = nil and stonehearth.combat:set_timer('stonehearth_expanded_bugfix kite_finish limit', KF.HOLD_MS,",
   wake_in_stop = "         (function(_, f) f() end)('stonehearth_expanded_bugfix kite_finish wake', function()",
   stop_keeps_wait = "      return stock_stop(self, ai, entity, args)",
   far_held = "      if not el or not tl then",
   run_keeps_owed = "      return prev_run(self, ai, entity, args, ...)",
   default_on = "   return true",
   ignores_span = "   if false",
   no_clear = "      if false then",
   long_limit = "local KF = { HOLD_MS = 3000,",
   no_switch = "      if false then",
   switch_any = "      if holds[id] == hold then",
   no_leash = "      if false then\n         return release(id, hold, 'by_leash')",
   start_outside_held = "      if false then                       -- already outside",
   ranged_held = "      return false",
   trace_kept = "      for _, key in ipairs({ 'timer' }) do",
}
if MUTATION then
   local from = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   BF_SRC, n = BF_SRC:gsub(from:gsub('%p', '%%%0'), (MUT_TO[MUTATION]:gsub('%%', '%%%%')))
   assert(n == 1, 'mutation did not apply: ' .. MUTATION .. ' (' .. n .. ')')
end

local failures = 0
local function expect(c, what) if not c then failures = failures + 1; print('FAIL: ' .. what) end end

-- Point3 (x y z, + - * ==, distance_to, to_int, length_squared, normalize)
local PM = {}
local P3
PM.__index = {
   length_squared = function(p) return p.x * p.x + p.y * p.y + p.z * p.z end,
   normalize = function(p) local l = math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z); if l > 0 then p.x, p.y, p.z = p.x / l, p.y / l, p.z / l end return p end,
   to_int = function(p) return P3(math.floor(p.x + 0.5), math.floor(p.y + 0.5), math.floor(p.z + 0.5)) end,
   distance_to = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end,
}
PM.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
PM.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
PM.__mul = function(a, b) if type(a) == 'number' then a, b = b, a end return P3(a.x * b, a.y * b, a.z * b) end
PM.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3 = function(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
local Point3 = setmetatable({}, { __call = function(_, x, y, z) return P3(x, y, z) end })

local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end
local function lines_of(path) local t = {}; for l in (read(path) .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; return t end
-- a whole file under its game chunk name; bump: one extra line after the first line that starts with this text (a
-- changed function: it and every later function move by one line)
local function load_file(path, chunkname, bump)
   local src = lines_of(path)
   if bump then
      for i, l in ipairs(src) do
         if l:sub(1, #bump) == bump then table.insert(src, i + 1, '   local _ = nil'); break end
      end
   end
   return assert(loadstring(table.concat(src, '\n'), '@' .. chunkname))()
end
package.preload['services.server.combat.assault_context'] = function() return {} end
package.preload['services.server.combat.battery_context'] = function() return {} end
package.preload['stonehearth.services.server.combat.assault_context'] = function() return {} end
package.preload['stonehearth.services.server.combat.battery_context'] = function() return {} end

local AR_FILE = 'stonehearth/ai/actions/combat/attack_ranged_action.lua'
local W
local function world(opts)
   opts = opts or {}
   W = { log = {}, cfg = opts.cfg or {}, now = 100, game_now = 0, next_id = 0, ctimers = {}, loops = {}, outputs = {}, defaults = opts.defaults,
         traces = {}, listeners = {} }
   function W.entity(kind, loc)
      W.next_id = W.next_id + 1
      local e = { id = W.next_id, kind = kind, loc = loc, valid = true }
      function e:get_id() return self.id end
      function e:is_valid() return self.valid end
      return e
   end
   function W.fire_ctimers(upto)       -- combat timers due by game time `upto`
      W.game_now = upto
      local list = W.ctimers
      W.ctimers = {}
      for _, t in ipairs(list) do
         if t.dead then
         elseif t.at <= upto then t.fn() else W.ctimers[#W.ctimers + 1] = t end
      end
   end
   function W.loop()                    -- one game loop: on_game_loop_once callbacks
      local list = W.loops
      W.loops = {}
      for _, f in ipairs(list) do f() end
   end
   function W.step(e, loc)              -- the entity enters another block: its grid-location traces fire
      e.loc = loc
      local list = {}
      for _, t in ipairs(W.traces) do list[#list + 1] = t end
      for _, t in ipairs(list) do if not t.dead and t.e == e and t.cb then t.cb() end end
   end
   function W.fire(obj, ev)             -- an event on obj: its live listeners run
      local list = {}
      for _, l in ipairs(W.listeners) do list[#list + 1] = l end
      for _, l in ipairs(list) do if not l.dead and l.obj == obj and l.ev == ev and l.fn then l.fn() end end
   end
   _G.class = class
   _G._radiant = { csg = { Point3 = Point3 }, om = { Entity = {} } }
   local logger = {}
   for _, n in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'set_entity' }) do logger[n] = function() return logger end end
   _G.radiant = {
      class = class,
      log = { create_logger = function() return logger end, write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = function() end },
      util = { get_global_config = function(key, d)
                  local short = key:gsub('^mods%.stonehearth_expanded_bugfix%.', '')
                  local v = W.cfg[short]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end },
      events = { listen = function(o, ev, a, b)
                    if ev == 'radiant:required_loaded' then W.bf_required_loaded = function() b(a) end end
                    local l = { obj = o, ev = ev, fn = type(a) == 'function' and a or nil }
                    function l:destroy() self.dead = true end
                    W.listeners[#W.listeners + 1] = l
                    return l end,
                 listen_once = function() return { destroy = function() end } end, trigger_async = function() end, trigger = function() end },
      get_realtime = function() return W.now end,
      set_realtime_timer = function() return { destroy = function() end } end,
      set_realtime_interval = function() return { destroy = function() end } end,
      on_game_loop_once = function(name, fn) W.loops[#W.loops + 1] = fn end,
      gamestate = { set_timer = function() return { destroy = function() end } end, now = function() return W.game_now end },
      resources = { load_json = function(p) if p == 'stonehearth/stonehearth_expanded/defaults.json' then
                                                if W.defaults == 'broken' then error('cannot read') end
                                                return W.defaults end
                                             return nil end },
      entities = { get_world_location = function(e) return e.loc end,
                   get_entity_data = function(w, key) return w.data end,
                   trace_grid_location = function(e, reason)
                      local t = { e = e, reason = reason }
                      function t:on_changed(cb) self.cb = cb; return self end      -- (stock FilteredTrace: returns itself)
                      function t:destroy() self.dead = true end
                      W.traces[#W.traces + 1] = t
                      return t
                   end,
                   is_standing_on_ladder = function() return false end },
      mods = { load_script = function(p) local v = W.scripts[p]; if v == nil then error('not stubbed ' .. p) end return v end,
               require = function() return nil end },
   }
   _G.stonehearth = {
      ai = { create_activity = function(_, name, args) return { name = name, args = args or {} } end,
             PREV = setmetatable({}, { __index = function(_, k) return 'PREV.' .. k end }) },
      player = { are_entities_friendly = function() return false end },
      combat = {
         get_main_weapon = function(_, e) return e.weapon end,
         get_weapon_range = function(_, e, w) return w.range end,
         get_primary_target = function(_, e) return e.primary end,
         is_entity_outside_leash = function(_, e) return e.outside == true end,
         get_combat_actions = function(_, e) return { { name = 'shoot' } } end,
         get_equipment_data = function() return nil end,
         choose_attack_action = function(_, e) if (e.cd_until or 0) > W.game_now then return nil end return { name = 'shoot' } end,
         set_timer = function(_, reason, ms, fn)
            local t = { reason = reason, at = W.game_now + ms, fn = fn }
            function t:destroy() self.dead = true end
            W.ctimers[#W.ctimers + 1] = t
            return t
         end,
      },
   }
   local Factory = assert(loadstring(read(K .. '/services/server/ai/compound_action_factory.lua'), '@stonehearth/services/server/ai/compound_action_factory.lua'))()
   stonehearth.ai.create_compound_action = function(_, cls) return Factory(cls) end
   -- the kite: ACE's (an ACE game's manifest override of the stock path) or stock's
   if opts.stock_kite then
      W.kite_factory = load_file(K .. '/ai/actions/combat/combat_idle_kite_action.lua', 'stonehearth/ai/actions/combat/combat_idle_kite_action.lua')
   else
      W.kite_factory = load_file(A .. '/ai/actions/combat/combat_idle_kite_action.lua', 'stonehearth_ace/ai/actions/combat/combat_idle_kite_action.lua')
   end
   W.KITE = W.kite_factory._base_action
   if opts.kite_own_start then function W.KITE:start() end end
   -- AttackRanged (patched copy and reference), ACE's monkey patch mixed in for an ACE game
   local function ar(bump)
      local C = load_file(K .. '/ai/actions/combat/attack_ranged_action.lua', AR_FILE, bump)
      if opts.ace then
         local Ace = load_file(A .. '/monkey_patches/ace_attack_ranged_action.lua', 'stonehearth_ace/monkey_patches/ace_attack_ranged_action.lua')
         for k, v in pairs(Ace) do if type(v) == 'function' and k:sub(1, 2) ~= '__' then C[k] = v end end
      end
      return C
   end
   W.AR = ar(opts.changed_ar)
   W.ar_orig = { choose = W.AR._choose_attack_action, stop = W.AR.stop_thinking, run = W.AR.run }
   W.AR_REF = ar()
   W.scripts = { ['stonehearth:actions:combat:idle:kite'] = W.kite_factory, ['stonehearth/ai/actions/combat/combat_idle_kite_action.lua'] = W.kite_factory,
                 [AR_FILE] = W.AR }
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   assert(loadstring(BF_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.bf_required_loaded()
   _G.aoc = nil
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end

-- a fight: an archer at (0,0,0), its target `dist` blocks away; an ai that counts think outputs per action
local function fight(dist)
   local archer = W.entity('archer', P3(0, 0, 0))
   archer.weapon = { data = { projectile_uri = 'arrow' }, range = 40, is_valid = function() return true end }
   local target = W.entity('goblin', P3(dist, 0, 0))
   archer.primary = target
   return archer, target
end
local function new_ai(tag) local ai = { tag = tag, out = 0 }; function ai:set_think_output() self.out = self.out + 1 end; return ai end
local function attack(cls, archer, target)        -- a fresh AttackRanged thinking (start_thinking as the engine calls it)
   local inst, ai = setmetatable({}, cls), new_ai('attack')
   inst:start_thinking(ai, archer, { target = target })
   return inst, ai
end
local function kite_start(archer, target) local k = W.KITE(); W.KITE.start(k, new_ai('kite'), archer, { target = target }); return k end
local function kite_stop(k, archer, target) W.KITE.stop(k, new_ai('kite'), archer, { target = target }) end
local function live_ctimers(reason) local n = 0; for _, t in ipairs(W.ctimers) do if not t.dead and (not reason or t.reason == reason) then n = n + 1 end end return n end
local LIMIT = 'stonehearth_expanded_bugfix kite_finish limit'
local RETRY = 'AttackRanged waiting for cooldown'
local SWITCH = 'stonehearth:combat:primary_target_changed'
local function live_traces(e) local n = 0; for _, t in ipairs(W.traces) do if not t.dead and t.e == e then n = n + 1 end end return n end
local function live_listeners(e) local n = 0; for _, l in ipairs(W.listeners) do if not l.dead and l.obj == e and l.ev == SWITCH then n = n + 1 end end return n end
local function counts() return stonehearth_expanded_bugfix._kite_finish.state.n end
local function weapon(data) return { data = data, is_valid = function(self) return not self.gone end } end
local function no_errors(what) expect(not has('failed (the kite and the attack go on as stock)'), what .. ': no kite_finish error line (' .. tostring(has('failed (the kite')) .. ')') end

-- A ------------------------------------------------------------------------------------------------------------------
for _, case in ipairs({ { what = 'ACE game, ACE kite', opts = { ace = true } }, { what = 'stock game, stock kite', opts = { stock_kite = true } },
                        { what = 'ACE game, defaults.json false', opts = { ace = true, defaults = { kite_finish = false } } },
                        { what = 'defaults.json broken', opts = { defaults = 'broken' } } }) do
   world(case.opts)
   expect(has('kite_finish: applied'), 'A ' .. case.what .. ': applied')
   expect(has('kite_finish: ready (off now'), 'A ' .. case.what .. ': off by default')
   expect(W.AR._choose_attack_action ~= W.ar_orig.choose and type(rawget(W.KITE, 'start')) == 'function', 'A ' .. case.what .. ': hooks in place')
   local archer, target = fight(4)
   local k = kite_start(archer, target)
   local a, ai = attack(W.AR, archer, target)
   local b, bi = attack(W.AR_REF, archer, target)
   expect(ai.out == 1 and bi.out == 1, 'A ' .. case.what .. ': off: the attack is ready at once, as the reference (' .. ai.out .. '/' .. bi.out .. ')')
   archer.cd_until = 500
   local a2, ai2 = attack(W.AR, archer, target)
   local b2, bi2 = attack(W.AR_REF, archer, target)
   expect(ai2.out == 0 and bi2.out == 0 and live_ctimers(RETRY) == 2, 'A ' .. case.what .. ': off: a cooldown wait sets stock\'s 1 s retry, as the reference')
   W.fire_ctimers(1000); W.loop()
   expect(ai2.out == 1 and bi2.out == 1, 'A ' .. case.what .. ': off: the retry makes it ready, as the reference')
   kite_stop(k, archer, target); W.loop()
   expect(ai.out == 1 and ai2.out == 1, 'A ' .. case.what .. ': off: the kite stop changes nothing')
end
world({ defaults = { kite_finish = true } })
expect(has('kite_finish: ready (ON now'), 'A: defaults.json true -> on')
print('A ok (off by default: the reference\'s think outputs; defaults.json read)')

-- B / C / D / E --------------------------------------------------------------------------------------------------------
for _, case in ipairs({ { what = 'ACE', opts = { ace = true, cfg = { kite_finish = true } } }, { what = 'stock', opts = { stock_kite = true, cfg = { kite_finish = true } } } }) do
   local w = case.what
   world(case.opts)
   expect(has('kite_finish: ready (ON now; Settings > Gameplay; a kite walk with a melee target within 10 blocks holds the next shot '
              .. 'until the unit is 12 blocks away, the walk ends, the target changes or the unit leaves its leash, at most 1.5 game s, once per shot)'),
          w .. ': on (the ready line)')
   -- B
   local archer, target = fight(4)
   local k = kite_start(archer, target)
   expect(live_ctimers(LIMIT) == 1, 'B ' .. w .. ': the 1.5 s limit timer is set')
   expect(live_traces(archer) == 1 and live_listeners(archer) == 1, 'B ' .. w .. ': a grid-location trace and a target-switch listener on the unit')
   local a, ai = attack(W.AR, archer, target)
   expect(ai.out == 0, 'B ' .. w .. ': the ready attack is held while the walk runs')
   W.loop()
   expect(ai.out == 0, 'B ' .. w .. ': still held after a game loop')
   kite_stop(k, archer, target)
   expect(ai.out == 0, 'B ' .. w .. ': not woken inside the kite stop')
   expect(live_ctimers(LIMIT) == 0, 'B ' .. w .. ': the stop takes the limit timer down')
   expect(live_traces(archer) == 0 and live_listeners(archer) == 0, 'B ' .. w .. ': the stop takes the trace and the listener down')
   W.loop()
   expect(ai.out == 1, 'B ' .. w .. ': woken one game loop after the stop (' .. ai.out .. ')')
   W.loop(); W.fire_ctimers(W.game_now + 5000)
   expect(ai.out == 1, 'B ' .. w .. ': woken once')
   -- D: owed until the next shot
   local k2 = kite_start(archer, target)
   local a2, ai2 = attack(W.AR, archer, target)
   expect(ai2.out == 1 and live_ctimers(LIMIT) == 0, 'D ' .. w .. ': the next walk after a hold holds nothing (' .. ai2.out .. ')')
   kite_stop(k2, archer, target); W.loop()
   local run_ai = new_ai('run')
   function run_ai:set_status_text_key() end
   function run_ai:abort(why) error('ABORT ' .. why) end
   archer.weapon_saved = archer.weapon; archer.weapon = nil         -- stock run aborts at once (no weapon): pass-through check
   local ok, err = pcall(W.AR.run, a2, run_ai, archer, { target = target })
   archer.weapon = archer.weapon_saved
   expect(not ok and tostring(err):find('ABORT Attacker no longer has a valid weapon', 1, true), 'D ' .. w .. ': AttackRanged:run passes stock\'s abort through (' .. tostring(err) .. ')')
   local k3 = kite_start(archer, target)
   local a3, ai3 = attack(W.AR, archer, target)
   expect(ai3.out == 0 and live_ctimers(LIMIT) == 1, 'D ' .. w .. ': after the shot began, the next walk holds again')
   -- C (trim 2): the limit (1.5 game s, was 3 s) wakes it while the walk runs
   W.fire_ctimers(W.game_now + 1499); W.loop()
   expect(ai3.out == 0, 'C ' .. w .. ': still held before 1.5 s')
   W.fire_ctimers(W.game_now + 1)
   expect(ai3.out == 0, 'C ' .. w .. ': not woken inside the limit timer')
   expect(live_traces(archer) == 0 and live_listeners(archer) == 0, 'C ' .. w .. ': the limit takes the trace and the listener down')
   W.loop()
   expect(ai3.out == 1, 'C ' .. w .. ': woken at the 1.5 s limit (' .. ai3.out .. ')')
   kite_stop(k3, archer, target); W.loop()
   expect(ai3.out == 1, 'C ' .. w .. ': the later stop changes nothing')
   expect(counts().by_limit == 1 and counts().by_end == 1, 'C ' .. w .. ': counted: 1 by the limit, 1 by the walk\'s end')
   expect(has('kite_finish: 1 kite walks held the next shot (ended: 0 by the walk\'s end, 0 at 12 blocks from the target, 0 by a '
              .. 'target switch, 0 at the leash edge, 0 by the 1.5 s limit; 0 attacks waited); not held: 0 walks with the target '
              .. 'farther than 10 blocks, 0 against a ranged target, 0 outside the leash, 0 walks before the next shot after a hold'),
          'B ' .. w .. ': the first hold writes the minute line')
   -- E: far / gone target
   local archer2, far = fight(10.5)
   local k4 = kite_start(archer2, far)
   local a4, ai4 = attack(W.AR, archer2, far)
   expect(ai4.out == 1 and live_ctimers(LIMIT) == 0, 'E ' .. w .. ': a target 10.5 blocks away: no hold')
   kite_stop(k4, archer2, far)
   local archer3, near = fight(10)
   local k5 = kite_start(archer3, near)
   local a5, ai5 = attack(W.AR, archer3, near)
   expect(ai5.out == 0, 'E ' .. w .. ': a target exactly 10 blocks away: held')
   kite_stop(k5, archer3, near); W.loop()
   expect(ai5.out == 1, 'E ' .. w .. ': woken')
   local archer4, gone = fight(3)
   gone.valid = false
   local k6 = kite_start(archer4, gone)
   local a6, ai6 = attack(W.AR, archer4, gone)
   expect(ai6.out == 1, 'E ' .. w .. ': a target gone: no hold')
   kite_stop(k6, archer4, gone)
   -- F: stop_thinking while held
   local archer5, t5 = fight(3)
   local k7 = kite_start(archer5, t5)
   local a7, ai7 = attack(W.AR, archer5, t5)
   expect(ai7.out == 0 and a7._attack_types ~= nil, 'F ' .. w .. ': held')
   W.AR.stop_thinking(a7, ai7, archer5, { target = t5 })
   expect(a7._attack_types == nil, 'F ' .. w .. ': stock stop_thinking ran')
   kite_stop(k7, archer5, t5); W.loop()
   expect(ai7.out == 0, 'F ' .. w .. ': a stopped attack is not woken (' .. ai7.out .. ')')
   -- G: the weapon cooldown retry when the walk starts
   local archer6, t6 = fight(3)
   archer6.cd_until = W.game_now + 1500
   local a8, ai8 = attack(W.AR, archer6, t6)
   expect(ai8.out == 0 and live_ctimers(RETRY) == 1, 'G ' .. w .. ': waits for its weapon cooldown with stock\'s 1 s retry')
   local k8 = kite_start(archer6, t6)
   local t_retry = W.game_now + 1000
   for _, t in ipairs(W.ctimers) do if t.reason == RETRY and not t.dead then t_retry = t.at end end
   W.fire_ctimers(t_retry); W.loop()
   expect(ai8.out == 0 and live_ctimers(RETRY) == 0, 'G ' .. w .. ': the retry during the walk is held (no new retry)')
   kite_stop(k8, archer6, t6); W.loop()
   expect(ai8.out == 0 and live_ctimers(RETRY) == 1, 'G ' .. w .. ': woken while still in cooldown: stock\'s next 1 s retry')
   W.fire_ctimers(W.game_now + 1000); W.loop()
   expect(ai8.out == 1, 'G ' .. w .. ': then ready')
   -- H: the setting off during a hold
   local archer7, t7 = fight(3)
   local k9 = kite_start(archer7, t7)
   W.cfg.kite_finish = false
   local a9, ai9 = attack(W.AR, archer7, t7)
   expect(ai9.out == 0, 'H ' .. w .. ': a hold that began stays until its end')
   kite_stop(k9, archer7, t7); W.loop()
   expect(ai9.out == 1, 'H ' .. w .. ': woken at the walk\'s end')
   pcall(W.AR.run, a9, run_ai, archer7, { target = t7 })            -- (the shot: no longer owed)
   local k10 = kite_start(archer7, t7)
   local a10, ai10 = attack(W.AR, archer7, t7)
   expect(ai10.out == 1, 'H ' .. w .. ': off: the next walk holds nothing')
   kite_stop(k10, archer7, t7)
   W.cfg.kite_finish = true
   no_errors('B-H ' .. w)
end
print('B-H ok (held until the walk ends or 1.5 s, woken one loop later, once per shot, near targets only, stop_thinking, retry, live switch)')

-- J-N: the trims of 2026-12-05 (notes kite_review_20261205.md) ----------------------------------------------------------
for _, case in ipairs({ { what = 'ACE', opts = { ace = true, cfg = { kite_finish = true } } }, { what = 'stock', opts = { stock_kite = true, cfg = { kite_finish = true } } } }) do
   local w = case.what
   world(case.opts)
   -- J (trim 1): 12 blocks from the target (out of melee reach) -> the shot is free again
   local archer, target = fight(4)
   local k = kite_start(archer, target)
   local a, ai = attack(W.AR, archer, target)
   W.step(archer, P3(-5, 0, 0)); W.loop()
   expect(ai.out == 0 and live_traces(archer) == 1, 'J ' .. w .. ': 9 blocks from the target: still held')
   W.step(archer, P3(-7.9, 0, 0)); W.loop()
   expect(ai.out == 0, 'J ' .. w .. ': 11.9 blocks: still held')
   W.step(archer, P3(-8, 0, 0))
   expect(ai.out == 0, 'J ' .. w .. ': 12 blocks: not woken inside the trace callback')
   expect(live_ctimers(LIMIT) == 0 and live_traces(archer) == 0 and live_listeners(archer) == 0,
          'J ' .. w .. ': 12 blocks: the limit timer, the trace and the listener are down')
   W.loop()
   expect(ai.out == 1, 'J ' .. w .. ': woken one game loop after the unit is 12 blocks away (' .. ai.out .. ')')
   expect(counts().by_clear == 1, 'J ' .. w .. ': counted "at 12 blocks from the target"')
   kite_stop(k, archer, target); W.loop()
   expect(ai.out == 1 and counts().by_end == 0, 'J ' .. w .. ': the walk\'s later end changes nothing')
   local k2 = kite_start(archer, target)
   local a2, ai2 = attack(W.AR, archer, target)
   expect(ai2.out == 1 and counts().owed == 1, 'J ' .. w .. ': still one hold per shot: the next walk holds nothing')
   kite_stop(k2, archer, target)
   -- a target that follows keeps the hold (the distance counts, not the blocks walked)
   local archer2, t2 = fight(3)
   local k3 = kite_start(archer2, t2)
   local a3, ai3 = attack(W.AR, archer2, t2)
   t2.loc = P3(-6, 0, 0)
   W.step(archer2, P3(-9, 0, 0)); W.loop()
   expect(ai3.out == 0, 'J ' .. w .. ': walked 9 blocks, the target followed (3 apart): still held')
   t2.valid = false
   W.step(archer2, P3(-20, 0, 0)); W.loop()
   expect(ai3.out == 0, 'J ' .. w .. ': the target gone: a step does not release (the walk\'s end / the switch / the limit do)')
   kite_stop(k3, archer2, t2); W.loop()
   expect(ai3.out == 1, 'J ' .. w .. ': woken at the walk\'s end')

   -- K (trim 2): a walk that stays within 12 blocks (the target follows) ends its hold at 1.5 game s, not 3
   expect(stonehearth_expanded_bugfix._kite_finish.HOLD_MS == 1500, 'K ' .. w .. ': HOLD_MS 1500')
   local archer3, t3 = fight(2)
   local start = W.game_now
   local k4 = kite_start(archer3, t3)
   local a4, ai4 = attack(W.AR, archer3, t3)
   for i = 1, 5 do W.step(archer3, P3(-i, 0, 0)); t3.loc = P3(2 - i, 0, 0) end
   W.fire_ctimers(start + 1499); W.loop()
   expect(ai4.out == 0, 'K ' .. w .. ': 1.499 game s, 5 blocks walked: still held')
   W.fire_ctimers(start + 1500); W.loop()
   expect(ai4.out == 1 and counts().by_limit == 1, 'K ' .. w .. ': woken at 1.5 game s (' .. ai4.out .. ')')
   kite_stop(k4, archer3, t3); W.loop()

   -- L (trim 3a): a switch of the unit's primary target ends the hold
   local archer4, t4 = fight(3)
   local other = W.entity('goblin', P3(30, 0, 0))
   local k5 = kite_start(archer4, t4)
   local a5, ai5 = attack(W.AR, archer4, t4)
   W.fire(archer4, SWITCH); W.loop()
   expect(ai5.out == 0 and live_listeners(archer4) == 1, 'L ' .. w .. ': the event while the primary target is still the kite\'s: held')
   W.fire(t4, SWITCH); W.loop()
   expect(ai5.out == 0, 'L ' .. w .. ': another entity\'s event: held')
   archer4.primary = other
   W.fire(archer4, SWITCH)
   expect(ai5.out == 0, 'L ' .. w .. ': not woken inside the listener')
   expect(live_ctimers(LIMIT) == 0 and live_traces(archer4) == 0 and live_listeners(archer4) == 0,
          'L ' .. w .. ': the switch takes the limit timer, the trace and the listener down')
   W.loop()
   expect(ai5.out == 1 and counts().by_switch == 1, 'L ' .. w .. ': woken one game loop after the target switch (' .. ai5.out .. ')')
   kite_stop(k5, archer4, t4); W.loop()
   expect(ai5.out == 1, 'L ' .. w .. ': the walk\'s later end changes nothing')
   local archer5, t5 = fight(3)
   local k6 = kite_start(archer5, t5)
   local a6, ai6 = attack(W.AR, archer5, t5)
   archer5.primary = nil
   W.fire(archer5, SWITCH); W.loop()
   expect(ai6.out == 1 and counts().by_switch == 2, 'L ' .. w .. ': the primary target cleared: woken')
   kite_stop(k6, archer5, t5)

   -- M (trim 3b): the leash (a defend order's zone): stepping outside ends the hold; outside at the start: no hold
   local archer6, t6 = fight(3)
   local k7 = kite_start(archer6, t6)
   local a7, ai7 = attack(W.AR, archer6, t6)
   W.step(archer6, P3(-2, 0, 0)); W.loop()
   expect(ai7.out == 0, 'M ' .. w .. ': inside the leash: held')
   archer6.outside = true
   W.step(archer6, P3(-3, 0, 0))
   expect(ai7.out == 0 and live_ctimers(LIMIT) == 0 and live_traces(archer6) == 0 and live_listeners(archer6) == 0,
          'M ' .. w .. ': a step outside the leash ends the hold (not woken inside the trace callback)')
   W.loop()
   expect(ai7.out == 1 and counts().by_leash == 1, 'M ' .. w .. ': woken one game loop after the leash edge (' .. ai7.out .. ')')
   kite_stop(k7, archer6, t6)
   local archer7, t7 = fight(3)
   archer7.outside = true
   local k8 = kite_start(archer7, t7)
   local a8, ai8 = attack(W.AR, archer7, t7)
   expect(ai8.out == 1 and live_ctimers(LIMIT) == 0 and live_traces(archer7) == 0 and live_listeners(archer7) == 0 and counts().outside == 1,
          'M ' .. w .. ': outside the leash at the walk\'s start: no hold, nothing set up')
   kite_stop(k8, archer7, t7)
   local saved = stonehearth.combat.is_entity_outside_leash
   stonehearth.combat.is_entity_outside_leash = nil
   local archer8, t8 = fight(3)
   archer8.outside = true
   local k9 = kite_start(archer8, t8)
   local a9, ai9 = attack(W.AR, archer8, t8)
   W.step(archer8, P3(-1, 0, 0)); W.loop()
   expect(ai9.out == 0, 'M ' .. w .. ': a combat service without is_entity_outside_leash: held, no error')
   kite_stop(k9, archer8, t8); W.loop()
   expect(ai9.out == 1, 'M ' .. w .. ': woken at the walk\'s end')
   stonehearth.combat.is_entity_outside_leash = saved

   -- N (trim 4): only a melee target starts a hold (its main weapon has no range; ACE's in_range tells them apart so)
   for _, c in ipairs({ { what = 'a bow (range 30)', wpn = weapon({ range = 30, projectile_uri = 'arrow' }), held = false },
                        { what = 'reach 1.6 + range 12 (ACE young ent)', wpn = weapon({ reach = 1.6, range = 12 }), held = false },
                        { what = 'a sword (reach 1.5)', wpn = weapon({ reach = 1.5 }), held = true },
                        { what = 'no weapon', held = true },
                        { what = 'a bow no longer valid', wpn = weapon({ range = 30 }), gone = true, held = true },
                        { what = 'a weapon without weapon data', wpn = weapon(nil), held = true } }) do
      local ar, tg = fight(3)
      tg.weapon = c.wpn
      if c.gone then c.wpn.gone = true end
      local before = counts().ranged
      local kk = kite_start(ar, tg)
      local aa, aai = attack(W.AR, ar, tg)
      if c.held then
         expect(aai.out == 0 and live_ctimers(LIMIT) == 1 and counts().ranged == before, 'N ' .. w .. ': a target with ' .. c.what .. ': held')
      else
         expect(aai.out == 1 and live_ctimers(LIMIT) == 0 and live_traces(ar) == 0 and live_listeners(ar) == 0 and counts().ranged == before + 1,
                'N ' .. w .. ': a target with ' .. c.what .. ': no hold, counted "against a ranged target"')
      end
      kite_stop(kk, ar, tg); W.loop()
      expect(aai.out == 1, 'N ' .. w .. ': a target with ' .. c.what .. ': ready after the walk')
   end
   no_errors('J-N ' .. w)
end
print('J-N ok (the 2026-12-05 trims: 12 blocks, 1.5 s, target switch, leash, melee targets only)')

-- I --------------------------------------------------------------------------------------------------------------------
for _, case in ipairs({ { what = 'changed _choose_attack_action', opts = { ace = true, cfg = { kite_finish = true }, changed_ar = 'function AttackRanged:_choose_attack_action' },
                          line = 'kite_finish: NOT applied (AttackRanged is not the stock one' },
                        { what = 'changed stop_thinking', opts = { cfg = { kite_finish = true }, changed_ar = 'function AttackRanged:stop_thinking' },
                          line = 'kite_finish: NOT applied (AttackRanged is not the stock one' },
                        { what = 'a kite with its own start', opts = { ace = true, cfg = { kite_finish = true }, kite_own_start = true },
                          line = 'kite_finish: NOT applied (the combat idle kite action already has a start / stop of its own' } }) do
   world(case.opts)
   expect(has(case.line), 'I ' .. case.what .. ': "' .. case.line .. '"')
   expect(W.AR._choose_attack_action == W.ar_orig.choose and W.AR.stop_thinking == W.ar_orig.stop and W.AR.run == W.ar_orig.run,
          'I ' .. case.what .. ': AttackRanged untouched')
   expect(case.opts.kite_own_start or rawget(W.KITE, 'start') == nil, 'I ' .. case.what .. ': no start added to the kite')
end
world({ ace = true, other_mod = true, cfg = { kite_finish = true } })
expect(has('kite_finish: applied'), 'I the other mod: applied (the other mod has no fix of this bug)')
print('I ok (pins, the other mod applies, a foreign kite start)')

if failures > 0 then
   print(failures .. ' FAILED')
   os.exit(1)
end
print('kite_finish_test: all ok')

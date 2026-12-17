-- Offline test for the stale primary target fix: stonehearth_expanded_ace PATCH 23 stale_target_drop_ace (ACE observer) and
-- stonehearth_expanded_bugfix stale_target_drop (stock observer); both GAMEPLAY, opt-in. Loads the REAL ACE and the REAL stock
-- find_target_observer.lua in a fake world (sight sensor, aggro table, combat state, combat service, AI task chain,
-- game clock and timers). For each observer (ACE + acefix, stock + bugfix):
--  A. off (ACE: on by default, set to 0 here; stock: off by default): the bug as in the game. A cougar fought at 10 blocks flees out of sight to 40 and then 300 blocks
--     and stays the primary target forever. A raider (menace 3) that comes into sight at 10 blocks is NOT taken: 0.3
--     against 2 x the cougar's stored 1.0.
--  B. on (grace 10 s):
--     1 no new hostile: the cougar is dropped when the grace timer fires (primary target nil, its attack task destroyed)
--     2 the cougar comes back into sight within the grace: kept, the timer changes nothing
--     3 the raider comes into sight during the grace: targets re-scored first, the cougar now 40 / 300, the raider is
--       taken
--     4 a fight in sight (no target leaves sight): the same targets, scores and tasks as with the fix off
--  C. stand-downs: off by default; the other observer's file -> not applied (ACE fix on stock, stock fix on ACE); the other mod
--     (bugfix): applied, the other mod has no fix of this bug; a number switch sets the grace
-- Usage: luarun.exe <lua dll> stale_target_drop_test.lua <ACE find_target_observer.lua> <stock find_target_observer.lua>
--        <stonehearth_expanded_ace_server.lua> <stonehearth_expanded_bugfix_server.lua>
local ACE_PATH, STOCK_PATH, ACEFIX_PATH, BUGFIX_PATH = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACE_SRC, STOCK_SRC, ACEFIX_SRC, BUGFIX_SRC = read(ACE_PATH), read(STOCK_PATH), read(ACEFIX_PATH), read(BUGFIX_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, t = 100000, timers = {}, entities = {} }
local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
nolog.set_prefix = function() return nolog end
nolog.set_entity = function() return nolog end

local P = {}
P.__index = P
local function pt(x, y, z) return setmetatable({ x = x, y = y or 0, z = z or 0 }, P) end
function P:distance_to(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end
function P:distance_to_squared(o) local d = self:distance_to(o); return d * d end
local Point3 = setmetatable({}, { __call = function(_, a, b, c) if type(a) == 'table' then return pt(a.x, a.y, a.z) end return pt(a, b, c) end })

local NEXT_ID = 1000
local function entity(name, at)
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, name = name, valid = true, at = at, comps = {} }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_component(n) return self.comps[n] end
   function e:add_component(n) return self.comps[n] end
   e.comps.mob = { get_world_grid_location = function() return e.at end }
   setmetatable(e, { __tostring = function(s) return s.name end })
   W.entities[e.id] = e
   return e
end

local constants = { combat = { NOT_WITHIN_LEASH_PENALTY_MULTIPLIER = 10, FOCUS_FIRE_MAX_MULTIPLIER = 2.0, MIN_MENACE_FOR_COMBAT = 0.01,
                               CHANGE_TARGET_THRESHOLD_PLAYER = 2.0, CHANGE_TARGET_THRESHOLD_NPC = 1.2 } }
_G.class = class
_G._radiant = { csg = { Point3 = Point3 } }
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },
   util = { get_config = function(_, d) return d end,
            get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and (ev == 'radiant:required_loaded' or ev == 'stonehearth_ace:server:required_loaded') then W.required_loaded = function() b(a) end end
                 return { destroy = function() end } end,
              listen_once = function() return { destroy = function() end } end,
              trigger_async = function() end },
   entities = { get_sight_sensor = function(e) return e.sensor end,
                get_world_location = function(e) return e.at end,
                get_entity = function(id) return W.entities[id] end,
                has_property = function() return false end,
                trace_grid_location = function(e) local tr = {}; function tr:on_changed(fn) e.moved = fn; return self end; function tr:destroy() end; return tr end },
   gamestate = { now = function() return W.t end,
                 set_timer = function(_, ms, fn)
                    local tm = { at = W.t + ms, fn = fn, alive = true }
                    function tm:destroy() self.alive = false end
                    W.timers[#W.timers + 1] = tm
                    return tm
                 end },
   set_realtime_interval = function() return { destroy = function() end } end,
   assert = function(c, f, ...) if not c then error(string.format(f or "assert", ...), 2) end end,
   get_realtime = function() return 0 end,
}
local function advance(ms)                                         -- move the game clock, firing due timers in order
   local target_t = W.t + ms
   while true do
      local best
      for _, tm in ipairs(W.timers) do if tm.alive and tm.at <= target_t and (not best or tm.at < best.at) then best = tm end end
      if not best then break end
      W.t = best.at
      best.alive = false
      best.fn()
   end
   W.t = target_t
end
_G.stonehearth = {
   constants = constants,
   player = { is_npc = function() return false end, are_entities_hostile = function() return true end },
   combat = { get_stance = function() return 'aggressive' end,
              set_primary_target = function(_, e, t) e.combat_state.primary = t end,
              get_assaulting = function() return false end },
}
local real_require = require
local function load_observer(src, chunk)
   _G.require = function(p) if p == 'stonehearth.constants' then return constants end return real_require(p) end
   local FTO = assert(loadstring(src, chunk))()
   _G.require = real_require
   return FTO
end
local function apply(src, chunk, FTO, cfg, other_mod)
   W.log, W.cfg = {}, cfg or {}
   _G.aoc = other_mod and {} or nil
   _G.stonehearth_expanded_ace, _G.stonehearth_expanded_bugfix = nil, nil
   radiant.mods = { load_script = function(uri)
                       if uri == 'stonehearth:observers:find_target' or uri == 'stonehearth/ai/observers/find_target_observer.lua' then return FTO end
                       error('not stubbed ' .. tostring(uri)) end,
                    require = function() return nil end }
   assert(loadstring(src, chunk))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- a unit (archer) with its sensor, aggro table, combat state and AI task chain; an observer of class FTO on it
local function world(FTO)
   W.timers = {}
   local unit = entity('archer', pt(0, 0, 0))
   unit.sight = {}
   local traces = {}
   unit.sensor = { contains_contents = function(_, id) return unit.sight[id] == true end,
                   trace_contents = function() local tr = {}; function tr:on_added(fn) traces.added = fn; return self end
                                                function tr:on_removed(fn) traces.removed = fn; return self end
                                                function tr:destroy() end; return tr end }
   local entries = {}
   local aggro = { get_entries = function() return entries end,
                   get_value = function(_, t) local e = entries[t:get_id()]; return e and e.value end,
                   contains = function(_, t) return t ~= nil and entries[t:get_id()] ~= nil end }
   unit.combat_state = { get_primary_target = function(self) return self.primary end, get_leash_data = function() return nil end }
   unit.tasks = {}
   local ai = { get_task_group = function()
      return { create_task = function(_, name, args)
         local task = { args = args, destroyed = false }
         function task:once() return self end
         function task:notify_completed() return self end
         function task:start() unit.tasks[#unit.tasks + 1] = self; return self end
         function task:get_args() return self.args end
         function task:destroy() self.destroyed = true end
         return task end } end }
   unit.comps['stonehearth:target_tables'] = { get_target_table = function() return aggro end }
   unit.comps['stonehearth:combat_state'] = unit.combat_state
   unit.comps['stonehearth:ai'] = ai
   local obs = setmetatable({ _sv = {} }, FTO)
   obs:initialize()
   obs:create(unit)
   obs:activate()
   obs:post_activate()
   local w = { unit = unit, obs = obs }
   function w.see(t, ...)                                           -- target enters sight (aggro first, as the aggro observer does)
      if not entries[t:get_id()] then
         entries[t:get_id()] = { entity = t, value = t.menace }
         obs:_on_target_table_changed({ 'modify', t:get_id(), t })
      end
      unit.sight[t:get_id()] = true
      traces.added(t:get_id(), t)
   end
   function w.lose(t)                                               -- target leaves sight
      unit.sight[t:get_id()] = nil
      traces.removed(t:get_id())
   end
   function w.hit(t, damage)                                        -- target hits us: aggro up
      entries[t:get_id()].value = entries[t:get_id()].value + damage
      obs:_on_target_table_changed({ 'modify', t:get_id(), t })
   end
   function w.primary() return unit.combat_state.primary end
   function w.task() local tk = unit.tasks[#unit.tasks]; return tk and not tk.destroyed and tk.args.target or nil end
   return w
end

local function scenario_flee(w)                                     -- shared opening: fight at 10, flee to 40, then 300
   local cougar = entity('cougar', pt(10, 0, 0)); cougar.menace = 10
   w.see(cougar)
   w.hit(cougar, 30)                                                -- aggro 40: score 40 / 10 = 4
   expect(w.primary() == cougar and w.task() == cougar, 'opening: the cougar is the target')
   advance(1000)
   cougar.at = pt(40, 0, 0)
   w.lose(cougar)                                                   -- stored score now 40 / 40 = 1.0 (primary exception)
   cougar.at = pt(300, 0, 0)
   return cougar
end

local CASES = {
   { name = 'ACE', src = ACE_SRC, chunk = '@stonehearth_ace/ai/observers/find_target_observer.lua',
     fix_src = ACEFIX_SRC, fix_chunk = '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua',
     on = { ['mods.stonehearth.stonehearth_expanded_stale_target_drop_ace'] = 1 }, tag = 'stale_target_drop_ace',
     -- on by default (off: 0); PATCH 38 follow_attack_order and PATCH 68 swimming_target_skip (on by default) wrap the same
     -- ACE observer: set off in every world here (the test compares stale_target_drop_ace alone with ACE)
     off = { ['mods.stonehearth.stonehearth_expanded_stale_target_drop_ace'] = 0 }, off_text = 'mods.stonehearth.stonehearth_expanded_stale_target_drop_ace = 0; default 1',
     base = { ['mods.stonehearth.stonehearth_expanded_follow_attack_order'] = 0, ['mods.stonehearth.stonehearth_expanded_swimming_target_skip'] = 0 },
     other_src = STOCK_SRC, other_chunk = '@stonehearth/ai/observers/find_target_observer.lua' },
   { name = 'stock', src = STOCK_SRC, chunk = '@stonehearth/ai/observers/find_target_observer.lua',
     fix_src = BUGFIX_SRC, fix_chunk = '@stonehearth/stonehearth_expanded/bugfix_server.lua',
     on = { ['mods.stonehearth_expanded_bugfix.stale_target_drop'] = true }, tag = 'stale_target_drop',
     -- on by default since 2026-11-22 (the stock twin of the ACE fix; off: false)
     off = { ['mods.stonehearth_expanded_bugfix.stale_target_drop'] = false }, off_text = 'mods.stonehearth_expanded_bugfix.stale_target_drop = false; default true',
     other_src = ACE_SRC, other_chunk = '@stonehearth_ace/ai/observers/find_target_observer.lua' },
}
local function cfg_of(C, extra)                                     -- the case's base settings plus extra
   local t = {}
   for k, v in pairs(C.base or {}) do t[k] = v end
   for k, v in pairs(extra or {}) do t[k] = v end
   return t
end
for _, C in ipairs(CASES) do
   -- A: on by default, off when set off (ACE: 0; stock: false)
   if C.off then
      local Fd = load_observer(C.src, C.chunk)
      apply(C.fix_src, C.fix_chunk, Fd, cfg_of(C))
      expect(has(C.tag .. ': applied') and has(C.tag .. ': on (grace 10 s'), C.name .. ' A: applied by default')
   end
   local F0 = load_observer(C.src, C.chunk)
   local s0, c0 = F0._calculate_target_cost_benefit, F0._on_sensor_contents_changed
   apply(C.fix_src, C.fix_chunk, F0, cfg_of(C, C.off))
   expect(has(C.tag .. ': NOT applied (off (' .. C.off_text) and F0._calculate_target_cost_benefit == s0 and F0._on_sensor_contents_changed == c0,
          C.name .. (C.off and ' A: off when set to 0' or ' A: off by default'))
   do
      local w = world(F0)
      local cougar = scenario_flee(w)
      advance(60000)
      expect(w.primary() == cougar and w.task() == cougar, C.name .. ' A: the fled cougar stays the target after 60 s (the bug)')
      local raider = entity('raider', pt(10, 0, 0)); raider.menace = 3
      w.see(raider)
      expect(w.primary() == cougar, C.name .. ' A: the raider in sight (0.3) does not beat 2 x the stored 1.0')
   end
   print(C.name .. ' A ok')

   -- B: on
   local F = load_observer(C.src, C.chunk)
   apply(C.fix_src, C.fix_chunk, F, cfg_of(C, C.on))
   expect(has(C.tag .. ': applied') and has(C.tag .. ': on (grace 10 s'), C.name .. ' B: applied')
   do -- 1
      local w = world(F)
      local cougar = scenario_flee(w)
      W.log = {}
      advance(9000)
      expect(w.primary() == cougar, C.name .. ' B1: still the target inside the grace')
      advance(2000)
      expect(w.primary() == nil and w.task() == nil, C.name .. ' B1: dropped when the grace ran out, task destroyed')
      expect(has(C.tag .. ': a primary target out of sight past the grace time was dropped'), C.name .. ' B1: logged')
   end
   do -- 2
      local w = world(F)
      local cougar = scenario_flee(w)
      advance(5000)
      cougar.at = pt(12, 0, 0)
      w.see(cougar)                                                  -- back in sight
      advance(30000)
      expect(w.primary() == cougar and w.task() == cougar, C.name .. ' B2: back in sight within the grace -> kept')
   end
   do -- 3
      local w = world(F)
      local cougar = scenario_flee(w)
      advance(3000)
      local raider = entity('raider', pt(10, 0, 0)); raider.menace = 3
      W.log = {}
      w.see(raider)
      expect(w.primary() == raider and w.task() == raider, C.name .. ' B3: re-scored (cougar 40 / 300), the raider is taken')
      expect(has(C.tag .. ': a hostile came into sight while the primary target was out of sight; targets re-scored'), C.name .. ' B3: logged')
   end
   do -- 4: a fight in sight gives the same result with and without the fix
      local function fight(FX)
         local w = world(FX)
         local a = entity('wolf', pt(8, 0, 0)); a.menace = 5
         local b = entity('goblin', pt(20, 0, 0)); b.menace = 6
         local out = {}
         w.see(a); out[#out + 1] = tostring(w.primary())
         w.see(b); out[#out + 1] = tostring(w.primary())
         w.hit(b, 40); out[#out + 1] = tostring(w.primary())
         advance(20000)
         a.at = pt(2, 0, 0); w.hit(a, 100); out[#out + 1] = tostring(w.primary())
         advance(20000); out[#out + 1] = tostring(w.primary()) .. ' ' .. tostring(w.task())
         return table.concat(out, ',')
      end
      local off, on = fight(F0), fight(F)
      expect(off == on, C.name .. ' B4: same targets in a fight in sight: ' .. off .. ' vs ' .. on)
   end
   print(C.name .. ' B ok')

   -- C: stand-downs
   local Fo = load_observer(C.other_src, C.other_chunk)
   local so = Fo._calculate_target_cost_benefit
   apply(C.fix_src, C.fix_chunk, Fo, cfg_of(C, C.on))
   expect(has(C.tag .. ': NOT applied (FindTargetObserver is not the') and Fo._calculate_target_cost_benefit == so, C.name .. ' C: the other observer file -> not applied')
   local F7 = load_observer(C.src, C.chunk)
   local cfg = cfg_of(C)
   for k in pairs(C.on) do cfg[k] = 25 end
   apply(C.fix_src, C.fix_chunk, F7, cfg)
   expect(has(C.tag .. ': on (grace 25 s'), C.name .. ' C: a number sets the grace')
   if C.name == 'stock' then
      local Fa = load_observer(C.src, C.chunk)
      local sa = Fa._calculate_target_cost_benefit
      apply(C.fix_src, C.fix_chunk, Fa, cfg_of(C, C.on), true)
      expect(has('stale_target_drop: applied') and Fa._calculate_target_cost_benefit ~= sa, 'stock C: the other mod: applied (the other mod has no fix of this bug)')
   end
   print(C.name .. ' C ok')
end
-- D (ACE): another mod's pass-through wrapper of the target score in the slot. Rogue (Workshop 3817675108) wraps
-- _calculate_target_cost_benefit at its server init (rogue/rogue_server.lua:42-45: a hidden target scores 0, all else goes
-- to the function under it). PATCH 23 goes over it (GitHub issue #26: with Rogue the fix stood down, party members kept a
-- fled snake as their target for good, and ACE's join_combat sent their party mates in an aggressive stance to them all night).
-- A wrapper from any other file still stands it down.
do
   local C = CASES[1]
   local function wrap(FX, chunk, line)
      local src = string.rep('\n', line - 1) .. 'local FX = ...; local old_score = FX._calculate_target_cost_benefit\n'
            .. 'FX._calculate_target_cost_benefit = function(self, location, target, ...)\n'
            .. '   if target and target.hidden then return 0 end\n'
            .. '   return old_score(self, location, target, ...)\n'
            .. 'end\n'
      assert(loadstring(src, chunk))(FX)
      return FX._calculate_target_cost_benefit
   end
   local Fr = load_observer(C.src, C.chunk)
   local rogue = wrap(Fr, '@rogue/rogue_server.lua', 41)
   apply(C.fix_src, C.fix_chunk, Fr, cfg_of(C, C.on))
   expect(has(C.tag .. ': applied') and has('rogue/rogue_server.lua') and Fr._calculate_target_cost_benefit ~= rogue, 'ACE D: applied over Rogue\'s wrapper')
   do
      local w = world(Fr)
      local cougar = scenario_flee(w)
      advance(9000)
      expect(w.primary() == cougar, 'ACE D: still the target inside the grace')
      advance(2000)
      expect(w.primary() == nil and w.task() == nil, 'ACE D: dropped when the grace ran out (over Rogue)')
   end
   do
      local w = world(Fr)
      local ghost = entity('ghost', pt(5, 0, 0)); ghost.menace = 10; ghost.hidden = true
      w.see(ghost)
      expect(Fr._calculate_target_cost_benefit(w.obs, pt(0, 0, 0), ghost, 10) == 0, 'ACE D: Rogue\'s hidden target still scores 0 under ours')
      ghost.hidden = nil
      expect(Fr._calculate_target_cost_benefit(w.obs, pt(0, 0, 0), ghost, 10) > 0, 'ACE D: the same target not hidden scores as ACE')
   end
   local Fu = load_observer(C.src, C.chunk)
   local other = wrap(Fu, '@some_mod/some_mod_server.lua', 41)
   apply(C.fix_src, C.fix_chunk, Fu, cfg_of(C, C.on))
   expect(has(C.tag .. ': NOT applied (FindTargetObserver is not the') and Fu._calculate_target_cost_benefit == other, 'ACE D: another file\'s wrapper -> not applied')
   print('ACE D ok')
end
print('PASS')

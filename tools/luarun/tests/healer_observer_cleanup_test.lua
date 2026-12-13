-- Offline test for stonehearth_expanded_bugfix healer_observer_cleanup (on by default; exact; dev-comment bug #8).
-- Loads the REAL stock find_healable_target_observer.lua, alone and with the REAL Workshop ACE mixin
-- (ace_find_healable_target_observer.lua) mixed in as ACE does, plus the REAL stonehearth_expanded_bugfix_server.lua (heal_score_gone,
-- on by default, applies too). Fake world: a healer with sight sensor, healing target table, combat state, work order and
-- task groups; three allies at half health with player-id traces and health / incapacitation listeners.
--  A. on by default; set false: not applied; the stock leak reproduced: after destroy() every ally's player-id trace and health /
--     incapacitation listeners, and the work-order listener, are still live; an ally's health change then re-scores on
--     the dead healer and throws (the :600 error)
--  B. on: destroy() removes all ally traces and listeners and the work-order listener; the same health change runs
--     nothing; a second _initialize_running does not double the work-order listener; a healer without a location scores
--     a patient 0 (stock: throws); with a location every score is the same as stock's
--  C. composes with heal_score_gone (both applied, heal_score_gone's _update_target_score kept); a moved stock file and
--     the other mod -> not applied
-- With ACE 0.9.6.22's mixin (it brings its own _calculate_target_cost_benefit, which handles a healer without a
-- location) the "stock+ACE" runs check the 'ace' variant: the trace / listener parts as above, ACE's scoring function
-- left as it is (no throw there in stock+ACE either), and a moved ACE function -> not applied.
-- Usage: luarun.exe <lua dll> healer_observer_cleanup_test.lua <stock find_healable_target_observer.lua>
--        <ACE ace_find_healable_target_observer.lua> <stonehearth_expanded_bugfix_server.lua>
local OBS_PATH, ACE_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local OBS_SRC, ACE_SRC, MOD_SRC = read(OBS_PATH), read(ACE_PATH), read(MOD_PATH)
local ACE_HAS_SCORE = ACE_SRC:find('function AceFindHealableTargetObserver:_calculate_target_cost_benefit', 1, true) ~= nil
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, listeners = {}, traces = {}, queue = {} }
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
nolog.set_prefix = function() return nolog end
nolog.set_entity = function() return nolog end

local P = {}
P.__index = P
local function pt(x, y, z) return setmetatable({ x = x, y = y or 0, z = z or 0 }, P) end
function P:distance_to(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end

local NEXT_ID = 100
local function entity(name, at)
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, name = name, valid = true, at = at, comps = {}, health = 100, max_health = 100 }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_component(n) return self.comps[n] end
   function e:get(n) return self.comps[n] end
   function e:add_component(n) return self.comps[n] end
   function e:trace_player_id()
      local tr = { kind = 'player_id', owner = e, dead = false }
      function tr:on_changed(fn) self.fn = fn; return self end
      function tr:destroy() self.dead = true end
      W.traces[#W.traces + 1] = tr
      return tr
   end
   e.comps.mob = { get_world_grid_location = function() return e.at end }
   e.comps['stonehearth:attributes'] = {}
   setmetatable(e, { __tostring = function(s) return s.name end })
   return e
end

-- events: listeners recorded; emit calls the live ones (method form: fn(self, args))
local function listen(obj, ev, a, b)
   local l = { obj = obj, ev = ev, self_ = b and a or nil, fn = b or a, dead = false }
   function l:destroy() self.dead = true end
   W.listeners[#W.listeners + 1] = l
   return l
end
local function emit(obj, ev, args)
   for _, l in ipairs(W.listeners) do
      if not l.dead and l.obj == obj and l.ev == ev then
         if l.self_ then l.fn(l.self_, args) else l.fn(args) end
      end
   end
end
local function flush() while #W.queue > 0 do local q = table.remove(W.queue, 1); emit(q[1], q[2], q[3]) end end
local function live(pred) local n = 0 for _, l in ipairs(W.listeners) do if not l.dead and pred(l) then n = n + 1 end end return n end
local function live_traces() local n = 0 for _, t in ipairs(W.traces) do if not t.dead then n = n + 1 end end return n end

local constants = { combat = { NOT_WITHIN_LEASH_PENALTY_MULTIPLIER = 10, HEALING_IGNORE_TARGET_SCORE_THRESHOLD = 10, HEALING_CHANGE_TARGET_THRESHOLD = 2 } }
local function task() local t = {}; function t:once() return self end; function t:notify_completed() return self end
   function t:start() return self end; function t:destroy() self.destroyed = true end; function t:get_args() return self.args end; return t end
_G.class = class
_G._radiant = { csg = { Point3 = pt } }
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },
   util = { get_config = function(_, d) return d end,
            get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and (ev == 'radiant:required_loaded' or ev == 'stonehearth_ace:server:required_loaded') then W.required_loaded = function() b(a) end end
                 return listen(obj, ev, a, b) end,
              listen_once = function() return { destroy = function() end } end,
              trigger_async = function(obj, ev, args) W.queue[#W.queue + 1] = { obj, ev, args } end,
              trigger = function(obj, ev, args) emit(obj, ev, args) end },
   entities = { get_sight_sensor = function(e) return e.sensor end,
                get_entity = function(id) return W.by_id[id] end,
                get_world_location = function(e) return e.at end,
                get_entity_data = function() return nil end,
                get_health = function(e) return e.health end,
                get_health_percentage = function(e) return e.health / e.max_health end,
                get_effective_health_percentage = function(e) return e.health / e.max_health end,
                get_resource_percentage = function() return 1 end,
                is_entity_suspended = function() return false end,
                trace_grid_location = function(e) local tr = {}; function tr:on_changed() return self end; function tr:destroy() end; return tr end },
   set_realtime_interval = function() return { destroy = function() end } end,
   get_realtime = function() return 0 end,
}
_G.stonehearth = {
   constants = constants,
   player = { are_entities_friendly = function() return true end },
   combat = { get_stance = function() return 'aggressive' end, get_primary_target = function() return nil end,
              set_primary_target = function() end, entity_can_target_type = function() return true end,
              is_in_combat = function() return false end },
   town = { get_town = function() return { create_task_for_group = function(_, g, n, args) local t = task(); t.args = args; return t end } end },
}
local real_require = require
local function load_obs(with_ace, src, ace_src)
   local FHT
   _G.require = function(p) if p == 'constants' or p == 'stonehearth.constants' then return constants end; if p == 'stonehearth.ai.observers.find_healable_target_observer' then return FHT end; return real_require(p) end
   FHT = assert(loadstring(src or OBS_SRC, '@stonehearth/ai/observers/find_healable_target_observer.lua'))()
   if with_ace then
      local ACE = assert(loadstring(ace_src or ACE_SRC, '@stonehearth_ace/monkey_patches/ace_find_healable_target_observer.lua'))()
      for k, v in pairs(ACE) do if type(k) == 'string' and k:sub(1, 2) ~= '__' then FHT[k] = v end end
   end
   _G.require = real_require
   return FHT
end
local function apply(FHT, cfg, other_mod)
   W.log, W.cfg = {}, cfg or {}
   _G.aoc = other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   radiant.mods = { load_script = function(p) error('not stubbed ' .. tostring(p)) end,
                    require = function(p) if p == 'stonehearth.ai.observers.find_healable_target_observer' then return FHT end return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- a healer that sees three hurt allies
local function world(FHT)
   W.listeners, W.traces, W.queue, W.by_id = {}, {}, {}, {}
   local healer = entity('cleric', pt(0, 0, 0))
   local sight, traces = {}, {}
   healer.sensor = { contains_contents = function(_, id) return sight[id] == true end,
                     trace_contents = function() local tr = {}; function tr:on_added(fn) traces.added = fn; return self end
                                                  function tr:on_removed(fn) traces.removed = fn; return self end
                                                  function tr:push_object_state() return self end
                                                  function tr:destroy() end; return tr end }
   local entries = {}
   local tt = {}
   function tt:clear() entries = {}; radiant.events.trigger_async(self, 'stonehearth:target_table_changed', { 'clear' }) end
   function tt:get_value(t) return t and entries[t:get_id()] end
   function tt:set_value(t, v) entries[t:get_id()] = v; radiant.events.trigger_async(self, 'stonehearth:target_table_changed', { 'modify', t:get_id(), t }) end
   function tt:modify_value(t, d) entries[t:get_id()] = (entries[t:get_id()] or 0) + d; radiant.events.trigger_async(self, 'stonehearth:target_table_changed', { 'modify', t:get_id(), t }) end
   function tt:remove_entry(id) entries[id] = nil end
   function tt:contains(t) return t ~= nil and entries[t:get_id()] ~= nil end
   function tt:get_entries() local out = {} for id, v in pairs(entries) do out[id] = { entity = W.by_id[id], value = v } end return out end
   healer.comps['stonehearth:target_tables'] = { get_target_table = function() return tt end }
   healer.comps['stonehearth:combat_state'] = { get_leash_data = function() return nil end, get_primary_target = function() return nil end }
   healer.comps['stonehearth:work_order'] = { is_work_order_enabled = function() return true end }
   healer.comps['stonehearth:ai'] = { get_task_group = function() return { create_task = function(_, n, args) local t = task(); t.args = args; return t end } end }
   W.by_id[healer.id] = healer
   local obs = setmetatable({ _sv = {} }, FHT)
   obs:initialize()
   obs:create(healer)
   obs:activate()
   obs:post_activate()
   flush()
   local allies = {}
   for i = 1, 3 do
      local a = entity('ally' .. i, pt(4 + i, 0, 0))
      a.health = 50
      a.comps['stonehearth:incapacitation'] = { is_incapacitated = function() return false end, is_rescued = function() return false end }
      W.by_id[a.id] = a
      sight[a.id] = true
      traces.added(a.id, a)
      allies[i] = a
   end
   flush()
   return { healer = healer, obs = obs, allies = allies, sight = sight }
end
local function ally_listeners(w) return live(function(l) for _, a in ipairs(w.allies) do if l.obj == a then return true end end return false end) end
local function work_order_listeners(w) return live(function(l) return l.obj == w.healer and l.ev == 'stonehearth:work_order:status_changed' end) end

for _, with_ace in ipairs({ false, true }) do
   local ace_score = with_ace and ACE_HAS_SCORE                    -- ACE 0.9.6.22 brings its own scoring function
   local tag = ace_score and 'stock+ACE 0.9.6.22' or with_ace and 'stock+ACE' or 'stock'
   -- A: off
   do
      local Fd = load_obs(with_ace)
      local rd = Fd._remove_all_entities_traces
      apply(Fd, {})
      expect(has('healer_observer_cleanup: applied') and Fd._remove_all_entities_traces ~= rd, tag .. ' A: applied by default')
      local F0 = load_obs(with_ace)
      local r0, i0, u0, c0 = F0._remove_all_entities_traces, F0._initialize_running, F0._unsubscribe_from_events, F0._calculate_target_cost_benefit
      apply(F0, { ['mods.stonehearth_expanded_bugfix.healer_observer_cleanup'] = false })
      expect(has('healer_observer_cleanup: NOT applied (off (mods.stonehearth_expanded_bugfix.healer_observer_cleanup = false; default true))')
             and F0._remove_all_entities_traces == r0 and F0._initialize_running == i0 and F0._unsubscribe_from_events == u0
             and F0._calculate_target_cost_benefit == c0, tag .. ' A: off when set false')
      expect(has('heal_score_gone: applied'), tag .. ' A: heal_score_gone on by default')
      local w = world(F0)
      expect(ally_listeners(w) == 9 and live_traces() == 3 and work_order_listeners(w) == 1, tag .. ' A: setup (9 ally listeners, 3 traces, 1 work-order listener): '
             .. ally_listeners(w) .. ' / ' .. live_traces() .. ' / ' .. work_order_listeners(w))
      w.obs:destroy()
      expect(ally_listeners(w) == 9 and live_traces() == 3 and work_order_listeners(w) == 1, tag .. ' A: stock destroy leaves them all (the bug)')
      w.healer.at = nil
      w.allies[1].health = 40
      local ok = pcall(emit, w.allies[1], 'stonehearth:expendable_resource_changed:health', { entity = w.allies[1] })
      if ace_score then   -- ACE 0.9.6.22's scoring function handles the missing location; the leak above stays
         expect(ok, tag .. " A: ACE's own scoring function does not throw there")
      else
         expect(not ok, tag .. ' A: an ally health change on the dead healer throws (the :600 error)')
      end
   end
   print(tag .. ' A ok')

   -- B: on
   local F = load_obs(with_ace)
   local Fs = load_obs(with_ace)                                    -- a stock copy for the same-scores check
   apply(F, { ['mods.stonehearth_expanded_bugfix.healer_observer_cleanup'] = true })
   expect(has('healer_observer_cleanup: applied') and has('heal_score_gone: applied'), tag .. ' B: applied (with heal_score_gone)')
   expect(stonehearth_expanded_bugfix._healer_observer_cleanup_variant == (ace_score and 'ace' or 'stock'), tag .. ' B: the '
          .. (ace_score and 'ace' or 'stock') .. ' variant: ' .. tostring(stonehearth_expanded_bugfix._healer_observer_cleanup_variant))
   do
      local w = world(F)
      expect(ally_listeners(w) == 9 and live_traces() == 3 and work_order_listeners(w) == 1, tag .. ' B: same setup as stock')
      w.obs:_initialize_running()
      expect(work_order_listeners(w) == 1, tag .. ' B: a second _initialize_running does not double the work-order listener')
      W.log = {}
      w.obs:destroy()
      expect(ally_listeners(w) == 0 and live_traces() == 0, tag .. ' B: destroy removes every ally trace and listener')
      expect(work_order_listeners(w) == 0, tag .. ' B: and the work-order listener')
      expect(has("healer_observer_cleanup: a healer's observer removed its 3 allies' traces (stock left them)"), tag .. ' B: logged')
      w.healer.at = nil
      w.allies[1].health = 40
      expect(pcall(emit, w.allies[1], 'stonehearth:expendable_resource_changed:health', { entity = w.allies[1] }), tag .. ' B: the health change runs nothing now')
   end
   do -- no location / same scores
      local w = world(F)
      local a = w.allies[2]
      local loc = pt(0, 0, 0)
      local ws = world(Fs)                                           -- stock instance, same setup
      for _, hs in ipairs({ 0, 5, 50, 100 }) do
         local s1 = w.obs:_calculate_target_cost_benefit(loc, a, hs)
         local s2 = ws.obs:_calculate_target_cost_benefit(loc, ws.allies[2], hs)
         expect(s1 == s2, tag .. ' B: with a location the score is stock\'s: ' .. tostring(s1) .. ' vs ' .. tostring(s2))
      end
      if ace_score then   -- ACE's own function, not wrapped: the same answer as stock+ACE, no throw
         local src = debug.getinfo(F._calculate_target_cost_benefit, 'S').source
         expect(src:find('ace_find_healable_target_observer', 1, true), tag .. " B: ACE's scoring function left as it is: " .. src)
         local ok1, s1 = pcall(w.obs._calculate_target_cost_benefit, w.obs, nil, a, 50)
         local ok2, s2 = pcall(ws.obs._calculate_target_cost_benefit, ws.obs, nil, ws.allies[2], 50)
         expect(ok1 and ok2 and s1 == s2, tag .. ' B: no location: ACE\'s own answer: ' .. tostring(s1) .. ' vs ' .. tostring(s2))
      else
         expect(w.obs:_calculate_target_cost_benefit(nil, a, 50) == 0, tag .. ' B: no location -> 0')
         expect(not pcall(ws.obs._calculate_target_cost_benefit, ws.obs, nil, ws.allies[2], 50), tag .. ' B: (stock throws there)')
      end
      expect(w.obs:_calculate_target_cost_benefit(nil, nil, 50) == 0, tag .. ' B: no location, no target -> 0 (as stock)')
   end
   print(tag .. ' B ok')

   -- C: composition and stand-downs
   do
      local Fc = load_obs(with_ace)
      local stock_uts = Fc._update_target_score
      apply(Fc, { ['mods.stonehearth_expanded_bugfix.healer_observer_cleanup'] = true })
      expect(Fc._update_target_score ~= stock_uts and has('heal_score_gone: applied') and has('healer_observer_cleanup: applied'), tag .. ' C: both guards on the same observer')
      local Fm = load_obs(with_ace, '\n' .. OBS_SRC)
      local rm = Fm._remove_all_entities_traces
      apply(Fm, { ['mods.stonehearth_expanded_bugfix.healer_observer_cleanup'] = true })
      expect(has('healer_observer_cleanup: NOT applied (FindHealableTargetObserver is not the stock one') and Fm._remove_all_entities_traces == rm, tag .. ' C: moved -> not applied')
      local Fa = load_obs(with_ace)
      local ra = Fa._remove_all_entities_traces
      apply(Fa, { ['mods.stonehearth_expanded_bugfix.healer_observer_cleanup'] = true }, true)
      expect(has('healer_observer_cleanup: NOT applied (another mod is installed)') and Fa._remove_all_entities_traces == ra, tag .. ' C: the other mod -> not applied')
      if ace_score then   -- ACE's scoring function moved: neither variant matches
         local Fx = load_obs(true, nil, '\n' .. ACE_SRC)
         local rx = Fx._remove_all_entities_traces
         apply(Fx, { ['mods.stonehearth_expanded_bugfix.healer_observer_cleanup'] = true })
         expect(has('healer_observer_cleanup: NOT applied (FindHealableTargetObserver is not the stock one') and Fx._remove_all_entities_traces == rx,
                tag .. ' C: a moved ACE scoring function -> not applied')
      end
   end
   print(tag .. ' C ok')
end
print('PASS')

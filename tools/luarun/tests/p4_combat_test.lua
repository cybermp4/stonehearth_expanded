-- p4_combat_test.lua - offline test of the RC 3 round 3 package P4 bakes in combat code (patches\smod\stonehearth\...,
-- each through patches\smod_new\stonehearth\stonehearth_expanded\baked.lua):
--   defend_rearm                      ai/actions/combat/defend_melee_action.lua _on_defense_timer_fired
--   target_think_stopped (no switch)  ai/actions/combat/get_primary_target_action.lua start_thinking / _update_think_output
--   siege_gate                        ai/actions/siege/run_to_siege_object.lua start_thinking
--   combat_actions_copy               components/combat_state/combat_state_component.lua _compile_combat_actions
--   kitty_friend_radius               ai/lib/raycast_lib.lua get_visible_items_in_radius / _is_visible
-- In a model of the game's sandbox, the stock and the patched files loaded whole under their game names:
--  A. the file shape; B. stock vs patched on the same inputs (equal except the intended change, which happens), the slot
--  lines, the patched file without the helper (require raises / answers nil) acts as stock; C. each switch off: stock's
--  behaviour, an "off (" slot line; the fix without a switch reads no setting; D. no bugfix fix touches these functions
--  (their pins are baked_lines_test's); with ACE, its monkey patches of these classes leave the patched functions alone;
--  E. twin-file functions in the slots are replaced by ours, other files' left; F. each mutation must FAIL.
-- Usage: luarun.exe <lua dll> p4_combat_test.lua <stock stonehearth dir> <patched dir (patches\smod)> <baked.lua>
--        <stonehearth_expanded_bugfix_server.lua> [<ACE stonehearth_ace dir>] [mutation]
--   mutation = no_listener | keep_flag | listener_always | no_return | self_entity | no_copy | appeal_radius
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'p4_bakes_lib.lua')
local MUT = { no_listener = true, keep_flag = true, listener_always = true, no_return = true, self_entity = true, no_copy = true,
              appeal_radius = true }
local A = L.args(MUT)
local expect = L.expect
local DEF = 'ai/actions/combat/defend_melee_action.lua'
local GPT = 'ai/actions/combat/get_primary_target_action.lua'
local SIEGE = 'ai/actions/siege/run_to_siege_object.lua'
local CSC = 'components/combat_state/combat_state_component.lua'
local RAY = 'ai/lib/raycast_lib.lua'
local M = A.mutation
if M == 'no_listener' then
   L.SRC[DEF] = L.mutate(L.patched(DEF), 'if self._defense_scheduled then return end end self:_add_assault_listener() end', 'if self._defense_scheduled then return end end end')
elseif M == 'keep_flag' then
   L.SRC[DEF] = L.mutate(L.patched(DEF), 'self:_destroy_defense_timer() self._defense_scheduled = false stonehearth_expanded_baked.ran', 'self:_destroy_defense_timer() stonehearth_expanded_baked.ran')
elseif M == 'listener_always' then
   L.SRC[GPT] = L.mutate(L.patched(GPT), 'if self._is_thinking and not self._target_changed_trace then', 'if true then')
elseif M == 'no_return' then
   L.SRC[GPT] = L.mutate(L.patched(GPT), "no think output set') end return end", "no think output set') end end")
elseif M == 'self_entity' then
   L.SRC[SIEGE] = L.mutate(L.patched(SIEGE), "and entity or self._entity local assaulting", "and self._entity or self._entity local assaulting")
elseif M == 'no_copy' then
   L.SRC[CSC] = L.mutate(L.patched(CSC), 'then actions = {} for k, v in pairs(stonehearth_expanded_json) do actions[k] = v end else', 'then actions = stonehearth_expanded_json else')
elseif M == 'appeal_radius' then
   L.SRC[RAY] = L.mutate(L.patched(RAY), '> (stonehearth_expanded_radius or stonehearth.constants.appeal.APPEAL_SAMPLE_RADIUS) then', '> (stonehearth.constants.appeal.APPEAL_SAMPLE_RADIUS) then')
end
L.sandbox()

-- A ---------------------------------------------------------------------------------------------------------------------
L.shape(DEF, '3,123,125', { { 114, 124 }, { 68, 85 }, { 14, 34 }, { 126, 159 } })
L.shape(GPT, '3,21,23,26,36,37,42,51', { { 14, 25 }, { 27, 50 }, { 52, 62 } })
L.shape(SIEGE, '7,9,10,12,32', { { 8, 31 } })
L.shape(CSC, '419,426,427,442,462', { { 423, 461 }, { 277, 286 }, { 289, 292 } })
L.shape(RAY, '4,75,81,83,88,89,95', { { 71, 80 }, { 83, 94 }, { 27, 42 } })

local W
local function safe(fn, ...)
   local ok, r = pcall(fn, ...)
   return ok and r or ('ERROR ' .. tostring(r))
end
local function rec(s) W.calls[#W.calls + 1] = s end

-- defend_rearm --------------------------------------------------------------------------------------------------------------
local function def_world(which, cfg, helper)
   W = L.world({ cfg = cfg })
   W.helper = helper
   W.calls, W.timers, W.listeners, W.assaults, W.now = {}, {}, {}, {}, 0
   W.globals._radiant = { math = { get_default_rng = function() return {} end } }
   W.listen = function(obj, ev, a, b)
      local l = { obj = obj, ev = ev, self_ = b and a or nil, fn = b or a, alive = true }
      function l:destroy() rec('unlisten'); self.alive = false end
      W.listeners[#W.listeners + 1] = l
      rec('listen ' .. ev)
      return l
   end
   W.radiant.gamestate = { now = function() return W.now end }
   W.st.combat = {
      get_combat_actions = function() return {} end,
      get_assault_events = function() return W.assaults end,
      choose_defense_action = function(_, e, types, impact) return { time_to_impact = 100, name = 'parry' } end,
      set_timer = function(_, name, d, fn)
         local t = { at = W.now + d, fn = fn, alive = true }
         W.timers[#W.timers + 1] = t
         rec('timer ' .. d)
         return { destroy = function() if t.alive then rec('timer_destroy') end t.alive = false end }
      end,
   }
   W.DEF = L.load(W, which, DEF)
   return W
end
local function fire_timers(until_t)
   while true do
      local best
      for _, t in ipairs(W.timers) do if t.alive and t.at <= until_t and (best == nil or t.at < best.at) then best = t end end
      if not best then break end
      best.alive = false; W.now = best.at; best.fn()
   end
   W.now = until_t
end
local function assault(name, at)
   return { name = name, attack_method = 'melee', impact_time = at, assault_active = true }
end
local function emit_assault(e, ctx)
   W.assaults[#W.assaults + 1] = ctx
   for _, l in ipairs(W.listeners) do if l.alive and l.obj == e and l.ev == 'stonehearth:combat:assault' then l.fn(l.self_, ctx) end end
end
local function cancel(ctx)
   for i, c in ipairs(W.assaults) do if c == ctx then table.remove(W.assaults, i) break end end
   ctx.assault_active = false
end
-- an attack called off before its defense is due; then a second attack (pending = it came while the first was planned)
local function called_off(which, cfg, pending, helper)
   def_world(which, cfg, helper)
   local e = { valid = true }
   function e:is_valid() return self.valid end
   local ai = { set_think_output = function() rec('think_output at ' .. W.now) end }
   local inst = L.new(W.DEF, {})
   inst:start_thinking(ai, e, {})
   local a1 = assault('a1', 1000)
   emit_assault(e, a1)                      -- defense planned: timer at 700
   W.now = 300
   local a2 = assault('a2', 2000)
   if pending then emit_assault(e, a2) end  -- (no listener now: only in the list)
   W.now = 400; cancel(a1)
   fire_timers(800)
   if not pending then emit_assault(e, a2) end
   fire_timers(3000)
   inst:stop_thinking(ai, e, {})
   return table.concat(W.calls, '|')
end
local d1s, d1p = safe(called_off, 'stock', nil, false), safe(called_off, 'patched', nil, false)
local PRE = 'listen stonehearth:combat:assault|unlisten|timer 700'
expect(d1s == PRE, 'defend B: stock: after the called-off attack no listener and no defense ever again: ' .. d1s)
expect(d1p == PRE .. '|listen stonehearth:combat:assault|unlisten|timer 900|think_output at 1700', 'defend B: patched: listening again, the next attack is defended: ' .. d1p)
local d2s, d2p = safe(called_off, 'stock', nil, true), safe(called_off, 'patched', nil, true)
expect(d2s == PRE, 'defend B: stock: a pending attack is never defended: ' .. d2s)
expect(d2p == PRE .. '|timer 1000|think_output at 1700', 'defend B: patched: the attack pending in the list is defended at once: ' .. d2p)
-- the defense comes while the attack is on: as stock
local function on_time(which, cfg)
   def_world(which, cfg)
   local e = { is_valid = function() return true end }
   local ai = { set_think_output = function() rec('think_output at ' .. W.now) end }
   local inst = L.new(W.DEF, {})
   inst:start_thinking(ai, e, {})
   emit_assault(e, assault('a1', 1000))
   fire_timers(3000)
   inst:stop_thinking(ai, e, {})
   return table.concat(W.calls, '|')
end
expect(safe(on_time, 'stock') == safe(on_time, 'patched') and safe(on_time, 'stock') == PRE .. '|think_output at 700', 'defend B: an attack still on: as stock')
called_off('patched', nil, false)
W.game_loop()
expect(W.has('baked: defend_rearm: on (_on_defense_timer_fired, stonehearth/' .. DEF .. ':114-124: in its slot)')
       and W.has('baked: defend_rearm: a defense planned against an attack that was called off: listening for attacks again (the first time)'), 'defend B: slot + ran lines: ' .. W.dump())
for _, h in ipairs({ 'raise', 'nil' }) do
   expect(safe(called_off, 'patched', nil, false, h) == d1s and safe(called_off, 'patched', nil, true, h) == d2s, 'defend B: helper ' .. h .. ': as stock')
end
local DOFF = { ['mods.stonehearth.stonehearth_expanded_defend_rearm'] = false }
expect(safe(called_off, 'patched', DOFF, false) == d1s and safe(called_off, 'patched', DOFF, true) == d2s, 'defend C: off: as stock')
W.game_loop()
expect(W.has('baked: defend_rearm: off ('), 'defend C: off slot line')
def_world('patched')
local ours_def = W.DEF._on_defense_timer_fired
W.DEF._on_defense_timer_fired = L.twin_fn('v969_defendrearm.lua')
W.game_loop()
expect(W.DEF._on_defense_timer_fired == ours_def and W.has('baked: defend_rearm: on (_on_defense_timer_fired, stonehearth/' .. DEF .. ':114-124: took it back from'), 'defend E: twin replaced')

-- target_think_stopped ------------------------------------------------------------------------------------------------------
local function gpt_world(which, helper)
   W = L.world()
   W.helper = helper
   W.calls, W.listeners, W.delays = {}, {}, {}
   W.globals._radiant = { om = { Entity = 'Entity' } }
   local plain_loop = W.radiant.on_game_loop_once
   W.radiant.on_game_loop_once = function(name, cb)
      if name ~= 'GetPrimaryTarget start_thinking' then return plain_loop(name, cb) end
      local d = { cb = cb, alive = true }
      W.delays[#W.delays + 1] = d
      return { destroy = function() d.alive = false end }
   end
   W.listen = function(obj, ev, a, b)
      local l = { ev = ev, fn = b or a, alive = true }
      function l:destroy() rec('unlisten'); self.alive = false end
      W.listeners[#W.listeners + 1] = l
      rec('listen')
      return l
   end
   W.st.combat = { get_primary_target = function() return W.target end }
   W.radiant.entities.can_see = function(e, t) return t ~= nil and W.see end
   W.GPT = L.load(W, which, GPT)
   return W
end
local function run_delays() local ds = W.delays; W.delays = {}; for _, d in ipairs(ds) do if d.alive then d.cb() end end end
local function changed() for _, l in ipairs(W.listeners) do if l.alive then l.fn() end end end
local function live() local n = 0 for _, l in ipairs(W.listeners) do if l.alive then n = n + 1 end end return n end
-- the engine stops the action's thinking inside set_think_output (stop_on_set) or clear_think_output (stop_on_clear)
local function gpt_case(which, stop_on_set, stop_on_clear, helper)
   gpt_world(which, helper)
   local inst = L.new(W.GPT, {})
   local stopped = false
   local ai
   ai = { set_think_output = function(_, o) rec((stopped and 'think_output after stop ' or 'think_output ') .. tostring(o.target))
                                          if stop_on_set then stopped = true; inst:stop_thinking(ai, 'e', {}) end end,
          clear_think_output = function() rec(stopped and 'clear after stop' or 'clear')
                                          if stop_on_clear then stopped = true; inst:stop_thinking(ai, 'e', {}) end end }
   W.target, W.see = nil, true
   inst:start_thinking(ai, 'e', {})
   run_delays()
   W.target = 'goblin'; changed()
   W.target = 'wolf'; changed()
   if not stopped then inst:stop_thinking(ai, 'e', {}) end
   return table.concat(W.calls, '|') .. ' live ' .. live()
end
local function both(a, b, c)
   return safe(gpt_case, 'stock', a, b), safe(gpt_case, 'patched', a, b)
end
local n_s, n_p = both(false, false)
expect(n_s == n_p and n_s == 'listen|think_output goblin|clear|think_output wolf|unlisten live 0', 'target B: thinking not stopped: as stock: ' .. n_s .. ' / ' .. n_p)
local s_s, s_p = both(true, false)
expect(s_s == 'listen|think_output goblin|unlisten live 0', 'target B (reference): stop inside set_think_output after the listener: ' .. s_s)
expect(s_p == s_s, 'target B: same when stopped after the listener exists')
-- stopped inside the FIRST update (a target already there when the loop runs)
local function first_update(which, helper)
   gpt_world(which, helper)
   local inst = L.new(W.GPT, {})
   local ai
   ai = { set_think_output = function() rec('think_output'); inst:stop_thinking(ai, 'e', {}) end, clear_think_output = function() rec('clear') end }
   W.target, W.see = 'goblin', true
   inst:start_thinking(ai, 'e', {})
   run_delays()
   return table.concat(W.calls, '|') .. ' live ' .. live()
end
local f_s, f_p = safe(first_update, 'stock'), safe(first_update, 'patched')
expect(f_s == 'think_output|listen live 1', 'target B: stock makes the listener after thinking stopped (leaked): ' .. f_s)
expect(f_p == 'think_output live 0', 'target B: patched makes none: ' .. f_p)
local c_s, c_p = both(false, true)
expect(c_s == 'listen|think_output goblin|clear|unlisten|think_output after stop wolf live 0', 'target B: stock sets a think output after the clear stopped thinking: ' .. c_s)
expect(c_p == 'listen|think_output goblin|clear|unlisten live 0', 'target B: patched returns after the clear: ' .. c_p)
for _, h in ipairs({ 'raise', 'nil' }) do
   expect(safe(first_update, 'patched', h) == f_p and safe(gpt_case, 'patched', false, true, h) == c_p, 'target B: helper ' .. h .. ': the guard needs no helper')
end
gpt_world('patched')
first_update('patched')
W.game_loop()
expect(W.has('baked: target_think_stopped: on (no switch; start_thinking, stonehearth/' .. GPT .. ':14-25: in its slot)')
       and W.has('baked: target_think_stopped: on (no switch; _update_think_output, stonehearth/' .. GPT .. ':27-50: in its slot)')
       and W.has('baked: target_think_stopped: thinking stopped during the first target check: no target listener made (the first time)'), 'target B: slot + ran lines: ' .. W.dump())
expect(W.reads['mods.stonehearth.stonehearth_expanded_target_think_stopped'] == nil, 'target C: no switch read')
gpt_world('patched')
local ours_st = W.GPT.start_thinking
W.GPT.start_thinking = L.twin_fn('v453_targetepoch.lua')
W.game_loop()
expect(W.GPT.start_thinking == ours_st and W.has('took it back from'), 'target E: twin replaced')

-- siege_gate ------------------------------------------------------------------------------------------------------------
local function siege_world(which, cfg, helper)
   W = L.world({ cfg = cfg })
   W.helper = helper
   W.calls, W.assaulting, W.defending = {}, {}, {}
   W.st.combat = { get_assaulting = function(_, e) return e ~= nil and W.assaulting[e] or false end,
                   get_defending = function(_, e) return e ~= nil and W.defending[e] or false end }
   local chain = {}
   function chain:execute() return self end
   W.st.ai = { filter_from_key = function(_, key, pid, fn) return fn end, BACK = function() return {} end,
               create_compound_action = function(_, base) chain._base_action = base; return chain end }
   W.st.player = { are_entities_hostile = function(_, a, b) return b.hostile end }
   W.radiant.entities.get_player_id = function() return 'player_1' end
   W.radiant.entities.get_entity_data = function(item, k) return item.siege end
   W.radiant.entities.get_health = function(item) return item.health end
   W.RTS = L.load(W, which, SIEGE)._base_action
   return W
end
local ITEMS = { { hostile = true, siege = {}, health = 5, attrs = true }, { hostile = false, siege = {}, health = 5, attrs = true },
                { hostile = true, siege = nil, health = 5, attrs = true }, { hostile = true, siege = {}, health = 0, attrs = true },
                { hostile = true, siege = {}, health = 5, attrs = false } }
for _, it in ipairs(ITEMS) do function it:get_component() return self.attrs and {} or nil end end
local function siege_case(which, cfg, state, helper)
   siege_world(which, cfg, helper)
   local e = { name = 'goblin_breaker' }
   if state == 'assault' then W.assaulting[e] = true elseif state == 'defend' then W.defending[e] = true end
   local out
   local ai = { set_think_output = function(_, o)
      local t = {}
      for i, it in ipairs(ITEMS) do t[i] = tostring(o.filter_fn(it)) end
      out = 'think_output ' .. table.concat(t, ',')
   end }
   W.RTS.start_thinking(L.new(W.RTS, {}), ai, e, {})
   return out or 'stays in the fight'
end
for _, st in ipairs({ 'none', 'assault', 'defend' }) do
   local s, p = safe(siege_case, 'stock', nil, st), safe(siege_case, 'patched', nil, st)
   expect(s == 'think_output true,false,false,false,false', 'siege B: stock always looks for a siege object (' .. st .. '): ' .. s)
   if st == 'none' then expect(p == s, 'siege B: not in a fight: as stock')
   else expect(p == 'stays in the fight', 'siege B: in a fight (' .. st .. '): stays in it: ' .. p) end
   for _, h in ipairs({ 'raise', 'nil' }) do expect(safe(siege_case, 'patched', nil, st, h) == s, 'siege B: helper ' .. h .. ': as stock') end
   expect(safe(siege_case, 'patched', { ['mods.stonehearth.stonehearth_expanded_siege_gate'] = 'false' }, st) == s, 'siege C: off: as stock')
end
siege_case('patched', nil, 'assault')
W.game_loop()
expect(W.has('baked: siege_gate: on (start_thinking, stonehearth/' .. SIEGE .. ':8-31: in its slot)')
       and W.has('baked: siege_gate: a siege breaker in a fight stayed in it (the first time)'), 'siege B: slot + ran lines: ' .. W.dump())
siege_world('patched')
local ours_siege = W.RTS.start_thinking
W.RTS.start_thinking = L.twin_fn('v379_siegegate.lua')
W.game_loop()
expect(W.RTS.start_thinking == ours_siege and W.has('baked: siege_gate: on (start_thinking, stonehearth/' .. SIEGE .. ':8-31: took it back from'), 'siege E: twin replaced')

-- combat_actions_copy ------------------------------------------------------------------------------------------------------
local function csc_world(which, cfg, helper)
   W = L.world({ cfg = cfg })
   W.helper = helper
   W.globals._radiant = { csg = { Point3 = {}, Cube3 = {} } }
   W.radiant.entities.get_entity_data = function(e, k) return e.data and e.data[k] end
   W.CSC = L.load(W, which, CSC)
   return W
end
local KEY = 'stonehearth:combat:melee_attacks'
local function names(list) local t = {} for i, a in ipairs(list) do t[i] = a.name end return table.concat(t, ',') end
local function footmen(which, cfg, helper)
   csc_world(which, cfg, helper)
   local shared = { [KEY] = { { name = 'punch', priority = 1, active_frame = 9 }, { name = 'kick', priority = 2, active_frame = 12 } } }
   local sword = { data = { [KEY] = { { name = 'slash', priority = 3, active_frame = 15 } } } }
   local function unit(items)
      local e = { data = shared, items = items }
      function e:get_component(n) if n == 'stonehearth:equipment' then return { get_all_items = function() return e.items end } end end
      return L.new(W.CSC, { _entity = e, _combat_actions = {} })
   end
   local armed, bare = unit({ sword }), unit({})
   local out = {}
   out[#out + 1] = 'armed ' .. names(armed:get_combat_actions(KEY))
   armed:recompile_combat_actions(KEY)
   armed:recompile_combat_actions(KEY)
   out[#out + 1] = 'recompiled ' .. names(armed:get_combat_actions(KEY))
   out[#out + 1] = 'bare ' .. names(bare:get_combat_actions(KEY))
   out[#out + 1] = 'json ' .. names(shared[KEY])
   local nojson = unit({ sword }); nojson._entity.data = {}
   out[#out + 1] = 'no list ' .. names(nojson:get_combat_actions(KEY))
   out[#out + 1] = 'impact ' .. tostring(armed:get_combat_actions(KEY)[1].time_to_impact)
   return table.concat(out, ' | ')
end
local cs_s, cs_p = safe(footmen, 'stock'), safe(footmen, 'patched')
expect(cs_s == 'armed slash,kick,punch | recompiled slash,slash,slash,kick,punch | bare slash,slash,slash,kick,punch | json slash,slash,slash,kick,punch | no list slash | impact 500',
       'actions B: stock adds the sword\'s attack to the shared list on every compile, for every unit of the kind: ' .. cs_s)
expect(cs_p == 'armed slash,kick,punch | recompiled slash,kick,punch | bare kick,punch | json punch,kick | no list slash | impact 500',
       'actions B: patched: a copy per unit, the shared list untouched: ' .. cs_p)
for _, h in ipairs({ 'raise', 'nil' }) do expect(safe(footmen, 'patched', nil, h) == cs_s, 'actions B: helper ' .. h .. ': as stock') end
expect(safe(footmen, 'patched', { ['mods.stonehearth.stonehearth_expanded_combat_actions_copy'] = 0 }) == cs_s, 'actions C: off: as stock')
footmen('patched')
W.game_loop()
expect(W.has('baked: combat_actions_copy: on (_compile_combat_actions, stonehearth/' .. CSC .. ':423-461: in its slot)')
       and W.has('baked: combat_actions_copy: the equipment\'s combat actions went into a copy of the entity\'s own list (stock: into the shared list) (the first time)'),
       'actions B: slot + ran lines: ' .. W.dump())
csc_world('patched')
local oth_c = L.other_fn('mods/some_mod/combat.lua')
W.CSC._compile_combat_actions = oth_c
W.game_loop()
expect(W.CSC._compile_combat_actions == oth_c and W.has('baked: combat_actions_copy: NOT in its slot: _compile_combat_actions is held by mods/some_mod/combat.lua'), 'actions E: another mod left (no twin file)')

-- kitty_friend_radius --------------------------------------------------------------------------------------------------------
local PT = {}
PT.__index = PT
local function Point3(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, PT) end
PT.__add = function(a, b) return Point3(a.x + b.x, a.y + b.y, a.z + b.z) end
function PT:distance_to(o) return math.sqrt((self.x - o.x) ^ 2 + (self.y - o.y) ^ 2 + (self.z - o.z) ^ 2) end
function PT:to_closest_int() return self.x .. ',' .. self.y .. ',' .. self.z end
local Point3T = setmetatable({ zero = Point3(0, 0, 0) }, { __call = function(_, ...) return Point3(...) end })
local CUBE = {}
CUBE.__index = CUBE
local function Cube3(p) return setmetatable({ min = p, max = p + Point3(1, 1, 1) }, CUBE) end
function CUBE:inflated(p) return setmetatable({ min = Point3(self.min.x - p.x, self.min.y - p.y, self.min.z - p.z), max = self.max + p }, CUBE) end
function CUBE:translated(p) return setmetatable({ min = self.min + p, max = self.max + p }, CUBE) end
local function ray_world(which, cfg, helper)
   W = L.world({ cfg = cfg })
   W.helper = helper
   W.blocked = {}
   W.globals._radiant = { csg = { Point3 = Point3T, Cube3 = Cube3 } }
   W.globals._physics = { walk_line = function(_, s, f, fn) fn(f) end, is_blocked = function(_, p) return W.blocked[p.x] == true end }
   W.st.constants.appeal = { APPEAL_SAMPLE_RADIUS = 7 }
   W.radiant._root_entity_id = 1
   W.radiant.terrain = {
      get_entities_at_point = function() return { [1] = {} } end,
      get_entities_in_cube = function(c)
         local out = {}
         for _, it in ipairs(W.items) do
            local p = it.p
            if p.x >= c.min.x and p.x < c.max.x and p.y >= c.min.y and p.y < c.max.y and p.z >= c.min.z and p.z < c.max.z then out[#out + 1] = it end
         end
         return out
      end }
   W.RL = L.load(W, which, RAY, { constants = { raycast = { STANDING_RAYCAST_HEIGHT = 2, SLEEPING_RAYCAST_HEIGHT = 1 } } })
   W.items = {}
   for i, d in ipairs({ 3, 6, 10, 15, 19, 22 }) do
      local it = { name = 'u' .. d, p = Point3(d, 0, 0), friend = d ~= 6 }
      function it:get_component(n) if n == 'mob' then return { get_world_location = function() return it.p end } end end
      W.items[#W.items + 1] = it
   end
   W.blocked[10] = true
   return W
end
local function friends(which, radius, cfg, helper)
   ray_world(which, cfg, helper)
   local r = W.RL.get_visible_items_in_radius(Point3(0, 0, 0), radius, function(it) return it.friend end)
   local t = {}
   for i, it in ipairs(r) do t[i] = it.name end
   return table.concat(t, ',')
end
for _, rad in ipairs({ 20, 7, 5, 3 }) do
   local s, p = safe(friends, 'stock', rad), safe(friends, 'patched', rad)
   local want = ({ [20] = 'u3,u15,u19', [7] = 'u3', [5] = 'u3', [3] = 'u3' })[rad]
   if rad == 20 then
      expect(s == 'u3', 'radius B: stock: the 20-block friend search stops at the appeal radius 7: ' .. s)
      expect(p == want, 'radius B: patched: friends out to 20 blocks (one behind a wall not): ' .. p)
   else
      expect(p == want and s == p, 'radius B: radius ' .. rad .. ': ' .. s .. ' / ' .. p)
   end
   for _, h in ipairs({ 'raise', 'nil' }) do expect(safe(friends, 'patched', rad, nil, h) == s, 'radius B: helper ' .. h .. ': as stock') end
   expect(safe(friends, 'patched', rad, { ['mods.stonehearth.stonehearth_expanded_kitty_friend_radius'] = false }) == s, 'radius C: off: as stock (' .. rad .. ')')
end
friends('patched', 20)
W.game_loop()
expect(W.has('baked: kitty_friend_radius: on (get_visible_items_in_radius, stonehearth/' .. RAY .. ':71-80: in its slot)')
       and W.has('baked: kitty_friend_radius: on (_is_visible, stonehearth/' .. RAY .. ':83-94: in its slot)'), 'radius B: slot lines: ' .. W.dump())
ray_world('patched')
local ours_vis, ours_get = W.RL._is_visible, W.RL.get_visible_items_in_radius
W.RL._is_visible = L.twin_fn('v560_catradius.lua')
W.RL.get_visible_items_in_radius = L.twin_fn('v560_catradius.lua')
W.game_loop()
expect(W.RL._is_visible == ours_vis and W.RL.get_visible_items_in_radius == ours_get and W.count('took it back from') == 2, 'radius E: both twins replaced')

-- D / ACE -------------------------------------------------------------------------------------------------------------------
-- no bugfix fix replaces these functions; the bugfix's stow table pins the siege action's start_thinking at 8-31 by span
-- (TSB.stock, table-driven: checked here); baked_lines_test checks the literal pins on these files
local bugfix = L.read(A.bugfix)
for _, k in ipairs({ 'defend_melee_action', 'get_primary_target_action', 'GetPrimaryTarget', '_compile_combat_actions', '_on_defense_timer_fired',
                     'get_visible_items_in_radius' }) do
   expect(not bugfix:find(k, 1, true), 'D: the bugfix file does not touch ' .. k)
end
expect(bugfix:find("{ 'siege/run_to_siege_object.lua', 'start_thinking', 8, 31,", 1, true) ~= nil, 'D: the stow table pins the siege start_thinking at 8-31')
siege_world('patched')
local info = debug.getinfo(W.RTS.start_thinking, 'S')
expect(info.linedefined == 8 and info.lastlinedefined == 31 and info.source:find('stonehearth/ai/actions/siege/run_to_siege_object.lua', 1, true),
       'D: the patched siege start_thinking keeps that span (' .. info.linedefined .. '-' .. info.lastlinedefined .. ')')
if A.ace then
   local function ace(p) return L.read(A.ace .. '/monkey_patches/' .. p) end
   local defend, cs, ray = ace('ace_defend_melee_action.lua'), ace('ace_combat_state_component.lua'), ace('ace_raycast_lib.lua')
   expect(defend:find('function AceDefendMelee:run', 1, true) and not defend:find('_on_defense_timer_fired', 1, true), 'ACE: its defend patch replaces run only')
   expect(not cs:find('_compile_combat_actions', 1, true) and not cs:find('get_combat_actions', 1, true), 'ACE: its combat state patch leaves the action compile alone')
   expect(not ray:find('get_visible_items_in_radius', 1, true) and not ray:find('_is_visible', 1, true), 'ACE: its raycast patch leaves the friend search alone')
   local manifest = L.read(A.ace .. '/manifest.json')
   for _, f in ipairs({ DEF, GPT, SIEGE, CSC, RAY }) do expect(not manifest:find('"stonehearth/' .. f, 1, true), 'ACE: ' .. f .. ' not overridden') end
end
L.finish()

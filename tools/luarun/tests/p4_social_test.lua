-- p4_social_test.lua - offline test of the RC 3 round 3 package P4 bakes in the talk code (patches\smod\stonehearth\...,
-- each through patches\smod_new\stonehearth\stonehearth_expanded\baked.lua):
--   lonely_retry                      ai/actions/conversation/conversation_initiate_action.lua _on_social_attr_changed
--   talk_range_first (no switch)      services/server/conversation/conversation_service.lua _is_in_range
--   conversation_conclusion_fallback  lib/conversation/conversation_lib.lua get_talk_effects_for_stage (no switch)
-- In a model of the game's sandbox, the stock and the patched files loaded whole under their game names:
--  A. the file shape; B. stock vs patched on the same inputs (equal except the intended change, which happens), the slot
--  lines, the patched file without the helper (require raises / answers nil) acts as stock; C. lonely_retry off: stock's
--  behaviour; the two fixes without a switch read no setting;
--  D. the real stonehearth_expanded_bugfix_server.lua over the patched talk action: social_value_missing still guards a
--     creature without the resource and wraps the baked function (whose retry still runs, once); with the other mod
--     installed and its two wrappers in the slot, ours goes over the baked function in their place at the first game
--     loop (their wrappers are not called again: no second retry); with only the retry wrapper, the slot check takes it
--     back first and ours wraps the baked function;
--  E. the twin files' functions in the slots are replaced by ours; another file's are left, said;
--  F. each mutation must FAIL.
-- Usage: luarun.exe <lua dll> p4_social_test.lua <stock stonehearth dir> <patched dir (patches\smod)> <baked.lua>
--        <stonehearth_expanded_bugfix_server.lua> [<ACE stonehearth_ace dir>] [mutation]
--   mutation = no_retry | clear_always | range_last | no_fallback | no_marker_social | wrong_twin
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'p4_bakes_lib.lua')
local MUT = { no_retry = true, clear_always = true, range_last = true, no_fallback = true, no_marker_social = true, wrong_twin = true }
local A = L.args(MUT)
local expect = L.expect
local IC_FILE = 'ai/actions/conversation/conversation_initiate_action.lua'
local CS_FILE = 'services/server/conversation/conversation_service.lua'
local LIB_FILE = 'lib/conversation/conversation_lib.lua'
local M = A.mutation
if M == 'no_retry' then
   L.SRC[IC_FILE] = L.mutate(L.patched(IC_FILE), "and (self._ready or (stonehearth_expanded_baked_ok and stonehearth_expanded_baked.on('lonely_retry'))) then", 'and (self._ready) then')
elseif M == 'clear_always' then
   L.SRC[IC_FILE] = L.mutate(L.patched(IC_FILE), 'if stonehearth_expanded_was_ready then ai:clear_think_output() end', 'ai:clear_think_output()')
elseif M == 'range_last' then
   L.SRC[CS_FILE] = L.mutate(L.patched(CS_FILE), '* stonehearth.constants.conversation.MAX_FRIEND_DISTANCE then return false end', '* stonehearth.constants.conversation.MAX_FRIEND_DISTANCE * 1e9 then return false end')
elseif M == 'no_fallback' then
   L.SRC[LIB_FILE] = L.mutate(L.patched(LIB_FILE), "end if animations == nil then animations = { '' }", "end if false then animations = { '' }")
elseif M == 'no_marker_social' then
   L.SRC[IC_FILE] = L.mutate(L.patched(IC_FILE), 'InitiateConversation._stonehearth_expanded_baked_lonely_retry = InitiateConversation._on_social_attr_changed', '')
elseif M == 'wrong_twin' then
   L.SRC[CS_FILE] = L.mutate(L.patched(CS_FILE), "{ 'quick_wins.lua' }", "{ 'quick_win.lua' }")
end
L.sandbox()

-- A ---------------------------------------------------------------------------------------------------------------------
L.shape(IC_FILE, '2,60,61,62,64,81', { { 33, 80 }, { 10, 20 }, { 22, 31 } })
L.shape(CS_FILE, '2,122,144', { { 121, 143 }, { 92, 119 } })
L.shape(LIB_FILE, '3,63,64,66,83', { { 10, 82 } })

local function safe(fn, ...)
   local ok, r = pcall(fn, ...)
   return ok and r or ('ERROR ' .. tostring(r))
end

-- the talk action world -------------------------------------------------------------------------------------------------
local W
local function ic_world(which, cfg, helper)
   W = L.world({ cfg = cfg })
   W.helper = helper
   W.calls, W.timers, W.listeners = {}, {}, {}
   W.globals._radiant = { om = { Entity = 'Entity' } }
   W.listen = function(obj, ev, a, b)
      local l = { fn = b or a, self_ = b and a or nil, alive = true, ev = ev }
      function l:destroy() W.calls[#W.calls + 1] = 'listener_destroy'; self.alive = false end
      W.listeners[#W.listeners + 1] = l
      W.calls[#W.calls + 1] = 'listen ' .. ev
      return l
   end
   W.st.constants.conversation = { MAX_LONELINESS_TALK_RETRY_INTERVAL = '1h' }
   W.st.calendar = { set_interval = function(_, name, d, fn)
      local t = { fn = fn, alive = true }
      function t:destroy() W.calls[#W.calls + 1] = 'timer_destroy'; self.alive = false end
      W.timers[#W.timers + 1] = t
      W.calls[#W.calls + 1] = 'timer ' .. name .. ' ' .. d
      return t
   end }
   W.IC = L.load(W, which, IC_FILE)
   W.scripts['stonehearth/' .. IC_FILE] = W.IC
   return W
end
-- spec: kind = 'social' | 'animal' | 'none'; res = 'value' | 'no_value' | 'no_component'; value; threshold; conversation;
-- target (an entity or nil)
local function creature(spec)
   local e = { comps = {} }
   local social = { get_talk_threshold = function() return spec.threshold end, get_citizen_to_talk_to = function() return spec.target end }
   if spec.kind == 'social' then e.comps['stonehearth:social'] = social elseif spec.kind == 'animal' then e.comps['stonehearth:animal_social'] = social end
   if spec.conversation ~= nil then e.comps['stonehearth:conversation'] = { is_in_conversation = function() return spec.conversation end } end
   if spec.res ~= 'no_component' then
      e.comps['stonehearth:expendable_resources'] = {
         get_value = function(_, k) if spec.res == 'value' then return spec.value end return nil end,
         get_min_value = function() return 0 end }
   end
   function e:get_component(n) return self.comps[n] end
   return setmetatable(e, { __tostring = function() return 'critter' end })
end
local function ai()
   local function rec(s) W.calls[#W.calls + 1] = s end
   return { set_debug_progress = function(_, s) rec('progress ' .. s) end, set_think_output = function() rec('think_output') end,
            clear_think_output = function() rec('clear_think_output') end, set_utility = function(_, u) rec(string.format('utility %.4f', u)) end }
end
-- one life of an action: start_thinking, changes (value / target / res, or timer = true: the retry timer fires), stop
local function life(spec, changes)
   W.calls, W.listeners, W.timers = {}, {}, {}
   local inst = L.new(W.IC, {})
   local e, a = creature(spec), ai()
   W.IC.start_thinking(inst, a, e, {})
   for _, c in ipairs(changes) do
      if c.value ~= nil then spec.value = c.value end
      if c.res then spec.res = c.res end
      if c.target ~= nil then spec.target = c.target or nil end
      if c.timer then
         for _, t in ipairs(W.timers) do if t.alive then t.fn() end end
      else
         for _, l in ipairs(W.listeners) do if l.alive then l.fn() end end
      end
   end
   W.IC.stop_thinking(inst, a, e, {})
   return table.concat(W.calls, '|')
end
local FRIEND = { _name = 'friend' }
local function spec(value, target) return { kind = 'social', res = 'value', value = value, threshold = 40, conversation = false, target = target } end
-- alone at zero when thinking starts; a friend comes by; the retry timer fires
local ALONE = function() return spec(0, nil), { { target = FRIEND, timer = true } } end
-- falls to zero with nobody around; a friend comes; the timer fires
local FALLS = function() return spec(10, nil), { { value = 0 }, { target = FRIEND, timer = true } } end
-- ready with a friend at zero, the friend leaves (stock's own retry path)
local LEAVES = function() return spec(0, FRIEND), { { target = false }, { target = FRIEND, timer = true } } end
local function run(which, cfg, case, helper)
   ic_world(which, cfg, helper)
   return life(case())
end
local a_stock, a_patched = safe(run, 'stock', nil, ALONE), safe(run, 'patched', nil, ALONE)
local T = 'listen stonehearth:expendable_resource_changed:social_satisfaction|progress satisfaction = 0; threshold = 40|'
expect(a_stock == T .. 'utility 1.0000|listener_destroy',
       'lonely B: stock: alone at zero, no retry, the friend is never looked for: ' .. a_stock)
expect(a_patched == T .. 'timer zero satisfaction timer 1h|utility 1.0000|progress satisfaction = 0; threshold = 40|think_output|utility 1.0000|listener_destroy|timer_destroy',
       'lonely B: patched: the retry timer finds the friend: ' .. a_patched)
W.game_loop()
expect(W.has('baked: lonely_retry: on (_on_social_attr_changed, stonehearth/' .. IC_FILE .. ':33-80: in its slot)'), 'lonely B: slot line: ' .. W.dump())
expect(W.has('baked: lonely_retry: a lonely citizen with nobody to talk to got the retry timer (the first time)'), 'lonely B: ran line')
local f_stock, f_patched = safe(run, 'stock', nil, FALLS), safe(run, 'patched', nil, FALLS)
expect(not f_stock:find('think_output|', 1, true) and f_patched:find('timer zero satisfaction timer 1h', 1, true) and f_patched:find('|think_output|', 1, true)
       and not f_patched:find('clear_think_output', 1, true), 'lonely B: falls to zero alone: patched retries (stock does not): ' .. f_stock .. ' // ' .. f_patched)
expect(safe(run, 'stock', nil, LEAVES) == safe(run, 'patched', nil, LEAVES), 'lonely B: the stock retry path (a ready talk goes away) is unchanged')
for _, h in ipairs({ 'raise', 'nil' }) do
   expect(safe(run, 'patched', nil, ALONE, h) == a_stock and safe(run, 'patched', nil, FALLS, h) == f_stock, 'lonely B: helper ' .. h .. ': as stock')
end
-- random lives: never at zero -> equal to stock with the fix on; any values -> equal to stock with the fix off
local LOFF = { ['mods.stonehearth.stonehearth_expanded_lonely_retry'] = false }
local r = L.lcg(4242)
local diff_with_zero = 0
for i = 1, 1500 do
   local zero_ok = i % 2 == 0
   local function val() if zero_ok and r(4) == 1 then return 0 end return r(100) end
   local kinds = { 'social', 'animal', 'none' }
   local s = { kind = kinds[r(3)], res = 'value', value = val(), threshold = 40, conversation = ({ true, false })[r(2)], target = r(3) > 1 and FRIEND or nil }
   local ch = {}
   for j = 1, 6 do
      ch[j] = { value = val(), timer = r(5) == 1 }
      if r(4) == 1 then ch[j].target = (r(2) == 1) and FRIEND or false end
   end
   local function copy(t) local c = {} for k, v in pairs(t) do c[k] = v end return c end
   local function copies(cs) local o = {} for k, v in ipairs(cs) do o[k] = copy(v) end return o end
   ic_world('stock'); local x = safe(life, copy(s), copies(ch))
   ic_world('patched', LOFF); local y = safe(life, copy(s), copies(ch))
   ic_world('patched'); local z = safe(life, copy(s), copies(ch))
   expect(x == y, 'lonely C: random ' .. i .. ': off = stock\n ' .. x .. '\n ' .. y)
   if not zero_ok then expect(x == z, 'lonely B: random ' .. i .. ': never at zero: on = stock\n ' .. x .. '\n ' .. z)
   elseif x ~= z then diff_with_zero = diff_with_zero + 1 end
   expect(not z:find('ERROR', 1, true), 'lonely B: random ' .. i .. ': never raises')
end
expect(diff_with_zero > 20, 'lonely B: random: lives at zero do change (' .. diff_with_zero .. ')')
ic_world('patched', { ['mods.stonehearth.stonehearth_expanded_lonely_retry'] = '0' })
W.game_loop()
expect(W.has('baked: lonely_retry: off (mods.stonehearth.stonehearth_expanded_lonely_retry = 0: stock\'s code runs'), 'lonely C: off slot line')

-- E: lonely_retry
ic_world('patched')
local baked_fn = W.IC._on_social_attr_changed
W.IC._on_social_attr_changed = L.twin_fn('v971_lonelyretry.lua', baked_fn)
W.game_loop()
expect(W.IC._on_social_attr_changed == baked_fn and W.has('baked: lonely_retry: on (_on_social_attr_changed, stonehearth/' .. IC_FILE .. ':33-80: took it back from'),
       'lonely E: the twin is replaced: ' .. W.dump())
ic_world('patched')
local oth = L.other_fn('mods/some_mod/talk.lua', W.IC._on_social_attr_changed)
W.IC._on_social_attr_changed = oth
W.game_loop()
expect(W.IC._on_social_attr_changed == oth and W.has('baked: lonely_retry: NOT in its slot: _on_social_attr_changed is held by mods/some_mod/talk.lua'), 'lonely E: another mod left')

-- D: the bugfix's social_value_missing over the baked function ------------------------------------------------------------
local NO_RES = function() return { kind = 'social', res = 'no_value', threshold = 40, conversation = false, target = FRIEND }, { {} } end
local GUARD = 'listen stonehearth:expendable_resource_changed:social_satisfaction|progress dead: no social_satisfaction resource.|'
              .. 'progress dead: no social_satisfaction resource.|listener_destroy'
do
   ic_world('patched')
   local baked = W.IC._on_social_attr_changed
   L.bugfix(W)
   W.required_loaded()
   W.game_loop()
   expect(W.has('social_value_missing: applied') and W.IC._on_social_attr_changed ~= baked, 'social D: applied over the baked function: ' .. W.dump())
   expect(life(NO_RES()) == GUARD, 'social D: a creature without the resource: guarded')
   local alone = life(ALONE())
   expect(alone == a_patched, 'social D: alone at zero: the baked retry runs through ours, once: ' .. alone)
   expect(W.has('baked: lonely_retry: NOT in its slot: _on_social_attr_changed is held by stonehearth/stonehearth_expanded/bugfix_server.lua'),
          'social D: the baked slot line names the bugfix wrapper (expected): ' .. W.dump())
end
-- with the other mod: its retry wrapper over the baked function, its guard wrapper over that
do
   ic_world('patched')
   local baked = W.IC._on_social_attr_changed
   L.bugfix(W, true)
   W.required_loaded()
   local deferred = false
   for _, l in ipairs(W.log) do if l:find('social_value_missing: ', 1, true) and l:find('decided at the first game loop', 1, true) then deferred = true end end
   expect(deferred, 'social D: with the other mod: decided at the first game loop')
   local c971, c1123 = { n = 0 }, { n = 0 }
   W.IC._on_social_attr_changed = L.twin_fn('v971_lonelyretry.lua', baked, c971)
   W.IC._on_social_attr_changed = L.twin_fn('v1120_dashguards.lua', W.IC._on_social_attr_changed, c1123)
   W.game_loop()
   expect(W.has('baked: lonely_retry: NOT in its slot'), 'social D: the baked slot check leaves the guard wrapper (not its twin)')
   expect(W.has('held _on_social_attr_changed over the baked lonely_retry; ours wraps the baked function in its place')
          and W.has('social_value_missing: applied at the first game loop'), 'social D: ours goes over the baked function in their place: ' .. W.dump())
   expect(life(NO_RES()) == GUARD and life(ALONE()) == a_patched and c971.n == 0 and c1123.n == 0,
          'social D: guarded, one retry (the baked one), the other wrappers not called (' .. c971.n .. '/' .. c1123.n .. ')')
end
do
   ic_world('patched')
   local baked = W.IC._on_social_attr_changed
   L.bugfix(W, true)
   W.required_loaded()
   local c971 = { n = 0 }
   W.IC._on_social_attr_changed = L.twin_fn('v971_lonelyretry.lua', baked, c971)
   W.game_loop()
   expect(W.has('baked: lonely_retry: on (_on_social_attr_changed, stonehearth/' .. IC_FILE .. ':33-80: took it back from')
          and W.has('social_value_missing: applied at the first game loop'), 'social D: only the retry wrapper: taken back, ours over the baked one: ' .. W.dump())
   expect(life(NO_RES()) == GUARD and life(ALONE()) == a_patched and c971.n == 0, 'social D: guarded, one retry, the wrapper not called')
end

-- talk_range_first ------------------------------------------------------------------------------------------------------
local P3 = {}
P3.__index = P3
P3.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, P3) end
function P3:length_squared() return self.x * self.x + self.y * self.y + self.z * self.z end
local function pt(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end
local function cs_world(which, helper)
   W = L.world()
   W.helper = helper
   W.n = { topo = 0, los = 0 }
   W.globals._radiant = { math = { get_default_rng = function() return {} end },
                          sim = { topology = { are_connected = function(a, b) W.n.topo = W.n.topo + 1; return W.connected end } } }
   W.globals._physics = { has_line_of_sight = function(_, a, b) W.n.los = W.n.los + 1; return W.los end }
   W.st.constants.conversation = { MAX_FRIEND_DISTANCE = 8 }
   W.radiant.entities.get_world_grid_location = function(e) return e.loc end
   W.CS = L.load(W, which, CS_FILE)
   return W
end
local function range_case(which, ea, ta, connected, los, helper)
   cs_world(which, helper)
   W.connected, W.los = connected, los
   local svc = L.new(W.CS, {})
   local ok, res = pcall(svc._is_in_range, svc, { loc = ea }, { loc = ta })
   return ok and tostring(res) or 'ERROR', W.n.topo + W.n.los
end
local rr = L.lcg(77)
local same, saved_calls, nil_cases = 0, 0, 0
for i = 1, 2000 do
   local function loc() if rr(15) == 1 then return nil end return pt(rr(30), rr(3), rr(30)) end
   local ea, ta = loc(), loc()
   local c, l = rr(4) > 1, rr(4) > 1
   local rs, ns = range_case('stock', ea, ta, c, l)
   local rp, np = range_case('patched', ea, ta, c, l)
   if rs == 'ERROR' then
      nil_cases = nil_cases + 1
      expect(rp == 'false', 'range B: ' .. i .. ': a talker or target out of the world: false (stock raised)')
   else
      expect(rs == rp, 'range B: ' .. i .. ': the same answer (' .. rs .. ' / ' .. rp .. ')')
      same = same + 1
   end
   expect(np <= ns, 'range B: ' .. i .. ': never more engine calls')
   saved_calls = saved_calls + ns - np
end
expect(same > 1000 and nil_cases > 20 and saved_calls > 1000, string.format('range B: covered (%d same, %d out of the world, %d engine calls saved)', same, nil_cases, saved_calls))
for _, h in ipairs({ 'raise', 'nil' }) do
   local rs = range_case('stock', pt(0, 0, 0), pt(20, 0, 0), true, true)
   local rp, np = range_case('patched', pt(0, 0, 0), pt(20, 0, 0), true, true, h)
   expect(rp == rs and rp == 'false' and np == 0, 'range B: helper ' .. h .. ': the range check still first (it needs no helper)')
end
cs_world('patched')
W.game_loop()
expect(W.has('baked: talk_range_first: on (no switch; _is_in_range, stonehearth/' .. CS_FILE .. ':121-143: in its slot)'), 'range B: slot line: ' .. W.dump())
expect(W.reads['mods.stonehearth.stonehearth_expanded_talk_range_first'] == nil, 'range C: no switch read')
cs_world('patched')
local ours_range = W.CS._is_in_range
W.CS._is_in_range = L.twin_fn('quick_wins.lua')
W.game_loop()
expect(W.CS._is_in_range == ours_range and W.has('baked: talk_range_first: on (no switch; _is_in_range, stonehearth/' .. CS_FILE .. ':121-143: took it back from'),
       'range E: the twin is replaced: ' .. W.dump())

-- conversation_conclusion_fallback ------------------------------------------------------------------------------------------
local CONST = { conversation = { stages = { GREETING = 'greeting', SUBJECT = 'subject', BRIDGE = 'bridge', REACTION = 'reaction',
                                            CONCLUSION = 'conclusion', GENERIC = 'generic' },
                                 greeting_category = { RESPONDER = 'responder', INITIATOR = 'initiator' },
                                 THOUGHT_BUBBLE_EFFECTS = { neutral = 'tb_neutral', positive = 'tb_pos', negative = 'tb_neg', like = 'tb_like' },
                                 FOREGROUNDS = { question = 'fg_q', exclamation = 'fg_e' } },
                sentiment = { NEUTRAL = 'neutral', POSITIVE_LIKE = 'like', POSITIVE_LOVE = 'love', NEGATIVE_DISLIKE = 'dislike' } }
local function lib_world(which, helper)
   W = L.world()
   W.helper = helper
   W.globals._radiant = { math = { get_default_rng = function() return {} end } }
   W.radiant.effects = { get_conversation_effects = function(e) return e.effects end }
   W.radiant.assert = function(c, fmt, ...) if not c then error(string.format(fmt, ...), 2) end end
   W.radiant.get_random_map_key = function(t) local ks = {} for k in pairs(t) do ks[#ks + 1] = k end table.sort(ks) return ks[1] end
   W.LIB = L.load(W, which, LIB_FILE, { constants = CONST })
   return W
end
local function dump(v)
   if type(v) ~= 'table' then return tostring(v) end
   local ks = {}
   for k in pairs(v) do ks[#ks + 1] = k end
   table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
   local o = {}
   for _, k in ipairs(ks) do o[#o + 1] = tostring(k) .. '=' .. dump(v[k]) end
   return '{' .. table.concat(o, ',') .. '}'
end
local FULL = { greeting = { responder = { 'g_r' }, initiator = { 'g_i' } }, subject = { 's1' }, bridge = { question = { 'b_q' }, exclamation = { 'b_e' } },
               reaction = { positive = { smile = { 'r_ps' } } }, generic = { neutral = { 'gen_n' } },
               conclusion = { agree = { positive = { 'c_ap' }, negative = { 'c_an' } }, disagree = { 'c_d' } } }
local CASES = {
   { 'greeting', { is_initiator = true } }, { 'greeting', {} }, { 'subject', { sentiment_string = 'positive', subject_matter = 'm' } }, { 'subject', {} },
   { 'bridge', {} }, { 'reaction', { subject_data = { sentiment_string = 'positive', emote = 'smile' }, subject_matter = 'm' } },
   { 'generic', { sentiment_string = 'neutral' } }, { 'generic', { hide_thought_bubble = true } },
   { 'conclusion', { conversation_result = { result = 'agree', sentiment = 'positive' } } },
   { 'conclusion', { conversation_result = { result = 'agree', sentiment = 'negative' } } },
}
local function talk(which, effects, stage, args, helper)
   lib_world(which, helper)
   local e = setmetatable({ effects = effects, get_component = function() return nil end }, { __tostring = function() return 'talker' end })
   local ok, res = pcall(W.LIB.get_talk_effects_for_stage, e, stage, args)
   return ok and dump(res) or 'ERROR'
end
for _, c in ipairs(CASES) do
   local s, p = talk('stock', FULL, c[1], c[2]), talk('patched', FULL, c[1], c[2])
   expect(s == p and s ~= 'ERROR', 'conclusion B: stage ' .. c[1] .. ' with every animation: as stock (' .. s .. ' / ' .. p .. ')')
end
local GAPS = {
   { 'no conclusion table', { greeting = FULL.greeting }, { result = 'agree', sentiment = 'positive' } },
   { 'no animations for the result', FULL, { result = 'neutral', sentiment = 'positive' } },
   { 'no animations for the result, no sentiment', FULL, { result = 'neutral' } },
   { 'no animations for the sentiment', FULL, { result = 'agree', sentiment = 'neutral' } },
}
for _, g in ipairs(GAPS) do
   local s = talk('stock', g[2], 'conclusion', { conversation_result = g[3] })
   local p = talk('patched', g[2], 'conclusion', { conversation_result = g[3] })
   -- stock raised here, or gave nil animations, which the manager's pick asserts on (conversation_manager.lua:320)
   expect(s == 'ERROR' or s == '{}', 'conclusion B: ' .. g[1] .. ': stock raises or has no animations (' .. s .. ')')
   expect(p == '{animations={1=}}', 'conclusion B: ' .. g[1] .. ': the empty animation, which the manager skips (' .. p .. ')')
end
for _, h in ipairs({ 'raise', 'nil' }) do
   expect(talk('patched', FULL, 'conclusion', { conversation_result = { result = 'neutral' } }, h) == '{animations={1=}}',
          'conclusion B: helper ' .. h .. ': the guard needs no helper')
end
lib_world('patched')
talk('patched', FULL, 'conclusion', { conversation_result = { result = 'neutral' } })
W.game_loop()
expect(W.has('baked: conversation_conclusion_fallback: on (no switch; get_talk_effects_for_stage, stonehearth/' .. LIB_FILE .. ':10-82: in its slot)')
       and W.has('baked: conversation_conclusion_fallback: a talker without a conclusion animation for the result skipped it (the first time)'), 'conclusion B: slot + ran lines: ' .. W.dump())
expect(W.reads['mods.stonehearth.stonehearth_expanded_conversation_conclusion_fallback'] == nil, 'conclusion C: no switch read')
lib_world('patched')
local oth_lib = L.other_fn('mods/some_mod/talk_lib.lua')
W.LIB.get_talk_effects_for_stage = oth_lib
W.game_loop()
expect(W.LIB.get_talk_effects_for_stage == oth_lib and W.has('baked: conversation_conclusion_fallback: NOT in its slot: get_talk_effects_for_stage is held by mods/some_mod/talk_lib.lua'),
       'conclusion E: another mod left (no twin file)')

if A.ace then
   local manifest = L.read(A.ace .. '/manifest.json')
   expect(not manifest:find('conversation_initiate_action', 1, true) and not manifest:find('stonehearth/services/server/conversation/conversation_service', 1, true)
          and not manifest:find('stonehearth/lib/conversation/conversation_lib', 1, true), 'ACE: none of the three files is overridden')
   -- ACE's own talk scripts call the patched library function (spooky talkers: get_talk_effects_for_stage)
   local spooky = L.read(A.ace .. '/data/conversation/spooky_to_humanoid/spooky_to_humanoid_script.lua')
   expect(spooky:find('conversation_lib.get_talk_effects_for_stage', 1, true) ~= nil, 'ACE: its spooky talk script uses the library function')
end
L.finish()

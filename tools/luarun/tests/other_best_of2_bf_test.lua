-- Offline test for best-of step (b), the bugfix server (our notes): with the other mod, ours runs
-- in either load order where the other mod's function in a slot we read or wrap belongs to ANOTHER bug (heal_score_gone over the twin's
-- scorer, gift_letter_expiry next to the twin's start, ai_destroyed_task_group next to the twin's destroy, stale_target_drop
-- over the twin, territory_batch next to the twin's add_entity, raid_count_after_load over the twin or PATCH 209's wrapper (at the first game loop in ACE games), chase_repath over the twin in
-- games without ACE, trade_release_once next to the twin's accept), and where the other mod's twin skips (fixture_ghost_cancel / the twin:
-- no other mod stand-down). jungle_day_restore / the twin stands down with the other mod and ACE (best-of-3); ingredient_pack_match runs
-- in place of the twin in either load order (D.0, 2026-12-12).
-- The mod file is loaded on a permissive world (any class a fix asks for is a table whose functions come from a chunk
-- named like the game's file). The slot functions under test are stand-ins of our own: one-line functions at the exact
-- line spans of the stock / ACE functions (a chunk named like that file, padded with empty lines), or defined in a chunk
-- named like the other mod's patch file (not the other mod's code: only the path is read).
-- Per row:
--  ours first  the stock / ACE function in the slot: applied, no other mod text
--  the other mod first   the other mod's file of the other bug in its slot: applied, with the "the other mod's ..." text; the other mod's function is left in its
--              slot (or still runs under ours where ours wraps that slot)
--  refused     another file of the other mod in the slot, the other mod's file in a slot it does not use, or a sibling not at its span: NOT applied
--  switch 0    off, in both orders, and the slots are left as they were
-- Usage: luarun.exe <lua dll> other_best_of2_bf_test.lua <stonehearth_expanded_bugfix_server.lua> [mutation | show]
--   show      also prints each case's result and log lines
--   mutation  hs_holds | hs_any | gl_holds | gl_sibling | ai_holds | ai_sibling | st_holds | tb_holds | tb_any | rc_holds |
--             rc_ace | cr_holds | tr_holds | jd_keep | jd_row | ip_row | fg_other | de_holds | cm_take | cm_sibling | sl_v1407 | sl_v180 | so_v1407 (each breaks one
--             part): must FAIL
-- Step (d) (another mod loaded first, ours takes the slot exactly): death_effect_unplaced goes over the twin (its twin, a wrapper of
-- stock's run whose own branch then never runs); combat_music_threat takes _update_threat_level from the twin (the twin inside;
-- ours is a full copy), and faction_destroyed_listeners then finds ours there.
local BF_PATH, MUTATION = arg[1], arg[2]
local SHOW = MUTATION == 'show'
if SHOW then MUTATION = nil end
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SRC = read(BF_PATH)
local MUTATIONS = {
   hs_holds = { "local over_v688 = PAIRS.holds(FHT._calculate_target_cost_benefit, 'v688_healerpos.lua')", 'local over_v688 = false' },
   hs_any = { 'or not (over_v688 or healer_score_kind(FHT)) then', 'or false then' },
   gl_holds = { "local start_v1225 = PAIRS.holds(DDE.start, 'v1225_c.lua')", 'local start_v1225 = false' },
   gl_sibling = { 'if not same_span(DDE.activate, DONATION_FILE, 21, 23) or not same_span(DDE.initialize, DONATION_FILE, 12, 19)',
                  'if not same_span(DDE.initialize, DONATION_FILE, 12, 19)' },
   ai_holds = { "local destroy_v128 = PAIRS.holds(AIC.destroy, 'v128_slots.lua')", 'local destroy_v128 = false' },
   ai_sibling = { '\n            and same_span(AIC.add_personal_task_group, AI_FILE, 255, 264)', '' },
   st_holds = { "local sensor_v1447 = PAIRS.holds(FTO._on_sensor_contents_changed, 'v1447_empty_aggro.lua')", 'local sensor_v1447 = false' },
   tb_holds = { "local add_v205 = PAIRS.holds(T.add_entity, 'v205_territory.lua')", 'local add_v205 = false' },
   tb_any = { "and not (s[1] == 'add_entity' and add_v205) then", 'and not add_v205 then' },
   rc_holds = { "local over_v665 = PAIRS.holds(prev, 'v665_npcgear.lua') and same_span(GML.create_quest_storage, ACE_GM_LIB_FILE, 52, 105)",
                'local over_v665 = false' },
   rc_ace = { " and same_span(GML.create_quest_storage, ACE_GM_LIB_FILE, 52, 105)\n", '\n' },
   cr_holds = { "local try_v1495 = PAIRS.holds(CE._try_recalculate_path, 'v1495_chasequiet.lua')", 'local try_v1495 = false' },
   tr_holds = { "local accept_v1498 = PAIRS.holds(TR.accept, 'v1498_trade_requests.lua')", 'local accept_v1498 = false' },
   jd_keep = { "   local other_early = PAIRS.early('jungle_day_restore')", '   local other_early = nil' },
   jd_row = { "      jungle_day_restore = R('ace', 'the twin',", "      jungle_day_restore = R('keep', 'the twin'," },
   ip_take = { "local took_v1342 = PAIRS.holds(CI._check_off_crafter_pack_ingredients, 'v1335_craft.lua')", 'local took_v1342 = false' },
   ip_any = { "if not took_v1342 and not same_span(CI._check_off_crafter_pack_ingredients", "if false and not same_span(CI._check_off_crafter_pack_ingredients" },
   fg_other = { "   if config('fixture_ghost_cancel', true) ~= true then",
              "   if rawget(_G, PAIRS.OTHER_MOD) ~= nil then return 'another mod is installed' end\n   if config('fixture_ghost_cancel', true) ~= true then" },
   de_holds = { "local over_v689 = PAIRS.holds(RDE.run, 'v689_nearbyunits.lua')", 'local over_v689 = false' },
   cm_take = { '      took_v926 = true\n', '      return twin_why\n' },
   cm_sibling = { "or not same_span(PF._create_combat_listener, PF_FILE, 1328, 1336) then", 'then' },
   sl_v1407 = { "local with_v1407 = PAIRS.holds(CIS._choose_destination, 'v1407_shuffle.lua')", 'local with_v1407 = false' },
   sl_v180 = { "local over_v180 = PAIRS.holds(CIS._calculate_destination, 'v180_ledgeshuffle.lua')", 'local over_v180 = false' },
   so_v1407 = { "local over_v1407 = PAIRS.holds(CIS._choose_destination, 'v1407_shuffle.lua')", 'local over_v1407 = false' },
   wf_take = { "local took = PAIRS.file('worldgen_flora_leftovers', LS.place_flora)", 'local took = nil' },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local s, e = SRC:find(m[1], 1, true)
   assert(s and not SRC:find(m[1], e + 1, true), 'mutation did not apply (or not unique): ' .. m[1])
   SRC = SRC:sub(1, s - 1) .. m[2] .. SRC:sub(e + 1)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- as in the game

local fails, checks = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function noop() end

-- a function defined in a chunk with a given name (line 1)
local function fn_in(chunk) return assert(loadstring('return function(...) return nil end', '@' .. chunk))() end
-- a stand-in in the other mod's patch file (only its path is read); it calls hook when given
local function twin_fn(file, hook)
   return assert(loadstring('local h = ...; return function(...) if h then return h(...) end end', '@aoc/patches/' .. file))(hook)
end
-- functions at exact line spans of a chunk named like a game / ACE file: list = { { name, first, last }, ... }; each calls
-- H[name] (set by the test) when there is one. Returns F (name -> function), H.
local function span_fns(chunk, list)
   local L, maxl = {}, 0
   for _, s in ipairs(list) do if s[3] > maxl then maxl = s[3] end end
   for i = 1, maxl do L[i] = '' end
   for _, s in ipairs(list) do
      local head = string.format(' F[%q] = function(...) local h = H[%q] if h then return h(...) end', s[1], s[1])
      if s[2] == s[3] then
         L[s[2]] = L[s[2]] .. head .. ' end'
      else
         L[s[2]] = L[s[2]] .. head
         L[s[3]] = L[s[3]] .. ' end'
      end
   end
   L[1] = 'local F, H = ...;' .. L[1]
   L[maxl] = L[maxl] .. ' return F'
   local H = {}
   local F = assert(loadstring(table.concat(L, '\n'), '@' .. chunk))({}, H)
   for _, s in ipairs(list) do
      local info = debug.getinfo(F[s[1]], 'S')
      assert(info.linedefined == s[2] and info.lastlinedefined == s[3], 'span helper: ' .. chunk .. ' ' .. s[1])
   end
   return F, H
end

local function auto()   -- any field is another such table, and calling it gives one too
   return setmetatable({}, { __index = function(t, k) local v = auto(); rawset(t, k, v); return v end, __call = function() return auto() end })
end
local W
local function key_of(p) return (tostring(p):gsub('%.lua$', ''):gsub('/', '.')) end
local function module(p)                -- a game class: its own fields, else a function from the game's file
   local k = key_of(p)
   local m = W.mods[k]
   if m == nil then
      local game = fn_in(k:gsub('%.', '/') .. '.lua')
      m = setmetatable({}, { __index = function(_, f)
         if f == '_base_action' or f == '__user_destroy' or f == '_activity_sequence' then return nil end
         return game
      end })
      W.mods[k] = m
   end
   return m
end
local function world(opts)
   opts = opts or {}
   W = { log = {}, mods = {}, cfg = opts.cfg or {}, loop = {}, listeners = {},
         modlist = opts.ace and { 'stonehearth', 'radiant', 'stonehearth_ace', 'aoc' } or { 'stonehearth', 'radiant', 'aoc' } }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = {}
   _G.stonehearth_ace = opts.ace and {} or nil
   _G.class = function() local c = {}; c.__index = c; return c end
   local LOGGER = setmetatable({}, { __index = function() return function(self) return self end end })
   local R = auto()
   R.log = { write_ = function(_, _, m) W.log[#W.log + 1] = tostring(m) end, create_logger = function() return LOGGER end }
   R.util = { get_global_config = function(k, d) local v = W.cfg[k]; if v == nil then return d end return v end,
              get_config = function(k, d) local v = W.cfg['mods.stonehearth.' .. k]; if v == nil then return d end return v end,
              is_number = function(v) return type(v) == 'number' end }
   R.events = { listen = function(obj, ev, a, b) W.listeners[ev] = function() if b then b(a) else a() end end; return { destroy = noop } end,
                trigger = noop, trigger_async = noop }
   R.events.listen_once = R.events.listen
   R.on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn; return { destroy = noop } end
   R.mods = { require = module, load_script = module }
   R.resources = { get_mod_list = function() return W.modlist end, load_manifest = function() return {} end, load_json = function() return nil end }
   R.class = _G.class
   R.mixin = function(a) return a end
   R.is_server = true
   R.get_realtime = function() return 0 end
   _G.radiant = R
   _G._radiant = auto()
   _G.stonehearth = auto()
end
local function slot(mod, name, fn) rawset(module(mod), name, fn) end
local function counter() local n = { calls = 0, args = {} }; n.fn = function(...) n.calls = n.calls + 1; n.args = { ... }; return n.ret end; return n end

-- one case: a fresh world (the other mod installed; ACE when o.ace), slots placed by setup(c) BEFORE the mod file loads (it is baked
-- into stonehearth's server script: some fixes apply at its load); then the fix (its result for the load-time ones)
local function case(fix, label, o)
   world({ cfg = o.cfg, ace = o.ace })
   local c = { label = label }
   if o.setup then o.setup(c) end
   local before = #W.log
   assert(loadstring(SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   local bf = assert(rawget(_G, 'stonehearth_expanded_bugfix'), 'stonehearth_expanded_bugfix not made')
   if not o.at_load then before = #W.log end
   local fn = bf._fixes[fix]
   assert(type(fn) == 'function', 'no fix ' .. fix)
   c.ok, c.res = pcall(fn)
   c.lines = {}
   for i = before + 1, #W.log do if W.log[i]:find(': ' .. fix .. ':', 1, true) then c.lines[#c.lines + 1] = W.log[i] end end
   c.line = function(text) for _, l in ipairs(c.lines) do if l:find(text, 1, true) then return l end end return nil end
   c.applied = c.ok and c.res == nil
   c.twin_text = false
   for _, l in ipairs(c.lines) do if l:find('other mod', 1, true) then c.twin_text = true end end
   c.refused = function(text) return c.ok and type(c.res) == 'string' and (text == nil or c.res:find(text, 1, true) ~= nil) end
   c.off = c.ok and type(c.res) == 'string' and c.res:find('off (', 1, true) == 1
   c.desc = tostring(c.ok) .. ' / ' .. tostring(c.res) .. ' / ' .. table.concat(c.lines, ' | ')
   if SHOW then
      print('-- ' .. fix .. ', ' .. label .. ': ' .. (c.res == nil and 'applied' or ('NOT applied (' .. tostring(c.res) .. ')')))
      for _, l in ipairs(c.lines) do print('     ' .. l) end
   end
   return c
end
local function sw(name, v) return { ['mods.stonehearth_expanded_bugfix.' .. name] = v } end

-- heal_score_gone: the other mod's fix is a branch of its scorer (v688_healerpos.lua), in _calculate_target_cost_benefit -----
do
   local MOD, FILE = 'stonehearth.ai.observers.find_healable_target_observer', 'stonehearth/ai/observers/find_healable_target_observer.lua'
   local ACE_FILE = 'stonehearth_ace/monkey_patches/ace_find_healable_target_observer.lua'
   local function hs(label, o)
      o = o or {}
      return case('heal_score_gone', label, { cfg = o.cfg, ace = o.ace, setup = function(c)
         local F = span_fns(FILE, { { '_update_target_score', 357, 375 }, { '_calculate_target_cost_benefit', 558, 613 } })
         local A = span_fns(ACE_FILE, { { '_calculate_target_cost_benefit', 138, 194 } })
         c.hook = counter()
         c.hook.ret = 5
         c.uts = o.uts_moved and fn_in(FILE) or F._update_target_score
         c.score = o.score_file and twin_fn(o.score_file, c.hook.fn) or (o.ace and A._calculate_target_cost_benefit) or F._calculate_target_cost_benefit
         slot(MOD, '_update_target_score', c.uts)
         slot(MOD, '_calculate_target_cost_benefit', c.score)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   for _, ace in ipairs({ false, true }) do
      local g = ace and ' (ACE)' or ' (no ACE)'
      local c = hs('ours first' .. g, { ace = ace })
      expect(c.applied and not c.twin_text and c.slot('_update_target_score') ~= c.uts, 'heal_score_gone ours first' .. g .. ': applied, no other mod text (' .. c.desc .. ')')
      c = hs('the other mod first (the twin)' .. g, { ace = ace, score_file = 'v688_healerpos.lua' })
      local s = c.slot('_update_target_score')
      local obj = setmetatable({ _entity = {}, _target_table = { get_value = function() return nil end }, _scored_targets = {}, _highest_score = 0 },
                               { __index = module(MOD) })
      local okc = c.applied and s ~= c.uts and pcall(s, obj, 7, {})
      expect(okc and c.line('ours goes over the other mod\'s scorer, v688_healerpos.lua') and c.slot('_calculate_target_cost_benefit') == c.score
            and c.hook.calls == 1 and c.hook.args[4] == 0 and obj._scored_targets[7].score == 5,
            'heal_score_gone the other mod first' .. g .. ': applied over the twin, which gets 0 (never nil) under ours (' .. c.desc .. ', ' .. c.hook.calls .. ' calls)')
   end
   local c = hs('another file of the other mod in the scorer', { score_file = 'v9999_other.lua' })
   expect(c.refused('FindHealableTargetObserver is not the stock one') and c.slot('_update_target_score') == c.uts, 'heal_score_gone: another file of the other mod: refused (' .. c.desc .. ')')
   c = hs('the twin, _update_target_score not stock', { score_file = 'v688_healerpos.lua', uts_moved = true })
   expect(c.refused('FindHealableTargetObserver is not the stock one'), 'heal_score_gone: the twin but _update_target_score moved: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v688_healerpos.lua' }) do
      c = hs('switch 0, ' .. (f and 'the other mod first' or 'ours first'), { score_file = f or nil, cfg = sw('heal_score_gone', 0) })
      expect(c.off and c.slot('_update_target_score') == c.uts and c.slot('_calculate_target_cost_benefit') == c.score, 'heal_score_gone switch 0 (' .. c.label .. '): off, slots unchanged (' .. c.desc .. ')')
   end
end

-- gift_letter_expiry (games without ACE): the other mod's fix donation copy (v1225_c.lua) in DonationDialogEncounter:start ------
do
   local BMOD, BFILE = 'stonehearth.services.server.bulletin_board.bulletin', 'stonehearth/services/server/bulletin_board/bulletin.lua'
   local DMOD = 'stonehearth.services.server.game_master.controllers.encounters.donation_dialog_encounter'
   local DFILE = 'stonehearth/services/server/game_master/controllers/encounters/donation_dialog_encounter.lua'
   local function gl(label, o)
      o = o or {}
      return case('gift_letter_expiry', label, { cfg = o.cfg, setup = function(c)
         c.B, c.BH = span_fns(BFILE, { { '_on_remove_bulletin_timer', 150, 155 } })
         c.D, c.DH = span_fns(DFILE, { { 'initialize', 12, 19 }, { 'activate', 21, 23 }, { 'start', 26, 103 }, { '_destroy_bulletin', 154, 163 } })
         c.timer = c.B._on_remove_bulletin_timer
         c.start = o.start_file and twin_fn(o.start_file) or c.D.start
         slot(BMOD, '_on_remove_bulletin_timer', c.timer)
         slot(DMOD, 'initialize', c.D.initialize)
         slot(DMOD, 'activate', o.activate_moved and fn_in(DFILE) or c.D.activate)
         slot(DMOD, 'start', c.start)
         slot(DMOD, '_destroy_bulletin', c.D._destroy_bulletin)
         c.slot = function(m, n) return rawget(module(m), n) end
      end })
   end
   local c = gl('ours first')
   expect(c.applied and not c.twin_text and c.slot(BMOD, '_on_remove_bulletin_timer') ~= c.timer, 'gift_letter_expiry ours first: applied, no other mod text (' .. c.desc .. ')')
   c = gl('the other mod first (the twin)', { start_file = 'v1225_c.lua' })
   local t = c.slot(BMOD, '_on_remove_bulletin_timer')
   local timer_calls, moved_on = counter(), counter()
   c.BH._on_remove_bulletin_timer, c.DH._destroy_bulletin = timer_calls.fn, moved_on.fn
   local bulletin = {}
   local inst = setmetatable({ _sv = { bulletin = bulletin } }, { __index = module(DMOD) })
   bulletin._sv = { callback_instance = inst }
   local okc = c.applied and t ~= c.timer and pcall(t, bulletin)
   for _, fn in ipairs(W.loop) do fn() end
   expect(okc and c.line('DonationDialogEncounter:start is the other mod\'s copy, v1225_c.lua') and c.slot(DMOD, 'start') == c.start
         and timer_calls.calls == 1 and moved_on.calls == 1,
         'gift_letter_expiry the other mod first: applied with the twin left in start; an expired letter still moves its encounter on (' .. c.desc .. ')')
   c = gl('the twin, activate not stock', { start_file = 'v1225_c.lua', activate_moved = true })
   expect(c.refused('the other mod\'s fix holds start') and c.slot(BMOD, '_on_remove_bulletin_timer') == c.timer, 'gift_letter_expiry: the twin but activate moved: refused (' .. c.desc .. ')')
   c = gl('another file of the other mod in start', { start_file = 'v9999_other.lua' })
   expect(c.refused('DonationDialogEncounter is not the stock one') and not c.res:find('the twin', 1, true), 'gift_letter_expiry: another file of the other mod: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1225_c.lua' }) do
      c = gl('switch 0, ' .. (f and 'the other mod first' or 'ours first'), { start_file = f or nil, cfg = sw('gift_letter_expiry', 0) })
      expect(c.off and c.slot(BMOD, '_on_remove_bulletin_timer') == c.timer and c.slot(DMOD, 'start') == c.start, 'gift_letter_expiry switch 0 (' .. c.label .. '): off, slots unchanged (' .. c.desc .. ')')
   end
end

-- ai_destroyed_task_group (games without ACE): the other mod's fix (v128_slots.lua) pass-through in AIComponent:destroy -----------
do
   local MOD, FILE = 'stonehearth.components.ai.ai_component', 'stonehearth/components/ai/ai_component.lua'
   local function ai(label, o)
      o = o or {}
      return case('ai_destroyed_task_group', label, { cfg = o.cfg, setup = function(c)
         c.F, c.H = span_fns(FILE, { { 'destroy', 158, 218 }, { 'add_action', 244, 253 }, { 'add', 255, 264 }, { 'remove', 266, 276 } })
         c.destroy = o.destroy_file and twin_fn(o.destroy_file) or c.F.destroy
         c.remove = c.F.remove
         slot(MOD, 'destroy', c.destroy)
         slot(MOD, 'add_action', o.add_action_moved and fn_in(FILE) or c.F.add_action)
         slot(MOD, 'add_personal_task_group', o.add_moved and fn_in(FILE) or c.F.add)
         slot(MOD, 'remove_personal_task_group', c.remove)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = ai('ours first')
   expect(c.applied and not c.twin_text and c.slot('remove_personal_task_group') ~= c.remove and c.slot('destroy') == c.destroy,
         'ai_destroyed_task_group ours first: applied, no other mod text (' .. c.desc .. ')')
   c = ai('the other mod first (the twin)', { destroy_file = 'v128_slots.lua' })
   local r = c.slot('remove_personal_task_group')
   local stock_remove = counter()
   c.H.remove = stock_remove.fn
   local ok1 = c.applied and pcall(r, { _ref_counts = nil }, 'uri')
   local ok2 = ok1 and pcall(r, { _ref_counts = {} }, 'uri')
   expect(ok2 and stock_remove.calls == 1 and c.slot('destroy') == c.destroy
         and c.line('AIComponent:destroy is the other mod\'s pass-through, v128_slots.lua, another bug, left in place'),
         'ai_destroyed_task_group the other mod first: applied, the twin left in destroy; a destroyed component returns, a live one runs stock (' .. c.desc .. ')')
   c = ai('the twin, add_personal_task_group not stock', { destroy_file = 'v128_slots.lua', add_moved = true })
   expect(c.refused('AIComponent is not the stock one') and c.slot('remove_personal_task_group') == c.remove, 'ai_destroyed_task_group: the twin but a sibling moved: refused (' .. c.desc .. ')')
   c = ai('the twin, add_action not stock', { destroy_file = 'v128_slots.lua', add_action_moved = true })
   expect(c.refused('AIComponent is not the stock one'), 'ai_destroyed_task_group: the twin but add_action moved: refused (' .. c.desc .. ')')
   c = ai('another file of the other mod in destroy', { destroy_file = 'v9999_other.lua' })
   expect(c.refused('AIComponent is not the stock one') and c.slot('remove_personal_task_group') == c.remove, 'ai_destroyed_task_group: another file of the other mod: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v128_slots.lua' }) do
      c = ai('switch 0, ' .. (f and 'the other mod first' or 'ours first'), { destroy_file = f or nil, cfg = sw('ai_destroyed_task_group', 0) })
      expect(c.off and c.slot('remove_personal_task_group') == c.remove and c.slot('destroy') == c.destroy, 'ai_destroyed_task_group switch 0 (' .. c.label .. '): off, slots unchanged (' .. c.desc .. ')')
   end
end

-- stale_target_drop (stock observer): the other mod's fix (v1447_empty_aggro.lua) pass-through in _on_sensor_contents_changed ----
do
   local MOD, FILE = 'stonehearth:observers:find_target', 'stonehearth/ai/observers/find_target_observer.lua'
   local function st(label, o)
      o = o or {}
      return case('stale_target_drop', label, { cfg = o.cfg, setup = function(c)
         c.F = span_fns(FILE, { { '_update_all_target_scores', 147, 163 }, { '_update_target_score', 165, 188 },
            { '_on_sensor_contents_changed', 217, 226 }, { '_check_for_target', 314, 360 }, { '_calculate_target_cost_benefit', 439, 506 } })
         c.hook = counter()
         c.sensor = o.file and twin_fn(o.file, c.hook.fn) or c.F._on_sensor_contents_changed
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         slot(MOD, '_on_sensor_contents_changed', c.sensor)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = st('ours first')
   expect(c.applied and c.line('stale_target_drop: on (grace 10 s of game simulation)') and not c.twin_text
         and c.slot('_on_sensor_contents_changed') ~= c.sensor, 'stale_target_drop ours first: applied, no other mod text (' .. c.desc .. ')')
   c = st('the other mod first (the twin)', { file = 'v1447_empty_aggro.lua' })
   local s = c.slot('_on_sensor_contents_changed')
   local okc = c.applied and s ~= c.sensor and pcall(s, {}, 7, nil)
   expect(okc and c.hook.calls == 1 and c.hook.args[2] == 7 and c.line('; over the other mod\'s pass-through, v1447_empty_aggro.lua, another bug'),
         'stale_target_drop the other mod first: applied over the twin, which still runs under ours (' .. c.desc .. ', ' .. c.hook.calls .. ' calls)')
   c = st('another file of the other mod in _on_sensor_contents_changed', { file = 'v9999_other.lua' })
   expect(c.refused('FindTargetObserver is not the stock one') and c.slot('_on_sensor_contents_changed') == c.sensor, 'stale_target_drop: another file of the other mod: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1447_empty_aggro.lua' }) do
      c = st('switch 0, ' .. (f and 'the other mod first' or 'ours first'), { file = f or nil, cfg = sw('stale_target_drop', 0) })
      expect(c.off and c.slot('_on_sensor_contents_changed') == c.sensor, 'stale_target_drop switch 0 (' .. c.label .. '): off, slot unchanged (' .. c.desc .. ')')
   end
end

-- territory_batch: the other mod's fix (v205_territory.lua) pass-through in Territory:add_entity, which ours no longer wraps ---------
do
   local MOD, FILE = 'stonehearth.lib.player.territory', 'stonehearth/lib/player/territory.lua'
   local SPANS = { { 'remove_entity', 94, 103 }, { 'get_region', 43, 45 }, { 'get_centroid', 47, 50 },
                   { 'get_convex_hull', 52, 54 }, { 'add_entity', 62, 88 }, { 'destroy', 56, 60 },
                   { '_on_entity_changed', 191, 204 }, { '_untrace_entity', 181, 189 },
                   { '_recalculate_region_and_hull', 126, 129 }, { '_recalculate_region', 131, 140 },
                   { '_recalculate_convex_hull', 142, 154 }, { '_get_footprint_hull', 250, 278 } }
   local function tb(label, o)
      o = o or {}
      return case('territory_batch', label, { cfg = o.cfg, setup = function(c)
         c.F = span_fns(FILE, SPANS)
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         c.add = o.add_file and twin_fn(o.add_file) or c.F.add_entity
         slot(MOD, 'add_entity', c.add)
         if o.remove_file then slot(MOD, 'remove_entity', twin_fn(o.remove_file)) end
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = tb('ours first')
   expect(c.applied and not c.twin_text and c.slot('add_entity') == c.add and c.slot('_get_footprint_hull') ~= c.F._get_footprint_hull
         and c.slot('remove_entity') ~= c.F.remove_entity, 'territory_batch ours first: applied, no other mod text, add_entity left stock (' .. c.desc .. ')')
   c = tb('the other mod first (the twin)', { add_file = 'v205_territory.lua' })
   expect(c.applied and c.slot('add_entity') == c.add and c.slot('_get_footprint_hull') ~= c.F._get_footprint_hull
         and c.line('Territory:add_entity is the other mod\'s pass-through, v205_territory.lua, another bug, left in place'),
         'territory_batch the other mod first: applied, the twin left in add_entity (' .. c.desc .. ')')
   c = tb('another file of the other mod in add_entity', { add_file = 'v9999_other.lua' })
   expect(c.refused('Territory is not the stock one') and c.slot('remove_entity') == c.F.remove_entity, 'territory_batch: another file of the other mod: refused (' .. c.desc .. ')')
   c = tb('the twin also in remove_entity', { add_file = 'v205_territory.lua', remove_file = 'v205_territory.lua' })
   expect(c.refused('remove_entity'), 'territory_batch: the twin\'s file in another slot: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v205_territory.lua' }) do
      c = tb('switch 0, ' .. (f and 'the other mod first' or 'ours first'), { add_file = f or nil, cfg = sw('territory_batch', 0) })
      expect(c.off and c.slot('add_entity') == c.add and c.slot('_get_footprint_hull') == c.F._get_footprint_hull and c.slot('remove_entity') == c.F.remove_entity,
            'territory_batch switch 0 (' .. c.label .. '): off, slots unchanged (' .. c.desc .. ')')
   end
end

-- raid_count_after_load (ACE games): the other mod's fix (v665_npcgear.lua) pass-through over ACE's create_citizens ---------------
do
   local MOD = 'stonehearth.lib.game_master.game_master_lib'
   local FILE, ACE_FILE = 'stonehearth/lib/game_master/game_master_lib.lua', 'stonehearth_ace/monkey_patches/ace_game_master_lib.lua'
   -- in ACE games with the other mod ours decides at the first game loop (after the other mod's install and PATCH 209's take); rc runs it
   local function rc(label, o)
      o = o or {}
      local c = case('raid_count_after_load', label, { cfg = o.cfg, ace = o.ace, setup = function(c)
         local S = span_fns(FILE, { { 'create_citizens', 235, 364 } })
         local A = span_fns(ACE_FILE, { { 'create_citizens', 9, 50 }, { 'create_quest_storage', 52, 105 } })
         c.hook = counter()
         c.hook.ret = 'citizens'
         c.gear = counter()                     -- stonehearth_expanded_ace's npc_entity_gear wrapper (PATCH 209), published
         c.gear.ret = 'citizens'
         _G.stonehearth_expanded_ace = (o.gear or o.gear_before_loop) and { _npc_gear_create = c.gear.fn } or nil
         c.cc = o.gear and c.gear.fn or o.file and twin_fn(o.file, c.hook.fn) or (o.ace and A.create_citizens) or S.create_citizens
         slot(MOD, 'create_citizens', c.cc)
         slot(MOD, 'create_quest_storage', o.cqs_moved and fn_in(FILE) or A.create_quest_storage)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
      c.later = c.ok and tostring(c.res) == 'decided at the first game loop'
      if o.gear_before_loop then slot(MOD, 'create_citizens', c.gear.fn); c.cc = c.gear.fn end   -- PATCH 209 took the twin's slot after our load
      for _, fn in ipairs(W.loop) do fn() end
      W.loop = {}
      _G.stonehearth_expanded_ace = nil
      if c.later then
         c.lines = {}
         for _, l in ipairs(W.log) do if l:find(': raid_count_after_load:', 1, true) then c.lines[#c.lines + 1] = l end end
         c.applied = c.line('applied at the first game loop') ~= nil
         c.refused = function(text)
            local l = c.line('NOT applied at the first game loop (')
            return l ~= nil and (text == nil or l:find(text, 1, true) ~= nil)
         end
         c.desc = tostring(c.ok) .. ' / ' .. tostring(c.res) .. ' / ' .. table.concat(c.lines, ' | ')
      end
      return c
   end
   for _, ace in ipairs({ false, true }) do
      local c = rc('ours first' .. (ace and ' (ACE)' or ' (no ACE)'), { ace = ace })
      expect(c.applied and c.later == ace and not c.line('the twin') and not c.line('npc_entity_gear') and c.slot('create_citizens') ~= c.cc,
             'raid_count_after_load ours first' .. (ace and ' (ACE: at the first game loop)' or ' (no ACE: at load)') .. ': applied, over nothing (' .. c.desc .. ')')
   end
   -- PATCH 209 (stonehearth_expanded_ace npc_entity_gear) holds the slot with its published wrapper: ours goes over it, in
   -- either order (in the slot at our load, or taken from the twin after our load and before the first game loop)
   for _, o in ipairs({ { gear = true }, { file = 'v665_npcgear.lua', gear_before_loop = true } }) do
      local c = rc('PATCH 209 in the slot' .. (o.gear_before_loop and ' (after our load)' or ''), { ace = true, gear = o.gear, file = o.file, gear_before_loop = o.gear_before_loop })
      local s = c.slot('create_citizens')
      local okc, res = false, nil
      if c.applied and s ~= c.cc then okc, res = pcall(s, 'pop', 'info', 'origin', nil) end
      expect(okc and res == 'citizens' and c.gear.calls == 1 and c.hook.calls == 0 and c.gear.args[3] == 'origin'
            and c.line('stonehearth_expanded_ace\'s npc_entity_gear over ACE\'s; ours goes over it'),
            'raid_count_after_load: PATCH 209\'s wrapper in the slot' .. (o.gear_before_loop and ' (taken after our load)' or '') .. ': applied over it (' .. c.desc .. ')')
   end
   local cg = rc('PATCH 209, create_quest_storage not ACE\'s', { ace = true, gear = true, cqs_moved = true })
   expect(cg.refused('create_citizens is not the stock one') and cg.slot('create_citizens') == cg.cc, 'raid_count_after_load: PATCH 209\'s wrapper without ACE\'s file under it: refused (' .. cg.desc .. ')')
   local c = rc('the other mod first (the twin over ACE\'s)', { ace = true, file = 'v665_npcgear.lua' })
   local s = c.slot('create_citizens')
   local okc, res = false, nil
   if c.applied and s ~= c.cc then okc, res = pcall(s, 'pop', 'info', 'origin', nil) end
   expect(okc and res == 'citizens' and c.hook.calls == 1 and c.hook.args[1] == 'pop' and c.hook.args[3] == 'origin'
         and c.line('the other mod\'s pass-through over ACE\'s, v665_npcgear.lua, another bug; ours goes over it'),
         'raid_count_after_load the other mod first: applied over the twin, which still runs under ours with the same arguments (' .. c.desc .. ')')
   c = rc('the twin, create_quest_storage not ACE\'s', { ace = true, file = 'v665_npcgear.lua', cqs_moved = true })
   expect(c.refused('create_citizens is not the stock one') and c.slot('create_citizens') == c.cc, 'raid_count_after_load: the twin without ACE\'s file under it: refused (' .. c.desc .. ')')
   c = rc('another file of the other mod in create_citizens', { ace = true, file = 'v9999_other.lua' })
   expect(c.refused('create_citizens is not the stock one') and c.slot('create_citizens') == c.cc, 'raid_count_after_load: another file of the other mod: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v665_npcgear.lua' }) do
      c = rc('switch 0, ' .. (f and 'the other mod first' or 'ours first'), { ace = true, file = f or nil, cfg = sw('raid_count_after_load', 0) })
      expect(c.off and c.slot('create_citizens') == c.cc, 'raid_count_after_load switch 0 (' .. c.label .. '): off, slot unchanged (' .. c.desc .. ')')
   end
end

-- chase_repath (games without ACE): the other mod's fix (v1495_chasequiet.lua) copy of _try_recalculate_path ---------------------
do
   local MOD, FILE = 'stonehearth.ai.actions.chase_entity_action', 'stonehearth/ai/actions/chase_entity_action.lua'
   local function cr(label, o)
      o = o or {}
      return case('chase_repath', label, { cfg = o.cfg, ace = o.ace, setup = function(c)
         c.F = span_fns(FILE, { { '_trace_target_location', 89, 140 }, { '_try_recalculate_path', 142, 154 }, { '_path_is_outside_leash', 237, 245 },
            { 'run', 277, 399 }, { 'destroy', 451, 467 }, { '_destroy_mover', 491, 496 } })
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         c.hook = counter()
         c.hook.ret = 'path'
         c.try = o.file and twin_fn(o.file, c.hook.fn) or c.F._try_recalculate_path
         slot(MOD, '_try_recalculate_path', c.try)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = cr('ours first')
   expect(c.applied and c.line('chase_repath: on (re-plan when the target is more than 4 blocks from the path end)') and not c.twin_text
         and c.slot('_try_recalculate_path') ~= c.try, 'chase_repath ours first: applied, no other mod text (' .. c.desc .. ')')
   c = cr('the other mod first (the twin)', { file = 'v1495_chasequiet.lua' })
   local s = c.slot('_try_recalculate_path')
   local okc, res = false, nil
   if c.applied and s ~= c.try then okc, res = pcall(s, {}) end
   expect(okc and res == 'path' and c.hook.calls == 1
         and c.line('; over the other mod\'s copy of _try_recalculate_path, v1495_chasequiet.lua, another bug'),
         'chase_repath the other mod first: applied over the twin, which still runs under ours (' .. c.desc .. ')')
   c = cr('another file of the other mod in _try_recalculate_path', { file = 'v9999_other.lua' })
   expect(c.refused('ChaseEntity is not the stock one') and c.slot('_try_recalculate_path') == c.try, 'chase_repath: another file of the other mod: refused (' .. c.desc .. ')')
   c = cr('the other mod and ACE', { ace = true })
   expect(c.refused('another mod is installed') and c.slot('_try_recalculate_path') == c.try, 'chase_repath with the other mod and ACE: still stands down (its ace row, unchanged) (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1495_chasequiet.lua' }) do
      c = cr('switch 0, ' .. (f and 'the other mod first' or 'ours first'), { file = f or nil, cfg = sw('chase_repath', 0) })
      expect(c.off and c.slot('_try_recalculate_path') == c.try, 'chase_repath switch 0 (' .. c.label .. '): off, slot unchanged (' .. c.desc .. ')')
   end
end

-- trade_release_once: the other mod's fix (v1498_trade_requests.lua, the twin of our trade_empty_request) in Trade:accept ---------
do
   local MOD, FILE = 'stonehearth.services.server.trade.trade', 'stonehearth/services/server/trade/trade.lua'
   local function tr(label, o)
      o = o or {}
      return case('trade_release_once', label, { cfg = o.cfg, setup = function(c)
         c.F = span_fns(FILE, { { 'destroy', 81, 109 }, { 'post_trade_end_bulletin', 130, 149 }, { 'cancel_open_trade', 366, 371 },
            { 'accept', 373, 487 }, { 'reject', 489, 494 } })
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         c.accept = o.file and twin_fn(o.file) or c.F.accept
         slot(MOD, 'accept', c.accept)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = tr('ours first')
   expect(c.applied and not c.twin_text and c.slot('destroy') ~= c.F.destroy and c.slot('accept') == c.accept, 'trade_release_once ours first: applied, no other mod text (' .. c.desc .. ')')
   c = tr('the other mod first (the twin)', { file = 'v1498_trade_requests.lua' })
   expect(c.applied and c.slot('destroy') ~= c.F.destroy and c.slot('accept') == c.accept
         and c.line('Trade:accept is the other mod\'s fix, v1498_trade_requests.lua, left in place'),
         'trade_release_once the other mod first: applied, the twin left in accept (' .. c.desc .. ')')
   c = tr('another file of the other mod in accept', { file = 'v9999_other.lua' })
   expect(c.refused('are not the stock ones') and c.slot('destroy') == c.F.destroy, 'trade_release_once: another file of the other mod: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1498_trade_requests.lua' }) do
      c = tr('switch 0, ' .. (f and 'the other mod first' or 'ours first'), { file = f or nil, cfg = sw('trade_release_once', 0) })
      expect(c.off and c.slot('destroy') == c.F.destroy and c.slot('accept') == c.accept, 'trade_release_once switch 0 (' .. c.label .. '): off, slots unchanged (' .. c.desc .. ')')
   end
end

-- jungle_day_restore (best-of-3: an ace row again): with the other mod and ACE ours stands down for the other mod's fix (the 3x in
-- ACE's growth getter while the buff lives), the better fix; the first-game-loop check names the other mod's fix in its slot, else
-- WARNING. The other mod's fix needs ACE: with the other mod and no ACE ours applies (the stock check as before).
do
   local ROWS = {
      { fix = 'jungle_day_restore', id = 'the twin', mod = 'stonehearth.data.buffs.deity_town_bonus.jungle_day.jungle_day_buff',
        file = 'stonehearth/data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua', name = 'on_buff_added', span = { 3, 13 },
        stock_text = 'JungleDayBuffScript is not the stock one',
        other_mod_name = 'stonehearth.components.buffs.buff', other_name = '_create_script_controller',
        slot = 'Buff:_create_script_controller (its Jungle Day takeover)', twin_file = 'v369_sproutingowner.lua' },
   }
   for _, r in ipairs(ROWS) do
      local function row(label, o)
         o = o or {}
         return case(r.fix, label, { cfg = o.cfg, ace = o.ace, setup = function(c)
            local F = span_fns(r.file, { { r.name, r.span[1], r.span[2] } })
            c.own = o.file and twin_fn(o.file) or F[r.name]
            slot(r.mod, r.name, c.own)
            if o.other_slot then slot(r.other_mod_name, r.other_name, twin_fn(o.other_slot)) end
            c.slot = function() return rawget(module(r.mod), r.name) end
         end })
      end
      local function check_lines()
         local n0 = #W.log
         rawget(_G, 'stonehearth_expanded_bugfix')._pairs.check()
         local out = {}
         for i = n0 + 1, #W.log do out[#out + 1] = W.log[i] end
         return table.concat(out, ' | ')
      end
      local c = row('the other mod and ACE, the other mod\'s fix in its slot', { ace = true, other_slot = r.twin_file })
      local cl = check_lines()
      expect(c.refused('another mod is installed') and c.slot() == c.own
            and cl:find(r.fix .. ': the other mod\'s fix holds ' .. r.slot .. ' (' .. r.twin_file .. ')', 1, true) ~= nil,
            r.fix .. ' with the other mod and ACE: stands down, its slot left; the check names ' .. r.id .. ' (' .. c.desc .. ' / ' .. cl .. ')')
      c = row('the other mod and ACE, the game\'s function in the other mod\'s slot', { ace = true })
      cl = check_lines()
      expect(c.refused('another mod is installed') and cl:find(r.fix .. ': WARNING: the other mod\'s fix does not hold ' .. r.slot, 1, true) ~= nil,
            r.fix .. ' with the other mod and ACE, ' .. r.id .. ' not there: stands down, the check warns (' .. c.desc .. ' / ' .. cl .. ')')
      c = row('the other mod, no ACE')
      expect(c.applied and not c.twin_text and c.slot() ~= c.own and check_lines() == '',
            r.fix .. ' with the other mod, no ACE: applied, no other mod text, nothing for the check (' .. c.desc .. ')')
      c = row('the other mod, no ACE, a file of the other mod in its slot', { file = r.twin_file })
      expect(c.refused(r.stock_text) and c.slot() == c.own, r.fix .. ' with the other mod, no ACE, a file of the other mod in its slot: refused (' .. c.desc .. ')')
      c = row('switch 0, no ACE', { cfg = sw(r.fix, 0) })
      expect(c.off and c.slot() == c.own, r.fix .. ' switch 0: off, slot unchanged (' .. c.desc .. ')')
   end
end

-- ingredient_pack_match (D.0, 2026-12-12): ours does what the other mod's fix does (a maximum matching, min_stacks, the iconic
-- rule) and runs in its place in either load order: ours first, the twin's pins see ours and it skips; the other mod first, ours
-- takes CollectIngredients:_check_off_crafter_pack_ingredients from it (IngredientList:check_off_ingredient is only
-- pinned by the twin: stock's)
do
   local IL_MOD, IL_FILE = 'stonehearth.components.workshop.ingredient_list', 'stonehearth/components/workshop/ingredient_list.lua'
   local CI_MOD, CI_FILE = 'stonehearth.services.server.town.orchestrators.collect_ingredients_orchestrator',
                           'stonehearth/services/server/town/orchestrators/collect_ingredients_orchestrator.lua'
   local function ip(label, o)
      o = o or {}
      return case('ingredient_pack_match', label, { cfg = o.cfg, ace = o.ace, setup = function(c)
         c.check = span_fns(IL_FILE, { { 'check_off_ingredient', 43, 50 } }).check_off_ingredient
         c.pack = o.file and twin_fn(o.file) or o.other and fn_in('other/x.lua')
                  or span_fns(CI_FILE, { { '_check_off_crafter_pack_ingredients', 80, 87 } })._check_off_crafter_pack_ingredients
         slot(IL_MOD, 'check_off_ingredient', c.check)
         slot(CI_MOD, '_check_off_crafter_pack_ingredients', c.pack)
         c.slot = function(n) return rawget(module(n == 'pack' and CI_MOD or IL_MOD), n == 'pack' and '_check_off_crafter_pack_ingredients' or 'check_off_ingredient') end
      end })
   end
   for _, ace in ipairs({ true, false }) do
      local w = ace and ', ACE' or ''
      local c = ip('ours first' .. w, { ace = ace })
      expect(c.applied and not c.twin_text and c.slot('pack') ~= c.pack and c.slot('check') ~= c.check,
             'ingredient_pack_match ours first' .. w .. ': applied in both slots, no other mod text (' .. c.desc .. ')')
      c = ip('the other mod first (the twin)' .. w, { ace = ace, file = 'v1335_craft.lua' })
      expect(c.applied and c.slot('pack') ~= c.pack and c.slot('check') ~= c.check
             and c.line('another mod loaded first: ours took CollectIngredients:_check_off_crafter_pack_ingredients from its fix (v1335_craft.lua, the same fix)'),
             'ingredient_pack_match the other mod first' .. w .. ': ours takes the twin\'s slot (' .. c.desc .. ')')
   end
   local c = ip('another file of the other mod', { ace = true, file = 'v9999_other.lua' })
   expect(c.refused('_check_off_crafter_pack_ingredients is not the stock one') and c.slot('pack') == c.pack and c.slot('check') == c.check,
          'ingredient_pack_match: another file of the other mod in the slot: refused, both slots left (' .. c.desc .. ')')
   c = ip('another mod', { ace = true, other = true })
   expect(c.refused('is not the stock one') and c.slot('pack') == c.pack, 'ingredient_pack_match: another function in the slot: refused (' .. c.desc .. ')')
   c = ip('switch off, the twin first', { ace = true, cfg = sw('ingredient_pack_match', false), file = 'v1335_craft.lua' })
   expect(c.off and c.slot('pack') == c.pack and c.slot('check') == c.check, 'ingredient_pack_match switch off: off, the twin stays (' .. c.desc .. ')')
end

-- fixture_ghost_cancel: applied at file load, before the other mod can install (the other mod's fix then skips as a whole) -----------------
do
   local MOD, FILE = 'stonehearth.components.building2.plan.nodes.new_fixture_node', 'stonehearth/components/building2/plan/nodes/new_fixture_node.lua'
   local function fg(label, o)
      o = o or {}
      return case('fixture_ghost_cancel', label, { cfg = o.cfg, ace = o.ace, at_load = true, setup = function(c)
         local F = span_fns(FILE, { { '_create_listener', 93, 95 }, { '_on_item_placed', 129, 143 } })
         c.create = o.file and twin_fn(o.file) or F._create_listener
         slot(MOD, '_create_listener', c.create)
         slot(MOD, '_on_item_placed', F._on_item_placed)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   for _, ace in ipairs({ true, false }) do
      local c = fg('the other mod global and in the mod list at load' .. (ace and ', ACE' or ''), { ace = ace })
      expect(c.applied and not c.twin_text and c.line('fixture_ghost_cancel: on') and c.slot('_create_listener') ~= c.create,
            'fixture_ghost_cancel with the other mod' .. (ace and ' and ACE' or '') .. ': applied at load, no other mod text (' .. c.desc .. ')')
   end
   local c = fg('a file of the other mod in _create_listener', { file = 'v1516_skip_furniture.lua' })
   expect(c.refused('_create_listener is not the stock one') and c.slot('_create_listener') == c.create, 'fixture_ghost_cancel: a file of the other mod in its slot: refused (' .. c.desc .. ')')
   c = fg('switch 0', { cfg = sw('fixture_ghost_cancel', 0) })
   expect(c.off and c.slot('_create_listener') == c.create, 'fixture_ghost_cancel switch 0: off, slot unchanged (' .. c.desc .. ')')
end

-- step (d), another mod loaded first, ours takes the slot exactly ---------------------------------------------------------------
-- death_effect_unplaced: the other mod's fix (v689_nearbyunits.lua) is the twin, a wrapper of stock's run: ours goes over it
do
   local MOD, FILE = 'stonehearth.ai.actions.run_death_effect_action', 'stonehearth/ai/actions/run_death_effect_action.lua'
   local function de(label, o)
      o = o or {}
      return case('death_effect_unplaced', label, { cfg = o.cfg, setup = function(c)
         local F = span_fns(FILE, { { 'run', 8, 20 } })
         c.hook = counter()
         c.run = o.file and twin_fn(o.file, c.hook.fn) or F.run
         slot(MOD, 'run', c.run)
         c.slot = function() return rawget(module(MOD), 'run') end
      end })
   end
   local c = de('ours first')
   expect(c.applied and not c.twin_text and c.slot() ~= c.run, 'death_effect_unplaced ours first: applied, no other mod text (' .. c.desc .. ')')
   c = de('the other mod first (the twin)', { file = 'v689_nearbyunits.lua' })
   local s = c.slot()
   local aborted = nil
   local ai = { abort = function(_, why) aborted = why end }
   radiant.entities = { get_world_grid_location = function(e) return e.loc end }
   local ok1 = c.applied and s ~= c.run and pcall(s, {}, ai, { loc = nil }, {})
   local v689_on_unplaced = c.hook.calls
   local ok2 = ok1 and pcall(s, {}, ai, { loc = 1 }, {})
   expect(ok1 and ok2 and aborted ~= nil and v689_on_unplaced == 0 and c.hook.calls == 1
         and c.line('another mod loaded first: ours goes over the other mod\'s fix (v689_nearbyunits.lua)'),
         'death_effect_unplaced the other mod first: ours goes over the twin: an unplaced death aborts without the twin, a placed one reaches it (' .. c.desc .. ')')
   c = de('another file of the other mod', { file = 'v9999_other.lua' })
   expect(c.refused('is not the stock one') and c.slot() == c.run, 'death_effect_unplaced: another file of the other mod in run: refused (' .. c.desc .. ')')
   c = de('switch off, the twin first', { cfg = sw('death_effect_unplaced', false), file = 'v689_nearbyunits.lua' })
   expect(c.off and c.slot() == c.run, 'death_effect_unplaced switch off: off, the twin stays (' .. c.desc .. ')')
end

-- combat_music_threat: the other mod's fix (v926_workermusic.lua, the twin inside) is the twin; ours is a full copy: it takes the slot
do
   local MOD, FILE = 'stonehearth.services.server.population.population_faction', 'stonehearth/services/server/population/population_faction.lua'
   local function cm(label, o)
      o = o or {}
      return case('combat_music_threat', label, { cfg = o.cfg, setup = function(c)
         local F = span_fns(FILE, { { '_update_threat_level', 963, 983 }, { '_create_combat_listener', 1328, 1336 } })
         c.upd = o.file and twin_fn(o.file) or F._update_threat_level
         c.ccl = o.ccl_moved and fn_in(FILE) or F._create_combat_listener
         slot(MOD, '_update_threat_level', c.upd)
         slot(MOD, '_create_combat_listener', c.ccl)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = cm('ours first')
   expect(c.applied and not c.twin_text and c.slot('_update_threat_level') ~= c.upd, 'combat_music_threat ours first: applied, no other mod text (' .. c.desc .. ')')
   c = cm('the other mod first (the twin)', { file = 'v926_workermusic.lua' })
   local bf = rawget(_G, 'stonehearth_expanded_bugfix')
   expect(c.applied and c.slot('_update_threat_level') ~= c.upd and c.slot('_update_threat_level') == bf._music_update_threat_level
         and c.line('another mod loaded first: ours took PopulationFaction:_update_threat_level from the other mod\'s fix (v926_workermusic.lua)'),
         'combat_music_threat the other mod first: ours takes the slot from the twin (' .. c.desc .. ')')
   -- faction_destroyed_listeners (applied after it) then finds ours in the slot, not the other mod's
   local okf, resf = pcall(bf._fixes.faction_destroyed_listeners)
   expect(okf and not (type(resf) == 'string' and resf:find('other mod', 1, true)) and c.slot('_update_threat_level') == bf._music_update_threat_level,
         'faction_destroyed_listeners after the take: no other mod stand-down, the slot stays ours (' .. tostring(okf) .. ' / ' .. tostring(resf) .. ')')
   c = cm('the other mod first, "log" mode', { file = 'v926_workermusic.lua', cfg = sw('combat_music_threat', 'log') })
   expect(c.refused('another mod\'s fix of this bug holds') and c.slot('_update_threat_level') == c.upd,
         'combat_music_threat "log" mode, the other mod first: stands down, the twin stays (' .. c.desc .. ')')
   c = cm('another file of the other mod', { file = 'v9999_other.lua' })
   expect(c.refused('is not the stock one') and c.slot('_update_threat_level') == c.upd, 'combat_music_threat: another file of the other mod: refused (' .. c.desc .. ')')
   c = cm('the twin, sibling moved', { file = 'v926_workermusic.lua', ccl_moved = true })
   expect(c.refused('is not the stock one') and c.slot('_update_threat_level') == c.upd, 'combat_music_threat: the twin but _create_combat_listener moved: refused (' .. c.desc .. ')')
   c = cm('switch off, the twin first', { file = 'v926_workermusic.lua', cfg = sw('combat_music_threat', false) })
   expect(c.off and c.slot('_update_threat_level') == c.upd, 'combat_music_threat switch off: off, the twin stays (' .. c.desc .. ')')
end

-- worldgen_flora_leftovers (D.0, 2026-12-11): the other mod's fix (v1227_floraorphan.lua) is the twin, a wrapper of place_flora;
-- ours is a full copy of stock's: the other mod first, ours takes the slot; ours first, the twin's own stock check skips it
do
   local MOD, FILE = 'stonehearth.services.server.world_generation.landscaper', 'stonehearth/services/server/world_generation/landscaper.lua'
   local function wf(label, o)
      o = o or {}
      return case('worldgen_flora_leftovers', label, { cfg = o.cfg, setup = function(c)
         local F = span_fns(FILE, { { 'place_flora', 722, 739 }, { 'place_features', 713, 720 }, { '_place_feature', 639, 685 } })
         c.pf = o.file and twin_fn(o.file) or F.place_flora
         slot(MOD, 'place_flora', c.pf)
         slot(MOD, 'place_features', o.sibling_moved and fn_in(FILE) or F.place_features)
         slot(MOD, '_place_feature', F._place_feature)
         c.slot = function() return rawget(module(MOD), 'place_flora') end
      end })
   end
   local c = wf('ours first')
   expect(c.applied and not c.twin_text and c.slot() ~= c.pf, 'worldgen_flora_leftovers ours first: applied, no other mod text (' .. c.desc .. ')')
   c = wf('the other mod first (the twin)', { file = 'v1227_floraorphan.lua' })
   expect(c.applied and c.slot() ~= c.pf
         and c.line('another mod loaded first: ours took Landscaper:place_flora from the other mod\'s fix (v1227_floraorphan.lua)'),
         'worldgen_flora_leftovers the other mod first: ours takes the slot from the twin (' .. c.desc .. ')')
   c = wf('another file of the other mod', { file = 'v9999_other.lua' })
   expect(c.refused('are not the stock ones') and c.slot() == c.pf, 'worldgen_flora_leftovers: another file of the other mod: refused (' .. c.desc .. ')')
   c = wf('the twin, sibling moved', { file = 'v1227_floraorphan.lua', sibling_moved = true })
   expect(c.refused('are not the stock ones') and c.slot() == c.pf, 'worldgen_flora_leftovers: the twin but place_features moved: refused (' .. c.desc .. ')')
   c = wf('switch off, the twin first', { file = 'v1227_floraorphan.lua', cfg = sw('worldgen_flora_leftovers', false) })
   expect(c.off and c.slot() == c.pf, 'worldgen_flora_leftovers switch off: off, the twin stays (' .. c.desc .. ')')
end

-- combat_shuffle_level / combat_shuffle_offworld (runner 7, item 28 B: the other mod first without ACE, the twin's bug was fixed by
-- neither): the other mod's fix (v1407_shuffle.lua, the twin of offworld) wraps _choose_destination, the twin (v180_ledgeshuffle.lua,
-- the twin of level) wraps _calculate_destination; ours accepts the twin in the sibling slot and goes over both
do
   local MOD, FILE = 'stonehearth.ai.actions.combat.combat_idle_shuffle_action', 'stonehearth/ai/actions/combat/combat_idle_shuffle_action.lua'
   local function sh(fix, label, o)
      o = o or {}
      return case(fix, label, { cfg = o.cfg, setup = function(c)
         local F = span_fns(FILE, { { '_choose_destination', 52, 101 }, { '_calculate_destination', 103, 110 } })
         c.hook = counter()
         c.choose = o.choose and twin_fn(o.choose, c.hook.fn) or F._choose_destination
         c.calc = o.calc and twin_fn(o.calc, o.calc_hook) or F._calculate_destination
         slot(MOD, '_choose_destination', c.choose)
         slot(MOD, '_calculate_destination', c.calc)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local function fighter(y) return { get_component = function() return { get_world_grid_location = function() return { y = y } end } end } end
   -- level
   local c = sh('combat_shuffle_level', 'ours first')
   expect(c.applied and not c.twin_text and c.slot('_calculate_destination') ~= c.calc, 'combat_shuffle_level ours first: applied, no other mod text (' .. c.desc .. ')')
   c = sh('combat_shuffle_level', 'the other mod first, the twin only (the twin skipped by the other mod itself)', { choose = 'v1407_shuffle.lua' })
   expect(c.applied and c.slot('_calculate_destination') ~= c.calc and c.slot('_choose_destination') == c.choose
         and c.line('the other mod\'s fix is not in _calculate_destination; _choose_destination is the other mod\'s pass-through (v1407_shuffle.lua, another bug)'),
         'combat_shuffle_level the other mod first, the twin in _choose_destination: applied, the twin left (' .. c.desc .. ')')
   local inner = { y = 5 }
   c = sh('combat_shuffle_level', 'the other mod first, the twins', { choose = 'v1407_shuffle.lua', calc = 'v180_ledgeshuffle.lua', calc_hook = function() return inner end })
   local s = c.slot('_calculate_destination')
   local ok1, far, ok2, near = false, nil, false, nil
   if c.applied and s ~= c.calc then
      ok1, far = pcall(s, {}, fighter(1), nil, nil, 0, 1)        -- 's spot 4 blocks up: ours turns it down
      inner = { y = 2 }
      ok2, near = pcall(s, {}, fighter(1), nil, nil, 0, 1)       -- 1 block up: kept
   end
   expect(ok1 and ok2 and far == nil and near == inner
         and c.line('ours goes over the other mod\'s fix (v180_ledgeshuffle.lua), whose turned-down spots ours turns down too'),
         'combat_shuffle_level the other mod first with the twin: ours goes over it (' .. c.desc .. ')')
   c = sh('combat_shuffle_level', 'another file of the other mod in _choose_destination', { choose = 'v9999_other.lua' })
   expect(c.refused('is not the stock one') and c.slot('_calculate_destination') == c.calc, 'combat_shuffle_level: another file of the other mod: refused (' .. c.desc .. ')')
   c = sh('combat_shuffle_level', 'switch off, the twin first', { choose = 'v1407_shuffle.lua', cfg = sw('combat_shuffle_level', false) })
   expect(c.off and c.slot('_calculate_destination') == c.calc, 'combat_shuffle_level switch off: off (' .. c.desc .. ')')
   -- offworld
   c = sh('combat_shuffle_offworld', 'ours first')
   expect(c.applied and not c.twin_text and c.slot('_choose_destination') ~= c.choose, 'combat_shuffle_offworld ours first: applied, no other mod text (' .. c.desc .. ')')
   c = sh('combat_shuffle_offworld', 'the other mod first (the twin)', { choose = 'v1407_shuffle.lua' })
   s = c.slot('_choose_destination')
   local function unit(placed) return { add_component = function() return { get_world_grid_location = function() return placed and {} or nil end,
                                                                          get_world_location = function() return placed and {} or nil end } end } end
   local okA, okB = false, false
   if c.applied and s ~= c.choose then
      okA = pcall(s, {}, unit(false), unit(true)) and c.hook.calls == 0      -- out of the world: ours returns first, the twin's branch never runs
      okB = pcall(s, {}, unit(true), unit(true)) and c.hook.calls == 1       -- placed: through the twin to stock
   end
   expect(okA and okB and c.line('ours goes over the other mod\'s fix (v1407_shuffle.lua)'),
         'combat_shuffle_offworld the other mod first: ours goes over the twin (' .. c.desc .. ')')
   c = sh('combat_shuffle_offworld', 'another file of the other mod', { choose = 'v9999_other.lua' })
   expect(c.refused('is not the stock one') and c.slot('_choose_destination') == c.choose, 'combat_shuffle_offworld: another file of the other mod: refused (' .. c.desc .. ')')
   c = sh('combat_shuffle_offworld', 'switch off, the twin first', { choose = 'v1407_shuffle.lua', cfg = sw('combat_shuffle_offworld', false) })
   expect(c.off and c.slot('_choose_destination') == c.choose, 'combat_shuffle_offworld switch off: off, the twin stays (' .. c.desc .. ')')
end

if fails > 0 then
   print(string.format('FAILED: %d of %d checks', fails, checks))
   os.exit(1)
end
print(string.format('PASS: other_best_of2_bf_test, %d checks%s', checks, MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))

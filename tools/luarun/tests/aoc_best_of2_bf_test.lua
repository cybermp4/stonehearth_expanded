-- Offline test for aoc-best-of step (b), the bugfix server (docs\aoc_best_of.md): with AOC (All Of The Compute), ours runs
-- in either load order where AOC's function in a slot we read or wrap belongs to ANOTHER bug (heal_score_gone over V-688's
-- scorer, gift_letter_expiry next to V-1225's start, ai_destroyed_task_group next to V-128's destroy, stale_target_drop
-- over V-1447, territory_batch next to V-205's add_entity, raid_count_after_load over V-665, chase_repath over V-1495 in
-- games without ACE, trade_release_once next to V-1498's accept), and where AOC's twin skips (fixture_ghost_cancel / V-1516:
-- no AOC stand-down). jungle_day_restore / V-369 and ingredient_pack_match / V-1342 stand down with AOC and ACE (aoc-best-of-3).
-- The mod file is loaded on a permissive world (any class a fix asks for is a table whose functions come from a chunk
-- named like the game's file). The slot functions under test are stand-ins of our own: one-line functions at the exact
-- line spans of the stock / ACE functions (a chunk named like that file, padded with empty lines), or defined in a chunk
-- named like AOC's patch file (not AOC's code: only the path is read).
-- Per row:
--  ours first  the stock / ACE function in the slot: applied, no AOC text
--  AOC first   AOC's file of the other bug in its slot: applied, with the "AOC's ..." text; AOC's function is left in its
--              slot (or still runs under ours where ours wraps that slot)
--  refused     another AOC file in the slot, AOC's file in a slot it does not use, or a sibling not at its span: NOT applied
--  switch 0    off, in both orders, and the slots are left as they were
-- Usage: luarun.exe <lua dll> aoc_best_of2_bf_test.lua <stonehearth_expanded_bugfix_server.lua> [mutation | show]
--   show      also prints each case's result and log lines
--   mutation  hs_holds | hs_any | gl_holds | gl_sibling | ai_holds | ai_sibling | st_holds | tb_holds | tb_any | rc_holds |
--             rc_ace | cr_holds | tr_holds | jd_keep | jd_row | ip_row | fg_aoc | de_holds | cm_take | cm_sibling | sl_v1407 | sl_v180 | so_v1407 (each breaks one
--             part): must FAIL
-- Step (d) (AOC loaded first, ours takes the slot exactly): death_effect_unplaced goes over V-689 (its twin, a wrapper of
-- stock's run whose own branch then never runs); combat_music_threat takes _update_threat_level from V-926 (V-1277 inside;
-- ours is a full copy), and faction_destroyed_listeners then finds ours there.
local BF_PATH, MUTATION = arg[1], arg[2]
local SHOW = MUTATION == 'show'
if SHOW then MUTATION = nil end
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SRC = read(BF_PATH)
local MUTATIONS = {
   hs_holds = { "local over_v688 = AOCP.holds(FHT._calculate_target_cost_benefit, 'v688_healerpos.lua')", 'local over_v688 = false' },
   hs_any = { 'or not (over_v688 or healer_score_kind(FHT)) then', 'or false then' },
   gl_holds = { "local start_v1225 = AOCP.holds(DDE.start, 'v1225_c.lua')", 'local start_v1225 = false' },
   gl_sibling = { 'if not same_span(DDE.activate, DONATION_FILE, 21, 23) or not same_span(DDE.initialize, DONATION_FILE, 12, 19)',
                  'if not same_span(DDE.initialize, DONATION_FILE, 12, 19)' },
   ai_holds = { "local destroy_v128 = AOCP.holds(AIC.destroy, 'v128_slots.lua')", 'local destroy_v128 = false' },
   ai_sibling = { '\n            and same_span(AIC.add_personal_task_group, AI_FILE, 255, 264)', '' },
   st_holds = { "local sensor_v1447 = AOCP.holds(FTO._on_sensor_contents_changed, 'v1447_empty_aggro.lua')", 'local sensor_v1447 = false' },
   tb_holds = { "local add_v205 = AOCP.holds(T.add_entity, 'v205_territory.lua')", 'local add_v205 = false' },
   tb_any = { "and not (s[1] == 'add_entity' and add_v205) then", 'and not add_v205 then' },
   rc_holds = { "local over_v665 = AOCP.holds(prev, 'v665_npcgear.lua') and same_span(GML.create_quest_storage, ACE_GM_LIB_FILE, 52, 105)",
                'local over_v665 = false' },
   rc_ace = { " and same_span(GML.create_quest_storage, ACE_GM_LIB_FILE, 52, 105)\n", '\n' },
   cr_holds = { "local try_v1495 = AOCP.holds(CE._try_recalculate_path, 'v1495_chasequiet.lua')", 'local try_v1495 = false' },
   tr_holds = { "local accept_v1498 = AOCP.holds(TR.accept, 'v1498_trade_requests.lua')", 'local accept_v1498 = false' },
   jd_keep = { "   local aoc_early = AOCP.early('jungle_day_restore')", '   local aoc_early = nil' },
   jd_row = { "      jungle_day_restore = R('ace', 'V-369',", "      jungle_day_restore = R('keep', 'V-369'," },
   ip_row = { "      ingredient_pack_match = R('ace', 'V-1342',", "      ingredient_pack_match_x = R('ace', 'V-1342'," },
   fg_aoc = { "   if config('fixture_ghost_cancel', true) ~= true then",
              "   if rawget(_G, 'aoc') ~= nil then return 'AOC is installed' end\n   if config('fixture_ghost_cancel', true) ~= true then" },
   de_holds = { "local over_v689 = AOCP.holds(RDE.run, 'v689_nearbyunits.lua')", 'local over_v689 = false' },
   cm_take = { '      took_v926 = true\n', '      return aoc_why\n' },
   cm_sibling = { "or not same_span(PF._create_combat_listener, PF_FILE, 1328, 1336) then", 'then' },
   sl_v1407 = { "local with_v1407 = AOCP.holds(CIS._choose_destination, 'v1407_shuffle.lua')", 'local with_v1407 = false' },
   sl_v180 = { "local over_v180 = AOCP.holds(CIS._calculate_destination, 'v180_ledgeshuffle.lua')", 'local over_v180 = false' },
   so_v1407 = { "local over_v1407 = AOCP.holds(CIS._choose_destination, 'v1407_shuffle.lua')", 'local over_v1407 = false' },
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
-- a stand-in in AOC's patch file (only its path is read); it calls hook when given
local function aoc_fn(file, hook)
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

-- one case: a fresh world (AOC installed; ACE when o.ace), slots placed by setup(c) BEFORE the mod file loads (it is baked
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
   c.aoc_text = false
   for _, l in ipairs(c.lines) do if l:find('AOC', 1, true) then c.aoc_text = true end end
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

-- heal_score_gone: AOC's V-940 is a branch of its V-688 scorer (v688_healerpos.lua), in _calculate_target_cost_benefit -----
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
         c.score = o.score_file and aoc_fn(o.score_file, c.hook.fn) or (o.ace and A._calculate_target_cost_benefit) or F._calculate_target_cost_benefit
         slot(MOD, '_update_target_score', c.uts)
         slot(MOD, '_calculate_target_cost_benefit', c.score)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   for _, ace in ipairs({ false, true }) do
      local g = ace and ' (ACE)' or ' (no ACE)'
      local c = hs('ours first' .. g, { ace = ace })
      expect(c.applied and not c.aoc_text and c.slot('_update_target_score') ~= c.uts, 'heal_score_gone ours first' .. g .. ': applied, no AOC text (' .. c.desc .. ')')
      c = hs('AOC first (V-688)' .. g, { ace = ace, score_file = 'v688_healerpos.lua' })
      local s = c.slot('_update_target_score')
      local obj = setmetatable({ _entity = {}, _target_table = { get_value = function() return nil end }, _scored_targets = {}, _highest_score = 0 },
                               { __index = module(MOD) })
      local okc = c.applied and s ~= c.uts and pcall(s, obj, 7, {})
      expect(okc and c.line('ours goes over AOC\'s V-688 scorer, aoc/patches/v688_healerpos.lua') and c.slot('_calculate_target_cost_benefit') == c.score
            and c.hook.calls == 1 and c.hook.args[4] == 0 and obj._scored_targets[7].score == 5,
            'heal_score_gone AOC first' .. g .. ': applied over V-688, which gets 0 (never nil) under ours (' .. c.desc .. ', ' .. c.hook.calls .. ' calls)')
   end
   local c = hs('another AOC file in the scorer', { score_file = 'v9999_other.lua' })
   expect(c.refused('FindHealableTargetObserver is not the stock one') and c.slot('_update_target_score') == c.uts, 'heal_score_gone: another AOC file: refused (' .. c.desc .. ')')
   c = hs('V-688, _update_target_score not stock', { score_file = 'v688_healerpos.lua', uts_moved = true })
   expect(c.refused('FindHealableTargetObserver is not the stock one'), 'heal_score_gone: V-688 but _update_target_score moved: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v688_healerpos.lua' }) do
      c = hs('switch 0, ' .. (f and 'AOC first' or 'ours first'), { score_file = f or nil, cfg = sw('heal_score_gone', 0) })
      expect(c.off and c.slot('_update_target_score') == c.uts and c.slot('_calculate_target_cost_benefit') == c.score, 'heal_score_gone switch 0 (' .. c.label .. '): off, slots unchanged (' .. c.desc .. ')')
   end
end

-- gift_letter_expiry (games without ACE): AOC's V-1225 donation copy (v1225_c.lua) in DonationDialogEncounter:start ------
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
         c.start = o.start_file and aoc_fn(o.start_file) or c.D.start
         slot(BMOD, '_on_remove_bulletin_timer', c.timer)
         slot(DMOD, 'initialize', c.D.initialize)
         slot(DMOD, 'activate', o.activate_moved and fn_in(DFILE) or c.D.activate)
         slot(DMOD, 'start', c.start)
         slot(DMOD, '_destroy_bulletin', c.D._destroy_bulletin)
         c.slot = function(m, n) return rawget(module(m), n) end
      end })
   end
   local c = gl('ours first')
   expect(c.applied and not c.aoc_text and c.slot(BMOD, '_on_remove_bulletin_timer') ~= c.timer, 'gift_letter_expiry ours first: applied, no AOC text (' .. c.desc .. ')')
   c = gl('AOC first (V-1225)', { start_file = 'v1225_c.lua' })
   local t = c.slot(BMOD, '_on_remove_bulletin_timer')
   local timer_calls, moved_on = counter(), counter()
   c.BH._on_remove_bulletin_timer, c.DH._destroy_bulletin = timer_calls.fn, moved_on.fn
   local bulletin = {}
   local inst = setmetatable({ _sv = { bulletin = bulletin } }, { __index = module(DMOD) })
   bulletin._sv = { callback_instance = inst }
   local okc = c.applied and t ~= c.timer and pcall(t, bulletin)
   for _, fn in ipairs(W.loop) do fn() end
   expect(okc and c.line('DonationDialogEncounter:start is AOC\'s V-1225 copy, aoc/patches/v1225_c.lua') and c.slot(DMOD, 'start') == c.start
         and timer_calls.calls == 1 and moved_on.calls == 1,
         'gift_letter_expiry AOC first: applied with V-1225 left in start; an expired letter still moves its encounter on (' .. c.desc .. ')')
   c = gl('V-1225, activate not stock', { start_file = 'v1225_c.lua', activate_moved = true })
   expect(c.refused('AOC\'s V-1225 holds start') and c.slot(BMOD, '_on_remove_bulletin_timer') == c.timer, 'gift_letter_expiry: V-1225 but activate moved: refused (' .. c.desc .. ')')
   c = gl('another AOC file in start', { start_file = 'v9999_other.lua' })
   expect(c.refused('DonationDialogEncounter is not the stock one') and not c.res:find('V-1225', 1, true), 'gift_letter_expiry: another AOC file: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1225_c.lua' }) do
      c = gl('switch 0, ' .. (f and 'AOC first' or 'ours first'), { start_file = f or nil, cfg = sw('gift_letter_expiry', 0) })
      expect(c.off and c.slot(BMOD, '_on_remove_bulletin_timer') == c.timer and c.slot(DMOD, 'start') == c.start, 'gift_letter_expiry switch 0 (' .. c.label .. '): off, slots unchanged (' .. c.desc .. ')')
   end
end

-- ai_destroyed_task_group (games without ACE): AOC's V-128 (v128_slots.lua) pass-through in AIComponent:destroy -----------
do
   local MOD, FILE = 'stonehearth.components.ai.ai_component', 'stonehearth/components/ai/ai_component.lua'
   local function ai(label, o)
      o = o or {}
      return case('ai_destroyed_task_group', label, { cfg = o.cfg, setup = function(c)
         c.F, c.H = span_fns(FILE, { { 'destroy', 158, 218 }, { 'add_action', 244, 253 }, { 'add', 255, 264 }, { 'remove', 266, 276 } })
         c.destroy = o.destroy_file and aoc_fn(o.destroy_file) or c.F.destroy
         c.remove = c.F.remove
         slot(MOD, 'destroy', c.destroy)
         slot(MOD, 'add_action', o.add_action_moved and fn_in(FILE) or c.F.add_action)
         slot(MOD, 'add_personal_task_group', o.add_moved and fn_in(FILE) or c.F.add)
         slot(MOD, 'remove_personal_task_group', c.remove)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = ai('ours first')
   expect(c.applied and not c.aoc_text and c.slot('remove_personal_task_group') ~= c.remove and c.slot('destroy') == c.destroy,
         'ai_destroyed_task_group ours first: applied, no AOC text (' .. c.desc .. ')')
   c = ai('AOC first (V-128)', { destroy_file = 'v128_slots.lua' })
   local r = c.slot('remove_personal_task_group')
   local stock_remove = counter()
   c.H.remove = stock_remove.fn
   local ok1 = c.applied and pcall(r, { _ref_counts = nil }, 'uri')
   local ok2 = ok1 and pcall(r, { _ref_counts = {} }, 'uri')
   expect(ok2 and stock_remove.calls == 1 and c.slot('destroy') == c.destroy
         and c.line('AIComponent:destroy is AOC\'s V-128 pass-through, aoc/patches/v128_slots.lua, another bug, left in place'),
         'ai_destroyed_task_group AOC first: applied, V-128 left in destroy; a destroyed component returns, a live one runs stock (' .. c.desc .. ')')
   c = ai('V-128, add_personal_task_group not stock', { destroy_file = 'v128_slots.lua', add_moved = true })
   expect(c.refused('AIComponent is not the stock one') and c.slot('remove_personal_task_group') == c.remove, 'ai_destroyed_task_group: V-128 but a sibling moved: refused (' .. c.desc .. ')')
   c = ai('V-128, add_action not stock', { destroy_file = 'v128_slots.lua', add_action_moved = true })
   expect(c.refused('AIComponent is not the stock one'), 'ai_destroyed_task_group: V-128 but add_action moved: refused (' .. c.desc .. ')')
   c = ai('another AOC file in destroy', { destroy_file = 'v9999_other.lua' })
   expect(c.refused('AIComponent is not the stock one') and c.slot('remove_personal_task_group') == c.remove, 'ai_destroyed_task_group: another AOC file: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v128_slots.lua' }) do
      c = ai('switch 0, ' .. (f and 'AOC first' or 'ours first'), { destroy_file = f or nil, cfg = sw('ai_destroyed_task_group', 0) })
      expect(c.off and c.slot('remove_personal_task_group') == c.remove and c.slot('destroy') == c.destroy, 'ai_destroyed_task_group switch 0 (' .. c.label .. '): off, slots unchanged (' .. c.desc .. ')')
   end
end

-- stale_target_drop (stock observer): AOC's V-1447 (v1447_empty_aggro.lua) pass-through in _on_sensor_contents_changed ----
do
   local MOD, FILE = 'stonehearth:observers:find_target', 'stonehearth/ai/observers/find_target_observer.lua'
   local function st(label, o)
      o = o or {}
      return case('stale_target_drop', label, { cfg = o.cfg, setup = function(c)
         c.F = span_fns(FILE, { { '_update_all_target_scores', 147, 163 }, { '_update_target_score', 165, 188 },
            { '_on_sensor_contents_changed', 217, 226 }, { '_check_for_target', 314, 360 }, { '_calculate_target_cost_benefit', 439, 506 } })
         c.hook = counter()
         c.sensor = o.file and aoc_fn(o.file, c.hook.fn) or c.F._on_sensor_contents_changed
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         slot(MOD, '_on_sensor_contents_changed', c.sensor)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = st('ours first')
   expect(c.applied and c.line('stale_target_drop: on (grace 10 s of game simulation)') and not c.aoc_text
         and c.slot('_on_sensor_contents_changed') ~= c.sensor, 'stale_target_drop ours first: applied, no AOC text (' .. c.desc .. ')')
   c = st('AOC first (V-1447)', { file = 'v1447_empty_aggro.lua' })
   local s = c.slot('_on_sensor_contents_changed')
   local okc = c.applied and s ~= c.sensor and pcall(s, {}, 7, nil)
   expect(okc and c.hook.calls == 1 and c.hook.args[2] == 7 and c.line('; over AOC\'s V-1447 pass-through, aoc/patches/v1447_empty_aggro.lua, another bug'),
         'stale_target_drop AOC first: applied over V-1447, which still runs under ours (' .. c.desc .. ', ' .. c.hook.calls .. ' calls)')
   c = st('another AOC file in _on_sensor_contents_changed', { file = 'v9999_other.lua' })
   expect(c.refused('FindTargetObserver is not the stock one') and c.slot('_on_sensor_contents_changed') == c.sensor, 'stale_target_drop: another AOC file: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1447_empty_aggro.lua' }) do
      c = st('switch 0, ' .. (f and 'AOC first' or 'ours first'), { file = f or nil, cfg = sw('stale_target_drop', 0) })
      expect(c.off and c.slot('_on_sensor_contents_changed') == c.sensor, 'stale_target_drop switch 0 (' .. c.label .. '): off, slot unchanged (' .. c.desc .. ')')
   end
end

-- territory_batch: AOC's V-205 (v205_territory.lua) pass-through in Territory:add_entity, which ours no longer wraps ---------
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
         c.add = o.add_file and aoc_fn(o.add_file) or c.F.add_entity
         slot(MOD, 'add_entity', c.add)
         if o.remove_file then slot(MOD, 'remove_entity', aoc_fn(o.remove_file)) end
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = tb('ours first')
   expect(c.applied and not c.aoc_text and c.slot('add_entity') == c.add and c.slot('_get_footprint_hull') ~= c.F._get_footprint_hull
         and c.slot('remove_entity') ~= c.F.remove_entity, 'territory_batch ours first: applied, no AOC text, add_entity left stock (' .. c.desc .. ')')
   c = tb('AOC first (V-205)', { add_file = 'v205_territory.lua' })
   expect(c.applied and c.slot('add_entity') == c.add and c.slot('_get_footprint_hull') ~= c.F._get_footprint_hull
         and c.line('Territory:add_entity is AOC\'s V-205 pass-through, aoc/patches/v205_territory.lua, another bug, left in place'),
         'territory_batch AOC first: applied, V-205 left in add_entity (' .. c.desc .. ')')
   c = tb('another AOC file in add_entity', { add_file = 'v9999_other.lua' })
   expect(c.refused('Territory is not the stock one') and c.slot('remove_entity') == c.F.remove_entity, 'territory_batch: another AOC file: refused (' .. c.desc .. ')')
   c = tb('V-205 also in remove_entity', { add_file = 'v205_territory.lua', remove_file = 'v205_territory.lua' })
   expect(c.refused('remove_entity'), 'territory_batch: V-205\'s file in another slot: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v205_territory.lua' }) do
      c = tb('switch 0, ' .. (f and 'AOC first' or 'ours first'), { add_file = f or nil, cfg = sw('territory_batch', 0) })
      expect(c.off and c.slot('add_entity') == c.add and c.slot('_get_footprint_hull') == c.F._get_footprint_hull and c.slot('remove_entity') == c.F.remove_entity,
            'territory_batch switch 0 (' .. c.label .. '): off, slots unchanged (' .. c.desc .. ')')
   end
end

-- raid_count_after_load (ACE games): AOC's V-665 (v665_npcgear.lua) pass-through over ACE's create_citizens ---------------
do
   local MOD = 'stonehearth.lib.game_master.game_master_lib'
   local FILE, ACE_FILE = 'stonehearth/lib/game_master/game_master_lib.lua', 'stonehearth_ace/monkey_patches/ace_game_master_lib.lua'
   local function rc(label, o)
      o = o or {}
      return case('raid_count_after_load', label, { cfg = o.cfg, ace = o.ace, setup = function(c)
         local S = span_fns(FILE, { { 'create_citizens', 235, 364 } })
         local A = span_fns(ACE_FILE, { { 'create_citizens', 9, 50 }, { 'create_quest_storage', 52, 105 } })
         c.hook = counter()
         c.hook.ret = 'citizens'
         c.cc = o.file and aoc_fn(o.file, c.hook.fn) or (o.ace and A.create_citizens) or S.create_citizens
         slot(MOD, 'create_citizens', c.cc)
         slot(MOD, 'create_quest_storage', o.cqs_moved and fn_in(FILE) or A.create_quest_storage)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   for _, ace in ipairs({ false, true }) do
      local c = rc('ours first' .. (ace and ' (ACE)' or ' (no ACE)'), { ace = ace })
      expect(c.applied and not c.aoc_text and c.slot('create_citizens') ~= c.cc, 'raid_count_after_load ours first' .. (ace and ' (ACE)' or '') .. ': applied, no AOC text (' .. c.desc .. ')')
   end
   local c = rc('AOC first (V-665 over ACE\'s)', { ace = true, file = 'v665_npcgear.lua' })
   local s = c.slot('create_citizens')
   local okc, res = false, nil
   if c.applied and s ~= c.cc then okc, res = pcall(s, 'pop', 'info', 'origin', nil) end
   expect(okc and res == 'citizens' and c.hook.calls == 1 and c.hook.args[1] == 'pop' and c.hook.args[3] == 'origin'
         and c.line('AOC\'s V-665 pass-through over ACE\'s, aoc/patches/v665_npcgear.lua, another bug; ours goes over it'),
         'raid_count_after_load AOC first: applied over V-665, which still runs under ours with the same arguments (' .. c.desc .. ')')
   c = rc('V-665, create_quest_storage not ACE\'s', { ace = true, file = 'v665_npcgear.lua', cqs_moved = true })
   expect(c.refused('create_citizens is not the stock one') and c.slot('create_citizens') == c.cc, 'raid_count_after_load: V-665 without ACE\'s file under it: refused (' .. c.desc .. ')')
   c = rc('another AOC file in create_citizens', { ace = true, file = 'v9999_other.lua' })
   expect(c.refused('create_citizens is not the stock one') and c.slot('create_citizens') == c.cc, 'raid_count_after_load: another AOC file: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v665_npcgear.lua' }) do
      c = rc('switch 0, ' .. (f and 'AOC first' or 'ours first'), { ace = true, file = f or nil, cfg = sw('raid_count_after_load', 0) })
      expect(c.off and c.slot('create_citizens') == c.cc, 'raid_count_after_load switch 0 (' .. c.label .. '): off, slot unchanged (' .. c.desc .. ')')
   end
end

-- chase_repath (games without ACE): AOC's V-1495 (v1495_chasequiet.lua) copy of _try_recalculate_path ---------------------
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
         c.try = o.file and aoc_fn(o.file, c.hook.fn) or c.F._try_recalculate_path
         slot(MOD, '_try_recalculate_path', c.try)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = cr('ours first')
   expect(c.applied and c.line('chase_repath: on (re-plan when the target is more than 4 blocks from the path end)') and not c.aoc_text
         and c.slot('_try_recalculate_path') ~= c.try, 'chase_repath ours first: applied, no AOC text (' .. c.desc .. ')')
   c = cr('AOC first (V-1495)', { file = 'v1495_chasequiet.lua' })
   local s = c.slot('_try_recalculate_path')
   local okc, res = false, nil
   if c.applied and s ~= c.try then okc, res = pcall(s, {}) end
   expect(okc and res == 'path' and c.hook.calls == 1
         and c.line('; over AOC\'s V-1495 copy of _try_recalculate_path, aoc/patches/v1495_chasequiet.lua, another bug'),
         'chase_repath AOC first: applied over V-1495, which still runs under ours (' .. c.desc .. ')')
   c = cr('another AOC file in _try_recalculate_path', { file = 'v9999_other.lua' })
   expect(c.refused('ChaseEntity is not the stock one') and c.slot('_try_recalculate_path') == c.try, 'chase_repath: another AOC file: refused (' .. c.desc .. ')')
   c = cr('AOC and ACE', { ace = true })
   expect(c.refused('AOC is installed') and c.slot('_try_recalculate_path') == c.try, 'chase_repath with AOC and ACE: still stands down (its ace row, unchanged) (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1495_chasequiet.lua' }) do
      c = cr('switch 0, ' .. (f and 'AOC first' or 'ours first'), { file = f or nil, cfg = sw('chase_repath', 0) })
      expect(c.off and c.slot('_try_recalculate_path') == c.try, 'chase_repath switch 0 (' .. c.label .. '): off, slot unchanged (' .. c.desc .. ')')
   end
end

-- trade_release_once: AOC's V-1498 (v1498_trade_requests.lua, the twin of our trade_empty_request) in Trade:accept ---------
do
   local MOD, FILE = 'stonehearth.services.server.trade.trade', 'stonehearth/services/server/trade/trade.lua'
   local function tr(label, o)
      o = o or {}
      return case('trade_release_once', label, { cfg = o.cfg, setup = function(c)
         c.F = span_fns(FILE, { { 'destroy', 81, 109 }, { 'post_trade_end_bulletin', 130, 149 }, { 'cancel_open_trade', 366, 371 },
            { 'accept', 373, 487 }, { 'reject', 489, 494 } })
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         c.accept = o.file and aoc_fn(o.file) or c.F.accept
         slot(MOD, 'accept', c.accept)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = tr('ours first')
   expect(c.applied and not c.aoc_text and c.slot('destroy') ~= c.F.destroy and c.slot('accept') == c.accept, 'trade_release_once ours first: applied, no AOC text (' .. c.desc .. ')')
   c = tr('AOC first (V-1498)', { file = 'v1498_trade_requests.lua' })
   expect(c.applied and c.slot('destroy') ~= c.F.destroy and c.slot('accept') == c.accept
         and c.line('Trade:accept is AOC\'s V-1498, aoc/patches/v1498_trade_requests.lua, left in place'),
         'trade_release_once AOC first: applied, V-1498 left in accept (' .. c.desc .. ')')
   c = tr('another AOC file in accept', { file = 'v9999_other.lua' })
   expect(c.refused('are not the stock ones') and c.slot('destroy') == c.F.destroy, 'trade_release_once: another AOC file: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1498_trade_requests.lua' }) do
      c = tr('switch 0, ' .. (f and 'AOC first' or 'ours first'), { file = f or nil, cfg = sw('trade_release_once', 0) })
      expect(c.off and c.slot('destroy') == c.F.destroy and c.slot('accept') == c.accept, 'trade_release_once switch 0 (' .. c.label .. '): off, slots unchanged (' .. c.desc .. ')')
   end
end

-- jungle_day_restore, ingredient_pack_match (aoc-best-of-3: ace rows again): with AOC and ACE ours stands down for AOC's
-- V-369 (the 3x in ACE's growth getter while the buff lives) / V-1342 (a maximum matching of the pack items, with
-- min_stacks and the iconic rule), the better fixes; the first-game-loop check names AOC's fix in its slot, else WARNING.
-- AOC's V-369 / V-1342 need ACE: with AOC and no ACE ours applies (the stock check as before).
do
   local ROWS = {
      { fix = 'jungle_day_restore', id = 'V-369', mod = 'stonehearth.data.buffs.deity_town_bonus.jungle_day.jungle_day_buff',
        file = 'stonehearth/data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua', name = 'on_buff_added', span = { 3, 13 },
        stock_text = 'JungleDayBuffScript is not the stock one',
        aoc_mod = 'stonehearth.components.buffs.buff', aoc_name = '_create_script_controller',
        slot = 'Buff:_create_script_controller (its Jungle Day takeover)', aoc_file = 'v369_sproutingowner.lua' },
      { fix = 'ingredient_pack_match', id = 'V-1342', mod = 'stonehearth.components.workshop.ingredient_list',
        file = 'stonehearth/components/workshop/ingredient_list.lua', name = 'check_off_ingredient', span = { 43, 50 },
        stock_text = 'check_off_ingredient is not the stock one',
        aoc_mod = 'stonehearth.services.server.town.orchestrators.collect_ingredients_orchestrator', aoc_name = '_check_off_crafter_pack_ingredients',
        slot = 'CollectIngredients:_check_off_crafter_pack_ingredients', aoc_file = 'v1335_craft.lua' },
   }
   for _, r in ipairs(ROWS) do
      local function row(label, o)
         o = o or {}
         return case(r.fix, label, { cfg = o.cfg, ace = o.ace, setup = function(c)
            local F = span_fns(r.file, { { r.name, r.span[1], r.span[2] } })
            c.own = o.file and aoc_fn(o.file) or F[r.name]
            slot(r.mod, r.name, c.own)
            if o.aoc_slot then slot(r.aoc_mod, r.aoc_name, aoc_fn(o.aoc_slot)) end
            c.slot = function() return rawget(module(r.mod), r.name) end
         end })
      end
      local function check_lines()
         local n0 = #W.log
         rawget(_G, 'stonehearth_expanded_bugfix')._aocp.check()
         local out = {}
         for i = n0 + 1, #W.log do out[#out + 1] = W.log[i] end
         return table.concat(out, ' | ')
      end
      local c = row('AOC and ACE, AOC\'s fix in its slot', { ace = true, aoc_slot = r.aoc_file })
      local cl = check_lines()
      expect(c.refused('AOC is installed') and c.slot() == c.own
            and cl:find(r.fix .. ': AOC\'s ' .. r.id .. ' fix holds ' .. r.slot .. ' (aoc/patches/' .. r.aoc_file .. ')', 1, true) ~= nil,
            r.fix .. ' with AOC and ACE: stands down, its slot left; the check names ' .. r.id .. ' (' .. c.desc .. ' / ' .. cl .. ')')
      c = row('AOC and ACE, the game\'s function in AOC\'s slot', { ace = true })
      cl = check_lines()
      expect(c.refused('AOC is installed') and cl:find(r.fix .. ': WARNING: AOC\'s ' .. r.id .. ' fix does not hold ' .. r.slot, 1, true) ~= nil,
            r.fix .. ' with AOC and ACE, ' .. r.id .. ' not there: stands down, the check warns (' .. c.desc .. ' / ' .. cl .. ')')
      c = row('AOC, no ACE')
      expect(c.applied and not c.aoc_text and c.slot() ~= c.own and check_lines() == '',
            r.fix .. ' with AOC, no ACE: applied, no AOC text, nothing for the check (' .. c.desc .. ')')
      c = row('AOC, no ACE, an AOC file in its slot', { file = r.aoc_file })
      expect(c.refused(r.stock_text) and c.slot() == c.own, r.fix .. ' with AOC, no ACE, an AOC file in its slot: refused (' .. c.desc .. ')')
      c = row('switch 0, no ACE', { cfg = sw(r.fix, 0) })
      expect(c.off and c.slot() == c.own, r.fix .. ' switch 0: off, slot unchanged (' .. c.desc .. ')')
   end
end

-- fixture_ghost_cancel: applied at file load, before AOC can install (AOC's V-1516 then skips as a whole) -----------------
do
   local MOD, FILE = 'stonehearth.components.building2.plan.nodes.new_fixture_node', 'stonehearth/components/building2/plan/nodes/new_fixture_node.lua'
   local function fg(label, o)
      o = o or {}
      return case('fixture_ghost_cancel', label, { cfg = o.cfg, ace = o.ace, at_load = true, setup = function(c)
         local F = span_fns(FILE, { { '_create_listener', 93, 95 }, { '_on_item_placed', 129, 143 } })
         c.create = o.file and aoc_fn(o.file) or F._create_listener
         slot(MOD, '_create_listener', c.create)
         slot(MOD, '_on_item_placed', F._on_item_placed)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   for _, ace in ipairs({ true, false }) do
      local c = fg('AOC global and in the mod list at load' .. (ace and ', ACE' or ''), { ace = ace })
      expect(c.applied and not c.aoc_text and c.line('fixture_ghost_cancel: on') and c.slot('_create_listener') ~= c.create,
            'fixture_ghost_cancel with AOC' .. (ace and ' and ACE' or '') .. ': applied at load, no AOC text (' .. c.desc .. ')')
   end
   local c = fg('an AOC file in _create_listener', { file = 'v1516_skip_furniture.lua' })
   expect(c.refused('_create_listener is not the stock one') and c.slot('_create_listener') == c.create, 'fixture_ghost_cancel: an AOC file in its slot: refused (' .. c.desc .. ')')
   c = fg('switch 0', { cfg = sw('fixture_ghost_cancel', 0) })
   expect(c.off and c.slot('_create_listener') == c.create, 'fixture_ghost_cancel switch 0: off, slot unchanged (' .. c.desc .. ')')
end

-- step (d), AOC loaded first, ours takes the slot exactly ---------------------------------------------------------------
-- death_effect_unplaced: AOC's V-689 (v689_nearbyunits.lua) is the twin, a wrapper of stock's run: ours goes over it
do
   local MOD, FILE = 'stonehearth.ai.actions.run_death_effect_action', 'stonehearth/ai/actions/run_death_effect_action.lua'
   local function de(label, o)
      o = o or {}
      return case('death_effect_unplaced', label, { cfg = o.cfg, setup = function(c)
         local F = span_fns(FILE, { { 'run', 8, 20 } })
         c.hook = counter()
         c.run = o.file and aoc_fn(o.file, c.hook.fn) or F.run
         slot(MOD, 'run', c.run)
         c.slot = function() return rawget(module(MOD), 'run') end
      end })
   end
   local c = de('ours first')
   expect(c.applied and not c.aoc_text and c.slot() ~= c.run, 'death_effect_unplaced ours first: applied, no AOC text (' .. c.desc .. ')')
   c = de('AOC first (V-689)', { file = 'v689_nearbyunits.lua' })
   local s = c.slot()
   local aborted = nil
   local ai = { abort = function(_, why) aborted = why end }
   radiant.entities = { get_world_grid_location = function(e) return e.loc end }
   local ok1 = c.applied and s ~= c.run and pcall(s, {}, ai, { loc = nil }, {})
   local v689_on_unplaced = c.hook.calls
   local ok2 = ok1 and pcall(s, {}, ai, { loc = 1 }, {})
   expect(ok1 and ok2 and aborted ~= nil and v689_on_unplaced == 0 and c.hook.calls == 1
         and c.line('AOC loaded first: ours goes over AOC\'s V-689 (aoc/patches/v689_nearbyunits.lua)'),
         'death_effect_unplaced AOC first: ours goes over V-689: an unplaced death aborts without V-689, a placed one reaches it (' .. c.desc .. ')')
   c = de('another AOC file', { file = 'v9999_other.lua' })
   expect(c.refused('is not the stock one') and c.slot() == c.run, 'death_effect_unplaced: another AOC file in run: refused (' .. c.desc .. ')')
   c = de('switch off, V-689 first', { cfg = sw('death_effect_unplaced', false), file = 'v689_nearbyunits.lua' })
   expect(c.off and c.slot() == c.run, 'death_effect_unplaced switch off: off, V-689 stays (' .. c.desc .. ')')
end

-- combat_music_threat: AOC's V-926 (v926_workermusic.lua, V-1277 inside) is the twin; ours is a full copy: it takes the slot
do
   local MOD, FILE = 'stonehearth.services.server.population.population_faction', 'stonehearth/services/server/population/population_faction.lua'
   local function cm(label, o)
      o = o or {}
      return case('combat_music_threat', label, { cfg = o.cfg, setup = function(c)
         local F = span_fns(FILE, { { '_update_threat_level', 963, 983 }, { '_create_combat_listener', 1328, 1336 } })
         c.upd = o.file and aoc_fn(o.file) or F._update_threat_level
         c.ccl = o.ccl_moved and fn_in(FILE) or F._create_combat_listener
         slot(MOD, '_update_threat_level', c.upd)
         slot(MOD, '_create_combat_listener', c.ccl)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = cm('ours first')
   expect(c.applied and not c.aoc_text and c.slot('_update_threat_level') ~= c.upd, 'combat_music_threat ours first: applied, no AOC text (' .. c.desc .. ')')
   c = cm('AOC first (V-926)', { file = 'v926_workermusic.lua' })
   local bf = rawget(_G, 'stonehearth_expanded_bugfix')
   expect(c.applied and c.slot('_update_threat_level') ~= c.upd and c.slot('_update_threat_level') == bf._music_update_threat_level
         and c.line('AOC loaded first: ours took PopulationFaction:_update_threat_level from AOC\'s V-926 (aoc/patches/v926_workermusic.lua)'),
         'combat_music_threat AOC first: ours takes the slot from V-926 (' .. c.desc .. ')')
   -- faction_destroyed_listeners (applied after it) then finds ours in the slot, not AOC's
   local okf, resf = pcall(bf._fixes.faction_destroyed_listeners)
   expect(okf and not (type(resf) == 'string' and resf:find('AOC', 1, true)) and c.slot('_update_threat_level') == bf._music_update_threat_level,
         'faction_destroyed_listeners after the take: no AOC stand-down, the slot stays ours (' .. tostring(okf) .. ' / ' .. tostring(resf) .. ')')
   c = cm('AOC first, "log" mode', { file = 'v926_workermusic.lua', cfg = sw('combat_music_threat', 'log') })
   expect(c.refused('AOC\'s V-926 fix of this bug holds') and c.slot('_update_threat_level') == c.upd,
         'combat_music_threat "log" mode, AOC first: stands down, V-926 stays (' .. c.desc .. ')')
   c = cm('another AOC file', { file = 'v9999_other.lua' })
   expect(c.refused('is not the stock one') and c.slot('_update_threat_level') == c.upd, 'combat_music_threat: another AOC file: refused (' .. c.desc .. ')')
   c = cm('V-926, sibling moved', { file = 'v926_workermusic.lua', ccl_moved = true })
   expect(c.refused('is not the stock one') and c.slot('_update_threat_level') == c.upd, 'combat_music_threat: V-926 but _create_combat_listener moved: refused (' .. c.desc .. ')')
   c = cm('switch off, V-926 first', { file = 'v926_workermusic.lua', cfg = sw('combat_music_threat', false) })
   expect(c.off and c.slot('_update_threat_level') == c.upd, 'combat_music_threat switch off: off, V-926 stays (' .. c.desc .. ')')
end

-- combat_shuffle_level / combat_shuffle_offworld (runner 7, item 28 B: AOC first without ACE, V-180's bug was fixed by
-- neither): AOC's V-1407 (v1407_shuffle.lua, the twin of offworld) wraps _choose_destination, V-180 (v180_ledgeshuffle.lua,
-- the twin of level) wraps _calculate_destination; ours accepts V-1407 in the sibling slot and goes over both
do
   local MOD, FILE = 'stonehearth.ai.actions.combat.combat_idle_shuffle_action', 'stonehearth/ai/actions/combat/combat_idle_shuffle_action.lua'
   local function sh(fix, label, o)
      o = o or {}
      return case(fix, label, { cfg = o.cfg, setup = function(c)
         local F = span_fns(FILE, { { '_choose_destination', 52, 101 }, { '_calculate_destination', 103, 110 } })
         c.hook = counter()
         c.choose = o.choose and aoc_fn(o.choose, c.hook.fn) or F._choose_destination
         c.calc = o.calc and aoc_fn(o.calc, o.calc_hook) or F._calculate_destination
         slot(MOD, '_choose_destination', c.choose)
         slot(MOD, '_calculate_destination', c.calc)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local function fighter(y) return { get_component = function() return { get_world_grid_location = function() return { y = y } end } end } end
   -- level
   local c = sh('combat_shuffle_level', 'ours first')
   expect(c.applied and not c.aoc_text and c.slot('_calculate_destination') ~= c.calc, 'combat_shuffle_level ours first: applied, no AOC text (' .. c.desc .. ')')
   c = sh('combat_shuffle_level', 'AOC first, V-1407 only (V-180 skipped by AOC itself)', { choose = 'v1407_shuffle.lua' })
   expect(c.applied and c.slot('_calculate_destination') ~= c.calc and c.slot('_choose_destination') == c.choose
         and c.line('AOC\'s V-180 is not in _calculate_destination; _choose_destination is AOC\'s V-1407 pass-through (aoc/patches/v1407_shuffle.lua, another bug)'),
         'combat_shuffle_level AOC first, V-1407 in _choose_destination: applied, V-1407 left (' .. c.desc .. ')')
   local inner = { y = 5 }
   c = sh('combat_shuffle_level', 'AOC first, V-180 and V-1407', { choose = 'v1407_shuffle.lua', calc = 'v180_ledgeshuffle.lua', calc_hook = function() return inner end })
   local s = c.slot('_calculate_destination')
   local ok1, far, ok2, near = false, nil, false, nil
   if c.applied and s ~= c.calc then
      ok1, far = pcall(s, {}, fighter(1), nil, nil, 0, 1)        -- V-180's spot 4 blocks up: ours turns it down
      inner = { y = 2 }
      ok2, near = pcall(s, {}, fighter(1), nil, nil, 0, 1)       -- 1 block up: kept
   end
   expect(ok1 and ok2 and far == nil and near == inner
         and c.line('ours goes over AOC\'s V-180 (aoc/patches/v180_ledgeshuffle.lua), whose turned-down spots ours turns down too'),
         'combat_shuffle_level AOC first with V-180: ours goes over it (' .. c.desc .. ')')
   c = sh('combat_shuffle_level', 'another AOC file in _choose_destination', { choose = 'v9999_other.lua' })
   expect(c.refused('is not the stock one') and c.slot('_calculate_destination') == c.calc, 'combat_shuffle_level: another AOC file: refused (' .. c.desc .. ')')
   c = sh('combat_shuffle_level', 'switch off, V-1407 first', { choose = 'v1407_shuffle.lua', cfg = sw('combat_shuffle_level', false) })
   expect(c.off and c.slot('_calculate_destination') == c.calc, 'combat_shuffle_level switch off: off (' .. c.desc .. ')')
   -- offworld
   c = sh('combat_shuffle_offworld', 'ours first')
   expect(c.applied and not c.aoc_text and c.slot('_choose_destination') ~= c.choose, 'combat_shuffle_offworld ours first: applied, no AOC text (' .. c.desc .. ')')
   c = sh('combat_shuffle_offworld', 'AOC first (V-1407)', { choose = 'v1407_shuffle.lua' })
   s = c.slot('_choose_destination')
   local function unit(placed) return { add_component = function() return { get_world_grid_location = function() return placed and {} or nil end,
                                                                          get_world_location = function() return placed and {} or nil end } end } end
   local okA, okB = false, false
   if c.applied and s ~= c.choose then
      okA = pcall(s, {}, unit(false), unit(true)) and c.hook.calls == 0      -- out of the world: ours returns first, V-1407's branch never runs
      okB = pcall(s, {}, unit(true), unit(true)) and c.hook.calls == 1       -- placed: through V-1407 to stock
   end
   expect(okA and okB and c.line('ours goes over AOC\'s V-1407 (aoc/patches/v1407_shuffle.lua)'),
         'combat_shuffle_offworld AOC first: ours goes over V-1407 (' .. c.desc .. ')')
   c = sh('combat_shuffle_offworld', 'another AOC file', { choose = 'v9999_other.lua' })
   expect(c.refused('is not the stock one') and c.slot('_choose_destination') == c.choose, 'combat_shuffle_offworld: another AOC file: refused (' .. c.desc .. ')')
   c = sh('combat_shuffle_offworld', 'switch off, V-1407 first', { choose = 'v1407_shuffle.lua', cfg = sw('combat_shuffle_offworld', false) })
   expect(c.off and c.slot('_choose_destination') == c.choose, 'combat_shuffle_offworld switch off: off, V-1407 stays (' .. c.desc .. ')')
end

if fails > 0 then
   print(string.format('FAILED: %d of %d checks', fails, checks))
   os.exit(1)
end
print(string.format('PASS: aoc_best_of2_bf_test, %d checks%s', checks, MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))

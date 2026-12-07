-- Offline test for aoc-best-of step (a), the ACE file and the markers (docs\aoc_best_of.md): with AOC (All Of The Compute),
-- ours runs in either load order where AOC's function in a slot we read or wrap is a pass-through of ANOTHER bug (PATCH 6,
-- 21, 23, 26, 38, 42, 115, markers Town), or where ours takes the slot back from AOC's twin of the same bug (PATCH 155).
-- The mod files are loaded on a permissive world (any class a fix asks for is a table whose functions come from a chunk
-- named like the game's file). The slot functions under test are stand-ins of our own: one-line functions at the exact
-- line spans of the ACE / stock functions (a chunk named like that file, padded with empty lines), or defined in a chunk
-- named like AOC's patch file (not AOC's code: only the path is read).
-- Per row:
--  ours first  the ACE / stock function in the slot: applied, no AOC text; where AOC pins that slot by span, ours replaced it
--  AOC first   AOC's file of the other bug (or the twin) in the slot: applied, with the "over AOC's ..." / "took" text;
--              ours wraps AOC's pass-through (it still runs under ours), or ours holds the slot (AOC's twin no longer runs)
--  refused     another AOC file in the slot, or a sibling / ACE module function not at its span: NOT applied
--  switch 0    off, in both orders, and the slot is left as it was
-- AOC kept (its fix of the same bug is the better one, or ours would knock out AOC fixes of OTHER bugs): with AOC
-- installed ours stands down in either order; the first-game-loop check names AOC's fix when it holds the slot, else
-- WARNING; without AOC ours applies:
--  PATCH 4     AOC's V-451 copy carries this bug's V-1138 with V-915 / V-921 / V-910; PATCH 52 then says "needs
--              fabricate_chunk_once" (runner 7's in-game finding 2026-12-05)
--  PATCH 122   AOC's V-1420 (aoc-best-of-3: one shared alarm per bedtime, no dead alarms made)
--  PATCH 2     AOC's V-355 with V-1132 / V-648 (aoc-best-of-3); PATCH 3 then wraps the converter at the first game loop
--  PATCH 48    AOC's V-368 (aoc-best-of-3: event driven)
--  PATCH 70    AOC's V-369 (aoc-best-of-3: the 3x lives in the growth getter while the buff lives)
--  PATCH 161   AOC's V-1051 inside V-203, with V-1474 (runner 8's in-game finding 2026-12-05: ours first made all three skip)
-- PATCH 6: with AOC installed the writers go in at once and the cached getter at the first game loop (after AOC's V-203
--  pinned ACE's getter), only if ACE's getter is still there; without AOC all at once. AOC loaded first (aoc-best-of-3):
--  the writers go over AOC's V-908 / V-679 pass-throughs (they run under ours), PATCH 195 still stands down for V-679
--  and PATCH 194 still refuses V-908's slot (both look under our writer).
-- Usage: luarun.exe <lua dll> aoc_best_of2_ace_test.lua <stonehearth_expanded_ace_server.lua>
--        <stonehearth_expanded_markers_server.lua> [mutation | show]
--   show      also prints each case's result and log lines
--   mutation  p21_holds | p21_sibling | p23_holds | p26_holds | p26_ace | p38_holds | p42_holds | p115_files | p115_stop |
--             p115_any | p122_keep | p2_keep | p48_keep | p70_keep | p3_later | p6_aoc | p6_under | p195_under |
--             p155_holds | p155_ace | p155_one | p155_spans | mk_holds | mk_sibling | p4_keep | p6_later | p6_span |
--             p161_keep (each breaks one part): must FAIL
local ACE_PATH, MK_PATH, MUTATION = arg[1], arg[2], arg[3]
local SHOW = MUTATION == 'show'
if SHOW then MUTATION = nil end
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SRC = { ace = read(ACE_PATH), mk = read(MK_PATH) }
local MUTATIONS = {
   p21_holds = { 'ace', "local over_v128 = aoc_holds(user_destroy, 'v128_slots.lua')", 'local over_v128 = false' },
   p21_sibling = { 'ace', 'or (over_v128 and same_span(AIC.add_personal_task_group, AIDTG_FILE, 255, 264))', 'or over_v128' },
   p23_holds = { 'ace', "local over_v1447 = aoc_holds(FTO._on_sensor_contents_changed, 'v1447_empty_aggro.lua')", 'local over_v1447 = false' },
   p26_holds = { 'ace', "aoc_holds(Monitor._update_material_status, 'v1021_wins.lua')", 'false' },
   p26_ace = { 'ace', "\n            and same_span(rawget(AceMonitor, '_update_material_status'), ACE_MONITOR_FILE, 3, 27)", '' },
   p38_holds = { 'ace', "local over_k4 = aoc_holds(FTO._attack_target, 'v120_wins.lua')", 'local over_k4 = false' },
   p42_holds = { 'ace', "local over_v1027 = type(RD) == 'table' and aoc_holds(RD._on_storage_removed, 'v1021_wins.lua')", 'local over_v1027 = false' },
   p115_files = { 'ace', "local AOC_ERRAND_WRAPPERS = { 'v852_restockfailfast.lua', 'v275_errand.lua', 'v564_nearcap.lua' }", 'local AOC_ERRAND_WRAPPERS = {}' },
   p115_stop = { 'ace', "aoc_errand_wrapper(stop_thinking, { 'v852_restockfailfast.lua', 'v275_errand.lua' })", 'aoc_errand_wrapper(stop_thinking, AOC_ERRAND_WRAPPERS)' },
   p115_any = { 'ace', '      if aoc_holds(fn, f) then\n         return f', '      if true then\n         return f' },
   p122_keep = { 'ace', "if rawget(_G, 'aoc') ~= nil then\n      return aoc_watch.add('sleep_alarm_sweep_ace'", "if false then\n      return aoc_watch.add('sleep_alarm_sweep_ace'" },
   p2_keep = { 'ace', "if rawget(_G, 'aoc') ~= nil then\n      return aoc_watch.add('shop_stock_lookup'", "if false then\n      return aoc_watch.add('shop_stock_lookup'" },
   p48_keep = { 'ace', "if rawget(_G, 'aoc') ~= nil then\n      return aoc_watch.add('cistern_roof_recheck'", "if false then\n      return aoc_watch.add('cistern_roof_recheck'" },
   p70_keep = { 'ace', "if rawget(_G, 'aoc') ~= nil then\n      return aoc_watch.add('jungle_day_repeat'", "if false then\n      return aoc_watch.add('jungle_day_repeat'" },
   p3_later = { 'ace', "if rawget(_G, 'aoc') ~= nil and type(radiant.on_game_loop_once) == 'function' then\n      radiant.on_game_loop_once('stonehearth_expanded_ace canonical_path_cache",
                "if false then\n      radiant.on_game_loop_once('stonehearth_expanded_ace canonical_path_cache" },
   p6_aoc = { 'ace', 'for _, file in ipairs(aoc and aoc_files or {}) do', 'for _, file in ipairs({}) do' },
   p6_under = { 'ace', '      under[name] = orig\n', '      under[name] = B[name]\n' },
   p195_under = { 'ace', 'unreg = under.unregister_material_to_be_banked', 'unreg = unreg' },
   p155_holds = { 'ace', "local set_v1395 = aoc_holds(SPC.set_pasture_type_command, 'v1395_pastureretype.lua')", 'local set_v1395 = false' },
   p155_ace = { 'ace', "ace_set_type = rawget(ACE_SPC, 'set_pasture_type_command')", 'ace_set_type = SPC.set_pasture_type_command' },
   p155_one = { 'ace', 'elseif set_v1395 or release_v1395 then', 'elseif false then' },
   p155_spans = { 'ace', "or not same_span(rawget(ACE_SPC, '_release_existing_animals'), PASTURE_FILE, 779, 819)", 'or false' },
   mk_holds = { 'mk', "aoc_holds(town_check, 'v442_nomaterial.lua')", 'false' },
   mk_sibling = { 'mk', '\n            and same_span(Town.set_requested_build_task, TOWN_FILE, 1397, 1411)', '' },
   p4_keep = { 'ace', "if rawget(_G, 'aoc') ~= nil then\n      return aoc_watch.add('fabricate_chunk_once'", "if false then\n      return aoc_watch.add('fabricate_chunk_once'" },
   p6_later = { 'ace', "if rawget(_G, 'aoc') ~= nil and type(radiant.on_game_loop_once) == 'function' then\n      radiant.on_game_loop_once('stonehearth_expanded_ace building_cost_cache",
                "if false then\n      radiant.on_game_loop_once('stonehearth_expanded_ace building_cost_cache" },
   p6_span = { 'ace', '            if same_span(B.get_remaining_resource_cost, ACE_BUILDING_FILE, 123, 149) then', '            if true then' },
   p161_keep = { 'ace', "if rawget(_G, 'aoc') ~= nil then\n      return aoc_watch.add('builder_material_rerate'", "if false then\n      return aoc_watch.add('builder_material_rerate'" },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local s, e = SRC[m[1]]:find(m[2], 1, true)
   assert(s and not SRC[m[1]]:find(m[2], e + 1, true), 'mutation did not apply (or not unique): ' .. m[2])
   SRC[m[1]] = SRC[m[1]]:sub(1, s - 1) .. m[3] .. SRC[m[1]]:sub(e + 1)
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
local NEEDS_MATERIALS_EFFECT = '/stonehearth/data/effects/attention_effect/needs_materials_effect.json'
local function world(opts)
   opts = opts or {}
   W = { log = {}, mods = {}, cfg = opts.cfg or {}, loop = {}, listeners = {}, modlist = { 'stonehearth', 'radiant', 'stonehearth_ace', 'aoc' } }
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace, _G.stonehearth_expanded_markers = nil, nil, nil
   _G.aoc = (not opts.no_aoc) and {} or nil                      -- (no_aoc: AOC not installed)
   if opts.no_aoc then W.modlist[4] = nil end
   _G.stonehearth_ace = {}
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
   -- the hammer effect file of the baked markers exists (smod_add.txt gen:)
   R.resources = { get_mod_list = function() return W.modlist end, load_manifest = function() return {} end,
                   load_json = function(p) if p == NEEDS_MATERIALS_EFFECT then return { tracks = {} } end return nil end }
   R.class = _G.class
   R.mixin = function(a) return a end
   R.is_server = true
   R.get_realtime = function() return 0 end
   _G.radiant = R
   _G._radiant = auto()
   _G.stonehearth = auto()
end
local function load(which, chunk, global)
   assert(loadstring(SRC[which], '@' .. chunk))()
   return assert(rawget(_G, global), global .. ' not made')
end
local function slot(mod, name, fn) rawset(module(mod), name, fn) end

-- one case: a fresh world (AOC and ACE installed), the markers (baked into stonehearth.smod, loaded first) and the ACE
-- file, slots placed by setup(c) before the fix runs; then the fix (ACE's, or the markers' needs_materials)
local function case(label, o)
   world({ cfg = o.cfg, no_aoc = o.no_aoc })
   local mk = load('mk', 'stonehearth/stonehearth_expanded/markers_server.lua', 'stonehearth_expanded_markers')
   local ace = load('ace', 'stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua', 'stonehearth_expanded_ace')
   local c = { label = label }
   if o.setup then o.setup(c) end
   local before = #W.log
   local fn = o.markers and mk._fixes[o.fix] or ace._fixes[o.fix]
   assert(type(fn) == 'function', 'no fix ' .. o.fix)
   c.ok, c.res = pcall(fn)
   c.lines = {}
   for i = before + 1, #W.log do c.lines[#c.lines + 1] = W.log[i] end
   c.line = function(text) for _, l in ipairs(c.lines) do if l:find(text, 1, true) then return l end end return nil end
   c.applied = c.ok and c.res == nil
   c.aoc_text = false
   for _, l in ipairs(c.lines) do if l:find('AOC', 1, true) then c.aoc_text = true end end
   c.refused = function(text) return c.ok and type(c.res) == 'string' and (text == nil or c.res:find(text, 1, true) ~= nil) end
   c.off = c.ok and type(c.res) == 'string' and c.res:find('off (', 1, true) == 1
   c.desc = tostring(c.ok) .. ' / ' .. tostring(c.res) .. ' / ' .. table.concat(c.lines, ' | ')
   if SHOW then
      print('-- ' .. o.fix .. ', ' .. label .. ': ' .. (c.res == nil and 'applied' or ('NOT applied (' .. tostring(c.res) .. ')')))
      for _, l in ipairs(c.lines) do print('     ' .. l) end
   end
   return c
end
local function counter() local n = { calls = 0 }; n.fn = function() n.calls = n.calls + 1 end; return n end
local function watch_lines()   -- the first-game-loop check of the "AOC is installed" stand-downs of the last case
   local n0 = #W.log
   rawget(_G, 'stonehearth_expanded_ace')._aoc_watch.check()
   local out = {}
   for i = n0 + 1, #W.log do out[#out + 1] = W.log[i] end
   return table.concat(out, ' | ')
end

-- PATCH 21 ai_destroyed_task_group: AOC's V-128 (v128_slots.lua) pass-through over __user_destroy ------------------------
do
   local MOD, FILE = 'stonehearth.components.ai.ai_component', 'stonehearth/components/ai/ai_component.lua'
   local function p21(label, destroy_file, o)
      o = o or {}
      return case(label, { fix = 'ai_destroyed_task_group', cfg = o.cfg, setup = function(c)
         local F = span_fns(FILE, { { 'destroy', 158, 218 }, { 'add', 255, 264 }, { 'remove', 266, 276 } })
         c.destroy = o.destroy_fn or destroy_file and aoc_fn(destroy_file) or F.destroy
         c.remove = F.remove
         slot(MOD, '__user_destroy', c.destroy)
         slot(MOD, 'add_personal_task_group', o.add_moved and fn_in(FILE) or F.add)
         slot(MOD, 'remove_personal_task_group', F.remove)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = p21('ours first')
   expect(c.applied and not c.aoc_text and c.slot('remove_personal_task_group') ~= c.remove, 'PATCH 21 ours first: applied, no AOC text (' .. c.desc .. ')')
   c = p21('AOC first (V-128)', 'v128_slots.lua')
   expect(c.applied and c.line('AIComponent __user_destroy is AOC\'s V-128 pass-through (aoc/patches/v128_slots.lua, another bug)')
         and c.slot('__user_destroy') == c.destroy and c.slot('remove_personal_task_group') ~= c.remove,
         'PATCH 21 AOC first: applied over V-128, __user_destroy left to V-128 (' .. c.desc .. ')')
   c = p21('AOC first (V-128 as a backslash path)', nil, { destroy_fn = fn_in('mods\\aoc\\patches\\v128_slots.lua') })
   expect(c.applied, 'PATCH 21: a backslash path to AOC\'s file is recognised too (' .. c.desc .. ')')
   c = p21('V-128, add_personal_task_group not stock', 'v128_slots.lua', { add_moved = true })
   expect(c.refused('(AOC\'s V-128 holds __user_destroy and add_personal_task_group is not stock 255-264)') and c.slot('remove_personal_task_group') == c.remove,
         'PATCH 21: V-128 in the slot but the sibling is not stock: refused (' .. c.desc .. ')')
   c = p21('another AOC file in __user_destroy', 'v9999_other.lua')
   expect(c.refused('AIComponent is not the stock one') and not c.res:find('V-128', 1, true), 'PATCH 21: another AOC file: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v128_slots.lua' }) do
      c = p21('switch 0, ' .. (f and 'AOC first' or 'ours first'), f or nil, { cfg = { ['mods.stonehearth.stonehearth_expanded_ai_destroyed_task_group'] = 0 } })
      expect(c.off and c.slot('remove_personal_task_group') == c.remove and c.slot('__user_destroy') == c.destroy, 'PATCH 21 switch 0 (' .. c.label .. '): off, slots unchanged (' .. c.desc .. ')')
   end
end

-- ACE's find-target observer (PATCH 23, 38) ------------------------------------------------------------------------------
local FTO_MOD, FTO_FILE = 'stonehearth:observers:find_target', 'stonehearth_ace/ai/observers/find_target_observer.lua'
local function place_fto(over)   -- over: method -> function put over ACE's
   local F, H = span_fns(FTO_FILE, { { '_update_all_target_scores', 321, 337 }, { '_update_target_score', 339, 362 },
      { '_on_sensor_contents_changed', 397, 406 }, { '_check_for_target', 494, 540 }, { '_attack_target', 548, 581 },
      { '_find_target', 583, 618 }, { '_calculate_target_cost_benefit', 620, 691 } })
   for k, v in pairs(F) do slot(FTO_MOD, k, v) end
   for k, v in pairs(over or {}) do slot(FTO_MOD, k, v) end
   return F, H
end

-- PATCH 23 stale_target_drop_ace: AOC's V-1447 (v1447_empty_aggro.lua) pass-through over _on_sensor_contents_changed ------
do
   local function p23(label, file, cfg)
      return case(label, { fix = 'stale_target_drop_ace', cfg = cfg, setup = function(c)
         c.hook = counter()
         c.aoc = file and aoc_fn(file, c.hook.fn)
         c.F = place_fto(file and { _on_sensor_contents_changed = c.aoc })
         c.slot = function(n) return rawget(module(FTO_MOD), n) end
      end })
   end
   local c = p23('ours first')
   expect(c.applied and c.line('stale_target_drop_ace: on (grace 10 s of game simulation)') and not c.aoc_text
         and c.slot('_on_sensor_contents_changed') ~= c.F._on_sensor_contents_changed,
         'PATCH 23 ours first: applied, no AOC text, ACE\'s _on_sensor_contents_changed wrapped (V-1447\'s span pin then refuses) (' .. c.desc .. ')')
   c = p23('AOC first (V-1447)', 'v1447_empty_aggro.lua')
   local s = c.slot('_on_sensor_contents_changed')
   local okc = c.applied and s ~= c.aoc and pcall(s, {}, 7, nil)
   expect(okc and c.hook.calls == 1 and c.line('; over AOC\'s V-1447 pass-through (aoc/patches/v1447_empty_aggro.lua))'),
         'PATCH 23 AOC first: applied over V-1447, which still runs under ours (' .. c.desc .. ', ' .. c.hook.calls .. ' calls)')
   c = p23('another AOC file in _on_sensor_contents_changed', 'v9999_other.lua')
   expect(c.refused('FindTargetObserver is not the ACE 0.9.6.21b one') and c.slot('_on_sensor_contents_changed') == c.aoc, 'PATCH 23: another AOC file: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1447_empty_aggro.lua' }) do
      c = p23('switch 0, ' .. (f and 'AOC first' or 'ours first'), f or nil, { ['mods.stonehearth.stonehearth_expanded_stale_target_drop_ace'] = 0 })
      expect(c.off and c.slot('_on_sensor_contents_changed') == (c.aoc or c.F._on_sensor_contents_changed), 'PATCH 23 switch 0 (' .. c.label .. '): off (' .. c.desc .. ')')
   end
end

-- PATCH 38 follow_attack_order: AOC's k4 (v120_wins.lua) pass-through over _attack_target, which ours only reads ------------
do
   local CSCS_MOD = 'stonehearth.services.server.combat_server_commands.combat_server_commands_service'
   local CSCS_FILE = 'stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua'
   local function p38(label, file, cfg)
      return case(label, { fix = 'follow_attack_order', cfg = cfg, setup = function(c)
         c.aoc = file and aoc_fn(file)
         c.F = place_fto(file and { _attack_target = c.aoc })
         local S = span_fns(CSCS_FILE, { { '_issue_move_event', 351, 367 }, { 'get_current_commands', 559, 561 } })
         slot(CSCS_MOD, '_issue_move_event', S._issue_move_event)
         slot(CSCS_MOD, 'get_current_commands', S.get_current_commands)
         c.slot = function(n) return rawget(module(FTO_MOD), n) end
      end })
   end
   local c = p38('ours first')
   expect(c.applied and c.line('follow_attack_order: on (a unit under a player attack order takes its target as its own)') and not c.aoc_text
         and c.slot('_find_target') ~= c.F._find_target, 'PATCH 38 ours first: applied, no AOC text (' .. c.desc .. ')')
   c = p38('AOC first (k4)', 'v120_wins.lua')
   expect(c.applied and c.line('; AOC\'s k4 pass-through holds _attack_target (aoc/patches/v120_wins.lua, another bug))')
         and c.slot('_attack_target') == c.aoc and c.slot('_find_target') ~= c.F._find_target,
         'PATCH 38 AOC first: applied, k4 left in _attack_target (' .. c.desc .. ')')
   c = p38('another AOC file in _attack_target', 'v9999_other.lua')
   expect(c.refused('FindTargetObserver is not the ACE 0.9.6.21b one') and c.slot('_find_target') == c.F._find_target, 'PATCH 38: another AOC file: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v120_wins.lua' }) do
      c = p38('switch 0, ' .. (f and 'AOC first' or 'ours first'), f or nil, { ['mods.stonehearth.stonehearth_expanded_follow_attack_order'] = 0 })
      expect(c.off and c.slot('_find_target') == c.F._find_target, 'PATCH 38 switch 0 (' .. c.label .. '): off (' .. c.desc .. ')')
   end
end

-- PATCH 26 needs_materials_marker_ace: AOC's V-1088 copy (v1021_wins.lua) of BuildingMonitor:_update_material_status ------
do
   local MOD, ACE_MOD = 'stonehearth.components.building2.building_monitor', 'stonehearth_ace.monkey_patches.ace_building_monitor'
   local ACE_FILE = 'stonehearth_ace/monkey_patches/ace_building_monitor.lua'
   local function p26(label, file, o)
      o = o or {}
      return case(label, { fix = 'needs_materials_marker_ace', cfg = o.cfg, setup = function(c)
         c.hook = counter()
         local F = span_fns(ACE_FILE, { { '_update_material_status', 3, 27 } })
         c.ace = F._update_material_status
         slot(ACE_MOD, '_update_material_status', o.ace_moved and fn_in(ACE_FILE) or c.ace)   -- ACE's class in its module
         c.aoc = file and aoc_fn(file, c.hook.fn)
         slot(MOD, '_update_material_status', c.aoc or c.ace)                                 -- the mixed-in slot
         c.slot = function() return rawget(module(MOD), '_update_material_status') end
      end })
   end
   local c = p26('ours first')
   expect(c.applied and not c.aoc_text and c.slot() ~= c.ace, 'PATCH 26 ours first: applied (ACE\'s function wrapped), no AOC text (' .. c.desc .. ')')
   c = p26('AOC first (V-1088)', 'v1021_wins.lua')
   local s = c.slot()
   local okc = c.applied and s ~= c.aoc and pcall(s, {})
   expect(okc and c.hook.calls == 1 and c.line('needs_materials_marker_ace: over AOC\'s V-1088 copy of BuildingMonitor:_update_material_status (aoc/patches/v1021_wins.lua, another bug)'),
         'PATCH 26 AOC first: applied over V-1088\'s copy, which still runs under ours (' .. c.desc .. ')')
   c = p26('V-1088, ACE\'s module function not at 3-27', 'v1021_wins.lua', { ace_moved = true })
   expect(c.refused('is not ACE\'s') and c.slot() == c.aoc, 'PATCH 26: V-1088 in the slot, ACE\'s monkey patch not at its span: refused (' .. c.desc .. ')')
   c = p26('another AOC file', 'v9999_other.lua')
   expect(c.refused('is not ACE\'s') and c.slot() == c.aoc, 'PATCH 26: another AOC file: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1021_wins.lua' }) do
      c = p26('switch 0, ' .. (f and 'AOC first' or 'ours first'), f or nil, { cfg = { ['mods.stonehearth_expanded_markers.needs_materials'] = 0 } })
      expect(c.off and c.slot() == (c.aoc or c.ace), 'PATCH 26 switch 0 (' .. c.label .. '): off (' .. c.desc .. ')')
   end
end

-- PATCH 42 restock_wake_on_space: AOC's V-1027 copy (v1021_wins.lua) of _on_storage_removed, which ours only reads ------
do
   local MOD, FILE = 'stonehearth.services.server.inventory.restock_director', 'stonehearth_ace/services/server/inventory/restock_director.lua'
   local function p42(label, over, cfg)
      return case(label, { fix = 'restock_wake_on_space', cfg = cfg, setup = function(c)
         c.F = span_fns(FILE, { { '_mark_ready_to_generate_new_errands', 394, 401 }, { '_on_item_added', 404, 436 },
            { '_on_storage_added', 438, 505 }, { '_on_storage_removed', 507, 527 } })
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         c.aoc = {}
         for k, f in pairs(over or {}) do c.aoc[k] = aoc_fn(f); slot(MOD, k, c.aoc[k]) end
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = p42('ours first')
   expect(c.applied and c.line('restock_wake_on_space: on (a storage that has room again offers the waiting items at once)') and not c.aoc_text
         and c.slot('_on_storage_added') ~= c.F._on_storage_added, 'PATCH 42 ours first: applied, no AOC text (' .. c.desc .. ')')
   c = p42('AOC first (V-1027)', { _on_storage_removed = 'v1021_wins.lua' })
   expect(c.applied and c.line('; AOC\'s V-1027 copy holds _on_storage_removed (aoc/patches/v1021_wins.lua, another bug))')
         and c.slot('_on_storage_removed') == c.aoc._on_storage_removed and c.slot('_on_storage_added') ~= c.F._on_storage_added,
         'PATCH 42 AOC first: applied, V-1027 left in _on_storage_removed (' .. c.desc .. ')')
   c = p42('another AOC file in _on_storage_removed', { _on_storage_removed = 'v9999_other.lua' })
   expect(c.refused('RestockDirector is not the ACE 0.9.6.21b one'), 'PATCH 42: another AOC file: refused (' .. c.desc .. ')')
   c = p42('AOC\'s file in _on_storage_added', { _on_storage_added = 'v1021_wins.lua' })
   expect(c.refused('RestockDirector is not the ACE 0.9.6.21b one'), 'PATCH 42: an AOC function in the slot ours wraps: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1021_wins.lua' }) do
      c = p42('switch 0, ' .. (f and 'AOC first' or 'ours first'), f and { _on_storage_removed = f } or nil, { ['mods.stonehearth.stonehearth_expanded_restock_wake_on_space'] = 0 })
      expect(c.off and c.slot('_on_storage_added') == c.F._on_storage_added, 'PATCH 42 switch 0 (' .. c.label .. '): off (' .. c.desc .. ')')
   end
end

-- PATCH 115 restock_rescan_ace: AOC's V-852 / V-275 / V-564 pass-throughs over stop_thinking / _try_take_errand ----------
do
   local MOD, FILE = 'stonehearth.ai.actions.execute_restock_errand_action', 'stonehearth_ace/ai/actions/execute_restock_errand_action.lua'
   local function p115(label, over, cfg)
      return case(label, { fix = 'restock_rescan_ace', cfg = cfg, setup = function(c)
         c.F = span_fns(FILE, { { 'start_thinking', 47, 77 }, { '_try_take_errand', 79, 142 }, { 'stop_thinking', 156, 176 } })
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         c.aoc, c.hooks = {}, {}
         for k, f in pairs(over or {}) do
            c.hooks[k] = counter()
            c.aoc[k] = aoc_fn(f, c.hooks[k].fn)
            slot(MOD, k, c.aoc[k])
         end
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = p115('ours first')
   expect(c.applied and c.line('restock_rescan_ace: on (') and not c.aoc_text and c.slot('start_thinking') ~= c.F.start_thinking
         and c.slot('stop_thinking') ~= c.F.stop_thinking, 'PATCH 115 ours first: applied, no AOC text (' .. c.desc .. ')')
   local AOC_FIRST = {
      { 'V-852 on both', { stop_thinking = 'v852_restockfailfast.lua', _try_take_errand = 'v852_restockfailfast.lua' },
        '(stop_thinking: v852_restockfailfast.lua, _try_take_errand: v852_restockfailfast.lua)' },
      { 'V-852 stop, V-275 take', { stop_thinking = 'v852_restockfailfast.lua', _try_take_errand = 'v275_errand.lua' },
        '(stop_thinking: v852_restockfailfast.lua, _try_take_errand: v275_errand.lua)' },
      { 'V-852 stop, V-564 over the take', { stop_thinking = 'v852_restockfailfast.lua', _try_take_errand = 'v564_nearcap.lua' },
        '(stop_thinking: v852_restockfailfast.lua, _try_take_errand: v564_nearcap.lua)' },
      { 'V-275 on both', { stop_thinking = 'v275_errand.lua', _try_take_errand = 'v275_errand.lua' },
        '(stop_thinking: v275_errand.lua, _try_take_errand: v275_errand.lua)' },
      { 'take only (V-275)', { _try_take_errand = 'v275_errand.lua' }, '(_try_take_errand: v275_errand.lua)' },
   }
   for _, a in ipairs(AOC_FIRST) do
      c = p115('AOC first, ' .. a[1], a[2])
      local okc = true
      if c.aoc.stop_thinking then okc = pcall(c.slot('stop_thinking'), {}) and c.hooks.stop_thinking.calls == 1 end
      expect(c.applied and okc and c.line('; over AOC\'s pass-throughs of other bugs ' .. a[3] .. ')')
            and (c.aoc._try_take_errand == nil or c.slot('_try_take_errand') == c.aoc._try_take_errand),
            'PATCH 115 AOC first (' .. a[1] .. '): applied over AOC\'s pass-throughs, which still run under ours (' .. c.desc .. ')')
   end
   for _, r in ipairs({ { 'another AOC file in _try_take_errand', { _try_take_errand = 'v9999_other.lua' } },
                        { 'V-564 in stop_thinking', { stop_thinking = 'v564_nearcap.lua' } },
                        { 'an AOC file in start_thinking', { start_thinking = 'v852_restockfailfast.lua' } } }) do
      c = p115(r[1], r[2])
      expect(c.refused('(AOC\'s V-852 / V-275 / V-564 pass-throughs accepted)') and c.slot('start_thinking') == (c.aoc.start_thinking or c.F.start_thinking),
            'PATCH 115: ' .. r[1] .. ': refused (' .. c.desc .. ')')
   end
   for _, f in ipairs({ false, 'v852_restockfailfast.lua' }) do
      c = p115('switch 0, ' .. (f and 'AOC first' or 'ours first'), f and { stop_thinking = f, _try_take_errand = f } or nil,
            { ['mods.stonehearth.stonehearth_expanded_restock_rescan_ace'] = 0 })
      expect(c.off and c.slot('start_thinking') == c.F.start_thinking and c.slot('stop_thinking') == (c.aoc.stop_thinking or c.F.stop_thinking),
            'PATCH 115 switch 0 (' .. c.label .. '): off (' .. c.desc .. ')')
   end
end

-- PATCH 122 sleep_alarm_sweep_ace: with AOC installed ours stands down in either order (aoc-best-of-3: AOC's V-1420, the
-- better fix of this leak, shares one alarm per bedtime); without AOC it applies ------------------------------------------
do
   local MOD, FILE = 'stonehearth.ai.actions.sleeping.goto_sleep_action', 'stonehearth_ace/ai/actions/sleeping/goto_sleep_action.lua'
   local CS_MOD, CS_FILE = 'stonehearth.services.server.calendar.calendar_service', 'stonehearth/services/server/calendar/calendar_service.lua'
   local function p122(label, over, o)
      o = o or {}
      return case(label, { fix = 'sleep_alarm_sweep_ace', cfg = o.cfg, no_aoc = o.no_aoc, setup = function(c)
         c.F = span_fns(FILE, { { 'start_thinking', 16, 44 }, { 'stop_thinking', 46, 67 } })
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         local S = span_fns(CS_FILE, { { '_queue_alarm', 428, 435 }, { '_fire_alarms', 445, 461 }, { '_reset_all_alarms', 463, 472 } })
         for k, v in pairs(S) do slot(CS_MOD, k, v) end
         c.aoc = {}
         for k, f in pairs(over or {}) do c.aoc[k] = aoc_fn(f); slot(MOD, k, c.aoc[k]) end
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local STOOD = 'AOC is installed (AOC\'s V-1420 fix of this bug is the one used)'
   local c = p122('no AOC', nil, { no_aoc = true })
   expect(c.applied and c.line('sleep_alarm_sweep_ace: on (dead go-to-sleep alarms are swept out of the calendar now and then)') and not c.aoc_text
         and c.slot('start_thinking') == c.F.start_thinking and c.slot('stop_thinking') ~= c.F.stop_thinking,
         'PATCH 122 without AOC: applied, ACE\'s start_thinking kept, stop_thinking wrapped (' .. c.desc .. ')')
   c = p122('AOC installed, ours first (ACE\'s functions in the slots)')
   local wl = watch_lines()
   expect(c.refused(STOOD) and c.slot('start_thinking') == c.F.start_thinking and c.slot('stop_thinking') == c.F.stop_thinking
         and wl:find('sleep_alarm_sweep_ace: WARNING: AOC\'s V-1420 fix does not hold GoToSleep:start_thinking', 1, true) ~= nil,
         'PATCH 122 AOC installed, ours first: stands down, ACE\'s slots left for V-1420\'s pin; the check warns while V-1420 is not there (' .. c.desc .. ' / ' .. wl .. ')')
   c = p122('AOC first (V-1420)', { start_thinking = 'v1420_sleep_alarms.lua' })
   wl = watch_lines()
   expect(c.refused(STOOD) and c.slot('start_thinking') == c.aoc.start_thinking and c.slot('stop_thinking') == c.F.stop_thinking
         and wl:find('sleep_alarm_sweep_ace: AOC\'s V-1420 fix holds GoToSleep:start_thinking (aoc/patches/v1420_sleep_alarms.lua)', 1, true) ~= nil,
         'PATCH 122 AOC first: stands down, V-1420 left in start_thinking (' .. c.desc .. ' / ' .. wl .. ')')
   c = p122('AOC installed, another AOC file in start_thinking', { start_thinking = 'v9999_other.lua' })
   wl = watch_lines()
   expect(c.refused(STOOD) and wl:find('sleep_alarm_sweep_ace: GoToSleep:start_thinking is held by another AOC patch (aoc/patches/v9999_other.lua', 1, true) ~= nil,
         'PATCH 122 AOC installed, another AOC file: stands down, the check names it (' .. c.desc .. ' / ' .. wl .. ')')
   c = p122('no AOC, start_thinking not ACE\'s', { start_thinking = 'v9999_other.lua' }, { no_aoc = true })
   expect(c.refused('GoToSleep start_thinking / stop_thinking are not the ACE'), 'PATCH 122 without AOC, a foreign start_thinking: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1420_sleep_alarms.lua' }) do
      c = p122('switch 0, ' .. (f and 'AOC first' or 'ours first'), f and { start_thinking = f } or nil,
            { cfg = { ['mods.stonehearth.stonehearth_expanded_sleep_alarm_sweep_ace'] = 0 } })
      expect(c.off and c.slot('start_thinking') == (c.aoc.start_thinking or c.F.start_thinking) and c.slot('stop_thinking') == c.F.stop_thinking
            and watch_lines() == '', 'PATCH 122 switch 0 (' .. c.label .. '): off, nothing registered for the check (' .. c.desc .. ')')
   end
end

-- PATCH 2 shop_stock_lookup, 48 cistern_roof_recheck, 70 jungle_day_repeat: with AOC installed ours stands down in either
-- order (aoc-best-of-3: AOC's V-355 / V-368 / V-369 are the better fixes); the first game loop names AOC's fix in the slot
do
   local ROWS = {
      { fix = 'shop_stock_lookup', id = 'V-355 (with V-1132 / V-648)', mod = 'stonehearth.services.server.shop.shop',
        name = '_item_matches_inventory_spec', slot = 'Shop:_item_matches_inventory_spec', file = 'v355_shop_uri.lua' },
      { fix = 'cistern_roof_recheck', id = 'V-368', mod = 'stonehearth_ace.components.water_tools.water_sponge_component',
        name = '_startup', slot = 'WaterSpongeComponent:_startup', file = 'v368_cistern.lua',
        off = { ['mods.stonehearth.stonehearth_expanded_cistern_roof_recheck'] = 0 } },
      { fix = 'jungle_day_repeat', id = 'V-369', mod = 'stonehearth.components.buffs.buff', name = '_create_script_controller',
        slot = 'Buff:_create_script_controller (its Jungle Day takeover)', file = 'v369_sproutingowner.lua',
        off = { ['mods.stonehearth_expanded_bugfix.jungle_day_repeat'] = false } },
      -- (runner 8, 2026-12-05: PATCH 161 stands down for V-203, which carries V-1051 with V-1474)
      { fix = 'builder_material_rerate', id = 'V-1051 (inside V-203, with V-1474)', mod = 'stonehearth_ace.ai.actions.fabrication.collect_building_material',
        name = 'start_thinking', slot = 'CollectBuildingMaterial:start_thinking', file = 'v203_material.lua',
        off = { ['mods.stonehearth.stonehearth_expanded_builder_material_rerate'] = 0 } },
   }
   for _, r in ipairs(ROWS) do
      local function row(label, file, cfg)
         return case(label, { fix = r.fix, cfg = cfg, setup = function(c)
            c.game = module(r.mod)[r.name]
            c.aoc = file and aoc_fn(file)
            if c.aoc then slot(r.mod, r.name, c.aoc) end
            c.slot = function() return module(r.mod)[r.name] end
         end })
      end
      local stood = 'AOC is installed (AOC\'s ' .. r.id .. ' fix of this bug is the one used)'
      local c = row('AOC installed, ours first')
      local wl = watch_lines()
      expect(c.refused(stood) and c.slot() == c.game and wl:find(r.fix .. ': WARNING: AOC\'s ' .. r.id .. ' fix does not hold ' .. r.slot, 1, true) ~= nil,
            r.fix .. ' AOC installed, ours first: stands down, the slot left, the check warns (' .. c.desc .. ' / ' .. wl .. ')')
      c = row('AOC first', r.file)
      wl = watch_lines()
      expect(c.refused(stood) and c.slot() == c.aoc and wl:find(r.fix .. ': AOC\'s ' .. r.id .. ' fix holds ' .. r.slot .. ' (aoc/patches/' .. r.file .. ')', 1, true) ~= nil,
            r.fix .. ' AOC first: stands down, AOC\'s fix holds the slot (' .. c.desc .. ' / ' .. wl .. ')')
      if r.off then
         c = row('switch 0', r.file, r.off)
         expect(c.off and watch_lines() == '', r.fix .. ' switch 0 with AOC: off, nothing for the check (' .. c.desc .. ')')
      end
   end
end

-- PATCH 3 canonical_path_cache: with AOC the cache goes in at the first game loop (AOC's V-355 pins ACE's converter) ------
do
   local function p3(label, o)
      o = o or {}
      return case(label, { fix = 'canonical_path_cache', no_aoc = o.no_aoc, setup = function(c)
         c.calls = 0
         c.conv = function(uri) c.calls = c.calls + 1; return uri and ('/' .. uri) or nil end
         radiant.resources.convert_to_canonical_path = c.conv
         c.loops = #W.loop
      end })
   end
   local c = p3('AOC installed')
   local before_loop = radiant.resources.convert_to_canonical_path == c.conv and #W.loop == c.loops + 1
   for i = c.loops + 1, #W.loop do W.loop[i]() end
   local last = W.log[#W.log] or ''
   local conv = radiant.resources.convert_to_canonical_path
   local a, b = conv('x:y'), conv('x:y')
   expect(c.applied and before_loop and c.line('canonical_path_cache: on (AOC is installed: the cache goes in at the first game loop, after AOC\'s V-355 pinned ACE\'s converter)')
         and conv ~= c.conv and a == '/x:y' and b == a and c.calls == 1
         and last:find('canonical_path_cache: with AOC: the cache went in at the first game loop, after AOC\'s install', 1, true) ~= nil,
         'PATCH 3 with AOC: ACE\'s converter left for V-355\'s pin until the first game loop, then cached (' .. c.desc .. ' / ' .. last .. ')')
   c = p3('no AOC', { no_aoc = true })
   conv = radiant.resources.convert_to_canonical_path
   a, b = conv('x:y'), conv('x:y')
   expect(c.applied and #W.loop == c.loops and conv ~= c.conv and a == '/x:y' and b == a and c.calls == 1 and not c.aoc_text,
         'PATCH 3 without AOC: cached at once, no first-game-loop step (' .. c.desc .. ')')
end

-- PATCH 155 pasture_type_old_animals: AOC first, ours takes both slots back from AOC's V-1395 (its twin) ------------------
do
   local MOD, ACE_MOD = 'stonehearth.components.shepherd_pasture.shepherd_pasture_component', 'stonehearth_ace.monkey_patches.ace_shepherd_pasture_component'
   local FILE = 'stonehearth_ace/monkey_patches/ace_shepherd_pasture_component.lua'
   local function p155(label, over, o)
      o = o or {}
      return case(label, { fix = 'pasture_type_old_animals', cfg = o.cfg, setup = function(c)
         c.F, c.H = span_fns(FILE, { { 'set_pasture_type_command', 165, 178 }, { '_release_existing_animals', 779, 819 } })
         -- ACE's class in its monkey-patch module, and the mixed-in slots
         slot(ACE_MOD, 'set_pasture_type_command', c.F.set_pasture_type_command)
         slot(ACE_MOD, '_release_existing_animals', o.ace_moved and fn_in(FILE) or c.F._release_existing_animals)
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         c.hooks, c.aoc = {}, {}
         for k, f in pairs(over or {}) do
            c.hooks[k] = counter()
            c.aoc[k] = aoc_fn(f, c.hooks[k].fn)
            slot(MOD, k, c.aoc[k])
         end
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   -- the setter in the slot calls ACE's setter with the old type noted, never AOC's
   local function setter_ok(c)
      local seen
      c.H.set_pasture_type_command = function(self) seen = self._stonehearth_expanded_release_from; return 'done' end
      local self = { _sv = { pasture_type = 'sheep' } }
      local ok, r = pcall(c.slot('set_pasture_type_command'), self, {}, {}, 'chicken')
      return ok and r == 'done' and type(seen) == 'table' and seen.type == 'sheep' and self._stonehearth_expanded_release_from == nil
            and (c.hooks.set_pasture_type_command == nil or c.hooks.set_pasture_type_command.calls == 0)
   end
   local c = p155('ours first')
   expect(c.applied and c.line('pasture_type_old_animals: on (a pasture\'s old animals move only to other pastures of their own type)') and not c.aoc_text
         and c.slot('_release_existing_animals') ~= c.F._release_existing_animals and c.slot('set_pasture_type_command') ~= c.F.set_pasture_type_command
         and setter_ok(c), 'PATCH 155 ours first: applied over ACE\'s, no AOC text (V-1395\'s pins then refuse) (' .. c.desc .. ')')
   local BOTH = { set_pasture_type_command = 'v1395_pastureretype.lua', _release_existing_animals = 'v1395_pastureretype.lua' }
   c = p155('AOC first (V-1395)', BOTH)
   local rel = c.slot('_release_existing_animals')
   expect(c.applied and c.line('; AOC loaded first: ours took set_pasture_type_command / _release_existing_animals, AOC\'s V-1395 there is off)')
         and rel ~= c.aoc._release_existing_animals and rel ~= c.F._release_existing_animals
         and c.slot('set_pasture_type_command') ~= c.aoc.set_pasture_type_command and setter_ok(c),
         'PATCH 155 AOC first: applied, both slots taken from V-1395, our setter goes around ACE\'s own (' .. c.desc .. ')')
   if c.applied then   -- our release copy runs, V-1395's release is not called
      local self = { _sv = { tracked_critters = {}, pasture_type = 'sheep' }, _entity = { get_player_id = function() return 'player_1' end },
                     __saved_variables = { mark_changed = noop }, get_pasture_type = function() return 'sheep' end }
      local okr, err = pcall(rel, self)
      expect(okr and c.hooks._release_existing_animals.calls == 0, 'PATCH 155 AOC first: our _release_existing_animals runs, not V-1395\'s (' .. tostring(err) .. ')')
   end
   for _, k in ipairs({ 'set_pasture_type_command', '_release_existing_animals' }) do
      c = p155('V-1395 in ' .. k .. ' only', { [k] = 'v1395_pastureretype.lua' })
      expect(c.refused('AOC\'s V-1395 holds only one of') and c.slot(k) == c.aoc[k], 'PATCH 155: V-1395 in one slot only: refused (' .. c.desc .. ')')
   end
   c = p155('V-1395, ACE\'s module release not at 779-819', BOTH, { ace_moved = true })
   expect(c.refused('ACE\'s monkey patch is not ACE 0.9.6.22-0.9.6.22c\'s') and c.slot('set_pasture_type_command') == c.aoc.set_pasture_type_command,
         'PATCH 155: V-1395 but ACE\'s monkey patch not at its span: refused (' .. c.desc .. ')')
   c = p155('another AOC file in both', { set_pasture_type_command = 'v9999_other.lua', _release_existing_animals = 'v9999_other.lua' })
   expect(c.refused('are not ACE 0.9.6.22-0.9.6.22c\'s'), 'PATCH 155: another AOC file: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, true }) do
      c = p155('switch 0, ' .. (f and 'AOC first' or 'ours first'), f and BOTH or nil, { cfg = { ['mods.stonehearth.stonehearth_expanded_pasture_type_old_animals'] = 0 } })
      expect(c.off and c.slot('set_pasture_type_command') == (c.aoc.set_pasture_type_command or c.F.set_pasture_type_command)
            and c.slot('_release_existing_animals') == (c.aoc._release_existing_animals or c.F._release_existing_animals),
            'PATCH 155 switch 0 (' .. c.label .. '): off, slots unchanged (AOC\'s V-1395 kept) (' .. c.desc .. ')')
   end
end

-- markers needs_materials, Town part: AOC's V-442 (v442_nomaterial.lua) pass-through over _check_inventory_has_building_material
do
   local TOWN_MOD, TOWN_FILE = 'stonehearth.services.server.town.town', 'stonehearth/services/server/town/town.lua'
   local MON_MOD, MON_FILE = 'stonehearth.components.building2.building_monitor', 'stonehearth/components/building2/building_monitor.lua'
   local function mk(label, file, o)
      o = o or {}
      return case(label, { markers = true, fix = 'needs_materials', cfg = o.cfg, setup = function(c)
         c.F = span_fns(TOWN_FILE, { { '_update_build_mode_for_entity', 1182, 1210 }, { '_update_build_tasks', 1213, 1217 },
            { '_start_new_build_tasks', 1283, 1321 }, { '_check_inventory_has_building_material', 1323, 1390 },
            { 'set_requested_build_task', 1397, 1411 } })
         for k, v in pairs(c.F) do slot(TOWN_MOD, k, v) end
         if o.sibling_moved then slot(TOWN_MOD, 'set_requested_build_task', fn_in(TOWN_FILE)) end
         c.hook = counter()
         c.aoc = file and aoc_fn(file, c.hook.fn)
         if c.aoc then slot(TOWN_MOD, '_check_inventory_has_building_material', c.aoc) end
         local M = span_fns(MON_FILE, { { '_update_material_status', 144, 164 } })
         slot(MON_MOD, '_update_material_status', M._update_material_status)
         c.slot = function() return rawget(module(TOWN_MOD), '_check_inventory_has_building_material') end
      end })
   end
   local c = mk('ours first')
   expect(c.applied and c.line('needs_materials: hammer sign for building_monitor, town') and not c.aoc_text
         and c.slot() ~= c.F._check_inventory_has_building_material, 'markers Town ours first: applied, no AOC text (' .. c.desc .. ')')
   c = mk('AOC first (V-442)', 'v442_nomaterial.lua')
   local s = c.slot()
   local okc = c.applied and s ~= c.aoc and pcall(s, {})
   expect(okc and c.hook.calls == 1 and c.line('needs_materials: hammer sign for building_monitor, town (over AOC\'s V-442 pass-through, aoc/patches/v442_nomaterial.lua)'),
         'markers Town AOC first: wrapped over V-442, which still runs under ours (' .. c.desc .. ')')
   c = mk('V-442, set_requested_build_task not stock', 'v442_nomaterial.lua', { sibling_moved = true })
   expect(c.applied and c.line('left as stock: town (not the stock _check_inventory_has_building_material') and c.slot() == c.aoc,
         'markers Town: V-442 but a sibling not stock: town left (' .. c.desc .. ')')
   c = mk('another AOC file', 'v9999_other.lua')
   expect(c.applied and c.line('left as stock: town (not the stock') and c.slot() == c.aoc, 'markers Town: another AOC file: town left (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v442_nomaterial.lua' }) do
      c = mk('switch 0, ' .. (f and 'AOC first' or 'ours first'), f or nil, { cfg = { ['mods.stonehearth_expanded_markers.needs_materials'] = 0 } })
      expect(c.off and c.slot() == (c.aoc or c.F._check_inventory_has_building_material), 'markers switch 0 (' .. c.label .. '): off (' .. c.desc .. ')')
   end
end

-- PATCH 4 fabricate_chunk_once: AOC kept (V-451's copy carries V-1138 = this bug with V-915 / V-921 / V-910) ---------------
do
   local FAB_KEY, FAB_FILE = 'stonehearth.ai.actions.fabrication.fabricate_chunk_action', 'stonehearth_ace/ai/actions/fabrication/fabricate_chunk_action.lua'
   local function p4(label, aoc_file, o)
      o = o or {}
      return case(label, { fix = o.fix or 'fabricate_chunk_once', cfg = o.cfg, no_aoc = o.no_aoc, setup = function(c)
         local F = span_fns(FAB_FILE, { { 'start_thinking', 14, 35 }, { '_start_item_finder', 37, 100 } })
         c.sif = aoc_file and aoc_fn(aoc_file) or F._start_item_finder
         c.cls = { name = 'fabricate chunk', start_thinking = F.start_thinking, _start_item_finder = c.sif }
         local factory = { _base_action = c.cls }
         W.mods[FAB_KEY] = factory
         W.mods['stonehearth:actions:fabricate_chunk'] = factory
         if o.fix then   -- a patch that needs PATCH 4: PATCH 4 first, as in ORDER
            c.p4 = { pcall(rawget(_G, 'stonehearth_expanded_ace')._fixes.fabricate_chunk_once) }
         end
      end })
   end
   local c = p4('AOC installed, ours first (ACE\'s function in the slot)')
   local wl = watch_lines()
   expect(c.refused('AOC is installed (AOC\'s V-1138 (inside V-451, with V-915 / V-921 / V-910) fix of this bug is the one used)')
         and c.cls._start_item_finder == c.sif and not c.cls._stonehearth_expanded_patched
         and wl:find('fabricate_chunk_once: WARNING: AOC\'s V-1138', 1, true) ~= nil,
         'PATCH 4 AOC installed, ours first: stands down, ACE\'s function left for V-451, the check warns while V-451 is not there (' .. c.desc .. ' / ' .. wl .. ')')
   c = p4('AOC first (V-451 in the slot)', 'v451_fix.lua')
   wl = watch_lines()
   expect(c.refused('AOC is installed') and c.cls._start_item_finder == c.sif
         and wl:find('fabricate_chunk_once: AOC\'s V-1138 (inside V-451, with V-915 / V-921 / V-910) fix holds FabricateChunk:_start_item_finder (aoc/patches/v451_fix.lua)', 1, true) ~= nil,
         'PATCH 4 AOC first: stands down, V-451 holds the slot (' .. c.desc .. ' / ' .. wl .. ')')
   c = p4('no AOC', nil, { no_aoc = true })
   expect(c.applied and c.cls._start_item_finder ~= c.sif and c.cls._stonehearth_expanded_patched and not c.aoc_text,
         'PATCH 4 without AOC: applied (' .. c.desc .. ')')
   c = p4('PATCH 52 with AOC', nil, { fix = 'fabricate_failsafe_wait' })
   expect(c.refused('needs fabricate_chunk_once (PATCH 4), which is not applied'), 'PATCH 52 with AOC: off with PATCH 4 (' .. c.desc .. ')')
   c = p4('PATCH 52 without AOC', nil, { fix = 'fabricate_failsafe_wait', no_aoc = true })
   expect(c.ok and c.p4[1] and c.p4[2] == nil and not (type(c.res) == 'string' and c.res:find('needs fabricate_chunk_once', 1, true)),
         'PATCH 52 without AOC: PATCH 4 there, not refused for it (' .. c.desc .. ')')
end

-- PATCH 6 building_cost_cache: with AOC the cached getter goes in at the first game loop (AOC's V-203 pins ACE's getter) ---
do
   local B_KEY, B_FILE = 'stonehearth.components.building2.building', 'stonehearth_ace/monkey_patches/ace_building.lua'
   local WRITERS = { 'register_material_to_be_banked', 'unregister_material_to_be_banked', 'try_bank_resource', '_calculate_remaining_resource_cost' }
   local function p6(label, o)
      o = o or {}
      return case(label, { fix = 'building_cost_cache', cfg = o.cfg, no_aoc = o.no_aoc, setup = function(c)
         c.F = span_fns(B_FILE, { { 'get_remaining_resource_cost', 123, 149 }, { 'register_material_to_be_banked', 151, 169 },
            { 'unregister_material_to_be_banked', 171, 178 }, { 'try_bank_resource', 180, 224 }, { '_calculate_remaining_resource_cost', 300, 313 } })
         for k, v in pairs(c.F) do slot(B_KEY, k, v) end
         c.loops = #W.loop
         c.slot = function(n) return rawget(module(B_KEY), n) end
      end })
   end
   local function run_loops(c) for i = c.loops + 1, #W.loop do W.loop[i]() end end
   local function writers_wrapped(c)
      for _, n in ipairs(WRITERS) do if c.slot(n) == c.F[n] then return false end end
      return true
   end
   local function answers(getter)   -- the cached getter on a building with 5 wood still needed and nothing registered
      local ok, r = pcall(getter, { _sv = { resource_cost = { wood = 5 } }, _registered_materials_to_be_banked = {} }, nil)
      return ok and type(r) == 'table' and r.wood == 5
   end
   local c = p6('AOC installed (either order: V-203 reads ACE\'s getter, never replaces it)')
   local before_loop = c.slot('get_remaining_resource_cost') == c.F.get_remaining_resource_cost and #W.loop == c.loops + 1
   run_loops(c)
   local last = W.log[#W.log] or ''
   local g = c.slot('get_remaining_resource_cost')
   expect(c.applied and before_loop and writers_wrapped(c) and g ~= c.F.get_remaining_resource_cost and answers(g)
         and c.line('building_cost_cache: with AOC: the cached getter went in at the first game loop') == nil
         and last:find('building_cost_cache: with AOC: the cached getter went in at the first game loop, after AOC\'s install', 1, true) ~= nil,
         'PATCH 6 with AOC: writers at once, ACE\'s getter left for V-203\'s pin until the first game loop, then ours (' .. c.desc .. ' / ' .. last .. ')')
   c = p6('AOC installed, getter replaced before the first game loop')
   local other = fn_in('mods/some_mod/building_patch.lua')
   slot(B_KEY, 'get_remaining_resource_cost', other)
   run_loops(c)
   last = W.log[#W.log] or ''
   expect(c.applied and c.slot('get_remaining_resource_cost') == other
         and last:find('building_cost_cache: with AOC: NOT applied at the first game loop (Building:get_remaining_resource_cost is no longer ACE\'s', 1, true) ~= nil,
         'PATCH 6 with AOC: a getter that is not ACE\'s at the first game loop is left (' .. c.desc .. ' / ' .. last .. ')')
   c = p6('no AOC', { no_aoc = true })
   g = c.slot('get_remaining_resource_cost')
   expect(c.applied and #W.loop == c.loops and g ~= c.F.get_remaining_resource_cost and answers(g) and writers_wrapped(c) and not c.aoc_text,
         'PATCH 6 without AOC: all at once, no first-game-loop step (' .. c.desc .. ')')
   c = p6('switch 0 with AOC', { cfg = { ['mods.stonehearth.stonehearth_expanded_building_cost_cache'] = 0 } })
   expect(c.refused('switched off (mods.stonehearth.stonehearth_expanded_building_cost_cache = 0') and #W.loop == c.loops and c.slot('get_remaining_resource_cost') == c.F.get_remaining_resource_cost and not writers_wrapped(c),
         'PATCH 6 switch 0 with AOC: off, nothing replaced, nothing for the first game loop (' .. c.desc .. ')')
   -- AOC loaded first (aoc-best-of-3): AOC's V-908 (try_bank_resource) and V-679 (unregister_material_to_be_banked) are
   -- pass-throughs of other bugs over ACE's writers; ours goes over them, they still run under ours (once per call), and
   -- PATCH 195 / 194 look under our writer (195 stands down for V-679, its twin; 194 does not take V-908's slot)
   local function p6_over(label, over, o)
      o = o or {}
      return case(label, { fix = 'building_cost_cache', no_aoc = o.no_aoc, setup = function(c)
         c.F, c.H = span_fns(B_FILE, { { 'get_remaining_resource_cost', 123, 149 }, { 'register_material_to_be_banked', 151, 169 },
            { 'unregister_material_to_be_banked', 171, 178 }, { 'try_bank_resource', 180, 224 }, { '_calculate_remaining_resource_cost', 300, 313 } })
         for k, v in pairs(c.F) do slot(B_KEY, k, v) end
         c.aoc, c.hooks, c.ace_calls = {}, {}, {}
         for k, f in pairs(over) do
            local h = counter()
            c.hooks[k] = h
            c.aoc[k] = aoc_fn(f, function(...) h.fn(); return c.F[k](...) end)   -- calls the function under it once
            slot(B_KEY, k, c.aoc[k])
         end
         for _, k in ipairs(WRITERS) do c.H[k] = function() c.ace_calls[k] = (c.ace_calls[k] or 0) + 1; return k end end
         c.loops = #W.loop
         c.slot = function(n) return rawget(module(B_KEY), n) end
      end })
   end
   local OVER = { try_bank_resource = 'v908_bankreturn.lua', unregister_material_to_be_banked = 'v679_release_signal.lua' }
   c = p6_over('AOC first (V-908, V-679 in the writer slots)', OVER)
   local ace = rawget(_G, 'stonehearth_expanded_ace')
   local under = ace._building_cost_under or {}
   local calls_ok = c.applied
   for k in pairs(OVER) do
      local self = { _stonehearth_expanded_cost_cache = {} }
      local okw, r = pcall(c.slot(k), self, 1)
      calls_ok = calls_ok and okw and r == k and c.hooks[k].calls == 1 and c.ace_calls[k] == 1 and self._stonehearth_expanded_cost_cache == nil
            and c.slot(k) ~= c.aoc[k] and c.slot(k) == ace._building_cost_writers[k] and under[k] == c.aoc[k]
   end
   expect(calls_ok and writers_wrapped(c) and under.register_material_to_be_banked == c.F.register_material_to_be_banked
         and c.line('building_cost_cache: on (AOC loaded first: the cache\'s writer wrappers go over AOC\'s pass-throughs of other bugs: ')
         and c.line('unregister_material_to_be_banked (aoc/patches/v679_release_signal.lua)') and c.line('try_bank_resource (aoc/patches/v908_bankreturn.lua)'),
         'PATCH 6 AOC first: applied over V-908 / V-679, each runs once under ours with ACE\'s under it, the cache dropped (' .. c.desc .. ')')
   run_loops(c)
   g = c.slot('get_remaining_resource_cost')
   expect(g ~= c.F.get_remaining_resource_cost and answers(g), 'PATCH 6 AOC first: the cached getter goes in at the first game loop (' .. c.desc .. ')')
   local ok195, r195 = pcall(ace._fixes.material_release_costs_changed)
   expect(ok195 and r195 == 'AOC\'s V-679 fix holds Building:unregister_material_to_be_banked (aoc/patches/v679_release_signal.lua)'
         and c.slot('unregister_material_to_be_banked') == (ace._building_cost_writers or {}).unregister_material_to_be_banked,
         'PATCH 195 after PATCH 6 over V-679: stands down for V-679, seen under our writer (' .. tostring(r195) .. ')')
   slot('stonehearth_ace:actions:fabrication:drop_off_building_material', 'run',
         span_fns('stonehearth_ace/ai/actions/fabrication/drop_off_building_material.lua', { { 'run', 11, 29 } }).run)
   local ok194, r194 = pcall(ace._fixes.drop_off_bank_after_putdown)
   expect(ok194 and type(r194) == 'string' and r194:find('Building:try_bank_resource is not the ACE', 1, true) ~= nil,
         'PATCH 194 after PATCH 6 over V-908: refused (our writer sits over AOC\'s, not ACE\'s) (' .. tostring(r194) .. ')')
   c = p6_over('AOC first (V-908 only)', { try_bank_resource = 'v908_bankreturn.lua' })
   ok195, r195 = pcall(rawget(_G, 'stonehearth_expanded_ace')._fixes.material_release_costs_changed)
   expect(c.applied and c.line('try_bank_resource (aoc/patches/v908_bankreturn.lua))') and ok195 and r195 == nil,
         'PATCH 6 over V-908 only: applied; PATCH 195 then goes over our writer of ACE\'s unregister (' .. c.desc .. ' / ' .. tostring(r195) .. ')')
   c = p6_over('AOC first (V-908\'s census)', { try_bank_resource = 'v908_census.lua' })
   expect(c.applied and c.line('try_bank_resource (aoc/patches/v908_census.lua))'), 'PATCH 6 over V-908\'s census: applied (' .. c.desc .. ')')
   for _, r in ipairs({ { 'another AOC file in try_bank_resource', { try_bank_resource = 'v9999_other.lua' } },
                        { 'V-908 in register_material_to_be_banked', { register_material_to_be_banked = 'v908_bankreturn.lua' } },
                        { 'V-679 in try_bank_resource', { try_bank_resource = 'v679_release_signal.lua' } } }) do
      c = p6_over(r[1], r[2])
      expect(c.refused('(ace_building.lua:123-149, 151-224, 300-313; AOC\'s V-908 / V-679 pass-throughs accepted)') and not writers_wrapped(c)
            and #W.loop == c.loops, 'PATCH 6: ' .. r[1] .. ': refused, nothing replaced (' .. c.desc .. ')')
   end
   c = p6_over('no AOC, V-908\'s file in try_bank_resource', { try_bank_resource = 'v908_bankreturn.lua' }, { no_aoc = true })
   expect(c.refused('(ace_building.lua:123-149, 151-224, 300-313)') and not writers_wrapped(c), 'PATCH 6 without AOC: an AOC-named function is not accepted (' .. c.desc .. ')')
end

if fails > 0 then
   print(string.format('FAILED: %d of %d checks', fails, checks))
   os.exit(1)
end
print(string.format('PASS (%d checks: PATCH 21 / 23 / 26 / 38 / 42 / 115 / 155 and the markers Town part, ours first, AOC first, refused, switch 0; PATCH 2 / 4 / 48 / 70 / 122 kept for AOC; PATCH 3 / 6 with AOC)', checks))

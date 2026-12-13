-- Offline test for best-of step (a), the ACE file and the markers (our notes): with the other mod,
-- ours runs in either load order where the other mod's function in a slot we read or wrap is a pass-through of ANOTHER bug (PATCH 6,
-- 21, 23, 26, 38, 42, 115, markers Town), or where ours takes the slot back from the other mod's twin of the same bug (PATCH 155).
-- The mod files are loaded on a permissive world (any class a fix asks for is a table whose functions come from a chunk
-- named like the game's file). The slot functions under test are stand-ins of our own: one-line functions at the exact
-- line spans of the ACE / stock functions (a chunk named like that file, padded with empty lines), or defined in a chunk
-- named like the other mod's patch file (not the other mod's code: only the path is read).
-- Per row:
--  ours first  the ACE / stock function in the slot: applied, no other mod text; where the other mod pins that slot by span, ours replaced it
--  the other mod first   the other mod's file of the other bug (or the twin) in the slot: applied, with the "over the other mod's ..." / "took" text;
--              ours wraps the other mod's pass-through (it still runs under ours), or ours holds the slot (the other mod's twin no longer runs)
--  refused     another file of the other mod in the slot, or a sibling / ACE module function not at its span: NOT applied
--  switch 0    off, in both orders, and the slot is left as it was
-- the other mod kept (its fix of the same bug is the better one, or ours would knock out the other mod fixes of OTHER bugs): with the other mod
-- installed ours stands down in either order; the first-game-loop check names the other mod's fix when it holds the slot, else
-- WARNING; without the other mod ours applies:
-- PATCH 48 (D.0, 2026-12-12: a roof change noticed at the change, like the other mod's fix): the other mod first, ACE's
--  WaterSpongeComponent:_startup (read when our file loaded) goes back in place of the twin's; ours first nothing to take.
-- PATCH 122 (D.0, 2026-12-12: one shared alarm per bedtime like the other mod's fix): with the other mod installed ours goes in at the
--  first game loop (after the other mod's install, whose reads GoToSleep:start_thinking's file), over ACE's function or over
--  's when ACE's was there when our file loaded; anything else in the slot by then: NOT applied, the twin keeps it.
--  PATCH 4     the other mod's copy carries this bug's the twin with the twins; PATCH 52 then says "needs
--              fabricate_chunk_once" (runner 7's in-game finding 2026-12-05)
--  PATCH 2     the other mod's fix with the twins (best-of-3); PATCH 3 then wraps the converter at the first game loop
--  PATCH 70    the other mod's fix (best-of-3: the 3x lives in the growth getter while the buff lives)
--  PATCH 161   the other mod's fix inside the twin, with the twin (runner 8's in-game finding 2026-12-05: ours first made all three skip)
-- PATCH 6: with the other mod installed the writers go in at once and the cached getter at the first game loop (after the other mod's fix
--  pinned ACE's getter), only if ACE's getter is still there; without the other mod all at once. another mod loaded first (best-of-3):
--  the writers go over the other mod's pass-throughs (they run under ours), PATCH 195 goes over the twin (D.0, 2026-12-12)
--  and PATCH 194 still refuses the twin's slot (both look under our writer).
-- Usage: luarun.exe <lua dll> other_best_of2_ace_test.lua <stonehearth_expanded_ace_server.lua>
--        <stonehearth_expanded_markers_server.lua> [mutation | show]
--   show      also prints each case's result and log lines
--   mutation  p21_holds | p21_sibling | p23_holds | p26_holds | p26_ace | p38_holds | p42_holds | p115_files | p115_stop |
--             p115_any | p122_take | p122_later | p122_atload | p2_take | p2_stash | p48_take | p48_atload | p70_keep | p3_later | p6_other | p6_under | p195_under |
--             p155_holds | p155_ace | p155_one | p155_spans | mk_holds | mk_sibling | p4_keep | p6_later | p6_span |
--             p161_keep (each breaks one part): must FAIL
local ACE_PATH, MK_PATH, MUTATION = arg[1], arg[2], arg[3]
local SHOW = MUTATION == 'show'
if SHOW then MUTATION = nil end
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SRC = { ace = read(ACE_PATH), mk = read(MK_PATH) }
local MUTATIONS = {
   p21_holds = { 'ace', "local over_v128 = twin_holds(user_destroy, 'v128_slots.lua')", 'local over_v128 = false' },
   p21_sibling = { 'ace', 'or (over_v128 and same_span(AIC.add_personal_task_group, AIDTG_FILE, 255, 264))', 'or over_v128' },
   p23_holds = { 'ace', "local over_v1447 = twin_holds(FTO._on_sensor_contents_changed, 'v1447_empty_aggro.lua')", 'local over_v1447 = false' },
   p26_holds = { 'ace', "twin_holds(Monitor._update_material_status, 'v1021_wins.lua')", 'false' },
   p26_ace = { 'ace', "\n            and same_span(rawget(AceMonitor, '_update_material_status'), ACE_MONITOR_FILE, 3, 27)", '' },
   p38_holds = { 'ace', "local over_k4 = twin_holds(FTO._attack_target, 'v120_wins.lua')", 'local over_k4 = false' },
   p42_holds = { 'ace', "local over_v1027 = type(RD) == 'table' and twin_holds(RD._on_storage_removed, 'v1021_wins.lua')", 'local over_v1027 = false' },
   p115_files = { 'ace', "local TWIN_ERRAND_WRAPPERS = { 'v852_restockfailfast.lua', 'v275_errand.lua', 'v564_nearcap.lua' }", 'local TWIN_ERRAND_WRAPPERS = {}' },
   p115_stop = { 'ace', "twin_errand_wrapper(stop_thinking, { 'v852_restockfailfast.lua', 'v275_errand.lua' })", 'twin_errand_wrapper(stop_thinking, TWIN_ERRAND_WRAPPERS)' },
   p115_any = { 'ace', '      if twin_holds(fn, f) then\n         return f', '      if true then\n         return f' },
   p122_take = { 'ace', "and twin_holds(fn, 'v1420_sleep_alarms.lua'))", 'and false)' },
   p122_later = { 'ace', "if rawget(_G, OTHER_MOD) ~= nil and type(radiant.on_game_loop_once) == 'function' then\n      radiant.on_game_loop_once('stonehearth_expanded_ace sleep_alarm_sweep_ace",
                  "if false then\n      radiant.on_game_loop_once('stonehearth_expanded_ace sleep_alarm_sweep_ace" },
   p122_atload = { 'ace', "and rawget(stonehearth_expanded_ace, '_gs_ace_at_load') == true", '' },
   p2_take = { 'ace', "      took = true\n   elseif not same_span(matcher_now, SHOP_ACE, 48, 91) then", "      took = false\n   elseif not same_span(matcher_now, SHOP_ACE, 48, 91) then" },
   p2_stash = { 'ace', "            or not same_span(rawget(Shop, '_sperf_old_stock_shop'), SHOP_ACE, 94, 278) then", "            or false then" },
   p48_take = { 'ace', "if twin_holds(WSC._startup, 'v368_cistern.lua') then", 'if false then' },
   p48_atload = { 'ace', "ok and type(WSC) == 'table' and same_span(WSC._startup, SPONGE_ACE_FILE, 170, 184)\n         and WSC._startup", "ok and type(WSC) == 'table'\n         and WSC._startup" },
   p70_keep = { 'ace', "if rawget(_G, OTHER_MOD) ~= nil then\n      return twin_watch.add('jungle_day_repeat'", "if false then\n      return twin_watch.add('jungle_day_repeat'" },
   p3_later = { 'ace', "if rawget(_G, OTHER_MOD) ~= nil and type(radiant.on_game_loop_once) == 'function' then\n      radiant.on_game_loop_once('stonehearth_expanded_ace canonical_path_cache",
                "if false then\n      radiant.on_game_loop_once('stonehearth_expanded_ace canonical_path_cache" },
   p6_other = { 'ace', 'for _, file in ipairs(other_mod and twin_files or {}) do', 'for _, file in ipairs({}) do' },
   p6_under = { 'ace', '      under[name] = orig\n', '      under[name] = B[name]\n' },
   p195_under = { 'ace', 'unreg = under.unregister_material_to_be_banked', 'unreg = unreg' },
   p155_holds = { 'ace', "local set_v1395 = twin_holds(SPC.set_pasture_type_command, 'v1395_pastureretype.lua')", 'local set_v1395 = false' },
   p155_ace = { 'ace', "ace_set_type = rawget(ACE_SPC, 'set_pasture_type_command')", 'ace_set_type = SPC.set_pasture_type_command' },
   p155_one = { 'ace', 'elseif set_v1395 or release_v1395 then', 'elseif false then' },
   p155_spans = { 'ace', "or not same_span(rawget(ACE_SPC, '_release_existing_animals'), PASTURE_FILE, 779, 819)", 'or false' },
   mk_holds = { 'mk', "twin_holds(town_check, 'v442_nomaterial.lua')", 'false' },
   mk_wait = { 'mk', '         and sea.queue_after_our_apply(function()', '         and false and sea.queue_after_our_apply(function()' },
   ace_drain = { 'ace', '   for _, fn in ipairs(queue) do', '   for _, fn in ipairs({}) do' },
   mk_sibling = { 'mk', '\n            and same_span(Town.set_requested_build_task, TOWN_FILE, 1397, 1411)', '' },
   p4_keep = { 'ace', "if rawget(_G, OTHER_MOD) ~= nil then\n      return twin_watch.add('fabricate_chunk_once'", "if false then\n      return twin_watch.add('fabricate_chunk_once'" },
   p6_later = { 'ace', "if rawget(_G, OTHER_MOD) ~= nil and type(radiant.on_game_loop_once) == 'function' then\n      radiant.on_game_loop_once('stonehearth_expanded_ace building_cost_cache",
                "if false then\n      radiant.on_game_loop_once('stonehearth_expanded_ace building_cost_cache" },
   p6_span = { 'ace', '            if same_span(B.get_remaining_resource_cost, ACE_BUILDING_FILE, 123, 149) then', '            if true then' },
   p161_keep = { 'ace', "if rawget(_G, OTHER_MOD) ~= nil then\n      return twin_watch.add('builder_material_rerate'", "if false then\n      return twin_watch.add('builder_material_rerate'" },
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
local NEEDS_MATERIALS_EFFECT = '/stonehearth/data/effects/attention_effect/needs_materials_effect.json'
local function world(opts)
   opts = opts or {}
   W = { log = {}, mods = {}, cfg = opts.cfg or {}, loop = {}, listeners = {}, modlist = { 'stonehearth', 'radiant', 'stonehearth_ace', 'aoc' } }
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace, _G.stonehearth_expanded_markers = nil, nil, nil
   _G.aoc = (not opts.no_other) and {} or nil                      -- (no_other: the other mod not installed)
   if opts.no_other then W.modlist[4] = nil end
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

-- one case: a fresh world (the other mod and ACE installed), the markers (baked into stonehearth.smod, loaded first) and the ACE
-- file, slots placed by setup(c) before the fix runs; then the fix (ACE's, or the markers' needs_materials)
local function case(label, o)
   world({ cfg = o.cfg, no_other = o.no_other })
   local c = { label = label }
   if o.preload then o.preload(c) end                                 -- (in the slots when the mod files load)
   local mk = load('mk', 'stonehearth/stonehearth_expanded/markers_server.lua', 'stonehearth_expanded_markers')
   local ace = load('ace', 'stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua', 'stonehearth_expanded_ace')
   if o.setup then o.setup(c) end
   local before = #W.log
   local fn = o.markers and mk._fixes[o.fix] or ace._fixes[o.fix]
   assert(type(fn) == 'function', 'no fix ' .. o.fix)
   c.ok, c.res = pcall(fn)
   c.lines = {}
   for i = before + 1, #W.log do c.lines[#c.lines + 1] = W.log[i] end
   c.line = function(text) for _, l in ipairs(c.lines) do if l:find(text, 1, true) then return l end end return nil end
   c.applied = c.ok and c.res == nil
   c.twin_text = false
   for _, l in ipairs(c.lines) do if l:find('other mod', 1, true) then c.twin_text = true end end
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
local function watch_lines()   -- the first-game-loop check of the "another mod is installed" stand-downs of the last case
   local n0 = #W.log
   rawget(_G, 'stonehearth_expanded_ace')._twin_watch.check()
   local out = {}
   for i = n0 + 1, #W.log do out[#out + 1] = W.log[i] end
   return table.concat(out, ' | ')
end

-- PATCH 21 ai_destroyed_task_group: the other mod's fix (v128_slots.lua) pass-through over __user_destroy ------------------------
do
   local MOD, FILE = 'stonehearth.components.ai.ai_component', 'stonehearth/components/ai/ai_component.lua'
   local function p21(label, destroy_file, o)
      o = o or {}
      return case(label, { fix = 'ai_destroyed_task_group', cfg = o.cfg, setup = function(c)
         local F = span_fns(FILE, { { 'destroy', 158, 218 }, { 'add', 255, 264 }, { 'remove', 266, 276 } })
         c.destroy = o.destroy_fn or destroy_file and twin_fn(destroy_file) or F.destroy
         c.remove = F.remove
         slot(MOD, '__user_destroy', c.destroy)
         slot(MOD, 'add_personal_task_group', o.add_moved and fn_in(FILE) or F.add)
         slot(MOD, 'remove_personal_task_group', F.remove)
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = p21('ours first')
   expect(c.applied and not c.twin_text and c.slot('remove_personal_task_group') ~= c.remove, 'PATCH 21 ours first: applied, no other mod text (' .. c.desc .. ')')
   c = p21('the other mod first (the twin)', 'v128_slots.lua')
   expect(c.applied and c.line('AIComponent __user_destroy is another mod\'s pass-through (v128_slots.lua, another bug)')
         and c.slot('__user_destroy') == c.destroy and c.slot('remove_personal_task_group') ~= c.remove,
         'PATCH 21 the other mod first: applied over the twin, __user_destroy left to the twin (' .. c.desc .. ')')
   c = p21('the other mod first (the twin as a backslash path)', nil, { destroy_fn = fn_in('mods\\aoc\\patches\\v128_slots.lua') })
   expect(c.applied, 'PATCH 21: a backslash path to the other mod\'s file is recognised too (' .. c.desc .. ')')
   c = p21('the twin, add_personal_task_group not stock', 'v128_slots.lua', { add_moved = true })
   expect(c.refused('(another mod\'s wrapper holds __user_destroy and add_personal_task_group is not stock 255-264)') and c.slot('remove_personal_task_group') == c.remove,
         'PATCH 21: the twin in the slot but the sibling is not stock: refused (' .. c.desc .. ')')
   c = p21('another file of the other mod in __user_destroy', 'v9999_other.lua')
   expect(c.refused('AIComponent is not the stock one') and not c.res:find('another mod\'s wrapper holds __user_destroy', 1, true), 'PATCH 21: another file of the other mod: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v128_slots.lua' }) do
      c = p21('switch 0, ' .. (f and 'the other mod first' or 'ours first'), f or nil, { cfg = { ['mods.stonehearth.stonehearth_expanded_ai_destroyed_task_group'] = 0 } })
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

-- PATCH 23 stale_target_drop_ace: the other mod's fix (v1447_empty_aggro.lua) pass-through over _on_sensor_contents_changed ------
do
   local function p23(label, file, cfg)
      return case(label, { fix = 'stale_target_drop_ace', cfg = cfg, setup = function(c)
         c.hook = counter()
         c.other_mod = file and twin_fn(file, c.hook.fn)
         c.F = place_fto(file and { _on_sensor_contents_changed = c.other_mod })
         c.slot = function(n) return rawget(module(FTO_MOD), n) end
      end })
   end
   local c = p23('ours first')
   expect(c.applied and c.line('stale_target_drop_ace: on (grace 10 s of game simulation)') and not c.twin_text
         and c.slot('_on_sensor_contents_changed') ~= c.F._on_sensor_contents_changed,
         'PATCH 23 ours first: applied, no other mod text, ACE\'s _on_sensor_contents_changed wrapped (the twin\'s span pin then refuses) (' .. c.desc .. ')')
   c = p23('the other mod first (the twin)', 'v1447_empty_aggro.lua')
   local s = c.slot('_on_sensor_contents_changed')
   local okc = c.applied and s ~= c.other_mod and pcall(s, {}, 7, nil)
   expect(okc and c.hook.calls == 1 and c.line('; over another mod\'s pass-through (v1447_empty_aggro.lua))'),
         'PATCH 23 the other mod first: applied over the twin, which still runs under ours (' .. c.desc .. ', ' .. c.hook.calls .. ' calls)')
   c = p23('another file of the other mod in _on_sensor_contents_changed', 'v9999_other.lua')
   expect(c.refused('FindTargetObserver is not the ACE 0.9.6.21b one') and c.slot('_on_sensor_contents_changed') == c.other_mod, 'PATCH 23: another file of the other mod: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1447_empty_aggro.lua' }) do
      c = p23('switch 0, ' .. (f and 'the other mod first' or 'ours first'), f or nil, { ['mods.stonehearth.stonehearth_expanded_stale_target_drop_ace'] = 0 })
      expect(c.off and c.slot('_on_sensor_contents_changed') == (c.other_mod or c.F._on_sensor_contents_changed), 'PATCH 23 switch 0 (' .. c.label .. '): off (' .. c.desc .. ')')
   end
end

-- PATCH 38 follow_attack_order: the other mod's fix (v120_wins.lua) pass-through over _attack_target, which ours only reads ------------
do
   local CSCS_MOD = 'stonehearth.services.server.combat_server_commands.combat_server_commands_service'
   local CSCS_FILE = 'stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua'
   local function p38(label, file, cfg)
      return case(label, { fix = 'follow_attack_order', cfg = cfg, setup = function(c)
         c.other_mod = file and twin_fn(file)
         c.F = place_fto(file and { _attack_target = c.other_mod })
         local S = span_fns(CSCS_FILE, { { '_issue_move_event', 351, 367 }, { 'get_current_commands', 559, 561 } })
         slot(CSCS_MOD, '_issue_move_event', S._issue_move_event)
         slot(CSCS_MOD, 'get_current_commands', S.get_current_commands)
         c.slot = function(n) return rawget(module(FTO_MOD), n) end
      end })
   end
   local c = p38('ours first')
   expect(c.applied and c.line('follow_attack_order: on (a unit under a player attack order takes its target as its own)') and not c.twin_text
         and c.slot('_find_target') ~= c.F._find_target, 'PATCH 38 ours first: applied, no other mod text (' .. c.desc .. ')')
   c = p38('the other mod first (k4)', 'v120_wins.lua')
   expect(c.applied and c.line('; another mod\'s pass-through holds _attack_target (v120_wins.lua, another bug))')
         and c.slot('_attack_target') == c.other_mod and c.slot('_find_target') ~= c.F._find_target,
         'PATCH 38 the other mod first: applied, k4 left in _attack_target (' .. c.desc .. ')')
   c = p38('another file of the other mod in _attack_target', 'v9999_other.lua')
   expect(c.refused('FindTargetObserver is not the ACE 0.9.6.21b one') and c.slot('_find_target') == c.F._find_target, 'PATCH 38: another file of the other mod: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v120_wins.lua' }) do
      c = p38('switch 0, ' .. (f and 'the other mod first' or 'ours first'), f or nil, { ['mods.stonehearth.stonehearth_expanded_follow_attack_order'] = 0 })
      expect(c.off and c.slot('_find_target') == c.F._find_target, 'PATCH 38 switch 0 (' .. c.label .. '): off (' .. c.desc .. ')')
   end
end

-- PATCH 26 needs_materials_marker_ace: the other mod's copy (v1021_wins.lua) of BuildingMonitor:_update_material_status ------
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
         c.other_mod = file and twin_fn(file, c.hook.fn)
         slot(MOD, '_update_material_status', c.other_mod or c.ace)                                 -- the mixed-in slot
         c.slot = function() return rawget(module(MOD), '_update_material_status') end
      end })
   end
   local c = p26('ours first')
   expect(c.applied and not c.twin_text and c.slot() ~= c.ace, 'PATCH 26 ours first: applied (ACE\'s function wrapped), no other mod text (' .. c.desc .. ')')
   c = p26('the other mod first (the twin)', 'v1021_wins.lua')
   local s = c.slot()
   local okc = c.applied and s ~= c.other_mod and pcall(s, {})
   expect(okc and c.hook.calls == 1 and c.line('needs_materials_marker_ace: over another mod\'s copy of BuildingMonitor:_update_material_status (v1021_wins.lua, another bug)'),
         'PATCH 26 the other mod first: applied over the twin\'s copy, which still runs under ours (' .. c.desc .. ')')
   c = p26('the twin, ACE\'s module function not at 3-27', 'v1021_wins.lua', { ace_moved = true })
   expect(c.refused('is not ACE\'s') and c.slot() == c.other_mod, 'PATCH 26: the twin in the slot, ACE\'s monkey patch not at its span: refused (' .. c.desc .. ')')
   c = p26('another file of the other mod', 'v9999_other.lua')
   expect(c.refused('is not ACE\'s') and c.slot() == c.other_mod, 'PATCH 26: another file of the other mod: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1021_wins.lua' }) do
      c = p26('switch 0, ' .. (f and 'the other mod first' or 'ours first'), f or nil, { cfg = { ['mods.stonehearth_expanded_markers.needs_materials'] = 0 } })
      expect(c.off and c.slot() == (c.other_mod or c.ace), 'PATCH 26 switch 0 (' .. c.label .. '): off (' .. c.desc .. ')')
   end
end

-- PATCH 42 restock_wake_on_space: the other mod's copy (v1021_wins.lua) of _on_storage_removed, which ours only reads ------
do
   local MOD, FILE = 'stonehearth.services.server.inventory.restock_director', 'stonehearth_ace/services/server/inventory/restock_director.lua'
   local function p42(label, over, cfg)
      return case(label, { fix = 'restock_wake_on_space', cfg = cfg, setup = function(c)
         c.F = span_fns(FILE, { { '_mark_ready_to_generate_new_errands', 394, 401 }, { '_on_item_added', 404, 436 },
            { '_on_storage_added', 438, 505 }, { '_on_storage_removed', 507, 527 } })
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         c.other_mod = {}
         for k, f in pairs(over or {}) do c.other_mod[k] = twin_fn(f); slot(MOD, k, c.other_mod[k]) end
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = p42('ours first')
   expect(c.applied and c.line('restock_wake_on_space: on (a storage that has room again offers the waiting items at once)') and not c.twin_text
         and c.slot('_on_storage_added') ~= c.F._on_storage_added, 'PATCH 42 ours first: applied, no other mod text (' .. c.desc .. ')')
   c = p42('the other mod first (the twin)', { _on_storage_removed = 'v1021_wins.lua' })
   expect(c.applied and c.line('; another mod\'s copy holds _on_storage_removed (v1021_wins.lua, another bug))')
         and c.slot('_on_storage_removed') == c.other_mod._on_storage_removed and c.slot('_on_storage_added') ~= c.F._on_storage_added,
         'PATCH 42 the other mod first: applied, the twin left in _on_storage_removed (' .. c.desc .. ')')
   c = p42('another file of the other mod in _on_storage_removed', { _on_storage_removed = 'v9999_other.lua' })
   expect(c.refused('RestockDirector is not the ACE 0.9.6.21b one'), 'PATCH 42: another file of the other mod: refused (' .. c.desc .. ')')
   c = p42('the other mod\'s file in _on_storage_added', { _on_storage_added = 'v1021_wins.lua' })
   expect(c.refused('RestockDirector is not the ACE 0.9.6.21b one'), 'PATCH 42: a function of the other mod in the slot ours wraps: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1021_wins.lua' }) do
      c = p42('switch 0, ' .. (f and 'the other mod first' or 'ours first'), f and { _on_storage_removed = f } or nil, { ['mods.stonehearth.stonehearth_expanded_restock_wake_on_space'] = 0 })
      expect(c.off and c.slot('_on_storage_added') == c.F._on_storage_added, 'PATCH 42 switch 0 (' .. c.label .. '): off (' .. c.desc .. ')')
   end
end

-- PATCH 115 restock_rescan_ace: the other mod's pass-throughs over stop_thinking / _try_take_errand ----------
do
   local MOD, FILE = 'stonehearth.ai.actions.execute_restock_errand_action', 'stonehearth_ace/ai/actions/execute_restock_errand_action.lua'
   local function p115(label, over, cfg)
      return case(label, { fix = 'restock_rescan_ace', cfg = cfg, setup = function(c)
         c.F = span_fns(FILE, { { 'start_thinking', 47, 77 }, { '_try_take_errand', 79, 142 }, { 'stop_thinking', 156, 176 } })
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         c.other_mod, c.hooks = {}, {}
         for k, f in pairs(over or {}) do
            c.hooks[k] = counter()
            c.other_mod[k] = twin_fn(f, c.hooks[k].fn)
            slot(MOD, k, c.other_mod[k])
         end
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   local c = p115('ours first')
   expect(c.applied and c.line('restock_rescan_ace: on (') and not c.twin_text and c.slot('start_thinking') ~= c.F.start_thinking
         and c.slot('stop_thinking') ~= c.F.stop_thinking, 'PATCH 115 ours first: applied, no other mod text (' .. c.desc .. ')')
   local OTHER_FIRST = {
      { 'the twin on both', { stop_thinking = 'v852_restockfailfast.lua', _try_take_errand = 'v852_restockfailfast.lua' },
        '(stop_thinking: v852_restockfailfast.lua, _try_take_errand: v852_restockfailfast.lua)' },
      { 'the twin stop, the twin take', { stop_thinking = 'v852_restockfailfast.lua', _try_take_errand = 'v275_errand.lua' },
        '(stop_thinking: v852_restockfailfast.lua, _try_take_errand: v275_errand.lua)' },
      { 'the twin stop, the twin over the take', { stop_thinking = 'v852_restockfailfast.lua', _try_take_errand = 'v564_nearcap.lua' },
        '(stop_thinking: v852_restockfailfast.lua, _try_take_errand: v564_nearcap.lua)' },
      { 'the twin on both', { stop_thinking = 'v275_errand.lua', _try_take_errand = 'v275_errand.lua' },
        '(stop_thinking: v275_errand.lua, _try_take_errand: v275_errand.lua)' },
      { 'take only (the twin)', { _try_take_errand = 'v275_errand.lua' }, '(_try_take_errand: v275_errand.lua)' },
   }
   for _, a in ipairs(OTHER_FIRST) do
      c = p115('the other mod first, ' .. a[1], a[2])
      local okc = true
      if c.other_mod.stop_thinking then okc = pcall(c.slot('stop_thinking'), {}) and c.hooks.stop_thinking.calls == 1 end
      expect(c.applied and okc and c.line('; over another mod\'s pass-throughs of other bugs ' .. a[3] .. ')')
            and (c.other_mod._try_take_errand == nil or c.slot('_try_take_errand') == c.other_mod._try_take_errand),
            'PATCH 115 the other mod first (' .. a[1] .. '): applied over the other mod\'s pass-throughs, which still run under ours (' .. c.desc .. ')')
   end
   for _, r in ipairs({ { 'another file of the other mod in _try_take_errand', { _try_take_errand = 'v9999_other.lua' } },
                        { 'the twin in stop_thinking', { stop_thinking = 'v564_nearcap.lua' } },
                        { 'a file of the other mod in start_thinking', { start_thinking = 'v852_restockfailfast.lua' } } }) do
      c = p115(r[1], r[2])
      expect(c.refused('(another mod\'s pass-throughs accepted)') and c.slot('start_thinking') == (c.other_mod.start_thinking or c.F.start_thinking),
            'PATCH 115: ' .. r[1] .. ': refused (' .. c.desc .. ')')
   end
   for _, f in ipairs({ false, 'v852_restockfailfast.lua' }) do
      c = p115('switch 0, ' .. (f and 'the other mod first' or 'ours first'), f and { stop_thinking = f, _try_take_errand = f } or nil,
            { ['mods.stonehearth.stonehearth_expanded_restock_rescan_ace'] = 0 })
      expect(c.off and c.slot('start_thinking') == c.F.start_thinking and c.slot('stop_thinking') == (c.other_mod.stop_thinking or c.F.stop_thinking),
            'PATCH 115 switch 0 (' .. c.label .. '): off (' .. c.desc .. ')')
   end
end

-- PATCH 122 sleep_alarm_sweep_ace (D.0, 2026-12-12): ours (one shared alarm per bedtime) runs, the other mod's fix (the same fix)
-- steps aside: with the other mod installed ours goes in at the first game loop, over ACE's start_thinking (ours first: the twin not
-- there yet) or over the twin's (the other mod first) when ACE's was there when our file loaded; without the other mod at once --------------------
do
   local MOD, FILE = 'stonehearth.ai.actions.sleeping.goto_sleep_action', 'stonehearth_ace/ai/actions/sleeping/goto_sleep_action.lua'
   local CS_MOD, CS_FILE = 'stonehearth.services.server.calendar.calendar_service', 'stonehearth/services/server/calendar/calendar_service.lua'
   local LINE = 'sleep_alarm_sweep_ace: on (sleep tasks due at the same hour hang off a single alarm; finished ones leave none behind)'
   local function p122(label, over, o)
      o = o or {}
      return case(label, { fix = 'sleep_alarm_sweep_ace', cfg = o.cfg, no_other = o.no_other,
         preload = function(c)
            c.F = span_fns(FILE, { { 'start_thinking', 16, 44 }, { 'stop_thinking', 46, 67 } })
            if o.at_load then c.F.start_thinking = fn_in(o.at_load) end   -- another mod's start_thinking before ours loads
            for k, v in pairs(c.F) do slot(MOD, k, v) end
            local S = span_fns(CS_FILE, { { '_queue_alarm', 428, 435 }, { '_fire_alarms', 445, 461 }, { '_reset_all_alarms', 463, 472 } })
            for k, v in pairs(S) do slot(CS_MOD, k, v) end
         end,
         setup = function(c)
            c.other_mod = {}
            for k, f in pairs(over or {}) do c.other_mod[k] = twin_fn(f); slot(MOD, k, c.other_mod[k]) end
            c.slot = function(n) return rawget(module(MOD), n) end
         end })
   end
   local function first_loop(c, between)                              -- The other mod's install (ours first), then the first game loop
      if between then between(c) end
      local n0 = #W.log
      for i = 1, #W.loop do W.loop[i]() end
      W.loop = {}
      local out = {}
      for i = n0 + 1, #W.log do out[#out + 1] = W.log[i] end
      return table.concat(out, ' | ')
   end
   local function ours(c) local f = c.slot('start_thinking'); local i = type(f) == 'function' and debug.getinfo(f, 'S')
      return i and i.source:find('stonehearth_expanded_ace_server', 1, true) ~= nil or false end
   local c = p122('no other mod', nil, { no_other = true })
   expect(c.applied and c.line(LINE) and not c.twin_text and ours(c) and c.slot('stop_thinking') ~= c.F.stop_thinking and #W.loop == 0,
         'PATCH 122 without the other mod: applied at once, start_thinking ours, stop_thinking wrapped (' .. c.desc .. ')')
   c = p122('the other mod installed, ours first (ACE\'s functions in the slots)')
   local v837 = nil
   local ll = first_loop(c, function(c)                                -- The other mod installs after our apply: the twin sees ACE's file
      local i = debug.getinfo(c.slot('start_thinking'), 'S'); v837 = i.source:find('stonehearth_ace/', 1, true) ~= nil
      c.other_mod.start_thinking = twin_fn('v1420_sleep_alarms.lua'); slot(MOD, 'start_thinking', c.other_mod.start_thinking)
   end)
   expect(c.applied and c.line('sleep_alarm_sweep_ace: with another mod\'s fix present: goes in at the first game loop') and v837 == true
         and ll:find(LINE .. '; with another mod\'s fix present: went in at the first game loop, in place of its fix of the same bug', 1, true) ~= nil and ours(c)
         and c.slot('stop_thinking') ~= c.F.stop_thinking and watch_lines() == '',
         'PATCH 122 the other mod installed, ours first: ACE\'s start_thinking still there at the other mod\'s install (the twin), ours takes the twin\'s slot at the first game loop (' .. c.desc .. ' / ' .. ll .. ')')
   c = p122('the other mod installed, ours first, the twin skipped')
   ll = first_loop(c)
   expect(c.applied and ll:find(LINE .. '; with another mod\'s fix present: went in at the first game loop', 1, true) ~= nil and not ll:find('in place of', 1, true) and ours(c),
         'PATCH 122 the other mod installed, the twin not in the slot: ours over ACE\'s at the first game loop (' .. c.desc .. ' / ' .. ll .. ')')
   c = p122('the other mod first (the twin)', { start_thinking = 'v1420_sleep_alarms.lua' })
   ll = first_loop(c)
   expect(c.applied and ll:find(LINE .. '; with another mod\'s fix present: went in at the first game loop, in place of its fix of the same bug (v1420_sleep_alarms.lua', 1, true) ~= nil
         and ours(c) and c.slot('stop_thinking') ~= c.F.stop_thinking,
         'PATCH 122 the other mod first: ours takes the twin\'s slot at the first game loop (' .. c.desc .. ' / ' .. ll .. ')')
   c = p122('the other mod first (the twin), another mod\'s start_thinking when our file loaded', { start_thinking = 'v1420_sleep_alarms.lua' }, { at_load = 'other_mod/goto.lua' })
   expect(c.refused('GoToSleep start_thinking / stop_thinking are not the ACE') and c.slot('start_thinking') == c.other_mod.start_thinking and #W.loop == 0,
         'PATCH 122 the other mod first over another mod\'s function: NOT applied, the twin keeps its slot (' .. c.desc .. ')')
   c = p122('the other mod installed, ours first, another file of the other mod by the first game loop')
   ll = first_loop(c, function(c) c.other_mod.start_thinking = twin_fn('v9999_other.lua'); slot(MOD, 'start_thinking', c.other_mod.start_thinking) end)
   expect(c.applied and ll:find('sleep_alarm_sweep_ace: with another mod\'s fix present: NOT applied at the first game loop', 1, true) ~= nil
         and c.slot('start_thinking') == c.other_mod.start_thinking and c.slot('stop_thinking') == c.F.stop_thinking,
         'PATCH 122: another file of the other mod in start_thinking by the first game loop: NOT applied, nothing replaced (' .. c.desc .. ' / ' .. ll .. ')')
   c = p122('the other mod installed, another file of the other mod in start_thinking', { start_thinking = 'v9999_other.lua' })
   expect(c.refused('GoToSleep start_thinking / stop_thinking are not the ACE') and c.slot('start_thinking') == c.other_mod.start_thinking,
         'PATCH 122 the other mod installed, another file of the other mod at the apply: NOT applied (' .. c.desc .. ')')
   c = p122('no other mod, start_thinking not ACE\'s', { start_thinking = 'v9999_other.lua' }, { no_other = true })
   expect(c.refused('GoToSleep start_thinking / stop_thinking are not the ACE'), 'PATCH 122 without the other mod, a foreign start_thinking: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v1420_sleep_alarms.lua' }) do
      c = p122('switch 0, ' .. (f and 'the other mod first' or 'ours first'), f and { start_thinking = f } or nil,
            { cfg = { ['mods.stonehearth.stonehearth_expanded_sleep_alarm_sweep_ace'] = 0 } })
      expect(c.off and c.slot('start_thinking') == (c.other_mod.start_thinking or c.F.start_thinking) and c.slot('stop_thinking') == c.F.stop_thinking
            and #W.loop == 0 and watch_lines() == '', 'PATCH 122 switch 0 (' .. c.label .. '): off, the slots left as they were (' .. c.desc .. ')')
   end
end

-- PATCH 48 cistern_roof_recheck (D.0, 2026-12-12): ours (a roof change noticed at the change) runs, the other mod's fix (the same
-- fix) steps aside: the other mod first, ACE's _startup (read when our file loaded) back in place of the twin's; ours first nothing taken
do
   local MOD, FILE = 'stonehearth_ace.components.water_tools.water_sponge_component', 'stonehearth_ace/components/water_tools/water_sponge_component.lua'
   local LINE = 'cistern_roof_recheck: on (a cistern notices a roof built or removed during rain, at the change)'
   local function p48(label, o)
      o = o or {}
      return case(label, { fix = 'cistern_roof_recheck', cfg = o.cfg, no_other = o.no_other,
         preload = function(c)
            c.F = span_fns(FILE, { { 'destroy', 95, 118 }, { '_startup', 170, 184 }, { '_shutdown', 186, 190 }, { '_update_weather', 250, 267 } })
            for k, v in pairs(c.F) do slot(MOD, k, v) end
            if o.at_load then slot(MOD, '_startup', fn_in(o.at_load)) end   -- another mod's _startup before ours loads
            c.at_load = rawget(module(MOD), '_startup')
         end,
         setup = function(c)
            if o.v368 then c.v368 = twin_fn('v368_cistern.lua'); slot(MOD, '_startup', c.v368) end
            c.slot = function(n) return rawget(module(MOD), n) end
         end })
   end
   local c = p48('no other mod', { no_other = true })
   expect(c.applied and c.line(LINE) and not c.twin_text and c.slot('_startup') == c.F._startup and c.slot('_update_weather') ~= c.F._update_weather,
         'PATCH 48 without the other mod: applied, _startup left, _update_weather wrapped (' .. c.desc .. ')')
   c = p48('the other mod installed, ours first')
   expect(c.applied and c.line(LINE) and not c.twin_text and c.slot('_startup') == c.F._startup and watch_lines() == '',
         'PATCH 48 the other mod installed, ours first: applied, nothing to take (the twin then finds ours in _update_weather) (' .. c.desc .. ')')
   c = p48('the other mod first (the twin)', { v368 = true })
   expect(c.applied and c.line(LINE .. '; another mod loaded first: ours took WaterSpongeComponent:_startup back from its fix of the same bug (v368_cistern.lua')
         and c.slot('_startup') == c.F._startup and c.slot('_update_weather') ~= c.F._update_weather,
         'PATCH 48 the other mod first: ACE\'s _startup back in place of the twin\'s (' .. c.desc .. ')')
   c = p48('the other mod first (the twin) over another mod\'s _startup at our file load', { v368 = true, at_load = 'other_mod/sponge.lua' })
   expect(c.applied and c.line('; another mod loaded first: its fix keeps WaterSpongeComponent:_startup') and c.slot('_startup') == c.v368,
         'PATCH 48 the other mod first over another mod\'s _startup: the twin keeps it, said in the log (' .. c.desc .. ')')
   c = p48('switch 0, the other mod first', { v368 = true, cfg = { ['mods.stonehearth.stonehearth_expanded_cistern_roof_recheck'] = 0 } })
   expect(c.off and c.slot('_startup') == c.v368 and c.slot('_update_weather') == c.F._update_weather and watch_lines() == '',
         'PATCH 48 switch 0 with the other mod first: off, the twin left in its slot (' .. c.desc .. ')')
end

-- PATCH 2 shop_stock_lookup (D.0, 2026-12-12): ours (ACE's stocking loop asking only the candidates) runs, the other mod's fix /
-- (the same fixes) step aside: the other mod first, ours takes the matcher and stock_shop when the stock_shop the twin
-- keeps under its own is ACE's; ours first nothing taken (the twin's pins find ours and skip, the twins with it).
-- ace_other_gameplay_test has the stocking equality cases.
do
   local MOD, FILE = 'stonehearth.services.server.shop.shop', 'stonehearth_ace/monkey_patches/ace_shop.lua'
   local LINE = 'shop_stock_lookup: on (shop stocking asks its matcher only about the catalog items that can match an entry)'
   local TOOK = 'another mod loaded first: ours took Shop:_item_matches_inventory_spec / stock_shop from its fixes of the same bugs'
   local function p2(label, o)
      o = o or {}
      return case(label, { fix = 'shop_stock_lookup', no_other = o.no_other, setup = function(c)
         c.F = span_fns(FILE, { { '_get_item_quantity_to_add', 25, 46 }, { '_item_matches_inventory_spec', 48, 91 }, { 'stock_shop', 94, 278 } })
         for k, v in pairs(c.F) do slot(MOD, k, v) end
         if o.stock then slot(MOD, 'stock_shop', o.stock == 'other' and fn_in('other_mod/shop.lua') or twin_fn(o.stock)) end
         if o.matcher then slot(MOD, '_item_matches_inventory_spec', o.matcher == 'other' and fn_in('other_mod/shop.lua') or twin_fn(o.matcher)) end
         if o.stash then slot(MOD, '_sperf_old_stock_shop', o.stash == 'ace' and c.F.stock_shop or fn_in('other_mod/shop.lua')) end
         c.slot = function(n) return rawget(module(MOD), n) end
         c.ours = function(n) local f = c.slot(n); return type(f) == 'function' and debug.getinfo(f, 'S').source == '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua' end
      end })
   end
   local c = p2('no other mod', { no_other = true })
   expect(c.applied and c.line(LINE) and c.ours('stock_shop') and c.ours('_item_matches_inventory_spec') and not c.twin_text,
         'PATCH 2 without the other mod: the matcher and stock_shop are ours (' .. c.desc .. ')')
   c = p2('the other mod installed, ours first')
   expect(c.applied and c.line(LINE) and not c.line(TOOK) and c.ours('stock_shop') and c.ours('_item_matches_inventory_spec') and watch_lines() == '',
         'PATCH 2 the other mod installed, ours first: ours in both slots, nothing taken, nothing for the check (' .. c.desc .. ')')
   for _, v in ipairs({ { 'v648_shopalias.lua', 'v1132_shopcandidates.lua' }, { 'v355_shop_uri.lua', 'v1132_shopcandidates.lua' }, { 'v648_shopalias.lua', 'v355_shop_uri.lua' } }) do
      c = p2('the other mod first: ' .. v[1] .. ' / ' .. v[2], { matcher = v[1], stock = v[2], stash = 'ace' })
      expect(c.applied and c.line(TOOK) and c.ours('stock_shop') and c.ours('_item_matches_inventory_spec') and watch_lines() == '',
            'PATCH 2 the other mod first (' .. v[1] .. ' in the matcher, ' .. v[2] .. ' in stock_shop, ACE\'s kept under the twin): ours takes both (' .. c.desc .. ')')
   end
   local stood = 'another mod is installed (its fix of this bug is the one used)'
   for _, v in ipairs({ { 'another mod\'s stock_shop kept under the twin', { matcher = 'v648_shopalias.lua', stock = 'v1132_shopcandidates.lua', stash = 'other' } },
                        { 'nothing kept under the twin', { matcher = 'v648_shopalias.lua', stock = 'v1132_shopcandidates.lua' } },
                        { 'another file of the other mod in stock_shop', { matcher = 'v648_shopalias.lua', stock = 'v9999_other.lua', stash = 'ace' } } }) do
      c = p2('the other mod first, ' .. v[1], v[2])
      local wl = watch_lines()
      expect(c.refused(stood) and not c.ours('stock_shop') and not c.ours('_item_matches_inventory_spec')
            and wl:find('shop_stock_lookup: the other mod\'s fix of this bug holds Shop:_item_matches_inventory_spec', 1, true) ~= nil,
            'PATCH 2 the other mod first, ' .. v[1] .. ': the other mod\'s kept, the check names it (' .. c.desc .. ' / ' .. wl .. ')')
   end
   c = p2('the other mod installed, another mod\'s matcher', { matcher = 'other' })
   expect(c.refused('is not the ACE 0.9.6.21b one') and not c.ours('stock_shop'), 'PATCH 2 another mod\'s matcher: stands down (' .. c.desc .. ')')
   c = p2('no other mod, another mod\'s stock_shop', { no_other = true, stock = 'other' })
   expect(c.applied and c.line('shop_stock_lookup: on (the matcher only') and c.ours('_item_matches_inventory_spec') and not c.ours('stock_shop'),
         'PATCH 2 another mod\'s stock_shop: the matcher only (' .. c.desc .. ')')
end

-- PATCH 70 jungle_day_repeat: with the other mod installed ours stands down in either order (best-of-3: the other mod's fix is the better
-- fix); the first game loop names the other mod's fix in the slot
do
   local ROWS = {
      { fix = 'jungle_day_repeat', id = 'the twin', mod = 'stonehearth.components.buffs.buff', name = '_create_script_controller',
        slot = 'Buff:_create_script_controller (its Jungle Day takeover)', file = 'v369_sproutingowner.lua',
        off = { ['mods.stonehearth_expanded_bugfix.jungle_day_repeat'] = false } },
      -- (runner 8, 2026-12-05: PATCH 161 stands down for the twin, which carries the twin with the twin)
      { fix = 'builder_material_rerate', id = 'the twin (inside the twin, with the twin)', mod = 'stonehearth_ace.ai.actions.fabrication.collect_building_material',
        name = 'start_thinking', slot = 'CollectBuildingMaterial:start_thinking', file = 'v203_material.lua',
        off = { ['mods.stonehearth.stonehearth_expanded_builder_material_rerate'] = 0 } },
   }
   for _, r in ipairs(ROWS) do
      local function row(label, file, cfg)
         return case(label, { fix = r.fix, cfg = cfg, setup = function(c)
            c.game = module(r.mod)[r.name]
            c.other_mod = file and twin_fn(file)
            if c.other_mod then slot(r.mod, r.name, c.other_mod) end
            c.slot = function() return module(r.mod)[r.name] end
         end })
      end
      local stood = 'another mod is installed (its fix of this bug is the one used)'
      local c = row('the other mod installed, ours first')
      local wl = watch_lines()
      expect(c.refused(stood) and c.slot() == c.game and wl:find(r.fix .. ': WARNING: the other mod\'s fix of this bug does not hold ' .. r.slot, 1, true) ~= nil,
            r.fix .. ' the other mod installed, ours first: stands down, the slot left, the check warns (' .. c.desc .. ' / ' .. wl .. ')')
      c = row('the other mod first', r.file)
      wl = watch_lines()
      expect(c.refused(stood) and c.slot() == c.other_mod and wl:find(r.fix .. ': the other mod\'s fix of this bug holds ' .. r.slot .. ' (' .. r.file .. ')', 1, true) ~= nil,
            r.fix .. ' the other mod first: stands down, the other mod\'s fix holds the slot (' .. c.desc .. ' / ' .. wl .. ')')
      if r.off then
         c = row('switch 0', r.file, r.off)
         expect(c.off and watch_lines() == '', r.fix .. ' switch 0 with the other mod: off, nothing for the check (' .. c.desc .. ')')
      end
   end
end

-- PATCH 3 canonical_path_cache: with the other mod the cache goes in at the first game loop (the other mod's fix pins ACE's converter) ------
do
   local function p3(label, o)
      o = o or {}
      return case(label, { fix = 'canonical_path_cache', no_other = o.no_other, setup = function(c)
         c.calls = 0
         c.conv = function(uri) c.calls = c.calls + 1; return uri and ('/' .. uri) or nil end
         radiant.resources.convert_to_canonical_path = c.conv
         c.loops = #W.loop
      end })
   end
   local c = p3('the other mod installed')
   local before_loop = radiant.resources.convert_to_canonical_path == c.conv and #W.loop == c.loops + 1
   for i = c.loops + 1, #W.loop do W.loop[i]() end
   local last = W.log[#W.log] or ''
   local conv = radiant.resources.convert_to_canonical_path
   local a, b = conv('x:y'), conv('x:y')
   expect(c.applied and before_loop and c.line('canonical_path_cache: on (another mod that pins ACE\'s converter is installed: the cache goes in at the first game loop, after that mod pinned it)')
         and conv ~= c.conv and a == '/x:y' and b == a and c.calls == 1
         and last:find('canonical_path_cache: with another mod\'s fix present: the cache went in at the first game loop, after that mod\'s install', 1, true) ~= nil,
         'PATCH 3 with the other mod: ACE\'s converter left for the twin\'s pin until the first game loop, then cached (' .. c.desc .. ' / ' .. last .. ')')
   c = p3('no other mod', { no_other = true })
   conv = radiant.resources.convert_to_canonical_path
   a, b = conv('x:y'), conv('x:y')
   expect(c.applied and #W.loop == c.loops and conv ~= c.conv and a == '/x:y' and b == a and c.calls == 1 and not c.twin_text,
         'PATCH 3 without the other mod: cached at once, no first-game-loop step (' .. c.desc .. ')')
end

-- PATCH 155 pasture_type_old_animals: the other mod first, ours takes both slots back from the other mod's fix (its twin) ------------------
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
         c.hooks, c.other_mod = {}, {}
         for k, f in pairs(over or {}) do
            c.hooks[k] = counter()
            c.other_mod[k] = twin_fn(f, c.hooks[k].fn)
            slot(MOD, k, c.other_mod[k])
         end
         c.slot = function(n) return rawget(module(MOD), n) end
      end })
   end
   -- the setter in the slot calls ACE's setter with the old type noted, never the other mod's
   local function setter_ok(c)
      local seen
      c.H.set_pasture_type_command = function(self) seen = self._stonehearth_expanded_release_from; return 'done' end
      local self = { _sv = { pasture_type = 'sheep' } }
      local ok, r = pcall(c.slot('set_pasture_type_command'), self, {}, {}, 'chicken')
      return ok and r == 'done' and type(seen) == 'table' and seen.type == 'sheep' and self._stonehearth_expanded_release_from == nil
            and (c.hooks.set_pasture_type_command == nil or c.hooks.set_pasture_type_command.calls == 0)
   end
   local c = p155('ours first')
   expect(c.applied and c.line('pasture_type_old_animals: on (a pasture\'s old animals move only to other pastures of their own type)') and not c.twin_text
         and c.slot('_release_existing_animals') ~= c.F._release_existing_animals and c.slot('set_pasture_type_command') ~= c.F.set_pasture_type_command
         and setter_ok(c), 'PATCH 155 ours first: applied over ACE\'s, no other mod text (the twin\'s pins then refuse) (' .. c.desc .. ')')
   local BOTH = { set_pasture_type_command = 'v1395_pastureretype.lua', _release_existing_animals = 'v1395_pastureretype.lua' }
   c = p155('the other mod first (the twin)', BOTH)
   local rel = c.slot('_release_existing_animals')
   expect(c.applied and c.line('; another mod loaded first: ours took set_pasture_type_command / _release_existing_animals, its fix there is off)')
         and rel ~= c.other_mod._release_existing_animals and rel ~= c.F._release_existing_animals
         and c.slot('set_pasture_type_command') ~= c.other_mod.set_pasture_type_command and setter_ok(c),
         'PATCH 155 the other mod first: applied, both slots taken from the twin, our setter goes around ACE\'s own (' .. c.desc .. ')')
   if c.applied then   -- our release copy runs, the twin's release is not called
      local self = { _sv = { tracked_critters = {}, pasture_type = 'sheep' }, _entity = { get_player_id = function() return 'player_1' end },
                     __saved_variables = { mark_changed = noop }, get_pasture_type = function() return 'sheep' end }
      local okr, err = pcall(rel, self)
      expect(okr and c.hooks._release_existing_animals.calls == 0, 'PATCH 155 the other mod first: our _release_existing_animals runs, not the twin\'s (' .. tostring(err) .. ')')
   end
   for _, k in ipairs({ 'set_pasture_type_command', '_release_existing_animals' }) do
      c = p155('the twin in ' .. k .. ' only', { [k] = 'v1395_pastureretype.lua' })
      expect(c.refused('another mod\'s fix holds only one of') and c.slot(k) == c.other_mod[k], 'PATCH 155: the twin in one slot only: refused (' .. c.desc .. ')')
   end
   c = p155('the twin, ACE\'s module release not at 779-819', BOTH, { ace_moved = true })
   expect(c.refused('ACE\'s monkey patch is not ACE 0.9.6.22-0.9.6.22c\'s') and c.slot('set_pasture_type_command') == c.other_mod.set_pasture_type_command,
         'PATCH 155: the twin but ACE\'s monkey patch not at its span: refused (' .. c.desc .. ')')
   c = p155('another file of the other mod in both', { set_pasture_type_command = 'v9999_other.lua', _release_existing_animals = 'v9999_other.lua' })
   expect(c.refused('are not ACE 0.9.6.22-0.9.6.22c\'s'), 'PATCH 155: another file of the other mod: refused (' .. c.desc .. ')')
   for _, f in ipairs({ false, true }) do
      c = p155('switch 0, ' .. (f and 'the other mod first' or 'ours first'), f and BOTH or nil, { cfg = { ['mods.stonehearth.stonehearth_expanded_pasture_type_old_animals'] = 0 } })
      expect(c.off and c.slot('set_pasture_type_command') == (c.other_mod.set_pasture_type_command or c.F.set_pasture_type_command)
            and c.slot('_release_existing_animals') == (c.other_mod._release_existing_animals or c.F._release_existing_animals),
            'PATCH 155 switch 0 (' .. c.label .. '): off, slots unchanged (the other mod\'s fix kept) (' .. c.desc .. ')')
   end
end

-- markers needs_materials, Town part: the other mod's fix (v442_nomaterial.lua) pass-through over _check_inventory_has_building_material
do
   local TOWN_MOD, TOWN_FILE = 'stonehearth.services.server.town.town', 'stonehearth/services/server/town/town.lua'
   local MON_MOD, MON_FILE = 'stonehearth.components.building2.building_monitor', 'stonehearth/components/building2/building_monitor.lua'
   local function mk(label, file, o)
      o = o or {}
      -- o.after: the markers run after stonehearth_expanded_ace's apply (so after the other mod's install); o.no_other: no other mod
      return case(label, { markers = true, fix = 'needs_materials', cfg = o.cfg, no_other = o.no_other, setup = function(c)
         if o.after then rawget(_G, 'stonehearth_expanded_ace')._after_other.applied = true end
         c.F = span_fns(TOWN_FILE, { { '_update_build_mode_for_entity', 1182, 1210 }, { '_update_build_tasks', 1213, 1217 },
            { '_start_new_build_tasks', 1283, 1321 }, { '_check_inventory_has_building_material', 1323, 1390 },
            { 'set_requested_build_task', 1397, 1411 } })
         for k, v in pairs(c.F) do slot(TOWN_MOD, k, v) end
         if o.sibling_moved then slot(TOWN_MOD, 'set_requested_build_task', fn_in(TOWN_FILE)) end
         c.hook = counter()
         c.other_mod = file and twin_fn(file, c.hook.fn)
         if c.other_mod then slot(TOWN_MOD, '_check_inventory_has_building_material', c.other_mod) end
         local M = span_fns(MON_FILE, { { '_update_material_status', 144, 164 } })
         slot(MON_MOD, '_update_material_status', M._update_material_status)
         c.slot = function() return rawget(module(TOWN_MOD), '_check_inventory_has_building_material') end
      end })
   end
   local c = mk('no other mod', nil, { no_other = true })
   expect(c.applied and c.line('needs_materials: hammer sign for building_monitor, town') and not c.twin_text
         and c.slot() ~= c.F._check_inventory_has_building_material, 'markers Town without the other mod: applied at once, no other mod text (' .. c.desc .. ')')
   c = mk('the other mod loaded, the twin off', nil, { after = true })
   expect(c.applied and c.line('needs_materials: hammer sign for building_monitor, town') and not c.twin_text
         and c.slot() ~= c.F._check_inventory_has_building_material, 'markers Town after the other mod\'s install, the twin off: applied at once (' .. c.desc .. ')')
   -- (2026-12-12, D.0) the markers before ACE's listener (game 12-12 05:51): the Town part waits; the other mod then installs the twin
   -- over the stock function (its own check passes), ACE's trigger call returns, our apply runs and then the Town part
   c = mk('markers before the other mod\'s install')
   expect(c.applied and c.line('town (later: another mod is loaded, this part waits for its install)')
         and c.slot() == c.F._check_inventory_has_building_material, 'markers Town before the other mod\'s install: waits, the slot stays stock (' .. c.desc .. ')')
   c.hook = counter()
   c.other_mod = twin_fn('v442_nomaterial.lua', c.hook.fn)
   slot(TOWN_MOD, '_check_inventory_has_building_material', c.other_mod)
   local sea = rawget(_G, 'stonehearth_expanded_ace')
   sea._apply = function() end
   local n0 = #W.log
   radiant.events.trigger(radiant, 'stonehearth_ace:server:required_loaded')
   local later = nil
   for i = n0 + 1, #W.log do
      if W.log[i]:find('needs_materials: hammer sign for town (over another mod\'s pass-through, v442_nomaterial.lua) (another mod is loaded: this part waited for its install)', 1, true) then later = W.log[i] end
   end
   local s0 = c.slot()
   local ok0 = s0 ~= c.other_mod and pcall(s0, {})
   expect(ok0 and c.hook.calls == 1 and later ~= nil and sea.queue_after_our_apply(function() end) == false,
          'markers Town before the other mod\'s install: after our apply it goes over the twin, which still runs under ours (' .. table.concat(W.log, ' | ', n0 + 1) .. ')')
   c = mk('the other mod first (the twin)', 'v442_nomaterial.lua', { after = true })
   local s = c.slot()
   local okc = c.applied and s ~= c.other_mod and pcall(s, {})
   expect(okc and c.hook.calls == 1 and c.line('needs_materials: hammer sign for building_monitor, town (over another mod\'s pass-through, v442_nomaterial.lua)'),
         'markers Town the other mod first: wrapped over the twin, which still runs under ours (' .. c.desc .. ')')
   c = mk('the twin, set_requested_build_task not stock', 'v442_nomaterial.lua', { sibling_moved = true, after = true })
   expect(c.applied and c.line('left as stock: town (not the stock _check_inventory_has_building_material') and c.slot() == c.other_mod,
         'markers Town: the twin but a sibling not stock: town left (' .. c.desc .. ')')
   c = mk('another file of the other mod', 'v9999_other.lua', { after = true })
   expect(c.applied and c.line('left as stock: town (not the stock') and c.slot() == c.other_mod, 'markers Town: another file of the other mod: town left (' .. c.desc .. ')')
   for _, f in ipairs({ false, 'v442_nomaterial.lua' }) do
      c = mk('switch 0, ' .. (f and 'the other mod first' or 'ours first'), f or nil, { cfg = { ['mods.stonehearth_expanded_markers.needs_materials'] = 0 } })
      expect(c.off and c.slot() == (c.other_mod or c.F._check_inventory_has_building_material), 'markers switch 0 (' .. c.label .. '): off (' .. c.desc .. ')')
   end
end

-- PATCH 4 fabricate_chunk_once: the other mod kept (the twin's copy carries the twin = this bug with the twins) ---------------
do
   local FAB_KEY, FAB_FILE = 'stonehearth.ai.actions.fabrication.fabricate_chunk_action', 'stonehearth_ace/ai/actions/fabrication/fabricate_chunk_action.lua'
   local function p4(label, twin_file, o)
      o = o or {}
      return case(label, { fix = o.fix or 'fabricate_chunk_once', cfg = o.cfg, no_other = o.no_other, setup = function(c)
         local F = span_fns(FAB_FILE, { { 'start_thinking', 14, 35 }, { '_start_item_finder', 37, 100 } })
         c.sif = twin_file and twin_fn(twin_file) or F._start_item_finder
         c.cls = { name = 'fabricate chunk', start_thinking = F.start_thinking, _start_item_finder = c.sif }
         local factory = { _base_action = c.cls }
         W.mods[FAB_KEY] = factory
         W.mods['stonehearth:actions:fabricate_chunk'] = factory
         if o.fix then   -- a patch that needs PATCH 4: PATCH 4 first, as in ORDER
            c.p4 = { pcall(rawget(_G, 'stonehearth_expanded_ace')._fixes.fabricate_chunk_once) }
         end
      end })
   end
   local c = p4('the other mod installed, ours first (ACE\'s function in the slot)')
   local wl = watch_lines()
   expect(c.refused('another mod is installed (its fix of this bug is the one used)')
         and c.cls._start_item_finder == c.sif and not c.cls._stonehearth_expanded_patched
         and wl:find('fabricate_chunk_once: WARNING: the other mod\'s fix of this bug does not hold', 1, true) ~= nil,
         'PATCH 4 the other mod installed, ours first: stands down, ACE\'s function left for the twin, the check warns while the twin is not there (' .. c.desc .. ' / ' .. wl .. ')')
   c = p4('the other mod first (the twin in the slot)', 'v451_fix.lua')
   wl = watch_lines()
   expect(c.refused('another mod is installed') and c.cls._start_item_finder == c.sif
         and wl:find('fabricate_chunk_once: the other mod\'s fix of this bug holds FabricateChunk:_start_item_finder (v451_fix.lua)', 1, true) ~= nil,
         'PATCH 4 the other mod first: stands down, the twin holds the slot (' .. c.desc .. ' / ' .. wl .. ')')
   c = p4('no other mod', nil, { no_other = true })
   expect(c.applied and c.cls._start_item_finder ~= c.sif and c.cls._stonehearth_expanded_patched and not c.twin_text,
         'PATCH 4 without the other mod: applied (' .. c.desc .. ')')
   c = p4('PATCH 52 with the other mod', nil, { fix = 'fabricate_failsafe_wait' })
   expect(c.refused('needs fabricate_chunk_once (PATCH 4), which is not applied'), 'PATCH 52 with the other mod: off with PATCH 4 (' .. c.desc .. ')')
   c = p4('PATCH 52 without the other mod', nil, { fix = 'fabricate_failsafe_wait', no_other = true })
   expect(c.ok and c.p4[1] and c.p4[2] == nil and not (type(c.res) == 'string' and c.res:find('needs fabricate_chunk_once', 1, true)),
         'PATCH 52 without the other mod: PATCH 4 there, not refused for it (' .. c.desc .. ')')
end

-- PATCH 6 building_cost_cache: with the other mod the cached getter goes in at the first game loop (the other mod's fix pins ACE's getter) ---
do
   local B_KEY, B_FILE = 'stonehearth.components.building2.building', 'stonehearth_ace/monkey_patches/ace_building.lua'
   local WRITERS = { 'register_material_to_be_banked', 'unregister_material_to_be_banked', 'try_bank_resource', '_calculate_remaining_resource_cost' }
   local function p6(label, o)
      o = o or {}
      return case(label, { fix = 'building_cost_cache', cfg = o.cfg, no_other = o.no_other, setup = function(c)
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
   local c = p6('the other mod installed (either order: the twin reads ACE\'s getter, never replaces it)')
   local before_loop = c.slot('get_remaining_resource_cost') == c.F.get_remaining_resource_cost and #W.loop == c.loops + 1
   run_loops(c)
   local last = W.log[#W.log] or ''
   local g = c.slot('get_remaining_resource_cost')
   expect(c.applied and before_loop and writers_wrapped(c) and g ~= c.F.get_remaining_resource_cost and answers(g)
         and c.line('building_cost_cache: with another mod\'s fix present: the cached getter went in at the first game loop') == nil
         and last:find('building_cost_cache: with another mod\'s fix present: the cached getter went in at the first game loop, after that mod\'s install', 1, true) ~= nil,
         'PATCH 6 with the other mod: writers at once, ACE\'s getter left for the twin\'s pin until the first game loop, then ours (' .. c.desc .. ' / ' .. last .. ')')
   c = p6('the other mod installed, getter replaced before the first game loop')
   local other = fn_in('mods/some_mod/building_patch.lua')
   slot(B_KEY, 'get_remaining_resource_cost', other)
   run_loops(c)
   last = W.log[#W.log] or ''
   expect(c.applied and c.slot('get_remaining_resource_cost') == other
         and last:find('building_cost_cache: with another mod\'s fix present: NOT applied at the first game loop (Building:get_remaining_resource_cost is no longer ACE\'s', 1, true) ~= nil,
         'PATCH 6 with the other mod: a getter that is not ACE\'s at the first game loop is left (' .. c.desc .. ' / ' .. last .. ')')
   c = p6('no other mod', { no_other = true })
   g = c.slot('get_remaining_resource_cost')
   expect(c.applied and #W.loop == c.loops and g ~= c.F.get_remaining_resource_cost and answers(g) and writers_wrapped(c) and not c.twin_text,
         'PATCH 6 without the other mod: all at once, no first-game-loop step (' .. c.desc .. ')')
   c = p6('switch 0 with the other mod', { cfg = { ['mods.stonehearth.stonehearth_expanded_building_cost_cache'] = 0 } })
   expect(c.refused('switched off (mods.stonehearth.stonehearth_expanded_building_cost_cache = 0') and #W.loop == c.loops and c.slot('get_remaining_resource_cost') == c.F.get_remaining_resource_cost and not writers_wrapped(c),
         'PATCH 6 switch 0 with the other mod: off, nothing replaced, nothing for the first game loop (' .. c.desc .. ')')
   -- another mod loaded first (best-of-3): the other mod's fix (try_bank_resource) and the twin (unregister_material_to_be_banked) are
   -- pass-throughs of other bugs over ACE's writers; ours goes over them, they still run under ours (once per call), and
   -- PATCH 195 / 194 look under our writer (195 goes over the twin, its twin, since D.0; 194 does not take the twin's slot)
   local function p6_over(label, over, o)
      o = o or {}
      return case(label, { fix = 'building_cost_cache', no_other = o.no_other, setup = function(c)
         c.F, c.H = span_fns(B_FILE, { { 'get_remaining_resource_cost', 123, 149 }, { 'register_material_to_be_banked', 151, 169 },
            { 'unregister_material_to_be_banked', 171, 178 }, { 'try_bank_resource', 180, 224 }, { '_calculate_remaining_resource_cost', 300, 313 } })
         for k, v in pairs(c.F) do slot(B_KEY, k, v) end
         c.other_mod, c.hooks, c.ace_calls = {}, {}, {}
         for k, f in pairs(over) do
            local h = counter()
            c.hooks[k] = h
            c.other_mod[k] = twin_fn(f, function(...) h.fn(); return c.F[k](...) end)   -- calls the function under it once
            slot(B_KEY, k, c.other_mod[k])
         end
         for _, k in ipairs(WRITERS) do c.H[k] = function() c.ace_calls[k] = (c.ace_calls[k] or 0) + 1; return k end end
         c.loops = #W.loop
         c.slot = function(n) return rawget(module(B_KEY), n) end
      end })
   end
   local OVER = { try_bank_resource = 'v908_bankreturn.lua', unregister_material_to_be_banked = 'v679_release_signal.lua' }
   c = p6_over('the other mod first (the twins in the writer slots)', OVER)
   local ace = rawget(_G, 'stonehearth_expanded_ace')
   local under = ace._building_cost_under or {}
   local calls_ok = c.applied
   for k in pairs(OVER) do
      local self = { _stonehearth_expanded_cost_cache = {} }
      local okw, r = pcall(c.slot(k), self, 1)
      calls_ok = calls_ok and okw and r == k and c.hooks[k].calls == 1 and c.ace_calls[k] == 1 and self._stonehearth_expanded_cost_cache == nil
            and c.slot(k) ~= c.other_mod[k] and c.slot(k) == ace._building_cost_writers[k] and under[k] == c.other_mod[k]
   end
   expect(calls_ok and writers_wrapped(c) and under.register_material_to_be_banked == c.F.register_material_to_be_banked
         and c.line('building_cost_cache: on (another mod loaded first: the cache\'s writer wrappers go over its pass-throughs of other bugs: ')
         and c.line('unregister_material_to_be_banked (v679_release_signal.lua)') and c.line('try_bank_resource (v908_bankreturn.lua)'),
         'PATCH 6 the other mod first: applied over the twins, each runs once under ours with ACE\'s under it, the cache dropped (' .. c.desc .. ')')
   run_loops(c)
   g = c.slot('get_remaining_resource_cost')
   expect(g ~= c.F.get_remaining_resource_cost and answers(g), 'PATCH 6 the other mod first: the cached getter goes in at the first game loop (' .. c.desc .. ')')
   -- D.0 (2026-12-12): PATCH 195 goes over the twin, seen under our writer; ACE's own function checked in ACE's module
   slot('stonehearth_ace.monkey_patches.ace_building', 'unregister_material_to_be_banked', c.F.unregister_material_to_be_banked)
   local writer_before = c.slot('unregister_material_to_be_banked')
   local log_before = #W.log
   local ok195, r195 = pcall(ace._fixes.material_release_costs_changed)
   local log195 = table.concat(W.log, ' / ', log_before + 1)
   expect(ok195 and r195 == nil and writer_before == (ace._building_cost_writers or {}).unregister_material_to_be_banked
         and c.slot('unregister_material_to_be_banked') ~= writer_before
         and log195:find('; with another mod\'s fix present: ours goes over its fix of the same bug (v679_release_signal.lua), which then finds no booking', 1, true) ~= nil,
         'PATCH 195 after PATCH 6 over the twin: goes over the twin, seen under our writer (' .. tostring(r195) .. ')')
   slot('stonehearth_ace:actions:fabrication:drop_off_building_material', 'run',
         span_fns('stonehearth_ace/ai/actions/fabrication/drop_off_building_material.lua', { { 'run', 11, 29 } }).run)
   local ok194, r194 = pcall(ace._fixes.drop_off_bank_after_putdown)
   expect(ok194 and type(r194) == 'string' and r194:find('Building:try_bank_resource is not the ACE', 1, true) ~= nil,
         'PATCH 194 after PATCH 6 over the twin: refused (our writer sits over the other mod\'s, not ACE\'s) (' .. tostring(r194) .. ')')
   c = p6_over('the other mod first (the twin only)', { try_bank_resource = 'v908_bankreturn.lua' })
   ok195, r195 = pcall(rawget(_G, 'stonehearth_expanded_ace')._fixes.material_release_costs_changed)
   expect(c.applied and c.line('try_bank_resource (v908_bankreturn.lua))') and ok195 and r195 == nil,
         'PATCH 6 over the twin only: applied; PATCH 195 then goes over our writer of ACE\'s unregister (' .. c.desc .. ' / ' .. tostring(r195) .. ')')
   c = p6_over('the other mod first (the twin\'s census)', { try_bank_resource = 'v908_census.lua' })
   expect(c.applied and c.line('try_bank_resource (v908_census.lua))'), 'PATCH 6 over the twin\'s census: applied (' .. c.desc .. ')')
   for _, r in ipairs({ { 'another file of the other mod in try_bank_resource', { try_bank_resource = 'v9999_other.lua' } },
                        { 'the twin in register_material_to_be_banked', { register_material_to_be_banked = 'v908_bankreturn.lua' } },
                        { 'the twin in try_bank_resource', { try_bank_resource = 'v679_release_signal.lua' } } }) do
      c = p6_over(r[1], r[2])
      expect(c.refused('(ace_building.lua:123-149, 151-224, 300-313; another mod\'s pass-throughs accepted)') and not writers_wrapped(c)
            and #W.loop == c.loops, 'PATCH 6: ' .. r[1] .. ': refused, nothing replaced (' .. c.desc .. ')')
   end
   c = p6_over('no other mod, the twin\'s file in try_bank_resource', { try_bank_resource = 'v908_bankreturn.lua' }, { no_other = true })
   expect(c.refused('(ace_building.lua:123-149, 151-224, 300-313)') and not writers_wrapped(c), 'PATCH 6 without the other mod: an other-mod-named function is not accepted (' .. c.desc .. ')')
end

if fails > 0 then
   print(string.format('FAILED: %d of %d checks', fails, checks))
   os.exit(1)
end
print(string.format('PASS (%d checks: PATCH 21 / 23 / 26 / 38 / 42 / 115 / 155 and the markers Town part, ours first, the other mod first, refused, switch 0; PATCH 4 / 70 kept for the other mod; PATCH 2 / 48 / 122 in place of the twins; PATCH 3 / 6 with the other mod)', checks))

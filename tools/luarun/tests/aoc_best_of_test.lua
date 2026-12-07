-- Offline test for aoc-best-of (docs\aoc_best_of.md): with AOC (All Of The Compute), one fix per bug, the better one, in
-- either load order. Generic: every mod file is loaded on a permissive world (any class a fix asks for is a table whose
-- functions come from a chunk named like the game's file), and the slot functions under test are stand-ins defined in a
-- chunk named like AOC's patch file (our own one-line functions, not AOC's code): what the slot checks read.
-- The expected AOC file per fix is listed here on its own (not read from the mod files).
--  A pair rows (bugfix server, client, aifix, ACE): AOC's file in the slot -> "AOC's <id> fix of this bug holds ...";
--    the game's own function, or a function from another AOC file, in the slot -> no AOC stand-down (ours goes on to its
--    own stock check: ours first, AOC's check then skips AOC's)
--  B a whole apply with AOC installed (its global, and in the mod list): the keep rows say "AOC is installed", the rows
--    without an AOC fix (N) and the pair rows do not; the ace rows only in a game with ACE
--  C the slot check at the first game loop: AOC's fix in the slot -> "holds", another AOC file -> "another AOC patch",
--    the game's function -> WARNING (ACE file: PATCH 65 / 76 / 83 likewise)
--  D ACE: PATCH 35 adds no counting wrapper with AOC; PATCH 36 gives nothing back while AOC's V-908 holds
--    try_bank_resource
--  E ACE eggs: ours run in either order (PATCH 197 on by default): AOC first, PATCH 100 takes _create_egg from AOC's
--    V-842 / V-1160 (only from those, and only with ACE's start_hunt); the switches keep their meaning
-- Usage: luarun.exe <lua dll> aoc_best_of_test.lua <bugfix_server.lua> <bugfix_client.lua> <aifix_server.lua>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = bf_holds | bf_file | bf_keep | bf_ace | bf_check | cl_holds | ai_holds | ace_holds | ace_p35 | ace_p36 | ace_p36_under | ace_watch |
--              ace_egg | ace_egg_start | ace_egg197
--              (each breaks one part): must FAIL
local BF_PATH, CL_PATH, AI_PATH, ACE_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SRC = { bf = read(BF_PATH), cl = read(CL_PATH), ai = read(AI_PATH), ace = read(ACE_PATH) }
local MUTATIONS = {
   bf_holds = { 'bf', "function AOCP.holds(fn, file)\n   if type(fn) ~= 'function'", "function AOCP.holds(fn, file)\n   if true" },
   bf_file = { 'bf', "{ 'v995_realtime_clock.lua' }", "{ 'v995_clock.lua' }" },
   bf_keep = { 'bf', "   return 'AOC is installed'\nend\n-- After a fix found its class", "   return nil\nend\n-- After a fix found its class" },
   bf_ace = { 'bf', "(row.mode == 'ace' and not AOCP.ace())", 'false' },
   bf_check = { 'bf', 'if ok and AOCP.holds(fn, file) then', 'if ok then' },
   cl_holds = { 'cl', "function AOCP.holds(fn, file)\n   if type(fn) ~= 'function'", "function AOCP.holds(fn, file)\n   if true" },
   ai_holds = { 'ai', "function AOCP.holds(fn, file)\n   if type(fn) ~= 'function'", "function AOCP.holds(fn, file)\n   if true" },
   ace_holds = { 'ace', "local function aoc_holds(fn, aoc_file)\n   if type(fn) ~= 'function'", "local function aoc_holds(fn, aoc_file)\n   if true" },
   ace_p35 = { 'ace', "local RD = rawget(_G, 'aoc') == nil and radiant.mods.require", 'local RD = radiant.mods.require' },
   ace_p36 = { 'ace', "if aoc_holds(bank, 'v908_bankreturn.lua') then", 'if false then' },
   ace_p36_under = { 'ace', 'bank = cu and cu.try_bank_resource', 'bank = bank' },
   ace_watch = { 'ace', 'if ok and aoc_holds(fn, w.file) then', 'if false then' },
   ace_egg = { 'ace', "local over_aoc = aoc_holds(EH._create_egg, 'v1160_eggplace.lua') or aoc_holds(EH._create_egg, 'v842_eggspacing.lua')", 'local over_aoc = false' },
   ace_egg_start = { 'ace', "if not same_span(EH.start_hunt, EGG_ACE_FILE, 52, 71) then\n         return 'AOC", "if false then\n         return 'AOC" },
   ace_egg197 = { 'ace', "opted_in('stonehearth_expanded_egg_hunt_spacing', 1)", "opted_in('stonehearth_expanded_egg_hunt_spacing', 0)" },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local s, e = SRC[m[1]]:find(m[2], 1, true)
   assert(s and not SRC[m[1]]:find(m[2], e + 1, true), 'mutation did not apply (or not unique): ' .. m[2])
   SRC[m[1]] = SRC[m[1]]:sub(1, s - 1) .. m[3] .. SRC[m[1]]:sub(e + 1)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, checks = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function noop() end

-- functions defined in a chunk with a given name: the game's file, or AOC's patch file (a stand-in of our own)
local function fn_in(chunk) return assert(loadstring('return function(...) return nil end', '@' .. chunk))() end
local function aoc_fn(file) return fn_in('aoc/patches/' .. file) end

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
   W = { log = {}, mods = {}, cfg = opts.cfg or {}, loop = {}, listeners = {}, modlist = opts.modlist or { 'stonehearth', 'radiant' } }
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_bugfix_client, _G.stonehearth_expanded_aifix, _G.stonehearth_expanded_ace = nil, nil, nil, nil
   _G.aoc = opts.aoc and {} or nil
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
local function load(which, chunk, global)
   assert(loadstring(SRC[which], '@' .. chunk))()
   return assert(rawget(_G, global), global .. ' not made')
end
local function load_bf() return load('bf', 'stonehearth/stonehearth_expanded/bugfix_server.lua', 'stonehearth_expanded_bugfix') end
local function load_cl() return load('cl', 'stonehearth/stonehearth_expanded/bugfix_client.lua', 'stonehearth_expanded_bugfix_client') end
local function load_ai() return load('ai', 'stonehearth/stonehearth_expanded/aifix_server.lua', 'stonehearth_expanded_aifix') end
local function load_ace() return load('ace', 'stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua', 'stonehearth_expanded_ace') end
local function logged(pattern) for _, l in ipairs(W.log) do if l:find(pattern, 1, true) then return l end end return nil end
local function run_fix(m, name)
   local fn = (m._late_test and m._late_test[name]) or m._fixes[name]
   if type(fn) ~= 'function' then return false, 'no fix ' .. name end
   return pcall(fn)
end
local function says_aoc_holds(res, id, file)
   return type(res) == 'string' and res:find('AOC\'s ' .. id .. ' fix of this bug holds', 1, true) ~= nil
         and res:find('aoc/patches/' .. file, 1, true) ~= nil
end
local function mentions_aoc(res) return type(res) == 'string' and (res:find('AOC', 1, true) ~= nil) end

-- A: pair rows. slots: { module, method } or a function(slot_fn) that places it ------------------------------------------
local BF_PAIRS = {
   { 'clock_repair', 'V-995', 'v995_realtime_clock.lua', 'radiant.controllers.time_tracker_controller', 'increment_now' },
   { 'cooldown_stall', 'V-376', 'v376_waiter.lua', 'stonehearth.ai.actions.combat.wait_for_global_attack_cooldown_action', 'start_thinking' },
   -- (death_effect_unplaced, combat_music_threat: since aoc-best-of-2 (d) ours runs when AOC loaded first too: over V-689 /
   -- taking the slot from V-926; their cases are in aoc_best_of2_bf_test)
   { 'target_table_untrace', 'z5', 'v290_wins.lua', 'stonehearth.components.target_tables.target_table', 'clear' },
   { 'faction_destroyed_listeners', 'V-926 / V-1277', 'v926_workermusic.lua', 'stonehearth.services.server.population.population_faction', '_update_threat_level' },
   { 'feed_data_missing', 'V-1121', 'v1120_dashguards.lua', 'stonehearth.ai.actions.pasture_animal.eat_feed_adjacent_action', 'run' },
   { 'ladder_worker_unplaced', 'V-1120', 'v1120_dashguards.lua', 'stonehearth.ai.actions.build_ladder_adjacent_action', 'run' },
   -- (combat_shuffle_level, combat_shuffle_offworld: since aoc-best-of-2 (runner 7, 28 B) ours runs when AOC loaded first too: over
   -- V-180 / V-1407; their cases are in aoc_best_of2_bf_test)
   { 'panic_second_threat', 'V-1057', 'v1057_panicowner.lua', 'stonehearth.ai.actions.combat.panic_watcher_action', '_set_panicking' },
   { 'safety_point_shared', 'V-1115', 'v1115_alarmbanner.lua', function(fn)
        local f = module('stonehearth.ai.actions.town_alert.run_to_safety_action')   -- a compound action: the class is its base action
        rawset(f, '_activity_sequence', {})
        rawset(f, '_base_action', { start = fn, start_thinking = fn_in('stonehearth/ai/actions/town_alert/run_to_safety_action.lua') })
     end },
   { 'opinion_keep_extreme', 'V-554', 'v554_opinionated.lua', 'stonehearth.data.traits.opinionated.opinionated_trait', '_get_extreme_sentiment' },
   { 'desires_tracker_log_warn', 'V-1224', 'v1224_logwarn.lua', 'stonehearth.services.server.inventory.desires_tracker', 'unrequest_material' },
   { 'daily_report_bulletin_pair', 'V-1238', 'v1238_dailyreportpair.lua', 'stonehearth.data.gm.campaigns.game_events.arcs.trigger.game_events.encounters.daily_report_script', 'destroy' },
   { 'worldgen_flora_leftovers', 'V-1227', 'v1227_floraorphan.lua', 'stonehearth.services.server.world_generation.landscaper', 'place_flora' },
   { 'commands_restore_state', 'V-661', 'v661_cmdrestore.lua', 'stonehearth.components.commands.commands_component', 'restore' },
   { 'titan_summon_cancel', 'V-505', 'v505_titancancel.lua', 'stonehearth.services.server.game_master.controllers.encounters.wait_for_requirements_met_encounter', '_create_cancellation_listener' },
   { 'player_color_release', 'V-621', 'v621_colorfree.lua', 'stonehearth.services.server.client_state.client_state_service', 'remove_player' },
   { 'remove_children_gone', 'V-1281', 'v1281_childgone.lua', function(fn) radiant.entities = { remove_all_children = fn } end },
   { 'storage_filter_dead_item', 'V-1345', 'v1343_steam.lua', 'stonehearth.components.storage.storage_component', '_filter_item' },
   { 'join_combat_offworld', 'V-1302', 'v1282_stab.lua', 'stonehearth.ai.actions.combat.join_combat_action', '_update_think_output' },
   { 'reembark_reject_once', 'V-1355', 'v1355_reembark_no.lua', 'stonehearth.services.server.game_master.controllers.encounters.reembarkation_encounter', '_on_reject' },
   { 'calendar_whole_units', 'V-1056', 'v1097_world.lua', 'stonehearth.services.server.calendar.calendar_service', 'get_converted_elapsed_time' },
   { 'hostility_memo_dead', 'V-752', 'v733_memory.lua', 'stonehearth.services.server.population.population_faction', '_get_threat_level' },
   { 'trade_release_once', 'V-1496', 'v1496_closed_trade.lua', 'stonehearth.services.server.trade.trade', 'destroy' },
   { 'trade_empty_request', 'V-1498', 'v1498_trade_requests.lua', 'stonehearth.services.server.trade.trade', 'remove_requests' },
   { 'sales_shelf_root_quality', 'V-1349', 'v1348_trade.lua', 'stonehearth.components.player_market_stall.player_market_stall_component', 'sell_next_items' },
}
local CL_PAIRS = {
   { 'stairs_rotate_left', 'V-519', 'v519_stairsrotate.lua', 'stonehearth.services.client.building.stairs_tool', '_on_keyboard_event' },
   { 'party_outline_release', 'V-729', 'v729_partyhilight.lua', 'stonehearth.services.client.party_editor.party_editor_service', '_update_parties' },
   { 'ambient_same_track', 'V-1223', 'v1223_samesound.lua', 'stonehearth.services.client.sound.sound_service', '_update_music_channel' },
}
local AI_PAIRS = {
   { 'ai_position_check', 'z20', 'v340_wins.lua', 'stonehearth.components.ai.ai_component', '_on_position_changed' },
   { 'appeal_sample_radius', 'V-1328', 'v1326_recurring.lua', 'stonehearth.components.appeal.appeal_component', '_get_surrounding_items' },
   { 'appeal_seen_items', 'V-278', 'v278_census.lua', 'stonehearth.components.appeal.appeal_component', '_check_and_reveal_preferences' },
   { 'appeal_noop_mark', 'V-873', 'v873_appealmark.lua', 'stonehearth.components.appeal.appeal_component', '_sample_environment' },
   { 'space_ray_skip', 'V-1326', 'v1326_recurring.lua', 'stonehearth.ai.observers.open_space_observer', '_raycast_base' },
}
local ACE_PAIRS = {
   { 'field_sky_rays', 'V-1482 / V-156', 'v156_ray.lua', 'stonehearth.ai.lib.raycast_lib', 'is_sight_blocked' },
   { 'fish_trap_setup_destroyed', 'V-1282', 'v1282_stab.lua', 'stonehearth_ace.components.fish_trap.fish_trap_component', '_perform_server_setup' },
   { 'harvest_crop_gone_ace', 'V-1464', 'v1464_harvestguard.lua', 'stonehearth.ai.actions.harvest_crop_adjacent', '_harvest_one_time' },
   { 'water_top_layer_height_ace', 'V-1343', 'v1343_steam.lua', 'stonehearth.components.water.water_component', '_remove_from_region_impl' },
   { 'jacko_raycast_require', 'V-1396', 'v1396_jackoraycast.lua', 'stonehearth.data.gm.campaigns.kitties.arcs.trigger.kitties.encounters.jacko_script', '_start_protecting' },
   { 'vine_season_first_model', 'V-1490', 'v1490_vine_season.lua', 'stonehearth_ace.components.vine.vine_component', 'post_activate' },
   { 'engineer_recipe_texts', 'V-1321', 'v1321_data.lua', 'stonehearth.services.server.job.job_info_controller', '_initialize_recipe_data' },
   { 'elbezar_return_edge', 'V-1287', 'v1321_data.lua', 'stonehearth.services.server.game_master.controllers.encounters.dialog_tree_encounter', '_on_dialog_tree_choice' },
   { 'building_demolish_exact_stacks', 'V-1348', 'v1348_trade.lua', 'stonehearth.components.building2.building_destruction_job', '_create_banked_resource_entities' },
   { 'healer_clear_no_patient', 'V-1487', 'v1487_heal_release.lua', 'stonehearth.ai.observers.find_healable_target_observer', '_heal_target' },
   { 'transform_one_roll', 'V-1401', 'v1401_transformloot.lua', 'stonehearth_ace.components.transform.transform_component', '_place_additional_items' },
   { 'maintain_auto_order_items', 'V-1284', 'v1284_merch.lua', 'stonehearth.components.workshop.craft_order_list', 'request_order_of' },
   { 'pet_owner_real_pets', 'V-1313', 'v1313_petowner.lua', 'stonehearth_ace.call_handlers.pet_call_handler', 'set_pet_owner' },
   { 'sales_shelf_root_quality', 'V-1349', 'v1348_trade.lua', 'stonehearth.components.player_market_stall.player_market_stall_component', 'sell_next_items' },
   -- (builder_material_rerate left this list with runner 8, 2026-12-05: it stands down whenever AOC is installed;
   -- aoc_best_of2_ace_test has its rows)
}
local CFG_ON = { ['mods.stonehearth_expanded_aifix.space_ray_skip'] = true, ['mods.stonehearth.stonehearth_expanded_builder_material_rerate'] = 1 }
local function place(row, fn)
   if type(row[4]) == 'function' then row[4](fn) else rawset(module(row[4]), row[5], fn) end
end
local function pair_case(loader, row, slot_fn, opts)
   world({ aoc = true, cfg = CFG_ON, modlist = { 'stonehearth', 'radiant', 'aoc' }, ace = opts and opts.ace })
   place(row, slot_fn)
   local m = loader()
   local ok, res = run_fix(m, row[1])
   return ok, res
end
local function pairs_part(tag, loader, rows, opts)
   for _, row in ipairs(rows) do
      local name, id, file = row[1], row[2], row[3]
      local ok, res = pair_case(loader, row, aoc_fn(file), opts)
      expect(ok and says_aoc_holds(res, id, file), tag .. ' ' .. name .. ': AOC\'s ' .. file .. ' in the slot: ours stands down for AOC\'s ' .. id .. ' (got ' .. tostring(res) .. ')')
      -- the same with a path as Windows may give it
      ok, res = pair_case(loader, row, fn_in('mods\\aoc\\patches\\' .. file), opts)
      expect(ok and says_aoc_holds(res, id, file), tag .. ' ' .. name .. ': a backslash path to AOC\'s file is recognised too (got ' .. tostring(res) .. ')')
      ok, res = pair_case(loader, row, fn_in('stonehearth/some_game_file.lua'), opts)
      expect(ok and not mentions_aoc(res), tag .. ' ' .. name .. ': the game\'s function in the slot (ours first): no AOC stand-down (got ' .. tostring(res) .. ')')
      ok, res = pair_case(loader, row, aoc_fn('v9999_another_fix.lua'), opts)
      expect(ok and not mentions_aoc(res), tag .. ' ' .. name .. ': another AOC file in the slot: no stand-down for this bug (got ' .. tostring(res) .. ')')
   end
end
pairs_part('bugfix', load_bf, BF_PAIRS)
pairs_part('client', load_cl, CL_PAIRS)
pairs_part('aifix', load_ai, AI_PAIRS)
pairs_part('ace', load_ace, ACE_PAIRS, { ace = true })

-- dispatch_abandon_keep: in a game without ACE, AOC's V-547 (with V-546's _on_abandon) as a pair; with ACE, AOC's alone
do
   local DQ = 'stonehearth.services.server.game_master.controllers.encounters.dispatch_quest_encounter'
   for _, file in ipairs({ 'v547_dispatch_abandon.lua', 'v546_onceonly.lua' }) do
      local ok, res = pair_case(load_bf, { 'dispatch_abandon_keep', 'V-547', file, DQ, '_on_abandon' }, aoc_fn(file))
      expect(ok and says_aoc_holds(res, 'V-547', file), 'dispatch_abandon_keep without ACE: AOC\'s ' .. file .. ' holds _on_abandon (got ' .. tostring(res) .. ')')
   end
   local ok, res = pair_case(load_bf, { 'dispatch_abandon_keep', 'V-547', 'x', DQ, '_on_abandon' }, fn_in('stonehearth/x.lua'))
   expect(ok and not mentions_aoc(res), 'dispatch_abandon_keep without ACE, the game\'s _on_abandon: ours goes on (got ' .. tostring(res) .. ')')
end

-- B: a whole apply with AOC installed --------------------------------------------------------------------------------------
local BF_KEEP = { 'missing_effect', 'threat_menace_listener', 'healer_observer_cleanup', 'campaign_subtype_late',
                  'sleep_interrupted_rest', 'path_backoff_per_target', 'social_value_missing', 'combat_keep_backpack', 'talk_under_orders',
                  'backpack_unload_wait', 'task_start_backpack', 'backpack_to_storage', 'speed_cap', 'cancel_rescue_task',
                  'ladder_builder_requests' }
local BF_ACE = { 'chase_repath', 'permit_earliest_expiry', 'nearby_items_early_end', 'attributes_untyped_entries',
                 'jungle_day_restore', 'ingredient_pack_match' }   -- (aoc-best-of-3: the last two ace rows again, V-369 / V-1342)
-- aoc-best-of-2: ours runs with AOC, with and without ACE (aoc_best_of2_bf_test has the AOC-first slot cases)
local BF_RUN2 = { 'heal_score_gone', 'fixture_ghost_cancel' }
local BF_NONE = { 'ai_destroyed_task_group', 'stale_target_drop', 'drop_all_once', 'rescue_order_done', 'raider_give_up',
                  'ingredient_no_conversation', 'nearby_search_early_finish', 'jungle_day_repeat', 'gift_letter_expiry',
                  'gift_letter_expired_repair', 'formation_speed_nan', 'pasture_feed_spot', 'lent_worker_items', 'territory_batch',
                  'raid_count_after_load', 'food_quality_first', 'party_attack_hostile_only', 'build_site_drops', 'sleep_off_build_site',
                  'wrong_material_backpack', 'idle_drop_grace', 'unreachable_storage_warning', 'kite_finish', 'order_hold',
                  'party_spot_fallback', 'topo_probe', 'water_top_layer_height', 'sleep_alarm_sweep', 'harvest_crop_gone',
                  'blueprint_fixup', 'storage_count_repair', 'tracker_quality_loop', 'teleport_cooldown_alarm',
                  'immigrant_fallback_restore', 'level_cap_on_big_xp', 'stairs_material_change' }
local function apply_all(loader, opts)
   world({ aoc = opts.aoc, ace = opts.ace, cfg = CFG_ON, modlist = opts.modlist })
   local m = loader()
   if W.listeners['radiant:required_loaded'] then W.listeners['radiant:required_loaded']() end
   if opts.ace_event and W.listeners['stonehearth_ace:server:required_loaded'] then W.listeners['stonehearth_ace:server:required_loaded']() end
   return m
end
local function result_line(name)
   for _, l in ipairs(W.log) do
      local rest = l:match(': ' .. name:gsub('%p', '%%%0') .. ': (.*)$')
      if rest and (rest:find('^applied') or rest:find('^NOT applied')) then return rest end
   end
   return nil
end
local function says_installed(name) local r = result_line(name); return r ~= nil and r:find('NOT applied (AOC is installed', 1, true) == 1 end
do
   apply_all(load_bf, { aoc = true, modlist = { 'stonehearth', 'radiant', 'aoc' } })
   for _, name in ipairs(BF_KEEP) do expect(says_installed(name), 'apply with AOC: ' .. name .. ' (keep) stands down: ' .. tostring(result_line(name))) end
   for _, name in ipairs(BF_RUN2) do
      expect(result_line(name) ~= nil and not says_installed(name), 'apply with AOC: ' .. name .. ' does not stand down for AOC: ' .. tostring(result_line(name)))
   end
   for _, name in ipairs(BF_NONE) do
      expect(result_line(name) ~= nil and not says_installed(name), 'apply with AOC: ' .. name .. ' (no AOC fix) does not stand down for AOC: ' .. tostring(result_line(name)))
   end
   for _, row in ipairs(BF_PAIRS) do
      expect(result_line(row[1]) ~= nil and not says_installed(row[1]), 'apply with AOC: ' .. row[1] .. ' (pair) does not stand down for AOC being installed: ' .. tostring(result_line(row[1])))
   end
   for _, name in ipairs(BF_ACE) do
      expect(result_line(name) ~= nil and not says_installed(name), 'apply with AOC, no ACE: ' .. name .. ' (ace) does not stand down: ' .. tostring(result_line(name)))
   end
   -- C: the slot check of the keep rows at the first game loop
   local AOCP = stonehearth_expanded_bugfix._aocp
   expect(#W.loop >= 1 and type(AOCP) == 'table' and #AOCP.order >= 4, 'apply with AOC: the slot check is registered for the first game loop (' .. tostring(AOCP and #AOCP.order) .. ' slots)')
   rawset(module('stonehearth.ai.observers.avoid_threatening_entities_observer'), '_observe_threat', aoc_fn('v120_wins.lua'))
   rawset(module('stonehearth.ai.actions.find_path_to_entity'), 'start_thinking', aoc_fn('v784_reachbackoff.lua'))
   local before = #W.log
   AOCP.check()
   local function line(prefix) for i = before + 1, #W.log do if W.log[i]:find(prefix, 1, true) then return W.log[i] end end return nil end
   expect(line('threat_menace_listener: AOC\'s k3 fix holds AvoidThreateningEntities:_observe_threat (aoc/patches/v120_wins.lua)') ~= nil, 'slot check: AOC\'s k3 in the slot: "holds"')
   expect(line('path_backoff_per_target: FindPathToEntity:start_thinking is held by another AOC patch') ~= nil, 'slot check: another AOC file in the slot: "another AOC patch"')
   expect(line('combat_keep_backpack: WARNING: AOC\'s V-839 fix does not hold') ~= nil, 'slot check: the game\'s function in the slot: WARNING')
   expect(line('missing_effect:') == nil, 'slot check: a keep row without a slot to look at is not checked')

   apply_all(load_bf, { aoc = true, ace = true, modlist = { 'stonehearth', 'radiant', 'stonehearth_ace', 'aoc' } })
   for _, name in ipairs(BF_ACE) do expect(says_installed(name), 'apply with AOC and ACE: ' .. name .. ' (ace) stands down: ' .. tostring(result_line(name))) end
   for _, name in ipairs(BF_RUN2) do
      expect(result_line(name) ~= nil and not says_installed(name), 'apply with AOC and ACE: ' .. name .. ' does not stand down for AOC: ' .. tostring(result_line(name)))
   end

   apply_all(load_bf, { aoc = false })
   for _, name in ipairs(BF_KEEP) do expect(result_line(name) ~= nil and not says_installed(name), 'apply without AOC: ' .. name .. ' does not stand down: ' .. tostring(result_line(name))) end
   expect(#stonehearth_expanded_bugfix._aocp.order == 0, 'apply without AOC: no slot check')
end
do   -- client and aifix
   apply_all(load_cl, { aoc = true })
   expect(says_installed('path_redraw_skip'), 'client with AOC: path_redraw_skip (keep) stands down: ' .. tostring(result_line('path_redraw_skip')))
   for _, name in ipairs({ 'combat_music_hold', 'client_has_buff', 'presence_beacon_wait', 'stairs_rotate_left', 'party_outline_release', 'ambient_same_track' }) do
      expect(result_line(name) ~= nil and not says_installed(name), 'client with AOC: ' .. name .. ' does not stand down for AOC being installed: ' .. tostring(result_line(name)))
   end
   apply_all(load_ai, { aoc = true })
   for _, name in ipairs({ 'task_wait_wake', 'task_listen_index', 'recipe_listen_one', 'ipf_lease_index' }) do   -- (ipf: keep again since aoc-best-of-3)
      expect(says_installed(name), 'aifix with AOC: ' .. name .. ' (keep) stands down: ' .. tostring(result_line(name)))
   end
   -- aoc-best-of-2: the later rows are decided at the first game loop (aoc_best_of2_ai_test has those cases)
   for _, name in ipairs({ 'path_tostring_cut', 'subject_no_stream' }) do
      expect(logged(name .. ': AOC is installed: decided at the first game loop') ~= nil and result_line(name) == nil,
            'aifix with AOC: ' .. name .. ' (later) is decided at the first game loop: ' .. tostring(result_line(name)))
   end
   for _, name in ipairs({ 'pet_friend_scan', 'mob_reuse', 'tracker_loop', 'ai_position_check', 'appeal_sample_radius', 'appeal_seen_items', 'appeal_noop_mark', 'space_ray_skip' }) do
      expect(result_line(name) ~= nil and not says_installed(name), 'aifix with AOC, no ACE: ' .. name .. ' does not stand down for AOC being installed: ' .. tostring(result_line(name)))
   end
   apply_all(load_ai, { aoc = true, ace = true })
   expect(says_installed('tracker_loop'), 'aifix with AOC and ACE: tracker_loop (ace) stands down: ' .. tostring(result_line('tracker_loop')))
end

-- ACE: rows without an AOC fix; PATCH 65 / 76 / 83 stand down for AOC's better fix, with the slot check ----------------------
do
   local ACE_NONE = { 'ai_destroyed_task_group', 'pass_out_off_build_site', 'drop_equipment_off_build_site', 'idle_drop_grace_ace', 'kite_path_grid_ace' }
   for _, name in ipairs(ACE_NONE) do
      world({ aoc = true, ace = true, cfg = CFG_ON })
      local m = load_ace()
      local ok, res = run_fix(m, name)
      expect(ok and not (type(res) == 'string' and res:find('AOC is installed', 1, true)), 'ACE ' .. name .. ' (no AOC fix): no stand-down for AOC (got ' .. tostring(res) .. ')')
   end
   -- (PATCH 65 stands down for AOC only with PATCH 204 place_turned_envelope off: with 204 on it does both of AOC's
   -- V-936 copy's fixes and runs: ace_aoc_missing_test has those cases)
   local cfg_65 = {}
   for k, v in pairs(CFG_ON) do cfg_65[k] = v end
   cfg_65['mods.stonehearth.stonehearth_expanded_place_turned_envelope'] = 0
   world({ aoc = true, ace = true, cfg = cfg_65 })
   local m = load_ace()
   local WATCH = {
      { 'universal_storage_transfer_typo', 'stonehearth_ace.services.server.universal_storage.universal_storage', '_transfer_all_queued_items', 'v080_wins.lua', 's9b / V-526' },
      { 'place_on_structure_recheck', 'stonehearth.ai.actions.place_carrying_on_structure_adjacent_action', 'run', 'v936_envelopeturn.lua', 'V-1128 / V-936' },
      { 'pi_filter_native', 'stonehearth_ace.ai.actions.periodic_interaction.periodic_interaction_current_action', 'start_thinking', 'v113_shadow.lua', 'V-113' },
      -- aoc-best-of-3: AOC kept (aoc_best_of2_ace_test has their slot cases)
      { 'shop_stock_lookup', 'stonehearth.services.server.shop.shop', '_item_matches_inventory_spec', 'v355_shop_uri.lua', 'V-355 (with V-1132 / V-648)' },
      { 'cistern_roof_recheck', 'stonehearth_ace.components.water_tools.water_sponge_component', '_startup', 'v368_cistern.lua', 'V-368' },
      { 'jungle_day_repeat', 'stonehearth.components.buffs.buff', '_create_script_controller', 'v369_sproutingowner.lua', 'V-369' },
      { 'sleep_alarm_sweep_ace', 'stonehearth.ai.actions.sleeping.goto_sleep_action', 'start_thinking', 'v1420_sleep_alarms.lua', 'V-1420' },
   }
   for _, w in ipairs(WATCH) do
      local ok, res = run_fix(m, w[1])
      expect(ok and type(res) == 'string' and res:find('AOC is installed', 1, true) == 1, 'ACE ' .. w[1] .. ' with AOC: stands down (got ' .. tostring(res) .. ')')
   end
   rawset(module(WATCH[1][2]), WATCH[1][3], aoc_fn(WATCH[1][4]))
   rawset(module(WATCH[2][2]), WATCH[2][3], aoc_fn('v1999_other.lua'))
   rawset(module(WATCH[7][2]), WATCH[7][3], aoc_fn(WATCH[7][4]))
   local before = #W.log
   m._aoc_watch.check()
   local function line(prefix) for i = before + 1, #W.log do if W.log[i]:find(prefix, 1, true) then return W.log[i] end end return nil end
   expect(line('universal_storage_transfer_typo: AOC\'s s9b / V-526 fix holds') ~= nil, 'ACE slot check: AOC\'s fix in the slot: "holds"')
   expect(line('place_on_structure_recheck: PlaceItemOnStructureAdjacent:run is held by another AOC patch') ~= nil, 'ACE slot check: another AOC file: "another AOC patch"')
   expect(line('pi_filter_native: WARNING') ~= nil, 'ACE slot check: the game\'s function: WARNING')
   expect(line('sleep_alarm_sweep_ace: AOC\'s V-1420 fix holds GoToSleep:start_thinking (aoc/patches/v1420_sleep_alarms.lua)') ~= nil, 'ACE slot check: V-1420 in GoToSleep:start_thinking: "holds"')
   expect(line('shop_stock_lookup: WARNING') ~= nil and line('cistern_roof_recheck: WARNING') ~= nil and line('jungle_day_repeat: WARNING') ~= nil,
         'ACE slot check: the aoc-best-of-3 keep rows are checked (WARNING with the game\'s function)')
   world({ aoc = false, ace = true, cfg = CFG_ON })
   m = load_ace()
   local ok, res = run_fix(m, 'universal_storage_transfer_typo')
   expect(ok and not mentions_aoc(res), 'ACE universal_storage_transfer_typo without AOC: no stand-down (got ' .. tostring(res) .. ')')
end

-- D: ACE PATCH 35 / 36 / 197 -----------------------------------------------------------------------------------------------
do
   -- PATCH 35 backpack_unload_wait: with AOC, mark_errand_failed stays the function that was there
   for _, with_aoc in ipairs({ true, false }) do
      world({ aoc = with_aoc, ace = true, cfg = CFG_ON })
      local RD = module('stonehearth.services.server.inventory.restock_director')
      local mark = fn_in('stonehearth_ace/services/server/inventory/restock_director.lua')
      rawset(RD, 'mark_errand_failed', mark)
      -- the backpack unload loop as PATCH 35 pins it (its break condition at ACE's 26-28)
      local cond = assert(loadstring(string.rep('\n', 25) .. 'return function()\nreturn false\nend', '@stonehearth_ace/ai/actions/fill_storage_from_backpack_action.lua'))()
      local params = { name = 'empty backpack', break_timeout = 2000, break_condition = cond }
      local factory = module('stonehearth.ai.actions.fill_storage_from_backpack_action')
      rawset(factory, 'does', 'stonehearth:fill_storage_from_backpack')
      rawset(factory, '_activity_sequence', { { name = 'stonehearth:loop', args = { looper = { get_args = function() return params end } } } })
      local m = load_ace()
      local ok, res = pcall(m._fixes.backpack_unload_wait)
      expect(ok and res == nil and params.break_timeout == 5000, 'PATCH 35 (AOC ' .. tostring(with_aoc) .. '): applied (got ' .. tostring(ok) .. ', ' .. tostring(res) .. ')')
      if with_aoc then
         expect(rawget(RD, 'mark_errand_failed') == mark, 'PATCH 35 with AOC: no counting wrapper on mark_errand_failed (AOC\'s fixes of it would skip)')
      else
         expect(rawget(RD, 'mark_errand_failed') ~= mark, 'PATCH 35 without AOC: the counting wrapper as before')
      end
   end
   -- PATCH 36 building_leftovers: the patched _on_plan_complete gives nothing back while AOC's V-908 holds try_bank_resource
   local function p36(bank_fn, under_fn)   -- under_fn: PATCH 6's writer (bank_fn) sits over it (aoc-best-of-3)
      world({ aoc = true, ace = true, cfg = CFG_ON })
      local B = module('stonehearth.components.building2.building')
      local completed, noted = 0, 0
      -- two functions at ACE's line spans in a chunk named like ACE's file (get_resource_delivery_entity 92-94,
      -- _on_plan_complete 347-359), as PATCH 36 pins them
      local src = 'local c = ...' .. string.rep('\n', 91) .. 'local get = function(self)\nreturn nil\nend' .. string.rep('\n', 253)
            .. 'local complete = function(self) c()' .. string.rep('\n', 12) .. 'end\nreturn get, complete'
      local get, ace_complete = assert(loadstring(src, '@stonehearth_ace/monkey_patches/ace_building.lua'))(function() completed = completed + 1 end)
      rawset(B, 'get_resource_delivery_entity', get)
      rawset(B, '_on_plan_complete', ace_complete)
      rawset(B, 'try_bank_resource', bank_fn)
      local m = load_ace()
      if under_fn then
         m._building_cost_writers, m._building_cost_under = { try_bank_resource = bank_fn }, { try_bank_resource = under_fn }
      end
      local ok, res = run_fix(m, 'building_leftovers')
      if not ok or res ~= nil or rawget(B, '_on_plan_complete') == ace_complete then
         return nil, 'not applied: ' .. tostring(res)
      end
      local self = setmetatable({ _sv = setmetatable({}, { __index = function() noted = noted + 1; return nil end }), _entity = {} }, { __index = B })
      local okc, err = pcall(B._on_plan_complete, self)
      return okc and completed == 1, noted, err
   end
   local done, noted = p36(aoc_fn('v908_bankreturn.lua'))
   expect(done == true and noted == 0, 'PATCH 36 with AOC\'s V-908 in try_bank_resource: ACE\'s _on_plan_complete runs, nothing is read or given back (' .. tostring(done) .. ', ' .. tostring(noted) .. ')')
   local done2, noted2 = p36(fn_in('stonehearth_ace/monkey_patches/ace_building.lua'))
   expect(done2 ~= nil and noted2 > 0, 'PATCH 36 without AOC\'s V-908: ours reads the bank as before (' .. tostring(done2) .. ', ' .. tostring(noted2) .. ')')
   local writer = fn_in('stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua')
   local done3, noted3 = p36(writer, aoc_fn('v908_bankreturn.lua'))
   expect(done3 == true and noted3 == 0, 'PATCH 36 with PATCH 6\'s writer over AOC\'s V-908 (AOC first): V-908 seen under it, nothing read or given back (' .. tostring(done3) .. ', ' .. tostring(noted3) .. ')')
   local done4, noted4 = p36(writer, fn_in('stonehearth_ace/monkey_patches/ace_building.lua'))
   expect(done4 ~= nil and noted4 > 0, 'PATCH 36 with PATCH 6\'s writer over ACE\'s: ours reads the bank as before (' .. tostring(done4) .. ', ' .. tostring(noted4) .. ')')
end

-- E: ACE PATCH 100 / 197 (eggs; the rule of 2026-12-05: ours runs, AOC's V-1160 / V-842 off, in either load order) -----
-- AOC first: PATCH 100 takes _create_egg from AOC's two pass-throughs (and only from them), PATCH 197 then applies.
-- Ours first: ours is in the slot, not at ACE's span, so AOC's pins (span + body hash) refuse its twins; no watch row.
do
   local EGG_MOD = 'stonehearth_ace.services.server.game_master.controllers.encounters.firstbloom.egg_hunt_encounter'
   local EGG_FILE = 'stonehearth_ace/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua'
   -- ACE's start_hunt (52-71) and _create_egg (101-164) as stand-ins at ACE's spans, in a chunk named like ACE's file
   local function ace_egg_fns()
      local src = string.rep('\n', 51) .. 'local start = function(self)' .. string.rep('\n', 19) .. 'end'
            .. string.rep('\n', 30) .. 'local create = function(self)' .. string.rep('\n', 63) .. 'end\nreturn start, create'
      return assert(loadstring(src, '@' .. EGG_FILE))()
   end
   -- o: aoc (installed), at_load (AOC files put into _create_egg, in that order, before ours loads: AOC first),
   -- cfg (switches), start_moved (start_hunt not at ACE's span)
   local function egg_case(o)
      world({ aoc = o.aoc, ace = true, cfg = o.cfg or {} })
      local EH = module(EGG_MOD)
      local start, create = ace_egg_fns()
      if o.start_moved then start = fn_in(EGG_FILE) end
      rawset(EH, 'start_hunt', start)
      rawset(EH, '_create_egg', create)
      for _, file in ipairs(o.at_load or {}) do rawset(EH, '_create_egg', aoc_fn(file)) end
      local held = rawget(EH, '_create_egg')
      local m = load_ace()
      local before = #W.log
      local r = { m = m, EH = EH, ace_create = create, ace_start = start, held = held }
      r.ok100, r.res100 = run_fix(m, 'egg_hunt_nil_spot')
      r.ok197, r.res197 = run_fix(m, 'egg_hunt_spacing')
      r.slot, r.start = rawget(EH, '_create_egg'), rawget(EH, 'start_hunt')
      r.lines = {}
      for i = before + 1, #W.log do r.lines[#r.lines + 1] = W.log[i] end
      r.line = function(text) for _, l in ipairs(r.lines) do if l:find(text, 1, true) then return l end end return nil end
      r.watched = 0
      for _, w in ipairs(m._aoc_watch.list) do if tostring(w.name):find('egg', 1, true) then r.watched = r.watched + 1 end end
      r.ours = r.slot == m._egg_create_copy and r.slot ~= create and r.slot ~= held
      return r
   end
   local OFF197 = { ['mods.stonehearth.stonehearth_expanded_egg_hunt_spacing'] = 0 }
   local OFF100 = { ['mods.stonehearth.stonehearth_expanded_egg_hunt_nil_spot'] = 0 }
   -- without AOC, and AOC installed with ours first: both applied at load, 197 on by default, nothing watched
   for _, aoc in ipairs({ false, true }) do
      local c = egg_case({ aoc = aoc })
      expect(c.ok100 and c.res100 == nil and c.ours and c.ok197 and c.res197 == nil and c.start ~= c.ace_start and c.watched == 0
            and c.line('AOC loaded first') == nil,
            'PATCH 100 + 197, ' .. (aoc and 'AOC installed, ours first' or 'no AOC') .. ': both applied at load (got '
            .. tostring(c.res100) .. ' / ' .. tostring(c.res197) .. ', watched ' .. c.watched .. ')')
   end
   -- AOC first: V-842 alone, or V-1160 over V-842 in the slot: ours takes it, 197 applies
   for _, files in ipairs({ { 'v842_eggspacing.lua' }, { 'v842_eggspacing.lua', 'v1160_eggplace.lua' }, { 'v1160_eggplace.lua' } }) do
      local c = egg_case({ aoc = true, at_load = files })
      expect(c.ok100 and c.res100 == nil and c.ours and c.ok197 and c.res197 == nil and c.start ~= c.ace_start and c.watched == 0
            and c.line('egg_hunt_nil_spot: on (') and c.line('AOC loaded first: ours took EggHunt:_create_egg, AOC\'s V-1160 / V-842 there are off'),
            'PATCH 100 + 197, AOC first (' .. table.concat(files, ' + ') .. '): ours take the slot (got ' .. tostring(c.res100)
            .. ' / ' .. tostring(c.res197) .. ')')
   end
   -- AOC first, 197 switched off: PATCH 100 still takes the slot (AOC's V-842 off too), start_hunt stays ACE's
   local c = egg_case({ aoc = true, at_load = { 'v842_eggspacing.lua', 'v1160_eggplace.lua' }, cfg = OFF197 })
   expect(c.res100 == nil and c.ours and type(c.res197) == 'string' and c.res197:find('off (mods.stonehearth.stonehearth_expanded_egg_hunt_spacing = 0', 1, true) == 1
         and c.start == c.ace_start, 'PATCH 197 switched off, AOC first: 100 in the slot, 197 off (got ' .. tostring(c.res197) .. ')')
   -- AOC first, PATCH 100 switched off: AOC's stay, 197 needs 100
   c = egg_case({ aoc = true, at_load = { 'v842_eggspacing.lua', 'v1160_eggplace.lua' }, cfg = OFF100 })
   expect(type(c.res100) == 'string' and c.res100:find('off (', 1, true) == 1 and c.slot == c.held
         and type(c.res197) == 'string' and c.res197:find('needs egg_hunt_nil_spot (PATCH 100)', 1, true) == 1 and c.start == c.ace_start,
         'PATCH 100 switched off, AOC first: AOC\'s V-1160 / V-842 stay, 197 not applied (got ' .. tostring(c.res100) .. ' / ' .. tostring(c.res197) .. ')')
   -- AOC first but start_hunt is not ACE's: ours does not take the slot
   c = egg_case({ aoc = true, at_load = { 'v842_eggspacing.lua', 'v1160_eggplace.lua' }, start_moved = true })
   expect(type(c.res100) == 'string' and c.res100:find('AOC\'s V-1160 / V-842 hold EggHunt:_create_egg and EggHunt:start_hunt is not', 1, true) == 1
         and c.slot == c.held, 'PATCH 100, AOC first, start_hunt not ACE\'s: AOC\'s left in place (got ' .. tostring(c.res100) .. ')')
   -- another AOC patch in _create_egg (not V-842 / V-1160): ours does not take it (only AOC's twins of this bug)
   c = egg_case({ aoc = true, at_load = { 'v999_other.lua' } })
   expect(type(c.res100) == 'string' and c.res100:find('EggHunt:_create_egg is not the ACE', 1, true) == 1 and c.slot == c.held,
         'PATCH 100: another AOC patch in _create_egg is left in place (got ' .. tostring(c.res100) .. ')')
end

if fails > 0 then
   print(string.format('FAILED: %d of %d checks', fails, checks))
   os.exit(1)
end
print(string.format('PASS (%d checks: pair rows %d bugfix / %d client / %d aifix / %d ACE, each in four cases; keep / none / ace rows; slot checks; PATCH 35 / 36; eggs)',
      checks, #BF_PAIRS, #CL_PAIRS, #AI_PAIRS, #ACE_PAIRS))

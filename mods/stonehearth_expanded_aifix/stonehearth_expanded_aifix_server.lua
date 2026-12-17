-- Stonehearth Expanded AI fixes (dev): exact runtime optimizations of the stock Stonehearth AI Lua (works with and without ACE).
-- The game's files are not touched. Each fix replaces a stock function only if it is exactly the stock 1.1.0.949 one
-- (source file + line span); where another mod fixes the same bug, PAIRS below decides (one fix per bug, the better one).
-- Every fix logs "applied" (or why not) at load, and once when its patched code first runs.
-- Settings (user_settings.json, all optional):
--   mods.stonehearth_expanded_aifix.ipf_lease_index = false   switch the fix off
--   mods.stonehearth_expanded_aifix.verify = true             check the fix's assumption on every event (slow; for verify runs)
--   mods.stonehearth_expanded_aifix.ai_position_check = false switch the cheaper AI position step check off (exact + Lua GC timing
--                                                only; default on since 2026-11-18, user OK)
-- Shipping: baked into stonehearth.smod as stonehearth/stonehearth_expanded/aifix_server.lua (loaded by the patched
-- stonehearth_server.lua; tools\smod_patch.ps1 + patches\smod_add.txt). This dev mod is the same file; if both are
-- present, the first one loaded (the baked one) wins and the other does nothing.
--   mods.stonehearth_expanded_aifix.task_listen_index = true  switch the task listener fix on (opt-in since 2026-11-20: exact, but
--                                               tlioff_100 vs valid3_100 showed no measurable gain)
--   mods.stonehearth_expanded_aifix.task_wait_wake = true     (on by default, GAMEPLAY: timing; catalogue E1 + E2)
--                                               a task that a worker's TaskAction may not take now (another worker
--                                               holds its only place) takes back that action's ready output and wakes
--                                               it as soon as the place is free again
-- Design, measurements and the exactness argument: docs\ai_cost.md (Stonehearth Expanded repo)
--
--   ipf_lease_index   every item path search (IpfSearch, ipf_search.lua) registered its own listener for EVERY lease
--                     release in the world; each release called thousands of them (73 % of the async event dispatch
--                     time, ~1.4 % of the server thread, 5 % of the >= 50 ms stalls). Now one listener and an index
--                     entity id -> searches that hold a solution for that entity.
--   task_listen_index every worker's TaskAction created three engine listeners on its task each time it started
--                     thinking about it and destroyed them each time it stopped; now one engine listener per task
--                     event and a Lua list of the thinking TaskActions (all three events kept, same handlers).
--                     v2 (2026-11-19): handles are reused and the task record kept, so think cycles make no garbage.
--   door_frc_guard    (safety, 2026-11-19; mods.stonehearth_expanded_aifix.door_frc_guard = false switches it off) keeps the engine's
--                     door_frc (hook) away from door filter caches while ACE is loaded without stonehearth_expanded_ace's shepherd
--                     door refresh. Stock function only (ai_service.lua create_filter_result_cache); changes nothing
--                     about ACE. Applies with other mods too (a safety guard, not an optimization).
--   think_output_probe (diagnostic, logging only; mods.stonehearth_expanded_aifix.think_output_probe = true) counts the AI's
--                     set_think_output / clear_think_output calls per calling Lua function, how many repeat the unit's
--                     previous output, and the time inside them (a report every 5 min)
--   path_tostring_cut (exact; on by default; off: mods.stonehearth_expanded_aifix.path_tostring_cut = false) the stock
--                     find_path_to_reachable_entity solved callback no longer turns the path and its start point into
--                     strings for a spam line that is off; at SPAM the logger makes the same text itself
--   appeal_noop_mark  (exact; on by default; off: mods.stonehearth_expanded_aifix.appeal_noop_mark = false) a hearthling's appeal
--                     sample (every 3 blocks walked) no longer marks the appeal datastore changed when the sample is
--                     the same number as before and nothing else touched the component since its last mark: the
--                     engine would encode and send the same bytes again (docs\ai_churn.md)
--   appeal_seen_items (on by default, GAMEPLAY: stock bug fix, user decision 2026-11-22; mods.stonehearth_expanded_aifix.appeal_seen_items =
--                     true) an item a hearthling walks past now reveals its preference for it, gives the like / love
--                     thought bubble and becomes a conversation subject: stock walks the id-keyed item map with
--                     ipairs, so none of that ever happened (docs\ai_churn.md sections 9 + 10)
--   appeal_sample_radius (on by default, BEHAVIOUR, needs a play test; user decision 2026-12-04;
--                     mods.stonehearth_expanded_aifix.appeal_sample_radius = false to turn off) an item a hearthling saw
--                     before counts toward its appeal sample only inside the sample radius, like a new item (stock: anywhere
--                     in the sample cube, up to 1.7x the radius away)
--   pet_friend_scan   (exact; on by default; off: mods.stonehearth_expanded_aifix.pet_friend_scan = false) a pet's "check out random
--                     friend" think (pet_lib.get_friends_nearby) walks every citizen; its per-citizen "suspended?" buff
--                     check (half the time) now comes from a memory that every add / remove of the suspended buff and
--                     every buffs component destroy / restore drops (scaling study 2026-11-22, docs\ai_cost.md);
--                     pet_dist_sq (exact; OFF until its in-game verify run; on: mods.stonehearth_expanded_aifix.pet_dist_sq = true) measures
--                     each citizen with Point3 distance_to_squared (the same double) instead of a difference Point3
--   mob_reuse         (exact; OFF until its in-game verify run; on: mods.stonehearth_expanded_aifix.mob_reuse = true)
--                     radiant.entities.get_world_location / get_world_grid_location and the pet scan keep one mob
--                     component object per valid Entity object instead of a new one per call (docs\lua_update_item26_round2.md)
--   subject_no_stream (exact; on by default; off: mods.stonehearth_expanded_aifix.subject_no_stream = false) conversation subjects no
--                     longer mark their datastore changed: nothing on any client reads it, so the engine no longer
--                     encodes and sends the whole subject table to every client on each change (docs\net_stream.md)
--   tracker_loop      (exact; on by default; off: mods.stonehearth_expanded_aifix.tracker_loop = false) radiant's
--                     TimeTracker:set_now, which fires every due timer, reads the engine timer's methods once per call
--                     instead of through luabind for every timer, and reuses one closure for every fire instead of
--                     making a new one (docs\timer_split_item26.md)
--   space_ray_skip    (exact; OFF by default: the 405 verify run saw 0.01 % blocked starts, nothing to save; on:
--                     mods.stonehearth_expanded_aifix.space_ray_skip = true) a hearthling's open-space sample whose first ray cannot start (blocked head point) no longer
--                     shoots the three other axis rays whose results stock never reads
--   recipe_listen_one (exact but for the order among hearthlings in one trigger; on by default; off:
--                     mods.stonehearth_expanded_aifix.recipe_listen_one = false; needs its in-game verify run) the appeal
--                     components' "recipe revealed" listeners (one per hearthling, never destroyed; every load triggers the
--                     event once per known recipe) are run by one engine listener

if rawget(_G, 'stonehearth_expanded_aifix') ~= nil then
   radiant.log.write_('stonehearth_expanded_aifix', 0, 'stonehearth_expanded_aifix: already loaded (baked copy), this copy does nothing')
   return stonehearth_expanded_aifix
end

stonehearth_expanded_aifix = {}
local OTHER_MOD = 'aoc'             -- the name the other mod uses: its global, its mod-list entry, its patch folder

local function log(msg)
   -- write_ uses its third argument as a string.format format (radiant/modules/log.lua:28-38), so '%' is escaped: a
   -- percentage or an error text in msg must not throw inside the caller
   radiant.log.write_('stonehearth_expanded_aifix', 0, (('stonehearth_expanded_aifix: ' .. tostring(msg)):gsub('%%', '%%%%')))
end

-- Switches: the one rule of all our mods (pre-beta review 2026-11-22): off = false / 0 / "0" / "false" / "off" (gives
-- false), on = true / 1 / "1" / "true" / "on" (gives true), unset = the default. A valued setting passes `valid`, a test
-- that lets it give other values too (a number, a numeric string as its number, or a lower-case word such as "log").
-- Anything else is the default, with one log line. number_config is for settings that are a number, not a switch.
local SWITCH_OFF = { ['0'] = true, ['false'] = true, ['off'] = true }
local SWITCH_ON = { ['1'] = true, ['true'] = true, ['on'] = true }
local switch_warned = {}
local function not_a_value(full_key, raw, default, want)
   if not switch_warned[full_key] then
      switch_warned[full_key] = true
      log(string.format('setting %s = %s is not %s; its default (%s) is used', full_key, tostring(raw), want, tostring(default)))
   end
   return default
end
local function config(key, default, valid)
   local full_key = 'mods.stonehearth_expanded_aifix.' .. key
   local ok, raw = pcall(radiant.util.get_global_config, full_key, nil)
   if not ok or raw == nil then
      return default
   end
   local v = raw
   if type(v) == 'string' then
      local s = v:lower():match('^%s*(.-)%s*$')
      if SWITCH_OFF[s] then
         v = false
      elseif SWITCH_ON[s] then
         v = true
      else
         v = tonumber(s) or s
      end
   end
   if v == false or v == 0 then
      return false
   elseif v == true or v == 1 then
      return true
   elseif valid and valid(v) then
      return v
   end
   return not_a_value(full_key, raw, default,
         'a switch value (off: false / 0 / "0" / "false" / "off"; on: true / 1 / "1" / "true" / "on")')
end
local function number_config(key, default)
   local full_key = 'mods.stonehearth_expanded_aifix.' .. key
   local ok, raw = pcall(radiant.util.get_global_config, full_key, nil)
   if not ok or raw == nil then
      return default
   end
   if raw == false then
      return 0
   end
   return tonumber(raw) or not_a_value(full_key, raw, default, 'a number')
end
-- the game's own settings (mods.stonehearth.*), raw as stock reads them (unset = nil); our settings go through config
local function game_config(full_key)
   assert(type(full_key) == 'string' and full_key:sub(1, 17) == 'mods.stonehearth.', 'game_config reads only mods.stonehearth.* settings')
   return radiant.util.get_global_config(full_key, nil)
end
stonehearth_expanded_aifix._config_rule = { config = config, number_config = number_config }   -- (offline test)

-- Version guard (as stonehearth_expanded_ace does it): replace a function only if it is exactly the stock one.
local function same_span(fn, file, first, last)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string' and info.source:find(file, 1, true) ~= nil
         and info.linedefined == first and info.lastlinedefined == last
end

-- Another mod fixes some of the same bugs: one fix per bug, the better one, in either load order (as PAIRS in
-- stonehearth_expanded_bugfix_server.lua, which explains the modes; only the path of the file a function was defined in
-- is read, nothing of the other mod's code is used). pair: ours stands down only when the slot holds the other mod's
-- function from its patch file for that bug (it went first); otherwise ours applies and the other mod's own stock check
-- then skips its fix. keep: ours stands down whenever the other mod is installed (its fix is better, or ours would make
-- it skip more fixes). ace: as keep in games with ACE (the other mod installs its fix only there), else ours applies. A
-- fix without a row has no twin in the other mod and applies with it too.
-- Two more since 2026-12-05 (a bug both mods fix -> ours runs, the other mod's twin off, its fixes of other bugs kept):
--   take   ours runs in both orders: ours first, the other mod's own stock check skips its twin; the other mod first,
--          ours takes the slot from its twin (ours is a full copy of the stock function there; its stock fallback is the
--          function it took).
--   later  with the other mod installed the fix is decided at the first game loop (PAIRS.later): it installs on
--          radiant:required_loaded (no ACE) or on ACE's event inside it, so by then it is always in place. Used where
--          ours going first would make an install of the other mod skip that also carries fixes of other bugs; the fix
--          then takes only what is the other mod's twin of ours (or applies when its patch of the slot is off) and leaves
--          the rest of its fixes.
-- Kept as they are: task_wait_wake and task_listen_index (the other mod replaces TaskAction:_start_stop_thinking without
-- a stock check, over ours in either order, and carries fixes of other bugs; more of its fixes stack under it),
-- recipe_listen_one (its copy of AppealComponent:activate replaces ours without a check and carries fixes of other bugs
-- and a listener release), tracker_loop (taking TimeTracker:set_now from its fix would also drop two fixes of other
-- bugs, which ours does not have).
local PAIRS = {
   LATER = setmetatable({}, { __tostring = function() return 'decided at the first game loop' end }),
   ROWS = {
      ai_position_check = { mode = 'pair', slot = 'AIComponent:_on_position_changed / set_entity_state_is_stale',
                            files = { 'v340_wins.lua' } },
      appeal_sample_radius = { mode = 'pair', slot = 'AppealComponent:_get_surrounding_items', files = { 'v1326_recurring.lua' } },
      appeal_seen_items = { mode = 'pair', slot = 'AppealComponent:_check_and_reveal_preferences', files = { 'v278_census.lua' } },
      appeal_noop_mark = { mode = 'pair', slot = 'AppealComponent:_sample_environment', files = { 'v873_appealmark.lua' } },
      space_ray_skip = { mode = 'pair', slot = 'OpenSpaceObserver:_raycast_base', files = { 'v1326_recurring.lua' } },
      tracker_loop = { mode = 'ace', slot = 'TimeTracker:set_now', files = { 'v702_dispatch.lua' } },
      -- D.0 2026-12-12: ours covers what the other mod's fixes cover (BFS searches, ignore-leases searches) and runs with
      -- it; the other mod first, ours takes the slots from these files (its fixes and its census wrappers, telemetry
      -- only) over the stock functions captured when this file loaded
      ipf_lease_index = { mode = 'take', slot = 'IpfSearch:_start_pathfinder / _stop_pathfinder, BfsSearch:_add_ai_lease_listener',
                          files = { 'v211_leases.lua', 'v410_wins.lua', 'v073_broker_shadow.lua' } },
      task_wait_wake = { mode = 'keep', slot = 'the task wait', files = {} },
      task_listen_index = { mode = 'keep', slot = 'the task listeners', files = {} },
      -- the other mod's FindPathToReachableEntity part lives inside a replica (one install with about 13 other fixes)
      path_tostring_cut = { mode = 'later', slot = 'FindPathToReachableEntity:start_thinking',
                            files = { 'v784_reachbackoff.lua' } },
      pet_friend_scan = { mode = 'take', slot = 'pet_lib.get_friends_nearby', files = { 'v1254_petfriends.lua' } },
      -- no twin: a memory fix of another bug in the same class (it pins add_subject, clear_subjects, ...)
      subject_no_stream = { mode = 'later', slot = 'SubjectMatterComponent', files = { 'v1379_subjects.lua' } },
      recipe_listen_one = { mode = 'keep', slot = 'the recipe listeners', files = {} },
   },
}
stonehearth_expanded_aifix._pairs = PAIRS                                                 -- (offline test)
function PAIRS.holds(fn, file)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string'
         and (info.source:gsub('\\', '/')):find(OTHER_MOD .. '/patches/' .. file, 1, true) ~= nil
end
-- The other mod's fix of a bug can sit under a wrapper: a third mod (or another patch of the other mod) that replaced the
-- function later and calls the one it replaced (one user's game, 2026-12-16: Prioritize wraps FabricateChunk:_start_item_finder
-- and CollectBuildingMaterial:start_thinking over the other mod's fixes, and the slot check called that "neither mod fixes
-- this bug"). Looks through the functions fn keeps as upvalues, at most 4 levels down and 64 functions, for one defined in
-- the other mod's file; returns the first one found, or nil. Only debug.getupvalue / debug.getinfo are read; nothing is
-- called or changed.
function PAIRS.under(fn, file)
   if type(fn) ~= 'function' or not debug or type(debug.getupvalue) ~= 'function' then
      return nil
   end
   local seen, queue, head, n = { [fn] = true }, { { fn, 0 } }, 1, 0
   while queue[head] ~= nil do
      local f, depth = queue[head][1], queue[head][2]
      head = head + 1
      for i = 1, 255 do
         local ok, name, v = pcall(debug.getupvalue, f, i)
         if not ok or name == nil then
            break
         end
         if type(v) == 'function' and not seen[v] then
            seen[v] = true
            n = n + 1
            if PAIRS.holds(v, file) then
               return v
            end
            if n >= 64 then
               return nil
            end
            if depth + 1 < 4 then
               queue[#queue + 1] = { v, depth + 1 }
            end
         end
      end
   end
   return nil
end
function PAIRS.slot(path, name)                 -- a class's own function, or nil (for a check before the class check)
   local ok, cls = pcall(radiant.mods.require, path)
   return ok and type(cls) == 'table' and rawget(cls, name) or nil
end
-- 'another mod is installed' for a keep row (an ace row: in a game with ACE) when the other mod is installed, else nil. A row with get()
-- (a function that reads its slot) is checked at the first game loop (PAIRS.check, registered in _apply).
PAIRS.watched, PAIRS.order = {}, {}
function PAIRS.early(name)
   local row = PAIRS.ROWS[name]
   if row == nil or rawget(_G, OTHER_MOD) == nil then
      return nil
   end
   if row.mode == 'keep' or (row.mode == 'ace' and rawget(_G, 'stonehearth_ace') ~= nil) then
      if row.get ~= nil and not PAIRS.watched[name] then
         PAIRS.watched[name] = true
         PAIRS.order[#PAIRS.order + 1] = name
      end
      return 'another mod is installed'
   end
   return nil
end
-- At the first game loop (as PAIRS.check in stonehearth_expanded_bugfix): for each fix that stood down for "another mod
-- is installed" and has a slot to look at, is the other mod's fix of the bug really there? (A WARNING: neither mod fixes it.)
function PAIRS.check()
   for _, name in ipairs(PAIRS.order) do
      local row = PAIRS.ROWS[name]
      local ok, fn = pcall(row.get)
      local held, under
      for _, file in ipairs(row.files) do
         if ok and PAIRS.holds(fn, file) then
            held = file
            break
         end
      end
      if ok and not held then
         for _, file in ipairs(row.files) do
            if PAIRS.under(fn, file) ~= nil then
               under = file
               break
            end
         end
      end
      local info = ok and type(fn) == 'function' and debug and debug.getinfo and debug.getinfo(fn, 'S')
      local where = info and string.format('%s:%s-%s', (tostring(info.source):gsub('\\', '/'):gsub('^@', '')),
            tostring(info.linedefined), tostring(info.lastlinedefined)) or ('not found: ' .. tostring(fn))
      if held then
         log(string.format('%s: the other mod\'s fix holds %s (%s)', name, row.slot, held))
      elseif under then
         log(string.format('%s: the other mod\'s fix (%s) is under a wrapper in %s (%s); the wrapper calls it, so it still runs',
               name, under, row.slot, where))
      elseif where:find(OTHER_MOD .. '/patches/', 1, true) then
         log(string.format('%s: %s is held by another patch of the other mod (%s); its fix may sit under it', name, row.slot,
               (where:gsub('^.*' .. OTHER_MOD .. '/patches/', ''))))
      else
         log(string.format('%s: WARNING: the other mod\'s fix does not hold %s (%s): ours stood down, so neither mod fixes this bug in this game',
               name, row.slot, where))
      end
   end
end
-- the row's file of the other mod that holds fn, or nil
function PAIRS.file(name, fn)
   local row = PAIRS.ROWS[name]
   for _, file in ipairs(row and row.files or {}) do
      if PAIRS.holds(fn, file) then
         return file
      end
   end
   return nil
end
-- A 'later' row with the other mod installed: decide() runs at the first game loop (after its install, in either load
-- order) and returns nil (applied) or the reason; the fix returns PAIRS.LATER, which _apply logs as such.
function PAIRS.later(name, decide)
   radiant.on_game_loop_once('stonehearth_expanded_aifix ' .. name .. ' (after the other mod)', function()
      local ok, why = pcall(decide)
      if not ok then
         log(name .. ': NOT applied at the first game loop (error: ' .. tostring(why) .. ')')
      elseif why then
         log(name .. ': NOT applied at the first game loop (' .. tostring(why) .. ')')
      else
         log(name .. ': applied at the first game loop (after the other mod\'s install)')
      end
   end)
   return PAIRS.LATER
end
function PAIRS.pair(name, ...)                  -- the reason to stand down: the other mod's fix of this bug holds a given slot function
   local row = PAIRS.ROWS[name]
   if row == nil or row.mode ~= 'pair' then
      return nil
   end
   for i = 1, select('#', ...) do
      local fn = select(i, ...)
      for _, file in ipairs(row.files) do
         if PAIRS.holds(fn, file) then
            return string.format('another mod\'s fix of this bug holds %s (%s)', row.slot, file)
         end
      end
   end
   return nil
end

-- FIX ipf_lease_index ---------------------------------------------------------------------------------------------------
-- Stock IpfSearch:_start_pathfinder (ipf_search.lua:109-157) registers, per search,
--    radiant.events.listen(radiant, 'stonehearth:lease_released', function(e)
--       if e.lease_name == stonehearth.ai.RESERVATION_LEASE_NAME and self._solutions[e.entity_id] then ... end end)
-- and _stop_pathfinder (162-172) destroys it. Every lease release anywhere called every live search's listener (the
-- engine's dispatcher: snapshot of the listener table, a listener destroyed meanwhile is skipped, each call protected).
--
-- Replacement: one listener for all searches. A search is "armed" exactly while the stock code would hold its listener
-- (armed where stock creates it, disarmed where stock destroys it; a second start without a stop leaks the first
-- arming like stock leaks the first listener). While armed, every solution it stores is added to an index
-- entity_id -> searches. On a release, the searches indexed under e.entity_id are snapshotted (search + arming), and
-- each one whose arming is still live gets the stock listener body, each call protected and errors reported as before.
-- A search that had no solution for e.entity_id when the release was dispatched could not have acted in stock either:
-- solutions are only added by the item pathfinder's solved callback (job phase), never inside a lease dispatch
-- (verify=true counts any exception to that). The order among the searches called for one release is their start order;
-- stock called them in the engine's listener-hash order (by a global listener counter), which is unspecified and
-- already changes whenever any code anywhere creates a listener.
-- The listener CAN act while stonehearth.ai.RESERVATION_LEASE_NAME is nil (it always is: the game never sets that
-- field): ChunkPermits:_maybe_trigger_reconsider (chunk_permits.lua:137-142) releases with lease_name =
-- stonehearth.ai.RESERVATION_LEASE_NAME, i.e. nil, and nil == nil. The index keeps that case exactly.
-- (D.0, 2026-12-12) Two more parts, the ones another mod's fix of this bug had over ours:
--  * an ignore-leases search is never armed: its listener's only possible action is _on_leased_solution_ready's
--    assert(not self._ignore_leases) (ipf_search.lua:234), an error with nothing done;
--  * BfsSearch:_add_ai_lease_listener (bfs_search.lua:246-261) listens on each solution's own entity for
--    'stonehearth:lease_released', which is only ever triggered on radiant (radiant events.trigger_lease_released, async;
--    stock and ACE 0.9.6.23 trigger it nowhere else), so those listeners never fire: none is made (the other mod skips
--    them only while the field is nil, ours always). verify=true makes them as stock and counts any firing.
-- With the other mod (D.0; until 2026-12-12 ours stood down for it): ours runs in both load orders.
-- Ours first: the other mod's checks see ours and skip. The other mod first: ours takes IpfSearch:_start_pathfinder /
-- _stop_pathfinder and BfsSearch:_add_ai_lease_listener from its files of this bug (its fixes and its census
-- wrappers, telemetry only), when the functions under them were stock's when this file loaded.
-- The other mod removes each IPF listener right after stock makes it while the field is nil, so it also drops the chunk
-- case above (no stock IPF search is known to hold a chunk as a solution: builders find chunks with the item finder).
local IPF_FILE = 'stonehearth/components/pathfinder/ipf_search.lua'
local BFS_FILE = 'stonehearth/components/pathfinder/bfs_search.lua'
do   -- the stock functions, captured at file load (before any mod's install): with the other mod first, what is under its fix
   local ok, I = pcall(function() return radiant.mods.require('stonehearth.components.pathfinder.ipf_search') end)
   if ok and type(I) == 'table' then
      stonehearth_expanded_aifix._ipf_stock = {
         start = same_span(I._start_pathfinder, IPF_FILE, 109, 157),
         stop = same_span(I._stop_pathfinder, IPF_FILE, 162, 172),
         ready = same_span(I._on_leased_solution_ready, IPF_FILE, 233, 246) }
   end
   local okb, B = pcall(function() return radiant.mods.require('stonehearth.components.pathfinder.bfs_search') end)
   if okb and type(B) == 'table' then
      stonehearth_expanded_aifix._bfs_stock = same_span(B._add_ai_lease_listener, BFS_FILE, 246, 261)
   end
end

local function fix_ipf_lease_index()
   if not config('ipf_lease_index', true) then
      return 'switched off (mods.stonehearth_expanded_aifix.ipf_lease_index = false)'
   end
   local IpfSearch = radiant.mods.require('stonehearth.components.pathfinder.ipf_search')
   if type(IpfSearch) ~= 'table' then
      return 'IpfSearch not found'
   end
   -- each slot: stock's, or (the other mod installed) one of its files of this bug over the stock function captured at file load
   local captured = rawget(stonehearth_expanded_aifix, '_ipf_stock') or {}
   local took = {}
   local function slot_ok(fn, first, last, was_stock, what)
      if same_span(fn, IPF_FILE, first, last) then
         return true
      end
      local file = rawget(_G, OTHER_MOD) ~= nil and was_stock and PAIRS.file('ipf_lease_index', fn)
      if file then
         if what then
            took[#took + 1] = what .. ' (' .. file .. ')'
         end
         return true
      end
      return false
   end
   if not slot_ok(IpfSearch._start_pathfinder, 109, 157, captured.start, 'IpfSearch:_start_pathfinder')
         or not slot_ok(IpfSearch._stop_pathfinder, 162, 172, captured.stop, 'IpfSearch:_stop_pathfinder')
         or not slot_ok(IpfSearch._on_leased_solution_ready, 233, 246, captured.ready, nil) then   -- (called, not replaced)
      return 'IpfSearch is not the stock one (ipf_search.lua spans differ)'
   end

   local verify = config('verify', false) and true or false
   local by_entity = {}      -- entity id -> { [search] = true }: armed searches that stored a solution for that id
   local armed_all = {}      -- verify only: search -> true while it has a live arming
   local next_seq = 0
   local stats = { events = 0, hits = 0, calls = 0, v_events = 0, v_missing = 0, v_extra = 0, v_late = 0,
                   ignore_starts = 0, bfs_skipped = 0, bfs_fired = 0 }
   local ran = false

   local function arm(self)
      next_seq = next_seq + 1
      local armings = rawget(self, '_stonehearth_expanded_armings')
      if armings == nil then
         armings = {}
         self._stonehearth_expanded_armings = armings
      end
      armings[next_seq] = true
      self._stonehearth_expanded_cur = next_seq        -- the arming _stop_pathfinder removes (stock: self._lease_listener)
      if verify then
         armed_all[self] = true
      end
   end

   local function disarm(self)
      local armings = self._stonehearth_expanded_armings
      armings[self._stonehearth_expanded_cur] = nil
      self._stonehearth_expanded_cur = nil
      if next(armings) == nil then        -- no live arming left: drop the search from the index
         local ids = rawget(self, '_stonehearth_expanded_ids')
         if ids ~= nil then
            for id in pairs(ids) do
               local set = by_entity[id]
               if set ~= nil then
                  set[self] = nil
                  if next(set) == nil then
                     by_entity[id] = nil
                  end
               end
            end
            self._stonehearth_expanded_ids = nil
         end
         if verify then
            armed_all[self] = nil
         end
      end
   end

   local function index_solution(self, id)
      local armings = rawget(self, '_stonehearth_expanded_armings')
      if armings == nil or next(armings) == nil then
         return                            -- stock: no listener, the solution can never be seen by one
      end
      local ids = rawget(self, '_stonehearth_expanded_ids')
      if ids == nil then
         ids = {}
         self._stonehearth_expanded_ids = ids
      end
      ids[id] = true
      local set = by_entity[id]
      if set == nil then
         set = {}
         by_entity[id] = set
      end
      set[self] = true
   end

   -- stock listener body (ipf_search.lua:146-149), with `self` = the search
   local function stock_body(self, e)
      if e.lease_name == stonehearth.ai.RESERVATION_LEASE_NAME and self._solutions[e.entity_id] then
         self._log:detail('got lease released on %s', e.entity_id)
         self:_on_leased_solution_ready(e.entity_id)
      end
   end

   local function by_seq(a, b)
      return a[2] < b[2]
   end

   local function verify_start(e, snap, n)
      stats.v_events = stats.v_events + 1
      local cand = {}
      for i = 1, n do
         cand[snap[i][1]] = true
      end
      local start = {}
      for s in pairs(armed_all) do
         local hit = e.lease_name == stonehearth.ai.RESERVATION_LEASE_NAME and s._solutions[e.entity_id] ~= nil
         if hit and not cand[s] then
            stats.v_missing = stats.v_missing + 1
            if stats.v_missing <= 5 then
               log('ipf_lease_index VERIFY: armed search with a solution for ' .. tostring(e.entity_id) .. ' is not indexed')
            end
         end
         start[s] = true
      end
      for s in pairs(cand) do
         if not armed_all[s] then
            stats.v_extra = stats.v_extra + 1
            if stats.v_extra <= 5 then
               log('ipf_lease_index VERIFY: indexed search is not armed')
            end
         end
      end
      return start, cand
   end

   local function verify_end(e, start, cand)
      for s in pairs(start) do
         if not cand[s] and armed_all[s] and s._solutions[e.entity_id] ~= nil
               and e.lease_name == stonehearth.ai.RESERVATION_LEASE_NAME then
            stats.v_late = stats.v_late + 1
            if stats.v_late <= 5 then
               log('ipf_lease_index VERIFY: a search gained a solution for ' .. tostring(e.entity_id) .. ' during the dispatch')
            end
         end
      end
   end

   local function on_lease_released(e)
      stats.events = stats.events + 1
      local set = by_entity[e.entity_id]
      local snap, n = nil, 0
      if set ~= nil then
         snap = {}
         for s in pairs(set) do
            for seq in pairs(s._stonehearth_expanded_armings) do
               n = n + 1
               snap[n] = { s, seq }
            end
         end
         if n > 1 then
            table.sort(snap, by_seq)
         end
      end
      local start, cand
      if verify then
         start, cand = verify_start(e, snap or {}, n)
      end
      if n > 0 then
         stats.hits = stats.hits + 1
         if not ran then
            ran = true
            log('ipf_lease_index: patched code is running')
         end
         for i = 1, n do
            local s, seq = snap[i][1], snap[i][2]
            local armings = rawget(s, '_stonehearth_expanded_armings')
            if armings ~= nil and armings[seq] then     -- stock: the dispatcher skips a listener destroyed meanwhile
               stats.calls = stats.calls + 1
               radiant.xpcall(function()
                     stock_body(s, e)
                  end)
            end
         end
      end
      if verify then
         verify_end(e, start, cand)
         if stats.v_events % 20000 == 0 then
            log(string.format('ipf_lease_index VERIFY: %d events, %d missing, %d extra, %d late', stats.v_events,
                  stats.v_missing, stats.v_extra, stats.v_late))
         end
      end
   end

   -- ipf_search.lua:109-157, verbatim except the two marked lines
   function IpfSearch:_start_pathfinder()
      assert(not self._search)

      local function solved(path)
         local dst = path:get_destination()

         -- whoa, not so fast!  before we can pass this destination off to the pathfinders,
         -- make sure it's actually kosker.  "why isn't this done by the filter function?",
         -- you ask.  the filter function result for each entity is *heavily cached* by the
         -- FilterCacheResult object.  `_is_valid_destination` will check against certain
         -- transient conditions (e.g. can we get the ai lease?) which are inappropriate to
         -- cache
         if not self:_is_valid_destination(dst) then
            return false
         end

         local solution = {
            dst = dst,
            path = path,
         }
         local dst_id = dst:get_id()
         self._solutions[dst_id] = solution
         index_solution(self, dst_id)                                     -- stonehearth_expanded_aifix (was: listener)

         self._log:debug('found solution %s!', dst)
         return self:_call_solved_cbs(solution)
      end

      local function exhausted_callback()
         if self._exhausted_callback then
            self._exhausted_callback()
         end
      end

      assert(radiant.empty(self._solved_cbs))

      self._solutions = {}
      self._already_solved = {}
      if self._ignore_leases then                                         -- stonehearth_expanded_aifix: its listener could only
         stats.ignore_starts = stats.ignore_starts + 1                    -- assert (234); none (D.0)
      else
         arm(self)                                                        -- stonehearth_expanded_aifix (was: radiant.events.listen)
      end

      self._search = self._pathfinder:add_query(self._description, self._filter_key)
                                          :set_solved_cb(solved)
                                          :set_search_exhausted_cb(exhausted_callback)

      self._log:info('created ipf search id:%d', self._search:get_id())
   end

   -- ipf_search.lua:162-172, plus the disarm where stock destroys the listener
   function IpfSearch:_stop_pathfinder()
      if self._search then
         self._log:info('removing search')
         self._search:destroy()
         self._search = nil
      end
      if self._lease_listener then        -- a search started before this fix was installed
         self._lease_listener:destroy()
         self._lease_listener = nil
      end
      if self._stonehearth_expanded_cur then
         disarm(self)
      end
   end

   -- BfsSearch half (D.0): no per-solution listener on the solution's entity (see above); verify: made as stock, counted
   local bfs_note
   local okb, BfsSearch = pcall(radiant.mods.require, 'stonehearth.components.pathfinder.bfs_search')
   if not okb or type(BfsSearch) ~= 'table' then
      bfs_note = 'BfsSearch not found'
   else
      local fnb = BfsSearch._add_ai_lease_listener
      local file = not same_span(fnb, BFS_FILE, 246, 261) and rawget(_G, OTHER_MOD) ~= nil
            and rawget(stonehearth_expanded_aifix, '_bfs_stock') and PAIRS.file('ipf_lease_index', fnb)
      if not same_span(fnb, BFS_FILE, 246, 261) and not file then
         bfs_note = 'BfsSearch:_add_ai_lease_listener is not the stock one (bfs_search.lua:246-261)'
      else
         if file then
            took[#took + 1] = 'BfsSearch:_add_ai_lease_listener (' .. file .. ')'
         end
         if verify then
            function BfsSearch:_add_ai_lease_listener(solution)                  -- bfs_search.lua:246-261 + the count
               local dst_id = solution.dst:get_id()
               self._log:detail('_add_ai_lease_listener %s', solution.dst)
               if not self._lease_listeners[dst_id] then
                  self._log:detail('putting lease listener on %s', solution.dst)
                  self._lease_listeners[dst_id] = radiant.events.listen(solution.dst, 'stonehearth:lease_released', function(e)
                        stats.bfs_fired = stats.bfs_fired + 1
                        if stats.bfs_fired <= 5 then
                           log('ipf_lease_index VERIFY: a BfsSearch lease listener fired (entity ' .. tostring(dst_id) .. ')')
                        end
                        if e.lease_name == stonehearth.ai.RESERVATION_LEASE_NAME then
                           self._log:detail('got lease released on %s', solution.dst)
                           self:_on_leased_solution_ready(dst_id)
                        end
                     end)
               end
            end
         else
            function BfsSearch:_add_ai_lease_listener(solution)                  -- stonehearth_expanded_aifix: never fires
               stats.bfs_skipped = stats.bfs_skipped + 1
            end
         end
      end
   end

   stonehearth_expanded_aifix._ipf_lease_listener = radiant.events.listen(radiant, 'stonehearth:lease_released', on_lease_released)
   stonehearth_expanded_aifix._ipf_lease_stats = stats
   if #took > 0 then
      log('ipf_lease_index: the other mod loaded first: ours took ' .. table.concat(took, ', ')
            .. ' from its fix of this bug')
   end
   log('ipf_lease_index: BfsSearch half ' .. (bfs_note and ('NOT applied (' .. bfs_note .. ')') or (verify and 'in verify mode (listeners made as stock, firings counted)' or 'on')))
   if verify then
      log('ipf_lease_index: verify mode on')
   end
end

-- FIX ai_position_check (default on since 2026-11-18; off: mods.stonehearth_expanded_aifix.ai_position_check = false) ------------------
-- ai_component.lua:516 traces every AI entity's location; on EVERY movement step _on_position_changed (703-715) looks up
-- the mob component (a new Lua wrapper each time), reads the world location (a new Point3) and measures the distance to
-- where the current AI loop started, to mark the entity's state stale after 64 blocks. (Server-phases chat: position
-- callbacks are ~80 % of trace firing, 4.4 % of the server thread on the 100 save; this is the AI's one.)
--   1. exact: once the state is stale, the step can only set it stale again (set_entity_state_is_stale(true) just
--      assigns the flag) -> return at once; taken only while set_entity_state_is_stale is the stock one.
--   2. garbage only (user OK 2026-11-18: same logic, different Lua GC timing): the mob component wrapper is looked up
--      once per AI component and reused (same C++ component, same answers).
local AIC_FILE = 'stonehearth/components/ai/ai_component.lua'

local function fix_ai_position_check()
   if not config('ai_position_check', true) then
      return 'off (mods.stonehearth_expanded_aifix.ai_position_check = false)'
   end
   local AIC = radiant.mods.require('stonehearth.components.ai.ai_component')
   local twin_why = PAIRS.pair('ai_position_check', type(AIC) == 'table' and AIC._on_position_changed, type(AIC) == 'table' and AIC.set_entity_state_is_stale)
   if twin_why then
      return twin_why
   end
   if type(AIC) ~= 'table' or not same_span(AIC._on_position_changed, AIC_FILE, 703, 715)
         or not same_span(AIC.set_entity_state_is_stale, AIC_FILE, 691, 697) then
      return 'AIComponent is not the stock one (ai_component.lua spans differ)'
   end
   local stock_set_stale = AIC.set_entity_state_is_stale
   local MAX_ROAM_DISTANCE = 64           -- ai_component.lua:18
   local ran = false

   function AIC:_on_position_changed()
      if self._last_captured_location then
         if self._entity_state_is_stale and self.set_entity_state_is_stale == stock_set_stale then
            return                            -- stonehearth_expanded_aifix: already stale; the rest could only set it again
         end
         if not ran then
            ran = true
            log('ai_position_check: patched code is running')
         end
         -- Do this calculation locally because the radiant.entities.distance_between is slow
         local mob = rawget(self, '_stonehearth_expanded_mob')
         if mob == nil then
            mob = self._entity:get_component('mob')
            self._stonehearth_expanded_mob = mob            -- stonehearth_expanded_aifix: one wrapper per AI component instead of one per step
         end
         local entity_world_location = mob:get_world_location()
         if entity_world_location and self._last_captured_location then
            if entity_world_location:distance_to(self._last_captured_location) > MAX_ROAM_DISTANCE then
               self:set_entity_state_is_stale(true)
            end
         else
            self:set_entity_state_is_stale(true)
         end
      end
   end
end

-- The stock TaskAction:_start_stop_thinking (task_action.lua:54-122), built once for the two task fixes below. With
-- wake == nil it is stock's code line for line, its three task listeners made by listen(task, event, self, fn)
-- (radiant.events.listen, or task_listen_index's subscribe, which answers like it). With wake (task_wait_wake on) the
-- three places marked "wake" differ from stock; wake holds that fix's counters and its report function.
local TA_FILE = 'stonehearth/services/server/tasks/task_action.lua'

local function build_start_stop_thinking(listen, wake)
   local function listen_all(self)
      self._started_listener = listen(self._task, 'started', self, self._start_stop_thinking)
      self._stopped_listener = listen(self._task, 'stopped', self, self._start_stop_thinking)
      self._work_available_listener = listen(self._task, 'work_availability_changed', self, self._start_stop_thinking)
   end
   local function drop_all(self)
      if self._started_listener then
         self._started_listener:destroy()
         self._started_listener = nil
      end
      if self._stopped_listener then
         self._stopped_listener:destroy()
         self._stopped_listener = nil
      end
      if self._work_available_listener then
         self._work_available_listener:destroy()
         self._work_available_listener = nil
      end
   end
   local function has_all(self)
      return self._started_listener ~= nil and self._stopped_listener ~= nil and self._work_available_listener ~= nil
   end

   return function(self)
      local should_think = self._should_think and self._task:__action_can_start_thinking(self)
      if should_think and not self._thinking then  -- should start_thinking
         self._log:debug('registering think progress handler.')
         self._execution_frame:set_think_progress_cb(function(frame, state, think_output)
            if self._thinking then  -- Async callback may happen after we've started.
               if state == 'ready' then
                  self._log:debug('received ready notification from injected action; current readiness = %s', self._ready)
                  if not self._ready then
                     self:update_utility()
                     self._ready = true
                     self._ai:set_think_output()
                     self:update_debug_info()
                  end
               elseif state == 'unready' then
                  self._log:debug('received unready notification from injected action; current readiness = %s', self._ready)
                  if self._ready then
                     self._ready = false
                     self._ai:clear_think_output()
                     self:update_debug_info()
                  end
               elseif state == 'rejected' then
                  self._log:debug('received reject notification from injected action.')
                  self._ready = false
                  self._ai:reject("child rejected")
               else
                  assert(false, string.format('unknown state %s in set_think_progress_cb', state))
               end
               self:update_debug_info()
            end
         end)
         if type(self.priority) == 'table' then
            self._execution_frame:set_utility_changed_cb(function()
               self._log:debug('received utility_changed notification from injected action.')
               self:update_utility()
               self:update_debug_info()
            end)
            self._ai:set_utility(self.priority[1])  -- By default, assume minimum utility, rather than use potentially stale values.
         end

         self._log:debug('start_thinking')
         self._thinking = true
         self._ready = false

         if wake and has_all(self) then
            -- wake: the listeners were kept while this action waited for the task, and one of them called this
            wake.n.woken = wake.n.woken + 1
            wake.report()
         else
            if wake then
               drop_all(self)               -- (stock overwrites; only a half-made set after an error can be here)
            end
            listen_all(self)
         end

         local think_output = self._execution_frame:start_thinking(self._args, self._ai.CURRENT)
      elseif not should_think and self._thinking then  -- should stop_thinking
         self._log:debug('stop_thinking')
         self._thinking = false
         self._execution_frame:stop_thinking()
         self:update_debug_info()

         if wake and self._should_think then
            -- wake: the task turned this action away while its unit still wants it to think. Take back a ready
            -- output (the unit could pick it and only abort in start), and keep listening for the task to have room.
            if self._ready then
               self._ready = false
               self._ai:clear_think_output()
               self:update_debug_info()
               wake.n.withdrawn = wake.n.withdrawn + 1
               wake.report()
            end
         else
            drop_all(self)
         end
      elseif wake then
         -- wake: no change of thinking. Listen while the unit wants this action and the task turns it away (also when
         -- it was turned away from the start); stop listening once the unit no longer wants it.
         if self._should_think then
            if not has_all(self) then
               drop_all(self)
               listen_all(self)
               wake.n.waits = wake.n.waits + 1
            end
         elseif self._started_listener or self._stopped_listener or self._work_available_listener then
            drop_all(self)
         end
      end
   end
end

-- FIX task_wait_wake (on by default, GAMEPLAY: timing) -------------------------------------------------------------------------
-- Catalogue E1 + E2 (written from the stock task_action.lua / task.lua, in our words). A town
-- task that only some workers can do at once (once() / times(n): lighting a fire, a single delivery) turns the other
-- workers' TaskActions away while it is taken. Stock's TaskAction:_start_stop_thinking (task_action.lua:54-122) then
--  - E1: stops the action thinking but leaves its ready output with the unit; the unit can still pick it, and
--    TaskAction:start (185-193) aborts ('task would not allow us to start'); that abort is the only thing that makes
--    the worker think again soon (its whole AI restarts)
--  - E2: drops the action's three task listeners, so when the worker holding the task gives it up, the task's own
--    'work_availability_changed' (task.lua:354-356, "work became available again") reaches nobody; a waiting worker,
--    or one whose action was turned away before it ever thought, comes back only at its next unrelated re-think.
-- With mods.stonehearth_expanded_aifix.task_wait_wake = true, the turned-away action takes back its ready output (its unit is then in
-- the thinking or ready state: the engine stops an action's thinking right after start(), so a unit that still wants
-- the action to think has not been started) and keeps its listeners for as long as its unit wants it to think, so the
-- freed place starts it thinking again at once; the unit's stop_thinking and destroy drop them as before. A task that
-- completes sends no such event (task.lua:350-356), so finished tasks wake nobody. ACE does not replace these files.
-- With task_listen_index on, its copy of the function carries the same change. Counted once per real-time minute.
local function every_minute(tag, describe)   -- writes "<tag>: <describe()>" at most once per real-time minute
   local last
   return function()
      local ok, now = pcall(radiant.get_realtime)
      if not ok or type(now) ~= 'number' then
         return
      end
      if last == nil or now - last >= 60 then
         last = now
         local okd, text = pcall(describe)
         log(tag .. ': ' .. (okd and tostring(text) or ('(no count: ' .. tostring(text) .. ')')))
      end
   end
end

local function task_wake_state()   -- the fix's counters when it is switched on (nil otherwise); made once
   if rawget(_G, OTHER_MOD) ~= nil or config('task_wait_wake', true) ~= true then
      return nil
   end
   if stonehearth_expanded_aifix._task_wake == nil then
      local n = { withdrawn = 0, woken = 0, waits = 0 }
      stonehearth_expanded_aifix._task_wake = {
         n = n,
         report = every_minute('task_wait_wake', function()
            return string.format('%d ready outputs taken back from actions a full task turned away (stock: left, a pick then aborts), %d waiting actions started again by their task (stock: none until the next re-think), %d started waiting',
                  n.withdrawn, n.woken, n.waits)
         end),
      }
   end
   return stonehearth_expanded_aifix._task_wake
end

local function fix_task_wait_wake()
   -- kept with the other mod (stands down): it replaces _start_stop_thinking without a check, over ours in either order
   local other_early = PAIRS.early('task_wait_wake')
   if other_early then
      return other_early
   end
   local wake = task_wake_state()
   if wake == nil then
      return 'off (mods.stonehearth_expanded_aifix.task_wait_wake = false; default true)'
   end
   if stonehearth_expanded_aifix._task_wake_in_index then
      log("task_wait_wake: on (in task_listen_index's copy of the function)")
      return nil
   end
   local TaskAction = radiant.mods.require('stonehearth.services.server.tasks.task_action')
   if type(TaskAction) ~= 'table' or not same_span(TaskAction._start_stop_thinking, TA_FILE, 54, 122)
         or not same_span(TaskAction.destroy, TA_FILE, 213, 244) or not same_span(TaskAction.stop_thinking, TA_FILE, 179, 183) then
      return 'TaskAction is not the stock one (task_action.lua spans differ)'
   end
   TaskAction._start_stop_thinking = build_start_stop_thinking(radiant.events.listen, wake)
   log('task_wait_wake: on (a full task takes back the ready output it turned away and wakes its waiting workers)')
end

-- FIX task_listen_index -------------------------------------------------------------------------------------------------
-- Written from the stock task_action.lua / task.lua only (no other mod's code read for it; see docs\ai_cost.md).
-- Stock TaskAction:_start_stop_thinking (task_action.lua:54-122) creates, every time a worker's TaskAction starts thinking
-- about a task, three engine listeners on the task ('started', 'stopped', 'work_availability_changed'), and destroys
-- them every time it stops thinking (and in destroy()). A town task has one TaskAction per worker, so every
-- 'work_availability_changed' is one engine -> Lua protected call per thinking worker, and each think start / stop is
-- three engine listener creations / destructions (luabind calls, C++ allocations, registry refs).
--
-- Replacement: per task, ONE engine listener per event while at least one TaskAction is subscribed, and a Lua list of
-- the subscribed TaskActions in subscription order. Everything else is the stock code: the three handles stored in
-- _started_listener / _stopped_listener / _work_available_listener answer :destroy() like engine listeners, so the
-- stock stop branch and TaskAction:destroy() are unchanged. A dispatch works like the engine's: the list as it is when
-- the event is dispatched (later subscriptions are not called), a handle destroyed meanwhile is skipped, each call
-- protected and errors reported. The handler stored is the one stock would store (self._start_stop_thinking at listen
-- time), called with the event's arguments.
-- Why it is exact: a handler only reads the task (state, workers, running actions, work left) and its own action, and
-- can only stop its own action thinking, so the handlers for one event do not affect each other. The only change is
-- the ORDER among the TaskActions called for one event: stock used the engine's listener-hash order (by a global
-- listener counter), which is unspecified and already changes whenever any code anywhere creates a listener. Unlike
-- dropping listeners, all three events stay subscribed exactly while stock would hold them.
-- With task_wait_wake on as well, the copy carries that fix (build_start_stop_thinking); a handler can then also start
-- its own action thinking again, which changes no task state either, so the order still does not matter.
local function fix_task_listen_index()
   -- kept with the other mod (stands down): it replaces _start_stop_thinking without a check and carries fixes of other bugs
   local other_early = PAIRS.early('task_listen_index')
   if other_early then
      return other_early
   end
   if not config('task_listen_index', false) then
      return 'off (opt-in: mods.stonehearth_expanded_aifix.task_listen_index = true)'
   end
   local TaskAction = radiant.mods.require('stonehearth.services.server.tasks.task_action')
   if type(TaskAction) ~= 'table' or not same_span(TaskAction._start_stop_thinking, TA_FILE, 54, 122)
         or not same_span(TaskAction.destroy, TA_FILE, 213, 244) then
      return 'TaskAction is not the stock one (task_action.lua spans differ)'
   end

   local stats = { subscribed = 0, made = 0, engine_listens = 0, dispatches = 0, calls = 0 }
   stonehearth_expanded_aifix._task_listen_stats = stats
   local TASKS = setmetatable({}, { __mode = 'k' })   -- task -> { count, lists = { [event] = list }, engine = {...} }
   local EVENTS = { 'started', 'stopped', 'work_availability_changed' }
   local ran = false

   -- one protected call without a closure per call (re-entrant: the current call is saved around each call)
   local cur_fn, cur_obj, cur_args, cur_n
   local function call_current()
      if cur_n == 0 then
         return cur_fn(cur_obj)
      end
      return cur_fn(cur_obj, unpack(cur_args, 1, cur_n))
   end

   -- A subscription handle is a 4-slot array { obj, fn, list, slot } with destroy() from its metatable. A destroyed
   -- handle frees its list slot at once (the slot becomes false, skipped by dispatch, removed by compaction) and goes
   -- to a small pool that the next subscribe reuses, so a think stop + start makes no Lua garbage here (v1 made a new
   -- 7-field table per subscription: ~1.2 KB of garbage per stop + start, measured offline; docs\ai_cost.md Fix 3 v2).
   -- Reuse is safe because a handle's only holder is its TaskAction field, which stock always clears right after
   -- destroy() (task_action.lua:109-120, 230-243); a handle removed by UNLISTEN (its field may still hold it) is not
   -- pooled. Destroying a handle that is not subscribed does nothing, as with an engine listener.
   local H_OBJ, H_FN, H_LIST, H_SLOT = 1, 2, 3, 4
   local POOL, npool, POOL_MAX = {}, 0, 1024
   local made = 0

   local function compact(list)
      local j = 0
      for i = 1, list.n do
         local e = list[i]
         if e then
            j = j + 1
            list[j] = e
            e[H_SLOT] = j
         end
      end
      for i = j + 1, list.n do
         list[i] = nil
      end
      list.n, list.dead = j, 0
   end

   local destroy_handle

   local function dispatch(list, ...)
      stats.dispatches = stats.dispatches + 1
      local n = list.n                                  -- engine: the listeners as they are at dispatch
      if n == 0 then
         return
      end
      local argn = select('#', ...)
      local args = argn > 0 and { ... } or nil
      list.depth = list.depth + 1
      for i = 1, n do
         local e = list[i]
         if e then                                      -- engine: a listener destroyed meanwhile is skipped
            stats.calls = stats.calls + 1
            local sf, so, sa, sn = cur_fn, cur_obj, cur_args, cur_n
            cur_fn, cur_obj, cur_args, cur_n = e[H_FN], e[H_OBJ], args, argn
            local ok, r = xpcall(call_current, radiant.default_xpcall_handler)
            cur_fn, cur_obj, cur_args, cur_n = sf, so, sa, sn
            if ok and r ~= nil and r == radiant.events.UNLISTEN and list[i] == e then
               destroy_handle(e, false)                 -- engine: a listener returning UNLISTEN is removed
            end
         end
      end
      list.depth = list.depth - 1
      if list.depth == 0 and list.dead * 2 > list.n then
         compact(list)
      end
   end

   -- The task's last subscriber left: drop its three engine listeners (stock holds none now either). The record (its
   -- lists and dispatch closures) stays for the task's next subscriber, so a task whose thinking workers come and go
   -- one at a time does not rebuild it each time; the record holds no reference to the task (TASKS is weak-keyed, and
   -- Lua 5.1 would keep a key alive that its own value references).
   local function release_task(t)
      local engine = t.engine
      for _, ev in ipairs(EVENTS) do
         local l = engine[ev]
         if l then
            engine[ev] = nil
            l:destroy()
         end
      end
   end

   destroy_handle = function(e, pool)
      local slot = e[H_SLOT]
      if slot == nil then
         return                                         -- not subscribed: nothing to do
      end
      local list = e[H_LIST]
      list[slot] = false
      e[H_OBJ], e[H_FN], e[H_LIST], e[H_SLOT] = nil, nil, nil, nil   -- a pooled handle keeps nothing alive
      list.dead = list.dead + 1
      if list.depth == 0 and list.dead * 2 > list.n then
         compact(list)
      end
      if pool and npool < POOL_MAX then
         npool = npool + 1
         POOL[npool] = e
      end
      local t = list.t
      t.count = t.count - 1
      if t.count == 0 then
         release_task(t)
      end
   end
   local HANDLE_MT = { __index = { destroy = function(e) destroy_handle(e, true) end } }

   local function subscribe(task, event, obj, fn)
      local t = TASKS[task]
      if t == nil then
         t = { count = 0, lists = {}, engine = {}, fns = {} }
         TASKS[task] = t
         for _, ev in ipairs(EVENTS) do
            local list = { n = 0, dead = 0, depth = 0, t = t }
            t.lists[ev] = list
            t.fns[ev] = function(...)
                  dispatch(list, ...)
               end
         end
      end
      if t.count == 0 then                              -- the first subscriber: one engine listener per event
         local engine, fns = t.engine, t.fns
         for _, ev in ipairs(EVENTS) do
            stats.engine_listens = stats.engine_listens + 1
            engine[ev] = radiant.events.listen(task, ev, fns[ev])
         end
      end
      local list = t.lists[event]
      local e
      if npool > 0 then
         e = POOL[npool]
         POOL[npool] = nil
         npool = npool - 1
      else
         e = setmetatable({ false, false, false, false }, HANDLE_MT)   -- the 4-slot array part, kept for reuse
         made = made + 1
         stats.made = made
      end
      local slot = list.n + 1
      e[H_OBJ], e[H_FN], e[H_LIST], e[H_SLOT] = obj, fn, list, slot
      list.n = slot
      list[slot] = e
      t.count = t.count + 1
      local subscribed = stats.subscribed + 1
      stats.subscribed = subscribed
      if not ran then
         ran = true
         log('task_listen_index: patched code is running')
      end
      if subscribed == 100000 or subscribed % 1000000 == 0 then
         log(string.format('task_listen_index: %d subscriptions, %d handles made (%.2f %% reused), %d dispatches, %d calls',
               subscribed, made, 100 * (subscribed - made) / subscribed, stats.dispatches, stats.calls))
      end
      return e
   end

   local wake = task_wake_state()                     -- task_wait_wake on: this copy carries it
   TaskAction._start_stop_thinking = build_start_stop_thinking(subscribe, wake)   -- task_action.lua:54-122
   stonehearth_expanded_aifix._task_wake_in_index = wake ~= nil
end

-- GUARD door_frc_guard (safety; on unless mods.stonehearth_expanded_aifix.door_frc_guard = false) ------------------------------------
-- The hook's door_frc=1 (hook\features.ini; stonehearth_expanded.cpp hk_frc_set_fn) clears INVALIDATE_ON_MOVE on every filter
-- result cache whose description contains "door movement_guard_shape frc". Exact for the stock door filter (it only
-- looks at player ids; player-id changes, diplomacy clear() and reconsider_entity still invalidate). ACE's door filter
-- also looks at a pasture animal's shepherded:get_following(), which only stonehearth_expanded_ace's shepherd_door_refresh keeps
-- fresh (stonehearth_expanded_ace.door_refresh_active). So while ACE is loaded and that refresh is not active (stonehearth_expanded_ace
-- disabled, or its patch refused after an ACE update), door caches are created under a description the hook does not
-- recognise: they keep stock's flags, i.e. door_frc does nothing and nothing about ACE changes. Without ACE, or with
-- the refresh active, descriptions are passed through untouched. Decided per cache when it is created (doors create
-- them when they activate, after every mod's required_loaded). This guard changes nothing about ACE either way.
local AIS_FILE = 'stonehearth/services/server/ai/ai_service.lua'
local DOOR_FRC_TAG = 'door movement_guard_shape frc'                     -- what the hook looks for
local DOOR_FRC_VANILLA = 'door movement_guard_shape (vanilla flags: ACE without stonehearth_expanded_ace door refresh) frc'

-- The refresh is active when stonehearth_expanded_ace says so (door_refresh_active, since 2026-11-19), or when ACE's
-- ShepherdedAnimalComponent.set_following is stonehearth_expanded_ace's replacement (older stonehearth_expanded_ace copies set no flag: the
-- 2026-11-19 06:42 rebake ran with one and the guard kept door_frc off).
local function refresh_by_source()
   if not debug or not debug.getinfo then return false end
   local ok, C = pcall(radiant.mods.require, 'stonehearth.components.shepherd_pasture.shepherded_animal_component')
   local fn = ok and type(C) == 'table' and C.set_following
   if type(fn) ~= 'function' then return false end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string' and info.source:find('stonehearth_expanded_ace', 1, true) ~= nil
end

local function door_frc_unsafe()
   if rawget(_G, 'stonehearth_ace') == nil then
      return false
   end
   local acefix = rawget(_G, 'stonehearth_expanded_ace')
   if type(acefix) == 'table' and acefix.door_refresh_active == true then
      return false
   end
   return not refresh_by_source()
end
stonehearth_expanded_aifix._door_frc_unsafe = door_frc_unsafe                          -- (offline test)

local function fix_door_frc_guard()
   if not config('door_frc_guard', true) then
      return 'off (mods.stonehearth_expanded_aifix.door_frc_guard = false)'
   end
   local AiService = radiant.mods.require('stonehearth.services.server.ai.ai_service')
   if type(AiService) ~= 'table' or not same_span(AiService.create_filter_result_cache, AIS_FILE, 645, 702) then
      return 'AiService.create_filter_result_cache is not the stock one (ai_service.lua:645-702)'
   end
   local orig = AiService.create_filter_result_cache
   local said = {}
   AiService.create_filter_result_cache = function(self, filter_fn, description)
      if type(description) == 'string' and description:find(DOOR_FRC_TAG, 1, true) then
         local unsafe = door_frc_unsafe()
         if not said[unsafe] then
            said[unsafe] = true
            log(unsafe and 'door_frc_guard: ACE is loaded without stonehearth_expanded_ace\'s shepherd door refresh: door filter caches keep stock flags (engine door_frc inactive)'
                       or 'door_frc_guard: door filter caches left to the engine\'s door_frc (no ACE, or stonehearth_expanded_ace door refresh active)')
         end
         if unsafe then
            description = (description:gsub(DOOR_FRC_TAG, DOOR_FRC_VANILLA, 1))
         end
      end
      return orig(self, filter_fn, description)
   end
end

-- PROBE think_output_probe (diagnostic, logging only; opt-in: mods.stonehearth_expanded_aifix.think_output_probe = true) --------------
-- nprof4_100: over half of the native time under job-phase Lua callbacks is the cascade that a Lua action's
-- ai:set_think_output starts (unit ready -> the compound action composes -> parent frame -> later steps restart their
-- thinking); ai:clear_think_output runs it the other way. Per calling Lua function this counts:
--  - sets;
--  - sets that repeat the unit's previous output (same values; one level into tables);
--  - sets after a Lua clear on the same unit, and of those the same-output ones;
--  - repeats within the same game tick;
--  - clears;
--  - the real time inside the native calls.
-- The `ai` object is native: luabind radiant::lua::ai::LuaAIContext / AIContext (naming pass 3: both register
-- set_think_output and clear_think_output). v1 looked for the method on the class objects in _radiant.ai and found
-- none (tocheck_200: they do not answer member lookups). v2 takes a live `ai`: a one-shot hook on stock
-- TaskAction:start_thinking (task_action.lua:168-177) sees the first `ai` objects. For each new metatable it puts a
-- pass-through in front of the metatable's __index:
--  - set_think_output and clear_think_output are answered with counting wrappers around the original methods (same
--    arguments, same results, errors not caught);
--  - every other key goes to the original __index.
-- It refuses when the metatable is protected or not a table, when it is the same metatable as an entity's (then every
-- luabind object would pay the Lua lookup), or when the object does not then answer with the wrapper (undone). The hook
-- removes itself after 2 patched metatables or 2,000 calls. It reports every 5 min of real time.
-- Callers are named by the calling function's file:line. A tail call (`return ai:set_think_output(...)`) would be
-- credited to the caller's caller; stock and ACE have none of their 494 calls in that form.
local function fix_think_output_probe()
   if not config('think_output_probe', false) then
      return 'off (diagnostic, opt-in: mods.stonehearth_expanded_aifix.think_output_probe = true)'
   end
   local TO_TA_FILE = 'stonehearth/services/server/tasks/task_action.lua'
   local TaskAction = radiant.mods.require('stonehearth.services.server.tasks.task_action')
   if type(TaskAction) ~= 'table' or not same_span(TaskAction.start_thinking, TO_TA_FILE, 168, 177) then
      return 'TaskAction.start_thinking is not the stock one (' .. TO_TA_FILE .. ':168-177)'
   end

   local clock = radiant.get_realtime
   local now_ms = radiant.gamestate.now
   local units = setmetatable({}, { __mode = 'k' })          -- ai -> { last = copy of the last output, at = game ms, cleared }
   local win, nunits, units_seen = {}, 0, setmetatable({}, { __mode = 'k' })
   local last_report = clock()
   local errors = 0
   local function probe_error(err)
      errors = errors + 1
      if errors <= 5 then log('think_output_probe: probe error (AI unaffected): ' .. tostring(err)) end
   end
   local function key_of(info)                                -- debug.getinfo of the Lua function that called ai:...
      if not info then return '?' end
      local src = tostring(info.short_src or info.source or '?'):gsub('^.*[/\\]([^/\\]+[/\\][^/\\]+)$', '%1')
      return src .. ':' .. tostring(info.linedefined)
   end
   local function stat(key)
      local s = win[key]
      if not s then
         s = { sets = 0, same = 0, after_clear = 0, after_clear_same = 0, same_tick = 0, clears = 0, set_s = 0, clear_s = 0 }
         win[key] = s
      end
      return s
   end
   local function copy(t)
      if type(t) ~= 'table' then return t end
      local c = {}
      for k, v in pairs(t) do c[k] = v end
      return c
   end
   local function equal(a, b)                                   -- the same values, one level into tables
      if a == b then return true end
      if type(a) ~= 'table' or type(b) ~= 'table' then return false end
      for k, v in pairs(a) do
         local w = b[k]
         if v ~= w then
            if type(v) ~= 'table' or type(w) ~= 'table' then return false end
            for i, x in pairs(v) do if w[i] ~= x then return false end end
            for i in pairs(w) do if v[i] == nil then return false end end
         end
      end
      for k in pairs(b) do if a[k] == nil then return false end end
      return true
   end
   local ran = false
   local function record_set(ai, info, output, dt)
      if not ran then ran = true; log('think_output_probe: patched code is running') end
      local s = stat(key_of(info))
      s.sets, s.set_s = s.sets + 1, s.set_s + dt
      if not units_seen[ai] then units_seen[ai] = true; nunits = nunits + 1 end
      local u = units[ai]
      local t = now_ms()
      if u then
         local same = equal(u.last, output)
         if same then
            s.same = s.same + 1
            if u.at == t then s.same_tick = s.same_tick + 1 end
         end
         if u.cleared then
            s.after_clear = s.after_clear + 1
            if same then s.after_clear_same = s.after_clear_same + 1 end
         end
      else
         u = {}
         units[ai] = u
      end
      u.last, u.at, u.cleared = copy(output), t, false
   end
   local function record_clear(ai, info, dt)
      local s = stat(key_of(info))
      s.clears, s.clear_s = s.clears + 1, s.clear_s + dt
      local u = units[ai]
      if u then u.cleared = true end
   end
   local function pack(...) return { n = select('#', ...), ... } end
   local function make_wrappers(orig_set, orig_clear)
      local w = {}
      w.set_think_output = function(self, ...)
         local t0 = clock()
         local r = pack(orig_set(self, ...))
         local dt = clock() - t0
         local info = debug.getinfo(2, 'S')                    -- the Lua function that called ai:set_think_output
         local ok, err = pcall(record_set, self, info, (...), dt)
         if not ok then probe_error(err) end
         return unpack(r, 1, r.n)
      end
      w.clear_think_output = function(self, ...)
         local t0 = clock()
         local r = pack(orig_clear(self, ...))
         local dt = clock() - t0
         local info = debug.getinfo(2, 'S')
         local ok, err = pcall(record_clear, self, info, dt)
         if not ok then probe_error(err) end
         return unpack(r, 1, r.n)
      end
      return w
   end
   -- put the wrappers in front of one `ai` object's metatable; returns nil when done (or already done), else why not
   local seen_mt = setmetatable({}, { __mode = 'k' })
   local npatched = 0
   local function patch_context(ai, entity)
      local mt = getmetatable(ai)
      if type(mt) ~= 'table' then return 'its metatable is not reachable (' .. type(mt) .. ')' end
      if seen_mt[mt] then return nil end
      seen_mt[mt] = true
      if entity ~= nil and getmetatable(entity) == mt then return 'it shares its metatable with entities' end
      local idx = rawget(mt, '__index')
      local ok_s, orig_set = pcall(function() return ai.set_think_output end)
      local ok_c, orig_clear = pcall(function() return ai.clear_think_output end)
      if not (ok_s and ok_c) or orig_set == nil or orig_clear == nil then return 'it has no set / clear_think_output' end
      local w = make_wrappers(orig_set, orig_clear)
      local undo
      if type(idx) == 'function' then
         local ok, err = pcall(function()
            mt.__index = function(obj, key)
               if key == 'set_think_output' then return w.set_think_output end
               if key == 'clear_think_output' then return w.clear_think_output end
               return idx(obj, key)
            end
         end)
         if not ok then return 'its __index cannot be replaced (' .. tostring(err) .. ')' end
         undo = function() pcall(function() mt.__index = idx end) end
      elseif type(idx) == 'table' then
         local ok, err = pcall(function() idx.set_think_output, idx.clear_think_output = w.set_think_output, w.clear_think_output end)
         if not ok then return 'its method table cannot be written (' .. tostring(err) .. ')' end
         undo = function() pcall(function() idx.set_think_output, idx.clear_think_output = orig_set, orig_clear end) end
      else
         return 'its metatable has no __index'
      end
      local ok1, cur = pcall(function() return ai.set_think_output end)
      local ok2, cur2 = pcall(function() return ai.clear_think_output end)
      if not ok1 or not ok2 or cur ~= w.set_think_output or cur2 ~= w.clear_think_output then
         undo()
         return 'it does not answer with the new functions (undone)'
      end
      npatched = npatched + 1
      local okn, tname = pcall(function() return ai:get_type_name() end)
      log(string.format('think_output_probe: patched an ai object of type %s (__index %s)', okn and tostring(tname) or '?', type(idx)))
      return nil
   end
   -- the hook that sees the first `ai` objects, removed again after 2 patched metatables or 2,000 calls
   local stock_start = TaskAction.start_thinking
   local hook_calls, reported_fail = 0, false
   TaskAction.start_thinking = function(self, ai, entity, ...)
      hook_calls = hook_calls + 1
      local ok, why = pcall(patch_context, ai, entity)
      if (not ok or why) and not reported_fail then
         reported_fail = true
         log('think_output_probe: an ai object was not patched: ' .. tostring(why) .. '; nothing changed for it')
      end
      if npatched >= 2 or hook_calls >= 2000 then
         TaskAction.start_thinking = stock_start
      end
      return stock_start(self, ai, entity, ...)
   end

   local function report()
      local now = clock()
      local keys = {}
      local tot = { sets = 0, same = 0, after_clear = 0, after_clear_same = 0, same_tick = 0, clears = 0, set_s = 0, clear_s = 0 }
      for k, s in pairs(win) do
         keys[#keys + 1] = k
         for f, v in pairs(s) do tot[f] = tot[f] + v end
      end
      table.sort(keys, function(a, b) return win[a].set_s + win[a].clear_s > win[b].set_s + win[b].clear_s end)
      log(string.format('think_output_probe: last %.0f s: sets %d (same output %d, of them same tick %d; after a clear %d, of them '
            .. 'same output %d), clears %d, %.1f ms in set / %.1f ms in clear, units %d, callers %d',
            now - last_report, tot.sets, tot.same, tot.same_tick, tot.after_clear, tot.after_clear_same, tot.clears,
            tot.set_s * 1000, tot.clear_s * 1000, nunits, #keys))
      for i = 1, math.min(12, #keys) do
         local s = win[keys[i]]
         log(string.format('think_output_probe:   %s: sets %d (same %d, same tick %d, after clear %d / same %d), clears %d, %.1f / %.1f ms',
               keys[i], s.sets, s.same, s.same_tick, s.after_clear, s.after_clear_same, s.clears, s.set_s * 1000, s.clear_s * 1000))
      end
      win, nunits, units_seen, last_report = {}, 0, setmetatable({}, { __mode = 'k' }), now
   end
   stonehearth_expanded_aifix._think_output_report = report                   -- (offline test)
   radiant.set_realtime_interval('stonehearth_expanded_aifix think_output_probe', 30000, function()
         if clock() - last_report >= 300 then
            local ok, err = pcall(report)
            if not ok then probe_error(err) end
         end
      end)
   log('think_output_probe: on (v2: patches the first ai objects TaskAction:start_thinking sees; a report every 5 min)')
end

-- FIX path_tostring_cut (exact; on by default; off: mods.stonehearth_expanded_aifix.path_tostring_cut = false) --------------------
-- docs\ai_cost.md section 3. Stock FindPathToReachableEntity:start_thinking (find_path_to_reachable_entity.lua:20-85)
-- builds its solved callback's spam line with tostring(path:get_start_point()) and tostring(path) whatever the log level.
-- Path::__tostring (0xEBC970) writes the whole path into a string: ~1 % of the job-phase callback time. The logger's
-- spam is an empty function unless the category is at SPAM, and when it is, Log.format (radiant/modules/log.lua:53-63)
-- calls tostring on every argument that is not a string or a number. The replacement is the stock function with those
-- two values passed unconverted: the same text when SPAM is on, no string otherwise. The start point is still read, as
-- in stock. The function's only upvalue, the file's logger (stock :18), is created again with the same category. That
-- category comes from the calling file's mod folder, so this file must load as stonehearth/... (the baked copy). The dev
-- mod copy stands down. find_path_to_entity.lua:67-72 is not covered: its text also goes to ai:set_debug_progress,
-- a native ExecutionUnit method that appears to log it (at DEBUG level, or for the AI debugger's entity). That it
-- ignores the text was not shown.
-- With another mod: its twin of this fix lives inside its replica of start_thinking (one install with about 13 fixes of
-- other bugs). Ours going first would make that install skip, so with the other mod installed the fix is decided at the
-- first game loop (it has installed by then, in either order): start_thinking still stock's (its replica off or skipped)
-- -> ours applies; its replica in the slot -> ours stands down and its twin runs with its other fixes.
local FPTRE_FILE = 'stonehearth/ai/actions/find_path_to_reachable_entity.lua'
local FPTRE_CATEGORY = 'stonehearth.find_path_to_reachable_entity'

local function ptc_install(after_other)
   local okl, FPTRE = pcall(radiant.mods.load_script, FPTRE_FILE)
   if not okl or type(FPTRE) ~= 'table' or not same_span(FPTRE.start_thinking, FPTRE_FILE, 20, 85) then
      local held = after_other and okl and type(FPTRE) == 'table' and PAIRS.file('path_tostring_cut', FPTRE.start_thinking)
      if held then
         return 'another mod\'s fix holds FindPathToReachableEntity:start_thinking (' .. held
               .. '): it makes the same cut and stays, with its fixes of other bugs'
      end
      return 'FindPathToReachableEntity is not the stock one (' .. FPTRE_FILE .. ':20-85)'
   end
   local fp_log = radiant.log.create_logger('find_path_to_reachable_entity')
   if type(fp_log) ~= 'table' or fp_log._category ~= FPTRE_CATEGORY then
      return "this copy is not the baked one (its logger category is '" .. tostring(type(fp_log) == 'table' and fp_log._category)
            .. "', stock's is '" .. FPTRE_CATEGORY .. "')"
   end
   local announce = true

   -- stock find_path_to_reachable_entity.lua:20-85; only the spam call (stock 64-66) differs
   function FPTRE:start_thinking(ai, entity, args)
      assert(not self._wait_timer)
      assert(not self._pathfinder)
      -- we're suspended, probably
      if not ai.CURRENT.location then
         return
      end
      assert(args.destination)

      self._ai = ai
      self._log = fp_log
      self._entity = entity
      self._location = ai.CURRENT.location
      self._destination = args.destination
      self._ready = false
      self._thinking = true

      ai:unprotect_argument(self._destination)

      self._destroy_listener = radiant.events.listen_once(self._destination, 'radiant:entity:pre_destroy', self, self._on_destination_destroyed)

      if not radiant.entities.exists(self._destination) then
         self:_on_destination_destroyed()
         return
      end

      local on_success = function (path)
         if not self._thinking or self._ready then
            return
         end

         if not radiant.entities.exists(self._destination) then
            self:_on_destination_destroyed()
            return
         end

         ai:protect_argument(self._destination)

         if announce then
            announce = false
            log('path_tostring_cut: patched code is running')
         end
         self._log:spam('found solution: from %s to %s', path:get_start_point(), path)
         self:_cleanup()

         self._ready = true
         ai:set_think_output({ path = path })
      end

      local on_exhausted = function()
         self._log:info('aborting search because exhausted')
         self:_cleanup()
         ai:reject('search exhausted looking for entity!')
      end

      self._log:info('starting pathfinder to %s', self._destination)
      self._pathfinder = self._entity:add_component('stonehearth:pathfinder')
                                       :find_path_to_entity(ai.CURRENT.location,
                                                            self._destination,
                                                            on_success,
                                                            on_exhausted,
                                                            true)
   end
end

local function fix_path_tostring_cut()
   if config('path_tostring_cut', true) ~= true then
      return 'off (mods.stonehearth_expanded_aifix.path_tostring_cut = false; default true)'
   end
   if rawget(_G, OTHER_MOD) ~= nil then
      return PAIRS.later('path_tostring_cut', function() return ptc_install(true) end)
   end
   return ptc_install(false)
end

-- Shared by the two appeal fixes (appeal_seen_items, appeal_noop_mark) ---------------------------------------------------
local AP_FILE = 'stonehearth/components/appeal/appeal_component.lua'
local AP_SPANS = {   -- every function of the stock 1.1.0.949 AppealComponent
   initialize = { 45, 70 }, destroy = { 72, 105 }, activate = { 107, 164 }, get_current_effective_appeal = { 166, 168 },
   generate_item_preferences = { 170, 231 }, get_item_preference = { 233, 235 }, get_item_preferences = { 237, 239 },
   get_item_preference_discovered_flags = { 241, 243 }, set_item_preferences = { 245, 249 },
   mark_item_preferences_seen_command = { 251, 254 }, add_dining_appeal_thought = { 257, 264 },
   add_crafting_appeal_thought = { 267, 274 }, add_bedroom_appeal_thought = { 277, 284 }, get_local_appeal = { 288, 292 },
   _sample_environment = { 294, 309 }, _reveal_item_preference = { 311, 327 }, _update_effective_appeal = { 329, 383 },
   _get_thought_config_for_appeal_value = { 385, 393 }, _get_aggregate_appeal_of_items = { 395, 456 },
   _check_and_reveal_preferences = { 458, 478 }, _get_surrounding_items = { 480, 513 },
}
local AP_REPORT_EVERY = 50000
local appeal_seen_fns = nil                        -- name -> function appeal_seen_items put in (appeal_noop_mark accepts them)
local appeal_noop_activate = nil                   -- appeal_noop_mark's wrapper of activate (recipe_listen_one accepts it)
local appeal_sample = { seen = nil, mark = nil,    -- seen: appeal_seen_items' counters while it is on;
                        radius_fns = nil }         -- mark: appeal_noop_mark's mark decision while it is on;
                                                   -- radius_fns: name -> function appeal_sample_radius put in (the
                                                   -- two fixes after it accept them)

-- The class, if each of its functions is the stock one (name and line span of appeal_component.lua) or, for a name in
-- accept or in appeal_sample_radius' functions, exactly the function given there, and it has no other functions; else
-- nil and the reason.
local function appeal_class(accept)
   local okr, cls = pcall(radiant.mods.require, 'stonehearth.components.appeal.appeal_component')
   if not okr or type(cls) ~= 'table' then
      return nil, 'AppealComponent not found'
   end
   local radius_fns = appeal_sample.radius_fns
   for name, span in pairs(AP_SPANS) do
      local fn = rawget(cls, name)
      if not (accept ~= nil and accept[name] ~= nil and accept[name] == fn)
         and not (radius_fns ~= nil and radius_fns[name] ~= nil and radius_fns[name] == fn)
         and not same_span(fn, AP_FILE, span[1], span[2]) then
         return nil, 'AppealComponent:' .. name .. ' is not the stock one (' .. AP_FILE .. ':' .. span[1] .. '-' .. span[2] .. ')'
      end
   end
   for name, value in pairs(cls) do
      if type(value) == 'function' and AP_SPANS[name] == nil then
         return nil, 'AppealComponent has a function the stock class does not have (' .. tostring(name) .. ')'
      end
   end
   return cls
end

-- Both fixes put this into the class as _sample_environment: stock appeal_component.lua:294-309, with appeal_seen_items'
-- subject refresh and appeal_noop_mark's conditional mark_changed() (stock 298) while they are on.
local function appeal_sample_environment(self)
   local seen = appeal_sample.seen
   local aggregate_appeal, items, new_items
   if seen then
      -- get_local_appeal (stock 288-292) in its two steps, so the items this hearthling has not seen since its cache
      -- was last cleared are known before _get_aggregate_appeal_of_items puts every item into that cache (stock 418)
      items = self:_get_surrounding_items(self._last_location)
      local recently_seen = self._recently_seen_entities
      for item_id, item in pairs(items) do
         if not recently_seen[item_id] then
            if new_items then new_items[#new_items + 1] = item else new_items = { item } end
         end
      end
      aggregate_appeal = self:_get_aggregate_appeal_of_items(items)
   else
      aggregate_appeal, items = self:get_local_appeal()
   end
   self:_check_and_reveal_preferences(items)
   local mark = appeal_sample.mark
   if mark then
      local previous = self._sv.last_sample
      self._sv.last_sample = aggregate_appeal
      mark(self, previous, aggregate_appeal)
   else
      self._sv.last_sample = aggregate_appeal
      self.__saved_variables:mark_changed()
   end

   -- Refresh conversation subjects.
   local subjects = self._entity:get_component('stonehearth:subject_matter')
   if seen then
      local n = seen.samples + 1
      seen.samples = n
      if self._thought_provoking_item_uri ~= nil then
         seen.liked_in_view = seen.liked_in_view + 1
      end
      if subjects and new_items then
         for k = 1, #new_items do
            subjects:add_subject(new_items[k]:get_uri())
         end
         seen.subjects_added = seen.subjects_added + #new_items
         seen.samples_with_new = seen.samples_with_new + 1
      end
      if n == 1 then
         log('appeal_seen_items: patched code is running (first sample)')
      end
      if n % AP_REPORT_EVERY == 0 then
         log(string.format('appeal_seen_items: %d samples, %d subjects added (in %d samples, %.1f %%), %d preferences ' ..
                           'revealed by sight, %d samples with a liked / loved item in view', n, seen.subjects_added,
                           seen.samples_with_new, 100 * seen.samples_with_new / n, seen.revealed, seen.liked_in_view))
      end
   elseif subjects then
      for _, item in ipairs(items) do   -- stock 303-307
         if not self._recently_seen_entities[item:get_id()] then
            subjects:add_subject(item:get_uri())
         end
      end
   end
end

-- FIX appeal_sample_radius (BEHAVIOUR, needs a play test; on by default; the user's decision 2026-12-04) -----------------
-- A hearthling's appeal sample takes the items in a cube around it (_get_surrounding_items, appeal_component.lua:480-513;
-- the cube's half side is the sample radius, :55). A new item counts only inside the radius (:499-505, distance from the
-- raycast origin squared <= MAX_SQUARED_RADIUS), but an item already in the hearthling's cache (seen in an earlier sample,
-- the cache clears every 6-8 game hours) counts anywhere in the cube (:495-496), up to sqrt(3) = 1.7x the radius away in
-- its corners: the sample depends on what the hearthling saw before. Now a cached item counts only inside the radius too
-- (the same test, one mob location read per cached item); everything else is the stock function line for line. Fewer far
-- items count, so appeal values and thoughts can change. Applies only if the class's functions are exactly the stock 21;
-- runs before appeal_seen_items and appeal_noop_mark, which accept its function (appeal_class). With another mod's fix: PAIRS (pair).
-- Counts samples and cached items left out in stonehearth_expanded_aifix._appeal_sample_radius, logged every 50,000 samples.
local function fix_appeal_sample_radius()
   if config('appeal_sample_radius', true) ~= true then
      return 'off (mods.stonehearth_expanded_aifix.appeal_sample_radius = false; default true)'
   end
   local twin_why = PAIRS.pair('appeal_sample_radius', PAIRS.slot('stonehearth.components.appeal.appeal_component', '_get_surrounding_items'))
   if twin_why then
      return twin_why
   end
   local cls, why = appeal_class(nil)
   if not cls then
      return why
   end
   local constants = stonehearth.constants                                     -- stock :29-32, :40
   local STANDING_RAYCAST_HEIGHT = constants.raycast.STANDING_RAYCAST_HEIGHT
   local MAX_SQUARED_RADIUS = constants.appeal.APPEAL_SAMPLE_RADIUS * constants.appeal.APPEAL_SAMPLE_RADIUS
   local Point3 = _radiant.csg.Point3
   local get_entities_in_cube = radiant.terrain.get_entities_in_cube
   local stats = { samples = 0, left_out = 0 }
   stonehearth_expanded_aifix._appeal_sample_radius = stats
   -- stock appeal_component.lua:480-513
   local function get_surrounding_items(self, origin)
      -- WARNING: Hotspot!
      local raycast_origin = origin + Point3(0, STANDING_RAYCAST_HEIGHT, 0)
      local sampling_cube = self._sampling_cube:translated(raycast_origin)
      local result = {}

      local get_entity_data = radiant.entities.get_entity_data
      local table_insert = table.insert
      local recently_seen_irrelevant_items = self._recently_seen_irrelevant_items
      local recently_seen_entities = self._recently_seen_entities
      local distance_to_squared = origin.distance_to_squared
      local catalog = stonehearth.catalog
      local get_catalog_data = catalog.get_catalog_data

      local n = stats.samples + 1                                                         -- [stonehearth_expanded]
      stats.samples = n
      for id, item in pairs(get_entities_in_cube(sampling_cube)) do
         if recently_seen_entities[id] then
            -- [stonehearth_expanded] the radius of a new item (stock :499-505); stock: result[id] = item
            local target_point = item:get_component('mob'):get_world_location()
            if target_point and distance_to_squared(raycast_origin, target_point) <= MAX_SQUARED_RADIUS then
               result[id] = item
            else
               local left = stats.left_out + 1
               stats.left_out = left
               if left == 1 then
                  log('appeal_sample_radius: patched code is running (first seen item outside the radius left out)')
               end
            end
         elseif not recently_seen_irrelevant_items[id] then
            local catalog_data = get_catalog_data(catalog, item:get_uri())
            local appeal = catalog_data and catalog_data.appeal
            if appeal then
               local target_point = item:get_component('mob'):get_world_location()
               if target_point then
                  if distance_to_squared(raycast_origin, target_point) <= MAX_SQUARED_RADIUS then
                     result[id] = item
                  end
               end
            else
               recently_seen_irrelevant_items[id] = true
            end
         end
      end
      if n % AP_REPORT_EVERY == 0 then                                                    -- [stonehearth_expanded]
         log(string.format('appeal_sample_radius: %d samples, %d seen items outside the radius left out', n, stats.left_out))
      end
      return result
   end
   cls._get_surrounding_items = get_surrounding_items
   appeal_sample.radius_fns = { _get_surrounding_items = get_surrounding_items }
   log('appeal_sample_radius: on (an item seen before counts toward appeal only inside the sample radius, as a new one)')
end

-- FIX appeal_seen_items (on by default, GAMEPLAY: stock bug fix, the user's decision 2026-11-22) -------------------------------
-- docs\ai_churn.md sections 9 + 10. _get_surrounding_items (appeal_component.lua:480-513) returns a map keyed by entity
-- id, and two stock loops walk it with ipairs, which stops at the first missing integer key - so in the game their
-- bodies never run:
--  - _check_and_reveal_preferences (:458-478, ipairs at :465): an item a hearthling walks past never reveals its
--    preference for it (the "new preference" dot on the character sheet), and _thought_provoking_item_uri stays nil,
--    so the like / love thought bubble of _update_effective_appeal (:347-373) never shows;
--  - _sample_environment (:294-309, ipairs at :303): no seen item becomes a conversation subject. That loop has a
--    second bug: it adds the items that are not in self._recently_seen_entities, but get_local_appeal (:288-292) has
--    already run _get_aggregate_appeal_of_items (:395-456), which puts every item into that cache (:418) - so with
--    pairs alone it would still add nothing.
-- With the switch on:
--  - _check_and_reveal_preferences is the stock function walking the whole map (pairs). Of several items of the highest
--    rank (love > like; a dislike never) the one with the lowest entity id gives the bubble's item, so the choice does
--    not depend on the map's order (over the ids stock reached, it kept the first one: the lowest too).
--  - _sample_environment (appeal_sample_environment above) runs get_local_appeal's two steps itself and notes the items
--    that are not in the cache before the aggregate fills it; after the mark it calls subjects:add_subject(uri) for
--    each of them, in the map's order (the stock loop with pairs, on the cache as it was before this sample). The cache
--    is cleared every 6-8 game hours (stock activate :122-127), so an item becomes a subject again when seen after that.
--  - Everything else is stock: the aggregate, the value written to last_sample, the mark, the reveal itself
--    (_reveal_item_preference marks and adds the permanent subject override), the bubble's timers.
-- Cost (docs\ai_churn.md section 10): each sample reads every item's uri once more; each new item costs an add_subject
-- (Lua, a random sentiment for a new subject) and marks the hearthling's subject_matter datastore, which the engine
-- then encodes whole and sends; subject tables keep one entry per uri seen. Counted in stonehearth_expanded_aifix._appeal_seen_items
-- (samples, subjects added, samples with a new item, preferences revealed by sight, samples with a liked / loved item
-- in view), logged every 50,000 samples.
-- Applies only if the class's functions are exactly the stock 21 (or appeal_sample_radius' _get_surrounding_items);
-- stands down otherwise; with another mod's fix: PAIRS (pair). Runs before appeal_noop_mark (ORDER), which accepts these two functions.
local SEEN_RANK = { love = 2, like = 1, dislike = 0 }   -- stock DISPLAY_RANKING_BY_PREFERENCE (appeal_component.lua:24-28)

local function fix_appeal_seen_items()
   if config('appeal_seen_items', true) ~= true then
      return 'off (mods.stonehearth_expanded_aifix.appeal_seen_items = false; default true)'
   end
   local twin_why = PAIRS.pair('appeal_seen_items', PAIRS.slot('stonehearth.components.appeal.appeal_component', '_check_and_reveal_preferences'))
   if twin_why then
      return twin_why
   end
   local cls, why = appeal_class(nil)
   if not cls then
      return why
   end
   local stats = { samples = 0, subjects_added = 0, samples_with_new = 0, revealed = 0, liked_in_view = 0 }
   stonehearth_expanded_aifix._appeal_seen_items = stats

   -- stock appeal_component.lua:458-478: pairs instead of ipairs (stock 465), the lowest id among equal ranks
   function cls:_check_and_reveal_preferences(items)
      --Start at DISLIKE, and we only save an item for display if it's > this, so we won't show DISLIKES in a thought
      local highest_rank = SEEN_RANK.dislike
      local highest_id = nil

      --Assume there's nothing worth thought-bubbling about
      self._thought_provoking_item_uri = nil

      for id, item in pairs(items) do
         local uri = item:get_uri()
         local preference = self._sv.item_preferences[uri]
         if preference then
            local flags = self._sv.item_discovered_flags
            local unrevealed = flags ~= nil and not flags[uri]
            self:_reveal_item_preference(uri)
            if unrevealed then
               stats.revealed = stats.revealed + 1
            end

            local rank = SEEN_RANK[preference]
            if rank > highest_rank or (rank == highest_rank and highest_id ~= nil and id < highest_id) then
               --We found something to think about!
               highest_rank = rank
               highest_id = id
               self._thought_provoking_item_uri = uri
            end
         end
      end
   end
   appeal_seen_fns = { _check_and_reveal_preferences = cls._check_and_reveal_preferences,
                       _sample_environment = appeal_sample_environment }
   appeal_sample.seen = stats
   cls._sample_environment = appeal_sample_environment
end

-- FIX appeal_noop_mark (exact; on by default; off: mods.stonehearth_expanded_aifix.appeal_noop_mark = false) ---------------------
-- docs\ai_churn.md. Stock AppealComponent:_sample_environment (appeal_component.lua:294-309) runs from the hearthling's
-- grid position trace every 3 blocks walked and always calls self.__saved_variables:mark_changed(), so the engine
-- encodes the whole appeal datastore again at the end of the tick and sends it to the clients - also when the sample is
-- the same number as the last one and nothing else in the datastore changed (61 % of the samples on the 200 save; the
-- appeal datastore is the largest remoted controller by bytes there, 12.8 KB per tick).
-- The replacement is the stock function with one change: it skips that mark_changed() when
--   (a) the new sample is the same number as self._sv.last_sample (== and the same sign of zero; NaN is never equal), and
--   (b) the instance is "untouched": no other function of the class has run on it since this function's last
--       mark_changed(). Every class function that writes _sv or marks (initialize, destroy, activate,
--       generate_item_preferences, set_item_preferences, mark_item_preferences_seen_command, _reveal_item_preference,
--       _update_effective_appeal) clears the flag on entry, before the stock body runs (an error inside it leaves the
--       flag cleared); the replacement sets it right after its own mark_changed(). The other class functions only read
--       _sv (they write the instance's caches, the thought / subject / bubble components and debug shapes).
-- (c) The class functions that write _sv WITHOUT marking (initialize, activate, generate_item_preferences,
--     set_item_preferences) mark_changed() first, before the stock body, if a mark of this instance was skipped since
--     its last real mark ("pending"): in stock that skipped mark could still hold the datastore dirty in the same tick,
--     and the tick's encode would carry their write along. (mark_changed only flags the datastore; the encode reads
--     the table at the end of the tick, so marking first is the same as marking after.)
-- Why it is exact: under (a) and (b) nothing in the instance's _sv was written since the replacement's last
-- mark_changed() - stock, ACE 0.9.6.21b, the DLC smods and our mods write appeal _sv only inside the class functions
-- (grep 2026-11-22; set_item_preferences keeps the caller's tables, and its only callers, game creation stock / ACE,
-- never write them again), and last_sample gets the same value back. So the encode that followed that mark already
-- sent exactly the current content, and the skipped mark would send the same bytes again. A later write in the same
-- tick marks itself (the marking writers) or is marked by (c). (c) can mark where stock was not dirty any more (the
-- skip was in an earlier tick): the client then gets the write sooner than in stock, never later. That needs one of
-- the four non-marking writers on a hearthling that has already sampled; stock and ACE call them only while an
-- instance is created (initialize / activate) or before the hearthling is in the world (game creation, the embark
-- roster's regenerate_stats, new citizens, travelers' new appeal component), so in the game (c) does not fire - its
-- count is logged with the share (pending marks), and anything but 0 means some code calls them on a live hearthling.
-- The remoted datastore's only readers are the citizen character sheet (stock and ACE), whose observers draw from the
-- values; no Lua traces it. The value written to last_sample, the reveal and subject calls and their order are
-- stock's. Error texts raised by the replacement's own lines name this file (as for every replaced stock function).
-- With appeal_seen_items on, the same holds: its sample reveals only through _reveal_item_preference (a marking writer,
-- so (b) is cleared before the mark decision) and adds subjects to the subject_matter component (another datastore).
-- Applies only if the class's functions are exactly the stock 21 (names and line spans of appeal_component.lua), or
-- appeal_seen_items' two, or appeal_sample_radius' one; stands down otherwise; with another mod's fix: PAIRS (pair). Counts samples / skipped marks / pending marks in
-- stonehearth_expanded_aifix._appeal_noop_mark and logs them every 50,000 samples.
local AP_WRITERS = { 'initialize', 'destroy', 'activate', 'generate_item_preferences', 'set_item_preferences',
                     'mark_item_preferences_seen_command', '_reveal_item_preference', '_update_effective_appeal' }
local AP_UNMARKED = { initialize = true, activate = true, generate_item_preferences = true, set_item_preferences = true }

local function fix_appeal_noop_mark()
   if config('appeal_noop_mark', true) ~= true then
      return 'off (mods.stonehearth_expanded_aifix.appeal_noop_mark = false; default true)'
   end
   local twin_why = PAIRS.pair('appeal_noop_mark', PAIRS.slot('stonehearth.components.appeal.appeal_component', '_sample_environment'))
   if twin_why then
      return twin_why
   end
   local cls, why = appeal_class(appeal_seen_fns)   -- appeal_seen_items' two functions (when it is on), no one else's
   if not cls then
      return why
   end

   local untouched = setmetatable({}, { __mode = 'k' })   -- instance -> true while (b) holds
   local pending = setmetatable({}, { __mode = 'k' })     -- instance -> true: a mark was skipped since its last real one
   local stats = { samples = 0, skipped = 0, pending_marks = 0 }
   stonehearth_expanded_aifix._appeal_noop_mark = stats
   local announce = true

   for _, name in ipairs(AP_WRITERS) do
      local orig = cls[name]
      if AP_UNMARKED[name] then
         cls[name] = function(self, ...)
            if self ~= nil then
               untouched[self] = nil
               if pending[self] then                     -- (c)
                  pending[self] = nil
                  stats.pending_marks = stats.pending_marks + 1
                  self.__saved_variables:mark_changed()
               end
            end
            return orig(self, ...)
         end
      else
         local ends = name == 'destroy'                  -- no encode follows a destroy: nothing is pending any more
         cls[name] = function(self, ...)
            if self ~= nil then
               untouched[self] = nil
               if ends then pending[self] = nil end
            end
            return orig(self, ...)
         end
      end
   end
   appeal_noop_activate = cls.activate                   -- (recipe_listen_one accepts this wrapper)

   -- the mark_changed() of the sample (stock appeal_component.lua:298), called by appeal_sample_environment right after
   -- it wrote last_sample (previous: the value before)
   appeal_sample.mark = function(self, previous, aggregate_appeal)
      local n = stats.samples + 1
      stats.samples = n
      if untouched[self] and previous == aggregate_appeal and (aggregate_appeal ~= 0 or 1 / previous == 1 / aggregate_appeal) then
         stats.skipped = stats.skipped + 1
         pending[self] = true
         if announce then
            announce = false
            log('appeal_noop_mark: patched code is running (first mark skipped)')
         end
      else
         self.__saved_variables:mark_changed()
         untouched[self] = true
         pending[self] = nil
      end
      if n % AP_REPORT_EVERY == 0 then
         log(string.format('appeal_noop_mark: %d samples, %d marks skipped (%.1f %%), %d pending marks', n, stats.skipped,
                           100 * stats.skipped / n, stats.pending_marks))
      end
   end
   cls._sample_environment = appeal_sample_environment
end

-- FIX mob_reuse (exact; OFF until its in-game verify run; on: mods.stonehearth_expanded_aifix.mob_reuse = true) ----------------
-- 1.1 item 26 round 2 (docs\lua_update_item26_round2.md). Stock radiant.entities.get_world_location and
-- get_world_grid_location (entities.lua:367-370 / 373-376) look the entity's mob component up on every call:
--    local mob = entity:get_component('mob')
--    return mob and mob:get_world_location()
-- and the engine makes a new Lua object (a luabind userdata holding a weak reference) for the component each time, which
-- the Lua GC then has to find, finalize and free (luabind census 2026-12-03: ~500 Mob objects per tick on the 200 save, a
-- third of them from these two functions; the pet "check out random friend" think, pet_friend_scan below, makes one more
-- per citizen it looks at). The fix keeps the first mob object per Entity object (a weak-keyed table) and uses it again
-- while that entity is valid.
-- Why it is exact:
--   - it is only used for an Entity userdata (the engine's instance metatable and the Entity class's own is_valid
--     function, both read from the root entity) that is valid; anything else (an invalid entity, a table, another class,
--     nil) goes to the stock function itself, with its answer or its error;
--   - a valid entity keeps its C++ component map (Entity::is_valid = the entity's weak reference is alive). That map
--     changes only through add_component, which never replaces a component the entity has, and remove_component, which
--     nothing calls for 'mob' (grep of stock 1.1.0.949, ACE 0.9.6.22c with its JSON-driven remove_components lists, the 57
--     Workshop items on the dev PC and our mods, 2026-12-04). While an entity is destroyed its Lua components' destroy
--     runs with the entity still valid and its C++ components in place (radiant::om::DestroyEntity 0x180633520 ->
--     0x18062ac40), and is_valid answers false from the moment the entity is freed;
--   - so the kept object wraps the C++ Mob that get_component('mob') would wrap now, and its methods read that Mob's
--     current state: the same location, a new Point3 for each call as in stock. The kept object never leaves these
--     functions, so its identity is never seen. What changes: fewer component lookups and fewer Lua objects (GC timing).
-- The functions are replaced only while they are the stock ones (same_span); code that copied them into a local before
-- this fix ran keeps stock's (exact either way). pet_friend_scan uses the same table for the citizens it looks at.
-- With mods.stonehearth_expanded_aifix.verify = true every reused answer is also computed by the stock function and
-- compared (log "mob_reuse: VERIFY mismatch"; stock's answer is returned). Counts in a log line every 1,000,000 calls.
local MR_ENTITIES_FILE = 'radiant/modules/entities.lua'
local MR_REPORT_EVERY = 1000000
local MR_WEAK_K = { __mode = 'k' }
-- shared with pet_friend_scan: cache = Entity userdata -> its mob object (nil while the fix is off)
local MR = { cache = nil, verify = false, pet_hits = 0, pet_kept = 0, mismatches = 0 }
stonehearth_expanded_aifix._mob_reuse = MR

-- the engine's instance metatable and the Entity class's is_valid, read from the root entity once it exists
local mr_meta, mr_is_valid
local function mr_known()
   if mr_is_valid ~= nil then
      return true
   end
   local root = radiant._root_entity
   if type(root) ~= 'userdata' then
      return false
   end
   local meta, iv = getmetatable(root), root.is_valid
   if meta == nil or type(iv) ~= 'function' or iv(root) ~= true then
      return false
   end
   mr_meta, mr_is_valid = meta, iv
   return true
end
-- true for a valid Entity userdata (and nothing else); raises for nothing
local function mr_valid_entity(entity)
   return type(entity) == 'userdata' and (mr_is_valid ~= nil or mr_known()) and getmetatable(entity) == mr_meta
         and entity.is_valid == mr_is_valid and mr_is_valid(entity) == true
end
local function mr_same_point(a, b)
   if a == nil or b == nil then
      return a == nil and b == nil
   end
   local ax, ay, az, bx, by, bz = a.x, a.y, a.z, b.x, b.y, b.z
   return (ax == bx or (ax ~= ax and bx ~= bx)) and (ay == by or (ay ~= ay and by ~= by)) and (az == bz or (az ~= az and bz ~= bz))
end
-- verify mode: the kept object's answer (protected: the object of a removed component would raise) against stock's
-- answer `want`; stock's when they differ
function MR.check(kept, method, entity, want)
   local okg, got = pcall(kept[method], kept)
   if okg and mr_same_point(got, want) then
      return got
   end
   MR.mismatches = MR.mismatches + 1
   if MR.mismatches <= 5 then
      log(string.format('mob_reuse: VERIFY mismatch (%s) for %s: reused %s, stock %s', method, tostring(entity),
            okg and tostring(got) or ('error ' .. tostring(got)), tostring(want)))
   end
   return want
end
MR.valid_entity = mr_valid_entity

local function fix_mob_reuse()
   if config('mob_reuse', false) ~= true then
      return 'off (on: mods.stonehearth_expanded_aifix.mob_reuse = true)'
   end
   local verify = config('verify', false) == true
   local cache = setmetatable({}, MR_WEAK_K)
   MR.cache, MR.verify = cache, verify
   local E = radiant.entities
   local STOCK_LOC, STOCK_GRID = E.get_world_location, E.get_world_grid_location
   if not same_span(STOCK_LOC, MR_ENTITIES_FILE, 367, 370) or not same_span(STOCK_GRID, MR_ENTITIES_FILE, 373, 376) then
      log('mob_reuse: radiant.entities.get_world_location / get_world_grid_location are not the stock ones; only the pet scan reuses mob objects')
      return nil
   end

   local calls, hits, kept, stock_calls, gone, no_mob = 0, 0, 0, 0, 0, 0
   local ran = false
   local function count()
      calls = calls + 1
      if calls % MR_REPORT_EVERY == 0 then
         log(string.format('mob_reuse: %d calls: %d reused, %d looked up and kept, %d without a mob, %d stock (not a valid Entity; %d of them kept entities found invalid); pet scan: %d reused, %d kept%s',
               calls, hits, kept, no_mob, stock_calls, gone, MR.pet_hits, MR.pet_kept, verify and (', ' .. MR.mismatches .. ' VERIFY mismatches') or ''))
      end
   end
   MR.counts = function() return { calls = calls, hits = hits, kept = kept, no_mob = no_mob, stock_calls = stock_calls, gone = gone } end

   -- stock entities.lua:367-370, the mob object kept per valid Entity
   E.get_world_location = function(entity)
      local mob = cache[entity]
      if mob ~= nil then
         if mr_is_valid(entity) then                   -- a kept key is an Entity userdata (checked when it was kept)
            hits = hits + 1
            count()
            if verify then
               return MR.check(mob, 'get_world_location', entity, STOCK_LOC(entity))
            end
            return mob:get_world_location()
         end
         cache[entity] = nil                           -- destroyed: stock's answer from now on
         gone = gone + 1
      elseif mr_valid_entity(entity) then
         mob = entity:get_component('mob')
         if not mob then
            no_mob = no_mob + 1
            count()
            return mob
         end
         cache[entity] = mob
         kept = kept + 1
         count()
         if not ran then
            ran = true
            log('mob_reuse: patched code is running' .. (verify and ' (verify on)' or ''))
         end
         return mob:get_world_location()
      end
      stock_calls = stock_calls + 1
      count()
      return STOCK_LOC(entity)
   end

   -- stock entities.lua:373-376, the same
   E.get_world_grid_location = function(entity)
      local mob = cache[entity]
      if mob ~= nil then
         if mr_is_valid(entity) then
            hits = hits + 1
            count()
            if verify then
               return MR.check(mob, 'get_world_grid_location', entity, STOCK_GRID(entity))
            end
            return mob:get_world_grid_location()
         end
         cache[entity] = nil
         gone = gone + 1
      elseif mr_valid_entity(entity) then
         mob = entity:get_component('mob')
         if not mob then
            no_mob = no_mob + 1
            count()
            return mob
         end
         cache[entity] = mob
         kept = kept + 1
         count()
         if not ran then
            ran = true
            log('mob_reuse: patched code is running' .. (verify and ' (verify on)' or ''))
         end
         return mob:get_world_grid_location()
      end
      stock_calls = stock_calls + 1
      count()
      return STOCK_GRID(entity)
   end
   if verify then
      log('mob_reuse: verify mode on')
   end
   return nil
end

-- FIX pet_friend_scan (exact; on by default; off: mods.stonehearth_expanded_aifix.pet_friend_scan = false) ----------------------------
-- Scaling study 2026-11-22 (docs\scaling_study.md, runs 20261122_092839 .. 112435): stock pet_lib.get_friends_nearby
-- (pet_lib.lua:4-54; its only caller is the pets' idle "check out random friend", check_out_random_friend_action.lua:17)
-- walks every citizen of every friendly player on every think: 4x 0.27 / 0.69 / 1.29 / 2.50 ms per tick for 105 / 205 /
-- 305 / 405 citizens (pets x citizens). Half of that time (50-52 % of its samples) is the per-citizen
-- radiant.entities.is_entity_suspended (entities.lua:93-95 -> has_buff 824-831 -> get_component('stonehearth:buffs') ->
-- BuffsComponent:has_buff 78-81), which asks whether the citizen holds 'stonehearth:buffs:hidden:suspended' (away on a
-- dispatch quest, or its player disconnected): an answer that changes only when that buff is added or removed.
-- The replacement is the stock function with one change: for a valid citizen the suspended answer comes from a memory
-- (citizen id -> the citizen object (weak) and stock's own answer for it), filled by calling the real
-- is_entity_suspended. The memory is dropped whenever something may have changed an answer ("generation" counter):
--   - BuffsComponent add_buff / remove_buff called with that buff's uri (before and after the call: has_buff reads
--     _sv.ref_counts[uri], and only these two write that key for that uri - stock buffs_component.lua 40-102, ACE
--     0.9.6.21b ace_buffs_component.lua 226-513; initialize starts an empty table, restore runs at load; grep of stock,
--     ACE, the DLC smods and the 54 Workshop smods 2026-11-22: no other code writes ref_counts or patches the class);
--   - BuffsComponent destroy (the component removed or its entity destroyed: has_buff then answers false; also covers
--     ACE's add_buff that counted a buff whose controller destroyed itself, so destroy's remove loop misses it) and restore.
-- Why it is exact: has_buff(valid entity, uri) depends only on the entity's buffs component and its ref_counts[uri].
-- Every write of either goes through a wrapped function, which drops the memory, so a remembered answer is the one
-- stock would compute now. Everything else is stock's code in stock's order: the citizens in the same order, the same
-- range test (a NaN distance passes, as in stock), the same list and count. The suspended question is asked after
-- is_valid instead of before it (both are reads); an invalid citizen still gets stock's is_entity_suspended call (its
-- answer or its error) and is skipped as in stock. check_if_busy (no caller passes it) goes to the stock function.
-- The buffs class is wrapped at the first call (ACE mixes its version in at its own required_loaded); the fix then
-- checks on every call that the wrappers, has_buff and radiant.entities' two functions are still the ones it saw and
-- stands down for the rest of the session if not (stock from then on), as it does when the class is not stock's or
-- ACE 0.9.6.21b's. With mods.stonehearth_expanded_aifix.verify = true every remembered answer is also asked again and compared.
-- Counts in stonehearth_expanded_aifix._pet_friend_scan, logged every 5,000 calls (20,000 before 2026-12-04: a 15-minute run on the 405 save makes fewer).
-- Two more exact steps in the citizen loop (1.1 item 26 round 2, docs\lua_update_item26_round2.md):
--   - mob_reuse on (the fix above): the citizen's mob object comes from mob_reuse's table, kept the first time the citizen
--     is seen (stock: citizen:add_component('mob') on every think, a new Lua object each time). The citizen is valid
--     here (stock's is_valid just answered), and a valid entity's mob is the same C++ Mob (mob_reuse's argument);
--   - pet_dist_sq (OFF until its in-game verify run; on: mods.stonehearth_expanded_aifix.pet_dist_sq = true): the squared distance is
--     pet_location:distance_to_squared(citizen_location) instead of (pet_location - citizen_location):length_squared(),
--     without the difference Point3 and luabind's operator dispatch. The same double, bit for bit: the engine's
--     Point<double,3>::distance_to_squared (0x1809a44c0) is subsd x3 (this - other), mulsd x3, then + 0.0, + y*y, + z*z;
--     operator- (__sub, 0x1809b3df0) is the same three subsd (left - right) and length_squared (0x1809a2dd0) the same
--     mulsd / addsd sequence (dumpbin of stonehearthd.dll 1.1.0.949). verify = true also computes stock's and compares.
local PF_PET_LIB_FILE = 'stonehearth/ai/lib/pet_lib.lua'
local PF_ENTITIES_FILE = 'radiant/modules/entities.lua'
local PF_BUFFS_FILE = 'stonehearth/components/buffs/buffs_component.lua'
local PF_ACE_BUFFS_FILE = 'stonehearth_ace/monkey_patches/ace_buffs_component.lua'
local PF_SUSPENDED = 'stonehearth:buffs:hidden:suspended'
local PF_REPORT_EVERY = 5000
local PF_WEAK_V = { __mode = 'v' }
-- the buffs class versions whose writers were read: stock alone, or with ACE 0.9.6.21b mixed in
local PF_WRITERS = {
   { add_buff = { PF_BUFFS_FILE, 40, 76 }, remove_buff = { PF_BUFFS_FILE, 83, 102 },
     destroy = { PF_BUFFS_FILE, 34, 38 }, restore = { PF_BUFFS_FILE, 23, 32 } },
   { add_buff = { PF_ACE_BUFFS_FILE, 226, 412 }, remove_buff = { PF_ACE_BUFFS_FILE, 414, 513 },
     destroy = { PF_ACE_BUFFS_FILE, 72, 75 }, restore = { PF_ACE_BUFFS_FILE, 18, 22 } },
}

-- With another mod (its twin of this fix is installed in ACE games only, on ACE's event): ours runs in either order.
-- Ours first: the twin's own stock check skips it. The other mod first: the slot holds its twin; ours is a full copy of
-- the stock function and never calls the slot's function except for check_if_busy (no caller) and after a stand-down, so
-- ours takes the slot; stock pet_lib.lua is then proven by its two other functions (get_talk_to_friend_weight 56-63,
-- is_owner 65-68). Its pet distance part (squared distance by the engine, the twin of our pet_dist_sq) lives inside the
-- twin's function and installs only after it, so it is off with the twin in both orders. In the buffs class its functions
-- of other bugs may hold add_buff (ACE games) or remove_buff: they write ref_counts only for the call's uri inside the
-- call (or through the slot's remove_buff), so ours wraps them as it wraps stock's / ACE's; destroy, restore and
-- has_buff must still be stock's or ACE's (they tell which class is under the other mod's functions).
local PF_OTHER_WRITERS = { add_buff = { 'v240_buffs.lua' }, remove_buff = { 'invisible_wins.lua', 'v410_wins.lua', 'v530_wins.lua' } }

local function fix_pet_friend_scan()
   if config('pet_friend_scan', true) == false then
      return 'off (mods.stonehearth_expanded_aifix.pet_friend_scan = false)'
   end
   local okp, pet_lib = pcall(radiant.mods.require, 'stonehearth.ai.lib.pet_lib')
   if not okp or type(pet_lib) ~= 'table' then
      return 'pet_lib not found'
   end
   local stock = pet_lib.get_friends_nearby       -- stock's function, or the other mod's twin that ours takes (the fallback then)
   local took = nil
   if not same_span(stock, PF_PET_LIB_FILE, 4, 54) then
      took = PAIRS.file('pet_friend_scan', stock)
      if not took or not same_span(pet_lib.get_talk_to_friend_weight, PF_PET_LIB_FILE, 56, 63)
            or not same_span(pet_lib.is_owner, PF_PET_LIB_FILE, 65, 68) then
         return 'pet_lib.get_friends_nearby is not the stock one' .. (took and ' (another mod\'s fix of this bug holds it, but pet_lib.lua is not the stock file)' or '')
      end
   end
   local E = radiant.entities
   local IS_SUSP, HAS_BUFF = E.is_entity_suspended, E.has_buff
   if not same_span(IS_SUSP, PF_ENTITIES_FILE, 93, 95) or not same_span(HAS_BUFF, PF_ENTITIES_FILE, 824, 831) then
      return 'radiant.entities.is_entity_suspended / has_buff are not the stock ones'
   end
   local verify = config('verify', false) == true
   local dist_sq = config('pet_dist_sq', false) == true

   local S = { calls = 0, checked = 0, remembered = 0, asked = 0, dropped = 0, stock_calls = 0, mismatches = 0, dist_mismatches = 0 }
   stonehearth_expanded_aifix._pet_friend_scan = S
   local gen = 0                          -- +1 on every call that may change a suspended answer
   local memo_gen = 0
   local memo_val, memo_obj = {}, setmetatable({}, PF_WEAK_V)
   local state = 'pending'                -- 'pending' (class not wrapped yet), 'on', 'off' (stock from now on)
   local BC, BC_HAS, destroy_field
   local W = {}                           -- field -> our wrapper
   local other_over = {}                    -- The other mod's writer functions (other bugs) that ours wraps

   -- inside a wrapped writer (busy > 0) answers are neither remembered nor taken from the memory: a think started
   -- synchronously from inside it (a buff script, an AI reconsider) asks stock. A writer that raises leaves busy > 0,
   -- so from then on every answer is asked (exact, without the saving).
   local busy = 0
   local function left(...)
      busy = busy - 1
      gen = gen + 1
      return ...
   end
   local function install()
      local okb, cls = pcall(radiant.mods.require, 'stonehearth.components.buffs.buffs_component')
      if not okb or type(cls) ~= 'table' then
         return 'BuffsComponent not found'
      end
      local has = rawget(cls, 'has_buff')
      if not same_span(has, PF_BUFFS_FILE, 78, 81) then
         return 'BuffsComponent.has_buff is not the stock one'
      end
      -- ACE's class library keeps a class's own destroy as __user_destroy (unclasslib.lua:83-89); stock's keeps destroy
      local dfield = rawget(cls, '__user_destroy') ~= nil and '__user_destroy' or 'destroy'
      local known = false
      local function writer_ok(field, spec, held)
         local fn = rawget(cls, field)
         if same_span(fn, spec[1], spec[2], spec[3]) then
            return true
         end
         for _, file in ipairs(PF_OTHER_WRITERS[field]) do
            if PAIRS.holds(fn, file) then
               held[#held + 1] = field .. ' ' .. file
               return true
            end
         end
         return false
      end
      for _, v in ipairs(PF_WRITERS) do
         local held = {}
         if writer_ok('add_buff', v.add_buff, held) and writer_ok('remove_buff', v.remove_buff, held)
               and same_span(rawget(cls, dfield), v.destroy[1], v.destroy[2], v.destroy[3])
               and same_span(rawget(cls, 'restore'), v.restore[1], v.restore[2], v.restore[3]) then
            known = true
            other_over = held
         end
      end
      if not known then
         return 'BuffsComponent add_buff / remove_buff / destroy / restore are not stock\'s or ACE 0.9.6.21b\'s'
      end
      for _, field in ipairs({ 'add_buff', 'remove_buff' }) do
         local orig = rawget(cls, field)
         W[field] = function(self, uri, ...)
            if uri == PF_SUSPENDED then
               busy = busy + 1
               gen = gen + 1
               return left(orig(self, uri, ...))
            end
            return orig(self, uri, ...)
         end
      end
      for _, field in ipairs({ dfield, 'restore' }) do
         local orig = rawget(cls, field)
         W[field] = function(...)
            busy = busy + 1
            gen = gen + 1
            return left(orig(...))
         end
      end
      for field, fn in pairs(W) do
         rawset(cls, field, fn)
      end
      BC, BC_HAS, destroy_field = cls, has, dfield
      return nil
   end
   local function intact()
      return rawget(BC, 'add_buff') == W.add_buff and rawget(BC, 'remove_buff') == W.remove_buff
            and rawget(BC, destroy_field) == W[destroy_field] and rawget(BC, 'restore') == W.restore
            and rawget(BC, 'has_buff') == BC_HAS and E.is_entity_suspended == IS_SUSP and E.has_buff == HAS_BUFF
   end
   local function stand_down(why)
      state = 'off'
      log('pet_friend_scan: stood down (' .. why .. '); the stock function from now on')
   end
   -- stock's is_entity_suspended(citizen) for a valid citizen, from the memory when nothing changed since
   local function suspended(id, citizen)
      if busy > 0 then
         S.asked = S.asked + 1
         return IS_SUSP(citizen)
      end
      if memo_gen ~= gen then
         memo_val, memo_obj, memo_gen = {}, setmetatable({}, PF_WEAK_V), gen
         S.dropped = S.dropped + 1
      end
      if rawequal(memo_obj[id], citizen) then
         S.remembered = S.remembered + 1
         local v = memo_val[id]
         if verify then
            local real = IS_SUSP(citizen)
            if (not real) ~= (not v) then
               S.mismatches = S.mismatches + 1
               if S.mismatches <= 5 then
                  log(string.format('pet_friend_scan: VERIFY mismatch for %s: remembered %s, stock %s', tostring(citizen), tostring(v), tostring(real)))
               end
               v = real
            end
         end
         return v
      end
      local v = IS_SUSP(citizen)
      memo_val[id], memo_obj[id] = v, citizen
      S.asked = S.asked + 1
      return v
   end

   pet_lib.get_friends_nearby = function(pet, range, check_if_busy)
      if state ~= 'on' then
         if state == 'pending' then
            local okw, why = pcall(install)
            if not okw then
               stand_down('error: ' .. tostring(why))
            elseif why then
               stand_down(why)
            else
               state = 'on'
               log(string.format('pet_friend_scan: patched code is running (buffs class wrapped: add_buff, remove_buff, %s, restore%s%s%s%s)',
                     destroy_field, MR.cache and '; mob objects reused' or '', dist_sq and '; distance_to_squared' or '',
                     verify and '; verify on' or '',
                     #other_over > 0 and ('; over the other mod\'s ' .. table.concat(other_over, ', ') .. ' (other bugs)') or ''))
            end
         end
         if state ~= 'on' then
            S.stock_calls = S.stock_calls + 1
            return stock(pet, range, check_if_busy)
         end
      end
      if check_if_busy then
         S.stock_calls = S.stock_calls + 1
         return stock(pet, range, check_if_busy)
      end
      if not intact() then
         stand_down('the buffs class or radiant.entities changed after the fix wrapped it')
         S.stock_calls = S.stock_calls + 1
         return stock(pet, range, check_if_busy)
      end
      local n = S.calls + 1
      S.calls = n
      if n % PF_REPORT_EVERY == 0 then
         log(string.format('pet_friend_scan: %d calls, %d citizens checked, suspended answers: %d remembered, %d asked; memory dropped %d times, %d stock calls%s',
               n, S.checked, S.remembered, S.asked, S.dropped, S.stock_calls,
               verify and (', ' .. S.mismatches .. ' VERIFY mismatches, ' .. S.dist_mismatches .. ' distance VERIFY mismatches') or ''))
      end

      -- stock pet_lib.lua:5-54, with the suspended answer from suspended() for a valid citizen
      local pet_location = pet:add_component('mob'):get_world_location()
      if not pet_location then
         return {}, 0
      end

      local friends = {}
      local num_friends = 0
      local range_squared = range * range
      local player_id = radiant.entities.get_player_id(pet)
      local pet_id = pet:get_id()

      local is_entity_suspended = radiant.entities.is_entity_suspended
      local mob_cache, mr_verify = MR.cache, MR.verify         -- mob_reuse (nil while it is off)
      local mob_hits, mob_kept = 0, 0
      local distance_to_squared = dist_sq and pet_location.distance_to_squared   -- the same Point3, looked up once
      local friendly_players = stonehearth.player:get_friendly_players(player_id)
      for player_id, _ in pairs(friendly_players) do
         local pop = stonehearth.population:get_population(player_id)
         local citizens = pop:get_citizens()
         for id, citizen in citizens:each() do
            S.checked = S.checked + 1
            if not citizen:is_valid() then
               is_entity_suspended(citizen)          -- stock asks this first (its answer or its error), then skips it
            elseif not suspended(id, citizen) and id ~= pet_id then
               -- stock: citizen:add_component('mob'):get_world_location(); the citizen is valid here
               local citizen_location
               local mob = mob_cache and mob_cache[citizen]
               if mob ~= nil then
                  mob_hits = mob_hits + 1
                  if mr_verify then
                     citizen_location = MR.check(mob, 'get_world_location', citizen, citizen:add_component('mob'):get_world_location())
                  else
                     citizen_location = mob:get_world_location()
                  end
               elseif mob_cache then
                  mob = citizen:add_component('mob')
                  if mob and MR.valid_entity(citizen) then
                     mob_cache[citizen] = mob
                     mob_kept = mob_kept + 1
                  end
                  citizen_location = mob:get_world_location()
               else
                  citizen_location = citizen:add_component('mob'):get_world_location()
               end
               if citizen_location then
                  -- stock: (pet_location - citizen_location):length_squared(), the same double (see above)
                  local distance_squared
                  if distance_to_squared then
                     distance_squared = distance_to_squared(pet_location, citizen_location)
                     if verify then
                        local want = (pet_location - citizen_location):length_squared()
                        if not (distance_squared == want or (distance_squared ~= distance_squared and want ~= want)) then
                           S.dist_mismatches = S.dist_mismatches + 1
                           if S.dist_mismatches <= 5 then
                              log(string.format('pet_friend_scan: VERIFY distance mismatch: distance_to_squared %.17g, stock %.17g', distance_squared, want))
                           end
                           distance_squared = want
                        end
                     end
                  else
                     distance_squared = (pet_location - citizen_location):length_squared()
                  end
                  if not (distance_squared > range_squared) then
                     num_friends = num_friends + 1
                     friends[num_friends] = citizen
                  end
               end
            end
         end
      end
      if mob_cache then
         MR.pet_hits, MR.pet_kept = MR.pet_hits + mob_hits, MR.pet_kept + mob_kept
      end

      return friends, num_friends
   end
   if took then
      log('pet_friend_scan: the other mod loaded first: ours took pet_lib.get_friends_nearby from its fix of this bug (' .. took
            .. '); its pet distance part inside it is off with it')
   end
end

-- FIX subject_no_stream (exact; on by default; off: mods.stonehearth_expanded_aifix.subject_no_stream = false) ------------------------
-- docs\net_stream.md, cut 2. Stock SubjectMatterComponent (subject_matter_component.lua) marks its datastore changed in
-- five writers: add_subject :82, clear_subjects :88, clear_overrides :93, set_sentiment_transform_fn :145 and
-- unset_sentiment_transform_fn :150. Each mark makes the engine encode the whole subject table (on the 200 save ~21 KB
-- per encode, 0.45 ms) and send it to every client, which decodes it and rebuilds the table. Nothing ever reads that
-- copy:
--  - no UI file and no client Lua of any installed mod names subject_matter (stock, DLC smods, Workshop ACE 0.9.6.21b,
--    every Workshop item, the cy_* uploads, our mods; grep of every archive 2026-11-22);
--  - no UI wildcard trace expands an entity's components;
--  - no Lua traces this datastore on the server.
-- The replacement is the five stock functions without that mark_changed() line. Why it is exact:
--  - The server's Lua data (_sv) and every side effect are stock's (same writes, same random draws, same events).
--  - Saving does not use the marks: dm::Store::Save 0x40FD40 writes every object, and DataObject::SaveValue mode 1
--    always encodes from the Lua table (docs\save_time.md). So a save holds the same subject tables. (The per-object
--    change timestamp in the file stays at the component's creation: engine bookkeeping, not read by game code.)
--  - The client still gets the table at the object's creation and when a client joins (every object is sent then).
--    After that its copy is no longer refreshed, and nothing reads it.
--  - mark_changed on a destroyed datastore is already a silent no-op (DataStore::mark_changed 0x1686460 modifies only
--    when its weak reference still locks), so a write after a destroy does not differ either.
-- Applies only if the class's functions are exactly the stock 34 (names and line spans); stands down otherwise (with
-- another mod: below). Error texts raised by the replacements' own lines name this file.
local SM_FILE = 'stonehearth/components/subject_matter/subject_matter_component.lua'
local SM_SPANS = {   -- every function of the stock 1.1.0.949 SubjectMatterComponent
   initialize = { 5, 15 }, create = { 17, 20 }, activate = { 22, 32 }, destroy = { 34, 55 }, add_subject = { 57, 84 },
   clear_subjects = { 86, 89 }, clear_overrides = { 91, 94 }, reset = { 96, 99 }, get_override = { 101, 103 },
   add_override = { 105, 108 }, remove_override = { 110, 113 }, get_actives = { 116, 125 },
   get_random_active = { 128, 132 }, get_subject = { 134, 136 }, set_sentiment_transform_fn = { 138, 146 },
   unset_sentiment_transform_fn = { 148, 151 }, _adjust_override = { 153, 190 },
   _create_player_id_listeners = { 192, 202 }, _get_emote = { 205, 211 }, _get_new_emote = { 214, 219 },
   _get_new_sentiment = { 221, 223 }, _get_sentiment_drift = { 227, 259 }, _get_override_counts = { 261, 276 },
   _is_active = { 278, 280 }, _sentiment_to_string = { 282, 290 }, _on_darkness = { 292, 294 },
   _on_interaction = { 296, 300 }, _on_citizen_killed = { 302, 304 }, _on_pet_added = { 306, 316 },
   _set_optionals = { 318, 330 }, _start_new_subject = { 332, 339 }, _transform_sentiment = { 341, 347 },
   _update_existing_entry = { 349, 359 }, _update_overridden_subject = { 361, 369 },
}

-- With another mod: it has no twin of this fix. Its memory fix of another bug (both install lists) pins 14 stock bodies
-- of this class, add_subject and clear_subjects among them, and wraps activate, _start_new_subject and
-- set_sentiment_transform_fn; ours going first would make it skip. So with the other mod installed the fix is decided
-- at the first game loop (it has installed by then, in either order): its fix in place -> ours accepts its three
-- functions (the other 31 stock spans prove the file) and replaces only add_subject, clear_subjects, clear_overrides and
-- unset_sentiment_transform_fn (its fix does not wrap those; entries written by our add_subject go through its entry
-- metatable as stock's would); set_sentiment_transform_fn stays the other mod's (over stock's, so that rare writer
-- still marks).
-- Its fix off or skipped -> all five, as without it.
local SM_V1379 = { activate = true, _start_new_subject = true, set_sentiment_transform_fn = true }

local function sm_install(after_other)
   local okr, cls = pcall(radiant.mods.require, 'stonehearth.components.subject_matter.subject_matter_component')
   if not okr or type(cls) ~= 'table' then
      return 'SubjectMatterComponent not found'
   end
   local v1379 = {}
   for name, span in pairs(SM_SPANS) do
      local fn = rawget(cls, name)
      if not same_span(fn, SM_FILE, span[1], span[2]) then
         if after_other and SM_V1379[name] and PAIRS.file('subject_no_stream', fn) then
            v1379[name] = true
         else
            return 'SubjectMatterComponent:' .. name .. ' is not the stock one (' .. SM_FILE .. ':' .. span[1] .. '-' .. span[2] .. ')'
                  .. (after_other and '; the other mod\'s fix accepted in activate, _start_new_subject, set_sentiment_transform_fn' or '')
         end
      end
   end
   for name, value in pairs(cls) do
      if type(value) == 'function' and SM_SPANS[name] == nil then
         return 'SubjectMatterComponent has a function the stock class does not have (' .. tostring(name) .. ')'
      end
   end
   local stats = { writes = 0 }
   stonehearth_expanded_aifix._subject_no_stream = stats
   local announce = true
   local function wrote()
      stats.writes = stats.writes + 1
      if announce then
         announce = false
         log('subject_no_stream: patched code is running (first write without a mark)')
      end
   end

   -- stock subject_matter_component.lua:57-84 without the mark_changed() of :82
   function cls:add_subject(subject, sentiment_override, optionals)
      local timestamp = stonehearth.calendar:get_elapsed_time()
      local result = self._sv.table[subject]
      optionals = optionals or {}

      -- if the subject is not in our table randomly generate a sentiment and an emote
      if not result then
         result = self:_start_new_subject(sentiment_override, optionals)

      -- if the subject is in the table and is active just refresh the timestamp,
      elseif self:_is_active(result, timestamp) then
         local sentiment = sentiment_override or result.sentiment
         result = self:_update_existing_entry(result, sentiment, optionals)

      -- if the subject is in our table but not active, potentially change opinion
      else
         local sentiment = sentiment_override or self:_get_sentiment_drift(result.sentiment)
         result = self:_update_existing_entry(result, sentiment, optionals)
      end

      result.sentiment_string = self:_sentiment_to_string(result.sentiment)
      result.subject = subject
      result.timestamp = timestamp

      self._sv.table[subject] = result
      wrote()
      return self._sv.table[subject]
   end

   -- stock :86-89 without the mark of :88
   function cls:clear_subjects()
      self._sv.table = {}
      wrote()
   end

   -- stock :91-94 without the mark of :93 (stock writes no _sv here: _subject_overrides is not saved)
   function cls:clear_overrides()
      self._subject_overrides = {}
      wrote()
   end

   -- stock :138-146 without the mark of :145 (not while the other mod's fix holds the slot)
   if not v1379.set_sentiment_transform_fn then
      function cls:set_sentiment_transform_fn(fn)
         self._sv.sentiment_transform_fn = fn

         for subject, entry in pairs(self._sv.table) do
            entry = self:_update_existing_entry(entry, entry.sentiment)
         end

         wrote()
      end
   end

   -- stock :148-151 without the mark of :150
   function cls:unset_sentiment_transform_fn()
      self._sv.sentiment_transform_fn = nil
      wrote()
   end
   if next(v1379) ~= nil then
      log('subject_no_stream: over the other mod\'s fix (another bug; it holds activate, _start_new_subject, set_sentiment_transform_fn): '
            .. 'ours replaced add_subject, clear_subjects, clear_overrides, unset_sentiment_transform_fn; set_sentiment_transform_fn stays the other mod\'s')
   end
end

local function fix_subject_no_stream()
   if config('subject_no_stream', true) == false then
      return 'off (mods.stonehearth_expanded_aifix.subject_no_stream = false)'
   end
   if rawget(_G, OTHER_MOD) ~= nil then
      return PAIRS.later('subject_no_stream', function() return sm_install(true) end)
   end
   return sm_install(false)
end

-- FIX tracker_loop (on by default; off: mods.stonehearth_expanded_aifix.tracker_loop = false) -----------------------------
-- 2026-12-03 18:00: the first version was NOT EXACT IN GAME. Timing run 20261203_175127 (a loaded save) raised "No
-- matching overload found, candidates: bool is_active(NonPersistentTimer const&)" in the calendar tracker: it took the
-- fast path for every userdata timer, but a bucket also held a userdata that is not a NonPersistentTimer and whose
-- is_active lookup is nil. Stock skips such a timer (its comment at time_tracker_controller.lua:76-80: a persistent
-- timer left "naked" without a Lua controller once its datastore was destroyed, e.g. across a save/load). The error
-- left set_now mid-bucket with _next_timers set, so stock's assert failed on every later call. Fixed the same evening:
-- the fast path is chosen per timer from stock's own first lookup (below). Verify run 20261203_191917 (same save, 4x,
-- verify on): 1.19 M timers on the fast path, 54 k through stock's lookups, 0 VERIFY mismatches, 0 script errors, the
-- calendar kept running. On by default again since 2026-12-03 19:40.
-- docs\timer_split_item26.md (1.1 small-wins item 1). Stock TimeTracker:set_now (radiant time_tracker_controller.lua:54-108)
-- fires every due timer of a tracker (realtime, gamestate, calendar; ~90 fires per game tick at 200 hearthlings, 4x). Per
-- timer it looks is_active up twice, get_expire_time once, fire once (inside a new closure for radiant.xpcall) and
-- is_active again. On the engine's NonPersistentTimer (a luabind userdata) every lookup is a call of luabind's instance
-- __index (get_instance_value, stonehearthd 0x10DA2C0). The replacement is stock's function with three changes:
--  - is_active / get_expire_time / fire of a NonPersistentTimer are read once per set_now from a probe
--    NonPersistentTimer this fix made at load. luabind 0.9.1 gives every instance its class's method table as
--    environment, so the probe's lookup returns the function every timer's lookup returns, and a
--    NonPersistentTimer.fire = f assignment (it writes that table) is picked up at the next set_now. Per timer the loop
--    still does stock's first lookup, timer.is_active (once; stock's `timer.is_active and timer:is_active()` reuses
--    it), and takes the fast path only when that is the probe's function (==: identity for functions, no metamethod).
--    Only NonPersistentTimer instances return it: luabind copies a base class's methods into a derived class's table,
--    but no class derives from NonPersistentTimer (the decompile's only uses of its class id 0x1839608c8 are its own
--    registration, method wrappers, constructor and holder; in Lua only time_tracker_controller.lua uses it), and no
--    code stores that function anywhere else. Every other timer (TimerController tables, destroyed controllers, the
--    naked userdata above, anything whose is_active is nil or another function) takes stock's lines. If a timer did
--    return the function without being a NonPersistentTimer, ia(timer) raises the same luabind error stock's
--    timer:is_active() raises, at the same point. The class object cannot be asked: its __index (static_class_gettable,
--    stonehearthd 0x10E4BE0) reads only the class's default table, which methods added with a plain .def are not in
--    (the NonPersistentTimer registration adds them with add_member only), and raises "no static 'is_active' in class
--    'NonPersistentTimer'". What the class answers is logged once at load.
--  - One closure for every fire. set_now stores (method, timer, now) in the closure's upvalues right before each xpcall,
--    and the closure copies them into locals as its first instructions, before anything else can run. So nesting is
--    safe: a callback that runs another tracker's set_now (or anything that reaches the closure again) overwrites the
--    upvalues only after the outer call has read them, and the outer loop never reads them again (it stores them anew
--    before its next fire). A coroutine that yields inside a callback has read them too. A set_now of the same tracker
--    inside a callback fails stock's assert before it reaches the loop, as in stock.
--  - radiant.xpcall inlined: xpcall(closure, radiant.default_xpcall_handler), both looked up per fire as stock does,
--    while radiant.xpcall is the stock one (commons.lua:64-69, compared per fire). Otherwise radiant.xpcall gets a new
--    closure per fire, as in stock.
-- Everything else is stock's text in stock's order: the asserts, the _sv writes, _buckets_per_interval, ipairs over each
-- bucket, _timer_stats (radiant.inc2d with get_reason), the second is_active, table.insert into _next_timers,
-- _queue_next_timers and ALWAYS_CLEAR_TIMERS (mods.stonehearth.always_clear_timers, read again at load). Timers off
-- the fast path take stock's lookups (and the shared closure, which looks fire up inside the xpcall as stock's does).
-- Errors: every engine call of the fast path is the call stock makes at that point with the same arguments, after the
-- same _sv writes (the extra lookups of the self-check / verify are luabind reads without side effects), so an error
-- leaves the same state behind; luabind raises its errors without a position, so the message is the same too.
-- Self-check: at the first fast-path timer the fix compares its three lookups with the probe's (rawequal). If one
-- differs it stands down and calls the stock set_now from then on. verify = true compares them on every fast-path
-- timer (one that differs takes stock's lookups; counted). Assumptions, true for stock, ACE and our mods (grep
-- 2026-12-03): no code sets a field on a NonPersistentTimer instance (luabind would give that instance a table of its
-- own), and no timer callback replaces a NonPersistentTimer method during a set_now (it would take effect at that
-- tracker's next set_now).
-- Visible differences: an error raised by set_now's own Lua lines (an assert, a failed compare or table.insert) carries
-- this file's position instead of time_tracker_controller.lua's, and the frames of an error traceback name this file;
-- radiant.xpcall's frame is not in a fire's traceback.
-- Installed at the first game loop, after every radiant:required_loaded handler, so stonehearth_expanded_bugfix's
-- clock_repair (it replaces increment_now and checks set_now's span there) sees stock's set_now in either load order;
-- its increment_now calls self:set_now, so it runs this one. Counts in stonehearth_expanded_aifix._tracker_loop.counts(),
-- a line once per real-time minute.
local TL_TRACKER_FILE = 'radiant/controllers/time_tracker_controller.lua'
local TL_COMMONS_FILE = 'radiant/modules/commons.lua'

local function fix_tracker_loop()
   -- kept with the other mod in ACE games (stands down): taking set_now from its fix would also drop two fixes of other bugs
   local other_early = PAIRS.early('tracker_loop')
   if other_early then
      return other_early
   end
   if config('tracker_loop', true) == false then          -- on by default again since 2026-12-03 19:40 (verify run, see above)
      return 'off (mods.stonehearth_expanded_aifix.tracker_loop = false)'
   end
   local okt, TT = pcall(radiant.mods.require, 'radiant.controllers.time_tracker_controller')
   if not okt or type(TT) ~= 'table' then
      return 'TimeTracker not found'
   end
   if not same_span(TT.set_now, TL_TRACKER_FILE, 54, 108) then
      return 'TimeTracker.set_now is not the stock one (time_tracker_controller.lua:54-108)'
   end
   local okn, NPT = pcall(function() return _radiant.sim.NonPersistentTimer end)
   if not okn or NPT == nil then
      return '_radiant.sim.NonPersistentTimer not found'
   end
   local okp, probe = pcall(NPT, function() end, 0, 0, false)
   if not okp or type(probe) ~= 'userdata' then
      return 'could not make a probe NonPersistentTimer (' .. tostring(probe) .. ')'
   end
   local okm, p_ia, p_get, p_fire = pcall(function() return probe.is_active, probe.get_expire_time, probe.fire end)
   if not okm or type(p_ia) ~= 'function' or type(p_get) ~= 'function' or type(p_fire) ~= 'function' then
      return 'the probe NonPersistentTimer has no is_active / get_expire_time / fire functions'
   end
   local okg, always_clear = pcall(game_config, 'mods.stonehearth.always_clear_timers')   -- stock: default false; unset = nil here (same test)
   if not okg then
      return 'mods.stonehearth.always_clear_timers could not be read'
   end
   local okc, class_ia = pcall(function() return NPT.is_active end)
   log('tracker_loop: NonPersistentTimer.is_active on the class ' .. (not okc and ('raises: ' .. tostring(class_ia))
         or rawequal(class_ia, p_ia) and 'is the instances\' function' or ('is a ' .. type(class_ia) .. ', not the instances\' function'))
         .. '; the methods are read from a probe timer')
   -- radiant.xpcall is inlined only while it is the stock one (false: never)
   local stock_rx = same_span(radiant.xpcall, TL_COMMONS_FILE, 64, 69) and radiant.xpcall or false
   local verify = config('verify', false) == true
   local floor = math.floor

   local stock                                   -- TT.set_now as it was at install
   local state = 'pending'                       -- 'pending': self-check at the first userdata timer; 'on'; 'off': stock
   local n_set, n_stock, n_fast, n_slow, n_fast_fired, n_mismatch = 0, 0, 0, 0, 0, 0
   local S = { installed = false, why = nil }
   stonehearth_expanded_aifix._tracker_loop = S
   function S.counts()
      return { state = state, set_now = n_set, stock_calls = n_stock, fast = n_fast, slow = n_slow,
               fast_fired = n_fast_fired, mismatches = n_mismatch }
   end
   local report = every_minute('tracker_loop', function()
      return string.format('%s; %d set_now calls, %d timers checked by the fast path (%d fired), %d by stock\'s lookups%s%s',
            state == 'on' and 'running' or state, n_set, n_fast, n_fast_fired, n_slow,
            n_stock > 0 and (', ' .. n_stock .. ' stock calls') or '',
            verify and (', ' .. n_mismatch .. ' VERIFY mismatches') or '')
   end)

   -- the shared closures; their arguments are set right before each xpcall and read first thing
   local c_fn, c_timer, c_now
   local function fire_method()                  -- a userdata timer: the fire read for this set_now
      local fn, timer, now = c_fn, c_timer, c_now
      fn(timer, now)
   end
   local function fire_lookup()                  -- any other timer: stock's timer:fire(now), looked up inside the xpcall
      local timer, now = c_timer, c_now
      timer:fire(now)
   end

   local function self_check(timer, ia, get, fire)
      local ok, same = pcall(function()
         return rawequal(timer.is_active, ia) and rawequal(timer.get_expire_time, get) and rawequal(timer.fire, fire)
      end)
      if ok and same then
         state = 'on'
         log('tracker_loop: patched code is running (self-check passed: a real NonPersistentTimer\'s is_active / get_expire_time / fire are the probe\'s'
               .. (verify and '; verify on' or '') .. ')')
         return true
      end
      state = 'off'
      S.why = ok and 'a real NonPersistentTimer\'s is_active / get_expire_time / fire are not the probe\'s'
            or ('self-check error: ' .. tostring(same))
      log('tracker_loop: stood down (' .. S.why .. '); the stock set_now from now on')
      return false
   end
   local function same_methods(timer, ia, get, fire)   -- verify = true, every userdata timer
      if rawequal(timer.is_active, ia) and rawequal(timer.get_expire_time, get) and rawequal(timer.fire, fire) then
         return true
      end
      n_mismatch = n_mismatch + 1
      if n_mismatch <= 5 then
         log(string.format('tracker_loop: VERIFY mismatch: a NonPersistentTimer whose methods are not the probe\'s (%s); stock\'s lookups for it',
               tostring(timer)))
      end
      return false
   end

   -- stock time_tracker_controller.lua:54-108; the changes are marked "tracker_loop"
   local function set_now(self, now)
      if state == 'off' then                     -- tracker_loop: stood down at the self-check
         n_stock = n_stock + 1
         return stock(self, now)
      end
      n_set = n_set + 1
      assert(not self._timers)
      assert(not self._sv._next_timers)

      self._sv._now = now
      local current_bucket = floor(now / self._sv._bucket_size)

      self._sv._next_timers = {}
      local i = self._sv._last_bucket_processed

      -- weighted average of how many buckets we processed in a given interval
      self._sv._buckets_per_interval = (self._sv._buckets_per_interval * 0.9) + (current_bucket - i + 1) * 0.1

      -- tracker_loop: this call's NonPersistentTimer methods (luabind lookups on the probe; no side effects)
      local ia, get, fire = probe.is_active, probe.get_expire_time, probe.fire
      if type(ia) ~= 'function' or type(get) ~= 'function' or type(fire) ~= 'function' then
         ia = nil
      end

      while i <= current_bucket do
         local bucket = self._sv._buckets[i]
         self._sv._buckets[i] = nil
         self._sv._last_bucket_processed = i

         i = i + 1
         if bucket then
            for _, timer in ipairs(bucket) do
               -- tracker_loop: stock's first lookup, read once per timer; the fast path only for a timer whose own
               -- is_active is the probe's function (a NonPersistentTimer: no other class has it)
               local is_active = timer.is_active
               local fast = false
               if ia ~= nil and is_active == ia then
                  if state == 'on' then
                     fast = true
                  elseif state == 'pending' then
                     fast = self_check(timer, ia, get, fire)
                  end
                  if fast and verify then
                     fast = same_methods(timer, ia, get, fire)
                  end
               end
               if fast then
                  -- tracker_loop: stock's lines with the methods read above (timer.is_active is ia, a function)
                  n_fast = n_fast + 1
                  if ia(timer) then
                     local should_fire = get(timer) <= now

                     if self._timer_stats then
                        radiant.inc2d(self._timer_stats, timer:get_reason(), should_fire and 'fire_count' or 'misfire_count')
                     end

                     if should_fire then
                        n_fast_fired = n_fast_fired + 1
                        if radiant.xpcall == stock_rx then
                           local handler = radiant.default_xpcall_handler
                           c_fn, c_timer, c_now = fire, timer, now
                           xpcall(fire_method, handler)
                           c_timer = nil
                        else
                           radiant.xpcall(function() timer:fire(now) end)
                        end
                     end

                     if ia(timer) then
                        table.insert(self._sv._next_timers, timer)
                     end
                  end
               else
                  -- stock's lines; tracker_loop: its first lookup read above, the shared closure while radiant.xpcall
                  -- is the stock one
                  n_slow = n_slow + 1
                  if is_active and timer:is_active() then
                     local should_fire = timer:get_expire_time() <= now

                     if self._timer_stats then
                        radiant.inc2d(self._timer_stats, timer:get_reason(), should_fire and 'fire_count' or 'misfire_count')
                     end

                     if should_fire then
                        if radiant.xpcall == stock_rx then
                           local handler = radiant.default_xpcall_handler
                           c_timer, c_now = timer, now
                           xpcall(fire_lookup, handler)
                           c_timer = nil
                        else
                           radiant.xpcall(function() timer:fire(now) end)
                        end
                     end

                     if timer:is_active() then
                        table.insert(self._sv._next_timers, timer)
                     end
                  end
               end
            end
         end
      end
      self:_queue_next_timers()

      if always_clear then
         self:_remove_inactive_timers()
      end
      report()
   end

   -- installed at the first game loop: every radiant:required_loaded handler (clock_repair's span check) has run by then
   radiant.on_game_loop_once('stonehearth_expanded_aifix tracker_loop', function()
      if not same_span(TT.set_now, TL_TRACKER_FILE, 54, 108) then
         S.why = 'TimeTracker.set_now was replaced after load'
         log('tracker_loop: NOT installed (' .. S.why .. ')')
         return
      end
      stock = TT.set_now
      TT.set_now = set_now
      S.installed = true
      stonehearth_expanded_aifix._tracker_loop_set_now = set_now                     -- (offline test)
      log('tracker_loop: installed at the first game loop')
   end)
end

-- FIX space_ray_skip (exact; OFF by default since the 405 verify run 2026-12-04: 19 of 200,000 samples had a blocked start, so
-- it saves nothing; on: mods.stonehearth_expanded_aifix.space_ray_skip = true) ---------------------------------------------------
-- Another mod's list names the idea ("fewer space rays when the first cannot start"); this is written from the stock
-- file only (none of its code read). Stock OpenSpaceObserver (ai/observers/open_space_observer.lua)
-- samples every hearthling every 5-10 game minutes: our #1 timer callback on the 405 town (12.2 fires and 0.89 ms per game
-- tick, 9 engine rays per sample; docs\timer_split_item26.md). _raycast_base (129-198) shoots the four axis rays from the
-- head point (133-136) and only then tests the first one (138-141): when it is nil, it returns nil and the other three
-- results are never read.
-- The replacement is stock's function with one change: it shoots the x+ ray alone, returns nil at once when that one is
-- nil, and otherwise shoots the z+, x- and z- rays in stock's order. Lines 143-197 are stock's text.
-- Why it is exact: (1) when the x+ ray is nil, stock returns nil before it reads the other three results; (2) the three
-- skipped calls change nothing anyone can read later: `location + self._z_ray_pos` makes a new point, and
-- _physics:shoot_ray (stonehearthd 0xE11550) walks the line with the nav grid's blocked test (0x653DB0) and returns a new
-- point or nil - no write to the world, the entity, the observer or Lua state. All four rays start at the same point, and
-- the line walker (0xB2FA80) tests the start point first; with "keep the blocked point" false a blocked start ends the
-- walk with nothing recorded, so a nil x+ ray means a blocked start (stock's comment at 139), and the skipped rays would
-- each have read only that same point of the grid again; (3) they cannot raise where the first did not (the same argument
-- types, the same grid index). The score, the thought and the visualizer shape are therefore those of stock. A sample
-- whose start is not blocked runs stock's nine rays.
-- Counts (stonehearth_expanded_aifix._space_ray_skip; a log line every 50,000 samples): samples, samples with a blocked start
-- (3 rays saved each). verify = true runs stock's function too on every sample, compares the results (nil, or the eight
-- vertices' x / y / z) and returns stock's.
local OS_FILE = 'stonehearth/ai/observers/open_space_observer.lua'

local function fix_space_ray_skip()
   if config('space_ray_skip', false) ~= true then
      return 'off (default; on: mods.stonehearth_expanded_aifix.space_ray_skip = true)'
   end
   local okr, cls = pcall(radiant.mods.require, 'stonehearth.ai.observers.open_space_observer')
   if not okr or type(cls) ~= 'table' then
      return 'OpenSpaceObserver not found'
   end
   local stock = cls._raycast_base
   local twin_why = PAIRS.pair('space_ray_skip', stock)
   if twin_why then
      return twin_why
   end
   if not same_span(stock, OS_FILE, 129, 198) then
      return 'OpenSpaceObserver._raycast_base is not the stock one (' .. OS_FILE .. ':129-198)'
   end
   local Point3 = _radiant.csg.Point3
   local verify = config('verify', false) == true
   local S = { samples = 0, skipped = 0, verified = 0, mismatches = 0 }
   stonehearth_expanded_aifix._space_ray_skip = S
   local REPORT_EVERY = 50000

   -- stock open_space_observer.lua:129-198, the four axis rays split ([changed] lines)
   local function raycast_base(self, location)
      local physics = _physics

      -- shoot some axis aligned rays to see if we hit any walls
      local vertex_0   = physics:shoot_ray(location, location + self._x_ray_pos, false, 0)
      if not vertex_0 then                                                                    -- [changed] tested first
         -- origin location was blocked, all rays will be nil
         S.skipped = S.skipped + 1                                                            -- [changed]
         return nil
      end
      local vertex_90  = physics:shoot_ray(location, location + self._z_ray_pos, false, 0)   -- [changed] after the test
      local vertex_180 = physics:shoot_ray(location, location + self._x_ray_neg, false, 0)   -- [changed] after the test
      local vertex_270 = physics:shoot_ray(location, location + self._z_ray_neg, false, 0)   -- [changed] after the test

      local location_x, location_y, location_z = location:get_xyz()
      local x1 = vertex_180.x
      local x2 = vertex_0.x
      local z1 = vertex_270.z
      local z2 = vertex_90.z

      -- calculate the bounding box for the raycast
      local min_x, max_x = self:_get_raycast_bounds(location_x, x1, x2)
      local min_z, max_z = self:_get_raycast_bounds(location_z, z1, z2)

      -- clip the axis aligned rays against the bounding box
      if x1 < min_x then
         vertex_180.x = min_x
      end

      if x2 > max_x then
         vertex_0.x = max_x
      end

      if z1 < min_z then
         vertex_270.z = min_z
      end

      if z2 > max_z then
         vertex_90.z = max_z
      end

      -- shoot diagonal rays to the corners of the box
      local target = Point3()

      -- reuse target instead of spamming new points
      target:set(max_x, location_y, max_z)
      local vertex_45 = physics:shoot_ray(location, target, false, 0)

      target:set(min_x, location_y, max_z)
      local vertex_135 = physics:shoot_ray(location, target, false, 0)

      target:set(min_x, location_y, min_z)
      local vertex_225 = physics:shoot_ray(location, target, false, 0)

      target:set(max_x, location_y, min_z)
      local vertex_315 = physics:shoot_ray(location, target, false, 0)

      -- insert vertices in counterclockwise order
      local vertices = {}
      vertices[1] = vertex_0
      vertices[2] = vertex_45
      vertices[3] = vertex_90
      vertices[4] = vertex_135
      vertices[5] = vertex_180
      vertices[6] = vertex_225
      vertices[7] = vertex_270
      vertices[8] = vertex_315

      return vertices
   end

   local function same_vertices(a, b)
      if a == nil or b == nil then
         return a == nil and b == nil
      end
      for i = 1, 8 do
         local p, q = a[i], b[i]
         if (p == nil) ~= (q == nil) then
            return false
         end
         if p ~= nil and (p.x ~= q.x or p.y ~= q.y or p.z ~= q.z) then
            return false
         end
      end
      return true
   end

   local announce = true
   cls._raycast_base = function(self, location)
      local n = S.samples + 1
      S.samples = n
      if announce then
         announce = false
         log('space_ray_skip: patched code is running')
      end
      if n % REPORT_EVERY == 0 then
         log(string.format('space_ray_skip: %d samples, %d with a blocked start (%.2f %%, 3 rays saved each)%s', n, S.skipped,
               100 * S.skipped / n, verify and string.format('; verify: %d compared, %d mismatches', S.verified, S.mismatches) or ''))
      end
      if not verify then
         return raycast_base(self, location)
      end
      local want = stock(self, location)
      local got = raycast_base(self, location)
      S.verified = S.verified + 1
      if not same_vertices(want, got) then
         S.mismatches = S.mismatches + 1
         if S.mismatches <= 5 then
            log(string.format('space_ray_skip: VERIFY mismatch %d at %s: stock %s, patched %s', S.mismatches, tostring(location),
                  want == nil and 'nil' or 'vertices', got == nil and 'nil' or 'vertices'))
         end
      end
      return want
   end
   S.raycast_base = cls._raycast_base                                                   -- (offline test)
end

-- FIX recipe_listen_one (exact but for the order among the hearthlings; on by default; off:
-- mods.stonehearth_expanded_aifix.recipe_listen_one = false) ---------------------------------------------------------------------
-- Another mod's list names the idea ("one recipe listener for all hearthlings", 923k calls per load); written from the
-- stock files only (none of its code read). Stock AppealComponent:activate (appeal_component.lua:107-164)
-- ends with an engine listener per hearthling on radiant 'radiant:crafting:recipe_revealed' (159-163) that is never
-- destroyed. Every JobInfoController's post_activate (job_info_controller.lua:135-141; ACE keeps it) triggers that event
-- once per available recipe at every load, so a load costs (recipes x hearthlings) protected engine -> Lua calls, nearly all
-- of which find no preference for the recipe's product (the body: 160-162).
-- The change: while the stock activate runs, radiant.events.listen is swapped for a function that takes exactly that call
-- (sender radiant, that event, one function whose source is appeal_component.lua:159-163, nothing else) and puts the stock
-- closure itself into a Lua list; every other call goes on to the real listen unchanged, and the real one is back as soon
-- as activate returns (or raises: its error is raised again). The first subscription makes ONE engine listener for the
-- event, which calls the listed closures. A dispatch works like the engine's: the list as it is at dispatch (later
-- subscriptions are not called), each closure with the event's arguments, each call protected (an error is reported with
-- radiant.default_xpcall_handler and the next closure runs), UNLISTEN removes; the handle the swapped listen returns
-- (stock drops it) removes its closure on destroy. Nothing is ever removed otherwise, as in stock (the closures of
-- destroyed hearthlings stay subscribed, as stock's listeners do).
-- Why it is exact: the closures are stock's own (the same upvalue `self`, the same body), each is called once per trigger
-- with the same arguments, at the same moments (synchronously inside the trigger), with the same protection, and exactly
-- while stock's listener would be subscribed. One body reads and writes only its own hearthling (_sv.item_preferences /
-- item_discovered_flags, its datastore mark, its subject_matter override + async event). The one change is the ORDER among
-- the hearthlings within one trigger (and of their group against other listeners of the event; stock, ACE and our mods
-- have none): stock used the engine's listener-hash order (by a global listener counter), which is unspecified and
-- already shifts whenever any code anywhere creates a listener (ipf_lease_index / task_listen_index make the same change).
-- Order shows only when two or more hearthlings reveal in the same trigger: each reveal draws its new conversation
-- subject's emote from the shared RNG (subject_matter_component.lua:216), so which of them gets which emote follows the
-- order. That happens at a load for preferences of hearthlings that arrived since the last load, and when a recipe is
-- unlocked in play.
-- verify = true also gives every subscription a counting engine listener (stock's lifetime) and compares, at each game
-- loop, the engine's calls with the closures run (a difference would mean the engine drops listeners stock does not hold).
-- Counts in stonehearth_expanded_aifix._recipe_listen_one, a log line at the first game loop after the load's burst
-- and every 200,000 closure calls.
local RL_EVENT = 'radiant:crafting:recipe_revealed'

local function fix_recipe_listen_one()
   -- kept with the other mod (stands down): its copy of AppealComponent:activate replaces ours without a check
   local other_early = PAIRS.early('recipe_listen_one')
   if other_early then
      return other_early
   end
   if config('recipe_listen_one', true) == false then
      return 'off (mods.stonehearth_expanded_aifix.recipe_listen_one = false)'
   end
   local okr, cls = pcall(radiant.mods.require, 'stonehearth.components.appeal.appeal_component')
   if not okr or type(cls) ~= 'table' then
      return 'AppealComponent not found'
   end
   local inner = cls.activate
   if not same_span(inner, AP_FILE, 107, 164) and not (appeal_noop_activate ~= nil and rawequal(inner, appeal_noop_activate)) then
      return 'AppealComponent:activate is not the stock one (' .. AP_FILE .. ':107-164) or appeal_noop_mark\'s wrapper of it'
   end
   local events = radiant.events
   if type(events) ~= 'table' or type(events.listen) ~= 'function' then
      return 'radiant.events.listen not found'
   end
   -- the dispatch below copies the engine's event manager: radiant/modules/events.lua uses it unless
   -- mods.radiant.use_cpp_events is false; then the module goes on to define its Lua manager (_listen, __init, ...)
   if rawget(events, '_listen') ~= nil or rawget(events, '__init') ~= nil then
      return 'the Lua event manager is in use (mods.radiant.use_cpp_events = false)'
   end
   local verify = config('verify', false) == true
   local S = { subscribed = 0, dispatches = 0, calls = 0, errors = 0, removed = 0, engine_calls = 0, mismatches = 0 }
   stonehearth_expanded_aifix._recipe_listen_one = S
   local REPORT_EVERY = 200000
   local list, n = {}, 0            -- the stock closures in subscription order (false: removed)
   local engine_listener = nil      -- the one engine listener (made at the first subscription, kept for good)
   local real_listen = nil          -- the real radiant.events.listen while an activate runs
   local next_report = REPORT_EVERY

   -- the current dispatch; saved around a nested one (a closure that triggers the event again)
   local d_args, d_argn, d_i, d_last
   local function run_rest()                 -- the closures d_i + 1 .. d_last; an error stops it, dispatch goes on after it
      while d_i < d_last do
         local i = d_i + 1
         d_i = i
         local fn = list[i]
         if fn then                          -- engine: a listener destroyed meanwhile is skipped
            S.calls = S.calls + 1
            local r = fn(unpack(d_args, 1, d_argn))
            if r ~= nil and r == radiant.events.UNLISTEN and list[i] == fn then
               list[i] = false               -- engine: a listener returning UNLISTEN is removed
               S.removed = S.removed + 1
            end
         end
      end
   end
   local function dispatch(...)
      S.dispatches = S.dispatches + 1
      local sa, sn, si, sl = d_args, d_argn, d_i, d_last
      d_args, d_argn, d_i, d_last = { ... }, select('#', ...), 0, n   -- engine: the listeners as they are at dispatch
      while d_i < d_last do
         if not xpcall(run_rest, radiant.default_xpcall_handler) then   -- reported; the next closure runs
            S.errors = S.errors + 1
         end
      end
      d_args, d_argn, d_i, d_last = sa, sn, si, sl
      if S.calls >= next_report then
         next_report = S.calls + REPORT_EVERY
         log(string.format('recipe_listen_one: %d hearthlings subscribed, %d triggers, %d stock closures run in 1 engine listener (stock: %d engine calls), %d errors',
               S.subscribed, S.dispatches, S.calls, S.calls, S.errors))
      end
   end

   local function subscribe(fn)
      if engine_listener == nil then
         engine_listener = real_listen(radiant, RL_EVENT, dispatch)
         radiant.on_game_loop_once('stonehearth_expanded_aifix recipe_listen_one report', function()
            log(string.format('recipe_listen_one: first game loop: %d hearthlings subscribed, %d triggers, %d stock closures run in 1 engine listener (stock: %d engine calls), %d errors%s',
                  S.subscribed, S.dispatches, S.calls, S.calls, S.errors,
                  verify and string.format('; verify: %d engine calls counted, %d mismatches', S.engine_calls, S.mismatches) or ''))
         end)
         if verify then
            radiant.on_game_loop('stonehearth_expanded_aifix recipe_listen_one verify', function()
               if S.engine_calls ~= S.calls then
                  S.mismatches = S.mismatches + 1
                  if S.mismatches <= 5 then
                     log(string.format('recipe_listen_one: VERIFY mismatch %d: %d engine calls, %d closures run', S.mismatches, S.engine_calls, S.calls))
                  end
                  S.engine_calls = S.calls
               end
            end)
         end
         log('recipe_listen_one: patched code is running (first hearthling subscribed)')
      end
      n = n + 1
      local slot = n
      list[slot] = fn
      S.subscribed = S.subscribed + 1
      if verify then                         -- stock's lifetime: an engine listener that nobody destroys
         real_listen(radiant, RL_EVENT, function() S.engine_calls = S.engine_calls + 1 end)
      end
      return { destroy = function()          -- (stock drops the handle)
         if list[slot] == fn then
            list[slot] = false
            S.removed = S.removed + 1
         end
      end }
   end

   local function intercept(...)
      local object, event, fn, b = ...
      if object == radiant and event == RL_EVENT and type(fn) == 'function' and b == nil and select('#', ...) == 3
            and same_span(fn, AP_FILE, 159, 163) then
         return subscribe(fn)
      end
      return real_listen(...)
   end

   local function pass(ok, ...)
      if not ok then
         error((...), 0)
      end
      return ...
   end
   cls.activate = function(self, ...)
      local before = rawget(events, 'listen')
      local outer = real_listen
      local cur = events.listen
      if cur ~= intercept then
         real_listen = cur
      end
      events.listen = intercept
      return pass((function(ok, ...)
         events.listen = before
         real_listen = outer
         return ok, ...
      end)(pcall(inner, self, ...)))
   end
   S.activate = cls.activate                                                            -- (offline test)
end

-- FIX reconsider_probe (diagnostic, logging only; mods.stonehearth_expanded_aifix.reconsider_probe = true) ----------------------------
-- Shared note filter_cache_cb_plan.md (2026-11-22). Every stonehearth.ai:reconsider_entity reaches every spatial cache
-- filler (one Lua filter call each) and clears the entity in every fast-call FRC, so the reconsider rate times the cache
-- count is the filter_cache_cb load. This counts reconsiders per minute by reason (digits folded to '#') and by kind of
-- entity (item / storage / citizen / other), logs a "wave" line for a game tick with 200 or more reconsiders (top
-- reasons, game time), and logs the game clock with each minute line so AI spikes in slow_updates.tsv can be matched to
-- the time of day. The service's reconsider_entity is wrapped on the instance at the first game loop (after ACE's
-- monkey patch); the original runs first, unchanged; counting errors are caught and never reach the caller.
local RP_WAVE = 200
local RP_WAVE_LINES_PER_MIN = 20

local function fix_reconsider_probe()
   if config('reconsider_probe', false) ~= true then
      return 'off (diagnostic, opt-in: mods.stonehearth_expanded_aifix.reconsider_probe = true)'
   end
   local clock = radiant.get_realtime
   local now = radiant.gamestate.now
   local win_reason, win_kind, win_n = {}, {}, 0
   local tick_at, tick_n, tick_reason = nil, 0, {}
   local waves, wave_lines, minute = 0, 0, 0
   local last = clock()
   local errors = 0
   local function top(t, n)
      local list = {}
      for k, v in pairs(t) do list[#list + 1] = { k, v } end
      table.sort(list, function(a, b) return a[2] > b[2] end)
      local out = {}
      for i = 1, math.min(n, #list) do out[#out + 1] = string.format('%s %d', list[i][1], list[i][2]) end
      return table.concat(out, ', ')
   end
   local function game_clock()
      local ok, t = pcall(function() return stonehearth.calendar:get_time_and_date() end)
      if ok and type(t) == 'table' then
         return string.format('day %s %02d:%02d', tostring(t.day), tonumber(t.hour) or 0, tonumber(t.minute) or 0)
      end
      return 'game clock ?'
   end
   local function kind_of(entity)
      if entity:get_component('stonehearth:item') then return 'item' end
      if entity:get_component('stonehearth:storage') then return 'storage' end
      if entity:get_component('stonehearth:job') then return 'citizen' end
      return 'other'
   end
   local function close_tick()
      if tick_n >= RP_WAVE then
         waves = waves + 1
         if wave_lines < RP_WAVE_LINES_PER_MIN then
            wave_lines = wave_lines + 1
            log(string.format('reconsider_probe: wave of %d reconsiders in one game tick (%s): %s', tick_n, game_clock(), top(tick_reason, 4)))
         end
      end
      tick_n, tick_reason = 0, {}
   end
   local function count(entity, reason)
      local t = now()
      if t ~= tick_at then close_tick(); tick_at = t end
      local r = (tostring(reason or '?'):gsub('%d+', '#')):sub(1, 70)
      tick_n = tick_n + 1
      tick_reason[r] = (tick_reason[r] or 0) + 1
      win_n = win_n + 1
      win_reason[r] = (win_reason[r] or 0) + 1
      local k = kind_of(entity)
      win_kind[k] = (win_kind[k] or 0) + 1
      local c = clock()
      if c - last >= 60 then
         minute = minute + 1
         log(string.format('reconsider_probe minute %d (%s): %d reconsiders (%.0f per s); kinds: %s; %d waves of >= %d in one tick; top reasons: %s',
               minute, game_clock(), win_n, win_n / (c - last), top(win_kind, 4), waves, RP_WAVE, top(win_reason, 8)))
         win_reason, win_kind, win_n, waves, wave_lines, last = {}, {}, 0, 0, 0, c
      end
   end
   radiant.events.listen_once(radiant, 'radiant:game_loaded', function()
      radiant.on_game_loop_once('stonehearth_expanded reconsider_probe install', function()
         local ai = rawget(stonehearth, 'ai')
         local orig = ai and ai.reconsider_entity
         if type(orig) ~= 'function' then
            log('reconsider_probe: stonehearth.ai:reconsider_entity not found; nothing counted')
            return
         end
         rawset(ai, 'reconsider_entity', function(self, entity, reason, reconsider_parent)
            local r1, r2, r3 = orig(self, entity, reason, reconsider_parent)
            if entity and entity:is_valid() then
               local ok, err = pcall(count, entity, reason)
               if not ok then
                  errors = errors + 1
                  if errors <= 5 then log('reconsider_probe: probe error (game unaffected): ' .. tostring(err)) end
               end
            end
            return r1, r2, r3
         end)
         log('reconsider_probe: counting stonehearth.ai:reconsider_entity (' .. game_clock() .. ')')
      end)
   end)
end

-- FIX reconsider_skip_aoc (with another mod only; on unless mods.stonehearth_expanded_aifix.reconsider_skip_aoc = false) ----
-- Our reconsider_skip (base-game performance, exact, on by default; RC 3, the user 2026-12-12) is in the game's own file:
-- the patched stock AiService:_call_reconsider_callbacks (stonehearth/services/server/ai/ai_service.lua:129-133 and :164,
-- every line number kept) asks stonehearth/stonehearth_expanded/reconsider_skip.lua, which explains it, and returns at once
-- from a round with nothing reconsidered. Another mod deals with the same rounds in two installs: its fix proper
-- checks for stock's body of the function and stays out for the patched one; its separate empty-round wrapper goes on
-- top of any function in the slot. One fix per problem, ours (D.0): at the first game loop, after the other mod's install
-- (it installs on radiant:required_loaded or on ACE's event inside it), when that wrapper holds the slot, the patched
-- function captured when this file loaded goes back in (the wrapper is then never called). Only the path of the file
-- the slot's function was defined in is read.
local AI_SERVICE_FILE = 'stonehearth/services/server/ai/ai_service.lua'
do   -- the patched stock function, captured at file load (before any mod's install)
   local ok, AS = pcall(function() return radiant.mods.require('stonehearth.services.server.ai.ai_service') end)
   local okh, RS = pcall(function() return radiant.mods.require('stonehearth.stonehearth_expanded.reconsider_skip') end)
   local fn = ok and type(AS) == 'table' and rawget(AS, '_call_reconsider_callbacks')
   -- the patched file names its function in the helper (ai_service.lua:164); a stock or another mod's file does not
   stonehearth_expanded_aifix._reconsider_patched = okh and type(RS) == 'table' and type(RS.skip) == 'function'
         and type(fn) == 'function' and rawget(RS, 'patched') == fn and same_span(fn, AI_SERVICE_FILE, 130, 163) and fn or false
end

local function fix_reconsider_skip_aoc()
   if rawget(_G, OTHER_MOD) == nil then
      return 'the other mod is not installed (nothing to take back)'
   end
   if not config('reconsider_skip_aoc', true) then
      return 'switched off (mods.stonehearth_expanded_aifix.reconsider_skip_aoc = false)'
   end
   local ours = rawget(stonehearth_expanded_aifix, '_reconsider_patched')
   if type(ours) ~= 'function' then
      return 'the patched AiService:_call_reconsider_callbacks (' .. AI_SERVICE_FILE .. ':130-163 with '
            .. 'stonehearth/stonehearth_expanded/reconsider_skip.lua) was not there when this file loaded'
   end
   if type(radiant.on_game_loop_once) ~= 'function' then
      return 'radiant.on_game_loop_once not found'
   end
   radiant.on_game_loop_once('stonehearth_expanded_aifix reconsider_skip_aoc', function()
      local ok, AS = pcall(radiant.mods.require, 'stonehearth.services.server.ai.ai_service')
      local now = ok and type(AS) == 'table' and rawget(AS, '_call_reconsider_callbacks') or nil
      if now == ours then
         log('reconsider_skip_aoc: the patched AiService:_call_reconsider_callbacks is in its slot (no wrapper of the other mod over it)')
      elseif PAIRS.holds(now, 'lua_optimizations.lua') then
         AS._call_reconsider_callbacks = ours
         stonehearth_expanded_aifix._reconsider_took = true                -- (offline test)
         log('reconsider_skip_aoc: took AiService:_call_reconsider_callbacks back from another mod\'s empty-round wrapper '
               .. '(lua_optimizations.lua): ours runs')
      else
         local info = type(now) == 'function' and debug and debug.getinfo and debug.getinfo(now, 'S')
         log('reconsider_skip_aoc: AiService:_call_reconsider_callbacks is held by '
               .. (info and string.format('%s:%s-%s', (tostring(info.source):gsub('\\', '/'):gsub('^@', ''):gsub('^.*' .. OTHER_MOD .. '/patches/', '')),
                     tostring(info.linedefined), tostring(info.lastlinedefined)) or tostring(now)) .. '; left as it is')
      end
   end)
end

-- -----------------------------------------------------------------------------------------------------------------------
local ORDER = { 'ipf_lease_index', 'ai_position_check', 'task_listen_index', 'task_wait_wake', 'door_frc_guard',
                'think_output_probe', 'path_tostring_cut', 'appeal_sample_radius', 'appeal_seen_items', 'appeal_noop_mark',
                'recipe_listen_one',
                'mob_reuse', 'pet_friend_scan', 'subject_no_stream', 'tracker_loop', 'space_ray_skip', 'reconsider_probe', 'reconsider_skip_aoc' }   -- task_wait_wake after task_listen_index (it uses that copy when it is on); appeal_noop_mark after appeal_seen_items (it accepts that one's functions); both after appeal_sample_radius (they accept its function); recipe_listen_one after appeal_noop_mark (it wraps that one's activate wrapper)
local APPLY = {
   ipf_lease_index = fix_ipf_lease_index,
   ai_position_check = fix_ai_position_check,
   task_listen_index = fix_task_listen_index,
   task_wait_wake = fix_task_wait_wake,
   door_frc_guard = fix_door_frc_guard,
   think_output_probe = fix_think_output_probe,
   path_tostring_cut = fix_path_tostring_cut,
   appeal_sample_radius = fix_appeal_sample_radius,
   appeal_seen_items = fix_appeal_seen_items,
   appeal_noop_mark = fix_appeal_noop_mark,
   recipe_listen_one = fix_recipe_listen_one,
   mob_reuse = fix_mob_reuse,
   pet_friend_scan = fix_pet_friend_scan,
   subject_no_stream = fix_subject_no_stream,
   tracker_loop = fix_tracker_loop,
   space_ray_skip = fix_space_ray_skip,
   reconsider_probe = fix_reconsider_probe,
   reconsider_skip_aoc = fix_reconsider_skip_aoc,
}
stonehearth_expanded_aifix._fixes = APPLY

function stonehearth_expanded_aifix:_apply()
   for _, name in ipairs(ORDER) do
      local ok, err = pcall(APPLY[name])
      if not ok then
         log(name .. ': NOT applied (error: ' .. tostring(err) .. ')')
      elseif err == PAIRS.LATER then
         log(name .. ': another mod is installed: decided at the first game loop, after its install')
      elseif err then
         log(name .. ': NOT applied (' .. tostring(err) .. ')')
      else
         log(name .. ': applied')
      end
   end
   -- the fixes that stood down for "another mod is installed": is the other mod's fix in the slot once everything is
   -- installed (it installs on required_loaded or on ACE's event inside it: before the first game loop)?
   if #PAIRS.order > 0 and type(radiant.on_game_loop_once) == 'function' then
      radiant.on_game_loop_once('stonehearth_expanded_aifix slot check', PAIRS.check)
   end
end

radiant.events.listen(radiant, 'radiant:required_loaded', stonehearth_expanded_aifix, stonehearth_expanded_aifix._apply)

return stonehearth_expanded_aifix

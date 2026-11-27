-- Stonehearth Expanded AI fixes (dev): exact runtime optimizations of the stock Stonehearth AI Lua (works with and without ACE).
-- The game's files are not touched. Each fix replaces a stock function only if it is exactly the stock 1.1.0.949 one
-- (source file + line span) and stands down if AOC is installed (AOC patches the same functions its own way).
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
--   mods.stonehearth_expanded_aifix.task_wait_wake = true     (on by default, GAMEPLAY: timing; AOC list V-1110 + V-533, catalogue E1 + E2)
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
--                     about ACE. Applies with AOC too (a safety guard, not an optimization).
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
--   pet_friend_scan   (exact; on by default; off: mods.stonehearth_expanded_aifix.pet_friend_scan = false) a pet's "check out random
--                     friend" think (pet_lib.get_friends_nearby) walks every citizen; its per-citizen "suspended?" buff
--                     check (half the time) now comes from a memory that every add / remove of the suspended buff and
--                     every buffs component destroy / restore drops (scaling study 2026-11-22, docs\ai_cost.md)
--   subject_no_stream (exact; on by default; off: mods.stonehearth_expanded_aifix.subject_no_stream = false) conversation subjects no
--                     longer mark their datastore changed: nothing on any client reads it, so the engine no longer
--                     encodes and sends the whole subject table to every client on each change (docs\net_stream.md)

if rawget(_G, 'stonehearth_expanded_aifix') ~= nil then
   radiant.log.write_('stonehearth_expanded_aifix', 0, 'stonehearth_expanded_aifix: already loaded (baked copy), this copy does nothing')
   return stonehearth_expanded_aifix
end

stonehearth_expanded_aifix = {}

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
stonehearth_expanded_aifix._config_rule = { config = config, number_config = number_config }   -- (offline test)

-- Version guard (as AOC and stonehearth_expanded_ace do it): replace a function only if it is exactly the stock one.
local function same_span(fn, file, first, last)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string' and info.source:find(file, 1, true) ~= nil
         and info.linedefined == first and info.lastlinedefined == last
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
local IPF_FILE = 'stonehearth/components/pathfinder/ipf_search.lua'

local function fix_ipf_lease_index()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed (it patches IpfSearch itself)'
   end
   if not config('ipf_lease_index', true) then
      return 'switched off (mods.stonehearth_expanded_aifix.ipf_lease_index = false)'
   end
   local IpfSearch = radiant.mods.require('stonehearth.components.pathfinder.ipf_search')
   if type(IpfSearch) ~= 'table' then
      return 'IpfSearch not found'
   end
   if not same_span(IpfSearch._start_pathfinder, IPF_FILE, 109, 157)
         or not same_span(IpfSearch._stop_pathfinder, IPF_FILE, 162, 172)
         or not same_span(IpfSearch._on_leased_solution_ready, IPF_FILE, 233, 246) then
      return 'IpfSearch is not the stock one (ipf_search.lua spans differ)'
   end

   local verify = config('verify', false) and true or false
   local by_entity = {}      -- entity id -> { [search] = true }: armed searches that stored a solution for that id
   local armed_all = {}      -- verify only: search -> true while it has a live arming
   local next_seq = 0
   local stats = { events = 0, hits = 0, calls = 0, v_events = 0, v_missing = 0, v_extra = 0, v_late = 0 }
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
      arm(self)                                                           -- stonehearth_expanded_aifix (was: radiant.events.listen)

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

   stonehearth_expanded_aifix._ipf_lease_listener = radiant.events.listen(radiant, 'stonehearth:lease_released', on_lease_released)
   stonehearth_expanded_aifix._ipf_lease_stats = stats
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if not config('ai_position_check', true) then
      return 'off (mods.stonehearth_expanded_aifix.ai_position_check = false)'
   end
   local AIC = radiant.mods.require('stonehearth.components.ai.ai_component')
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
-- Catalogue E1 + E2 (AOC list V-1110, V-533; written from the stock task_action.lua / task.lua, in our words). A town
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
   if rawget(_G, 'aoc') ~= nil or config('task_wait_wake', true) ~= true then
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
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
-- Written from the stock task_action.lua / task.lua only (no AOC code read for it; see docs\ai_cost.md).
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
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
-- The hook's door_frc=1 (native\features.ini; stonehearth_expanded.cpp hk_frc_set_fn) clears INVALIDATE_ON_MOVE on every filter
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
local FPTRE_FILE = 'stonehearth/ai/actions/find_path_to_reachable_entity.lua'
local FPTRE_CATEGORY = 'stonehearth.find_path_to_reachable_entity'

local function fix_path_tostring_cut()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('path_tostring_cut', true) ~= true then
      return 'off (mods.stonehearth_expanded_aifix.path_tostring_cut = false; default true)'
   end
   local okl, FPTRE = pcall(radiant.mods.load_script, FPTRE_FILE)
   if not okl or type(FPTRE) ~= 'table' or not same_span(FPTRE.start_thinking, FPTRE_FILE, 20, 85) then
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
local appeal_sample = { seen = nil, mark = nil }   -- seen: appeal_seen_items' counters while it is on;
                                                   -- mark: appeal_noop_mark's mark decision while it is on

-- The class, if each of its functions is the stock one (name and line span of appeal_component.lua) or, for a name in
-- accept, exactly the function given there, and it has no other functions; else nil and the reason.
local function appeal_class(accept)
   local okr, cls = pcall(radiant.mods.require, 'stonehearth.components.appeal.appeal_component')
   if not okr or type(cls) ~= 'table' then
      return nil, 'AppealComponent not found'
   end
   for name, span in pairs(AP_SPANS) do
      local fn = rawget(cls, name)
      if not (accept ~= nil and accept[name] ~= nil and accept[name] == fn) and not same_span(fn, AP_FILE, span[1], span[2]) then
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
-- Applies only if the class's functions are exactly the stock 21; stands down otherwise and with AOC. Runs before
-- appeal_noop_mark (ORDER), which accepts these two functions.
local SEEN_RANK = { love = 2, like = 1, dislike = 0 }   -- stock DISPLAY_RANKING_BY_PREFERENCE (appeal_component.lua:24-28)

local function fix_appeal_seen_items()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('appeal_seen_items', true) ~= true then
      return 'off (mods.stonehearth_expanded_aifix.appeal_seen_items = false; default true)'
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
-- appeal_seen_items' two; stands down otherwise and with AOC. Counts samples / skipped marks / pending marks in
-- stonehearth_expanded_aifix._appeal_noop_mark and logs them every 50,000 samples.
local AP_WRITERS = { 'initialize', 'destroy', 'activate', 'generate_item_preferences', 'set_item_preferences',
                     'mark_item_preferences_seen_command', '_reveal_item_preference', '_update_effective_appeal' }
local AP_UNMARKED = { initialize = true, activate = true, generate_item_preferences = true, set_item_preferences = true }

local function fix_appeal_noop_mark()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('appeal_noop_mark', true) ~= true then
      return 'off (mods.stonehearth_expanded_aifix.appeal_noop_mark = false; default true)'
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
-- Counts in stonehearth_expanded_aifix._pet_friend_scan, logged every 20,000 calls.
local PF_PET_LIB_FILE = 'stonehearth/ai/lib/pet_lib.lua'
local PF_ENTITIES_FILE = 'radiant/modules/entities.lua'
local PF_BUFFS_FILE = 'stonehearth/components/buffs/buffs_component.lua'
local PF_ACE_BUFFS_FILE = 'stonehearth_ace/monkey_patches/ace_buffs_component.lua'
local PF_SUSPENDED = 'stonehearth:buffs:hidden:suspended'
local PF_REPORT_EVERY = 20000
local PF_WEAK_V = { __mode = 'v' }
-- the buffs class versions whose writers were read: stock alone, or with ACE 0.9.6.21b mixed in
local PF_WRITERS = {
   { add_buff = { PF_BUFFS_FILE, 40, 76 }, remove_buff = { PF_BUFFS_FILE, 83, 102 },
     destroy = { PF_BUFFS_FILE, 34, 38 }, restore = { PF_BUFFS_FILE, 23, 32 } },
   { add_buff = { PF_ACE_BUFFS_FILE, 226, 412 }, remove_buff = { PF_ACE_BUFFS_FILE, 414, 513 },
     destroy = { PF_ACE_BUFFS_FILE, 72, 75 }, restore = { PF_ACE_BUFFS_FILE, 18, 22 } },
}

local function fix_pet_friend_scan()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('pet_friend_scan', true) == false then
      return 'off (mods.stonehearth_expanded_aifix.pet_friend_scan = false)'
   end
   local okp, pet_lib = pcall(radiant.mods.require, 'stonehearth.ai.lib.pet_lib')
   if not okp or type(pet_lib) ~= 'table' then
      return 'pet_lib not found'
   end
   local stock = pet_lib.get_friends_nearby
   if not same_span(stock, PF_PET_LIB_FILE, 4, 54) then
      return 'pet_lib.get_friends_nearby is not the stock one'
   end
   local E = radiant.entities
   local IS_SUSP, HAS_BUFF = E.is_entity_suspended, E.has_buff
   if not same_span(IS_SUSP, PF_ENTITIES_FILE, 93, 95) or not same_span(HAS_BUFF, PF_ENTITIES_FILE, 824, 831) then
      return 'radiant.entities.is_entity_suspended / has_buff are not the stock ones'
   end
   local verify = config('verify', false) == true

   local S = { calls = 0, checked = 0, remembered = 0, asked = 0, dropped = 0, stock_calls = 0, mismatches = 0 }
   stonehearth_expanded_aifix._pet_friend_scan = S
   local gen = 0                          -- +1 on every call that may change a suspended answer
   local memo_gen = 0
   local memo_val, memo_obj = {}, setmetatable({}, PF_WEAK_V)
   local state = 'pending'                -- 'pending' (class not wrapped yet), 'on', 'off' (stock from now on)
   local BC, BC_HAS, destroy_field
   local W = {}                           -- field -> our wrapper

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
      for _, v in ipairs(PF_WRITERS) do
         if same_span(rawget(cls, 'add_buff'), v.add_buff[1], v.add_buff[2], v.add_buff[3])
               and same_span(rawget(cls, 'remove_buff'), v.remove_buff[1], v.remove_buff[2], v.remove_buff[3])
               and same_span(rawget(cls, dfield), v.destroy[1], v.destroy[2], v.destroy[3])
               and same_span(rawget(cls, 'restore'), v.restore[1], v.restore[2], v.restore[3]) then
            known = true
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
               log(string.format('pet_friend_scan: patched code is running (buffs class wrapped: add_buff, remove_buff, %s, restore%s)',
                     destroy_field, verify and '; verify on' or ''))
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
               n, S.checked, S.remembered, S.asked, S.dropped, S.stock_calls, verify and (', ' .. S.mismatches .. ' VERIFY mismatches') or ''))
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
      local friendly_players = stonehearth.player:get_friendly_players(player_id)
      for player_id, _ in pairs(friendly_players) do
         local pop = stonehearth.population:get_population(player_id)
         local citizens = pop:get_citizens()
         for id, citizen in citizens:each() do
            S.checked = S.checked + 1
            if not citizen:is_valid() then
               is_entity_suspended(citizen)          -- stock asks this first (its answer or its error), then skips it
            elseif not suspended(id, citizen) and id ~= pet_id then
               local citizen_location = citizen:add_component('mob'):get_world_location()
               if citizen_location and not ((pet_location - citizen_location):length_squared() > range_squared) then
                  num_friends = num_friends + 1
                  friends[num_friends] = citizen
               end
            end
         end
      end

      return friends, num_friends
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
-- Applies only if the class's functions are exactly the stock 34 (names and line spans); stands down otherwise and with
-- AOC. Error texts raised by the replacements' own lines name this file.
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

local function fix_subject_no_stream()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('subject_no_stream', true) == false then
      return 'off (mods.stonehearth_expanded_aifix.subject_no_stream = false)'
   end
   local okr, cls = pcall(radiant.mods.require, 'stonehearth.components.subject_matter.subject_matter_component')
   if not okr or type(cls) ~= 'table' then
      return 'SubjectMatterComponent not found'
   end
   for name, span in pairs(SM_SPANS) do
      if not same_span(rawget(cls, name), SM_FILE, span[1], span[2]) then
         return 'SubjectMatterComponent:' .. name .. ' is not the stock one (' .. SM_FILE .. ':' .. span[1] .. '-' .. span[2] .. ')'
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

   -- stock :138-146 without the mark of :145
   function cls:set_sentiment_transform_fn(fn)
      self._sv.sentiment_transform_fn = fn

      for subject, entry in pairs(self._sv.table) do
         entry = self:_update_existing_entry(entry, entry.sentiment)
      end

      wrote()
   end

   -- stock :148-151 without the mark of :150
   function cls:unset_sentiment_transform_fn()
      self._sv.sentiment_transform_fn = nil
      wrote()
   end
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

-- -----------------------------------------------------------------------------------------------------------------------
local ORDER = { 'ipf_lease_index', 'ai_position_check', 'task_listen_index', 'task_wait_wake', 'door_frc_guard',
                'think_output_probe', 'path_tostring_cut', 'appeal_seen_items', 'appeal_noop_mark',
                'pet_friend_scan', 'subject_no_stream', 'reconsider_probe' }   -- task_wait_wake after task_listen_index (it uses that copy when it is on); appeal_noop_mark after appeal_seen_items (it accepts that one's functions)
local APPLY = {
   ipf_lease_index = fix_ipf_lease_index,
   ai_position_check = fix_ai_position_check,
   task_listen_index = fix_task_listen_index,
   task_wait_wake = fix_task_wait_wake,
   door_frc_guard = fix_door_frc_guard,
   think_output_probe = fix_think_output_probe,
   path_tostring_cut = fix_path_tostring_cut,
   appeal_seen_items = fix_appeal_seen_items,
   appeal_noop_mark = fix_appeal_noop_mark,
   pet_friend_scan = fix_pet_friend_scan,
   subject_no_stream = fix_subject_no_stream,
   reconsider_probe = fix_reconsider_probe,
}
stonehearth_expanded_aifix._fixes = APPLY

function stonehearth_expanded_aifix:_apply()
   for _, name in ipairs(ORDER) do
      local ok, err = pcall(APPLY[name])
      if not ok then
         log(name .. ': NOT applied (error: ' .. tostring(err) .. ')')
      elseif err then
         log(name .. ': NOT applied (' .. tostring(err) .. ')')
      else
         log(name .. ': applied')
      end
   end
end

radiant.events.listen(radiant, 'radiant:required_loaded', stonehearth_expanded_aifix, stonehearth_expanded_aifix._apply)

return stonehearth_expanded_aifix

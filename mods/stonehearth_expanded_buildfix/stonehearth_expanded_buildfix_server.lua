-- Stonehearth Expanded builder fixes: GAMEPLAY changes for idle / stuck builders (roadmap section 10, docs\builders_idle.md).
-- trapped_ladder and permit_reap passed the user's two play tests (2026-11-18) and are on by default; the user OKed
-- defaulting tested fixes ("if the tests are good you can default them"). Baked into stonehearth.smod as
-- stonehearth/stonehearth_expanded/buildfix_server.lua (patches\smod_add.txt, loaded by the patched stonehearth_server.lua); this
-- file in mods\stonehearth_expanded_buildfix stays the single source, and a deployed dev copy next to the baked one does nothing.
-- Each fix replaces a stock function only if it is exactly the stock 1.1.0.949 one (source file + line span) and stands
-- down if AOC is installed (AOC 0.97.1 has its own version: V-929).
-- Settings (user_settings.json, optional): mods.stonehearth_expanded_buildfix.<fix> = false switches a fix off; ladder_keep,
-- builder_cap, chunk_batch, path_restart_scaled, unveil_once, unveil_when_clear and unveil_rescue are on by default (user 2026-11-22: every fix on;
-- = false switches one off; builder_cap also takes a number). ladder_keep stays opt-in (parked).
-- Stock code only (user rule 2026-11-19: every ACE-specific fix lives in stonehearth_expanded_ace, so disabling that one mod leaves
-- no ACE change active): each fix replaces only stock functions (chunk_permits.lua, scaffolding.lua, chunk.lua,
-- find_path_to_entity.lua, building_completion_job.lua, new_chunk_node.lua; ACE 0.9.6.21b patches none of them) or calls stock APIs (trapped_ladder). skip_full_chunks
-- (ACE's fabricate action) moved to stonehearth_expanded_ace on 2026-11-19. (ACE's own list names ace_scaffolding /
-- ace_scaffolding_region, but those files are not in 0.9.6.21b: the game logs them ***INVALID*** and runs stock; ace_chunk
-- only adds two getters.)
--
--   trapped_ladder  NEW BEHAVIOUR (user request 2026-11-18): a hearthling that is walled in mid-build (typically in the
--                   gap left for a window: wall on both sides, a drop of 2+ blocks in front and behind) stands there
--                   for ever; the game's own stuck check only handles hearthlings standing INSIDE something. Now an idle
--                   citizen that has not moved and can walk to only a few spots, with no ladder in reach, gets a
--                   temporary ladder in the free column next to it (top rung one below its feet, so it can build it
--                   downwards itself; any worker can build it from the ground). Once it has left (or after a game
--                   day) the ladder request is released and the ladder is taken down. Saved with the game. Counted in
--                   game time (a pause is no standing still); a rescue ladder of its own has the stock "Remove ladder"
--                   command; a session with the fix off (or AOC) releases the rescues saved earlier at load.
--   permit_reap   chunk_permits.lua: a builder who steps off a building chunk keeps its spot for 0.75 s (so it can carry
--                 on). Stock uses ONE timer per chunk, re-created by every release, and frees all stepped-off spots
--                 together when it fires: while builders keep stepping off a busy chunk, spots freed long ago stay
--                 blocked and the builders waiting for them are refused. Now each spot is freed 0.75 s after its own
--                 release; everything else (caps, the same builder taking its spot back, reconsider events) as stock.
--   ladder_keep   (opt-in, parked) scaffolding keeps a ladder that still reaches its section instead of re-placing all.
--   builder_cap   (on by default, user 2026-11-19 "Raise builder cap", play test) chunk.lua: a building piece takes one builder
--                 per 8 blocks left in its current layer band (mostly 1-2 on walls); builder_cap = N makes it one per
--                 N blocks (true = 4).
--   chunk_batch   (on by default, PERFORMANCE, meant to be exact; #11) new_chunk_node.lua + scaffolding.lua: while a plan stage
--                 spawns its chunks, each new scaffolding cube re-updated every scaffolding chunk of its structure (S^2/2
--                 updates, 240 ms for a 92 + 90 stage); now the clip mask is stored at once as stock and each wall-shaped
--                 scaffolding chunk is updated once when the stage is spawned (volume-shaped ones at once, as stock).
--   path_restart_scaled (on by default, GAMEPLAY above 1x, 4x play-test candidate, 2026-11-19) find_path_to_entity.lua: a running
--                 path search restarts when the searcher has moved more than 2 cells; at speed s it now restarts past
--                 2 x s cells, so at 4x searches get the same A* time between restarts as at 1x (hunger at 4x).
--   unveil_when_clear (on by default, GAMEPLAY; AOC list V-904 partly, V-934, catalogue F4) building_completion_job.lua: a
--                 finished building's scaffolding and ladders came down after 30 s when nobody was around, and on that
--                 timer whoever still stood on them; now after 1 s when nobody is around, and only once no citizen
--                 stands on a scaffolding block or ladder in the box (up to 30 s more). A builder on the finished roof
--                 whose way down is a support ladder is not seen.
--   unveil_once   (on by default, GAMEPLAY; catalogue F4) building_completion_job.lua: the unveil ran a second time when the
--                 last citizen reached the root point after the timer had started it (celebration and resource
--                 collection again, a leaked 0.1 s timer); now once.
--   unveil_rescue (on by default, GAMEPLAY, un-stranding only; AOC list V-904 rest, V-146, V-919; catalogue F4, E13)
--                 building.lua _unveil_done: once a finished building's supports are down, a citizen of the player left up
--                 on it with no way down (a roof builder whose way down was a support ladder; a sleeper who lay down on
--                 the scaffolding, a ladder or the unfinished roof and slept through the call down) gets a trapped_ladder
--                 rescue ladder at the nearest edge of where it stands, released once it is down. Needs trapped_ladder.

if rawget(_G, 'stonehearth_expanded_buildfix') ~= nil then
   radiant.log.write_('stonehearth_expanded_buildfix', 0, 'stonehearth_expanded_buildfix: already loaded (baked copy), this copy does nothing')
   return stonehearth_expanded_buildfix
end

stonehearth_expanded_buildfix = {}

-- Baked copy (stonehearth.smod) or deployed dev mod? Decides where trapped_ladder keeps its saved data.
local BAKED = false
if debug and debug.getinfo then
   local info = debug.getinfo(1, 'S')
   BAKED = info ~= nil and type(info.source) == 'string' and info.source:find('stonehearth/stonehearth_expanded/', 1, true) ~= nil
end
stonehearth_expanded_buildfix._baked = BAKED

-- Saves from beta 1 keep the store under its old name (the rename, 2026-11-23): moved to the new name on first use.
local function take_old_store(root)
   if root.stonehearth_expanded_buildfix == nil and root.shperf_buildfix ~= nil then   -- old-name-ok
      root.stonehearth_expanded_buildfix = root.shperf_buildfix                       -- old-name-ok
      root.shperf_buildfix = nil                                                       -- old-name-ok
      local sv = rawget(stonehearth, '__saved_variables')
      if sv then pcall(sv.mark_changed, sv) end
   end
end
stonehearth_expanded_buildfix._take_old_store = take_old_store                     -- (offline test)

-- Saved data store. A deployed mod gets its own saved variables from the engine; the baked copy is no mod, so it keeps
-- a datastore in stonehearth's own saved variables, as stonehearth's services do (stonehearth_server.lua
-- create_service: stonehearth._sv[name] = radiant.create_datastore()). Nil before stonehearth's radiant:init.
local function saved_store()
   if not BAKED and stonehearth_expanded_buildfix.__saved_variables then
      return stonehearth_expanded_buildfix.__saved_variables
   end
   local root = stonehearth and rawget(stonehearth, '_sv')
   if type(root) ~= 'table' then
      return nil
   end
   take_old_store(root)
   local ds = root.stonehearth_expanded_buildfix
   if ds == nil then
      ds = radiant.create_datastore()
      root.stonehearth_expanded_buildfix = ds
   end
   return ds
end
stonehearth_expanded_buildfix._saved_store = saved_store                        -- (offline test)

local function log(msg)
   -- write_ uses its third argument as a string.format format (radiant/modules/log.lua:28-38), so '%' is escaped: a
   -- percentage or an error text in msg must not throw inside the caller
   radiant.log.write_('stonehearth_expanded_buildfix', 0, (('stonehearth_expanded_buildfix: ' .. tostring(msg)):gsub('%%', '%%%%')))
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
   local full_key = 'mods.stonehearth_expanded_buildfix.' .. key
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
   local full_key = 'mods.stonehearth_expanded_buildfix.' .. key
   local ok, raw = pcall(radiant.util.get_global_config, full_key, nil)
   if not ok or raw == nil then
      return default
   end
   if raw == false then
      return 0
   end
   return tonumber(raw) or not_a_value(full_key, raw, default, 'a number')
end
stonehearth_expanded_buildfix._config_rule = { config = config, number_config = number_config }   -- (offline test)

local function same_span(fn, file, first, last)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string' and info.source:find(file, 1, true) ~= nil
         and info.linedefined == first and info.lastlinedefined == last
end

local PERMITS_FILE = 'stonehearth/components/building2/plan/chunk_permits.lua'
local PERMIT_REAP_TIMEOUT = 750       -- as stock chunk_permits.lua:5

local function fix_permit_reap()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed (its V-929 does this)'
   end
   if not config('permit_reap', true) then
      return 'switched off (mods.stonehearth_expanded_buildfix.permit_reap = false)'
   end
   local CP = radiant.mods.require('stonehearth.components.building2.plan.chunk_permits')
   if type(CP) ~= 'table' then
      return 'ChunkPermits not found'
   end
   if not same_span(CP.destroy, PERMITS_FILE, 15, 20) or not same_span(CP.release, PERMITS_FILE, 75, 83)
         or not same_span(CP.revoke, PERMITS_FILE, 85, 90) or not same_span(CP.acquire, PERMITS_FILE, 92, 122)
         or not same_span(CP._reap_permits, PERMITS_FILE, 124, 135) then
      return 'ChunkPermits is not the stock one (chunk_permits.lua spans differ)'
   end
   local plog = radiant.log.create_logger('chunk_permits')
   local ran = false

   -- The 0.75 s hold stays in real time at every game speed: it covers the builder's re-think after a piece (chunk
   -- search + A* path, which run no faster at 4x). Scaling it with stonehearth_expanded_ace's speed_scaled_waits switch was tried
   -- and dropped on 2026-11-19 (probe4x_waits_200, docs\builders_idle.md).

   local function timers_of(self)
      local t = rawget(self, '_stonehearth_expanded_reap')
      if t == nil then
         t = {}
         self._stonehearth_expanded_reap = t
      end
      return t
   end

   local function cancel(self, id)
      local t = rawget(self, '_stonehearth_expanded_reap')
      local timer = t and t[id]
      if timer then
         timer:destroy()
         t[id] = nil
      end
   end

   -- timers of builders whose spot is no longer stepped-off (revoked meanwhile) only carry stock's "reconsider when the
   -- shared timer fires"; a new release or the set emptying replaces / cancels stock's shared timer, so drop them then
   local function cancel_stale(self)
      local t = rawget(self, '_stonehearth_expanded_reap')
      if t then
         for id, timer in pairs(t) do
            if not self._released_permits[id] then
               timer:destroy()
               t[id] = nil
            end
         end
      end
   end

   local stock_destroy = CP.destroy
   function CP:destroy()
      local t = rawget(self, '_stonehearth_expanded_reap')
      if t then
         for id, timer in pairs(t) do
            timer:destroy()
         end
         self._stonehearth_expanded_reap = nil
      end
      stock_destroy(self)                -- the shared stock timer, if one was set before this fix was installed
   end

   function CP:release(worker)
      if not ran then
         ran = true
         log('permit_reap: patched code is running')
      end
      local id = worker:get_id()
      local timers = timers_of(self)
      cancel(self, id)
      cancel_stale(self)
      local timer
      timer = radiant.set_realtime_timer('chunk permit reap', PERMIT_REAP_TIMEOUT, function()
            if timers[id] ~= timer then
               return
            end
            timers[id] = nil
            if self._released_permits[id] then  -- not taken back meanwhile: free this one spot (stock: all at once)
               plog:info('%s reaps %s', self._chunk, id)
               self._released_permits[id] = nil
               self._workers[id] = nil
            end
            self:_maybe_trigger_reconsider()     -- as stock _reap_permits: also after a revoke emptied the set
         end)
      timers[id] = timer
      self._released_permits[id] = true
   end

   function CP:revoke(worker)                 -- stock body; the builder's reap timer keeps running, as stock's does
      local id = worker:get_id()
      self._released_permits[id] = nil
      self._workers[id] = nil
      self:_maybe_trigger_reconsider()
   end

   -- chunk_permits.lua:92-122 verbatim except the marked block
   function CP:acquire(worker, cost)
      local id = worker:get_id()

      if radiant.size(self._workers) >= self._max_workers and not self._workers[id] then
         -- Let's try to evict.
         local best = 9999999
         local best_id = nil
         for other_id, other_cost in pairs(self._workers) do
            if other_cost < best then
               best_id = other_id
               best = other_cost
            end
         end

         if cost < best * 0.5 then
            plog:info('%s beats %s; revoking %s', cost, best, best_id)
            radiant.events.trigger_async(self._chunk, 'stonehearth:build2:permit_revoked', best_id)
         end
      end

      if self._released_permits[id] then
         self._released_permits[id] = nil
         cancel(self, id)                                            -- stonehearth_expanded_buildfix: this builder's own timer
         if radiant.empty(self._released_permits) then
            cancel_stale(self)                                       -- stonehearth_expanded_buildfix: as stock drops its timer here
            if self._reap_timer then                                 -- stock timer armed before the fix
               self._reap_timer:destroy()
               self._reap_timer = nil
            end
         end
      end

      self._workers[id] = cost
   end
end

-- FIX ladder_keep ---------------------------------------------------------------------------------------------------------
-- scaffolding.lua:290-345 Scaffolding:_update_required_ladders runs after every change of the scaffolding's shape (every
-- block placed on it). Stock drops ALL of the scaffolding's ladder requests and requests a ladder at the low corner of
-- each top section that needs one. Scaffolding rises separately for each piece of a wall (a window splits a wall into
-- pieces that finish at different heights: a U-shaped dip in front of the window), so section corners keep moving: the
-- ladder in use loses its request and is torn down, a new one is ordered a block or two away, and a builder up in the dip
-- is stranded until it stands. Now: a section that needs a ladder keeps an existing ladder that still reaches its top
-- (same top height, inside the section's footprint); only a section without one gets a new ladder at its corner (as
-- stock), and only ladders that no longer serve any section are dropped. Unchanged ladders are not dropped and
-- re-requested any more (stock flipped them to teardown and back on every change).
local SCAFFOLDING_FILE = 'stonehearth/components/building2/scaffolding/scaffolding.lua'

local function fix_ladder_keep()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed (its V-913 does this)'
   end
   if not config('ladder_keep', false) then   -- parked: not what the user asked for; opt-in only
      return 'off (opt-in: mods.stonehearth_expanded_buildfix.ladder_keep = true)'
   end
   local SC = radiant.mods.require('stonehearth.components.building2.scaffolding.scaffolding')
   if type(SC) ~= 'table' then
      return 'Scaffolding not found'
   end
   if not same_span(SC._update_required_ladders, SCAFFOLDING_FILE, 290, 344)
         or not same_span(SC._request_ladder_to, SCAFFOLDING_FILE, 272, 288) then
      return 'Scaffolding is not the stock one (scaffolding.lua spans differ)'
   end
   local Cube3 = _radiant.csg.Cube3
   local Point3 = _radiant.csg.Point3
   local ran = false

   -- scaffolding.lua:290-345, verbatim except the block after the section list is built
   function SC:_update_required_ladders()
      if not ran then
         ran = true
         log('ladder_keep: patched code is running')
      end
      local tangent
      if self._sv.normal.x ~= 0 then
         tangent = 'z'
      else
         tangent = 'x'
      end
      local function to_ordered_cubes(region)
         local result = {}
         for cube in region:each_cube() do
            local min = cube.min.x
            if tangent == 'z' then
               min = cube.min.z
            end
            table.insert(result, {
               cube = cube,
               min = min,
            })
         end

         table.sort(result, function(a, b)
               return a.min < b.min
            end)
         return result
      end
      local function needs_ladder(cur_cube, last_cube)
         if last_cube.cube.min.y > cur_cube.cube.min.y + 1 or last_cube.cube.min.y + 1 < cur_cube.cube.min.y then
            return true
         end

         local cur_max = cur_cube.cube.max.x
         if tangent == 'z' then
            cur_max = cur_cube.cube.max.z
         end

         return cur_max ~= last_cube.min
      end
      local origin = radiant.entities.get_world_grid_location(self._entity)
      local top = self._entity:get_component('region_collision_shape'):get_region():get():peel(Point3(0, -1, 0)):translated(origin)
      local top_cubes = to_ordered_cubes(top)
      table.insert(top_cubes, {
         cube = Cube3(Point3(999998, 999998, 999998), Point3(999999, 999999, 999999)),
         min = 9999999,
         })

      -- stonehearth_expanded_buildfix: stock called self:_clear_ladders() here and requested every ladder anew.
      local existing = {}
      local dead = {}
      for key, lh in self._sv._ladders:each() do
         local p = lh:get_climb_to()
         if p then
            table.insert(existing, { key = key, handle = lh, p = p })
         else
            table.insert(dead, { key = key, handle = lh })   -- dropped, as stock's _clear_ladders drops every request
         end
      end
      table.sort(existing, function(a, b)        -- deterministic pick when two ladders reach the same section
            if a.p.x ~= b.p.x then return a.p.x < b.p.x end
            return a.p.z < b.p.z
         end)
      for _, e in ipairs(dead) do
         e.handle:destroy()
         self._sv._ladders:remove(e.key)
      end
      -- A section = consecutive top cubes joined without a ladder boundary (contiguous, height steps <= 1: walkable).
      -- Stock puts its ladder at the low corner of the section's LAST cube, which moves whenever the region's internal
      -- cube split changes; any ladder that reaches the top of any cube of the section serves it equally.
      local keep = {}
      local wanted = {}
      local section = {}
      for i = 1, #top_cubes - 1 do
         local cur_cube = top_cubes[i]
         table.insert(section, cur_cube.cube)
         if needs_ladder(cur_cube, top_cubes[i+1]) then
            local found = nil
            for _, e in ipairs(existing) do
               if not keep[e] then
                  for _, c in ipairs(section) do
                     if e.p.y == c.min.y and e.p.x >= c.min.x and e.p.x < c.max.x
                           and e.p.z >= c.min.z and e.p.z < c.max.z then
                        found = e
                        break
                     end
                  end
                  if found then break end
               end
            end
            if found then
               keep[found] = true
            else
               local p = cur_cube.cube.min
               table.insert(wanted, Point3(p.x, p.y, p.z))
            end
            section = {}
         end
      end
      for _, e in ipairs(existing) do
         if not keep[e] then
            e.handle:destroy()
            self._sv._ladders:remove(e.key)
         end
      end
      for _, point in ipairs(wanted) do
         self:_request_ladder_to(point)
      end
   end
end

-- FIX trapped_ladder ------------------------------------------------------------------------------------------------------
-- Pre-beta review 2026-11-22 (items 4 / 5):
--  - the check runs on radiant's game state clock (radiant.gamestate.set_interval: 10 s at 1x, faster at higher speeds,
--    stopped while paused), so a pause no longer counts as standing still;
--  - a rescue on a fresh ladder (no other request at its base) is a user extension (user_removable), so the stock
--    "Remove ladder" command can take it down, also in a game without this fix; the player removing it is respected
--    (no new ladder for that hearthling until it has moved);
--  - when this session does not run the fix (switched off, AOC installed, a stock API missing), the rescues saved by an
--    earlier session are released once the game is loaded, so their ladders do not stay for good.
local TRAP_CHECK_MS = 10000      -- interval of the check, game state time (= real time at 1x; stops while paused)
local TRAP_MAX_AREA = 12         -- walkable spots reachable from where it stands (step up / down at most one block)
local TRAP_NEEDED = 2            -- checks standing on the same spot before the walk test runs (idle hearthling)
local TRAP_NEEDED_BUSY = 6       -- the same for a hearthling showing another status (a minute without moving)
local IDLE_KEY = 'stonehearth:ai.actions.status_text.idle'
local REMOVE_LADDER_CMD = 'stonehearth:commands:remove_ladder'

-- Releases one rescue's stock ladder request (a stonehearth:build:ladder_builder:destructor). If the rescue is its
-- ladder's user extension (stock ladder_builder.lua:166-189 add_point with user_removable), that is undone first, so the
-- ladder builder ends up as after a plain request's release: the ladder comes down from the bottom without the "removed
-- by a player" overlay (user_requested_removal stays as it was), and a ladder other requests still hold keeps no
-- command and no stale user extension.
local function release_ladder_request(handle)
   if not handle or not handle.destroy then
      return
   end
   local builder = handle.get_builder and handle:get_builder() or nil
   local bsv = builder and builder._sv or nil
   local was_user = bsv ~= nil and bsv.user_extension_handle == handle
   if was_user then
      bsv.user_extension_handle = nil
      if builder.__saved_variables then
         builder.__saved_variables:mark_changed()
      end
   end
   handle:destroy()                        -- the ladder builder takes the ladder down once no request is left
   if was_user then
      local ladder = bsv.ladder
      if ladder and ladder:is_valid() then  -- still held by another request: no Remove command, as for its own ladders
         local commands = ladder:get_component('stonehearth:commands')
         if commands then
            commands:remove_command(REMOVE_LADDER_CMD)
         end
      end
   end
end

-- The fix does not run in this session: release the rescues an earlier session saved, once the game is loaded (their
-- ladder requests are stock controllers in the save; nothing else would ever release them). The store is only read,
-- never created, so a game that has none gets none.
local function release_saved_rescues_at_load(why)
   radiant.events.listen_once(radiant, 'radiant:game_loaded', function()
         local store
         if not BAKED then
            store = rawget(stonehearth_expanded_buildfix, '__saved_variables')
         end
         if store == nil then
            local root = stonehearth and rawget(stonehearth, '_sv')
            if type(root) == 'table' then take_old_store(root) end
            store = type(root) == 'table' and root.stonehearth_expanded_buildfix or nil
         end
         local data = store and store:get_data()
         local rescues = type(data) == 'table' and data.rescues or nil
         if type(rescues) ~= 'table' then
            return
         end
         local n = 0
         for id, r in pairs(rescues) do       -- clearing fields during the traversal is allowed
            local ok, err = pcall(release_ladder_request, r and r.handle)
            if not ok then
               log('trapped_ladder: could not release the saved rescue of ' .. tostring(id) .. ': ' .. tostring(err))
            end
            rescues[id] = nil
            n = n + 1
         end
         if n > 0 then
            store:mark_changed()
            log(string.format('trapped_ladder: released %d rescue ladder request(s) saved by an earlier session (%s)', n, why))
         end
      end)
end
stonehearth_expanded_buildfix._release_ladder_request = release_ladder_request      -- (offline test)

local function fix_trapped_ladder()
   if rawget(_G, 'aoc') ~= nil then
      pcall(release_saved_rescues_at_load, 'AOC is installed')
      return 'AOC is installed (its V-906 rescue ladder)'
   end
   if not config('trapped_ladder', true) then
      pcall(release_saved_rescues_at_load, 'trapped_ladder is switched off')
      return 'switched off (mods.stonehearth_expanded_buildfix.trapped_ladder = false)'
   end
   local build_util = radiant.mods.require('stonehearth.lib.build_util')
   if type(build_util) ~= 'table' or type(build_util.get_ladder_base) ~= 'function' then
      pcall(release_saved_rescues_at_load, 'build_util.get_ladder_base not found')
      return 'build_util.get_ladder_base not found'
   end
   local store = saved_store()
   if store == nil then
      return 'no saved variables (no mod saved variables and no stonehearth._sv)'
   end
   local sv = rawget(stonehearth_expanded_buildfix, '_sv')
   if sv == nil then
      sv = store:get_data()
      stonehearth_expanded_buildfix._sv = sv
   end
   sv.rescues = sv.rescues or {}           -- entity id -> { handle, spot, column_x, column_z, since }
   local Point3 = _radiant.csg.Point3
   local DIRS = { Point3(1, 0, 0), Point3(-1, 0, 0), Point3(0, 0, 1), Point3(0, 0, -1) }
   local LEVELS = { 0, 1, -1 }
   local day = stonehearth.calendar:parse_duration('1d')
   local watch = {}                        -- entity id -> { key = spot key, hits = n }  (runtime only)
   local stats = { checks = 0, flooded = 0, trapped = 0, requested = 0, released = 0, no_spot = 0, user_removable = 0,
                   removed_by_player = 0, witness_kept = 0 }
   stonehearth_expanded_buildfix._trap_stats = stats

   -- a number per grid point (exact for |x|, |z| < 32768 and |y| < 2048, far beyond any world); a string outside
   local function key3(x, y, z)
      if x >= -32768 and x < 32768 and z >= -32768 and z < 32768 and y >= -2048 and y < 2048 then
         return ((x + 32768) * 4096 + (y + 2048)) * 65536 + (z + 32768)
      end
      return x .. ',' .. y .. ',' .. z
   end
   local function key(p)
      return key3(p.x, p.y, p.z)
   end

   local function has_ladder_at(p)
      local ok, ents = pcall(radiant.terrain.get_entities_at_point, p)
      if ok and ents then
         for _, e in pairs(ents) do
            if e:is_valid() and e:get_component('vertical_pathing_region') then
               return true
            end
         end
      end
      return false
   end

   -- Flood fill of the spots the hearthling can walk to (step to a neighbour column at the first standable level of
   -- 0 / +1 / -1); nil = not trapped (more than TRAP_MAX_AREA spots, or a ladder at a probed point). Exactly the result
   -- of the first version (scaling study 2026-11-22: 1.81 ms per tick at 405 citizens, 4x), which asked for a ladder at
   -- every probed point while it walked; now (all checks are queries of the same moment, no yield in between):
   --  - the walk runs on standable checks alone, with one scratch point for the probes. A walk that passes
   --    TRAP_MAX_AREA spots is "not trapped" whatever ladders are near, so it makes no ladder query (an entity query
   --    each, a third of the fix's time). Only a walk that ends small then checks its probed points for a ladder;
   --  - a walk that passed TRAP_MAX_AREA leaves its witness: for each of the first TRAP_MAX_AREA spots found, the spot it
   --    was found from, the direction and the level. At the next check from the same spot the witness is re-checked:
   --    the levels tried before that level are still not standable and that level still is. If so, the walk would find
   --    those same spots again (each is found from an earlier one by the same first standable level), so it would pass
   --    TRAP_MAX_AREA again: "not trapped", with about half the standable checks and no walk. Else a full walk runs.
   local probe = Point3(0, 0, 0)            -- scratch: written in place, only passed to the engine queries
   local function standable_at(entity, x, y, z)
      probe.x, probe.y, probe.z = x, y, z
      return radiant.terrain.is_standable(entity, probe)
   end

   local function walk(entity, start)
      local sx, sy, sz = start.x, start.y, start.z
      local seen = { [key3(sx, sy, sz)] = true }
      local qx, qy, qz = { sx }, { sy }, { sz }
      local wp, wd, wl = {}, {}, {}           -- witness: parent index, direction index, level index of spot 2, 3, ...
      local tried, tx, ty, tz = {}, {}, {}, {}  -- probed points (once each), for the ladder check of a small area
      local n, qi = 1, 1
      while qx[qi] do
         local cx, cy, cz = qx[qi], qy[qi], qz[qi]
         for di = 1, #DIRS do
            local d = DIRS[di]
            local x, z = cx + d.x, cz + d.z
            for li = 1, #LEVELS do
               local y = cy + LEVELS[li]
               local k = key3(x, y, z)
               if not tried[k] then
                  tried[k] = true
                  tx[#tx + 1], ty[#ty + 1], tz[#tz + 1] = x, y, z
               end
               if standable_at(entity, x, y, z) then
                  if not seen[k] then
                     seen[k] = true
                     n = n + 1
                     wp[n], wd[n], wl[n] = qi, di, li
                     if n > TRAP_MAX_AREA then
                        return nil, { p = wp, d = wd, l = wl }
                     end
                     qx[n], qy[n], qz[n] = x, y, z
                  end
                  break
               end
            end
         end
         qi = qi + 1
      end
      -- a small area: trapped unless a ladder stands at a probed point (as the first version asked while walking)
      for i = 1, #tx do
         probe.x, probe.y, probe.z = tx[i], ty[i], tz[i]
         if has_ladder_at(probe) then
            return nil
         end
      end
      return n
   end

   -- true when the witness of the last walk from start still holds (see above): the walk would pass TRAP_MAX_AREA again
   local function witness_holds(entity, start, w)
      local px, py, pz = { start.x }, { start.y }, { start.z }
      for i = 2, TRAP_MAX_AREA + 1 do
         local pi, di, li = w.p[i], w.d[i], w.l[i]
         local d = DIRS[di]
         local x, z, cy = px[pi] + d.x, pz[pi] + d.z, py[pi]
         for l = 1, li - 1 do
            if standable_at(entity, x, cy + LEVELS[l], z) then
               return false
            end
         end
         local y = cy + LEVELS[li]
         if not standable_at(entity, x, y, z) then
            return false
         end
         px[i], py[i], pz[i] = x, y, z
      end
      return true
   end

   -- w: the hearthling's watch record (holds the witness between checks at the same spot)
   local function trapped_area(entity, start, w)
      if w and w.witness then
         if witness_holds(entity, start, w.witness) then
            stats.witness_kept = stats.witness_kept + 1
            return nil
         end
         w.witness = nil
      end
      local n, witness = walk(entity, start)
      if w then
         w.witness = witness
      end
      return n
   end
   stonehearth_expanded_buildfix._trap_area = trapped_area                        -- (offline test)

   -- the shortest ladder in a free column next to the spot, top rung one below the feet
   local function pick_ladder(entity, s)
      local best, best_h, best_d, best_base
      for _, d in ipairs(DIRS) do
         local to = Point3(s.x + d.x, s.y - 1, s.z + d.z)
         if radiant.terrain.in_bounds(to) and not radiant.terrain.is_blocked(to) then
            local base = build_util.get_ladder_base(to, { category = 'common' })
            if base then
               local h = to.y - base.y
               if h >= 1 and radiant.terrain.is_standable(entity, base) and (best_h == nil or h < best_h) then
                  best, best_h, best_d, best_base = to, h, d, base
               end
            end
         end
      end
      return best, best_d, best_base
   end

   -- true when no ladder builder stands at that base yet (stock ladder_manager.lua:39, keyed by the base as in
   -- request_ladder_to; the ladder options do not change the base). Only then is the rescue made user-removable: a
   -- ladder that is already there (a building's, a player's) keeps its own user extension.
   local function fresh_base(base)
      local ok, builder = pcall(function()
            return stonehearth.build._sv.ladder_manager._sv.ladder_builders[base:key_value()]
         end)
      return ok and builder == nil
   end

   local function release(id, why)
      local r = sv.rescues[id]
      if not r then
         return
      end
      release_ladder_request(r.handle)
      sv.rescues[id] = nil
      store:mark_changed()
      stats.released = stats.released + 1
      log(string.format('trapped_ladder: released the ladder of %s (%s)', tostring(id), why))
   end

   local function check_rescue(id, entity, r, now)
      if not entity or not entity:is_valid() then
         release(id, 'gone')
         return
      end
      if r.handle and r.handle.get_builder and r.handle:get_builder() == nil then
         -- the request was destroyed outside this fix: the player used the stock "Remove ladder" command on the
         -- rescue ladder (its user extension). Respect that: no new ladder for this hearthling until it has moved.
         sv.rescues[id] = nil
         store:mark_changed()
         stats.removed_by_player = stats.removed_by_player + 1
         local here = radiant.entities.get_world_grid_location(entity)
         watch[id] = here and { key = key(here), hits = 0, still = 0, hold = true } or nil
         log(string.format('trapped_ladder: the player removed the rescue ladder of %s; none again until it moves', tostring(id)))
         return
      end
      if now - r.since > day then
         release(id, 'timeout')
         return
      end
      local loc = radiant.entities.get_world_grid_location(entity)
      if not loc then
         return
      end
      local on_column = loc.x == r.column_x and loc.z == r.column_z
      if r.kind == 'unveil' then          -- unveil_rescue's: kept while it is up on the building (it may walk about there)
         if not on_column and (loc.y <= r.base_y + 1 or loc.x < r.x0 or loc.x >= r.x1 or loc.z < r.z0 or loc.z >= r.z1) then
            release(id, 'got down from the finished building')
         end
         return
      end
      local dx, dz = math.abs(loc.x - r.spot.x), math.abs(loc.z - r.spot.z)
      if not on_column and (loc.y < r.spot.y - 1 or dx + dz > 2) then
         release(id, 'left the spot')
      end
   end

   local function check_citizen(player_id, entity, now)
      local id = entity:get_id()
      local r = sv.rescues[id]
      if r then
         check_rescue(id, entity, r, now)
         return
      end
      local ai = entity:get_component('stonehearth:ai')
      local loc = radiant.entities.get_world_grid_location(entity)
      if not ai or not loc then
         watch[id] = nil
         return
      end
      stats.checks = stats.checks + 1
      local k = key(loc)
      local w = watch[id]
      if not w or w.key ~= k then          -- moved since the last check (or first sight): wait for the next one
         watch[id] = { key = k, hits = 0, still = 0 }
         return
      end
      if w.hold then                       -- the player removed its rescue ladder here: wait until it moves
         return
      end
      w.still = w.still + 1
      -- idle: 2 trapped checks in a row (~20-30 s); doing something else in place: a minute without moving
      local needed = (ai:get_status_text_key() == IDLE_KEY) and TRAP_NEEDED or TRAP_NEEDED_BUSY
      if w.still < needed then
         return
      end
      stats.flooded = stats.flooded + 1
      if not radiant.terrain.is_standable(entity, loc) or not trapped_area(entity, loc, w) then
         w.hits = 0
         return
      end
      w.hits = w.hits + 1
      stats.trapped = stats.trapped + 1
      local to, d, base = pick_ladder(entity, loc)
      if not to then
         stats.no_spot = stats.no_spot + 1
         w.hits = 0
         return
      end
      local options = { category = 'common' }
      if fresh_base(base) then
         options.user_removable = true      -- the stock "Remove ladder" command works on it (also without this fix)
         stats.user_removable = stats.user_removable + 1
      end
      local handle = stonehearth.build:request_ladder_to(player_id, to, Point3(-d.x, 0, -d.z), options)
      if not handle or not handle.get_builder or not handle:get_builder() then
         if handle and handle.destroy then handle:destroy() end
         stats.no_spot = stats.no_spot + 1
         w.hits = 0
         return
      end
      sv.rescues[id] = { handle = handle, spot = loc, column_x = to.x, column_z = to.z, since = now }
      store:mark_changed()
      watch[id] = nil
      stats.requested = stats.requested + 1
      log(string.format('trapped_ladder: %s walled in at %s; ladder requested at %s', tostring(entity), tostring(loc), tostring(to)))
   end

   local function tick()
      local now = stonehearth.calendar:get_elapsed_time()
      local pops = stonehearth.population:get_non_npc_populations()
      local live = {}
      for player_id, pop in pairs(pops) do
         local citizens = pop:get_citizens()
         if citizens then
            for _, citizen in citizens:each() do
               if citizen and citizen:is_valid() then
                  live[citizen:get_id()] = true
                  local ok, err = pcall(check_citizen, player_id, citizen, now)
                  if not ok then
                     log('trapped_ladder: check failed: ' .. tostring(err))
                  end
               end
            end
         end
      end
      for id in pairs(sv.rescues) do       -- rescues of hearthlings that are no longer citizens
         if not live[id] then
            release(id, 'no longer a citizen')
         end
      end
      for id in pairs(watch) do
         if not live[id] then watch[id] = nil end
      end
   end

   -- for unveil_rescue: its rescues are this fix's (same store, release, Remove command and timeout; its own release rule)
   stonehearth_expanded_buildfix._trap_api = {
      build_util = build_util,
      fresh_base = fresh_base,
      has_ladder_at = has_ladder_at,
      has_rescue = function(id) return sv.rescues[id] ~= nil end,
      add_rescue = function(id, rec)
         sv.rescues[id] = rec
         store:mark_changed()
         watch[id] = nil
      end,
   }

   -- game state time, not real time: a paused game does not count as standing still
   stonehearth_expanded_buildfix._trap_timer = radiant.gamestate.set_interval('stonehearth_expanded_buildfix trapped ladder', TRAP_CHECK_MS, function()
         local ok, err = pcall(tick)
         if not ok then
            log('trapped_ladder: tick failed: ' .. tostring(err))
         end
      end)
end

-- FIX builder_cap (on by default, played) --------------------------------------------------------------------------------------
-- chunk.lua:552-556 Chunk:_update_max_workers sets how many builders a building piece takes at once: one per 8 blocks
-- still to build in its current layer band (build_height rows: 3 / 6 / 7 by city tier), rounded up; a wall's band
-- mostly allows 1-2. On the 200 save 43 % of builders' attempts end refused because the piece is full
-- (docs\builders_idle.md). mods.stonehearth_expanded_buildfix.builder_cap = N gives one builder per N blocks instead (true = 4, double
-- stock; 8 = stock). Same formula and the same callers otherwise (it is recomputed after every block). Standing spots
-- still limit how many fit on pieces with 16+ blocks left in the band (each builder reserves its spot); below that stock
-- reserves no spots and the cap is the only limit.
local CHUNK_FILE = 'stonehearth/components/building2/plan/chunk.lua'
local STOCK_BLOCKS_PER_BUILDER = 8                  -- as stock chunk.lua:555
local BUILDER_CAP_DEFAULT = 4                       -- builder_cap = true

local function fix_builder_cap()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed (it sets its own builder cap)'
   end
   local value = config('builder_cap', true, function(v) return type(v) == 'number' and v >= 2 and v <= 64 end)
   if value == false then
      return 'off (default on; off: mods.stonehearth_expanded_buildfix.builder_cap = false; on: mods.stonehearth_expanded_buildfix.builder_cap = <blocks per builder 2-64, stock 8>; true / 1 = 4)'
   end
   if value == true then
      value = BUILDER_CAP_DEFAULT
   end
   local per = tonumber(value)
   if per == nil or per < 1 or per > 64 then
      return 'bad setting mods.stonehearth_expanded_buildfix.builder_cap = ' .. tostring(value) .. ' (want 1-64 blocks per builder)'
   end
   if per == STOCK_BLOCKS_PER_BUILDER then
      return 'builder_cap = 8 is stock, nothing to change'
   end
   local Chunk = radiant.mods.require('stonehearth.components.building2.plan.chunk')
   if type(Chunk) ~= 'table' then
      return 'Chunk not found'
   end
   if not same_span(Chunk._update_max_workers, CHUNK_FILE, 552, 556) then
      return 'Chunk is not the stock one (chunk.lua:_update_max_workers span differs)'
   end
   local updates, changed = 0, 0

   function Chunk:_update_max_workers()
      local volume = self._sv._remaining_l:intersect_cube(self._sv._allowed_mask):get_area()
      local cap = math.ceil(volume / per)                                     -- stonehearth_expanded_buildfix: stock volume / 8

      updates = updates + 1
      if cap ~= math.ceil(volume / STOCK_BLOCKS_PER_BUILDER) then
         changed = changed + 1
      end
      if updates == 1 then
         log(string.format('builder_cap: patched code is running (one builder per %s blocks)', tostring(per)))
      elseif updates % 5000 == 0 then
         log(string.format('builder_cap: %d cap updates, %d differ from stock', updates, changed))
      end
      self._permits:set_max_workers(cap)
   end
   stonehearth_expanded_buildfix._builder_cap_per = per                                    -- (offline test)
end

-- FIX chunk_batch (on by default, PERFORMANCE, meant to be exact; #11 in docs\building_templates.md) -------------------------------
-- new_chunk_node.lua:83-121 NewChunkNode:start spawns every chunk of a plan stage in one loop and asks the scaffolding set
-- for each chunk's scaffolding: every scaffolding cube becomes a scaffolding chunk (scaffolding_set.lua:101-129), and
-- Scaffolding:add_region (scaffolding.lua:224-249) ends with Scaffolding:_update_clip_mask (176-190), which recomputes the
-- structure's clip mask and re-runs Chunk:_on_structure_updated on EVERY scaffolding chunk of that scaffolding structure.
-- A stage that adds S cubes to one structure so makes about S^2/2 chunk updates in one tick (a 92-chunk + 90-scaffolding
-- stage on the 100 save: 240 ms, the worst build freeze measured).
-- Now, while NewChunkNode:start runs:
--   * the clip mask is computed and stored at once, as stock (so everything that reads it sees stock's mask);
--   * a volume-shaped scaffolding chunk (Chunk:_get_normal() == nil) is updated at once, as stock: its adjacency
--     subtracts the solid building chunks placed so far (chunk.lua:879-888), so its update depends on WHEN it runs;
--   * a wall-shaped one (one block deep, nearly all scaffolding) is only noted. Its update reads only its own state, its
--     structure (destination, clip mask, collision type) and its reservations (chunk.lua:558-612, 716-784), none of which
--     change in the loop except the clip mask. Once the loop is done each noted chunk is updated once, if it is still
--     wall-shaped, still valid and still in its structure.
-- Exact: in stock each wall-shaped chunk's last update also sees its structure's final mask (the mask changes only through
-- that structure's own add_region, and the chunk's last update is that structure's last add_region, or the new chunk's
-- own start / scaffolding-region start after it), so destinations, adjacents and worker caps end the same. The async
-- chunk_done / chunk_dst_updated events fire for the same chunks, without stock's repeats (their handlers read the
-- current state: scaffolding_region.lua:100-131, new_chunk_node.lua:97). Scaffolding chunks are created unrestricted
-- (_update_allowed_mask returns at once) and do not wait for updates. A scaffolding chunk that is still empty when noted
-- reads as wall-shaped; if it turns out volume-shaped it is not updated again at the end, and its own later updates
-- already ran as stock.
-- Off by default: mods.stonehearth_expanded_buildfix.chunk_batch = true.
local NEW_CHUNK_NODE_FILE = 'stonehearth/components/building2/plan/nodes/new_chunk_node.lua'
local SCAFFOLDING_SET_FILE = 'stonehearth/components/building2/scaffolding/scaffolding_set.lua'
local SCAFFOLDING_REGION_FILE = 'stonehearth/components/building2/scaffolding/scaffolding_region.lua'

local function fix_chunk_batch()
   if not config('chunk_batch', true) then
      return 'off (mods.stonehearth_expanded_buildfix.chunk_batch = false; default true)'
   end
   local NCN = radiant.mods.require('stonehearth.components.building2.plan.nodes.new_chunk_node')
   local SC = radiant.mods.require('stonehearth.components.building2.scaffolding.scaffolding')
   local SS = radiant.mods.require('stonehearth.components.building2.scaffolding.scaffolding_set')
   local SR = radiant.mods.require('stonehearth.components.building2.scaffolding.scaffolding_region')
   local Chunk = radiant.mods.require('stonehearth.components.building2.plan.chunk')
   if type(NCN) ~= 'table' or type(SC) ~= 'table' or type(SS) ~= 'table' or type(SR) ~= 'table' or type(Chunk) ~= 'table' then
      return 'NewChunkNode / Scaffolding / ScaffoldingSet / ScaffoldingRegion / Chunk not found'
   end
   -- everything the exactness argument above relies on must be the stock 1.1.0.949 code
   if not same_span(NCN.start, NEW_CHUNK_NODE_FILE, 83, 121) then
      return 'NewChunkNode is not the stock one (new_chunk_node.lua:start span differs)'
   end
   if not same_span(SC._update_clip_mask, SCAFFOLDING_FILE, 176, 190)
         or not same_span(SC._compute_clip_mask, SCAFFOLDING_FILE, 154, 174)
         or not same_span(SC.add_region, SCAFFOLDING_FILE, 224, 249)
         or not same_span(SC._on_building_chunk_complete, SCAFFOLDING_FILE, 133, 139) then
      return 'Scaffolding is not the stock one (scaffolding.lua spans differ)'
   end
   if not same_span(SS._add_cube_to_scaffolding, SCAFFOLDING_SET_FILE, 101, 129)
         or not same_span(SS.add_region, SCAFFOLDING_SET_FILE, 179, 200) then
      return 'ScaffoldingSet is not the stock one (scaffolding_set.lua spans differ)'
   end
   if not same_span(SR.set_data, SCAFFOLDING_REGION_FILE, 71, 90) or not same_span(SR.start, SCAFFOLDING_REGION_FILE, 149, 154)
         or not same_span(SR._update_desired_region, SCAFFOLDING_REGION_FILE, 141, 147) then
      return 'ScaffoldingRegion is not the stock one (scaffolding_region.lua spans differ)'
   end
   if not same_span(Chunk._on_structure_updated, CHUNK_FILE, 558, 612) or not same_span(Chunk.start, CHUNK_FILE, 171, 181)
         or not same_span(Chunk._update_allowed_mask, CHUNK_FILE, 203, 215)
         or not same_span(Chunk.update_desired_region, CHUNK_FILE, 217, 228)
         or not same_span(Chunk.is_solid, CHUNK_FILE, 324, 326)
         or not same_span(Chunk._update_material_counts, CHUNK_FILE, 630, 661)
         or not same_span(Chunk._update_destination, CHUNK_FILE, 663, 672)
         or not same_span(Chunk._build_from_base, CHUNK_FILE, 674, 676)
         or not same_span(Chunk._get_normal, CHUNK_FILE, 683, 695)
         or not same_span(Chunk._get_projected_work_blocks, CHUNK_FILE, 716, 753)
         or not same_span(Chunk._update_adjacent_for_wall, CHUNK_FILE, 756, 784)
         or not same_span(Chunk._update_adjacent_region, CHUNK_FILE, 899, 906) then
      return 'Chunk is not the stock one (chunk.lua spans differ)'
   end
   -- (Chunk:_update_max_workers is left out on purpose: builder_cap may replace it; either version only reads the chunk)

   local stock_start = NCN.start
   local stock_update = SC._update_clip_mask
   local depth = 0
   local noted, order = nil, nil
   local stats = { starts = 0, noted = 0, at_once = 0, flushed = 0, skipped = 0 }
   stonehearth_expanded_buildfix._chunk_batch_stats = stats                           -- (timing tool / offline test)
   local ran = false

   local function flush(list)
      for _, e in ipairs(list) do
         local scaffolding, scaffolding_chunk = e[1], e[2]
         local done = false
         if scaffolding_chunk:is_valid() and scaffolding._sv._scaffolding_chunks[scaffolding_chunk:get_id()] == scaffolding_chunk then
            local building_chunk = scaffolding_chunk:get_component('stonehearth:build2:scaffolding_region'):get_building_chunk()
            if building_chunk:is_valid() then
               local cc = scaffolding_chunk:get_component('stonehearth:build2:chunk')
               if cc:_get_normal() ~= nil then
                  cc:_on_structure_updated()
                  stats.flushed = stats.flushed + 1
                  done = true
               end
            end
         end
         if not done then
            stats.skipped = stats.skipped + 1
         end
      end
   end

   -- scaffolding.lua:176-190; inside NewChunkNode:start the wall-shaped chunks' updates are noted (see above)
   function SC:_update_clip_mask()
      if depth == 0 then
         return stock_update(self)
      end
      local clip_mask = self:_compute_clip_mask()
      self._structure_c:update_clip_mask(clip_mask)
      for _, scaffolding_chunk in pairs(self._sv._scaffolding_chunks) do
         local building_chunk = scaffolding_chunk:get_component('stonehearth:build2:scaffolding_region'):get_building_chunk()
         if building_chunk:is_valid() then
            local cc = scaffolding_chunk:get_component('stonehearth:build2:chunk')
            if cc:_get_normal() == nil then
               cc:_on_structure_updated()                                  -- volume-shaped: at once, as stock
               stats.at_once = stats.at_once + 1
            else
               stats.noted = stats.noted + 1
               local id = scaffolding_chunk:get_id()
               if not noted[id] then
                  noted[id] = true
                  order[#order + 1] = { self, scaffolding_chunk }
               end
            end
         end
      end
   end

   function NCN:start(...)
      if not ran then
         ran = true
         log('chunk_batch: patched code is running')
      end
      depth = depth + 1
      if depth == 1 then
         noted, order = {}, {}
         stats.starts = stats.starts + 1
      end
      -- protected, so that an error in stock code still ends the batch (else every later call would stay batched);
      -- the traceback is logged here, then the same error is raised again after the noted updates (as drop_all_once)
      local args, nargs = { ... }, select('#', ...)
      local ok, err = xpcall(function() return stock_start(self, unpack(args, 1, nargs)) end, function(e)
            log('chunk_batch: error inside NewChunkNode:start (raised again): ' .. debug.traceback(tostring(e), 2))
            return e
         end)
      depth = depth - 1
      if depth == 0 then
         local list = order
         noted, order = nil, nil
         flush(list)
      end
      if not ok then
         error(err, 0)
      end
   end
end

-- path_restart_scaled (on by default, GAMEPLAY above 1x, 4x play-test candidate; docs\hunger_combat.md 9) ---------------------
-- Stock find_path_to_entity.lua:144-168: while a path search runs, the searcher's position is traced and the search is
-- thrown away and restarted from the new spot whenever it has moved more than 2 cells from where the search began. The
-- A* search runs on the engine's job budget per tick, the same real time at every game speed, while at 4x the searcher
-- (still working while its eat or haul chain thinks) walks 4x as far per real second. hclong4x_200: only 14 % of the
-- searches to a food storage solved (27 % at 1x), eat runs started 25 game seconds after the hearthling was ready (1 at
-- 1x), calories eaten per game time 22 % below need, hearthlings starving with food in stock. Now the restart distance
-- is 2 cells x the game speed above 1x (8 at 4x), so a search gets as much A* time between restarts as at 1x. A solved
-- path whose start the searcher has since left is normal in stock too (the trace ends at the solve and the searcher keeps
-- working until its run starts). At 1x or paused: stock's 2 cells, stock's code path.
local FPE_FILE = 'stonehearth/ai/actions/find_path_to_entity.lua'
local STOCK_RESTART_CELLS = 2

local function fix_path_restart_scaled()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('path_restart_scaled', true) ~= true then
      return 'off (mods.stonehearth_expanded_buildfix.path_restart_scaled = false; default true)'
   end
   local ok, FPE = pcall(radiant.mods.load_script, FPE_FILE)
   if ok and type(FPE) == 'table' and type(FPE._base_action) == 'table' then
      FPE = FPE._base_action
   end
   if not ok or type(FPE) ~= 'table' then
      return 'FindPathToEntity not found'
   end
   if not same_span(FPE._on_position_changed, FPE_FILE, 144, 168) or type(FPE._cleanup) ~= 'function'
         or type(FPE._start_pathfinder) ~= 'function' then
      return 'FindPathToEntity is not the stock one (find_path_to_entity.lua:_on_position_changed span differs)'
   end
   local kept, ran = 0, false
   local function speed()
      local gs = stonehearth and stonehearth.game_speed
      local oks, s = pcall(function() return gs and gs:get_game_speed() end)
      if oks and type(s) == 'number' and s > 1 then
         return s
      end
      return 1
   end
   function FPE:_on_position_changed(ai)
      if not self._destination or not self._destination:is_valid() then
         -- paranoia check
         -- self._position_trace should have been destroyed already which should have removed this from the callback list
         return
      end

      local cur_loc = radiant.entities.get_world_grid_location(self._entity)
      if not cur_loc then
         ai:reject('entity no longer in world')
         return
      end
      local distance = cur_loc:distance_to(self._location)
      if distance > STOCK_RESTART_CELLS then
         local s = speed()                                                     -- [stonehearth_expanded] only past stock's 2 cells
         if s > 1 and distance <= STOCK_RESTART_CELLS * s then
            kept = kept + 1
            if not ran then
               ran = true
               log(string.format('path_restart_scaled: patched code is running (speed %s: restart past %s cells)', tostring(s), tostring(STOCK_RESTART_CELLS * s)))
            elseif kept % 10000 == 0 then
               log(string.format('path_restart_scaled: %d position updates past 2 cells without a restart', kept))
            end
            return
         end
         ai:set_debug_progress(string.format('restarting find_path_to_entity pathfinder (we\'ve gone too far!): started: %s, current: %s',
                                             tostring(self._location),
                                             tostring(cur_loc)))

         self._location = cur_loc

         self._log:debug('calling cleanup from position changed trace (distance %.2f is too far away from start position)', distance)
         self:_cleanup()
         self:_start_pathfinder(ai)
      end
   end
end

-- FIX unveil_once and unveil_when_clear (both on by default, GAMEPLAY: a finished building's unveil) ---------------------------
-- AOC list V-904, V-934, catalogue F4 (our words). Stock building_completion_job.lua: start (31-57) sends the citizens
-- standing in the building's box (its bounds grown by 2) to its root point and starts the 30 s real-time "congregate"
-- timer; _start_unveil (90-127) runs when all of them got there (the congregate task's notify_completed, 74-80), or when
-- the timer fires, and takes every ladder and scaffolding of the building down (0.1 s steps).
--  unveil_once (mods.stonehearth_expanded_buildfix.unveil_once = true): when the timer started the unveil and the last of those
--    citizens arrives afterwards (before the unveil removed their celebration AI), notify_completed runs _start_unveil a
--    second time: the celebration and the resource collection again, and a still running 0.1 s support timer of the
--    first run is overwritten and never stopped. With the switch the unveil runs once; later calls are counted only.
--  unveil_when_clear (mods.stonehearth_expanded_buildfix.unveil_when_clear = true): with nobody in the box no one is asked, so the
--    supports stayed up the full 30 s for nobody; and on the timer they come down whoever still stands on them. With the
--    switch: nobody in the box -> the supports come down after 1 s; and when the unveil is due while a citizen of the
--    player stands on a support inside the box (a scaffolding block or ladder in its cell or the cell below; any such
--    entity counts, also ladders a player or trapped_ladder placed, not only this building's), it waits, checking every
--    second, until nobody does, at most 30 s more (then as stock). Only citizens ON a support are seen: a builder on the
--    finished upper floor or roof whose way down is one of the support ladders is not, and can still be left up there
--    (V-904 partly). Once it starts, stock's unveil runs unchanged (and again on a later call, unless unveil_once is on).
-- The job is saved with the building (building.lua:931) and restored on load (:102-104), timers and all: every handle is
-- destroyed only if it still has a destroy method (as stock's destroy does), and a wait that was running when the game
-- was saved is dropped at restore (stock's restore then finishes the unveil at once).
local COMPLETION_FILE = 'stonehearth/components/building2/building_completion_job.lua'
local UNVEIL_NOBODY_MS = 1000            -- (real-time timers run in whole seconds: catalogue A15)
local UNVEIL_POLL_MS = 1000
local UNVEIL_WAIT_CAP_S = 30
local SUPPORT_URIS = { ['stonehearth:build2:entities:scaffolding'] = true, ['stonehearth:build:prototypes:ladder'] = true }
local UNVEIL = { once_wrapper = nil }    -- unveil_once's _start_unveil (unveil_when_clear accepts it in place of stock's)

local function kill(handle)              -- a timer handle, also one restored from a save (no methods): as stock's destroy
   if handle and handle.destroy then
      handle:destroy()
   end
end

local function load_completion_job()
   local ok, BCJ = pcall(radiant.mods.require, 'stonehearth.components.building2.building_completion_job')
   if not ok or type(BCJ) ~= 'table' then
      return nil, 'BuildingCompletionJob not found'
   end
   return BCJ
end

local function fix_unveil_once()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('unveil_once', true) ~= true then
      return 'off (mods.stonehearth_expanded_buildfix.unveil_once = false; default true)'
   end
   local BCJ, why = load_completion_job()
   if not BCJ then
      return why
   end
   if not same_span(BCJ._start_unveil, COMPLETION_FILE, 90, 127) or not same_span(BCJ._start_run_to_root_activity, COMPLETION_FILE, 66, 88) then
      return 'BuildingCompletionJob is not the stock one (' .. COMPLETION_FILE .. ':66-127)'
   end
   local stock_unveil = BCJ._start_unveil
   local n = { repeats = 0 }
   stonehearth_expanded_buildfix._unveil_once = n                                       -- (offline test)
   BCJ._start_unveil = function(self, should_celebrate)
      if self._stonehearth_expanded_unveil_ran then
         n.repeats = n.repeats + 1
         if n.repeats == 1 or n.repeats % 20 == 0 then
            log(string.format('unveil_once: a finished building was asked to unveil again; left out (%d times)', n.repeats))
         end
         return
      end
      self._stonehearth_expanded_unveil_ran = true
      return stock_unveil(self, should_celebrate)
   end
   UNVEIL.once_wrapper = BCJ._start_unveil
   log('unveil_once: on (a finished building unveils once)')
end

local function fix_unveil_when_clear()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('unveil_when_clear', true) ~= true then
      return 'off (mods.stonehearth_expanded_buildfix.unveil_when_clear = false; default true)'
   end
   local BCJ, why = load_completion_job()
   if not BCJ then
      return why
   end
   local unveil_ok = same_span(BCJ._start_unveil, COMPLETION_FILE, 90, 127)
         or (UNVEIL.once_wrapper ~= nil and BCJ._start_unveil == UNVEIL.once_wrapper)
   if not unveil_ok or not same_span(BCJ.__init, COMPLETION_FILE, 19, 29) or not same_span(BCJ.start, COMPLETION_FILE, 31, 57)
         or not same_span(BCJ.restore, COMPLETION_FILE, 59, 64)
         or not same_span(BCJ._start_run_to_root_activity, COMPLETION_FILE, 66, 88) or not same_span(BCJ.destroy, COMPLETION_FILE, 241, 283) then
      return 'BuildingCompletionJob is not the stock one (' .. COMPLETION_FILE .. ':19-127, 241-283; or unveil_once\'s _start_unveil)'
   end
   local Point3 = _radiant.csg.Point3
   local stock_start, stock_restore, stock_unveil, stock_destroy = BCJ.start, BCJ.restore, BCJ._start_unveil, BCJ.destroy
   local n = { jobs = 0, at_once = 0, waited = 0, cleared = 0, capped = 0 }
   stonehearth_expanded_buildfix._unveil_when_clear = n                                 -- (offline test)
   local last_report
   local function report()
      local okt, now = pcall(radiant.get_realtime)
      if okt and type(now) == 'number' and (last_report == nil or now - last_report >= 60) then
         last_report = now
         log(string.format('unveil_when_clear: %d buildings finished; %d with nobody around (supports down after 1 s, not 30 s); '
               .. '%d waited for someone on a support: %d got off, %d still there after the extra %d s',
               n.jobs, n.at_once, n.waited, n.cleared, n.capped, UNVEIL_WAIT_CAP_S))
      end
   end
   local function on_support(pos)
      for _, p in ipairs({ pos, pos - Point3.unit_y }) do
         for _, e in pairs(radiant.terrain.get_entities_at_point(p) or {}) do
            if SUPPORT_URIS[e:get_uri()] then
               return true
            end
         end
      end
      return false
   end
   -- a citizen of the building's player on a scaffolding block or ladder (its cell or the one below), inside the box
   -- stock's start() uses
   local function someone_up(self)
      local building = self._building_entity
      local bc = building and building:is_valid() and building:get('stonehearth:build2:building')
      local town = bc and stonehearth.town:get_town(radiant.entities.get_player_id(building))
      if not town then
         return false
      end
      local box = bc:get_bounds():inflated(Point3(2, 2, 2))
      for _, citizen in town:get_citizens():each() do
         local pos = radiant.entities.get_world_grid_location(citizen)
         if pos and box:contains(pos) and on_support(pos) then
            return true
         end
      end
      return false
   end
   local function check(self)
      local okc, up = pcall(someone_up, self)
      if not okc then
         log('unveil_when_clear: could not check the supports (unveiled as stock): ' .. tostring(up))
         return false
      end
      return up
   end
   local function go(self, should_celebrate)
      kill(self._stonehearth_expanded_unveil_wait)
      self._stonehearth_expanded_unveil_wait = nil
      self._stonehearth_expanded_unveiled = true
      return stock_unveil(self, should_celebrate)
   end
   BCJ.start = function(self, ...)
      n.jobs = n.jobs + 1
      local r = stock_start(self, ...)
      if next(self._affected_citizens) == nil and self._congregate_timeout then
         -- nobody was sent to the root point, so nothing ends the wait but stock's 30 s timer
         n.at_once = n.at_once + 1
         report()
         local should_celebrate = self._num_plan_nodes > 10 and self._build_time > 6 * 3600   -- as stock start (:48-49)
         kill(self._congregate_timeout)
         self._congregate_timeout = radiant.set_realtime_timer('building congregate timer', UNVEIL_NOBODY_MS, function()
               self:_start_unveil(should_celebrate)
            end)
      end
      return r
   end
   BCJ.restore = function(self, ...)
      self._stonehearth_expanded_unveil_wait = nil         -- a wait running when the game was saved: its timer did not survive the load
      return stock_restore(self, ...)
   end
   BCJ._start_unveil = function(self, should_celebrate)
      if self._stonehearth_expanded_unveiled then
         return stock_unveil(self, should_celebrate)                 -- a later call, as stock (unveil_once: left out)
      end
      if self._stonehearth_expanded_unveil_wait then
         if not check(self) then                                     -- the other trigger came while waiting
            n.cleared = n.cleared + 1
            report()
            return go(self, should_celebrate)
         end
         return
      end
      if not check(self) then
         return go(self, should_celebrate)
      end
      n.waited = n.waited + 1
      report()
      kill(self._congregate_timeout)                                 -- as stock's _start_unveil (:91-94)
      self._congregate_timeout = nil
      local okt, start = pcall(radiant.get_realtime)
      start = (okt and type(start) == 'number') and start or nil
      local polls = 0
      self._stonehearth_expanded_unveil_wait = radiant.set_realtime_interval('stonehearth_expanded unveil wait', UNVEIL_POLL_MS, function()
            polls = polls + 1
            local okn, now = pcall(radiant.get_realtime)
            local waited = (start and okn and type(now) == 'number') and (now - start) or (polls * UNVEIL_POLL_MS / 1000)
            if not check(self) then
               n.cleared = n.cleared + 1
               report()
               go(self, should_celebrate)
            elseif waited >= UNVEIL_WAIT_CAP_S then
               n.capped = n.capped + 1
               report()
               go(self, should_celebrate)
            end
         end)
   end
   BCJ.destroy = function(self, ...)
      kill(self._stonehearth_expanded_unveil_wait)
      self._stonehearth_expanded_unveil_wait = nil
      return stock_destroy(self, ...)
   end
   log('unveil_when_clear: on (supports come down at once when nobody is around, and wait up to '
         .. UNVEIL_WAIT_CAP_S .. ' s for anyone standing on them)')
end

-- FIX unveil_rescue (on by default, GAMEPLAY, un-stranding only; AOC list V-904 rest, V-146, V-919; catalogue F4, E13) -------
-- When a finished building's unveil is done, stock building.lua:950-973 Building:_unveil_done has the last of its supports
-- taken down (the scaffolding set and the "reachability" ladders; the completion job poofed the support ladders and
-- scaffolding before). Whoever of the player is still up on the building then has no way down: a builder on the roof or
-- the upper floor whose way down was a support ladder (the 30 s congregate timer, or one that came up later), or a
-- citizen who lay down to sleep without a bed on the scaffolding, a ladder or the unfinished roof (stonehearth:sleep_exhausted,
-- and ACE's pass-out, sleep where they stand: they sleep through the call to the root point). trapped_ladder does not see
-- them: a roof or a floor is more than its 12 spots.
-- Now, 5 s and again 20 s (game state time) after _unveil_done, every citizen of the player standing in the building's box
-- (its bounds grown by 2, the box stock's start() uses) is checked once: a walk over the spots it can step to (as
-- trapped_ladder's, at most 2048 spots) that never leaves the box and has no ladder in reach = stranded. It then gets a
-- rescue ladder of trapped_ladder's kind (same store, Remove command, a game day at most): in a free column next to the
-- nearest spot of that area whose ladder goes down to the ground (its base outside the building's footprint or at its
-- floor level, not in the same area), top rung one below that spot's feet. Others stranded in the same area get a request
-- on the same ladder. A rescue is released once its citizen is down (at the ladder's base level, or out of the box). A
-- citizen closed in with no such column (an upper floor under the roof with no stairs) is counted and logged, not moved.
-- Saved games: the two checks are timers of this session (a game saved in those 20 s and loaded skips them); the rescues
-- themselves are saved. Needs trapped_ladder. No decision of the building, the sleep or the AI changes.
local BUILDING_FILE = 'stonehearth/components/building2/building.lua'
local RESCUE_CHECKS_MS = { 5000, 20000 }   -- game state time after _unveil_done (falls settle, the nav grid catches up)
local RESCUE_MAX_SPOTS = 2048

local function fix_unveil_rescue()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('unveil_rescue', true) ~= true then
      return 'off (mods.stonehearth_expanded_buildfix.unveil_rescue = false; default true)'
   end
   local api = rawget(stonehearth_expanded_buildfix, '_trap_api')
   if not api then
      return 'needs trapped_ladder (its rescue ladders), which is not applied'
   end
   local okb, Building = pcall(radiant.mods.require, 'stonehearth.components.building2.building')
   if not okb or type(Building) ~= 'table' then
      return 'Building not found'
   end
   if not same_span(Building._unveil_done, BUILDING_FILE, 950, 973) then
      return 'Building._unveil_done is not the stock one (' .. BUILDING_FILE .. ':950-973)'
   end
   local Point3 = _radiant.csg.Point3
   local DIRS = { Point3(1, 0, 0), Point3(-1, 0, 0), Point3(0, 0, 1), Point3(0, 0, -1) }
   local LEVELS = { 0, 1, -1 }
   local build_util = api.build_util
   local n = { buildings = 0, checked = 0, falling = 0, stranded = 0, ladders = 0, shared = 0, closed_in = 0, too_big = 0, failed = 0 }
   stonehearth_expanded_buildfix._unveil_rescue = n                                     -- (offline test)

   local function k3(x, y, z) return x .. ',' .. y .. ',' .. z end
   local probe = Point3(0, 0, 0)            -- scratch point for the standable queries
   local function standable_at(entity, x, y, z)
      probe.x, probe.y, probe.z = x, y, z
      return radiant.terrain.is_standable(entity, probe)
   end

   -- the walk (trapped_ladder's moves: a neighbour column at its first standable level of 0 / +1 / -1). 'free' when a spot
   -- outside the box is reached, a ladder is in reach or the area passes RESCUE_MAX_SPOTS; else 'stranded' and the area
   -- (its spots in walk order, nearest first)
   local function walk(entity, start, b, ladders_near)
      local seen = { [k3(start.x, start.y, start.z)] = true }
      local qx, qy, qz = { start.x }, { start.y }, { start.z }
      local tried, tx, ty, tz = {}, {}, {}, {}
      local count, qi = 1, 1
      while qx[qi] do
         local cx, cy, cz = qx[qi], qy[qi], qz[qi]
         for di = 1, #DIRS do
            local d = DIRS[di]
            local x, z = cx + d.x, cz + d.z
            for li = 1, #LEVELS do
               local y = cy + LEVELS[li]
               local key = k3(x, y, z)
               if ladders_near and not tried[key] then
                  tried[key] = true
                  tx[#tx + 1], ty[#ty + 1], tz[#tz + 1] = x, y, z
               end
               if standable_at(entity, x, y, z) then
                  if not seen[key] then
                     if x < b.x0 or x >= b.x1 or y < b.y0 or y >= b.y1 or z < b.z0 or z >= b.z1 then
                        return 'free'
                     end
                     seen[key] = true
                     count = count + 1
                     if count > RESCUE_MAX_SPOTS then
                        n.too_big = n.too_big + 1
                        return 'free'
                     end
                     qx[count], qy[count], qz[count] = x, y, z
                  end
                  break
               end
            end
         end
         qi = qi + 1
      end
      if ladders_near then
         for i = 1, #tx do
            probe.x, probe.y, probe.z = tx[i], ty[i], tz[i]
            if api.has_ladder_at(probe) then
               return 'free'
            end
         end
      end
      return 'stranded', { x = qx, y = qy, z = qz, seen = seen }
   end

   -- the free column next to the nearest spot of the area whose ladder reaches the ground
   local function pick(entity, area, fb)
      for i = 1, #area.x do
         local sx, sy, sz = area.x[i], area.y[i], area.z[i]
         for _, d in ipairs(DIRS) do
            local to = Point3(sx + d.x, sy - 1, sz + d.z)
            -- the top rung's cell and the one above it free (its head while it steps between the ladder and the spot)
            if radiant.terrain.in_bounds(to) and not radiant.terrain.is_blocked(to)
                  and not radiant.terrain.is_blocked(Point3(to.x, sy, to.z)) then
               local base = build_util.get_ladder_base(to, { category = 'common' })
               if base and to.y - base.y >= 1 and not area.seen[k3(base.x, base.y, base.z)]
                     and radiant.terrain.is_standable(entity, base)
                     and (base.y <= fb.y0 + 1 or base.x < fb.x0 or base.x >= fb.x1 or base.z < fb.z0 or base.z >= fb.z1) then
                  return { to = to, d = d, base = base, spot = Point3(sx, sy, sz) }
               end
            end
         end
      end
      return nil
   end

   local function request(info, citizen, loc, target, now)
      local options = { category = 'common' }
      if api.fresh_base(target.base) then
         options.user_removable = true       -- the stock "Remove ladder" command works on it (also without this fix)
      end
      local d = target.d
      local handle = stonehearth.build:request_ladder_to(info.player_id, target.to, Point3(-d.x, 0, -d.z), options)
      if not handle or not handle.get_builder or not handle:get_builder() then
         if handle and handle.destroy then handle:destroy() end
         n.failed = n.failed + 1
         return false
      end
      local b = info.box
      api.add_rescue(citizen:get_id(), { handle = handle, spot = loc, column_x = target.to.x, column_z = target.to.z, since = now,
                                         kind = 'unveil', base_y = target.base.y, x0 = b.x0, x1 = b.x1, z0 = b.z0, z1 = b.z1 })
      return true
   end

   local function check_building(info, pass)
      local town = stonehearth.town:get_town(info.player_id)
      if not town then
         return
      end
      local b = info.box
      local cube = info.cube
      local ok_l, ladders = pcall(radiant.terrain.get_entities_in_cube, cube:inflated(Point3(1, 1, 1)), function(e)   -- probes reach 1 out
            return e:get_component('vertical_pathing_region') ~= nil
         end)
      local ladders_near = not ok_l or (ladders ~= nil and next(ladders) ~= nil)
      local now = stonehearth.calendar:get_elapsed_time()
      local area_target = {}                 -- spot key -> the rescue picked for the stranded area it belongs to (this pass)
      for _, citizen in town:get_citizens():each() do
         if citizen and citizen:is_valid() and not api.has_rescue(citizen:get_id()) then
            local loc = radiant.entities.get_world_grid_location(citizen)
            if loc and loc.x >= b.x0 and loc.x < b.x1 and loc.y >= b.y0 and loc.y < b.y1 and loc.z >= b.z0 and loc.z < b.z1 then
               n.checked = n.checked + 1
               local shared = area_target[k3(loc.x, loc.y, loc.z)]
               if shared then
                  if request(info, citizen, loc, shared, now) then
                     n.shared = n.shared + 1
                     log(string.format('unveil_rescue: %s is up on the same finished building; on that ladder too', tostring(citizen)))
                  end
               elseif not radiant.terrain.is_standable(citizen, loc) then
                  n.falling = n.falling + 1        -- falling, or inside something (stock's unstick handles it)
               else
                  local verdict, area = walk(citizen, loc, b, ladders_near)
                  if verdict == 'stranded' then
                     n.stranded = n.stranded + 1
                     local target = pick(citizen, area, info.footprint)
                     if not target then
                        if not info.closed_in[citizen:get_id()] then   -- (once per building, not again in pass 2)
                           info.closed_in[citizen:get_id()] = true
                           n.closed_in = n.closed_in + 1
                           log(string.format('unveil_rescue: %s is closed in on finished building %s at %s with no way down and no '
                                 .. 'column for a ladder (left as it is)', tostring(citizen), tostring(info.id), tostring(loc)))
                        end
                     elseif request(info, citizen, loc, target, now) then
                        n.ladders = n.ladders + 1
                        for key in pairs(area.seen) do
                           area_target[key] = target
                        end
                        log(string.format('unveil_rescue: %s left on finished building %s at %s with no way down; ladder requested '
                              .. 'at %s (pass %d)', tostring(citizen), tostring(info.id), tostring(loc), tostring(target.to), pass))
                     end
                  end
               end
            end
         end
      end
   end

   local stock_unveil_done = Building._unveil_done
   Building._unveil_done = function(self, ...)
      local okc, info = pcall(function()
            local entity = self._entity
            local bounds = self:get_bounds()
            local cube = bounds:inflated(Point3(2, 2, 2))      -- as stock BuildingCompletionJob:start (:33-34)
            return { id = entity:get_id(), player_id = radiant.entities.get_player_id(entity), cube = cube, closed_in = {},
                     box = { x0 = cube.min.x, y0 = cube.min.y, z0 = cube.min.z, x1 = cube.max.x, y1 = cube.max.y, z1 = cube.max.z },
                     footprint = { x0 = bounds.min.x, y0 = bounds.min.y, z0 = bounds.min.z, x1 = bounds.max.x, z1 = bounds.max.z } }
         end)
      local r = stock_unveil_done(self, ...)
      if okc and info then
         n.buildings = n.buildings + 1
         for pass, ms in ipairs(RESCUE_CHECKS_MS) do
            local okt, err = pcall(radiant.gamestate.set_timer, 'stonehearth_expanded_buildfix unveil rescue', ms, function()
                  local ok, e = pcall(check_building, info, pass)
                  if not ok then
                     log('unveil_rescue: check failed: ' .. tostring(e))
                  end
               end)
            if not okt then
               log('unveil_rescue: could not set its check timer: ' .. tostring(err))
            end
         end
      elseif not okc then
         log('unveil_rescue: could not read the finished building (not checked): ' .. tostring(info))
      end
      return r
   end
   log('unveil_rescue: on (a citizen left on a finished building with no way down gets a rescue ladder)')
end
local ORDER = { 'permit_reap', 'ladder_keep', 'trapped_ladder', 'builder_cap', 'chunk_batch', 'path_restart_scaled',
                'unveil_once', 'unveil_when_clear', 'unveil_rescue' }   -- unveil_once first: unveil_when_clear wraps its
                                                                       -- _start_unveil; unveil_rescue after trapped_ladder (its ladders)
local APPLY = { permit_reap = fix_permit_reap, ladder_keep = fix_ladder_keep, trapped_ladder = fix_trapped_ladder,
                builder_cap = fix_builder_cap, path_restart_scaled = fix_path_restart_scaled,
                chunk_batch = fix_chunk_batch, unveil_once = fix_unveil_once, unveil_when_clear = fix_unveil_when_clear,
                unveil_rescue = fix_unveil_rescue }
stonehearth_expanded_buildfix._fixes = APPLY

function stonehearth_expanded_buildfix:_apply()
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

radiant.events.listen(radiant, 'radiant:required_loaded', stonehearth_expanded_buildfix, stonehearth_expanded_buildfix._apply)

return stonehearth_expanded_buildfix

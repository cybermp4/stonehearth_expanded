-- Offline test for stonehearth_expanded_buildfix trapped_ladder (docs\builders_idle.md): a tiny block world with stand-ins for the
-- terrain, population, calendar, the two radiant clocks and the stock ladder manager / ladder builder / request handle
-- (ladder_manager.lua:18-51, ladder_builder.lua:166-252, ladder_builder_destructor.lua, re-typed: points, the user
-- extension and its Remove command, release_handle, the builder going away with its last request).
--  1. a hearthling in a window gap (wall left and right, 3-block drop in front and behind) gets ONE ladder request in a
--     free column beside it, top rung one block below its feet, after standing still for 2 checks (idle);
--  2. the request is released once it stands off the ladder column below the spot;
--  3. a hearthling on open ground, or next to an existing ladder, never gets one;
--  4. a non-idle hearthling in the gap gets one only after 6 checks (a minute without moving);
--  5. the rescue is kept in the mod's saved variables (survives save / load) and released on timeout.
-- Pre-beta review 2026-11-22:
--  6. (item 5) the check runs on the game state clock: 2 minutes of pause count nothing; then 6 unpaused checks as in 4;
--  7. (item 4) a rescue on a fresh ladder is user_removable (the stock Remove command is on it); released, the builder
--     goes away; with another request added later at the same base, the release leaves that ladder with no Remove
--     command and no stale user extension, and user_requested_removal untouched; a ladder already standing at the base
--     gets a plain request (its own state unchanged);
--  8. (item 4) the player removes the rescue ladder (stock remove_user_extension): the rescue is dropped, no new ladder
--     while the hearthling stays on that spot, a new one after it has moved and is walled in again;
--  9. (item 4) a session that does not run the fix (switched off / the other mod) releases the rescues an earlier session saved,
--     once the game is loaded; with the fix on they are kept; a baked copy with nothing saved creates no datastore.
-- Cheaper flood (scaling study 2026-11-22, same decisions):
-- 10. the first version's flood (re-typed below as the reference) and the new one give the same result on random
--     multi-level block worlds with ladders: a fresh walk, and a hearthling standing still while the world changes
--     around it between checks (blocks and ladders added / removed near it), the witness kept between checks;
-- 11. open ground, standing still for 60 checks: engine queries (standable + entity) per check, first version vs new.
-- Usage: luarun.exe <lua dll> trapped_ladder_test.lua <stonehearth_expanded_buildfix_server.lua> [mutation]
--   mutations (each must FAIL): rt (real-time clock), no_standdown, no_user_clear, no_hold, always_user,
--   no_level_check, no_witness_target, no_ladder_small, witness_always, ground_default_on, no_ground_request,
--   no_ground_fallback
-- 12. rescue_ladder_ground (off by default; plan item 32): a rescue ladder's base found through building scaffolding.
local MOD, MUTATION = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
local MSRC = read(MOD)
local MUT = {
   rt = { "radiant.gamestate.set_interval('stonehearth_expanded_buildfix trapped ladder'", "radiant.set_realtime_interval('stonehearth_expanded_buildfix trapped ladder'" },
   no_standdown = { "      pcall(release_saved_rescues_at_load, 'trapped_ladder is switched off')\n", "" },
   no_user_clear = { "      bsv.user_extension_handle = nil\n", "      bsv.user_extension_handle = bsv.user_extension_handle\n" },
   no_hold = { "      if w.hold then ", "      if false then " },
   always_user = { "      if fresh_base(base) then", "      if true then" },
   no_level_check = { "         for l = 1, li - 1 do\n", "         for l = 1, 0 do\n" },
   no_witness_target = { "         if not standable_at(entity, x, y, z) then\n            return false\n         end\n", "" },
   no_ladder_small = { "         if has_ladder_at(probe) then\n            return nil\n         end\n", "" },
   witness_always = { "         if witness_holds(entity, start, w.witness) then", "         if true then" },
   ground_default_on = { "config('rescue_ladder_ground', false)", "config('rescue_ladder_ground', true)" },
   no_ground_request = { "      local options = { category = 'common', ignore_scaffolding = base_options.ignore_scaffolding }", "      local options = { category = 'common' }" },
   no_ground_fallback = { "local tries = ground and { GROUND_OPTIONS, PLAIN_OPTIONS } or { PLAIN_OPTIONS }", "local tries = ground and { GROUND_OPTIONS } or { PLAIN_OPTIONS }" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   MSRC, n = MSRC:gsub(m[1]:gsub('%p', '%%%0'), (m[2]:gsub('%%', '%%%%')))
   assert(n == 1, 'mutation did not apply: ' .. MUTATION)
end

local P3MT = {}
P3MT.__index = { key_value = function(p) return p.x .. ',' .. p.y .. ',' .. p.z end }
P3MT.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
P3MT.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
local function P3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3MT) end
local REMOVE = 'stonehearth:commands:remove_ladder'

local function world(opts)
   opts = opts or {}
   local W = { solid = {}, ladders = {}, requests = {}, builders = {}, now = 0, log = {}, once = {}, cfg = opts.cfg or {},
               scaf = {} }
   local function k(x, y, z) return x .. ',' .. y .. ',' .. z end
   function W.set(x, y, z, v) W.solid[k(x, y, z)] = v and true or nil end
   function W.is_solid(p) return p.y < 0 or W.solid[k(p.x, p.y, p.z)] == true end
   -- building scaffolding (stonehearth:build2:entities:scaffolding, a PLATFORM shape): not solid, carries whoever stands
   -- on top; with W.scaf_occupies a cell inside it is not standable either (section 12's fallback)
   function W.set_scaf(x, y, z, v) W.scaf[k(x, y, z)] = v and true or nil end
   local function is_scaf(p) return W.scaf[k(p.x, p.y, p.z)] == true end
   -- standable for an entity of height h (default 2): free cells p .. p + h - 1, solid below. With h = 1 the step up
   -- (+1) and the step down (-1) can both be standable in one column, so the level order matters (section 10)
   local function standable(p, h)
      h = h or 2
      for i = 0, h - 1 do
         local c = P3(p.x, p.y + i, p.z)
         if W.is_solid(c) or (W.scaf_occupies and is_scaf(c)) then return false end
      end
      local below = P3(p.x, p.y - 1, p.z)
      return W.is_solid(below) or is_scaf(below)
   end
   W.standable = standable
   -- stock rule (build_util.lua:1411-1479): down while the cell is free; building scaffolding stops it unless
   -- options.ignore_scaffolding
   local function ladder_base(to, options)
      options = options or {}
      local base, cur = nil, P3(to.x, to.y, to.z)
      while cur.y >= 0 and not W.is_solid(cur) and (options.ignore_scaffolding or not is_scaf(cur)) do
         base = cur; cur = P3(cur.x, cur.y - 1, cur.z)
      end
      return base
   end
   -- stock ladder request handle (ladder_builder_destructor.lua)
   local function destructor(builder, to)
      local h = { _sv = { ladder_builder = builder, to = to }, to = to }
      function h:get_builder() return self._sv.ladder_builder end
      function h:get_climb_to() return self._sv.to end
      function h:destroy()
         if self._sv.ladder_builder and self._sv.ladder_builder.release_handle then self._sv.ladder_builder:release_handle(self) end
         self._sv.ladder_builder = nil
      end
      return h
   end
   -- stock ladder builder (ladder_builder.lua: add_point, release_handle, remove_user_extension, _check_if_valid)
   local function new_builder(base)
      local ladder = { valid = true, commands = {} }
      function ladder:is_valid() return self.valid end
      local cmd = { add_command = function(_, c) ladder.commands[c] = true end, remove_command = function(_, c) ladder.commands[c] = nil end }
      function ladder:get_component(n) if n == 'stonehearth:commands' then return self.cmd end end
      function ladder:add_component(n) assert(n == 'stonehearth:commands'); self.cmd = self.cmd or cmd; return self.cmd end
      local b = { base = base, _sv = { ladder = ladder, ladder_handles = {}, user_extension_handle = nil, user_requested_removal = '' },
                  __saved_variables = { mark_changed = function() end } }
      function b:add_point(to, options)
         assert(self._sv.ladder:is_valid())
         local h = destructor(self, to)
         table.insert(self._sv.ladder_handles, h)
         if options.user_removable then
            if not self._sv.user_extension_handle then
               self._sv.ladder:add_component('stonehearth:commands'):add_command(REMOVE)
            else
               assert(to.y >= self._sv.user_extension_handle:get_climb_to().y)
               self:release_handle(self._sv.user_extension_handle)
            end
            self._sv.user_extension_handle = h
         end
         return h
      end
      function b:release_handle(h)
         if not self._sv.ladder or not self._sv.ladder:is_valid() then return end
         local l = self._sv.ladder_handles
         for i = 1, #l do if l[i] == h then table.remove(l, i) break end end
         if #l == 0 then                           -- _check_if_valid -> manager:_destroy_builder -> destroy
            W.builders[self.base:key_value()] = nil
            self._sv.ladder.valid = false
            self._sv.ladder = nil
         end
      end
      function b:remove_user_extension(player_id)
         if not self._sv.user_extension_handle then return end
         self._sv.user_requested_removal = player_id
         self._sv.user_extension_handle:destroy()
         self._sv.user_extension_handle = nil
         if not self._sv.ladder then return end
         local c = self._sv.ladder:get_component('stonehearth:commands')
         if c then c:remove_command(REMOVE) end
      end
      return b
   end
   function W.request(owner, to, options)         -- stock ladder_manager.lua:18-51
      options = options or {}
      local base = ladder_base(to, options)
      if not base then return destructor(nil, nil) end
      local b = W.builders[base:key_value()]
      if not b then b = new_builder(base); W.builders[base:key_value()] = b end
      return b:add_point(to, options)
   end
   function W.builder_at(to, options) local base = ladder_base(to, options); return base and W.builders[base:key_value()] end
   function W.tick()                              -- 10 s of game time, unpaused (real time passes as well)
      if W.gs then W.gs.fn() end
      if W.rt then W.rt.fn() end
   end
   function W.pause_for(ms)                       -- real time passes, the game state clock stands
      if W.rt then for _ = 1, math.floor(ms / W.rt.ms) do W.rt.fn() end end
   end
   function W.game_loaded() local l = W.once['radiant:game_loaded'] or {}; W.once['radiant:game_loaded'] = nil; for _, fn in ipairs(l) do fn() end end
   _G.radiant = {
      log = { create_logger = function() local lg = {}; local f = function() return lg end; lg.info, lg.debug = f, f; return lg end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(key, d) local v = W.cfg[(key:gsub('^mods%.stonehearth_expanded_buildfix%.', ''))]; if v == nil then return d end return v end },
      events = { listen = function(o, ev, a, b) if ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end end,
                 listen_once = function(o, ev, fn) W.once[ev] = W.once[ev] or {}; table.insert(W.once[ev], fn) end },
      terrain = {
         is_standable = function(e, p) return standable(p, type(e) == 'table' and rawget(e, 'height') or nil) end,
         is_blocked = function(p) return W.is_solid(p) end,
         in_bounds = function(p) return p.y >= 0 and p.y < 64 end,
         get_entities_at_point = function(p)
            local r = {}
            if W.ladders[k(p.x, 0, p.z)] and p.y <= W.ladders[k(p.x, 0, p.z)] then
               r[1] = { is_valid = function() return true end, get_component = function(_, n) return n == 'vertical_pathing_region' and {} or nil end }
            end
            return r
         end,
      },
      entities = { get_world_grid_location = function(e) return e.loc end },
      set_realtime_interval = function(reason, ms, fn) W.rt = { ms = ms, fn = fn }; return { destroy = function() end } end,
      gamestate = { set_interval = function(reason, ms, fn) W.gs = { ms = ms, fn = fn }; return { destroy = function() end } end },
      mods = { require = function(name)
         if name == 'stonehearth.lib.build_util' and not opts.no_build_util then return { get_ladder_base = function(to, o) return ladder_base(to, o) end } end
         return nil
      end },
   }
   _G._radiant = { csg = { Point3 = P3 } }
   _G.aoc = opts.other_mod and {} or nil
   W.citizens = {}
   local cmap = { each = function() local i = 0; return function() i = i + 1; local c = W.citizens[i]; if c then return c.id, c end end end }
   _G.stonehearth = {
      calendar = { parse_duration = function() return 86400 end, get_elapsed_time = function() return W.now end },
      population = { get_non_npc_populations = function() return { player_1 = { get_citizens = function() return cmap end } } end },
      build = { _sv = { ladder_manager = { _sv = { ladder_builders = W.builders } } },
                request_ladder_to = function(self, owner, to, normal, options)
                   local h = W.request(owner, to, options)
                   h.opts = options
                   W.requests[#W.requests + 1] = h
                   return h
                end },
      constants = {},
      _sv = opts.stonehearth_sv,
   }
   _G.stonehearth_expanded_buildfix = nil
   assert(loadstring(MSRC, opts.baked and '@stonehearth/stonehearth_expanded/buildfix_server.lua' or '@stonehearth_expanded_buildfix_server.lua'))()
   W.sv_data = opts.sv_data or {}
   if not opts.baked then
      stonehearth_expanded_buildfix.__saved_variables = { get_data = function() return W.sv_data end, mark_changed = function() end }
   end
   W.required_loaded()
   if not opts.not_applied then
      local applied = false
      for _, l in ipairs(W.log) do if l:find('trapped_ladder: applied', 1, true) then applied = true end end
      assert(applied, 'trapped_ladder not applied: ' .. table.concat(W.log, ' / '))
   end
   function W.citizen(id, loc, idle)
      local c = { id = id, loc = loc, idle = idle }
      function c:get_id() return self.id end
      function c:is_valid() return true end
      function c:get_component(n)
         if n == 'stonehearth:ai' then
            return { get_status_text_key = function() return c.idle and 'stonehearth:ai.actions.status_text.idle' or 'x:busy' end }
         end
      end
      setmetatable(c, { __tostring = function() return 'citizen' .. id end })
      W.citizens[#W.citizens + 1] = c
      return c
   end
   function W.live() local n = 0; for _, r in ipairs(W.requests) do if r._sv.ladder_builder then n = n + 1 end end; return n end
   function W.has_log(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
   return W
end

local function expect(c, m) if not c then error('FAILED: ' .. m, 2) end end
-- ground: y = 0 solid everywhere in a 20x20 area (is_solid treats y < 0 as solid; make y = 0 the floor)
local function floor(W) for x = 0, 19 do for z = 0, 19 do W.set(x, 0, z, true) end end end
-- a wall along x (z = 10), 6 high (y 1..6), with a window gap at x = 8 above the sill y = 3: the hearthling stands at
-- (8, 4, 10) on the sill block (8, 3, 10); wall blocks left / right go up to y = 6
local function window_wall(W)
   for x = 4, 12 do for y = 1, 6 do W.set(x, y, 10, true) end end
   for y = 4, 6 do W.set(8, y, 10, false) end
end
local function gap_world(o) local W = world(o); floor(W); window_wall(W); return W end

-- 1 + 2: idle hearthling in the gap
do
   local W = gap_world()
   expect(W.gs and W.gs.ms == 10000 and W.rt == nil, 'the check must run on the game state clock, every 10 s')
   local c = W.citizen(1, P3(8, 4, 10), true)
   W.tick(); expect(W.live() == 0, '1: first sight')
   W.tick(); expect(W.live() == 0, '1: still 1 (idle needs 2)')
   W.tick(); expect(W.live() == 1, '1: expected a ladder request after 2 still checks, got ' .. W.live())
   local r = W.requests[1]
   expect(r.to.y == 3 and r.to.x == 8 and (r.to.z == 9 or r.to.z == 11), '1: ladder at ' .. tostring(r.to))
   expect(r.opts.category == 'common', '1: category')
   expect(W.sv_data.rescues[1] ~= nil, '1: rescue not saved')
   W.tick(); W.tick(); expect(#W.requests == 1, '1: no second request while the first stands')
   c.loc = P3(8, 2, r.to.z)                       -- on the ladder column: keep
   W.tick(); expect(W.live() == 1, '2: kept on the column')
   c.loc = P3(9, 1, r.to.z)                       -- stepped off at the bottom: release
   W.tick(); expect(W.live() == 0, '2: not released after leaving'); expect(W.sv_data.rescues[1] == nil, '2: saved rescue left')
   print('1-2. window gap: ladder at ' .. tostring(r.to) .. ', released after leaving')
end

-- 3: open ground, and next to an existing ladder
do
   local W = world(); floor(W)
   W.citizen(1, P3(3, 1, 3), true)
   for i = 1, 8 do W.tick() end
   expect(W.live() == 0, '3: open ground got a ladder')
   local W2 = gap_world()
   W2.ladders['8,0,11'] = 3                       -- a ladder already stands in front of the gap
   W2.citizen(1, P3(8, 4, 10), true)
   for i = 1, 8 do W2.tick() end
   expect(W2.live() == 0, '3: got a ladder although one is in reach')
   print('3. open ground / ladder in reach: no request')
end

-- 4: busy (not idle) hearthling in the gap: only after 6 still checks
do
   local W = gap_world()
   W.citizen(1, P3(8, 4, 10), false)
   for i = 1, 6 do W.tick() end
   expect(W.live() == 0, '4: busy hearthling helped too early')
   W.tick()
   expect(W.live() == 1, '4: busy hearthling not helped after a minute')
   print('4. busy hearthling: ladder after 6 still checks')
end

-- 5: timeout
do
   local W = gap_world()
   W.citizen(1, P3(8, 4, 10), true)
   W.tick(); W.tick(); W.tick(); expect(W.live() == 1, '5: request')
   W.now = 86400 + 1
   W.tick(); expect(W.live() == 0, '5: not released on timeout')
   print('5. released after a game day')
end

-- 6: a pause does not count (item 5)
do
   local W = gap_world()
   W.citizen(1, P3(8, 4, 10), false)              -- a builder working in place
   W.tick()                                       -- first sight
   W.pause_for(120000)                            -- 2 minutes paused
   expect(W.live() == 0, '6: a pause counted as standing still (' .. W.live() .. ' requests)')
   for i = 1, 5 do W.tick() end
   expect(W.live() == 0, '6: helped too early after the pause')
   W.tick()
   expect(W.live() == 1, '6: not helped after 6 unpaused checks')
   print('6. 2 min of pause count nothing; ladder after 6 unpaused checks')
end

-- 7: user_removable on a fresh ladder; the release undoes it (item 4)
do
   -- 7a fresh column, released by leaving
   local W = gap_world()
   local c = W.citizen(1, P3(8, 4, 10), true)
   W.tick(); W.tick(); W.tick()
   local r = W.requests[1]
   expect(r and r.opts.user_removable == true, '7a: rescue on a fresh ladder must be user_removable')
   local b = r:get_builder()
   expect(b._sv.user_extension_handle == r and b._sv.ladder.commands[REMOVE], '7a: the Remove command is on the rescue ladder')
   c.loc = P3(9, 1, r.to.z); W.tick()
   expect(W.live() == 0 and W.builder_at(r.to) == nil, '7a: released, the ladder builder went away')
   -- 7b another request joins the rescue ladder later; our release leaves that ladder clean
   local W2 = gap_world()
   local c2 = W2.citizen(1, P3(8, 4, 10), true)
   W2.tick(); W2.tick(); W2.tick()
   local r2 = W2.requests[1]
   local other = W2.request('player_1', P3(r2.to.x, r2.to.y - 1, r2.to.z), { category = 'building' })  -- e.g. scaffolding
   local b2 = r2:get_builder()
   expect(#b2._sv.ladder_handles == 2, '7b: two requests on one ladder')
   c2.loc = P3(9, 1, r2.to.z); W2.tick()
   expect(r2._sv.ladder_builder == nil, '7b: our request released')
   expect(W2.builder_at(r2.to) == b2 and b2._sv.ladder and b2._sv.ladder:is_valid(), '7b: the ladder stays for the other request')
   expect(b2._sv.user_extension_handle == nil, '7b: stale user extension left on the ladder')
   expect(not b2._sv.ladder.commands[REMOVE], '7b: Remove command left on a ladder that is no longer the player\'s')
   expect(b2._sv.user_requested_removal == '', '7b: user_requested_removal changed')
   expect(other._sv.ladder_builder == b2, '7b: the other request untouched')
   -- 7c a ladder builder already stands at the base: plain request, its state unchanged
   local W3 = gap_world()
   local base_to = P3(8, 3, 11)                    -- the column in front of the gap
   W3.set(8, 3, 9, true)                           -- block the column behind it, so the rescue goes in front
   local first = W3.request('player_1', P3(8, 1, 11), { category = 'building' })
   local b3 = first:get_builder()
   W3.citizen(1, P3(8, 4, 10), true)
   W3.tick(); W3.tick(); W3.tick()
   local r3 = W3.requests[1]
   expect(r3 and r3.to == base_to, '7c: rescue at ' .. tostring(r3 and r3.to))
   expect(r3.opts.user_removable == nil and b3._sv.user_extension_handle == nil and not b3._sv.ladder.commands[REMOVE],
      '7c: a ladder already standing there must get a plain request')
   print('7. fresh ladder: user_removable + Remove command, undone on release; existing ladder: plain request')
end

-- 8: the player removes the rescue ladder (item 4)
do
   local W = gap_world()
   local c = W.citizen(1, P3(8, 4, 10), true)
   W.tick(); W.tick(); W.tick()
   local r = W.requests[1]
   r:get_builder():remove_user_extension('player_1')   -- the stock Remove command
   W.tick()
   expect(W.sv_data.rescues[1] == nil and W.has_log('the player removed the rescue ladder of 1'), '8: rescue not dropped')
   for i = 1, 6 do W.tick() end
   expect(#W.requests == 1, '8: a new ladder although the player removed it and the hearthling did not move')
   c.loc = P3(3, 1, 3); W.tick()                   -- it moved (to open ground) ...
   c.loc = P3(8, 4, 10); W.tick(); W.tick(); W.tick()   -- ... and got walled in again later
   expect(#W.requests == 2, '8: no ladder after it moved and was walled in again (' .. #W.requests .. ')')
   print('8. player removal respected until the hearthling moves')
end

-- 9: release at load when the fix does not run (item 4)
do
   for _, case in ipairs({ { 'off', { cfg = { trapped_ladder = false } }, 'trapped_ladder is switched off' },
                           { 'aoc', { other_mod = true }, 'another mod is installed' } }) do
      local sv = { rescues = {} }
      local o = case[2]; o.sv_data = sv; o.not_applied = true
      local W = gap_world(o)
      -- an earlier session's rescue: a stock request handle on a ladder builder
      local h = W.request('player_1', P3(8, 3, 11), { category = 'common', user_removable = true })
      sv.rescues[7] = { handle = h, spot = P3(8, 4, 10), column_x = 8, column_z = 11, since = 0 }
      expect(h._sv.ladder_builder ~= nil, '9: setup')
      W.game_loaded()
      expect(h._sv.ladder_builder == nil and next(sv.rescues) == nil, '9 ' .. case[1] .. ': saved rescue not released at load')
      expect(W.has_log('released 1 rescue ladder request(s) saved by an earlier session (' .. case[3] .. ')'), '9 ' .. case[1] .. ': log line')
      expect(W.builder_at(P3(8, 3, 11)) == nil, '9 ' .. case[1] .. ': ladder builder still there')
   end
   -- fix on: kept
   local sv = { rescues = {} }
   local W = gap_world({ sv_data = sv })
   local h = W.request('player_1', P3(8, 3, 11), { category = 'common' })
   sv.rescues[7] = { handle = h, spot = P3(8, 4, 10), column_x = 8, column_z = 11, since = 0 }
   W.game_loaded()
   expect(h._sv.ladder_builder ~= nil and sv.rescues[7] ~= nil, '9 on: the running fix must keep its saved rescues at load')
   -- baked, fix off, nothing saved: no datastore created
   local root = {}
   local W2 = gap_world({ baked = true, stonehearth_sv = root, cfg = { trapped_ladder = false }, not_applied = true })
   W2.game_loaded()
   expect(root.stonehearth_expanded_buildfix == nil, '9 baked: a datastore was created although nothing was saved')
   print('9. fix off / the other mod: saved rescues released at load (log line); fix on: kept; nothing saved: nothing created')
end

-- the first version's flood (stonehearth_expanded_buildfix_server.lua before 2026-11-22, re-typed): ladder query before each probe
local function old_trapped_area(entity, start)
   local DIRS = { P3(1, 0, 0), P3(-1, 0, 0), P3(0, 0, 1), P3(0, 0, -1) }
   local LEVELS = { 0, 1, -1 }
   local function key(p) return p.x .. ',' .. p.y .. ',' .. p.z end
   local function has_ladder_at(p)
      local ok, ents = pcall(radiant.terrain.get_entities_at_point, p)
      if ok and ents then
         for _, e in pairs(ents) do
            if e:is_valid() and e:get_component('vertical_pathing_region') then return true end
         end
      end
      return false
   end
   local seen = { [key(start)] = true }
   local queue = { start }
   local n, qi = 1, 1
   while queue[qi] do
      local c = queue[qi]
      qi = qi + 1
      for _, d in ipairs(DIRS) do
         for _, dy in ipairs(LEVELS) do
            local p = P3(c.x + d.x, c.y + dy, c.z + d.z)
            if has_ladder_at(p) then return nil end
            if radiant.terrain.is_standable(entity, p) then
               local k = key(p)
               if not seen[k] then
                  seen[k] = true
                  n = n + 1
                  if n > 12 then return nil end
                  queue[#queue + 1] = p
               end
               break
            end
         end
      end
   end
   return n
end

-- 10: same result as the first version, fresh and with the witness kept while the world changes
do
   math.randomseed(2211)
   local W = world()
   local new_area = stonehearth_expanded_buildfix._trap_area
   expect(type(new_area) == 'function', '10: _trap_area not exposed')
   local ent = { height = 2 }
   local cases, steps, small, ladder_hits, kept_before = 0, 0, 0, 0, 0
   local SX, SY, SZ = 16, 9, 16
   local function rnd_world()
      W.solid, W.ladders = {}, {}
      for x = 0, SX - 1 do for z = 0, SZ - 1 do W.set(x, 0, z, true) end end
      local density = math.random() * 0.45
      for x = 0, SX - 1 do for z = 0, SZ - 1 do
         local h = math.random(0, 3)                    -- uneven ground: steps of one and more
         for y = 1, h do W.set(x, y, z, true) end
         for y = h + 1, SY - 1 do if math.random() < density * (y < 5 and 1 or 0.3) then W.set(x, y, z, true) end end
      end end
      for _ = 1, math.random(0, 3) do W.ladders[math.random(0, SX - 1) .. ',0,' .. math.random(0, SZ - 1)] = math.random(1, SY) end
   end
   local function rnd_start()
      for _ = 1, 400 do
         local p = P3(math.random(2, SX - 3), math.random(1, SY - 2), math.random(2, SZ - 3))
         if radiant.terrain.is_standable(ent, p) then return p end
      end
   end
   local function same(a, b) return a == b end
   while cases < 3000 do
      rnd_world()
      ent.height = (cases % 2 == 0) and 2 or 1          -- half the cases: a 1-high entity (+1 and -1 both standable)
      local s = rnd_start()
      if s then
         cases = cases + 1
         local w = {}
         local o, nw = old_trapped_area(ent, s), new_area(ent, s, w)
         expect(same(o, nw), string.format('10: case %d fresh walk from %s: first version %s, new %s', cases, tostring(s), tostring(o), tostring(nw)))
         if o ~= nil then small = small + 1 end
         for step = 1, 12 do                            -- the world changes near the hearthling; it stands still
            for _ = 1, math.random(1, 4) do
               local x, y, z = s.x + math.random(-4, 4), s.y + math.random(-2, 3), s.z + math.random(-4, 4)
               if y >= 1 and not (x == s.x and z == s.z and (y == s.y or y == s.y + 1)) then W.set(x, y, z, not W.is_solid(P3(x, y, z))) end
            end
            if math.random() < 0.15 then
               local c = (s.x + math.random(-3, 3)) .. ',0,' .. (s.z + math.random(-3, 3))
               W.ladders[c] = (W.ladders[c] == nil) and math.random(1, SY) or nil
            end
            local o2 = old_trapped_area(ent, s)
            local had = w.witness ~= nil
            local n2 = new_area(ent, s, w)
            if had then kept_before = kept_before + 1 end
            expect(same(o2, n2), string.format('10: case %d step %d at %s: first version %s, new %s (witness %s)', cases, step, tostring(s), tostring(o2), tostring(n2), tostring(had)))
            if o2 ~= nil then small = small + 1 end
            steps = steps + 1
         end
      end
   end
   print(string.format('10. first version vs new: %d hearthlings x 13 checks (%d with a witness kept from the last check), %d small areas: all equal', cases, kept_before, small))
end

-- 11: engine queries for a hearthling standing still on open ground
do
   local W = world(); floor(W)
   local calls = { standable = 0, entities = 0 }
   local st, ge = radiant.terrain.is_standable, radiant.terrain.get_entities_at_point
   radiant.terrain.is_standable = function(...) calls.standable = calls.standable + 1; return st(...) end
   radiant.terrain.get_entities_at_point = function(...) calls.entities = calls.entities + 1; return ge(...) end
   local ent, s = {}, P3(9, 1, 9)
   for _ = 1, 60 do old_trapped_area(ent, s) end
   local old_c = { standable = calls.standable, entities = calls.entities }
   calls.standable, calls.entities = 0, 0
   local w = {}
   for _ = 1, 60 do expect(stonehearth_expanded_buildfix._trap_area(ent, s, w) == nil, '11: open ground is not trapped') end
   radiant.terrain.is_standable, radiant.terrain.get_entities_at_point = st, ge
   print(string.format('11. open ground, 60 checks: first version %.1f standable + %.1f entity queries per check, new %.1f + %.1f',
      old_c.standable / 60, old_c.entities / 60, calls.standable / 60, calls.entities / 60))
   expect(calls.entities == 0 and calls.standable < old_c.standable, '11: the new flood must make fewer queries')
end

-- 12: rescue_ladder_ground (docs\build_stall_ladders.md, plan item 32, cause L1): building scaffolding one block high on
-- both sides of the window gap. Off (default): the rescue ladder stands on the scaffolding, and once the scaffolding is
-- gone its foot is not standable (nobody can take it down from the base). On: the base is found through the
-- scaffolding (ignore_scaffolding, also in the request, so the manager's builder is at that base); when that base is
-- not standable the old one is used; without scaffolding the ladder is the same as off.
do
   local function scaffold_world(o)
      local W = gap_world(o)
      W.set_scaf(8, 1, 9, true); W.set_scaf(8, 1, 11, true)
      return W
   end
   local function rescue(W)
      W.citizen(1, P3(8, 4, 10), true)
      for _ = 1, 3 do W.tick() end
      expect(#W.requests == 1, '12: expected one rescue request, got ' .. #W.requests)
      return W.requests[1]
   end
   -- off
   local W = scaffold_world()
   local r = rescue(W)
   expect(r.to.x == 8 and r.to.y == 3 and r.to.z == 11, '12 off: ladder at ' .. tostring(r.to))
   expect(r.opts.ignore_scaffolding == nil, '12 off: the request must not ignore scaffolding (switch is off by default)')
   expect(W.builders['8,2,11'] ~= nil, '12 off: the ladder stands on the scaffolding (base 8,2,11)')
   expect(not W.has_log('rescue_ladder_ground on'), '12 off: no "on" line')
   W.set_scaf(8, 1, 11, false)
   expect(not W.standable(P3(8, 2, 11)), '12 off: with the scaffolding gone the base is in the air')
   -- on
   W = scaffold_world({ cfg = { rescue_ladder_ground = true } })
   r = rescue(W)
   expect(W.has_log('rescue_ladder_ground on'), '12 on: the "on" line')
   expect(r.opts.ignore_scaffolding == true and r.opts.category == 'common', '12 on: the request must ignore scaffolding')
   expect(W.builders['8,1,11'] ~= nil and W.builders['8,2,11'] == nil, '12 on: the ladder must stand on the ground (base 8,1,11)')
   expect(W.has_log('(base (8,1,11), below scaffolding)'), '12 on: the request line names the base')
   W.set_scaf(8, 1, 11, false)
   expect(W.standable(P3(8, 1, 11)), '12 on: with the scaffolding gone the base is still standable')
   -- on, the ground base not standable (the scaffolding occupies it): the old base, plain request
   W = scaffold_world({ cfg = { rescue_ladder_ground = true } })
   W.scaf_occupies = true
   r = rescue(W)
   expect(r.opts.ignore_scaffolding == nil and W.builders['8,2,11'] ~= nil, '12 on: fallback to the base on the scaffolding')
   -- on, no scaffolding: the same ladder as off
   local W_off = gap_world()                      -- one world at a time: each world() sets the globals anew
   local r_off = rescue(W_off)
   local W_on = gap_world({ cfg = { rescue_ladder_ground = true } })
   local r_on = rescue(W_on)
   expect(r_off.to == r_on.to and W_off.builders['8,1,11'] ~= nil and W_on.builders['8,1,11'] ~= nil,
      '12: without scaffolding the switch must not change the ladder')
   print('12. rescue_ladder_ground: off = base on the scaffolding (in the air once it is gone), on = base on the ground, fallback kept')
end
print('PASS')

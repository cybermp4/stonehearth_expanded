-- Offline test for stonehearth_expanded_buildfix unveil_rescue (on by default, GAMEPLAY, un-stranding only; rest, the twin,
-- catalogue F4, E13). A block world (trapped_ladder_test's model: standable = 2 free cells over a solid one, stock
-- ladder base = down while free, the stock ladder manager / builder / request handle with the user extension and its
-- Remove command), the game state clock (set_interval for trapped_ladder, set_timer for the two checks), a town and the
-- REAL stock Building:_unveil_done (its text from building.lua:950-973, at its own lines, so the span guard is the game's):
--  A. default: applied; switched off / the other mod / trapped_ladder off / a changed stock _unveil_done: not applied, and
--     _unveil_done is then the stock function itself
--  B. a builder on a finished flat roof (8 x 8, 5 high): after _unveil_done, nothing before the first check; at the first
--     check (5 s) ONE ladder request in a free column next to the nearest roof spot, top rung one below its feet, base on
--     the ground, normal pointing back at the roof, user_removable (fresh base); stock's own _unveil_done work all done
--     (scaffolding set renewed, reachability ladders' builders destroyed, job destroyed, building_complete sent). The
--     rescue is trapped_ladder's (its store, kind 'unveil'); kept while the builder walks about on the roof (more than 2
--     cells) and climbs down the ladder column; released at the ground; no new one at the second check
--  B2. a block over the nearest free column (no head room at the top rung): the next column is taken
--  C. three citizens on the same roof: one ladder (one base), three requests, the first user_removable, the others plain
--  D. no request for: a citizen on the ground in the box; a roof joined to a hill that leaves the box; a roof with a
--     ladder at its edge; a citizen outside the box; a citizen that already has a trapped_ladder rescue
--  E. a two-level building, citizen at the upper roof's edge over the lower roof: the ladder goes to the ground, not onto
--     the lower roof (inside the footprint, above the floor level)
--  F. closed in (a roof walled round 3 high): no request, one "closed in" line (not again at the second check)
--  G. falling at the first check (in mid-air above the roof): nothing; landed on the roof by the second check: rescued
--  H. a roof bigger than 2048 spots: no request (counted too_big)
--  I. the rescue times out after a game day; the player's Remove command is respected (trapped_ladder's own rules)
--  J. the building can not be read (get_bounds throws): stock _unveil_done still runs, one log line, no check
--  K. 400 random block buildings (roofs, holes, steps, hills, ladders, 1-4 citizens): the requests equal a re-typed
--     reference (unbounded walk inside the box, ladder at a probed point = free, first good column in walk order)
-- Usage: luarun.exe <lua dll> unveil_rescue_test.lua <stock building.lua> <stonehearth_expanded_buildfix_server.lua> [mutation]
--   mutations (each must FAIL): no_box_exit, no_ladder_check, no_footprint, no_kind_rule, low_release, one_pass, no_span,
--   no_shared, no_headroom
local STOCK_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, MSRC = read(STOCK_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local MUT = {
   no_box_exit = { "                     if x < b.x0 or x >= b.x1 or y < b.y0 or y >= b.y1 or z < b.z0 or z >= b.z1 then\n                        return 'free'\n                     end\n", "" },
   no_ladder_check = { "            if api.has_ladder_at(probe) then\n               return 'free'\n            end\n", "" },
   no_footprint = { "                     and (base.y <= fb.y0 + 1 or base.x < fb.x0 or base.x >= fb.x1 or base.z < fb.z0 or base.z >= fb.z1) then", "                     then" },
   no_kind_rule = { "      if r.kind == 'unveil' then ", "      if false then " },
   low_release = { "loc.y <= r.base_y + 1 or loc.x < r.x0", "loc.y <= r.base_y - 5 or loc.x < r.x0" },
   one_pass = { "local RESCUE_CHECKS_MS = { 5000, 20000 }", "local RESCUE_CHECKS_MS = { 5000 }" },
   no_span = { "   if not same_span(Building._unveil_done, BUILDING_FILE, 950, 973) then", "   if false then" },
   no_shared = { "               if shared then\n", "               if false then\n" },
   no_headroom = { "\n                  and not radiant.terrain.is_blocked(Point3(to.x, sy, to.z)) then", " then" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local cnt
   MSRC, cnt = MSRC:gsub(m[1]:gsub('%p', '%%%0'), (m[2]:gsub('%%', '%%%%')))
   assert(cnt == 1, 'mutation did not apply: ' .. MUTATION)
end

-- the stock function at its own lines (950-973), in a chunk named after its file
local function stock_chunk(src_lines, extra_line)
   local lines = {}
   for l in (src_lines .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = l end
   assert(lines[950]:find('^function Building:_unveil_done%(%)'), 'building.lua:950 is not Building:_unveil_done')
   assert(lines[973] == 'end', 'building.lua:973 is not the end of _unveil_done')
   local out = { 'local Building = {}' }
   for i = 2, 949 do out[i] = '' end
   for i = 950, 973 do out[#out + 1] = lines[i] end
   if extra_line then table.insert(out, 952, '   local _ = nil') end          -- a changed stock function (one line more)
   out[#out + 1] = 'return Building'
   return assert(loadstring(table.concat(out, '\n'), '@stonehearth/components/building2/building.lua'))()
end

local failures = 0
local function expect(c, what) if not c then failures = failures + 1; print('FAIL: ' .. what) end end

local P3MT = {}
P3MT.__index = { key_value = function(p) return p.x .. ',' .. p.y .. ',' .. p.z end }
P3MT.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
P3MT.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3MT.__add = function(a, b) return setmetatable({ x = a.x + b.x, y = a.y + b.y, z = a.z + b.z }, P3MT) end
P3MT.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, P3MT) end
local function P3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3MT) end
local REMOVE = 'stonehearth:commands:remove_ladder'
local function cube(minp, maxp)                   -- half-open [min, max), as radiant's Cube3
   local c = { min = minp, max = maxp }
   function c:inflated(p) return cube(P3(self.min.x - p.x, self.min.y - p.y, self.min.z - p.z), P3(self.max.x + p.x, self.max.y + p.y, self.max.z + p.z)) end
   return c
end

local W
local function world(opts)
   opts = opts or {}
   W = { solid = {}, ladders = {}, requests = {}, builders = {}, now = 0, gs_now = 0, log = {}, once = {}, timers = {}, cfg = opts.cfg or {},
         async = {}, stock_calls = 0 }
   local function k(x, y, z) return x .. ',' .. y .. ',' .. z end
   function W.set(x, y, z, v) W.solid[k(x, y, z)] = v and true or nil end
   function W.box(x0, y0, z0, x1, y1, z1, v) for x = x0, x1 do for y = y0, y1 do for z = z0, z1 do W.set(x, y, z, v ~= false) end end end end
   function W.is_solid(p) return p.y < 0 or W.solid[k(p.x, p.y, p.z)] == true end
   local function standable(p)
      for i = 0, 1 do if W.is_solid(P3(p.x, p.y + i, p.z)) then return false end end
      return W.is_solid(P3(p.x, p.y - 1, p.z))
   end
   W.standable = standable
   local function ladder_base(to)
      local base, cur = nil, P3(to.x, to.y, to.z)
      while cur.y >= 0 and not W.is_solid(cur) do base = cur; cur = P3(cur.x, cur.y - 1, cur.z) end
      return base
   end
   W.ladder_base = ladder_base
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
   local function new_builder(base)
      local ladder = { valid = true, commands = {} }
      function ladder:is_valid() return self.valid end
      local cmd = { add_command = function(_, c) ladder.commands[c] = true end, remove_command = function(_, c) ladder.commands[c] = nil end }
      function ladder:get_component(n) if n == 'stonehearth:commands' then return self.cmd end end
      function ladder:add_component(n) assert(n == 'stonehearth:commands'); self.cmd = self.cmd or cmd; return self.cmd end
      local b = { base = base, _sv = { ladder = ladder, ladder_handles = {}, user_extension_handle = nil, user_requested_removal = '' },
                  __saved_variables = { mark_changed = function() end } }
      function b:add_point(to, options)
         local h = destructor(self, to)
         table.insert(self._sv.ladder_handles, h)
         if options.user_removable then
            if not self._sv.user_extension_handle then
               self._sv.ladder:add_component('stonehearth:commands'):add_command(REMOVE)
            else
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
         if #l == 0 then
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
   function W.request(owner, to, options)
      options = options or {}
      local base = ladder_base(to)
      if not base then return destructor(nil, nil) end
      local b = W.builders[base:key_value()]
      if not b then b = new_builder(base); W.builders[base:key_value()] = b end
      return b:add_point(to, options)
   end
   -- game state clock: trapped_ladder's 10 s interval and unveil_rescue's one-shot timers
   function W.advance(ms)
      local target = W.gs_now + ms
      while true do
         local best, bi
         for i, t in ipairs(W.timers) do if t.at <= target and (not best or t.at < best.at) then best, bi = t, i end end
         if not best then break end
         W.gs_now = best.at
         if best.every then best.at = best.at + best.every else table.remove(W.timers, bi) end
         best.fn()
      end
      W.gs_now = target
   end
   local function ladder_entity()
      return { is_valid = function() return true end, get_component = function(_, n) return n == 'vertical_pathing_region' and {} or nil end }
   end
   _G.radiant = {
      log = { create_logger = function() local lg = {}; local f = function() return lg end; lg.info, lg.debug = f, f; return lg end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(key, d) local v = W.cfg[(key:gsub('^mods%.stonehearth_expanded_buildfix%.', ''))]; if v == nil then return d end return v end },
      events = { listen = function(o, ev, a, b) if ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end end,
                 listen_once = function(o, ev, fn) W.once[ev] = W.once[ev] or {}; table.insert(W.once[ev], fn) end,
                 trigger_async = function(o, ev) W.async[#W.async + 1] = ev end },
      terrain = {
         is_standable = function(e, p) return standable(p) end,
         is_blocked = function(p) return W.is_solid(p) end,
         in_bounds = function(p) return p.y >= 0 and p.y < 64 end,
         get_entities_at_point = function(p)
            local r = {}
            local top = W.ladders[k(p.x, 0, p.z)]
            if top and p.y <= top then r[1] = ladder_entity() end
            return r
         end,
         get_entities_in_cube = function(c, filter)
            local r = {}
            for key, top in pairs(W.ladders) do
               local x, _, z = key:match('^(-?%d+),(-?%d+),(-?%d+)$')
               x, z = tonumber(x), tonumber(z)
               if x >= c.min.x and x < c.max.x and z >= c.min.z and z < c.max.z and top >= c.min.y then
                  local e = ladder_entity()
                  if not filter or filter(e) then r[#r + 1] = e end
               end
            end
            return r
         end,
      },
      entities = { get_world_grid_location = function(e) return e.loc end, get_player_id = function() return 'player_1' end },
      create_controller = function(name) return { name = name, destroy = function() end } end,
      set_realtime_interval = function() return { destroy = function() end } end,
      gamestate = {
         set_interval = function(reason, ms, fn) local t = { at = W.gs_now + ms, every = ms, fn = fn }; W.timers[#W.timers + 1] = t; return { destroy = function() end } end,
         set_timer = function(reason, ms, fn) local t = { at = W.gs_now + ms, fn = fn, reason = reason }; W.timers[#W.timers + 1] = t; return { destroy = function() end } end,
      },
      mods = { require = function(name)
         if name == 'stonehearth.lib.build_util' then return { get_ladder_base = function(to) return ladder_base(to) end } end
         if name == 'stonehearth.components.building2.building' then return W.Building end
         return nil
      end },
   }
   _G._radiant = { csg = { Point3 = P3 } }
   _G.aoc = opts.other_mod and {} or nil
   W.Building = stock_chunk(STOCK_SRC, opts.changed_stock)
   W.stock_unveil_done = W.Building._unveil_done
   W.citizens = {}
   local cmap = { each = function() local i = 0; return function() i = i + 1; local c = W.citizens[i]; if c then return c.id, c end end end }
   _G.stonehearth = {
      calendar = { parse_duration = function() return 86400 end, get_elapsed_time = function() return W.now end },
      population = { get_non_npc_populations = function() return { player_1 = { get_citizens = function() return cmap end } } end },
      town = { get_town = function(_, pid) return { get_citizens = function() return cmap end } end },
      build = { _sv = { ladder_manager = { _sv = { ladder_builders = W.builders } } },
                request_ladder_to = function(self, owner, to, normal, options)
                   local h = W.request(owner, to, options)
                   h.opts, h.normal, h.owner = options, normal, owner
                   W.requests[#W.requests + 1] = h
                   return h
                end },
      constants = {},
   }
   _G.stonehearth_expanded_buildfix = nil
   assert(loadstring(MSRC, '@stonehearth_expanded_buildfix_server.lua'))()
   W.sv_data = {}
   stonehearth_expanded_buildfix.__saved_variables = { get_data = function() return W.sv_data end, mark_changed = function() end }
   W.required_loaded()
   function W.citizen(id, loc)
      local c = { id = id, loc = loc }
      function c:get_id() return self.id end
      function c:is_valid() return true end
      function c:get_component(n)
         if n == 'stonehearth:ai' then return { get_status_text_key = function() return 'x:busy' end } end
      end
      setmetatable(c, { __tostring = function() return 'citizen' .. id end })
      W.citizens[#W.citizens + 1] = c
      return c
   end
   -- a finished building (component stand-in for stock _unveil_done: its fields as stock's building.lua keeps them)
   function W.building(minp, maxp, bad_bounds)
      local reach_builder = { destroyed = false }
      function reach_builder:get_ladder() return { is_valid = function() return true end } end
      function reach_builder:destroy() self.destroyed = true end
      local req = { is_valid = function() return true end, get_builder = function() return reach_builder end }
      local bld = { _entity = { get_id = function() return 77 end },
                    _sv = { _scaffolding_set = { destroy = function() W.scaffolding_set_destroyed = true end },
                            _reachability_ladder_handles = { req },
                            _building_complete_job = { destroy = function() W.job_destroyed = true end } },
                    _building_unveil_listener = {} }
      W.reach_builder = reach_builder
      function bld:get_bounds() if bad_bounds then error('no bounds') end return cube(minp, maxp) end
      setmetatable(bld, { __index = W.Building })
      return bld
   end
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count_log(s) local c = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then c = c + 1 end end return c end
local function applied() return has('unveil_rescue: applied') end
local function rescues() return W.sv_data.rescues or {} end

-- a flat solid building 8 x 8, 5 high (roof level y = 5), at x, z 0..7
local function flat(Wd) Wd.box(0, 0, 0, 7, 4, 7) end
local FMIN, FMAX = P3(0, 0, 0), P3(8, 5, 8)

-- A ------------------------------------------------------------------------------------------------------------------
world()
expect(applied(), 'A: applied by default')
expect(W.Building._unveil_done ~= W.stock_unveil_done, 'A: _unveil_done wrapped')
for _, case in ipairs({ { cfg = { unveil_rescue = false }, why = 'off (mods.stonehearth_expanded_buildfix.unveil_rescue = false' },
                        { other_mod = true, why = 'another mod is installed' },
                        { cfg = { trapped_ladder = false }, why = 'needs trapped_ladder' },
                        { changed_stock = true, why = 'Building._unveil_done is not the stock one (stonehearth/components/building2/building.lua:950-973)' } }) do
   world(case)
   expect(not applied() and has('unveil_rescue: NOT applied (' .. case.why), 'A: not applied: ' .. case.why)
   expect(W.Building._unveil_done == W.stock_unveil_done, 'A: stock _unveil_done left as it is: ' .. case.why)
end

-- B ------------------------------------------------------------------------------------------------------------------
world(); flat(W)
local c1 = W.citizen(1, P3(3, 5, 1))
local bld = W.building(FMIN, FMAX)
bld:_unveil_done()
expect(W.scaffolding_set_destroyed and W.reach_builder.destroyed and W.job_destroyed and W.async[1] == 'stonehearth:build2:building_complete',
       'B: stock _unveil_done did its work')
W.advance(4000)
expect(#W.requests == 0, 'B: nothing before the first check')
W.advance(1000)
expect(#W.requests == 1, 'B: one ladder request at the first check (got ' .. #W.requests .. ')')
local h = W.requests[1]
if h then
   local to = h.to
   expect(to.y == 4, 'B: top rung one below the roof spot (y ' .. to.y .. ')')
   expect((to.x == -1 or to.x == 8 or to.z == -1 or to.z == 8) and not W.is_solid(to), 'B: in a free column next to the roof ' .. tostring(to))
   expect(to.x == 3 and to.z == -1, 'B: next to the nearest roof spot (expected (3,4,-1), got ' .. tostring(to) .. ')')
   expect(h.normal.x == 0 and h.normal.z == 1, 'B: normal points back at the roof')
   expect(h.opts.user_removable == true, 'B: fresh base: user_removable')
   local b = W.builders[P3(3, 0, -1):key_value()]
   expect(b ~= nil, 'B: ladder base on the ground (3,0,-1)')
   local r = rescues()[1]
   expect(r and r.kind == 'unveil' and r.base_y == 0, 'B: kept as a trapped_ladder rescue of kind unveil')
end
expect(has('unveil_rescue: citizen1 left on finished building 77'), 'B: logged')
-- walks about on the roof (trapped_ladder's 10 s checks run meanwhile)
c1.loc = P3(6, 5, 6); W.advance(10000)
expect(rescues()[1] ~= nil, 'B: kept while walking on the roof')
W.advance(20000)
expect(#W.requests == 1, 'B: no second request at the second check')
c1.loc = P3(3, 2, -1); W.advance(10000)
expect(rescues()[1] ~= nil, 'B: kept on the ladder column')
c1.loc = P3(3, 0, -2); W.advance(10000)
expect(rescues()[1] == nil, 'B: released at the ground')
expect(W.builders[P3(3, 0, -1):key_value()] == nil, 'B: the ladder builder goes away with its last request')

-- B2: a block over the nearest free column (no room for its head at the top rung): the next column is taken
world(); flat(W)
W.set(3, 5, -1, true)
W.citizen(1, P3(3, 5, 1))
W.building(FMIN, FMAX):_unveil_done()
W.advance(5000)
expect(#W.requests == 1 and W.requests[1].to == P3(4, 4, -1),
       'B2: column with a block over its top rung skipped (got ' .. (W.requests[1] and tostring(W.requests[1].to) or 'none') .. ')')

-- C ------------------------------------------------------------------------------------------------------------------
world(); flat(W)
W.citizen(1, P3(3, 5, 1)); W.citizen(2, P3(5, 5, 5)); W.citizen(3, P3(1, 5, 6))
W.building(FMIN, FMAX):_unveil_done()
W.advance(5000)
local bases = {}
for _, rq in ipairs(W.requests) do bases[W.ladder_base(rq.to):key_value()] = true end
local nb = 0; for _ in pairs(bases) do nb = nb + 1 end
expect(#W.requests == 3 and nb == 1, 'C: three requests on one ladder (requests ' .. #W.requests .. ', bases ' .. nb .. ')')
expect(W.requests[1] and W.requests[1].opts.user_removable and not W.requests[2].opts.user_removable and not W.requests[3].opts.user_removable,
       'C: first user_removable, the others plain')
expect(stonehearth_expanded_buildfix._unveil_rescue.shared == 2 and stonehearth_expanded_buildfix._unveil_rescue.ladders == 1, 'C: counted 1 ladder, 2 shared')

-- D ------------------------------------------------------------------------------------------------------------------
local function none(setup, what)
   world(); flat(W)
   setup(W)
   W.building(FMIN, FMAX):_unveil_done()
   W.advance(25000)
   expect(#W.requests == 0, 'D: no request: ' .. what .. ' (got ' .. #W.requests .. ')')
end
none(function(Wd) Wd.citizen(1, P3(9, 0, 3)) end, 'a citizen on the ground in the box')
none(function(Wd) Wd.box(8, 0, 2, 11, 3, 4); Wd.box(12, 0, 2, 12, 2, 4); Wd.box(13, 0, 2, 13, 1, 4); Wd.box(14, 0, 2, 14, 0, 4)
                  Wd.citizen(1, P3(3, 5, 3)) end, 'a roof joined to a hill that leaves the box')
none(function(Wd) Wd.ladders['-1,0,3'] = 4; Wd.citizen(1, P3(3, 5, 3)) end, 'a roof with a ladder at its edge')
none(function(Wd) Wd.box(20, 0, 0, 23, 4, 3); Wd.citizen(1, P3(21, 5, 1)) end, 'a citizen outside the box')
none(function(Wd)
        Wd.citizen(1, P3(3, 5, 3))
        Wd.sv_data.rescues = { [1] = { handle = { destroy = function() end, get_builder = function() return {} end }, spot = P3(3, 5, 3),
                                       column_x = 0, column_z = 0, since = 0 } }
        stonehearth_expanded_buildfix._sv.rescues = Wd.sv_data.rescues
     end, 'a citizen that already has a trapped_ladder rescue')

-- E ------------------------------------------------------------------------------------------------------------------
world()
W.box(0, 0, 0, 3, 7, 7)            -- upper part: roof level 8 at x 0..3
W.box(4, 0, 0, 7, 4, 7)            -- lower part: roof level 5 at x 4..7 (3 below, not joined)
W.citizen(1, P3(3, 8, 4))
W.building(P3(0, 0, 0), P3(8, 8, 8)):_unveil_done()
W.advance(5000)
expect(#W.requests == 1, 'E: one request (got ' .. #W.requests .. ')')
if W.requests[1] then
   local base = W.ladder_base(W.requests[1].to)
   expect(base.y == 0, 'E: the ladder goes to the ground, not onto the lower roof (base ' .. tostring(base) .. ')')
end

-- F ------------------------------------------------------------------------------------------------------------------
world(); flat(W)
W.box(-1, 0, -1, 8, 7, -1); W.box(-1, 0, 8, 8, 7, 8); W.box(-1, 0, 0, -1, 7, 7); W.box(8, 0, 0, 8, 7, 7)   -- walls rising 3 over the roof
W.citizen(1, P3(3, 5, 3))
W.building(P3(-1, 0, -1), P3(9, 8, 9)):_unveil_done()
W.advance(25000)
expect(#W.requests == 0, 'F: closed in: no request')
expect(count_log('is closed in on finished building') == 1, 'F: one closed-in line (got ' .. count_log('is closed in on finished building') .. ')')

-- G ------------------------------------------------------------------------------------------------------------------
world(); flat(W)
local cg = W.citizen(1, P3(3, 6, 3))       -- in mid-air above the roof (inside the box) at the first check
W.building(FMIN, FMAX):_unveil_done()
W.advance(5000)
expect(#W.requests == 0 and stonehearth_expanded_buildfix._unveil_rescue.falling == 1, 'G: falling at the first check: nothing')
cg.loc = P3(3, 5, 3)
W.advance(15000)
expect(#W.requests == 1, 'G: landed on the roof: rescued at the second check (got ' .. #W.requests .. ')')

-- H ------------------------------------------------------------------------------------------------------------------
world()
W.box(0, 0, 0, 59, 2, 59)
W.citizen(1, P3(30, 3, 30))
W.building(P3(0, 0, 0), P3(60, 3, 60)):_unveil_done()
W.advance(25000)
expect(#W.requests == 0 and stonehearth_expanded_buildfix._unveil_rescue.too_big >= 1, 'H: a roof over 2048 spots: no request')

-- I ------------------------------------------------------------------------------------------------------------------
world(); flat(W)
local ci = W.citizen(1, P3(3, 5, 1))
W.building(FMIN, FMAX):_unveil_done()
W.advance(5000)
expect(rescues()[1] ~= nil, 'I: rescued')
W.now = 86401; W.advance(10000)
expect(rescues()[1] == nil and has('released the ladder of 1 (timeout)'), 'I: released after a game day')
world(); flat(W)
W.citizen(1, P3(3, 5, 1))
W.building(FMIN, FMAX):_unveil_done()
W.advance(5000)
local b = W.builders[P3(3, 0, -1):key_value()]
if b then b:remove_user_extension('player_1') end
W.advance(10000)
expect(rescues()[1] == nil and has('the player removed the rescue ladder of 1'), 'I: the player removing it is respected')

-- J ------------------------------------------------------------------------------------------------------------------
world(); flat(W)
W.citizen(1, P3(3, 5, 1))
W.building(FMIN, FMAX, true):_unveil_done()
W.advance(25000)
expect(W.job_destroyed and W.async[1] == 'stonehearth:build2:building_complete', 'J: stock _unveil_done still ran')
expect(has('unveil_rescue: could not read the finished building') and #W.requests == 0, 'J: logged, no check')

-- K: random buildings against a re-typed reference -----------------------------------------------------------------
local DIRS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
local function reference(Wd, start, bx, fb)
   local function key(x, y, z) return x .. ',' .. y .. ',' .. z end
   local seen, order, tried = { [key(start.x, start.y, start.z)] = true }, { start }, {}
   local qi = 1
   while order[qi] do
      local c = order[qi]
      for _, d in ipairs(DIRS) do
         for _, l in ipairs({ 0, 1, -1 }) do
            local p = P3(c.x + d[1], c.y + l, c.z + d[2])
            tried[#tried + 1] = p
            if Wd.standable(p) then
               if not seen[key(p.x, p.y, p.z)] then
                  if p.x < bx.min.x or p.x >= bx.max.x or p.y < bx.min.y or p.y >= bx.max.y or p.z < bx.min.z or p.z >= bx.max.z then return nil end
                  seen[key(p.x, p.y, p.z)] = true
                  order[#order + 1] = p
               end
               break
            end
         end
      end
      qi = qi + 1
   end
   if #order > 2048 then return nil end
   for _, p in ipairs(tried) do
      local top = Wd.ladders[p.x .. ',0,' .. p.z]
      if top and p.y <= top then return nil end
   end
   for _, s in ipairs(order) do
      for _, d in ipairs(DIRS) do
         local to = P3(s.x + d[1], s.y - 1, s.z + d[2])
         if to.y >= 0 and not Wd.is_solid(to) and not Wd.is_solid(P3(to.x, s.y, to.z)) then
            local base = Wd.ladder_base(to)
            if base and to.y - base.y >= 1 and not seen[key(base.x, base.y, base.z)] and Wd.standable(base)
                  and (base.y <= fb.min.y + 1 or base.x < fb.min.x or base.x >= fb.max.x or base.z < fb.min.z or base.z >= fb.max.z) then
               return to, seen
            end
         end
      end
   end
   return false, seen
end
math.randomseed(20261126)
local mismatches, stranded_cases, rescued_cases = 0, 0, 0
for trial = 1, 400 do
   world()
   local sx, sz, sy = math.random(4, 9), math.random(4, 9), math.random(2, 7)
   W.box(0, 0, 0, sx - 1, sy - 1, sz - 1)
   for _ = 1, math.random(0, 6) do            -- holes, steps and bumps on the roof
      local x, z = math.random(0, sx - 1), math.random(0, sz - 1)
      local v = math.random()
      if v < 0.4 then W.set(x, sy - 1, z, false) elseif v < 0.8 then W.set(x, sy, z, true) else W.box(x, sy, z, x, sy + 2, z) end
   end
   if math.random() < 0.15 then W.box(sx, 0, 1, sx + 2, sy - 2, 2) end            -- a hill or ledge against one side
   if math.random() < 0.15 then W.ladders['-1,0,' .. math.random(0, sz - 1)] = sy - 1 + math.random(-1, 1) end
   if math.random() < 0.2 then W.box(-1, sy, -1, sx, sy + 2, -1) end              -- a wall along one roof edge
   local fb = cube(P3(0, 0, 0), P3(sx, sy + 1, sz))
   local bx = fb:inflated(P3(2, 2, 2))
   local cits = {}
   for id = 1, math.random(1, 4) do
      for _ = 1, 30 do
         local p = P3(math.random(-2, sx + 1), math.random(0, sy + 2), math.random(-2, sz + 1))
         if W.standable(p) then cits[#cits + 1] = W.citizen(id, p); break end
      end
   end
   W.building(fb.min, fb.max):_unveil_done()
   W.advance(5000)
   -- reference, in citizen order, with the shared-area rule
   local want, area_of = {}, {}
   for _, c in ipairs(cits) do
      local p = c.loc
      local inside = p.x >= bx.min.x and p.x < bx.max.x and p.y >= bx.min.y and p.y < bx.max.y and p.z >= bx.min.z and p.z < bx.max.z
      if inside then
         local shared = area_of[p:key_value()]
         if shared then want[#want + 1] = shared
         else
            local to, seen = reference(W, p, bx, fb)
            if to == false or to then stranded_cases = stranded_cases + 1 end
            if to then
               want[#want + 1] = to; rescued_cases = rescued_cases + 1
               for key in pairs(seen) do area_of[key] = to end
            end
         end
      end
   end
   local ok = #want == #W.requests
   for i = 1, math.min(#want, #W.requests) do if not (want[i] == W.requests[i].to) then ok = false end end
   if not ok then
      mismatches = mismatches + 1
      if mismatches <= 3 then print(string.format('K: trial %d: want %d requests, got %d', trial, #want, #W.requests)) end
   end
end
expect(mismatches == 0, 'K: random buildings: ' .. mismatches .. ' of 400 differ from the reference')
expect(stranded_cases > 20 and rescued_cases > 20, 'K: the random cases cover stranding (' .. stranded_cases .. ' stranded, ' .. rescued_cases .. ' rescued)')

print(string.format('unveil_rescue_test: %s (%d failures)%s', failures == 0 and 'PASS' or 'FAIL', failures,
      MUTATION and (' [mutation ' .. MUTATION .. ']') or ''))

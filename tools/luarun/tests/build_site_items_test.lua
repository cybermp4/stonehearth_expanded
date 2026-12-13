-- Offline test for stonehearth_expanded_bugfix build_site_drops + sleep_off_build_site and stonehearth_expanded_ace PATCH 108
-- pass_out_off_build_site + PATCH 109 drop_equipment_off_build_site (user request 2026-11-26: no items dropped or left
-- on an ongoing build; : exhausted citizens walk off a build site before lying down). Runs the REAL stock
-- 1.1.0.949 and Workshop ACE texts at their own lines (so the span guards are the game's): drop_carrying_now_action.lua,
-- maybe_drop_carrying_now.lua, incapacitation_component.lua:159-189 / 209-228, ai_component.lua:244-253,
-- radiant/modules/entities.lua:1007-1021, compound_action_factory.lua, sleep_when_exhausted_action.lua, ACE's
-- pass_out_when_exhausted_action.lua and ace_incapacitation_component.lua:16-38, in a block world (standable = 2 free
-- cells over a solid one; the engine's get_standable_point = up out of solid, else down to the first standable cell).
--  A. default: both bugfix fixes and both ACE patches applied (every piece of build_site_drops); each switch off,
--     no building service, a changed stock function (each piece), a changed compound: not applied / that piece left out
--  B. the site boxes: only buildings BUILDING (2) or PAUSED (3) with non-empty bounds; the box is the bounds grown by 2
--  C. drop_carrying_now: on a site the item ends at the nearest spot outside the box (on the ground); off any site where
--     stock puts it; a carried creature where stock puts it; no spot outside (walled round): where stock puts it, counted;
--     the putdown effect and everything else as stock
--  D. maybe_drop_carrying_now: the wrong material on a site is placed outside; the right one is not dropped (as stock)
--  E. incapacitation: carried item and backpack items on a site placed outside; equipment (stock function) the same,
--     the job's equipment equipped again as stock; off a site all as stock
--  F. drop_carrying_nearby (town suspend / helping another town): placed outside
--  G. ACE's _drop_equipment (PATCH 109): placed outside; switched off: where ACE drops it
--  H. the sleep step: stock and ACE compounds get it between the wait and the posture; an entity given the stock (or
--     ACE) exhausted-sleep action gets the step's action once; the step walks a citizen on a site to the spot outside
--     when the topology connects it, else does nothing (counted); off a site nothing; one walk per exhaustion (1.1): a
--     walk that fails, is given up (no move for NO_PATH, or still for STILL after moving: pathfinder time, 4x = 4 x the
--     game time; the AI aborted, counted) or stopped: the runs within FORGET lie down there; one that arrives is
--     forgotten; the watchdog ends with the run or the stop; ACE's apply before the bugfix's: the hook is installed once
--     and both compounds get the step
--  I. 500 random drops on random sites: the item ends where stock puts it unless that is inside a box; then at the spot
--     a re-typed reference picks (nearest outside column ring, standable, not in any box), or where stock put it if none
-- Usage: luarun.exe <lua dll> build_site_items_test.lua <stock stonehearth dir> <radiant dir> <ACE dir>
--          <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> [mutation]
--   mutations (each must FAIL): no_status_filter, no_grow, no_relocate_run, creature_moved, no_backpack, no_insert,
--   no_once, no_connected, no_outside_check, ace_no_relocate, no_equipment, walk_again, no_walk_limit, forget_at_start
local K, R, A, BF_PATH, EA_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. p); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BF_SRC, EA_SRC = read(BF_PATH), read(EA_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local MUT = {
   no_status_filter = { 'bf', "      if st == statuses.BUILDING or st == statuses.PAUSED then\n", "      if st ~= nil then\n" },
   no_grow = { 'bf', "local SITE = { grow = 2, tries = 96 }", "local SITE = { grow = 0, tries = 96 }" },
   no_relocate_run = { 'bf', "         if carried and carried_by(entity) ~= carried then\n            relocate_off_site(carried)\n         end\n", "" },
   creature_moved = { 'bf', "   if not item or not item:is_valid() or item:get_component('stonehearth:ai') then", "   if not item or not item:is_valid() then" },
   no_backpack = { 'bf', "         for _, item in ipairs(held) do relocate_off_site(item) end\n         return r\n      end\n      pieces[#pieces + 1] = 'incapacitation carried + backpack'", "         return r\n      end\n      pieces[#pieces + 1] = 'incapacitation carried + backpack'" },
   no_insert = { 'bf', "   table.insert(seq, 2, stonehearth.ai:create_activity('stonehearth:stonehearth_expanded_leave_build_site', {}))\n", "" },
   no_once = { 'bf', "      if LEAVE_SITE.uris[uri] and not rawget(self, '_stonehearth_expanded_leave_site') then", "      if LEAVE_SITE.uris[uri] then" },
   no_connected = { 'bf', "            if s and _radiant.sim.topology.are_strictly_connected(here, s, 0) then", "            if s then" },
   no_outside_check = { 'bf', "      if ok and s and s.y < b.y1 and radiant.terrain.is_standable(entity, s) and not site_at(s, boxes) then", "      if ok and s and s.y < b.y1 and radiant.terrain.is_standable(entity, s) then" },
   ace_no_relocate = { 'ea', "      for _, item in ipairs(held) do site.relocate(item) end\n", "" },
   no_equipment = { 'bf', "         local r = stock_equip(self, ...)\n         for _, item in ipairs(held) do relocate_off_site(item) end\n", "         local r = stock_equip(self, ...)\n" },
   walk_again = { 'bf', "      if LEAVE_SITE.walked_recently(eid, now) then\n", "      if false then\n" },
   no_walk_limit = { 'bf', "         pcall(ai.abort, ai, 'stonehearth_expanded: no way off the build site; lying down here')\n", "" },
   forget_at_start = { 'bf', "         LEAVE_SITE.remember(entity:get_id(), now)   -- FORGET from the give-up (a long walk may outlast it)\n", "" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   if m[1] == 'bf' then BF_SRC, n = BF_SRC:gsub(m[2]:gsub('%p', '%%%0'), (m[3]:gsub('%%', '%%%%')))
   else EA_SRC, n = EA_SRC:gsub(m[2]:gsub('%p', '%%%0'), (m[3]:gsub('%%', '%%%%'))) end
   assert(n == 1, 'mutation did not apply: ' .. MUTATION .. ' (' .. n .. ')')
end

local failures = 0
local function expect(c, what) if not c then failures = failures + 1; print('FAIL: ' .. what) end end

-- Point3 (radiant's: fields x y z, unit_z / unit_y, + - unary - and * number, to_closest_int, key_value)
local PM = {}
local P3
PM.__index = { key_value = function(p) return p.x .. ',' .. p.y .. ',' .. p.z end,
               to_closest_int = function(p) return P3(math.floor(p.x + 0.5), math.floor(p.y + 0.5), math.floor(p.z + 0.5)) end }
PM.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
PM.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
PM.__unm = function(a) return P3(-a.x, -a.y, -a.z) end
PM.__mul = function(a, b) if type(a) == 'number' then a, b = b, a end return P3(a.x * b, a.y * b, a.z * b) end
PM.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
PM.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
P3 = function(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
local Point3 = setmetatable({ unit_z = P3(0, 0, 1), unit_y = P3(0, 1, 0), zero = P3(0, 0, 0) }, { __call = function(_, x, y, z) return P3(x, y, z) end })
local function cube(x0, y0, z0, x1, y1, z1) return { min = P3(x0, y0, z0), max = P3(x1, y1, z1) } end

local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end

-- a stock / ACE function at its own lines, from a file, in a chunk named after it (header: the line-1 local)
local function at_lines(path, chunkname, header, spans, extra_line)
   local lines = {}
   for l in (read(path) .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = l end
   local out = { header }
   local last = 0
   for _, s in ipairs(spans) do if s[2] > last then last = s[2] end end
   for i = 2, last do out[i] = '' end
   for _, s in ipairs(spans) do for i = s[1], s[2] do out[i] = lines[i] end end
   if extra_line then table.insert(out, extra_line, '   local _ = nil') end
   out[#out + 1] = 'return ' .. header:match('^local (%w+)')
   return assert(loadstring(table.concat(out, '\n'), '@' .. chunkname))()
end

local W
local function world(opts)
   opts = opts or {}
   W = { solid = {}, log = {}, intervals = {}, cfg = opts.cfg or {}, buildings = {}, trace = {}, executed = {}, connected = true, next_id = 0,
         custom_added = {} }
   local function k(x, y, z) return x .. ',' .. y .. ',' .. z end
   function W.set(x, y, z, v) W.solid[k(x, y, z)] = v and true or nil end
   function W.box(x0, y0, z0, x1, y1, z1, v) for x = x0, x1 do for y = y0, y1 do for z = z0, z1 do W.set(x, y, z, v ~= false) end end end end
   function W.is_solid(p) return p.y < 0 or W.solid[k(p.x, p.y, p.z)] == true end
   function W.standable(p) return not W.is_solid(p) and not W.is_solid(P3(p.x, p.y + 1, p.z)) and W.is_solid(P3(p.x, p.y - 1, p.z)) end
   function W.get_standable_point(p)
      local c = P3(p.x, p.y, p.z)
      if W.is_solid(c) or W.is_solid(P3(c.x, c.y + 1, c.z)) then
         for _ = 1, 64 do c = P3(c.x, c.y + 1, c.z); if W.standable(c) then return c end end
         return p
      end
      for _ = 1, 64 do if W.standable(c) then return c end c = P3(c.x, c.y - 1, c.z) end
      return p
   end
   function W.entity(kind, loc)
      W.next_id = W.next_id + 1
      local e = { id = W.next_id, kind = kind, loc = loc, valid = true, comps = {} }
      function e:get_id() return self.id end
      function e:is_valid() return self.valid end
      function e:get_component(n) return self.comps[n] end
      function e:add_component(n)
         if n == 'mob' then return { get_facing = function() return e.facing or 0 end, get_world_grid_location = function() return e.loc end } end
         self.comps[n] = self.comps[n] or {}
         return self.comps[n]
      end
      setmetatable(e, { __tostring = function() return kind .. e.id end })
      return e
   end
   function W.building(status, b)
      local ent = W.entity('building', nil)
      ent.comps['stonehearth:build2:building'] = { get_building_status = function() return status end, get_bounds = function() return b end }
      W.buildings[#W.buildings + 1] = ent
      return ent
   end
   _G._physics = { is_standable = function(_, e, p) return W.standable(p) end, get_standable_point = function(_, e, p) return W.get_standable_point(p) end }
   _G.class = class
   _G._radiant = { csg = { Point3 = Point3 }, sim = { topology = { are_strictly_connected = function(a, b, g) W.topo_calls = (W.topo_calls or 0) + 1; return W.connected end } },
                   om = { Entity = {} }, math = { get_default_rng = function() return { get_int = function(_, a) return a end, get_real = function(_, a) return a end } end } }
   local function place(e, p) e.loc = p; W.trace[#W.trace + 1] = 'place ' .. tostring(e) .. ' ' .. tostring(p) end
   _G.radiant = {
      class = class,
      log = { create_logger = function() local lg = {}; local f = function() return lg end; for _, n in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'set_entity' }) do lg[n] = f end; return lg end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = function() end },
      util = { get_global_config = function(key, d)
                  local short = key:gsub('^mods%.stonehearth_expanded_bugfix%.', ''):gsub('^mods%.stonehearth%.', '')
                  local v = W.cfg[short]; if v == nil then return d end return v end,
               is_number = function(v) return type(v) == 'number' end },
      events = { listen = function(o, ev, a, b)
                    if ev == 'radiant:required_loaded' then W.bf_required_loaded = function() b(a) end end
                    if ev == 'stonehearth_ace:server:required_loaded' then W.ea_required_loaded = function() (b or a)(a) end end
                    return { destroy = function() end } end,
                 listen_once = function() return { destroy = function() end } end, trigger_async = function() end, trigger = function() end },
      get_realtime = function() return 0 end,
      math = { round = function(v) return math.floor(v + 0.5) end,
               rotate_about_y_axis = function(v, deg)
                  local d = deg % 360
                  if d == 0 then return v elseif d == 90 then return P3(v.z, v.y, -v.x) elseif d == 180 then return P3(-v.x, v.y, -v.z) else return P3(-v.z, v.y, v.x) end
               end },
      entities = {
         get_world_grid_location = function(e) return e.loc end,
         get_carrying = function(e) return e.carrying end,
         is_carrying = function(e) return e.carrying ~= nil end,
         remove_carrying = function(e) local c = e.carrying; e.carrying = nil; return c end,
         drop_carrying_on_ground = function(e, p) local c = e.carrying; e.carrying = nil; if c then place(c, p) end end,
         turn_to_face = function() end,
         get_entity_data = function() return nil end,
         is_material = function(item, m) return item.material == m end,
         set_player_id = function() end,
         get_player_id = function() return 'player_1' end,
         add_buff = function() end, has_buff = function() return false end,
      },
      terrain = { is_standable = function(e, p) if p == nil then p = e end return W.standable(p) end,
                  place_entity_at_exact_location = function(e, p) place(e, p) end,
                  find_placement_point = function(p) return P3(p.x + 1, p.y, p.z) end },
      gamestate = { set_timer = function() return { destroy = function() end } end, set_interval = function() return { destroy = function() end } end, now = function() return 0 end },
      set_realtime_timer = function() return { destroy = function() end } end,
      effects = { run_effect = function() return { set_finished_cb = function() end, stop = function() end } end },
      mods = { load_script = function(p) local v = W.scripts[p]; if v == nil then error('not stubbed ' .. p) end return v end,
               require = function(p) return W.modules[p] end },
   }
   local function map(list) return { each = function() local i = 0; return function() i = i + 1; local v = list[i]; if v then return v.id or i, v end end end } end
   _G.stonehearth = {
      constants = { building = { building_status = { NONE = 0, PLANNING = 1, BUILDING = 2, PAUSED = 3, FINISHED = 4 } },
                    sleep = { MIN_SLEEPINESS_TO_SLEEP_ON_GROUND = 30, MAX_SLEEPINESS = 100 },
                    construction = { NO_MATERIAL = 'none' }, effects = {}, effect_times = {} },
      building = (not opts.no_building) and { get_buildings = function() return map(W.buildings) end } or nil,
      ai = { create_activity = function(_, name, args) return { name = name, args = args or {} } end,
             reconsider_entity = function() end },
      town = { get_town = function() return { get_landing_location = function() return P3(0, 0, 0) end } end },
      calendar = { parse_duration = function() return 1000 end, get_elapsed_time = function() return W.now or 0 end, debug_game_seconds_to_realtime = function(_, s) return s end,
                   set_interval = function(_, name, d, fn) local h = { fn = fn, name = name }; h.destroy = function() h.dead = true end; W.intervals[#W.intervals + 1] = h; return h end },
      combat = {},
   }
   -- the compound factory (stock) and the two exhausted-sleep compounds (stock, ACE)
   local Factory = assert(loadstring(read(K .. '/services/server/ai/compound_action_factory.lua'), '@stonehearth/services/server/ai/compound_action_factory.lua'))()
   stonehearth.ai.create_compound_action = function(_, cls) return Factory(cls) end
   local sleep_src = read(K .. '/ai/actions/sleeping/sleep_when_exhausted_action.lua')
   if opts.changed_sleep then sleep_src = sleep_src:gsub("posture = 'stonehearth:sleeping'", "posture = 'stonehearth:resting'") end
   W.sleep_factory = assert(loadstring(sleep_src, '@stonehearth/ai/actions/sleeping/sleep_when_exhausted_action.lua'))()
   W.pass_out_factory = assert(loadstring(read(A .. '/ai/actions/sleeping/pass_out_when_exhausted_action.lua'), '@stonehearth_ace/ai/actions/sleeping/pass_out_when_exhausted_action.lua'))()
   -- the drop actions (stock files as they are)
   local dcn_src = read(K .. '/ai/actions/drop_carrying_now_action.lua')
   if opts.changed_dcn then dcn_src = dcn_src:gsub('function DropCarryingNow:run%(ai, entity, args%)\n', 'function DropCarryingNow:run(ai, entity, args)\n   local _ = nil\n') end
   W.DCN = assert(loadstring(dcn_src, '@stonehearth/ai/actions/drop_carrying_now_action.lua'))()
   W.MDCN = assert(loadstring(read(K .. '/ai/actions/maybe_drop_carrying_now.lua'), '@stonehearth/ai/actions/maybe_drop_carrying_now.lua'))()
   -- incapacitation (stock 159-189, 209-228) and ACE's _drop_equipment (16-38)
   W.IC = at_lines(K .. '/components/incapacitation/incapacitation_component.lua', 'stonehearth/components/incapacitation/incapacitation_component.lua',
                   'local IncapacitationComponent = {}', { { 159, 189 }, { 209, 228 } })
   W.stock_drop_equipment = W.IC._drop_equipment
   if opts.ace_incap then
      local Ace = at_lines(A .. '/monkey_patches/ace_incapacitation_component.lua', 'stonehearth_ace/monkey_patches/ace_incapacitation_component.lua',
                           'local AceIncapacitationComponent = {}', { { 16, 38 } })
      W.IC._drop_equipment = Ace._drop_equipment                       -- ACE's monkey patch (radiant.mixin)
      W.ace_drop_equipment = Ace._drop_equipment
   end
   -- ai_component add_action (244-253)
   W.AIC = at_lines(K .. '/components/ai/ai_component.lua', 'stonehearth/components/ai/ai_component.lua', 'local AIComponent = {}', { { 244, 253 } })
   W.AIC.__index = W.AIC
   function W.AIC:_add_action_internal(uri) self.actions[#self.actions + 1] = uri end
   function W.AIC:add_custom_action(ctor) self.custom[#self.custom + 1] = ctor end
   -- radiant entities.drop_carrying_nearby (1007-1021)
   local ents = at_lines(R .. '/modules/entities.lua', 'radiant/modules/entities.lua', 'local entities = radiant.entities', { { 1007, 1021 } })
   W.stock_nearby = ents.drop_carrying_nearby
   W.scripts = { ['stonehearth/ai/actions/drop_carrying_now_action.lua'] = W.DCN, ['stonehearth/ai/actions/maybe_drop_carrying_now.lua'] = W.MDCN,
                 ['stonehearth/ai/actions/sleeping/sleep_when_exhausted_action.lua'] = W.sleep_factory,
                 ['stonehearth:actions:sleep_when_exhausted'] = W.sleep_factory,
                 ['stonehearth_ace/ai/actions/sleeping/pass_out_when_exhausted_action.lua'] = W.pass_out_factory,
                 ['stonehearth_ace:actions:pass_out_when_exhausted'] = W.pass_out_factory }
   W.modules = { ['stonehearth.components.incapacitation.incapacitation_component'] = W.IC, ['stonehearth.components.ai.ai_component'] = W.AIC }
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil
   assert(loadstring(BF_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   if opts.ace then
      assert(loadstring(EA_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   end
   if opts.ace_first then W.ea_required_loaded(); W.bf_required_loaded() else W.bf_required_loaded(); if opts.ace then W.ea_required_loaded() end end
   _G.aoc = nil
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function seq_names(f) local t = {}; for _, a in ipairs(f._activity_sequence) do t[#t + 1] = a.name end return table.concat(t, ' > ') end
local function citizen(loc, carrying)
   local c = W.entity('citizen', loc)
   c.comps['stonehearth:ai'] = {}
   c.carrying = carrying
   return c
end
local function item(material) local i = W.entity('item', nil); i.material = material; return i end
local AI = { execute = function(_, name, args) W.executed[#W.executed + 1] = { name = name, args = args }; if W.on_execute then W.on_execute(name, args) end end,
            abort = function(_, msg) W.aborted = msg end, set_think_output = function() W.think = (W.think or 0) + 1 end }
local function run_dcn(c) local a = setmetatable({}, W.DCN); return a:run(AI, c, {}) end

-- a site: building bounds (0,0,0)-(6,5,6) BUILDING, a scaffold platform at y 3 along z = 0..1 (x 0..6), walls x 0..6 z 2..6
local function site_world(opts)
   world(opts)
   W.box(0, 0, 2, 6, 4, 6)              -- the building's blocks
   W.box(0, 0, 0, 6, 3, 1)              -- scaffolding under a walkway at y 4
   W.building(2, cube(0, 0, 0, 7, 5, 7))
end

-- A ------------------------------------------------------------------------------------------------------------------
world({ ace = true, ace_incap = true })
expect(has('build_site_drops: applied') and has('drop_carrying_now; maybe_drop_carrying_now; incapacitation carried + backpack; incapacitation _drop_equipment not the stock one (ACE: PATCH 109); drop_carrying_nearby'),
       'A: build_site_drops applied, every stock piece (ACE game: the equipment piece is PATCH 109) ' .. tostring(has('build_site_drops: on')))
expect(has('sleep_off_build_site: applied'), 'A: sleep_off_build_site applied')
expect(has('pass_out_off_build_site: applied') and has('drop_equipment_off_build_site: applied'), 'A: PATCH 108 + 109 applied')
world()
expect(has('incapacitation equipment;'), 'A: stock game: the stock equipment piece')
for _, case in ipairs({ { opts = { cfg = { build_site_drops = false } }, line = 'build_site_drops: NOT applied (off' },
                        { opts = { cfg = { sleep_off_build_site = false } }, line = 'sleep_off_build_site: NOT applied (off' },
                        { opts = { no_building = true }, line = 'sleep_off_build_site: NOT applied (no building service)' },
                        { opts = { changed_sleep = true }, line = 'sleep_off_build_site: NOT applied (sleep_when_exhausted\'s steps are not the stock ones' },
                        { opts = { changed_dcn = true }, line = 'drop_carrying_now not the stock one (stonehearth/ai/actions/drop_carrying_now_action.lua:35-62)' },
                        { opts = { ace = true, cfg = { stonehearth_expanded_pass_out_off_build_site = 0 } }, line = 'pass_out_off_build_site: NOT applied (off' },
                        { opts = { ace = true, cfg = { stonehearth_expanded_drop_equipment_off_build_site = 0 }, ace_incap = true }, line = 'drop_equipment_off_build_site: NOT applied (off' },
                        { opts = { ace = true }, line = 'drop_equipment_off_build_site: NOT applied (IncapacitationComponent._drop_equipment is not ACE' } }) do
   world(case.opts)
   expect(has(case.line), 'A: ' .. case.line)
end
world({ other_mod = true })
expect(has('build_site_drops: applied') and has('sleep_off_build_site: applied'), 'A: the other mod installed: both applied (the other mod has no fix of these bugs)')
world({ cfg = { sleep_off_build_site = false } })
expect(#W.sleep_factory._activity_sequence == 3, 'A: sleep off: the stock compound keeps its 3 steps')
world({ changed_dcn = true })
local h = has('build_site_drops: on')
expect(h and h:find('maybe_drop_carrying_now', 1, true), 'A: a changed piece leaves only that piece out')

-- B ------------------------------------------------------------------------------------------------------------------
world()
for st = 0, 4 do W.building(st, cube(st * 20, 0, 0, st * 20 + 5, 4, 5)) end
W.building(2, cube(200, 0, 0, 200, 0, 0))   -- empty bounds
local boxes = stonehearth_expanded_bugfix._site.boxes()
expect(#boxes == 2, 'B: only BUILDING and PAUSED buildings with bounds are sites (got ' .. #boxes .. ')')
if boxes[1] then expect(boxes[1].x0 == 38 and boxes[1].x1 == 47 and boxes[1].y0 == -2 and boxes[1].y1 == 6 and boxes[1].floor_y == 0, 'B: box = bounds grown by 2') end

-- C ------------------------------------------------------------------------------------------------------------------
site_world()
local it = item('wood')
local c = citizen(P3(3, 4, 1), it)            -- on the walkway; stock drops in front (3,4,0)
run_dcn(c)
expect(it.loc == P3(3, 0, -3), 'C: on a site: the item at the nearest spot outside the box (3,0,-3), got ' .. tostring(it.loc))
expect(W.executed[1] and W.executed[1].name == 'stonehearth:run_putdown_effect' and W.executed[1].args.location == P3(3, 4, 0), 'C: the putdown effect as stock')
expect(stonehearth_expanded_bugfix._site_drops.moved == 1, 'C: counted')
site_world()
it = item('wood'); c = citizen(P3(3, 0, -5), it)
run_dcn(c)
expect(it.loc == P3(3, 0, -6), 'C: off any site: where stock drops it, got ' .. tostring(it.loc))
site_world()
local pet = item('none'); pet.comps['stonehearth:ai'] = {}
c = citizen(P3(3, 4, 1), pet)
run_dcn(c)
expect(pet.loc == P3(3, 4, 0), 'C: a carried creature: where stock drops it, got ' .. tostring(pet.loc))
site_world()
W.box(-4, 0, -4, 10, 12, -4); W.box(-4, 0, 10, 10, 12, 10); W.box(-4, 0, -3, -4, 12, 9); W.box(10, 0, -3, 10, 12, 9)   -- a high wall round
W.box(-3, 0, -3, 9, 7, -3); W.box(-3, 0, 9, 9, 7, 9); W.box(-3, 0, -2, -3, 7, 8); W.box(9, 0, -2, 9, 7, 8)              -- the ring itself filled
it = item('wood'); c = citizen(P3(3, 4, 1), it)
run_dcn(c)
expect(it.loc == P3(3, 4, 0) and stonehearth_expanded_bugfix._site_drops.no_spot == 1, 'C: no spot outside: where stock drops it, counted; got ' .. tostring(it.loc))

-- D ------------------------------------------------------------------------------------------------------------------
site_world()
it = item('stone'); c = citizen(P3(3, 4, 1), it)
local m = setmetatable({}, W.MDCN)
local ai_m = setmetatable({ CURRENT = { carrying = it } }, { __index = AI })
m:start_thinking(ai_m, c, { material = 'wood' }); m:run(ai_m, c, { material = 'wood' })
expect(it.loc == P3(3, 0, -3), 'D: the wrong material on a site placed outside, got ' .. tostring(it.loc))
site_world()
it = item('wood'); c = citizen(P3(3, 4, 1), it)
m = setmetatable({}, W.MDCN)
ai_m = setmetatable({ CURRENT = { carrying = it } }, { __index = AI })
m:start_thinking(ai_m, c, { material = 'wood' }); m:run(ai_m, c, { material = 'wood' })
expect(c.carrying == it and it.loc == nil, 'D: the right material: not dropped (stock)')

-- E ------------------------------------------------------------------------------------------------------------------
local function incap_citizen(loc, carrying, backpack, equipment, job_equipment)
   local cz = citizen(loc, carrying)
   cz.comps['stonehearth:storage'] = {
      get_items = function() local t = {}; for i, x in ipairs(backpack) do t[x.id] = x end return t end,
      drop_all = function() local out = {}; for i, x in ipairs(backpack) do x.loc = P3(loc.x, loc.y, loc.z); out[#out + 1] = x end; backpack = {}; return out end }
   local equipped = {}
   cz.comps['stonehearth:equipment'] = {
      get_all_dropable_items = function() local t = {}; for _, x in ipairs(equipment) do t[x.id] = x end return t end,
      unequip_item = function(_, x) end,
      drop_item = function(_, x) x.loc = P3(loc.x, loc.y, loc.z) end,
      equip_item = function(_, x) equipped[#equipped + 1] = x end }
   cz.comps['stonehearth:job'] = { get_job_data = function() return { equipment = job_equipment or {} } end,
                                   _equip_equipment = function() equipped[#equipped + 1] = 'ace job equipment' end,
                                   get_current_talisman_uri = function() return 't' end }
   cz.equipped = equipped
   return cz
end
site_world()
local carried, b1, b2 = item('a'), item('b'), item('c')
local cz = incap_citizen(P3(3, 4, 1), carried, { b1, b2 }, {})
local ic = setmetatable({ _entity = cz }, { __index = W.IC })
ic:_drop_carried()
expect(carried.loc and b1.loc and b2.loc and carried.loc.z < -2 and b1.loc.z < -2 and b2.loc.z < -2,
       'E: carried + backpack placed outside: ' .. tostring(carried.loc) .. ' ' .. tostring(b1.loc) .. ' ' .. tostring(b2.loc))
site_world()
local sword = item('sword')
cz = incap_citizen(P3(3, 4, 1), nil, {}, { sword }, { 'job:hat' })
ic = setmetatable({ _entity = cz }, { __index = W.IC })
ic:_drop_equipment()
expect(sword.loc == P3(3, 0, -3) and cz.equipped[1] == 'job:hat', 'E: equipment placed outside, job equipment as stock: ' .. tostring(sword.loc))
site_world()
carried = item('a'); cz = incap_citizen(P3(3, 0, -5), carried, {}, {})
ic = setmetatable({ _entity = cz }, { __index = W.IC })
ic:_drop_carried()
expect(carried.loc == P3(3, 0, -5), 'E: off a site as stock')

-- F ------------------------------------------------------------------------------------------------------------------
site_world()
it = item('wood'); c = citizen(P3(3, 4, 1), it)
radiant.entities.drop_carrying_nearby(c)
expect(it.loc and it.loc.z < -2, 'F: drop_carrying_nearby on a site placed outside: ' .. tostring(it.loc))

-- G ------------------------------------------------------------------------------------------------------------------
site_world({ ace = true, ace_incap = true })
sword = item('sword'); cz = incap_citizen(P3(3, 4, 1), nil, {}, { sword })
ic = setmetatable({ _entity = cz }, { __index = W.IC })
ic:_drop_equipment()
expect(sword.loc == P3(3, 0, -3) and cz.equipped[1] == 'ace job equipment', 'G: ACE _drop_equipment: placed outside, ACE re-equips: ' .. tostring(sword.loc))
site_world({ ace = true, ace_incap = true, cfg = { stonehearth_expanded_drop_equipment_off_build_site = 0 } })
sword = item('sword'); cz = incap_citizen(P3(3, 4, 1), nil, {}, { sword })
ic = setmetatable({ _entity = cz }, { __index = W.IC })
ic:_drop_equipment()
expect(sword.loc == P3(3, 4, 1), 'G: switched off: where ACE drops it')

-- H ------------------------------------------------------------------------------------------------------------------
site_world({ ace = true })
expect(seq_names(W.sleep_factory) == 'stonehearth:wait_for_expendable_resource_above > stonehearth:stonehearth_expanded_leave_build_site > stonehearth:set_posture > stonehearth:sleep_exhausted',
       'H: stock compound: ' .. seq_names(W.sleep_factory))
expect(seq_names(W.pass_out_factory) == 'stonehearth:wait_for_expendable_resource_above > stonehearth:stonehearth_expanded_leave_build_site > stonehearth:set_posture > stonehearth:pass_out_exhausted',
       'H: ACE compound: ' .. seq_names(W.pass_out_factory))
local function aic() local refs = {}; return setmetatable({ actions = {}, custom = {}, _log = radiant.log.create_logger(),
   _ref_counts = { add_ref = function(_, u) refs[u] = (refs[u] or 0) + 1; return refs[u] end } }, W.AIC) end
local x = aic()
x:add_action('stonehearth:actions:sleep_when_exhausted'); x:add_action('stonehearth:actions:sleep_when_exhausted'); x:add_action('stonehearth_ace:actions:pass_out_when_exhausted')
expect(#x.custom == 1 and x.custom[1] == stonehearth_expanded_bugfix._leave_site.action, 'H: the step\'s action given once (got ' .. #x.custom .. ')')
local y = aic(); y:add_action('stonehearth:actions:run_sleep_effect')
expect(#y.custom == 0 and y.actions[1] == 'stonehearth:actions:run_sleep_effect', 'H: other actions: as stock')
local z = aic(); z:add_action('stonehearth_ace:actions:pass_out_when_exhausted')
expect(#z.custom == 1, 'H: an entity with ACE\'s pass-out only gets the step too')
local Leave = stonehearth_expanded_bugfix._leave_site.action
local step = setmetatable({}, Leave)
c = citizen(P3(3, 4, 1)); W.executed = {}; W.connected = true
step:start_thinking(AI, c, {}); step:run(AI, c, {})
expect(W.executed[1] and W.executed[1].name == 'stonehearth:goto_location' and W.executed[1].args.location == P3(3, 0, -3),
       'H: on a site, connected: walks to the spot outside first')
W.executed = {}; W.connected = false
step:run(AI, c, {})
expect(#W.executed == 0 and stonehearth_expanded_bugfix._leave_site.stayed == 1, 'H: not connected: lies down there (counted)')
W.executed = {}; W.connected = true
c.loc = P3(3, 0, -5)
step:run(AI, c, {})
expect(#W.executed == 0, 'H: off a site: nothing')
-- one walk per exhaustion (1.1, player report 2026-12-10 / GitHub issue #12: a walk with no way off failed or waited for a
-- path forever, again and again; the citizen never lay down). Durations here: 1000 game seconds each (the mock calendar).
local LS = stonehearth_expanded_bugfix._leave_site
local function live() local n = 0; for _, h in ipairs(W.intervals) do if not h.dead then n = n + 1 end end return n end
local function fire(n, dt, move)
   for k = 1, n do
      W.now = (W.now or 0) + dt
      if move then c.loc = c.loc + P3(0, 0, -1) end   -- (one block per check, still on the site's box at first)
      for _, h in ipairs(W.intervals) do if not h.dead then h.fn() end end
      if W.aborted then return k end
   end
   return nil
end
local function walk(on_execute)
   W.executed, W.aborted, W.on_execute = {}, nil, on_execute
   local okr, err = pcall(step.run, step, AI, c, {})
   if step.stop then step:stop(AI, c, {}) end   -- (the engine stops an action after its run)
   W.on_execute = nil
   return okr, err
end
c = citizen(P3(3, 4, 1)); W.connected = true; W.now = 0; W.intervals = {}
local w0, g0, a0 = LS.walked, LS.gave_up, LS.again
-- the walk fails (the engine raises out of execute): the next run lies down there, until FORGET has passed
local okr = walk(function() error('the walk failed', 0) end)
expect(not okr and #W.executed == 1 and LS.walked == w0 + 1 and live() == 0, 'H: a walk that fails: walked once, watchdog ended')
W.now = 500
okr = walk()
expect(okr and #W.executed == 0 and LS.again == a0 + 1, 'H: a walk that failed: the next run lies down where it stands')
W.now = 999
okr = walk()
expect(okr and #W.executed == 0 and LS.again == a0 + 2, 'H: within FORGET: lies down where it stands again')
W.now = 1000
okr = walk()
expect(okr and #W.executed == 1 and LS.walked == w0 + 2 and live() == 0, 'H: after FORGET: walks again; it arrives, watchdog ended')
okr = walk()
expect(okr and #W.executed == 1 and LS.walked == w0 + 3, 'H: a walk that arrived is forgotten: the next exhaustion walks')
-- no path: the citizen does not move for NO_PATH of pathfinder time -> the AI aborted; then it lies down there
W.now = 5000
local at
okr = walk(function() at = fire(30, 100, false); if W.aborted then error('aborted', 0) end end)
expect(not okr and at == 10 and W.aborted and W.aborted:find('no way off the build site', 1, true) and LS.gave_up == g0 + 1 and live() == 0,
       'H: no path: aborted after NO_PATH (' .. tostring(at) .. ' checks), counted, watchdog ended')
W.now = W.now + 10
okr = walk()
expect(okr and #W.executed == 0 and LS.again == a0 + 3, 'H: no path: the next run lies down where it stands')
-- walking: no abort while it moves; it arrives
W.now = W.now + 2000; c.loc = P3(3, 4, 1)
okr = walk(function() at = fire(30, 100, true) end)
expect(okr and at == nil and LS.gave_up == g0 + 1 and live() == 0 and LS.tried[c:get_id()] == nil, 'H: walking: no abort; arrived, forgotten')
-- moved, then stands still for STILL: aborted
W.now = W.now + 2000; c.loc = P3(3, 4, 1)
okr = walk(function() fire(3, 100, true); at = fire(30, 100, false); if W.aborted then error('aborted', 0) end end)
expect(not okr and at == 10 and LS.gave_up == g0 + 2, 'H: moved, then still: aborted after STILL (' .. tostring(at) .. ')')
-- at 4x: pathfinder time (game time / 4): NO_PATH takes 4 x the game time
stonehearth.game_speed = { get_game_speed = function() return 4 end }
W.now = W.now + 2000; c.loc = P3(3, 4, 1)
okr = walk(function() at = fire(60, 100, false); if W.aborted then error('aborted', 0) end end)
expect(not okr and at == 40 and LS.gave_up == g0 + 3, 'H: 4x: aborted after 4 x NO_PATH of game time (' .. tostring(at) .. ')')
stonehearth.game_speed = nil
-- the action's stop ends the watchdog (the engine stops the run on its own: a fight, a higher priority)
W.now = W.now + 2000; c.loc = P3(3, 4, 1)
okr = walk(function() if step.stop then step:stop(AI, c, {}) end; at = fire(30, 100, false) end)
expect(at == nil and live() == 0 and LS.gave_up == g0 + 3, 'H: stopped from outside: watchdog ended, no abort')
site_world({ ace = true, ace_first = true })
expect(has('pass_out_off_build_site: applied') and has('sleep_off_build_site: applied'), 'H: ACE applies first: both applied')
x = aic(); x:add_action('stonehearth:actions:sleep_when_exhausted')
expect(#x.custom == 1, 'H: ACE first: the hook installed once')
expect(#W.sleep_factory._activity_sequence == 4 and #W.pass_out_factory._activity_sequence == 4, 'H: ACE first: both compounds have the step')

-- I: random drops against a re-typed reference -----------------------------------------------------------------------
local function ref_spot(Wd, b, p, all)
   local cands = {}
   for xx = b.x0 - 1, b.x1 do cands[#cands + 1] = { x = xx, z = b.z0 - 1 }; cands[#cands + 1] = { x = xx, z = b.z1 } end
   for zz = b.z0, b.z1 - 1 do cands[#cands + 1] = { x = b.x0 - 1, z = zz }; cands[#cands + 1] = { x = b.x1, z = zz } end
   for _, cc in ipairs(cands) do cc.d = math.abs(cc.x - p.x) + math.abs(cc.z - p.z) end
   table.sort(cands, function(u, v) if u.d ~= v.d then return u.d < v.d end if u.x ~= v.x then return u.x < v.x end return u.z < v.z end)
   for i = 1, math.min(#cands, 96) do
      local s = Wd.get_standable_point(P3(cands[i].x, b.floor_y + 1, cands[i].z))
      local inside = false
      for _, o in ipairs(all) do if s.x >= o.x0 and s.x < o.x1 and s.y >= o.y0 and s.y < o.y1 and s.z >= o.z0 and s.z < o.z1 then inside = true end end
      if s.y < b.y1 and Wd.standable(s) and not inside then return s end
   end
   return nil
end
math.randomseed(1126)
local diff, moved_cases = 0, 0
for trial = 1, 500 do
   world()
   local nsites = math.random(1, 3)
   local all = {}
   for s = 1, nsites do
      local bx, bz, w, d, hgt = math.random(-10, 10) * 2, math.random(-10, 10) * 2, math.random(3, 8), math.random(3, 8), math.random(2, 6)
      local st = ({ 2, 3, 4, 1 })[math.random(1, 4)]
      W.box(bx, 0, bz, bx + w - 1, hgt - 1, bz + d - 1)
      W.building(st, cube(bx, 0, bz, bx + w, hgt, bz + d))
      if st == 2 or st == 3 then all[#all + 1] = { x0 = bx - 2, y0 = -2, z0 = bz - 2, x1 = bx + w + 2, y1 = hgt + 2, z1 = bz + d + 2, floor_y = 0 } end
   end
   for _ = 1, math.random(0, 20) do W.box(math.random(-25, 35), 0, math.random(-25, 35), math.random(-25, 35), math.random(0, 6), math.random(-25, 35)) end
   local p
   local near = all[1] and math.random() < 0.7 and all[math.random(1, #all)]
   for _ = 1, 80 do
      local q
      if near then q = P3(math.random(near.x0, near.x1 - 1), math.random(0, near.y1), math.random(near.z0, near.z1 - 1))
      else q = P3(math.random(-24, 34), math.random(0, 8), math.random(-24, 34)) end
      if W.standable(q) then p = q; break end
   end
   if p then
      it = item('wood'); c = citizen(p, it); c.facing = math.random(0, 3) * 90
      -- stock's drop spot, with the same rules (front if standable, else the feet)
      local off = radiant.math.rotate_about_y_axis(P3(0, 0, -1), c.facing)
      local front = p + off
      local stock_loc = W.standable(front) and front or p
      local want = stock_loc
      for _, b in ipairs(all) do
         if stock_loc.x >= b.x0 and stock_loc.x < b.x1 and stock_loc.y >= b.y0 and stock_loc.y < b.y1 and stock_loc.z >= b.z0 and stock_loc.z < b.z1 then
            want = ref_spot(W, b, stock_loc, all) or stock_loc
            moved_cases = moved_cases + 1
            break
         end
      end
      W.executed = {}
      run_dcn(c)
      if not (it.loc == want) then
         diff = diff + 1
         if diff <= 3 then print('I: trial ' .. trial .. ': want ' .. tostring(want) .. ' got ' .. tostring(it.loc)) end
      end
   end
end
expect(diff == 0, 'I: random drops: ' .. diff .. ' differ from the reference')
expect(moved_cases > 50, 'I: the random drops cover sites (' .. moved_cases .. ')')

print(string.format('build_site_items_test: %s (%d failures)%s', failures == 0 and 'PASS' or 'FAIL', failures, MUTATION and (' [mutation ' .. MUTATION .. ']') or ''))

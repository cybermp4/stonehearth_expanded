-- Offline test for stonehearth_expanded_bugfix unreachable_storage_warning (Beta 4: on by default, a warning only, strict-
-- aware; the twin; user decision 2026-11-26: the warning only in the storage's own window). Loads the REAL
-- stonehearth_expanded_bugfix_server.lua and calls the fix directly. The fake topology follows the engine's own rules
-- (RE 2026-11-28): every cell has a colour (>= 0), -1 (its colouring is queued) or no nav subspace (nil);
--   point / point (0xB02310): a cell without a subspace -> false; a queued colour -> not strict; else colours equal;
--   point / region (0xB02F40): point / point over the region's cells, any true -> true;
--   region / region non-strict (0xB03030): a cell of the first with a subspace that is queued, or whose colour some cell
--   of the second has -> true.
-- The old entity / entity form must never be asked. Fakes: Point3 / Cube3 / Region3, population, inventory, storage
-- components (their _sv and mark_changed), destination adjacency, clocks. The window reads the field shexp_unreachable.
--  A. on (the default). Paused -> no checks. A reachable storage -> no field; a stockpile zone -> not looked at; one with
--     no standable cell next to it -> no field after one check, the field after the second; one hanging from a wall -> no
--     field (ACE's rule)
--  B. a reachable storage becomes unreachable -> the field after two checks; more checks: no more mark_changed
--  C. reachable again -> the field removed
--  D. an island storage (standable cells next to it, another colour) and 200 citizens: at most 16 engine calls per step,
--     3 per citizen; the field after every citizen said a definite no twice; one citizen that can reach it -> removed;
--     that citizen is asked first next time
--  E. picked up (out of the world), out of the inventory list: the field removed; destroyed: dropped without errors
--  F. a load: a storage saved with the field and still unreachable keeps it (no off / on flicker); reachable -> removed
--  G. nobody in the world: an island storage -> no verdict, nothing changes; a walled-in one -> warned (it needs nobody)
--  H. switched off: not applied, the fields of earlier sessions removed at the first game loop; the other mod: applied (the twin is a different fix)
--  I. no bulletin, no effect, no sound: the fix never calls them
--  J. the default (switch unset) is what defaults.json says: OFF (opt-in, user 2026-11-28)
--  K. a town that recolours (every citizen's colour queued): a walled-in storage is still warned after two checks, with
--     one engine call per check (no citizen asked); a reachable storage gets no field (no answer is no verdict)
--  L. a warned island storage while one citizen's colour is queued: the warning stays (no answer neither warns nor
--     clears), and the count restarts
--  M. the only citizen in the world is not standing in a subspace (a bed, a ladder): not asked, no verdict
--  N. no destination adjacency: the collision shape's adjacency, else the four cells around it
--  O. the engine's entity / entity form (the Beta 3 call) is never used
-- Usage: luarun.exe <lua dll> unreachable_storage_warning_test.lua <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutations (each must FAIL): no_confirm, no_clear, no_budget, ignore_saved, default_ignored (defaults.json not read), no_live_off (off leaves the fields),
--   off_waits_unpause (off does nothing while paused), nonstrict_yes (non-strict
--   "connected" taken as reachable), unknown_is_no (no answer counted as no), no_self_check (citizens not standing in a
--   subspace asked), no_blocked_fast (no region / region test: citizens asked about a walled-in storage), no_lane (a
--   storage just placed waits for the round), no_step_guard (two verdicts in one step: the lane and the round),
--   no_public_filter (a private storage checked and warned), lane_one_check (the confirming check left to the round)
local MOD_PATH, MUT = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local DEFAULTS_PATH = MOD_PATH:gsub('[^/\\]+$', 'defaults.json')
local FILE_DEFAULT = (read(DEFAULTS_PATH):match('"unreachable_storage_warning"%s*:%s*(%a+)'))
assert(FILE_DEFAULT == 'true' or FILE_DEFAULT == 'false', 'defaults.json: no unreachable_storage_warning boolean')
FILE_DEFAULT = FILE_DEFAULT == 'true'
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local function mutate(src, from, to)
   local a, b = src:find(from, 1, true)
   assert(a, 'mutation anchor not found: ' .. from)
   return src:sub(1, a - 1) .. to .. src:sub(b + 1)
end
if MUT == 'no_confirm' then
   MOD_SRC = mutate(MOD_SRC, 'CONFIRM = 2', 'CONFIRM = 1')
elseif MUT == 'no_clear' then
   MOD_SRC = mutate(MOD_SRC, "               s.scan, s.R, s.last_ok, s.bad, s.step = nil, nil, c, 0, st.steps\n               if s.warned then clear(s) end",
                             "               s.scan, s.R, s.last_ok, s.bad, s.step = nil, nil, c, 0, st.steps")
elseif MUT == 'no_budget' then
   MOD_SRC = mutate(MOD_SRC, "         if budget < USW.PER_CITIZEN then\n            return false, budget\n         end", '')
elseif MUT == 'ignore_saved' then
   MOD_SRC = mutate(MOD_SRC, 'bad = saved and USW.CONFIRM or 0, warned = saved', 'bad = 0, warned = false')
elseif MUT == 'default_ignored' then
   MOD_SRC = mutate(MOD_SRC, "local DEFAULT, default_from = usw_default()", "local DEFAULT, default_from = true, 'x'")
elseif MUT == 'no_live_off' then
   MOD_SRC = mutate(MOD_SRC, "               if usw_mark(e, false) then removed = removed + 1 end\n            end)\n         st.off_clean = true",
                             "            end)\n         st.off_clean = true")
elseif MUT == 'off_waits_unpause' then
   MOD_SRC = mutate(MOD_SRC, "      if not switched_on() then   -- (before the pause test", "      if not switched_on() and stonehearth.game_speed:get_game_speed() > 0 then   -- (")
elseif MUT == 'nonstrict_yes' then
   MOD_SRC = mutate(MOD_SRC, 'if are_strictly_connected(p, R, 0) then', 'if are_connected(p, R, 0) then')
elseif MUT == 'unknown_is_no' then
   MOD_SRC = mutate(MOD_SRC, 'if no > 0 and unknown == 0 then', 'if no + unknown > 0 then')
elseif MUT == 'no_self_check' then
   MOD_SRC = mutate(MOD_SRC, 'if not are_connected(p, Region3(Cube3(p, p + ONE)), 0) then', 'if false then')
elseif MUT == 'no_blocked_fast' then
   MOD_SRC = mutate(MOD_SRC, 'if not are_connected(R, R, 0) then', 'if false then')
elseif MUT == 'no_lane' then
   MOD_SRC = mutate(MOD_SRC, 'local budget = urgent_step(USW.CALLS_PER_STEP)', 'local budget = USW.CALLS_PER_STEP')
elseif MUT == 'no_step_guard' then
   MOD_SRC = mutate(MOD_SRC, 'if not s.scan and s.step == st.steps then', 'if false then')
elseif MUT == 'no_public_filter' then
   MOD_SRC = mutate(MOD_SRC, 'return not (list and list[u.id] == e)', 'return false')
elseif MUT == 'lane_one_check' then
   MOD_SRC = mutate(MOD_SRC, 'if s.bad > 0 and not s.warned then\n                        u.due', 'if false then\n                        u.due')
elseif MUT then
   error('unknown mutation ' .. MUT)
end

local W
local TOT = { entity = 0, forbidden = 0 }   -- run-wide (reset() clears W)
local fails, checks = 0, 0
local function ok(cond, msg)
   checks = checks + 1
   if not cond then fails = fails + 1; print('FAIL: ' .. msg) end
end

-- csg fakes ---------------------------------------------------------------------------------------------------------------
local PT, CUBE, REG = {}, {}, {}
PT.__index, REG.__index = PT, REG
local function Point3(x, y, z) return setmetatable({ x = x, y = y, z = z }, PT) end
PT.__add = function(a, b) return Point3(a.x + b.x, a.y + b.y, a.z + b.z) end
local function key(p) return p.x .. ',' .. p.y .. ',' .. p.z end
local function Cube3(a, b) return setmetatable({ min = a, max = b }, CUBE) end
local function Region3(cube)
   local r = setmetatable({ cells = {}, seen = {} }, REG)
   if cube then r:add_cube(cube) end
   return r
end
function REG:add_cube(c)
   for x = c.min.x, c.max.x - 1 do for y = c.min.y, c.max.y - 1 do for z = c.min.z, c.max.z - 1 do
      local p = Point3(x, y, z)
      if not self.seen[key(p)] then self.seen[key(p)] = true; self.cells[#self.cells + 1] = p end
   end end end
end
function REG:get_area() return #self.cells end
function REG:get_adjacent(flags)   -- ALL: the 26 neighbours of every cell, minus the region itself
   W.adjacent_flags = flags
   local out = Region3()
   for _, p in ipairs(self.cells) do
      for dx = -1, 1 do for dy = -1, 1 do for dz = -1, 1 do
         local q = Point3(p.x + dx, p.y + dy, p.z + dz)
         if not self.seen[key(q)] then out:add_cube(Cube3(q, q + Point3(1, 1, 1))) end
      end end end
   end
   return out
end
local function region_of(points)
   local r = Region3()
   for _, p in ipairs(points) do r:add_cube(Cube3(p, p + Point3(1, 1, 1))) end
   return r
end

-- topology fake: the engine's rules ---------------------------------------------------------------------------------------
local function state(p) return W.col[key(p)] end
local function pp(a, b, strict)
   local sa, sb = state(a), state(b)
   if sa == nil or sb == nil then return false end
   if sa == -1 or sb == -1 then return not strict end
   return sa == sb
end
local function is_region(x) return getmetatable(x) == REG end
local function is_point(x) return getmetatable(x) == PT end
local topology = {
   are_connected = function(a, b, g)
      W.calls = W.calls + 1
      if not (is_point(a) or is_region(a)) then TOT.entity = TOT.entity + 1; return true end   -- the Beta 3 form
      assert(g == 0, 'nav grid id 0')
      if is_region(a) and is_region(b) then
         for _, x in ipairs(a.cells) do
            local sx = state(x)
            if sx == -1 then return true end
            if sx ~= nil then for _, y in ipairs(b.cells) do if state(y) == sx then return true end end end
         end
         return false
      end
      for _, y in ipairs(is_region(b) and b.cells or { b }) do if pp(a, y, false) then return true end end
      return false
   end,
   are_strictly_connected = function(a, b, g)
      W.calls = W.calls + 1
      assert(is_point(a) and g == 0, 'strict: point first, nav grid id 0')
      for _, y in ipairs(is_region(b) and b.cells or { b }) do if pp(a, y, true) then return true end end
      return false
   end,
}

local NEXT_ID = 1000
local function entity(name, at)
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, name = name, valid = true, at = at, comps = {} }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_component(n) return self.comps[n] end
   return setmetatable(e, { __tostring = function(s) return s.name end })
end
-- a storage at `at` whose destination's adjacent cells are `adj` (world points); nil adj: no destination
local function storage(name, at, adj, saved)
   local e = entity(name, at)
   local sc = { _sv = { is_public = true }, marks = 0 }
   if saved then sc._sv.shexp_unreachable = true end
   sc.__saved_variables = { mark_changed = function() sc.marks = sc.marks + 1 end }
   e.comps['stonehearth:storage'] = sc
   if adj then
      e.comps['destination'] = { get_adjacent = function() return { get = function() return region_of(adj) end } end }
   end
   return e
end
local function field(e) return e.comps['stonehearth:storage']._sv.shexp_unreachable end
local function marks(e) return e.comps['stonehearth:storage'].marks end
local function citizen_map(list)
   return { each = function()
      local i = 0
      return function() i = i + 1; local c = list[i]; if c then return c.id, c end end
   end }
end
local function set_cells(points, colour) for _, p in ipairs(points) do W.col[key(p)] = colour end end
local function cells_around(x, y, z) return { Point3(x - 1, y, z), Point3(x + 1, y, z), Point3(x, y, z - 1), Point3(x, y, z + 1) } end

local function reset()
   -- (the switch ON for the cases that test the checks; H / J / Q / R set or clear it themselves - the default is OFF)
   W = { log = {}, cfg = { ['mods.stonehearth_expanded_bugfix.unreachable_storage_warning'] = true }, rt = 1000, speed = 1, calls = 0, entity_calls = 0, col = {}, storages = {}, citizens = {},
         loop_once = {}, forbidden = 0, defaults = { unreachable_storage_warning = FILE_DEFAULT }, listeners = {} }
   W.inv = { get_all_public_storage = function() return W.storages end }   -- one inventory object (events are listened on it)
end
reset()

local function setup_globals()
   _G.class = function() local c = {}; c.__index = c; return c end
   _G._radiant = { sim = { topology = topology },
                   csg = { Point3 = Point3, Cube3 = Cube3, Region3 = Region3, AdjacencyFlags = { ALL = 'ALL' } } }
   local function forbidden() TOT.forbidden = TOT.forbidden + 1; return setmetatable({}, { __index = function() return function(s) return s end end }) end
   _G.radiant = {
      log = { create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end,
              write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },
      util = { get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end },
      events = { listen = function(obj, ev, fn) W.listeners[#W.listeners + 1] = { obj = obj, ev = ev, fn = fn }; return { destroy = function() end } end,
                 listen_once = function() return { destroy = function() end } end,
                 trigger = function() end, trigger_async = function() end },
      mods = { require = function() error('not here') end },
      resources = { load_json = function(path, a, b)
            W.json_path = path
            if W.defaults_broken then error('cannot load ' .. tostring(path)) end
            return W.defaults
         end },
      get_realtime = function() return W.rt end,
      set_realtime_interval = function(name, ms, fn) W.interval = { name = name, ms = ms, fn = fn }; return { destroy = function() end } end,
      set_realtime_timer = function() return { destroy = function() end } end,
      on_game_loop_once = function(name, fn) W.loop_once[#W.loop_once + 1] = fn; return { destroy = function() end } end,
      effects = { run_effect = forbidden },
      audio = { play_sound = forbidden },
      entities = {
         get_world_grid_location = function(e) return e.at end,
         local_to_world = function(r, e) W.l2w = (W.l2w or 0) + 1; return r end,   -- the tests give world cells already
         get_player_color = function() return 7 end,
         get_display_name = function() return 'x' end,
         get_custom_name = function() return nil end,
      },
      terrain = { is_supported = function(loc) return not loc.hanging end },
   }
   _G.stonehearth = {
      population = { get_non_npc_populations = function()
            return { player_1 = { get_citizens = function() return citizen_map(W.citizens) end } }
         end },
      inventory = { get_inventory = function(_, pid)
            if pid ~= 'player_1' then return nil end
            return W.inv
         end },
      game_speed = { get_game_speed = function() return W.speed end },
      bulletin_board = { post_bulletin = forbidden, remove_bulletin = forbidden },
   }
end

local function load_mod()
   setup_globals()
   _G.stonehearth_expanded_bugfix = nil
   local chunk = assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))
   chunk()
   return stonehearth_expanded_bugfix
end
local function step(mod) mod._usw.step() end
-- n citizens standing at (i, 1, 100) in subspace colour `colour` (nil: not in a subspace)
local function citizens(n, colour)
   local list = {}
   for i = 1, n do
      local p = Point3(i, 1, 100)
      list[i] = entity('hearthling' .. i, p)
      W.col[key(p)] = colour
   end
   return list
end
local function log_has(pat)
   for _, l in ipairs(W.log) do if l:find(pat, 1, true) then return true end end
   return false
end
local function apply(mod)
   local why = mod._fixes.unreachable_storage_warning()
   return why
end

-- A ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(5, 1)
local adj_ok, adj_bad, adj_wall, adj_pile = cells_around(1, 1, 1), cells_around(5, 1, 1), cells_around(3, 4, 1), cells_around(8, 1, 1)
set_cells(adj_ok, 1)            -- the town's colour
set_cells(adj_wall, nil)        -- (hanging: never asked)
local s_ok = storage('small_crate', Point3(1, 1, 1), adj_ok)
local s_bad = storage('barrel', Point3(5, 1, 1), adj_bad)          -- no cell next to it has a subspace
local s_wall = storage('wall_shelf', setmetatable({ x = 3, y = 4, z = 1, hanging = true }, PT), adj_wall)
local s_pile = storage('stockpile', Point3(8, 1, 1), adj_pile)
s_pile.comps['stonehearth:stockpile'] = {}
W.storages = { [s_ok.id] = s_ok, [s_bad.id] = s_bad, [s_wall.id] = s_wall, [s_pile.id] = s_pile }
local mod = load_mod()
local why = apply(mod)
ok(why == nil, 'A: applied by default (got ' .. tostring(why) .. ')')
ok(log_has('unreachable_storage_warning: on'), 'A: "on" log line')
ok(W.interval and W.interval.ms == 2000, 'A: a 2 s real-time interval')
W.speed = 0
step(mod)
ok(W.calls == 0, 'A: paused -> no engine calls (got ' .. W.calls .. ')')
W.speed = 1
step(mod)
ok(field(s_bad) == nil, 'A: one check -> no field yet')
step(mod)
ok(field(s_bad) == true and marks(s_bad) == 1, 'A: second check -> the field, one mark_changed (marks ' .. marks(s_bad) .. ')')
ok(field(s_ok) == nil and field(s_wall) == nil and marks(s_ok) == 0 and marks(s_wall) == 0,
   'A: no field and no mark_changed on the reachable one or the wall-hung one')
ok(field(s_pile) == nil and marks(s_pile) == 0, 'A: a stockpile zone is not looked at')
ok((W.l2w or 0) > 0, 'A: the destination adjacency goes through radiant.entities.local_to_world')

-- B ---------------------------------------------------------------------------------------------------------------------
set_cells(adj_ok, nil)   -- walled in now
step(mod)
ok(field(s_ok) == nil, 'B: one check -> nothing yet')
step(mod)
ok(field(s_ok) == true, 'B: second check -> the field')
for _ = 1, 5 do step(mod) end
ok(marks(s_ok) == 1 and marks(s_bad) == 1, 'B: more checks -> no more mark_changed (marks ' .. marks(s_ok) .. ', ' .. marks(s_bad) .. ')')

-- C ---------------------------------------------------------------------------------------------------------------------
set_cells(adj_ok, 1)
step(mod)
ok(field(s_ok) == nil and marks(s_ok) == 2, 'C: reachable again -> the field removed')
set_cells(adj_bad, 1)
step(mod)
ok(field(s_bad) == nil, 'C: the other one reachable -> removed')

-- D ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(200, 1)
local adj_d = cells_around(2, 1, 1)
set_cells(adj_d, 2)   -- standable, but another subspace (an island)
local s_d = storage('barrel', Point3(2, 1, 1), adj_d)
W.storages = { [s_d.id] = s_d }
mod = load_mod()
apply(mod)
local per_step = 0
for _ = 1, 200 do
   local before = W.calls
   step(mod)
   per_step = math.max(per_step, W.calls - before)
   if field(s_d) then break end
end
ok(per_step <= 16, 'D: at most 16 engine calls per step (got ' .. per_step .. ')')
ok(field(s_d) == true and W.calls == 2 * (1 + 200 * 3), 'D: the field after every citizen said no twice (calls ' .. W.calls .. ', want 1202)')
W.col[key(W.citizens[150].at)] = 2   -- that citizen stands on the island now
for _ = 1, 60 do step(mod); if field(s_d) == nil then break end end
ok(field(s_d) == nil, 'D: one citizen can reach it -> removed')
local c0 = W.calls
step(mod)
ok(W.calls - c0 == 3, 'D: the citizen that answered is asked first (3 calls: region, self, strict; got ' .. (W.calls - c0) .. ')')

-- E ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(3, 1)
local e1 = storage('a', Point3(1, 1, 1), cells_around(1, 1, 1))
local e2 = storage('b', Point3(5, 1, 1), cells_around(5, 1, 1))
local e3 = storage('c', Point3(9, 1, 1), cells_around(9, 1, 1))
W.storages = { [e1.id] = e1, [e2.id] = e2, [e3.id] = e3 }
mod = load_mod()
apply(mod)
step(mod); step(mod)
ok(field(e1) and field(e2) and field(e3), 'E: three storages with the field')
e1.at = nil                   -- picked up
W.storages[e2.id] = nil       -- out of the inventory
e3.valid = false              -- destroyed
step(mod)
ok(field(e1) == nil and field(e2) == nil, 'E: picked up / out of the list -> the field removed')
ok(mod._usw.state.errors == 0, 'E: a destroyed storage gives no error')

-- F ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(3, 1)
local adj_f1 = cells_around(2, 1, 1)
local f1 = storage('barrel', Point3(2, 1, 1), adj_f1, true)   -- saved with the field
W.storages = { [f1.id] = f1 }
mod = load_mod()
apply(mod)
for _ = 1, 3 do step(mod) end
ok(field(f1) == true and marks(f1) == 0, 'F: saved with the field, still unreachable -> kept, no flicker (marks ' .. marks(f1) .. ')')
set_cells(adj_f1, 1)
step(mod)
ok(field(f1) == nil, 'F: reachable -> removed')
reset()
W.citizens = citizens(3, 1)
local adj_f2 = cells_around(4, 1, 1)
set_cells(adj_f2, 1)
local f2 = storage('chest', Point3(4, 1, 1), adj_f2, true)    -- saved with the field, reachable now (a wall was removed)
W.storages = { [f2.id] = f2 }
mod = load_mod()
apply(mod)
step(mod)
ok(field(f2) == nil, 'F: saved with the field but reachable at the first check -> removed at once')

-- G ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(3, 1)
for _, c in ipairs(W.citizens) do c.at = nil end
local adj_g1 = cells_around(2, 1, 1)
set_cells(adj_g1, 2)
local g1 = storage('barrel', Point3(2, 1, 1), adj_g1)          -- an island: needs citizens to say no
local g2 = storage('crate', Point3(6, 1, 1), cells_around(6, 1, 1))   -- walled in: needs nobody
W.storages = { [g1.id] = g1, [g2.id] = g2 }
mod = load_mod()
apply(mod)
for _ = 1, 4 do step(mod) end
ok(field(g1) == nil, 'G: nobody in the world, an island storage -> no verdict, no field')
ok(field(g2) == true, 'G: nobody in the world, a walled-in storage -> warned all the same')
ok(W.calls == 8, 'G: only the region tests (2 storages x 4 checks; got ' .. W.calls .. ')')

-- H ---------------------------------------------------------------------------------------------------------------------
-- switched off at load (the setting saved off): installed (it can be switched on live), but no engine call; the fields of
-- an earlier session go at the first step after the first game loop (not before: the storages are not loaded yet)
reset()
W.citizens = citizens(2, 1)
local h1 = storage('barrel', Point3(2, 1, 1), cells_around(2, 1, 1), true)
local h2 = storage('crate', Point3(6, 1, 1), cells_around(6, 1, 1))
W.storages = { [h1.id] = h1, [h2.id] = h2 }
mod = load_mod()
W.cfg['mods.stonehearth_expanded_bugfix.unreachable_storage_warning'] = false
why = apply(mod)
ok(why == nil and W.interval ~= nil, 'H: switched off -> still installed with its timer (live switch; got ' .. tostring(why) .. ')')
ok(log_has('unreachable_storage_warning: off (opt-in'), 'H: the log says it is off now ("off (opt-in": the verify report counts it as off by design)')
step(mod)
ok(field(h1) == true, 'H: before the first game loop the saved field stays')
for _, fn in ipairs(W.loop_once) do fn() end
step(mod); step(mod); step(mod)
ok(field(h1) == nil and marks(h2) == 0 and marks(h1) == 1, 'H: after the first game loop the saved field is removed once (and nothing else touched)')
ok(log_has('the warning removed from 1 storage'), 'H: a log line says so')
ok(W.calls == 0, 'H: off -> no engine call (got ' .. W.calls .. ')')
reset()
mod = load_mod()
_G.aoc = {}
why = apply(mod)
_G.aoc = nil
ok(why == nil, 'H: the other mod -> applied (the other mod has no fix of this bug; got ' .. tostring(why) .. ')')

-- J ---------------------------------------------------------------------------------------------------------------------
-- unset: the package default from defaults.json (the real file next to the mod: OFF from Beta 4, opt-in)
reset()
W.cfg = {}
W.citizens = citizens(2, 1)
local j1 = storage('barrel', Point3(2, 1, 1), cells_around(2, 1, 1))
W.storages = { [j1.id] = j1 }
mod = load_mod()
why = apply(mod)
ok(why == nil and W.json_path == 'stonehearth/stonehearth_expanded/defaults.json', 'J: the default is read from stonehearth/stonehearth_expanded/defaults.json (got ' .. tostring(W.json_path) .. ')')
for _, fn in ipairs(W.loop_once) do fn() end
step(mod); step(mod)
ok((field(j1) == true) == FILE_DEFAULT, 'J: unset -> what defaults.json says (' .. tostring(FILE_DEFAULT) .. '; field ' .. tostring(field(j1)) .. ')')

-- P ---------------------------------------------------------------------------------------------------------------------
-- live: on -> warned; switched off (while PAUSED) -> the field gone at the next step, no engine call while off; switched
-- on again -> the checks resume and the field comes back after CONFIRM checks
reset()
W.cfg['mods.stonehearth_expanded_bugfix.unreachable_storage_warning'] = true
W.citizens = citizens(3, 1)
local p1 = storage('barrel', Point3(2, 1, 1), cells_around(2, 1, 1))   -- walled in
W.storages = { [p1.id] = p1 }
mod = load_mod()
apply(mod)
for _, fn in ipairs(W.loop_once) do fn() end
step(mod); step(mod)
ok(field(p1) == true, 'P: on -> warned')
W.speed = 0
W.cfg['mods.stonehearth_expanded_bugfix.unreachable_storage_warning'] = false
local c0 = W.calls
step(mod)
ok(field(p1) == nil, 'P: switched off while paused -> the field removed at the next step')
ok(log_has('switched off'), 'P: a log line says it was switched off')
W.speed = 1
for _ = 1, 4 do step(mod) end
ok(W.calls == c0 and field(p1) == nil, 'P: off -> no engine call, no field (calls +' .. (W.calls - c0) .. ')')
W.cfg['mods.stonehearth_expanded_bugfix.unreachable_storage_warning'] = true
step(mod)
ok(field(p1) == nil, 'P: switched on -> not at once (CONFIRM checks)')
step(mod)
ok(field(p1) == true, 'P: switched on -> the field back after two checks')
ok(log_has('switched on again'), 'P: a log line says it was switched on again')
W.cfg['mods.stonehearth_expanded_bugfix.unreachable_storage_warning'] = 'off'   -- (the config text forms work too)
step(mod)
ok(field(p1) == nil, 'P: "off" as text -> removed again')

-- Q ---------------------------------------------------------------------------------------------------------------------
-- defaults.json says false (the Beta 4 file): unset = off (no engine call); a saved true is on
reset()
W.cfg = {}
W.defaults = { unreachable_storage_warning = false }
W.citizens = citizens(2, 1)
local q1 = storage('barrel', Point3(2, 1, 1), cells_around(2, 1, 1))
W.storages = { [q1.id] = q1 }
mod = load_mod()
apply(mod)
for _, fn in ipairs(W.loop_once) do fn() end
for _ = 1, 3 do step(mod) end
ok(field(q1) == nil and W.calls == 0, 'Q: defaults.json false, unset -> off (calls ' .. W.calls .. ')')
W.cfg['mods.stonehearth_expanded_bugfix.unreachable_storage_warning'] = true
step(mod); step(mod)
ok(field(q1) == true, 'Q: defaults.json false, saved true -> on')

-- R ---------------------------------------------------------------------------------------------------------------------
-- defaults.json not readable: off (the opt-in default), and the log says so
reset()
W.cfg = {}
W.defaults_broken = true
W.citizens = citizens(2, 1)
local r1 = storage('barrel', Point3(2, 1, 1), cells_around(2, 1, 1))
W.storages = { [r1.id] = r1 }
mod = load_mod()
apply(mod)
step(mod); step(mod)
ok(field(r1) == nil and W.calls == 0 and log_has('defaults.json not readable: off'), 'R: defaults.json not readable -> off, logged (calls ' .. W.calls .. ')')
-- K ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(50, -1)   -- every citizen's colouring queued
local adj_k1 = cells_around(2, 1, 1)                  -- walled in
local adj_k2 = cells_around(6, 1, 1)
set_cells(adj_k2, -1)                                 -- reachable, its colouring queued too
local k1 = storage('barrel', Point3(2, 1, 1), adj_k1)
local k2 = storage('crate', Point3(6, 1, 1), adj_k2)
W.storages = { [k1.id] = k1 }
mod = load_mod()
apply(mod)
step(mod); step(mod)
ok(field(k1) == true, 'K: recolouring town, a walled-in storage -> warned after two checks')
ok(W.calls == 2, 'K: one engine call per check, no citizen asked (got ' .. W.calls .. ')')
W.storages = { [k2.id] = k2 }
for _ = 1, 40 do step(mod) end
ok(field(k2) == nil and marks(k2) == 0, 'K: recolouring town, a reachable storage -> no field (no answer = no verdict)')

-- L ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(4, 1)
W.col[key(W.citizens[3].at)] = -1   -- one citizen's colouring queued
local adj_l = cells_around(2, 1, 1)
set_cells(adj_l, 2)                 -- an island
local l1 = storage('barrel', Point3(2, 1, 1), adj_l, true)   -- warned (saved with the field)
W.storages = { [l1.id] = l1 }
mod = load_mod()
apply(mod)
for _ = 1, 10 do step(mod) end
ok(field(l1) == true and marks(l1) == 0, 'L: a warned storage, one citizen without an answer -> the warning stays (marks ' .. marks(l1) .. ')')
ok(mod._usw.state.storages[l1.id].bad == 0, 'L: the count starts again after a round without a verdict')

-- M ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(1, nil)   -- in a bed / on a ladder: no subspace at its cell
local adj_m = cells_around(2, 1, 1)
set_cells(adj_m, 2)
local m1 = storage('barrel', Point3(2, 1, 1), adj_m)
W.storages = { [m1.id] = m1 }
mod = load_mod()
apply(mod)
for _ = 1, 6 do step(mod) end
ok(field(m1) == nil, 'M: the only citizen is not standing in a subspace -> not asked, no verdict')
ok(mod._usw.state.skipped > 0 and mod._usw.state.no == 0, 'M: counted as not standing (skipped ' .. mod._usw.state.skipped .. ', no ' .. mod._usw.state.no .. ')')

-- N ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(2, 1)
local n1 = storage('basket', Point3(2, 1, 1), nil)   -- no destination: the four cells around it
local n2 = storage('chest', Point3(8, 1, 1), nil)    -- a collision shape: its adjacency (ALL)
n2.comps['region_collision_shape'] = { get_region = function() return { get = function() return region_of({ Point3(8, 1, 1) }) end } end }
W.col[key(Point3(9, 2, 1))] = 1   -- one cell diagonally above the chest is standable (ALL includes it)
W.storages = { [n1.id] = n1, [n2.id] = n2 }
mod = load_mod()
apply(mod)
step(mod); step(mod)
ok(field(n1) == true, 'N: no destination, the four cells around it walled in -> warned')
ok(field(n2) == nil and W.adjacent_flags == 'ALL', 'N: a collision shape -> its adjacency with AdjacencyFlags.ALL (reachable through the cell above)')
W.col[key(Point3(3, 1, 1))] = 1
for _ = 1, 2 do step(mod) end
ok(field(n1) == nil, 'N: one of the four cells standable -> removed')

-- S (1.1) -----------------------------------------------------------------------------------------------------------------
-- 40 reachable storages (3 calls each: a round takes 8 steps), then a walled-in one is placed after the first step
local function reachable_row(n, x0)
   local list = {}
   for i = 1, n do
      local a = cells_around(x0 + 3 * i, 1, 1)
      set_cells(a, 1)
      list[i] = storage('crate' .. i, Point3(x0 + 3 * i, 1, 1), a)
      W.storages[list[i].id] = list[i]
   end
   return list
end
local function place(e, public)
   if public ~= false then W.storages[e.id] = e end
   local n = 0
   for _, l in ipairs(W.listeners) do
      if l.obj == W.inv and l.ev == 'stonehearth:inventory:storage_added' then l.fn({ storage = e }); n = n + 1 end
   end
   return n
end
reset()
W.citizens = citizens(5, 1)
reachable_row(40, 10)
mod = load_mod()
apply(mod)
step(mod)                                          -- step 1: the round starts, the inventory listener is made
local n_inv = 0                                    -- other fixes in the mod listen too (at load): count only ours
for _, l in ipairs(W.listeners) do
   if l.obj == W.inv and l.ev == 'stonehearth:inventory:storage_added' then n_inv = n_inv + 1 end
end
ok(n_inv == 1, 'S: one storage_added listener on the player\'s inventory (got ' .. n_inv .. ')')
local s_new = storage('new_barrel', Point3(300, 1, 1), cells_around(300, 1, 1))   -- no cell next to it has a subspace
ok(place(s_new) == 1, 'S: the storage_added event reached the listener')
local calls0 = W.calls
step(mod)                                          -- step 2: not yet (NEW_DELAY_STEPS)
ok(field(s_new) == nil, 'S: not checked in the step right after it was placed')
step(mod)                                          -- step 3: one "unreachable" check ahead of the round
ok(field(s_new) == nil, 'S: one check -> no warning yet')
local before4 = W.calls
step(mod)                                          -- step 4: the confirming check -> the warning
ok(field(s_new) == true, 'S: warned two steps after its first check (the round would reach it only after 8+ steps)')
ok(W.calls - before4 <= 16, 'S: the step stays within 16 engine calls (got ' .. (W.calls - before4) .. ')')
ok(W.calls - calls0 >= 3 * 15, 'S: the round went on meanwhile (calls in steps 2-4: ' .. (W.calls - calls0) .. ')')
-- T: the player opens a way to it -> the warning goes at the next WARNED_EVERY step, not a round later
set_cells(cells_around(300, 1, 1), 1)
local t_steps = 0
while field(s_new) == true and t_steps < 10 do step(mod); t_steps = t_steps + 1 end
ok(field(s_new) == nil and t_steps <= 5, 'T: a warned storage made reachable -> cleared within 5 steps (took ' .. t_steps .. ')')

-- U: one verdict per step (the lane and the round check the same storage in the same step) ------------------------------
reset()
W.citizens = citizens(2, 1)
reachable_row(12, 10)                              -- 12 reachable (lower ids): steps 1-3 of the round
local u_w = storage('walled_chest', Point3(200, 1, 1), cells_around(200, 1, 1))
W.storages[u_w.id] = u_w                           -- in the round, 13th: reached in step 3, after the lane
mod = load_mod()
apply(mod)
step(mod)                                          -- step 1 (listener made)
place(u_w)                                         -- (an event for it too: due at step 3)
step(mod)                                          -- step 2
step(mod)                                          -- step 3: the lane checks it, then the round reaches it
ok(field(u_w) == nil, 'U: the lane and the round in the same step -> one verdict, no warning yet')
step(mod)                                          -- step 4: the confirming check
ok(field(u_w) == true, 'U: warned at the next step')

-- V: a private storage (not in the public list) placed -> never checked, never warned ------------------------------------
reset()
W.citizens = citizens(2, 1)
reachable_row(40, 10)                              -- a long round: it does not drop the private storage between checks
mod = load_mod()
apply(mod)
step(mod)
local v_p = storage('private_chest', Point3(400, 1, 1), cells_around(400, 1, 1))
place(v_p, false)
for _ = 1, 6 do step(mod) end
ok(field(v_p) == nil and marks(v_p) == 0, 'V: a private storage\'s event -> not checked, no warning')

-- W: switched off -> the lane is emptied, nothing is checked; the event while off adds nothing -----------------------------
reset()
W.citizens = citizens(2, 1)
mod = load_mod()
apply(mod)
step(mod)
local w_s = storage('late_barrel', Point3(500, 1, 1), cells_around(500, 1, 1))
place(w_s)
W.cfg['mods.stonehearth_expanded_bugfix.unreachable_storage_warning'] = false
step(mod)
local wcalls = W.calls
place(storage('later_barrel', Point3(510, 1, 1), cells_around(510, 1, 1)))
for _ = 1, 4 do step(mod) end
ok(W.calls == wcalls and field(w_s) == nil, 'W: off -> no checks from the lane (calls ' .. (W.calls - wcalls) .. ')')

-- O / I -----------------------------------------------------------------------------------------------------------------
ok(TOT.entity == 0, 'O: the entity / entity form was never used (got ' .. TOT.entity .. ')')
ok(TOT.forbidden == 0, 'I: no bulletin, effect or sound was used (calls ' .. TOT.forbidden .. ')')

if fails > 0 then
   for _, l in ipairs(W.log) do if l:find('unreachable_storage', 1, true) then print('  log: ' .. l) end end
end
print(string.format('%s: %d checks, %d failed%s', fails == 0 and 'PASS' or 'FAIL', checks, fails, MUT and (' (mutation ' .. MUT .. ')') or ''))
if fails > 0 then os.exit(1) end

-- Offline test for stonehearth_expanded_ace PATCH 117-120, 122-125 and 143 (the ACE side of the other mod (0.99.1) comparison, (2a)-(2c):
-- error paths, leaks, display / text, one stuck quest), on the real Workshop ACE files and the stock files they meet,
-- loaded under their real names so the span checks see the real code. Each case runs ACE's code (switch 0) and the
-- patched code (default) on the same mocks; a changed ACE file (every line one lower) must stand the fix down:
--  117 projectile_offworld_target  a target out of the world at the shot / in flight: ACE a script error at start /
--                                  on every game loop; fixed: the arrow waits, then flies on and hits; a target in the
--                                  world all along: the same path as ACE; an invalid target: the arrow ends as ACE
--  118 fish_trap_setup_destroyed   a trap with no water: ACE's setup goes on with the destroyed trap (error); fixed: it
--                                  stops; a trap with water: as ACE
--  119 harvest_crop_gone_ace       the crop destroyed / replaced during the animation, through stock's run: ACE an error /
--                                  the other crop harvested; fixed: nothing harvested, the loop ends, nothing dropped
--  120 water_top_layer_height_ace  the whole top layer removed (also with an origin move): ACE leaves height > index + 1,
--                                  stock's _normalize asserts (its real lines); fixed: height = index + 1; a partial
--                                  removal and ACE's own _lower_layer path: as ACE
--  122 sleep_alarm_sweep_ace       ACE's go-to-sleep action with the real stock calendar, alarm and heap: every task's
--                                  alarm callback runs at the same step as in ACE (shared alarm per bedtime since D.0
--                                  2026-12-12; also with re-thinks fired from an alarm in a bedtime's own second), the
--                                  calendar's lists stay small; with the other mod: in at the first game loop, over a the twin
--                                  stand-in (never called), not over it when ACE's file differed at file load
--  123 reembark_pets_release       the camp placed: ACE keeps the player's pet list, fixed drops it (another player's and a
--                                  failed placement's stay); create_camp_command's body is blanked at the same span (the
--                                  fix only wraps it)
--  124 vine_season_first_model     a vine made during a season change before its switch / in daytime: ACE no model,
--                                  fixed the season it switches from; a loaded vine with a model and the switch: as ACE
--  125 engineer_recipe_texts       ACE's real gourd / potato / turnip recipe json through ACE's _initialize_recipe_data:
--                                  ACE shows the turnip texts, fixed their own (keys checked in ACE's en.json)
--  143 elbezar_return_edge         ACE's real elbezar_return.json through stock's dialog tree: "no", then "We'll do it":
--                                  stock ends the encounter on edge msg2; fixed: page msg2, then on to the gift edge
-- Also: the mod file compiles with >= 10 free main-chunk locals, and the 9 fixes are in LATE_FIXES, APPLY and ORDER (121 removed in 1.1: ACE 0.9.6.23 fixed it).
-- Usage: luarun.exe <lua dll> ace_other0991_fixes_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = projloop | projstart | trapvalid | take1282 | over1287 | take1464 | cropcomp | over1321 | aftercall | take1343 | v408aside | beforeonly | cropgone | cropsame | waterclamp | sweepnever | petskeep
--              | vinefrom | recipetext | elbezarroute | other117 | other123 | over757 | beside1490 (each removes one essential part of one fix): must FAIL
-- other0992-fixes: 117 / 123 stand down only when the other mod's own fix holds the slot (stand-ins named like the other mod's files); 123
-- drops the list on ACE's camp-placed event, with the other mod's guard around ACE's function and with the twin wrapped on after.
local K, A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local function exists(p) local f = io.open(p, 'rb'); if f then f:close(); return true end return false end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   projloop = { 'if not aim_known(self) then                             -- [stonehearth_expanded]', 'if false then                             -- [stonehearth_expanded]' },
   projstart = { 'if aim_known(self) then                                       -- [stonehearth_expanded]', 'if true then                                       -- [stonehearth_expanded]' },
   trapvalid = { 'if not self._entity:is_valid() then                          -- [stonehearth_expanded]', 'if false then                          -- [stonehearth_expanded]' },
   cropgone = { 'if not crop_still_here(self) then', 'if false then' },
   cropsame = { 'return ok and at == crop', 'return ok' },
   waterclamp = { 'sv.height = sv._top_layer_index + 1', 'sv.height = sv.height' },
   sweepnever = { 'if S.dead > 256 and S.dead > S.live then\n            sweep()', 'if false then\n            sweep()' },
   petskeep = { '         pets[player_id] = nil\n', '' },
   over1287 = { "   local over_v1287 = twin_holds(DTE._on_dialog_tree_choice, 'v1321_data.lua')\n", "   local over_v1287 = false\n" },
   over1321 = { "   local over_by = twin_holds(slot_fn, 'v1321_data.lua')", "   local over_by = false and twin_holds(slot_fn, 'v1321_data.lua')" },
   aftercall = { "      local produces = type(recipe_data) == 'table' and recipe_data.produces or nil\n",
                 "      ace_init(self, recipe_key, recipe_data, ...)\n      local produces = type(recipe_data) == 'table' and recipe_data.produces or nil\n" },
   take1343 = { "   local took_v1343 = twin_holds(ace_remove, 'v1343_steam.lua')\n", "   local took_v1343 = false\n" },
   v408aside = { "      if twin_holds(WC._raise_layer, 'v408_pairarea.lua') or twin_holds(WC._raise_layer, 'v408_watercensus.lua') then", "      if false then" },
   beforeonly = { "      local result = ace_remove(self, region_to_remove, destroy_orphaned_channels, force_top_layer_changed, ...)\n      if type(sv.height)",
                  "      local before = sv.height - sv._top_layer_index\n      local result = ace_remove(self, region_to_remove, destroy_orphaned_channels, force_top_layer_changed, ...)\n      if before <= 1 and type(sv.height)" },
   take1464 = { "   local took_v1464 = twin_holds(ace_fn, 'v1464_harvestguard.lua')\n", "   local took_v1464 = false\n" },
   cropcomp = { "      if crop:get_component('stonehearth:crop') == nil then\n         return false\n      end\n", "" },
   take1282 = { "   local took_v1282 = twin_holds(FTC._perform_server_setup, 'v1282_stab.lua')\n", "   local took_v1282 = false\n" },
   vinefrom = { 'biome_seasons[transition.from] or nil', 'biome_seasons[transition.to] or nil' },
   recipetext = { "recipe_data[field] = 'i18n(stonehearth_ace:jobs.engineer.recipes.' .. own .. '.' .. field .. ')'", 'recipe_data[field] = recipe_data[field]' },
   elbezarroute = { "choice_data.out_edge == 'msg2' and choice_data.next_node == nil", "choice_data.out_edge == 'msg3' and choice_data.next_node == nil" },
   -- other0992-fixes: back to "another mod is installed" stands down
   other117 = { "if twin_holds(PC.start, 'v687_projectile_abort.lua') then", "if rawget(_G, OTHER_MOD) ~= nil then" },
   other123 = { "   local over_v757 = twin_holds(camp, 'v733_memory.lua')\n", "   local over_v757 = rawget(_G, OTHER_MOD) ~= nil\n" },
   over757 = { "   local over_v757 = twin_holds(camp, 'v733_memory.lua')\n", "   local over_v757 = false\n" },
   beside1490 = { "   local beside_v1490 = twin_holds(VC.post_activate, 'v1490_vine_season.lua')\n", "   local beside_v1490 = false\n" },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
-- the fixes' functions also from LATE_FIXES (test-only line; the file is not changed)
do
   local hook = 'stonehearth_expanded_ace._fixes = APPLY   -- (offline tests)\n'
   local s, e = MOD_SRC:find(hook, 1, true)
   assert(s, 'the _fixes line of the mod file was not found')
   MOD_SRC = MOD_SRC:sub(1, e) .. 'stonehearth_expanded_ace._late_test = LATE_FIXES\n' .. MOD_SRC:sub(e + 1)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m)
   if c then passes = passes + 1; print('PASS: ' .. (m:match('^[^\n]*'))) else fails = fails + 1; print('FAIL: ' .. m) end
end
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then cls.__init(o, ...) end; return o end })
end
local function nop_logger()
   return setmetatable({}, { __index = function(t, k)
      if k == 'set_entity' or k == 'set_prefix' then return function(self) return self end end
      if k == 'is_enabled' then return function() return false end end
      return function() end
   end })
end
local function mixin(into, from) for k, v in pairs(from) do if type(v) == 'function' then into[k] = v end end end   -- radiant.mixin
local function noop() end
local function datastore() return { mark_changed = noop } end

-- a small JSON reader for ACE's real data files (objects, arrays, strings, numbers, true / false / null)
local function json_decode(s)
   local pos = 1
   local function ws() pos = s:find('[^ \t\r\n]', pos) or #s + 1 end
   local function str()
      local out, i = {}, pos + 1
      while true do
         local c = s:sub(i, i)
         assert(c ~= '', 'json: open string')
         if c == '"' then pos = i + 1; return table.concat(out) end
         if c == '\\' then
            local nx = s:sub(i + 1, i + 1)
            if nx == 'u' then out[#out + 1] = '?'; i = i + 6
            else out[#out + 1] = ({ n = '\n', t = '\t', r = '\r', b = '\b', f = '\f' })[nx] or nx; i = i + 2 end
         else
            out[#out + 1] = c
            i = i + 1
         end
      end
   end
   local value
   value = function()
      ws()
      local c = s:sub(pos, pos)
      if c == '{' or c == '[' then
         local t, obj = {}, c == '{'
         pos = pos + 1
         ws()
         if s:sub(pos, pos) == (obj and '}' or ']') then pos = pos + 1; return t end
         while true do
            if obj then
               ws()
               local k = str()
               ws()
               assert(s:sub(pos, pos) == ':', 'json: : expected at ' .. pos)
               pos = pos + 1
               t[k] = value()
            else
               t[#t + 1] = value()
            end
            ws()
            local d = s:sub(pos, pos)
            pos = pos + 1
            if d == (obj and '}' or ']') then return t end
            assert(d == ',', 'json: , expected at ' .. pos)
         end
      elseif c == '"' then
         return str()
      elseif s:find('^true', pos) then pos = pos + 4; return true
      elseif s:find('^false', pos) then pos = pos + 5; return false
      elseif s:find('^null', pos) then pos = pos + 4; return nil
      end
      local num = assert(s:match('^-?[%d%.eE+-]+', pos), 'json: value expected at ' .. pos)
      pos = pos + #num
      return tonumber(num)
   end
   return value()
end

local P3 = {}
P3.__index = P3
local Point3
P3.__sub = function(a, b) return Point3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3.__add = function(a, b) return Point3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__tostring = function(a) return string.format('(%g,%g,%g)', a.x, a.y, a.z) end
function P3:length() return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z) end
function P3:normalize() local l = self:length(); if l > 0 then self.x, self.y, self.z = self.x / l, self.y / l, self.z / l end end
function P3:scale(f) self.x, self.y, self.z = self.x * f, self.y * f, self.z * f end
Point3 = setmetatable({}, { __call = function(_, x, y, z)
   if type(x) == 'table' then return setmetatable({ x = x.x, y = x.y, z = x.z }, P3) end   -- Point3(p): a copy
   return setmetatable({ x = x, y = y, z = z }, P3)
end })
Point3.zero = Point3(0, 0, 0)

local CONSTANTS = { game_creation = { num_starting_citizens = 7 }, trapping = { fish_traps = { MIN_EFFECTIVE_WATER_VOLUME = 1 } },
                    sleep = { MIN_SLEEPINESS_TO_SLEEP = 70 } }
local CAL_CONSTANTS = {   -- the values of stock data/calendar/calendar_constants.json that the calendar reads here
   ticks_per_second = 9, seconds_per_minute = 60, minutes_per_hour = 60, hours_per_day = 24, days_per_month = 7, months_per_year = 12,
   start = { second = 0, minute = 0, hour = 8, day = 0, month = 1, year = 1000 },
   event_times = { midnight = 0, sunrise_start = 5, sunrise = 6, sunrise_end = 7, midday = 14, sunset_start = 20, sunset = 21, sunset_end = 22 },
}
local W
local function stub() return setmetatable({}, { __index = function() return function(self) return self end end }) end
local function ent(name, extra)
   local e = extra or {}
   e._name = name
   W.n = W.n + 1
   e._id = e._id or (1000 + W.n)
   if e._valid == nil then e._valid = true end
   e._comps = e._comps or {}
   local function live(self) if not self._valid then error('invalid entity ' .. self._name) end end   -- (the engine raises on a destroyed entity)
   function e:get_id() return self._id end
   function e:is_valid() return self._valid end
   if not e.get_component then function e:get_component(n) live(self); return self._comps[n] end end
   if not e.add_component then function e:add_component(n) live(self); local c = self._comps[n]; if c == nil then c = stub(); self._comps[n] = c end; return c end end
   function e:get(n) live(self); return self._comps[n] end
   function e:get_uri() live(self); return self._uri or ('test:' .. self._name) end
   function e:get_player_id() return self._player or 'A' end
   return e
end
local function world(config)
   W = { log = {}, modules = {}, config = config or {}, n = 0, listeners = {}, now = 1000 }
   _G.stonehearth_expanded_ace, _G.aoc, _G.RaycastLib, _G.stonehearth_ace = nil, nil, nil, nil
   _G.class = class
   _G.__get_current_module_name = function() return 'stonehearth' end
   local rng = { get_int = function(_, a) return a end, get_real = function(_, a) return a end }
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = Point3, Point2 = function(x, y) return { x = x, y = y } end,
                                                       Region3 = function() return {} end, Cube3 = function(a, b) return { min = a, max = b } end },
                   math = { get_default_rng = function() return rng end }, sim = { alloc_string_map = function() return {} end },
                   dm = { TraceCategories = {} } }
   local REQ = { ['stonehearth.constants'] = CONSTANTS }
   local function host_require(name)
      local m = REQ[name]
      if m == nil then m = W.modules[name] end
      return m
   end
   local function listen(obj, ev, a, b)
      local l = { obj = obj, ev = ev, alive = true }
      if b then l.fn = function(...) return b(a, ...) end else l.fn = a end
      W.listeners[#W.listeners + 1] = l
      return { destroy = function() l.alive = false end }
   end
   _G.radiant = {
      class = class, mixin = mixin, is_server = true,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = nop_logger },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               is_a = function(v) return getmetatable(v) == P3 end, is_number = function(v) return type(v) == 'number' end,
               table_tostring = function(t) return tostring(t) end,
               merge_into_table = function(a, b) for k, v in pairs(b) do a[k] = v end return a end,
               format_string = function(fmt, ...)                -- (radiant's: booleans as text)
                  local a = { ... }
                  for i = 1, select('#', ...) do if type(a[i]) == 'boolean' then a[i] = tostring(a[i]) end end
                  return string.format(fmt, unpack(a, 1, select('#', ...)))
               end },
      validator = { expect_argument_types = noop, expect = { table = { fields = noop } }, is_host_player = function() return true end },
      verify = function(c) return c end,
      shallow_copy = function(t) local c = {}; for k, v in pairs(t or {}) do c[k] = v end; return c end,
      deep_copy = function(t)
         local function dc(v) if type(v) ~= 'table' then return v end local c = {}; for k, x in pairs(v) do c[k] = dc(x) end; return c end
         return dc(t)
      end,
      get_realtime = function() return 0 end,
      bind = function(obj, name) return function(...) return obj[name](obj, ...) end end,
      math = { round = function(x) return math.floor(x + 0.5) end, rotate_about_y_axis = function(v) return v end },
      events = { listen = listen, listen_once = listen, trigger = noop, trigger_async = noop },
      on_game_loop = function() return { destroy = noop } end,
      on_game_loop_once = function(_, fn) W.loop = W.loop or {}; W.loop[#W.loop + 1] = fn; return { destroy = noop } end,
      gamestate = { now = function() return W.now end, set_timer = function() return { destroy = noop } end },
      effects = { run_effect = function() return { set_finished_cb = function(self) return self end } end },
      xpcall = function(f) local ok, e = pcall(f); if not ok then W.xerr = W.xerr or {}; W.xerr[#W.xerr + 1] = tostring(e) end end,
      create_controller = function(name, ...) return W.create_controller(name, ...) end,
      entities = {
         get_entity_data = function(e, key) return e._data and e._data[key] end,
         get_player_id = function(e) return e:get_player_id() end,
         exists = function(e) return e ~= nil and e:is_valid() end,
         destroy_entity = function(e) e._valid = false end,
         get_json = function() return {} end,
         get_facing = function() return 0 end,
         get_carrying = function() return nil end,
         turn_to_face = noop,
      },
      terrain = {},
      resources = { load_json = function(p) if p:find('calendar_constants', 1, true) then return CAL_CONSTANTS end return nil end,
                    convert_to_canonical_path = function(p) return p end },
      mods = { require = host_require, load_script = function(p) return W.modules[p] end },
   }
   local AI = {}
   function AI:create_compound_action(cls) local f = { _base_action = cls }; function f:execute() return self end; return f end
   AI.ENTITY = 'ENTITY'
   _G.stonehearth = {
      constants = CONSTANTS,
      ai = setmetatable({}, { __index = AI }),
      calendar = { set_interval = function() return { destroy = noop } end, is_daytime = function() return false end },
      seasons = {}, world_generation = { get_biome_alias = function() return 'test:biome' end },
      population = { get_population = function() return {} end },
      hydrology = { get_channel_manager = function() return { update_channels_on_region_removed = noop, check_all_channels = noop } end,
                    enable_paranoid_assertions = false },
      catalog = { get_catalog_data = function() return nil end },
      bulletin_board = { remove_bulletin = noop },
      trapping = { register_fish_trap = noop, unregister_fish_trap = noop },
   }
   _G.require = function(s)                                           -- radiant/lib/env.lua:45-74
      local info = debug.getinfo(2, 'S')
      local modname = info and type(info.source) == 'string' and info.source:match('^@([^/\\]*)')
      local m = modname and host_require(modname .. '.' .. s)
      if m == nil then m = host_require(s) end
      if m == nil then m = host_require('radiant.lib.' .. s) end
      return m
   end
end
local function load(path, name, src) return assert(loadstring(src or read(path), '@' .. name))() end
local function shifted(path) return '\n' .. read(path) end
-- a stand-in for a function of the other mod's (our own line, not the other mod's code), defined in a chunk named like the other mod's file: what the
-- slot checks of other0992-fixes read. It calls `inner` as a wrapper would.
local function twin_standin(file, inner)
   local make = assert(loadstring('local inner = ...\nreturn function(...) return inner(...) end', '@aoc/patches/' .. file))
   return make(inner or function() end)
end
local function same_src(fn, file) local i = type(fn) == 'function' and debug.getinfo(fn, 'S'); return i and i.source:find(file, 1, true) ~= nil or false end
local function load_mod()
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   return stonehearth_expanded_ace
end
local function apply_fix(name)                                       -- load the mod, run one fix: its status (nil = applied)
   local m = load_mod()
   local fn = m._late_test[name]
   assert(type(fn) == 'function', 'no fix ' .. name)
   return fn()
end
local function outcome(ok, err) if ok then return 'ok' end return 'error: ' .. tostring(err) end
local function off(key) return { ['mods.stonehearth.stonehearth_expanded_' .. key] = 0 } end
local function is_off(status) return type(status) == 'string' and status:find('off', 1, true) == 1 end
local function stood_down(status) return type(status) == 'string' and status:find(' not the ', 1, true) ~= nil end

-- the file compiles: Lua 5.1 allows a function (the main chunk too) at most 200 local variables -----------------------------
do
   local fn, err = loadstring(MOD_SRC, '=mod')
   local free = 0
   if fn then
      local body = MOD_SRC:gsub('\nreturn stonehearth_expanded_ace%s*$', '\n')
      for k = 1, 200 do
         local extra = {}
         for i = 1, k do extra[i] = 'local __probe' .. i .. ' = ' .. i end
         if not loadstring(body .. '\n' .. table.concat(extra, '\n') .. '\n', '=probe') then break end
         free = k
      end
   end
   expect(fn ~= nil and free >= 10, 'the mod file compiles, its main chunk has ' .. (200 - free) .. ' locals (' .. free .. ' free): ' .. tostring(err))
end

-- 117 ---------------------------------------------------------------------------------------------------------------------
local PROJ = 'stonehearth_ace/monkey_patches/ace_projectile_component.lua'
-- where(step): the target's world location at that loop (nil: out of the world), or 'gone' (the target destroyed)
local function projectile_case(config, where, ace_src)
   world(config)
   local PC = { get_estimated_flight_time = noop }                    -- the stock component (ACE writes start onto it)
   W.modules['stonehearth.components.projectile.projectile_component'] = PC
   mixin(PC, load(A .. '/monkey_patches/ace_projectile_component.lua', PROJ, ace_src))
   local status = apply_fix('projectile_offworld_target')
   local loop
   radiant.on_game_loop = function(_, fn) loop = fn; return { destroy = function() loop = nil end } end
   local step = 0
   local r = { status = status, hits = 0, errors = 0, err1 = '', path = {} }
   local tmob = { get_world_location = function() local w = where(step); if type(w) == 'table' then return Point3(w) end return nil end }
   local target = ent('target', { _comps = { mob = tmob } })
   local arrow = ent('arrow')
   local pmob = { loc = Point3(0, 0, 0) }
   function pmob:get_world_location() return self.loc end
   function pmob:move_to(p) self.loc = Point3(p) end
   local p = setmetatable({ _entity = arrow, _mob = pmob, _target = target, _target_offset = Point3(0, 0, 0), _speed = 1 }, { __index = PC })
   p._face_direction = noop
   p._get_distance_per_gameloop = function() return 1 end
   p._trigger_impact = function(self) self._impacted = true; self._impact_facing = 0; r.hits = r.hits + 1 end   -- (ACE's: timers, effects)
   p._destroy_gameloop_trace = function() loop = nil end
   if where(0) == 'gone' then target._valid = false end
   r.start = outcome(pcall(p.start, p))
   for s = 1, 20 do
      step = s
      if where(s) == 'gone' then target._valid = false end
      if loop then
         local ok, err = pcall(loop)
         if not ok then r.errors = r.errors + 1; if r.err1 == '' then r.err1 = tostring(err) end end
      end
      r.path[#r.path + 1] = tostring(pmob.loc)
   end
   r.path = table.concat(r.path, ' ')
   r.arrow_alive = arrow._valid
   r.n = stonehearth_expanded_ace._projectile_offworld_target or {}
   return r
end
do
   local at10 = function() return Point3(10, 0, 0) end
   local ace, fix = projectile_case(off('projectile_offworld_target'), at10), projectile_case({}, at10)
   expect(is_off(ace.status) and fix.status == nil, '117: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.start == 'ok' and ace.errors == 0 and ace.hits == 1 and fix.start == 'ok' and fix.errors == 0 and fix.hits == 1 and ace.path == fix.path
          and fix.n.skipped == 0 and fix.n.start_unaimed == 0, '117: a target in the world all along: the same flight and one hit (' .. fix.path:sub(1, 60) .. ')')
   local late = function(s) if s < 5 then return nil end return Point3(6, 0, 0) end           -- out of the world at the shot
   ace, fix = projectile_case(off('projectile_offworld_target'), late), projectile_case({}, late)
   expect(ace.start:find('error', 1, true) == 1, '117: ACE: a target out of the world at the shot: start raises (' .. ace.start .. ')')
   expect(fix.start == 'ok' and fix.errors == 0 and fix.hits == 1 and fix.n.start_unaimed == 1 and fix.n.skipped == 4,
          '117: fixed: the arrow waits 4 loops, then flies and hits (' .. fix.start .. ', ' .. fix.errors .. ' errors, ' .. fix.hits .. ' hits, '
          .. tostring(fix.n.skipped) .. ' waits)')
   local gap = function(s) if s >= 3 and s <= 6 then return nil end return Point3(12, 0, 0) end   -- out of the world in flight
   ace, fix = projectile_case(off('projectile_offworld_target'), gap), projectile_case({}, gap)
   expect(ace.start == 'ok' and ace.errors == 4, '117: ACE: out of the world in flight: a script error on each of its 4 loops (' .. ace.errors .. ': ' .. ace.err1 .. ')')
   expect(fix.errors == 0 and fix.hits == 1 and fix.n.skipped == 4, '117: fixed: no error, 4 loops waited, then the hit (' .. fix.errors .. ', ' .. fix.hits .. ')')
   local after = function(s) if s >= 12 then return nil end return Point3(5, 0, 0) end         -- out of the world after the hit
   ace, fix = projectile_case(off('projectile_offworld_target'), after), projectile_case({}, after)
   expect(ace.hits == 1 and ace.errors > 0 and fix.hits == 1 and fix.errors == 0, '117: after the hit: ACE ' .. ace.errors .. ' errors, fixed none')
   local dies = function(s) if s >= 2 then return 'gone' end return Point3(10, 0, 0) end         -- the target destroyed in flight
   ace, fix = projectile_case(off('projectile_offworld_target'), dies), projectile_case({}, dies)
   expect(not ace.arrow_alive and not fix.arrow_alive and ace.errors == 0 and fix.errors == 0 and ace.path == fix.path and fix.hits == 0,
          '117: a destroyed target ends the arrow as ACE does')
   local sd = projectile_case({}, at10, shifted(A .. '/monkey_patches/ace_projectile_component.lua'))
   expect(stood_down(sd.status), '117: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- other0992-fixes: the other mod installed is not enough; only the other mod's fix in the slot stands it down
   world({})
   _G.aoc = {}
   local PC = { get_estimated_flight_time = noop }
   W.modules['stonehearth.components.projectile.projectile_component'] = PC
   mixin(PC, load(A .. '/monkey_patches/ace_projectile_component.lua', PROJ))
   local st = load_mod()._late_test.projectile_offworld_target()
   expect(st == nil and PC.start ~= nil and not same_src(PC.start, PROJ), '117: the other mod installed, ACE\'s start in the slot (the other mod skipped its fix): applies (' .. tostring(st) .. ')')
   world({})
   _G.aoc = {}
   PC = { get_estimated_flight_time = noop }
   W.modules['stonehearth.components.projectile.projectile_component'] = PC
   mixin(PC, load(A .. '/monkey_patches/ace_projectile_component.lua', PROJ))
   local other_start = twin_standin('v687_projectile_abort.lua', PC.start)
   PC.start = other_start
   st = load_mod()._late_test.projectile_offworld_target()
   expect(type(st) == 'string' and st:find('another mod\'s fix of this bug holds ProjectileComponent:start (v687_projectile_abort.lua)', 1, true) == 1 and PC.start == other_start, '117: the other mod\'s fix holds start: stands down, start left as it is (' .. tostring(st) .. ')')
end

-- 118 ---------------------------------------------------------------------------------------------------------------------
local FISH = 'stonehearth_ace/components/fish_trap/fish_trap_component.lua'
local function fish_case(config, has_water, ace_src, slot_file)
   world(config)
   local water = has_water and ent('water') or nil
   W.modules['stonehearth_ace.lib.water.water_lib'] = {
      get_water_in_front_of_entity = function() return water, water and Point3(1, 0, 0) end,
      get_contiguous_water_subregion = function() return { empty = function() return false end } end,
   }
   local FTC = load(A .. '/components/fish_trap/fish_trap_component.lua', FISH, ace_src)
   W.modules['stonehearth_ace.components.fish_trap.fish_trap_component'] = FTC
   local asked = { n = 0 }
   if slot_file then                 -- The other mod's install first: its fix in the slot (a stand-in: our own pass-through named like its file)
      FTC._perform_server_setup = assert(loadstring('local prev, asked = ...; return function(self, ...) asked.n = asked.n + 1; return prev(self, ...) end',
            '@' .. slot_file))(FTC._perform_server_setup, asked)
   end
   local status = apply_fix('fish_trap_setup_destroyed')
   local status_log = table.concat(W.log or {}, ' / ')
   _G.stonehearth_ace = { water_signal = { register_water_change_listener = noop, unregister_water_change_listener = noop } }
   stonehearth.seasons = { get_current_season = function() return { id = 'spring' } end }
   local trap = ent('fish_trap')
   local c = setmetatable({ _entity = trap, _json = {}, _sv = {}, __saved_variables = datastore(), _is_create = true }, { __index = FTC })
   local r = { status = status, resets = 0 }
   radiant.entities.destroy_entity = function(e) if e == trap and e._valid then e._valid = false; c:destroy() end end   -- (the component's destroy runs)
   c._recalc_effective_water_volume = noop
   c.reset_trap = function() r.resets = r.resets + 1 end
   c._drop_trap, c._run_trip_effects = noop, noop
   r.result = outcome(pcall(c._perform_server_setup, c))
   r.trap_alive = trap._valid
   r.transform = c._transform_listener ~= nil
   r.season_kept = c._season_listener ~= nil
   r.n = stonehearth_expanded_ace._fish_trap_setup_destroyed or {}
   r.asked, r.log = asked.n, status_log
   return r
end
do
   local ace, fix = fish_case(off('fish_trap_setup_destroyed'), false), fish_case({}, false)
   expect(is_off(ace.status) and fix.status == nil, '118: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(not ace.trap_alive and ace.result:find('invalid entity', 1, true) ~= nil, '118: ACE: no water: the setup goes on with the destroyed trap (' .. ace.result .. ')')
   expect(not fix.trap_alive and fix.result == 'ok' and not fix.transform and not fix.season_kept and fix.resets == 0 and fix.n.gone == 1,
          '118: fixed: the setup stops, no listener left (' .. fix.result .. ')')
   ace, fix = fish_case(off('fish_trap_setup_destroyed'), true), fish_case({}, true)
   expect(ace.result == 'ok' and fix.result == 'ok' and ace.transform and fix.transform and ace.resets == 1 and fix.resets == 1 and fix.n.gone == 0,
          '118: a trap with water: set up as ACE does')
   local sd = fish_case({}, true, shifted(A .. '/components/fish_trap/fish_trap_component.lua'))
   expect(stood_down(sd.status), '118: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- D.0 (2026-12-12): the other mod installs first; ours takes the slot from its fix (the same edit) and never calls it
   local tk = fish_case({}, false, nil, 'aoc/patches/v1282_stab.lua')
   expect(tk.status == nil and tk.asked == 0 and not tk.trap_alive and tk.result == 'ok' and not tk.transform and tk.n.gone == 1
          and tk.log:find('; with another mod\'s fix present: ours replaced its fix of the same bug (v1282_stab.lua) in the slot', 1, true) ~= nil,
          '118 with the other mod first: ours takes the slot from the twin, never calls it (' .. tostring(tk.status) .. ', the twin called ' .. tk.asked .. 'x, ' .. tk.result .. ')')
   local tkw = fish_case({}, true, nil, 'aoc/patches/v1282_stab.lua')
   expect(tkw.status == nil and tkw.asked == 0 and tkw.result == 'ok' and tkw.transform and tkw.resets == 1, '118 with the other mod first: a trap with water: set up as ACE does')
   local om = fish_case({}, true, nil, 'other_mod/fish.lua')
   expect(stood_down(om.status) and om.asked == 1, '118: another mod\'s function in the slot: stands down: ' .. tostring(om.status))
end

-- 119 ---------------------------------------------------------------------------------------------------------------------
local HARVEST = 'stonehearth_ace/monkey_patches/ace_harvest_crop_adjacent.lua'
-- during: what happens during the harvest animation ('stays', 'destroyed', 'replaced', 'uncropped' = loses its crop component)
local function harvest_case(config, during, ace_src, slot_file)
   world(config)
   local HCA = load(K .. '/ai/actions/harvest_crop_adjacent.lua', 'stonehearth/ai/actions/harvest_crop_adjacent.lua')
   W.modules['stonehearth.ai.actions.harvest_crop_adjacent'] = HCA
   local ACEH = load(A .. '/monkey_patches/ace_harvest_crop_adjacent.lua', HARVEST, ace_src)
   W.modules['stonehearth_ace.monkey_patches.ace_harvest_crop_adjacent'] = ACEH
   mixin(HCA, ACEH)                                                   -- ACE's monkey patching
   local asked = { n = 0 }
   if slot_file then                 -- The other mod's install first: its fix in the slot (a stand-in: our own pass-through named like its file)
      HCA._harvest_one_time = assert(loadstring('local prev, asked = ...; return function(self, ...) asked.n = asked.n + 1; return prev(self, ...) end',
            '@' .. slot_file))(HCA._harvest_one_time, asked)
   end
   local status = apply_fix('harvest_crop_gone_ace')
   local status_log = table.concat(W.log or {}, ' / ')
   local r = { status = status, harvested = {}, executed = {} }
   local crop_comp = { is_megacrop = function() return false end, get_stacks_per_harvest = function() return 1 end }
   local crop = ent('crop', { _comps = { ['stonehearth:crop'] = crop_comp } })
   local other = ent('other_crop', { _comps = { ['stonehearth:crop'] = crop_comp } })
   local at = crop
   local field = { crop_at = function() return at end,
                   try_harvest_crop = function(_, _, x, z, count) r.harvested[#r.harvested + 1] = (at and at._name or 'nothing') .. '@' .. x .. ',' .. z .. 'x' .. count; return true end }
   local stacks = { get_stacks = function() return 1 end, get_max_stacks = function() return 10 end }
   local carrying = ent('basket', { _comps = { ['stonehearth:stacks'] = stacks } })
   radiant.entities.get_carrying = function() return carrying end
   local farmer = ent('farmer')
   local ai = { unprotect_argument = noop, abort = function(_, m) error('abort: ' .. m) end }
   function ai:execute(name, args)
      r.executed[#r.executed + 1] = name
      if name == 'stonehearth:run_effect' and args.effect == 'fiddle' then
         if during == 'destroyed' then crop._valid = false; at = nil
         elseif during == 'replaced' then at = other
         elseif during == 'uncropped' then crop._comps['stonehearth:crop'] = nil end
      end
   end
   local reserved = { modify = function(_, fn) fn({ subtract_point = noop, add_point = noop }) end }
   local h = setmetatable({ _log = nop_logger(), _entity = farmer, _crop = crop, _farmer_field = field, _location = Point3(3, 0, 4),
                            _origin = Point3(1, 0, 1), _spawn_count = 1,
                            _destination = { is_valid = function() return true end, get_reserved = function() return reserved end } }, { __index = HCA })
   h._is_same_crop = function() return true end
   h._move_to_next_available_crop = function(self) self._crop = nil end   -- (no further crop)
   r.result = outcome(pcall(h.run, h, ai, farmer, {}))
   r.harvested = table.concat(r.harvested, ';')
   r.dropped = table.concat(r.executed, ','):find('drop_carrying_now', 1, true) ~= nil
   r.n = stonehearth_expanded_ace._harvest_crop_gone_ace or {}
   r.asked, r.log = asked.n, status_log
   return r
end
do
   local ace, fix = harvest_case(off('harvest_crop_gone_ace'), 'stays'), harvest_case({}, 'stays')
   expect(is_off(ace.status) and fix.status == nil, '119: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result == 'ok' and fix.result == 'ok' and ace.harvested == 'crop@3,4x1' and fix.harvested == ace.harvested and not fix.dropped and fix.n.gone == 0,
          '119: the crop stays: harvested as ACE does (' .. fix.harvested .. ')')
   ace, fix = harvest_case(off('harvest_crop_gone_ace'), 'destroyed'), harvest_case({}, 'destroyed')
   expect(ace.result:find('invalid entity', 1, true) ~= nil, '119: ACE: a crop destroyed during the animation: a script error (' .. ace.result .. ')')
   expect(fix.result == 'ok' and fix.harvested == '' and not fix.dropped and fix.n.gone == 1, '119: fixed: nothing harvested, the loop ends, nothing dropped (' .. fix.result .. ')')
   ace, fix = harvest_case(off('harvest_crop_gone_ace'), 'replaced'), harvest_case({}, 'replaced')
   expect(ace.result == 'ok' and ace.harvested == 'other_crop@3,4x1', '119: ACE: the field\'s crop replaced during the animation: the other crop is harvested (' .. ace.harvested .. ')')
   expect(fix.result == 'ok' and fix.harvested == '' and not fix.dropped and fix.n.gone == 1, '119: fixed: not harvested (' .. fix.harvested .. ')')
   ace, fix = harvest_case(off('harvest_crop_gone_ace'), 'uncropped'), harvest_case({}, 'uncropped')
   expect(ace.result ~= 'ok' and ace.harvested == '', '119: ACE: the crop lost its crop component during the animation: a script error (' .. ace.result .. ')')
   expect(fix.result == 'ok' and fix.harvested == '' and not fix.dropped and fix.n.gone == 1, '119: fixed: no crop component: not harvested, no error (' .. fix.result .. ')')
   local sd = harvest_case({}, 'stays', shifted(A .. '/monkey_patches/ace_harvest_crop_adjacent.lua'))
   expect(stood_down(sd.status), '119: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- D.0 (2026-12-12): the other mod installs first; ours takes the slot from its fix (the same fix) and never calls it
   local V1464 = 'aoc/patches/v1464_harvestguard.lua'
   local tk = harvest_case({}, 'destroyed', nil, V1464)
   expect(tk.status == nil and tk.asked == 0 and tk.result == 'ok' and tk.harvested == '' and tk.n.gone == 1
          and tk.log:find('; with another mod\'s fix present: ours replaced its fix of the same bug (v1464_harvestguard.lua) in the slot', 1, true) ~= nil,
          '119 with the other mod first: ours takes the slot from the twin, never calls it (' .. tostring(tk.status) .. ', the twin called ' .. tk.asked .. 'x, ' .. tk.result .. ')')
   local tks = harvest_case({}, 'stays', nil, V1464)
   expect(tks.status == nil and tks.asked == 0 and tks.harvested == 'crop@3,4x1', '119 with the other mod first: the crop stays: harvested as ACE does')
   local tku = harvest_case({}, 'uncropped', nil, V1464)
   expect(tku.asked == 0 and tku.result == 'ok' and tku.harvested == '', '119 with the other mod first: no crop component: not harvested, no error')
   local tkd = harvest_case({}, 'stays', shifted(A .. '/monkey_patches/ace_harvest_crop_adjacent.lua'), V1464)
   expect(stood_down(tkd.status), '119 with the other mod first, a changed ACE file under the twin: stands down: ' .. tostring(tkd.status))
   local om = harvest_case({}, 'stays', nil, 'other_mod/harvest.lua')
   expect(stood_down(om.status) and om.asked == 1, '119: another mod\'s function in the slot: stands down: ' .. tostring(om.status))
end

-- 120 ---------------------------------------------------------------------------------------------------------------------
local WATER = 'stonehearth_ace/monkey_patches/ace_water_component.lua'
local NORMALIZE_SRC                                                   -- stock water_component.lua _normalize, its real lines
do
   local lines, keep, inside = {}, {}, false
   for l in (read(K .. '/components/water/water_component.lua') .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = l end
   for i, l in ipairs(lines) do
      if l:find('^function WaterComponent:_normalize%(') then inside = true end
      if inside then keep[#keep + 1] = l end
      if inside and l == 'end' then break end
   end
   NORMALIZE_SRC = 'local WaterComponent = {}\n' .. table.concat(keep, '\n') .. '\nreturn WaterComponent._normalize'
end
-- s: { height, index, empties (the top layer emptied), origin_dy (the origin moves: height and index shift), force }
-- slots: the other mod's install first: 'v1343' (its fix in the slot, a stand-in: our own pass-through named like its file),
-- 'v1343_v408' (and its writer wrappers on, a stand-in on _raise_layer), 'other' (another mod's function there)
local function water_case(config, s, ace_src, slots)
   world(config)
   local WC = {}
   W.modules['stonehearth.components.water.water_component'] = WC
   local ACEW = load(A .. '/monkey_patches/ace_water_component.lua', WATER, ace_src)
   W.modules['stonehearth_ace.monkey_patches.ace_water_component'] = ACEW
   mixin(WC, ACEW)
   local asked = { n = 0 }
   if slots then
      local file = slots == 'other' and 'other_mod/water.lua' or 'aoc/patches/v1343_steam.lua'
      WC._remove_from_region_impl = assert(loadstring('local prev, asked = ...; return function(...) asked.n = asked.n + 1; return prev(...) end',
            '@' .. file))(WC._remove_from_region_impl, asked)
      if slots == 'v1343_v408' then WC._raise_layer = twin_standin('v408_pairarea.lua', WC._raise_layer) end
   end
   local status = apply_fix('water_top_layer_height_ace')
   local status_log = table.concat(W.log or {}, ' / ')
   local normalize = assert(loadstring(NORMALIZE_SRC, '@stonehearth/components/water/water_component.lua'))()
   local empty = false
   local function boxed(get) return { get = get, modify = function(_, fn) fn({ subtract_region = function() if s.empties then empty = true end end,
                                                                            optimize = noop, empty = function() return empty end,
                                                                            copy_region = function() empty = false end }) end } end
   local w = setmetatable({ _sv = { height = s.height, _top_layer_index = s.index }, _location = Point3(0, 0, 0), _entity = ent('water') }, { __index = WC })
   w._sv.region = boxed(function() return {} end)
   w._sv._top_layer = boxed(function() return { intersects_region = function() return true end } end)
   w._get_layer = function() return {} end
   w._update_wetting_layer, w._update_destination = noop, noop
   w._move_to_new_origin = function(self) self._sv.height = self._sv.height + s.origin_dy; self._sv._top_layer_index = self._sv._top_layer_index + s.origin_dy end
   local raised = 0
   w._raise_layer = function() raised = raised + 1 end
   local region = { empty = function() return false end, contains = function() return s.origin_dy ~= nil end, translated = function() return {} end }
   local r = { status = status }
   r.result = outcome(pcall(w._remove_from_region_impl, w, region, false, s.force))
   r.height, r.index = w._sv.height, w._sv._top_layer_index
   r.normalize = outcome(pcall(normalize, w))
   r.raised = raised
   r.n = stonehearth_expanded_ace._water_top_layer_height_ace or {}
   r.asked, r.log = asked.n, status_log
   return r
end
do
   local s = { height = 3.4, index = 3, empties = true }
   local ace, fix = water_case(off('water_top_layer_height_ace'), s), water_case({}, s)
   expect(is_off(ace.status) and fix.status == nil, '120: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result == 'ok' and ace.index == 2 and ace.height == 3.4 and ace.normalize:find('error', 1, true) == 1,
          '120: ACE: the whole top layer removed: index 2, height 3.4, stock\'s _normalize asserts (' .. ace.normalize .. ')')
   expect(fix.result == 'ok' and fix.index == 2 and fix.height == 3 and fix.normalize == 'ok' and fix.n.lowered == 1,
          '120: fixed: height 3 (the top of the new top layer), _normalize passes (' .. tostring(fix.height) .. ', ' .. fix.normalize .. ')')
   s = { height = 3.4, index = 3, empties = true, origin_dy = -1 }
   ace, fix = water_case(off('water_top_layer_height_ace'), s), water_case({}, s)
   expect(ace.index == 1 and ace.normalize ~= 'ok' and fix.index == 1 and fix.height == 2 and fix.normalize == 'ok',
          '120: with an origin move: ACE asserts, fixed height ' .. tostring(fix.height) .. ' at index ' .. tostring(fix.index))
   s = { height = 3.4, index = 3, empties = false }
   ace, fix = water_case(off('water_top_layer_height_ace'), s), water_case({}, s)
   expect(ace.height == 3.4 and fix.height == 3.4 and fix.index == 3 and fix.normalize == 'ok' and fix.n.lowered == 0, '120: part of the top layer removed: as ACE')
   s = { height = 3, index = 3, empties = true, force = true }                 -- ACE's _lower_layer: the height already at the old index
   ace, fix = water_case(off('water_top_layer_height_ace'), s), water_case({}, s)
   expect(ace.normalize == 'ok' and fix.normalize == 'ok' and ace.height == fix.height and ace.index == fix.index and fix.n.lowered == 0 and fix.raised == ace.raised,
          '120: ACE\'s _lower_layer path: untouched (height ' .. tostring(fix.height) .. ', index ' .. tostring(fix.index) .. ')')
   local sd = water_case({}, { height = 3.4, index = 3, empties = true }, shifted(A .. '/monkey_patches/ace_water_component.lua'))
   expect(stood_down(sd.status), '120: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- (2026-12-12, D.0) a body already too high before the call (saved by a game without the fix) comes down too
   s = { height = 4.6, index = 3, empties = false }
   ace, fix = water_case(off('water_top_layer_height_ace'), s), water_case({}, s)
   expect(ace.height == 4.6 and ace.normalize ~= 'ok' and fix.height == 4 and fix.index == 3 and fix.normalize == 'ok' and fix.n.lowered == 1,
          '120: a body already broken before the call: ACE keeps 4.6 (asserts), fixed 4 (' .. tostring(fix.height) .. ', ' .. fix.normalize .. ')')
   -- D.0 (2026-12-12): the other mod installs first; ours takes the slot from its fix (the same fix) and never calls it
   s = { height = 3.4, index = 3, empties = true }
   local tk = water_case({}, s, nil, 'v1343')
   expect(tk.status == nil and tk.asked == 0 and tk.height == 3 and tk.index == 2 and tk.normalize == 'ok' and tk.n.lowered == 1
          and tk.log:find('; with another mod\'s fix present: ours replaced its fix of the same bug (v1343_steam.lua) in the slot', 1, true) ~= nil,
          '120 with the other mod first: ours takes the slot from the twin, never calls it (' .. tostring(tk.status) .. ', the twin called ' .. tk.asked .. 'x)')
   local v408 = water_case({}, s, nil, 'v1343_v408')
   expect(type(v408.status) == 'string' and v408.status:find('another mod\'s water volume cache (off by default) is on', 1, true) == 1 and v408.asked == 1,
          '120 with the other mod first and its fix on: ours stands down, the twin runs (' .. tostring(v408.status) .. ')')
   local tks = water_case({}, s, shifted(A .. '/monkey_patches/ace_water_component.lua'), 'v1343')
   expect(stood_down(tks.status), '120 with the other mod first, a changed ACE file under the twin: stands down: ' .. tostring(tks.status))
   local om = water_case({}, s, nil, 'other')
   expect(stood_down(om.status) and om.asked == 1, '120: another mod\'s function in the slot: stands down: ' .. tostring(om.status))
end

-- 122 ---------------------------------------------------------------------------------------------------------------------
local SLEEP = 'stonehearth_ace/ai/actions/sleeping/goto_sleep_action.lua'
local CAL_FILES = {   -- in load order (the calendar requires the alarm and the heap)
   { 'services/server/calendar/calendar_alarm.lua', 'services.server.calendar.calendar_alarm' },
   { 'lib/algorithms/binary_heap.lua', 'lib.algorithms.binary_heap' },
   { 'services/server/calendar/calendar_service.lua', 'stonehearth.services.server.calendar.calendar_service' },
}
local function sleep_case(config, storm_hour, ace_src, other_mode, start_t)
   world(config)
   for _, f in ipairs(CAL_FILES) do
      W.modules[f[2]] = load(K .. '/' .. f[1], 'stonehearth/' .. f[1])
      W.modules['stonehearth.' .. f[2]] = W.modules[f[2]]
   end
   local CA, Heap, CS = W.modules['services.server.calendar.calendar_alarm'], W.modules['lib.algorithms.binary_heap'],
                        W.modules['stonehearth.services.server.calendar.calendar_service']
   W.alarm_seq = 0
   W.create_controller = function(name, time, fn, persistent)
      assert(name == 'stonehearth:calendar:alarm', 'unexpected controller ' .. tostring(name))
      local a = CA()
      a._sv, a.__saved_variables = {}, datastore()
      a:initialize()
      a:create(time, fn, persistent)
      W.alarm_seq = W.alarm_seq + 1
      a._test_seq = W.alarm_seq
      return a
   end
   W.modules['stonehearth_ace.ai.lib.sleeping_lib'] = {
      get_bedtime = function(e, is_end) return (is_end and 6 or 22) * 3600 + (e._id % 7) * 600 end,
      get_current_sleepiness = function() return 30, 30, false end,
   }
   W.modules['stonehearth/ai/actions/sleeping/goto_sleep_action.lua'] = load(A .. '/ai/actions/sleeping/goto_sleep_action.lua', SLEEP, ace_src)
   local GS = W.modules['stonehearth/ai/actions/sleeping/goto_sleep_action.lua']._base_action
   local m = load_mod()                                                -- (file load: ACE's start_thinking read here)
   local v1420 = { calls = 0 }
   if other_mode then
      _G.aoc = {}
      if other_mode == 'v1420' then                                     -- The other mod's install: a pass-through in the twin's file
         local inner = GS.start_thinking
         GS.start_thinking = twin_standin('v1420_sleep_alarms.lua', function(...) v1420.calls = v1420.calls + 1; return inner(...) end)
         v1420.fn = GS.start_thinking
      end
   end
   if other_mode == 'ours_first' then _G.aoc = {} end
   local status = m._late_test.sleep_alarm_sweep_ace()
   if other_mode == 'ours_first' then                                    -- The other mod installs after our apply: the twin reads the file of
      v1420.v837_ok = same_src(GS.start_thinking, 'stonehearth_ace/')  -- GoToSleep:start_thinking, then the twin wraps ACE's
      if same_src(GS.start_thinking, SLEEP) then
         local inner = GS.start_thinking
         GS.start_thinking = twin_standin('v1420_sleep_alarms.lua', function(...) v1420.calls = v1420.calls + 1; return inner(...) end)
         v1420.fn = GS.start_thinking
      end
   end
   for _, fn in ipairs(W.loop or {}) do fn() end                       -- the first game loop
   local cal = CS()                                                    -- (__init: the unit durations)
   cal.__saved_variables = datastore()
   cal._sv = { seconds_today = start_t or 0, _past_alarms = {}, _future_alarms = Heap(), date = { day = 0, month = 1, year = 1000 } }
   local step_now = 0
   local intervals = 0
   cal.set_interval = function() intervals = intervals + 1; return { destroy = noop } end
   stonehearth.calendar = cal
   radiant.entities.get_resource = function() return 50 end
   radiant.entities.get_observer = function() return { is_asleep = function() return false end } end
   local calls = {}                                                     -- (step, sleeper) of every _rethink: alarms, starts
   local ace_rethink = GS._rethink
   local seed = 12345
   local function rnd(n) seed = (seed * 1103515245 + 12345) % 2147483648; return seed % n + 1 end
   local acts = {}
   local in_fire, chain, chained = 0, false, {}
   local rethink
   GS._rethink = function(self, ...)
      calls[#calls + 1] = step_now .. ':' .. tostring(self._entity and self._entity._id)
      local id = self._entity and self._entity._id or 0
      if chain and in_fire > 0 and (id + step_now) % 3 == 0 and not chained[id .. ':' .. step_now] then   -- (once each)
         chained[id .. ':' .. step_now] = true                          -- an alarm's re-think stops and restarts a sleeper:
         local j = (id * 7 + step_now) % 20 + 1                         -- itself, or one with no bedtime in this second (the
         local x = acts[j]                                              -- order among one second's alarms is the heap's, not
         local now = stonehearth.calendar._sv.seconds_today             -- defined, so who runs first there may differ)
         if x.a == self or (x.a._bedtime_start ~= now and x.a._bedtime_end ~= now) then
            chain = false
            rethink(j)
            chain = true
         end
      end
      return ace_rethink(self, ...)
   end
   local fires = 0
   local ace_fire = CA.fire
   CA.fire = function(self, ...) fires = fires + 1; in_fire = in_fire + 1; local r = ace_fire(self, ...); in_fire = in_fire - 1; return r end
   local ai = { set_debug_progress = noop, set_utility = noop, set_think_output = noop, clear_think_output = noop }
   local res = { get_max_value = function() return 100 end }
   for i = 1, 20 do
      local e = ent('sleeper' .. i, { _comps = { ['stonehearth:expendable_resources'] = res } })
      acts[i] = { a = setmetatable({}, { __index = GS }), e = e }
      acts[i].a:start_thinking(ai, e, {})
   end
   rethink = function(i) local x = acts[i]; x.a:stop_thinking(ai, x.e, {}); x.a:start_thinking(ai, x.e, {}) end
   chain = true
   local others = 0
   for h = 0, 23, 3 do cal:set_persistent_alarm(h * 3600 + 1800, function() others = others + 1 end) end   -- other owners' alarms
   if storm_hour then cal:set_alarm(storm_hour * 3600, function() for k = 1, 400 do rethink(rnd(20)) end end) end
   local max_entries = 0
   for day = 1, 2 do
      for t = (day == 1 and start_t or 0), 86400 - 600, 600 do
         step_now = step_now + 1
         if t == 0 and day > 1 then cal:_reset_all_alarms() end        -- (the hour wrap 23 -> 0, calendar_service.lua:531-533)
         cal._sv.seconds_today = t
         cal:_fire_alarms()
         for k = 1, 10 do rethink(rnd(20)) end
         local entries = cal._sv._future_alarms:getSize() + #cal._sv._past_alarms
         if entries > max_entries then max_entries = entries end
      end
   end
   CA.fire = ace_fire
   GS._rethink = ace_rethink
   local by_step, steps = {}, {}                                       -- each step's calls sorted (the heap keeps no order within a second)
   for _, f in ipairs(calls) do
      local s, id = f:match('^(%d+):(.*)$')
      if not by_step[s] then by_step[s] = {}; steps[#steps + 1] = s end
      table.insert(by_step[s], id)
   end
   local parts = {}
   for _, s in ipairs(steps) do table.sort(by_step[s]); parts[#parts + 1] = s .. '=' .. table.concat(by_step[s], ',') end
   local S = stonehearth_expanded_ace._sleep_alarm_sweep_ace or {}
   return { status = status, log = table.concat(parts, ';'), calls = #calls, fires = fires, intervals = intervals, max = max_entries,
            others = others, xerr = W.xerr and #W.xerr or 0, xerr1 = W.xerr and W.xerr[1] or '', S = S, v1420 = v1420,
            ours = same_src(GS.start_thinking, 'stonehearth_expanded_ace_server.lua'), stand_in = GS.start_thinking == v1420.fn,
            lines = table.concat(W.log or {}, ' / ') }
end
for _, storm in ipairs({ false, 13, 22 }) do
   local ace, fix = sleep_case(off('sleep_alarm_sweep_ace'), storm or nil), sleep_case({}, storm or nil)
   local tag = storm and (' (with an alarm at ' .. storm .. ':00 that makes 400 re-thinks)') or ''
   expect(is_off(ace.status) and fix.status == nil and fix.ours, '122: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.xerr == 0 and fix.xerr == 0, '122: no alarm errors: ' .. ace.xerr1 .. ' / ' .. fix.xerr1 .. tag)
   expect(ace.calls > 1000 and ace.others == 16 and fix.others == 16 and ace.log == fix.log and ace.intervals == fix.intervals,
          string.format('122: every task\'s alarm callback runs at the same step as in ACE (%d / %d re-thinks, %d / %d bedtime timers)%s',
                ace.calls, fix.calls, ace.intervals, fix.intervals, tag))
   expect(ace.max > 1500, '122 ACE: thousands of dead alarms in the calendar\'s lists: ' .. ace.max .. tag)
   expect(fix.max < 80 and fix.S.groups > 0 and fix.S.groups <= 30 and fix.S.joins > 1000,
          string.format('122 fixed: %d shared alarms, %d joins, %d own; at most %d entries (ACE %d)%s', fix.S.groups, fix.S.joins,
                fix.S.own, fix.max, ace.max, tag))
   if not storm then
      expect(fix.S.own <= 40, '122 fixed: without re-thinks in a bedtime\'s own second few tasks need an alarm of their own: ' .. fix.S.own)
   end
   if storm == 22 then
      expect(fix.S.own > 0, '122 fixed: re-thinks in a bedtime\'s own second after its shared alarm went off get alarms of their own: ' .. fix.S.own)
   end
end
do   -- sleepers that start after their bedtimes (groups made in the past list): the same, and they share
   local ace, fix = sleep_case(off('sleep_alarm_sweep_ace'), nil, nil, nil, 7 * 3600), sleep_case({}, nil, nil, nil, 7 * 3600)
   expect(fix.xerr == 0 and ace.log == fix.log and ace.intervals == fix.intervals and fix.S.own <= 40 and fix.max < 80,
          string.format('122: sleepers starting at 7:00 (after their wake-up times): the same callbacks as ACE, %d own alarms, at most %d entries', fix.S.own, fix.max))
end
do   -- the shared alarm itself, on the real calendar: a member stopped while it fires is skipped (as a dead alarm); a task
     -- that joins while its bedtime fires gets its own alarm, which fires in the same pass (as ACE's new alarm would)
   sleep_case({}, nil)
   local bedtime_alarm = stonehearth_expanded_ace._sleep_bedtime_alarm
   local cal = stonehearth.calendar
   cal._sv.seconds_today = 100
   cal:_reset_all_alarms()
   local ran, h = {}, {}
   h[1] = bedtime_alarm(500, function() ran[#ran + 1] = 1; h[2]:destroy()
                                        h[4] = h[4] or bedtime_alarm(500, function() ran[#ran + 1] = 4 end) end)
   h[2] = bedtime_alarm(500, function() ran[#ran + 1] = 2 end)
   h[3] = bedtime_alarm(500, function() ran[#ran + 1] = 3; error('boom') end)
   h[5] = bedtime_alarm(500, function() ran[#ran + 1] = 5 end)
   local S = stonehearth_expanded_ace._sleep_alarm_sweep_ace
   local groups0, own0 = S.groups, S.own
   W.xerr = nil
   cal._sv.seconds_today = 500
   cal:_fire_alarms()
   expect(table.concat(ran, ',') == '1,3,5,4' and S.groups == groups0 and S.own == own0 + 1 and W.xerr and #W.xerr == 1,
          '122: a stopped member is skipped, an error stays in its own callback, a task joining while its bedtime fires gets its own alarm that fires in the same pass: '
          .. table.concat(ran, ',') .. ' / own ' .. (S.own - own0) .. ' / errors ' .. (W.xerr and #W.xerr or 0))
   ran = {}
   local h6 = bedtime_alarm(500, function() ran[#ran + 1] = 6 end)   -- in the same second, after the pass: its own alarm
   cal:_fire_alarms()
   cal._sv.seconds_today = 600
   local h7 = bedtime_alarm(500, function() ran[#ran + 1] = 7 end)   -- after its time: joins the shared one in the past list
   cal:_fire_alarms()
   expect(table.concat(ran, ',') == '6' and S.own == own0 + 2, '122: a task made later in the same second fires at the next pass; one made after the second waits: ' .. table.concat(ran, ','))
   ran = {}
   cal._sv.seconds_today = 0
   cal:_reset_all_alarms()
   cal:_fire_alarms()
   cal._sv.seconds_today = 500
   cal:_fire_alarms()
   table.sort(ran)
   expect(table.concat(ran, ',') == '1,3,4,5,6,7', '122: next day every live task fires once, the stopped one not: ' .. table.concat(ran, ','))
end
do
   local sd = sleep_case({}, nil, shifted(A .. '/ai/actions/sleeping/goto_sleep_action.lua'))
   expect(stood_down(sd.status), '122: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- with the other mod: in at the first game loop; over the twin (never called), or over ACE's own function
   local ace = sleep_case(off('sleep_alarm_sweep_ace'), 22)
   for _, mode in ipairs({ 'v1420', 'plain', 'ours_first' }) do
      local r = sleep_case({}, 22, nil, mode)
      expect(r.status == nil and r.ours and r.v1420.calls == 0 and r.log == ace.log and r.max < 80,
             '122 with the other mod (' .. mode .. '): ours in at the first game loop, the same callbacks as ACE, the twin never called: ' .. r.lines)
      expect(r.lines:find('went in at the first game loop' .. (mode ~= 'plain' and ', in place of its fix of the same bug (v1420_sleep_alarms.lua) in GoToSleep:start_thinking' or ''), 1, true) ~= nil,
             '122 with the other mod (' .. mode .. '): the log says so: ' .. r.lines)
      if mode == 'ours_first' then
         expect(r.v1420.v837_ok == true, '122 with the other mod, ours applied first: the other mod\'s fix still finds ACE\'s start_thinking at its install')
      end
   end
   local r = sleep_case({}, nil, shifted(A .. '/ai/actions/sleeping/goto_sleep_action.lua'), 'v1420')
   expect(r.stand_in and not r.ours, '122 with the other mod: a changed ACE file at file load: the twin keeps its slot: ' .. tostring(r.status) .. ' / ' .. r.lines)
end

-- 123 ---------------------------------------------------------------------------------------------------------------------
local CREATION = 'stonehearth_ace/monkey_patches/ace_game_creation_service.lua'
local CREATION_SRC                                                    -- ACE's file, create_camp_command's body blanked at the same span
do
   local lines, first, last = {}, nil, nil
   for l in (read(A .. '/monkey_patches/ace_game_creation_service.lua') .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = l end
   for i, l in ipairs(lines) do
      if not first and l:find('^function AceGameCreationService:create_camp_command%(') then first = i end
      if first and not last and i > first and l == 'end' then last = i end
   end
   assert(first and last, 'create_camp_command not found in ACE\'s file')
   local trigger
   for i = first + 1, last - 1 do
      if lines[i]:find("radiant.events.trigger(radiant, 'stonehearth_ace:player_camp_placed', player_id)", 1, true) then trigger = i end
   end
   assert(trigger, 'ACE\'s create_camp_command no longer fires stonehearth_ace:player_camp_placed')
   for i = first + 1, last - 1 do lines[i] = '' end
   lines[first + 1] = "   if pt == 'fail' then error('camp placement failed') end"
   lines[first + 2] = "   local player_id = session.player_id"
   lines[trigger] = "   radiant.events.trigger(radiant, 'stonehearth_ace:player_camp_placed', player_id)   -- (ACE's line, at its place)"
   lines[last - 1] = "   return { random_town_name = 'Brightwood' }"
   CREATION_SRC = table.concat(lines, '\n')
end
-- other mod: nil (no other mod), 'installed' (the other mod there, ACE's function in the slot), 'v757' (the other mod's stand-in holds the slot,
-- applied before), 'v1145' (the other mod's guard stand-in around ACE's), 'v757_after' (the twin's stand-in wraps it after us)
local function pets_case(config, pt, src, other_mod)
   world(config)
   radiant.events.trigger = function(obj, ev, ...)                    -- radiant.events: listeners of that object and event, now
      for _, l in ipairs(W.listeners) do
         if l.alive and l.obj == obj and l.ev == ev then l.fn(...) end
      end
   end
   local GCS = {}
   W.modules['stonehearth.services.server.game_creation.game_creation_service'] = GCS
   local ACEG = load(nil, CREATION, src or CREATION_SRC)
   W.modules['stonehearth_ace.monkey_patches.ace_game_creation_service'] = ACEG
   mixin(GCS, ACEG)
   local released_by_other = 0
   local function twin_757(inner)                                       -- drops the list after the call, as a the twin would
      return twin_standin('v733_memory.lua', function(self, session, ...)
         local r = inner(self, session, ...)
         if self._reembark_pets[session.player_id] ~= nil then released_by_other = released_by_other + 1 end
         self._reembark_pets[session.player_id] = nil
         return r
      end)
   end
   if other_mod then _G.aoc = {} end
   if other_mod == 'v757' then GCS.create_camp_command = twin_757(GCS.create_camp_command) end
   if other_mod == 'v1145' or other_mod == 'v1145_v757' then GCS.create_camp_command = twin_standin('v1145_dashguards2.lua', GCS.create_camp_command) end
   if other_mod == 'v1145_v757' then GCS.create_camp_command = twin_757(GCS.create_camp_command) end
   local status = apply_fix('reembark_pets_release')
   local status_log = table.concat(W.log or {}, ' / ')
   if other_mod == 'v757_after' then GCS.create_camp_command = twin_757(GCS.create_camp_command) end
   local pa, pb = ent('pet_a'), ent('pet_b')
   local gcs = setmetatable({ _reembark_pets = { A = { pa }, B = { pb } } }, { __index = GCS })
   stonehearth.game_creation = gcs
   local r = { status = status }
   r.result = outcome(pcall(gcs.create_camp_command, gcs, { player_id = 'A' }, {}, pt))
   r.a, r.b = gcs._reembark_pets.A ~= nil, gcs._reembark_pets.B ~= nil
   r.pets_alive = pa._valid and pb._valid
   r.n = stonehearth_expanded_ace._reembark_pets_release or {}
   r.by_other = released_by_other
   r.slot_ace = same_src(GCS.create_camp_command, CREATION)
   r.log = status_log
   return r
end
do
   local ace, fix = pets_case(off('reembark_pets_release'), 'ok'), pets_case({}, 'ok')
   expect(is_off(ace.status) and fix.status == nil, '123: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result == 'ok' and ace.a and ace.b, '123: ACE: the player\'s pet list stays after the camp is placed')
   expect(fix.result == 'ok' and not fix.a and fix.b and fix.pets_alive and fix.n.released == 1, '123: fixed: dropped (the pets live on; another player\'s list stays)')
   expect(fix.slot_ace, '123: create_camp_command stays ACE\'s own function (the drop listens to ACE\'s camp-placed event)')
   fix = pets_case({}, 'fail')
   expect(fix.result:find('camp placement failed', 1, true) ~= nil and fix.a and fix.n.released == 0, '123: a failed placement keeps the list')
   local sd = pets_case({}, 'ok', '\n' .. CREATION_SRC)
   expect(stood_down(sd.status), '123: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- other0992-fixes: the other mod installed is not enough; only the other mod's fix in the slot stands it down
   fix = pets_case({}, 'ok', nil, 'installed')
   expect(fix.status == nil and not fix.a and fix.b and fix.n.released == 1 and not fix.log:find('v733_memory.lua', 1, true), '123: the other mod installed, the twin not in the slot (the other mod skipped it): applies and drops (' .. tostring(fix.status) .. ')')
   -- D.0 (2026-12-12): the other mod installs first; ours goes over its fix (the same fix) without a slot: ours drops the list
   -- inside ACE's call, the twin then finds none
   fix = pets_case({}, 'ok', nil, 'v757')
   expect(fix.status == nil and fix.result == 'ok' and not fix.a and fix.b and fix.n.released == 1 and fix.by_other == 0
          and fix.log:find('ours drops the list inside ACE\'s call, before its fix of the same bug (v733_memory.lua) looks', 1, true) ~= nil,
          '123 with the other mod first: the twin in the slot: ours drops the list first, the twin finds none (' .. tostring(fix.status) .. ', by the other mod ' .. fix.by_other .. ')')
   fix = pets_case({}, 'ok', nil, 'v1145_v757')
   expect(fix.status == nil and not fix.a and fix.n.released == 1 and fix.by_other == 0, '123 with the other mod first: the twin over the twin: ours drops it first (' .. tostring(fix.status) .. ')')
   fix = pets_case({}, 'fail', nil, 'v757')
   expect(fix.a and fix.n.released == 0 and fix.by_other == 0, '123 with the other mod first: a failed placement keeps the list')
   fix = pets_case({}, 'ok', '\n' .. CREATION_SRC, 'v757')
   expect(stood_down(fix.status), '123 with the other mod first, a changed ACE file under the twin: stands down: ' .. tostring(fix.status))
   fix = pets_case({}, 'ok', nil, 'v1145')
   expect(fix.status == nil and not fix.a and fix.b and fix.n.released == 1, '123: the other mod\'s guard around ACE\'s function: applies and drops (' .. tostring(fix.status) .. ')')
   fix = pets_case({}, 'ok', nil, 'v757_after')
   expect(fix.status == nil and fix.result == 'ok' and not fix.a and fix.b and fix.n.released == 1 and fix.by_other == 0,
          '123: the twin wrapped on after this: both run, the list dropped once, the other player\'s kept')
end

-- 124 ---------------------------------------------------------------------------------------------------------------------
local VINE = 'stonehearth_ace/components/vine/vine_component.lua'
-- v: { model (a saved model), daytime }, transitions: the transition steps given to _update_season in turn
local function vine_case(config, v, transitions, ace_src)
   world(config)
   local VC = load(A .. '/components/vine/vine_component.lua', VINE, ace_src)
   W.modules['stonehearth_ace.components.vine.vine_component'] = VC
   if v.other_mod then VC.post_activate = twin_standin('v1490_vine_season.lua', VC.post_activate) end   -- The other mod's install first: its fix
   local status = apply_fix('vine_season_first_model')
   local status_log = table.concat(W.log or {}, ' / ')
   stonehearth.calendar.is_daytime = function() return v.daytime == true end
   local vine = setmetatable({ __saved_variables = datastore(), _sv = {
      render_options = { faces = { side = { model = v.model }, top = { model = v.model } },
                         seasonal_model_switcher = { ['*'] = { spring = 'spring', autumn = 'autumn' } } },
      _render_models = { side = { spring = 'side_spring.qb', autumn = 'side_autumn.qb' }, top = { spring = 'top_spring.qb', autumn = 'top_autumn.qb' } },
      _switch_season_time = 0.6 } }, { __index = VC })
   local r = { status = status, models = {} }
   for _, t in ipairs(transitions) do
      local ok, err = pcall(vine._update_season, vine, t)
      if not ok then r.err = tostring(err) end
      r.models[#r.models + 1] = tostring(vine._sv.render_options.faces.side.model) .. '/' .. tostring(vine._sv.render_options.faces.top.model)
   end
   r.models = table.concat(r.models, ' ')
   r.n = stonehearth_expanded_ace._vine_season_first_model or {}
   r.log = status_log
   return r
end
do
   local steps = { { from = 'spring', to = 'autumn', t = 0.3 }, { from = 'spring', to = 'autumn', t = 0.7 } }
   local ace, fix = vine_case(off('vine_season_first_model'), {}, steps), vine_case({}, {}, steps)
   expect(is_off(ace.status) and fix.status == nil, '124: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.err == nil and ace.models == 'nil/nil side_autumn.qb/top_autumn.qb', '124: ACE: made before its switch point: no model until the switch (' .. ace.models .. ')')
   expect(fix.err == nil and fix.models == 'side_spring.qb/top_spring.qb side_autumn.qb/top_autumn.qb' and fix.n.given == 1,
          '124: fixed: the season it switches from, then the switch (' .. fix.models .. ')')
   local day = { { from = 'spring', to = 'autumn', t = 0.7 } }
   ace, fix = vine_case(off('vine_season_first_model'), { daytime = true }, day), vine_case({}, { daytime = true }, day)
   expect(ace.models == 'nil/nil' and fix.models == 'side_spring.qb/top_spring.qb', '124: made in daytime past its switch point: ACE ' .. ace.models .. ', fixed ' .. fix.models)
   ace, fix = vine_case(off('vine_season_first_model'), { model = 'saved.qb' }, steps), vine_case({}, { model = 'saved.qb' }, steps)
   expect(ace.models == fix.models and fix.models == 'saved.qb/saved.qb side_autumn.qb/top_autumn.qb' and fix.n.given == 0, '124: a loaded vine keeps its saved model: as ACE (' .. fix.models .. ')')
   local sd = vine_case({}, {}, steps, shifted(A .. '/components/vine/vine_component.lua'))
   expect(stood_down(sd.status), '124: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- D.0 (2026-12-12): the other mod installs first; its fix sits after post_activate, another slot: ours applies beside it
   local av = vine_case({}, { other_mod = true }, steps)
   expect(av.status == nil and av.models == 'side_spring.qb/top_spring.qb side_autumn.qb/top_autumn.qb' and av.n.given == 1
          and av.log:find('before its fix of the same bug (v1490_vine_season.lua) looks', 1, true) ~= nil,
          '124 with the other mod first: the twin on post_activate: ours applies beside it (' .. tostring(av.status) .. ', ' .. av.models .. ')')
   local avs = vine_case({}, { other_mod = true }, steps, shifted(A .. '/components/vine/vine_component.lua'))
   expect(stood_down(avs.status), '124 with the other mod first, a changed ACE file: stands down: ' .. tostring(avs.status))
end

-- 125 ---------------------------------------------------------------------------------------------------------------------
local JOB_INFO = 'stonehearth_ace/monkey_patches/ace_job_info_controller.lua'
-- slots: the other mod's install first, the files whose stand-ins sit in the slot, innermost first (our own pass-throughs named like
-- the other mod's files; each records how often it ran and whether the recipe still had the turnip name when it did)
local function recipe_case(config, recipe_file, ace_src, slots)
   world(config)
   local JIC = {}
   W.modules['stonehearth.services.server.job.job_info_controller'] = JIC
   local ACEJ = load(A .. '/monkey_patches/ace_job_info_controller.lua', JOB_INFO, ace_src)
   W.modules['stonehearth_ace.monkey_patches.ace_job_info_controller'] = ACEJ
   mixin(JIC, ACEJ)
   local seen = {}
   for _, file in ipairs(slots or {}) do
      local rec = { n = 0, turnip = 0 }
      seen[file:match('([^/]+)%.lua$')] = rec
      JIC._initialize_recipe_data = assert(loadstring('local prev, rec = ...; return function(self, key, data, ...) rec.n = rec.n + 1; '
            .. 'if type(data) == "table" and tostring(data.recipe_name):find("turnip_shooter_recipe", 1, true) then rec.turnip = rec.turnip + 1 end; '
            .. 'return prev(self, key, data, ...) end', '@' .. file))(JIC._initialize_recipe_data, rec)
   end
   local status = apply_fix('engineer_recipe_texts')
   local status_log = table.concat(W.log or {}, ' / ')
   local data = json_decode(read(A .. '/jobs/engineer/recipes/' .. recipe_file))
   data.workshop = nil                                                -- (the workshop's catalog entry is not the point here)
   local ctrl = setmetatable({ _all_recipes = {}, _craftable_recipes = {}, _sv = { alias = 'stonehearth:jobs:engineer' } }, { __index = JIC })
   local r = { status = status }
   r.result = outcome(pcall(JIC._initialize_recipe_data, ctrl, 'ranged_weapons:turnip_shooter', data))
   r.name, r.description, r.flavor = data.recipe_name, data.description, data.flavor
   r.n = stonehearth_expanded_ace._engineer_recipe_texts or {}
   r.seen, r.log = seen, status_log
   return r
end
do
   local en = read(A .. '/locales/en.json')
   local key = 'i18n(stonehearth_ace:jobs.engineer.recipes.'
   for _, rf in ipairs({ { 'gourd_shooter_recipe.json', 'gourd_shooter_recipe' }, { 'potato_shooter_recipe.json', 'potato_shooter_recipe' } }) do
      local ace, fix = recipe_case(off('engineer_recipe_texts'), rf[1]), recipe_case({}, rf[1])
      expect(is_off(ace.status) and fix.status == nil, '125: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
      expect(ace.result == 'ok' and ace.name == key .. 'turnip_shooter_recipe.recipe_name)' and ace.flavor == key .. 'turnip_shooter_recipe.flavor)',
             '125: ACE: ' .. rf[1] .. ' shows the Turnip Thrower\'s texts (' .. tostring(ace.name) .. ')')
      expect(fix.result == 'ok' and fix.name == key .. rf[2] .. '.recipe_name)' and fix.description == key .. rf[2] .. '.description)'
             and fix.flavor == key .. rf[2] .. '.flavor)' and fix.n.renamed == 1, '125: fixed: its own texts (' .. tostring(fix.name) .. ')')
      expect(en:find('"' .. rf[2] .. '": {\n%s*"recipe_name": "[^"]+",\n%s*"description": "[^"]+",\n%s*"flavor": "[^"]+"') ~= nil,
             '125: ACE\'s en.json has ' .. rf[2] .. ' recipe_name / description / flavor')
   end
   local turnip = recipe_case({}, 'turnip_shooter_recipe.json')
   expect(turnip.name == key .. 'turnip_shooter_recipe.recipe_name)' and turnip.n.renamed == 0, '125: the Turnip Thrower keeps its texts')
   local sd = recipe_case({}, 'gourd_shooter_recipe.json', shifted(A .. '/monkey_patches/ace_job_info_controller.lua'))
   expect(stood_down(sd.status), '125: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- D.0 (2026-12-12): the other mod installs first: the twin (another bug, load cost) on ACE's body, the twin (the same fix) over it;
   -- ours goes over both and renames before the call, so the twin sees the recipe's own texts and the twin still runs
   local V788, V1321 = 'aoc/patches/v788_recipeproduct.lua', 'aoc/patches/v1321_data.lua'
   local both = recipe_case({}, 'gourd_shooter_recipe.json', nil, { V788, V1321 })
   expect(both.status == nil and both.result == 'ok' and both.name == key .. 'gourd_shooter_recipe.recipe_name)' and both.flavor == key .. 'gourd_shooter_recipe.flavor)'
          and both.n.renamed == 1 and both.seen.v1321_data.n == 1 and both.seen.v1321_data.turnip == 0 and both.seen.v788_recipeproduct.n == 1
          and both.log:find('ours goes over its fix of the same bug (v1321_data.lua) and renames first', 1, true) ~= nil,
          '125 with the other mod first: ours over the twin over the twin renames first: the twin sees the own texts, the twin runs (' .. tostring(both.status) .. ', '
          .. tostring(both.name) .. ', the twin ' .. both.seen.v1321_data.n .. 'x / turnip ' .. both.seen.v1321_data.turnip .. 'x, the twin ' .. both.seen.v788_recipeproduct.n .. 'x)')
   local alone = recipe_case({}, 'potato_shooter_recipe.json', nil, { V788 })
   expect(alone.status == nil and alone.name == key .. 'potato_shooter_recipe.recipe_name)' and alone.seen.v788_recipeproduct.n == 1
          and alone.log:find('ours goes over its fix of another bug (v788_recipeproduct.lua, load cost)', 1, true) ~= nil,
          '125 with the twin alone (mods.aoc.v1321_fix = false): ours goes over it and fixes the texts (' .. tostring(alone.status) .. ')')
   local tt = recipe_case({}, 'turnip_shooter_recipe.json', nil, { V788, V1321 })
   expect(tt.status == nil and tt.name == key .. 'turnip_shooter_recipe.recipe_name)' and tt.n.renamed == 0 and tt.seen.v788_recipeproduct.n == 1,
          '125 with the other mod first: the Turnip Thrower keeps its texts')
   local sda = recipe_case({}, 'gourd_shooter_recipe.json', shifted(A .. '/monkey_patches/ace_job_info_controller.lua'), { V788, V1321 })
   expect(stood_down(sda.status), '125 with the other mod first, a changed ACE file under the twin: stands down: ' .. tostring(sda.status))
   local om = recipe_case({}, 'gourd_shooter_recipe.json', nil, { 'other_mod/recipes.lua' })
   expect(stood_down(om.status) and om.seen.recipes.n == 1, '125: another mod\'s function in the slot: stands down: ' .. tostring(om.status))
end

-- 143 ---------------------------------------------------------------------------------------------------------------------
local DIALOG = 'stonehearth/services/server/game_master/controllers/encounters/dialog_tree_encounter.lua'
local ELBEZAR = A .. '/data/gm/campaigns/candledark_ace/arcs/trigger/encounters/return_quest/elbezar_return.json'
local function elbezar_case(config, choices, stock_src, slot_file)
   world(config)
   local DTE = load(K .. '/services/server/game_master/controllers/encounters/dialog_tree_encounter.lua', DIALOG, stock_src)
   W.modules['stonehearth.services.server.game_master.controllers.encounters.dialog_tree_encounter'] = DTE
   local asked = { n = 0, yes = 0 }
   if slot_file then                 -- The other mod's install first: its fix in the slot (a stand-in: our own pass-through named like its file)
      DTE._on_dialog_tree_choice = assert(loadstring('local prev, asked = ...; return function(self, s, r, choice, ...) asked.n = asked.n + 1; '
            .. 'if tostring(choice):find("rejection.choice_000", 1, true) then asked.yes = asked.yes + 1 end; return prev(self, s, r, choice, ...) end',
            '@' .. slot_file))(DTE._on_dialog_tree_choice, asked)
   end
   local status = apply_fix('elbezar_return_edge')
   local status_log = table.concat(W.log or {}, ' / ')
   local info = json_decode(read(ELBEZAR)).dialog_tree_info
   local r = { status = status, edges = {}, pages = {} }
   local function bulletin()
      local b = { data = nil }
      function b:set_data(d) self.data = d; r.pages[#r.pages + 1] = d.dialog_title:match('dialog_nodes%.([%w_]+)%.') end
      function b:get_data() return self.data end
      for _, m in ipairs({ 'set_ui_view', 'set_callback_instance', 'set_type', 'set_sticky', 'set_keep_open', 'set_close_on_handle', 'add_i18n_data' }) do
         b[m] = function(self) return self end
      end
      return b
   end
   stonehearth.bulletin_board.post_bulletin = function() return bulletin() end
   local ctx = { player_id = 'A', get = function() return nil end,
                 arc = { trigger_next_encounter = function()
                            local e = r.enc._sv.resolved_out_edge   -- ACE 0.9.6.23's msg3: trigger_many (gift + season override offer)
                            if type(e) == 'table' then e = table.concat(e.out_edges or {}, '+') end
                            r.edges[#r.edges + 1] = e
                         end, terminate = function() r.terminated = true end } }
   local enc = setmetatable({ __saved_variables = datastore(), _sv = { ctx = ctx, dialog_tree = info.nodes } }, { __index = DTE })
   r.enc = enc
   enc:_transition_to_node(info.start_node)
   local prefix = 'i18n(stonehearth_ace:data.gm.campaigns.candledark_ace.elbezar_return.dialog_tree_info.dialog_nodes.'
   for _, c in ipairs(choices) do
      if enc._sv.bulletin then
         local ok, err = pcall(enc._on_dialog_tree_choice, enc, {}, {}, prefix .. c .. ')')
         if not ok then r.err = tostring(err) end
      end
   end
   r.edges, r.pages = table.concat(r.edges, ','), table.concat(r.pages, ',')
   r.n = stonehearth_expanded_ace._elbezar_return_edge or {}
   r.asked, r.log = asked, status_log
   return r
end
do
   local yes_after_no = { 'msg1.choice_001', 'rejection.choice_000', 'msg2.choice_000', 'msg3.choice_000' }
   local ace, fix = elbezar_case(off('elbezar_return_edge'), yes_after_no), elbezar_case({}, yes_after_no)
   expect(is_off(ace.status) and fix.status == nil, '143: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.err == nil and ace.pages == 'msg1,rejection' and ace.edges == 'msg2', '143: ACE: "no", then "We\'ll do it": the encounter ends on edge msg2 (pages '
          .. ace.pages .. ', edges ' .. ace.edges .. ')')
   local function gift(e) return e == 'elbezar_gnarled_tree_gift' or e == 'elbezar_gnarled_tree_gift+event_season_override_offer' end
   expect(fix.err == nil and fix.pages == 'msg1,rejection,msg2,msg3' and gift(fix.edges) and fix.n.routed == 1,
          '143: fixed: on to page msg2, then the gift edge (pages ' .. fix.pages .. ', edges ' .. fix.edges .. ')')
   local no_no = { 'msg1.choice_001', 'rejection.choice_001' }
   ace, fix = elbezar_case(off('elbezar_return_edge'), no_no), elbezar_case({}, no_no)
   expect(ace.edges == 'wait_for_end' and fix.edges == 'wait_for_end' and fix.n.routed == 0, '143: "no" twice: wait_for_end in both')
   local yes = { 'msg1.choice_000', 'msg2.choice_001', 'msg2b.choice_000', 'msg3.choice_000' }
   ace, fix = elbezar_case(off('elbezar_return_edge'), yes), elbezar_case({}, yes)
   expect(ace.pages == fix.pages and ace.edges == fix.edges and gift(fix.edges), '143: "yes" at once: as stock (' .. fix.pages .. ')')
   local sd = elbezar_case({}, yes_after_no, shifted(K .. '/services/server/game_master/controllers/encounters/dialog_tree_encounter.lua'))
   expect(stood_down(sd.status), '143: a changed stock file stands it down: ' .. tostring(sd.status))
   -- D.0 (2026-12-12): the other mod installs first; ours goes over its fix (the same fix): ours answers that one choice, the twin
   -- sees only the other choices
   local ov = elbezar_case({}, yes_after_no, nil, 'aoc/patches/v1321_data.lua')
   expect(ov.status == nil and ov.err == nil and ov.pages == 'msg1,rejection,msg2,msg3' and gift(ov.edges) and ov.n.routed == 1
          and ov.asked.yes == 0 and ov.asked.n == 3
          and ov.log:find('ours goes over its fix of the same bug (v1321_data.lua), which then passes the other choices on', 1, true) ~= nil,
          '143 with the other mod first: ours over the twin answers "We\'ll do it" itself, the twin gets the other 3 choices (' .. tostring(ov.status)
          .. ', pages ' .. ov.pages .. ', the twin asked ' .. ov.asked.n .. 'x / that choice ' .. ov.asked.yes .. 'x)')
   local oy = elbezar_case({}, yes, nil, 'aoc/patches/v1321_data.lua')
   expect(oy.status == nil and oy.pages == fix.pages and gift(oy.edges) and oy.n.routed == 0, '143 with the other mod first: "yes" at once: as stock')
   local om = elbezar_case({}, yes_after_no, nil, 'other_mod/dialog.lua')
   expect(stood_down(om.status), '143: another mod\'s function in the slot: stands down: ' .. tostring(om.status))
end

-- registration: every fix of this batch is in LATE_FIXES, APPLY and ORDER ------------------------------------------------
do
   world({})
   local m = load_mod()
   local order_block = MOD_SRC:match('local ORDER = (%b{})') or ''
   local names = { 'projectile_offworld_target', 'fish_trap_setup_destroyed', 'harvest_crop_gone_ace', 'water_top_layer_height_ace',
                   'sleep_alarm_sweep_ace', 'reembark_pets_release', 'vine_season_first_model',
                   'engineer_recipe_texts', 'elbezar_return_edge' }
   local missing = {}
   for _, name in ipairs(names) do
      if type(m._late_test[name]) ~= 'function' or m._fixes[name] ~= m._late_test[name] or not order_block:find("'" .. name .. "'", 1, true) then
         missing[#missing + 1] = name
      end
   end
   expect(#missing == 0, 'all 9 in LATE_FIXES, APPLY and ORDER (missing: ' .. table.concat(missing, ', ') .. ')')
end

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

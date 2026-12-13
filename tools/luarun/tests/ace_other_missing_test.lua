-- Offline test for stonehearth_expanded_ace PATCH 202, 203 and 204 (+ PATCH 65's pairing of the other mod), the ACE half of the
-- other-mod-missing fixes (our notes; written from the ACE files only), on the real Workshop ACE files loaded
-- under their real names so the span checks see the real code. Each case runs ACE's code (switch 0) and the patched code
-- (default) on the same mocks; a changed ACE file (every line one lower) must stand the fix down; a stand-in for the other mod's
-- fix of the same bug (our own wrapper, in a chunk named like the other mod's file) in the slot stands ours down (202, 203) or is
-- taken over (PATCH 65 with 204 on).
--  202 placement_task_no_catalog  ACE's Town:_request_placement_task: an uri the catalog does not know: ACE raises;
--                                 fixed: ACE's own error line, no task; a known uri: ACE's task; an entry without a root:
--                                 ACE's own answer
--  203 vine_walk_ground           ACE's VineComponent:_grow_via_horizontal_walk with ACE's _eval_neighbor_at on a model
--                                 terrain (grass plateau, a stone patch, a ledge), 400 seeds of a recorded RNG: ACE's
--                                 walk sometimes ends on stone / far over a ledge; fixed: never (grass right under every
--                                 spot), the same RNG draws as ACE for every seed, and the same spot wherever ACE's was
--                                 on grass
--  204 place_turned_envelope      ACE's PlaceItemOnStructureAdjacent:run via PATCH 65's copy: a gate turned 90 degrees
--                                 next to a building site: ACE refuses it (the unturned shape overlaps), fixed places it;
--                                 a turned gate whose turned shape reaches into a site: ACE places it, fixed refuses;
--                                 unturned: as ACE. PATCH 65 with the other mod: 204 on: applies (the other mod's global), takes the slot from
--                                 a the of the other mod twin stand-in; 204 off: stands down for the other mod as before
-- Also: the file compiles with >= 10 free main-chunk locals; 202-204 are in LATE_FIXES, APPLY and ORDER (204 after 65).
-- Usage: luarun.exe <lua dll> ace_other_missing_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = catalognil | vinecheck | vinesentinel | vineup | take1489 | turnregion | turnflag | other65  (each must FAIL)
local K, A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   catalognil = { 'if iconic_uri ~= nil and stonehearth.catalog:get_catalog_data(iconic_uri) == nil then', 'if false then' },
   vinecheck = { 'local spot = ground_spot(self, location)               -- [stonehearth_expanded]', 'local spot = location               -- [stonehearth_expanded]' },
   vinesentinel = { '               if grow_location == NO_SPOT then                         -- [stonehearth_expanded] the walk ended without a spot\n                  if step_num >= self._spread_function.min_steps then   -- [stonehearth_expanded] this step\'s own spot, checked (no draw)\n                     local spot = ground_spot(self, location)\n                     if spot then\n                        n.kept_up = n.kept_up + 1\n                        return spot, try_dir\n                     end\n                  end\n                  if step_num == 0 then return nil end\n                  return NO_SPOT\n               elseif grow_location then',
                    '               if grow_location and grow_location ~= NO_SPOT then' },
   vineup = { "                  if step_num >= self._spread_function.min_steps then   -- [stonehearth_expanded] this step's own spot, checked (no draw)\n", "                  if false then\n" },
   take1489 = { "   local took_v1489 = twin_holds(VC._grow_via_horizontal_walk, 'v1489_vineground.lua')\n", "   local took_v1489 = false\n" },
   turnregion = { 'local okt, turned = pcall(radiant.entities.local_to_world, region, ghost)', 'local okt, turned = false, nil' },
   turnflag = { '   turn.on = true\n', '' },
   other65 = { 'if rawget(_G, OTHER_MOD) ~= nil and not turn_on then', 'if rawget(_G, OTHER_MOD) ~= nil then' },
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

local P3 = {}
P3.__index = P3
local Point3
P3.__sub = function(a, b) return Point3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3.__add = function(a, b) return Point3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__tostring = function(a) return string.format('(%g,%g,%g)', a.x, a.y, a.z) end
Point3 = setmetatable({}, { __call = function(_, x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end })
Point3.zero = Point3(0, 0, 0)
local function Cube3(a, b) return { min = a, max = b, inflated = function(self) return self end } end

local CONSTANTS = { bee_skeps = { UPDATE_PERIOD = '6h', RANGE = 36, MAX_POLLINATIONS_PER_UPDATE = 4, SCORE_PER_POLLINATION = 1,
                                  IMPROVEMENT_CHANCE = 0, SCORE_LOSS_PER_FAILED_UPDATE = 1, SCORE_FOR_QUALITY_UPGRADE = { 10, 20, 30 },
                                  MAX_SCORE = 40 } }
local W

-- the calendar: game seconds; durations '1h30m' (the random part after '+' taken as 0); a save keeps a timer only when it
-- is persistent and its callback a radiant.bind
local function calendar()
   local C = { now = 0, timers = {}, seq = 0 }
   local UNIT = { d = 86400, h = 3600, m = 60, s = 1 }
   function C.parse(d)
      if type(d) == 'number' then return d end
      local s = 0
      for num, unit in (d:match('^([^+]*)') or ''):gmatch('(%d+)([dhms])') do s = s + tonumber(num) * UNIT[unit] end
      return s
   end
   local function make(reason, d, fn, interval, persistent)
      local dur = C.parse(d)
      C.seq = C.seq + 1
      local t = { reason = reason, period = dur, expire = C.now + dur, fn = fn, interval = interval, persistent = persistent, alive = true, seq = C.seq }
      function t:get_expire_time() return self.expire end
      function t:destroy() self.alive = false end
      C.timers[#C.timers + 1] = t
      return t
   end
   C.cal = {
      get_elapsed_time = function() return C.now end,
      parse_duration = function(_, d) return C.parse(d) end,
      set_timer = function(_, r, d, fn) return make(r, d, fn, false, false) end,
      set_persistent_timer = function(_, r, d, fn) return make(r, d, fn, false, true) end,
      set_interval = function(_, r, d, fn) return make(r, d, fn, true, false) end,
      set_persistent_interval = function(_, r, d, fn) return make(r, d, fn, true, true) end,
      is_daytime = function() return false end,
   }
   function C.advance(to)                                             -- every timer due up to `to`, in time order
      while true do
         local best
         for _, t in ipairs(C.timers) do
            if t.alive and t.expire <= to and (not best or t.expire < best.expire or (t.expire == best.expire and t.seq < best.seq)) then best = t end
         end
         if not best then break end
         C.now = best.expire
         if best.interval then best.expire = best.expire + best.period else best.alive = false end
         best.fn()
      end
      C.now = to
   end
   function C.save_load()
      for _, t in ipairs(C.timers) do
         if t.alive and not (t.persistent and W.binds[t.fn]) then t.alive = false; t.lost = true end
      end
   end
   return C
end

local function ent(name, extra)
   local e = extra or {}
   e._name = name
   W.n = W.n + 1
   e._id = e._id or (1000 + W.n)
   if e._valid == nil then e._valid = true end
   e._comps = e._comps or {}
   e._buffs = e._buffs or {}
   function e:get_id() return self._id end
   function e:is_valid() return self._valid end
   if not e.get_component then function e:get_component(n) return self._comps[n] end end
   function e:get_uri() return self._uri or ('test:' .. self._name) end
   function e:get_player_id() return self._player or 'A' end
   return e
end
local function world(config)
   W = { log = {}, modules = {}, config = config or {}, n = 0, listeners = {}, binds = setmetatable({}, { __mode = 'k' }), alias = {},
         events = {}, calls = {}, released = {}, buff_json = {}, filters = {} }
   W.C = calendar()
   _G.stonehearth_expanded_ace, _G.aoc, _G.stonehearth_ace = nil, nil, nil
   _G.class = class
   local rng = { get_int = function(_, a) return a end, get_real = function(_, a) return a end }
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = Point3, Cube3 = Cube3, Region3 = function() return {} end, Color4 = {} },
                   math = { get_default_rng = function() return rng end } }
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
               is_number = function(v) return type(v) == 'number' end },
      get_realtime = function() return 0 end,
      bind = function(obj, name)
         local f = function(...) local o = W.alias[obj] or obj; return o[name](o, ...) end
         W.binds[f] = true
         return f
      end,
      events = { listen = listen, listen_once = listen,
                 trigger = function(obj, ev) W.events[#W.events + 1] = ev end,
                 trigger_async = function(obj, ev) W.events[#W.events + 1] = ev end },
      on_game_loop_once = function() return { destroy = noop } end,
      set_realtime_timer = function() return { destroy = noop } end,
      entities = {
         get_player_id = function(e) return e:get_player_id() end,
         get_work_player_id = function(e) return e._work or e:get_player_id() end,
         exists = function(e) return e ~= nil and e:is_valid() end,
         destroy_entity = function(e) W.calls[#W.calls + 1] = 'destroy ' .. e._name; e._valid = false end,
         get_json = function() return {} end,
         get_item_quality = function() return 1 end,
         get_carrying = function() return W.carrying end,
         turn_to_face = noop,
         get_world_grid_location = function(e) return e and e._loc end,
         get_attribute = function(e, k) return e._attrs and e._attrs[k] end,
         has_buff = function(e, uri) if W.has_buff then return W.has_buff(e, uri) end return e._buffs[uri] ~= nil end,
         add_buff = function(e, uri)
            if e._buffs[uri] then return e._buffs[uri] end
            local json = W.buff_json[uri] or {}
            local b = setmetatable({ _sv = { _entity = e, uri = uri, stacks = 1, max_stacks = 1 }, __saved_variables = datastore(), _json = json,
                                     _default_duration = json.duration and W.C.parse(json.duration) or nil }, { __index = W.Buff })
            b.destroy = function(self)
               if self._timer then self._timer:destroy(); self._timer = nil end
               e._buffs[uri] = nil
               W.released[e._name] = W.C.now
            end
            e._buffs[uri] = b
            if W.Buff then b:_create_timer() end
            return b
         end,
         remove_buff = function(e, uri) local b = e._buffs[uri]; if b then b:destroy() end end,
      },
      mods = { require = host_require, load_script = function(p) return W.modules[p] end },
   }
   local any                                                         -- (the compound action's ai.PREV / ai.BACK(n) placeholders)
   any = setmetatable({}, { __index = function() return any end, __call = function() return any end })
   local AI = { ENTITY = 'ENTITY', PREV = any, ARGS = any, CURRENT = any, BACK = function() return any end }
   function AI:create_compound_action(cls) local f = { _base_action = cls }; function f:execute() return self end; return f end
   function AI:filter_from_key(ns, key, fn)                         -- stock ai_service.lua 548-565: the first function made for a key
      local t = W.filters[ns]
      if not t then t = {}; W.filters[ns] = t end
      if not t[key] then t[key] = fn end
      return t[key]
   end
   _G.stonehearth = {
      constants = CONSTANTS,
      ai = setmetatable({}, { __index = AI }),
      calendar = W.C.cal,
      seasons = {},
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
-- slot checks read. It calls `inner` as a wrapper would.
local function twin_standin(file, inner)
   local make = assert(loadstring('local inner = ...\nreturn function(...) return inner(...) end', '@aoc/patches/' .. file))
   return make(inner or noop)
end
local function load_mod()
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   return stonehearth_expanded_ace
end
local function apply_fixes(names)                                    -- load the mod once, run these fixes in order: their statuses
   local m = load_mod()
   local st = {}
   for i, name in ipairs(names) do
      local fn = m._late_test[name] or m._fixes[name]
      assert(type(fn) == 'function', 'no fix ' .. name)
      st[i] = fn()
   end
   return unpack(st, 1, #names)
end
local function apply_fix(name) return (apply_fixes({ name })) end
local function off(key) return { ['mods.stonehearth.stonehearth_expanded_' .. key] = 0 } end
local function is_off(status) return type(status) == 'string' and status:find('off', 1, true) == 1 end
local function stood_down(status) return type(status) == 'string' and status:find(' not the ', 1, true) ~= nil end
local function other_down(status, file) return type(status) == 'string' and status:find('another mod\'s fix of this bug holds ', 1, true) == 1 and status:find('(' .. file .. ')', 1, true) ~= nil end
local function count_events(ev) local c = 0; for _, e in ipairs(W.events) do if e == ev then c = c + 1 end end return c end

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

-- 202 ---------------------------------------------------------------------------------------------------------------------
local TOWN = 'stonehearth_ace/monkey_patches/ace_town.lua'
local function town_case(config, o)
   o = o or {}
   world(config)
   local Town = {}
   W.modules['stonehearth.services.server.town.town'] = Town
   _G.radiant.terrain = {}
   mixin(Town, load(A .. '/monkey_patches/ace_town.lua', TOWN, o.src))
   if o.other_mod then Town._request_placement_task = twin_standin('v1157_placedcount.lua', Town._request_placement_task) end
   stonehearth.catalog = { get_catalog_data = function(_, uri)
      if uri == 'test:chair_iconic' then return { root_entity_uri = 'test:chair' } end
      if uri == 'test:rootless_iconic' then return {} end
      return nil
   end }
   stonehearth.constants = stonehearth.constants or {}
   stonehearth.constants.item_quality = { KEY_SEPARATOR = '&' }
   local status = apply_fix('placement_task_no_catalog')
   local errors = {}
   local town = setmetatable({ _sv = { player_id = 'A' }, _placement_tasks = {}, _build_placement_tasks = {},
                               _log = { error = function(_, fmt, ...) errors[#errors + 1] = string.format(fmt, ...) end } }, { __index = Town })
   radiant.entities.get_entity_data = function() return nil end
   local r = { status = status }
   r.ok_unknown, r.err_unknown = pcall(town.request_placement_task, town, 'test:unknown_iconic', 1)
   r.ok_known = pcall(town.request_placement_task, town, 'test:chair_iconic', 1)
   r.ok_rootless = pcall(town.request_placement_task, town, 'test:rootless_iconic', 1)
   local keys = 0
   for _, tasks in pairs(town._placement_tasks) do for _ in pairs(tasks) do keys = keys + 1 end end
   r.keys, r.errors = keys, errors
   r.n = stonehearth_expanded_ace and stonehearth_expanded_ace._placement_task_no_catalog
   return r
end
do
   local s, f = town_case(off('placement_task_no_catalog')), town_case({})
   expect(is_off(s.status), '202: switch 0 turns it off: ' .. tostring(s.status))
   expect(not s.ok_unknown and tostring(s.err_unknown):find('index', 1, true), '202 ACE: an uri the catalog does not know raises: ' .. tostring(s.err_unknown))
   expect(f.status == nil and f.ok_unknown and #f.errors == 2 and f.errors[1]:find('test:unknown_iconic: it has no root entity', 1, true)
          and f.n and f.n.refused == 1, '202 fixed: ACE\'s error line, no task, no script error (' .. tostring(f.errors[1]) .. ')')
   expect(s.ok_known and f.ok_known and s.keys == 1 and f.keys == 1, '202: a known uri gets ACE\'s task (keys ' .. s.keys .. ' / ' .. f.keys .. ')')
   expect(s.ok_rootless and f.ok_rootless and f.errors[2] and f.errors[2]:find('test:rootless_iconic', 1, true), '202: an entry without a root: ACE\'s own answer, as before')
   local c = town_case({}, { src = shifted(A .. '/monkey_patches/ace_town.lua') })
   expect(stood_down(c.status), '202: a changed ace_town.lua stands it down: ' .. tostring(c.status))
   local a = town_case({}, { other_mod = true })
   expect(other_down(a.status, 'v1157_placedcount.lua'), '202: the other mod\'s fix in the slot: ours stands down: ' .. tostring(a.status))
   _G.aoc = nil
end

-- 203 ---------------------------------------------------------------------------------------------------------------------
local VINE = 'stonehearth_ace/components/vine/vine_component.lua'
P3.translated = function(a, b) return a + b end
-- the model terrain: grass plateau at y = 0 for x <= 3, a stone patch (z >= 3, x <= 3) at y = 0, and past x = 3 a ledge down
-- to grass at y = -6; a cell is terrain at or below its column's top
local function top(x, z) if x <= 3 then return 0 end return -6 end
local function kind(x, z) if x <= 3 and z >= 3 then return 'rock' end return 'grass' end
local function tag_at(p) if p.y <= top(p.x, p.z) then return kind(p.x, p.z) end return nil end
local function vine_world()
   world({})
   W.draws = {}
   local seed = 1
   local rng = { get_int = function(_, a, b)
                    seed = (seed * 1103515245 + 12345) % 2147483648
                    local v = a + (math.floor(seed / 65536) % (b - a + 1))
                    W.draws[#W.draws + 1] = v
                    return v
                 end, get_real = function(_, a) return a end }
   W.seed = function(s) seed = s; W.draws = {} end
   _radiant.math.get_default_rng = function() return rng end
   _radiant.csg.Region3 = function() return { translated = function(self) return self end } end
   _radiant.om.RegionCollisionShape = { SOLID = 1, PLATFORM = 2 }
   radiant.terrain = { get_block_tag_at = function(p) return tag_at(p) end,
                       get_block_kind_from_tag = function(t) return t end,
                       get_entities_in_region = function() return {} end }
   W.modules['stonehearth.lib.algorithms.weighted_set'] = function() return {} end
   W.modules['stonehearth_ace.lib.resources.resources_lib'] = {}
   local VC = load(A .. '/components/vine/vine_component.lua', VINE)
   W.modules['stonehearth_ace.components.vine.vine_component'] = VC
   return VC
end
local function new_vine(VC)
   return setmetatable({ _uri = 'stonehearth_ace:vines:daisies',
                         _growth_data = { terrain_types = { grass = true }, grows_on_structure = false },
                         _spread_function = { type = 'horizontal_walk', min_steps = 3, max_steps = 5, max_drop = 2 } }, { __index = VC })
end
local function grass_under(p) return p ~= nil and tag_at(Point3(p.x, p.y - 1, p.z)) == 'grass' and tag_at(p) == nil end
local function walk(VC, s)
   W.seed(s)
   local v = new_vine(VC)
   local spot = v:_grow_via_horizontal_walk({}, Point3(2, 1, 1), 0, { 'x-', 'x+', 'z-', 'z+' })
   return spot, table.concat(W.draws, ',')
end
do
   local VC = vine_world()
   local ace = {}
   for s = 1, 400 do local spot, d = walk(VC, s); ace[s] = { spot = spot, draws = d } end
   local status = apply_fix('vine_walk_ground')
   expect(status == nil, '203 applied: ' .. tostring(status))
   local bad_ace, bad_fix, same_draws, kept_same, refused, moved = 0, 0, 0, 0, 0, 0
   local first_diff
   local fixed = {}
   for s = 1, 400 do
      local spot, d = walk(VC, s)
      fixed[s] = { spot = spot, draws = d }
      if d == ace[s].draws then same_draws = same_draws + 1 elseif not first_diff then first_diff = s .. ': ' .. ace[s].draws .. ' / ' .. d end
      local a = ace[s].spot
      if a and not grass_under(a) then bad_ace = bad_ace + 1 end
      if spot and not grass_under(spot) then bad_fix = bad_fix + 1 end
      if a and grass_under(a) then
         if spot == a then kept_same = kept_same + 1 end
      elseif a and spot == nil then refused = refused + 1
      elseif a and spot then moved = moved + 1 end
   end
   local good_ace = 0
   for s = 1, 400 do if ace[s].spot and grass_under(ace[s].spot) then good_ace = good_ace + 1 end end
   expect(bad_ace > 0, '203 ACE: some walks end on a spot without grass right under it (' .. bad_ace .. ' of 400)')
   expect(bad_fix == 0, '203 fixed: no spot without grass right under it (' .. bad_fix .. ')')
   expect(same_draws == 400, '203 fixed: the same RNG draws as ACE for every seed (' .. same_draws .. ' of 400; first difference ' .. tostring(first_diff) .. ')')
   expect(kept_same == good_ace and good_ace > 0, '203 fixed: the same spot wherever ACE\'s was on grass (' .. kept_same .. ' of ' .. good_ace .. ')')
   expect(refused + moved == bad_ace and refused > 0, '203 fixed: ACE\'s bad spots refused (' .. refused .. ') or moved down onto grass within the drop (' .. moved .. ')')
   expect(stonehearth_expanded_ace._vine_walk_ground.refused > 0, '203: patched code ran')
   -- (2026-12-12, D.0) a refused deepest spot: a step back up the walk (at least min_steps out) grows on its own checked spot
   expect(stonehearth_expanded_ace._vine_walk_ground.kept_up > 0, '203 fixed: some walks whose deepest spot was refused grow at a step back up, on grass ('
          .. stonehearth_expanded_ace._vine_walk_ground.kept_up .. ')')
   -- D.0 (2026-12-12): the other mod installs first; ours takes the slot from its fix (the same fix) and never calls it
   VC = vine_world()
   local asked = { n = 0 }
   VC._grow_via_horizontal_walk = assert(loadstring('local prev, asked = ...; return function(...) asked.n = asked.n + 1; return prev(...) end',
         '@aoc/patches/v1489_vineground.lua'))(VC._grow_via_horizontal_walk, asked)
   local log_from = #W.log
   local tk = apply_fix('vine_walk_ground')
   local same_as_fixed = 0
   for s = 1, 400 do
      local spot, d = walk(VC, s)
      if spot == fixed[s].spot and d == fixed[s].draws then same_as_fixed = same_as_fixed + 1 end
   end
   expect(tk == nil and asked.n == 0 and same_as_fixed == 400
          and table.concat(W.log, ' / ', log_from + 1):find('; with another mod\'s fix present: ours replaced its fix of the same bug (v1489_vineground.lua) in the slot', 1, true) ~= nil,
          '203 with the other mod first: ours takes the slot from the twin, never calls it, the same spots and draws as without the other mod (' .. tostring(tk) .. ', the twin called '
          .. asked.n .. 'x, ' .. same_as_fixed .. ' of 400)')
   VC = vine_world()
   W.modules['stonehearth_ace.components.vine.vine_component'] = load(A .. '/components/vine/vine_component.lua', VINE, shifted(A .. '/components/vine/vine_component.lua'))
   VC = W.modules['stonehearth_ace.components.vine.vine_component']
   VC._grow_via_horizontal_walk = twin_standin('v1489_vineground.lua', VC._grow_via_horizontal_walk)
   expect(stood_down(apply_fix('vine_walk_ground')), '203 with the other mod first, a changed vine_component.lua (its _try_grow marker): stands down')
   VC = vine_world()
   VC._grow_via_horizontal_walk = assert(loadstring('local p = ...; return function(...) return p(...) end', '@other_mod/vine.lua'))(VC._grow_via_horizontal_walk)
   expect(stood_down(apply_fix('vine_walk_ground')), '203: another mod\'s walk in the slot: stands down')
   VC = vine_world()
   W.modules['stonehearth_ace.components.vine.vine_component'] = load(A .. '/components/vine/vine_component.lua', VINE, shifted(A .. '/components/vine/vine_component.lua'))
   expect(stood_down(apply_fix('vine_walk_ground')), '203: a changed vine_component.lua stands it down')
   world(off('vine_walk_ground'))
   W.modules['stonehearth_ace.components.vine.vine_component'] = {}
   expect(is_off(apply_fix('vine_walk_ground')), '203: switch 0 turns it off')
end

-- 204 (+ PATCH 65 with the other mod) ---------------------------------------------------------------------------------------------
local PLACE = 'stonehearth_ace/monkey_patches/ace_place_carrying_on_structure_adjacent_action.lua'
-- a region: a list of cells; translated / local_to_world (turned about y by the ghost's rotation, then moved to it)
local function region(cells)
   local r = { cells = cells }
   function r:translated(p) local out = {} for i, c in ipairs(self.cells) do out[i] = c + p end return region(out) end
   function r:get() return self end
   return r
end
local function rot(c, deg)
   deg = deg % 360
   if deg == 0 then return c elseif deg == 90 then return Point3(c.z, c.y, -c.x) elseif deg == 180 then return Point3(-c.x, c.y, -c.z) end
   return Point3(-c.z, c.y, c.x)
end
-- o: rotation, envelope (list of cells), other mod ('installed' | 'standin'), off65, off204
local function place_case(config, o)
   world(config)
   W.calls = {}
   local POS = load(K .. '/ai/actions/place_carrying_on_structure_adjacent_action.lua', 'stonehearth/ai/actions/place_carrying_on_structure_adjacent_action.lua')
   local ACEM = load(A .. '/monkey_patches/ace_place_carrying_on_structure_adjacent_action.lua', PLACE)
   W.modules['stonehearth_ace.monkey_patches.ace_place_carrying_on_structure_adjacent_action'] = ACEM
   mixin(POS, ACEM)
   W.modules['stonehearth.ai.actions.place_carrying_on_structure_adjacent_action'] = POS
   if o.other_mod == 'standin' then POS.run = twin_standin('v936_envelopeturn.lua', POS.run) end
   if o.other_mod then _G.aoc = {} end
   local env = {}
   for _, c in ipairs(o.envelope or {}) do env[tostring(c)] = true end
   radiant.terrain = { get_entities_in_region = function(r, filter)
      for _, c in ipairs(r.cells) do if env[tostring(c)] then return { envelope = ent('envelope', { _uri = 'stonehearth:build2:entities:envelope' }) } end end
      return {}
   end }
   radiant.empty = function(t) return next(t) == nil end
   radiant.verify = function() end
   radiant.util.is_a = function() return true end
   radiant.effects = { run_effect = function() W.calls[#W.calls + 1] = 'effect' end }
   local options = { location = Point3(10, 1, 10), structure = nil, rotation = o.rotation or 0 }
   local ghost = ent('ghost', { _loc = options.location, _rot = options.rotation })
   radiant.entities.local_to_world = function(r, e) local out = {} for i, c in ipairs(r.cells) do out[i] = rot(c, e._rot) + e._loc end return region(out) end
   radiant.entities.get_world_location = function(e) return e._loc end
   radiant.entities.get_entity_data = function() return nil end
   radiant.entities.remove_carrying = function() W.calls[#W.calls + 1] = 'remove_carrying' end
   radiant.entities.exists_in_world = function() return false end
   radiant.entities.add_child = function(p, c) W.calls[#W.calls + 1] = 'add_child ' .. p._name .. ' ' .. c._name end
   radiant._root_entity = ent('world_root', { _loc = Point3(0, 0, 0) })
   stonehearth.town = { get_town = function() return { remove_town_tasks_on_item = function() end } end }
   local cfg = {}
   local statuses = { apply_fixes({ 'place_on_structure_recheck', 'place_turned_envelope' }) }
   local wall = ent('wall', { _loc = Point3(0, 0, 0) })
   options.structure = wall
   local gate_cells = {}
   for x = 0, 4 do gate_cells[#gate_cells + 1] = Point3(x, 0, 0) end
   local root = ent('gate', { _comps = { region_collision_shape = { get_region = function() return region(gate_cells) end } } })
   root.get = function(self, n) return self._comps[n] end
   root.add_component = function(self, n)
      local m = {}
      function m:move_to_grid_aligned() return self end
      function m:turn_to() return self end
      function m:set_ignore_gravity() return self end
      return m
   end
   local iconic = ent('gate_iconic', { _comps = { ['stonehearth:iconic_form'] = { get_root_entity = function() return root end } } })
   W.carrying = iconic
   ghost._comps['stonehearth:ghost_form'] = { get_placement_info = function() return options end, can_iconic_be_used = function() return true end,
                                              get_requested_quality = function() return nil end }
   local ai = { execute = function(_, name) W.calls[#W.calls + 1] = 'execute ' .. name end,
                abort = function(_, msg) error({ abort = msg }) end,
                unprotect_argument = function() end }
   local ok, err = pcall(POS.run, POS, ai, ent('worker'), { ghost = ghost })
   local result = ok and 'placed' or (type(err) == 'table' and ('abort: ' .. err.abort) or ('error: ' .. tostring(err)))
   return { s65 = statuses[1], s204 = statuses[2], result = result, log = table.concat(W.log, ' / '),
            turned = stonehearth_expanded_ace._place_turn and stonehearth_expanded_ace._place_turn.turned or 0 }
end
do
   local beside = { Point3(12, 1, 10) }                      -- in the unturned gate's row, outside the turned gate's
   local reach = { Point3(10, 1, 8), Point3(10, 1, 12) }      -- in the turned gate's column (either turn sense)
   local s = place_case(off('place_turned_envelope'), { rotation = 90, envelope = beside })
   local f = place_case({}, { rotation = 90, envelope = beside })
   expect(is_off(s.s204) and s.s65 == nil, '204: switch 0 turns it off, PATCH 65 still on: ' .. tostring(s.s204))
   expect(s.result == 'abort: tried placing an item in a building envelope', '204 ACE: a gate turned 90 next to a site is refused (unturned shape): ' .. s.result)
   expect(f.s204 == nil and f.result == 'placed' and f.turned == 1 and f.log:find('place_turned_envelope: patched code is running', 1, true),
          '204 fixed: the turned gate is placed: ' .. f.result .. ' / ' .. tostring(f.s204))
   local s2 = place_case(off('place_turned_envelope'), { rotation = 90, envelope = reach })
   local f2 = place_case({}, { rotation = 90, envelope = reach })
   expect(s2.result == 'placed' and f2.result == 'abort: tried placing an item in a building envelope',
          '204: a turned gate reaching into a site: ACE places it, fixed refuses (' .. s2.result .. ' / ' .. f2.result .. ')')
   local s3 = place_case(off('place_turned_envelope'), { rotation = 0, envelope = beside })
   local f3 = place_case({}, { rotation = 0, envelope = beside })
   expect(s3.result == f3.result and f3.result:find('^abort') and f3.turned == 0, '204: unturned: as ACE (' .. f3.result .. ')')
   local n65 = place_case(off('place_on_structure_recheck'), { rotation = 90, envelope = beside })
   expect(type(n65.s204) == 'string' and n65.s204:find('needs PATCH 65', 1, true) and n65.result:find('^abort'), '204 needs PATCH 65: NOT applied, ACE\'s test: ' .. tostring(n65.s204))
   -- PATCH 65 with the other mod
   local ai_ = place_case({}, { rotation = 90, envelope = beside, other_mod = 'installed' })
   expect(ai_.s65 == nil and ai_.s204 == nil and ai_.result == 'placed', 'PATCH 65 + 204 with the other mod installed (ours first): both apply: ' .. tostring(ai_.s65))
   local as = place_case({}, { rotation = 90, envelope = beside, other_mod = 'standin' })
   expect(as.s65 == nil and as.s204 == nil and as.result == 'placed' and as.log:find('place_on_structure_recheck: another mod loaded first: ours takes PlaceItemOnStructureAdjacent:run from its copy (v936_envelopeturn.lua;', 1, true),
          'PATCH 65 + 204, the other mod\'s copy loaded first: ours takes the slot: ' .. tostring(as.s65))
   local ao = place_case(off('place_turned_envelope'), { rotation = 90, envelope = beside, other_mod = 'installed' })
   expect(type(ao.s65) == 'string' and ao.s65:find('another mod is installed', 1, true) == 1, 'PATCH 65 with the other mod and 204 off: stands down for the other mod\'s copy: ' .. tostring(ao.s65))
   _G.aoc = nil
end

-- registration ------------------------------------------------------------------------------------------------------------
do
   world({})
   local m = load_mod()
   local order_block = MOD_SRC:match('local ORDER = (%b{})')
   local missing = {}
   for _, name in ipairs({ 'placement_task_no_catalog', 'vine_walk_ground', 'place_turned_envelope' }) do
      if not (m._late_test[name] and m._fixes[name] and order_block:find("'" .. name .. "'", 1, true)) then missing[#missing + 1] = name end
   end
   expect(#missing == 0, '202-204 in LATE_FIXES, APPLY and ORDER (missing: ' .. table.concat(missing, ', ') .. ')')
   local p65, p204 = order_block:find("'place_on_structure_recheck'", 1, true), order_block:find("'place_turned_envelope'", 1, true)
   expect(p65 and p204 and p65 < p204, '204 comes after PATCH 65 in ORDER')
end

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

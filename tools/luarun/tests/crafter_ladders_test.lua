-- Offline test for stonehearth_expanded_bugfix crafter_ladders (GitHub #19, 1.1.1, user 2026-12-14: a crafter whose
-- ingredients lie where it cannot walk builds a ladder to them, a gameplay option; the ladder stays). Real files under
-- their real names: stock's CrafterComponent (its _on_started_looking_for_ingredients is what the fix wraps and pins),
-- build_util (get_ladder_base, get_min_ladder_height), LadderManager / LadderBuilder / LadderBuilderDestructor (with
-- ACE's ladder manager and builder patches mixed in when the ACE folder is given: the reporter plays with ACE).
-- The world and the topology model are egg_hunt_ladders_test's (a block grid, ground at y = 0; standable cells joined by
-- steps of one block and by finished ladders); here the raised ground C (top 5) holds a 3x3 pit down to y 1.
-- Cases:
--   wiring      applied with its "on" line; in ORDER and APPLY; off by the switch: not a single ladder
--   pit         crafter K on the rim gives up on stone lying on the pit floor (3 needed, 5 there): ONE request with our
--               category and the "Remove ladder" command, on the pit floor up to one below the rim; K is the only
--               worker of the player's crafter-ladder group (permanent build + teardown tasks of our category)
--   join        crafter K2 gives up on the same stone: no second request, K2 joins the group; K again: nothing new
--   stands      the ladder built: the next check makes it 'common', the group goes, the record is kept as standing; K
--               now reaches the stone: a give-up there asks for nothing (enough in reach)
--   reach       crafter G on the ground gives up on stone lying on the ground next to it: no ladder
--   storage     3 in public storage + unreachable ones: no ladder (storage counts, as stock)
--   short       2 unreachable for a recipe of 3, nothing else: no ladder
--   cap         three places on three plateaus: two ladders, the third waits (capped) and gets one after one stands
--   removed     the player removes our ladder while it is built: it becomes 'common' (any hauler takes it down), the
--               spot is refused and a later give-up there asks for nothing
--   load        a reload adopts the saved request (K back in the group, no second request); built: standing
--   sweep       a crafter that never started a search after the fix applied (activated before it) gets our listener at
--               the load and its give-up asks for a ladder
--   pin         a changed crafter_component.lua (one line lower) stands the fix down
--   off         switched off while a ladder is built: it becomes 'common', the group goes; no new requests
--   stuck       crafter_stuck_status: after a "can't reach" give-up the idle text is "stuck: waiting for a ladder to ..."
--               (ours being built) or "stuck: can't reach ..." (the game's name of the ingredient); other activities
--               untouched; cleared by a craft, no order needing it, STUCK_FOR, its ladders standing; switches; en.json
--   retry       crafter_auto_retry: its ladders stand, or the stone comes into storage: the order's stuck mark cleared and
--               stonehearth:order_list_changed sent at once (the game's own retry timer's event); still out of reach:
--               nothing; its timer only while someone is stuck; switched off: nothing (the game's own retry)
--   errand      the game's real give-up (stopped_looking_for_ingredients) while K runs a restock errand, stone in reach:
--               kept without the "stuck" text, retried at the next look; no stone anywhere: nothing kept; a "can't
--               reach" record stays one; switched off: nothing
--   idle        the same give-up while K idles: kept, no text; the game's own retry goes first (nothing within the hour);
--               still marked stuck an hour on: our retry; the mark gone (the game retried): dropped without a word
-- Usage: luarun.exe <lua dll> crafter_ladders_test.lua <stock stonehearth dir> <stonehearth_expanded_bugfix_server.lua>
--        [<ACE stonehearth_ace dir>]
local K, MOD_PATH, A = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
-- mutations (luarun.exe ... crafter_ladders_test.lua <stock> <mod> <ACE> <name>): each breaks one rule of the fix; the test
-- must then fail
local MUTATION = arg[4]
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation text not found once: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   noreach = { 'if on_ground(item) and not reaches(crafter, item) then', 'if false then' },
   nocategory = { '{ category = CL.CATEGORY, user_removable = removable })', '{ user_removable = removable })' },
   noremovable = { '{ category = CL.CATEGORY, user_removable = removable })', '{ category = CL.CATEGORY })' },
   noverify = { 'local v = verify(crafter, route.check, go)', 'local v = go(true)' },
   noclimb = { 'if not used[lad] and p.y >= lad.y0 and p.y <= lad.y1 then', 'if false then' },
   nohop = { 'if level == 0 and #hops < 64 then', 'if false then' },
   norotate = { 'S.rot[wk] = first + CL.CANDIDATES', 'S.rot[wk] = 0' },
   nojoinplayer = { 'if b and b._sv.user_extension_handle then', 'if false then' },
   nobad = { 'town[k] = not is_bad(k) and standable(p)', 'town[k] = standable(p)' },
   nodoomed = { 'if h > 0 and base and lc and lc:get_desired_height() >= h then', 'if h > 0 and base then' },
   nocommon = { '         to_common(rec.builder)\n         S.n.finished = S.n.finished + 1\n', '         S.n.finished = S.n.finished + 1\n' },
   norefuse = { '-- (its teardown: any hauler, our group goes)\n         refuse(k)\n', '\n' },
   nosweep = { '                     ensure_listener(cc)\n', '' },
   nocap = { 'MAX_BUILDING = 2,', 'MAX_BUILDING = 99,' },
   nojoin = { '               if not rec.workers[crafter:get_id()] then', '               if false then' },
   nopin = { 'if not same_span(CC._on_started_looking_for_ingredients, CL.CRAFTER_FILE, 174, 183) then', 'if false then' },
   -- crafter_stuck_status
   nostuckstatus = { 'if key == CL.IDLE_KEY and next(S.stuck) ~= nil then', 'if false then' },
   nostuckreach = { 'CL.set_stuck(crafter, ing, have < need and have + far_n >= need)', 'CL.set_stuck(crafter, ing, true)' },
   nostuckclear = { 'CL.CRAFTED, function() CL.unstick(id) end)\n      st.listener = ok and l or true\n      S.stuck[id] = st\n      log(',
                    '\'x\', function() CL.unstick(id) end)\n      st.listener = ok and l or true\n      S.stuck[id] = st\n      log(' },
   nostuckorder = { ' or not CL.has_order_for(entity, st.ing)\nend', '\nend' },
   nostuckexpire = { 'st.at + CL.STUCK_FOR < now()', 'false' },
   nostuckladder = { 'key = CL.STUCK_LADDER_KEY', 'key = CL.STUCK_KEY' },
   -- crafter_auto_retry
   noretry = { "            else\n               CL.retry(crafter, st, string.format('can reach enough",
               "            elseif false then\n               CL.retry(crafter, st, string.format('can reach enough" },
   noerrandretry = { 'S.n.errand_retried = S.n.errand_retried + 1\n               CL.retry(crafter, st,',
                     'S.n.errand_retried = S.n.errand_retried + 1\n               local _ = select(2, crafter, st,' },
   noretryladder = { "CL.retry(st.crafter, st, 'has its ladders standing')", 'CL.unstick(wid)' },
   noretrymark = { '            marks[oid] = nil\n            n = n + 1', '            n = n + 1' },
   noretryevent = { 'radiant.events.trigger(list, CL.ORDERS_CHANGED)', 'local _ = list' },
   noretryoff = { '   if not CL.retry_on() then\n      return\n   end\n   for id, st in pairs(S.stuck) do', '   for id, st in pairs(S.stuck) do' },
   noerrand = { '      st.errand, st.idled = chain or true, nil\n      S.n.errand', '      S.stuck[id] = nil\n      S.n.errand' },
   noerrandbusy = { 'local idled = not (okr and busy == true)', 'local idled = not okr' },
   noerrandreach = { '   local need, have = survey(player, crafter, ing)\n   if have < need then\n      return\n   end\n   local st = S.stuck[id]',
                     '   local st = S.stuck[id]' },
   noerrandkeep = { 'if S.stuck[id] and not (S.stuck[id].errand or S.stuck[id].idled) then\n      return', 'if false then\n      return' },
   noerrandtext = { 'if not CL.stuck_on() or st.errand or st.idled then', 'if not CL.stuck_on() or st.idled then' },
   noidle = { '      st.errand, st.idled = nil, true\n      S.n.idled = S.n.idled + 1', '      S.stuck[id] = nil\n      S.n.idled = S.n.idled + 1' },
   noidlewait = { 'if now() >= st.at + CL.IDLE_AFTER then', 'if true then' },
   noidlegame = { '   if ok and marked == 0 then', '   if false then' },
   noidletext = { 'if not CL.stuck_on() or st.errand or st.idled then', 'if not CL.stuck_on() or st.errand then' },
   nounwrap = { '   if type(ing) == \'table\' and ing.uri == nil and ing.material == nil and type(ing.ingredient) == \'table\' then',
                '   if false then' },
   noerrandoff = { 'function CL.on_stopped(crafter, ing)              -- the game\'s real give-up (STOPPED): an errand give-up?\n   if not CL.retry_on() or',
                   'function CL.on_stopped(crafter, ing)              -- the game\'s real give-up (STOPPED): an errand give-up?\n   if' },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m)
   if c then passes = passes + 1; print('PASS: ' .. (m:match('^[^\n]*'))) else fails = fails + 1; print('FAIL: ' .. m) end
end
local function class()
   local c = {}
   c.__index = c
   return c
end
local function nop_logger()
   return setmetatable({}, { __index = function(t, k)
      if k == 'set_entity' or k == 'set_prefix' then return function(self) return self end end
      if k == 'is_enabled' then return function() return false end end
      return function() end
   end })
end
local function mixin(into, from) for k, v in pairs(from) do if type(v) == 'function' then into[k] = v end end end
local function noop() end
local function ds() return { mark_changed = noop } end

-- Point3 / Cube3 ----------------------------------------------------------------------------------------------------------
local P3 = {}
P3.__index = P3
local Point3
P3.__sub = function(a, b) return Point3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3.__add = function(a, b) return Point3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__tostring = function(a) return string.format('(%d,%d,%d)', a.x, a.y, a.z) end
function P3:key_value() return self.x .. ',' .. self.y .. ',' .. self.z end
Point3 = setmetatable({}, { __call = function(_, x, y, z)
   if type(x) == 'table' then return setmetatable({ x = x.x, y = x.y, z = x.z }, P3) end
   return setmetatable({ x = x, y = y, z = z }, P3)
end })
Point3.zero, Point3.one, Point3.unit_y = Point3(0, 0, 0), Point3(1, 1, 1), Point3(0, 1, 0)
local function Cube3(a, b) return { min = a, max = b } end
local UP = Point3.unit_y
local function key(x, y, z) return x .. ',' .. y .. ',' .. z end
local function pkey(p) return key(p.x, p.y, p.z) end

-- regions (alloc_region3): a set of points ------------------------------------------------------------------------------
local REG = {}
REG.__index = REG
local function region()
   return setmetatable({ pts = {} }, REG)
end
function REG:clear() self.pts = {} end
function REG:add_point(p) self.pts[pkey(p)] = Point3(p) end
function REG:subtract_point(p) self.pts[pkey(p)] = nil end
function REG:contains(p) return self.pts[pkey(p)] ~= nil end
function REG:add_region(r) for k, p in pairs(r.pts) do self.pts[k] = Point3(p) end end
function REG:translated(d) local r = region(); for _, p in pairs(self.pts) do r:add_point(p + d) end; return r end
function REG:get_area() local n = 0; for _ in pairs(self.pts) do n = n + 1 end; return n end
function REG:empty() return next(self.pts) == nil end
function REG:get_bounds()
   local mn, mx
   for _, p in pairs(self.pts) do
      if not mn then mn, mx = Point3(p), Point3(p) end
      mn.x, mn.y, mn.z = math.min(mn.x, p.x), math.min(mn.y, p.y), math.min(mn.z, p.z)
      mx.x, mx.y, mx.z = math.max(mx.x, p.x), math.max(mx.y, p.y), math.max(mx.z, p.z)
   end
   if not mn then return Cube3(Point3(0, 0, 0), Point3(0, 0, 0)) end
   return Cube3(mn, mx + Point3.one)
end
local function boxed_region()   -- _radiant.sim.alloc_region3()
   local r = region()
   return { modify = function(_, fn) fn(r) end, get = function() return r end }
end

-- the world ---------------------------------------------------------------------------------------------------------------
local W
local SIZE = 24
local function solid(x, y, z) return W.solid[key(x, y, z)] == true end
local function fill(x0, x1, y0, y1, z0, z1, v)
   for x = x0, x1 do for y = y0, y1 do for z = z0, z1 do W.solid[key(x, y, z)] = v ~= false or nil end end end
   W.version = W.version + 1
end
local function ent(name, o)
   local e = o or {}
   W.n = W.n + 1
   e._id = e._id or (100 + W.n)
   e._name = name
   e._valid = true
   e._comps = e._comps or {}
   function e:get_id() return self._id end
   function e:is_valid() return self._valid end
   function e:get_uri() return self._uri or ('test:' .. self._name) end
   function e:get_player_id() return self._player or '' end
   function e:get_component(n) return self._comps[n] end
   function e:get(n) return self._comps[n] end
   function e:add_component(n)
      local c = self._comps[n]
      if not c then
         c = { _name = n }
         if n == 'stonehearth:ladder' then
            function c:set_normal(v) self.normal = v; return self end
            function c:set_desired_height(h) self.desired = h; W.version = W.version + 1; return self end
            function c:get_desired_height() return self.desired or 0 end
         elseif n == 'vertical_pathing_region' then
            function c:set_region(r) self.region = r; return self end
            function c:get_region() return self.region end
         elseif n == 'mob' then
            function c:get_allow_vertical_adjacent() return self.vertical == true end
         end
         setmetatable(c, { __index = function(_, k) return function(self) return self end end })   -- other calls chain
         self._comps[n] = c
      end
      return c
   end
   function e:set_debug_text() end
   W.by_id[e._id] = e
   return e
end
local function place(e, p) e._loc = Point3(p); W.placed[e._id] = e end

-- topology model: labels the standable cells joined by steps (level / one up / one down) and finished ladders
local function standable(x, y, z) return not solid(x, y, z) and solid(x, y - 1, z) end
local function ladder_links()
   local links = {}
   local lm = W.LM
   for _, b in pairs(lm._sv.ladder_builders) do
      local l = b._sv.ladder
      if l and l:is_valid() then
         local vpr = l:get_component('vertical_pathing_region'):get_region():get()
         local desired = l:get_component('stonehearth:ladder'):get_desired_height()
         local area = vpr:get_area()
         if area > 0 and area >= desired then
            local base = l._loc
            local n = l:get_component('stonehearth:ladder').normal
            local top = Point3(base.x, base.y + area - 1, base.z)
            local exit = top + UP - n
            links[#links + 1] = { pkey(base), pkey(exit) }
         end
      end
   end
   return links
end
local function labels()
   local stamp = W.version .. ':' .. #ladder_links()
   if W.lab and W.lab_stamp == stamp then return W.lab end
   local lab, color = {}, 0
   local extra = {}
   for _, l in ipairs(ladder_links()) do
      extra[l[1]] = extra[l[1]] or {}; table.insert(extra[l[1]], l[2])
      extra[l[2]] = extra[l[2]] or {}; table.insert(extra[l[2]], l[1])
   end
   for x = -SIZE, SIZE do for z = -SIZE, SIZE do for y = 1, 14 do
      if standable(x, y, z) and not lab[key(x, y, z)] then
         color = color + 1
         local q = { { x, y, z } }
         lab[key(x, y, z)] = color
         local h = 1
         while h <= #q do
            local c = q[h]; h = h + 1
            local function try(nx, ny, nz)
               local k = key(nx, ny, nz)
               if math.abs(nx) <= SIZE and math.abs(nz) <= SIZE and not lab[k] and standable(nx, ny, nz) then
                  lab[k] = color; q[#q + 1] = { nx, ny, nz }
               end
            end
            for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
               for dy = -1, 1 do try(c[1] + d[1], c[2] + dy, c[3] + d[2]) end
            end
            for _, k in ipairs(extra[key(c[1], c[2], c[3])] or {}) do
               local a, b, cc = k:match('^(-?%d+),(-?%d+),(-?%d+)$')
               try(tonumber(a), tonumber(b), tonumber(cc))
            end
         end
      end
   end end end
   W.lab, W.lab_stamp = lab, stamp
   return lab
end
local truth
local function are_connected(unit, target)
   W.topo_calls = W.topo_calls + 1
   W.topo_by[target] = (W.topo_by[target] or 0) + 1                   -- (questions about each egg)
   if W.topo_throws and getmetatable(target) ~= P3 then error('topology not ready (test)') end   -- (calls about an egg)
   if W.queued and getmetatable(target) == P3 then return true end   -- (a colouring is queued: yes for cells; the give-ups of the
                                                                      -- #19 save came while the item's own answer was no)
   return truth(unit, target)
end
local function are_strictly_connected(unit, target)
   if W.uncoloured then return false end                              -- (not coloured yet: the engine says no)
   return truth(unit, target)
end
truth = function(unit, target)
   local lab = labels()
   local u = lab[pkey(unit._loc)]
   if not u then return false end
   if type(target) == 'table' and getmetatable(target) == P3 then
      return lab[pkey(target)] == u
   end
   local p = target._loc
   for _, d in ipairs({ Point3(0, 0, 0), Point3(1, 0, 0), Point3(-1, 0, 0), Point3(0, 0, 1), Point3(0, 0, -1) }) do
      if lab[pkey(p + d)] == u then return true end
   end
   return false
end


-- the world for this test --------------------------------------------------------------------------------------------------
local PLAYER = 'player_1'
local CFG = 'mods.stonehearth_expanded_bugfix.crafter_ladders'
local CC_FILE = 'stonehearth/components/crafter/crafter_component.lua'
local CC_SRC = read(K .. '/components/crafter/crafter_component.lua')
local CL, S                                                        -- the fix's state (stonehearth_expanded_bugfix._crafter_ladders)
local function bind(a, b)
   if type(b) == 'function' then return function(...) return b(a, ...) end end
   return a
end
local function load_cc(shift)                                      -- the real stock CrafterComponent, under its real name
   W.CC = assert(loadstring((shift and '\n' or '') .. CC_SRC, '@' .. CC_FILE))()
   W.stock_started = W.CC._on_started_looking_for_ingredients
   W.modules['stonehearth.components.crafter.crafter_component'] = W.CC
end
local function new_cc(c)                                           -- a crafter component of the current class
   local cc = setmetatable({ _entity = c, _sv = {}, __saved_variables = ds() }, { __index = W.CC })
   c._comps['stonehearth:crafter'] = cc
   return cc
end
local function load_mod()                                          -- the mod as the game loads it; its fixes apply
   _G.stonehearth_expanded_bugfix = nil
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   local l = W.req_loaded
   W.req_loaded = {}
   for _, fn in ipairs(l) do fn() end
   CL = stonehearth_expanded_bugfix._crafter_ladders
   S = CL and CL.state
end
local function game_loaded()
   local l = W.loaded
   W.loaded = {}
   for _, fn in ipairs(l) do fn() end
end

local function world(opts)
   opts = opts or {}
   W = { solid = {}, version = 0, n = 0, by_id = {}, placed = {}, log = {}, config = opts.config or {}, now = 1000,
         loop_once = {}, loaded = {}, req_loaded = {}, intervals = {}, topo_calls = 0, topo_by = {}, modules = {},
         listeners = {}, groups = {}, reconsidered = 0, tracking = {}, citizens = {}, searches = {},
         defaults = opts.defaults or { crafter_ladders = true } }
   _G.aoc = nil
   _G.class = class
   _G.checks = noop
   _G._radiant = { csg = { Point3 = Point3, Cube3 = Cube3, Region3 = region, Color3 = {}, Point2 = {}, Rect2 = {}, Region2 = {}, Quaternion = {} },
                   voxel = {}, physics = { Physics = { CLIP_SOLID = 1 } }, om = { Mob = { HUMANOID = 1 }, Entity = 'Entity' },
                   math = { get_default_rng = function() return { get_int = function(_, a) return a end } end },
                   sim = { topology = { are_connected = are_connected, are_strictly_connected = are_strictly_connected },
                           alloc_region3 = boxed_region,
                           get_entity_reach = function() return 4, 1 end } }
   local CONTROLLERS = {}
   local function create_controller(name, ...)
      local cls = assert(CONTROLLERS[name], 'no controller ' .. tostring(name))
      local o = setmetatable({ _sv = {}, __saved_variables = ds() }, { __index = cls })
      if o.initialize then o:initialize() end
      if o.create then o:create(...) end
      if o.activate then o:activate() end
      local user_destroy = cls.destroy
      o.destroy = function(self)                                       -- a destroyed controller has no methods left
         if self._dead then return end
         self._dead = true
         if user_destroy then user_destroy(self) end
         setmetatable(self, nil)
         self.destroy = noop
      end
      return o
   end
   local function listen(obj, ev, a, b)
      local l = { obj = obj, ev = ev, fn = bind(a, b), live = true }
      if obj == radiant and ev == 'radiant:required_loaded' then W.req_loaded[#W.req_loaded + 1] = l.fn end
      W.listeners[#W.listeners + 1] = l
      return { destroy = function() l.live = false end }
   end
   local function trigger(obj, ev, args)
      for _, l in ipairs(W.listeners) do
         if l.live and l.obj == obj and l.ev == ev then l.fn(args) end
      end
   end
   _G.radiant = {
      class = class, mixin = mixin, is_server = true, _root_entity_id = 1,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = nop_logger },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               merge_into_table = function(a, b) for k, v in pairs(b or {}) do a[k] = v end; return a end,
               is_string = function(v) return type(v) == 'string' end },
      resources = { load_json = function(p)
                       if p == 'stonehearth/stonehearth_expanded/defaults.json' then return W.defaults end
                       if p == 'stonehearth:data:resource_constants' then                 -- (its stone entry, as stock's)
                          return { resources = { ['stone resource'] = { name = 'i18n(stonehearth:ui.data.constants.stone_resource_name)' } } }
                       end
                    end },
      get_realtime = function() return W.now end,
      create_controller = create_controller,
      on_game_loop_once = function(_, fn) W.loop_once[#W.loop_once + 1] = fn; return { destroy = noop } end,
      events = { listen = listen,
                 listen_once = function(obj, ev, a, b)
                    local fn = bind(a, b)
                    if ev == 'radiant:game_loaded' then W.loaded[#W.loaded + 1] = fn end
                    return { destroy = noop }
                 end,
                 trigger = trigger, trigger_async = trigger },
      effects = { run_effect = function() return { stop = noop } end },
      terrain = {
         in_bounds = function(p) return p.y >= 0 end,
         is_blocked = function(p) return solid(p.x, p.y, p.z) end,
         is_standable = function(p) return standable(p.x, p.y, p.z) end,
         get_entities_at_point = function(p)
            local out = {}
            if solid(p.x, p.y, p.z) then out[1] = W.root end
            for id, e in pairs(W.placed) do if e._valid and e._loc == p then out[id] = e end end
            return out
         end,
         get_entities_in_cube = function(c, filter)
            local out = {}
            for id, e in pairs(W.placed) do
               local p = e._loc
               if e._valid and p.x >= c.min.x and p.x < c.max.x and p.y >= c.min.y and p.y < c.max.y and p.z >= c.min.z and p.z < c.max.z
                     and (not filter or filter(e)) then
                  out[id] = e
               end
            end
            return out
         end,
         place_entity_at_exact_location = function(e, p) place(e, p) end,
      },
      entities = {
         create_entity = function(uri, o) local e = ent(uri, { _uri = uri, _player = o and type(o.owner) == 'string' and o.owner or '' }); return e end,
         destroy_entity = function(e) e._valid = false; W.placed[e._id] = nil; W.version = W.version + 1 end,
         get_world_grid_location = function(e) return e._loc and Point3(e._loc) end,
         get_world_location = function(e) return e._loc and Point3(e._loc) end,
         get_player_id = function(e) return e:get_player_id() end,
         get_work_player_id = function(e) return e:get_player_id() end,
         get_custom_name = function(e) return e._name end,
         get_component_data = function() return nil end,
         get_entity = function(id) return W.by_id[id] end,
      },
      mods = { require = function(n) return W.modules[n] end, load_script = function(n) return W.modules[n] end },
   }
   _G.require = function(n)
      if n == 'services.server.town.orchestrators.craft_items_orchestrator' then return {} end
      if n == 'constants' then return { crafting = { ITEM_QUALITY_CHANCES = {}, SEARCH_FOR_INGREDIENTS_TIMEOUT = '45m+5m' }, construction = {} } end
      local m = W.modules[n] or W.modules['stonehearth.' .. n] or W.modules[n:gsub('^stonehearth%.', '')]
      if m == nil then error('test require: no module ' .. tostring(n)) end
      return m
   end
   W.modules['lib.csg.csg_lib'] = {}
   W.modules['lib.building.fixture_utils'] = {}
   local function load(path, name, src) return assert(loadstring(src or read(path), '@' .. name))() end
   local BU = load(K .. '/lib/build_util.lua', 'stonehearth/lib/build_util.lua')
   W.modules['lib.build_util'] = BU
   W.modules['stonehearth.lib.build_util'] = BU
   local LM = load(K .. '/services/server/build/ladder_manager.lua', 'stonehearth/services/server/build/ladder_manager.lua')
   local LB = load(K .. '/services/server/build/ladder_builder.lua', 'stonehearth/services/server/build/ladder_builder.lua')
   local LBD = load(K .. '/services/server/build/ladder_builder_destructor.lua', 'stonehearth/services/server/build/ladder_builder_destructor.lua')
   if A then                                                         -- the reporter plays with ACE: its ladder patches too
      mixin(LM, load(A .. '/monkey_patches/ace_ladder_manager.lua', 'stonehearth_ace/monkey_patches/ace_ladder_manager.lua'))
      mixin(LB, load(A .. '/monkey_patches/ace_ladder_builder.lua', 'stonehearth_ace/monkey_patches/ace_ladder_builder.lua'))
   end
   CONTROLLERS['stonehearth:build:ladder_builder'] = LB
   CONTROLLERS['stonehearth:build:ladder_builder:destructor'] = LBD
   local lm = setmetatable({ _sv = {}, __saved_variables = ds() }, { __index = LM })
   lm:initialize()
   W.LM = lm
   local town = { get_task_group = function() return true end, set_requested_task = noop,
                  create_task_for_group = function()
                     local t = {}
                     function t:set_source() return self end
                     function t:start() return self end
                     function t:destroy() end
                     return t
                  end }
   local pop = { get_citizens = function() local list = W.citizens
                    return { each = function() local i = 0; return function() i = i + 1; if list[i] then return list[i]:get_id(), list[i] end end end } end }
   local tracker = { get_tracking_data = function()
                        return { contains = function(_, k) return W.tracking[k] ~= nil end, get = function(_, k) return W.tracking[k] end }
                     end }
   _G.stonehearth = {
      build = { _sv = { ladder_manager = lm }, __saved_variables = ds(),
                request_ladder_to = function(self, ...) return self._sv.ladder_manager:request_ladder_to(...) end },
      town = { get_town = function() return town end },
      population = { get_population = function(_, p) if p == PLAYER then return pop end return nil end,
                     get_all_populations = function() return { [PLAYER] = pop } end },
      inventory = { get_inventory = function(_, p)
                       if p ~= PLAYER then return nil end
                       return { get_item_tracker = function(_, name) if name == 'stonehearth:usable_item_tracker' then return tracker end end }
                    end },
      job = { get_job_info = function(_, p, uri)                     -- the job's order list: W.orders (recipes' ingredients)
                 if p ~= PLAYER then return nil end
                 return { get_order_list = function() W.order_list._sv.orders = W.orders; return W.order_list end }
              end },
      catalog = { get_catalog_data = function(_, uri) return { display_name = 'i18n(test:' .. uri .. ')' } end,
                  get_material_object = function(_, m) return { get_id = function() return m end } end,
                  get_materials_to_matching_uris = function() return { ['stone resource'] = { ['test:stone'] = true } } end },
      ai = { reconsider_entity = function() W.reconsidered = W.reconsidered + 1 end,
             create_task_group = function(_, cls)                   -- the spec as stock's TaskGroupSpec takes it
                local spec = { cls = cls, tasks = {} }
                function spec:declare_permanent_task(act, args, u) self.tasks[#self.tasks + 1] = { act = act, args = args, u = u }; return self end
                function spec:declare_task(act, u) self.tasks[#self.tasks + 1] = { act = act, u = u }; return self end
                function spec:instantiate()
                   local g = { spec = self, workers = {}, alive = true }
                   function g:add_worker(w) self.workers[w:get_id()] = w; return self end
                   function g:remove_worker(w) self.workers[w:get_id()] = nil; return self end
                   function g:destroy() self.alive = false; self.workers = {} end
                   W.groups[#W.groups + 1] = g
                   return g
                end
                return spec
             end },
      calendar = { set_interval = function(_, reason, d, fn)
                      local t = { reason = reason, fn = fn, alive = true }
                      function t:destroy() self.alive = false end
                      W.intervals[#W.intervals + 1] = t
                      return t
                   end,
                   get_elapsed_time = function() return W.now end },
      presence = { get_color_integer = function() return 0 end },
      client_state = {},
   }
   W.root = ent('root', { _id = 1 })                                  -- the terrain's entity (radiant._root_entity_id)
   W.by_id[1] = W.root
   -- the terrain (egg_hunt_ladders_test's): ground y 0; plateaus A, B, J; raised ground C with a pit; ledge D; W in water
   fill(-SIZE, SIZE, 0, 0, -SIZE, SIZE)
   fill(5, 9, 1, 5, -2, 2)             -- A: top 6
   fill(10, 20, 1, 6, 10, 20)          -- B: top 7
   fill(-24, -12, 1, 4, -24, -12)      -- C: raised ground, top 5 ...
   fill(-19, -17, 1, 4, -19, -17, false)   -- ... with a 3x3 pit down to y 1
   fill(-10, -6, 1, 3, 8, 12)          -- D: a 3-high ledge, top 4
   fill(18, 22, 1, 5, -12, -8)         -- W: top 6, water all around its foot
   fill(-2, 2, 1, 5, -22, -18)         -- J: top 6
   -- M: raised ground, top 12, with a mine as the #19 reporter's: a tunnel (floor 2) under rock, a one-wide shaft at its
   -- end open to y 8, and beside the shaft a bench pit (floor 7) open to M's top; nothing joins them
   fill(8, 18, 1, 11, -24, -14)
   fill(14, 16, 2, 4, -23, -19, false)  -- the tunnel, its roof 5..11
   fill(15, 15, 2, 8, -18, -18, false)  -- the shaft
   fill(14, 16, 7, 11, -17, -15, false) -- the bench pit
   for x = 17, 23 do for z = -13, -7 do
      if x == 17 or x == 23 or z == -13 or z == -7 then
         place(ent('water', { _comps = { ['stonehearth:water'] = {} } }), Point3(x, 1, z))
      end
   end end
   W.chest = ent('chest', { _player = PLAYER })                       -- a public storage
   -- the AI component (stock ai_component.lua:224 keeps key and data in _sv) and one order that needs stone
   W.AIC = { set_status_text_key = function(self, key, data) self._sv.status_text_key = key; self._sv.status_text_data = data end }
   W.modules['stonehearth.components.ai.ai_component'] = W.AIC
   W.orders = { { get_id = function() return 7 end,
                  get_recipe = function() return { ingredients = { { material = 'stone resource', count = 3 }, { uri = 'test:stone', count = 3 }, { uri = 'test:deep', count = 1 } } } end } }
   -- the job's order list (stock craft_order_list.lua: _stuck_orders, and the event its retry timer sends)
   W.order_list = { _sv = { orders = W.orders, secondary_orders = {} }, _stuck_orders = {} }
   W.changed = 0
   W.listeners[#W.listeners + 1] = { obj = W.order_list, ev = 'stonehearth:order_list_changed', live = true,
                                     fn = function() W.changed = W.changed + 1 end }
   load_cc()
   load_mod()
   -- the crafters of player_1: K and K2 on the raised ground C (the pit's rim), G on the ground
   local function crafter(name, p)
      local c = ent(name, { _player = PLAYER })
      place(c, p)
      new_cc(c)
      -- its pathfinder (pathfinder_component.lua:127): the search answers with the topology's truth, at once or when the
      -- test resolves it (W.path_async)
      c._comps['stonehearth:pathfinder'] = { find_path_to_entity = function(_, from, target, solved, exhausted)
         local s = { unit = c, target = target, solved = solved, exhausted = exhausted, live = true }
         W.searches[#W.searches + 1] = s
         if not W.path_async then
            s.done = true
            if truth(c, target) then solved() else exhausted() end
         end
         return { destroy = function() s.live = false end }
      end }
      c._comps['stonehearth:ai'] = setmetatable({ _entity = c, _sv = {} }, { __index = W.AIC })
      c._comps['stonehearth:job'] = { get_job_uri = function() return 'test:jobs:mason' end }
      W.citizens[#W.citizens + 1] = c
      return c
   end
   W.K = crafter('K', Point3(-14, 5, -14))
   W.K2 = crafter('K2', Point3(-13, 5, -13))
   W.G = crafter('G', Point3(-5, 1, -5))
   W.T = crafter('T', Point3(10, 12, -22))                          -- on M's top
end

-- an item of uri at p, loose on the ground (in = nil) or in a storage (in = an entity), counted by the usable item tracker
local function item(uri, p, inside)
   local e = ent(uri, { _uri = uri, _player = PLAYER })
   local parent = inside or W.root
   e._comps.mob = { get_parent = function() return parent end, get_allow_vertical_adjacent = function() return false end }
   if not inside then place(e, p) end
   local t = W.tracking[uri] or { items = {}, count = 0 }
   t.items[e:get_id()] = e
   t.count = t.count + 1
   W.tracking[uri] = t
   return e
end
-- the crafter's clock gives up on the ingredient (stock: its search starts, the interval fires, the abort event goes out);
-- stock_only: the search starts through the function stock's activate listened with before the fix applied
local function give_up(c, ing, stock_only)
   local cc = c:get_component('stonehearth:crafter')
   cc._missing_ingredient_timer = nil
   if stock_only then W.stock_started(cc, { ingredient = ing }) else cc:_on_started_looking_for_ingredients({ ingredient = ing }) end
   local t = cc._missing_ingredient_timer
   assert(t and t.fn, 'the crafter\'s clock did not start')
   t.fn()
end
local function check()                                             -- the fix's 5-minute check
   for _, t in ipairs(W.intervals) do
      if t.alive and t.reason == 'stonehearth_expanded_bugfix crafter_ladders' then t.fn(); return true end
   end
   return false
end
local function builders()
   local out = {}
   for _, b in pairs(W.LM._sv.ladder_builders) do out[#out + 1] = b end
   return out
end
local function ours()                                              -- our tagged requests: { h, t, b }
   local out = {}
   for _, b in ipairs(builders()) do
      for _, h in ipairs(b._sv.ladder_handles) do
         local t = h._sv._stonehearth_expanded_crafter_ladder
         if t then out[#out + 1] = { h = h, t = t, b = b } end
      end
   end
   return out
end
local function build_all()
   for _, b in ipairs(builders()) do if b.insta_build then b:insta_build() end end
   W.version = W.version + 1
end
local function live_group()
   local g
   for _, x in ipairs(W.groups) do if x.alive then assert(not g, 'two live groups'); g = x end end
   return g
end
local function workers(g)
   local names = {}
   for _, w in pairs(g and g.workers or {}) do names[#names + 1] = w._name end
   table.sort(names)
   return table.concat(names, ',')
end
local function logged(pat) for _, l in ipairs(W.log) do if l:find(pat, 1, true) then return true end end return false end
local function last_log(pat) local r; for _, l in ipairs(W.log) do if l:find(pat, 1, true) then r = l end end return r end
local STONE = { material = 'stone resource', count = 3 }

-- wiring --------------------------------------------------------------------------------------------------------------------
world()
expect(logged('crafter_ladders: applied'), 'wiring: applied (' .. tostring(last_log('crafter_ladders')) .. ')')
expect(logged('crafter_ladders: on ('), 'wiring: its "on" line')
expect(MOD_SRC:find("'ingredient_search_busy',\n                'crafter_ladders',", 1, true)
      and MOD_SRC:find('crafter_ladders = stonehearth_expanded_bugfix._fix_crafter_ladders,', 1, true),
      'wiring: in ORDER after ingredient_search_busy, and in APPLY')
expect(W.CC._on_started_looking_for_ingredients ~= W.stock_started, 'wiring: the search start is wrapped')
for _, case in ipairs({ { 'switched off', { config = { [CFG] = false } } }, { 'defaults.json off', { defaults = { crafter_ladders = false } } } }) do
   world(case[2])
   for i = 1, 5 do item('test:stone', Point3(-19 + (i % 3), 1, -19 + math.floor(i / 3))) end
   give_up(W.K, STONE)
   expect(#builders() == 0 and S.n.gave_up == 1, 'wiring ' .. case[1] .. ': a give-up, not a single ladder (' .. #builders() .. ')')
end

-- pit: K on the rim, the stone on the pit floor --------------------------------------------------------------------------------
world()
local pit = {}
for _, p in ipairs({ { -18, -18 }, { -19, -17 }, { -17, -19 }, { -18, -17 }, { -17, -18 } }) do
   pit[#pit + 1] = item('test:stone', Point3(p[1], 1, p[2]))
end
expect(not are_connected(W.K, pit[1]), 'pit: K does not reach the pit floor (the world as meant)')
give_up(W.K, STONE)
local r = ours()
expect(#builders() == 1 and #r == 1, 'pit: ONE request (' .. #builders() .. ' builders, ' .. #r .. ' ours)')
if r[1] then
   local b, h = r[1].b, r[1].h
   local base, to = b._sv.ladder._loc, h:get_climb_to()
   expect(base.y == 1 and to.y == 4 and base.x >= -19 and base.x <= -17 and base.z >= -19 and base.z <= -17,
         'pit: on the pit floor up to one below the rim: ' .. tostring(base) .. ' -> ' .. tostring(to))
   expect(b:get_category() == CL.CATEGORY and b:get_build_mode() == 'build',
         'pit: our own category, build mode (' .. tostring(b:get_category()) .. ', ' .. tostring(b:get_build_mode()) .. ')')
   expect(b._sv.user_extension_handle == h, 'pit: it carries the stock "Remove ladder" command (user_removable)')
   expect(b._sv.ladder:get_player_id() == PLAYER, 'pit: the player\'s ladder')
   expect(r[1].t.player == PLAYER and #r[1].t.crafters == 1 and r[1].t.crafters[1] == W.K:get_id() and r[1].t.box,
         'pit: tagged with the player, K and the walked box')
end
local g = live_group()
expect(g and workers(g) == 'K', 'pit: K is the only worker of the crafter-ladder group (' .. workers(g) .. ')')
if g then
   local acts = {}
   for _, t in ipairs(g.spec.tasks) do acts[#acts + 1] = t.act .. '/' .. tostring(t.args and t.args.category) end
   expect(g.spec.cls.does == 'stonehearth:crafting' and type(g.spec.cls.priority) == 'number' and g.spec.cls.args == nil
         and table.concat(acts, ' ') == 'stonehearth:build_ladder/' .. CL.CATEGORY .. ' stonehearth:teardown_ladder/' .. CL.CATEGORY,
         'pit: a stonehearth:crafting group with permanent build + teardown tasks of our category (' .. table.concat(acts, ' ') .. ')')
end
expect(logged('crafter_ladders: K cannot reach 5 stone resource'), 'pit: the log names the crafter and the stone (' .. tostring(last_log('cannot reach')) .. ')')

-- join: K2 gives up on the same stone; K again ------------------------------------------------------------------------------------
give_up(W.K2, STONE)
give_up(W.K, STONE)
r = ours()
expect(#builders() == 1 and #r == 1 and #r[1].t.crafters == 2, 'join: no second request, K2 is on the tag (' .. #builders() .. ', '
      .. (r[1] and #r[1].t.crafters or 0) .. ' crafters)')
expect(workers(live_group()) == 'K,K2' and S.n.joined == 1, 'join: K2 joined the group (' .. workers(live_group()) .. ')')

-- stands: built, the check makes it common, the group goes; K reaches the stone now ------------------------------------------------
build_all()
local rc = W.reconsidered
expect(check(), 'stands: the check timer runs')
expect(r[1].b:get_category() == 'common' and W.reconsidered > rc, 'stands: now a stock common ladder, reconsidered (' .. tostring(r[1].b:get_category()) .. ')')
expect(live_group() == nil and not check(), 'stands: the group and the check timer are gone')
expect(#ours() == 1 and r[1].h:is_valid() and r[1].b._sv.ladder:is_valid(), 'stands: the ladder stays (our request kept)')
expect(are_connected(W.K, pit[1]), 'stands: K reaches the pit floor')
local n_enough = S.n.enough
give_up(W.K, STONE)
expect(#builders() == 1 and S.n.enough == n_enough + 1, 'stands: a give-up now asks for nothing (enough in reach)')

-- reach / storage / short / water: no ladder ------------------------------------------------------------------------------------------
for _, p in ipairs({ { -4, -5 }, { -3, -5 }, { -4, -4 } }) do item('test:rock', Point3(p[1], 1, p[2])) end
give_up(W.G, { uri = 'test:rock', count = 3 })
expect(#builders() == 1, 'reach: G reaches the rock: no ladder')
for i = 1, 3 do item('test:ore', nil, W.chest) end
for _, x in ipairs({ 6, 7, 8 }) do item('test:ore', Point3(x, 6, 0)) end
give_up(W.G, { uri = 'test:ore', count = 3 })
expect(#builders() == 1, 'storage: 3 in storage: no ladder (storage counts, as stock)')
for _, x in ipairs({ 14, 15 }) do item('test:gem', Point3(x, 7, 15)) end
local n_short = S.n.short
give_up(W.G, { uri = 'test:gem', count = 3 })
expect(#builders() == 1 and S.n.short == n_short + 1, 'short: 2 out of reach for 3: no ladder')
item('test:wet', Point3(20, 6, -10))
give_up(W.G, { uri = 'test:wet', count = 1 })
expect(#builders() == 1 and S.n.no_spot == 1 and logged('no ladder: no ladder spot within'),
      'water: every foot in water: no spot, logged (' .. tostring(last_log('test:wet')) .. ')')

-- cap: three plateaus; two ladders, the third waits and gets one after they stand -------------------------------------------------
item('test:a', Point3(7, 6, 0))
item('test:b', Point3(15, 7, 15))
item('test:j', Point3(0, 6, -20))
give_up(W.G, { uri = 'test:a', count = 1 })
give_up(W.G, { uri = 'test:b', count = 1 })
give_up(W.G, { uri = 'test:j', count = 1 })
expect(#ours() == 3 and S.n.capped == 1 and logged('2 ladders are being built already'), 'cap: two new ladders, the third waits (' .. #ours() .. ' ours)')
local ra
for _, x in ipairs(ours()) do if x.h:get_climb_to().x >= 4 and x.h:get_climb_to().x <= 10 and x.h:get_climb_to().y == 5 then ra = x end end
expect(ra and ra.b._sv.ladder._loc.y == 1, 'cap: A\'s ladder: from the ground up the plateau\'s edge (' .. tostring(ra and ra.b._sv.ladder._loc) .. ')')
give_up(W.G, { uri = 'test:j', count = 1 })
expect(#ours() == 3, 'cap: waiting: the next give-up asks again only after its wait')
build_all()
check()
W.now = W.now + CL.RETRY
give_up(W.G, { uri = 'test:j', count = 1 })
expect(#ours() == 4 and workers(live_group()) == 'G', 'cap: after they stand, J gets its ladder (' .. #ours() .. ' ours)')

-- removed: the player removes our ladder while it is built ---------------------------------------------------------------------------
item('test:d', Point3(-8, 4, 10))
give_up(W.G, { uri = 'test:d', count = 1 })
local rd
for _, x in ipairs(ours()) do if x.h:get_climb_to().y == 3 then rd = x end end
expect(rd ~= nil and #ours() == 5, 'removed: D gets a ladder (' .. #ours() .. ' ours)')
if rd then
   local key_d = tostring(rd.t.key)
   rd.b:remove_user_extension(PLAYER)
   check()
   expect(S.n.removed == 1 and stonehearth.build._sv[CL.REFUSED] and stonehearth.build._sv[CL.REFUSED][key_d],
         'removed: counted, the spot saved as refused (' .. key_d .. ')')
   expect(rd.b._sv.category == 'common', 'removed: its teardown is any hauler\'s (common)')
   local n_ref = S.n.refused
   W.now = W.now + CL.RETRY
   give_up(W.G, { uri = 'test:d', count = 1 })
   expect(S.n.refused == n_ref + 1 and #ours() == 4, 'removed: a later give-up there asks for nothing (' .. #ours() .. ' ours)')
end

-- load: a fresh mod; the saved requests are adopted; a crafter activated before the fix applied is listened to ---------------------
for _, l in ipairs(W.listeners) do l.live = false end                  -- (a load: the old session's listeners are gone)
for _, t in ipairs(W.intervals) do t.alive = false end
W.loaded = {}                                                          -- (the old session's game_loaded handlers do not run again)
for _, x in ipairs(W.groups) do x.alive = false end
load_cc()
for _, c in ipairs(W.citizens) do new_cc(c) end                        -- activated with stock's function (before the fix applies)
load_mod()
game_loaded()
expect(logged('crafter_ladders: the loaded game holds 4 crafter ladder(s): 1 being built, 3 standing'),
      'load: the saved requests adopted (' .. tostring(last_log('the loaded game holds')) .. ')')
expect(workers(live_group()) == 'G' and check(), 'load: G back in the group, the check timer runs')
expect(logged('crafter_ladders: listening to 4 crafter(s) of the loaded game'), 'load: the 4 crafters are listened to')
item('test:g', Point3(-10, 1, -14))                                    -- on the ground beside C, below K
give_up(W.K, { uri = 'test:g', count = 1 }, true)
local rg
for _, x in ipairs(ours()) do if x.h:get_climb_to().y == 4 and x.h:get_climb_to().x == -11 then rg = x end end
expect(rg ~= nil and #ours() == 5, 'sweep: K (listened to at the load) asks for a ladder down C\'s wall (' .. #ours() .. ' ours)')
expect(rg and rg.b._sv.ladder._loc == Point3(-11, 1, -14), 'sweep: its foot on the ground at the wall (' .. tostring(rg and rg.b._sv.ladder._loc) .. ')')

-- off: switched off while two are built ---------------------------------------------------------------------------------------------
W.config[CFG] = false
check()
local common = 0
for _, x in ipairs(ours()) do if x.b._sv.category == 'common' then common = common + 1 end end
expect(common == #ours() and live_group() == nil and not check(), 'off: every ladder of ours is common, the group and the timer gone')
local before = #builders()
item('test:h', Point3(-9, 1, -15))
give_up(W.K, { uri = 'test:h', count = 1 })
expect(#builders() == before, 'off: no new request')

-- pin: a changed crafter_component.lua stands the fix down ---------------------------------------------------------------------------
W.log = {}
load_cc(true)
load_mod()
expect(logged('crafter_ladders: NOT applied') and logged('is not the stock one'), 'pin: stands down (' .. tostring(last_log('crafter_ladders')) .. ')')
expect(W.CC._on_started_looking_for_ingredients == W.stock_started, 'pin: the function untouched')


-- the #19 mine (M): T on M's top, ore on the tunnel floor; a shaft up to y 8 and a bench pit (floor 7) beside it, cut off
local DEEP = { uri = 'test:deep', count = 1 }
local function mine_world()
   world()
   W.deep = item('test:deep', Point3(15, 2, -22))
   expect(not truth(W.T, W.deep), 'mine: T does not reach the tunnel (the world as meant)')
   expect(not truth(W.T, Point3(15, 7, -16)), 'mine: nor the bench pit')
end
local function route_of(list)   -- our requests: "foot->climb_to" sorted
   local out = {}
   for _, x in ipairs(list) do out[#out + 1] = tostring(x.b._sv.ladder._loc) .. '->' .. tostring(x.h:get_climb_to()) end
   table.sort(out)
   return table.concat(out, ' ')
end

-- two: one ladder from the shaft floor to the bench, one from the bench to M's top; both asked at once, one route ---------
mine_world()
give_up(W.T, DEEP)
r = ours()
expect(#r == 2 and S.n.two == 1, 'two: two ladders asked (' .. #r .. ' ours; ' .. tostring(last_log('cannot reach 1 test:deep')) .. ')')
local first, second
for _, x in ipairs(r) do
   if x.b._sv.ladder._loc == Point3(15, 2, -18) then first = x else second = x end
end
expect(first and first.h:get_climb_to() == Point3(15, 6, -18), 'two: the first up the shaft wall to one below the bench (' .. route_of(r) .. ')')
expect(second and second.b._sv.ladder._loc.y == 7 and second.h:get_climb_to().y == 11, 'two: the second from the bench floor to one below M\'s top')
expect(first and second and first.t.route == second.t.route and first.t.route == tostring(second.t.key), 'two: one route (the last ladder\'s key on both tags)')
expect(logged('it builds 2 ladders: up to (15,6,-18)'), 'two: the log names both (' .. tostring(last_log('it builds 2')) .. ')')
expect(workers(live_group()) == 'T', 'two: T builds them (' .. workers(live_group()) .. ')')
build_all()
expect(truth(W.T, W.deep), 'two: both built: T reaches the ore')
check()
expect(#ours() == 2 and S.n.finished == 2 and live_group() == nil, 'two: both stand, kept; the group goes')

-- climb: a ladder already stands from the shaft floor to the bench; ONE new ladder from the bench --------------------------
mine_world()
local pl = stonehearth.build:request_ladder_to(PLAYER, Point3(15, 6, -18), Point3(0, 0, -1), { category = 'common' })
pl:get_builder():insta_build()
W.version = W.version + 1
expect(truth(W.T, Point3(15, 2, -18)) == false and truth(W.T, W.deep) == false, 'climb: the standing ladder alone does not reach T')
give_up(W.T, DEEP)
r = ours()
expect(#r == 1 and r[1].b._sv.ladder._loc.y == 7 and r[1].h:get_climb_to().y == 11 and S.n.two == 0,
      'climb: one ladder, from the bench (climbed to over the standing one) to M\'s top (' .. route_of(r) .. ')')

-- doomed: the ladder from the shaft floor to the bench is being taken down (no request left): not climbed; the route asks
-- for that spot again (the builder takes the request: no teardown) and the second one -----------------------------------
mine_world()
local dl = stonehearth.build:request_ladder_to(PLAYER, Point3(15, 6, -18), Point3(0, 0, -1), { category = 'common' })
local db = dl:get_builder()
db:insta_build()
dl:destroy()
W.version = W.version + 1
expect(db:get_build_mode() == 'teardown', 'doomed: the standing ladder is being taken down')
give_up(W.T, DEEP)
r = ours()
expect(#r == 2 and S.n.two == 1, 'doomed: not climbed: both ladders asked (' .. route_of(r) .. ')')
expect(db:get_build_mode() ~= 'teardown' or db:is_ladder_finished('teardown'), 'doomed: our request on its foot stops its teardown')

-- queued: the topology says yes to everything while a colouring is queued, and no strict answer: the path search decides -
mine_world()
W.queued, W.uncoloured, W.path_async = true, true, true
give_up(W.T, DEEP)
expect(#ours() == 0 and #W.searches == 1, 'queued: nothing asked before the path search answers (' .. #ours() .. ' ours, ' .. #W.searches .. ' searches)')
local marker = W.searches[1] and W.searches[1].target
expect(marker and marker:get_uri() == 'stonehearth:object:transient' and marker._loc == Point3(15, 7, -17),
      'queued: the search goes to a transient marker on the bench (the single ladder\'s top) (' .. tostring(marker and marker._loc) .. ')')
W.now = W.now + 60
give_up(W.T, DEEP)
expect(#W.searches == 1, 'queued: a give-up while the search runs starts no second one')
local function resolve()
   for _, s in ipairs(W.searches) do
      if not s.done and s.live then
         s.done = true
         if truth(s.unit, s.target) then s.solved() else s.exhausted() end
      end
   end
end
resolve()
expect(#ours() == 0 and S.n.no_way == 1 and logged('but T finds no way there'), 'queued: no way to the bench: nothing asked, logged ('
      .. tostring(last_log('finds no way')) .. ')')
expect(marker and not marker._valid and not W.placed[marker._id], 'queued: the marker is gone')
expect(S.bad['15,7,-17'] and S.bad['16,7,-15'], 'queued: the bench pit counts as out of reach for a while')
give_up(W.T, DEEP)
expect(#W.searches == 2 and #ours() == 0, 'queued: the next give-up looks again: a route past the bench, its search started')
resolve()
r = ours()
expect(#r == 2 and S.n.two == 1, 'queued: the search found M\'s top: the two ladders asked (' .. route_of(r) .. ')')
W.queued, W.uncoloured, W.path_async = nil, nil, nil


-- places: three places with more items but no ladder spot (in M's rock), the tunnel item fourth: the first give-up tries
-- the three, the next the tunnel ------------------------------------------------------------------------------------------
mine_world()
for _, y in ipairs({ 3, 4, 5 }) do
   item('test:deep', Point3(10, y, -15))
   item('test:deep', Point3(10, y, -15))
end
give_up(W.T, DEEP)
expect(#ours() == 0 and logged('T cannot reach 7 test:deep; no ladder'), 'places: the three fullest places first: no spot ('
      .. tostring(last_log('test:deep')) .. ')')
W.now = W.now + CL.RETRY + 1
give_up(W.T, DEEP)
expect(#ours() == 2, 'places: the next give-up tries the fourth: the tunnel\'s two ladders (' .. tostring(last_log('test:deep')) .. ')')

-- player: the player placed a ladder at the shaft (not built, a higher top): ours joins it, the player's command kept ----------
mine_world()
local ph = stonehearth.build:request_ladder_to(PLAYER, Point3(15, 7, -18), Point3(0, 0, -1), { category = 'common', user_removable = true })
local pb = ph:get_builder()
give_up(W.T, DEEP)
r = ours()
expect(#r == 2, 'player: both ladders asked (' .. #r .. ' ours; ' .. tostring(last_log('test:deep')) .. ')')
expect(pb._sv.user_extension_handle == ph and #pb._sv.ladder_handles == 2, 'player: ours joined the player\'s ladder, its "Remove ladder" handle kept')

-- stuck (crafter_stuck_status): the activity says "stuck" instead of "idle" ------------------------------------------------------
local IDLE = 'stonehearth:ai.actions.status_text.idle'
local STONE_NAME = 'i18n(stonehearth:ui.data.constants.stone_resource_name)'
local function idle(c)                                             -- the idle action starts (stock idle_action.lua:20)
   local ai = c:get_component('stonehearth:ai')
   ai:set_status_text_key(IDLE)
   return ai._sv.status_text_key, ai._sv.status_text_data
end
local function pit_stone()
   for _, p in ipairs({ { -18, -18 }, { -19, -17 }, { -17, -19 }, { -18, -17 }, { -17, -18 } }) do item('test:stone', Point3(p[1], 1, p[2])) end
end
world()
pit_stone()
local sk, sd = idle(W.K)
expect(sk == IDLE and S.n.stuck == 0, 'stuck: before a give-up K is idle (' .. tostring(sk) .. ')')
give_up(W.K, STONE)
sk, sd = idle(W.K)
expect(sk == CL.STUCK_LADDER_KEY and sd and sd.target_display_name == STONE_NAME and sd.target_custom_name == '',
      'stuck: K, its ladder being built, waits for a ladder to Stone (' .. tostring(sk) .. ', ' .. tostring(sd and sd.target_display_name) .. ')')
expect(logged('crafter_stuck_status: K is stuck: it cannot reach stone resource'), 'stuck: logged (' .. tostring(last_log('crafter_stuck_status: K')) .. ')')
local kai = W.K:get_component('stonehearth:ai')
kai:set_status_text_key('stonehearth:ai.actions.status_text.build_ladder', { x = 1 })
expect(kai._sv.status_text_key == 'stonehearth:ai.actions.status_text.build_ladder' and kai._sv.status_text_data.x == 1,
      'stuck: its other activities are shown as they are')
sk = idle(W.K2)
expect(sk == IDLE, 'stuck: K2 never gave up: idle (' .. tostring(sk) .. ')')
W.order_list._stuck_orders[7] = true                               -- (the game marked its order stuck at the give-up)
local changed0 = W.changed
build_all()
check()
sk = idle(W.K)
expect(sk == IDLE and S.stuck[W.K:get_id()] == nil, 'stuck: its ladder stands, K may reach the stone: idle until it gives up again (' .. tostring(sk) .. ')')
expect(logged('crafter_auto_retry: K has its ladders standing: it tries its order again now (1 stuck mark(s) cleared')
      and W.order_list._stuck_orders[7] == nil and W.changed == changed0 + 1,
      'retry: its ladders stand: the order\'s stuck mark cleared, the order list\'s change sent once (' .. tostring(last_log('crafter_auto_retry')) .. ', '
      .. (W.changed - changed0) .. ' sent)')

world({ config = { [CFG] = false } })                              -- the ladders off: the status still says why
pit_stone()
give_up(W.K, STONE)
sk, sd = idle(W.K)
expect(#builders() == 0 and sk == CL.STUCK_KEY and sd.target_display_name == STONE_NAME,
      'stuck: ladders off: "can\'t reach Stone", no ladder (' .. tostring(sk) .. ', ' .. #builders() .. ' builders)')
radiant.events.trigger(W.K, CL.CRAFTED, {})
sk = idle(W.K)
expect(sk == IDLE, 'stuck: K crafted something: idle (' .. tostring(sk) .. ')')
give_up(W.K, STONE)
expect(idle(W.K) == CL.STUCK_KEY, 'stuck: given up again: stuck again')
local kept_orders = W.orders
W.orders = {}
sk = idle(W.K)
expect(sk == IDLE and S.stuck[W.K:get_id()] == nil, 'stuck: no order needs stone any more: idle (' .. tostring(sk) .. ')')
W.orders = kept_orders
give_up(W.K, STONE)
W.now = W.now + CL.STUCK_FOR - 10
expect(idle(W.K) == CL.STUCK_KEY, 'stuck: still stuck within ' .. CL.STUCK_FOR .. ' game seconds')
W.now = W.now + 20
expect(idle(W.K) == IDLE, 'stuck: no give-up for ' .. CL.STUCK_FOR .. ' game seconds: idle')
give_up(W.K, { uri = 'test:stone', count = 3 })
sk, sd = idle(W.K)
expect(sk == CL.STUCK_KEY and sd.target_display_name == 'i18n(test:test:stone)', 'stuck: an item ingredient shows its catalog name ('
      .. tostring(sd and sd.target_display_name) .. ')')
for _, p in ipairs({ { -4, -5 }, { -3, -5 }, { -4, -4 } }) do item('test:rock', Point3(p[1], 1, p[2])) end
W.orders[1].get_recipe = function() return { ingredients = { { uri = 'test:rock', count = 3 } } } end
give_up(W.G, { uri = 'test:rock', count = 3 })
expect(idle(W.G) == IDLE and S.stuck[W.G:get_id()] == nil, 'stuck: G reaches its rock (given up for another reason): idle')

-- retry (crafter_auto_retry): the stone comes within reach (carried into storage): K tries again at the next look ---------
local function retry_look()                                        -- the fix's 10-minute look
   for _, t in ipairs(W.intervals) do
      if t.alive and t.reason == CL.RETRY_REASON then t.fn(); return true end
   end
   return false
end
local function retry_timer_alive()
   for _, t in ipairs(W.intervals) do if t.alive and t.reason == CL.RETRY_REASON then return true end end
   return false
end
world({ config = { [CFG] = false } })
pit_stone()
expect(not retry_timer_alive(), 'retry: no timer while nobody is stuck')
give_up(W.K, STONE)
W.order_list._stuck_orders[7] = true
local changed1 = W.changed
expect(retry_timer_alive() and retry_look() and idle(W.K) == CL.STUCK_KEY and W.changed == changed1,
      'retry: the stone still out of reach: no retry at a look, K still stuck')
for i = 1, 3 do item('test:stone', nil, W.chest) end
expect(retry_look(), 'retry: its look runs')
expect(idle(W.K) == IDLE and S.stuck[W.K:get_id()] == nil and W.order_list._stuck_orders[7] == nil and W.changed == changed1 + 1
      and S.n.retried == 1 and logged('crafter_auto_retry: K can reach enough stone resource now (3 of 3)'),
      'retry: 3 stone in storage: K tries its order again (' .. tostring(last_log('crafter_auto_retry')) .. ')')
retry_look()
expect(not retry_timer_alive(), 'retry: nobody stuck any more: its timer goes')
expect(logged('crafter_auto_retry: on ('), 'retry: its "on" line')

world({ config = { [CFG] = false, ['mods.stonehearth_expanded_bugfix.crafter_auto_retry'] = false } })
pit_stone()
give_up(W.K, STONE)
expect(not retry_timer_alive() and idle(W.K) == CL.STUCK_KEY, 'retry: switched off: no timer, K shown as stuck')
world({ config = { [CFG] = false } })
pit_stone()
give_up(W.K, STONE)
W.config['mods.stonehearth_expanded_bugfix.crafter_auto_retry'] = false        -- switched off while K is stuck
for i = 1, 3 do item('test:stone', nil, W.chest) end
retry_look()
expect(idle(W.K) == CL.STUCK_KEY and S.n.retried == 0, 'retry: switched off while stuck: the look does nothing (the game\'s own retry)')

-- errand (crafter_auto_retry): the game's real give-up while K runs a restock errand, stone in reach: retried at the next look
local function errand(c, on)                                       -- its AI run stack (ingredient_search_busy's crafter_runs_task)
   local acts = { 'stonehearth:top', 'stonehearth:task_group', 'stonehearth:execute_restock_errand' }
   rawset(c:get_component('stonehearth:ai'), '_run_stack', on and {
      get_size = function() return #acts end,
      get = function(_, i) return { get_activity = function() return acts[i + 1] end } end } or nil)
end
local function stopped(c, ing, flat)                               -- collect_ingredient.lua:57 (the order marked stuck)
   -- the game's shape: _stop_searching is the abort event's listener, so it gets that event's args and sends them on
   -- wrapped once more ({ ingredient = { ingredient = ing } }, stock :49/57, ACE :54/62); flat = a mod that fixes it
   radiant.events.trigger(c, CL.STOPPED, { ingredient = flat and ing or { ingredient = ing } })
end
local est
world({ config = { [CFG] = false } })
for i = 1, 3 do item('test:stone', nil, W.chest) end
give_up(W.K, STONE)                                                -- (the clock's firing: K reaches enough, no record)
expect(S.stuck[W.K:get_id()] == nil, 'errand: the clock fired, K reaches enough: nothing kept')
W.order_list._stuck_orders[7] = true                               -- (the game marks the order at the give-up)
local changed_i = W.changed
stopped(W.K, STONE)
est = S.stuck[W.K:get_id()]
expect(est and est.idled and not est.errand and S.n.idled == 1 and S.n.errand == 0,
      'idle: K idled when it gave up (it searched): kept for the fallback only')
CL.wrap_status()                                                   -- (on in a game once anyone was stuck)
expect(idle(W.K) == IDLE, 'idle: no "stuck" text')
W.now = W.now + CL.IDLE_AFTER - 60
retry_look()
expect(S.stuck[W.K:get_id()] and W.order_list._stuck_orders[7] and W.changed == changed_i,
      'idle: within the hour the game\'s own retry goes first: nothing done')
errand(W.K, true)
local changed2 = W.changed
stopped(W.K, STONE)
est = S.stuck[W.K:get_id()]
expect(est and est.errand and not est.idled and S.n.errand == 1 and retry_timer_alive(), 'errand: K ran a restock errand: kept for the retry ('
      .. tostring(est and est.errand) .. ')')
CL.wrap_status()                                                   -- (on in a game once anyone was stuck)
expect(idle(W.K) == IDLE, 'errand: no "stuck" text (K is not stuck)')
expect(not logged('is stuck'), 'errand: no "is stuck" line')
retry_look()
expect(S.stuck[W.K:get_id()] == nil and W.order_list._stuck_orders[7] == nil and W.changed == changed2 + 1 and S.n.errand_retried == 1
      and logged('crafter_auto_retry: K gave up on stone resource while it ran task_group>execute_restock_errand, with enough in reach (3 of 3)'),
      'errand: the next look: K tries its order again (' .. tostring(last_log('crafter_auto_retry')) .. ')')
expect(CL.stopped_ingredient({ ingredient = { ingredient = STONE } }) == STONE and CL.stopped_ingredient({ ingredient = STONE }) == STONE
      and CL.stopped_ingredient({}) == nil and CL.stopped_ingredient(nil) == nil,
      'give-up event: the ingredient read from the game\'s wrapped shape and from the flat one')
W.order_list._stuck_orders[7] = true
stopped(W.K, STONE, true)
est = S.stuck[W.K:get_id()]
expect(est and est.errand and S.n.errand == 2, 'errand: the flat event shape (a mod that fixes the game\'s) is kept as well')
retry_look()
expect(S.stuck[W.K:get_id()] == nil and S.n.errand_retried == 2, 'errand: ... and retried at the next look')
world({ config = { [CFG] = false } })
pit_stone()
give_up(W.K, STONE)                                                -- (each call a new clock: idle, so stock decides)
errand(W.K, true)
stopped(W.K, STONE)
est = S.stuck[W.K:get_id()]
expect(est and not est.errand and S.n.errand == 0 and idle(W.K) == CL.STUCK_KEY,
      'errand: the stone out of reach: a "can\'t reach" record, not an errand one (' .. tostring(est and est.errand) .. ')')
world({ config = { [CFG] = false } })                              -- idle give-up, still marked an hour on: our fallback
for i = 1, 3 do item('test:stone', nil, W.chest) end
give_up(W.K, STONE)
W.order_list._stuck_orders[7] = true
stopped(W.K, STONE)
local changed3 = W.changed
W.now = W.now + CL.IDLE_AFTER + 1
retry_look()
expect(S.stuck[W.K:get_id()] == nil and W.order_list._stuck_orders[7] == nil and W.changed == changed3 + 1 and S.n.idle_retried == 1
      and logged('crafter_auto_retry: K gave up on stone resource while it idled, and the game\'s own retry had not brought it back in 60 game minutes (3 of 3 in reach)'),
      'idle: an hour on, still marked stuck: our retry, the fallback (' .. tostring(last_log('crafter_auto_retry')) .. ')')
world({ config = { [CFG] = false } })                              -- idle give-up the game retried first
for i = 1, 3 do item('test:stone', nil, W.chest) end
give_up(W.K, STONE)
stopped(W.K, STONE)                                                -- (the mark already cleared by the game's own retry)
local changed4 = W.changed
W.now = W.now + CL.IDLE_AFTER + 1
retry_look()
expect(S.stuck[W.K:get_id()] == nil and W.changed == changed4 and S.n.game_retried == 1 and S.n.idle_retried == 0
      and not logged('crafter_auto_retry: K gave up'), 'idle: the game retried it first: dropped, nothing sent, no line')

world({ config = { [CFG] = false } })                              -- no stone anywhere: nothing to retry
give_up(W.K, STONE)
errand(W.K, true)
stopped(W.K, STONE)
expect(S.stuck[W.K:get_id()] == nil and S.n.errand == 0, 'errand: no stone anywhere: nothing kept')
world({ config = { [CFG] = false } })                              -- "can't reach", then the stone comes into reach
pit_stone()
give_up(W.K, STONE)
for i = 1, 3 do item('test:stone', nil, W.chest) end
errand(W.K, true)
stopped(W.K, STONE)
est = S.stuck[W.K:get_id()]
expect(est and not est.errand and S.n.errand == 0 and idle(W.K) == CL.STUCK_KEY, 'errand: a "can\'t reach" record stays one')
retry_look()
expect(logged('crafter_auto_retry: K can reach enough stone resource now (3 of 3)'), 'errand: ... and is retried as one')
world({ config = { [CFG] = false, ['mods.stonehearth_expanded_bugfix.crafter_auto_retry'] = false } })
for i = 1, 3 do item('test:stone', nil, W.chest) end
give_up(W.K, STONE)
errand(W.K, true)
stopped(W.K, STONE)
expect(S.stuck[W.K:get_id()] == nil and S.n.errand == 0, 'errand: switched off: nothing kept')

world({ config = { [CFG] = false, ['mods.stonehearth_expanded_bugfix.crafter_stuck_status'] = false } })
pit_stone()
give_up(W.K, STONE)
expect(idle(W.K) == IDLE and S.n.stuck == 1, 'stuck: switched off: idle (the record kept for the retry)')
expect(logged('crafter_stuck_status: off ('), 'stuck: its "off" line')
for i = 1, 3 do item('test:stone', nil, W.chest) end
retry_look()
expect(S.n.retried == 1, 'retry: works with the stuck status off')

world({ config = { [CFG] = false, ['mods.stonehearth_expanded_bugfix.crafter_stuck_status'] = false,
                   ['mods.stonehearth_expanded_bugfix.crafter_auto_retry'] = false } })
pit_stone()
give_up(W.K, STONE)
expect(idle(W.K) == IDLE and S.n.stuck == 0, 'stuck: both switched off: idle, nothing kept')

-- the texts: the game's own locale (stock en.json + our two keys, patches/smod and its .shdiff)
local repo = MOD_PATH:gsub('\\', '/'):gsub('mods/stonehearth_expanded_bugfix/[^/]*$', '')
local okj, en = pcall(read, repo .. 'patches/smod/stonehearth/locales/en.json')
for _, k in ipairs({ CL.STUCK_KEY, CL.STUCK_LADDER_KEY }) do
   local leaf = k:match('%.([%w_]+)$')
   local line = okj and en:match('\n%s*"' .. leaf .. '": "([^"\n]*)",\n')
   expect(line and line:find('[name(data.target)]', 1, true) and line:find('^stuck: '),
         'stuck: en.json has ' .. leaf .. ' ("' .. tostring(line) .. '")')
end
expect(okj and en:find('"status_text": {\n            "chase_entity"', 1, true) and en:find('"idle": "idle",\n            "stonehearth_expanded_stuck"', 1, true),
      'stuck: our keys sit in stock\'s ai.actions.status_text, next to "idle"')
-- the equip activity text (user 2026-12-14): stock's upgrade_equipment action had none, so the last text stayed
local oka, act = pcall(read, repo .. 'patches/smod/stonehearth/ai/actions/upgrade_equipment/upgrade_equipment_action.lua')
local akey = oka and act:match("\nUpgradeEquipmentPiece%.status_text_key = '([^']+)'")
local eline = okj and akey and en:match('\n%s*"' .. akey:match('%.([%w_]+)$') .. '": "([^"\n]*)",\n')
expect(akey == 'stonehearth:ai.actions.status_text.stonehearth_expanded_equip' and eline == 'grabbing equipment'
      and oka and act:find('status_text_key[^\n]*\n.*create_compound_action%(UpgradeEquipmentPiece%)'),
      'equip: stock\'s equip action has its own text, "grabbing equipment" in en.json (' .. tostring(akey) .. ', ' .. tostring(eline) .. ')')

print(string.format('%s: %d passed, %d failed', fails == 0 and 'PASS' or 'FAIL', passes, fails))
if fails > 0 then os.exit(1) end

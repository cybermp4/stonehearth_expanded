-- p6_client_bakes_test.lua - offline test of the client fixes baked into stock files (RC 3 round 3, package P6; written
-- from the stock files, ACE and our own code only). Each stock file runs twice, stock and patched, each in its own world
-- (strict globals, the game's debug / loadstring, chunks named like the game files, baked.lua as the helper):
--   widget_rpg_defer        services\client\widget\widget_renderer.lua: a cutaway switch outside build mode does not
--                           rebuild hidden wall widgets; build mode rebuilds the ones built for the other cutaway state
--   structure_shadow_keep   renderers\structure\structure_renderer.lua: a cutaway switch keeps the shadow node
--   active_building_same    components\building2\active_building.lua: set_active with the same value marks nothing
--   build_editor_input      services\client\build_editor\build_editor_service.lua: only a left press queries the scene
--   blocks_tool_nobrush     services\client\building\blocks_tool.lua: no brush: the plain cursor colour, no error
--   zone_node_reuse         renderers\zone_renderer.lua: same region / colours / view: the zone's nodes are kept
--   appeal_catalog_local    services\client\appeal_heatmap\appeal_heatmap_service.lua: the client catalog, no server call
--   thought_icon_missing    renderers\thought_bubble\thought_bubble_renderer.lua: an icon uri that does not load is dropped
--   path_renderer_lazy      renderers\pathfinder\pathfinder_renderer.lua: no node / grid trace while path display is off
--                           (with the REAL stonehearth_expanded_bugfix_client.lua path_redraw_skip loaded over it too)
--   presence_unknown_player services\client\presence_client\presence_client_service.lua: is_non_npc of an unknown player
--   windy_anchor_release    data\weather\windy\windy_renderer.lua: the gust anchor is released, no late clock trace
--  A. each file: stock's line count, only the listed lines differ, every top-level function head / end at stock's line,
--     it compiles;
--  B. stock vs patched on the same random scripts and by hand (per fix below), with the radiant class library and with
--     ACE's (destroy kept as __user_destroy);
--  C. switches off (0 / "0" / "off" / false / "false"): stock's behaviour; the helper missing (the game's require gives
--     nil, radiant/lib/env.lua:45-74; or a require that throws): every file loads, switch fixes run stock's code;
--  D. pins: the bugfix client's path_redraw_skip pins (_update_shape 96-118, on_config_changed 14-16) still match the
--     patched file and it applies over it; baked_lines_test checks the rest;
--  E. slot check at the first game loop: every own() says on / off; a function from a chunk named like a listed twin is
--     replaced by ours; a mixed file not listed is left; with ACE, is_non_npc (ACE replaces it) is left;
--  F. mutations (each must FAIL): noentry | tempdefer | shadow | inverted | nohud | nofallback | noprobe | nonotify |
--     nodestroyflag.
-- Usage: luarun.exe <lua dll> p6_client_bakes_test.lua <stock stonehearth dir> <stock radiant dir> <patched dir (patches\smod)>
--        <baked.lua> <ace dir> <stonehearth_expanded_bugfix_client.lua> [mutation]
local STOCK, RADIANT, PATCHED, BAKED_PATH, ACE, BUGFIX_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6], arg[7]
assert(STOCK and RADIANT and PATCHED and BAKED_PATH and ACE and BUGFIX_PATH,
       'usage: p6_client_bakes_test.lua <stock> <radiant> <patched> <baked.lua> <ace> <bugfix_client.lua> [mutation]')
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local REL = {
   widget = 'services/client/widget/widget_renderer.lua',
   structure = 'renderers/structure/structure_renderer.lua',
   active = 'components/building2/active_building.lua',
   editor = 'services/client/build_editor/build_editor_service.lua',
   blocks = 'services/client/building/blocks_tool.lua',
   zone = 'renderers/zone_renderer.lua',
   appeal = 'services/client/appeal_heatmap/appeal_heatmap_service.lua',
   thought = 'renderers/thought_bubble/thought_bubble_renderer.lua',
   path = 'renderers/pathfinder/pathfinder_renderer.lua',
   presence = 'services/client/presence_client/presence_client_service.lua',
   windy = 'data/weather/windy/windy_renderer.lua',
}
local WANT_CHANGED = {
   widget = '9,11,26,40,48,52,59,64', structure = '10,19,40,56', active = '10,19,21,24', editor = '38,121,128,213',
   blocks = '13,78,80,86', zone = '5,7,10,86,89,92,95,247,252,265,269', appeal = '8,10,34,39,40,43', thought = '2,44,53,73',
   path = '5,13,15,33,35,40,42,47,51,55', presence = '2,266,273,275', windy = '5,26,32,35,41,54',
}
local S, P = {}, {}
for k, rel in pairs(REL) do S[k] = read(STOCK .. '/' .. rel); P[k] = read(PATCHED .. '/stonehearth/' .. rel) end
local BAKED_SRC = read(BAKED_PATH)
local BUGFIX_SRC = read(BUGFIX_PATH)
local CLASSLIB_SRC = read(RADIANT .. '/lib/unclasslib.lua')
local ACE_CLASSLIB_SRC = read(ACE .. '/radiant/lib/unclasslib.lua')
local P_CLEAN = {}
for k, v in pairs(P) do P_CLEAN[k] = v end
local function mutate(k, from, to)
   local s, e = P[k]:find(from, 1, true)
   assert(s and not P[k]:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   P[k] = P[k]:sub(1, s - 1) .. to .. P[k]:sub(e + 1)
end
if MUTATION == 'noentry' then
   mutate('widget', 'radiant.xpcall(function() r:_update_shape() stonehearth_expanded_built(r) end)', 'local _ = r')
elseif MUTATION == 'tempdefer' then
   mutate('widget', ' or bid >= stonehearth.building.TEMP_BID_START then return false end', ' then return false end')
elseif MUTATION == 'shadow' then
   mutate('structure', 'self:_update_render_node() else self:on_changed() end', 'self:on_changed() else self:on_changed() end')
elseif MUTATION == 'inverted' then
   mutate('editor', 'if not e:down(1) then if', 'if e:down(1) then if')
elseif MUTATION == 'nohud' then
   mutate('zone', " .. ':' .. (self:_show_hud_view() and 1 or 0) end", ' end')
elseif MUTATION == 'nofallback' then
   mutate('appeal', "if type(c) == 'table' and next(c) ~= nil then return c end", "if type(c) == 'table' then return c end")
elseif MUTATION == 'noprobe' then
   mutate('thought', "if type(thought_copy.entity) == 'string' and not radiant.resources.load_json(thought_copy.entity, true, false) then", 'if false then')
elseif MUTATION == 'nonotify' then
   mutate('path', 'radiant.xpcall(r._stonehearth_expanded_follow)', 'local _ = r')
elseif MUTATION == 'nodestroyflag' then
   mutate('windy', 'if self._stonehearth_expanded_destroyed then return end local clock_object', 'local clock_object')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; if fails <= 40 then print('FAIL: ' .. m) end end end
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; if t[#t] == '' then t[#t] = nil end; return t end
local function lcg(seed)
   local s = seed
   return function(n) s = (s * 1103515245 + 12345) % 2147483648; return 1 + (math.floor(s / 65536) % n) end
end

-- A: the files -------------------------------------------------------------------------------------------------------------
for k in pairs(REL) do
   local sl, pl = lines_of(S[k]), lines_of(P_CLEAN[k])
   expect(#sl == #pl, 'A ' .. k .. ': same line count (' .. #sl .. ' / ' .. #pl .. ')')
   local differ = {}
   for i = 1, math.max(#sl, #pl) do if sl[i] ~= pl[i] then differ[#differ + 1] = i end end
   expect(table.concat(differ, ',') == WANT_CHANGED[k], 'A ' .. k .. ': only lines ' .. WANT_CHANGED[k] .. ' differ (' .. table.concat(differ, ',') .. ')')
   local moved = 0
   for i, l in ipairs(sl) do
      if (l:match('^function ') or l:match('^local function ') or l:match('^end')) and pl[i] ~= l then moved = moved + 1 end
   end
   expect(moved == 0, 'A ' .. k .. ': every function head and end at stock\'s line (' .. moved .. ' moved)')
   expect(loadstring(P_CLEAN[k], '@x') ~= nil, 'A ' .. k .. ': compiles')
   for _, l in ipairs(pl) do
      if l:find('V%-%d') or l:lower():find('aoc') and not l:find("'v%d+[%w_]*%.lua'") and not l:find("'thought_icon_guard%.lua'") then
         expect(false, 'A ' .. k .. ': no other mod name or fix number outside the own() twin files: ' .. l:sub(1, 120))
      end
   end
end

-- the fakes shared by every world --------------------------------------------------------------------------------------
local DECLARED = { 'string', 'table', 'math', 'coroutine', 'pairs', 'ipairs', 'next', 'type', 'tostring', 'tonumber', 'select',
                   'unpack', 'pcall', 'xpcall', 'error', 'assert', 'rawget', 'rawset', 'rawequal', 'setmetatable',
                   'getmetatable', 'print' }
local P3MT = {}
P3MT.__index = P3MT
local function P3(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, P3MT) end
P3MT.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3MT.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3MT.__unm = function(a) return P3(-a.x, -a.y, -a.z) end
function P3MT:set(x, y, z) self.x, self.y, self.z = x, y, z end
function P3MT:get_xyz() return self.x, self.y, self.z end
local function pstr(p) return string.format('%g,%g,%g', p.x, p.y, p.z) end
local RMT = {}
RMT.__index = RMT
local function R(d, area) return setmetatable({ d = d, area = area or 1 }, RMT) end
RMT.__sub = function(a, b) return R('(' .. a.d .. '-' .. b.d .. ')', a.area) end
function RMT:duplicate() return R(self.d, self.area) end
function RMT:set_tag(t) self.d = self.d .. '#' .. tostring(t) end
function RMT:translated(p) return R('t(' .. self.d .. ')', self.area) end
function RMT:get_bounds() return { is_bounds = true, d = 'b(' .. self.d .. ')', translated = function(b, p) return { is_bounds = true, d = b.d .. '+' .. p.y } end } end
function RMT:get_area() return self.area end
function RMT:empty() return self.area == 0 end
local function Color4(r, g, b, a)
   local u = newproxy(true)
   local v
   if type(r) == 'string' then v = 0; for i = 1, #r do v = (v * 31 + r:byte(i)) % 2147483647 end
   else v = ((r or 0) * 16777216 + (g or 0) * 65536 + (b or 0) * 256 + (a or 0)) end
   local fields = { r = r, g = g, b = b, a = a, to_integer = function() return v end }
   getmetatable(u).__index = fields
   return u
end
local CSG = {
   Point3 = setmetatable({ zero = P3(0, 0, 0) }, { __call = function(_, x, y, z) return P3(x, y, z) end }),
   Point2 = setmetatable({ zero = { x = 0, y = 0 } }, { __call = function(_, x, y) return { x = x or 0, y = y or 0 } end }),
   Rect2 = function(a, b) return { min = a, max = b } end,
   Region2 = function(rect) local x, y = rect and rect.max.x or 0, rect and rect.max.y or 0; return R('R2(' .. x .. ',' .. y .. ')', x * y) end,
   Region3 = function(x) if x == nil then return R('empty', 0) end; if type(x) == 'table' and x.is_bounds then return R('box(' .. x.d .. ')') end; return R('r3(' .. tostring(x) .. ')') end,
   Cube3 = function() return {} end, Ray3 = function() return {} end,
   Color4 = Color4,
   Color3 = { is_color = function(s) return type(s) == 'string' and (s:match('^#%x%x%x%x%x%x$') ~= nil or s == 'RED') end },
}
local function trace_fake(list)
   local tr = { live = true }
   function tr:on_changed(fn) self.fn = fn; return self end
   function tr:push_object_state() if self.fn then self.fn() end; return self end
   function tr:destroy() self.live = false end
   if list then list[#list + 1] = tr end
   return tr
end
local function fire(list, ...) for _, tr in ipairs(list) do if tr.live and tr.fn then tr.fn(...) end end end

local function class_library(src, name)
   local env = setmetatable({}, { __index = _G })
   local chunk = assert(loadstring(src, name))
   setfenv(chunk, env)
   chunk()
   return assert(env.class, name .. ' defines no class()')
end

local SETUP = {}       -- key -> function(W, env, modules, opts): the fakes a file needs

-- opts: patched, ace, config = { [setting] = value }, no_helper, before_loop(W)
local function new_world(key, opts)
   opts = opts or {}
   local W = { key = key, log = {}, async = {}, gl = {}, listeners = {}, errors = {}, timers = {}, calls = {} }
   local function listen(obj, ev, a, b)
      local fn = (b ~= nil) and function(...) return b(a, ...) end or a
      local L = { obj = obj, ev = ev, fn = fn, alive = true }
      W.listeners[#W.listeners + 1] = L
      return { destroy = function() L.alive = false end }
   end
   local function dispatch(obj, ev, ...)
      local snap = {}
      for _, L in ipairs(W.listeners) do if L.alive and L.obj == obj and L.ev == ev then snap[#snap + 1] = L end end
      for _, L in ipairs(snap) do
         if L.alive then
            local ok, err = pcall(L.fn, ...)
            if not ok then W.errors[#W.errors + 1] = tostring(err) end
         end
      end
   end
   W.dispatch = dispatch
   local LOGGER = {}
   for _, m in ipairs({ 'debug', 'detail', 'spam', 'info', 'warning', 'write' }) do LOGGER[m] = function() end end
   function LOGGER.error(_, fmt, ...) W.calls[#W.calls + 1] = 'log:error ' .. tostring(fmt) end
   function LOGGER.set_prefix(self) return self end
   function LOGGER.set_entity(self) return self end
   function LOGGER.is_enabled() return false end
   W.radiant = {
      log = { create_logger = function() return LOGGER end,
              write_ = function(_, _, fmt, ...) W.log[#W.log + 1] = string.format(fmt, ...) end },
      util = { get_global_config = function(k, d) local v = (opts.config or {})[k]; if v == nil then return d end return v end,
               get_config = function(k, d) local v = (opts.config or {})['mods.stonehearth.' .. k]; if v == nil then return d end return v end },
      events = { listen = listen,
                 trigger_async = function(obj, ev, ...) W.async[#W.async + 1] = { obj, ev, { ... }, select('#', ...) } end,
                 trigger = function(obj, ev, ...) dispatch(obj, ev, ...) end },
      on_game_loop_once = function(_, fn) local h = { fn = fn, alive = true }; W.gl[#W.gl + 1] = h; return { destroy = function() h.alive = false end } end,
      xpcall = function(fn) local ok, err = pcall(fn); if not ok then W.errors[#W.errors + 1] = tostring(err) end; return ok, err end,
      set_realtime_timer = function(reason, ms, fn) local t = { reason = reason, ms = ms, fn = fn }; W.timers[#W.timers + 1] = t; return t end,
      shallow_copy = function(t) local c = {}; for k, v in pairs(t) do c[k] = v end; return c end,
      fix = function(fn, self) return function(...) return fn(self, ...) end end,
      class = function() local c = {}; c.__index = c; c.__class = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end,
      math = { round = function(x) return math.floor(x + 0.5) end },
      entities = {}, resources = {}, terrain = {},
      mods = { require = function() return nil end },
   }
   W.stonehearth = { constants = { building = { block_kinds = { TERRAIN = -1, BLOCK = 0, ROOF = 1, WALL_N = 2, WALL_E = 3, WALL_S = 4, WALL_W = 5 },
                                                building_status = { NONE = 0 } } } }
   W._radiant = { csg = CSG, dm = { TraceCategories = { ASYNC_TRACE = 1, SYNC_TRACE = 0 } },
                  renderer = { QueryFlags = { UNSELECTABLE = 4 }, set_global_uniform = function() end, set_pipeline_stage_enabled = function() end },
                  physics = { Physics = { CLIP_SOLID = 1 } }, client = {}, math = { get_default_rng = function() return {} end } }
   W.class = opts.ace and class_library(ACE_CLASSLIB_SRC, '@stonehearth_ace/radiant/lib/unclasslib.lua')
         or class_library(CLASSLIB_SRC, '@radiant/lib/unclasslib.lua')
   local env = {}
   for _, k in ipairs(DECLARED) do env[k] = _G[k] end
   env.debug = { getinfo = debug.getinfo, traceback = debug.traceback, getlocal = debug.getlocal }   -- (check_sandbox.lua)
   env.loadstring = function(s) return loadstring(s) end                 -- the game's loadstring drops the chunk name
   env.radiant, env.stonehearth, env._radiant, env.class = W.radiant, W.stonehearth, W._radiant, W.class
   env.RenderRootNode = 'RenderRootNode'
   if opts.ace then env.stonehearth_ace = {} end
   env._G = env
   setmetatable(env, { __index = function(_, k) error("variable '" .. tostring(k) .. "' is not declared", 2) end,
                       __newindex = function(_, k) error("assign to undeclared variable '" .. tostring(k) .. "'", 2) end })
   W.env = env
   local modules = {}
   W.modules = modules
   local function load(src, name) return setfenv(assert(loadstring(src, '@' .. name)), env)() end
   W.load = load
   rawset(env, 'require', function(p)
      if p == 'stonehearth.stonehearth_expanded.baked' then
         local missing = opts.no_helper or (opts.config and opts.config.__no_helper)
         if missing == "nil" then return nil end   -- the game's require: nil for a module it cannot find (radiant/lib/env.lua:45-74)
         if missing then error("module 'stonehearth.stonehearth_expanded.baked' not found") end
         W.baked = W.baked or load(BAKED_SRC, 'stonehearth/stonehearth_expanded/baked.lua')
         return W.baked
      end
      local m = modules[p]
      if m == nil then error('require ' .. tostring(p)) end
      return m
   end)
   SETUP[key](W, env, modules, opts)
   W.cls = load(opts.patched and P[key] or S[key], 'stonehearth/' .. REL[key])
   function W.update()
      local q = W.async; W.async = {}
      for _, t in ipairs(q) do dispatch(t[1], t[2], unpack(t[3], 1, t[4])) end
      local g = W.gl; W.gl = {}
      for _, h in ipairs(g) do
         if h.alive then
            local ok, err = pcall(h.fn)
            if not ok then W.errors[#W.errors + 1] = tostring(err) end
         end
      end
   end
   function W.has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
   if opts.before_loop then opts.before_loop(W) end
   return W
end
local function call(fn, ...) local ok, err = pcall(fn, ...); if ok then return 'ok' end; return 'ERR ' .. tostring(err):gsub('^[^:]*:%d+: ', '') end

-- widget_rpg_defer ---------------------------------------------------------------------------------------------------------
SETUP.widget = function(W, env, modules)
   W.ui, W.vision, W.made, W.rc = 'normal', 'normal', 0, 0
   W.stonehearth.renderer = { get_ui_mode = function() return W.ui end, get_building_vision_mode = function() return W.vision end }
   W.stonehearth.building_vision = { renderer_changed = function() W.rc = W.rc + 1 end, renderer_destroyed = function() end }
   W.stonehearth.building = { TEMP_BID_START = 1000000000 }
   W._radiant.client.create_voxel_node = function(parent, region, material)
      W.made = W.made + 1
      local n = { d = region.d, material = material, visible = true }
      function n:set_can_query(v) self.q = v end
      function n:set_visible(v) self.visible = v end
      function n:destroy() self.dead = true end
      return n
   end
   rawset(env, '_physics', { clip_region = function(_, region) return R('clip(' .. region.d .. ')', region.area) end })
   W.radiant.entities.get_world_grid_location = function(e) return P3(e.id, 0, 0) end
   W.radiant.entities.get_entity_data = function(_, key) if key == 'stonehearth:build2:widget' then return { component = 'w' } end end
   modules['lib.building.roof_data'], modules['lib.building.room_data'] = {}, {}
end
local WIDGET_URIS = { 'stonehearth:build2:entities:wall_widget', 'stonehearth:build2:entities:perimeter_wall_widget',
                      'stonehearth:build2:entities:blocks_widget', 'stonehearth:build2:entities:road_widget' }
local function make_widget(W, spec)
   local e = { id = spec.id, uri = spec.uri, valid = true, ver = 0 }
   local w = { e = e, ds = {}, rg = {} }
   local data = { bid = spec.bid, wall_id = spec.wall_id }
   function data.get_bid(self) if self.wall_id then error("variable 'b' is not declared") end; return self.bid end   -- perimeter_wall_data.lua:303-311
   function data.get_wall_id(self) return self.wall_id end
   function data.get_collision_region() return R('cs' .. e.id .. 'v' .. e.ver) end
   w.sv_data = { data = data, kind = spec.kind, hidden = spec.hidden, working = spec.working, invalid = spec.invalid }
   local sv = { trace = function() return trace_fake(w.ds) end, get_data = function() return w.sv_data end }
   local dest = { trace_region = function() return trace_fake(w.rg) end,
                  get_region = function() return { get = function() return R('w' .. e.id .. 'v' .. e.ver, (e.ver % 5 == 4) and 0 or 1) end } end }
   local comp = { get_data = function() return data end }
   function e.get_uri(self) return self.uri end
   function e.get_id(self) return self.id end
   function e.is_valid(self) return self.valid end
   function e.get(self, n) if n == 'destination' then return dest elseif n == 'w' then return comp end; return nil end
   w.handle = { set_visible = function(self, v) self.visible = v end, destroy = function(self) self.dead = true end }
   local re = { get_entity = function() return e end, add_query_flag = function() end, get_node = function() return 'node' .. e.id end,
                get_visibility_override_handle = function() return w.handle end }
   w.r = W.cls()
   w.r:initialize(re, { __saved_variables = sv })
   return w
end
local function widget_desc(w)
   local r = w.r
   local function nd(n) if not n or n.dead then return '-' end; return n.d .. '|' .. tostring(n.material) end
   return nd(r._shape_node) .. ' ' .. nd(r._cast_node) .. ' ' .. nd(r._embedded_node) .. ' v=' .. tostring(w.handle.visible)
end
local function set_vision(W, mode) if W.vision ~= mode then W.vision = mode; W.radiant.events.trigger_async(W.radiant, 'stonehearth:building_vision_mode_changed', mode) end end
local function set_ui(W, mode) if W.ui ~= mode then W.ui = mode; W.radiant.events.trigger_async(W.radiant, 'stonehearth:ui_mode_changed') end end

local function widget_run(seed, ace, config, want_equal_made)
   local tag = 'B widget seed ' .. seed .. (ace and ' ace' or '') .. (config and (config.__no_helper and (" helper missing (require gives " .. config.__no_helper .. ")") or " switch off") or "")
   local SW, PW = new_world('widget', { ace = ace }), new_world('widget', { patched = true, ace = ace, config = config })
   local rnd = lcg(seed)
   local ws = { [SW] = {}, [PW] = {} }
   local next_id, diffs, compared = 0, 0, 0
   for step = 1, 900 do
      local op = rnd(100)
      local spec
      if op <= 10 then
         next_id = next_id + 1
         local uri = WIDGET_URIS[rnd(4)]
         local temp = rnd(10) == 1
         spec = { id = next_id, uri = uri, kind = rnd(7) - 2, hidden = rnd(5) == 1, working = rnd(2) == 1, invalid = rnd(7) == 1,
                  bid = (temp and 1000000000 or 0) + next_id, wall_id = (uri == WIDGET_URIS[2]) and ((temp and 1000000000 or 0) + next_id) or nil }
      end
      local pick = rnd(math.max(next_id, 1))
      local mode = ({ 'normal', 'rpg', 'xray' })[rnd(3)]
      local ui = ({ 'normal', 'build', 'build', 'hud' })[rnd(4)]
      local hid = rnd(6) == 1
      local do_update = op > 80 or rnd(3) == 1
      for _, W in ipairs({ SW, PW }) do
         local list = ws[W]
         if spec then list[spec.id] = make_widget(W, spec)
         elseif op <= 35 then set_vision(W, mode)
         elseif op <= 50 then set_ui(W, ui)
         elseif op <= 65 then
            local w = list[pick]
            if w and not w.gone then w.e.ver = w.e.ver + 1; w.sv_data.hidden = hid; fire(w.ds) end
         elseif op <= 75 then
            local w = list[pick]
            if w and not w.gone then w.e.ver = w.e.ver + 1; fire(w.rg) end
         elseif op <= 80 then
            local w = list[pick]
            if w and not w.gone then w.r:destroy(); w.gone = true; w.e.valid = false end
         end
         if do_update then W.update() end
      end
      if #SW.async == 0 and #PW.async == 0 and SW.ui == 'build' then
         for id, w in pairs(ws[SW]) do
            if not w.gone then
               compared = compared + 1
               local a, b = widget_desc(w), widget_desc(ws[PW][id])
               if a ~= b then diffs = diffs + 1; if diffs <= 3 then print('  ' .. tag .. ' step ' .. step .. ' widget ' .. id .. ':\n    S ' .. a .. '\n    P ' .. b) end end
            end
         end
      end
      for id, w in pairs(ws[SW]) do                                                   -- the visibility handle, in any mode
         if not w.gone and w.handle.visible ~= ws[PW][id].handle.visible then diffs = diffs + 1 end
      end
   end
   expect(diffs == 0, tag .. ': in build mode every widget\'s nodes equal stock\'s (' .. diffs .. ' differ)')
   expect(compared > 200, tag .. ': widgets compared in build mode (' .. compared .. ')')
   expect(#SW.errors == #PW.errors, tag .. ': the same errors (' .. #SW.errors .. ' / ' .. #PW.errors .. ')')
   if want_equal_made then
      expect(SW.made == PW.made, tag .. ': as many nodes made as stock (' .. SW.made .. ' / ' .. PW.made .. ')')
   else
      expect(PW.made < SW.made, tag .. ': fewer nodes made than stock (' .. SW.made .. ' / ' .. PW.made .. ')')
   end
end
for seed = 1, 6 do widget_run(seed, seed % 2 == 0, nil, false) end
for i, v in ipairs({ 0, '0', 'off', false, 'false' }) do widget_run(10 + i, i % 2 == 0, { ['mods.stonehearth.stonehearth_expanded_widget_rpg_defer'] = v }, true) end
for i, v in ipairs({ "nil", "error" }) do widget_run(16 + i, i % 2 == 0, { __no_helper = v }, true) end
do   -- by hand
   local function walls(W, n, base) local t = {}; for i = 1, n do t[i] = make_widget(W, { id = base + i, uri = WIDGET_URIS[1], kind = 0, bid = base + i, working = true }) end; return t end
   local PW = new_world('widget', { patched = true })
   local list = walls(PW, 3, 0)
   local made0 = PW.made
   for _, m in ipairs({ 'rpg', 'normal', 'rpg' }) do set_vision(PW, m); PW.update() end
   expect(PW.made == made0, 'B widget by hand: three switches outside build mode make no node (' .. (PW.made - made0) .. ')')
   set_ui(PW, 'build'); PW.update()
   expect(PW.made == made0 + 6, 'B widget by hand: build mode rebuilds the three widgets built for the other state (' .. (PW.made - made0) .. ' nodes)')
   local SW = new_world('widget', {})
   local slist = walls(SW, 3, 0)
   for _, m in ipairs({ 'rpg', 'normal', 'rpg' }) do set_vision(SW, m); SW.update() end
   set_ui(SW, 'build'); SW.update()
   local same = true
   for i = 1, 3 do if widget_desc(slist[i]) ~= widget_desc(list[i]) then same = false end end
   expect(same, 'B widget by hand: then equal to stock')
   expect(PW.has('baked: widget_rpg_defer: build mode opened') ~= nil, 'B widget by hand: the ran line')
   -- built in the cutaway inside build mode, then out, normal, rpg again: build mode rebuilds nothing
   set_ui(PW, 'normal'); PW.update()
   local made1 = PW.made
   set_vision(PW, 'normal'); PW.update(); set_vision(PW, 'rpg'); PW.update()
   set_ui(PW, 'build'); PW.update()
   expect(PW.made == made1, 'B widget by hand: rpg -> normal -> rpg outside build mode rebuilds nothing (' .. (PW.made - made1) .. ')')
   -- inside build mode: at once
   local made2 = PW.made
   set_vision(PW, 'normal'); PW.update()
   expect(PW.made == made2 + 6, 'B widget by hand: a switch in build mode rebuilds at once (' .. (PW.made - made2) .. ')')
   -- a preview widget (temporary bid): at once, also outside build mode
   set_ui(PW, 'normal'); PW.update()
   local tw = make_widget(PW, { id = 50, uri = WIDGET_URIS[3], kind = 3, bid = 1000000050, working = true })
   local made3 = PW.made
   set_vision(PW, 'rpg'); PW.update()
   expect(PW.made == made3 + 2, 'B widget by hand: a preview widget rebuilds at once outside build mode (' .. (PW.made - made3) .. ' nodes)')
   -- destroyed while waiting: no rebuild, no error
   list[1].r:destroy(); list[1].e.valid = false
   local made4 = PW.made
   set_ui(PW, 'build'); PW.update()
   expect(PW.made == made4 + 4 and #PW.errors == 0, 'B widget by hand: a widget destroyed while waiting is not rebuilt (' .. (PW.made - made4) .. ' nodes, ' .. #PW.errors .. ' errors)')
   local _ = tw
   -- the helper missing: stock
   local NW = new_world('widget', { patched = true, no_helper = true })
   local nl = walls(NW, 2, 0)
   local m0 = NW.made
   set_vision(NW, 'rpg'); NW.update()
   expect(NW.made == m0 + 4 and nl[1] ~= nil, 'B widget: helper missing: stock\'s rebuild at once')
end

-- structure_shadow_keep ------------------------------------------------------------------------------------------------
SETUP.structure = function(W, env, modules)
   W.vision, W.made, W.shadows = 'normal', 0, 0
   W.stonehearth.renderer = { get_building_vision_mode = function() return W.vision end }
   W.stonehearth.building_vision = { renderer_changed = function() end, renderer_destroyed = function() end }
   W._radiant.client.create_voxel_node = function(parent, shape, material)
      W.made = W.made + 1
      if material == 'materials/shadow.material.json' then W.shadows = W.shadows + 1 end
      local n = { d = shape.d, material = material }
      function n:set_transform(x, y, z) self.at = x .. ',' .. y .. ',' .. z end
      function n:set_can_query() end
      function n:destroy() self.dead = true end
      return n
   end
   W.radiant.entities.get_world_grid_location = function(e) return e.loc end
   modules['constants'], modules['lib.build_util'], modules['services.server.build.voxel_brush_util'] = {}, {}, {}
end
local function make_structure(W, spec)
   local e = { id = spec.id, ver = 0, loc = P3(spec.id, 1, 2) }
   local s = { e = e, rcs = {} }
   local rcs = { trace_region = function() return trace_fake(s.rcs) end,
                 get_region = function() return { get = function() return R('rcs' .. e.id .. 'v' .. e.ver) end } end }
   local dest = { get_region = function() return { get = function() return R('d' .. e.id .. 'v' .. e.ver) end } end }
   function e.get(self, n)
      if n == 'stonehearth:build2:scaffolding' then return spec.scaffold and {} or nil end
      if n == 'region_collision_shape' then return rcs elseif n == 'destination' then return dest elseif n == 'render_info' then return {} end
   end
   function e.get_id(self) return self.id end
   local re = { get_entity = function() return e end, add_query_flag = function() end, get_node = function() return 'node' end }
   s.r = W.cls()
   s.r:initialize(re, { __saved_variables = { get_data = function() return { vis_options = spec.vis } end } })
   return s
end
local function structure_desc(s)
   local r = s.r
   local function nd(n) if not n or n.dead then return '-' end; return n.d .. '@' .. tostring(n.at) end
   return nd(r._render_node) .. ' ' .. nd(r._shadow_node)
end
for seed = 1, 6 do   -- 5, 6: the helper missing (the game's require gives nil; a require that throws): stock's nodes
   local ace = seed % 2 == 0
   local missing = ({ [5] = "nil", [6] = "error" })[seed]
   local SW, PW = new_world('structure', { ace = ace }), new_world('structure', { patched = true, ace = ace, no_helper = missing })
   local rnd = lcg(100 + seed)
   local ls = { [SW] = {}, [PW] = {} }
   local n, diffs = 0, 0
   for step = 1, 600 do
      local op = rnd(100)
      local vis = ({ { normal = true }, { normal = true, hide_in_rpg = true }, nil, { vanish_on_level = true } })[rnd(4)]
      local scaffold = rnd(8) == 1
      local mode = ({ 'normal', 'rpg', 'xray' })[rnd(3)]
      local pick = rnd(math.max(n, 1))
      if op <= 12 then n = n + 1 end
      for _, W in ipairs({ SW, PW }) do
         if op <= 12 then ls[W][n] = make_structure(W, { id = n, vis = vis, scaffold = scaffold })
         elseif op <= 55 then set_vision(W, mode)
         elseif op <= 80 then local s = ls[W][pick]; if s and not s.gone then s.e.ver = s.e.ver + 1; fire(s.rcs) end
         elseif op <= 84 then local s = ls[W][pick]; if s and not s.gone then s.r:destroy(); s.gone = true end
         end
         W.update()
      end
      for id, s in pairs(ls[SW]) do
         if not s.gone and structure_desc(s) ~= structure_desc(ls[PW][id]) then
            diffs = diffs + 1
            if diffs <= 3 then print('  structure seed ' .. seed .. ' step ' .. step .. ': S ' .. structure_desc(s) .. ' / P ' .. structure_desc(ls[PW][id])) end
         end
      end
   end
   expect(diffs == 0, 'B structure seed ' .. seed .. ': render and shadow nodes equal stock\'s after every step (' .. diffs .. ' differ)')
   if missing then expect(PW.shadows == SW.shadows, 'C structure seed ' .. seed .. ': helper missing: as many shadow nodes as stock (' .. SW.shadows .. ' / ' .. PW.shadows .. ')')
   else expect(PW.shadows < SW.shadows, 'B structure seed ' .. seed .. ': fewer shadow nodes made (' .. SW.shadows .. ' / ' .. PW.shadows .. ')') end
   expect(#SW.errors == #PW.errors, 'B structure seed ' .. seed .. ': the same errors')
end
do   -- by hand: a cutaway switch makes no shadow node; switch off: stock's
   local PW = new_world('structure', { patched = true })
   local s = make_structure(PW, { id = 1, vis = { normal = true } })
   local sh, made = PW.shadows, PW.made
   set_vision(PW, 'rpg'); PW.update(); set_vision(PW, 'normal'); PW.update()
   expect(PW.shadows == sh and PW.made == made + 2, 'B structure by hand: two cutaway switches: 2 render nodes, no shadow node (' .. (PW.made - made) .. ', ' .. (PW.shadows - sh) .. ')')
   expect(PW.has('baked: structure_shadow_keep: a vision switch') ~= nil and s ~= nil, 'B structure by hand: the ran line')
   local OW = new_world('structure', { patched = true, config = { ['mods.stonehearth.stonehearth_expanded_structure_shadow_keep'] = 'off' } })
   make_structure(OW, { id = 1, vis = { normal = true } })
   local osh = OW.shadows
   set_vision(OW, 'rpg'); OW.update()
   expect(OW.shadows == osh + 1, 'C structure: switch off: the shadow is rebuilt as in stock')
end

-- active_building_same --------------------------------------------------------------------------------------------------
SETUP.active = function(W, env, modules) modules['lib.building.fixture_data'] = {} end
for _, ace in ipairs({ false, true }) do
   local SW, PW = new_world('active', { ace = ace }), new_world('active', { patched = true, ace = ace })
   local function mk(W) local a = W.cls(); a._sv = {}; a.__saved_variables = { mark_changed = function() W.marks = (W.marks or 0) + 1 end }; a:initialize(); return a end
   local sa, pa = mk(SW), mk(PW)
   local rnd = lcg(7)
   local diffs, changes = 0, 0
   for _ = 1, 400 do
      local v = ({ true, false, nil, true })[rnd(4)]
      if pa._sv.is_active ~= v then changes = changes + 1 end
      sa:set_active(v); pa:set_active(v)
      if sa._sv.is_active ~= pa._sv.is_active then diffs = diffs + 1 end
   end
   expect(diffs == 0, 'B active_building: the same is_active after every call')
   expect(SW.marks == 400 and PW.marks == changes, 'B active_building: a datastore mark only when the value changes (' .. tostring(SW.marks) .. ' / ' .. tostring(PW.marks) .. ', ' .. changes .. ' changes)')
end

-- build_editor_input ----------------------------------------------------------------------------------------------------
SETUP.editor = function(W, env, modules)
   for _, m in ipairs({ 'lib.build_util', 'services.client.build_editor.structure_editor', 'services.client.build_editor.floor_editor',
                        'services.client.build_editor.grow_walls_editor', 'services.client.build_editor.grow_roof_editor',
                        'services.client.build_editor.add_stairs_editor', 'services.client.build_editor.road_editor',
                        'services.client.build_editor.structure_eraser', 'services.client.build_editor.wall_loop_editor',
                        'services.client.build_editor.ladder_editor', 'services.client.build_editor.template_editor',
                        'services.client.build_editor.delete_structure_editor' }) do modules[m] = {} end
   modules['services.client.build_editor.doodad_placer'] = setmetatable({}, { __call = function(_, bs)
      return { go = function(_, _, _, uri, quality) W.calls[#W.calls + 1] = 'doodad ' .. tostring(uri) .. ' ' .. tostring(quality) end } end })
   local bu = modules['lib.build_util']
   bu.get_blueprint_for = function(e) return e.bp end
   bu.get_building_for = function(bp) return bp.building end
   W.queries = 0
   W.stonehearth.selection = { is_tool_active = function() return W.tool end }
   W._radiant.client.query_scene = function()
      W.queries = W.queries + 1
      local hits = W.hits
      return { each_result = function() local i = 0; return function() i = i + 1; return hits[i] end end }
   end
   W._radiant.client.get_render_entity = function(e) return e.re end
   W._radiant.call_obj = function(_, cmd, e) W.calls[#W.calls + 1] = 'call ' .. cmd .. ' ' .. tostring(e.name)
      return { always = function(self, fn) fn(); return self end } end
end
do
   local SW, PW = new_world('editor', {}), new_world('editor', { patched = true })
   local function svc(W) return setmetatable({ _build_service = 'bs' }, { __index = W.cls }) end
   local ss, ps = svc(SW), svc(PW)
   local rnd = lcg(31)
   local diffs, lefts, presses = 0, 0, 0
   for _ = 1, 3000 do
      local tool, down1 = rnd(4) == 1, rnd(3) == 1
      local hits = {}
      for h = 1, rnd(4) - 1 do
         local fab = rnd(3) == 1 and { get_data = function() return { fixture_uri = (rnd(4) > 1) and ('fixture' .. h) or nil, quality = h } end } or nil
         local building = rnd(4) > 1 and { get_component = function() return { is_started = function() return rnd(3) == 1 end } end } or nil
         local bp = rnd(4) > 1 and { building = building, get_component = function(_, n) if n == 'stonehearth:fixture_fabricator' then return fab end end } or nil
         hits[h] = { entity = { name = 'e' .. h, bp = bp, re = rnd(5) > 1 and { has_query_flag = function() return rnd(4) == 1 end } or nil }, intersection = P3(h, 0, 0) }
      end
      local e = { x = 1, y = 2, down = function(_, b) return b == 1 and down1 end }
      -- the same random answers for both (the fakes above draw from rnd while the stock function runs): record and replay
      local draws = {}
      local real = rnd
      rnd = function(n) local v = real(n); draws[#draws + 1] = v; return v end
      SW.tool, SW.hits, SW.calls = tool, hits, {}
      local r1 = call(ss._on_mouse_event, ss, e)
      local k = 0
      rnd = function() k = k + 1; return draws[k] or 1 end
      PW.tool, PW.hits, PW.calls = tool, hits, {}
      local r2
      if down1 then r2 = call(ps._on_mouse_event, ps, e) else r2 = call(ps._on_mouse_event, ps, e) end
      rnd = real
      if not tool then presses = presses + 1; if down1 then lefts = lefts + 1 end end
      if r1 ~= r2 or table.concat(SW.calls, ';') ~= table.concat(PW.calls, ';') then diffs = diffs + 1 end
   end
   expect(diffs == 0, 'B build_editor: the same result and calls for every mouse event (' .. diffs .. ' differ)')
   expect(SW.queries == presses and PW.queries == lefts, 'B build_editor: scene queries: stock ' .. SW.queries .. ' (' .. presses .. ' without a tool), patched ' .. PW.queries .. ' (' .. lefts .. ' left presses)')
end

-- blocks_tool_nobrush ---------------------------------------------------------------------------------------------------
SETUP.blocks = function(W, env, modules)
   modules['services.client.building.structure_tool'] = setmetatable({}, { __call = function()
      local t = setmetatable({}, { __index = function(self, k) return function(s) return s end end })
      rawset(t, 'set_cursor_color', function(_, c) W.calls[#W.calls + 1] = 'cursor ' .. c.to_integer() end)
      rawset(t, 'destroy', function() end)
      return t end })
   modules['lib.building.blocks_data'] = {}
end
for _, ace in ipairs({ false, true }) do
   local SW, PW = new_world('blocks', { ace = ace }), new_world('blocks', { patched = true, ace = ace })
   local green = Color4(0, 255, 0, 255).to_integer()
   for _, brush in ipairs({ 'RED', '#00ff00', '#00FF00', 'stonehearth:build2:brushes:wall:stone', '' }) do
      SW.calls, PW.calls = {}, {}
      local r1, r2 = call(SW.cls, 'resp', brush, 0), call(PW.cls, 'resp', brush, 0)
      expect(r1 == r2 and table.concat(SW.calls, ';') == table.concat(PW.calls, ';'), 'B blocks_tool: brush ' .. brush .. ' as stock (' .. r1 .. ' / ' .. r2 .. ')')
   end
   SW.calls, PW.calls = {}, {}
   local r1, r2 = call(SW.cls, 'resp', nil, 0), call(PW.cls, 'resp', nil, 0)
   expect(r1:find('^ERR') ~= nil and r2 == 'ok' and PW.calls[1] == 'cursor ' .. green, 'B blocks_tool: no brush: stock throws (' .. r1 .. '), patched the green cursor (' .. tostring(PW.calls[1]) .. ')')
   local tool = PW.cls('resp', '#00ff00', 0)
   PW.calls = {}
   expect(call(tool.maybe_set_brush, tool, 'voxel', nil) == 'ok' and PW.calls[1] == 'cursor ' .. green, 'B blocks_tool: maybe_set_brush to no brush: the green cursor')
   expect(PW.has('baked: blocks_tool_nobrush: blocks tool without a brush') ~= nil, 'B blocks_tool: the ran line')
end

-- zone_node_reuse -------------------------------------------------------------------------------------------------------
SETUP.zone = function(W, env, modules)
   W.ui, W.pid, W.mp, W.nonnpc, W.colors, W.made = 'normal', 'p1', false, { p1 = true, p2 = false }, {}, 0
   W.stonehearth.renderer = { get_ui_mode = function() return W.ui end }
   W.stonehearth.presence_client = { is_multiplayer = function() return W.mp end, get_player_color = function(_, pid) return W.colors[pid] end,
                                     is_non_npc = function(_, pid) return W.nonnpc[pid] end }
   W.stonehearth.selection = { set_selectable = function(_, e, v) W.selectable = v end }
   W.radiant.util.to_color4 = function(c, a) return c and Color4(c.x, c.y, c.z, a) or nil end   -- radiant/lib/util.lua:799-801
   W.radiant.entities.get_player_id = function() return W.pid end
   W.radiant.entities.is_owned_by_player = function(_, pid) return W.pid == pid end
   W._radiant.client.get_player_id = function() return 'p1' end
   W._radiant.client.get_render_entity = function() return nil end
   local function node(kind, region, a, b, c)
      W.made = W.made + 1
      local n = { kind = kind, d = region.d, a = (type(a) == "userdata") and a.to_integer() or tostring(a), b = (type(b) == "userdata") and b.to_integer() or tostring(b), c = c }
      function n:destroy() self.dead = true end
      return n
   end
   W._radiant.client.create_designation_node = function(_, region, border, interior, coarse) return node('d', region, border, interior, coarse) end
   W._radiant.client.create_stockpile_node = function(_, region, interior, border) return node('g', region, interior, border) end
end
local PALETTE = { { 0, 153, 255, 76 }, { 55, 49, 26, 48 }, { 55, 49, 26, 64 }, { 10, 20, 30, 40 } }
local function zone_world(patched, ace, config)
   local W = new_world('zone', { patched = patched, ace = ace, config = config })
   W.ent = { trace_player_id = function() local tr = trace_fake(); W.pid_trace = tr; return tr end }
   W.zr = W.cls({ get_entity = function() return W.ent end, get_node = function() return 'parent' end })
   return W
end
local function zone_desc(W)
   local function nd(n) if not n or n.dead then return '-' end; return n.kind .. ':' .. n.d .. ':' .. tostring(n.a) .. ':' .. tostring(n.b) .. ':' .. tostring(n.c) end
   return nd(W.zr._designation_node) .. ' ' .. nd(W.zr._ground_node)
end
local function zone_run(seed, ace, config, want_equal_made)
   local tag = 'B zone seed ' .. seed .. (ace and ' ace' or '') .. (config and (config.__no_helper and (" helper missing (require gives " .. config.__no_helper .. ")") or " switch off") or "")
   local SW, PW = zone_world(false, ace), zone_world(true, ace, config)
   local rnd = lcg(200 + seed)
   local diffs = 0
   for step = 1, 1500 do
      local op = rnd(100)
      local x, y = rnd(3) - 1, rnd(3) - 1
      local c1, c2 = PALETTE[rnd(4)], PALETTE[rnd(4)]
      local ui = ({ 'normal', 'hud', 'build', 'hud' })[rnd(4)]
      local flag = rnd(2) == 1
      local pid = rnd(2) == 1 and 'p1' or 'p2'
      local col = { x = rnd(3), y = 2, z = 3 }
      for _, W in ipairs({ SW, PW }) do
         local zr = W.zr
         if op <= 40 then zr:set_size({ x = x, y = y })
         elseif op <= 44 then zr:set_region(CSG.Region2(CSG.Rect2(CSG.Point2.zero, { x = x, y = y })))
         elseif op <= 52 then zr:set_designation_colors(Color4(unpack(c1)), Color4(unpack(c2)))
         elseif op <= 58 then zr:set_ground_colors(Color4(unpack(c1)), Color4(unpack(c2)))
         elseif op <= 68 then if W.ui ~= ui then W.ui = ui; W.radiant.events.trigger_async(W.radiant, 'stonehearth:ui_mode_changed') end
         elseif op <= 72 then zr:set_force_hud_view(flag)
         elseif op <= 78 then W.mp = flag
         elseif op <= 84 then W.colors[pid] = col; W.radiant.events.trigger_async(W.stonehearth.presence_client, 'stonehearth:presence_datastore_changed:player_color', { player_id = pid })
         elseif op <= 90 then W.pid = pid; if W.pid_trace and W.pid_trace.fn then W.pid_trace.fn(pid) end
         elseif op <= 95 then W.nonnpc.p1 = flag
         end
         W.update()
      end
      local a, b = zone_desc(SW), zone_desc(PW)
      if a ~= b then diffs = diffs + 1; if diffs <= 3 then print('  ' .. tag .. ' step ' .. step .. ' op ' .. op .. ':\n    S ' .. a .. '\n    P ' .. b) end end
   end
   expect(diffs == 0, tag .. ': the zone\'s nodes equal stock\'s after every step (' .. diffs .. ' differ)')
   expect(#SW.errors == #PW.errors, tag .. ': the same errors (' .. #SW.errors .. ' / ' .. #PW.errors .. ')')
   if want_equal_made then expect(SW.made == PW.made, tag .. ': as many nodes made as stock (' .. SW.made .. ' / ' .. PW.made .. ')')
   else expect(PW.made < SW.made, tag .. ': fewer nodes made than stock (' .. SW.made .. ' / ' .. PW.made .. ')') end
end
for seed = 1, 6 do zone_run(seed, seed % 2 == 0, nil, false) end
for i, v in ipairs({ 0, '0', 'off', false, 'false' }) do zone_run(20 + i, i % 2 == 0, { ['mods.stonehearth.stonehearth_expanded_zone_node_reuse'] = v }, true) end
for i, v in ipairs({ "nil", "error" }) do zone_run(26 + i, i % 2 == 0, { __no_helper = v }, true) end
do   -- by hand: a stockpile update with the same size keeps both nodes; a non-colour value is never reused
   local PW = zone_world(true)
   PW.zr:set_designation_colors(Color4(0, 153, 255, 76), Color4(0, 153, 255, 76)):set_ground_colors(Color4(55, 49, 26, 48), Color4(55, 49, 26, 64))
   PW.ui = 'hud'; PW.radiant.events.trigger_async(PW.radiant, 'stonehearth:ui_mode_changed'); PW.update()
   PW.zr:set_size({ x = 4, y = 3 })
   local m = PW.made
   for _ = 1, 5 do PW.zr:set_size({ x = 4, y = 3 }) end
   expect(PW.made == m and PW.has('baked: zone_node_reuse: a zone update') ~= nil, 'B zone by hand: five same-size updates make no node (' .. (PW.made - m) .. ')')
   PW.zr:set_size({ x = 4, y = 4 })
   expect(PW.made == m + 2, 'B zone by hand: a new size makes both nodes again')
   PW.zr._designation_color_border = 'not a colour'
   local m2 = PW.made
   PW.zr:_regenerate_designation_node()
   expect(PW.made == m2 + 1, 'B zone by hand: a non-colour value: the node is made again (stock)')
end

-- appeal_catalog_local --------------------------------------------------------------------------------------------------
SETUP.appeal = function(W, env, modules, opts)
   modules['ai.lib.raycast_lib'] = {}
   W.stonehearth.constants.appeal = { APPEAL_SAMPLE_RADIUS = 4, APPEAL_SAMPLE_DENOMINATOR = 1 }
   W.stonehearth.constants.town_progression = { bonuses = { VITALITY_PLANT_APPEAL_MULTIPLIER = 1.5 } }
   W.server_calls = 0
   W._radiant.call = function(name)
      assert(name == 'stonehearth:get_all_catalog_data')
      W.server_calls = W.server_calls + 1
      return { done = function(self, fn) W.catalog_answer = fn; return self end }
   end
   W._radiant.call_obj = function() return { done = function(self, fn) fn({ town = { get_data = function() return { town_bonuses = { ['stonehearth:town_bonus:vitality'] = true } } end } }); return self end } end
   W._radiant.client.get_player_id = function() return 'p1' end
   W._radiant.client.unhilight_entity = function() end
   W.radiant.entities.get_entity_data = function(uri, key) if key == 'stonehearth:appeal' then return { appeal = 10 } end end
   W.radiant.entities.get_item_quality = function() return 1 end
   W.radiant.entities.apply_item_quality_bonus = function(_, a) return a end
   if opts.client_catalog ~= false then W.stonehearth.catalog_client = { _sv = { catalog = opts.client_catalog } } end
end
local CATALOG = { ['a:plant'] = { category = 'plants' }, ['a:chair'] = { category = 'furniture' }, ['a:bush'] = { category = 'plants' } }
local function appeal_world(patched, client_catalog, config)
   local W = new_world('appeal', { patched = patched, client_catalog = client_catalog, config = config })
   W.svc = setmetatable({ _sv = {} }, { __index = W.cls })
   W.svc:initialize()
   W.dispatch(W.radiant, 'radiant:client:server_ready')
   if W.catalog_answer then W.catalog_answer(CATALOG) end
   return W
end
do
   local SW = appeal_world(false, CATALOG)
   local PW = appeal_world(true, CATALOG)
   local same = true
   for _, uri in ipairs({ 'a:plant', 'a:chair', 'a:bush', 'a:unknown' }) do if SW.svc:_get_appeal(uri) ~= PW.svc:_get_appeal(uri) then same = false end end
   expect(same and PW.svc:_get_appeal('a:plant') == 15, 'B appeal: the same appeal for plants and others as stock (vitality bonus)')
   expect(SW.server_calls == 1 and PW.server_calls == 0, 'B appeal: no whole-catalog call to the server (' .. SW.server_calls .. ' / ' .. PW.server_calls .. ')')
   expect(PW.has('baked: appeal_catalog_local: the appeal heatmap reads the client catalog') ~= nil, 'B appeal: the ran line')
   for _, cc in ipairs({ false, {} }) do
      local FW = appeal_world(true, cc)
      expect(FW.server_calls == 1 and FW.svc:_get_appeal('a:plant') == 15, 'B appeal: the client catalog ' .. (cc and 'empty' or 'missing') .. ': the server call as stock')
   end
   for _, v in ipairs({ 0, 'off', false }) do
      local OW = appeal_world(true, CATALOG, { ['mods.stonehearth.stonehearth_expanded_appeal_catalog_local'] = v })
      expect(OW.server_calls == 1, 'C appeal: switch ' .. tostring(v) .. ': the server call as stock')
   end
   for _, v in ipairs({ "nil", "error" }) do
      local OW = appeal_world(true, CATALOG, { __no_helper = v })
      expect(OW.server_calls == 1 and OW.svc:_get_appeal("a:plant") == 15, "C appeal: helper missing (require gives " .. v .. "): the server call as stock")
   end
end

-- thought_icon_missing --------------------------------------------------------------------------------------------------
SETUP.thought = function(W, env, modules)
   local KNOWN = { ['a:item'] = { entity_data = { ['stonehearth:thought_bubble_icon'] = nil } }, ['a:iconic'] = { entity_data = { ['stonehearth:thought_bubble_icon'] = { image = 'img.png' } } } }
   W.loads = 0
   W.radiant.resources.load_json = function(uri, cache, report)
      W.loads = W.loads + 1
      local j = KNOWN[uri]
      if not j and report ~= false then error('json file not found: ' .. tostring(uri)) end
      return j
   end
   W.radiant.entities.get_entity_data = function(uri, key) local j = W.radiant.resources.load_json(uri, true); return j and j.entity_data and j.entity_data[key] end
   W._radiant.client.generate_icon = function(uri, cb) W.calls[#W.calls + 1] = 'icon ' .. uri; W.icon_cb = cb end
   W._radiant.client.trace_render_frame = function() return { on_frame_finished = function(self) W.calls[#W.calls + 1] = 'shading trace'; return self end, destroy = function() end } end
end
for _, ace in ipairs({ false, true }) do
   local function bubble(W, entity)
      local r = W.cls()
      r._next_node_number, r._render_entity = 1, { start_client_only_effect = function() return 'fx' end }
      W.calls = {}
      local res = call(r._show_new_bubble, r, { effect = 'e', entity = entity, id = 1 })
      return res, r
   end
   local SW, PW = new_world('thought', { ace = ace }), new_world('thought', { patched = true, ace = ace })
   for _, ent in ipairs({ 'a:item', 'a:iconic', 7 }) do
      local r1, s = bubble(SW, ent)
      local r2, p = bubble(PW, ent)
      expect(r1 == r2 and table.concat(SW.calls, ';') == table.concat(PW.calls, ';') and tostring(s._current_thought.entity) == tostring(p._current_thought.entity)
             and tostring(s._current_thought.image) == tostring(p._current_thought.image), 'B thought: entity ' .. tostring(ent) .. ' as stock (' .. r1 .. ' / ' .. r2 .. ')')
   end
   local r1 = bubble(SW, 'gone:item')
   local r2, p = bubble(PW, 'gone:item')
   expect(r1:find('not found') ~= nil and r2 == 'ok' and p._current_thought.entity == nil and PW.calls[1] == 'shading trace',
          'B thought: a uri that does not load: stock throws (' .. r1 .. '), patched shows the bubble without the icon')
   expect(PW.has('baked: thought_icon_missing: a thought icon uri that does not load') ~= nil, 'B thought: the ran line')
   for _, v in ipairs({ "nil", "error" }) do   -- no switch: the guard runs without the helper too, only its log line needs it
      local NW = new_world("thought", { patched = true, ace = ace, no_helper = v })
      local r3, q = bubble(NW, "gone:item")
      expect(r3 == "ok" and q._current_thought.entity == nil and NW.has("baked: ") == nil, "C thought: helper missing (require gives " .. v .. "): the guard runs, no log line")
   end
end

-- presence_unknown_player -----------------------------------------------------------------------------------------------
SETUP.presence = function() end
for _, ace in ipairs({ false, true }) do
   local SW, PW = new_world('presence', { ace = ace }), new_world('presence', { patched = true, ace = ace })
   local players = { p1 = { is_non_npc = true }, p2 = { is_non_npc = false }, p3 = {} }
   local function svc(W, ds) return setmetatable({ _presence_datastore = ds }, { __index = W.cls }) end
   local ds = { get_data = function() return { players = players } end }
   for _, pid in ipairs({ 'p1', 'p2', 'p3' }) do
      expect(svc(SW, ds):is_non_npc(pid) == svc(PW, ds):is_non_npc(pid), 'B presence: known player ' .. pid .. ' as stock')
   end
   expect(svc(SW, nil):is_non_npc('p1') == false and svc(PW, nil):is_non_npc('p1') == false, 'B presence: no datastore: false as stock')
   local r1, r2 = call(svc(SW, ds).is_non_npc, svc(SW, ds), 'p9'), call(svc(PW, ds).is_non_npc, svc(PW, ds), 'p9')
   expect(r1:find('^ERR') ~= nil and r2 == 'ok' and svc(PW, ds):is_non_npc('p9') == false, 'B presence: unknown player: stock throws (' .. r1 .. '), patched false')
   expect(PW.has('baked: presence_unknown_player: is_non_npc for a player') ~= nil, 'B presence: the ran line')
end

-- windy_anchor_release --------------------------------------------------------------------------------------------------
SETUP.windy = function(W, env, modules)
   modules['services.client.selection.selector_util'] = {}
   W.anchors = {}
   W.radiant.resources.load_json = function() return { seconds_per_minute = 60, minutes_per_hour = 60 } end
   W.radiant.entities.create_entity = function() local a = { valid = true }; W.anchors[#W.anchors + 1] = a; return a end
   W.radiant.entities.destroy_entity = function(e) if e.valid then e.valid = false; W.destroyed = (W.destroyed or 0) + 1 end end
   W.radiant.terrain.place_entity_at_exact_location = function() end
   W.clock_traces = {}
   W._radiant.call = function(name)
      assert(name == 'stonehearth:get_clock_object')
      return { done = function(self, fn) W.clock_answer = fn; return self end }
   end
   W.clock = { trace_data = function() return trace_fake(W.clock_traces) end, get_data = function() return nil end }
end
local function live_traces(list) local n = 0; for _, t in ipairs(list) do if t.live then n = n + 1 end end; return n end
for _, ace in ipairs({ false, true }) do
   local tag = 'B windy' .. (ace and ' ace' or '')
   for _, late in ipairs({ false, true }) do
      local SW, PW = new_world('windy', { ace = ace }), new_world('windy', { patched = true, ace = ace })
      for _, W in ipairs({ SW, PW }) do
         W.rr = W.cls(); W.rr:initialize(); W.rr:activate()
         if not late then W.clock_answer({ clock_object = W.clock }) end
         W.rr:destroy()
         if late then W.clock_answer({ clock_object = W.clock }) end
      end
      expect(live_traces(SW.clock_traces) == (late and 1 or 0), tag .. (late and ' late' or '') .. ': stock leaves a clock trace only when the answer comes after destroy')
      expect(live_traces(PW.clock_traces) == 0, tag .. (late and ' late' or '') .. ': patched leaves no clock trace')
      expect(SW.anchors[1].valid and #SW.timers == 0, tag .. ': stock never destroys the gust anchor')
      expect(PW.anchors[1].valid and #PW.timers == 1 and PW.timers[1].ms == 10000, tag .. ': patched: the anchor lives on for the last gust, a 10 s release timer')
      if PW.timers[1] then PW.timers[1].fn() end
      expect(not PW.anchors[1].valid and PW.destroyed == 1, tag .. ': patched: the anchor is destroyed when the timer fires')
      expect(PW.rr._gust_anchor == nil and PW.rr:_spawn_gust_at({}, 'fx') == false, tag .. ': patched: no gust after destroy')
      local d = PW.destroyed
      PW.rr:destroy()
      expect(#PW.timers == 1 and PW.destroyed == d, tag .. ': patched: a second destroy does nothing more')
      expect(PW.has('baked: windy_anchor_release: the gust anchor') ~= nil, tag .. ': the ran line')
   end
end

-- path_renderer_lazy (with and without the REAL bugfix client's path_redraw_skip) --------------------------------------------
SETUP.path = function(W, env, modules, opts)
   W.nodes, W.visible, W.colors, W.grid_traces, W.cfg = {}, {}, {}, 0, opts.cfg or {}
   modules['lib.build_util'] = {}
   rawset(env, 'RenderRootNode', { add_debug_shapes_node = function(_, name)
      local node = { lines = {}, uploaded = nil, name = name }
      function node:clear() self.lines = {} end
      function node:add_line(a, b, color) self.lines[#self.lines + 1] = pstr(a) .. '>' .. pstr(b) .. ' ' .. tostring(color.to_integer()) end
      function node:create_buffers() self.uploaded = table.concat(self.lines, ';') end
      function node:destroy() self.destroyed = true end
      W.nodes[#W.nodes + 1] = node
      return node
   end })
   W.radiant.util.get_config = function(k, d) local v = W.cfg['mods.stonehearth.' .. k]; if v == nil then return d end; return v end
   W.radiant.entities.get_entity_data = function(e, key) assert(key == 'stonehearth:renderer'); return e.renderer_data end
   W.radiant.entities.get_player_id = function(e) return e.player_id end
   W.radiant.entities.get_world_location = function(e) return e.loc end
   W.radiant.entities.trace_grid_location = function(e)
      W.grid_traces = W.grid_traces + 1
      e.grid_traces = e.grid_traces or {}
      return trace_fake(e.grid_traces)
   end
   W.stonehearth.subterranean_view = { is_visible = function(_, e) return W.visible[e] ~= false end }
   W.stonehearth.presence_client = { has_player = function(_, pid) return pid == 'p1' or pid == 'p2' end,
                                     get_player_color = function(_, pid) return W.colors[pid] end }
end
local function path_world(patched, ace, cfg, bugfix)
   local W
   W = new_world('path', { patched = patched, ace = ace, cfg = cfg, config = cfg })
   assert(W.cfg == cfg)
   if bugfix then   -- the REAL bugfix client over the class, as the game loads it (its install runs at radiant:required_loaded)
      local env = setmetatable({}, { __index = _G })
      env._G = env
      local req = {}
      env.radiant = setmetatable({
         log = { write_ = function(_, _, m, ...) W.log[#W.log + 1] = select('#', ...) > 0 and string.format(m, ...) or m end,
                 create_logger = W.radiant.log.create_logger },
         events = { listen = function(obj, ev, a, b) if ev == 'radiant:required_loaded' then req[#req + 1] = function() (b or a)(a) end end; return { destroy = function() end } end },
         mods = { require = function(p) if p == 'stonehearth.renderers.pathfinder.pathfinder_renderer' then return W.cls end; return nil end },
      }, { __index = W.radiant })
      env.stonehearth, env._radiant = W.stonehearth, W._radiant
      setfenv(assert(loadstring(BUGFIX_SRC, '@stonehearth/stonehearth_expanded/bugfix_client.lua')), env)()
      for _, f in ipairs(req) do f() end
      W.bugfix = env.stonehearth_expanded_bugfix_client
   end
   W.update()
   return W
end
-- what a renderer shows: its node's uploaded lines ('' for no node: nothing is drawn)
local function shown(rr) if not rr or rr.gone then return '' end; local n = rr.r._path_node; if not n or n.destroyed then return '' end; return n.uploaded or '' end
local path_lazy_made, path_turned_on = 0, 0
local function path_run(seed, ace, bugfix, config)
   local tag = 'B path seed ' .. seed .. (ace and ' ace' or '') .. (bugfix and ' +bugfix' or '') .. (config and (config.__no_helper and (" helper missing (require gives " .. config.__no_helper .. ")") or " switch off") or "")
   local npc = seed % 5 == 0
   local cfgS = { ['mods.stonehearth.show_hearthling_paths'] = false, ['mods.stonehearth.show_npc_paths'] = npc }
   local cfgP = { ['mods.stonehearth.show_hearthling_paths'] = false, ['mods.stonehearth.show_npc_paths'] = npc }
   for k, v in pairs(config or {}) do cfgP[k] = v end
   local SW, PW = path_world(false, ace, cfgS), path_world(true, ace, cfgP, bugfix)
   if bugfix then expect(PW.has('path_redraw_skip: on') ~= nil, tag .. ': path_redraw_skip applies over the patched file (pins 14-16, 96-118 hold)') end
   local rnd = lcg(300 + seed)
   local N = 6
   for _, W in ipairs({ SW, PW }) do
      W.ents, W.paths, W.ds, W.rs = {}, {}, {}, {}
      for k = 1, N do
         W.ents[k] = { name = 'e' .. k, player_id = (k % 2 == 0) and 'p1' or 'p2', loc = P3(k, 0, k), renderer_data = (k <= 4) and { can_visualize_paths = true } or nil }
         local ds = { traces = {} }
         function ds.trace() return trace_fake(ds.traces) end
         function ds.get_data() return { current_path = W.paths[k] } end
         W.ds[k] = ds
      end
   end
   local diffs = 0
   for step = 1, 1200 do
      local op, k = rnd(100), rnd(N)
      local npts, x, z, flag = rnd(5) - 1, rnd(19) - 10, rnd(19) - 10, rnd(2) == 1
      local pid = rnd(2) == 1 and 'p1' or 'p2'
      local res = {}
      for i, W in ipairs({ SW, PW }) do
         res[i] = call(function()
            if op <= 8 then
               local old = W.rs[k]
               if old and not old.gone then old.r:destroy(); old.gone = true end
               local r = W.cls()
               W.rs[k] = { r = r }
               r:initialize({ get_entity = function() return W.ents[k] end }, W.ds[k])
               if W == PW and r._stonehearth_expanded_follow then path_lazy_made = path_lazy_made + 1 end
            elseif op <= 40 then
               local pts = nil
               if npts > 0 then pts = {}; for p = 1, npts do pts[p] = P3(x + p, 1, z - p) end end
               W.paths[k] = pts
               fire(W.ds[k].traces)
            elseif op <= 65 then W.ents[k].loc = P3(x, 0, z); fire(W.ents[k].grid_traces or {})
            elseif op <= 68 then W.ents[k].loc = nil; fire(W.ents[k].grid_traces or {})
            elseif op <= 75 then
               W.visible[W.ents[k]] = flag
               W.dispatch(W.stonehearth.subterranean_view, 'stonehearth:visible_volume_changed')
            elseif op <= 80 then
               W.cfg['mods.stonehearth.show_hearthling_paths'] = flag
               if W == PW and flag then path_turned_on = path_turned_on + 1 end
               W.cls.on_config_changed()   -- settings_call_handler.lua:4-7
            elseif op <= 86 then
               W.colors[pid] = flag and { x = 10 * k, y = 20, z = 30 } or nil
               W.dispatch(W.stonehearth.presence_client, 'stonehearth:presence_datastore_changed:player_color', { player_id = pid })
            else
               local rr = W.rs[k]; if rr and not rr.gone then rr.r:destroy(); rr.gone = true end
            end
         end)
      end
      if res[1] ~= res[2] then diffs = diffs + 1; if diffs <= 3 then print('  ' .. tag .. ' step ' .. step .. ' op ' .. op .. ': S ' .. res[1] .. ' / P ' .. res[2]) end end
      for j = 1, N do
         if shown(SW.rs[j]) ~= shown(PW.rs[j]) then
            diffs = diffs + 1
            if diffs <= 3 then print('  ' .. tag .. ' step ' .. step .. ' op ' .. op .. ' renderer ' .. j .. ':\n    S ' .. shown(SW.rs[j]) .. '\n    P ' .. shown(PW.rs[j])) end
         end
      end
   end
   expect(diffs == 0, tag .. ': every renderer shows what stock\'s shows, the same errors (' .. diffs .. ' differ)')
   if config or npc then expect(PW.grid_traces == SW.grid_traces, tag .. ': as many grid traces as stock (' .. SW.grid_traces .. ' / ' .. PW.grid_traces .. ')')
   else expect(PW.grid_traces < SW.grid_traces, tag .. ': fewer grid traces than stock (' .. SW.grid_traces .. ' / ' .. PW.grid_traces .. ')') end
end
for seed = 1, 10 do path_run(seed, seed % 2 == 0, seed % 3 ~= 0, nil) end
path_run(21, false, true, { ['mods.stonehearth.stonehearth_expanded_path_renderer_lazy'] = 0 })
path_run(22, true, false, { ['mods.stonehearth.stonehearth_expanded_path_renderer_lazy'] = 'off' })
path_run(23, false, true, { __no_helper = "nil" })
path_run(24, true, false, { __no_helper = "error" })
expect(path_lazy_made > 20 and path_turned_on > 5, 'B path: coverage: renderers made lazily (' .. path_lazy_made .. '), turned on (' .. path_turned_on .. ')')
do   -- by hand: off -> on gives the node (with stock's empty buffers) and the traces, drawn on the next step
   local cfg = { ['mods.stonehearth.show_hearthling_paths'] = false }
   local PW = path_world(true, false, cfg, false)
   local ent = { name = 'h', player_id = 'p1', loc = P3(1, 0, 1), renderer_data = { can_visualize_paths = true } }
   local path = nil
   local ds = { traces = {} }
   function ds.trace() return trace_fake(ds.traces) end
   function ds.get_data() return { current_path = path } end
   local r = PW.cls()
   r:initialize({ get_entity = function() return ent end }, ds)
   expect(r._path_node == nil and ent.grid_traces == nil and #ds.traces == 1, 'B path by hand: display off: no node, no grid trace, the path trace')
   path = { P3(2, 1, 2) }; fire(ds.traces)
   cfg['mods.stonehearth.show_hearthling_paths'] = true
   PW.cls.on_config_changed()
   expect(r._path_node ~= nil and r._path_node.uploaded == '' and #ent.grid_traces == 1, 'B path by hand: turned on: the node with empty buffers and the grid trace')
   fire(ent.grid_traces)
   expect(r._path_node.uploaded ~= '', 'B path by hand: the next step draws the path it already knew')
   local node = r._path_node
   r:destroy()
   expect(node.destroyed and r._path_node == nil and not ent.grid_traces[1].live, 'B path by hand: destroy as stock')
   local r2 = PW.cls()
   cfg['mods.stonehearth.show_hearthling_paths'] = false; PW.cls.on_config_changed()
   r2:initialize({ get_entity = function() return ent end }, ds)
   r2:destroy()
   cfg['mods.stonehearth.show_hearthling_paths'] = true; PW.cls.on_config_changed()
   expect(r2._path_node == nil and #PW.errors == 0, 'B path by hand: destroyed while waiting: nothing made later')
end

-- E: the slot check -----------------------------------------------------------------------------------------------------
local OWN = {   -- key, name, field (ACE: windy destroy is __user_destroy), twins, no switch, ace_replaces
   { 'widget', 'widget_rpg_defer', 'initialize', 'v1308_rpgwidgets.lua' },
   { 'structure', 'structure_shadow_keep', 'initialize', 'v817_shadowskip.lua' },
   { 'active', 'active_building_same', 'set_active', 'v1387_activebuilding.lua', true },
   { 'editor', 'build_editor_input', '_on_mouse_event', 'v558_inputquery.lua', true },
   { 'blocks', 'blocks_tool_nobrush', '_set_cursor_color', nil, true },
   { 'zone', 'zone_node_reuse', 'set_size', 'v120_client.lua' },
   { 'appeal', 'appeal_catalog_local', 'initialize', 'v1368_appealcatalog.lua' },
   { 'thought', 'thought_icon_missing', '_show_new_bubble', 'thought_icon_guard.lua', true },
   { 'path', 'path_renderer_lazy', 'initialize', 'v062_fix.lua' },
   { 'presence', 'presence_unknown_player', 'is_non_npc', 'v181b_presence_nonnpc.lua', true, true },
   { 'windy', 'windy_anchor_release', 'destroy', 'v470_client.lua', true },
   { 'windy', 'windy_anchor_release', 'activate', 'v470_client.lua', true },
}
local function stand_in(file) return assert(loadstring('return function(self, ...) return nil end', '@' .. file))() end
local function slot_world(key, opts)
   opts = opts or {}
   local cfg = {}
   for k, v in pairs(opts.config or {}) do cfg[k] = v end
   opts.config = cfg
   if key == "path" then opts.cfg = cfg end
   if key == 'appeal' then opts.client_catalog = CATALOG end
   return new_world(key, opts)
end
for _, o in ipairs(OWN) do
   local key, name, field, twin, noswitch, ace_replaces = o[1], o[2], o[3], o[4], o[5], o[6]
   for _, ace in ipairs({ false, true }) do
      local tag = 'E ' .. name .. ' ' .. field .. (ace and ' ace' or '')
      local W = slot_world(key, { patched = true, ace = ace })
      local f = (field == 'destroy' and rawget(W.cls, '__user_destroy') ~= nil) and '__user_destroy' or field
      expect(not ace or field ~= 'destroy' or f == '__user_destroy', tag .. ': ACE keeps the class\'s destroy as __user_destroy')
      local ours = rawget(W.cls, f)
      W.update()
      expect(W.has('baked: ' .. name .. ': on (' .. (noswitch and 'no switch; ' or '') .. f .. ', stonehearth/' .. REL[key]) ~= nil, tag .. ': on, in its slot')
      if twin then
         local TW = slot_world(key, { patched = true, ace = ace, before_loop = function(w) local fff = (field == 'destroy' and rawget(w.cls, '__user_destroy') ~= nil) and '__user_destroy' or field; w.ours = rawget(w.cls, fff); w.cls[fff] = stand_in('mods/aoc/patches/' .. twin); w.f = fff end })
         TW.update()
         if ace and ace_replaces then
            expect(rawget(TW.cls, TW.f) ~= TW.ours and TW.has('baked: ' .. name .. ': NOT in its slot') ~= nil, tag .. ': ACE replaces it: the twin is left')
         else
            expect(rawget(TW.cls, TW.f) == TW.ours and TW.has('took it back from the other mod\'s twin ' .. twin) ~= nil, tag .. ': the twin is replaced by ours')
         end
      end
      local MW = slot_world(key, { patched = true, ace = ace, before_loop = function(w) local fff = (field == 'destroy' and rawget(w.cls, '__user_destroy') ~= nil) and '__user_destroy' or field; w.ours = rawget(w.cls, fff); w.cls[fff] = stand_in('mods/aoc/patches/v1548_errguards.lua'); w.f = fff end })
      MW.update()
      expect(rawget(MW.cls, MW.f) ~= MW.ours and MW.has('baked: ' .. name .. ': NOT in its slot') ~= nil, tag .. ': a file not listed (mixed) is left')
      if not noswitch then
         local OW = slot_world(key, { patched = true, ace = ace, config = { ['mods.stonehearth.stonehearth_expanded_' .. name] = 'off' } })
         OW.update()
         expect(OW.has('baked: ' .. name .. ': off (') ~= nil, tag .. ': switch off: said')
      end
      expect(ours ~= nil, tag .. ': registered function found')
   end
end
do   -- with ACE, the REAL ace_presence_client_service.lua mixed over the patched class: ACE's is_non_npc is left (ACE
     -- replaces it; its twin lives in stonehearth_expanded_ace) and answers an unknown player with false too
   local ace_src = read(ACE .. '/monkey_patches/ace_presence_client_service.lua')
   local W = slot_world('presence', { patched = true, ace = true, before_loop = function(w)
      w.modules['stonehearth.services.client.presence_client.presence_client_service'] = w.cls
      local AceP = w.load(ace_src, 'stonehearth_ace/monkey_patches/ace_presence_client_service.lua')
      w.cls.is_non_npc = AceP.is_non_npc                                                   -- (ACE mixes its monkey patch in)
   end })
   W.update()
   expect(W.has('baked: presence_unknown_player: NOT in its slot: is_non_npc is held by stonehearth_ace/monkey_patches/ace_presence_client_service.lua') ~= nil, 'E presence: ACE\'s is_non_npc left')
   local svc = setmetatable({ _presence_datastore = { get_data = function() return { players = { p1 = { is_non_npc = true } } } end } }, { __index = W.cls })
   expect(svc:is_non_npc('p9') == false and svc:is_non_npc('p1') == true, 'E presence: ACE\'s is_non_npc: unknown false, known its value')
end
do   -- helper missing: every file loads and runs stock's code (spot checks above for widget; here: no error on load)
   for key in pairs(REL) do
      for _, v in ipairs({ "nil", "error" }) do
         local ok, err = pcall(slot_world, key, { patched = true, no_helper = v })
         expect(ok, "C " .. key .. ": loads and runs its first game loop without the helper (require gives " .. v .. ")" .. (ok and "" or (": " .. tostring(err))))
      end
   end
end

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))

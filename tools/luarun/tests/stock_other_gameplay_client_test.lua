-- Offline test for the other mod's gameplay fixes, client half, in stonehearth_expanded_bugfix_client.lua
-- (our notes, branch other-gp-stock), on the real stock 1.1.0.949 files loaded under their real names
-- (so the span checks see stock code); the template part on ACE's copy of template_utils.lua too.
--  A first_ping_shown  signal_service.lua _on_signals_changed: deliveries of the chat service's signal list. Stock: an
--                      empty first delivery (no ping yet) leaves the "seen up to" time unset, so the first real ping is
--                      taken as history and not shown; fixed: shown, and each later ping once. A non-empty first delivery
--                      (pings from before the player joined): not shown, as stock.
--  B stairs_hole_keep  stairs_data.lua + building_data.lua (the client's own building data: hole tool preview, editor
--                      copies, template preview): add_hole, a copy, a turn and StairsData_FromJson keep the hole
--  C switches off, changed stock files, the other mod's fix of the same bug in the slot (a stand-in of our own in a chunk named like
--    the other mod's file): ours stands down; the other mod's global alone: ours applies
-- Usage: luarun.exe <lua dll> stock_other_gameplay_client_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_client.lua> [mutation]
--   mutation = ping_zero | ping_any | stairs_new | stairs_rotate | stairs_template | other_pair  (each must FAIL)
local K, ACE, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local print = print
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILES = {
   { 'signal', K .. '/services/client/signal/signal_service.lua', '@stonehearth/services/client/signal/signal_service.lua', 'stonehearth.services.client.signal.signal_service' },
   { 'building_data', K .. '/lib/building/building_data.lua', '@stonehearth/lib/building/building_data.lua', 'stonehearth.lib.building.building_data' },
   { 'stairs', K .. '/lib/building/stairs_data.lua', '@stonehearth/lib/building/stairs_data.lua', 'stonehearth.lib.building.stairs_data' },
   { 'template', K .. '/lib/building/template_utils.lua', '@stonehearth/lib/building/template_utils.lua', 'stonehearth.lib.building.template_utils' },
}
local SRC = {}
for _, f in ipairs(FILES) do SRC[f[1]] = read(f[2]) end
local ACE_TEMPLATE_SRC = read(ACE .. '/lib/building/template_utils.lua')
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, true), 'mutation is not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   ping_zero = { 'self._last_signal_timestamp = 0             -- [stonehearth_expanded]', 'local _ = 0             -- [stonehearth_expanded]' },
   ping_any = { 'if type(signals) == \'table\' and #signals == 0 then', 'if type(signals) == \'table\' then' },
   stairs_new = { 'fixtures, masks, masked, supports, supported, adjacent, color_region, invalid_placement,\n            hole_region)',
                  'fixtures, masks, masked, supports, supported, adjacent, color_region, invalid_placement)' },
   stairs_rotate = { 'self.adjacent, new_color_region, self.invalid_placement,\n            new_hole_region)',
                     'self.adjacent, new_color_region, self.invalid_placement)' },
   stairs_template = { '            data.hole_region = hole\n            gpc_ran(', '            local _ = hole\n            gpc_ran(' },
   other_pair = { "local other_mod = PAIRS.pair('first_ping_shown', SS._on_signals_changed)", 'local other_mod = nil' },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   mutate(m[1], m[2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m) if c then passes = passes + 1 else fails = fails + 1; print('FAIL: ' .. m) end end
local function auto()
   return setmetatable({}, { __index = function(t, k) local v = auto(); rawset(t, k, v); return v end, __call = function() return auto() end })
end
local LOGGER = setmetatable({}, { __index = function() return function(self) return self end end })
local function mixin(into, from) for k, v in pairs(from) do if type(v) == 'function' then into[k] = v end end return into end
local CLASS_MT = { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then o:__init(...) end; return o end }
local function rclass(...)
   local c = {}
   c.__index = c
   for _, b in ipairs({ ... }) do if type(b) == 'table' then mixin(c, b) end end
   return setmetatable(c, CLASS_MT)
end

-- points and regions (as far as these files use them)
local P3, P2 = {}, {}
local Point3, Point2
P3.__index = function(p, k) if k == 'xz' then return Point2(p.x, p.z) end return P3[k] end
P3.__sub = function(a, b) return Point3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3.__add = function(a, b) return Point3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__unm = function(a) return Point3(-a.x, -a.y, -a.z) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
Point3 = setmetatable({}, { __call = function(_, x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end })
Point3.zero = Point3(0, 0, 0)
P2.__index = P2
P2.__eq = function(a, b) return a.x == b.x and a.y == b.y end
P2.__sub = function(a, b) return Point2(a.x - b.x, a.y - b.y) end
Point2 = setmetatable({}, { __call = function(_, x, y) return setmetatable({ x = x, y = y }, P2) end })
Point2.zero = Point2(0, 0)
local R3 = {}
R3.__index = R3
local Region3
Region3 = setmetatable({}, { __call = function(_, cube)
   local r = setmetatable({ cubes = {} }, R3)
   if cube then r.cubes[1] = cube end
   return r
end })
function R3:empty() return #self.cubes == 0 end
function R3:duplicate() local r = Region3(); for i, c in ipairs(self.cubes) do r.cubes[i] = c end; return r end
function R3:add_region(o) for _, c in ipairs(o.cubes) do self.cubes[#self.cubes + 1] = c end end
function R3:intersect_region() return self:duplicate() end
function R3:load(json) self.cubes = {}; for i, c in ipairs(json or {}) do self.cubes[i] = c end end
function R3:translated() return self:duplicate() end
function R3:get_bounds() return { get_size = function() return Point3(1, 1, 1) end } end
R3.__sub = function(a) return a:duplicate() end
local function Cube3(a, b) return { min = a, max = b, translated = function(self) return self end } end

local W
local function world(opts)
   opts = opts or {}
   W = { log = {}, config = opts.config or {}, modules = {}, listeners = {} }
   _G.stonehearth_expanded_bugfix_client, _G.aoc, _G.stonehearth_ace = nil, nil, nil
   _G.StairsData_FromJson, _G.BuildingData_FromJson = nil, nil
   _G.class = function() return rclass() end
   _G.checkers = {}
   _G.__get_current_module_name = function() return 'stonehearth' end
   _G._radiant = { csg = { Point3 = Point3, Point2 = Point2, Region3 = Region3, Cube3 = Cube3, Color4 = auto(), PolygonBuilder = auto(), Quaternion = auto(), Rect2 = auto() },
                   om = auto(), dm = auto(), client = auto(), renderer = auto(),
                   math = { get_default_rng = function() return { get_int = function(_, a) return a end } end } }
   _G.radiant = {
      class = rclass, mixin = mixin,
      log = { create_logger = function() return LOGGER end,
              write_ = function(cat, _, text) if cat == 'stonehearth_expanded_bugfix' then W.log[#W.log + 1] = text end end,
              write = function() end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end, format_string = string.format },
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.modules[p] end },
      resources = { get_mod_list = function() return { 'stonehearth' } end, load_json = function() return auto() end },
      events = { listen = function(obj, ev, a, b) W.listeners[#W.listeners + 1] = { obj = obj, ev = ev, fn = b and function(...) return b(a, ...) end or a }; return { destroy = function() end } end,
                 listen_once = function() return { destroy = function() end } end, trigger = function() end, trigger_async = function() end },
      size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
      keys = function(t) local r = {} for k in pairs(t) do r[#r + 1] = k end return r end,
      array_append = function(a, b) for _, v in ipairs(b) do a[#a + 1] = v end return a end,
      shallow_copy = function(t) local r = {} for k, v in pairs(t) do r[k] = v end return r end,
      entities = auto(), terrain = auto(),
      is_server = false,
   }
   W.region_utils = { rotate = function(r, degrees) local o = r:duplicate(); o.rotated = degrees; return o end }
   W.wall_utils = { rotate_point = function(p) return Point2(p.x, p.y) end }
   local REQ = {
      ['lib.building.region_utils'] = W.region_utils, ['stonehearth.lib.building.region_utils'] = W.region_utils,
      ['lib.building.wall_utils'] = W.wall_utils, ['stonehearth.lib.building.wall_utils'] = W.wall_utils,
   }
   _G.require = function(name)
      local m = REQ[name] or W.modules[name] or W.modules['stonehearth.' .. name]
      if m == nil then m = auto() end
      return m
   end
   W.modules['stonehearth.lib.building.wall_utils'] = W.wall_utils
   _G.stonehearth = { constants = auto(), building = auto(), presence_client = auto(), input = auto(), selection = auto() }
   for _, f in ipairs(FILES) do
      local src = opts.src and opts.src[f[1]] or SRC[f[1]]
      if f[1] == 'template' and opts.ace_template then
         W.modules[f[4]] = assert(loadstring(ACE_TEMPLATE_SRC, '@stonehearth_ace/lib/building/template_utils.lua'))()
      else
         W.modules[f[4]] = assert(loadstring(src, f[3]))()
      end
      if f[1] == 'stairs' then
         W.modules[f[4]].compute_collision_shape = function() return Region3(Cube3(Point3(0, 0, 0), Point3(3, 4, 1))) end
      end
   end
   if opts.other_first then opts.other_first() end
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_client.lua'))()
   _G.aoc = opts.other_mod
   for _, l in ipairs(W.listeners) do if l.obj == radiant and l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function off(name) return { ['mods.stonehearth_expanded_bugfix.' .. name] = false } end
local function mod(key) for _, f in ipairs(FILES) do if f[1] == key then return W.modules[f[4]] end end end
local function ran(name) local GPC = stonehearth_expanded_bugfix_client._other_gameplay; return GPC and GPC.n[name] or 0 end

-- A. first_ping_shown --------------------------------------------------------------------------------------------------------
local function sig(t) return { timestamp = t, location = { x = t, y = 0, z = 0 }, player_id = 'player_' .. t } end
-- deliveries: lists of signal timestamps, one per change of the chat service's data; returns the shown timestamps
local function ping_case(cfg, deliveries, src)
   world({ config = cfg, src = src and { signal = src } })
   local SS = mod('signal')
   local data = { signals = {} }
   local svc = setmetatable({ _chat_service = { get_data = function() return data end }, _last_signal_timestamp = nil, _sv = {} }, SS)
   local shown = {}
   svc._add_signal_to_pending_rendering = function(_, s) shown[#shown + 1] = s.timestamp end
   for _, d in ipairs(deliveries) do
      local list = {}
      for i, t in ipairs(d) do list[i] = sig(t) end
      data.signals = list
      svc:_on_signals_changed()
   end
   return table.concat(shown, ','), ran('first_ping_shown')
end
local seq = { {}, { 5 }, { 5, 7 }, { 5, 7, 9 } }
local s = ping_case(off('first_ping_shown'), seq)
local f, fn = ping_case({}, seq)
expect(s == '7,9', 'A stock: no ping before the session: the first ping (5) is not shown: ' .. s)
expect(f == '5,7,9', 'A fixed: every ping of the session is shown, each once: ' .. f)
expect(fn >= 1 and has('first_ping_shown: patched code is running') and has('first_ping_shown: on (') and has('first_ping_shown: applied'), 'A fixed: applied, logged')
local hist = { { 1, 2 }, { 1, 2, 5 }, { 1, 2, 5, 7 } }
local hs, hf = ping_case(off('first_ping_shown'), hist), ping_case({}, hist)
expect(hs == '5,7' and hf == '5,7', 'A: pings from before the player joined (a non-empty first delivery) are not shown, as stock: ' .. hf)
local two = { {}, {}, { 3 } }
expect(ping_case({}, two) == '3', 'A fixed: several empty deliveries before the first ping: it is shown')
world({ src = { signal = '\n' .. SRC.signal } })
expect(has('first_ping_shown: NOT applied (SignalService:_on_signals_changed is not the stock one'), 'A: a changed signal_service.lua stands the fix down')
world({ config = { ['mods.stonehearth_expanded_bugfix.first_ping_shown'] = 'off' } })
expect(has('first_ping_shown: NOT applied (off'), 'A: off when set "off"')

-- B. stairs_hole_keep (client) ------------------------------------------------------------------------------------------------
local function stairs_case(cfg, ace_template)
   world({ config = cfg, ace_template = ace_template })
   local SD = mod('stairs')
   local st = SD('b1', 7, Point2(0, 0), Point2(3, 1), Point3(10, 0, 10), 4, 1, 'block', SD.EAST, 'brush')
   local r = {}
   local holed = st:add_hole(Cube3(Point3(11, 1, 10), Point3(12, 2, 11)))
   r.hole = not holed.hole_region:empty()
   local styled = holed:set_style('free')
   r.copy = not styled.hole_region:empty() and styled.style == 'free'
   local turned = holed:add_hole(Cube3(Point3(11, 1, 10), Point3(12, 2, 11)))
   turned:dangerous_rotate(Point3(10, 0, 10), 90)
   r.turned = not turned.hole_region:empty() and turned.hole_region.rotated == 90
   local json = { bid = 1, origin = { x = 0, y = 0, z = 0 }, fixtures = {}, masks = {}, masked = {}, supported = {}, supports = {},
                  adjacent = {}, hole_region = { { min = { x = 1, y = 1, z = 0 }, max = { x = 2, y = 2, z = 1 } } }, color_region = {},
                  p1 = { x = 0, y = 0 }, p2 = { x = 3, y = 1 }, height = 4, stride = 1, style = 'block', facing = { x = 1, y = 0 },
                  stairs_brush = 'brush' }
   local data = StairsData_FromJson(json, 'b1', { [1] = 9 })
   r.template = data and not data.hole_region:empty() and data.bid == 9
   r.n = ran('stairs_hole_keep')
   return r
end
local Bs, Bf, Ba = stairs_case(off('stairs_hole_keep')), stairs_case({}), stairs_case({}, true)
expect(not Bs.hole and not Bs.copy and not Bs.turned and not Bs.template, 'B stock: the client\'s stairs data drops the hole (add_hole, copy, turn, template preview)')
expect(Bf.hole and Bf.copy and Bf.turned, 'B fixed: the hole is kept by add_hole, a copy and a turn')
expect(Bf.template and Ba.template, 'B fixed: the template preview (stock and ACE template_utils.lua) keeps the stairs hole')
expect(Bf.n >= 1 and has('stairs_hole_keep: on (client') and has('stairs_hole_keep: applied') and has('stairs_hole_keep: template part on'), 'B: applied lines')
world({ src = { stairs = '\n' .. SRC.stairs } })
expect(has('stairs_hole_keep: NOT applied (StairsData _new / dangerous_rotate'), 'B: a changed stairs_data.lua stands the fix down')

-- C. The other mod ----------------------------------------------------------------------------------------------------------------------
local function twin_stand_in(file, module_key, method)
   return function()
      local src = 'local C, m = ...\nlocal inner = C[m]\nC[m] = function(...) return inner(...) end\n'
      assert(loadstring(src, '@aoc/patches/' .. file))(W.modules[module_key], method)
   end
end
world({ other_first = twin_stand_in('v562_firstping.lua', 'stonehearth.services.client.signal.signal_service', '_on_signals_changed') })
expect(has('first_ping_shown: NOT applied (another mod\'s fix of this bug holds'), 'C: the other mod\'s fix in the slot: ours stands down (one fix)')
world({ other_first = twin_stand_in('v520_stairshole.lua', 'stonehearth.lib.building.stairs_data', 'dangerous_rotate') })
expect(has('stairs_hole_keep: NOT applied (another mod\'s fix of this bug holds'), 'C: the other mod\'s fix in the slot: ours stands down (one fix)')
world({ other_mod = {} })
expect(has('first_ping_shown: applied') and has('stairs_hole_keep: applied'), 'C: the other mod installed (global only): ours applies')

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAILED') os.exit(1) else print('PASS') end

-- Offline test for two client fixes of the other mod batch 2 (both on by default since 2026-11-22; the stock worlds set them off):
--  B9 the twin  stonehearth_expanded_bugfix_client stairs_rotate_left on the real stock stairs_tool.lua + stairs_data.lua: the rotate-left
--            key turns the stairs the other way from rotate-right (stock: both the same way); the right key, the redraw
--            and the consumed flag as stock
--  B10 the twin patches\smod building_client_service.lua save_building_command (our baked copy): the template picture is
--            taken of the building the save was asked for (stock / switch off: the one selected when the answer comes;
--            that building gone: stock's choice)
-- Usage: luarun.exe <lua dll> client_batch2_fixes_test.lua <stock stonehearth dir> <stonehearth_expanded_bugfix_client.lua>
--        <patched building_client_service.lua> [mutation]
--   mutation = rightway  the left key keeps +90: must FAIL
local K, CLIENT_PATH, BCS_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local CLIENT_SRC = read(CLIENT_PATH)
if MUTATION == 'rightway' then
   local s, e = CLIENT_SRC:find('            deltaRot = -90\n', 1, true)
   assert(s, 'mutation did not apply')
   CLIENT_SRC = CLIENT_SRC:sub(1, s - 1) .. '            deltaRot = 90\n' .. CLIENT_SRC:sub(e + 1)
elseif MUTATION then error('unknown mutation') end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) end end

-- B9 ----------------------------------------------------------------------------------------------------------------------
local W
local function stairs_world(on)
   W = { log = {}, listen = {}, active = nil }
   _G.stonehearth_expanded_bugfix_client, _G.aoc = nil, nil
   local points = {}
   local function Point2(x, y) local k = x .. ',' .. y; points[k] = points[k] or { x = x, y = y }; return points[k] end
   _G._radiant = { om = {}, csg = { Point2 = Point2, Point3 = function() return {} end, Color4 = function() return {} end, Cube3 = {}, Region3 = {}, Ray3 = {}, PolygonBuilder = {} },
                   client = { get_binding_system = function() return { is_action_active = function(_, a) return W.active == a end } end } }
   _G.radiant = {
      class = function() local c = {}; c.__index = c; return c end,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end,
              create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end },
      util = { get_global_config = function(k, d) if on ~= nil and k == 'mods.stonehearth_expanded_bugfix.stairs_rotate_left' then return on end return d end },   -- on = nil: the default
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = function() (b or a)(a) end end return { destroy = function() end } end },
      mods = { require = function(p) return W.modules[p] end },
   }
   _G.class = radiant.class
   local data = assert(loadstring((function()
      _G.require = function() return {} end
      return read(K .. '/lib/building/stairs_data.lua')
   end)(), '@stonehearth/lib/building/stairs_data.lua'))()
   _G.require = function(name)
      if name == 'lib.building.stairs_data' then return data end
      return {}
   end
   local tool = assert(loadstring(read(K .. '/services/client/building/stairs_tool.lua'), '@stonehearth/services/client/building/stairs_tool.lua'))()
   W.modules = { ['stonehearth.services.client.building.stairs_tool'] = tool, ['stonehearth.lib.building.stairs_data'] = data }
   W.tool, W.data = tool, data
   assert(loadstring(CLIENT_SRC, '@stonehearth/stonehearth_expanded/bugfix_client.lua'))()
   for _, f in ipairs(W.listen) do f() end
end
local function press(key, disabled)
   local t = setmetatable({ _facing = W.data.EAST, _state = 'start', _last_on_start = 'p', _rotation_disabled = disabled }, W.tool)
   local redraws = 0
   t._on_start = function() redraws = redraws + 1 end
   W.active = key
   local consumed = t:_on_keyboard_event({})
   local name
   for _, n in ipairs({ 'EAST', 'SOUTH', 'WEST', 'NORTH' }) do if t._facing == W.data[n] then name = n end end
   return name .. ' ' .. tostring(consumed) .. ' ' .. redraws
end
stairs_world(false)
local s_left, s_right, s_none, s_dis = press('build:rotate:left'), press('build:rotate:right'), press(nil), press('build:rotate:left', true)
stairs_world(true)
expect(#W.log > 0 and table.concat(W.log, ' '):find('stairs_rotate_left: applied', 1, true), 'B9: applied: ' .. table.concat(W.log, ' / '))
local o_left, o_right, o_none, o_dis = press('build:rotate:left'), press('build:rotate:right'), press(nil), press('build:rotate:left', true)
expect(s_left == s_right and s_left == 'SOUTH true 1', 'B9: stock turns the same way on both keys: ' .. s_left .. ' / ' .. s_right)
expect(o_left == 'NORTH true 1', 'B9: left turns the other way: ' .. o_left)
expect(o_right == s_right and o_none == s_none and o_dis == s_dis, 'B9: right key, no key and disabled rotation as stock')
stairs_world(false)
expect(table.concat(W.log, ' '):find('stairs_rotate_left: NOT applied (off', 1, true), 'B9: switch off: NOT applied (off')
stairs_world(nil)
expect(table.concat(W.log, ' '):find('stairs_rotate_left: applied', 1, true), 'B9: applied by default: ' .. table.concat(W.log, ' / '))

-- B10 ---------------------------------------------------------------------------------------------------------------------
local function extract(src)
   local s = assert(src:find('function BuildingService:save_building_command', 1, true))
   local head = src:sub(1, s - 1)
   local c = head:match('.*\n(%-%- Stonehearth Expanded[^\n]*\n[^\n]*\n[^\n]*\n%-%- Enable[^\n]*\n)$') or ''
   local e = assert(src:find('\nend\n', s, true))
   -- our copy reads its switches with the file's stonehearth_expanded_switch helper (the switch rule, pre-beta review 2026-11-22)
   local helper, h = '', src:find('local _stonehearth_expanded_warned = {}', 1, true)
   if h then
      local he = assert(src:find('\nend\n', assert(src:find('local function stonehearth_expanded_switch', h, true)), true))
      helper = src:sub(h, he + 4)
   end
   return helper .. c .. src:sub(s, e + 4)
end
local function save(src, on, a_gone)
   local shot
   local BuildingService = {}
   _G.radiant = { util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_template_picture_fix' then return on end return d end } }   -- set explicitly (default on)
   local done_cb
   _G._radiant = { call_obj = function() return { done = function(self, f) done_cb = f; return self end, fail = function(self) return self end } end,
                   res = { write_custom_building_template = function() end } }
   _G.template_utils = { save_building_template_screenshot = function(b, id, cb) shot = b; cb() end }
   local chunk = assert(loadstring('local BuildingService = ...\n' .. src))
   chunk(BuildingService)
   local buildings = { A = { name = 'A' }, B = { name = 'B' } }
   if a_gone then buildings.A = nil end
   local svc = setmetatable({ _current_building_id = 'A', _build_service = {}, _buildings = { get = function(_, id) return buildings[id] end },
                              _collect_custom_templates = function() end, _stonehearth_expanded_refresh_saved_template = function() end }, { __index = BuildingService })
   local resolved = false
   svc:save_building_command({}, { resolve = function() resolved = true end, reject = function() end }, false)
   svc._current_building_id = 'B'                                  -- the player selected another building meanwhile
   done_cb({ template = {}, template_id = 't1' })
   return (shot and shot.name or 'nil') .. (resolved and '' or ' (not resolved)')
end
local stock_fn = extract(read(K .. '/services/client/building/building_client_service.lua'))
local ours_fn = extract(read(BCS_PATH))
expect(save(stock_fn, false) == 'B', 'B10: stock pictures the building selected at the answer')
expect(save(ours_fn, false) == 'B', 'B10: switch off: as stock')
expect(save(ours_fn, true) == 'A', 'B10: switch on: the building the save was asked for')
expect(save(ours_fn, true, true) == 'B', "B10: that building gone: stock's choice")

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

-- Offline test for the "needs materials" marker (user request 2026-11-21: the red hammer sign over a building that needs
-- materials, the "!" for everything else): stonehearth_expanded_markers needs_materials (stock part, baked into stonehearth.smod) and
-- stonehearth_expanded_ace PATCH 26 needs_materials_marker_ace (ACE's copy of the building check).
-- Runs the REAL functions, cut out of the real files at their real line numbers (so the line-span guards see them as
-- they are in the game): stock building_monitor.lua _update_material_status (144-164), stock town.lua
-- _check_inventory_has_building_material (1323-1390), ACE monkey_patches/ace_building_monitor.lua _update_material_status
-- (3-27); fake inventory / buildings / effects.
--  A. stock game: a building whose material is not in the inventory gets the hammer effect, and loses it when the
--     material comes; a building that ran out of a material it waits for (town) gets the hammer effect; any other
--     attention marker (a storage without a filter) and the unreachable-building effect stay as they are;
--     radiant.effects.run_effect is the original function again after every call
--  B. ACE game: ACE's copy replaces the stock check (as ACE's monkey patching does), then PATCH 26 wraps it: hammer
--     effect; with ACE's "banked" rule (a banked material is not missing) unchanged
--  C. the effect file is missing (a dev copy without the baked files): neither part applies, "!" everywhere
--  D. switched off (mods.stonehearth_expanded_markers.needs_materials = false): neither part applies
--  E. an error inside the check still propagates (logged with its traceback first), and run_effect is restored
--  F. wrapping twice gives the same function; a check that moved (other line span) is left alone; a second copy of the
--     stock part (dev mod next to the baked file) does nothing
--  G. ACE mod without the stock part: PATCH 26 stands down
-- Usage: luarun.exe <lua dll> needs_materials_marker_test.lua <stock building_monitor.lua> <stock town.lua>
--        <ACE ace_building_monitor.lua> <stonehearth_expanded_markers_server.lua> <stonehearth_expanded_ace_server.lua>
local MON_PATH, TOWN_PATH, ACE_PATH, MARK_PATH, MOD_PATH = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MON_SRC, TOWN_SRC, ACE_SRC, MARK_SRC, MOD_SRC = read(MON_PATH), read(TOWN_PATH), read(ACE_PATH), read(MARK_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local ATTENTION = 'stonehearth:effects:attention_effect'
local UNREACHABLE = 'stonehearth:effects:building_attention_effect'
local HAMMER = '/stonehearth/data/effects/attention_effect/needs_materials_effect.json'

-- the lines first..last of src as a chunk whose code sits at the same line numbers; line 1 declares the locals the
-- function needs (prefix)
local function cut(src, first, last, prefix)
   local lines, i = {}, 0
   for l in (src .. '\n'):gmatch('([^\n]*)\n') do i = i + 1; lines[i] = l end
   local out = { prefix }
   for n = 2, first - 1 do out[n] = '' end
   for n = first, last do out[n] = lines[n] end
   out[#out + 1] = 'return ' .. prefix:match('^local (%w+)')
   return table.concat(out, '\n')
end
local function check_cut(src, first, head)
   local l = 0
   for line in (src .. '\n'):gmatch('([^\n]*)\n') do l = l + 1; if l == first then assert(line:find(head, 1, true), 'line ' .. first .. ' is not ' .. head .. ': ' .. line) return end end
end
check_cut(MON_SRC, 144, 'function BuildingMonitor:_update_material_status()')
check_cut(TOWN_SRC, 1323, 'function Town:_check_inventory_has_building_material(building_material)')
check_cut(ACE_SRC, 3, 'function AceBuildingMonitor:_update_material_status()')

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

-- opts: effect_missing, off, ace, no_markers, moved, markers_twice
local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, started = {}, stopped = 0, stock = {}, have = {}, buildings = {} }
   _G.stonehearth_expanded_markers, _G.stonehearth_expanded_ace = nil, nil
   _G.class = class
   _G._radiant = { csg = { Point3 = setmetatable({}, { __call = function() return {} end }), Region3 = {}, Cube3 = {}, Color4 = {} },
                   math = { get_default_rng = function() return {} end } }
   _G.stonehearth = {
      constants = { building = { plan_job_status = {}, building_status = {} }, food = {}, drink_satiety = {} },
      presence = { get_color_integer = function() return 7 end },
      inventory = { get_inventory = function() return W.inventory end },
      calendar = { set_timer = function() return { destroy = function() end } end, set_interval = function() return { destroy = function() end } end },
   }
   local function run_effect(entity, name, a, b, args)
      local fx = { entity = entity, name = name, args = args }
      function fx:stop() W.stopped = W.stopped + 1; self.stopped = true end
      W.started[#W.started + 1] = fx
      return fx
   end
   W.run_effect = run_effect
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_markers.needs_materials' and opts.off then return false end return d end,
               is_number = function(v) return type(v) == 'number' end,
               table_indexof = function(t, v) for i, x in ipairs(t) do if x == v then return i end end return -1 end },
      resources = { load_json = function(p, cache, report) if p == HAMMER and not opts.effect_missing then return { type = 'effect', tracks = { u = {} } } end return nil end },
      effects = { run_effect = run_effect },
      entities = { get_entity = function(id) return W.buildings[id] and W.buildings[id].part end, get_entity_data = function() return nil end },
      events = { listen = function(obj, ev, a, b)
                    if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end }
                 end, trigger = function() end, trigger_async = function() end },
      set_realtime_timer = function() return { destroy = function() end } end,
   }
   local build_util = { get_building_for = function(part) return part and part.building end }
   W.build_util = build_util
   local mon_first = opts.moved and 145 or 144
   local Monitor = assert(loadstring(cut(MON_SRC, 144, 164, 'local BuildingMonitor = {}'):gsub('^', opts.moved and '\n' or '', 1),
                                     '@stonehearth/components/building2/building_monitor.lua'))()
   local Town = assert(loadstring(cut(TOWN_SRC, 1323, 1390, 'local Town = {}; local build_util = W_build_util'),
                                  '@stonehearth/services/server/town/town.lua'))
   _G.W_build_util = build_util
   Town = Town()
   W.Monitor, W.Town = Monitor, Town
   W.stock.monitor, W.stock.town = Monitor._update_material_status, Town._check_inventory_has_building_material
   radiant.mods = { require = function(p)
      if p == 'stonehearth.components.building2.building_monitor' then return Monitor end
      if p == 'stonehearth.services.server.town.town' then return Town end
      return nil
   end, load_script = function() error('not stubbed') end }
   if not opts.no_markers then
      assert(loadstring(MARK_SRC, '@stonehearth/stonehearth_expanded/markers_server.lua'))()
      if opts.markers_twice then assert(loadstring(MARK_SRC, '@stonehearth_expanded_markers/stonehearth_expanded_markers_server.lua'))() end
   end
   local function ace()
      local Ace = assert(loadstring(ACE_SRC, '@stonehearth_ace/monkey_patches/ace_building_monitor.lua'))()
      for k, v in pairs(Ace) do if type(v) == 'function' then Monitor[k] = v end end   -- radiant.mixin
      W.ace_fn = Monitor._update_material_status
      assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
      for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
   end
   if opts.ace_first then ace() end   -- the order seen in the game log: ACE's handler, then stonehearth's
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
   if opts.ace and not opts.ace_first then
      local Ace = assert(loadstring(ACE_SRC, '@stonehearth_ace/monkey_patches/ace_building_monitor.lua'))()
      for k, v in pairs(Ace) do if type(v) == 'function' then Monitor[k] = v end end   -- radiant.mixin
      W.ace_fn = Monitor._update_material_status
      assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
      for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
   end
end

-- a building needing `mats` (material -> count), banked: materials already banked (ACE), inventory has W.have
local function inventory()
   return { get_item_tracker = function() return { get_tracking_data = function() return { contains = function(_, m) return W.have[m] == true end } end } end }
end
local function monitor(mats, banked)
   local building = { get_remaining_resource_cost = function() return mats, {} end, completed = function() return false end,
                      has_banked_resource = function(_, m) return banked and banked[m] == true end }
   local entity = { get = function(_, c) if c == 'stonehearth:build2:building' then return building end end, name = 'building' }
   return setmetatable({ _entity = entity, _inventory = inventory(), _player_id = 'player_1' }, { __index = W.Monitor })
end
local function last() return W.started[#W.started] end

-- A. stock game ----------------------------------------------------------------------------------------------------------
world()
expect(has('needs_materials: applied'), 'A: stock part applied')
expect(has('hammer sign for building_monitor, town'), 'A: both stock checks wrapped')
local m = monitor({ ['stone resource'] = 4 })
m:_update_material_status()
expect(#W.started == 1 and last().name == HAMMER and last().args.playerColor == 7, 'A: missing stone -> hammer effect with the player colour')
expect(radiant.effects.run_effect == W.run_effect, 'A: run_effect restored after the call')
m:_update_material_status()
expect(#W.started == 1, 'A: still missing -> no second effect')
W.have['stone resource'] = true
m:_update_material_status()
expect(W.stopped == 1 and m._out_of_resources_effect == nil, 'A: stone arrived -> effect stopped')
expect(has('needs_materials: a building needs materials'), 'A: first-run log line')
-- other markers keep the "!"
local fx = radiant.effects.run_effect({ name = 'stockpile' }, ATTENTION, nil, nil, { playerColor = 1 })
expect(fx.name == ATTENTION, 'A: storage without filter keeps the "!"')
local fx2 = radiant.effects.run_effect({ name = 'building' }, UNREACHABLE)
expect(fx2.name == UNREACHABLE, 'A: unreachable building keeps its own "!" effect')
-- town: a building that ran out of a material it waits for
W.have = {}
W.inventory = inventory()
local building = { get_id = function() return 99 end }
W.buildings[10] = { part = { building = building } }
local t = setmetatable({ _sv = { player_id = 'player_1' }, _build_task_request_backmap = { [10] = { materials = { 'wood resource' } } },
                         _buildings_with_stuck_materials = {} }, { __index = W.Town })
local before = #W.started
t:_check_inventory_has_building_material('wood resource')
expect(#W.started == before + 1 and last().name == HAMMER and last().entity == building, 'A: town stuck material -> hammer on the building')
expect(radiant.effects.run_effect == W.run_effect, 'A: run_effect restored after the town check')
W.have['wood resource'] = true
t:_check_inventory_has_building_material('wood resource')
expect(last().stopped and t._buildings_with_stuck_materials[99] == nil, 'A: material back -> town effect stopped')
print('A ok: stock building check and town check show the hammer; storage / unreachable keep the "!"')

-- B. ACE game ------------------------------------------------------------------------------------------------------------
world({ ace = true })
expect(has('needs_materials_marker_ace: applied'), 'B: PATCH 26 applied')
expect(W.Monitor._update_material_status ~= W.ace_fn, 'B: ACE copy wrapped')
local a = monitor({ ['stone resource'] = 4, ['wood resource'] = 2 }, { ['wood resource'] = true })
W.have = {}
a:_update_material_status()
expect(#W.started == 1 and last().name == HAMMER, 'B: ACE check, missing stone -> hammer')
expect(radiant.effects.run_effect == W.run_effect, 'B: run_effect restored')
local b = monitor({ ['wood resource'] = 2 }, { ['wood resource'] = true })
b:_update_material_status()
expect(#W.started == 1, 'B: banked wood only -> no marker (ACE rule unchanged)')
print('B ok: ACE copy shows the hammer, its banked rule unchanged')
-- B2. the order seen in the game log: ACE's handler (monkey patching + PATCH 26) before the stock part's
world({ ace_first = true })
expect(has('needs_materials_marker_ace: applied'), 'B2: PATCH 26 applied')
expect(has("building_monitor (already wrapped: ACE's copy, by stonehearth_expanded_ace)"), 'B2: stock part logs the ACE copy as wrapped')
expect(not has('left as stock: building_monitor'), 'B2: no misleading "left as stock" line')
local wrapped_once = W.Monitor._update_material_status
expect(wrapped_once ~= W.ace_fn and stonehearth_expanded_markers.wrap(wrapped_once) == wrapped_once, 'B2: ACE copy wrapped once')
W.have = {}
monitor({ ['stone resource'] = 4 }):_update_material_status()
expect(#W.started == 1 and last().name == HAMMER, 'B2: hammer')
print('B2 ok: ACE first (game order): ACE copy wrapped once, logged as such')

-- C. effect file missing -------------------------------------------------------------------------------------------------
world({ effect_missing = true, ace = true })
expect(has('needs_materials: NOT applied (effect file missing'), 'C: stock part stands down')
expect(has('needs_materials_marker_ace: NOT applied (the hammer effect file is missing'), 'C: PATCH 26 stands down')
expect(W.Monitor._update_material_status == W.ace_fn and W.Town._check_inventory_has_building_material == W.stock.town, 'C: functions untouched')
monitor({ ['stone resource'] = 1 }):_update_material_status()
expect(last().name == ATTENTION, 'C: "!" as before')
print('C ok: no effect file -> nothing changes')

-- D. switched off --------------------------------------------------------------------------------------------------------
world({ off = true, ace = true })
expect(has('needs_materials: NOT applied (off'), 'D: stock part off')
expect(has('needs_materials_marker_ace: NOT applied (off'), 'D: PATCH 26 off')
monitor({ ['stone resource'] = 1 }):_update_material_status()
expect(last().name == ATTENTION, 'D: "!" as before')
print('D ok: switch off -> stock')

-- E. error inside the check ----------------------------------------------------------------------------------------------
world()
local bad = monitor({ ['stone resource'] = 1 })
bad._inventory = { get_item_tracker = function() error('tracker gone') end }
local ok, err = pcall(bad._update_material_status, bad)
expect(not ok and tostring(err):find('tracker gone', 1, true), 'E: error propagates')
expect(radiant.effects.run_effect == W.run_effect, 'E: run_effect restored after the error')
local tb = false
for _, l in ipairs(W.log) do if l:find('needs_materials: error in the wrapped building code (raised again): ', 1, true) and l:find('tracker gone', 1, true) and l:find('stack traceback', 1, true) then tb = true end end
expect(tb, 'E: the error is logged with its traceback before it is raised again')
print('E ok: errors propagate with their traceback in the log, run_effect restored')

-- F. double wrap, moved function, second copy ----------------------------------------------------------------------------
world()
local w1 = W.Monitor._update_material_status
expect(stonehearth_expanded_markers.wrap(w1) == w1, 'F: wrapping a wrapper returns it')
world({ moved = true })
expect(W.Monitor._update_material_status == W.stock.monitor, 'F: moved building check left alone')
expect(has('left as stock: building_monitor'), 'F: logged as left alone')
expect(W.Town._check_inventory_has_building_material ~= W.stock.town, 'F: town still wrapped')
world({ markers_twice = true })
expect(has('already loaded (baked copy), this copy does nothing'), 'F: second copy does nothing')
local n = 0; for _, l in ipairs(W.log) do if l:find('needs_materials: applied', 1, true) then n = n + 1 end end
expect(n == 1, 'F: applied once')
print('F ok: idempotent wrap, moved function skipped, dev copy next to the baked one inert')

-- G. ACE mod without the stock part --------------------------------------------------------------------------------------
world({ no_markers = true, ace = true })
expect(has('needs_materials_marker_ace: NOT applied (stonehearth.smod has no Stonehearth Expanded markers'), 'G: PATCH 26 stands down')
expect(W.Monitor._update_material_status == W.ace_fn, 'G: ACE copy untouched')
print('G ok: no stock part -> PATCH 26 does nothing')
print('ALL OK')

-- Offline test for the stock half of the other-mod-missing fixes in stonehearth_expanded_bugfix_server.lua (our notes),
-- on the real stock 1.1.0.949 files loaded under their real names (so the span checks see stock code). Each part: switch
-- off = stock's bug, default = fixed; a changed stock file stands the fix down; a stand-in for the other mod's fix of the same bug
-- (our own wrapper, in a chunk named like the other mod's file) in the slot stands ours down with the reason.
--  A placed_count_nil_uri   inventory.lua update_placeable_items_placed with a nil uri (a ghost without a catalog root):
--                           stock raises on the tracker's string map (modelled: contains(nil) raises, as luabind's
--                           "no matching overload"); fixed: false, nothing counted; a known / unknown uri as stock
--  B restore_pile_release   building_service.lua restore_terrain_command + terrain_restoration.lua: a project the player
--                           cancels: stock leaves the pile restoring without its button; fixed: the button back 10 game
--                           minutes later. A finished project whose pile the terrain check destroys: nothing more. A save
--                           / load between: the saved id is watched again (project alive) or released (project gone).
--                           An old stuck pile: released at load only while no restore project is alive.
-- Usage: luarun.exe <lua dll> stock_other_missing_test.lua <stock stonehearth dir> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation = nil_uri | link | release_check | rewatch | old_pile | other_pair  (each must FAIL)
local K, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILES = {
   { 'inventory', 'services/server/inventory/inventory.lua', 'stonehearth.services.server.inventory.inventory' },
   { 'building', 'services/server/building/building_service.lua', 'stonehearth.services.server.building.building_service' },
   { 'restoration', 'components/terrain_restoration/terrain_restoration.lua', 'stonehearth.components.terrain_restoration.terrain_restoration' },
}
local SRC = {}
for _, f in ipairs(FILES) do SRC[f[1]] = read(K .. '/' .. f[2]) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, true), 'mutation is not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   nil_uri = { '      if iconic_uri == nil then\n         am_ran(', '      if false then\n         am_ran(' },
   link = { '         comp._sv[KEY] = bid\n', '         comp._sv[KEY] = nil\n' },
   release_check = { "      if comp:is_restoring() and next(comp:get_buildings()) == nil then\n         am_ran('restore_pile_release', 'a dirt pile whose",
                     "      if false then\n         am_ran('restore_pile_release', 'a dirt pile whose" },
   rewatch = { '            if b and b:is_valid() then\n               RP.watch(comp, b, id)\n            else\n               RP.release(comp, id)\n            end',
               '            if b and b:is_valid() then\n               RP.watch(comp, b, id)\n            end' },
   old_pile = { '               if alive == 0 then\n', '               if false then\n' },
   other_pair = { "local other_mod = PAIRS.pair('restore_pile_release', BS.restore_terrain_command, TR.restore)", "local other_mod = nil" },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   mutate(m[1], m[2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m) if c then passes = passes + 1 else fails = fails + 1; print('FAIL: ' .. m) end end
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then cls.__init(o, ...) end; return o end })
end
local function auto()
   return setmetatable({}, { __index = function(t, k) local v = auto(); rawset(t, k, v); return v end, __call = function() return auto() end })
end
local LOGGER = setmetatable({}, { __index = function() return function(self) return self end end })
local function datastore() return { mark_changed = function() end } end

local W
local function ent(opts)
   opts = opts or {}
   W.next_id = W.next_id + 1
   local e = { id = W.next_id, valid = true, comps = opts.comps or {}, uri = opts.uri or 'test:entity' }
   function e:is_valid() return self.valid end
   function e:get_id() return self.id end
   function e:get_uri() return self.uri end
   function e:get_component(name) if not self.valid then error('invalid entity') end return self.comps[name] end
   function e:add_component(name) if not self.valid then error('invalid entity') end self.comps[name] = self.comps[name] or auto(); return self.comps[name] end
   W.entities[e.id] = e
   return e
end
-- radiant's events, as far as these fixes use them (listen, listen_once, trigger; pre_destroy at a destroy)
local function trigger(obj, ev, ...)
   local list = W.events
   for i = 1, #list do
      local l = list[i]
      if l and l.alive and l.obj == obj and l.ev == ev then
         if l.once then l.alive = false end
         l.fn(...)
      end
   end
end
local function destroy(e)
   if e and e.valid then
      trigger(e, 'radiant:entity:pre_destroy')
      e.valid = false
      W.entities[e.id] = nil
   end
end

local function world(opts)
   opts = opts or {}
   W = { log = {}, config = opts.config or {}, modules = {}, entities = {}, next_id = 100, events = {}, timers = {}, now = 0 }
   _G.stonehearth_expanded_bugfix, _G.aoc, _G.stonehearth_ace = nil, nil, nil
   _G.class = class
   _G.__get_current_module_name = function() return 'stonehearth' end
   _G._radiant = { csg = auto(), om = auto(), dm = auto(), math = auto(), sim = auto() }
   local function listen(obj, ev, a, b, once)
      local fn = b and function(...) return b(a, ...) end or a
      local l = { obj = obj, ev = ev, fn = fn, once = once, alive = true }
      W.events[#W.events + 1] = l
      return { destroy = function() l.alive = false end }
   end
   _G.radiant = {
      class = class,
      log = { create_logger = function() return LOGGER end,
              write_ = function(cat, _, text) if cat == 'stonehearth_expanded_bugfix' then W.log[#W.log + 1] = text end end,
              write = function() end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               format_string = function(fmt, ...) return string.format(fmt, ...) end,
               get_config = function(_, d) return d end },
      get_realtime = function() return 0 end,
      events = { listen = function(obj, ev, a, b) return listen(obj, ev, a, b, false) end,
                 listen_once = function(obj, ev, a, b) return listen(obj, ev, a, b, true) end,
                 trigger = trigger, trigger_async = trigger },
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.modules[p] end },
      resources = { get_mod_list = function() return { 'stonehearth' } end, load_json = function() return auto() end,
                    load_manifest = function(name) return { info = { namespace = name } } end },
      create_datastore = function() return datastore() end,
      xpcall = function(f) pcall(f) end,
      on_game_loop = function() return { destroy = function() end } end,
      on_game_loop_once = function() end,
      set_realtime_interval = function() return { destroy = function() end } end,
      gamestate = { now = function() return W.now end },
      size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
      empty = function(t) return next(t) == nil end,
      entities = { get_entity = function(id) return W.entities[id] end, destroy_entity = destroy },
      terrain = auto(),
      is_server = true,
      validator = { expect_argument_types = function() end },
   }
   local ENTITY_FORMS = { get_root_entity = function(e) return e end }
   W.modules['stonehearth.lib.entity_forms.entity_forms_lib'] = ENTITY_FORMS
   _G.require = function(name)
      if name:find('entity_forms_lib', 1, true) then return ENTITY_FORMS end
      return auto()
   end
   _G.stonehearth = {
      calendar = { set_timer = function(_, reason, d, fn)
                      assert(d == '10m', 'unexpected duration ' .. tostring(d))
                      local t = { at = W.now + 600, fn = fn, alive = true }
                      W.timers[#W.timers + 1] = t
                      t.destroy = function() t.alive = false end
                      return t
                   end },
      inventory = auto(), town = auto(), constants = auto(),
   }
   for _, f in ipairs(FILES) do
      local src = opts.src and opts.src[f[1]] or SRC[f[1]]
      W.modules[f[3]] = assert(loadstring(src, '@stonehearth/' .. f[2]))()
   end
   if opts.other_first then opts.other_first() end
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   _G.aoc = opts.other_mod
   trigger(radiant, 'radiant:required_loaded')
end
local function advance(s)
   W.now = W.now + s
   for _, t in ipairs(W.timers) do
      if t.alive and t.at <= W.now then t.alive = false; t.fn() end
   end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function off(name) return { ['mods.stonehearth_expanded_bugfix.' .. name] = false } end
local function ran(name) local AM = stonehearth_expanded_bugfix._other_missing; return AM and AM.n[name] or 0 end
local function mod(key) for _, f in ipairs(FILES) do if f[1] == key then return W.modules[f[3]] end end end

-- A. placed_count_nil_uri -----------------------------------------------------------------------------------------------
local function placed_case(cfg, src)
   world({ config = cfg, src = src })
   local Inv = mod('inventory')
   local map = { ['test:chair_iconic'] = true }
   local tracking = { contains = function(_, k)
                         if type(k) ~= 'string' then error('No matching overload found, candidates: bool contains(StringMap&, std::string)') end
                         return map[k] == true
                      end, get = function() return {} end, invalidate = function() end }
   local tracker = { get_tracking_data = function() return tracking end, mark_changed = function() end }
   local entries = { { num_placements_requested = 0, count = 2 } }
   local inv = setmetatable({}, Inv)
   function inv:get_item_tracker() return tracker end
   function inv:get_placeable_items_of_type() return entries end
   local r = {}
   r.ok_nil, r.nil_res = pcall(inv.update_placeable_items_placed, inv, nil, 1, 1)
   r.known = inv:update_placeable_items_placed('test:chair_iconic', 1, 1)
   r.unknown = inv:update_placeable_items_placed('test:other_iconic', 1, 1)
   r.count = entries[1].num_placements_requested
   r.n = ran('placed_count_nil_uri')
   return r
end
local As, Af = placed_case(off('placed_count_nil_uri')), placed_case({})
expect(not As.ok_nil and tostring(As.nil_res):find('No matching overload', 1, true), 'A stock: a nil uri raises on the tracker map: ' .. tostring(As.nil_res))
expect(Af.ok_nil and Af.nil_res == false and Af.n == 1 and has('placed_count_nil_uri: patched code is running'), 'A fixed: a nil uri gives false, logged once')
expect(Af.known == true and Af.unknown == false and Af.count == 1 and As.known == true and As.unknown == false and As.count == 1,
       'A: a known uri is counted and an unknown one is not, as stock (count ' .. tostring(Af.count) .. ')')
expect(has('placed_count_nil_uri: applied'), 'A: applied line')
local Ac = placed_case({}, { inventory = '\n' .. SRC.inventory })
expect(has('placed_count_nil_uri: NOT applied (Inventory:update_placeable_items_placed is not the stock one') and not Ac.ok_nil,
       'A: a changed inventory.lua stands the fix down (stock behaviour)')

-- B. restore_pile_release -----------------------------------------------------------------------------------------------
-- the stock building service with its building-making helpers replaced (they need the whole building library); the
-- command itself and the pile component are stock's
local function setup_service()
   local BS = mod('building')
   local svc = setmetatable({ _sv = { buildings = nil, _self_destruct_buildings = {}, _in_progress_destruction = {} } }, BS)
   local buildings = {}
   svc._sv.buildings = { get = function(_, id) return buildings[id] end, contains = function(_, id) return buildings[id] ~= nil end,
                         remove = function(_, id) buildings[id] = nil end, each = function() return pairs(buildings) end }
   local next_bid = 0
   function svc:_create_new_building()
      next_bid = next_bid + 1
      local b = ent({ uri = 'stonehearth:build2:entities:building' })
      buildings[next_bid] = b
      return next_bid
   end
   function svc:_begin_command() end
   function svc:_commit_data() end
   function svc:_end_command() end
   function svc:build() end
   W.service = svc
   rawset(stonehearth, 'building', svc)
   return svc, buildings
end
local function make_pile()
   local TR = mod('restoration')
   local comp = setmetatable({ _sv = {}, __saved_variables = datastore() }, TR)
   local commands = { has = true }
   local cmds = { add_command = function() commands.has = true end, remove_command = function() commands.has = false end }
   local pile = ent({ uri = 'stonehearth:terrain:dirt_pile' })
   pile.comps['stonehearth:commands'] = cmds
   pile.comps['stonehearth:terrain_restoration'] = comp
   pile.comps['stonehearth:entity_forms'] = nil
   comp._entity = pile
   comp._sv._region = nil
   comp._sv._restoring = false
   comp._sv._buildings = {}
   comp._building_traces = {}
   comp._destroy_if_empty = true
   return pile, comp, commands
end
local function command(svc, pile)
   stonehearth.inventory = { get_inventory = function() return { add_item = function() end } end }
   local mu = auto()
   svc:restore_terrain_command({ player_id = 'player_1' }, {}, pile)
end
-- (1) the player cancels the project; (2) the project completes and the pile is destroyed by the terrain check
local function cancel_case(cfg)
   world({ config = cfg })
   local svc, buildings = setup_service()
   local pile, comp, cmds = make_pile()
   local ok, err = pcall(command, svc, pile)
   local r = { ok = ok, err = tostring(err), restoring_after_cmd = comp:is_restoring(), button_after_cmd = cmds.has }
   local id = next(svc._sv._self_destruct_buildings)
   r.linked = comp._sv.stonehearth_expanded_restore_project
   svc:destroy_building(id)                     -- the player cancels it (stock's destroy: the entity goes)
   advance(60)
   r.restoring_soon = comp:is_restoring()
   advance(600)
   r.restoring_later, r.button_later = comp:is_restoring(), cmds.has
   r.n = ran('restore_pile_release')
   return r
end
local Bs, Bf = cancel_case(off('restore_pile_release')), cancel_case({})
expect(Bs.ok and Bs.restoring_after_cmd and not Bs.button_after_cmd, 'B stock: the command marks the pile restoring and takes its button: ' .. Bs.err)
expect(Bs.restoring_later and not Bs.button_later, 'B stock: a cancelled project leaves the pile restoring without its button')
expect(Bf.ok and Bf.restoring_after_cmd and not Bf.button_after_cmd and Bf.linked ~= nil, 'B fixed: the command as stock, the project id kept on the pile: ' .. Bf.err)
expect(Bf.restoring_soon and not Bf.restoring_later and Bf.button_later and Bf.n == 1 and has('restore_pile_release: patched code is running'),
       'B fixed: 10 game minutes after the cancel the pile has its button back')
expect(has('restore_pile_release: applied'), 'B: applied line')

local function complete_case(cfg)
   world({ config = cfg })
   local svc = setup_service()
   local pile, comp = make_pile()
   command(svc, pile)
   local id = next(svc._sv._self_destruct_buildings)
   trigger(svc:get_building(id), 'stonehearth:build2:building_complete')   -- stock's listener destroys the project
   destroy(pile)                                                            -- the terrain check takes the filled pile
   advance(700)
   return { gone = svc:get_building(id) == nil, n = ran('restore_pile_release') }
end
local Cf = complete_case({})
expect(Cf.gone and Cf.n == 0, 'B fixed: a finished project whose pile was consumed: nothing more happens')

-- save / load: the id is kept in the pile's _sv; at load the component's restore runs, then radiant:game_loaded
local function load_case(project_alive, cfg)
   world({ config = cfg })
   local svc = setup_service()
   local pile, comp, cmds = make_pile()
   command(svc, pile)
   local id = next(svc._sv._self_destruct_buildings)
   local saved = { restoring = comp._sv._restoring, link = comp._sv.stonehearth_expanded_restore_project }
   -- "load": a new world with the same service state and a pile restored from the save
   local bentity = svc:get_building(id)
   world({ config = cfg })
   local svc2, buildings2 = setup_service()
   if project_alive then
      W.entities[bentity.id] = bentity
      buildings2[id] = bentity
      svc2._sv._self_destruct_buildings[id] = true
   end
   local pile2, comp2, cmds2 = make_pile()
   comp2._sv._restoring, comp2._sv.stonehearth_expanded_restore_project = saved.restoring, saved.link
   cmds2.has = false
   comp2._deferred_initialize = function() end
   comp2:restore()
   trigger(radiant, 'radiant:game_loaded')
   local r = { restoring_at_load = comp2:is_restoring() }
   if project_alive then
      svc2:destroy_building(id)
      advance(700)
   end
   r.restoring_end, r.button_end = comp2:is_restoring(), cmds2.has
   return r
end
local Lg, La = load_case(false, {}), load_case(true, {})
expect(not Lg.restoring_end and Lg.button_end, 'B fixed: project gone while the game was saved: the pile has its button back at load')
expect(La.restoring_at_load and not La.restoring_end and La.button_end, 'B fixed: project alive at load: watched again; cancelled later: button back')
local Ls = load_case(false, off('restore_pile_release'))
expect(Ls.restoring_end and not Ls.button_end, 'B stock: the load keeps a pile stuck')

-- an older save: a pile restoring without any project link (stuck by this bug before the fix)
local function old_case(another_project)
   world({})
   local svc, buildings = setup_service()
   if another_project then
      buildings[7] = ent({ uri = 'stonehearth:build2:entities:building' })
      svc._sv._self_destruct_buildings[7] = true
   end
   svc._sv._self_destruct_buildings[9] = true          -- a stale id (stock keeps the id of a cancelled project)
   local pile, comp, cmds = make_pile()
   comp._sv._restoring = true
   cmds.has = false
   comp._deferred_initialize = function() end
   comp:restore()
   trigger(radiant, 'radiant:game_loaded')
   return { restoring = comp:is_restoring(), button = cmds.has }
end
local O1, O2 = old_case(false), old_case(true)
expect(not O1.restoring and O1.button, 'B fixed: an old stuck pile, no restore project alive: button back at load')
expect(O2.restoring and not O2.button and has('left as it is'), 'B fixed: an old stuck pile while another restore project is alive: left as it is')

-- stand-downs: a changed building_service.lua; the other mod's fix of the bug in the slot (the other mod went first)
world({ src = { building = '\n' .. SRC.building } })
expect(has('restore_pile_release: NOT applied (BuildingService:restore_terrain_command / TerrainRestoration restore'), 'B: a changed building_service.lua stands the fix down')
local other_chunk = [[
local BS = ...
local inner = BS.restore_terrain_command
BS.restore_terrain_command = function(self, ...) return inner(self, ...) end
]]
world({ other_first = function()
   assert(loadstring(other_chunk, '@aoc/patches/v1344_terrainrestore.lua'))(W.modules['stonehearth.services.server.building.building_service'])
end })
expect(has('restore_pile_release: NOT applied (another mod\'s fix of this bug holds BuildingService:restore_terrain_command'), 'B: the other mod\'s fix in the slot: ours stands down (one fix)')
expect(has('placed_count_nil_uri: applied'), 'A: the other mod\'s fix does not touch A')
local other_inv = [[
local Inv = ...
local inner = Inv.update_placeable_items_placed
Inv.update_placeable_items_placed = function(self, ...) return inner(self, ...) end
]]
world({ other_first = function()
   assert(loadstring(other_inv, '@aoc/patches/v1157_placedcount.lua'))(W.modules['stonehearth.services.server.inventory.inventory'])
end })
expect(has('placed_count_nil_uri: NOT applied (another mod\'s fix of this bug holds'), 'A: the other mod\'s fix in the slot: ours stands down (one fix)')
-- The other mod's global alone (installed after us, as in every real boot: our file applies these at its load) does not stand ours down
world({ other_mod = {} })
expect(has('placed_count_nil_uri: applied') and has('restore_pile_release: applied'), 'the other mod installed (global only): ours applies')

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAILED') os.exit(1) else print('PASS') end

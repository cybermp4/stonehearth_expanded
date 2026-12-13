-- Offline test for five stonehearth_expanded_bugfix guards of the other mod (0.97.9) server items (our notes "Server / ACE items")
-- on the real stock 1.1.0.949 files, loaded under their real names so the span checks see stock code, with radiant's real
-- modules/log.lua (its loggers have no 'warn') and, for the ACE runs, the real ACE 0.9.6.21b monkey patches mixed in as
-- radiant.mixin does (before our required_loaded handler, and after it: ACE patches in hash order on the same event):
--  A. faction_destroyed_listeners  services/server/population/population_faction.lua: a removed population (its destroy
--     ran) still gets an amenity change, an entity-destroyed event and an engagement report that were queued before its
--     removal: stock raises "threat_data" for each; fixed: none, with combat_music_threat on (its replacements guard) and
--     off (the stock functions are wrapped). A live population gets the same threat datastore as stock. ACE (real
--     ace_population_faction.lua): the threat part applies; the engagement part stands down (an ACE twin is needed for
--     games with combat_music_threat off), in either patch order
--  B. desires_tracker_log_warn     services/server/inventory/desires_tracker.lua: taking off more than was requested raises
--     "method 'warn'" in stock; fixed: the same text at warning level in the same logger category; desires and events as
--     stock
--  C. attributes_untyped_entries   components/attributes/attributes_component.lua: an entity whose JSON has a block without
--     type and value: stock's restore raises and never makes its game-loaded listener; fixed: the other attributes are
--     restored exactly as for the same entity without that block; a typed attribute without a value raises as in stock;
--     applied at file load (the restore here runs before required_loaded)
--  D. daily_report_bulletin_pair   data/gm/.../daily_report_script.lua with the real bulletin.lua and
--     bulletin_board_service.lua (ACE runs: ACE's start and bulletin patch): after accept / decline / ok / expiry stock leaves
--     the report and its bulletin holding each other (the bulletin is off the board: never freed); fixed: the report drops
--     its bulletin; every call made and the board are the same as stock's; a report destroyed while its bulletin is still on
--     the board: the bulletin keeps the report and a later click works as in stock
--  E. worldgen_flora_leftovers     services/server/world_generation/landscaper.lua place_flora with the real _place_feature,
--     _place_pattern and _place_dense_items: stock leaves the entities that did not fit alive and unplaced; fixed destroys
--     exactly those, with the same random draws, entities, facings and placements
--  F. all five on by default; off when set false (and "0" / "off"); a changed span: NOT applied with the reason; the other mod
-- Usage: luarun.exe <lua dll> stock_batch4_fixes_test.lua <stock stonehearth dir> <radiant dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutations (each takes out one essential part of one fix; each must FAIL):
--     fdl_threat     faction_destroyed_listeners: the guard of its stock _update_threat_level wrapper
--     fdl_engaged    faction_destroyed_listeners: the guard of its stock _on_combat_started wrapper
--     fdl_ace        faction_destroyed_listeners: the ACE name check (ACE patched after us would drop the wrapper silently)
--     music_threat   combat_music_threat: the guard of its _update_threat_level
--     music_engaged  combat_music_threat: the guard of its engagement handler
--     warn           desires_tracker_log_warn: unrequest_item writes with log:warn again
--     warn_material  desires_tracker_log_warn: unrequest_material writes with log:warn again
--     attr_skip      attributes_untyped_entries: the skip
--     attr_typed     attributes_untyped_entries: a typed attribute without a value is skipped too
--     attr_late      attributes_untyped_entries: applied at required_loaded instead of at file load
--     report_keep    daily_report_bulletin_pair: the report keeps its bulletin
--     report_ace_destroy daily_report_bulletin_pair: reads Report.destroy again (with ACE's class library that is ACE's wrapper: stands down)
--     flora_keep     worldgen_flora_leftovers: the entity that did not fit is not destroyed
local K, RAD, ACE, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILES = {
   pf = 'services/server/population/population_faction.lua',
   desires = 'services/server/inventory/desires_tracker.lua',
   attrs = 'components/attributes/attributes_component.lua',
   report = 'data/gm/campaigns/game_events/arcs/trigger/game_events/encounters/daily_report_script.lua',
   bulletin = 'services/server/bulletin_board/bulletin.lua',
   board = 'services/server/bulletin_board/bulletin_board_service.lua',
   landscaper = 'services/server/world_generation/landscaper.lua',
}
local MODULE = {   -- the names the game and ACE require them by
   pf = 'stonehearth.services.server.population.population_faction',
   desires = 'stonehearth.services.server.inventory.desires_tracker',
   attrs = 'stonehearth.components.attributes.attributes_component',
   report = 'stonehearth.data.gm.campaigns.game_events.arcs.trigger.game_events.encounters.daily_report_script',
   bulletin = 'stonehearth.services.server.bulletin_board.bulletin',
   board = 'stonehearth.services.server.bulletin_board.bulletin_board_service',
   landscaper = 'stonehearth.services.server.world_generation.landscaper',
}
local ACE_FILES = { pf = 'monkey_patches/ace_population_faction.lua', report = 'monkey_patches/ace_daily_report_script.lua',
                    bulletin = 'monkey_patches/ace_bulletin.lua', attrs = 'monkey_patches/ace_attributes_component.lua' }
local SRC, ACE_SRC = {}, {}
for k, p in pairs(FILES) do SRC[k] = read(K .. '/' .. p) end
for k, p in pairs(ACE_FILES) do ACE_SRC[k] = read(ACE .. '/' .. p) end
local LOG_SRC = read(RAD .. '/modules/log.lua')
-- ACE games run every stock file's class() on ACE's own class library: ACE's manifest replaces radiant/lib/unclasslib.lua.
-- It keeps a class's destroy as __user_destroy and answers Class.destroy with its common wrapper (unclasslib.lua:83-89,
-- 285-295). The ACE runs below load the stock files with it (beta 3: the beta 2 test used a plain class() there too and
-- missed that daily_report_bulletin_pair stood down in every ACE game).
local ACE_CLASSLIB_SRC = read(ACE .. '/radiant/lib/unclasslib.lua')
local function ace_class_library()
   local env = setmetatable({}, { __index = _G })
   local chunk = assert(loadstring(ACE_CLASSLIB_SRC, '@stonehearth_ace/radiant/lib/unclasslib.lua'))
   setfenv(chunk, env)
   chunk()
   return assert(env.class, 'ACE unclasslib defines no class()')
end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, true), 'mutation is not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local GUARD_FDL = 'if self._sv.threat_data == nil then                              -- destroyed (population_faction.lua:243-246)\n'
if MUTATION == 'fdl_threat' then mutate(GUARD_FDL .. "            gone(self, 'threat'", "if false then\n            gone(self, 'threat'")
elseif MUTATION == 'fdl_engaged' then mutate(GUARD_FDL .. "            gone(self, 'engaged'", "if false then\n            gone(self, 'engaged'")
elseif MUTATION == 'fdl_ace' then mutate("if rawget(_G, 'stonehearth_ace') ~= nil then          -- (ACE's patching", "if false then          -- (ACE's patching")
elseif MUTATION == 'music_threat' then mutate('if self._sv.threat_data == nil then   -- a removed population: its datastore is gone', 'if false then   --')
elseif MUTATION == 'music_engaged' then mutate("if self._sv.threat_data == nil then   -- a removed population: stock's / ACE's handler", 'if false then   --')
elseif MUTATION == 'warn' then mutate("desires_log:warning('Tried to unrequest item", "desires_log:warn('Tried to unrequest item")
elseif MUTATION == 'warn_material' then mutate("desires_log:warning('Tried to unrequest material", "desires_log:warn('Tried to unrequest material")
elseif MUTATION == 'attr_skip' then mutate("if type(data) == 'table' and data.type == nil and data.value == nil then", 'if false then')
elseif MUTATION == 'attr_typed' then mutate("if type(data) == 'table' and data.type == nil and data.value == nil then", "if type(data) == 'table' and data.value == nil then")
elseif MUTATION == 'attr_late' then
   mutate('do\n   local ok, why = pcall(fix_attributes_untyped_entries)\n   ATTRIBUTES_FIX.result = (not ok and (\'error: \' .. tostring(why))) or why\nend',
          'radiant.events.listen(radiant, \'radiant:required_loaded\', function()\n   local ok, why = pcall(fix_attributes_untyped_entries)\n   ATTRIBUTES_FIX.result = (not ok and (\'error: \' .. tostring(why))) or why\nend)')
elseif MUTATION == 'report_keep' then mutate('sv.immigration_bulletin = nil                                    -- [stonehearth_expanded]', '-- (mutated)')
elseif MUTATION == 'report_ace_destroy' then mutate("local stock_destroy = rawget(R, '__user_destroy') or R.destroy", 'local stock_destroy = R.destroy')
elseif MUTATION == 'flora_keep' then mutate('radiant.entities.destroy_entity(entity)                      -- [stonehearth_expanded]', '-- (mutated)')
elseif MUTATION then error('unknown mutation ' .. tostring(MUTATION)) end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) end end

-- radiant-style class(): instances look methods up in the class table; calling the class runs __init
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...)
      local o = setmetatable({}, cls)
      if cls.__init then cls.__init(o, ...) end
      return o
   end })
end
local function mixin(into, from)   -- radiant.mixin as ACE's monkey patching uses it
   for k, v in pairs(from) do if k ~= '__index' then into[k] = v end end
end
local function deep_copy(t)
   if type(t) ~= 'table' then return t end
   local c = {}
   for k, v in pairs(t) do c[k] = deep_copy(v) end
   return c
end
local function dump(v)   -- a stable text of a value (tables sorted by key)
   if type(v) ~= 'table' then return tostring(v) end
   local keys = {}
   for k in pairs(v) do keys[#keys + 1] = k end
   table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
   local parts = {}
   for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. '=' .. dump(v[k]) end
   return '{' .. table.concat(parts, ',') .. '}'
end

-- radiant.events: listen(obj, event, fn) or (obj, event, self, method); trigger (sync); trigger_async (queued); flush
-- delivers the queue as the engine does: an error in one listener is logged (here: collected) and the others still run
local function events()
   local E = { lists = {}, queue = {}, errors = {}, UNLISTEN = {} }
   local function key(obj, ev) return tostring(obj) .. '|' .. ev end
   function E.listen(obj, ev, a, b)
      local fn = b and function(...) return b(a, ...) end or a
      local l = { fn = fn, alive = true }
      function l:destroy() self.alive = false end
      local k = key(obj, ev)
      E.lists[k] = E.lists[k] or {}
      table.insert(E.lists[k], l)
      return l
   end
   function E.listen_once(obj, ev, a, b)
      local l
      l = E.listen(obj, ev, function(...)
            l.alive = false
            if b then return b(a, ...) end
            return a(...)
         end)
      return l
   end
   function E.trigger(obj, ev, args)
      for _, l in ipairs({ unpack(E.lists[key(obj, ev)] or {}) }) do
         if l.alive and l.fn(args) == E.UNLISTEN then l.alive = false end
      end
   end
   function E.trigger_async(obj, ev, args) E.queue[#E.queue + 1] = { obj, ev, args } end
   function E.flush()
      while #E.queue > 0 do
         local q = table.remove(E.queue, 1)
         for _, l in ipairs({ unpack(E.lists[key(q[1], q[2])] or {}) }) do
            if l.alive then
               local ok, r = pcall(l.fn, q[3])
               if not ok then E.errors[#E.errors + 1] = tostring(r) elseif r == E.UNLISTEN then l.alive = false end
            end
         end
      end
   end
   function E.count(obj, ev)
      local n = 0
      for _, l in ipairs(E.lists[key(obj, ev)] or {}) do if l.alive then n = n + 1 end end
      return n
   end
   return E
end
local function number_map()
   local m = { items = {} }
   function m:each() return pairs(self.items) end
   function m:contains(id) return self.items[id] ~= nil end
   function m:remove(id) self.items[id] = nil end
   function m:add(id, v) self.items[id] = v end
   function m:clear() self.items = {} end
   function m:get_size() local n = 0 for _ in pairs(self.items) do n = n + 1 end return n end
   function m:remove_nil_values() end
   return m
end
local function datastore(data)
   local ds = { data = data or {}, destroyed = false }
   function ds:get_data() return self.data end
   function ds:set_data(d) self.data = d end
   function ds:mark_changed() end
   function ds:destroy() self.destroyed = true end
   return ds
end
local function saved() return { mark_changed = function() end, get_controller_name = function() return 'stonehearth:attributes' end } end

local CONSTANTS = { attributes = { defaults = {} } }
local HOSTILE = { goblins = true }
local W
local function world(opts)
   opts = opts or {}
   W = { log = {}, host = {}, config = opts.config or {}, modules = {}, calls = {}, entities = {}, next_id = 100, ace = opts.ace }
   W.E = events()
   _G.stonehearth_expanded_bugfix, _G.aoc, _G.stonehearth_ace = nil, opts.other_mod, opts.ace and {} or nil
   _G.Bulletin, _G.BulletinBoardService, _G.get_tree_name = nil, nil, nil
   _G.class = opts.ace and ace_class_library() or class                    -- (ACE games: ACE's class library, see above)
   _G.__get_current_module_name = function() return 'stonehearth' end      -- (our file is baked into stonehearth.smod)
   _G._host = {
      log = function(_, cat, level, text)
         W.host[#W.host + 1] = { cat = cat, level = level, text = text }
         if cat == 'stonehearth_expanded_bugfix' then W.log[#W.log + 1] = text end
      end,
      get_log_level = function() return 5 end,                             -- INFO: always, error, warning, info written
   }
   _G._radiant = {
      csg = { Point2 = function(x, y) return { x = x, y = y } end, Point3 = function(x, y, z) return { x = x, y = y, z = z } end,
              Cube3 = function() return {} end, Region3 = function() return {} end },
      math = { get_default_rng = function() return { get_int = function(_, a) return a end, get_real = function(_, a) return a end } end },
      sim = { alloc_number_map = number_map },
   }
   local Log = assert(loadstring(LOG_SRC, '@radiant/modules/log.lua'))()
   _G.radiant = {
      class = class,
      log = Log,
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      get_realtime = function() return 0 end,
      events = { listen = W.E.listen, listen_once = W.E.listen_once, trigger = function(obj, ev, args)
                    W.calls[#W.calls + 1] = 'event ' .. ev
                    return W.E.trigger(obj, ev, args)
                 end, trigger_async = W.E.trigger_async, UNLISTEN = W.E.UNLISTEN },
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.modules[p] end },
      resources = { get_mod_list = function() return opts.ace and { 'stonehearth', 'stonehearth_ace' } or { 'stonehearth' } end,
                    load_manifest = function(name) return { info = { namespace = name } } end,
                    load_json = function() return { groups = {}, traits = {} } end },
      lib = { Destructor = function(fn) return { destroy = fn } end },
      create_datastore = function(d) return datastore(d) end,
      is_almost_controller = function() return true end,
      check = { is_string = function() end, is_entity = function() end },
      gamestate = { now = function() return 0 end },
      size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
      empty = function(t) return next(t) == nil end,
      bind = function(obj, name) return function(...) return obj[name](obj, ...) end end,
      create_controller = function(name, ...) return W.create_controller(name, ...) end,
      entities = {
         get_player_id = function(e) return e.player end,
         get_attribute = function(e, name, default) if name == 'menace' and e.menace then return e.menace end return default end,
         get_entity = function(id) return W.entities[id] end,
         get_json = function(comp) return comp._entity._json end,
         create_entity = function(uri) return W.create_entity(uri) end,
         destroy_entity = function(e) if e and e:is_valid() then W.calls[#W.calls + 1] = 'destroy ' .. e.id; e.valid = false; e.destroyed = true end end,
      },
      terrain = {
         get_point_on_terrain = function(p) return p end,
         is_standable = function(e, p) return W.standable(e, p) end,
         place_entity = function(e, p) W.calls[#W.calls + 1] = string.format('place %s at %s,%s,%s', tostring(e.id), tostring(p.x), tostring(p.y), tostring(p.z)); e.placed = p end,
         get_terrain_component = function() return { get_bounds = function() return { max = { y = 50 } } end } end,
         find_placement_point = function(p) return p, true end,
      },
   }
   W.population = { get_population = function(_, pid) return W.pops and W.pops[pid] end, get_population_size = function() return 5 end }
   _G.stonehearth = {
      constants = { immigration_requirements = { food = 'num_citizens * 10', net_worth = 'num_citizens * 100' } },
      population = W.population,
      player = { are_player_ids_hostile = function(_, a, b) return a ~= b and (HOSTILE[a] or HOSTILE[b]) or false end,
                 get_default_base_job = function() return 'stonehearth:jobs:worker' end, is_player_npc = function() return false end },
      combat = { is_in_combat = function(_, e) return e.target ~= nil end },
      catalog = { get_material_object = function(_, m) return { get_id = function() return 'material:' .. tostring(m) end } end },
      calendar = {
         set_persistent_timer = function(_, name, d, fn)
            local t = { name = name, fn = fn, alive = true }
            function t:destroy() if self.alive then W.calls[#W.calls + 1] = 'timer destroyed' end; self.alive = false end
            function t:bind(f) self.fn = f end
            W.calls[#W.calls + 1] = 'timer ' .. name
            W.timers = W.timers or {}
            W.timers[#W.timers + 1] = t
            return t
         end,
         get_time_and_date = function() return {} end,
      },
      town = { get_town = function() return { get_town_name = function() return 'Brightwood' end, get_landing_location = function() return { x = 0, y = 0, z = 0 } end } end },
   }
   W.AttributeModifier = class()
   function W.AttributeModifier:__init(comp, name) self._add = nil end
   function W.AttributeModifier:_set_private(p) self._private = p end
   function W.AttributeModifier:_set_add_by(v) self._add = v end
   function W.AttributeModifier:get_private() return self._private end
   function W.AttributeModifier:get_multiply_by() return nil end
   function W.AttributeModifier:get_add_by() return self._add end
   function W.AttributeModifier:get_min() return nil end
   function W.AttributeModifier:get_max() return nil end
   W.gml = { destroy_node = function(node, parent) W.calls[#W.calls + 1] = 'destroy_node ' .. tostring(node.name); if node.script then node.script:destroy() end end }
   W.PerturbationGrid = class()                      -- (only _place_dense_items makes one)
   function W.PerturbationGrid:__init(w, h, spacing, rng) self.w, self.h, self.spacing, self.rng = w, h, spacing, rng end
   function W.PerturbationGrid:get_dimensions() return math.floor(self.w / self.spacing), math.floor(self.h / self.spacing) end
   function W.PerturbationGrid:get_perturbed_coordinates(i, j, r) return (i - 1) * self.spacing + 1 + self.rng:get_int(0, r), (j - 1) * self.spacing + 1 + self.rng:get_int(0, r) end
   function W.PerturbationGrid:get_unperturbed_coordinates(i, j) return (i - 1) * self.spacing + 1, (j - 1) * self.spacing + 1 end
   _G.require = function(name)
      if name == 'constants' then return CONSTANTS end
      if name == 'lib.math.integer_gaussian_random' or name == 'stonehearth.lib.math.integer_gaussian_random' then
         return function() return { get_int = function(_, a) return a end } end
      end
      if name == 'components.attributes.attribute_modifier' then return W.AttributeModifier end
      if name == 'lib.game_master.game_master_lib' then return W.gml end
      if name == 'services.server.world_generation.perturbation_grid' then return W.PerturbationGrid end
      if W.modules[name] then return W.modules[name] end
      if name:find('^services%.server%.world_generation%.') or name:find('^lib%.math%.') or name:find('^lib%.algorithms%.') then
         return {}                                     -- (the landscaper's other modules: place_flora does not use them)
      end
      error('unexpected require ' .. tostring(name))
   end
   for key, file in pairs(FILES) do
      local src = opts.src and opts.src[key] or SRC[key]
      W.modules[MODULE[key]] = assert(loadstring(src, '@stonehearth/' .. file))()
   end
   W.PF, W.DT, W.AC, W.Report = W.modules[MODULE.pf], W.modules[MODULE.desires], W.modules[MODULE.attrs], W.modules[MODULE.report]
   W.Bulletin, W.Board, W.LS = W.modules[MODULE.bulletin], W.modules[MODULE.board], W.modules[MODULE.landscaper]
   local function ace_patch()
      for key, file in pairs(ACE_FILES) do
         mixin(W.modules[MODULE[key]], assert(loadstring(ACE_SRC[key], '@stonehearth_ace/' .. file))())
      end
   end
   if opts.ace and opts.ace ~= 'after' then ace_patch() end
   if opts.patch_pf then opts.patch_pf(W.PF) end
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   if opts.before_required then opts.before_required() end                -- (the save's restore runs before this point)
   W.E.trigger(radiant, 'radiant:required_loaded')
   if opts.ace == 'after' then ace_patch() end
   W.calls = {}
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function entity(uri, player, opts)
   opts = opts or {}
   W.next_id = W.next_id + 1
   local e = { id = W.next_id, uri = uri, player = player, ai = opts.ai, roles = opts.roles, job = opts.job, menace = opts.menace, valid = true }
   function e:is_valid() return self.valid end
   function e:get_id() return self.id end
   function e:get_uri() return self.uri end
   function e:get_component(name)
      if name == 'stonehearth:ai' then return self.ai and {} or nil end
      if name == 'stonehearth:job' and self.roles then
         local roles, job = self.roles, self.job
         return { has_role = function(_, r) return roles[r] end, get_job_uri = function() return job end }
      end
      return nil
   end
   W.entities[e.id] = e
   return e
end

-- A. faction_destroyed_listeners --------------------------------------------------------------------------------------------
local ENGAGED = 'stonehearth:population:engaged_in_combat'
local OFF_FDL = { ['mods.stonehearth_expanded_bugfix.faction_destroyed_listeners'] = false }
local OFF_MUSIC = { ['mods.stonehearth_expanded_bugfix.combat_music_threat'] = false }
local OFF_BOTH = { ['mods.stonehearth_expanded_bugfix.faction_destroyed_listeners'] = false, ['mods.stonehearth_expanded_bugfix.combat_music_threat'] = false }
local function faction(pid)
   local pop = setmetatable({ __saved_variables = saved() }, W.PF)
   pop._sv = {}
   pop:initialize()
   pop._sv.player_id, pop._sv.is_npc = pid, false                        -- create() without its parties
   pop._sv.citizens = number_map()
   pop._sv.threat_data = radiant.create_datastore({ threat_level = 0, in_combat = false })
   if W.ace then pop:_ace_old_activate() else pop:activate() end         -- stock activate (ACE's calls it first)
   return pop
end
local function soldier() return entity('stonehearth:monsters:goblins:goblin', 'goblins', { ai = true, job = 'stonehearth:jobs:npc:footman', roles = { combat = true }, menace = 50 }) end
-- a removed population: a goblin in its global vision (seen by a spotter that is not in its citizen map, so its destroy
-- leaves the entry), an event of `path` queued before the removal, then destroy, then the event queue
local function removed(config, path, ace)
   world({ config = config, ace = ace })
   local pop = faction('player_2')
   local g = soldier()
   pop:_on_seen_by(1, g:get_id(), g)
   W.E.flush()
   if path == 'amenity' then W.E.trigger_async(pop, 'stonehearth:amenity_changed', { other_player = 'player_1' })
   elseif path == 'engaged' then W.E.trigger_async(pop, ENGAGED, { entity = g, entity_id = g:get_id() })
   end
   pop:destroy()
   if path == 'destroyed' then W.E.trigger_async(stonehearth.population, 'stonehearth:population:entity_destroyed', { entity_id = g:get_id() }) end
   W.E.errors = {}
   W.E.flush()
   local fdl, music = rawget(stonehearth_expanded_bugfix, '_faction_destroyed_listeners'), rawget(stonehearth_expanded_bugfix, '_music_counts')
   return { errors = #W.E.errors, err = W.E.errors[1] or '', fdl = fdl and (fdl.threat + fdl.engaged) or 0, music = music and music.gone or 0 }
end
local PATHS = { 'amenity', 'destroyed', 'engaged' }
for _, path in ipairs(PATHS) do
   local s = removed(OFF_BOTH, path)
   expect(s.errors == 1 and s.err:find('threat_data', 1, true), 'A stock: ' .. path .. ' on a removed population raises (' .. s.err .. ')')
   local d = removed({}, path)
   expect(d.errors == 0 and d.music == 1 and d.fdl == 0, string.format('A default: %s: no error, combat_music_threat\'s guard (%d errors %s, music %d, fdl %d)', path, d.errors, d.err, d.music, d.fdl))
   local f = removed(OFF_MUSIC, path)
   expect(f.errors == 0 and f.fdl == 1, string.format('A without combat_music_threat: %s: no error, our stock wrapper (%d errors %s, fdl %d)', path, f.errors, f.err, f.fdl))
   local m = removed(OFF_FDL, path)
   expect(m.errors == 0 and m.music == 1, string.format('A faction_destroyed_listeners off, combat_music_threat on: %s: its own guard (%d errors %s)', path, m.errors, m.err))
   for _, order in ipairs({ 'before', 'after' }) do
      local a = removed(OFF_MUSIC, path, order)
      if path == 'engaged' then
         expect(a.errors == 1 and a.err:find('threat_data', 1, true), 'A ACE (' .. order .. ') without combat_music_threat: ACE\'s _on_combat_started is not guarded here (ACE twin): ' .. a.err)
      else
         expect(a.errors == 0 and a.fdl == 1, string.format('A ACE (%s) without combat_music_threat: %s guarded (%d errors %s)', order, path, a.errors, a.err))
      end
      local ad = removed({}, path, order)
      expect(ad.errors == 0, string.format('A ACE (%s), default: %s: no error (%s)', order, path, ad.err))
   end
end
world({ config = OFF_MUSIC, ace = 'after' })
expect(has('faction_destroyed_listeners: on (threat update: stock function guarded; engagement report: not guarded here: ACE is loaded'), 'A ACE: the log names the part left to ACE')
world({})
expect(has('faction_destroyed_listeners: applied') and has('combat_music_threat\'s replacement, guarded there'), 'A default: applied, threat update guarded by combat_music_threat')
-- live population: the threat datastore after each step, as stock
local function live(config, ace)
   world({ config = config, ace = ace })
   local pop = faction('player_1')
   local g = soldier()
   local out = {}
   local function snap(tag) local d = pop._sv.threat_data:get_data(); out[#out + 1] = string.format('%s=%.2f/%s', tag, d.threat_level, tostring(d.in_combat)) end
   pop:_on_seen_by(1, g:get_id(), g); W.E.flush(); snap('seen')
   W.E.trigger_async(pop, ENGAGED, { entity = g, entity_id = g:get_id() }); W.E.flush(); snap('engaged')
   W.E.trigger_async(pop, 'stonehearth:amenity_changed', {}); W.E.flush(); snap('amenity')
   pop:_on_seen_by(1, g:get_id(), g); W.E.flush(); snap('seen2')
   W.E.trigger_async(pop, ENGAGED, { entity = g, entity_id = g:get_id() }); W.E.flush(); snap('engaged2')
   W.E.trigger_async(stonehearth.population, 'stonehearth:population:entity_destroyed', { entity_id = g:get_id() }); W.E.flush(); snap('destroyed')
   return table.concat(out, ' ') .. ' errors=' .. #W.E.errors
end
local l_stock, l_fdl = live(OFF_BOTH), live(OFF_MUSIC)
expect(l_stock == l_fdl and l_stock:find('engaged=50.00/true', 1, true) and l_stock:find('destroyed=0.00/false', 1, true),
       'A live: the same threat datastore as stock: ' .. l_fdl .. ' / ' .. l_stock)
expect(live(OFF_FDL) == live({}), 'A live with combat_music_threat: the same with and without faction_destroyed_listeners')
expect(live(OFF_BOTH, 'before') == live(OFF_MUSIC, 'before'), 'A live, ACE: the same as ACE\'s')
-- a changed _on_combat_started only: the threat part applies, the engagement part is left
world({ config = OFF_MUSIC, patch_pf = function(PF)
   PF._on_combat_started = assert(loadstring('return function(self, evt) end', '@stonehearth/' .. FILES.pf))()
end })
expect(has('faction_destroyed_listeners: on (threat update: stock function guarded; engagement report: not guarded here: PopulationFaction:_on_combat_started is not the stock one'),
       'A: a changed _on_combat_started is left alone, the threat part applies')

-- B. desires_tracker_log_warn -------------------------------------------------------------------------------------------------
local function desires(config)
   world({ config = config })
   local trackers = {}
   local inv = { get_item_tracker = function(_, name) trackers[name] = trackers[name] or {}; return trackers[name] end }
   local d = W.DT(inv)
   local steps = {}
   local function step(tag, fn, ...)
      local ok, err = pcall(fn, ...)
      steps[#steps + 1] = tag .. (ok and ':ok' or (':error ' .. tostring(err)))
   end
   local dtor = d:request_item('stonehearth:food:berries', 2)
   step('take 1', d.unrequest_item, d, 'stonehearth:food:berries', 1)
   step('destructor (2 of 1)', dtor.destroy)                             -- more than is left: the warning path
   step('take last', d.unrequest_item, d, 'stonehearth:food:berries')
   step('none requested', d.unrequest_item, d, 'stonehearth:food:cheese')
   d:request_material('wood resource', 1)
   step('material', d.unrequest_material, d, 'wood resource', 1)
   step('material again', d.unrequest_material, d, 'wood resource', 1)
   local warnings = {}
   for _, h in ipairs(W.host) do
      if h.cat == 'stonehearth.town_desires' then warnings[#warnings + 1] = h.level .. ' ' .. h.text end
   end
   return { steps = steps, desires = dump({ d._item_desires, d._material_desires }), calls = table.concat(W.calls, ';'),
            warnings = table.concat(warnings, ' | '), n = rawget(stonehearth_expanded_bugfix, '_desires_tracker_log_warn') }
end
local ds, df = desires({ ['mods.stonehearth_expanded_bugfix.desires_tracker_log_warn'] = false }), desires({})
local WARN_ERR = "attempt to call method 'warn' (a nil value)"
expect(ds.steps[2]:find(WARN_ERR, 1, true) and ds.steps[4]:find(WARN_ERR, 1, true) and ds.steps[6]:find(WARN_ERR, 1, true),
       'B stock: unrequesting more than requested raises: ' .. table.concat(ds.steps, ', '))
local all_ok = true
for _, s in ipairs(df.steps) do if not s:find(':ok$') then all_ok = false end end
expect(all_ok, 'B fixed: no errors: ' .. table.concat(df.steps, ', '))
expect(ds.desires == df.desires and ds.calls == df.calls, 'B fixed: the same desires and events as stock: ' .. df.desires .. ' / ' .. ds.desires .. '; ' .. df.calls .. ' / ' .. ds.calls)
local WANT = '3 Tried to unrequest item stonehearth:food:berries even though none are requested. | 3 Tried to unrequest item stonehearth:food:cheese even though none are requested. | 3 Tried to unrequest material wood resource even though none are requested.'
expect(df.warnings == WANT, 'B fixed: the stock text at warning level, logger stonehearth.town_desires: ' .. df.warnings)
expect(ds.warnings == '', 'B stock: nothing written (the call fails first): ' .. ds.warnings)
expect(df.n and df.n.item == 2 and df.n.material == 1 and has('desires_tracker_log_warn: patched code is running'), 'B fixed: counted and logged')

-- C. attributes_untyped_entries -----------------------------------------------------------------------------------------------
local JSON = {
   muscle = { type = 'basic', value = 3 },
   menace = { type = 'basic', value = 5 },
   speed = { type = 'random_range', base = 50, max = 70 },
   max_health = { type = 'derived', equation = 'muscle * 10' },
   health = { type = 'variable', equation = 'max_health' },
   modded_block = { flavour = 'spicy', note = 'a mod\'s settings block, not an attribute' },   -- no type, no value
}
local function without(t, k) local c = deep_copy(t); c[k] = nil; return c end
local function attrs_entity(json)
   W.next_id = W.next_id + 1
   local e = { id = W.next_id, _json = json }
   function e:remove_component() end
   return e
end
local function attr_comp(json, sv)
   local c = setmetatable({ _entity = attrs_entity(json), __saved_variables = saved() }, W.AC)
   c._sv = {}
   c:initialize()
   if sv then c._sv = deep_copy(sv) end
   return c
end
local function save_of(json)   -- a component made from json, as it is saved
   local c = attr_comp(json)
   c:create()
   return deep_copy(c._sv)
end
-- the restore of a saved entity (json changed: menace's version bumped, so it is updated on load); the game-loaded
-- event then ends the restore
local function restore(json, sv)
   local new_json = deep_copy(json)
   if new_json.menace then new_json.menace.version = 2; new_json.menace.value = 7 end
   local c = attr_comp(new_json, sv)
   local ok, err = pcall(c.restore, c)
   local listener = rawget(c, '_game_loaded_listener') ~= nil
   W.E.trigger(radiant, 'radiant:game_loaded')
   local data = deep_copy(c._sv._attribute_data)
   data.modded_block = nil
   return { ok = ok, err = tostring(err), listener = listener, restoring = c._restoring, data = dump(data), comp = c }
end
local function attributes(config)
   local r = {}
   world({ config = config, before_required = function()
      r.full = restore(JSON, save_of(JSON))
      r.plain = restore(without(JSON, 'modded_block'), save_of(without(JSON, 'modded_block')))
      local typed = { menace = { type = 'basic', value = 5 }, broken = { type = 'basic' } }   -- typed, no value
      r.typed = restore(typed, save_of(typed))
   end })
   if r.full.ok then
      local mod_ok, mod_err = pcall(r.full.comp.modify_attribute, r.full.comp, 'modded_block', { add = 1 })
      r.modify = mod_ok and 'ok' or tostring(mod_err)
   end
   r.n = rawget(stonehearth_expanded_bugfix, '_attributes_untyped_entries')
   return r
end
local as, af = attributes({ ['mods.stonehearth_expanded_bugfix.attributes_untyped_entries'] = false }), attributes({})
expect(not as.full.ok and as.full.err:find('arithmetic', 1, true) and not as.full.listener and as.full.restoring == true,
       'C stock: the restore raises, no game-loaded listener, _restoring stays on: ' .. as.full.err)
expect(af.full.ok and af.full.listener and af.full.restoring == false, 'C fixed: restored, listener made, _restoring ended (' .. af.full.err .. ')')
expect(af.full.data == af.plain.data and af.plain.data == as.plain.data, 'C fixed: the other attributes exactly as without the block: ' .. af.full.data .. ' / ' .. as.plain.data)
expect(af.modify == 'ok', 'C fixed: modify_attribute on the block no longer raises: ' .. tostring(af.modify))
expect(not as.typed.ok and not af.typed.ok and as.typed.err == af.typed.err, 'C: a typed attribute without a value raises as in stock: ' .. af.typed.err .. ' / ' .. as.typed.err)
expect(af.n and af.n.skipped >= 1 and has('attributes_untyped_entries: patched code is running') and has('attributes_untyped_entries: applied at load'),
       'C fixed: applied at load, skipped and logged')

-- D. daily_report_bulletin_pair ------------------------------------------------------------------------------------------------
local function make_board()
   local data = {}
   local board = setmetatable({ __saved_variables = { get_data = function() return data end, mark_changed = function() end } }, W.Board)
   board:initialize()
   return board
end
local function controller(cls, ...)
   local o = setmetatable({ _sv = {}, __saved_variables = { mark_changed = function() end } }, cls)
   if o.initialize then o:initialize() end
   if o.create then o:create(...) end
   return o
end
-- flow: accept (immigrant placed), decline, ok (failed report), expire (timer), tree (the encounter is destroyed while the
-- bulletin is up, then the player clicks decline on it)
local function report(config, flow, ace)
   world({ config = config, ace = ace })
   local board = make_board()
   stonehearth.bulletin_board = board
   local searcher
   W.create_controller = function(name, ...)
      if name == 'stonehearth:bulletin' then return controller(W.Bulletin, ...) end
      W.calls[#W.calls + 1] = 'controller ' .. name
      local args = { ... }
      searcher = { cb = args[3], destroy = function() W.calls[#W.calls + 1] = 'searcher destroyed' end }
      return searcher
   end
   local citizen = { id = 'citizen' }
   function citizen:add_component() return { promote_to = function() W.calls[#W.calls + 1] = 'promote'; return self end } end
   function citizen:get_component() return { get_task_group = function() return { create_task = function() return { once = function(t) return { start = function() W.calls[#W.calls + 1] = 'task started' end } end } end } end } end
   W.pops = { player_1 = { create_new_citizen = function() W.calls[#W.calls + 1] = 'citizen created'; return citizen end,
                           show_notification_for_citizen = function(_, c, title) W.calls[#W.calls + 1] = 'notified ' .. tostring(title) end } }
   local enc = { name = 'daily_report_encounter' }
   local r = controller(W.Report)
   enc.script = r                                                     -- (Encounter:destroy calls script:destroy, encounter.lua:60-69)
   rawset(r, '_compose_town_report', function() return { town_name = 'Brightwood' }, flow ~= 'ok' end)
   r:start({ player_id = 'player_1', encounter = enc, parent_node = { name = 'arc' } },
           { update_title = 'report', conclusion_positive = 'yes', conclusion_negative = 'no', expiration_timeout = '1h', success_title = 'joined' })
   local b = r._sv.immigration_bulletin
   local id = b:get_id()
   local function click(key)                                          -- the dialog: call_obj(callback_instance, method), then handled
      local inst = b._sv.callback_instance
      inst[b:get_data()[key]](inst)
      board:remove_bulletin(id)
   end
   if flow == 'accept' then
      click('accepted_callback')
      searcher.cb('set_location', { x = 1, y = 2, z = 3 })
   elseif flow == 'decline' then click('declined_callback')
   elseif flow == 'ok' then click('ok_callback')
   elseif flow == 'expire' then W.timers[#W.timers].fn()
   elseif flow == 'tree' then
      r:destroy()                                                      -- the encounter tree is destroyed meanwhile
      W.calls[#W.calls + 1] = 'on board ' .. tostring(board:get_bulletin(id) ~= nil) .. ', callback instance kept ' .. tostring(b._sv.callback_instance == r)
      click('declined_callback')
   end
   return { held = r._sv.immigration_bulletin == b and b._sv.callback_instance == r, report_keeps = r._sv.immigration_bulletin ~= nil,
            bulletin_keeps = b._sv.callback_instance == r, on_board = board:get_bulletin(id) ~= nil, calls = table.concat(W.calls, '; '),
            n = rawget(stonehearth_expanded_bugfix, '_daily_report_bulletin_pair'), type = b._sv.type }
end
for _, ace in ipairs({ false, 'before', 'after' }) do
   for _, flow in ipairs({ 'accept', 'decline', 'ok', 'expire', 'tree' }) do
      local tag = 'D ' .. flow .. (ace and (' ACE ' .. ace) or '')
      local s = report({ ['mods.stonehearth_expanded_bugfix.daily_report_bulletin_pair'] = false }, flow, ace)
      local f = report({}, flow, ace)
      expect(s.held and not s.on_board, tag .. ': stock keeps the report and its bulletin holding each other, off the board')
      expect(not f.report_keeps and f.bulletin_keeps and not f.on_board and not f.held, tag .. ': fixed: the report dropped its bulletin (the bulletin untouched)')
      expect(f.calls == s.calls, tag .. ': the same calls as stock:\n   ' .. f.calls .. '\n   ' .. s.calls)
      expect(f.n and f.n.dropped == 1, tag .. ': dropped once (the second destroy finds nothing)')
      if ace then expect(f.type == 'new_citizen', tag .. ': ACE\'s start ran') end
   end
end
local t = report({}, 'tree')
expect(t.calls:find('on board true, callback instance kept true', 1, true), 'D tree: while on the board the bulletin keeps the report (a click still works): ' .. t.calls)
expect(has('daily_report_bulletin_pair: patched code is running'), 'D: logged')

-- E. worldgen_flora_leftovers ----------------------------------------------------------------------------------------------------
local FEATURES = {
   { 'stonehearth:trees:oak:large', 'stonehearth:plants:berry_bush', nil, 'stonehearth:boulder:small' },
   { 'stonehearth:plants:silkweed', 'stonehearth:trees:oak:large', 'stonehearth:plants:berry_bush', 'stonehearth:plants:silkweed' },
}
local PLACEMENT = {
   ['stonehearth:trees:oak:large'] = { placement_type = 'single', parameters = { exclusion_radius = 1, ground_radius = 0 } },
   ['stonehearth:boulder:small'] = { placement_type = 'single', parameters = { exclusion_radius = 0, ground_radius = 0 } },
   ['stonehearth:plants:berry_bush'] = { placement_type = 'pattern', parameters = { min_rows = 2, max_rows = 3, min_cols = 2, max_cols = 3, item_spacing = 2, item_density = 0.8 } },
   ['stonehearth:plants:silkweed'] = { placement_type = 'dense', parameters = { grid_multiple = 2, exclusion_radius = 1, item_density = 0.7 } },
}
local function flora(config)
   world({ config = config })
   local draws, seed = {}, 12345
   local function nextv() seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648 end
   local rng = {}
   function rng:get_int(a, b) local v = a + math.floor(nextv() * (b - a + 1)); draws[#draws + 1] = v; return v end
   function rng:get_real(a, b) local v = a + nextv() * (b - a); draws[#draws + 1] = string.format('%.5f', v); return v end
   local made = {}
   W.create_entity = function(uri)
      W.next_id = W.next_id + 1
      local e = { id = W.next_id, uri = uri, valid = true }
      function e:is_valid() return self.valid end
      function e:add_component(name) assert(name == 'mob'); return { turn_to = function(_, deg) e.facing = deg end } end
      made[#made + 1] = e
      return e
   end
   W.standable = function(e, p) return (p.x * 7 + p.z * 3 + e.id) % 4 ~= 0 end   -- some spots do not fit
   local ls = setmetatable({}, W.LS)
   ls._rng = rng
   ls._biome = { get_terrain_type = function() return 'plains' end }
   ls._placement_table = PLACEMENT
   ls._perturbation_grid = { grid_spacing = 8,
      get_unperturbed_coordinates = function(_, i, j) return (i - 1) * 8 + 4, (j - 1) * 8 + 4 end,
      get_perturbed_coordinates = function(_, i, j, r) return (i - 1) * 8 + 4 + rng:get_int(-r, r), (j - 1) * 8 + 4 + rng:get_int(-r, r) end,
      get_cell_bounds = function(_, i, j) return (i - 1) * 8 + 1, (j - 1) * 8 + 1, 8, 8 end }
   local tile_map = { get = function(_, x, y) return 10 + (x + y) % 3 end }
   local feature_map = { width = 4, height = 2, get = function(_, i, j) return FEATURES[j][i] end }
   local ok, err = pcall(ls.place_flora, ls, tile_map, feature_map, 100, 200)
   local created, placed, left, destroyed = {}, {}, {}, {}
   local left_by_uri = {}
   for _, e in ipairs(made) do
      created[#created + 1] = e.id .. ' ' .. e.uri .. ' ' .. tostring(e.facing)
      if e.placed then placed[#placed + 1] = string.format('%d@%d,%d,%d', e.id, e.placed.x, e.placed.y, e.placed.z)
      else
         left[#left + 1] = e.id
         left_by_uri[e.uri] = (left_by_uri[e.uri] or 0) + 1
         if e.destroyed then destroyed[#destroyed + 1] = e.id end
      end
   end
   local alive_unplaced = 0
   for _, e in ipairs(made) do if not e.placed and e.valid then alive_unplaced = alive_unplaced + 1 end end
   return { ok = ok, err = tostring(err), draws = table.concat(draws, ','), created = table.concat(created, ';'), placed = table.concat(placed, ';'),
            left = table.concat(left, ','), destroyed = table.concat(destroyed, ','), alive_unplaced = alive_unplaced, count = #made,
            left_by_uri = left_by_uri, n = rawget(stonehearth_expanded_bugfix, '_worldgen_flora_leftovers') }
end
local fs, ff = flora({ ['mods.stonehearth_expanded_bugfix.worldgen_flora_leftovers'] = false }), flora({})
expect(fs.ok and ff.ok, 'E: place_flora runs: ' .. fs.err .. ' / ' .. ff.err)
local left_by_layout = {}
for uri, c in pairs(fs.left_by_uri) do left_by_layout[PLACEMENT[uri].placement_type] = c end
local every_layout = left_by_layout.single and left_by_layout.pattern and left_by_layout.dense
expect(every_layout and fs.count > 10, 'E: the test world has entities that do not fit in every layout (single, pattern, dense): ' .. fs.left .. ' of ' .. fs.count)
expect(fs.alive_unplaced > 0 and fs.destroyed == '', 'E stock: ' .. fs.alive_unplaced .. ' unplaced entities stay alive')
expect(ff.alive_unplaced == 0 and ff.destroyed == ff.left and ff.left == fs.left, 'E fixed: exactly the unplaced ones are destroyed: ' .. ff.destroyed .. ' / ' .. fs.left)
expect(ff.draws == fs.draws and ff.created == fs.created and ff.placed == fs.placed, 'E fixed: the same draws, entities, facings and placements as stock')
expect(ff.n and ff.n.destroyed == fs.alive_unplaced and has('worldgen_flora_leftovers: patched code is running'), 'E fixed: counted and logged')

-- F. defaults, switches, changed spans, the other mod ----------------------------------------------------------------------------------------
local NAMES = { 'faction_destroyed_listeners', 'desires_tracker_log_warn', 'daily_report_bulletin_pair', 'worldgen_flora_leftovers' }
world({})
for _, name in ipairs(NAMES) do
   expect(has(name .. ': applied') and not has(name .. ': NOT applied'), 'F: ' .. name .. ' applied by default')
end
expect(has('attributes_untyped_entries: applied at load'), 'F: attributes_untyped_entries applied at load by default')
local off = {}
for _, name in ipairs(NAMES) do off['mods.stonehearth_expanded_bugfix.' .. name] = false end
off['mods.stonehearth_expanded_bugfix.attributes_untyped_entries'] = 'off'
off['mods.stonehearth_expanded_bugfix.worldgen_flora_leftovers'] = '0'
world({ config = off })
for _, name in ipairs(NAMES) do
   expect(has(name .. ': NOT applied (off (mods.stonehearth_expanded_bugfix.' .. name .. ' = false; default true)'), 'F: ' .. name .. ' off when set false')
end
expect(has('attributes_untyped_entries: NOT applied (off (mods.stonehearth_expanded_bugfix.attributes_untyped_entries = false; default true)'), 'F: attributes_untyped_entries off ("off")')
local moved = {}
for k, s in pairs(SRC) do moved[k] = '\n' .. s end
world({ src = moved })
local WHY = {
   faction_destroyed_listeners = 'faction_destroyed_listeners: NOT applied (PopulationFaction:_update_threat_level is neither the stock one',
   desires_tracker_log_warn = 'desires_tracker_log_warn: NOT applied (DesiresTracker unrequest_item / unrequest_material are not the stock ones',
   daily_report_bulletin_pair = 'daily_report_bulletin_pair: NOT applied (the daily report script destroy / _timer_callback are not the stock ones',
   worldgen_flora_leftovers = 'worldgen_flora_leftovers: NOT applied (Landscaper place_flora / place_features / _place_feature are not the stock ones',
   attributes_untyped_entries = 'attributes_untyped_entries: NOT applied (AttributesComponent:_recalculate is not the stock one',
}
for name, why in pairs(WHY) do
   expect(has(why) and not has(name .. ': applied'), 'F: ' .. name .. ' stands down on moved code, with the reason')
end
-- the daily report stand-down names what it saw (beta 3), with stock's class library and with ACE's
local REPORT_SEEN = 'seen: destroy stonehearth/data/gm/campaigns/game_events/arcs/trigger/game_events/encounters/daily_report_script.lua:289-299'
expect(has(REPORT_SEEN .. ', _timer_callback stonehearth/data/gm/campaigns/game_events/arcs/trigger/game_events/encounters/daily_report_script.lua:275-281)'),
       'F: daily_report_bulletin_pair: the stand-down line names the spans it saw')
world({ src = moved, ace = 'before' })
expect(has(REPORT_SEEN .. ' (as __user_destroy), _timer_callback'), 'F: daily_report_bulletin_pair: with ACE the stand-down line names stock\'s destroy kept as __user_destroy')
world({ ace = 'before' })
expect(has('daily_report_bulletin_pair: applied') and not has('daily_report_bulletin_pair: NOT applied'), 'F: daily_report_bulletin_pair applied in an ACE game (ACE\'s class library)')
world({ other_mod = {} })
for name in pairs(WHY) do
   expect(has(name .. ': applied'), 'F: ' .. name .. ': the other mod installed, its fix of this bug not in the slot (or the other mod\'s is ACE-only): ours applies (other_best_of_test)')
end

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

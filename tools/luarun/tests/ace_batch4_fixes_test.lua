-- Offline test for stonehearth_expanded_ace PATCH 80-84 and 98-100 (the other mod (0.97.9) / ACE upstream batch 4, all on by default) on the
-- real Workshop ACE 0.9.6.21b files and the stock files they patch, loaded under their real names so the span checks see
-- the real code and lines. Each case runs ACE's code (switch 0) and the patched code (default) on the same mocks, and a
-- changed ACE file (every line one lower) must stand the fix down with its reason:
--  98 water_rain_evaporate      a sponge drawing from a puddle in rain: ACE raises in _try_remove_water; fixed: nothing
--                               taken (the volume comes back whole); without rain and without an amount, as ACE
--  99 drop_off_delivery_gone    a drop-off at a building whose delivery entity is nil / invalid: ACE banks the stacks and
--                               raises with the item still carried; fixed: aborts first, nothing banked; normal drop-off
--                               the same calls
-- 100 egg_hunt_nil_spot         an egg try near a hearthling not in the world / with no landing location: ACE raises in
--                               find_closest_standable_point_to; fixed: that egg destroyed, another try placed; no spot
--                               ever: no egg after 60 tries, no egg entity left unplaced; normal spot the same
-- 197 egg_hunt_spacing          (other0992-fixes, on by default since 2026-12-05, off with its switch at
--                               0) ACE's start_hunt fills the egg list from
--                               its top, so _create_egg's 15-block check never sees an egg: four tries 2 blocks apart are
--                               all taken; on: each egg sees the ones before it, spaced eggs, ACE's final order (the last
--                               made first); a tight map: at most 30 spacing retries per egg, then the next dry spot;
--                               needs PATCH 100's copy; the other mod's fixes stand-ins already in _create_egg (the other mod
--                               loaded first): PATCH 100 takes the slot, 197 applies, the other mod's stand-ins are never called
--  80 party_destroy_patrol      a party destroyed with members (ACE's class library, as in game): ACE raises in
--                               unregister_patroller, members stay, no disband; fixed: all removed, disbanded, timer
--                               table nil again
--  81 crafter_info_no_population  post_activate / kingdom change of a player without a population: ACE raises; fixed:
--                               maps cleared, no error; with a population the same order lists
--  82 quest_storage_bulletin_gone a bulletin that is gone (no methods / destroyed / dead controller that raises): ACE
--                               raises (or writes into a destroyed one); fixed: no row, quantity, satisfied and the
--                               all-requirements event as ACE; a live bulletin the same row
--  83 universal_storage_transfer_typo  the load-time transfer: ACE adds the items and clears the queues but never resets
--                               a filter cache (its reset loop never runs); fixed: one reset per filled storage; works
--                               together with PATCH 67; a storage not activated yet (no filter caches; other0992-fixes nil
--                               guard) is skipped without an error, the others reset
--  84 craft_order_self_list     linked orders (ACE's class library): ACE keeps each destroyed order's own list, itself
--                               included; fixed: dropped after ACE's destroy, the live orders' lists as ACE
-- Usage: luarun.exe <lua dll> ace_batch4_fixes_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = rain | delivery | eggdestroy | eggcap | patrol | partyspan | population | bulletin |
--              destroyedbulletin | reset | selflist | orderspan | nilguard | eggspacingcap | eggorder
--              (each removes one essential part of one fix): must FAIL
--              | rain22 (only PATCH 98's 0.9.6.22 part: must FAIL with an ACE 0.9.6.22 extract, changes nothing on 0.9.6.21b)
local K, A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   rain = { "         if left == nil or (left == 0 and raining()) then\n            ran()\n            n.rain",
            '         if false then\n            ran()\n            n.rain' },
   rain22 = { "left == nil or (left == 0 and raining()) then", 'left == nil then' },   -- (fails from ACE 0.9.6.22 on)
   delivery = { '         if not (container and container:is_valid()) then\n            ran()\n            n.aborted', '         if false then\n            ran()\n            n.aborted' },
   eggdestroy = { '            radiant.entities.destroy_entity(egg)                      -- [stonehearth_expanded]\n', '' },
   eggcap = { '            if tries_without_spot >= EGG_SPOT_TRIES then              -- [stonehearth_expanded]', '            if false then' },
   patrol = { '      local timers = {}\n      self._stop_patrolling_timers = timers\n', '      local timers = {}\n' },
   partyspan = { "local ace_destroy = rawget(PC, '__user_destroy') or PC.destroy", 'local ace_destroy = PC.destroy' },
   population = { "      if type(player_id) == 'string' and stonehearth.population:get_population(player_id) == nil then", '      if false then' },
   bulletin = { '      if self._sv.bulletin and not bulletin_live(self._sv.bulletin) then', '      if false then' },
   destroyedbulletin = { '         if bulletin.__destroyed then\n            return false\n         end\n', '' },
   reset = { '         destination = destination or (items and storage) or nil', '         destination = destination' },
   nilguard = { '         if has_filter_caches(destination) then', '         if true then' },
   eggspacingcap = { 'local cap = stonehearth_expanded_ace._egg_spacing_tries', 'local cap = nil' },
   eggorder = { 'while i < j do                                                  -- [stonehearth_expanded]', 'while false do' },
   selflist = { '         sv.associated_orders = nil                                   -- ace_craft_order.lua:675', '         -- (mutated)' },
   orderspan = { "local ace_destroy = rawget(CO, '__user_destroy') or CO.destroy", 'local ace_destroy = CO.destroy' },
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
-- ACE's class library, loaded once from the Workshop file under its real name; the globals it sets are put back
local function ace_class_lib(ace_dir)
   local names = { 'class', 'typeof', 'classof', 'implements', 'is_a', 'shared' }
   local saved = {}
   for _, k in ipairs(names) do saved[k] = rawget(_G, k) end
   assert(loadstring(read(ace_dir .. '/radiant/lib/unclasslib.lua'), '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
   local c = rawget(_G, 'class')
   for _, k in ipairs(names) do rawset(_G, k, saved[k]) end
   return c
end
local ACE_CLASS = ace_class_lib(A)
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

local P3 = {}
P3.__index = P3
local function Point3(x, y, z)
   if type(x) == 'table' then return setmetatable({ x = x.x, y = x.y, z = x.z }, P3) end
   return setmetatable({ x = x, y = y, z = z }, P3)
end
P3.__sub = function(a, b) return Point3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3.__add = function(a, b) return Point3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__tostring = function(a) return string.format('(%d,%d,%d)', a.x, a.y, a.z) end
P3.zero = Point3(0, 0, 0)

local CONSTANTS = { universal_storage = { effect_sizes = { small = { effect_suffix = '_s', max_collision_size = 4 }, large = { effect_suffix = '_l' } } } }
local W
local function call(s) W.calls[#W.calls + 1] = s end
-- a component nobody looks into: every method answers itself
local function stub() return setmetatable({}, { __index = function() return function(self) return self end end }) end
local function ent(name, extra)
   local e = extra or {}
   e._name = name
   W.n = W.n + 1
   e._id = e._id or (1000 + W.n)
   W.made[#W.made + 1] = e
   if e._valid == nil then e._valid = true end
   e._comps = e._comps or {}
   function e:get_id() return self._id end
   function e:is_valid() return self._valid end
   if not e.get_component then function e:get_component(n) return self._comps[n] end end
   function e:add_component(n) local c = self._comps[n]; if c == nil then c = stub(); self._comps[n] = c end; return c end
   function e:get_uri() return self._uri or ('test:' .. self._name) end
   function e:get_player_id() return self._player or 'A' end
   return e
end
local function citizens_of(list)
   return { get_citizens = function()
      return { each = function() local i = 0; return function() i = i + 1; local c = list[i]; if c then return c:get_id(), c end end end }
   end }
end
local function world(config)
   W = { log = {}, modules = {}, made = {}, calls = {}, config = config or {}, n = 0, seq = {}, rng_calls = 0, job_infos = {},
         json = {} }
   _G.stonehearth_expanded_ace, _G.aoc = nil, nil
   _G.class = class
   local rng = {
      get_int = function(_, a, b)
         W.rng_calls = W.rng_calls + 1
         if W.rng_calls > 5000 then error('runaway loop: the rng was asked 5000 times') end
         local v = table.remove(W.seq, 1)
         if v == nil then return a end
         return v
      end,
      get_real = function(_, a) return a end,
   }
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = Point3, Region3 = function() return {} end, Cube3 = function(a, b) return { min = a, max = b } end },
                   math = { get_default_rng = function() return rng end }, sim = { alloc_region3 = function() return {} end } }
   local REQ = { ['stonehearth.constants'] = CONSTANTS, ['stonehearth.lib.csg.csg_lib'] = {}, ['stonehearth.lib.game_master.game_master_lib'] = {},
                 ['stonehearth.lib.entity_forms.entity_forms_lib'] = { get_in_world_form = function(e) return e end },
                 ['stonehearth.services.server.unit_control.actions.party_guard_action'] = {} }
   local function host_require(name)              -- _host:require: a module by its full name, nil if there is none
      local m = REQ[name]
      if m == nil then m = W.modules[name] end
      return m
   end
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = nop_logger },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               is_a = function(v) return getmetatable(v) == P3 end, get_config = function(_, d) return d end,
               is_number = function(v) return type(v) == 'number' end, table_tostring = function(t) return tostring(t) end },
      get_realtime = function() return 0 end,
      gamestate = { now = function() return 0 end },
      shallow_copy = function(t) local c = {}; for k, v in pairs(t) do c[k] = v end; return c end,
      events = {
         listen = function() return { destroy = function() end } end,
         listen_once = function() return { destroy = function() end } end,
         trigger = function(obj, ev) call('trigger ' .. ev) end,
         trigger_async = function(obj, ev) call('trigger_async ' .. ev) end,
      },
      effects = { run_effect = function(e, name) call('run_effect ' .. e._name .. ' ' .. name); return { set_finished_cb = function(self) return self end } end },
      entities = {
         get_carrying = function() return W.carrying end,
         turn_to_face = function(e, target) call('turn_to_face ' .. (target and target._name or 'nil')) end,
         -- radiant/modules/entities.lua:367-376: a nil entity raises (indexing nil), an entity without a world spot gives nil
         get_world_grid_location = function(entity) local mob = entity:get_component('mob'); return mob and rawget(mob, 'loc') end,
         get_world_location = function(entity) local mob = entity:get_component('mob'); return mob and rawget(mob, 'loc') end,
         destroy_entity = function(e) call('destroy ' .. e._name); e._valid = false end,
         create_entity = function(uri, options) call('create ' .. uri); return ent('made:' .. uri, { _uri = uri }) end,
         distance_between = function() return W.distance or 100 end,
         has_buff = function() return false end,
         add_buff = function(e, buff) call('add_buff ' .. e._name .. ' ' .. buff) end,
         exists = function(e) return e ~= nil and e:is_valid() end,
      },
      terrain = {
         find_placement_point = function(loc) return loc end,
         get_point_on_terrain = function(p) return Point3(p.x, 5, p.z) end,
         -- radiant/modules/terrain.lua:436-440: _physics:is_standable with a nil point has no matching overload
         find_closest_standable_point_to = function(loc) if loc == nil then error('No matching overload found, candidates: is_standable(Entity, Point3)') end return loc end,
         get_entities_in_cube = function() return {} end,
         place_entity = function(e, loc) e._placed = loc; call('place ' .. e._name .. ' ' .. tostring(loc)) end,
         place_entity_at_exact_location = function(e, loc) e._placed = loc; call('place_exact ' .. e._name .. ' ' .. tostring(loc)) end,
      },
      resources = { load_json = function(p) return W.json[p] end },
      mods = { require = host_require, load_script = function(p) return W.modules[p] end },
   }
   _G.stonehearth = {
      constants = CONSTANTS,
      calendar = { get_elapsed_time = function() return 100 end },
      weather = { get_current_weather = function() return { is_rain = function() return W.rain end } end,
                  is_rain = function() return W.rain end },                     -- (ACE 0.9.6.23b asks the service)
      population = { get_population = function(_, pid) return W.pops and W.pops[pid] end },
      town = { get_town = function() return { get_landing_location = function() return W.landing end } end },
      terrain = { get_territory = function() return { get_region = function() return { get_bounds = function() return { min = { x = 0, y = 0 }, max = { x = 100, y = 100 } } end } end } end },
      presence = { is_player_connected = function() return true end },
      job = { get_job_info = function(_, pid, key) return W.job_infos[key] end },
      unit_control = { get_controller = function() return W.unit_controller end },
      combat_server_commands = { remove_party_commands_from_entity = function() end },
      ai = { reconsider_entity = function() end, inject_ai = function() return { destroy = function() end } end },
   }
   -- radiant/lib/env.lua:45-74: the calling file's mod first, then the full name, then radiant.lib
   _G.require = function(s)
      local info = debug.getinfo(2, 'S')
      local modname = info and type(info.source) == 'string' and info.source:match('^@([^/\\]*)')
      local m = modname and host_require(modname .. '.' .. s)
      if m == nil then m = host_require(s) end
      if m == nil then m = host_require('radiant.lib.' .. s) end
      return m
   end
end
local function load(path, name, src) return assert(loadstring(src or read(path), '@' .. name))() end
-- a changed ACE file: every function 7 lines lower (not one line: PATCH 83's functions are one line lower in ACE 0.9.6.22,
-- and its pin lists those lines too)
local function shifted(path) return string.rep('\n', 7) .. read(path) end
local function load_mod()
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   return stonehearth_expanded_ace._fixes
end
local function logs() return table.concat(W.log, ' / ') end
local function outcome(ok, err)
   if ok then return 'ok' end
   if type(err) == 'table' and err.abort then return 'abort: ' .. err.abort end
   return 'error: ' .. tostring(err)
end
local function off(key) return { ['mods.stonehearth.' .. key] = 0 } end
local function stood_down(status) return type(status) == 'string' and status:find('not the ACE 0.9.6.21b one', 1, true) ~= nil end   -- (one / ones)

-- 98 ----------------------------------------------------------------------------------------------------------------------
local WATER = 'stonehearth_ace/monkey_patches/ace_water_component.lua'
local SPONGE = 'stonehearth_ace/components/water_tools/water_sponge_component.lua'
local function water_case(config, ace_src, o)
   o = o or {}
   world(config)
   local WC = {}                                                      -- the stock water component (only ACE's functions run here)
   W.modules['stonehearth.components.water.water_component'] = WC
   mixin(WC, load(A .. '/monkey_patches/ace_water_component.lua', WATER, ace_src))
   local WSC = load(A .. '/components/water_tools/water_sponge_component.lua', SPONGE)
   local loops = {}
   if o.other_mod then
      _G.aoc = {}
      radiant.on_game_loop_once = function(_, fn) loops[#loops + 1] = fn end
   end
   -- stand-in: our own pass-through in a chunk named like the other mod's file (it answers what the function under it answers)
   local function v1222(fn) return assert(loadstring('local f = ...; return function(...) return f(...) end', '@aoc/patches/v1222_spongerain.lua'))(fn) end
   if o.v1222 == 'first' then WC.evaporate = v1222(WC.evaporate) end
   local status = load_mod().water_rain_evaporate()
   if o.v1222 == 'after' then
      o.ace_at_other = (debug.getinfo(WC.evaporate, 'S').source == '@' .. WATER)
      WC.evaporate = v1222(WC.evaporate)
   end
   for _, fn in ipairs(loops) do fn() end
   radiant.on_game_loop_once, _G.aoc = nil, nil
   o.slot = debug.getinfo(WC.evaporate, 'S').source
   local function body(wetting)                                       -- a water body with only a wetting layer (height 0)
      local wc = setmetatable({ _sv = {} }, { __index = WC })
      wc.get_height = function() return 0 end
      wc.top_layer_in_wetting_mode = function() return wetting end
      wc._remove_from_wetting_layer = function(_, blocks) return blocks - 1 end   -- one block taken
      return ent('water', { _comps = { ['stonehearth:water'] = wc } }), wc
   end
   local sponge = setmetatable({ _wetting_volume = 0.5 }, { __index = WSC })
   local function draw(rain, wetting)                                 -- asks 2.0 volume = 4 blocks; returns the volume NOT taken
      W.rain = rain
      local ok, v = pcall(WSC._try_remove_water, sponge, (body(wetting)), Point3(0, 0, 0), 2)
      return ok and tostring(v) or ('error: ' .. tostring(v))
   end
   local r = { status = status, log = logs() }
   r.rain_wet, r.rain_dry, r.dry_wet, r.dry_dry = draw(true, true), draw(true, false), draw(false, true), draw(false, false)
   W.rain = true
   local _, wc = body(true)
   r.no_amount = select('#', wc:evaporate())                          -- stock check_evaporate's call: no value back
   r.stamp = wc._sv._last_evaporation_time
   r.n = stonehearth_expanded_ace._water_rain_evaporate
   return r
end
do
   local ace, fix = water_case(off('stonehearth_expanded_water_rain_evaporate')), water_case({})
   expect(ace.status and ace.status:find('off', 1, true) and fix.status == nil and fix.log:find('water_rain_evaporate: on', 1, true),
          '98: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   -- ACE 0.9.6.22 returns 0 in rain itself (upstream 4870a491: no error, but 0 means "all taken": water from nothing);
   -- ours answers "nothing taken" there too (user 2026-11-26: ACE's way only where ACE is right; docs\ace_0.9.6.22_audit.md)
   local ace22 = ace.rain_wet == '0'
   if ace22 then
      expect(ace.rain_dry == '0', '98: ACE 0.9.6.22: a draw in rain answers 0 ("all taken") in both kinds (' .. ace.rain_wet .. ' / ' .. ace.rain_dry .. ')')
   else
      expect(ace.rain_wet:find('^error') and ace.rain_dry:find('^error'), '98: ACE: a draw in rain raises in the sponge (' .. ace.rain_wet .. ' / ' .. ace.rain_dry .. ')')
   end
   expect(fix.rain_wet == '2' and fix.rain_dry == '2' and fix.n and fix.n.rain == 2, '98: fixed: in rain nothing is taken (' .. fix.rain_wet .. ' / ' .. fix.rain_dry .. ')')
   expect(ace.dry_wet == '1.5' and fix.dry_wet == '1.5' and ace.dry_dry == '2' and fix.dry_dry == '2',
          '98: without rain as ACE (' .. ace.dry_wet .. ' ' .. fix.dry_wet .. ' / ' .. ace.dry_dry .. ' ' .. fix.dry_dry .. ')')
   local values = ace22 and 1 or 0                                    -- (0.9.6.22: its 0 comes back)
   expect(ace.no_amount == values and fix.no_amount == values and ace.stamp == 100 and fix.stamp == 100,
          '98: a call without an amount in rain: the same values back in both (' .. ace.no_amount .. ' / ' .. fix.no_amount .. '), time stamped')
   local word = water_case({ ['mods.stonehearth.stonehearth_expanded_water_rain_evaporate'] = 'off' })
   expect(word.status and word.status:find('off', 1, true), '98: "off" also turns it off: ' .. tostring(word.status))
   local sd = water_case({}, shifted(A .. '/monkey_patches/ace_water_component.lua'))
   expect(stood_down(sd.status), '98: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- The other mod (2026-12-12): decided at the first game loop. The twin (the same answer; stand-in: a plain pass-through, so the
   -- slot answers as ACE's here) holds evaporate in either order -> ours stays out of the slot (the other mod's fix keeps working);
   -- not there -> ours goes in at the first loop and answers "nothing taken"
   for _, when in ipairs({ 'first', 'after' }) do
      local o = { other_mod = true, v1222 = when }
      local k = water_case({}, nil, o)
      expect(k.status == nil and o.slot == '@aoc/patches/v1222_spongerain.lua' and (k.n == nil or k.n.rain == 0) and (when == 'first' or o.ace_at_other)
             and logs():find('water_rain_evaporate: with another mod\'s fix present: its fix of this bug holds WaterComponent:evaporate', 1, true) ~= nil,
             '98 (the twin ' .. when .. '): ours stays out of the slot, the twin holds it (' .. tostring(k.status) .. ', ' .. tostring(o.slot) .. ')')
   end
   local o2 = { other_mod = true }
   local na = water_case({}, nil, o2)
   expect(na.status == nil and na.rain_wet == '2' and na.rain_dry == '2' and o2.slot ~= '@' .. WATER
          and logs():find('water_rain_evaporate: with another mod\'s fix present: applied at the first game loop', 1, true) ~= nil,
          '98 (the other mod without the twin): ours goes in at the first loop (' .. na.rain_wet .. ', ' .. tostring(o2.slot) .. ')')
end

-- 99 ----------------------------------------------------------------------------------------------------------------------
local DROP = 'stonehearth_ace/ai/actions/fabrication/drop_off_building_material.lua'
local function drop_case(config, delivery, ace_src, pre)             -- delivery: 'there' | 'nil' | 'invalid'
   world(config)
   local DO = load(A .. '/ai/actions/fabrication/drop_off_building_material.lua', DROP, ace_src)
   if pre then pre(DO) end
   W.modules['stonehearth_ace:actions:fabrication:drop_off_building_material'] = DO
   local status = load_mod().drop_off_delivery_gone()
   local container
   if delivery ~= 'nil' then
      container = ent('delivery', { _valid = delivery ~= 'invalid', _comps = { mob = { loc = Point3(3, 1, 3) } } })
      if delivery == 'invalid' then container.get_component = function() error('invalid entity') end end   -- as the engine's
   end
   local banked = 0
   local building = ent('building', { _comps = { ['stonehearth:build2:building'] = {
      try_bank_resource = function(_, item) banked = banked + item:get_component('stonehearth:stacks').stacks; return true end,
      get_resource_delivery_entity = function() return container end } } })
   local item = ent('planks', { _comps = { ['stonehearth:stacks'] = { stacks = 4 } } })
   W.carrying = item
   local ai = { abort = function(_, msg) error({ abort = msg }) end, execute = function(_, name, a) call('execute ' .. name .. ' ' .. tostring(a.location)) end }
   local ok, err = pcall(DO.run, DO, ai, ent('hauler', { _comps = { mob = { loc = Point3(1, 1, 1) } } }), { building = building, material = 'wood resource' })
   return { status = status, result = outcome(ok, err), banked = banked, item_kept = item:is_valid() and W.carrying == item, calls = table.concat(W.calls, ','), log = logs() }
end
do
   local ace_t, fix_t = drop_case(off('stonehearth_expanded_drop_off_delivery_gone'), 'there'), drop_case({}, 'there')
   expect(ace_t.status and ace_t.status:find('off', 1, true) and fix_t.status == nil, '99: switch 0 off, on by default: ' .. tostring(ace_t.status) .. ' / ' .. tostring(fix_t.status))
   expect(ace_t.result == 'ok' and fix_t.result == 'ok' and ace_t.calls == fix_t.calls and ace_t.banked == 4 and fix_t.banked == 4 and not fix_t.item_kept,
          '99: a normal drop-off: the same calls, banked, item used\n   ACE: ' .. ace_t.calls .. '\n   fix: ' .. fix_t.calls)
   for _, what in ipairs({ 'nil', 'invalid' }) do
      local ace, fix = drop_case(off('stonehearth_expanded_drop_off_delivery_gone'), what), drop_case({}, what)
      expect(ace.result:find('^error') and ace.banked == 4 and ace.item_kept,
             '99 (' .. what .. '): ACE: banked, then a script error, the item still carried (counted twice): ' .. ace.result)
      expect(fix.result == 'abort: building has no resource delivery entity' and fix.banked == 0 and fix.item_kept,
             '99 (' .. what .. '): fixed: aborted before banking, item kept: ' .. fix.result .. ', banked ' .. fix.banked)
   end
   local sd = drop_case({}, 'there', shifted(A .. '/ai/actions/fabrication/drop_off_building_material.lua'))
   expect(stood_down(sd.status), '99: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- 2026-12-12: another mod loaded first holds run with its fix (a stand-in: our own pass-through in a chunk named like the other mod's
   -- file, counting the calls that reach it with the delivery point gone): ours goes over it and aborts first; a normal
   -- drop-off goes through it; another mod's run: not applied
   local reached_gone = 0
   local function v590(DO)
      DO.run = assert(loadstring('local f, note = ...; return function(self, ai, entity, args, ...) note(args); return f(self, ai, entity, args, ...) end',
            '@aoc/patches/v590_bankafter.lua'))(DO.run, function(args)
               local c = args.building:get_component('stonehearth:build2:building'):get_resource_delivery_entity()
               if not (c and c:is_valid()) then reached_gone = reached_gone + 1 end
            end)
   end
   local over = drop_case({}, 'there', nil, v590)
   expect(over.status == nil and over.result == 'ok' and over.banked == 4, '99 over the twin: applied, a normal drop-off goes through it (' .. tostring(over.status) .. ')')
   for _, what in ipairs({ 'nil', 'invalid' }) do
      local fix = drop_case({}, what, nil, v590)
      expect(fix.result == 'abort: building has no resource delivery entity' and fix.banked == 0 and fix.item_kept and reached_gone == 0,
             '99 over the twin (' .. what .. '): aborted first, the twin not reached with it (' .. reached_gone .. ')')
   end
   local other = drop_case({}, 'there', nil, function(DO)
      DO.run = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/drop.lua'))(DO.run) end)
   expect(stood_down(other.status), '99: another mod\'s run: not applied: ' .. tostring(other.status))
end

-- 100 ---------------------------------------------------------------------------------------------------------------------
local EGG = 'stonehearth_ace/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua'
local function egg_case(config, seq, landing, ace_src)
   world(config)
   for _, v in ipairs(seq) do W.seq[#W.seq + 1] = v end
   local EH = load(A .. '/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua', EGG, ace_src)
   W.modules['stonehearth_ace.services.server.game_master.controllers.encounters.firstbloom.egg_hunt_encounter'] = EH
   local status = load_mod().egg_hunt_nil_spot()
   local away = ent('hearthling_away', { _comps = { mob = {} } })   -- not in the world: no grid location
   W.pops = { A = citizens_of({ away }) }
   W.landing = landing
   local hunt = setmetatable({ _sv = { ctx = { player_id = 'A' }, eggs = {} } }, { __index = EH })
   local ok, egg = pcall(EH._create_egg, hunt, 'stonehearth_ace:gizmos:firstbloom:hunt_egg', { town = { 'egg:basket' }, wild = { 'egg:wild' } })
   local result = ok and (egg and (egg._uri .. ' at ' .. tostring(egg._placed)) or 'no egg') or ('error: ' .. tostring(egg))
   local made, placed, orphans = 0, 0, 0
   for _, e in ipairs(W.made) do
      if e._uri and e._uri:find('egg', 1, true) then
         made = made + 1
         if e._placed then placed = placed + 1 elseif e:is_valid() then orphans = orphans + 1 end
      end
   end
   return { status = status, result = result, made = made, placed = placed, orphans = orphans, calls = table.concat(W.calls, ','),
            n = stonehearth_expanded_ace._egg_hunt_nil_spot, log = logs() }
end
do
   local WILD = { 6, 1, 10, 20 }                                      -- placement 6 (wild), egg kind 1, x 10, z 20
   local ace_n, fix_n = egg_case(off('stonehearth_expanded_egg_hunt_nil_spot'), WILD), egg_case({}, WILD)
   expect(ace_n.status and ace_n.status:find('off', 1, true) and fix_n.status == nil, '100: switch 0 off, on by default: ' .. tostring(ace_n.status) .. ' / ' .. tostring(fix_n.status))
   expect(ace_n.result == 'egg:wild at (10,5,20)' and fix_n.result == ace_n.result and fix_n.calls == ace_n.calls,
          '100: a spot found at once: the same calls (' .. ace_n.result .. ' / ' .. fix_n.result .. ')')
   -- ACE 0.9.6.21b raises on a try without a spot; 0.9.6.22 skips the try, but the egg made for it is neither placed nor
   -- destroyed, and with no spot ever found it keeps trying without end (the test stops it after 5000 rng calls). Ours
   -- applies on both: that egg destroyed, at most 60 tries.
   for _, c in ipairs({ { 'hearthling not in the world', { 1, 1, 6, 1, 10, 20 } }, { 'no landing location', { 4, 1, 6, 1, 10, 20 } } }) do
      local ace, fix = egg_case(off('stonehearth_expanded_egg_hunt_nil_spot'), c[2]), egg_case({}, c[2])
      if ace.result:find('No matching overload', 1, true) then
         expect(true, '100 (' .. c[1] .. '): ACE raises: ' .. ace.result)
      else
         expect(ace.result == 'egg:wild at (10,5,20)' and ace.orphans == 1,
                '100 (' .. c[1] .. '): ACE 0.9.6.22: no error, the next try placed, the failed try\'s egg left unplaced (' .. ace.result .. '; orphans ' .. ace.orphans .. ')')
      end
      expect(fix.result == 'egg:wild at (10,5,20)' and fix.made == 2 and fix.placed == 1 and fix.orphans == 0 and fix.n.no_spot == 1,
             '100 (' .. c[1] .. '): fixed: that egg destroyed, the next try placed (' .. fix.result .. '; made ' .. fix.made .. ', orphans ' .. fix.orphans .. ')')
   end
   local ace_x, fix_x = egg_case(off('stonehearth_expanded_egg_hunt_nil_spot'), {}), egg_case({}, {})   -- every try: the hearthling away
   expect(ace_x.result:find('No matching overload', 1, true) or ace_x.result:find('runaway loop', 1, true),
          '100 (never a spot): ACE raises (0.9.6.21b) or keeps trying without end, an unplaced egg per try (0.9.6.22): ' .. ace_x.result .. '; orphans ' .. ace_x.orphans)
   expect(fix_x.result == 'no egg' and fix_x.made == 60 and fix_x.placed == 0 and fix_x.orphans == 0 and fix_x.n.given_up == 1
          and fix_x.log:find('this hunt has one egg less', 1, true),
          '100 (never a spot): fixed: no egg after 60 tries, none left unplaced (' .. fix_x.result .. '; made ' .. fix_x.made .. ', orphans ' .. fix_x.orphans .. ')')
   local sd = egg_case({}, WILD, nil, shifted(A .. '/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua'))
   expect(stood_down(sd.status), '100: a changed ACE file stands it down: ' .. tostring(sd.status))
end

-- 197 (other0992-fixes; on by default since 2026-12-05) ---------------------------------------------------------------------
local SPACING_OFF = { ['mods.stonehearth.stonehearth_expanded_egg_hunt_spacing'] = 0 }
-- tries: { {x, z}, ... } wild spots (placement 6, egg kind 1); o: no100, other mod, src
local function hunt_case(config, tries, amount, o)
   o = o or {}
   world(config)
   for _, t in ipairs(tries) do for _, v in ipairs({ 6, 1, t[1], t[2] }) do W.seq[#W.seq + 1] = v end end
   local EH = load(A .. '/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua', EGG, o.src)
   W.modules['stonehearth_ace.services.server.game_master.controllers.encounters.firstbloom.egg_hunt_encounter'] = EH
   local fixes = load_mod()
   local twin_calls = { n = 0 }
   if o.other_mod then                         -- another mod loaded first: stand-ins (ours) named like the other mod's fixes over it
      local make = function(file)
         local f = assert(loadstring('local inner, c = ...\nreturn function(...) c.n = c.n + 1; return inner(...) end', '@aoc/patches/' .. file))
         return f(EH._create_egg, twin_calls)
      end
      EH._create_egg = make('v842_eggspacing.lua')
      if o.other_mod == 'both' then EH._create_egg = make('v1160_eggplace.lua') end
   end
   local s100 = fixes.egg_hunt_nil_spot()
   local status = fixes.egg_hunt_spacing()
   radiant.entities.distance_between = function(e, at) local q = e._placed; return math.sqrt((q.x - at.x) ^ 2 + (q.z - at.z) ^ 2) end
   radiant.bind = function() return function() end end
   stonehearth.calendar.set_persistent_timer = function() return { destroy = function() end } end
   local hunt = setmetatable({ _sv = { ctx = { player_id = 'A' }, eggs = {}, _info = {} }, __saved_variables = { mark_changed = function() end } }, { __index = EH })
   local ok, err = pcall(EH.start_hunt, hunt, { amount = amount, uri = 'egg:hunt', hidden_uris = { town = { 'egg:basket' }, wild = { 'egg:wild' } } }, '1d')
   -- the list in index order up to its highest index (ACE's counted-down table.insert leaves a hole once the table
   -- rehashes, Lua 5.1: 4 eggs -> e4,nil,e3,e2,e1), and the eggs' spots sorted (the encounter's other uses walk it with pairs)
   local list = hunt._sv.eggs
   local xs, spots, min_gap = {}, {}, math.huge
   for i = 1, table.maxn(list) do xs[i] = list[i] and list[i]._placed and tostring(list[i]._placed.x) or 'nil' end
   for _, e in pairs(list) do
      for _, x in ipairs(spots) do min_gap = math.min(min_gap, math.abs(e._placed.x - x)) end
      spots[#spots + 1] = e._placed.x
   end
   table.sort(spots)
   return { s100 = s100, status = status, result = ok and 'ok' or ('error: ' .. tostring(err)), order = table.concat(xs, ','), min_gap = min_gap,
            spots = table.concat(spots, ','), twin_calls = twin_calls.n, log = logs(),
            n = stonehearth_expanded_ace._egg_hunt_spacing, capped = stonehearth_expanded_ace._egg_spacing_capped or 0, rng = W.rng_calls }
end
do
   local TRIES = { { 10, 20 }, { 12, 20 }, { 40, 20 }, { 42, 20 }, { 70, 20 }, { 90, 20 } }
   local ace, fix = hunt_case(SPACING_OFF, TRIES, 4), hunt_case({}, TRIES, 4)
   expect(ace.status and ace.status:find('off (mods.stonehearth.stonehearth_expanded_egg_hunt_spacing = 0', 1, true) == 1 and fix.status == nil and fix.s100 == nil,
          '197: on by default, off with its switch at 0: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result == 'ok' and ace.spots == '10,12,40,42' and ace.min_gap == 2 and ace.order == '42,nil,40,12,10',
          '197 ACE: the check never sees an egg: the first four tries taken, 2 blocks apart (' .. ace.spots .. '; list ' .. ace.order .. ')')
   expect(fix.result == 'ok' and fix.order == '90,70,40,10' and fix.min_gap > 15 and fix.n.hunts == 1 and fix.n.eggs == 4,
          '197 on: spaced eggs, the last made first, no hole: ' .. fix.order .. ', gap ' .. tostring(fix.min_gap))
   local tight = {}
   for i = 1, 63 do tight[i] = { 10, 20 } end
   local t = hunt_case({}, tight, 3)
   expect(t.result == 'ok' and t.order == '10,10,10' and t.capped == 2 and t.rng == 63 * 4,
          '197 on, a tight map: 30 spacing retries per egg, then the next dry spot (' .. t.result .. ', ' .. t.order .. ', capped ' .. t.capped .. ', rng ' .. t.rng .. ')')
   local no100 = hunt_case({ ['mods.stonehearth.stonehearth_expanded_egg_hunt_nil_spot'] = 0 }, TRIES, 4)
   expect(no100.status and no100.status:find('needs egg_hunt_nil_spot (PATCH 100)', 1, true) and no100.spots == '10,12,40,42',
          '197 without PATCH 100: not applied, ACE\'s eggs: ' .. tostring(no100.status))
   for _, which in ipairs({ 'v842', 'both' }) do
      local other_mod = hunt_case({}, TRIES, 4, { other_mod = which })
      expect(other_mod.s100 == nil and other_mod.status == nil and other_mod.order == '90,70,40,10' and other_mod.twin_calls == 0
             and other_mod.log:find('another mod loaded first: ours took EggHunt:_create_egg', 1, true),
             '197 + 100, another mod loaded first (' .. which .. '): ours take the slot, spaced eggs, the other mod\'s stand-ins never called ('
             .. tostring(other_mod.s100) .. ' / ' .. tostring(other_mod.status) .. '; ' .. other_mod.order .. '; the other mod calls ' .. other_mod.twin_calls .. ')')
   end
   local other_off = hunt_case(SPACING_OFF, TRIES, 4, { other_mod = 'both' })
   expect(other_off.s100 == nil and other_off.spots == '10,12,40,42' and other_off.twin_calls == 0,
          '197 off, another mod loaded first: PATCH 100 still holds the slot, no spacing fix (' .. other_off.spots .. ')')
   local sd = hunt_case({}, TRIES, 4, { src = shifted(A .. '/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua') })
   expect(sd.status and sd.status:find(' not the ACE', 1, true), '197: a changed ACE file stands it down: ' .. tostring(sd.status))
end

-- 80 ----------------------------------------------------------------------------------------------------------------------
local PARTY_ACE = 'stonehearth_ace/monkey_patches/ace_party_component.lua'
local PARTY_STOCK = 'stonehearth/components/party/party_component.lua'
local function party_case(config, ace_src, other_first)
   world(config)
   _G.class = ACE_CLASS                                               -- as in game: ACE's class library builds both
   local PC = load(K .. '/components/party/party_component.lua', PARTY_STOCK)
   W.modules['stonehearth.components.party.party_component'] = PC
   local ACEP = load(A .. '/monkey_patches/ace_party_component.lua', PARTY_ACE, ace_src)
   _G.class = class
   mixin(PC, ACEP)
   local wrapped = rawget(PC, 'destroy') == nil and debug.getinfo(PC.destroy, 'S').source:find('unclasslib', 1, true) ~= nil
   local v1199 = { calls = 0 }
   if other_first then                                                  -- The other mod's fix (a stand-in of our own: a pass-through counting its calls)
      PC.unregister_patroller = assert(loadstring('local inner, n = ...; return function(...) n.calls = n.calls + 1; return inner(...) end',
                                                  '@aoc/patches/v1198_titanace.lua'))(PC.unregister_patroller, v1199)
   end
   local status = load_mod().party_destroy_patrol()
   local r = { status = status, wrapped = wrapped, disbanded = 0, tg = 0, lease = 0, timer = 0, v1199 = v1199 }
   W.unit_controller = { disband_party = function() r.disbanded = r.disbanded + 1 end }
   local party = setmetatable({ _sv = { members = { [5] = { entity = ent('unit5', { _id = 5 }) }, [6] = { entity = ent('unit6', { _id = 6 }) } },
                                        party_size = 2, player_id = 'A', id = 3 },
                                _entity = ent('party'), __saved_variables = { mark_changed = function() end },
                                _party_tg = { remove_worker = function() end, destroy = function() r.tg = r.tg + 1 end },
                                _lease_listener = { destroy = function() r.lease = r.lease + 1 end },
                                _registered_patrollers = { 5 }, _next_position_to_fill = {},
                                _stop_patrolling_timers = { [6] = { destroy = function() r.timer = r.timer + 1 end } } }, { __index = PC })
   local ok, err = pcall(party.destroy, party)
   r.result = outcome(ok, err)
   r.members = 0
   for _ in pairs(party._sv.members) do r.members = r.members + 1 end
   r.timers_nil = party._stop_patrolling_timers == nil
   r.patrollers = #party._registered_patrollers
   return r
end
do
   local ace, fix = party_case(off('stonehearth_expanded_party_destroy_patrol')), party_case({})
   expect(ace.wrapped and fix.wrapped, '80: the emulation has ACE\'s class library wrapper at destroy')
   expect(ace.status and ace.status:find('off', 1, true) and fix.status == nil, '80: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result:find('_stop_patrolling_timers', 1, true) and ace.members == 2 and ace.disbanded == 0 and ace.tg == 0,
          '80: ACE: the destroy raises in unregister_patroller, members stay, no disband: ' .. ace.result)
   expect(fix.result == 'ok' and fix.members == 0 and fix.disbanded == 1 and fix.tg == 1 and fix.lease == 1 and fix.timer == 1 and fix.timers_nil and fix.patrollers == 0,
          '80: fixed: all members removed, task group destroyed, disbanded, timer table nil again (' .. fix.result .. ', members ' .. fix.members .. ', disband ' .. fix.disbanded .. ')')
   local sd = party_case({}, shifted(A .. '/monkey_patches/ace_party_component.lua'))
   expect(stood_down(sd.status), '80: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- D.0 (2026-12-11): another mod loaded first, its fix around ACE's unregister_patroller: ours goes in all the same
   local other_mod = party_case({}, nil, true)
   expect(other_mod.status == nil and other_mod.result == 'ok' and other_mod.members == 0 and other_mod.disbanded == 1 and other_mod.tg == 1 and other_mod.timers_nil
          and other_mod.v1199.calls >= 1 and logs():find('another mod loaded first: its guard on unregister_patroller stays under ours', 1, true),
          '80: another mod loaded first: ours applies over the twin, all members removed, disbanded (' .. tostring(other_mod.status) .. ', ' .. other_mod.result
          .. ', the twin calls ' .. other_mod.v1199.calls .. ')')
end

-- 81 ----------------------------------------------------------------------------------------------------------------------
local CI = 'stonehearth_ace/services/server/crafter_info/crafter_info_controller.lua'
-- o.v789: 'first' | 'after' (the other mod's stand-in put in before / after our apply; the other mod installed, game loop run after)
local function crafter_case(config, with_population, ace_src, o)
   o = o or {}
   world(config)
   local CIC = load(A .. '/services/server/crafter_info/crafter_info_controller.lua', CI, ace_src)
   W.modules['stonehearth_ace.services.server.crafter_info.crafter_info_controller'] = CIC
   local loops = {}
   if o.v789 then
      _G.aoc = {}
      radiant.on_game_loop_once = function(_, fn) loops[#loops + 1] = fn end
   end
   W.v789_nopop = 0
   local function v789(fn)                     -- our own pass-through in a chunk named like the other mod's file; counts no-population calls
      return assert(loadstring('local f, note = ...; return function(self, ...) note(self); return f(self, ...) end',
            '@aoc/patches/v789_crafteralias.lua'))(fn, function(self)
               if stonehearth.population:get_population(self._sv.player_id) == nil then W.v789_nopop = W.v789_nopop + 1 end end)
   end
   if o.v789 == 'first' then CIC._create_maps = v789(CIC._create_maps) end
   if o.other then CIC._create_maps = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/crafter.lua'))(CIC._create_maps) end
   local status = load_mod().crafter_info_no_population()
   if o.v789 == 'after' then CIC._create_maps = v789(CIC._create_maps) end   -- ours waited: the other mod's pin sees ACE's
   for _, fn in ipairs(loops) do fn() end
   radiant.on_game_loop_once, _G.aoc = nil, nil
   if with_population then
      W.pops = { B = { get_job_index = function() return 'jobs/index.json' end } }
      W.json['jobs/index.json'] = { jobs = { ['stonehearth:jobs:carpenter'] = {} } }
      W.job_infos['stonehearth:jobs:carpenter'] = { is_enabled = function() return true end, get_recipe_list = function() return {} end,
                                                    get_order_list = function() return 'carpenter_orders' end }
   end
   local r = { status = status, cleared = 0 }
   local c = setmetatable({ _sv = { player_id = 'B', _order_lists = { 'old' } }, _formatted_recipes = {},
                            _recipe_map = { clear = function() r.cleared = r.cleared + 1 end, add = function() end } }, { __index = CIC })
   r.load = outcome(pcall(c.post_activate, c))
   r.lists = table.concat(c._sv._order_lists, ',')
   c._sv._order_lists = { 'old' }
   r.kingdom = outcome(pcall(c._on_player_kingdom_changed, c, { player_id = 'B' }))
   r.lists2 = table.concat(c._sv._order_lists, ',')
   r.listener = c._kingdom_changed_listener ~= nil
   return r
end
do
   local ace, fix = crafter_case(off('stonehearth_expanded_crafter_info_no_population')), crafter_case({})
   expect(ace.status and ace.status:find('off', 1, true) and fix.status == nil, '81: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.load:find('^error') and ace.kingdom:find('^error') and ace.cleared == 2 and ace.lists == '',
          '81: ACE: post_activate and the kingdom change raise (maps cleared first): ' .. ace.load)
   expect(fix.load == 'ok' and fix.kingdom == 'ok' and fix.cleared == 2 and fix.lists == '' and fix.lists2 == '' and fix.listener,
          '81: fixed: no error, the maps cleared as ACE leaves them (' .. fix.load .. ' / ' .. fix.kingdom .. ')')
   local ace_p, fix_p = crafter_case(off('stonehearth_expanded_crafter_info_no_population'), true), crafter_case({}, true)
   expect(ace_p.load == 'ok' and fix_p.load == 'ok' and ace_p.lists == 'carpenter_orders' and fix_p.lists == ace_p.lists and fix_p.lists2 == ace_p.lists2,
          '81: with a population as ACE (' .. ace_p.lists .. ' / ' .. fix_p.lists .. ')')
   local sd = crafter_case({}, false, shifted(A .. '/services/server/crafter_info/crafter_info_controller.lua'))
   expect(stood_down(sd.status), '81: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- 2026-12-12: the other mod installed, its fix (a stand-in) in the slot before our apply (the game session) or put in after it
   -- (ours waited for the first game loop): applied over it at the first game loop; no-population calls answered by ours
   -- (the twin's part not reached), a population's calls go through it; another mod's function: not applied
   for _, when in ipairs({ 'first', 'after' }) do
      local f = crafter_case({}, false, nil, { v789 = when })
      expect(f.status == nil and logs():find('crafter_info_no_population: with another mod\'s fix present: applied at the first game loop, after that mod\'s install, over that mod\'s cost fix', 1, true) ~= nil,
             '81 (the twin ' .. when .. '): applied over the twin at the first game loop (' .. tostring(f.status) .. ')')
      expect(f.load == 'ok' and f.kingdom == 'ok' and f.lists == '' and W.v789_nopop == 0,
             '81 (the twin ' .. when .. '): no population: ours answers, the twin not reached with it (' .. W.v789_nopop .. ')')
      local p = crafter_case({}, true, nil, { v789 = when })
      expect(p.load == 'ok' and p.lists == 'carpenter_orders', '81 (the twin ' .. when .. '): with a population as ACE (' .. p.lists .. ')')
   end
   local x = crafter_case({}, false, nil, { other = true })
   expect(stood_down(x.status), '81: another mod\'s _create_maps: not applied: ' .. tostring(x.status))
end

-- 82 ----------------------------------------------------------------------------------------------------------------------
local QS = 'stonehearth_ace/components/quest_storage/quest_storage_component.lua'
local function quest_case(config, kind, ace_src, o)
   o = o or {}
   world(config)
   local QSC = load(A .. '/components/quest_storage/quest_storage_component.lua', QS, ace_src)
   W.modules['stonehearth_ace.components.quest_storage.quest_storage_component'] = QSC
   local loops = {}
   if o.v1032 then
      _G.aoc = {}
      radiant.on_game_loop_once = function(_, fn) loops[#loops + 1] = fn end
   end
   W.v1032_calls = 0
   local function v1032(fn)                    -- our own counting pass-through in a chunk named like the other mod's file
      return assert(loadstring('local f, note = ...; return function(...) note(); return f(...) end', '@aoc/patches/v1032_queststorage.lua'))(
            fn, function() W.v1032_calls = W.v1032_calls + 1 end)
   end
   if o.v1032 == 'first' then QSC._evaluate_requirements_satisfied = v1032(QSC._evaluate_requirements_satisfied) end
   if o.other then
      QSC._evaluate_requirements_satisfied = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/qs.lua'))(QSC._evaluate_requirements_satisfied)
   end
   local status = load_mod().quest_storage_bulletin_gone()
   if o.v1032 == 'after' then                  -- ours waited: the other mod's pin sees ACE's function
      o.ace_at_other = (debug.getinfo(QSC._evaluate_requirements_satisfied, 'S').source == '@' .. QS)
      QSC._evaluate_requirements_satisfied = v1032(QSC._evaluate_requirements_satisfied)
   end
   for _, fn in ipairs(loops) do fn() end
   radiant.on_game_loop_once, _G.aoc = nil, nil
   local rows = {}
   local bulletin
   if kind == 'live' then
      bulletin = { add_i18n_data = function(self, k, v) rows[#rows + 1] = k .. '=' .. v.items_cached_class; return self end }
   elseif kind == 'data' then                                         -- gone: only data left, no bulletin methods
      bulletin = { _sv = { id = 12 } }
   elseif kind == 'destroyed' then                                    -- destroyed by ACE's class library (__destroyed)
      bulletin = { __destroyed = true, add_i18n_data = function(self, k) rows[#rows + 1] = k; return self end }
   elseif kind == 'dead_tracked' then                                 -- a dead controller with lifetime tracking on: every access raises
      bulletin = setmetatable({}, { __index = function() error('accessing destroyed controller "stonehearth:bulletin".  check stonehearth.log!') end })
   end
   local storage_entity = ent('qs_child', { _comps = { ['stonehearth:storage'] = { get_num_items = function() return 2 end } } })
   local s = { id = 1, entity = storage_entity, requirement = { uri = 'stonehearth:resources:wood:oak_log', quantity = 2 }, quantity = 0, satisfied = false }
   local q = setmetatable({ _sv = { storages = { s } }, _entity = ent('quest_storage'), __saved_variables = { mark_changed = function() end } }, { __index = QSC })
   local result = outcome(pcall(q.set_bulletin, q, bulletin))        -- ace_game_master_lib.lua:88 / collection quest :103
   local events = 0
   for _, c in ipairs(W.calls) do if c == 'trigger stonehearth_ace:quest_storage:all_requirements_satisfied' then events = events + 1 end end
   return { status = status, result = result, quantity = s.quantity, satisfied = s.satisfied, rows = table.concat(rows, ','), events = events,
            v1032 = W.v1032_calls, ace_at_other = o.ace_at_other }
end
do
   local ace_l, fix_l = quest_case(off('stonehearth_expanded_quest_storage_bulletin_gone'), 'live'), quest_case({}, 'live')
   expect(ace_l.status and ace_l.status:find('off', 1, true) and fix_l.status == nil, '82: switch 0 off, on by default: ' .. tostring(ace_l.status) .. ' / ' .. tostring(fix_l.status))
   expect(ace_l.result == 'ok' and fix_l.result == 'ok' and ace_l.rows == 'req_1=fullyCached' and fix_l.rows == ace_l.rows and fix_l.events == 1 and ace_l.events == 1,
          '82: a live bulletin: the same row and event (' .. ace_l.rows .. ' / ' .. fix_l.rows .. ')')
   local ace_0, fix_0 = quest_case(off('stonehearth_expanded_quest_storage_bulletin_gone'), 'none'), quest_case({}, 'none')
   expect(ace_0.result == 'ok' and fix_0.result == 'ok' and fix_0.events == ace_0.events and fix_0.rows == '', '82: no bulletin: as ACE')
   for _, kind in ipairs({ 'data', 'dead_tracked' }) do
      local ace, fix = quest_case(off('stonehearth_expanded_quest_storage_bulletin_gone'), kind), quest_case({}, kind)
      if kind == 'data' and ace.result == 'ok' then
         -- ACE 0.9.6.22 checks bulletin.add_i18n_data itself, so a plain data table is skipped; a destroyed (tracked)
         -- bulletin still raises there (below), so the fix stays needed
         expect(ace.quantity == 2 and ace.satisfied and ace.events == 1 and ace.rows == '', '82 (data): ACE 0.9.6.22 skips it itself (events ' .. ace.events .. ')')
      else
         expect(ace.result:find('^error') and ace.quantity == 2 and ace.satisfied and ace.events == 0,
                '82 (' .. kind .. '): ACE raises after counting, no all-requirements event: ' .. ace.result)
      end
      expect(fix.result == 'ok' and fix.quantity == 2 and fix.satisfied and fix.events == 1 and fix.rows == '',
             '82 (' .. kind .. '): fixed: no row, quantity / satisfied / event as ACE (' .. fix.result .. ', events ' .. fix.events .. ')')
   end
   local ace_d, fix_d = quest_case(off('stonehearth_expanded_quest_storage_bulletin_gone'), 'destroyed'), quest_case({}, 'destroyed')
   expect(ace_d.result == 'ok' and ace_d.rows == 'req_1' and fix_d.result == 'ok' and fix_d.rows == '' and fix_d.events == 1,
          '82 (destroyed bulletin): ACE writes into it; fixed: not (' .. ace_d.rows .. ' / ' .. fix_d.rows .. ')')
   local sd = quest_case({}, 'live', shifted(A .. '/components/quest_storage/quest_storage_component.lua'))
   expect(stood_down(sd.status), '82: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- The other mod (2026-12-12): its fix (a cost fix of another bug) installs in either order; ours is the outer guard over it
   for _, when in ipairs({ 'first', 'after' }) do
      local g = quest_case({}, 'dead_tracked', nil, { v1032 = when })
      expect(g.status == nil and logs():find('quest_storage_bulletin_gone: with another mod\'s fix present: applied at the first game loop, after that mod\'s install, over that mod\'s cost fix', 1, true) ~= nil,
             '82 (the twin ' .. when .. '): applied over the twin at the first game loop (' .. tostring(g.status) .. ')')
      expect(g.result == 'ok' and g.quantity == 2 and g.satisfied and g.events == 1 and g.rows == '' and g.v1032 == 0,
             '82 (the twin ' .. when .. '): a gone bulletin: ours answers, the twin not reached (' .. g.result .. ', ' .. g.v1032 .. ')')
      local l = quest_case({}, 'live', nil, { v1032 = when })
      expect(l.result == 'ok' and l.rows == 'req_1=fullyCached' and l.events == 1 and l.v1032 == 1,
             '82 (the twin ' .. when .. '): a live bulletin goes through the twin (' .. l.rows .. ', ' .. l.v1032 .. ')')
      if when == 'after' then expect(l.ace_at_other, '82 (the twin after): the other mod\'s install still found ACE\'s function in the slot') end
   end
   local x = quest_case({}, 'live', nil, { other = true })
   expect(stood_down(x.status), '82: another mod\'s function: not applied: ' .. tostring(x.status))
end

-- 83 ----------------------------------------------------------------------------------------------------------------------
local USF = 'stonehearth_ace/services/server/universal_storage/universal_storage.lua'
-- the storages model ACE's: activate makes _storage_filter_cache (ace_storage_component.lua 69), reset walks it (344-349);
-- inactive = a storage not activated yet: no such table, and ACE's walk raises
local function transfer_case(config, also67, ace_src, inactive)
   world(config)
   local US = load(A .. '/services/server/universal_storage/universal_storage.lua', USF, ace_src)
   W.modules['stonehearth_ace.services.server.universal_storage.universal_storage'] = US
   local fixes = load_mod()
   local s67 = 'not asked'
   if also67 then s67 = fixes.storage_dead_entries() end
   local status = fixes.universal_storage_transfer_typo()
   local added, resets = {}, {}
   local function storage(name, id)
      local comp = {
         add_item = function(_, item, force) added[#added + 1] = name .. ':' .. item._name .. (force and '!' or '') end,
         reset_storage_filter_caches = function(self)
            for _, cache in pairs(self._storage_filter_cache) do cache.passed = {} end
            resets[#resets + 1] = name
         end }
      if name ~= inactive then comp._storage_filter_cache = { { passed = { 1 } } } end
      return ent(name, { _id = id, _comps = { ['stonehearth:storage'] = comp } })
   end
   local function items(...) local t = {}; for _, nm in ipairs({ ... }) do t[#t + 1] = ent(nm) end; return t end
   local sa, sb = storage('us_a', 50), storage('us_b', 51)
   local us = setmetatable({ _queued_items = { [7] = items('log1', 'log2'), [8] = items('stone'), [9] = items('lost'), [10] = items('clay') },
                             _queued_destination_storage = { [7] = sa, [8] = sa, [10] = sb } }, { __index = US })   -- 9: its node never registered
   local result = outcome(pcall(us._transfer_all_queued_items, us))
   table.sort(added); table.sort(resets)
   return { status = status, s67 = s67, result = result, added = table.concat(added, ','), resets = table.concat(resets, ','),
            queues = next(us._queued_items) == nil and next(us._queued_destination_storage) == nil,
            n = stonehearth_expanded_ace._universal_storage_transfer_typo }
end
do
   local ace, fix = transfer_case(off('stonehearth_expanded_universal_storage_transfer_typo')), transfer_case({})
   expect(ace.status and ace.status:find('off', 1, true) and fix.status == nil, '83: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   local ADDED = 'us_a:log1!,us_a:log2!,us_a:stone!,us_b:clay!'
   expect(ace.result == 'ok' and ace.added == ADDED and ace.resets == '' and ace.queues,
          '83: ACE: items added, queues cleared, no filter cache reset (its loop never runs): ' .. ace.result .. ' [' .. ace.resets .. ']')
   expect(fix.result == 'ok' and fix.added == ADDED and fix.resets == 'us_a,us_b' and fix.queues,
          '83: fixed: the same items, one reset per filled storage (' .. fix.resets .. ')')
   local both = transfer_case({}, true)
   expect(both.s67 == nil and both.status == nil and both.resets == 'us_a,us_b', '83: together with PATCH 67: ' .. tostring(both.s67) .. ' / ' .. tostring(both.status))
   local sd = transfer_case({}, false, shifted(A .. '/services/server/universal_storage/universal_storage.lua'))
   expect(stood_down(sd.status), '83: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- nil guard (other0992-fixes): us_b has not activated yet (no filter caches): skipped, no error, us_a still reset
   local early = transfer_case({}, false, nil, 'us_b')
   expect(early.result == 'ok' and early.added == ADDED and early.resets == 'us_a' and early.queues
          and early.n and early.n.refreshed == 1 and early.n.not_active == 1,
          '83: a storage not activated yet is skipped without an error, the other reset (' .. early.result .. ' [' .. early.resets .. '])')
   local _, lines = logs():gsub('has no filter caches yet %(not activated%); nothing to refresh there %(1 times%)', '')
   expect(lines == 1, '83: one log line for the skipped storage (' .. lines .. ')')
end

-- 84 ----------------------------------------------------------------------------------------------------------------------
local CO_STOCK = 'stonehearth/components/workshop/craft_order.lua'
local CO_ACE = 'stonehearth_ace/monkey_patches/ace_craft_order.lua'
local function order_case(config, ace_src, pre)
   world(config)
   _G.class = ACE_CLASS                                               -- as in game: ACE's class library builds both
   local CO = load(K .. '/components/workshop/craft_order.lua', CO_STOCK)
   W.modules['stonehearth.components.workshop.craft_order'] = CO
   local ACO = load(A .. '/monkey_patches/ace_craft_order.lua', CO_ACE, ace_src)
   W.modules['stonehearth_ace.monkey_patches.ace_craft_order'] = ACO
   _G.class = class
   mixin(CO, ACO)
   if pre then pre(CO) end
   local status = load_mod().craft_order_self_list()
   local r = { status = status, list_changed = 0 }
   local list = { _on_order_list_changed = function() r.list_changed = r.list_changed + 1 end, remove_from_reserved_ingredients = function() end }
   local function order(id, name)
      return setmetatable({ _sv = { id = id, curr_crafters = {}, condition = { type = 'maintain' }, recipe = { recipe_name = name }, order_list = list },
                            _recipe = { recipe_name = name }, _desires = {}, __saved_variables = { mark_changed = function() end } }, { __index = CO })
   end
   local P, C1, C2 = order(1, 'fence'), order(2, 'planks'), order(3, 'pegs')
   local entries = { { order = C1, ingredient_per_craft = 2, parent_order = P }, { order = C2, ingredient_per_craft = 1, parent_order = P }, { order = P } }
   for _, e in ipairs(entries) do e.order:set_associated_orders(radiant.shallow_copy(entries)) end   -- as ace_craft_order_list.lua:352-354
   local function self_ref(o)
      for _, e in ipairs(o._sv.associated_orders or {}) do if e.order == o then return true end end
      return false
   end
   local function names(o)
      local l = o._sv.associated_orders
      if not l then return 'none' end
      local t = {}
      for _, e in ipairs(l) do t[#t + 1] = e.order._recipe.recipe_name end
      return table.concat(t, ',')
   end
   r.first = outcome(pcall(C1.destroy, C1))                          -- the planks are done
   r.c1, r.c1_self, r.p1, r.c2_1 = names(C1), self_ref(C1), names(P), names(C2)
   r.second = outcome(pcall(P.destroy, P))                           -- then the fence
   r.p, r.p_self, r.c2 = names(P), self_ref(P), names(C2)
   return r
end
do
   local ace, fix = order_case(off('stonehearth_expanded_craft_order_self_list')), order_case({})
   expect(ace.status and ace.status:find('off', 1, true) and fix.status == nil, '84: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.first == 'ok' and ace.second == 'ok' and ace.c1 == 'planks,pegs,fence' and ace.c1_self and ace.p == 'pegs,fence' and ace.p_self,
          '84: ACE: each destroyed order keeps its own list, itself included (' .. ace.c1 .. ' / ' .. ace.p .. ')')
   expect(fix.first == 'ok' and fix.second == 'ok' and fix.c1 == 'none' and not fix.c1_self and fix.p == 'none' and not fix.p_self,
          '84: fixed: a destroyed order\'s own list is dropped (' .. fix.c1 .. ' / ' .. fix.p .. ')')
   expect(fix.p1 == ace.p1 and fix.c2_1 == ace.c2_1 and ace.p1 == 'pegs,fence' and fix.c2 == ace.c2 and fix.list_changed == ace.list_changed and ace.list_changed == 2,
          '84: the live orders\' lists as ACE (' .. fix.p1 .. ' / ' .. fix.c2_1 .. ' / ' .. fix.c2 .. '), stock destroy ran twice in both')
   local sd = order_case({}, shifted(A .. '/monkey_patches/ace_craft_order.lua'))
   expect(stood_down(sd.status), '84: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- another mod loaded first (2026-12-12): its fix holds the destroy slot over ACE's (stand-in: our own counting pass-through in
   -- a chunk named like the other mod's file): ours takes ACE's destroy from ACE's module, the twin is never called, the result as above
   local v1237_calls = 0
   local function v1237(CO)
      CO.destroy = assert(loadstring('local f, note = ...; return function(...) note(); return f(...) end', '@aoc/patches/v1237_craftorderdead.lua'))(
            rawget(CO, '__user_destroy') or CO.destroy, function() v1237_calls = v1237_calls + 1 end)
   end
   local av = order_case({}, nil, v1237)
   expect(av.status == nil and logs():find('another mod loaded first: ours replaced its fix of the same bug over ACE\'s own destroy', 1, true) ~= nil, '84 (the twin first): applied over it: ' .. tostring(av.status))
   expect(av.first == 'ok' and av.second == 'ok' and av.c1 == 'none' and av.p == 'none' and av.p1 == fix.p1 and av.c2 == fix.c2
          and av.list_changed == fix.list_changed and v1237_calls == 0,
          '84 (the twin first): as the fix without the other mod, the twin never called (' .. av.c1 .. ' / ' .. av.p .. ' / ' .. v1237_calls .. ')')
   local om = order_case({}, nil, function(CO)
      CO.destroy = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/craft_order.lua'))(rawget(CO, '__user_destroy') or CO.destroy)
   end)
   expect(stood_down(om.status), '84: another mod\'s destroy: not applied: ' .. tostring(om.status))
end

-- registration: every new fix is in ORDER and APPLY -----------------------------------------------------------------------
do
   world({})
   local fixes = load_mod()
   local order_block = MOD_SRC:match('local ORDER = (%b{})') or ''
   local missing = {}
   for _, name in ipairs({ 'water_rain_evaporate', 'drop_off_delivery_gone', 'egg_hunt_nil_spot', 'party_destroy_patrol',
                           'crafter_info_no_population', 'quest_storage_bulletin_gone', 'universal_storage_transfer_typo', 'craft_order_self_list' }) do
      if type(fixes[name]) ~= 'function' or not order_block:find("'" .. name .. "'", 1, true) then missing[#missing + 1] = name end
   end
   expect(#missing == 0, 'all eight in APPLY and ORDER (missing: ' .. table.concat(missing, ', ') .. ')')
end

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

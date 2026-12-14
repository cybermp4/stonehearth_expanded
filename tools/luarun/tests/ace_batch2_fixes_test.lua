-- Offline test for stonehearth_expanded_ace PATCH 40-44, 46, 48, 49 + 51 (the other mod batch 2; all on by default since 2026-11-22) on the real
-- Workshop ACE 0.9.6.21b files (loaded under their real names, so the span checks see ACE's code), the stock files ACE mixes
-- into, and radiant's effect manager. Each case runs ACE's own code (switch 0) and the patched code (switch on) on the same mocks:
--  40 storage_rating_free     a storage whose matches are all reserved rates 0 (ACE: 1 / the best item's rating)
--  41 storage_lease_wake      a storage pick with every match reserved chooses again one game loop after a release;
--                             stop_thinking drops the wait
--  42 restock_wake_on_space   "has room again" re-offers the waiting items that pass that storage's filter (next game
--                             loop, once); "full" still fails the storage's errands; storage removal destroys the listener
--  43 restock_watchdog_spread the two watchdogs of an inventory start after distinct 1-29 minute offsets, then ACE's
--                             30-minute interval; destroy() before the start stops both; calendar method restored
--  44 best_item_consistent    a better item found after the search ran out is not replaced by the old item at the next
--                             exhausted(); an identical re-publish is skipped; once the plan has not started for
--                             best_item_restart_ms (default 15000 game ms) the next identical one goes through (issue 19); 0 = never
--  46 consumable_use_once     the consumable is destroyed before the use effect (ACE: after)
--  48 cistern_roof_recheck    a roof built / removed during rain changes the fill rate at the next game loop after the
--                             change in the terrain's water-tight region over its column (D.0 2026-12-12), else at the
--                             next 30-minute check; the other mod first: ACE's _startup back in place of its fix (stand-in);
--                             the tap state is not touched; the check stops with the rain
--  49 graze_needs_feed        the grazing filter turns down the seed (no feed data), keeps ACE's other answers, and the
--                             AI service's filter_from_key is restored
--  51 rabbit_chop_length      the two rabbit effects lose their typeless sound2 track; other effects untouched
-- Usage: luarun.exe <lua dll> ace_batch2_fixes_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir> <radiant dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = rating   PATCH 40 counts reserved items again: must FAIL;  realign   PATCH 44 does not realign: must FAIL
--   mutation = norestart  PATCH 44 never lets an identical result through: must FAIL
--   mutation = space    PATCH 42 ignores "has room again": must FAIL
--   mutation = destroyspan  PATCH 48 reads WSC.destroy again (ACE's class library's wrapper): must FAIL
--   mutation = roofall | roofnow | v368 | traceleak  PATCH 48: every change re-checks every cistern / at once in the trace /
--              keeps _startup / the trace stays after the rain: must FAIL
-- PATCH 48 also runs with WaterSpongeComponent built by ACE's own class library (<ACE dir>/radiant/lib/unclasslib.lua,
-- which ACE puts in place of radiant's, so in game every class() class is built by it): there a class's own destroy sits
-- at __user_destroy and WSC.destroy answers with the library's wrapper (83-89, 284-295).
local K, A, R, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
if MUTATION == 'rating' then mutate("                  if not stonehearth.ai:can_acquire_ai_lease(item, entity, owner_player_id) then\n                     reserved = reserved + 1\n                     return\n                  end\n", '')
elseif MUTATION == 'norestart' then mutate('if restart_ms <= 0 or t0 == nil or now() - t0 < restart_ms then', 'if true then')
elseif MUTATION == 'realign' then mutate('         self._best_item, self._best_rating = item, rating\n         self._stonehearth_expanded_rating = rating', '         self._stonehearth_expanded_rating = rating')
elseif MUTATION == 'space' then mutate('               else\n                  room_again(self, key)\n', '')
elseif MUTATION == 'destroyspan' then mutate("(rawget(WSC, '__user_destroy') or WSC.destroy)", 'WSC.destroy')
elseif MUTATION == 'roofall' then mutate("if not okb or b == nil or touches(b, self) then", "if true then")
elseif MUTATION == 'roofnow' then mutate("pending_loop = radiant.on_game_loop_once('stonehearth_expanded_ace cistern roof change', function()",
                                         "pending_loop = (function(_, f) f() end)('now', function()")
elseif MUTATION == 'v368' then mutate("if twin_holds(WSC._startup, 'v368_cistern.lua') then", "if false then")
elseif MUTATION == 'traceleak' then mutate("      if trace and next(raining_set) == nil then\n         trace:destroy()", "      if false then\n         trace:destroy()")
elseif MUTATION then error('unknown mutation') end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) end end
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
   return setmetatable(c, { __call = function(cls, ...)
      local o = setmetatable({}, cls)
      if cls.__init then cls.__init(o, ...) end
      return o
   end })
end
local function nop_logger()
   return setmetatable({}, { __index = function(t, k)
      if k == 'set_entity' or k == 'set_prefix' then return function(self) return self end end
      if k == 'is_enabled' then return function() return false end end
      return function() end
   end })
end
local function mixin(into, from) for k, v in pairs(from) do if type(v) == 'function' then into[k] = v end end end
local CONSTANTS = {
   ai = { RESERVATION_LEASE_NAME = 'ai_reservation' },
   inventory = { MAX_SIGNIFICANT_PATH_LENGTH = 64, MAX_COUNT_FOR_NOVEL_ITEMS = 1, MIN_COUNT_FOR_PLENTIFUL_ITEMS = 10,
                 restock_director = { FAILED_ITEM_REQUEUE_SHORT_DELAY = '5m', FAILED_ITEM_REQUEUE_DELAY = '10m', FAILED_ITEM_REQUEUE_BATCH_SIZE = 10,
                                      MAX_EXTRA_ITEMS = 4, ERRAND_CONSIDER_LEASE_DURATION_MS = 1000, ITEM_RATING_CACHE_RESET_INTERVAL_SEC = 60,
                                      ERRAND_VALIDITY_CACHE_EXPIRY_SEC = 20, MIN_CONCURRENT_ERRAND_LIMIT = 1,
                                      types = { RESTOCK = 'restock', INPUT_BIN = 'input_bin' } } },
   farming = {},
}

local W
local function ent(name, extra)
   local e = extra or {}
   e._name = name
   e._id = e._id or (#name * 977 + string.byte(name) + (W and #W.made or 0))
   if W then W.made[#W.made + 1] = e end
   function e:get_id() return self._id end
   if not e.is_valid then function e:is_valid() return self._valid ~= false end end
   if not e.get_component then function e:get_component(n) return self._comps and self._comps[n] end end
   if not e.get_uri then function e:get_uri() return self._uri or ('test:' .. self._name) end end
   if not e.get_player_id then function e:get_player_id() return self._player or 'player_1' end end
   return e
end
local PRE                                -- (the other mod cases) a function(W) run just before the mod file loads
local MID                                -- (the other mod cases) a function(W) run after the mod file loads, before the fixes apply
local function world(on, ace_cls)
   W = { log = {}, listen = {}, modules = {}, made = {}, loops = {}, events = {}, timers = {}, now = 0, calls = {}, lease_free = {},
         config = {}, json = {} }
   _G.stonehearth_expanded_ace, _G.aoc = nil, nil
   W.traces = {}
   _G.class = class
   _G._radiant = { om = { Entity = 'Entity' }, sim = { Path = 'Path', topology = { are_connected = function() return true end } },
                   csg = { Point3 = function(x, y, z) return { x = x, y = y, z = z } end, Cube3 = function() return {} end, Region3 = function() return {} end },
                   math = { get_default_rng = function() return { get_int = function(_, a) return a end } end },
                   queue = { PriorityQueue = function() local q = { items = {} }
                      function q:push(r, it) self.items[#self.items + 1] = it end
                      function q:get_size() return #self.items end
                      return q end } }
   local function on_loop(reason, fn)
      local h = { fn = fn, alive = true }
      W.loops[#W.loops + 1] = h
      return { destroy = function() h.alive = false end }
   end
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = nop_logger },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      get_realtime = function() return 0 end,
      on_game_loop_once = on_loop,
      set_realtime_interval = function() return { destroy = function() end } end,
      gamestate = { now = function() return W.gnow or 0 end },
      terrain = { is_supported = function() return true end,
                  get_terrain_component = function()                     -- PATCH 48: the water-tight region's delta trace
                     return { trace_water_tight_region_delta = function(_, name, cat)
                        local tr = { alive = true, name = name }
                        W.traces[#W.traces + 1] = tr
                        return { on_changed = function(self, fn) tr.fn = fn; return self end, destroy = function() tr.alive = false end }
                     end }
                  end },
      events = {
         listen = function(obj, ev, a, b)
            local fn = b and function(...) return b(a, ...) end or a
            if obj == radiant then
               W.listen[#W.listen + 1] = { ev = ev, fn = fn }
               return { destroy = function() end }
            end
            local l = { obj = obj, ev = ev, fn = fn, alive = true }
            W.events[#W.events + 1] = l
            return { destroy = function() l.alive = false end, _l = l }
         end,
         trigger = function(obj, ev, ...)
            for _, l in ipairs(W.events) do if l.alive and l.obj == obj and l.ev == ev then l.fn(...) end end
         end,
      },
      entities = {
         exists = function(e) return e ~= nil end, exists_in_world = function(e) return e ~= nil end,
         get_world_location = function(e) return e._loc end, get_world_grid_location = function(e) return e and e._loc end,
         get_item_quality = function() return 1 end,
         get_entity_data = function(e, key) return e._data and e._data[key] end,
         get_resource = function() return 10 end,
         get_player_id = function(e) return e:get_player_id() end,
         destroy_entity = function(e) W.calls[#W.calls + 1] = 'destroy ' .. e._name end,
      },
      resources = { load_json = function(path) return W.json and W.json[path] end },
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.modules[p] end },
   }
   radiant.events.trigger_async = radiant.events.trigger
   local NIL = {}
   _G.stonehearth = {
      constants = CONSTANTS,
      ai = { NIL = NIL, PREV = {}, ARGS = {}, ENTITY = {}, BACK = function() return {} end, CALL = function() return {} end,
             can_acquire_ai_lease = function(_, item) return W.lease_free[item] ~= false end,
             filter_from_key = function(self, ns, key, fn)
                W.filters = W.filters or {}
                local k = ns .. '|' .. tostring(key)
                if not W.filters[k] then W.filters[k] = fn end
                return W.filters[k]
             end,
             fast_call_filter_fn = function(_, fn, item) return fn(item) end,
             create_spatial_cache = function() end },
      calendar = {
         parse_duration = function(_, s) local m = tostring(s):match('^(%d+)m'); local h = tostring(s):match('^(%d+)h')
                             return m and tonumber(m) * 60 or (h and tonumber(h) * 3600) or tonumber(s) end,
         get_elapsed_time = function() return W.now end,
      },
      weather = { get_current_weather = function() return { is_rain = function() return W.rain end, get_humidity = function() return 0.5 end } end },
      terrain = { is_sheltered = function() return W.sheltered end },
      hydrology = { unregister_water_processor = function() end },
   }
   local cal = stonehearth.calendar
   local function add_timer(reason, d, fn, repeating)
      local t = { reason = reason, at = W.now + cal:parse_duration(d), d = cal:parse_duration(d), fn = fn, alive = true, repeating = repeating }
      W.timers[#W.timers + 1] = t
      return { destroy = function() t.alive = false end, _t = t }
   end
   function cal:set_timer(reason, d, fn) return add_timer(reason, d, fn, false) end
   function cal:set_interval(reason, d, fn) return add_timer(reason, d, fn, true) end
   stonehearth.ai.create_compound_action = function(_, base)
      local f = { _base_action = base, _activity_sequence = {} }
      function f:execute(name, args) self._activity_sequence[#self._activity_sequence + 1] = { name = name, args = args }; return self end
      function f:set_think_output() return self end
      return f
   end
   -- modules (the files ACE requires at their top)
   local stock_fb = {}
   local inventory_cls = {}
   W.director_made = 0
   local RD_STUB = function() W.director_made = W.director_made + 1; return { destroy = function() end, has_items_in_queue = function() return false end } end
   local REQ = {
      ['stonehearth.ai.actions.find_best_reachable_entity_by_type'] = stock_fb,
      ['stonehearth.services.server.inventory.inventory'] = inventory_cls,
      ['stonehearth.services.server.inventory.restock_director'] = RD_STUB,
      ['stonehearth.constants'] = CONSTANTS, constants = CONSTANTS,
      ['stonehearth.components.material.material'] = {}, ['stonehearth.lib.entity_forms.entity_forms_lib'] = {},
      ['stonehearth.services.server.inventory.nearby_item_search'] = {},
      ['stonehearth.ai.lib.consumables_lib'] = { use_consumable = function() return W.use_ok end,
                                                 get_consumable_data = function() return { use_effect = 'drink' } end },
      ['modules.effects.effect_tracks'] = {},
   }
   _G.require = function(name) local m = REQ[name]; if m == nil then error('unexpected require ' .. tostring(name)) end return m end
   local function load(path, name) return assert(loadstring(read(path), '@' .. name))() end
   -- 40
   W.FRS = load(A .. '/ai/actions/find_reachable_storage_containing_best_entity_type_action.lua', 'stonehearth_ace/ai/actions/find_reachable_storage_containing_best_entity_type_action.lua')
   W.modules['stonehearth/ai/actions/find_reachable_storage_containing_best_entity_type_action.lua'] = W.FRS
   -- 41
   local FETS = load(K .. '/ai/actions/find_entity_type_in_storage_action.lua', 'stonehearth/ai/actions/find_entity_type_in_storage_action.lua')
   mixin(FETS, load(A .. '/monkey_patches/ace_find_entity_type_in_storage_action.lua', 'stonehearth_ace/monkey_patches/ace_find_entity_type_in_storage_action.lua'))
   W.FETS = FETS
   W.modules['stonehearth/ai/actions/find_entity_type_in_storage_action.lua'] = FETS
   -- 42
   W.RD = load(A .. '/services/server/inventory/restock_director.lua', 'stonehearth_ace/services/server/inventory/restock_director.lua')
   W.modules['stonehearth.services.server.inventory.restock_director'] = W.RD
   -- 43
   mixin(inventory_cls, load(A .. '/monkey_patches/ace_inventory.lua', 'stonehearth_ace/monkey_patches/ace_inventory.lua'))
   W.INV = inventory_cls
   W.modules['stonehearth.services.server.inventory.inventory'] = inventory_cls
   -- 44
   mixin(stock_fb, load(A .. '/monkey_patches/ace_find_best_reachable_entity_by_type.lua', 'stonehearth_ace/monkey_patches/ace_find_best_reachable_entity_by_type.lua'))
   W.FB = stock_fb
   W.modules['stonehearth/ai/actions/find_best_reachable_entity_by_type.lua'] = stock_fb
   -- 46
   W.UEC = load(A .. '/ai/actions/use_equipped_consumable_action.lua', 'stonehearth_ace/ai/actions/use_equipped_consumable_action.lua')
   W.modules['stonehearth_ace/ai/actions/use_equipped_consumable_action.lua'] = W.UEC
   W.modules['stonehearth.ai.lib.consumables_lib'] = REQ['stonehearth.ai.lib.consumables_lib']
   -- 48 (ace_cls: built by ACE's class library, as in game)
   _G.class = ace_cls and ACE_CLASS or class
   W.WSC = load(A .. '/components/water_tools/water_sponge_component.lua', 'stonehearth_ace/components/water_tools/water_sponge_component.lua')
   _G.class = class
   W.modules['stonehearth_ace.components.water_tools.water_sponge_component'] = W.WSC
   -- 49
   W.GG = load(A .. '/ai/actions/pasture_animal/graze_on_grass_action.lua', 'stonehearth_ace/ai/actions/pasture_animal/graze_on_grass_action.lua')
   W.modules['stonehearth_ace/ai/actions/pasture_animal/graze_on_grass_action.lua'] = W.GG
   -- 50
   W.EM = load(R .. '/modules/effects/effect_manager.lua', 'radiant/modules/effects/effect_manager.lua')
   W.modules['radiant.modules.effects.effect_manager'] = W.EM

   if on ~= 'default' then                                         -- on by default since 2026-11-22: off is 0
      for _, name in ipairs({ 'storage_rating_free', 'storage_lease_wake', 'restock_wake_on_space', 'restock_watchdog_spread',
                              'best_item_consistent', 'consumable_use_once',
                              'cistern_roof_recheck', 'graze_needs_feed', 'rabbit_chop_length' }) do
         W.config['mods.stonehearth.stonehearth_expanded_' .. name] = on and 1 or 0
      end
   end
   if PRE then PRE(W) end
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace_server.lua'))()
   if MID then MID(W) end                                          -- (the other mod cases) the other mod's install: after our file load, before our apply
   local apply = stonehearth_expanded_ace._fixes
   for _, name in ipairs({ 'storage_rating_free', 'storage_lease_wake', 'restock_wake_on_space', 'restock_watchdog_spread',
                           'best_item_consistent', 'consumable_use_once',
                           'cistern_roof_recheck', 'graze_needs_feed', 'rabbit_chop_length' }) do
      local ok, why = pcall(apply[name])
      W.log[#W.log + 1] = name .. ': ' .. ((not ok and ('ERROR ' .. tostring(why))) or (why and ('NOT applied (' .. why .. ')')) or 'applied')
   end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function run_loops() local l = W.loops; W.loops = {}; for _, h in ipairs(l) do if h.alive then h.fn() end end end
local function fire_due(until_t)
   while true do
      local best
      for _, t in ipairs(W.timers) do if t.alive and t.at <= until_t and (not best or t.at < best.at) then best = t end end
      if not best then break end
      W.now = best.at
      if best.repeating then best.at = best.at + best.d else best.alive = false end
      best.fn()
   end
   W.now = until_t
end

local function applied(name, what)
   expect(has(name .. ': applied'), name .. ' applied ' .. what .. ': ' .. table.concat(W.log, ' / '))
end
world(true)
for _, name in ipairs({ 'storage_rating_free', 'storage_lease_wake', 'restock_wake_on_space', 'restock_watchdog_spread',
                        'best_item_consistent', 'consumable_use_once',
                        'cistern_roof_recheck', 'graze_needs_feed', 'rabbit_chop_length' }) do
   applied(name, 'on the Workshop ACE files')
end
world('default')
for _, name in ipairs({ 'storage_rating_free', 'storage_lease_wake', 'restock_wake_on_space', 'restock_watchdog_spread',
                        'best_item_consistent', 'consumable_use_once',
                        'cistern_roof_recheck', 'graze_needs_feed', 'rabbit_chop_length' }) do
   applied(name, 'by default')
end
world(false)
expect(has('storage_rating_free: NOT applied (off'), 'off with 0')

-- 40 ----------------------------------------------------------------------------------------------------------------------
local function storage_with(list)
   local comp = { eval_best_passing_item = function(_, filter, fn) for i, it in ipairs(list) do if fn(i, it) then return end end end }
   return ent('crate', { _comps = { ['stonehearth:storage'] = comp }, _loc = { x = 0 } })
end
local function rate(on, reserved_all, rating_fn, description)
   world(on)
   local a, b = ent('log_a'), ent('log_b')
   if reserved_all then W.lease_free[a], W.lease_free[b] = false, false else W.lease_free[a] = false end
   local out
   local ai = { set_think_output = function(_, o) out = o end }
   W.FRS._base_action.start_thinking(setmetatable({}, W.FRS._base_action), ai, ent('hauler'),
         { filter_fn = function() return true end, rating_fn = rating_fn, description = description })
   return out.storage_rating_fn(storage_with({ a, b }), ent('hauler'))
end
local half = function() return 0.5 end
expect(rate(false, true) == 1 and rate(true, true) == 0, 'PATCH 40: all reserved, no item rating: ACE 1, ours 0')
expect(rate(false, false) == 1 and rate(true, false) == 1, 'PATCH 40: one free match: 1 both')
expect(rate(false, true, half) == 0.5 and rate(true, true, half) == 0, 'PATCH 40: all reserved, item rating: ACE 0.5, ours 0')
expect(rate(true, false, half) == 0.5, 'PATCH 40: one free match with rating: 0.5')
-- ACE's gold-coin chain takes coins without a reservation: it keeps ACE's rating (2026-12-12, as the other mod's fix)
expect(rate(true, true, nil, 'stonehearth:loot:gold') == 1 and rate(false, true, nil, 'stonehearth:loot:gold') == 1
       and rate(true, true, nil, 'stonehearth:resources:wood') == 0, 'PATCH 40: the gold-coin chain keeps ACE\'s rating (reserved coins can still be taken)')
-- another mod loaded first (2026-12-12): its fix holds start_thinking (stand-in: our own counting pass-through in a chunk named
-- like the other mod's file): ours takes the slot, rates as above, the twin never called; another mod: not applied
do
   local v566_calls = 0
   PRE = function(W)
      local B = W.FRS._base_action
      B.start_thinking = assert(loadstring('local f, note = ...; return function(...) note(); return f(...) end', '@aoc/patches/v566_fix.lua'))(
            B.start_thinking, function() v566_calls = v566_calls + 1 end)
   end
   local r1, line1 = rate(true, true), has('storage_rating_free: applied') and has('with a free match; another mod loaded first: ours replaced its fix of the same bug)')
   local r2 = rate(true, false, half)
   PRE = function(W)
      local B = W.FRS._base_action
      B.start_thinking = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/frs.lua'))(B.start_thinking)
   end
   world(true)
   local other = has('storage_rating_free: NOT applied (FindReachableStorageContainingBestEntityType is not the ACE')
   PRE = nil
   expect(line1 and r1 == 0 and r2 == 0.5 and v566_calls == 0, 'PATCH 40 (the twin first): ours takes the slot, rates 0 / 0.5, the twin never called (' .. v566_calls .. ')')
   expect(other, 'PATCH 40: another mod\'s start_thinking: not applied')
end

-- 41 ----------------------------------------------------------------------------------------------------------------------
local function pick(on, stop_first)
   world(on)
   local i1, i2 = ent('plank_1'), ent('plank_2')
   W.lease_free[i1], W.lease_free[i2] = false, false
   local outs = {}
   local ai = { CURRENT = { self_reserved = {} }, set_think_output = function(_, o) outs[#outs + 1] = o.item._name end,
                set_debug_progress = function() end, set_utility = function() end }
   local storage = storage_with({ i1, i2 })
   local act = setmetatable({}, W.FETS)
   local args = { storage = storage, filter_fn = function() return true end, ignore_reserved_from_self = true }
   W.FETS.start_thinking(act, ai, ent('hauler'), args)
   local before = #outs
   W.lease_free[i2] = true
   radiant.events.trigger(i2, 'stonehearth:lease_released_entity_provider', { lease_name = 'ai_reservation' })
   local sync = #outs
   if stop_first and act.stop_thinking then act:stop_thinking(ai, nil, args) end
   run_loops()
   local live = 0
   for _, l in ipairs(W.events) do if l.alive then live = live + 1 end end
   return before, sync, table.concat(outs, ','), live
end
local b0, s0, o0 = pick(false)
local b1, s1, o1, live1 = pick(true)
expect(b0 == 0 and o0 == '', 'PATCH 41: ACE: no output, no wake: ' .. o0)
expect(b1 == 0 and s1 == 0 and o1 == 'plank_2' and live1 == 0, 'PATCH 41: woken one loop after the release, picks plank_2, no listener left: ' .. o1 .. ' / ' .. tostring(live1))
local _, _, o2, live2 = pick(true, true)
expect(o2 == '' and live2 == 0, 'PATCH 41: stop_thinking before the loop: no output, no listener: ' .. o2)
-- another mod loaded first (2026-12-12): its fix holds start_thinking and adds stop_thinking (stand-ins: our own counting
-- pass-throughs in a chunk named like the other mod's file): ours replaces both, the case above as ours, the twin never called
do
   local v1048_calls = 0
   local mk = assert(loadstring('local f, note = ...; return function(...) note(); if f then return f(...) end end', '@aoc/patches/v1048_leasewake.lua'))
   PRE = function(W)
      _G.aoc = {}
      W.FETS.start_thinking = mk(W.FETS.start_thinking, function() v1048_calls = v1048_calls + 1 end)
      W.FETS.stop_thinking = mk(nil, function() v1048_calls = v1048_calls + 1 end)
   end
   local b3, s3, o3, live3 = pick(true)
   local line = has('storage_lease_wake: applied') and has('instead of idling; another mod loaded first: ours replaced its fix of the same bug)')
   local _, _, o4, live4 = pick(true, true)
   PRE = function(W)
      W.FETS.start_thinking = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/fets.lua'))(W.FETS.start_thinking)
   end
   world(true)
   local other = has('storage_lease_wake: NOT applied (FindEntityTypeInStorage is not the ACE')
   PRE = nil
   expect(line and b3 == 0 and s3 == 0 and o3 == 'plank_2' and live3 == 0 and o4 == '' and live4 == 0 and v1048_calls == 0,
          'PATCH 41 (the twin first): ours replaces it, woken one loop after the release, stop drops the wait, the twin never called (' .. o3 .. ', ' .. v1048_calls .. ')')
   expect(other, 'PATCH 41: another mod\'s start_thinking: not applied')
end

-- 42 ----------------------------------------------------------------------------------------------------------------------
local function director(on)
   world(on)
   local rd = setmetatable({ _player_id = 'p', _storage_filters = {}, _storages_by_filter = {}, _errands = {}, _failed_items = {},
      _reconsidering_items = {}, _covered_items = {}, _item_quality_cache = {}, _started = true,
      _is_storage_predicate = function() return true end, _inventory = { container_for = function() return nil end },
      _restockable_items_queue = _radiant.queue.PriorityQueue(), _restockable_high_quality_items_queue = _radiant.queue.PriorityQueue() }, W.RD)
   rd._filter_to_key = function() return 'logs' end
   rd._filter_to_filter_fn = function() return function(item) return item._log == true end end
   rd._ensure_started = function() end
   rd._ensure_stopped = function() end
   rd._rate_item = function() return 1 end
   rd._generate_next_errand = function() W.calls[#W.calls + 1] = 'generate' end
   rd._on_errand_failed = function(self, id) W.calls[#W.calls + 1] = 'failed ' .. id; self._errands[id] = nil end
   local storage_comp = { get_filter = function() return {} end, get_prioritize_restocking_high_quality = function() return false end }
   local storage = ent('chest', { _comps = { ['stonehearth:storage'] = storage_comp } })
   function storage:get(n) return self._comps[n] end
   rd:_on_storage_added(storage)
   run_loops(); W.calls = {}
   local f1, f2 = ent('oak_log', { _log = true }), ent('stone', { _log = false })
   rd._failed_items[f1:get_id()] = f1
   rd._failed_items[f2:get_id()] = f2
   radiant.events.trigger(storage, 'stonehearth:storage:fullness_changed', false)
   local sync_moved = rd._failed_items[f1:get_id()] == nil
   radiant.events.trigger(storage, 'stonehearth:storage:fullness_changed', false)  -- a second event in the same tick
   run_loops(); run_loops()
   local result = { sync = sync_moved, f1 = rd._failed_items[f1:get_id()] == nil, f2 = rd._failed_items[f2:get_id()] ~= nil,
                    queued = rd._restockable_items_queue:get_size(), calls = table.concat(W.calls, ',') }
   rd._errands[7] = { storage = storage }
   W.calls = {}
   radiant.events.trigger(storage, 'stonehearth:storage:fullness_changed', true)
   result.full = table.concat(W.calls, ',')
   rd:_on_storage_removed(storage:get_id())
   local live = 0
   for _, l in ipairs(W.events) do if l.alive and l.obj == storage then live = live + 1 end end
   result.live = live
   return result
end
local d0, d1 = director(false), director(true)
expect(not d0.f1 and d0.queued == 0, 'PATCH 42: ACE ignores "has room again"')
expect(not d1.sync and d1.f1 and d1.f2 and d1.queued == 1 and d1.calls == 'generate', 'PATCH 42: next loop: the matching item offered once, the other stays: ' .. d1.calls .. ' q' .. d1.queued)
expect(d0.full == 'failed 7' and d1.full == 'failed 7', 'PATCH 42: "full" still fails the storage\'s errands (' .. d1.full .. ')')
expect(d0.live == 0 and d1.live == 0, 'PATCH 42: storage removal destroys the listener')

-- 43 ----------------------------------------------------------------------------------------------------------------------
local function watchdogs(on, destroy_early)
   world(on)
   local inv = setmetatable({ _restock_directors = {}, _restock_director_watchdogs = {}, get_player_id = function() return 'player_1' end }, { __index = W.INV })
   local own = stonehearth.calendar.set_interval
   inv:_create_restock_directors()
   W.restored = stonehearth.calendar.set_interval == own
   local starts = {}
   for _, t in ipairs(W.timers) do starts[#starts + 1] = string.format('%s@%d%s', t.repeating and 'interval' or 'timer', t.at, t.alive and '' or 'x') end
   if destroy_early then for _, w in pairs(inv._restock_director_watchdogs) do w:destroy() end end
   fire_due(1800 * 3)
   local intervals = 0
   for _, t in ipairs(W.timers) do if t.repeating and t.alive then intervals = intervals + 1 end end
   return table.concat(starts, ' '), intervals, W.restored
end
local w0, n0 = watchdogs(false)
local w1, n1, restored = watchdogs(true)
local _, n2 = watchdogs(true, true)
expect(w0 == 'interval@1800 interval@1800', 'PATCH 43: ACE: both at 30 min: ' .. w0)
local t1, t2 = w1:match('^timer@(%d+) timer@(%d+)$')
expect(t1 and t2 and t1 ~= t2 and tonumber(t1) >= 60 and tonumber(t1) <= 1740 and tonumber(t2) >= 60 and tonumber(t2) <= 1740,
       'PATCH 43: two distinct start offsets of 1-29 minutes: ' .. w1)
expect(n1 == 2, 'PATCH 43: both intervals running after their offsets')
expect(n2 == 0, 'PATCH 43: destroy() before the start stops both')
expect(restored, "PATCH 43: the calendar's set_interval is its own again after the call")
-- another mod loaded first (2026-12-12): its fix wraps the factory (stand-in: our own pass-through in a chunk named like the other mod's
-- file that counts whether the calendar had its own set_interval field when it was called; the calendar's methods sit in
-- its class, as in game): ours goes over it, the field is there, the watchdogs are spread as above
do
   local handed, alone = 0, 0
   PRE = function(W)
      _G.aoc = {}
      local cal = stonehearth.calendar
      local CAL = {}
      for k, v in pairs(cal) do CAL[k] = v end
      for k in pairs(CAL) do cal[k] = nil end
      setmetatable(cal, { __index = CAL })
      W.INV._create_restock_directors = assert(loadstring(
            'local f, a, b = ...; return function(self, ...) if rawget(stonehearth.calendar, "set_interval") ~= nil then a() else b() end; return f(self, ...) end',
            '@aoc/patches/v288_dephase.lua'))(W.INV._create_restock_directors, function() handed = handed + 1 end, function() alone = alone + 1 end)
   end
   local w3, n3, restored3 = watchdogs(true)
   local line = has('restock_watchdog_spread: applied') and has('at different times; another mod loaded first: ours goes over its fix of the same bug')
   PRE = function(W)
      W.INV._create_restock_directors = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/inv.lua'))(W.INV._create_restock_directors)
   end
   world(true)
   local other = has('restock_watchdog_spread: NOT applied (Inventory._create_restock_directors is not the ACE')
   PRE = nil
   local u1, u2 = w3:match('^timer@(%d+) timer@(%d+)$')
   expect(line and u1 and u2 and u1 ~= u2 and n3 == 2 and restored3 and handed == 1 and alone == 0,
          'PATCH 43 (the twin first): ours over it, the twin hands over, spread offsets ' .. w3 .. ' (handed ' .. handed .. ', alone ' .. alone .. ')')
   expect(other, 'PATCH 43: another mod\'s factory: not applied')
end

-- 44 ----------------------------------------------------------------------------------------------------------------------
local function best(on, restart)
   -- (the switch is read when the fix is applied, inside world(): set it before, through PRE)
   if restart ~= nil then PRE = function(w) w.config['mods.stonehearth.stonehearth_expanded_best_item_restart_ms'] = restart end end
   world(on)
   PRE = nil
   local consider, exhausted
   local finder = { find_reachable_entity_type = function(_, loc, filter, c, opts) consider, exhausted = c, opts.exhausted_cb; return { destroy = function() end } end }
   local walker = ent('walker')
   function walker:add_component() return finder end
   local log = {}
   local ai = { CURRENT = { self_reserved = {}, location = { x = 0 } }, set_debug_progress = function() end,
                set_think_output = function(_, o) log[#log + 1] = 'set ' .. o.item._name .. ' ' .. o.rating end,
                clear_think_output = function() log[#log + 1] = 'clear' end, set_utility = function() end }
   local ratings = {}
   local args = { filter_fn = function() return true end, rating_fn = function(item) return ratings[item] end, max_items_to_examine = 3, description = 'test' }
   local act = setmetatable({}, { __index = W.FB })
   W.FB.start_thinking(act, ai, walker, args)
   run_loops()
   local A_, B_, C_, D_ = ent('item_a'), ent('item_b'), ent('item_c'), ent('item_d')
   ratings[A_], ratings[B_], ratings[C_], ratings[D_] = 0.5, 0.8, 0.1, 0.2
   consider(A_); exhausted(); consider(B_); consider(C_); consider(D_)
   -- issue 19: the plan has not started; 14.999 game s later the repeat is still skipped, at 15 s it goes through (a
   -- restart of the later steps, as in ACE), and the next one is skipped again until another 15 s have passed
   W.gnow = 14999; exhausted()
   W.gnow = 15000; exhausted(); exhausted()
   W.gnow = 29999; exhausted()
   W.gnow = 30000; exhausted()
   return table.concat(log, ', ')
end
local e0, e1, e2 = best(false), best(true), best(true, 0)
expect(e0 == 'set item_a 0.5, clear, set item_b 0.8, clear, set item_a 0.8, clear, set item_a 0.8, clear, set item_a 0.8, clear, set item_a 0.8, clear, set item_a 0.8, clear, set item_a 0.8',
       'PATCH 44: ACE publishes the old item with the new rating, at every repeat: ' .. e0)
expect(e1 == 'set item_a 0.5, clear, set item_b 0.8, clear, set item_b 0.8, clear, set item_b 0.8',
       'PATCH 44: ours keeps item_b, skips identical re-publishes, restarts a plan not started for 15 game s: ' .. e1)
expect(e2 == 'set item_a 0.5, clear, set item_b 0.8', 'PATCH 44 with best_item_restart_ms = 0: never restarts (1.1.0): ' .. e2)

-- 46 ----------------------------------------------------------------------------------------------------------------------
local function drink(on, usable)
   world(on)
   W.use_ok = usable
   local potion = ent('potion')
   local drinker = ent('drinker', { _comps = { ['stonehearth:equipment'] = { get_item_in_slot = function() return potion end } } })
   local ai = { execute = function(_, n, a) W.calls[#W.calls + 1] = 'effect ' .. a.effect end }
   W.UEC.run(setmetatable({}, W.UEC), ai, drinker, {})
   return table.concat(W.calls, ', ')
end
expect(drink(false, true) == 'effect drink, destroy potion', 'PATCH 46: ACE destroys after the effect: ' .. drink(false, true))
expect(drink(true, true) == 'destroy potion, effect drink', 'PATCH 46: ours destroys first: ' .. drink(true, true))
expect(drink(true, false) == '' and drink(false, false) == '', 'PATCH 46: not usable: nothing, as ACE')

-- 48 ----------------------------------------------------------------------------------------------------------------------
local function cistern(on, ace_cls)
   world(on, ace_cls)
   W.rain, W.sheltered = true, false
   local sponge = setmetatable({ _json = { output_rate = 10, height_offset = 0 }, _rainfall_based = true, _sv = {},
                                 _entity = ent('cistern', { _loc = { x = 0, y = 5, z = 0 } }),
                                 __saved_variables = { mark_changed = function() end } }, { __index = W.WSC })
   sponge._update_commands = function() end
   sponge._update_effects = function() end
   sponge._destroy_output_waterfall_channel = function() end
   sponge._stop_effects = function() end
   local rates = {}
   sponge:_update_weather()
   rates[#rates + 1] = sponge:get_output_rate()
   sponge._sv.input_enabled, sponge._sv.output_enabled = false, false       -- the player closed the tap
   W.sheltered = true                                                    -- a roof is built during the rain
   fire_due(1800)
   rates[#rates + 1] = sponge:get_output_rate()
   W.sheltered = false
   fire_due(3600)
   rates[#rates + 1] = sponge:get_output_rate()
   local tap = tostring(sponge._sv.input_enabled) .. '/' .. tostring(sponge._sv.output_enabled)
   W.rain = false
   sponge:_update_weather()                                              -- the rain ends (weather listener)
   local live = 0
   for _, t in ipairs(W.timers) do if t.alive then live = live + 1 end end
   return table.concat(rates, ' '), tap, live
end
local r0, tap0 = cistern(false)
local r1, tap1, live1c = cistern(true)
expect(r0 == '5 5 5', 'PATCH 48: ACE keeps the rate through the rain: ' .. r0)
expect(r1 == '5 0 5' and tap1 == 'false/false' and live1c == 0, 'PATCH 48: roof noticed at the checks, tap untouched, check stops with the rain: ' .. r1 .. ' ' .. tap1 .. ' ' .. live1c)
-- the same with ACE's class library (as in game)
world(false, true)
local wsc_info = debug.getinfo(W.WSC.destroy, 'S')
expect(rawget(W.WSC, 'destroy') == nil and wsc_info.source:find('unclasslib', 1, true) ~= nil
       and debug.getinfo(rawget(W.WSC, '__user_destroy'), 'S').linedefined == 95,
       'PATCH 48 (ACE class library): the emulation has ACE\'s destroy at __user_destroy and the wrapper at destroy: ' .. tostring(wsc_info.source))
world(true, true)
expect(has('cistern_roof_recheck: applied'), 'PATCH 48 applied with ACE\'s class library: ' .. table.concat(W.log, ' / '))
local r2, tap2, live2c = cistern(true, true)
expect(r2 == '5 0 5' and tap2 == 'false/false' and live2c == 0, 'PATCH 48 (ACE class library): same as above: ' .. r2 .. ' ' .. tap2 .. ' ' .. live2c)
-- destroy during the rain: the roof check stops and ACE's own destroy still runs, once (plain class and ACE's library)
local function cistern_destroy(on, ace_cls)
   world(on, ace_cls)
   W.rain, W.sheltered = true, false
   local calls = {}
   local sponge = setmetatable({ _json = { output_rate = 10, height_offset = 0 }, _rainfall_based = true, _sv = {},
                                 _entity = ent('cistern', { _loc = { x = 0, y = 5, z = 0 } }),
                                 __saved_variables = { mark_changed = function() end } }, W.WSC)
   sponge._update_commands = function() end
   sponge._update_effects = function() end
   sponge._weather_listener = { destroy = function() calls[#calls + 1] = 'weather' end }
   sponge._stop_effects = function() calls[#calls + 1] = 'effects' end
   sponge._destroy_output_waterfall_channel = function() calls[#calls + 1] = 'channel' end
   sponge:_update_weather()
   local function live() local k = 0; for _, t in ipairs(W.timers) do if t.alive then k = k + 1 end end return k end
   local before = live()
   sponge:destroy()
   return before .. '/' .. live() .. ' ' .. table.concat(calls, ' ') .. ' ' .. tostring(sponge._weather_listener == nil)
end
for _, case in ipairs({ { false, false, '0/0 weather effects channel true' }, { true, false, '1/0 weather effects channel true' },
                        { false, true, '0/0 weather effects channel true' }, { true, true, '1/0 weather effects channel true' } }) do
   local got = cistern_destroy(case[1], case[2])
   expect(got == case[3], 'PATCH 48 destroy (on=' .. tostring(case[1]) .. ', ACE class library=' .. tostring(case[2]) .. '): check stopped, ACE\'s destroy ran once: ' .. got)
end

-- at the roof change (D.0 2026-12-12): the water-tight region's delta trace marks the raining cisterns whose column the
-- change's bounds reach (its own and the next ones, up to 16 above); they are checked at the next game loop
local function roof_change(x0, y0, z0, x1, y1, z1)                     -- bounds: min inclusive, max exclusive (Cube3)
   for _, tr in ipairs(W.traces) do
      if tr.alive and tr.fn then
         tr.fn({ get_bounds = function() return { min = { x = x0, y = y0, z = z0 }, max = { x = x1, y = y1, z = z1 } } end })
      end
   end
end
local function cistern_event(on, ace_cls)
   world(on, ace_cls)
   W.rain, W.sheltered = true, false
   local sponge = setmetatable({ _json = { output_rate = 10, height_offset = 0 }, _rainfall_based = true, _sv = {},
                                 _entity = ent('cistern', { _loc = { x = 0, y = 5, z = 0 } }),
                                 __saved_variables = { mark_changed = function() end } }, { __index = W.WSC })
   sponge._update_commands = function() end
   sponge._update_effects = function() end
   local rates = {}
   local function rate() rates[#rates + 1] = sponge:get_output_rate() end
   sponge:_update_weather()
   rate()
   W.sheltered = true
   roof_change(-3, 9, -3, 4, 10, 4)                                     -- a roof over it
   rate()                                                               -- (not yet: the next game loop)
   run_loops()
   rate()
   W.sheltered = false
   roof_change(40, 9, 40, 45, 10, 45)                                   -- far away: not checked (the roof stays noticed)
   run_loops()
   rate()
   roof_change(1, 7, 1, 2, 8, 2)                                        -- over the next column: checked (roof gone)
   run_loops()
   rate()
   W.sheltered = true
   roof_change(0, 0, 0, 1, 4, 1)                                        -- below it: not checked
   run_loops()
   rate()
   fire_due(1800)                                                       -- the 30-minute check still sees it
   rate()
   local made = #W.traces
   W.rain = false
   sponge:_update_weather()                                             -- the rain ends
   local live = 0
   for _, tr in ipairs(W.traces) do if tr.alive then live = live + 1 end end
   for _, t in ipairs(W.timers) do if t.alive then live = live + 1 end end
   return table.concat(rates, ' '), made, live
end
do
   local r0, m0 = cistern_event(false)
   expect(r0 == '5 5 5 5 5 5 5' and m0 == 0, 'PATCH 48 off: ACE keeps the rate through the rain, no trace: ' .. r0 .. ' / ' .. m0)
   for _, cls in ipairs({ false, true }) do
      local r1, m1, live1 = cistern_event(true, cls)
      expect(r1 == '5 5 0 0 5 5 0' and m1 == 1 and live1 == 0,
             'PATCH 48 (ACE class library ' .. tostring(cls) .. '): a roof change over the column is noticed at the next game loop, others not, the 30-minute check stays, trace and check gone with the rain: '
             .. r1 .. ' / traces ' .. m1 .. ' / live ' .. live1)
   end
   -- another mod loaded first: its fix holds _startup (a stand-in of ours in a chunk named like its file): ACE's _startup back
   local v368_calls = 0
   MID = function(W)
      _G.aoc = {}
      W.WSC._startup = assert(loadstring('local f, note = ...; return function(...) note(); return f(...) end', '@aoc/patches/v368_cistern.lua'))(
            W.WSC._startup, function() v368_calls = v368_calls + 1 end)
   end
   local r2, m2, live2 = cistern_event(true, true)
   local i = debug.getinfo(W.WSC._startup, 'S')
   local took = has('ours took WaterSpongeComponent:_startup back from its fix of the same bug (v368_cistern.lua)') and i.linedefined == 170
         and i.source:find('water_sponge_component', 1, true) ~= nil
   expect(took and r2 == '5 5 0 0 5 5 0' and v368_calls == 0,
          'PATCH 48 (the twin first): ACE\'s _startup back in its slot, the same as ours alone: ' .. r2 .. ' / ' .. tostring(took))
   PRE = function(W) W.WSC._startup = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/sponge.lua'))(W.WSC._startup) end
   world(true, true)
   local kept = has('another mod loaded first: its fix keeps WaterSpongeComponent:_startup') and debug.getinfo(W.WSC._startup, 'S').source:find('v368', 1, true) ~= nil
   PRE, MID = nil, nil
   expect(kept, 'PATCH 48 (the twin first over another mod\'s _startup): the twin keeps the slot, said in the log: ' .. table.concat(W.log, ' / '))
end

-- 49 ----------------------------------------------------------------------------------------------------------------------
local function graze(on)
   world(on)
   local animal = ent('sheep', { _player = 'player_1', _loc = { distance_to_squared = function() return 1 end } })
   local act = setmetatable({}, { __index = W.GG._base_action })
   act._rethink = function() end
   local own = stonehearth.ai.filter_from_key
   W.GG._base_action.start_thinking(act, {}, animal, {})
   local restored = stonehearth.ai.filter_from_key == own
   local f = act._food_filter_fn
   local function food(uri, feed, player) return ent('food', { _uri = uri, _data = feed and { ['stonehearth:animal_feed'] = { calorie_gain = 1 } } or nil, _player = player or 'player_1' }) end
   return table.concat({ tostring(f(food('stonehearth_ace:terrain:pasture_grass', true))), tostring(f(food('stonehearth_ace:terrain:pasture_grass:seed', false))),
                         tostring(f(food('stonehearth_ace:terrain:pasture_grass', true, 'player_2'))), tostring(f(food('stonehearth:berry', true))) }, ' '),
          restored
end
local g0, g1, left = graze(false), graze(true)
g1, left = graze(true)
expect(g0 == 'true true false false', 'PATCH 49: ACE takes the seed: ' .. g0)
expect(g1 == 'true false false false', 'PATCH 49: ours turns the seed down, the rest as ACE: ' .. g1)
expect(left == true, "PATCH 49: the AI service's filter_from_key is its own again after start_thinking")

-- 50 ----------------------------------------------------------------------------------------------------------------------
local function chop(on)
   world(on)
   local root = '/stonehearth/data/rigs/entities/rabbit_biped/effects/'
   local function eff(sound2) return { tracks = { animation = { type = 'animation_effect' }, sound = { type = 'sound_effect', start_time = 666, duration = 700 }, sound2 = sound2 } } end
   W.json = { [root .. 'chop_block_2.json'] = eff({ start_time = 1750 }), [root .. 'chop_block_3.json'] = eff({ start_time = 1325 }),
              [root .. 'chop_block_1.json'] = eff({ start_time = 900 }), ['/stonehearth/data/rigs/entities/humans/effects/chop_block_2.json'] = eff({ start_time = 1750 }),
              [root .. 'chop_typed.json'] = eff({ type = 'sound_effect', start_time = 10 }) }
   local em = setmetatable({ _effects_root = root }, { __index = W.EM })
   local human = setmetatable({ _effects_root = '/stonehearth/data/rigs/entities/humans/effects/' }, { __index = W.EM })
   local out = {}
   for _, name in ipairs({ 'chop_block_2', 'chop_block_3', 'chop_block_1', 'chop_typed' }) do
      out[#out + 1] = name .. '=' .. tostring(em:get_effect_json(name).tracks.sound2 ~= nil)
   end
   out[#out + 1] = 'human=' .. tostring(human:get_effect_json('chop_block_2').tracks.sound2 ~= nil)
   return table.concat(out, ' ')
end
expect(chop(false) == 'chop_block_2=true chop_block_3=true chop_block_1=true chop_typed=true human=true', 'PATCH 51: ACE keeps every track')
expect(chop(true) == 'chop_block_2=false chop_block_3=false chop_block_1=true chop_typed=true human=true', 'PATCH 51: only the two rabbit effects lose sound2: ' .. chop(true))

-- the shared ACE version compare (stonehearth_expanded_ace_server.lua, used by PATCH 207's version check) ----------------
do
   world(true)
   local cmp = stonehearth_expanded_ace._compare_versions
   expect(type(cmp) == 'function', 'version compare exposed')
   if type(cmp) == 'function' then
      for _, c in ipairs({ { '0.9.6.21b', '0.9.6.22', -1 }, { '0.9.6.22', '0.9.6.22', 0 }, { '0.9.6.23', '0.9.6.22', 1 },
                           { '0.9.7', '0.9.6.22', 1 }, { '0.9.6.21', '0.9.6.21b', -1 }, { '0.9.6.22a', '0.9.6.22', 1 },
                           { '1.0', '0.9.6.22', 1 }, { '0.9.6', '0.9.6.22', -1 }, { 'beta', '0.9.6.22', nil }, { '', '0.9.6.22', nil },
                           { '0.9..6', '0.9.6.22', nil } }) do
         expect(cmp(c[1], c[2]) == c[3], 'compare ' .. c[1] .. ' / ' .. c[2] .. ' = ' .. tostring(c[3]) .. ' (got ' .. tostring(cmp(c[1], c[2])) .. ')')
      end
   end
end

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

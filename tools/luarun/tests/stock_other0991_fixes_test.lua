-- Offline test for the stock half of the other mod (0.99.1) comparison fixes in stonehearth_expanded_bugfix_server.lua
-- (our notes), on the real stock 1.1.0.949 files loaded under their real names (so the span checks see
-- stock code) and radiant's real modules/entities.lua and lib/check.lua. The ACE runs load the stock files with ACE's own
-- class library (destroy kept as __user_destroy, as in an ACE game). Each part: switch off = stock's bug, default = fixed.
--  A remove_children_gone      entities.lua remove_all_children: a removal that destroys a sibling: stock raises (check)
--  B storage_filter_dead_item  storage_component.lua _filter_item: a destroyed item in the filter loop
--  C cancel_rescue_task        town.lua remove_previous_task_on_item + incapacitation_component.lua: Cancel, then Rescue
--  D combat_shuffle_offworld   combat_idle_shuffle_action.lua _choose_destination with a fighter not in the world
--  E join_combat_offworld      join_combat_action.lua _update_think_output with a member / the unit not in the world
--  F water_top_layer_height    water_component.lua _remove_from_region_impl: the top layer index drops, height stays
--  G reembark_reject_once      reembarkation_encounter.lua _on_reject twice / after yes
--  H sleep_alarm_sweep         goto_sleep_action.lua + the real calendar_service.lua, calendar_alarm.lua, binary_heap.lua:
--                              two game days of re-thinking hearthlings and other alarms; every alarm fires at the same
--                              step as in stock, the lists stay small; also with a sweep inside _fire_alarms
--  I calendar_whole_units      calendar_service.lua convert_to_date / get_converted_elapsed_time at whole units
--  J ladder_builder_requests   ladder_builder.lua destroy: the dead builder lets go of its requests, the same answers
--  K teleport_cooldown_alarm   teleportation_component.lua update_enabled: its midnight alarm over a 2-day cooldown
--  L hostility_memo_dead       population_faction.lua _get_threat_level: the memo of a town seeing many visitors die
--  M trade_release_once        trade.lua destroy after reject: the items released once
--  N trade_empty_request       trade.lua accept after a request taken back to nothing
--  O harvest_crop_gone         harvest_crop_adjacent.lua _harvest_one_time with the crop destroyed during the animation
--  Z defaults, switches off, changed spans, ACE (stand-downs + ACE class library), the other mod
-- Usage: luarun.exe <lua dll> stock_other0991_fixes_test.lua <stock stonehearth dir> <radiant dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> [mutation]   (mutations: see MUTATIONS below; each must FAIL)
local K, RAD, ACE, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILES = {   -- in load order (the calendar requires the alarm and the heap)
   { 'alarm', 'services/server/calendar/calendar_alarm.lua', 'services.server.calendar.calendar_alarm' },
   { 'heap', 'lib/algorithms/binary_heap.lua', 'lib.algorithms.binary_heap' },
   { 'calendar', 'services/server/calendar/calendar_service.lua', 'stonehearth.services.server.calendar.calendar_service' },
   { 'storage', 'components/storage/storage_component.lua', 'stonehearth.components.storage.storage_component' },
   { 'town', 'services/server/town/town.lua', 'stonehearth.services.server.town.town' },
   { 'incap', 'components/incapacitation/incapacitation_component.lua', 'stonehearth.components.incapacitation.incapacitation_component' },
   { 'shuffle', 'ai/actions/combat/combat_idle_shuffle_action.lua', 'stonehearth.ai.actions.combat.combat_idle_shuffle_action' },
   { 'join', 'ai/actions/combat/join_combat_action.lua', 'stonehearth.ai.actions.combat.join_combat_action' },
   { 'water', 'components/water/water_component.lua', 'stonehearth.components.water.water_component' },
   { 'reembark', 'services/server/game_master/controllers/encounters/reembarkation_encounter.lua', 'stonehearth.services.server.game_master.controllers.encounters.reembarkation_encounter' },
   { 'sleep', 'ai/actions/sleeping/goto_sleep_action.lua', 'stonehearth.ai.actions.sleeping.goto_sleep_action' },
   { 'ladder', 'services/server/build/ladder_builder.lua', 'stonehearth.services.server.build.ladder_builder' },
   { 'teleport', 'components/teleportation/teleportation_component.lua', 'stonehearth.components.teleportation.teleportation_component' },
   { 'faction', 'services/server/population/population_faction.lua', 'stonehearth.services.server.population.population_faction' },
   { 'trade', 'services/server/trade/trade.lua', 'stonehearth.services.server.trade.trade' },
   { 'harvest', 'ai/actions/harvest_crop_adjacent.lua', 'stonehearth.ai.actions.harvest_crop_adjacent' },
}
local SRC = {}
for _, f in ipairs(FILES) do SRC[f[1]] = read(K .. '/' .. f[2]) end
local ENTITIES_SRC, CHECK_SRC = read(RAD .. '/modules/entities.lua'), read(RAD .. '/lib/check.lua')
local ACE_CLASSLIB_SRC = read(ACE .. '/radiant/lib/unclasslib.lua')
local function ace_class_library()
   local env = setmetatable({}, { __index = _G })
   local chunk = assert(loadstring(ACE_CLASSLIB_SRC, '@stonehearth_ace/radiant/lib/unclasslib.lua'))
   setfenv(chunk, env)
   chunk()
   return assert(env.class, 'ACE unclasslib defines no class()')
end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to, pattern)
   local s, e = MOD_SRC:find(from, 1, not pattern)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, not pattern), 'mutation is not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   children_skip = { 'if child:is_valid() then', 'if true then' },
   filter_dead = { "if not item:is_valid%(%) then%s+%-%- %[stonehearth_expanded%]\n%s+a9_ran%('storage_filter_dead_item'", "if false then a9_ran('storage_filter_dead_item'", true },
   rescue_task = { "and self:_can_cancel_tasks_on_item(item) and ic:clear_rescue_task() then", 'and false then' },
   shuffle_offworld = { 'if not (here:get_world_grid_location() and there:get_world_location()) then', 'if false then' },
   join_offworld = { 'if location ~= nil and member_location ~= nil then', 'if true then' },
   water_height = { 'self._sv.height = index + 1', '-- (mutated)' },
   reembark_once = { 'if sv.is_celebrating or sv.departees ~= nil or sv.resolved_out_edge ~= nil then', 'if sv.is_celebrating then' },
   sleep_sweep = { 'if S.dead > 256 and S.dead > S.live then', 'if false then' },
   sleep_keep_live = { 'keep[#keep + 1] = { expire_time, alarm }', 'dropped = dropped + 1' },
   whole_units = { 'if elapsed_seconds >= durations[v] then', 'if elapsed_seconds > durations[v] then' },
   ladder_forget = { 'sv.ladder_handles = placeholders', '-- (mutated)' },
   ladder_length = { 'placeholders[i] = false', '-- (mutated)' },
   ladder_ace = { "local stock_destroy = rawget(LB, '__user_destroy') or LB.destroy", 'local stock_destroy = LB.destroy' },
   teleport_destroy = { 'if past then', 'if false then' },
   memo_sweep = { 'if st.new > 256 and st.new > st.live then', 'if false then' },
   trade_once = { 'if self._sv._trade_end_bulletin == nil then', 'if true then' },
   trade_ace = { "local stock_destroy = rawget(TR, '__user_destroy') or TR.destroy", 'local stock_destroy = TR.destroy' },
   trade_empty = { "if type(qualities) == 'table' and next(qualities) == nil then", 'if false then' },
   harvest_gone = { "if not (self._crop and self._crop:is_valid())                                     -- [stonehearth_expanded] gone during the animation\n            or", 'if false and' },
   harvest_comp = { "            or self._crop:get_component('stonehearth:crop') == nil then", '            or false then' },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   mutate(m[1], m[2], m[3])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) end end

local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...)
      local o = setmetatable({}, cls)
      if cls.__init then cls.__init(o, ...) end
      return o
   end })
end
local function auto()   -- any field is another such table (constants, libraries nobody calls here)
   return setmetatable({}, { __index = function(t, k) local v = auto(); rawset(t, k, v); return v end, __call = function() return auto() end })
end
local ENTITY_FORMS = { get_forms = function() return nil, nil end, get_root_entity = function() return nil end }   -- (no other forms here)
local function datastore() return { mark_changed = function() end } end
local LOGGER = setmetatable({}, { __index = function() return function(self) return self end end })

local P3mt = {}
P3mt.__index = P3mt
local function P3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3mt) end
P3mt.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3mt.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
function P3mt:length_squared() return self.x * self.x + self.y * self.y + self.z * self.z end
function P3mt:normalize() local l = math.sqrt(self:length_squared()); self.x, self.y, self.z = self.x / l, self.y / l, self.z / l end
function P3mt:distance_to_squared(o) return (self - o):length_squared() end
local Point3 = setmetatable({ zero = P3(0, 0, 0), one = P3(1, 1, 1) }, { __call = function(_, x, y, z) return P3(x, y, z) end })

-- an entity: components by name; a destroyed one raises on use, as the engine's do
local W
local function ent(opts)
   opts = opts or {}
   W.next_id = W.next_id + 1
   local e = { id = W.next_id, valid = true, comps = opts.comps or {}, uri = opts.uri or 'test:entity', player = opts.player or 'player_1' }
   local function live(self) if not self.valid then error('invalid entity ' .. self.id) end end
   function e:is_valid() return self.valid end
   function e:get_id() return self.id end
   function e:get_uri() live(self); return self.uri end
   function e:get_type_name() return 'class radiant::om::Entity' end
   function e:get_player_id() return self.player end
   function e:get_component(name) live(self); return self.comps[name] end
   function e:add_component(name) live(self); return self.comps[name] end
   function e:get(name) live(self); return self.comps[name] end
   W.entities[e.id] = e
   return e
end
local function kill(e) e.valid = false; W.entities[e.id] = nil end

local CAL_CONSTANTS = {   -- the values of stock data/calendar/calendar_constants.json that the calendar reads here
   ticks_per_second = 9, seconds_per_minute = 60, minutes_per_hour = 60, hours_per_day = 24, days_per_month = 7, months_per_year = 12,
   start = { second = 0, minute = 0, hour = 8, day = 0, month = 1, year = 1000 },
   event_times = { midnight = 0, sunrise_start = 5, sunrise = 6, sunrise_end = 7, midday = 14, sunset_start = 20, sunset = 21, sunset_end = 22 },
}

local function world(opts)
   opts = opts or {}
   W = { log = {}, config = opts.config or {}, modules = {}, entities = {}, next_id = 100, xerr = {}, now = 0 }
   _G.stonehearth_expanded_bugfix, _G.aoc, _G.stonehearth_ace = nil, opts.other_mod, opts.ace and {} or nil
   local cls = opts.ace and ace_class_library() or class
   _G.class = cls
   _G.__get_current_module_name = function() return 'stonehearth' end
   _G._radiant = {
      csg = { Point2 = function(x, y) return { x = x, y = y } end, Point3 = Point3, Cube3 = function() return {} end,
              Region3 = function() return {} end, Color4 = function() return {} end },
      om = { Entity = {} },
      dm = { TraceCategories = auto() },
      math = { get_default_rng = function() return { get_int = function(_, a) return a end, get_real = function(_, a) return a end } end },
      sim = { alloc_number_map = function() return {} end, alloc_region3 = function() return {} end },
   }
   local events = {}
   _G.radiant = {
      class = cls,
      log = { create_logger = function() return LOGGER end,
              write_ = function(cat, _, text) if cat == 'stonehearth_expanded_bugfix' then W.log[#W.log + 1] = text end end,
              write = function() end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               format_string = function(fmt, ...)                -- (radiant's: booleans as text)
                  local a = { ... }
                  for i = 1, select('#', ...) do if type(a[i]) == 'boolean' then a[i] = tostring(a[i]) end end
                  return string.format(fmt, unpack(a, 1, select('#', ...)))
               end },
      get_realtime = function() return 0 end,
      events = { listen = function(obj, ev, a, b)
                    local fn = b and function(...) return b(a, ...) end or a
                    events[#events + 1] = { obj = obj, ev = ev, fn = fn }
                    return { destroy = function() end }
                 end, listen_once = function() return { destroy = function() end } end, trigger = function() end, trigger_async = function() end },
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.modules[p] end },
      resources = { get_mod_list = function() local l = { 'stonehearth' }; if opts.ace then l[#l + 1] = 'stonehearth_ace' end return l end,
                    load_manifest = function(name) return { info = { namespace = name } } end,
                    load_json = function(p) if p:find('calendar_constants', 1, true) then return CAL_CONSTANTS end return auto() end },
      create_datastore = function() return datastore() end,
      create_controller = function(name, ...) return W.create_controller(name, ...) end,
      xpcall = function(f) local ok, e = pcall(f); if not ok then W.xerr[#W.xerr + 1] = tostring(e) end end,
      on_game_loop = function() return { destroy = function() end } end,
      gamestate = { now = function() return W.now end },
      size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
      empty = function(t) return next(t) == nil end,
      shallow_copy = function(t) local c = {} for k, v in pairs(t or {}) do c[k] = v end return c end,
      math = { rotate_about_y_axis = function(v) return P3(v.x, v.y, v.z) end, random_xz_unit_vector = function() return P3(1, 0, 0) end },
      terrain = { get_standable_point = function() return nil end },
      is_server = true,
   }
   _G.require = function(name)
      for _, f in ipairs(FILES) do
         if name == f[3] or 'stonehearth.' .. name == f[3] then return W.modules[f[3]] end
      end
      if name:find('entity_forms_lib', 1, true) then return ENTITY_FORMS end
      return auto()   -- (constants, libraries: the code under test does not reach them, or reaches only stubs set below)
   end
   radiant.check = assert(loadstring(CHECK_SRC, '@radiant/lib/check.lua'))()
   radiant.entities = assert(loadstring((opts.src and '\n' or '') .. ENTITIES_SRC, '@radiant/modules/entities.lua'))()
   local E = radiant.entities                                        -- the real module; engine-side readers replaced
   E.get_player_id = function(e) return e.player end
   E.get_entity = function(id) return W.entities[id] end
   E.exists = function(e) return e ~= nil and e.valid == true end
   E.destroy_entity = function(e) if e and e.valid then kill(e) end end
   E.get_world_location = function(e) return e.loc end
   E.get_world_grid_location = function(e) return e.loc end
   E.get_attribute = function(e, name, d) if name == 'menace' and e.menace then return e.menace end return d end
   E.get_party_component = function(e) return e.party end
   E.get_resource = function() return 50 end
   E.get_entity_data = function(e, key) return e.data and e.data[key] end
   E.get_carrying = function(e) return e.carrying end
   E.increment_carrying = function(e, n) e.incremented = (e.incremented or 0) + n end
   E.turn_to_face = function() end
   E.release_lease = function() W.released = (W.released or 0) + 1 end
   E.is_different_non_empty_player_id = function(a, b) return a ~= nil and a ~= '' and b ~= nil and b ~= '' and a ~= b end
   local function chain() return setmetatable({}, { __index = function() return function(self) return self end end }) end
   W.timers = {}
   _G.stonehearth = {
      constants = { sleep = { BEDTIME_START_HOUR = 22, BEDTIME_END_HOUR = 6, MIN_SLEEPINESS_TO_SLEEP = 70, BEDTIME_SLEEPINESS_BOOST = 40 },
                    combat = { MIN_MENACE_FOR_COMBAT = 10 } },
      ai = { PREV = {}, reconsider_entity = function() end,
             create_compound_action = function(_, A) local o = { _base_action = A }; function o:execute() return self end; return o end },
      combat = { get_primary_target = function(_, e) return e.target end, get_stance = function() return 'aggressive' end },
      player = { are_player_ids_hostile = function(_, a, b) return a ~= b end, is_player_npc = function() return false end },
      hydrology = { get_channel_manager = function() return {} end, enable_paranoid_assertions = false },
      bulletin_board = { post_bulletin = function() W.bulletins = (W.bulletins or 0) + 1; return chain() end, remove_bulletin = function() end },
      town = { get_town = function() return W.town_stub end },
      inventory = { get_inventory = function() return W.inventory_stub end },
      calendar = {},
   }
   W.town_stub = { get_town_name_set = function() return true end, get_town_name = function() return 'Brightwood' end,
                   get_landing_location = function() return P3(0, 0, 0) end,
                   create_task_for_group = function() return chain() end }
   W.inventory_stub = { public_container_for = function() return nil end, subtract_gold = function() end, add_gold = function() end }
   for _, f in ipairs(FILES) do
      local src = opts.src and opts.src[f[1]] or SRC[f[1]]
      W.modules[f[3]] = assert(loadstring(src, '@stonehearth/' .. f[2]))()
   end
   local CA = W.modules['services.server.calendar.calendar_alarm']
   W.alarm_seq = 0
   W.create_controller = function(name, time, fn, persistent)
      assert(name == 'stonehearth:calendar:alarm', 'unexpected controller ' .. tostring(name))
      local a = CA()
      a._sv, a.__saved_variables = {}, datastore()
      a:initialize()
      a:create(time, fn, persistent)
      W.alarm_seq = W.alarm_seq + 1
      a._test_seq = W.alarm_seq
      return a
   end
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(events) do
      if l.obj == radiant and l.ev == 'radiant:required_loaded' then l.fn() end
   end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function mod(key) for _, f in ipairs(FILES) do if f[1] == key then return W.modules[f[3]] end end end
local function ran(name) local A9 = stonehearth_expanded_bugfix._other0991; return A9 and A9.n[name] or 0 end
local function off(name) return { ['mods.stonehearth_expanded_bugfix.' .. name] = false } end

-- A. remove_children_gone -------------------------------------------------------------------------------------------------
local function children_case(cfg)
   world({ config = cfg })
   local kids, removed = {}, {}
   local ec = {}
   function ec:each_child() return pairs(kids) end
   function ec:remove_child(id)                      -- removing one child destroys its siblings (ACE: extensions go along)
      removed[#removed + 1] = id
      kids[id] = nil
      for _, k in pairs(kids) do kill(k) end
   end
   local parent = ent({ comps = { entity_container = ec } })
   local a, b, c = ent(), ent(), ent()
   kids[a.id], kids[b.id], kids[c.id] = a, b, c
   local ok, err = pcall(radiant.entities.remove_all_children, parent)
   return { ok = ok, err = tostring(err), removed = #removed, n = ran('remove_children_gone') }
end
local As, Af = children_case(off('remove_children_gone')), children_case({})
expect(not As.ok and As.removed == 1, 'A stock: removing a child that destroyed its siblings raises on the next one: ' .. As.err)
expect(Af.ok and Af.removed == 1 and Af.n == 2 and has('remove_children_gone: patched code is running'), string.format('A fixed: no error, the 2 destroyed siblings skipped (%s, %d removed, n %d)', Af.err, Af.removed, Af.n))

-- B. storage_filter_dead_item ---------------------------------------------------------------------------------------------
local function filter_case(cfg)
   world({ config = cfg })
   local SC = mod('storage')
   local s = setmetatable({ _passed_items = {}, _filtered_items = {}, _sv = { filter = 'f' },
                            _filter_fn = function(item) return item:get_uri() == 'good' end }, SC)
   local items = { ent({ uri = 'good' }), ent({ uri = 'other' }), ent({ uri = 'good' }), ent({ uri = 'other' }) }
   kill(items[2])
   local ok, err = pcall(function() for _, it in ipairs(items) do s:_filter_item(it) end end)   -- (set_filter's loop, :626-627)
   local p, f = 0, 0
   for _ in pairs(s._passed_items) do p = p + 1 end
   for _ in pairs(s._filtered_items) do f = f + 1 end
   return { ok = ok, err = tostring(err), passed = p, filtered = f, dead_in = s._passed_items[items[2].id] or s._filtered_items[items[2].id] }
end
local Bs, Bf = filter_case(off('storage_filter_dead_item')), filter_case({})
expect(not Bs.ok and Bs.passed + Bs.filtered == 1, 'B stock: the destroyed item stops the loop: ' .. Bs.err)
expect(Bf.ok and Bf.passed == 2 and Bf.filtered == 1 and not Bf.dead_in and ran('storage_filter_dead_item') == 1, 'B fixed: the loop goes on, the destroyed item in neither list: ' .. Bf.err)

-- C. cancel_rescue_task ---------------------------------------------------------------------------------------------------
local RESCUE = 'stonehearth:action:rescue_member'
local function rescue_case(cfg, task_owner)
   world({ config = cfg })
   local Town, IC = mod('town'), mod('incap')
   local town = setmetatable({ _sv = { player_id = 'player_1' } }, Town)
   local tracker = { requested = RESCUE, cancels = 0 }
   function tracker:is_activity_requested(a) return self.requested == a end
   function tracker:cancel_current_task() self.requested = nil; self.cancels = self.cancels + 1 end
   function tracker:get_task_player_id() return task_owner or 'player_1' end
   local item = ent({ comps = { ['stonehearth:task_tracker'] = tracker } })
   local ic = setmetatable({ _entity = item, _sv = {} }, IC)
   local task_destroyed = false
   ic._rescue_task = { destroy = function() task_destroyed = true end }
   item.comps['stonehearth:incapacitation'] = ic
   town:remove_previous_task_on_item(item)
   local again_ok, again_err = pcall(ic._start_rescue_task, ic)                -- "Rescue" again
   return { cancels = tracker.cancels, mark = tracker.requested, task = ic._rescue_task ~= nil, destroyed = task_destroyed,
            again = again_ok, err = tostring(again_err), n = ran('cancel_rescue_task') }
end
local Cs, Cf = rescue_case(off('cancel_rescue_task')), rescue_case({})
expect(Cs.mark == nil and Cs.cancels == 1 and not Cs.destroyed and not Cs.again, 'C stock: Cancel clears the mark only, Rescue again fails the assert: ' .. Cs.err)
expect(Cf.mark == nil and Cf.destroyed and Cf.again and Cf.n == 1, 'C fixed: Cancel ends the rescue task too, Rescue works again: ' .. Cf.err)
local Co_s, Co_f = rescue_case(off('cancel_rescue_task'), 'player_2'), rescue_case({}, 'player_2')
expect(Co_s.mark == RESCUE and Co_f.mark == RESCUE and not Co_f.destroyed and Co_f.n == 0, 'C: another player\'s task is not cancelled, as stock')

-- D. combat_shuffle_offworld ----------------------------------------------------------------------------------------------
local function mob(loc) return { get_world_grid_location = function() return loc end, get_world_location = function() return loc end } end
local function shuffle_case(cfg, fighter_loc)
   world({ config = cfg })
   local CIS = mod('shuffle')
   local reached = false
   local s = setmetatable({ _get_entities_in_cube = function() reached = true; return {} end, _count_other_entities = function() return 0 end,
                            _calculate_destination = function() return nil end, _destination_is_occupied = function() return false end }, CIS)
   local fighter, target = ent({ comps = { mob = mob(fighter_loc) } }), ent({ comps = { mob = mob(P3(5, 0, 5)) } })
   local ok, r = pcall(s._choose_destination, s, fighter, target)
   return { ok = ok, r = r, reached = reached, err = tostring(r), n = ran('combat_shuffle_offworld') }
end
local Ds, Df = shuffle_case(off('combat_shuffle_offworld'), nil), shuffle_case({}, nil)
expect(not Ds.ok, 'D stock: a fighter not in the world raises: ' .. Ds.err)
expect(Df.ok and Df.r == nil and not Df.reached and Df.n == 1, 'D fixed: no sidestep, stock not reached: ' .. Df.err)
local Dw = shuffle_case({}, P3(0, 0, 0))
expect(Dw.ok and Dw.reached and Dw.n == 0, 'D fixed, in the world: stock\'s code runs: ' .. Dw.err)

-- E. join_combat_offworld -------------------------------------------------------------------------------------------------
local function join_case(cfg, unit_loc, far_off)
   world({ config = cfg })
   local JC = mod('join')._base_action
   local enemy = ent({ player = 'goblins' })
   enemy.menace = 50
   local members = {}
   local unit = ent()
   unit.loc = unit_loc
   local near, far = ent(), ent()
   near.loc, near.target = P3(3, 0, 0), enemy
   far.loc, far.target = (not far_off) and P3(9, 0, 0) or nil, enemy
   members[unit.id], members[near.id], members[far.id] = unit, near, far
   unit.party = { each_member = function() return pairs(members) end }
   local out
   local ai = { set_think_output = function(_, o) out = o end }
   local s = setmetatable({ _cleanup = function() end }, JC)
   local ok, err = pcall(JC._update_think_output, s, ai, unit, {})
   return { ok = ok, err = tostring(err), out = out and out.entity, near = near, n = ran('join_combat_offworld') }
end
local Es, Ef = join_case(off('join_combat_offworld'), P3(0, 0, 0), true), join_case({}, P3(0, 0, 0), true)
expect(not Es.ok, 'E stock: a fighting member not in the world raises: ' .. Es.err)
expect(Ef.ok and Ef.out == Ef.near and Ef.n == 1, 'E fixed: the member in the world is chosen: ' .. Ef.err)
local Eu_s, Eu_f = join_case(off('join_combat_offworld'), nil, false), join_case({}, nil, false)
expect(not Eu_s.ok and Eu_f.ok and Eu_f.out == nil, 'E: the unit itself not in the world: stock raises (' .. Eu_s.err .. '), fixed: no choice (' .. Eu_f.err .. ')')
local Ew_s, Ew_f = join_case(off('join_combat_offworld'), P3(0, 0, 0), false), join_case({}, P3(0, 0, 0), false)
expect(Ew_s.ok and Ew_f.ok and Ew_s.out == Ew_s.near and Ew_f.out == Ew_f.near and Ew_f.n == 0, 'E: everybody in the world: the same choice as stock')

-- F. water_top_layer_height -----------------------------------------------------------------------------------------------
local function water_case(cfg, index, height, emptied)
   world({ config = cfg })
   local WC = mod('water')
   local cursor = { subtract_region = function() end, optimize = function() end, copy_region = function() end, empty = function() return emptied end }
   local w = setmetatable({ __saved_variables = datastore(), _entity = ent(), _location = P3(0, 0, 0),
                            _update_wetting_layer = function() end, _update_destination = function() end,
                            _move_to_new_origin = function() end, _get_layer = function() return {} end }, WC)
   w._sv = { _top_layer_index = index, height = height,
             region = { modify = function(_, f) f(cursor) end },
             _top_layer = { get = function() return { intersects_region = function() return true end } end, modify = function(_, f) f(cursor) end } }
   local removal = { empty = function() return false end, contains = function() return false end }
   w:_remove_from_region_impl(removal, false, false)
   local ok, err = pcall(WC._normalize, w)
   local asserted = not ok and tostring(err):find('water_component.lua:54[56]') ~= nil
   return { index = w._sv._top_layer_index, height = w._sv.height, asserted = asserted, err = tostring(err), n = ran('water_top_layer_height') }
end
local Fs, Ff = water_case(off('water_top_layer_height'), 3, 3.5, true), water_case({}, 3, 3.5, true)
expect(Fs.index == 2 and Fs.height == 3.5 and Fs.asserted, 'F stock: the index drops, the height stays, _normalize asserts: ' .. Fs.err)
expect(Ff.index == 2 and Ff.height == 3 and not Ff.asserted and Ff.n == 1, 'F fixed: height = the new top layer\'s top, no assert: ' .. Ff.err)
local Fk_s, Fk_f = water_case(off('water_top_layer_height'), 3, 3.5, false), water_case({}, 3, 3.5, false)
expect(Fk_s.height == 3.5 and Fk_f.height == 3.5 and Fk_f.n == 0, 'F: the top layer not emptied: height as stock')
local Fe_f = water_case({}, 3, 3, true)
expect(Fe_f.index == 2 and Fe_f.height == 3 and Fe_f.n == 0, 'F: a height already at the new top: as stock')

-- G. reembark_reject_once -------------------------------------------------------------------------------------------------
local function reembark_case(cfg, confirm_first)
   world({ config = cfg })
   local RE = mod('reembark')
   local n = 0
   local r = setmetatable({ __saved_variables = datastore(), _sv = { bulletin = {}, _info = { reject_out_edge = 'edge_no' },
                            ctx = { arc = { trigger_next_encounter = function() n = n + 1 end } } } }, RE)
   if confirm_first then r._sv.is_celebrating, r._sv.departees, r._sv.bulletin = true, {}, nil end
   r:_on_reject()
   r:_on_reject()
   return n
end
expect(reembark_case(off('reembark_reject_once')) == 2 and reembark_case({}) == 1, 'G: two "no": stock moves the campaign on twice, fixed once')
expect(reembark_case(off('reembark_reject_once'), true) == 2 and reembark_case({}, true) == 0, 'G: "no" after "yes": stock moves on, fixed not')

-- H. sleep_alarm_sweep ----------------------------------------------------------------------------------------------------
local function sleep_case(cfg, storm_hour)
   world({ config = cfg })
   local CS, CA, Heap, GS = mod('calendar'), mod('alarm'), mod('heap'), mod('sleep')._base_action
   local cal = CS()                                                    -- (__init: the unit durations)
   cal.__saved_variables = datastore()
   cal._sv = { seconds_today = 0, _past_alarms = {}, _future_alarms = Heap(), date = { day = 0, month = 1, year = 1000 } }
   cal.set_interval = function() return { destroy = function() end } end
   stonehearth.calendar = cal
   local fired, step_now = {}, 0
   local stock_fire = CA.fire
   CA.fire = function(self, ...)                                       -- (records which alarm fired at which step)
      fired[#fired + 1] = step_now .. ':' .. self._test_seq
      return stock_fire(self, ...)
   end
   local seed = 12345
   local function rnd(n) seed = (seed * 1103515245 + 12345) % 2147483648; return seed % n + 1 end
   local acts = {}
   local ai = { set_debug_progress = function() end, set_utility = function() end, set_think_output = function() end, clear_think_output = function() end }
   for i = 1, 20 do
      local attrs = { get_attribute = function() return (i % 5) - 2 end }
      local res = { get_value = function() return 30 end, get_max_value = function() return 100 end }
      local e = ent({ comps = { ['stonehearth:attributes'] = attrs, ['stonehearth:expendable_resources'] = res } })
      acts[i] = { a = setmetatable({}, GS), e = e }
      acts[i].a:start_thinking(ai, e, {})
   end
   local function rethink(i) local x = acts[i]; x.a:stop_thinking(ai, x.e, {}); x.a:start_thinking(ai, x.e, {}) end
   local others = 0
   for h = 0, 23, 3 do                                                 -- other owners' live alarms
      cal:set_persistent_alarm(h * 3600 + 1800, function() others = others + 1 end)
   end
   if storm_hour then                                                  -- an alarm whose callback makes the AI re-think a lot
      cal:set_alarm(storm_hour * 3600, function() for k = 1, 400 do rethink(rnd(20)) end end)
   end
   local max_entries = 0
   for day = 1, 2 do
      for t = 0, 86400 - 600, 600 do
         step_now = step_now + 1
         if t == 0 and day > 1 then cal:_reset_all_alarms() end        -- (the hour wrap 23 -> 0, calendar_service.lua:531-533)
         cal._sv.seconds_today = t
         cal:_fire_alarms()
         for k = 1, 10 do rethink(rnd(20)) end
         local entries = cal._sv._future_alarms:getSize() + #cal._sv._past_alarms
         if entries > max_entries then max_entries = entries end
      end
   end
   CA.fire = stock_fire
   -- the fire log, step by step, each step's alarms sorted (the order within one game second is not kept by stock's heap)
   local by_step, steps = {}, {}
   for _, f in ipairs(fired) do
      local s, id = f:match('^(%d+):(%d+)$')
      if not by_step[s] then by_step[s] = {}; steps[#steps + 1] = s end
      table.insert(by_step[s], tonumber(id))
   end
   local parts = {}
   for _, s in ipairs(steps) do table.sort(by_step[s]); parts[#parts + 1] = s .. '=' .. table.concat(by_step[s], ',') end
   local A9 = stonehearth_expanded_bugfix._other0991
   return { log = table.concat(parts, ';'), fires = #fired, max = max_entries, others = others, xerr = #W.xerr, xerr1 = W.xerr[1] or '',
            sweeps = A9.sleep and A9.sleep.sweeps or 0, dropped = A9.sleep and A9.sleep.dropped or 0 }
end
for _, storm in ipairs({ false, 13 }) do
   local Hs, Hf = sleep_case(off('sleep_alarm_sweep'), storm or nil), sleep_case({}, storm or nil)
   local tag = storm and ' (with an alarm that makes 400 re-thinks)' or ''
   expect(Hs.xerr == 0 and Hf.xerr == 0, 'H: no alarm errors: ' .. Hs.xerr1 .. ' / ' .. Hf.xerr1 .. tag)
   expect(Hs.fires > 40 and Hs.others == 16 and Hs.log == Hf.log, string.format('H: every alarm fires at the same step as in stock (%d / %d fires)%s', Hs.fires, Hf.fires, tag))
   expect(Hs.max > 1500, 'H stock: thousands of dead alarms in the calendar\'s lists: ' .. Hs.max .. tag)
   expect(Hf.sweeps > 0 and Hf.max < 700 and Hf.max * 4 < Hs.max, string.format('H fixed: swept %d times, at most %d entries (stock %d)%s', Hf.sweeps, Hf.max, Hs.max, tag))
end
world({})
expect(has('sleep_alarm_sweep: applied'), 'H: applied by default')

-- I. calendar_whole_units -------------------------------------------------------------------------------------------------
local function units_case(cfg)
   world({ config = cfg })
   local cal = mod('calendar')()
   local r = {}
   for _, secs in ipairs({ 60, 3600, 86400, 3599, 3601, 90061, 7 * 86400 }) do
      local d = cal:convert_to_date(secs)
      r[#r + 1] = string.format('%d=%dd%dh%dm%ds', secs, d.day, d.hour, d.minute, d.second)
   end
   W.now = 86400 * 9                                                    -- exactly one game day of ticks
   local e = cal:get_converted_elapsed_time()
   r[#r + 1] = string.format('elapsed=%dy%dmo%dd%dh', e.year, e.month, e.day, e.hour)
   return table.concat(r, ' ')
end
local Is, If = units_case(off('calendar_whole_units')), units_case({})
expect(Is:find('3600=0d0h60m0s', 1, true) and Is:find('86400=0d24h0m0s', 1, true) and Is:find('elapsed=0y0mo0d24h', 1, true), 'I stock: whole units read one short: ' .. Is)
expect(If:find('60=0d0h1m0s', 1, true) and If:find('3600=0d1h0m0s', 1, true) and If:find('86400=1d0h0m0s', 1, true) and If:find('elapsed=0y0mo1d0h', 1, true)
       and If:find('3599=0d0h59m59s', 1, true) and If:find('3601=0d1h0m1s', 1, true) and If:find('90061=1d1h1m1s', 1, true), 'I fixed: ' .. If)

-- J. ladder_builder_requests ----------------------------------------------------------------------------------------------
local function ladder_case(cfg, ace, handles)
   world({ config = cfg, ace = ace })
   local LB = mod('ladder')
   local hs = {}
   for i = 1, handles do hs[i] = { get_climb_to = function() return P3(0, i, 0) end } end
   local b = setmetatable({ __saved_variables = datastore(), _log = LOGGER }, LB)
   b._sv = { ladder = ent(), ladder_handles = { unpack(hs) }, user_extension_handle = hs[1] }
   local before = { b:has_point(), b:get_num_handles() }
   b:destroy()
   local held = 0
   for _, h in ipairs(b._sv.ladder_handles) do if h then held = held + 1 end end
   b:release_handle(hs[1])                                             -- a leftover request let go later: nothing (no ladder)
   b:destroy()                                                         -- a second destroy (the ladder manager's)
   return { held = held, ext = b._sv.user_extension_handle ~= nil, has = b:has_point(), num = b:get_num_handles(), before = before,
            ladder = b._sv.ladder, n = ran('ladder_builder_requests') }
end
for _, ace in ipairs({ false, 'before' }) do
   for _, count in ipairs({ 1, 3 }) do
      local tag = string.format(' (%d requests%s)', count, ace and ', ACE class library' or '')
      local Js, Jf = ladder_case(off('ladder_builder_requests'), ace, count), ladder_case({}, ace, count)
      expect(Js.held == count and Js.ext, 'J stock: the dead builder still holds its requests' .. tag)
      expect(Jf.held == 0 and not Jf.ext and Jf.n == 1 and Jf.ladder == nil, 'J fixed: the dead builder holds none' .. tag)
      expect(Jf.has == Js.has and Jf.num == Js.num and Jf.num == count, string.format('J: has_point / get_num_handles (is_last_handle) answer as stock: %s %d / %s %d%s',
             tostring(Jf.has), Jf.num, tostring(Js.has), Js.num, tag))
   end
end

-- K. teleport_cooldown_alarm ----------------------------------------------------------------------------------------------
local function teleport_case(cfg)
   world({ config = cfg })
   local TC = mod('teleport')
   local alarms, day = {}, 0
   stonehearth.calendar = { get_elapsed_days = function() return day end,
                            set_alarm = function(_, time, fn)
                               local a = { fn = fn, alive = true }
                               function a:destroy() self.alive = false end
                               alarms[#alarms + 1] = a
                               return a
                            end }
   local t = setmetatable({ __saved_variables = datastore(), _entity = ent() }, TC)
   t._entity.data = { ['stonehearth:teleport_cooldown'] = 2 }
   t._sv = { idling = true, _last_day_used = 0, enabled = false, on_cooldown = false }
   local trace = {}
   local function midnight()
      day = day + 1
      for _, a in ipairs({ unpack(alarms) }) do if a.alive then a.fn() end end
      local alive = 0
      for _, a in ipairs(alarms) do if a.alive then alive = alive + 1 end end
      trace[#trace + 1] = string.format('d%d:%s/%s/%d', day, tostring(t._sv.enabled), tostring(t._sv.on_cooldown), alive)
   end
   t:update_enabled()                                                  -- used on day 0: 2 days of cooldown
   for _ = 1, 4 do midnight() end
   t._sv._last_day_used = day                                          -- used again on day 4
   t:update_enabled()
   for _ = 1, 3 do midnight() end
   local enabled = {}
   for _, s in ipairs(trace) do enabled[#enabled + 1] = s:match('^(d%d+:%a+)') end
   return { trace = table.concat(trace, ' '), enabled = table.concat(enabled, ' '), alive = trace[#trace]:match('(%d+)$'), n = ran('teleport_cooldown_alarm') }
end
local Ks, Kf = teleport_case(off('teleport_cooldown_alarm')), teleport_case({})
expect(Ks.enabled == Kf.enabled, 'K: "enabled" at every midnight as stock: ' .. Ks.enabled .. ' / ' .. Kf.enabled)
expect(Ks.alive == '2' and Ks.trace:find('d2:true/true', 1, true), 'K stock: the alarms keep running (2 after the second use), the note stays "on cooldown": ' .. Ks.trace)
expect(Kf.alive == '0' and Kf.trace:find('d1:false/true/1', 1, true) and Kf.trace:find('d2:true/false/0', 1, true) and Kf.n == 2, 'K fixed: one alarm per cooldown, gone when it ends, the note follows: ' .. Kf.trace)
world({})
expect(has('teleport_cooldown_alarm: on, applied at load') and has('teleport_cooldown_alarm: applied'), 'K: applied at file load, reported with the others')

-- L. hostility_memo_dead --------------------------------------------------------------------------------------------------
local function memo_case(cfg)
   world({ config = cfg })
   local PF = mod('faction')
   local p = setmetatable({ _sv = { player_id = 'player_1' }, _entity_hostility = {} }, PF)
   local answers, keep = {}, {}
   for i = 1, 3000 do
      local v = ent({ player = (i % 3 == 0) and 'player_1' or 'goblins' })
      v.menace = (i % 7) + 1
      answers[#answers + 1] = p:_get_threat_level(v, v:get_id())
      if i % 10 == 0 then keep[#keep + 1] = v else kill(v) end
   end
   for _, v in ipairs(keep) do answers[#answers + 1] = p:_get_threat_level(v, v:get_id()) end   -- (memo hits)
   local size = 0
   for _ in pairs(p._entity_hostility) do size = size + 1 end
   return { answers = table.concat(answers, ','), size = size, n = ran('hostility_memo_dead') }
end
local Ls, Lf = memo_case(off('hostility_memo_dead')), memo_case({})
expect(Ls.answers == Lf.answers, 'L: every threat answer as stock')
expect(Ls.size == 3000 and Lf.size < 800 and Lf.n > 0, string.format('L: memo entries: stock %d, fixed %d', Ls.size, Lf.size))

-- M. trade_release_once ---------------------------------------------------------------------------------------------------
local function tracker() local t = { n = 0 }; function t:add_item() self.n = self.n + 1 end; return t end
local function trade(ace, cfg)
   world({ config = cfg, ace = ace })
   local TR = mod('trade')
   local t = setmetatable({ __saved_variables = datastore() }, TR)
   t._sv = {}
   t:initialize()
   t._sv.source_player_id, t._sv.target_player_id, t._sv.trade_entity = 'player_1', 'player_2', ent()
   t._sv.source_sellable_items = tracker()
   t._source_usable_items, t._source_placeable_items, t._source_basic_inventory = tracker(), tracker(), tracker()
   stonehearth.calendar = { set_timer = function() return { destroy = function() end } end }
   return t
end
local function release_case(ace, cfg, how)
   local t = trade(ace, cfg)
   t._sv.offered_items = { ['stonehearth:food'] = { [1] = { ent({ uri = 'stonehearth:food' }) } } }
   if how == 'reject' then t:reject() elseif how == 'cancel' then t:cancel_open_trade() end
   t:destroy()
   return { released = W.released or 0, back = t._source_usable_items.n, n = ran('trade_release_once') }
end
for _, ace in ipairs({ false, 'before' }) do
   local tag = ace and ' (ACE class library)' or ''
   for _, how in ipairs({ 'reject', 'cancel' }) do
      local Ms, Mf = release_case(ace, off('trade_release_once'), how), release_case(ace, {}, how)
      expect(Ms.released == 2 and Ms.back == 2, 'M stock: ' .. how .. ', then the clean-up: the item released twice' .. tag)
      expect(Mf.released == 1 and Mf.back == 1 and Mf.n == 1, 'M fixed: ' .. how .. ': released once' .. tag)
   end
   local Mo = release_case(ace, {}, 'open')
   expect(Mo.released == 1 and Mo.n == 0, 'M: a trade destroyed while open releases its items (as stock)' .. tag)
end

-- N. trade_empty_request --------------------------------------------------------------------------------------------------
local function request_case(cfg, keep_one)
   local t = trade(false, cfg)
   t._sv.target_sellable_items = { get_tracking_data = function() return { contains = function() return false end } end }
   t:add_requests('stonehearth:wood', 1, 2)
   if not keep_one then t:remove_requests('stonehearth:wood', 1, 2) end
   local ok, why = t:accept()
   return { ok = ok, why = tostring(why), n = ran('trade_empty_request') }
end
local Ns, Nf = request_case(off('trade_empty_request')), request_case({})
expect(Ns.ok == false and Ns.why:find('fail.target', 1, true), 'N stock: a request taken back to nothing fails the trade: ' .. Ns.why)
expect(Nf.ok == true and Nf.n == 1, 'N fixed: the trade goes through: ' .. Nf.why)
local Nk = request_case({}, true)
expect(Nk.ok == false and Nk.why:find('fail.target', 1, true) and Nk.n == 0, 'N: a real request the other town cannot meet still fails')

-- O. harvest_crop_gone ----------------------------------------------------------------------------------------------------
-- gone: true = the crop is destroyed during the animation, 'uncropped' = it stays but loses its crop component
local function harvest_case(cfg, carrying, gone)
   world({ config = cfg })
   local HC = mod('harvest')
   local crop = ent({ uri = 'stonehearth:crops:carrot_crop' })
   crop.comps['stonehearth:crop'] = { get_product = function() return 'stonehearth:food:carrot' end }
   local farmer = ent()
   farmer.carrying = carrying and ent({ uri = 'stonehearth:food:carrot' }) or nil
   local h = setmetatable({ _crop = crop, _spawn_count = 1, _log = LOGGER, _can_carry_more = function() return true end }, HC)
   local ai = { execute = function(_, name)
      if name == 'stonehearth:run_effect' and gone == 'uncropped' then crop.comps['stonehearth:crop'] = nil
      elseif name == 'stonehearth:run_effect' and gone then kill(crop) end
   end }
   local ok, r = pcall(h._harvest_one_time, h, ai, farmer)
   return { ok = ok, r = r, err = tostring(r), inc = farmer.incremented or 0, n = ran('harvest_crop_gone') }
end
local Os, Of = harvest_case(off('harvest_crop_gone'), true, true), harvest_case({}, true, true)
expect(Os.ok and Os.r == true and Os.inc == 1, 'O stock: the carried stack grows for a crop that is gone: ' .. Os.err)
expect(Of.ok and Of.r == false and Of.inc == 0 and Of.n == 1, 'O fixed: nothing harvested, the loop ends: ' .. Of.err)
local Oe_s, Oe_f = harvest_case(off('harvest_crop_gone'), false, true), harvest_case({}, false, true)
expect(not Oe_s.ok and Oe_f.ok and Oe_f.r == false, 'O: empty hands: stock raises on the gone crop (' .. Oe_s.err .. '), fixed not')
local Ov = harvest_case({}, true, false)
expect(Ov.ok and Ov.r == true and Ov.inc == 1 and Ov.n == 0, 'O: a crop still there: as stock')
local Ou_s, Ou_f = harvest_case(off('harvest_crop_gone'), false, 'uncropped'), harvest_case({}, false, 'uncropped')
expect(not Ou_s.ok and Ou_f.ok and Ou_f.r == false and Ou_f.n == 1,
       'O: a crop that lost its crop component during the animation: stock raises (' .. Ou_s.err .. '), fixed: not harvested')

-- Z. defaults, switches, changed spans, ACE, the other mod ----------------------------------------------------------------------------
local NAMES = { 'remove_children_gone', 'storage_filter_dead_item', 'cancel_rescue_task', 'combat_shuffle_offworld', 'join_combat_offworld',
                'water_top_layer_height', 'reembark_reject_once', 'sleep_alarm_sweep', 'calendar_whole_units', 'ladder_builder_requests',
                'teleport_cooldown_alarm', 'hostility_memo_dead', 'trade_release_once', 'trade_empty_request', 'harvest_crop_gone' }
world({})
for _, name in ipairs(NAMES) do expect(has(name .. ': applied') and not has(name .. ': NOT applied'), 'Z: ' .. name .. ' applied by default') end
local all_off = {}
for i, name in ipairs(NAMES) do all_off['mods.stonehearth_expanded_bugfix.' .. name] = (i % 2 == 0) and 'off' or false end
world({ config = all_off })
for _, name in ipairs(NAMES) do expect(has(name .. ': NOT applied (off (mods.stonehearth_expanded_bugfix.' .. name .. ' = false; default true)'), 'Z: ' .. name .. ' off when set false / "off"') end
local moved = {}
for k, s in pairs(SRC) do moved[k] = '\n' .. s end
world({ src = moved })
for _, name in ipairs(NAMES) do expect(has(name .. ': NOT applied (') and has('not the stock one') and not has(name .. ': applied'), 'Z: ' .. name .. ' stands down on moved code') end
expect(has('LadderBuilder:destroy is not the stock one (stonehearth/services/server/build/ladder_builder.lua:129-156; seen: stonehearth/services/server/build/ladder_builder.lua:130-157)'),
       'Z: the ladder stand-down names what it saw')
world({ ace = 'before' })
local ACE_DOWN = { join_combat_offworld = true, water_top_layer_height = true, sleep_alarm_sweep = true, harvest_crop_gone = true }
for _, name in ipairs(NAMES) do
   if ACE_DOWN[name] then expect(has(name .. ': NOT applied (ACE is installed'), 'Z ACE: ' .. name .. ' stands down')
   else expect(has(name .. ': applied'), 'Z ACE: ' .. name .. ' applied (ACE keeps the stock code; destroy pins read __user_destroy)') end
end
world({ other_mod = {} })
-- best-of: keep rows stand down whenever another mod is installed; the rest apply while the other mod's fix is not in the slot
local KEEP = { ladder_builder_requests = true }   -- (cancel_rescue_task: ours runs with the other mod since D.0, 2026-12-11)
for _, name in ipairs(NAMES) do
   if KEEP[name] then expect(has(name .. ': NOT applied (another mod is installed)'), 'Z: ' .. name .. ' stands down with the other mod (keep)')
   else expect(has(name .. ': applied') and not has(name .. ': NOT applied'), 'Z: ' .. name .. ' applies with the other mod (its fix not in the slot)') end
end

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

-- Offline test for five stonehearth_expanded_bugfix guards of the other mod batch 2 on the real stock 1.1.0.949 files (loaded under their real
-- names, so the span checks see stock code):
--  A. permit_earliest_expiry (E7, on)       lib/worker/worker_permit_manager.lua: with two released permits the project
--     frees a place when the first one ends (stock: the last); a project still full at the timer is re-armed
--  B. safety_point_shared (E9, on)          ai/actions/town_alert/run_to_safety_action.lua: the safety point search gets
--     ignore_leases = true; runs to a reserved point are counted
--  C. talk_under_orders (E10, on)           components/conversation/conversation_component.lua + the talk-starting
--     action: a unit with an individual or party combat order is not available and does not start a talk; without an
--     order stock's answers (with social_value_missing, on by default, in the chain)
--  D. opinion_keep_extreme (E11, on)        data/traits/opinionated/opinionated_trait.lua through the real
--     subject_matter_component.lua _transform_sentiment: extreme opinions stay, the others are pushed to an end
--  E. nearby_items_early_end (C11 the twin, on) ai/actions/get_nearby_items_action.lua with the real item_finder.lua and
--     item_search.lua: a search that ends during the synchronous replay of a shared search no longer raises and leaves
--     no callbacks behind; a search that does not end early makes the same calls as stock
--  F. all five on by default; set false / moved spans: not applied
-- Usage: luarun.exe <lua dll> stock_batch2_fixes_test.lua <stock stonehearth dir> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation = latest   the permit timer waits for the last permit again: must FAIL
--   mutation = noguard  the exhausted guard is removed: must FAIL
local K, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILES = {
   permit = 'lib/worker/worker_permit_manager.lua',
   safety = 'ai/actions/town_alert/run_to_safety_action.lua',
   conv = 'components/conversation/conversation_component.lua',
   initiate = 'ai/actions/conversation/conversation_initiate_action.lua',
   service = 'services/server/conversation/conversation_service.lua',
   opinion = 'data/traits/opinionated/opinionated_trait.lua',
   subject = 'components/subject_matter/subject_matter_component.lua',
   nearby = 'ai/actions/get_nearby_items_action.lua',
   finder = 'components/item_finder/item_finder.lua',
   search = 'components/item_finder/item_search.lua',
}
local SRC = {}
for k, p in pairs(FILES) do SRC[k] = read(K .. '/' .. p) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
if MUTATION == 'latest' then mutate('if first == nil or d < first then first = d end', 'if first == nil or d > first then first = d end')
elseif MUTATION == 'later_noace' then mutate("   if PAIRS.installed() and PAIRS.ace() then\n      return PAIRS.later('permit_earliest_expiry'", "   if false then\n      return PAIRS.later('permit_earliest_expiry'")
elseif MUTATION == 'take' then mutate("local took = PAIRS.file('permit_earliest_expiry', WPM._start_expire_timer)", 'local took = nil')
elseif MUTATION == 'v622' then mutate(" or PAIRS.holds(WPM._expire_work_permits, 'v622_permitwake.lua')", '')
elseif MUTATION == 'noguard' then
   mutate("      if rawget(self, '_results') == nil then\n         note('ran out')\n         return\n      end\n", '')
elseif MUTATION then error('unknown mutation') end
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
local function nop_logger()
   return setmetatable({}, { __index = function(t, k)
      if k == 'set_entity' or k == 'set_prefix' then return function(self) return self end end
      if k == 'is_enabled' then return function() return false end end
      return function() end
   end })
end
local CONSTANTS = { ai = { RESERVATION_LEASE_NAME = 'ai_reservation' }, conversation = { interruptable_activities = { 'stonehearth:idle' } },
                    sentiment = { MAX = 1, MIN = -1 }, combat = { SAFETY_POINT_LEASH_RANGE = 8 } }

local W
local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, config = opts.config or {}, modules = {}, now = 0, timers = {}, calls = {}, commands = {},
         lease_free = {}, entities = {}, loop = {} }
   _G.stonehearth_expanded_bugfix, _G.aoc = nil, opts.other_mod
   _G.stonehearth_ace = opts.ace
   _G.class = class
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = function() return {} end, Cube3 = function() return {} end }, math = { get_default_rng = function() return { get_int = function(_, a) return a end } end },
                   sim = { create_item_finder = function(entity, tag, desc, key) return W.new_native(desc, key) end } }
   local random_flip = false
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = nop_logger },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               random_bool = function() random_flip = not random_flip; return random_flip end },
      get_realtime = function() return 0 end,
      on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn; return { destroy = function() end } end,
      shallow_copy = function(t) local c = {} for k, v in pairs(t) do c[k] = v end return c end,
      array_to_map = function(list, fn) local m = {} for _, v in ipairs(list) do m[v] = fn(v) end return m end,
      events = {
         listen = function(obj, ev, a, b)
            if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
            return { destroy = function() end }
         end,
         trigger_async = function() end,
      },
      entities = {
         is_carrying = function(e) return e._carrying end,
         get_world_grid_location = function(e) return e._loc end,
         get_entity = function(id) return W.entities[id] end,
         exists = function(e) return e ~= nil end,
         get_entity_data = function() return nil end,
      },
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.modules[p] end },
   }
   _G.stonehearth = {
      constants = CONSTANTS,
      calendar = {
         get_elapsed_time = function() return W.now end,
         realtime_to_game_seconds = function(_, s) return s end,
         set_timer = function(_, reason, d, fn)
            local t = { at = W.now + d, fn = fn, alive = true }
            W.timers[#W.timers + 1] = t
            return { destroy = function() t.alive = false end }
         end,
      },
      ai = {
         NIL = {},
         reconsider_entity = function(_, e, why) W.calls[#W.calls + 1] = string.format('reconsider %s at %g', why, W.now) end,
         can_acquire_ai_lease = function(_, item, who) return W.lease_free[item] ~= false end,
         filter_from_key = function(_, ns, key, fn) return fn end,
         create_spatial_cache = function() end,
         BACK = function() return {} end, CALL = function() return {} end, PREV = {}, ARGS = {}, ENTITY = {},
      },
      combat_server_commands = { get_current_commands = function(_, e) local c = W.commands[e] return c and c[1], c and c[2] end },
   }
   stonehearth.ai.create_compound_action = function(_, base)
      local f = { _base_action = base, _activity_sequence = {} }
      function f:execute(name, args) self._activity_sequence[#self._activity_sequence + 1] = { name = name, args = args }; return self end
      return f
   end
   _G.require = function(name)
      if name == 'constants' then return CONSTANTS end
      if name == 'components.item_finder.item_search' then return W.ItemSearch end
      error('unexpected require ' .. tostring(name))
   end
   local function load(key)
      return assert(loadstring(opts.src and opts.src[key] or SRC[key], '@stonehearth/' .. FILES[key]))()
   end
   W.WPM = load('permit');        W.modules['stonehearth.lib.worker.worker_permit_manager'] = W.WPM
   W.RTS = load('safety');        W.modules['stonehearth/ai/actions/town_alert/run_to_safety_action.lua'] = W.RTS
   W.CC = load('conv');           W.modules['stonehearth.components.conversation.conversation_component'] = W.CC
   W.IC = load('initiate');       W.modules['stonehearth/ai/actions/conversation/conversation_initiate_action.lua'] = W.IC
   W.CS = load('service');        W.modules['stonehearth.services.server.conversation.conversation_service'] = W.CS
   stonehearth.conversation = setmetatable({ _is_in_range = function() return true end }, W.CS)   -- (the service instance)
   W.OT = load('opinion');        W.modules['stonehearth.data.traits.opinionated.opinionated_trait'] = W.OT
   W.SMC = load('subject')
   W.ItemSearch = load('search')
   W.IFC = load('finder')
   W.GNI = load('nearby');        W.modules['stonehearth.ai.actions.get_nearby_items_action'] = W.GNI
   -- the native item finder: found / exhausted driven by the test
   W.natives = {}
   function W.new_native(desc, key)
      local nf = { desc = desc, key = key, alive = true }
      function nf:set_source(l) self.loc = l; return self end
      function nf:get_start_location() return self.loc end
      function nf:set_should_sort() return self end
      function nf:set_max_distance() return self end
      function nf:set_found_cb(cb) self.found = cb; return self end
      function nf:set_exhausted_cb(cb) self.exhausted = cb; return self end
      function nf:set_reappraise_cb(cb) self.reappraise = cb; return self end
      function nf:start() return self end
      function nf:destroy() self.alive = false end
      W.natives[#W.natives + 1] = nf
      return nf
   end
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function run_timers(until_t)
   while true do
      local best
      for _, t in ipairs(W.timers) do
         if t.alive and t.at <= until_t and (best == nil or t.at < best.at) then best = t end
      end
      if not best then break end
      best.alive = false
      W.now = best.at
      best.fn()
   end
   W.now = until_t
end
local ON = { ['mods.stonehearth_expanded_bugfix.permit_earliest_expiry'] = true, ['mods.stonehearth_expanded_bugfix.safety_point_shared'] = true,
             ['mods.stonehearth_expanded_bugfix.talk_under_orders'] = true, ['mods.stonehearth_expanded_bugfix.opinion_keep_extreme'] = true }
local OFF = { ['mods.stonehearth_expanded_bugfix.permit_earliest_expiry'] = false, ['mods.stonehearth_expanded_bugfix.safety_point_shared'] = false,
              ['mods.stonehearth_expanded_bugfix.talk_under_orders'] = false, ['mods.stonehearth_expanded_bugfix.opinion_keep_extreme'] = false }   -- (on by default)
local ENT_IDS = 0
local function ent(name) ENT_IDS = ENT_IDS + 1; local e = { _name = name, _id = ENT_IDS }
   function e:get_id() return self._id end
   function e:is_valid() return true end
   return e
end

-- A. permits ------------------------------------------------------------------------------------------------------------
local function permits(config)
   world({ config = config })
   local m = W.WPM(ent('zone'), 2)
   local w1, w2 = ent('w1'), ent('w2')
   m:begin_working(w1); m:begin_working(w2)
   W.calls = {}
   W.now = 0; m:end_working(w1)                 -- expires at 4
   W.now = 3.5; m:end_working(w2)               -- expires at 7.5
   run_timers(20)
   return table.concat(W.calls, ', ')
end
local stock_calls = permits(OFF)
local our_calls = permits(ON)
expect(stock_calls == 'reconsider work is now available at 7.5', 'A: stock frees the place at the last permit: ' .. stock_calls)
expect(our_calls == 'reconsider work is now available at 5', 'A: the first released permit frees the place: ' .. our_calls)
expect(has('permit_earliest_expiry: applied'), 'A: applied')
-- re-arm: the permit the timer waited for is renewed meanwhile; the next released one still frees the place
local function rearm(config)
   world({ config = config })
   local m = W.WPM(ent('zone'), 2)
   local w1, w2 = ent('w1'), ent('w2')
   m:begin_working(w1); m:begin_working(w2)
   W.calls = {}
   W.now = 0; m:end_working(w1)                 -- 4
   W.now = 1; m:end_working(w2)                 -- 5
   W.now = 2; m:begin_working(w1)               -- renewed: no expiry
   run_timers(30)
   return table.concat(W.calls, ', ')
end
expect(rearm(ON) == 'reconsider work is now available at 6', 'A: re-armed for the next permit: ' .. rearm(ON))
expect(rearm(OFF) == '', 'A: stock stays full until someone asks (no timer left): ' .. rearm(OFF))

-- B. safety point ---------------------------------------------------------------------------------------------------------
world({ config = OFF })
expect(W.RTS._activity_sequence[2].args.ignore_leases == nil, 'B: stock search leaves ignore_leases unset')
world({ config = ON })
expect(has('safety_point_shared: applied') and W.RTS._activity_sequence[2].args.ignore_leases == true, 'B: the search accepts reserved points')
local point = ent('banner')
W.lease_free[point] = false
local bound = 0
stonehearth.town = { get_town = function() return { bind_to_safety_point = function() bound = bound + 1 end } end }
radiant.entities.get_player_id = function() return 'player_1' end
local inst = setmetatable({ _safety_point = point }, W.RTS._base_action)
W.RTS._base_action.start(inst, {}, ent('citizen'), {})
expect(bound == 1 and stonehearth_expanded_bugfix._safety_point_shared.reserved == 1, 'B: run counted as a reserved point, stock start ran')

-- C. talks under orders -----------------------------------------------------------------------------------------------------
local function unit(name, ai_idle)
   local e = ent(name)
   local comps = {
      ['stonehearth:ai'] = { is_any_activity_active = function() return ai_idle end },
      ['stonehearth:social'] = { get_talk_threshold = function() return 50 end,
            get_citizen_to_talk_to = function()   -- as stock social_component.lua:131: a citizen it can talk to, through the service
               if stonehearth.conversation:can_talk_to_entity(e, W.friend) then return W.friend end
            end },
      ['stonehearth:conversation'] = { is_in_conversation = function() return false end },
      ['stonehearth:expendable_resources'] = { get_value = function() return 20 end, get_min_value = function() return 0 end },
   }
   function e:get_component(n) return comps[n] end
   return e
end
local function friend()             -- an idle citizen with the real conversation component
   local f = ent('friend')
   local comps = { ['stonehearth:ai'] = { is_any_activity_active = function() return true end } }
   comps['stonehearth:conversation'] = setmetatable({ _entity = f, _in_conversation = false }, W.CC)
   function f:get_component(n) return comps[n] end
   return f
end
local function talk_ai(log)
   return { set_think_output = function() log[#log + 1] = 'set' end, clear_think_output = function() log[#log + 1] = 'clear' end,
            set_debug_progress = function() end, set_utility = function() log[#log + 1] = 'utility' end }
end
local function available(e) local c = setmetatable({ _entity = e, _in_conversation = false }, W.CC); return c:is_available() end
local function initiate(e, ready)
   local log = {}
   local a = setmetatable({ _ready = ready }, W.IC)
   a:_on_social_attr_changed(talk_ai(log), e, {})
   return table.concat(log, ',')
end
world({ config = OFF })
W.friend = friend()
local soldier = unit('soldier', true)
local stock_avail, stock_init = available(soldier), initiate(soldier, false)
world({ config = ON })
W.friend = friend()
expect(has('talk_under_orders: applied') and has('social_value_missing: applied'), 'C: applied (with social_value_missing)')
expect(W.IC._on_social_attr_changed ~= nil and stonehearth_expanded_bugfix._social_attr_wrapper == W.IC._on_social_attr_changed,
       'C: the talk action\'s _on_social_attr_changed is social_value_missing\'s alone (talk_under_orders moved off that slot)')
soldier = unit('soldier', true)
expect(available(soldier) == stock_avail and stock_avail == true, 'C: no order: available as stock')
expect(initiate(soldier, false) == stock_init and stock_init == 'set,utility', 'C: no order: starts a talk as stock (' .. stock_init .. ')')
W.commands[soldier] = { { type = 'hold' }, nil }
expect(available(soldier) == false, 'C: individual order: not available')
expect(initiate(soldier, false) == 'utility', 'C: individual order: does not start a talk (stock still sets its utility)')
expect(initiate(soldier, true) == 'clear,utility', 'C: individual order: a ready talk is taken back')
W.commands[soldier] = { nil, { type = 'party_hold' } }
expect(available(soldier) == false and initiate(soldier, false) == 'utility', 'C: party order: same')
W.commands[soldier] = nil
expect(available(soldier) == true and initiate(soldier, false) == 'set,utility', 'C: order over: stock again')
-- the partner under an order: refused by the service (its is_available); the one asking under an order: refused, not counted
-- for an invalid target (stock's nil answer kept)
W.commands[W.friend] = { { type = 'defend' }, nil }
expect(initiate(soldier, false) == 'utility', 'C: the partner under an order: no talk')
W.commands[W.friend] = nil
W.commands[soldier] = { { type = 'hold' }, nil }
local gone = ent('gone'); function gone:is_valid() return false end
expect(stonehearth.conversation:can_talk_to_entity(soldier, gone) == nil, 'C: an invalid target: stock\'s nil answer')
expect(stonehearth.conversation:can_talk_to_entity(soldier, nil) == nil, 'C: no target: stock\'s nil answer')
W.commands[soldier] = nil
expect(stonehearth_expanded_bugfix._talk_under_orders.held >= 3 and stonehearth_expanded_bugfix._talk_under_orders.refused >= 2,
       'C: counted (' .. stonehearth_expanded_bugfix._talk_under_orders.held .. ' as the one starting, '
       .. stonehearth_expanded_bugfix._talk_under_orders.refused .. ' as a partner)')
-- The other mod installed: decided at the first game loop. The twin in the slot (a stand-in: our own pass-through in a chunk named like
-- the other mod's file, put there before the first loop): ours takes the slot and wraps the stock one captured at file load
local function other_world(slot_src, slot_chunk)
   world({ config = ON, other_mod = {} })
   W.friend = friend()
   expect(has('talk_under_orders: another mod is installed: decided at the first game loop'), 'C/the other mod: decided at the first game loop')
   local stock = W.CS.can_talk_to_entity
   if slot_src then
      W.CS.can_talk_to_entity = assert(loadstring(slot_src, slot_chunk))(stock)
   end
   for _, fn in ipairs(W.loop) do fn() end
   return stock
end
local stock_ct = other_world('local f = ...; return function(self, e, t) V923_CALLS = (V923_CALLS or 0) + 1; return f(self, e, t) end', '@aoc/patches/v923_ordertalk.lua')
expect(has('talk_under_orders: took can_talk_to_entity from the other mod\'s fix (v923_ordertalk.lua)'), 'C/the other mod: the twin taken out of the slot')
soldier = unit('soldier', true)
W.commands[soldier] = { { type = 'hold' }, nil }
expect(initiate(soldier, false) == 'utility' and available(soldier) == false, 'C/the other mod: under an order: no talk, not available')
W.commands[soldier] = nil
expect(initiate(soldier, false) == 'set,utility', 'C/the other mod: no order: stock')
expect(rawget(_G, 'V923_CALLS') == nil, 'C/the other mod: the twin stand-in is out of the call chain (' .. tostring(rawget(_G, 'V923_CALLS')) .. ' calls)')
other_world(nil)
expect(has('talk_under_orders: applied at the first game loop'), 'C/the other mod: stock slot (the twin off): applied at the first game loop')
other_world('local f = ...; return function(self, e, t) return f(self, e, t) end', '@other_mod/conversation.lua')
expect(has('talk_under_orders: NOT applied at the first game loop (can_talk_to_entity is held by'), 'C/the other mod: another mod in the slot: ours stays out')

-- D. opinions -------------------------------------------------------------------------------------------------------------
local function opinions(config)
   world({ config = config })
   local trait = setmetatable({ _sv = {} }, W.OT)
   local smc_comp = {}
   trait._sv._entity = { get_component = function() return { set_sentiment_transform_fn = function(_, fn) smc_comp.fn = fn end } end }
   trait:post_activate()
   local smc = setmetatable({ _sv = { sentiment_transform_fn = smc_comp.fn } }, W.SMC)
   local out = {}
   for i = 1, 6 do out[#out + 1] = tostring(smc:_transform_sentiment(i <= 3 and 1 or -1)) end
   local mid = {}
   for i = 1, 4 do mid[#mid + 1] = tostring(smc:_transform_sentiment(0)) end
   return table.concat(out, ' '), table.concat(mid, ' ')
end
local s_ext, s_mid = opinions(OFF)
local o_ext, o_mid = opinions(ON)
expect(s_ext ~= '1 1 1 -1 -1 -1', 'D: stock re-rolls extreme opinions: ' .. s_ext)
expect(o_ext == '1 1 1 -1 -1 -1', 'D: extreme opinions stay: ' .. o_ext)
expect(o_mid == s_mid and not o_mid:find('0', 1, true), 'D: middle opinions pushed to an end as stock: ' .. o_mid .. ' / ' .. s_mid)

-- E. nearby items ---------------------------------------------------------------------------------------------------------
local function point(x)
   return setmetatable({ x = x }, { __tostring = function(p) return 'P(' .. p.x .. ')' end,
      __index = { distance_to_squared = function(a, b) return (a.x - b.x) ^ 2 end } })
end
local LOC = point(0)
local function items(count)
   local list = {}
   for i = 1, count do
      local it = ent('item' .. i)
      it._id = 5000 + i
      it._loc = point(i)
      W.entities[it._id] = it
      list[i] = it
   end
   return list
end
local function worker()
   local e = ent('hauler')
   local finder = setmetatable({ _entity = e }, W.IFC)
   finder:activate()
   function e:add_component(n) if n == 'stonehearth:item_finder' then return finder end end
   e._finder = finder
   return e
end
local FILTER = function() return true end
-- run: a keeper keeps a shared search alive with `found` items found (exhausted or not); then a GetNearbyItems starts,
-- optionally gets one more found item, and stops thinking. Callbacks on the shared search are counted after the start
-- and after stop_thinking.
local function nearby(config, found, exhausted, late)
   world({ config = config })
   local e = worker()
   local keeper = e._finder:find_reachable_entity_type(LOC, FILTER, function() return false end,
         { description = 'searching items on the ground nearby', max_distance = 10 })
   local nf = W.natives[1]
   for _, it in ipairs(items(found)) do nf.found(it) end
   if exhausted then nf.exhausted() end
   local out = {}
   local a = setmetatable({}, W.GNI)
   local ai = { set_debug_progress = function() end, set_think_output = function(_, o) out[#out + 1] = #o.items end }
   local ok, err = pcall(a.start_thinking, a, ai, e, { location = LOC, range = 10, filter_fn = FILTER })
   local late_ok, late_err = true, nil
   if late then
      local extra = items(found + 1)[found + 1]
      late_ok, late_err = pcall(nf.found, extra)
   end
   local function count()
      local search
      for _, s in pairs(e._finder._item_searches) do if s._description == 'searching items on the ground nearby' then search = s end end
      local cbs = 0
      if search then for _ in pairs(search._found_cbs) do cbs = cbs + 1 end for _ in pairs(search._exhausted_cbs) do cbs = cbs + 1 end end
      return cbs
   end
   local cbs = count()
   local stop_ok = pcall(a.stop_thinking, a, ai, e, {})
   return { ok = ok, err = err, out = table.concat(out, ','), cbs = cbs, after = count(), stop_ok = stop_ok, late_ok = late_ok,
            late_err = late_err, natives = #W.natives }
end
local STOCK_E = { ['mods.stonehearth_expanded_bugfix.nearby_items_early_end'] = false }   -- (the guard is on by default)
for k, v in pairs(OFF) do STOCK_E[k] = v end                                -- (and the other four, as before)
local s1, o1 = nearby(STOCK_E, 20, true), nearby(ON, 20, true)
expect(not s1.ok and tostring(s1.err):find('_results', 1, true), 'E: stock raises on the replayed exhaust: ' .. tostring(s1.err))
expect(s1.cbs == 3 and s1.after == 3, 'E: stock leaves its two callbacks on the shared search for good: ' .. s1.cbs .. ' / ' .. s1.after)
expect(o1.ok, 'E: no error: ' .. tostring(o1.err))
expect(o1.out == '16' and o1.after == 1, 'E: result published once (16 items); after stop_thinking only the keeper is left: ' .. o1.out .. ' / ' .. o1.after)
expect(has('nearby_items_early_end: applied'), 'E: applied (default on)')
local s3, o3 = nearby(STOCK_E, 20, false, true), nearby(ON, 20, false, true)
expect(s3.ok and o3.ok and s3.late_ok and o3.late_ok and s3.out == o3.out and s3.cbs == o3.cbs and s3.after == o3.after,
       'E: ended during the replay, not exhausted: same as stock (no error either way)')
for _, c in ipairs({ { 5, true }, { 5, false }, { 0, true } }) do
   local s, o = nearby(STOCK_E, c[1], c[2]), nearby(ON, c[1], c[2])
   expect(s.ok and o.ok and s.out == o.out and s.cbs == o.cbs and s.after == o.after and s.natives == o.natives,
          string.format('E: no early end (%d found, exhausted %s): same as stock (%s/%s, %d/%d cbs)', c[1], tostring(c[2]), s.out, o.out, s.cbs, o.cbs))
end

-- F. off / moved ----------------------------------------------------------------------------------------------------------
world({ config = {} })
for _, name in ipairs({ 'permit_earliest_expiry', 'safety_point_shared', 'talk_under_orders', 'opinion_keep_extreme' }) do
   expect(has(name .. ': applied') and not has(name .. ': NOT applied ('), 'F: ' .. name .. ' applied by default')
end
world({ config = OFF })
for _, name in ipairs({ 'permit_earliest_expiry', 'safety_point_shared', 'talk_under_orders', 'opinion_keep_extreme' }) do
   expect(has(name .. ': NOT applied (off (mods.stonehearth_expanded_bugfix.' .. name .. ' = false; default true)'), 'F: ' .. name .. ' off when set false')
end
world({ config = { ['mods.stonehearth_expanded_bugfix.nearby_items_early_end'] = false } })
expect(has('nearby_items_early_end: NOT applied (off'), 'F: nearby_items_early_end can be switched off')
local moved = {}
for k, s in pairs(SRC) do moved[k] = '\n' .. s end
world({ config = ON, src = moved })
for _, name in ipairs({ 'permit_earliest_expiry', 'safety_point_shared', 'talk_under_orders', 'opinion_keep_extreme', 'nearby_items_early_end' }) do
   expect(has(name .. ': NOT applied (') and not has(name .. ': applied'), 'F: ' .. name .. ' stands down on moved code')
end
world({ config = ON, other_mod = {} })
expect(has('permit_earliest_expiry: applied'), 'F: the other mod without ACE: applied (the other mod installs its fix in ACE games only)')

-- G. The other mod and ACE (D.0, 2026-12-11): decided at the first game loop; ours takes _start_expire_timer from the other mod's fix and
-- keeps the other mod's fix (another bug) in _expire_work_permits / is_work_available. The other mod's functions are stand-ins of our own
-- (one-line wrappers of stock's in chunks named like the other mod's patch files; nothing of the other mod's code), counting their calls.
local function twin_like(file, fn, key)
   return assert(loadstring('local fn, W, key = ...; return function(...) W.other_mod[key] = (W.other_mod[key] or 0) + 1; return fn(...) end',
                            '@aoc/patches/' .. file))(fn, W, key)
end
local function scenario()
   local m = W.WPM(ent('zone'), 2)
   local w1, w2 = ent('w1'), ent('w2')
   m:begin_working(w1); m:begin_working(w2)
   W.calls = {}
   W.now = 0; m:end_working(w1)
   W.now = 3.5; m:end_working(w2)
   run_timers(20)
   return table.concat(W.calls, ', ')
end
local function other_ace(o)
   world({ config = ON, other_mod = {}, ace = {} })
   W.other_mod = {}
   local apply_kept_stock = W.WPM._start_expire_timer
   local stock_sweep, stock_start = W.WPM._expire_work_permits, W.WPM._start_expire_timer
   if o.v622 ~= false then                                         -- The other mod installs after our apply (ACE's event)
      W.WPM._expire_work_permits = twin_like('v622_permitwake.lua', stock_sweep, 'v622_sweep')
      W.WPM.is_work_available = twin_like('v622_permitwake.lua', W.WPM.is_work_available, 'v622_query')
   end
   if o.v973 ~= false then W.WPM._start_expire_timer = twin_like(o.v973_file or 'v973_permitearly.lua', stock_start, 'v973') end
   if o.sweep_other then W.WPM._expire_work_permits = twin_like('../../other_mod/x.lua', stock_sweep, 'other') end
   local decided = has('permit_earliest_expiry: another mod is installed: decided at the first game loop') and not has('permit_earliest_expiry: applied')
         and apply_kept_stock == stock_start
   for _, fn in ipairs(W.loop) do fn() end
   return decided
end
expect(other_ace({}), 'G: the other mod and ACE: nothing at apply, decided at the first game loop (stock left for the other mod\'s install)')
expect(has('permit_earliest_expiry: took WorkerPermitManager:_start_expire_timer from the other mod\'s fix (v973_permitearly.lua)')
       and has('permit_earliest_expiry: applied at the first game loop'), 'G1: took the slot from the twin')
local g1 = scenario()
expect(g1 == 'reconsider work is now available at 5' and (W.other_mod.v973 or 0) == 0 and (W.other_mod.v622_sweep or 0) > 0,
       'G1: ours frees the place at the first permit, the twin out of the chain, the twin\'s sweep runs: ' .. g1 .. ' / v973 '
       .. tostring(W.other_mod.v973) .. ' / v622 ' .. tostring(W.other_mod.v622_sweep))
other_ace({ v973 = false })
expect(has('permit_earliest_expiry: applied at the first game loop') and not has('took WorkerPermitManager'), 'G2: the twin off: ours over stock')
expect(scenario() == 'reconsider work is now available at 5', 'G2: ours runs')
other_ace({ v973_file = '../../other_mod/y.lua' })
expect(has('permit_earliest_expiry: NOT applied at the first game loop (_start_expire_timer is held by'), 'G3: another mod in the slot: ours stays out')
other_ace({ v622 = false, sweep_other = true })
expect(has('permit_earliest_expiry: NOT applied at the first game loop (WorkerPermitManager _expire_work_permits / end_working'), 'G4: sweep not stock nor the twin: stays out')
world({ config = OFF, other_mod = {}, ace = {} })
expect(has('permit_earliest_expiry: NOT applied (off') and not has('permit_earliest_expiry: another mod is installed'), 'G5: off: nothing deferred')

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

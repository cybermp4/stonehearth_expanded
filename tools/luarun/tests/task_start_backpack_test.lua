-- Offline test for stonehearth_expanded_bugfix task_start_backpack and stonehearth_expanded_ace PATCH 112
-- task_start_backpack_ace (1.1 item 19 option 3: a task start that first drops what the citizen carries puts it into the
-- backpack; user 2026-12-03: no item on the ground on the way to a task). Loads the REAL stock 1.1.0.949 and Workshop ACE
-- task-start files through stock's compound_action_factory.lua (an ACE game loads ACE's file where ACE's manifest
-- overrides the stock path), and the real drop_carrying_now_action.lua / maybe_drop_carrying_now.lua /
-- wait_at_safety_point_action.lua / conversation_talk_action.lua. (The full backpack's walk into storage first:
-- backpack_storage_test, which has the storages.)
--  A. on by default; switched off: nothing marked, DropCarryingNow stock's; stock game: 23 task starts marked at their
--     drop step only (the food container's second drop stays stock), the ones that cannot wait marked stay too, the two
--     drops inside a run marked through a proxy of the AI, DropCarryingNow's arguments declared, the step lists otherwise
--     unchanged; ACE game, both apply orders: 15 stock + 14 ACE starts (8 of them ACE's overrides of stock paths); ACE's
--     own switch off: ACE's starts stay stock; the other mod; a changed DropCarryingNow think / run: not applied; a renamed step, an
--     extra step, a changed start_thinking (stock and ACE), a changed run inside: that one keeps the stock drop; no
--     building service (DropCarryingNow:run stock's, not build_site_drops' wrapper): applied
--  B. a marked drop puts the item into the backpack (thinking: out of the hands into the think-time backpack, one output;
--     run: no putdown, nothing on the ground, the item keeps its owner: a lent worker's item stays the other town's, an
--     unowned one gets none), counted; an unmarked drop: stock; a full backpack (think or run; no storage walk here):
--     over its capacity by one; already over: forced on the ground; no backpack, another storage type, an NPC: stock,
--     counted; not a catalog item, a creature, a root form with an icon, an icon whose root is in the world: forced on the
--     ground; add_item refusing: back in the hands, then forced; carrying gone by the run; on a build site already over
--     (placed outside by build_site_drops) or with room (into the backpack); the later drop of a put-away item counted near
--     / far; ACE's own marked step; the safety-point wait and a conversation's talk; switch off: stock even with the
--     argument
--  C. wrong_material_backpack: a lent builder's wrong material keeps its owner in the backpack; full: over its capacity;
--     already over: forced
-- Usage: luarun.exe <lua dll> task_start_backpack_test.lua <stock stonehearth dir> <radiant dir> <ACE dir>
--          <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> [mutation]
--   mutations (each must FAIL): see MUT
local K, R, A, BF_PATH, EA_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. p); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BF_SRC, EA_SRC = read(BF_PATH), read(EA_PATH)
local MUT = {
   default_off = { 'bf', "TSB.on = function() return config('task_start_backpack', true) == true end", "TSB.on = function() return config('task_start_backpack', false) == true end" },
   mark_second_food_drop = { 'bf', "reserve_entity drop_carrying_now get_food_from_container_adjacent' },", "reserve_entity DROP get_food_from_container_adjacent' }," },
   no_step_check = { 'bf', "      if type(a) ~= 'table' or a.name ~= name then\n         return false, 'its steps changed (step '", "      if false then\n         return false, 'its steps changed (step '" },
   no_count_check = { 'bf', "   if #seq ~= #want then\n      return false, 'its steps changed (' .. #seq .. ' instead of ' .. #want .. ')'\n   end\n   for i, name in ipairs(want) do\n      local a = seq[i]", "   if false then\n      return false, 'its steps changed (' .. #seq .. ' instead of ' .. #want .. ')'\n   end\n   for i, name in ipairs(want) do\n      local a = seq[i]" },
   no_think_full_check = { 'bf', "   if think_storage.full then\n      return 'backpack_full'\n   end\n", "" },
   no_over_limit = { 'bf', "   if over and (not allow_over or not TSB.over_ok() or storage:get_num_items() >= storage:get_capacity() + TSB.OVER) then\n", "   if over and (not allow_over or not TSB.over_ok()) then\n" },
   over_without_bts = { 'bf', "   if over and (not allow_over or not TSB.over_ok() or storage", "   if over and (not allow_over or storage" },
   no_reconsider = { 'bf', "         pcall(stonehearth.ai.reconsider_entity, stonehearth.ai, item, 'added item to storage')\n", "" },
   no_npc_check = { 'bf', "   local okn, npc = pcall(stonehearth.player.is_npc, stonehearth.player, entity)\n   if not okn or npc then\n      return 'npc'", "   local okn, npc = pcall(stonehearth.player.is_npc, stonehearth.player, entity)\n   if false then\n      return 'npc'" },
   owner_not_kept = { 'bf', "   if storage:add_item(item, over or nil, backpack_owner(item)) then\n", "   if storage:add_item(item, over or nil) then\n" },
   no_recarry = { 'bf', "   if cb then cb:set_carrying(item) end", "   if false then cb:set_carrying(item) end" },
   no_dcn_pin = { 'bf', "   if not same_span(DCN.start_thinking, TSB.DCN_FILE, 27, 30) then\n", "   if false then\n" },
   ace_ignores_switch = { 'ea', "   if not tsb.on() then\n", "   if false then\n" },
   ace_no_stay = { 'ea', "s[3], s[4], s[5], s[6], s[7])", "s[3], s[4], s[5], s[6])" },
   no_type_check = { 'bf', "   if not real or real:get_type() ~= 'backpack' then\n", "   if not real then\n" },
   no_forms_check = { 'bf', "   if iconic and item == root then\n", "   if false then\n" },
   no_ace_source_check = { 'bf', "         return false, 'ace'                                   -- ACE overrides this file", "         return false, 'acx'                                   -- ACE overrides this file" },
   stow_unmarked = { 'bf', "         if carrying and type(args) == 'table' and args[TSB.ARG] then\n", "         if carrying then\n" },
   no_stay_mark = { 'bf', "[TSB.STAY] = stay and true or nil", "[TSB.STAY] = nil" },
   no_run_wrap = { 'bf', "      return inner(self, TSB.proxy(ai, TSB.DROP, { [TSB.ARG] = true, [TSB.STAY] = true }), entity, args)", "      return inner(self, ai, entity, args)" },
   no_run_pin = { 'bf', "   if not same_span(cls.run, path, first, last) then\n", "   if false then\n" },
   wmb_no_over = { 'bf', "tsb.stow_now(entity, true)   -- keeps its owner", "tsb.stow_now(entity, false)   -- keeps its owner" },
   wmb_refused_uncounted = { 'bf', "      elseif storage then\n         self._shexp_backpack = 'refused'", "      elseif false then\n         self._shexp_backpack = 'refused'" },
   -- the unowned bed start waits for ACE's monkey patching (shared_filters)
   no_after_ace = { 'bf', "TSB.AFTER_ACE = { ['sleeping/sleep_in_unowned_bed_action.lua'] = true }", "TSB.AFTER_ACE = {}" },
   ace_global_ignored = { 'bf', "local wait_ace = rawget(_G, 'stonehearth_ace') ~= nil and not TSB.ace_patched", "local wait_ace = false" },
   patched_flag_ignored = { 'bf', "local wait_ace = rawget(_G, 'stonehearth_ace') ~= nil and not TSB.ace_patched", "local wait_ace = rawget(_G, 'stonehearth_ace') ~= nil" },
   late_never_marked = { 'bf', "      local ok, err = pcall(TSB.mark_late)\n", "      local ok, err = true, nil\n" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   if m[1] == 'bf' then BF_SRC, n = BF_SRC:gsub(m[2]:gsub('%p', '%%%0'), (m[3]:gsub('%%', '%%%%')))
   else EA_SRC, n = EA_SRC:gsub(m[2]:gsub('%p', '%%%0'), (m[3]:gsub('%%', '%%%%'))) end
   assert(n == 1, 'mutation did not apply: ' .. MUTATION .. ' (' .. n .. ')')
end
local setfenv = setfenv                     -- (the harness's own: the task files load in a permissive environment)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local failures = 0
local function expect(c, what) if not c then failures = failures + 1; print('FAIL: ' .. what) end end

-- Point3 (radiant's: fields x y z, + - unary - and * number, to_closest_int, key_value)
local PM = {}
local P3
PM.__index = { key_value = function(p) return p.x .. ',' .. p.y .. ',' .. p.z end,
               to_closest_int = function(p) return P3(math.floor(p.x + 0.5), math.floor(p.y + 0.5), math.floor(p.z + 0.5)) end }
PM.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
PM.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
PM.__unm = function(a) return P3(-a.x, -a.y, -a.z) end
PM.__mul = function(a, b) if type(a) == 'number' then a, b = b, a end return P3(a.x * b, a.y * b, a.z * b) end
PM.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
PM.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
P3 = function(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
local Point3 = setmetatable({ unit_z = P3(0, 0, 1), unit_y = P3(0, 1, 0), zero = P3(0, 0, 0) }, { __call = function(_, x, y, z) return P3(x, y, z) end })
local function cube(x0, y0, z0, x1, y1, z1) return { min = P3(x0, y0, z0), max = P3(x1, y1, z1) } end

local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end

-- the task files' load-time code reads services this world does not model: anything missing is "any"
local any
local AM = {}
AM.__index = function() return any end
AM.__call = function() return any end
AM.__add = function() return any end; AM.__sub = AM.__add; AM.__mul = AM.__add; AM.__div = AM.__add; AM.__unm = AM.__add
AM.__concat = function() return 'any' end
any = setmetatable({}, AM)
local function perm(t)
   return setmetatable({}, { __index = function(_, k)
      local v = t[k]
      if v == nil then return any end
      if type(v) == 'table' and getmetatable(v) == nil then return perm(v) end
      return v
   end })
end
local function live(name, own)   -- _G[name] as the current world has it, permissive
   return setmetatable(own or {}, { __index = function(_, k)
      local v = _G[name][k]
      if v == nil then return any end
      if type(v) == 'table' and getmetatable(v) == nil then return perm(v) end
      return v
   end })
end
local W
local TASK_ENV = setmetatable({
   -- shared_filters: the module ACE's monkey patching changes in place (W.ace_patch); everything else a stand-in
   require = function(p) if p == 'ai.filters.shared_filters' and W and W.shared_filters then return W.shared_filters end return any end,
   stonehearth = live('stonehearth'),
   radiant = live('radiant', { log = { create_logger = function() return any end },
                               mods = { require = function() return any end, load_script = function() return any end } }),
   _radiant = live('_radiant'),
}, { __index = function(_, k) local v = _G[k]; if v == nil then return any end return v end })

-- ACE's manifest: the stock AI action paths it overrides -> its file under ai/actions/
local OVERRIDES = {}
if A and A ~= '' then
   for from, to in read(A .. '/manifest.json'):gmatch('"(stonehearth/ai/actions/[^"]+)"%s*:%s*"([^"]+)"') do
      local rel = to:match('^file%(ai/actions/(.+)%)$') or to:match('^stonehearth_ace/ai/actions/(.+)$')
      if rel then OVERRIDES[from] = rel end
   end
end

-- the task starts and the drop step each one marks (this test's own list, by step index; s: marked stay, it cannot wait)
local STOCK = {
   { 'admire_fire_action.lua', '1' }, { 'celebrate_congregate_action.lua', '1' }, { 'change_job_using_talisman_action.lua', '1' },
   { 'chase_patrol_party_action.lua', '2s' }, { 'collect_animal_for_pasture_from_world.lua', '2' }, { 'collect_ingredient.lua', '1' },
   { 'combat/combat_action.lua', '1s' }, { 'find_stray_animal_action.lua', '1' }, { 'get_food_container_from_storage.lua', '1' },
   { 'get_food_from_container.lua', '1' }, { 'get_food_from_storage.lua', '1' }, { 'get_food_on_ground_action.lua', '1' },
   { 'mining/dig_action.lua', '4' }, { 'patrol_as_party_action.lua', '2s' }, { 'repair_entity_action.lua', '1' },
   { 'siege/run_to_siege_object.lua', '1s' }, { 'sleeping/sleep_in_own_bed_action.lua', '1' }, { 'sleeping/sleep_in_unowned_bed_action.lua', '1' },
   { 'sleeping/sleep_on_ground_action.lua', '1' }, { 'town_alert/run_to_safety_action.lua', '1s' },
   { 'upgrade_equipment/upgrade_equipment_action.lua', '2' }, { 'clear_carrying_drop_now_action.lua', '1s' },
   { 'conversation/conversation_move_into_position_action.lua', '1s' },
}
local ACE = {
   { 'stonehearth/ai/actions/admire_fire_action.lua', '1' }, { 'stonehearth/ai/actions/change_job_using_talisman_action.lua', '1' },
   { 'stonehearth/ai/actions/chase_patrol_party_action.lua', '5s' }, { 'stonehearth/ai/actions/collect_ingredient.lua', '1' },
   { 'stonehearth/ai/actions/get_food_container_from_storage.lua', '1' }, { 'stonehearth/ai/actions/get_food_from_container.lua', '1' },
   { 'stonehearth/ai/actions/patrol_as_party_action.lua', '5s' }, { 'stonehearth/ai/actions/repair_entity_action.lua', '3' },
   { 'stonehearth_ace/ai/actions/drinking/get_drink_container_from_storage.lua', '1' },
   { 'stonehearth_ace/ai/actions/drinking/get_drink_from_container.lua', '1' },
   { 'stonehearth_ace/ai/actions/sleeping/pass_out_action.lua', '1s' },
   { 'stonehearth_ace/ai/actions/sleeping/sleep_in_military_bed_action.lua', '1' },
   { 'stonehearth_ace/ai/actions/siege/basic_run_to_siege_object.lua', '1s' },
   { 'stonehearth_ace/ai/actions/transform/transform_entity_with_ingredient_action.lua', '3' },
}
-- the drops inside a run
local SAFETY = 'stonehearth/ai/actions/town_alert/wait_at_safety_point_action.lua'
local TALK = 'stonehearth/ai/actions/conversation/conversation_talk_action.lua'
local TASKS = { [SAFETY] = true, [TALK] = true }
for _, s in ipairs(STOCK) do TASKS['stonehearth/ai/actions/' .. s[1]] = true end
for _, s in ipairs(ACE) do TASKS[s[1]] = true end
local ACE_OVERRIDDEN = 0
for _, s in ipairs(ACE) do if s[1]:find('^stonehearth/') then ACE_OVERRIDDEN = ACE_OVERRIDDEN + 1 end end

-- a task file as the game's load_script gives it: { chunk name, file }
local function where(path)
   if path:find('^stonehearth_ace/') then return path, A .. '/' .. path:sub(#'stonehearth_ace/' + 1) end
   if W.ace and OVERRIDES[path] then return 'stonehearth_ace/ai/actions/' .. OVERRIDES[path], A .. '/ai/actions/' .. OVERRIDES[path] end
   return path, K .. '/' .. path:sub(#'stonehearth/' + 1)
end
local function load_task(path)
   local name, file = where(path)
   local src = read(file)
   if W.edit[name] then src = W.edit[name](src) end
   local chunk = assert(loadstring(src, '@' .. name))
   setfenv(chunk, TASK_ENV)
   return chunk()
end

local function world(opts)
   opts = opts or {}
   W = { solid = {}, log = {}, cfg = opts.cfg or {}, buildings = {}, trace = {}, executed = {}, next_id = 0, ace = opts.ace,
         edit = opts.edit or {}, tasks = {}, inventories = { player_1 = {}, player_2 = {} }, ace_listeners = {} }
   -- stonehearth.ai.filters.shared_filters as stock has it; ACE's monkey patching (radiant:required_loaded, before ACE's
   -- event stonehearth_ace:server:required_loaded) mixes its own make_is_unowned_available_bed_filter into the same table
   W.STOCK_BED_FILTER = function() return 'stock' end
   W.ACE_BED_FILTER = function() return 'ace' end
   W.shared_filters = { make_is_unowned_available_bed_filter = W.STOCK_BED_FILTER }
   function W.ace_required_loaded()
      W.shared_filters.make_is_unowned_available_bed_filter = W.ACE_BED_FILTER
      for _, f in ipairs(W.ace_listeners) do f() end
   end
   local function k(x, y, z) return x .. ',' .. y .. ',' .. z end
   function W.set(x, y, z, v) W.solid[k(x, y, z)] = v and true or nil end
   function W.box(x0, y0, z0, x1, y1, z1, v) for x = x0, x1 do for y = y0, y1 do for z = z0, z1 do W.set(x, y, z, v ~= false) end end end end
   function W.is_solid(p) return p.y < 0 or W.solid[k(p.x, p.y, p.z)] == true end
   function W.standable(p) return not W.is_solid(p) and not W.is_solid(P3(p.x, p.y + 1, p.z)) and W.is_solid(P3(p.x, p.y - 1, p.z)) end
   function W.get_standable_point(p)
      local c = P3(p.x, p.y, p.z)
      if W.is_solid(c) or W.is_solid(P3(c.x, c.y + 1, c.z)) then
         for _ = 1, 64 do c = P3(c.x, c.y + 1, c.z); if W.standable(c) then return c end end
         return p
      end
      for _ = 1, 64 do if W.standable(c) then return c end c = P3(c.x, c.y - 1, c.z) end
      return p
   end
   function W.entity(kind, loc)
      W.next_id = W.next_id + 1
      local e = { id = W.next_id, kind = kind, loc = loc, valid = true, comps = {} }
      function e:get_id() return self.id end
      function e:is_valid() return self.valid end
      function e:get_component(n) return self.comps[n] end
      function e:get_uri() return self.uri or 'stonehearth:resources:wood:oak_log' end
      function e:get_player_id() if self.player == nil then return 'player_1' end return self.player end
      function e:add_component(n)
         if n == 'mob' then return { get_facing = function() return e.facing or 0 end, get_world_grid_location = function() return e.loc end } end
         self.comps[n] = self.comps[n] or {}
         return self.comps[n]
      end
      setmetatable(e, { __tostring = function() return kind .. e.id end })
      return e
   end
   function W.building(status, b)
      local ent = W.entity('building', nil)
      ent.comps['stonehearth:build2:building'] = { get_building_status = function() return status end, get_bounds = function() return b end }
      W.buildings[#W.buildings + 1] = ent
      return ent
   end
   function W.task(path)
      if not W.tasks[path] then W.tasks[path] = load_task(path) end
      return W.tasks[path]
   end
   _G._physics = { is_standable = function(_, e, p) return W.standable(p) end, get_standable_point = function(_, e, p) return W.get_standable_point(p) end }
   _G.class = class
   _G._radiant = { csg = { Point3 = Point3 }, sim = { topology = { are_strictly_connected = function() return true end } },
                   om = { Entity = {} }, math = { get_default_rng = function() return { get_int = function(_, a) return a end, get_real = function(_, a) return a end } end } }
   local function place(e, p) e.loc = p; W.trace[#W.trace + 1] = 'place ' .. tostring(e) .. ' ' .. tostring(p) end
   _G.radiant = {
      class = class,
      log = { create_logger = function() local lg = {}; local f = function() return lg end; for _, n in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'set_entity' }) do lg[n] = f end; return lg end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = function() end },
      util = { get_global_config = function(key, d)
                  local short = key:gsub('^mods%.stonehearth_expanded_bugfix%.', ''):gsub('^mods%.stonehearth%.', '')
                  local v = W.cfg[short]; if v == nil then return d end return v end,
               is_number = function(v) return type(v) == 'number' end },
      events = { listen = function(o, ev, a, b)
                    if ev == 'radiant:required_loaded' then W.bf_required_loaded = function() b(a) end end
                    -- (every listener: the bugfix's late marking and PATCH 112's LATE_FIXES, in the order they listened)
                    if ev == 'stonehearth_ace:server:required_loaded' then W.ace_listeners[#W.ace_listeners + 1] = function() (b or a)(a) end end
                    return { destroy = function() end } end,
                 listen_once = function() return { destroy = function() end } end, trigger_async = function() end, trigger = function() end },
      get_realtime = function() return 0 end,
      math = { round = function(v) return math.floor(v + 0.5) end,
               rotate_about_y_axis = function(v, deg)
                  local d = deg % 360
                  if d == 0 then return v elseif d == 90 then return P3(v.z, v.y, -v.x) elseif d == 180 then return P3(-v.x, v.y, -v.z) else return P3(-v.z, v.y, v.x) end
               end },
      entities = {
         get_world_grid_location = function(e) return e.loc end,
         get_carrying = function(e) return e.carrying end,
         is_carrying = function(e) return e.carrying ~= nil end,
         remove_carrying = function(e) local c = e.carrying; e.carrying = nil; return c end,
         drop_carrying_on_ground = function(e, p) local c = e.carrying; e.carrying = nil; if c then place(c, p) end end,
         turn_to_face = function() end,
         get_entity_data = function() return nil end,
         is_material = function(item, m) return item.material == m end,
         set_player_id = function() end,
         get_player_id = function(e) return e:get_player_id() end,
         add_buff = function() end, has_buff = function() return false end,
      },
      terrain = { is_standable = function(e, p) if p == nil then p = e end return W.standable(p) end,
                  place_entity_at_exact_location = function(e, p) place(e, p) end,
                  place_entity = function(e, p) place(e, p) end,
                  find_placement_point = function(p) return P3(p.x + 1, p.y, p.z) end },
      gamestate = { set_timer = function() return { destroy = function() end } end, set_interval = function() return { destroy = function() end } end, now = function() return 0 end },
      set_realtime_timer = function() return { destroy = function() end } end,
      effects = { run_effect = function() return { set_finished_cb = function() end, stop = function() end } end },
      mods = { load_script = function(p)
                  local v = W.scripts[p]
                  if v ~= nil then return v end
                  if TASKS[p] then return W.task(p) end
                  error('not stubbed ' .. p)
               end,
               require = function(p) return W.modules[p] end },
   }
   local function map(list) return { each = function() local i = 0; return function() i = i + 1; local v = list[i]; if v then return v.id or i, v end end end } end
   _G.stonehearth = {
      constants = { building = { building_status = { NONE = 0, PLANNING = 1, BUILDING = 2, PAUSED = 3, FINISHED = 4 } },
                    sleep = { MIN_SLEEPINESS_TO_SLEEP_ON_GROUND = 30, MAX_SLEEPINESS = 100 },
                    construction = { NO_MATERIAL = 'none' }, effects = {}, effect_times = {} },
      building = (not opts.no_building) and { get_buildings = function() return map(W.buildings) end } or nil,
      ai = { create_activity = function(_, name, args) return { name = name, args = args or {} } end,
             CALL = function(fn, ...) return { CALL = fn } end,   -- (the function as the task file took it when it loaded)
             reconsider_entity = function(_, e) W.reconsidered[#W.reconsidered + 1] = e end, NIL = W },   -- (NIL: any unique value)
      town = { get_town = function() return { get_landing_location = function() return P3(0, 0, 0) end } end },
      calendar = { parse_duration = function() return 1000 end, get_elapsed_time = function() return 0 end, debug_game_seconds_to_realtime = function(_, s) return s end },
      combat = {},
      catalog = { is_item = function(_, uri) return uri ~= 'test:not_an_item' end },
      player = { is_npc = function(_, e) return e.npc == true end },
      inventory = { get_inventory = function(_, p) return W.inventories[p] end },
   }
   local Factory = assert(loadstring(read(K .. '/services/server/ai/compound_action_factory.lua'), '@stonehearth/services/server/ai/compound_action_factory.lua'))()
   stonehearth.ai.create_compound_action = function(_, cls) return Factory(cls) end
   -- the drop actions (stock files)
   local dcn_src = read(K .. '/ai/actions/drop_carrying_now_action.lua')
   if opts.changed_dcn_think then       -- start_thinking one line longer, run where it was
      local n
      dcn_src, n = dcn_src:gsub('   ai:set_think_output%(%)\nend\n\n%-%- Drops whatever we are carrying%.\n', '   ai:set_think_output()\n   local _ = nil\nend\n\n')
      assert(n == 1, 'changed_dcn_think')
   end
   if opts.changed_dcn_run then dcn_src = dcn_src:gsub('function DropCarryingNow:run%(ai, entity, args%)\n', 'function DropCarryingNow:run(ai, entity, args)\n   local _ = nil\n') end
   W.DCN = assert(loadstring(dcn_src, '@stonehearth/ai/actions/drop_carrying_now_action.lua'))()
   W.DCN_think, W.DCN_run = W.DCN.start_thinking, W.DCN.run
   W.MDCN = assert(loadstring(read(K .. '/ai/actions/maybe_drop_carrying_now.lua'), '@stonehearth/ai/actions/maybe_drop_carrying_now.lua'))()
   W.forms = { get_forms = function(e) if e.forms then return e.forms.root, e.forms.iconic end end,
               get_in_world_form = function(e) return e.forms and e.forms.in_world end }
   W.scripts = { ['stonehearth/ai/actions/drop_carrying_now_action.lua'] = W.DCN, ['stonehearth/ai/actions/maybe_drop_carrying_now.lua'] = W.MDCN }
   W.modules = { ['stonehearth.lib.entity_forms.entity_forms_lib'] = W.forms }
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil
   _G.stonehearth_ace = opts.ace and {} or nil                 -- (ACE's global: its server script loaded)
   assert(loadstring(BF_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   if opts.ace then
      assert(loadstring(EA_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   end
   if opts.ace_first then W.ace_required_loaded(); W.bf_required_loaded()
   else W.bf_required_loaded(); if opts.ace then W.ace_required_loaded() end end
   -- backpack_to_storage as the game has it (its drop action is not in this world: marked installed; no_bts: not applied)
   local bts = rawget(stonehearth_expanded_bugfix, '_backpack_to_storage')
   if bts and not bts.installed and not opts.no_bts then bts.installed = { offline = true } end
   W.reconsidered = {}
   _G.aoc = nil
   return W
end
-- the log line from s on (the mod's own prefix left out)
local function has(s) for _, l in ipairs(W.log) do local at = l:find(s, 1, true); if at then return l:sub(at) end end return nil end
local function TSB() return stonehearth_expanded_bugfix._task_start_backpack end
local function marked(path)
   local t = {}
   for i, a in ipairs(W.task(path)._activity_sequence) do
      if a.name == 'stonehearth:drop_carrying_now' and type(a.args) == 'table' and next(a.args) ~= nil then
         t[#t + 1] = i .. (a.args.stonehearth_expanded_stow == true and '' or '?') .. (a.args.stonehearth_expanded_stay == true and 's' or '')
      end
   end
   return table.concat(t, ',')
end
-- the starts this world marks: { load path, step } (an ACE game: the stock ones ACE does not override, and ACE's)
local function expected(ace)
   local t = {}
   for _, s in ipairs(STOCK) do
      local p = 'stonehearth/ai/actions/' .. s[1]
      if not (ace and OVERRIDES[p]) then t[#t + 1] = { p, s[2] } end
   end
   if ace then for _, s in ipairs(ACE) do t[#t + 1] = s end end
   return t
end
local function all_marked(list, what)
   local bad = {}
   for _, s in ipairs(list) do
      local got = marked(s[1])
      if got ~= tostring(s[2]) then bad[#bad + 1] = s[1] .. '=' .. got end
   end
   expect(#bad == 0, what .. ': marked at their drop step only (' .. table.concat(bad, '; ') .. ')')
end
local function none_marked(list, what)
   local bad = {}
   for _, s in ipairs(list) do
      local got = marked(s[1])
      if got ~= '' then bad[#bad + 1] = s[1] .. '=' .. got end
   end
   expect(#bad == 0, what .. ': nothing marked (' .. table.concat(bad, '; ') .. ')')
end
local function names(list) local t = {}; for _, x in ipairs(list) do t[#t + 1] = x.name end return table.concat(t, ' > ') end

local AI = { execute = function(_, name, args) W.executed[#W.executed + 1] = { name = name, args = args } end, set_think_output = function() W.think = (W.think or 0) + 1 end }
-- a citizen; its backpack is the real storage component (add_item records the owner it was given), CURRENT.storage
-- the AI's think-time copy
local function citizen(loc, carrying, o)
   o = o or {}
   local c = W.entity('citizen', loc)
   c.comps['stonehearth:ai'] = {}
   c.carrying = carrying
   c.npc = o.npc
   c.comps['stonehearth:carry_block'] = { set_carrying = function(_, i) c.carrying = i end }
   if not o.no_backpack then
      -- (add_item refuses a full one unless forced, as storage_component.lua's; full_at_run: full of other items; over:
      -- one more than its capacity)
      local bp = { type = o.storage_type or 'backpack', items = {}, owners = {}, capacity = 4, refuse = o.refuse,
                   get_type = function(s) return s.type end,
                   is_full = function(s) return #s.items >= s.capacity end, is_empty = function(s) return #s.items == 0 end,
                   get_num_items = function(s) return #s.items end, get_capacity = function(s) return s.capacity end,
                   add_item = function(s, i, force, owner)
                      if s.refuse then return false end
                      if #s.items >= s.capacity and not force then return false end
                      s.items[#s.items + 1] = i; s.owners[#s.items] = owner or '(none)'
                      return true
                   end }
      for _ = 1, (o.over and bp.capacity + 1) or (o.full_at_run and bp.capacity) or 0 do bp.items[#bp.items + 1] = W.entity('filler', nil) end
      c.comps['stonehearth:storage'] = bp
   end
   return c
end
local function last(c) local bp = c.comps['stonehearth:storage']; return bp.items[#bp.items], bp.owners[#bp.items], #bp.items end
local function item(o) o = o or {}; local i = W.entity('item', nil); i.uri = o.uri; i.player = o.player; i.material = o.material; return i end
local function think_ai(carrying, o)
   o = o or {}
   local st = nil
   if not o.no_backpack then st = { full = o.full_at_think or false, items = {}, add_item = function(s, i) s.items[#s.items + 1] = i end } end
   W.think = 0
   return setmetatable({ CURRENT = { carrying = carrying, storage = st } }, { __index = AI })
end
-- one drop_carrying_now (start_thinking, then run) with these args
local function drop(c, it, args, o)
   o = o or {}
   W.executed = {}
   local ai = think_ai(it, o)
   local d = setmetatable({}, W.DCN)
   d:start_thinking(ai, c, args)
   local th = { carrying = ai.CURRENT.carrying, stored = ai.CURRENT.storage and #ai.CURRENT.storage.items or 0, outs = W.think }
   if o.lose_carrying then c.carrying = nil end
   if o.full_by_run then
      local bp = c.comps['stonehearth:storage']
      while #bp.items < bp.capacity do bp.items[#bp.items + 1] = W.entity('filler', nil) end
   end
   d:run(ai, c, args)
   return th
end
local function counts(want)
   local bad = {}
   for k, v in pairs(TSB().counts) do if v ~= (want[k] or 0) then bad[#bad + 1] = k .. '=' .. v end end
   table.sort(bad)
   return #bad == 0, table.concat(bad, ' ')
end
local ON = { task_start_backpack = true }
local FOOD = 'stonehearth/ai/actions/get_food_on_ground_action.lua'
local function mark_args(path, i) return W.task(path or FOOD)._activity_sequence[i or 1].args end
-- the bed filter the unowned bed start took when its file loaded (step 2, goto_entity_type: ai.CALL(filter, ai.ENTITY))
local function bed_filter()
   local a = W.task('stonehearth/ai/actions/sleeping/sleep_in_unowned_bed_action.lua')._activity_sequence[2]
   return a and a.name == 'stonehearth:goto_entity_type' and type(a.args.filter_fn) == 'table' and a.args.filter_fn.CALL or nil
end

-- A ------------------------------------------------------------------------------------------------------------------
-- the lists themselves
do
   local n = 0
   for _, s in ipairs(STOCK) do if OVERRIDES['stonehearth/ai/actions/' .. s[1]] then n = n + 1 end end
   expect(n == ACE_OVERRIDDEN and n == 8, 'A: ACE overrides 8 of the stock task starts, the 8 in its own list (' .. n .. ')')
   for _, s in ipairs(ACE) do
      if s[1]:find('^stonehearth/') then expect(OVERRIDES[s[1]] ~= nil, 'A: ACE overrides ' .. s[1]) end
   end
end
local OFF = { task_start_backpack = false }
local function step_of(s) return tonumber(s[2]:match('^%d+')) end
local ON_LINE = 'task_start_backpack: on (23 stock task starts and 2 drops inside a run put a carried item into the backpack; a full one: into storage first, or over its capacity by one)'
world()
expect(has('task_start_backpack: applied') and has('task_start_backpack: on (23 stock task starts'), 'A: on by default')
all_marked(expected(false), 'A: on by default')
world({ cfg = OFF })
expect(has('task_start_backpack: NOT applied (off (mods.stonehearth_expanded_bugfix.task_start_backpack = false; default true))'), 'A: switched off')
expect(W.DCN.start_thinking == W.DCN_think and W.DCN.args.stonehearth_expanded_stow == nil, 'A: off: DropCarryingNow as stock')
none_marked(expected(false), 'A: off')
world({ cfg = ON })
expect(has('task_start_backpack: applied'), 'A: switch on: applied')
local line = has('task_start_backpack: on (')
expect(line == ON_LINE, 'A: switch on: the on line (' .. tostring(line) .. ')')
all_marked(expected(false), 'A: switch on, stock game')
expect(bed_filter() == W.STOCK_BED_FILTER and not has('marked after ACE'), 'A: stock game: the unowned bed start loaded at the apply (stock\'s filter, nothing waits)')
for _, a in ipairs({ 'stonehearth_expanded_stow', 'stonehearth_expanded_stay' }) do
   expect(type(W.DCN.args[a]) == 'table' and W.DCN.args[a].type == 'boolean' and W.DCN.args[a].default == stonehearth.ai.NIL,
          'A: DropCarryingNow declares ' .. a .. ' (boolean, default NIL)')
end
expect(W.DCN.start_thinking ~= W.DCN_think and W.DCN.run ~= W.DCN_run and type(W.DCN.stop) == 'function', 'A: DropCarryingNow wrapped (think, run, stop)')
do   -- the step lists otherwise as the files have them
   local function keys(t) local r = {}; for key in pairs(t or {}) do r[#r + 1] = tostring(key) end table.sort(r) return table.concat(r, ',') end
   local bad = {}
   for _, s in ipairs(expected(false)) do
      local fresh = load_task(s[1])._activity_sequence
      local seq = W.task(s[1])._activity_sequence
      if names(fresh) ~= names(seq) then bad[#bad + 1] = s[1] end
      for i, a in ipairs(seq) do
         local other = s[1]:find('run_to_safety', 1, true) and i == 2      -- (safety_point_shared's ignore_leases on the search)
         if i ~= step_of(s) and not other and fresh[i] and keys(a.args) ~= keys(fresh[i].args) then bad[#bad + 1] = s[1] .. '#' .. i end
      end
   end
   expect(#bad == 0, 'A: the step lists are otherwise unchanged (' .. table.concat(bad, '; ') .. ')')
   expect(#W.task('stonehearth/ai/actions/get_food_container_from_storage.lua')._activity_sequence[5].args == 0
          and next(W.task('stonehearth/ai/actions/get_food_container_from_storage.lua')._activity_sequence[5].args) == nil,
          'A: the food container\'s second drop (putting it down to eat from) stays stock')
end
-- the drops inside a run: the run gets a proxy of the AI whose drop_carrying_now is marked stow + stay
local function run_inside(path)
   local cls = W.task(path)
   local calls = {}
   local ai = { execute = function(_, name, args)
                   calls[#calls + 1] = { name = name, args = args }
                   if name ~= 'stonehearth:drop_carrying_now' then error('stop here') end
                end,
                set_status_text_key = function() calls.status = true end }
   pcall(cls.run, setmetatable({}, cls), ai, citizen(P3(0, 0, 0), item()), { stage_name = 'x' })
   local first = calls[1]
   local r = first and first.name == 'stonehearth:drop_carrying_now' and type(first.args) == 'table'
             and ((first.args.stonehearth_expanded_stow and 'stow' or '') .. (first.args.stonehearth_expanded_stay and '+stay' or '')) or 'none'
   return r, #calls
end
expect(run_inside(SAFETY) == 'stow+stay', 'A: the safety-point wait\'s drop marked (' .. run_inside(SAFETY) .. ')')
local talk, n_calls = run_inside(TALK)
expect(talk == 'stow+stay' and n_calls >= 2, 'A: a conversation\'s drop marked, the rest of its run goes on through the AI (' .. talk .. ', ' .. n_calls .. ')')
world({ cfg = OFF })
expect(run_inside(SAFETY) == '' or run_inside(SAFETY) == 'none', 'A: off: the safety-point wait as stock')
world({ cfg = ON, edit = { [SAFETY] = function(s) return s:gsub('function WaitAtSafetyPoint:run%(ai, entity, args%)\n', '%0   local _ = nil\n', 1) end } })
line = has('task_start_backpack: on (')
expect(line and line:find('and 1 drops inside a run', 1, true) and line:find('stock drop kept for town_alert/wait_at_safety_point_action.lua: run is not', 1, true),
       'A: a changed safety-point wait keeps the stock drop (' .. tostring(line) .. ')')
expect(run_inside(SAFETY) == 'none', 'A: a changed safety-point wait: unmarked')
-- ACE game, both apply orders
-- (the bugfix's apply first: the unowned bed start waits for ACE's patching, whose shared_filters it reads when it loads;
-- found in game: stock's filter kept for good, shared_filters.lua:13 on ACE's pasture beds, runs 20261203_201129 on)
for _, case in ipairs({ { what = 'ACE game', opts = { ace = true, cfg = ON }, late = true },
                        { what = 'ACE game, ACE\'s apply first', opts = { ace = true, ace_first = true, cfg = ON } } }) do
   world(case.opts)
   line = has('task_start_backpack: on (')
   expect(line == 'task_start_backpack: on (15 stock task starts and 2 drops inside a run put a carried item into the backpack; a full one: into storage first, or over its capacity by one'
                  .. (case.late and '; 1 of them marked once ACE\'s monkey patching is done' or '') .. '; 8 are ACE\'s files (stonehearth_expanded_ace PATCH 112))',
          'A: ' .. case.what .. ': the bugfix\'s line (' .. tostring(line) .. ')')
   line = has('task_start_backpack: 1 of 1 task starts marked after')
   expect((line ~= nil) == (case.late == true), 'A: ' .. case.what .. ': the late marking line (' .. tostring(line) .. ')')
   expect(bed_filter() == W.ACE_BED_FILTER, 'A: ' .. case.what .. ': the unowned bed start took ACE\'s filter, not stock\'s ('
          .. (bed_filter() == W.STOCK_BED_FILTER and 'stock\'s' or tostring(bed_filter())) .. ')')
   expect(#TSB().late == 0, 'A: ' .. case.what .. ': nothing left waiting')
   line = has('task_start_backpack_ace: on (')
   expect(line == 'task_start_backpack_ace: on (14 ACE task starts put a carried item into the backpack; a full one: into storage first, or over its capacity by one)',
          'A: ' .. case.what .. ': PATCH 112\'s line (' .. tostring(line) .. ')')
   expect(has('task_start_backpack_ace: applied') and has('task_start_backpack: applied'), 'A: ' .. case.what .. ': both applied')
   all_marked(expected(true), 'A: ' .. case.what)
end
world({ ace = true, cfg = OFF })
expect(has('task_start_backpack_ace: NOT applied (off (it follows mods.stonehearth_expanded_bugfix.task_start_backpack, which is off))'), 'A: ACE game, switch off: PATCH 112 off too')
none_marked(expected(true), 'A: ACE game, switch off')
world({ ace = true, cfg = { task_start_backpack = true, stonehearth_expanded_task_start_backpack_ace = 0 } })
expect(has('task_start_backpack_ace: NOT applied (off (mods.stonehearth.stonehearth_expanded_task_start_backpack_ace = 0'), 'A: PATCH 112 off: not applied')
expect(has('task_start_backpack: on (15 stock task starts'), 'A: PATCH 112 off: the stock starts still marked')
none_marked(ACE, 'A: PATCH 112 off: ACE\'s starts')
do
   local stock_only = {}
   for _, s in ipairs(expected(true)) do if not s[1]:find('^stonehearth_ace/') and not OVERRIDES[s[1]] then stock_only[#stock_only + 1] = s end end
   expect(#stock_only == 15, 'A: 15 stock-only starts in an ACE game (' .. #stock_only .. ')')
   all_marked(stock_only, 'A: PATCH 112 off: the stock-only starts')
end
-- not applied
for _, case in ipairs({ { opts = { cfg = ON, other_mod = true }, line = 'task_start_backpack: NOT applied (another mod is installed)' },
                        { opts = { ace = true, cfg = ON, other_mod = true }, line = 'task_start_backpack_ace: NOT applied (another mod is installed)' },
                        { opts = { cfg = ON, changed_dcn_think = true }, line = 'task_start_backpack: NOT applied (DropCarryingNow:start_thinking is not the stock one' },
                        { opts = { cfg = ON, changed_dcn_run = true }, line = 'task_start_backpack: NOT applied (DropCarryingNow:run is neither the stock one' },
                        { opts = { ace = true, cfg = ON, changed_dcn_think = true }, line = 'task_start_backpack_ace: NOT applied (no ACE task start matched' } }) do
   world(case.opts)
   expect(has(case.line), 'A: ' .. case.line)
   if not case.opts.other_mod then none_marked(expected(case.opts.ace), 'A: ' .. case.line) end
   expect(W.DCN.start_thinking == W.DCN_think, 'A: ' .. case.line .. ': DropCarryingNow:start_thinking stock\'s')
end
-- a changed task start keeps the stock drop
local function except(list, path) local t = {}; for _, s in ipairs(list) do if s[1] ~= path then t[#t + 1] = s end end return t end
for _, case in ipairs({
      { what = 'a renamed step', path = FOOD, chunk = FOOD, why = 'get_food_on_ground_action.lua: its steps changed (step 3)',
        edit = function(s) return s:gsub("'stonehearth:pickup_item', {", "'stonehearth:pickup_item_with_uri', {", 1) end },
      { what = 'an extra step', path = FOOD, chunk = FOOD, why = 'get_food_on_ground_action.lua: its steps changed (4 instead of 3)',
        edit = function(s) return s:gsub("item = ai%.PREV%.item\n         }%)", "item = ai.PREV.item\n         })\n         :execute('stonehearth:wait', {})", 1) end },
      { what = 'a changed start_thinking', path = 'stonehearth/ai/actions/sleeping/sleep_in_own_bed_action.lua', chunk = 'stonehearth/ai/actions/sleeping/sleep_in_own_bed_action.lua',
        why = 'sleeping/sleep_in_own_bed_action.lua: start_thinking is not stonehearth/ai/actions/sleeping/sleep_in_own_bed_action.lua:13-23',
        edit = function(s) return s:gsub("function SleepInOwnBed:start_thinking%(ai, entity, args%)\n", "%0   local _ = nil\n", 1) end } }) do
   world({ cfg = ON, edit = { [case.chunk] = case.edit } })
   line = has('task_start_backpack: on (')
   expect(line and line:find('22 stock task starts', 1, true) and line:find('; stock drop kept for ' .. case.why, 1, true),
          'A: ' .. case.what .. ': that start keeps the stock drop (' .. tostring(line) .. ')')
   expect(marked(case.path) == '', 'A: ' .. case.what .. ': not marked (' .. marked(case.path) .. ')')
   all_marked(except(expected(false), case.path), 'A: ' .. case.what .. ': the others')
end
world({ ace = true, cfg = ON, edit = { ['stonehearth_ace/ai/actions/admire_fire_action.lua'] = function(s) return s:gsub("function AdmireFire:start_thinking%(ai, entity, args%)\n", "%0   local _ = nil\n", 1) end } })
line = has('task_start_backpack_ace: on (')
expect(line and line:find('13 ACE task starts', 1, true) and line:find('stock drop kept for admire_fire_action.lua: start_thinking is not stonehearth_ace/ai/actions/admire_fire_action.lua:9-39', 1, true),
       'A: ACE game, ACE\'s admire_fire changed: that start keeps the stock drop (' .. tostring(line) .. ')')
expect(marked('stonehearth/ai/actions/admire_fire_action.lua') == '', 'A: ACE game, ACE\'s admire_fire changed: not marked by either mod')
world({ cfg = ON, no_building = true })
expect(has('build_site_drops: NOT applied (no building service)') and has('task_start_backpack: on (23 stock task starts'), 'A: no building service: applied (stock DropCarryingNow:run)')

-- B ------------------------------------------------------------------------------------------------------------------
-- open ground: stock drops in front, (3,0,-1) for a citizen at (3,0,0) facing 0
world({ cfg = ON })
local it = item()
local c = citizen(P3(3, 0, 0), it)
local th = drop(c, it, mark_args())
local bp = c.comps['stonehearth:storage']
expect(th.carrying == nil and th.stored == 1 and th.outs == 1, 'B: thinking: out of the hands, into the think-time backpack, one output')
expect(c.carrying == nil and bp.items[1] == it and it.loc == nil, 'B: run: in the backpack, not on the ground (' .. tostring(it.loc) .. ')')
expect(bp.owners[1] == 'player_1', 'B: the item keeps its owner (' .. tostring(bp.owners[1]) .. ')')
expect(#W.executed == 0, 'B: no putdown effect (' .. names(W.executed) .. ')')
local ok, got = counts({ stowed = 1 }); expect(ok, 'B: counted (' .. got .. ')')
expect(has('task_start_backpack: a carried item put into the backpack at a task start: 1 (0 of them over its capacity by one); taken into storage first (backpack full): 0; forced on the ground: 0 (0 backpack already over its capacity or full with backpack_to_storage off, 0 not a backpack item); left to the stock drop: 0 without a backpack, 0 NPCs'),
       'B: the minute line')
for _, case in ipairs({ { what = 'a lent worker\'s item (the other town\'s)', player = 'player_2', owner = 'player_2' },
                        { what = 'an unowned item', player = '', owner = '(none)' },
                        { what = 'an owner without an inventory', player = 'npc_town', owner = '(none)' } }) do
   world({ cfg = ON })
   it = item({ player = case.player }); c = citizen(P3(3, 0, 0), it)
   drop(c, it, mark_args())
   expect(c.comps['stonehearth:storage'].owners[1] == case.owner, 'B: ' .. case.what .. ': owner ' .. tostring(c.comps['stonehearth:storage'].owners[1]))
end
-- an unmarked drop: stock
world({ cfg = ON })
it = item(); c = citizen(P3(3, 0, 0), it)
th = drop(c, it, {})
expect(th.carrying == nil and th.stored == 0 and th.outs == 1, 'B: unmarked: thinks as stock')
expect(it.loc == P3(3, 0, -1) and #c.comps['stonehearth:storage'].items == 0 and names(W.executed) == 'stonehearth:run_putdown_effect', 'B: unmarked: on the ground as stock (' .. tostring(it.loc) .. ')')
ok, got = counts({}); expect(ok, 'B: unmarked: not counted (' .. got .. ')')
-- a full backpack (no storage walk in this world: backpack_to_storage is not installed here): over its capacity by one,
-- the hands still emptied, the item keeps its owner
for _, case in ipairs({ { what = 'full while thinking', o = { full_at_think = true, full_at_run = true }, stored = 0 },
                        { what = 'full by the run', o = { full_by_run = true }, stored = 1 },
                        { what = 'full, a task start that cannot wait', o = { full_at_think = true, full_at_run = true }, stored = 0, stay = true } }) do
   world({ cfg = ON })
   it = item({ player = 'player_2' }); c = citizen(P3(3, 0, 0), it, case.o)
   th = drop(c, it, case.stay and mark_args('stonehearth/ai/actions/combat/combat_action.lua') or mark_args(), case.o)
   local top, owner, n = last(c)
   expect(th.carrying == nil and th.stored == case.stored and th.outs == 1, 'B: ' .. case.what .. ': thinks the hands empty (' .. th.stored .. ')')
   expect(c.carrying == nil and top == it and owner == 'player_2' and n == 5 and it.loc == nil and #W.executed == 0, 'B: ' .. case.what .. ': over its capacity by one, its owner kept (' .. tostring(it.loc) .. ')')
   ok, got = counts({ over = 1 }); expect(ok, 'B: ' .. case.what .. ': counted (' .. got .. ')')
   expect(#W.reconsidered == 1 and W.reconsidered[1] == it, 'B: ' .. case.what .. ': the forced add reconsidered as add_item does (' .. #W.reconsidered .. ')')
end
-- backpack_to_storage off or not applied: a full backpack keeps the stock drop (forced), as before option 4
for _, case in ipairs({ { what = 'backpack_to_storage off', w = { cfg = { task_start_backpack = true, backpack_to_storage = false } } },
                        { what = 'backpack_to_storage not applied', w = { cfg = ON, no_bts = true } } }) do
   world(case.w)
   it = item(); c = citizen(P3(3, 0, 0), it, { full_at_think = true, full_at_run = true })
   drop(c, it, mark_args(), { full_at_think = true, full_at_run = true })
   expect(c.carrying == nil and it.loc == P3(3, 0, -1) and #c.comps['stonehearth:storage'].items == 4, 'B: full, ' .. case.what .. ': the stock drop (' .. tostring(it.loc) .. ')')
   ok, got = counts({ forced = 1, forced_over = 1 }); expect(ok, 'B: full, ' .. case.what .. ': counted as forced (' .. got .. ')')
end
world({ cfg = ON })
it = item(); c = citizen(P3(3, 0, 0), it)
drop(c, it, mark_args())
expect(#W.reconsidered == 0, 'B: room: no extra reconsider (add_item does its own)')
-- already over its capacity: forced on the ground, counted
world({ cfg = ON })
it = item(); c = citizen(P3(3, 0, 0), it, { over = true })
drop(c, it, mark_args(), { full_at_think = true })
expect(c.carrying == nil and it.loc == P3(3, 0, -1) and #c.comps['stonehearth:storage'].items == 5, 'B: already over: on the ground where stock drops it (' .. tostring(it.loc) .. ')')
ok, got = counts({ forced = 1, forced_over = 1 }); expect(ok, 'B: already over: counted as forced (' .. got .. ')')
-- refused: stock (no backpack, an NPC) or forced (not a backpack item), counted by reason
for _, case in ipairs({
      { what = 'no backpack', o = { no_backpack = true }, want = { no_backpack = 1 } },
      { what = 'another storage type', o = { storage_type = 'crate' }, want = { no_backpack = 1 } },
      { what = 'not a catalog item', i = { uri = 'test:not_an_item' }, want = { forced = 1, forced_item = 1 } },
      { what = 'a creature', creature = true, want = { forced = 1, forced_item = 1 } },
      { what = 'a root form with an icon', forms = 'root', want = { forced = 1, forced_item = 1 } },
      { what = 'an icon whose root is in the world', forms = 'icon_root_out', want = { forced = 1, forced_item = 1 } },
      { what = 'an NPC', o = { npc = true }, want = { npc = 1 } } }) do
   world({ cfg = ON })
   it = item(case.i)
   if case.creature then it.comps['stonehearth:ai'] = {} end
   if case.forms then
      local root, icon = W.entity('root', nil), W.entity('icon', nil)
      local f = { root = root, iconic = icon, in_world = case.forms == 'icon_root_out' and root or nil }
      root.forms, icon.forms = f, f
      it = case.forms == 'root' and root or icon
   end
   c = citizen(P3(3, 0, 0), it, case.o)
   th = drop(c, it, mark_args(), case.o)
   expect(th.carrying == nil and th.stored == 0 and th.outs == 1, 'B: ' .. case.what .. ': thinks as stock')
   expect(c.carrying == nil and it.loc == P3(3, 0, -1) and names(W.executed) == 'stonehearth:run_putdown_effect', 'B: ' .. case.what .. ': on the ground as stock (' .. tostring(it.loc) .. ')')
   expect(not c.comps['stonehearth:storage'] or #c.comps['stonehearth:storage'].items == 0, 'B: ' .. case.what .. ': not in the backpack')
   ok, got = counts(case.want); expect(ok, 'B: ' .. case.what .. ': counted (' .. got .. ')')
end
do   -- an icon whose root is not in the world (the usual carried item) is taken
   world({ cfg = ON })
   local root, icon = W.entity('root', nil), W.entity('icon', nil)
   local f = { root = root, iconic = icon, in_world = icon }
   root.forms, icon.forms = f, f
   c = citizen(P3(3, 0, 0), icon)
   drop(c, icon, mark_args())
   expect(c.comps['stonehearth:storage'].items[1] == icon and icon.loc == nil, 'B: a carried icon (root not placed): into the backpack')
end
world({ cfg = ON })
it = item(); c = citizen(P3(3, 0, 0), it)
drop(c, it, mark_args(), { lose_carrying = true })
expect(#c.comps['stonehearth:storage'].items == 0 and it.loc == nil and #W.executed == 0, 'B: carrying gone by the run: nothing')
ok, got = counts({}); expect(ok, 'B: carrying gone by the run: not counted (' .. got .. ')')
-- add_item refusing: the item goes back into the hands (never lost), then the stock drop, counted as forced
world({ cfg = ON })
it = item(); c = citizen(P3(3, 0, 0), it, { refuse = true })
drop(c, it, mark_args())
expect(c.carrying == nil and it.loc == P3(3, 0, -1) and names(W.executed) == 'stonehearth:run_putdown_effect', 'B: add_item refusing: back in the hands, then on the ground where stock drops it (' .. tostring(it.loc) .. ')')
ok, got = counts({ forced = 1, forced_item = 1 }); expect(ok, 'B: add_item refusing: counted (' .. got .. ')')
-- a build site: already over -> build_site_drops places it outside; room -> the backpack
world({ cfg = ON })
W.box(0, 0, 2, 6, 4, 6); W.box(0, 0, 0, 6, 3, 1); W.building(2, cube(0, 0, 0, 7, 5, 7))
it = item(); c = citizen(P3(3, 4, 1), it, { over = true })
drop(c, it, mark_args(), { full_at_think = true })
expect(it.loc ~= nil and stonehearth_expanded_bugfix._site_drops.moved == 1, 'B: on a site, already over: placed outside by build_site_drops (' .. tostring(it.loc) .. ')')
world({ cfg = ON })
W.box(0, 0, 2, 6, 4, 6); W.box(0, 0, 0, 6, 3, 1); W.building(2, cube(0, 0, 0, 7, 5, 7))
it = item(); c = citizen(P3(3, 4, 1), it)
drop(c, it, mark_args())
expect(it.loc == nil and c.comps['stonehearth:storage'].items[1] == it, 'B: on a site, room in the backpack: into the backpack')
-- later drops of a put-away item (taken out of the backpack again, then put down by a plain drop)
for _, case in ipairs({ { what = 'far', at = P3(30, 0, 0), want = { stowed = 1, dumped = 1, dumped_far = 1 } },
                        { what = 'near', at = P3(5, 0, 0), want = { stowed = 1, dumped = 1 } } }) do
   world({ cfg = ON })
   it = item(); c = citizen(P3(3, 0, 0), it)
   drop(c, it, mark_args())
   c.comps['stonehearth:storage'].items = {}; c.carrying = it; c.loc = case.at
   drop(c, it, {})
   expect(it.loc == case.at + P3(0, 0, -1), 'B: put down later (' .. case.what .. ') where stock drops it (' .. tostring(it.loc) .. ')')
   ok, got = counts(case.want); expect(ok, 'B: put down later ' .. case.what .. ': counted (' .. got .. ')')
   expect(TSB().tracked == 0, 'B: put down later ' .. case.what .. ': no longer tracked')
end
-- ACE's own marked step
world({ ace = true, cfg = ON })
it = item(); c = citizen(P3(3, 0, 0), it)
drop(c, it, mark_args('stonehearth_ace/ai/actions/drinking/get_drink_from_container.lua', 1))
expect(c.comps['stonehearth:storage'].items[1] == it and it.loc == nil, 'B: ACE game, ACE\'s drink start: into the backpack')
-- the safety-point wait's drop (marked inside its run): into the backpack
world({ cfg = ON })
it = item(); c = citizen(P3(3, 0, 0), it)
do
   local cls = W.task(SAFETY)
   local ai = { execute = function(_, name, args)
                   if name ~= 'stonehearth:drop_carrying_now' then error('stop here') end
                   W.executed = {}
                   local tai = think_ai(c.carrying)
                   local d = setmetatable({}, W.DCN)
                   d:start_thinking(tai, c, args)
                   d:run(tai, c, args)
                end }
   pcall(cls.run, setmetatable({}, cls), ai, c, {})
end
expect(c.carrying == nil and c.comps['stonehearth:storage'].items[1] == it and it.loc == nil, 'B: the safety-point wait: into the backpack (' .. tostring(it.loc) .. ')')
-- switch off: stock, even with the argument
world({ cfg = OFF })
it = item(); c = citizen(P3(3, 0, 0), it)
drop(c, it, { stonehearth_expanded_stow = true })
expect(it.loc == P3(3, 0, -1) and #c.comps['stonehearth:storage'].items == 0, 'B: switch off: on the ground as stock (' .. tostring(it.loc) .. ')')

-- C ------------------------------------------------------------------------------------------------------------------
local function wrong_material(c, it, o)
   local ai = think_ai(it, o)
   local m = setmetatable({}, W.MDCN)
   m:start_thinking(ai, c, { material = 'wood' })
   m:run(ai, c, { material = 'wood' })
end
for _, case in ipairs({ { what = 'a lent builder\'s wrong material', player = 'player_2', owner = 'player_2' },
                        { what = 'a builder\'s own wrong material', owner = 'player_1' },
                        { what = 'an unowned wrong material', player = '', owner = '(none)' } }) do
   world()
   it = item({ material = 'stone', player = case.player }); c = citizen(P3(3, 0, 0), it)
   wrong_material(c, it)
   expect(c.comps['stonehearth:storage'].items[1] == it and c.comps['stonehearth:storage'].owners[1] == case.owner,
          'C: wrong_material_backpack, ' .. case.what .. ': in the backpack, owner ' .. tostring(c.comps['stonehearth:storage'].owners[1]))
end
world()
it = item({ material = 'stone' }); c = citizen(P3(3, 0, 0), it, { full_at_run = true })
wrong_material(c, it, { full_at_think = true })
expect(last(c) == it and #c.comps['stonehearth:storage'].items == 5 and it.loc == nil, 'C: wrong_material_backpack, full: over its capacity by one')
expect(stonehearth_expanded_bugfix._carried_drops.over == 1 and stonehearth_expanded_bugfix._carried_drops.to_backpack == 1, 'C: wrong_material_backpack, full: counted')
world({ cfg = { backpack_to_storage = false } })
it = item({ material = 'stone' }); c = citizen(P3(3, 0, 0), it, { full_at_run = true })
wrong_material(c, it, { full_at_think = true })
expect(it.loc == P3(3, 0, -1) and #c.comps['stonehearth:storage'].items == 4, 'C: wrong_material_backpack, full, backpack_to_storage off: the stock drop, as before (' .. tostring(it.loc) .. ')')
world()
it = item({ material = 'stone' }); c = citizen(P3(3, 0, 0), it, { over = true })
wrong_material(c, it, { full_at_think = true })
expect(it.loc == P3(3, 0, -1) and stonehearth_expanded_bugfix._carried_drops.forced == 1, 'C: wrong_material_backpack, already over: forced on the ground, counted (' .. tostring(it.loc) .. ')')

world()
it = item({ material = 'stone', uri = 'test:not_an_item' }); c = citizen(P3(3, 0, 0), it)
wrong_material(c, it)
expect(it.loc == P3(3, 0, -1) and #c.comps['stonehearth:storage'].items == 0 and stonehearth_expanded_bugfix._carried_drops.forced == 1,
       'C: wrong_material_backpack, not a backpack item: on the ground as stock, counted as forced (' .. tostring(it.loc) .. ')')

print(string.format('task_start_backpack_test: %s (%d failures)%s', failures == 0 and 'PASS' or 'FAIL', failures, MUTATION and (' [mutation ' .. MUTATION .. ']') or ''))

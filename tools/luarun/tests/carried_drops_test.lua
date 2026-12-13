-- Offline test for stonehearth_expanded_bugfix wrong_material_backpack + idle_drop_grace and stonehearth_expanded_ace
-- PATCH 110 idle_drop_grace_ace (1.1 item 19: hearthlings drop what they carry where a task ended). Runs the REAL stock
-- 1.1.0.949 and Workshop ACE texts: maybe_drop_carrying_now.lua, drop_carrying_when_idle_action.lua, ACE's
-- ace_drop_carrying_when_idle_action.lua (mixed in as radiant.mixin does), with the build_site_items_test world (so
-- build_site_drops' wrapper of the maybe-drop run is there too).
--  A. applied by default (stock game: both bugfix fixes; ACE game: wrong_material_backpack + PATCH 110, the bugfix's
--     idle fix sees ACE's run and stays off); each switch off, a changed stock function: not applied (the other mod installed: applied)
--  B. wrong_material_backpack: the wrong material with room in the backpack goes into it (thinking: CURRENT.carrying nil,
--     CURRENT.storage holds it; run: out of the hands into the backpack, no putdown effect, nothing on the ground,
--     counted); the think output otherwise as stock's; backpack full while thinking or by the run: into the backpack
--     over its capacity by one, counted (user 2026-12-03: nothing on the ground on the way to a task), the forced add
--     reconsidered; with backpack_to_storage off or not applied: the stock drop as before, counted as forced; backpack already
--     over its capacity, not a catalog item, add_item refusing (back into the hands first): on the ground as stock,
--     counted as forced; no backpack: as stock; carrying gone by the run: nothing; the right material / NO_MATERIAL /
--     nothing carried: as stock; on a build site with a backpack already over: placed outside (build_site_drops); switch
--     off: on the ground as stock
--  C. idle_drop_grace: stock game 2 breaths, then the drop; ACE game 2 breaths in all (ACE's own + 1), then the drop,
--     whatever the order (ACE's monkey patch before both applies, between them, ACE's apply first); bugfix switch off:
--     stock 0 / ACE 1 breath; PATCH 110 off: ACE 1 breath; counted
-- Usage: luarun.exe <lua dll> carried_drops_test.lua <stock stonehearth dir> <radiant dir> <ACE dir>
--          <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> [mutation]
--   mutations (each must FAIL): no_backpack_branch, no_full_check, no_catalog_check, no_over, no_over_limit,
--   refused_uncounted, forced_uncounted, no_recarry, over_without_bts, no_reconsider, no_grace,
--   ace_extra_wrong, no_stock_idle_check, ace_ignores_switch, think_keeps_carrying
local K, R, A, BF_PATH, EA_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. p); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BF_SRC, EA_SRC = read(BF_PATH), read(EA_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local MUT = {
   no_backpack_branch = { 'bf', "            storage:add_item(carrying)                          -- (as put_carrying_in_backpack_action.lua start_thinking)\n", "" },
   no_full_check = { 'bf', "      if storage and tsb.can_take(carrying) then\n         if not storage.full then\n", "      if storage and tsb.can_take(carrying) then\n         if true then\n" },
   no_catalog_check = { 'bf', "      if storage and tsb.can_take(carrying) then\n", "      if storage then\n" },
   no_over = { 'bf', "tsb.stow_now(entity, true)   -- keeps its owner", "tsb.stow_now(entity, false)   -- keeps its owner" },
   no_over_limit = { 'bf', "storage:get_num_items() >= storage:get_capacity() + TSB.OVER) then", "false) then" },
   refused_uncounted = { 'bf', "      elseif storage then\n         self._shexp_backpack = 'refused'", "      elseif false then\n         self._shexp_backpack = 'refused'" },
   forced_uncounted = { 'bf', "         DROPS.forced = DROPS.forced + 1\n", "" },
   no_recarry = { 'bf', "   if cb then cb:set_carrying(item) end", "   if false then cb:set_carrying(item) end" },
   over_without_bts = { 'bf', "   if over and (not allow_over or not TSB.over_ok() or storage", "   if over and (not allow_over or storage" },
   no_reconsider = { 'bf', "         pcall(stonehearth.ai.reconsider_entity, stonehearth.ai, item, 'added item to storage')\n", "" },
   no_grace = { 'bf', "local IDLE_GRACE_BREATHS = 2\n", "local IDLE_GRACE_BREATHS = 0\n" },
   ace_extra_wrong = { 'ea', "   local extra = math.max(0, grace.breaths - 1)", "   local extra = grace.breaths" },
   no_stock_idle_check = { 'bf', "   if not same_span(DCI.run, IDLE_DROP_FILE, 30, 32) then\n", "   if false then\n" },
   ace_ignores_switch = { 'ea', " or not grace.on() then\n", " then\n" },
   think_keeps_carrying = { 'bf', "(no backpack holds it: the stock drop, counted)\n      end\n      ai.CURRENT.carrying = nil\n", "(no backpack holds it: the stock drop, counted)\n         ai:set_think_output()\n         return\n      end\n      ai.CURRENT.carrying = nil\n" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   if m[1] == 'bf' then BF_SRC, n = BF_SRC:gsub(m[2]:gsub('%p', '%%%0'), (m[3]:gsub('%%', '%%%%')))
   else EA_SRC, n = EA_SRC:gsub(m[2]:gsub('%p', '%%%0'), (m[3]:gsub('%%', '%%%%'))) end
   assert(n == 1, 'mutation did not apply: ' .. MUTATION .. ' (' .. n .. ')')
end

local failures = 0
local function expect(c, what) if not c then failures = failures + 1; print('FAIL: ' .. what) end end

-- Point3 (radiant's: fields x y z, unit_z / unit_y, + - unary - and * number, to_closest_int, key_value)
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

-- a stock / ACE function at its own lines, from a file, in a chunk named after it (header: the line-1 local)
local function at_lines(path, chunkname, header, spans, extra_line)
   local lines = {}
   for l in (read(path) .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = l end
   local out = { header }
   local last = 0
   for _, s in ipairs(spans) do if s[2] > last then last = s[2] end end
   for i = 2, last do out[i] = '' end
   for _, s in ipairs(spans) do for i = s[1], s[2] do out[i] = lines[i] end end
   if extra_line then table.insert(out, extra_line, '   local _ = nil') end
   out[#out + 1] = 'return ' .. header:match('^local (%w+)')
   return assert(loadstring(table.concat(out, '\n'), '@' .. chunkname))()
end

local W
local function world(opts)
   opts = opts or {}
   W = { solid = {}, log = {}, cfg = opts.cfg or {}, buildings = {}, trace = {}, executed = {}, connected = true, next_id = 0,
         custom_added = {} }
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
   _G._physics = { is_standable = function(_, e, p) return W.standable(p) end, get_standable_point = function(_, e, p) return W.get_standable_point(p) end }
   _G.class = class
   _G._radiant = { csg = { Point3 = Point3 }, sim = { topology = { are_strictly_connected = function(a, b, g) W.topo_calls = (W.topo_calls or 0) + 1; return W.connected end } },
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
                    if ev == 'stonehearth_ace:server:required_loaded' then W.ea_required_loaded = function() (b or a)(a) end end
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
         get_player_id = function() return 'player_1' end,
         add_buff = function() end, has_buff = function() return false end,
      },
      terrain = { is_standable = function(e, p) if p == nil then p = e end return W.standable(p) end,
                  place_entity_at_exact_location = function(e, p) place(e, p) end,
                  find_placement_point = function(p) return P3(p.x + 1, p.y, p.z) end },
      gamestate = { set_timer = function() return { destroy = function() end } end, set_interval = function() return { destroy = function() end } end, now = function() return 0 end },
      set_realtime_timer = function() return { destroy = function() end } end,
      effects = { run_effect = function() return { set_finished_cb = function() end, stop = function() end } end },
      mods = { load_script = function(p) local v = W.scripts[p]; if v == nil then error('not stubbed ' .. p) end return v end,
               require = function(p) return W.modules[p] end },
   }
   local function map(list) return { each = function() local i = 0; return function() i = i + 1; local v = list[i]; if v then return v.id or i, v end end end } end
   _G.stonehearth = {
      constants = { building = { building_status = { NONE = 0, PLANNING = 1, BUILDING = 2, PAUSED = 3, FINISHED = 4 } },
                    sleep = { MIN_SLEEPINESS_TO_SLEEP_ON_GROUND = 30, MAX_SLEEPINESS = 100 },
                    construction = { NO_MATERIAL = 'none' }, effects = {}, effect_times = {} },
      building = (not opts.no_building) and { get_buildings = function() return map(W.buildings) end } or nil,
      ai = { create_activity = function(_, name, args) return { name = name, args = args or {} } end,
             reconsider_entity = function(_, e) W.reconsidered[#W.reconsidered + 1] = e end },
      town = { get_town = function() return { get_landing_location = function() return P3(0, 0, 0) end } end },
      calendar = { parse_duration = function() return 1000 end, get_elapsed_time = function() return 0 end, debug_game_seconds_to_realtime = function(_, s) return s end },
      combat = {},
      catalog = { is_item = function(_, uri) return uri ~= 'test:not_an_item' end },
   }
   -- the compound factory (stock) and the two exhausted-sleep compounds (stock, ACE)
   local Factory = assert(loadstring(read(K .. '/services/server/ai/compound_action_factory.lua'), '@stonehearth/services/server/ai/compound_action_factory.lua'))()
   stonehearth.ai.create_compound_action = function(_, cls) return Factory(cls) end
   local sleep_src = read(K .. '/ai/actions/sleeping/sleep_when_exhausted_action.lua')
   if opts.changed_sleep then sleep_src = sleep_src:gsub("posture = 'stonehearth:sleeping'", "posture = 'stonehearth:resting'") end
   W.sleep_factory = assert(loadstring(sleep_src, '@stonehearth/ai/actions/sleeping/sleep_when_exhausted_action.lua'))()
   W.pass_out_factory = assert(loadstring(read(A .. '/ai/actions/sleeping/pass_out_when_exhausted_action.lua'), '@stonehearth_ace/ai/actions/sleeping/pass_out_when_exhausted_action.lua'))()
   -- the drop actions (stock files as they are)
   local dcn_src = read(K .. '/ai/actions/drop_carrying_now_action.lua')
   if opts.changed_dcn then dcn_src = dcn_src:gsub('function DropCarryingNow:run%(ai, entity, args%)\n', 'function DropCarryingNow:run(ai, entity, args)\n   local _ = nil\n') end
   W.DCN = assert(loadstring(dcn_src, '@stonehearth/ai/actions/drop_carrying_now_action.lua'))()
   local mdcn_src = read(K .. '/ai/actions/maybe_drop_carrying_now.lua')
   W.MDCN_stock = assert(loadstring(mdcn_src, '@stonehearth/ai/actions/maybe_drop_carrying_now.lua'))()   -- untouched, to compare
   if opts.changed_mdcn then mdcn_src = mdcn_src:gsub('   self._should_drop = false\n', '   self._should_drop = false\n   local _ = nil\n', 1) end
   W.MDCN = assert(loadstring(mdcn_src, '@stonehearth/ai/actions/maybe_drop_carrying_now.lua'))()
   -- the idle drop (stock), and ACE's run of it (mixed in like radiant.mixin, when ACE's monkey patches run)
   local dci_src = read(K .. '/ai/actions/drop_carrying_when_idle_action.lua')
   if opts.changed_dci then dci_src = dci_src:gsub("function DropCarryingWhenIdle:run%(ai, entity, args%)\n", "function DropCarryingWhenIdle:run(ai, entity, args)\n   local _ = nil\n") end
   W.DCI = assert(loadstring(dci_src, '@stonehearth/ai/actions/drop_carrying_when_idle_action.lua'))()
   W.AceIdle = assert(loadstring(read(A .. '/monkey_patches/ace_drop_carrying_when_idle_action.lua'), '@stonehearth_ace/monkey_patches/ace_drop_carrying_when_idle_action.lua'))()
   -- incapacitation (stock 159-189, 209-228) and ACE's _drop_equipment (16-38)
   W.IC = at_lines(K .. '/components/incapacitation/incapacitation_component.lua', 'stonehearth/components/incapacitation/incapacitation_component.lua',
                   'local IncapacitationComponent = {}', { { 159, 189 }, { 209, 228 } })
   W.stock_drop_equipment = W.IC._drop_equipment
   if opts.ace_incap then
      local Ace = at_lines(A .. '/monkey_patches/ace_incapacitation_component.lua', 'stonehearth_ace/monkey_patches/ace_incapacitation_component.lua',
                           'local AceIncapacitationComponent = {}', { { 16, 38 } })
      W.IC._drop_equipment = Ace._drop_equipment                       -- ACE's monkey patch (radiant.mixin)
      W.ace_drop_equipment = Ace._drop_equipment
   end
   -- ai_component add_action (244-253)
   W.AIC = at_lines(K .. '/components/ai/ai_component.lua', 'stonehearth/components/ai/ai_component.lua', 'local AIComponent = {}', { { 244, 253 } })
   W.AIC.__index = W.AIC
   function W.AIC:_add_action_internal(uri) self.actions[#self.actions + 1] = uri end
   function W.AIC:add_custom_action(ctor) self.custom[#self.custom + 1] = ctor end
   -- radiant entities.drop_carrying_nearby (1007-1021)
   local ents = at_lines(R .. '/modules/entities.lua', 'radiant/modules/entities.lua', 'local entities = radiant.entities', { { 1007, 1021 } })
   W.stock_nearby = ents.drop_carrying_nearby
   W.scripts = { ['stonehearth/ai/actions/drop_carrying_now_action.lua'] = W.DCN, ['stonehearth/ai/actions/maybe_drop_carrying_now.lua'] = W.MDCN,
                 ['stonehearth/ai/actions/sleeping/sleep_when_exhausted_action.lua'] = W.sleep_factory,
                 ['stonehearth:actions:sleep_when_exhausted'] = W.sleep_factory,
                 ['stonehearth_ace/ai/actions/sleeping/pass_out_when_exhausted_action.lua'] = W.pass_out_factory,
                 ['stonehearth_ace:actions:pass_out_when_exhausted'] = W.pass_out_factory }
   W.modules = { ['stonehearth.components.incapacitation.incapacitation_component'] = W.IC, ['stonehearth.components.ai.ai_component'] = W.AIC,
                 ['stonehearth.ai.actions.drop_carrying_when_idle_action'] = W.DCI,
                 ['stonehearth.lib.entity_forms.entity_forms_lib'] = { get_forms = function() return nil end, get_in_world_form = function() return nil end } }
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil
   assert(loadstring(BF_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   if opts.ace then
      assert(loadstring(EA_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   end
   -- ACE's monkey patches run before ACE's required_loaded; the bugfix's apply may come before or after them
   local function monkey() if opts.ace then for k, v in pairs(W.AceIdle) do if type(v) == 'function' then W.DCI[k] = v end end end end
   if opts.ace_first then monkey(); W.ea_required_loaded(); W.bf_required_loaded()
   elseif opts.monkey_between then W.bf_required_loaded(); monkey(); W.ea_required_loaded()
   else monkey(); W.bf_required_loaded(); if opts.ace then W.ea_required_loaded() end end
   -- backpack_to_storage as the game has it (its drop action is not in this world: marked installed; no_bts: not applied)
   local bts = rawget(stonehearth_expanded_bugfix, '_backpack_to_storage')
   if bts and not bts.installed and not opts.no_bts then bts.installed = { offline = true } end
   W.reconsidered = {}
   _G.aoc = nil
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function seq_names(f) local t = {}; for _, a in ipairs(f._activity_sequence) do t[#t + 1] = a.name end return table.concat(t, ' > ') end
local function citizen(loc, carrying)
   local c = W.entity('citizen', loc)
   c.comps['stonehearth:ai'] = {}
   c.carrying = carrying
   return c
end
local function item(material) local i = W.entity('item', nil); i.material = material; return i end
local AI = { execute = function(_, name, args) W.executed[#W.executed + 1] = { name = name, args = args } end, set_think_output = function() W.think = (W.think or 0) + 1 end }
local function run_dcn(c) local a = setmetatable({}, W.DCN); return a:run(AI, c, {}) end

local function names(list) local t = {}; for _, x in ipairs(list) do t[#t + 1] = x.name end return table.concat(t, ' > ') end
-- a citizen with a backpack (the real one: storage component, CAP places, full_at_run: CAP fillers, over_at_run: CAP + 1;
-- refuse: add_item takes nothing; CURRENT.storage: the AI's think-time copy) and a carry block
local CAP = 2
local function builder(loc, carrying, opts)
   opts = opts or {}
   local c = citizen(loc, carrying)
   c.comps['stonehearth:carry_block'] = { set_carrying = function(_, i) c.carrying = i end }
   if not opts.no_backpack then
      local st = { items = {}, capacity = CAP, refuse = opts.refuse,
                   get_type = function() return 'backpack' end, get_capacity = function(s) return s.capacity end,
                   get_num_items = function(s) return #s.items end,
                   is_full = function(s) return #s.items >= s.capacity end, is_empty = function(s) return #s.items == 0 end,
                   add_item = function(s, i, force)
                      if s.refuse or (#s.items >= s.capacity and not force) then return false end
                      s.items[#s.items + 1] = i
                      return true
                   end }
      local fill = (opts.over_at_run and CAP + 1) or ((opts.full_at_run or opts.full_at_think) and CAP) or 0
      for n = 1, fill do st.items[n] = W.entity('filler', nil) end
      c.comps['stonehearth:storage'] = st
   end
   return c
end
local function in_bp(c, it) local st = c.comps['stonehearth:storage']; return st and st.items[#st.items] == it end
local function think_ai(carrying, opts)
   opts = opts or {}
   local st = nil
   if not opts.no_backpack then st = { full = opts.full_at_think or false, items = {}, add_item = function(s, i) s.items[#s.items + 1] = i end } end
   W.think = 0
   return setmetatable({ CURRENT = { carrying = carrying, storage = st } }, { __index = AI })
end
-- one maybe_drop_carrying_now (start_thinking, then run) with the patched class, and the same thinking with stock's
local function maybe_drop(c, it, material, opts)
   opts = opts or {}
   W.executed = {}
   local ai = think_ai(it, opts)
   local m = setmetatable({}, W.MDCN)
   m:start_thinking(ai, c, { material = material })
   local th = { carrying = ai.CURRENT.carrying, stored = ai.CURRENT.storage and #ai.CURRENT.storage.items or 0, outs = W.think, drop = m._should_drop }
   local ai_s = think_ai(it, opts)
   local s = setmetatable({}, W.MDCN_stock)
   s:start_thinking(ai_s, c, { material = material })
   th.stock = { carrying = ai_s.CURRENT.carrying, outs = W.think, drop = s._should_drop }
   if opts.lose_carrying then c.carrying = nil end
   m:run(ai, c, { material = material })
   return th
end
local DROPS = function() return stonehearth_expanded_bugfix._carried_drops end
local function idle_run(c) W.executed = {}; local d = setmetatable({}, W.DCI); d:run(AI, c, {}); return names(W.executed) end
local B2 = 'stonehearth:idle:breathe > stonehearth:idle:breathe > stonehearth:drop_backpack_contents_on_ground'
local B1 = 'stonehearth:idle:breathe > stonehearth:drop_backpack_contents_on_ground'
local B0 = 'stonehearth:drop_backpack_contents_on_ground'

-- A ------------------------------------------------------------------------------------------------------------------
world()
expect(has('wrong_material_backpack: applied') and has('idle_drop_grace: applied'), 'A: stock game: both applied')
expect(has('wrong_material_backpack: on') and has('idle_drop_grace: on (an idle citizen breathes 2 times'), 'A: stock game: the on lines')
world({ ace = true })
expect(has('wrong_material_backpack: applied'), 'A: ACE game: wrong_material_backpack applied (ACE uses the stock file)')
expect(has('idle_drop_grace: NOT applied (DropCarryingWhenIdle:run is not the stock one'), 'A: ACE game: the bugfix\'s idle fix sees ACE\'s run')
expect(has('idle_drop_grace_ace: applied') and has('idle_drop_grace_ace: on (an idle citizen breathes 2 times in all'), 'A: ACE game: PATCH 110 applied')
for _, case in ipairs({ { opts = { cfg = { wrong_material_backpack = false } }, line = 'wrong_material_backpack: NOT applied (off' },
                        { opts = { cfg = { idle_drop_grace = false } }, line = 'idle_drop_grace: NOT applied (off' },
                        { opts = { changed_mdcn = true }, line = 'wrong_material_backpack: NOT applied (MaybeDropCarryingNow:start_thinking is not the stock one' },
                        { opts = { changed_dci = true }, line = 'idle_drop_grace: NOT applied (DropCarryingWhenIdle:run is not the stock one' },
                        { opts = { ace = true, cfg = { stonehearth_expanded_idle_drop_grace_ace = 0 } }, line = 'idle_drop_grace_ace: NOT applied (off' },
                        { opts = { ace = true, cfg = { idle_drop_grace = false } }, line = 'idle_drop_grace_ace: NOT applied (stonehearth_expanded_bugfix idle_drop_grace is off' } }) do
   world(case.opts)
   expect(has(case.line), 'A: ' .. case.line)
end
world({ other_mod = true })
expect(has('wrong_material_backpack: applied') and has('idle_drop_grace: applied'), 'A: the other mod installed: both applied (the other mod has no fix of these bugs)')
world({ ace = true, other_mod = true })
expect(has('idle_drop_grace_ace: applied'), 'A: ACE + the other mod: PATCH 110 applied (the other mod has no fix of this bug)')

-- B ------------------------------------------------------------------------------------------------------------------
-- open ground (no building): stock drops in front, (3,0,-1) for a citizen at (3,0,0) facing 0
local function counted(to_backpack, over, forced) return DROPS().to_backpack == to_backpack and DROPS().over == over and DROPS().forced == forced end
local function counts() return DROPS().to_backpack .. '/' .. DROPS().over .. '/' .. DROPS().forced end
world()
local it = item('stone')
local c = builder(P3(3, 0, 0), it)
local th = maybe_drop(c, it, 'wood')
expect(th.carrying == nil and th.stored == 1 and th.drop == true and th.outs == 1, 'B: thinking: out of the hands, into the think-time backpack, one output')
expect(th.stock.carrying == nil and th.stock.drop == true and th.stock.outs == 1, 'B: (stock thinks the same, without the backpack)')
expect(c.carrying == nil and in_bp(c, it) and #c.comps['stonehearth:storage'].items == 1 and it.loc == nil, 'B: run: the wrong material is in the backpack, not on the ground (' .. tostring(it.loc) .. ')')
expect(#W.executed == 0, 'B: no putdown effect (' .. names(W.executed) .. ')')
expect(counted(1, 0, 0), 'B: counted ' .. counts())
expect(has('wrong_material_backpack: a builder\'s wrong material put into its backpack instead of on the ground: 1 (0 of them over its capacity by one); forced on the ground: 0'), 'B: the minute line')
-- a full backpack: over its capacity by one (full while thinking: the think-time backpack stays as it was)
for _, case in ipairs({ { what = 'backpack full while thinking', opts = { full_at_think = true }, stored = 0 },
                        { what = 'backpack full by the run', opts = { full_at_run = true }, stored = 1 } }) do
   world()
   it = item('stone'); c = builder(P3(3, 0, 0), it, case.opts)
   th = maybe_drop(c, it, 'wood', case.opts)
   expect(th.carrying == nil and th.stored == case.stored and th.drop == true and th.outs == 1, 'B: ' .. case.what .. ': thinking (stored ' .. th.stored .. ')')
   expect(c.carrying == nil and in_bp(c, it) and #c.comps['stonehearth:storage'].items == CAP + 1 and it.loc == nil and #W.executed == 0,
          'B: ' .. case.what .. ': into the backpack over its capacity by one, nothing on the ground (' .. tostring(it.loc) .. ')')
   expect(counted(1, 1, 0), 'B: ' .. case.what .. ': counted as over ' .. counts())
   expect(#W.reconsidered == 1 and W.reconsidered[1] == it, 'B: ' .. case.what .. ': the forced add reconsidered as add_item does')
end
-- backpack_to_storage off or not applied (nothing unloads the extra item): a full backpack keeps the stock drop, as
-- before option 4; counted as forced
for _, case in ipairs({ { what = 'backpack_to_storage off', w = { cfg = { backpack_to_storage = false } } },
                        { what = 'backpack_to_storage not applied', w = { no_bts = true } } }) do
   world(case.w)
   it = item('stone'); c = builder(P3(3, 0, 0), it, { full_at_run = true })
   th = maybe_drop(c, it, 'wood', { full_at_run = true })
   expect(c.carrying == nil and it.loc == P3(3, 0, -1) and #c.comps['stonehearth:storage'].items == CAP
          and names(W.executed) == 'stonehearth:run_putdown_effect', 'B: full, ' .. case.what .. ': the stock drop (' .. tostring(it.loc) .. ')')
   expect(counted(0, 0, 1), 'B: full, ' .. case.what .. ': counted as forced ' .. counts())
end
-- forced: on the ground as stock (the stock drop and its putdown effect), counted
for _, case in ipairs({ { what = 'backpack already over its capacity', opts = { over_at_run = true }, stored = 1, n = CAP + 1 },
                        { what = 'not a catalog item', uri = 'test:not_an_item', stored = 0, n = 0 },
                        { what = 'the backpack refuses it', opts = { refuse = true }, stored = 1, n = 0 } }) do
   world()
   it = item('stone'); it.uri = case.uri
   c = builder(P3(3, 0, 0), it, case.opts)
   th = maybe_drop(c, it, 'wood', case.opts)
   expect(th.carrying == nil and th.stored == case.stored and th.drop == true and th.outs == 1, 'B: ' .. case.what .. ': thinking (stored ' .. th.stored .. ')')
   expect(c.carrying == nil and it.loc == P3(3, 0, -1) and #c.comps['stonehearth:storage'].items == case.n, 'B: ' .. case.what .. ': on the ground where stock drops it (' .. tostring(it.loc) .. ')')
   expect(names(W.executed) == 'stonehearth:run_putdown_effect', 'B: ' .. case.what .. ': the putdown effect as stock')
   expect(counted(0, 0, 1), 'B: ' .. case.what .. ': counted as forced ' .. counts())
end
world()
it = item('stone'); c = builder(P3(3, 0, 0), it, { no_backpack = true })
th = maybe_drop(c, it, 'wood', { no_backpack = true })
expect(th.carrying == nil and th.stored == 0 and th.drop == true and th.outs == 1 and c.carrying == nil and it.loc == P3(3, 0, -1)
       and names(W.executed) == 'stonehearth:run_putdown_effect', 'B: no backpack: as stock (' .. tostring(it.loc) .. ')')
expect(counted(0, 0, 0), 'B: no backpack: not counted ' .. counts())
world()
it = item('stone'); c = builder(P3(3, 0, 0), it)
th = maybe_drop(c, it, 'wood', { lose_carrying = true })
expect(#c.comps['stonehearth:storage'].items == 0 and it.loc == nil and #W.executed == 0, 'B: carrying gone by the run: nothing')
expect(counted(0, 0, 0), 'B: carrying gone by the run: not counted ' .. counts())
for _, case in ipairs({ { what = 'the right material', mat = 'wood', carried = 'wood' }, { what = 'NO_MATERIAL', mat = 'none', carried = 'stone' },
                        { what = 'nothing carried', mat = 'wood' } }) do
   world()
   it = case.carried and item(case.carried) or nil
   c = builder(P3(3, 0, 0), it)
   th = maybe_drop(c, it, case.mat)
   expect(th.carrying == it and th.stored == 0 and th.drop == false and th.outs == 1 and th.stock.carrying == it and th.stock.drop == false,
          'B: ' .. case.what .. ': thinks as stock')
   expect(c.carrying == it and #c.comps['stonehearth:storage'].items == 0 and #W.executed == 0, 'B: ' .. case.what .. ': nothing happens')
end
-- a build site with a backpack already over its capacity: build_site_drops places it outside (its wrapper is the run this
-- fix calls); with room, or full: into the backpack
world()
W.box(0, 0, 2, 6, 4, 6); W.box(0, 0, 0, 6, 3, 1); W.building(2, cube(0, 0, 0, 7, 5, 7))
it = item('stone'); c = builder(P3(3, 4, 1), it, { over_at_run = true })
maybe_drop(c, it, 'wood', { over_at_run = true })
expect(it.loc == P3(3, 0, -3) and DROPS().forced == 1, 'B: on a site, backpack already over: placed outside by build_site_drops (' .. tostring(it.loc) .. ')')
for _, opts in ipairs({ {}, { full_at_run = true } }) do
   world()
   W.box(0, 0, 2, 6, 4, 6); W.box(0, 0, 0, 6, 3, 1); W.building(2, cube(0, 0, 0, 7, 5, 7))
   it = item('stone'); c = builder(P3(3, 4, 1), it, opts)
   maybe_drop(c, it, 'wood', opts)
   expect(it.loc == nil and in_bp(c, it), 'B: on a site, ' .. (opts.full_at_run and 'backpack full' or 'room in the backpack') .. ': into the backpack')
end
world({ cfg = { wrong_material_backpack = false } })
it = item('stone'); c = builder(P3(3, 0, 0), it, { full_at_run = true })
th = maybe_drop(c, it, 'wood', { full_at_run = true })
expect(th.stored == 0 and it.loc == P3(3, 0, -1) and #c.comps['stonehearth:storage'].items == CAP, 'B: switch off: on the ground as stock')

-- C ------------------------------------------------------------------------------------------------------------------
for _, case in ipairs({ { what = 'stock game', opts = {}, want = B2, runs = 1 },
                        { what = 'ACE game (ACE patched before both applies)', opts = { ace = true }, want = B2, runs = 1 },
                        { what = 'ACE game (bugfix applied before ACE patched)', opts = { ace = true, monkey_between = true }, want = B2, runs = 1 },
                        { what = 'ACE game (ACE\'s apply first)', opts = { ace = true, ace_first = true }, want = B2, runs = 1 },
                        { what = 'stock game, switch off', opts = { cfg = { idle_drop_grace = false } }, want = B0, runs = 0 },
                        { what = 'ACE game, bugfix switch off', opts = { ace = true, cfg = { idle_drop_grace = false } }, want = B1, runs = 0 },
                        { what = 'ACE game, bugfix switch off, bugfix applied first', opts = { ace = true, monkey_between = true, cfg = { idle_drop_grace = false } }, want = B1, runs = 0 },
                        { what = 'ACE game, PATCH 110 off', opts = { ace = true, cfg = { stonehearth_expanded_idle_drop_grace_ace = 0 } }, want = B1, runs = 0 },
                        { what = 'the other mod (no other mod fix of this bug: ours as in the stock game)', opts = { other_mod = true }, want = B2, runs = 1 } }) do
   world(case.opts)
   it = item('stone')
   c = builder(P3(3, 0, 0), it)
   local got = idle_run(c)
   expect(got == case.want, 'C: ' .. case.what .. ': ' .. got)
   expect(DROPS().idle_grace_runs == case.runs, 'C: ' .. case.what .. ': counted ' .. DROPS().idle_grace_runs)
end

print(string.format('carried_drops_test: %s (%d failures)%s', failures == 0 and 'PASS' or 'FAIL', failures, MUTATION and (' [mutation ' .. MUTATION .. ']') or ''))

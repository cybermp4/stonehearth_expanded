-- Offline test for stonehearth_expanded_ace PATCH 150-161 (the ACE side of the other mod (0.99.1) comparison, (2d): behaviour
-- fixes, each its own switch; 150-160 on by default, 161 off), on the real Workshop ACE files (0.9.6.22c; the pinned
-- functions are the same in 0.9.6.21b-0.9.6.22b where the block says so) and the stock files they patch, loaded under
-- their real names so the span checks see the real code. Each case runs ACE's code (switch 0) and the patched code
-- (default) on the same mocks; a changed ACE file (every line one lower) must stand the fix down with its reason:
--  150 building_demolish_exact_stacks  demolish with 48 thatch / 130 wood banked: ACE 120 / 180 stacks, fixed 48 / 130
--  151 healer_clear_no_patient   the combat patient healed up (nil target): ACE keeps the task and the friendly primary
--                                target; fixed: both end; a non-combat patient while healing a combat one: as ACE
--  153 maintain_auto_order_items an automatic Maintain order for 4 items of a recipe making 2: ACE at_least 2, fixed 4;
--                                a Make order as ACE
--  154 auto_queue_off_counts     coins with min_stacks, "auto-queue recipe dependencies" off: ACE stores 2500, fixed 50;
--                                with it on: 50 both (ACE's own reset); a saved order with 2500: ACE keeps it, fixed 50
--                                at load (restore, before activate); with the other mod: applies, the twin finds 50 at activate
--  155 pasture_type_old_animals  sheep pasture changed to chickens: ACE moves the sheep into itself (then untracked);
--                                fixed: into the other sheep pasture, or freed; the destroy path as ACE
--  (152, 156, 157, 158: removed in 1.1, ACE 0.9.6.23 fixes those bugs itself)
--  159 combat_rest_until_start   a soldier at 87 %: ACE stops resting, fixed rests on until 90 %; a worker as ACE
--  160 unequip_to_storage        a cloak out of season: ACE never checks at start, its timer drops the cloak on the ground
--                                and destroys the job outfit; fixed: checked at the first think (once per 2 game h),
--                                the cloak's packed form into the backpack, the outfit stays on; no BTS / full backpack /
--                                NPC: nothing comes off; "Equipping Gear" on ConsiderUnequipping and UpgradeEquipmentPiece
--                                (the mod's locale file has it)
--  161 builder_material_rerate   (on by default since 2026-12-05; 0 = off) a ready hauler's material: ACE keeps the first utility; on: re-rated
-- Also: the mod file compiles (Lua 5.1 allows 200 locals in its main chunk), and the 8 fixes are in APPLY and ORDER once
-- the batch is registered (skipped with a note while none is).
-- Usage: luarun.exe <lua dll> ace_other0991_behaviour_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = demolishfull | take1348 | healnil | take1487 | take1284 | maintainnum | autoreset | loadreset | pasturenew
--              | reststop | restinner | nofirst | fullok | dropkeep | rerate | cemwrap | earlyimpl | earlystart
--              (each removes one essential part of one fix): must FAIL
local K, A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local MOD_DIR = MOD_PATH:gsub('[^/\\]+$', '')
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   demolishfull = { '                     stacks_comp:set_stacks(num)                    -- the rest, exactly (ACE: a full item)\n', '' },
   take1348 = { "   local took_v1348 = twin_holds(ace_fn, 'v1348_trade.lua')\n", "   local took_v1348 = false\n" },
   take1284 = { "   local took_v1284 = twin_holds(ace_req, 'v1284_merch.lua')\n", "   local took_v1284 = false\n" },
   take1487 = { "   local took_v1487 = twin_holds(ace_heal, 'v1487_heal_release.lua')\n", "   local took_v1487 = false\n" },
   healnil = { 'elseif target and current_target_in_combat and not target_in_combat then   -- [stonehearth_expanded] `target and`',
               'elseif current_target_in_combat and not target_in_combat then   -- [stonehearth_expanded] `target and`' },
   maintainnum = { 'condition.at_least = amount                               -- [stonehearth_expanded]', 'condition.at_least = num                               -- [stonehearth_expanded]' },
   autoreset = { '               ingredient.count = ingredient.original_count       -- as ACE\'s line 268', '               local _ = ingredient.original_count       -- as ACE\'s line 268' },
   loadreset = { '      local changed = put_back(type(sv) == \'table\' and sv.recipe or nil)\n', '      local changed = 0\n' },
   pasturenew = { '         animal_type = from.type\n', '         animal_type = self:get_pasture_type()\n' },
   reststop = { '                     and percentage < start then\n', '                     and percentage < 0 then\n' },
   restinner = { '                  self:_create_status_unchanged_timer()           -- the body\'s "not yet" branch (ACE 32): rests on\n                  return\n', '' },
   nofirst = { '      if not self._ready and first_check_due(entity) then\n', '      if false and first_check_due(entity) then\n' },
   fullok = { '      return storage:get_capacity() - storage:get_num_items() - 1\n', '      return storage:get_capacity() - storage:get_num_items()\n' },
   dropkeep = { '      if not ep_comp:get_should_drop() then\n         return false                                              -- ACE destroys these: they stay on\n',
                '      if false then\n         return false                                              -- ACE destroys these: they stay on\n' },
   rerate = { '            if u ~= utility then\n               ran()', '            if false then\n               ran()' },
   cemwrap = { '         if from_file(CU.run, CEM_FILE) then\n', '         if false then\n' },
   earlyimpl = { '      early.impl = impl                                            -- the thin methods from file load now call ours\n',
                 '      early.impl = nil\n' },
   earlystart = { '   local ace_start_thinking = via_early and early.ace.start_thinking or CU.start_thinking\n',
                  '   local ace_start_thinking = CU.start_thinking\n' },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
-- the fixes of this batch, also before the coordinator puts them into APPLY / ORDER (test-only line; the file is not changed)
do
   local hook = 'stonehearth_expanded_ace._fixes = APPLY   -- (offline tests)\n'
   local s, e = MOD_SRC:find(hook, 1, true)
   assert(s, 'the _fixes line of the mod file was not found')
   MOD_SRC = MOD_SRC:sub(1, e) .. 'stonehearth_expanded_ace._late_test = LATE_FIXES\n' .. MOD_SRC:sub(e + 1)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m)
   if c then passes = passes + 1; print('PASS: ' .. (m:match('^[^\n]*'))) else fails = fails + 1; print('FAIL: ' .. m) end
end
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
local function noop() end
local SV = { mark_changed = noop }

local P3 = {}
P3.__index = P3
local function Point3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end
P3.__sub = function(a, b) return Point3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3.__add = function(a, b) return Point3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__tostring = function(a) return string.format('(%d,%d,%d)', a.x, a.y, a.z) end
P3.zero = Point3(0, 0, 0)

local CONSTANTS = { exp = {}, item_quality = { NORMAL = 1, FINE = 2, EXCELLENT = 3, MASTERWORK = 4 },
                    crafting = { DEFAULT_MAX_CRAFT_ORDERS = 30 },
                    attribute_effects = { MUSCLE_MELEE_MULTIPLIER = 0, MUSCLE_MELEE_MULTIPLIER_BASE = 0 },
                    combat = { NOT_WITHIN_LEASH_PENALTY_MULTIPLIER = 1 },
                    resources = { thatch = { default_resource = 'test:thatch_bundle' }, wood = { default_resource = 'test:log' },
                                  stone = { default_resource = 'test:stone' } },
                    health = { STOP_RESTING_PERCENTAGE = 0.85, COMBAT_REST_WHEN_INJURED_PERCENTAGE = 0.9, REST_WHEN_INJURED_PERCENTAGE = 0.5,
                               STOP_RESTING_STATUS_UNCHANGED_DURATION = '4h' },
                    mercantile = { MAX_STALL_TIER = 3 } }
local W
local function stub() return setmetatable({}, { __index = function() return function(self) return self end end }) end
local function ent(name, extra)
   local e = extra or {}
   e._name = name
   W.n = W.n + 1
   e._id = e._id or (1000 + W.n)
   if e._valid == nil then e._valid = true end
   e._comps = e._comps or {}
   function e:get_id() return self._id end
   function e:is_valid() return self._valid end
   if not e.get_component then function e:get_component(n) return self._comps[n] end end
   if not e.add_component then function e:add_component(n) local c = self._comps[n]; if c == nil then c = stub(); self._comps[n] = c end; return c end end
   function e:remove_component(n) self._comps[n] = nil end
   function e:get_uri() return self._uri or ('test:' .. self._name) end
   function e:get_player_id() return self._player or 'A' end
   return e
end
-- entity_forms_lib (stock lib/entity_forms/entity_forms_lib.lua 23-47): a root knows its iconic (_iconic), an iconic its root (_root)
local FORMS = {
   get_forms = function(e) if e._iconic then return e, e._iconic end if e._root then return e._root, e end return nil end,
   get_root_entity = function(e) if e._iconic then return e end if e._root then return e._root end return nil end,
   get_in_world_form = function(e) return e end,
}
local function world(config)
   W = { log = {}, modules = {}, config = config or {}, n = 0, seq = {}, listeners = {}, json = {}, now = 1000 }
   _G.stonehearth_expanded_ace, _G.aoc, _G.stonehearth_expanded_bugfix = nil, nil, nil
   _G.class = class
   local rng = { get_int = function(_, a) local v = table.remove(W.seq, 1); if v == nil then return a end return v end,
                 get_real = function(_, a) return a end }
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = Point3, Region3 = function() return {} end, Cube3 = function(a, b) return { min = a, max = b } end },
                   math = { get_default_rng = function() return rng end }, sim = { alloc_string_map = function() return {} end } }
   local REQ = { ['stonehearth.constants'] = CONSTANTS, ['stonehearth.lib.entity_forms.entity_forms_lib'] = FORMS }
   local function host_require(name)
      local m = REQ[name]
      if m == nil then m = W.modules[name] end
      return m
   end
   local function listen(obj, ev, a, b)
      local l = { obj = obj, ev = ev, alive = true }
      if b then l.fn = function(...) return b(a, ...) end else l.fn = a end
      W.listeners[#W.listeners + 1] = l
      return { destroy = function() l.alive = false end }
   end
   _G.radiant = {
      class = class, mixin = mixin,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = nop_logger },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               is_a = function(v) return getmetatable(v) == P3 end, is_number = function(v) return type(v) == 'number' end,
               table_tostring = function(t) return tostring(t) end },
      validator = { expect_argument_types = noop },
      shallow_copy = function(t) local c = {}; for k, v in pairs(t) do c[k] = v end; return c end,
      get_realtime = function() return 0 end,
      bind = function(obj, name) return function(...) return obj[name](obj, ...) end end,
      math = { round = function(x) return math.floor(x + 0.5) end },
      events = { listen = listen, listen_once = listen, trigger = noop, trigger_async = noop },
      on_game_loop_once = function() return { destroy = noop } end,
      gamestate = { now = function() return W.now end, set_timer = function() return { destroy = noop } end },
      effects = { run_effect = function() return { set_finished_cb = function(self) return self end } end },
      entities = {
         get_entity_data = function(e, key) return e._data and e._data[key] end,
         get_player_id = function(e) return e:get_player_id() end,
         get_work_player_id = function(e) return e:get_player_id() end,
         get_world_grid_location = function(e) local mob = e:get_component('mob'); return mob and rawget(mob, 'loc') end,
         exists = function(e) return e ~= nil and e:is_valid() end,
         destroy_entity = function(e) e._valid = false end,
         create_entity = function(uri) return ent('made:' .. uri, { _uri = uri }) end,
         get_item_quality = function(e) local q = e:get_component('stonehearth:item_quality'); return q and q:get_quality() or 1 end,   -- radiant entities.lua:686-689
         get_health_percentage = function(e) return e._hp end,
      },
      terrain = { find_placement_point = function(loc) return loc end, place_entity = function(e) return e end },
      resources = { load_json = function(p) return W.json[p] end },
      mods = { require = host_require, load_script = function(p) return W.modules[p] end },
   }
   local AI = {}
   function AI:create_compound_action(cls) local f = { _base_action = cls }; function f:execute() return self end; return f end
   function AI.BACK(n) return setmetatable({}, { __index = function(_, k) return 'BACK(' .. n .. ').' .. k end }) end
   AI.ARGS = setmetatable({}, { __index = function(_, k) return 'ARGS.' .. k end })
   AI.ENTITY = 'ENTITY'
   function AI:reconsider_entity() end
   function AI:filter_from_key(_, _, fn) return fn end
   _G.stonehearth = {
      constants = CONSTANTS,
      ai = setmetatable({}, { __index = AI }),
      calendar = { get_elapsed_time = function() return W.now end, get_time_durations = function() return { hour = 60 } end,
                   set_timer = function() return { destroy = noop } end, set_interval = function() return { destroy = noop } end,
                   set_persistent_timer = function() return { destroy = noop } end },
      seasons = {}, weather = { get_current_weather = function() return nil end },
      town = { get_town = function() return {} end },
      population = { get_population = function() return { get_city_tier = function() return 1 end } end },
      player = { is_npc = function(_, e) return e._npc == true end, are_entities_friendly = function() return true end },
      inventory = { get_inventory = function() return {} end },
      combat = {},
      game_master = {},
   }
   _G.require = function(s)                                           -- radiant/lib/env.lua:45-74
      local info = debug.getinfo(2, 'S')
      local modname = info and type(info.source) == 'string' and info.source:match('^@([^/\\]*)')
      local m = modname and host_require(modname .. '.' .. s)
      if m == nil then m = host_require(s) end
      if m == nil then m = host_require('radiant.lib.' .. s) end
      return m
   end
end
local function load(path, name, src) return assert(loadstring(src or read(path), '@' .. name))() end
local function shifted(path) return '\n' .. read(path) end
local function load_mod()
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   return stonehearth_expanded_ace
end
local function apply_fix(name)                                       -- load the mod, run one fix: its status (nil = applied)
   local m = load_mod()
   local fn = m._fixes[name] or m._late_test[name]
   assert(type(fn) == 'function', 'no fix ' .. name)
   return fn()
end
local function logs() return table.concat(W.log, ' / ') end
local function outcome(ok, err)
   if ok then return 'ok' end
   return 'error: ' .. tostring(err)
end
local function off(key) return { ['mods.stonehearth.stonehearth_expanded_' .. key] = 0 } end
local function is_off(status) return type(status) == 'string' and status:find('off', 1, true) == 1 end
local function stood_down(status) return type(status) == 'string' and (status:find(' is not ACE 0.9.6.2', 1, true) ~= nil or status:find(' are not ACE 0.9.6.2', 1, true) ~= nil) end
local function sorted(list) local c = {}; for i, v in ipairs(list) do c[i] = tostring(v) end; table.sort(c); return table.concat(c, ',') end

-- the file compiles: Lua 5.1 allows a function (the main chunk too) at most 200 local variables -----------------------------
do
   local fn, err = loadstring(MOD_SRC, '=mod')
   local free = 0
   if fn then
      local body = MOD_SRC:gsub('\nreturn stonehearth_expanded_ace%s*$', '\n')
      for k = 1, 200 do
         local extra = {}
         for i = 1, k do extra[i] = 'local __probe' .. i .. ' = ' .. i end
         if not loadstring(body .. '\n' .. table.concat(extra, '\n') .. '\n', '=probe') then break end
         free = k
      end
   end
   expect(fn ~= nil and free >= 10, 'the mod file compiles, its main chunk has ' .. (200 - free) .. ' locals (' .. free .. ' free): ' .. tostring(err))
end

-- 150 ---------------------------------------------------------------------------------------------------------------------
local DEMOLISH = 'stonehearth_ace/monkey_patches/ace_building_destruction_job.lua'
local function demolish_case(config, ace_src, slot_file)
   world(config)
   local BDJ = { start = noop }                                       -- the stock job (only ACE's function runs)
   W.modules['stonehearth.components.building2.building_destruction_job'] = BDJ
   local ACEB = load(A .. '/monkey_patches/ace_building_destruction_job.lua', DEMOLISH, ace_src)
   W.modules['stonehearth_ace.monkey_patches.ace_building_destruction_job'] = ACEB
   mixin(BDJ, ACEB)
   local asked = { n = 0 }
   if slot_file then                 -- The other mod's install first: its fix in the slot (a stand-in: our own pass-through named like its file)
      BDJ._create_banked_resource_entities = assert(loadstring('local prev, asked = ...; return function(self, ...) asked.n = asked.n + 1; return prev(self, ...) end',
            '@' .. slot_file))(BDJ._create_banked_resource_entities, asked)
   end
   local FULL = { ['test:thatch_bundle'] = 120, ['test:log'] = 60, ['test:stone'] = 60 }
   radiant.entities.create_entity = function(uri)
      local e = ent('made:' .. uri, { _uri = uri })
      local s = { n = FULL[uri] or 1 }
      e._comps['stonehearth:stacks'] = { get_stacks = function() return s.n end, set_stacks = function(_, v) s.n = v end }
      return e
   end
   local status = apply_fix('building_demolish_exact_stacks')
   local job = setmetatable({ _building_entity = ent('building') }, { __index = BDJ })
   local ok, items = pcall(job._create_banked_resource_entities, job, { thatch = { count = 48 }, wood = { count = 130 }, stone = { count = 0 } })
   local r = { status = status, result = outcome(ok, items), stacks = {}, items = 0 }
   for _, item in pairs(ok and items or {}) do
      r.items = r.items + 1
      r.stacks[item:get_uri()] = (r.stacks[item:get_uri()] or 0) + item:get_component('stonehearth:stacks'):get_stacks()
   end
   r.n = stonehearth_expanded_ace._building_demolish_exact_stacks
   r.asked, r.log = asked.n, logs()
   return r
end
do
   local ace, fix = demolish_case(off('building_demolish_exact_stacks')), demolish_case({})
   expect(is_off(ace.status) and fix.status == nil, '150: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result == 'ok' and ace.stacks['test:thatch_bundle'] == 120 and ace.stacks['test:log'] == 180 and ace.stacks['test:stone'] == nil,
          '150: ACE: 48 thatch come back as 120, 130 wood as 180 (' .. tostring(ace.stacks['test:thatch_bundle']) .. ' / ' .. tostring(ace.stacks['test:log']) .. ')')
   expect(fix.result == 'ok' and fix.stacks['test:thatch_bundle'] == 48 and fix.stacks['test:log'] == 130 and fix.stacks['test:stone'] == nil
          and fix.items == 4 and fix.n.trimmed == 2 and fix.n.saved == 72 + 50,
          '150: fixed: exactly 48 / 130, four items (one bale, three logs), 122 stacks not made (' .. tostring(fix.stacks['test:thatch_bundle'])
          .. ' / ' .. tostring(fix.stacks['test:log']) .. ', ' .. tostring(fix.items) .. ' items)')
   local sd = demolish_case({}, shifted(A .. '/monkey_patches/ace_building_destruction_job.lua'))
   expect(stood_down(sd.status), '150: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- D.0 (2026-12-12): the other mod installs first; ours takes the slot from its fix (the same fix) and never calls it
   local tk = demolish_case({}, nil, 'aoc/patches/v1348_trade.lua')
   expect(tk.status == nil and tk.asked == 0 and tk.stacks['test:thatch_bundle'] == 48 and tk.stacks['test:log'] == 130
          and tk.log:find('; with another mod\'s fix present: ours replaced its fix of the same bug (v1348_trade.lua) in the slot', 1, true) ~= nil,
          '150 with the other mod first: ours takes the slot from the twin, never calls it (' .. tostring(tk.status) .. ', the twin called ' .. tk.asked .. 'x, '
          .. tostring(tk.stacks['test:thatch_bundle']) .. ' / ' .. tostring(tk.stacks['test:log']) .. ')')
   local tks = demolish_case({}, shifted(A .. '/monkey_patches/ace_building_destruction_job.lua'), 'aoc/patches/v1348_trade.lua')
   expect(stood_down(tks.status), '150 with the other mod first, a changed ACE file under the twin: stands down: ' .. tostring(tks.status))
   local om = demolish_case({}, nil, 'other_mod/demolish.lua')
   expect(stood_down(om.status) and om.asked == 1, '150: another mod\'s function in the slot: stands down: ' .. tostring(om.status))
end

-- 151 ---------------------------------------------------------------------------------------------------------------------
local HEALER = 'stonehearth_ace/monkey_patches/ace_find_healable_target_observer.lua'
local function healer_case(config, target_kind, current_in_combat, ace_src, slot_file)
   world(config)
   local FHT = { activate = noop }                                    -- the stock observer (only ACE's _heal_target runs)
   W.modules['stonehearth.ai.observers.find_healable_target_observer'] = FHT
   local ACEF = load(A .. '/monkey_patches/ace_find_healable_target_observer.lua', HEALER, ace_src)
   W.modules['stonehearth_ace.monkey_patches.ace_find_healable_target_observer'] = ACEF
   mixin(FHT, ACEF)
   local asked = { n = 0 }
   if slot_file then                 -- The other mod's install first: its fix in the slot (a stand-in: our own pass-through named like its file)
      FHT._heal_target = assert(loadstring('local prev, asked = ...; return function(self, ...) asked.n = asked.n + 1; return prev(self, ...) end',
            '@' .. slot_file))(FHT._heal_target, asked)
   end
   local status = apply_fix('healer_clear_no_patient')
   local r = { status = status, destroyed = 0, log = logs() }
   stonehearth.combat = { is_in_combat = function(_, e) return e._in_combat == true end,
                          get_primary_target = function() return r.primary end,
                          set_primary_target = function(_, _, t) r.primary = t end }
   local healer, patient = ent('cleric'), ent('patient', { _in_combat = current_in_combat })
   local villager = ent('villager', { _in_combat = false })
   r.primary = patient
   local task = { get_args = function() return { target = patient } end }
   local obs = setmetatable({ _log = nop_logger(), _entity = healer, _current_target = patient, _task = task }, { __index = FHT })
   obs._destroy_task = function(self) r.destroyed = r.destroyed + 1; self._task = nil end
   obs._check_for_target = noop
   local target = target_kind == 'villager' and villager or nil
   r.result = outcome(pcall(obs._heal_target, obs, target))
   r.task_kept = obs._task == task
   r.current = obs._current_target and obs._current_target._name or 'nobody'
   r.primary = r.primary and r.primary._name or 'nobody'
   r.n = stonehearth_expanded_ace._healer_clear_no_patient
   r.asked = asked.n
   return r
end
do
   local ace, fix = healer_case(off('healer_clear_no_patient'), nil, true), healer_case({}, nil, true)
   expect(is_off(ace.status) and fix.status == nil, '151: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result == 'ok' and ace.task_kept and ace.destroyed == 0 and ace.current == 'patient' and ace.primary == 'patient',
          '151: ACE: the healed combat patient keeps the heal task and stays the primary target (' .. ace.current .. ' / ' .. ace.primary .. ')')
   expect(fix.result == 'ok' and not fix.task_kept and fix.destroyed == 1 and fix.current == 'nobody' and fix.primary == 'nobody' and fix.n.cleared == 1,
          '151: fixed: the task ends, no current or primary target (' .. fix.result .. ', ' .. fix.current .. ' / ' .. fix.primary .. ')')
   local ace_v, fix_v = healer_case(off('healer_clear_no_patient'), 'villager', true), healer_case({}, 'villager', true)
   expect(ace_v.task_kept and fix_v.task_kept and ace_v.current == 'patient' and fix_v.current == 'patient' and fix_v.n.cleared == 0,
          '151: a non-combat patient while healing a combat one: ignored, as ACE')
   local ace_q, fix_q = healer_case(off('healer_clear_no_patient'), nil, false), healer_case({}, nil, false)
   expect(not ace_q.task_kept and not fix_q.task_kept and ace_q.current == 'nobody' and fix_q.current == 'nobody' and fix_q.n.cleared == 0,
          '151: a non-combat patient healed up: the task ends, as ACE')
   local sd = healer_case({}, nil, true, shifted(A .. '/monkey_patches/ace_find_healable_target_observer.lua'))
   expect(stood_down(sd.status), '151: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- D.0 (2026-12-12): the other mod installs first; ours takes the slot from its fix (the same case) and never calls it
   local tk = healer_case({}, nil, true, nil, 'aoc/patches/v1487_heal_release.lua')
   expect(tk.status == nil and tk.asked == 0 and not tk.task_kept and tk.destroyed == 1 and tk.current == 'nobody' and tk.primary == 'nobody'
          and tk.log:find('; with another mod\'s fix present: ours replaced its fix of the same bug (v1487_heal_release.lua) in the slot', 1, true) ~= nil,
          '151 with the other mod first: ours takes the slot from the twin, never calls it (' .. tostring(tk.status) .. ', the twin called ' .. tk.asked .. 'x)')
   local tkv = healer_case({}, 'villager', true, nil, 'aoc/patches/v1487_heal_release.lua')
   expect(tkv.status == nil and tkv.asked == 0 and tkv.task_kept and tkv.current == 'patient', '151 with the other mod first: a non-combat patient: as ACE')
   local tks = healer_case({}, nil, true, shifted(A .. '/monkey_patches/ace_find_healable_target_observer.lua'), 'aoc/patches/v1487_heal_release.lua')
   expect(stood_down(tks.status), '151 with the other mod first, a changed ACE file under the twin: stands down: ' .. tostring(tks.status))
   local om = healer_case({}, nil, true, nil, 'other_mod/heal.lua')
   expect(stood_down(om.status) and om.asked == 1, '151: another mod\'s function in the slot: stands down: ' .. tostring(om.status))
end

-- 153 / 154 -----------------------------------------------------------------------------------------------------------------
local ORDERS = 'stonehearth_ace/monkey_patches/ace_craft_order_list.lua'
local ORDER = 'stonehearth_ace/monkey_patches/ace_craft_order.lua'
local function order_list(config, ace_src, order_src)
   world(config)
   local COL = { __user_destroy = noop, delete_order_command = noop }   -- the stock order list (only ACE's functions run)
   W.modules['stonehearth.components.workshop.craft_order_list'] = COL
   local ACEO = load(A .. '/monkey_patches/ace_craft_order_list.lua', ORDERS, ace_src)
   W.modules['stonehearth_ace.monkey_patches.ace_craft_order_list'] = ACEO
   mixin(COL, ACEO)
   local CO = load(K .. '/components/workshop/craft_order.lua', 'stonehearth/components/workshop/craft_order.lua')   -- the stock order
   W.modules['stonehearth.components.workshop.craft_order'] = CO
   mixin(CO, load(A .. '/monkey_patches/ace_craft_order.lua', ORDER, order_src))   -- ACE's mixin (restore 24-36)
   return COL, CO
end
local function maintain_case(config, kind, ace_src, slot_file)
   local COL = order_list(config, ace_src)
   local asked = { n = 0 }
   if slot_file then                 -- The other mod's install first: its fix in the slot (a stand-in: our own pass-through named like its file)
      COL.request_order_of = assert(loadstring('local prev, asked = ...; return function(...) asked.n = asked.n + 1; return prev(...) end',
            '@' .. slot_file))(COL.request_order_of, asked)
   end
   local status = apply_fix('maintain_auto_order_items')
   local r = { status = status, log = logs() }
   local recipe_info = { recipe = { product_uri = 'test:plank' },
                         order_list = { add_order = function(_, _, _, cond) r.cond = cond; return 'order' end } }
   local cond = kind == 'maintain' and { type = 'maintain', at_least = 1 } or nil
   r.result = outcome(pcall(COL.request_order_of, {}, 'A', recipe_info, 2, 4, nil, false, cond, nil))
   r.n = stonehearth_expanded_ace._maintain_auto_order_items
   r.asked = asked.n
   return r
end
do
   local ace, fix = maintain_case(off('maintain_auto_order_items'), 'maintain'), maintain_case({}, 'maintain')
   expect(is_off(ace.status) and fix.status == nil, '153: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result == 'ok' and ace.cond.at_least == 2 and fix.result == 'ok' and fix.cond.at_least == 4 and fix.cond.type == 'maintain'
          and fix.n.maintain == 1 and fix.n.changed == 1,
          '153: Maintain for 4 items of a recipe making 2: ACE keeps 2, fixed 4 (' .. tostring(ace.cond.at_least) .. ' / ' .. tostring(fix.cond.at_least) .. ')')
   local ace_m, fix_m = maintain_case(off('maintain_auto_order_items'), 'make'), maintain_case({}, 'make')
   expect(ace_m.cond.amount == 2 and fix_m.cond.amount == 2 and ace_m.cond.requested_amount == 4 and fix_m.cond.requested_amount == 4
          and fix_m.cond.auto_queued == true and fix_m.cond.at_least == nil, '153: a Make order (2 crafts for 4 items) as ACE')
   local sd = maintain_case({}, 'maintain', shifted(A .. '/monkey_patches/ace_craft_order_list.lua'))
   expect(stood_down(sd.status), '153: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- D.0 (2026-12-12): the other mod installs first; ours takes the slot from its fix (the same fix) and never calls it
   local tk = maintain_case({}, 'maintain', nil, 'aoc/patches/v1284_merch.lua')
   expect(tk.status == nil and tk.asked == 0 and tk.result == 'ok' and tk.cond.at_least == 4 and tk.n.changed == 1
          and tk.log:find('; with another mod\'s fix present: ours replaced its fix of the same bug (v1284_merch.lua) in the slot', 1, true) ~= nil,
          '153 with the other mod first: ours takes the slot from the twin, never calls it (' .. tostring(tk.status) .. ', the twin called ' .. tk.asked .. 'x)')
   local tkm = maintain_case({}, 'make', nil, 'aoc/patches/v1284_merch.lua')
   expect(tkm.status == nil and tkm.asked == 0 and tkm.cond.amount == 2 and tkm.cond.requested_amount == 4, '153 with the other mod first: a Make order as ACE')
   local tks = maintain_case({}, 'maintain', shifted(A .. '/monkey_patches/ace_craft_order_list.lua'), 'aoc/patches/v1284_merch.lua')
   expect(stood_down(tks.status), '153 with the other mod first, a changed ACE file under the twin: stands down: ' .. tostring(tks.status))
   local om = maintain_case({}, 'maintain', nil, 'other_mod/orders.lua')
   expect(stood_down(om.status) and om.asked == 1, '153: another mod\'s function in the slot: stands down: ' .. tostring(om.status))
end
local function coins_case(config, auto_queue, ace_src, opts)
   opts = opts or {}
   local COL = order_list(config, ace_src, opts.order_src)
   if opts.other_mod then
      _G.aoc = {}
   end
   local status = apply_fix('auto_queue_off_counts')
   local r = { status = status }
   stonehearth.inventory = { get_inventory = function() return { get_amount_in_storage = function() return 100000 end } end }
   local inst = setmetatable({}, { __index = COL })
   inst._should_auto_queue_recipe_dependencies = function() return auto_queue end
   inst._should_update_maintain_orders = function() return false end
   inst._get_crafter_info = function()
      return { get_order_lists = function() return {} end, get_reserved_ingredients = function() return 0 end, add_to_reserved_ingredients = noop }
   end
   inst.insert_order = function(_, _, recipe) r.count = recipe.ingredients[1].count; return { get_id = function() return 1 end } end
   local recipe = { recipe_name = 'test:gilded_chair', ingredients = { { uri = 'stonehearth:loot:gold', count = 2500, original_count = 50, min_stacks = 50 } } }
   r.result = outcome(pcall(COL.add_order, inst, 'A', recipe, { type = 'make', amount = 1 }, nil, nil))
   r.n = stonehearth_expanded_ace._auto_queue_off_counts
   return r
end
do
   local ace, fix = coins_case(off('auto_queue_off_counts'), false), coins_case({}, false)
   expect(is_off(ace.status) and fix.status == nil, '154: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result == 'ok' and ace.count == 2500 and fix.result == 'ok' and fix.count == 50 and fix.n.reset == 1,
          '154: auto-queue off: ACE stores 2500 coins, fixed 50 (' .. tostring(ace.count) .. ' / ' .. tostring(fix.count) .. ', ' .. fix.result .. ')')
   local ace_on, fix_on = coins_case(off('auto_queue_off_counts'), true), coins_case({}, true)
   expect(ace_on.result == 'ok' and ace_on.count == 50 and fix_on.result == 'ok' and fix_on.count == 50,
          '154: auto-queue on: 50 both, ACE resets it itself (' .. tostring(ace_on.count) .. ' / ' .. tostring(fix_on.count) .. ', ' .. ace_on.result .. ')')
   local sd = coins_case({}, false, shifted(A .. '/monkey_patches/ace_craft_order_list.lua'))
   expect(stood_down(sd.status), '154: a changed ACE file stands it down: ' .. tostring(sd.status))
   local sdo = coins_case({}, false, nil, { order_src = shifted(A .. '/monkey_patches/ace_craft_order.lua') })
   expect(stood_down(sdo.status), '154: a changed ACE craft order file stands it down: ' .. tostring(sdo.status))
   local other_mod = coins_case({}, false, nil, { other_mod = true })
   expect(other_mod.status == nil and other_mod.count == 50 and logs():find('another mod\'s fix of this bug then finds nothing to change', 1, true) ~= nil,
          '154: the other mod installed: ours applies (no stand-down), fixed 50: ' .. tostring(other_mod.status) .. ' / ' .. tostring(other_mod.count))
end
-- 154, a saved order: the load runs restore, then activate (the other mod's fix wraps activate: a stand-in records what it sees)
local function saved_case(config, opts)
   opts = opts or {}
   local _, CO = order_list(config)
   if opts.other_mod then
      _G.aoc = {}
   end
   local status = apply_fix('auto_queue_off_counts')
   local r = { status = status, marked = 0 }
   local stand_in = assert(loadstring('local seen = ...; return function(self) seen(self) end', '@aoc/patches/v1484_goldcount.lua'))(
         function(self) r.at_activate = self._sv.recipe.ingredients[1].count end)
   local ings = { { uri = 'stonehearth:loot:gold', count = 2500, original_count = 50, min_stacks = 50 },
                  { uri = 'stonehearth:wood', count = 4 },                                          -- no original_count: kept
                  { uri = 'stonehearth:loot:silver', count = 30, original_count = 30, min_stacks = 10 } }   -- already right: kept
   local order = setmetatable({ _sv = { recipe = { recipe_name = 'test:gilded_chair', ingredients = ings },
                                        _associated_orders = { { order = 'o' }, {} } },
                                __saved_variables = { mark_changed = function() r.marked = r.marked + 1 end } }, { __index = CO })
   r.result = outcome(pcall(function() order:restore(); stand_in(order) end))
   r.counts = ings[1].count .. '/' .. ings[2].count .. '/' .. ings[3].count
   r.assoc = order._sv.associated_orders and #order._sv.associated_orders or -1
   r.n = stonehearth_expanded_ace._auto_queue_off_counts
   return r
end
do
   local ace, fix = saved_case(off('auto_queue_off_counts')), saved_case({})
   expect(ace.result == 'ok' and ace.counts == '2500/4/30' and ace.marked == 0 and ace.assoc == 1,
          '154 saved: ACE keeps 2500 coins in a saved order (its restore still runs): ' .. ace.counts .. ', ' .. ace.result)
   expect(fix.result == 'ok' and fix.counts == '50/4/30' and fix.marked == 1 and fix.assoc == 1 and fix.n.loaded == 1 and fix.n.reset == 0,
          '154 saved: fixed 50 at load, marked changed once, the others kept, ACE\'s restore still runs: ' .. fix.counts .. ', ' .. fix.result)
   local other_mod = saved_case({}, { other_mod = true })
   expect(other_mod.status == nil and other_mod.at_activate == 50,
          '154 saved, the other mod: ours puts it right before activate, the twin sees 50 (nothing to change): ' .. tostring(other_mod.at_activate))
end

-- 155 ---------------------------------------------------------------------------------------------------------------------
local PASTURE = 'stonehearth_ace/monkey_patches/ace_shepherd_pasture_component.lua'
local function pasture_case(config, layout, how, ace_src)
   world(config)
   local SPC = {}                                                    -- stock shepherd_pasture_component.lua 188-197 (what matters here)
   function SPC:set_pasture_type_command(session, response, new_animal_type)
      if self._sv.pasture_type == new_animal_type then
         return false
      end
      self._sv.pasture_type = new_animal_type
      self:_release_existing_animals()
      return true
   end
   function SPC:get_pasture_type() return self._sv.pasture_type end
   W.modules['stonehearth.components.shepherd_pasture.shepherd_pasture_component'] = SPC
   mixin(SPC, load(A .. '/monkey_patches/ace_shepherd_pasture_component.lua', PASTURE, ace_src))
   local status = apply_fix('pasture_type_old_animals')
   local r = { status = status, into = {}, freed = {} }
   local P = {}
   local function pasture(name, animal_type)
      local p = setmetatable({ _name = name, _sv = { pasture_type = animal_type, tracked_critters = {} }, __saved_variables = SV }, { __index = SPC })
      p.get_num_animals = function() return 0 end
      p.get_max_animals = function() return 5 end
      p.convert_to_pasture_animal = function() r.into[#r.into + 1] = name end
      p._set_has_renewable, p._claim_animals_in_pasture, p._claim_pasture_items_in_pasture = noop, noop, noop
      p._entity = ent('pasture_' .. name)
      p._entity._comps['stonehearth:shepherd_pasture'] = p
      P[name] = p
      return p
   end
   local p1 = pasture('P1', 'sheep')
   pasture('P2', 'sheep')
   pasture('P3', 'chicken')
   local tag = ent('collar', { _comps = { ['stonehearth:shepherded_animal'] = { free_animal = function(_, keep) r.freed[#r.freed + 1] = keep and 'kept' or 'free' end } } })
   local sheep = ent('sheep', { _comps = { ['stonehearth:equipment'] = { has_item_type = function() return tag end } } })
   p1._sv.tracked_critters = { [sheep:get_id()] = { entity = sheep } }
   local list = {}
   for _, name in ipairs(layout) do list[#list + 1] = P[name]._entity end
   stonehearth.town = { get_town = function() return { get_animal_pastures = function() return list end } end }
   local ok, res
   if how == 'destroy' then
      ok, res = pcall(p1._release_existing_animals, p1)
   else
      ok, res = pcall(p1.set_pasture_type_command, p1, {}, {}, how)
   end
   r.result = outcome(ok, res)
   r.returned = res
   r.into = table.concat(r.into, ',')
   r.freed = table.concat(r.freed, ',')
   r.tracked = next(p1._sv.tracked_critters) ~= nil
   r.left_field = rawget(p1, '_stonehearth_expanded_release_from') ~= nil
   r.n = stonehearth_expanded_ace._pasture_type_old_animals
   return r
end
-- (0.9.6.21b has no _release_existing_animals: the stock release, no transfer; the fix stands down by its span)
local PASTURE_BUG = read(A .. '/monkey_patches/ace_shepherd_pasture_component.lua'):find('function AceShepherdPastureComponent:_release_existing_animals', 1, true) ~= nil
if not PASTURE_BUG then
   local fix = pasture_case({}, { 'P1', 'P3', 'P2' }, 'destroy')
   expect(stood_down(fix.status), '155: this ACE (no transfer to other pastures) stands it down: ' .. tostring(fix.status))
end
if PASTURE_BUG then
   local ace, fix = pasture_case(off('pasture_type_old_animals'), { 'P1', 'P3', 'P2' }, 'chicken'), pasture_case({}, { 'P1', 'P3', 'P2' }, 'chicken')
   expect(is_off(ace.status) and fix.status == nil, '155: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result == 'ok' and ace.into == 'P1' and not ace.tracked,
          '155: ACE: the sheep goes into the changed pasture itself (now chickens), whose list is then emptied: ' .. ace.into)
   expect(fix.result == 'ok' and fix.returned == true and fix.into == 'P2' and fix.freed == 'kept' and not fix.left_field and fix.n.moved == 1,
          '155: fixed: into the other sheep pasture (' .. fix.result .. ', ' .. fix.into .. ', ' .. fix.freed .. ')')
   local ace_n, fix_n = pasture_case(off('pasture_type_old_animals'), { 'P1', 'P3' }, 'chicken'), pasture_case({}, { 'P1', 'P3' }, 'chicken')
   expect(ace_n.into == 'P1' and fix_n.into == '' and fix_n.freed == 'free' and fix_n.n.released == 1,
          '155: no other sheep pasture: ACE into itself, fixed freed as the base game (' .. ace_n.into .. ' / ' .. fix_n.freed .. ')')
   local ace_d, fix_d = pasture_case(off('pasture_type_old_animals'), { 'P2', 'P3' }, 'destroy'), pasture_case({}, { 'P2', 'P3' }, 'destroy')
   expect(ace_d.into == 'P2' and fix_d.into == 'P2' and fix_d.result == 'ok', '155: a destroyed pasture (its own type) as ACE: into P2')
   local same = pasture_case({}, { 'P1', 'P2' }, 'sheep')
   expect(same.result == 'ok' and same.returned == false and same.into == '' and not same.left_field, '155: the same type: refused as stock, nothing left behind')
   local sd = pasture_case({}, { 'P1', 'P3', 'P2' }, 'chicken', shifted(A .. '/monkey_patches/ace_shepherd_pasture_component.lua'))
   expect(stood_down(sd.status), '155: a changed ACE file stands it down: ' .. tostring(sd.status))
end

-- 159 ---------------------------------------------------------------------------------------------------------------------
local REST = 'stonehearth_ace/monkey_patches/ace_run_rest_effect_action.lua'
local function rest_case(config, combat, hp, sick, ace_src, opts)
   opts = opts or {}
   world(config)
   local RRE = { destroy = noop }                                    -- the stock action (only ACE's _on_status_changed runs)
   W.modules['stonehearth.ai.actions.health.run_rest_effect_action'] = RRE
   W.modules['stonehearth_ace.ai.lib.healing_lib'] = { get_conditions_needing_cure = function(e) return e._conds or {} end }
   mixin(RRE, load(A .. '/monkey_patches/ace_run_rest_effect_action.lua', REST, ace_src))
   local asked = { v1012 = 0, v1485 = 0 }
   local loop = {}
   if opts.other_mod then                                                  -- The other mod's install: stand-ins (our own pass-throughs) in its files' names
      _G.aoc = {}
      radiant.on_game_loop_once = function(_, fn) loop[#loop + 1] = fn; return { destroy = noop } end
      local function stand_in(file, key, prev)
         return assert(loadstring('local prev, asked, key = ...; return function(self, ...) asked[key] = asked[key] + 1; return prev(self, ...) end',
               '@' .. file))(prev, asked, key)
      end
      if opts.other_mod ~= 'none' then
         RRE._on_status_changed = stand_in('aoc/patches/v976_restentry.lua', 'v1012', RRE._on_status_changed)
      end
      if opts.other_mod == 'both' then
         RRE._on_status_changed = stand_in('aoc/patches/v1485_restband.lua', 'v1485', RRE._on_status_changed)
      end
      if opts.other then
         RRE._on_status_changed = stand_in('other_mod/rest.lua', 'v1012', RRE._on_status_changed)
      end
   end
   local status = apply_fix('combat_rest_until_start')
   for _, fn in ipairs(loop) do fn() end                             -- the first game loop
   local job_info = { is_combat_job = function() return combat end }
   local who = ent(combat and 'soldier' or 'worker', { _hp = hp, _conds = sick and { wound = true } or nil,
                    _comps = { ['stonehearth:job'] = { get_job_info = function() return job_info end } } })
   if opts.invalid then
      who._valid = false
   end
   local act = setmetatable({ _entity = who, _signaled = false }, { __index = RRE })
   local ok, err = pcall(act._on_status_changed, act)
   return { status = status, result = outcome(ok, err), stops = act._signaled == true, n = stonehearth_expanded_ace._combat_rest_until_start,
            timer = act._status_unchanged_timer ~= nil, asked = asked }
end
do
   local ace, fix = rest_case(off('combat_rest_until_start'), true, 0.87), rest_case({}, true, 0.87)
   expect(is_off(ace.status) and fix.status == nil, '159: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result == 'ok' and ace.stops, '159: ACE: a soldier at 87 % (sent to bed below 90 %) stops resting')
   expect(fix.result == 'ok' and not fix.stops and fix.n.longer == 1, '159: fixed: rests on (' .. fix.result .. ')')
   local fix90 = rest_case({}, true, 0.9)
   expect(fix90.stops, '159: fixed: stops at 90 %')
   local ace_w, fix_w = rest_case(off('combat_rest_until_start'), false, 0.87), rest_case({}, false, 0.87)
   expect(ace_w.stops and fix_w.stops and fix_w.n.longer == 0, '159: a worker at 87 % stops, as ACE')
   local ace_s, fix_s = rest_case(off('combat_rest_until_start'), true, 0.95, true), rest_case({}, true, 0.95, true)
   expect(not ace_s.stops and not fix_s.stops, '159: a soldier with a condition to cure rests on, as ACE')
   local sd = rest_case({}, true, 0.87, false, shifted(A .. '/monkey_patches/ace_run_rest_effect_action.lua'))
   expect(stood_down(sd.status), '159: a changed ACE file stands it down: ' .. tostring(sd.status))
   expect(fix.timer and not ace.timer, '159: fixed: rests on with ACE\'s "status unchanged" timer (the body\'s own branch)')
   local fix_sick = rest_case({}, true, 0.87, true)
   expect(not fix_sick.stops and fix_sick.timer, '159: a soldier at 87 % with a condition: rests on, timer set')
   local fix_low = rest_case({}, true, 0.5)
   expect(not fix_low.stops and fix_low.timer and fix_low.n.longer == 0, '159: a soldier at 50 %: ACE\'s body rests on (ours not in the band)')
   local inv = rest_case({}, true, 0.87, false, nil, { invalid = true })
   expect(inv.result == 'ok' and inv.stops and inv.n.longer == 0, '159: an invalid entity goes to ACE\'s body: ' .. inv.result)
   -- 159 with the other mod (D.0 2026-12-12): ours at the first game loop, on top
   local both = rest_case({}, true, 0.87, false, nil, { other_mod = 'both' })
   expect(both.status == nil and not both.stops and both.timer and both.asked.v1485 == 0 and both.asked.v1012 == 0,
          '159 the other mod: in the band ours answers, the twins below are not asked: ' .. tostring(both.status) .. ' v1485=' .. both.asked.v1485)
   expect(logs():find('applied at the first game loop, after that mod\'s install, on top of v1485_restband.lua (its fix of this bug is not asked in the band; its other fix kept)', 1, true) ~= nil,
          '159 the other mod: logged on top of the twin')
   local both95 = rest_case({}, true, 0.95, false, nil, { other_mod = 'both' })
   expect(both95.stops and both95.asked.v1485 == 1 and both95.asked.v1012 == 1, '159 the other mod: out of the band the slot below runs (the twins kept)')
   local only1012 = rest_case({}, true, 0.87, false, nil, { other_mod = 'v1012' })
   expect(not only1012.stops and only1012.asked.v1012 == 0 and logs():find('on top of v976_restentry.lua (', 1, true) ~= nil,
          '159 the other mod: the twin off, the twin in the slot: ours on top of it')
   local only1012w = rest_case({}, false, 0.87, false, nil, { other_mod = 'v1012' })
   expect(only1012w.stops and only1012w.asked.v1012 == 1, '159 the other mod: a worker goes through the twin as before')
   local none = rest_case({}, true, 0.87, false, nil, { other_mod = 'none' })
   expect(not none.stops and logs():find('combat_rest_until_start: with another mod\'s fix present: applied at the first game loop, after that mod\'s install', 1, true) ~= nil,
          '159 the other mod: both of the other mod\'s off: on top of ACE\'s body')
   local other = rest_case({}, true, 0.87, false, nil, { other_mod = 'none', other = true })
   expect(other.stops and logs():find('combat_rest_until_start: with another mod\'s fix present: NOT applied at the first game loop', 1, true) ~= nil,
          '159 the other mod: another mod\'s wrapper in the slot: ours stays out')
end

-- 160 ---------------------------------------------------------------------------------------------------------------------
local UNEQUIP = 'stonehearth_ace/ai/actions/consider_unequipping_action.lua'
local UPGRADE = 'stonehearth/ai/actions/upgrade_equipment/upgrade_equipment_action.lua'
local EQUIPPING_GEAR = 'stonehearth_expanded_ace:ai.actions.status_text.equipping_gear'
local function unequip_case(config, opts, ace_src)
   opts = opts or {}
   world(config)
   local CU = load(A .. '/ai/actions/consider_unequipping_action.lua', UNEQUIP, ace_src)
   W.modules[UNEQUIP] = CU
   local UEF = load(K .. '/ai/actions/upgrade_equipment/upgrade_equipment_action.lua', UPGRADE)
   W.modules[UPGRADE] = UEF
   _G.stonehearth_expanded_bugfix = not opts.no_bugfix and {
      _backpack_to_storage = { installed = { run = noop }, on = function() return opts.bts_off ~= true end },
      _task_start_backpack = { can_take = function(item) return item._no_backpack ~= true end } } or nil
   local m = load_mod()                                              -- file load: the thin methods go in here
   local wrapped = { calls = 0 }
   if opts.wrap_run then                                             -- another mod wraps run between file load and the apply
      wrapped.make = assert(loadstring('return function(prev, filter, calls) return function(action, ai, citizen, args) '
            .. 'calls.calls = calls.calls + 1; action._items = filter(action._items or {}, citizen); return prev(action, ai, citizen, args) end end',
            '@' .. opts.wrap_run))()
      CU.run = wrapped.make(CU.run, opts.wrap_filter or function(items) return items end, wrapped)
   end
   if opts.other_late then
      _G.aoc = {}                                                    -- The other mod's global turns up after this file loaded
   end
   local status = m._fixes['unequip_to_storage']()
   local r = { status = status, placed = {}, destroyed = {}, unequipped = {}, backpack = {}, equipped_again = 0, ready = {}, wrapped = wrapped }
   radiant.terrain.place_entity = function(e) r.placed[#r.placed + 1] = e._name; return e end
   radiant.entities.destroy_entity = function(e) r.destroyed[#r.destroyed + 1] = e._name; e._valid = false end
   local function piece(name, value, drop)
      local item = ent(name)
      item._comps['stonehearth:equipment_piece'] = { get_can_unequip = function() return true end, get_value = function() return value end,
                                                     get_should_drop = function() return drop end }
      return item
   end
   local cloak = piece('cloak', -1, true)
   cloak._iconic = ent('cloak_iconic', { _root = cloak })
   local outfit, sword = piece('outfit', -1, false), piece('sword', 5, true)
   local equipped = { cloak = cloak, outfit = outfit, sword = sword }
   local equipment = {
      get_all_items = function() return equipped end,
      unequip_item = function(_, item) for k, v in pairs(equipped) do if v == item then equipped[k] = nil; r.unequipped[#r.unequipped + 1] = item._name; return item end end end,
      equip_item = function() r.equipped_again = r.equipped_again + 1 end }
   local cap, before = opts.capacity or 8, opts.in_backpack or 0
   local backpack = { get_type = function() return 'backpack' end, get_capacity = function() return cap end,
                      get_num_items = function() return before + #r.backpack end,
                      is_full = function(self) return self:get_num_items() >= cap end,
                      add_item = function(_, item, force, owner) r.backpack[#r.backpack + 1] = item._name; r.owner = owner; return true end }
   local hearthling = ent('hearthling', { _npc = opts.npc, _comps = { ['stonehearth:equipment'] = equipment, ['stonehearth:storage'] = backpack,
                                                                    ['stonehearth:job'] = {}, mob = { loc = Point3(1, 2, 3) } } })
   local function think(tag)                                         -- a new think cycle of the work action (r.ready[tag] when ready)
      local act = setmetatable({}, { __index = CU })
      local ai = { set_think_output = function() r.ready[r.phase] = true end, clear_think_output = noop }
      r.phase = tag
      r.result = outcome(pcall(act.start_thinking, act, ai, hearthling, {}))
      return act, ai
   end
   local act, ai = think('start')
   if opts.timer then
      r.phase = 'timer'
      act:_consider_unequipping()                                    -- ACE's 2h+20m interval fires
   end
   if opts.again then
      think('again')                                                 -- at once: no new first check
      W.now = W.now + 2 * 60 + 1                                     -- (2 game hours later)
      act, ai = think('later')
   end
   local ready = r.ready.start or r.ready.timer or r.ready.later
   if ready and opts.run then
      r.run = outcome(pcall(act.run, act, ai, hearthling, {}))
   end
   r.still_on = sorted((function() local l = {}; for k in pairs(equipped) do l[#l + 1] = k end; return l end)())
   r.placed, r.destroyed, r.unequipped, r.backpack = table.concat(r.placed, ','), table.concat(r.destroyed, ','), table.concat(r.unequipped, ','), table.concat(r.backpack, ',')
   r.cu_key, r.ue_key = rawget(CU, 'status_text_key'), rawget(UEF._base_action, 'status_text_key')
   r.n = stonehearth_expanded_ace._unequip_to_storage
   return r
end
do
   local ace = unequip_case(off('unequip_to_storage'), { run = true })
   local fix = unequip_case({}, { run = true })
   expect(is_off(ace.status) and fix.status == nil, '160: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result == 'ok' and not ace.ready.start and ace.unequipped == '', '160: ACE: no check when the action starts thinking, nothing comes off')
   local ace_t = unequip_case(off('unequip_to_storage'), { timer = true, run = true })
   expect(ace_t.ready.timer and ace_t.run == 'ok' and ace_t.placed == 'cloak' and ace_t.destroyed == 'outfit',
          '160: ACE (its timer fired): the cloak dropped on the ground, the job outfit destroyed (' .. ace_t.placed .. ' / ' .. ace_t.destroyed .. ')')
   expect(fix.result == 'ok' and fix.ready.start and fix.run == 'ok' and fix.unequipped == 'cloak' and fix.backpack == 'cloak_iconic'
          and fix.owner == 'A' and fix.placed == '' and fix.destroyed == '' and fix.still_on == 'outfit,sword' and fix.n.first_checks == 1
          and fix.n.stored == 1 and fix.equipped_again == 0,
          '160: fixed: checked at the first think; the cloak\'s packed form into the backpack, the outfit and the sword stay on, nothing on the ground ('
          .. tostring(fix.run) .. ', ' .. fix.unequipped .. ' -> ' .. fix.backpack .. ', on: ' .. fix.still_on .. ')')
   local fix_t = unequip_case({}, { timer = true, run = true })
   expect(fix_t.placed == '' and fix_t.destroyed == '' and fix_t.still_on == 'outfit,sword', '160: fixed, also from the timer: nothing dropped or destroyed')
   local memo = unequip_case({}, { again = true })
   expect(memo.ready.start and not memo.ready.again and memo.ready.later and memo.n.first_checks == 2,
          '160: the first check once per 2 game hours per hearthling (' .. tostring(memo.n.first_checks) .. ')')
   local no_bts = unequip_case({}, { bts_off = true, timer = true, run = true })
   expect(not no_bts.ready.start and not no_bts.ready.timer and no_bts.unequipped == '' and no_bts.placed == '', '160: backpack_to_storage off: nothing comes off')
   local full = unequip_case({}, { capacity = 4, in_backpack = 3, run = true })
   expect(not full.ready.start and full.unequipped == '', '160: a backpack that would be full: nothing comes off')
   local room1 = unequip_case({}, { capacity = 4, in_backpack = 2, run = true })
   expect(room1.ready.start and room1.backpack == 'cloak_iconic', '160: room for one: the cloak goes in')
   local npc = unequip_case({}, { npc = true, run = true })
   expect(not npc.ready.start and npc.unequipped == '', '160: an NPC: nothing comes off')
   expect(ace.cu_key == nil and ace.ue_key == nil and fix.cu_key == EQUIPPING_GEAR and fix.ue_key == EQUIPPING_GEAR,
          '160: "Equipping Gear" on ConsiderUnequipping and UpgradeEquipmentPiece (off: none, as ACE / stock)')
   local locale = read(MOD_DIR .. 'locales/en.json')
   local manifest = read(MOD_DIR .. 'manifest.json')
   expect(locale:find('"status_text"%s*:%s*{%s*"equipping_gear"%s*:%s*"Equipping Gear"') ~= nil and locale:find('"ai"%s*:%s*{%s*"actions"') ~= nil
          and manifest:find('"default_locale"%s*:%s*"en"') ~= nil, '160: the mod\'s locales/en.json has ai.actions.status_text.equipping_gear, its manifest default_locale en')
   local sd = unequip_case({}, { run = true }, shifted(A .. '/ai/actions/consider_unequipping_action.lua'))
   expect(stood_down(sd.status) and sd.cu_key == nil, '160: a changed ACE file stands it down: ' .. tostring(sd.status))
   -- installed at file load (2026-12-11): Citizen Equipment Manager wraps run in ACE's load scripts, after this file loads
   local CEM = 'citizen_equipment/lib/patches.lua'
   local function keep_worn(items, citizen)                           -- (a test model of its check: only pieces still worn)
      local out = {}
      local worn = citizen:get_component('stonehearth:equipment'):get_all_items()
      for _, item in ipairs(items) do
         for _, v in pairs(worn) do if v == item then out[#out + 1] = item end end
      end
      return out
   end
   local cem = unequip_case({}, { run = true, wrap_run = CEM, wrap_filter = keep_worn })
   expect(cem.status == nil and cem.wrapped.calls == 1 and cem.unequipped == 'cloak' and cem.backpack == 'cloak_iconic' and cem.placed == ''
          and cem.destroyed == '' and cem.still_on == 'outfit,sword' and cem.n.stored == 1,
          '160: with Citizen Equipment Manager\'s run wrapper: applied, its check runs first, then ours stores the cloak ('
          .. tostring(cem.status) .. ', wrapper calls ' .. cem.wrapped.calls .. ', ' .. cem.unequipped .. ' -> ' .. cem.backpack .. ')')
   expect(logs():find('Citizen Equipment Manager\'s check runs first', 1, true) ~= nil, '160: the on line says the mod\'s check runs first')
   local cem_t = unequip_case({}, { timer = true, run = true, wrap_run = CEM, wrap_filter = keep_worn })
   expect(cem_t.placed == '' and cem_t.destroyed == '' and cem_t.backpack == 'cloak_iconic', '160: with the mod, from the timer too: stored, nothing dropped')
   local other = unequip_case({}, { timer = true, run = true, wrap_run = 'some_mod/other_patch.lua' })
   expect(type(other.status) == 'string' and other.status:find('changed after this file loaded', 1, true) ~= nil and other.wrapped.calls == 1
          and other.placed == 'cloak' and other.destroyed == 'outfit' and other.backpack == '' and other.cu_key == nil,
          '160: an unknown run wrapper: not applied, ACE\'s methods run (the cloak dropped, the outfit destroyed): ' .. tostring(other.status))
   local nobf = unequip_case({}, { timer = true, run = true, no_bugfix = true })
   expect(type(nobf.status) == 'string' and nobf.status:find('not loaded', 1, true) ~= nil and not nobf.ready.start
          and nobf.placed == 'cloak' and nobf.destroyed == 'outfit', '160: backpack_to_storage not loaded: ACE\'s methods run: ' .. tostring(nobf.status))
   local other_late = unequip_case({}, { timer = true, run = true, other_late = true })
   expect(other_late.status == 'another mod is installed' and not other_late.ready.start and other_late.placed == 'cloak',
          '160: the other mod turns up after file load: stands down, ACE\'s methods run: ' .. tostring(other_late.status))
   local off_cem = unequip_case(off('unequip_to_storage'), { timer = true, run = true, wrap_run = CEM })
   expect(is_off(off_cem.status) and off_cem.placed == 'cloak' and off_cem.wrapped.calls == 1, '160: switch off: nothing at file load, the mod wraps ACE\'s run')
end

-- 161 ---------------------------------------------------------------------------------------------------------------------
local COLLECT = 'stonehearth_ace/ai/actions/fabrication/collect_building_material.lua'
local function collect_case(config, ace_src)
   world(config)
   W.modules[COLLECT] = load(A .. '/ai/actions/fabrication/collect_building_material.lua', COLLECT, ace_src)
   local status = apply_fix('builder_material_rerate')
   local CBM = W.modules[COLLECT]._base_action
   local r = { status = status, utility = {}, banked = 50 }
   local building = ent('house', { _comps = { ['stonehearth:build2:building'] = {
      currently_building = function() return true end,
      get_remaining_resource_cost = function() return { wood = 10 } end,
      get_banked_resource_count = function() return r.banked, 0 end,
      get_resource_delivery_entity = function() return 'delivery' end } } })
   local ai = { set_utility = function(_, u) r.utility[#r.utility + 1] = u end, set_think_output = function() r.ready = true end, clear_think_output = noop }
   local act = setmetatable({}, { __index = CBM })
   r.result = outcome(pcall(CBM.start_thinking, act, ai, ent('hauler'), { material = 'wood', building = building }))
   local function fire()
      for _, l in ipairs(W.listeners) do if l.alive and l.obj == building and l.ev == 'stonehearth:build2:costs_changed' then l.fn() end end
   end
   r.banked = 250
   fire()
   fire()                                                            -- nothing changed: no new utility
   r.utility = table.concat(r.utility, ',')
   r.n = stonehearth_expanded_ace._builder_material_rerate
   return r
end
do
   local ace = collect_case({ ['mods.stonehearth.stonehearth_expanded_builder_material_rerate'] = 0 })
   local on, dflt = collect_case({ ['mods.stonehearth.stonehearth_expanded_builder_material_rerate'] = 1 }), collect_case({})
   expect(is_off(ace.status) and on.status == nil and dflt.status == nil, '161: on by default (since 2026-12-05), 0 turns it off: ' ..
          tostring(ace.status) .. ' / ' .. tostring(on.status) .. ' / ' .. tostring(dflt.status))
   expect(ace.result == 'ok' and ace.ready and ace.utility == '1', '161: off (ACE): the first rating stays as the bank fills (' .. ace.utility .. ')')
   expect(on.result == 'ok' and on.ready and on.utility == '1,0' and on.n.rerated == 1, '161: on: re-rated once when the bank changed (' .. on.utility .. ')')
   expect(dflt.result == 'ok' and dflt.ready and dflt.utility == '1,0' and dflt.n.rerated == 1, '161: default: re-rated once when the bank changed (' .. dflt.utility .. ')')
   local sd = collect_case({ ['mods.stonehearth.stonehearth_expanded_builder_material_rerate'] = 1 }, shifted(A .. '/ai/actions/fabrication/collect_building_material.lua'))
   expect(stood_down(sd.status), '161: a changed ACE file stands it down: ' .. tostring(sd.status))
end

-- registration: every fix of this batch is in APPLY and ORDER (once the coordinator has registered the batch) -------------
do
   world({})
   local m = load_mod()
   local order_block = MOD_SRC:match('local ORDER = (%b{})') or ''
   local names = { 'building_demolish_exact_stacks', 'healer_clear_no_patient', 'maintain_auto_order_items',
                   'auto_queue_off_counts', 'pasture_type_old_animals',
                   'combat_rest_until_start', 'unequip_to_storage', 'builder_material_rerate' }
   local missing, registered, late = {}, 0, 0
   for _, name in ipairs(names) do
      if type(m._late_test[name]) == 'function' then late = late + 1 end
      local in_order = order_block:find("'" .. name .. "'", 1, true) ~= nil
      if in_order then registered = registered + 1 end
      if type(m._fixes[name]) ~= 'function' or m._fixes[name] ~= m._late_test[name] or not in_order then missing[#missing + 1] = name end
   end
   expect(late == #names, 'all 8 blocks registered in LATE_FIXES (' .. late .. ')')
   if registered == 0 and #missing == #names then
      print('SKIP: APPLY / ORDER: none of the 8 registered yet (the coordinator adds them)')
   else
      expect(#missing == 0, 'all in APPLY and ORDER (missing: ' .. table.concat(missing, ', ') .. ')')
   end
end

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

-- Offline test for stonehearth_expanded_ace PATCH 65-68 (AOC batch 3, server side) on the real Workshop ACE 0.9.6.21b
-- files, loaded under their real names so the span checks see ACE's code. Each case runs ACE's code (switch 0) and the
-- patched code (switch on) on the same mocks (all four on by default since 2026-11-22):
--  65 place_on_structure_recheck (on by default)  a support torn down / an item destroyed during the placement animation:
--             ACE raises after remove_carrying (the item has left the world); patched: the same abort as ACE's early
--             check (ghost destroyed) / an abort that keeps the ghost, nothing removed. A normal placement: the same
--             calls in both. Switch 0 turns it off; a changed ACE file stands it down.
--  66 storage_owner_change   an access node changes owner A -> B -> A: ACE leaves it registered with the old owner;
--             patched: it is only with the current owner, one live owner trace
--  67 storage_dead_entries   post_activate destroys a storage without access nodes: ACE keeps its save entries;
--             patched: removed, the kept storage untouched; destroy releases the pre_destroy listeners
--  68 swimming_target_skip   an archer (hunter role) near a fish in the water: ACE takes the fish as its target; patched:
--             no target (a fish on land and a wolf are scored as ACE does); also chained on PATCH 23's wrapper
-- Usage: luarun.exe <lua dll> ace_batch3_fixes_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = support | item | owner | dead | fish   (each removes one part of a fix): must FAIL
--   mutation = destroyspan   PATCH 67 reads US.destroy again (ACE's class library's wrapper): must FAIL
-- PATCH 67 also runs with UniversalStorage built by ACE's own class library (<ACE dir>/radiant/lib/unclasslib.lua, which
-- ACE puts in place of radiant's, so in game every class() class is built by it): there a class's own destroy sits at
-- __user_destroy and US.destroy answers with the library's wrapper (83-89, 284-295).
local K, A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
if MUTATION == 'support' then mutate('      if not (forms and forms:must_parent_to_terrain()) and not structure_there(options) then\n         n.structure_gone', '      if false then\n         n.structure_gone')
elseif MUTATION == 'item' then mutate('      if not (carrying:is_valid() and root_entity:is_valid() and radiant.entities.get_carrying(entity) == carrying) then', '      if false then')
elseif MUTATION == 'owner' then mutate('local old_storage = self._sv.player_storages[old_player_id]', 'local old_storage = self._sv.player_storages[entity:get_player_id()]')
elseif MUTATION == 'dead' then mutate('            sv.storages[id] = nil\n            for _, category', '            for _, category')
elseif MUTATION == 'fish' then mutate('      if target and target:is_valid() and swimming(target) then', '      if false then')
elseif MUTATION == 'destroyspan' then mutate("rawget(US, '__user_destroy') or US.destroy", 'US.destroy')
elseif MUTATION == 'nostanddown' then mutate("   if v and (compare_versions(v, '0.9.6.22') or -1) >= 0 then\n", "   if false then\n")
elseif MUTATION == 'alwaysstanddown' then mutate("   if v and (compare_versions(v, '0.9.6.22') or -1) >= 0 then\n", "   if v then\n")
elseif MUTATION then error('unknown mutation') end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) end end
-- ACE's own version (the extract's stonehearth_ace/version.json), served by radiant.resources.load_json: the double fix
-- 66 stands down on 0.9.6.22 (ACE fixed it itself); NO_VERSION = true serves none (unreadable: ours applies)
local ACE_VERSION = read(A .. '/version.json'):match('"version"%s*:%s*"([^"]+)"')
assert(ACE_VERSION, 'no version in ' .. A .. '/version.json')
local ACE22 = ACE_VERSION ~= nil and ACE_VERSION:match('^0%.9%.6%.22%a*$') ~= nil   -- 0.9.6.22 and its hotfixes (0.9.6.22b), as the mod's compare_versions
local NO_VERSION = false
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
local function mixin(into, from) for k, v in pairs(from) do if type(v) == 'function' then into[k] = v end end end

-- a tiny Point3: + - distance_to, equality by value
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
function P3:distance_to(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end
P3.zero = Point3(0, 0, 0)

local CONSTANTS = { combat = { NOT_WITHIN_LEASH_PENALTY_MULTIPLIER = 1, FOCUS_FIRE_MAX_MULTIPLIER = 2, MIN_MENACE_FOR_COMBAT = 0.01 },
                    universal_storage = { effect_sizes = { small = { effect_suffix = '_s', max_collision_size = 4 }, large = { effect_suffix = '_l' } } } }
local W
local function ent(name, extra)
   local e = extra or {}
   e._name = name
   e._id = e._id or (#W.made + 100)
   W.made[#W.made + 1] = e
   if e._valid == nil then e._valid = true end
   function e:get_id() return self._id end
   function e:is_valid() return self._valid end
   if not e.get_component then function e:get_component(n) return self._comps and self._comps[n] end end
   function e:get_uri() return self._uri or ('test:' .. self._name) end
   if not e.get_player_id then function e:get_player_id() return self._player or 'A' end end
   return e
end
local function world(config)
   W = { log = {}, listen = {}, modules = {}, made = {}, calls = {}, config = config or {} }
   _G.stonehearth_expanded_ace, _G.aoc = nil, nil
   _G.class = class
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = Point3, Region3 = function() return {} end, Cube3 = function() return {} end },
                   math = { get_default_rng = function() return { get_int = function(_, a) return a end, get_real = function(_, a) return a end } end },
                   sim = { alloc_region3 = function() return {} end } }
   local function call(s) W.calls[#W.calls + 1] = s end
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = nop_logger },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               is_a = function(v, cls) return getmetatable(v) == P3 end, get_config = function(_, d) return d end },
      get_realtime = function() return 0 end,
      gamestate = { now = function() return 0 end, set_timer = function() return { destroy = function() end } end },
      assert = function(c, m) if not c then error(m) end end,
      verify = function(c, m) if not c then error('verify: ' .. tostring(m)) end return c end,
      empty = function(t) return next(t) == nil end,
      on_game_loop_once = function() return { destroy = function() end } end,
      events = {
         listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = b and function() b(a) end or a } end return { destroy = function() end } end,
         listen_once = function(obj, ev, fn) local l = { obj = obj, ev = ev, fn = fn, alive = true }; W.once = W.once or {}; W.once[#W.once + 1] = l
                          return { destroy = function() l.alive = false end, _l = l } end,
         trigger = function(obj, ev) call('trigger ' .. ev) end,
         trigger_async = function(obj, ev) call('trigger_async ' .. ev) end,
      },
      effects = { run_effect = function(e, name) call('run_effect ' .. name) end },
      entities = {
         get_carrying = function(e) return W.carrying end,
         get_item_quality = function() return 1 end,
         get_world_location = function(e) return e and e:is_valid() and e._loc or nil end,
         get_world_grid_location = function(e) return e and e:is_valid() and e._loc or nil end,
         get_entity_data = function() return nil end,
         remove_carrying = function() call('remove_carrying'); W.carrying = nil end,
         exists_in_world = function() return false end,
         add_child = function(parent, child)
            if not parent:is_valid() then error('add_child: invalid parent') end
            if not child:is_valid() then error('add_child: invalid child') end
            call('add_child ' .. parent._name .. ' ' .. child._name)
         end,
         destroy_entity = function(e) call('destroy ' .. e._name); e._valid = false end,
         has_property = function() return false end,
         get_entity = function() return nil end,
         get_player_id = function(e) return e:get_player_id() end,
      },
      terrain = { get_entities_in_region = function() return {} end },
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.modules[p] end },
      resources = { load_json = function(p) if p == 'stonehearth_ace/version.json' and not NO_VERSION then return { version = ACE_VERSION } end end },
      create_controller = function() error('create_controller not expected') end,
   }
   _G.stonehearth = { constants = CONSTANTS, town = { get_town = function() return nil end }, ai = { reconsider_entity = function() end } }
   local REQ = { ['stonehearth.constants'] = CONSTANTS, ['stonehearth.lib.entity_forms.entity_forms_lib'] = { get_in_world_form = function(e) return e end } }
   _G.require = function(name) local m = REQ[name]; if m == nil then error('unexpected require ' .. tostring(name)) end return m end
end
local function load(path, name, src) return assert(loadstring(src or read(path), '@' .. name))() end
local function load_mod()
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   return stonehearth_expanded_ace._fixes
end
local function logs() return table.concat(W.log, ' / ') end

-- 65 ----------------------------------------------------------------------------------------------------------------------
local PLACE = 'stonehearth_ace/monkey_patches/ace_place_carrying_on_structure_adjacent_action.lua'
local function place_case(config, what, ace_src, terrain)
   world(config)
   local POS = load(K .. '/ai/actions/place_carrying_on_structure_adjacent_action.lua', 'stonehearth/ai/actions/place_carrying_on_structure_adjacent_action.lua')
   mixin(POS, load(A .. '/monkey_patches/ace_place_carrying_on_structure_adjacent_action.lua', PLACE, ace_src))
   W.modules['stonehearth.ai.actions.place_carrying_on_structure_adjacent_action'] = POS
   local status = load_mod().place_on_structure_recheck()
   local wall = ent('wall', { _loc = Point3(10, 1, 10) })
   local root = ent('chair')
   root.get = function() return nil end
   root._comps = { mob = nil }
   if terrain then                                                -- an item that must sit on the terrain (ACE parents it to the root)
      root._comps['stonehearth:entity_forms'] = { must_parent_to_terrain = function() return true end }
      radiant._root_entity = ent('world_root', { _loc = Point3(0, 0, 0) })
   end
   root.add_component = function(self, n)
      local m = {}
      function m:move_to_grid_aligned(p) W.calls[#W.calls + 1] = 'move ' .. tostring(p); return self end
      function m:turn_to(r) return self end
      function m:set_ignore_gravity() return self end
      return m
   end
   local iconic = ent('chair_iconic', { _comps = { ['stonehearth:iconic_form'] = { get_root_entity = function() return root end } } })
   W.carrying = iconic
   local options = { location = Point3(12, 2, 11), structure = wall, rotation = 90 }
   local ghost = ent('ghost', { _comps = { ['stonehearth:ghost_form'] = {
      get_placement_info = function() return options end, can_iconic_be_used = function() return true end, get_requested_quality = function() return nil end } } })
   local ai = {
      execute = function(self, name)
         W.calls[#W.calls + 1] = 'execute ' .. name
         if name == 'stonehearth:run_effect' then
            if what == 'support' then wall._valid = false end
            if what == 'item' then iconic._valid = false; root._valid = false end
         end
      end,
      abort = function(self, msg) error({ abort = msg }) end,
      unprotect_argument = function() W.calls[#W.calls + 1] = 'unprotect' end,
   }
   local ok, err = pcall(POS.run, POS, ai, ent('worker'), { ghost = ghost })
   local result = ok and 'ok' or (type(err) == 'table' and ('abort: ' .. err.abort) or ('error: ' .. tostring(err)))
   return { status = status, result = result, calls = table.concat(W.calls, ','), ghost = ghost:is_valid(), log = logs() }
end
local ace_n, fix_n = place_case({ ['mods.stonehearth.stonehearth_expanded_place_on_structure_recheck'] = 0 }, nil), place_case({}, nil)
expect(ace_n.status and ace_n.status:find('off', 1, true), '65: switch 0 turns it off: ' .. tostring(ace_n.status))
expect(fix_n.status == nil and fix_n.log:find('place_on_structure_recheck: on', 1, true), '65: on by default: ' .. tostring(fix_n.status))
expect(ace_n.result == 'ok' and fix_n.result == 'ok' and ace_n.calls == fix_n.calls, '65: a normal placement: the same calls\n   ACE: ' .. ace_n.calls .. '\n   fix: ' .. fix_n.calls)
expect(fix_n.calls:find('add_child wall chair', 1, true) and fix_n.calls:find('destroy ghost', 1, true), '65: placed and ghost destroyed: ' .. fix_n.calls)
local ace_s, fix_s = place_case({ ['mods.stonehearth.stonehearth_expanded_place_on_structure_recheck'] = 0 }, 'support'), place_case({}, 'support')
expect(ace_s.result:find('^error') and ace_s.calls:find('remove_carrying', 1, true), '65: ACE: the support gone during the animation raises after remove_carrying: ' .. ace_s.result .. ' | ' .. ace_s.calls)
expect(fix_s.result == 'abort: supporting structure no longer exists' and not fix_s.calls:find('remove_carrying', 1, true) and not fix_s.ghost,
       '65: fixed: aborted as ACE\'s early check, ghost destroyed, item not removed: ' .. fix_s.result .. ' | ' .. fix_s.calls)
local ace_i, fix_i = place_case({ ['mods.stonehearth.stonehearth_expanded_place_on_structure_recheck'] = 0 }, 'item'), place_case({}, 'item')
expect(ace_i.result:find('^error'), '65: ACE: the item gone during the animation raises: ' .. ace_i.result)
expect(fix_i.result == 'abort: carried item gone during the placement animation' and fix_i.ghost and not fix_i.calls:find('remove_carrying', 1, true),
       '65: fixed: aborted, ghost kept: ' .. fix_i.result .. ' | ' .. fix_i.calls)
-- an item that must sit on the terrain: a support gone during the animation is no error in ACE (it parents the item to
-- the root entity), so the re-check leaves it alone (pre-beta review #1)
local ace_t, fix_t = place_case({ ['mods.stonehearth.stonehearth_expanded_place_on_structure_recheck'] = 0 }, 'support', nil, true), place_case({}, 'support', nil, true)
expect(ace_t.result == 'ok' and ace_t.calls:find('add_child world_root chair', 1, true), '65: ACE places a terrain item on the root even with the support gone: ' .. ace_t.result .. ' | ' .. ace_t.calls)
expect(fix_t.result == 'ok' and fix_t.calls == ace_t.calls, '65: fixed: the same for a terrain item (no abort)\n   ACE: ' .. ace_t.calls .. '\n   fix: ' .. fix_t.result .. ' | ' .. fix_t.calls)
radiant._root_entity = nil
local changed = read(A .. '/monkey_patches/ace_place_carrying_on_structure_adjacent_action.lua'):gsub('local AcePlaceItemOnStructureAdjacent = radiant.class%(%)\n', '%0\n', 1)
local sd = place_case({}, nil, changed)
expect(sd.status and sd.status:find('is not the ACE 0.9.6.21b one', 1, true), '65: a changed ACE file stands it down: ' .. tostring(sd.status))

-- 66 ----------------------------------------------------------------------------------------------------------------------
local USS_FILE = 'stonehearth_ace/services/server/universal_storage/universal_storage_service.lua'
local function owner_case(on)   -- on: true = 1, false = 0, nil = unset (on by default since 2026-11-22)
   world(on == nil and {} or { ['mods.stonehearth.stonehearth_expanded_storage_owner_change'] = on and 1 or 0 })
   local USS = load(A .. '/services/server/universal_storage/universal_storage_service.lua', USS_FILE)
   W.modules['stonehearth_ace.services.server.universal_storage.universal_storage_service'] = USS
   local status = load_mod().storage_owner_change()
   local function controller(p)
      local c = { player = p, nodes = {} }
      function c:register_storage(e) self.nodes[e:get_id()] = true; return 'storage_' .. p end
      function c:unregister_storage(e) self.nodes[e:get_id()] = nil end
      return c
   end
   local svc = setmetatable({ _sv = { player_storages = { A = controller('A'), B = controller('B') }, new_group_id = 1 }, _player_traces = {} }, { __index = USS })
   local traces = {}
   local group = 3
   local node = ent('node', { _player = 'A' })
   node._comps = { ['stonehearth_ace:universal_storage'] = { get_category = function() return nil end, get_group_id = function() return group end,
                                                            set_group_id = function(_, g) group = g end } }
   node.trace_player_id = function()
      local t = { alive = true }
      function t:on_changed(fn) self.fn = fn; return self end
      function t:destroy() self.alive = false end
      traces[#traces + 1] = t
      return t
   end
   svc:register_storage(node)
   local function live() local n, last = 0, nil; for _, t in ipairs(traces) do if t.alive then n = n + 1; last = t end end; return n, last end
   local function where() local r = {}; for _, p in ipairs({ 'A', 'B' }) do if svc._sv.player_storages[p].nodes[node:get_id()] then r[#r + 1] = p end end; return table.concat(r, ',') end
   local r = { status = status, start = where(), log = logs() }
   node._player = 'B'; select(2, live()).fn('B')
   r.to_b, r.traces_b = where(), live()
   node._player = 'A'; select(2, live()).fn('A')
   r.to_a, r.traces_a = where(), live()
   r.group = group
   return r
end
local ace_o, fix_o, def_o = owner_case(false), owner_case(true), owner_case(nil)
NO_VERSION = true
local nov_o = owner_case(true)   -- ACE's version not readable: ours applies on every version (on 0.9.6.22 a double fix)
NO_VERSION = false
local STOOD = 'stands down: ACE 0.9.6.22 fixed it (ACE version ' .. ACE_VERSION .. ')'
expect(ace_o.status and ace_o.status:find('off', 1, true), '66: switch 0 turns it off: ' .. tostring(ace_o.status))
local function fixed_result(o, what)
   expect(o.start == 'A' and o.to_b == 'B' and o.to_a == 'A' and o.traces_b == 1 and o.traces_a == 1 and o.group == nil,
          '66: ' .. what .. ': only with the current owner, one owner trace (' .. o.to_b .. ' / ' .. o.to_a .. ' / ' .. o.traces_b .. ' ' .. o.traces_a .. ')')
end
if ace_o.to_b == 'B' then   -- ACE 0.9.6.22 unregisters under the old owner itself: ours stands down there
   expect(ACE22, '66: ACE moves the node to the new owner itself only in 0.9.6.22 (extract ' .. ACE_VERSION .. ')')
   expect(ace_o.start == 'A', '66: ACE 0.9.6.22 moves the node to the new owner itself (' .. ace_o.to_b .. ')')
   expect(fix_o.status == STOOD and def_o.status == STOOD, '66: ACE 0.9.6.22: ours stands down (on and by default): ' .. tostring(fix_o.status) .. ' / ' .. tostring(def_o.status))
   fixed_result(fix_o, 'ACE 0.9.6.22 alone')
   expect(nov_o.status == nil and nov_o.log:find('storage_owner_change: on', 1, true), '66: ACE 0.9.6.22, version unreadable: ours applies: ' .. tostring(nov_o.status))
   fixed_result(nov_o, 'ACE 0.9.6.22 + ours (version unreadable)')
else
   expect(not ACE22, '66: ACE 0.9.6.22 moves the node itself')
   expect(fix_o.status == nil and def_o.status == nil and def_o.log:find('storage_owner_change: on', 1, true), '66: on, and on by default: ' .. tostring(fix_o.status) .. ' / ' .. tostring(def_o.status))
   expect(ace_o.start == 'A' and ace_o.to_b == 'A,B', '66: ACE: after A -> B the node is with both owners (' .. ace_o.to_b .. ')')
   fixed_result(fix_o, 'fixed')
   fixed_result(nov_o, 'fixed (version unreadable)')
end
expect(ace_o.traces_b == 1 and ace_o.group == nil, '66: ACE: the group cleared and one trace')

-- 67 ----------------------------------------------------------------------------------------------------------------------
local US_FILE = 'stonehearth_ace/services/server/universal_storage/universal_storage.lua'
local function dead_case(on, ace_cls)   -- on: true = 1, false = 0, nil = unset (on by default since 2026-11-22)
   world(on == nil and {} or { ['mods.stonehearth.stonehearth_expanded_storage_dead_entries'] = on and 1 or 0 })
   _G.class = ace_cls and ACE_CLASS or class                          -- ace_cls: built by ACE's class library, as in game
   local US = load(A .. '/services/server/universal_storage/universal_storage.lua', US_FILE)
   _G.class = class
   W.modules['stonehearth_ace.services.server.universal_storage.universal_storage'] = US
   local wrapped = rawget(US, 'destroy') == nil and debug.getinfo(US.destroy, 'S').source:find('unclasslib', 1, true) ~= nil
   local status = load_mod().storage_dead_entries()
   local lonely = ent('lonely_storage', { _id = 11 })
   local kept = ent('kept_storage', { _id = 12 })
   local marks = 0
   local us = setmetatable({ _sv = { player_id = 'A', storages = { [11] = lonely, [12] = kept }, categories = { default = { [0] = 11, [1] = 12 } } },
                             __saved_variables = { mark_changed = function() marks = marks + 1 end },
                             _access_nodes_by_storage = { [12] = { [7] = { entity = ent('node7') } } }, _access_nodes = {}, _storage_destroyed_listeners = {},
                             _queued_items = {}, _queued_destination_storage = {} }, { __index = US })
   us:post_activate()
   local r = { status = status, lonely = lonely:is_valid(), s11 = us._sv.storages[11] ~= nil, c0 = us._sv.categories.default[0], s12 = us._sv.storages[12] == kept,
               c1 = us._sv.categories.default[1], marks = marks, wrapped = wrapped, ace_destroy = 0 }
   local l = W.once and W.once[1]
   r.listener_before = l and l.alive
   us._destroy_inventory_loaded_listener = function() r.ace_destroy = r.ace_destroy + 1 end   -- called by ACE's destroy (77-81)
   us:destroy()
   r.listener_after = l and l.alive
   return r
end
local ace_d, fix_d = dead_case(false), dead_case(true)
expect(ace_d.ace_destroy == 1 and fix_d.ace_destroy == 1, '67: ACE\'s destroy runs once (off ' .. ace_d.ace_destroy .. ', on ' .. fix_d.ace_destroy .. ')')
-- the same with ACE's class library (as in game)
local ace_dc, fix_dc = dead_case(false, true), dead_case(true, true)
expect(ace_dc.wrapped and fix_dc.wrapped, '67 (ACE class library): the emulation has the wrapper at destroy')
expect(fix_dc.status == nil, '67 (ACE class library): applied: ' .. tostring(fix_dc.status))
expect(not ace_dc.lonely and ace_dc.s11 and ace_dc.c0 == 11 and ace_dc.listener_after and ace_dc.ace_destroy == 1, '67 (ACE class library): ACE as above')
expect(not fix_dc.lonely and not fix_dc.s11 and fix_dc.c0 == nil and fix_dc.s12 and fix_dc.c1 == 12 and fix_dc.listener_before
       and not fix_dc.listener_after and fix_dc.ace_destroy == 1,
       '67 (ACE class library): fixed as above, listener released, ACE\'s destroy ran once (' .. fix_dc.ace_destroy .. ')')
expect(ace_d.status and ace_d.status:find('off', 1, true) and fix_d.status == nil, '67: switch 0 turns it off: ' .. tostring(ace_d.status) .. ' / ' .. tostring(fix_d.status))
local def_d = dead_case(nil)
expect(def_d.status == nil, '67: on by default: ' .. tostring(def_d.status))
expect(not ace_d.lonely and ace_d.s11 and ace_d.c0 == 11 and ace_d.listener_after, '67: ACE: the destroyed storage stays in the save, the listener stays')
expect(not fix_d.lonely and not fix_d.s11 and fix_d.c0 == nil and fix_d.marks >= 1, '67: fixed: the destroyed storage\'s entries removed')
expect(fix_d.s12 and fix_d.c1 == 12 and fix_d.listener_before and not fix_d.listener_after, '67: fixed: the kept storage untouched, its listener released at destroy')

-- 68 ----------------------------------------------------------------------------------------------------------------------
local FTO_FILE = 'stonehearth_ace/ai/observers/find_target_observer.lua'
local function target_case(config, with23)
   world(config)
   local FTO = load(A .. '/ai/observers/find_target_observer.lua', FTO_FILE)
   W.modules['stonehearth:observers:find_target'] = FTO
   local fixes = load_mod()
   local s23 = 'not asked'
   if with23 then s23 = fixes.stale_target_drop_ace() end   -- (nil = applied)
   local status = fixes.swimming_target_skip()
   local archer = ent('archer', { _loc = Point3(0, 1, 0) })
   archer._comps = { ['stonehearth:job'] = { has_role = function(_, r) return r == 'hunter' end } }
   local function mob(loc) return { get_world_grid_location = function() return loc end } end
   local function fish(name, wet, loc)
      return ent(name, { _comps = { mob = mob(loc), ['stonehearth_ace:aquatic_object'] = { _sv = { in_the_water = wet }, _swimming_object = { minimum_depth = 2 } } } })
   end
   local results = {}
   for _, set in ipairs({ { 'fish_in_lake' }, { 'fish_on_land' }, { 'fish_in_lake', 'wolf' } }) do
      local targets = {}
      for _, name in ipairs(set) do
         if name == 'wolf' then targets[#targets + 1] = ent('wolf', { _comps = { mob = mob(Point3(6, 1, 0)) } })
         else targets[#targets + 1] = fish(name, name == 'fish_in_lake', Point3(4, 0, 3)) end
      end
      local aggro = { fish_in_lake = 0.001, fish_on_land = 0.001, wolf = 1 }
      local obs = setmetatable({ _entity = archer, _sight_sensor = { contains_contents = function() return true end },
                                 _combat_state = { get_primary_target = function() return nil end, get_leash_data = function() return nil end },
                                 _is_npc = false, _scored_targets = {}, _highest_score = 0,
                                 _aggro_table = { get_value = function(_, t) return aggro[t._name] end } }, { __index = FTO })
      for _, t in ipairs(targets) do obs:_update_target_score(t:get_id(), t) end
      obs:_update_highest_scored_target()
      results[#results + 1] = obs._highest_scored_target and obs._highest_scored_target._name or 'none'
   end
   return { status = status, s23 = s23, picks = table.concat(results, ',') }
end
local ace_t, fix_t = target_case({ ['mods.stonehearth.stonehearth_expanded_swimming_target_skip'] = 0 }), target_case({ ['mods.stonehearth.stonehearth_expanded_swimming_target_skip'] = 1 })
expect(ace_t.status and ace_t.status:find('off', 1, true) and fix_t.status == nil, '68: switch 0 turns it off: ' .. tostring(ace_t.status) .. ' / ' .. tostring(fix_t.status))
local def_t = target_case({})
expect(def_t.status == nil and def_t.picks == fix_t.picks, '68: on by default: ' .. tostring(def_t.status) .. ' (' .. def_t.picks .. ')')
expect(ace_t.picks == 'fish_in_lake,fish_on_land,wolf', '68: ACE: the archer takes the fish in the lake (' .. ace_t.picks .. ')')
expect(fix_t.picks == 'none,fish_on_land,wolf', '68: fixed: no fish in the water, the rest as ACE (' .. fix_t.picks .. ')')
local chain = target_case({ ['mods.stonehearth.stonehearth_expanded_swimming_target_skip'] = 1, ['mods.stonehearth.stonehearth_expanded_stale_target_drop_ace'] = 1 }, true)
expect(chain.s23 == nil and chain.status == nil and chain.picks == 'none,fish_on_land,wolf', '68: on top of PATCH 23: ' .. tostring(chain.s23) .. ' / ' .. tostring(chain.status) .. ' / ' .. chain.picks)

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

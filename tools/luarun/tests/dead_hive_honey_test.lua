-- Offline test for stonehearth_expanded_ace dead_hive_extra_honey (PATCH 299, the twin, on by default, gameplay: loot;
-- our notes, branch other-gp-stock). Loads ACE's REAL entities/critters/beehive_dead/beehive_dead.json
-- (as the engine's cached JSON) and ACE's REAL monkey_patches/ace_resource_node_component.lua (under its real name, so the
-- span check sees ACE's code) and harvests a dead hive through ACE's _place_spawned_items:
--  A. switch 0: the extra honey (additional_items, 0-1) is never rolled, only the one resource; default: the harvest rolls
--     the dead hive's additional_items as its loot table (the extra honey) and still gives the one resource
--  B. the data already has a resource_loot_table: the other mod's fix (the same table, the other mod installed) -> one fix, logged; another
--     table (ACE changed the file) -> left as it is; no additional_items entries -> left as it is
--  C. a changed ACE resource node file: NOT applied; the other mod's fix replica of _place_spawned_items in the slot (a stand-in of
--     our own in a chunk named like the other mod's file, a fix of another bug): applied (data only, the slot is not taken)
-- Usage: luarun.exe <lua dll> dead_hive_honey_test.lua <ACE stonehearth_ace dir> <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = hive_set | hive_keep_changed | hive_span  (each must FAIL)
local ACE, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local print = print
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local HIVE_SRC = read(ACE .. '/entities/critters/beehive_dead/beehive_dead.json')
local RN_FILE = 'stonehearth_ace/monkey_patches/ace_resource_node_component.lua'
local RN_SRC = read(ACE .. '/monkey_patches/ace_resource_node_component.lua')
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, true), 'mutation is not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   hive_set = { '   node.resource_loot_table = extra\n', '   local _ = extra\n' },
   hive_keep_changed = { '   if node.resource_loot_table ~= nil then\n      if rawequal(node.resource_loot_table, extra)', '   if node.resource_loot_table == false then\n      if rawequal(node.resource_loot_table, extra)' },
   hive_span = { "if not (same_span(place, RESOURCE_NODE_ACE_FILE, 222, 256, 222, 259) or twin_holds(place, 'v579_autoharvest.lua')) then", 'if false then' },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   mutate(m[1], m[2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

-- a small JSON reader for ACE's data file (objects, arrays, strings, numbers, true / false / null)
local function json_decode(s)
   local pos = 1
   local function ws() pos = s:find('[^ \t\r\n]', pos) or #s + 1 end
   local function str()
      local out, i = {}, pos + 1
      while true do
         local c = s:sub(i, i)
         assert(c ~= '', 'json: open string')
         if c == '"' then pos = i + 1; return table.concat(out) end
         if c == '\\' then out[#out + 1] = s:sub(i + 1, i + 1); i = i + 2
         else out[#out + 1] = c; i = i + 1 end
      end
   end
   local value
   value = function()
      ws()
      local c = s:sub(pos, pos)
      if c == '{' or c == '[' then
         local t, obj = {}, c == '{'
         pos = pos + 1
         ws()
         if s:sub(pos, pos) == (obj and '}' or ']') then pos = pos + 1; return t end
         while true do
            if obj then
               ws()
               local k = str()
               ws()
               assert(s:sub(pos, pos) == ':', 'json: : expected at ' .. pos)
               pos = pos + 1
               t[k] = value()
            else
               t[#t + 1] = value()
            end
            ws()
            local d = s:sub(pos, pos)
            pos = pos + 1
            if d == (obj and '}' or ']') then return t end
            assert(d == ',', 'json: , expected at ' .. pos)
         end
      elseif c == '"' then
         return str()
      elseif s:find('^true', pos) then pos = pos + 4; return true
      elseif s:find('^false', pos) then pos = pos + 5; return false
      elseif s:find('^null', pos) then pos = pos + 4; return nil
      end
      local num = assert(s:match('^-?[%d%.eE+-]+', pos), 'json: value expected at ' .. pos)
      pos = pos + #num
      return tonumber(num)
   end
   return value()
end

local fails, passes = 0, 0
local function expect(c, m) if c then passes = passes + 1 else fails = fails + 1; print('FAIL: ' .. m) end end
local function class() local c = {}; c.__index = c; return c end
local nolog = setmetatable({}, { __index = function() return function(self) return self end end })
local PH = setmetatable({}, { __index = function(t) return t end, __call = function(t) return t end })
local HIVE = 'stonehearth_ace:beehive:dead'

local W
-- opts: config, other mod (installed), rn_src (the ACE file's text), other_place (a file of the other mod name: a stand-in in the slot),
-- data (a function changing the cached JSON first)
local function world(opts)
   opts = opts or {}
   W = { log = {}, config = opts.config or {}, loot = {}, outputs = {} }
   W.cache = { [HIVE] = json_decode(HIVE_SRC) }
   if opts.data then opts.data(W.cache[HIVE].components['stonehearth:resource_node']) end
   _G.class = class
   _G._radiant = { om = { Entity = {} } }
   _G.stonehearth = { ai = { BACK = function() return PH end, CALL = function() return PH end, ENTITY = PH, ARGS = PH, PREV = PH,
                             create_compound_action = function(_, cls) local o = { _base_action = cls }; function o:execute() return self end; return o end },
                      personality = {} }
   local LootTable = function(json, quality)
      W.loot[#W.loot + 1] = json
      return { roll_loot = function() return { ['stonehearth_ace:food:honey:wild'] = { [quality] = 1 } } end }
   end
   local RN = {}                                   -- the resource node class, ACE's monkey patch on it
   _G.require = function(p)
      if p == 'stonehearth.lib.loot_table.loot_table' then return LootTable end
      if p == 'stonehearth.components.resource_node.resource_node_component' then return RN end
      return {}
   end
   local Ace = assert(loadstring((opts.rn_src or RN_SRC), '@' .. RN_FILE))()
   for k, v in pairs(Ace) do if type(v) == 'function' then RN[k] = v end end
   if opts.other_place then
      local make = assert(loadstring('local inner = ...\nreturn function(...) return inner(...) end', '@aoc/patches/' .. opts.other_place))
      RN._place_spawned_items = make(RN._place_spawned_items)
   end
   W.RN = RN
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_ace = nil
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(cat, _, m) if cat == 'stonehearth_expanded_ace' then W.log[#W.log + 1] = m end end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                    return { destroy = function() end } end },
      resources = { load_json = function(uri) return W.cache[uri] end },
      mods = { require = function(p) if p == 'stonehearth.components.resource_node.resource_node_component' then return RN end return nil end,
               load_script = function() return nil end },
      entities = {
         get_json = function(comp) return W.cache[comp._uri].components['stonehearth:resource_node'] end,
         get_item_quality = function() return 1 end,
         output_items = function(uris) W.outputs[#W.outputs + 1] = uris; return uris end,
         get_successfully_output_items = function(uris) local r = {}; for uri in pairs(uris) do r[#r + 1] = uri end; return r end,
      },
   }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
-- one harvest of a dead hive through the class's _place_spawned_items
local function harvest()
   W.loot, W.outputs = {}, {}
   local node = setmetatable({ _uri = HIVE, _entity = {} }, { __index = W.RN })
   node:_place_spawned_items({}, {}, 'player_1', false)
   local extra = W.loot[1] and W.loot[1].entries and W.loot[1].entries.extra_honey
   return { rolled = #W.loot, extra = extra ~= nil and extra.num_rolls.max == 1, outputs = #W.outputs }
end
local OFF = { ['mods.stonehearth.stonehearth_expanded_dead_hive_extra_honey'] = 0 }

-- A
world({ config = OFF })
local s = harvest()
expect(has('dead_hive_extra_honey: NOT applied (off'), 'A: switch 0: off')
expect(s.rolled == 0 and s.outputs == 1, 'A off (ACE as it is): the extra honey is never rolled, only the one honey')
world()
local f = harvest()
expect(has('dead_hive_extra_honey: on (') and has('dead_hive_extra_honey: applied'), 'A: applied by default, load line')
expect(f.rolled == 1 and f.extra and f.outputs == 2, 'A fixed: the harvest rolls the extra honey (0-1) and gives the one honey')
expect(rawequal(stonehearth_expanded_ace._dead_hive_node, W.cache[HIVE].components['stonehearth:resource_node']), 'A: the cached JSON every harvest reads is the one changed')

-- B
world({ other_mod = true, data = function(node) node.resource_loot_table = node.additional_items end })
expect(has('); another mod\'s fix (v531_deadhive.lua) set the same table first: one fix, the same data')
       and not has('dead_hive_extra_honey: NOT applied') and harvest().rolled == 1,
       'B: the other mod\'s fix already set it: reported on (D.0 2026-12-12), one fix, the honey is rolled once per harvest')
local other = { entries = {} }
world({ data = function(node) node.resource_loot_table = other end })
expect(has('already has a resource_loot_table (ACE changed it): left as it is') and W.cache[HIVE].components['stonehearth:resource_node'].resource_loot_table == other,
       'B: ACE gave the dead hive a loot table of its own: left as it is')
world({ data = function(node) node.additional_items = nil end })
expect(has('has no additional_items entries (ACE changed it): left as it is') and W.cache[HIVE].components['stonehearth:resource_node'].resource_loot_table == nil,
       'B: no additional_items: left as it is')

-- C
world({ rn_src = '\n' .. RN_SRC })
expect(has('dead_hive_extra_honey: NOT applied (ResourceNodeComponent:_place_spawned_items is not ACE') and W.cache[HIVE].components['stonehearth:resource_node'].resource_loot_table == nil,
       'C: a changed ACE resource node file: NOT applied, data untouched')
world({ other_mod = true, other_place = 'v579_autoharvest.lua' })
local c = harvest()
expect(has('dead_hive_extra_honey: applied') and c.rolled == 1 and c.extra, 'C: the other mod\'s fix replica (another bug) in the slot: applied, the slot is not taken')
world({ other_mod = true, other_place = 'v1999_other.lua' })
expect(has('dead_hive_extra_honey: NOT applied (ResourceNodeComponent:_place_spawned_items is not ACE'), 'C: another function of the other mod in the slot: NOT applied')

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAILED') os.exit(1) else print('PASS') end

-- Offline test for stonehearth_expanded_bugfix combat_shuffle_level (D6 the twin), combat_keep_backpack (D6 the twin) and
-- panic_second_threat (D7 the twin); all on by default. Loads the real stock 1.1.0.949 files under their real names (and ACE's
-- mixins of the shuffle and idle-drop actions, as the game has them under ACE), then stonehearth_expanded_bugfix:
--  A. shuffle: a spot 2+ blocks up or down is not used, the next direction is tried; level / 1-block spots unchanged
--  B. backpack: with a live primary target the drop action only drops the carried item and the idle drop does not offer
--     itself for a backpack alone; without a target (or carrying) stock's calls
--  C. panic: a newer valid threat stays at the end of a flight; same threat, gone threat or no remembered flight: cleared
--  D. on by default; set false: none applied; spans moved: not applied
-- Usage: luarun.exe <lua dll> combat_panic_fixes_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation = height2   allow 2 blocks: must FAIL;  keepall   keep any threat (also the same one): must FAIL
local K, A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILES = {
   shuffle = 'ai/actions/combat/combat_idle_shuffle_action.lua',
   drop = 'ai/actions/drop_backpack_contents_on_ground_action.lua',
   idle = 'ai/actions/drop_carrying_when_idle_action.lua',
   watch = 'ai/actions/combat/panic_watcher_action.lua',
   stop = 'ai/actions/combat/stop_panicking_action.lua',
}
local SRC = {}
for k, p in pairs(FILES) do SRC[k] = read(K .. '/' .. p) end
local ACE_SHUFFLE = read(A .. '/monkey_patches/ace_combat_idle_shuffle_action.lua')
local ACE_IDLE = read(A .. '/monkey_patches/ace_drop_carrying_when_idle_action.lua')
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply')
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
if MUTATION == 'height2' then mutate('math.abs(dest.y - here.y) > 1', 'math.abs(dest.y - here.y) > 2')
elseif MUTATION == 'keepall' then mutate('now:is_valid() and now:get_id() ~= began', 'now:is_valid()')
elseif MUTATION then error('unknown mutation') end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

-- a small 3-vector with the operators the shuffle uses
local V = {}
V.__index = V
local function vec(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end
V.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
V.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
V.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
function V:scale(s) self.x, self.y, self.z = self.x * s, self.y * s, self.z * s end
function V:length_squared() return self.x * self.x + self.y * self.y + self.z * self.z end
function V:normalize() local l = math.sqrt(self:length_squared()); self.x, self.y, self.z = self.x / l, self.y / l, self.z / l end

local W
local function rec(s) W.calls[#W.calls + 1] = s end
local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {}, config = opts.config or {}, classes = {} }
   _G.stonehearth_expanded_bugfix, _G.aoc = nil, opts.other_mod
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = vec, Cube3 = function(a, b) return { a, b } end },
                   math = { get_default_rng = function() return { get_int = function(_, lo, hi) return lo end } end } }
   _G.radiant = {
      class = function() local c = {}; c.__index = c; return c end,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end,
              create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      get_realtime = function() return 0 end,
      events = { listen = function(obj, ev, a, b)
                    if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end },
      math = { rotate_about_y_axis = function(d, angle) return vec(d.x, d.y, d.z + angle / 1000) end,
               random_xz_unit_vector = function() return vec(1, 0, 0) end },
      terrain = { get_standable_point = function(e, p) local y = table.remove(W.heights, 1); return y and vec(0, y, 0) or nil end,
                  get_entities_in_cube = function() return {} end },
      entities = { get_entity_data = function() return nil end, has_property = function() return false end },
      mods = { require = function(p) return W.classes[p] end },
   }
   _G.stonehearth = { combat = {
      get_primary_target = function(_, e) return e._target end,
      get_panicking_from = function(_, e) return W.panicking end,
      set_panicking_from = function(_, e, t) W.panicking = t; rec('set_panicking_from ' .. (t and t._name or 'nil')) end,
      get_main_weapon = function() return nil end,
   } }
   local function load(key, mod_name, mixin)
      local C = assert(loadstring(opts.src and opts.src[key] or SRC[key], '@stonehearth/' .. FILES[key]))()
      if mixin then
         local M = assert(loadstring(mixin, '@stonehearth_ace/monkey_patches/' .. key .. '.lua'))()
         for k, v in pairs(M) do if type(v) == 'function' then C[k] = v end end
      end
      W.classes[mod_name] = C
      return C
   end
   W.CIS = load('shuffle', 'stonehearth.ai.actions.combat.combat_idle_shuffle_action', ACE_SHUFFLE)
   W.DBC = load('drop', 'stonehearth.ai.actions.drop_backpack_contents_on_ground_action')
   W.DCI = load('idle', 'stonehearth.ai.actions.drop_carrying_when_idle_action', ACE_IDLE)
   W.PW = load('watch', 'stonehearth.ai.actions.combat.panic_watcher_action')
   W.SP = load('stop', 'stonehearth.ai.actions.combat.stop_panicking_action')
   W.stock = { calc = W.CIS._calculate_destination, run = W.DBC.run, think = W.DCI.start_thinking,
               set = W.PW._set_panicking, stop = W.SP.run }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local ON = { ['mods.stonehearth_expanded_bugfix.combat_shuffle_level'] = true, ['mods.stonehearth_expanded_bugfix.combat_keep_backpack'] = true,
             ['mods.stonehearth_expanded_bugfix.panic_second_threat'] = true }
local OFF = { ['mods.stonehearth_expanded_bugfix.combat_shuffle_level'] = false, ['mods.stonehearth_expanded_bugfix.combat_keep_backpack'] = false,
              ['mods.stonehearth_expanded_bugfix.panic_second_threat'] = false }

local function fighter(y, target, items)
   local e = { _name = 'soldier', _target = target, _items = items or 0 }
   local mob = { get_world_grid_location = function() return vec(0, y, 0) end, get_world_location = function() return vec(0, y, 0) end }
   local storage = { is_empty = function() return e._items == 0 end }
   function e:get_component(n) if n == 'mob' then return mob elseif n == 'stonehearth:storage' then return storage end end
   function e:add_component(n) return self:get_component(n) end
   function e:get_id() return 7 end
   return e
end
local function live(name) return { _name = name, is_valid = function() return true end, get_id = function() return #name end } end
local function dead(name) return { _name = name, is_valid = function() return false end, get_id = function() return 99 end } end
local function ai(e)
   return { CURRENT = {}, set_think_output = function() rec('set_think_output') end,
            execute = function(_, name)
               rec(name)
               if name == 'stonehearth:pickup_item_type_from_backpack' then e._items = e._items - 1 end
            end }
end

-- A. shuffle
world({ config = ON })
expect(has('combat_shuffle_level: applied'), 'A: applied (with ACE mixin)')
local self_ = setmetatable({}, W.CIS)
for _, case in ipairs({ { 10, true }, { 11, true }, { 9, true }, { 12, false }, { 8, false }, { 3, false } }) do
   local y, used = case[1], case[2]
   W.heights = { y }
   local stock = W.stock.calc(self_, fighter(10), vec(0, 10, 0), vec(1, 0, 0), 45, 1.5)
   W.heights = { y }
   local ours = W.CIS._calculate_destination(self_, fighter(10), vec(0, 10, 0), vec(1, 0, 0), 45, 1.5)
   expect(stock ~= nil and stock.y == y, 'A: stock takes any height (' .. y .. ')')
   expect((ours ~= nil) == used and (not used or ours == stock), 'A: height ' .. y .. (used and ' used' or ' refused'))
end
W.heights = { 7, 10, 10, 10 }               -- first direction: 3 blocks down; the next ones level
local e = fighter(10, nil)
local target = fighter(10)
self_._entity = e
local d = W.CIS._choose_destination(self_, e, target)
expect(d ~= nil and d.y == 10, 'A: choose skips the drop and takes the level spot: ' .. tostring(d and d.y))
world({ config = OFF })
W.heights = { 7, 10, 10, 10 }
local self2 = setmetatable({ _entity = e }, W.CIS)
d = W.CIS._choose_destination(self2, e, target)
expect(d ~= nil and d.y == 7, 'A: stock takes the drop: ' .. tostring(d and d.y))

-- B. backpack
local function drop_calls(fn, ent)
   W.calls = {}
   fn(setmetatable({}, W.DBC), ai(ent), ent, {})
   return table.concat(W.calls, ',')
end
local function think_calls(fn, ent, carrying, hold)
   W.calls = {}
   local a = ai(ent)
   a.CURRENT.carrying = carrying
   fn(setmetatable({}, W.DCI), a, ent, { hold_position = hold or false })
   return table.concat(W.calls, ',')
end
world({ config = ON })
expect(has('combat_keep_backpack: applied'), 'B: applied')
expect(drop_calls(W.DBC.run, fighter(10, live('goblin'), 2)) == 'stonehearth:drop_carrying_now', 'B: fighting: backpack kept')
expect(drop_calls(W.DBC.run, fighter(10, nil, 2)) == drop_calls(W.stock.run, fighter(10, nil, 2)), 'B: no target: stock')
expect(drop_calls(W.DBC.run, fighter(10, dead('goblin'), 2)) == drop_calls(W.stock.run, fighter(10, dead('goblin'), 2)), 'B: dead target: stock')
expect(drop_calls(W.DBC.run, fighter(10, live('goblin'), 0)) == drop_calls(W.stock.run, fighter(10, live('goblin'), 0)), 'B: empty backpack: stock')
expect(think_calls(W.DCI.start_thinking, fighter(10, live('goblin'), 2)) == '', 'B: fighting: idle drop not offered')
expect(think_calls(W.stock.think, fighter(10, live('goblin'), 2)) == 'set_think_output', 'B: stock offers it')
expect(think_calls(W.DCI.start_thinking, fighter(10, live('goblin'), 2), 'log') == 'set_think_output', 'B: carrying: offered as stock')
expect(think_calls(W.DCI.start_thinking, fighter(10, nil, 2)) == 'set_think_output', 'B: no target: offered as stock')
expect(think_calls(W.DCI.start_thinking, fighter(10, live('goblin'), 2), nil, true) == '', 'B: hold_position: stock')

-- C. panic
local function flight(fn_set, fn_stop, first, later)
   W.calls, W.panicking = {}, first
   local w = setmetatable({}, W.PW)
   local ent = fighter(10)
   w._entity, w._ai = ent, { set_think_output = function() end }
   fn_set(w, first)
   W.panicking = later
   fn_stop(setmetatable({}, W.SP), nil, ent, {})
   return W.panicking
end
world({ config = ON })
expect(has('panic_second_threat: applied'), 'C: applied')
local a, b = live('wolf'), live('goblin')
expect(flight(W.PW._set_panicking, W.SP.run, a, b) == b, 'C: newer threat kept')
expect(flight(W.stock.set, W.stock.stop, a, b) == nil, 'C: stock forgets it')
expect(flight(W.PW._set_panicking, W.SP.run, a, a) == nil, 'C: same threat cleared')
expect(flight(W.PW._set_panicking, W.SP.run, a, dead('ghost')) == nil, 'C: gone threat cleared')
W.panicking = b
W.SP.run(setmetatable({}, W.SP), nil, fighter(10), {})
expect(W.panicking == nil, 'C: no remembered flight: cleared (stock)')

-- D. off / moved
world({ config = {} })
expect(has('combat_shuffle_level: applied') and has('combat_keep_backpack: applied') and has('panic_second_threat: applied')
       and W.CIS._calculate_destination ~= W.stock.calc and W.DBC.run ~= W.stock.run and W.SP.run ~= W.stock.stop, 'D: applied by default')
world({ config = OFF })
expect(has('combat_shuffle_level: NOT applied (off (mods.stonehearth_expanded_bugfix.combat_shuffle_level = false; default true)')
       and has('combat_keep_backpack: NOT applied (off (mods.stonehearth_expanded_bugfix.combat_keep_backpack = false; default true)')
       and has('panic_second_threat: NOT applied (off (mods.stonehearth_expanded_bugfix.panic_second_threat = false; default true)'), 'D: off when set false')
world({ config = ON, src = { stop = '\n' .. SRC.stop, idle = '\n' .. SRC.idle, shuffle = '\n' .. SRC.shuffle } })
expect(has('combat_shuffle_level: NOT applied (CombatIdleShuffle is not the stock one') and has('combat_keep_backpack: NOT applied (the backpack')
       and has('panic_second_threat: NOT applied (the panic actions'), 'D: moved spans stand down')
world({ config = ON, other_mod = {} })
expect(has('combat_shuffle_level: applied') and has('panic_second_threat: applied') and has('combat_keep_backpack: NOT applied (another mod is installed)'),
       'D: the other mod installed: shuffle / panic apply while the other mod\'s fixes are not in their slots; combat_keep_backpack stands down for the other mod\'s fix')

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

-- Offline test for stonehearth_expanded_bugfix jungle_day_restore (on by default; dev-comment #6; written from the stock files only). Runs the
-- REAL stock components/buffs/buff.lua (create and restore paths: initialize / create / activate / post_activate, and
-- restore / activate / post_activate) with the REAL data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua as its
-- script, once as stock and once patched by stonehearth_expanded_bugfix_server.lua. A fake weather service holds the current weather
-- state's _sv (saved across a "load", as the engine saves it).
--  A. a Jungle Day added: stock and patched both divide the growth multiplier once (1 -> 1/3), one growth-rate event
--  B. three save / loads during that day: stock divides again on each (1/9, 1/27, 1/81: the bug); patched keeps 1/3 and
--     still sends stock's growth-rate event on each load; log line 1st and every 100th
--  C. a load while the weather is not there yet: both change nothing, no event
--  D. the next day: a new weather state (x1 from its JSON) and a new Jungle Day: 1/3 again, and a load of that keeps 1/3;
--     a weather JSON without the field (nil) counts as 1, as in stock
--  E. on by default; set false / a moved stock function: not applied, stock untouched (the other mod without ACE: applied)
-- Usage: luarun.exe <lua dll> jungle_day_restore_test.lua <extracted stonehearth.smod root> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation = always_divide   the patched function divides on a restore too (the fix broken): must FAIL
local ROOT, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BUFF_FILE = 'stonehearth/components/buffs/buff.lua'
local JUNGLE_FILE = 'stonehearth/data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua'
local JUNGLE_JSON = 'stonehearth/data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.json'
local BUFF_SRC, JUNGLE_SRC, JSON_SRC = read(ROOT .. '/' .. BUFF_FILE), read(ROOT .. '/' .. JUNGLE_FILE), read(ROOT .. '/' .. JUNGLE_JSON)
local MOD_SRC = read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
if MUTATION == 'always_divide' then
   local n
   MOD_SRC, n = MOD_SRC:gsub('if buff == nil or not buff%._is_restore then', 'if true then')
   assert(n == 1, 'always_divide mutation did not apply')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
-- the real buff json, read for the fields the buff code uses
assert(JSON_SRC:find('"persistent": true', 1, true) and JSON_SRC:find('"duration": "24h"', 1, true)
       and JSON_SRC:find('"repeat_add_action": "renew_duration"', 1, true), 'jungle_day_buff.json is not the stock one')
local SCRIPT_ALIAS = JSON_SRC:match('"script": "([^"]+)"')
local JSON = { type = 'buff', axis = 'buff', script = SCRIPT_ALIAS, repeat_add_action = 'renew_duration', duration = '24h', persistent = true }

local W = { log = {}, cfg = {}, events = 0, now = 0 }
local function noop() end
local SV = { mark_changed = noop }
_G.class = function()   -- callable like the engine's class(): Cls() makes an instance
   local c = {}; c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end return o end })
end
_G.require = function(name)
   if name == 'stonehearth.lib.modifiers.modifiers_lib' then
      return { update_properties_from_json = function() return {} end, add_attribute_modifiers = function() return {} end,
               add_properties = function() return {} end }
   end
   error('not stubbed: require ' .. name)
end
local CLASSES = {}
_G.radiant = {
   log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
           write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = noop },
   util = { get_global_config = function(k, d)
         local v = W.cfg[(k:gsub('^mods%.stonehearth_expanded_bugfix%.', ''))]
         if v == nil then return d end
         return v
      end },
   resources = { load_json = function(uri) assert(uri == 'stonehearth:buffs:deity_town_bonus:jungle_day', 'unexpected json ' .. tostring(uri)); return JSON end,
                 get_mod_list = function() return W.mods or { 'radiant', 'stonehearth' } end,
                 load_manifest = function(n) return { info = { namespace = n } } end },
   events = { listen = function(obj, ev, a, b) if ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end end,
              trigger = function(obj, ev) if obj == radiant and ev == 'stonehearth:growth_rate_may_have_changed' then W.events = W.events + 1 end end,
              trigger_async = noop },
   mods = { load_script = function(p)
         if p == SCRIPT_ALIAS or p == JUNGLE_FILE then return CLASSES.J end
         error('not stubbed ' .. p)
      end, require = function() return nil end },
   array_append = noop,
}
_G.stonehearth = {
   weather = { get_current_weather = function() return W.weather end },
   calendar = { parse_duration = function(_, d) assert(d == '24h'); return 86400 end,
                get_elapsed_time = function() return W.now end,
                set_timer = function(_, _, d) return { get_expire_time = function() return W.now + d end, destroy = noop } end },
}

local function load_buff() return assert(loadstring(BUFF_SRC, '@' .. BUFF_FILE))() end
local function load_jungle(prefix) return assert(loadstring((prefix or '') .. JUNGLE_SRC, '@' .. JUNGLE_FILE))() end
local Buff = load_buff()

local function apply(opts)
   opts = opts or {}
   W.log, W.cfg, W.required_loaded = {}, opts.cfg or { jungle_day_restore = true }, nil
   CLASSES.J = load_jungle(opts.moved and '\n')
   local stock_fn = CLASSES.J.on_buff_added
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
   return CLASSES.J, stock_fn
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function near(a, b) return a ~= nil and b ~= nil and math.abs(a - b) < 1e-12 end

local HEARTH = { id = 7 }
-- a Jungle Day added to the hearth (stock BuffsComponent: radiant.create_controller -> initialize / create / activate /
-- post_activate); returns the buff's saved _sv
local function add_buff()
   local b = setmetatable({ _sv = {}, __saved_variables = SV }, Buff)
   b:initialize()
   b:create(HEARTH, 'stonehearth:buffs:deity_town_bonus:jungle_day', JSON)
   b:activate()
   b:post_activate()
   return b._sv
end
-- a save / load: the engine restores the saved _sv into a new object, then restore / activate / post_activate
local function load_buff_from(sv)
   local copy = {}
   for k, v in pairs(sv) do copy[k] = v end
   local b = setmetatable({ _sv = copy, __saved_variables = SV }, Buff)
   b:restore()
   b:activate()
   b:post_activate()
   return copy
end
local function run(mult0)
   W.weather = { _sv = { plant_growth_time_multiplier = mult0 } }
   W.events = 0
   local sv = add_buff()
   local r = { W.weather._sv.plant_growth_time_multiplier }
   local ev = { W.events }
   for i = 1, 3 do
      sv = load_buff_from(sv)
      r[#r + 1] = W.weather._sv.plant_growth_time_multiplier
      ev[#ev + 1] = W.events
   end
   return r, ev
end

-- E (switches first) -----------------------------------------------------------------------------------------------------
local J, stock_fn = apply({ cfg = {} })
expect(has('jungle_day_restore: applied') and J.on_buff_added ~= stock_fn, 'E: applied by default')
J, stock_fn = apply({ cfg = { jungle_day_restore = false } })
expect(has('jungle_day_restore: NOT applied (off (mods.stonehearth_expanded_bugfix.jungle_day_restore = false; default true))') and J.on_buff_added == stock_fn, 'E: off when set false')
J, stock_fn = apply({ other_mod = true })
expect(has('jungle_day_restore: applied') and J.on_buff_added ~= stock_fn, 'E: the other mod without ACE: applied (the other mod installs its fix in ACE games only)')
J, stock_fn = apply({ moved = true })
expect(has('jungle_day_restore: NOT applied (JungleDayBuffScript is not the stock one') and J.on_buff_added == stock_fn, 'E: moved')

-- stock run
apply({ cfg = { jungle_day_restore = false } })
local s, sev = run(1)
-- patched run
J, stock_fn = apply()
expect(has('jungle_day_restore: applied') and J.on_buff_added ~= stock_fn, 'patched')
local p, pev = run(1)

-- A
expect(near(s[1], 1 / 3) and near(p[1], 1 / 3) and sev[1] == 1 and pev[1] == 1, 'A: first add divides once, one event (stock ' .. tostring(s[1]) .. ', patched ' .. tostring(p[1]) .. ')')
print('A ok')
-- B
expect(near(s[2], 1 / 9) and near(s[3], 1 / 27) and near(s[4], 1 / 81), 'B: stock divides again on every load (the bug): ' .. table.concat({ tostring(s[2]), tostring(s[3]), tostring(s[4]) }, ', '))
expect(near(p[2], 1 / 3) and near(p[3], 1 / 3) and near(p[4], 1 / 3), 'B: patched keeps 1/3 over three loads: ' .. table.concat({ tostring(p[2]), tostring(p[3]), tostring(p[4]) }, ', '))
expect(sev[4] == 4 and pev[4] == 4, 'B: the growth-rate event on each load, as stock (stock ' .. sev[4] .. ', patched ' .. pev[4] .. ')')
expect(count('jungle_day_restore: Jungle Day restored on load') == 1 and has('kept at 0.333') and has('(1 times)'), 'B: one log line for the first restore')
print('B ok')
-- C
do
   W.weather = { _sv = { plant_growth_time_multiplier = 1 } }
   W.events = 0
   local sv = add_buff()
   local w = W.weather
   W.weather = nil                                   -- weather not restored yet when the hearth's buffs are
   load_buff_from(sv)
   expect(W.events == 1 and near(w._sv.plant_growth_time_multiplier, 1 / 3), 'C: no weather at load: nothing changes, no event')
end
print('C ok')
-- D
do
   W.weather = { _sv = { plant_growth_time_multiplier = 1 } }      -- next day: a new weather state from its JSON
   local sv = add_buff()
   expect(near(W.weather._sv.plant_growth_time_multiplier, 1 / 3), 'D: the new day divides once')
   load_buff_from(sv)
   expect(near(W.weather._sv.plant_growth_time_multiplier, 1 / 3), 'D: and a load keeps it')
   local sn = run(nil)
   expect(near(sn[1], 1 / 3) and near(sn[4], 1 / 3), 'D: a weather without the field counts as 1 (stock: or 1)')
end
print('D ok')
print('PASS')

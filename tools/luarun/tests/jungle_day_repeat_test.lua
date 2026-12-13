-- Offline test for jungle_day_repeat (opt-in; decision 17, the follow-up of dev-comment #6): the stock part in
-- stonehearth_expanded_bugfix and the ACE part, stonehearth_expanded_ace PATCH 70, one key mods.stonehearth_expanded_bugfix.jungle_day_repeat. Runs the
-- REAL stock components/buffs/buff.lua through the REAL stock components/buffs/buffs_component.lua add_buff (a first add
-- makes the buff: initialize / create / activate / post_activate; an add while it is on calls on_repeat_add), with the
-- REAL data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua as its script and the fields of the real
-- jungle_day_buff.json; for ACE games the REAL Workshop ACE 0.9.6.21b monkey_patches/ace_buff.lua mixed into the stock
-- Buff (its file also replaces Buff._create_timer, as in game) and every class built by ACE's class library, the add
-- given the options ACE's add_buff passes (ace_buffs_component.lua:286-287: stacks 1). Weather states hold the
-- multiplier their REAL stock weather JSON gives (cloudy.json: none, i.e. 1; rain.json: 0.8). A save / load keeps the
-- buff's _sv and gives it its class back, then restore / activate / post_activate (jungle_day_restore's path).
-- Each game, stock and ACE:
--  R1 the bug: a Jungle Day on day 1 (1/3), the weather switches at 04:30, Jungle Day picked again at 06:00: the renew
--     leaves day 2 at x1 (switch off)
--  R2 the fix: day 2 gets its 3x (1/3, one growth-rate event), day 3 in a row too; a rain day 0.8 -> 0.8/3
--  R3 a renew on a weather that already has the divide (no switch in between): left as it is, never 1/9
--  R4 with jungle_day_restore: a load after the day-2 divide keeps 1/3; a load on day 2 before 06:00 (the day-1 buff
--     still on, the new weather x1) keeps x1 and the 06:00 renew gives 1/3. Without jungle_day_restore that early load
--     divides (stock's restore), and the renew then leaves it: 1/3, not 1/9
--  R5 another buff renewed: the weather untouched; no current weather: nothing
--  ACE only: a first add with extra stacks (ACE's _create_buff calls on_repeat_add right after the first divide): 1/3
--  on by default, off when set to false, a moved function: not applied (the other mod installed: applied); ACE in the mod list: the stock part stands down
-- Usage: luarun.exe <lua dll> jungle_day_repeat_test.lua <extracted stonehearth.smod root> <Workshop ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = no_divide       the stock part never divides: must FAIL
--   mutation = no_base_check   the stock part divides whatever the weather holds: must FAIL
--   mutation = ace_no_divide   the ACE part never divides: must FAIL
local ROOT, ACE_ROOT, BUGFIX_PATH, ACEMOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BUFF_FILE = 'stonehearth/components/buffs/buff.lua'
local BUFFS_FILE = 'stonehearth/components/buffs/buffs_component.lua'
local JUNGLE_FILE = 'stonehearth/data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua'
local JUNGLE_JSON = 'stonehearth/data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.json'
local ACE_BUFF_FILE = 'stonehearth_ace/monkey_patches/ace_buff.lua'
local SRC = { buff = read(ROOT .. '/' .. BUFF_FILE), buffs = read(ROOT .. '/' .. BUFFS_FILE), jungle = read(ROOT .. '/' .. JUNGLE_FILE),
              json = read(ROOT .. '/' .. JUNGLE_JSON), ace_buff = read(ACE_ROOT .. '/monkey_patches/ace_buff.lua') }
local BUGFIX_SRC, ACEMOD_SRC = read(BUGFIX_PATH), read(ACEMOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local function mutate(src, pat, rep, name)
   local out, n = src:gsub(pat, rep)
   assert(n == 1, name .. ' mutation did not apply (' .. n .. ')')
   return out
end
local DIVIDE = 'wsv%.plant_growth_time_multiplier = cur / 3                     %-%- stock jungle_day_buff%.lua:10'
if MUTATION == 'no_divide' then
   BUGFIX_SRC = mutate(BUGFIX_SRC, DIVIDE, 'local _ = cur', MUTATION)
elseif MUTATION == 'no_base_check' then
   BUGFIX_SRC = mutate(BUGFIX_SRC, 'if cur ~= %(wjson%.plant_growth_time_multiplier or 1%) then', 'if false then', MUTATION)
elseif MUTATION == 'ace_no_divide' then
   ACEMOD_SRC = mutate(ACEMOD_SRC, DIVIDE, 'local _ = cur', MUTATION)
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
-- the real buff json, read for the fields the buff code uses
assert(SRC.json:find('"persistent": true', 1, true) and SRC.json:find('"duration": "24h"', 1, true)
       and SRC.json:find('"repeat_add_action": "renew_duration"', 1, true), 'jungle_day_buff.json is not the stock one')
local JUNGLE_URI = 'stonehearth:buffs:deity_town_bonus:jungle_day'
local SCRIPT_ALIAS = SRC.json:match('"script": "([^"]+)"')
local function jungle_json() return { type = 'buff', axis = 'buff', script = SCRIPT_ALIAS, repeat_add_action = 'renew_duration', duration = '24h', persistent = true } end
local OTHER_URI = 'stonehearth:buffs:test:other_renew'
-- the real weather JSONs' multipliers
local function weather_mult(file)
   local s = read(ROOT .. '/stonehearth/data/weather/' .. file)
   return tonumber(s:match('"plant_growth_time_multiplier"%s*:%s*([%d%.]+)'))
end
local WEATHER = { ['stonehearth:weather:cloudy'] = { m = weather_mult('cloudy/cloudy.json') }, ['stonehearth:weather:rain'] = { m = weather_mult('rain/rain.json') } }
assert(WEATHER['stonehearth:weather:cloudy'].m == nil and WEATHER['stonehearth:weather:rain'].m == 0.8, 'stock weather JSONs changed')

local ACE_CLASS
do
   local names = { 'class', 'typeof', 'classof', 'implements', 'is_a', 'shared' }
   local saved = {}
   for _, k in ipairs(names) do saved[k] = rawget(_G, k) end
   assert(loadstring(read(ACE_ROOT .. '/radiant/lib/unclasslib.lua'), '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
   ACE_CLASS = rawget(_G, 'class')
   for _, k in ipairs(names) do rawset(_G, k, saved[k]) end
end
local function noop() end
local SV = { mark_changed = noop }
local function plain_class()
   local c = {}; c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end return o end })
end

local W
local function session(opts)
   opts = opts or {}
   W = { log = {}, cfg = opts.cfg or {}, events = 0, now = 0, radiant_listeners = {}, ace = opts.ace }
   _G.class = opts.ace and ACE_CLASS or plain_class
   _G.Buff, _G.AttributeModifier = nil, nil
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_ace = opts.ace and {} or nil
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil
   _G._radiant = { math = { get_default_rng = function() return { get_int = function(_, a) return a end } end }, csg = { Point3 = {} } }
   local MODLIB = { update_properties_from_json = function() return {} end, add_attribute_modifiers = function() return {} end,
                    add_properties = function() return {} end }
   _G.require = function(name)
      if name == 'stonehearth.lib.modifiers.modifiers_lib' then return MODLIB end
      if name == 'components.buffs.buff' or name == 'stonehearth.components.buffs.buff' then return W.Buff end
      if name == 'components.attributes.attribute_modifier' then return {} end
      error('not stubbed: require ' .. name)
   end
   _G.radiant = {
      class = plain_class,
      log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = noop },
      util = { get_global_config = function(k, d) local v = W.cfg[(k:gsub('^mods%.stonehearth_expanded_bugfix%.', ''))]; if v == nil then return d end return v end },
      resources = { load_json = function(uri)
            if uri == JUNGLE_URI then return jungle_json() end
            if uri == OTHER_URI then return { type = 'buff', axis = 'buff', repeat_add_action = 'renew_duration', duration = '24h' } end
            local w = WEATHER[uri]
            if w then return { plant_growth_time_multiplier = w.m } end
            return nil
         end,
         get_mod_list = function() return opts.ace and { 'radiant', 'stonehearth', 'stonehearth_ace' } or { 'radiant', 'stonehearth' } end,
         load_manifest = function(n) return { info = { namespace = n } } end },
      events = { listen = function(obj, ev, a, b)
            if obj == radiant then W.radiant_listeners[#W.radiant_listeners + 1] = { ev = ev, run = function() if b then b(a) else a() end end } end
            return { destroy = noop }
         end,
         listen_once = function() return { destroy = noop } end,
         trigger = function(obj, ev) if obj == radiant and ev == 'stonehearth:growth_rate_may_have_changed' then W.events = W.events + 1 end end,
         trigger_async = noop },
      mods = { load_script = function(p)
            if p == SCRIPT_ALIAS or p == JUNGLE_FILE then return W.J end
            error('not stubbed ' .. p)
         end, require = function(p)
            if p == 'stonehearth.components.buffs.buff' then return W.Buff end
            return nil
         end },
      create_controller = function(name, entity, uri, json, options)
         assert(name == 'stonehearth:buff', 'not stubbed: create_controller ' .. tostring(name))
         local b = setmetatable({ _sv = {}, __saved_variables = SV }, W.Buff)
         b:initialize()
         b:create(entity, uri, json, options)
         b:activate()
         b:post_activate()
         return b
      end,
      array_append = function(t, a) for _, v in ipairs(a) do t[#t + 1] = v end end,
   }
   _G.stonehearth = {
      weather = { get_current_weather = function() return W.weather end },
      calendar = { parse_duration = function(_, d) assert(d == '24h'); return 86400 end,
                   get_elapsed_time = function() return W.now end,
                   set_timer = function(_, _, d) return { get_expire_time = function() return W.now + d end, destroy = noop } end },
   }
   local buff_src = opts.moved and ('\n' .. SRC.buff) or SRC.buff
   W.Buff = assert(loadstring(buff_src, '@' .. BUFF_FILE))()
   W.J = assert(loadstring(SRC.jungle, '@' .. JUNGLE_FILE))()
   W.Buffs = assert(loadstring(SRC.buffs, '@' .. BUFFS_FILE))()
   assert(loadstring(BUGFIX_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   local function ace_patch()                            -- as ACE's monkey_patching: the file loads (it sets Buff._create_timer), then radiant.mixin
      local ace_src = opts.ace_moved and ('\n' .. SRC.ace_buff) or SRC.ace_buff
      for k, v in pairs(assert(loadstring(ace_src, '@' .. ACE_BUFF_FILE))()) do if type(v) == 'function' then W.Buff[k] = v end end
   end
   if opts.ace then ace_patch() end
   for _, l in ipairs(W.radiant_listeners) do if l.ev == 'radiant:required_loaded' then l.run() end end
   if opts.ace then
      W.radiant_listeners = {}
      assert(loadstring(ACEMOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
      for _, l in ipairs(W.radiant_listeners) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.run() end end
   end
   _G.aoc = nil
   -- the hearth's buffs component (stock BuffsComponent: initialize / create)
   W.hearth = { id = 7 }
   W.buffs = setmetatable({ _sv = {}, __saved_variables = SV, _entity = W.hearth }, W.Buffs)
   W.buffs:initialize()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function near(a, b) return a ~= nil and b ~= nil and math.abs(a - b) < 1e-12 end

local function weather(uri)                              -- the 04:30 switch: a new weather state from its JSON (weather_state.lua:50)
   W.weather = { _sv = { uri = uri or 'stonehearth:weather:cloudy', plant_growth_time_multiplier = WEATHER[uri or 'stonehearth:weather:cloudy'].m } }
   return W.weather
end
local function mult() return W.weather._sv.plant_growth_time_multiplier or 1 end
local function add(uri)                                   -- the Cheer hearth's 06:00 add (cheer_town_bonus.lua:37-42)
   return W.buffs:add_buff(uri or JUNGLE_URI, W.ace and { stacks = 1 } or nil)   -- ACE's add_buff passes stacks 1
end
local function load()                                     -- a save / load of the hearth's buffs
   for _, b in pairs(W.buffs._sv.buffs) do
      for k in pairs(b) do if k ~= '_sv' and k ~= '__saved_variables' then b[k] = nil end end
      setmetatable(b, W.Buff)
      b:restore()
      b:activate()
      b:post_activate()
   end
end

for _, game in ipairs({ 'stock', 'ace' }) do
   local ace = game == 'ace'
   local part = ace and 'ACE part' or 'stock part'
   -- switches
   session({ ace = ace })
   expect(has('jungle_day_repeat: applied') and (not ace or has('jungle_day_repeat: NOT applied (ACE is installed')), game .. ': ' .. part .. ' applied by default')
   session({ ace = ace, cfg = { jungle_day_repeat = false } })
   expect(count('jungle_day_repeat: NOT applied (off (mods.stonehearth_expanded_bugfix.jungle_day_repeat = false; default true))') == (ace and 2 or 1), game .. ': off when set to false')
   if not ace then
      session({ cfg = { jungle_day_repeat = true }, other_mod = true })
      expect(has('jungle_day_repeat: applied'), 'stock: the other mod: applied (the other mod has no fix of this bug)')
      session({ cfg = { jungle_day_repeat = true }, moved = true })
      expect(has('jungle_day_repeat: NOT applied (Buff:on_repeat_add is not the stock one'), 'stock: moved')
   else
      session({ ace = true, cfg = { jungle_day_repeat = true }, ace_moved = true })
      expect(has('jungle_day_repeat: NOT applied (ACE is installed') and has('jungle_day_repeat: NOT applied (Buff:on_repeat_add is not ACE 0.9.6.21b\'s'),
             'ACE: stock part stood down, ACE file shifted -> ACE part not applied')
   end
   -- R1 (the switch is on by default: off here)
   session({ ace = ace, cfg = { jungle_day_repeat = false } })
   weather(); add()
   expect(near(mult(), 1 / 3) and W.events == 1, game .. ' R1: day 1: Jungle Day divides once')
   weather(); add()
   expect(mult() == 1 and W.events == 1, game .. ' R1: day 2 picked again: the renew leaves x1 (the bug): ' .. tostring(mult()))
   -- R2
   session({ ace = ace, cfg = { jungle_day_repeat = true } })
   expect(has('jungle_day_repeat: applied') and (not ace or has('jungle_day_repeat: NOT applied (ACE is installed')), game .. ' R2: ' .. part .. ' applied')
   weather(); add()
   expect(near(mult(), 1 / 3) and W.events == 1, game .. ' R2: day 1 as stock')
   weather(); add()
   expect(near(mult(), 1 / 3) and W.events == 2, game .. ' R2: day 2 gets its 3x: ' .. tostring(mult()))
   expect(has('jungle_day_repeat: Jungle Day picked again; the new day\'s weather gets its 3x crop growth too (multiplier 1 -> 0.333') and has('(1 times)'), game .. ' R2: log')
   weather('stonehearth:weather:rain'); add()
   expect(near(mult(), 0.8 / 3) and W.events == 3, game .. ' R2: day 3 (rain 0.8) too: ' .. tostring(mult()))
   -- R3
   add()
   expect(near(mult(), 0.8 / 3) and W.events == 3 and has('Jungle Day renewed on a weather that already has its 3x'), game .. ' R3: a renew on the same weather: left as it is')
   -- R4
   for _, restore in ipairs({ true, false }) do
      session({ ace = ace, cfg = { jungle_day_repeat = true, jungle_day_restore = restore } })
      weather(); add()
      weather(); add()
      expect(near(mult(), 1 / 3), game .. ' R4: day 2 has its 3x')
      if restore then
         load()
         expect(near(mult(), 1 / 3), game .. ' R4 (jungle_day_restore on): a load after the day-2 divide keeps 1/3: ' .. tostring(mult()))
      end
      weather()                                           -- day 3, 04:30: the day-2 buff still on
      load()                                              -- a load before 06:00
      expect(restore and mult() == 1 or (not restore and near(mult(), 1 / 3)),
             game .. ' R4 (jungle_day_restore ' .. tostring(restore) .. '): the early load: ' .. tostring(mult()))
      add()                                               -- 06:00: Jungle Day again
      expect(near(mult(), 1 / 3), game .. ' R4 (jungle_day_restore ' .. tostring(restore) .. '): the renew: 1/3, never 1/9: ' .. tostring(mult()))
   end
   -- R5
   session({ ace = ace, cfg = { jungle_day_repeat = true } })
   weather(); add(OTHER_URI); add(OTHER_URI)
   expect(mult() == 1 and W.events == 0, game .. ' R5: another buff renewed: the weather untouched')
   weather(); add()
   W.weather = nil
   add()
   expect(W.events == 1, game .. ' R5: no current weather: nothing')
   -- ACE only: a first add with extra stacks
   if ace then
      session({ ace = true, cfg = { jungle_day_repeat = true } })
      weather()
      W.buffs:add_buff(JUNGLE_URI, { stacks = 2 })
      expect(near(mult(), 1 / 3) and W.events == 1, 'ace: a first add with 2 stacks (ACE\'s on_repeat_add after the first divide): 1/3, not 1/9: ' .. tostring(mult()))
   end
   print(game .. ' ok')
end
print('PASS')

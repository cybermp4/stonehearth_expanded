-- Offline test for stonehearth_expanded_ace PATCH 216 jungle_day_bonus (GAMEPLAY; D.0 2026-12-12; the other mod's fix is the twin):
-- Jungle Day's 3x crop growth lives in ACE's growth getter while the buff lives, for its own town only; the weather is
-- never touched. Runs the REAL stock components/buffs/buff.lua through the REAL stock buffs_component.lua add_buff /
-- remove_buff (a first add makes the buff: initialize / create / activate / post_activate; an add while it is on calls
-- on_repeat_add; a remove destroys it), with the REAL jungle_day_buff.lua as its script and the fields of the real
-- jungle_day_buff.json; the REAL Workshop ACE monkey_patches/ace_buff.lua mixed into Buff and every class built by ACE's
-- class library; the REAL ACE monkey_patches/ace_town_service.lua mixed into a TownService class (its
-- calculate_growth_period and calculate_town_bonuses_growth_period, as in game). Weather states hold the multiplier
-- their REAL stock weather JSON gives (cloudy: none, i.e. 1; rain: 0.8); a biome multiplier 1.25. Two towns (two
-- hearths, player_1 and player_2). stonehearth_expanded_bugfix loads first (its required_loaded), then this mod (ACE's
-- event), as in game.
--  J1 a first add: the weather untouched; player_1's growth period / 3, player_2's not; one growth-rate event
--  J2 the 04:30 weather switch while the buff lives: still / 3 (stock: x1 from 04:30 to 06:00)
--  J3 picked again the next morning (a renew): / 3, never / 9; the weather untouched
--  J4 loads (restore): the count rebuilt, / 3 after each, never / 9 (stock: 1/3, 1/9, 1/27 of the weather)
--  J5 the buff ends (remove_buff destroys it): back to x1, a growth-rate event
--  J6 a save made before (the weather state holds stock's division): on the load it keeps that 3x and the getter adds
--     none (never 9x); after the next weather switch the getter gives the 3x
--  J7 another buff uri with the jungle script: stock's division, no count
--  J8 stonehearth_expanded_bugfix jungle_day_restore: stands down when this mod is in the mod list (switch on); applied
--     when not listed at its apply, then this patch replaces its wrapper; switch 0: the bugfix applies, PATCH 70 too
--  J9 PATCH 70 steps aside while this is on
--  J10 the other mod first: stand-ins in the twin's slots (our own pass-throughs in chunks named like the other mod's file): ours takes the getter
--      (ACE's from ACE's module), counts through the stand-in create, one 3x; another function in the getter: refused;
--      ACE's town service file shifted: refused
-- Usage: luarun.exe <lua dll> jungle_day_bonus_test.lua <extracted stonehearth.smod root> <Workshop ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> [mutation]   (mutations: MUTATIONS, each must FAIL)
local ROOT, ACE_ROOT, BUGFIX_PATH, ACEMOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BUFF_FILE = 'stonehearth/components/buffs/buff.lua'
local BUFFS_FILE = 'stonehearth/components/buffs/buffs_component.lua'
local JUNGLE_FILE = 'stonehearth/data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua'
local JUNGLE_JSON = 'stonehearth/data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.json'
local ACE_BUFF_FILE = 'stonehearth_ace/monkey_patches/ace_buff.lua'
local ACE_TOWN_FILE = 'stonehearth_ace/monkey_patches/ace_town_service.lua'
local SRC = { buff = read(ROOT .. '/' .. BUFF_FILE), buffs = read(ROOT .. '/' .. BUFFS_FILE), jungle = read(ROOT .. '/' .. JUNGLE_FILE),
              json = read(ROOT .. '/' .. JUNGLE_JSON), ace_buff = read(ACE_ROOT .. '/monkey_patches/ace_buff.lua'),
              ace_town = read(ACE_ROOT .. '/monkey_patches/ace_town_service.lua') }
local BUGFIX_SRC, ACEMOD_SRC = read(BUGFIX_PATH), read(ACEMOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local MUTATIONS = {
   no_restore_count = { 'ace', "      if tokens[buff] == nil then\n         tokens[buff] = player", "      if buff._is_restore then\n         -- (mutation)\n      elseif tokens[buff] == nil then\n         tokens[buff] = player" },
   divide_weather = { 'ace', "   J.on_buff_added = on_buff_added\n", "   J.on_buff_added = function(s, e, b) on_buff_added(s, e, b); local w = stonehearth.weather:get_current_weather(); if w then w._sv.plant_growth_time_multiplier = (w._sv.plant_growth_time_multiplier or 1) / 3 end end\n" },
   no_legacy = { 'ace', "         if not (weather and legacy[weather]) then", "         if true then" },
   no_end = { 'ace', "      tokens[buff] = nil\n      count[player] = math.max(0, (count[player] or 1) - 1)", "      tokens[buff] = nil" },
   global = { 'ace', "      if (count[player_id] or 0) > 0 and type(period) == 'number' then", "      if next(tokens) ~= nil and type(period) == 'number' then" },
   no_take = { 'ace', "twin_holds(now, 'v369_sproutingowner.lua') and ace_getter then", "false and ace_getter then" },
   no_wrapper = { 'ace', "   local over_restore = bf_wrapper ~= nil and J.on_buff_added == bf_wrapper", "   local over_restore = false" },
   bf_keep = { 'bf', "   local ace216 = PAIRS.jungle_bonus_in_ace()\n   if ace216 then", "   local ace216 = PAIRS.jungle_bonus_in_ace()\n   if false then" },
   p70_keep = { 'ace', "   if stonehearth_expanded_ace._jungle_day_bonus_on then                       -- (PATCH 216 applies before this one)", "   if false then" },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local src = m[1] == 'bf' and BUGFIX_SRC or ACEMOD_SRC
   local s, e = src:find(m[2], 1, true)
   assert(s and not src:find(m[2], e + 1, true), 'mutation anchor not found once: ' .. MUTATION)
   src = src:sub(1, s - 1) .. m[3] .. src:sub(e + 1)
   if m[1] == 'bf' then BUGFIX_SRC = src else ACEMOD_SRC = src end
end
assert(SRC.json:find('"persistent": true', 1, true) and SRC.json:find('"duration": "24h"', 1, true)
       and SRC.json:find('"repeat_add_action": "renew_duration"', 1, true), 'jungle_day_buff.json is not the stock one')
local JUNGLE_URI = 'stonehearth:buffs:deity_town_bonus:jungle_day'
local SCRIPT_ALIAS = SRC.json:match('"script": "([^"]+)"')
local function jungle_json() return { type = 'buff', axis = 'buff', script = SCRIPT_ALIAS, repeat_add_action = 'renew_duration', duration = '24h', persistent = true } end
local OTHER_URI = 'stonehearth:buffs:test:other_jungle_script'
local function weather_mult(file)
   local s = read(ROOT .. '/stonehearth/data/weather/' .. file)
   return tonumber(s:match('"plant_growth_time_multiplier"%s*:%s*([%d%.]+)'))
end
local WEATHER = { ['stonehearth:weather:cloudy'] = { m = weather_mult('cloudy/cloudy.json') }, ['stonehearth:weather:rain'] = { m = weather_mult('rain/rain.json') } }
assert(WEATHER['stonehearth:weather:cloudy'].m == nil and WEATHER['stonehearth:weather:rain'].m == 0.8, 'stock weather JSONs changed')
local BIOME = 1.25
local BASE = 300                                          -- a crop's growth period before the town / biome / weather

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

local W
local function session(opts)
   opts = opts or {}
   W = { log = {}, cfg = opts.cfg or {}, events = 0, now = 0, radiant_listeners = {}, modules = {}, opts = opts }
   _G.class = ACE_CLASS
   _G.Buff, _G.AttributeModifier = nil, nil
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_ace = {}
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil
   _G._radiant = { math = { get_default_rng = function() return { get_int = function(_, a) return a end } end }, csg = { Point3 = {} } }
   local MODLIB = { update_properties_from_json = function() return {} end, add_attribute_modifiers = function() return {} end,
                    add_properties = function() return {} end }
   _G.require = function(name)
      if name == 'stonehearth.lib.modifiers.modifiers_lib' then return MODLIB end
      if name == 'components.buffs.buff' or name == 'stonehearth.components.buffs.buff' then return W.Buff end
      if name == 'components.attributes.attribute_modifier' then return {} end
      if name == 'stonehearth.services.server.town.town_service' then return W.TS end
      if name == 'stonehearth.constants' then return { climates = {} } end
      error('not stubbed: require ' .. name)
   end
   local mods = { 'radiant', 'stonehearth', 'stonehearth_ace' }
   if opts.listed ~= false then mods[#mods + 1] = 'stonehearth_expanded_ace' end
   if opts.other_mod then mods[#mods + 1] = 'aoc' end
   _G.radiant = {
      class = function() local c = {}; c.__index = c; return c end,
      log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = noop },
      util = { get_global_config = function(k, d) local v = W.cfg[(k:gsub('^mods%.stonehearth_expanded_bugfix%.', ''))]; if v == nil then return d end return v end },
      resources = { load_json = function(uri)
            if uri == JUNGLE_URI then return jungle_json() end
            if uri == OTHER_URI then return { type = 'buff', axis = 'buff', script = SCRIPT_ALIAS, repeat_add_action = 'renew_duration', duration = '24h' } end
            local w = WEATHER[uri]
            if w then return { plant_growth_time_multiplier = w.m } end
            return nil
         end,
         get_mod_list = function() return mods end,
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
            if p == 'stonehearth.services.server.town.town_service' then return W.TS end
            if p == 'stonehearth_ace.monkey_patches.ace_town_service' then return W.AceTS end
            return nil
         end },
      entities = { get_player_id = function(e) return e.player end, remove_buff = noop },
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
      on_game_loop_once = function() return { destroy = noop } end,
      get_realtime = function() return W.now end,
   }
   _G.stonehearth = {
      weather = { get_current_weather = function() return W.weather end },
      calendar = { parse_duration = function(_, d) assert(d == '24h'); return 86400 end,
                   get_elapsed_time = function() return W.now end,
                   set_timer = function(_, _, d) return { get_expire_time = function() return W.now + d end, destroy = noop } end },
      world_generation = { get_biome = function() return { growth_duration_multiplier = BIOME } end },
   }
   W.Buff = assert(loadstring(SRC.buff, '@' .. BUFF_FILE))()
   W.J = assert(loadstring(SRC.jungle, '@' .. JUNGLE_FILE))()
   W.Buffs = assert(loadstring(SRC.buffs, '@' .. BUFFS_FILE))()
   -- the town service class (stock's own functions are not needed here) and its towns
   W.TS = {}
   W.TS.__index = W.TS
   W.towns = { player_1 = { get_active_town_bonuses = function() return {} end }, player_2 = { get_active_town_bonuses = function() return {} end } }
   function W.TS:get_town(p) return W.towns[p] end
   W.AceTS = assert(loadstring((opts.town_moved and '\n' or '') .. SRC.ace_town, '@' .. ACE_TOWN_FILE))()
   assert(loadstring(BUGFIX_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   -- ACE's monkey patching: ace_buff.lua and ace_town_service.lua mixed into the classes
   for k, v in pairs(assert(loadstring(SRC.ace_buff, '@' .. ACE_BUFF_FILE))()) do if type(v) == 'function' then W.Buff[k] = v end end
   for k, v in pairs(W.AceTS) do if type(v) == 'function' then W.TS[k] = v end end
   if opts.bugfix_first then        -- stonehearth_expanded_bugfix applies on radiant:required_loaded before this mod is listed
      _G.stonehearth_expanded_ace = nil
   end
   for _, l in ipairs(W.radiant_listeners) do if l.ev == 'radiant:required_loaded' then l.run() end end
   if opts.other_first then opts.other_first() end
   W.radiant_listeners = {}
   assert(loadstring(ACEMOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   for _, l in ipairs(W.radiant_listeners) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.run() end end
   _G.aoc = nil
   W.town = setmetatable({}, W.TS)                        -- the service instance
   local function valid() return true end
   local function no_comp() return nil end
   W.hearth = { id = 7, player = 'player_1', is_valid = valid, get_component = no_comp }
   W.hearth2 = { id = 8, player = 'player_2', is_valid = valid, get_component = no_comp }
   W.buffs = setmetatable({ _sv = {}, __saved_variables = SV, _entity = W.hearth }, W.Buffs)
   W.buffs:initialize()
   W.buffs2 = setmetatable({ _sv = {}, __saved_variables = SV, _entity = W.hearth2 }, W.Buffs)
   W.buffs2:initialize()
end
local fails = 0
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / ')) end end
local function near(a, b) return a ~= nil and b ~= nil and math.abs(a - b) < 1e-9 end

local function weather(uri, mult)                         -- the 04:30 switch: a new weather state from its JSON
   uri = uri or 'stonehearth:weather:cloudy'
   W.weather = { _sv = { uri = uri, plant_growth_time_multiplier = mult or WEATHER[uri].m } }
   return W.weather
end
local function wmult() return W.weather._sv.plant_growth_time_multiplier or 1 end
local function base(p) local w = W.weather and (W.weather._sv.plant_growth_time_multiplier or 1) or 1; return BASE * BIOME * w end
local function period(p) return W.town:calculate_growth_period(p or 'player_1', BASE) end
local function add(buffs, uri) return (buffs or W.buffs):add_buff(uri or JUNGLE_URI, { stacks = 1 }) end   -- ACE's add_buff passes stacks 1
local function load()            -- a save / load: a fresh game session (the mods load again, nothing of theirs is kept);
   local saved = {}                -- the hearths' buffs come back from their saved _sv as new objects, the weather state too
   for i, bc in ipairs({ W.buffs, W.buffs2 }) do
      local list = {}
      for uri, b in pairs(bc._sv.buffs) do list[uri] = b._sv end
      saved[i] = { buffs = list, ref_counts = bc._sv.ref_counts }
   end
   local wsv = W.weather and W.weather._sv
   session(W.opts)
   W.weather = wsv and { _sv = wsv } or nil
   for i, bc in ipairs({ W.buffs, W.buffs2 }) do
      bc._sv.ref_counts = saved[i].ref_counts
      for uri, sv in pairs(saved[i].buffs) do
         local b = setmetatable({ _sv = sv, __saved_variables = SV }, W.Buff)
         b._attribute_modifiers = {}                     -- (initialize's non-saved field)
         bc._sv.buffs[uri] = b
         b:restore()
         b:activate()
         b:post_activate()
      end
   end
end
local function n() return rawget(_G, 'stonehearth_expanded_ace')._jungle_day_bonus end

-- J1-J5
session()
expect(has('jungle_day_bonus: applied') and has('jungle_day_bonus: on (Jungle Day\'s 3x crop growth is kept in ACE\'s growth getter'),
       'J: applied by default')
expect(has('jungle_day_restore: NOT applied (ACE is installed (stonehearth_expanded_ace PATCH 216 jungle_day_bonus'), 'J8: the bugfix stands down (listed)')
expect(has('jungle_day_repeat: NOT applied (PATCH 216 jungle_day_bonus has it'), 'J9: PATCH 70 steps aside')
weather()
expect(near(period(), BASE * BIOME) and near(period('player_2'), BASE * BIOME), 'J0: no Jungle Day: ACE\'s period')
add()
expect(wmult() == 1 and W.events == 1, 'J1: the weather untouched, one growth event (' .. tostring(wmult()) .. ', ' .. W.events .. ')')
expect(near(period(), BASE * BIOME / 3), 'J1: player_1 / 3: ' .. period())
expect(near(period('player_2'), BASE * BIOME), 'J1: player_2 not: ' .. period('player_2'))
expect(has('jungle_day_bonus: patched code is running'), 'J1: "patched code is running"')
weather('stonehearth:weather:rain')
expect(near(period(), BASE * BIOME * 0.8 / 3) and wmult() == 0.8, 'J2: the 04:30 switch while the buff lives: still / 3: ' .. period())
add()
expect(near(period(), BASE * BIOME * 0.8 / 3) and wmult() == 0.8, 'J3: a renew: / 3, never / 9: ' .. period())
for i = 1, 3 do
   load()
   expect(near(period(), BASE * BIOME * 0.8 / 3) and wmult() == 0.8, 'J4: load ' .. i .. ': / 3, the weather untouched: ' .. period() .. ', ' .. wmult())
end
expect(n().restored == 1 and n().added == 0, 'J4: counts (' .. n().added .. ' added, ' .. n().restored .. ' restored)')
add(W.buffs2)
expect(near(period('player_2'), BASE * BIOME * 0.8 / 3) and near(period(), BASE * BIOME * 0.8 / 3), 'J1: player_2\'s own Jungle Day')
local ev = W.events
W.buffs:remove_buff(JUNGLE_URI, true)
expect(near(period(), BASE * BIOME * 0.8) and W.events == ev + 1, 'J5: the buff ends: back to x1, a growth event: ' .. period())
expect(near(period('player_2'), BASE * BIOME * 0.8 / 3), 'J5: player_2 keeps its own')
add()
expect(near(period(), BASE * BIOME * 0.8 / 3), 'J5: a new Jungle Day after the end: / 3 again')
-- J6 an older save: the weather state holds stock's division (1/3 of rain's 0.8); a load
session()
weather('stonehearth:weather:rain')
add()
W.weather._sv.plant_growth_time_multiplier = 0.8 / 3      -- as stock's division saved it
load()
expect(near(period(), BASE * BIOME * 0.8 / 3) and near(wmult(), 0.8 / 3), 'J6: the older save keeps its own 3x, never 9x: ' .. period())
expect(has('jungle_day_bonus: the current weather was saved holding the old Jungle Day division'), 'J6: logged')
weather()
expect(near(period(), BASE * BIOME / 3), 'J6: after the next switch the getter gives it: ' .. period())
session()
weather('stonehearth:weather:rain')
add()
W.weather._sv.plant_growth_time_multiplier = 0.8 / 9      -- stock after one more load
load()
expect(near(period(), BASE * BIOME * 0.8 / 9), 'J6: 1/9 saved: left as it is (nothing written): ' .. period())
-- a weather another mod changed (not base / 3^k): the getter adds its 3x
session()
weather('stonehearth:weather:rain')
add()
W.weather._sv.plant_growth_time_multiplier = 0.5
load()
expect(near(period(), BASE * BIOME * 0.5 / 3), 'J6: a weather multiplier that is no division: the getter gives the 3x: ' .. period())
-- J7 another buff with the jungle script: stock's division
session()
weather()
add(W.buffs, OTHER_URI)
expect(near(wmult(), 1 / 3) and near(period(), BASE * BIOME / 3), 'J7: another uri: stock\'s division of the weather, no count: ' .. wmult())
expect(n().added == 0, 'J7: not counted')
-- J8 the bugfix applied first (this mod not listed at its apply): replaced
session({ listed = false, bugfix_first = true })
expect(has('jungle_day_restore: applied') and has('in place of stonehearth_expanded_bugfix\'s jungle_day_restore wrapper of on_buff_added'),
       'J8: the bugfix applied first, ours replaced its wrapper')
weather(); add(); load(); load()
expect(near(period(), BASE * BIOME / 3) and wmult() == 1, 'J8: after the replace: / 3, the weather untouched')
-- switch 0
session({ cfg = { ['mods.stonehearth.stonehearth_expanded_jungle_day_bonus'] = 0 } })
expect(has('jungle_day_bonus: NOT applied (off (mods.stonehearth.stonehearth_expanded_jungle_day_bonus = 0; default 1))')
       and has('jungle_day_restore: applied') and has('jungle_day_repeat: applied'), 'J8: switch 0: off; the bugfix and PATCH 70 as before')
weather(); add()
expect(near(wmult(), 1 / 3) and near(period(), BASE * BIOME / 3), 'J8: switch 0: stock\'s division')
load()
expect(near(wmult(), 1 / 3), 'J8: switch 0: jungle_day_restore keeps 1/3 on a load')
-- J10 the other mod first: stand-ins in the twin's slots
local STANDIN = 'return function(orig) return function(...) return orig(...) end end'
local function v369_first()
   local wrap = assert(loadstring(STANDIN, '@aoc/patches/v369_sproutingowner.lua'))()
   W.TS.calculate_growth_period = wrap(W.TS.calculate_growth_period)
   W.Buff._create_script_controller = wrap(W.Buff._create_script_controller)
   W.Buff._destroy_script_controller = wrap(W.Buff._destroy_script_controller)
end
session({ other_mod = true, other_first = v369_first })
expect(has('jungle_day_bonus: applied') and has('another mod loaded first: ours took TownService:calculate_growth_period from its fix of the same bug (v369_sproutingowner.lua)'), 'J10: the other mod first: ours takes the getter')
expect(debug.getinfo(W.TS.calculate_growth_period, 'S').source == '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua', 'J10: ours in the getter')
expect(has('jungle_day_restore: NOT applied (ACE is installed (stonehearth_expanded_ace PATCH 216'), 'J10: the bugfix stands down for 216, not for the other mod')
weather(); add()
expect(near(period(), BASE * BIOME / 3) and wmult() == 1 and n().added == 1, 'J10: one 3x, counted through the stand-in create')
load()
expect(near(period(), BASE * BIOME / 3), 'J10: a load: / 3')
W.buffs:remove_buff(JUNGLE_URI, true)
expect(near(period(), BASE * BIOME), 'J10: the end through the stand-in destroy: x1')
session({ other_mod = true, other_first = function() W.TS.calculate_growth_period = assert(loadstring('return function() return 1 end', '@other/x.lua'))() end })
expect(has('jungle_day_bonus: NOT applied (TownService:calculate_growth_period is not ACE\'s'), 'J10: another function in the getter: refused')
session({ town_moved = true })
expect(has('jungle_day_bonus: NOT applied (TownService:calculate_growth_period is not ACE\'s'), 'J10: ACE\'s town service shifted: refused')
session({ other_mod = true })
expect(has('jungle_day_bonus: applied') and not has('ours took TownService'), 'J10: the other mod, ours first: applied, nothing taken')

print(string.format('%s: jungle_day_bonus_test, %d failures%s', fails == 0 and 'PASS' or 'FAIL', fails, MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
if fails > 0 then os.exit(1) end

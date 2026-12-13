-- Offline test for stonehearth_expanded_bugfix_client.lua sky_light_order (catalogue B12): the real stock
-- 1.1.0.949 services/client/sky_renderer/sky_renderer_service.lua (set_sky_constants, parse_sky_settings, _find_value run as
-- they are; the renderer calls are stand-ins), with the game's own sky files: stock snow (the slip), ACE 0.9.6.x chilly rain
-- (the slip), and skies without it (stock default, sunny, rain, blizzard, cloudy; ACE early snow, chilly sunny). Checks:
--  A. switch off: the stock light curve of snow / chilly rain: near full daylight until 20:00, then one step down
--  B. default (on): the same skies dim through the afternoon (midday value at 14:00, the evening value at 20:00, no step);
--     every point except the slipped one parses as before; the loaded JSON is not changed; the other skies parse exactly
--     as stock (nothing counted); a sky whose sunset_start legitimately follows sunrise_peak_end (no midday point) is kept
--  C. switch values ('off' = off, 'maybe' = the default with one log line), moved code -> NOT applied, ACE's class library,
--     the other mod installed with a stand-in of the other mod's own the twin wrapper (load_sky_settings_json, a chunk named like the other mod's file, our
--     own code): ours still applies, the sky is the same and ours finds nothing more to change
-- Usage: luarun.exe <lua dll> sky_light_order_test.lua <stock stonehearth dir> <stonehearth_expanded_bugfix_client.lua>
--        <ACE stonehearth_ace dir> [mutation]
--   mutation next: the 'midday' neighbour is not checked; in_place: the point is changed in the loaded JSON; label: the
--   point gets another label; own: our wrapper is not marked, so a second load of the client refuses it (each must FAIL)
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'music_test_lib.lua')
local K, MOD_PATH, ACE_DIR, MUTATION = arg[1], arg[2], arg[3], arg[4]
local SKY_FILE = 'services/client/sky_renderer/sky_renderer_service.lua'
local SKY_SRC, MOD_SRC = L.read(K .. '/' .. SKY_FILE), L.read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
if MUTATION == 'next' then mutate("and p.time == 'sunset_start' and nxt.time == 'midday' then", "and p.time == 'sunset_start' then")
elseif MUTATION == 'in_place' then mutate('local point = shallow_copy(p)', 'local point = p')
elseif MUTATION == 'label' then mutate("point.time = 'sunrise_end'", "point.time = 'midday'")
elseif MUTATION == 'own' then mutate("   rawset(SR, '_stonehearth_expanded_sky_light_order', SR.parse_sky_settings)\n", '')
elseif MUTATION then error('unknown mutation ' .. tostring(MUTATION)) end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) else print('ok: ' .. m) end end
local function simple_class()
   local c = {}
   c.__index = c
   return c
end
local ACE_CLASS
do
   local names = { 'class', 'typeof', 'classof', 'implements', 'is_a', 'shared' }
   local saved = {}
   for _, k in ipairs(names) do saved[k] = rawget(_G, k) end
   assert(loadstring(L.read(ACE_DIR .. '/radiant/lib/unclasslib.lua'), '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
   ACE_CLASS = rawget(_G, 'class')
   for _, k in ipairs(names) do rawset(_G, k, saved[k]) end
end

local FILES = {
   default = K .. '/data/calendar/sky_settings.json',
   snow = K .. '/data/weather/snow/snow_sky_settings.json',
   sunny = K .. '/data/weather/sunny/sunny_sky_settings.json',
   rain = K .. '/data/weather/rain/rain_sky_settings.json',
   blizzard = K .. '/data/weather/blizzard/blizzard_sky_settings.json',
   cloudy = K .. '/data/weather/cloudy/cloudy_sky_settings.json',
   rain_chilly = ACE_DIR .. '/data/weather/rain_chilly/rain_chilly_sky_settings.json',
   snow_early = ACE_DIR .. '/data/weather/snow/snow_early_sky_settings.json',
   sunny_chilly = ACE_DIR .. '/data/weather/sunny_chilly/sunny_chilly_sky_settings.json',
}
local TEXT = {}
for name, p in pairs(FILES) do TEXT[name] = L.read(p) end
local CALENDAR = L.read(K .. '/data/calendar/calendar_constants.json')

local W
-- opts: config, class ('ace'), moved, other mod (a stand-in of the other mod's wrapper of load_sky_settings_json, before ours applies)
local function world(opts)
   opts = opts or {}
   W = { log = {}, config = opts.config or {}, listeners = {} }
   _G.stonehearth_expanded_bugfix_client, _G.aoc, _G.stonehearth_ace = nil, opts.other_mod and {} or nil, nil
   _G.class = opts.class == 'ace' and ACE_CLASS or simple_class
   _G.RenderRootNode = { add_directional_light = function(_, name)   -- a light node: every method does nothing
      return setmetatable({ name = name }, { __index = function() return function() end end })
   end }
   _G._radiant = {
      csg = { Point3 = function(x, y, z) return { x = x, y = y, z = z } end },
      renderer = { sky = { set_sky_texture = function() end, set_sky_parameter = function() end, set_starfield_brightness = function() end } },
      res = { watch_path = function() end },
   }
   _G.radiant = {
      log = { create_logger = function() return setmetatable({}, { __index = function() return function(s) return s end end }) end,
              write_ = function(cat, _, text) if cat == 'stonehearth_expanded_bugfix' then W.log[#W.log + 1] = text end end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) W.listeners[#W.listeners + 1] = { obj = obj, ev = ev, fn = b and function(...) return b(a, ...) end or a } end },
      resources = { load_json = function(path)
         if path == '/stonehearth/data/calendar/calendar_constants.json' then return L.json(CALENDAR) end
         if path == 'stonehearth:sky_settings:default' then return L.json(TEXT.default) end
         return W.loaded[path]
      end },
   }
   W.loaded = {}
   W.SR = assert(loadstring((opts.moved and '\n' or '') .. SKY_SRC, '@stonehearth/' .. SKY_FILE))()
   if opts.other_mod then
      -- our own stand-in of the other mod's fix (a chunk named like the other mod's file): load_sky_settings_json hands the parser a copy
      -- with the slipped label corrected
      local make = assert(loadstring([[
         local inner = ...
         local function copy(t) local c = {} for k, v in pairs(t) do c[k] = v end return c end
         return function(self, json_path, ...)
            local real_load = radiant.resources.load_json
            radiant.resources.load_json = function(p, ...)
               local j = real_load(p, ...)
               if p == json_path and type(j) == 'table' and type(j.celestials) == 'table' then
                  j = copy(j); j.celestials = copy(j.celestials)
                  for i, b in ipairs(j.celestials) do
                     local lc = b.light_colors
                     if type(lc) == 'table' and lc[5] and lc[5].time == 'sunset_start' and lc[6] and lc[6].time == 'midday' then
                        b = copy(b); b.light_colors = copy(lc); b.light_colors[5] = { time = 'sunrise_end', value = lc[5].value }
                        j.celestials[i] = b
                     end
                  end
               end
               return j
            end
            local ok, r = pcall(inner, self, json_path, ...)
            radiant.resources.load_json = real_load
            assert(ok, r)
            return r
         end]], '@aoc/patches/v662_skylabel.lua'))
      W.SR.load_sky_settings_json = make(W.SR.load_sky_settings_json)
   end
   radiant.mods = { require = function(p) if p == 'stonehearth.services.client.sky_renderer.sky_renderer_service' then return W.SR end return nil end }
   -- the service exists before the fixes apply (it is made at radiant:init); it finds its methods through the class
   W.svc = setmetatable({ _sv = {}, _celestials = {} }, W.SR)
   W.svc:set_sky_constants()
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_client.lua'))()
   for _, l in ipairs(W.listeners) do if l.obj == radiant and l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count()
   local c = rawget(stonehearth_expanded_bugfix_client, '_sky_light_order')
   return c and c.fixed or 0
end
-- a sky through the service's own loader (as a weather change does), its sun light at h:00 + m minutes
local function load_sky(name)
   W.loaded[name] = L.json(TEXT[name])
   return W.svc:load_sky_settings_json(name)
end
local function light(sky, hour)
   local v = W.svc:_find_value(hour * 3600, sky.celestials.sun[1], { x = 0, y = 0, z = 0, w = 0 })
   return v.x
end
-- the largest change from one minute to the next between 06:00 and 21:30 (and when). (At 22:00 every sky with a closing
-- 'midnight' point drops to 0: stock _find_value reads that point as 00:00; not this bug, so the window ends before.)
local function curve(sky)
   local max_step, step_at = 0, nil
   local prev = light(sky, 6)
   for m = 6 * 60 + 1, 21 * 60 + 30 do
      local x = light(sky, m / 60)
      if math.abs(x - prev) > max_step then max_step, step_at = math.abs(x - prev), m / 60 end
      prev = x
   end
   return max_step, step_at
end
local function dump(t, seen)
   if type(t) ~= 'table' then return tostring(t) end
   local keys = {}
   for k in pairs(t) do keys[#keys + 1] = k end
   table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
   local parts = {}
   for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. '=' .. dump(t[k]) end
   return '{' .. table.concat(parts, ',') .. '}'
end
local function near(a, b) return math.abs(a - b) < 1e-6 end
local OFF = { ['mods.stonehearth_expanded_bugfix.sky_light_order'] = false }

-- A / B: the two skies with the slip ----------------------------------------------------------------------------------------
for _, name in ipairs({ 'snow', 'rain_chilly' }) do
   world({ config = OFF })
   local S = load_sky(name)
   local raw = L.json(TEXT[name]).celestials[1].light_colors
   local day, eve = raw[5].value[1], raw[7].value[1]
   local s_step, s_at = curve(S)
   expect(has('sky_light_order: NOT applied (off'), name .. ': off: not applied')
   expect(math.abs(light(S, 19.9) - day) < 0.01 and near(light(S, 20), eve) and s_step > 0.1 and s_at == 20,
          string.format('%s: off (stock): near full daylight at 19:54 (%.3f), %.3f at 20:00, one step of %.3f at %s', name, light(S, 19.9), light(S, 20), s_step, tostring(s_at)))
   world()
   local F = load_sky(name)
   local f_step = curve(F)
   expect(has('sky_light_order: applied') and has('sky_light_order: on (') and count() == 1 and has('patched code is running') and has('sun.light_colors'),
          name .. ': default: applied, one sky corrected, logged')
   expect(near(light(F, 7), day) and near(light(F, 14), raw[6].value[1]) and near(light(F, 20), eve)
          and light(F, 17) < light(F, 14) and light(F, 17) > eve and f_step < 0.01,
          string.format('%s: default: full daylight from 07:00 to 14:00, dims through the afternoon (17:00 %.3f), %.3f at 20:00, largest minute step %.4f',
                        name, light(F, 17), light(F, 20), f_step))
   -- every other point parses as stock
   local s_pts, f_pts = S.celestials.sun[1], F.celestials.sun[1]
   local same_others = #s_pts == #f_pts
   for i = 1, #s_pts do
      if i ~= 5 and (s_pts[i][1] ~= f_pts[i][1] or dump(s_pts[i][2]) ~= dump(f_pts[i][2])) then same_others = false end
   end
   expect(same_others and s_pts[5][1] == 20 * 3600 and f_pts[5][1] == 7 * 3600 and dump(s_pts[5][2]) == dump(f_pts[5][2]),
          name .. ': only the fifth point\'s time changes (20:00 -> 07:00), its value stays')
   for k = 2, 4 do expect(dump(S.celestials.sun[k]) == dump(F.celestials.sun[k]), name .. ': the sun\'s other lists parse as stock (' .. k .. ')') end
   expect(dump(W.loaded[name]) == dump(L.json(TEXT[name])), name .. ': the loaded JSON is not changed')
end

-- B: skies without the slip parse exactly as stock, nothing counted ---------------------------------------------------------
for _, name in ipairs({ 'default', 'sunny', 'rain', 'blizzard', 'cloudy', 'snow_early', 'sunny_chilly' }) do
   world({ config = OFF })
   local S = dump(load_sky(name))
   world()
   local F = dump(load_sky(name))
   expect(S == F and count() == 0, name .. ': no slip: the same parse as stock, nothing counted')
end
do   -- a list whose sunset_start legitimately follows sunrise_peak_end (no midday point) stays as it is
   world()
   local sky = L.json(TEXT.sunny)
   sky.celestials[1].light_colors = { { time = 'midnight', value = { 0, 0, 0 } }, { time = 'sunrise_peak_end', value = { 1, 1, 1 } },
                                      { time = 'sunset_start', value = { 0.5, 0.5, 0.5 } }, { time = 'sunset_end', value = { 0, 0, 0 } } }
   W.loaded.legit = sky
   W.svc:load_sky_settings_json('legit')
   expect(count() == 0, 'a sunset_start after sunrise_peak_end with no midday point after it is kept')
end

-- C: switch values, moved code, ACE's class library, the other mod ----------------------------------------------------------------------
world({ config = { ['mods.stonehearth_expanded_bugfix.sky_light_order'] = 'off' } })
expect(has('sky_light_order: NOT applied (off (mods.stonehearth_expanded_bugfix.sky_light_order = false; default true))'), 'off when set "off"')
world({ config = { ['mods.stonehearth_expanded_bugfix.sky_light_order'] = 'maybe' } })
expect(has('sky_light_order: applied') and has('setting mods.stonehearth_expanded_bugfix.sky_light_order = maybe is not a switch value'), '"maybe": the default (on), one log line')
world({ moved = true })
expect(has('sky_light_order: NOT applied (SkyRenderer:parse_sky_settings is not the stock one')
       and has('; held by stonehearth/' .. SKY_FILE .. ':143-176)'), 'moved code: not applied, the holder named')
do   -- runner 8 (2026-12-05): a second load of this client in the same Lua state finds our own wrapper: in place, not doubled
   world()
   local first = W.SR.parse_sky_settings
   W.log = {}; _G.stonehearth_expanded_bugfix_client = nil   -- (a fresh run of the client script; the classes stay)
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_client.lua'))()
   for _, l in ipairs(W.listeners) do if l.obj == radiant and l.ev == 'radiant:required_loaded' then l.fn() end end
   local F = load_sky('snow')
   expect(has('sky_light_order: on (already in place from an earlier load of this client)') and has('sky_light_order: applied')
          and not has('sky_light_order: NOT applied') and W.SR.parse_sky_settings == first and curve(F) < 0.01,
          'second load in the same client: our wrapper counts as in place (applied), not wrapped twice, snow dims without a step (' .. table.concat(W.log, ' / ') .. ')')
   -- another function over ours: not ours any more -> NOT applied, the holder named
   world()
   W.SR.parse_sky_settings = assert(loadstring('return function(self, s) return s end', '@other_mod/sky.lua'))()
   W.log = {}; _G.stonehearth_expanded_bugfix_client = nil   -- (a fresh run of the client script; the classes stay)
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_client.lua'))()
   for _, l in ipairs(W.listeners) do if l.obj == radiant and l.ev == 'radiant:required_loaded' then l.fn() end end
   expect(has('sky_light_order: NOT applied (SkyRenderer:parse_sky_settings is not the stock one') and has('held by other_mod/sky.lua:1-1)'),
          'another function in the slot: NOT applied, its file named')
end
do
   world({ class = 'ace' })
   local F = load_sky('snow')
   expect(has('sky_light_order: applied') and count() == 1 and near(light(F, 20), L.json(TEXT.snow).celestials[1].light_colors[7].value[1]) and curve(F) < 0.01,
          'ACE\'s class library: applied, snow dims without a step')
end
do
   world()
   local plain = dump(load_sky('snow'))
   world({ other_mod = true })
   local with_other = load_sky('snow')
   expect(has('sky_light_order: applied') and count() == 0 and dump(with_other) == plain,
          'the other mod\'s wrapper in place: ours applies, finds nothing more to change, the same sky (both set the same label)')
   local rc = load_sky('rain_chilly')
   expect(count() == 0 and curve(rc) < 0.01, 'the other mod\'s wrapper: chilly rain also corrected once')
end

if fails > 0 then error(fails .. ' check(s) FAILED') end
print('PASS sky_light_order')

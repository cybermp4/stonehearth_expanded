-- Offline test for stonehearth_expanded_bugfix_client.lua ambient_same_track (the other mod (0.99.1) comparison the twin), on the real
-- stock 1.1.0.949 services/client/sound/sound_service.lua loaded under its real name. Sound:_update_music_channel keeps
-- the playing track only for the very same entry table; the clock recommends a weather's "day" entry by day and its
-- "night" entry by night, and for blizzard (and other weathers) the two are equal but separate tables (the entries below
-- are blizzard's from stock data/sounds/sound_constants.json), so stock starts the sound again at each day / night change.
-- Checked: switch off = stock (a new start for an equal entry), default = the track is kept; an entry that differs, the
-- first entry and a playlist start as in stock; ACE: stands down; the other mod: applies unless its fix holds the slot; a changed span: NOT applied.
-- Usage: luarun.exe <lua dll> stock_other0991_client_test.lua <stock stonehearth dir> <stonehearth_expanded_bugfix_client.lua> [mutation]
--   mutation ambient_equal: equal entries are not recognised (must FAIL)
local K, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SOUND_FILE = 'services/client/sound/sound_service.lua'
local SOUND_SRC = read(K .. '/' .. SOUND_FILE)
local MOD_SRC = read(MOD_PATH)
if MUTATION == 'ambient_equal' then
   local from = 'and same(current_info, info, 1) then'
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply')
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. 'and false then' .. MOD_SRC:sub(e + 1)
elseif MUTATION then error('unknown mutation ' .. tostring(MUTATION)) end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then cls.__init(o, ...) end; return o end })
end
local LOGGER = setmetatable({}, { __index = function() return function(self) return self end end })

local W
local function world(opts)
   opts = opts or {}
   W = { log = {}, config = opts.config or {}, played = {}, listeners = {} }
   _G.stonehearth_expanded_bugfix_client, _G.aoc, _G.stonehearth_ace = nil, opts.other_mod, opts.ace and {} or nil
   _G.class = class
   _G.require = function() return {} end
   _G._radiant = {
      math = { get_default_rng = function() return { get_int = function(_, a) return a end } end },
      audio = { TrackInfo = function(volume, loop, fade, track) return { volume = volume, loop = loop, fade = fade, track = track } end,
                play_music = function(channel, ti) W.played[#W.played + 1] = 'play ' .. channel .. ' ' .. tostring(ti.track) end,
                queue_music = function(channel, ti) W.played[#W.played + 1] = 'queue ' .. channel .. ' ' .. tostring(ti.track) end },
   }
   _G.radiant = {
      log = { create_logger = function() return LOGGER end,
              write_ = function(cat, _, text) if cat == 'stonehearth_expanded_bugfix' then W.log[#W.log + 1] = text end end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) W.listeners[#W.listeners + 1] = { obj = obj, ev = ev, fn = b and function(...) return b(a, ...) end or a } end },
      entities = {},
   }
   W.Sound = assert(loadstring((opts.moved and '\n' or '') .. SOUND_SRC, '@stonehearth/' .. SOUND_FILE))()
   radiant.mods = { require = function(p) if p == 'stonehearth.services.client.sound.sound_service' then return W.Sound end return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_client.lua'))()
   for _, l in ipairs(W.listeners) do if l.obj == radiant and l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function blizzard()   -- stock sound_constants.json ambient.blizzard.day / .night (equal, separate tables)
   return { track = { 'stonehearth:ambient:blizzard' }, loop = true, fade_in = 2000, volume = 30 }
end
local function run(cfg)
   world({ config = cfg })
   local s = setmetatable({ _current_music_info = {}, _log = LOGGER, _constants = { default_fade_in = 0 } }, W.Sound)
   local day, night, empty1, empty2 = blizzard(), blizzard(), { '' }, { '' }
   local cloudy_night = { track = { 'stonehearth:ambient:amb_asc_summer_night_01', 'stonehearth:ambient:amb_asc_summer_night_02' }, loop = true, fade_in = 2000, volume = 35 }
   local louder = blizzard(); louder.volume = 35
   local steps = { { 'ambient', day }, { 'ambient', day }, { 'ambient', night }, { 'ambient', blizzard() }, { 'ambient', louder },
                   { 'ambient', cloudy_night }, { 'ambient', empty1 }, { 'ambient', empty2 },
                   { 'music', { playlist = { { track = 'a' }, { track = 'b' } } } }, { 'music', { playlist = { { track = 'a' }, { track = 'b' } } } },
                   { 'music', { playlist = { { track = 'a' }, { track = 'c' } } } } }
   local plays = {}
   for i, st in ipairs(steps) do
      local before = #W.played
      s:_update_music_channel(st[1], st[2])
      plays[i] = #W.played - before
      expect(s._current_music_info[st[1]] == st[2], 'the entry given is the current one afterwards (step ' .. i .. ')')
   end
   local c = rawget(stonehearth_expanded_bugfix_client, '_ambient_same_track')
   return { plays = table.concat(plays, ','), kept = c and c.kept or 0 }
end
local S, F = run({ ['mods.stonehearth_expanded_bugfix.ambient_same_track'] = false }), run({})
-- steps: day (start), day again (same table), night (equal), equal again, louder (differs), cloudy night (differs),
-- { '' } (differs), another { '' } (equal), a playlist (2 tracks), an equal playlist, a different playlist
expect(S.plays == '1,0,1,1,1,1,1,1,2,2,2', 'stock: a new start for every equal entry: ' .. S.plays)
expect(F.plays == '1,0,0,0,1,1,1,0,2,0,2' and F.kept == 4, 'fixed: an equal entry keeps the track: ' .. F.plays .. ' (kept ' .. F.kept .. ')')
expect(has('ambient_same_track: on') and has('ambient_same_track: applied') and has('ambient_same_track: patched code is running'), 'default: applied, logged')
world({ config = { ['mods.stonehearth_expanded_bugfix.ambient_same_track'] = 'off' } })
expect(has('ambient_same_track: NOT applied (off (mods.stonehearth_expanded_bugfix.ambient_same_track = false; default true)'), 'off when set "off"')
world({ moved = true })
expect(has('ambient_same_track: NOT applied (Sound._update_music_channel is not the stock one'), 'stands down on moved code')
world({ ace = true })
expect(has('ambient_same_track: NOT applied (ACE is installed'), 'stands down with ACE')
world({ other_mod = {} })
expect(has('ambient_same_track: applied'), 'the other mod installed, its fix not in the slot: applied (best-of; other_best_of_test has the stand-in cases)')

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end

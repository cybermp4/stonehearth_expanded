-- Offline test for combat_music_hold (stonehearth_expanded_bugfix client, stock games) and combat_music_hold_ace (stonehearth_expanded_ace client
-- PATCH 27, ACE games); opt-in, audio; catalogue B11 / AOC README V-804. Loads the REAL stock client sound_service.lua
-- (1.1.0.949) and the REAL ACE 0.9.6.21b ace_sound_service.lua, with the game's real sound constants (stock JSON, plus
-- ACE's mixinto for the ACE runs); _radiant.audio is recorded, frames (_change_music) and real time are driven by hand.
--  A. stock, a raid with a 5 s pause (last visible raider dead, the next group engages): stock fades the combat music
--     out and starts the playlist again (combat_start played twice, the "combat finished" stinger in between)
--  B. fixed (20 s hold): the playlist starts once, no stinger in the pause; after the last fight it fades out 20 s later
--     (silent track, stinger, the town music back), exactly stock's fade-out
--  C. stock: a fight that resumes within the 0.5 s fade loses its combat music to stock's fade timer; fixed: it keeps it
--  D. hold in seconds (5): a 10 s pause fades and restarts as stock does
--  E-G. the same for ACE (its 0.109 / 0.11 marks, the kingdom playlist, an encounter's combat track); ACE's own
--     "recommend_combat_music" log line is kept
--  H. stock fix off by default, ACE fix on by default (off when set to 0); the stock fix stands down under ACE; a changed
--     function: not applied
--  I. stock and ACE, fixed: the fight ends, then a hostile that does not fight comes into view (threat 20, in_combat off)
--     before the hold runs out: the music still fades out at the end of the hold (unfixed stock / ACE had faded out at
--     once); also the hold values (true / 1 = 20 s, 30 = 30 s, 0.5 / 0 / text = off)
-- Usage: luarun.exe <lua dll> combat_music_hold_test.lua <stock sound_service.lua> <ACE ace_sound_service.lua>
--        <stock sound_constants.json> <ACE sound_constants.json> <stonehearth_expanded_bugfix_client.lua> <stonehearth_expanded_ace_client.lua>
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'music_test_lib.lua')
local SOUND_SRC, ACE_SRC = L.read(arg[1]), L.read(arg[2])
-- ACE 0.9.6.22's fade timer has its own _combat_started check (a fight resumed in the 0.5 s fade keeps its music there)
local ACE_RESUME_FIXED = ACE_SRC:find('if self._combat_started then', 1, true) ~= nil
local STOCK_JSON, ACE_JSON = L.read(arg[3]), L.read(arg[4])
local BUGFIX_SRC, ACEFIX_SRC = L.read(arg[5]), L.read(arg[6])
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W
local function world(opts)
   W = { log = {}, plays = {}, sounds = {}, errors = {}, cfg = opts.cfg or {} }
   W.E, W.C = L.events(), L.clock()
   W.constants = L.json(STOCK_JSON)
   if opts.ace then
      L.mixin(W.constants, L.json(ACE_JSON))
   end
   _G.class = L.class
   _G.stonehearth_ace = opts.ace and {} or nil
   _G.stonehearth_expanded_bugfix_client, _G.stonehearth_expanded_ace_client = nil, nil
   _G._host = { get_realtime = function() return W.C.now / 1000 end }
   _G._radiant = {
      math = { get_default_rng = function() return { get_int = function(_, a) return a end } end },
      client = { get_current_ui_screen = function() return 'game_screen' end,
                 trace_render_frame = function() return { on_frame_start = function(self) return self end } end,
                 get_player_id = function() return 'player_1' end },
      audio = {
         play_music = function(channel, ti) W.plays[#W.plays + 1] = { op = 'play', channel = channel, track = ti.track, t = W.C.now } end,
         queue_music = function(channel, ti) W.plays[#W.plays + 1] = { op = 'queue', channel = channel, track = ti.track, t = W.C.now } end,
         TrackInfo = function(volume, loop, fade, track, list) return { volume = volume, loop = loop, fade = fade, track = track, list = list } end,
      },
      call = function(name, arg1)
         if name == 'radiant:play_sound' then W.sounds[#W.sounds + 1] = arg1 end
         return { done = function(self) return self end, fail = function(self) return self end }
      end,
      call_obj = function() return { done = function(self) return self end } end,
   }
   local Sound
   _G.require = function(p)
      if p == 'stonehearth.lib.algorithms.weighted_set' then
         return function() return { add = function() end, choose_random = function() return 'rooster' end } end
      end
      if p == 'stonehearth.services.client.sound.sound_service' then return Sound end
      error('unexpected require ' .. tostring(p))
   end
   _G.radiant = {
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end,
              create_logger = function()
                 local lg = L.nolog()
                 lg.error = function(_, fmt, ...) W.errors[#W.errors + 1] = string.format(fmt, ...) end
                 return lg
              end },
      resources = { load_json = function(uri)
         if uri == 'stonehearth:data:sound_constants' then return W.constants end
         return { event_times = { sunrise_start = 6, sunrise_end = 7, sunset_start = 19, sunset_end = 20 } }
      end },
      util = { get_global_config = function(k, d) local v = W.cfg[k]; if v == nil then return d end return v end,
               table_tostring = function(t) return tostring(t) end },
      events = { listen = W.E.listen, trigger = W.E.trigger },
      set_realtime_timer = function(_, ms, fn) return W.C.set(ms, fn) end,
      set_realtime_interval = function(_, ms, fn) return W.C.set(ms, fn, true) end,
      mods = { require = function(p) assert(p == 'stonehearth.services.client.sound.sound_service'); return Sound end },
   }
   Sound = assert(loadstring(opts.sound_src or SOUND_SRC, '@stonehearth/services/client/sound/sound_service.lua'))()
   if opts.ace then
      local Ace = assert(loadstring(opts.ace_src or ACE_SRC, '@stonehearth_ace/monkey_patches/ace_sound_service.lua'))()
      for k, v in pairs(Ace) do if k ~= '__index' then Sound[k] = v end end
   end
   W.Sound = Sound
   if opts.fix == 'stock' then
      assert(loadstring(BUGFIX_SRC, '@stonehearth_expanded_bugfix/stonehearth_expanded_bugfix_client.lua'))()
      W.applied = stonehearth_expanded_bugfix_client._fixes.combat_music_hold()
   elseif opts.fix == 'ace' then
      assert(loadstring(ACEFIX_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_client.lua'))()
      W.applied = stonehearth_expanded_ace_client.combat_music_hold_ace()
   end
   local s = setmetatable({}, Sound)
   s.__saved_variables = { get_data = function() return {} end }
   s:initialize()
   s._kingdom = 'stonehearth:kingdoms:ascendancy'
   -- the town's music, as the clock recommends it (any track; priority 0 like the tier tracks)
   s:recommend_game_music('clock', 'music', { track = 'town:day_track', loop = true })
   W.s = s
   s:_change_music(0)
   W.plays = {}
   return s
end

local COMBAT_START = 'stonehearth:music:combat_start'
local function threat(level, in_combat)
   W.s:_on_threat_changed({ threat_level = level, in_combat = in_combat })
   W.s:_change_music(W.C.now)
end
local function wait(ms)
   local step = 100
   local done = 0
   while done < ms do
      local d = math.min(step, ms - done)
      W.C.advance(d)
      W.s:_change_music(W.C.now)
      done = done + d
   end
end
local function count(track)
   local n = 0
   for _, p in ipairs(W.plays) do if p.op == 'play' and p.track == track then n = n + 1 end end
   return n
end
local function last_play()
   for i = #W.plays, 1, -1 do if W.plays[i].op == 'play' and W.plays[i].channel == 'music' then return W.plays[i].track end end
end
local function stingers()
   local n = 0
   for _, s in ipairs(W.sounds) do if s == W.constants.sounds.combat_finished_sound then n = n + 1 end end
   return n
end
local function current_is_combat()
   local cur = W.s._current_music_info.music
   return cur ~= nil and cur.playlist ~= nil
end

-- the raid: fight 30 s, everything in view dead, 5 s later the next group engages, fight 20 s, over
local function raid(fight, low, pause_ms)
   threat(fight, true); wait(30000)
   threat(0, false); wait(pause_ms)
   threat(fight, true); wait(20000)
   threat(0, false)
end

-- A: stock
world({})
raid(60, 0, 5000)
wait(1000)
L.expect(count(COMBAT_START) == 2, 'A: stock restarts the playlist after the 5 s pause (' .. count(COMBAT_START) .. ')')
L.expect(stingers() == 2, 'A: stock plays the stinger in the pause and at the end (' .. stingers() .. ')')
L.expect(last_play() == 'town:day_track', 'A: the town music is back at the end')
print('A ok (stock: a 5 s pause in a raid -> combat_start twice, stinger in the pause)')

-- B: fixed, stock game
world({ fix = 'stock', cfg = { ['mods.stonehearth_expanded_bugfix.combat_music_hold'] = true } })
L.expect(W.applied == nil, 'B: applied: ' .. tostring(W.applied), W.log)
raid(60, 0, 5000)
L.expect(count(COMBAT_START) == 1, 'B: one start of the playlist (' .. count(COMBAT_START) .. ')')
L.expect(stingers() == 0 and current_is_combat(), 'B: still the combat music, no stinger yet')
wait(19000)
L.expect(current_is_combat() and stingers() == 0, 'B: held for 20 s')
wait(1500)
L.expect(stingers() == 1 and last_play() == 'town:day_track', 'B: then stock fade-out: stinger, town music (' .. stingers() .. ', ' .. tostring(last_play()) .. ')')
L.expect(L.has(W.log, 'combat_music_hold: the fight resumed within 20 s, the combat track keeps playing (1 times)'), 'B: resume logged', W.log)
print('B ok (fixed: one start, held 20 s after the last fight, then stock fade-out)')

-- C: resume during the 0.5 s fade
world({})
threat(60, true); wait(5000)
threat(0, false); wait(200)
threat(60, true); wait(1000)
L.expect(not current_is_combat(), 'C: stock: the fade timer took the combat music away during the fight')
world({ fix = 'stock', cfg = { ['mods.stonehearth_expanded_bugfix.combat_music_hold'] = 1 } })
threat(60, true); wait(5000)
threat(0, false); wait(20000)                -- the hold runs out: fade-out starts
L.expect(count('') >= 1, 'C: fade-out started (silent track)')
wait(200)
threat(60, true); wait(1000)
L.expect(current_is_combat() and stingers() == 0, 'C: fixed: the resumed fight keeps its combat music, no stinger')
print('C ok (stock: a fight resumed in the 0.5 s fade loses its music; fixed: kept)')

-- D: hold 5 s
world({ fix = 'stock', cfg = { ['mods.stonehearth_expanded_bugfix.combat_music_hold'] = 5 } })
raid(60, 0, 10000)
L.expect(count(COMBAT_START) == 2 and stingers() == 1, 'D: a 10 s pause with a 5 s hold fades and restarts as stock')
print('D ok (hold in seconds)')

-- E: ACE stock behaviour
world({ ace = true })
raid(60, 0, 5000)
wait(1000)
L.expect(count(COMBAT_START) == 2 and stingers() == 2, 'E: ACE restarts the playlist after the 5 s pause (' .. count(COMBAT_START) .. ', ' .. stingers() .. ')')
L.expect(L.has(W.errors, 'recommend_combat_music: nil; in_combat = true, threat_level = 60'), 'E: ACE log line', W.errors)
print('E ok (ACE: the same restart)')

-- F: ACE fixed
world({ ace = true, fix = 'ace', cfg = { ['mods.stonehearth.stonehearth_expanded_combat_music_hold'] = 1 } })
L.expect(W.applied == nil, 'F: applied: ' .. tostring(W.applied), W.log)
raid(60, 0, 5000)
L.expect(count(COMBAT_START) == 1 and current_is_combat(), 'F: one start (' .. count(COMBAT_START) .. ')')
wait(21000)
L.expect(stingers() == 1 and last_play() == 'town:day_track', 'F: ACE fade-out after the hold')
L.expect(L.has(W.errors, 'recommend_combat_music: nil; in_combat = true, threat_level = 60, combat_started = nil'), 'F: ACE log line kept', W.errors)
L.expect(L.has(W.log, 'combat_music_hold_ace: the fight resumed within 20 s'), 'F: resume logged', W.log)
-- an encounter's combat track (ACE's override), and threat between the marks: 0.1 keeps holding, then fades
world({ ace = true, fix = 'ace', cfg = { ['mods.stonehearth.stonehearth_expanded_combat_music_hold'] = 1 } })
local special = W.constants.music.combat.special.something_banging
W.s:recommend_combat_music(special)
threat(20, true); wait(3000)
L.expect(last_play() == special.track[1], 'F: the encounter track plays')
threat(0.1, false); wait(5000)
threat(20, true); wait(1000)
L.expect(count(special.track[1]) == 1, 'F: the encounter track is not restarted by a pause')
print('F ok (ACE fixed: one start, held, ACE fade-out; encounter track kept)')

-- G: ACE resume in the fade
world({ ace = true })
threat(60, true); wait(5000)
threat(0, false); wait(200)
threat(60, true); wait(1000)
if ACE_RESUME_FIXED then
   L.expect(current_is_combat(), 'G: ACE 0.9.6.22: its own check keeps the music of a fight resumed in the fade')
else
   L.expect(not current_is_combat(), 'G: ACE: the fade timer took the combat music away during the fight')
end
world({ ace = true, fix = 'ace', cfg = { ['mods.stonehearth.stonehearth_expanded_combat_music_hold'] = 1 } })
threat(60, true); wait(5000)
threat(0, false); wait(20000); wait(200)
threat(60, true); wait(1000)
L.expect(current_is_combat(), 'G: ACE fixed: kept')
print('G ok (ACE: fight resumed in the fade keeps its music when fixed' .. (ACE_RESUME_FIXED and '; ACE 0.9.6.22 keeps it on its own' or '') .. ')')

-- H: off / stands down
world({ fix = 'stock' })
L.expect(W.applied == nil, 'H: stock applied by default (since 2026-11-22): ' .. tostring(W.applied), W.log)
world({ fix = 'stock', cfg = { ['mods.stonehearth_expanded_bugfix.combat_music_hold'] = false } })
L.expect(type(W.applied) == 'string' and W.applied:find('off (mods.stonehearth_expanded_bugfix.combat_music_hold = false; default true', 1, true), 'H: stock off when set false: ' .. tostring(W.applied))
world({ fix = 'ace', ace = true })
L.expect(W.applied == nil, 'H: ACE applied by default: ' .. tostring(W.applied), W.log)
world({ fix = 'ace', ace = true, cfg = { ['mods.stonehearth.stonehearth_expanded_combat_music_hold'] = 0 } })
L.expect(type(W.applied) == 'string' and W.applied:find('off (mods.stonehearth.stonehearth_expanded_combat_music_hold = 0; default 1', 1, true), 'H: ACE off when set to 0: ' .. tostring(W.applied))
world({ ace = true, fix = 'stock', cfg = { ['mods.stonehearth_expanded_bugfix.combat_music_hold'] = true } })
L.expect(type(W.applied) == 'string' and W.applied:find('ACE is installed', 1, true), 'H: the stock fix stands down under ACE: ' .. tostring(W.applied))
world({ fix = 'ace', cfg = { ['mods.stonehearth.stonehearth_expanded_combat_music_hold'] = 1 } })   -- no ACE functions
L.expect(type(W.applied) == 'string' and W.applied:find('not the ACE 0.9.6.21b one', 1, true), 'H: ACE fix without ACE: ' .. tostring(W.applied))
world({ fix = 'stock', sound_src = '\n' .. SOUND_SRC, cfg = { ['mods.stonehearth_expanded_bugfix.combat_music_hold'] = true } })
L.expect(type(W.applied) == 'string' and W.applied:find('not the stock one', 1, true), 'H: moved stock function: ' .. tostring(W.applied))
world({ ace = true, fix = 'ace', ace_src = '\n' .. ACE_SRC, cfg = { ['mods.stonehearth.stonehearth_expanded_combat_music_hold'] = 1 } })
L.expect(type(W.applied) == 'string' and W.applied:find('not the ACE 0.9.6.21b one', 1, true), 'H: moved ACE function: ' .. tostring(W.applied))
print('H ok (stock off by default, ACE on by default / off when set to 0; stands down under ACE and on moved functions)')

-- I: a non-fighting hostile in view when the hold runs out
local function hostile_in_view_case(opts, label)
   world(opts)
   threat(60, true); wait(5000)
   threat(0, false); wait(5000)                 -- the fight is over: hold (or fade at once when unfixed)
   threat(20, false); wait(16000)               -- a goblin worker comes into view, nobody fights
   return stingers(), last_play()
end
local st, lp = hostile_in_view_case({}, 'stock')
L.expect(st == 1 and lp == 'town:day_track', 'I: unfixed stock faded at once and stays faded (' .. st .. ', ' .. tostring(lp) .. ')')
st, lp = hostile_in_view_case({ fix = 'stock', cfg = { ['mods.stonehearth_expanded_bugfix.combat_music_hold'] = true } }, 'stock fixed')
L.expect(st == 1 and lp == 'town:day_track' and not current_is_combat(), 'I: stock fixed: fades at the end of the hold although a hostile is in view (' .. st .. ', ' .. tostring(lp) .. ')')
st, lp = hostile_in_view_case({ ace = true }, 'ace')
L.expect(st == 1 and lp == 'town:day_track', 'I: unfixed ACE faded at once (' .. st .. ')')
st, lp = hostile_in_view_case({ ace = true, fix = 'ace', cfg = { ['mods.stonehearth.stonehearth_expanded_combat_music_hold'] = 1 } }, 'ace fixed')
L.expect(st == 1 and lp == 'town:day_track' and not current_is_combat(), 'I: ACE fixed: fades at the end of the hold although a hostile is in view (' .. st .. ', ' .. tostring(lp) .. ')')
world({ fix = 'stock' })
local hs = stonehearth_expanded_bugfix_client._hold_seconds
L.expect(hs(true) == 20 and hs(1) == 20 and hs(30) == 30 and hs(0.5) == nil and hs(0) == nil and hs('x') == nil and hs(false) == nil, 'I: stock hold values')
world({ ace = true, fix = 'ace' })
hs = stonehearth_expanded_ace_client._hold_seconds
L.expect(hs(true) == 20 and hs(1) == 20 and hs(30) == 30 and hs(0.5) == nil and hs(0) == nil and hs('x') == nil, 'I: ACE hold values')
print('I ok (a hostile in view but not fighting does not keep the held music on; hold values)')
print('ALL OK')

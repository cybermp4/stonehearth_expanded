-- Offline test for stonehearth_expanded_ace celebration_music (PATCH 29, opt-in, audio; the Firstbloom celebration music found
-- 2026-11-20). Uses the REAL ACE 0.9.6.21b ace_town_upgrade_encounter.lua (_start_music), ACE's real celebration
-- encounter files (their custom_music keys), the game's real sound constants (stock JSON + ACE's mixinto) and the REAL
-- stock client sound_service.lua path for server tracks (sound_service.lua:98-113: the client looks the key up in the
-- sound constants and recommends that music, or nothing); the server side is the stock music_call_handler.lua datastore.
--  A. ACE as shipped: Firstbloom's 'firstbloom_celebration' is in neither constants file, so the client clears the server
--     track and the celebration has no music of its own; Frostfeast's and Candledark's celebrations play their tracks;
--     a town-tier celebration (no custom_music) plays the stock 'celebration' track
--  B. fixed: Firstbloom plays the default celebration track (logged once); the others are unchanged
--  C. on by default; off when set to 0 (the load line lists the missing key); a changed function: not applied
-- Usage: luarun.exe <lua dll> celebration_music_test.lua <ACE ace_town_upgrade_encounter.lua> <stock sound_service.lua>
--        <stock sound_constants.json> <ACE sound_constants.json> <ACE gm campaigns dir> <stonehearth_expanded_ace_server.lua>
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'music_test_lib.lua')
local TUE_SRC, SOUND_SRC = L.read(arg[1]), L.read(arg[2])
local STOCK_JSON, ACE_JSON, CAMPAIGNS, MOD_SRC = L.read(arg[3]), L.read(arg[4]), arg[5], L.read(arg[6])
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local CELEBRATIONS = {
   firstbloom = '/firstbloom/arcs/trigger/encounters/firstbloom_celebration.json',
   frostfeast = '/frostfeast_ace/arcs/trigger/encounters/frostfeast_celebration.json',
   candledark = '/candledark_ace/arcs/trigger/encounters/story_completed_celebration.json',
}
local W
local function world(opts)
   W = { log = {}, cfg = opts.cfg or {} }
   W.E = L.events()
   W.constants = L.mixin(L.json(STOCK_JSON), L.json(ACE_JSON))
   _G.class = L.class
   local tracker = { data = {} }
   function tracker:get_data() return self.data end
   function tracker:trace() local t = {}; function t:on_changed(f) tracker.cb = f; return t end; return t end
   W.tracker = tracker
   local TUE = {}
   _G.require = function(p)
      if p == 'stonehearth.services.server.game_master.controllers.encounters.town_upgrade_encounter' then return TUE end
      if p == 'stonehearth.lib.algorithms.weighted_set' then return function() return { add = function() end } end end
      error('unexpected require ' .. tostring(p))
   end
   _G._radiant = {
      math = { get_default_rng = function() return {} end },
      client = { get_current_ui_screen = function() return 'game_screen' end,
                 trace_render_frame = function() return { on_frame_start = function(self) return self end } end },
      call = function(name)
         local p = {}
         function p:done(cb)
            if name == 'stonehearth:get_requested_track_datastore' then cb({ tracker = tracker }) end
            return p
         end
         return p
      end,
   }
   _G.radiant = {
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = function() return L.nolog() end },
      events = { listen = W.E.listen, trigger = W.E.trigger },
      resources = { load_json = function(uri)
         if uri == 'stonehearth:data:sound_constants' then return W.constants end
         return { event_times = {} }
      end },
      util = { get_global_config = function(k, d) local v = W.cfg[k]; if v == nil then return d end return v end },
      set_realtime_interval = function() return { destroy = function() end } end,
      mods = { require = function(p)
         assert(p == 'stonehearth.services.server.game_master.controllers.encounters.town_upgrade_encounter', p)
         return TUE
      end },
   }
   -- ACE's monkey patch on the stock class (the test only needs _start_music)
   local Ace = assert(loadstring(opts.tue_src or TUE_SRC, '@stonehearth_ace/monkey_patches/ace_town_upgrade_encounter.lua'))()
   for k, v in pairs(Ace) do if k ~= '__index' then TUE[k] = v end end
   W.TUE = TUE
   -- server: stock music_call_handler.lua (the client's datastore gets the last request's track)
   radiant.events.listen(radiant, 'stonehearth:request_music_track', function(e)
      tracker.data = { track = e.track }
      if tracker.cb then tracker.cb() end
   end)
   -- client: the real stock sound service (its server-track trace is set up at server_ready)
   local Sound = assert(loadstring(SOUND_SRC, '@stonehearth/services/client/sound/sound_service.lua'))()
   local s = setmetatable({}, Sound)
   s.__saved_variables = { get_data = function() return {} end }
   s:initialize()
   radiant.events.trigger(radiant, 'radiant:client:server_ready')
   W.s = s
   if opts.fix ~= false then
      _G.stonehearth_expanded_ace = nil
      assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
      W.applied = stonehearth_expanded_ace._fixes.celebration_music()
   end
end
local function custom_music(event)
   local json = L.json(L.read(CAMPAIGNS .. CELEBRATIONS[event]))
   return json.town_upgrade_info.custom_music
end
-- a celebration's stage start (town_upgrade_encounter.lua: _start_music) -> what the client recommends for 'server'
local function celebrate(custom)
   local enc = setmetatable({ _sv = { _info = { custom_music = custom }, ctx = { player_id = 'player_1' } } }, { __index = W.TUE })
   enc:_start_music()
   return W.s._screens.game_screen.music.server
end
local function track_of(info) return info and (type(info.track) == 'table' and info.track[1] or info.track) end

-- A
world({ fix = false })
L.expect(custom_music('firstbloom') == 'firstbloom_celebration', 'A: Firstbloom asks for firstbloom_celebration')
L.expect(W.constants.music.firstbloom_celebration == nil, 'A: which the sound constants do not have')
L.expect(celebrate(custom_music('firstbloom')) == nil, 'A: Firstbloom: no music of its own (the server track is cleared)')
L.expect(track_of(celebrate(custom_music('frostfeast'))) == 'stonehearth_ace:music:ace_gwriterstudio_frostfeast_celebration_1', 'A: Frostfeast plays its track')
L.expect(track_of(celebrate(custom_music('candledark'))) == 'stonehearth_ace:music:ace_gwriterstudio_candledark_celebration_1', 'A: Candledark plays its track')
L.expect(track_of(celebrate(nil)) == 'stonehearth:music:celebration', 'A: a town-tier celebration plays the stock track')
print('A ok (ACE: Firstbloom celebration silent of its own; Frostfeast / Candledark / town tier play)')

-- B
world({ cfg = { ['mods.stonehearth.stonehearth_expanded_celebration_music'] = 1 } })
L.expect(W.applied == nil, 'B: applied: ' .. tostring(W.applied), W.log)
L.expect(L.has(W.log, 'celebration_music: on; ACE celebration music keys missing from the sound constants: firstbloom_celebration'), 'B: load line', W.log)
L.expect(track_of(celebrate(custom_music('firstbloom'))) == 'stonehearth:music:celebration', 'B: Firstbloom plays the default celebration track')
celebrate(custom_music('firstbloom'))
local n = 0
for _, l in ipairs(W.log) do if l:find('firstbloom_celebration is not in the sound constants', 1, true) then n = n + 1 end end
L.expect(n == 1, 'B: logged once (' .. n .. ')', W.log)
L.expect(track_of(celebrate(custom_music('frostfeast'))) == 'stonehearth_ace:music:ace_gwriterstudio_frostfeast_celebration_1', 'B: Frostfeast unchanged')
L.expect(track_of(celebrate(custom_music('candledark'))) == 'stonehearth_ace:music:ace_gwriterstudio_candledark_celebration_1', 'B: Candledark unchanged')
L.expect(track_of(celebrate(nil)) == 'stonehearth:music:celebration', 'B: town tier unchanged')
print('B ok (fixed: Firstbloom -> the default celebration track; the others unchanged)')

-- C
world({})
L.expect(W.applied == nil and L.has(W.log, 'celebration_music: on; ACE celebration music keys missing from the sound constants: firstbloom_celebration'), 'C: applied by default: ' .. tostring(W.applied), W.log)
world({ cfg = { ['mods.stonehearth.stonehearth_expanded_celebration_music'] = 0 } })
L.expect(type(W.applied) == 'string' and W.applied:find('off (mods.stonehearth.stonehearth_expanded_celebration_music = 0; default 1)', 1, true) and W.applied:find('missing from the sound constants: firstbloom_celebration', 1, true), 'C: off: ' .. tostring(W.applied))
world({ tue_src = '\n' .. TUE_SRC, cfg = { ['mods.stonehearth.stonehearth_expanded_celebration_music'] = 1 } })
L.expect(type(W.applied) == 'string' and W.applied:find('not the ACE 0.9.6.21b one', 1, true), 'C: moved: ' .. tostring(W.applied))
print('C ok (on by default; off when set to 0, missing key logged; stands down on a changed function)')
print('ALL OK')

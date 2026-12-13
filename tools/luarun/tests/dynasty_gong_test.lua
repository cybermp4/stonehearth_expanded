-- Offline test for stonehearth_expanded_ace dynasty_gong (PATCH 28, opt-in, audio; catalogue B11 / ). Loads the REAL
-- ACE 0.9.6.21b data/transform/dynasty_gong/transform_dynasty_gong.lua through a radiant.mods.load_script stand-in that
-- shares one table per script (as the engine does; the game log line of the patch says whether it does), with the stock
-- server music path (music_call_handler.lua: the last 'stonehearth:request_music_track' per player is the server track),
-- a 12 h calendar timer, a game clock that starts at 08:00, and a gong entity whose get_player_id returns '' once it is
-- destroyed (the engine's behaviour, see the stonehearth_expanded_musicprobe "destroyed entity check" line in docs\music_bugs.md).
-- The fixed cases also check the strike / end log lines with their game times (play test 2026-11-22, row 22c).
--  A. ACE: a celebration asked for 6 h after a strike is cut off by the strike's 12 h timer
--  B. ACE: a second strike 11 h after the first: the first timer ends the music 1 h into the second strike's 12 h
--  C. ACE: the gong destroyed 2 h after the strike: the timer's stop goes to player '' (no error), so the dynasty
--     track stays on for good
--  D-F. fixed: A the celebration keeps playing; B the music lasts until 12 h after the second strike; C no error, the
--     dynasty track ends at 12 h
--  G. on by default; off when set to 0 (ACE's function stays, the log says load_script shares the table); a load_script that returns a new
--     table: not applied; a changed gong script: not applied
--  I. another mod loaded first (the twin stand-in): ours takes the slot; another mod's function: not applied
--  H. play test 2026-11-22 row 22c: a strike at 08:00 still plays 6 game hours later (where the session ended) and up
--     to just before 12 h, ends at 12 h (20:00); the strike and end lines carry the game times; without a calendar date
--     the times read "?" and nothing fails
-- Usage: luarun.exe <lua dll> dynasty_gong_test.lua <ACE transform_dynasty_gong.lua> <stonehearth_expanded_ace_server.lua>
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'music_test_lib.lua')
local GONG_SRC, MOD_SRC = L.read(arg[1]), L.read(arg[2])
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local H = 3600 * 1000
local W
local function world(opts)
   W = { log = {}, track = {}, errors = {}, cfg = opts.cfg or {} }
   W.E, W.C = L.events(), L.clock()
   W.gong = assert(loadstring(opts.gong_src or GONG_SRC, '@stonehearth_ace/data/transform/dynasty_gong/transform_dynasty_gong.lua'))()
   _G.stonehearth = { calendar = { set_timer = function(_, name, duration, fn)
      assert(duration == '12h', 'unexpected duration ' .. tostring(duration))
      return W.C.set(12 * H, function()
         local ok, err = pcall(fn)
         if not ok then W.errors[#W.errors + 1] = tostring(err) end   -- the game logs a script error
      end)
   end } }
   if not opts.no_clock then   -- the stock calendar's date table (hour / minute of the game day); the game starts at 08:00
      function stonehearth.calendar:get_time_and_date()
         local minutes = 8 * 60 + math.floor(W.C.now / 60000)
         return { hour = math.floor(minutes / 60) % 24, minute = minutes % 60 }
      end
   end
   _G.radiant = {
      events = { listen = W.E.listen, trigger = W.E.trigger },
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.cfg[k]; if v == nil then return d end return v end },
      mods = { load_script = function(uri)
         assert(uri == 'stonehearth_ace:scripts:transform:dynasty_gong', uri)
         if opts.fresh_tables then
            return assert(loadstring(GONG_SRC, '@stonehearth_ace/data/transform/dynasty_gong/transform_dynasty_gong.lua'))()
         end
         return W.gong
      end },
   }
   -- the stock server music path: the client plays the last requested track of its player (nil / '' = none)
   radiant.events.listen(radiant, 'stonehearth:request_music_track', function(e)
      W.track[e.player_id] = (e.track ~= '' and e.track) or nil
   end)
   if opts.pre then opts.pre(W.gong) end
   if opts.fix ~= false then
      _G.stonehearth_expanded_ace = nil
      assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
      W.applied = stonehearth_expanded_ace._fixes.dynasty_gong()
   end
end
local function gong_entity()
   local g = { valid = true }
   function g:get_player_id()
      if not self.valid then return '' end   -- what the engine returns for a destroyed entity (probe, in game)
      return 'player_1'
   end
   return g
end
-- what transform_lib.lua:332-333 does when the gong is struck
local function strike(g) radiant.mods.load_script('stonehearth_ace:scripts:transform:dynasty_gong').transform(g, {}, nil) end
local function request(track) radiant.events.trigger(radiant, 'stonehearth:request_music_track', { player_id = 'player_1', track = track }) end
local function at(h) W.C.advance(h * H - W.C.now) end

local function celebration_case()
   local g = gong_entity()
   strike(g)
   L.expect(W.track.player_1 == 'dynasty', 'the strike plays the dynasty track')
   at(6); request('celebration')                      -- a town-tier celebration starts (it ends with its own request)
   at(12.5)
   return W.track.player_1
end
local function second_strike_case()
   local g = gong_entity()
   strike(g)
   at(11); strike(g)
   at(12.5)
   local mid = W.track.player_1
   at(23.5)
   return mid, W.track.player_1
end
local function removed_case()
   local g = gong_entity()
   strike(g)
   at(2); g.valid = false                             -- sold / destroyed
   at(12.5)
   return W.track.player_1
end

-- A-C: ACE as shipped
world({ fix = false })
L.expect(celebration_case() == nil, 'A: ACE cuts the celebration at 12 h')
print('A ok (ACE: the gong timer cuts a celebration started after the strike)')
world({ fix = false })
local mid, after = second_strike_case()
L.expect(mid == nil, 'B: ACE ends the music 1 h after the second strike')
print('B ok (ACE: the first strike ends the second strike\'s music early)')
world({ fix = false })
L.expect(removed_case() == 'dynasty' and #W.errors == 0, 'C: ACE: the stop goes to player "", the dynasty music stays (' .. tostring(W.errors[1]) .. ')')
print('C ok (ACE: a removed gong -> its stop goes to no player, the dynasty music never ends)')

-- D-F: fixed
world({ cfg = { ['mods.stonehearth.stonehearth_expanded_dynasty_gong'] = 1 } })
L.expect(W.applied == nil, 'D: applied: ' .. tostring(W.applied), W.log)
L.expect(celebration_case() == 'celebration', 'D: fixed: the celebration keeps playing')
L.expect(L.has(W.log, 'dynasty_gong: 12 h after a strike for player_1 other music was asked for meanwhile, it keeps playing (1 times)'), 'D: logged', W.log)
print('D ok (fixed: the celebration is not cut)')
world({ cfg = { ['mods.stonehearth.stonehearth_expanded_dynasty_gong'] = 1 } })
mid, after = second_strike_case()
L.expect(mid == 'dynasty' and after == nil, 'E: fixed: plays until 12 h after the second strike (' .. tostring(mid) .. ', ' .. tostring(after) .. ')')
L.expect(L.has(W.log, 'dynasty_gong: strike for player_1 at 19:00 game time; the dynasty music ends 12 game hours later, at 07:00') and
         L.has(W.log, '(2 strikes)') and
         L.has(W.log, 'dynasty_gong: 12 h after the strike for player_1 the dynasty music ends at 07:00 game time, the normal music plays again (1 times)'),
         'E: strike / end lines with game times', W.log)
print('E ok (fixed: a second strike gets its full 12 h; strike and end logged with game times)')
world({ cfg = { ['mods.stonehearth.stonehearth_expanded_dynasty_gong'] = 1 } })
L.expect(removed_case() == nil and #W.errors == 0, 'F: fixed: no error, the music ends at 12 h (' .. tostring(W.errors[1]) .. ')')
L.expect(L.has(W.log, 'dynasty_gong: patched code is running'), 'F: first-run line', W.log)
print('F ok (fixed: a removed gong ends its music at 12 h without an error)')

-- H: play test 2026-11-22 row 22c (strike at about 08:00, the session ended about 6 game hours later)
world({ cfg = { ['mods.stonehearth.stonehearth_expanded_dynasty_gong'] = 1 } })
local g = gong_entity()
strike(g)
L.expect(L.has(W.log, 'dynasty_gong: strike for player_1 at 08:00 game time; the dynasty music ends 12 game hours later, at 20:00 (about 6.5 min of unpaused normal speed) (1 strikes)'), 'H: strike line', W.log)
at(6)
L.expect(W.track.player_1 == 'dynasty' and not L.has(W.log, 'the dynasty music ends at'), 'H: 6 game hours in, the music still plays (ACE: 12 h)')
at(11.99)
L.expect(W.track.player_1 == 'dynasty', 'H: still on just before 12 h')
at(12)
L.expect(W.track.player_1 == nil and L.has(W.log, 'dynasty_gong: 12 h after the strike for player_1 the dynasty music ends at 20:00 game time'), 'H: ends at 12 h, logged', W.log)
world({ no_clock = true, cfg = { ['mods.stonehearth.stonehearth_expanded_dynasty_gong'] = 1 } })
strike(gong_entity())
at(12)
L.expect(W.track.player_1 == nil and #W.errors == 0 and L.has(W.log, 'strike for player_1 at ? game time') and L.has(W.log, 'ends at ? game time'), 'H: no calendar date: "?"', W.log)
print('H ok (row 22c: still playing 6 game hours after the strike, ends at 12 h; strike / end logged; no date -> "?")')

-- G
world({})
L.expect(W.applied == nil and not debug.getinfo(W.gong.transform, 'S').source:find('transform_dynasty_gong.lua', 1, true), 'G: applied by default: ' .. tostring(W.applied), W.log)
world({ cfg = { ['mods.stonehearth.stonehearth_expanded_dynasty_gong'] = 0 } })
L.expect(type(W.applied) == 'string' and W.applied:find('off (mods.stonehearth.stonehearth_expanded_dynasty_gong = 0; default 1)', 1, true) and W.applied:find('shares the script table: true', 1, true), 'G: off: ' .. tostring(W.applied))
local orig = W.gong.transform
L.expect(debug.getinfo(orig, 'S').source:find('transform_dynasty_gong.lua', 1, true), 'G: ACE function in place')
world({ fresh_tables = true, cfg = { ['mods.stonehearth.stonehearth_expanded_dynasty_gong'] = 1 } })
L.expect(type(W.applied) == 'string' and W.applied:find('returned a new table', 1, true), 'G: unshared tables: ' .. tostring(W.applied))
world({ gong_src = '\n' .. GONG_SRC, cfg = { ['mods.stonehearth.stonehearth_expanded_dynasty_gong'] = 1 } })
L.expect(type(W.applied) == 'string' and W.applied:find('not the ACE 0.9.6.21b one', 1, true), 'G: moved: ' .. tostring(W.applied))
print('G ok (on by default; off when set to 0; stands down)')

-- I (2026-12-12): another mod loaded first holds transform with its fix (a stand-in: our own function in a chunk named like
-- the other mod's file, which only counts its calls): ours takes the slot and fixes as in D; another mod's function: not applied
local v597_calls = 0
local function v597_stand_in(gong)
   gong.transform = assert(loadstring('local note = ...; return function() note() end', '@aoc/patches/v597_gongowner.lua'))(
         function() v597_calls = v597_calls + 1 end)
end
world({ pre = v597_stand_in, cfg = { ['mods.stonehearth.stonehearth_expanded_dynasty_gong'] = 1 } })
L.expect(W.applied == nil and L.has(W.log, 'dynasty_gong: another mod loaded first: its transform (v597_gongowner.lua) is replaced by ours'), 'I: applied over the twin: ' .. tostring(W.applied), W.log)
L.expect(celebration_case() == 'celebration' and v597_calls == 0, 'I: ours runs (the celebration keeps playing), the twin never called (' .. v597_calls .. ')')
world({ pre = function(gong) local f = gong.transform
         gong.transform = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/gong.lua'))(f) end,
        cfg = { ['mods.stonehearth.stonehearth_expanded_dynasty_gong'] = 1 } })
L.expect(type(W.applied) == 'string' and W.applied:find('not the ACE 0.9.6.21b one', 1, true), 'I: another mod: not applied: ' .. tostring(W.applied))
print('I ok (the other mod first: ours takes the twin\'s slot; another mod: stands down)')
print('ALL OK')

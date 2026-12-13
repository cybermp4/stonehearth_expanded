-- Stonehearth Expanded ACE fixes, client side (dev). ACE-specific like the server file (user rule 2026-11-19: every ACE change of
-- ours lives in stonehearth_expanded_ace, so disabling this mod leaves no ACE change active). ACE's files are not touched.
--   event_menu_music  PATCH 25 (audio; on by default, off: mods.stonehearth.stonehearth_expanded_event_menu_music = 0, or an event name to preview
--                     it: candledark / frostfeast / firstbloom; user request 2026-11-20, rule redone 2026-11-21): while
--                     the installed ACE has one of its season events switched on itself, the main menu plays that
--                     event's music instead of the game's title track. User decisions 2026-11-21: the menu follows
--                     the installed Workshop ACE, not a save ("it should prioritize the ace workshop not based on the
--                     save"), and when more than one event is on, ACE's own event comes first ("ACE's own first").
--                     ACE has no date or season trigger: each event is a once-per-save campaign that starts on town
--                     requirements (docs\music_bugs.md section 8). The rule, read at the title screen from ACE's data:
--                     - "switched on" = the event's campaign is listed under "campaigns" in the game-master index the
--                       game uses (stonehearth:data:gm_index = stock's index + ACE's + every add-on's mixinto) and its
--                       start file does not hold ACE's "off" value, a town-tier requirement of 99 (OFF_TIER);
--                     - "ACE's own" = also listed in ACE's own index (stonehearth_ace:data:gm_index) and no other
--                       enabled mod puts it there (a mixinto aimed at ACE's own file that lists it, or an override of
--                       that file); every ACE from 0.9.6.21b to 0.9.6.23 lists exactly the events it switches on there;
--                     - only ACE's own switched-on events count (user 2026-12-08: an add-on that switches an event on
--                       no longer changes the menu music; until then an add-on's event played when ACE had none on),
--                       the order of EVENTS below decides; none: the game's title track stays.
--                     Workshop ACE 0.9.6.23: Frostfeast is ACE's own (on, tier 2); Candledark and Firstbloom are
--                     "inactive" with tier 99, and the "[ACE Mod] Candledark" add-on (Workshop 3101043217) lists
--                     Candledark in the stock index and lowers its tier to 2. So the menu plays Frostfeast, with or
--                     without the add-on (0.9.6.21b: Firstbloom; 0.9.6.22b / c: none of ACE's own, the title track). The tracks are the ones ACE has for the event (data/sounds/sound_constants.json):
--                     Candledark its night list, Frostfeast its day list (both also ACE's "Game Soundtrack Override"
--                     lists), Firstbloom the egg-hunt song (music key firstbloom_egg_hunt, lvlmusic_festival_02; ACE has
--                     no other Firstbloom music). Title screen only; the in-game music is untouched.
--                     Settings > Sound "Restore default main menu music" (1.1 item 1, ui/expanded_ace_ui.js) is this
--                     switch: On saves 0, Off saves 1; OK applies it at once (set_menu_music, below).
--   combat_music_hold_ace  PATCH 27 (audio; on by default, off: mods.stonehearth.stonehearth_expanded_combat_music_hold = 0, or the hold in seconds;
--                     our catalogue B11; docs\music_bugs.md): ACE's AceSound:recommend_combat_music
--                     (ace_sound_service.lua:70-104) faded the combat music out the moment the threat level dropped to
--                     0.11 or less, so every short pause in a raid (the last visible raider dead, the next group not seen
--                     yet) ended the music and the next sighting started the track again from the top (each start
--                     opens and decodes the music file on the main thread). Now the music is held for 20 s (or the set
--                     seconds) after the fight seems over; a fight that resumes in that time keeps the track that is
--                     playing. When the hold runs out the music fades out as ACE does it (silent track, then the
--                     stinger), whatever the threat level is by then (a hostile in view that does not fight does not
--                     keep it on). Also: ACE's 0.5 s fade-out timer no longer clears the combat music of a fight that
--                     resumed meanwhile. ACE's own log line per call ("recommend_combat_music: ...") is kept. Hold
--                     values: 1 = 20 s, a number above 1 = seconds, anything else = off.

if rawget(_G, 'stonehearth_expanded_ace_client') ~= nil then
   return stonehearth_expanded_ace_client
end
stonehearth_expanded_ace_client = {}

local function log(msg)
   -- write_ uses its third argument as a string.format format, so '%' is escaped
   radiant.log.write_('stonehearth_expanded_ace', 0, (('stonehearth_expanded_ace: ' .. tostring(msg)):gsub('%%', '%%%%')))
end

-- PATCH 25 --------------------------------------------------------------------------------------------------------------
-- ACE's campaign key in gm_index -> the music key in ACE's sound constants (the day / night part to use, if split).
local EVENTS = {
   { name = 'candledark', campaign = 'candledark_ace', music_key = 'candledark', part = 'night' },
   { name = 'frostfeast', campaign = 'frostfeast_ace', music_key = 'frostfeast', part = 'day' },
   { name = 'firstbloom', campaign = 'firstbloom', music_key = 'firstbloom_egg_hunt' },
}
local MERGED_INDEX = 'stonehearth:data:gm_index'      -- the index the game master starts campaigns from
local ACE_INDEX = 'stonehearth_ace:data:gm_index'     -- ACE's own (ACE mixes it into the stock one; add-ons mix into that)
-- an event's start conditions (ACE 0.9.6.21b; the Candledark add-on mixes its tier into this very file)
local START_FILE = 'stonehearth_ace/data/gm/campaigns/%s/arcs/trigger/encounters/wait_for_requirements_met.json'
local OFF_TIER = 99               -- ACE keeps an event off with this town-tier requirement (no town reaches it)
local MENU_PRIORITY = 10          -- the game's title track has no priority (0); any higher one wins on the title screen
local TITLE_VOLUME = 50           -- the game's title track volume (stonehearth sound_constants music.title)
local REQUESTOR = 'stonehearth_expanded_event_menu_music'   -- our name in the sound service's title-screen music choice

-- Switches: the one rule of all our mods (pre-beta review 2026-11-22; see stonehearth_expanded_ace_server.lua): off =
-- false / 0 / "0" / "false" / "off", on = true / 1 / "1" / "true" / "on"; a valued switch (`valid`) also takes other numbers;
-- a word the switch accepts is that word; anything else is the default, with one log line.
local SWITCH_OFF = { ['0'] = true, ['false'] = true, ['off'] = true }
local SWITCH_ON = { ['1'] = true, ['true'] = true, ['on'] = true }
local switch_warned = {}
local function switch(key, default, words, valid)
   local full_key = 'mods.stonehearth.' .. key
   local ok, raw = pcall(radiant.util.get_global_config, full_key, nil)
   if not ok or raw == nil then
      return default
   end
   local v = raw
   if type(v) == 'string' then
      local s = v:lower():match('^%s*(.-)%s*$')
      if SWITCH_OFF[s] then v = 0 elseif SWITCH_ON[s] then v = 1 elseif tonumber(s) ~= nil then v = tonumber(s)
      elseif words and words[s] then return s else v = nil end
   end
   if v == false then v = 0 elseif v == true then v = 1 end
   if v == 0 or v == 1 or (type(v) == 'number' and valid and valid(v)) then
      return v
   end
   if not switch_warned[full_key] then
      switch_warned[full_key] = true
      log(string.format('setting %s = %s is not a switch value (off: false / 0 / "0" / "false" / "off"; on: true / 1 / "1" / "true" / "on"); its default (%s) is used',
            full_key, tostring(raw), tostring(default)))
   end
   return default
end
stonehearth_expanded_ace_client._switch = switch   -- (offline test)

local MENU_EVENT_WORDS = { candledark = true, frostfeast = true, firstbloom = true }
local function config_mode()
   return switch('stonehearth_expanded_event_menu_music', 1, MENU_EVENT_WORDS)
end

local function listed(index, campaign)
   local campaigns = type(index) == 'table' and index.campaigns
   return type(campaigns) == 'table' and campaigns[campaign] ~= nil
end

-- the town tier an event's start waits for (nil when its start file or the requirement is missing; a missing file is
-- not reported as an error: a later ACE may keep it elsewhere)
local function start_tier(load, e)
   local ok, data = pcall(load, string.format(START_FILE, e.campaign), true, false)
   local info = ok and type(data) == 'table' and data.wait_for_requirements_met_info
   local reqs = type(info) == 'table' and info.requirements
   local tier = type(reqs) == 'table' and type(reqs.city_tier) == 'table' and reqs.city_tier.value
   return type(tier) == 'number' and tier or nil
end

-- the campaigns other enabled mods put into ACE's own index: a mixinto aimed at ACE's own file (by alias or path) whose
-- file lists campaigns; an override of that file, or a mixinto file that does not read, = every campaign ('*'). The
-- Candledark add-on aims at the stock index instead, like every add-on known so far. Returns { campaign = mod }.
local ACE_INDEX_FILE = 'stonehearth_ace/data/gm/gm_index.json'
local function plain_path(p)
   local ok, c = pcall(radiant.resources.convert_to_canonical_path, p)
   p = (ok and type(c) == 'string') and c or p
   p = p:gsub('\\', '/')
   p = p:gsub('^/+', '')
   return p:lower()
end
local function mixin_uris(mod, value)
   local uris = {}
   for _, v in ipairs(type(value) == 'table' and value or { value }) do
      if type(v) == 'string' then
         local rel = v:match('^file%((.-)%)$')
         local uri = rel and (mod .. '/' .. rel) or v
         uri = uri:gsub('^/+', '')
         uris[#uris + 1] = uri
      end
   end
   return uris
end
local function others_in_ace_index(load)
   local mods = radiant.resources.get_mod_list()
   if type(mods) ~= 'table' then
      error('no mod list', 0)
   end
   local mine = { [plain_path(ACE_INDEX)] = true, [ACE_INDEX_FILE] = true }
   local others = {}
   for _, mod in ipairs(mods) do
      local ok, m = pcall(radiant.resources.load_manifest, mod)
      if mod ~= 'stonehearth_ace' and ok and type(m) == 'table' then
         for kind, list in pairs({ mixintos = m.mixintos, overrides = m.overrides }) do
            for target, value in pairs(type(list) == 'table' and list or {}) do
               if type(target) == 'string' and mine[plain_path(target)] then
                  local uris = kind == 'mixintos' and mixin_uris(mod, value) or {}
                  if #uris == 0 then
                     others['*'] = others['*'] or mod
                  end
                  for _, uri in ipairs(uris) do
                     local okj, data = pcall(load, uri)
                     if not okj or type(data) ~= 'table' then
                        others['*'] = others['*'] or mod
                     elseif type(data.campaigns) == 'table' then
                        for campaign in pairs(data.campaigns) do
                           others[campaign] = others[campaign] or mod
                        end
                     end
                  end
               end
            end
         end
      end
   end
   return others
end

-- the switched-on event ACE itself switched on (whose = 'ACE'), plus notes for the log; nil event if none is on.
-- load(uri) is radiant.resources.load_json (mixintos applied, as the game master sees the data).
local function active_event(load)
   local ok, merged = pcall(load, MERGED_INDEX)
   if not ok or type(merged) ~= 'table' then
      return nil, nil, nil, 'game-master index not readable'
   end
   local notes = {}
   local ok_own, own = pcall(load, ACE_INDEX)
   if not ok_own or type(own) ~= 'table' then
      return nil, nil, nil, "ACE's own game-master index not readable"
   end
   local ok_o, others = pcall(others_in_ace_index, load)
   if not ok_o or type(others) ~= 'table' then
      notes[#notes + 1] = "other mods' mixintos into ACE's own index not checked (" .. tostring(others) .. ')'
      others = {}
   end
   for _, e in ipairs(EVENTS) do
      if listed(merged, e.campaign) then
         local tier = start_tier(load, e)
         local by = others[e.campaign] or others['*']
         if tier and tier >= OFF_TIER then
            notes[#notes + 1] = string.format('%s is listed but kept off (town tier %s)', e.name, tostring(tier))
         elseif listed(own, e.campaign) and not by then
            return e, 'ACE', notes
         else
            notes[#notes + 1] = string.format('%s is switched on by %s, not by ACE (only the events ACE itself switches on change the title music)',
                  e.name, by and ('the mod ' .. by) or 'an add-on')
         end
      end
   end
   return nil, nil, notes
end

-- the title-screen music info for an event, from ACE's own music data (nil if ACE does not have it)
local function menu_music(e, music)
   local data = type(music) == 'table' and music[e.music_key]
   if type(data) ~= 'table' then
      return nil
   end
   local part = e.part and data[e.part] or data
   if type(part) ~= 'table' or part.track == nil then
      return nil
   end
   return { track = part.track, loop = true, volume = part.volume or data.volume or TITLE_VOLUME, priority = MENU_PRIORITY }
end

function stonehearth_expanded_ace_client.event_menu_music(mode_now)   -- (mode_now: set_menu_music below; else the switch)
   local mode = mode_now or config_mode()
   if mode == 0 or mode == '0' or mode == false then
      return 'off (mods.stonehearth.stonehearth_expanded_event_menu_music = 0; default 1, or an event name to preview)'
   end
   local sound = stonehearth and stonehearth.sound
   if type(sound) ~= 'table' or type(sound.recommend_music) ~= 'function' then
      return 'client sound service not found'
   end
   local e, whose, notes
   if type(mode) == 'string' and mode ~= '1' then
      for _, x in ipairs(EVENTS) do
         if x.name == mode then e = x end
      end
      if not e then
         return 'unknown event to preview: ' .. tostring(mode)
      end
   else
      local err
      e, whose, notes, err = active_event(radiant.resources.load_json)
      if err then
         return err
      end
      local extra = #notes > 0 and ' (' .. table.concat(notes, '; ') .. ')' or ''
      if not e then
         log('event_menu_music: applied; no ACE season event is switched on, the title track stays' .. extra)
         return
      end
      notes = extra
   end
   local ok, constants = pcall(radiant.resources.load_json, 'stonehearth:data:sound_constants')
   local info = ok and type(constants) == 'table' and menu_music(e, constants.music)
   if not info then
      return 'no music for ' .. e.name .. ' in the sound constants (' .. e.music_key .. ')'
   end
   sound:recommend_music(REQUESTOR, 'title_screen', 'music', info)
   local tracks = type(info.track) == 'table' and table.concat(info.track, ', ') or tostring(info.track)
   local why = whose == 'ACE' and ' (switched on by ACE)' or ' (preview)'
   log(string.format('event_menu_music: applied; %s%s -> title screen plays %s%s', e.name, why, tracks, notes or ''))
end

-- 1.1 item 1 (user 2026-11-28): Settings > Sound "Restore default main menu music" (ui/expanded_ace_ui.js). The page saves
-- its choice as this patch's switch (On = 0, Off = 1) for the next start and applies it at once through
-- stonehearth_expanded_ace:set_menu_music (call_handlers/menu_music_call_handler.lua, client): 0 takes our title-screen
-- recommendation back, so the game's own title track plays again (the stock sound service picks the best track every
-- frame); 1 runs the rule above again (an event's music if one is switched on, else nothing of ours). Returns a status.
function stonehearth_expanded_ace_client.set_menu_music(mode)
   if mode == true then mode = 1 elseif mode == false then mode = 0 end
   if mode ~= 0 and mode ~= 1 then
      return 'not applied: 0 or 1 expected, got ' .. tostring(mode)
   end
   local sound = stonehearth and stonehearth.sound
   if type(sound) ~= 'table' or type(sound.recommend_music) ~= 'function' then
      return 'not applied: client sound service not found'
   end
   sound:recommend_music(REQUESTOR, 'title_screen', 'music', nil)   -- ours out (nil: no recommendation of ours)
   if mode == 0 then
      log("event_menu_music: off from the Settings page (Restore default main menu music), the game's title track plays")
      return 'off'
   end
   local err = stonehearth_expanded_ace_client.event_menu_music(1)
   if err then
      log('event_menu_music: NOT applied from the Settings page (' .. tostring(err) .. ')')
      return 'not applied: ' .. tostring(err)
   end
   return 'on'
end

-- the first track the title screen's music choice gives now (the stock sound service's own pick; for the client call's
-- answer and the in-game check), or nil when the service's fields are not there
function stonehearth_expanded_ace_client.menu_track()
   local sound = stonehearth and stonehearth.sound
   local ok, info = pcall(function() return sound:_choose_best_track(sound._screens.title_screen.music) end)
   local track = ok and type(info) == 'table' and info.track
   if type(track) == 'table' then track = track[1] end
   return type(track) == 'string' and track or nil
end

stonehearth_expanded_ace_client._events = EVENTS
stonehearth_expanded_ace_client._active_event = active_event
stonehearth_expanded_ace_client._menu_music = menu_music

-- PATCH 27 --------------------------------------------------------------------------------------------------------------
local SOUND_FILE = 'ace_sound_service.lua'
local DEFAULT_HOLD_S = 20

-- the function is defined in that file at lines first-last, or at one of the further line pairs (first2, last2, ...): a
-- fix that works on more than one ACE version lists one pair per version (0.9.6.21b first, then 0.9.6.22)
local function same_span(fn, file, first, last, ...)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   if info == nil or type(info.source) ~= 'string' or info.source:find(file, 1, true) == nil then
      return false
   end
   local spans = { first, last, ... }
   for i = 1, #spans - 1, 2 do
      if info.linedefined == spans[i] and info.lastlinedefined == spans[i + 1] then
         return true
      end
   end
   return false
end

-- the hold time from the switch: 1 = the default (20 s), a number above 1 = seconds, anything else (0, a number below 1,
-- text) = off
local function hold_seconds(mode)
   local s = tonumber(mode)
   if mode == true then
      s = 1
   end
   if not s or s < 1 then
      return nil
   end
   return s == 1 and DEFAULT_HOLD_S or s
end
stonehearth_expanded_ace_client._hold_seconds = hold_seconds

function stonehearth_expanded_ace_client.combat_music_hold_ace()
   local ok, mode = true, switch('stonehearth_expanded_combat_music_hold', 1, nil, function(n) return n >= 0 end)
   local hold_s = ok and hold_seconds(mode)
   if not hold_s then
      return 'off (mods.stonehearth.stonehearth_expanded_combat_music_hold = 0; default 1, or the hold in seconds)'
   end
   local Sound = radiant.mods.require('stonehearth.services.client.sound.sound_service')
   -- ACE 0.9.6.21b: 70-104; 0.9.6.22: 70-108 (its fade timer gained a _combat_started check, kept below)
   if type(Sound) ~= 'table' or not same_span(Sound.recommend_combat_music, SOUND_FILE, 70, 104, 70, 108) then
      return 'Sound.recommend_combat_music is not the ACE 0.9.6.21b one or the 0.9.6.22 one (' .. SOUND_FILE .. ':70-104 / 70-108)'
   end
   local n = { held = 0, resumed = 0, faded = 0 }
   local function fighting(self)
      return self._is_in_combat and self._threat_level > 0.109
   end
   -- ACE's fade-out (ace_sound_service.lua:91-102); the clear at its end is skipped if a fight resumed meanwhile
   local function fade_out(self)
      local combat = self._constants.music.combat
      self._combat_started = false
      n.faded = n.faded + 1
      self:recommend_game_music('combat', 'music', combat.kill_combat_music)
      local gen = (rawget(self, '_stonehearth_expanded_fade_gen') or 0) + 1
      self._stonehearth_expanded_fade_gen = gen
      radiant.set_realtime_timer("Sound _on_threat_changed", combat.kill_combat_music.fade_in, function()
            if self._stonehearth_expanded_fade_gen ~= gen or self._combat_started then   -- (_combat_started: ACE 0.9.6.22's own check)
               return
            end
            self:recommend_game_music('combat', 'music',   nil)
            self:recommend_game_music('combat', 'ambient', nil)
            self:_play_sound(self._constants.sounds.combat_finished_sound)
         end)
   end
   local function hold(self)
      if rawget(self, '_stonehearth_expanded_hold') then
         return
      end
      n.held = n.held + 1
      self._stonehearth_expanded_hold = radiant.set_realtime_timer('stonehearth_expanded combat music hold', hold_s * 1000, function()
            self._stonehearth_expanded_hold = nil
            -- a fight that resumed meanwhile cancelled this timer (resume), so the fight is over: fade out even if a
            -- hostile that does not fight is in view now (ACE had faded out already at the low threat value)
            if self._combat_started and not fighting(self) then
               fade_out(self)
            end
         end)
   end
   local function resume(self)
      local timer = rawget(self, '_stonehearth_expanded_hold')
      if timer then
         timer:destroy()
         self._stonehearth_expanded_hold = nil
         n.resumed = n.resumed + 1
         if n.resumed <= 10 or n.resumed % 50 == 0 then
            log(string.format('combat_music_hold_ace: the fight resumed within %g s, the combat track keeps playing (%d times)',
                  hold_s, n.resumed))
         end
      end
      self._stonehearth_expanded_fade_gen = (rawget(self, '_stonehearth_expanded_fade_gen') or 0) + 1   -- a fade-out still running keeps the music
   end
   Sound.recommend_combat_music = function(self, music)
      self._log:error('recommend_combat_music: %s; in_combat = %s, threat_level = %s, combat_started = %s',
            tostring(music), tostring(self._is_in_combat), tostring(self._threat_level), tostring(self._combat_started))
      self._combat_music_override = music

      if not music then
         local kingdom = self._kingdom
         if not kingdom then
            return
         end

         local music_data = self._constants.music.combat.kingdoms[kingdom] or self._constants.music.combat.kingdoms['stonehearth:kingdoms:ascendancy']
         music = music_data.combat_playlist
      end

      if fighting(self) then
         resume(self)
         self._combat_started = true
         self:recommend_game_music('combat', 'music', music)
         self:recommend_game_music('combat', 'ambient', self._constants.music.combat.ambient)
         return
      elseif self._combat_started and self._threat_level <= 0.11 then
         hold(self)
      end
   end
   stonehearth_expanded_ace_client._hold_counts = n
   log(string.format('combat_music_hold_ace: on (%g s)', hold_s))
end

local ORDER = { 'event_menu_music', 'combat_music_hold_ace' }

function stonehearth_expanded_ace_client:_apply()
   for _, name in ipairs(ORDER) do
      local ok, err = pcall(stonehearth_expanded_ace_client[name])
      if not ok then
         log(name .. ': NOT applied (error: ' .. tostring(err) .. ')')
      elseif err then
         log(name .. ': NOT applied (' .. tostring(err) .. ')')
      elseif name ~= 'event_menu_music' then   -- event_menu_music logs its own "applied" line
         log(name .. ': applied')
      end
   end
end

radiant.events.listen(radiant, 'stonehearth_ace:client:required_loaded', stonehearth_expanded_ace_client, stonehearth_expanded_ace_client._apply)

return stonehearth_expanded_ace_client

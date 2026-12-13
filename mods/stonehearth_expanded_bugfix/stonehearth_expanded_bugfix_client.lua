-- Stonehearth Expanded bug guards, client side: stock (base game) client Lua only, same rules as stonehearth_expanded_bugfix_server.lua (each fix
-- replaces a stock function only if it is exactly the stock 1.1.0.949 one, by source file + line span; where another mod
-- fixes the same bug: one fix per bug, the better one, see PAIRS below). ACE games: the client sound service is ACE's, so the ACE version of a fix lives in stonehearth_expanded_ace.
-- Baked into stonehearth.smod as stonehearth/stonehearth_expanded/bugfix_client.lua (patches\smod_add.txt, loaded by the patched
-- stonehearth_client.lua); this file in mods\stonehearth_expanded_bugfix stays the single source, and a deployed dev copy next to the
-- baked one does nothing. Settings (user_settings.json, optional): mods.stonehearth_expanded_bugfix.<fix>.
--
--   combat_music_hold  (on by default, AUDIO; off: mods.stonehearth_expanded_bugfix.combat_music_hold = false, or the hold in seconds; our catalogue
--                   B11; docs\music_bugs.md) stock sound_service.lua:189-213 Sound:_on_threat_changed:
--                   at a threat level of 0.05 or less stock starts the combat fade at once. Raids have such lulls all the
--                   time (visible raiders dead, the next wave not seen yet), and when fighting starts again the combat
--                   playlist begins at track one, its file opened and decoded again on the client's main thread. Ours
--                   starts a real-time hold instead (20 s, or the seconds set): fighting again within it cancels the
--                   hold and the current track plays on. At its end the fade is stock's own (kill_combat_music, then
--                   combat_finished_sound) unless a fight is running then; a hostile that is only seen does not count.
--                   A fight that starts during stock's fade timer also keeps its music now (the timer's clear is
--                   skipped). Switch: true or 1 = 20 s, a number above 1 = that many seconds, anything else = off.
--   stairs_rotate_left (on by default, controls; off: mods.stonehearth_expanded_bugfix.stairs_rotate_left = false; catalogue B9)
--                   the stairs tool's rotate-left key turned the stairs right (both keys +90); it now turns them left.
--   client_has_buff (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.client_has_buff = false; dev-comment bug #4) stock
--                   radiant/modules/client_entities.lua:302-319: the client has_buff was false for every buff (it only
--                   read old saves' datastore form), so a soldier's Move onto a downed hearthling never rescued; now
--                   the plain ref-count table is read like the server does (count > 0). Applies with ACE too.
--   party_outline_release (on by default, VISUAL; off: mods.stonehearth_expanded_bugfix.party_outline_release = false; catalogue
--                   B4) a party removed while it was selected kept its members' outlines: its renderer's destroy ended
--                   only its trace, not the outline requests, and the party editor kept the removed renderer as the
--                   selected one. Now the renderer gives its outlines back when it is removed, and the editor forgets it.
--   path_redraw_skip (on by default, exact client work; off: mods.stonehearth_expanded_bugfix.path_redraw_skip = false; docs\net_stream.md)
--                   while path display is off, the hearthling path renderer no longer clears and rebuilds its empty
--                   debug shape on every path change and step (~10 times per server tick on the 200 save).
--   presence_beacon_wait (on by default, error path; off: mods.stonehearth_expanded_bugfix.presence_beacon_wait = false; beta 2 feedback M5)
--                   multiplayer: a player joining an existing save before placing a camp got an Engine Error
--                   (presence_renderer.lua:280, render_entity nil) when another player's banner had no render entity on
--                   that client yet; such a banner's town beacon now follows once it is rendered (tried every 2 s, 30 times).
--   ambient_same_track (on by default, AUDIO, needs a listen; off: mods.stonehearth_expanded_bugfix.ambient_same_track = false;
--                   games without ACE) a weather whose day and night ambient entries are equal (blizzard,
--                   foggy, ...) started its ambient sound again at every day / night change (stock compares the entries
--                   as tables, not their contents); an equal entry now keeps the playing track.
--   roof_entry_release (on by default, leak, exact; off: mods.stonehearth_expanded_bugfix.roof_entry_release = false;
--                   stock and ACE games; runs with other mods too) a roof widget's renderer change left its old
--                   visibility entry (an override handle on the render entity) alive for good; it is now destroyed first.
--   first_ping_shown (on by default, multiplayer; off: mods.stonehearth_expanded_bugfix.first_ping_shown = false;
--                   applied at load) the earliest ping a player got in a session counted as already seen and never
--                   appeared; now it does.
--   stairs_hole_keep (on by default, BUILDING; off: mods.stonehearth_expanded_bugfix.stairs_hole_keep = false;
--                   applied at load, template part at required_loaded; the server half is in bugfix_server.lua) stairs keep
--                   the holes cut into them, also in the template preview.
--   sky_light_order (on by default, VISUAL; off: mods.stonehearth_expanded_bugfix.sky_light_order = false; catalogue B12;
--                   stock and ACE games; runs with other mods too) in snow (stock) and chilly rain (ACE) the sun stayed at full
--                   daylight until 20:00 and then dropped in one step: one point of the sky file is labelled sunset_start
--                   where sunrise_end belongs. The parser now reads that one point as sunrise_end, so the light dims
--                   through the afternoon as in every other sky.

if rawget(_G, 'stonehearth_expanded_bugfix_client') ~= nil then
   radiant.log.write_('stonehearth_expanded_bugfix', 0, 'stonehearth_expanded_bugfix: client already loaded (baked copy), this copy does nothing')
   return stonehearth_expanded_bugfix_client
end

stonehearth_expanded_bugfix_client = {}
local OTHER_MOD = 'aoc'             -- the name the other mod uses: its global, its mod-list entry, its patch folder

local function log(msg)
   -- write_ uses its third argument as a string.format format, so '%' is escaped
   radiant.log.write_('stonehearth_expanded_bugfix', 0, (('stonehearth_expanded_bugfix: ' .. tostring(msg)):gsub('%%', '%%%%')))
end

-- Switches: the one rule of all our mods (pre-beta review 2026-11-22): off = false / 0 / "0" / "false" / "off" (gives
-- false), on = true / 1 / "1" / "true" / "on" (gives true), unset = the default. A valued setting passes `valid`, a test
-- that lets it give other values too (a number, a numeric string as its number, or a lower-case word such as "log").
-- Anything else is the default, with one log line. number_config is for settings that are a number, not a switch.
local SWITCH_OFF = { ['0'] = true, ['false'] = true, ['off'] = true }
local SWITCH_ON = { ['1'] = true, ['true'] = true, ['on'] = true }
local switch_warned = {}
local function not_a_value(full_key, raw, default, want)
   if not switch_warned[full_key] then
      switch_warned[full_key] = true
      log(string.format('setting %s = %s is not %s; its default (%s) is used', full_key, tostring(raw), want, tostring(default)))
   end
   return default
end
local function config(key, default, valid)
   local full_key = 'mods.stonehearth_expanded_bugfix.' .. key
   local ok, raw = pcall(radiant.util.get_global_config, full_key, nil)
   if not ok or raw == nil then
      return default
   end
   local v = raw
   if type(v) == 'string' then
      local s = v:lower():match('^%s*(.-)%s*$')
      if SWITCH_OFF[s] then
         v = false
      elseif SWITCH_ON[s] then
         v = true
      else
         v = tonumber(s) or s
      end
   end
   if v == false or v == 0 then
      return false
   elseif v == true or v == 1 then
      return true
   elseif valid and valid(v) then
      return v
   end
   return not_a_value(full_key, raw, default,
         'a switch value (off: false / 0 / "0" / "false" / "off"; on: true / 1 / "1" / "true" / "on")')
end
local function number_config(key, default)
   local full_key = 'mods.stonehearth_expanded_bugfix.' .. key
   local ok, raw = pcall(radiant.util.get_global_config, full_key, nil)
   if not ok or raw == nil then
      return default
   end
   if raw == false then
      return 0
   end
   return tonumber(raw) or not_a_value(full_key, raw, default, 'a number')
end
-- The game's own settings (not our switches), read as stock reads them: the raw value, any value but nil / false
-- meaning on (stock radiant.util.get_config in the stonehearth module = 'mods.stonehearth.<key>'). Only those keys.
local function game_config(full_key)
   assert(type(full_key) == 'string' and full_key:sub(1, 17) == 'mods.stonehearth.', 'game_config reads only mods.stonehearth.* settings')
   return radiant.util.get_global_config(full_key, nil)
end
stonehearth_expanded_bugfix_client._config_rule = { config = config, number_config = number_config }   -- (offline test)

local function same_span(fn, file, first, last)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string' and info.source:find(file, 1, true) ~= nil
         and info.linedefined == first and info.lastlinedefined == last
end

-- Another mod fixes some of the same client bugs: one fix per bug, the better one, in either load order (as PAIRS in
-- bugfix_server.lua, which explains the modes; only the path of the file a function was defined in is read, nothing of
-- the other mod's code is used). pair: ours stands down only when the slot holds the other mod's function from its
-- patch file for that bug (it went first); otherwise ours applies and the other mod's own stock check then skips its
-- fix. keep: ours stands down whenever the other mod is installed. A fix without a row has no twin in the other mod and
-- applies with it too.
local PAIRS = {
   ROWS = {
      stairs_rotate_left = { mode = 'pair', slot = 'StairsTool:_on_keyboard_event', files = { 'v519_stairsrotate.lua' } },
      party_outline_release = { mode = 'pair', slot = 'PartyRenderer:destroy / PartyEditorService:_update_parties',
                                files = { 'v729_partyhilight.lua' } },
      ambient_same_track = { mode = 'pair', slot = 'Sound:_update_music_channel', files = { 'v1223_samesound.lua' } },
      first_ping_shown = { mode = 'pair', slot = 'SignalService:_on_signals_changed', files = { 'v562_firstping.lua' } },
      stairs_hole_keep = { mode = 'pair', slot = 'StairsData:_new / dangerous_rotate', files = { 'v520_stairshole.lua' } },
      path_redraw_skip = { mode = 'keep', slot = 'PathfinderRenderer', files = {} },
   },
}
stonehearth_expanded_bugfix_client._pairs = PAIRS                                        -- (offline test)
function PAIRS.holds(fn, file)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string'
         and (info.source:gsub('\\', '/')):find(OTHER_MOD .. '/patches/' .. file, 1, true) ~= nil
end
function PAIRS.early(name)                      -- 'another mod is installed' for a keep row when it is installed, else nil
   local row = PAIRS.ROWS[name]
   if row ~= nil and row.mode == 'keep' and rawget(_G, OTHER_MOD) ~= nil then
      return 'another mod is installed'
   end
   return nil
end
function PAIRS.pair(name, ...)                  -- the reason to stand down: the other mod's fix of this bug holds a given slot function
   local row = PAIRS.ROWS[name]
   if row == nil or row.mode ~= 'pair' then
      return nil
   end
   for i = 1, select('#', ...) do
      local fn = select(i, ...)
      for _, file in ipairs(row.files) do
         if PAIRS.holds(fn, file) then
            return string.format('another mod\'s fix of this bug holds %s (%s)', row.slot, file)
         end
      end
   end
   return nil
end

-- the hold time from a switch value: true / 1 = the default (20 s), a number above 1 = seconds, anything else (0, a
-- number below 1, text) = off
local DEFAULT_HOLD_S = 20
local function hold_seconds(mode)
   if mode == true then
      return DEFAULT_HOLD_S
   end
   local s = tonumber(mode)
   if not s or s < 1 then
      return nil
   end
   return s == 1 and DEFAULT_HOLD_S or s
end
stonehearth_expanded_bugfix_client._hold_seconds = hold_seconds

-- FIX combat_music_hold ---------------------------------------------------------------------------------------------------
local SOUND_FILE = 'stonehearth/services/client/sound/sound_service.lua'

local function fix_combat_music_hold()
   if rawget(_G, 'stonehearth_ace') ~= nil then
      return 'ACE is installed (its sound service replaces this function; stonehearth_expanded_ace combat_music_hold_ace)'
   end
   local hold_s = hold_seconds(config('combat_music_hold', true, function(v) return type(v) == 'number' and v > 0 end))
   if not hold_s then
      return 'off (mods.stonehearth_expanded_bugfix.combat_music_hold = false; default true, or the hold in seconds)'
   end
   local Sound = radiant.mods.require('stonehearth.services.client.sound.sound_service')
   if type(Sound) ~= 'table' or not same_span(Sound._on_threat_changed, SOUND_FILE, 189, 213) then
      return 'Sound._on_threat_changed is not the stock one (' .. SOUND_FILE .. ':189-213)'
   end
   local n = { held = 0, resumed = 0, faded = 0 }
   local function fighting(data)
      return data.in_combat and data.threat_level > 0
   end
   local function playing_combat(self)
      return self._combat_started and self._current_music_info['music'] == self._constants.music.combat.combat_playlist
   end
   -- stock's fade-out (sound_service.lua:199-210); the clear at its end is skipped if a fight resumed meanwhile
   local function fade_out(self)
      local combat = self._constants.music.combat
      self._combat_started = false
      n.faded = n.faded + 1
      self:recommend_game_music('combat', 'music', combat.kill_combat_music)
      local gen = (rawget(self, '_stonehearth_expanded_fade_gen') or 0) + 1
      self._stonehearth_expanded_fade_gen = gen
      radiant.set_realtime_timer("Sound _on_threat_changed", combat.kill_combat_music.fade_in, function()
            if self._stonehearth_expanded_fade_gen ~= gen then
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
            -- hostile that does not fight is in view now (stock had faded out already at the low threat value)
            local data = rawget(self, '_stonehearth_expanded_threat')
            if not (data and fighting(data)) and playing_combat(self) then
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
            log(string.format('combat_music_hold: the fight resumed within %g s, the combat track keeps playing (%d times)',
                  hold_s, n.resumed))
         end
      end
      self._stonehearth_expanded_fade_gen = (rawget(self, '_stonehearth_expanded_fade_gen') or 0) + 1   -- a fade-out still running keeps the music
   end
   Sound._on_threat_changed = function(self, data)
      self._log:info('threat level is now %.2f', data.threat_level)
      self._stonehearth_expanded_threat = data

      if fighting(data) then
         resume(self)
         self._combat_started = true
         self:recommend_game_music('combat', 'music',   self._constants.music.combat.combat_playlist)
         self:recommend_game_music('combat', 'ambient', self._constants.music.combat.ambient)
         return
      elseif data.threat_level <= 0.05 then
         if playing_combat(self) then
            hold(self)
         end
      end
   end
   stonehearth_expanded_bugfix_client._hold_counts = n
   log(string.format('combat_music_hold: on (%g s)', hold_s))
end

-- FIX stairs_rotate_left (on by default, VISUAL / controls) -------------------------------------------------------------------------
-- Catalogue B9 (our words). Stock stairs_tool.lua _on_keyboard_event (243-268): both rotate keys add 90
-- degrees, so 'build:rotate:left' turns the stairs the same way as 'build:rotate:right'. With
-- mods.stonehearth_expanded_bugfix.stairs_rotate_left = true the left key turns them the other way (-90); everything else is stock's
-- code (the new facing, the consumed key, the redraw from the last start point). The tool binds this method when it is
-- created (stairs_tool.lua:46), so tools opened after the load use it. ACE does not replace the stairs tool.
local STAIRS_FILE = 'stonehearth/services/client/building/stairs_tool.lua'

local function fix_stairs_rotate_left()
   if config('stairs_rotate_left', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.stairs_rotate_left = false; default true)'
   end
   local ok1, ST = pcall(radiant.mods.require, 'stonehearth.services.client.building.stairs_tool')
   local ok2, StairsData = pcall(radiant.mods.require, 'stonehearth.lib.building.stairs_data')
   if not ok1 or type(ST) ~= 'table' or not ok2 or type(StairsData) ~= 'table' or type(StairsData.rotate_facing) ~= 'function' then
      return 'StairsTool / StairsData not found'
   end
   local twin_why = PAIRS.pair('stairs_rotate_left', ST._on_keyboard_event)
   if twin_why then
      return twin_why
   end
   if not same_span(ST._on_keyboard_event, STAIRS_FILE, 243, 268) then
      return 'StairsTool is not the stock one (' .. STAIRS_FILE .. ':243-268)'
   end
   local bindings = _radiant.client.get_binding_system()
   local n = { left = 0 }
   stonehearth_expanded_bugfix_client._stairs_rotate_left = n                      -- (offline test)
   -- stairs_tool.lua:243-268 with the left key's -90 (stock: 90)
   ST._on_keyboard_event = function(self, e)
      local event_consumed = false
      local deltaRot = 0

      if not self._rotation_disabled then
         if bindings:is_action_active('build:rotate:left') then
            deltaRot = -90
            n.left = n.left + 1
         elseif bindings:is_action_active('build:rotate:right') then
            deltaRot = 90
         end

         if deltaRot ~= 0 then
            deltaRot = deltaRot % 360
            deltaRot = (deltaRot + 360) % 360
            self._facing = StairsData.rotate_facing(self._facing, deltaRot)
            event_consumed = true
         end
      end

      if self._state == 'start' and self._last_on_start then
         self:_on_start(self._last_on_start)
      end

      return event_consumed
   end
   log('stairs_rotate_left: on (the stairs tool turns left on the rotate-left key)')
end

-- FIX client_has_buff (on by default, GAMEPLAY: click-to-rescue works again) -----------------------------------------
-- docs\dev_comment_bugs.md #4 (fix plan item 4). Stock radiant/modules/client_entities.lua:302-319, the client's
-- radiant.entities.has_buff ("TODO: SUPER DUPER HACK!"): it answers false unless the buffs component's ref_counts has a
-- get_data method, the ref-counter datastore of old saves. Since the buffs component's REF_COUNT_TABLE save version
-- (stonehearth/components/buffs/buffs_component.lua:6-30), ref_counts is a plain { uri = count } table, and old saves are
-- converted in restore. So on the client has_buff is false for every buff. The caller that matters:
-- stonehearth/services/client/combat_commands/combat_commands_service.lua:271-283, a soldier's "Move" order. It takes an
-- own hearthling as a rescue target only if has_buff(target, 'stonehearth:buffs:incapacitated'), so a downed hearthling
-- was never offered: the click went to the ground and the soldier just walked there. With
-- mods.stonehearth_expanded_bugfix.client_has_buff = true the plain table is read the way the server's BuffsComponent:has_buff
-- (buffs_component.lua:78-81) reads it: a buff is there when its count is above 0 (remove_buff leaves 0 behind). The old
-- datastore form keeps stock's check. Every other client has_buff caller becomes correct the same way. ACE does not
-- replace this function (ace_client_entities.lua), so the fix applies with ACE too.
-- Client entry: this baked client file (stonehearth/stonehearth_expanded/bugfix_client.lua, loaded by the patched
-- stonehearth_client.lua), not a patched copy of radiant.smod's client_entities.lua. The fix then reads its switch like
-- every other guard, the stock file stays untouched, and radiant.smod needs no new replacement file.
local CLIENT_ENTITIES_FILE = 'radiant/modules/client_entities.lua'

local function fix_client_has_buff()
   if config('client_has_buff', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.client_has_buff = false; default true)'
   end
   local E = radiant.entities
   if type(E) ~= 'table' or not same_span(E.has_buff, CLIENT_ENTITIES_FILE, 302, 319) then
      return 'radiant.entities.has_buff (client) is not the stock one (' .. CLIENT_ENTITIES_FILE .. ':302-319)'
   end
   local found = 0
   function E.has_buff(entity, buff_name)
      local buff_component = entity:get_component('stonehearth:buffs')
      if not buff_component then
         return false
      end
      local buff_data = buff_component:get_data()
      local rc = buff_data and buff_data.ref_counts
      if rc == nil then
         return false                                                 -- (stock: indexing nil)
      end
      if rc.get_data then
         return rc:get_data().ref_counts[buff_name] ~= nil            -- old saves' datastore: stock's check
      end
      local count = rc[buff_name]                                     -- [stonehearth_expanded] stock: false for the plain table
      local yes = type(count) == 'number' and count > 0
      if yes then
         found = found + 1
         if found == 1 or found % 1000 == 0 then
            log(string.format('client_has_buff: a client has_buff found a buff stock reported missing (%s; %d times)', tostring(buff_name), found))
         end
      end
      return yes
   end
end

-- FIX party_outline_release (on by default, VISUAL) -----------------------------------------------------------------------------
-- Catalogue B4 (our words). Stock services/client/party_editor: party_renderer.lua PartyRenderer:destroy
-- (20-26) ends the renderer's party trace, but the outline requests it holds in _hilighted_members (one per member while
-- the party is selected, from stonehearth.hilight:hilight_entity) stay alive, so their outlines stay on. The editor
-- (party_editor_service.lua PartyEditorService:_update_parties, 41-54) destroys the renderer of a party that is gone
-- but keeps it in _selected. With mods.stonehearth_expanded_bugfix.party_outline_release = true: after stock's destroy every outline
-- request of that renderer is destroyed (the hilight service's own count then turns the outline off), and after stock's
-- _update_parties a selected renderer that is no longer in the list is dropped from _selected. ACE does not replace
-- either file.
local PARTY_RENDERER_FILE = 'stonehearth/services/client/party_editor/party_renderer.lua'
local PARTY_EDITOR_FILE = 'stonehearth/services/client/party_editor/party_editor_service.lua'

local function fix_party_outline_release()
   if config('party_outline_release', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.party_outline_release = false; default true)'
   end
   local ok1, PR = pcall(radiant.mods.require, 'stonehearth.services.client.party_editor.party_renderer')
   local ok2, PE = pcall(radiant.mods.require, 'stonehearth.services.client.party_editor.party_editor_service')
   if not ok1 or type(PR) ~= 'table' or not ok2 or type(PE) ~= 'table' then
      return 'PartyRenderer / PartyEditorService not found'
   end
   -- With ACE, its class library (stonehearth_ace/radiant/lib/unclasslib.lua 83-89, 284-295) keeps a class's own destroy
   -- at __user_destroy and answers PR.destroy with its wrapper, so stock's destroy is read there first (without ACE the
   -- field is nil and PR.destroy is stock's); assigning PR.destroy below lands at __user_destroy again.
   local stock_destroy = rawget(PR, '__user_destroy') or PR.destroy
   local twin_why = PAIRS.pair('party_outline_release', stock_destroy, PE._update_parties)
   if twin_why then
      return twin_why
   end
   if not same_span(stock_destroy, PARTY_RENDERER_FILE, 20, 26) then
      return 'PartyRenderer is not the stock one (' .. PARTY_RENDERER_FILE .. ':20-26, as __user_destroy with ACE)'
   end
   if not same_span(PE._update_parties, PARTY_EDITOR_FILE, 41, 54) then
      return 'PartyEditorService is not the stock one (' .. PARTY_EDITOR_FILE .. ':41-54)'
   end
   local n = { released = 0, unselected = 0 }
   stonehearth_expanded_bugfix_client._party_outline_release = n                    -- (offline test)
   local stock_update_parties = PE._update_parties
   PR.destroy = function(self)
      stock_destroy(self)
      local held = self._hilighted_members
      if held then
         self._hilighted_members = {}
         for _, request in pairs(held) do
            if request then
               request:destroy()
               n.released = n.released + 1
            end
         end
      end
   end
   PE._update_parties = function(self)
      stock_update_parties(self)
      local selected = self._selected
      if selected then
         for _, renderer in pairs(self._party_renderers) do
            if renderer == selected then
               return
            end
         end
         self._selected = nil                                          -- its party is gone (its outlines went above)
         n.unselected = n.unselected + 1
      end
   end
   log('party_outline_release: on (a removed party gives back its outlines)')
end

-- FIX path_redraw_skip (exact, client work; on by default; off: mods.stonehearth_expanded_bugfix.path_redraw_skip = false) ------------
-- docs\net_stream.md, cut 4a. Stock renderers/pathfinder/pathfinder_renderer.lua:96-118 PathfinderRenderer:_update_shape
-- runs on every change of a hearthling's path datastore, on every grid step and on every visible-volume change. On the
-- 200 save the path is set again ~10 times per server tick. Each run clears the path's debug-shape node and creates its
-- buffers again. While neither "show hearthling paths" (show_hearthling_paths) nor show_npc_paths is on, it draws
-- nothing: it empties an empty node and creates empty buffers again.
-- With the switch on, while both settings are off and the node is known to be empty, the update does nothing. Every
-- other update is stock's function. "Known to be empty": stock's last update of this renderer ran with both off, so it
-- left the node cleared with its empty buffers.
-- The two settings are locals of the stock file, which this file cannot read, so the fix keeps its own copies the way
-- stock does:
--  - both are read from the config when the file is loaded. The fix loads it, and stock reads them with
--    radiant.util.get_config in the stonehearth module, i.e. 'mods.stonehearth.<key>';
--  - show_hearthling_paths is read again in on_config_changed (wrapped: stock first, then the copy). Stock never reads
--    show_npc_paths again.
-- Exact:
--  - after every update the node holds what stock's node holds (nothing while both are off);
--  - the first update of each renderer is stock's, so the node's buffers exist as in stock.
-- Applies only if _update_shape and on_config_changed are the stock ones (file and line spans); stands down with another mod's fix of it.
-- Counts skipped and stock updates in stonehearth_expanded_bugfix_client._path_redraw_skip.
local PATH_RENDERER_FILE = 'stonehearth/renderers/pathfinder/pathfinder_renderer.lua'

local function fix_path_redraw_skip()
   local other_early = PAIRS.early('path_redraw_skip')
   if other_early then
      return other_early
   end
   if config('path_redraw_skip', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.path_redraw_skip = false; default true)'
   end
   local ok, PR = pcall(radiant.mods.require, 'stonehearth.renderers.pathfinder.pathfinder_renderer')
   if not ok or type(PR) ~= 'table' then
      return 'PathfinderRenderer not found'
   end
   local stock_update, stock_on_config = PR._update_shape, PR.on_config_changed
   if not same_span(stock_update, PATH_RENDERER_FILE, 96, 118) or not same_span(stock_on_config, PATH_RENDERER_FILE, 14, 16) then
      return 'PathfinderRenderer is not the stock one (' .. PATH_RENDERER_FILE .. ':14-16, 96-118)'
   end
   local get = game_config
   local show_hearthling = get('mods.stonehearth.show_hearthling_paths')   -- stock :8
   local show_npc = get('mods.stonehearth.show_npc_paths')                 -- stock :9 (read once)
   local n = { skipped = 0, stock = 0 }
   stonehearth_expanded_bugfix_client._path_redraw_skip = n                            -- (offline test)
   PR.on_config_changed = function(...)
      stock_on_config(...)
      show_hearthling = get('mods.stonehearth.show_hearthling_paths')     -- stock :15
   end
   PR._update_shape = function(self)
      -- (no node: stock's own error path runs, e.g. an update after destroy)
      if not (show_hearthling or show_npc) and self._stonehearth_expanded_path_empty and self._path_node then
         n.skipped = n.skipped + 1
         if n.skipped == 1 then
            -- also shows in game that the class patched here is the one the engine's renderers use
            log('path_redraw_skip: patched code is running (first redraw skipped)')
         end
         return
      end
      stock_update(self)
      n.stock = n.stock + 1
      self._stonehearth_expanded_path_empty = not (show_hearthling or show_npc)
   end
   log('path_redraw_skip: on (no path redraw while path display is off and nothing is drawn)')
end

-- FIX presence_beacon_wait (error path; on by default; off: mods.stonehearth_expanded_bugfix.presence_beacon_wait = false; beta 2 -----
-- feedback M5, the user's multiplayer test 2026-11-24: "Engine Error ... presence_renderer.lua:280: attempt to index local
-- 'render_entity' (a nil value)" when a new third player embarked in an existing multiplayer save).
-- Stock renderers/presence/presence_renderer.lua:272-288 PresenceRenderer:_start_beacon_effects runs on the client of a
-- player who has not placed a camp yet (initialize :46-51, and :305 when a camp is taken back). It asks the server for
-- every player's banner (town_service.lua:172-182: the banner entity of every non-NPC player's town) and starts a
-- client-only "town beacon" effect on each other player's banner through its render entity
-- (_radiant.client.get_render_entity, :279), indexed unchecked (:280).
-- Why a banner has no render entity yet: a joining client gets the whole world streamed by the host (Store::AddStreamer,
-- docs\net_stream.md 1) and makes the render entities of the objects on its following updates (docs\load_time.md 4),
-- while the banner list is a separate call whose answer can come first. In a new game no banner exists while the players
-- join; in an existing save the other players' banners are there at once, so the joining player's first answer names
-- entities this client has not rendered yet. A banner entity that is not in the world never has one.
-- Here a banner without a render entity is left out for now (stock raised in the answer's callback, so neither that
-- banner nor the ones after it got a beacon) and asked for again every 2 s, at most 30 times; each try asks the server
-- again exactly as stock does, and starts the beacons that are still missing. Waiting ends when the camp is placed
-- (_stop_beacon_effects: the timer is cancelled before stock's code) or the renderer is gone (stock's destroy ends its
-- datastore trace). Every banner that has its render entity gets its beacon exactly as in stock. ACE patches other
-- functions of this renderer (ace_presence_renderer.lua), so this applies in ACE games too.
local PRESENCE_FILE = 'stonehearth/renderers/presence/presence_renderer.lua'
local BEACON_RETRY_MS = 2000
local BEACON_TRIES = 30

local function fix_presence_beacon_wait()
   if config('presence_beacon_wait', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.presence_beacon_wait = false; default true)'
   end
   local ok, PR = pcall(radiant.mods.require, 'stonehearth.renderers.presence.presence_renderer')
   if not ok or type(PR) ~= 'table' then
      return 'PresenceRenderer not found'
   end
   if not same_span(PR._start_beacon_effects, PRESENCE_FILE, 272, 288) or not same_span(PR._stop_beacon_effects, PRESENCE_FILE, 290, 298) then
      return 'PresenceRenderer is not the stock one (' .. PRESENCE_FILE .. ':272-288, 290-298)'
   end
   local n = { waited = 0, tries = 0, late = 0, gave_up = 0 }
   stonehearth_expanded_bugfix_client._presence_beacon_wait = n                     -- (offline test)
   local stock_stop = PR._stop_beacon_effects
   local function cancel(self)
      local timer = rawget(self, '_stonehearth_expanded_beacon_timer')
      if timer then
         self._stonehearth_expanded_beacon_timer = nil
         timer:destroy()
      end
   end
   PR._start_beacon_effects = function(self)
      self._stonehearth_expanded_beacons_wanted = true
      _radiant.call_obj('stonehearth.town', 'get_player_banners_command')
         :done(function(response)
            local banners = response.banners
            local missing = 0
            for player_id, banner in pairs(banners) do
               -- Add a beacon effect for other players
               if player_id ~= self._player_id and not self._beacon_effects[player_id] then
                  local render_entity = _radiant.client.get_render_entity(banner)
                  if render_entity then                                  -- [stonehearth_expanded] stock indexed it unchecked
                     local effect_id = render_entity:start_client_only_effect('stonehearth:effects:town_beacon')
                     self._beacon_effects[player_id] = {
                        render_entity = render_entity,
                        effect_id = effect_id,
                     }
                     if (self._stonehearth_expanded_beacon_tries or 0) > 0 then
                        n.late = n.late + 1
                     end
                  else
                     missing = missing + 1                               -- [stonehearth_expanded] not rendered on this client yet
                  end
               end
            end
            if missing == 0 or not self._stonehearth_expanded_beacons_wanted or self._datastore_trace == nil then
               return                                                    -- (camp placed / renderer destroyed meanwhile)
            end
            local tries = (self._stonehearth_expanded_beacon_tries or 0) + 1
            if tries > BEACON_TRIES then
               n.gave_up = n.gave_up + 1
               log(string.format('presence_beacon_wait: %d banner(s) still had no render entity on this client after %d tries; their beacons are left out', missing, BEACON_TRIES))
               return
            end
            self._stonehearth_expanded_beacon_tries = tries
            n.waited = n.waited + 1
            if n.waited == 1 then
               log(string.format('presence_beacon_wait: patched code is running: %d banner(s) not rendered on this client yet, their beacons follow', missing))
            end
            cancel(self)
            self._stonehearth_expanded_beacon_timer = radiant.set_realtime_timer('stonehearth_expanded presence beacon wait', BEACON_RETRY_MS, function()
               self._stonehearth_expanded_beacon_timer = nil
               if self._stonehearth_expanded_beacons_wanted and self._datastore_trace ~= nil then
                  n.tries = n.tries + 1
                  self:_start_beacon_effects()
               end
            end)
         end)
   end
   PR._stop_beacon_effects = function(self, ...)
      self._stonehearth_expanded_beacons_wanted = false
      self._stonehearth_expanded_beacon_tries = nil
      cancel(self)
      return stock_stop(self, ...)
   end
   log('presence_beacon_wait: on (a banner not yet rendered on this client gets its beacon later instead of an error)')
end

-- FIX ambient_same_track (AUDIO, needs a listen; on by default; off: mods.stonehearth_expanded_bugfix.ambient_same_track = false;
-- games without ACE) ------------------------------------------------------------------------------------------------------
-- Stock sound_service.lua:339-366 Sound:_update_music_channel keeps the playing track only when the recommended entry is
-- the very same table (`current_info == info`, with stock's own "TODO(lcai): don't compare tables pointers directly").
-- The clock recommends a weather's ambient "day" entry by day and its "night" entry by night (:251-260), and for
-- blizzard, foggy and other weathers the two entries in sound_constants.json are equal but separate tables: at every
-- day / night change stock starts the same ambient sound again (a new random pick from the same list, fading in), and
-- the "no ambient" entry `{ '' }` is a new table at every clock change. Now an entry equal to the playing one, field by
-- field, keeps the playing track (stock's "keeping last music track"); the new table becomes the current one. Any
-- entry that differs is stock's code. ACE replaces this function (ace_sound_service.lua): stands down in ACE games.
local function fix_ambient_same_track()
   if rawget(_G, 'stonehearth_ace') ~= nil then
      return 'ACE is installed (its sound service replaces Sound:_update_music_channel)'
   end
   if config('ambient_same_track', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.ambient_same_track = false; default true)'
   end
   local ok, Sound = pcall(radiant.mods.require, 'stonehearth.services.client.sound.sound_service')
   if not ok or type(Sound) ~= 'table' then
      return 'Sound service not found'
   end
   local twin_why = PAIRS.pair('ambient_same_track', Sound._update_music_channel)
   if twin_why then
      return twin_why
   end
   if not same_span(Sound._update_music_channel, SOUND_FILE, 339, 366) then
      return 'Sound._update_music_channel is not the stock one (' .. SOUND_FILE .. ':339-366)'
   end
   local n = { kept = 0 }
   stonehearth_expanded_bugfix_client._ambient_same_track = n                       -- (offline test)
   local function same(a, b, depth)
      if a == b then
         return true
      end
      if type(a) ~= 'table' or type(b) ~= 'table' or depth > 8 then
         return false
      end
      for k, v in pairs(a) do
         if not same(v, b[k], depth + 1) then
            return false
         end
      end
      for k in pairs(b) do
         if a[k] == nil then
            return false
         end
      end
      return true
   end
   local stock_update = Sound._update_music_channel
   Sound._update_music_channel = function(self, channel_name, info)
      local current_info = self._current_music_info[channel_name]
      if current_info ~= info and type(current_info) == 'table' and type(info) == 'table' and same(current_info, info, 1) then
         self._current_music_info[channel_name] = info                 -- [stonehearth_expanded] stock: a new start of the same entry
         n.kept = n.kept + 1
         if n.kept == 1 or n.kept % 1000 == 0 then
            log(string.format('ambient_same_track: patched code is running: the %s channel kept its track for an equal entry (%d times)',
                  tostring(channel_name), n.kept))
         end
         return
      end
      return stock_update(self, channel_name, info)
   end
   log('ambient_same_track: on (an equal music / ambient entry keeps the playing track)')
end

-- FIX roof_entry_release (leak, exact; on by default; off: mods.stonehearth_expanded_bugfix.roof_entry_release = false;
-- stock and ACE games) ----------------------------------------------------------------------------------------------------
-- BuildingVisionService:_roof_renderer_changed (services/client/building_vision/building_vision_service.lua; stock 188-195,
-- our baked copy with the cutaway fix 218-227) stores a new VisibilityEntry for a roof in self.roofs[id] without
-- destroying the entry already there. renderer_changed calls it for a roof widget (stock :262-264) after clearing only
-- the general lookup, so every renderer change of a roof widget leaves the old entry's visibility override handle alive
-- for good: nothing updates or destroys it any more (renderer_destroyed, :142-145, destroys only the newest entry), and
-- the render entity keeps one more override. A blocks widget's roof already destroys its old entry first (:271-274). Now
-- an entry already stored for that roof is destroyed the same way (and dropped) before the service's function makes the
-- new one; the rest is the service's function as it is. ACE does not touch this file. With another mod: its own fix of
-- this bug (v343_roof_visibility.lua, in _roof_renderer_changed and renderer_destroyed) pins stock's lines and so cannot
-- install on our baked copy; where it did install (a stock file), ours stands down. Its xray_fallback (another, opt-in
-- feature of that mod: wall-less roofs in x-ray) is a pass-through over _roof_renderer_changed that always calls the
-- function under it first: ours goes over it when it is there (the other mod loaded first) and it goes over ours
-- otherwise, the same in both orders. Night run 5 (no ACE, the other mod's client first): ours stood down for any
-- function of that mod in the slot, so neither mod fixed this bug.
local VISION_FILE = 'stonehearth/services/client/building_vision/building_vision_service.lua'

local function fix_roof_entry_release()
   if config('roof_entry_release', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.roof_entry_release = false; default true)'
   end
   local ok, BVS = pcall(radiant.mods.require, 'stonehearth.services.client.building_vision.building_vision_service')
   if not ok or type(BVS) ~= 'table' then
      return 'BuildingVisionService not found'
   end
   local prev = BVS._roof_renderer_changed
   if PAIRS.holds(prev, 'v343_roof_visibility.lua') or PAIRS.holds(BVS.renderer_destroyed, 'v343_roof_visibility.lua') then
      return 'another mod\'s fix of this bug holds BuildingVisionService:_roof_renderer_changed / renderer_destroyed (v343_roof_visibility.lua)'
   end
   local over_xray = PAIRS.holds(prev, 'xray_fallback.lua')
   if over_xray then
      -- the file under the other mod's pass-through: renderer_destroyed (which it does not wrap) at our baked or stock span
      if not same_span(BVS.renderer_destroyed, VISION_FILE, 121, 173) and not same_span(BVS.renderer_destroyed, VISION_FILE, 93, 145) then
         return 'another mod\'s xray_fallback holds BuildingVisionService:_roof_renderer_changed and renderer_destroyed is not the stock one or our baked one ('
               .. VISION_FILE .. ':93-145 / 121-173)'
      end
   else
      local info = type(prev) == 'function' and debug and debug.getinfo and debug.getinfo(prev, 'S')
      if info and type(info.source) == 'string' and (info.source:gsub('\\', '/')):find(OTHER_MOD .. '/patches/', 1, true) then
         return 'another function of the other mod holds BuildingVisionService:_roof_renderer_changed ('
               .. (info.source:gsub('\\', '/'):gsub('^.*' .. OTHER_MOD .. '/patches/', '')) .. ')'
      end
      if not same_span(prev, VISION_FILE, 218, 227) and not same_span(prev, VISION_FILE, 188, 195) then
         return 'BuildingVisionService:_roof_renderer_changed is not the stock one or our baked one (' .. VISION_FILE .. ':188-195 / 218-227)'
      end
   end
   local n = { released = 0 }
   stonehearth_expanded_bugfix_client._roof_entry_release = n                       -- (offline test)
   BVS._roof_renderer_changed = function(self, render_entity, entity, ...)
      local roofs = self.roofs
      local id = entity and entity:get_id()
      local old = type(roofs) == 'table' and id ~= nil and roofs[id] or nil
      if old then
         roofs[id] = nil
         pcall(old.destroy, old)                                       -- (as renderer_destroyed: the entry's override handle)
         n.released = n.released + 1
         if n.released == 1 or n.released % 1000 == 0 then
            log(string.format('roof_entry_release: patched code is running: a roof\'s old visibility entry was destroyed before its new one (%d times)', n.released))
         end
      end
      return prev(self, render_entity, entity, ...)
   end
   log('roof_entry_release: on (a roof\'s renderer change destroys its old visibility entry'
         .. (over_xray and '; over another mod\'s xray_fallback pass-through)' or ')'))
end

-- Gameplay fixes, client half (2026-12-05) --------------------------------------------------------------------------------
-- Base-game bugs another mod fixes too, approved by the user on 2026-12-05 (on by default, own switch each). Written from
-- the stock 1.1.0.949 files. Both apply when this file loads (the end of stonehearth_client.lua, before any other mod's
-- client script, so before the other mod's install; its own pin then skips its twin); the template part of
-- stairs_hole_keep at radiant:required_loaded with the others.
local GPC = { n = {}, result = {} }
stonehearth_expanded_bugfix_client._other_gameplay = GPC                             -- (offline test)
local function gpc_ran(name, what)
   local c = (GPC.n[name] or 0) + 1
   GPC.n[name] = c
   if c == 1 or c % 100 == 0 then
      log(string.format('%s: patched code is running: %s (%d times)', name, what, c))
   end
end
local function gpc_require(path)
   local ok, M = pcall(radiant.mods.require, path)
   if ok and type(M) == 'table' then
      return M
   end
   return nil
end

-- FIX first_ping_shown (multiplayer) stock signal_service.lua:88-103 SignalService:_on_signals_changed. Map pings
-- (Alt + click in multiplayer) reach each client through a trace on the chat service's signal list. The client keeps
-- _last_signal_timestamp, the time up to which pings count as already seen. It starts out nil, and while it is nil the
-- handler draws nothing and only sets it from the newest entry (:94-102), so that pings from before the player joined
-- are not replayed. But an empty list returns at :90-92, before that time is set. A session normally starts with no
-- pings at all, so the trace's first call sees an empty list and the time stays nil; the first real ping of the session,
-- this player's or anyone's, then arrives as the call that is treated as old history, and it is never drawn.
-- Now, while the time is still unset, an empty list sets it to 0: every ping after that is newer and is drawn by stock's
-- loop, which keeps the time up to date as before. A first call whose list already holds pings is left to stock (those
-- pings are skipped as history).
local SIGNAL_FILE = 'stonehearth/services/client/signal/signal_service.lua'
GPC.first_ping_shown = function()
   if config('first_ping_shown', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.first_ping_shown = false; default true)'
   end
   local SS = gpc_require('stonehearth.services.client.signal.signal_service')
   if not SS then
      return 'SignalService not found'
   end
   local other_mod = PAIRS.pair('first_ping_shown', SS._on_signals_changed)
   if other_mod then
      return other_mod
   end
   if not same_span(SS._on_signals_changed, SIGNAL_FILE, 88, 103) then
      return 'SignalService:_on_signals_changed is not the stock one (' .. SIGNAL_FILE .. ':88-103)'
   end
   local stock_changed = SS._on_signals_changed
   SS._on_signals_changed = function(self, ...)
      if self._last_signal_timestamp == nil and self._chat_service ~= nil then
         local data = self._chat_service:get_data()
         local signals = type(data) == 'table' and data.signals
         if type(signals) == 'table' and #signals == 0 then
            self._last_signal_timestamp = 0             -- [stonehearth_expanded] stock: stays nil, the next ping counts as old
            gpc_ran('first_ping_shown', 'no ping before this session: the first one will be shown')
         end
      end
      return stock_changed(self, ...)
   end
   log('first_ping_shown: on (an empty signal list starts the seen-up-to time at 0, so no first ping is taken for history)')
end

-- FIX stairs_hole_keep, client side (BUILDING): the same fix as the server's (bugfix_server.lua, its section
-- explains the bug), for the client's own building data: the hole tool's local preview, the building editor's copies and
-- the template preview (building_client_service.lua load_building_command -> template_utils.load_template_as_temp ->
-- StairsData_FromJson, then TempBuilding:finish draws shape minus hole: stock draws the stairs whole).
local STAIRS_FILE = 'stonehearth/lib/building/stairs_data.lua'
local BUILDING_DATA_FILE = 'stonehearth/lib/building/building_data.lua'
GPC.stairs_hole_keep = function()
   if config('stairs_hole_keep', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.stairs_hole_keep = false; default true)'
   end
   local SD = gpc_require('stonehearth.lib.building.stairs_data')
   local BD = gpc_require('stonehearth.lib.building.building_data')
   local WU = gpc_require('stonehearth.lib.building.wall_utils')
   if not SD or not BD or not WU then
      return 'StairsData / BuildingData / wall_utils not found'
   end
   local other_mod = PAIRS.pair('stairs_hole_keep', SD._new, SD.dangerous_rotate)
   if other_mod then
      return other_mod
   end
   if not same_span(SD._new, STAIRS_FILE, 232, 276) or not same_span(SD.dangerous_rotate, STAIRS_FILE, 310, 355)
         or not same_span(SD.__init, STAIRS_FILE, 53, 64) or not same_span(BD.rotate, BUILDING_DATA_FILE, 37, 44)
         or not same_span(BD._init, BUILDING_DATA_FILE, 46, 61) then
      return 'StairsData _new / dangerous_rotate / __init or BuildingData rotate / _init are not the stock ones ('
            .. STAIRS_FILE .. ':232-276, 310-355, 53-64; ' .. BUILDING_DATA_FILE .. ':37-44, 46-61)'
   end
   local Point3 = _radiant.csg.Point3
   SD._new = function(self, params)                                            -- stock stairs_data.lua:232-276
      local p1 = params.p1 or self.p1
      local p2 = params.p2 or self.p2
      local origin = params.origin or (self.origin + Point3(0, 0, 0))
      local stride = params.stride or self.stride
      local height = params.height or self.height
      local style = params.style or self.style
      local facing = params.facing or self.facing
      local fixtures = params.fixtures or self.fixtures
      local masks = params.masks or self.masks
      local masked = params.masked or self.masked
      local color_region = params.color_region or self.color_region
      local supported = params.supported or self.supported
      local supports = params.supports or self.supports
      local adjacent = params.adjacent or self.adjacent
      local stairs_brush = params.stairs_brush or self.stairs_brush
      local invalid_placement = self.invalid_placement
      local hole_region = params.hole_region or self.hole_region
      if params.invalid_placement ~= nil then
         invalid_placement = params.invalid_placement
      end
      return SD(self.building_id, self.bid, p1, p2, origin, height, stride, style, facing, stairs_brush,
            fixtures, masks, masked, supports, supported, adjacent, color_region, invalid_placement,
            hole_region)                                                       -- [stonehearth_expanded] stock drops it
   end
   SD.dangerous_rotate = function(self, point_w, degrees)                      -- stock stairs_data.lua:310-355
      degrees = degrees % 360
      degrees = (degrees + 360) % 360

      local new_p1 = WU.rotate_point(self.p1, degrees, (point_w - self:get_world_origin()).xz)
      local new_p2 = WU.rotate_point(self.p2, degrees, (point_w - self:get_world_origin()).xz)

      if degrees == 90 then
         new_p1.x = new_p1.x + 1
         new_p2.x = new_p2.x + 1
      elseif degrees == 180 then
         new_p1.x = new_p1.x + 1
         new_p2.x = new_p2.x + 1

         new_p1.y = new_p1.y + 1
         new_p2.y = new_p2.y + 1
      elseif degrees == 270 then
         new_p1.y = new_p1.y + 1
         new_p2.y = new_p2.y + 1
      end

      local new_facing = SD.rotate_facing(self.facing, degrees)
      local new_color_region, new_hole_region = BD.rotate(self, point_w, degrees)

      return self:__init(self.building_id, self.bid, new_p1, new_p2, self.origin, self.height, self.stride, self.style,
            new_facing, self.stairs_brush, self.fixtures, self.masks, self.masked, self.supports, self.supported,
            self.adjacent, new_color_region, self.invalid_placement,
            new_hole_region)                                                   -- [stonehearth_expanded] stock drops it
   end
   GPC.stairs_core = true
   log('stairs_hole_keep: on (client: stairs keep the holes cut into them)')
end
-- the template import (the preview): the global StairsData_FromJson of the template utils file (stock's, or ACE's copy of
-- that file), wrapped as on the server
GPC.stairs_hole_template = function()
   if not GPC.stairs_core then
      return nil
   end
   gpc_require('stonehearth.lib.building.template_utils')
   local from_json = rawget(_G, 'StairsData_FromJson')
   if not (same_span(from_json, 'stonehearth/lib/building/template_utils.lua', 118, 147)
         or same_span(from_json, 'stonehearth_ace/lib/building/template_utils.lua', 121, 150)) then
      return 'the template import StairsData_FromJson is not the stock / ACE one; holes cut into stairs are kept, a template preview\'s stairs holes are not'
   end
   local Region3 = _radiant.csg.Region3
   rawset(_G, 'StairsData_FromJson', function(json, building_id, bidmap, ...)
      local data = from_json(json, building_id, bidmap, ...)
      if type(json) == 'table' and json.hole_region ~= nil and type(data) == 'table' then
         local ok, hole = pcall(function()
               local r = Region3()
               r:load(json.hole_region)
               return r
            end)
         if ok and hole and not hole:empty() and (data.hole_region == nil or data.hole_region:empty()) then
            data.hole_region = hole
            gpc_ran('stairs_hole_keep', 'a template preview\'s stairs part keeps its hole')
         end
      end
      return data
   end)
   return nil
end

do
   for _, name in ipairs({ 'first_ping_shown', 'stairs_hole_keep' }) do
      local ok, why = pcall(GPC[name])
      GPC.result[name] = (not ok and ('error: ' .. tostring(why))) or why
   end
end
local function fix_first_ping_shown()
   return GPC.result.first_ping_shown
end
local function fix_stairs_hole_keep()
   if GPC.result.stairs_hole_keep ~= nil then
      return GPC.result.stairs_hole_keep
   end
   local ok, why = pcall(GPC.stairs_hole_template)
   if not ok or why then
      log('stairs_hole_keep: template part NOT applied (' .. tostring(why) .. ')')
   else
      log('stairs_hole_keep: template part on (a template preview\'s stairs keep their holes)')
   end
   return nil
end

-- FIX sky_light_order (VISUAL; on by default; off: mods.stonehearth_expanded_bugfix.sky_light_order = false;
-- catalogue B12; stock and ACE games) -----------------------------------------------------------------------------------
-- A sky file gives each light a list of points { time = <event name>, value = ... } in the order of the day, and
-- SkyRenderer:_find_value (services/client/sky_renderer/sky_renderer_service.lua:596-619) walks that list in order. In the
-- sun's light_colors of two skies the fifth point is labelled 'sunset_start' (20:00) where 'sunrise_end' (07:00) belongs,
-- between 'sunrise_peak_end' and 'midday': stock data/weather/snow/snow_sky_settings.json (snow) and ACE's
-- data/weather/rain_chilly/rain_chilly_sky_settings.json (chilly rain). So from 06:30 to 20:00 the light runs towards
-- that point's full-daylight value, and at 20:00 it drops in one step to the next point's evening value, where every
-- other sky dims from midday on. (A scan of every stock and ACE 0.9.6.22c sky file found no other point out of order.)
-- Now SkyRenderer:parse_sky_settings (142-175) reads that point as 'sunrise_end': only a point labelled 'sunset_start'
-- right after 'sunrise_peak_end' and right before 'midday' (no other event lies between those two), in a celestial's
-- light_colors / ambient_colors / angles / depth_offset_values. It hands the stock function a copy with that label
-- changed; the loaded JSON stays as it is, and every other sky goes through unchanged. Runs on each sky load or weather
-- change, not per frame. ACE does not replace this file. With another mod: its own fix of this bug (v662_skylabel.lua)
-- wraps load_sky_settings_json and hands the parser a corrected copy of the same point, so ours then finds nothing to change:
-- both in place give the same sky (they set the same label), so neither stands down.
local SKY_FILE = 'stonehearth/services/client/sky_renderer/sky_renderer_service.lua'
local SKY_HISTORIES = { 'light_colors', 'ambient_colors', 'angles', 'depth_offset_values' }

local function shallow_copy(t)
   local c = {}
   for k, v in pairs(t) do
      c[k] = v
   end
   return c
end
-- a corrected copy of one point list, or nil when it holds no slipped label
local function sky_list_fixed(list)
   if type(list) ~= 'table' then
      return nil
   end
   local copy = nil
   for i = 2, #list - 1 do
      local prev, p, nxt = list[i - 1], list[i], list[i + 1]
      if type(prev) == 'table' and type(p) == 'table' and type(nxt) == 'table'
            and prev.time == 'sunrise_peak_end' and p.time == 'sunset_start' and nxt.time == 'midday' then
         copy = copy or shallow_copy(list)
         local point = shallow_copy(p)
         point.time = 'sunrise_end'
         copy[i] = point
      end
   end
   return copy
end
-- the sky settings with every slipped label corrected (a copy) and the lists' names, or nil when there is none
local function sky_settings_fixed(sky_settings)
   if type(sky_settings) ~= 'table' or type(sky_settings.celestials) ~= 'table' then
      return nil
   end
   local bodies, names = nil, {}
   for i, body in pairs(sky_settings.celestials) do
      if type(body) == 'table' then
         local fixed_body = nil
         for _, key in ipairs(SKY_HISTORIES) do
            local list = sky_list_fixed(body[key])
            if list then
               fixed_body = fixed_body or shallow_copy(body)
               fixed_body[key] = list
               names[#names + 1] = tostring(body.name) .. '.' .. key
            end
         end
         if fixed_body then
            bodies = bodies or shallow_copy(sky_settings.celestials)
            bodies[i] = fixed_body
         end
      end
   end
   if not bodies then
      return nil
   end
   local fixed = shallow_copy(sky_settings)
   fixed.celestials = bodies
   return fixed, table.concat(names, ', ')
end
stonehearth_expanded_bugfix_client._sky_settings_fixed = sky_settings_fixed     -- (offline test)

local function fix_sky_light_order()
   if config('sky_light_order', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.sky_light_order = false; default true)'
   end
   local ok, SR = pcall(radiant.mods.require, 'stonehearth.services.client.sky_renderer.sky_renderer_service')
   if not ok or type(SR) ~= 'table' then
      return 'SkyRenderer not found'
   end
   -- (runner 8, 2026-12-05: in ACE games one of the two client loads found this slot not stock, and no other mod names
   -- the function; so our own wrapper from an earlier load of this client counts as in place, and any other holder is
   -- named in the NOT applied line)
   local held = SR.parse_sky_settings
   if held ~= nil and held == rawget(SR, '_stonehearth_expanded_sky_light_order') then
      log('sky_light_order: on (already in place from an earlier load of this client)')
      return nil
   end
   if not same_span(held, SKY_FILE, 142, 175) then
      local info = type(held) == 'function' and debug and debug.getinfo and debug.getinfo(held, 'S')
      local where = info and (tostring(info.source):gsub('\\', '/'):gsub('^@', '') .. ':' .. tostring(info.linedefined) .. '-'
            .. tostring(info.lastlinedefined)) or tostring(held)
      return 'SkyRenderer:parse_sky_settings is not the stock one (' .. SKY_FILE .. ':142-175; held by ' .. where .. ')'
   end
   local n = { fixed = 0 }
   stonehearth_expanded_bugfix_client._sky_light_order = n                          -- (offline test)
   local stock_parse = SR.parse_sky_settings
   SR.parse_sky_settings = function(self, sky_settings)
      local fixed, names = sky_settings_fixed(sky_settings)
      if fixed then
         n.fixed = n.fixed + 1
         if n.fixed == 1 or n.fixed % 1000 == 0 then
            log(string.format('sky_light_order: patched code is running: a sky point between sunrise_peak_end and midday read as sunrise_end, not sunset_start (%s; %d sky loads)',
                  names, n.fixed))
         end
         return stock_parse(self, fixed)
      end
      return stock_parse(self, sky_settings)
   end
   rawset(SR, '_stonehearth_expanded_sky_light_order', SR.parse_sky_settings)
   log('sky_light_order: on (a sky point labelled sunset_start between sunrise_peak_end and midday is read as sunrise_end: snow, ACE chilly rain)')
end

-- -----------------------------------------------------------------------------------------------------------------------
local ORDER = { 'combat_music_hold', 'stairs_rotate_left', 'client_has_buff', 'party_outline_release', 'path_redraw_skip',
                'presence_beacon_wait', 'ambient_same_track', 'roof_entry_release', 'first_ping_shown', 'stairs_hole_keep', 'sky_light_order' }
local APPLY = { combat_music_hold = fix_combat_music_hold, stairs_rotate_left = fix_stairs_rotate_left,
                client_has_buff = fix_client_has_buff, party_outline_release = fix_party_outline_release,
                path_redraw_skip = fix_path_redraw_skip, presence_beacon_wait = fix_presence_beacon_wait,
                ambient_same_track = fix_ambient_same_track, roof_entry_release = fix_roof_entry_release,
                first_ping_shown = fix_first_ping_shown, stairs_hole_keep = fix_stairs_hole_keep, sky_light_order = fix_sky_light_order }
stonehearth_expanded_bugfix_client._fixes = APPLY

function stonehearth_expanded_bugfix_client:_apply()
   for _, name in ipairs(ORDER) do
      local ok, err = pcall(APPLY[name])
      if not ok then
         log(name .. ': NOT applied (error: ' .. tostring(err) .. ')')
      elseif err then
         log(name .. ': NOT applied (' .. tostring(err) .. ')')
      else
         log(name .. ': applied')
      end
   end
end

radiant.events.listen(radiant, 'radiant:required_loaded', stonehearth_expanded_bugfix_client, stonehearth_expanded_bugfix_client._apply)

return stonehearth_expanded_bugfix_client

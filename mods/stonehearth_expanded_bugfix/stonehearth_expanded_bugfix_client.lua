-- Stonehearth Expanded bug guards, client side: stock (base game) client Lua only, same rules as stonehearth_expanded_bugfix_server.lua (each fix
-- replaces a stock function only if it is exactly the stock 1.1.0.949 one, by source file + line span; stands down if AOC
-- is installed). ACE games: the client sound service is ACE's, so the ACE version of a fix lives in stonehearth_expanded_ace.
-- Baked into stonehearth.smod as stonehearth/stonehearth_expanded/bugfix_client.lua (patches\smod_add.txt, loaded by the patched
-- stonehearth_client.lua); this file in mods\stonehearth_expanded_bugfix stays the single source, and a deployed dev copy next to the
-- baked one does nothing. Settings (user_settings.json, optional): mods.stonehearth_expanded_bugfix.<fix>.
--
--   combat_music_hold  (on by default, AUDIO; off: mods.stonehearth_expanded_bugfix.combat_music_hold = false, or the hold in seconds; our catalogue
--                   B11, AOC README V-804; docs\music_bugs.md) stock sound_service.lua:189-213 Sound:_on_threat_changed:
--                   the combat music was faded out the moment the threat level dropped to 0.05 or less, so every short
--                   pause in a raid (the last visible raider dead, the next group not seen yet) ended the combat music
--                   and the next sighting started the playlist again from its first track (each start opens and decodes
--                   the music file on the client's main thread). Now the music is held for 20 s (or the set seconds)
--                   after the fight seems over; a fight that resumes in that time keeps the track that is playing. When
--                   the hold runs out the music fades out exactly as stock does (silent track, then the stinger),
--                   whatever the threat level is by then (a hostile in view that does not fight does not keep it on).
--                   Also: stock's 0.5 s fade-out timer no longer clears the combat music of a fight that resumed
--                   meanwhile. Hold values: true / 1 = 20 s, a number above 1 = seconds, anything else = off.
--   stairs_rotate_left (on by default, controls; off: mods.stonehearth_expanded_bugfix.stairs_rotate_left = false; AOC list V-519, catalogue B9)
--                   the stairs tool's rotate-left key turned the stairs right (both keys +90); it now turns them left.
--   client_has_buff (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.client_has_buff = false; dev-comment bug #4) stock
--                   radiant/modules/client_entities.lua:302-319: the client has_buff was false for every buff (it only
--                   read old saves' datastore form), so a soldier's Move onto a downed hearthling never rescued; now
--                   the plain ref-count table is read like the server does (count > 0). Applies with ACE too.
--   party_outline_release (on by default, VISUAL; off: mods.stonehearth_expanded_bugfix.party_outline_release = false; AOC list V-729, catalogue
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

if rawget(_G, 'stonehearth_expanded_bugfix_client') ~= nil then
   radiant.log.write_('stonehearth_expanded_bugfix', 0, 'stonehearth_expanded_bugfix: client already loaded (baked copy), this copy does nothing')
   return stonehearth_expanded_bugfix_client
end

stonehearth_expanded_bugfix_client = {}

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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
-- AOC list V-519, catalogue B9 (our words). Stock stairs_tool.lua _on_keyboard_event (243-268): both rotate keys add 90
-- degrees, so 'build:rotate:left' turns the stairs the same way as 'build:rotate:right'. With
-- mods.stonehearth_expanded_bugfix.stairs_rotate_left = true the left key turns them the other way (-90); everything else is stock's
-- code (the new facing, the consumed key, the redraw from the last start point). The tool binds this method when it is
-- created (stairs_tool.lua:46), so tools opened after the load use it. ACE does not replace the stairs tool.
local STAIRS_FILE = 'stonehearth/services/client/building/stairs_tool.lua'

local function fix_stairs_rotate_left()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('stairs_rotate_left', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.stairs_rotate_left = false; default true)'
   end
   local ok1, ST = pcall(radiant.mods.require, 'stonehearth.services.client.building.stairs_tool')
   local ok2, StairsData = pcall(radiant.mods.require, 'stonehearth.lib.building.stairs_data')
   if not ok1 or type(ST) ~= 'table' or not ok2 or type(StairsData) ~= 'table' or type(StairsData.rotate_facing) ~= 'function' then
      return 'StairsTool / StairsData not found'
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
-- AOC list V-729, catalogue B4 (our words). Stock services/client/party_editor: party_renderer.lua PartyRenderer:destroy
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
-- Applies only if _update_shape and on_config_changed are the stock ones (file and line spans); stands down with AOC.
-- Counts skipped and stock updates in stonehearth_expanded_bugfix_client._path_redraw_skip.
local PATH_RENDERER_FILE = 'stonehearth/renderers/pathfinder/pathfinder_renderer.lua'

local function fix_path_redraw_skip()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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

-- -----------------------------------------------------------------------------------------------------------------------
local ORDER = { 'combat_music_hold', 'stairs_rotate_left', 'client_has_buff', 'party_outline_release', 'path_redraw_skip',
                'presence_beacon_wait' }
local APPLY = { combat_music_hold = fix_combat_music_hold, stairs_rotate_left = fix_stairs_rotate_left,
                client_has_buff = fix_client_has_buff, party_outline_release = fix_party_outline_release,
                path_redraw_skip = fix_path_redraw_skip, presence_beacon_wait = fix_presence_beacon_wait }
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

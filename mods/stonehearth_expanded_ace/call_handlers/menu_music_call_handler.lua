-- stonehearth_expanded_ace:set_menu_music (client endpoint; 1.1 item 1, user 2026-11-28): Settings > Sound "Restore
-- default main menu music" applied at once, without a restart. Called by ui/expanded_ace_ui.js after OK with 0 (On: the
-- game's own title track) or 1 (Off: PATCH 25's season-event music); the page also saves the choice as PATCH 25's
-- switch (mods.stonehearth.stonehearth_expanded_event_menu_music) for the next start. The work is in
-- stonehearth_expanded_ace_client.set_menu_music; this answers its status ('off', 'on' or 'not applied: <why>') and the
-- title screen's track now (title_track, the stock sound service's pick).
local MenuMusicCallHandler = class()

function MenuMusicCallHandler:set_menu_music(session, response, mode)
   local client = rawget(_G, 'stonehearth_expanded_ace_client')
   if type(client) ~= 'table' or type(client.set_menu_music) ~= 'function' then
      return { result = 'not applied: stonehearth_expanded_ace_client is not loaded' }
   end
   local result = client.set_menu_music(mode)
   return { result = result, title_track = client.menu_track and client.menu_track() or nil }   -- (title_track: what plays now)
end

return MenuMusicCallHandler

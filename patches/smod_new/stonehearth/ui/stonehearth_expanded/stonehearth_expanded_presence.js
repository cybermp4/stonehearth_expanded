// Stonehearth Expanded: Discord Rich Presence, the UI half (docs\discord_presence.md; hook half: native\hook\discord.h + discord_core.h).
// Every 5 s this script works out the card's texts from data the UI already has, and sends them to the hook ONLY when
// they changed (plus once a minute, so a dropped update heals): GET /stonehearth/ui/stonehearth_expanded_hook/presence/<payload>,
// payload = base64url of "key=value" lines (m, scr, d, s, lt, si, st, pc, pm, j). The hook talks to the local Discord app.
// The card's "Get Stonehearth Expanded" button (the project page) is added by the hook (discord_core.h kModPageUrl).
// - Without our hook, or with discord=0 in features.ini, that path is a 404: the script stops and adds no Settings row.
// - The player's choice: Settings (System tab) > "Discord status" On (default) / On, with town name; saved as
//   stonehearth_expanded_options.discord_presence (1 / 2) in user_settings.json, read every 15 s. There is no Off (user, play test
//   2026-11-22: "lets just do the 2 on settings"); Discord's own activity-sharing setting hides the card. A saved 0
//   from the play-test build counts as On and is rewritten as 1 once, so the row shows a choice.
// - Screens (App.getCurrentScreenName() + the shell's routed view, ui/shell/shell.js; the same under ACE): the title
//   screen "In the main menu"; the new-town screens (story, roster, loadout, map, world generation, and placing the
//   camp before any hearthling exists) "Starting a new town"; a game whose data is not in yet "Loading a town".
//   (App.gameView exists from the start, so it cannot tell the title screen from a game: play test 2026-11-22, the
//   main menu read "In a town".) Loading a save runs on the engine's own loading page, where this script is not loaded.
// - The town name is only sent with "On, with town name". Never sent: player or Steam names, the save name, paths.
// - Server values (date, season, weather, max players) are read with one-shot traces (create, first answer, destroy;
//   destroyed after 10 s if no answer came), at most once a minute; no trace is kept open (docs\ui_leak.md).
// - Multiplayer stays on Steam: this shows the party size; Join would only hand a join to the game's own Steam join.
// - Join through Discord (user, 2026-11-22, DP8 "as proposed"): a Settings row "Join through Discord", Ask me (default)
//   / Off, saved as stonehearth_expanded_options.discord_join (1 / 0). The host accepts with Discord's own "Invite to Join" button; there is
//   no in-game prompt. ONE switch, the hook's discord_join (its default in stonehearth_expanded.cpp, ON since beta 3, which is
//   the two-player join test; discord_join=0 in features.user.ini turns it off; doc section 15): with it on, the hook
//   answers the start question "okj" and only then is there a row and can j=1 be sent; otherwise no row and j=0
//   always. The hook adds its own checks (the engine must advertise its game to Steam).
// - Also here, independent of Discord: the town and hearthling names for the bug report's name scrubbing
//   (<game>\stonehearth_expanded\names.txt through GET .../stonehearth_expanded_hook/names/...; hook: names_file.h). See "names.txt" below.
(function () {
   if (window.ShExpPresence) { return; }
   var P = window.ShExpPresence = { version: 1 };
   var BASE = '/stonehearth/ui/stonehearth_expanded_hook/presence';
   var SEP = ' ' + String.fromCharCode(0xB7) + ' ';          // space, middle dot, space (this file stays ASCII)
   var joinReady = false;                           // the hook's Join switch is on (its start answer was "okj")
   var SMALL_LOGO = 'logo';                         // the "S" art asset: small image in the menu / while loading
   var mode = 1;                                    // 1 on, 2 on with town name
   var joinMode = 1;                                // 1 ask me, 0 off (read only while joinReady)
   var stopped = false, registered = false, lastText = null, lastSentAt = 0, migrated = false;
   var info = { day: null, season: '', weatherKey: '', weatherName: '', maxPlayers: 0, secPerDay: 0, speed: null,
                clockRead: false, firstSlowAt: 0 };
   var lastSlowRead = 0, lastSpeedRead = 0, lastConfigRead = 0;
   // The shell's views of the new-town flow (ui/shell/shell.js routes select_game_story, select_roster, loadout,
   // select_settlement, loading = world generation).
   var NEW_TOWN_VIEWS = { StonehearthSelectGameStoryView: 1, StonehearthSelectRosterView: 1, StonehearthLoadoutScreenView: 1,
                          StonehearthSelectSettlementView: 1, StonehearthLoadingScreenView: 1 };

   function b64url(s) {
      return btoa(unescape(encodeURIComponent(s))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
   }
   function clean(s) { return String(s === undefined || s === null ? '' : s).replace(/[\r\n]+/g, ' ').replace(/^\s+|\s+$/g, ''); }
   function tr(key) {
      if (!key) { return ''; }
      try { var r = i18n.t(key); return (r && r !== key) ? r : ''; } catch (e) { return ''; }
   }
   // the non-empty parts joined with SEP (a plain loop: no Array.filter, which the offline test engine lacks)
   function joinSet(a) { var r = []; for (var i = 0; i < a.length; i++) { if (a[i]) { r.push(a[i]); } } return r.join(SEP); }
   function log(msg) { try { console.log('stonehearth_expanded_presence: ' + msg); } catch (e) { } }
   // Our texts in the game's language (app.js stonehearthExpandedText, docs\translation.md), else the English here.
   // Key and English stay string literals (tools\make_expanded_locale.ps1 builds stonehearth_expanded_en.json from them).
   function T(key, english, values) {
      if (window.stonehearthExpandedText) { return window.stonehearthExpandedText(key, english, values); }
      return String(english).replace(/__([A-Za-z0-9_]+)__/g, function (m, k) { return values && values[k] !== undefined ? String(values[k]) : m; });
   }

   // One-shot read of a traced object: first answer, then destroy (also after 10 s without an answer).
   function readOnce(uri, components, done) {
      if (!uri) { return; }
      var t = null, finished = false;
      var finish = function () { if (finished) { return; } finished = true; try { if (t) { t.destroy(); } } catch (e) { } };
      try {
         t = components ? new RadiantTrace(uri, components) : radiant.trace(uri);
         t.progress(function (data) { if (finished) { return; } try { done(data); } catch (e) { } finish(); });
      } catch (e) { finish(); return; }
      setTimeout(finish, 10000);
   }

   // 'game', 'new' (the new-town screens) or 'menu' (title, mods and anything else in the shell)
   function screen() {
      var name = '';
      try { if (typeof App.getCurrentScreenName === 'function') { name = App.getCurrentScreenName(); } } catch (e) { }
      if (name === 'game') { return 'game'; }
      var view = '';
      try { view = String((App.shellView && App.shellView._lastViewName) || ''); } catch (e) { }
      if (NEW_TOWN_VIEWS[view]) { return 'new'; }
      try { if ($('#loadingScreen:visible').length) { return 'new'; } } catch (e) { }   // quick start: added without a route
      return 'menu';
   }

   function popData() {
      try { return (App.population && App.population.getPopulationData) ? App.population.getPopulationData() : null; } catch (e) { return null; }
   }
   // The kingdom's name from the population data: its locale key translated; a mod that gives plain text keeps it;
   // a locale key that did not resolve is left out.
   function kingdomName(pop) {
      var k = pop && pop.kingdom;
      if (!k || typeof k !== 'object' || !k.display_name) { return ''; }
      var t = tr(k.display_name);
      if (t) { return clean(t); }
      var raw = String(k.display_name);
      return (raw.indexOf('i18n(') === 0 || /^[A-Za-z0-9_]+:[A-Za-z0-9_.:]+$/.test(raw)) ? '' : clean(raw);
   }
   // the town's hearthling count, null while the population data is not in yet
   function citizenCount(pop) {
      var count = null;
      if (pop && pop.citizens) {
         if (typeof pop.citizens.size === 'number') { count = pop.citizens.size; }
         else { count = 0; $.each(pop.citizens, function (k) { if (k !== 'size') { count++; } }); }
      }
      return count;
   }

   // ---------------------------------------------------------------- slow data (once a minute, in game only)
   function readSlow() {
      lastSlowRead = Date.now();
      if (!info.firstSlowAt) { info.firstSlowAt = lastSlowRead; }
      var readClock = function () {
         radiant.call('stonehearth:get_clock_object').done(function (o) {
            readOnce(o && o.clock_object, null, function (date) {
               var d = null;
               if (date && typeof date.elapsed_time === 'number' && info.secPerDay > 0) {
                  d = Math.floor(date.elapsed_time / info.secPerDay) + 1;    // days since the town was founded
               }
               if (!(d > 0 && d < 1000000) && date && typeof date.day === 'number') { d = date.day + 1; }
               info.day = d;
               info.clockRead = true;
            });
         });
      };
      if (info.secPerDay) { readClock(); }
      else {                                                  // the day length first, so the day number never jumps
         $.get('/stonehearth/data/calendar/calendar_constants.json').done(function (c) {
            try {
               if (typeof c === 'string') { c = JSON.parse(c); }
               info.secPerDay = c.seconds_per_minute * c.minutes_per_hour * c.hours_per_day;
            } catch (e) { }
         }).always(readClock);
      }
      radiant.call('stonehearth:get_service', 'seasons').done(function (o) {
         readOnce(o && o.result, null, function (s) {
            info.season = s && s.current_season ? tr(s.current_season.display_name) : '';
         });
      });
      radiant.call('stonehearth:get_service', 'weather').done(function (o) {
         readOnce(o && o.result, { 'current_weather_state': {} }, function (w) {
            var st = w && w.current_weather_state;
            if (!st) { info.weatherKey = ''; info.weatherName = ''; return; }
            var icon = String(st.icon || '');
            var key = icon.substring(icon.lastIndexOf('/') + 1).replace(/\.png$/i, '').toLowerCase();
            info.weatherKey = /^[a-z0-9_]{1,32}$/.test(key) ? key : '';      // = the art asset name in the Discord app
            info.weatherName = tr(st.display_name);
         });
      });
      var gs = window.App && App.stonehearthClient && App.stonehearthClient.gameState;
      if (gs && gs.isMultiplayerEnabled) { readMaxPlayers(); }
   }

   // ---------------------------------------------------------------- max players (the party size's "of N")
   // The host changes it in game in the multiplayer menu: call_obj stonehearth.session_server set_max_players_command
   // (ui/game/multiplayer_menu/multiplayer_menu.js:220, the same under ACE). It used to be read once a minute only, so
   // the card kept "1 of 2" for up to a minute after 2 -> 3 (beta 2 feedback M2). Now the host's own change is seen in
   // radiant.call_obj and read again at once, and in a multiplayer game it is read every 15 s (how a guest learns of it).
   var lastMaxRead = 0, watchedCallObj = null;
   function readMaxPlayers() {
      lastMaxRead = Date.now();
      radiant.call_obj('stonehearth.session_server', 'get_max_players_command').done(function (r) {
         var n = r ? r.max_players : 0, before = info.maxPlayers;
         info.maxPlayers = (typeof n === 'number' && n >= 0 && n <= 64) ? Math.floor(n) : 0;
         if (info.maxPlayers !== before && !stopped) { setTimeout(tick, 0); }   // the new size now, not at the next tick
      });
   }
   // Wrapped from the 5 s tick (never inside the synchronous radiant.call_obj swap of app.js's startup retry, which puts
   // back what it found), and again if something replaced radiant.call_obj. Every call goes through unchanged.
   function watchMaxPlayers() {
      if (!window.radiant || typeof radiant.call_obj !== 'function' || radiant.call_obj === watchedCallObj) { return; }
      var inner = radiant.call_obj;
      watchedCallObj = function (obj, fn) {
         var d = inner.apply(this, arguments);
         if (obj === 'stonehearth.session_server' && fn === 'set_max_players_command') {
            try {
               if (d && typeof d.always === 'function') { d.always(function () { readMaxPlayers(); }); } else { readMaxPlayers(); }
            } catch (e) { }
         }
         return d;
      };
      radiant.call_obj = watchedCallObj;
   }

   function speedNow() {
      try {
         if (App.gameView && App.gameView.getGameSpeedData) {
            var d = App.gameView.getGameSpeedData();
            if (d && typeof d.curr_speed === 'number') { return d.curr_speed; }
         }
      } catch (e) { }
      if (Date.now() - lastSpeedRead > 15000) {             // fallback: the game speed service, one-shot
         lastSpeedRead = Date.now();
         radiant.call('stonehearth:get_game_speed_service').done(function (r) {
            readOnce(r && r.game_speed_service, null, function (s) { if (s && typeof s.curr_speed === 'number') { info.speed = s.curr_speed; } });
         });
      }
      return info.speed;
   }

   function connectedPlayers() {
      var n = 0;
      try {
         var CONNECTED = (App.constants && App.constants.multiplayer && App.constants.multiplayer.connection_state &&
                          App.constants.multiplayer.connection_state.CONNECTED) || 2;
         var data = App.presenceClient && App.presenceClient.getPresenceData ? App.presenceClient.getPresenceData() : null;
         if (data) { $.each(data, function (id, p) { if (p && p.connection_state === CONNECTED) { n++; } }); }
      } catch (e) { }
      return n;
   }

   // ---------------------------------------------------------------- the card
   var lastScr = '';
   function card() {
      var scr = screen();
      if (scr !== lastScr) {                                 // left a game: forget its slow data (the next game reads anew)
         if (scr !== 'game') {
            info.day = null; info.season = ''; info.weatherKey = ''; info.weatherName = ''; info.maxPlayers = 0; info.speed = null;
            info.clockRead = false; info.firstSlowAt = 0;
            lastSlowRead = 0; lastMaxRead = 0;
         }
         lastScr = scr;
      }
      // scr for the hook: menu | load | game (the hook's names; a new town counts as "load", so the game's elapsed time
      // starts when the town does)
      // Images (user, 2026-11-23): the large one is the Stonehearth Expanded logo (the hook's kLargeImage); the small
      // one is the weather in a town and the "S" logo (asset "logo") in the main menu and while a town loads or starts.
      var c = { scr: scr, d: '', s: '', lt: 'Stonehearth Expanded', si: SMALL_LOGO, st: 'Stonehearth', pc: 0, pm: 0, j: 0 };
      if (scr === 'menu') { c.d = T('discord.main_menu', 'In the main menu'); return c; }
      if (scr === 'new') { c.scr = 'load'; c.d = T('discord.new_town', 'Starting a new town'); return c; }
      if (Date.now() - lastSlowRead > 60000) { readSlow(); }
      var gsNow = App.stonehearthClient && App.stonehearthClient.gameState;
      if (gsNow && gsNow.isMultiplayerEnabled && Date.now() - lastMaxRead > 15000) { readMaxPlayers(); }

      var pop = popData();
      var count = citizenCount(pop);
      // Not everything is in yet (the first seconds after the game's UI starts): no half card (play test: "In a town"
      // and an empty second line for a few seconds). The clock read decides; after 10 s without it, go on anyway.
      if (count === null || !(info.clockRead || Date.now() - info.firstSlowAt > 10000)) {
         c.scr = 'load'; c.d = T('discord.loading_town', 'Loading a town'); return c;
      }
      // Placing the camp of a new town: no hearthling yet, day 1 (play test: "0 hearthlings" / "Day 1")
      if (count === 0 && !(info.day > 1)) { c.scr = 'load'; c.d = T('discord.new_town', 'Starting a new town'); return c; }
      var people = count === null ? '' : count === 1 ? T('discord.hearthlings_one', '1 hearthling')
                                                     : T('discord.hearthlings_other', '__n__ hearthlings', { n: count });
      // The kingdom (faction) right after the count, with both choices: it is the game's or a mod's kingdom, e.g.
      // "Ascendancy", "Clan Muramasa" (Workshop mod cm), "Serene League [W.I.P.]" (user, 2026-11-23: "it was right
      // after the number of hearthlings"; f681ff5 had hidden it with "On" on the wrong guess that it was a player's
      // own name). The town name only with "On, with town name".
      var kingdom = kingdomName(pop), town = '';
      if (mode === 2) { try { town = clean(App.stonehearthClient.settlementName()); } catch (e) { } }
      c.d = joinSet([town, people, kingdom]) || T('discord.in_town', 'In a town');
      c.si = ''; c.st = '';                                  // in a town the small image is the weather (below)

      var when = info.season && info.day ? T('discord.season_day', '__season__, day __day__', { season: info.season, day: info.day })
                                         : (info.day ? T('discord.day', 'Day __day__', { day: info.day }) : info.season);
      var sp = speedNow();
      var paused = sp === 0;
      var PAUSED = T('discord.paused', 'Paused');
      var gs = App.stonehearthClient && App.stonehearthClient.gameState;
      var mp = !!(gs && gs.isMultiplayerEnabled) && info.maxPlayers >= 2;
      if (mp) {
         var parts = [gs.isHostPlayer ? T('discord.hosting', 'Hosting') : T('discord.multiplayer', 'Multiplayer')];
         if (when) { parts.push(when); }
         if (paused) { parts.push(PAUSED); }
         c.s = parts.join(SEP);
         c.pc = Math.max(1, connectedPlayers());
         c.pm = info.maxPlayers;
         // Join may be offered only by the host, with room left, and with the player's OK (the hook adds its own checks)
         c.j = (joinReady && joinMode === 1 && gs.isHostPlayer && c.pc < c.pm) ? 1 : 0;
      } else {
         // no game speed on the card (user, 2026-11-21: "dont need to include game speed"); only "Paused" is shown
         c.s = joinSet([when, paused ? PAUSED : '']);
      }
      if (info.weatherKey) { c.si = info.weatherKey; c.st = info.weatherName || ''; }
      return c;
   }

   function payload(c) {
      var lines = ['m=' + mode, 'scr=' + c.scr, 'd=' + clean(c.d), 's=' + clean(c.s), 'lt=' + clean(c.lt),
                   'si=' + c.si, 'st=' + clean(c.st), 'pc=' + c.pc, 'pm=' + c.pm, 'j=' + c.j];
      return lines.join('\n');
   }

   function send(text, then) {
      $.ajax({ url: BASE + '/' + b64url(text), dataType: 'text', cache: false })
         .done(function (reply) {
            if (reply === 'auth' || reply === 'dead' || reply === 'off') {
               stopped = true;                                // Discord refused us / hook stopped it / benchmark run
               log('stopped (hook says "' + reply + '")');
            }
            if (then) { then(reply); }
         })
         .fail(function () { stopped = true; log('the hook does not answer the presence path - stopped'); });
   }

   function readConfig() {
      lastConfigRead = Date.now();
      radiant.call('radiant:get_config', 'stonehearth_expanded_options.discord_presence').done(function (o) {
         var v = o ? o['stonehearth_expanded_options.discord_presence'] : undefined;
         mode = v === 2 ? 2 : 1;
         if (v === 0 && !migrated) {                          // "Off" of the play-test build: now On, saved so the row shows it
            migrated = true;
            radiant.call('radiant:set_config', 'stonehearth_expanded_options.discord_presence', 1);
         }
      });
      if (joinReady) {
         radiant.call('radiant:get_config', 'stonehearth_expanded_options.discord_join').done(function (o) {
            var v = o ? o['stonehearth_expanded_options.discord_join'] : undefined;
            joinMode = (v === 0 || v === 1) ? v : 1;
         });
      }
   }

   function tick() {
      if (stopped) { return; }
      watchMaxPlayers();
      if (Date.now() - lastConfigRead > 15000) { readConfig(); }
      var text;
      try { text = payload(card()); } catch (e) { return; }
      var now = Date.now();
      if (text === lastText && now - lastSentAt < 60000) { return; }
      lastText = text; lastSentAt = now;
      send(text);
   }

   function registerRow() {
      if (registered) { return; }
      registered = true;
      window.ShExpSettings = window.ShExpSettings || { entries: [] };
      var entry = {
         key: 'discord_presence', label: T('discord.setting.label', 'Discord status'), restart: false, def: 1, tab: 'system',
         text: T('discord.setting.text',
                 'Shows what you are doing in Stonehearth Expanded on your Discord profile (needs the Discord app running ' +
                 'on this PC). Sent only to the Discord app on this PC. To hide it, turn off activity sharing in Discord\'s ' +
                 'own settings (Activity Privacy). Applies within a few seconds.'),
         options: [
            { value: 1, label: T('discord.setting.on', 'On'), ram: 0, vram: 0,
              text: T('discord.setting.on_text',
                      'Hearthling count, kingdom, season and day, whether the game is paused, the weather, and in multiplayer the ' +
                      'number of players, with a "Get Stonehearth Expanded" button that links to the mod\'s page. No town name.') },
            { value: 2, label: T('discord.setting.on_town', 'On, with town name'), ram: 0, vram: 0,
              text: T('discord.setting.on_town_text', 'The same, plus your town\'s name.') }
         ]
      };
      if (ShExpSettings.register) { ShExpSettings.register(entry); } else { ShExpSettings.entries.push(entry); }
      if (joinReady) { registerJoinRow(); }
   }

   // Only with the hook's Join switch on (discord_join, on by default since beta 3). Applies to the games you host; you
   // always accept in Discord.
   function registerJoinRow() {
      var entry = {
         key: 'discord_join', label: T('discord.join.label', 'Join through Discord'), restart: false, def: 1, tab: 'system',
         text: T('discord.join.text',
                 'While you host a multiplayer game with room left, friends can press "Ask to Join" on your Discord status. ' +
                 'Discord shows you their request with its own "Invite to Join" button; nobody joins unless you press it. ' +
                 'The game still connects through Steam, as a Steam invite does. Applies within a few seconds.'),
         options: [
            { value: 1, label: T('discord.join.ask', 'Ask me'), ram: 0, vram: 0,
              text: T('discord.join.ask_text', 'Friends can ask to join your hosted game; you accept in Discord.') },
            { value: 0, label: T('discord.join.off', 'Off'), ram: 0, vram: 0,
              text: T('discord.join.off_text', 'No "Ask to Join" on your Discord status.') }
         ]
      };
      if (ShExpSettings.register) { ShExpSettings.register(entry); } else { ShExpSettings.entries.push(entry); }
   }

   // ---------------------------------------------------------------- names.txt for bug reports (hook: names_file.h)
   // The launcher's bug report removes the town name and the hearthlings' names from the report zip and the issue text
   // (docs\launcher_design.md, report feature 5). The hook writes them to <game>\stonehearth_expanded\names.txt, one per line (player
   // installs only; it answers "off" otherwise). Sent when a game is in (a loaded save; the first hearthlings of a new
   // town), a few seconds after a save (every radiant:client:save_game: the save menu, autosave, ACE's save view) or a
   // rename (stonehearth:set_custom_name), never per tick: the 5 s check only looks at the screen and the count. Own
   // switch (report_names): works with Discord off too. Names go to the hook only, never to Discord.
   var NAMES_BASE = '/stonehearth/ui/stonehearth_expanded_hook/names';
   var NAMES_CHUNK = 1500;                        // base64url characters per request (the hook takes up to 1800)
   var NAMES_MAX = 2000;                          // names per list (a town has at most a few hundred)
   var nm = { off: false, inGame: false, hadCitizens: false, gen: Math.floor(Date.now() / 1000) % 100000000,
              busy: false, again: false, timer: null, call: null };

   function namesClean(s) {
      return String(s === undefined || s === null ? '' : s).replace(/[\x00-\x1f\x7f]+/g, ' ').replace(/^\s+|\s+$/g, '');
   }
   // the town name first, then every citizen's name (unit_info.custom_name, as the citizens window shows it)
   function namesList(pop) {
      var list = [], seen = {};
      var add = function (s) {
         s = namesClean(s);
         if (s && s.length <= 100 && !seen['$' + s] && list.length < NAMES_MAX) { seen['$' + s] = 1; list.push(s); }
      };
      try { add(App.stonehearthClient.settlementName()); } catch (e) { }
      var cit = pop && pop.citizens;
      if (cit && typeof cit === 'object') {
         $.each(cit, function (k, e) {
            var ui = (e && typeof e === 'object') ? e['stonehearth:unit_info'] : null;
            var n = ui ? ui.custom_name : null;
            if (typeof n !== 'string' || !n) { return; }
            if (n.indexOf('i18n(') === 0) { try { n = i18n.t(n, { self: e }); } catch (x) { return; } }
            add(n);
         });
      }
      return list;
   }
   function namesSend(list) {
      var b = b64url(list.join('\n')), parts = [];
      for (var i = 0; i < b.length; i += NAMES_CHUNK) { parts.push(b.substring(i, i + NAMES_CHUNK)); }
      if (!parts.length) { parts.push(''); }                // no names at all: an empty file
      var gen = ++nm.gen, k = 0;
      var finish = function () { nm.busy = false; if (nm.again && !nm.off) { nm.again = false; namesSoon(0); } };
      var next = function () {
         if (k >= parts.length) { finish(); return; }
         $.ajax({ url: NAMES_BASE + '/' + gen + '/' + k + '/' + parts.length + '/' + parts[k], dataType: 'text', cache: false })
            .done(function (reply) {
               if (reply === 'off') { nm.off = true; log('names: the hook does not write names.txt in this run'); finish(); return; }
               if (reply !== 'ok') { log('names: the hook answered "' + reply + '" for part ' + k); finish(); return; }
               k++; next();
            })
            .fail(function () { nm.off = true; log('names: the hook does not answer the names path - stopped'); finish(); });
      };
      next();
   }
   function namesWrite() {
      nm.timer = null;
      if (nm.off) { return; }
      if (nm.busy) { nm.again = true; return; }
      var uri = null;
      try { uri = App.population.getUri(); } catch (e) { }
      if (!uri) { return; }
      nm.busy = true;
      var got = false;
      readOnce(uri, { citizens: { '*': { 'stonehearth:unit_info': {} } } }, function (pop) { got = true; namesSend(namesList(pop)); });
      setTimeout(function () { if (!got) { nm.busy = false; } }, 11000);   // no answer (readOnce gave up): next event retries
   }
   function namesSoon(ms) {
      if (nm.off || nm.timer) { return; }
      nm.timer = setTimeout(namesWrite, ms);
   }
   // Saves and renames, seen in radiant.call. Wrapped from the 5 s check (never inside the synchronous radiant.call swaps of
   // app.js and the ACE mods screen, which put back what they found), and again if something replaced radiant.call.
   function namesWatch() {
      if (!window.radiant || typeof radiant.call !== 'function' || radiant.call === nm.call) { return; }
      var inner = radiant.call;
      nm.call = function (fn) {
         if (fn === 'radiant:client:save_game' || fn === 'stonehearth:set_custom_name') { try { namesSoon(3000); } catch (e) { } }
         return inner.apply(this, arguments);
      };
      radiant.call = nm.call;
   }
   function namesTick() {
      if (nm.off) { return; }
      namesWatch();
      if (screen() !== 'game') { nm.inGame = false; nm.hadCitizens = false; return; }
      var n = citizenCount(popData());
      if (n === null) { return; }
      if (!nm.inGame) { nm.inGame = true; nm.hadCitizens = n > 0; namesSoon(0); }
      else if (!nm.hadCitizens && n > 0) { nm.hadCitizens = true; namesSoon(0); }
   }

   // Start: ask the hook once; a 404 means no hook / discord=0: do nothing at all.
   $.ajax({ url: BASE, dataType: 'text', cache: false })
      .done(function (reply) {
         if (reply === 'off') { log('off in this run (benchmark / test)'); return; }
         joinReady = reply === 'okj';                         // the hook's discord_join switch (doc section 15)
         registerRow();
         if (reply === 'auth' || reply === 'dead') { log('hook says "' + reply + '" - not sending'); return; }
         readConfig();
         setTimeout(tick, 2000);
         setInterval(tick, 5000);
      })
      .fail(function () { stopped = true; });
   // names.txt: its own question (404 = no hook or report_names=0, "off" = not a player install): then nothing at all
   $.ajax({ url: NAMES_BASE, dataType: 'text', cache: false })
      .done(function (reply) {
         if (reply !== 'on') { nm.off = true; log('names: off in this run (hook says "' + reply + '")'); return; }
         setInterval(namesTick, 5000);
      })
      .fail(function () { nm.off = true; });
})();

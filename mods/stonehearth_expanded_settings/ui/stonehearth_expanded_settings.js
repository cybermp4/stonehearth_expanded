// Stonehearth Expanded settings inside the Settings page's Graphics tab (vanilla and ACE: both define App.SettingsView).
// - Header pinned to the top of the Graphics tab (stays while scrolling): video memory bar (game + interface,
//   against the budget Windows gives the game), RAM bar and CPU bar (live numbers from ShUiHost's /stonehearth_expanded/status,
//   Modern engine only). Every option on the tab that changes memory moves the bars before OK: the game's own
//   options (getGraphicsConfig() against the values the window opened with), the graphics options of app.js
//   _shexpGfx (render scale, GI, ...) and our Interface options. The change is drawn as a striped segment; hover a
//   bar for the list of changes and what each costs (measured, or an estimate from the render targets).
// - An "Interface" block at the end of the tab with our options as radio buttons (the game's own style; no
//   <select>: dropdowns do not open in the Classic Chrome 54 engine). Hover a name or choice for its description.
// - Values are saved with radiant:set_config under "stonehearth_expanded_options.<key>" (user_settings.json) on OK; the hook reads them
//   at the next start. After OK, if a changed option only applies after a restart (ours, the game's 32-bit box),
//   the game's own confirm dialog says so (like the mods screen's duplicate-mods dialog).
// Other features add themselves with ShExpSettings.register({...}) (same fields as the entries below). An entry's tab
// (default 'graphics': the "Interface" block) can be 'system': a "Stonehearth Expanded" block at the end of the System
// tab (user decision 2026-11-22: the Discord status belongs there), or 'gameplay': the same kind of block at the end of
// the Gameplay tab (user 2026-11-28: our gameplay entries - the speed limit and the unreachable storage warning; the
// System block if the page has no Gameplay tab), or 'sound': a block at the end of the Sound tab (1.1 item 1: ACE's
// "Restore default main menu music", registered by stonehearth_expanded_ace).
// Shipping: baked into stonehearth.smod as stonehearth/ui/stonehearth_expanded/stonehearth_expanded_settings.js + .less (patches\smod_add.txt),
// loaded by the patched ui/root/js/app.js. This dev mod stays the single source. If the dev mod is also deployed,
// app.js loads the dev copy instead of the baked one, and the guard below makes a second copy do nothing.
// Shown only while our hook runs (the patched game package started without it gets the stock Graphics tab).
(function () {
   var ShExpSettings = window.ShExpSettings = window.ShExpSettings || { entries: [] };
   if (ShExpSettings.loaded) { console.log('stonehearth_expanded_settings: already loaded, this copy does nothing'); return; }
   ShExpSettings.loaded = true;

   ShExpSettings.register = function (entry) { ShExpSettings.entries.push(entry); };
   // Our texts can be translated (docs\translation.md): T(key, English, values) gives the text of the game's language from
   // stonehearth/locales/stonehearth_expanded_<language>.json (app.js stonehearthExpandedText; loaded before this file
   // runs), else the English here; __name__ in the text is replaced by values.name. Keys and English stay plain string
   // literals: tools\make_expanded_locale.ps1 builds stonehearth_expanded_en.json from them.
   function T(key, english, values) {
      if (window.stonehearthExpandedText) return window.stonehearthExpandedText(key, english, values);
      return String(english).replace(/__([A-Za-z0-9_]+)__/g, function (m, k) { return values && values[k] !== undefined ? String(values[k]) : m; });
   }
   var RESTART_NOTE = T('settings.restart_note', 'Needs a game restart.');
   var TABS = { graphics: 1, system: 1, gameplay: 1, sound: 1 };
   function tabOf(e) {
      var t = TABS[e.tab] ? e.tab : 'graphics';   // (an unknown tab name: the Graphics tab)
      if (t === 'sound' && state.noSoundTab) return 'system';           // (a page without a Sound tab: the System block)
      return t === 'gameplay' && state.noGameplayTab ? 'system' : t;   // (a page without a Gameplay tab: the System block)
   }

   // Costs are per choice, in MB, relative to the first choice. vram/ram: measured where marked, else estimates.
   // The descriptions do not repeat the numbers: the bars show them when a choice is picked.
   // What this session runs, from the hook's status code (app.js App.shexpUiStatus, "u<engine>..g<gpu>..": engine
   // m = Modern, - = Classic chosen, c = Modern chosen but fell back; gpu g = graphics card, - = CPU, s = fell back).
   // A fallback or no code yet counts as the saved choice (no change shown for it; the warning line explains).
   function uiStatusPart(i) {
      var m = /^u([-mc])\dr\dg([-gs])/.exec(String(window.App && App.shexpUiStatus || ''));
      return m ? m[i] : '';
   }
   // The hook remembers a Modern failure that would repeat (reason 6 in the status code: Classic until Modern is picked
   // again here; hook\src\ui_remote.h RememberFailure).
   var uiRetried = false;   // Modern picked again this session (the status code still says 6 until the restart)
   function uiFailedEarlier() { return !uiRetried && /^uc6/.test(String(window.App && App.shexpUiStatus || '')); }
   ShExpSettings.register({
      // def = the package default when the player never saved a choice (main 89a765e: ui_host=1 in features.ini)
      key: 'ui_host', label: T('settings.ui_host.label', 'Interface engine'), restart: true, def: true,
      running: function () { var c = uiStatusPart(1); return c === 'm' ? true : c === '-' ? false : undefined; },
      // After a remembered failure the game starts Classic whatever was saved, so the saved choice counts as Classic
      // here; picking Modern (any switch to it) tells the hook to try it again at the next start (.../uiretry).
      savedAs: function (v) { return v === true && uiFailedEarlier() ? false : v; },
      onSave: function (v) {
         if (v !== true) return;
         uiRetried = uiFailedEarlier() || uiRetried;
         $.ajax({ url: '/stonehearth/ui/stonehearth_expanded_hook/uiretry', dataType: 'text', cache: false });
      },
      text: T('settings.ui_host.text', 'Which browser draws the game\'s interface.'),
      options: [
         { value: false, label: T('settings.ui_host.classic', 'Classic'), ram: 0, vram: 0,
           text: T('settings.ui_host.classic_text', 'The original browser (Chrome 54). Always works.') },
         { value: true, label: T('settings.ui_host.modern', 'Modern'), ram: -350, vram: 0, measured: true, needsWindows10: true,
           // Linux / Steam Deck through Proton with wine_safe=1 (app.js App.shexpLinuxSafe, hook\src\platform.h): the hook
           // keeps Classic there, so Modern is greyed out like before Windows 10
           blocked: function () {
              return window.App && App.shexpLinuxSafe ? T('settings.ui_host.linux_untested', 'untested on Linux / Proton') : '';
           },
           text: T('settings.ui_host.modern_text', 'Chromium 156: less memory, faster, working dropdowns. Windows 10 or 11. Falls back to Classic if it fails.') }
      ]
   });
   ShExpSettings.register({
      key: 'ui_gpu_raster', label: T('settings.ui_gpu_raster.label', 'Interface rendering'), restart: true, def: false,
      requires: { ui_host: true },
      running: function () { var g = uiStatusPart(2); return g === 'g' ? true : g === '-' ? false : undefined; },
      text: T('settings.ui_gpu_raster.text', 'Where the interface is drawn. Modern engine only.'),
      options: [
         { value: false, label: T('settings.ui_gpu_raster.cpu', 'CPU'), ram: 0, vram: 0,
           text: T('settings.ui_gpu_raster.cpu_text', 'On the processor. Best for most players.') },
         // measured 2026-11-18, 100 save at 2560x1440: host +295..305 MB private RAM (driver/GPU-process heaps),
         // host + game about +300 MB VRAM; CPU time no measurable difference.
         { value: true, label: T('settings.ui_gpu_raster.gpu', 'Graphics card'), ram: 300, vram: 300, measured: true,
           text: T('settings.ui_gpu_raster.gpu_text', 'On the graphics card. More memory, no speed gain in our tests.') }
      ]
   });

   // (The "Memory use: Normal / More for speed" row was removed 2026-11-22, user, after the S4 scaling runs: no memory
   // lever paid on the 405 town. A saved mods.stonehearth.stonehearth_expanded_memory_mode stays in user_settings.json, unread.)
   var NO_STATUS = T('settings.no_status', 'shown with the Modern interface engine');
   var state = { saved: {}, pending: {}, status: null, timer: null, stockSaved: null, view: null };

   // "Multiplayer compression" (user decision 2026-11-22; System tab, our "Stonehearth Expanded" block): the zlib level of what
   // the game sends to the players who join your game (hook\src\net_zlib.h; single player compresses nothing).
   // Enhanced = level 6; Standard = level 9, the base game and the default (user decision 2026-11-26 after the beta 2 play
   // test; was Enhanced). Both send the same game data: the joining player unpacks it to the same bytes
   // (docs\net_stream.md section 10). Saved as mods.stonehearth.stonehearth_expanded_net_compression (6 / 9); the hook reads it at the
   // next start and tells this page through .../netcomp: "z<level>" = what runs now.
   var netComp = { running: undefined };
   var netEntry = {
      key: 'net_compression', cfg: 'mods.stonehearth.stonehearth_expanded_net_compression', tab: 'system',
      label: T('settings.net_compression.label', 'Multiplayer compression'),
      restart: true, def: 9,
      savedAs: function (v) { return v === 6 ? 6 : 9; },   // like net_zlib.h decide: only 6 is Enhanced, anything else the default
      running: function () { return netComp.running; },
      note: T('settings.net_compression.note',
              'Enhanced helps the host keep up with more players.'),
      text: T('settings.net_compression.text', 'How your hosted game sends data to joining players.'),
      options: [
         { value: 6, label: T('settings.net_compression.enhanced', 'Enhanced'), ram: 0, vram: 0,
           text: T('settings.net_compression.enhanced_text', 'About 3x less CPU per player, 1.5 % more data.') },
         { value: 9, label: T('settings.net_compression.standard', 'Standard'), ram: 0, vram: 0,
           text: T('settings.net_compression.standard_text', 'Base game.') }
      ]
   };
   ShExpSettings.register(netEntry);
   $.ajax({ url: '/stonehearth/ui/stonehearth_expanded_hook/netcomp', dataType: 'text', cache: false }).done(function (t) {
      var m = /^z(\d)$/.exec(String(t || ''));
      if (m && (+m[1] === 6 || +m[1] === 9)) netComp.running = +m[1];   // another level (forced in features.ini): the saved one counts
      if (state.$page) drawSettings(state.$page);
   });

   // "Lua garbage collector" (user 2026-12-03, 1.1: the generational collector as an opt-in player option; System tab, our
   // "Stonehearth Expanded" block): Standard = the base game's incremental collector (the default); Generational = the
   // generational collector of our lua-5.1.5.dll (hook\src\lua_gc_mode.h, docs\lua_generational_gc.md): 200 save about 3 %
   // more ticks/s and fewer long Lua updates, about 1.5-2 GB more process memory. Saved as
   // mods.stonehearth.stonehearth_expanded_lua_gc (true / false) and sent to the hook at once (.../luagc/1 or /0): no restart,
   // on within 10 s while a game runs, off at once. Only the PC that runs the game uses it (a joined player runs no game).
   // The hook answers .../luagc with "g<avail><src><choice>": avail 0 = this Lua library has no generational collector.
   var luaGc = { avail: undefined, running: undefined };
   function luaGcReply(t) {
      var m = /^g([01])([fbs])([01])$/.exec(String(t || ''));
      if (!m) return;
      luaGc.avail = m[1] === '1';
      luaGc.running = m[1] === '1' ? m[3] === '1' : false;
      if (state.$page) drawSettings(state.$page);
   }
   ShExpSettings.register({
      key: 'lua_gc', cfg: 'mods.stonehearth.stonehearth_expanded_lua_gc', tab: 'system',
      label: T('settings.lua_gc.label', 'Lua garbage collector'),
      restart: false, def: false,
      savedAs: function (v) { return v === true; },   // like lua_gc_mode.h parse_choice: only true is Generational
      running: function () { return luaGc.running; },
      onSave: function (v) {
         $.ajax({ url: '/stonehearth/ui/stonehearth_expanded_hook/luagc/' + (v === true ? '1' : '0'), dataType: 'text', cache: false })
            .done(luaGcReply);
      },
      note: T('settings.lua_gc.note',
              'Generational uses 1.5 to 2 GB more RAM: only for PCs with 16 GB or more.'),
      text: T('settings.lua_gc.text', 'How the game frees unused script memory. The host decides in multiplayer.'),
      options: [
         { value: false, label: T('settings.lua_gc.standard', 'Standard'), ram: 0, vram: 0,
           text: T('settings.lua_gc.standard_text', 'Base game. Best with less than 16 GB of RAM.') },
         { value: true, label: T('settings.lua_gc.generational', 'Generational'), ram: 1700, vram: 0,
           blocked: function () { return luaGc.avail === false ? T('settings.lua_gc.no_dll', 'needs the Lua library of Stonehearth Expanded') : ''; },
           text: T('settings.lua_gc.generational_text', 'Fewer stutters, about 3 % faster, 1.5 to 2 GB more RAM.') }
      ]
   });
   $.ajax({ url: '/stonehearth/ui/stonehearth_expanded_hook/luagc', dataType: 'text', cache: false }).done(luaGcReply);

   // "Speed limit by town size" (user decision 2026-11-26, beta 3; Gameplay tab since 2026-11-28 (System before), our "Stonehearth Expanded" block): the
   // speed cap by town size (stonehearth_expanded_bugfix speed_cap, docs\speed_cap.md; on by default: 4x off above 80 hearthlings, only
   // 1x above 100). Saved under the cap's own switch mods.stonehearth_expanded_bugfix.speed_cap (true / false). The server reads it at
   // every count, so it applies without a restart: at the next speed change or pause / resume, else within 1 s while the
   // game runs; the speed buttons follow. In multiplayer the host's setting counts (the speed is the server's).
   ShExpSettings.register({
      key: 'speed_cap', cfg: 'mods.stonehearth_expanded_bugfix.speed_cap', tab: 'gameplay',   // (System until 2026-11-28, user: our gameplay entries on Gameplay)
      label: T('settings.speed_cap.label', 'Speed limit by town size'),
      restart: false, def: true,
      savedAs: function (v) { return v === true; },   // like the server: only true is on (a missing value is the default)
      note: T('settings.speed_cap.note',
              'Off is not recommended for large towns: at high speed, pathfinding falls behind and work stalls.'),
      text: T('settings.speed_cap.text', 'Above 80 hearthlings no 4x, above 100 only 1x. The host decides in multiplayer.'),
      options: [
         { value: true, label: T('settings.speed_cap.on', 'On'), ram: 0, vram: 0,
           text: T('settings.speed_cap.on_text', 'Recommended. Big towns keep up.') },
         { value: false, label: T('settings.speed_cap.off', 'Off'), ram: 0, vram: 0,
           text: T('settings.speed_cap.off_text', 'Every speed, any town size.') }
      ]
   });

   // "Unreachable storage warning" (user 2026-11-28, Beta 4: an optional gameplay setting; Gameplay tab, our "Stonehearth
   // Expanded" block): stonehearth_expanded_bugfix unreachable_storage_warning, the line "Nobody can reach this
   // storage" in a storage's window while no hearthling can stand next to it. Saved under the fix's own switch
   // mods.stonehearth_expanded_bugfix.unreachable_storage_warning (true / false); the server reads it at every step, so it
   // applies at once (off: the line goes from every storage within a few seconds, also while paused). In multiplayer the
   // host's setting counts (the fields are the server's). The package default lives in ONE place,
   // stonehearth/stonehearth_expanded/defaults.json (mods\stonehearth_expanded_bugfix\defaults.json), which the server reads
   // too: `def` below is replaced by it when it loads (the literal is only used if that file cannot be read). Default OFF:
   // the warning is opt-in (user 2026-11-28).
   var uswEntry = {
      key: 'unreachable_storage_warning', cfg: 'mods.stonehearth_expanded_bugfix.unreachable_storage_warning', tab: 'gameplay',
      label: T('settings.unreachable_storage.label', 'Unreachable storage warning'),
      restart: false, def: false,   // (OFF, opt-in: user 2026-11-28; this literal only if defaults.json cannot be read)
      savedAs: function (v) { return v === true; },   // like the server: only true is on (a missing value is the default)
      text: T('settings.unreachable_storage.text', 'Warns about storage no hearthling can reach.'),
      options: [
         { value: true, label: T('settings.unreachable_storage.on', 'On'), ram: 0, vram: 0,
           text: T('settings.unreachable_storage.on_text', 'Its window says "Nobody can reach this storage".') },
         { value: false, label: T('settings.unreachable_storage.off', 'Off'), ram: 0, vram: 0,
           text: T('settings.unreachable_storage.off_text', 'Base game: no warning.') }
      ]
   };
   ShExpSettings.register(uswEntry);
   // "Expanded's Ranged Kiting" (renamed by the user 2026-12-15; was "Ranged kiting", first "Archers finish stepping back"; user yes 2026-12-04, Public release 1.0 item 29 / GitHub #7; default
   // ON and renamed: user 2026-12-05 after the play test; Gameplay tab, our "Stonehearth Expanded" block):
   // stonehearth_expanded_bugfix kite_finish. Any ranged unit's kite walk (stock AttackRanged: our archers, ACE's ranged
   // classes and enemy ranged units alike) away from a melee enemy within 10 blocks holds its next shot until the unit is
   // 12 blocks from it, the walk ends, the target changes or the unit leaves its leash (at most 1.5 game s, once per shot;
   // trimmed 2026-12-05 after the play test); stock lets the next ready shot cut the walk short. Saved under the fix's own switch
   // mods.stonehearth_expanded_bugfix.kite_finish (true / false); the server reads it at every kite walk, so it applies at
   // once. In multiplayer the host's setting counts. Package default from defaults.json as above: ON.
   var kfEntry = {
      key: 'kite_finish', cfg: 'mods.stonehearth_expanded_bugfix.kite_finish', tab: 'gameplay',
      label: T('settings.kite_finish.label', 'Expanded\'s Ranged Kiting'),
      restart: false, def: false,   // (ON from defaults.json; this literal only if that file cannot be read: off, like the server's fallback)
      savedAs: function (v) { return v === true; },   // like the server: only true is on (a missing value is the default)
      text: T('settings.kite_finish.text', 'How ranged units back away when an enemy gets close. Enemies too.'),
      options: [
         { value: true, label: T('settings.kite_finish.on', 'On'), ram: 0, vram: 0,
           text: T('settings.kite_finish.on_text', 'They finish stepping back, then shoot again.') },
         { value: false, label: T('settings.kite_finish.off', 'Off'), ram: 0, vram: 0,
           text: T('settings.kite_finish.off_text', 'Base game: they stop stepping back as soon as they can shoot again.') }
      ]
   };
   ShExpSettings.register(kfEntry);
   // "Ladders to unreachable ingredients" (user 2026-12-14, GitHub #19, 1.1.1: a gameplay option; Gameplay tab, our
   // "Stonehearth Expanded" block): stonehearth_expanded_bugfix crafter_ladders. A crafter that gives up on an
   // ingredient lying where it cannot walk (a pit's floor) builds one ladder to it; the ladder stays. Saved under the fix's
   // own switch mods.stonehearth_expanded_bugfix.crafter_ladders (true / false); the server reads it at every give-up and
   // check, so it applies at once. In multiplayer the host's setting counts. Package default from defaults.json: ON.
   var clEntry = {
      key: 'crafter_ladders', cfg: 'mods.stonehearth_expanded_bugfix.crafter_ladders', tab: 'gameplay',
      label: T('settings.crafter_ladders.label', 'Ladders to unreachable ingredients'),
      restart: false, def: false,   // (ON from defaults.json; this literal only if that file cannot be read: off, like the server's fallback)
      savedAs: function (v) { return v === true; },   // like the server: only true is on (a missing value is the default)
      text: T('settings.crafter_ladders.text', 'A crafter whose ingredients lie where nobody can walk builds up to two ladders to them.'),
      options: [
         { value: true, label: T('settings.crafter_ladders.on', 'On'), ram: 0, vram: 0,
           text: T('settings.crafter_ladders.on_text', 'The ladders stay. Remove them like any other ladder.') },
         { value: false, label: T('settings.crafter_ladders.off', 'Off'), ram: 0, vram: 0,
           text: T('settings.crafter_ladders.off_text', 'Base game: the crafter gives up and tries again later.') }
      ]
   };
   ShExpSettings.register(clEntry);
   // A saved switch value the way the server's config() reads it (stonehearth_expanded_bugfix, "the one rule"): off =
   // false / 0 / "0" / "false" / "off", on = true / 1 / "1" / "true" / "on", anything else = the default. For keys a
   // player may also have written into user_settings.json by hand (animal_despawn existed before its Settings row).
   function switchValue(v, def) {
      if (v === false || v === 0) return false;
      if (v === true || v === 1) return true;
      if (typeof v === 'string') {
         var s = $.trim(v).toLowerCase();
         if (s === '0' || s === 'false' || s === 'off') return false;
         if (s === '1' || s === 'true' || s === 'on') return true;
      }
      return def;
   }
   // "Leftover animals leave" (user 2026-12-04: "the hunter changes we did for animal respawn should be a toggle too";
   // Gameplay tab, our "Stonehearth Expanded" block): stonehearth_expanded_bugfix animal_despawn (docs\animal_despawn.md):
   // hunt animals of game-master missions get stock's one-day despawn buff, critters freed from a trap the plain one, a
   // re-tamed pet loses both, and the despawn never takes a pet, a pasture animal, a trapped / carried / fighting one or one
   // marked for hunting; old saves' leftovers are tagged at load. Saved under the guard's own switch
   // mods.stonehearth_expanded_bugfix.animal_despawn (true / false), the key it always had, so a value written into
   // user_settings.json by hand is the same setting (shown here the way the server reads it: switchValue). The server reads
   // it at every call, so it applies at once (the old-save clean-up at the next load). In multiplayer the host's setting
   // counts. Package default from defaults.json as above: ON (the behaviour since 2026-11-22).
   // Ours is the despawn half of the user's Hunter Tweaks mod (cy_hunter_changes, user 2026-12-05: "it should be ours
   // cy_hunter_changes"), for every hunt. With that mod installed it tags The Hunter's hunt animals itself and ours
   // stands down there (the server tags only the ones it leaves untagged); the row says so (note).
   // A mod in this game's mod list (app.js keeps radiant:get_modules' answer, keyed by mod name, as App._moduleData).
   function modLoaded(name) { var m = window.App && App._moduleData; return !!(m && Object.prototype.hasOwnProperty.call(m, name)); }
   var adEntry = {
      key: 'animal_despawn', cfg: 'mods.stonehearth_expanded_bugfix.animal_despawn', tab: 'gameplay',
      label: T('settings.animal_despawn.label', 'Leftover animals leave'),
      restart: false, def: true,   // (ON; this literal only if defaults.json cannot be read)
      savedAs: function (v) { return switchValue(v, adEntry.def); },
      note: function () {
         return modLoaded('cy_hunter_changes') ? T('settings.animal_despawn.mod_note',
            'Hunter Tweaks is installed and tags The Hunter\'s hunt animals itself. This setting covers the rest.') : '';
      },
      text: T('settings.animal_despawn.text', 'Unhunted animals and freed trap critters leave after a day. Pets and pasture animals stay.'),
      options: [
         { value: true, label: T('settings.animal_despawn.on', 'On'), ram: 0, vram: 0,
           text: T('settings.animal_despawn.on_text', 'Recommended. Also old ones when a save loads. Re-tamed pets no longer vanish.') },
         { value: false, label: T('settings.animal_despawn.off', 'Off'), ram: 0, vram: 0,
           text: T('settings.animal_despawn.off_text', 'Base game: they stay for good.') }
      ]
   };
   ShExpSettings.register(adEntry);
   // "Compact command buttons" (Public release 1.0 item 16: the layout of the user's Combat Expansion mod; Gameplay tab,
   // our "Stonehearth Expanded" block): the unit frame of any hearthling of this player (worker, crafter, soldier) with
   // more than 4 command buttons draws them smaller, in rows of 3 or 4 (baked
   // stonehearth/ui/stonehearth_expanded/compact_commands.js + .less). Interface only, so this PC's choice: saved as
   // mods.stonehearth.stonehearth_expanded_compact_commands (true / false) and handed to the script on OK, which
   // reshapes the open unit frame at once. Combat Expansion draws the same layout for combat units in its own unit
   // frame (always on); while its frame is the game's, ours stands down for those, still covers the other
   // hearthlings, and the row says so. Package default from defaults.json as above: ON (user 2026-12-05); a saved value
   // (Off included) always wins over it, as for every entry (loadSaved: the default only when nothing is saved).
   var ccEntry = {
      key: 'compact_commands', cfg: 'mods.stonehearth.stonehearth_expanded_compact_commands', tab: 'gameplay',
      label: T('settings.compact_commands.label', 'Compact command buttons'),
      restart: false, def: true,   // (ON; this literal only if defaults.json cannot be read)
      savedAs: function (v) { return switchValue(v, ccEntry.def); },
      onSave: function (v) { var c = window.stonehearthExpandedCompactCommands; if (c && c.set) c.set(v); },
      note: function () {
         var c = window.stonehearthExpandedCompactCommands;
         return c && c.modFrame && c.modFrame() ? T('settings.compact_commands.mod_note',
            'Combat Expansion already does this for combat units. This setting covers your other hearthlings.') : '';
      },
      text: T('settings.compact_commands.text', 'Smaller command buttons in rows when there are more than 4. This PC only.'),
      options: [
         { value: true, label: T('settings.compact_commands.on', 'On'), ram: 0, vram: 0,
           text: T('settings.compact_commands.on_text', 'All buttons fit (the Combat Expansion layout).') },
         { value: false, label: T('settings.compact_commands.off', 'Off'), ram: 0, vram: 0,
           text: T('settings.compact_commands.off_text', 'Base game: one row of big buttons.') }
      ]
   };
   ShExpSettings.register(ccEntry);
   // "Chat sound for new messages" (Public release 1.0 item 8, user 2026-11-28: a quiet sound for a new multiplayer chat
   // message from another player; Gameplay tab, our "Stonehearth Expanded" block): the patched stonehearth/ui/game/chat/chat.js
   // (shexpChat) plays the game's own chat sound at a lower volume (times the Effects volume), at most once per 2 s,
   // never for your own messages, not while you type in the chat. Interface only, so this PC's choice: saved as
   // mods.stonehearth.stonehearth_expanded_chat_sound (true / false) and handed to the chat on OK (applies at once).
   // Off = no chat sound at all. Package default from defaults.json as above: ON.
   var csEntry = {
      key: 'chat_sound', cfg: 'mods.stonehearth.stonehearth_expanded_chat_sound', tab: 'gameplay',
      label: T('settings.chat_sound.label', 'Chat sound for new messages'),
      restart: false, def: true,   // (ON; this literal only if defaults.json cannot be read)
      savedAs: function (v) { return switchValue(v, csEntry.def); },
      onSave: function (v) { var c = window.stonehearthExpandedChat; if (c && c.set) c.set(v); },
      text: T('settings.chat_sound.text', 'Multiplayer: a quiet sound when another player writes. This PC only.'),
      options: [
         { value: true, label: T('settings.chat_sound.on', 'On'), ram: 0, vram: 0,
           text: T('settings.chat_sound.on_text', 'At most every 2 seconds, not while you type.') },
         { value: false, label: T('settings.chat_sound.off', 'Off'), ram: 0, vram: 0,
           text: T('settings.chat_sound.off_text', 'No sound.') }
      ]
   };
   ShExpSettings.register(csEntry);
   // "Template grid and folders" (Public release 1.0 item 36: the template list layout of the user's Building Expansion
   // mod; Gameplay tab, our "Stonehearth Expanded" block): the building designer's template list becomes a wide panel
   // with the templates as tiles, 6 to a row, in folders you open and close (your templates, the base game's, one per mod
   // or kingdom) (baked stonehearth/ui/stonehearth_expanded/template_layout.js + .less). Interface only, so this PC's
   // choice: saved as mods.stonehearth.stonehearth_expanded_template_layout (true / false) and handed to the script on
   // OK, which redraws an open list at once. Building Expansion draws the same layout itself (always on); while it is
   // installed, ours stands down and the row says so. Package default from defaults.json as above: ON (user 2026-12-06).
   var tlEntry = {
      key: 'template_layout', cfg: 'mods.stonehearth.stonehearth_expanded_template_layout', tab: 'gameplay',
      label: T('settings.template_layout.label', 'Template grid and folders'),
      restart: false, def: true,    // (ON, user 2026-12-06; this literal only if defaults.json cannot be read)
      savedAs: function (v) { return switchValue(v, tlEntry.def); },
      onSave: function (v) { var c = window.stonehearthExpandedTemplateLayout; if (c && c.set) c.set(v); },
      note: function () {
         var c = window.stonehearthExpandedTemplateLayout;
         return c && c.modLayout && c.modLayout() ? T('settings.template_layout.mod_note',
            'Building Expansion is installed and already shows the templates this way.') : '';
      },
      text: T('settings.template_layout.text', 'Building templates in a grid with folders. This PC only.'),
      options: [
         { value: true, label: T('settings.template_layout.on', 'On'), ram: 0, vram: 0,
           text: T('settings.template_layout.on_text', 'Folders for yours, the base game and each mod.') },
         { value: false, label: T('settings.template_layout.off', 'Off'), ram: 0, vram: 0,
           text: T('settings.template_layout.off_text', 'Base game: one long list.') }
      ]
   };
   ShExpSettings.register(tlEntry);
   // The user's Steam Workshop mods (Public release 1.0, user 2026-12-06: "The setting could change to: Enable Building
   // Expansion", "I'd rather do it subscribed from the steam workshop version", "Do the same for combat expansion too.
   // Uses the workshop version and same for pet expansion. Add the requires game restart text we do for other options",
   // "Yes add that they are ACE only. Add Improved follow cam too but that one does not require ACE", "the in game
   // settings disables/enables the mods but the launcher settings subscribes/unsubscribes from the mods", "They should
   // be in our existing Stonehearth expanded section in gameplay"; Gameplay tab, the last rows of our block). Building
   // Expansion (cy_build_expansion), Combat Expansion (cy_weapon_expansion), Pet Expansion (cy_pet_expansion) and Improved Follow Camera (cy_followcam) are not in our package; players subscribe to them (the
   // launcher's Mods checkboxes ask the game to, docs: notes workshop_mods_contract.md). ACE has no row here: it is
   // switched in the launcher only. Each row turns its mod's copies on or off with the switch the game's own Mods screen
   // writes (stock ui/shell/mods/mods.js: mods.<App.constants.mods.mod_type_string[modType]>.<name>.enabled), so a
   // change applies at the next start and the Mods screen shows the same. The copies come from radiant:get_all_mods
   // (asked when the window opens); a copy's saved switch wins over the list's userEnabled (it is what a change this
   // session wrote). On turns on the copies Off turned off this session, else the Workshop copy (else a Steam upload,
   // folder or zip copy), unless a copy is on already; Off turns every copy off. What runs now: the game's mod list
   // (App._moduleData). Not subscribed: On is greyed out and the row has buttons to the mod's Workshop page (the Steam
   // overlay, as the Mods screen's "Open in Workshop", and the page in the browser for players without the overlay).
   // The three Expansion mods need ACE (their manifests' dependencies): "[ACE Required]" before the label (user 2026-12-06:
   // "Add [ACE Required] to the front"), and without ACE
   // running On is greyed out. Nothing for these rows in defaults.json: the mod list is the saved value.
   var ACE_REQUIRED = T('settings.workshop_mod.ace_required', '[ACE Required]');   // (in front of an ACE-only mod's label)
   function workshopModEntry(m) {   // m: key, name (mod folder), id (Workshop item), shown, needsAce, label, text
      var mods = { copies: null, turnedOff: {} };   // the mod's entries in radiant:get_all_mods (null: no answer);
                                                    // turnedOff: mod types of the copies Off turned off this session
      function cfgOf(copy) {
         var names = window.App && App.constants && App.constants.mods && App.constants.mods.mod_type_string;
         var type = (names && names[copy.modType]) || ['base', 'zip', 'directory', 'steam_workshop', 'steam_uploads'][copy.modType];
         return 'mods.' + type + '.' + m.name + '.enabled';
      }
      function target() {   // the copy On turns on: the Workshop one, else a Steam upload, a folder, a zip
         var copies = mods.copies || [], order = [3, 4, 2, 1];
         for (var i = 0; i < order.length; i++) {
            for (var j = 0; j < copies.length; j++) if (copies[j].modType === order[i]) return copies[j];
         }
         return copies[0] || null;
      }
      function stateOf() {   // 'unknown' (no mod list), 'missing' (not subscribed), 'no_ace', 'ok'
         if (!mods.copies) return 'unknown';
         if (!mods.copies.length) return 'missing';
         return m.needsAce && window.App && App._moduleData && !modLoaded('stonehearth_ace') ? 'no_ace' : 'ok';
      }
      function openWorkshop() {
         radiant.call('radiant:play_sound', { 'track': 'stonehearth:sounds:ui:action_click' });
         radiant.call_obj('stonehearth.mod', 'activate_overlay_to_workshop_item_command', m.id);
      }
      function openWebPage() {
         radiant.call('radiant:play_sound', { 'track': 'stonehearth:sounds:ui:action_click' });
         radiant.call('radiant:open_url_external', 'https://steamcommunity.com/sharedfiles/filedetails/?id=' + m.id);
      }
      return {
         key: m.key, tab: 'gameplay', label: m.needsAce ? ACE_REQUIRED + ' ' + m.label : m.label, restart: true, def: false,
         load: function () {   // (instead of a config key: the mod list, then each copy's own switch)
            var d = $.Deferred();
            radiant.call('radiant:get_all_mods').done(function (all) {
               var copies = [];
               $.each(all || {}, function (_, c) { if (c && c.name === m.name) copies.push(c); });
               mods.copies = copies;
               var left = copies.length, on = false;
               if (!left) { d.resolve(false); return; }
               copies.forEach(function (c) {
                  radiant.call('radiant:get_config', cfgOf(c)).done(function (o) {
                     var v = o ? o[cfgOf(c)] : undefined;
                     c.shexpOn = typeof v === 'boolean' ? v : !!c.userEnabled;
                  }).fail(function () {
                     c.shexpOn = !!c.userEnabled;
                  }).always(function () {
                     if (c.shexpOn) on = true;
                     if (--left === 0) d.resolve(on);
                  });
               });
            }).fail(function () { mods.copies = null; d.resolve(false); });
            return d.promise();
         },
         store: function (v) {   // (instead of a config key: the game's own mod switches)
            var copies = mods.copies || [], turnOn = function (c) { radiant.call('radiant:set_config', cfgOf(c), true); c.shexpOn = true; };
            if (v === true) {
               if (copies.some(function (c) { return c.shexpOn; })) return;
               // the copies Off turned off this session first (a player with a folder copy gets that one back)
               var before = copies.filter(function (c) { return mods.turnedOff[c.modType]; });
               if (before.length) { before.forEach(turnOn); return; }
               var t = target();
               if (t) turnOn(t);
            } else {
               copies.forEach(function (c) {
                  if (!c.shexpOn) return;
                  radiant.call('radiant:set_config', cfgOf(c), false);
                  c.shexpOn = false;
                  mods.turnedOff[c.modType] = true;
               });
            }
         },
         running: function () { return window.App && App._moduleData ? modLoaded(m.name) : undefined; },
         note: function () {
            var s = stateOf();
            return s === 'missing' ? T('settings.workshop_mod.missing_note',
                      'You are not subscribed to __mod__. Tick it in the launcher or subscribe in the Workshop, then ' +
                      'restart the game.', { mod: m.shown })
                 : s === 'no_ace' ? T('settings.workshop_mod.no_ace_note',
                      '__mod__ needs ACE. Turn ACE on in the launcher.', { mod: m.shown }) : '';
         },
         actions: function () {
            return stateOf() !== 'missing' ? [] : [
               { label: T('settings.workshop_mod.open_workshop', 'Open in Steam Workshop'), run: openWorkshop },
               { label: T('settings.workshop_mod.open_web', 'Open in browser'), run: openWebPage }
            ];
         },
         text: m.text,
         options: [
            { value: true, label: T('settings.workshop_mod.on', 'On'), ram: 0, vram: 0,
              blocked: function () {
                 var s = stateOf();
                 return s === 'missing' ? T('settings.workshop_mod.not_subscribed', 'needs the Workshop mod')
                      : s === 'no_ace' ? T('settings.workshop_mod.needs_ace', 'needs ACE') : '';
              },
              text: T('settings.workshop_mod.on_text', '__mod__ loads at the next start.', { mod: m.shown }) },
            { value: false, label: T('settings.workshop_mod.off', 'Off'), ram: 0, vram: 0,
              text: T('settings.workshop_mod.off_text', '__mod__ does not load.', { mod: m.shown }) }
         ]
      };
   }
   ShExpSettings.register(workshopModEntry({
      key: 'building_expansion', name: 'cy_build_expansion', id: '3766836432', needsAce: true,
      shown: T('settings.building_expansion.name', 'Building Expansion'),
      label: T('settings.building_expansion.label', 'Enable Building Expansion'),
      text: T('settings.building_expansion.text', 'Workshop mod: edit finished buildings, merge buildings, a paint bucket and more.')
   }));
   ShExpSettings.register(workshopModEntry({
      key: 'combat_expansion', name: 'cy_weapon_expansion', id: '3735200123', needsAce: true,
      shown: T('settings.combat_expansion.name', 'Combat Expansion'),
      label: T('settings.combat_expansion.label', 'Enable Combat Expansion'),
      text: T('settings.combat_expansion.text', 'Workshop mod: more weapons and roles for footmen and knights.')
   }));
   ShExpSettings.register(workshopModEntry({
      key: 'pet_expansion', name: 'cy_pet_expansion', id: '3730494182', needsAce: true,
      shown: T('settings.pet_expansion.name', 'Pet Expansion'),
      label: T('settings.pet_expansion.label', 'Enable Pet Expansion'),
      text: T('settings.pet_expansion.text', 'Workshop mod: a Pet Trainer job, more pets, pet beds and a pet overview.')
   }));
   ShExpSettings.register(workshopModEntry({
      key: 'follow_camera', name: 'cy_followcam', id: '3698635161', needsAce: false,
      shown: T('settings.follow_camera.name', 'Improved Follow Camera'),
      label: T('settings.follow_camera.label', 'Enable Improved Follow Camera'),
      text: T('settings.follow_camera.text', 'Workshop mod: a closer follow camera and a key to hide the cursor. Works without ACE.')
   }));
   // "Enable Hearthling Names" (user 2026-12-15: "can you also add hearthling names here"; the last row, under the Workshop
   // mods). Not a workshopModEntry: with Expanded running, its own names answer Left Alt (baked names_toggle.js +
   // names_client.lua) and the Workshop mod Hearthling Names (cy_hearthling_names) stands aside, so switching that mod
   // would change nothing. The row is the switch both read at each tap (mods.<name>.alt_toggle), written for both, so
   // "Play without Expanded" follows it too. It works without the Workshop mod and applies at once: names on screen go
   // when it is switched off (a toggle while the switch is off hides them, and never shows any).
   var NAMES_KEY = 'mods.stonehearth_expanded_names.alt_toggle';
   ShExpSettings.register({
      key: 'hearthling_names', cfg: NAMES_KEY, tab: 'gameplay',
      label: T('settings.hearthling_names.label', 'Enable Hearthling Names'),
      restart: false, def: true,
      savedAs: function (v) { return switchValue(v, true); },
      store: function (v) {
         radiant.call('radiant:set_config', 'mods.cy_hearthling_names.alt_toggle', v);
         radiant.call('radiant:set_config', NAMES_KEY, v).done(function () {
            if (v === false) radiant.call('stonehearth:stonehearth_expanded_toggle_names');
         });
      },
      text: T('settings.hearthling_names.text', 'Tap Left Alt to show or hide your hearthlings\' names above their heads.'),
      options: [
         { value: true, label: T('settings.hearthling_names.on', 'On'), ram: 0, vram: 0,
           text: T('settings.hearthling_names.on_text', 'Left Alt shows and hides the names.') },
         { value: false, label: T('settings.hearthling_names.off', 'Off'), ram: 0, vram: 0,
           text: T('settings.hearthling_names.off_text', 'No names. Left Alt on its own does nothing.') }
      ]
   });
   $.ajax({ url: '/stonehearth/stonehearth_expanded/defaults.json', dataType: 'json', cache: false }).done(function (d) {
      if (d && typeof d.unreachable_storage_warning === 'boolean') uswEntry.def = d.unreachable_storage_warning;
      if (d && typeof d.kite_finish === 'boolean') kfEntry.def = d.kite_finish;
      if (d && typeof d.crafter_ladders === 'boolean') clEntry.def = d.crafter_ladders;
      if (d && typeof d.animal_despawn === 'boolean') adEntry.def = d.animal_despawn;
      if (d && typeof d.compact_commands === 'boolean') ccEntry.def = d.compact_commands;
      if (d && typeof d.chat_sound === 'boolean') csEntry.def = d.chat_sound;
      if (d && typeof d.template_layout === 'boolean') tlEntry.def = d.template_layout;
      if (state.$page) loadSaved(state.$page);   // (the window is already open: read the saved values again)
   });

   function cfgKey(e) { return e.cfg || 'stonehearth_expanded_options.' + e.key; }   // (e.cfg: an entry saved under its own config key)
   // A choice this PC cannot run (needsWindows10: the hook reports the Windows version through app.js,
   // App.shexpWindows10; Chromium 156 needs Windows 10 or later; blocked(): the entry's own reason). It is shown
   // greyed out with the reason, and a saved choice of it counts as the first choice (that is what the game runs: the
   // hook keeps Chrome 54 / Normal memory there).
   function optionBlocked(o) {
      if (o && o.blocked) { var why = o.blocked(); if (why) return why; }
      return o && o.needsWindows10 && window.App && App.shexpWindows10 === false ? T('settings.needs_windows10', 'needs Windows 10 or 11') : '';
   }
   // A blocked choice counts as the first choice that is not blocked (the first choice for every entry whose first
   // choice can't be blocked; "Enable Building Expansion" has On first, and On can be)
   function allowed(e, v) {
      if (!optionBlocked(optionOf(e, v))) return v;
      for (var i = 0; i < e.options.length; i++) if (!optionBlocked(e.options[i])) return e.options[i].value;
      return e.options[0].value;
   }
   function current(e) { return allowed(e, state.pending.hasOwnProperty(e.key) ? state.pending[e.key] : state.saved[e.key]); }
   function entry(key) {
      for (var i = 0; i < ShExpSettings.entries.length; i++) if (ShExpSettings.entries[i].key === key) return ShExpSettings.entries[i];
      return null;
   }
   function optionOf(e, v) {
      for (var i = 0; i < e.options.length; i++) if (e.options[i].value === v) return e.options[i];
      return e.options[0];
   }
   function available(e) {
      for (var k in (e.requires || {})) {
         var dep = entry(k);
         if (dep && current(dep) !== e.requires[k]) return false;
      }
      return true;
   }
   // Value that will be in effect after a restart (an unavailable setting falls back to its first choice).
   function effective(e) { return available(e) ? current(e) : e.options[0].value; }
   function effectiveSaved(e) {
      for (var k in (e.requires || {})) {
         var dep = entry(k);
         if (dep && allowed(dep, state.saved[k]) !== e.requires[k]) return e.options[0].value;
      }
      return allowed(e, state.saved[e.key]);
   }
   // What the game runs now (options that apply at the next start): the bars measure our options against this, so
   // a choice saved with OK keeps showing as a change until the restart.
   function running(e) {
      var r = e.running ? e.running() : undefined;
      return r === undefined ? effectiveSaved(e) : r;
   }

   // ------------------------------------------------------------------ memory model of every option on the tab
   // The game's own options, as getGraphicsConfig() returns them (stock and ACE settings.js). enable_shadows follows
   // shadow_quality, graphics_preset only moves the others, persistConfig is not an option.
   function t(key, fallback) {
      var s = window.i18n ? i18n.t(key) : '';
      return s && s !== key ? s : fallback;
   }
   var ON = T('settings.on', 'on'), OFF = T('settings.off', 'off');
   function onOff(v) { return v ? ON : OFF; }
   var STOCK = {
      use_high_quality: { label: function () { return t('stonehearth:ui.shell.settings.gfx_use_high_quality', 'Use Fallback Renderer'); },
                          fmt: function (v) { return v ? OFF : ON; } },   // the box is "use the fallback renderer"
      shadow_quality: { label: function () { return t('stonehearth:ui.shell.settings.gfx_shadows', 'Shadow Detail'); },
                        fmt: function (v) { return t('stonehearth:ui.shell.settings.shadow_' + v, String(v)); } },
      max_lights: { label: function () { return t('stonehearth:ui.shell.settings.gfx_max_lights', 'Maximum Number of Lights'); } },
      max_shadows: { label: function () { return t('stonehearth:ui.shell.settings.gfx_max_shadows', 'Maximum Number of Shadows'); } },
      draw_distance: { label: function () { return t('stonehearth:ui.shell.settings.gfx_drawdistance', 'Draw Distance'); } },
      msaa_samples: { label: function () { return t('stonehearth:ui.shell.settings.gfx_msaa', 'Enable Anti-Aliasing'); }, fmt: onOff },
      // (its box is hidden: app.js's one "Ambient occlusion" row, Off / Game default / Enhanced, sets it)
      enable_ssao: { label: function () { return T('settings.ambient_occlusion', 'Ambient occlusion'); }, fmt: onOff },
      enable_dynamic_icons: { label: function () { return t('stonehearth:ui.shell.settings.gfx_enable_dynamic_icons', 'Enable Speech Bubble Icons'); }, fmt: onOff },
      fullscreen: { label: function () { return t('stonehearth:ui.shell.settings.gfx_enable_fullscreen', 'Fullscreen'); }, fmt: onOff },
      enable_vsync: { label: function () { return t('stonehearth:ui.shell.settings.gfx_enable_vsync', 'Enable Vertical Sync'); }, fmt: onOff }
   };
   // Bytes per pixel of the 3D view's render targets (render_scale applies to them; numbers from the pipelines):
   // forward_postprocess.pipeline.xml (deferred, "high quality") <Setup>: GBuffers 4 x RGBA32F + depth = 68, Final,
   // Emissive and RGBA8_DepthAlias_Temp RGBA32F = 16 each, RGBA8_Water_Temp RGBA8 + depth = 8, RGBA8_Temp and
   // BlendWeights RGBA8 = 4 each (bloom and sky targets at 1/4 and 1/8 scale ~1 more, not scaled by the hook).
   // gfx.h adds ShExpAA (RGBA8) below 100 % and, for the fallback renderer, ShExpFwd (RGBA8 + depth) below 100 %.
   // (Global Illumination is gone: user decision 2026-11-20, play-test note 18; a gi_quality key, if still sent, is
   // listed as a change but costs nothing here.)
   var BPP_DEFERRED = 132, BPP_AA = 4, BPP_FWD = 8;
   // What every option on the tab costs (user, 2026-11-21: "the bars didn't move" for most options; play-test note 2).
   // - FORMULA: render buffers, computed above from the pipeline (estimates). A live switch cannot measure them: the
   //   driver keeps freed video memory with the game until it ends.
   // - TABLE: a cost per value, in MB against "off", each value 'measured' (one launch per value,
   //   tools\settings_cost_restart.ps1) or 'estimate'.
   //   shadow_quality (engine, decompile 2026-11-21: EngineConfig::setOption case 7 -> the renderer reallocates the
   //   sun's shadow cascade buffer; LightNode 0x128C5C0): the sun's cascade buffer is a depth buffer 2^(level+8) pixels
   //   square (512 at 1 ... 8192 at 5: 1 / 4 / 16 / 64 / 256 MiB), and every lamp that casts shadows gets its own map
   //   2^max(level+3, 6) square (64 at 1-3, 128 at 4, 256 at 5). Level 5 measured: video memory 1285 MB vs 964 / 968
   //   MB with shadows off (200 save, same point after loading; runs 20261120_175319 vs 173650 / 172640), RAM 6436 vs
   //   6043 / 6062 MB: +320 / +380 MB = the 256 MiB cascade + ~64 MB of lamp maps (that save's lamps). Levels 1-4 are
   //   that split scaled by the two buffer sizes (lamp maps 4 / 4 / 4 / 16 MB), RAM in the measured RAM / VRAM ratio.
   // - NO_MEMORY: allocates nothing by what it does (decompile / pipeline), with the reason shown in the hover list.
   //   The game's pipeline creates every render target up front (forward_postprocess <Setup>), so the stages these
   //   switch draw into buffers that exist anyway; the window is always created without multisampling (GLFW_SAMPLES 0).
   // Anything else: not measured yet (listed, adds nothing to the bars).
   var TABLE = {
      shadow_quality: { '0': { vram: 0, ram: 0, how: 'measured' }, '1': { vram: 5, ram: 6, how: 'estimate' },
                        '2': { vram: 8, ram: 10, how: 'estimate' }, '3': { vram: 20, ram: 24, how: 'estimate' },
                        '4': { vram: 80, ram: 95, how: 'estimate' }, '5': { vram: 320, ram: 380, how: 'measured' } }
   };
   var FORMULA = { use_high_quality: 1, render_scale: 1 };
   var FRAME_TIMING = T('settings.no_memory.frame_timing', 'frame timing only');
   var NO_MEMORY = {
      enable_vsync: FRAME_TIMING, fps_limit: FRAME_TIMING,
      max_lights: T('settings.no_memory.max_lights', 'how many lights are drawn; no buffers'),
      max_shadows: T('settings.no_memory.max_shadows', 'how many lamps draw their shadows; their maps exist anyway'),
      msaa_samples: T('settings.no_memory.msaa_samples', 'switches the edge-smoothing pass; its buffers always exist'),
      enable_ssao: T('settings.no_memory.enable_ssao', 'switches the ambient occlusion pass; its buffers always exist'),
      ao_quality: T('settings.no_memory.ao_quality', 'our shaders in the same pass; no new buffers'),
      enable_dynamic_icons: T('settings.no_memory.enable_dynamic_icons', 'icons only'),
      draw_distance: T('settings.no_memory.draw_distance', 'how far the camera draws; nothing is allocated for it'),
      fullscreen: T('settings.no_memory.fullscreen', 'window mode; the bars use the current window size'),
      particles: T('settings.no_memory.particles', 'fewer new particles; per-frame data only'),
      anim_mode: T('settings.no_memory.anim_mode', 'the same animation work on more threads')
   };
   var RENDER_BUFFERS = T('settings.why.render_buffers', 'render buffers at the window size');
   var WHY = { shadow_quality: T('settings.why.shadow_quality', 'from the shadow buffer sizes, scaled to the measured top level'),
               use_high_quality: RENDER_BUFFERS, render_scale: RENDER_BUFFERS };
   var WHY_MEASURED = T('settings.why.measured', 'one game start per value');
   function tableHas(key, v) { var m = TABLE[key]; return !!(m && m[String(v)]); }
   function measuredPair(key, a, b) { return tableHas(key, a) && tableHas(key, b) && TABLE[key][String(a)].how === 'measured' && TABLE[key][String(b)].how === 'measured'; }
   function kindOf(key, a, b) {
      if (TABLE[key]) return !(tableHas(key, a) && tableHas(key, b)) ? 'unknown' : measuredPair(key, a, b) ? 'measured' : 'estimate';
      return FORMULA[key] ? 'estimate' : NO_MEMORY[key] ? 'none' : 'unknown';
   }
   function whyOf(key, kind) { return kind === 'measured' ? WHY_MEASURED : kind === 'unknown' ? '' : NO_MEMORY[key] || WHY[key] || ''; }
   function MB(bytes) { return bytes / 1048576; }

   function memoryOf(c, ctx) {      // c = { stock: {..}, gfx: {..}, ours: {..} } -> { vram, ram } in MB
      var st = c.stock || {}, g = c.gfx || {}, px = ctx.px, r = { vram: 0, ram: 0 };
      var s = (g.render_scale || 100) / 100, s2 = s * s;
      if (st.use_high_quality !== false) {
         r.vram += MB(px * BPP_DEFERRED * s2);
         if (s < 1) r.vram += MB(px * BPP_AA * s2);
      } else if (s < 1) {
         r.vram += MB(px * BPP_FWD * s2);
      }
      $.each(TABLE, function (key, perValue) {
         var v = key in st ? st[key] : g[key], m = perValue[String(v)];
         if (m) { r.vram += m.vram || 0; r.ram += m.ram || 0; }
      });
      ShExpSettings.entries.forEach(function (e) {
         if (!c.ours || !c.ours.hasOwnProperty(e.key)) return;
         var o = optionOf(e, c.ours[e.key]);
         r.vram += o.vram || 0;
         r.ram += o.ram || 0;
      });
      return r;
   }

   // Saved and chosen values of every option set on the tab.
   function readStock(view) {
      if (!view || typeof view.getGraphicsConfig !== 'function') return null;
      var now;
      try { now = view.getGraphicsConfig(false); } catch (err) { return null; }   // sliders not built yet
      if (!state.stockSaved && view.oldConfig) state.stockSaved = $.extend({}, view.oldConfig);
      if (!state.stockSaved) return null;
      return { saved: state.stockSaved, pending: now };
   }
   function readGfx(view) {
      try { return view && view._shexpGfxValues ? view._shexpGfxValues() : null; } catch (err) { return null; }
   }
   function readOurs() {   // ("saved" = the baseline: what runs now)
      var saved = {}, pending = {};
      ShExpSettings.entries.forEach(function (e) { saved[e.key] = running(e); pending[e.key] = effective(e); });
      return { saved: saved, pending: pending };
   }
   function same(a, b) { return JSON.stringify(a) === JSON.stringify(b); }

   function screenPixels() {
      var r = window.devicePixelRatio || 1;   // the engine zooms the page to fit: CSS pixels x ratio = window pixels
      return Math.round(window.innerWidth * r) * Math.round(window.innerHeight * r);
   }

   // { vram, ram, changes: [{ label, from, to, vram, ram, kind: measured|estimate|unknown, restart }], estimate }
   function pending(view) {
      var stock = readStock(view), gfx = readGfx(view), ours = readOurs(), ctx = { px: screenPixels() };
      var saved = { stock: stock && stock.saved, gfx: gfx && gfx.saved, ours: ours.saved };
      var chosen = { stock: stock && stock.pending, gfx: gfx && gfx.pending, ours: ours.pending };
      // a change to or from a value the TABLE does not list adds nothing (shown as "not measured yet")
      $.each(TABLE, function (key) {
         $.each(['stock', 'gfx'], function (i, part) {
            var s = saved[part], c = chosen[part];
            if (s && c && key in s && key in c && !same(s[key], c[key]) && !(tableHas(key, s[key]) && tableHas(key, c[key]))) {
               chosen[part] = $.extend({}, c);
               chosen[part][key] = s[key];
            }
         });
      });
      var base = memoryOf(saved, ctx), after = memoryOf(chosen, ctx);
      var out = { vram: after.vram - base.vram, ram: after.ram - base.ram, changes: [], estimate: false };
      var one = function (part, key, label, from, to, kind, restart) {
         var c = $.extend(true, {}, saved);
         c[part] = $.extend({}, saved[part]);
         c[part][key] = chosen[part][key];
         if (part === 'stock' && key === 'shadow_quality') c.stock.enable_shadows = chosen.stock.enable_shadows;
         var m = memoryOf(c, ctx);
         out.changes.push({ part: part, label: label, from: from, to: to, vram: m.vram - base.vram, ram: m.ram - base.ram,
                            kind: kind, restart: !!restart, why: part === 'ours' ? '' : whyOf(key, kind) });
         if (kind === 'estimate' || kind === 'unknown') out.estimate = true;
      };
      if (stock) {
         $.each(STOCK, function (key, f) {
            if (!(key in stock.saved) || !(key in stock.pending) || same(stock.saved[key], stock.pending[key])) return;
            var fmt = f.fmt || String;
            one('stock', key, f.label(), fmt(stock.saved[key]), fmt(stock.pending[key]), kindOf(key, stock.saved[key], stock.pending[key]));
         });
      }
      if (gfx) {
         $.each(gfx.pending, function (key, v) {
            if (same(gfx.saved[key], v)) return;
            var text = function (x) {
               var list = gfx.choices && gfx.choices[key] || [];
               for (var i = 0; i < list.length; i++) if (list[i][0] === x) return String(list[i][1]);
               return String(x);
            };
            one('gfx', key, (gfx.labels && gfx.labels[key]) || key, text(gfx.saved[key]), text(v), kindOf(key, gfx.saved[key], v));
         });
      }
      ShExpSettings.entries.forEach(function (e) {
         if (ours.saved[e.key] === ours.pending[e.key]) return;
         var a = optionOf(e, ours.saved[e.key]), b = optionOf(e, ours.pending[e.key]);
         var measured = (a.measured || (!a.vram && !a.ram)) && (b.measured || (!b.vram && !b.ram));
         one('ours', e.key, e.label, a.label, b.label, measured ? 'measured' : 'estimate', e.restart);
      });
      // the game's "force 32-bit" box (General tab) only applies at the next start; it has no memory cost here
      if (view && view.$ && view.$()) {
         var $f = view.$('#opt_force32bit');
         if ($f.length && view.get('force_32_bit') !== undefined && !!view.get('force_32_bit') !== $f.is(':checked')) {
            out.changes.push({ part: 'stock', label: $.trim(view.$('label[for="opt_force32bit"]').text()) || T('settings.force_32bit', 'Force 32-bit'),
                               from: onOff(view.get('force_32_bit')), to: onOff($f.is(':checked')), vram: 0, ram: 0,
                               kind: 'unknown', restart: true });
         }
      }
      return out;
   }

   // ------------------------------------------------------------------ drawing
   function fmt(mb) {
      return Math.abs(mb) >= 10240 ? T('settings.unit.gb', '__n__ GB', { n: (mb / 1024).toFixed(1) })
                                   : T('settings.unit.mb', '__n__ MB', { n: Math.round(mb) });
   }
   function gb(mb) { return (mb / 1024).toFixed(1); }
   function signed(mb) { return (mb > 0 ? '+' : '−') + fmt(Math.abs(mb)); }
   function esc(text) { return $('<div></div>').text(text).html(); }
   // text: one string, or lines (the row's text, then one line per choice: "On: ...", "Off: ...", user 2026-12-06)
   function tooltip($el, title, text) {
      var lines = $.isArray(text) ? text.filter(function (l) { return !!l; }) : [text];
      if (window.App && App.tooltipHelper && App.tooltipHelper.createTooltip && $.fn.tooltipster) {
         $el.tooltipster({ content: $(App.tooltipHelper.createTooltip(esc(title), lines.map(esc).join('<br>'), '')) });
      } else {
         $el.attr('title', title + ': ' + lines.join(' '));
      }
   }
   var KIND = { measured: T('settings.kind.measured', 'measured'), estimate: T('settings.kind.estimate', 'estimate'),
                none: T('settings.kind.none', 'uses no memory'), unknown: T('settings.kind.unknown', 'not measured yet') };
   var AFTER_RESTART = T('settings.after_restart', 'after a restart');
   // One line of HTML per pending change, the amount coloured (orange: more memory, green: memory freed).
   function deltaHtml(mb, estimate) {
      if (!mb) return '<span class="shexpTipZero">' + esc(T('settings.unit.zero_mb', '±0 MB')) + '</span>';
      return '<span class="' + (mb > 0 ? 'shexpTipUp' : 'shexpTipDown') + '">' + (estimate ? '≈' : '') + esc(signed(mb)) + '</span>';
   }
   function changeLinesHtml(p, fields) {
      return p.changes.map(function (c) {
         var amounts = fields.map(function (f) {
            return deltaHtml(c[f.key], c.kind === 'estimate') + (fields.length > 1 ? ' ' + f.name : '');
         }).join(', ');
         return esc(c.label + ': ' + c.from + ' → ' + c.to) + '&nbsp;&nbsp;' + amounts +
                ' <span class="shexpTipKind">(' + esc(KIND[c.kind] + (c.why ? ': ' + c.why : '') + (c.restart ? ', ' + AFTER_RESTART : '')) + ')</span>';
      });
   }

   // Hover text, built when the pointer arrives: the game's own tooltips (App.tooltipHelper.createDynamicTooltip). The
   // interface browser shows no native title tooltips in either engine, so plain title attributes never appeared.
   function hoverTip($el, key) {
      if (!(window.App && App.tooltipHelper && App.tooltipHelper.createDynamicTooltip && App.tooltipHelper.createTooltip && $.fn.tooltipster)) return;
      App.tooltipHelper.createDynamicTooltip($el, function () {
         var t = state.tips && state.tips[key];
         return t ? $(App.tooltipHelper.createTooltip(esc(t.title), '<div class="shexpTip">' + t.lines.join('<br>') + '</div>', '')) : null;
      });
   }

   // parts: [{ cls, label, value }], change: MB (or 0), total: bar end, budget: marker (0 = none)
   function drawBar($bar, parts, change, total, budget, o) {
      var $track = $bar.find('.shexpTrack');
      $track.find('.shexpSeg, .shexpMarker, .shexpSavingSeg').remove();
      var changeHtml = change ? ' (' + deltaHtml(change, o.estimate) + ')' : '';
      if (!total) {
         $bar.addClass('shexpNoData');
         $bar.find('.shexpValue').html(change ? esc(T('settings.bar.change', 'change')) + changeHtml + ', ' +
                                                 esc(T('settings.bar.live_use', 'live use __where__', { where: NO_STATUS }))
                                               : esc(o.waiting || NO_STATUS));
         return;
      }
      $bar.removeClass('shexpNoData');
      var used = 0;
      parts.forEach(function (p) {
         $('<div class="shexpSeg"></div>').addClass(p.cls).css('width', Math.max(0, 100 * p.value / total) + '%').appendTo($track);
         used += p.value;
      });
      if (change > 0) {          // more memory: orange, after what is used now (min-width in the .less keeps it visible)
         $('<div class="shexpSeg shexpPending"></div>').css('width', Math.min(100, 100 * change / total) + '%').appendTo($track);
      } else if (change < 0) {   // memory a change frees: green hatching over the end of what is used now
         var w = Math.min(used, -change);
         $('<div class="shexpSavingSeg"></div>').css({ right: (100 - 100 * used / total) + '%', width: 100 * w / total + '%' }).appendTo($track);
      }
      if (budget && budget < total) $('<div class="shexpMarker"></div>').css('left', 100 * budget / total + '%').appendTo($track);
      var after = used + change;
      // "2.5 / 8.0 GB (≈+465 MB)": what is used after the change, the whole, the change (≈: partly estimated)
      $bar.find('.shexpValue').html(o.text ? esc(o.text(used)) : esc(T('settings.bar.used_of_total_gb', '__used__ / __total__ GB', { used: gb(after), total: gb(total) })) + changeHtml);
      $bar.toggleClass('shexpOver', budget ? after > budget : after > total * 0.9);
   }

   function drawBars($root) {
      var s = state.status || {};
      var v = s.vram, r = s.ram, cpu = s.cpu;
      var p = pending(state.view);
      var none = T('settings.tip.no_changes',
                   'No pending changes. Change an option on this tab to see its cost here: orange = more memory, ' +
                   'green = freed.');
      var liveUse = T('settings.tip.live_use_is', 'Live use is __where__.', { where: NO_STATUS });
      var VIDEO_MEMORY = T('settings.video_memory_lower', 'video memory'), RAM = T('settings.ram_lower', 'RAM');
      var memTip = function (title, now, key, name) {
         var lines = [];
         if (now) {
            var vals = { game: fmt(now.game_mb), ui: fmt(now.ui_mb), budget: fmt(now.budget_mb), total: fmt(now.total_mb) };
            lines.push(esc(now.budget_mb
               ? T('settings.tip.in_use_budget', 'Now: game __game__, interface __ui__, total __total__. Windows gives the game __budget__.', vals)
               : T('settings.tip.in_use', 'Now: game __game__, interface __ui__, total __total__.', vals)));
         } else {
            lines.push(esc(liveUse));
         }
         if (p.changes.length) { lines.push('<span class="shexpTipHead">' + esc(T('settings.tip.after_ok', 'After OK:')) + '</span>'); lines = lines.concat(changeLinesHtml(p, [{ key: key, name: name }])); }
         else lines.push(esc(none));
         return { title: title, lines: lines };
      };
      var GAME = T('settings.game', 'Game'), IFACE = T('settings.interface', 'Interface');
      state.tips = {
         vram: memTip(T('settings.video_memory', 'Video memory'), v, 'vram', VIDEO_MEMORY),
         ram: memTip(T('settings.memory_ram', 'Memory (RAM)'), r, 'ram', RAM),
         cpu: { title: T('settings.processor', 'Processor'),
                lines: [esc(cpu ? T('settings.tip.cpu_share',
                                    'Processor use over the last __seconds__ s (all __threads__ threads): game __game__ %, ' +
                                    'interface __ui__ %. One busy thread = __one__ %.',
                                    { threads: cpu.threads, seconds: cpu.seconds, game: cpu.game_pct, ui: cpu.ui_pct, one: (100 / cpu.threads).toFixed(1) })
                                : liveUse),
                        esc(T('settings.tip.cpu_not_estimated', 'Options here show no processor cost.'))] },
         changes: { title: T('settings.tip.pending_changes', 'Pending changes'),
                    lines: p.changes.length ? changeLinesHtml(p, [{ key: 'vram', name: VIDEO_MEMORY }, { key: 'ram', name: RAM }]) : [esc(none)] }
      };
      drawBar($root.find('#shexpVramBar'),
              v ? [{ cls: 'shexpGame', label: GAME, value: v.game_mb }, { cls: 'shexpUi', label: IFACE, value: v.ui_mb }] : [],
              p.vram, v ? v.total_mb : 0, v ? v.budget_mb : 0, { estimate: p.estimate });
      var ramParts = r ? [{ cls: 'shexpGame', label: GAME, value: r.game_mb }, { cls: 'shexpUi', label: IFACE, value: r.ui_mb }] : [];
      drawBar($root.find('#shexpRamBar'), ramParts, p.ram, r ? r.total_mb : 0, 0, { estimate: p.estimate });
      drawBar($root.find('#shexpCpuBar'),
              cpu ? [{ cls: 'shexpGame', label: GAME, value: cpu.game_pct }, { cls: 'shexpUi', label: IFACE, value: cpu.ui_pct }] : [],
              0, cpu ? 100 : 0, 0, {
                 waiting: !v ? NO_STATUS : s.hasOwnProperty('cpu') ? T('settings.bar.measuring', 'measuring…')
                                                                    : T('settings.bar.newer_host', 'needs a newer interface host'),
                 text: cpu ? function (used) { return T('settings.bar.cpu_value', '__pct__ % of __threads__ threads', { pct: Math.round(used), threads: cpu.threads }); } : null
              });
      $root.find('#shexpGpuName').text(v && v.gpu ? v.gpu + (v.integrated ? ' ' + T('settings.integrated_gpu', '(integrated: shares system RAM)') : '') : '');
      $root.find('#shexpLegend').toggle(!!v);
      $root.find('#shexpChanges').text(!p.changes.length ? '' : p.changes.length === 1
         ? T('settings.changes_one', '1 change (hover for the list)')
         : T('settings.changes_other', '__n__ changes (hover for the list)', { n: p.changes.length }));
   }
   function scheduleBars($root) {
      clearTimeout(state.barsTimer);
      state.barsTimer = setTimeout(function () { drawBars($root); }, 30);   // sliders update their value after the event
   }

   // One copy of each block of ours: a block made again (another mod redrew the window or a tab, attach) first removes
   // an older one with the same id, wherever it is. (Nothing to remove when the window is made the usual way.)
   function removeCopies(id, $keep) {
      $('[id="' + id + '"]').not($keep || []).remove();
   }

   // Entries with tab 'system' (e.g. the Discord status, stonehearth_expanded_presence.js): a block at the end of the System tab, made
   // when the first such entry is known (entries may register after the window is built).
   function ensureSystemBlock(view) {
      if (state.$sysRows || !view || view.isDestroyed || view.isDestroying || !view.$()) return;
      if (!ShExpSettings.entries.some(function (e) { return tabOf(e) === 'system'; })) return;
      var $sys = view.$('#systemTab');
      if (!$sys.length) return;
      removeCopies('shexpSysSettings');
      // (no RAM bar here since "Memory use" was removed: no System-tab choice costs memory)
      var $b = $(
         '<div class="settingsBorder" id="shexpSysSettings">' +
         '  <h2>' + esc(T('settings.system_heading', 'Stonehearth Expanded')) + '</h2>' +
         '  <div id="shexpSysRows"></div>' +
         '  <div class="shexpRestartNote">' + esc(RESTART_NOTE) + '</div>' +
         '</div>');
      $sys.append($b).addClass('shexpTab');   // .shexpTab: the scroll area ends above OK / Cancel (stonehearth_expanded_settings.less)
      state.$sysBlock = $b;
      state.$sysRows = $b.find('#shexpSysRows');
   }

   // Entries with tab 'sound' (1.1 item 1: "Restore default main menu music", registered by stonehearth_expanded_ace's
   // UI file): the same kind of block at the end of the Sound tab, under the game's volume sliders. A page without a
   // Sound tab puts them into the System block instead (tabOf).
   function ensureSoundBlock(view) {
      if (state.$sndRows || state.noSoundTab || !view || view.isDestroyed || view.isDestroying || !view.$()) return;
      if (!ShExpSettings.entries.some(function (e) { return e.tab === 'sound'; })) return;
      var $snd = view.$('#soundTab');
      if (!$snd.length) { state.noSoundTab = true; return; }
      removeCopies('shexpSoundSettings');
      var $b = $(
         '<div class="settingsBorder" id="shexpSoundSettings">' +
         '  <h2>' + esc(T('settings.system_heading', 'Stonehearth Expanded')) + '</h2>' +
         '  <div id="shexpSoundRows"></div>' +
         '  <div class="shexpRestartNote">' + esc(RESTART_NOTE) + '</div>' +
         '</div>');
      $snd.append($b).addClass('shexpTab');   // .shexpTab: the scroll area ends above OK / Cancel (stonehearth_expanded_settings.less)
      state.$sndBlock = $b;
      state.$sndRows = $b.find('#shexpSoundRows');
   }

   // Entries with tab 'gameplay' (the storage warning): a "Stonehearth Expanded" block on the Gameplay tab. A page
   // without a Gameplay tab puts them into the System block instead (tabOf).
   // Where it goes (1.1 item 2, user 2026-11-28: directly under the game's own "Stonehearth" section, before the other
   // mods, styled like those sections): ACE turns the tab into an accordion, #modSettingsAccordion, of h3.modHeader +
   // div.modSettings pairs, "Stonehearth" first, then every mod with gameplay settings. There the block becomes such a
   // pair right after "Stonehearth" (the pair keeps the accordion's header / panel order: headers at even positions).
   // ACE builds the accordion when its calls answer, before or after this block exists: placeGameplayBlock runs again on
   // every change of the tab's children (it first moves everything already on the tab, this block too, into the
   // "Stonehearth" section) and refreshes the accordion if ACE already made it one. Without the accordion (no ACE): the
   // block stays at the end of the tab, which is right under the game's own entries.
   function placeGameplayBlock() {
      var $b = state.$gpBlock, view = state.view;
      if (!$b || !view || view.isDestroyed || view.isDestroying || !view.$()) return;
      var $gp = view.$('#gameplayTab');
      if (!$gp.length) return;
      var $acc = $gp.children('#modSettingsAccordion');
      var $first = $acc.children('.modSettings').first();   // the game's own "Stonehearth" section (ACE puts it first)
      if ($acc.length && $first.length && $first.prev('h3')[0] === $acc.children()[0]) {
         var $h = state.$gpHeader;
         if (!$h) {
            $h = state.$gpHeader = $('<h3 class="modHeader shexpModHeader"></h3>').text(T('settings.system_heading', 'Stonehearth Expanded'));
         }
         $b.removeClass('settingsBorder').addClass('modSettings shexpModSection');
         if ($first.next()[0] === $h[0] && $h.next()[0] === $b[0]) return;   // already in place
         $first.after($h, $b);
         if ($acc.hasClass('ui-accordion')) {   // ACE made it an accordion already: take the new pair in (it starts closed)
            try { $acc.accordion('refresh'); } catch (err) { console.error('stonehearth_expanded_settings: ' + err); }
         }
         return;
      }
      if ($b.parent()[0] !== $gp[0]) {   // (no accordion, e.g. no ACE, or ACE's not made yet: a plain block)
         if (state.$gpHeader) { state.$gpHeader.remove(); state.$gpHeader = null; }
         $b.removeClass('modSettings shexpModSection').addClass('settingsBorder');
         $gp.append($b);
      }
   }

   function ensureGameplayBlock(view) {
      if (state.$gpRows || state.noGameplayTab || !view || view.isDestroyed || view.isDestroying || !view.$()) return;
      if (!ShExpSettings.entries.some(function (e) { return e.tab === 'gameplay'; })) return;
      var $gp = view.$('#gameplayTab');
      if (!$gp.length) { state.noGameplayTab = true; return; }
      removeCopies('shexpGameplaySettings');
      $('.shexpModHeader').remove();   // (its accordion header, placeGameplayBlock)
      var $b = $(
         '<div class="settingsBorder" id="shexpGameplaySettings">' +
         '  <h2 class="shexpBlockTitle">' + esc(T('settings.system_heading', 'Stonehearth Expanded')) + '</h2>' +
         '  <div id="shexpGameplayRows"></div>' +
         '  <div class="shexpRestartNote">' + esc(RESTART_NOTE) + '</div>' +
         '</div>');
      $gp.append($b).addClass('shexpTab');   // .shexpTab: the scroll area ends above OK / Cancel (stonehearth_expanded_settings.less)
      state.$gpBlock = $b;
      state.$gpRows = $b.find('#shexpGameplayRows');
      placeGameplayBlock();
      observeGameplayTab($gp[0]);
   }
   function observeGameplayTab(tab) {   // (again when another mod replaced the tab element: attach)
      if (!window.MutationObserver || state.gpTab === tab) return;
      if (state.gpObserver) state.gpObserver.disconnect();
      state.gpTab = tab;
      state.gpObserver = new MutationObserver(placeGameplayBlock);
      state.gpObserver.observe(tab, { childList: true });
   }

   function drawSettings($root) {
      ensureGameplayBlock(state.view);   // (first: it decides whether gameplay entries go to the System block)
      ensureSoundBlock(state.view);      // (the same for sound entries)
      ensureSystemBlock(state.view);
      var boxes = { graphics: $root.find('#shexpGfxRows').empty(), system: state.$sysRows ? state.$sysRows.empty() : null,
                    gameplay: state.$gpRows ? state.$gpRows.empty() : null, sound: state.$sndRows ? state.$sndRows.empty() : null };
      ShExpSettings.entries.forEach(function (e) {
         var $box = boxes[tabOf(e)] || boxes.graphics;
         var ok = available(e);
         var $row = $('<div class="setting shexpSetting"></div>').toggleClass('shexpDisabled', !ok).appendTo($box);
         var $label = $('<span class="shexpLabel"></span>').text(e.label).appendTo($row);
         // (no "Needs a game restart." here: the block's orange note says it when a change waits for a restart, user 2026-12-06)
         tooltip($label, e.label, [e.text].concat(e.options.map(function (o) { return o.label + ': ' + o.text; })));
         var $opts = $('<span class="shexpOptions"></span>').appendTo($row);
         e.options.forEach(function (o, i) {
            var id = 'stonehearth_expanded_' + e.key + '_' + i;
            var blocked = optionBlocked(o);
            var $in = $('<input type="radio">').attr({ id: id, name: 'stonehearth_expanded_' + e.key }).prop('checked', o.value === effective(e))
               .prop('disabled', !ok || !!blocked).appendTo($opts);
            var $l = $('<label></label>').attr('for', id).text(o.label).toggleClass('shexpOptBlocked', !!blocked).appendTo($opts);
            tooltip($l, e.label + ': ' + o.label, (blocked ? T('settings.not_available', 'Not available on this PC: __why__.', { why: blocked }) + ' ' : '') + o.text);
            $in.on('change', function () {
               if (!$in.is(':checked')) return;
               if (o.value === state.saved[e.key]) delete state.pending[e.key]; else state.pending[e.key] = o.value;
               radiant.call('radiant:play_sound', { 'track': 'stonehearth:sounds:ui:action_hover' });
               drawSettings($root);
            });
         });
         var blockedOpt = e.options.filter(function (o) { return !!optionBlocked(o); })[0];
         $('<span class="shexpCost"></span>').text(!ok ? T('settings.needs_modern', 'needs the Modern interface engine')
            : blockedOpt ? blockedOpt.label + ' ' + optionBlocked(blockedOpt) : '').appendTo($row);
         var note = e.note ? (typeof e.note === 'function' ? e.note() : e.note) : '';   // a hint line under the row
         var actions = e.actions ? e.actions() : [];   // buttons in that line (e.g. a mod's Workshop page)
         if (note || actions.length) {
            var $note = $('<div class="shexpNote"></div>').text(note).appendTo($row);
            actions.forEach(function (a) {
               $('<button type="button" class="shexpAction"></button>').text(a.label).on('click', function (ev) {
                  ev.preventDefault();
                  a.run();
               }).appendTo($note);
            });
         }
      });
      var restartIn = function (tab) {
         return ShExpSettings.entries.some(function (e) { return tabOf(e) === tab && e.restart && effective(e) !== running(e); });
      };
      $root.find('#shexpRestart').toggle(restartIn('graphics'));
      if (state.$sysBlock) state.$sysBlock.find('.shexpRestartNote').toggle(restartIn('system'));
      if (state.$gpBlock) state.$gpBlock.find('.shexpRestartNote').toggle(restartIn('gameplay'));
      if (state.$sndBlock) state.$sndBlock.find('.shexpRestartNote').toggle(restartIn('sound'));
      drawBars($root);
   }

   function loadStatus($root) {
      // Served by ShUiHost itself (Modern engine); the Classic engine has no such page -> bars say so.
      $.getJSON('/stonehearth_expanded/status').done(function (s) {
         state.status = s;
         drawBars($root);
         if (s && s.cpu === null && !state.cpuRetried) {   // CPU needs two samples: ask again soon, once
            state.cpuRetried = true;
            setTimeout(function () { loadStatus($root); }, 1000);
         }
      }).fail(function () { state.status = null; drawBars($root); });
   }

   function loadSaved($root) {
      var left = ShExpSettings.entries.length, built = state.built;
      ShExpSettings.entries.forEach(function (e) {
         var as = function (v) { return e.savedAs ? e.savedAs(v) : v; };   // (what the game really starts with)
         // (e.load: an entry that reads its saved value itself, as a promise of the value)
         (e.load ? e.load() : radiant.call('radiant:get_config', cfgKey(e))).done(function (o) {
            var v = e.load ? o : o ? o[cfgKey(e)] : undefined;
            state.saved[e.key] = as((v === undefined || v === null) ? e.def : v);
         }).fail(function () {
            state.saved[e.key] = as(e.def);
         }).always(function () {
            // (built: answers for a Graphics tab made again since, attach, draw nothing)
            if (--left === 0 && built === state.built) { state.loaded = true; drawSettings($root); }
         });
      });
   }

   function bar(id, label) {
      return '<div class="shexpBar" id="' + id + '"><span class="shexpBarLabel">' + label + '</span>' +
             '<div class="shexpTrack"></div><span class="shexpValue"></span></div>';
   }

   function build(view) {
      if (view.isDestroyed || view.isDestroying || !view.$()) return;
      var $page = view.$('#graphicsTab');
      if (!$page.length || $page.find('#shexpGfxHeader').length) return;
      removeCopies('shexpGfxHeader');
      removeCopies('shexpGfxSettings');
      var $header = $(
         '<div id="shexpGfxHeader">' + bar('shexpVramBar', esc(T('settings.video_memory', 'Video memory'))) +
         bar('shexpRamBar', esc(T('settings.memory_ram', 'Memory (RAM)'))) + bar('shexpCpuBar', esc(T('settings.processor', 'Processor'))) +
         '  <div id="shexpHeaderFoot"><span id="shexpGpuName"></span>' +
         '    <span id="shexpLegend"><i class="shexpKey shexpGame"></i>' + esc(T('settings.legend.game', 'game')) +
         ' <i class="shexpKey shexpUi"></i>' + esc(T('settings.legend.interface', 'interface')) +
         ' <i class="shexpKey shexpPending"></i>' + esc(T('settings.legend.more', 'more')) +
         ' <i class="shexpKey shexpSavingKey"></i>' + esc(T('settings.legend.freed', 'freed')) +
         ' <i class="shexpKey shexpBudgetKey"></i>' + esc(T('settings.legend.budget', 'budget')) + '</span>' +
         '    <span id="shexpChanges"></span></div>' +
         '</div>');
      var $h2 = $page.children('h2').first();
      if ($h2.length) $h2.after($header); else $page.prepend($header);
      hoverTip($header.find('#shexpVramBar'), 'vram');
      hoverTip($header.find('#shexpRamBar'), 'ram');
      hoverTip($header.find('#shexpCpuBar'), 'cpu');
      hoverTip($header.find('#shexpChanges'), 'changes');
      var $block = $(
         '<div class="settingsBorder" id="shexpGfxSettings">' +
         '  <h2>' + esc(T('settings.interface_heading', 'Interface')) + '</h2>' +   // same heading style as the graphics options' "Expanded graphics" box
         '  <div id="shexpUiNow"></div>' +
         '  <div id="shexpGfxRows"></div>' +
         '  <div id="shexpRestart">' + esc(RESTART_NOTE) + '</div>' +
         '</div>');
      // What is running right now, if it is not what was chosen (app.js: the hook's uistatus code; user request
      // 2026-11-18: warn whenever the UI falls back to the original)
      // (true: "Windows older than 10" is shown on the greyed-out Modern choice instead)
      var now = (window.App && App.shexpUiStatusText) ? App.shexpUiStatusText(App.shexpUiStatus, true) : [];
      if (uiRetried) now = [T('settings.ui_retry_next_start', 'The Modern interface is tried again at the next start.')];
      $block.find('#shexpUiNow').text(now.join(' ')).toggle(now.length > 0);
      $page.append($block).addClass('shexpTab');   // .shexpTab: the scroll area ends above OK / Cancel (stonehearth_expanded_settings.less)
      // ("Interface" stays the last block: tidy, from the tabs' observer)

      // (The header's opaque background is the window's own panel texture, from stonehearth_expanded_settings.less, so it follows the
      // kingdom's UI pack. It used to copy the nearest background-color, but windows have none: they are drawn with
      // panel.png, and the header stayed brown under Northern Alliance, play-test note 25.)
      // position: sticky needs Chrome 56+; the Classic engine (Chrome 54) gets the same effect by following scrollTop.
      $page.off('scroll.stonehearth_expanded .shexpBars');   // (the same tab made again, attach: one handler each)
      if (!(window.CSS && CSS.supports && CSS.supports('position', 'sticky'))) {
         $header.addClass('shexpNoSticky');
         $page.on('scroll.stonehearth_expanded', function () {
            var el = $header[0], shift = parseInt(el.style.top, 10) || 0;
            var natural = el.offsetTop - shift;   // where the header sits unscrolled (offsetTop includes the shift)
            var pad = parseInt($(this).css('padding-top'), 10) || 0;
            $header.css('top', Math.max(0, this.scrollTop - natural + pad) + 'px');
         });
      }
      // Any option on the tab: redraw the bars. Sliders send slide / slidechange (also when a preset moves them by
      // script), boxes and radio buttons click / change.
      $page.on('click.shexpBars change.shexpBars slide.shexpBars slidechange.shexpBars', function () { scheduleBars($page); });

      state.view = view;
      state.$sysRows = null;   // (made for this window by drawSettings -> ensureSystemBlock)
      state.$sysBlock = null;
      state.$gpRows = null;    // (and ensureGameplayBlock)
      state.$gpBlock = null;
      state.$gpHeader = null;  // (ACE accordion header, placeGameplayBlock)
      if (state.gpObserver) { state.gpObserver.disconnect(); state.gpObserver = null; state.gpTab = null; }
      state.noGameplayTab = false;
      state.$sndRows = null;   // (and ensureSoundBlock)
      state.$sndBlock = null;
      state.noSoundTab = false;
      state.pending = {};
      state.status = null;
      state.stockSaved = null;
      state.cpuRetried = false;
      state.loaded = false;
      state.built = (state.built || 0) + 1;
      state.$header = $header;
      state.$block = $block;
      state.$page = $page;
      // Keep "Interface" the last block: the graphics options (app.js _shexpGfx, "Expanded graphics") append their box
      // to the same tab a moment later (after a config read), and it belongs right under the game's own rows.
      observeTabs(view);
      loadSaved($page);
      drawBars($page);
      loadStatus($page);
      clearInterval(state.timer);
      state.timer = setInterval(function () {   // live numbers while the Settings window is open
         if (!$header.is(':visible')) return;
         if (state.status) loadStatus($page); else drawBars($page);   // (no status: the game's values may still arrive)
      }, 3000);
      setTimeout(function () { drawBars($page); }, 1500);   // the game's options are read asynchronously
   }

   function save() {
      ShExpSettings.entries.forEach(function (e) {
         if (state.pending.hasOwnProperty(e.key)) {
            if (e.store) e.store(state.pending[e.key]);   // (an entry that writes its value itself)
            else radiant.call('radiant:set_config', cfgKey(e), state.pending[e.key]);
            if (e.onSave) e.onSave(state.pending[e.key]);
            state.saved[e.key] = state.pending[e.key];   // the window is only hidden and may be shown again
         }
      });
      state.pending = {};
   }

   // After OK: the game's own confirm dialog (as for duplicate mods) if something only applies after a restart.
   function restartDialog(items) {
      if (!items.length || !window.App || !App.StonehearthConfirmView) return;
      var host = App.getCurrentScreenName && App.getCurrentScreenName() === 'game' && App.gameView ? App.gameView : App.shellView;
      if (!host) return;
      host.addView(App.StonehearthConfirmView, {
         title: T('settings.restart_dialog.title', 'Restart required'),
         message: esc(T('settings.restart_dialog.message', 'Game requires restart to apply changes:')) + '<br><br>' + items.map(esc).join('<br>'),
         buttons: [{ label: t('stonehearth:ui.shell.mods_menu.duplicates_dialog.ok', 'OK') }]
      });
   }

   // Is our hook running? App.shexpHookActive is set at startup by the patched app.js (_shexpBrand: the hook answers
   // /stonehearth/ui/stonehearth_expanded_hook/ping). Asked again here in case that answer is not in yet; the Modern engine's
   // own /stonehearth_expanded/status counts too (ui_brand=0). Without the hook both fail and nothing is added.
   var hookActive = false;
   function whenHookActive(done) {
      if (hookActive || (window.App && App.shexpHookActive)) { hookActive = true; done(); return; }
      var yes = function () { hookActive = true; done(); };
      $.ajax({ url: '/stonehearth/ui/stonehearth_expanded_hook/ping', dataType: 'text', cache: false }).done(yes).fail(function () {
         $.ajax({ url: '/stonehearth_expanded/status', dataType: 'json', cache: false }).done(yes);
      });
   }

   // Our blocks whatever other mods do to the window (GitHub issue #5; 1.1 item 14). Another mod may
   // - hide every child of a tab but its own with a stylesheet (one mod's graphics menu does that to the Graphics tab, with
   //   !important): keepShown shows our blocks again, only those a stylesheet hides (never one a script hid on purpose);
   // - redraw a tab or replace a tab's element: attach puts our block back (one copy) and draws its rows again;
   // - replace a SettingsView method without calling _super, or fail below ours, so our didInsertElement never runs: the
   //   window is found without it (watch: every second and after a click on a tab), and our layer builds even when the
   //   layers below it throw.
   // Without such a mod none of this changes anything: everything is already in place.
   var SHOWN = ['shexpGfxHeader', 'shexpGfx', 'shexpGfxSettings', 'shexpSysSettings', 'shexpSoundSettings', 'shexpGameplaySettings'];
   function keepShown() {
      SHOWN.forEach(function (id) {
         var el = document.getElementById(id);
         if (!el) return;
         var forced = el.style.getPropertyPriority('display') === 'important';
         if (/(^|\s)modSettings(\s|$)/.test(el.className)) {   // a panel of ACE's accordion: the accordion opens and closes it
            if (forced) el.style.removeProperty('display');
            return;
         }
         if (forced || el.style.display === 'none') return;   // (shown already / hidden by a script, e.g. a search)
         if (window.getComputedStyle(el).display === 'none') el.style.setProperty('display', 'block', 'important');
      });
   }

   function live(view) {   // a window that is still on the page
      var $el = view && !view.isDestroyed && !view.isDestroying && typeof view.$ === 'function' ? view.$() : null;
      return !!($el && $el[0] && $.contains(document.documentElement, $el[0]));
   }

   // Our blocks back in place: the Graphics part made again if it is gone (the tab redrawn or replaced, or never made for
   // this window), a block of the other tabs put back at the end of its tab, then their rows drawn again (a block taken
   // off with jQuery has lost the rows' handlers).
   function attach(view) {
      if (!live(view)) return;
      if (!hookActive && !(window.App && App.shexpHookActive)) {   // (asked once per window)
         if (state.askedView === view) return;
         state.askedView = view;
         whenHookActive(function () { attach(view); });
         return;
      }
      var $page = view.$('#graphicsTab');
      if (!$page.length) return;
      var gfxIn = state.view === view && state.$page && state.$page[0] === $page[0] && state.$header && state.$block &&
                  state.$header[0].parentNode === $page[0] && state.$block[0].parentNode === $page[0];
      if (!gfxIn) {   // (a header of ours still on the tab belongs to an older pass: made again; build removes the rest)
         $page.find('#shexpGfxHeader').remove();
         build(view);
         return;
      }
      // app.js's "Expanded graphics" box is made by its own didInsertElement (after a config read); when that never ran,
      // it is made here, if still missing a moment later
      if (typeof view._shexpGfxBuild === 'function' && !$page.find('#shexpGfx').length) {
         var now = Date.now();
         if (state.gfxMissing !== view) { state.gfxMissing = view; state.gfxMissingAt = now; }
         else if (now - state.gfxMissingAt > 1500) { state.gfxMissing = null; view._shexpGfxBuild(); }
      } else {
         state.gfxMissing = null;
      }
      var back = false;
      [[state.$sysBlock, '#systemTab'], [state.$sndBlock, '#soundTab']].forEach(function (p) {
         var $tab = p[0] ? view.$(p[1]) : null;
         if ($tab && $tab.length && !$.contains($tab[0], p[0][0])) {
            removeCopies(p[0][0].id, p[0]);
            $tab.append(p[0]).addClass('shexpTab');
            back = true;
         }
      });
      var $gp = state.$gpBlock ? view.$('#gameplayTab') : null;
      if ($gp && $gp.length) {
         observeGameplayTab($gp[0]);
         if (!$.contains($gp[0], state.$gpBlock[0])) {
            removeCopies('shexpGameplaySettings', state.$gpBlock);
            placeGameplayBlock();
            $gp.addClass('shexpTab');
            back = true;
         }
      }
      observeTabs(view);
      if (back && state.loaded) drawSettings(state.$page);
   }

   // One observer on our tabs (children, class and style) and on the element that holds them (a tab replaced): after a
   // change, attach and keepShown, and "Interface" back to the end of the Graphics tab.
   var TAB_IDS = ['graphicsTab', 'systemTab', 'soundTab', 'gameplayTab'];
   function observeTabs(view) {
      if (!window.MutationObserver) return;
      var els = [];
      TAB_IDS.forEach(function (id) { var t = view.$('#' + id)[0]; if (t) els.push(t); });
      if (els.length && els[0].parentNode) els.push(els[0].parentNode);
      var seen = state.observed;
      if (state.tabObserver && seen && seen.length === els.length && els.every(function (el, i) { return el === seen[i]; })) return;
      if (state.tabObserver) state.tabObserver.disconnect();
      state.observed = els;
      state.tabObserver = new MutationObserver(tidy);
      els.forEach(function (el, i) {
         var holder = i === els.length - 1 && i >= 1 && TAB_IDS.indexOf(el.id) < 0;
         state.tabObserver.observe(el, holder ? { childList: true } : { childList: true, attributes: true, attributeFilter: ['class', 'style'] });
      });
   }
   function tidy() {
      // (at most 60 times a second: another script that moves its own block back after each change of ours stops here
      // until the next watch, instead of the two taking turns for ever)
      if (!state.view || ++state.tidied > 60) return;
      try {
         attach(state.view);
         var $page = state.$page, $block = state.$block;
         if ($page && $block && $page[0].lastElementChild !== $block[0]) $page.append($block);
         keepShown();
      } catch (err) { console.error('stonehearth_expanded_settings: ' + err); }
   }
   state.tidied = 0;

   function watch() {
      state.tidied = 0;
      var el = document.getElementById('settings');
      if (!el || !window.App || typeof App.SettingsView !== 'function') return;
      var host = window.Ember && Ember.View && Ember.View.views ? $(el).closest('.ember-view')[0] : null;
      var view = host ? Ember.View.views[host.id] : null;
      if (!view || !(view instanceof App.SettingsView)) return;
      if (state.view && state.view !== view && live(state.view)) return;   // (our blocks are on another window that is still open)
      if (!el.offsetWidth && state.view === view) return;   // (a hidden window of ours: looked at again when it is shown)
      try {
         attach(view);
         keepShown();
      } catch (err) { console.error('stonehearth_expanded_settings: ' + err); }
   }

   function hook() {
      if (!window.App || !App.SettingsView) { setTimeout(hook, 200); return; }  // load order: after settings.js
      setInterval(watch, 1000);
      $(document).on('click.stonehearth_expanded_settings', '#settings .tab', function () { setTimeout(watch, 0); });
      App.SettingsView.reopen({
         didInsertElement: function () {
            var view = this;
            try {
               return this._super.apply(this, arguments);
            } finally {   // (also when a layer below throws)
               try { attach(view); } catch (err) { console.error('stonehearth_expanded_settings: ' + err); }
            }
         },
         willDestroyElement: function () {
            clearInterval(state.timer);
            state.timer = null;
            if (state.tabObserver) { state.tabObserver.disconnect(); state.tabObserver = null; state.observed = null; }
            if (state.gpObserver) { state.gpObserver.disconnect(); state.gpObserver = null; state.gpTab = null; }
            if (state.view === this) { state.view = null; state.$sysRows = null; state.$sysBlock = null; state.$sndRows = null; state.$sndBlock = null; }
            return this._super.apply(this, arguments);
         },
         applySettings: function () {
            var restart = [];   // what this OK changes that only applies at the next start
            if (state.$header) {
               ShExpSettings.entries.forEach(function (e) {
                  if (e.restart && effective(e) !== effectiveSaved(e)) restart.push(e.label + ': ' + optionOf(e, effective(e)).label);
               });
               try {
                  pending(this).changes.forEach(function (c) { if (c.restart && c.part === 'stock') restart.push(c.label + ': ' + c.to); });
               } catch (err) { console.error('stonehearth_expanded_settings: ' + err); }
            }
            save();
            var r = this._super.apply(this, arguments);
            if (state.$header && state.view === this) {
               // what the window shows now is saved (it is only hidden and may be shown again)
               try { state.stockSaved = this.getGraphicsConfig(false); } catch (err) { state.stockSaved = null; }
               if (state.$page) drawSettings(state.$page);
            }
            restartDialog(restart);
            return r;
         },
         cancel: function () {
            var r = this._super.apply(this, arguments);
            if (state.$page && state.view === this && !this.get('isVisible')) {   // closed without OK: drop our choices
               state.pending = {};
               drawSettings(state.$page);
            }
            return r;
         }
      });
   }
   hook();
})();

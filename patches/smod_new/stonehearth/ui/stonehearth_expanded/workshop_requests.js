// Stonehearth Expanded: the launcher's Workshop requests (Public release 1.0, user 2026-12-06: "the in game settings
// disables/enables the mods but the launcher settings subscribes/unsubscribes from the mods"). The launcher has no Steam
// API: right before it starts the game it writes what the player picked (and its first-start defaults) into
// user_settings.json stonehearth_expanded_options.workshop_requests = { "<Workshop id>": "subscribe" | "unsubscribe" },
// and this script carries it out with the engine's own calls, as the base game's multiplayer mod sync does (stock
// ui/root/mod_sync.html _subscribeToMissingMods / _pollDownloads). Baked into stonehearth.smod as
// stonehearth/ui/stonehearth_expanded/workshop_requests.js (patches\smod_add.txt), loaded by the patched app.js
// (_shexpBakedUi).
//  - When: once per game start (sessionStorage outlives a page reload, not the process), on the title screen once it
//    has been up 1 s, and only while our hook runs (launcher_check.js's version answer or app.js's ping, as
//    title_corner.js: no call of its own to find out). Never in a loaded game: a save loaded directly, or a load started
//    before then, leaves the requests to the first title screen.
//  - Switch: user_settings.json mods.stonehearth.stonehearth_expanded_workshop_requests (off = false / 0 / "0" / "false" /
//    "off"; unset = on).
//  - What: only the ids of MODS below (the launcher's and the Settings page's table); any other id, or an action that is
//    not "subscribe" / "unsubscribe", gets a console line and is dropped. "subscribe": radiant:subscribe_to_workshop_item
//    and the mod's own switch mods.steam_workshop.<name>.enabled = true (an ACE-only mod while ACE does not run too: the
//    launcher decided; the notice says it needs ACE). "unsubscribe": radiant:unsubscribe_from_workshop_item (Steam
//    deletes the files after the game exits). Then the key is set to {}, so each request runs once. No key or {}: no
//    call at all. Steam not running (radiant:is_steam_present): nothing is done and the key stays for the next start.
//  - Notice: the game's confirm dialog lists what was done. A subscribe shows its download (Workshop polling on +
//    radiant:get_steam_workshop_trace) until Steam has installed it; polling goes off again when every subscribed item
//    is installed or a game starts (left on while the Mods screen is open: that screen's Back switches it off). A page
//    reload while polling was on: the next page switches it off.
// State for tests: App._shexpWorkshopRequests. Tests: tools\workshop_requests_js_test.ps1. ES5 only (the Classic
// interface engine is Chrome 54).
(function () {
   if (!window.App || App._shexpWorkshopRequests) { return; }

   // The five mods (the launcher <-> game contract; the same table in the launcher and the Settings page): Workshop
   // id, mod folder / smod name, the name players see, needs ACE.
   var MODS = [
      { id: '1577375188', name: 'stonehearth_ace', shown: 'ACE', ace: false },
      { id: '3766836432', name: 'cy_build_expansion', shown: 'Building Expansion', ace: true },
      { id: '3735200123', name: 'cy_weapon_expansion', shown: 'Combat Expansion', ace: true },
      { id: '3730494182', name: 'cy_pet_expansion', shown: 'Pet Expansion', ace: true },
      { id: '3698635161', name: 'cy_followcam', shown: 'Improved Follow Camera', ace: false },
      // 1.1.1: subscribed by the launcher by default (no in-game Settings row)
      { id: '3852296632', name: 'cy_hearthling_names', shown: 'Hearthling Names', ace: false },
      { id: '3847844415', name: 'stonehearth_expanded', shown: 'Stonehearth Expanded (Workshop item)', ace: false }
   ];
   var ACE_ID = '1577375188';
   var REQUESTS = 'stonehearth_expanded_options.workshop_requests';
   var SWITCH = 'mods.stonehearth.stonehearth_expanded_workshop_requests';
   var DONE = 'stonehearth_expanded_workshop_requests_done';   // sessionStorage: handled this game start
   var POLLING = 'stonehearth_expanded_workshop_polling';      // sessionStorage: our Workshop polling is on

   var S = App._shexpWorkshopRequests = {
      mods: MODS,
      phase: 'waiting',   // waiting | no_hook | done_before | off | nothing | cleared | no_steam | done
      items: [],          // what was done: { mod, action, progress, installed, needsAce }
      lines: [],          // the notice's lines
      notice: null,       // the confirm dialog
      rendered: false,    // ... drawn (its text goes in after that)
      polling: false,
      log: []
   };
   var has = function (o, k) { return Object.prototype.hasOwnProperty.call(o, k); };
   var log = function (t) {
      S.log.push(t);
      if (window.console && console.log) { console.log('stonehearth_expanded: workshop requests: ' + t); }
   };
   // Our texts in the game's language (app.js stonehearthExpandedText, docs\translation.md), else the English here; key
   // and English stay string literals (tools\make_expanded_locale.ps1).
   var T = function (key, english, values) {
      if (window.stonehearthExpandedText) { return window.stonehearthExpandedText(key, english, values); }
      return String(english).replace(/__([A-Za-z0-9_]+)__/g, function (m, k) { return values && values[k] !== undefined ? String(values[k]) : m; });
   };
   var esc = function (s) {
      return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
   };
   var sessionGet = function (k) { try { return window.sessionStorage.getItem(k); } catch (e) { return null; } };
   var sessionSet = function (k, v) { try { window.sessionStorage.setItem(k, v); } catch (e) { } };
   var sessionDel = function (k) { try { window.sessionStorage.removeItem(k); } catch (e) { } };

   // A saved value the way the Settings rows read theirs (stonehearth_expanded_settings.js switchValue, the server's one
   // rule): off = false / 0 / "0" / "false" / "off", on = true / 1 / "1" / "true" / "on", anything else = the default.
   var switchValue = function (v, def) {
      if (v === false || v === 0) { return false; }
      if (v === true || v === 1) { return true; }
      if (typeof v === 'string') {
         var s = v.replace(/^\s+|\s+$/g, '').toLowerCase();
         if (s === '0' || s === 'false' || s === 'off') { return false; }
         if (s === '1' || s === 'true' || s === 'on') { return true; }
      }
      return def;
   };

   // Does our hook run? Only from what the page already knows (as title_corner.js): launcher_check.js's answer in
   // sessionStorage 'stonehearth_expanded_version' ('none' = no hook), or app.js's start-up ping (App.shexpHookActive).
   var hookState = function () {
      var cached = sessionGet('stonehearth_expanded_version');
      if (cached) { return cached === 'none' ? 'no' : 'yes'; }
      return App.shexpHookActive ? 'yes' : 'unknown';
   };
   var titleUp = function () { var t = $('#titlescreen'); return t.length > 0 && t.is(':visible') && t.width() > 0 && t.height() > 0; };
   var gameUp = function () {
      if (typeof App.getCurrentScreenName === 'function') { return App.getCurrentScreenName() === 'game'; }
      return !!(App.gameView && App.gameView.$() && App.gameView.$().is(':visible'));
   };
   var modsScreenUp = function () { var m = $('#modsScreen'); return m.length > 0 && m.is(':visible'); };
   // ACE in this game's mod list (app.js keeps radiant:get_modules' answer as App._moduleData); undefined: not known
   var aceRuns = function () { var m = App._moduleData; return m ? has(m, 'stonehearth_ace') : undefined; };
   var installedState = function () {
      var c = App.constants && App.constants.mods && App.constants.mods.mod_state;
      return c && typeof c.INSTALLED === 'number' ? c.INSTALLED : 2;   // (stonehearth/data/constants.json)
   };
   var call = function () { return radiant.call.apply(radiant, arguments); };

   // The request key -> [{ mod, action }] in the table's order; null: nothing asked (no key, {}).
   var parse = function (req) {
      if (req === undefined || req === null) { return null; }
      if (typeof req !== 'object' || Object.prototype.toString.call(req) === '[object Array]') {
         log('the request key is not an object - ignored');
         return [];
      }
      var any = false, known = {}, list = [], i, k;
      for (k in req) { if (has(req, k)) { any = true; break; } }
      if (!any) { return null; }
      for (i = 0; i < MODS.length; i++) {
         var m = MODS[i];
         known[m.id] = true;
         if (!has(req, m.id)) { continue; }
         var a = typeof req[m.id] === 'string' ? req[m.id].replace(/^\s+|\s+$/g, '').toLowerCase() : '';
         if (a === 'subscribe' || a === 'unsubscribe') { list.push({ mod: m, action: a }); }
         else { log('Workshop id ' + m.id + ' (' + m.name + '): unknown action "' + String(req[m.id]) + '" - ignored'); }
      }
      for (k in req) {
         if (has(req, k) && !known[k]) { log('Workshop id ' + k + ' is not one of our mods - ignored'); }
      }
      return list;
   };

   // ---- the notice
   var noticeAlive = function () {
      var v = S.notice;
      return !!(v && !v.isDestroyed && !v.isDestroying && typeof v.$ === 'function' && v.$());
   };
   var lineFor = function (it) {
      var name = it.mod.shown;
      if (it.action === 'unsubscribe') {
         return [T('workshop_requests.unsubscribed',
                   'Unsubscribed from __name__. Steam deletes it when you exit the game.', { name: name })];
      }
      var out = [it.installed
         ? T('workshop_requests.downloaded', '__name__ is downloaded. Restart the game to use it.', { name: name })
         : T('workshop_requests.subscribing', 'Downloading __name__ from the Steam Workshop: __percent__ %', { name: name, percent: it.progress })];
      if (it.needsAce) {
         out.push(T('workshop_requests.needs_ace', '__name__ needs ACE. Turn ACE on in the launcher.', { name: name }));
      }
      return out;
   };
   var render = function () {
      var lines = [], i, j;
      if (S.phase === 'no_steam') {
         lines.push(T('workshop_requests.no_steam', 'Steam is not running. Your Workshop changes wait for the next start.'));
      }
      for (i = 0; i < S.items.length; i++) {
         var l = lineFor(S.items[i]);
         for (j = 0; j < l.length; j++) { lines.push(l[j]); }
      }
      S.lines = lines;
      if (!S.rendered || !noticeAlive()) { return; }
      var html = [];
      for (i = 0; i < lines.length; i++) { html.push(esc(lines[i])); }
      S.notice.$('.title').first().text(T('workshop_requests.title', 'Steam Workshop'));
      S.notice.$('p').first().html(html.join('<br>'));
   };
   var showNotice = function () {
      render();
      var container = App.shellView;
      if (!(App.StonehearthConfirmView && container && typeof container.addView === 'function')) {
         log('no confirm dialog to show: ' + S.lines.join(' | '));
         return;
      }
      // the stock confirm dialog; the text goes in after rendering, not through i18n (a ':' would read as a namespace)
      var v = S.notice = container.addView(App.StonehearthConfirmView, {
         title: '', message: '', buttons: [{ label: T('workshop_requests.ok', 'OK') }]
      });
      Ember.run.scheduleOnce('afterRender', v, function () { S.rendered = true; render(); });
   };

   // ---- download progress (only while a subscribe is not installed yet)
   var stopPolling = function (why) {
      if (!S.polling) { return; }
      S.polling = false;
      if (modsScreenUp()) {   // the Mods screen polls as well; its Back switches it off (and the marker makes sure)
         log(why + ' - Workshop polling left on for the open Mods screen');
         return;
      }
      call('radiant:set_workshop_polling_enabled', false);
      sessionDel(POLLING);
      log(why + ' - Workshop polling off');
   };
   var onPoll = function (polled) {
      if (!S.polling) { return; }
      var done = true, installed = installedState(), i;
      for (i = 0; i < S.items.length; i++) {
         var it = S.items[i];
         if (it.action !== 'subscribe' || it.installed) { continue; }
         var d = polled && has(polled, it.mod.id) ? polled[it.mod.id] : null;
         if (d && Number(d.state) === installed) {
            it.installed = true;
            log(it.mod.name + ' (' + it.mod.id + ') is installed');
         } else if (d && typeof d.download_progress === 'number' && !isNaN(d.download_progress)) {
            // already a percentage: the engine sends floor(downloaded / total * 100 + 0.5) (as the stock Mods screen's
            // updateProgress reads it; stock mod_sync.html's bar takes it for a fraction, its max-width hides that)
            it.progress = Math.max(0, Math.min(100, Math.round(d.download_progress)));
         }
         if (!it.installed) { done = false; }
      }
      render();
      if (done) { stopPolling('every subscribed mod is installed'); }
   };
   var watchGame = function () {   // a game starts while a download runs: polling off (Steam goes on downloading)
      if (!S.polling) { return; }
      if (gameUp()) { stopPolling('a game is loading'); return; }
      setTimeout(watchGame, 1000);
   };
   var startPolling = function () {
      S.polling = true;
      sessionSet(POLLING, '1');
      call('radiant:set_workshop_polling_enabled', true);
      var tr = call('radiant:get_steam_workshop_trace');
      if (tr && typeof tr.progress === 'function') { tr.progress(onPoll); }
      setTimeout(watchGame, 1000);
   };

   // ---- carrying out
   var carryOut = function (list) {
      var ace = aceRuns(), aceComing = false, polls = false, i;
      for (i = 0; i < list.length; i++) { if (list[i].mod.id === ACE_ID && list[i].action === 'subscribe') { aceComing = true; } }
      S.items = [];
      for (i = 0; i < list.length; i++) {
         var m = list[i].mod, it = { mod: m, action: list[i].action, progress: 0, installed: false, needsAce: false };
         if (it.action === 'subscribe') {
            call('radiant:subscribe_to_workshop_item', m.id);
            call('radiant:set_config', 'mods.steam_workshop.' + m.name + '.enabled', true);
            it.needsAce = m.ace && ace === false && !aceComing;
            polls = true;
            log('subscribed to ' + m.name + ' (' + m.id + '), its switch on' + (it.needsAce ? ' (needs ACE, which does not run)' : ''));
         } else {
            call('radiant:unsubscribe_from_workshop_item', m.id);
            log('unsubscribed from ' + m.name + ' (' + m.id + ')');
         }
         S.items.push(it);
      }
      call('radiant:set_config', REQUESTS, {});
      S.phase = 'done';
      showNotice();
      if (polls) { startPolling(); }
   };
   var readRequests = function () {
      call('radiant:get_config', REQUESTS).done(function (o) {
         var list = parse(o ? o[REQUESTS] : undefined);
         if (list === null) { S.phase = 'nothing'; return; }   // nothing asked: no call at all
         if (!list.length) {
            call('radiant:set_config', REQUESTS, {});
            S.phase = 'cleared';
            log('nothing to do - the request key is cleared');
            return;
         }
         var noSteam = function () {
            S.phase = 'no_steam';
            log('Steam is not running - nothing done, the requests stay for the next start');
            showNotice();
         };
         call('radiant:is_steam_present').done(function (r) {
            if (r && r.present) { carryOut(list); } else { noSteam(); }
         }).fail(noSteam);
      }).fail(function () {
         S.phase = 'nothing';
         log('the request key could not be read');
      });
   };
   var begin = function () {   // the title screen has been up 1 s and our hook runs
      if (S.phase !== 'waiting') { return; }
      if (sessionGet(DONE)) { S.phase = 'done_before'; return; }
      S.phase = 'reading';
      sessionSet(DONE, '1');
      call('radiant:get_config', SWITCH).done(function (o) {
         if (switchValue(o ? o[SWITCH] : undefined, true) === false) {
            S.phase = 'off';
            log('switched off (' + SWITCH + ')');
            return;
         }
         readRequests();
      }).fail(readRequests);   // (no answer: the default, on)
   };

   // ---- when: the title screen up for 1 s, then our hook known (the page only, no engine call)
   var watching = false;
   var watch = function () {
      if (watching || S.phase !== 'waiting') { return; }
      watching = true;
      var tries = 0, hookTries = 0;
      var stop = function () { watching = false; };
      var waitHook = function () {
         if (S.phase !== 'waiting' || !titleUp() || gameUp()) { stop(); return; }
         var h = hookState();
         if (h === 'yes') { stop(); begin(); return; }
         if (h === 'no') { S.phase = 'no_hook'; stop(); return; }
         if (++hookTries > 480) { stop(); return; }   // (2 minutes)
         setTimeout(waitHook, 250);
      };
      var poll = function () {
         if (S.phase !== 'waiting' || gameUp()) { stop(); return; }   // a loaded game: not here
         if (titleUp()) {
            setTimeout(function () {
               if (!titleUp() || gameUp()) { stop(); return; }   // gone within 1 s (a load started)
               waitHook();
            }, 1000);
            return;
         }
         if (++tries < 2400) { setTimeout(poll, 250); } else { stop(); }   // (10 minutes)
      };
      poll();
   };
   S.watch = watch;   // (tests)

   // a reload while our polling was on (the Mods screen's Refresh, the title screen's ACE button): switch it off
   if (sessionGet(POLLING) && window.radiant && typeof radiant.call === 'function') {
      sessionDel(POLLING);
      call('radiant:set_workshop_polling_enabled', false);
      log('Workshop polling was left on by the last page - off');
   }
   if (App.StonehearthTitleScreenView && typeof App.StonehearthTitleScreenView.reopen === 'function') {
      App.StonehearthTitleScreenView.reopen({
         didInsertElement: function () {
            this._super.apply(this, arguments);
            Ember.run.scheduleOnce('afterRender', this, watch);
         }
      });
   }
   watch();
})();

// Stonehearth Expanded: a Refresh button on the main menu's Mods screen (1.1 item 10, user 2026-11-28: reload the
// Local / Subscribed / Uploads lists without restarting the game, e.g. after copying a mod into the mods folder or
// subscribing on Steam). Baked into stonehearth.smod as stonehearth/ui/stonehearth_expanded/mods_refresh.js
// (patches\smod_add.txt), loaded by the patched app.js (_shexpBakedUi). Stock UI calls only; no hook needed.
// Why a reload (docs\release_1.1_plan.md item 10): the screen's lists come from radiant:get_all_mods, which answers with
// a copy of the list the engine made at its last module scan; asking again gives the same list. The engine scans the
// mod folders again only when it reloads its modules: radiant:client:return_to_main_menu, the call the stock screen
// itself makes after "The game needs to reload to apply module changes. Reload now?" (and the stock title screen's ACE
// toggle). The game keeps running; the title screen loads again (a few seconds; longer with many mods).
//  - The button sits left of the screen's Back button ("Quit to Main Menu"), in its size, font and padding.
//  - Click: the screen's ticks are noted (sessionStorage, which outlives the page change in both engines), Workshop
//    polling is switched off as the stock Back does, then return_to_main_menu. While a download / upload bar shows,
//    the stock confirm dialog asks first (the screen loses the bar).
//  - After the reload, once the title screen is up: the Mods screen opens again (App.navigate('shell/mods'), the title
//    screen's own Mods button) and every tick noted before is put back, so changes not applied yet stay (nothing is
//    written to the game's settings; Back applies them as before). Mods that are new since have their default tick.
//  - Only the main menu's Mods screen (never in a game: return_to_main_menu would leave it).
// Tests: tools\luarun\tests\mods_refresh_test.html (state in App._shexpModsRefresh).
(function () {
   if (!window.App || App._shexpModsRefresh) { return; }
   var KEY = 'stonehearth_expanded_mods_refresh';
   var REOPEN_WITHIN_MS = 180000;   // a reload slower than this: the Mods screen is not opened again
   var RESTORE_MS = 30000;          // ticks are put back for this long after the Mods screen is up (Workshop rows come late)
   var S = App._shexpModsRefresh = {
      page: String(Date.now()) + '.' + Math.floor(Math.random() * 1e9),   // this page load
      added: 0, refreshed: 0, reopened: 0, restored: 0, phase: '', log: [],
      reloadWaitMs: REOPEN_WITHIN_MS, restoreMs: RESTORE_MS,   // (tests shorten them)
      tick: null, refresh: null
   };
   var note = function (t) { S.log.push(t); if (S.log.length > 50) { S.log.shift(); } console.log('stonehearth_expanded: mods refresh: ' + t); };
   var get = function () { try { return window.sessionStorage.getItem(KEY); } catch (e) { return null; } };
   var put = function (v) { try { window.sessionStorage.setItem(KEY, v); return true; } catch (e) { return false; } };
   var del = function () { try { window.sessionStorage.removeItem(KEY); } catch (e) { } };
   // Our texts in the game's language (stonehearthExpandedText, docs\translation.md); key and English stay string
   // literals (tools\make_expanded_locale.ps1).
   var T = function (key, english, values) {
      if (window.stonehearthExpandedText) { return window.stonehearthExpandedText(key, english, values); }
      return String(english);
   };
   var esc = function (s) { return $('<div></div>').text(s).html(); };
   var inGame = function () { return typeof App.getCurrentScreenName === 'function' && App.getCurrentScreenName() === 'game'; };
   var visible = function (el) { return !!el && el.offsetParent !== null && el.offsetWidth > 0 && el.offsetHeight > 0; };

   // ---- the button
   var place = function ($btn, back) {
      // Left of the Back button, as it is drawn (stock: position absolute, right 8 + margin 20, top 3, padding 6, 17 px)
      var b = back ? window.getComputedStyle(back) : null;
      var px = function (v, d) { var n = parseFloat(v); return isNaN(n) ? d : n; };
      var right = b ? px(b.right, 8) + px(b.marginRight, 20) + back.offsetWidth + 10 : 260;
      $btn.css({
         position: 'absolute', top: b ? b.top : '3px', right: right + 'px', 'margin-right': '0px',
         'font-size': b ? b.fontSize : '17px', padding: b ? b.paddingTop + ' ' + b.paddingRight + ' ' + b.paddingBottom + ' ' + b.paddingLeft : '6px',
         'z-index': b && b.zIndex !== 'auto' ? b.zIndex : 14
      });
   };
   var addButton = function (screen) {
      var $s = $(screen), back = $s.find('.quitButton').get(0) || null;
      var $btn = $s.find('#shexpModsRefreshButton');
      if (!$btn.length) {
         $btn = $('<button id="shexpModsRefreshButton" class="shexpModsRefresh"></button>').text(T('mods_refresh.button', 'Refresh'));
         $btn.attr('title', T('mods_refresh.tooltip', 'Finds mods added or removed since the game started. The mod list reloads ' +
            'and this screen opens again. Changes you haven\'t applied are kept.'));
         var $a = $('<a href="#" id="shexpModsRefresh"></a>').append($btn);
         $a.on('click', function (e) { e.preventDefault(); S.refresh(); return false; });
         var $backA = back ? $(back).closest('a') : $();
         if ($backA.length && $backA.closest('#modsScreen').length) { $backA.after($a); } else { $s.append($a); }
         if ($.fn.tooltipster) { try { $btn.tooltipster(); } catch (e) { } }
         S.added++;
         note('button added' + (back ? '' : ' (no Back button found)'));
      }
      if (!back || back.offsetWidth > 0) { place($btn, back); }   // (each tick while shown: the Back text can change width as fonts load)
      $btn.prop('disabled', S.phase === 'reloading');
   };

   // ---- Refresh
   var ticks = function () {   // the screen's mod checkboxes: typedId -> ticked (the ones the player can change)
      var out = {};
      $('#modsScreen input[type=checkbox]').each(function () {
         if (this.id && !this.disabled) { out[this.id] = !!this.checked; }
      });
      return out;
   };
   var go = function () {
      var screen = document.getElementById('modsScreen');
      if (!screen || inGame() || S.phase === 'reloading') { return; }
      var state = { page: S.page, t: Date.now(), ticks: ticks() };
      if (!put(JSON.stringify(state))) { note('sessionStorage not available - reloading without keeping the ticks'); }
      S.phase = 'reloading'; S.refreshed++;
      $('#shexpModsRefreshButton').prop('disabled', true).text(T('mods_refresh.busy', 'Refreshing...'));
      note('reloading the mod list (' + Object.keys(state.ticks).length + ' ticks noted)');
      radiant.call('radiant:set_workshop_polling_enabled', false);   // as the stock Back does before it leaves
      radiant.call('radiant:client:return_to_main_menu');
      // The page is replaced by the reload. If it is not (the call failed), the button comes back after a while.
      setTimeout(function () {
         if (S.phase !== 'reloading') { return; }
         S.phase = ''; del();
         $('#shexpModsRefreshButton').prop('disabled', false).text(T('mods_refresh.button', 'Refresh'));
         note('no reload happened - button enabled again');
      }, S.reloadWaitMs);
   };
   S.refresh = function () {
      if (S.phase === 'reloading' || inGame() || !document.getElementById('modsScreen')) { return; }
      var busy = $('#modsScreen #progressbar').filter(function () { return visible(this); }).length > 0;
      if (!busy || !(App.StonehearthConfirmView && App.shellView && App.shellView.addView)) { go(); return; }
      // a Workshop download or an upload shows its bar: ask first (the stock confirm dialog; texts set after rendering,
      // not through i18n, where a ':' would read as a namespace)
      var title = T('mods_refresh.confirm_title', 'Refresh the mod list?');
      var text = T('mods_refresh.confirm_text', 'A Workshop download or upload is still running. After a refresh, this screen ' +
                   'won\'t show its progress.');
      var v = App.shellView.addView(App.StonehearthConfirmView, {
         title: '', message: '',
         buttons: [{ label: esc(T('mods_refresh.confirm_ok', 'Refresh')), click: function () { go(); } },
                   { label: esc(T('mods_refresh.confirm_cancel', 'Cancel')) }]
      });
      Ember.run.scheduleOnce('afterRender', v, function () {
         if (this.$()) { this.$('.title').first().text(title); this.$('p').first().html(esc(text)); }
      });
      note('asked first (a download / upload in progress)');
   };

   // ---- after the reload: the Mods screen again, with the noted ticks
   // The note leaves sessionStorage as soon as this page has read it (it lives on in `pending`): a page change while it
   // is restored (the stock Back = return_to_main_menu, or its reload to apply mod changes) must not find it again and
   // reopen the screen with the old ticks (review 2026-12-04: Back within the restore window did that, for up to
   // REOPEN_WITHIN_MS after the Refresh).
   var pending = null, navAt = 0, screenAt = 0, done = {};
   (function () {
      var raw = get(), st = null;
      if (!raw) { return; }
      try { st = JSON.parse(raw); } catch (e) { st = null; }
      if (st && st.page === S.page) { return; }   // (this page's own note: its reload has not happened yet)
      del();
      if (!st) { note('an unreadable refresh note - dropped'); return; }
      if (!(Date.now() - st.t < REOPEN_WITHIN_MS) || !(Date.now() - st.t >= 0)) { note('an old refresh note - dropped'); return; }
      pending = st; S.phase = 'title';
      note('after a refresh: waiting for the title screen');
   })();
   var restore = function () {
      var n = 0;
      $.each(pending.ticks || {}, function (id, ticked) {
         if (done[id]) { return; }
         var el = document.getElementById(id);
         if (!el || el.type !== 'checkbox' || !$(el).closest('#modsScreen').length) { return; }
         done[id] = true;
         if (el.disabled || !!el.checked === !!ticked) { return; }
         el.checked = !!ticked; n++;
      });
      if (n) { S.restored += n; note(n + ' tick(s) put back'); }
   };
   var finish = function (why) { S.phase = ''; pending = null; note(why); };   // (the note already left sessionStorage when read)

   S.tick = function () {
      var screen = document.getElementById('modsScreen');
      if (screen && visible(screen) && !inGame()) { addButton(screen); }   // (a visited Mods screen stays in the page, hidden)
      if (!pending) { return; }
      var now = Date.now();
      if (S.phase === 'title') {
         if (now - pending.t > REOPEN_WITHIN_MS) { finish('the title screen did not come - not reopened'); return; }
         if (screen) { S.phase = 'mods'; screenAt = now; return; }   // (already there)
         var title = document.getElementById('titlescreen');
         if (!visible(title) || typeof App.navigate !== 'function') { return; }
         S.phase = 'navigate'; navAt = now; S.reopened++;
         note('title screen up - opening the Mods screen again');
         App.navigate('shell/mods');
         return;
      }
      if (S.phase === 'navigate') {
         if (screen) { S.phase = 'mods'; screenAt = now; restore(); return; }
         if (now - navAt > 20000) { finish('the Mods screen did not open - given up'); }
         return;
      }
      if (S.phase === 'mods') {
         if (!screen) { finish('left the Mods screen'); return; }
         restore();
         if (now - screenAt > S.restoreMs) { finish('done (' + S.restored + ' tick(s) put back)'); }
      }
   };
   setInterval(S.tick, 250);
   S.tick();
})();

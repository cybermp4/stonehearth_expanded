// Stonehearth Expanded: a pop-up for a multiplayer guest whose game ended (beta 2 feedback M3, 2026-11-25: "When I
// switched to the main menu while in a multiplayer game it took player 2 to the main menu (intended but we should
// include a popup on what happened to the host)"). Baked into stonehearth.smod as stonehearth/ui/stonehearth_expanded/mp_host_left.js
// (patches\smod_add.txt), loaded by the patched app.js (_shexpBakedUi). Stock UI APIs only, nothing is asked of the
// engine. It uses the page's sessionStorage, which outlives the page change from the game to the title screen (both
// engines: the UI's profile lives as long as the game process):
//  - in a game as a guest (App.stonehearthClient.isHostPlayer() === false; in a single-player game the player is the
//    host) the page notes 'stonehearth_expanded_mp_guest';
//  - leaving on purpose goes through radiant.call('radiant:client:return_to_main_menu') (the Esc menu's Main Menu and
//    every other "quit to main menu") or 'radiant:exit' (Exit): those calls note 'stonehearth_expanded_mp_left' first;
//  - when the title screen is up and the page noted a guest game but no purposeful leave, the stock confirm dialog says
//    the multiplayer game ended (the host left it, removed this player, or the connection was lost: the guest's UI
//    cannot tell these apart). Both notes are cleared at the title screen either way, so it shows once.
//  - GitHub #24: when the guest was dropped, the game's own title screen already shows its "Disconnected" pop-up with
//    the reason (title.js: stonehearth.session get_disconnect_reason_command, shown as soon as the title page is made,
//    while it is still black), and then ours came on top once the main menu showed: two messages for one event. The
//    reason is asked here too, as soon as the title page exists (before the player can press its OK, which clears it);
//    when the game has a reason, its pop-up is the one the player sees and ours stays away. Ours is only for a guest
//    game that ended without any reason from the game.
(function() {
   if (!window.App || App._shexpHostLeft) { return; }
   var state = App._shexpHostLeft = { shown: 0 };   // (tests read it and call state.tick)
   var GUEST = 'stonehearth_expanded_mp_guest', LEFT = 'stonehearth_expanded_mp_left';
   var get = function(k) { try { return window.sessionStorage.getItem(k); } catch (e) { return null; } };
   var set = function(k, v) { try { window.sessionStorage.setItem(k, v); } catch (e) { } };
   var del = function(k) { try { window.sessionStorage.removeItem(k); } catch (e) { } };
   // Our texts in the game's language (stonehearthExpandedText, docs\translation.md); key and English stay string
   // literals (tools\make_expanded_locale.ps1).
   var T = function(key, english, values) {
      if (window.stonehearthExpandedText) { return window.stonehearthExpandedText(key, english, values); }
      return String(english);
   };
   var esc = function(s) { return $('<div></div>').text(s).html(); };

   // GitHub #24: the game's own disconnect reason, asked once per title page while a guest game is noted
   var ask = null;
   var titlePage = function() { return $('#titlescreen')[0] || null; };
   var askReason = function(page) {
      var a = ask = { page: page, done: false, reason: '' };
      var finish = function(reason) {
         if (a.done) { return; }
         a.done = true;
         a.reason = (typeof reason === 'string') ? reason : '';
      };
      try {
         var d = (window.radiant && typeof radiant.call_obj === 'function') ?
            radiant.call_obj('stonehearth.session', 'get_disconnect_reason_command') : null;
         if (d && typeof d.done === 'function') {
            d.done(function(r) { finish(r && r.reason); });
            if (typeof d.fail === 'function') { d.fail(function() { finish(''); }); }
            setTimeout(function() { finish(''); }, 5000);   // no answer: decide without it
         } else {
            finish('');
         }
      } catch (e) {
         finish('');
      }
   };

   // leaving on purpose: noted before the call goes out (the page is replaced soon after)
   if (window.radiant && typeof radiant.call === 'function' && !radiant.call._shexpHostLeft) {
      var call = radiant.call;
      radiant.call = function(fn) {
         if (fn === 'radiant:client:return_to_main_menu' || fn === 'radiant:exit') { set(LEFT, '1'); }
         return call.apply(this, arguments);
      };
      radiant.call._shexpHostLeft = true;
   }

   var titleUp = function() { var t = $('#titlescreen'); return t.length > 0 && t.is(':visible') && t.width() > 0 && t.height() > 0; };
   var gameUp = function() {
      if (typeof App.getCurrentScreenName === 'function') { return App.getCurrentScreenName() === 'game'; }
      return !!(App.gameView && App.gameView.$() && App.gameView.$().is(':visible'));
   };

   var showPopup = function() {
      var container = App.shellView;
      if (!(App.StonehearthConfirmView && container && container.addView)) { return false; }
      var title = T('mp_host_left.title', 'Multiplayer game ended');
      var text = T('mp_host_left.text', 'The multiplayer game ended: the host left, removed you, or the connection ' +
                   'was lost.');
      // the stock confirm dialog; the text goes in after rendering, not through i18n (a ':' would read as a namespace)
      var v = container.addView(App.StonehearthConfirmView, { title: '', message: '', buttons: [{ label: T('mp_host_left.ok', 'OK') }] });
      Ember.run.scheduleOnce('afterRender', v, function() {
         if (this.$()) { this.$('.title').first().text(title); this.$('p').first().html(esc(text)); }
      });
      state.shown++;
      console.log('stonehearth_expanded: mp host left: the guest\'s multiplayer game ended without leaving on purpose - pop-up shown');
      return true;
   };

   var tick = state.tick = function() {
      if (gameUp()) {
         var c = App.stonehearthClient;
         if (c && c.gameState && c.gameState.isHostPlayer === false && !get(GUEST)) {
            set(GUEST, '1');
            del(LEFT);   // a new guest game: an older "left on purpose" no longer applies
         }
      } else {
         var page = titlePage();
         if (!page) { return; }
         var guest = get(GUEST), left = get(LEFT);
         if (guest && !left && (!ask || ask.page !== page)) { askReason(page); }
         if (!titleUp() || !(guest || left)) { return; }
         if (guest && !left && ask && !ask.done) { return; }   // the game's answer is on its way (at most 5 s)
         del(GUEST);
         del(LEFT);
         if (guest && !left) {
            if (ask && ask.reason) {
               state.stock = (state.stock || 0) + 1;
               console.log('stonehearth_expanded: mp host left: the game shows its own disconnect pop-up (' + ask.reason + ') - ours not shown');
            } else {
               showPopup();
            }
         }
         ask = null;
      }
   };
   setInterval(tick, 1000);
})();

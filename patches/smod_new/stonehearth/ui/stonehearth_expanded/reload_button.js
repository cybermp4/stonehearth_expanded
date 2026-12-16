// Stonehearth Expanded: "Reload" in the in-game menu (Escape), for modders (user 2026-12-08: "a debug only pause button
// that just reloads the save for modding purposes"; roadmap 1.1 "Debug Reload button for modders").
// It comes with the game's Debug Tools mod (1.1.2, user 2026-12-14: "reload should only appear when debug tools is
// enabled"): there while that mod is enabled on the Mods screen, not there without it, and no setting of its own (the
// Settings entry of 1.1 is gone and its saved value is no longer read). How the page knows: Debug Tools' own interface
// scripts load with the page only while the mod is enabled, and its debug dock defines App.StonehearthDebugDockView (the
// game's ui/debug/debug.js asks the same way). Asked each time the Escape menu opens.
// Shown only to the host while no other player is in the game: App.stonehearthClient.isHostPlayer(), then the presence
// data (stock presence_client.js getPresenceData) has no other player connected or connecting (the states stock
// start_menu.js counts for its player badge). Checked again on the click. A guest never sees it, and nobody else is in
// the game when it loads (a load would end their game). (Not the session server's remote_connections_enabled: in game
// 2026-12-12 it is true in a plain single-player game, so the button never showed.)
// A click saves the game into its own slot, SLOT below (named "Reload (modding)" in the save list; the player's own saves
// are never written), with the same save data as the game's save screen (stock save_view.js _saveGame 161-191), and when
// the save is written loads it through the game's own load path, App.stonehearthClient.showModsMatchModal (the mod list
// check, then radiant:client:load_game; stonehearth_client.js 995-1006). A load starts every mod's scripts and reads
// their JSON again, so changed mod files take effect without the title screen. A failed save leaves the game as it was
// and says so on the button.
// Loaded by the patched app.js (_shexpBakedUi). ES5 only (the Classic interface engine is Chrome 54).
(function () {
   if (window.stonehearthExpandedReload) { return; }

   var SLOT = 'stonehearth_expanded_reload';

   function T(key, english, values) {
      if (window.stonehearthExpandedText) { return window.stonehearthExpandedText(key, english, values); }
      return String(english);
   }

   var R = window.stonehearthExpandedReload = {
      busy: false,        // a reload is under way (one at a time)
      SLOT: SLOT,
      // the game's Debug Tools mod is enabled
      debugTools: function () { return !!(window.App && App.StonehearthDebugDockView); },
      // the save data, as the game's save screen writes it (save_view.js _saveGame); every part read defensively
      saveData: function () {
         var d = new Date();
         var jc = window.App && App.jobController;
         var count = function (name) {
            try { return jc && typeof jc[name] === 'function' ? jc[name]() : 0; } catch (e) { return 0; }
         };
         var gameDate = null, town = '';
         try { gameDate = App.gameView.getDateTime(); } catch (e1) { gameDate = null; }
         try { town = App.stonehearthClient.settlementName(); } catch (e2) { town = ''; }
         return {
            name: T('reload_button.save_name', 'Reload (modding)'),
            town_name: town,
            game_date: gameDate,
            timestamp: d.getTime(),
            time: d.toLocaleString(),
            jobs: { crafters: count('getNumCrafters'), workers: count('getNumWorkers'), soldiers: count('getNumSoldiers') }
         };
      },
      // save into SLOT, then load it; done(ok, reason) for the button and tests
      reload: function (done) {
         var finish = function (ok, reason) { R.busy = false; if (done) { done(ok, reason); } };
         if (R.busy) { return false; }
         if (!window.radiant || !radiant.call || !window.App || !App.stonehearthClient) { return false; }
         R.busy = true;
         radiant.call('radiant:client:save_game', SLOT, R.saveData())
            .done(function () {
               var started = true;
               try { App.stonehearthClient.showModsMatchModal(SLOT); } catch (e) { started = false; }
               finish(started, started ? undefined : 'load');
            })
            .fail(function () { finish(false, 'save'); });
         return true;
      }
   };

   // Show the button for the host of a closed game (stock chat.js's test), else leave it hidden.
   // other players in this game (connected or connecting); -1 when the UI cannot tell (then: no button)
   function otherPlayers() {
      try {
         var S = App.constants.multiplayer.connection_state;
         var me = App.stonehearthClient.getPlayerId();
         var data = App.presenceClient.getPresenceData() || {};
         var n = 0;
         $.each(data, function (id, p) {
            if (id !== me && p && (p.connection_state === S.CONNECTED || p.connection_state === S.CONNECTING)) { n++; }
         });
         return n;
      } catch (e) {
         return -1;
      }
   }
   R.otherPlayers = otherPlayers;

   // the host with nobody else in the game (R.state: the last decision, for the game test)
   function allowed() {
      if (!App.stonehearthClient || typeof App.stonehearthClient.isHostPlayer !== 'function' || !App.stonehearthClient.isHostPlayer()) {
         R.state = 'not host';
         return false;
      }
      var others = otherPlayers();
      if (others !== 0) {
         R.state = others < 0 ? 'players unknown' : 'other players';
         return false;
      }
      R.state = 'shown';
      return true;
   }

   var mixin = {
      didInsertElement: function () {
         this._super.apply(this, arguments);
         var view = this;
         if (!R.debugTools()) { R.state = 'no debug tools'; return; }
         var $save = view.$('#saveButton');
         if (!$save || !$save.length) { return; }
         var $btn = $('<button id="shexpReloadButton" clicksound="stonehearth:sounds:ui:start_menu:small_click"></button>')
               .text(T('reload_button.label', 'Reload'))
               .attr('title', T('reload_button.tooltip', 'Saves this game into its own slot and loads it again, so changed mod files are read again.'))
               .hide();
         $save.after($btn);
         $btn.on('click', function (e) {
            e.preventDefault();
            if (R.busy || $btn.hasClass('disabled')) { return; }
            if (!allowed()) {                              // someone joined while the menu was open
               $btn.addClass('disabled').text(T('reload_button.players', 'Other players are in this game'));
               return;
            }
            $btn.addClass('disabled').text(T('reload_button.saving', 'Saving...'));
            R.reload(function (ok) {
               if (ok) {
                  $btn.text(T('reload_button.loading', 'Loading...'));
               } else if (!view.isDestroying && !view.isDestroyed) {
                  $btn.removeClass('disabled').text(T('reload_button.failed', 'Reload failed'));
               }
            });
         });
         if (allowed()) {
            $btn.show();
            if (view.centerInOverlay) { view.centerInOverlay(); }
         }
      }
   };

   function install() {
      var V = window.App && window.App.StonehearthEscMenuView;
      if (!V || typeof V.reopen !== 'function') { return false; }
      V.reopen(mixin);
      return true;
   }
   if (!install()) {   // (the game's views may load after our baked scripts: wait for the menu's class)
      var tries = 0;
      var again = function () { if (!install() && ++tries < 300) { setTimeout(again, 100); } };
      setTimeout(again, 100);
   }
})();

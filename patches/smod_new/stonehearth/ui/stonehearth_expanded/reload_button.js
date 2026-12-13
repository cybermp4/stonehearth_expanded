// Stonehearth Expanded: "Reload" in the in-game menu (Escape), for modders (user 2026-12-08: "a debug only pause button
// that just reloads the save for modding purposes"; roadmap 1.1 "Debug Reload button for modders").
// OFF by default: Settings > System "Reload button (modding)", saved as mods.stonehearth.stonehearth_expanded_reload_button
// (true / false; the package default is defaults.json reload_button). This PC's choice, read at start and handed over on
// OK (set), so the next Escape menu has it.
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

   var CFG = 'mods.stonehearth.stonehearth_expanded_reload_button';
   var SLOT = 'stonehearth_expanded_reload';

   function T(key, english, values) {
      if (window.stonehearthExpandedText) { return window.stonehearthExpandedText(key, english, values); }
      return String(english);
   }

   // A saved value the way the Settings row reads it (stonehearth_expanded_settings.js switchValue, the server's one rule):
   // off = false / 0 / "0" / "false" / "off", on = true / 1 / "1" / "true" / "on", anything else = the default.
   function switchValue(v, def) {
      if (v === false || v === 0) { return false; }
      if (v === true || v === 1) { return true; }
      if (typeof v === 'string') {
         var s = $.trim(v).toLowerCase();
         if (s === '0' || s === 'false' || s === 'off') { return false; }
         if (s === '1' || s === 'true' || s === 'on') { return true; }
      }
      return def;
   }

   var R = window.stonehearthExpandedReload = {
      on: false,          // the setting (false until the saved value is read)
      def: false,         // the package default (defaults.json reload_button: OFF; this literal only if it cannot be read)
      saved: undefined,   // the saved value as read (undefined: none)
      busy: false,        // a reload is under way (one at a time)
      SLOT: SLOT,
      // the Settings row (onSave) and tests: the new value
      set: function (v) {
         R.saved = v;
         R.on = switchValue(v, R.def) === true;
      },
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
         if (!R.on) { return; }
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

   // The package default, then the saved choice, which always wins over the default.
   var readSaved = function () {
      if (!window.radiant || !radiant.call) { return; }
      radiant.call('radiant:get_config', CFG).done(function (o) {
         var v = o ? o[CFG] : undefined;
         if (R.saved === undefined) { R.set(v === null ? undefined : v); }   // (a Settings OK meanwhile wins)
      }).fail(function () {
         if (R.saved === undefined) { R.set(undefined); }
      });
   };
   $.ajax({ url: '/stonehearth/stonehearth_expanded/defaults.json', dataType: 'json', cache: false })
      .done(function (d) { if (d && typeof d.reload_button === 'boolean') { R.def = d.reload_button; } })
      .always(readSaved);
})();

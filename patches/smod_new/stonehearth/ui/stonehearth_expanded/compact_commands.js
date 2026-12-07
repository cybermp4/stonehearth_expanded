// Stonehearth Expanded: compact command buttons (Public release 1.0 item 16; the layout of the user's own Combat
// Expansion mod, cy_weapon_expansion ui/game/unit_frame, the user's code). Settings > Gameplay "Compact command buttons"
// (ON by default, user 2026-12-05: defaults.json compact_commands; saved as
// mods.stonehearth.stonehearth_expanded_compact_commands, true / false, and a saved value always wins over the default:
// a player who saved Off keeps Off; this PC only, applies at once). With it on, the unit frame of a hearthling of this
// player (any job: worker, crafter, soldier) with MORE than 4 command buttons draws them smaller (38 px instead of 54)
// in rows: 5-6 buttons -> rows of 3, 7 or more -> rows of 4 (with ACE a command group counts as one button, as it is
// drawn as one);
// 4 or fewer stay in the base game's one row (user 2026-12-05: "more than 4 ... for all hearthlings not just combat
// fighters"). Every other unit frame (another player's units, monsters, animals and pets, items, parties), and every
// frame while the setting is off, keeps the base game's one row of full-size buttons.
//  - the stock frame (#commandButtons > one .inlineBlock view per command) and ACE's (#commandButtons >
//    #commandOverflowWrapper, groups) - told apart by the markup; the layout itself is compact_commands.less;
//  - the classes are set at once (in the observer), before the frame measures its width after the render (stock and
//    ACE _updateUnitFrameWidth, afterRender), and a frame whose layout flipped is measured again (ACE: its
//    _resetCommandsWidthCheck first, so the narrower block is placed and never trimmed);
//  - Combat Expansion installed: its own unit frame draws combat units (is_combat_class) compact itself
//    (_updateCompactCommands, classes cy-compact; 4 or more buttons, its own rule) and this script stands down for
//    those; its frame leaves every other unit in the single row, and those hearthlings get ours as on any ACE frame
//    (both decide from the same is_combat_class flag, so a unit never gets both). The Settings row says so (modFrame).
// Loaded by the patched app.js (_shexpBakedUi). ES5 only (the Classic interface engine is Chrome 54).
(function () {
   if (window.stonehearthExpandedCompactCommands) { return; }

   var CFG = 'mods.stonehearth.stonehearth_expanded_compact_commands';
   var MIN_BUTTONS = 5;   // more than 4
   var CLASSES = 'shexpCompact shexpCmdStock shexpCmdAce shexpCols3 shexpCols4';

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

   var C = window.stonehearthExpandedCompactCommands = {
      on: false,          // the setting (false until the saved value is read: a player who saved Off never sees a flash)
      def: true,          // the package default (defaults.json compact_commands: ON; this literal only if it cannot be read)
      saved: undefined,   // the saved value as read (undefined: none)
      views: [],          // unit frames in the page
      standDownSaid: false,
      // the Settings row (onSave) and tests: the new value, applied to every unit frame at once
      set: function (v) {
         C.saved = v;
         C.on = switchValue(v, C.def) === true;
         C.refresh();
      },
      refresh: function () {
         var run = function () { C.views.slice().forEach(function (view) { shape(view); }); };
         if (window.Ember && Ember.run) { Ember.run(run); } else { run(); }
      },
      // Combat Expansion's unit frame (it has its own compact layout for combat units, _updateCompactCommands)
      modFrame: function () {
         var V = window.App && App.StonehearthUnitFrameView;
         try { return !!(V && typeof V.proto === 'function' && typeof V.proto()._updateCompactCommands === 'function'); }
         catch (e) { return false; }
      },
      columns: function (count) { return count <= 6 ? 3 : 4; }
   };

   // A hearthling of this player: owned by this client's player, with a job, and not an NPC job (ACE's own rule for
   // the promotion click, _canPromoteSelectedEntity). Not: another player's units, monsters and goblins (their own
   // players; NPC jobs), animals and pets, items and parties (no job component).
   function citizen(view) {
      var me = window.App && App.stonehearthClient && App.stonehearthClient.getPlayerId ? App.stonehearthClient.getPlayerId() : null;
      if (!me || view.get('model.player_id') != me) { return false; }   // another player's, or nobody's
      if (!view.get('model.stonehearth:job')) { return false; }   // an animal, a pet, an item, a party
      var jobs = window.App && App.jobConstants, job = jobs && jobs[view.get('model.stonehearth:job.job_uri')];
      if (job && job.description && job.description.is_npc_job) { return false; }   // an NPC job
      return true;
   }
   C.citizen = citizen;   // tests

   // The frame's layout for its current unit: compact or not, and how many columns.
   function shape(view) {
      if (!view || view.isDestroyed || view.isDestroying || !view.$) { return; }
      var el = view.$('#commandButtons');
      if (!el || !el.length) { return; }   // (not drawn yet: didInsertElement calls again)
      var ace = el.children('#commandOverflowWrapper').length > 0;
      var list = ace ? view.get('groupedCommands') : view.get('commands');
      var count = (list && list.length) || 0;
      var combat = !!view.get('model.stonehearth:job.curr_job_controller.is_combat_class');
      var modOwns = typeof view._updateCompactCommands === 'function' && combat;   // Combat Expansion's frame draws it
      if (modOwns && !C.standDownSaid) {
         C.standDownSaid = true;
         console.log('stonehearth_expanded: compact command buttons: Combat Expansion\'s unit frame draws combat units compact itself, ours stands down for them');
      }
      var compact = C.on && !modOwns && count >= MIN_BUTTONS && citizen(view);
      var want = compact ? 'shexpCompact ' + (ace ? 'shexpCmdAce' : 'shexpCmdStock') + ' shexpCols' + C.columns(count) : '';
      var have = $.grep(CLASSES.split(' '), function (c) { return el.hasClass(c); }).join(' ');
      if (have === want) { return; }
      el.removeClass(CLASSES);
      if (want) { el.addClass(want); }
      // measure the frame again with the new block (ACE: forget the width it measured, which trims the block)
      if (ace && typeof view._resetCommandsWidthCheck === 'function' && typeof view._updateUnitFrameWidth === 'function') {
         view._resetCommandsWidthCheck();
         view._updateUnitFrameWidth(true);
      } else if (typeof view._updateUnitFrameWidth === 'function') {
         view._updateUnitFrameWidth();
      }
   }
   C.shape = shape;   // tests

   var mixin = {
      // (a path observer also fires when a part of its chain changes: a job or a whole model arriving later is seen)
      _shexpCompactCommands: function () {
         shape(this);
      }.observes('commands', 'groupedCommands', 'model.player_id',
                 'model.stonehearth:job.job_uri', 'model.stonehearth:job.curr_job_controller.is_combat_class'),

      didInsertElement: function () {
         this._super.apply(this, arguments);
         if ($.inArray(this, C.views) < 0) { C.views.push(this); }
         shape(this);
      },

      willDestroyElement: function () {
         var i = $.inArray(this, C.views);
         if (i >= 0) { C.views.splice(i, 1); }
         this._super.apply(this, arguments);
      }
   };

   function install() {
      var V = window.App && window.App.StonehearthUnitFrameView;
      if (!V || typeof V.reopen !== 'function') { return false; }
      V.reopen(mixin);
      return true;
   }
   if (!install()) {   // (the game's, ACE's and mods' unit frames load before our baked scripts; this is only a fallback)
      var tries = 0;
      var again = function () { if (!install() && ++tries < 300) { setTimeout(again, 100); } };
      setTimeout(again, 100);
   }

   // The package default, then the saved choice, which always wins over the default (only nothing saved, or a value that
   // is no switch value, gives the default; a frame drawn before they arrive is shaped again then).
   var readSaved = function () {
      if (!window.radiant || !radiant.call) { return; }
      radiant.call('radiant:get_config', CFG).done(function (o) {
         var v = o ? o[CFG] : undefined;
         if (C.saved === undefined) { C.set(v === null ? undefined : v); }   // (a Settings OK meanwhile wins)
      }).fail(function () {
         if (C.saved === undefined) { C.set(undefined); }   // (no answer: the default, as the Settings row shows it)
      });
   };
   $.ajax({ url: '/stonehearth/stonehearth_expanded/defaults.json', dataType: 'json', cache: false })
      .done(function (d) { if (d && typeof d.compact_commands === 'boolean') { C.def = d.compact_commands; } })
      .always(readSaved);
})();

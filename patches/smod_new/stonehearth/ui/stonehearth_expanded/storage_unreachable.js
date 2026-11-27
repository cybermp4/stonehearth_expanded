// Stonehearth Expanded: the storage window says when nobody can reach the storage (stonehearth_expanded_bugfix
// unreachable_storage_warning, AOC list C13; user decision 2026-11-26: only in the storage's own window). The server sets
// the storage component's field shexp_unreachable while no hearthling can stand next to the storage (the same engine
// question the restock errands ask) and removes it once one can. This adds one line above the window's footer while the
// field is set: App.StonehearthStockpileView, the window of every public storage, stock's and ACE's (ACE replaces the
// file; both have #stockpileWindow > .window > .footer). Text through our T() (docs\translation.md). Nothing else in the
// window changes.
// BETA 3 DOES NOT LOAD THIS FILE (2026-11-27): it is neither in app.js _shexpBakedUi nor in patches\smod_add.txt. The one
// in-game look (runs\_storage_check\20261127_055937, ACE window, Modern UI) showed the storage window's frame blank (no
// title, tabs or footer) with this script loaded; without a control run it is not known whether this script caused it.
// The warning's Lua switch is off in Beta 3 too, so the line had nothing to show. Next update: a storage-window UI check
// with a control (stock smods, original Lua DLL) and the UI console read, then it is listed again.
(function () {
   if (window.stonehearthExpandedStorageUnreachable) { return; }
   window.stonehearthExpandedStorageUnreachable = true;

   function T(key, english, values) {
      if (window.stonehearthExpandedText) { return window.stonehearthExpandedText(key, english, values); }
      return String(english).replace(/__([A-Za-z0-9_]+)__/g, function (m, k) { return values && values[k] !== undefined ? String(values[k]) : m; });
   }

   var LINE = 'shexpUnreachable';
   var FIELD = 'model.stonehearth:storage.shexp_unreachable';

   var mixin = {
      _shexpUnreachableShow: function () {
         var win = this.$ ? this.$('#stockpileWindow > .window') : null;
         if (!win || !win.length) { return; }   // (not drawn yet: didInsertElement calls again)
         var on = this.get(FIELD) === true;
         var line = win.children('.' + LINE);
         if (on && !line.length) {
            line = $('<div></div>').addClass(LINE)
               .css({ color: '#ff8b8b', 'text-align': 'center', padding: '4px 10px' })
               .text(T('storage.unreachable', 'Nobody can reach this storage'));
            var footer = win.children('.footer');
            if (footer.length) { footer.first().before(line); } else { win.append(line); }
         } else if (!on && line.length) {
            line.remove();
         }
      }.observes(FIELD),

      didInsertElement: function () {
         this._super.apply(this, arguments);
         this._shexpUnreachableShow();
      }
   };

   function install() {
      var V = window.App && window.App.StonehearthStockpileView;
      if (!V || typeof V.reopen !== 'function') { return false; }
      V.reopen(mixin);
      return true;
   }
   if (!install()) {   // (the game's and ACE's views load before our baked scripts; this is only a fallback)
      var tries = 0;
      var again = function () { if (!install() && ++tries < 300) { setTimeout(again, 100); } };
      setTimeout(again, 100);
   }
})();

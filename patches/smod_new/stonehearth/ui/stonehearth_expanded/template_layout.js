// Stonehearth Expanded: template grid and folders (Public release 1.0 item 36; the template list layout of the user's
// own Building Expansion mod, cy_build_expansion ui/game/modes/build_mode/building_designer_3/template_list +
// ui/cy_template_folders, the user's code). Settings > Gameplay "Template grid and folders" (ON by default since 2026-12-06:
// defaults.json template_layout; saved as mods.stonehearth.stonehearth_expanded_template_layout, true / false, and a
// saved value always wins over the default; this PC only, applies at once). With it on, the building designer's
// template list (the build menu's Templates button) is a wide panel (800 px, at the right edge of the build menu) that
// shows the templates as tiles, 6 to a row (picture on top, name and source below), sorted into folders: your own
// saved templates, the base game's, then one per mod or kingdom, A-Z. A click on a folder's title opens or closes it
// (yours start open, the others closed; kept while the game runs); while a search is typed every folder with a match
// is open; a folder whose templates are all hidden (the search, the town tier, the kingdom or a job lock: the list's
// own filter) is not shown, and the number after a folder's name counts the templates it shows.
//  - No file of the game is replaced: the base game's template list (template_list.html / .js / .less; ACE does not
//    change it) stays as it is. This script adds a class to #templateListRoot (the grid: template_layout.less), and in
//    #templateList one folder title per folder plus a CSS order and a class on each template tile: the tiles stay
//    where Ember drew them and the flex order puts them under their folder's title. It is redone after every run of
//    the list's own filter (_filterTemplates: after a new list, a sort, a search, a tier / kingdom / job change) and
//    when the setting changes. Off: all of it is taken away again (the base game's list).
//  - Building Expansion installed: it replaces the list's html and stylesheet with this same layout and adds the
//    folders itself (its cy_template_folders.js reopens the view: _cyBuildGroups). Ours stands down for it (nothing of
//    ours on the list, one console line) and the Settings row says so (modLayout). Its own folder of your templates
//    is called "All Templates"; ours says "Your Templates" (the base game's name for them).
// Loaded by the patched app.js (_shexpBakedUi). ES5 only (the Classic interface engine is Chrome 54).
(function () {
   if (window.stonehearthExpandedTemplateLayout) { return; }

   var CFG = 'mods.stonehearth.stonehearth_expanded_template_layout';
   var ROOT = 'shexpTplLayout';     // on #templateListRoot: the grid (template_layout.less)
   var TILE = 'shexpTplTile';       // on a template tile while ours is on (its folder: the inline CSS order)
   var FOLDED = 'shexpTplFolded';   // a tile in a closed folder
   var HEAD = 'shexpTplHead';       // a folder's title (ours, in #templateList)
   var CLOSED = 'shexpTplClosed';   // ... of a closed folder
   var EMPTY = 'shexpTplEmpty';     // ... of a folder that shows no template
   var YOURS = '__shexp_yours', BASE_GAME = '__shexp_base_game';

   function T(key, english, values) {
      if (window.stonehearthExpandedText) { return window.stonehearthExpandedText(key, english, values); }
      return String(english).replace(/__([A-Za-z0-9_]+)__/g, function (m, k) { return values && values[k] !== undefined ? String(values[k]) : m; });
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

   // Which folders are open, shared by every template list (kept while the game runs, as the mod's): yours open, the
   // others closed until clicked.
   var open = {};
   open[YOURS] = true;

   var C = window.stonehearthExpandedTemplateLayout = {
      on: false,          // the setting (false until the saved value is read)
      def: true,          // the package default (defaults.json template_layout: ON, user 2026-12-06; this literal only if it cannot be read)
      saved: undefined,   // the saved value as read (undefined: none)
      views: [],          // template lists in the page
      standDownSaid: false,
      // the Settings row (onSave) and tests: the new value, applied to every template list at once
      set: function (v) {
         C.saved = v;
         C.on = switchValue(v, C.def) === true;
         C.refresh();
      },
      refresh: function () {
         var run = function () { C.views.slice().forEach(function (view) { apply(view); }); };
         if (window.Ember && Ember.run) { Ember.run(run); } else { run(); }
      },
      // Building Expansion's template list (its folders script reopens the view with _cyBuildGroups)
      modLayout: function () {
         var V = window.App && App.StonehearthBuildingTemplateListView;
         try { return !!(V && typeof V.proto === 'function' && typeof V.proto()._cyBuildGroups === 'function'); }
         catch (e) { return false; }
      }
   };

   // A source's name for its folder title, the mod's rule: "stonehearth:kingdoms.rayyas_children" -> "Rayyas Children".
   function prettify(modName) {
      var s = String(modName);
      var cut = Math.max(s.lastIndexOf(':'), s.lastIndexOf('.'));
      if (cut >= 0) { s = s.substring(cut + 1); }
      s = s.replace(/_/g, ' ').trim();
      return s.replace(/\b\w/g, function (c) { return c.toUpperCase(); }) || String(modName);
   }
   C.prettify = prettify;   // tests

   // A template's folder: yours (a template you saved: the list shows its delete button), the base game's (no source),
   // or its mod's / kingdom's. From the list's data; from the tile itself if the data has no entry for it.
   function folderOf(tile, data) {
      var deletable, modName;
      if (data) {
         deletable = !data.deleteStyle;
         modName = data.modName;
      } else {
         deletable = !/hidden/.test(tile.children('.templateDeleteButton').attr('style') || '');
         modName = tile.attr('data-mod_name');
      }
      if (deletable) { return YOURS; }
      return modName ? String(modName) : BASE_GAME;
   }
   function folderName(key) {
      if (key === YOURS) { return T('template_layout.your_templates', 'Your Templates'); }
      if (key === BASE_GAME) { return T('template_layout.base_game', 'Stonehearth'); }
      return prettify(key);
   }
   function rank(key) { return key === YOURS ? 0 : key === BASE_GAME ? 1 : 2; }

   function clear(root, list) {
      root.removeClass(ROOT);
      list.children('.' + HEAD).remove();
      list.children('.' + TILE).removeClass(TILE + ' ' + FOLDED).css('order', '');
   }

   // The list's layout for the setting and its current templates.
   function apply(view) {
      if (!view || view.isDestroyed || view.isDestroying || !view.$) { return; }
      var root = view.$('#templateListRoot'), list = view.$('#templateList');
      if (!root || !root.length || !list || !list.length) { return; }   // (not drawn yet: didInsertElement calls again)
      var modOwns = typeof view._cyBuildGroups === 'function';   // Building Expansion's list: its own layout and folders
      if (modOwns && !C.standDownSaid) {
         C.standDownSaid = true;
         console.log('stonehearth_expanded: template grid and folders: Building Expansion draws the template list itself, ours stands down');
      }
      if (!C.on || modOwns) { clear(root, list); return; }
      root.addClass(ROOT);

      // the tiles' folders; inside a folder the list's own order (the sort the player picked)
      var byFile = {};
      $.each(view.get('templates') || [], function (i, t) { if (t && t.fileName !== undefined) { byFile[String(t.fileName)] = t; } });
      var folders = {}, keys = [];
      list.children('.template').each(function () {
         var tile = $(this), key = folderOf(tile, byFile[String(tile.attr('data-file_name'))]);
         if (!folders[key]) { folders[key] = { name: folderName(key), tiles: [] }; keys.push(key); }
         folders[key].tiles.push(this);
      });
      // folders: yours, the base game's, then the mods' and kingdoms' A-Z
      keys.sort(function (a, b) {
         if (rank(a) !== rank(b)) { return rank(a) - rank(b); }
         var na = folders[a].name.toLowerCase(), nb = folders[b].name.toLowerCase();
         return na < nb ? -1 : na > nb ? 1 : a < b ? -1 : a > b ? 1 : 0;
      });

      // while a search is typed every folder with a match is open
      var searching = $.trim(String(view.$('.searchInput').val() || '')).length > 0;
      list.children('.' + HEAD).remove();
      $.each(keys, function (i, key) {
         var folder = folders[key], shown = 0;
         $.each(folder.tiles, function (j, el) { if (el.style.display !== 'none') { shown++; } });   // (the list's filter hides with display: none)
         var isOpen = searching || !!open[key];
         var head = $('<div></div>').addClass(HEAD).attr('data-shexp-folder', key).css('order', String(2 * i))
            .toggleClass(CLOSED, !isOpen).toggleClass(EMPTY, shown === 0);
         head.append($('<span class="shexpTplArrow"></span>'), document.createTextNode(' '),
                     $('<span class="shexpTplName"></span>').text(folder.name), document.createTextNode(' '),
                     $('<span class="shexpTplCount"></span>').text('(' + shown + ')'));
         list.append(head);
         $(folder.tiles).addClass(TILE).css('order', String(2 * i + 1)).toggleClass(FOLDED, !isOpen);
      });
   }
   C.apply = apply;   // tests

   var mixin = {
      // (the list's filter runs after every new list, sort, search and tier / kingdom / job change)
      _filterTemplates: function () {
         var r = this._super.apply(this, arguments);
         apply(this);
         return r;
      },

      // (a new list without a filter run after it: once it is drawn)
      _shexpTemplateLayout: function () {
         Ember.run.scheduleOnce('afterRender', this, '_shexpTemplateLayoutApply');
      }.observes('templates'),

      _shexpTemplateLayoutApply: function () {
         apply(this);
      },

      didInsertElement: function () {
         this._super.apply(this, arguments);
         var view = this;
         if ($.inArray(view, C.views) < 0) { C.views.push(view); }
         var list = view.$('#templateList');
         if (list && list.length) {
            list.on('click.shexpTpl', '.' + HEAD, function (e) {
               var key = $(this).attr('data-shexp-folder');
               open[key] = !open[key];
               apply(view);
               radiant.call('radiant:play_sound', { track: 'stonehearth:sounds:building_select_menu' });
               e.preventDefault();
               e.stopPropagation();
            });
         }
         apply(view);
      },

      willDestroyElement: function () {
         var i = $.inArray(this, C.views);
         if (i >= 0) { C.views.splice(i, 1); }
         var list = this.$ ? this.$('#templateList') : null;
         if (list && list.length) { list.off('click.shexpTpl'); }
         this._super.apply(this, arguments);
      }
   };

   function install() {
      var V = window.App && window.App.StonehearthBuildingTemplateListView;
      if (!V || typeof V.reopen !== 'function') { return false; }
      V.reopen(mixin);
      return true;
   }
   if (!install()) {   // (the game's and mods' template list loads before our baked scripts; this is only a fallback)
      var tries = 0;
      var again = function () { if (!install() && ++tries < 300) { setTimeout(again, 100); } };
      setTimeout(again, 100);
   }

   // The package default, then the saved choice, which always wins over the default (only nothing saved, or a value
   // that is no switch value, gives the default; a list drawn before they arrive is redone then).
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
      .done(function (d) { if (d && typeof d.template_layout === 'boolean') { C.def = d.template_layout; } })
      .always(readSaved);
})();

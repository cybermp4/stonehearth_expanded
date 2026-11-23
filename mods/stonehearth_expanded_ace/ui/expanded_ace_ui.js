// stonehearth_expanded_ace: fixes for ACE's own UI files (Workshop ACE 0.9.6.21b), the UI part of this mod. Loaded by
// this mod's manifest "ui" list. Nothing runs before every UI file of every mod has loaded (App.waitForGameLoad), so the
// order of the mods in the manifest list does not matter. Each fix:
//   - checks the exact ACE functions it replaces or wraps (length + FNV-1a hash of the source text, CR removed): after an
//     ACE update a changed function makes the fix stand down;
//   - has a switch in user_settings.json: mods.stonehearth.shperf_<name>, read by the one rule of all our mods (pre-beta
//     review 2026-11-22): off = false / 0 / "0" / "false" / "off", on = true / 1 / "1" / "true" / "on", unset = the
//     default, anything else = the default with a console line (U.switchOn). Every fix is on by default (guard: true);
//   - writes its state to ShperfAceUi.status[<name>] ('applied', 'off (...)' or 'NOT applied: <why>') and to the console;
//     ShperfAceUi.counts[<name>] counts what it did, for the in-game check (tools\aoc_fixes_game_test.ps1).
// The fixes (PATCH numbers continue the server file's list, see patch_numbers.md):
//   component_panel_traces PATCH 56 (on by default; AOC list V-941, catalogue B5): ACE's component panel never let go of a trace.
//                          Its _destroyTraces read the global "self" (the window) instead of the view, so every selection
//                          left the old entity's traces running for the rest of the session (and their late updates
//                          wrote the old entity's data into the panel), and every update of the selected entity started
//                          one more trace of its component-info object. Now the view's traces are destroyed on every new
//                          selection and the component-info object is traced again only when its address changes.
//   save_list_hidden       PATCH 57 (on by default; AOC list V-216 / V-810, catalogue B5): the in-game save list rebuilt all of
//                          its rows (~0.5 s with ~200 saves) after every autosave while nobody looked at it, and twice
//                          after each load (once from init, once when inserted). Now the list made while it is hidden is
//                          kept and drawn when the window opens, and the refresh in init is left out (the one at insert
//                          follows at once). The save calls, the old-autosave clean-up and the open window are unchanged.
//   roster_row_destroyed   PATCH 58 (error guard, on; AOC list V-1149, catalogue B6): a click on an embark roster row
//                          whose view (or the roster around it) had no element any more raised a TypeError in
//                          _selectRow. Those calls now return before the first line that would fail.
//   stockpile_window_teardown PATCH 59 (error guard, on; AOC list V-1150, catalogue B6): three errors of ACE's storage
//                          window: closing it raised when one of its item palettes (or its grid / buttons) was never made,
//                          and the rest of the close was skipped; a workshop that finished loading after the window closed
//                          wrote into the cleared workshop list; the tab restore queued for after a render ran on a closed
//                          window. A missing palette is now skipped at close, and the other two calls return on a closed
//                          window.
//   interaction_picker_once PATCH 60 (on by default; AOC list V-736, catalogue B4): a second click on "assign owner" of a
//                          periodic-interaction object (ACE) before the server answered the first made a second people
//                          picker. Clicks while that answer is on its way are now ignored.
//   bulletin_dialog_prune  PATCH 61 (on by default; AOC list V-745, catalogue B4): the bulletin board kept every dialog the
//                          player switched away from (hidden, with its trace) for good, also after its bulletin left the
//                          board, and reused a kept dialog even after it was destroyed (the bulletin then did not open).
//                          Kept dialogs of removed bulletins are now destroyed, and a destroyed one is not reused.
//   appeal_tab_click_once  PATCH 62 (on by default; AOC list V-759, catalogue B4): the character sheet, reused for each
//                          hearthling, bound one more click handler on its appeal tab per hearthling shown (each sent
//                          the "item preferences seen" call). The earlier handler is now removed first.
//   start_menu_animation_once PATCH 63 (on by default; AOC list V-513, catalogue B4): every opening of a start-menu group
//                          bound one more "hide at the end of the closing animation" handler on every menu group. The
//                          earlier one is now removed first.
//   mods_list_fresh        PATCH 64 (on by default; AOC list V-758, catalogue B4): the mods screen's installed-mods map was
//                          shared by every opening and never cleared, and an older answer could replace a newer one.
//   appeal_seen_on_open    PATCH 72 (on by default; the user's play test 2026-11-22): the character sheet's "new item
//                          preference" pip on the appeal tab is cleared when the sheet shows a hearthling (opening it or
//                          switching to another one), not only when the appeal tab is clicked.
//   is_material_guard      PATCH 85 (error guard, on; AOC list V-1272): a click on a shop's wanted material raised a
//                          TypeError at a listed item without materials (another mod's) or without catalog data, and
//                          selected nothing. Such items are now no match. (Our baked radiant object.js guards
//                          radiant.isMaterial itself, same switch.)
//   promotion_tree_no_date PATCH 86 (error guard, on; AOC list V-1246): the promotion window raised a TypeError at every
//                          redraw while the game date was not known yet. The date stays empty until it is known.
//   task_manager_chart_paragraphs PATCH 87 (on by default; AOC list V-726): every opening of the processing meter's
//                          details left two empty paragraphs behind. They are removed before the charts are drawn again.
//   save_view_unbind       PATCH 88 (on by default; AOC list V-725): every save window kept a handler on the page window
//                          (and so itself) after it was destroyed. That handler is unbound at destroy.
//   settlement_biome_trace PATCH 89 (on by default; AOC 0.97.8 list): the settlement screen kept the trace of each biome
//                          shown before. It is ended when the next one is traced (the stock destroy ends the last one).
//   cost_list_hidden       PATCH 78 (on by default; AOC list V-1258): the build menu's cost list (made hidden at load with
//                          the building designer) traced the usable-item tracker from load on, so every change of the
//                          town's items went to the page as JSON even if build mode never opened, and again after the
//                          designer had been opened and closed (closing sends the list no becameHidden). Now it is traced
//                          only while the list shows: not at load, and a closed list's trace ends at its next update; the
//                          same fix is in our stonehearth.smod for the stock file.
(function () {
   var U = window.ShperfAceUi = window.ShperfAceUi || {};
   if (U.loaded) { console.log('stonehearth_expanded_ace ui: already loaded, this copy does nothing'); return; }
   U.loaded = true;
   U.status = {};
   U.counts = {};
   var fixes = [];

   // source fingerprint of a function: "<length>/<FNV-1a 32 hex>" of its text without CRs (ACE's files are CRLF). Ember
   // wraps methods that call _super; the wrapped function is the one written in the file.
   U.srcPrint = function (fn) {
      if (typeof fn !== 'function') { return 'missing'; }
      var s = String(fn.wrappedFunction || fn).replace(/\r/g, ''), h = 0x811c9dc5;
      for (var i = 0; i < s.length; i++) {
         h ^= s.charCodeAt(i);
         h = (h + ((h << 1) + (h << 4) + (h << 7) + (h << 8) + (h << 24))) >>> 0;
      }
      return s.length + '/' + ('0000000' + h.toString(16)).slice(-8);
   };

   function note(name, text) {
      U.status[name] = text;
      console.log('stonehearth_expanded_ace ui: ' + name + ': ' + text);
   }
   // the switch rule (see the top of this file): true / false for a setting, `dflt` when unset or not a switch value
   U.switchOn = function (key, value, dflt) {
      if (value === undefined || value === null) { return dflt; }
      var s = typeof value === 'string' ? value.replace(/^\s+|\s+$/g, '').toLowerCase() : value;
      if (s === false || s === 0 || s === '0' || s === 'false' || s === 'off') { return false; }
      if (s === true || s === 1 || s === '1' || s === 'true' || s === 'on') { return true; }
      var shown;
      try { shown = JSON.stringify(value); } catch (e) { shown = String(value); }
      console.log('stonehearth_expanded_ace ui: setting ' + key + ' = ' + shown + ' is not a switch value (off: false / 0 / ' +
            '"0" / "false" / "off"; on: true / 1 / "1" / "true" / "on"); its default (' + (dflt ? 'on' : 'off') + ') is used');
      return dflt;
   };
   function count(name, what) {
      var c = U.counts[name] = U.counts[name] || {};
      c[what] = (c[what] || 0) + 1;
   }

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 56 component_panel_traces (V-941): ACE ui/game/component_info/component_info.js, App.ComponentInfoView
   fixes.push({
      name: 'component_panel_traces', guard: true, cls: 'ComponentInfoView',
      expect: { _destroyTraces: '394/4f4e4063', _onEntitySelected: '1508/bc05b3dd' },
      install: function (C, P, name) {
         // the component-info trace of the selected entity: one RadiantTrace per address
         var dropInfo = function (view) {
            var info = view._shperfInfo;
            view._shperfInfo = null;
            view.selectedEntityInfoTrace = null;
            if (info && info.tracer) { info.tracer.destroy(); count(name, 'info trace ended'); }
         };
         C.reopen({
            _destroyTraces: function () {
               var view = this;
               dropInfo(view);
               if (view._tracer) {
                  view._tracer.destroy();   // ends the entity trace (and anything traced through it)
                  view._tracer = null;
                  count(name, 'entity trace ended');
               }
               view.selectedEntityTrace = null;   // a jQuery Deferred (no destroy of its own)
            },

            _onEntitySelected: function (e) {
               var view = this;
               var entity;
               view._destroyTraces();
               if (e) {
                  entity = e.selected_entity;
                  view.selectedEntity = entity;
               } else {
                  entity = view.selectedEntity;
               }
               if (!entity || !window._componentInfoShown) {   // as ACE: hidden, and told once there is no info
                  view.hide();
                  if (entity) {
                     $(top).trigger('selection_has_component_info_changed', { has_component_info: false });
                  }
                  return;
               }
               var tracer = new RadiantTrace();
               view._tracer = tracer;
               count(name, 'entity trace started');
               view.selectedEntityTrace = tracer.traceUri(entity, {})
                  .progress(function (result) {
                     if (view.isDestroying || view.isDestroyed || view._tracer !== tracer) {
                        return;   // a trace of an earlier selection (only until its destroy reaches it)
                     }
                     view.set('selectedGeneral', result);
                     var infoUri = result['stonehearth_ace:component_info'];
                     if (!infoUri) {
                        dropInfo(view);
                        view.set('selectedDetails', {});
                        return;
                     }
                     var info = view._shperfInfo;
                     if (info && info.uri === infoUri) {
                        // the same component-info object: ACE traced it again here, and the new trace's first answer
                        // re-ran _updateData with the entity's new component list; do that run directly
                        if (info.answered) {
                           count(name, 'entity update, info kept');
                           view._updateData();
                        }
                        return;
                     }
                     dropInfo(view);
                     info = view._shperfInfo = { uri: infoUri, tracer: new RadiantTrace(), answered: false };
                     count(name, 'info trace started');
                     view.selectedEntityInfoTrace = info.tracer.traceUri(infoUri, {})
                        .progress(function (compResult) {
                           if (view.isDestroying || view.isDestroyed || view._shperfInfo !== info) {
                              return;
                           }
                           info.answered = true;
                           view.set('selectedDetails', compResult.components || {});
                        });
                  })
                  .fail(function (err) {
                     console.log(err);
                  });
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 57 save_list_hidden (V-216 / V-810): ACE ui/game/save_view/save_view.js, App.SaveView
   fixes.push({
      name: 'save_list_hidden', guard: true, cls: 'SaveView',
      expect: { init: '488/a1ebcf1b', didInsertElement: '165/4fabc48d', show: '115/bd96903a', refreshSavesList: '1370/57f560cf',
                _setSaves: '137/48f0ad63', _formatSaves: '1356/58dfa993' },
      install: function (C, P, name) {
         var hidden = function (view) {
            return !!view.$() && view.get('isVisible') === false;   // in the page and hidden (hideOnCreate, or closed)
         };
         C.reopen({
            init: function () {
               this._shperfInInit = true;   // the refresh ACE starts here is left out: didInsertElement does the same
               try {
                  return this._super.apply(this, arguments);
               } finally {
                  this._shperfInInit = false;
               }
            },
            refreshSavesList: function (changed) {
               if (this._shperfInInit) {
                  count(name, 'init refresh left out');
                  return;
               }
               return this._super.apply(this, arguments);
            },
            _setSaves: function (json) {
               if (hidden(this)) {
                  this._shperfPendingSaves = json;   // the latest list, drawn when the window opens
                  count(name, 'hidden rebuild kept');
                  return;
               }
               this._shperfPendingSaves = null;
               return this._super.apply(this, arguments);
            },
            show: function () {
               var r = this._super.apply(this, arguments);   // ACE: visible, on the modal stack, unforced refresh (async)
               var pending = this._shperfPendingSaves;
               if (pending && !this.isDestroying && !this.isDestroyed && !hidden(this)) {
                  this._shperfPendingSaves = null;
                  count(name, 'kept list drawn on open');
                  this._setSaves(pending);   // sets cachedSaves, so the refresh above only redraws if saves came or went
               }
               return r;
            }
         });
      }
   });

   // a view that has gone (destroyed, being destroyed, or without an element)
   var gone = function (view) {
      return !view || view.isDestroyed || view.isDestroying || typeof view.$ !== 'function' || !view.$();
   };

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 58 roster_row_destroyed (V-1149): ACE ui/shell/select_roster/select_roster.js, App.StonehearthCitizenRosterEntryView
   fixes.push({
      name: 'roster_row_destroyed', guard: true, cls: 'StonehearthCitizenRosterEntryView',
      expect: { _selectRow: '391/1110f77a' },
      install: function (C, P, name) {
         C.reopen({
            _selectRow: function () {
               // ACE's first line reads this.$().hasClass(...); a row not yet selected then reads
               // this.rosterView.$('.rosterEntry'). Without those elements both lines raise a TypeError.
               if (gone(this)) {
                  count(name, 'row without element');
                  return;
               }
               if (!this.$().hasClass('selected') && gone(this.rosterView)) {
                  count(name, 'roster without element');
                  return;
               }
               return this._super.apply(this, arguments);
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 59 stockpile_window_teardown (V-1150): ACE ui/game/modes/zones_mode/stockpile/stockpile.js,
   // App.StonehearthStockpileView
   fixes.push({
      name: 'stockpile_window_teardown', guard: true, cls: 'StonehearthStockpileView',
      expect: { willDestroyElement: '1644/e8a6a3c4', _updateRecipes: '1884/ff920669', _resumeLastTab: '634/f16d6e6a' },
      install: function (C, P, name) {
         // stands in for a palette / grid / button that didInsertElement never made: ACE's close calls one method on each
         var standIn = { stonehearthItemPalette: function () {}, togglegrid: function () {}, off: function () { return standIn; } };
         var parts = ['_inventoryPalette', '_ingredientPalette', '_outputPalette', 'taxonomyGrid', 'allButton', 'noneButton'];
         C.reopen({
            willDestroyElement: function () {
               var view = this;
               $.each(parts, function (_, p) {
                  if (!view[p]) {
                     view[p] = standIn;
                     count(name, 'missing ' + p + ' at close');
                  }
               });
               return this._super.apply(this, arguments);
            },
            _updateRecipes: function () {
               // ACE asks the workshop manager for each workshop it has not seen yet, with a callback that writes into
               // this._workshopViews; the window may be closed (and that list cleared) by the time a workshop has loaded
               var view = this, mgr = App.workshopManager;
               var getWorkshop = mgr && mgr.getWorkshop;
               if (typeof getWorkshop !== 'function') {
                  return this._super.apply(this, arguments);
               }
               var own = Object.prototype.hasOwnProperty.call(mgr, 'getWorkshop');
               mgr.getWorkshop = function (job, cb) {
                  var guarded = cb && function () {
                     if (view.isDestroyed || view.isDestroying || !view._workshopViews) {
                        count(name, 'workshop loaded after close');
                        return;
                     }
                     return cb.apply(this, arguments);
                  };
                  return getWorkshop.call(this, job, guarded);
               };
               try {
                  return this._super.apply(this, arguments);
               } finally {
                  if (own) { mgr.getWorkshop = getWorkshop; } else { delete mgr.getWorkshop; }
               }
            }.observes('model.stonehearth_ace:auto_craft.recipes'),
            _resumeLastTab: function () {
               if (gone(this)) {
                  count(name, 'tab restore after close');   // ACE's first line: this.$(...).removeClass on no element
                  return;
               }
               return this._super.apply(this, arguments);
            }
         });
      }
   });

   // the direct (not delegated, not namespaced) handlers of one event on one element whose source contains `marker`:
   // removed, so a handler that ACE binds again on every call is there once. Returns how many were removed.
   var dropOwnHandlers = function (el, type, marker) {
      var events = $._data(el, 'events'), list = events && events[type], drop = [];
      $.each(list || [], function (_, h) {
         if (!h.selector && !h.namespace && String(h.handler).indexOf(marker) >= 0) { drop.push(h.handler); }
      });
      $.each(drop, function (_, fn) { $(el).off(type, fn); });
      return drop.length;
   };

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 60 interaction_picker_once (V-736): ACE ui/game/modes/periodic_interaction/periodic_interaction.js,
   // App.AcePeriodicInteractionView, action showAssignOwner
   fixes.push({
      name: 'interaction_picker_once', guard: true, cls: 'AcePeriodicInteractionView',
      expect: { 'action showAssignOwner': '1687/d5d3102d' },
      install: function (C, P, name, origs) {
         var ace = origs['action showAssignOwner'];
         C.reopen({
            actions: {
               showAssignOwner: function () {
                  var view = this;
                  var closed = !view._peoplePicker || view._peoplePicker.isDestroyed;
                  if (closed && view._shperfPickerAsked) {
                     if (Date.now() - (view._shperfPickerAskedAt || 0) < 5000) {
                        count(name, 'second open while asking');   // the picker for the first click is on its way
                        return;
                     }
                     // pre-beta review #10: the server never answered that request (neither done nor fail); after 5 s
                     // a click asks again instead of doing nothing for the rest of this window
                     count(name, 'unanswered request given up');
                     view._shperfPickerAsked = false;
                  }
                  if (!closed) {
                     return ace.apply(this, arguments);   // ACE closes the open picker
                  }
                  // ACE asks the server for the valid owners and makes the picker in the answer; remember that it asked
                  var call = radiant.call_obj;
                  radiant.call_obj = function () {
                     var d = call.apply(radiant, arguments);
                     view._shperfPickerAsked = true;
                     view._shperfPickerAskedAt = Date.now();
                     d.always(function () { view._shperfPickerAsked = false; });   // runs before ACE's .done
                     return d;
                  };
                  try {
                     return ace.apply(this, arguments);
                  } finally {
                     radiant.call_obj = call;
                  }
               }
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 61 bulletin_dialog_prune (V-745): ACE ui/game/bulletin/bulletin_board.js, StonehearthBulletinBoard (a
   // SimpleClass: the prototype is patched)
   fixes.push({
      name: 'bulletin_dialog_prune', guard: true,
      locate: function () { return window.StonehearthBulletinBoard && StonehearthBulletinBoard.prototype; },
      expect: { _updateBulletinList: '543/78d59963', showDialogView: '2067/deb45a56', onDialogViewDestroyed: '199/5587fd47' },
      install: function (C, P, name, origs) {
         var aceUpdate = origs._updateBulletinList, aceShow = origs.showDialogView;
         // the hidden dialog views ACE keeps for bulletins the player switched away from: those already destroyed, and
         // those whose bulletin left the board, are dropped (the latter destroyed the way ACE hides a dialog, without
         // its close callback, which belongs to a bulletin that no longer exists)
         var prune = function (board) {
            var kept = board._unclosedBulletinDialogViews;
            if (!kept) { return; }
            $.each(Object.keys(kept), function (_, id) {
               var v = kept[id];
               if (!v || v.isDestroyed || v.isDestroying) {
                  delete kept[id];
                  return;
               }
               if (board._bulletins && !board._bulletins[id] && v !== board._bulletinDialogView) {
                  delete kept[id];
                  count(name, 'hidden dialog of a removed bulletin destroyed');
                  if (typeof v.hideByDestroying === 'function') { v.hideByDestroying(); } else { v.destroy(); }
               }
            });
         };
         P._updateBulletinList = function (bulletin_map, bulletin_list, type) {
            var r = aceUpdate.apply(this, arguments);
            if (type === 'bulletins') { prune(this); }
            return r;
         };
         P.showDialogView = function (bulletin) {
            var kept = this._unclosedBulletinDialogViews, v = bulletin && kept && kept[bulletin.id];
            if (v && (v.isDestroyed || v.isDestroying)) {
               delete kept[bulletin.id];   // ACE would call show() on it (nothing happens) instead of making a new one
               count(name, 'destroyed dialog not reused');
            }
            return aceShow.apply(this, arguments);
         };
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 62 appeal_tab_click_once (V-759): ACE ui/game/character_sheets/citizen_character_sheet/citizen_character_sheet.js,
   // App.StonehearthCitizenCharacterSheetView._initializeAppealTooltips (an observer of 'model': the sheet is reused for
   // the next hearthling, and every run bound one more click handler on the appeal tab)
   var APPEAL_CLICK_MARK = 'mark_item_preferences_seen_command';
   fixes.push({
      name: 'appeal_tab_click_once', guard: true, cls: 'StonehearthCitizenCharacterSheetView',
      expect: { _initializeAppealTooltips: '1111/b7bdde8f' },
      install: function (C, P, name) {
         C.reopen({
            _initializeAppealTooltips: function () {
               var tab = this.get('model') && this.$ && this.$() && this.$('[tabPage="appealTab"]');
               if (tab && tab.length) {
                  tab.each(function () {
                     var n = dropOwnHandlers(this, 'click', APPEAL_CLICK_MARK);
                     if (n) { count(name, 'earlier click handler removed'); }
                  });
               }
               return this._super.apply(this, arguments);
            }.observes('model')
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 63 start_menu_animation_once (V-513): ACE ui/game/start_menu/stonehearth_menu.js, the jQuery UI widget
   // $.stonehearth.stonehearthMenu (its prototype is patched; the widget keeps ACE's own functions in _proto)
   var MENU_ANIM_MARK = "el.hasClass('down')";
   fixes.push({
      name: 'start_menu_animation_once', guard: true,
      locate: function () {
         var W = $.stonehearth && $.stonehearth.stonehearthMenu;
         if (!W || !W.prototype) { return null; }
         // A mod loaded after ACE can extend the widget ($.widget with the current widget as its base; Swamp Goblins
         // does so for unlockItem). W._proto then holds only that mod's functions and ACE's showMenu sits further
         // down the prototype chain. The fingerprint is taken at the nearest level that defines showMenu itself (a
         // mod's own showMenu there does not match, and the fix stands down); the patch goes on W.prototype, which
         // every menu made from W uses.
         for (var p = W.prototype; p && p !== $.Widget.prototype; p = Object.getPrototypeOf(p)) {
            if (Object.prototype.hasOwnProperty.call(p, 'showMenu')) {
               var raw = p.constructor && p.constructor.prototype === p && p.constructor._proto;
               return raw ? { proto: W.prototype, prints: raw } : null;
            }
         }
         return null;
      },
      expect: { showMenu: '1220/e092d0c5' },
      install: function (C, P, name, origs) {
         var widgetShow = P.showMenu;   // the widget's wrapper around ACE's showMenu
         P.showMenu = function () {
            // ACE binds a "hide when the closing animation ends" handler on every menu group at each call
            if (this.menu) {
               this.menu.find('.menuItemGroup').each(function () {
                  if (dropOwnHandlers(this, 'webkitAnimationEnd', MENU_ANIM_MARK)) { count(name, 'earlier handler removed'); }
               });
            }
            return widgetShow.apply(this, arguments);
         };
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 64 mods_list_fresh (V-758): ACE ui/shell/mods/mods.js, App.StonehearthModsView._updateModsList
   fixes.push({
      name: 'mods_list_fresh', guard: true, cls: 'StonehearthModsView',
      expect: { _updateModsList: '3986/0e0c79d0' },
      install: function (C, P, name) {
         C.reopen({
            _updateModsList: function () {
               // ACE's installed-mods map is one object on the class, shared by every mods screen of the session and
               // never cleared (a mod removed earlier still counts as installed when it is subscribed again), and an
               // older answer can overwrite a newer one. Each answer now fills a new map of this screen, and only the
               // answer to the latest request is used.
               var view = this, seq = (view._shperfModsSeq || 0) + 1;
               view._shperfModsSeq = seq;
               var call = radiant.call;
               radiant.call = function (fn) {
                  var d = call.apply(radiant, arguments);
                  if (fn !== 'radiant:get_all_mods') { return d; }
                  var mine = $.Deferred();
                  d.done(function (mods) {
                     if (view._shperfModsSeq !== seq) {
                        count(name, 'older answer left out');
                        return;
                     }
                     view._installedModsList = {};
                     mine.resolve(mods);
                  }).fail(function (e) { mine.reject(e); });
                  return mine.promise();
               };
               try {
                  return this._super.apply(this, arguments);
               } finally {
                  radiant.call = call;
               }
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 72 appeal_seen_on_open (the user's play test 2026-11-22): ACE ui/game/character_sheets/citizen_character_sheet/
   // citizen_character_sheet.js, App.StonehearthCitizenCharacterSheetView. The "new item preference" pip on the appeal tab
   // (the appeal component's item_discovery_unseen_flag) was cleared only by a click on that tab (the handler of
   // _initializeAppealTooltips, which stays). Now the sheet also clears it when it shows a hearthling: when it opens and
   // when it switches to another hearthling, with the same server call as the tab click. A preference revealed while the
   // sheet stays open on that hearthling keeps its pip until the tab is clicked or the sheet is opened again.
   fixes.push({
      name: 'appeal_seen_on_open', guard: true, cls: 'StonehearthCitizenCharacterSheetView',
      expect: { _initializeAppealTooltips: '1111/b7bdde8f' },   // the tab click that clears the pip (checked, not replaced)
      install: function (C, P, name) {
         C.reopen({
            _shperfAppealSeenOnOpen: function () {
               // 'model' is set when the sheet shows a hearthling (and when that entity's own data changes); the appeal
               // component's address tells a new showing from an update of the one shown. A closed sheet's model is {}.
               var appeal = this.get('model.stonehearth:appeal');
               var id = appeal ? Ember.get(appeal, '__self') : undefined;
               if (id === this._shperfAppealShownFor) { return; }
               this._shperfAppealShownFor = id;
               if (id && this.get('model.stonehearth:appeal.item_discovery_unseen_flag')) {
                  count(name, 'cleared on open');
                  radiant.call_obj(appeal, 'mark_item_preferences_seen_command');
               }
            }.observes('model')
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 85 is_material_guard (AOC list V-1272): ACE ui/game/bulletin/bulletin_dialog/shop_bulletin_dialog/
   // shop_bulletin_dialog.js, App.StonehearthShopBulletinDialog._scrollSellPalette (a click on a wanted item of a shop:
   // scroll to and select the first owned item that matches it). For a wanted material it passed the catalog entry's
   // materials of every listed item to radiant.isMaterial; an item without materials (another mod's) made that raise
   // "Cannot read property 'length' of undefined", and the click selected nothing; an item without a catalog entry raised
   // at catalogData.materials. Our baked radiant object.js guards radiant.isMaterial for every caller (same switch); this
   // is ACE's function (MIT; stonehearth_ace 0.9.6.21b) with both reads guarded, so it holds on its own: such an item is
   // not a match and the search goes on. Everything else is ACE's code as it was.
   fixes.push({
      name: 'is_material_guard', guard: true, cls: 'StonehearthShopBulletinDialog',
      expect: { _scrollSellPalette: '1286/7b880a36' },
      install: function (C, P, name) {
         C.reopen({
            _scrollSellPalette: function (item) {
               // .shopItem elements in the palette will already be marked as wantedItem if they're wanted
               // we could filter on that instead, but then it would stop working when they're no longer wanted
               var self = this;
               var shopItems = self.$('#sellList .shopItem').toArray();
               var foundItem = null;
               for (var i = 0; i < shopItems.length; i++) {
                  var shopItem = $(shopItems[i]);
                  var uri = shopItem.attr('uri');
                  if (item.uri == uri) {
                     foundItem = shopItem;
                     break;
                  }
                  else if (item.material != null) {
                     var catalogData = App.catalog.getCatalogData(uri);
                     if (!catalogData || catalogData.materials === undefined || catalogData.materials === null) {
                        count(name, 'item without materials skipped');   // ACE: a TypeError here, the click did nothing
                        continue;
                     }
                     if (radiant.isMaterial(catalogData.materials, item.material)) {
                        foundItem = shopItem;
                        break;
                     }
                  }
               }

               if (foundItem != null) {
                  var sellPalette = self.$('#sellList');
                  var scrollPos = foundItem.offset().top - 500;
                  sellPalette.animate({
                     scrollTop: '+=' + scrollPos
                  }, 250);
                  foundItem.click();
               }
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 86 promotion_tree_no_date (AOC list V-1246): ACE ui/game/promotion_tree/promotion_tree.js,
   // App.StonehearthPromotionTree.dateString. The window's text ({{i18n ... date=dateString}}) calls it for the date (as a
   // replace function, so "this" is not the view); it read App.gameView.getDateTime().day, and getDateTime() is undefined
   // until the first clock update reaches the UI (in practice when that answer was lost: the Classic engine's start-up
   // race), so the window raised "Cannot read property 'day' of undefined" at every redraw. The date now stays empty until
   // it is known; with a date ACE's function runs as it was. The stock file has the same fix (our baked copy, same switch).
   fixes.push({
      name: 'promotion_tree_no_date', guard: true, cls: 'StonehearthPromotionTree',
      expect: { dateString: '282/05eb243b' },
      install: function (C, P, name, origs) {
         var ace = origs.dateString;
         C.reopen({
            dateString: function () {
               var g = window.App && App.gameView;
               if (g && typeof g.getDateTime === 'function' && !g.getDateTime()) {
                  count(name, 'date not known yet');
                  return '';
               }
               return ace.apply(this, arguments);
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 87 task_manager_chart_paragraphs (AOC list V-726): ACE ui/game/task_manager/task_manager.js,
   // App.StonehearthTaskManagerView. Each opening of the processing meter's details draws two charts, each in a new <p>
   // (_createChart); closing them removed only the charts' svg (didInsertElement's click handler), so two empty
   // paragraphs were left behind per opening. The empty ones are now removed before a chart is drawn in its container.
   fixes.push({
      name: 'task_manager_chart_paragraphs', guard: true, cls: 'StonehearthTaskManagerView',
      expect: { _createChart: '2648/7e8cdbb7', didInsertElement: '1701/8ddbdf20' },
      install: function (C, P, name) {
         C.reopen({
            _createChart: function (containerId) {
               var empty = $(containerId).children('p').filter(function () { return !this.firstChild; });
               if (empty.length) {
                  empty.remove();
                  count(name, 'empty paragraphs removed');
               }
               return this._super.apply(this, arguments);
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 88 save_view_unbind (AOC list V-725): ACE ui/game/save_view/save_view.js, App.SaveView. Its init binds a handler
   // of "auto_save_unique_files_changed" on the window and nothing unbound it, so every save window made (one per game
   // page, plus the title screen's) stayed with it. The handler that init bound is now unbound when the view is destroyed.
   // PATCH 57 (save_list_hidden) wraps the same init; the two wrappers do not depend on each other's order.
   var SAVE_UNIQUE_EVENT = 'auto_save_unique_files_changed', SAVE_UNIQUE_MARK = 'self._autoSaveUnique = e.value';
   fixes.push({
      name: 'save_view_unbind', guard: true, cls: 'SaveView',
      expect: { init: '488/a1ebcf1b' },
      install: function (C, P, name) {
         var aceHandlers = function () {   // ACE's direct handlers of the event on the window
            var events = $._data(top, 'events'), list = events && events[SAVE_UNIQUE_EVENT], out = [];
            $.each(list || [], function (_, h) {
               if (!h.selector && !h.namespace && String(h.handler).indexOf(SAVE_UNIQUE_MARK) >= 0) { out.push(h.handler); }
            });
            return out;
         };
         C.reopen({
            init: function () {
               var before = aceHandlers();
               try {
                  return this._super.apply(this, arguments);
               } finally {
                  this._shperfUniqueHandlers = $.grep(aceHandlers(), function (h) { return before.indexOf(h) < 0; });
               }
            },
            destroy: function () {
               var own = this._shperfUniqueHandlers;
               this._shperfUniqueHandlers = null;
               $.each(own || [], function (_, h) {
                  $(top).off(SAVE_UNIQUE_EVENT, h);
                  count(name, 'handler unbound');
               });
               return this._super.apply(this, arguments);
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 78 cost_list_hidden (AOC list V-1258): ACE ui/game/modes/build_mode/building_designer_3/cost_list/cost_list.js,
   // App.StonehearthBuildingCostListView (ACE's copy of the stock file; the stock one is fixed in our stonehearth.smod).
   // The building designer is made hidden at load, and the usable-item tracker's answer to the list's init comes after
   // that, so init put the trace on a hidden list: every change of the town's items went to the page as JSON (and ACE's
   // job-change callback ran) until build mode had been opened and closed once. Now _installTrace does nothing while the
   // list is hidden (Ember isVisible of it and of every view around it) or before the tracker is known; becameVisible
   // installs it when the list shows, and becameHidden removes it as before. A hidden list that already follows the
   // tracker when this installs (the designer is made at load) lets go of it, as its becameHidden would have.
   // Closing the designer sends no becameHidden at all (build_mode.js hides the designer, then itself; Ember 1.8 then
   // notifies nobody: in-game check 2026-11-23, the trace stayed after the first opening). So the trace also ends at its
   // first update once the list is no longer shown (user: in beta 2).
   fixes.push({
      name: 'cost_list_hidden', guard: true, cls: 'StonehearthBuildingCostListView',
      // init's answer and becameVisible call _installTrace; _destroyTrace is what becameHidden runs (all checked, only
      // _installTrace is wrapped)
      expect: { init: '488/8ac6eba7', _installTrace: '714/f178f83b', _destroyTrace: '259/67f855c7', becameVisible: '45/ed123dc5' },
      install: function (C, P, name, origs) {
         var shown = function (view) {
            for (var v = view; v; v = v.get('parentView')) {
               if (v.get('isVisible') === false) { return false; }
            }
            return true;
         };
         var install = origs._installTrace;
         C.reopen({
            _installTrace: function () {
               if (!this._playerUsableInventoryTrace && (!this.tracker || !shown(this))) {
                  count(name, this.tracker ? 'not traced while hidden' : 'not traced before the tracker');
                  return;
               }
               var view = this, before = this._playerUsableInventoryTrace;
               if (!before) { count(name, 'traced while shown'); }
               var r = install.apply(this, arguments);
               var trace = view._playerUsableInventoryTrace;
               if (trace && trace !== before) {
                  // closed without a becameHidden (build mode hides the designer and then itself; Ember then tells the
                  // list nothing): the first update after that ends the trace (on the next turn: this runs inside the
                  // trace's own update); becameVisible traces again when the list shows
                  trace.progress(function () {
                     if (view._playerUsableInventoryTrace !== trace || shown(view)) { return; }
                     setTimeout(function () {
                        if (view._playerUsableInventoryTrace === trace && !view.isDestroying && !view.isDestroyed && !shown(view)) {
                           view._destroyTrace();
                           count(name, 'trace of a closed list ended');
                        }
                     }, 0);
                  });
               }
               return r;
            }
         });
         var views = (window.Ember && Ember.View && Ember.View.views) || {};
         Object.keys(views).forEach(function (k) {
            var v = views[k];
            if (v instanceof C && !v.isDestroying && !v.isDestroyed && v._playerUsableInventoryTrace && !shown(v)) {
               v._destroyTrace();
               count(name, 'trace of a hidden list ended');
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 89 settlement_biome_trace (AOC 0.97.8 list): ACE ui/shell/select_settlement/select_settlement.js re-opens the
   // stock App.StonehearthSelectSettlementView with its own _loadSeasons (run when the biome changes). Like stock, it
   // traced the new biome and dropped the earlier trace without ending it. Now the earlier trace is ended first. The
   // trace held at the end is ended by the stock destroy (our baked copy of the stock file, same switch).
   fixes.push({
      name: 'settlement_biome_trace', guard: true, cls: 'StonehearthSelectSettlementView',
      expect: { _loadSeasons: '1394/a7a803b9' },
      install: function (C, P, name) {
         C.reopen({
            _loadSeasons: function () {
               var t = this.trace;
               if (this.get('options.biome_src') && t && typeof t.destroy === 'function') {   // ACE makes a new one
                  t.destroy();
                  this.trace = null;
                  count(name, 'earlier biome trace ended');
               }
               return this._super.apply(this, arguments);
            }.observes('options.biome_src')
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   function readSwitch(fix, done) {
      var key = 'mods.stonehearth.shperf_' + fix.name;
      var answered = false;
      var finish = function (v) { if (!answered) { answered = true; done(v); } };
      try {
         radiant.call('radiant:get_config', key)
            .done(function (o) { finish(o ? o[key] : undefined); })
            .fail(function () { finish(undefined); });
      } catch (e) {
         finish(undefined);
      }
   }

   function installOne(fix, value) {
      var on = U.switchOn('mods.stonehearth.shperf_' + fix.name, value, !!fix.guard);
      if (!on) {
         note(fix.name, fix.guard ? 'off (switched off)' : 'off (opt-in: mods.stonehearth.shperf_' + fix.name + ' = 1)');
         return;
      }
      var C = null, P, prints;
      if (fix.locate) {
         // not an Ember class: the object whose methods are replaced (and, for a jQuery UI widget, ACE's own functions)
         var loc = null;
         try { loc = fix.locate(); } catch (e) { loc = null; }
         if (!loc) { note(fix.name, 'NOT applied: its ACE object is not defined'); return; }
         P = loc.proto || loc;
         prints = loc.prints || P;
      } else {
         C = window.App && App[fix.cls];
         if (!C || typeof C.proto !== 'function') { note(fix.name, 'NOT applied: App.' + fix.cls + ' is not defined'); return; }
         P = prints = C.proto();
      }
      // the ACE functions as they are now ('action <name>' = an Ember action)
      var origs = {}, bad = [];
      $.each(fix.expect, function (method, print) {
         var m = /^action (.+)$/.exec(method);
         var fn = m ? ((prints._actions || prints.actions || {})[m[1]]) : prints[method];
         origs[method] = fn;
         var got = fix.loaded && fix.loaded[method] !== undefined ? fix.loaded[method] : U.srcPrint(fn);
         if (got !== print) { bad.push(method + ' ' + got + ' (expected ' + print + ')'); }
      });
      if (bad.length) { note(fix.name, 'NOT applied: ACE changed ' + bad.join(', ')); return; }
      try {
         fix.install(C, P, fix.name, origs);
         if (C) { C.proto(); }   // re-applies the mixins, so views made before this use the new methods too
         note(fix.name, 'applied');
      } catch (e) {
         note(fix.name, 'NOT applied: ' + e);
      }
   }

   // the prints of every fix's ACE functions as loaded, before any of our fixes wraps one: two fixes may check the same
   // ACE function (PATCH 62 wraps _initializeAppealTooltips, PATCH 72 checks it), and the order in which the switches
   // are answered must not decide whether the second one applies
   function loadedPrints(fix) {
      var prints = null;
      if (fix.locate) {
         var loc = null;
         try { loc = fix.locate(); } catch (e) { loc = null; }
         if (loc) { prints = loc.prints || loc.proto || loc; }
      } else {
         var C = window.App && App[fix.cls];
         if (C && typeof C.proto === 'function') { prints = C.proto(); }
      }
      if (!prints) { return null; }
      var out = {};
      $.each(fix.expect, function (method) {
         var m = /^action (.+)$/.exec(method);
         out[method] = U.srcPrint(m ? ((prints._actions || prints.actions || {})[m[1]]) : prints[method]);
      });
      return out;
   }

   U.installAll = function () {
      $.each(fixes, function (_, fix) { fix.loaded = loadedPrints(fix); });
      $.each(fixes, function (_, fix) {
         readSwitch(fix, function (value) { installOne(fix, value); });
      });
   };
   U.fixes = fixes;

   if (window.App && typeof App.waitForGameLoad === 'function') {
      App.waitForGameLoad().then(U.installAll);
   } else {
      $(function () { U.installAll(); });
   }
})();

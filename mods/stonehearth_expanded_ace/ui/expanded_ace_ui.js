// stonehearth_expanded_ace: fixes for ACE's own UI files (Workshop ACE 0.9.6.21b), the UI part of this mod. Loaded by
// this mod's manifest "ui" list. Nothing runs before every UI file of every mod has loaded (App.waitForGameLoad), so the
// order of the mods in the manifest list does not matter. Each fix:
//   - checks the exact ACE functions it replaces or wraps (length + FNV-1a hash of the source text, CR removed): after an
//     ACE update a changed function makes the fix stand down. Classic (Chrome 54) reads an unnamed function written
//     "function(" back as "function (", so a text that starts with "function (" also matches in its "function(" form
//     (U.srcPrintAlt); the expected prints stay the ones of ACE's own files;
//   - has a switch in user_settings.json: mods.stonehearth.stonehearth_expanded_<name>, read by the one rule of all our mods (pre-beta
//     review 2026-11-22): off = false / 0 / "0" / "false" / "off", on = true / 1 / "1" / "true" / "on", unset = the
//     default, anything else = the default with a console line (U.switchOn). Every fix is on by default (guard: true);
//   - writes its state to ShExpAceUi.status[<name>] ('applied', 'off (...)' or 'NOT applied: <why>') and to the console;
//     ShExpAceUi.counts[<name>] counts what it did, for the in-game check (tools\aoc_fixes_game_test.ps1).
// The fixes (PATCH numbers continue the server file's list, see patch_numbers.md):
//   component_panel_traces PATCH 56 (on by default; AOC list V-941, catalogue B5): ACE's component panel started one more
//                          trace of the selected entity's component-info object at every update of that entity. Now that
//                          object is traced again only when its address changes, and its trace ends on every new
//                          selection, on top of ACE's own _destroyTraces (ACE 0.9.6.22 fixed the other half of V-941
//                          itself: its _destroyTraces ends the view's traces). The prints are ACE 0.9.6.22's (on 0.9.6.21b
//                          it stands down). ShExpAceUi.variant says it applied.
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
//   appeal_missing_items   PATCH 102 (on by default; beta 2 feedback D4): the character sheet's Appeal tab listed item
//                          preferences whose item no loaded mod provides any more (its mod was removed), as a raw uri
//                          without an icon. They are left out of the list now; the save keeps them (they come back with
//                          their mod). The same fix is in our stonehearth.smod for the stock file.
//   task_manager_details_clear PATCH 103 (on by default; beta 2 feedback D3 / U4, the user: "Yes, move it"): the processing
//                          meter's details panel opened over the chat button, and its category labels were drawn over
//                          every window or dialog opened after it (its background stayed under them). It is now moved
//                          up, when it opens and when the window size changes, just enough to keep the chat button and
//                          the game speed controls free, and the whole panel is one stacking context (z-index 0), drawn
//                          under later windows.
//   trace_nested_cascade   PATCH 105 (on by default; installed when this file loads; ACE 0.9.6.22 audit loss 1, Discord
//                          item 64): ACE 0.9.6.22 overrides radiant's trace.js, so our baked fix of the nested-trace UI
//                          leak was gone in its games. A run-time wrap of RadiantTrace ends a node trace's child traces
//                          with it and ignores an update that reaches a destroyed node (variants: ACE 0.9.6.22's and the
//                          stock trace.js; nothing to do on our baked one).
//   dispatch_abandon_keep  PATCH 107 (on by default, the user 2026-11-26; AOC list V-547, catalogue H4): ACE's copy of the
//                          dispatch quest dialog showed Abandon on quests without an abandon edge (ACE's shook-down quest
//                          C, the stock amberstone geomancy / recipe sharing / titan weapon quests), which deleted them for
//                          good. Their dialog has no Abandon button now; the server keeps them anyway (stonehearth_expanded_bugfix
//                          dispatch_abandon_keep, the same switch). Quests with an abandon edge are unchanged.
// AOC 0.99.1 list (2026-12-04; our own fixes, all on by default; prints of ACE 0.9.6.22c):
//   workshop_amount_nan    PATCH 126 (error path, V-1488): Enter in a workshop order's amount box with no number in it sent
//                          NaN (rejected by the server). It now sends nothing and closes the editor.
//   town_no_population     PATCH 127 (error path, V-1398): the town window opened before the population was known raised
//                          in init and did not open. It opens; the kingdom name is filled in when known.
//   command_button_hotkeys PATCH 128 (leak, V-1357): every selection left its command buttons' hotkey handlers on the
//                          document (each key press ran all of them). Each button now unbinds its own at destroy.
//   party_rows_unbind      PATCH 129 (leak, V-1356): party editor rows kept their click handler (and the closed row) in
//                          jQuery's data store. Unbound at destroy.
//   bulletin_dialog_unbind PATCH 130 (leak, V-1356): bulletin dialogs kept their button handlers and ACE's item tooltip
//                          handler (and the closed dialog). Removed at destroy.
//   workshop_scroll_hold_once PATCH 131 (leak, V-1393): every order list build added a document mouseup handler for good.
//                          One per workshop view, unbound at destroy.
//   bulletin_list_drag_scroll PATCH 132 (leak, rare, V-1360): a bulletin list destroyed while dragged left jQuery UI's
//                          scroll handlers on the page. Unbound at destroy during a drag.
//   delivery_traces_once   PATCH 133 (V-1062): a delivery quest window could start its traces twice. Once now.
//   farm_texts_late        PATCH 134 (V-1317): the field panel stayed empty when the field data came before its texts.
//   farm_size_refresh      PATCH 135 (V-1318): another field of the same crop kept the first field's water range.
//   farm_flood_rows        PATCH 136 (V-1319; behaviour, needs a play test): crops that ignore water now show the flood /
//                          frost rows too (the server slows them when flooded / frozen).
//   farm_light_edge        PATCH 137 (V-1320): light exactly at the top of the best range shows "average", as the server.
//   cost_list_crafters_once PATCH 138 (V-1065): the cost list's "missing crafter" tooltip listed a job once per recipe.
//   reembark_gold_copy     PATCH 139 (V-1491): the re-embark dialog wrote one bag's gold into the town's gold item data.
//   character_sheet_esc_once PATCH 140 (V-1359): the character sheet went onto the Esc stack once more per hearthling.
//   preset_enter_valid     PATCH 141 (V-1316): Enter loaded a preset with no material for the container (empty filter).
//   pet_picker_real_pets   PATCH 142 (V-1313; behaviour, needs a play test): the pet owner picker followed a click on a
//                          bed or other ownable object and then made it a "pet". It closes on a non-pet selection now.
//   workshop_rebuild_handlers PATCH 205 (leak, V-1358 + V-683): every recipe-list change of a workshop bound its key,
//                          hover, search and focus handlers once more (key presses ran N times per workshop), and a
//                          rebuild during the search settings' hide check left that 100 ms interval running for good.
//                          One set per workshop view now; the running check keeps its handle.
// AOC gameplay fixes (2026-12-05, the user's yes; docs\aoc_gameplay_fixes_ace.md):
//   planter_unlock_sort    PATCH 211 (V-794; gameplay UI, needs a play test): the herbalist planter's crop list, sorted
//                          before the farmer job info arrived, kept unlocked crops between locked ones. It is sorted again
//                          (ACE's order: unlocked first) once the unlock data is there.
// Also a Settings row (no fix): Sound tab "Restore default main menu music" for PATCH 25 (1.1 item 1, at the end).
(function () {
   var U = window.ShExpAceUi = window.ShExpAceUi || {};
   if (U.loaded) { console.log('stonehearth_expanded_ace ui: already loaded, this copy does nothing'); return; }
   U.loaded = true;
   U.status = {};
   U.counts = {};
   U.variant = {};   // fix name -> the ACE version whose variant was installed (fixes with variants only)
   var fixes = [];

   // source fingerprint of a function: "<length>/<FNV-1a 32 hex>" of its text without CRs (ACE's files are CRLF). Ember
   // wraps methods that call _super; the wrapped function is the one written in the file.
   var textPrint = function (s) {
      var h = 0x811c9dc5;
      for (var i = 0; i < s.length; i++) {
         h ^= s.charCodeAt(i);
         h = (h + ((h << 1) + (h << 4) + (h << 7) + (h << 8) + (h << 24))) >>> 0;
      }
      return s.length + '/' + ('0000000' + h.toString(16)).slice(-8);
   };
   U.srcPrint = function (fn) {
      if (typeof fn !== 'function') { return 'missing'; }
      return textPrint(String(fn.wrappedFunction || fn).replace(/\r/g, ''));
   };
   // Chrome 54 (the Classic engine) gives the text of an unnamed function as "function (" + ... even where the file has
   // "function(" (no space; the aoc-fixes chat, PATCH 78 in Classic 2026-11-26: four prints one character longer), and
   // our expected prints are the file's text. The print of the text with that one space removed is accepted too.
   U.srcPrintAlt = function (fn) {
      if (typeof fn !== 'function') { return null; }
      var s = String(fn.wrappedFunction || fn).replace(/\r/g, '');
      return /^function \(/.test(s) ? textPrint(s.replace(/^function \(/, 'function(')) : null;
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
   // PATCH 56 component_panel_traces (V-941): ACE ui/game/component_info/component_info.js, App.ComponentInfoView.
   // ACE 0.9.6.22 fixed the first half of the bug itself (_destroyTraces now ends the view's tracer), so only the second
   // (each update of the selected entity traced its component-info object once more) is done here: its _destroyTraces is
   // wrapped (our component-info tracer ends too) and _onEntitySelected traces the component-info object once per address.
   var installPanelTraces = function (C, name) {
         // the component-info trace of the selected entity: one RadiantTrace per address
         var dropInfo = function (view) {
            var info = view._shexpInfo;
            view._shexpInfo = null;
            view.selectedEntityInfoTrace = null;
            if (info && info.tracer) { info.tracer.destroy(); count(name, 'info trace ended'); }
         };
         C.reopen({
            _destroyTraces: function () {
               dropInfo(this);
               return this._super.apply(this, arguments);   // ACE 0.9.6.22's own: ends the view's tracer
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
                     var info = view._shexpInfo;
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
                     info = view._shexpInfo = { uri: infoUri, tracer: new RadiantTrace(), answered: false };
                     count(name, 'info trace started');
                     view.selectedEntityInfoTrace = info.tracer.traceUri(infoUri, {})
                        .progress(function (compResult) {
                           if (view.isDestroying || view.isDestroyed || view._shexpInfo !== info) {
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
   };
   fixes.push({
      name: 'component_panel_traces', guard: true, cls: 'ComponentInfoView',
      variants: [
         { ace: '0.9.6.22', expect: { _destroyTraces: '222/5e453f70', _onEntitySelected: '1500/3ef92ac3' },
           install: function (C, P, name) { installPanelTraces(C, name); } }
      ]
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
               this._shexpInInit = true;   // the refresh ACE starts here is left out: didInsertElement does the same
               try {
                  return this._super.apply(this, arguments);
               } finally {
                  this._shexpInInit = false;
               }
            },
            refreshSavesList: function (changed) {
               if (this._shexpInInit) {
                  count(name, 'init refresh left out');
                  return;
               }
               return this._super.apply(this, arguments);
            },
            _setSaves: function (json) {
               if (hidden(this)) {
                  this._shexpPendingSaves = json;   // the latest list, drawn when the window opens
                  count(name, 'hidden rebuild kept');
                  return;
               }
               this._shexpPendingSaves = null;
               return this._super.apply(this, arguments);
            },
            show: function () {
               var r = this._super.apply(this, arguments);   // ACE: visible, on the modal stack, unforced refresh (async)
               var pending = this._shexpPendingSaves;
               if (pending && !this.isDestroying && !this.isDestroyed && !hidden(this)) {
                  this._shexpPendingSaves = null;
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
                  if (closed && view._shexpPickerAsked) {
                     if (Date.now() - (view._shexpPickerAskedAt || 0) < 5000) {
                        count(name, 'second open while asking');   // the picker for the first click is on its way
                        return;
                     }
                     // pre-beta review #10: the server never answered that request (neither done nor fail); after 5 s
                     // a click asks again instead of doing nothing for the rest of this window
                     count(name, 'unanswered request given up');
                     view._shexpPickerAsked = false;
                  }
                  if (!closed) {
                     return ace.apply(this, arguments);   // ACE closes the open picker
                  }
                  // ACE asks the server for the valid owners and makes the picker in the answer; remember that it asked
                  var call = radiant.call_obj;
                  radiant.call_obj = function () {
                     var d = call.apply(radiant, arguments);
                     view._shexpPickerAsked = true;
                     view._shexpPickerAskedAt = Date.now();
                     d.always(function () { view._shexpPickerAsked = false; });   // runs before ACE's .done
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
               var view = this, seq = (view._shexpModsSeq || 0) + 1;
               view._shexpModsSeq = seq;
               var call = radiant.call;
               radiant.call = function (fn) {
                  var d = call.apply(radiant, arguments);
                  if (fn !== 'radiant:get_all_mods') { return d; }
                  var mine = $.Deferred();
                  d.done(function (mods) {
                     if (view._shexpModsSeq !== seq) {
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
            _shexpAppealSeenOnOpen: function () {
               // 'model' is set when the sheet shows a hearthling (and when that entity's own data changes); the appeal
               // component's address tells a new showing from an update of the one shown. A closed sheet's model is {}.
               var appeal = this.get('model.stonehearth:appeal');
               var id = appeal ? Ember.get(appeal, '__self') : undefined;
               if (id === this._shexpAppealShownFor) { return; }
               this._shexpAppealShownFor = id;
               if (id && this.get('model.stonehearth:appeal.item_discovery_unseen_flag')) {
                  count(name, 'cleared on open');
                  radiant.call_obj(appeal, 'mark_item_preferences_seen_command');
               }
            }.observes('model')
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
   // PATCH 103 task_manager_details_clear (beta 2 feedback D3; the user 2026-11-26: "Yes, move it"): ACE
   // ui/game/task_manager/task_manager.js + .less, App.StonehearthTaskManagerView. A click on the processing meter opens
   // its details panel at a fixed place (.less: bottom 65px, right 10px), over the stock chat button (bottom 40px, right
   // 7px). When the panel opens, and while it is open when the window size changes, it is now moved up just enough that
   // every shown chat button / game speed control under it stays free (TM_GAP px between them); its right edge and size
   // stay ACE's. ACE's own click handler (bound on #meter in didInsertElement) opens the panel first; ours is delegated
   // from the document, so it runs after it, also for the view made before this fix was installed.
   var TM_GAP = 8, TM_CLEAR = ['#chatButton', '#gameSpeed'];
   fixes.push({
      name: 'task_manager_details_clear', guard: true, cls: 'StonehearthTaskManagerView',
      expect: { didInsertElement: '1701/8ddbdf20' },
      install: function (C, P, name) {
         var place = function () {
            var d = $('#taskManager #details');
            if (!d.length || d.hasClass('hidden') || !d.is(':visible')) { return; }
            d.css('bottom', '');   // ACE's own place first (the window may have grown since the last move)
            var db = d[0].getBoundingClientRect(), lift = 0;
            $.each(TM_CLEAR, function (_, sel) {
               $(sel).filter(':visible').each(function () {
                  var b = this.getBoundingClientRect();
                  // a control beside the panel or wholly above it is not in the way
                  if (!b.width || !b.height || b.right <= db.left || b.left >= db.right || b.bottom <= db.top) { return; }
                  lift = Math.max(lift, db.bottom - (b.top - TM_GAP));
               });
            });
            if (lift > 0) {
               d.css('bottom', Math.round((parseFloat(d.css('bottom')) || 0) + lift) + 'px');
               count(name, 'details moved up');
            }
         };
         U.taskManagerPlace = place;   // (tests)
         // Stacking (the user's screenshot 2026-11-23: an "Accepted a Trade" dialog with the meter's labels on top of it
         // and the panel's background and charts under it; coordinator's U4). ACE's category rows give .name / .value
         // z-index 1 (flex items: z-index applies without position), and the panel (absolute, z-index auto) forms no
         // stacking context, so those labels stack against the whole page, above any window or dialog without a
         // z-index. z-index 0 on the panel makes it one stacking context: all of it is drawn where its background is,
         // under the windows opened after it.
         if (!document.getElementById('shexpTaskManagerClearZ')) {
            $('<style id="shexpTaskManagerClearZ"></style>').text('#taskManager #details { z-index: 0; }').appendTo('head');
         }
         $(document).off('click.shexpTaskManagerClear').on('click.shexpTaskManagerClear', '#taskManager #meter', function () { place(); });
         $(window).off('resize.shexpTaskManagerClear').on('resize.shexpTaskManagerClear', function () { place(); });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 105 trace_nested_cascade (ACE 0.9.6.22 audit loss 1; Discord item 64): radiant/js/radiant/trace.js, RadiantTrace.
   // Our baked radiant.smod trace.js ends a node trace's child traces with it and ignores an update that reaches a node
   // already destroyed. ACE 0.9.6.22 overrides that path with its own copy (stock + each node's new child traces registered
   // in the RadiantTrace's map), so in its games both parts were gone:
   //  - cascading destroy: when a node's value changes, its old child nodes are destroyed, but THEIR children (the
   //    grandchildren) stayed alive in their closures, kept receiving updates, and piled up for the life of the
   //    RadiantTrace (measured before our baked fix: listeners 4,349 -> 48,496 in 2 min, the UI out of memory when ~50
   //    hearthlings spawn). ACE's registration only ends them when the whole RadiantTrace is destroyed;
   //  - late-update guard: an update reaching a destroyed node (same notification pass) expanded new children nobody ends.
   // A run-time wrap, nothing of Radiant's code copied: RadiantTrace.prototype._expand_uri is wrapped so the node trace that
   // radiant.trace makes inside it is marked with its RadiantTrace (owner); that node's update callback is wrapped (a dead
   // node's update is ignored) and, while the node's own _expand_object runs, every node of the same owner made there is
   // recorded as its child; its destroy ends its children first and leaves its parent's list. (Only _expand_object: a
   // view that calls traceUri from inside a notification makes no child.) Installed when this file loads (the long-lived
   // traces start before the game has loaded) and undone if the switch, read right after, says off. Variants per trace.js:
   // ACE 0.9.6.22's and the stock one get the wrap; our baked one has both parts already (nothing to do).
   var installTraceCascade = function (P, name) {
      var origExpandUri = P._expand_uri, origExpandObject = P._expand_object, origTrace = radiant.trace;
      var capture = null;   // the owner whose _expand_uri is about to make its node trace
      var cbNode = null;    // the node whose update callback is running
      var current = null;   // the parent of nodes made now (a node, while its own _expand_object runs)
      var patchNode = function (t, owner) {
         var parent = current && current._shOwner === owner && current._shKids ? current : null;
         t._shOwner = owner;
         t._shKids = {};
         t._shParent = parent;
         if (parent) { parent._shKids[t.get_id()] = t; }
         var baseProgress = t.progress, baseDestroy = t.destroy;
         t.progress = function (cb) {
            var node = this;
            return baseProgress.call(this, function () {
               if (node._shDead) { count(name, 'late update ignored'); return; }
               var before = cbNode;
               cbNode = node;
               try { return cb.apply(this, arguments); } finally { cbNode = before; }
            });
         };
         t.destroy = function () {
            if (this._shDead) { return; }
            this._shDead = true;
            var kids = this._shKids, p = this._shParent;
            this._shKids = null;
            this._shParent = null;
            if (p && p._shKids) { delete p._shKids[this.get_id()]; }
            $.each(kids || {}, function (id, k) {
               delete owner._traces[id];
               count(name, 'child trace ended with its parent');
               k.destroy();
            });
            return baseDestroy.apply(this, arguments);
         };
      };
      radiant.trace = function () {
         var t = origTrace.apply(this, arguments);
         if (capture && t && typeof t.progress === 'function' && typeof t.destroy === 'function') {
            var owner = capture;
            capture = null;
            patchNode(t, owner);
         }
         return t;
      };
      P._expand_uri = function () {
         var before = capture;
         capture = this;
         try { return origExpandUri.apply(this, arguments); } finally { capture = before; }
      };
      P._expand_object = function () {
         var before = current;
         current = cbNode && cbNode._shOwner === this ? cbNode : current;
         try { return origExpandObject.apply(this, arguments); } finally { current = before; }
      };
      return function () { radiant.trace = origTrace; P._expand_uri = origExpandUri; P._expand_object = origExpandObject; };
   };
   fixes.push({
      name: 'trace_nested_cascade', guard: true, early: true,
      locate: function () { return window.RadiantTrace && RadiantTrace.prototype && window.radiant ? { proto: RadiantTrace.prototype } : null; },
      variants: [
         { ace: '0.9.6.22 (its own trace.js)', expect: { _expand_uri: '2164/75e7da2c', _expand_object: '459/a1943aae', _destroyAllTraces: '179/ae9383f8' },
           install: function (C, P, name) { return installTraceCascade(P, name); } },
         { ace: 'without its own trace.js (the stock one)', expect: { _expand_uri: '1957/84f25fd8', _expand_object: '459/a1943aae', _destroyAllTraces: '179/ae9383f8' },
           install: function (C, P, name) { return installTraceCascade(P, name); } },
         { ace: 'without its own trace.js (our baked one: both parts in it)', expect: { _expand_uri: '2673/9c7b6fdc', _expand_object: '459/a1943aae', _destroyAllTraces: '179/ae9383f8' },
           install: function () { return null; } }
      ]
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
                  this._shexpUniqueHandlers = $.grep(aceHandlers(), function (h) { return before.indexOf(h) < 0; });
               }
            },
            destroy: function () {
               var own = this._shexpUniqueHandlers;
               this._shexpUniqueHandlers = null;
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
   // PATCH 102 appeal_missing_items (beta 2 feedback D4): ACE ui/game/character_sheets/citizen_character_sheet/
   // citizen_character_sheet.js (it replaces the stock file through ACE's manifest), App.StonehearthCitizenCharacterSheetView.
   // _updateItemPreferences builds the Appeal tab's list from the hearthling's stonehearth:appeal item_preferences (item uri
   // -> love / like / dislike). A preference whose item no loaded mod provides any more (its mod was removed; the save
   // keeps the preference) has no catalog data, and ACE listed it anyway: the uri as its name, no icon. Now such a
   // preference is left out of the list. Its category stays (so the list keeps its three entries, and a category with
   // nothing left shows its title only). Nothing is changed in the save: with its mod back the preference is listed again.
   // The function is ACE's line for line otherwise (ACE is MIT; the added lines are marked [stonehearth_expanded]); the stock file has
   // the same fix (our baked copy, same switch).
   fixes.push({
      name: 'appeal_missing_items', guard: true, cls: 'StonehearthCitizenCharacterSheetView',
      expect: { _updateItemPreferences: '3315/1deccfbe' },
      install: function (C, P, name) {
         C.reopen({
            _updateItemPreferences: function () {
               if (!this.get('uri')) return;

               var self = this;

               if (!self.get('model.stonehearth:appeal.item_preferences')) {
                  return;  // No data yet.
               }

               var itemPreferences = {};
               var discovered = self.get('model.stonehearth:appeal.item_discovered_flags');
               self.set('itemPreferenceTitle', i18n.t('stonehearth:ui.game.citizen_character_sheet.appeal_headings.item_preferences', { self: this.get('model') }));
               _.each(self.get('model.stonehearth:appeal.item_preferences'), function (value, key) {
                  var catalogData = App.catalog.getCatalogData(key);
                  itemPreferences[value] = itemPreferences[value] || { items: [] };
                  itemPreferences[value].sentimentTitle = i18n.t('stonehearth:ui.game.citizen_character_sheet.appeal_headings.' + value);
                  itemPreferences[value].sentimentClass = 'sentiment-' + value
                  if (!catalogData) {                                            // [stonehearth_expanded] no loaded mod has this item
                     count(name, 'preference of a missing item left out');      // [stonehearth_expanded]
                     return;                                                    // [stonehearth_expanded]
                  }                                                             // [stonehearth_expanded]
                  itemPreferences[value].items.push({
                     uri: key,
                     name: i18n.t(catalogData ? catalogData.display_name : key),
                     icon: catalogData?catalogData.icon:"",
                     sentiment: value == 'love' ? 2 : (value == 'like' ? 1 : 0),
                     discovered: Boolean(discovered[key])
                  });
               });

               // Sort each section by discovery and URI (for consistency).
               _.each(itemPreferences, function (category, key) {
                  category.items.sort(function (a, b) {
                     if (a.discovered != b.discovered) {
                        return a.discovered ? -1 : 1;
                     } else {
                        if (a.uri > b.uri) {
                           return -1;
                        } else if (a.uri < b.uri) {
                           return 1;
                        } else {
                           return 0;
                        }
                     }
                  });
               });

               // Convert the categories into a list.
               itemPreferences = [itemPreferences['love'], itemPreferences['like'], itemPreferences['dislike']];

               if (self.get('itemPreferences') && _.isEqual(self.get('itemPreferences'), itemPreferences)) {
                  return;  // No change. Don't re-render so tooltips aren't invalidated.
               }

               // Tooltipify each item when the results are rendered.
               Ember.run.scheduleOnce('afterRender', this, function () {
                  if (!self.$()) return;
                  App.tooltipHelper.createDynamicTooltip(self.$('.sentiment-title.sentiment-like'), function() {
                     return i18n.t('stonehearth:ui.game.citizen_character_sheet.appeal_headings.like_tooltip', { self: self.get('model') });
                  });
                  App.tooltipHelper.createDynamicTooltip(self.$('.sentiment-title.sentiment-love'), function() {
                     return i18n.t('stonehearth:ui.game.citizen_character_sheet.appeal_headings.love_tooltip', { self: self.get('model') });
                  });
                  App.tooltipHelper.createDynamicTooltip(self.$('.sentiment-title.sentiment-dislike'), function() {
                     return i18n.t('stonehearth:ui.game.citizen_character_sheet.appeal_headings.dislike_tooltip', { self: self.get('model') });
                  });
                  self.$('#itemPreferences .item').each(function () {
                     var item = $(this);
                     App.tooltipHelper.createDynamicTooltip(item, function () {
                        return $('.icon', item).attr('title');
                     });
                  });
               });

               self.set('itemPreferences', itemPreferences);
            }.observes('model.stonehearth:appeal', 'model.stonehearth:unit_info')
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 107 dispatch_abandon_keep (V-547): ACE ui/game/bulletin/bulletin_dialog/dispatch_quest_dialog/dispatch_quest_dialog.js,
   // App.StonehearthDispatchQuestBulletinDialog.didInsertElement (the same in 0.9.6.21b and 0.9.6.22, and as stock's): the
   // Abandon button is hidden while the quest's data has no abandon_out_edge (the server keeps such a quest: stonehearth_expanded_bugfix
   // dispatch_abandon_keep, the same switch mods.stonehearth.stonehearth_expanded_dispatch_abandon_keep)
   fixes.push({
      name: 'dispatch_abandon_keep', guard: true, cls: 'StonehearthDispatchQuestBulletinDialog',
      expect: { didInsertElement: '289/d75b1359' },
      install: function (C, P, name) {
         C.reopen({
            didInsertElement: function () {
               var r = this._super.apply(this, arguments);
               this._shexpAbandonShown();
               return r;
            },
            _shexpAbandonShown: function () {
               if (!this.$ || !this.$() || !this.get('model.data')) { return; }
               var hide = !this.get('model.data.abandon_out_edge');
               this.$('#abandonButton').toggle(!hide);
               if (hide) { count(name, 'Abandon hidden (quest without an abandon edge)'); }
            }.observes('model.data')
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 126 workshop_amount_nan (AOC 0.99.1 list V-1488): ACE ui/game/show_workshop/show_team_workshop.js,
   // App.StonehearthTeamCrafterView._setupModifyOrder (a click on a queued order opens a small editor with an amount box).
   // Enter in that box sent Math.min(99, Math.max(1, parseInt(value))) to the server: an empty box (or one without a
   // number) made that NaN, the server rejected it, and the editor closed as if it had worked. Enter on such a box now
   // sends nothing and closes the editor, as ACE does after an Enter that changes nothing. ACE sends at the keyup; ours
   // runs at the keydown before it and removes the editor, so that keyup never reaches the box.
   fixes.push({
      name: 'workshop_amount_nan', guard: true, cls: 'StonehearthTeamCrafterView',
      expect: { _setupModifyOrder: '5092/5f34677c', _destroyModifyOrderDiv: '290/30ff8878' },
      install: function (C, P, name) {
         C.reopen({
            _setupModifyOrder: function ($el) {
               var r = this._super.apply(this, arguments);
               var view = this;
               var box = $el && typeof $el.find === 'function' ? $el.find('.modifyOrder .modifyOrderAmount') : $();
               box.on('keydown.shexpAmountNaN', function (e) {
                  if (e.key !== 'Enter' || !isNaN(parseInt($(this).val()))) { return; }
                  count(name, 'no amount: nothing sent');
                  view._destroyModifyOrderDiv();
               });
               return r;
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 127 town_no_population (V-1398): ACE ui/game/town/town.js, App.StonehearthTownView.init. It read
   // App.population.getPopulationData().kingdom.display_name; until the population trace's first answer that data is {}
   // (stock traces/population.js), so the town window opened then raised a TypeError in init and did not open. Now it
   // opens with the kingdom name empty and fills it in at that answer (a change callback of App.population, removed
   // after it or when the window is destroyed). With the data there, ACE's init runs as it was.
   fixes.push({
      name: 'town_no_population', guard: true, cls: 'StonehearthTownView',
      expect: { init: '2946/be86eb48' },
      install: function (C, P, name) {
         C.reopen({
            init: function () {
               var pop = window.App && App.population;
               var data = pop && typeof pop.getPopulationData === 'function' ? pop.getPopulationData() : null;
               if (!data || data.kingdom || typeof pop.addChangeCallback !== 'function') {
                  return this._super.apply(this, arguments);
               }
               var view = this, orig = pop.getPopulationData;
               var own = Object.prototype.hasOwnProperty.call(pop, 'getPopulationData');
               pop.getPopulationData = function () {   // for ACE's init only: a kingdom without a name
                  var d = orig.apply(this, arguments);
                  return d && d.kingdom ? d : $.extend({}, d, { kingdom: { display_name: '' } });
               };
               var r;
               try {
                  r = this._super.apply(this, arguments);
               } finally {
                  if (own) { pop.getPopulationData = orig; } else { delete pop.getPopulationData; }
               }
               count(name, 'opened before the population was known');
               this.set('kingdom', '');
               var key = 'stonehearth_expanded_town_kingdom_' + Ember.guidFor(this);
               this._shexpKingdomKey = key;
               pop.addChangeCallback(key, function () {
                  if (view.isDestroyed || view.isDestroying) { pop.removeChangeCallback(key); return; }
                  var d = pop.getPopulationData();
                  if (!d || !d.kingdom) { return; }
                  pop.removeChangeCallback(key);
                  view._shexpKingdomKey = null;
                  view.set('kingdom', i18n.t(d.kingdom.display_name));
                  count(name, 'kingdom name filled in');
               });
               return r;
            },
            destroy: function () {
               var key = this._shexpKingdomKey;
               this._shexpKingdomKey = null;
               if (key && window.App && App.population && typeof App.population.removeChangeCallback === 'function') {
                  App.population.removeChangeCallback(key);
               }
               return this._super.apply(this, arguments);
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 128 command_button_hotkeys (V-1357): ACE ui/game/unit_frame/unit_frame.js, App.StonehearthCommandButtonView (the
   // unit frame's command buttons, made again at every selection). App.View's didInsertElement binds a document keydown
   // handler for the button's hotkey (App.hotkeyManager.bindActionsWithin); the button's own willDestroyElement replaces
   // App.View's without calling it, so nothing unbound that handler: every selection left its buttons' handlers on the
   // document for the session, and every key press ran all of them. App.View's unbind would not do either: it unbinds the
   // hotkey's whole namespace, which the next selection's button of the same command shares. Now each button records the
   // handlers bound for it (the document's keydown handlers before and after, taken when the hotkeys have started, as the
   // binding is) and unbinds exactly those when it is destroyed. The same fix is in our stonehearth.smod for the stock file
   // (same switch).
   var docKeydowns = function () {
      var ev = $._data(document, 'events'), list = ev && ev.keydown, out = [];
      $.each(list || [], function (_, h) { if (!h.selector) { out.push(h.handler); } });
      return out;
   };
   fixes.push({
      name: 'command_button_hotkeys', guard: true, cls: 'StonehearthCommandButtonView',
      expect: { didInsertElement: '257/064c896b', willDestroyElement: '79/a81b9e9a' },
      install: function (C, P, name) {
         var unbind = function (list) {
            $.each(list || [], function (_, h) {
               $(document).off('keydown', h);
               count(name, 'hotkey handler unbound');
            });
         };
         C.reopen({
            didInsertElement: function () {
               var view = this, hk = window.App && App.hotkeyManager;
               var ready = hk && typeof hk.ready === 'function' ? hk.ready() : null;
               if (!ready || typeof ready.done !== 'function') { return this._super.apply(this, arguments); }
               var gen = view._shexpHotkeyGen || 0, before = null;
               ready.done(function () { before = docKeydowns(); });
               var r = this._super.apply(this, arguments);   // App.View's: bindActionsWithin binds in the same ready().done
               ready.done(function () {
                  if (!before) { return; }
                  var mine = $.grep(docKeydowns(), function (h) { return before.indexOf(h) < 0; });
                  if ((view._shexpHotkeyGen || 0) !== gen) {   // the element went before the hotkeys started
                     unbind(mine);
                     return;
                  }
                  view._shexpHotkeyHandlers = (view._shexpHotkeyHandlers || []).concat(mine);
               });
               return r;
            },
            willDestroyElement: function () {
               var own = this._shexpHotkeyHandlers;
               this._shexpHotkeyHandlers = null;
               this._shexpHotkeyGen = (this._shexpHotkeyGen || 0) + 1;
               unbind(own);
               return this._super.apply(this, arguments);
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 129 party_rows_unbind (V-1356, its party editor half): ACE ui/game/party_editor/party_editor.js, the party's
   // member rows (App.StonehearthPartyMemberRowView) and the "add a member" rows (App.StonehearthPartyEditorEditRosterRowView).
   // Each row binds a click handler directly on its .selectable_party_row element and never unbinds it. Ember 1.8 takes a
   // view's elements out of the page without jQuery, so jQuery's data store kept that handler, the element and (through
   // the handler) the closed row view for the rest of the session. The row's handler is now unbound when the row is
   // destroyed, before App.View's willDestroyElement (the rows have none of their own). The same fix is in our
   // stonehearth.smod for the stock file (same switch).
   var PARTY_ROW_MARK = 'stonehearth:camera_look_at_entity';
   fixes.push({
      name: 'party_rows_unbind', guard: true,
      locate: function () {
         var A = window.App, R1 = A && A.StonehearthPartyMemberRowView, R2 = A && A.StonehearthPartyEditorEditRosterRowView;
         if (!R1 || !R2 || typeof R1.proto !== 'function' || typeof R2.proto !== 'function') { return null; }
         var p1 = R1.proto(), p2 = R2.proto();
         return { proto: p1, prints: { 'member row didInsertElement': p1.didInsertElement, 'member row willDestroyElement': p1.willDestroyElement,
                                       'roster row didInsertElement': p2.didInsertElement, 'roster row willDestroyElement': p2.willDestroyElement } };
      },
      // the rows' willDestroyElement is App.View's (ACE ui/root/js/stonehearth/view.js); a row with its own stands the fix down
      expect: { 'member row didInsertElement': '261/e6250b32', 'member row willDestroyElement': '47/afa3bbec',
                'roster row didInsertElement': '239/5a60d10f', 'roster row willDestroyElement': '47/afa3bbec' },
      install: function (C, P, name) {
         $.each([App.StonehearthPartyMemberRowView, App.StonehearthPartyEditorEditRosterRowView], function (_, R) {
            R.reopen({
               willDestroyElement: function () {
                  var el = this.$ && this.$();
                  if (el) {
                     el.find('.selectable_party_row').each(function () {
                        if (dropOwnHandlers(this, 'click', PARTY_ROW_MARK)) { count(name, 'row click handler unbound'); }
                     });
                  }
                  return this._super.apply(this, arguments);
               }
            });
            R.proto();   // re-applies the mixins (a fix with locate gets no class to do it for)
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 130 bulletin_dialog_unbind (V-1356, its bulletin dialog half): ACE ui/game/bulletin/bulletin_dialog/
   // base_bulletin_dialog.js, App.StonehearthBaseBulletinDialog. Every bulletin dialog binds its buttons' click handlers
   // on its .bulletinDialog element (_wireButtonToCallback: OK / Next / Accept / Decline and each dialog's own; the
   // dispatch dialog binds one more there directly), and ACE's createDynamicTooltips binds a '.uriEntry' tooltip handler
   // on its .window that its willDestroyElement does not remove (it removes the other two). As with the party rows,
   // jQuery's data store kept those handlers, and through them the closed dialog view, for the session. When a dialog is
   // destroyed, every click handler on its .bulletinDialog element (its buttons: nothing can click them after) and that
   // tooltip handler are now removed. The clean-up is a willDestroyElement listener of the view, set up at its first
   // button: the subclasses replace willDestroyElement (each reaches this class's through _super, bound when the subclass
   // was made), and a listener runs before all of them. The same fix is in our stonehearth.smod for the stock file (same
   // switch; the stock dialog has no '.uriEntry' tooltip).
   fixes.push({
      name: 'bulletin_dialog_unbind', guard: true, cls: 'StonehearthBaseBulletinDialog',
      expect: { _wireButtonToCallback: '320/937a9556', willDestroyElement: '476/c1f7b345', createDynamicTooltips: '1044/601cbde8' },
      install: function (C, P, name) {
         C.reopen({
            _wireButtonToCallback: function () {
               var view = this;
               if (!view._shexpUnwireSet && typeof view.one === 'function') {
                  view._shexpUnwireSet = true;
                  view.one('willDestroyElement', function () { view._shexpUnwire(); });
               }
               return this._super.apply(this, arguments);
            },
            _shexpUnwire: function () {
               var dialog = this.dialog && this.dialog[0];
               var events = dialog && $._data(dialog, 'events');
               if (events && events.click && events.click.length) {
                  $(dialog).off('click');
                  count(name, 'button handlers unbound');
               }
               var win = this.$ && this.$() ? this.$('.window') : null;
               if (win && win.length && App.guiHelper && typeof App.guiHelper.removeDynamicTooltip === 'function') {
                  App.guiHelper.removeDynamicTooltip(win, '.uriEntry');
                  count(name, 'item tooltip handler removed');
               }
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 131 workshop_scroll_hold_once (V-1393): ACE ui/game/show_workshop/show_team_workshop.js,
   // App.StonehearthTeamCrafterView._buildOrderList. Each build of the workshop's two order lists (at every change of its
   // recipes) bound one more document mouseup handler (namespace aceScrollHold: stop holding a scroll button), and the
   // window's willDestroyElement unbinds its keyup / keydown handlers but not these: they stayed for the session, each
   // holding its closed workshop view. Now a workshop view keeps one such handler (they all do the same for that view)
   // and unbinds it when it is destroyed. Other workshop views' handlers are left alone.
   var SCROLL_HOLD_MARK = 'self._stopScrollHold()';
   fixes.push({
      name: 'workshop_scroll_hold_once', guard: true, cls: 'StonehearthTeamCrafterView',
      expect: { _buildOrderList: '3435/2d7b38d4', willDestroyElement: '1666/eaf57ca0', _stopScrollHold: '380/63ce607a' },
      install: function (C, P, name) {
         var docMouseups = function () {
            var ev = $._data(document, 'events'), list = ev && ev.mouseup, out = [];
            $.each(list || [], function (_, h) {
               if (!h.selector && h.namespace === 'aceScrollHold' && String(h.handler).indexOf(SCROLL_HOLD_MARK) >= 0) { out.push(h.handler); }
            });
            return out;
         };
         C.reopen({
            _buildOrderList: function () {
               var view = this, before = docMouseups();
               var r = this._super.apply(this, arguments);
               $.each(docMouseups(), function (_, h) {
                  if (before.indexOf(h) >= 0) { return; }
                  if (view._shexpScrollHoldUp) {
                     $(document).off('mouseup', h);
                     count(name, 'extra mouseup handler not kept');
                  } else {
                     view._shexpScrollHoldUp = h;
                  }
               });
               return r;
            },
            willDestroyElement: function () {
               var h = this._shexpScrollHoldUp;
               this._shexpScrollHoldUp = null;
               if (h) {
                  $(document).off('mouseup', h);
                  count(name, 'mouseup handler unbound');
               }
               return this._super.apply(this, arguments);
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 132 bulletin_list_drag_scroll (V-1360): ACE ui/game/bulletin/bulletin_list/bulletin_list.js,
   // App.StonehearthBulletinList (a jQuery UI draggable). At a drag's start jQuery UI's drag manager binds a
   // 'scroll.droppable' handler on every ancestor of the list up to the body, and at its end unbinds it from the
   // ancestors the list has then. A list destroyed during a drag has none by then (Ember took it out of the page), so
   // the handlers stayed on the game's page elements, holding the list, until some later drag unbound them. When the
   // list is destroyed during a drag, they are now unbound from its ancestors first.
   fixes.push({
      name: 'bulletin_list_drag_scroll', guard: true, cls: 'StonehearthBulletinList',
      expect: { didInsertElement: '1251/f341b081', willDestroyElement: '118/c6baab4e' },
      install: function (C, P, name) {
         C.reopen({
            willDestroyElement: function () {
               var el = this.$ && this.$();
               var drag = el && el.length ? el.data('ui-draggable') : null;
               if (drag && drag._mouseStarted) {
                  el.parentsUntil('body').unbind('scroll.droppable');
                  count(name, 'destroyed while dragged: scroll handlers unbound');
               }
               return this._super.apply(this, arguments);
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 133 delivery_traces_once (V-1062): ACE ui/game/bulletin/bulletin_dialog/delivery_quest_dialog/
   // delivery_quest_dialog.js (ACE's copy of the stock file), App.StonehearthDeliveryQuestBulletinDialog._startTraces (an
   // observer of the quest's requirements). Its "already started" check was the number of traces, and most traces are
   // added only when their server call answers: a second update of the quest before that started every trace again, and
   // each change was then handled twice while the window was open. The traces are now started once per window. The same
   // fix is in our stonehearth.smod for the stock file (same switch).
   fixes.push({
      name: 'delivery_traces_once', guard: true, cls: 'StonehearthDeliveryQuestBulletinDialog',
      expect: { _startTraces: '1198/cc34badb' },
      install: function (C, P, name) {
         C.reopen({
            _startTraces: function () {
               if (this._shexpTracesStarted) {
                  if (this.get('model.data.requirements')) { count(name, 'second start left out'); }
                  return;
               }
               var r = this._super.apply(this, arguments);
               if (this.get('model.data.requirements')) { this._shexpTracesStarted = true; }
               return r;
            }.observes('model.data.requirements')
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 134-137: ACE ui/game/modes/zones_mode/farm/farm.js, App.StonehearthFarmView (the field panel). Four fixes, each
   // with its own switch.
   // PATCH 134 farm_texts_late (V-1317): the crop properties are drawn by _selectedCropUpdated (an observer of the field's
   // crop details), which returns while the panel's texts (farm_properties.json, fetched by init) have not arrived. When
   // the field's data came first, nothing drew them once the texts came: the properties and statuses stayed empty until
   // the field changed. They are now drawn when the texts arrive (ACE's _selectedCropUpdated, which draws nothing twice).
   fixes.push({
      name: 'farm_texts_late', guard: true, cls: 'StonehearthFarmView',
      expect: { _selectedCropUpdated: '1271/82a0412c' },
      install: function (C, P, name) {
         C.reopen({
            _shexpFarmTextsLate: function () {
               if (this.isDestroying || this.isDestroyed || !this.get('propertyLocalizations') ||
                   !this.get('model.stonehearth:farmer_field')) { return; }
               var before = this.get('cropProperties');
               this._selectedCropUpdated();
               if (!before && this.get('cropProperties')) { count(name, 'drawn when the texts came'); }
            }.observes('propertyLocalizations')
         });
      }
   });

   // PATCH 135 farm_size_refresh (V-1318): the panel is reused when the player clicks another field, and
   // _selectedCropUpdated draws the properties again only when the crop changes. The water range in them is scaled by the
   // field's size (_getSizeMult), so another field of the same crop kept the first field's numbers. They are now drawn
   // again when the field's size differs from the one they were drawn for.
   fixes.push({
      name: 'farm_size_refresh', guard: true, cls: 'StonehearthFarmView',
      expect: { _selectedCropUpdated: '1271/82a0412c', _doUpdateProperties: '6480/6dd6160f' },
      install: function (C, P, name) {
         C.reopen({
            _selectedCropUpdated: function () {
               var field = this.get('model.stonehearth:farmer_field'), size = field && field.size;
               if (field && this.get('propertyLocalizations')) {
                  var key = size ? size.x + 'x' + size.y : '';
                  if (key !== this._shexpFarmSize && this._oldURI && this._oldURI == (field.current_crop_details || {}).uri) {
                     this._oldURI = undefined;   // ACE's "same crop: nothing to draw"
                     count(name, 'drawn again for another field size');
                  }
                  this._shexpFarmSize = key;
               }
               return this._super.apply(this, arguments);
            }.observes('model.stonehearth:farmer_field.current_crop_details')
         });
      }
   });

   // PATCH 136 farm_flood_rows (V-1319; behaviour: the panel shows rows it hid): the flood / frost rows (the crop's flood
   // preference and the field's flooded / frozen status) are made only for a crop whose water level matters (a water
   // range). The server slows every crop on a flooded or frozen field by the crop's multipliers anyway
   // (ace_farmer_field_component.lua _set_growth_factors; ACE's farming service gives each crop the defaults, x4 flooded,
   // x10 frozen), so for the crops whose climate ignores water (temperate_staple and the other IRRELEVANT ones) the panel
   // hid what slowed them. For such a crop the two rows are now made and shown too, when a multiplier is not 1 (or the
   // crop needs flooding to grow), with ACE's own rules (the blocks below are ACE's, MIT, as in 0.9.6.22c), and a crop
   // that needs flooding shows as stopped when it is not flooded, as ACE does for the others. The water rows stay hidden.
   var farmFloodProperty = function (view, localizations, details) {
      var floodType = view._FLOOD_ICONS.DRY;
      var floodTooltip = localizations.flooded.prefers_not;
      var requireFlooding = details.require_flooding_to_grow;
      var floodingMultiplier = details.flood_period_multiplier;
      var frozenMultiplier = details.frozen_period_multiplier;
      if (requireFlooding) {
         floodType = view._FLOOD_ICONS.REQUIRED;
         floodTooltip = localizations.flooded.requires;
      }
      else if (floodingMultiplier < 1) {
         floodType = view._FLOOD_ICONS.FASTER;
         floodTooltip = localizations.flooded.prefers;
      }
      else if (floodingMultiplier > 1) {
         floodType = view._FLOOD_ICONS.DRY;
         floodTooltip = localizations.flooded.prefers_not;
      }
      return {
         name: 'floodPreference',
         tooltipTitle: localizations.flooded.property_name,
         requireFlooding: requireFlooding,
         floodingMultiplier: floodingMultiplier,
         frozenMultiplier: frozenMultiplier,
         icon: view._IMAGES_DIR + 'property_flood_' + floodType + '.png',
         tooltip: floodTooltip
      };
   };
   var farmFloodStatus = function (view, localizations, field, floodPreference) {
      var is_flooded = field.flooded, is_frozen = field.frozen;
      var status = view._STATUSES.AVERAGE;
      var flood_icon = view._FLOOD_ICONS.DRY;
      var flood_tooltip = localizations.flooded.current_not_flooded;
      if (is_frozen) {
         // frozen status takes precendence over flooding
         flood_tooltip = localizations.frozen.current_frozen;
         flood_icon = view._FLOOD_ICONS.FROZEN;
         if (floodPreference.frozenMultiplier < 1) {
            status = view._STATUSES.OPTIMAL;
         }
         else if (floodPreference.frozenMultiplier > 1) {
            status = view._STATUSES.POOR;
         }
      }
      else {
         if (is_flooded) {
            flood_tooltip = localizations.flooded.current_flooded;
         }
         if (floodPreference.requireFlooding) {
            if (!is_flooded) {
               status = view._STATUSES.BAD;
               flood_icon = view._FLOOD_ICONS.DRY_STOPPED;
            }
            else {
               status = view._STATUSES.OPTIMAL;
               flood_icon = view._FLOOD_ICONS.REQUIRED;
            }
         }
         else if (floodPreference.floodingMultiplier < 1) {
            if (!is_flooded) {
               status = view._STATUSES.POOR;
               flood_icon = view._FLOOD_ICONS.DRY_SLOWER;
            }
            else {
               status = view._STATUSES.OPTIMAL;
               flood_icon = view._FLOOD_ICONS.FASTER;
            }
         }
         else if (floodPreference.floodingMultiplier > 1) {
            if (is_flooded) {
               status = view._STATUSES.POOR;
               flood_icon = view._FLOOD_ICONS.SLOWER;
            }
            else {
               status = view._STATUSES.OPTIMAL;
            }
         }
         else if (is_flooded) {
            flood_icon = view._FLOOD_ICONS.REQUIRED;
         }
      }
      return {
         name: 'currentFlooded',
         icon: view._IMAGES_DIR + 'property_flood_' + flood_icon + '.png',
         status: status,
         tooltipTitle: localizations.flooded.status_name,
         tooltip: flood_tooltip,
         i18n_data: {
            flooded_status: 'text-' + status
         }
      };
   };
   fixes.push({
      name: 'farm_flood_rows', guard: true, cls: 'StonehearthFarmView',
      expect: { _doUpdateProperties: '6480/6dd6160f', _doUpdateStatuses: '9928/ce54651f' },
      install: function (C, P, name) {
         C.reopen({
            _doUpdateProperties: function (localizations, field_sv) {
               var props = this._super.apply(this, arguments);
               this._shexpFloodOnly = false;
               var details = field_sv && field_sv.current_crop_details;
               if (props && !props.waterAffinity && details && localizations && localizations.flooded &&
                   (details.require_flooding_to_grow ||
                    (details.flood_period_multiplier != null && details.flood_period_multiplier != 1) ||
                    (details.frozen_period_multiplier != null && details.frozen_period_multiplier != 1))) {
                  var fp = farmFloodProperty(this, localizations, details);
                  props.floodPreference = fp;
                  this._setTooltipData(fp);
                  this._createPropertyTooltip(this.$('#floodPreference'), fp.name);
                  this._shexpFloodOnly = true;
                  count(name, 'flood row of a crop without a water range');
               }
               Ember.run.scheduleOnce('afterRender', this, '_shexpFloodCells');
               return props;
            },
            _doUpdateStatuses: function () {
               var statuses = this._super.apply(this, arguments);
               var props = this.get('cropProperties'), localizations = this.get('propertyLocalizations');
               var field = this.get('model.stonehearth:farmer_field');
               if (statuses && this._shexpFloodOnly && props && props.floodPreference && !props.waterAffinity && field && localizations) {
                  var cf = farmFloodStatus(this, localizations, field, props.floodPreference);
                  statuses.currentFlooded = cf;
                  this._setTooltipData(cf);
                  this._createPropertyTooltip(this.$('#currentFlooded'), cf.name);
                  this._applyStatus(this.$('#currentFlooded'), cf.status);
                  var rg = statuses.relativeGrowthTime;
                  if (cf.status == this._STATUSES.BAD && rg) {   // ACE: a crop that needs flooding, not flooded: stopped
                     rg.icon = this._IMAGES_DIR + 'property_growth_time_' + this._GROWTH_TIMES.LONGER + '.png';
                     rg.tooltip = localizations.growth_time.stopped;
                     rg.status = this._STATUSES.BAD;
                     this._setTooltipData(rg);
                     this._applyStatus(this.$('#relativeGrowthTime'), rg.status);
                  }
               }
               Ember.run.scheduleOnce('afterRender', this, '_shexpFloodCells');
               return statuses;
            },
            // the flood cells are bound to showWater (hidden without a water range); shown for these crops after each
            // render (Ember sets that class in the render before)
            _shexpFloodCells: function () {
               if (this.isDestroying || this.isDestroyed || !this.$ || !this.$()) { return; }
               var show = !!this.get('showWater') || !!this._shexpFloodOnly;
               this.$('#floodPreference, #currentFlooded').closest('td').toggleClass('hidden', !show);
            }
         });
      }
   });

   // PATCH 137 farm_light_edge (V-1320): the light status was "optimal" up to and including the top of the crop's best
   // light range (ACE: level > max is "average"), but the server takes the next range from its lower bound on
   // (ace_town_service.lua _get_modifier_from_level: level >= min_level), so a field exactly at that top grows with the
   // next range's slower multiplier. A field exactly there now shows "average" when that range is slower.
   fixes.push({
      name: 'farm_light_edge', guard: true, cls: 'StonehearthFarmView',
      expect: { _doUpdateStatuses: '9928/ce54651f', _getBestAffinityRange: '496/475e8c2f' },
      install: function (C, P, name) {
         C.reopen({
            _doUpdateStatuses: function () {
               var statuses = this._super.apply(this, arguments);
               var props = this.get('cropProperties'), light = props && props.lightAffinity;
               var cur = statuses && statuses.currentLightLevel, ranges = this._lightAffinities;
               var level = this.get('model.stonehearth:farmer_field.sunlight_level');
               if (cur && light && light.max_light_level != null && level === light.max_light_level &&
                   cur.status === this._STATUSES.OPTIMAL && ranges && ranges.best_affinity && ranges.next_affinity &&
                   ranges.next_affinity.period_multiplier > ranges.best_affinity.period_multiplier) {
                  cur.status = this._STATUSES.AVERAGE;
                  this._applyStatus(this.$('#currentLightLevel'), cur.status);
                  count(name, 'light at the top of the range: average');
               }
               return statuses;
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 138 cost_list_crafters_once (V-1065): ACE ui/game/modes/build_mode/building_designer_3/cost_list/cost_list.js,
   // App.StonehearthBuildingCostListView._updateCraftableItems. It looks for the job's entry of an item with a loop to
   // crafters.count, which an array does not have (undefined), so the loop never ran and every recipe of a job for that
   // item added one more entry: the "missing crafter" tooltip listed such a job once per recipe. The loop now runs to
   // .length, so a job is listed once, with the lowest level of its recipes for the item; that level comparison treats a
   // recipe without a level as level 1 (as the level it sets does), so a merged entry keeps the lowest level. Otherwise
   // ACE's function (MIT; stonehearth_ace 0.9.6.22c) as it was, the changed lines marked [stonehearth_expanded]. ACE only:
   // our baked stock cost_list.js has no such loop.
   fixes.push({
      name: 'cost_list_crafters_once', guard: true, cls: 'StonehearthBuildingCostListView',
      expect: { _updateCraftableItems: '2203/3b7933d6' },
      install: function (C, P, name) {
         C.reopen({
            _updateCraftableItems: function() {
               var self = this;

               var craftableProducts = {};
               var jobData = App.jobController.getJobControllerData();
               if (!jobData || !jobData.jobs) {
                  return;
               }

               _.forEach(jobData.jobs, function(jobControllerInfo, jobUri) {
                  if (!jobControllerInfo.recipe_list) {
                     return;
                  }

                  var highestLevel = jobControllerInfo.highest_level;

                  _.forEach(jobControllerInfo.recipe_list, function(category) {
                     _.forEach(category.recipes, function(recipe_info, recipe_key) {
                        var recipe = recipe_info.recipe;

                        if (recipe.manual_unlock && !jobControllerInfo.manually_unlocked[recipe.recipe_key]) {
                           // do not show if no one can craft it
                           return;
                        }

                        var product_uri = recipe.product_uri;
                        var craftable = craftableProducts[product_uri];
                        if (!craftable) {
                           craftable = { crafters: [] };
                           craftableProducts[product_uri] = craftable;
                        }

                        var jobCraftable;
                        for (var i = 0; i < craftable.crafters.length; i++) {   // [stonehearth_expanded] ACE: crafters.count
                           if (craftable.crafters[i].jobUri == jobUri) {
                              jobCraftable = craftable.crafters[i];
                              count(name, 'another recipe of the same job: one entry');   // [stonehearth_expanded]
                              break;
                           }
                        }

                        if (!jobCraftable) {
                           jobCraftable = { jobUri: jobUri};
                           craftable.crafters.push(jobCraftable);
                        }

                        if (!jobCraftable.level || jobCraftable.level > (recipe.level_requirement || 1)) {   // [stonehearth_expanded] ACE: > recipe.level_requirement
                           jobCraftable.level = recipe.level_requirement || 1;
                           jobCraftable.craftable = jobControllerInfo.num_members > 0 && jobCraftable.level <= highestLevel;
                        }
                     });
                  });
               });

               radiant.each(craftableProducts, function(uri, craftable) {
                  var isCraftable = false;
                  _.forEach(craftable.crafters, function(jobCraftable) {
                     isCraftable |= jobCraftable.craftable;
                  });
                  craftable.craftable = isCraftable;
               });

               self._craftableItems = craftableProducts;
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 139 reembark_gold_copy (V-1491): ACE ui/game/bulletin/bulletin_dialog/reembarkation_dialog/reembarkation_dialog.js
   // (ACE's copy of the stock file), App.StonehearthReembarkationBulletinDialog._updateItems. For the gold it lists it
   // copies the town's first gold item (radiant.shallow_copy) and sets the copy's stack count to one bag's gold - but the
   // shallow copy shares the item's stonehearth:stacks object, so that write went into the item tracker's own data: at the
   // next update the town's gold was counted with that item at one bag (1,000 gold in one item: two bags, then one). The
   // copy now gets its own stacks object. Otherwise ACE's function (MIT; stonehearth_ace 0.9.6.22c) as it was, the added
   // line marked [stonehearth_expanded]. The same fix is in our stonehearth.smod for the stock file (same switch).
   fixes.push({
      name: 'reembark_gold_copy', guard: true, cls: 'StonehearthReembarkationBulletinDialog',
      expect: { _updateItems: '3375/735b98b7' },
      install: function (C, P, name) {
         C.reopen({
            _updateItems: function () {
               var self = this;
               var srcItems = {};

               // Recreate the sellable item list.
               radiant.each(self.get('sellableItemsTrackingData'), function (uriKey, uriEntry) {
                  radiant.each(uriEntry.item_qualities, function (itemQualityKey, item) {
                     var key = uriEntry.uri + App.constants.item_quality.KEY_SEPARATOR + itemQualityKey;
                     srcItems[key] = radiant.shallow_copy(uriEntry);
                     srcItems[key].count = item.count;
                     srcItems[key].item_quality = itemQualityKey;
                     srcItems[key].remove = true;
                  });
               });

               // Add gold and special town bonus "items".
               radiant.each(self.get('ownedItemsTrackingData'), function (uriKey, uriEntry) {
                  if (uriKey == GOLD_URI) {
                     var goldCount = 0;
                     radiant.each(uriEntry.items, function (_, item) {
                        goldCount += item['stonehearth:stacks'].stacks;
                     });
                     var goldBagsCount = Math.floor(goldCount / App.constants.reembarkation.gold_per_bag);
                     var key = uriEntry.uri + App.constants.item_quality.KEY_SEPARATOR + '1';
                     if (goldBagsCount > 0) {
                        srcItems[key] = radiant.shallow_copy(uriEntry);
                        srcItems[key].count = goldBagsCount;
                        srcItems[key].item_quality = 1;

                        srcItems[key].items = {};
                        var itemKey = Object.keys(uriEntry.items)[0]
                        srcItems[key].items[itemKey] = radiant.shallow_copy(uriEntry.items[itemKey]);
                        srcItems[key].items[itemKey]['stonehearth:stacks'] = radiant.shallow_copy(uriEntry.items[itemKey]['stonehearth:stacks']);   // [stonehearth_expanded] the copy's own stacks
                        srcItems[key].items[itemKey]['stonehearth:stacks'].stacks = App.constants.reembarkation.gold_per_bag;
                     }
                  } else {
                     var catalogData = App.catalog.getCatalogData(uriEntry.uri);
                     if (catalogData && catalogData.reembark_version) { // added nil check; should only matter if your inventory tracker is messed up
                        radiant.each(uriEntry.item_qualities, function (itemQualityKey, item) {
                           var key = catalogData.reembark_version + App.constants.item_quality.KEY_SEPARATOR + itemQualityKey;
                           srcItems[key] = radiant.shallow_copy(uriEntry);
                           srcItems[key].uri = catalogData.reembark_version;
                           // ACE changed this line:
                           srcItems[key].count = catalogData.reembark_max_count ? Math.min(item.count, catalogData.reembark_max_count) : 1;
                           srcItems[key].item_quality = itemQualityKey;
                           // ACE added these lines:
                           srcItems[key].remove = catalogData.remove === false ? false : true;
                           srcItems[key].remove_uri = uriEntry.uri
                        });
                     }
                  }
               });

               // Remove dstItems that are no longer valid.
               var dstItems = self.get('dstItems');
               radiant.each(dstItems, function (key, entry) {
                  if (!srcItems[key]) {
                     delete dstItems[key];
                  } else {
                     var count = Math.min(srcItems[key].count, dstItems[key].count);
                     dstItems[key].count = count;
                     srcItems[key].count -= count;
                     if (srcItems[key].count == 0) {
                        delete srcItems[key];
                     }
                  }
               });

               self.set('srcItems', srcItems);
               self.set('dstItems', dstItems);
               self.notifyPropertyChange('srcItems');
               self.notifyPropertyChange('dstItems');
            }.observes('sellableItemsTrackingData', 'ownedItemsTrackingData')
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 140 character_sheet_esc_once (V-1359): ACE ui/game/character_sheets/citizen_character_sheet/
   // citizen_character_sheet.js, App.StonehearthCitizenCharacterSheetView. ACE keeps one character sheet and shows it
   // for the next hearthling (show), and its show pushes the sheet onto the Esc stack (App.stonehearth.modalStack) each
   // time, also when it is already there; its dismiss removes one entry. Each switch to another hearthling added one
   // more: Esc then closed the sheet before a dialog opened over it, and later presses of Esc went to the hidden sheet's
   // leftover entries. A sheet already on the stack is now not added again (it keeps its place).
   fixes.push({
      name: 'character_sheet_esc_once', guard: true, cls: 'StonehearthCitizenCharacterSheetView',
      expect: { show: '85/5510d9e1', dismiss: '213/9856996c' },
      install: function (C, P, name) {
         C.reopen({
            show: function () {
               var stack = window.App && App.stonehearth && App.stonehearth.modalStack;
               var had = !!stack && stack.indexOf(this) >= 0;
               var r = this._super.apply(this, arguments);
               if (had) {
                  var last = stack.lastIndexOf(this);
                  if (last > stack.indexOf(this)) {
                     stack.splice(last, 1);
                     count(name, 'already on the Esc stack: not added again');
                  }
               }
               return r;
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 141 preset_enter_valid (V-1316): ACE ui/game/modes/zones_mode/stockpile/stockpile.js,
   // App.StonehearthStockpileView. The storage window's preset list shows only the presets with a material this
   // container can take; Enter in its search box loaded the custom preset of that name anyway, and a preset without any
   // such material set the container's filter to nothing (it then took no items). Loading such a preset now does
   // nothing, as Enter on a name without a preset (the list never offers it).
   fixes.push({
      name: 'preset_enter_valid', guard: true, cls: 'StonehearthStockpileView',
      expect: { _loadPreset: '346/17bc2355', _getPreset: '194/e0be81e1' },
      install: function (C, P, name) {
         C.reopen({
            _loadPreset: function (preset) {
               var real = preset ? this._getPreset(preset.name, preset.default) : null;
               if (real && !(real.valid_materials && real.valid_materials.length)) {
                  count(name, 'preset without a material for this container not loaded');
                  return;
               }
               return this._super.apply(this, arguments);
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 142 pet_picker_real_pets (V-1313; behaviour, needs a play test): ACE ui/game/people_picker/people_picker.js,
   // App.StonehearthPeoplePickerView._onEntitySelected. The owner picker follows the selection: a newly selected entity
   // with an ownable_object component (a bed, a chair) becomes its target, anything else closes it. ACE's pet owner
   // picker (pet_ownership_picker.js, a pet's "change owner" command) is this view too, so with it open a click on a bed
   // made the bed its target, and picking a hearthling then sent set_pet_owner for the bed (the server now refuses that:
   // ACE PATCH 157 pet_owner_real_pets). In a picker whose target is a pet, a selection without a pet component now
   // closes the picker, as ACE closes it for anything that cannot be owned (pets themselves have no ownable_object, so
   // another pet closed it before too). Bed and other owner pickers are unchanged. Otherwise ACE's function (MIT;
   // stonehearth_ace 0.9.6.22c) as it was, the changed lines marked [stonehearth_expanded].
   fixes.push({
      name: 'pet_picker_real_pets', guard: true, cls: 'StonehearthPeoplePickerView',
      expect: { _onEntitySelected: '1067/1eafbfba' },
      install: function (C, P, name) {
         C.reopen({
            _onEntitySelected: function(e) {
               var self = this;
               var entity = e.selected_entity

               if (self.isDestroying || self.isDestroyed) {
                  return;
               }
               var petPicker = !!self.get('model.stonehearth:pet');   // [stonehearth_expanded] its target is a pet

               if (!entity) {
                  self.destroy();
               }

               if (self.selectedEntityTrace) {
                  self.selectedEntityTrace.destroy();
               }

               self.selectedEntityTrace = new StonehearthDataTrace(entity, self.components)
                  .progress(function(result) {
                     var ownable = result.get('stonehearth:ownable_object');
                     if (ownable && petPicker && !result.get('stonehearth:pet')) {   // [stonehearth_expanded] not a pet
                        count(name, 'not a pet: pet owner picker closed');
                        ownable = null;
                     }
                     if (ownable) {
                        self.set('uri', result.__self); // set uri for newly selected entity

                        var pop = App.population.getPopulationData();
                        if (pop) {
                           if (pop.citizens && pop.citizens.size != null) {
                              var citizens = radiant.map_to_array(pop.citizens, self._citizensMapFilter);
                              self.set('citizensArrayData', citizens);
                           }
                        }
                     } else {
                        self.destroy();
                     }
                  })
                  .fail(function(e) {
                     console.log(e);
                  });
            }
         });
      }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 205 workshop_rebuild_handlers (V-1358, V-683; AOC fixes them, we did not: docs\aoc_missing_fixes.md):
   // ACE ui/game/show_workshop/show_team_workshop.js, App.StonehearthTeamCrafterView._build_workshop_ui. It runs again at
   // every change of a workshop's recipe list (_contentChanged observes 'recipes') and each run binds, with no off
   // first: a document keyup / keydown handler (namespace show_team_workshop), the craft button's hover pair, the
   // category rows' delegated mouseenter / mouseleave pair, the search box's keydown / keyup pair and the search area's
   // focusin / focusout pair. Workshop views are kept for the whole session (one per job, never destroyed), so these
   // piled up: after N rebuilds every key press anywhere ran _updateCraftInsertShown N times per workshop, and every key
   // in the search box ran the recipe filter N times. Now after a rebuild only that rebuild's handlers stay at those
   // sites: the previous build's ones of the same view are removed by their exact function (they do the same thing for
   // the same view). Handlers of other workshop views, of other mods and PATCH 131's mouseup are not touched.
   // Also (V-683): the build sets _focusCheckIntervalID = null; a rebuild while the search settings' 100 ms hide check
   // ran lost that check's handle, so it was never cleared and set showSearchSettings false every 100 ms for the rest
   // of the session (also while the search box had the focus again). The running check's handle is kept now, so the
   // check ends itself as it does without a rebuild.
   // AOC 0.99.2+ fixes both with its own replacements of the same function (assigned to the class prototype before the
   // game loads): with those in the slot the print differs and this fix stands down (one fix runs); with ours in the
   // slot, AOC's checks of ACE's function skip theirs.
   var WS_SITES = [
      { sel: null, types: ['keyup', 'keydown'], ns: 'show_team_workshop' },   // null: the document
      { sel: '#craftButton', types: ['mouseenter', 'mouseleave'], ns: '' },
      { sel: '.category', types: ['mouseenter', 'mouseleave'], ns: '', deleg: '.itemContainer' },
      { sel: '#searchInput', types: ['keydown', 'keyup'], ns: '' },
      { sel: '#searchContainer', types: ['focusin', 'focusout'], ns: '' }
   ];
   var wsHandlers = function (view) {
      var out = [];
      $.each(WS_SITES, function (_, site) {
         var q = site.sel ? view.$(site.sel) : $(document);
         $.each(q ? q.toArray() : [], function (_, el) {
            $.each($._data(el, 'events') || {}, function (_, list) {
               $.each(list || [], function (_, h) {
                  if (site.types.indexOf(h.origType) < 0 || (h.namespace || '') !== site.ns || (h.selector || null) !== (site.deleg || null)) { return; }
                  out.push({ el: el, type: h.origType, sel: h.selector, fn: h.handler });
               });
            });
         });
      });
      return out;
   };
   var wsFind = function (list, el, type, fn) {
      return $.grep(list, function (h) { return h.el === el && h.type === type && (fn === undefined || h.fn === fn); }).length > 0;
   };
   var installRebuildHandlers = function (C, name) {
      C.reopen({
         _build_workshop_ui: function () {
            var view = this, before = wsHandlers(view), pending = view._focusCheckIntervalID;
            try {
               return this._super.apply(this, arguments);
            } finally {
               if (pending != null && view._focusCheckIntervalID == null) {
                  view._focusCheckIntervalID = pending;   // the hide check that is running: it clears this handle itself
                  count(name, 'running search hide check kept');
               }
               var added = $.grep(wsHandlers(view), function (h) { return !wsFind(before, h.el, h.type, h.fn); });
               var root = view.$ && view.$(), rootEl = root && root[0], kept = [];
               $.each(view._shexpWsBound || [], function (_, p) {
                  if (wsFind(added, p.el, p.type)) {
                     $(p.el).off(p.type, p.sel, p.fn);   // this build bound the same site again
                     count(name, 'previous build\'s handler removed');
                  } else if (p.el === document || (rootEl && $.contains(rootEl, p.el))) {
                     kept.push(p);
                  }   // else: its element left the view (re-rendered) and took its handlers with it
               });
               view._shexpWsBound = kept.concat(added);
            }
         }
      });
   };
   fixes.push({
      name: 'workshop_rebuild_handlers', guard: true, cls: 'StonehearthTeamCrafterView',
      variants: [
         { ace: '0.9.6.22 - 0.9.6.22c', expect: { _build_workshop_ui: '7604/bde68da1' },
           install: function (C, P, name) { installRebuildHandlers(C, name); } },
         { ace: '0.9.6.21b', expect: { _build_workshop_ui: '7414/c08cf038' },
           install: function (C, P, name) { installRebuildHandlers(C, name); } }
      ]
   });

   // ---------------------------------------------------------------------------------------------------------------------
   // PATCH 211 planter_unlock_sort (GAMEPLAY UI, the user's yes 2026-12-05; V-794; docs\aoc_gameplay_fixes_ace.md):
   // ACE ui/game/modes/planter/planter.js (the same in 0.9.6.21b-0.9.6.22c), App.AcePlanterTypePaletteView, the
   // herbalist planter's crop list. Its crop-list answer (didInsertElement) marks each crop locked or not
   // (_updateLockedCrops) and sorts the list once, unlocked crops first (_sortWithoutQuality). When that answer comes
   // before the farmer job info (the view's model, traced from its uri), _isCropLocked answers "locked" for every crop
   // ("Too early. We'll recheck later."), so the list was sorted as if all were locked. The recheck (_updateLockedCrops,
   // observing model.manually_unlocked) then set the right locks but did not sort again: unlocked crops stayed between
   // or after locked ones. Now every later run of _updateLockedCrops (not the first one with crops, which is the answer's
   // own call, sorted by ACE right after it) sorts the list again with ACE's own comparator when its order changed. The
   // locks, the comparator and the clicks are ACE's.
   // With AOC: its V-794 (in its V-198 / V-199 palette code) makes the answer wait for the job info instead; it reopens
   // didInsertElement, not the two functions checked here, so both run: with AOC's wait the order is already right and
   // ours finds nothing to change; if AOC's wait gives up, ours sorts at the recheck.
   var installPlanterUnlockSort = function (C, name) {
      C.reopen({
         _updateLockedCrops: function () {
            var result = this._super.apply(this, arguments);
            var crops = this.get('cropTypes');
            if (crops && crops.length) {
               if (!this._shexpLocksSeen) {
                  this._shexpLocksSeen = true;   // the crop-list answer's own call: ACE sorts right after it
               } else {
                  var sorted = crops.slice().sort(this._sortWithoutQuality);
                  var changed = false;
                  for (var i = 0; i < sorted.length; i++) {
                     if (sorted[i] !== crops[i]) { changed = true; break; }
                  }
                  if (changed) {
                     this.set('cropTypes', sorted);
                     count(name, 'crop list sorted again after the unlock data');
                  }
               }
            }
            return result;
         }.observes('model.manually_unlocked')   // ACE's observer (a reopened method without it would lose it)
      });
   };
   fixes.push({
      name: 'planter_unlock_sort', guard: true, cls: 'AcePlanterTypePaletteView',
      expect: { _updateLockedCrops: '954/700e637f', _sortWithoutQuality: '692/0be853c0' },
      install: function (C, P, name) { installPlanterUnlockSort(C, name); }
   });

   // ---------------------------------------------------------------------------------------------------------------------
   function readSwitch(fix, done) {
      var key = 'mods.stonehearth.stonehearth_expanded_' + fix.name;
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

   function offNote(fix) {
      return fix.guard ? 'off (switched off)' : 'off (opt-in: mods.stonehearth.stonehearth_expanded_' + fix.name + ' = 1)';
   }
   function installOne(fix, value) {
      var on = U.switchOn('mods.stonehearth.stonehearth_expanded_' + fix.name, value, !!fix.guard);
      if (!on) {
         note(fix.name, offNote(fix));
         return;
      }
      applyFix(fix);
   }

   // a fix with early: true (PATCH 105) is installed when this file loads - the traces it is about start before the game
   // has loaded - and undone if its switch, read right after, says off (an install may return its undo function)
   function installEarly(fix) {
      fix.loaded = loadedPrints(fix);
      fix.loadedAlt = loadedPrints(fix, true);
      var done = applyFix(fix);
      readSwitch(fix, function (value) {
         if (U.switchOn('mods.stonehearth.stonehearth_expanded_' + fix.name, value, !!fix.guard)) { return; }
         if (typeof done === 'function') {
            try { done(); } catch (e) { console.log('stonehearth_expanded_ace ui: ' + fix.name + ': undo failed: ' + e); }
         }
         delete U.variant[fix.name];
         note(fix.name, offNote(fix));
      });
   }

   // the variant whose prints match is installed; returns false (not applied), true, or the install's undo function
   function applyFix(fix) {
      var C = null, P, prints;
      if (fix.locate) {
         // not an Ember class: the object whose methods are replaced (and, for a jQuery UI widget, ACE's own functions)
         var loc = null;
         try { loc = fix.locate(); } catch (e) { loc = null; }
         if (!loc) { note(fix.name, 'NOT applied: its ACE object is not defined'); return false; }
         P = loc.proto || loc;
         prints = loc.prints || P;
      } else {
         C = window.App && App[fix.cls];
         if (!C || typeof C.proto !== 'function') { note(fix.name, 'NOT applied: App.' + fix.cls + ' is not defined'); return false; }
         P = prints = C.proto();
      }
      // the ACE functions as they are now ('action <name>' = an Ember action). A fix with variants (one per ACE version,
      // fix.variants = [{ ace, expect, install }]) installs the first whose prints all match; else fix.expect / install.
      var variants = fix.variants || [{ expect: fix.expect, install: fix.install }];
      var chosen = null, origs = null, bads = [];
      $.each(variants, function (_, v) {
         var o = {}, bad = [];
         $.each(v.expect, function (method, print) {
            var m = /^action (.+)$/.exec(method);
            var fn = m ? ((prints._actions || prints.actions || {})[m[1]]) : prints[method];
            o[method] = fn;
            var got = fix.loaded && fix.loaded[method] !== undefined ? fix.loaded[method] : U.srcPrint(fn);
            var gotAlt = fix.loadedAlt && fix.loadedAlt[method] !== undefined ? fix.loadedAlt[method] : U.srcPrintAlt(fn);
            if (got !== print && gotAlt !== print) { bad.push(method + ' ' + got + ' (expected ' + print + ')'); }
         });
         if (!bad.length) { chosen = v; origs = o; return false; }
         bads.push((v.ace ? 'for ACE ' + v.ace + ': ' : '') + bad.join(', '));
      });
      if (!chosen) { note(fix.name, 'NOT applied: ACE changed ' + bads.join('; ')); return false; }
      try {
         var undo = chosen.install(C, P, fix.name, origs);
         if (C) { C.proto(); }   // re-applies the mixins, so views made before this use the new methods too
         if (chosen.ace) {
            U.variant[fix.name] = chosen.ace;
            console.log('stonehearth_expanded_ace ui: ' + fix.name + ': the variant for ACE ' + chosen.ace);
         }
         note(fix.name, 'applied');
         return typeof undo === 'function' ? undo : true;
      } catch (e) {
         note(fix.name, 'NOT applied: ' + e);
         return false;
      }
   }

   // the prints of every fix's ACE functions as loaded, before any of our fixes wraps one: two fixes may check the same
   // ACE function (PATCH 62 wraps _initializeAppealTooltips, PATCH 72 checks it), and the order in which the switches
   // are answered must not decide whether the second one applies
   // (alt: the prints of U.srcPrintAlt instead, the Classic engine's "function (" form)
   function loadedPrints(fix, alt) {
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
      var out = {}, methods = {};
      $.each(fix.variants || [{ expect: fix.expect }], function (_, v) { $.each(v.expect, function (method) { methods[method] = 1; }); });
      $.each(methods, function (method) {
         var m = /^action (.+)$/.exec(method);
         out[method] = (alt ? U.srcPrintAlt : U.srcPrint)(m ? ((prints._actions || prints.actions || {})[m[1]]) : prints[method]);
      });
      return out;
   }

   U.installAll = function () {
      $.each(fixes, function (_, fix) { if (!fix.early) { fix.loaded = loadedPrints(fix); fix.loadedAlt = loadedPrints(fix, true); } });
      $.each(fixes, function (_, fix) {
         if (fix.early) { return; }   // installed when this file loaded
         readSwitch(fix, function (value) { installOne(fix, value); });
      });
   };
   U.fixes = fixes;

   $.each(fixes, function (_, fix) { if (fix.early) { installEarly(fix); } });

   // Settings > Sound "Restore default main menu music" (1.1 item 1, user 2026-11-28). PATCH 25 (event_menu_music,
   // stonehearth_expanded_ace_client.lua) plays the music of a switched-on ACE season event on the main menu; On brings
   // back the game's own title music. Saved as PATCH 25's switch mods.stonehearth.stonehearth_expanded_event_menu_music
   // (On = 0, Off = 1 = the default) and applied at once after OK through the client call
   // stonehearth_expanded_ace:set_menu_music (call_handlers/menu_music_call_handler.lua). The row goes into the settings
   // registry of stonehearth_expanded_settings (tab 'sound'); only this mod registers it, so without it there is no row.
   // Registered when this file loads (the registry takes entries before and after the Settings window is made).
   (function () {
      var T = function (key, english) { return window.stonehearthExpandedText ? window.stonehearthExpandedText(key, english) : english; };
      var OFF = { '0': 1, 'false': 1, 'off': 1 };
      var entry = {
         key: 'menu_music', cfg: 'mods.stonehearth.stonehearth_expanded_event_menu_music', tab: 'sound',
         label: T('ace.menu_music.label', 'Restore default main menu music'), restart: false, def: 1,
         // what PATCH 25 reads by its switch rule: an off value is On here; anything else (1, unset, an event name to preview) Off
         savedAs: function (v) { return (v === 0 || v === false || OFF[String(v).toLowerCase().replace(/^\s+|\s+$/g, '')]) ? 0 : 1; },
         text: T('ace.menu_music.text',
                 'With ACE, the main menu plays the music of an active season event, such as Firstbloom.'),
         options: [
            { value: 0, label: T('ace.menu_music.on', 'On'), ram: 0, vram: 0,
              text: T('ace.menu_music.on_text', 'Always the game\'s own title music.') },
            { value: 1, label: T('ace.menu_music.off', 'Off'), ram: 0, vram: 0,
              text: T('ace.menu_music.off_text', 'The active season event\'s music, else the title music.') }
         ],
         onSave: function (v) {
            radiant.call('stonehearth_expanded_ace:set_menu_music', v)
               .done(function (r) { console.log('stonehearth_expanded_ace: menu music from the Settings page: ' + (r && r.result)); })
               .fail(function (e) { console.log('stonehearth_expanded_ace: set_menu_music failed: ' + JSON.stringify(e)); });
         }
      };
      window.ShExpSettings = window.ShExpSettings || { entries: [] };
      if (ShExpSettings.register) { ShExpSettings.register(entry); } else { ShExpSettings.entries.push(entry); }
      U.menuMusicRow = entry;   // (in-game check)
   })();

   if (window.App && typeof App.waitForGameLoad === 'function') {
      App.waitForGameLoad().then(U.installAll);
   } else {
      $(function () { U.installAll(); });
   }
})();

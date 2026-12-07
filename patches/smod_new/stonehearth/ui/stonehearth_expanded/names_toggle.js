// Stonehearth Expanded (1.1 item 7, user 2026-11-28 / 2026-12-04: "Toggle, if alt is free then yes"): tap Left Alt on
// its own to show or hide your hearthlings' names above their heads. Alt alone has no binding in the base game or ACE,
// but it is part of combos (Alt+Enter, Alt+Z, Alt + click = ping, Alt + wheel = mining height, ACE's Alt+W/M/U/D/F), so
// only a clean tap counts: Left Alt down and up again within TAP_MS, with no other key, mouse button or wheel in
// between, Ctrl and Shift not held (Ctrl + Right Alt is AltGr on European keyboards; Right Alt never counts), and no
// text field focused (chat, rename). The labels themselves are drawn by client Lua
// (stonehearth/stonehearth_expanded/names_client.lua, function stonehearth:stonehearth_expanded_toggle_names, which
// also holds the off switch mods.stonehearth_expanded_names.alt_toggle).
// Key events here are the game window's real Win32 key messages (the engine's browser translator; autorepeat is
// filtered), so the key releases GLFW makes up when the window loses focus never reach this script: Alt+Tab away does
// not toggle. An Alt release that comes back with the window after Alt+Tab is too late to count (TAP_MS).
// Loaded by the patched app.js (_shexpBakedUi). ES5 only (the Classic interface engine is Chrome 54).
(function () {
   if (window.stonehearthExpandedNamesToggle) { return; }
   window.stonehearthExpandedNamesToggle = true;

   var TAP_MS = 600;
   var downAt = 0;   // when the pending Left Alt tap began (0: none pending)

   var isLeftAlt = function (e) {
      if (e.code) { return e.code === 'AltLeft'; }
      return e.keyCode === 18 && e.location === 1;   // KeyboardEvent.DOM_KEY_LOCATION_LEFT
   };
   var inTextField = function (e) {
      var t = e.target || document.activeElement;
      if (!t || !t.tagName) { return false; }
      var tag = t.tagName.toUpperCase();
      return tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || t.isContentEditable === true;
   };
   var cancel = function () { downAt = 0; };

   var toggle = function () {
      if (!window.radiant || typeof radiant.call !== 'function') { return; }
      try {
         radiant.call('stonehearth:stonehearth_expanded_toggle_names');
      } catch (err) {
         // (no game yet: title screen, loading) nothing to show names on
      }
   };

   document.addEventListener('keydown', function (e) {
      if (isLeftAlt(e)) {
         if (e.ctrlKey || e.shiftKey || e.metaKey || inTextField(e)) {
            cancel();
         } else if (!e.repeat && !downAt) {
            downAt = new Date().getTime();
         }
         return;
      }
      cancel();   // any other key: a combo, not a tap
   }, true);

   document.addEventListener('keyup', function (e) {
      if (!isLeftAlt(e)) { return; }
      var began = downAt;
      cancel();
      if (began && new Date().getTime() - began <= TAP_MS && !e.ctrlKey && !e.shiftKey && !inTextField(e)) {
         toggle();
      }
   }, true);

   document.addEventListener('mousedown', cancel, true);
   document.addEventListener('wheel', cancel, true);
   window.addEventListener('blur', cancel, true);

   window.stonehearthExpandedNamesToggleTest = { tapMs: TAP_MS, pending: function () { return downAt !== 0; } };   // (offline test)
})();

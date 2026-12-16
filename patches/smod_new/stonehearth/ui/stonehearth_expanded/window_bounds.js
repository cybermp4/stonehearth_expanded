// Stonehearth Expanded (GitHub issue #6, 1.1 item 15): a window could be dragged completely off the screen, and then
// nobody can get it back (its title bar is the handle). Every draggable window of the game, ACE and other mods uses
// jQuery UI's draggable (stock / ACE: this.$().draggable({ handle: '.title' })), so this works for all of them without
// touching any window's code:
//  - while dragging: at least half of the window stays on screen, across and down (1.1.2). The title bar stays inside at
//    the top and bottom, and at least KEEP_X pixels of it
//    stay inside on the left / right (jQuery UI 1.10 takes ui.position back after its 'drag' event, which
//    bubbles up to the document);
//  - after a drag: if the title bar ended up behind the bottom menu, the selected unit's panel or another fixed part of
//    the interface, the window goes up (or down) just far enough for the mouse to reach it again (1.1.2);
//  - after the game window got smaller, and when a window that was off screen opens again (windows that are only
//    hidden keep their place): a visible window outside those bounds is moved back in (checked on resize and every 2 s;
//    windows being dragged or animated are left alone). A window the player never dragged only has to keep its title bar
//    inside, not half of itself: a panel that is made to stick out of the screen stays as it is.
// Nothing else changes: a window inside the bounds is never moved. Loaded by the patched app.js (_shexpBakedUi).
// ES5 only (the Classic interface engine is Chrome 54).
(function () {
   if (window.stonehearthExpandedWindowBounds) { return; }
   window.stonehearthExpandedWindowBounds = true;

   var KEEP_X = 80;   // pixels of the title bar kept inside on the left / right
   var KEEP_Y = 40;   // its top stays at least this far above the bottom edge
   var GRAB = 20;     // this many points of the title bar (12 x 8 pixels apart) must be reachable by the mouse; of a small
                      // one half of what is on screen
   var STEP = 10;     // a covered window is tried this many pixels higher and lower at a time

   // what has to stay on screen: the title bar (the draggable's own handle), since that is what the player grabs to get a
   // window back. The first one that can be seen; a window without one (no handle, or none visible): all of it. The
   // element's box is not enough: ACE's Citizens window is drawn 284 px right of and 40 px below its wrapper, so with only
   // the wrapper's box watched it could be dragged out on the right until nothing of it was left (1.1.2).
   function handleOf(el) {
      var handle = null, found = null;
      try { handle = $(el).draggable('option', 'handle'); } catch (e) {}   // not (or no longer) a draggable
      if (!handle) { return null; }
      $(el).find(handle).filter(':visible').each(function () {
         var c = this.getBoundingClientRect();
         if (c.width > 0 && c.height > 0) { found = this; return false; }
      });
      return found;
   }
   function box(el) {
      var bar = handleOf(el);
      if (!bar) { return drawnBox(el); }
      var c = bar.getBoundingClientRect();
      return { l: c.left, t: c.top, r: c.right, b: c.bottom };
   }

   // the window the player sees, of which half has to stay on screen: from its title bar up to the first element that also
   // has something below the bar. Not simply the draggable itself: that can be a wrapper elsewhere or as large as the screen.
   function body(el) {
      var bar = handleOf(el), c, p, r;
      if (bar) {
         c = bar.getBoundingClientRect();
         for (p = bar.parentNode; p && p.getBoundingClientRect; p = p.parentNode) {
            r = p.getBoundingClientRect();
            if (r.width > 0 && r.bottom - c.bottom >= Math.max(c.height, 40)) { return { l: r.left, t: r.top, r: r.right, b: r.bottom }; }
            if (p === el) { break; }
         }
      }
      return drawnBox(el);
   }

   // the window's box on screen: what of it can be seen - the element and its visible children (or, if none of those
   // has an area, its grandchildren), each only if it has an area. Some windows are drawn by an absolutely positioned
   // child inside a wrapper that has no height of its own: ACE's Citizens window is a 1920 x 0 wrapper (game test
   // 2026-12-03), whose width must not count, or only the empty wrapper would be kept on screen.
   function drawnBox(el) {
      var b = null;
      function add(x) {
         var c = x.getBoundingClientRect();
         if (c.width > 0 && c.height > 0) {
            if (!b) { b = { l: c.left, t: c.top, r: c.right, b: c.bottom }; return; }
            b.l = Math.min(b.l, c.left); b.t = Math.min(b.t, c.top);
            b.r = Math.max(b.r, c.right); b.b = Math.max(b.b, c.bottom);
         }
      }
      add(el);
      $(el).children(':visible').each(function () { add(this); });
      if (!b) { $(el).children(':visible').children(':visible').each(function () { add(this); }); }
      if (!b) { var r = el.getBoundingClientRect(); b = { l: r.left, t: r.top, r: r.right, b: r.bottom }; }
      return b;
   }
   window.stonehearthExpandedWindowBody = body;   // tests

   // how far a window has to move to be inside the bounds (0, 0 when it is). b = its title bar, w = the window (null: only
   // the title bar counts). A window too large for both rules at once: the title bar wins.
   function part(min, max) { var d = Math.max(min, Math.min(max, 0)); return Math.abs(d) < 1 ? 0 : d; }
   function shiftFor(b, w) {
      var W = window.innerWidth, H = window.innerHeight, n, lo, hi;
      var x0 = KEEP_X - b.r, x1 = W - KEEP_X - b.l, y0 = -b.t, y1 = H - KEEP_Y - b.t;
      if (w) {
         n = Math.min((w.r - w.l) / 2, W);
         lo = Math.max(x0, n - w.r); hi = Math.min(x1, W - n - w.l);
         if (lo <= hi) { x0 = lo; x1 = hi; }
         n = Math.min((w.b - w.t) / 2, H);
         lo = Math.max(y0, n - w.b); hi = Math.min(y1, H - n - w.t);
         if (lo <= hi) { y0 = lo; y1 = hi; }
      }
      return { dx: part(x0, x1), dy: part(y0, y1) };
   }
   function shiftOf(el) { return shiftFor(box(el), el._shexpDragged ? body(el) : null); }

   // moves a window by dx, dy from where it is; returns its place before
   function move($el, dx, dy) {
      var pos = $el.css('position'), left = parseFloat($el.css('left')), top = parseFloat($el.css('top'));
      if (isNaN(left) || isNaN(top)) {   // 'auto': relative -> 0, absolute / fixed -> where it is now
         var p = pos === 'relative' ? { left: 0, top: 0 } : $el.position();
         if (isNaN(left)) { left = p.left; }
         if (isNaN(top)) { top = p.top; }
      }
      $el.css({ left: left + dx, top: top + dy });
      return { left: left, top: top };
   }

   // what lies over the title bar (a window without a handle: the window), looked at on a grid over the part of it that is
   // on screen: can the mouse reach enough of it; is it only other windows that hide it (the player can move those away)
   function look(el) {
      var grip = handleOf(el) || el, b = box(el), all = 0, free = 0, windows = 0, x, y, hit, win;
      for (y = Math.max(b.t, 0) + 3; y < Math.min(b.b, window.innerHeight); y += 8) {
         for (x = Math.max(b.l, 0) + 4; x < Math.min(b.r, window.innerWidth); x += 12) {
            all++;
            hit = document.elementFromPoint(x, y);
            if (!hit) { continue; }
            if (grip.contains(hit)) { free++; continue; }
            win = $(hit).closest('.ui-draggable')[0];
            if (win && win !== el) { windows++; }
         }
      }
      return { free: free > 0 && free >= Math.min(GRAB, all / 2), windowsOnly: windows > 0 && free + windows === all };
   }
   // a window whose title bar cannot be reached goes to the nearest height where it can; with none (something covers the
   // whole screen) it stays where it is
   function settle(el) {
      var now = look(el);
      if (now.free || now.windowsOnly) { return; }
      var $el = $(el), at = move($el, 0, 0), n, i, dy, d;
      for (n = STEP; n < window.innerHeight; n += STEP) {
         for (i = 0; i < 2; i++) {
            dy = i ? n : -n;
            $el.css('top', at.top + dy);
            d = shiftOf(el);
            if (!d.dx && !d.dy && look(el).free) { return; }
         }
      }
      $el.css('top', at.top);
   }

   // while dragging: the boxes at the drag's start, moved as far as jQuery UI wants to move the element
   $(document).on('dragstart.shexpBounds', function (e, ui) {
      if (!ui || !ui.helper || !ui.helper[0] || !ui.offset) { return; }
      ui.helper[0]._shexpDragStart = { x: ui.offset.left, y: ui.offset.top, box: box(ui.helper[0]), win: body(ui.helper[0]) };
      ui.helper[0]._shexpDragged = true;
   });
   $(document).on('drag.shexpBounds', function (e, ui) {
      if (!ui || !ui.helper || !ui.helper[0] || !ui.offset || !ui.position) { return; }
      var s = ui.helper[0]._shexpDragStart;
      if (!s) { return; }
      var mx = ui.offset.left - s.x, my = ui.offset.top - s.y;
      var at = function (c) { return { l: c.l + mx, t: c.t + my, r: c.r + mx, b: c.b + my }; };
      var d = shiftFor(at(s.box), at(s.win));
      if (d.dx || d.dy) {
         ui.position.left += d.dx;
         ui.position.top += d.dy;
      }
   });
   $(document).on('dragstop.shexpBounds', function (e, ui) {
      if (ui && ui.helper && ui.helper[0]) { ui.helper[0]._shexpDragStart = null; settle(ui.helper[0]); }
   });

   // visible windows outside the bounds (the game window got smaller, or a hidden window opens where it was left)
   function pullIn() {
      $('.ui-draggable:visible').each(function () {
         var $el = $(this);
         if ($el.hasClass('ui-draggable-dragging') || $el.is(':animated') || $el.find(':animated').length) { return; }
         var d = shiftOf(this);
         if (!d.dx && !d.dy) { return; }
         move($el, d.dx, d.dy);
         settle(this);
      });
   }
   var resizeTimer = null;
   $(window).on('resize.shexpBounds', function () {
      clearTimeout(resizeTimer);
      resizeTimer = setTimeout(pullIn, 200);
   });
   setInterval(pullIn, 2000);
   window.stonehearthExpandedWindowBoundsCheck = pullIn;   // tests
})();

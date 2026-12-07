// Stonehearth Expanded (GitHub issue #6, 1.1 item 15): a window could be dragged completely off the screen, and then
// nobody can get it back (its title bar is the handle). Every draggable window of the game, ACE and other mods uses
// jQuery UI's draggable (stock / ACE: this.$().draggable({ handle: '.title' })), so this works for all of them without
// touching any window's code:
//  - while dragging: at least the top (the title bar) stays inside the game window, and at least KEEP_X pixels of the
//    window stay inside on the left / right (jQuery UI 1.10 takes ui.position back after its 'drag' event, which
//    bubbles up to the document);
//  - after the game window got smaller, and when a window that was off screen opens again (windows that are only
//    hidden keep their place): a visible window outside those bounds is moved back in (checked on resize and every 2 s;
//    windows being dragged or animated are left alone).
// Nothing else changes: a window inside the bounds is never moved. Loaded by the patched app.js (_shexpBakedUi).
// ES5 only (the Classic interface engine is Chrome 54).
(function () {
   if (window.stonehearthExpandedWindowBounds) { return; }
   window.stonehearthExpandedWindowBounds = true;

   var KEEP_X = 80;   // pixels of a window kept inside on the left / right
   var KEEP_Y = 40;   // the title bar: the window's top stays at least this far above the bottom edge

   // the window's box on screen: what of it can be seen - the element and its visible children (or, if none of those
   // has an area, its grandchildren), each only if it has an area. Some windows are drawn by an absolutely positioned
   // child inside a wrapper that has no height of its own: ACE's Citizens window is a 1920 x 0 wrapper (game test
   // 2026-12-03), whose width must not count, or only the empty wrapper would be kept on screen.
   function box(el) {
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
   window.stonehearthExpandedWindowBox = box;   // tests

   // how far a box has to move to be inside the bounds (0, 0 when it is)
   function shiftFor(b) {
      var W = window.innerWidth, H = window.innerHeight, dx = 0, dy = 0;
      if (b.r < KEEP_X) { dx = KEEP_X - b.r; } else if (b.l > W - KEEP_X) { dx = W - KEEP_X - b.l; }
      if (b.t < 0) { dy = -b.t; } else if (b.t > H - KEEP_Y) { dy = H - KEEP_Y - b.t; }
      return { dx: dx, dy: dy };
   }

   // while dragging: the box at the drag's start, moved as far as jQuery UI wants to move the element
   $(document).on('dragstart.shexpBounds', function (e, ui) {
      if (!ui || !ui.helper || !ui.helper[0] || !ui.offset) { return; }
      ui.helper[0]._shexpDragStart = { x: ui.offset.left, y: ui.offset.top, box: box(ui.helper[0]) };
   });
   $(document).on('drag.shexpBounds', function (e, ui) {
      if (!ui || !ui.helper || !ui.helper[0] || !ui.offset || !ui.position) { return; }
      var s = ui.helper[0]._shexpDragStart;
      if (!s) { return; }
      var mx = ui.offset.left - s.x, my = ui.offset.top - s.y;
      var d = shiftFor({ l: s.box.l + mx, t: s.box.t + my, r: s.box.r + mx, b: s.box.b + my });
      if (d.dx || d.dy) {
         ui.position.left += d.dx;
         ui.position.top += d.dy;
      }
   });
   $(document).on('dragstop.shexpBounds', function (e, ui) {
      if (ui && ui.helper && ui.helper[0]) { ui.helper[0]._shexpDragStart = null; }
   });

   // visible windows outside the bounds (the game window got smaller, or a hidden window opens where it was left)
   function pullIn() {
      $('.ui-draggable:visible').each(function () {
         var $el = $(this);
         if ($el.hasClass('ui-draggable-dragging') || $el.is(':animated') || $el.find(':animated').length) { return; }
         var d = shiftFor(box(this));
         if (!d.dx && !d.dy) { return; }
         var pos = $el.css('position'), left = parseFloat($el.css('left')), top = parseFloat($el.css('top'));
         if (isNaN(left) || isNaN(top)) {   // 'auto': relative -> 0, absolute / fixed -> where it is now
            var p = pos === 'relative' ? { left: 0, top: 0 } : $el.position();
            if (isNaN(left)) { left = p.left; }
            if (isNaN(top)) { top = p.top; }
         }
         $el.css({ left: left + d.dx, top: top + d.dy });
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

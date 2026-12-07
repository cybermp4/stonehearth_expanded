// Stonehearth Expanded (1.1 item 20): in an ACE market stall's buy / sell lists, an item's pop-up could stay on screen
// while the list was scrolled, until the window closed (user, 2026-12-01: only with Stonehearth Expanded). The game's
// item tooltips (tooltipster through App.tooltipHelper.createDynamicTooltip, stock and ACE) close only on their item's
// mouseleave, or when the item is removed from the page. A list that scrolls under a still pointer must send that
// mouseleave itself; when it does not reach the tooltip (not reproduced outside the game: Chromium 156 sends it in
// bridge_test --hovertest), the pop-up stays. Safety net, both interface engines: shortly after anything scrolls,
// an open tooltip whose element is no longer under the pointer is closed, as its mouseleave would have done.
// Nothing happens while no tooltip is open; a tooltip whose element is still under the pointer stays. Loaded by the
// patched app.js (_shexpBakedUi). ES5 only (the Classic interface engine is Chrome 54).
(function () {
   if (window.stonehearthExpandedTooltipScroll) { return; }
   window.stonehearthExpandedTooltipScroll = true;

   var x = -1, y = -1, pending = null;
   var track = function (e) { x = e.clientX; y = e.clientY; };
   document.addEventListener('mousemove', track, true);
   document.addEventListener('wheel', track, true);

   function check() {
      pending = null;
      if (x < 0 || !document.querySelector('.tooltipster-base')) { return; }   // no tooltip open (the usual case)
      var under = document.elementFromPoint(x, y);
      $('.tooltipstered').each(function () {
         var $el = $(this), status;
         try { status = $el.tooltipster('status'); } catch (e) { return; }
         if (status !== 'shown' && status !== 'appearing') { return; }
         if (under && (this === under || $.contains(this, under))) { return; }   // still on its element
         if ($el.tooltipster('option', 'interactive') && under && $(under).closest('.tooltipster-base').length) { return; }
         try { $el.tooltipster('hide'); } catch (e) {}
      });
   }
   // 'scroll' does not bubble: listen in the capture phase for every scrolling element; check once the scroll has
   // moved the content (after the next frames), not on every scroll event
   document.addEventListener('scroll', function () {
      if (!pending) { pending = setTimeout(check, 120); }
   }, true);
   window.stonehearthExpandedTooltipScrollCheck = function (px, py) { x = px; y = py; check(); };   // tests
})();

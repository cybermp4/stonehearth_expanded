// Stonehearth Expanded (GitHub issue 22, 1.1.2): a pop-up or a highlight could stay after the mouse had left its icon,
// until that icon was entered and left again. When the inside of an icon is replaced while the mouse is on it (the
// interface redraws it after a data update) and the mouse then moves away, the browser sends its 'mouseout' to the
// piece that was taken out of the page (Modern) or to nobody (Classic), so nothing in the page hears it. The game's
// jQuery makes its own mouseleave from 'mouseout', so everything that closes on it (item pop-ups, hover colours, delayed
// pop-ups) stays open. Here the icon is sent that 'mouseout'. jQuery and every other listener then see what they always
// see when the mouse leaves. In the normal case ('mouseout' came) nothing is sent.
// How it is noticed: the icon gets its native 'mouseleave' without a 'mouseout' before it; or, where that does not come
// either (Classic), the mouse is suddenly over something outside the icon it was on last.
// Both interface engines; ES5 only (the Classic one is Chrome 54). Loaded by the patched app.js (_shexpBakedUi).
(function () {
   if (window.stonehearthExpandedPointerLeave) { return; }
   var api = window.stonehearthExpandedPointerLeave = { sent: 0, off: false };   // how many were sent; off: for tests

   var left = true;   // the element under the mouse has had its 'mouseout' (or there is none)
   var chain = [];    // that element and everything around it, inner first, as it was when the mouse came

   function inPage(el) { return document.documentElement.contains(el); }
   function sendOut(el, to, e) {
      left = true;
      api.sent++;
      el.dispatchEvent(new MouseEvent('mouseout', {
         bubbles: true, cancelable: true, view: window, relatedTarget: to,
         screenX: e.screenX, screenY: e.screenY, clientX: e.clientX, clientY: e.clientY,
         ctrlKey: e.ctrlKey, shiftKey: e.shiftKey, altKey: e.altKey, metaKey: e.metaKey, button: 0, buttons: e.buttons
      }));
   }

   document.addEventListener('mouseout', function () { left = true; }, true);

   document.addEventListener('mouseover', function (e) {
      var i = 0, el = e.target;
      if (!left && !api.off && el && el.nodeType === 1) {
         while (i < chain.length && !inPage(chain[i])) { i++; }          // the innermost one that is still in the page
         if (i < chain.length && !chain[i].contains(el)) { sendOut(chain[i], el, e); }
      }
      left = false;
      chain = [];
      for (; el && el.nodeType === 1; el = el.parentNode) { chain.push(el); }
   }, true);

   // mouseleave does not bubble, but the capture phase passes the document; the innermost element left comes first, and
   // the 'mouseout' sent to it bubbles through the others
   document.addEventListener('mouseleave', function (e) {
      var el = e.target;
      if (left || api.off || !el || el.nodeType !== 1 || !el.parentNode) { return; }
      sendOut(el, e.relatedTarget, e);
   }, true);
})();

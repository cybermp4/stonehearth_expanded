// Stonehearth Expanded: dm pause guard (GitHub #27, "game froze while alt-tabbed").
// The autosave (the game's root_view.js _autoSave, ACE's copy of it, and AOC's wrapper around either) does
//    radiant.call('stonehearth:dm_pause_game').done(function () { saveGame; radiant.call('stonehearth:dm_resume_game'); });
// The pause takes effect on the server as soon as the call arrives, but the save and the resume only happen when the
// call's answer comes back to the page. In the #27 report the page had stopped getting answers from the game
// (radiant:get_events polls timing out, "poll failed" once a minute from 19:38:31) and the next autosave's pause then
// never got its answer: the game stayed paused for good, the speed buttons were refused (a DM pause blocks them) and
// the other player was dropped.
// What this does: every stonehearth:dm_pause_game call gets WAIT_MS to answer. If no answer (or a failure) arrives in
// time, stonehearth:dm_resume_game is sent once for it, and the caller's .done never runs (so an autosave is skipped
// instead of saving an unpaused game). Calls reach the game in order, so that resume is handled after the pause it
// undoes; game_speed_service ignores a resume when no pause is held. An answer in time changes nothing.
// Normal answers come within a frame or two; WAIT_MS is far above anything seen (a busy server answers within the
// length of a save, about 10 s in the #27 game).
// Loaded by the patched app.js (_shexpBakedUi). ES5 only (the Classic interface engine is Chrome 54).
(function () {
   if (window.stonehearthExpandedDmPauseGuard) { return; }
   if (!window.radiant || typeof radiant.call !== 'function' || !window.$ || typeof $.Deferred !== 'function') { return; }

   var WAIT_MS = 60000;
   var PAUSE = 'stonehearth:dm_pause_game', RESUME = 'stonehearth:dm_resume_game';
   var inner = radiant.call;
   var G = window.stonehearthExpandedDmPauseGuard = { wait_ms: WAIT_MS, pauses: 0, answered: 0, failed: 0, timeouts: 0, late: 0 };

   function log(msg) {
      msg = '[stonehearth_expanded] dm_pause_guard: ' + msg;
      try { console.log(msg); } catch (e) {}
      try { inner.call(radiant, 'radiant:browser_log', msg); } catch (e2) {}   // reaches stonehearth.log even without answers
   }
   function resume(why) {
      log(why + ': sending ' + RESUME + ' so the game does not stay paused (counts: ' + JSON.stringify(G) + ')');
      try { inner.call(radiant, RESUME); } catch (e) { log('the resume could not be sent: ' + e); }
   }

   radiant.call = function (fn) {
      if (fn !== PAUSE) { return inner.apply(this, arguments); }
      var ret = inner.apply(this, arguments);
      if (!ret || typeof ret.done !== 'function' || typeof ret.fail !== 'function') { return ret; }
      G.pauses++;
      var out = $.Deferred(), open = true;
      var timer = setTimeout(function () {
         if (!open) { return; }
         open = false;
         G.timeouts++;
         resume('no answer to ' + PAUSE + ' after ' + (WAIT_MS / 1000) + ' s (the interface is not getting answers from the game)');
         out.reject({ error: 'stonehearth_expanded: no answer to ' + PAUSE + ' in time; resumed' });
      }, WAIT_MS);
      ret.done(function () {
         if (!open) { G.late++; log('a late answer to ' + PAUSE + ' arrived after the guard had resumed: ignored'); return; }
         open = false;
         clearTimeout(timer);
         G.answered++;
         out.resolveWith(this, arguments);
      });
      ret.fail(function () {
         if (!open) { return; }
         open = false;
         clearTimeout(timer);
         G.failed++;
         resume(PAUSE + ' failed (the pause may still have reached the game)');
         out.rejectWith(this, arguments);
      });
      if (typeof ret.progress === 'function') {
         ret.progress(function () { if (open) { out.notifyWith(this, arguments); } });
      }
      return out;   // a Deferred, like radiant.call's own result
   };
})();

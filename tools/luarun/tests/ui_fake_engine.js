// ui_fake_engine.js - a stand-in for the game's /r/call/ endpoint in the offline UI tests (*_test.html). Load it right
// after jQuery and before radiant/js/radiant/object.js: it takes over jQuery.ajax for /r/call/ URLs, so the real
// object.js (or a patched copy) runs on it unchanged.
//   radiant:get_events     never answers (the poll just waits)
//   radiant:install_traces answers { uri: call_id } on the next turn (or after FakeEngine.installDelay ms), then sends the
//                          uri's current value (FakeEngine.push) as the first progress event of that call id
//   radiant:remove_trace   ends the trace of that call id; an unknown or missing id ends nothing (like the engine, which
//                          reads a missing id as 0 and keeps the trace)
//   anything else          FakeEngine.handlers['<fn>'] or ['<obj> <fn>'] (args...) -> value or promise; {} if none
// FakeEngine.push(uri, data) sets the uri's value and sends it to every live call id of that uri.
// FakeEngine.live(uri) = live call ids of the uri; .installs / .removes / .calls record the traffic.
var FakeEngine = (function () {
   var E = { nextCallId: 100, active: {}, values: {}, installs: [], removes: [], calls: [], handlers: {}, installDelay: 0,
             late: [] };
   var realAjax = jQuery.ajax;
   var later = function (fn, ms) { setTimeout(fn, ms || 0); };
   E.send = function (id, data) { jQuery(top).trigger('radiant_call_progress', { call_id: id, data: data }); };
   E.push = function (uri, data) {
      E.values[uri] = data;
      $.each(E.active, function (id, u) { if (u === uri) { E.send(Number(id), data); } });
   };
   E.live = function (uri) {
      var n = 0;
      $.each(E.active, function (id, u) { if (uri === undefined || u === uri) { n++; } });
      return n;
   };
   E.liveUris = function () {
      var out = {};
      $.each(E.active, function (id, u) { out[u] = (out[u] || 0) + 1; });
      return out;
   };
   jQuery.ajax = function (opts) {
      var url = (opts && opts.url) || '';
      var m = /^\/r\/call\/\?(?:obj=([^&]*)&)?fn=(.*)$/.exec(url);
      if (!m) { return realAjax.apply(this, arguments); }
      var obj = m[1] ? decodeURIComponent(m[1]) : null, fn = m[2];
      var args = opts.data ? JSON.parse(opts.data) : [];
      var d = jQuery.Deferred();
      if (fn === 'radiant:get_events') { return d.promise(); }
      if (fn === 'radiant:install_traces') {
         var ids = {};
         $.each(args, function (_, uri) {
            var id = E.nextCallId++;
            ids[uri] = id;
            E.active[id] = uri;
            E.installs.push(uri);
         });
         later(function () {
            d.resolve(ids);
            later(function () {
               $.each(ids, function (uri, id) { if (E.active[id] && (uri in E.values)) { E.send(id, E.values[uri]); } });
            });
         }, E.installDelay);
         return d.promise();
      }
      if (fn === 'radiant:remove_trace') {
         var known = args[1] !== undefined && args[1] !== null && E.active[args[1]] === args[0];
         E.removes.push({ uri: args[0], id: args[1], known: known });
         if (known) { delete E.active[args[1]]; }
         later(function () { d.resolve({}); });
         return d.promise();
      }
      E.calls.push({ obj: obj, fn: fn, args: args });
      var h = E.handlers[obj ? obj + ' ' + fn : fn];
      later(function () {
         var r;
         try { r = h ? h.apply(null, args) : {}; } catch (e) { d.reject({ error: String(e) }); return; }
         if (r && typeof r.then === 'function') { r.then(d.resolve, d.reject); } else { d.resolve(r); }
      });
      return d.promise();
   };
   // the next turns of the page: resolves after every timer queued so far (and the ones those queue, n rounds)
   E.settle = function (rounds) {
      return new Promise(function (resolve) {
         var n = rounds || 6;
         var step = function () { if (n-- <= 0) { resolve(); } else { setTimeout(step, Math.max(1, E.installDelay)); } };
         step();
      });
   };
   return E;
})();

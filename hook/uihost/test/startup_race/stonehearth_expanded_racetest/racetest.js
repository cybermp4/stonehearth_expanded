// Startup race test for the standalone ShUiHost harness only (tools\uihost_startup_race_test.ps1; docs\ui_startup_race.md).
// Mode from sessionStorage 'racetest_mode' (set through DevTools, then reload):
//  'calls'   : get_all_job_data rejects 3 times ("could not dispatch"), get_population's first answer is lost.
//  'trace'   : the happiness_constants trace never delivers on the first page load (only a reload fixes it);
//              watchdog shortened to after 20 s / idle 10 s.
//  'trace_always': the same on every load (the safety net must reload once, then stop).
//  'splash'  : (with the stonehearth_expanded_splashtest mod, whose override makes the title splash image a 404) logs when the menu shows.
//  'slice'   : the slice state answers 'off' first and 'on' afterwards (restored late from the save); a vision widget
//              is created on the title page and its button state is logged at 1 s and 8 s.
//  'crafter' : the crafter window's inventory trackers (App.workshopManager, ACE's copy in the harness): the first
//              get_item_tracker_command of each tracker is rejected ("could not dispatch", as while the server is still
//              loading), the crafter window's first item-count trace fails (as when a child trace of an item that went
//              away rejects the whole trace) and the first workbench trace never delivers. 1 s after waitForGameLoad a crafter window
//              "opens"; at 32 s (25 s before 1.1; ACE 0.9.6.22b asks for the workbench tracker only when the window opens) the manager's data is logged with PASS / FAIL.
//              Also (1.1 item 28, "undefined Crafting Orders"): a crafter window (ACE's App.StonehearthTeamCrafterView,
//              not shown) is made for a fake job whose first info trace fails; at 32 s "crafter view PASS" = it has its
//              job's data (traced again).
//  'crafter_nofix': the same with app.js's crafter fix switched off (stock behaviour: expected FAIL).
//  'bounds'  : window_bounds.js (GitHub #6): a test window (jQuery UI draggable, handle .title) is dragged far to the top
//              left and to the bottom right (it must stay reachable), then inside (not moved), then left outside and
//              checked (pulled back in): "bounds PASS". In the same run (1.1 item 20, tooltip_scroll.js): a list of
//              items with the game's dynamic tooltips; one item's pop-up is open and the list scrolls it away without a
//              mouse event (it must close), another stays under the pointer (it must stay): "tooltips PASS".
//  'texts'   : our translatable texts (docs\translation.md): a test language made here from the baked
//              stonehearth/locales/stonehearth_expanded_en.json, every text as "[!...!]", before our baked scripts run;
//              at 3 s every Settings entry, every interface warning and the graphics labels must show it (PASS / FAIL).
//  'texts_en': app.js loads the baked English file itself (sessionStorage stonehearth_expanded_test_lang = en): it must
//              arrive and change nothing.
//  'corner'  : the title screen's corner (title_corner.js, docs\title_corner.md) with ACE: the hook is faked (its version
//              in sessionStorage), links / the Workshop call are caught, not opened. 3 s after the title menu shows, on a
//              fake clock: the 60 / 30 / 30 s cycle, the icon every 30 s, tooltips, clicks, the version link's place, the
//              Workshop half, and the layout (nothing overlaps the button column, all on screen) (PASS / FAIL).
//  'corner_noace': the same without ACE (the runner leaves ACE out): the two banners, 30 s each.
//  'corner_nohook': the harness as a game without our hook (case B: Steam's Play): nothing cached, the start-up ping
//              unanswered. No corner, no Workshop half, no hook check before the title screen has been up 1 s (rule of
//              docs\launcher_design.md section 20), launcher_check.js's own link in the button column (PASS / FAIL).
//  'net'     : the page's network paths that pass no resource handler (security review 2026-11-23, L4): WebSockets to a
//              name (localhost) and to an address (127.0.0.1), and WebRTC with a STUN server address. The runner listens
//              on 127.0.0.1:47811 (TCP) and 127.0.0.1:47812 (UDP) and counts what arrives: nothing may (the runner says
//              PASS / FAIL; -AllowNetwork = the control run, where the WebSockets must arrive).
//  'mods'    : the Mods screen's Refresh button (mods_refresh.js, 1.1 item 10) on the real Mods screen (stock markup and
//              LESS, ACE's mods.js when ACE is in the mods). The engine is faked here: radiant:get_all_mods, the Workshop
//              traces, is_steam_present; App.navigate goes straight to the shell's route (no client Lua);
//              return_to_main_menu reloads the page with a second mod list (a mod copied in, a new subscription), as the
//              engine's module reload does. Page 1: the title screen, then the Mods screen; the button's place and look
//              next to Back (same top / height / font / background, 10 px gap, no overlap); ticks changed; Refresh clicked.
//              Page 2: the Mods screen must open by itself with the new mods and the changed ticks ("mods PASS").
(function () {
   var mode = '';
   try { mode = sessionStorage.getItem('racetest_mode') || ''; } catch (e) {}
   window.__racelog = [];
   var log = function (t) { window.__racelog.push(Math.round(performance.now()) + ' ' + t); console.log('racetest: ' + t); };
   log('mode=' + mode);
   if (mode === 'mods') {
      var mphase = 1;
      try { mphase = sessionStorage.getItem('racetest_mods_phase') === '2' ? 2 : 1; } catch (e) {}
      var mcalls = [];
      var later = function (v, ms) { var d = $.Deferred(); setTimeout(function () { d.resolve(v); }, ms || 30); return d; };
      var modList = function () {
         var m = [
            { name: 'stonehearth', title: 'Stonehearth', status: 4, modType: 0, steamFileId: '', userEnabled: true, flag: 0 },
            { name: 'alpha', title: 'Alpha', status: 0, modType: 2, steamFileId: '', userEnabled: true, flag: 0 },
            { name: 'beta', title: 'Beta', status: 0, modType: 2, steamFileId: '', userEnabled: false, flag: 0 },
            { name: 'broken', title: 'Broken', status: 1, modType: 2, steamFileId: '', userEnabled: false, flag: 0 },
            { name: 'wmod', title: 'Workshop W', status: 0, modType: 3, steamFileId: '1111', userEnabled: true, flag: 0 },
            { name: 'myup', title: 'My upload', status: 0, modType: 4, steamFileId: '4444', userEnabled: true, flag: 0 }];
         if (mphase === 2) {
            m.push({ name: 'gamma', title: 'Gamma (copied in)', status: 0, modType: 2, steamFileId: '', userEnabled: true, flag: 0 });
            m.push({ name: 'xmod', title: 'Workshop X', status: 0, modType: 3, steamFileId: '2222', userEnabled: true, flag: 0 });
         }
         return m;
      };
      var workshopItems = function () {
         var w = { '1111': { id: '1111', title: 'Workshop W', namespace: 'wmod', state: 2, download_progress: 100, flag: 0 } };
         if (mphase === 2) { w['2222'] = { id: '2222', title: 'Workshop X (new subscription)', namespace: 'xmod', state: 2, download_progress: 100, flag: 0 }; }
         return w;
      };
      var mcall = radiant.call, mcallObj = radiant.call_obj;
      radiant.call = function (fn) {
         var args = Array.prototype.slice.call(arguments, 1);
         if (/^radiant:(get_all_mods|is_steam_present|get_steam_|set_workshop_polling_enabled|client:return_to_main_menu)/.test(fn)) {
            mcalls.push(fn + (args.length ? ' ' + JSON.stringify(args) : ''));
         }
         if (fn === 'radiant:is_steam_present') { return later({ present: true }); }
         if (fn === 'radiant:get_all_mods') { return later(modList(), 60); }
         if (fn === 'radiant:set_workshop_polling_enabled') { return later(true); }
         if (fn === 'radiant:get_steam_workshop_trace') { var dw = $.Deferred(); setTimeout(function () { dw.notify(workshopItems()); }, 500); return dw; }
         if (fn === 'radiant:get_steam_item_updates_trace' || fn === 'radiant:get_steam_item_query_complete_trace') { return $.Deferred(); }
         if (fn === 'radiant:get_steam_workshop_item_details') { return later({ details: { title: 'My upload' } }); }
         if (fn === 'radiant:client:return_to_main_menu') {
            log('return_to_main_menu -> the module reload (page reload with the second mod list)');
            try {
               sessionStorage.setItem('racetest_mods_p1', JSON.stringify(window.__modsChecks || []));
               sessionStorage.setItem('racetest_mods_p1calls', JSON.stringify(mcalls));
               sessionStorage.setItem('racetest_mods_phase', '2');
            } catch (e) {}
            setTimeout(function () { location.reload(); }, 300);
            return $.Deferred();
         }
         return mcall.apply(radiant, arguments);
      };
      radiant.call_obj = function (obj, fn, route, options) {
         if (obj === 'radiant.ui' && fn === 'navigate_command') {   // the route without client Lua: straight to the shell's view
            mcalls.push('navigate ' + route);
            log('navigate ' + route);
            var parts = String(route).split('/');
            if (parts[0] === 'shell' && App.shellView) { App.shellView.handleRoute(parts[1], options || {}); }
            return later({});
         }
         return mcallObj.apply(radiant, arguments);
      };
      var checks = window.__modsChecks = [];
      var check = function (name, ok, info) { checks.push((ok ? 'ok ' : 'FAIL ') + name + (info !== undefined && !ok ? ' (' + info + ')' : '')); };
      var vis = function (el) { return !!el && el.offsetParent !== null && el.offsetWidth > 0 && el.offsetHeight > 0; };
      var hit = function (a, b) { return a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom; };
      var finishMods = function () {
         var p1 = [];
         try { p1 = JSON.parse(sessionStorage.getItem('racetest_mods_p1') || '[]'); } catch (e) {}
         var all = p1.concat(checks), bad = all.filter(function (c) { return c.indexOf('FAIL') === 0; });
         log('mods checks: ' + all.join(' | '));
         log('mods ' + (bad.length ? 'FAIL' : 'PASS') + ': ' + (all.length - bad.length) + ' of ' + all.length + ' checks' + (bad.length ? ' - failed: ' + bad.join(' | ') : ''));
         try { sessionStorage.removeItem('racetest_mods_phase'); } catch (e) {}
      };
      window.__modsTest = function () {   // (2 s after the title menu shows)
         var d = document;
         if (mphase === 1) {
            App.navigate('shell/mods');
            setTimeout(function () {
               var b = d.getElementById('shexpModsRefreshButton'), back = $('#modsScreen .quitButton').get(0);
               check('page 1: Mods screen shown', vis(d.getElementById('modsScreen')));
               check('page 1: one Refresh button, "Refresh"', $('#modsScreen #shexpModsRefreshButton').length === 1 && b && b.textContent === 'Refresh');
               check('page 1: game tooltip on it (tooltipster)', b && $(b).hasClass('tooltipstered'));
               if (b && back) {
                  var rb = b.getBoundingClientRect(), rq = back.getBoundingClientRect(), cs = getComputedStyle(b), cq = getComputedStyle(back);
                  log('Refresh at ' + [rb.left, rb.top, rb.width, rb.height].map(Math.round).join(',') + ', Back at ' + [rq.left, rq.top, rq.width, rq.height].map(Math.round).join(','));
                  check('page 1: left of Back, 10 px apart', Math.abs(rq.left - rb.right - 10) <= 1.5, (rq.left - rb.right).toFixed(1));
                  check('page 1: same top and height as Back', Math.abs(rb.top - rq.top) <= 1 && Math.abs(rb.height - rq.height) <= 1, [rb.top, rq.top, rb.height, rq.height].join());
                  check('page 1: the look of Back (font, colour, background, border)', cs.fontFamily === cq.fontFamily && cs.fontSize === cq.fontSize && cs.color === cq.color &&
                        cs.backgroundImage === cq.backgroundImage && cs.backgroundColor === cq.backgroundColor && cs.borderTopWidth === cq.borderTopWidth &&
                        cs.borderTopStyle === cq.borderTopStyle && cs.borderTopColor === cq.borderTopColor && cs.paddingTop === cq.paddingTop && cs.paddingLeft === cq.paddingLeft,
                        [cs.fontFamily, cs.fontSize, cs.color, cs.backgroundImage.substring(0, 60), cq.backgroundImage.substring(0, 60)].join(' / '));
                  var sr = d.getElementById('modsScreen').getBoundingClientRect();
                  check('page 1: inside the Mods screen', rb.left >= sr.left && rb.right <= sr.right && rb.top >= sr.top);
                  var over = [];
                  var textBox = function (el) { var r = d.createRange(); r.selectNodeContents(el); return r.getBoundingClientRect(); };
                  // (texts by their drawn extent: the stock title h1 is a 100 % wide box that Back's place overlaps too)
                  $('#modsScreen #modsTitle, #modsScreen #modsNote, #modsScreen .sectionTitle').each(function () {
                     if (vis(this) && hit(rb, textBox(this))) { over.push(this.id || this.className); }
                  });
                  $('#modsScreen .modSection button, #modsScreen .modSection').each(function () {
                     if (vis(this) && hit(rb, this.getBoundingClientRect())) { over.push(this.id || this.className); }
                  });
                  check('page 1: overlaps nothing of the screen', over.length === 0, over.join());
               }
               check('page 1: the lists are filled (Local, Subscribed, Uploads)', !!d.getElementById('opt_mod_alpha2') && !!d.getElementById('11113') && !!d.getElementById('44444'));
               // the player changes ticks without applying them, then Refresh
               var set = function (id, v) { var el = d.getElementById(id); if (el) { el.checked = v; } };
               set('opt_mod_alpha2', false); set('opt_mod_beta2', true); set('11113', false);
               mcalls.length = 0;
               if (b) { b.click(); }
               var c2 = mcalls.join('|');
               check('page 1: Refresh -> polling off, then return_to_main_menu', c2 === 'radiant:set_workshop_polling_enabled [false]|radiant:client:return_to_main_menu', c2);
               check('page 1: button disabled, "Refreshing..."', b && b.disabled && b.textContent === 'Refreshing...');
               try { sessionStorage.setItem('racetest_mods_p1', JSON.stringify(checks)); } catch (e) {}
            }, 2500);
            return;
         }
         // page 2: the Mods screen must come by itself
         var t0 = Date.now();
         var look = function () {
            if (!vis(d.getElementById('modsScreen')) && Date.now() - t0 < 10000) { setTimeout(look, 100); return; }
            setTimeout(function () {
               check('page 2: the Mods screen opened again by itself (navigate shell/mods)', vis(d.getElementById('modsScreen')) && mcalls.indexOf('navigate shell/mods') >= 0, mcalls.join('|'));
               check('page 2: a mod copied in since is listed', !!d.getElementById('opt_mod_gamma2'));
               check('page 2: a new Workshop subscription is listed', !!d.getElementById('22223'));
               var on = function (id) { var el = d.getElementById(id); return el ? el.checked : null; };
               check('page 2: unapplied ticks kept (Alpha off, Beta on, Workshop W off)', on('opt_mod_alpha2') === false && on('opt_mod_beta2') === true && on('11113') === false,
                     [on('opt_mod_alpha2'), on('opt_mod_beta2'), on('11113')].join());
               check('page 2: untouched ones as they were (upload on, new mods on)', on('44444') === true && on('opt_mod_gamma2') === true && on('22223') === true,
                     [on('44444'), on('opt_mod_gamma2'), on('22223')].join());
               var b2 = d.getElementById('shexpModsRefreshButton');
               check('page 2: Refresh button there and enabled', !!b2 && !b2.disabled && b2.textContent === 'Refresh');
               check('page 2: no second module reload', mcalls.join('|').indexOf('return_to_main_menu') < 0, mcalls.join('|'));
               finishMods();
            }, 2500);   // (the Workshop rows come 0.5 s after the screen, the ticks right after)
         };
         look();
      };
   }
   if (mode === 'net') {
      window.__netTest = function () {   // (2 s after the title menu shows; the page's own result 7 s later)
         var res = window.__net = {};
         var ws = function (key, url) {
            try {
               var s = new WebSocket(url);
               res[key] = 'pending';
               s.onopen = function () { res[key] = 'open'; };
               s.onerror = function () { res[key] = 'error'; };
               s.onclose = function (e) { res[key] += ', closed ' + e.code; };
            } catch (e) { res[key] = 'threw ' + e.message; }
         };
         ws('ws_name', 'ws://localhost:47811/racetest');
         ws('ws_addr', 'ws://127.0.0.1:47811/racetest');
         try {
            var pc = new RTCPeerConnection({ iceServers: [{ urls: 'stun:127.0.0.1:47812' }] });
            var cands = res.rtcCandidates = [];
            pc.onicecandidate = function (e) { if (e.candidate) { cands.push(e.candidate.type || String(e.candidate.candidate).split(' ')[7] || '?'); } };
            pc.createDataChannel('racetest');
            res.rtc = 'gathering';
            pc.createOffer().then(function (o) { return pc.setLocalDescription(o); }).catch(function (e) { res.rtc = 'offer failed: ' + e; });
            setTimeout(function () { res.rtcState = pc.iceGatheringState; try { pc.close(); } catch (e) { } }, 6000);
         } catch (e) { res.rtc = 'threw ' + e.message; }
         setTimeout(function () { log('net done: ' + JSON.stringify(res)); }, 7000);
      };
   }
   try { if (mode === 'texts_en') { sessionStorage.setItem('stonehearth_expanded_test_lang', 'en'); } else { sessionStorage.removeItem('stonehearth_expanded_test_lang'); } } catch (e) {}
   if (mode === 'corner_nohook') {
      try { sessionStorage.removeItem('stonehearth_expanded_version'); sessionStorage.setItem('stonehearth_expanded_launcher_check_shown', '1'); } catch (e) {}
      var asked = window.__hookAsks = [], open5 = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (m, u) {
         if (/stonehearth_expanded_hook\/version/.test(String(u))) { asked.push(Math.round(performance.now())); }
         return open5.apply(this, arguments);
      };
      window.__cornerTest = function () {   // (3 s after the title menu shows)
         var titleAt = window.__titleAt || 0, fails = [], n = 0;
         var check = function (ok, what) { n++; if (!ok) { fails.push(what); } };
         check(!$('#shexpCorner').length, 'no corner block without the hook');
         check(!$('#shexpWorkshopButton').length, 'no Workshop half without the hook');
         check(asked.length <= 1 && (!asked.length || asked[0] >= titleAt + 900), 'hook check: at most once, not before the title screen was up 1 s (asked at ' +
               JSON.stringify(asked) + ' ms, title at ' + titleAt + ' ms)');
         var link = $('#shexpLauncherLink');
         check(link.length === 1 && link.closest('#controls').length === 1 && link.text() === 'Get Stonehearth Expanded', 'launcher_check.js\'s own link in the column: "' + link.text() + '"');
         check(!App.shexpHookActive && (window.sessionStorage.getItem('stonehearth_expanded_version') || '') === 'none', 'the page knows there is no hook');
         var got = [], call6 = radiant.call, ajax6 = $.ajax;
         radiant.call = function (fn, a) { if (fn === 'radiant:open_url_external') { got.push(a); var d = $.Deferred(); d.resolve(); return d; } return call6.apply(radiant, arguments); };
         $.ajax = function (o) { var u = o && typeof o === 'object' ? o.url : o; if (/open_url/.test(String(u))) { got.push('route'); } return ajax6.apply($, arguments); };
         try { link.click(); } finally { radiant.call = call6; $.ajax = ajax6; }
         check(got.length === 1 && got[0] === 'https://github.com/cybermp4/stonehearth_expanded', 'without the hook the link opens the Steam overlay, no route request (' + JSON.stringify(got) + ')');
         log('corner_nohook ' + (fails.length ? 'FAIL' : 'PASS') + ': ' + (n - fails.length) + ' of ' + n + ' checks' + (fails.length ? ' - failed: ' + fails.join(' | ') : ''));
      };
   }
   if (mode === 'corner' || mode === 'corner_noace') {
      try { sessionStorage.setItem('stonehearth_expanded_version', '1.0.0-beta2'); sessionStorage.setItem('stonehearth_expanded_launcher_check_shown', '1'); } catch (e) {}
      var caught = window.__caught = [];
      var call4 = radiant.call, callObj4 = radiant.call_obj;
      // ACE's title text, as in the game (its server answers from stonehearth_ace/version.json; the harness has no server)
      var aceInfo = null;
      try {
         var vx = new XMLHttpRequest();
         vx.open('GET', '/stonehearth_ace/version.json', false);
         vx.send();
         if (vx.status === 200) { aceInfo = JSON.parse(vx.responseText); }
      } catch (e) { }
      radiant.call = function (fn, a) {
         if (fn === 'radiant:open_url_external') { caught.push(a); var d = $.Deferred(); d.resolve(); return d; }
         if (fn === 'stonehearth_ace:get_version_info' && aceInfo) { var d2 = $.Deferred(); setTimeout(function () { d2.resolve(aceInfo); }, 50); return d2; }
         return call4.apply(radiant, arguments);
      };
      radiant.call_obj = function (obj, fn) {
         if (obj === 'stonehearth.mod' && fn === 'activate_overlay_to_workshop_command') { caught.push('workshop overlay'); var d = $.Deferred(); d.resolve(); return d; }
         return callObj4.apply(radiant, arguments);
      };
      // the hook's open_url route (hook\src\open_url.h), faked: 'route <name>' is caught, the answer is
      // window.__routeReply ('ok' by default; 'error' = the request fails, as with an older hook)
      var ajax4 = $.ajax, ROUTE = '/stonehearth/ui/stonehearth_expanded_hook/open_url/';
      $.ajax = function (o) {
         var u = o && typeof o === 'object' ? o.url : o;
         if (typeof u === 'string' && u.indexOf(ROUTE) === 0) {
            caught.push('route ' + u.substring(ROUTE.length));
            var d = $.Deferred(), r = window.__routeReply || 'ok';
            if (r === 'error') { d.reject({ status: 404 }, 'error', 'Not Found'); } else { d.resolve(r); }
            return d.promise();
         }
         return ajax4.apply($, arguments);
      };
      window.__cornerTest = function () {
         var C = App._shexpTitleCorner, fails = [], n = 0;
         var check = function (ok, what) { n++; if (!ok) { fails.push(what); } };
         if (!C || !C.state()) { log('corner FAIL: no corner block (' + (C ? 'not built' : 'title_corner.js not loaded') + ')'); return; }
         var ft = 0;
         C.clock = function () { return ft; };
         C.restart();
         var at = function (ms) { ft = ms; C.update(); return C.state(); };
         var ace = mode === 'corner';
         var rect = function (el) { var r = el && el.getBoundingClientRect ? el.getBoundingClientRect() : null; return r && r.width > 0 && r.height > 0 ? r : null; };
         var hit = function (a, b) { return a && b && a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom; };
         var layout = function (when) {
            var c = rect($('#shexpCorner')[0]), ctl = rect($('#controls')[0]), link = rect($('#shexpLauncherLink')[0]), box = rect($('#shexpCornerBox')[0]);
            check(c && ctl && !hit(c, ctl), when + ': the corner does not overlap the button column');
            check(c && c.left >= 0 && c.bottom <= window.innerHeight + 1 && c.top >= 0, when + ': the corner is on screen');
            check(link && box && link.bottom <= box.top + 1, when + ': the version line is above the box');
            var shown = $('#shexpCornerBanner').is(':visible') ? rect($('#shexpCornerBanner')[0]) : rect($('#shexpCornerAce')[0]);
            check(shown && box && shown.right <= window.innerWidth && (!ctl || shown.right <= ctl.left), when + ': the shown part stays left of the column');
            return { corner: c && [Math.round(c.left), Math.round(c.top), Math.round(c.width), Math.round(c.height)], link: link && Math.round(link.top) };
         };
         var s, geo = {};
         if (ace) {
            s = at(0);         check(s.show === 'ace' && s.icon === 'kofi' && /kofi_icon/.test(s.iconImg) && s.tooltip === 'Click to support ACE on Ko-fi!', '0 s: ACE text, Ko-fi icon + tooltip');
            geo.ace = layout('ACE text');
            $('#shexpCornerIcon').click(); check(caught[caught.length - 1] === 'route ace_kofi' && C.routed[C.routed.length - 1] === 'ace_kofi ok', 'icon click at 0 s: ACE\'s Ko-fi through the hook\'s route');
            s = at(29999);     check(s.show === 'ace' && s.icon === 'kofi', '29.999 s: still the Ko-fi icon');
            s = at(30000);     check(s.show === 'ace' && s.icon === 'discord' && /discord_icon/.test(s.iconImg) && s.tooltip === 'Click to join the ACE Discord!', '30 s: Discord icon + tooltip');
            $('#shexpCornerIcon').click(); check(caught[caught.length - 1] === 'route ace_discord', 'icon click at 30 s: ACE\'s Discord through the route');
            s = at(59999);     check(s.show === 'ace', '59.999 s: ACE text');
            s = at(60000);     check(s.show === 'discord' && /discord_banner/.test(s.bannerImg) && !$('#shexpCornerAce').is(':visible'), '60 s: Discord banner, ACE text hidden');
            geo.discord = layout('Discord banner');
            $('#shexpCornerBanner').click(); check(caught[caught.length - 1] === 'route project_discord', 'Discord banner: the project Discord through the route');
            s = at(90000);     check(s.show === 'kofi' && /kofi_banner/.test(s.bannerImg), '90 s: Ko-fi banner');
            geo.kofi = layout('Ko-fi banner');
            $('#shexpCornerBanner').click(); check(caught[caught.length - 1] === 'route project_kofi', 'Ko-fi banner: the project Ko-fi through the route');
            s = at(119999);    check(s.show === 'kofi', '119.999 s: Ko-fi banner');
            s = at(120000);    check(s.show === 'ace' && s.icon === 'kofi', '120 s: back to the ACE text, Ko-fi icon');
            s = at(150000);    check(s.show === 'ace' && s.icon === 'discord', '150 s: Discord icon');
            check(geo.ace && geo.discord && geo.kofi && geo.ace.link === geo.discord.link && geo.ace.link === geo.kofi.link, 'the version line does not move through the cycle');
         } else {
            s = at(0);         check(s.show === 'discord' && !s.withAce && !$('#shexpCornerIcon').is(':visible'), '0 s: Discord banner, no icon');
            geo.discord = layout('Discord banner');
            s = at(30000);     check(s.show === 'kofi', '30 s: Ko-fi banner');
            geo.kofi = layout('Ko-fi banner');
            s = at(60000);     check(s.show === 'discord', '60 s: Discord banner again');
         }
         var link = $('#shexpLauncherLink');
         check(link.parent().is('#shexpCornerVersion') && link.text() === 'Stonehearth Expanded 1.0.0-beta2', 'version link in its line: "' + link.text() + '"');
         check(C.state().linkAtBuild === true, 'the version line is there when the corner is built (with ACE\'s text, not later)');
         link.click(); check(caught[caught.length - 1] === 'route project_page' && App._shexpLauncherLink.routed.slice(-1)[0] === 'project_page ok', 'version link: the project page through the route');
         // the route's other answers (docs\title_corner.md "Links in the browser"): the Steam overlay only when the hook
         // cannot open it; nothing more on "busy" / "dry"; straight to the overlay when the hook does not run
         var kofiAt = ace ? 90000 : 30000, KOFI = 'https://ko-fi.com/projectcyber', GH = 'https://github.com/cybermp4/stonehearth_expanded';
         var answers = [['refused', true], ['fail', true], ['limit', true], ['error', true], ['busy', false], ['dry', false], ['ok', false]];
         for (var ai = 0; ai < answers.length; ai++) {
            window.__routeReply = answers[ai][0];
            at(kofiAt); var before = caught.length;
            $('#shexpCornerBanner').click();
            var got = caught.slice(before);
            check(got[0] === 'route project_kofi' && (answers[ai][1] ? got.length === 2 && got[1] === KOFI : got.length === 1),
                  'banner, route answers "' + answers[ai][0] + '": ' + (answers[ai][1] ? 'the Steam overlay' : 'no overlay') + ' (' + JSON.stringify(got) + ')');
            before = caught.length; link.click(); got = caught.slice(before);
            check(got[0] === 'route project_page' && (answers[ai][1] ? got.length === 2 && got[1] === GH : got.length === 1),
                  'version link, route answers "' + answers[ai][0] + '" (' + JSON.stringify(got) + ')');
         }
         window.__routeReply = 'ok';
         try { sessionStorage.setItem('stonehearth_expanded_version', 'none'); } catch (e) {}
         var hookWas = App.shexpHookActive; App.shexpHookActive = false;
         at(kofiAt); var b2 = caught.length; $('#shexpCornerBanner').click();
         check(caught.length === b2 + 1 && caught[b2] === KOFI, 'hook not running: straight to the Steam overlay, no route request (' + JSON.stringify(caught.slice(b2)) + ')');
         try { sessionStorage.setItem('stonehearth_expanded_version', '1.0.0-beta2'); } catch (e) {}
         App.shexpHookActive = hookWas;
         // the game's own hand cursor (base.less .handCursor, Finalhand.cur), not the Windows hand
         var cur = function (sel) { var e = $(sel)[0]; return e ? getComputedStyle(e).cursor : ''; };
         check(/Finalhand/.test(cur('#shexpCornerIcon')) && /Finalhand/.test(cur('#shexpCornerBanner')), 'icon and banner use the game\'s hand cursor (' + cur('#shexpCornerIcon').substring(0, 60) + ')');
         var wb = $('#shexpWorkshopButton'), mb = $('#modsButton');
         check(wb.length === 1 && wb.text() === 'Workshop', 'Workshop button there');
         check(wb.parent().is('a') && mb.parent().is('a'), 'Workshop sits in a link like Mods (the game\'s a:hover hand cursor)');
         var wr = rect(wb[0]), mr = rect(mb[0]), cr = rect($('#controls')[0]);
         check(wr && mr && Math.abs(wr.top - mr.top) < 2 && mr.right <= wr.left && cr && wr.right <= cr.right + 1 && mr.left >= cr.left - 1, 'Mods | Workshop on one line inside the column');
         check(wb[0] && wb[0].scrollWidth <= wb[0].clientWidth + 1, 'the Workshop text fits its button');
         $('#shexpWorkshopLink').click(); check(caught[caught.length - 1] === 'workshop overlay', 'Workshop opens the Steam overlay\'s Workshop page');
         // the engine's ACE toggle in the Mods row (title.js _setupACEButton shows it when ACE is offered): three buttons
         var aceShown = $('#aceButton').is(':visible'), aceActive = $('#modsButton').hasClass('aceActive');
         if (ace && $('#aceButton').length) {
            $('#aceButton').attr('style', ''); $('#modsButton').addClass('aceActive'); C.update();
            var r3 = [rect($('#modsButton')[0]), rect($('#shexpWorkshopButton')[0]), rect($('#aceButton')[0])];
            check(r3[0] && r3[1] && r3[2] && Math.abs(r3[0].top - r3[1].top) < 1 && Math.abs(r3[2].top - r3[1].top) < 1 &&
                  Math.abs(r3[0].height - r3[1].height) < 1 && Math.abs(r3[2].height - r3[1].height) < 1, 'Mods | Workshop | ACE: one top edge, one height');
            check(r3[0] && r3[2] && cr && r3[0].left >= cr.left - 1 && r3[2].right <= cr.right + 1 && r3[0].right <= r3[1].left && r3[1].right <= r3[2].left, 'Mods | Workshop | ACE inside the column, in order');
            check(wb[0].scrollWidth <= wb[0].clientWidth + 1, 'Workshop text fits the 228 px button');
            geo.three = r3.map(function (r) { return r ? [Math.round(r.left), Math.round(r.top), Math.round(r.width), Math.round(r.height)] : null; });
            if (!aceShown) { $('#aceButton').hide(); }
            if (!aceActive) { $('#modsButton').removeClass('aceActive'); }
            C.update();
         }
         // tooltip through the game's helper (hover)
         at(0);
         $('#shexpCornerIcon').trigger('mouseover');
         var tipOk = false;
         setTimeout(function () {
            if (ace) { tipOk = $('.tooltipster-base').text().indexOf('Click to support ACE on Ko-fi!') >= 0; check(tipOk, 'hover shows the tooltip'); }
            log('corner' + (ace ? '' : '_noace') + ' ' + (fails.length ? 'FAIL' : 'PASS') + ': ' + (n - fails.length) + ' of ' + n + ' checks at ' +
                window.innerWidth + 'x' + window.innerHeight + (fails.length ? ' - failed: ' + fails.join(' | ') : '') + '; layout ' + JSON.stringify(geo) +
                ', Mods ' + (mr ? Math.round(mr.width) : '?') + ' / Workshop ' + (wr ? Math.round(wr.width) : '?') + ' px');
         }, 800);
      };
   }
   if (mode === 'texts') {
      var x = new XMLHttpRequest();
      x.open('GET', '/stonehearth/locales/stonehearth_expanded_en.json', false);   // (sync: before our baked scripts run)
      x.send();
      var fake = {}, n = 0;
      var walk = function (o, prefix) {
         for (var k in o) {
            var key = prefix ? prefix + '.' + k : k;
            if (typeof o[k] === 'string') { fake[key] = '[!' + o[k] + '!]'; n++; } else { walk(o[k], key); }
         }
      };
      try { walk(JSON.parse(x.responseText), ''); } catch (e) { log('english file: ' + x.status + ' ' + e); }
      window.stonehearthExpandedStrings = fake;
      log('test language: ' + n + ' texts from the baked English file (status ' + x.status + ')');
   }
   if (mode === 'crafter' || mode === 'crafter_nofix') {
      window.SHEXP_WORKSHOP_TEST = true;   // the harness has no game screen: let the timed checks run on the title page
      if (mode === 'crafter_nofix') {
         App._shexpWorkshopWrap = function () { log('crafter fix switched off'); };   // before show_team_workshop.js runs
      }
      var fakeUri = { 'stonehearth:usable_item_tracker': 'racetest:usable_tracker', 'stonehearth:workbench_item_tracker': 'racetest:workbench_tracker' };
      var asked = {}, traces = {};
      var callObj3 = radiant.call_obj;
      radiant.call_obj = function (obj, fn, name) {
         if (obj === 'stonehearth.inventory' && fn === 'get_item_tracker_command' && fakeUri[name]) {
            var n = asked[name] = (asked[name] || 0) + 1, d = $.Deferred();
            log('get_item_tracker_command ' + name + ' #' + n + (n === 1 ? ' -> could not dispatch' : ' -> answered'));
            setTimeout(function () {
               if (n === 1) d.reject({ error: 'could not dispatch [method obj:stonehearth.inventory fn:1 route:get_item_tracker_command]' });
               else d.resolve({ tracker: fakeUri[name] });
            }, 30);
            return d;
         }
         return callObj3.apply(radiant, arguments);
      };
      var data = { 'racetest:usable_tracker': { 'stonehearth:resources:wood:oak_log': { count: 7, canonical_uri: 'stonehearth:resources:wood:oak_log' } },
                   'racetest:workbench_tracker': { 'stonehearth:crafter:workbench': { count: 1 } } };
      var stub2 = function () {
         var Orig = window.StonehearthDataTrace;
         if (!Orig) { setTimeout(stub2, 1); return; }
         window.StonehearthDataTrace = function (uri, components) {
            if (!data[uri]) return new Orig(uri, components);
            var n = traces[uri] = (traces[uri] || 0) + 1, d = $.Deferred(), fake = {
               progress: function (f) { d.progress(f); return fake; }, done: function (f) { d.done(f); return fake; },
               fail: function (f) { d.fail(f); return fake; }, destroy: function () { fake.destroyed = true; return fake; } };
            // count traces: the first one the crafter window makes (after it opened) fails; others (ACE's building cost
            // list and planter trace the same tracker) deliver. Workbench: the first one never delivers.
            var usable = uri === 'racetest:usable_tracker';
            var bad = usable ? !!window.__racetestWindowOpen && !window.__racetestFailedOnce : n === 1;
            if (bad && usable) window.__racetestFailedOnce = true;
            log(uri + ' trace #' + n + (bad ? (usable ? ' -> fails' : ' -> never delivers') : ' -> delivers'));
            setTimeout(function () {
               if (fake.destroyed) return;
               if (!bad) d.notify({ tracking_data: data[uri] });
               else if (usable) d.reject({ error: 'a child trace failed' });
            }, 100);
            return fake;
         };
         log('data trace stubbed (crafter)');
      };
      stub2();
      // item 28: the crafter window's own trace (radiant RadiantTrace.traceUri of the job's info object): the first fails
      var jobTraces = 0, jobInfo = { alias: 'racetest:job', class_name: 'Racetester', recipe_list: {},
                                     order_list: { orders: [], secondary_orders: [], auto_craft_orders: [] }, members: {} };
      var stub3 = function () {
         if (!window.RadiantTrace || !RadiantTrace.prototype.traceUri) { setTimeout(stub3, 1); return; }
         var traceUri = RadiantTrace.prototype.traceUri;
         RadiantTrace.prototype.traceUri = function (uri) {
            if (uri !== 'racetest:job_info') return traceUri.apply(this, arguments);
            var n = ++jobTraces, d = $.Deferred(), me = this;
            this._top_deferred = d;
            log('job info trace #' + n + (n === 1 ? ' -> fails (a child trace failed)' : ' -> delivers'));
            setTimeout(function () {
               if (me._destroyed) return;
               if (n === 1) d.reject({ error: 'a child trace failed' });
               else d.notify($.extend(true, {}, jobInfo));
            }, 100);
            return d;
         };
      };
      stub3();
      window.__crafterViewReport = function () {
         var v = window.__racetestView, name = v ? v.get('model.class_name') : undefined;
         // the real class must exist (an exception in app.js's workshopManager setter stops the file before it is defined)
         var ok = name === 'Racetester' && jobTraces >= 2 && window.__racetestViewKind === 'App.StonehearthTeamCrafterView';
         log('crafter view ' + (ok ? 'PASS' : 'FAIL') + ': ' + (window.__racetestViewKind || 'no view') + ', class name ' + name +
             ' (want Racetester), job info traces ' + jobTraces + ' (want >= 2)');
      };
      window.__crafterReport = function () {
         var m = App.workshopManager || {};
         var usable = m.usableItemTrackerData || {}, wb = m.workbenchItemTrackerData || {};
         var oak = usable['stonehearth:resources:wood:oak_log'] ? usable['stonehearth:resources:wood:oak_log'].count : 0;
         var ok = oak === 7 && !!wb['stonehearth:crafter:workbench'];
         log('crafter ' + (ok ? 'PASS' : 'FAIL') + ': usable tracker ' + (m.usableItemTracker || 'MISSING') + ', workbench tracker ' +
             (m.workbenchItemTracker || 'MISSING') + ', oak logs available ' + oak + ' (want 7), workbench known ' +
             !!wb['stonehearth:crafter:workbench'] + ' (want true); getter calls ' + JSON.stringify(asked) + ', traces ' + JSON.stringify(traces));
      };
   }
   if (mode === 'calls') {
      var callObj = radiant.call_obj, call = radiant.call, jobFails = 0, popLost = 0;
      radiant.call_obj = function (obj, fn) {
         if (obj === 'stonehearth.job' && fn === 'get_all_job_data' && jobFails < 3) {
            jobFails++; log('get_all_job_data -> could not dispatch (' + jobFails + ')');
            var d = $.Deferred();
            setTimeout(function () { d.reject({ error: 'could not dispatch [method obj:stonehearth.job fn:1 route:get_all_job_data]' }); }, 50);
            return d;
         }
         return callObj.apply(radiant, arguments);
      };
      radiant.call = function (fn) {
         if (fn === 'stonehearth:get_population' && popLost < 1) {
            popLost++; log('get_population -> answer lost');
            return $.Deferred();   // never answers
         }
         return call.apply(radiant, arguments);
      };
   }
   if (mode === 'trace' || mode === 'trace_always') {
      window.SHEXP_UI_WATCHDOG = { after: 20000, idle: 10000 };
      var first = true;
      try { first = !sessionStorage.getItem('racetest_trace_done'); sessionStorage.setItem('racetest_trace_done', '1'); } catch (e) {}
      // this script runs before stonehearth's data_trace.js (manifests load alphabetically): stub the class once it exists
      var stub = function () {
         var Orig = window.StonehearthDataTrace;
         if (!Orig) { setTimeout(stub, 1); return; }
         window.StonehearthDataTrace = function (uri, components) {
            if (uri === 'stonehearth:data:happiness_constants') {
               log('happiness_constants trace: first event lost');
               var fake = { progress: function () { return fake; }, done: function () { return fake; }, fail: function () { return fake; }, destroy: function () { return fake; } };
               return fake;
            }
            return new Orig(uri, components);
         };
         log('data trace stubbed');
      };
      if (first || mode === 'trace_always') stub();
   }
   if (mode === 'slice') {
      var callObj2 = radiant.call_obj, asks = 0;
      radiant.call_obj = function (obj, fn) {
         if (obj === 'stonehearth.subterranean_view' && fn === 'get_subterranean_state_command') {
            asks++;
            var late = asks > 1, d = $.Deferred();
            log('get_subterranean_state_command #' + asks + ' -> clip ' + (late ? 'on (restored)' : 'off (not restored yet)'));
            setTimeout(function () { d.resolve({ clip_enabled: late, clip_height: late ? 30 : 24, xray_mode: null }); }, 20);
            return d;
         }
         if (obj === 'stonehearth.subterranean_view' || obj === 'stonehearth.appeal_heatmap') { var d2 = $.Deferred(); setTimeout(function () { d2.resolve({}); }, 20); return d2; }
         return callObj2.apply(radiant, arguments);
      };
   }
   var t0 = performance.now();
   var shown = function () {   // the title menu is visible
      var el = document.getElementById('titlescreen');
      if (el && el.offsetParent !== null && getComputedStyle(el).display !== 'none') {
         log('title menu visible after ' + Math.round(performance.now() - t0) + ' ms');
         window.__titleAt = Math.round(performance.now());
         if (window.__cornerTest) { setTimeout(window.__cornerTest, 3000); }
         if (window.__netTest) { setTimeout(window.__netTest, 2000); }
         if (window.__modsTest) { setTimeout(window.__modsTest, 2000); }
         return;
      }
      // every 20 ms: __titleAt must not lag the page's own title watchers (launcher_check.js looks every 250 ms; with the
      // same 250 ms here the two could be up to 250 ms apart and corner_nohook's 1 s rule check failed now and then)
      if (performance.now() - t0 < 60000) setTimeout(shown, 20);
   };
   shown();
   var wait = function () {
      if (window.App && App.waitForGameLoad) { App.waitForGameLoad().then(function () {
         log('waitForGameLoad resolved after ' + Math.round(performance.now() - t0) + ' ms');
         if (mode === 'texts' || mode === 'texts_en') {
            setTimeout(function () {
               var seen = [], plain = [];
               var look = function (what, s) { if (typeof s !== 'string' || !s) { return; } seen.push(s); if (mode === 'texts' && s.indexOf('[!') < 0) { plain.push(what + ': ' + s); } };
               (window.ShExpSettings && ShExpSettings.entries || []).forEach(function (e) {
                  look(e.key + '.label', e.label); look(e.key + '.text', e.text); look(e.key + '.note', e.note);
                  (e.options || []).forEach(function (o, i) { look(e.key + '.option' + i, o.label); look(e.key + '.option' + i + '.text', o.text); });
               });
               ['uc4r0g-0w1', 'uc7r0g-0w1', 'uc6r0g-0w1f8', 'um8r1g-0w1', 'um0r2g-0w1', 'um0r0gs1w1'].forEach(function (c) {
                  (App.shexpUiStatusText ? App.shexpUiStatusText(c, true) : []).forEach(function (l) { look('warning ' + c, l); });
               });
               var english = App.shexpUiStatusText ? App.shexpUiStatusText('um0r2g-0w1', true)[0] : '';
               var loaded = (window.__racelog.join('\n').indexOf('our texts in en') >= 0);
               if (mode === 'texts') {
                  log('texts ' + (seen.length >= 20 && !plain.length ? 'PASS' : 'FAIL') + ': ' + seen.length + ' texts looked at, ' + plain.length +
                      ' not translatable' + (plain.length ? ': ' + plain.slice(0, 8).join(' | ') : '') + '; e.g. ' + seen[0]);
               } else {
                  var ok = english === 'The interface crashed and restarted by itself (2 of 3 restarts). The game kept running.';
                  log('texts_en ' + (ok ? 'PASS' : 'FAIL') + ': warning text "' + english + '", ' + Object.keys(window.stonehearthExpandedStrings || {}).length +
                      ' texts loaded from the English file');
               }
            }, 3000);
         }
         if ((mode === 'crafter' || mode === 'crafter_nofix') && App.workshopManager) {
            setTimeout(function () {   // a crafter window opens (what its show() does)
               log('crafter window opens');
               window.__racetestWindowOpen = true;
               App.workshopManager.workshops.racetest = { isVisible: true };
               App.workshopManager.pauseOrResumeTrackingItems();
               // item 28: a crafter window for the fake job, as createWorkshop makes it (not shown, not rendered)
               try {
                  Ember.run(function () { window.__racetestView = App.StonehearthTeamCrafterView.create({ uri: 'racetest:job_info' }); });
                  window.__racetestViewKind = 'App.StonehearthTeamCrafterView';
               } catch (e) {
                  log('crafter view: App.StonehearthTeamCrafterView.create failed (' + e + '): a plain App.View instead; App has ' +
                      Object.keys(App).filter(function (k) { return /craft|workshop/i.test(k); }).join(', '));
                  Ember.run(function () { window.__racetestView = App.View.extend({ uriProperty: 'model' }).create({ uri: 'racetest:job_info' }); });
                  window.__racetestViewKind = 'App.View';
               }
               App.workshopManager.workshops['racetest:job'] = window.__racetestView;
            }, 1000);
            setTimeout(function () { window.__crafterReport(); window.__crafterViewReport(); }, 32000);
         }
         if (mode === 'bounds') {   // tooltip_scroll.js (1.1 item 20): a list scrolled under an item's open pop-up
            var tipT0 = Date.now();
            var tipLoaded = function (f) {
               if (window.stonehearthExpandedTooltipScroll || Date.now() - tipT0 > 20000) { f(); } else { setTimeout(function () { tipLoaded(f); }, 100); }
            };
            tipLoaded(function () { setTimeout(function () {   // after the drag checks below (their mouse moves)
               var $list = $('<div id="racetestList" style="position:absolute;left:900px;top:100px;width:300px;height:400px;' +
                             'overflow-y:scroll;background:#333;z-index:9999"></div>').appendTo('body');
               for (var i = 0; i < 40; i++) { $list.append('<div class="racetestRow" style="height:40px;color:#fff">item ' + i + '</div>'); }
               var $rows = $list.children();
               $rows.each(function (i) { App.tooltipHelper.createDynamicTooltip($(this), function () { return $('<div>pop-up of item ' + i + '</div>'); }); });
               var hover = function ($row) {   // the pointer comes to rest on a row (what the item's own mouseover does)
                  var r = $row[0].getBoundingClientRect(), px = r.left + 50, py = r.top + 20;
                  document.dispatchEvent(new MouseEvent('mousemove', { bubbles: true, clientX: px, clientY: py, view: window }));
                  $row[0].dispatchEvent(new MouseEvent('mouseover', { bubbles: true, clientX: px, clientY: py, view: window }));
               };
               var st = function ($row) { try { return $row.tooltipster('status'); } catch (e) { return 'none'; } };
               hover($rows.eq(2));
               var a = st($rows.eq(2));
               $list[0].scrollTop = 400;   // the list scrolls 10 rows under the still pointer, no mouse event
               setTimeout(function () {
                  var b = st($rows.eq(2));
                  hover($rows.eq(13));     // now on a row, and the list moves only 5 px: it stays under the pointer
                  var c = st($rows.eq(13));
                  $list[0].scrollTop = 405;
                  setTimeout(function () {
                     var d = st($rows.eq(13));
                     var ok = (a === 'shown' || a === 'appearing') && (b === 'hidden' || b === 'disappearing') &&
                              (c === 'shown' || c === 'appearing') && (d === 'shown' || d === 'appearing') && !!window.stonehearthExpandedTooltipScroll;
                     log('tooltips ' + (ok ? 'PASS' : 'FAIL') + ': item 2 pop-up ' + a + ', after scrolling it away ' + b + ' (want hidden / disappearing); ' +
                         'item 13 pop-up ' + c + ', after 5 px ' + d + ' (want still shown); tooltip_scroll.js ' + (window.stonehearthExpandedTooltipScroll ? 'loaded' : 'NOT loaded'));
                  }, 500);
               }, 500);
            }, 3000); });
         }
         if (mode === 'bounds') {   // window_bounds.js (GitHub #6): a draggable window dragged far out, and one left outside
            var boundsT0 = Date.now();
            var whenLoaded = function (f) {   // baked scripts load once our texts are ready (~8 s in the harness)
               if (window.stonehearthExpandedWindowBounds || Date.now() - boundsT0 > 20000) { f(); } else { setTimeout(function () { whenLoaded(f); }, 100); }
            };
            whenLoaded(function () {
               var W = window.innerWidth, H = window.innerHeight, fails = [], n = 0;
               var check = function (ok, what) { n++; if (!ok) { fails.push(what); } };
               var $w = $('<div id="racetestWin" style="position:absolute;left:300px;top:200px;width:400px;height:300px;' +
                          'background:#333;z-index:9999"><div class="title" style="height:30px;background:#666">drag me</div></div>').appendTo('body');
               $w.draggable({ handle: '.title' });
               var mouse = function (type, x, y) {
                  var t = type === 'mousedown' ? $w.find('.title')[0] : document;
                  t.dispatchEvent(new MouseEvent(type, { bubbles: true, cancelable: true, clientX: x, clientY: y, button: 0, buttons: type === 'mouseup' ? 0 : 1, view: window }));
               };
               var drag = function (x0, y0, x1, y1) {   // in steps, as a hand would
                  mouse('mousedown', x0, y0);
                  for (var i = 1; i <= 20; i++) { mouse('mousemove', x0 + (x1 - x0) * i / 20, y0 + (y1 - y0) * i / 20); }
                  mouse('mouseup', x1, y1);
               };
               var r = function () { return $w[0].getBoundingClientRect(); };
               drag(310, 210, -3000, -3000);
               var a = r();
               check(a.right >= 79 && a.top >= -1, 'dragged to the top left: right ' + Math.round(a.right) + ' (want >= 80), top ' + Math.round(a.top) + ' (want >= 0)');
               drag(a.left + 10, a.top + 10, W + 3000, H + 3000);
               var b = r();
               check(b.left <= W - 79 && b.top <= H - 39, 'dragged to the bottom right: left ' + Math.round(b.left) + ' (want <= ' + (W - 80) + '), top ' + Math.round(b.top) + ' (want <= ' + (H - 40) + ')');
               drag(b.left + 10, b.top + 10, 410, 310);
               var c = r();
               check(Math.abs(c.left - 400) <= 2 && Math.abs(c.top - 300) <= 2, 'dragged inside: at ' + Math.round(c.left) + ',' + Math.round(c.top) + ' (want 400,300: not moved by us)');
               $w.css({ left: -2000, top: H + 500 });   // left outside (a smaller game window, or opened where it was left)
               window.stonehearthExpandedWindowBoundsCheck && window.stonehearthExpandedWindowBoundsCheck();
               var d = r();
               check(d.right >= 79 && d.top <= H - 39, 'left outside, then checked: right ' + Math.round(d.right) + ', top ' + Math.round(d.top));
               // ACE's Citizens window (game test 2026-12-03): the draggable is a full-width wrapper with no height; the
               // panel the player sees is a child in its middle. Moved far left, the panel must come back, not the wrapper.
               var $z = $('<div id="racetestWrap" style="position:absolute;left:0;top:0;width:' + W + 'px;height:0;z-index:9998">' +
                          '<div class="panel" style="position:absolute;left:' + Math.round(W / 2 - 200) + 'px;top:100px;width:400px;height:300px;background:#363">' +
                          '<div class="title" style="height:30px;background:#696">wrapped</div></div></div>').appendTo('body');
               $z.draggable({ handle: '.title' });
               $z.css({ left: -3000, top: 0 });
               window.stonehearthExpandedWindowBoundsCheck && window.stonehearthExpandedWindowBoundsCheck();
               var p = $z.find('.panel')[0].getBoundingClientRect();
               check(p.right >= 79 && p.left <= W - 79, 'zero-height wrapper moved out, then checked: its panel at ' + Math.round(p.left) + '..' + Math.round(p.right) + ' (want right >= 80)');
               $z.remove();
               check(!!window.stonehearthExpandedWindowBounds, 'window_bounds.js loaded');
               log('bounds ' + (fails.length ? 'FAIL' : 'PASS') + ': ' + (n - fails.length) + ' of ' + n + ' checks at ' + W + 'x' + H +
                   (fails.length ? ' - failed: ' + fails.join(' | ') : ''));
            });
         }
         if (mode === 'slice' && App.StonehearthTerrainVisionWidget) {
            var v = null;
            setTimeout(function () {
               try { Ember.run(function () { v = App.StonehearthTerrainVisionWidget.create({ container: App.__container__ }); v.appendTo('body'); }); }
               catch (e) { log('vision widget could not be created: ' + e); }
            }, 0);
            var report = function (when) {
               try { log('vision widget at ' + when + ': clip_enabled=' + v.get('clip_enabled') + ', slice button ' + (v.$('#sliceButton').hasClass('clip') ? 'ON' : 'off') + ', height ' + v.get('clip_height')); }
               catch (e) { log('vision widget at ' + when + ': ' + e); }
            };
            setTimeout(function () { report('1 s'); }, 1000);
            setTimeout(function () { report('8 s'); }, 8000);
         }
      }); }
      else setTimeout(wait, 100);
   };
   wait();
})();
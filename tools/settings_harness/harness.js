// Settings window harness (graphics chat, 2026-11-22): ACE's settings markup + the game's own LESS (base, gui, stock
// settings, ACE settings) + our stonehearth_expanded_settings.less / .js + app.js's _shexpGfx, with Ember / radiant / hook mocked.
// ?ssao=0 starts with an old save that has enable_ssao off. ?anim=none: a save without anim_mode (the default, CPU
// multi-threaded, applies); ?anim=1: multi-threaded saved; without it the save has CPU (0), which must be kept.
// ?vsync=2: the player changed the VSync box before; without it the save has an older build's vsync_managed 1 (any
// OK), which must not count.
(function () {
   var lines = [], fails = 0, errors = [];
   window.onerror = function (m, src, line) { errors.push(m + ' @' + src + ':' + line); };
   function log(s) { lines.push(s); $('#out').text(lines.join('\n')); }
   function check(name, ok, info) { if (!ok) fails++; log((ok ? 'OK    ' : 'FAIL  ') + name + (info !== undefined ? '   [' + info + ']' : '')); }
   var q = location.search, ssaoSaved = !/ssao=0/.test(q);
   var animQ = (/anim=(none|0|1)/.exec(q) || [])[1], animSaved = animQ === 'none' ? undefined : (animQ === '1' ? 1 : 0);
   var animWant = animSaved === undefined ? 1 : animSaved;   // what the row must show and the startup sync send
   // ?vsync=2: the player changed the VSync box before (managed); without it the save has an older build's 1 (any OK)
   var vsyncManaged = /vsync=2/.test(q);
   // "Memory use" was removed (2026-11-22): the save still has a tester's mods.stonehearth.stonehearth_expanded_memory_mode = 1, which
   // nothing may show, ask the hook about or write back
   var memAsked = 0;
   // "Multiplayer compression": ?net=6 Enhanced saved, ?net=9 Standard saved (?net=x: a value the page never saves, counts
   // as Standard, the default since 2026-11-26); ?netrun=N what the hook reports running (default: what is saved, 9 when
   // nothing is; 1: a level forced in features.ini)
   var netQ = (/[?&]net=(6|9|x)/.exec(q) || [])[1], netSaved = netQ === undefined ? undefined : (netQ === 'x' ? 3 : +netQ);
   var netRun = parseInt((/netrun=(\d)/.exec(q) || [])[1] || String(netSaved === 6 ? 6 : 9), 10);
   // "Speed limit by town size" (beta 3): ?cap=1 on saved, ?cap=0 off saved, without it nothing saved (on, the default)
   var capQ = (/[?&]cap=(0|1)/.exec(q) || [])[1], capSaved = capQ === undefined ? undefined : capQ === '1';
   var cfg = { 'stonehearth_expanded_gfx': { render_scale: 100, fps_limit: 0, particles: 1, ao_quality: 0, anim_mode: animSaved, vsync_managed: vsyncManaged ? 2 : 1 },
               'renderer.enable_vsync': true, 'stonehearth_expanded_options.ui_host': true, 'stonehearth_expanded_options.ui_gpu_raster': false, 'stonehearth_expanded_options.discord_presence': 1,
               'stonehearth_expanded_options.discord_join': 1, 'mods.stonehearth.stonehearth_expanded_memory_mode': 1,
               'mods.stonehearth.stonehearth_expanded_net_compression': netSaved, 'mods.stonehearth_expanded_bugfix.speed_cap': capSaved };
   var sets = [], sent = [], stockApplied = [], observers = [];
   window.radiant = { call: function (name, a, b) {
      var d = $.Deferred();
      if (name === 'radiant:get_config') { var o = {}; o[a] = cfg[a]; d.resolve(o); }
      else { if (name === 'radiant:set_config') sets.push([a, b]); d.resolve({}); }
      return d.promise();
   } };
   window.i18n = { t: function (k) { return k; } };
   window.App = { SettingsView: { mixins: [], reopen: function (m) { this.mixins.push(m); } },
                  shexpHookActive: true, shexpUiStatus: 'um0r0g-', shexpWindows10: true };
   var realAjax = $.ajax;
   $.ajax = function (o) {
      var url = typeof o === 'string' ? o : o.url, d = $.Deferred();
      if (/stonehearth_expanded_hook\/gfx$/.test(url)) d.resolve('anim=1_a2');
      else if (/stonehearth_expanded_hook\/memmode$/.test(url)) { memAsked++; d.reject(); }   // removed: must not be asked
      else if (/stonehearth_expanded_hook\/netcomp$/.test(url)) d.resolve('z' + netRun);   // net_zlib.h reply
      else if (/stonehearth_expanded_hook\/gfx\//.test(url)) { sent.push(url); d.resolve('ok'); }
      else if (/stonehearth_expanded_hook\/ping/.test(url)) d.resolve('ok');
      else if (/\/stonehearth_expanded\/status/.test(url)) d.resolve({ vram: { game_mb: 2000, ui_mb: 300, total_mb: 12288, budget_mb: 11000, gpu: 'Test GPU' },
                                                        ram: { game_mb: 6000, ui_mb: 400, total_mb: 32768 }, cpu: null });
      else return realAjax.apply(this, arguments);
      return d.promise();
   };
   $.getJSON = function (url) { return $.ajax({ url: url, dataType: 'json' }); };

   function staticTemplate(html) {
      var t = /<script type="text\/x-handlebars" data-template-name="settings">([\s\S]*?)<\/script>/.exec(html)[1];
      t = t.substring(0, t.indexOf('<div id="gameplayTab"')) + t.substring(t.indexOf('<div id=buttons>'));   // drop the loop tabs
      t = t.replace(/\{\{input type="checkbox" id="([^"]+)"[^}]*\}\}/g, '<input type="checkbox" id="$1">');
      t = t.replace(/\{\{i18n ([^}]+)\}\}/g, function (all, key) { return key.split('.').pop().replace(/_/g, ' '); });
      return t.replace(/\{\{[^}]*\}\}/g, '');
   }
   function compileLess(done) {
      realAjax({ url: '/h/stonehearth/ui/root/css/style.less', dataType: 'text' }).done(function (data) {
         ['/h/stonehearth/ui/shell/settings/settings.less', '/h/ace/settings.less', '/wt/mods/stonehearth_expanded_settings/ui/stonehearth_expanded_settings.less']
            .forEach(function (u) { data += '\n@import "' + u + '";'; });
         new less.Parser({ paths: ['/h/stonehearth/ui/root/css/'] }).parse(data, function (err, tree) {
            if (err) { check('LESS compiles', false, JSON.stringify(err)); return; }
            check('LESS compiles (game base + gui + stock settings + ACE settings + stonehearth_expanded_settings.less)', true);
            $('<style/>').html(tree.toCSS()).appendTo('head');
            done();
         });
      });
   }
   function loadScript(url, done) { var s = document.createElement('script'); s.src = url; s.onload = done; s.onerror = function () { check('load ' + url, false); }; document.body.appendChild(s); }

   var view;
   function makeView() {
      view = {
         isDestroyed: false, isDestroying: false, isVisible: true,
         $: function (sel) { var r = $('#settings'); return sel ? r.find(sel) : r; },
         get: function (k) { return this[k]; },
         set: function (k, v) { this[k] = v; observers.forEach(function (o) { if (o[0] === k) o[1](); }); },
         addObserver: function (p, fn) { observers.push([p, fn]); },
         fromResToVal: function (v) { return v; },
         getGraphicsConfig: function (persist) {   // ACE settings.js getGraphicsConfig (reads the page)
            return { enable_shadows: $('#shadowResSlider').slider('value') > 0, enable_vsync: $('#opt_enableVsync').is(':checked'),
                     fullscreen: $('#opt_enableFullscreen').is(':checked'), msaa_samples: $('#opt_enableAntiAliasing').is(':checked') ? 1 : 0,
                     shadow_quality: $('#shadowResSlider').slider('value'), max_lights: $('#maxLightsSlider').slider('value'),
                     max_shadows: $('#maxShadowsSlider').slider('value'), persistConfig: persist, draw_distance: $('#drawDistSlider').slider('value'),
                     enable_dynamic_icons: $('#opt_enableDynamicIcons').is(':checked'), use_high_quality: !$('#opt_disableDeferredRenderer').is(':checked'),
                     enable_ssao: $('#opt_enableSsao').is(':checked'), graphics_preset: 0 };
         },
         didInsertElement: function () {},
         willDestroyElement: function () {},
         applyConfig: function (p) { stockApplied.push(this.getGraphicsConfig(p)); },
         applySettings: function () { this.applyConfig(true); },
         cancel: function () {}
      };
      App.SettingsView.mixins.forEach(function (m) {          // Ember reopen: each function wraps the previous one (_super)
         $.each(m, function (k, fn) {
            if (typeof fn !== 'function') { view[k] = fn; return; }
            var sup = view[k] || function () {};
            view[k] = function () { var prev = this._super; this._super = sup; try { return fn.apply(this, arguments); } finally { this._super = prev; } };
         });
      });
   }
   function stockInit() {   // what ACE's settings.js does when the window opens (values arrive a moment later)
      $('#shadowResSlider').slider({ value: 3, min: 0, max: 5, step: 1 });
      $('#maxLightsSlider').slider({ value: 50, min: 1, max: 400, step: 1 });
      $('#maxShadowsSlider').slider({ value: 8, min: 0, max: 16, step: 1 });
      $('#drawDistSlider').slider({ value: 1000, min: 500, max: 1000, step: 10 });
      $('#drawDistDescription').text('1000');
      $('#opt_enableVsync').prop('checked', true);
      // presets and "Use recommended graphics settings" set the box by script, as ACE's _updateGraphicsSliders does
      $('#opt_useMinimumGraphics').on('click', function () { $('#opt_enableSsao').prop('checked', false); });
      $('#opt_useUltraGraphics').on('click', function () { $('#opt_enableSsao').prop('checked', true); });
      $('#useRecommendedGraphicsButton').on('click', function (e) { e.preventDefault(); $('#opt_enableSsao').prop('checked', true); });
      setTimeout(function () {                                 // the saved config arrives (Ember binding -> box, observer)
         $('#opt_enableSsao').prop('checked', ssaoSaved);
         view.set('context.enable_ssao', ssaoSaved);
         // a saved max_shadows above the game's 16: ACE sets the slider to it and jQuery UI trims it to 16
         $('#maxShadowsSlider').slider('value', 18); $('#maxShadowsDescription').text($('#maxShadowsSlider').slider('value'));
         view.set('context.max_shadows', 18);
         view.oldConfig = view.getGraphicsConfig(false);
      }, 150);
   }
   function aoChecked() { var r = $('input[name="shexpOpt_ao_quality"]:checked'); return r.length ? $('label[for="' + r.attr('id') + '"]').text() : '(none)'; }
   function clickLabel(rowKey, text) { $('#shexpRow_' + rowKey + ' label').filter(function () { return $(this).text() === text; }).click(); }
   function later(ms, fn) { setTimeout(fn, ms); }

   function run() {
      var gfxValues = function () { return view._shexpGfxValues(); };
      log('--- structure');
      check('stock "Enable Ambient Occlusion" row hidden', !$('#opt_enableSsao').closest('.setting').is(':visible'));
      check('AO row: Off / Game default / Enhanced radios', $('#shexpRow_ao_quality label').map(function () { return $(this).text(); }).get().join('/') === 'Off/Game default/Enhanced',
            $('#shexpRow_ao_quality label').map(function () { return $(this).text(); }).get().join('/'));
      check('Particles: 4 radios, Animation: 2 radios', $('#shexpRow_particles input[type=radio]').length === 4 && $('#shexpRow_anim_mode input[type=radio]').length === 2);
      check('render scale + frame-rate limit stay sliders', $('#shexpSlider_render_scale').hasClass('ui-slider') && $('#shexpSlider_fps_limit').hasClass('ui-slider'));
      check('"changes speed, not memory" on Particles, AO, Animation, Draw Distance',
            ['particles', 'ao_quality', 'anim_mode'].every(function (k) { return $('#shexpRow_' + k + ' .shexpSpeedNote').text() === 'changes speed, not memory'; }) &&
            $('#shexpDrawDistNote').text() === 'changes speed, not memory');
      check('saved choices shown (particles Reduced)', $('#shexpRow_particles input:checked').next('label').text() === 'Reduced');
      var animLabel = $('#shexpRow_anim_mode input:checked').next('label').text();
      check('Animation starts as ' + (animSaved === undefined ? 'the default, CPU multi-threaded (nothing saved)' : 'saved (' + animSaved + ')'),
            animLabel === (animWant === 1 ? 'CPU multi-threaded' : 'CPU (game default)'), animLabel);
      var syncs = sent.filter(function (u) { return /\/sync_/.test(u); });
      check('startup sync sends the hook m' + animWant, syncs.length > 0 && /_m(\d)$/.exec(syncs[syncs.length - 1])[1] === String(animWant), syncs[syncs.length - 1]);
      check('AO starts as the save says', aoChecked() === (ssaoSaved ? 'Game default' : 'Off'), aoChecked());
      var ms = $('#maxShadowsSlider');
      check('Maximum Number of Shadows: slider up to 20, the saved 18 shown (not trimmed to 16)', ms.slider('option', 'max') === 20 && ms.slider('value') === 18 &&
            $('#maxShadowsDescription').text() === '18' && view.getGraphicsConfig(false).max_shadows === 18,
            'max ' + ms.slider('option', 'max') + ', value ' + ms.slider('value') + ', text ' + $('#maxShadowsDescription').text());
      ms.slider('value', 20);
      check('... and it goes to 20', ms.slider('value') === 20 && view.getGraphicsConfig(false).max_shadows === 20);
      ms.slider('value', 18);
      log('--- ambient occlusion = the game\'s box');
      clickLabel('ao_quality', 'Off');
      later(120, function () {
         check('Off: the game\'s box unticked, getGraphicsConfig().enable_ssao false', !$('#opt_enableSsao').is(':checked') && view.getGraphicsConfig(false).enable_ssao === false);
         clickLabel('ao_quality', 'Enhanced');
         later(120, function () {
            check('Enhanced: box ticked, ao_quality 2', $('#opt_enableSsao').is(':checked') && gfxValues().pending.ao_quality === 2 && aoChecked() === 'Enhanced');
            $('#opt_useMinimumGraphics').click();
            later(120, function () {
               check('preset turning the box off -> Off shown', aoChecked() === 'Off', aoChecked());
               check('... Enhanced remembered while off', gfxValues().pending.ao_quality === 2);
               $('#opt_useUltraGraphics').click();
               later(120, function () {
                  check('preset turning it on -> Enhanced again', aoChecked() === 'Enhanced', aoChecked());
                  $('#opt_useMinimumGraphics').click();
                  later(80, function () {
                     $('#useRecommendedGraphicsButton').click();
                     later(120, function () {
                        check('"Use recommended" (box on) -> Enhanced', aoChecked() === 'Enhanced', aoChecked());
                        view.set('context.enable_ssao', false); $('#opt_enableSsao').prop('checked', false); view.set('context.enable_ssao', false);
                        later(120, function () {
                           check('Ember value change (observer) -> Off', aoChecked() === 'Off', aoChecked());
                           $('#opt_enableSsao').prop('checked', true);
                           $('#opt_disableDeferredRenderer').prop('checked', true).click().prop('checked', true);
                           later(120, function () {
                              var dis = $('#shexpRow_ao_quality input').toArray().every(function (i) { return i.disabled; });
                              check('fallback renderer on: AO greyed out with the note, choice kept', dis && aoChecked() === 'Enhanced' &&
                                    $('#shexpRow_ao_quality .sliderDescription').not('.shexpSpeedNote').is(':visible'));
                              $('#opt_disableDeferredRenderer').prop('checked', false).click().prop('checked', false);
                              later(120, function () {
                                 check('fallback off again: AO usable', $('#shexpRow_ao_quality input').toArray().every(function (i) { return !i.disabled; }));
                                 part2();
                              });
                           });
                        });
                     });
                  });
               });
            });
         });
      });
   }
   function part2() {
      log('--- OK');
      clickLabel('particles', 'Minimal');
      var animPick = animWant === 1 ? 0 : 1;                  // the other choice: the player can switch either way
      clickLabel('anim_mode', animPick === 1 ? 'CPU multi-threaded' : 'CPU (game default)');
      later(100, function () {
         sets.length = 0; sent.length = 0;
         view.applySettings();
         var saved = {}; sets.forEach(function (s) { saved[s[0]] = s[1]; });
         var st = stockApplied[stockApplied.length - 1] || {};
         check('OK saves particles 2, anim ' + animPick + ', ao_quality 2 (stonehearth_expanded_gfx.*)', saved['stonehearth_expanded_gfx.particles'] === 2 && saved['stonehearth_expanded_gfx.anim_mode'] === animPick && saved['stonehearth_expanded_gfx.ao_quality'] === 2,
               JSON.stringify(saved));
         check('OK: the game saves enable_ssao from the box (true)', st.enable_ssao === true);
         // beta 2 S1: the engine reads the shadow on/off flag as "shadows_enabled" (radiant:set_config_options 0x1F5720)
         check('OK sends shadows_enabled = enable_shadows (shadows on: true)', st.enable_shadows === true && st.shadows_enabled === true,
               'enable_shadows ' + st.enable_shadows + ', shadows_enabled ' + st.shadows_enabled);
         var was = $('#shadowResSlider').slider('value');
         $('#shadowResSlider').slider('value', 0);
         var off = view.getGraphicsConfig(true);
         $('#shadowResSlider').slider('value', was);
         check('... shadows off (slider 0): both false', off.enable_shadows === false && off.shadows_enabled === false,
               'enable_shadows ' + off.enable_shadows + ', shadows_enabled ' + off.shadows_enabled);
         check('OK sends the hook p2 / a2 / m' + animPick, sent.length && new RegExp('_p2_a2_m' + animPick + '$').test(sent[sent.length - 1]), sent[sent.length - 1]);
         if (vsyncManaged) {
            check('VSync managed before: OK with the box untouched sends the box (v1), no new marker', /_v1_/.test(sent[sent.length - 1]) && !('stonehearth_expanded_gfx.vsync_managed' in saved),
                  sent[sent.length - 1]);
         } else {
            check('VSync box untouched: OK leaves VSync to the driver (v-1, no vsync_managed written)', /_v-1_/.test(sent[sent.length - 1]) && !('stonehearth_expanded_gfx.vsync_managed' in saved),
                  sent[sent.length - 1] + ' ' + JSON.stringify(saved));
         }
         part2b();
      });
   }
   function part2b() {
      log('--- VSync box changed');
      $('#opt_enableVsync').prop('checked', false);         // the player unticks it (the screen opened with it on)
      sets.length = 0; sent.length = 0;
      view.applySettings();
      var saved = {}; sets.forEach(function (s) { saved[s[0]] = s[1]; });
      if (vsyncManaged) {
         check('VSync managed: unticking sends v0', /_v0_/.test(sent[sent.length - 1]) && !('stonehearth_expanded_gfx.vsync_managed' in saved), sent[sent.length - 1]);
      } else {
         check('VSync box changed: OK writes vsync_managed 2 and sends the box (v0)', saved['stonehearth_expanded_gfx.vsync_managed'] === 2 && /_v0_/.test(sent[sent.length - 1]),
               sent[sent.length - 1] + ' ' + JSON.stringify(saved));
      }
      $('#opt_enableVsync').prop('checked', true);
      sets.length = 0; sent.length = 0;
      view.applySettings();
      check('... and from then on the box is applied (ticked again: v1)', /_v1_/.test(sent[sent.length - 1]), sent[sent.length - 1]);
      part3();
   }
   function part3() {
      log('--- layout: nothing under or over OK / Cancel');
      var tab = $('#graphicsTab')[0], ok = $('#applyButton')[0], cancel = $('#cancelButton')[0];
      var rt = tab.getBoundingClientRect(), ro = ok.getBoundingClientRect(), rc = cancel.getBoundingClientRect();
      check('Graphics tab ends above the buttons', rt.bottom <= Math.min(ro.top, rc.top), 'tab bottom ' + rt.bottom.toFixed(0) + ', buttons top ' + Math.min(ro.top, rc.top).toFixed(0) +
            ', computed bottom ' + getComputedStyle(tab).bottom);
      var was = tab.style.bottom; tab.style.bottom = '80px';
      var stock = tab.getBoundingClientRect().bottom; tab.style.bottom = was;
      log('      (with the stock 80px the tab would end at ' + stock.toFixed(0) + ': ' + (stock - Math.min(ro.top, rc.top)).toFixed(0) + ' px under the buttons)');
      tab.scrollTop = tab.scrollHeight;
      var last = $(tab).children().last()[0].getBoundingClientRect();
      check('scrolled to the end: the last block is fully inside the tab', last.bottom <= tab.getBoundingClientRect().bottom + 1, 'last ' + last.bottom.toFixed(0));
      // every slider knob and radio of the tab: whatever is visible must be inside the tab's box
      var outside = $(tab).find('.ui-slider-handle, input, label').toArray().filter(function (el) {
         var r = el.getBoundingClientRect(); if (!r.height) return false;
         var p = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
         return p && (p === cancel || p === ok || cancel.contains(p) || ok.contains(p)) && false;
      });
      // hit tests need the buttons inside the viewport (the browser pane: emulate 1440x1000)
      var covered = 0, points = 0, probe = function () {
         [cancel, ok].forEach(function (b) {
            var r = b.getBoundingClientRect();
            for (var x = r.left + 2; x < r.right - 1; x += 5) for (var y = r.top + 2; y < r.bottom - 1; y += 5) {
               points++; var p = document.elementFromPoint(x, y); if (!p || !(p === b || b.contains(p))) covered++;
            }
         });
      };
      if (innerHeight < rc.bottom) log('      (viewport ' + innerWidth + 'x' + innerHeight + ' too small for hit tests: emulate 1440x1000)');
      probe(); tab.scrollTop = tab.scrollHeight; probe();
      $(tab).find('.ui-slider-handle').each(function (i, k) { tab.scrollTop = 0; var r0 = k.getBoundingClientRect(); tab.scrollTop = Math.max(0, r0.top - rt.bottom + 6); probe(); });
      check('the buttons are on top everywhere (tab at rest, at its end, each knob at the lower edge)', points > 0 && covered === 0, covered + ' of ' + points + ' points covered');
      tab.scrollTop = tab.scrollHeight;
      // scroll so a slider knob sits at the tab's lower edge and test the knob's point below the edge
      var knobs = $(tab).find('.ui-slider-handle').toArray(), overButtons = 0;
      knobs.forEach(function (k) {
         tab.scrollTop = 0; var r0 = k.getBoundingClientRect();
         tab.scrollTop = Math.max(0, r0.top - rt.bottom + 6 + tab.scrollTop);   // knob straddles the lower edge
         var r = k.getBoundingClientRect(); var y = Math.max(r.top, tab.getBoundingClientRect().bottom + 2);
         var p = document.elementFromPoint(r.left + r.width / 2, y);
         if (p === k) overButtons++;
      });
      check('no slider knob is drawn below the tab edge (' + knobs.length + ' knobs)', overButtons === 0, overButtons);
      tab.scrollTop = 0;
      part4();
   }
   function memoryUseGone(sys) {
      log('--- Memory use: removed (2026-11-22)');
      var labels = sys.find('#shexpSysRows .shexpLabel').map(function () { return $(this).text(); }).get().join('/');
      check('no "Memory use" row (a saved stonehearth_expanded_memory_mode = 1 is ignored)', !/Memory use/.test(labels) && !/More for speed/.test(sys.text()), labels);
      check('no RAM bar in the System block', sys.find('#shexpSysSettings .shexpBar').length === 0 && sys.find('#shexpSysRamBar').length === 0);
      check('the page does not ask the hook for .../memmode', memAsked === 0, memAsked);
      sets.length = 0; view.applySettings();
      var keys = sets.map(function (x) { return x[0]; });
      check('OK does not write stonehearth_expanded_memory_mode (the tester\'s key stays as it is)', keys.indexOf('mods.stonehearth.stonehearth_expanded_memory_mode') < 0, keys.join(', '));
   }
   function netCompression(sys) {
      log('--- Multiplayer compression (System tab)');
      var KEY = 'mods.stonehearth.stonehearth_expanded_net_compression';
      var row = function () { return sys.find('#shexpSysRows .shexpSetting').filter(function () { return $(this).find('.shexpLabel').text() === 'Multiplayer compression'; }); };
      var labels = row().find('label').map(function () { return $(this).text(); }).get().join('/');
      var checked = function () { var r = row().find('input:checked'); return r.length ? r.next('label').text() : '(none)'; };
      var note = function () { return sys.find('.shexpRestartNote').is(':visible'); };
      var saveNow = function () { sets.length = 0; view.applySettings(); var s = {}; sets.forEach(function (x) { s[x[0]] = x[1]; }); return s; };
      check('row right after "Discord status": Enhanced / Standard', row().length === 1 && labels === 'Enhanced/Standard' &&
            row().prev().find('.shexpLabel').text() === 'Discord status', labels);
      check('the hint says what it costs and buys', row().find('.shexpNote').text() === 'Enhanced: when you host, about 3x less processor time per joined ' +
            'player and about 1.5 % more network data; players joining you need nothing. Standard is the base game. Needs a restart.', row().find('.shexpNote').text());
      var tips = [row().find('.shexpLabel'), row().find('label').eq(0), row().find('label').eq(1)].map(function ($e) { return $e.attr('title') || ''; });
      check('the tooltips (row: both options + restart; Enhanced; Standard)',
            /3x less processor time per joined player/.test(tips[0]) && /base game/.test(tips[0]) && /after restarting/.test(tips[0]) &&
            /^Multiplayer compression: Enhanced: When you host: about 3x less processor time/.test(tips[1]) && /1\.5 % more network data/.test(tips[1]) &&
            /^Multiplayer compression: Standard: The base game's setting/.test(tips[2]), tips.join(' || '));
      var want = netSaved === 6 ? 'Enhanced' : 'Standard', wantVal = netSaved === 6 ? 6 : 9;
      check('starts as saved (' + (netSaved === undefined ? 'nothing saved: Standard, the default' : netQ === 'x' ? 'a value the page never saves: Standard' : want) + ')',
            checked() === want, checked());
      if (netRun !== wantVal) {   // the hook runs another level than the saved one
         if (netRun === 6 || netRun === 9) check('saved, not running yet (hook z' + netRun + '): restart note', note());
         else check('a level forced in features.ini (hook z' + netRun + '): the saved choice counts, no restart note', !note());
         return;
      }
      check('as running: no restart note', !note());
      var other = wantVal === 6 ? 1 : 0, otherVal = wantVal === 6 ? 9 : 6;
      row().find('input').eq(other).prop('checked', true).trigger('change');
      check((other ? 'Standard' : 'Enhanced') + ' picked: restart note shown', note());
      var s = saveNow();
      check('OK saves ' + KEY + ' = ' + otherVal, s[KEY] === otherVal, JSON.stringify(s));
      check('after OK it still needs a restart (the hook runs ' + want + ' until then)', note());
      row().find('input').eq(1 - other).prop('checked', true).trigger('change');
      s = saveNow();
      check('back to ' + want + ': OK saves ' + wantVal + ', nothing pending', s[KEY] === wantVal && !note(), JSON.stringify(s));
   }
   function speedCap(sys) {
      log('--- Speed limit by town size (System tab)');
      var KEY = 'mods.stonehearth_expanded_bugfix.speed_cap';
      var row = function () { return sys.find('#shexpSysRows .shexpSetting').filter(function () { return $(this).find('.shexpLabel').text() === 'Speed limit by town size'; }); };
      var labels = row().find('label').map(function () { return $(this).text(); }).get().join('/');
      var checked = function () { var r = row().find('input:checked'); return r.length ? r.next('label').text() : '(none)'; };
      var note = function () { return sys.find('.shexpRestartNote').is(':visible'); };
      var saveNow = function () { sets.length = 0; view.applySettings(); var s = {}; sets.forEach(function (x) { s[x[0]] = x[1]; }); return s; };
      check('row right after "Multiplayer compression": On / Off', row().length === 1 && labels === 'On/Off' &&
            row().prev().find('.shexpLabel').text() === 'Multiplayer compression', labels);
      check('the hint warns against turning it off in large towns', /^Turning this off is not recommended for large towns: /.test(row().find('.shexpNote').text()),
            row().find('.shexpNote').text());
      var tips = [row().find('.shexpLabel'), row().find('label').eq(0), row().find('label').eq(1)].map(function ($e) { return $e.attr('title') || ''; });
      check('the tooltips (row: limits, at once, host; On; Off) and no restart',
            /Above 80 hearthlings 4x speed is off, above 100 only 1x/.test(tips[0]) && /Applies at once/.test(tips[0]) && /host's setting/.test(tips[0]) &&
            !/after restarting/.test(tips[0]) && /^Speed limit by town size: On: Recommended/.test(tips[1]) &&
            /^Speed limit by town size: Off: .*Not recommended for large towns/.test(tips[2]), tips.join(' || '));
      var want = capSaved === false ? 'Off' : 'On';
      check('starts as saved (' + (capSaved === undefined ? 'nothing saved: On, the default' : want) + ')', checked() === want, checked());
      check('no restart note', !note());
      var other = want === 'On' ? 1 : 0;
      row().find('input').eq(other).prop('checked', true).trigger('change');
      check((other ? 'Off' : 'On') + ' picked: still no restart note (applies at once)', !note());
      var s = saveNow();
      check('OK saves ' + KEY + ' = ' + (other ? 'false' : 'true') + ' (the cap\'s own switch, a boolean)', s[KEY] === !other, JSON.stringify(s));
      row().find('input').eq(1 - other).prop('checked', true).trigger('change');
      s = saveNow();
      check('back to ' + want + ': OK saves ' + (want === 'On'), s[KEY] === (want === 'On') && !note(), JSON.stringify(s));
   }
   function part4() {
      log('--- System tab (registry tab option)');
      $('#graphicsTab').hide(); $('#systemTab').show();
      var sys = $('#systemTab');
      check('System tab has the "Stonehearth Expanded" block', sys.find('#shexpSysSettings h2').text() === 'Stonehearth Expanded');
      check('Discord status row there (Off / On / On, with town name)', sys.find('#shexpSysRows .shexpLabel').first().text() === 'Discord status' &&
            sys.find('#shexpSysRows .shexpSetting').first().find('input[type=radio]').length === 3);
      check('... and not in the Graphics tab\'s Interface block', $('#shexpGfxRows .shexpLabel').filter(function () { return $(this).text() === 'Discord status'; }).length === 0);
      check('Interface block keeps Interface engine + rendering', $('#shexpGfxRows .shexpLabel').map(function () { return $(this).text(); }).get().join('/') === 'Interface engine/Interface rendering');
      var rs = sys[0].getBoundingClientRect(), rb = $('#applyButton')[0].getBoundingClientRect();
      check('System tab ends above the buttons', rs.bottom <= rb.top, rs.bottom.toFixed(0) + ' vs ' + rb.top.toFixed(0));
      var cut = sys.find('#shexpSysRows .shexpLabel').filter(function () { return this.scrollWidth > this.clientWidth; }).map(function () { return $(this).text() + ' ' + this.scrollWidth + '/' + this.clientWidth; }).get();
      check('every System label fits its column (none runs into the diamonds)', cut.length === 0, cut.join(', '));
      var past = sys.find('#shexpSysRows .shexpOptions').filter(function () { return this.getBoundingClientRect().right > sys.find('#shexpSysSettings')[0].getBoundingClientRect().right; }).length;
      check('... and every row\'s options end inside the block', past === 0, past);
      memoryUseGone(sys);
      netCompression(sys);
      speedCap(sys);
      // a late entry (registers after the window was built): it appears at the next redraw
      ShExpSettings.register({ key: 'discord_join', label: 'Join through Discord', restart: false, def: 1, tab: 'system', text: 'x',
                                options: [{ value: 1, label: 'Ask me', ram: 0, vram: 0, text: 'a' }, { value: 0, label: 'Off', ram: 0, vram: 0, text: 'b' }] });
      $('#stonehearth_expanded_ui_host_0').prop('checked', true).trigger('change');
      later(100, function () {
         check('a late system entry appears at the next redraw', sys.find('#shexpSysRows .shexpLabel').map(function () { return $(this).text(); }).get().join('/') === 'Discord status/Multiplayer compression/Speed limit by town size/Join through Discord',
               sys.find('#shexpSysRows .shexpLabel').map(function () { return $(this).text(); }).get().join('/'));
         check('no script errors', errors.length === 0, errors.join(' | '));
         $('#systemTab').hide(); $('#graphicsTab').show();
         log(fails ? '\nFAILED: ' + fails : '\nALL OK');
         document.title = fails ? 'FAILED ' + fails : 'ALL OK';
         window.harnessDone = true;
      });
   }

   compileLess(function () {
      realAjax({ url: '/h/ace/settings.html', dataType: 'text' }).done(function (html) {
         $('#stage').html(staticTemplate(html));
         // the Discord entry registers before the settings script (stonehearth_expanded_presence.js: push when register is missing)
         window.ShExpSettings = { entries: [ { key: 'discord_presence', label: 'Discord status', restart: false, def: 1, tab: 'system', text: 'x',
            options: [{ value: 0, label: 'Off', ram: 0, vram: 0, text: 'a' }, { value: 1, label: 'On', ram: 0, vram: 0, text: 'b' },
                      { value: 2, label: 'On, with town name', ram: 0, vram: 0, text: 'c' }] } ] };
         realAjax({ url: '/wt/patches/smod/stonehearth/ui/root/js/app.js', dataType: 'text' }).done(function (app) {
            var a = app.indexOf('    _shexpGfx: function() {'), b = app.indexOf('\n    },\n    // Stonehearth Expanded: our own UI files');
            if (a < 0 || b < 0) { check('find _shexpGfx in app.js', false); return; }
            new Function(app.substring(a + '    _shexpGfx: function() {'.length, b)).call(App);   // registers its reopen
            // the Settings window fixes (_shexpSettingsFixes: getter retry, Display Adapter text, shadows_enabled), with
            // stand-ins for Ember's .observes() and the startup retry
            var fa = app.indexOf('    _shexpSettingsFixes: function() {'), fb = app.indexOf('\n    },\n', fa);
            if (fa < 0 || fb < 0) { check('find _shexpSettingsFixes in app.js', false); return; }
            if (!Function.prototype.observes) { Function.prototype.observes = function () { return this; }; }
            App._shexpWithStartupRetry = function (fn) { fn(); };
            new Function(app.substring(fa + '    _shexpSettingsFixes: function() {'.length, fb)).call(App);
            loadScript('/wt/mods/stonehearth_expanded_settings/ui/stonehearth_expanded_settings.js', function () {
               setTimeout(function () {
                  makeView();
                  stockInit();
                  view.didInsertElement();
                  setTimeout(run, 2500);
               }, 300);
            });
         });
      });
   });
})();

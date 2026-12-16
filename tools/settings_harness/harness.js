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
   // "Lua garbage collector" (1.1): ?gc=1 Generational saved, ?gc=0 Standard saved, without it nothing saved (Standard, the
   // default); ?gcavail=0: the hook's lua dll has no generational collector (Generational greyed out)
   var gcQ = (/[?&]gc=(0|1)/.exec(q) || [])[1], gcSaved = gcQ === undefined ? undefined : gcQ === '1';
   var gcAvail = !/gcavail=0/.test(q), gcRun = gcAvail && gcSaved === true, gcSent = [];
   // "Restore default main menu music" (1.1 item 1, stonehearth_expanded_ace's row on the Sound tab; PATCH 25's switch):
   // ?mm=0 On saved, ?mm=1 Off saved, ?mm=candledark a dev preview word (counts as Off and is kept unless the player
   // changes the row), without it nothing saved (Off, the default)
   var mmQ = (/[?&]mm=(0|1|candledark)/.exec(q) || [])[1], mmSaved = mmQ === undefined ? undefined : (mmQ === 'candledark' ? mmQ : +mmQ), mmCalls = [];
   // "Leftover animals leave" (1.1, stonehearth_expanded_bugfix animal_despawn, a user_settings switch before it had a row):
   // ?ad=1 true saved, ?ad=0 false saved, ?ad=off the word "off" written by hand (the server reads it as off), ?ad=x a
   // word that is no switch value (the server uses the default), without it nothing saved (the default: On, from the
   // real defaults.json, served from this checkout)
   var adQ = (/[?&]ad=(0|1|off|x)/.exec(q) || [])[1];
   var adSaved = adQ === undefined ? undefined : adQ === '1' ? true : adQ === '0' ? false : adQ === 'off' ? 'off' : 'maybe';
   var defaultsAsked = 0;
   // ?hmods=hunter / cy / none: the game's mod list (App._moduleData) holds The Hunter / The Hunter and the user's Hunter
   // Tweaks mod (cy_hunter_changes) / neither; without it the page has no mod list (no note either way). (The "Hunter
   // Tweaks" row, our copy of that mod's hunt timing, was removed 2026-12-06, user; "Leftover animals leave" keeps its
   // note for the mod.)
   var hMods = (/[?&]hmods=(hunter|cy|none)/.exec(q) || [])[1];
   // "Compact command buttons" (1.1 item 16, interface only: compact_commands.js): ?cc=1 true saved, ?cc=0 false saved,
   // ?cc=on / ?cc=off the word written by hand, ?cc=x no switch value (the default), without it nothing saved (the
   // default: On since 2026-12-05 (user), from the real defaults.json; a saved Off still wins); ?ccmod=1: Combat
   // Expansion's unit frame is the game's (the row's note says so). The script's set() (what OK hands the new value to)
   // records here.
   var ccQ = (/[?&]cc=(0|1|on|off|x)/.exec(q) || [])[1];
   var ccSaved = ccQ === undefined ? undefined : ccQ === '1' ? true : ccQ === '0' ? false : ccQ === 'on' || ccQ === 'off' ? ccQ : 'maybe';
   var ccMod = /[?&]ccmod=1/.test(q), ccSent = [];
   window.stonehearthExpandedCompactCommands = { set: function (v) { ccSent.push(v); }, modFrame: function () { return ccMod; } };
   // "Chat sound for new messages" (1.1 item 8, interface only: the patched chat.js shexpChat): ?cs=1 true saved, ?cs=0
   // false saved, ?cs=on / ?cs=off the word written by hand, ?cs=x no switch value (the default), without it nothing
   // saved (the default: On, from the real defaults.json). The chat's set() (what OK hands the new value to) records here.
   var csQ = (/[?&]cs=(0|1|on|off|x)/.exec(q) || [])[1];
   var csSaved = csQ === undefined ? undefined : csQ === '1' ? true : csQ === '0' ? false : csQ === 'on' || csQ === 'off' ? csQ : 'maybe';
   var csSent = [];
   window.stonehearthExpandedChat = { set: function (v) { csSent.push(v); } };
   // "Template grid and folders" (1.0 item 36, interface only: template_layout.js): ?tl=1 true saved, ?tl=0 false saved,
   // ?tl=on / ?tl=off the word written by hand, ?tl=x no switch value (the default), without it nothing saved (the
   // default: On since 2026-12-06, from the real defaults.json); ?tlmod=1: Building Expansion's template list is the
   // game's (the row's note says so). The script's set() (what OK hands the new value to) records here.
   var tlQ = (/[?&]tl=(0|1|on|off|x)/.exec(q) || [])[1];
   var tlSaved = tlQ === undefined ? undefined : tlQ === '1' ? true : tlQ === '0' ? false : tlQ === 'on' || tlQ === 'off' ? tlQ : 'maybe';
   var tlMod = /[?&]tlmod=1/.test(q), tlSent = [];
   window.stonehearthExpandedTemplateLayout = { set: function (v) { tlSent.push(v); }, modLayout: function () { return tlMod; } };
   // The user's Workshop mods (1.0: "Enable Building Expansion (ACE only)", "Enable Combat Expansion (ACE only)",
   // "Enable Pet Expansion (ACE only)", "Enable Improved Follow Camera"; each switched with the game's own mod switches
   // mods.<type>.<name>.enabled): radiant:get_all_mods holds, for each of the four, ?bemod=ws the Workshop copy, on and
   // running; wsoff the Workshop copy, off (not running); dev three copies as on the user's PC (Workshop and Steam upload
   // saved off, the folder copy saved on and running); noace the Workshop copy on, ACE not running (nor the three
   // Expansion mods, which need it; Improved Follow Camera runs); cfg (Building Expansion only, the others as ws) the
   // Workshop copy that the list calls on (as at the start) but whose switch was saved off since (the Mods screen) while
   // it still runs; without it no copy (not subscribed). The Workshop buttons record here.
   var WS_MODS = [
      { name: 'cy_build_expansion', shown: 'Building Expansion', label: '[ACE Required] Enable Building Expansion', id: '3766836432', ace: true, textRe: /edit finished buildings/ },
      { name: 'cy_weapon_expansion', shown: 'Combat Expansion', label: '[ACE Required] Enable Combat Expansion', id: '3735200123', ace: true, textRe: /roles for footmen and knights/ },
      { name: 'cy_pet_expansion', shown: 'Pet Expansion', label: '[ACE Required] Enable Pet Expansion', id: '3730494182', ace: true, textRe: /a Pet Trainer job/ },
      { name: 'cy_followcam', shown: 'Improved Follow Camera', label: 'Enable Improved Follow Camera', id: '3698635161', ace: false, textRe: /a closer follow camera/ }
   ];
   var beQ = (/[?&]bemod=(ws|wsoff|dev|noace|cfg)/.exec(q) || [])[1];
   var modeOf = function (m) { return beQ === 'cfg' && m.name !== 'cy_build_expansion' ? 'ws' : beQ; };
   var beCopy = function (m, type, on) { return { name: m.name, title: m.shown, modType: type, userEnabled: on, status: 0, steamFileId: type === 3 ? m.id : undefined }; };
   var beList = [];
   WS_MODS.forEach(function (m) {
      var mode = modeOf(m);
      if (mode) beList = beList.concat(mode === 'dev' ? [beCopy(m, 3, false), beCopy(m, 4, false), beCopy(m, 2, true)] : [beCopy(m, 3, mode !== 'wsoff')]);
   });
   var runningOf = function (m) { var mode = modeOf(m); return mode === 'ws' || mode === 'dev' || mode === 'cfg' || (mode === 'noace' && !m.ace); };
   var overlayCalls = [], urlCalls = [], allModsAsked = 0;
   // the rows of our Gameplay block, in order, the four Workshop mods last (a page without a Gameplay tab: they end the System block)
   var GP_ROWS = 'Speed limit by town size/Unreachable storage warning/Expanded\'s Ranged Kiting/Ladders to unreachable ingredients/Leftover animals leave/Compact command buttons/' +
                 'Chat sound for new messages/Template grid and folders/' + WS_MODS.map(function (m) { return m.label; }).join('/');
   var cfg = { 'stonehearth_expanded_gfx': { render_scale: 100, fps_limit: 0, particles: 1, ao_quality: 0, anim_mode: animSaved, vsync_managed: vsyncManaged ? 2 : 1 },
               'renderer.enable_vsync': true, 'stonehearth_expanded_options.ui_host': true, 'stonehearth_expanded_options.ui_gpu_raster': false, 'stonehearth_expanded_options.discord_presence': 1,
               'stonehearth_expanded_options.discord_join': 1, 'mods.stonehearth.stonehearth_expanded_memory_mode': 1,
               'mods.stonehearth.stonehearth_expanded_net_compression': netSaved, 'mods.stonehearth_expanded_bugfix.speed_cap': capSaved,
               'mods.stonehearth.stonehearth_expanded_lua_gc': gcSaved, 'mods.stonehearth.stonehearth_expanded_event_menu_music': mmSaved,
               'mods.stonehearth_expanded_bugfix.animal_despawn': adSaved,
               'mods.stonehearth.stonehearth_expanded_compact_commands': ccSaved,
               'mods.stonehearth.stonehearth_expanded_chat_sound': csSaved, 'mods.stonehearth.stonehearth_expanded_template_layout': tlSaved };
   if (beQ === 'dev') WS_MODS.forEach(function (m) {   // (as in the user's user_settings.json 2026-12-06 for Building Expansion)
      cfg['mods.steam_workshop.' + m.name + '.enabled'] = false;
      cfg['mods.steam_uploads.' + m.name + '.enabled'] = false;
      cfg['mods.directory.' + m.name + '.enabled'] = true;
   });
   if (beQ === 'cfg') cfg['mods.steam_workshop.cy_build_expansion.enabled'] = false;
   var sets = [], sent = [], stockApplied = [], observers = [];
   window.radiant = { call: function (name, a, b) {
      var d = $.Deferred();
      if (name === 'radiant:get_config') { var o = {}; o[a] = cfg[a]; d.resolve(o); }
      else if (name === 'stonehearth_expanded_ace:set_menu_music') { mmCalls.push(a); d.resolve({ result: a === 0 ? 'off' : 'on' }); }   // the client call
      else if (name === 'radiant:get_all_mods') {   // the game's list: the base mods, ACE, another mod, the copies of the four Workshop mods
         allModsAsked++;
         d.resolve([{ name: 'stonehearth', modType: 0, userEnabled: true, status: 4 }, { name: 'stonehearth_ace', modType: 3, userEnabled: true, status: 0, steamFileId: '2033017981' },
                    { name: 'cy_firefly_plus', modType: 3, userEnabled: true, status: 0, steamFileId: '1' }].concat(beList));
      }
      else if (name === 'radiant:open_url_external') { urlCalls.push(a); d.resolve({}); }
      else { if (name === 'radiant:set_config') { sets.push([a, b]); cfg[a] = b; } d.resolve({}); }
      return d.promise();
   }, call_obj: function (obj, fn, a) { var d = $.Deferred(); overlayCalls.push([obj, fn, a]); d.resolve({}); return d.promise(); } };
   window.i18n = { t: function (k) { return k; } };
   // App.SettingsView: a class (the page's watcher finds the window as an instance of it, through Ember.View.views and the
   // element's .ember-view, as in the game); reopen collects the layers, makeView stacks them
   function SettingsView() {}
   SettingsView.mixins = [];
   SettingsView.reopen = function (m) { this.mixins.push(m); };
   window.App = { SettingsView: SettingsView, shexpHookActive: true, shexpUiStatus: 'um0r0g-', shexpWindows10: true };
   if (hMods) {   // radiant:get_modules' answer as app.js keeps it (keyed by mod name)
      App._moduleData = { radiant: {}, stonehearth: { default_locale: 'en' } };
      if (hMods !== 'none') App._moduleData.hunter = { default_locale: 'en' };
      if (hMods === 'cy') App._moduleData.cy_hunter_changes = { default_locale: 'en' };
   }
   if (beQ) {   // what runs (the same list): ACE unless noace, each of the four mods where its copy loaded
      App._moduleData = App._moduleData || { radiant: {}, stonehearth: { default_locale: 'en' } };
      if (beQ !== 'noace') App._moduleData.stonehearth_ace = { default_locale: 'en' };
      WS_MODS.forEach(function (m) { if (runningOf(m)) App._moduleData[m.name] = { default_locale: 'en' }; });
   }
   App.constants = { mods: { mod_type: { BASE_MODULE: 0, ZIP_MODULE: 1, DIRECTORY_MODULE: 2, WORKSHOP_MODULE: 3, STEAM_UPLOADS_MODULE: 4 },
                             mod_type_string: ['base', 'zip', 'directory', 'steam_workshop', 'steam_uploads'] } };
   window.Ember = { View: { views: {} } };
   // ?foreign=css|all: another mod's Settings layer, our own stand-in for GitHub issue #5 (the other mod was read only to learn the
   // mechanism; nothing of it is used). css: a stylesheet with !important hides every child of the Graphics tab except
   // the stand-in's own box and the tab's heading; the box is drawn again a moment later; its didInsertElement calls
   // _super, so the layers below run. all: the same, but its didInsertElement does NOT call _super (neither the game's
   // layer, app.js's nor ours runs), and later it draws the System tab again (emptied, its own rows back) and replaces
   // the Sound tab's element. Our blocks must be there once each, shown, with their rows, and a toggle must save.
   // ?js=/h/<file>.js: load that settings script instead of this checkout's (mutation run: the old script must fail).
   var foreign = (/[?&]foreign=(css|all|page)/.exec(q) || [])[1], stockInserted = false;
   // ?foreign=page: another mod's own page over the Graphics tab (pageLayer below). ?lights=N / ?draw=N: the saved number of
   // lights (400 without it: what 1.1.1 allowed, above our 350 now) and draw distance (1000).
   var lightsSaved = parseInt((/[?&]lights=(\d+)/.exec(q) || [])[1] || '400', 10), drawSaved = parseInt((/[?&]draw=(\d+)/.exec(q) || [])[1] || '1000', 10);
   var settingsJs = (/[?&]js=(\/h\/[\w.\-]+\.js)/.exec(q) || [])[1] || '/wt/mods/stonehearth_expanded_settings/ui/stonehearth_expanded_settings.js';
   var realAjax = $.ajax;
   $.ajax = function (o) {
      var url = typeof o === 'string' ? o : o.url, d = $.Deferred();
      if (/stonehearth_expanded_hook\/gfx$/.test(url)) d.resolve('anim=1_a2_l1');   // _l1: the distant detail hooks are in place
      else if (/stonehearth_expanded_hook\/memmode$/.test(url)) { memAsked++; d.reject(); }   // removed: must not be asked
      else if (/stonehearth_expanded_hook\/netcomp$/.test(url)) d.resolve('z' + netRun);   // net_zlib.h reply
      else if (/stonehearth_expanded_hook\/luagc$/.test(url)) d.resolve('g' + (gcAvail ? 1 : 0) + 's' + (gcRun ? 1 : 0));   // lua_gc_mode.h reply
      else if (/stonehearth_expanded_hook\/luagc\/[01]$/.test(url)) {   // the page's new choice: the hook applies it (when it can)
         gcSent.push(url.slice(-1));
         if (gcAvail) gcRun = url.slice(-1) === '1';
         d.resolve('g' + (gcAvail ? 1 : 0) + 's' + (gcRun ? 1 : 0));
      }
      else if (/stonehearth_expanded_hook\/gfx\//.test(url)) { sent.push(url); d.resolve('ok'); }
      else if (/stonehearth_expanded_hook\/ping/.test(url)) d.resolve('ok');
      else if (/\/stonehearth\/stonehearth_expanded\/defaults\.json$/.test(url)) {   // the baked package defaults: the real file
         defaultsAsked++;
         return realAjax({ url: '/wt/mods/stonehearth_expanded_bugfix/defaults.json', dataType: 'json', cache: false });
      }
      else if (/\/stonehearth_expanded\/status/.test(url)) d.resolve({ vram: { game_mb: 2000, ui_mb: 300, total_mb: 12288, budget_mb: 11000, gpu: 'Test GPU' },
                                                        ram: { game_mb: 6000, ui_mb: 400, total_mb: 32768 }, cpu: null });
      else return realAjax.apply(this, arguments);
      return d.promise();
   };
   $.getJSON = function (url) { return $.ajax({ url: url, dataType: 'json' }); };

   // ?gp=first|between|after|none: only the Gameplay tab checks (1.1 item 2): a stand-in Gameplay tab, and ACE's mod
   // accordion built after our block (first), half before (between: appended, made an accordion only after our block),
   // all before (after), or never (none: no ACE).
   var gpMode = (/[?&]gp=(first|between|after|none)/.exec(q) || [])[1];
   var GP_TAB = '<div id="gameplayTab" class="tabPage" style="display:none">' +
                '<div class="setting" id="gpStockRow"><input type="checkbox" id="opt_gpStock"><label for="opt_gpStock">stock gameplay row</label></div>' +
                '<div class="advancedGameplaySettings settingsBorder"><h2 class="advancedGameplayTitle">advanced</h2>' +
                '<div class="setting">stock advanced row</div></div></div>';

   function staticTemplate(html) {
      var t = /<script type="text\/x-handlebars" data-template-name="settings">([\s\S]*?)<\/script>/.exec(html)[1];
      t = t.substring(0, t.indexOf('<div id="gameplayTab"')) + (gpMode ? GP_TAB : '') + t.substring(t.indexOf('<div id=buttons>'));   // drop the loop tabs
      t = t.replace(/\{\{input type="checkbox" id="([^"]+)"[^}]*\}\}/g, '<input type="checkbox" id="$1">');
      var names = { gfx_custom: 'Custom', gfx_minimum: 'Min', gfx_low: 'Low', gfx_medium: 'Medium', gfx_high: 'High', gfx_ultra: 'Ultra' };   // (the game's English: the width of the preset row)
      t = t.replace(/\{\{i18n ([^}]+)\}\}/g, function (all, key) { var last = key.split('.').pop(); return names[last] || last.replace(/_/g, ' '); });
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

   var view, aceView = {};
   function makeView() {
      view = $.extend(Object.create(App.SettingsView.prototype), {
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
                     enable_ssao: $('#opt_enableSsao').is(':checked'), graphics_preset: this.graphicsPreset };
         },
         didInsertElement: function () { stockInserted = true; },
         willDestroyElement: function () {},
         applyConfig: function (p) { stockApplied.push(this.getGraphicsConfig(p)); },
         applySettings: function () { this.applyConfig(true); },
         cancel: function () {}
      });
      // ACE's own preset and slider functions, and the game's preset numbers (stonehearth.json renderer.graphics_presets)
      ['graphics_presets', '_changeGraphicsPreset', '_updateGraphicsRadioButtons', '_updateGraphicsSliders', '_updateGfxTabPage'].forEach(function (k) {
         if (!aceView[k]) { check('ACE\'s settings.js has ' + k, false); }
         view[k] = aceView[k];
      });
      var preset = function (high, lights, shadows, detail, draw, ssao, aa, icons) {
         return { use_high_quality: high, max_lights: lights, max_shadows: shadows, shadow_quality: detail, draw_distance: draw, enable_ssao: ssao, msaa_samples: aa, enable_dynamic_icons: icons };
      };
      view.graphicsPresets = { minimum: preset(false, 1, 0, 0, 500, false, 0, false), low: preset(true, 10, 1, 1, 750, false, 0, true), medium: preset(true, 30, 2, 2, 750, true, 1, true),
                               high: preset(true, 50, 4, 4, 1000, true, 1, true), ultra: preset(true, 250, 16, 4, 1000, true, 1, true) };
      App.SettingsView.mixins.forEach(function (m) {          // Ember reopen: each function wraps the previous one (_super)
         $.each(m, function (k, fn) {
            if (typeof fn !== 'function') { view[k] = fn; return; }
            var sup = view[k] || function () {};
            view[k] = function () { var prev = this._super; this._super = sup; try { return fn.apply(this, arguments); } finally { this._super = prev; } };
         });
      });
      $('#stage').addClass('ember-view');   // (the view's element: #settings is the first element of its template)
      Ember.View.views.stage = view;
   }
   function stockInit() {   // what ACE's settings.js does when the window opens (values arrive a moment later)
      $('#opt_enableVsync').prop('checked', true);
      var P = view.graphics_presets, click = function (sel, preset) { $(sel).on('click', function () { view._changeGraphicsPreset(preset); }); };
      click('#opt_useCustomGraphics', P.CUSTOM); click('#opt_useMinimumGraphics', P.MINIMUM); click('#opt_useLowGraphics', P.LOW); click('#opt_useMediumGraphics', P.MEDIUM);
      click('#opt_useHighGraphics', P.HIGH); click('#opt_useUltraGraphics', P.ULTRA); click('#opt_disableDeferredRenderer, #opt_enableSsao, #opt_enableAntiAliasing', P.CUSTOM);
      $('#useRecommendedGraphicsButton').on('click', function (e) { e.preventDefault(); view._updateGraphicsRadioButtons(P.HIGH); view._changeGraphicsPreset(P.HIGH); });
      setTimeout(function () {                                 // the saved config arrives (Ember binding -> box, observer)
         var o = gfxOptions(lightsSaved, drawSaved, 18, 3);
         view.oldConfig = {};
         $.each(o, function (k, v) { view.oldConfig[k] = v.value; });
         $('#opt_enableSsao').prop('checked', ssaoSaved);
         $('#opt_enableAntiAliasing').prop('checked', true);
         view._updateGfxTabPage(o);
      }, 150);
   }
   function gfxOptions(lights, draw, shadows, detail) {   // radiant:get_config_options' answer
      var o = {}, v = function (k, value) { o[k] = { value: value, allowed: true }; };
      v('enable_shadows', detail > 0); v('shadow_quality', detail); v('max_lights', lights); v('max_shadows', shadows); v('enable_vsync', true); v('fullscreen', false);
      v('msaa_samples', 1); v('draw_distance', draw); v('enable_ssao', ssaoSaved); v('enable_dynamic_icons', true); v('use_high_quality', true);
      v('recommended_graphics_preset', 3); v('graphics_preset', -1);
      return o;
   }
   // ---- the presets and the longer sliders (1.1.2, user 2026-12-15) ----
   var radioText = function (name) { var r = $('input[name="' + name + '"]:checked'); return r.length === 1 ? $('label[for="' + r.attr('id') + '"]').text() : r.length + ' checked'; };
   var gfxState = function () {
      var c = view.getGraphicsConfig(false), p = view._shexpGfxValues().pending;
      return [c.shadow_quality, c.max_lights, c.max_shadows, c.draw_distance, c.msaa_samples, +c.enable_ssao, +c.use_high_quality,
              p.particles, p.ao_quality, p.lod0, p.render_scale].join('/');
   };
   var TOP_STATE = '5/350/25/2500/1/1/1/0/2/1/100';
   function slidersPart() {
      log('--- the longer sliders');
      [['maxLights', 350, lightsSaved], ['maxShadows', 25, 18], ['drawDist', 2500, drawSaved]].forEach(function (x) {
         var s = $('#' + x[0] + 'Slider'), want = Math.min(x[1], x[2]);
         check(x[0] + ': up to ' + x[1] + ', the saved ' + x[2] + ' shown as ' + want, s.slider('option', 'max') === x[1] && s.slider('value') === want &&
               $('#' + x[0] + 'Description').text() === String(want), 'max ' + s.slider('option', 'max') + ', value ' + s.slider('value') + ', text ' + $('#' + x[0] + 'Description').text());
         s.slider('value', x[1]);
         check('... and it goes to ' + x[1], s.slider('value') === x[1]);
         s.slider('value', want);
      });
      check('nothing counts as changed (Cancel does not ask)', view.oldConfig.max_lights === Math.min(350, lightsSaved) && view.oldConfig.max_lights === view.getGraphicsConfig(false).max_lights &&
            view.oldConfig.draw_distance === view.getGraphicsConfig(false).draw_distance && view.oldConfig.max_shadows === view.getGraphicsConfig(false).max_shadows, JSON.stringify(view.oldConfig));
   }
   function presetsPart(done) {
      log('--- presets');
      var order = $('input[name="graphicsPreset"]').map(function () { return $('label[for="' + this.id + '"]').text(); }).get();
      check('"Expanded" is the last preset, after Ultra', order.length === 7 && order[6] === 'Expanded' && /ultra/i.test(order[5]), order.join(' / '));
      var tops = $('input[name="graphicsPreset"]').map(function () { return Math.round($('label[for="' + this.id + '"]')[0].getBoundingClientRect().top); }).get();
      check('all seven in one row', tops.every(function (t) { return t === tops[0]; }), tops.join(' '));
      var box = $('.graphicsPresetSettings')[0].getBoundingClientRect(), end = $('label[for="shexpOpt_presetExpanded"]')[0].getBoundingClientRect().right;
      check('... inside the box', end <= box.right + 1, end.toFixed(0) + ' of ' + box.right.toFixed(0));
      var steps = [
         ['Min', function () { $('#opt_useMinimumGraphics')[0].click(); }, function () { return partText() === 'Minimal' && view.graphicsPreset === 0; }],
         ['Medium', function () { $('#opt_useMediumGraphics')[0].click(); }, function () { return partText() === 'Reduced' && view.graphicsPreset === 2; }],
         ['Low', function () { $('#opt_useLowGraphics')[0].click(); }, function () { return partText() === 'Minimal' && view.graphicsPreset === 1; }],
         ['High', function () { $('#opt_useHighGraphics')[0].click(); }, function () { return partText() === 'Full' && view.graphicsPreset === 3 && /high/i.test(radioText('graphicsPreset')); }],
         ['"Use recommended" (High)', function () { $('#opt_useLowGraphics')[0].click(); $('#useRecommendedGraphicsButton')[0].click(); }, function () { return partText() === 'Full' && view.graphicsPreset === 3; }],
         ['Particles by hand -> Custom', function () { clickLabel('particles', 'Reduced'); }, function () { return partText() === 'Reduced' && view.graphicsPreset === -1 && /custom/i.test(radioText('graphicsPreset')); }],
         ['Ultra', function () { $('#opt_useUltraGraphics')[0].click(); }, function () { return partText() === 'Full' && view.graphicsPreset === 4; }],
         ['(our rows before: AO Game default, render scale 75 %)', function () { clickLabel('ao_quality', 'Game default'); $('#shexpSlider_render_scale').slider('value', 3); },
            function () { var p = view._shexpGfxValues().pending; return p.render_scale === 75 && p.ao_quality === 0 && p.lod0 === 0; }],
         ['Expanded: everything at its highest', function () { $('label[for="shexpOpt_presetExpanded"]')[0].click(); }, function () { return gfxState() === TOP_STATE && radioText('graphicsPreset') === 'Expanded'; }],
         ['a slider moved -> Custom', function () { $('#maxLightsSlider').slider('value', 349); view._changeGraphicsPreset(-1); }, function () { return /custom/i.test(radioText('graphicsPreset')); }],
         ['... moved back -> Expanded', function () { $('#maxLightsSlider').slider('value', 350); view._changeGraphicsPreset(-1); }, function () { return radioText('graphicsPreset') === 'Expanded'; }],
         ['distant detail off -> Custom', function () { clickLabel('lod0', 'Game default'); }, function () { return /custom/i.test(radioText('graphicsPreset')); }],
         ['... Full again -> Expanded', function () { clickLabel('lod0', 'Full'); }, function () { return radioText('graphicsPreset') === 'Expanded'; }],
         ['Custom clicked stays Custom, values kept', function () { $('#opt_useCustomGraphics')[0].click(); }, function () { return /custom/i.test(radioText('graphicsPreset')) && gfxState() === TOP_STATE; }],
         ['Expanded again', function () { $('label[for="shexpOpt_presetExpanded"]')[0].click(); }, function () { return gfxState() === TOP_STATE && radioText('graphicsPreset') === 'Expanded'; }],
         ['OK saves it', function () { sets.length = 0; sent.length = 0; view.applySettings(); }, function () {
            var st = stockApplied[stockApplied.length - 1], url = sent[sent.length - 1] || '';
            return st.max_lights === 350 && st.max_shadows === 25 && st.draw_distance === 2500 && st.shadow_quality === 5 && st.graphics_preset === -1 && /\/s100_f\d+_v-?\d_p0_a2_m\d_l1$/.test(url) &&
                   radioText('graphicsPreset') === 'Expanded';
         }],
         ['Low after Expanded: AO, distant detail and render scale go back too', function () { $('#opt_useLowGraphics')[0].click(); }, function () {
            var p = view._shexpGfxValues().pending; return partText() === 'Minimal' && p.ao_quality === 0 && p.lod0 === 0 && /low/i.test(radioText('graphicsPreset')) && $('#maxLightsSlider').slider('value') === 10;
         }],
         ['(back: AO Enhanced)', function () { clickLabel('ao_quality', 'Enhanced'); $('#shexpSlider_render_scale').slider('value', 0); }, function () { return view._shexpGfxValues().pending.ao_quality === 2; }]
      ];
      runSteps(steps, done);
   }
   function partText() { return $('#shexpRow_particles input:checked').next('label').text(); }
   function runSteps(steps, done) {
      var i = 0, next = function () {
         if (i >= steps.length) { done(); return; }
         var s = steps[i++];
         s[1]();
         later(140, function () { check(s[0], s[2](), gfxState() + ', ' + partText() + ', preset ' + radioText('graphicsPreset') + ' (' + view.graphicsPreset + ')'); next(); });
      };
      next();
   }

   // ?foreign=page: another mod draws its own page over the Graphics tab (our own stand-in, written from what such a page does,
   // nothing of it is used): the game's controls are hidden by a stylesheet and keep the values; the page has its own
   // preset row (ids ending in GfxPreset), lamp steps (GfxLights: a saved number between the steps is moved to the nearest one
   // when the page is made) and switches that leave something out of the picture; it draws its values again every 250 ms
   // and after each choice, and knows nothing of ours.
   var PAGE_STEPS = [10, 50, 100, 250];
   function drawPage(v) {
      var $tab = $('#graphicsTab'), lights = $('#maxLightsSlider'), now = lights.slider('value');
      if (!$('#hxPageCss').length) $('<style id="hxPageCss"></style>').text('#graphicsTab.hxPageOn > *:not(#hxGfx):not(h2) { display: none !important; }').appendTo('head');
      $tab.find('#hxGfx').remove();
      if (PAGE_STEPS.indexOf(now) < 0) {
         var near = PAGE_STEPS.slice().sort(function (a, b) { return Math.abs(a - now) - Math.abs(b - now); })[0];
         lights.slider('value', near); pageRounded++;
         if (v.oldConfig) v.oldConfig.max_lights = near;
      }
      var buttons = function (id, list) {
         return '<div class="setting">' + id + ' <span id="' + id + '">' + list.map(function (x) {
            return '<span class="opt" data-v="' + x + '"><input type="radio" name="' + id + '" id="' + id + '_' + x + '" value="' + x + '"><label for="' + id + '_' + x + '">' + x + '</label></span>';
         }).join('') + '</span></div>';
      };
      var $page = $('<div id="hxGfx">' + buttons('hxGfxPreset', ['best', 'perf', 'custom']) + buttons('hxGfxLights', PAGE_STEPS) +
                    '<input type="checkbox" id="hxGfxNoFog"><label for="hxGfxNoFog">no fog</label><input type="checkbox" id="hxGfxSkip"><label for="hxGfxSkip">skip</label>' +
                    '<div id="hxGfxOut"></div></div>');
      var asked = false, show = function () {
         var c = v.getGraphicsConfig(false), less = $('#hxGfxNoFog').is(':checked') || $('#hxGfxSkip').is(':checked'), preset = 'custom';
         if (!asked && c.max_lights === 100 && c.draw_distance === 1000 && c.enable_ssao && !less) preset = 'best';
         if (!asked && c.max_lights === 50 && c.draw_distance === 500 && !c.enable_ssao && less) preset = 'perf';
         $('#hxGfxPreset input').each(function () { this.checked = this.value === preset; });
         $('#hxGfxLights input').each(function () { this.checked = PAGE_STEPS.indexOf(c.max_lights) >= 0 && this.value === String(c.max_lights); });
         $('#hxGfxOut').text(c.max_lights + ' lamps, ' + c.draw_distance);
      };
      $page.on('change', '#hxGfxPreset input', function () {
         asked = this.value === 'custom';
         var p = { best: [100, 1000, true, false], perf: [50, 500, false, true] }[this.value];
         if (p) {
            lights.slider('value', p[0]); $('#drawDistSlider').slider('value', p[1]); $('#opt_enableSsao').prop('checked', p[2]).trigger('change');
            $('#hxGfxNoFog, #hxGfxSkip').prop('checked', p[3]);
         }
         v._changeGraphicsPreset(-1); show();
      });
      $page.on('change', '#hxGfxLights input', function () { lights.slider('value', parseInt(this.value, 10)); v._changeGraphicsPreset(-1); show(); });
      $page.on('change', '#hxGfxNoFog, #hxGfxSkip', show);
      $tab.append($page).addClass('hxPageOn');
      clearInterval(pageTimer); pageTimer = setInterval(show, 250);
      show();
   }
   var pageRounded = 0, pageTimer = null;
   function pageLayer() {
      App.SettingsView.reopen({ _updateGfxTabPage: function () { var r = this._super.apply(this, arguments); drawPage(this); return r; } });
   }
   function pageRun() {
      log('--- another mod\'s page over the Graphics tab (our stand-in, ?foreign=page)');
      $('#systemTab, #soundTab').hide(); $('#graphicsTab').show();
      var text = function (row) { return $('#' + row + ' label').map(function () { return $(this).text(); }).get().join('/'); };
      var on = function (row) { return $('#' + row + ' input:checked').map(function () { return $('label[for="' + this.id + '"]').text(); }).get().join('+') || '-'; };
      var pick = function (row, label) { $('#' + row + ' label').filter(function () { return $(this).text() === label; })[0].click(); };
      check('the game\'s own preset row is hidden, the page shown', !$('.graphicsPresetSettings').is(':visible') && $('#hxGfx').is(':visible'));
      check('"Expanded" is in the page\'s presets, before Custom', text('hxGfxPreset') === 'best/perf/Expanded/custom', text('hxGfxPreset'));
      check('350 is in its lamp steps', text('hxGfxLights') === '10/50/100/250/350', text('hxGfxLights'));
      ['shexpGfxHeader', 'shexpGfx', 'shexpGfxSettings'].forEach(function (id) { check('our block #' + id + ' is shown', $('#' + id).is(':visible')); });
      // (up to the game's 250 the page rounds the saved number itself, and that stays; above it, it never saw the number)
      var want = lightsSaved > 250 ? Math.min(350, lightsSaved) : PAGE_STEPS.slice().sort(function (a, b) { return Math.abs(a - lightsSaved) - Math.abs(b - lightsSaved); })[0];
      var step = PAGE_STEPS.concat(350).indexOf(want) >= 0;
      check('the saved ' + lightsSaved + ' lights: ' + want + ', its step is on', $('#maxLightsSlider').slider('value') === want && view.oldConfig.max_lights === want && (!step || on('hxGfxLights') === String(want)),
            $('#maxLightsSlider').slider('value') + ', old ' + view.oldConfig.max_lights + ', on ' + on('hxGfxLights') + ', rounded ' + pageRounded);
      var more = function () { return on('hxGfxPreset') + ' | ' + on('hxGfxLights') + ' | ' + gfxState(); };
      var steps = [
         ['(its switches on)', function () { $('label[for="hxGfxNoFog"]')[0].click(); $('label[for="hxGfxSkip"]')[0].click(); }, function () { return $('#hxGfxNoFog').is(':checked') && $('#hxGfxSkip').is(':checked'); }],
         ['Expanded picked: everything at its highest, its switches off', function () { pick('hxGfxPreset', 'Expanded'); },
            function () { return gfxState() === TOP_STATE && on('hxGfxPreset') === 'Expanded' && on('hxGfxLights') === '350' && !$('#hxGfxNoFog').is(':checked') && !$('#hxGfxSkip').is(':checked'); }],
         ['100 lamps -> custom', function () { pick('hxGfxLights', '100'); }, function () { return on('hxGfxPreset') === 'custom' && on('hxGfxLights') === '100' && $('#maxLightsSlider').slider('value') === 100; }],
         ['350 lamps -> Expanded again', function () { pick('hxGfxLights', '350'); }, function () { return on('hxGfxPreset') === 'Expanded' && on('hxGfxLights') === '350'; }],
         ['one of its switches on -> not Expanded', function () { $('label[for="hxGfxNoFog"]')[0].click(); }, function () { return on('hxGfxPreset') === 'custom'; }],
         ['... off -> Expanded', function () { $('label[for="hxGfxNoFog"]')[0].click(); }, function () { return on('hxGfxPreset') === 'Expanded'; }],
         ['our Particles row changed -> not Expanded', function () { clickLabel('particles', 'Reduced'); }, function () { return on('hxGfxPreset') === 'custom'; }],
         ['... Full -> Expanded', function () { clickLabel('particles', 'Full'); }, function () { return on('hxGfxPreset') === 'Expanded'; }],
         ['its Performance: particles Minimal, our other rows back', function () { pick('hxGfxPreset', 'perf'); },
            function () { var p = view._shexpGfxValues().pending; return on('hxGfxPreset') === 'perf' && partText() === 'Minimal' && p.lod0 === 0 && p.ao_quality === 0 && on('hxGfxLights') === '50'; }],
         ['its Best look: particles Full', function () { pick('hxGfxPreset', 'best'); }, function () { return on('hxGfxPreset') === 'best' && partText() === 'Full' && on('hxGfxLights') === '100'; }],
         ['(Expanded)', function () { pick('hxGfxPreset', 'Expanded'); }, function () { return on('hxGfxPreset') === 'Expanded'; }],
         ['... then Custom clicked: stays custom', function () { pick('hxGfxPreset', 'custom'); }, function () { return on('hxGfxPreset') === 'custom' && gfxState() === TOP_STATE; }],
         ['the page drawn again: our two buttons once, right state', function () { pick('hxGfxPreset', 'Expanded'); view._updateGfxTabPage(gfxOptions(350, 2500, 25, 5)); },
            function () { return text('hxGfxPreset') === 'best/perf/Expanded/custom' && text('hxGfxLights') === '10/50/100/250/350' && $('#maxLightsSlider').slider('value') === 350 && on('hxGfxLights') === '350' && on('hxGfxPreset') === 'Expanded'; }],
         ['OK saves 350 / 25 / 2500', function () { view.applySettings(); }, function () { var st = stockApplied[stockApplied.length - 1]; return st.max_lights === 350 && st.max_shadows === 25 && st.draw_distance === 2500; }]
      ].map(function (s) { return [s[0], s[1], function () { var ok = s[2](); if (!ok) log('      ' + more()); return ok; }]; });
      runSteps(steps, gpDone);
   }
   function ambientChecked() { var r = $('input[name="shexpOpt_ao_quality"]:checked'); return r.length ? $('label[for="' + r.attr('id') + '"]').text() : '(none)'; }
   function clickLabel(rowKey, text) { $('#shexpRow_' + rowKey + ' label').filter(function () { return $(this).text() === text; }).toArray().forEach(function (l) { l.click(); }); }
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
      // distant detail (RC 3): two radios, Game default checked (nothing saved), its own note (a look change)
      check('Distant detail: Game default / Full, Game default checked, look note',
            $('#shexpRow_lod0 label').map(function () { return $(this).text(); }).get().join('/') === 'Game default/Full' &&
            $('#shexpRow_lod0 input:checked').next('label').text() === 'Game default' &&
            /changes the look far away/.test($('#shexpRow_lod0 .shexpSpeedNote').text()),
            $('#shexpRow_lod0 label').map(function () { return $(this).text(); }).get().join('/') + ' | ' + $('#shexpRow_lod0 .shexpSpeedNote').text());
      // 1.1.2 draws the sun shadows as the game does: the row of the development builds is gone
      check('no "Sun shadows" setting', $('#shexpRow_shadow_skip').length === 0);
      var animLabel = $('#shexpRow_anim_mode input:checked').next('label').text();
      check('Animation starts as ' + (animSaved === undefined ? 'the default, CPU multi-threaded (nothing saved)' : 'saved (' + animSaved + ')'),
            animLabel === (animWant === 1 ? 'CPU multi-threaded' : 'CPU (game default)'), animLabel);
      var syncs = sent.filter(function (u) { return /\/sync_/.test(u); });
      check('startup sync sends the hook m' + animWant + ' / l0 (distant detail: nothing saved)', syncs.length > 0 && /_m(\d)_l0$/.test(syncs[syncs.length - 1]) &&
            /_m(\d)_l0$/.exec(syncs[syncs.length - 1])[1] === String(animWant), syncs[syncs.length - 1]);
      check('AO starts as the save says', ambientChecked() === (ssaoSaved ? 'Game default' : 'Off'), ambientChecked());
      slidersPart();
      log('--- ambient occlusion = the game\'s box');
      clickLabel('ao_quality', 'Off');
      later(120, function () {
         check('Off: the game\'s box unticked, getGraphicsConfig().enable_ssao false', !$('#opt_enableSsao').is(':checked') && view.getGraphicsConfig(false).enable_ssao === false);
         clickLabel('ao_quality', 'Enhanced');
         later(120, function () {
            check('Enhanced: box ticked, ao_quality 2', $('#opt_enableSsao').is(':checked') && gfxValues().pending.ao_quality === 2 && ambientChecked() === 'Enhanced');
            $('#opt_useMinimumGraphics')[0].click();
            later(120, function () {
               check('preset turning the box off -> Off shown', ambientChecked() === 'Off', ambientChecked());
               check('... Enhanced remembered while off', gfxValues().pending.ao_quality === 2);
               $('#opt_useUltraGraphics')[0].click();
               later(120, function () {
                  check('preset turning it on -> Enhanced again', ambientChecked() === 'Enhanced', ambientChecked());
                  $('#opt_useMinimumGraphics')[0].click();
                  later(80, function () {
                     $('#useRecommendedGraphicsButton')[0].click();
                     later(120, function () {
                        check('"Use recommended" (box on) -> Enhanced', ambientChecked() === 'Enhanced', ambientChecked());
                        view.set('context.enable_ssao', false); $('#opt_enableSsao').prop('checked', false); view.set('context.enable_ssao', false);
                        later(120, function () {
                           check('Ember value change (observer) -> Off', ambientChecked() === 'Off', ambientChecked());
                           $('#opt_enableSsao').prop('checked', true);
                           $('#opt_disableDeferredRenderer').prop('checked', true).click().prop('checked', true);
                           later(120, function () {
                              var dis = $('#shexpRow_ao_quality input').toArray().every(function (i) { return i.disabled; });
                              check('fallback renderer on: AO greyed out with the note, choice kept', dis && ambientChecked() === 'Enhanced' &&
                                    $('#shexpRow_ao_quality .sliderDescription').not('.shexpSpeedNote').is(':visible'));
                              $('#opt_disableDeferredRenderer').prop('checked', false).click().prop('checked', false);
                              later(120, function () {
                                 check('fallback off again: AO usable', $('#shexpRow_ao_quality input').toArray().every(function (i) { return !i.disabled; }));
                                 presetsPart(part2);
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
      clickLabel('lod0', 'Full');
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
         check('OK sends the hook p2 / a2 / m' + animPick + ' / l1', sent.length && new RegExp('_p2_a2_m' + animPick + '_l1$').test(sent[sent.length - 1]), sent[sent.length - 1]);
         check('OK saves distant detail Full (stonehearth_expanded_gfx.lod0 = 1)', saved['stonehearth_expanded_gfx.lod0'] === 1, JSON.stringify(saved));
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
      check('the hint says what it buys', row().find('.shexpNote').text() === 'Enhanced helps the host keep up with more players.', row().find('.shexpNote').text());
      var tips = [row().find('.shexpLabel'), row().find('label').eq(0), row().find('label').eq(1)].map(function ($e) { return $e.attr('title') || ''; });
      check('the tooltips (row: both options, no restart; Enhanced; Standard)',
            /3x less CPU per player/.test(tips[0]) && /Base game/.test(tips[0]) && !/restart/.test(tips[0]) &&
            /^Multiplayer compression: Enhanced: About 3x less CPU per player/.test(tips[1]) && /1\.5 % more data/.test(tips[1]) &&
            /^Multiplayer compression: Standard: Base game/.test(tips[2]), tips.join(' || '));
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
   function luaGcRow(sys) {
      log('--- Lua garbage collector (System tab)' + (gcAvail ? '' : ': lua dll WITHOUT the generational collector'));
      var KEY = 'mods.stonehearth.stonehearth_expanded_lua_gc';
      var row = function () { return sys.find('#shexpSysRows .shexpSetting').filter(function () { return $(this).find('.shexpLabel').text() === 'Lua garbage collector'; }); };
      var labels = row().find('label').map(function () { return $(this).text(); }).get().join('/');
      var checked = function () { var r = row().find('input:checked'); return r.length ? r.next('label').text() : '(none)'; };
      var note = function () { return sys.find('.shexpRestartNote').is(':visible'); };
      var saveNow = function () { sets.length = 0; view.applySettings(); var s = {}; sets.forEach(function (x) { s[x[0]] = x[1]; }); return s; };
      check('row right after "Multiplayer compression": Standard / Generational', row().length === 1 && labels === 'Standard/Generational' &&
            row().prev().find('.shexpLabel').text() === 'Multiplayer compression', labels);
      check('the hint states the memory cost and who it is for', /1\.5 to 2 GB more RAM/.test(row().find('.shexpNote').text()) &&
            /16 GB or more/.test(row().find('.shexpNote').text()), row().find('.shexpNote').text());
      var tips = [row().find('.shexpLabel'), row().find('label').eq(0), row().find('label').eq(1)].map(function ($e) { return $e.attr('title') || ''; });
      check('the tooltips (row: host, no restart; Standard; Generational: memory + 16 GB)',
            /host decides/.test(tips[0]) && !/restart/.test(tips[0]) &&
            /^Lua garbage collector: Standard: Base game/.test(tips[1]) &&
            /1\.5 to 2 GB more RAM/.test(tips[2]), tips.join(' || '));
      if (!gcAvail) {
         check('Generational greyed out, with the reason', row().find('input').eq(1).prop('disabled') && /needs the Lua library of Stonehearth Expanded/.test(row().find('.shexpCost').text()),
               row().find('.shexpCost').text());
         check('shows Standard (what runs)' + (gcSaved ? ', also with Generational saved' : ''), checked() === 'Standard', checked());
         var s0 = saveNow();
         check('OK writes nothing for it and sends nothing', !s0.hasOwnProperty(KEY) && gcSent.length === 0, JSON.stringify(s0) + ' sent ' + gcSent.join(','));
         return;
      }
      var want = gcSaved === true ? 'Generational' : 'Standard';
      check('starts as saved (' + (gcSaved === undefined ? 'nothing saved: Standard, the default' : want) + ')', checked() === want, checked());
      check('no restart note', !note());
      var other = want === 'Standard' ? 1 : 0;
      row().find('input').eq(other).prop('checked', true).trigger('change');
      check((other ? 'Generational' : 'Standard') + ' picked: still no restart note (applies at once)', !note());
      var s = saveNow();
      check('OK saves ' + KEY + ' = ' + (other === 1) + ' and tells the hook (.../luagc/' + other + ')', s[KEY] === (other === 1) && gcSent.join(',') === String(other),
            JSON.stringify(s) + ' sent ' + gcSent.join(','));
      row().find('input').eq(1 - other).prop('checked', true).trigger('change');
      s = saveNow();
      check('back to ' + want + ': OK saves ' + (want === 'Generational') + ', the hook told again, nothing pending',
            s[KEY] === (want === 'Generational') && gcSent.join(',') === other + ',' + (1 - other) && !note(), JSON.stringify(s) + ' sent ' + gcSent.join(','));
   }
   function speedCap(sys) {
      log('--- Speed limit by town size (System tab)');
      var KEY = 'mods.stonehearth_expanded_bugfix.speed_cap';
      var row = function () { return sys.find('#shexpSysRows .shexpSetting').filter(function () { return $(this).find('.shexpLabel').text() === 'Speed limit by town size'; }); };
      var labels = row().find('label').map(function () { return $(this).text(); }).get().join('/');
      var checked = function () { var r = row().find('input:checked'); return r.length ? r.next('label').text() : '(none)'; };
      var note = function () { return sys.find('.shexpRestartNote').is(':visible'); };
      var saveNow = function () { sets.length = 0; view.applySettings(); var s = {}; sets.forEach(function (x) { s[x[0]] = x[1]; }); return s; };
      check('row right after "Lua garbage collector": On / Off', row().length === 1 && labels === 'On/Off' &&
            row().prev().find('.shexpLabel').text() === 'Lua garbage collector', labels);
      check('the hint warns against turning it off in large towns', /^Off is not recommended for large towns: /.test(row().find('.shexpNote').text()),
            row().find('.shexpNote').text());
      var tips = [row().find('.shexpLabel'), row().find('label').eq(0), row().find('label').eq(1)].map(function ($e) { return $e.attr('title') || ''; });
      check('the tooltips (row: limits, host; On; Off) and no restart',
            /Above 80 hearthlings no 4x, above 100 only 1x/.test(tips[0]) && /host decides/.test(tips[0]) &&
            !/restart/.test(tips[0]) && /^Speed limit by town size: On: Recommended/.test(tips[1]) &&
            /^Speed limit by town size: Off: Every speed, any town size/.test(tips[2]), tips.join(' || '));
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
   function animalDespawnRow(sys) {
      log('--- Leftover animals leave (Gameplay entries; System block on a page without a Gameplay tab)');
      var KEY = 'mods.stonehearth_expanded_bugfix.animal_despawn';
      var row = function () { return sys.find('#shexpSysRows .shexpSetting').filter(function () { return $(this).find('.shexpLabel').text() === 'Leftover animals leave'; }); };
      var labels = row().find('label').map(function () { return $(this).text(); }).get().join('/');
      var checked = function () { var r = row().find('input:checked'); return r.length ? r.next('label').text() : '(none)'; };
      var note = function () { return sys.find('.shexpRestartNote').is(':visible'); };
      var saveNow = function () { sets.length = 0; view.applySettings(); var s = {}; sets.forEach(function (x) { s[x[0]] = x[1]; }); return s; };
      check('row right after "Ladders to unreachable ingredients": On / Off', row().length === 1 && labels === 'On/Off' &&
            row().prev().find('.shexpLabel').text() === 'Ladders to unreachable ingredients', labels);
      check('the package default was read from defaults.json', defaultsAsked >= 1, defaultsAsked);
      var tips = [row().find('.shexpLabel'), row().find('label').eq(0), row().find('label').eq(1)].map(function ($e) { return $e.attr('title') || ''; });
      check('the tooltips (row: hunt animals incl. The Hunter\'s / trap critters, who stays, host; On: like Hunter Tweaks; Off) and no restart',
            /Unhunted animals and freed trap critters leave after a day/.test(tips[0]) &&
            /Pets and pasture animals stay/.test(tips[0]) && !/[Nn]eeds a game restart/.test(tips[0]) &&
            /^Leftover animals leave: On: Recommended\. Also old ones when a save loads/.test(tips[1]) &&
            /Re-tamed pets no longer vanish/.test(tips[1]) && /^Leftover animals leave: Off: Base game: they stay for good/.test(tips[2]), tips.join(' || '));
      var adNote = row().find('.shexpNote').text();
      check(hMods === 'cy' ? 'Hunter Tweaks installed: the row says it tags The Hunter\'s hunt animals itself, this setting the rest' : 'no note without Hunter Tweaks',
            hMods === 'cy' ? adNote === 'Hunter Tweaks is installed and tags The Hunter\'s hunt animals itself. This setting covers the rest.' : adNote === '', adNote);
      // shown the way the server reads it: true / nothing / a junk word = On (the default), false / "off" = Off
      var want = adSaved === false || adSaved === 'off' ? 'Off' : 'On';
      check('starts as the server reads it (' + (adSaved === undefined ? 'nothing saved: On, the default' : JSON.stringify(adSaved) + ' -> ' + want) + ')', checked() === want, checked());
      check('no restart note', !note());
      var s = saveNow();
      check('OK without a change: nothing saved (a hand-written value stays as it is)', !s.hasOwnProperty(KEY), JSON.stringify(s));
      var other = want === 'On' ? 1 : 0;
      row().find('input').eq(other).prop('checked', true).trigger('change');
      check((other ? 'Off' : 'On') + ' picked: still no restart note (applies at once)', !note());
      s = saveNow();
      check('OK saves ' + KEY + ' = ' + (other ? 'false' : 'true') + ' (the guard\'s own switch, a boolean)', s[KEY] === !other, JSON.stringify(s));
      row().find('input').eq(1 - other).prop('checked', true).trigger('change');
      s = saveNow();
      check('back to ' + want + ': OK saves ' + (want === 'On'), s[KEY] === (want === 'On') && !note(), JSON.stringify(s));
   }
   function compactCommandsRow(sys) {
      log('--- Compact command buttons (Gameplay entries; System block on a page without a Gameplay tab)');
      var KEY = 'mods.stonehearth.stonehearth_expanded_compact_commands';
      var row = function () { return sys.find('#shexpSysRows .shexpSetting').filter(function () { return $(this).find('.shexpLabel').text() === 'Compact command buttons'; }); };
      var labels = row().find('label').map(function () { return $(this).text(); }).get().join('/');
      var checked = function () { var r = row().find('input:checked'); return r.length ? r.next('label').text() : '(none)'; };
      var note = function () { return sys.find('.shexpRestartNote').is(':visible'); };
      var saveNow = function () { sets.length = 0; ccSent.length = 0; view.applySettings(); var s = {}; sets.forEach(function (x) { s[x[0]] = x[1]; }); return s; };
      check('row right after "Leftover animals leave": On / Off', row().length === 1 && labels === 'On/Off' &&
            row().prev().find('.shexpLabel').text() === 'Leftover animals leave', labels);
      var tips = [row().find('.shexpLabel'), row().find('label').eq(0), row().find('label').eq(1)].map(function ($e) { return $e.attr('title') || ''; });
      check('the tooltips (row: hearthlings, more than 4 buttons, rows, this PC; On: every hearthling; Off) and no restart',
            /Smaller command buttons in rows when there are more than 4/.test(tips[0]) && /This PC only/.test(tips[0]) &&
            !/restart/.test(tips[0]) && !/[Cc]ombat units/.test(tips[0]) && /^Compact command buttons: On: All buttons fit/.test(tips[1]) &&
            /Combat Expansion layout/.test(tips[1]) &&
            /^Compact command buttons: Off: Base game: one row of big buttons/.test(tips[2]), tips.join(' || '));
      var noteText = row().find('.shexpNote').text();
      check(ccMod ? 'Combat Expansion\'s frame: the row says it draws combat units itself and this setting covers the other hearthlings' : 'no note without Combat Expansion',
            ccMod ? /Combat Expansion already does this for combat units\. This setting covers your other hearthlings/.test(noteText) : noteText === '', noteText);
      // shown the way the script reads it: false / "off" = Off (a saved Off wins over the default), true / "on" /
      // nothing / a junk word = On (the default since 2026-12-05, defaults.json)
      var want = ccSaved === false || ccSaved === 'off' ? 'Off' : 'On';
      check('starts as the script reads it (' + (ccSaved === undefined ? 'nothing saved: On, the default' : JSON.stringify(ccSaved) + ' -> ' + want) + ')', checked() === want, checked());
      check('no restart note', !note());
      var s = saveNow();
      check('OK without a change: nothing saved, the script not told', !s.hasOwnProperty(KEY) && ccSent.length === 0, JSON.stringify(s) + ' sent ' + JSON.stringify(ccSent));
      var other = want === 'On' ? 1 : 0;
      row().find('input').eq(other).prop('checked', true).trigger('change');
      check((other ? 'Off' : 'On') + ' picked: still no restart note (applies at once)', !note());
      s = saveNow();
      check('OK saves ' + KEY + ' = ' + (other ? 'false' : 'true') + ' and hands it to the script at once', s[KEY] === !other && JSON.stringify(ccSent) === JSON.stringify([!other]),
            JSON.stringify(s) + ' sent ' + JSON.stringify(ccSent));
      row().find('input').eq(1 - other).prop('checked', true).trigger('change');
      s = saveNow();
      check('back to ' + want + ': OK saves ' + (want === 'On') + ', the script told again', s[KEY] === (want === 'On') && JSON.stringify(ccSent) === JSON.stringify([want === 'On']) && !note(),
            JSON.stringify(s) + ' sent ' + JSON.stringify(ccSent));
   }
   function chatSoundRow(sys) {
      log('--- Chat sound for new messages (Gameplay entries; System block on a page without a Gameplay tab)');
      var KEY = 'mods.stonehearth.stonehearth_expanded_chat_sound';
      var row = function () { return sys.find('#shexpSysRows .shexpSetting').filter(function () { return $(this).find('.shexpLabel').text() === 'Chat sound for new messages'; }); };
      var labels = row().find('label').map(function () { return $(this).text(); }).get().join('/');
      var checked = function () { var r = row().find('input:checked'); return r.length ? r.next('label').text() : '(none)'; };
      var note = function () { return sys.find('.shexpRestartNote').is(':visible'); };
      var saveNow = function () { sets.length = 0; csSent.length = 0; view.applySettings(); var s = {}; sets.forEach(function (x) { s[x[0]] = x[1]; }); return s; };
      check('row right after "Compact command buttons": On / Off', row().length === 1 && labels === 'On/Off' &&
            row().prev().find('.shexpLabel').text() === 'Compact command buttons', labels);
      var tips = [row().find('.shexpLabel'), row().find('label').eq(0), row().find('label').eq(1)].map(function ($e) { return $e.attr('title') || ''; });
      check('the tooltips (row: another player, not while typing, 2 s, this PC; On; Off) and no restart',
            /a quiet sound when another player writes/.test(tips[0]) &&
            /not while you type/.test(tips[1]) && /every 2 seconds/.test(tips[1]) &&
            /This PC only/.test(tips[0]) && !/restart/.test(tips[0]) &&
            /^Chat sound for new messages: On: At most every 2 seconds/.test(tips[1]) &&
            /^Chat sound for new messages: Off: No sound/.test(tips[2]), tips.join(' || '));
      // shown the way chat.js reads it: false / "off" = Off (a saved Off wins over the default), true / "on" / nothing /
      // a junk word = On (the default, defaults.json chat_sound)
      var want = csSaved === false || csSaved === 'off' ? 'Off' : 'On';
      check('starts as chat.js reads it (' + (csSaved === undefined ? 'nothing saved: On, the default' : JSON.stringify(csSaved) + ' -> ' + want) + ')', checked() === want, checked());
      check('no restart note', !note());
      var s = saveNow();
      check('OK without a change: nothing saved, the chat not told', !s.hasOwnProperty(KEY) && csSent.length === 0, JSON.stringify(s) + ' sent ' + JSON.stringify(csSent));
      var other = want === 'On' ? 1 : 0;
      row().find('input').eq(other).prop('checked', true).trigger('change');
      check((other ? 'Off' : 'On') + ' picked: still no restart note (applies at once)', !note());
      s = saveNow();
      check('OK saves ' + KEY + ' = ' + (other ? 'false' : 'true') + ' and hands it to the chat at once', s[KEY] === !other && JSON.stringify(csSent) === JSON.stringify([!other]),
            JSON.stringify(s) + ' sent ' + JSON.stringify(csSent));
      row().find('input').eq(1 - other).prop('checked', true).trigger('change');
      s = saveNow();
      check('back to ' + want + ': OK saves ' + (want === 'On') + ', the chat told again', s[KEY] === (want === 'On') && JSON.stringify(csSent) === JSON.stringify([want === 'On']) && !note(),
            JSON.stringify(s) + ' sent ' + JSON.stringify(csSent));
   }
   function reloadButtonGone(sys) {                        // 1.1.2: the Reload button comes with the Debug Tools mod, no setting
      check('no "Reload button" setting on any tab', $('.shexpLabel').filter(function () { return /Reload button/.test($(this).text()); }).length === 0);
   }
   function templateLayoutRow(sys) {
      log('--- Template grid and folders (Gameplay entries; System block on a page without a Gameplay tab)');
      var KEY = 'mods.stonehearth.stonehearth_expanded_template_layout';
      var row = function () { return sys.find('#shexpSysRows .shexpSetting').filter(function () { return $(this).find('.shexpLabel').text() === 'Template grid and folders'; }); };
      var labels = row().find('label').map(function () { return $(this).text(); }).get().join('/');
      var checked = function () { var r = row().find('input:checked'); return r.length ? r.next('label').text() : '(none)'; };
      var note = function () { return sys.find('.shexpRestartNote').is(':visible'); };
      var saveNow = function () { sets.length = 0; tlSent.length = 0; view.applySettings(); var s = {}; sets.forEach(function (x) { s[x[0]] = x[1]; }); return s; };
      check('row right after "Chat sound for new messages": On / Off', row().length === 1 && labels === 'On/Off' &&
            row().prev().find('.shexpLabel').text() === 'Chat sound for new messages', labels);
      var tips = [row().find('.shexpLabel'), row().find('label').eq(0), row().find('label').eq(1)].map(function ($e) { return $e.attr('title') || ''; });
      check('the tooltips (row: templates list, grid, folders, this PC; On: open and close, Building Expansion; Off: base game) and no restart',
            /Building templates in a grid with folders/.test(tips[0]) &&
            /This PC only/.test(tips[0]) && !/restart/.test(tips[0]) &&
            /^Template grid and folders: On: Folders for yours, the base game and each mod\./.test(tips[1]) &&
            /^Template grid and folders: Off: Base game: one long list/.test(tips[2]), tips.join(' || '));
      var noteText = row().find('.shexpNote').text();
      check(tlMod ? 'Building Expansion\'s list: the row says it shows the templates this way already and this setting changes nothing' : 'no note without Building Expansion',
            tlMod ? /^Building Expansion is installed and already shows the templates this way\.$/.test(noteText) : noteText === '', noteText);
      // shown the way the script reads it: true / "on" = On, false / "off" = Off, nothing / a junk word = On (the
      // default since 2026-12-06, defaults.json template_layout)
      var want = tlSaved === false || tlSaved === 'off' ? 'Off' : 'On';
      check('starts as the script reads it (' + (tlSaved === undefined ? 'nothing saved: On, the default' : JSON.stringify(tlSaved) + ' -> ' + want) + ')', checked() === want, checked());
      check('no restart note', !note());
      var s = saveNow();
      check('OK without a change: nothing saved, the script not told', !s.hasOwnProperty(KEY) && tlSent.length === 0, JSON.stringify(s) + ' sent ' + JSON.stringify(tlSent));
      var other = want === 'On' ? 1 : 0;
      row().find('input').eq(other).prop('checked', true).trigger('change');
      check((other ? 'Off' : 'On') + ' picked: still no restart note (applies at once)', !note());
      s = saveNow();
      check('OK saves ' + KEY + ' = ' + (other ? 'false' : 'true') + ' and hands it to the script at once', s[KEY] === !other && JSON.stringify(tlSent) === JSON.stringify([!other]),
            JSON.stringify(s) + ' sent ' + JSON.stringify(tlSent));
      row().find('input').eq(1 - other).prop('checked', true).trigger('change');
      s = saveNow();
      check('back to ' + want + ': OK saves ' + (want === 'On') + ', the script told again', s[KEY] === (want === 'On') && JSON.stringify(tlSent) === JSON.stringify([want === 'On']) && !note(),
            JSON.stringify(s) + ' sent ' + JSON.stringify(tlSent));
   }
   function workshopModRow(sys, m, prevLabel) {
      var mode = modeOf(m), running = runningOf(m);
      log('--- ' + m.label + ' (' + (mode ? 'bemod=' + mode : 'not subscribed') + ')');
      var row = function () { return sys.find('#shexpSysRows .shexpSetting').filter(function () { return $(this).find('.shexpLabel').text() === m.label; }); };
      var labels = row().find('label').map(function () { return $(this).text(); }).get().join('/');
      var checked = function () { var r = row().find('input:checked'); return r.length ? r.next('label').text() : '(none)'; };
      var note = function () { return sys.find('.shexpRestartNote').is(':visible'); };
      var modSets = function () { var s = {}; sets.forEach(function (x) { if (x[0].indexOf('.' + m.name + '.') >= 0) s[x[0]] = x[1]; }); return JSON.stringify(s); };
      var otherSets = function () { return sets.filter(function (x) { return /^mods\.\w+\.cy_/.test(x[0]) && x[0].indexOf('.' + m.name + '.') < 0; }).length; };
      var saveNow = function () { sets.length = 0; view.applySettings(); return modSets(); };
      var KEY = function (type) { return 'mods.' + type + '.' + m.name + '.enabled'; };
      var want1 = function (type, v) { var s = {}; s[KEY(type)] = v; return JSON.stringify(s); };
      check('row right after "' + prevLabel + '": On / Off', row().length === 1 && labels === 'On/Off' &&
            row().prev().find('.shexpLabel').text() === prevLabel, labels);
      check('the mod list was asked', allModsAsked > 0, allModsAsked);
      var tips = [row().find('.shexpLabel'), row().find('label').eq(0), row().find('label').eq(1)].map(function ($e) { return $e.attr('title') || ''; });
      check('the tooltips (row: a Workshop mod, what it adds, ' + (m.ace ? 'ACE only in the label' : 'works without ACE') + ', no restart; On: next start; Off: does not load)',
            /Workshop mod: /.test(tips[0]) && m.textRe.test(tips[0]) &&
            (m.ace ? !/ACE/.test(tips[0].replace('[ACE Required] ', '')) : /Works without ACE\./.test(tips[0])) &&
            !/restart/.test(tips[0]) &&
            tips[1].indexOf(m.label + ': On: ') === 0 && tips[1].indexOf(m.shown + ' loads at the next start.') > 0 &&   // (greyed out: "Not available on this PC: <why>." first)
            tips[2].indexOf(m.label + ': Off: ' + m.shown + ' does not load.') === 0,
            tips.join(' || '));
      check('the label ' + (m.ace ? 'starts with "[ACE Required] "' : 'says nothing about ACE'), m.ace ? /^\[ACE Required\] Enable /.test(row().find('.shexpLabel').text()) : !/ACE/.test(row().find('.shexpLabel').text()));
      var miss = !mode, noAce = mode === 'noace' && m.ace;
      var cost = row().find('.shexpCost').text();
      var $n = row().find('.shexpNote'), noteText = $n.clone().children().remove().end().text();
      var onDisabled = row().find('input').eq(0).prop('disabled'), offDisabled = row().find('input').eq(1).prop('disabled');
      check(miss ? 'not subscribed: On greyed out ("On needs the Workshop mod"), the note says how to get it'
            : noAce ? 'no ACE: On greyed out ("On needs ACE"), the note says to turn ACE on in the launcher'
            : 'subscribed' + (mode === 'noace' ? ' (no ACE, not needed)' : ', ACE runs') + ': both choices open, no note',
            !offDisabled && (miss ? onDisabled && cost === 'On needs the Workshop mod' && $n.length === 1 &&
                                    noteText === 'You are not subscribed to ' + m.shown + '. Tick it in the launcher or subscribe in the ' +
                                                'Workshop, then restart the game.'
                           : noAce ? onDisabled && cost === 'On needs ACE' && noteText === m.shown + ' needs ACE. Turn ACE on in the launcher.'
                           : !onDisabled && cost === '' && $n.length === 0), cost + ' | ' + noteText);
      var $btn = row().find('.shexpAction');
      check(miss ? 'two buttons in the note: Open in Steam Workshop / Open in browser' : 'no buttons',
            miss ? $btn.map(function () { return $(this).text(); }).get().join('/') === 'Open in Steam Workshop/Open in browser' : $btn.length === 0, $btn.length);
      if (miss) {
         sets.length = 0; overlayCalls.length = 0; urlCalls.length = 0;
         $btn.eq(0).trigger('click');
         $btn.eq(1).trigger('click');
         check('the buttons open Workshop item ' + m.id + ' in the Steam overlay and its web page, and save nothing',
               JSON.stringify(overlayCalls) === JSON.stringify([['stonehearth.mod', 'activate_overlay_to_workshop_item_command', m.id]]) &&
               urlCalls.join(',') === 'https://steamcommunity.com/sharedfiles/filedetails/?id=' + m.id && sets.length === 0,
               JSON.stringify(overlayCalls) + ' ' + urlCalls.join(','));
         var r = $btn.eq(1)[0].getBoundingClientRect(), rs = sys.find('#shexpSysSettings')[0].getBoundingClientRect();
         check('... and both fit inside the block', r.right <= rs.right && r.height > 0 && r.height < 40, r.right.toFixed(0) + ' vs ' + rs.right.toFixed(0) + ', h ' + r.height.toFixed(0));
      }
      // on = any copy's saved switch (else the list's userEnabled); On greyed out counts as Off
      var want = miss || noAce || mode === 'wsoff' || mode === 'cfg' ? 'Off' : 'On';
      check('starts as ' + want + (mode === 'cfg' ? ' (its saved switch wins over the list)' : mode === 'dev' ? ' (the folder copy is on)' : ''), checked() === want, checked());
      check(mode === 'cfg' ? 'saved Off but still running: the restart note shows' : 'no restart note', note() === (mode === 'cfg'));
      var s = saveNow();
      check('OK without a change: no mod switch saved', s === '{}' && otherSets() === 0, s + ' others ' + otherSets());
      if (miss || noAce) {
         row().find('input').eq(0).prop('checked', true).trigger('change');   // (disabled: a script click must change nothing either)
         s = saveNow();
         check('a click on the greyed-out On saves nothing', s === '{}' && checked() === 'Off', s + ' ' + checked());
         return;
      }
      var other = want === 'On' ? 1 : 0, pickOn = other === 0;
      row().find('input').eq(other).prop('checked', true).trigger('change');
      check((pickOn ? 'On' : 'Off') + ' picked: the restart note ' + (pickOn !== running ? 'shows' : 'goes'), note() === (pickOn !== running));
      s = saveNow();
      var exp = mode === 'ws' || mode === 'noace' ? want1('steam_workshop', false) : mode === 'wsoff' ? want1('steam_workshop', true)
              : mode === 'dev' ? want1('directory', false) : want1('steam_workshop', true);
      check('OK saves the game\'s own switch ' + exp + ' (and no other mod\'s)', s === exp && otherSets() === 0, s + ' others ' + otherSets());
      row().find('input').eq(1 - other).prop('checked', true).trigger('change');
      s = saveNow();
      exp = mode === 'ws' || mode === 'noace' ? want1('steam_workshop', true) : mode === 'wsoff' ? want1('steam_workshop', false)
          : mode === 'dev' ? want1('directory', true) : want1('steam_workshop', false);
      check('back to ' + want + ': OK saves ' + exp + (mode === 'dev' ? ' (the copy Off turned off, not the Workshop one)' : ''), s === exp, s);
      check('the restart note as at the start', note() === (mode === 'cfg'));
      if (mode === 'cfg') {   // (it runs first here: On again, so the rows after it start without a restart note)
         row().find('input').eq(0).prop('checked', true).trigger('change');
         s = saveNow();
         check('On saved again (what runs): ' + want1('steam_workshop', true) + ', the restart note goes', s === want1('steam_workshop', true) && !note(), s);
      }
   }
   function workshopModRows(sys, onlyCfg) {   // (?bemod=cfg: Building Expansion first, the other three after the Template row)
      var prev = 'Template grid and folders';
      WS_MODS.forEach(function (m) {
         if (!onlyCfg === (modeOf(m) === 'cfg') && beQ === 'cfg') { prev = m.label; return; }
         workshopModRow(sys, m, prev);
         prev = m.label;
      });
   }
   function menuMusicRow() {
      log('--- Restore default main menu music (Sound tab, stonehearth_expanded_ace)');
      $('#systemTab').hide(); $('#soundTab').show();
      var snd = $('#soundTab'), KEY = 'mods.stonehearth.stonehearth_expanded_event_menu_music';
      var row = function () { return snd.find('#shexpSoundRows .shexpSetting'); };
      var labels = row().find('label').map(function () { return $(this).text(); }).get().join('/');
      var checked = function () { var r = row().find('input:checked'); return r.length ? r.next('label').text() : '(none)'; };
      var saveNow = function () { sets.length = 0; mmCalls.length = 0; view.applySettings(); var s = {}; sets.forEach(function (x) { s[x[0]] = x[1]; }); return s; };
      check('Sound tab has the "Stonehearth Expanded" block, after the game\'s volume sliders', snd.find('#shexpSoundSettings h2').text() === 'Stonehearth Expanded' &&
            snd.children().last()[0] === snd.find('#shexpSoundSettings')[0] && snd.find('#shexpSoundSettings').prev().find('#effectsSlider').length === 1);
      check('one row "Restore default main menu music": On / Off', row().length === 1 && row().find('.shexpLabel').text() === 'Restore default main menu music' && labels === 'On/Off', labels);
      check('... and not in the System block', $('#shexpSysRows .shexpLabel').filter(function () { return /main menu music/.test($(this).text()); }).length === 0);
      var tips = [row().find('.shexpLabel'), row().find('label').eq(0), row().find('label').eq(1)].map(function ($e) { return $e.attr('title') || ''; });
      check('the tooltips (row: ACE season event, no restart; On: title music; Off: the event\'s)', /season event/.test(tips[0]) && !/restart/.test(tips[0]) &&
            /^Restore default main menu music: On: Always the game's own title music/.test(tips[1]) && /^Restore default main menu music: Off: .*season event/.test(tips[2]), tips.join(' || '));
      var want = mmSaved === 0 ? 'On' : 'Off';
      check('starts as saved (' + (mmSaved === undefined ? 'nothing saved: Off, the default' : mmSaved + ' -> ' + want) + ')', checked() === want, checked());
      var r = snd[0].getBoundingClientRect(), rb = $('#applyButton')[0].getBoundingClientRect();
      check('Sound tab ends above the buttons', r.bottom <= rb.top, r.bottom.toFixed(0) + ' vs ' + rb.top.toFixed(0));
      var cut = snd.find('.shexpLabel').filter(function () { return this.scrollWidth > this.clientWidth; }).length;
      var past = snd.find('.shexpOptions').filter(function () { return this.getBoundingClientRect().right > snd.find('#shexpSoundSettings')[0].getBoundingClientRect().right; }).length;
      check('the label fits, the options end inside the block', cut === 0 && past === 0, cut + ' / ' + past);
      var s = saveNow();
      check('OK without a change: nothing saved, no call', !s.hasOwnProperty(KEY) && mmCalls.length === 0, JSON.stringify(s) + ' calls ' + mmCalls.join(','));
      var other = want === 'On' ? 1 : 0;   // index of the other choice (On = value 0, Off = value 1)
      row().find('input').eq(other).prop('checked', true).trigger('change');
      check('the other choice picked: no restart note (applies at once)', !snd.find('.shexpRestartNote').is(':visible'));
      s = saveNow();
      check('OK saves ' + KEY + ' = ' + other + ' and tells the client at once (set_menu_music ' + other + ')', s[KEY] === other && mmCalls.join(',') === String(other),
            JSON.stringify(s) + ' calls ' + mmCalls.join(','));
      row().find('input').eq(1 - other).prop('checked', true).trigger('change');
      s = saveNow();
      check('back: OK saves ' + (1 - other) + ', the client told again', s[KEY] === 1 - other && mmCalls.join(',') === String(1 - other), JSON.stringify(s) + ' calls ' + mmCalls.join(','));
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
      // (?bemod=cfg: Building Expansion saved Off but running shows the System block's restart note from the start, so
      // its row runs first and ends with On saved; the other rows check that block's note)
      if (beQ === 'cfg') workshopModRows(sys, true);
      memoryUseGone(sys);
      netCompression(sys);
      luaGcRow(sys);
      reloadButtonGone(sys);
      speedCap(sys);
      animalDespawnRow(sys);
      compactCommandsRow(sys);
      chatSoundRow(sys);
      templateLayoutRow(sys);
      workshopModRows(sys, false);
      menuMusicRow();
      $('#soundTab').hide(); $('#systemTab').show();
      // a late entry (registers after the window was built): it appears at the next redraw
      ShExpSettings.register({ key: 'discord_join', label: 'Join through Discord', restart: false, def: 1, tab: 'system', text: 'x',
                                options: [{ value: 1, label: 'Ask me', ram: 0, vram: 0, text: 'a' }, { value: 0, label: 'Off', ram: 0, vram: 0, text: 'b' }] });
      $('#stonehearth_expanded_ui_host_0').prop('checked', true).trigger('change');
      later(100, function () {
         check('a late system entry appears at the next redraw', sys.find('#shexpSysRows .shexpLabel').map(function () { return $(this).text(); }).get().join('/') === 'Discord status/Multiplayer compression/Lua garbage collector/' + GP_ROWS + '/Join through Discord',
               sys.find('#shexpSysRows .shexpLabel').map(function () { return $(this).text(); }).get().join('/'));
         check('no script errors', errors.length === 0, errors.join(' | '));
         $('#systemTab').hide(); $('#graphicsTab').show();
         log(fails ? '\nFAILED: ' + fails : '\nALL OK');
         document.title = fails ? 'FAILED ' + fails : 'ALL OK';
         window.harnessDone = true;
      });
   }

   // What ACE's settings.js does to the Gameplay tab (its didInsertElement, after radiant:get_all_mods answers): every
   // child of the tab into a "Stonehearth" section, a #modSettingsAccordion of h3.modHeader + div.modSettings pairs;
   // after its second call answers, one pair per mod with gameplay settings, then .accordion({ heightStyle: 'content' }).
   // Returns that second step.
   function aceGameplay() {
      var $gp = $('#gameplayTab');
      var sec = function (title) { return { header: $('<h3>').addClass('modHeader').html(title), section: $('<div>').addClass('modSettings') }; };
      var st = sec('Stonehearth');
      st.section.append($gp.children());
      var $acc = $('<div>').attr('id', 'modSettingsAccordion').append(st.header).append(st.section);
      $gp.append($acc);
      return function () {
         ['Mod A', 'Mod B'].forEach(function (t) {
            var s = sec(t); s.section.append('<div class="setting">' + t + ' option</div>');
            $acc.append(s.header); $acc.append(s.section);
         });
         $acc.accordion({ heightStyle: 'content' });
      };
   }
   function gpRun() {
      log('--- Gameplay tab, ACE accordion: ' + gpMode);
      $('#graphicsTab, #systemTab').hide(); $('#gameplayTab').show();
      var $gp = $('#gameplayTab'), $acc = $gp.children('#modSettingsAccordion'), $b = $('#shexpGameplaySettings');
      var rowLabels = function () { return $b.find('#shexpGameplayRows .shexpLabel').map(function () { return $(this).text(); }).get().join('/'); };
      check('our gameplay entries are in the Gameplay block (not the System block)', rowLabels() === GP_ROWS &&
            $('#shexpSysRows .shexpLabel').filter(function () { return /Speed limit|Unreachable storage|Ranged Kiting|Leftover animals/.test($(this).text()); }).length === 0, rowLabels());
      check('one block, at most one header of ours', $('#shexpGameplaySettings').length === 1 && $('.shexpModHeader').length <= 1);
      if (gpMode === 'none') {
         check('no ACE: the block is the tab\'s last child, a plain settingsBorder block', $gp.children().last()[0] === $b[0] && $b.hasClass('settingsBorder') && !$b.hasClass('modSettings'));
         check('... right after the game\'s own rows', $b.prev().hasClass('advancedGameplaySettings'));
         check('... with its own heading shown', $b.find('.shexpBlockTitle').is(':visible') && $b.find('.shexpBlockTitle').text() === 'Stonehearth Expanded');
         check('... and no accordion header of ours', $('.shexpModHeader').length === 0);
      } else {
         var heads = function () { return $acc.children('h3').map(function () { return $(this).text(); }).get().join('/'); };
         check('sections: Stonehearth, Stonehearth Expanded, then the other mods', heads() === 'Stonehearth/Stonehearth Expanded/Mod A/Mod B', heads());
         check('pairs kept: every header is followed by its panel', $acc.children().get().every(function (el, i) { return (i % 2 === 0) === (el.tagName === 'H3'); }) &&
               $('.shexpModHeader').next()[0] === $b[0], $acc.children().map(function () { return this.tagName + '.' + this.className.split(' ')[0]; }).get().join(' '));
         check('the game\'s own rows stay in the "Stonehearth" section, ours not inside it',
               $acc.children('.modSettings').first().find('#gpStockRow').length === 1 && $acc.children('.modSettings').first().find('#shexpGameplaySettings').length === 0);
         check('the accordion took our pair in (4 headers, ours a header, our block a panel)', $acc.find('.ui-accordion-header').length === 4 &&
               $('.shexpModHeader').hasClass('ui-accordion-header') && $b.hasClass('ui-accordion-content') && $b.hasClass('modSettings') && !$b.hasClass('settingsBorder'));
         check('starts with "Stonehearth" open and ours closed', $acc.children('.modSettings').first().is(':visible') && !$b.is(':visible'));
         $('.shexpModHeader').click();
         later(500, function () {   // (the accordion animates)
            check('a click on our header opens it: every row visible, no own heading (the header has the title)', $b.is(':visible') &&
                  $b.find('#shexpGameplayRows .shexpSetting:visible').length === GP_ROWS.split('/').length && !$b.find('.shexpBlockTitle').is(':visible'));
            var cut = $b.find('.shexpLabel').filter(function () { return this.scrollWidth > this.clientWidth; }).length;
            check('every label fits its column', cut === 0, cut);
            // one column: every row's On / Off starts at the same x (no label longer than the column pushes its options right)
            var lefts = $b.find('#shexpGameplayRows .shexpOptions').map(function () { return Math.round(this.getBoundingClientRect().left); }).get();
            var past = $b.find('#shexpGameplayRows .shexpOptions').filter(function () { return this.getBoundingClientRect().right > $b[0].getBoundingClientRect().right; }).length;
            check('the options line up in one column and end inside the section', lefts.length > 0 && lefts.every(function (x) { return x === lefts[0]; }) && past === 0,
                  lefts.join(',') + ' past ' + past);
            $b.find('#shexpGameplayRows input').eq(0).prop('checked', true).trigger('change');   // a redraw
            later(100, function () {
               check('after a redraw: same order, still one block and one header', heads() === 'Stonehearth/Stonehearth Expanded/Mod A/Mod B' &&
                     $('#shexpGameplaySettings').length === 1 && $('.shexpModHeader').length === 1 && rowLabels() === GP_ROWS);
               gpDone();
            });
         });
         return;
      }
      gpDone();
   }
   function gpDone() {
      check('no script errors', errors.length === 0, errors.join(' | '));
      log(fails ? '\nFAILED: ' + fails : '\nALL OK');
      document.title = fails ? 'FAILED ' + fails : 'ALL OK';
      window.harnessDone = true;
   }

   // The ?foreign stand-in (see foreign above): its layer, registered after every other one (the outermost).
   function whenThere(sel, fn, tries) {   // (gives up after 5 s: the old script never makes our blocks)
      if ($(sel).length || (tries || 0) >= 100) { fn(); return; }
      setTimeout(function () { whenThere(sel, fn, (tries || 0) + 1); }, 50);
   }
   var foreignDid = { sys: false, snd: null };
   function foreignLayer() {
      var drawBox = function () {
         var $tab = $('#graphicsTab');
         if (!$('#hxForeignCss').length) {
            $('<style id="hxForeignCss"></style>').text('#graphicsTab.hxForeignOn > *:not(#hxForeignBox):not(h2) { display: none !important; }').appendTo('head');
         }
         $tab.find('#hxForeignBox').remove();
         $tab.append('<div id="hxForeignBox" class="settingsBorder"><h2>Stand-in graphics menu</h2><div class="setting">stand-in row</div></div>')
             .addClass('hxForeignOn');
      };
      App.SettingsView.reopen({
         didInsertElement: function () {
            if (foreign === 'css') this._super.apply(this, arguments);   // (all: no _super)
            var sysHtml = $('#systemTab').html(), sndHtml = $('#soundTab').html();   // (all: before anything of ours is there)
            drawBox();
            setTimeout(drawBox, 400);   // drawn again (its values arrive)
            if (foreign !== 'all') return;
            whenThere('#shexpSysRows .shexpSetting', function () {
               $('#systemTab').empty().html(sysHtml);   // the System tab drawn again: its own rows, nothing of ours
               foreignDid.sys = $('#shexpSysSettings').length === 0;
               whenThere('#shexpSoundRows .shexpSetting', function () {   // a new Sound tab element, with its own rows
                  var $old = $('#soundTab');
                  foreignDid.snd = $('<div id="soundTab" class="tabPage"></div>').attr('style', $old.attr('style') || '').html(sndHtml)[0];
                  $old.replaceWith(foreignDid.snd);
               });
            });
         }
      });
   }
   function foreignRun() {
      log('--- another mod\'s Settings layer (our stand-in, ?foreign=' + foreign + ')');
      $('#systemTab, #soundTab').hide(); $('#graphicsTab').show();
      var once = function (id) { return $('[id="' + id + '"]'); };
      var labels = function ($b) { return $b.find('.shexpLabel').map(function () { return $(this).text(); }).get().join('/'); };
      check('the stand-in is in effect: its box shown, the game\'s own graphics rows hidden by its stylesheet',
            $('#hxForeignBox').is(':visible') && $('#gfxCardSetting').length === 1 && !$('#gfxCardSetting').is(':visible'));
      if (foreign === 'all') {
         check('... its didInsertElement skipped _super (the game\'s layer never ran)', !stockInserted);
         check('... it drew the System tab again (ours gone at that moment) and replaced the Sound tab element',
               foreignDid.sys && !!foreignDid.snd && $('#soundTab')[0] === foreignDid.snd, foreignDid.sys + ' / ' + !!foreignDid.snd);
      }
      ['shexpGfxHeader', 'shexpGfx', 'shexpGfxSettings'].forEach(function (id) {
         var $e = once(id);
         check('Graphics tab: #' + id + ' once, on the tab, shown', $e.length === 1 && $e.parent().is('#graphicsTab') && $e.is(':visible'),
               $e.length + ' copies, ' + ($e.is(':visible') ? 'shown' : 'hidden'));
      });
      check('the Interface block has its rows and is the tab\'s last block', labels($('#shexpGfxRows')) === 'Interface engine/Interface rendering' &&
            $('#graphicsTab').children().last().is('#shexpGfxSettings'), labels($('#shexpGfxRows')));
      check('the Expanded graphics box has its rows', $('#shexpRow_particles input[type=radio]').length === 4 && $('#shexpSlider_render_scale').hasClass('ui-slider'));
      check('the memory bars have values', /GB/.test($('#shexpVramBar .shexpValue').text()), $('#shexpVramBar .shexpValue').text());
      $('#graphicsTab').hide(); $('#systemTab').show();
      var $sys = once('shexpSysSettings');
      check('System tab: our block once, on the tab' + (foreign === 'all' ? ' (drawn again by the stand-in)' : '') + ', shown, every row',
            $sys.length === 1 && $sys.parent().is('#systemTab') && $sys.is(':visible') &&
            labels($sys) === 'Discord status/Multiplayer compression/Lua garbage collector/' + GP_ROWS, $sys.length + ': ' + labels($sys));
      if (foreign === 'all') check('... the stand-in\'s own System rows there too', $('#systemTab').children().not($sys).length > 0);
      $('#systemTab').hide(); $('#soundTab').show();
      var $snd = once('shexpSoundSettings');
      check('Sound tab: our block once, on the tab' + (foreign === 'all' ? ' (a new tab element)' : '') + ', shown, its row',
            $snd.length === 1 && $snd.parent().is('#soundTab') && $snd.is(':visible') && labels($snd) === 'Restore default main menu music', $snd.length + ': ' + labels($snd));
      $('#soundTab').hide(); $('#systemTab').show();
      // one toggle round-trip: "Speed limit by town size" to the other choice, OK, saved, shown after the redraw
      var KEY = 'mods.stonehearth_expanded_bugfix.speed_cap';
      var row = function () { return once('shexpSysSettings').find('.shexpSetting').filter(function () { return $(this).find('.shexpLabel').text() === 'Speed limit by town size'; }); };
      var checked = function () { var r = row().find('input:checked'); return r.length ? r.next('label').text() : '(none)'; };
      var want = capSaved === false ? 'Off' : 'On', other = want === 'On' ? 1 : 0;
      check('Speed limit starts as saved (' + want + ')', checked() === want, checked());
      row().find('input').eq(other).prop('checked', true).trigger('change');
      sets.length = 0; view.applySettings();
      var s = {}; sets.forEach(function (x) { s[x[0]] = x[1]; });
      check('a toggle round-trips: ' + (other ? 'Off' : 'On') + ' picked, OK saves ' + KEY + ' = ' + !other + ', the row shows it after OK',
            s[KEY] === !other && checked() === (other ? 'Off' : 'On'), JSON.stringify(s) + ' ' + checked());
      row().find('input').eq(1 - other).prop('checked', true).trigger('change');
      sets.length = 0; view.applySettings();
      $('#systemTab').hide(); $('#graphicsTab').show();
      later(2300, function () {   // two more rounds of the page's watcher
         check('two seconds later: still one copy of each block', ['shexpGfxHeader', 'shexpGfx', 'shexpGfxSettings', 'shexpSysSettings', 'shexpSoundSettings']
               .every(function (id) { return once(id).length === 1; }) && $('#hxForeignBox').length === 1);
         gpDone();
      });
   }

   compileLess(function () {
      $.each(['observes', 'property', 'on'], function (i, k) { if (!Function.prototype[k]) { Function.prototype[k] = function () { return this; }; } });
      realAjax({ url: '/h/ace/settings.js', dataType: 'text', async: false }).done(function (text) {   // ACE's own view, for its preset and slider functions
         var A = { View: { extend: function () { return arguments[arguments.length - 1]; } } };
         try { new Function('App', 'Ember', text)(A, { ViewTargetActionSupport: {} }); } catch (err) { log('(ACE settings.js: ' + err + ')'); }
         aceView = A.SettingsView || {};
      });
      realAjax({ url: '/h/ace/settings.html', dataType: 'text' }).done(function (html) {
         $('#stage').html(staticTemplate(html));
         // the Discord entry registers before the settings script (stonehearth_expanded_presence.js: push when register is missing)
         window.ShExpSettings = { entries: [ { key: 'discord_presence', label: 'Discord status', restart: false, def: 1, tab: 'system', text: 'x',
            options: [{ value: 0, label: 'Off', ram: 0, vram: 0, text: 'a' }, { value: 1, label: 'On', ram: 0, vram: 0, text: 'b' },
                      { value: 2, label: 'On, with town name', ram: 0, vram: 0, text: 'c' }] } ] };
         // stonehearth_expanded_ace's Sound tab row, its own registration code (pushes too: the registry is not loaded yet)
         realAjax({ url: '/wt/mods/stonehearth_expanded_ace/ui/expanded_ace_ui.js', dataType: 'text', async: false }).done(function (ace) {   // (before the settings script)
            var ma = ace.indexOf('   // Settings > Sound "Restore default main menu music"'), mb = ace.indexOf('U.menuMusicRow = entry;', ma);
            if (ma < 0 || mb < 0) { check('find the menu music row in expanded_ace_ui.js', false); return; }
            mb = ace.indexOf('})();', mb) + '})();'.length;
            new Function('U', ace.substring(ma, mb))({});
         });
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
            loadScript(settingsJs, function () {
               if (settingsJs.indexOf('/wt/') !== 0) log('(settings script: ' + settingsJs + ')');
               if (foreign === 'page') pageLayer(); else if (foreign) foreignLayer();
               setTimeout(function () {
                  makeView();
                  stockInit();
                  if (foreign === 'page') { view.didInsertElement(); setTimeout(pageRun, 2500); return; }
                  if (foreign) {
                     view.didInsertElement();
                     setTimeout(foreignRun, 6000);   // (the watcher's rounds, the stand-in's redraws, app.js's box made late)
                     return;
                  }
                  if (gpMode) {   // ACE's accordion before, around or after our block (see gpMode)
                     var aceRest = gpMode === 'after' || gpMode === 'between' ? aceGameplay() : null;
                     if (gpMode === 'after') { aceRest(); aceRest = null; }
                     view.didInsertElement();
                     check('our Gameplay block is made when the window opens', $('#shexpGameplaySettings').length === 1);
                     setTimeout(function () {
                        if (gpMode === 'first') aceRest = aceGameplay();
                        setTimeout(function () { if (aceRest) aceRest(); setTimeout(gpRun, 300); }, 100);
                     }, 100);
                     return;
                  }
                  view.didInsertElement();
                  setTimeout(run, 2500);
               }, 300);
            });
         });
      });
   });
})();

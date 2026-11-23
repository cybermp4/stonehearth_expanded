// SHPerf settings inside the Settings page's Graphics tab (vanilla and ACE: both define App.SettingsView).
// - Header pinned to the top of the Graphics tab (stays while scrolling): video memory bar (game + interface,
//   against the budget Windows gives the game), RAM bar and CPU bar (live numbers from ShUiHost's /shperf/status,
//   Modern engine only). Every option on the tab that changes memory moves the bars before OK: the game's own
//   options (getGraphicsConfig() against the values the window opened with), the graphics options of app.js
//   _shperfGfx (render scale, GI, ...) and our Interface options. The change is drawn as a striped segment; hover a
//   bar for the list of changes and what each costs (measured, or an estimate from the render targets).
// - An "Interface" block at the end of the tab with our options as radio buttons (the game's own style; no
//   <select>: dropdowns do not open in the Classic Chrome 54 engine). Hover a name or choice for its description.
// - Values are saved with radiant:set_config under "shperf.<key>" (user_settings.json) on OK; the hook reads them
//   at the next start. After OK, if a changed option only applies after a restart (ours, the game's 32-bit box),
//   the game's own confirm dialog says so (like the mods screen's duplicate-mods dialog).
// Other features add themselves with SHPerfSettings.register({...}) (same fields as the entries below). An entry's tab
// (default 'graphics': the "Interface" block) can be 'system': a "Stonehearth Expanded" block at the end of the System
// tab (user decision 2026-11-22: the Discord status belongs there).
// Shipping: baked into stonehearth.smod as stonehearth/ui/shperf/shperf_settings.js + .less (patches\smod_add.txt),
// loaded by the patched ui/root/js/app.js. This dev mod stays the single source. If the dev mod is also deployed,
// app.js loads the dev copy instead of the baked one, and the guard below makes a second copy do nothing.
// Shown only while our hook runs (the patched game package started without it gets the stock Graphics tab).
(function () {
   var SHPerfSettings = window.SHPerfSettings = window.SHPerfSettings || { entries: [] };
   if (SHPerfSettings.loaded) { console.log('shperf_settings: already loaded, this copy does nothing'); return; }
   SHPerfSettings.loaded = true;

   SHPerfSettings.register = function (entry) { SHPerfSettings.entries.push(entry); };
   // Our texts can be translated (docs\translation.md): T(key, English, values) gives the text of the game's language from
   // stonehearth/locales/stonehearth_expanded_<language>.json (app.js stonehearthExpandedText; loaded before this file
   // runs), else the English here; __name__ in the text is replaced by values.name. Keys and English stay plain string
   // literals: tools\make_expanded_locale.ps1 builds stonehearth_expanded_en.json from them.
   function T(key, english, values) {
      if (window.stonehearthExpandedText) return window.stonehearthExpandedText(key, english, values);
      return String(english).replace(/__([A-Za-z0-9_]+)__/g, function (m, k) { return values && values[k] !== undefined ? String(values[k]) : m; });
   }
   var RESTART_NOTE = T('settings.restart_note', 'Takes effect after restarting the game.');
   var TABS = { graphics: 1, system: 1 };
   function tabOf(e) { return TABS[e.tab] ? e.tab : 'graphics'; }   // (an unknown tab name: the Graphics tab)

   // Costs are per choice, in MB, relative to the first choice. vram/ram: measured where marked, else estimates.
   // The descriptions do not repeat the numbers: the bars show them when a choice is picked.
   // What this session runs, from the hook's status code (app.js App.shperfUiStatus, "u<engine>..g<gpu>..": engine
   // m = Modern, - = Classic chosen, c = Modern chosen but fell back; gpu g = graphics card, - = CPU, s = fell back).
   // A fallback or no code yet counts as the saved choice (no change shown for it; the warning line explains).
   function uiStatusPart(i) {
      var m = /^u([-mc])\dr\dg([-gs])/.exec(String(window.App && App.shperfUiStatus || ''));
      return m ? m[i] : '';
   }
   // The hook remembers a Modern failure that would repeat (reason 6 in the status code: Classic until Modern is picked
   // again here; native\hook\ui_remote.h RememberFailure).
   var uiRetried = false;   // Modern picked again this session (the status code still says 6 until the restart)
   function uiFailedEarlier() { return !uiRetried && /^uc6/.test(String(window.App && App.shperfUiStatus || '')); }
   SHPerfSettings.register({
      // def = the package default when the player never saved a choice (main 89a765e: ui_host=1 in features.ini)
      key: 'ui_host', label: T('settings.ui_host.label', 'Interface engine'), restart: true, def: true,
      running: function () { var c = uiStatusPart(1); return c === 'm' ? true : c === '-' ? false : undefined; },
      // After a remembered failure the game starts Classic whatever was saved, so the saved choice counts as Classic
      // here; picking Modern (any switch to it) tells the hook to try it again at the next start (.../uiretry).
      savedAs: function (v) { return v === true && uiFailedEarlier() ? false : v; },
      onSave: function (v) {
         if (v !== true) return;
         uiRetried = uiFailedEarlier() || uiRetried;
         $.ajax({ url: '/stonehearth/ui/shperf_hook_only/uiretry', dataType: 'text', cache: false });
      },
      text: T('settings.ui_host.text', 'Which browser draws the game\'s interface.'),
      options: [
         { value: false, label: T('settings.ui_host.classic', 'Classic'), ram: 0, vram: 0,
           text: T('settings.ui_host.classic_text', 'The browser that ships with the game (Chrome 54, from 2016). Always works, also on Windows 7 and 8.') },
         { value: true, label: T('settings.ui_host.modern', 'Modern'), ram: -350, vram: 0, measured: true, needsWindows10: true,
           text: T('settings.ui_host.modern_text',
                   'Runs the interface in a separate, up-to-date browser (Chromium 156). Less memory, faster ' +
                   'scripts, dropdown menus work, and if the interface ever crashes it restarts by itself instead of ' +
                   'taking the game down. Windows 10 or 11. Falls back to Classic automatically if it cannot start; ' +
                   'if that would happen at every start, the game stays on Classic until you pick Modern here again.') }
      ]
   });
   SHPerfSettings.register({
      key: 'ui_gpu_raster', label: T('settings.ui_gpu_raster.label', 'Interface rendering'), restart: true, def: false,
      requires: { ui_host: true },
      running: function () { var g = uiStatusPart(2); return g === 'g' ? true : g === '-' ? false : undefined; },
      text: T('settings.ui_gpu_raster.text', 'Where the interface is drawn. Needs the Modern interface engine.'),
      options: [
         { value: false, label: T('settings.ui_gpu_raster.cpu', 'CPU'), ram: 0, vram: 0,
           text: T('settings.ui_gpu_raster.cpu_text',
                   'The interface is drawn on the processor and copied to the graphics card every frame. Works on ' +
                   'every graphics card.') },
         // measured 2026-11-18, 100 save at 2560x1440: host +295..305 MB private RAM (driver/GPU-process heaps),
         // host + game about +300 MB VRAM; CPU time no measurable difference.
         { value: true, label: T('settings.ui_gpu_raster.gpu', 'Graphics card'), ram: 300, vram: 300, measured: true,
           text: T('settings.ui_gpu_raster.gpu_text',
                   'The interface is drawn on the graphics card and handed to the game without copies through the ' +
                   'processor. Uses more RAM and video memory and did not lower processor use in our tests, so CPU is ' +
                   'the better choice for most players. On integrated graphics the video memory also comes from ' +
                   'system RAM. If the card or driver cannot do it, the game switches back to CPU by itself.') }
      ]
   });

   // (The "Memory use: Normal / More for speed" row was removed 2026-11-22, user, after the S4 scaling runs: no memory
   // lever paid on the 405 town. A saved mods.stonehearth.shperf_memory_mode stays in user_settings.json, unread.)
   var NO_STATUS = T('settings.no_status', 'shown with the Modern interface engine');
   var state = { saved: {}, pending: {}, status: null, timer: null, stockSaved: null, view: null };

   // "Multiplayer compression" (user decision 2026-11-22; System tab, our "Stonehearth Expanded" block): the zlib level of what
   // the game sends to the players who join your game (native\hook\net_zlib.h; single player compresses nothing).
   // Enhanced = level 6, the default; Standard = level 9, the base game. Both send the same game data: the joining player
   // unpacks it to the same bytes (docs\net_stream.md section 10). Saved as mods.stonehearth.shperf_net_compression
   // (6 / 9); the hook reads it at the next start and tells this page through .../netcomp: "z<level>" = what runs now.
   var netComp = { running: undefined };
   var netEntry = {
      key: 'net_compression', cfg: 'mods.stonehearth.shperf_net_compression', tab: 'system',
      label: T('settings.net_compression.label', 'Multiplayer compression'),
      restart: true, def: 6,
      savedAs: function (v) { return v === 9 ? 9 : 6; },   // like net_zlib.h parse_choice: only 9 is Standard
      running: function () { return netComp.running; },
      note: T('settings.net_compression.note',
              'Enhanced: when you host, about 3x less processor time per joined player and about 1.5 % more network ' +
              'data; players joining you need nothing. Standard is the base game. Needs a restart.'),
      text: T('settings.net_compression.text', 'How the game packs the data it sends to the players who join your game. Single player is not affected.'),
      options: [
         { value: 6, label: T('settings.net_compression.enhanced', 'Enhanced'), ram: 0, vram: 0,
           text: T('settings.net_compression.enhanced_text',
                   'When you host: about 3x less processor time per joined player for packing the game data, so the host keeps ' +
                   'up better; about 1.5 % more network data. Players joining you need nothing.') },
         { value: 9, label: T('settings.net_compression.standard', 'Standard'), ram: 0, vram: 0,
           text: T('settings.net_compression.standard_text', 'The base game\'s setting: slightly less network data, about 3x more processor time per joined player.') }
      ]
   };
   SHPerfSettings.register(netEntry);
   $.ajax({ url: '/stonehearth/ui/shperf_hook_only/netcomp', dataType: 'text', cache: false }).done(function (t) {
      var m = /^z(\d)$/.exec(String(t || ''));
      if (m && (+m[1] === 6 || +m[1] === 9)) netComp.running = +m[1];   // another level (forced in features.ini): the saved one counts
      if (state.$page) drawSettings(state.$page);
   });

   function cfgKey(e) { return e.cfg || 'shperf.' + e.key; }   // (e.cfg: an entry saved under its own config key)
   // A choice this PC cannot run (needsWindows10: the hook reports the Windows version through app.js,
   // App.shperfWindows10; Chromium 156 needs Windows 10 or later; blocked(): the entry's own reason). It is shown
   // greyed out with the reason, and a saved choice of it counts as the first choice (that is what the game runs: the
   // hook keeps Chrome 54 / Normal memory there).
   function optionBlocked(o) {
      if (o && o.blocked) { var why = o.blocked(); if (why) return why; }
      return o && o.needsWindows10 && window.App && App.shperfWindows10 === false ? T('settings.needs_windows10', 'needs Windows 10 or 11') : '';
   }
   function allowed(e, v) { return optionBlocked(optionOf(e, v)) ? e.options[0].value : v; }
   function current(e) { return allowed(e, state.pending.hasOwnProperty(e.key) ? state.pending[e.key] : state.saved[e.key]); }
   function entry(key) {
      for (var i = 0; i < SHPerfSettings.entries.length; i++) if (SHPerfSettings.entries[i].key === key) return SHPerfSettings.entries[i];
      return null;
   }
   function optionOf(e, v) {
      for (var i = 0; i < e.options.length; i++) if (e.options[i].value === v) return e.options[i];
      return e.options[0];
   }
   function available(e) {
      for (var k in (e.requires || {})) {
         var dep = entry(k);
         if (dep && current(dep) !== e.requires[k]) return false;
      }
      return true;
   }
   // Value that will be in effect after a restart (an unavailable setting falls back to its first choice).
   function effective(e) { return available(e) ? current(e) : e.options[0].value; }
   function effectiveSaved(e) {
      for (var k in (e.requires || {})) {
         var dep = entry(k);
         if (dep && allowed(dep, state.saved[k]) !== e.requires[k]) return e.options[0].value;
      }
      return allowed(e, state.saved[e.key]);
   }
   // What the game runs now (options that apply at the next start): the bars measure our options against this, so
   // a choice saved with OK keeps showing as a change until the restart.
   function running(e) {
      var r = e.running ? e.running() : undefined;
      return r === undefined ? effectiveSaved(e) : r;
   }

   // ------------------------------------------------------------------ memory model of every option on the tab
   // The game's own options, as getGraphicsConfig() returns them (stock and ACE settings.js). enable_shadows follows
   // shadow_quality, graphics_preset only moves the others, persistConfig is not an option.
   function t(key, fallback) {
      var s = window.i18n ? i18n.t(key) : '';
      return s && s !== key ? s : fallback;
   }
   var ON = T('settings.on', 'on'), OFF = T('settings.off', 'off');
   function onOff(v) { return v ? ON : OFF; }
   var STOCK = {
      use_high_quality: { label: function () { return t('stonehearth:ui.shell.settings.gfx_use_high_quality', 'Use Fallback Renderer'); },
                          fmt: function (v) { return v ? OFF : ON; } },   // the box is "use the fallback renderer"
      shadow_quality: { label: function () { return t('stonehearth:ui.shell.settings.gfx_shadows', 'Shadow Detail'); },
                        fmt: function (v) { return t('stonehearth:ui.shell.settings.shadow_' + v, String(v)); } },
      max_lights: { label: function () { return t('stonehearth:ui.shell.settings.gfx_max_lights', 'Maximum Number of Lights'); } },
      max_shadows: { label: function () { return t('stonehearth:ui.shell.settings.gfx_max_shadows', 'Maximum Number of Shadows'); } },
      draw_distance: { label: function () { return t('stonehearth:ui.shell.settings.gfx_drawdistance', 'Draw Distance'); } },
      msaa_samples: { label: function () { return t('stonehearth:ui.shell.settings.gfx_msaa', 'Enable Anti-Aliasing'); }, fmt: onOff },
      // (its box is hidden: app.js's one "Ambient occlusion" row, Off / Game default / Enhanced, sets it)
      enable_ssao: { label: function () { return T('settings.ambient_occlusion', 'Ambient occlusion'); }, fmt: onOff },
      enable_dynamic_icons: { label: function () { return t('stonehearth:ui.shell.settings.gfx_enable_dynamic_icons', 'Enable Speech Bubble Icons'); }, fmt: onOff },
      fullscreen: { label: function () { return t('stonehearth:ui.shell.settings.gfx_enable_fullscreen', 'Fullscreen'); }, fmt: onOff },
      enable_vsync: { label: function () { return t('stonehearth:ui.shell.settings.gfx_enable_vsync', 'Enable Vertical Sync'); }, fmt: onOff }
   };
   // Bytes per pixel of the 3D view's render targets (render_scale applies to them; numbers from the pipelines):
   // forward_postprocess.pipeline.xml (deferred, "high quality") <Setup>: GBuffers 4 x RGBA32F + depth = 68, Final,
   // Emissive and RGBA8_DepthAlias_Temp RGBA32F = 16 each, RGBA8_Water_Temp RGBA8 + depth = 8, RGBA8_Temp and
   // BlendWeights RGBA8 = 4 each (bloom and sky targets at 1/4 and 1/8 scale ~1 more, not scaled by the hook).
   // gfx.h adds ShperfAA (RGBA8) below 100 % and, for the fallback renderer, ShperfFwd (RGBA8 + depth) below 100 %.
   // (Global Illumination is gone: user decision 2026-11-20, play-test note 18; a gi_quality key, if still sent, is
   // listed as a change but costs nothing here.)
   var BPP_DEFERRED = 132, BPP_AA = 4, BPP_FWD = 8;
   // What every option on the tab costs (user, 2026-11-21: "the bars didn't move" for most options; play-test note 2).
   // - FORMULA: render buffers, computed above from the pipeline (estimates). A live switch cannot measure them: the
   //   driver keeps freed video memory with the game until it ends.
   // - TABLE: a cost per value, in MB against "off", each value 'measured' (one launch per value,
   //   tools\settings_cost_restart.ps1) or 'estimate'.
   //   shadow_quality (engine, decompile 2026-11-21: EngineConfig::setOption case 7 -> the renderer reallocates the
   //   sun's shadow cascade buffer; LightNode 0x128C5C0): the sun's cascade buffer is a depth buffer 2^(level+8) pixels
   //   square (512 at 1 ... 8192 at 5: 1 / 4 / 16 / 64 / 256 MiB), and every lamp that casts shadows gets its own map
   //   2^max(level+3, 6) square (64 at 1-3, 128 at 4, 256 at 5). Level 5 measured: video memory 1285 MB vs 964 / 968
   //   MB with shadows off (200 save, same point after loading; runs 20261120_175319 vs 173650 / 172640), RAM 6436 vs
   //   6043 / 6062 MB: +320 / +380 MB = the 256 MiB cascade + ~64 MB of lamp maps (that save's lamps). Levels 1-4 are
   //   that split scaled by the two buffer sizes (lamp maps 4 / 4 / 4 / 16 MB), RAM in the measured RAM / VRAM ratio.
   // - NO_MEMORY: allocates nothing by what it does (decompile / pipeline), with the reason shown in the hover list.
   //   The game's pipeline creates every render target up front (forward_postprocess <Setup>), so the stages these
   //   switch draw into buffers that exist anyway; the window is always created without multisampling (GLFW_SAMPLES 0).
   // Anything else: not measured yet (listed, adds nothing to the bars).
   var TABLE = {
      shadow_quality: { '0': { vram: 0, ram: 0, how: 'measured' }, '1': { vram: 5, ram: 6, how: 'estimate' },
                        '2': { vram: 8, ram: 10, how: 'estimate' }, '3': { vram: 20, ram: 24, how: 'estimate' },
                        '4': { vram: 80, ram: 95, how: 'estimate' }, '5': { vram: 320, ram: 380, how: 'measured' } }
   };
   var FORMULA = { use_high_quality: 1, render_scale: 1 };
   var FRAME_TIMING = T('settings.no_memory.frame_timing', 'frame timing only');
   var NO_MEMORY = {
      enable_vsync: FRAME_TIMING, fps_limit: FRAME_TIMING,
      max_lights: T('settings.no_memory.max_lights', 'how many lights are drawn; no buffers'),
      max_shadows: T('settings.no_memory.max_shadows', 'how many lamps draw their shadows; their maps exist anyway'),
      msaa_samples: T('settings.no_memory.msaa_samples', 'switches the edge-smoothing pass; its buffers always exist'),
      enable_ssao: T('settings.no_memory.enable_ssao', 'switches the ambient occlusion pass; its buffers always exist'),
      ao_quality: T('settings.no_memory.ao_quality', 'our shaders in the same pass; no new buffers'),
      enable_dynamic_icons: T('settings.no_memory.enable_dynamic_icons', 'icons only'),
      draw_distance: T('settings.no_memory.draw_distance', 'how far the camera draws; nothing is allocated for it'),
      fullscreen: T('settings.no_memory.fullscreen', 'window mode; the bars use the current window size'),
      particles: T('settings.no_memory.particles', 'fewer new particles; per-frame data only'),
      anim_mode: T('settings.no_memory.anim_mode', 'the same animation work on more threads')
   };
   var RENDER_BUFFERS = T('settings.why.render_buffers', 'render buffers at the window size');
   var WHY = { shadow_quality: T('settings.why.shadow_quality', 'from the shadow buffer sizes, scaled to the measured top level'),
               use_high_quality: RENDER_BUFFERS, render_scale: RENDER_BUFFERS };
   var WHY_MEASURED = T('settings.why.measured', 'one game start per value');
   function tableHas(key, v) { var m = TABLE[key]; return !!(m && m[String(v)]); }
   function measuredPair(key, a, b) { return tableHas(key, a) && tableHas(key, b) && TABLE[key][String(a)].how === 'measured' && TABLE[key][String(b)].how === 'measured'; }
   function kindOf(key, a, b) {
      if (TABLE[key]) return !(tableHas(key, a) && tableHas(key, b)) ? 'unknown' : measuredPair(key, a, b) ? 'measured' : 'estimate';
      return FORMULA[key] ? 'estimate' : NO_MEMORY[key] ? 'none' : 'unknown';
   }
   function whyOf(key, kind) { return kind === 'measured' ? WHY_MEASURED : kind === 'unknown' ? '' : NO_MEMORY[key] || WHY[key] || ''; }
   function MB(bytes) { return bytes / 1048576; }

   function memoryOf(c, ctx) {      // c = { stock: {..}, gfx: {..}, ours: {..} } -> { vram, ram } in MB
      var st = c.stock || {}, g = c.gfx || {}, px = ctx.px, r = { vram: 0, ram: 0 };
      var s = (g.render_scale || 100) / 100, s2 = s * s;
      if (st.use_high_quality !== false) {
         r.vram += MB(px * BPP_DEFERRED * s2);
         if (s < 1) r.vram += MB(px * BPP_AA * s2);
      } else if (s < 1) {
         r.vram += MB(px * BPP_FWD * s2);
      }
      $.each(TABLE, function (key, perValue) {
         var v = key in st ? st[key] : g[key], m = perValue[String(v)];
         if (m) { r.vram += m.vram || 0; r.ram += m.ram || 0; }
      });
      SHPerfSettings.entries.forEach(function (e) {
         if (!c.ours || !c.ours.hasOwnProperty(e.key)) return;
         var o = optionOf(e, c.ours[e.key]);
         r.vram += o.vram || 0;
         r.ram += o.ram || 0;
      });
      return r;
   }

   // Saved and chosen values of every option set on the tab.
   function readStock(view) {
      if (!view || typeof view.getGraphicsConfig !== 'function') return null;
      var now;
      try { now = view.getGraphicsConfig(false); } catch (err) { return null; }   // sliders not built yet
      if (!state.stockSaved && view.oldConfig) state.stockSaved = $.extend({}, view.oldConfig);
      if (!state.stockSaved) return null;
      return { saved: state.stockSaved, pending: now };
   }
   function readGfx(view) {
      try { return view && view._shperfGfxValues ? view._shperfGfxValues() : null; } catch (err) { return null; }
   }
   function readOurs() {   // ("saved" = the baseline: what runs now)
      var saved = {}, pending = {};
      SHPerfSettings.entries.forEach(function (e) { saved[e.key] = running(e); pending[e.key] = effective(e); });
      return { saved: saved, pending: pending };
   }
   function same(a, b) { return JSON.stringify(a) === JSON.stringify(b); }

   function screenPixels() {
      var r = window.devicePixelRatio || 1;   // the engine zooms the page to fit: CSS pixels x ratio = window pixels
      return Math.round(window.innerWidth * r) * Math.round(window.innerHeight * r);
   }

   // { vram, ram, changes: [{ label, from, to, vram, ram, kind: measured|estimate|unknown, restart }], estimate }
   function pending(view) {
      var stock = readStock(view), gfx = readGfx(view), ours = readOurs(), ctx = { px: screenPixels() };
      var saved = { stock: stock && stock.saved, gfx: gfx && gfx.saved, ours: ours.saved };
      var chosen = { stock: stock && stock.pending, gfx: gfx && gfx.pending, ours: ours.pending };
      // a change to or from a value the TABLE does not list adds nothing (shown as "not measured yet")
      $.each(TABLE, function (key) {
         $.each(['stock', 'gfx'], function (i, part) {
            var s = saved[part], c = chosen[part];
            if (s && c && key in s && key in c && !same(s[key], c[key]) && !(tableHas(key, s[key]) && tableHas(key, c[key]))) {
               chosen[part] = $.extend({}, c);
               chosen[part][key] = s[key];
            }
         });
      });
      var base = memoryOf(saved, ctx), after = memoryOf(chosen, ctx);
      var out = { vram: after.vram - base.vram, ram: after.ram - base.ram, changes: [], estimate: false };
      var one = function (part, key, label, from, to, kind, restart) {
         var c = $.extend(true, {}, saved);
         c[part] = $.extend({}, saved[part]);
         c[part][key] = chosen[part][key];
         if (part === 'stock' && key === 'shadow_quality') c.stock.enable_shadows = chosen.stock.enable_shadows;
         var m = memoryOf(c, ctx);
         out.changes.push({ part: part, label: label, from: from, to: to, vram: m.vram - base.vram, ram: m.ram - base.ram,
                            kind: kind, restart: !!restart, why: part === 'ours' ? '' : whyOf(key, kind) });
         if (kind === 'estimate' || kind === 'unknown') out.estimate = true;
      };
      if (stock) {
         $.each(STOCK, function (key, f) {
            if (!(key in stock.saved) || !(key in stock.pending) || same(stock.saved[key], stock.pending[key])) return;
            var fmt = f.fmt || String;
            one('stock', key, f.label(), fmt(stock.saved[key]), fmt(stock.pending[key]), kindOf(key, stock.saved[key], stock.pending[key]));
         });
      }
      if (gfx) {
         $.each(gfx.pending, function (key, v) {
            if (same(gfx.saved[key], v)) return;
            var text = function (x) {
               var list = gfx.choices && gfx.choices[key] || [];
               for (var i = 0; i < list.length; i++) if (list[i][0] === x) return String(list[i][1]);
               return String(x);
            };
            one('gfx', key, (gfx.labels && gfx.labels[key]) || key, text(gfx.saved[key]), text(v), kindOf(key, gfx.saved[key], v));
         });
      }
      SHPerfSettings.entries.forEach(function (e) {
         if (ours.saved[e.key] === ours.pending[e.key]) return;
         var a = optionOf(e, ours.saved[e.key]), b = optionOf(e, ours.pending[e.key]);
         var measured = (a.measured || (!a.vram && !a.ram)) && (b.measured || (!b.vram && !b.ram));
         one('ours', e.key, e.label, a.label, b.label, measured ? 'measured' : 'estimate', e.restart);
      });
      // the game's "force 32-bit" box (General tab) only applies at the next start; it has no memory cost here
      if (view && view.$ && view.$()) {
         var $f = view.$('#opt_force32bit');
         if ($f.length && view.get('force_32_bit') !== undefined && !!view.get('force_32_bit') !== $f.is(':checked')) {
            out.changes.push({ part: 'stock', label: $.trim(view.$('label[for="opt_force32bit"]').text()) || T('settings.force_32bit', 'Force 32-bit'),
                               from: onOff(view.get('force_32_bit')), to: onOff($f.is(':checked')), vram: 0, ram: 0,
                               kind: 'unknown', restart: true });
         }
      }
      return out;
   }

   // ------------------------------------------------------------------ drawing
   function fmt(mb) { return Math.abs(mb) >= 10240 ? (mb / 1024).toFixed(1) + ' GB' : Math.round(mb) + ' MB'; }
   function gb(mb) { return (mb / 1024).toFixed(1); }
   function signed(mb) { return (mb > 0 ? '+' : '−') + fmt(Math.abs(mb)); }
   function esc(text) { return $('<div></div>').text(text).html(); }
   function tooltip($el, title, text) {
      if (window.App && App.tooltipHelper && App.tooltipHelper.createTooltip && $.fn.tooltipster) {
         $el.tooltipster({ content: $(App.tooltipHelper.createTooltip(esc(title), esc(text), '')) });
      } else {
         $el.attr('title', title + ': ' + text);
      }
   }
   var KIND = { measured: T('settings.kind.measured', 'measured'), estimate: T('settings.kind.estimate', 'estimate'),
                none: T('settings.kind.none', 'uses no memory'), unknown: T('settings.kind.unknown', 'not measured yet') };
   var AFTER_RESTART = T('settings.after_restart', 'after a restart');
   // One line of HTML per pending change, the amount coloured (orange: more memory, green: memory freed).
   function deltaHtml(mb, estimate) {
      if (!mb) return '<span class="shperfTipZero">±0 MB</span>';
      return '<span class="' + (mb > 0 ? 'shperfTipUp' : 'shperfTipDown') + '">' + (estimate ? '≈' : '') + esc(signed(mb)) + '</span>';
   }
   function changeLinesHtml(p, fields) {
      return p.changes.map(function (c) {
         var amounts = fields.map(function (f) {
            return deltaHtml(c[f.key], c.kind === 'estimate') + (fields.length > 1 ? ' ' + f.name : '');
         }).join(', ');
         return esc(c.label + ': ' + c.from + ' → ' + c.to) + '&nbsp;&nbsp;' + amounts +
                ' <span class="shperfTipKind">(' + esc(KIND[c.kind] + (c.why ? ': ' + c.why : '') + (c.restart ? ', ' + AFTER_RESTART : '')) + ')</span>';
      });
   }

   // Hover text, built when the pointer arrives: the game's own tooltips (App.tooltipHelper.createDynamicTooltip). The
   // interface browser shows no native title tooltips in either engine, so plain title attributes never appeared.
   function hoverTip($el, key) {
      if (!(window.App && App.tooltipHelper && App.tooltipHelper.createDynamicTooltip && App.tooltipHelper.createTooltip && $.fn.tooltipster)) return;
      App.tooltipHelper.createDynamicTooltip($el, function () {
         var t = state.tips && state.tips[key];
         return t ? $(App.tooltipHelper.createTooltip(esc(t.title), '<div class="shperfTip">' + t.lines.join('<br>') + '</div>', '')) : null;
      });
   }

   // parts: [{ cls, label, value }], change: MB (or 0), total: bar end, budget: marker (0 = none)
   function drawBar($bar, parts, change, total, budget, o) {
      var $track = $bar.find('.shperfTrack');
      $track.find('.shperfSeg, .shperfMarker, .shperfSavingSeg').remove();
      var changeHtml = change ? ' (' + deltaHtml(change, o.estimate) + ')' : '';
      if (!total) {
         $bar.addClass('shperfNoData');
         $bar.find('.shperfValue').html(change ? esc(T('settings.bar.change', 'change')) + changeHtml + ', ' +
                                                 esc(T('settings.bar.live_use', 'live use __where__', { where: NO_STATUS }))
                                               : esc(o.waiting || NO_STATUS));
         return;
      }
      $bar.removeClass('shperfNoData');
      var used = 0;
      parts.forEach(function (p) {
         $('<div class="shperfSeg"></div>').addClass(p.cls).css('width', Math.max(0, 100 * p.value / total) + '%').appendTo($track);
         used += p.value;
      });
      if (change > 0) {          // more memory: orange, after what is used now (min-width in the .less keeps it visible)
         $('<div class="shperfSeg shperfPending"></div>').css('width', Math.min(100, 100 * change / total) + '%').appendTo($track);
      } else if (change < 0) {   // memory a change frees: green hatching over the end of what is used now
         var w = Math.min(used, -change);
         $('<div class="shperfSavingSeg"></div>').css({ right: (100 - 100 * used / total) + '%', width: 100 * w / total + '%' }).appendTo($track);
      }
      if (budget && budget < total) $('<div class="shperfMarker"></div>').css('left', 100 * budget / total + '%').appendTo($track);
      var after = used + change;
      // "2.5 / 8.0 GB (≈+465 MB)": what is used after the change, the whole, the change (≈: partly estimated)
      $bar.find('.shperfValue').html(o.text ? esc(o.text(used)) : esc(gb(after) + ' / ' + gb(total) + ' GB') + changeHtml);
      $bar.toggleClass('shperfOver', budget ? after > budget : after > total * 0.9);
   }

   function drawBars($root) {
      var s = state.status || {};
      var v = s.vram, r = s.ram, cpu = s.cpu;
      var p = pending(state.view);
      var none = T('settings.tip.no_changes',
                   'No pending changes. Pick another choice in any option on this tab to see here what it would cost: ' +
                   'orange = more memory, green = memory freed.');
      var liveUse = T('settings.tip.live_use_is', 'Live use is __where__.', { where: NO_STATUS });
      var VIDEO_MEMORY = T('settings.video_memory_lower', 'video memory'), RAM = T('settings.ram_lower', 'RAM');
      var memTip = function (title, now, key, name) {
         var lines = [];
         if (now) {
            var vals = { game: fmt(now.game_mb), ui: fmt(now.ui_mb), budget: fmt(now.budget_mb), total: fmt(now.total_mb) };
            lines.push(esc(now.budget_mb
               ? T('settings.tip.in_use_budget', 'In use now: game __game__, interface __ui__, budget Windows gives the game __budget__, total __total__.', vals)
               : T('settings.tip.in_use', 'In use now: game __game__, interface __ui__, total __total__.', vals)));
         } else {
            lines.push(esc(liveUse));
         }
         if (p.changes.length) { lines.push('<span class="shperfTipHead">' + esc(T('settings.tip.after_ok', 'After OK:')) + '</span>'); lines = lines.concat(changeLinesHtml(p, [{ key: key, name: name }])); }
         else lines.push(esc(none));
         return { title: title, lines: lines };
      };
      var GAME = T('settings.game', 'Game'), IFACE = T('settings.interface', 'Interface');
      state.tips = {
         vram: memTip(T('settings.video_memory', 'Video memory'), v, 'vram', VIDEO_MEMORY),
         ram: memTip(T('settings.memory_ram', 'Memory (RAM)'), r, 'ram', RAM),
         cpu: { title: T('settings.processor', 'Processor'),
                lines: [esc(cpu ? T('settings.tip.cpu_share',
                                    'Share of the whole processor (all __threads__ threads) over the last __seconds__ s: game __game__ %, ' +
                                    'interface __ui__ %. One fully busy thread is __one__ %.',
                                    { threads: cpu.threads, seconds: cpu.seconds, game: cpu.game_pct, ui: cpu.ui_pct, one: (100 / cpu.threads).toFixed(1) })
                                : liveUse),
                        esc(T('settings.tip.cpu_not_estimated', 'The options here are not estimated for the processor.'))] },
         changes: { title: T('settings.tip.pending_changes', 'Pending changes'),
                    lines: p.changes.length ? changeLinesHtml(p, [{ key: 'vram', name: VIDEO_MEMORY }, { key: 'ram', name: RAM }]) : [esc(none)] }
      };
      drawBar($root.find('#shperfVramBar'),
              v ? [{ cls: 'shperfGame', label: GAME, value: v.game_mb }, { cls: 'shperfUi', label: IFACE, value: v.ui_mb }] : [],
              p.vram, v ? v.total_mb : 0, v ? v.budget_mb : 0, { estimate: p.estimate });
      var ramParts = r ? [{ cls: 'shperfGame', label: GAME, value: r.game_mb }, { cls: 'shperfUi', label: IFACE, value: r.ui_mb }] : [];
      drawBar($root.find('#shperfRamBar'), ramParts, p.ram, r ? r.total_mb : 0, 0, { estimate: p.estimate });
      drawBar($root.find('#shperfCpuBar'),
              cpu ? [{ cls: 'shperfGame', label: GAME, value: cpu.game_pct }, { cls: 'shperfUi', label: IFACE, value: cpu.ui_pct }] : [],
              0, cpu ? 100 : 0, 0, {
                 waiting: !v ? NO_STATUS : s.hasOwnProperty('cpu') ? T('settings.bar.measuring', 'measuring…')
                                                                    : T('settings.bar.newer_host', 'needs a newer interface host'),
                 text: cpu ? function (used) { return T('settings.bar.cpu_value', '__pct__ % of __threads__ threads', { pct: Math.round(used), threads: cpu.threads }); } : null
              });
      $root.find('#shperfGpuName').text(v && v.gpu ? v.gpu + (v.integrated ? ' ' + T('settings.integrated_gpu', '(integrated: video memory is system RAM)') : '') : '');
      $root.find('#shperfLegend').toggle(!!v);
      $root.find('#shperfChanges').text(!p.changes.length ? '' : p.changes.length === 1
         ? T('settings.changes_one', '1 change (hover here or a bar for the list)')
         : T('settings.changes_other', '__n__ changes (hover here or a bar for the list)', { n: p.changes.length }));
   }
   function scheduleBars($root) {
      clearTimeout(state.barsTimer);
      state.barsTimer = setTimeout(function () { drawBars($root); }, 30);   // sliders update their value after the event
   }

   // Entries with tab 'system' (e.g. the Discord status, shperf_presence.js): a block at the end of the System tab, made
   // when the first such entry is known (entries may register after the window is built).
   function ensureSystemBlock(view) {
      if (state.$sysRows || !view || view.isDestroyed || view.isDestroying || !view.$()) return;
      if (!SHPerfSettings.entries.some(function (e) { return tabOf(e) === 'system'; })) return;
      var $sys = view.$('#systemTab');
      if (!$sys.length) return;
      // (no RAM bar here since "Memory use" was removed: no System-tab choice costs memory)
      var $b = $(
         '<div class="settingsBorder" id="shperfSysSettings">' +
         '  <h2>' + esc(T('settings.system_heading', 'Stonehearth Expanded')) + '</h2>' +
         '  <div id="shperfSysRows"></div>' +
         '  <div class="shperfRestartNote">' + esc(RESTART_NOTE) + '</div>' +
         '</div>');
      $sys.append($b).addClass('shperfTab');   // .shperfTab: the scroll area ends above OK / Cancel (shperf_settings.less)
      state.$sysBlock = $b;
      state.$sysRows = $b.find('#shperfSysRows');
   }

   function drawSettings($root) {
      ensureSystemBlock(state.view);
      var boxes = { graphics: $root.find('#shperfGfxRows').empty(), system: state.$sysRows ? state.$sysRows.empty() : null };
      SHPerfSettings.entries.forEach(function (e) {
         var $box = boxes[tabOf(e)] || boxes.graphics;
         var ok = available(e);
         var $row = $('<div class="setting shperfSetting"></div>').toggleClass('shperfDisabled', !ok).appendTo($box);
         var $label = $('<span class="shperfLabel"></span>').text(e.label).appendTo($row);
         tooltip($label, e.label, e.text + ' ' + e.options.map(function (o) { return o.label + ': ' + o.text; }).join(' ') +
                 (e.restart ? ' ' + RESTART_NOTE : ''));
         var $opts = $('<span class="shperfOptions"></span>').appendTo($row);
         e.options.forEach(function (o, i) {
            var id = 'shperf_' + e.key + '_' + i;
            var blocked = optionBlocked(o);
            var $in = $('<input type="radio">').attr({ id: id, name: 'shperf_' + e.key }).prop('checked', o.value === effective(e))
               .prop('disabled', !ok || !!blocked).appendTo($opts);
            var $l = $('<label></label>').attr('for', id).text(o.label).toggleClass('shperfOptBlocked', !!blocked).appendTo($opts);
            tooltip($l, e.label + ': ' + o.label, (blocked ? T('settings.not_available', 'Not available on this PC: __why__.', { why: blocked }) + ' ' : '') + o.text);
            $in.on('change', function () {
               if (!$in.is(':checked')) return;
               if (o.value === state.saved[e.key]) delete state.pending[e.key]; else state.pending[e.key] = o.value;
               radiant.call('radiant:play_sound', { 'track': 'stonehearth:sounds:ui:action_hover' });
               drawSettings($root);
            });
         });
         var blockedOpt = e.options.filter(function (o) { return !!optionBlocked(o); })[0];
         $('<span class="shperfCost"></span>').text(!ok ? T('settings.needs_modern', 'needs the Modern interface engine')
            : blockedOpt ? blockedOpt.label + ' ' + optionBlocked(blockedOpt) : '').appendTo($row);
         var note = e.note ? (typeof e.note === 'function' ? e.note() : e.note) : '';   // a hint line under the row
         if (note) $('<div class="shperfNote"></div>').text(note).appendTo($row);
      });
      var restartIn = function (tab) {
         return SHPerfSettings.entries.some(function (e) { return tabOf(e) === tab && e.restart && effective(e) !== running(e); });
      };
      $root.find('#shperfRestart').toggle(restartIn('graphics'));
      if (state.$sysBlock) state.$sysBlock.find('.shperfRestartNote').toggle(restartIn('system'));
      drawBars($root);
   }

   function loadStatus($root) {
      // Served by ShUiHost itself (Modern engine); the Classic engine has no such page -> bars say so.
      $.getJSON('/shperf/status').done(function (s) {
         state.status = s;
         drawBars($root);
         if (s && s.cpu === null && !state.cpuRetried) {   // CPU needs two samples: ask again soon, once
            state.cpuRetried = true;
            setTimeout(function () { loadStatus($root); }, 1000);
         }
      }).fail(function () { state.status = null; drawBars($root); });
   }

   function loadSaved($root) {
      var left = SHPerfSettings.entries.length;
      SHPerfSettings.entries.forEach(function (e) {
         var as = function (v) { return e.savedAs ? e.savedAs(v) : v; };   // (what the game really starts with)
         radiant.call('radiant:get_config', cfgKey(e)).done(function (o) {
            var v = o ? o[cfgKey(e)] : undefined;
            state.saved[e.key] = as((v === undefined || v === null) ? e.def : v);
         }).fail(function () {
            state.saved[e.key] = as(e.def);
         }).always(function () {
            if (--left === 0) drawSettings($root);
         });
      });
   }

   function bar(id, label) {
      return '<div class="shperfBar" id="' + id + '"><span class="shperfBarLabel">' + label + '</span>' +
             '<div class="shperfTrack"></div><span class="shperfValue"></span></div>';
   }

   function build(view) {
      if (view.isDestroyed || view.isDestroying || !view.$()) return;
      var $page = view.$('#graphicsTab');
      if (!$page.length || $page.find('#shperfGfxHeader').length) return;
      var $header = $(
         '<div id="shperfGfxHeader">' + bar('shperfVramBar', esc(T('settings.video_memory', 'Video memory'))) +
         bar('shperfRamBar', esc(T('settings.memory_ram', 'Memory (RAM)'))) + bar('shperfCpuBar', esc(T('settings.processor', 'Processor'))) +
         '  <div id="shperfHeaderFoot"><span id="shperfGpuName"></span>' +
         '    <span id="shperfLegend"><i class="shperfKey shperfGame"></i>' + esc(T('settings.legend.game', 'game')) +
         ' <i class="shperfKey shperfUi"></i>' + esc(T('settings.legend.interface', 'interface')) +
         ' <i class="shperfKey shperfPending"></i>' + esc(T('settings.legend.more', 'more')) +
         ' <i class="shperfKey shperfSavingKey"></i>' + esc(T('settings.legend.freed', 'freed')) +
         ' <i class="shperfKey shperfBudgetKey"></i>' + esc(T('settings.legend.budget', 'budget')) + '</span>' +
         '    <span id="shperfChanges"></span></div>' +
         '</div>');
      var $h2 = $page.children('h2').first();
      if ($h2.length) $h2.after($header); else $page.prepend($header);
      hoverTip($header.find('#shperfVramBar'), 'vram');
      hoverTip($header.find('#shperfRamBar'), 'ram');
      hoverTip($header.find('#shperfCpuBar'), 'cpu');
      hoverTip($header.find('#shperfChanges'), 'changes');
      var $block = $(
         '<div class="settingsBorder" id="shperfGfxSettings">' +
         '  <h2>' + esc(T('settings.interface_heading', 'Interface')) + '</h2>' +   // same heading style as the graphics options' "Expanded graphics" box
         '  <div id="shperfUiNow"></div>' +
         '  <div id="shperfGfxRows"></div>' +
         '  <div id="shperfRestart">' + esc(RESTART_NOTE) + '</div>' +
         '</div>');
      // What is running right now, if it is not what was chosen (app.js: the hook's uistatus code; user request
      // 2026-11-18: warn whenever the UI falls back to the original)
      // (true: "Windows older than 10" is shown on the greyed-out Modern choice instead)
      var now = (window.App && App.shperfUiStatusText) ? App.shperfUiStatusText(App.shperfUiStatus, true) : [];
      if (uiRetried) now = [T('settings.ui_retry_next_start', 'The Modern interface is tried again at the next start.')];
      $block.find('#shperfUiNow').text(now.join(' ')).toggle(now.length > 0);
      $page.append($block).addClass('shperfTab');   // .shperfTab: the scroll area ends above OK / Cancel (shperf_settings.less)
      // Keep "Interface" the last block: the graphics options (app.js _shperfGfx, "Expanded graphics") append their box
      // to the same tab a moment later (after a config read), and it belongs right under the game's own rows.
      if (window.MutationObserver) {
         if (state.observer) state.observer.disconnect();
         state.observer = new MutationObserver(function () {
            if ($page[0].lastElementChild !== $block[0]) $page.append($block);
         });
         state.observer.observe($page[0], { childList: true });
      }

      // (The header's opaque background is the window's own panel texture, from shperf_settings.less, so it follows the
      // kingdom's UI pack. It used to copy the nearest background-color, but windows have none: they are drawn with
      // panel.png, and the header stayed brown under Northern Alliance, play-test note 25.)
      // position: sticky needs Chrome 56+; the Classic engine (Chrome 54) gets the same effect by following scrollTop.
      if (!(window.CSS && CSS.supports && CSS.supports('position', 'sticky'))) {
         $header.addClass('shperfNoSticky');
         $page.on('scroll.shperf', function () {
            var el = $header[0], shift = parseInt(el.style.top, 10) || 0;
            var natural = el.offsetTop - shift;   // where the header sits unscrolled (offsetTop includes the shift)
            var pad = parseInt($(this).css('padding-top'), 10) || 0;
            $header.css('top', Math.max(0, this.scrollTop - natural + pad) + 'px');
         });
      }
      // Any option on the tab: redraw the bars. Sliders send slide / slidechange (also when a preset moves them by
      // script), boxes and radio buttons click / change.
      $page.on('click.shperfBars change.shperfBars slide.shperfBars slidechange.shperfBars', function () { scheduleBars($page); });

      state.view = view;
      state.$sysRows = null;   // (made for this window by drawSettings -> ensureSystemBlock)
      state.$sysBlock = null;
      state.pending = {};
      state.status = null;
      state.stockSaved = null;
      state.cpuRetried = false;
      loadSaved($page);
      drawBars($page);
      loadStatus($page);
      clearInterval(state.timer);
      state.timer = setInterval(function () {   // live numbers while the Settings window is open
         if (!$header.is(':visible')) return;
         if (state.status) loadStatus($page); else drawBars($page);   // (no status: the game's values may still arrive)
      }, 3000);
      setTimeout(function () { drawBars($page); }, 1500);   // the game's options are read asynchronously
      state.$header = $header;
      state.$page = $page;
   }

   function save() {
      SHPerfSettings.entries.forEach(function (e) {
         if (state.pending.hasOwnProperty(e.key)) {
            radiant.call('radiant:set_config', cfgKey(e), state.pending[e.key]);
            if (e.onSave) e.onSave(state.pending[e.key]);
            state.saved[e.key] = state.pending[e.key];   // the window is only hidden and may be shown again
         }
      });
      state.pending = {};
   }

   // After OK: the game's own confirm dialog (as for duplicate mods) if something only applies after a restart.
   function restartDialog(items) {
      if (!items.length || !window.App || !App.StonehearthConfirmView) return;
      var host = App.getCurrentScreenName && App.getCurrentScreenName() === 'game' && App.gameView ? App.gameView : App.shellView;
      if (!host) return;
      host.addView(App.StonehearthConfirmView, {
         title: T('settings.restart_dialog.title', 'Restart required'),
         message: esc(T('settings.restart_dialog.message', 'Game requires restart to apply changes:')) + '<br><br>' + items.map(esc).join('<br>'),
         buttons: [{ label: t('stonehearth:ui.shell.mods_menu.duplicates_dialog.ok', 'OK') }]
      });
   }

   // Is our hook running? App.shperfHookActive is set at startup by the patched app.js (_shperfBrand: the hook answers
   // /stonehearth/ui/shperf_hook_only/ping). Asked again here in case that answer is not in yet; the Modern engine's
   // own /shperf/status counts too (ui_brand=0). Without the hook both fail and nothing is added.
   var hookActive = false;
   function whenHookActive(done) {
      if (hookActive || (window.App && App.shperfHookActive)) { hookActive = true; done(); return; }
      var yes = function () { hookActive = true; done(); };
      $.ajax({ url: '/stonehearth/ui/shperf_hook_only/ping', dataType: 'text', cache: false }).done(yes).fail(function () {
         $.ajax({ url: '/shperf/status', dataType: 'json', cache: false }).done(yes);
      });
   }

   function hook() {
      if (!window.App || !App.SettingsView) { setTimeout(hook, 200); return; }  // load order: after settings.js
      App.SettingsView.reopen({
         didInsertElement: function () {
            this._super();
            var view = this;
            whenHookActive(function () {
               try { build(view); } catch (err) { console.error('shperf_settings: ' + err); }
            });
         },
         willDestroyElement: function () {
            clearInterval(state.timer);
            state.timer = null;
            if (state.observer) { state.observer.disconnect(); state.observer = null; }
            if (state.view === this) { state.view = null; state.$sysRows = null; state.$sysBlock = null; }
            return this._super.apply(this, arguments);
         },
         applySettings: function () {
            var restart = [];   // what this OK changes that only applies at the next start
            if (state.$header) {
               SHPerfSettings.entries.forEach(function (e) {
                  if (e.restart && effective(e) !== effectiveSaved(e)) restart.push(e.label + ': ' + optionOf(e, effective(e)).label);
               });
               try {
                  pending(this).changes.forEach(function (c) { if (c.restart && c.part === 'stock') restart.push(c.label + ': ' + c.to); });
               } catch (err) { console.error('shperf_settings: ' + err); }
            }
            save();
            var r = this._super.apply(this, arguments);
            if (state.$header && state.view === this) {
               // what the window shows now is saved (it is only hidden and may be shown again)
               try { state.stockSaved = this.getGraphicsConfig(false); } catch (err) { state.stockSaved = null; }
               if (state.$page) drawSettings(state.$page);
            }
            restartDialog(restart);
            return r;
         },
         cancel: function () {
            var r = this._super.apply(this, arguments);
            if (state.$page && state.view === this && !this.get('isVisible')) {   // closed without OK: drop our choices
               state.pending = {};
               drawSettings(state.$page);
            }
            return r;
         }
      });
   }
   hook();
})();

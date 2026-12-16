// Stonehearth Expanded - Steam Workshop item: only the "needs its launcher" pop-up and the main-menu button.
// MADE by launcher\tools\make_workshop_item.ps1 from patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js: do not edit
// here. With the launcher installed (its patched app.js sets App._shexpBakedUi) this copy does nothing: the launcher's
// own copy, baked into stonehearth.smod, handles the pop-ups, the ready signal and the link - except the update notice
// below, when that install is older than this copy.
if (!(window.App && window.App._shexpBakedUi)) {
// Stonehearth Expanded: launcher check, "ready" signal and main-menu link (docs\launcher_design.md sections 5, 8, 13).
// One source. Baked into stonehearth.smod as stonehearth/ui/stonehearth_expanded/launcher_check.js (patches\smod_add.txt, loaded by the
// patched app.js through _shexpBakedUi), and copied into the Steam Workshop item (packaging\workshop\stonehearth_expanded,
// made by launcher\tools\make_workshop_item.ps1 as ui/stonehearth_expanded_check.js inside a stand-down: with the
// launcher's app.js loaded that copy does nothing). The guard below also stops a second copy, so it runs once. Uses only
// stock UI APIs (works without our app.js).
//
//  - GET /stonehearth/ui/stonehearth_expanded_hook/version: answered by stonehearth_expanded.dll with its version; a 404 = no hook.
//    Asked ONCE per game process (sessionStorage keeps the answer over a page reload; a new process asks again), and
//    only when the title screen has been on screen for 1 s (or a loaded game for 5 s): nothing during start-up or a
//    save load. Without the hook the engine's shared JSON nodes are not protected (stock bug A1, the hook's json_fix),
//    so without it this page asks the engine as little as possible (launcher rerun 3, docs\launcher_vanilla_crash.md).
//  - Title screen, no hook: a pop-up in the game's own confirm dialog (once per start, never during a game):
//      A. Workshop copy, no Expanded install     -> "needs its launcher, a separate download"; Install (the download page)
//      B. baked copy (our app.js is active) only -> "the game was started without its launcher" (Steam's Play button)
//      C. hook older than this script expects    -> "parts don't match, update"; Update (the download page)
//    "Don't show again" is per version and case (user_settings.json stonehearth_expanded_launcher_warning, radiant:set_config, on the
//    click only). It is read with ONE radiant:get_config, after the title screen has been idle for 5 s and only while
//    it is still on screen (a load started meanwhile: no call, no pop-up this start). (The page's localStorage would
//    not do: the UI's profile is in memory, so it is gone when the game exits.)
//    "stonehearth_expanded_launcher_warning": "off" in user_settings.json never shows it (dev automation that runs the patched
//    smods without the hook).
//  - Title screen up (or a save loaded directly): GET .../ready (or .../ready/game) so the launcher can close.
//  - A small "Stonehearth Expanded" link to the download page (GitHub, the user's 2026-11-22 decision), right-aligned
//    under the title screen's About / Settings / Exit row (see addLink). The pages live only in LINKS and DOWNLOAD
//    below; an empty entry shows nothing (no URL is invented).
//  - The Workshop copy without an install (case A): a "Get Stonehearth Expanded" menu button joined to Mods, in the
//    menu's own style, to the download page, instead of the small link (see addMenuButton; user 2026-11-23, 2026-11-28).
(function() {
   if (!window.App || App._shexpLauncherCheck) { return; }
   App._shexpLauncherCheck = true;

   var EXPECTS = '1.1.3';                 // the stonehearth_expanded.dll version this script ships with
   var DISPLAY = '';                   // the name players see for EXPECTS (the launcher's Product.DisplayName; '' = the version)
   // The only place the download pages are written. github: the main page (menu link, "Get Stonehearth Expanded").
   // nexus: the Nexus Mods page exists but is not published yet - fill it in then; it adds a "Nexus Mods" button to
   // pop-ups A and C. Empty = no link, no button.
   var LINKS = { github: 'https://github.com/cybermp4/stonehearth_expanded', nexus: '' };
   // The download page (the Releases page: the newest launcher): the Workshop copy's menu button, pop-up A's
   // "Install" and pop-up C's "Update" open it through openUrl (the Steam overlay: no hook runs in case A, and C's hook
   // may not know the route). Not in LINKS: those are the pages the hook opens too (hook\test\open_url_test.cpp wants a
   // hook name for every LINKS entry).
   var DOWNLOAD = 'https://github.com/cybermp4/stonehearth_expanded/releases';
   // The hook's names for these pages (hook\src\open_url.h kLinks, same addresses; hook\test\open_url_test.cpp
   // checks that both lists match). Used by the version link only (openPage below); the pop-ups keep openUrl.
   var ROUTE_NAMES = { github: 'project_page' };
   var url = LINKS.github || LINKS.nexus || '';
   var baked = !!App._shexpBakedUi;          // only the patched app.js (installed by the launcher) has this

   // the hook's version, or null: asked once per game process, and not before checkHook() is called (see the watcher)
   var hookVersion = null;
   var hookChecked = null;
   var checkHook = function() {
      if (hookChecked) { return hookChecked; }
      hookChecked = $.Deferred();
      var cached = null;
      try { cached = window.sessionStorage.getItem('stonehearth_expanded_version'); } catch (e) { }
      if (cached) { hookVersion = cached === 'none' ? null : cached; hookChecked.resolve(); return hookChecked; }
      $.ajax({ url: '/stonehearth/ui/stonehearth_expanded_hook/version', dataType: 'text', cache: false })
         .done(function(v) { hookVersion = String(v || '').trim() || '?'; })
         .always(function() {
            try { window.sessionStorage.setItem('stonehearth_expanded_version', hookVersion || 'none'); } catch (e) { }
            hookChecked.resolve();
         });
      return hookChecked;
   };

   var nums = function(v) { return $.map(String(v || '').split(/[.-]/).slice(0, 3), function(x) { return parseInt(x, 10) || 0; }); };
   var older = function(a, b) {   // is version a older than b (major.minor.patch, suffixes ignored)?
      var x = nums(a), y = nums(b);
      for (var i = 0; i < 3; i++) { if ((x[i] || 0) !== (y[i] || 0)) { return (x[i] || 0) < (y[i] || 0); } }
      return false;
   };
   var openUrl = function(u) { if (u || url) { radiant.call('radiant:open_url_external', u || url); } };
   // The version link: in the player's default browser when our hook runs (GET .../open_url/<name>: the hook opens the
   // address it has for that name, hook\src\open_url.h; user 2026-11-23 "not open through steam"), else - or when
   // the hook has no such route (older hook: the request fails) or says "refused" / "fail" - openUrl (the Steam
   // overlay). "busy" (a link was opened less than 2 s ago): nothing more. Only when the hook is known to run, so
   // without it the page still makes no call of its own here.
   var routed = [];   // '<name> <reply>' / 'overlay' per click (tests read it: App._shexpLauncherLink.routed)
   var openPage = function() {
      var key = LINKS.github ? 'github' : 'nexus', name = ROUTE_NAMES[key];
      if (!url) { return; }
      if (!name || url !== LINKS[key] || !(hookVersion || App.shexpHookActive)) { routed.push('overlay'); openUrl(); return; }
      $.ajax({ url: '/stonehearth/ui/stonehearth_expanded_hook/open_url/' + name, dataType: 'text', cache: false })
         .done(function(r) {
            r = $.trim(String(r || ''));
            routed.push(name + ' ' + r);
            if (r !== 'ok' && r !== 'dry' && r !== 'busy') { openUrl(); }
         })
         .fail(function() { routed.push(name + ' failed'); openUrl(); });
   };
   var esc = function(s) { return $('<div></div>').text(s).html(); };
   // Our texts in the game's language when the launcher's app.js is there (stonehearthExpandedText, docs\translation.md),
   // else English (the Workshop copy runs without it). Key and English stay string literals (tools\make_expanded_locale.ps1).
   var T = function(key, english, values) {
      if (window.stonehearthExpandedText) { return window.stonehearthExpandedText(key, english, values); }
      return String(english).replace(/__([A-Za-z0-9_]+)__/g, function(m, k) { return values && values[k] !== undefined ? String(values[k]) : m; });
   };

   var readySent = false;
   var sendReady = function(kind) {
      if (readySent || !hookVersion) { return; }
      readySent = true;
      $.ajax({ url: '/stonehearth/ui/stonehearth_expanded_hook/ready' + (kind === 'game' ? '/game' : ''), dataType: 'text', cache: false });
   };

   // The link sits under the About / Settings / Exit row, right-aligned, as the last line of the title screen's own button
   // column (#controls): it moves with the column at every window size, and the bottom-left corner stays free for ACE's
   // version and "Support ACE!" lines (it was drawn over them at left 16px / bottom 12px: coordinator, 2026-11-22). Without
   // that column (a mod replaced the title screen) it goes to the bottom-right corner.
   // With Expanded running, the title screen's bottom-left block of title_corner.js (user's sketch 2026-11-23) has a line
   // for it (#shexpCornerVersion, just above ACE's text). title_corner.js draws the link there itself, at once, with the
   // version this file expects (user: "the stonehearth expanded text shows up late vs the ace text"), as soon as app.js's
   // start-up ping says the hook is there - no call of its own (section 20). The one hook check here then only puts the
   // hook's real version into it. The CEF/UI chat places the link since 2026-11-23 (docs\title_corner.md).
   // Without the hook but with the launcher's install (this baked copy: case B, e.g. Steam's plain Play), the link says so
   // instead of "Get Stonehearth Expanded" (user, beta 2 play test L10: it is installed, there is nothing to get), and a
   // click shows pop-up B's explanation (how to start it with Expanded) instead of the download page.
   var notRunning = function(version) { return !version && baked; };
   // (this build's version by its display name, "1.1"; any other version as it is: a mismatch stays visible)
   var shownVersion = function(version) { return version === EXPECTS && DISPLAY ? DISPLAY : version; };
   var linkText = function(version) {
      return version ? T('launcher_check.link_version', 'Stonehearth Expanded __version__', { version: shownVersion(version) })
           : notRunning(version) ? T('launcher_check.link_not_running', 'Stonehearth Expanded is installed but not running')
           : T('launcher_check.get', 'Get Stonehearth Expanded');
   };
   var makeLink = function(version) {
      return $('<a id="shexpLauncherLink" href="#"></a>')
         .text(linkText(version))
         .css({ 'font-family': 'groboldregular', 'font-size': '16px', 'line-height': '20px', color: '#ffc000', 'text-decoration': 'none',
                'text-shadow': '-1px -1px 0 #000, 1px -1px 0 #000, -1px 1px 0 #000, 1px 1px 0 #000, 0 2px 3px rgba(0,0,0,0.6)' })
         .on('click', function(e) { e.preventDefault(); if (notRunning(hookVersion)) { show('B'); } else { openPage(); } });
   };
   App._shexpLauncherLink = { make: makeLink, expects: EXPECTS, url: url, routed: routed };   // (title_corner.js; tests)

   // The Workshop copy without an install (case A: never the launcher's baked copy, never with the hook): a full-width
   // "Get Stonehearth Expanded" menu button right under the title screen's Mods button, to the download page (user
   // 2026-11-23; 2026-11-28: "under the mod button as a red button in the main menu", then "it has to match the other main
   // menu buttons and have yellow text ... touching the mod button similar to singleplayer and multiplayer"). It IS a menu
   // button: button.flat.last as Mods (the game's dark red flat button, yellow text, the menu's size, font, hover and
   // cursor; a new element, not a clone, so Ember's Mods action is not copied). Mods and the button form one group as
   // Singleplayer / Multiplayer do: the Mods row loses its bottom border and gap (as Singleplayer has none), the button
   // keeps .last's. It replaces the small link; without a Mods button (a mod replaced the title screen) the link stays.
   // Returns true when the button is there.
   // The title column does not scale with the window: at 1280x720 the stock column already ends at the bottom edge, so
   // with one more row it is scaled down from its top just enough to stay on screen (none at 1920x1080 without a save),
   // again on every window resize.
   var fitColumn = function() {
      var col = $('#titlescreen #controls');
      if (!col.length || !$('#shexpGetDiv').length) { return; }
      col.css({ transform: '', 'transform-origin': '' });
      var r = col[0].getBoundingClientRect(), room = window.innerHeight - r.top - 8;
      if (r.height > room && room > 100) { col.css({ transform: 'scale(' + (room / r.height).toFixed(3) + ')', 'transform-origin': 'top center' }); }
   };
   var addMenuButton = function() {
      if (baked || hookVersion) { return false; }
      if ($('#shexpGetDiv').length) { return true; }
      var mods = $('#titlescreen #modsDiv');
      if (!mods.length) { return false; }
      if (!$('#shexpGetStyle').length) {
         // the Mods row (Mods, and ACE's button beside it when ACE is on) as the top of the group: no bottom border, no gap,
         // as title.less draws Singleplayer above Multiplayer (button.flat 6 6 0 6 over button.flat.last 6 6 14 6). Three
         // ids: above title.less's "#titlescreen #controls button.last". vertical-align: ACE's inline-block Mods row would
         // otherwise keep a text descender's gap under it.
         $('<style id="shexpGetStyle"></style>').text(
            '#titlescreen #controls #modsDiv button.last { border-bottom-width: 0; margin-bottom: 0; vertical-align: top; }').appendTo('head');
      }
      var div = $('<div id="shexpGetDiv"></div>');
      var a = $('<a href="#"></a>').on('click', function(e) { e.preventDefault(); openUrl(DOWNLOAD); }).appendTo(div);
      $('<button id="shexpGetButton" class="flat last"></button>').text(T('launcher_check.get', 'Get Stonehearth Expanded')).appendTo(a);
      div.insertAfter(mods);
      fitColumn();
      $(window).off('resize.shexpGet').on('resize.shexpGet', fitColumn);
      return true;
   };
   var addLink = function() {
      if (addMenuButton()) { return; }   // the Workshop copy, case A: the menu button instead of this link
      if (!url || !$('#titlescreen').length) { return; }
      var drawn = $('#shexpLauncherLink');
      if (drawn.length) {   // drawn early by title_corner.js: now with the version the hook gave (the same, unless case C)
         if (hookVersion) { drawn.text(linkText(hookVersion)); }
         return;
      }
      var a = makeLink(hookVersion);
      var slot = $('#titlescreen #shexpCornerVersion');
      var column = $('#titlescreen #controls');
      if (slot.length) {
         a.css({ display: 'inline-block' }).appendTo(slot);
      } else if (column.length) {
         // display: table + margin-left: auto = as wide as its text, at the column's right edge (no wide click strip)
         a.css({ display: 'table', 'margin-left': 'auto', 'margin-right': '4px', 'margin-top': '-6px' }).appendTo(column);
      } else {
         a.css({ position: 'absolute', right: '16px', bottom: '12px', 'z-index': 3 }).appendTo('#titlescreen');
      }
   };

   var texts = function(kind) {   // [title, text] (a function: the texts are looked up when the pop-up shows)
      var v = { launcher: hookVersion || '?', mod: EXPECTS };
      if (kind === 'A') {
         return [T('launcher_check.a.title', 'Stonehearth Expanded needs its launcher'),
                 T('launcher_check.a.text',
                   'Stonehearth Expanded needs its launcher, a separate download. This Workshop item only shows this message. ' +
                   'Install the launcher and start the game with it.')];
      }
      // (the page cannot see the launcher's status when the hook is not running, so B names the possible causes. Since
      // beta 3 (A2) Steam's own Play runs Stonehearth Expanded too, through our Lua DLL: B means the hook did not load,
      // most often because Steam's "Verify integrity of game files" put the original files back)
      if (kind === 'B') {
         return [T('launcher_check.b.title', 'Stonehearth Expanded is not running'),
                 T('launcher_check.b.text',
                   'Stonehearth Expanded is installed but not running, so its fixes are off. Usually Steam\'s "Verify integrity ' +
                   'of game files" put the original files back: start the Stonehearth Expanded launcher and press PLAY. If it ' +
                   'keeps happening, an antivirus or Smart App Control may be blocking it. The launcher shows which.')];
      }
      return [T('launcher_check.c.title', 'Stonehearth Expanded parts don\'t match'),
              T('launcher_check.c.text',
                'Stonehearth Expanded parts don\'t match (launcher __launcher__, mod __mod__). Update the launcher. Until then, ' +
                'some features stay off.', v)];
   };
   var show = function(kind) {
      var title = texts(kind)[0];
      var text = texts(kind)[1];
      if (!url && kind !== 'B') { text += ' ' + T('launcher_check.search', 'Search for "Stonehearth Expanded" on Nexus Mods or GitHub.'); }
      var buttons = [];
      // the download button says only what it does (user 2026-11-28: "the pop up should simply just say 'install'"):
      // A "Install", C "Update", both to the download page; B (installed, started without the hook) has none
      if (kind === 'A') { buttons.push({ label: T('launcher_check.install', 'Install'), click: function() { openUrl(DOWNLOAD); } }); }
      if (kind === 'C') { buttons.push({ label: T('launcher_check.update', 'Update'), click: function() { openUrl(DOWNLOAD); } }); }
      if (LINKS.github && LINKS.nexus && kind !== 'B') { buttons.push({ label: 'Nexus Mods', click: function() { openUrl(LINKS.nexus); } }); }
      buttons.push({ label: T('launcher_check.dont_show_again', 'Don\'t show again'), click: function() { radiant.call('radiant:set_config', 'stonehearth_expanded_launcher_warning', EXPECTS + kind); } });
      buttons.push({ label: T('launcher_check.continue', 'Continue') });
      console.log('stonehearth_expanded: launcher check: ' + kind + ' (hook ' + (hookVersion || 'none') + ', script ' + EXPECTS + (baked ? ', baked' : ', mod copy') + ')');
      var container = App.shellView;
      if (App.StonehearthConfirmView && container && container.addView) {
         // the stock confirm dialog; the text goes in after rendering, not through i18n (a ':' would read as a namespace)
         var v = container.addView(App.StonehearthConfirmView, { title: '', message: '', buttons: buttons });
         Ember.run.scheduleOnce('afterRender', v, function() {
            if (this.$()) { this.$('.title').first().text(title); this.$('p').first().html(esc(text)); }
            // A's and C's three buttons may be wider than the stock dialog's one-line button row (562 px, white-space:
            // nowrap; with "Get Stonehearth Expanded" about 640 px, the right ones stuck out): they may wrap into two
            // centred rows. B (2 buttons) fits. (ShUiHost harness check 2026-11-23; translated labels are longer still)
            if (this.$() && kind !== 'B') { this.$('#buttons').css({ 'white-space': 'normal' }); }
         });
         return;
      }
      var box = $('<div id="shexpLauncherWarning"></div>').css({   // no confirm view (a mod replaced it): a plain black box
         position: 'fixed', top: '120px', left: '50%', transform: 'translateX(-50%)', 'z-index': 100000, width: '560px',
         padding: '16px', background: 'rgba(0, 0, 0, 0.85)', color: '#fff', 'text-align': 'center', 'font-size': '16px'
      });
      $('<div></div>').css({ color: '#ffc000', 'font-size': '24px', 'padding-bottom': '8px' }).text(title).appendTo(box);
      $('<div></div>').text(text).appendTo(box);
      var row = $('<div></div>').css({ 'padding-top': '12px' }).appendTo(box);
      $.each(buttons, function(i, b) {
         $('<button></button>').text(b.label).css({ margin: '0 6px' }).on('click', function() { if (b.click) { b.click(); } box.remove(); }).appendTo(row);
      });
      $('body').append(box);
   };

   // once per game start: a page reload (Quit to main menu) keeps sessionStorage, a new game process does not
   var session = function(key, set) {
      try { if (set) { window.sessionStorage.setItem(key, '1'); return true; } return window.sessionStorage.getItem(key) === '1'; }
      catch (e) { return false; }
   };
   var warned = false;
   var maybeWarn = function() {
      if (warned || session('stonehearth_expanded_launcher_check_shown')) { return; }
      warned = true;
      var kind = !hookVersion ? (baked ? 'B' : 'A') : (hookVersion !== '?' && older(hookVersion, EXPECTS) ? 'C' : null);
      if (!kind) { return; }
      if (!titleUp()) { return; }   // the player has left the title screen (a load started): no call, no pop-up this start
      radiant.call('radiant:get_config', 'stonehearth_expanded_launcher_warning')
         .done(function(o) {
            var w = o && o.stonehearth_expanded_launcher_warning;
            if (w !== 'off' && w !== EXPECTS + kind) { session('stonehearth_expanded_launcher_check_shown', true); show(kind); }
         });
         // no answer: no pop-up (a test harness without the game's settings, or the call failed)
   };

   // One watcher, up to 10 minutes (a start to the title takes 45-51 s with ACE on the dev PC, longer on slow PCs). It
   // only looks at the page (no engine call) until:
   //  - the title screen is really on screen (visible, with a size): 1 s for the first frames, then the hook check ->
   //    /ready (hook only), the menu link, and the pop-up check 5 s after the title screen came up (4 s later);
   //  - or the game screen is visible without a title screen (a save loaded directly: MP join, auto-load): 5 s later the
   //    hook check -> /ready/game (hook only).
   var titleUp = function() { var t = $('#titlescreen'); return t.length > 0 && t.is(':visible') && t.width() > 0 && t.height() > 0; };
   var gameUp = function() {
      if (typeof App.getCurrentScreenName === 'function') { return App.getCurrentScreenName() === 'game'; }
      return !!(App.gameView && App.gameView.$() && App.gameView.$().is(':visible'));
   };
   var watching = false, settled = false;
   var watch = function() {
      if (watching || settled) { return; }
      watching = true;
      var tries = 0;
      var poll = function() {
         if (titleUp()) {
            settled = true;
            setTimeout(function() {
               // gone again within 1 s (a load started): watch on, for the game screen (then /ready/game)
               if (!titleUp()) { settled = false; watching = false; watch(); return; }
               checkHook().then(function() { sendReady('menu'); addLink(); setTimeout(maybeWarn, 4000); });
            }, 1000);
            return;
         }
         if (gameUp()) { settled = true; setTimeout(function() { checkHook().then(function() { sendReady('game'); }); }, 5000); return; }
         if (++tries < 2400) { setTimeout(poll, 250); } else { watching = false; }
      };
      poll();
   };
   if (App.StonehearthTitleScreenView) {
      App.StonehearthTitleScreenView.reopen({
         didInsertElement: function() {
            this._super.apply(this, arguments);
            Ember.run.scheduleOnce('afterRender', this, watch);
         }
      });
   }
   if (typeof App.waitForGameLoad === 'function' && App.waitForGameLoad()) { App.waitForGameLoad().then(watch); } else { watch(); }
})();
} else if (!window.App._shexpUpdateNotice) {
// The installed Expanded is older than this Workshop copy: "a new update is available", once per game start, on the
// title screen, never during a game. It reads the version the installed copy already asked the hook for (sessionStorage,
// no extra request), waits until the title screen has been up for 7 s (after the installed copy's own pop-up, if any:
// then nothing this start), one radiant:get_config. "Don't show again" is per version (user_settings.json
// stonehearth_expanded_update_notice). English only: the installed copy's texts do not know it.
window.App._shexpUpdateNotice = true;
(function() {
   var NEWEST = '1.1.3', NAME = '1.1.3', PAGE = 'https://github.com/cybermp4/stonehearth_expanded/releases', KEY = 'stonehearth_expanded_update_notice';
   var parse = function(v) { var m = /^(\d+)\.(\d+)\.(\d+)(-[0-9A-Za-z.]+)?$/.exec(String(v || '')); return m ? [+m[1], +m[2], +m[3], m[4] || ''] : null; };
   var older = function(a, b) {   // is a older than b? a pre-release (1.0.0-beta4) is older than its release (1.0.0)
      var x = parse(a), y = parse(b), i;
      if (!x || !y) { return false; }
      for (i = 0; i < 3; i++) { if (x[i] !== y[i]) { return x[i] < y[i]; } }
      return x[3] !== '' && y[3] === '';
   };
   var stored = function(k) { try { return window.sessionStorage.getItem(k); } catch (e) { return null; } };
   var titleUp = function() { var t = $('#titlescreen'); return t.length > 0 && t.is(':visible') && t.width() > 0 && t.height() > 0; };
   var show = function(have) {
      var title = 'A new update of Stonehearth Expanded is available';
      var text = 'Stonehearth Expanded ' + NAME + ' is out (you have ' + have + '). Download it from the release page and ' +
                 'install it with its launcher.';
      var buttons = [{ label: 'Release page', click: function() { radiant.call('radiant:open_url_external', PAGE); } },
                     { label: 'Don\'t show again', click: function() { radiant.call('radiant:set_config', KEY, NEWEST); } },
                     { label: 'Continue' }];
      console.log('stonehearth_expanded: launcher check: U (installed ' + have + ', newest ' + NEWEST + ')');
      var container = App.shellView;
      if (!(App.StonehearthConfirmView && container && container.addView)) { return; }
      var v = container.addView(App.StonehearthConfirmView, { title: '', message: '', buttons: buttons });
      Ember.run.scheduleOnce('afterRender', v, function() {
         if (this.$()) { this.$('.title').first().text(title); this.$('p').first().text(text); this.$('#buttons').css({ 'white-space': 'normal' }); }
      });
   };
   if (stored('stonehearth_expanded_update_notice_shown') === '1') { return; }   // (a page reload in the same game process)
   var tries = 0;
   var poll = function() {
      if (!titleUp()) { if (++tries < 600) { setTimeout(poll, 1000); } return; }   // up to 10 minutes to the title screen
      setTimeout(function() {
         if (!titleUp() || stored('stonehearth_expanded_launcher_check_shown') === '1') { return; }   // left it / another pop-up
         var have = stored('stonehearth_expanded_version');
         if (!have || !older(have, NEWEST)) { return; }
         radiant.call('radiant:get_config', KEY).done(function(o) {
            var w = o && o[KEY];
            if (w === NEWEST || !titleUp()) { return; }
            try { window.sessionStorage.setItem('stonehearth_expanded_update_notice_shown', '1'); } catch (e) { }
            show(have);
         });
      }, 7000);
   };
   poll();
})();}

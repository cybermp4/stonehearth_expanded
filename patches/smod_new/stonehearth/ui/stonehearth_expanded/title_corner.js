// Stonehearth Expanded: the title screen's bottom-left corner and the Workshop half of the Mods button (the user's
// sketch 2026-11-23, assets\main_menu\README.md; docs\title_corner.md). Baked into stonehearth.smod as
// stonehearth/ui/stonehearth_expanded/title_corner.js + .less (patches\smod_add.txt), loaded by the patched app.js (_shexpBakedUi).
// Expanded only: nothing happens unless our hook runs (never in "Play without Expanded", where the stock files run, and
// not after Steam's Play button, case B). It sends no call of its own to find out (without the hook the page asks the
// engine as little as possible: docs\launcher_design.md section 20): app.js's start-up ping (App.shexpHookActive) or
// launcher_check.js's one version check (sessionStorage 'stonehearth_expanded_version') tell it.
//  - Bottom left, where ACE shows its version text (#aceVersionInfo, left 20 / bottom 20), one block #shexpCorner:
//      line 1: the link icons (user 2026-12-13, as the launcher's main page: Steam - Discord - GitHub - Ko-fi, the
//              game's grey stone button with the logo on it, a hover text each, all four the same colour);
//      line 2: our version link (#shexpLauncherLink, launcher_check.js's link, drawn here at once with the version that
//              file expects, so it comes with ACE's text and not a few seconds later; launcher_check.js's check then
//              puts the hook's real version in), 30 px in #97ffdc here (user 2026-12-13 / -14; ACE's version line is 32 px);
//      the box under it: [logo icon][ACE's text], all the time. The icon changes every 30 s: Ko-fi (ACE's Ko-fi) /
//      Discord (ACE's Discord), each with its tooltip and link. Without ACE's text the box is empty.
//      (Until 1.1.0 a Discord banner and a Ko-fi banner took the box's place 30 s each: removed, user 2026-12-13
//      "remove the banners and keep only the ace one"; the link icons above carry those links now.)
//  - Mods button: left half "Mods" (stock), right half "Workshop" (the stock Mods screen's own "browse the Workshop":
//    stonehearth.mod activate_overlay_to_workshop_command, the Steam overlay's Workshop page for the game). With the
//    engine's ACE toggle button in the row as well: three buttons, as the About / Settings / Exit row.
// Links open in the player's default browser through the hook (user 2026-11-23: "not open through steam"; see open()
// below), else in the Steam overlay's browser as before (radiant:open_url_external). The Workshop half stays in Steam.
// Tests: App._shexpTitleCorner.clock = function () { return ms; } (a fake clock), .update(), .state().
(function () {
   if (!window.App || App._shexpTitleCorner) { return; }

   // The only place the corner's links are written.
   var LINKS = {
      aceKofi: 'https://ko-fi.com/stonehearth_ace',           // the icon's Ko-fi (ACE's)
      aceDiscord: 'https://discord.gg/JunvKqqRKc',            // the icon's Discord (ACE's)
      steam: 'https://steamcommunity.com/id/Cyber_mp4/myworkshopfiles/?appid=253250',   // link icon: the author's other mods
      discord: 'https://discord.com/invite/GmRGnuyyxT',       // link icon: the project's Discord
      github: 'https://github.com/cybermp4/stonehearth_expanded',   // link icon: the project on GitHub
      kofi: 'https://ko-fi.com/projectcyber'                  // link icon: the project's own Ko-fi
   };
   // The hook's names for these links (hook\src\open_url.h kLinks, where the hook keeps the same addresses; the
   // offline test hook\test\open_url_test.cpp checks that both lists match).
   var ROUTE_NAMES = { aceKofi: 'ace_kofi', aceDiscord: 'ace_discord', steam: 'project_steam', discord: 'project_discord',
                       github: 'project_page', kofi: 'project_kofi' };   // (github: the version line's address, one hook name)
   var IMG = '/stonehearth/ui/stonehearth_expanded/images/';
   var ICON_MS = 30000;
   // the link icons' pictures: the marks in their logos' colours (user 2026-12-14), as in the launcher (assets\links)
   var linkImg = function (key) { return 'url(' + IMG + 'link_' + key + '.png)'; };
   var VERSION_CSS = { 'font-size': '30px', 'line-height': '34px', color: '#97ffdc' };   // our version line here (user 2026-12-13; 26 px "larger" 12-14, then 30 px)

   // Our texts in the game's language (app.js stonehearthExpandedText, docs\translation.md), else the English here.
   var T = function (key, english, values) {
      if (window.stonehearthExpandedText) { return window.stonehearthExpandedText(key, english, values); }
      return String(english).replace(/__([A-Za-z0-9_]+)__/g, function (m, k) { return values && values[k] !== undefined ? String(values[k]) : m; });
   };
   var esc = function (s) { return $('<div></div>').text(s).html(); };

   var C = App._shexpTitleCorner = {
      clock: function () { return Date.now(); },
      opened: [],          // links opened from the corner (tests read it)
      routed: [],          // '<name> <the hook's reply>' / '<key> overlay' per link click (tests read it)
      build: null, update: null, state: null
   };
   // A link opens in the player's default browser: GET .../open_url/<name>, and the hook opens the address IT has for
   // that name (hook\src\open_url.h; the page never sends an address). Its reply: "ok" (opened), "dry" (test run),
   // "busy" (a link was opened less than 2 s ago: nothing more). The Steam overlay (radiant:open_url_external, as before)
   // when the hook does not run, has no such route (an older hook: the request fails) or says "refused" / "fail".
   var ROUTE = '/stonehearth/ui/stonehearth_expanded_hook/open_url/';
   var overlay = function (u) { radiant.call('radiant:open_url_external', u); };
   var open = function (key) {
      var u = LINKS[key], name = ROUTE_NAMES[key];
      if (!u) { return; }
      C.opened.push(u);
      if (!name || hookState() !== 'yes') { C.routed.push(key + ' overlay'); overlay(u); return; }
      $.ajax({ url: ROUTE + name, dataType: 'text', cache: false })
         .done(function (r) {
            r = $.trim(String(r || ''));
            C.routed.push(name + ' ' + r);
            if (r !== 'ok' && r !== 'dry' && r !== 'busy') { overlay(u); }
         })
         .fail(function () { C.routed.push(name + ' failed'); overlay(u); });
   };
   var s = null;           // the corner of the title screen on show: { $t, $c, $links, $version, $box, $icon, $ace, start, ... }

   // Does our hook run? Only from what the page already knows (no call): launcher_check.js's answer, kept in
   // sessionStorage 'stonehearth_expanded_version' ('none' = no hook; set once per game process, after the title screen has been up
   // 1 s), or app.js's start-up ping (App.shexpHookActive, ui_brand). 'yes' / 'no' / 'unknown'.
   var hookState = function () {
      var cached = null;
      try { cached = window.sessionStorage.getItem('stonehearth_expanded_version'); } catch (e) { }
      if (cached) { return cached === 'none' ? 'no' : 'yes'; }
      return App.shexpHookActive ? 'yes' : 'unknown';
   };
   var hookVersion = function () {   // what the version line says first
      var cached = null;
      try { cached = window.sessionStorage.getItem('stonehearth_expanded_version'); } catch (e) { }
      if (cached && cached !== 'none') { return cached; }
      return App._shexpLauncherLink ? App._shexpLauncherLink.expects : null;
   };
   // go() once the hook is known to run, for this title screen; it only looks at the page (every 250 ms, 2 minutes)
   var whenHook = function (view, go) {
      var tries = 0;
      var look = function () {
         if (view.isDestroyed || view.isDestroying || !view.$()) { return; }
         var h = hookState();
         if (h === 'yes') { go(); return; }
         if (h === 'no' || ++tries > 480) { return; }
         setTimeout(look, 250);
      };
      look();
   };

   // What the corner shows at t ms after it was built: { show: 'ace' | 'none', icon: 'kofi' | 'discord' | null }
   var phaseAt = function (t, withAce) {
      t = Math.max(0, t);
      if (!withAce) { return { show: 'none', icon: null }; }
      return { show: 'ace', icon: Math.floor(t / ICON_MS) % 2 === 0 ? 'kofi' : 'discord' };
   };
   var ICONS = {
      // (user 2026-11-23: the icon's hover names ACE, like the Discord one)
      kofi: { img: 'kofi_icon.png', link: 'aceKofi', tip: function () { return T('title_corner.kofi_tooltip', 'Click to support ACE on Ko-fi!'); } },
      discord: { img: 'discord_icon.png', link: 'aceDiscord', tip: function () { return T('title_corner.discord_tooltip', 'Click to join the ACE Discord!'); } }
   };
   // the link icons, in this order (user 2026-12-13); the hover texts are the launcher's
   var LINK_ICONS = [
      { key: 'steam', tip: function () { return T('title_corner.link_steam', 'Other mods by Cyber'); } },
      { key: 'discord', tip: function () { return T('title_corner.link_discord', 'Stonehearth Expanded Discord'); } },
      { key: 'github', tip: function () { return T('title_corner.link_github', 'Stonehearth Expanded on GitHub'); } },
      { key: 'kofi', tip: function () { return T('title_corner.link_kofi', 'Support the Project on Ko-fi'); } }
   ];

   // our version link into its line: drawn here at once (launcher_check.js's own link, its text and click), or moved
   // here if launcher_check.js made it first
   var placeLink = function () {
      if (!s) { return; }
      var a = $('#shexpLauncherLink');
      var L = App._shexpLauncherLink;
      if (!a.length && L && L.url) {
         L.make(hookVersion()).css({ display: 'inline-block' }).css(VERSION_CSS).appendTo(s.$version);
         return;
      }
      if (a.length && !a.parent().is(s.$version)) {
         a.css({ display: 'inline-block', 'margin-left': '0', 'margin-right': '0', 'margin-top': '0', position: '', right: '', bottom: '' })
          .css(VERSION_CSS).appendTo(s.$version);
      }
   };

   // the Mods button's Workshop half
   var addWorkshop = function () {
      if (!s) { return; }
      var $div = s.$t.find('#modsDiv'), $mods = s.$t.find('#modsButton');
      if (!$div.length || !$mods.length || $div.find('#shexpWorkshopButton').length) { return; }
      var $a = $('<a href="#" id="shexpWorkshopLink"></a>');
      $('<button id="shexpWorkshopButton" class="flat last"></button>').text(T('title_corner.workshop', 'Workshop')).appendTo($a);
      $a.on('click', function (e) {
         e.preventDefault();
         C.opened.push('workshop');
         radiant.call_obj('stonehearth.mod', 'activate_overlay_to_workshop_command');
      });
      var $modsA = $mods.closest('a');
      ($modsA.length ? $modsA : $mods).after($a).after(document.createTextNode(' '));   // (the space: the gap the About row has)
      $div.addClass('shexpWorkshopRow');
   };

   var update = function () {
      if (!s) { return; }
      if (!s.$c.closest('body').length) { stop(); return; }
      placeLink();
      // the engine's ACE toggle in the Mods row (title.js _setupACEButton): then three buttons in that row. Workshop's
      // smaller text there makes its button lower: it takes the Mods button's height (whatever the UI pack's font)
      var three = s.$t.find('#modsButton').hasClass('aceActive');
      s.$t.find('#modsDiv').toggleClass('shexpWithAce', three);
      var mh = s.$t.find('#modsButton').outerHeight();
      s.$t.find('#shexpWorkshopButton').css('height', three && mh > 20 ? mh + 'px' : '');
      // ACE's text arrives after a call: the box (icon + text) shows once it is there
      var withAce = s.$ace.find('#aceVersionInfo').length > 0;
      var p = phaseAt(C.clock() - s.start, withAce);
      s.phase = p;
      s.$c.toggleClass('shexpNoAce', !withAce);
      // never wider than the room left of the title screen's button column
      var $controls = s.$t.find('#controls');
      var room = $controls.length ? $controls.offset().left - s.$c.offset().left - 30 : 0;
      s.$c.css('max-width', room > 100 ? room + 'px' : '');
      if (p.icon && s.iconKind !== p.icon) {
         s.iconKind = p.icon;
         s.$icon.css('background-image', 'url(' + IMG + ICONS[p.icon].img + ')');
      }
   };
   var stop = function () {
      if (s && s.timer) { clearInterval(s.timer); }
      s = null;
   };

   var build = function ($t) {
      if (!$t || !$t.length || $t.find('#shexpCorner').length) { return; }
      stop();
      var $c = $('<div id="shexpCorner"><div id="shexpCornerLinks"></div><div id="shexpCornerVersion"></div><div id="shexpCornerBox">' +
                 '<div id="shexpCornerIcon"></div><div id="shexpCornerAce"></div></div></div>');
      $t.append($c);
      s = { $t: $t, $c: $c, $links: $c.find('#shexpCornerLinks'), $version: $c.find('#shexpCornerVersion'), $box: $c.find('#shexpCornerBox'),
            $icon: $c.find('#shexpCornerIcon'), $ace: $c.find('#shexpCornerAce'),
            start: C.clock(), phase: null, iconKind: null };
      var $aceText = $t.find('#aceVersionInfo');
      if ($aceText.length) { $aceText.appendTo(s.$ace); }   // ACE's own element (its bindings live inside it)
      var cur = s;
      var tips = App.tooltipHelper && App.tooltipHelper.createDynamicTooltip && App.tooltipHelper.createTooltip && $.fn.tooltipster;
      s.$icon.on('click', function () { var i = ICONS[cur.iconKind]; if (i) { open(i.link); } });
      if (tips) {
         App.tooltipHelper.createDynamicTooltip(s.$icon, function () {
            var i = ICONS[cur.iconKind];
            return i ? $(App.tooltipHelper.createTooltip(null, esc(i.tip()))) : null;
         });
      }
      // the link icons: the stone tile (the game's grey button art, title_corner.less) with the logo inside
      $.each(LINK_ICONS, function (n, li) {
         var $tile = $('<div class="shexpLinkTile"></div>').attr('data-link', li.key).appendTo(s.$links);
         $('<div class="shexpLinkLogo"></div>').css('background-image', linkImg(li.key)).appendTo($tile);
         $tile.on('click', function () { open(li.key); });
         if (tips) { App.tooltipHelper.createDynamicTooltip($tile, function () { return $(App.tooltipHelper.createTooltip(null, esc(li.tip()))); }); }
      });
      addWorkshop();
      update();
      s.builtAt = Date.now();   // (tests: the version line is there from the start)
      s.linkAtBuild = $('#shexpLauncherLink').parent().is(s.$version);
      s.timer = setInterval(update, 1000);
   };

   C.build = function () { build($('#titlescreen')); };
   C.update = update;
   C.restart = function () { if (s) { s.start = C.clock(); update(); } };   // (tests: the cycle from its start)
   C.phaseAt = phaseAt;
   C.state = function () {
      if (!s) { return null; }
      var i = ICONS[s.iconKind];
      return { show: s.phase && s.phase.show, icon: s.phase && s.phase.icon, iconImg: s.$icon.css('background-image'),
               tooltip: s.phase && s.phase.icon && i ? i.tip() : '',
               links: s.$links.find('.shexpLinkTile').map(function () { return $(this).attr('data-link'); }).get(),
               linkTips: $.map(LINK_ICONS, function (li) { return li.tip(); }),
               withAce: s.$ace.find('#aceVersionInfo').length > 0, builtAt: s.builtAt, linkAtBuild: s.linkAtBuild };
   };
   C.hookState = hookState;

   // a title screen already up (this file loaded late): build it as soon as the hook is known
   if ($('#titlescreen').length) {
      whenHook({ $: function () { return $('#titlescreen'); } }, function () { build($('#titlescreen')); });
   }
   if (App.StonehearthTitleScreenView) {
      App.StonehearthTitleScreenView.reopen({
         didInsertElement: function () {
            this._super.apply(this, arguments);
            var view = this;
            Ember.run.scheduleOnce('afterRender', view, function () {
               whenHook(view, function () { build(view.$('#titlescreen')); });
            });
         },
         willDestroyElement: function () {
            stop();
            return this._super.apply(this, arguments);
         }
      });
   }
})();

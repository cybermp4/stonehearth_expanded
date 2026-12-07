// launcher\test\launcher_check_js_test.js - offline test of the title-screen pop-up scripts, run by offline_test.ps1 under
// Windows' own script engine (cscript, Chakra): the Steam Workshop copy (packaging\workshop\stonehearth_expanded\ui\
// stonehearth_expanded_check.js, made by launcher\tools\make_workshop_item.ps1) and the launcher's baked copy
// (patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js), loaded in the game's order (mod scripts first, then the
// baked one) against stubbed game objects, on a fake clock. No game, no network.
// Args: <workshop.js> <baked.js> <case>
//   stock      no launcher install (stock app.js, no hook), the Workshop item subscribed: pop-up A (Install), the
//              "Get Stonehearth Expanded" menu button under Mods (no small link)
//   stocknomods  stock, but a mod replaced the title screen's Mods button: the small "Get" link instead of the button
//   nohook     launcher installed (patched app.js), started without the hook (Steam's Play): the Workshop copy stays
//              out, the baked one shows B
//   older      launcher installed, hook older than the script: the Workshop copy stays out, the baked one shows C
//   same       launcher installed, matching hook: no pop-up, the ready signal, the link with the version
//   reload     nohook, then the page loads again in the same game process (Quit to main menu): nothing is asked again
//   quickload  nohook, the player leaves the title screen 2 s after it came up (a load): no config call, no pop-up
// Every case: nothing reaches the engine (no request, no radiant.call) before the title screen is up; the hook check
// comes 1 s or more after it, once; without the hook at most one radiant:get_config, 5 s or more after the title screen
// (launcher rerun 3, docs\launcher_vanilla_crash.md: without the hook the engine's JSON nodes are not protected).
// Prints "PASS: ..." or "FAIL: ..." lines and "RESULT: n passed, m failed".
var fso = new ActiveXObject("Scripting.FileSystemObject");
function readUtf8(p) { var s = new ActiveXObject("ADODB.Stream"); s.Type = 2; s.Charset = "utf-8"; s.Open(); s.LoadFromFile(p); var t = s.ReadText(); s.Close(); return t; }
var workshopSrc = readUtf8(WScript.Arguments(0)), bakedSrc = readUtf8(WScript.Arguments(1)), mode = WScript.Arguments(2);
var pass = 0, fail = 0;
function check(c, msg) { if (c) { pass++; WScript.Echo("PASS: " + mode + ": " + msg); } else { fail++; WScript.Echo("FAIL: " + mode + ": " + msg); } }

// cscript's engine lacks String.prototype.trim (the game's Chromium has it): the harness adds it, the scripts stay as shipped
if (!String.prototype.trim) { String.prototype.trim = function () { return this.replace(/^\s+|\s+$/g, ""); }; }
var G = this; G.window = G; G.innerHeight = 1080;
var logs = [], calls = [], popups = [], links = [], setConfig = [], opened = [];
var menuButtons = [], getDivs = 0, getStyles = 0, getClick = null;   // the Workshop copy's menu button (case A)
var DOWNLOAD = "https://github.com/cybermp4/stonehearth_expanded/releases";
// the fake clock: setTimeout queues; runUntil(t) runs what is due, in time order
var now = 0, timers = [];
G.setTimeout = function (f, ms) { timers.push({ f: f, at: now + (ms || 0) }); };
function runUntil(t) {
   for (var n = 0; n < 100000; n++) {
      var best = -1;
      for (var i = 0; i < timers.length; i++) { if (timers[i].at <= t && (best < 0 || timers[i].at < timers[best].at)) { best = i; } }
      if (best < 0) { break; }
      var x = timers.splice(best, 1)[0]; now = x.at; x.f();
   }
   now = t;
}
G.console = { log: function (m) { logs.push(String(m)); } };
var store = {}; G.sessionStorage = { getItem: function (k) { return store.hasOwnProperty(k) ? store[k] : null; }, setItem: function (k, v) { store[k] = String(v); } };
function promise(ok, value) { var p = { done: function (f) { if (ok) { f(value); } return p; }, fail: function (f) { if (!ok) { f(); } return p; }, always: function (f) { f(); return p; } }; return p; }
// "update": an OLDER install (Beta 4: its baked copy, its hook) next to this Workshop copy -> the Workshop copy's update
// notice (U), the installed copy itself shows nothing (user 2026-12-06)
var newest = (/var EXPECTS = '([^']*)'/.exec(bakedSrc) || [])[1] || "?";
var newestName = (/var DISPLAY = '([^']*)'/.exec(bakedSrc) || [])[1] || newest;
if (mode === "update") { bakedSrc = bakedSrc.replace(/var EXPECTS = '[^']*'/, "var EXPECTS = '1.0.0-beta4'").replace(/var DISPLAY = '[^']*'/, "var DISPLAY = 'Beta 4'"); }
var configAnswer = {};   // what radiant:get_config answers (no saved choice)
var expects = (/var EXPECTS = '([^']*)'/.exec(bakedSrc) || [])[1] || "?";   // the hook version the scripts ship with
var display = (/var DISPLAY = '([^']*)'/.exec(bakedSrc) || [])[1] || "";   // its name for players ("Beta 3"; "" = the version)
var base = mode === "reload" || mode === "quickload" ? "nohook" : mode === "stocknomods" ? "stock" : mode;
var hasMods = mode !== "stocknomods";   // the title screen's #modsDiv
var hook = base === "stock" || base === "nohook" ? null : base === "older" ? "0.9.0" : expects;
var titleShown = false, titleAt = -1;
function showTitle(on) { titleShown = on; if (on) { titleAt = now; } }
function el(kind) {
   var e = { kind: kind, _text: "", length: 1 };
   e.text = function (t) { if (arguments.length) { e._text = String(t); return e; } return e._text; };
   e.html = function () { return e._text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;"); };
   e.css = function () { return e; };
   e.on = function (ev, f) { if (kind === "a" && ev === "click") { getClick = f; } return e; };
   e.appendTo = function (target) {
      e.target = target;
      if (kind === "link") { links.push(e); }
      if (kind === "style") { getStyles++; }
      if (kind === "button") { menuButtons.push(e); }
      return e;
   };
   e.insertAfter = function (target) { if (kind === "getdiv") { getDivs++; e.after = target; } return e; };
   return e;
}
// the title screen's button column (#controls; fitColumn measures it: at 1920x1080 it fits, no scaling)
var controlsColumn = { length: 1, id: "controls", css: function () { return controlsColumn; } };
controlsColumn[0] = { getBoundingClientRect: function () { return { top: 220, height: 700 }; } };
var modsDiv = { length: 1, id: "modsDiv" };
var windowObj = { off: function () { return windowObj; }, on: function () { return windowObj; } };
G.$ = function (sel) {
   if (sel === G) { return windowObj; }
   if (sel === "#titlescreen #controls") { return titleShown ? controlsColumn : { length: 0 }; }
   if (sel === "#titlescreen #modsDiv") { return titleShown && hasMods ? modsDiv : { length: 0 }; }
   if (sel === "#shexpGetDiv") { return { length: getDivs }; }
   if (sel === "#shexpGetStyle") { return { length: getStyles }; }
   if (sel === '<style id="shexpGetStyle"></style>') { return el("style"); }
   if (sel === '<div id="shexpGetDiv"></div>') { return el("getdiv"); }
   if (sel === '<a href="#"></a>') { return el("a"); }
   if (sel === '<button id="shexpGetButton" class="flat last"></button>') { return el("button"); }
   if (sel === "#titlescreen") { return { length: 1, is: function () { return titleShown; }, width: function () { return titleShown ? 800 : 0; }, height: function () { return titleShown ? 600 : 0; } }; }
   if (sel === "#shexpLauncherLink") { return { length: links.length }; }
   if (typeof sel === "string" && sel.indexOf('<a id="shexpLauncherLink"') === 0) { return el("link"); }
   if (sel === "<div></div>") { return el("div"); }
   return { length: 0 };
};
G.$.ajax = function (o) {
   calls.push({ what: o.url, at: now });
   if (o.url.indexOf("/stonehearth/ui/stonehearth_expanded_hook/version") === 0) { return promise(hook !== null, hook); }
   return promise(hook !== null, "ok");
};
G.$.Deferred = function () {
   var done = false, fns = [];
   return { resolve: function () { done = true; for (var i = 0; i < fns.length; i++) { fns[i](); } fns = []; }, then: function (f) { if (done) { f(); } else { fns.push(f); } } };
};
G.$.map = function (a, f) { var r = []; for (var i = 0; i < a.length; i++) { var v = f(a[i], i); if (v !== null && v !== undefined) { r.push(v); } } return r; };
G.$.each = function (o, f) { for (var k in o) { if (o.hasOwnProperty(k)) { f(k, o[k]); } } };
G.radiant = {
   call: function (name, a, b) {
      calls.push({ what: name, at: now });
      if (name === "radiant:get_config") { return promise(true, configAnswer); }
      if (name === "radiant:set_config") { setConfig.push(a + "=" + b); return promise(true, null); }
      if (name === "radiant:open_url_external") { opened.push(a); return promise(true, null); }
      return promise(true, null);
   }
};
G.Ember = { run: { scheduleOnce: function (q, ctx, f) { f.call(ctx); } } };
function newApp() {
   // the confirm view: the script fills its title (.title) and text (p) after rendering and may let the button row
   // (#buttons) wrap; all three are kept on the pop-up
   G.App = { StonehearthConfirmView: {}, shellView: { addView: function (view, opts) {
      popups.push(opts);
      return { $: function (sel) {
         if (!sel) { return {}; }
         return { css: function (c) { if (sel === "#buttons") { opts.buttonsCss = c; } }, first: function () { return {
            text: function (t) { if (sel === ".title") { opts.shownTitle = String(t); } if (sel === "p") { opts.shownText = String(t); } },
            html: function (h) { if (sel === "p") { opts.shownHtml = String(h); } } }; } };
      } };
   } } };
   if (base !== "stock") { G.App._shexpBakedUi = { js: ["/stonehearth/ui/stonehearth_expanded/launcher_check.js"] }; }   // the launcher's patched app.js
}
function kinds() { var r = []; for (var i = 0; i < logs.length; i++) { var m = /launcher check: (\w)/.exec(logs[i]); if (m) { r.push(m[1]); } } return r.join(","); }
function count(pred) { var n = 0; for (var i = 0; i < calls.length; i++) { if (pred(calls[i])) { n++; } } return n; }
function isVersion(c) { return c.what.indexOf("/stonehearth_expanded_hook/version") >= 0; }
function isReady(c) { return c.what.indexOf("/ready") > 0; }
function isGetConfig(c) { return c.what === "radiant:get_config"; }

// one page load: the scripts load while the UI starts (title screen not up yet), the title screen comes up at +8 s;
// the Workshop copy (a mod's ui.js) loads first, then the baked one (only with the launcher installed)
function pageLoad(leaveAfterMs) {
   newApp(); showTitle(false);
   var startCalls = calls.length;
   eval(workshopSrc);
   var workshopFlag = !!G.App._shexpLauncherCheck;
   if (base !== "stock") { eval(bakedSrc); }
   runUntil(now + 8000);
   var beforeTitle = calls.length - startCalls;
   showTitle(true);
   if (leaveAfterMs) { runUntil(now + leaveAfterMs); showTitle(false); }
   runUntil(now + 30000);
   return { workshopFlag: workshopFlag, beforeTitle: beforeTitle, from: startCalls };
}
function firstAt(pred, from) { for (var i = from || 0; i < calls.length; i++) { if (pred(calls[i])) { return calls[i].at; } } return -1; }

var p1 = pageLoad(mode === "quickload" ? 2000 : 0);
var t1 = titleAt;
check(p1.beforeTitle === 0, "nothing reaches the engine before the title screen is up (" + p1.beforeTitle + " call(s))");
var v1 = firstAt(isVersion, p1.from);
check(count(isVersion) === 1 && v1 >= t1 + 1000, "the hook check once, 1 s or more after the title screen (" + count(isVersion) + " request(s), at +" + (v1 - t1) + " ms)");
var readies = count(isReady);
if (base === "stock") {
   check(p1.workshopFlag, "the Workshop copy runs without a launcher install");
   check(kinds() === "A" && popups.length === 1, "pop-up A once (got '" + kinds() + "', " + popups.length + " pop-up(s))");
   if (hasMods) {
      check(menuButtons.length === 1 && menuButtons[0]._text === "Get Stonehearth Expanded" && getDivs === 1 && getStyles === 1 && links.length === 0,
            "the menu button 'Get Stonehearth Expanded' under Mods, no small link (" + menuButtons.length + " button(s) '" + (menuButtons.length ? menuButtons[0]._text : "") + "', " + links.length + " link(s))");
      var getDiv = menuButtons.length && menuButtons[0].target && menuButtons[0].target.target;   // button -> a -> div
      check(getDiv && getDiv.after === modsDiv, "the button's row goes right after the title screen's #modsDiv");
      if (getClick) { getClick({ preventDefault: function () { } }); }
      check(opened.length === 1 && opened[0] === DOWNLOAD, "the menu button opens the download page (" + opened.join(", ") + ")");
      opened = [];
   } else {
      check(menuButtons.length === 0 && links.length === 1 && links[0]._text === "Get Stonehearth Expanded", "no Mods button (a mod replaced it): the small 'Get Stonehearth Expanded' link instead (" + links.length + " link(s), " + menuButtons.length + " button(s))");
   }
   check(readies === 0, "no ready signal without a hook (no launcher waits)");
   var buttons = popups.length ? popups[0].buttons : [], labels = []; for (var j = 0; j < buttons.length; j++) { labels.push(buttons[j].label); }
   check(labels.join("|") === "Install|Don't show again|Continue", "its buttons, the download one just 'Install': " + labels.join(" | "));
   if (buttons.length) { buttons[0].click(); }
   check(opened.length === 1 && opened[0] === DOWNLOAD, "'Install' opens the download page (" + opened.join(", ") + ")");
   // three buttons are wider than the stock dialog's one-line row (562 px): the row may wrap (2026-11-23)
   check(popups.length && popups[0].buttonsCss && popups[0].buttonsCss["white-space"] === "normal", "its button row may wrap (3 buttons, ~640 px, in a 562 px row)");
} else {
   check(!p1.workshopFlag, "the Workshop copy stays out with the launcher installed (the baked copy not blocked)");
   var want = base === "nohook" && mode !== "quickload" ? "B" : base === "older" ? "C" : "";
   if (mode === "update") {
      check(kinds() === "U" && popups.length === 1, "the installed copy shows nothing, the Workshop copy the update notice once (got '" + kinds() + "', " + popups.length + " pop-up(s))");
      var pu = popups.length ? popups[0] : {}, lu = []; for (var u = 0; u < (pu.buttons || []).length; u++) { lu.push(pu.buttons[u].label); }
      check(pu.shownTitle === "A new update of Stonehearth Expanded is available", "its title ('" + pu.shownTitle + "')");
      check(pu.shownText === "Stonehearth Expanded " + newestName + " is out (you have 1.0.0-beta4). Download it from the release page and install it with its launcher.", "its text names the new version and the installed one ('" + pu.shownText + "')");
      check(lu.join("|") === "Release page|Don't show again|Continue" && pu.buttonsCss && pu.buttonsCss["white-space"] === "normal", "its 3 buttons, the row may wrap (" + lu.join(" | ") + ")");
      opened = []; setConfig = [];
      if (pu.buttons) { pu.buttons[0].click(); pu.buttons[1].click(); }
      check(opened.length === 1 && opened[0] === DOWNLOAD, "'Release page' opens the release page (" + opened.join(", ") + ")");
      check(setConfig.join(",") === "stonehearth_expanded_update_notice=" + newest, "'Don't show again' keeps it off for this version only (" + setConfig.join(",") + ")");
   } else {
      check(kinds() === want, "the baked copy: " + (want ? "pop-up " + want + " once" : "no pop-up") + " (got '" + kinds() + "')");
   }
   check(links.length === 1, "one menu link (" + links.length + ")");
   check(readies === (hook ? 1 : 0), "the ready signal " + (hook ? "once" : "not sent (no hook)") + " (" + readies + ")");
   // the matching hook by the display name, an older one by its version (a mismatch stays visible)
   var shown = hook === expects && display ? display : hook;
   if (hook) { check(links.length === 1 && links[0]._text === "Stonehearth Expanded " + shown, "the link shows the hook version as players know it ('" + (links.length ? links[0]._text : "") + "', want '" + shown + "')"); }
   else {   // installed but started without the hook (Steam's plain Play; beta 2 play test L10): not "Get Stonehearth Expanded"
      check(links.length === 1 && links[0]._text === "Stonehearth Expanded is installed but not running", "the link says it is installed but not running ('" + (links.length ? links[0]._text : "") + "')");
   }
   // C (3 buttons) may wrap its button row like A; B (2 buttons) keeps the game's row (2026-11-23)
   if (want && popups.length) {
      var pc = popups[0], lc = []; for (var k = 0; k < (pc.buttons || []).length; k++) { lc.push(pc.buttons[k].label); }
      if (want === "C") {
         if (pc.buttons && pc.buttons.length) { opened = []; pc.buttons[0].click(); }
         check(opened.length === 1 && opened[0] === DOWNLOAD, "pop-up C's 'Update' opens the download page (" + opened.join(", ") + ")");
      }
      if (want === "C") { check(lc.join("|") === "Update|Don't show again|Continue" && pc.buttonsCss && pc.buttonsCss["white-space"] === "normal", "pop-up C: its 3 buttons, the download one just 'Update', the row may wrap (" + lc.join(" | ") +")"); }
      else { check(lc.join("|") === "Don't show again|Continue" && pc.buttonsCss === undefined, "pop-up B: its 2 buttons, the game's row unchanged (" + lc.join(" | ") + ")"); }
   }
}
if (!(base === "stock" && hasMods)) { check(links.length === 1 && links[0].target === controlsColumn, "the link goes into the title screen's button column (#controls), not a screen corner"); }
else { check(menuButtons.length === 1 && links.length === 0, "case A with a Mods button: the menu button only, no link in the column"); }
if (base !== "stock") { check(menuButtons.length === 0 && getDivs === 0 && getStyles === 0, "no Get menu button with the launcher installed (the Workshop copy's only)"); }
var g1 = firstAt(isGetConfig, p1.from);
if (mode === "same") {
   check(count(isGetConfig) === 0, "no config call with a matching hook (" + count(isGetConfig) + ")");
} else if (mode === "update") {
   check(count(isGetConfig) === 1 && g1 >= t1 + 7000, "one config read (the notice's), 7 s or more after the title screen (" + count(isGetConfig) + ", at +" + (g1 - t1) + " ms)");
} else if (mode === "quickload") {
   check(count(isGetConfig) === 0 && popups.length === 0, "left the title screen before 5 s: no config call, no pop-up (" + count(isGetConfig) + " call(s), " + popups.length + " pop-up(s))");
} else {
   check(count(isGetConfig) === 1 && g1 >= t1 + 5000, "one config read, 5 s or more after the title screen (" + count(isGetConfig) + ", at +" + (g1 - t1) + " ms)");
}
if (!hook) {
   var other = count(function (c) { return !isVersion(c) && !isGetConfig(c) && c.what !== "radiant:open_url_external"; });
   check(other === 0, "without the hook nothing else reaches the engine (" + other + " other call(s))");
}
if (mode === "reload") {
   // the same game process loads the page again (Quit to main menu): sessionStorage keeps the answer and the "shown" mark
   var before = calls.length, popupsBefore = popups.length; links = [];
   var p2 = pageLoad(0);
   check(calls.length === before, "a page reload in the same process asks nothing (" + (calls.length - before) + " new call(s))");
   check(popups.length === popupsBefore && links.length === 1, "no second pop-up, the link again (" + (popups.length - popupsBefore) + " new pop-up(s), " + links.length + " link(s))");
}
if (mode === "update") {
   // the same process again (Quit to main menu): nothing; a new process after "Don't show again": one read, no pop-up
   var before2 = calls.length, popups2 = popups.length;
   links = []; pageLoad(0);
   check(popups.length === popups2 && count(isGetConfig) === 1, "a page reload: no second notice, no second config read (" + (popups.length - popups2) + " pop-up(s))");
   store = {}; configAnswer = { stonehearth_expanded_update_notice: newest };
   var gBefore = count(isGetConfig);
   links = []; pageLoad(0);
   check(popups.length === popups2 && count(isGetConfig) === gBefore + 1, "a new start after 'Don't show again': one config read, no notice (" + (popups.length - popups2) + " pop-up(s))");
   store = {}; configAnswer = {};
   links = []; pageLoad(2000);
   check(popups.length === popups2, "a new start that leaves the title screen within 7 s: no notice (" + (popups.length - popups2) + " pop-up(s))");
}
WScript.Echo("RESULT: " + pass + " passed, " + fail + " failed");

// Offline test of the Discord presence UI script (patches\smod_new\stonehearth\ui\stonehearth_expanded\stonehearth_expanded_presence.js), run by
// tools\presence_js_test.ps1 under Windows' own script engine (cscript, Chakra). It stubs the game's UI objects ($,
// App, radiant, i18n, ShExpSettings), runs the script, and decodes what it would send to the hook. No game, no network.
// Args: <script.js> <the hook's Join switch: 0|1 (start answer "ok" / "okj")> [<replay folder>]. Prints "PASS: ..." or "FAILED: ...".
// With a replay folder, the names.txt part also writes the requests of its largest list (names_paths.txt) and that list's
// names as UTF-8 hex (names_expect_hex.txt), which native\test\names_core_test.exe --replay feeds through the hook's code.
var fso = new ActiveXObject("Scripting.FileSystemObject");
var path = WScript.Arguments(0), joinReady = WScript.Arguments(1) === "1";
var replayDir = WScript.Arguments.length > 2 ? WScript.Arguments(2) : "";
var src = fso.OpenTextFile(path, 1, false, 0).ReadAll();
var pass = 0, fail = 0;
function check(c, msg) { if (c) { pass++; } else { fail++; WScript.Echo("FAIL: " + msg); } }

var G = this, now = 1000000;
Date.now = function () { return now; };
var B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
G.btoa = function (s) {
   var o = "", i = 0;
   while (i < s.length) {
      var a = s.charCodeAt(i++), b = s.charCodeAt(i++), c = s.charCodeAt(i++);
      var n = (a << 16) | ((b || 0) << 8) | (c || 0);
      o += B64.charAt((n >> 18) & 63) + B64.charAt((n >> 12) & 63) + (isNaN(b) ? "=" : B64.charAt((n >> 6) & 63)) + (isNaN(c) ? "=" : B64.charAt(n & 63));
   }
   return o;
};
function unb64url(s) {
   s = s.replace(/-/g, "+").replace(/_/g, "/");
   var o = "", acc = 0, bits = 0;
   for (var i = 0; i < s.length; i++) { acc = (acc << 6) | B64.indexOf(s.charAt(i)); bits += 6; if (bits >= 8) { bits -= 8; o += String.fromCharCode((acc >> bits) & 255); } }
   return decodeURIComponent(escape(o));
}
G.console = { log: function (m) { } };
var timers = [], intervals = [];
G.setTimeout = function (f, ms) { timers.push(f); return timers.length; };
G.setInterval = function (f, ms) { intervals.push(f); };
function runTimers() { for (var n = 0; timers.length && n < 200; n++) { timers.shift()(); } }   // "a few seconds later"
function done(v) { var d = { done: function (f) { f(v); return d; }, fail: function () { return d; }, always: function (f) { f(); return d; } }; return d; }
function failed() { var d = { done: function () { return d; }, fail: function (f) { f(); return d; }, always: function (f) { f(); return d; } }; return d; }

var sent = [], config = { "stonehearth_expanded_options.discord_presence": 1, "stonehearth_expanded_options.discord_join": 1 }, players = 2;
var BASE = "/stonehearth/ui/stonehearth_expanded_hook/presence";
var NAMES = "/stonehearth/ui/stonehearth_expanded_hook/names", namesReq = [], namesStart = "on", namesReply = "ok", namesAsked = 0;
G.$ = function (sel) { return { length: 0 }; };
$.ajax = function (o) {
   if (o.url === NAMES) { namesAsked++; return namesStart === "404" ? failed() : done(namesStart); }
   if (o.url.indexOf(NAMES + "/") === 0) { namesReq.push(o.url.substring(NAMES.length + 1)); return namesReply === "404" ? failed() : done(namesReply); }
   if (o.url.indexOf(BASE + "/") === 0) { sent.push(unb64url(o.url.substring(BASE.length + 1))); }
   if (o.url === BASE) { return done(joinReady ? "okj" : "ok"); }   // the start question: the hook's Join switch
   return done("ok");
};
$.get = function (u) { return done({ seconds_per_minute: 60, minutes_per_hour: 60, hours_per_day: 24 }); };
$.each = function (o, f) { for (var k in o) { if (o.hasOwnProperty(k)) { f(k, o[k]); } } };
var traces = { clk: { elapsed_time: 5, day: 0 }, seasons: { current_season: { display_name: "i18n:summer" } },
               weather: { current_weather_state: { icon: "/stonehearth/data/weather/rain/rain.png", display_name: "i18n:rain" } },
               pop: { citizens: {} } };
var clockSilent = false, setConfigCalls = [], callLog = [], callObjLog = [], maxPlayersValue = 4;
function trace(uri) { return { progress: function (f) { if (!(uri === "clk" && clockSilent)) { f(traces[uri]); } return this; }, destroy: function () { } }; }
G.RadiantTrace = function (uri) { return trace(uri); };
G.radiant = {
   trace: trace,
   call: function (name, a, b) {
      callLog.push(name);
      if (name === "radiant:get_config") { var r = {}; r[a] = config[a]; return done(r); }
      if (name === "radiant:set_config") { setConfigCalls.push(a + "=" + b); config[a] = b; return done(null); }
      if (name === "stonehearth:get_clock_object") { return done({ clock_object: "clk" }); }
      if (name === "stonehearth:get_service") { return done({ result: a }); }
      return done(null);
   },
   call_obj: function (obj, fn, a) {
      callObjLog.push(obj + " " + fn);
      if (fn === "set_max_players_command") { maxPlayersValue = a; return done(null); }
      return done({ max_players: maxPlayersValue });
   }
};
G.i18n = { t: function (k) { return ({ "i18n:summer": "Summer", "i18n:rain": "Rain", "i18n:asc": "Ascendancy", "i18n:clan": "Clan Muramasa",
                            "i18n(test:named)": "Hilda Stone" })[k] || k; } };
var gs = { isMultiplayerEnabled: true, isHostPlayer: true };
var screenName = "shell", popData = null, townName = "Oakvale";
// a mod's kingdom (Workshop mod cm, seen in the launcher clean-install test): shown with both choices (user, 2026-11-23)
var TOWN = { citizens: { size: 34 }, kingdom: { display_name: "i18n:clan" } };
G.App = {
   // as in the game (root_view.js): gameView exists from the start, also on the title screen
   gameView: { isDestroyed: false, isDestroying: false, $: function () { return { length: 1 }; }, getGameSpeedData: function () { return { curr_speed: 1 }; } },
   shellView: { _lastViewName: "StonehearthTitleScreenView" },
   getCurrentScreenName: function () { return screenName; },
   population: { getPopulationData: function () { return popData; }, getUri: function () { return "pop"; } },
   stonehearthClient: { gameState: gs, settlementName: function () { return townName; } },
   presenceClient: { getPresenceData: function () { var d = {}; for (var i = 0; i < players; i++) { d["p" + i] = { connection_state: 2 }; } return d; } },
   constants: { multiplayer: { connection_state: { CONNECTED: 2 } } }
};
var rows = [];
G.ShExpSettings = { register: function (e) { rows.push(e); } };
G.window = G;

var radiantStub = G.radiant.call;
(new Function(src))();
check(intervals.length === 2, "presence tick + names check started (" + intervals.length + ")");
var tick = intervals[0], namesTick = intervals[1];
function last() { return sent.length ? sent[sent.length - 1] : ""; }
function field(k) { var m = new RegExp("(^|\n)" + k + "=([^\n]*)").exec(last()); return m ? m[2] : null; }
function show() { return last().replace(/\n/g, " | "); }
var SEP = " " + String.fromCharCode(0xB7) + " ";

// Screens (play test 2026-11-22: the main menu read "In a town", a new town "0 hearthlings" / "Day 1")
tick();
check(field("scr") === "menu" && field("d") === "In the main menu" && field("s") === "" && field("si") === "logo" && field("st") === "Stonehearth",
      "title screen: In the main menu, the S as the small image (" + show() + ")");
var newViews = ["StonehearthSelectGameStoryView", "StonehearthSelectRosterView", "StonehearthLoadoutScreenView",
                "StonehearthSelectSettlementView", "StonehearthLoadingScreenView"];
for (var v = 0; v < newViews.length; v++) {
   App.shellView._lastViewName = newViews[v]; now += 6000; tick();
   check(field("scr") === "load" && field("d") === "Starting a new town" && field("si") === "logo", newViews[v] + ": Starting a new town (" + show() + ")");
}
App.shellView._lastViewName = "StonehearthModsView"; now += 6000; tick();
check(field("scr") === "menu" && field("d") === "In the main menu", "mods screen: In the main menu (" + show() + ")");
screenName = "game"; popData = null; now += 6000; tick();
check(field("scr") === "load" && field("d") === "Loading a town" && field("s") === "" && field("si") === "logo", "game, population not in yet: Loading a town (" + show() + ")");
popData = { citizens: { size: 0 }, kingdom: { display_name: "i18n:asc" } }; now += 6000; tick();
check(field("scr") === "load" && field("d") === "Starting a new town" && field("si") === "logo", "placing the camp (0 hearthlings, day 1): Starting a new town (" + show() + ")");
popData = TOWN; traces.clk = { elapsed_time: 86400 * 13 + 5, day: 3 }; now += 70000; tick();
check(field("scr") === "game" && field("d") === "34 hearthlings" + SEP + "Clan Muramasa", "town details, On: count + kingdom (" + field("d") + ")");
check(last().indexOf("Oakvale") < 0, "On: no town name anywhere in the payload (" + show() + ")");
check(field("s") === "Hosting" + SEP + "Summer, day 14", "town state: " + field("s"));
check(field("si") === "rain" && field("st") === "Rain" && field("pc") === "2" && field("pm") === "4", "in a town the weather is the small image, + party: " + show());
// a game whose clock never answers: "Loading a town" for at most 10 s, then the card anyway
screenName = "shell"; App.shellView._lastViewName = "StonehearthTitleScreenView"; now += 6000; tick();
screenName = "game"; clockSilent = true; now += 6000; tick();
check(field("d") === "Loading a town", "clock not read yet: Loading a town (" + show() + ")");
now += 11000; tick();
check(field("scr") === "game" && field("d") === "34 hearthlings" + SEP + "Clan Muramasa", "clock silent 10 s: the card anyway (" + show() + ")");
clockSilent = false; now += 70000; tick();
check(field("s") === "Hosting" + SEP + "Summer, day 14", "clock answers again: " + field("s"));

// Settings rows (user, play test 2026-11-22: System tab; "Discord status" has no Off)
var keys = [], allSystem = rows.length > 0;
for (var i = 0; i < rows.length; i++) { keys.push(rows[i].key); if (rows[i].tab !== "system") { allSystem = false; } }
check(allSystem, "every Discord row is in the System tab");
var st = rows[0] || { options: [] }, vals = [], labels = [];
for (var i = 0; i < st.options.length; i++) { vals.push(st.options[i].value); labels.push(st.options[i].label); }
check(st.key === "discord_presence" && st.def === 1 && vals.join(",") === "1,2" && labels.join("/") === "On/On, with town name",
      "status row: On (default) / On, with town name, no Off (" + vals.join(",") + " " + labels.join("/") + ")");
check(st.options.length > 0 && st.options[0].text.indexOf("Get Stonehearth Expanded") >= 0, "status row mentions the button");
check(st.options.length > 1 && st.options[0].text.indexOf("kingdom") >= 0 && st.options[0].text.indexOf("No town name") >= 0 && st.options[1].text.indexOf("kingdom") < 0,
      "status row texts: On = kingdom, no town name; On with town name = plus the town");
if (!joinReady) {
   check(keys.join(",") === "discord_presence", "Join switch off: only the status row (" + keys.join(",") + ")");
   check(field("j") === "0", "Join switch off: j=0 while hosting with room and join=Ask me (" + field("j") + ")");
} else {
   check(keys.join(",") === "discord_presence,discord_join", "Join switch on: both rows (" + keys.join(",") + ")");
   check(rows[1].def === 1 && rows[1].options[0].label === "Ask me" && rows[1].options[1].label === "Off", "join row: Ask me (default) / Off");
   check(field("j") === "1", "Join switch on: j=1 hosting with room (" + field("j") + ")");
   players = 4; now += 70000; tick();
   check(field("j") === "0" && field("pc") === "4", "Join switch on: full game -> j=0 (" + field("j") + ", pc " + field("pc") + ")");
   players = 2; config["stonehearth_expanded_options.discord_join"] = 0; now += 70000; tick(); now += 1000; tick();
   check(field("j") === "0", "Join switch on: join Off -> j=0 (" + field("j") + ")");
   config["stonehearth_expanded_options.discord_join"] = 1; gs.isHostPlayer = false; now += 70000; tick(); now += 1000; tick();
   check(field("j") === "0" && field("s").indexOf("Multiplayer") === 0, "Join switch on: a guest never offers Join (" + field("j") + ")");
   gs.isHostPlayer = true;
}
// a saved 0 (the play-test build's Off) counts as On and is saved as 1, once
config["stonehearth_expanded_options.discord_presence"] = 0; now += 70000; tick(); now += 1000; tick();
check(field("m") === "1" && field("d") === "34 hearthlings" + SEP + "Clan Muramasa", "saved 0 -> On (" + show() + ")");
check(setConfigCalls.join(",") === "stonehearth_expanded_options.discord_presence=1", "saved 0 rewritten as 1 once (" + setConfigCalls.join(",") + ")");
now += 70000; tick(); now += 1000; tick();
check(setConfigCalls.length === 1, "no second rewrite (" + setConfigCalls.length + ")");
config["stonehearth_expanded_options.discord_presence"] = 2; now += 70000; tick(); now += 1000; tick();
check(field("m") === "2" && field("d") === "Oakvale" + SEP + "34 hearthlings" + SEP + "Clan Muramasa", "On, with town name: town + kingdom (" + field("d") + ")");
townName = ""; now += 70000; tick();
check(field("d") === "34 hearthlings" + SEP + "Clan Muramasa", "On, with town name, town not named yet: kingdom still shown (" + field("d") + ")");
townName = "Oakvale"; config["stonehearth_expanded_options.discord_presence"] = 1; now += 70000; tick(); now += 1000; tick();
check(field("m") === "1" && field("d") === "34 hearthlings" + SEP + "Clan Muramasa", "back to On: the town name gone again, the kingdom stays (" + field("d") + ")");
// single player (this branch was never run before; it used Array.filter, which this engine lacks)
gs.isMultiplayerEnabled = false; now += 70000; tick();
check(field("scr") === "game" && field("d") === "34 hearthlings" + SEP + "Clan Muramasa" && field("s") === "Summer, day 14" && field("pc") === "0" && field("j") === "0", "single player: " + show());
// kingdom names from mods: a plain-text name is kept, a locale key that did not resolve is left out
popData = { citizens: { size: 34 }, kingdom: { display_name: "Serene League [W.I.P.]" } }; now += 70000; tick();
check(field("d") === "34 hearthlings" + SEP + "Serene League [W.I.P.]", "a mod kingdom with a plain-text name (" + field("d") + ")");
popData = { citizens: { size: 34 }, kingdom: { display_name: "i18n(serene_league:data.missing.display_name)" } }; now += 70000; tick();
check(field("d") === "34 hearthlings", "an unresolved kingdom key is left out (" + field("d") + ")");
popData = { citizens: { size: 34 }, kingdom: { display_name: "serene_league:data.missing" } }; now += 70000; tick();
check(field("d") === "34 hearthlings", "a bare locale key is left out (" + field("d") + ")");
popData = TOWN; now += 70000; tick();

// ---------------------------------------------------------------- max players (beta 2 feedback M2: 2 -> 3 kept "1 of 2")
gs.isMultiplayerEnabled = true; now += 70000; tick(); runTimers();
check(field("pm") === "4" && field("pc") === "2", "multiplayer again: 2 of 4 (" + show() + ")");
callObjLog = [];
var setAnswer = radiant.call_obj("stonehearth.session_server", "set_max_players_command", 3);
check(setAnswer && typeof setAnswer.done === "function", "the watched radiant.call_obj still returns the call's answer");
runTimers();
check(field("pm") === "3" && field("pc") === "2", "the host sets 3 in game: the card says 2 of 3 at once (" + show() + ")");
check(callObjLog.join(",") === "stonehearth.session_server set_max_players_command,stonehearth.session_server get_max_players_command",
      "the set call goes through unchanged, then one read (" + callObjLog.join(",") + ")");
maxPlayersValue = 6; now += 6000; tick(); runTimers();               // changed by the host on another PC (we are a guest)
check(field("pm") === "3", "a change elsewhere is not read sooner than 15 s (" + field("pm") + ")");
now += 10000; tick(); runTimers();
check(field("pm") === "6", "...and is on the card within 15 s (" + show() + ")");
var someoneElseObj = radiant.call_obj;                               // another script wraps radiant.call_obj later
radiant.call_obj = function () { return someoneElseObj.apply(radiant, arguments); };
now += 5000; tick(); callObjLog = [];
radiant.call_obj("stonehearth.session_server", "set_max_players_command", 2); runTimers();
var reads = 0;
for (var i = 0; i < callObjLog.length; i++) { if (callObjLog[i].indexOf("get_max_players_command") >= 0) { reads++; } }
check(field("pm") === "2" && reads >= 1 && reads <= 2, "still seen after radiant.call_obj was wrapped again (" + show() + ", " + reads + " reads)");
gs.isMultiplayerEnabled = false; maxPlayersValue = 4; callObjLog = []; now += 70000; tick(); now += 20000; tick(); runTimers();
var spReads = 0;
for (var i = 0; i < callObjLog.length; i++) { if (callObjLog[i].indexOf("get_max_players_command") >= 0) { spReads++; } }
check(spReads === 0 && field("pm") === "0", "single player: max players never read, no party (" + spReads + " reads, " + show() + ")");

// ---------------------------------------------------------------- names.txt (hook: names_file.h; the launcher's bug report)
function namesLists() {                              // the lists sent so far, each put together from its parts and decoded
   var lists = [], cur = null;
   for (var i = 0; i < namesReq.length; i++) {
      var m = /^(\d+)\/(\d+)\/(\d+)\/([A-Za-z0-9_-]*)$/.exec(namesReq[i]);
      if (!m) { lists.push({ bad: namesReq[i], names: [] }); cur = null; continue; }
      if (!cur || cur.gen !== +m[1]) { cur = { gen: +m[1], n: +m[3], parts: [], idx: [], paths: [] }; lists.push(cur); }
      cur.parts.push(m[4]); cur.idx.push(+m[2]); cur.paths.push(namesReq[i]);
   }
   for (var j = 0; j < lists.length; j++) {
      var L = lists[j];
      if (L.parts) { L.text = unb64url(L.parts.join("")); L.names = L.text === "" ? [] : L.text.split("\n"); }
   }
   return lists;
}
function lastNames() { var l = namesLists(); return l.length ? l[l.length - 1].names.join("|") : "(none)"; }
check(namesAsked === 1, "names: the hook asked once at start (" + namesAsked + ")");
screenName = "shell"; App.shellView._lastViewName = "StonehearthTitleScreenView"; popData = null; namesTick(); runTimers();
check(namesReq.length === 0, "names: nothing sent on the title screen (" + namesReq.length + ")");
check(radiant.call !== radiantStub, "names: radiant.call watched after the first check");
screenName = "game"; namesTick(); runTimers();
check(namesReq.length === 0, "names: nothing while the population is not in (" + namesReq.length + ")");
popData = { citizens: { size: 0 } }; traces.pop = { citizens: {} }; namesTick(); runTimers();
check(namesLists().length === 1 && lastNames() === "Oakvale", "names: a new town before its camp: the town name only (" + lastNames() + ")");
var CIT = {
   "11": { "stonehearth:unit_info": { custom_name: "Bob Ashby" } },
   "12": { "stonehearth:unit_info": { custom_name: "Zoë Fenn" } },
   "13": { "stonehearth:unit_info": { custom_name: "王小明" } },
   "14": { "stonehearth:unit_info": { custom_name: "Bob Ashby" } },          // two hearthlings, one name: listed once
   "15": { "stonehearth:unit_info": { custom_name: "  Ann\tLee\r\n" } },     // control characters -> spaces, trimmed
   "16": { "stonehearth:commands": {} },                                     // no unit_info: skipped
   "17": { "stonehearth:unit_info": { custom_name: "i18n(test:named)" } },   // a locale key: translated
   "18": { "stonehearth:unit_info": { custom_name: "" } },
   "19": "object://game/19",                                                 // not expanded
   size: 9 };
var EXPECT = ["Oakvale", "Bob Ashby", "Zoë Fenn", "王小明", "Ann Lee", "Hilda Stone"];
popData = { citizens: { size: 9 } }; traces.pop = { citizens: CIT }; namesTick(); runTimers();
check(namesLists().length === 2 && lastNames() === EXPECT.join("|"), "names: the camp's first hearthlings: town + names, cleaned, once each (" + lastNames() + ")");
namesTick(); runTimers(); now += 6000; namesTick(); runTimers();
check(namesLists().length === 2, "names: no new list without a load, save or rename (" + namesLists().length + ")");
callLog = [];
var answer = radiant.call("radiant:client:save_game", "auto_save", { name: "x" });
check(answer && typeof answer.done === "function" && callLog.join(",") === "radiant:client:save_game",
      "names: the watched radiant.call still makes the call and returns its answer (" + callLog.join(",") + ")");
radiant.call("radiant:client:save_game", "auto_save", {});                  // a second save before the list went out
check(namesLists().length === 2, "names: the list goes out a few seconds after the save, not during it");
runTimers();
check(namesLists().length === 3 && lastNames() === EXPECT.join("|"), "names: two quick saves -> one list (" + namesLists().length + ")");
radiant.call("stonehearth:get_clock_object"); radiant.call_obj("x", "y"); runTimers();
check(namesLists().length === 3, "names: other calls send nothing (" + namesLists().length + ")");
CIT["11"]["stonehearth:unit_info"].custom_name = "Robert Ashby";
radiant.call("stonehearth:set_custom_name", "object://game/11", "Robert Ashby"); runTimers();
check(namesLists().length === 4 && ("|" + lastNames() + "|").indexOf("|Robert Ashby|") >= 0, "names: a rename -> a new list (" + lastNames() + ")");
var someoneElse = radiant.call;                                             // another script wraps radiant.call later
radiant.call = function () { return someoneElse.apply(radiant, arguments); };
namesTick(); radiant.call("radiant:client:save_game", "s1", {}); runTimers();
check(namesLists().length === 5, "names: saves still seen after radiant.call was wrapped again, once each (" + namesLists().length + ")");
screenName = "shell"; namesTick(); screenName = "game"; namesTick(); runTimers();
check(namesLists().length === 6, "names: a game loaded again (left and back): a new list (" + namesLists().length + ")");
var BIG = { size: 300 };
for (var i = 0; i < 300; i++) { BIG["" + (1000 + i)] = { "stonehearth:unit_info": { custom_name: "Hearthling Number " + i + " Longnameé" } }; }
traces.pop = { citizens: BIG }; radiant.call("radiant:client:save_game", "s2", {}); runTimers();
var LS = namesLists(), BL = LS[LS.length - 1], partsOk = BL.parts && BL.n > 1 && BL.parts.length === BL.n;
for (var i = 0; partsOk && i < BL.n; i++) { if (BL.idx[i] !== i || BL.parts[i].length > 1500 || (i < BL.n - 1 && BL.parts[i].length !== 1500)) { partsOk = false; } }
check(partsOk, "names: a long list in parts 0..n-1 of 1500 characters (" + (BL.parts ? BL.parts.length : 0) + " parts)");
check(BL.names.length === 301 && BL.names[0] === "Oakvale" && BL.names[300] === "Hearthling Number 299 Longnameé",
      "names: the long list arrives whole (" + BL.names.length + " names)");
var gensUp = true;
for (var i = 1; i < LS.length; i++) { if (!(LS[i].gen > LS[i - 1].gen)) { gensUp = false; } }
check(gensUp && LS.length === 7, "names: every list has a new number (" + LS.length + " lists)");
var badList = false;
for (var i = 0; i < LS.length; i++) { if (LS[i].bad) { badList = true; } }
check(!badList, "names: every request has the form <gen>/<part>/<parts>/<chunk>");
now += 70000; tick();
check(last().indexOf("Ashby") < 0 && last().indexOf("Hearthling Number") < 0, "names never go to Discord (" + show() + ")");
if (replayDir) {                                    // for names_core_test.exe --replay: the long list, as the hook gets it
   var hex = function (s) { var u = unescape(encodeURIComponent(s)), o = ""; for (var k = 0; k < u.length; k++) { o += (u.charCodeAt(k) < 16 ? "0" : "") + u.charCodeAt(k).toString(16); } return o; };
   var fp = fso.CreateTextFile(replayDir + "\\names_paths.txt", true, false);
   for (var i = 0; i < BL.paths.length; i++) { fp.WriteLine(BL.paths[i]); }
   fp.Close();
   var fe = fso.CreateTextFile(replayDir + "\\names_expect_hex.txt", true, false);
   for (var i = 0; i < BL.names.length; i++) { fe.WriteLine(hex(BL.names[i])); }
   fe.Close();
}
namesReply = "off"; radiant.call("radiant:client:save_game", "s3", {}); runTimers();
var afterOff = namesReq.length;
radiant.call("radiant:client:save_game", "s4", {}); runTimers(); screenName = "shell"; namesTick(); screenName = "game"; namesTick(); runTimers();
check(namesReq.length === afterOff, "names: after the hook said \"off\", nothing more is sent (" + (namesReq.length - afterOff) + ")");
// a second page start: no hook / report_names=0 (404), then a dev run ("off"): no names check at all
var variants = ["404", "off"];
for (var v = 0; v < variants.length; v++) {
   delete G.ShExpPresence; intervals = []; namesStart = variants[v]; namesReq = []; namesAsked = 0; namesReply = "ok";
   (new Function(src))();
   radiant.call("radiant:client:save_game", "s5", {}); runTimers();
   check(namesAsked === 1 && intervals.length === 1 && namesReq.length === 0,
         "names: the hook answers " + variants[v] + " at start: asked once, no check, nothing sent (" + intervals.length + " intervals, " + namesReq.length + " sent)");
}
WScript.Echo((fail ? "FAILED" : "PASS") + ": " + pass + " passed, " + fail + " failed (" + path + ", Join switch " + (joinReady ? "on" : "off") + ")");

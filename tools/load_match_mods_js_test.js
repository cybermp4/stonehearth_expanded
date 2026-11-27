// Offline test of the "Different Mods" window script (stonehearth/ui/shell/load_match_mods/load_match_mods.js) with the
// base_hash_same change (patches\smod\...\load_match_mods.js; native\hook\base_hash.h). Run by
// tools\load_match_mods_js_test.ps1 under Windows' own script engine (cscript, Chakra). It stubs App, radiant, $, Ember,
// builds the view, answers radiant:get_all_mods and the hook's .../hashsame/... questions, and checks which list every
// mod lands in. Args: <script.js> <patched|stock>. Prints "PASS: ..." or "FAILED: ...".
var fso = new ActiveXObject("Scripting.FileSystemObject");
var path = WScript.Arguments(0), patched = WScript.Arguments(1) === "patched";
var stream = new ActiveXObject("ADODB.Stream"); stream.Type = 2; stream.Charset = "utf-8"; stream.Open(); stream.LoadFromFile(path);
var src = stream.ReadText(); stream.Close();
// the stock file ends its actions block with a trailing comma ("openInWorkshop: ... },\n   }"), which the game's Chromium
// accepts but cscript's engine does not: drop trailing commas before } / ] for this test only
src = src.replace(/,(\s*[}\]])/g, "$1");
var pass = 0, fail = 0;
function check(c, msg) { if (c) { pass++; } else { fail++; WScript.Echo("FAIL: " + msg); } }

// cscript's engine here lacks some ES5 built-ins that the game's Chromium has; test-only stand-ins
if (!Object.create) { Object.create = function (p) { function F() { } F.prototype = p; return new F(); }; }
if (!Array.prototype.forEach) { Array.prototype.forEach = function (f) { for (var i = 0; i < this.length; i++) { f(this[i], i, this); } }; }
if (!Array.prototype.map) { Array.prototype.map = function (f) { var r = []; for (var i = 0; i < this.length; i++) { r.push(f(this[i], i, this)); } return r; }; }
if (!Array.prototype.indexOf) { Array.prototype.indexOf = function (x) { for (var i = 0; i < this.length; i++) { if (this[i] === x) { return i; } } return -1; }; }
if (!String.prototype.trim) { String.prototype.trim = function () { return this.replace(/^\s+|\s+$/g, ""); }; }

function Deferred() {
   var state = 0, val, dones = [], fails = [], alw = [];
   var d = {
      done: function (f) { if (state === 1) { f(val); } else if (state === 0) { dones.push(f); } return d; },
      fail: function (f) { if (state === 2) { f(val); } else if (state === 0) { fails.push(f); } return d; },
      always: function (f) { if (state !== 0) { f(val); } else { alw.push(f); } return d; },
      resolve: function (v) { if (state) { return d; } state = 1; val = v; for (var i = 0; i < dones.length; i++) { dones[i](v); } for (var j = 0; j < alw.length; j++) { alw[j](v); } return d; },
      reject: function (v) { if (state) { return d; } state = 2; val = v; for (var i = 0; i < fails.length; i++) { fails[i](v); } for (var j = 0; j < alw.length; j++) { alw[j](v); } return d; },
      state: function () { return state; }
   };
   return d;
}
var G = this;
G.console = { log: function () { } };
var asked = [];                                  // { url, d }
var allMods = [];                                // what radiant:get_all_mods answers
var elem = { addClass: function () { return elem; }, removeClass: function () { return elem; }, find: function () { return elem; } };
G.$ = function () { return elem; };
$.Deferred = Deferred;
$.ajax = function (o) { var d = Deferred(); asked.push({ url: o.url, d: d }); return d; };
G.Ember = { run: { scheduleOnce: function () { } } };
G.radiant = {
   each: function (o, f) { for (var k in o) { if (Object.prototype.hasOwnProperty.call(o, k)) { f(k, o[k]); } } },
   call: function (name) {
      var d = Deferred();
      if (name === "radiant:get_all_mods") { d.resolve(allMods); }
      else if (name === "radiant:is_steam_present") { d.resolve({ present: true }); }
      else { d.reject("unknown call " + name); }
      return d;
   }
};
G.App = {
   View: { extend: function (def) { return def; } },
   constants: { mods: { mod_status: {}, mod_type: { BASE_MODULE: 0, WORKSHOP_MODULE: 2 }, mod_type_string: { 0: "base", 2: "workshop" }, mod_flag: {} } },
   tooltipHelper: { removeDynamicTooltip: function () { }, createDynamicTooltip: function () { } }
};
eval(src);
var Def = App.StonehearthLoadMatchModsView;
check(!!Def && typeof Def.didInsertElement === "function", "the script defines App.StonehearthLoadMatchModsView");
check(!patched || (typeof Def._shexpBaseHashCheck === "function" && typeof Def._shexpSameHash === "function"), "patched: the two helpers exist");

var SH_STOCK = "38b4726b75564586ec4ba473eb934d0284d42da103cf911aa2d0df3fcdfee63e";
var SH_CUR = "7a53e99271b550003a86ee4406855c5448f21f6981165eba42f28fcd12e23509";
var RAD_STOCK = "629c445b38afc6ce0ffdcd99993f2d24b5f7b33470747671db6a0f07937d9300";
var RAD_CUR = "9edb18fbfc0f3593bf3849f7913cd54202f42719b0129ca11527eadbf035dad7";
var OTHER = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
var PRE = "/stonehearth/ui/stonehearth_expanded_hook/hashsame/";

function names(list) { var r = []; if (list) { for (var i = 0; i < list.length; i++) { r.push(list[i].name); } } return r.sort().join(","); }
// saved: name -> hash; loaded: name -> hash (all user-enabled); answer(url) -> "1" | "0" | null (request fails) | "later"
function run(saved, loaded, answer) {
   asked = [];
   var mods = {}, order = [];
   for (var n in saved) { mods[n] = { hash: saved[n], modType: n === "radiant" || n === "stonehearth" ? 0 : 2, title: n }; order.push(n); }
   allMods = [];
   for (var m in loaded) { allMods.push({ name: m, hash: loaded[m], modType: m === "radiant" || m === "stonehearth" ? 0 : 2, userEnabled: true }); }
   var v = Object.create(Def);
   v._super = function () { };
   v.set = function (k, x) { this[k] = x; };
   v.get = function (k) { return this[k]; };
   v.$ = function () { return elem; };
   v._mods = { mod_order: order, mods: mods };
   v.init();
   v.didInsertElement();
   var pending = [];
   for (var i = 0; i < asked.length; i++) {
      var a = answer(asked[i].url);
      if (a === "later") { pending.push(asked[i]); }
      else if (a === null) { asked[i].d.reject("404"); }
      else { asked[i].d.resolve(a); }
   }
   return { v: v, urls: asked.map(function (x) { return x.url; }), pending: pending };
}
function hookSays(sameUrls) { return function (url) { return sameUrls.indexOf(url) >= 0 ? "1" : "0"; }; }
function noHook(url) { return null; }

// 1. a stock save under Expanded: stonehearth + radiant differ only by our installed build
var r1 = run({ radiant: RAD_STOCK, stonehearth: SH_STOCK, cy_bard: OTHER }, { radiant: RAD_CUR, stonehearth: SH_CUR, cy_bard: OTHER },
   hookSays([PRE + "radiant/" + RAD_STOCK + "/" + RAD_CUR, PRE + "stonehearth/" + SH_STOCK + "/" + SH_CUR]));
if (patched) {
   check(r1.urls.length === 2, "stock save: two questions (radiant, stonehearth), got " + r1.urls.length + ": " + r1.urls.join(" "));
   check(r1.urls.indexOf(PRE + "stonehearth/" + SH_STOCK + "/" + SH_CUR) >= 0, "stock save: question format <mod>/<saved>/<loaded>");
   check(!r1.v.modifiedList, "stock save + hook says same: nothing under Modified (got " + names(r1.v.modifiedList) + ")");
   check(names(r1.v.normalList) === "cy_bard,radiant,stonehearth", "stock save: all three normal (got " + names(r1.v.normalList) + ")");
} else {
   check(r1.urls.length === 0, "stock script: asks the hook nothing");
   check(names(r1.v.modifiedList) === "radiant,stonehearth", "stock script: radiant + stonehearth under Modified (got " + names(r1.v.modifiedList) + ")");
}

// 2. no hook (requests fail): the window is stock
var r2 = run({ stonehearth: SH_STOCK }, { stonehearth: SH_CUR }, noHook);
check(names(r2.v.modifiedList) === "stonehearth", "no hook: stonehearth under Modified (got " + names(r2.v.modifiedList) + ")");

// 3. the hook says "not the same" (an unknown build, or a player-modified archive)
var r3 = run({ stonehearth: OTHER }, { stonehearth: SH_CUR }, hookSays([]));
check(names(r3.v.modifiedList) === "stonehearth", "hook says 0: stonehearth under Modified (got " + names(r3.v.modifiedList) + ")");

// 4. a non-base mod with a different hash is never asked about and stays Modified
var r4 = run({ stonehearth: SH_STOCK, cy_bard: OTHER }, { stonehearth: SH_CUR, cy_bard: SH_CUR },
   hookSays([PRE + "stonehearth/" + SH_STOCK + "/" + SH_CUR, PRE + "cy_bard/" + OTHER + "/" + SH_CUR]));
check(r4.urls.length === (patched ? 1 : 0), "non-base mod: not asked (questions " + r4.urls.join(" ") + ")");
check(names(r4.v.modifiedList) === (patched ? "cy_bard" : "cy_bard,stonehearth"), "non-base mod stays Modified (got " + names(r4.v.modifiedList) + ")");

// 5. equal hashes: no question, normal
var r5 = run({ stonehearth: SH_CUR }, { stonehearth: SH_CUR }, hookSays([]));
check(r5.urls.length === 0 && names(r5.v.normalList) === "stonehearth", "equal hashes: no question, normal");

// 6. the list waits for every answer; one same, one failing request
var r6 = run({ radiant: RAD_STOCK, stonehearth: SH_STOCK }, { radiant: RAD_CUR, stonehearth: SH_CUR }, function () { return "later"; });
if (patched) {
   check(r6.pending.length === 2 && r6.v.normalList === undefined && r6.v.modifiedList === undefined, "list not built before the answers");
   r6.pending[0].d.resolve(r6.pending[0].url.indexOf("/radiant/") > 0 ? "1" : "1");
   check(r6.v.modifiedList === undefined, "list still waits for the second answer");
   r6.pending[1].d.reject("404");
   var sameOne = r6.pending[0].url.indexOf("/radiant/") > 0 ? "radiant" : "stonehearth", other = sameOne === "radiant" ? "stonehearth" : "radiant";
   check(names(r6.v.modifiedList) === other && names(r6.v.normalList) === sameOne, "after both answers: " + sameOne + " normal, " + other + " Modified (got modified " + names(r6.v.modifiedList) + ")");
}

// 7. an old save without hashes / a non-hex value: not asked, stock outcome
var r7 = run({ stonehearth: "" }, { stonehearth: SH_CUR }, hookSays([]));
check(r7.urls.length === 0, "empty saved hash: not asked");
check(names(r7.v.modifiedList) === "stonehearth", "empty saved hash: Modified as in stock (got " + names(r7.v.modifiedList) + ")");

// 8. "1" with whitespace counts; anything else does not
var r8 = run({ stonehearth: SH_STOCK }, { stonehearth: SH_CUR }, function () { return patched ? " 1\n" : "0"; });
check(names(r8.v.modifiedList) === (patched ? "" : "stonehearth"), "reply ' 1\\n' counts as same (patched)");
var r9 = run({ stonehearth: SH_STOCK }, { stonehearth: SH_CUR }, function () { return "10"; });
check(names(r9.v.modifiedList) === "stonehearth", "reply '10' does not count");

// (no WScript.Quit: not supported under this engine; the .ps1 reads the PASS / FAILED line)
WScript.Echo((fail ? "FAILED: " : "PASS: ") + pass + " checks passed, " + fail + " failed (" + (patched ? "patched" : "stock") + " script)");

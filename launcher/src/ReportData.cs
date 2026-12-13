// ReportData.cs - what the bug report adds on top of the redacted files (user decisions 2026-11-22, coordinator list).
// Built from docs\launcher_design.md section 17 and a clean-room description of another mod's diagnostics
// (behaviour only); that mod's code was never read here.
//  - ErrorDigest: stonehearth.log's script errors grouped by a normalised signature (numbers blanked, message + top
//    stack lines), the engine's stack-less echo dropped, counts and first / last time;
//  - NameScrub: names to remove besides paths and the Windows user name: town names (every save's metadata), hearthling
//    names (<game>\stonehearth_expanded\names.txt, written by the game side when present), the Steam display / account names and
//    Steam ids of this PC (Steam's loginusers.vdf). A list that cannot be read is SAID (Notes), never skipped silently;
//  - EnvSummary: versions, the enabled mods with Workshop ids, our switches that differ from the defaults, the fixes
//    the hook refused;
//  - LastRun: how the last game session ended (the hook's session marker when there is one, else Windows' crash record
//    for that process), for the "the last game ended unexpectedly" offer at the next launcher start.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Diagnostics.Eventing.Reader;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace ShExp {

public class ScriptError {
    public string Side, Message, TopFrame, Signature, First, Last;
    public int Count;
    public List<string> Frames = new List<string>();
}

public static class ErrorDigest {
    // "<date> <time> | <side> | <level> | <category> | <text>"
    static readonly Regex Line = new Regex(@"^(\S+) (\S+) \|\s*(\w+) \|\s*\d+ \|\s*[^|]*? \| ?(.*)$", RegexOptions.Compiled);
    // the game's script error blocks: "-- Script Error (lua|native) Begin ---" ... "-- Lua Error End ---"
    public static List<ScriptError> Parse(string log) {
        var groups = new Dictionary<string, ScriptError>();
        ScriptError cur = null; bool stack = false;
        foreach (var raw in log.Split('\n')) {
            var m = Line.Match(raw.TrimEnd('\r'));
            if (!m.Success) continue;
            string time = m.Groups[2].Value, side = m.Groups[3].Value, text = m.Groups[4].Value;
            int dot = time.IndexOf('.'); if (dot > 0) time = time.Substring(0, dot);
            if (text.StartsWith("-- Script Error", StringComparison.Ordinal) && text.Contains("Begin")) { cur = new ScriptError { Side = side, First = time, Last = time }; stack = false; continue; }
            if (cur == null) continue;
            if (text.StartsWith("-- Lua Error End", StringComparison.Ordinal)) { Close(cur, groups); cur = null; continue; }
            string t = text.Trim();
            if (t == "stack traceback:") { stack = true; continue; }
            if (stack) { if (t.Length > 0 && cur.Frames.Count < 12) cur.Frames.Add(t.Length > 160 ? t.Substring(0, 160) : t); }
            else if (t.Length > 0) cur.Message = cur.Message == null ? t : cur.Message.Length < 300 ? cur.Message + " " + t : cur.Message;
        }
        return groups.Values.OrderByDescending(e => e.Count).ThenBy(e => e.First, StringComparer.Ordinal).ToList();
    }
    static void Close(ScriptError e, Dictionary<string, ScriptError> groups) {
        e.Message = (e.Message ?? "").Length > 300 ? e.Message.Substring(0, 300) : (e.Message ?? "");
        // the engine logs a second "c++ exception: lua runtime error" for a Lua error raised in an engine-called function:
        // an echo of the error logged just before it (it would be the biggest group), dropped
        if (Regex.IsMatch(e.Message, @"^c\+\+ exception: lua runtime error\.?$", RegexOptions.IgnoreCase)) return;
        e.TopFrame = e.Frames.FirstOrDefault(f => !f.StartsWith("[C]")) ?? e.Frames.FirstOrDefault() ?? "";
        string norm = Regex.Replace(e.Side + "|" + e.Message + "|" + string.Join("|", e.Frames.Take(3)), @"\d+", "#");
        string key = Short(norm);
        ScriptError g;
        if (groups.TryGetValue(key, out g)) { g.Count++; g.Last = e.Last; return; }
        e.Signature = key; e.Count = 1; groups[key] = e;
    }
    static string Short(string s) { using (var h = SHA1.Create()) return Hash.Hex(h.ComputeHash(Encoding.UTF8.GetBytes(s))).Substring(0, 8).ToLowerInvariant(); }
    static string Cell(string s, int max) { s = (s ?? "").Replace("|", "\\|").Replace("\r", " ").Replace("\n", " "); return s.Length > max ? s.Substring(0, max - 1) + "…" : s; }
    // the issue body's table (at most `rows` groups) and the zip's full list
    public static string Table(List<ScriptError> errs, int rows) {
        if (errs.Count == 0) return "No script errors in the game log of the last run.\n";
        var sb = new StringBuilder();
        sb.Append(errs.Sum(e => e.Count) + " script error(s) of " + errs.Count + " kind(s) in the game log of the last run" + (errs.Count > rows ? " (top " + rows + "; all in the zip)" : "") + ":\n\n");
        sb.Append("| count | time | side | error | where |\n|---:|---|---|---|---|\n");
        foreach (var e in errs.Take(rows))
            sb.Append("| " + e.Count + " | " + e.First + (e.Last != e.First ? "–" + e.Last : "") + " | " + e.Side + " | " + Cell(e.Message, 110) + " | " + Cell(e.TopFrame, 70) + " |\n");
        return sb.ToString();
    }
    public static string Full(List<ScriptError> errs) {
        var sb = new StringBuilder();
        foreach (var e in errs) {
            sb.Append("[" + e.Signature + "] x" + e.Count + "  " + e.First + (e.Last != e.First ? " - " + e.Last : "") + "  " + e.Side + "\n  " + e.Message + "\n");
            foreach (var f in e.Frames) sb.Append("    " + f + "\n");
            sb.Append("\n");
        }
        return sb.Length == 0 ? "No script errors.\n" : sb.ToString();
    }
    // the issue title's part: the top error, short
    public static string TitlePart(List<ScriptError> errs) {
        if (errs.Count == 0) return "";
        string m = Regex.Replace(errs[0].Message, @"^c\+\+ exception: ", "");
        return m.Length > 70 ? m.Substring(0, 69) + "…" : m;
    }
}

public static class NameScrub {
    public class Result {
        public List<string> Names = new List<string>(); public List<string> Notes = new List<string>(); public int Towns, Hearthlings, Steam;
        public List<string> NotesEn = new List<string>();   // the same notes in English (summary.txt; Notes: the player's language, the window)
        public void Note(Func<string> text) { Notes.Add(text()); using (L.English()) NotesEn.Add(text()); }
    }
    // words of a town or hearthling name that are common words stay (a town "Small Goblin Clan" must not blank every
    // "Goblin" in the logs); the whole name always goes
    static readonly HashSet<string> Common = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
        "town", "towns", "village", "ville", "city", "clan", "kingdom", "empire", "small", "great", "little", "goblin", "goblins",
        "creative", "expedition", "new", "old", "the", "and", "hearth", "hearthling", "stone", "camp", "fort", "castle", "valley",
        "river", "lake", "hill", "hills", "mountain", "forest", "north", "south", "east", "west", "serene", "league", "guard",
        "keep", "port", "haven", "rock", "wood", "woods", "field", "fields", "farm", "mine", "mines", "tower", "bridge" };
    // never a name, not even a whole one: the game's and our product's names are in every log line that matters (the
    // 2026-12-07 report: a save named with "Expanded" turned "Stonehearth Expanded launcher" into "Stonehearth <name>
    // launcher" in system.txt); a town called just that is no secret either
    static readonly HashSet<string> Ours = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
        "stonehearth", "expanded", "stonehearth expanded" };
    public static Result Collect(string game) {
        var r = new Result();
        var set = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        Action<string, bool> add = (name, words) => {
            name = (name ?? "").Trim();
            if (name.Length < 3 || Ours.Contains(name)) return;
            set.Add(name);
            if (words) foreach (var w in Regex.Split(name, @"[^\p{L}\p{N}']+"))
                if (w.Length >= 4 && char.IsUpper(w[0]) && !Common.Contains(w) && !Ours.Contains(w)) set.Add(w);
        };
        // town names: every save's metadata.json
        try {
            string saves = Path.Combine(game, "saved_games");
            if (Directory.Exists(saves))
                foreach (var d in Directory.GetDirectories(saves)) {
                    string f = Path.Combine(d, "metadata.json");
                    if (!File.Exists(f)) continue;
                    var j = new JavaScriptSerializer().DeserializeObject(File.ReadAllText(f)) as Dictionary<string, object>;
                    if (j == null) continue;
                    object v;
                    if (j.TryGetValue("town_name", out v)) { add(v as string, true); r.Towns++; }
                    if (j.TryGetValue("name", out v)) add(v as string, true);
                }
        } catch (Exception e) { r.Note(() => L.F("report.note_towns", "Town names could not be read from your saves ({0}), so they are NOT removed.", e.Message)); }
        // hearthling names: the game side's list, when it writes one (one name per line)
        string nf = Path.Combine(game, "stonehearth_expanded", "names.txt");
        try {
            if (File.Exists(nf)) foreach (var l in File.ReadAllLines(nf)) { add(l, true); r.Hearthlings++; }
            else r.Note(() => L.T("report.note_no_names", "Hearthling names: the game has not written a name list yet, so they are NOT removed. Look through the zip before you attach it."));
        } catch (Exception e) { r.Note(() => L.F("report.note_names", "Hearthling names could not be read ({0}), so they are NOT removed.", e.Message)); }
        // Steam: the display and account names of this PC's Steam users, and their Steam ids
        try {
            string steam = Steam.SteamDir(), lu = steam == null ? null : Path.Combine(steam, "config", "loginusers.vdf");
            if (lu != null && File.Exists(lu)) {
                string text; using (var s = new FileStream(lu, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) using (var rd = new StreamReader(s)) text = rd.ReadToEnd();
                var users = Vdf.Obj(Vdf.Parse(text).Root, "users");
                if (users != null) foreach (var kv in users) {
                    var u = kv.Value as Dictionary<string, object>;
                    add(Vdf.Str(u, "PersonaName"), false); add(Vdf.Str(u, "AccountName"), false);
                    if (kv.Key.Length >= 10) set.Add(kv.Key);
                    r.Steam++;
                }
            } else r.Note(() => L.T("report.note_no_steam", "Steam names: Steam's user list was not found, so your Steam name is NOT removed."));
        } catch (Exception e) { r.Note(() => L.F("report.note_steam", "Steam names could not be read ({0}), so your Steam name is NOT removed.", e.Message)); }
        r.Names = set.Where(n => n.Length >= 3).OrderByDescending(n => n.Length).ToList();
        return r;
    }
    // one pass: every name as a whole word (longest first), case-insensitive; Steam ids (7656119 + 10 digits) too
    public static Regex Pattern(List<string> names) {
        var parts = names.Select(n => Regex.Escape(n)).ToList();
        parts.Add(@"7656119\d{10}");
        return new Regex(@"(?<![\p{L}\p{N}_])(?:" + string.Join("|", parts) + @")(?![\p{L}\p{N}_])", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    }
}

public static class EnvSummary {
    public static string GameVersion(string gameLog) { var m = Regex.Match(gameLog ?? "", @"Stonehearth Version ([\d.]+ \(x\d+\))"); return m.Success ? m.Groups[1].Value : "?"; }
    public static string HookVersion(string hookLog) { var m = Regex.Match(hookLog ?? "", @"\] version (\S+)"); return m.Success ? m.Groups[1].Value : "?"; }
    // the game's own mods (in <game>\mods of every install) and ours (stonehearth_expanded_*): not listed as "mods"
    static readonly string[] StockMods = { "autotest_framework", "debugtools", "microworld", "northern_alliance", "radiant", "rayyas_children",
                                           "stonehearth", "stonehearth_autotest", "stonehearth_tests" };
    static bool Listed(string name) {
        return !StockMods.Contains(name, StringComparer.OrdinalIgnoreCase) && !name.StartsWith("stonehearth_expanded", StringComparison.OrdinalIgnoreCase);
    }
    // the mods in a folder: <name>.smod files and <name>\ folders with a manifest.json
    static IEnumerable<string> ModsIn(string dir) {
        var r = new List<string>();
        try {
            if (!Directory.Exists(dir)) return r;
            foreach (var f in Directory.GetFiles(dir, "*.smod")) r.Add(Path.GetFileNameWithoutExtension(f));
            foreach (var d in Directory.GetDirectories(dir)) if (File.Exists(Path.Combine(d, "manifest.json"))) r.Add(Path.GetFileName(d));
        } catch { }
        return r;
    }
    // the mods the game loads, "name (Workshop id)" or "name (local)", sorted by name. The game loads every mod in a
    // Workshop item folder (Manager.WorkshopDirs: <library>\steamapps\workshop\content\253250\<id>\) and in <game>\mods
    // unless it is switched off in user_settings.json (mods -> steam_workshop / zip / directory -> name -> enabled: false). A mod
    // with no entry there is ON: only mods the player switched in the game's mod manager have one, so reading the entries
    // alone missed every subscribed mod never switched (GitHub issue 8: "0 mods, ACE off" for a game with ACE and 58
    // other Workshop mods). The same rule as Manager.Ace. disabled = the installed mods switched off.
    public static List<string> Mods(string game, out int disabled) {
        int off = 0;
        Dictionary<string, object> settings = null;
        try {
            string us = Path.Combine(game, "user_settings.json");
            if (File.Exists(us)) {
                var j = new JavaScriptSerializer { MaxJsonLength = int.MaxValue }.DeserializeObject(File.ReadAllText(us)) as Dictionary<string, object>;
                settings = j != null && j.ContainsKey("mods") ? j["mods"] as Dictionary<string, object> : null;
            }
        } catch { }
        Func<string, string, bool> on = (src, name) => {
            var list = settings != null && settings.ContainsKey(src) ? settings[src] as Dictionary<string, object> : null;
            var o = list != null && list.ContainsKey(name) ? list[name] as Dictionary<string, object> : null;   // exact name, as Manager.Ace
            return o == null || !o.ContainsKey("enabled") || !(o["enabled"] is bool) || (bool)o["enabled"];
        };
        var found = new List<KeyValuePair<string, string>>();   // name, "name (where)"
        Action<string, string, string> add = (src, name, where) => {
            if (!Listed(name)) return;
            if (!on(src, name)) { off++; return; }
            found.Add(new KeyValuePair<string, string>(name, name + " (" + where + ")"));
        };
        // (the game's own source keys, as Manager.Ace: "zip" for a mods\ .smod, "directory" for a mods\ folder; "local" is
        // not one, so before 1.0 a local mod switched off was listed as on)
        string localMods = Path.Combine(game, "mods");
        foreach (var name in ModsIn(localMods)) add(File.Exists(Path.Combine(localMods, name + ".smod")) ? "zip" : "directory", name, "local");
        foreach (var ws in Manager.WorkshopDirs(game)) {
            try {
                if (!Directory.Exists(ws)) continue;
                foreach (var d in Directory.GetDirectories(ws))
                    foreach (var name in ModsIn(d)) add("steam_workshop", name, Path.GetFileName(d));
            } catch { }
        }
        disabled = off;
        return found.OrderBy(kv => kv.Key, StringComparer.OrdinalIgnoreCase).ThenBy(kv => kv.Value, StringComparer.OrdinalIgnoreCase).Select(kv => kv.Value).Distinct().ToList();
    }
    // the last n lines of a (redacted) log, each cut to 300 characters
    public static string Tail(string log, int n) {
        var lines = (log ?? "").Replace("\r", "").TrimEnd('\n').Split('\n');
        if (lines.Length == 1 && lines[0].Length == 0) return "(empty or not found)\n";
        return string.Join("\n", lines.Skip(Math.Max(0, lines.Length - n)).Select(l => l.Length > 300 ? l.Substring(0, 299) + "…" : l)) + "\n";
    }
    // our switches the player changed: features.user.ini (the recommended set is features.ini)
    public static List<string> ChangedSwitches(string game) {
        var r = new List<string>();
        try {
            string f = Path.Combine(game, "x64", "stonehearth_expanded", "features.user.ini");
            if (File.Exists(f)) foreach (var l in File.ReadAllLines(f)) { string t = l.Trim(); if (t.Length > 0 && t[0] != '#' && t[0] != ';' && t.Contains("=")) r.Add(t); }
        } catch { }
        return r;
    }
    // the fixes the hook did not install ("REFUSED ..." lines of the last run's hook.log)
    public static List<string> Refused(string hookLog) {
        return (hookLog ?? "").Split('\n').Where(l => l.Contains("REFUSED"))
            .Select(l => { string t = Regex.Replace(l.Trim(), @"^\S+ \[\s*\d+\] ", ""); return t.Length > 140 ? t.Substring(0, 139) + "…" : t; })
            .Distinct().ToList();
    }
}

public class LastRunRec {
    public int Pid { get; set; }
    public long Start { get; set; }       // Unix seconds
    public string Mode { get; set; }      // "expanded" / "stock"
    public bool Handled { get; set; }     // the launcher has already said what it found
}

public static class LastRun {
    public const string RecordFile = "last_run.json", SessionFile = "session.json", NamesFile = "names.txt";
    static string RecPath(string game) { return Path.Combine(game, "stonehearth_expanded", RecordFile); }
    // right after the game started (its pid; PLAY and Play without Expanded)
    public static void Record(string game, int pid, string mode) {
        if (pid <= 0) return;
        try { Fs.WriteAllText(RecPath(game), new JavaScriptSerializer().Serialize(new LastRunRec { Pid = pid, Start = DateTimeOffset.UtcNow.ToUnixTimeSeconds(), Mode = mode })); }
        catch (Exception e) { Log.W("last run record: " + e.Message); }
    }
    public class Verdict {
        public string Text, Code, Module, Phase; public double Minutes; public string Source;
        public string TextEn;   // Text in English (the bug report; Text: the player's language, the window)
        // where it crashed (GitHub issue 8): the hook's crash record (session.h: module + offset, what the access touched,
        // the thread, our version, the unwound stack), else Windows' crash record (module + fault offset). Module = Where.
        public string Where, Access, Addr, Thread, HookVersion;
        public List<string> Stack = new List<string>();
    }
    // a crash record's text: module names, offsets, versions only (the hook writes nothing else; anything else is "?")
    static string CleanText(string x) {
        if (string.IsNullOrWhiteSpace(x)) return null;
        x = Regex.Replace(x.Trim(), @"[^A-Za-z0-9._+\- ]", "?");
        return x.Length > 80 ? x.Substring(0, 80) : x;
    }
    static string Field(Dictionary<string, object> s, string key) { return s.ContainsKey(key) ? CleanText(s[key] as string) : null; }
    // what is known about the last session's end; null = nothing to say (a normal exit, unknown, still running, said)
    public static Verdict Check(string game, bool markHandled) {
        LastRunRec rec;
        try { if (!File.Exists(RecPath(game))) return null; rec = new JavaScriptSerializer().Deserialize<LastRunRec>(File.ReadAllText(RecPath(game))); }
        catch (Exception e) { Log.W("last run record unreadable: " + e.Message); return null; }
        if (rec == null || rec.Handled || rec.Pid <= 0) return null;
        try {
            var p = Process.GetProcessById(rec.Pid);
            string img = Manager.ImagePath(rec.Pid);
            if (!p.HasExited && img != null && img.StartsWith(Fs.Full(game) + "\\", StringComparison.OrdinalIgnoreCase)) return null;   // still running
        } catch { }   // gone
        var start = DateTimeOffset.FromUnixTimeSeconds(rec.Start);
        Verdict v = null;
        // 1. the hook's session marker (when the hook writes one): {"pid":N,"state":"running|exited|crashed","heartbeat":unix,"phase":"menu|world","code":"..."}
        try {
            string sf = Path.Combine(game, "stonehearth_expanded", SessionFile);
            if (File.Exists(sf)) {
                var s = new JavaScriptSerializer().DeserializeObject(File.ReadAllText(sf)) as Dictionary<string, object>;
                if (s != null && s.ContainsKey("pid") && Convert.ToInt32(s["pid"]) == rec.Pid) {
                    string state = s.ContainsKey("state") ? s["state"] as string : null;
                    if (state == "exited") { Done(game, rec, markHandled); return null; }
                    // "code" is null unless the state is "crashed" (startup-stall cfe3b37); a missing / zero code falls back to
                    // Windows' crash record below, never "exception 0x0"
                    string sc = state == "crashed" && s.ContainsKey("code") ? s["code"] as string : null;
                    if (sc != null && Regex.IsMatch(sc.Trim(), @"^(0x)?0*$", RegexOptions.IgnoreCase)) sc = null;
                    v = new Verdict { Source = "the game's session marker", Phase = s.ContainsKey("phase") ? s["phase"] as string : null, Code = string.IsNullOrWhiteSpace(sc) ? null : sc.Trim() };
                    if (s.ContainsKey("heartbeat")) v.Minutes = (Convert.ToInt64(s["heartbeat"]) - rec.Start) / 60.0;
                    if (state == "crashed") {
                        v.Where = Field(s, "where"); v.Access = Field(s, "access"); v.Addr = Field(s, "addr"); v.Thread = Field(s, "thread"); v.HookVersion = Field(s, "hook");
                        var frames = s.ContainsKey("stack") ? s["stack"] as object[] : null;
                        if (frames != null) v.Stack = frames.Select(x => CleanText(x as string)).Where(x => x != null).Take(32).ToList();
                    }
                }
            }
        } catch (Exception e) { Log.W("session marker: " + e.Message); }
        // 2. Windows' own record of a crash of that process (Application log, "Application Error" 1000)
        string code, module, offset; DateTime at;
        if (WerCrash(rec.Pid, start.UtcDateTime, out code, out module, out offset, out at)) {
            v = v ?? new Verdict { Source = "Windows' crash record" };
            v.Code = v.Code ?? code;
            if (v.Where == null && !string.IsNullOrEmpty(module)) v.Where = CleanText(module + (offset != null ? "+" + offset : ""));
            if (v.Minutes <= 0) v.Minutes = (at.ToUniversalTime() - start.UtcDateTime).TotalMinutes;
        }
        Done(game, rec, markHandled);
        if (v == null) return null;
        v.Module = v.Where;
        Func<string> describe = () =>
            L.F("lastrun.ended", "The last game session ({0}, started {1}) ended unexpectedly",
                rec.Mode == "stock" ? L.T("lastrun.mode_stock", "without Stonehearth Expanded") : L.T("lastrun.mode_expanded", "Stonehearth Expanded"), start.ToLocalTime().ToString("yyyy-MM-dd HH:mm")) +
            (v.Minutes > 0 ? " " + L.F("lastrun.after", "after about {0} min", Math.Max(1, (int)Math.Round(v.Minutes))) : "") +
            (v.Phase != null ? " " + (v.Phase == "world" ? L.T("lastrun.in_game", "(in a game)") : L.T("lastrun.in_menu", "(in the menu)")) : "") +
            (v.Code != null ? ": " + (v.Module != null ? L.F("lastrun.exception_in", "exception {0} in {1}", v.Code, v.Module) : L.F("lastrun.exception", "exception {0}", v.Code)) : "") + ".";
        v.Text = describe();
        using (L.English()) v.TextEn = describe();
        Log.W("last run: " + v.TextEn + " (" + v.Source + ")");
        return v;
    }
    static void Done(string game, LastRunRec rec, bool markHandled) {
        if (!markHandled) return;
        try { rec.Handled = true; Fs.WriteAllText(RecPath(game), new JavaScriptSerializer().Serialize(rec)); } catch { }
    }
    // offset: the fault offset in that module ("0xB8F090"), null when the record has none
    static bool WerCrash(int pid, DateTime sinceUtc, out string code, out string module, out string offset, out DateTime at) {
        code = module = offset = null; at = DateTime.MinValue;
        try {
            string q = "*[System[Provider[@Name='Application Error'] and (EventID=1000) and TimeCreated[@SystemTime>='" + sinceUtc.ToString("yyyy-MM-ddTHH:mm:ss.fffZ") + "']]]";
            using (var rd = new EventLogReader(new EventLogQuery("Application", PathType.LogName, q)))
                for (EventRecord e = rd.ReadEvent(); e != null; e = rd.ReadEvent())
                    using (e) {
                        var p = e.Properties.Select(x => x.Value == null ? "" : x.Value.ToString()).ToList();
                        // the original or the lower-memory copy PLAY starts
                        if (p.Count < 9 || !Product.GameProcessNames.Any(nm => string.Equals(p[0], nm + ".exe", StringComparison.OrdinalIgnoreCase))) continue;
                        int ep; string h = p[8].StartsWith("0x", StringComparison.OrdinalIgnoreCase) ? p[8].Substring(2) : p[8];
                        if (!int.TryParse(h, System.Globalization.NumberStyles.HexNumber, null, out ep) || ep != pid) continue;
                        code = "0x" + p[6].Replace("0x", "").ToUpperInvariant(); module = p[3]; at = e.TimeCreated ?? DateTime.Now;
                        offset = FaultOffset(p.Count > 7 ? p[7] : null);
                        return true;
                    }
        } catch (Exception ex) { Log.W("crash record lookup: " + ex.Message); }
        return false;
    }
    // Windows' "fault offset" ("0x0000000000b8f090") as "0xB8F090"; null when it is not hex
    public static string FaultOffset(string raw) {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        string h = raw.Trim(); if (h.StartsWith("0x", StringComparison.OrdinalIgnoreCase)) h = h.Substring(2);
        if (h.Length == 0 || h.Length > 16 || !Regex.IsMatch(h, "^[0-9A-Fa-f]+$")) return null;
        h = h.TrimStart('0').ToUpperInvariant();
        return "0x" + (h.Length > 0 ? h : "0");
    }
    // who owns a crash frame's module, for the reader of a report ("stonehearthd.dll+0x..." -> "the game's engine")
    public static string Owner(string where) {
        string m = (where ?? "").Split('+')[0].Trim().ToLowerInvariant();
        if (m.StartsWith("no module")) return "no module: freed or generated code";
        if (m == "stonehearthd.dll") return "the game's engine";
        if (m == "stonehearth.exe" || m == "stonehearth_expanded.exe") return "the game's exe";
        if (m.StartsWith("stonehearth_expanded")) return "Stonehearth Expanded's hook";
        if (m == "lua-5.1.5.dll") return "Lua (ours in Expanded mode)";
        if (m == "libcef.dll") return "the game's UI browser (CEF)";
        if (new[] { "ntdll.dll", "kernelbase.dll", "kernel32.dll", "ucrtbase.dll", "user32.dll", "win32u.dll", "gdi32.dll", "d3d11.dll", "dxgi.dll", "opengl32.dll" }.Contains(m) ||
            m.StartsWith("msvcp") || m.StartsWith("vcruntime")) return "Windows";
        if (new[] { "nvoglv", "nvwgf", "nvd3d", "atio6axx", "atig6", "amdxx", "aticfx", "amdvlk", "ig9icd", "igxelpicd", "igd" }.Any(p => m.StartsWith(p))) return "the GPU driver";
        return "another program's module (driver, overlay or antivirus?)";
    }
}

}

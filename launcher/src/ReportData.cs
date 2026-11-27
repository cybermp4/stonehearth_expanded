// ReportData.cs - what the bug report adds on top of the redacted files (user decisions 2026-11-22, coordinator list).
// Built from docs\launcher_design.md section 17 and the clean-room description of AOC's diagnostics
// (aoc_report_system_cleanroom.md, behaviour only); AOC's code was never read here.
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
    public class Result { public List<string> Names = new List<string>(); public List<string> Notes = new List<string>(); public int Towns, Hearthlings, Steam; }
    // words of a town or hearthling name that are common words stay (a town "Small Goblin Clan" must not blank every
    // "Goblin" in the logs); the whole name always goes
    static readonly HashSet<string> Common = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
        "town", "towns", "village", "ville", "city", "clan", "kingdom", "empire", "small", "great", "little", "goblin", "goblins",
        "creative", "expedition", "new", "old", "the", "and", "hearth", "hearthling", "stone", "camp", "fort", "castle", "valley",
        "river", "lake", "hill", "hills", "mountain", "forest", "north", "south", "east", "west", "serene", "league", "guard",
        "keep", "port", "haven", "rock", "wood", "woods", "field", "fields", "farm", "mine", "mines", "tower", "bridge" };
    public static Result Collect(string game) {
        var r = new Result();
        var set = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        Action<string, bool> add = (name, words) => {
            name = (name ?? "").Trim();
            if (name.Length < 3) return;
            set.Add(name);
            if (words) foreach (var w in Regex.Split(name, @"[^\p{L}\p{N}']+"))
                if (w.Length >= 4 && char.IsUpper(w[0]) && !Common.Contains(w)) set.Add(w);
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
        } catch (Exception e) { r.Notes.Add("Town names could not be read from your saves (" + e.Message + "), so they are NOT removed."); }
        // hearthling names: the game side's list, when it writes one (one name per line)
        string nf = Path.Combine(game, "stonehearth_expanded", "names.txt");
        try {
            if (File.Exists(nf)) foreach (var l in File.ReadAllLines(nf)) { add(l, true); r.Hearthlings++; }
            else r.Notes.Add("Hearthling names: the game has not written a name list yet, so they are NOT removed. Look through the zip before you attach it.");
        } catch (Exception e) { r.Notes.Add("Hearthling names could not be read (" + e.Message + "), so they are NOT removed."); }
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
            } else r.Notes.Add("Steam names: Steam's user list was not found, so your Steam name is NOT removed.");
        } catch (Exception e) { r.Notes.Add("Steam names could not be read (" + e.Message + "), so your Steam name is NOT removed."); }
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
    // the enabled mods (user_settings.json "mods" -> "steam_workshop" / "local" -> name -> enabled) with their Workshop
    // ids (the folder <library>\steamapps\workshop\content\253250\<id> that holds <name>.smod or <name>\)
    public static List<string> Mods(string game, out int disabled) {
        disabled = 0;
        var ids = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        try {
            var libs = new List<string>();
            int i = game.IndexOf(@"\steamapps\", StringComparison.OrdinalIgnoreCase);
            if (i > 0) libs.Add(game.Substring(0, i));
            libs.AddRange(Steam.Libraries(Steam.SteamDir()));
            foreach (var lib in libs.Distinct(StringComparer.OrdinalIgnoreCase)) {
                string ws = Path.Combine(lib, "steamapps", "workshop", "content", Product.AppId.ToString());
                if (!Directory.Exists(ws)) continue;
                foreach (var d in Directory.GetDirectories(ws))
                    foreach (var e in Directory.GetFileSystemEntries(d))
                        ids[Path.GetFileNameWithoutExtension(e)] = Path.GetFileName(d);
            }
        } catch { }
        var r = new List<string>();
        try {
            string us = Path.Combine(game, "user_settings.json");
            var j = new JavaScriptSerializer { MaxJsonLength = int.MaxValue }.DeserializeObject(File.ReadAllText(us)) as Dictionary<string, object>;
            var mods = j != null && j.ContainsKey("mods") ? j["mods"] as Dictionary<string, object> : null;
            if (mods != null)
                foreach (var src in new[] { "steam_workshop", "local" }) {
                    var list = mods.ContainsKey(src) ? mods[src] as Dictionary<string, object> : null;
                    if (list == null) continue;
                    foreach (var kv in list) {
                        var o = kv.Value as Dictionary<string, object>;
                        bool on = o == null || !o.ContainsKey("enabled") || !(o["enabled"] is bool) || (bool)o["enabled"];
                        if (!on) { disabled++; continue; }
                        string id; r.Add(kv.Key + (ids.TryGetValue(kv.Key, out id) ? " (" + id + ")" : src == "local" ? " (local)" : ""));
                    }
                }
        } catch { }
        return r;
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
    public class Verdict { public string Text, Code, Module, Phase; public double Minutes; public string Source; }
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
                }
            }
        } catch (Exception e) { Log.W("session marker: " + e.Message); }
        // 2. Windows' own record of a crash of that process (Application log, "Application Error" 1000)
        string code, module; DateTime at;
        if (WerCrash(rec.Pid, start.UtcDateTime, out code, out module, out at)) {
            v = v ?? new Verdict { Source = "Windows' crash record" };
            v.Code = v.Code ?? code; v.Module = module;
            if (v.Minutes <= 0) v.Minutes = (at.ToUniversalTime() - start.UtcDateTime).TotalMinutes;
        }
        Done(game, rec, markHandled);
        if (v == null) return null;
        v.Text = "The last game session (" + (rec.Mode == "stock" ? "without Stonehearth Expanded" : "Stonehearth Expanded") + ", started " + start.ToLocalTime().ToString("yyyy-MM-dd HH:mm") + ") ended unexpectedly" +
                 (v.Minutes > 0 ? " after about " + Math.Max(1, (int)Math.Round(v.Minutes)) + " min" : "") +
                 (v.Phase != null ? " (" + (v.Phase == "world" ? "in a game" : "in the menu") + ")" : "") +
                 (v.Code != null ? ": exception " + v.Code + (v.Module != null ? " in " + v.Module : "") : "") + ".";
        Log.W("last run: " + v.Text + " (" + v.Source + ")");
        return v;
    }
    static void Done(string game, LastRunRec rec, bool markHandled) {
        if (!markHandled) return;
        try { rec.Handled = true; Fs.WriteAllText(RecPath(game), new JavaScriptSerializer().Serialize(rec)); } catch { }
    }
    static bool WerCrash(int pid, DateTime sinceUtc, out string code, out string module, out DateTime at) {
        code = module = null; at = DateTime.MinValue;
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
                        return true;
                    }
        } catch (Exception ex) { Log.W("crash record lookup: " + ex.Message); }
        return false;
    }
}

}

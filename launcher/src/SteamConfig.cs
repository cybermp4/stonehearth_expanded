// SteamConfig.cs - Stonehearth's launch option in Steam, the S2 path (2026-11-23 a button, by itself since 1.1.2, see Auto below)
// ("<launcher>" %command%), written into Steam's own userdata\<id>\config\localconfig.vdf so that Steam's Play button
// starts Stonehearth Expanded. Rules (docs\launcher_design.md section 22):
//  - Install, an update and every start of the launcher set it (user 2026-12-06, GitHub issue 20: no question, no Settings
//    row); the uninstall puts it back; a player who clears it in Steam keeps it cleared;
//  - Steam must be fully closed (no steam.exe): Steam keeps the file in memory and writes it back when it exits. "Close
//    Steam now" asks Steam itself to shut down (steam.exe -shutdown) and waits; Steam is never killed;
//  - every account whose localconfig.vdf has Stonehearth (apps\253250): a timestamped copy next to the file first
//    (localconfig.vdf.shexp_<yyyyMMdd_HHmmss>.bak), then ONLY apps\253250\LaunchOptions changes - a text edit of that
//    one value; every other byte of the file stays as it was;
//  - the player's own options stay: "<launcher>" %command% <their options>; a value that already has %command% (another
//    tool wraps the game) is left alone for that account and named;
//  - after writing, the file is read and parsed again: the value must be the new one and every other key and value
//    the same as before, else the copy is put back and the player told;
//  - Remove (and Uninstall) puts back exactly the previous value (or no LaunchOptions at all, if there was none) where
//    the value is still ours; a value changed since is left alone and named.
// What was changed is recorded in <game>\stonehearth_expanded\steam_launch_option.json (file, previous value, ours, the copy).
// Dev builds (tests): SHEXP_TEST_STEAM_DIR names a fixture Steam folder and SHEXP_TEST_STEAM_RUNNING (0 / 1) stands in
// for Steam's process (with it set, the real Steam is never asked, closed or looked at); a dev build refuses to write
// anything inside the registry's real Steam folder and never closes the real Steam. Release builds ignore both.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

namespace ShExp {

// Valve KeyValues text with token positions: lets one value be replaced, added or removed while every other byte stays.
public static class VdfText {
    public class Tok { public int Start, End; public char Kind; public string Value; }   // Kind: 's' quoted, 'w' bare, '{', '}'
    public class Node {
        public string Key; public Tok KeyTok, ValTok; public int Open = -1, Close = -1;   // ValTok: a value; Open/Close: a block's brace tokens
        public List<Node> Kids = new List<Node>();
        public Node Kid(string k) { return Kids.FirstOrDefault(n => string.Equals(n.Key, k, StringComparison.OrdinalIgnoreCase)); }
    }
    public static List<Tok> Lex(string t) {
        var r = new List<Tok>(); int i = 0;
        while (i < t.Length) {
            char c = t[i];
            if (char.IsWhiteSpace(c)) { i++; continue; }
            if (c == '/' && i + 1 < t.Length && t[i + 1] == '/') { while (i < t.Length && t[i] != '\n') i++; continue; }
            if (c == '{' || c == '}') { r.Add(new Tok { Start = i, End = i + 1, Kind = c, Value = c.ToString() }); i++; continue; }
            if (c == '"') {
                int s = i++; var sb = new StringBuilder(); bool closed = false;
                while (i < t.Length) {
                    if (t[i] == '\\' && i + 1 < t.Length) { char n = t[i + 1]; sb.Append(n == 'n' ? '\n' : n == 't' ? '\t' : n); i += 2; continue; }
                    if (t[i] == '"') { closed = true; i++; break; }
                    sb.Append(t[i++]);
                }
                if (!closed) throw new FormatException("a quoted string is not closed (at " + s + ")");
                r.Add(new Tok { Start = s, End = i, Kind = 's', Value = sb.ToString() }); continue;
            }
            int b = i; while (i < t.Length && !char.IsWhiteSpace(t[i]) && t[i] != '{' && t[i] != '}' && t[i] != '"') i++;
            r.Add(new Tok { Start = b, End = i, Kind = 'w', Value = t.Substring(b, i - b) });
        }
        return r;
    }
    // the whole file as a tree; FormatException on anything that is not well-formed (an unbalanced brace, a key without
    // a value): such a file is never edited
    public static Node Parse(List<Tok> toks) {
        var root = new Node(); int i = 0;
        ParseBlock(toks, ref i, root, false);
        if (i != toks.Count) throw new FormatException("text after the last block");
        return root;
    }
    static void ParseBlock(List<Tok> toks, ref int i, Node into, bool nested) {
        while (i < toks.Count) {
            var k = toks[i];
            if (k.Kind == '}') { if (!nested) throw new FormatException("a closing brace without its block (at " + k.Start + ")"); into.Close = i; i++; return; }
            if (k.Kind == '{') throw new FormatException("a block without a key (at " + k.Start + ")");
            if (i + 1 >= toks.Count) throw new FormatException("a key without a value at the end (" + k.Value + ")");
            var v = toks[i + 1];
            var n = new Node { Key = k.Value, KeyTok = k };
            if (v.Kind == '{') { n.Open = i + 1; i += 2; ParseBlock(toks, ref i, n, true); if (n.Close < 0) throw new FormatException("the block '" + k.Value + "' is not closed"); }
            else if (v.Kind == '}') throw new FormatException("the key '" + k.Value + "' has no value");
            else { n.ValTok = v; i += 2; }
            into.Kids.Add(n);
        }
        if (nested) throw new FormatException("a block is not closed");
    }
    // every key = value in file order, with its path ("a/b/c"): what must not change except the one value
    public static List<string> Flat(Node root) {
        var r = new List<string>();
        Action<Node, string> walk = null;
        walk = (n, p) => { foreach (var k in n.Kids) { string kp = p + "/" + k.Key; if (k.ValTok != null) r.Add(kp + "=" + k.ValTok.Value); else { r.Add(kp + "{"); walk(k, kp); r.Add(kp + "}"); } } };
        walk(root, "");
        return r;
    }
    public static string Quote(string v) { return "\"" + v.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\""; }
}

public static class SteamConfig {
    public const string File_ = "localconfig.vdf";
    static readonly string[] AppPath = { "UserLocalConfigStore", "Software", "Valve", "Steam" };

    public class Change { public string File { get; set; } public string Account { get; set; } public bool HadKey { get; set; } public string Previous { get; set; } public string Ours { get; set; } public string Backup { get; set; } public string When { get; set; }
        // SHA-256 of the file as Set wrote it and of its copy from before (Backup): while the file is still exactly what
        // Set wrote, Remove puts the original bytes back (any layout); null in a record from before 2026-11-23 rerun
        public string WrittenSha { get; set; } public string OriginalSha { get; set; } }
    public class Record { public List<Change> Changes { get; set; } = new List<Change>(); }
    public class Account { public string Id, File, Value, Kind, Error; public bool HasApp; }   // Kind: ours | none | options | stale | other | no_app | unreadable

    // ---------------------------------------------------------------- where, and is Steam running
    public static string SteamDir() {
#if !SHEXP_RELEASE
        string t = Environment.GetEnvironmentVariable("SHEXP_TEST_STEAM_DIR");
        if (!string.IsNullOrEmpty(t)) return Fs.Full(t);
#endif
        return Steam.SteamDir();
    }
    static bool TestSteam() {
#if !SHEXP_RELEASE
        return Environment.GetEnvironmentVariable("SHEXP_TEST_STEAM_RUNNING") != null;
#else
        return false;
#endif
    }
    // any steam.exe at all (fully closed, not only logged out)
    public static bool Running() {
        if (TestSteam()) return Environment.GetEnvironmentVariable("SHEXP_TEST_STEAM_RUNNING") == "1";
        return Process.GetProcessesByName("steam").Length > 0;
    }
    // Steam's own graceful shutdown, then up to `seconds` for every steam.exe to end; never killed. true = closed
    public static bool CloseSteam(string steamDir, int seconds, Action<string> progress) {
        Elevation.Refuse("Close Steam now");   // steam.exe -shutdown would run as administrator (M2): the player closes Steam
        if (TestSteam()) { Log.W("steam launch option: TEST: Steam not really asked to close (SHEXP_TEST_STEAM_RUNNING)"); Environment.SetEnvironmentVariable("SHEXP_TEST_STEAM_RUNNING", "0"); return true; }
        if (Fs.DevGuard) throw new GuardException("dev build: the real Steam is never closed (tests set SHEXP_TEST_STEAM_RUNNING)");
        if (!Running()) return true;
        string exe = steamDir != null ? Path.Combine(steamDir, "steam.exe") : null;
        if (exe == null || !File.Exists(exe)) throw new StopException(L.T("steam.no_exe", "Steam's steam.exe was not found, so it cannot be asked to close. Close Steam yourself (Steam menu -> Exit), then try again."));
        Log.W("steam launch option: asking Steam to close (steam.exe -shutdown)");
        Process.Start(new ProcessStartInfo(exe, "-shutdown") { UseShellExecute = false });
        var end = DateTime.UtcNow.AddSeconds(seconds);
        while (DateTime.UtcNow < end) {
            if (!Running()) { Log.W("steam launch option: Steam has closed"); Thread.Sleep(1500); return true; }   // (a moment for its files)
            progress?.Invoke(L.F("steam.waiting_close", "Waiting for Steam to close… {0} s", (int)(end - DateTime.UtcNow).TotalSeconds));
            Thread.Sleep(1000);
        }
        return false;
    }

    // ---------------------------------------------------------------- reading
    static string ReadText(string f, out Encoding enc, out bool bom) {
        var bytes = File.ReadAllBytes(f);
        bom = bytes.Length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF;
        enc = new UTF8Encoding(false, true);   // strict: a file that is not UTF-8 is not edited
        return enc.GetString(bytes, bom ? 3 : 0, bytes.Length - (bom ? 3 : 0));
    }
    static VdfText.Node AppNode(VdfText.Node root) {
        VdfText.Node n = root;
        foreach (var k in AppPath) { n = n?.Kid(k); if (n == null || n.Open < 0) return null; }
        var apps = n.Kid("apps") ?? n.Kid("Apps");
        if (apps == null || apps.Open < 0) return null;
        var app = apps.Kid(Product.AppId.ToString());
        return app != null && app.Open >= 0 ? app : null;
    }
    public static string LauncherValue(string launcherExe) { return "\"" + launcherExe + "\" %command%"; }
    public static bool IsOurs(string value, string launcherExe) {
        return value != null && value.IndexOf("%command%", StringComparison.OrdinalIgnoreCase) >= 0 && value.IndexOf(launcherExe, StringComparison.OrdinalIgnoreCase) >= 0;
    }
    // our option with a launcher that is gone (the game was moved to another library): Steam's Play fails until it is renewed.
    // rest: the player's own options after it
    static readonly System.Text.RegularExpressions.Regex OurValue =
        new System.Text.RegularExpressions.Regex(@"^\s*""([A-Za-z]:\\[^""]*\\StonehearthExpanded\.exe)""\s+%command%(.*)$", System.Text.RegularExpressions.RegexOptions.IgnoreCase | System.Text.RegularExpressions.RegexOptions.Singleline);
    static bool Stale(string value, out string rest) {
        rest = null;
        var m = OurValue.Match(value ?? "");
        if (!m.Success || File.Exists(m.Groups[1].Value)) return false;
        rest = m.Groups[2].Value.Trim(); return true;
    }
    public static List<Account> Accounts(string steamDir, string launcherExe) {
        var r = new List<Account>();
        if (steamDir == null) return r;
        string ud = Path.Combine(steamDir, "userdata");
        if (!Directory.Exists(ud)) return r;
        foreach (var d in Directory.GetDirectories(ud).OrderBy(x => x, StringComparer.OrdinalIgnoreCase)) {
            string f = Path.Combine(d, "config", File_);
            if (!File.Exists(f)) continue;
            var a = new Account { Id = Path.GetFileName(d), File = f };
            try {
                Encoding enc; bool bom; var app = AppNode(VdfText.Parse(VdfText.Lex(ReadText(f, out enc, out bom))));
                a.HasApp = app != null;
                if (!a.HasApp) a.Kind = "no_app";
                else {
                    a.Value = app.Kid("LaunchOptions")?.ValTok?.Value;
                    string rest;
                    a.Kind = string.IsNullOrWhiteSpace(a.Value) ? "none" : IsOurs(a.Value, launcherExe) ? "ours" : Stale(a.Value, out rest) ? "stale" : a.Value.IndexOf("%command%", StringComparison.OrdinalIgnoreCase) >= 0 ? "other" : "options";
                }
            } catch (Exception e) { a.Kind = "unreadable"; a.Error = e.Message; }
            r.Add(a);
        }
        return r;
    }
    // "set" | "not set" | "set by something else" | "set for some accounts" | "no Steam account has Stonehearth"
    public static string Status(List<Account> accts) {
        var with = accts.Where(a => a.HasApp).ToList();
        if (with.Count == 0) return "no Steam account has Stonehearth";
        int ours = with.Count(a => a.Kind == "ours");
        if (ours == with.Count) return "set";
        if (ours > 0) return "set for some accounts";
        if (with.Any(a => a.Kind == "other")) return "set by something else";
        return "not set";
    }

    // ---------------------------------------------------------------- writing one value
    // the registry's Steam folder, which a dev build never writes into. SHEXP_TEST_REAL_STEAM_DIR (dev builds) stands in
    // for it, so offline_test proves the refusal on a fixture and never points anything at the real Steam folder.
    static string RealSteamDir() {
#if !SHEXP_RELEASE
        string t = Environment.GetEnvironmentVariable("SHEXP_TEST_REAL_STEAM_DIR");
        if (!string.IsNullOrEmpty(t)) return Fs.Full(t);
#endif
        return Steam.SteamDir();
    }
    // the whole Steam folder, before anything in it is read for a change (a dev build: never the real one)
    public static void GuardSteamDir(string steamDir) {
        if (steamDir == null) throw new StopException(L.T("steam.no_dir", "Steam's folder was not found."));
        GuardWrite(Path.Combine(steamDir, "userdata"));
    }
    static void GuardWrite(string f) {
        Fs.CheckWrite(f, true);   // the player's own file; never written through a link (L1)
        if (Fs.DevGuard) {
            string real = RealSteamDir();   // the registry's Steam: a dev build never writes into it (tests use fixtures)
            if (real != null) {
                string full = Fs.Full(f), r = Fs.Full(real);
                if (full.Equals(r, StringComparison.OrdinalIgnoreCase) || full.StartsWith(r.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase))
                    throw new GuardException("dev build: refusing to write into the real Steam folder (" + r + "); tests use SHEXP_TEST_STEAM_DIR");
            }
        }
    }
    // newValue null = remove the LaunchOptions key. Returns the previous value (null = there was none). Throws
    // StopException with the reason on any problem; the file is then exactly as before (the copy put back if needed).
    static string Edit(string f, string newValue, string backup, out bool hadKey) {
        GuardWrite(f);
        Encoding enc; bool bom; string text; List<VdfText.Tok> toks; VdfText.Node root;
        try { text = ReadText(f, out enc, out bom); toks = VdfText.Lex(text); root = VdfText.Parse(toks); }
        catch (Exception e) when (!(e is StopException) && !(e is GuardException)) { throw new StopException(f + " could not be read as Steam settings (" + e.Message + "): not changed."); }
        var app = AppNode(root);
        if (app == null) throw new StopException(L.F("steam.no_app_in", "Stonehearth is not in {0}", f));
        var key = app.Kid("LaunchOptions");
        if (key != null && key.ValTok == null) throw new StopException(L.F("steam.block", "LaunchOptions is a block in {0}: not touched", f));
        hadKey = key != null;
        string prev = key?.ValTok.Value;
        string nl = text.Contains("\r\n") ? "\r\n" : "\n";
        string edited;
        if (newValue != null && key != null) {
            edited = text.Substring(0, key.ValTok.Start) + VdfText.Quote(newValue) + text.Substring(key.ValTok.End);
        } else if (newValue != null) {
            var close = toks[app.Close];
            int ls = text.LastIndexOf('\n', Math.Max(0, close.Start - 1)) + 1;
            string before = text.Substring(ls, close.Start - ls);
            string indent = before.Trim().Length == 0 ? before : "";
            string line = indent + "\t\"LaunchOptions\"\t\t" + VdfText.Quote(newValue);
            edited = before.Trim().Length == 0 ? text.Substring(0, ls) + line + nl + text.Substring(ls)
                                               : text.Substring(0, close.Start) + nl + line + nl + text.Substring(close.Start);
        } else if (key != null) {
            int ls = text.LastIndexOf('\n', Math.Max(0, key.KeyTok.Start - 1)) + 1;
            int le = text.IndexOf('\n', key.ValTok.End); le = le < 0 ? text.Length : le + 1;
            bool alone = text.Substring(ls, key.KeyTok.Start - ls).Trim().Length == 0 && text.Substring(key.ValTok.End, le - key.ValTok.End).Trim().Length == 0;
            edited = alone ? text.Substring(0, ls) + text.Substring(le) : text.Substring(0, key.KeyTok.Start) + text.Substring(key.ValTok.End);
        } else return null;   // nothing to remove

        // the copy first, then the new text, then check it from the disk; any doubt: the copy goes back
        try { Fs.CheckUserFile(backup); File.Copy(f, backup, false); }
        catch (GuardException) { throw; }
        catch (Exception e) { throw new StopException(L.F("steam.copy_failed", "A copy of {0} could not be made ({1}): not changed.", f, e.Message)); }
        try {
            var outBytes = enc.GetBytes(edited);
            File.WriteAllBytes(f, bom ? new byte[] { 0xEF, 0xBB, 0xBF }.Concat(outBytes).ToArray() : outBytes);
            Encoding enc2; bool bom2;
            var root2 = VdfText.Parse(VdfText.Lex(ReadText(f, out enc2, out bom2)));
            var app2 = AppNode(root2);
            string now = app2?.Kid("LaunchOptions")?.ValTok?.Value;
            if (app2 == null || (newValue != null ? now != newValue : app2.Kid("LaunchOptions") != null)) throw new Exception("the new value did not read back");
            // every entry but Stonehearth's LaunchOptions must be exactly as before (the key path is compared without case,
            // as Steam reads it; "apps" or "Apps")
            string target = "/" + string.Join("/", AppPath) + "/apps/" + Product.AppId + "/LaunchOptions";
            Func<List<string>, List<string>> others = l => l.Where(x => { int eq = x.IndexOf('='); return eq < 0 || !string.Equals(x.Substring(0, eq), target, StringComparison.OrdinalIgnoreCase); }).ToList();
            var a = others(VdfText.Flat(root)); var b = others(VdfText.Flat(root2));
            if (!a.SequenceEqual(b)) throw new Exception("something else in the file changed (" + a.Count + " / " + b.Count + " entries)");
            if (bom2 != bom) throw new Exception("the byte order mark changed");
        } catch (Exception e) {
            try { File.Copy(backup, f, true); } catch (Exception e2) { throw new StopException(L.F("steam.write_failed_stuck", "Writing {0} went wrong ({1}) and the copy could not be put back ({2}). The copy is {3}: copy it over {4} with Steam closed.", f, e.Message, e2.Message, backup, File_)); }
            throw new StopException(L.F("steam.write_failed", "Writing {0} failed ({1}). The file was put back from its copy, so nothing changed.", f, e.Message));
        }
        return prev;
    }
    static string BackupName(string f) {
        string b = f + ".shexp_" + DateTime.Now.ToString("yyyyMMdd_HHmmss") + ".bak";
        for (int i = 2; File.Exists(b); i++) b = f + ".shexp_" + DateTime.Now.ToString("yyyyMMdd_HHmmss") + "_" + i + ".bak";
        return b;
    }

    // ---------------------------------------------------------------- set / remove (Steam closed)
    public static string RecordPath(string sh) { return Path.Combine(sh, "steam_launch_option.json"); }
    public static Record Load(string sh) {
        string p = RecordPath(sh);
        if (!File.Exists(p)) return new Record();
        try { return new JavaScriptSerializer().Deserialize<Record>(File.ReadAllText(p)) ?? new Record(); } catch (Exception e) { Log.W("steam launch option: " + p + " unreadable: " + e.Message); return new Record(); }
    }
    static void Save(string sh, Record r) {
        string p = RecordPath(sh);
        if (r.Changes.Count == 0) { if (File.Exists(p)) Fs.Delete(p); return; }
        Fs.WriteAllText(p, new JavaScriptSerializer().Serialize(r));
    }
    // L2 (security review 2026-11-23): steam_launch_option.json lies in the game folder, so its paths are not trusted. A
    // change is used only when File is <Steam>\userdata\<digits>\config\localconfig.vdf of this PC's Steam folder (the
    // one Set uses) and Backup, if any, is a copy of ours next to it (localconfig.vdf.shexp_<stamp>.bak). Any other entry
    // is dropped from the record, logged and named; nothing it names is read, written or deleted.
    static readonly System.Text.RegularExpressions.Regex OurCopy =
        new System.Text.RegularExpressions.Regex(@"^localconfig\.vdf\.shexp_\d{8}_\d{6}(_\d+)?\.bak$", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
    public static string Invalid(Change c, string steamDir) {
        if (c == null || string.IsNullOrWhiteSpace(c.File)) return L.T("steam.inv_no_file", "no file named");
        string f, ud;
        try { f = Fs.Full(c.File); ud = Fs.Full(Path.Combine(steamDir, "userdata")); } catch { return L.F("steam.inv_path", "not a usable path: {0}", c.File); }
        var m = System.Text.RegularExpressions.Regex.Match(f, "^" + System.Text.RegularExpressions.Regex.Escape(ud) + @"\\(\d+)\\config\\" + System.Text.RegularExpressions.Regex.Escape(File_) + "$",
                                                           System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        if (!m.Success) return L.F("steam.inv_not_steam", "not a Steam settings file of this PC: {0}", c.File);
        if (c.Backup != null) {
            string b; try { b = Fs.Full(c.Backup); } catch { return L.F("steam.inv_copy_path", "its copy is not a usable path: {0}", c.Backup); }
            if (!string.Equals(Path.GetDirectoryName(b), Path.GetDirectoryName(f), StringComparison.OrdinalIgnoreCase) || !OurCopy.IsMatch(Path.GetFileName(b)))
                return L.F("steam.inv_copy_foreign", "its copy is not one Stonehearth Expanded makes: {0}", c.Backup);
        }
        return null;
    }
    static void DropInvalid(Record rec, string steamDir, List<string> lines) {
        foreach (var c in rec.Changes.ToList()) {
            string why = Invalid(c, steamDir);
            if (why == null) continue;
            rec.Changes.Remove(c);
            Log.W("steam launch option: a record entry ignored (" + why + ")");
            lines.Add(L.F("steam.record_ignored", "A recorded launch option change was ignored: {0}.", why));
        }
    }
    // after a put back: every copy of ours of that account's file goes (Set's copy from before, the safety copies of
    // earlier Set / Remove runs); a link named like one is left alone. Returns how many went
    static int RemoveOurCopies(string file) {
        int n = 0; string dir = Path.GetDirectoryName(file);
        foreach (var f in Directory.GetFiles(dir, File_ + ".shexp_*.bak")) {
            if (!OurCopy.IsMatch(Path.GetFileName(f)) || Fs.IsLink(f)) continue;
            try { GuardWrite(f); Fs.DeleteUserFile(f); n++; } catch (Exception e) { Log.W("steam launch option: could not remove the copy " + f + ": " + e.Message); }
        }
        if (n > 0) Log.W("steam launch option: removed " + n + " copy(ies) of " + file);
        return n;
    }
    public static string WineText { get { return L.T("steam.lo_wine", "Under Wine / Proton (Linux, Steam Deck) the launcher does not set Steam's launch option: Steam's Play already starts Expanded."); } }
    // ---- by itself (user 2026-12-06, GitHub issue 20): after Install (an update too) and at every start of the launcher.
    // Never under Wine / Proton or as administrator, and only for the Stonehearth folder this Steam starts (a launcher run
    // on a copy of the game leaves Steam's Play alone). An account that is in the record was set once: the player who has
    // cleared or changed it in Steam since keeps that; only a launcher that is gone (a moved game) is renewed.
    public enum Auto { Nothing, Done, SteamRuns, Failed }
    static bool IsDue(Account a, Record rec) {
        return a.Kind == "stale" || ((a.Kind == "none" || a.Kind == "options") && !rec.Changes.Any(c => c != null && string.Equals(c.File, a.File, StringComparison.OrdinalIgnoreCase)));
    }
    public static Auto SetByItself(string steamDir, string sh, string game, string launcherExe, out string why) {
        why = Platform.IsWine ? "Wine / Proton" : Elevation.Elevated() ? "running as administrator" : steamDir == null ? "Steam's folder was not found" :
              !Steam.FindGame(steamDir).Any(g => string.Equals(g.Dir.TrimEnd('\\'), Fs.Full(game).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)) ? "not the Stonehearth folder Steam starts" : null;
        if (why != null) return Auto.Nothing;
        try {
            if (!Accounts(steamDir, launcherExe).Any(a => IsDue(a, Load(sh)))) { why = "set already, or the player's own choice"; return Auto.Nothing; }
            if (Running()) { why = "Steam is running"; return Auto.SteamRuns; }
            var lines = Set(steamDir, sh, launcherExe, true);
            bool left = Accounts(steamDir, launcherExe).Any(a => IsDue(a, Load(sh)));
            why = left ? string.Join(" ", lines) : "set";
            return left ? Auto.Failed : Auto.Done;
        }
        catch (StopException e) { why = e.Message; return Auto.Failed; }
        catch (GuardException e) { why = e.Message; return Auto.Failed; }
        catch (Exception e) { why = e.Message; Log.W("steam launch option: " + e); return Auto.Failed; }
    }

    // returns the lines to show; throws StopException when nothing could be done at all. byItself: only what is due
    public static List<string> Set(string steamDir, string sh, string launcherExe, bool byItself = false) {
        Elevation.Refuse("setting Steam's launch option");   // (security review M2: Steam's settings are the player's, not an administrator's)
        // Wine / Proton (Platform.cs): the Linux Steam client runs launch options itself; "<launcher>" %command% with a
        // Windows path would break Steam's Play there. Steam's Play already starts the game with Stonehearth Expanded
        if (Platform.IsWine) { Log.W("launch option: refused under Wine / Proton"); throw new StopException(WineText); }
        GuardSteamDir(steamDir);
        if (Running()) throw new StopException(SteamRunningText);
        var accts = Accounts(steamDir, launcherExe);
        if (accts.All(a => !a.HasApp && a.Kind != "unreadable")) throw new StopException(L.T("steam.no_account", "No Steam account on this PC has Stonehearth in its settings yet (start it from Steam once), so there is nothing to set."));
        var rec = Load(sh); var lines = new List<string>(); int done = 0;
        DropInvalid(rec, steamDir, lines);   // (L2)
        foreach (var a in accts) {
            if (a.Kind == "no_app") continue;
            if (a.Kind == "unreadable") { lines.Add(L.F("steam.acct_unreadable", "Account {0}: its Steam settings could not be read ({1}): not changed.", a.Id, a.Error)); continue; }
            if (byItself && (a.Kind == "none" || a.Kind == "options") && !IsDue(a, rec)) continue;   // (the player's own choice since)
            if (a.Kind == "ours") { lines.Add(L.F("steam.acct_already", "Account {0}: already set.", a.Id)); continue; }
            if (a.Kind == "other") { lines.Add(L.F("steam.acct_other", "Account {0}: another tool already wraps the game ({1}): not changed. Remove it in Steam first if you want this one.", a.Id, a.Value)); continue; }
            string own = a.Value, rest; bool stale = Stale(a.Value, out rest); if (stale) own = rest;   // (a gone launcher is replaced, not wrapped)
            string ours = LauncherValue(launcherExe) + (string.IsNullOrWhiteSpace(own) ? "" : " " + own.Trim());
            string backup = BackupName(a.File);
            try {
                bool hadKey; string prev = Edit(a.File, ours, backup, out hadKey);
                string written = Hash.Sha256File(a.File), original = stale ? null : Hash.Sha256File(backup);
                if (stale) { prev = own.Length > 0 ? own : null; hadKey = prev != null; }   // what Remove puts back: never the gone launcher
                rec.Changes.RemoveAll(c => string.Equals(c.File, a.File, StringComparison.OrdinalIgnoreCase));
                rec.Changes.Add(new Change { File = a.File, Account = a.Id, HadKey = hadKey, Previous = prev, Ours = ours, Backup = backup, When = DateTime.Now.ToString("s"),
                                             WrittenSha = written, OriginalSha = original });
                Save(sh, rec); done++;
                lines.Add(string.IsNullOrWhiteSpace(prev) ? L.F("steam.acct_set", "Account {0}: set. Copy of the file: {1}", a.Id, backup)
                                                          : L.F("steam.acct_set_kept", "Account {0}: set (your own options kept after it: {1}). Copy of the file: {2}", a.Id, prev.Trim(), backup));
                Log.W("steam launch option: set for " + a.File + " (previous " + (hadKey ? "'" + prev + "'" : "none") + "), copy " + backup);
            } catch (StopException e) { lines.Add(L.F("steam.acct_error", "Account {0}: {1}", a.Id, e.Message)); Log.W("steam launch option: " + e.Message); }
        }
        Log.W("steam launch option: set for " + done + " account(s)");
        return lines;
    }
    // "<launcher>" %command% of a value we wrote (the player's own options follow it)
    static string OurPart(string ours) { int i = (ours ?? "").IndexOf("%command%", StringComparison.OrdinalIgnoreCase); return i < 0 ? null : ours.Substring(0, i + 9); }
    // puts back what Set changed, where the value is still ours
    public static List<string> Remove(string sh) {
        var rec = Load(sh); var lines = new List<string>();
        if (rec.Changes.Count == 0) return lines;
        string steamDir = SteamDir();
        if (steamDir == null) {   // nothing can be checked (L2) or put back: said, with what to do by hand; the record stays
            lines.Add(L.T("steam.remove_no_dir", "Steam's folder was not found, so Stonehearth's launch option was not put back. By hand (Steam: Stonehearth -> Properties -> General -> Launch options):"));
            lines.Add(ManualUndo(rec));
            return lines;
        }
        DropInvalid(rec, steamDir, lines);   // (L2) before anything it names is touched
        foreach (var c in rec.Changes) GuardWrite(c.File);   // (a dev build: never a file in the real Steam folder)
        if (Running()) throw new StopException(SteamRunningText);
        foreach (var c in rec.Changes.ToList()) {
            try {
                if (!File.Exists(c.File)) { lines.Add(L.F("steam.acct_file_gone", "Account {0}: its settings file is gone; nothing to put back.", c.Account)); rec.Changes.Remove(c); continue; }
                Encoding enc; bool bom;
                var app = AppNode(VdfText.Parse(VdfText.Lex(ReadText(c.File, out enc, out bom))));
                string now = app?.Kid("LaunchOptions")?.ValTok?.Value;
                // the player added or removed options after our part: only our part goes, theirs stay (else Steam's Play would
                // look for a launcher that is gone)
                string head = OurPart(c.Ours);
                if (now != c.Ours && now != null && head != null && now.TrimStart().StartsWith(head, StringComparison.OrdinalIgnoreCase)) {
                    string kept = now.TrimStart().Substring(head.Length).Trim();
                    c.HadKey = kept.Length > 0; c.Previous = kept.Length > 0 ? kept : null; c.OriginalSha = null;
                }
                else if (now != c.Ours) { lines.Add(now == null ? L.F("steam.acct_changed_none", "Account {0}: the launch option was changed since (now: none): left as it is.", c.Account)
                                                           : L.F("steam.acct_changed", "Account {0}: the launch option was changed since (now: {1}): left as it is.", c.Account, now)); rec.Changes.Remove(c); continue; }
                // still exactly what Set wrote (Steam has not rewritten it): the copy from before Set goes back byte for byte;
                // else only the value is put back (Edit: every other entry checked unchanged)
                if (c.WrittenSha != null && c.OriginalSha != null && File.Exists(c.Backup) && Hash.Eq(Hash.Sha256File(c.File), c.WrittenSha) && Hash.Eq(Hash.Sha256File(c.Backup), c.OriginalSha))
                    RestoreOriginal(c);
                else { bool hadKey; Edit(c.File, c.HadKey ? (c.Previous ?? "") : null, BackupName(c.File), out hadKey); }
                int copies = RemoveOurCopies(c.File);   // (security review: the copies were never removed)
                string putBack = c.HadKey ? (string.IsNullOrEmpty(c.Previous) ? L.T("steam.put_back_empty", "(an empty launch option)") : "'" + c.Previous + "'") : L.T("steam.put_back_none", "(no launch option, as before)");
                lines.Add(copies == 0 ? L.F("steam.acct_put_back", "Account {0}: put back {1}.", c.Account, putBack)
                        : copies == 1 ? L.F("steam.acct_put_back_copy", "Account {0}: put back {1}; the launcher's copy of the file removed.", c.Account, putBack)
                        : L.N("steam.acct_put_back_copies", "Account {1}: put back {2}; the launcher's {0} copies of the file removed.", "Account {1}: put back {2}; the launcher's {0} copies of the file removed.", copies, c.Account, putBack));
                Log.W("steam launch option: put back for " + c.File);
                rec.Changes.Remove(c);
            } catch (StopException e) { lines.Add(L.F("steam.acct_error", "Account {0}: {1}", c.Account, e.Message)); }
            catch (Exception e) { lines.Add(L.F("steam.acct_error", "Account {0}: {1}", c.Account, e.Message)); }
        }
        Save(sh, rec);
        return lines;
    }
    // after beta 1's folder got its new name (Manager.MoveOldLayout, Steam closed): a launch option that Set wrote names the
    // launcher at its old path; where it is still exactly ours it is rewritten to the new path. The record keeps the value
    // from before Set and Set's copy of the file, so Remove still puts back what was there before beta 1's Set.
    public static List<string> Repoint(string sh, string oldExe, string newExe) {
        var rec = Load(sh); var lines = new List<string>();
        if (rec.Changes.Count == 0) return lines;
        string steamDir = SteamDir();
        if (steamDir == null) { lines.Add(L.F("steam.repoint_no_dir", "Steam's folder was not found, so Stonehearth's launch option still names {0}. Change it in Steam (Stonehearth → Properties → General → Launch options).", oldExe)); return lines; }
        DropInvalid(rec, steamDir, lines);   // (L2)
        if (Running()) { lines.Add(L.F("steam.repoint_running", "Steam is running, so Stonehearth's launch option still names {0}. This launcher changes it at its next start while Steam is closed.", oldExe)); Save(sh, rec); return lines; }
        foreach (var c in rec.Changes) {
            if (c.Ours == null || c.Ours.IndexOf(oldExe, StringComparison.OrdinalIgnoreCase) < 0) continue;
            try {
                GuardWrite(c.File);
                if (!File.Exists(c.File)) { lines.Add(L.F("steam.acct_file_gone_change", "Account {0}: its settings file is gone; nothing to change.", c.Account)); continue; }
                Encoding enc; bool bom;
                var app = AppNode(VdfText.Parse(VdfText.Lex(ReadText(c.File, out enc, out bom))));
                string now = app?.Kid("LaunchOptions")?.ValTok?.Value;
                if (now != c.Ours) { lines.Add(now == null ? L.F("steam.acct_changed_none", "Account {0}: the launch option was changed since (now: none): left as it is.", c.Account)
                                                           : L.F("steam.acct_changed", "Account {0}: the launch option was changed since (now: {1}): left as it is.", c.Account, now)); continue; }
                int at = c.Ours.IndexOf(oldExe, StringComparison.OrdinalIgnoreCase);
                string ours = c.Ours.Substring(0, at) + newExe + c.Ours.Substring(at + oldExe.Length);
                bool hadKey; Edit(c.File, ours, BackupName(c.File), out hadKey);
                c.Ours = ours; c.WrittenSha = Hash.Sha256File(c.File);
                lines.Add(L.F("steam.acct_repointed", "Account {0}: Steam's launch option now starts {1}.", c.Account, newExe));
                Log.W("steam launch option: " + c.File + " now names " + newExe);
            } catch (StopException e) { lines.Add(L.F("steam.acct_error", "Account {0}: {1}", c.Account, e.Message)); }
            catch (Exception e) { lines.Add(L.F("steam.acct_error", "Account {0}: {1}", c.Account, e.Message)); }
        }
        Save(sh, rec);
        return lines;
    }
    // Remove while the file is still exactly what Set wrote: Set's copy of the original over it, checked by hash; a copy of
    // the current file first, put back on any problem (then nothing changed)
    static void RestoreOriginal(Change c) {
        GuardWrite(c.File);
        string safety = BackupName(c.File);
        try { Fs.CheckUserFile(safety); File.Copy(c.File, safety, false); }
        catch (GuardException) { throw; }
        catch (Exception e) { throw new StopException(L.F("steam.copy_failed", "A copy of {0} could not be made ({1}): not changed.", c.File, e.Message)); }
        try {
            File.Copy(c.Backup, c.File, true);
            if (!Hash.Eq(Hash.Sha256File(c.File), c.OriginalSha)) throw new Exception("the file did not read back as the original");
        } catch (Exception e) {
            try { File.Copy(safety, c.File, true); } catch (Exception e2) { throw new StopException(L.F("steam.restore_failed_stuck", "Writing {0} went wrong ({1}) and its copy could not be put back ({2}). The copy is {3}: copy it over {4} with Steam closed.", c.File, e.Message, e2.Message, safety, File_)); }
            throw new StopException(L.F("steam.write_failed", "Writing {0} failed ({1}). The file was put back from its copy, so nothing changed.", c.File, e.Message));
        }
        Log.W("steam launch option: " + c.File + " is byte for byte its copy from before (" + c.Backup + ")");
    }
    // for a message when Steam could not be closed: what to type in Steam by hand to undo it
    public static string ManualUndo(Record r) {
        return string.Join("\n", r.Changes.Select(c => c.HadKey && !string.IsNullOrEmpty(c.Previous) ? L.F("steam.undo_set", "Account {0}: set Stonehearth's launch options back to: {1}", c.Account, c.Previous)
                                                                                                     : L.F("steam.undo_clear", "Account {0}: clear Stonehearth's launch options", c.Account)));
    }
    static string SteamRunningText { get { return L.T("steam.running", "Steam is running. Close it first, because Steam writes its settings back when it exits."); } }
}

}

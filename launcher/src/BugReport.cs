// BugReport.cs - "Bug report": a zip in <game>\stonehearth_expanded\bug_reports (user 2026-12-08: the game folder, not the
// desktop; the newest 3 kept, an update to another version removes them: Manager.Install) and GitHub's new-issue page;
// the launcher never sends any of it (the player attaches the zip). The launcher's one network request is the update
// check, which sends nothing about the player (UpdateCheck.cs). (docs\launcher_design.md sections 11, 17, 37 and 40; user
// decisions 2026-11-22, 2026-12-05, 2026-12-08).
// Build() collects and redacts everything first (the window shows it as a preview: what goes in, how much was
// removed, which name lists could not be read), Write() then makes the zip. Text files are redacted:
//  - the game folder, the Steam library / Steam paths, the user profile and C:\Users\<name> parts, the Windows user name,
//    "OneDrive - <company>", stonehearth.log's "user id" GUID;
//  - town names, hearthling names, the Steam display / account names and Steam ids (ReportData.cs NameScrub).
//  - the payload of the hook's names / presence requests in stonehearth.log's "deferred" lines (base64url text that
//    holds hearthling and town names).
// The zip also holds summary.txt: versions, mods, changed switches, refused fixes, how the last session ended, the
// ends of the game log and the last hook.log, the game's script errors grouped by signature (ReportData.cs). Crash dumps
// only when asked (they can hold game memory), only those of the report's runs or the last 24 hours (ReportDumps: a
// two-day-old dump once filled a sleeping bug's zip), and only as many as keep the zip under GitHub's 25 MB attachment
// limit (Write). The issue text has one heading to type under; the rest is filled in.
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Management;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace ShExp {

public static class BugReport {
    // paths that can carry a real name outside C:\Users (pre-beta review item 13): the game folder, its Steam library
    // (D:\Some Name\SteamLibrary), Steam's own folder and its other libraries; longest first, both slash styles
    public static List<KeyValuePair<string, string>> PathTokens(string game) {
        var r = new List<KeyValuePair<string, string>>();
        Action<string, string> add = (p, token) => {
            if (string.IsNullOrEmpty(p)) return;
            try { p = Path.GetFullPath(p).TrimEnd('\\'); } catch { return; }
            if (p.Length < 4) return;   // never a bare drive root
            r.Add(new KeyValuePair<string, string>(p, token)); r.Add(new KeyValuePair<string, string>(p.Replace('\\', '/'), token));
        };
        if (game != null) {
            add(game, "<game folder>");
            int i = game.IndexOf(@"\steamapps\", StringComparison.OrdinalIgnoreCase);
            if (i > 0) add(game.Substring(0, i), "<steam library>");
        }
        try {
            string steam = Steam.SteamDir(); add(steam, "<steam>");
            foreach (var lib in Steam.Libraries(steam)) add(lib, "<steam library>");
        } catch { }
        return r.OrderByDescending(x => x.Key.Length).ToList();
    }
    public class Counts { public int Paths, Names; }
    public static string Redact(string s) { return Redact(s, null, null, new Counts()); }
    public static string Redact(string s, List<KeyValuePair<string, string>> paths) { return Redact(s, paths, null, new Counts()); }
    public static string Redact(string s, List<KeyValuePair<string, string>> paths, Regex names, Counts n) {
        Func<string, MatchEvaluator> P = to => m => { n.Paths++; return to; };
        if (paths != null) foreach (var kv in paths) s = Regex.Replace(s, Regex.Escape(kv.Key), P(kv.Value), RegexOptions.IgnoreCase);
        s = Regex.Replace(s, @"(OneDrive - )[^\\/\r\n""'<>]+", m => { n.Paths++; return m.Groups[1].Value + "<removed>"; }, RegexOptions.IgnoreCase);
        string prof = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (!string.IsNullOrEmpty(prof)) {
            s = Regex.Replace(s, Regex.Escape(prof), P("%USERPROFILE%"), RegexOptions.IgnoreCase);
            s = Regex.Replace(s, Regex.Escape(prof.Replace('\\', '/')), P("%USERPROFILE%"), RegexOptions.IgnoreCase);
        }
        s = Regex.Replace(s, @"([A-Za-z]:[\\/]+Users[\\/]+)[^\\/\r\n""'<]+", m => { n.Paths++; return m.Groups[1].Value + "<user>"; }, RegexOptions.IgnoreCase);
        // Linux / macOS (Wine, Proton: Platform.cs): /home/<user>, /var/home/<user> (also as Z:\home\<user>), /Users/<user>,
        // /run/media/<user>; only at the start of a path (not ...\data\home\...)
        s = Regex.Replace(s, @"((?<![A-Za-z0-9_.\-])(?:[A-Za-z]:)?[\\/]+(?:var[\\/]+)?home[\\/]+)[^<\\/\r\n""'>:\s][^\\/\r\n""'<>:]*", m => { n.Paths++; return m.Groups[1].Value + "<user>"; }, RegexOptions.IgnoreCase);
        s = Regex.Replace(s, @"((?<![A-Za-z0-9_.\-:])[\\/]+(?:Users|run[\\/]+media)[\\/]+)[^<\\/\r\n""'>:\s][^\\/\r\n""'<>:]*", m => { n.Paths++; return m.Groups[1].Value + "<user>"; });
        s = Regex.Replace(s, @"(user id is\s+)[0-9a-fA-F-]{36}", m => { n.Paths++; return m.Groups[1].Value + "<removed>"; });
        // the hook's names list and Discord presence requests, which the game logs as "deferred" lines: base64url text of
        // hearthling / town names (names_core.h ".../names/<gen>/<part>/<parts>/<chunk>", discord_core.h
        // ".../presence/<payload>"); the request numbers stay, the payload goes (the name list misses it: it is encoded)
        s = Regex.Replace(s, @"(stonehearth_expanded_hook/(?:names/\d+/\d+/\d+/|presence/))[A-Za-z0-9_\-]+", m => { n.Names++; return m.Groups[1].Value + "<removed>"; });
        var users = new List<string> { Environment.UserName };
        // under Wine the Linux login name too (Wine passes the Linux environment on), but not a generic one: every Steam
        // Deck's user is "deck" ("Steam Deck" must stay readable), "root" is no one's name
        if (Platform.IsWine)
            foreach (var v in new[] { "USER", "LOGNAME" }) {
                string lu = (Environment.GetEnvironmentVariable(v) ?? "").Trim();
                if (lu.Length > 0 && !new[] { "deck", "root", "steamuser" }.Contains(lu.ToLowerInvariant())) users.Add(lu);
            }
        foreach (var user in users.Where(u => !string.IsNullOrEmpty(u) && u.Length >= 3).Distinct(StringComparer.OrdinalIgnoreCase))
            s = Regex.Replace(s, @"(?<![A-Za-z0-9])" + Regex.Escape(user) + @"(?![A-Za-z0-9])", P("<user>"), RegexOptions.IgnoreCase);
        if (names != null) s = names.Replace(s, m => { n.Names++; return "<name>"; });
        return s;
    }

    static string Wmi(string scope, string query, params string[] props) {
        try {
            var sb = new StringBuilder();
            using (var s = new ManagementObjectSearcher(scope, query))
                foreach (ManagementObject o in s.Get())
                    sb.Append(string.Join(", ", props.Select(p => p + "=" + o[p]))).Append("; ");
            return sb.ToString();
        } catch (Exception e) { return "(" + e.Message + ")"; }
    }
    // "Beta 3 (1.0.0-beta3)" for this build's version (the name players know, the version support needs), any
    // other version as it is
    static string VersionWithName(string v) { string shown = Product.Display(v); return shown != v ? shown + " (" + v + ")" : v; }
    public static string SystemInfo(string game) {
        var sb = new StringBuilder();
        sb.AppendLine(Product.Name + " launcher " + VersionWithName(Product.Version));
        foreach (var l in Platform.ReportLines(game)) sb.AppendLine(l);   // Windows or Wine / Proton (Platform.cs)
        sb.AppendLine("Windows build " + SegHeap.WindowsBuild() + (Platform.IsWine ? " (as Wine reports it)" : "") + ", 64-bit OS " + Environment.Is64BitOperatingSystem);
        if (!Platform.IsWine) sb.AppendLine("Smart App Control: " + SacText());
        sb.AppendLine("CPU: " + Wmi(@"root\cimv2", "SELECT Name, NumberOfCores, NumberOfLogicalProcessors FROM Win32_Processor", "Name", "NumberOfCores", "NumberOfLogicalProcessors"));
        sb.AppendLine("GPU: " + Wmi(@"root\cimv2", "SELECT Name, DriverVersion FROM Win32_VideoController", "Name", "DriverVersion"));
        sb.AppendLine("RAM: " + Wmi(@"root\cimv2", "SELECT TotalPhysicalMemory FROM Win32_ComputerSystem", "TotalPhysicalMemory"));
        if (!Platform.IsWine) sb.AppendLine("Antivirus: " + Wmi(@"root\SecurityCenter2", "SELECT displayName FROM AntiVirusProduct", "displayName"));
        sb.AppendLine(".NET: " + Environment.Version);
        sb.AppendLine("Game folder: " + game + (game != null && game.IndexOf(@"\steamapps\common\", StringComparison.OrdinalIgnoreCase) > 0 ? " (in a Steam library)" : " (not in a Steam library)"));
        return sb.ToString();
    }
    // the PC in one line for the issue text (user 2026-12-13: the specs were only in system.txt, raw, so nobody looked at
    // them): the CPU with its cores and threads, the RAM in GB, every GPU; what WMI does not answer is left out
    // (system.txt keeps the raw values); null when it answers nothing
    public static string PcLine() {
        var parts = new List<string>();
        try {
            using (var s = new ManagementObjectSearcher(@"root\cimv2", "SELECT Name, NumberOfCores, NumberOfLogicalProcessors FROM Win32_Processor"))
                foreach (ManagementObject o in s.Get()) {
                    string name = Regex.Replace(Convert.ToString(o["Name"]) ?? "", @"\s+", " ").Trim();
                    if (name.Length == 0) continue;
                    parts.Add(name + " (" + o["NumberOfCores"] + " cores, " + o["NumberOfLogicalProcessors"] + " threads)");
                    break;   // one name (a two-socket PC lists the same CPU twice)
                }
        } catch { }
        try {
            using (var s = new ManagementObjectSearcher(@"root\cimv2", "SELECT TotalPhysicalMemory FROM Win32_ComputerSystem"))
                foreach (ManagementObject o in s.Get()) {
                    double gb = Convert.ToDouble(o["TotalPhysicalMemory"]) / (1024.0 * 1024 * 1024);   // (a bit under what is installed: 63.7 for 64)
                    if (gb > 0) { parts.Add(Math.Round(gb).ToString(System.Globalization.CultureInfo.InvariantCulture) + " GB RAM"); break; }
                }
        } catch { }
        try {
            var gpus = new List<string>();
            using (var s = new ManagementObjectSearcher(@"root\cimv2", "SELECT Name FROM Win32_VideoController"))
                foreach (ManagementObject o in s.Get()) {
                    string name = Regex.Replace(Convert.ToString(o["Name"]) ?? "", @"\s+", " ").Trim();
                    if (name.Length > 0 && !gpus.Contains(name)) gpus.Add(name);
                }
            if (gpus.Count > 0) parts.Add(string.Join(" + ", gpus.Take(3)));
        } catch { }
        return parts.Count > 0 ? string.Join(", ", parts) : null;
    }
    static string SacText() {
        int sac = SegHeap.SmartAppControl();
        return sac == 0 ? "off" : sac == 1 ? "ON" : sac == 2 ? "evaluation" : sac == -1 ? "not present" : sac == -2 ? "unreadable (treated as on)" : "state " + sac + " (treated as on)";
    }

    // ---- the report, built before anything is written (the window's preview)
    public class Plan {
        public string Game, IssueTitle, IssueBody, Summary;
        public List<KeyValuePair<string, string>> Texts = new List<KeyValuePair<string, string>>();   // zip entry -> redacted text
        public List<FileInfo> Dumps = new List<FileInfo>();   // the crash dumps "Include" takes (ReportDumps), newest first
        public int DumpsOlder;                                 // the game's dumps that are older than that (never taken)
        public Counts Removed = new Counts();
        public NameScrub.Result Names;
        public List<ScriptError> Errors = new List<ScriptError>();
        public List<string> Notes = new List<string>();     // the player's language (the window)
        public List<string> NotesEn = new List<string>();   // the same in English (summary.txt)
        public long TextBytes { get { return Texts.Sum(t => (long)Encoding.UTF8.GetByteCount(t.Value)); } }
        public string IssueUrl {
            get { return Product.GitHubUrl + "/issues/new?labels=bug&title=" + Uri.EscapeDataString(IssueTitle) + "&body=" + Uri.EscapeDataString(IssueBody); }
        }
    }
    static string ReadShared(string path) {
        using (var s = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) using (var r = new StreamReader(s)) return r.ReadToEnd();
    }
    // m: the game folder's Manager (versions, mode; may be null); lastRun: how the last session ended (may be null)
    public static Plan Build(string game, Manager m, LastRun.Verdict lastRun) {
        var p = new Plan { Game = game };
        var tokens = PathTokens(game);
        p.Names = NameScrub.Collect(game);
        p.Notes.AddRange(p.Names.Notes); p.NotesEn.AddRange(p.Names.NotesEn);
        var names = NameScrub.Pattern(p.Names.Names);
        Func<string, string> R = s => Redact(s, tokens, names, p.Removed);
        string sh = Path.Combine(game, "stonehearth_expanded");
        var files = new List<KeyValuePair<string, string>> {
            new KeyValuePair<string, string>("launcher.log", Path.Combine(sh, "launcher.log")),
            new KeyValuePair<string, string>("install.json", Path.Combine(sh, "install.json")),
            new KeyValuePair<string, string>("launcher.ini", Path.Combine(sh, "launcher.ini")),
            new KeyValuePair<string, string>("stonehearth.log", Path.Combine(game, "stonehearth.log")),
            // the game's log of the launch before (kept by the launcher at every start; 1.1 log limits)
            new KeyValuePair<string, string>(GameStarter.PrevLogName, Path.Combine(game, GameStarter.PrevLogName)),
            new KeyValuePair<string, string>("features.ini", Path.Combine(game, "x64", "stonehearth_expanded", "features.ini")),
            new KeyValuePair<string, string>("features.user.ini", Path.Combine(game, "x64", "stonehearth_expanded", "features.user.ini")),
        };
        string newestHook = null;
        foreach (var run in ReportRuns(game))
            foreach (var f in run.GetFiles().Where(f => (f.Extension == ".log" || f.Extension == ".txt") && f.Length < 20 * 1024 * 1024)) {
                files.Add(new KeyValuePair<string, string>("hook_logs/" + run.Name + "/" + f.Name, f.FullName));
                if (newestHook == null && f.Name == "hook.log") newestHook = f.FullName;
            }
        p.Dumps = ReportDumps(game, DateTime.Now, out p.DumpsOlder);
        string gameLog = "", hookLog = "";
        foreach (var kv in files) {
            if (!File.Exists(kv.Value)) continue;
            try {
                string c = ReadShared(kv.Value);
                if (c.Length > 8 * 1024 * 1024) c = "(first 1 MB and last 7 MB)\n" + c.Substring(0, 1024 * 1024) + "\n...\n" + c.Substring(c.Length - 7 * 1024 * 1024);
                c = R(c);
                if (kv.Key == "stonehearth.log") gameLog = c;
                if (kv.Value == newestHook) hookLog = c;
                p.Texts.Add(new KeyValuePair<string, string>(kv.Key, c));
            } catch (Exception e) { p.Texts.Add(new KeyValuePair<string, string>(kv.Key + ".error.txt", e.Message)); }
        }
        // the game's own settings (user 2026-12-13: "Does the generated bug report also include ingame settings? If not then it
        // should ... No usernames or anything"): user_settings.json as game_settings.json, entries that could name the
        // player or their PC left out, the rest redacted like every text (GameSettings)
        int settingsLeftOut = 0; string settingsNote;
        string gameSettings = GameSettings(game, R, out settingsLeftOut, out settingsNote);
        if (gameSettings != null) p.Texts.Add(new KeyValuePair<string, string>("game_settings.json", gameSettings));
        p.Errors = ErrorDigest.Parse(gameLog);
        int disabled; var mods = EnvSummary.Mods(game, out disabled);
        var changed = EnvSummary.ChangedSwitches(game);
        var refused = EnvSummary.Refused(hookLog);
        string installed = m?.J?.Version ?? "not installed", mode = m?.J == null ? "-" : m.J.Mode == "stock" ? "Without Stonehearth Expanded" : "Stonehearth Expanded";
        string ace = mods.FirstOrDefault(x => x.StartsWith("stonehearth_ace ", StringComparison.OrdinalIgnoreCase) || x == "stonehearth_ace");
        string pcLine = PcLine();
        string versions = "**Stonehearth Expanded:** launcher " + VersionWithName(Product.Version) + ", installed " + VersionWithName(installed) + ", hook " + EnvSummary.HookVersion(hookLog) + "\n" +
                          "**Game:** " + EnvSummary.GameVersion(gameLog) + ", ACE " + (ace != null ? "on" : "off") + "\n" +
                          // Wine / Proton: the platform line (Wine, host, Proton, Steam Deck, wine_safe) in place of Windows'
                          (Platform.IsWine ? R(Platform.IssueLine(game)) + "\n" :
                          "**Windows:** build " + SegHeap.WindowsBuild() + (Environment.Is64BitOperatingSystem ? " (64-bit)" : " (32-bit)") + ", Smart App Control " + SacText() + "\n") +
                          (pcLine != null ? "**PC:** " + R(pcLine) + "\n" : "") +
                          "**Mode:** " + mode + "\n" +
                          (lastRun != null ? "**Last session:** " + R(lastRun.TextEn) + "\n" : "");
        // summary.txt: everything, untruncated
        var sum = new StringBuilder();
        sum.Append(versions.Replace("**", "")).Append("\n");
        if (lastRun != null && lastRun.Where != null) {
            // where the last session crashed (the hook's crash record, else Windows' record), every frame with its owner
            sum.Append("Crash location (" + lastRun.Source + "): " + lastRun.Where + " (" + LastRun.Owner(lastRun.Where) + ")" +
                       (lastRun.Thread != null ? ", " + lastRun.Thread + " thread" : "") + (lastRun.Access != null ? ", " + lastRun.Access + (lastRun.Addr != null ? " of " + lastRun.Addr : "") : "") +
                       (lastRun.HookVersion != null ? ", hook " + lastRun.HookVersion : "") + "\n");
            if (lastRun.Stack.Count > 0) sum.Append("Crash stack (innermost first):\n" + string.Join("", lastRun.Stack.Select(f => "  " + f.PadRight(40) + " " + LastRun.Owner(f) + "\n")));
            sum.Append("\n");
        }
        sum.Append("Enabled mods (" + mods.Count + ", " + disabled + " switched off; the Workshop id or \"local\" in brackets; the game's own mods and ours not listed):\n  " +
                   (mods.Count > 0 ? string.Join("\n  ", mods) : "(none)") + "\n\n");
        sum.Append("Switches changed from the recommended set (features.user.ini): " + (changed.Count > 0 ? "\n  " + string.Join("\n  ", changed) : "none") + "\n\n");
        sum.Append("In-game settings (user_settings.json): " + (gameSettings != null ? "in game_settings.json, " + settingsLeftOut + " entr" + (settingsLeftOut == 1 ? "y" : "ies") + " left out (names, ids, paths, addresses)" : settingsNote) + "\n\n");
        sum.Append("Fixes the hook did not install (last run): " + (refused.Count > 0 ? "\n  " + string.Join("\n  ", refused) : "none") + "\n\n");
        sum.Append("Removed from this report: " + p.Removed.Paths + " user / folder names and paths, " + p.Removed.Names + " town / hearthling / Steam names (lists: " +
                   p.Names.Towns + " town(s), " + p.Names.Hearthlings + " hearthling name(s), " + p.Names.Steam + " Steam user(s))\n");
        foreach (var note in p.NotesEn) sum.Append("NOTE: " + note + "\n");
        // the ends of the two logs (the full redacted files are in the zip): what the game and the hook did last
        sum.Append("\nThe end of the game log (stonehearth.log, last 40 lines):\n" + EnvSummary.Tail(gameLog, 40));
        sum.Append("\nThe end of the last run's hook.log (last 25 lines):\n" + EnvSummary.Tail(hookLog, 25));
        sum.Append("\nScript errors in the game log (grouped; numbers blanked for the grouping):\n\n" + ErrorDigest.Full(p.Errors));
        p.Summary = sum.ToString();
        p.Texts.Insert(0, new KeyValuePair<string, string>("summary.txt", p.Summary));
        p.Texts.Insert(1, new KeyValuePair<string, string>("system.txt", R(SystemInfo(game))));
        // the issue: title with the top error, body under GitHub's URL limit (the zip has the rest)
        // the title: the last session's crash (already in the body's "Last session" line) and the top script error, so a
        // player who types nothing still sends a title that says something
        string top = ErrorDigest.TitlePart(p.Errors);
        string crash = lastRun != null && lastRun.Code != null ? "crash " + lastRun.Code + (lastRun.Module != null ? " in " + R(lastRun.Module) : "") : "";
        p.IssueTitle = "Bug: " + (crash.Length > 0 ? crash + " " : "") + (top.Length > 0 ? "(" + top + ") " : "");
        // after an unexpected end: the crash location and the end of the game log too (what the game did last). Under the
        // URL limit the mod list shrinks first, then the log lines (15, 8, none), then the error rows
        string crashLines = CrashLines(lastRun, 8);
        for (int modsShown = Math.Min(mods.Count, 80), rows = 5, logLines = lastRun != null ? 15 : 0; ; ) {
            p.IssueBody = IssueBody(versions + crashLines, mods, modsShown, changed, refused, p.Errors, rows, LogTail(gameLog, logLines));
            if (p.IssueUrl.Length <= 7000 || (modsShown == 0 && rows == 0 && logLines == 0)) break;
            if (modsShown > 0) modsShown = modsShown > 20 ? modsShown / 2 : 0;
            else if (logLines > 0) logLines = logLines > 8 ? 8 : 0;
            else rows--;
        }
        Log.W("bug report: built " + p.Texts.Count + " files, " + p.TextBytes / 1024 + " KB of text, removed " + p.Removed.Paths + " paths / " + p.Removed.Names + " names, " +
              p.Errors.Count + " error kinds, issue link " + p.IssueUrl.Length + " characters" + (p.Notes.Count > 0 ? "; " + p.Notes.Count + " note(s)" : ""));
        return p;
    }
    // one heading to type under, with its hint as an HTML comment (GitHub does not show it); everything else is filled in.
    // The old form had five headings (steps 1-3, expected, save and mods) that players left empty (GitHub issue 8)
    // the crash record in the issue: where (and who owns that module), the thread, what the access touched, our version,
    // and the first frames of the stack (summary.txt has every frame); "" without a crash location
    static string CrashLines(LastRun.Verdict v, int frames) {
        if (v == null || v.Where == null) return "";
        var parts = new List<string> { v.Where + " (" + LastRun.Owner(v.Where) + ")" };
        if (v.Thread != null) parts.Add(v.Thread + " thread");
        if (v.Access != null) parts.Add(v.Access + (v.Addr != null ? " of " + v.Addr : ""));
        if (v.HookVersion != null) parts.Add("hook " + v.HookVersion);
        return "**Crash:** " + string.Join(", ", parts) + "\n" +
               (v.Stack.Count > 0 ? "**Crash stack:** " + string.Join(" < ", v.Stack.Take(frames)) + (v.Stack.Count > frames ? " < … (all in summary.txt)" : "") + "\n" : "");
    }
    // the last n lines of the (redacted) game log as a folded block; "" for n = 0 or no log
    static string LogTail(string gameLog, int n) {
        if (n <= 0 || string.IsNullOrEmpty(gameLog)) return "";
        var lines = EnvSummary.Tail(gameLog, n).TrimEnd('\n').Split('\n').Select(l => Regex.Replace(l, " {2,}", " ").Replace("```", "'''"));
        return "<details><summary>The end of the game log (last " + n + " lines, names and paths removed)</summary>\n\n```\n" + string.Join("\n", lines) + "\n```\n</details>\n\n";
    }
    static string IssueBody(string versions, List<string> mods, int modsShown, List<string> changed, List<string> refused, List<ScriptError> errs, int rows, string logTail) {
        return versions + "\n" +
               "### What happened\n" +
               "<!-- One or two sentences are enough: what were you doing? Versions, mods, errors and logs are filled in for you. -->\n\n\n" +
               "**Enabled mods (" + mods.Count + "):** " + (mods.Count == 0 ? "none listed" : string.Join(", ", mods.Take(modsShown)) + (modsShown < mods.Count ? (modsShown > 0 ? ", " : "") + "… (all in summary.txt in the zip)" : "")) + "\n" +
               "**Switches changed from the recommended set:** " + (changed.Count > 0 ? string.Join(", ", changed.Take(15)) : "none") + "\n" +
               "**Fixes not installed:** " + (refused.Count > 0 ? string.Join("; ", refused.Take(5)) + (refused.Count > 5 ? " …" : "") : "none") + "\n\n" +
               "### Script errors (game log, names and paths removed)\n" + (rows > 0 ? ErrorDigest.Table(errs, rows) : "See summary.txt in the zip.\n") + "\n" +
               logTail +
               "### The report zip\nDrag the StonehearthExpanded_report zip into this box (the launcher's \"Show the file\" opens its folder: stonehearth_expanded\\bug_reports in the game folder).\n";
    }
    // the issue text is English only, whatever language the launcher shows (user 2026-12-13: "for the github bug report it
    // should always be in english"; an English / Russian pair per line would grow with every language). The window itself
    // stays translated.
    // ---- GitHub refuses an attachment over 25 MB (GitHub issue 9: a 33.8 MB zip with two 71 MB crash dumps). The zip stays
    // under ZipLimit: the texts first, then the crash dumps newest first, each only while it still fits (its packed size is
    // measured before it goes in: Deflate gives the same bytes every time). A dump left out stays on the player's PC: the
    // window and --cli name it and its folder; the issue text does not.
    public const long ZipLimit = 24L * 1000 * 1000;
    const long ZipRoom = 64 * 1024;   // the zip's directory at the end and the dump's headers, with room to spare
    public class Saved {
        public string Zip; public long Bytes, Limit;
        public string SaveZip; public long SaveBytes;   // the attached save's own zip (optional, the player's choice), or null
        public List<FileInfo> DumpsIn = new List<FileInfo>(), DumpsLeft = new List<FileInfo>();
        public List<string> Pruned = new List<string>();   // older report zips removed from bug_reports (KeepZips)
    }
    public static string Mb(long bytes) { return (bytes / 1e6).ToString(bytes < 10e6 ? "0.0" : "0", System.Globalization.CultureInfo.InvariantCulture) + " MB"; }
    // ---- where the zips go (user 2026-12-08): <game>\stonehearth_expanded\bug_reports, the newest KeepZips kept ("only keep
    // the last 3 and auto delete them when the next version is released": Manager.Install removes them all on an update).
    // Only files named like ours are ever removed (ZipName); the uninstall removes the folder unless logs are kept.
    public const string ReportsDirName = "bug_reports";
    public const int KeepZips = 3;
    static readonly Regex ZipName = new Regex(@"^StonehearthExpanded_report_\d{8}_\d{6}(_\d+)?\.zip$", RegexOptions.IgnoreCase);
    static readonly Regex SaveZipName = new Regex(@"^StonehearthExpanded_save_\d{8}_\d{6}(_\d+)?\.zip$", RegexOptions.IgnoreCase);
    public static string ReportsDir(string game) { return Path.Combine(game, Product.ShDir, ReportsDirName); }
    // our report zips in the folder beyond the newest `keep` (by the time in their names) are deleted, and the same for our
    // attached-save zips (each kind counted on its own); returns their names
    public static List<string> PruneReports(string dir, int keep) {
        var gone = new List<string>();
        if (!Directory.Exists(dir)) return gone;
        foreach (var kind in new[] { new KeyValuePair<string, Regex>("StonehearthExpanded_report_*", ZipName), new KeyValuePair<string, Regex>("StonehearthExpanded_save_*", SaveZipName) })
            foreach (var f in new DirectoryInfo(dir).GetFiles(kind.Key).Where(f => kind.Value.IsMatch(f.Name))
                                                    .OrderByDescending(f => f.Name, StringComparer.OrdinalIgnoreCase).Skip(keep)) {
                try { Fs.Delete(f.FullName); gone.Add(f.Name); }
                catch (Exception e) { Log.W("bug report: could not remove the older " + f.Name + ": " + e.Message); }
            }
        if (gone.Count > 0) Log.W("bug report: removed " + gone.Count + " older report zip(s) (" + (keep > 0 ? "the newest " + keep + " are kept" : "none kept") + "): " + string.Join(", ", gone));
        return gone;
    }
    // the plan's files into a zip in bug_reports (or outDir: --cli --out, tests); dumps: the plan's crash dumps (the
    // report's runs or the last 24 hours, newest 2), as many as fit. A game folder that cannot be written to (never seen:
    // the launcher writes its log there) leaves the zip on the desktop, as before 1.1.
    // save: a save the player chose to attach (optional, off by default; user 2026-12-13): its own zip next to the report's,
    // with the same time in its name, so the report zip stays under GitHub's limit; the issue text says one is attached
    public static Saved Write(Plan p, bool dumps, string outDir = null, SaveInfo save = null) {
        bool own = outDir == null;
        if (own) {
            outDir = ReportsDir(p.Game);
            try { Fs.CreateDir(outDir); Fs.Check(Path.Combine(outDir, "x")); }
            catch (Exception e) {
                Log.W("bug report: " + outDir + " cannot be written to (" + e.Message + "): the zip goes to the desktop");
                outDir = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory); own = false;
            }
        }
        // two reports in the same second (a double click, the tests) would collide: the first free stamp, shared by the save zip
        string stamp0 = DateTime.Now.ToString("yyyyMMdd_HHmmss"), stamp = stamp0;
        for (int n = 2; File.Exists(Path.Combine(outDir, "StonehearthExpanded_report_" + stamp + ".zip")) ||
                        File.Exists(Path.Combine(outDir, "StonehearthExpanded_save_" + stamp + ".zip")); n++)
            stamp = stamp0 + "_" + n;
        string zip = Path.Combine(outDir, "StonehearthExpanded_report_" + stamp + ".zip");
        if (own) Fs.Check(zip); else Fs.CheckUserFile(zip);   // a desktop on a network share is fine (review item 12)
        string saveZip = null; long saveBytes = 0;
        p.IssueBody = WithSave(p.IssueBody, null, 0);   // (a plan saved before with a save: its line goes)
        if (save != null) {
            saveZip = Path.Combine(outDir, "StonehearthExpanded_save_" + stamp + ".zip");
            if (own) Fs.Check(saveZip); else Fs.CheckUserFile(saveZip);
            saveBytes = WriteSave(save, saveZip);
            p.IssueBody = WithSave(p.IssueBody, Path.GetFileName(saveZip), saveBytes);
        }
        long limit = ZipLimit;
#if !SHEXP_RELEASE
        long testLimit; if (long.TryParse(Environment.GetEnvironmentVariable("SHEXP_TEST_ZIP_LIMIT"), out testLimit) && testLimit > 0) limit = testLimit;   // dev builds (tests)
#endif
        var found = dumps ? p.Dumps.ToList() : new List<FileInfo>();
        var skip = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        for (;;) {
            var r = WriteZip(p, zip, found, skip, limit);
            // (never seen: the measured size is the size written) over the limit after all: written again without the last dump
            if (r.Bytes <= limit || r.DumpsIn.Count == 0) {
                Log.W("bug report: saved, " + Mb(r.Bytes) + " (GitHub takes up to 25 MB), " + r.DumpsIn.Count + " crash dump(s) in" +
                      (r.DumpsLeft.Count > 0 ? ", left out: " + string.Join(", ", r.DumpsLeft.Select(d => d.Name + " " + Mb(d.Length))) : ""));
                if (own) r.Pruned = PruneReports(outDir, KeepZips);
                r.SaveZip = saveZip; r.SaveBytes = saveBytes;
                return r;
            }
            Log.W("bug report: " + Mb(r.Bytes) + " is over the limit after all: written again without " + r.DumpsIn.Last().Name);
            skip.Add(r.DumpsIn.Last().FullName);
            Fs.DeleteUserFile(zip);
        }
    }
    static Saved WriteZip(Plan p, string zip, List<FileInfo> found, HashSet<string> skip, long limit) {
        var r = new Saved { Zip = zip, Limit = limit };
        using (var fs = new FileStream(zip, FileMode.CreateNew))
        using (var z = new ZipArchive(fs, ZipArchiveMode.Create)) {
            foreach (var kv in p.Texts) {
                var e = z.CreateEntry(kv.Key, CompressionLevel.Optimal);
                using (var w = new StreamWriter(e.Open(), new UTF8Encoding(false))) w.Write(kv.Value);
            }
            var issue = z.CreateEntry("github_issue.txt", CompressionLevel.Optimal);
            using (var w = new StreamWriter(issue.Open(), new UTF8Encoding(false))) w.Write(p.IssueTitle + "\n\n" + p.IssueBody);
            foreach (var d in found) {
                // (Create mode writes each entry when it is closed: the stream's position is the zip so far)
                long room = limit - fs.Position - ZipRoom;
                if (skip.Contains(d.FullName) || d.Length > 400L * 1024 * 1024) { r.DumpsLeft.Add(d); continue; }
                // stored as is at worst: Deflate adds 5 bytes per 64 KB block to data it cannot pack
                long packed = d.Length + d.Length / 1000 + 1024 <= room ? d.Length : PackedSize(d.FullName);
                if (packed > room) { Log.W("bug report: " + d.Name + " (" + Mb(d.Length) + ", " + Mb(packed) + " packed) left out: the zip would pass " + Mb(limit)); r.DumpsLeft.Add(d); continue; }
                z.CreateEntryFromFile(d.FullName, "dumps/" + d.Name, CompressionLevel.Optimal);
                r.DumpsIn.Add(d);
            }
        }
        r.Bytes = new FileInfo(zip).Length;
        return r;
    }
    // what a file packs to with the zip's own Deflate (the same level: the same bytes)
    static long PackedSize(string path) {
        var count = new CountingStream();
        using (var f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 20))
        using (var d = new DeflateStream(count, CompressionLevel.Optimal, true)) f.CopyTo(d, 1 << 20);
        return count.Count;
    }
    sealed class CountingStream : Stream {
        public long Count;
        public override void Write(byte[] buffer, int offset, int n) { Count += n; }
        public override bool CanRead { get { return false; } }
        public override bool CanSeek { get { return false; } }
        public override bool CanWrite { get { return true; } }
        public override long Length { get { return Count; } }
        public override long Position { get { return Count; } set { throw new NotSupportedException(); } }
        public override void Flush() { }
        public override int Read(byte[] buffer, int offset, int n) { throw new NotSupportedException(); }
        public override long Seek(long offset, SeekOrigin origin) { throw new NotSupportedException(); }
        public override void SetLength(long value) { throw new NotSupportedException(); }
    }
    // "Look inside": the same files, redacted, in a fresh folder under TEMP (opened in Explorer by the window)
    public static string WritePreview(Plan p) {
        string dir = Path.Combine(Path.GetTempPath(), "StonehearthExpanded_report_preview");
        Fs.CheckUserFile(Path.Combine(dir, "x"));
        if (Directory.Exists(dir)) Fs.DeleteTree(dir);
        foreach (var kv in p.Texts) Fs.WriteAllText(Path.Combine(dir, kv.Key.Replace('/', '\\')), kv.Value);
        Fs.WriteAllText(Path.Combine(dir, "github_issue.txt"), p.IssueTitle + "\n\n" + p.IssueBody);
        return dir;
    }
    // the old one-call form (--cli report): build, write
    public static string Create(string game, bool dumps, string outDir = null) { return Write(Build(game, null, null), dumps, outDir).Zip; }

    // Windows' crash dump folder (dev builds: SHEXP_TEST_DUMP_DIR, a fixture: tests never read the real dumps)
    public static string DumpDir() {
#if !SHEXP_RELEASE
        string t = Environment.GetEnvironmentVariable("SHEXP_TEST_DUMP_DIR"); if (!string.IsNullOrEmpty(t)) return t;
#endif
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CrashDumps");
    }
    // the game's crash dumps, newest first: the original's and the lower-memory copy's (Stonehearth_Expanded.exe.<pid>.dmp:
    // PLAY starts the copy)
    static IEnumerable<FileInfo> GameDumps() {
        var dirs = new[] { DumpDir() };
        return dirs.Where(Directory.Exists).SelectMany(d => Product.GameProcessNames.SelectMany(nm => new DirectoryInfo(d).GetFiles(nm + ".exe.*.dmp")))
                   .OrderByDescending(f => f.LastWriteTimeUtc);
    }
    // the hook's run folders the report takes (stonehearth_expanded\logs\<yyyyMMdd_HHmmss>), newest first
    public const int ReportRunCount = 3;
    public static List<DirectoryInfo> ReportRuns(string game) {
        string logs = Path.Combine(game, Product.ShDir, "logs");
        try { return Directory.Exists(logs) ? new DirectoryInfo(logs).GetDirectories().OrderByDescending(d => d.Name).Take(ReportRunCount).ToList() : new List<DirectoryInfo>(); }
        catch (Exception e) { Log.W("bug report: the run folders could not be listed: " + e.Message); return new List<DirectoryInfo>(); }
    }
    // when a run folder's run started: its name (the hook's start time), else the folder's creation time
    static DateTime RunStart(DirectoryInfo run) {
        DateTime t;
        return DateTime.TryParseExact(run.Name, "yyyyMMdd_HHmmss", System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.AssumeLocal, out t) ? t : run.CreationTime;
    }
    // the crash dumps a report may take (1.1, user 2026-12-08 report size): written since the oldest of the report's runs
    // started, or in the last 24 hours, newest 2. An older one belongs to none of the logs in the zip (the 2026-12-07 zip:
    // 16 of its 17 MB were a dump from two days before, from another bug). older: how many of the game's dumps are older.
    public const int MaxDumps = 2;
    public static List<FileInfo> ReportDumps(string game, DateTime now, out int older) {
        DateTime from = now.AddHours(-24);
        var runs = ReportRuns(game);
        if (runs.Count > 0) { DateTime first = runs.Min(r => RunStart(r)); if (first < from) from = first; }
        var all = GameDumps().ToList();
        var fit = all.Where(f => f.LastWriteTime >= from).ToList();
        older = all.Count - fit.Count;
        return fit.Take(MaxDumps).ToList();
    }
    public static List<FileInfo> ReportDumps(string game) { int older; return ReportDumps(game, DateTime.Now, out older); }
    // "2026-12-11 21:03" (a dump's time in the window and --cli: one form in every language)
    // ---- in-game settings (user_settings.json) without anything that could name the player or their PC. An entry goes
    // when a word of its key says what it holds (name, user, steam, id, path, address ...), or its text looks like an
    // address, a long number or a path (a group of entries is looked into, never left out by its key); every other text is
    // redacted like the logs (R). null (note: why) without a file.
    static readonly HashSet<string> PrivateKeyWords = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
        "name", "names", "nick", "nickname", "user", "users", "username", "player", "steam", "steamid", "id", "ids", "uid", "guid", "uuid",
        "token", "email", "mail", "password", "pass", "secret", "auth", "login", "account", "session", "path", "paths", "dir", "directory",
        "folder", "file", "ip", "address", "host", "hostname", "server", "url", "uri", "friend", "friends", "machine", "computer", "pc", "town", "save" };
    static readonly Regex PrivateValue = new Regex(@"@|^\d{1,3}(\.\d{1,3}){3}|\d{10,}|[\\/]|^[A-Za-z]:|://", RegexOptions.CultureInvariant);
    public static bool PrivateKey(string key) {
        foreach (var w in Regex.Split(Regex.Replace(key ?? "", "([a-z0-9])([A-Z])", "$1_$2"), @"[^A-Za-z0-9]+"))
            if (w.Length > 0 && PrivateKeyWords.Contains(w)) return true;
        return false;
    }
    public static object CleanSettings(object o, Func<string, string> redact, ref int leftOut) {
        var d = o as Dictionary<string, object>;
        if (d != null) {
            var r = new Dictionary<string, object>();
            foreach (var kv in d) {
                // (a group is kept and looked into: user_settings and steam_workshop hold the settings themselves; a list
                // under such a key is looked into only when it holds groups: "friends": ["a name"] is left out whole)
                var list = kv.Value as object[];
                bool group = kv.Value is Dictionary<string, object> || (list != null && list.Any(x => x is Dictionary<string, object> || x is object[]));
                if (PrivateKey(kv.Key) && !group) { leftOut++; continue; }
                r[redact(kv.Key)] = CleanSettings(kv.Value, redact, ref leftOut);
            }
            return r;
        }
        var a = o as object[];
        if (a != null) { var l = new List<object>(); foreach (var x in a) l.Add(CleanSettings(x, redact, ref leftOut)); return l; }
        var s = o as string;
        if (s != null) { if (PrivateValue.IsMatch(s)) { leftOut++; return "(left out)"; } return redact(s); }
        return o;   // numbers, true / false, null
    }
    public static string GameSettings(string game, Func<string, string> redact, out int leftOut, out string note) {
        leftOut = 0; note = null;
        string f = UserSettings.PathOf(game);
        try {
            if (!File.Exists(f)) { note = "no user_settings.json"; return null; }
            if (new FileInfo(f).Length > 4 * 1024 * 1024) { note = "user_settings.json is larger than 4 MB, so it was left out"; return null; }
            var js = new JavaScriptSerializer { MaxJsonLength = int.MaxValue, RecursionLimit = 64 };
            object clean = CleanSettings(js.DeserializeObject(ReadShared(f)), redact, ref leftOut);
            return Json.Indent(js.Serialize(clean));
        } catch (Exception e) { note = "user_settings.json could not be read (" + e.Message + ")"; return null; }
    }

    // ---- an attached save (optional, the player ticks it; user 2026-12-13): one folder of <game>\saved_games, zipped as
    // it is into its own zip. A save is NOT redacted (its town, hearthling and Steam names stay in it): the window says so.
    public sealed class SaveInfo { public string Dir, Folder, Town; public DateTime When; public long Bytes; public int Files; }
    // the saves, newest first (by their newest file)
    public static List<SaveInfo> Saves(string game) {
        var r = new List<SaveInfo>();
        string root = SaveBackup.SavesDir(game);
        if (!Directory.Exists(root)) return r;
        foreach (var d in new DirectoryInfo(root).GetDirectories()) {
            try {
                if (Fs.IsLink(d.FullName)) continue;
                var files = d.GetFiles("*", SearchOption.AllDirectories);
                if (files.Length == 0) continue;
                var si = new SaveInfo { Dir = d.FullName, Folder = d.Name, When = files.Max(x => x.LastWriteTime), Bytes = files.Sum(x => x.Length), Files = files.Length };
                try {
                    string meta = Path.Combine(d.FullName, "metadata.json");
                    var j = File.Exists(meta) ? new JavaScriptSerializer().DeserializeObject(ReadShared(meta)) as Dictionary<string, object> : null;
                    object v; if (j != null && j.TryGetValue("town_name", out v)) si.Town = v as string;
                } catch { }
                r.Add(si);
            } catch (Exception e) { Log.W("bug report: save " + d.Name + " not listed: " + e.Message); }
        }
        return r.OrderByDescending(x => x.When).ToList();
    }
    // the save into `zip` (entries <save folder>/...); returns the zip's size
    static long WriteSave(SaveInfo s, string zip) {
        try {
            using (var fs = new FileStream(zip, FileMode.CreateNew))
            using (var z = new ZipArchive(fs, ZipArchiveMode.Create)) {
                string root = Fs.Full(s.Dir);
                foreach (var f in Directory.GetFiles(root, "*", SearchOption.AllDirectories)) {
                    string rel = f.Substring(root.Length).TrimStart('\\').Replace('\\', '/');
                    var e = z.CreateEntry(s.Folder + "/" + rel, CompressionLevel.Optimal);
                    e.LastWriteTime = File.GetLastWriteTime(f);
                    using (var i = new FileStream(f, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 20)) using (var o = e.Open()) i.CopyTo(o, 1 << 20);
                }
            }
        } catch { try { Fs.DeleteUserFile(zip); } catch { } throw; }
        long n = new FileInfo(zip).Length;
        Log.W("bug report: save attached (" + s.Files + " files, " + Mb(s.Bytes) + "), " + Path.GetFileName(zip) + " " + Mb(n) + (n > 25L * 1000 * 1000 ? ", over GitHub's 25 MB limit" : ""));
        return n;
    }
    // the issue's line for the attached save (no town or other name in it); saveZip null: the line goes
    const string SaveLineStart = "**Save attached:** ";
    public static string WithSave(string body, string saveZip, long bytes) {
        body = Regex.Replace(body ?? "", "^" + Regex.Escape(SaveLineStart) + ".*\n", "", RegexOptions.Multiline);
        if (saveZip == null) return body;
        return body + SaveLineStart + saveZip + " (" + Mb(bytes) + ")" + (bytes > 25L * 1000 * 1000 ? ", too big for GitHub: ask how to share it" : ", drag it into this box too") + "\n";
    }
    public static string When(FileInfo f) { return f.LastWriteTime.ToString("yyyy-MM-dd HH:mm", System.Globalization.CultureInfo.InvariantCulture); }
}

}

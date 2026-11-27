// BugReport.cs - "Bug report": a zip on the desktop and GitHub's new-issue page; nothing is ever sent by the launcher
// (docs\launcher_design.md sections 11 and 17; user decisions 2026-11-22).
// Build() collects and redacts everything first (the window shows it as a preview: what goes in, how much was
// removed, which name lists could not be read), Write() then makes the zip. Text files are redacted:
//  - the game folder, the Steam library / Steam paths, the user profile and C:\Users\<name> parts, the Windows user name,
//    "OneDrive - <company>", stonehearth.log's "user id" GUID;
//  - town names, hearthling names, the Steam display / account names and Steam ids (ReportData.cs NameScrub).
// The zip also holds summary.txt: versions, mods, changed switches, refused fixes, how the last session ended, the
// game's script errors grouped by signature (ReportData.cs). Crash dumps only when asked (they can hold game memory).
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Management;
using System.Text;
using System.Text.RegularExpressions;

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
        s = Regex.Replace(s, @"(user id is\s+)[0-9a-fA-F-]{36}", m => { n.Paths++; return m.Groups[1].Value + "<removed>"; });
        string user = Environment.UserName;
        if (!string.IsNullOrEmpty(user) && user.Length >= 3) s = Regex.Replace(s, @"(?<![A-Za-z0-9])" + Regex.Escape(user) + @"(?![A-Za-z0-9])", P("<user>"), RegexOptions.IgnoreCase);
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
        sb.AppendLine("Windows build " + SegHeap.WindowsBuild() + ", 64-bit OS " + Environment.Is64BitOperatingSystem);
        sb.AppendLine("Smart App Control: " + SacText());
        sb.AppendLine("CPU: " + Wmi(@"root\cimv2", "SELECT Name, NumberOfCores, NumberOfLogicalProcessors FROM Win32_Processor", "Name", "NumberOfCores", "NumberOfLogicalProcessors"));
        sb.AppendLine("GPU: " + Wmi(@"root\cimv2", "SELECT Name, DriverVersion FROM Win32_VideoController", "Name", "DriverVersion"));
        sb.AppendLine("RAM: " + Wmi(@"root\cimv2", "SELECT TotalPhysicalMemory FROM Win32_ComputerSystem", "TotalPhysicalMemory"));
        sb.AppendLine("Antivirus: " + Wmi(@"root\SecurityCenter2", "SELECT displayName FROM AntiVirusProduct", "displayName"));
        sb.AppendLine(".NET: " + Environment.Version);
        sb.AppendLine("Game folder: " + game + (game != null && game.IndexOf(@"\steamapps\common\", StringComparison.OrdinalIgnoreCase) > 0 ? " (in a Steam library)" : " (not in a Steam library)"));
        return sb.ToString();
    }
    static string SacText() {
        int sac = SegHeap.SmartAppControl();
        return sac == 0 ? "off" : sac == 1 ? "ON" : sac == 2 ? "evaluation" : sac == -1 ? "not present" : sac == -2 ? "unreadable (treated as on)" : "state " + sac + " (treated as on)";
    }

    // ---- the report, built before anything is written (the window's preview)
    public class Plan {
        public string Game, IssueTitle, IssueBody, Summary;
        public List<KeyValuePair<string, string>> Texts = new List<KeyValuePair<string, string>>();   // zip entry -> redacted text
        public List<FileInfo> Dumps = new List<FileInfo>();
        public Counts Removed = new Counts();
        public NameScrub.Result Names;
        public List<ScriptError> Errors = new List<ScriptError>();
        public List<string> Notes = new List<string>();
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
        p.Notes.AddRange(p.Names.Notes);
        var names = NameScrub.Pattern(p.Names.Names);
        Func<string, string> R = s => Redact(s, tokens, names, p.Removed);
        string sh = Path.Combine(game, "stonehearth_expanded");
        var files = new List<KeyValuePair<string, string>> {
            new KeyValuePair<string, string>("launcher.log", Path.Combine(sh, "launcher.log")),
            new KeyValuePair<string, string>("install.json", Path.Combine(sh, "install.json")),
            new KeyValuePair<string, string>("launcher.ini", Path.Combine(sh, "launcher.ini")),
            new KeyValuePair<string, string>("stonehearth.log", Path.Combine(game, "stonehearth.log")),
            new KeyValuePair<string, string>("features.ini", Path.Combine(game, "x64", "stonehearth_expanded", "features.ini")),
            new KeyValuePair<string, string>("features.user.ini", Path.Combine(game, "x64", "stonehearth_expanded", "features.user.ini")),
        };
        string logs = Path.Combine(sh, "logs"), newestHook = null;
        if (Directory.Exists(logs))
            foreach (var run in new DirectoryInfo(logs).GetDirectories().OrderByDescending(d => d.Name).Take(3))
                foreach (var f in run.GetFiles().Where(f => (f.Extension == ".log" || f.Extension == ".txt") && f.Length < 20 * 1024 * 1024)) {
                    files.Add(new KeyValuePair<string, string>("hook_logs/" + run.Name + "/" + f.Name, f.FullName));
                    if (newestHook == null && f.Name == "hook.log") newestHook = f.FullName;
                }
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
        p.Errors = ErrorDigest.Parse(gameLog);
        int disabled; var mods = EnvSummary.Mods(game, out disabled);
        var changed = EnvSummary.ChangedSwitches(game);
        var refused = EnvSummary.Refused(hookLog);
        string installed = m?.J?.Version ?? "not installed", mode = m?.J == null ? "-" : m.J.Mode == "stock" ? "Without Stonehearth Expanded" : "Stonehearth Expanded";
        string ace = mods.FirstOrDefault(x => x.StartsWith("stonehearth_ace ", StringComparison.OrdinalIgnoreCase) || x == "stonehearth_ace");
        string versions = "**Stonehearth Expanded:** launcher " + VersionWithName(Product.Version) + ", installed " + VersionWithName(installed) + ", hook " + EnvSummary.HookVersion(hookLog) + "\n" +
                          "**Game:** " + EnvSummary.GameVersion(gameLog) + ", ACE " + (ace != null ? "on" : "off") + "\n" +
                          "**Windows:** build " + SegHeap.WindowsBuild() + (Environment.Is64BitOperatingSystem ? " (64-bit)" : " (32-bit)") + ", Smart App Control " + SacText() + "\n" +
                          "**Mode:** " + mode + "\n" +
                          (lastRun != null ? "**Last session:** " + R(lastRun.Text) + "\n" : "");
        // summary.txt: everything, untruncated
        var sum = new StringBuilder();
        sum.Append(versions.Replace("**", "")).Append("\n");
        sum.Append("Enabled mods (" + mods.Count + ", " + disabled + " disabled; Workshop ids in brackets):\n  " + (mods.Count > 0 ? string.Join("\n  ", mods) : "(none listed)") + "\n\n");
        sum.Append("Switches changed from the recommended set (features.user.ini): " + (changed.Count > 0 ? "\n  " + string.Join("\n  ", changed) : "none") + "\n\n");
        sum.Append("Fixes the hook did not install (last run): " + (refused.Count > 0 ? "\n  " + string.Join("\n  ", refused) : "none") + "\n\n");
        sum.Append("Removed from this report: " + p.Removed.Paths + " user / folder names and paths, " + p.Removed.Names + " town / hearthling / Steam names (lists: " +
                   p.Names.Towns + " town(s), " + p.Names.Hearthlings + " hearthling name(s), " + p.Names.Steam + " Steam user(s))\n");
        foreach (var note in p.Notes) sum.Append("NOTE: " + note + "\n");
        sum.Append("\nScript errors in the game log (grouped; numbers blanked for the grouping):\n\n" + ErrorDigest.Full(p.Errors));
        p.Summary = sum.ToString();
        p.Texts.Insert(0, new KeyValuePair<string, string>("summary.txt", p.Summary));
        p.Texts.Insert(1, new KeyValuePair<string, string>("system.txt", R(SystemInfo(game))));
        // the issue: title with the top error, body under GitHub's URL limit (the zip has the rest)
        string top = ErrorDigest.TitlePart(p.Errors);
        p.IssueTitle = "Bug: " + (top.Length > 0 ? "(" + top + ") " : "");
        for (int modsShown = Math.Min(mods.Count, 80), rows = 5; ; ) {
            p.IssueBody = IssueBody(versions, mods, modsShown, changed, refused, p.Errors, rows);
            if (p.IssueUrl.Length <= 7000 || (modsShown == 0 && rows == 0)) break;
            if (modsShown > 0) modsShown = modsShown > 20 ? modsShown / 2 : 0; else rows--;
        }
        Log.W("bug report: built " + p.Texts.Count + " files, " + p.TextBytes / 1024 + " KB of text, removed " + p.Removed.Paths + " paths / " + p.Removed.Names + " names, " +
              p.Errors.Count + " error kinds, issue link " + p.IssueUrl.Length + " characters" + (p.Notes.Count > 0 ? "; " + p.Notes.Count + " note(s)" : ""));
        return p;
    }
    static string IssueBody(string versions, List<string> mods, int modsShown, List<string> changed, List<string> refused, List<ScriptError> errs, int rows) {
        return versions + "\n" +
               "### What happened\n\n\n" +
               "### Steps to reproduce\n1. \n2. \n3. \n\n" +
               "### What you expected instead\n\n\n" +
               "### Your save and mods\nDoes it happen in a new game too?\n\n" +
               "**Enabled mods (" + mods.Count + "):** " + (mods.Count == 0 ? "none listed" : string.Join(", ", mods.Take(modsShown)) + (modsShown < mods.Count ? (modsShown > 0 ? ", " : "") + "… (all in summary.txt in the zip)" : "")) + "\n" +
               "**Switches changed from the recommended set:** " + (changed.Count > 0 ? string.Join(", ", changed.Take(15)) : "none") + "\n" +
               "**Fixes not installed:** " + (refused.Count > 0 ? string.Join("; ", refused.Take(5)) + (refused.Count > 5 ? " …" : "") : "none") + "\n\n" +
               "### Script errors (game log, names and paths removed)\n" + (rows > 0 ? ErrorDigest.Table(errs, rows) : "See summary.txt in the zip.\n") + "\n" +
               "### The report zip\nDrag the StonehearthExpanded_report zip from your desktop into this box.\n";
    }
    // the plan's files into a zip (or, for "Look inside", into a folder); returns the path
    public static string Write(Plan p, bool dumps, string outDir = null) {
        outDir = outDir ?? Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
        string zip = Path.Combine(outDir, "StonehearthExpanded_report_" + DateTime.Now.ToString("yyyyMMdd_HHmmss") + ".zip");
        Fs.CheckUserFile(zip);   // a desktop on a network share is fine (review item 12)
        using (var fs = new FileStream(zip, FileMode.CreateNew))
        using (var z = new ZipArchive(fs, ZipArchiveMode.Create)) {
            foreach (var kv in p.Texts) {
                var e = z.CreateEntry(kv.Key, CompressionLevel.Optimal);
                using (var w = new StreamWriter(e.Open(), new UTF8Encoding(false))) w.Write(kv.Value);
            }
            var issue = z.CreateEntry("github_issue.txt", CompressionLevel.Optimal);
            using (var w = new StreamWriter(issue.Open(), new UTF8Encoding(false))) w.Write(p.IssueTitle + "\n\n" + p.IssueBody);
            if (dumps) foreach (var d in RecentDumps(2)) {
                if (d.Length > 400L * 1024 * 1024) continue;
                z.CreateEntryFromFile(d.FullName, "dumps/" + d.Name, CompressionLevel.Optimal);
            }
        }
        return zip;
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
    public static string Create(string game, bool dumps, string outDir = null) { return Write(Build(game, null, null), dumps, outDir); }

    public static IEnumerable<FileInfo> RecentDumps(int n) {
        var dirs = new[] { Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CrashDumps") };
        // the original's dumps and the lower-memory copy's (Stonehearth_Expanded.exe.<pid>.dmp: PLAY starts the copy)
        return dirs.Where(Directory.Exists).SelectMany(d => Product.GameProcessNames.SelectMany(nm => new DirectoryInfo(d).GetFiles(nm + ".exe.*.dmp")))
                   .OrderByDescending(f => f.LastWriteTimeUtc).Take(n);
    }
}

}

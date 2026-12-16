// App.cs - what the launcher does, shared by the window and --cli: find the game and the payload, Play, Play stock,
// the Steam launch option path (S2), the desktop shortcut, removing itself after uninstall.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;

namespace ShExp {

public class AppContext_ {
    public string ExeDir = Fs.Full(AppDomain.CurrentDomain.BaseDirectory);
    public string Game;                 // chosen game folder (null: not found yet)
    public string GameRefused;          // a folder that was found or given but is protected (Fs.Protected)
    public List<GameCandidate> Candidates = new List<GameCandidate>();
    public string SteamDir = SteamConfig.SteamDir();   // (dev builds: SHEXP_TEST_STEAM_DIR, a fixture, for the tests)
    public List<string> SteamCommand;   // S2: Steam started us with %command% (the root Stonehearth.exe + its arguments)

    public AppContext_(string gameArg, string[] rest) {
        // the first line of every session in launcher.log: Windows, or Wine / Proton with its host, Proton and Steam Deck
        // hints (Platform.cs; held in the early buffer until the log file is known)
        Log.W(Platform.LogLine());
        if (rest != null && rest.Length > 0 && rest[0].EndsWith("Stonehearth.exe", StringComparison.OrdinalIgnoreCase) && File.Exists(rest[0]))
            SteamCommand = rest.ToList();
        if (gameArg != null) Game = Fs.Full(gameArg);
        else if (SteamCommand != null) Game = Fs.Full(Path.GetDirectoryName(Fs.Full(SteamCommand[0])));
        else if (string.Equals(Path.GetFileName(ExeDir), "stonehearth_expanded", StringComparison.OrdinalIgnoreCase) && File.Exists(Path.Combine(ExeDir, "..", "x64", "Stonehearth.exe")))
            Game = Fs.Full(Path.Combine(ExeDir, ".."));
        else {
            // a Steam file we cannot read (Steam writing it, a broken libraryfolders.vdf) must not end the launcher before its
            // window opens (review item 11): the window then offers "Choose folder"
            try { Candidates = Steam.FindGame(SteamDir); } catch (Exception e) { Log.W("finding the game through Steam failed: " + e.Message); Candidates = new List<GameCandidate>(); }
            if (Candidates.Count > 0) Game = Candidates[0].Dir;
        }
        if (Game != null && Fs.Protected(Game)) {
            Log.W("the game folder " + Game + " is protected (dev build: the live library; or SHEXP_PROTECT) and is not used");
            GameRefused = Game;
            Game = null;
        }
        if (Game != null) {
            string sh = Path.Combine(Game, "stonehearth_expanded");
            if (Directory.Exists(sh)) Log.SetFile(Path.Combine(sh, "launcher.log"));
        }
        if (Platform.IsWine) Log.W(Platform.WineSafeLogLine(Game));   // the hook's switch, read from the game folder's features files
        if (Elevation.Elevated()) Log.W("elevated (run as administrator): only Install, Repair and Uninstall (security review M2)");
    }
    // the release folder's payload (next to the exe), if this exe is not the installed copy
    public string ReleasePayload() {
        string p = Path.Combine(ExeDir, "payload");
        return File.Exists(Path.Combine(p, "payload.json")) && !string.Equals(Path.GetFileName(ExeDir), "stonehearth_expanded", StringComparison.OrdinalIgnoreCase) ? p : null;
    }
    // Play Stonehearth Expanded: quick check / repair, then start with the hook and follow it to the menu
    // discordStart: when the window's "Starting the game" card began (Unix s), handed to the game as SHEXP_DISCORD_START
    // so the hook's same card and its menu card keep the timer (0 = none)
    public StartOutcome PlayExpanded(Manager m, Action<string> progress, Action<StartEvent> on, IEnumerable<string> gameArgs = null, long discordStart = 0) {
        Elevation.Refuse("PLAY");   // before anything is switched or started (security review M2)
        m.Progress = progress;
        string note = m.PrepareStart("expanded");
        if (note != null) progress(note);
        // Smart App Control enforcing (PrepareStart made every file stock, the stock Lua DLL among them): no hook this time
        var g = new GameStarter { Game = m.Game, ExpectHook = !m.StartUnmodded, StartSteam = m.S.StartSteam, AutoClose = m.S.AutoClose, On = on };
        // the lower-memory copy when the segment heap is wanted (PrepareStart made or checked it), else the stock original;
        // the start checks the exe against exactly that hash (user 2026-11-23)
        bool copy = !m.StartUnmodded && m.UseExeCopy() && m.ExeCopyOk();
        g.Exe = copy ? Product.ExeCopyName : "Stonehearth.exe";
        g.ExeHashes.Add(copy ? m.J.ExeCopySha : Known.Files[0].StockSha);
        Log.W("start: " + g.Exe + (copy ? " (the lower-memory copy)" : " (the original)") + (g.ExpectHook ? ", with the hook" : ", without the hook"));
        if (gameArgs != null) g.GameArgs.AddRange(gameArgs);
        if (discordStart > 0) g.Env["SHEXP_DISCORD_START"] = discordStart.ToString();
        var outcome = g.Run();
        if (m.Installed) LastRun.Record(m.Game, g.Pid, "expanded");   // the bug report's "the last game ended unexpectedly" check
        return outcome;
    }

    // Play stock: every file back to stock (instant renames), then the game from THIS folder without the hook, started
    // like Play (x64 directly, Steam must run). Never steam://rungameid: that starts whatever install Steam knows (in a
    // dev build the live library), and with the S2 launch option it would start this launcher a second time.
    // Under S2 (Steam started us with %command%) Steam's own command runs as is.
    public StartOutcome PlayStock(Manager m, Action<string> progress, Action<StartEvent> on = null) {
        Elevation.Refuse("Play without Expanded");   // (security review M2)
        m.Progress = progress;
        if (m.Installed) { string note = m.PrepareStart("stock"); if (note != null) progress(note); }
        bool sslFix = m.S.OpensslFixInStock && Environment.GetEnvironmentVariable("OPENSSL_ia32cap") == null;
        if (SteamCommand != null) {
            // only Steam's command for THIS game folder's root exe, and never a protected folder
            string root = Fs.Full(SteamCommand[0]);
            if (!string.Equals(root, Path.Combine(m.Game, "Stonehearth.exe"), StringComparison.OrdinalIgnoreCase) || Fs.Protected(Path.GetDirectoryName(root)))
                throw new StopException(L.F("app.steam_command_foreign", "Steam's command is not this game folder's Stonehearth.exe: {0}", root));
            // (no handle of ours is inherited: GameStarter.StartNoInherit)
            var env = GameStarter.EnvironmentWith(sslFix ? new Dictionary<string, string> { ["OPENSSL_ia32cap"] = ":~0x20000000" } : new Dictionary<string, string>());
            string args = string.Join(" ", SteamCommand.Skip(1).Select(GameStarter.Q)), dir = Path.GetDirectoryName(root);
#if !SHEXP_RELEASE
            // dev builds: SHEXP_TEST_NO_GAME=1 stops here, as GameStarter.Run does (with SHEXP_TEST_START_ERROR: on to the
            // start's error handling, where nothing is started either)
            if (Environment.GetEnvironmentVariable("SHEXP_TEST_NO_GAME") == "1" && Environment.GetEnvironmentVariable("SHEXP_TEST_START_ERROR") == null) {
                progress("TEST: the game would start now (vanilla) with Steam's command " + root);
                return StartOutcome.Ready;
            }
#endif
            GameStarter.KeepPreviousLog(m.Game);   // stonehearth.log -> stonehearth_prev.log (1.1 log limits)
            try { using (GameStarter.StartNoInherit(root, args, dir, env)) { } }
            catch (Exception e) when (GameStarter.Win32Code(e) == GameStarter.ErrorElevationRequired) {
                // GitHub issue 9: Windows is set to run Stonehearth.exe as administrator (the player's compatibility setting,
                // never changed by us). Steam's own Play starts it through Windows' administrator prompt: so does this
                Log.W("start: " + root + " is set to run as administrator (compatibility setting: " + GameStarter.CompatLayers(root) + "): asking Windows to start Steam's command " +
                      "(its administrator prompt, as Steam's Play does; its environment comes from Windows" + (sslFix ? ", OPENSSL_ia32cap is not passed" : "") + ")");
                try { using (var p = GameStarter.StartShell(root, args, dir)) Log.W("start: Steam's command started through Windows' administrator prompt (pid " + p.Id + ")"); }
                catch (Exception e2) when (GameStarter.Win32Code(e2) == GameStarter.ErrorCancelled) { throw new StopException(GameStarter.StartError(e2, root, null)); }
                progress(GameStarter.ElevatedStartedText(root));
                return StartOutcome.Ready;
            }
            progress(L.T("app.stock_starting", "The unmodded game is starting."));
            return StartOutcome.Ready;
        }
        var g = new GameStarter { Game = m.Game, ExpectHook = false, ElevateIfAsked = true, StartSteam = m.S.StartSteam, On = on ?? (e => progress(e.Text)) };
        g.ExeHashes.Add(Known.Files[0].StockSha);
        if (sslFix) g.Env["OPENSSL_ia32cap"] = ":~0x20000000";
        var stockOutcome = g.Run();
        if (m.Installed) LastRun.Record(m.Game, g.Pid, "stock");
        return stockOutcome;
    }

    public static string InstalledLauncher(Manager m) { return Path.Combine(m.Sh, "StonehearthExpanded.exe"); }
    // Steam's Play button opens this launcher: set without asking after Install and at the launcher's start (SteamConfig.Auto)
    public SteamConfig.Auto LaunchOptionAuto(Manager m) {
        if (m == null || !m.Installed) return SteamConfig.Auto.Nothing;
        string why; var r = SteamConfig.SetByItself(SteamDir, m.Sh, m.Game, InstalledLauncher(m), out why);
        Log.W("steam launch option: " + (r == SteamConfig.Auto.Done ? "set by the launcher" : r == SteamConfig.Auto.SteamRuns ? "to be set, but Steam is running" : r == SteamConfig.Auto.Failed ? "could not be set: " + why : "nothing to do (" + why + ")"));
        return r;
    }
    public bool LaunchOptionSet(Manager m) {
        string lo = Steam.LaunchOptions(SteamDir);
        return lo != null && lo.IndexOf("StonehearthExpanded.exe", StringComparison.OrdinalIgnoreCase) >= 0;
    }

    public static string ShortcutPath() {
#if !SHEXP_RELEASE
        // dev builds: SHEXP_TEST_DESKTOP_DIR stands in for the desktop (gui_test: the Settings button, never the real desktop)
        string t = Environment.GetEnvironmentVariable("SHEXP_TEST_DESKTOP_DIR");
        if (!string.IsNullOrEmpty(t)) return Path.Combine(Fs.Full(t), "Stonehearth Expanded.lnk");
#endif
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "Stonehearth Expanded.lnk");
    }
    // a folder the per-user setup installed the launcher into (Inno Setup, docs\launcher_design.md section 35): its
    // uninstaller is next to the exe
    public static bool SetupFolder(string dir) {
        return !string.IsNullOrEmpty(dir) && File.Exists(Path.Combine(dir, "unins000.exe")) && File.Exists(Path.Combine(dir, "unins000.dat"));
    }
    // the launcher our desktop shortcut starts: the setup's copy when this launcher runs from a setup folder (the copy the
    // next setup updates; it has the release payload, so it shows UPDATE), else the installed copy in the game folder
    public static string ShortcutTarget(Manager m) {
        string self = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "StonehearthExpanded.exe");
        return SetupFolder(Path.GetDirectoryName(self)) && File.Exists(self) ? Fs.Full(self) : Path.Combine(m.Sh, "StonehearthExpanded.exe");
    }
    // our desktop shortcut is there (its target: this install's launcher, or a setup's copy)? Settings' Desktop shortcut row (L6)
    public static bool HasOurShortcut(Manager m) {
        string lnk = ShortcutPath();
        if (!File.Exists(lnk)) return false;
        try {
            dynamic sh = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
            string target = sh.CreateShortcut(lnk).TargetPath;
            if (target == null) return false;
            string full = Fs.Full(target);
            return string.Equals(full, Path.Combine(m.Sh, "StonehearthExpanded.exe"), StringComparison.OrdinalIgnoreCase) ||
                   (string.Equals(Path.GetFileName(full), "StonehearthExpanded.exe", StringComparison.OrdinalIgnoreCase) && SetupFolder(Path.GetDirectoryName(full)));
        } catch { return false; }
    }
    public static void CreateShortcut(Manager m) {
        string lnk = ShortcutPath();
        Fs.CheckUserFile(lnk);   // a desktop redirected to a network share is allowed (review item 12)
        Type t = Type.GetTypeFromProgID("WScript.Shell");
        dynamic sh = Activator.CreateInstance(t);
        dynamic s = sh.CreateShortcut(lnk);
        string target = ShortcutTarget(m);   // (the setup's copy when started from one: the same shortcut the setup makes)
        s.TargetPath = target;
        s.WorkingDirectory = Path.GetDirectoryName(target);
        s.IconLocation = target + ",0";   // Stonehearth Expanded's own icon (user, beta 2)
        s.Description = L.T("app.shortcut_description", "Start Stonehearth with Stonehearth Expanded");
        s.Save();
    }
    // a shortcut of ours from beta 1 still shows the game's icon (x64\Stonehearth.exe,0): pointed at the launcher's own
    // icon. Only our shortcut (its target is this install's launcher); nothing else in it changes. Returns what it did.
    public static string RefreshShortcutIcon(Manager m) {
        string lnk = ShortcutPath();
        if (!File.Exists(lnk)) return null;
        try {
            dynamic sh = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
            dynamic s = sh.CreateShortcut(lnk);
            string target = s.TargetPath, icon = s.IconLocation, ours = Path.Combine(m.Sh, "StonehearthExpanded.exe");
            if (target == null || !string.Equals(Fs.Full(target), ours, StringComparison.OrdinalIgnoreCase)) return null;
            if (icon != null && icon.StartsWith(ours, StringComparison.OrdinalIgnoreCase)) return null;
            Fs.CheckUserFile(lnk);
            s.IconLocation = ours + ",0"; s.Save();
            return "desktop shortcut: the icon is now Stonehearth Expanded's (was " + icon + ")";
        } catch (Exception e) { return "desktop shortcut: icon not updated (" + e.Message + ")"; }
    }
    public static void RemoveShortcut(Manager m) {
        string lnk = ShortcutPath();
        if (!File.Exists(lnk)) return;
        try {
            if (ShortcutPointsInto(m.Sh) || ShortcutPointsInto(m.OldSh)) Fs.DeleteUserFile(lnk);   // (beta 1's folder name too)
        } catch { }
    }
    // the desktop shortcut starts something in `dir`
    public static bool ShortcutPointsInto(string dir) {
        string lnk = ShortcutPath();
        if (!File.Exists(lnk)) return false;
        try {
            dynamic sh = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
            string target = sh.CreateShortcut(lnk).TargetPath;
            return target != null && target.StartsWith(dir.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase);
        } catch { return false; }
    }

    // After uninstall the installed launcher cannot delete its own folder: a temp copy waits for us to exit and does it.
    // Returns null when that is arranged, else a sentence for the player. Not as administrator (beta 3 security re-check):
    // the copy would run elevated from TEMP, a folder every program of the player can write to, so a DLL or program
    // planted there would run as administrator; the folder stays and the player deletes it.
    public static string ScheduleSelfRemoval(string shDir, bool keepLogs) {
        if (Elevation.Elevated()) {
            Log.W("self removal: not as administrator (the clean-up copy would run elevated from TEMP); " + shDir + " stays");
            return L.T("app.self_removal_elevated", "The launcher ran as administrator, so it does not remove its own folder. After closing it, delete this " +
                   "folder yourself:") + "\n" + shDir;
        }
        string tmp = Path.Combine(Path.GetTempPath(), "shexp_cleanup_" + Process.GetCurrentProcess().Id + ".exe");
        Fs.Copy(Process.GetCurrentProcess().MainModule.FileName, tmp);   // through the guard: refused if TEMP resolves into a protected folder
        // its own working folder: inherited, it would be stonehearth_expanded\ when the window was started from the desktop shortcut,
        // and Windows does not delete a folder that is some process's current directory (review item 6: stonehearth_expanded\ stayed)
        Process.Start(new ProcessStartInfo(tmp, "--cleanup " + GameStarter.Q(shDir) + " " + Process.GetCurrentProcess().Id + (keepLogs ? " keep-logs" : "")) { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Path.GetTempPath() });
        return null;
    }
    // --cleanup <dir> <pid> [keep-logs]: only ever touches a folder named "stonehearth_expanded" next to an x64\Stonehearth.exe that has
    // no install.json any more (i.e. after a finished uninstall); keep-logs leaves logs\ and launcher.log
    public static int Cleanup(string dir, int pid, bool keepLogs) {
        try { Environment.CurrentDirectory = Path.GetTempPath(); } catch { }   // never hold stonehearth_expanded\ as our current folder (item 6)
        try { Process.GetProcessById(pid).WaitForExit(); } catch { }   // the "Uninstalled" window may stay open a long time
        dir = Fs.Full(dir);
        if (!string.Equals(Path.GetFileName(dir), "stonehearth_expanded", StringComparison.OrdinalIgnoreCase)) return 2;
        if (!File.Exists(Path.Combine(dir, "..", "x64", "Stonehearth.exe")) || File.Exists(Path.Combine(dir, "install.json"))) return 2;
        int rc = 1;
        for (int i = 0; i < 120; i++) {
            try {
                if (!keepLogs) Fs.DeleteTree(dir);
                else {
                    foreach (var f in Directory.GetFiles(dir)) if (!string.Equals(Path.GetFileName(f), "launcher.log", StringComparison.OrdinalIgnoreCase)) Fs.Delete(f);
                    foreach (var d in Directory.GetDirectories(dir)) if (!string.Equals(Path.GetFileName(d), "logs", StringComparison.OrdinalIgnoreCase)) Fs.DeleteTree(d);
                }
                rc = 0; break;
            } catch { Thread.Sleep(500); }
        }
        DeleteSelfLater();
        return rc;
    }
    // this temp copy cannot delete itself while it runs: a hidden cmd deletes it two seconds after we exit
    static void DeleteSelfLater() {
        try {
            string self = Process.GetCurrentProcess().MainModule.FileName;
            if (!Path.GetFileName(self).StartsWith("shexp_cleanup_", StringComparison.OrdinalIgnoreCase) || Fs.Protected(self)) return;
            // always quoted: GameStarter.Q quotes only paths with spaces, and an unquoted '&' (C:\Users\Tom&Jerry\...) splits
            // the cmd line (review item 7). Inside quotes cmd still expands %...%: such a path is left to the next sweep
            if (self.IndexOf('%') >= 0 || self.IndexOf('"') >= 0) return;
            // cmd by its full path, and System32 as its working folder: cmd looks for "ping" in the working folder first,
            // and this copy's own folder is TEMP (security re-check)
            Process.Start(new ProcessStartInfo(SysExe.Cmd, "/c ping -n 3 127.0.0.1 >nul & del /f /q \"" + self + "\"") { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Environment.SystemDirectory });
        } catch { }
    }
    // a copy left by an earlier uninstall (whose delayed delete did not run): removed at the next launcher start
    public static void SweepCleanupCopies() {
        try {
            foreach (var f in Directory.GetFiles(Path.GetTempPath(), "shexp_cleanup_*.exe")) {
                try { Fs.Delete(f); } catch { }   // a running one is locked; it deletes itself
            }
        } catch { }
        // the bug report's "Look inside" copy (redacted files) from an earlier window
        try { string pv = Path.Combine(Path.GetTempPath(), "StonehearthExpanded_report_preview"); if (Directory.Exists(pv)) Fs.DeleteTree(pv); } catch { }
    }
}

}

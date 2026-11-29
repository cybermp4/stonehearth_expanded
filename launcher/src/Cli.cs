// Cli.cs - every launcher action without the window (tests, scripting):
//   StonehearthExpanded.exe --cli <command> [--game <dir>] [--payload <dir>] [options]
//   version                    "<version> dev|release" (also: StonehearthExpanded.exe --version)
//   check <path>               exit 0 "ok <real path>" if the launcher may write there, 3 "GUARD: ..." if not
//   find [--steam <dir>]       Steam folder, libraries, Stonehearth installs (--steam: that folder instead of the registry's)
//   status                     managed files (Stock / Ours / ...), mode, settings
//   install [--no-backup]      install or update from --payload (default: the release folder next to the exe); backs up
//                              the saves first (Documents\Stonehearth Expanded\Save backups\auto_*.zip), stops if that fails
//   backup-saves [--auto]      the saves (saved_games\) into a checked zip there; --auto names it as Install does (pruned to 3)
//   play [--timeout-hook s]    Play Stonehearth Expanded and follow it to the menu (prints each step)
//   stock | expanded           switch the files only (no start)
//   playstock                  switch to stock and start through Steam
//   repair                     full hash pass, then put everything back
//   uninstall [--keep-logs]    everything back to stock, our files removed (prints the report)
//   report [--dumps] [--out d] bug-report zip
//   set <key> <value>          launcher.ini setting (auto_close, start_steam, segment_heap, openssl_fix_in_stock)
//   backup-dir [<folder> | --default]   the save backups' folder: shown, or checked and set (as Settings → Saves… →
//                              Change… / Default); earlier backups are not moved (printed: where they stay)
//   launch-option status|set|remove [--steam <dir>]   Steam's launch option for Stonehearth ("Set it for me", SteamConfig.cs;
//                              Steam must be closed; dev builds: SHEXP_TEST_STEAM_DIR / SHEXP_TEST_STEAM_RUNNING for tests)
//   discord [text] [--hold ms] the window's Discord card, then cleared (tests; dev builds: SHEXP_TEST_DISCORD_PIPE = a fake Discord)
// Exit code 0 ok, 1 refused / failed (message on stdout), 2 usage.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace ShExp {

public static class Cli {
    static string Opt(List<string> a, string name) { int i = a.IndexOf(name); if (i < 0 || i + 1 >= a.Count) return null; string v = a[i + 1]; a.RemoveRange(i, 2); return v; }
    static bool Flag(List<string> a, string name) { return a.Remove(name); }
    // a line at every 10 % of each phase (copying the saves, checking the zip)
    static Action<long, long, string> CliProgress() {
        int last = -1; string lastPhase = null;
        return (d, t, phase) => {
            int p = t > 0 ? (int)(d * 10 / t) : 10;
            if (phase != lastPhase) { lastPhase = phase; last = -1; }
            if (p != last) { last = p; Console.WriteLine("  " + (phase == "check" ? "checking " : "copying ") + (p * 10) + " %"); }
        };
    }

    public static int Run(string[] argv) {
        var a = argv.ToList(); a.Remove("--cli");
        string game = Opt(a, "--game"), payload = Opt(a, "--payload"), outDir = Opt(a, "--out"), steamDir = Opt(a, "--steam");
        bool keepLogs = Flag(a, "--keep-logs"), dumps = Flag(a, "--dumps"), noBackup = Flag(a, "--no-backup"), autoBackup = Flag(a, "--auto");
        if (a.Count == 0) { Console.WriteLine("usage: --cli find|status|install|play|stock|expanded|playstock|repair|uninstall|report|set"); return 2; }
        string cmd = a[0];
        Log.Line += l => { };
        try {
            if (cmd == "version") { Console.WriteLine(Product.Version + " " + Fs.BuildType); return 0; }
            if (cmd == "fileid" && a.Count >= 2) {   // fileid <path>: the guard's identity of an existing item (tests)
                string id = Fs.Identity(a[1]); Console.WriteLine(id ?? "unresolvable"); return id == null ? 1 : 0;
            }
            if (cmd == "check") {  // check <path>: may the launcher write there? (test scripts gate their own paths with it)
                if (a.Count < 2) { Console.WriteLine("usage: check <path>"); return 2; }
                if (Fs.Protected(a[1])) { Console.WriteLine("GUARD: protected, a network path or unresolvable: " + a[1]); return 3; }
                Console.WriteLine("ok " + Fs.RealPath(a[1])); return 0;
            }
            // start-check <game dir> <exe sha256>[,<sha256>...] [--exe <name in x64>]: the checks PLAY makes before it starts the
            // game (the folder guard, the files, the exe's hash, the engine build), nothing started; exit 0 ok, 3 guard,
            // 2 a file missing, 10 not a supported version (the old starter's codes; tests)
            if (cmd == "start-check") {
                string exeName = Opt(a, "--exe") ?? "Stonehearth.exe";
                if (a.Count < 3) { Console.WriteLine("usage: start-check <game dir> <exe sha256>[,...] [--exe <name>]"); return 2; }
                string sgGame;
                try { sgGame = Fs.Full(a[1]); } catch (Exception e) { Console.WriteLine("GUARD: unresolvable: " + a[1] + " (" + e.Message + ")"); return 3; }
                var sg = new GameStarter { Game = sgGame, Exe = exeName };
                sg.ExeHashes.AddRange(a[2].Split(','));
                var (code, why) = sg.CheckStart();
                Console.WriteLine(code == 0 ? "ok: x64\\" + exeName + " can be started" : why);
                return code;
            }
            if (cmd == "discord") {   // discord <card text> [--hold <ms>] [--game <dir>]: the window's Discord card (tests)
                string text = a.Count >= 2 ? a[1] : Presence.LauncherText; int hold = int.TryParse(Opt(a, "--hold"), out int hv) ? hv : 300;
                var sw = System.Diagnostics.Stopwatch.StartNew();
                Presence.Init(game != null ? Fs.Full(game) : null);
                if (!Presence.Enabled) { Console.WriteLine("discord: off (" + Presence.Off + ")"); return 0; }
                Presence.Show(text, Presence.Now());
                long posted = sw.ElapsedMilliseconds;
                while (!Presence.Idle && sw.ElapsedMilliseconds < 10000) System.Threading.Thread.Sleep(10);
                long idle = sw.ElapsedMilliseconds;
                System.Threading.Thread.Sleep(hold);
                long c0 = sw.ElapsedMilliseconds; Presence.Shutdown(3000); long closeMs = sw.ElapsedMilliseconds - c0;
                Console.WriteLine("discord: posted after " + posted + " ms, handled after " + idle + " ms, shutdown " + closeMs + " ms; tries " + Presence.ConnectTries +
                                  ", connects " + Presence.Connects + ", sets " + Presence.Sets + ", clears " + Presence.Clears + ", errors " + Presence.Errors + ", refused " + Presence.Refused);
                return 0;
            }
            if (cmd == "find") {   // --steam <dir>: read that Steam folder instead of the registry's (tests)
                string sd = steamDir != null ? Fs.Full(steamDir) : Steam.SteamDir();
                Console.WriteLine("steam: " + (sd ?? "(not found)"));
                foreach (var l in Steam.Libraries(sd)) Console.WriteLine("library: " + l);
                foreach (var c in Steam.FindGame(sd)) Console.WriteLine("game: " + c + (Fs.Protected(c.Dir) ? "  [protected: not used]" : ""));
                if (steamDir == null) {
                    Console.WriteLine("steam running: " + Steam.Running());
                    Console.WriteLine("launch options: " + (Steam.LaunchOptions(sd) ?? "(none found)"));
                }
                return 0;
            }
            var ctx = new AppContext_(game, null);
            if (ctx.GameRefused != null) { Console.WriteLine("GUARD: refusing a protected folder: " + ctx.GameRefused); return 3; }
            if (ctx.Game == null) { Console.WriteLine("no game folder (use --game <dir>)"); return 1; }
            var m = new Manager(ctx.Game);
            Log.SetFile(Path.Combine(m.Sh, "launcher.log"));
            m.Progress = p => Console.WriteLine("  " + p);
            // an install newer than this launcher: its settings, its records and Steam's launch option are left alone too
            // (section 34; install, repair, the starts and uninstall refuse in the Manager)
            if (m.NewerInstalled && (cmd == "set" || (cmd == "backup-dir" && a.Count >= 2) || (cmd == "launch-option" && a.Count >= 2 && a[1] != "status"))) {
                Console.WriteLine(m.NewerInstalledText); return 1;
            }
            switch (cmd) {
                case "launch-option": {   // launch-option status|set|remove [--steam <dir>]: Steam's Play button (SteamConfig.cs)
                    string sub = a.Count >= 2 ? a[1] : "status";
                    string sd = steamDir != null ? Fs.Full(steamDir) : ctx.SteamDir;
                    string exe = AppContext_.InstalledLauncher(m);
                    if (sub == "status") {
                        var accts = SteamConfig.Accounts(sd, exe);
                        foreach (var ac in accts) Console.WriteLine("account " + ac.Id + ": " + ac.Kind + (ac.Value != null ? " '" + ac.Value + "'" : "") + (ac.Error != null ? " (" + ac.Error + ")" : ""));
                        Console.WriteLine("steam running: " + SteamConfig.Running());
                        Console.WriteLine("status: " + SteamConfig.Status(accts));
                        return 0;
                    }
                    if (!m.Installed) { Console.WriteLine("STOP: Stonehearth Expanded is not installed in " + m.Game); return 1; }
                    var lines = sub == "set" ? SteamConfig.Set(sd, m.Sh, exe) : sub == "remove" ? SteamConfig.Remove(m.Sh) : null;
                    if (lines == null) { Console.WriteLine("usage: launch-option status|set|remove [--steam <dir>]"); return 2; }
                    foreach (var l in lines) Console.WriteLine(l);
                    Console.WriteLine("status: " + SteamConfig.Status(SteamConfig.Accounts(sd, exe)));
                    return 0;
                }
                case "status": {
                    Console.WriteLine("game: " + m.Game);
                    Console.WriteLine("installed: " + (m.Installed ? m.J.Version + ", mode " + m.J.Mode + (m.J.Pending != null ? ", PENDING " + m.J.Pending : "") : "no"));
                    Console.WriteLine("folder: " + m.Sh + (m.OldLayout ? " (the old name, beta 1 and beta 2: the next Install or Uninstall renames it)" : ""));
                    if (m.UpdateNeeded) Console.WriteLine("update needed: " + m.UpdateNeededText);
                    if (payload != null) m.UsePayload(payload);
                    Console.WriteLine("payload: " + (m.P != null ? m.P.Version + " (" + m.PayloadDir + ")" : "none"));
                    Console.WriteLine("running: " + m.GameRunning());
                    string note; m.S.SegmentHeapWanted(out note);
                    Console.WriteLine("segment heap: " + m.S.SegmentHeap + (note != null ? " - " + note : ""));
                    if (m.NewerInstalled) Console.WriteLine("newer than this launcher: " + m.NewerInstalledText);   // (section 34: it changes nothing)
                    // ACE (the ACE fixes mod needs it: Reconcile keeps it in mods\ only while ACE is installed and enabled)
                    var ace = m.Ace();
                    Console.WriteLine("ace: " + (ace.Active ? "on" : !ace.Installed ? "not found" : "switched off") + (ace.Where.Length > 0 ? " (" + ace.Where + ")" : "") +
                                      (ace.Note != null ? "; " + ace.Note : "") + ", the ACE fixes mod " + (Directory.Exists(Path.Combine(m.Game, Product.AceModRel.TrimEnd('\\'))) ? "in mods\\" : "not in mods\\"));
                    // the lower-memory copy PLAY starts (x64\Stonehearth.exe itself always stays stock)
                    Console.WriteLine("exe copy: " + Product.ExeCopyRel + " " + (!File.Exists(m.ExeCopyPath) ? "absent" : m.ExeCopyOk() ? "ok" : "CHANGED (remade at the next start)") +
                                      ", PLAY starts " + (m.UseExeCopy() ? "the copy" : "x64\\Stonehearth.exe"));
                    Console.WriteLine("save backups: " + SaveBackup.Dir + " (" + (SaveBackup.IsChosen ? "chosen" : "the default") + ")");
                    foreach (var f in m.Status(m.Installed ? m.J.Mode : "expanded")) Console.WriteLine("  " + f);
                    foreach (var x in m.MissingAdded()) Console.WriteLine("  missing: " + x);
                    return 0;
                }
                case "install": {
                    string p = payload ?? ctx.ReleasePayload() ?? (m.Installed && m.J.Pending == "install" && m.P != null ? m.PayloadDir : null);
                    if (p == null) { Console.WriteLine("no payload (use --payload <dir>)"); return 1; }
                    if (m.GameRunning()) { Console.WriteLine("STOP: Stonehearth is running. Close the game first."); return 1; }
                    // the saves first, as the window does (user request 2026-11-22); a failure stops the install
                    if (noBackup) { Console.WriteLine("save backup: skipped (--no-backup)"); Log.W("install: --no-backup, no save backup"); }
                    else {
                        try {
                            var sb = SaveBackup.Run(m.Game, true, CliProgress(), null);
                            Console.WriteLine(sb == null ? "save backup: no saves yet, nothing to back up" : "save backup: " + sb.Files + " files, " + SaveBackup.Mb(sb.Bytes) + ", checked -> " + sb.Zip +
                                              (sb.Pruned.Count > 0 ? " (older automatic backups removed: " + string.Join(", ", sb.Pruned) + ")" : ""));
                        } catch (StopException e) { Console.WriteLine("STOP: the save backup failed: " + e.Message + " Nothing was installed (--no-backup installs without a backup)."); Log.W("install: save backup failed: " + e.Message); return 1; }
                    }
                    m.Install(p, ctx.ExeDir);
                    Console.WriteLine("installed " + m.J.Version);
                    foreach (var l in m.MoveLines) Console.WriteLine("beta 1 layout: " + l);
                    if (m.InstallNotice != null) Console.WriteLine(m.InstallNotice);
                    return 0;
                }
                case "stock": case "expanded": {
                    Console.WriteLine(m.PrepareStart(cmd) ?? "no change");
                    return 0;
                }
                case "repair": Console.WriteLine(m.Repair(ctx.ExeDir)); return 0;
                case "play": {
                    var g = ctx.PlayExpanded(m, p => Console.WriteLine("  " + p), e => Console.WriteLine(e.ToString()));
                    return g == StartOutcome.Ready ? 0 : g == StartOutcome.Guard ? 3 : 1;
                }
                case "playstock": {
                    var g = ctx.PlayStock(m, p => Console.WriteLine("  " + p), e => Console.WriteLine(e.ToString()));
                    return g == StartOutcome.Ready ? 0 : g == StartOutcome.Guard ? 3 : 1;
                }
                case "uninstall": {
                    // Steam's launch option that "Set it for me" wrote goes back first (its record lives in stonehearth_expanded\)
                    var lo = SteamConfig.Load(m.Sh);
                    if (lo.Changes.Count > 0) {
                        if (SteamConfig.Running()) Console.WriteLine("steam launch option: Steam is running, so it was left as set. By hand (Steam: Stonehearth -> Properties -> General -> Launch options):\n" + SteamConfig.ManualUndo(lo));
                        else foreach (var l in SteamConfig.Remove(m.Sh)) Console.WriteLine("steam launch option: " + l);
                    }
                    var rep = m.Uninstall(keepLogs, string.Equals(ctx.ExeDir, m.Sh, StringComparison.OrdinalIgnoreCase));
                    AppContext_.RemoveShortcut(m);
                    foreach (var l in rep.Lines) Console.WriteLine(l);
                    Console.WriteLine(Manager.GameFilesText);
                    Console.WriteLine(rep.Leftovers.Count == 0 ? "leftovers: none" : "leftovers (not in the pre-install list):");
                    foreach (var l in rep.Leftovers) Console.WriteLine("  " + l);
                    if (!keepLogs) Manager.DeleteUninstallLog();   // everything is printed: nothing of ours stays in TEMP
                    return 0;
                }
                case "report": {   // build (redact), write; the window shows the same as a preview first
                    var plan = BugReport.Build(m.Game, m, LastRun.Check(m.Game, false));
                    foreach (var nt in plan.Notes) Console.WriteLine("note: " + nt);
                    Console.WriteLine("removed: " + plan.Removed.Paths + " paths / user and folder names, " + plan.Removed.Names + " town / hearthling / Steam names; " +
                                      plan.Errors.Count + " script error kind(s); " + plan.Texts.Count + " files");
                    string zip = BugReport.Write(plan, dumps, outDir);
                    Console.WriteLine("issue page (the window opens it in the browser): " + plan.IssueUrl);   // --cli never opens a browser
                    Console.WriteLine(zip);   // the zip path stays the last line
                    return 0;
                }
                case "backup-saves": {   // the saves into a checked zip (SaveBackup.cs); --auto: named and pruned as Install's
                    var r = SaveBackup.Run(m.Game, autoBackup, CliProgress(), null);
                    if (r == null) { Console.WriteLine("nothing to back up (no saves in " + SaveBackup.SavesDir(m.Game) + ")"); return 0; }
                    foreach (var pr in r.Pruned) Console.WriteLine("removed an older automatic backup: " + pr);
                    Console.WriteLine("backed up " + r.Files + " files, " + SaveBackup.Mb(r.Bytes) + " (zip " + SaveBackup.Mb(r.ZipBytes) + "; every file read back and checked)");
                    Console.WriteLine(r.Zip);   // the zip path stays the last line
                    return 0;
                }
                case "last-run": {   // last-run [--mark]: how the last game session ended (the window's "ended unexpectedly" offer)
                    var v = LastRun.Check(m.Game, Flag(a, "--mark"));
                    Console.WriteLine(v == null ? "last run: nothing to report" : "last run: " + v.Text + " (" + v.Source + ")");
                    return 0;
                }
                case "backup-dir": {
                    bool toDefault = Flag(a, "--default");
                    if (a.Count < 2 && !toDefault) {
                        Console.WriteLine("save backups: " + SaveBackup.Dir + " (" + (SaveBackup.IsChosen ? "chosen" : "the default") + ")");
                        return 0;
                    }
                    var c = m.SetBackupDir(toDefault ? null : a[1]);   // refused: StopException -> "STOP: <why>", exit 1
                    Console.WriteLine((c.Same ? "save backups already go to: " : "save backups now go to: ") + c.Now);
                    if (c.OldCount > 0) Console.WriteLine("earlier backups stay in: " + c.Before + " (" + c.OldCount + " zip file(s), not moved)");
                    if (!string.Equals(c.Effective, c.Now, StringComparison.OrdinalIgnoreCase)) Console.WriteLine("dev build: SHEXP_TEST_BACKUP_DIR wins: backups go to " + c.Effective);
                    return 0;
                }
                case "set": {
                    if (a.Count < 3) { Console.WriteLine("usage: set <key> <value>"); return 2; }
                    if (a[1].Equals("backup_dir", StringComparison.OrdinalIgnoreCase)) { Console.WriteLine("use: backup-dir <folder> | --default (it checks the folder first)"); return 2; }
                    string ini = Path.Combine(m.Sh, "launcher.ini");
                    var lines = File.Exists(ini) ? File.ReadAllLines(ini).ToList() : new List<string>();
                    lines.RemoveAll(l => l.Trim().StartsWith(a[1] + "=", StringComparison.OrdinalIgnoreCase));
                    lines.Add(a[1] + "=" + a[2]);
                    Fs.WriteAllText(ini, string.Join("\r\n", lines) + "\r\n");
                    return 0;
                }
            }
            Console.WriteLine("unknown command " + cmd); return 2;
        } catch (StopException e) { Console.WriteLine("STOP: " + e.Message); Log.W("stop: " + e.Message); return 1; }
        catch (GuardException e) { Console.WriteLine("GUARD: " + e.Message); return 3; }
        catch (Exception e) { Console.WriteLine("ERROR: " + e); Log.W("error: " + e); return 1; }
    }
}

}

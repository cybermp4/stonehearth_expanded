// SaveBackup.cs - the player's saves (<game>\saved_games) copied into a verified zip OUTSIDE the game folder, so the
// backups survive Uninstall (user request 2026-11-22: "a backup option in the launcher, and making sure it auto backups
// before installing"; docs\launcher_design.md section 19). The game files themselves are already safe: install.json +
// stonehearth_expanded\backup put every one back byte for byte.
//   Documents\Stonehearth Expanded\Save backups\auto_<yyyyMMdd_HHmmss>.zip    before every Install (the last 3 are kept)
//   Documents\Stonehearth Expanded\Save backups\saves_<yyyyMMdd_HHmmss>.zip   "Back up now" / --cli backup-saves (kept)
// Rules: saved_games\ is only ever READ (opened for reading, shared, never moved, written or deleted); free space is
// checked first; the zip is written as <name>.zip.partial, read back (entry count, every size and SHA-256 equal to what
// was read from the save), and only then renamed; a failure or a cancel removes the partial; pruning deletes only our
// own auto_<timestamp>.zip files beyond the newest 3. No restore in v1: the player copies folders back by hand.
// Dev builds only: SHEXP_TEST_BACKUP_DIR (the backups folder), SHEXP_TEST_FREE_BYTES (pretend free space),
// SHEXP_TEST_BACKUP_CANCEL_AFTER (cancel once that many bytes are read). gui_test / clean_install_test keep the backups
// out of the real Documents folder with the first.
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.RegularExpressions;

namespace ShExp {

public class BackupCancelledException : StopException { public BackupCancelledException() : base(L.T("backup.cancelled", "The save backup was cancelled. Nothing was written.")) { } }

public static class SaveBackup {
    public const int KeepAuto = 3;
    const long Margin = 64L << 20;   // zip headers, the file system's slack: needed on top of the saves' own size
    static readonly Regex Ours = new Regex(@"^(auto|saves)_\d{8}_\d{6}(_\d+)?\.zip$", RegexOptions.IgnoreCase);
    static readonly Regex AutoName = new Regex(@"^auto_\d{8}_\d{6}(_\d+)?\.zip$", RegexOptions.IgnoreCase);

    // the folder the player chose (user 2026-11-23: "allow users to change backup location in the launcher settings"):
    // launcher.ini backup_dir=, set by Manager when it reads launcher.ini; null or "" = DefaultDir. Changing it moves
    // nothing: the zips already made stay where they are (the window says where), and the keep-3 rotation only ever
    // looks at the current folder.
    public static string Chosen;
    public static string DefaultDir { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), Product.Name, "Save backups"); } }
    public static bool IsChosen { get { return !string.IsNullOrEmpty(Chosen); } }
    public static string Dir {
        get {
#if !SHEXP_RELEASE
            string t = Environment.GetEnvironmentVariable("SHEXP_TEST_BACKUP_DIR");
            if (!string.IsNullOrEmpty(t)) return Fs.Full(t);   // dev builds: the test folder wins over the setting
#endif
            if (IsChosen) { try { return Fs.Full(Chosen); } catch { return Chosen; } }   // (a broken hand-edited path: Run says so)
            return DefaultDir;
        }
    }
    // where a backup may be WRITTEN (Run, Open backups folder): Dir, except that a DEV build fails closed (coordinator
    // 2026-11-23, after two test runs wrote zips into the real OneDrive Documents): nothing is written into the user's real
    // Documents or a OneDrive folder, whether SHEXP_TEST_BACKUP_DIR or a chosen folder points there; and with neither of
    // the two set (the default folder is in Documents) nothing is written at all: logged, and the step stops.
    // SHEXP_TEST_BACKUP_DIR wins over a chosen folder. Release builds: the chosen folder, else Documents.
    public static string WriteDir() {
        string dir = Dir;
#if !SHEXP_RELEASE
        string t = Environment.GetEnvironmentVariable("SHEXP_TEST_BACKUP_DIR");
        string why = !string.IsNullOrEmpty(t) ? (InRealUserFolder(dir) ? "SHEXP_TEST_BACKUP_DIR points into the real Documents / OneDrive" : null)
                   : IsChosen ? (InRealUserFolder(dir) ? "the chosen backup folder is in the real Documents / OneDrive" : null)
                   : "SHEXP_TEST_BACKUP_DIR is not set";
        if (why != null) {
            Log.W("save backup: REFUSED (dev build): " + why + "; nothing written to " + dir);
            throw new GuardException("dev build: no save backup into the real Documents / OneDrive (" + why + "; tests set SHEXP_TEST_BACKUP_DIR to a scratch folder). Nothing was written.");
        }
#endif
        return dir;
    }
    // may `chosen` be the backup folder (Settings: Change…; --cli backup-dir)? null = yes, else why not, said to the
    // player. Checked: a full path; not the top of the system drive; not inside the game folder (Uninstall / Steam's
    // Verify could remove it); the guard's protected folders; dev builds: not the real Documents / OneDrive; and it can
    // be created and written (a temp file is written and deleted; a folder this check made is removed again on a failure).
    // Other drives, their roots and folders on them are fine.
    public static string Refuse(string chosen, string game) {
        if (string.IsNullOrWhiteSpace(chosen)) return L.T("backup.no_folder", "No folder was chosen.");
        chosen = chosen.Trim();
        string root0 = Path.IsPathRooted(chosen) ? Path.GetPathRoot(chosen) : "";
        if (!(root0.StartsWith(@"\\") || (root0.Length >= 3 && root0[1] == ':' && root0[2] == '\\')))
            return L.F("backup.not_full_path", "Choose a full folder path, for example D:\\Stonehearth save backups (\"{0}\" is not one).", chosen);
        string full;
        try { full = Fs.Full(chosen); } catch (Exception e) { return L.F("backup.bad_path", "\"{0}\" is not a folder path Windows accepts ({1}).", chosen, e.Message.Trim()); }
        string sysRoot = Path.GetPathRoot(Environment.GetFolderPath(Environment.SpecialFolder.Windows));
        if (!string.IsNullOrEmpty(sysRoot) && full.TrimEnd('\\').Equals(sysRoot.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
            return L.F("backup.system_root", "Backups cannot go in the top of the system drive ({0}). Choose a folder inside it, for example {0}Stonehearth save backups, or another drive.", sysRoot);
        if (!string.IsNullOrEmpty(game) && Fs.IsInside(full, game))
            return L.F("backup.in_game_folder", "That folder is in the game folder ({0}), where Uninstall or Steam's \"Verify integrity of game files\" could delete backups. Choose another folder.", game);
#if !SHEXP_RELEASE
        if (InRealUserFolder(full)) return "dev build: not a folder in the real Documents / OneDrive (tests use scratch folders).";
#endif
        try { Fs.CheckUserFile(Path.Combine(full, "x")); } catch (GuardException e) { return L.F("backup.guarded", "That folder cannot be used (the launcher is {0}). Choose another one.", e.Message); }
        bool existed = Directory.Exists(full);
        string probe = Path.Combine(full, ".shexp_write_test_" + Guid.NewGuid().ToString("N").Substring(0, 8) + ".tmp");
        try {
            Directory.CreateDirectory(full);
            File.WriteAllBytes(probe, new byte[] { 0x53, 0x48 });
            File.Delete(probe);
        } catch (Exception e) {
            try { if (File.Exists(probe)) File.Delete(probe); } catch { }
            try { if (!existed && Directory.Exists(full) && !Directory.EnumerateFileSystemEntries(full).Any()) Directory.Delete(full); } catch { }
            return existed ? L.F("backup.not_writable", "That folder cannot be written to ({0}). Choose another one.", e.Message.Trim()) : L.F("backup.not_makeable", "That folder cannot be made or written to ({0}). Choose another one.", e.Message.Trim());
        }
        return null;
    }
#if !SHEXP_RELEASE
    static bool InRealUserFolder(string dir) {
        string full = Fs.Full(dir).TrimEnd('\\') + "\\";
        foreach (var root in new[] { Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), Environment.GetEnvironmentVariable("OneDrive"),
                                     Environment.GetEnvironmentVariable("OneDriveConsumer"), Environment.GetEnvironmentVariable("OneDriveCommercial") }) {
            if (string.IsNullOrEmpty(root)) continue;
            string r = Fs.Full(root).TrimEnd('\\') + "\\";
            if (full.StartsWith(r, StringComparison.OrdinalIgnoreCase)) return true;
        }
        return false;
    }
#endif
    public static string SavesDir(string game) { return Path.Combine(game, "saved_games"); }

    public class Info { public int Saves; public int Files; public long Bytes; public List<string> Paths = new List<string>(); }
    public class Result { public string Zip; public int Files; public long Bytes; public long ZipBytes; public List<string> Pruned = new List<string>(); }
    public class Existing { public string Path; public string Name; public long Bytes; public DateTime Time; public bool Auto; }

    // every file under saved_games\ (links to other folders are not followed: only the saves themselves)
    public static Info Measure(string game) {
        var info = new Info(); string root = SavesDir(game);
        if (!Directory.Exists(root)) return info;
        var stack = new Stack<string>(); stack.Push(root);
        while (stack.Count > 0) {
            string d = stack.Pop();
            foreach (var sub in Directory.GetDirectories(d)) {
                if ((File.GetAttributes(sub) & FileAttributes.ReparsePoint) != 0) { Log.W("save backup: skipped a linked folder " + sub); continue; }
                stack.Push(sub);
            }
            foreach (var f in Directory.GetFiles(d)) { info.Paths.Add(f); info.Bytes += new FileInfo(f).Length; }
        }
        info.Paths.Sort(StringComparer.OrdinalIgnoreCase);
        info.Files = info.Paths.Count;
        info.Saves = Directory.GetDirectories(root).Length;
        return info;
    }

    // the folder a backup_dir= value means (without the dev test folder)
    public static string FolderFor(string chosen) {
        if (string.IsNullOrWhiteSpace(chosen)) return DefaultDir;
        try { return Fs.Full(chosen.Trim()); } catch { return chosen.Trim(); }
    }
    // our backups in the current folder, newest first (the keep-3 rotation prunes from this list only)
    public static List<Existing> Backups() { return BackupsIn(Dir); }
    public static List<Existing> BackupsIn(string dir) {
        var r = new List<Existing>();
        try {
            if (!Directory.Exists(dir)) return r;
            foreach (var f in new DirectoryInfo(dir).GetFiles("*.zip"))
                if (Ours.IsMatch(f.Name)) r.Add(new Existing { Path = f.FullName, Name = f.Name, Bytes = f.Length, Time = f.LastWriteTime, Auto = AutoName.IsMatch(f.Name) });
        } catch (Exception e) { Log.W("save backup: cannot list " + dir + ": " + e.Message); }
        return r.OrderByDescending(x => x.Name, StringComparer.OrdinalIgnoreCase).ToList();
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool GetDiskFreeSpaceExW(string dir, out ulong freeToCaller, out ulong total, out ulong totalFree);
    public static long FreeBytes(string dir) {
#if !SHEXP_RELEASE
        long fake; if (long.TryParse(Environment.GetEnvironmentVariable("SHEXP_TEST_FREE_BYTES"), out fake)) return fake;
#endif
        ulong free, total, tf;
        if (!GetDiskFreeSpaceExW(dir, out free, out total, out tf)) throw new StopException(L.F("backup.free_space_unreadable", "Cannot read the free space of {0} (error {1}).", dir, Marshal.GetLastWin32Error()));
        return (long)free;
    }
    public static string Mb(long b) { return (b / 1048576.0).ToString(b < 10L << 20 ? "0.0" : "0") + " MB"; }

    // the backup; null when there is nothing to back up (no saved_games\ or no file in it).
    // progress(done, total, phase): phase "copy" (reading the saves into the zip) or "check" (reading the zip back)
    public static Result Run(string game, bool auto, Action<long, long, string> progress, Func<bool> cancelled) {
        var info = Measure(game);
        if (info.Files == 0) { Log.W("save backup: nothing to back up (" + SavesDir(game) + ")"); return null; }
        string dir = WriteDir();   // a dev build fails closed here (see WriteDir)
        // a chosen folder was checked when it was chosen (Refuse); launcher.ini can still be edited by hand, or the drive gone
        string useOther = IsChosen ? " " + L.T("backup.use_other", "Choose another folder in Settings → Saves… → Change…, or Default.") : "";
        if (IsChosen && Fs.IsInside(dir, game))
            throw new StopException(L.F("backup.dir_in_game", "The save backup folder {0} is inside the game folder. Uninstall or Steam's \"Verify integrity of game files\" could delete backups there.", dir) + useOther);
        Fs.CheckUserFile(Path.Combine(dir, "x"));   // never a protected folder (Documents may be on a network share)
        try { Directory.CreateDirectory(dir); }
        catch (Exception e) when (e is IOException || e is UnauthorizedAccessException || e is NotSupportedException || e is ArgumentException) {
            throw new StopException(L.F("backup.dir_not_made", "The save backup folder {0} cannot be made ({1}).", dir, e.Message.Trim()) + useOther);
        }
        // a partial zip of ours left by a launcher that was killed mid-backup (older than an hour): removed
        foreach (var old in new DirectoryInfo(dir).GetFiles("*.zip.partial"))
            if (Ours.IsMatch(old.Name.Substring(0, old.Name.Length - ".partial".Length)) && old.LastWriteTimeUtc < DateTime.UtcNow.AddHours(-1)) {
                try { Fs.DeleteUserFile(old.FullName); Log.W("save backup: removed a stale " + old.Name); } catch (Exception e) { Log.W("save backup: could not remove " + old.FullName + ": " + e.Message); }
            }
        long need = info.Bytes + Margin, free = FreeBytes(dir);
        if (free < need)
            throw new StopException(L.F("backup.no_space", "Not enough free disk space for the save backup: it needs about {0} in {1}, {2} are free.", Mb(need), dir, Mb(free)));
#if !SHEXP_RELEASE
        long cancelAt; bool testCancel = long.TryParse(Environment.GetEnvironmentVariable("SHEXP_TEST_BACKUP_CANCEL_AFTER"), out cancelAt);
#endif
        long done = 0;
        Func<bool> stop = () => (cancelled != null && cancelled())
#if !SHEXP_RELEASE
            || (testCancel && done >= cancelAt)
#endif
            ;
        string stamp = DateTime.Now.ToString("yyyyMMdd_HHmmss"), name = (auto ? "auto_" : "saves_") + stamp;
        string zip = Path.Combine(dir, name + ".zip");
        for (int n = 2; File.Exists(zip) || File.Exists(zip + ".partial"); n++) zip = Path.Combine(dir, name + "_" + n + ".zip");
        string part = zip + ".partial";
        Fs.CheckUserFile(part); Fs.CheckUserFile(zip);
        string root = SavesDir(game);
        Log.W("save backup: " + info.Files + " files, " + Mb(info.Bytes) + " from " + root + " -> " + zip + (auto ? " (automatic, before Install)" : ""));
        var hashes = new Dictionary<string, (long len, string sha)>(StringComparer.Ordinal);
        try {
            var buf = new byte[1 << 20];
            using (var fs = new FileStream(part, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            using (var z = new ZipArchive(fs, ZipArchiveMode.Create)) {
                foreach (var f in info.Paths) {
                    string rel = f.Substring(root.Length + 1).Replace('\\', '/');
                    FileStream src;
                    // READ ONLY, shared: the game may hold its files open; a file someone holds exclusively stops the backup
                    try { src = new FileStream(f, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 16, FileOptions.SequentialScan); }
                    catch (IOException e) { throw new StopException(L.F("backup.read_failed_running", "A save file could not be read (is the game running?): {0} ({1})", f, e.Message.Trim())); }
                    catch (UnauthorizedAccessException e) { throw new StopException(L.F("backup.read_failed", "A save file could not be read: {0} ({1})", f, e.Message.Trim())); }
                    using (src)
                    using (var sha = SHA256.Create()) {
                        var entry = z.CreateEntry(rel, CompressionLevel.Fastest);
                        try { entry.LastWriteTime = File.GetLastWriteTime(f); } catch { }
                        long len = 0;
                        using (var dst = entry.Open()) {
                            int r;
                            while ((r = src.Read(buf, 0, buf.Length)) > 0) {
                                if (stop()) throw new BackupCancelledException();
                                dst.Write(buf, 0, r); sha.TransformBlock(buf, 0, r, null, 0);
                                len += r; done += r; progress?.Invoke(done, info.Bytes, "copy");
                            }
                        }
                        sha.TransformFinalBlock(buf, 0, 0);
                        hashes[rel] = (len, BitConverter.ToString(sha.Hash).Replace("-", ""));
                    }
                }
            }
            // read it back: the same entries, every size and SHA-256 as read from the saves
            long check = 0;
            using (var z = ZipFile.OpenRead(part)) {
                if (z.Entries.Count != hashes.Count) throw new StopException(L.F("backup.check_count", "The save backup did not check out: {0} entries in the zip, {1} files read.", z.Entries.Count, hashes.Count));
                foreach (var e in z.Entries) {
                    (long len, string sha) want;
                    if (!hashes.TryGetValue(e.FullName, out want)) throw new StopException(L.F("backup.check_unexpected", "The save backup did not check out: unexpected entry {0}", e.FullName));
                    using (var s = e.Open())
                    using (var sha = SHA256.Create()) {
                        long len = 0; int r;
                        while ((r = s.Read(buf, 0, buf.Length)) > 0) {
                            if (cancelled != null && cancelled()) throw new BackupCancelledException();
                            sha.TransformBlock(buf, 0, r, null, 0); len += r; check += r; progress?.Invoke(check, info.Bytes, "check");
                        }
                        sha.TransformFinalBlock(buf, 0, 0);
                        string got = BitConverter.ToString(sha.Hash).Replace("-", "");
                        if (len != want.len || got != want.sha) throw new StopException(L.F("backup.check_differs", "The save backup did not check out: {0} differs from the save ({1} / {2} bytes).", e.FullName, len, want.len));
                    }
                }
            }
            // a save that changed size while it was read (the game saving right then) is not a good copy
            foreach (var f in info.Paths) {
                string rel = f.Substring(root.Length + 1).Replace('\\', '/');
                if (new FileInfo(f).Length != hashes[rel].len) throw new StopException(L.F("backup.save_changed", "A save changed while it was backed up: {0}. Close the game, then try again.", f));
            }
            File.Move(part, zip);   // both checked with Fs.CheckUserFile above (Documents may be redirected to a share)
        } catch {
            try { if (File.Exists(part)) Fs.DeleteUserFile(part); } catch (Exception de) { Log.W("save backup: could not remove " + part + ": " + de.Message); }
            throw;
        }
        var res = new Result { Zip = zip, Files = info.Files, Bytes = info.Bytes, ZipBytes = new FileInfo(zip).Length };
        if (auto) {
            foreach (var old in BackupsIn(dir).Where(x => x.Auto).Skip(KeepAuto)) {   // only the folder this zip went to
                try { Fs.DeleteUserFile(old.Path); res.Pruned.Add(old.Name); } catch (Exception e) { Log.W("save backup: could not prune " + old.Path + ": " + e.Message); }
            }
        }
        Log.W("save backup: done, " + res.Files + " files checked, zip " + Mb(res.ZipBytes) + (res.Pruned.Count > 0 ? "; older automatic backups removed: " + string.Join(", ", res.Pruned) : ""));
        return res;
    }

    // one line for the Saves page / the uninstall report
    public static string HowToRestore(string game) {
        return L.F("backup.how_to_restore", "To restore by hand: close the game, open the backup zip and copy its save folders into {0}.", SavesDir(game));
    }
}

}

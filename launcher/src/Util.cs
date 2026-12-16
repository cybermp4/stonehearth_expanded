// Util.cs - hashing, guarded file writes, logging, JSON, PE headers. Shared by the launcher and the payload tool.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

namespace ShExp {

public static class Product {
    public const string Name = "Stonehearth Expanded";
    public const string Version = "1.1.2";   // THE version: launcher, payload (PayloadTool default), hook (hook\src\launcher_status.h SHEXP_HOOK_VERSION), launcher_check.js EXPECTS, shexp_start.exe; offline_test checks they agree
    // the name players see for Version (user 2026-11-26: the tests were "Beta 3", then "Beta 4" (2026-11-28); user
    // 2026-12-04: the next one is "Public release 1.0", shown as "1.0"); 2026-12-10: the play test build of 1.1 is "1.1 Test 1"; 2026-12-12: the 1.1 release candidates are "1.1 RC 1", "1.1 RC 2" (never packaged) and "1.1 RC 3"; RC 3 was released as "1.1" (1.1.0) on the user's word. launcher_check.js DISPLAY, README's {VERSION} and the setup's
    // AppVerName follow it; the asset names keep the version. Version stays the machine version: the update logic
    // (Versions.Compare), --version, the logs and support. "" = show the version itself.
    public const string DisplayName = "";   // since 1.1.1: the version itself (no separate name)
    // the launcher exe's Windows File version (AssemblyInfo.cs; Explorer > Properties > Details): Version's numbers as
    // a.b.c.0 (a prerelease such as 1.0.1-beta1 keeps its a.b.c). Bump it with Version; offline_test checks they agree.
    public const string FileVersion = "1.1.2.0";
    // the launcher's OWN version, shown on its window and Settings page only (issue 18: the launcher had none and showed
    // Expanded's, so 1.1 said "Launcher 1.1" while it was still the 1.0 launcher plus a few bug-report changes). Display
    // only: the update check, the payload, the hook, --version and the logs keep using Version. 1.1 (user 2026-12-13, first
    // 1.2, then "the launcher should be 1.1 now not 1.2"): the first launcher with its own number, and the first that
    // downloads and installs updates itself (SelfUpdate.cs).
    public const string LauncherVersion = "1.1";
    // a version as players see it: this build's version by its display name, any other version as it is
    public static string Display(string version) { return version != null && version == Version && DisplayName.Length > 0 ? DisplayName : version; }
    public const int AppId = 253250;
    public const string NoticesFile = "THIRD_PARTY_NOTICES.txt";   // the payload's licence notices (packaging\), kept in stonehearth_expanded\payload
    public const string LicenseFile = "LICENSE.txt";               // our own code's MIT licence (the repo's LICENSE)
    public const string CreditsFile = "CREDITS.html";              // Chromium's credits, with the UI host (packaging\, gitignored)
    // the project page: Discord card button, bug reports (launcher_check.js keeps its own LINKS.github for the game's UI)
    public const string GitHubUrl = "https://github.com/cybermp4/stonehearth_expanded";
    // the main window's link icons (user 2026-12-13, in this order: Steam - Discord - GitHub - Ko-fi; GitHub is GitHubUrl)
    public const string SteamModsUrl = "https://steamcommunity.com/id/Cyber_mp4/myworkshopfiles/?appid=253250";
    public const string DiscordUrl = "https://discord.com/invite/GmRGnuyyxT";
    public const string KofiUrl = "https://ko-fi.com/projectcyber";
    // the ACE fixes mod, shipped through the payload (payload kind "mod"; the Workshop item is only the pop-up:
    // coordinator 2026-11-22); present in Expanded mode only
    public const string AceModRel = @"mods\stonehearth_expanded_ace\";
    // our folders in the game folder (beta 1 used other names: OldNames.cs)
    public const string ShDir = "stonehearth_expanded";             // <game>\stonehearth_expanded\: install record, backups, payload, logs, launcher
    public const string HookDirRel = @"x64\stonehearth_expanded";   // the hook and its files
    public const string CacheDir = "stonehearth_expanded_cache";     // the hook's mod hash cache
    // the lower-memory COPY of x64\Stonehearth.exe that PLAY starts (user 2026-11-23: the original stays byte for byte
    // stock, so Steam's Play and Play without Expanded run the untouched game); made by the launcher from the player's
    // own stock exe (SegHeap.Make), checked by hash at every start, removed by the uninstall
    public const string ExeCopyName = "Stonehearth_Expanded.exe";
    public const string ExeCopyRel = @"x64\" + ExeCopyName;
    // the game's process names (the original, the copy) for "is the game running" and crash records
    public static readonly string[] GameProcessNames = { "Stonehearth", "Stonehearth_Expanded" };
}

// Every write the launcher makes goes through Fs. Protected folders, which no write may ever reach:
//  - dev builds (SHEXP_RELEASE not defined): the folders in launcher\dev_local.ini (protect=: this PC's live Steam
//    library; repo rule: never write there), compiled in as DevProtect.Roots by build.cmd; no file, no dev build;
//  - any build: the folders in SHEXP_PROTECT (';'-separated). It can only add protection; the tests use it to prove
//    the guard without naming the live library.
// The check fails CLOSED. A path counts as protected when
//  - its written form or its REAL form is inside a protected root. Real = GetFinalPathNameByHandle of the nearest
//    existing item (follows junctions, symlinks, subst drives, 8.3 names; Windows' trailing-dot trimming applies);
//  - it resolves to a network path (UNC, a mapped or redirected drive, \\localhost\D$\...): local drives only;
//  - it or any existing ancestor of its real path has the volume serial + file ID of a protected root (any alias left);
//  - the nearest existing item, or an ancestor, cannot be opened or resolved (dangling link, access denied, ...);
//  - SHEXP_PROTECT holds an entry that cannot be read.
public static class Fs {
#if SHEXP_RELEASE
    public const bool DevGuard = false;
    public const string BuildType = "release";
#else
    public const bool DevGuard = true;
    public const string BuildType = "dev";
#endif
    // full path without a trailing backslash, except for a drive root ("X:\" stays "X:\", never the drive-relative "X:")
    public static string Full(string p) { string f = Path.GetFullPath(p).TrimEnd('\\'); return f.EndsWith(":") ? f + "\\" : f; }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint GetFinalPathNameByHandleW(Microsoft.Win32.SafeHandles.SafeFileHandle h, StringBuilder buf, uint len, uint flags);
    [StructLayout(LayoutKind.Sequential, Pack = 4)]   // BY_HANDLE_FILE_INFORMATION: 52 bytes, FILETIMEs 4-aligned
    struct BHFI { public uint Attr; public long Ctime, Atime, Wtime; public uint Vol, SizeHi, SizeLo, Links, IdxHi, IdxLo; }
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandle(Microsoft.Win32.SafeHandles.SafeFileHandle h, out BHFI i);

    // a path CreateFile can open: normal paths WITHOUT \\?\ (so Windows applies its own trimming of trailing dots and
    // spaces); very long ones with \\?\ or \\?\UNC\; an already prefixed one as it is
    static string OpenForm(string p) {
        if (p.StartsWith(@"\\?\") || p.StartsWith(@"\\.\")) return p;
        if (p.Length < 250) return p;
        if (p.StartsWith(@"\\")) return @"\\?\UNC\" + p.Substring(2).TrimEnd('\\');
        string t = p.TrimEnd('\\'); return @"\\?\" + t + (t.EndsWith(":") ? "\\" : "");
    }
    // open an existing file or folder (following links) and read its final path and identity; false when it cannot
    static bool Resolve(string path, out string final, out string id) {
        final = null; id = null;
        using (var h = CreateFileW(OpenForm(path), 0x80 /*FILE_READ_ATTRIBUTES*/, 7, IntPtr.Zero, 3 /*OPEN_EXISTING*/, 0x02000000 /*BACKUP_SEMANTICS*/, IntPtr.Zero)) {
            if (h.IsInvalid) return false;
            var sb = new StringBuilder(1024);
            uint n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0);
            if (n >= sb.Capacity) { sb = new StringBuilder((int)n + 2); n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0); }
            if (n == 0 || n >= sb.Capacity) return false;
            string r = sb.ToString(0, (int)n);
            if (r.StartsWith(@"\\?\UNC\", StringComparison.OrdinalIgnoreCase)) r = @"\\" + r.Substring(8);
            else if (r.StartsWith(@"\\?\")) r = r.Substring(4);
            BHFI i;
            if (!GetFileInformationByHandle(h, out i)) return false;
            final = r.TrimEnd('\\'); if (final.EndsWith(":")) final += "\\";
            id = i.Vol.ToString("X8") + ":" + i.IdxHi.ToString("X8") + i.IdxLo.ToString("X8");
            return true;
        }
    }
    [StructLayout(LayoutKind.Sequential, Pack = 4)]   // WIN32_FILE_ATTRIBUTE_DATA
    struct WFAD { public uint Attr, C1, C2, A1, A2, W1, W2, SizeHi, SizeLo; }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool GetFileAttributesExW(string name, int level, out WFAD data);
    enum PathState { Missing, Exists, Error }
    // does p exist (the item itself: a dangling link exists)? Only "file / path not found" means missing; any other
    // error (access denied, a bad network name, a missing drive, an invalid name) is an Error, which counts as protected
    static PathState Probe(string p) {
        WFAD d;
        if (GetFileAttributesExW(OpenForm(p), 0, out d)) return PathState.Exists;
        int e = Marshal.GetLastWin32Error();
        return e == 2 || e == 3 ? PathState.Missing : PathState.Error;
    }
    // the real path of p (existing or not): its nearest existing item resolved by the file system, plus the rest with
    // Windows' trimming of trailing dots / spaces. False when that item cannot be resolved or an ancestor cannot be probed.
    public static bool TryRealPath(string p, out string real) {
        real = null;
        string full;
        try { full = Path.GetFullPath(p); } catch { return false; }
        var tail = new List<string>();
        string cur = full;
        while (true) {
            var s = Probe(cur);
            if (s == PathState.Exists) break;
            if (s == PathState.Error) return false;
            tail.Insert(0, Path.GetFileName(cur.TrimEnd('\\')).TrimEnd('.', ' '));
            cur = Path.GetDirectoryName(cur.TrimEnd('\\'));
            if (cur == null) return false;                                 // not even the drive exists
        }
        string head, id;
        if (!Resolve(cur, out head, out id)) return false;
        string res = head.TrimEnd('\\');
        foreach (var t in tail) if (t.Length > 0) res += "\\" + t;
        real = res;
        return true;
    }
    public static string RealPath(string p) { string r; if (!TryRealPath(p, out r)) throw new GuardException("cannot resolve " + p); return r; }
    static bool IsNetwork(string path) {
        if (path.StartsWith(@"\\")) return true;
        try { string root = Path.GetPathRoot(path); return root.Length > 0 && new DriveInfo(root).DriveType == DriveType.Network; } catch { return true; }
    }

    class Root { public string Full, Real, Id; }
    static List<Root> _roots; static bool _rootsBroken;
    static List<Root> Roots() {
        if (_roots != null) return _roots;
        var raw = new List<string>();
        if (DevGuard) raw.AddRange(DevProtect.Roots);   // generated from launcher\dev_local.ini (empty in release builds)
        string env = Environment.GetEnvironmentVariable("SHEXP_PROTECT");
        // a variable set to "" can come back as null: .NET Framework then reads Windows' last error, which an earlier
        // lookup of an unset variable (SHEXP_LANG, Lang.cs) leaves at "not found". The environment block itself is sure.
        if (env == null) foreach (System.Collections.DictionaryEntry kv in Environment.GetEnvironmentVariables())
            if (string.Equals(kv.Key as string, "SHEXP_PROTECT", StringComparison.OrdinalIgnoreCase)) { env = kv.Value as string ?? ""; break; }
        if (env != null && env.Trim().Length == 0) _rootsBroken = true;   // set but empty: fail closed
        foreach (var s in (env ?? "").Split(';')) if (s.Trim().Length > 0) raw.Add(s.Trim());
        var r = new List<Root>();
        // every root must be readable: an invalid entry, a root on a missing drive, or one we cannot resolve protects all
        foreach (var x in raw) {
            try {
                var ri = new Root { Full = Full(x) };
                string real; if (!TryRealPath(ri.Full, out real)) { _rootsBroken = true; continue; }
                ri.Real = real;
                var st = Probe(ri.Full);
                if (st == PathState.Error) { _rootsBroken = true; continue; }
                if (st == PathState.Exists) { string f, id; if (!Resolve(ri.Full, out f, out id)) { _rootsBroken = true; continue; } ri.Id = id; }
                r.Add(ri);
            } catch { _rootsBroken = true; }
        }
        return _roots = r;
    }
    static bool Inside(string path, string root) {
        return path.Equals(root, StringComparison.OrdinalIgnoreCase) || path.StartsWith(root.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase);
    }
    // is p the folder `root` itself or inside it, by the full or the real path (a junction, a subst drive, a short name)?
    public static bool IsInside(string p, string root) {
        string pf = Full(p), rf = Full(root), pr, rr;
        if (Inside(pf, rf)) return true;
        if (!TryRealPath(pf, out pr)) pr = pf;
        if (!TryRealPath(rf, out rr)) rr = rf;
        return Inside(pr, rr) || Inside(pf, rr) || Inside(pr, rf);
    }
    // may p be written (or used as a game folder)? false = protected; see the class comment
    // allowNetwork: a file of the player's own outside the game (the desktop shortcut, the bug report zip): a desktop
    // redirected to a network share is normal in companies (pre-beta review item 12); the protected roots still apply
    public static bool Protected(string p, bool allowNetwork = false) {
        var roots = Roots();
        if (_rootsBroken) return true;
        string full, real;
        try { full = Full(p); } catch { return true; }
        if (!TryRealPath(full, out real)) return true;
        if (!allowNetwork && (IsNetwork(full) || IsNetwork(real))) return true;
        foreach (var root in roots)
            if (Inside(full, root.Full) || Inside(real, root.Full) || Inside(full, root.Real) || Inside(real, root.Real)) return true;
        var ids = new HashSet<string>(roots.Where(x => x.Id != null).Select(x => x.Id));
        if (ids.Count > 0)
            for (string cur = real; cur != null; cur = Path.GetDirectoryName(cur.TrimEnd('\\'))) {
                var st = Probe(cur);
                if (st == PathState.Missing) continue;
                if (st == PathState.Error) return true;
                string f, id;
                if (!Resolve(cur, out f, out id) || ids.Contains(id)) return true;
                if (cur.EndsWith(":\\")) break;
            }
        return false;
    }
    public static bool UnderLiveLibrary(string p) { return Protected(p); }
    // "<volume serial>:<file index>" of an existing item (the identity the guard compares; tests check it against fsutil)
    public static string Identity(string p) { string f, id; return Resolve(Path.GetFullPath(p), out f, out id) ? id : null; }
    public static void Check(string p) {
        if (Protected(p)) throw new GuardException(DevGuard || Guarded() ? "refusing to write to " + (DevGuard ? "a protected folder (dev build: the live Steam library, launcher\\dev_local.ini), " : "a folder listed in SHEXP_PROTECT, ") +
                                                   "a network path or a path that cannot be resolved: " + p : L.F("fs.refuse_network", "refusing to write to a network path or a path that cannot be resolved: {0}", p));
        NoLinkOnTheWay(p);
    }
    static bool Guarded() { return !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("SHEXP_PROTECT")); }
    // the player's own files outside the game folder (desktop shortcut, bug report): network paths allowed
    public static void CheckUserFile(string p) {
        if (Protected(p, true)) throw new GuardException(DevGuard || Guarded() ? "refusing to write to " + (DevGuard ? "a protected folder (dev build: the live Steam library) or " : "a folder listed in SHEXP_PROTECT or ") +
                                                         "a path that cannot be resolved: " + p : L.F("fs.refuse_unresolved", "refusing to write to a path that cannot be resolved: {0}", p));
        NoLinkOnTheWay(p);
    }
    // L1 (security review 2026-11-23): under the game folder nothing is written or deleted THROUGH a link. Every existing
    // folder between the game folder and p must be a plain folder (no junction, symbolic link or mount point: one under
    // x64\stonehearth_expanded or mods\stonehearth_expanded_ace would send the writes and deletes somewhere else), and p's folder must
    // resolve inside the game folder. p itself may be a link for a delete or a rename (that touches only the link); a
    // write into it is refused by CheckWrite. The game folder itself may be a link (a Steam library moved elsewhere).
    static string _gameRoot, _gameRootReal;
    public static void SetGameRoot(string game) {
        if (string.IsNullOrEmpty(game)) { _gameRoot = _gameRootReal = null; return; }
        _gameRoot = Full(game); string r; _gameRootReal = TryRealPath(_gameRoot, out r) ? r : _gameRoot;
    }
    static void NoLinkOnTheWay(string p) {
        string root = _gameRoot; if (root == null) return;
        string full; try { full = Full(p); } catch { return; }   // (Protected has already refused a path it cannot read)
        if (full.Equals(root, StringComparison.OrdinalIgnoreCase) || !Inside(full, root)) return;
        for (string cur = Path.GetDirectoryName(full); cur != null && cur.Length > root.Length; cur = Path.GetDirectoryName(cur)) {
            var st = Probe(cur);
            if (st == PathState.Missing) continue;
            if (st == PathState.Error) throw new GuardException(L.F("fs.refuse_unchecked", "refusing to write to {0}: {1} cannot be checked", p, cur));
            if (IsLink(cur)) throw new GuardException(L.F("fs.refuse_link_on_way", "refusing to write or delete through a link in the game folder: {0} is a junction or symbolic link. " +
                                                      "Remove that link, then try again.", cur));
        }
        string dir = Path.GetDirectoryName(full), real;
        if (dir != null && dir.Length > root.Length && Probe(dir) == PathState.Exists && TryRealPath(dir, out real) && !Inside(real, _gameRootReal) && !Inside(real, root))
            throw new GuardException(L.F("fs.refuse_outside", "refusing to write to {0}: its folder is really {1}, outside the game folder", p, real));
    }
    // a write into p (create, overwrite, append): Check, and p itself must not be a link (a symbolic link to a file
    // elsewhere would be written through). user: the player's own files (CheckUserFile: network paths allowed)
    public static void CheckWrite(string p, bool user = false) {
        if (user) CheckUserFile(p); else Check(p);
        if (Probe(Full(p)) == PathState.Exists && IsLink(p)) throw new GuardException(L.F("fs.refuse_link", "refusing to write through a link: {0} is a symbolic link or junction (it points somewhere else)", p));
    }
    public static void DeleteUserFile(string p) { CheckUserFile(p); Retry(() => { if (File.Exists(p)) { File.SetAttributes(p, FileAttributes.Normal); File.Delete(p); } }, "delete " + p); }

    // transient locks: an antivirus scanning a new PE, Explorer reading the shortcut's icon, the search indexer (pre-beta
    // review item 5). Sharing violation (32), lock violation (33) or access denied (5): up to 9 retries, ~11 s in all
    public static void Retry(Action op, string what) {
        for (int i = 0; ; i++) {
            try { op(); return; }
            catch (Exception e) when (i < 9 && Transient(e)) {
                Log.W("busy, retry " + (i + 1) + ": " + what + " (" + e.Message + ")");
                Thread.Sleep(Math.Min(2000, 100 << i));
            }
        }
    }
    static bool Transient(Exception e) {
        if (e is UnauthorizedAccessException) return true;
        if (e is IOException && !(e is FileNotFoundException) && !(e is DirectoryNotFoundException)) { int c = e.HResult & 0xFFFF; return c == 32 || c == 33 || c == 5; }
        return false;
    }
    public static bool IsLink(string p) { try { return (File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0; } catch { return true; } }
    // files under dir; never follows a junction or symlink into another folder
    public static List<string> Files(string dir, string pattern, bool deep) {
        var r = new List<string>();
        if (!Directory.Exists(dir)) return r;
        r.AddRange(Directory.GetFiles(dir, pattern));
        if (deep) foreach (var d in Directory.GetDirectories(dir)) if (!IsLink(d)) r.AddRange(Files(d, pattern, true));
        return r;
    }
    public static void CreateDir(string d) { Check(d); Directory.CreateDirectory(d); }
    public static void WriteAllBytes(string p, byte[] b) { CheckWrite(p); CreateDir(Path.GetDirectoryName(p)); File.WriteAllBytes(p, b); }
    public static void WriteAllText(string p, string s) { CheckWrite(p); CreateDir(Path.GetDirectoryName(p)); File.WriteAllText(p, s, new UTF8Encoding(false)); }
    public static void AppendText(string p, string s) { CheckWrite(p); CreateDir(Path.GetDirectoryName(p)); File.AppendAllText(p, s, new UTF8Encoding(false)); }
    // a new file written by us (stream copy): no alternate data streams come along, so an installed file never carries
    // the download's Mark of the Web (design section 10); flushed to disk (backups must survive a power loss)
    public static void Copy(string src, string dst) {
        CheckWrite(dst); CreateDir(Path.GetDirectoryName(dst));
        Retry(() => {
            if (File.Exists(dst)) File.SetAttributes(dst, FileAttributes.Normal);
            using (var i = new FileStream(src, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, FileOptions.SequentialScan))
            using (var o = new FileStream(dst, FileMode.Create, FileAccess.Write, FileShare.None, 1 << 20)) { i.CopyTo(o, 1 << 20); o.Flush(true); }
        }, "copy " + src + " -> " + dst);
    }
    public static void Delete(string p) { Check(p); Retry(() => { if (File.Exists(p)) { File.SetAttributes(p, FileAttributes.Normal); File.Delete(p); } }, "delete " + p); }
    public static void DeleteDirIfEmpty(string d) {
        Check(d);
        Retry(() => { if (Directory.Exists(d) && Directory.GetFileSystemEntries(d).Length == 0) Directory.Delete(d); }, "delete folder " + d);
    }
    // rename a folder (same volume), with the retries of Retry
    public static void MoveDir(string src, string dst) { Check(src); Check(dst); Retry(() => Directory.Move(src, dst), "move " + src + " -> " + dst); }
    // deletes d and everything in it; a junction / symlink inside is removed as a link, never followed into its target
    public static void DeleteTree(string d) {
        Check(d);
        if (!Directory.Exists(d)) return;
        if (IsLink(d)) { Directory.Delete(d, false); return; }
        DeleteInside(d);
    }
    static void DeleteInside(string d) {
        foreach (var f in Directory.GetFiles(d)) Retry(() => { File.SetAttributes(f, FileAttributes.Normal); File.Delete(f); }, "delete " + f);
        foreach (var s in Directory.GetDirectories(d)) { if (IsLink(s)) Retry(() => Directory.Delete(s, false), "delete link " + s); else DeleteInside(s); }
        Retry(() => Directory.Delete(d, false), "delete folder " + d);
    }
    // empty folders under d (deepest first), d included; links are left alone
    public static void DeleteEmptyDirs(string d) {
        if (!Directory.Exists(d) || IsLink(d)) return;
        foreach (var s in Directory.GetDirectories(d)) DeleteEmptyDirs(s);
        DeleteDirIfEmpty(d);
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool MoveFileExW(string from, string to, uint flags);
    // atomic rename with replace (MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH); same volume only
    public static void Move(string src, string dst, bool replace) {
        Check(src); Check(dst); CreateDir(Path.GetDirectoryName(dst));
        Retry(() => {
            if (!MoveFileExW(src, dst, (replace ? 1u : 0u) | 8u)) {
                int err = Marshal.GetLastWin32Error();
                throw new IOException("move " + src + " -> " + dst + " failed (" + err + ")", unchecked((int)0x80070000) | err);
            }
        }, "move " + src + " -> " + dst);
    }
    // one rename with replace, no retries (a held file: false at once, nothing waits); same volume only
    public static bool MoveOnce(string src, string dst) { Check(src); Check(dst); return MoveFileExW(src, dst, 1u | 8u); }
    // write test: create and delete a small file in dir
    public static bool CanWrite(string dir) {
        try { string t = Path.Combine(dir, ".shexp_write_test"); CheckWrite(t); File.WriteAllText(t, "x"); File.Delete(t); return true; }
        catch (GuardException) { throw; }
        catch { return false; }
    }
}

public class GuardException : Exception { public GuardException(string m) : base(m) { } }
public class StopException : Exception { public StopException(string m) : base(m) { } }   // expected refusals, shown to the player

// M2 (security review 2026-11-23): a launcher started with "Run as administrator" may only Install, Repair and Uninstall
// (the one reason for it: a game folder Windows protects). Whatever it starts runs as administrator too - the game, its
// Workshop mods and UI host, Steam, a browser - so PLAY, Play without Expanded, starting or closing Steam, "Set it for
// me" and opening web pages are refused with Text. Elevated = UAC's full token (TokenElevationTypeFull): an account
// with UAC switched off runs every program that way and is not refused. Dev builds: SHEXP_TEST_ELEVATED=1 / 0 (tests).
public static class Elevation {
    public static string Text { get { return L.T("app.elevated", "The launcher is running as administrator, which is only needed to install into a protected folder. " +
                               "Install, Repair and Uninstall work, but it will not start the game, Steam or web pages. Restart it " +
                               "normally to play."); } }
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(IntPtr token, int cls, out int info, int len, out int retLen);
    static int _state = -1;   // -1 = not asked yet
    public static bool Elevated() {
#if !SHEXP_RELEASE
        string t = Environment.GetEnvironmentVariable("SHEXP_TEST_ELEVATED");
        if (t == "1") return true;
        if (t == "0") return false;
#endif
        // Wine / Proton (Platform.cs): no UAC boundary to keep (every file is the Linux user's), and some Wine versions report
        // a full token for every process, which would refuse PLAY for nothing
        if (Platform.IsWine) return false;
        if (_state < 0) {
            int type = 0, n;
            try { using (var id = System.Security.Principal.WindowsIdentity.GetCurrent()) { if (!GetTokenInformation(id.Token, 18 /*TokenElevationType*/, out type, 4, out n)) type = 0; } } catch { type = 0; }
            _state = type == 2 /*TokenElevationTypeFull*/ ? 1 : 0;
        }
        return _state == 1;
    }
    // throws StopException(Text) when elevated; `what` goes into the log
    public static void Refuse(string what) {
        if (!Elevated()) return;
        Log.W("elevated (run as administrator): refused " + what);
        throw new StopException(Text);
    }
}

// Windows' own programs by their full path (beta 3 security re-check): a bare "explorer.exe" / "notepad.exe" / "cmd.exe"
// is looked up in the launcher's own folder first (the download folder, stonehearth_expanded\, or TEMP for the clean-up copy), so a
// file of that name planted there would run instead, as administrator too when the launcher was started that way
public static class SysExe {
    public static string Explorer { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"); } }
    public static string Notepad { get { return Path.Combine(Environment.SystemDirectory, "notepad.exe"); } }
    public static string Cmd { get { return Path.Combine(Environment.SystemDirectory, "cmd.exe"); } }
}

public static class Hash {
    public static string Sha256File(string path) {
        using (var s = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, FileOptions.SequentialScan))
        using (var h = new SHA256Cng()) return Hex(h.ComputeHash(s));
    }
    public static string Sha256(byte[] b) { using (var h = new SHA256Cng()) return Hex(h.ComputeHash(b)); }
    public static string Sha256Stream(Stream s) { using (var h = new SHA256Cng()) return Hex(h.ComputeHash(s)); }
    public static string Hex(byte[] d) { var sb = new StringBuilder(d.Length * 2); foreach (byte x in d) sb.Append(x.ToString("X2")); return sb.ToString(); }
    public static bool Eq(string a, string b) { return a != null && b != null && string.Equals(a, b, StringComparison.OrdinalIgnoreCase); }
}

public static class Pe {
    // TimeDateStamp and SizeOfImage of a 64-bit PE file (header only)
    public static bool Header(string path, out uint stamp, out uint image) {
        stamp = image = 0;
        try {
            byte[] b = new byte[4096];
            using (var f = File.OpenRead(path)) { if (f.Read(b, 0, b.Length) < 0x200) return false; }
            if (b[0] != 'M' || b[1] != 'Z') return false;
            int nt = BitConverter.ToInt32(b, 0x3C);
            if (nt <= 0 || nt + 0x60 > b.Length || BitConverter.ToUInt32(b, nt) != 0x4550) return false;
            if (BitConverter.ToUInt16(b, nt + 24) != 0x20B) return false;          // PE32+
            stamp = BitConverter.ToUInt32(b, nt + 8);
            image = BitConverter.ToUInt32(b, nt + 24 + 56);
            return true;
        } catch { return false; }
    }
}

public static class Log {
    static readonly object Gate = new object();
    static readonly StringBuilder Early = new StringBuilder();
    static string _file;
    public static event Action<string> Line;
    // once the game folder is known the log goes to <game>\stonehearth_expanded\launcher.log (kept under ~512 KB)
    public static void SetFile(string path) {
        lock (Gate) {
            _file = path;
            try {
                if (File.Exists(path) && new FileInfo(path).Length > 512 * 1024) {
                    string all = File.ReadAllText(path);
                    Fs.WriteAllText(path, all.Substring(all.Length - 256 * 1024));
                }
                if (Early.Length > 0) { Fs.AppendText(path, Early.ToString()); Early.Clear(); }
            } catch { }
        }
    }
    public static void W(string msg) {
        string l = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + "  " + msg + "\r\n";
        lock (Gate) {
            if (_file != null) { try { Fs.AppendText(_file, l); } catch { } } else Early.Append(l);
        }
        var h = Line; if (h != null) h(msg);
    }
    public static string File_ { get { return _file; } }
}

public static class Json {
    static JavaScriptSerializer S() { return new JavaScriptSerializer { MaxJsonLength = int.MaxValue, RecursionLimit = 64 }; }
    public static T Read<T>(string path) { return S().Deserialize<T>(File.ReadAllText(path, Encoding.UTF8)); }
    public static T Parse<T>(string text) { return S().Deserialize<T>(text); }
    public static string Write(object o) { return Indent(S().Serialize(o)); }
    // durable: the data is flushed to disk before the rename, and the previous version is kept as <path>.bak
    public static void Save(string path, object o) {
        string tmp = path + ".tmp";
        Fs.CheckWrite(tmp); Fs.CreateDir(Path.GetDirectoryName(tmp));
        byte[] b = new UTF8Encoding(false).GetBytes(Write(o));
        using (var f = new FileStream(tmp, FileMode.Create, FileAccess.Write, FileShare.None)) { f.Write(b, 0, b.Length); f.Flush(true); }
        if (File.Exists(path)) Fs.Copy(path, path + ".bak");
        Fs.Move(tmp, path, true);
    }
    // read path, or its .bak when path is missing or damaged (power loss); null when neither reads
    public static T ReadWithBackup<T>(string path) where T : class {
        foreach (var p in new[] { path, path + ".bak" }) {
            try { if (File.Exists(p)) { var t = Read<T>(p); if (t != null) { if (p != path) Log.W("read " + p + " (the main file was damaged)"); return t; } } }
            catch (Exception e) { Log.W("could not read " + p + ": " + e.Message); }
        }
        return null;
    }
    // pretty-print compact JSON (strings kept as they are)
    public static string Indent(string j) {
        var sb = new StringBuilder(); int ind = 0; bool str = false;
        for (int i = 0; i < j.Length; i++) {
            char c = j[i];
            if (str) { sb.Append(c); if (c == '\\') { sb.Append(j[++i]); } else if (c == '"') str = false; continue; }
            switch (c) {
                case '"': str = true; sb.Append(c); break;
                case '{': case '[':
                    if (i + 1 < j.Length && (j[i + 1] == '}' || j[i + 1] == ']')) { sb.Append(c).Append(j[++i]); break; }
                    sb.Append(c).Append("\n").Append(' ', ++ind * 2); break;
                case '}': case ']': sb.Append("\n").Append(' ', --ind * 2).Append(c); break;
                case ',': sb.Append(",\n").Append(' ', ind * 2); break;
                case ':': sb.Append(": "); break;
                default: sb.Append(c); break;
            }
        }
        return sb.ToString();
    }
}

public static class Paths {
    // relative path inside the game folder, always with backslashes
    public static string Rel(string root, string full) {
        string r = Fs.Full(root) + "\\", f = Fs.Full(full);
        if (!f.StartsWith(r, StringComparison.OrdinalIgnoreCase)) throw new ArgumentException(full + " is not under " + root);
        return f.Substring(r.Length);
    }
    public static string Join(string root, string rel) { return Path.Combine(root, rel.Replace('/', '\\')); }
}

// NTFS identity of a file: (size, last write, file index). Used to skip re-hashing unchanged files.
public class Fingerprint {
    public long Size { get; set; }
    public long Mtime { get; set; }
    public string FileId { get; set; }
    public string Sha { get; set; }

    [StructLayout(LayoutKind.Sequential, Pack = 4)]   // BY_HANDLE_FILE_INFORMATION: 52 bytes, FILETIMEs 4-aligned
    struct BHFI { public uint Attr; public long Ctime, Atime, Wtime; public uint Vol, SizeHi, SizeLo, Links, IdxHi, IdxLo; }
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandle(IntPtr h, out BHFI i);

    public static Fingerprint Of(string path) {
        var fi = new FileInfo(path);
        if (!fi.Exists) return null;
        var fp = new Fingerprint { Size = fi.Length, Mtime = fi.LastWriteTimeUtc.Ticks };
        try {
            using (var s = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
                BHFI i; if (GetFileInformationByHandle(s.SafeFileHandle.DangerousGetHandle(), out i)) fp.FileId = i.Vol.ToString("X8") + ":" + i.IdxHi.ToString("X8") + i.IdxLo.ToString("X8");
            }
        } catch { }
        return fp;
    }
    public bool SameFile(Fingerprint o) { return o != null && o.Size == Size && o.Mtime == Mtime && o.FileId == FileId && FileId != null; }
}

// release versions (docs\launcher_design.md section 34): <major>.<minor>.<patch>[-<label><n>] with label alpha, beta or
// rc; 1.0.0-beta3 < 1.0.0-beta10 < 1.0.0-rc1 < 1.0.0 < 1.0.1. Anything else (the tests' payloads 1.0.0-test2,
// 1.0.0-uihost ...) is not compared: null, so no update is offered and nothing is refused because of it.
public static class Versions {
    static readonly System.Text.RegularExpressions.Regex Rx = new System.Text.RegularExpressions.Regex(
        @"^(\d{1,9})\.(\d{1,9})\.(\d{1,9})(?:-(alpha|beta|rc)(\d{1,9}))?$", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
    // -1 a older than b, 0 the same, 1 newer; null when either is not a release version
    public static int? Compare(string a, string b) {
        var x = Parse(a); var y = Parse(b);
        if (x == null || y == null) return null;
        for (int i = 0; i < x.Length; i++) if (x[i] != y[i]) return x[i] < y[i] ? -1 : 1;
        return 0;
    }
    // major, minor, patch, the label's rank (alpha 0, beta 1, rc 2, none = the release 3), the label's number
    static int[] Parse(string v) {
        var m = v == null ? null : Rx.Match(v.Trim());
        if (m == null || !m.Success) return null;
        string label = m.Groups[4].Success ? m.Groups[4].Value.ToLowerInvariant() : null;
        int rank = label == null ? 3 : label == "alpha" ? 0 : label == "beta" ? 1 : 2;
        return new[] { int.Parse(m.Groups[1].Value), int.Parse(m.Groups[2].Value), int.Parse(m.Groups[3].Value), rank, label == null ? 0 : int.Parse(m.Groups[5].Value) };
    }
}

}

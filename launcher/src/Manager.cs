// Manager.cs - install / state check / repair / Play stock / uninstall (docs\launcher_design.md sections 6-7).
//
// State-based: every operation first classifies each managed depot file by its hash (Stock / Ours / OldOurs / Unknown
// / Missing) and then moves each file from its current state to the wanted one. Each step is a verified copy or an atomic
// rename, so an interrupted operation is finished by simply running it again (the next start does that). Nothing is
// changed while any file is Unknown or Missing, or while the game runs.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace ShExp {

public enum FState { Missing, Stock, Ours, OldOurs, Unknown }

public class FileStatus {
    public Managed M; public FState State; public FState Want; public string Sha;
    public override string ToString() { return M.Rel + ": " + State + (State != Want ? " (wanted " + Want + ")" : ""); }
}

public class Manager {
    public readonly string Game, NewSh, OldSh;
    // <game>\stonehearth_expanded; a beta 1 install keeps its old folder (OldSh, OldNames.cs) until Install or Uninstall
    // moves it (MoveOldLayout). Until then everything reads the old layout as it is.
    public string Sh { get; private set; }
    public bool OldLayout { get { return !string.Equals(Sh, NewSh, StringComparison.OrdinalIgnoreCase); } }
    // the installed payload is beta 1's (its hook files under the old folder name): only Install may go on from it
    public bool PayloadIsOld { get { return P != null && P.Files.Any(f => f.Kind == "add" && OldNames.NewRel(f.Target) != null); } }
    public bool UpdateNeeded { get { return J != null && (OldLayout || PayloadIsOld); } }
    // (versions as players see them: this build's by its display name, "Public Beta 1"; an older one as it is)
    public string UpdateNeededText { get { return J != null && J.Version != null
        ? L.F("mgr.update_needed_version", "{0} {1} is installed. Press Update to update it to {2} (your settings, saves and backups are kept).", Product.Name, Product.Display(J.Version), Product.Display(Product.Version))
        : L.F("mgr.update_needed", "{0} is installed. Press Update to update it to {1} (your settings, saves and backups are kept).", Product.Name, Product.Display(Product.Version)); } }
    public Journal J;
    public PayloadManifest P;
    public string PayloadDir;
    public Settings S;
    public Action<string> Progress = _ => { };

    public string JournalPath { get { return Path.Combine(Sh, "install.json"); } }
    public string Backup(Managed m) { return Path.Combine(Sh, "backup", m.Rel); }
    public string SmodOrig(Managed m) { return Path.Combine(Sh, "smods", "original", m.Mod + ".smod"); }
    public string SmodPatched(Managed m) { return Path.Combine(Sh, "smods", "patched", m.Mod + ".smod"); }
    public string Depot(Managed m) { return Path.Combine(Game, m.Rel); }
    public bool Installed { get { return J != null; } }

    public volatile bool Busy;                 // files are being changed: the window must not close now
    public bool JournalDamaged;                // install.json and its .bak both unreadable
    public bool PayloadMissing { get { return J != null && P == null; } }

    public Manager(string game) {
        Game = Fs.Full(game); NewSh = Path.Combine(Game, Product.ShDir); OldSh = Path.Combine(Game, OldNames.ShDir);
        Sh = !Directory.Exists(NewSh) && OldNames.HasInstall(OldSh) ? OldSh : NewSh;
        if (OldLayout) Log.W("beta 1 layout: " + OldSh + " (moved to " + NewSh + " by the next Install or Uninstall)");
        Fs.SetGameRoot(Game);   // L1: no write or delete under it goes through a link
        Reload();
    }
    // (re)read install.json and the installed payload from disk: the start state, and the state after a failed operation
    public void Reload() {
        J = null; JournalDamaged = false; P = null; PayloadDir = null;
        if (File.Exists(JournalPath) || File.Exists(JournalPath + ".bak")) {
            J = Json.ReadWithBackup<Journal>(JournalPath);
            JournalDamaged = J == null;
        }
        S = Settings.Load(Path.Combine(Sh, "launcher.ini"));
        SaveBackup.Chosen = S.BackupDir;   // the save backups' folder the player chose (empty = the default in Documents)
        string installedPayload = Path.Combine(Sh, "payload"), old = installedPayload + ".shexp_old";
        // an update interrupted between its two folder renames: the previous payload is still there
        if (!File.Exists(Path.Combine(installedPayload, "payload.json")) && File.Exists(Path.Combine(old, "payload.json")) && !Directory.Exists(installedPayload)) {
            try { Fs.Check(old); Directory.Move(old, installedPayload); Log.W("restored the previous payload folder"); } catch (Exception e) { Log.W("payload restore: " + e.Message); }
        }
        if (File.Exists(Path.Combine(installedPayload, "payload.json"))) {
            try { UsePayload(installedPayload, true); }
            catch (Exception e) { Log.W("installed payload unreadable: " + e.Message); P = null; PayloadDir = null; }
        }
    }
    // installed: the payload we installed earlier (beta 1's adds its hook under the old folder name)
    public void UsePayload(string dir, bool installed = false) {
        var p = PayloadManifest.Load(Fs.Full(dir));
        Validate(p, installed);
        PayloadDir = Fs.Full(dir); P = p;
    }
    // the save backups' folder (user 2026-11-23; Settings -> Saves… -> Change… / Default, --cli backup-dir): `dir`, or the
    // default for null / "". Checked first (SaveBackup.Refuse: a StopException with the reason); kept in launcher.ini.
    // Nothing is moved: the result says where the earlier backups stay.
    public class BackupDirChange { public string Before, Now, Effective; public int OldCount; public bool Same; }
    public BackupDirChange SetBackupDir(string dir) {
        if (!Installed) throw new StopException(L.F("mgr.install_first_setting", "Install first: this setting is kept in {0}.", Path.Combine(Sh, "launcher.ini")));
        string want = string.IsNullOrWhiteSpace(dir) ? "" : dir.Trim();
        if (want != "") {
            string why = SaveBackup.Refuse(want, Game);
            if (why != null) { Log.W("save backups folder: refused " + want + ": " + why); throw new StopException(why); }
            want = Fs.Full(want);
        }
        var c = new BackupDirChange { Before = SaveBackup.FolderFor(S.BackupDir), Now = SaveBackup.FolderFor(want) };
        c.Same = string.Equals(c.Before.TrimEnd('\\'), c.Now.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase);
        if (!c.Same) c.OldCount = SaveBackup.BackupsIn(c.Before).Count;   // (only listed: nothing there is moved or removed)
        S.BackupDir = want; S.Save(Path.Combine(Sh, "launcher.ini"));
        SaveBackup.Chosen = want;
        c.Effective = SaveBackup.Dir;   // a dev build with SHEXP_TEST_BACKUP_DIR: that folder still wins
        Log.W("save backups folder: " + (want == "" ? "the default, " : "chosen, ") + c.Now + (c.OldCount > 0 ? "; " + c.OldCount + " earlier backup(s) stay in " + c.Before : "") +
              (string.Equals(c.Effective, c.Now, StringComparison.OrdinalIgnoreCase) ? "" : "; dev build: SHEXP_TEST_BACKUP_DIR wins, backups go to " + c.Effective));
        return c;
    }
    // a payload may only add files under x64\stonehearth_expanded\ and replace the stock files this launcher manages
    static bool SafeRel(string r) {
        return !string.IsNullOrEmpty(r) && !Path.IsPathRooted(r) && r.IndexOf(':') < 0 && !r.Split('/', '\\').Any(s => s == ".." || s == "." || s.Length == 0);
    }
    static void Validate(PayloadManifest p, bool installed) {
        foreach (var f in p.Files) {
            if (!SafeRel(f.File) || !SafeRel(f.Target)) throw new StopException(L.F("payload.unsafe_path", "The payload lists an unsafe path: {0} -> {1}", f.File, f.Target));
            if (f.Kind == "add") {
                bool ok = f.Target.StartsWith(Product.HookDirRel + @"\", StringComparison.OrdinalIgnoreCase) ||
                          (installed && f.Target.StartsWith(OldNames.HookDirRel + @"\", StringComparison.OrdinalIgnoreCase));
                if (!ok) throw new StopException(L.F("payload.add_outside", "The payload adds a file outside {0}: {1}", Product.HookDirRel, f.Target));
            }
            else if (f.Kind == "replace") { if (Known.ByRel(f.Target)?.Kind != Kind.Replace) throw new StopException(L.F("payload.replace_unknown", "The payload replaces a file this launcher does not manage: {0}", f.Target)); }
            else if (f.Kind == "mod") { if (!f.Target.StartsWith(Product.AceModRel, StringComparison.OrdinalIgnoreCase) || f.Target.Length <= Product.AceModRel.Length) throw new StopException(L.F("payload.mod_outside", "The payload puts a mod file outside {0}: {1}", Product.AceModRel, f.Target)); }
            else throw new StopException(L.F("payload.unknown_kind", "The payload has an unknown file kind: {0}", f.Kind));
        }
        foreach (var s in p.Smods) {
            if (!Known.Files.Any(k => k.Kind == Kind.Smod && k.Mod == s.Mod)) throw new StopException(L.F("payload.unknown_archive", "The payload patches an unknown archive: {0}", s.Mod));
            foreach (var r in s.Replace) if (!SafeRel(r.Diff) || !r.Entry.StartsWith(s.Mod + "/")) throw new StopException(L.F("payload.unsafe_diff", "The payload has an unsafe diff entry: {0}", r.Entry));
            foreach (var a in s.Add) {
                if (!a.Entry.StartsWith(s.Mod + "/") || (a.File != null && !SafeRel(a.File))) throw new StopException(L.F("payload.unsafe_entry", "The payload has an unsafe new entry: {0}", a.Entry));
                if (a.Gen != null && (a.File != null || a.Entry.EndsWith("/") || a.Gen.Trim().Length == 0 || string.IsNullOrEmpty(a.Sha256) ||
                                      a.GenBase == null || a.GenBase.Count == 0 || a.GenBase.Any(kv => !kv.Key.StartsWith(s.Mod + "/") || string.IsNullOrEmpty(kv.Value))))
                    throw new StopException(L.F("payload.bad_gen", "The payload has a bad generated entry: {0}", a.Entry));
            }
        }
    }
    // temp files of an operation that was killed (verified copies, smod builds, the write test)
    void SweepTemps() {
        foreach (var (dir, deep) in new[] { (Path.Combine(Game, "x64"), false), (Path.Combine(Game, "mods"), false), (Path.Combine(Sh, "backup"), true),
                                            (Path.Combine(Sh, "smods"), true), (Path.Combine(Game, Product.HookDirRel), true), (Sh, false) }) {
            if (!Directory.Exists(dir)) continue;
            foreach (var pat in new[] { "*.shexp_new", "*.shexp_tmp" })
                foreach (var f in Fs.Files(dir, pat, deep)) { Fs.Delete(f); Log.W("removed the leftover " + f); }
        }
        Fs.Delete(Path.Combine(Game, ".shexp_write_test"));
    }
    // dev builds only: SHEXP_TEST_FAULT=<point> kills this process at that point (offline_test.ps1's interruption tests)
    static void Fault(string point) {
#if !SHEXP_RELEASE
        if (string.Equals(Environment.GetEnvironmentVariable("SHEXP_TEST_FAULT"), point, StringComparison.OrdinalIgnoreCase)) {
            Log.W("TEST FAULT: killed at " + point);
            Process.GetCurrentProcess().Kill();
            Thread.Sleep(Timeout.Infinite);
        }
#endif
    }
    void SaveJournal() { if (J != null) Json.Save(JournalPath, J); }
    static string PayloadMissingText { get { return L.T("mgr.payload_missing", "Stonehearth Expanded's own files (stonehearth_expanded\\payload) are missing or damaged. Start the downloaded StonehearthExpanded.exe and press Install to repair them, or use Settings → Uninstall."); } }

    // ---------------------------------------------------------------- checks
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool QueryFullProcessImageNameW(IntPtr h, int flags, StringBuilder name, ref int size);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    public static string ImagePath(int pid) {
        IntPtr h = OpenProcess(0x1000, false, pid);   // PROCESS_QUERY_LIMITED_INFORMATION
        if (h == IntPtr.Zero) return null;
        try { var sb = new StringBuilder(1024); int n = sb.Capacity; return QueryFullProcessImageNameW(h, 0, sb, ref n) ? sb.ToString() : null; }
        finally { CloseHandle(h); }
    }
    // the game running from this game folder: the original Stonehearth.exe or the lower-memory copy (a process whose path
    // cannot be read is treated as running)
    public bool GameRunning() {
#if !SHEXP_RELEASE
        // dev builds only: SHEXP_TEST_GAME_RUNNING=1 = a game counts as running (offline_test's Mods section: nothing is
        // written meanwhile). A stand-in process named Stonehearth would also stop other tools that look for the game
        if (Environment.GetEnvironmentVariable("SHEXP_TEST_GAME_RUNNING") == "1") return true;
#endif
        string root = Game + "\\";
        foreach (var name in Product.GameProcessNames)
            foreach (var p in Process.GetProcessesByName(name)) {
                string img = ImagePath(p.Id);
                if (img == null || img.StartsWith(root, StringComparison.OrdinalIgnoreCase)) return true;
            }
        return false;
    }
    public void EngineCheck() {
        string eng = Path.Combine(Game, Known.EngineRel);
        uint st, im;
        if (!File.Exists(eng) || !Pe.Header(eng, out st, out im)) throw new StopException(L.F("mgr.no_64bit", "This folder has no 64-bit Stonehearth ({0}).", eng));
        if (st != Known.EngineStamp || im != Known.EngineImage)
            throw new StopException(L.F("mgr.build_unsupported", "This Stonehearth build is not supported (engine stamp {0}). Stonehearth Expanded supports 1.1.0.949 (64-bit). Play without Expanded still works.", st.ToString("X8")));
    }
    // engine: only when our files go in (install / repair); going back to stock works on any build (an unknown build's
    // files classify as Unknown and stop the operation anyway, so old stock copies never go over a newer game)
    void Preconditions(bool engine) {
        CheckNotNewer();
        if (GameRunning()) throw new StopException(L.T("mgr.game_running", "Stonehearth is running. Close the game first."));
        if (engine) EngineCheck();
        // run as administrator ONLY for this (security review M2: an elevated launcher installs, repairs and uninstalls, never plays)
        if (!Fs.CanWrite(Game)) throw new StopException(L.F("mgr.not_writable", "The game folder is not writable: {0}. If Windows protects it, start the launcher once with \"Run " +
                                                        "as administrator\" for this step, then restart it normally to play.", Game));
    }

    // ---- versions (beta 3: updating an install of the same layout, docs\launcher_design.md section 34)
    // Install over an older install updates it in place (journaled; the stock backups, launcher.ini, features.user.ini and
    // the save backups stay). An install NEWER than this launcher (an older download started again) is left alone: this
    // launcher does not know its files or records, so it refuses every change and every start (CheckNotNewer); the
    // launcher that came with that install does them. A journal format newer than this launcher's counts as newer too.
    public const int JournalFormatKnown = 1;
    public bool NewerInstalled { get { return J != null && (J.Format > JournalFormatKnown || Versions.Compare(J.Version, Product.Version) > 0); } }
    public string NewerInstalledText {
        get {
            return L.F("mgr.newer_installed", "{0} {1} is installed, newer than this launcher ({2}), so this launcher changes " +
                   "nothing and starts nothing. Use the launcher that came with it (the desktop shortcut " +
                   "\"{0}\", or {3}), or download {0} {4} or newer.", Product.Name, J != null ? J.Version : "?", Product.Version, Path.Combine(Sh, "StonehearthExpanded.exe"), J != null ? J.Version : "");
        }
    }
    void CheckNotNewer() {
        if (!NewerInstalled) return;
        Log.W("refused: the installed " + J.Version + " (journal format " + J.Format + ") is newer than this launcher " + Product.Version);
        throw new StopException(NewerInstalledText);
    }
    // the window's UPDATE: the release payload next to this launcher is newer than the installed version (not while an
    // operation is pending: an interrupted update shows "The install was interrupted" and INSTALL finishes it)
    public bool UpdateOffered(string payloadVersion) {
        return J != null && J.Pending == null && P != null && !NewerInstalled && Versions.Compare(payloadVersion, J.Version) > 0;
    }

    // sha of a file inside the game folder, using the fingerprint cache unless forced
    public string ShaOf(string full, bool force = false) {
        if (!File.Exists(full)) return null;
        var fp = Fingerprint.Of(full);
        string key = Paths.Rel(Game, full);
        Fingerprint c;
        if (!force && J != null && J.Cache.TryGetValue(key, out c) && c.SameFile(fp) && c.Sha != null) return c.Sha;
        Progress(L.F("mgr.checking", "Checking {0}", key));
        fp.Sha = Hash.Sha256File(full);
        if (J != null) J.Cache[key] = fp;
        return fp.Sha;
    }
    void Forget(string full) { if (J != null) J.Cache.Remove(Paths.Rel(Game, full)); }

    public FState Want(Managed m, string mode) {
        if (mode != "expanded" || P == null) return FState.Stock;
        // pre-beta review item 1: Smart App Control enforcing blocks every unsigned file of ours, the edited exe AND the
        // replaced DLLs the game loads at start (it would die there). Everything stays stock and the game starts unmodded
        // (PrepareStart: StartUnmodded + Notice). Read at every call: Windows can switch evaluation to enforcing by itself
        if (SegHeap.SacEnforcing()) return FState.Stock;
        switch (m.Kind) {
            // x64\Stonehearth.exe stays stock ALWAYS (user 2026-11-23): the lower-memory edit lives in its own copy,
            // Product.ExeCopyRel (SyncExeCopy), which only PLAY starts. An install from an earlier build that edited the
            // exe in place gets the stock one back here.
            case Kind.Exe: return FState.Stock;
            case Kind.Replace: return P.ForTarget(m.Rel) != null ? FState.Ours : FState.Stock;
            default: return P.ForMod(m.Mod) != null ? FState.Ours : FState.Stock;
        }
    }
    FState Classify(Managed m, string sha) {
        if (sha == null) return FState.Missing;
        if (Hash.Eq(sha, m.StockSha)) return FState.Stock;
        var rec = J?.Files.FirstOrDefault(x => string.Equals(x.Rel, m.Rel, StringComparison.OrdinalIgnoreCase));
        if (rec != null && Hash.Eq(sha, rec.OursSha)) {
            // "ours" only while it still matches the current payload (an update makes the old one OldOurs)
            if (m.Kind == Kind.Replace && P != null && P.ForTarget(m.Rel) is PayloadFile pf && !Hash.Eq(pf.Sha256, sha)) return FState.OldOurs;
            if (m.Kind == Kind.Smod && P != null && rec.OursVersion != SpecId(m)) return FState.OldOurs;
            return FState.Ours;
        }
        if (rec != null && rec.KnownOurs.Any(x => Hash.Eq(x, sha))) return FState.OldOurs;
        // our payload file without a record (a kill before the journal save): ours only if its stock copy is safe
        if (m.Kind == Kind.Replace && P != null && P.ForTarget(m.Rel) is PayloadFile pf2 && Hash.Eq(pf2.Sha256, sha)
            && File.Exists(Backup(m)) && Hash.Eq(ShaOf(Backup(m)), m.StockSha)) return FState.Ours;
        return FState.Unknown;
    }
    public List<FileStatus> Status(string mode, bool force = false) {
        var r = new List<FileStatus>();
        foreach (var m in Known.Files) {
            string sha = ShaOf(Depot(m), force);
            r.Add(new FileStatus { M = m, Sha = sha, State = Classify(m, sha), Want = Want(m, mode) });
        }
        return r;
    }
    // can a Missing depot file be put back from our own copies (an operation interrupted between two renames)?
    bool Recoverable(FileStatus f) {
        if (J == null) return false;
        var m = f.M;
        if (m.Kind == Kind.Smod) {
            string orig = SmodOrig(m), pat = SmodPatched(m);
            bool origOk = File.Exists(orig) && Hash.Eq(ShaOf(orig), m.StockSha);
            return f.Want == FState.Stock ? origOk : origOk || (File.Exists(pat) && Hash.Eq(ShaOf(pat), Rec(m).OursSha));
        }
        string b = Backup(m);
        return File.Exists(b) && Hash.Eq(ShaOf(b), m.StockSha);
    }
    // Unknown files (and Missing ones we cannot put back) stop everything; the message tells the player what to do
    void ThrowIfBlocked(List<FileStatus> st) {
        var bad = st.Where(x => x.State == FState.Unknown || (x.State == FState.Missing && !Recoverable(x))).ToList();
        if (bad.Count == 0) return;
        throw new StopException(L.F("mgr.files_unknown", "These game files were changed by another tool or a game update: {0}. Run Steam's \"Verify integrity of game files\", then try again.",
            string.Join(", ", bad.Select(x => x.State == FState.Missing ? L.F("mgr.file_missing_mark", "{0} (missing)", x.M.Rel) : x.M.Rel))));
    }

    // ---------------------------------------------------------------- moving files
    // record a hash we just verified, so the next check does not read the file again
    void Remember(string full, string sha) {
        if (J == null) return;
        var fp = Fingerprint.Of(full); if (fp == null) return;
        fp.Sha = sha; J.Cache[Paths.Rel(Game, full)] = fp;
    }
    // atomic rename; the cached hash moves along (same volume: size, last write and file ID stay the same)
    void MoveKeep(string src, string dst, bool replace) {
        Fingerprint fp = null;
        if (J != null) J.Cache.TryGetValue(Paths.Rel(Game, src), out fp);
        Fs.Move(src, dst, replace);
        Forget(src); Forget(dst);
        if (fp != null && fp.SameFile(Fingerprint.Of(dst))) J.Cache[Paths.Rel(Game, dst)] = fp;
    }
    void CopyVerified(string src, string dst, string sha) {
        string tmp = dst + ".shexp_new";
        Fs.Copy(src, tmp);
        if (!Hash.Eq(Hash.Sha256File(tmp), sha)) { Fs.Delete(tmp); throw new StopException(L.F("mgr.copy_check_failed", "Copy check failed for {0} (disk or antivirus?).", dst)); }
        Fs.Move(tmp, dst, true);
        Forget(dst);
        Remember(dst, sha);
    }
    // a verified stock copy in the backup folder (small files); taken from the depot file, which must be stock now
    void EnsureBackup(Managed m, FState current) {
        string b = Backup(m);
        if (File.Exists(b) && Hash.Eq(ShaOf(b), m.StockSha)) return;
        if (current != FState.Stock) throw new StopException(L.F("mgr.no_stock_copy_repair", "No stock copy of {0} is left. Run Steam's \"Verify integrity of game files\", then Repair.", m.Rel));
        Progress(L.F("mgr.backing_up", "Backing up {0}", m.Rel));
        CopyVerified(Depot(m), b, m.StockSha);
    }
    FileRec Rec(Managed m) { return J.Rec(m.Rel); }
    // what a patched smod was built from: the payload's diff / add hashes for that mod (not only the version string,
    // so a rebuilt payload with the same version still rebuilds the smod)
    string SpecId(Managed m) {
        var s = P?.ForMod(m.Mod); if (s == null) return null;
        var sb = new StringBuilder(s.BaseSha256 ?? "");
        foreach (var r in s.Replace) sb.Append('|').Append(r.Entry).Append(':').Append(r.BaseSha256).Append(':').Append(r.ResultSha256);
        foreach (var a in s.Add) {
            sb.Append('|').Append(a.Entry).Append(':').Append(a.Gen ?? "").Append(':').Append(a.Sha256);
            if (a.GenBase != null) foreach (var kv in a.GenBase.OrderBy(x => x.Key, StringComparer.Ordinal)) sb.Append(':').Append(kv.Key).Append('=').Append(kv.Value);
        }
        return Hash.Sha256(Encoding.UTF8.GetBytes(sb.ToString()));
    }
    // recorded (and saved) BEFORE the file enters the depot: a kill right after the move still finds it as Ours
    void NoteOurs(Managed m, string sha) {
        var r = Rec(m); r.OursSha = sha; r.OursVersion = m.Kind == Kind.Smod ? SpecId(m) : P?.Version;
        if (!r.KnownOurs.Any(x => Hash.Eq(x, sha))) r.KnownOurs.Add(sha);
    }

    void ToOurs(FileStatus f) {
        var m = f.M;
        switch (m.Kind) {
            case Kind.Replace: {
                var pf = P.ForTarget(m.Rel);
                EnsureBackup(m, f.State);
                Progress(L.F("mgr.installing", "Installing {0}", m.Rel));
                NoteOurs(m, pf.Sha256); SaveJournal(); Fault("replace-noted:" + m.Rel);
                CopyVerified(Paths.Join(PayloadDir, pf.File), Depot(m), pf.Sha256);
                break;
            }
            case Kind.Exe: {
                // not reached since 2026-11-23 (Want is Stock for the exe; the lower-memory edit is SyncExeCopy's copy)
                EnsureBackup(m, f.State);
                Progress(L.T("mgr.making_exe_old", "Making the lower-memory Stonehearth.exe (from your own copy)"));
                string tmp = Depot(m) + ".shexp_new";
                SegHeap.Make(Backup(m), tmp);
                string sha = Hash.Sha256File(tmp);
                NoteOurs(m, sha); SaveJournal(); Fault("exe-noted");
                Fs.Move(tmp, Depot(m), true); Forget(Depot(m)); Remember(Depot(m), sha);
                break;
            }
            case Kind.Smod: {
                // build the patched copy first (the depot file stays in place meanwhile), then swap it in
                string orig = SmodOrig(m), pat = SmodPatched(m), dep = Depot(m);
                bool origOk = File.Exists(orig) && Hash.Eq(ShaOf(orig), m.StockSha);
                var rec = Rec(m);
                bool patOk = File.Exists(pat) && rec.OursSha != null && Hash.Eq(ShaOf(pat), rec.OursSha) && PatchedMatchesPayload(m, rec);
                string stockSrc = origOk ? orig : f.State == FState.Stock ? dep : null;
                if (stockSrc == null) throw new StopException(L.F("mgr.no_stock_copy_repair", "No stock copy of {0} is left. Run Steam's \"Verify integrity of game files\", then Repair.", m.Rel));
                if (!patOk) BuildSmod(m, stockSrc);
                Fault("smod-built:" + m.Mod);
                if (f.State == FState.Stock && !origOk) MoveKeep(dep, orig, true);  // keep the stock copy (then ms without a depot file)
                Fault("smod-between:" + m.Mod);
                MoveKeep(pat, dep, true);   // atomic; replaces a second stock copy (Steam Verify) or an old patched one
                break;
            }
        }
    }
    void ToStock(FileStatus f) {
        var m = f.M;
        if (m.Kind == Kind.Smod) {
            string orig = SmodOrig(m), pat = SmodPatched(m), dep = Depot(m);
            if (!(File.Exists(orig) && Hash.Eq(ShaOf(orig), m.StockSha)))
                throw new StopException(L.F("mgr.no_stock_copy", "No stock copy of {0} is left. Run Steam's \"Verify integrity of game files\".", m.Rel));
            if (f.State == FState.Ours) MoveKeep(dep, pat, true);                    // kept for the next Play
            else if (f.State != FState.Missing) { Fs.Delete(dep); Forget(dep); }
            Fault("stock-between:" + m.Mod);
            MoveKeep(orig, dep, false);
        } else {
            string b = Backup(m);
            if (!(File.Exists(b) && Hash.Eq(ShaOf(b), m.StockSha)))
                throw new StopException(L.F("mgr.no_stock_copy", "No stock copy of {0} is left. Run Steam's \"Verify integrity of game files\".", m.Rel));
            Progress(L.F("mgr.restoring", "Restoring {0}", m.Rel));
            CopyVerified(b, Depot(m), m.StockSha);
        }
    }

    // ---- patched smods: diffs from the payload applied to the player's own stock entries
    bool PatchedMatchesPayload(Managed m, FileRec rec) { return rec.OursVersion != null && rec.OursVersion == SpecId(m); }
    // patched copy of the stock archive `orig` (the stock copy or the stock depot file) into stonehearth_expanded\smods\patched
    void BuildSmod(Managed m, string orig) {
        var spec = P.ForMod(m.Mod);
        string pat = SmodPatched(m), tmp = pat + ".shexp_tmp";
        Progress(L.F("mgr.patching_smod", "Patching {0}.smod (from your own copy)", m.Mod));
        try { BuildSmodTo(m, spec, orig, pat, tmp); }
        catch { try { Fs.Delete(tmp); } catch { } throw; }
    }
    void BuildSmodTo(Managed m, SmodSpec spec, string orig, string pat, string tmp) {
        var repl = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
        var add = new List<KeyValuePair<string, byte[]>>();
        using (var z = System.IO.Compression.ZipFile.OpenRead(orig)) {
            foreach (var r in spec.Replace) {
                byte[] baseB = SmodPatcher.ReadEntry(z, r.Entry);
                if (!Hash.Eq(Hash.Sha256(baseB), r.BaseSha256)) throw new StopException(L.F("mgr.smod_not_stock", "{0}.smod: {1} is not the expected stock version.", m.Mod, r.Entry));
                byte[] res = LineDiff.Apply(baseB, File.ReadAllBytes(Paths.Join(PayloadDir, r.Diff)));
                if (!Hash.Eq(Hash.Sha256(res), r.ResultSha256)) throw new StopException(L.F("mgr.smod_patch_failed", "{0}.smod: patch result check failed for {1}", m.Mod, r.Entry));
                repl[r.Entry] = res;
            }
            foreach (var a in spec.Add) {
                byte[] bytes;
                if (a.Gen != null) {
                    // made from the player's own (hash-checked) stock archive, as smod_patch.ps1 does at bake time.
                    // before: every stock entry it reads must be the one the payload was made from; after: the result's hash
                    Func<string, byte[]> read = n => {
                        byte[] b = SmodPatcher.ReadEntry(z, n); string want;
                        if (!a.GenBase.TryGetValue(n, out want)) throw new StopException(L.F("mgr.gen_unlisted", "{0}.smod: {1} reads {2}, which the payload does not list.", m.Mod, a.Entry, n));
                        if (!Hash.Eq(Hash.Sha256(b), want)) throw new StopException(L.F("mgr.gen_not_stock", "{0}.smod: {1} differs from stock (needed for {2}).", m.Mod, n, a.Entry));
                        return b;
                    };
                    try { bytes = SmodGen.Make(a.Gen, read); }
                    catch (StopException) { throw; }
                    catch (Exception e) { throw new StopException(L.F("mgr.gen_failed", "{0}.smod: could not generate {1} ({2}).", m.Mod, a.Entry, e.Message)); }
                    if (!Hash.Eq(Hash.Sha256(bytes), a.Sha256)) throw new StopException(L.F("mgr.gen_differs", "{0}.smod: generated {1} differs from the expected result.", m.Mod, a.Entry));
                } else {
                    bytes = a.File == null ? new byte[0] : File.ReadAllBytes(Paths.Join(PayloadDir, a.File));
                    // review item 8: a rebuild (after a Steam Verify) reads the payload without VerifyAll; a damaged or
                    // antivirus-cleaned file must never be baked in and recorded as ours
                    if (a.File != null && !Hash.Eq(Hash.Sha256(bytes), a.Sha256))
                        throw new StopException(L.F("mgr.payload_file_damaged", "Stonehearth Expanded's file {0} is damaged. Start the downloaded StonehearthExpanded.exe and press Install to repair it.", a.File));
                }
                add.Add(new KeyValuePair<string, byte[]>(a.Entry, bytes));
            }
        }
        Fs.CreateDir(Path.GetDirectoryName(pat));
        SmodPatcher.Patch(orig, tmp, repl, add);
        Progress(L.F("mgr.checking_smod", "Checking the patched {0}.smod", m.Mod));
        SmodPatcher.Verify(orig, tmp, repl, add);
        string sha = Hash.Sha256File(tmp);
        NoteOurs(m, sha); SaveJournal();                  // before it can reach the depot
        Fs.Move(tmp, pat, true); Forget(pat); Remember(pat, sha);
        Log.W("built " + pat + " sha256 " + sha);
    }

    // ---- payload "add" files (x64\stonehearth_expanded\...)
    // returns how many files were (re)copied
    int SyncAdded(bool force) {
        var want = P.Files.Where(f => f.Kind == "add").ToList();
        int copied = 0;
        foreach (var f in want) {
            string dst = Paths.Join(Game, f.Target);
            if (File.Exists(dst) && Hash.Eq(ShaOf(dst, force), f.Sha256)) continue;
            Progress(L.F("mgr.installing", "Installing {0}", f.Target));
            CopyVerified(Paths.Join(PayloadDir, f.File), dst, f.Sha256);
            copied++;
        }
        foreach (var old in J.Added.Where(x => !x.StartsWith(Product.AceModRel, StringComparison.OrdinalIgnoreCase)).ToList())
            if (!want.Any(f => string.Equals(f.Target, old, StringComparison.OrdinalIgnoreCase))) {
                if (AddedOk(old)) { string p = Paths.Join(Game, old); Fs.Delete(p); Forget(p); Log.W("removed old file " + old); }
                else Log.W("skipped a bad install.json entry: " + old);
                J.Added.Remove(old);
            }
        foreach (var f in want) if (!J.Added.Contains(f.Target, StringComparer.OrdinalIgnoreCase)) J.Added.Add(f.Target);
        return copied;
    }
    // ---- the ACE fixes mod (payload kind "mod", mods\stonehearth_expanded_ace\): present in Expanded mode only, so
    // Play without Expanded (and an unmodded start under Smart App Control) really is the game without Expanded; a folder of that name
    // that is not ours is moved aside first and put back by the uninstall. Returns the files copied or removed.
    string AceModDir { get { return Path.Combine(Game, Product.AceModRel.TrimEnd('\\')); } }
    string ForeignAceDir { get { return Path.Combine(Sh, "backup", "foreign_stonehearth_expanded_ace"); } }
    int SyncMod(bool want) {
        if (J == null) return 0;
        var files = P == null ? new List<PayloadFile>() : P.Files.Where(f => f.Kind == "mod").ToList();
        int n = 0;
        if (want && files.Count > 0) {
            bool ours = J.Added.Any(x => x.StartsWith(Product.AceModRel, StringComparison.OrdinalIgnoreCase));
            if (Directory.Exists(AceModDir) && !ours && !J.ForeignAceParked) {
                if (Directory.Exists(ForeignAceDir)) throw new StopException(L.F("mgr.ace_folder_in_way", "Another folder {0} is in the way, and an earlier one is still kept in {1}. Move one of them away, then try again.", Product.AceModRel, ForeignAceDir));
                Fs.CreateDir(Path.GetDirectoryName(ForeignAceDir));
                Fs.MoveDir(AceModDir, ForeignAceDir);
                J.ForeignAceParked = true; SaveJournal();
                Log.W("moved the existing " + Product.AceModRel + " (not ours) to " + ForeignAceDir + "; the uninstall puts it back");
            }
            foreach (var f in files) {
                string dst = Paths.Join(Game, f.Target);
                if (!J.Added.Contains(f.Target, StringComparer.OrdinalIgnoreCase)) { J.Added.Add(f.Target); SaveJournal(); }   // recorded before it lands
                if (File.Exists(dst) && Hash.Eq(ShaOf(dst), f.Sha256)) continue;
                Progress(L.F("mgr.installing", "Installing {0}", f.Target));
                CopyVerified(Paths.Join(PayloadDir, f.File), dst, f.Sha256);
                n++;
            }
        }
        foreach (var rel in J.Added.Where(x => x.StartsWith(Product.AceModRel, StringComparison.OrdinalIgnoreCase)).ToList()) {
            if (want && files.Any(f => string.Equals(f.Target, rel, StringComparison.OrdinalIgnoreCase))) continue;
            if (AddedOk(rel)) { string p = Paths.Join(Game, rel); if (File.Exists(p)) { Fs.Delete(p); n++; } Forget(p); }
            J.Added.Remove(rel);
        }
        // only empty folders go (a foreign folder is never in AceModDir while parked; ours are deleted above)
        if ((!want || files.Count == 0) && Directory.Exists(AceModDir) && !Fs.IsLink(AceModDir)) Fs.DeleteEmptyDirs(AceModDir);
        SaveJournal();
        if (n > 0) Log.W("ACE fixes mod: " + (want ? "in place" : "removed") + " (" + n + " file(s))");
        return n;
    }
    // ---- ACE (Stonehearth ACE, the mod stonehearth_ace). The ACE fixes mod declares it as a dependency and only makes
    // sense with it, so Reconcile keeps mods\stonehearth_expanded_ace only while ACE is installed AND enabled (at install
    // and at every start: Steam's Play with the launch option comes through PrepareStart too). Installed: a
    // stonehearth_ace folder (with manifest.json) or stonehearth_ace.smod in mods\ (local) or in a Workshop item folder of
    // the game (steamapps\workshop\content\253250\<id>\ in any Steam library: the game finds its subscribed items through
    // Steam wherever its own folder is). Enabled: not switched off in user_settings.json (mods -> <source> ->
    // stonehearth_ace -> enabled: false), as EnvSummary.Mods reads it; no entry counts as on. The source is the game's
    // own name for where a mod came from (stonehearth\data\constants.json mods.mod_type_string, the key its Mods screen
    // writes): "directory" (a mods\ folder), "zip" (a mods\ .smod), "steam_workshop" (a Workshop item). (Until 1.0 this
    // read "local", a key the game never writes: a local ACE switched off counted as on.) Read only here; the launcher's
    // ACE switch (Settings -> Mods, WorkshopMods.cs) writes the same keys, for every source in Sources.
    public class AceInfo {
        public bool Installed, Enabled; public string Where = "", Note;
        public List<string> Sources = new List<string>();   // every installed copy's source key, in the order found
        public bool Active { get { return Installed && Enabled; } }
        public string Text { get { return Active ? null : !Installed ? L.T("mgr.ace_not_found", "ACE not found: the ACE fixes are off") : L.T("mgr.ace_off", "ACE is switched off in the game's Mods: the ACE fixes are off"); } }
    }
    public AceInfo LastAce;   // what the last Reconcile("expanded") found (the window's status line)
    static bool HasAce(string dir) { return File.Exists(Path.Combine(dir, "stonehearth_ace.smod")) || File.Exists(Path.Combine(dir, "stonehearth_ace", "manifest.json")); }
    // also the bug report's mod list (EnvSummary.Mods), so both read the same folders
    internal static List<string> WorkshopDirs(string game) {
        var r = new List<string>();
#if !SHEXP_RELEASE
        // dev builds only: SHEXP_TEST_WORKSHOP_DIR = a fixture Workshop content folder (offline_test / gui_test), instead of
        // Steam's libraries; empty = none
        string t = Environment.GetEnvironmentVariable("SHEXP_TEST_WORKSHOP_DIR");
        if (t != null) { if (t.Length > 0) r.Add(t); return r; }
#endif
        var libs = new List<string>();
        int i = game.IndexOf(@"\steamapps\", StringComparison.OrdinalIgnoreCase);
        if (i > 0) libs.Add(game.Substring(0, i));
        try { libs.AddRange(Steam.Libraries(SteamConfig.SteamDir())); } catch (Exception e) { Log.W("ACE check: Steam's libraries unreadable: " + e.Message); }
        foreach (var lib in libs.Distinct(StringComparer.OrdinalIgnoreCase)) r.Add(Path.Combine(lib, "steamapps", "workshop", "content", Product.AppId.ToString()));
        return r;
    }
    public AceInfo Ace() {
        var a = new AceInfo(); var srcs = a.Sources; var where = new List<string>();
        string localMods = Path.Combine(Game, "mods");
        if (File.Exists(Path.Combine(localMods, "stonehearth_ace", "manifest.json"))) { srcs.Add("directory"); where.Add(@"mods\stonehearth_ace"); }
        if (File.Exists(Path.Combine(localMods, "stonehearth_ace.smod"))) { srcs.Add("zip"); where.Add(@"mods\stonehearth_ace.smod"); }
        foreach (var ws in WorkshopDirs(Game)) {
            try {
                if (!Directory.Exists(ws)) continue;
                foreach (var d in Directory.GetDirectories(ws))
                    if (HasAce(d)) { if (!srcs.Contains("steam_workshop")) srcs.Add("steam_workshop"); where.Add("Workshop item " + Path.GetFileName(d)); }
            } catch (Exception e) { a.Note = "a Workshop folder is unreadable (" + e.Message + ")"; }
        }
        a.Installed = srcs.Count > 0; a.Where = string.Join(", ", where);
        if (!a.Installed) return a;
        Dictionary<string, object> mods = null;
        string us = Path.Combine(Game, "user_settings.json");
        try {
            if (File.Exists(us)) {
                var j = new System.Web.Script.Serialization.JavaScriptSerializer { MaxJsonLength = int.MaxValue }.DeserializeObject(File.ReadAllText(us)) as Dictionary<string, object>;
                mods = j != null && j.ContainsKey("mods") ? j["mods"] as Dictionary<string, object> : null;
            }
        } catch (Exception e) { a.Note = "user_settings.json unreadable (" + e.Message + "): ACE counted as on"; }
        a.Enabled = srcs.Any(src => {
            var list = mods != null && mods.ContainsKey(src) ? mods[src] as Dictionary<string, object> : null;
            var o = list != null && list.ContainsKey("stonehearth_ace") ? list["stonehearth_ace"] as Dictionary<string, object> : null;
            return o == null || !o.ContainsKey("enabled") || !(o["enabled"] is bool) || (bool)o["enabled"];
        });
        return a;
    }

    // the uninstall: a moved-aside foreign folder goes back where it was
    void RestoreForeignAce() {
        if (J == null || !J.ForeignAceParked) return;
        if (Directory.Exists(ForeignAceDir)) {
            if (Directory.Exists(AceModDir)) Fs.DeleteEmptyDirs(AceModDir);
            if (Directory.Exists(AceModDir)) throw new StopException(L.F("mgr.ace_restore_blocked", "Cannot put the earlier {0} back: the folder is not empty. It is kept in {1}.", Product.AceModRel, ForeignAceDir));
            Fs.MoveDir(ForeignAceDir, AceModDir);
            Log.W("put the earlier " + Product.AceModRel + " back");
        }
        J.ForeignAceParked = false;
    }
    // are all added files present (fingerprint check only)?
    public List<string> MissingAdded() {
        var r = new List<string>();
        if (P == null) return r;
        foreach (var f in P.Files.Where(x => x.Kind == "add")) {
            string dst = Paths.Join(Game, f.Target);
            if (!File.Exists(dst) || !Hash.Eq(ShaOf(dst), f.Sha256)) r.Add(f.Target);
        }
        return r;
    }

    // ---------------------------------------------------------------- operations
    // bring every managed file to the mode's wanted state; returns (files changed, of which stock files that had to
    // become ours again: what a Steam Verify does)
    public (int changed, int reverted) Reconcile(string mode) {
        var st = Status(mode);
        ThrowIfBlocked(st);
        var todo = st.Where(x => x.State != x.Want).ToList();
        int reverted = todo.Count(x => mode == "expanded" && x.State == FState.Stock && x.Want == FState.Ours && !J.SacStock && !(x.M.Kind == Kind.Exe && J.ExeStock));
        foreach (var f in todo) {
            Log.W("reconcile " + f);
            if (f.Want == FState.Ours) ToOurs(f); else ToStock(f);
            SaveJournal();
        }
        foreach (var f in Status(mode)) if (f.State != f.Want) throw new StopException(L.F("mgr.reconcile_failed", "Could not bring {0} to the wanted state ({1}).", f.M.Rel, f.State));
        if (mode == "expanded") { J.ExeStock = st.Any(x => x.M.Kind == Kind.Exe && x.Want == FState.Stock); J.SacStock = P != null && SegHeap.SacEnforcing(); }
        // the ACE fixes mod: Expanded mode only, and only while ACE is installed and enabled (user 2026-11-23: "it should
        // auto disable the ace fixes mod"; its manifest names stonehearth_ace as a dependency)
        LastAce = mode == "expanded" ? Ace() : null;
        if (LastAce != null) Log.W("ACE: " + (LastAce.Active ? "on (" + LastAce.Where + "): the ACE fixes are on" : LastAce.Text + (LastAce.Where.Length > 0 ? " (" + LastAce.Where + ")" : "")) + (LastAce.Note != null ? "; " + LastAce.Note : ""));
        SyncMod(mode == "expanded" && P != null && !SegHeap.SacEnforcing() && LastAce.Active);
        if (mode == "expanded") SyncExeCopy();   // the lower-memory copy PLAY starts (made or remade if missing / changed)
        J.Mode = mode;
        SaveJournal();
        return (todo.Count, reverted);
    }

    // ---- the lower-memory copy, x64\Stonehearth_Expanded.exe (Product.ExeCopyRel; user 2026-11-23). x64\Stonehearth.exe
    // stays byte for byte stock, so Steam's Play button and Play without Expanded run the untouched original; PLAY starts
    // this copy (the segment heap in its manifest) with the hook. Steam's Verify never touches it (not a depot file).
    public string ExeCopyPath { get { return Path.Combine(Game, Product.ExeCopyRel); } }
    // PLAY starts the copy when the segment heap is wanted (Lower memory use On / Auto and available) and Smart App
    // Control does not enforce (it would block the unsigned copy); else the original, with the hook
    public bool UseExeCopy() { string note; return P != null && !SegHeap.SacEnforcing() && S.SegmentHeapWanted(out note); }
    // there, and the copy we made (its hash recorded in install.json)
    public bool ExeCopyOk() { return J != null && J.ExeCopySha != null && File.Exists(ExeCopyPath) && Hash.Eq(ShaOf(ExeCopyPath), J.ExeCopySha); }
    // what a copy made now has: 1 = the segment heap manifest (beta 1), 2 = and our icon (user, beta 2). A copy from an
    // older format is made again at the next start (an update from beta 1 gets the icon without a Repair).
    public const int ExeCopyFormatNow = 2;
    void SyncExeCopy() {
        if (!UseExeCopy() || (ExeCopyOk() && J.ExeCopyFormat >= ExeCopyFormatNow)) return;   // not wanted: an existing copy stays unused (the uninstall removes it)
        var m = Known.Files.First(x => x.Kind == Kind.Exe);
        string src = Hash.Eq(ShaOf(Depot(m)), m.StockSha) ? Depot(m) : null;
        if (src == null) { string b = Backup(m); if (File.Exists(b) && Hash.Eq(ShaOf(b), m.StockSha)) src = b; }
        if (src == null) throw new StopException(L.T("mgr.no_stock_exe", "No stock copy of x64\\Stonehearth.exe is left to make the lower-memory copy from. Run Steam's \"Verify integrity of game files\", then Repair."));
        Progress(L.F("mgr.making_exe", "Making the lower-memory {0} (from your own Stonehearth.exe)", Product.ExeCopyName));
        string copy = ExeCopyPath, tmp = copy + ".shexp_new";
        SegHeap.Make(src, tmp);
        // our icon (ExeIcon: the copy's GLFW_ICON group, which the game window uses), edited on a second temp file so a
        // failed edit leaves the working lower-memory copy as it was: the game then shows the stock icon, nothing else
        string iconTmp = tmp + ".icon"; bool icon = false;
        try { Fs.Copy(tmp, iconTmp); ExeIcon.Apply(iconTmp); Fs.Move(iconTmp, tmp, true); icon = true; }
        catch (Exception e) { Log.W("exe copy: our icon not applied (" + e.Message + "): the copy keeps the stock icon"); try { Fs.Delete(iconTmp); } catch { } }
        string sha = Hash.Sha256File(tmp);
        J.ExeCopySha = sha; if (!J.ExeCopyKnown.Any(x => Hash.Eq(x, sha))) J.ExeCopyKnown.Add(sha);
        J.ExeCopyFormat = ExeCopyFormatNow;   // (also when the icon failed: not tried again at every start; Repair tries again)
        SaveJournal(); Fault("exe-copy-noted");
        Fs.Move(tmp, copy, true); Forget(copy); Remember(copy, sha);
        Log.W("made " + Product.ExeCopyRel + " (sha256 " + sha.Substring(0, 12) + ") from " + Paths.Rel(Game, src) + (icon ? ", with Stonehearth Expanded's icon" : ""));
    }

    // fresh install, reinstall or update from payloadDir (the release folder next to the launcher)
    public void Install(string payloadDir, string launcherDir) {
        Busy = true;
        // any failure: back to what is on disk (no half-made journal in memory; the window then offers Install again)
        try { InstallInner(payloadDir, launcherDir); }
        catch { Reload(); throw; }
        finally { Busy = false; }
    }
    void InstallInner(string payloadDir, string launcherDir) {
        Preconditions(true);
        CheckOldLayoutMove();
        // an install that beta 1 made (old folders, or its payload / install.json naming the old hook folder)
        bool fromBeta1 = OldLayout || PayloadIsOld || (J != null && (J.Added.Any(x => OldNames.NewRel(x) != null) || Directory.Exists(Path.Combine(Game, OldNames.HookDirRel)) ||
                                                                     J.Cache.Keys.Any(x => OldNames.NewRel(x) != null) || OldLaunchOption()));
        SweepTemps();
        UsePayload(payloadDir);   // also validates every path in it
        Progress(L.T("mgr.checking_payload", "Checking the payload"));
        P.VerifyAll(PayloadDir, Progress);
        bool fresh = J == null;
        // an older payload over a newer install (a downgrade) is refused before anything changes; the same version
        // reinstalls, a newer one updates in place (section 34)
        if (!fresh && Versions.Compare(P.Version, J.Version) < 0) {
            Log.W("install refused: payload " + P.Version + " is older than the installed " + J.Version);
            throw new StopException(L.F("mgr.downgrade", "This release ({0} {1}) is older than the installed {2}. Nothing was changed. " +
                                    "Use the launcher that came with {2} (the desktop shortcut), or Settings → Uninstall there first.", Product.Name, P.Version, J.Version));
        }
        // an update to another version (not a reinstall / Repair of the same one): the old bug report zips go at the end
        string updatedFrom = !fresh && J.Version != null && Versions.Compare(P.Version, J.Version) != 0 ? J.Version : null;
        if (fresh) J = new Journal { InstalledAt = DateTime.Now.ToString("s") };   // not saved until the checks pass
        var st0 = Status("expanded", force: fresh);
        try { ThrowIfBlocked(st0); } catch { if (fresh) J = null; throw; }
        if (fresh) { Progress(L.T("mgr.snapshot", "Recording the game folder before install")); WriteSnapshot(); }
        J.Pending = "install"; SaveJournal();
        MoveOldLayout();       // beta 1's folders get their new names (after every check, with the install marked pending)
        if (fromBeta1) FixOldReferences(true);
        try { OldNames.MigrateSettings(Game, Path.Combine(Sh, "backup", "user_settings.before_rename.json")); }
        catch (Exception e) { Log.W("user_settings.json: the beta 1 keys were not renamed: " + e.Message); }
        // the payload and the launcher move into <game>\stonehearth_expanded (so the downloaded folder can be deleted)
        string dstPayload = Path.Combine(Sh, "payload");
        if (!string.Equals(Fs.Full(PayloadDir), Fs.Full(dstPayload), StringComparison.OrdinalIgnoreCase)) {
            Progress(L.T("mgr.copying_payload", "Copying the payload"));
            string stage = dstPayload + ".shexp_new", old = dstPayload + ".shexp_old";
            Fs.DeleteTree(stage); Fs.DeleteTree(old);
            CopyPayload(PayloadDir, stage);
            // swap by renames; the previous payload stays until the new one is in place (the constructor puts it
            // back if we die between the two renames)
            Fs.Check(stage); Fs.Check(dstPayload); Fs.Check(old);
            if (Directory.Exists(dstPayload)) Fs.MoveDir(dstPayload, old);   // with retries (review item 5)
            try { Fs.MoveDir(stage, dstPayload); }
            catch { if (Directory.Exists(old) && !Directory.Exists(dstPayload)) Fs.MoveDir(old, dstPayload); throw; }
            Fs.DeleteTree(old);
            UsePayload(dstPayload);
            Fault("install-payload");
        }
        if (launcherDir != null && !string.Equals(Fs.Full(launcherDir), Sh, StringComparison.OrdinalIgnoreCase))
            foreach (var n in LauncherFiles) {
                string s = Path.Combine(launcherDir, n);
                if (File.Exists(s)) { Progress(L.F("mgr.installing", "Installing {0}", n)); Fs.Copy(s, Path.Combine(Sh, n)); }
            }
        RemoveOldLauncherFiles();
        SyncAdded(false);
        if (fromBeta1) {
            RemoveOldHookDir();                     // beta 1's x64 hook folder: its payload files went in SyncAdded, the rest here
            RemoveCache(OldNames.CacheDir, null);   // beta 1's mod hash cache (the hook rebuilds it under its new name)
        }
        Reconcile("expanded");   // patched smods built from other diffs classify as OldOurs (SpecId) and are rebuilt
        J.Version = P.Version;
        J.Pending = null;
        if (!File.Exists(Path.Combine(Sh, "launcher.ini"))) S.Save(Path.Combine(Sh, "launcher.ini"));
        SaveJournal();
        // user 2026-12-08: bug report zips "auto delete them when the next version is released": an update removes every
        // one in stonehearth_expanded\bug_reports (only our zip names; a failure is logged, never fails the install)
        if (updatedFrom != null)
            try { BugReport.PruneReports(Path.Combine(Sh, BugReport.ReportsDirName), 0); }
            catch (Exception e) { Log.W("bug report zips of " + updatedFrom + " not removed: " + e.Message); }
        InstallNotice = SegHeap.SacEnforcing() ? SacInstallText : null;
        Log.W("installed " + P.Version + (InstallNotice != null ? " (Smart App Control enforcing: files stay stock)" : ""));
    }
    public string InstallNotice;
    void CopyPayload(string src, string dst) {
        var all = P.Files.Select(f => f.File).Concat(P.Smods.SelectMany(s => s.Replace.Select(r => r.Diff).Concat(s.Add.Where(a => a.File != null).Select(a => a.File)))).Concat(new[] { "payload.json" });
        foreach (var rel in all) Fs.Copy(Paths.Join(src, rel), Paths.Join(dst, rel));
        // the licence texts travel with the binaries into stonehearth_expanded\payload
        foreach (var n in new[] { Product.NoticesFile, Product.LicenseFile, Product.CreditsFile })
            if (File.Exists(Path.Combine(src, n))) Fs.Copy(Path.Combine(src, n), Path.Combine(dst, n));
    }

    // full hash pass, then put everything back
    // launcherDir: the running launcher's folder; when that is the release folder (not stonehearth_expanded\), missing launcher files
    // (an antivirus quarantining one) are copied back from it
    public string Repair(string launcherDir = null) {
        Busy = true;
        try { return RepairInner(launcherDir); } finally { Busy = false; }
    }
    string RepairInner(string launcherDir) {
        Preconditions(true);
        if (J == null) throw new StopException(L.T("mgr.not_installed_here", "Stonehearth Expanded is not installed in this game folder."));
        if (P == null) throw new StopException(PayloadMissingText);
        if (J.Pending == "uninstall") throw new StopException(L.T("mgr.uninstall_interrupted", "The last uninstall was interrupted. Use Settings → Uninstall to finish it."));
        if (UpdateNeeded) throw new StopException(UpdateNeededText);   // beta 1's files: Install updates them (the rename)
        SweepTemps();
        J.Pending = "repair"; SaveJournal();
        J.Cache.Clear();
        P.VerifyAll(PayloadDir, Progress);
        int recopied = SyncAdded(true);
        // a lower-memory copy without our icon (its edit failed once) is made again by Repair
        if (J.ExeCopyFormat >= ExeCopyFormatNow && File.Exists(ExeCopyPath) && !ExeIcon.HasOurs(ExeCopyPath)) { J.ExeCopyFormat = 1; Log.W("repair: the lower-memory copy has no icon of ours: made again"); }
        var (changed, reverted) = Reconcile(J.Mode);
        changed += recopied;
        changed += RemoveOldLauncherFiles();
        // the launcher's own files in stonehearth_expanded\ (pre-beta review item 4: Repair said "Everything is in place." while a
        // quarantined shexp_start.exe kept Play from starting). Only MISSING ones are copied (from the release folder when
        // Repair runs from there): a different version stays, Install updates the launcher and the payload together
        var missing = new List<string>();
        bool fromRelease = launcherDir != null && !string.Equals(Fs.Full(launcherDir), Fs.Full(Sh), StringComparison.OrdinalIgnoreCase);
        foreach (var n in LauncherFiles) {
            string dst = Path.Combine(Sh, n);
            if (File.Exists(dst)) continue;
            string src = fromRelease ? Path.Combine(launcherDir, n) : null;
            if (src != null && File.Exists(src)) { Progress(L.F("mgr.installing", "Installing {0}", n)); Fs.Copy(src, dst); changed++; Log.W("repair: " + n + " was missing, copied from " + launcherDir); }
            else missing.Add(n);
        }
        if (J.Version == null) J.Version = P.Version;
        J.Pending = null; SaveJournal();
        string done = changed == 0 ? L.T("mgr.repair_nothing", "Everything is in place.") : L.N("mgr.repaired", "Repaired {0} file.", "Repaired {0} files.", changed);
        if (missing.Count == 0) return done;
        Log.W("repair: still missing " + string.Join(", ", missing));
        return (changed == 0 ? "" : done + " ") + L.F("mgr.repair_missing", "Missing: {0}. Windows Security or your antivirus may have removed it: restore it from its protection history, or start the downloaded StonehearthExpanded.exe and press Repair there.",
               string.Join(", ", missing.Select(x => "stonehearth_expanded\\" + x)));
    }

    // quick check before every start (fingerprints; hashes only what changed)
    public string PrepareStart(string mode) {
        Busy = true;
        try { return PrepareStartInner(mode); } finally { Busy = false; }
    }
    // set by PrepareStart when the player must read something, not just see it pass in the status line (the window
    // shows it as a message and does not auto-close); null otherwise
    public string Notice;
    // set by PrepareStart("expanded") when nothing of ours may run (Smart App Control enforcing): start without the hook
    public bool StartUnmodded;
    public static string SacBlockedText { get { return L.T("mgr.sac_blocked", "Windows Smart App Control is on (Windows can turn it on by itself). It blocks unsigned program " +
        "files like Stonehearth Expanded's, so the game files were set back to stock and the game starts " +
        "without Stonehearth Expanded this time. Expanded works again when Smart App Control is off or in " +
        "evaluation mode."); } }
    public static string SacInstallText { get { return L.T("mgr.sac_install", "Windows Smart App Control is on. It blocks unsigned program files like Stonehearth Expanded's, so the game files stay stock " +
        "and PLAY starts without Stonehearth Expanded while it is on."); } }
    string PrepareStartInner(string mode) {
        Notice = null; StartUnmodded = false;
        if (J == null) throw new StopException(L.T("mgr.not_installed_yet", "Stonehearth Expanded is not installed yet."));
        CheckNotNewer();   // (also Play without Expanded: switching the files to stock is a change)
        if (GameRunning()) throw new StopException(L.T("mgr.already_running", "Stonehearth is already running."));
        if (mode == "expanded") {
            EngineCheck();
            if (P == null) throw new StopException(PayloadMissingText);   // never "play Expanded" on a silently stock game
            if (J.Pending == "uninstall") throw new StopException(L.T("mgr.uninstall_interrupted_play", "The last uninstall was interrupted. Use Settings → Uninstall to finish it, or Play without Expanded."));
            if (J.Pending == "install") throw new StopException(L.T("mgr.install_interrupted_play", "The install was interrupted. Press Install to finish it (or Play without Expanded / Uninstall)."));
            if (UpdateNeeded) throw new StopException(UpdateNeededText);   // beta 1's files under the old names (the rename)
        }
        SweepTemps();
        string note = null;
        bool finish = J.Pending != null && J.Pending != "uninstall" && J.Pending != "install";   // those two finish only themselves
        if (finish) {
            Log.W("finishing interrupted " + J.Pending);
            note = J.Pending == "repair" ? L.T("mgr.finished_repair", "The last repair was interrupted; it was finished now.")
                 : L.F("mgr.finished_other", "The last {0} was interrupted; it was finished now.", J.Pending);
        }
        if (mode == "expanded" && MissingAdded().Count > 0) { SyncAdded(false); note = note ?? L.T("mgr.files_put_back", "Missing Stonehearth Expanded files were put back."); }
        bool modeSwitch = J.Mode != mode;                  // Play stock <-> Play: stock files are expected, not a Steam Verify
        // decision 5 + pre-beta review item 1: Windows may have switched Smart App Control from evaluation to enforcing
        // since the last start. Every managed file is then wanted stock (Want reads the state now), Reconcile copies the
        // hash-checked stock copies back, the game starts without the hook and the player is told why, at every start
        bool sacOn = mode == "expanded" && SegHeap.SacEnforcing();
        // Settings -> Mods (WorkshopMods.cs, section 39): the first-start Workshop requests and the changes still waiting go
        // into user_settings.json now, at the latest (the game is not running: checked above), before Reconcile reads ACE's
        // switch (the ACE fixes mod follows the ACE switch at this very start). It never stops the start: a refused write
        // is told (Notice) and tried again at the next start
        string modsNotice = null;
        // (true: ACE's first-start subscribe too: only a start writes it). Also before Play without Expanded (user
        // 2026-12-06): the ACE-only mods' guard must run there too (Combat Expansion breaks the game UI without ACE)
        if (mode == "expanded" || mode == "stock") WorkshopMods.BeforeStart(this, out modsNotice, true);
        var (changed, reverted) = Reconcile(mode);
        if (finish) { J.Pending = null; SaveJournal(); }
        Notice = modsNotice;
        if (sacOn) { StartUnmodded = true; Log.W("Smart App Control enforcing: every file stock (" + changed + " switched), the game starts unmodded"); Notice = SacBlockedText + (modsNotice != null ? "\n\n" + modsNotice : ""); return SacBlockedText; }
        // ACE not installed or switched off: the start says so (the ACE fixes mod is out of mods\ until ACE is back)
        string ace = mode == "expanded" && LastAce != null && !LastAce.Active ? LastAce.Text + "." : null;
        Func<string, string> withAce = s => s == null ? ace : ace == null ? s : s + " " + ace;
        if (reverted > 0 && !modeSwitch) return withAce(L.N("mgr.steam_restored", "Steam restored {0} stock file; Stonehearth Expanded was put back.", "Steam restored {0} stock files; Stonehearth Expanded was put back.", reverted));
        if (changed > 0) return withAce(mode == "stock" ? L.N("mgr.switched_stock", "Switched {0} file to stock.", "Switched {0} files to stock.", changed)
                                                        : L.N("mgr.switched_expanded", "Switched {0} file to Stonehearth Expanded.", "Switched {0} files to Stonehearth Expanded.", changed));
        return withAce(note);
    }

    // with the logs not kept the uninstall logs here; the window (on close, after its message) and --cli delete it, so a
    // clean uninstall leaves nothing of ours (coordinator 2026-11-22)
    public static string UninstallLogPath { get { return Path.Combine(Path.GetTempPath(), "StonehearthExpanded_uninstall.log"); } }
    public static void DeleteUninstallLog() {
        Log.SetFile(null);   // later lines stay in memory
        try { Fs.DeleteUserFile(UninstallLogPath); } catch { }
    }
    public class UninstallReport { public List<string> Lines = new List<string>(); public List<string> Leftovers = new List<string>(); public bool Ok = true; }

    // everything back to stock (hash-checked), our files removed; the launcher's own exe is removed by the caller
    public static readonly string[] LauncherFiles = { "StonehearthExpanded.exe", "StonehearthExpanded.exe.config" };
    // launcher files of earlier versions that are no longer used: removed by Install, Repair and Uninstall.
    // shexp_start.exe: the beta 1 / 2 starter that injected the hook (Defender removed it as
    // Behavior:Win32/DefenseEvasion.A!ml); since beta 3 the launcher starts the game itself and our Lua DLL loads the hook
    // (docs\distribution_architecture.md sections 1, 4)
    public static readonly string[] OldLauncherFiles = { "shexp_start.exe" };
    int RemoveOldLauncherFiles() {
        int removed = 0;
        foreach (var f in OldLauncherFiles) {
            string p = Path.Combine(Sh, f);
            if (!File.Exists(p)) continue;
            try { Fs.Delete(p); removed++; Log.W("removed stonehearth_expanded\\" + f + " (no longer used: the launcher starts the game itself since beta 3)"); }
            catch (Exception e) { Log.W("could not remove stonehearth_expanded\\" + f + ": " + e.Message); }
        }
        return removed;
    }
    // runningFromSh: this process is the installed launcher (it cannot delete itself; App schedules that)
    public UninstallReport Uninstall(bool keepLogs, bool runningFromSh) {
        Busy = true;
        try { return UninstallInner(keepLogs, runningFromSh); } finally { Busy = false; }
    }
    UninstallReport UninstallInner(bool keepLogs, bool runningFromSh) {
        var rep = new UninstallReport();
        Preconditions(false);
        SweepTemps();
        if (J == null) throw new StopException(L.T("mgr.not_installed_here", "Stonehearth Expanded is not installed in this game folder."));
        ThrowIfBlocked(Status("stock"));   // a refused uninstall must not leave the journal saying "uninstall" (review item 9)
        J.Pending = "uninstall"; SaveJournal();
        MoveOldLayout();        // beta 1's folders first get their new names, so the rest of the uninstall knows one layout
        FixOldReferences(false);
        Reconcile("stock");
        Progress(L.T("mgr.un_checking", "Checking every restored file"));
        foreach (var m in Known.Files) {
            string sha = Hash.Sha256File(Depot(m));
            bool ok = Hash.Eq(sha, m.StockSha);
            rep.Lines.Add((ok ? "stock    " : "DIFFERS  ") + m.Rel);
            if (!ok) rep.Ok = false;
        }
        if (!rep.Ok) throw new StopException(L.T("mgr.un_differs", "A restored file does not match the stock hash; nothing else was removed. Run Steam's \"Verify integrity of game files\"."));
        Progress(L.T("mgr.un_removing", "Removing Stonehearth Expanded files"));
        // the lower-memory copy: removed when it is one we made (a file of that name that is not ours is left and named)
        string exeCopy = ExeCopyPath;
        if (File.Exists(exeCopy)) {
            string cs = Hash.Sha256File(exeCopy);
            if (J.ExeCopyKnown.Any(x => Hash.Eq(x, cs))) { Fs.Delete(exeCopy); rep.Lines.Add(L.F("mgr.un_exe_copy", "removed {0} (the lower-memory game copy)", Product.ExeCopyRel)); }
            else rep.Lines.Add(L.F("mgr.un_exe_left", "left {0}: not a copy Stonehearth Expanded made", Product.ExeCopyRel));
        }
        foreach (var rel in J.Added) { if (AddedOk(rel)) Fs.Delete(Paths.Join(Game, rel)); else Log.W("skipped a bad install.json entry: " + rel); }
        // x64\stonehearth_expanded\ is entirely ours: besides the payload files it holds the player's switch changes (features.user.ini),
        // the kill switch (DISABLE) and what our components write there (ShUiHost's cef.log / shuihost.log: the first
        // dev-copy test left those behind). The whole folder goes; links inside are removed as links, never followed.
        // (beta 1's x64\shperf too, when it is still there: RemoveOldHookDir; OldNames.cs)   (old-name-ok)
        RemoveOldHookDir(rep);
        string ours = Path.Combine(Game, Product.HookDirRel);
        if (Directory.Exists(ours)) {
            var extra = Fs.Files(ours, "*", true);
            if (extra.Count > 0) rep.Lines.Add(L.N("mgr.un_extra", "removed {0} more file(s) our components wrote in {1} ({2})", "removed {0} more file(s) our components wrote in {1} ({2})", extra.Count,
                                                   Product.HookDirRel, string.Join(", ", extra.Take(4).Select(f => Path.GetFileName(f))) + (extra.Count > 4 ? ", ..." : "")));
            Fs.DeleteTree(ours);
        }
        // <game>\stonehearth_expanded_cache\mod_hashes.tsv is the hook's mod hash cache (mod_hash_cache=1, on by default; the hook's only
        // file outside x64\stonehearth_expanded and stonehearth_expanded\): ours unless the pre-install list has it. The folder goes when it is empty
        // and held nothing before. (The clean-install test 2026-11-22: it was left behind, and hidden from the report.)
        // Beta 1's cache folder (OldNames.CacheDir) the same way.
        RemoveCache(Product.CacheDir, rep);
        RemoveCache(OldNames.CacheDir, rep);
        RestoreForeignAce();   // before stonehearth_expanded\backup goes
        RemoveOldLauncherFiles();   // (an old starter is not a leftover)
        foreach (var d in new[] { "smods", "backup", "payload", "payload.shexp_new", "payload.shexp_old", "ui_cache", SelfUpdate.DirName }) Fs.DeleteTree(Path.Combine(Sh, d));   // (updates: Launcher 1.1's downloads)
        if (!keepLogs) Fs.DeleteTree(Path.Combine(Sh, "logs"));
        // the bug report zips (BugReport.ReportsDir): logs too, kept with them
        string reports = Path.Combine(Sh, BugReport.ReportsDirName);
        if (Directory.Exists(reports)) {
            if (!keepLogs) { Fs.DeleteTree(reports); rep.Lines.Add(L.T("mgr.un_reports", "removed stonehearth_expanded\\bug_reports (your bug report zips)")); }
            else rep.Lines.Add(L.T("mgr.un_reports_kept", "your bug report zips stay in stonehearth_expanded\\bug_reports"));
        }
        // the game's log of the launch before, kept by the launcher (GameStarter.KeepPreviousLog): ours, a log like the ones above
        string prevLog = Path.Combine(Game, GameStarter.PrevLogName);
        if (!keepLogs && File.Exists(prevLog)) {
            Fs.Delete(prevLog);
            rep.Lines.Add(L.T("mgr.un_prev_log", "removed stonehearth_prev.log (the game's log of the launch before, kept by the launcher)"));
        }
        rep.Leftovers = Leftovers();
        // + the bug report's run records (last_run.json by the launcher; session.json / names.txt by the game side)
        foreach (var n in new[] { "launcher.ini", "preinstall_paths.txt", "install.json.tmp", "install.json.bak", "install.json",
                                  LastRun.RecordFile, LastRun.SessionFile, LastRun.NamesFile, LastRun.SessionFile + ".tmp", LastRun.SessionFile + ".ftmp", LastRun.NamesFile + ".tmp" }) Fs.Delete(Path.Combine(Sh, n));
        J = null;
        if (!runningFromSh) foreach (var n in LauncherFiles) Fs.Delete(Path.Combine(Sh, n));
        if (!keepLogs) {
            Log.SetFile(UninstallLogPath);
            Fs.Delete(Path.Combine(Sh, "launcher.log"));
        }
        if (!runningFromSh) Fs.DeleteEmptyDirs(Sh);
        rep.Lines.Add(keepLogs ? L.T("mgr.un_removed_keep_logs", "removed x64\\stonehearth_expanded, stonehearth_expanded\\smods, stonehearth_expanded\\backup, stonehearth_expanded\\payload (logs kept in stonehearth_expanded\\logs)")
                               : L.T("mgr.un_removed", "removed x64\\stonehearth_expanded, stonehearth_expanded\\smods, stonehearth_expanded\\backup, stonehearth_expanded\\payload, stonehearth_expanded\\logs"));
        var saveBackups = SaveBackup.Backups();   // outside the game folder: never removed here (docs\launcher_design.md section 19)
        if (saveBackups.Count > 0) rep.Lines.Add(L.N("mgr.un_backups", "your save backups stay in {1} ({0} zip file(s); the uninstall never removes them)",
                                                     "your save backups stay in {1} ({0} zip file(s); the uninstall never removes them)", saveBackups.Count, SaveBackup.Dir));
        return rep;
    }
    // an install.json "Added" entry we may delete: relative, no "..", under x64\stonehearth_expanded\ (as a payload add)
    // (or beta 1's x64\shperf\: an install that beta 1 made, being updated or uninstalled)   (old-name-ok)
    static bool AddedOk(string rel) {
        return SafeRel(rel) && (rel.StartsWith(Product.HookDirRel + @"\", StringComparison.OrdinalIgnoreCase) || rel.StartsWith(OldNames.HookDirRel + @"\", StringComparison.OrdinalIgnoreCase) ||
                                rel.StartsWith(Product.AceModRel, StringComparison.OrdinalIgnoreCase));
    }

    // ---- beta 1's folders (OldNames.cs: <game>\shperf, x64\shperf, shperf_cache), renamed for beta 2 (user 2026-11-23)   (old-name-ok)
    // Install with Steam's launch option from "Set it for me" set: Steam must be closed, because that option names the
    // launcher in the old folder and is pointed at the moved one (Steam writes its settings back when it exits)
    void CheckOldLayoutMove() {
        if (!OldLayout && !OldLaunchOption()) return;
        if (SteamConfig.Load(Sh).Changes.Count > 0 && SteamConfig.Running())
            throw new StopException(L.T("mgr.move_steam_running", "Steam is running. Close Steam first: this update renames Stonehearth Expanded's folder and changes Steam's launch option to " +
                                    "match, which needs Steam closed."));
    }
    // Steam's launch option as beta 1's "Set it for me" wrote it: naming the launcher in the old folder
    string OldLauncherExe { get { return Path.Combine(OldSh, "StonehearthExpanded.exe"); } }
    bool OldLaunchOption() {
        try { return SteamConfig.Load(Sh).Changes.Any(c => c.Ours != null && c.Ours.IndexOf(OldLauncherExe, StringComparison.OrdinalIgnoreCase) >= 0); }
        catch { return false; }
    }
    // the lines the window shows after the install (Steam's launch option moved, the desktop shortcut)
    public List<string> MoveLines = new List<string>();
    // <game>\shperf -> <game>\stonehearth_expanded in one rename (install record, backups, patched smods, payload, logs,   (old-name-ok)
    // launcher, Steam record). What named the old folder is fixed by FixOldReferences (also after an interrupted run);
    // the old hook folder goes after the new payload is in (RemoveOldHookDir).
    void MoveOldLayout() {
        if (!OldLayout) return;
        Progress(L.T("mgr.move_progress", "Giving Stonehearth Expanded's folder its new name"));
        if (Directory.Exists(NewSh)) throw new StopException(L.F("mgr.move_both", "Both {0} and {1} exist. Move one of them away, then try again.", OldSh, NewSh));
        try { Fs.MoveDir(OldSh, NewSh); }
        catch (GuardException) { throw; }
        catch (Exception e) {
            throw new StopException(L.F("mgr.move_failed", "Could not rename {0} to {1} ({2}). Close all other Stonehearth Expanded windows " +
                                    "and anything showing that folder, then try again.", OldSh, NewSh, e.Message));
        }
        Sh = NewSh;
        if (PayloadDir != null && PayloadDir.StartsWith(OldSh + @"\", StringComparison.OrdinalIgnoreCase)) PayloadDir = NewSh + PayloadDir.Substring(OldSh.Length);
        Log.SetFile(Path.Combine(Sh, "launcher.log"));
        Log.W("beta 1 layout: moved " + OldSh + " to " + NewSh);
        Fault("old-layout-moved");
    }
    // after the move (or a run killed after it): the fingerprint keys of the moved folder get its new name (the old hook
    // and cache folders' keys go: those files are removed), Steam's launch option (steam: Install; the uninstall puts it
    // back from the record instead) and the desktop shortcut start the moved launcher. Each step is a no-op once done.
    void FixOldReferences(bool steam) {
        if (OldLayout) return;
        var cache = new Dictionary<string, Fingerprint>(StringComparer.OrdinalIgnoreCase);
        int changed = 0;
        foreach (var kv in J.Cache) {
            string nr = OldNames.NewRel(kv.Key);
            if (nr == null) { cache[kv.Key] = kv.Value; continue; }
            changed++;
            if (kv.Key.StartsWith(OldNames.ShDir + @"\", StringComparison.OrdinalIgnoreCase)) cache[nr] = kv.Value;   // the moved folder: same files
        }
        if (changed > 0) { J.Cache = cache; SaveJournal(); }
        if (steam && OldLaunchOption()) {
            foreach (var l in SteamConfig.Repoint(Sh, OldLauncherExe, Path.Combine(Sh, "StonehearthExpanded.exe"))) { MoveLines.Add(l); Log.W("steam launch option: " + l); }
        }
        try {
            if (AppContext_.ShortcutPointsInto(OldSh)) { AppContext_.CreateShortcut(this); MoveLines.Add(L.F("mgr.move_shortcut", "The desktop shortcut now starts the launcher in {0}.", Sh)); Log.W("desktop shortcut: pointed at " + Sh); }
        } catch (Exception e) { Log.W("desktop shortcut: " + e.Message); }
    }
    // beta 1's x64\shperf: entirely ours (payload files, features.user.ini, DISABLE, what ShUiHost wrote). Its install.json   (old-name-ok)
    // entries go with it. Install (rep null) first keeps features.user.ini (the player's switch changes) and DISABLE (the
    // kill switch) in the new hook folder.
    void RemoveOldHookDir(UninstallReport rep = null) {
        string oldHook = Path.Combine(Game, OldNames.HookDirRel), newHook = Path.Combine(Game, Product.HookDirRel);
        if (rep == null && Directory.Exists(oldHook) && !Fs.IsLink(oldHook))
            foreach (var n in new[] { "features.user.ini", "DISABLE" }) {
                string s = Path.Combine(oldHook, n), d = Path.Combine(newHook, n);
                if (!File.Exists(s) || Fs.IsLink(s) || File.Exists(d)) continue;
                Fs.CreateDir(newHook); Fs.Copy(s, d);
                Log.W("beta 1 layout: kept " + n + " (now in " + Product.HookDirRel + ")");
            }
        if (J != null) {
            int before = J.Added.Count;
            J.Added.RemoveAll(x => x.StartsWith(OldNames.HookDirRel + @"\", StringComparison.OrdinalIgnoreCase));
            if (J.Added.Count != before) SaveJournal();
        }
        if (!Directory.Exists(oldHook) || Fs.IsLink(oldHook)) return;
        int files = Fs.Files(oldHook, "*", true).Count;
        Fs.DeleteTree(oldHook);
        Log.W("beta 1 layout: removed " + OldNames.HookDirRel + " (" + files + " file(s))");
        if (rep != null) rep.Lines.Add(L.N("mgr.un_old_hook", "removed {1} (beta 1's hook folder, {0} file(s))", "removed {1} (beta 1's hook folder, {0} file(s))", files, OldNames.HookDirRel));
    }
    // the hook's mod hash cache folder (`dir`: the current name or beta 1's): ours unless the pre-install list has it
    void RemoveCache(string dir, UninstallReport rep) {
        string cache = Path.Combine(Game, dir), cacheFile = Path.Combine(cache, "mod_hashes.tsv");
        if (!Directory.Exists(cache) || (File.GetAttributes(cache) & FileAttributes.ReparsePoint) != 0) return;
        var pre = File.Exists(SnapshotPath) ? new HashSet<string>(File.ReadAllLines(SnapshotPath), StringComparer.OrdinalIgnoreCase) : null;
        if (File.Exists(cacheFile) && (pre == null || !pre.Contains(dir + @"\mod_hashes.tsv"))) {
            Fs.Delete(cacheFile);
            if (rep != null) rep.Lines.Add(L.F("mgr.un_cache", "removed {0}\\mod_hashes.tsv (a cache file)", dir));
        }
        if (pre == null || !pre.Any(r => r.StartsWith(dir + @"\", StringComparison.OrdinalIgnoreCase))) Fs.DeleteDirIfEmpty(cache);
    }

    // ---- pre-install path list (what was there before), for the uninstall leftover report and the byte-for-byte test
    string SnapshotPath { get { return Path.Combine(Sh, "preinstall_paths.txt"); } }
    // stonehearth_expanded_cache\ is not here: the hook's cache file is removed by the uninstall, anything else in it is reported.
    // animations\ (the engine's animation cache) and user_settings.json are the game's own: the clean-install test
    // (2026-11-22) showed them as "not there before the install" to a new player, with 12 hashed file names
    static readonly string[] GameWritten = { @"saved_games\", @"saved_objects\", @"profiler_output\", @"steam_uploads\", @"stonehearth_expanded\", @"animations\" };
    static readonly string[] GameWrittenFiles = { "user_settings.json", "stonehearth.log" };
    // said in the "Uninstalled" message and by --cli uninstall (coordinator decision 2026-11-22: in plain words)
    public static string GameFilesText { get { return L.T("mgr.game_files", "The game's own files stay: your saves, settings (user_settings.json), log (stonehearth.log) and caches " +
        "(animations, saved_objects)."); } }
    // every file below the game folder, relative; unpacked mod folders (mods\<name>\) are not ours and not listed; a
    // junction or symlink is never followed and an unreadable folder is skipped (a dangling junction in mods\ made the
    // old recursive listing throw in the middle of an uninstall: pre-beta review item 2)
    IEnumerable<string> AllFiles() { var r = new List<string>(); Walk(Game, r); return r; }
    void Walk(string dir, List<string> r) {
        string[] files, dirs;
        try { files = Directory.GetFiles(dir); dirs = Directory.GetDirectories(dir); }
        catch (Exception e) { Log.W("listing " + dir + ": " + e.Message + " (skipped)"); return; }
        foreach (var f in files) r.Add(Paths.Rel(Game, f));
        foreach (var d in dirs) {
            if (Fs.IsLink(d)) continue;
            if (Paths.Rel(Game, d).StartsWith(@"mods\", StringComparison.OrdinalIgnoreCase)) continue;
            Walk(d, r);
        }
    }
    void WriteSnapshot() {
        if (File.Exists(SnapshotPath)) return;
        Fs.WriteAllText(SnapshotPath, string.Join("\r\n", AllFiles()) + "\r\n");
    }
    // only a report: it never stops the uninstall
    List<string> Leftovers() {
        try {
            var before = File.Exists(SnapshotPath) ? new HashSet<string>(File.ReadAllLines(SnapshotPath), StringComparer.OrdinalIgnoreCase) : null;
            if (before == null) return new List<string>();
            return AllFiles().Where(r => !before.Contains(r) && !GameWritten.Any(g => r.StartsWith(g, StringComparison.OrdinalIgnoreCase))
                                         && !GameWrittenFiles.Contains(r, StringComparer.OrdinalIgnoreCase)
                                         && !r.EndsWith(".log", StringComparison.OrdinalIgnoreCase) && !r.EndsWith(".dmp", StringComparison.OrdinalIgnoreCase)).ToList();
        } catch (Exception e) { Log.W("leftover check failed: " + e.Message); return new List<string>(); }
    }
}

}

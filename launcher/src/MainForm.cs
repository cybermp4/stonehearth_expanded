// MainForm.cs - the launcher window. One borderless, custom-painted window in the game's own look (art, buttons,
// panels and fonts from the player's stonehearth.smod; GameAssets.cs). Pages: Main, Settings, Report, Uninstall,
// Message, Find. Long operations run on a worker thread; the window never blocks.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace ShExp {

public class MainForm : Form {
    // logical size (layout units; one unit = Zoom pixels at 96 dpi). 704 x 462 = 1.1 x the 640 x 420 of beta 1 / 2 (user,
    // beta 2 play test L2: texts were cut off; "about 10 % larger"), the same shape. The dialog pages keep their 640 x 420
    // layout, centred (DialogDY); every button's centre is logged ("window rects"), so tests click by label.
    const float LW = 704, LH = 462;
    const float DialogDY = (LH - 420) / 2;   // the dialog pages (Report, Uninstall, Message, Find, Saves): moved down to the middle
    const float Zoom = 1.2f;                 // the user's request (2026-11-22): a bit larger (768x504 at 96 dpi)
    readonly AppContext_ ctx;
    Manager m;
    GameAssets A;
    float S = 1f;

    enum Page { Main, Settings, Report, Uninstall, Message, Find, Saves }
    // save backups (SaveBackup.cs): the running one's cancel flag, progress (0..1, -1 = none), the Saves page's data
    volatile bool backupCancel; bool backupRunning, closeAfterBackup; volatile float progressFrac = -1;
    SaveBackup.Info savesInfo; List<SaveBackup.Existing> backups;
    Page page = Page.Main;
    string status = "", sub = "";
    bool busy, gameStarted, noticeShown;
    string msgTitle, msgText; List<W> msgButtons;
    bool keepLogs = false, withDumps;   // coordinator decision 2026-11-22: a clean uninstall leaves nothing (the bug report comes before it)
    string reportPath;
    // the save the player may attach (optional, off by default; user 2026-12-13): the saves newest first, the one chosen
    bool withSave; List<BugReport.SaveInfo> reportSaves; DateTime reportSavesAt; int reportSaveIdx;
    BugReport.SaveInfo ReportSave() { return withSave && reportSaves != null && reportSaves.Count > 0 ? reportSaves[Math.Min(reportSaveIdx, reportSaves.Count - 1)] : null; }
    string SaveText(BugReport.SaveInfo sv) {
        return L.F("ui.report_save_which", "{0}, saved {1}, {2}", string.IsNullOrWhiteSpace(sv.Town) ? sv.Folder : sv.Town.Trim(),
                   sv.When.ToString("yyyy-MM-dd HH:mm", System.Globalization.CultureInfo.InvariantCulture), BugReport.Mb(sv.Bytes));
    }
    List<FileInfo> reportDumps; DateTime reportDumpsAt;   // the report page's crash dumps (BugReport.ReportDumps), listed every few seconds
    BugReport.Saved reportSaved;          // the saved zip (with reportPath): its size, the crash dumps in it and left out
    BugReport.Plan reportPlan;            // the preview: built, not written yet
    LastRun.Verdict lastRunVerdict;       // how the last game session ended, when it ended unexpectedly
    readonly System.Windows.Forms.Timer anim = new System.Windows.Forms.Timer { Interval = 33 };
    float animT;

    class W {
        public RectangleF R; public string Text; public string Style = "grey"; public float Size = 15; public Action Click;
        public bool Enabled = true; public int Kind; public bool Checked;   // Kind: 0 button, 1 checkbox (R = whole row), 2 close, 3 UPDATE's arrow
        public bool Corner;   // the window's own close (top right): drawn as a bright red game button with a white X
        public string Tag;    // update | arrow | menuplay: the rising PLAY menu's parts (PlayMenu); drop | langitem: Settings' language list
        public RectangleF? Clip;   // Settings' scrolled part (pixels): drawn and clickable only inside it
        public FontFamily Font;    // a language list item: drawn in its own language's font (null = the page's)
        public string Icon;        // Kind 6, a link icon: its logo in A.Links (steam discord github kofi); Text is its hover text
    }
    readonly List<W> ws = new List<W>();
    readonly List<string> rows = new List<string>();   // this paint's settings-row titles (the "window shows" log line)
    bool logShown;                                     // log what the page shows after its first paint (Go)
    // Release builds: no switch for single fixes, nothing in the window writes features.user.ini (user decision
    // 2026-11-22: toggling fixes is a developer-only thing; the whole-mod switch is Play without Expanded). Dev builds keep the
    // "Fixes" row; SHEXP_TEST_PLAYER_UI=1 shows a dev build the player's window (gui_test checks the row is gone).
    // The hook still reads features.user.ini in player installs (a line support can ask a tester to add; not offered
    // in the window, not documented for players).
#if SHEXP_RELEASE
    static readonly bool PlayerUi = true;
#else
    static readonly bool PlayerUi = Environment.GetEnvironmentVariable("SHEXP_TEST_PLAYER_UI") == "1";
#endif
    W hover, pressed;
    // gui_test while someone works at the PC (dev builds only, SHEXP_TEST_INVISIBLE=1): the window is fully transparent
    // (a layered window, alpha 0) and lets the mouse through, has no taskbar button and never takes the keyboard; it is
    // still painted (clicks are window messages, screenshots PrintWindow). (Off the screen it would get no paints.)
#if SHEXP_RELEASE
    static readonly bool TestInvisible = false;
#else
    static readonly bool TestInvisible = Environment.GetEnvironmentVariable("SHEXP_TEST_INVISIBLE") == "1";
#endif
    protected override bool ShowWithoutActivation { get { return TestInvisible; } }
    [DllImport("user32.dll")] static extern bool SetLayeredWindowAttributes(IntPtr h, uint key, byte alpha, uint flags);
    protected override void OnHandleCreated(EventArgs e) {
        base.OnHandleCreated(e);
        if (TestInvisible) SetLayeredWindowAttributes(Handle, 0, 0, 2);   // LWA_ALPHA 0
    }
    // on top (L5) and, for a person, in front; the invisible test window only on top
    void BringUp() { TopMost = true; if (!TestInvisible) Activate(); }

    readonly string startPage;
    // --self-update <ver> (Program): started by the update hand-over (SelfUpdate.cs); the window updates the game to it
    public string SelfUpdateTo;
    public MainForm(AppContext_ c, string page = null) {
        ctx = c; startPage = page;
        Text = Product.Name;
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.CenterScreen;
        DoubleBuffered = true;
        AutoScaleMode = AutoScaleMode.None;
        KeyPreview = true;
        BackColor = Color.FromArgb(40, 34, 30);
        S = ScaleFor(DeviceDpi);
        ClientSize = new Size((int)(LW * S), (int)(LH * S));
        anim.Tick += (s, e) => { animT += 0.033f; Invalidate(); };
        Log.Line += l => { };
        LoadGame();
        DpiChanged += (s, e) => { S = ScaleFor(e.DeviceDpiNew); ClientSize = new Size((int)(LW * S), (int)(LH * S)); Invalidate(); };
    }
    // dpi scale x Zoom, but never more than 90 % of the screen's working area (small laptop screens keep at least the dpi scale)
    float ScaleFor(int dpi) {
        float s = dpi / 96f * Zoom;
        try {
            var wa = Screen.FromPoint(System.Windows.Forms.Cursor.Position).WorkingArea;
            float fit = Math.Min(wa.Width * 0.9f / LW, wa.Height * 0.9f / LH);
            s = Math.Max(dpi / 96f, Math.Min(s, fit));
        } catch { }
        return s;
    }
    protected override CreateParams CreateParams {
        get {
            var cp = base.CreateParams; cp.Style |= 0x20000; cp.ClassStyle |= 0x20000;   // WS_MINIMIZEBOX (taskbar), CS_DROPSHADOW
            // the invisible test window: WS_EX_TOOLWINDOW (no taskbar button), WS_EX_NOACTIVATE, WS_EX_LAYERED (alpha 0:
            // OnHandleCreated), WS_EX_TRANSPARENT (the mouse goes to what is under it); no drop shadow
            if (TestInvisible) { cp.ExStyle |= 0x80 | 0x08000000 | 0x80000 | 0x20; cp.ClassStyle &= ~0x20000; }
            return cp;
        }
    }

    void LoadGame() {
        A = GameAssets.Load(ctx.Game);
        Log.W("window art: banner picture " + (A.Town != null ? "ok" : "missing") + ", frame " + (A.Frame != null ? "ok" : "missing") + ", from the game " + A.FromGame);
        Cursor = A.Arrow ?? Cursors.Default;   // the game's own cursor (arrow.cur; Finalhand.cur over buttons)
        m = null;
        if (ctx.Game == null) { page = Page.Find; return; }
        // Stonehearth Expanded's own icon (user, beta 2: the taskbar button while the launcher runs); the game's icon only
        // in a build without it
        try {
            var own = ExeIcon.AppIcon();
            Icon = own ?? Icon.ExtractAssociatedIcon(Path.Combine(ctx.Game, "x64", "Stonehearth.exe"));
            Log.W("window icon: " + (own != null ? "Stonehearth Expanded's" : "the game's (this build has none of ours)"));
        } catch (Exception e) { Log.W("window icon: " + e.Message); }
        try {
            m = new Manager(ctx.Game);
            Log.SetFile(Path.Combine(m.Sh, "launcher.log"));
        } catch (Exception e) { ShowMessage(L.T("ui.game_folder_unreadable", "Could not read the game folder"), e.Message, null); return; }
        if (m.S.Language != L.Setting) L.Use(m.S.Language);   // Settings -> Language (launcher.ini); Program set Automatic
        if (m.Installed) { string sc = AppContext_.RefreshShortcutIcon(m); if (sc != null) Log.W(sc); }   // a beta 1 shortcut: our icon
        page = Page.Main; logShown = true;   // the first page's buttons go into the log too (gui_test: PLAY green, INSTALL yellow)
        // Settings -> Mods (section 39): the first-start Workshop requests (once) and the changes that waited for the game
        // to close go into user_settings.json when the window opens (unless the game runs: then at PLAY), before the
        // status reads ACE's switch. A refused write is shown in Settings' Mods section and tried again at PLAY
        if (m.Installed && !m.NewerInstalled && !m.JournalDamaged && !m.UpdateNeeded) {
            try { string mn; WorkshopMods.BeforeStart(m, out mn); if (mn != null) { modsNote = mn; modsNoteBad = true; } }
            catch (Exception e) { modsNote = L.F("mods.not_written", "Your Mods choices could not be written into the game's settings: {0}", e.Message); modsNoteBad = true; Log.W("mods: " + e.Message); }
        }
        ComputeStatus();
    }
    // the main page's status line and hint (opening the window, and again when Settings -> Language changes)
    void ComputeStatus() {
        if (m == null) return;
        if (m.NewerInstalled) {
            // an install newer than this launcher (an older download started again): it changes and starts nothing, the
            // launcher that came with the install does (section 34); PLAY stays off
            status = L.F("ui.newer_installed", "{0} {1} is installed, newer than this launcher", Product.Name, m.J.Version);
            sub = L.F("ui.newer_installed_sub", "Start the launcher that came with it (the desktop shortcut \"{0}\"), or download {1} or newer.", Product.Name, m.J.Version);
            Log.W("window status: " + status + " (this launcher: " + Product.Version + ")");
        } else if (m.JournalDamaged) {
            status = L.T("ui.journal_damaged", "Stonehearth Expanded's install record (stonehearth_expanded\\install.json) is damaged");
            sub = L.T("ui.journal_damaged_sub", "Run Steam's \"Verify integrity of game files\" for Stonehearth, then Install again.");
        } else if (m.Installed && m.J.Pending == "install") {
            status = L.T("ui.install_interrupted", "The install was interrupted");
            sub = L.T("ui.install_interrupted_sub", "Press Install to finish it, or Play without Expanded.");
        } else if (m.PayloadMissing) {
            status = L.T("ui.payload_missing", "Stonehearth Expanded's own files are missing or damaged");
            sub = ctx.ReleasePayload() != null ? L.T("ui.payload_missing_repair", "Press Install to repair them.")
                : L.T("ui.payload_missing_download", "Start the downloaded StonehearthExpanded.exe and press Install, or use Bug report.");
        } else if (m.UpdateNeeded) {
            // beta 1 or 2 (its folders still under the old names): Update renames them and puts the new files in
            status = m.UpdateNeededText;
            sub = ctx.ReleasePayload() != null ? L.F("ui.update_rename", "Update also gives its folder the new name {0}.", Product.ShDir)
                : L.T("ui.update_download", "Start StonehearthExpanded.exe from the new download and press Update there.");
        } else if (m.Installed) {
            // ACE missing or switched off: PLAY leaves the ACE fixes mod out of mods\ (user 2026-11-23), and the window says so
            var ace = m.Ace();
            Log.W("window ace: " + (ace.Active ? "on (" + ace.Where + ")" : ace.Text));
            // "Status: Ready to play", no period (user, beta 2 play test L7); the versions have their own lines, the game
            // folder is in Settings (L12: not on the main page)
            status = ReadyStatus(ace);
            sub = "";
            string upd = UpdateTarget();
            if (upd != null) {   // a newer release next to this launcher: UPDATE puts it in place of the installed one (section 34)
                // (by the display name: "Beta 3"; the machine versions go into the log)
                status = L.F("ui.update_available", "Update available: {0} {1} (installed: {2})", Product.Name, Product.Display(upd), Product.Display(m.J.Version));
                sub = L.T("ui.update_available_sub", "UPDATE installs the new version. Your settings, saves and backups are kept.");
                Log.W("window status: " + status + " (" + m.J.Version + " -> " + upd + ")");
            } else if (OnlineUpdate() != null) {   // a newer release on GitHub (the update check): UPDATE, PLAY rises above it
                var ou = OnlineUpdate();
                if (updatePageOpened) {
                    status = L.F("ui.update_opened", "The page of {0} {1} is open in your browser", Product.Name, Product.Display(ou.Version));
                    sub = L.T("ui.update_opened_sub", "Download and unzip it, start its StonehearthExpanded.exe and press UPDATE there. PLAY above UPDATE starts the installed version.");
                } else if (CanSelfUpdate()) {
                    status = L.F("ui.update_online", "Update available: {0} {1} on GitHub (installed: {2})", Product.Name, Product.Display(ou.Version), Product.Display(m.J.Version));
                    sub = L.T("ui.update_self_sub", "UPDATE downloads and installs it (your saves are backed up first). Point at it, click its arrow or press Up to show PLAY.");
                } else {
                    status = L.F("ui.update_online", "Update available: {0} {1} on GitHub (installed: {2})", Product.Name, Product.Display(ou.Version), Product.Display(m.J.Version));
                    sub = L.T("ui.update_online_sub", "UPDATE opens the download page. Point at it, click its arrow or press Up to show PLAY.");
                }
                Log.W("window status: " + status + " (" + m.J.Version + " -> " + ou.Version + ", " + ou.Url + ")");
            }
            if (Elevation.Elevated()) {   // (M2) said up front: PLAY would only show the message
                status = L.T("ui.elevated", "Running as administrator: Install, Repair and Uninstall only");
                sub = L.T("ui.elevated_sub", "Close the launcher and start it normally to play.");
                Log.W("window status: " + status + " " + sub);
            }
        } else if (ctx.ReleasePayload() != null) {
            status = L.T("ui.not_installed", "Not installed in this game yet");
            sub = L.T("ui.not_installed_sub", "INSTALL adds it to the game folder (about 0.7 GB of disk space).");
        } else {
            status = L.T("ui.no_payload", "This launcher copy has no payload folder");
            sub = L.T("ui.no_payload_sub", "Unzip the whole release and start StonehearthExpanded.exe from there.");
        }
    }

    // the installed game's status line (opening the window and after INSTALL): ACE missing or off is said
    string ReadyStatus(Manager.AceInfo ace) {
        return m.J.Mode == "stock" ? L.T("ui.ready_stock", "Ready to play (unmodded for now; PLAY switches back to Expanded)")
             : ace.Active ? L.T("ui.ready", "Ready to play") : L.F("ui.ready_ace", "Ready to play ({0})", ace.Text);
    }
    // the version the release payload next to this launcher would update the install to, or null (no release folder, the
    // same or an older version, an operation pending, or versions that are not release versions); the payload's version
    // is read once
    string releasePayloadVersion; bool releasePayloadRead;
    string UpdateTarget() {
        if (m == null || !m.Installed) return null;
        if (!releasePayloadRead) {
            releasePayloadRead = true;
            try { var rp = ctx.ReleasePayload(); if (rp != null) releasePayloadVersion = PayloadManifest.Load(rp).Version; }
            catch (Exception e) { Log.W("update check: the release payload is unreadable: " + e.Message); }
        }
        return releasePayloadVersion != null && m.UpdateOffered(releasePayloadVersion) ? releasePayloadVersion : null;
    }

    // ---- the update check (UpdateCheck.cs, section 37): one background request when the window opens on an installed game.
    // A newer release on GitHub makes the big button a yellow UPDATE for good (it opens the release's page); PLAY, the
    // installed version, rises above it (PlayMenu: hover, the arrow, the Up key). A newer release seen at an earlier check
    // (launcher.ini update_seen) shows at once; the fresh answer wins. A newer release folder next to this launcher
    // (UpdateTarget) comes first. Steam's Play with the launch option (S2Start) holds the start only for a known newer release.
    ReleaseInfo onlineUpdate;
    bool updatePageOpened, updateCheckStarted;
    readonly PlayMenu playMenu = new PlayMenu();
    void StartUpdateCheck(Action<UpdateCheck.Result> onResult = null) {
        if (updateCheckStarted || m == null || !m.Installed || m.NewerInstalled) return;
        updateCheckStarted = true;
        if (!m.S.UpdateCheck) { Log.W("update check: off (launcher.ini update_check=0)"); return; }
        string why;
        if (UpdateCheck.Endpoint(out why) == null) { Log.W("update check: skipped (" + why + ")"); return; }   // (dev builds: no cache use either)
        string installed = m.J.Version;
        var cached = UpdateCheck.NewerThan(UpdateCheck.Cached(m.S), Product.Version, installed);
        if (cached != null && onlineUpdate == null) {
            onlineUpdate = cached;
            Log.W("update check: a newer release seen at the last check (" + m.S.UpdateSeenAt + "): " + cached.Version + "; asking again");
            ComputeStatusIfIdle();
        }
        var settings = m.S;
        var t = new System.Threading.Thread(() => {
            var r = UpdateCheck.Run(Product.Version, installed);
            Log.W("update check: " + (r.Skipped ? "skipped (" + r.Note + ")" : r.Failed ? "failed (" + r.Note + ")" :
                  r.Newer != null ? "a newer release, " + r.Newer.Version + " (" + r.Newer.Url + "); " + r.Note : "no newer release; " + r.Note) + " [" + r.Ms + " ms]");
            // remembered for the next start (Steam's Play uses it at once), also when the window has closed meanwhile
            if (!r.Failed && !r.Skipped) { try { settings.RememberRelease(r.Latest != null ? r.Latest.Version : null, r.Latest != null ? r.Latest.Url : null); } catch (Exception e) { Log.W("update check: not remembered: " + e.Message); } }
            try {
                if (IsHandleCreated && !IsDisposed) BeginInvoke((Action)(() => {
                    if (!r.Failed && !r.Skipped) onlineUpdate = r.Newer;   // (the fresh answer wins over the cached one)
                    if (onResult != null) onResult(r);
                    ComputeStatusIfIdle();
                }));
            } catch (InvalidOperationException) { }   // the window closed meanwhile
        }) { IsBackground = true, Name = "update check" };
        t.Start();
    }
    // the status line only on the main page with nothing running (a started game, an install or S2's wait keep their own)
    void ComputeStatusIfIdle() {
        if (page == Page.Main && !busy && !gameStarted) { ComputeStatus(); logShown = true; }
        if (OnlineUpdate() == null && playMenu.Open) { playMenu.Close(); Log.W("window: play menu closed (no update offered)"); }
        Invalidate();
    }
    // the release to offer: newer than this launcher and the installed version (also after an install in this window)
    ReleaseInfo OnlineUpdate() {
        if (onlineUpdate == null || m == null || !m.Installed) return null;
        int? vsInstalled = Versions.Compare(onlineUpdate.Version, m.J.Version);   // (null: a test payload's version, not comparable)
        return Versions.Compare(onlineUpdate.Version, Product.Version) > 0 && (vsInstalled == null || vsInstalled > 0) ? onlineUpdate : null;
    }
    // Launcher 1.1 (issue 18): UPDATE downloads the newer release and installs it (SelfUpdate.cs); the release page is the
    // fallback (no release files to use, running as administrator, a dev build without the stand-in, or a failure)
    bool CanSelfUpdate() {
        var u = OnlineUpdate(); string why;
        return u != null && !Elevation.Elevated() && UpdateCheck.Endpoint(out why) != null && SelfUpdate.Pick(u, AppContext_.SetupFolder(ctx.ExeDir), out why) != null;
    }
    void DoUpdateNow() {
        var u = OnlineUpdate(); if (u == null) return;
        if (!CanSelfUpdate()) { string why; SelfUpdate.Pick(u, AppContext_.SetupFolder(ctx.ExeDir), out why); Log.W("self-update: not offered (" + (Elevation.Elevated() ? "elevated" : why ?? "no endpoint") + "); the page instead"); DoOpenUpdate(); return; }
        if (playMenu.Open) { playMenu.Close(); Log.W("window: play menu closed (UPDATE)"); }
        if (m.GameRunning()) { ShowMessage(StoppedTitle, L.T("su.game_running", "Stonehearth is running. Close the game first, then press UPDATE again."), null); return; }
        bool setup = AppContext_.SetupFolder(ctx.ExeDir);
        string installed = m.J.Version, sh = m.Sh, game = m.Game;
        SelfUpdate.Ready ready = null; string err = null;
        logShown = true;
        Log.W("self-update: UPDATE pressed for " + u.Version + " (" + (setup ? "setup install" : "zip install") + ")");
        Run(L.F("su.getting", "Getting {0} {1}…", Product.Name, Product.Display(u.Version)), () => {
            try {
                var r = UpdateCheck.Run(Product.Version, installed);   // (fresh links: GitHub's download links are asked again)
                if (r.Failed || r.Skipped) throw new StopException(L.F("su.no_list", "GitHub's release list could not be read ({0}).", r.Note));
                if (r.Newer == null) throw new StopException(L.T("su.gone", "GitHub no longer lists a newer release."));
                ready = SelfUpdate.Prepare(sh, r.Newer, setup, SetStatus, () => IsDisposed);
            } catch (Exception e) {
                err = e is StopException || e is GuardException ? e.Message : L.F("ui.went_wrong", "Something went wrong: {0}", e.Message);
                Log.W("self-update: stopped: " + e);
            }
        }, () => {
            if (err == null) {
                try { SelfUpdate.Start(ready, game); }
                catch (Exception e) { err = L.F("su.start_failed", "The new version could not be started: {0}", e.Message); Log.W("self-update: start: " + e); }
            }
            if (err != null) {
                ShowMessage(L.T("su.failed_title", "Update not installed"), err + "\n\n" + L.T("su.page_instead", "You can still download it from its release page."), null,
                            new W { Text = L.T("ui.btn_release_page", "Release page"), Style = "blue", Click = () => { Go(Page.Main); DoOpenUpdate(); } });
                return;
            }
            Log.W("self-update: handed over to " + ready.Path + "; this launcher closes");
            Close();
        });
    }
    void DoOpenUpdate() {
        var u = OnlineUpdate(); if (u == null) return;
        string url = UpdateCheck.PageFor(u.Url);
        Log.W("update: the page of " + u.Version + ": " + url);
        if (playMenu.Open) { playMenu.Close(); Log.W("window: play menu closed (UPDATE)"); }
        logShown = true;             // (the main page's new texts go into launcher.log: bug reports, gui_test)
        if (Elevation.Elevated()) {   // an elevated launcher opens no browser (M2): the page is named instead
            Log.W("elevated (run as administrator): no browser for the update page");
            status = L.T("ui.update_elevated", "Running as administrator, so no browser was opened");
            sub = L.F("ui.update_page_at", "The new release: {0}", url);
            Invalidate(); return;
        }
        if (TestNoBrowser()) Log.W("update: TEST: browser not opened (SHEXP_TEST_NO_BROWSER): " + url);
        else {
            try { LetOthersUp(); Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
            catch (Exception e) {
                Log.W("update: browser: " + e.Message);
                status = L.F("ui.update_browser_failed", "Could not open the browser ({0})", e.Message);
                sub = L.F("ui.update_page_at", "The new release: {0}", url);
                Invalidate(); return;
            }
        }
        updatePageOpened = true;   // (the button stays UPDATE: the status says the page is open)
        ComputeStatus(); Invalidate();
    }
    // the menu's PLAY: the installed version, as PLAY would (started by Steam's Play: with Steam's command, DoPlay)
    void DoMenuPlay() {
        if (playMenu.Open) playMenu.Close();
        Log.W("window: play menu: PLAY");
        DoPlay();
    }
    void MenuLog() { Log.W("window: play menu " + (playMenu.Open ? "open (" + playMenu.By + ")" : "closed")); }

    // closing while game files are being moved would stop it between two steps (the next start finishes it, but the
    // game folder is briefly incomplete): wait for the file work; the game start after it may be left any time
    protected override void OnFormClosing(FormClosingEventArgs e) {
        if (m != null && m.Busy && e.CloseReason == CloseReason.UserClosing) {
            e.Cancel = true;
            status = L.T("ui.wait_busy", "Please wait: the game files are being changed (a few seconds).");
            Invalidate();
            return;
        }
        // a save backup is cancelled first (its partial zip removed), then the window closes
        if (backupRunning && e.CloseReason == CloseReason.UserClosing) {
            e.Cancel = true; backupCancel = true; closeAfterBackup = true;
            status = L.T("ui.backup_cancelling", "Cancelling the save backup…"); Invalidate();
            return;
        }
        base.OnFormClosing(e);
    }
    // Discord: the card goes when the window closes (bounded wait; Discord also drops it when the pipe closes)
    bool deleteUninstallLog;
    protected override void OnFormClosed(FormClosedEventArgs e) {
        Presence.Shutdown(500);
        if (deleteUninstallLog) Manager.DeleteUninstallLog();
        base.OnFormClosed(e);
    }

    // L5 (user, beta 3): the launcher stays on top of other windows while it is open, but never covers the game: once the
    // game is starting it is minimized and no longer on top (StepAside); a failed start brings it back (ComeBack). A window
    // the launcher opens itself (Explorer, the browser, Notepad) may come up over it (LetOthersUp); a click on the launcher
    // puts it on top again (OnActivated).
    bool steppedAside;
    void LetOthersUp() { try { TopMost = false; } catch { } }
    void StepAside(string why) {
        if (steppedAside || IsDisposed) return;
        steppedAside = true;
        try { TopMost = false; WindowState = FormWindowState.Minimized; } catch { }
        Log.W("window: out of the way (" + why + "): minimized, not on top");
    }
    void ComeBack(string why) {
        if (!steppedAside || IsDisposed) return;
        steppedAside = false;
        try { WindowState = FormWindowState.Normal; BringUp(); } catch { }
        Log.W("window: back on top (" + why + ")");
    }
    protected override void OnActivated(EventArgs e) {
        base.OnActivated(e);
        if (!steppedAside && !TopMost) { try { TopMost = true; } catch { } }
    }

    long windowOpened;
    protected override void OnShown(EventArgs e) {
        base.OnShown(e);
        // always on top while it is open (user, beta 3 L5; also brings it up when Windows opened it behind others, started
        // from a console in the background or by Steam); it steps aside for the game (StepAside)
        try { BringUp(); } catch { }
        Log.W("window: on top" + (TestInvisible ? " (TEST: invisible, SHEXP_TEST_INVISIBLE)" : ""));
        // Discord: "In the launcher" while the window is open (its own thread: never delays the window or PLAY)
        Presence.Init(ctx.Game); windowOpened = Presence.Now(); Presence.Show(Presence.LauncherText, windowOpened);
        // the update check (its own thread: never delays the window or PLAY)
        StartUpdateCheck();
        // Launcher 1.1: old update folders go (their own thread); started by the update hand-over, the update runs at once
        if (m != null && m.Installed) { string sh = m.Sh, from = ctx.ExeDir; new System.Threading.Thread(() => SelfUpdate.Clean(sh, from)) { IsBackground = true, Name = "update clean" }.Start(); }
        if (SelfUpdateTo != null && m != null && m.Installed && startPage == null) {
            string t = UpdateTarget();
            if (t == SelfUpdateTo && !Elevation.Elevated() && InstallSource() != null) { Log.W("self-update: started by the hand-over, updating to " + t); DoInstall(); return; }
            Log.W("self-update: started by the hand-over for " + SelfUpdateTo + ", but " + (t != null ? t : "no update") + " is offered here; the window waits");
        }
        if (m != null && m.Installed && startPage != null) {
            if (startPage == "settings") Go(Page.Settings); else if (startPage == "report") Go(Page.Report); else if (startPage == "uninstall") Go(Page.Uninstall);
        }
        // Steam's Play button (launch option): the window opens and waits for PLAY like any other start (user 2026-12-06,
        // before the 1.0 release; until then the game started at once unless a newer release was known). PLAY passes
        // Steam's arguments on (DoPlay); a newer release shows UPDATE with the rising PLAY, as in any start.
        if (m != null && m.Installed && ctx.SteamCommand != null) Log.W("steam play: the window waits for PLAY");
        // the last game session ended unexpectedly (pre-beta idea 1: the game's session marker or Windows' crash record):
        // offer a bug report with the crash dumps preselected; asked once per session (the record is marked)
        if (m != null && m.Installed && startPage == null) {
            try { lastRunVerdict = LastRun.Check(ctx.Game, true); } catch (Exception ex) { Log.W("last run check: " + ex.Message); }
            if (lastRunVerdict != null)
                ShowMessage(L.T("ui.last_run_title", "The last game ended unexpectedly"), lastRunVerdict.Text + "\n\n" + L.T("ui.last_run_ask", "Make a bug report? The crash dump option is ticked, and you see everything before it is saved."),
                    () => Go(Page.Main), new W { Text = L.T("ui.btn_bug_report", "Bug report"), Style = "blue", Click = () => { withDumps = true; reportPlan = null; reportPath = null; Go(Page.Report); } });
        }
    }

    // ------------------------------------------------------------------ painting
    const float FrameScale = 0.28f;   // the window frame: layout units per pixel of the game's picture
    float X(float v) { return v * S; }
    float oy;   // a page's vertical offset in layout units (DialogDY on the dialog pages), added by Rc
    RectangleF Rc(float x, float y, float w, float h) { return new RectangleF(x * S, (y + oy) * S, w * S, h * S); }

    protected override void OnPaint(PaintEventArgs e) {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        var full = new RectangleF(0, 0, ClientSize.Width, ClientSize.Height);
        // the user's banner picture (2026-11-23), top-aligned: the header shows its upper half (houses, river, fields), the
        // panels sit on its darkened lower half; else the game's title background as before
        if (A.Town != null) Draw.Cover(g, A.Town, full, 0f);
        else if (A.Background != null) Draw.Cover(g, A.Background, full, 0.35f);
        else using (var b = new LinearGradientBrush(full, Color.FromArgb(70, 110, 70), Color.FromArgb(30, 40, 30), 90f)) g.FillRectangle(b, full);
        if (A.Town != null) {   // soft contrast for the logo and the close button: a light veil, darker at the top edge
            using (var b = new SolidBrush(Color.FromArgb(40, 0, 0, 0))) g.FillRectangle(b, full);
            using (var b = new LinearGradientBrush(new RectangleF(0, 0, full.Width, full.Height * 0.2f + 1), Color.FromArgb(110, 0, 0, 0), Color.FromArgb(0, 0, 0, 0), 90f))
                g.FillRectangle(b, 0, 0, full.Width, full.Height * 0.2f + 1);
        }
        using (var b = new LinearGradientBrush(new RectangleF(0, full.Height * 0.38f, full.Width, full.Height * 0.62f + 1), Color.FromArgb(0, 0, 0, 0), Color.FromArgb(A.Town != null ? 215 : 190, 0, 0, 0), 90f))
            g.FillRectangle(b, 0, full.Height * 0.38f, full.Width, full.Height * 0.62f + 1);
        // the title logo as in game: the banner logo with EXPANDED (else the plain logo + the EXPANDED word, as before),
        // centred on the banner picture (the user's mock-up, 2026-11-23)
        if (A.Banner != null) {
            float lw = 374, lh = lw * A.Banner.Height / A.Banner.Width;   // (340 in the 640-wide layout)
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.DrawImage(A.Banner, Rc((LW - lw) / 2, 14, lw, lh));
        } else if (A.Logo != null) {
            float lw = 300, lh = lw * A.Logo.Height / A.Logo.Width, lx = (LW - lw) / 2;
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.DrawImage(A.Logo, Rc(lx, 16, lw, lh));
            if (A.Grobold != null) Draw.ExpandedWord(g, A.Grobold, Rc(lx + (lw - 150) / 2, 16 + lh - 16, 150, 34));
        } else Draw.Text(g, "STONEHEARTH EXPANDED", A.Control, X(28), Color.FromArgb(0xFF, 0xC0, 0), Color.Black, Rc(22, 22, 596, 40), 1);

        ws.Clear(); rows.Clear();
        // the window's close (user 2026-11-23: the beige X vanished on the picture): a square in the game's bright red button
        // art with a white X, like PLAY; the pages' own close buttons on their title bars keep the game's beige X
        AddClose(Rc(LW - 42, 8, 33, 33), () => Close(), true);
        oy = page == Page.Main || page == Page.Settings ? 0 : DialogDY;
        switch (page) {
            case Page.Main: PaintMain(g); break;
            case Page.Settings: PaintSettings(g); break;
            case Page.Report: PaintReport(g); break;
            case Page.Uninstall: PaintUninstall(g); break;
            case Page.Message: PaintMessage(g); break;
            case Page.Find: PaintFind(g); break;
            case Page.Saves: PaintSaves(g); break;
        }
        oy = 0;
        foreach (var w in ws) PaintWidget(g, w);
        // the window's frame (user 2026-11-23): the dark rim of the game's own select_game_story picture, drawn last (over
        // the dimmed pages too); 0.28 layout units per picture pixel: about 7 to 8 at the sides and the top, 16 at the
        // bottom with its ledge (every page's panel ends at y 404 or higher)
        if (A.Frame != null) Draw.WindowFrame(g, A.Frame, full, FrameScale * S);
        if (page == Page.Main && hover != null && hover.Kind == 6 && ws.Any(w => Same(w, hover))) PaintLinkTip(g, hover);   // (over everything)
        if (logShown) {   // what the player saw on this page (bug reports; gui_test's release-layout check)
            logShown = false;
            // (a button that cannot be pressed now: " [off]"; a checkbox: " [x]" ticked, " [ ]" not)
            Log.W("window shows: " + page + ": " + string.Join(" | ", rows.Concat(ws.Where(w => w.Kind != 2 && !string.IsNullOrEmpty(w.Text)).Select(w => w.Text + (w.Style == "green" ? " [green]" : w.Style == "gold" ? " [yellow]" : w.Style == "red" ? " [red]" : w.Style == "blue" ? " [blue]" : "") + (w.Kind == 0 && !w.Enabled ? " [off]" : "") + (w.Kind == 1 ? (w.Checked ? " [x]" : " [ ]") + (!w.Enabled ? " [off]" : "") : "")))));
        }
        // each button's (and checkbox's: its box) centre in layout units (LW x LH; "X" = the window's close): the tests click
        // by label, in every build (clean_install_test drives the release launcher too); logged whenever the page's buttons
        // change (a page visit, the bug report's preview buttons, a message after a message)
        // (Settings scrolls: only what can be clicked now, a row scrolled out of view is left out; not while the
        // scrollbar is dragged, its end is logged)
        string rects = "window rects: " + page + " (" + LW + "x" + LH + "): " + string.Join(" | ", ws.Where(w => (w.Kind == 0 || w.Kind == 1 || w.Kind == 3 || w.Kind == 6 || (w.Kind == 2 && w.Corner)) && !string.IsNullOrEmpty(w.Text) && InView(w)).Select(w => w.Kind == 1 ?
            w.Text + "@" + ((w.R.X + X(12.5f)) / S).ToString("0.#", System.Globalization.CultureInfo.InvariantCulture) + "," +
            ((w.R.Y + w.R.Height / 2) / S).ToString("0.#", System.Globalization.CultureInfo.InvariantCulture) :
            w.Text + "@" + ((w.R.X + w.R.Width / 2) / S).ToString("0.#", System.Globalization.CultureInfo.InvariantCulture) + "," +
            ((w.R.Y + w.R.Height / 2) / S).ToString("0.#", System.Globalization.CultureInfo.InvariantCulture)));
        if (rects != lastRects && !setDrag) { lastRects = rects; Log.W(rects); }
    }
    string lastRects;
    // a widget's click point (a checkbox: its box) is inside its page part (Settings' scrolled part), or it has none
    bool InView(W w) {
        if (!w.Clip.HasValue) return true;
        var pt = w.Kind == 1 ? new PointF(w.R.X + X(12.5f), w.R.Y + w.R.Height / 2) : new PointF(w.R.X + w.R.Width / 2, w.R.Y + w.R.Height / 2);
        return w.Clip.Value.Contains(pt);
    }

    void Panel(Graphics g, RectangleF r) { Draw.NineSlice(g, A.Panel, r, 9, 9, 13, 9, S); }
    float Window(Graphics g, string title, RectangleF r) {   // panel with the game's title bar; returns content top
        using (var dim = new SolidBrush(Color.FromArgb(110, 0, 0, 0))) g.FillRectangle(dim, 0, 0, ClientSize.Width, ClientSize.Height);
        Panel(g, r);
        var tb = new RectangleF(r.X, r.Y, r.Width, X(44));
        Draw.NineSlice(g, A.TitleBar, tb, 9, 9, 13, 9, S);
        Draw.Text(g, title, A.Control, X(20), Color.FromArgb(0xFF, 0xC0, 0x00), Color.Black, new RectangleF(tb.X + X(14), tb.Y + X(2), tb.Width - X(60), tb.Height - X(6)), 0, true);
        return tb.Bottom + X(10) - X(oy);   // (callers pass it to Rc, which adds the page's offset again)
    }
    // returns the height the text used (pixels, from r's top)
    float Body(Graphics g, string s, RectangleF r, float size = 13.5f, Color? c = null, bool single = false) {
        return Draw.Text(g, (s ?? "").Replace(PathBreakMark, ""), A.Body, X(size), c ?? Color.White, Color.FromArgb(220, 0, 0, 0), r, 0, false, X(2.6f), single);
    }
    // A long path in a text, readable (user 2026-11-23: the backup's full path in the message): split after backslashes
    // into lines of at most `max` characters. Each break is PathBreak: drawn as a line break (the mark is invisible, Body
    // drops it), while the log line (ShowMessage) gets the path back in one piece, as tests and bug reports need it.
    const string PathBreakMark = "\u0001";
    const string PathBreak = PathBreakMark + "\n";
    static string WrapPath(string p, int max = 60) {
        if (string.IsNullOrEmpty(p) || p.Length <= max) return p ?? "";
        var lines = new List<string>(); var cur = new System.Text.StringBuilder();
        foreach (string part in System.Text.RegularExpressions.Regex.Split(p, @"(?<=\\)")) {
            if (part.Length == 0) continue;
            if (cur.Length > 0 && cur.Length + part.Length > max) { lines.Add(cur.ToString()); cur.Clear(); }
            cur.Append(part);
        }
        if (cur.Length > 0) lines.Add(cur.ToString());
        return string.Join(PathBreak, lines);
    }
    static readonly Color Muted = Color.FromArgb(0xC8, 0xBC, 0xA4);
    // the version lines on the main page and in Settings: the mint green of the logo's "EXPANDED" (#97ffdc, GameAssets.cs
    // BannerLogo; user 2026-12-14, white before that)
    static readonly Color VersionInk = Color.FromArgb(0x97, 0xFF, 0xDC);
    // a settings row: title + one-line description on the left, buttons on the right (callers add them at y)
    void OptionRow(Graphics g, ref float y, string title, string desc, float textWidth, Color? descColor = null) {
        rows.Add(title);
        Body(g, title, Rc(56, y + 1, textWidth, 18), 12.5f, null, true);
        Body(g, desc, Rc(56, y + 20, textWidth, 16), 10.5f, descColor ?? Muted, true);
        y += 42;
    }

    // the two version lines (user, beta 2 play test L7: the launcher's under Expanded's, right above the 3 small buttons;
    // L8: the same two under the Settings header): the installed Expanded (or the one this launcher would install), and
    // this launcher
    // Shown by the display name ("Beta 3", user 2026-11-26) for this build's version, any other version as it is;
    // detail (Settings): the machine version in brackets too, for support
    string payloadVersion;   // the release folder's payload version, read once (not at every repaint)
    string ExpandedVersionText(bool detail = false) {
        string v; bool installed = m != null && m.Installed && m.J.Version != null;
        if (installed) v = m.J.Version;
        else {
            if (payloadVersion == null) { payloadVersion = Product.Version; try { var rp = ctx.ReleasePayload(); if (rp != null) payloadVersion = PayloadManifest.Load(rp).Version ?? Product.Version; } catch { } }
            v = payloadVersion;
        }
        string shown = Product.Display(v);
        string ver = Product.Name + " " + shown + (detail && shown != v ? " (" + v + ")" : "");
        return installed ? ver : L.F("ui.version_not_installed", "{0} (not installed)", ver);
    }
    // the launcher's own version (issue 18), not Expanded's; the same on the main page and in Settings
    string LauncherVersionText(bool detail = false) {
        return L.F("ui.version_launcher", "Launcher {0}", Product.LauncherVersion);
    }
    void PaintMain(Graphics g) {
        var p = Rc(16, 248, LW - 32, 198);
        Panel(g, p);
        // "Status: Ready to play" (user, L7); status and hint wrap (L2: texts were cut off), the hint on up to two lines
        bool interrupted = m != null && m.Installed && m.J.Pending == "install";
        bool update = m != null && m.UpdateNeeded && !m.PayloadMissing && !interrupted;   // a beta 1 / 2 install: UPDATE, not PLAY
        bool installed = m != null && m.Installed && !m.PayloadMissing && !interrupted && !update;
        bool canInstall = m != null && (!m.Installed || m.PayloadMissing || interrupted || update) && InstallSource() != null;
        // the big button is the update check's UPDATE with the rising PLAY menu (section 37; the same order as below)
        bool menuUpdate = !backupRunning && !(!gameStarted && UpdateTarget() != null) && !(m != null && m.NewerInstalled)
                          && installed && !gameStarted && !busy && OnlineUpdate() != null;
        float y = 382, h = 52;
        string statusLine = L.F("ui.status", "Status: {0}", status);
        float statusUsed = Body(g, statusLine, Rc(32, 262, LW - 64, 46), 14.5f) / S;
        // the hint: at 309 on up to two lines. With the rising menu its PLAY covers y 320-372 on the right (the 2026-12-05
        // screenshots: it cut the hint's last line), so the hint goes right under a one-line status instead; under a
        // two-line status it keeps left of PLAY's column
        float subTop = 309, subWidth = LW - 64;
        if (menuUpdate) {
            float menuTop = y - 10 - h;
            subTop = Math.Min(309f, 262 + statusUsed + 6);
            if (subTop + 30 > menuTop - 2) subWidth = (LW - 32 - 230) - 10 - 32;
        }
        if (!string.IsNullOrEmpty(sub)) Body(g, sub, Rc(32, subTop, subWidth, 30), 10.5f, Muted);
        rows.Add(statusLine); if (!string.IsNullOrEmpty(sub)) rows.Add(sub);   // ("window shows": the texts too)
        rows.Add(LauncherVersionText()); rows.Add(ExpandedVersionText());
        // progress (indeterminate, only while something runs)
        var track = Rc(32, 340, LW - 64, 10);
        if (busy) ProgressBar(g, track);
        Body(g, LauncherVersionText(), Rc(32, 351, 390, 15), 10f, VersionInk, true);   // (user 2026-12-14: the launcher on top)
        Body(g, ExpandedVersionText(), Rc(32, 365, 390, 15), 10f, VersionInk, true);
        // "Play without Expanded" (user 2026-11-23: "Vanilla" read as "no mods at all", but the player's other mods, ACE
        // included, still load). Dark red (user 2026-11-23): the game's own button_red.png (the dark one; button_warn.png
        // is the bright red), white outlined text like PLAY
        // (off, like Settings, while the install is newer than this launcher: section 34, this launcher changes nothing)
        Button(Rc(32, y, 178, 40), L.T("ui.btn_play_stock", "Play without Expanded"), "red", 13, DoPlayStock, m != null && !busy && !gameStarted && !m.NewerInstalled);
        // also after an interrupted install or with the payload missing: the messages send the player to Settings →
        // Uninstall / Repair (pre-beta review item 2); those two say themselves what they cannot do without a payload
        Button(Rc(216, y, 92, 40), L.T("ui.btn_settings", "Settings"), "grey", 13, () => Go(Page.Settings), m != null && m.Installed && !busy && !m.NewerInstalled);
        Button(Rc(314, y, 100, 40), L.T("ui.btn_bug_report", "Bug report"), "blue", 13, () => { reportPlan = null; reportPath = null; Go(Page.Report); }, m != null && !busy);
        // user request 2026-11-22: "yellow install button then green play button" (the game's own button_gold / button_ok art)
        var big = Rc(LW - 32 - 230, y - 10, 230, h);
        if (backupRunning) Button(big, L.T("ui.btn_cancel_backup", "Cancel backup"), "grey", 18, () => { backupCancel = true; }, true);
        // section 34: a newer release next to this launcher updates the install (Install in place); an install newer than
        // this launcher: PLAY off (the status says which launcher to start)
        else if (!gameStarted && UpdateTarget() != null) Button(big, L.T("ui.btn_update", "UPDATE"), "gold", 24, DoInstall, !busy && InstallSource() != null);
        else if (m != null && m.NewerInstalled) Button(big, L.T("ui.btn_play", "PLAY"), "green", 26, DoPlay, false);
        // the update check (section 37): a newer release on GitHub makes the big button UPDATE for good; its arrow (right
        // end) and hover open the rising menu with PLAY directly above it (user 2026-12-05); the hint keeps clear of it (above)
        else if (menuUpdate) {
            ws.Add(new W { R = big, Text = L.T("ui.btn_update", "UPDATE"), Style = "gold", Size = 24, Click = DoUpdateNow, Tag = "update" });
            ws.Add(new W { R = PlayMenu.ArrowOf(big, X(30), S), Kind = 3, Text = "▲", Tag = "arrow", Click = () => { playMenu.Arrow(); MenuLog(); Invalidate(); } });
            if (playMenu.Open) ws.Add(new W { R = PlayMenu.Above(big), Text = L.T("ui.btn_play", "PLAY"), Style = "green", Size = 26, Click = DoMenuPlay, Tag = "menuplay" });
        }
        else if (installed) Button(big, gameStarted ? L.T("ui.btn_close", "Close") : L.T("ui.btn_play", "PLAY"), gameStarted ? "gold" : "green", 26,
                                  gameStarted ? (Action)Close : DoPlay, !busy || gameStarted);   // the started game's "Close" stays yellow
        else Button(big, update ? L.T("ui.btn_update", "UPDATE") : L.T("ui.btn_install", "INSTALL"), "gold", 24, DoInstall, canInstall && !busy);
        // the link icons (user 2026-12-13): Steam (the author's other mods) - Discord - GitHub - Ko-fi, in a row at the
        // picture's lower left just above the panel; a hover text on each (drawn last, PaintLinkTip); always clickable
        // (a page in the browser changes nothing here). Added after the buttons: "window shows" keeps its order
        float ix = 24, iy = 248 - 8 - LinkIconH;
        foreach (var li in new[] {
                     new[] { "steam", L.T("ui.link_steam", "Other mods by Cyber"), Product.SteamModsUrl },
                     new[] { "discord", L.T("ui.link_discord", "Stonehearth Expanded Discord"), Product.DiscordUrl },
                     new[] { "github", L.T("ui.link_github", "Stonehearth Expanded on GitHub"), Product.GitHubUrl },
                     new[] { "kofi", L.T("ui.link_kofi", "Support the Project on Ko-fi"), Product.KofiUrl } }) {
            string tip = li[1], url = li[2];
            ws.Add(new W { Kind = 6, R = Rc(ix, iy, LinkIconW, LinkIconH), Icon = li[0], Text = tip, Click = () => OpenLink(tip, url) });
            ix += LinkIconW + 6;
        }
    }
    // the tile: the game's grey button art (50 x 50: 3 px black, 5 px rim, the face; at the bottom 5 px rim, 5 px ledge, 3 px
    // black), 5 taller than wide so its face is square and the frame even around the logo (user 2026-12-13: "the border
    // should be centered around the icon")
    const float LinkIconW = 46, LinkIconH = 51;
    // a link icon's page in the browser (as the update page: an elevated launcher opens none, it names the page)
    void OpenLink(string what, string url) {
        Log.W("link: " + what + ": " + url);
        if (Elevation.Elevated()) { Log.W("elevated (run as administrator): no browser for the link"); ShowMessage(what, L.F("ui.link_elevated", "Running as administrator, so no browser was opened. The page: {0}", url), () => Go(Page.Main)); return; }
        if (TestNoBrowser()) { Log.W("link: TEST: browser not opened (SHEXP_TEST_NO_BROWSER): " + url); return; }
        try { LetOthersUp(); Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
        catch (Exception e) { Log.W("link: browser: " + e.Message); ShowMessage(what, L.F("ui.link_failed", "Could not open the browser ({0}). The page: {1}", e.Message, url), () => Go(Page.Main)); }
    }
    // the hovered link icon's text: a dark box with the panels' beige rim, above the icon (kept inside the window)
    void PaintLinkTip(Graphics g, W w) {
        using (var f = new Font(A.Body ?? FontFamily.GenericSansSerif, X(12), GraphicsUnit.Pixel)) {
            var sz = g.MeasureString(w.Text, f);
            float pad = X(7), bw = sz.Width + 2 * pad + X(4), bh = X(26);
            float bx = Math.Min(w.R.X, ClientSize.Width - X(10) - bw), by = w.R.Y - bh - X(5);
            var box = new RectangleF(bx, by, bw, bh);
            using (var b = new SolidBrush(Color.FromArgb(240, 34, 28, 24))) g.FillRectangle(b, box);
            using (var p = new Pen(Color.FromArgb(0xC8, 0xBC, 0xA4), X(1.2f))) g.DrawRectangle(p, box.X, box.Y, box.Width, box.Height);
            Draw.Text(g, w.Text, A.Body, X(12), Color.White, Color.FromArgb(220, 0, 0, 0), new RectangleF(box.X + pad, box.Y, box.Width - 2 * pad, box.Height), 0, true, X(2.4f), true);
        }
    }
    // the progress well: a share of the work while a save backup runs, else the moving bar (work of unknown length)
    void ProgressBar(Graphics g, RectangleF track) {
        Draw.NineSlice(g, A.Well, track, 11, 7, 14, 7, S * 0.6f);
        float pf = progressFrac;
        RectangleF fill;
        if (pf >= 0) fill = new RectangleF(track.X + X(3), track.Y + X(3), (track.Width - X(6)) * Math.Min(1f, pf), track.Height - X(6));
        else {
            float seg = track.Width * 0.22f, x = track.X + ((animT * 0.45f) % 1.3f - 0.22f) * track.Width;
            fill = RectangleF.Intersect(new RectangleF(x, track.Y + X(3), seg, track.Height - X(6)), new RectangleF(track.X + X(3), track.Y, track.Width - X(6), track.Height));
        }
        if (fill.Width > 0) using (var b = new LinearGradientBrush(new RectangleF(fill.X, fill.Y - 1, fill.Width + 1, fill.Height + 2), Color.FromArgb(0xFF, 0xE1, 0x56), Color.FromArgb(0xE8, 0x8A, 0x1E), 90f)) g.FillRectangle(b, fill);
    }

    // Settings scrolls (user 2026-12-06: "a scrollbar in settings"; the Mods are a section of it, no page of their own):
    // the versions under the header and the footer buttons stay, the rows between them scroll (mouse wheel, the
    // scrollbar at the right, Page Up / Down, Up / Down, Home / End)
    float setScroll, setScrollMax;                 // layout units
    RectangleF setViewPx, setBarPx, setThumbPx;    // this paint's scrolled part, scrollbar, thumb (pixels)
    bool setDrag; float setDragY0, setDragScroll0;  // the thumb is being dragged (from mouse y, scroll)
    const float SetStep = 42;                      // a wheel notch / an arrow key: one settings row
    void PaintSettings(Graphics g) {
        // the launcher's size (user, beta 2 play test L8), inside the window frame (its bottom ledge: 16 units)
        var win = Rc(12, 10, LW - 24, LH - 26);
        float y = Window(g, L.T("ui.settings_title", "Settings"), win) / S, x0 = 56, x1 = LW - 56;
        // (no close of its own: Back returns; the window's red X closes the launcher)
        // both versions right under the header (L8)
        // (the display name, and here also the machine version for support: "Beta 3 (1.0.0-beta3)")
        Body(g, LauncherVersionText(true) + "      " + ExpandedVersionText(true), Rc(x0, y - 4, x1 - x0, 16), 10.5f, VersionInk, true);
        rows.Add(LauncherVersionText(true)); rows.Add(ExpandedVersionText(true));
        y += 18;
        float by = LH - 16 - 4 - 12 - 38 - 8;   // the footer buttons (the footer line below stays clear of the panel's bottom edge)
        float viewTop = y - 4, viewBottom = by - 6;
        setViewPx = Rc(20, viewTop, LW - 40, viewBottom - viewTop);
        setScroll = Math.Max(0, Math.Min(setScroll, setScrollMax));
        int firstScrolled = ws.Count;
        var clipState = g.Save(); g.SetClip(setViewPx);
        oy = -setScroll;   // (Rc moves everything up by the scroll)
        SettingsRows(g, ref y, x0, x1);
        oy = 0; g.Restore(clipState);
        for (int i = firstScrolled; i < ws.Count; i++) ws[i].Clip = setViewPx;
        float max = Math.Max(0, y + 4 - viewBottom);
        if (Math.Abs(max - setScrollMax) > 0.01f) {   // (the rows' height changed, or the first paint)
            setScrollMax = max;
            if (setScroll > max) { setScroll = max; Invalidate(); }
        }
        if (setScrollMax > 0) {   // the scrollbar: right of the rows, inside the panel's rim
            setBarPx = Rc(LW - 12 - 9 - 16, viewTop, 12, viewBottom - viewTop);
            float viewH = viewBottom - viewTop, thumbH = Math.Max(28, viewH * viewH / (viewH + setScrollMax));
            setThumbPx = Rc(LW - 12 - 9 - 16, viewTop + (viewH - thumbH) * setScroll / setScrollMax, 12, thumbH);
            ws.Add(new W { Kind = 4, R = setBarPx, Tag = "scrollbar" });
        } else setBarPx = setThumbPx = RectangleF.Empty;
        if (logShown || logScrollBy != null) { Log.W("window settings scroll: " + ScrollText() + (logScrollBy != null ? ", by " + logScrollBy : "")); logScrollBy = null; }
        // the buttons (user, L8): Uninstall far left, Saves & backups, Repair (yellow) where Saves & backups was, Back grey
        Button(Rc(x0 - 26, by, 120, 38), L.T("ui.btn_uninstall", "Uninstall…"), "red", 14, () => Go(Page.Uninstall), !busy);
        // the backups, their folder (Change… / Default), the game folder; "Saves & backups…" so the backup folder is easy to
        // find (coordinator 2026-11-23)
        Button(Rc(x0 + 102, by, 176, 38), L.T("ui.btn_saves", "Saves & backups…"), "grey", 14, () => Go(Page.Saves), !busy);
        Button(Rc(x0 + 286, by, 110, 38), L.T("ui.btn_repair", "Repair"), "gold", 14, DoRepair, !busy);
        Button(Rc(x1 + 26 - 110, by, 110, 38), L.T("ui.btn_back", "Back"), "grey", 16, () => Go(Page.Main), true);
        Body(g, L.T("ui.not_affiliated", "Not affiliated with or endorsed by Radiant Entertainment or Riot Games."), Rc(x0 - 26, by + 40, x1 - x0 + 52, 13), 9.5f, Color.FromArgb(0xB0, 0xA8, 0x98), true);
        LanguageList();   // (open: over everything else)
    }
    static readonly System.Globalization.CultureInfo Inv = System.Globalization.CultureInfo.InvariantCulture;
    string ScrollText() {
        return setScroll.ToString("0", Inv) + " of " + setScrollMax.ToString("0", Inv) +
               (setScrollMax > 0 ? " (bar " + ((setBarPx.X + setBarPx.Width / 2) / S).ToString("0.#", Inv) + "," + (setBarPx.Top / S).ToString("0.#", Inv) + "-" + (setBarPx.Bottom / S).ToString("0.#", Inv) +
                                   ", thumb " + (setThumbPx.Top / S).ToString("0.#", Inv) + "-" + (setThumbPx.Bottom / S).ToString("0.#", Inv) + ")" : " (no scrollbar)");
    }
    void ScrollTo(float v, string how) {
        v = Math.Max(0, Math.Min(setScrollMax, v));
        if (Math.Abs(v - setScroll) < 0.01f) return;
        setScroll = v; hover = pressed = null;
        if (!setDrag) logScrollBy = how;
        Invalidate();
    }
    string logScrollBy;   // the next paint logs the new scroll (after the paint: the thumb's new place)
    // the rows of Settings, in the scrolled part (y: unscrolled layout units)
    void SettingsRows(Graphics g, ref float y, float x0, float x1) {
        Check(ref y, L.T("ui.set_auto_close", "Close the launcher when the game is ready"), m.S.AutoClose, v => { m.S.AutoClose = v; SaveSettings(); });
        Check(ref y, L.T("ui.set_start_steam", "Start Steam if it is not running"), m.S.StartSteam, v => { m.S.StartSteam = v; SaveSettings(); });
        string note; m.S.SegmentHeapWanted(out note);
        // On green, Off red, Auto as it was (user, L3)
        Button(Rc(x1 - 104, y + 2, 104, 32), m.S.SegmentHeap == "off" ? L.T("ui.btn_off", "Off") : m.S.SegmentHeap == "on" ? L.T("ui.btn_on", "On") : L.T("ui.btn_auto", "Auto"),
               m.S.SegmentHeap == "off" ? "red" : m.S.SegmentHeap == "on" ? "green" : "grey", 13, () => {
            m.S.SegmentHeap = m.S.SegmentHeap == "auto" ? "on" : m.S.SegmentHeap == "on" ? "off" : "auto"; SaveSettings();
        }, !busy);
        // Smart App Control in evaluation mode: on (decision 5); every start re-checks and puts the stock exe back if it enforces
        string desc = note ?? (m.S.SegmentHeap != "off" && SegHeap.SmartAppControl() == 2 ? L.T("ui.set_lowmem_sac_eval", "Smart App Control in evaluation: undone if it turns on")
                                                                                         : L.T("ui.set_lowmem_desc", "PLAY starts a lower-memory copy of Stonehearth.exe"));
        OptionRow(g, ref y, L.T("ui.set_lowmem", "Lower memory use"), desc, 400,
                  note != null ? Color.FromArgb(0xFF, 0xC0, 0x80) : (Color?)null);
        // Steam's Play button (S2): "Set it for me" writes the launch option into Steam's settings (user 2026-11-23,
        // SteamConfig.cs), "Remove" puts back what it changed; "Copy" for doing it by hand
        string playButton = L.T("ui.steam_play_title", "Steam's Play button");
        Button(Rc(x1 - 76, y + 2, 76, 32), L.T("ui.btn_copy", "Copy"), "grey", 13, () => {
            // the clipboard can be held by another program (ExternalException): said, never a crash (review item 11)
            try { Clipboard.SetText(ctx.LaunchOptionText(m)); }
            catch (Exception e) { ShowMessage(playButton, L.F("ui.copy_failed", "Could not copy to the clipboard ({0}). Type this into Steam's launch options instead:", e.Message) + "\n\n" + ctx.LaunchOptionText(m), () => Go(Page.Settings)); return; }
            ShowMessage(playButton, L.T("ui.copied", "Copied. In Steam: right-click Stonehearth → Properties → General → Launch options, paste it there.") + "\n\n" + ctx.LaunchOptionText(m) +
                "\n\n" + L.T("ui.copied_after", "Steam's Play button then starts Stonehearth through this launcher. Remove the text again before you uninstall Stonehearth Expanded."), () => Go(Page.Settings));
        }, !Platform.IsWine);   // Wine / Proton: a Windows path in Linux Steam's launch options breaks its Play (Platform.cs)
        if (launchOptOurs) Button(Rc(x1 - 76 - 8 - 118, y + 2, 118, 32), L.T("ui.btn_remove", "Remove"), "grey", 13, () => DoLaunchOptionRemove(() => Go(Page.Settings)), !busy);
        else Button(Rc(x1 - 76 - 8 - 118, y + 2, 118, 32), L.T("ui.btn_set_for_me", "Set it for me"), "grey", 13, () => DoLaunchOptionSet(() => Go(Page.Settings)), !busy && m.Installed && launchOptStatus != "set" && !Platform.IsWine);
        string los = Platform.IsWine && !launchOptOurs ? L.T("ui.lo_wine", "Not needed under Wine / Proton: Steam's Play starts Expanded")
                   : launchOptStatus == "set" ? L.T("ui.lo_set", "Set: starts the game through this launcher")
                   : launchOptStatus == "set for some accounts" ? L.T("ui.lo_some", "Set for some of your Steam accounts")
                   : launchOptStatus == "set by something else" ? L.T("ui.lo_other", "Set by another tool (left as it is)")
                   : launchOptStatus == "no Steam account has Stonehearth" ? L.T("ui.lo_no_account", "Not set (Stonehearth not in Steam's settings)")
                   : L.T("ui.lo_not_set", "Not set: Steam starts Expanded without this launcher");
        OptionRow(g, ref y, playButton, los, 250);
        // the game folder (user 2026-11-23: here, not on the main page): read only, with Open folder. The player's Settings
        // has the room (no Fixes row); dev builds show it in the footer line instead
        if (PlayerUi) {
            Button(Rc(x1 - 130, y + 2, 130, 32), L.T("ui.btn_open_folder", "Open folder"), "grey", 13, () => OpenGameFolder(), true);
            OptionRow(g, ref y, L.T("ui.set_game_folder", "Game folder"), m.Game, 330);
        }
        if (!PlayerUi) {   // dev builds only (see PlayerUi; developer texts, English only)
        string user = Path.Combine(m.Game, "x64", "stonehearth_expanded", "features.user.ini");
        bool custom = File.Exists(user);
        Button(Rc(x1 - 230, y + 2, 110, 32), "Edit…", "grey", 13, () => {
            try {
                if (!File.Exists(user)) Fs.WriteAllText(user, "# Your changes to features.ini (read after it). One switch per line, for example:\r\n# mh_early=1\r\n");
                // its own working folder: Notepad left open would otherwise hold stonehearth_expanded\ (review item 6)
                LetOthersUp(); Process.Start(new ProcessStartInfo(SysExe.Notepad, GameStarter.Q(user)) { UseShellExecute = false, WorkingDirectory = Path.GetTempPath() });
            } catch (Exception e) { ShowMessage("Fixes", "Could not open features.user.ini: " + e.Message, () => Go(Page.Settings)); }
            Invalidate();
        }, !busy);
        Button(Rc(x1 - 114, y + 2, 114, 32), "Recommended", "grey", 13, () => {
            try { Fs.Delete(user); } catch (Exception e) { ShowMessage("Fixes", "Could not remove features.user.ini: " + e.Message, () => Go(Page.Settings)); }
            Invalidate();
        }, custom && !busy);
        OptionRow(g, ref y, "Fixes", custom ? "Custom: your changes in features.user.ini" : "The tested, recommended set", 260);
        }
        // the desktop shortcut (user, L6: asked at install AND here): our shortcut is there or not; Create (again) makes it
        Button(Rc(x1 - 210, y + 2, 210, 32), haveShortcut ? L.T("ui.btn_shortcut_again", "Create it again") : L.T("ui.btn_shortcut_create", "Create desktop shortcut"), "grey", 13, DoCreateShortcut, !busy && m.Installed);
        OptionRow(g, ref y, L.T("ui.set_shortcut", "Desktop shortcut"), haveShortcut ? L.T("ui.set_shortcut_on", "On your desktop: \"Stonehearth Expanded\" starts this launcher") : L.T("ui.set_shortcut_off", "Not on your desktop"), 300);
        // one line in the 488 units next to the box (the OPENSSL_ia32cap name is in README / CREDITS)
        Check(ref y, L.T("ui.set_openssl", "Play without Expanded: use the community start-up crash fix"), m.S.OpensslFixInStock, v => { m.S.OpensslFixInStock = v; SaveSettings(); });
        // the launcher's language (release item 13): a dropdown (user 2026-12-06) and Request… for a new one
        LanguageRow(g, ref y, x1);
        // ACE and the 4 Workshop mods (user 2026-12-06: in Settings, "with the 5 below it", not their own page)
        y += 6;
        ModsSection(g, ref y, x0, x1);
    }
    // Settings -> Language (user 2026-12-06: a dropdown): Automatic (Windows' language when the launcher has it), English
    // and each language file the exe has (L.Available: a new file shows up on its own), each by its own name in its own
    // font; the game's texts are the game's (its own language setting). The list's last entry, Request Translation (user
    // 2026-12-06), asks for a new one on GitHub; the setting stays as it is
    List<string> langOrder;      // this paint's list: auto, en, the language files
    string langCur;              // the setting the dropdown shows
    RectangleF langDropPx;       // the dropdown (pixels): the list opens under it (or over it near the window's bottom)
    bool langListOpen;
    static string LangLabel(string code) { return code == L.Auto ? L.T("ui.lang_auto", "Automatic") : L.NameOf(code); }
    void LanguageRow(Graphics g, ref float y, float x1) {
        langOrder = new List<string> { L.Auto }; langOrder.AddRange(L.Available().Select(kv => kv.Key));
        langCur = langOrder.Contains(L.Setting) ? L.Setting : L.Auto;
        var drop = new W { R = Rc(x1 - 150, y + 2, 150, 32), Text = LangLabel(langCur), Style = "grey", Size = 13, Tag = "drop", Enabled = !busy };
        drop.Click = () => { langListOpen = !langListOpen; LogLanguageList(); Invalidate(); };
        ws.Add(drop); langDropPx = drop.R;
        string desc = langCur == L.Auto ? L.F("ui.lang_auto_desc", "Follows Windows: {0} now (the game has its own setting)", L.NameOf(L.AutoCode()))
                                        : L.T("ui.lang_fixed_desc", "The launcher's texts (the game has its own setting)");
        OptionRow(g, ref y, L.T("ui.set_language", "Language"), desc, 330);
    }
    static string RequestLabel { get { return L.T("ui.lang_request", "Request Translation"); } }
    void LogLanguageList() { Log.W("window: language list " + (langListOpen && langOrder != null ? "open: " + string.Join(" | ", langOrder.Select(LangLabel)) + " | " + RequestLabel : "closed")); }
    void CloseLanguageList() { if (!langListOpen) return; langListOpen = false; LogLanguageList(); Invalidate(); }
    // the open list: over everything else, not clipped by the scrolled part
    void LanguageList() {
        if (!langListOpen || langOrder == null) return;
        if (!setViewPx.Contains(new PointF(langDropPx.X + langDropPx.Width / 2, langDropPx.Y + langDropPx.Height / 2))) { langListOpen = false; LogLanguageList(); return; }
        // (wider than the dropdown when Request Translation needs it: it grows to the left, the right edges stay in line)
        float ih = X(28), h = ih * (langOrder.Count + 1) + X(12), listTop = langDropPx.Bottom + X(2), pw = Math.Max(langDropPx.Width, X(190));
        if (listTop + h > ClientSize.Height - X(20)) listTop = langDropPx.Top - X(2) - h;
        var panel = new RectangleF(langDropPx.Right - pw, listTop, pw, h);
        ws.Add(new W { Kind = 5, R = panel, Tag = "langlist" });   // (a click on its rim does nothing)
        for (int i = 0; i < langOrder.Count; i++) {
            string code = langOrder[i];
            var it = new W { R = new RectangleF(panel.X + X(4), panel.Y + X(4) + i * ih, panel.Width - X(8), ih), Text = LangLabel(code), Style = "list", Size = 12.5f,
                             Tag = "langitem", Checked = code == langCur, Font = L.BodyFontOf(code), Enabled = !busy };
            it.Click = () => PickLanguage(code);
            ws.Add(it);
        }
        // the last entry, under a thin line: Request Translation (the pop-up first; the language stays as it is)
        var req = new W { R = new RectangleF(panel.X + X(4), panel.Y + X(8) + langOrder.Count * ih, panel.Width - X(8), ih), Text = RequestLabel, Style = "listreq", Size = 12f,
                          Tag = "langitem", Enabled = !busy };
        req.Click = AskLanguageRequest;
        ws.Add(req);
    }
    void PickLanguage(string code) {
        langListOpen = false; LogLanguageList();
        if (code != langCur) {
            m.S.Language = code; SaveSettings();
            L.Use(code);
            ComputeStatus();
            try { modsView = WorkshopMods.Read(m); } catch (Exception e) { modsView = null; Log.W("mods: the state is unreadable: " + e.Message); }   // (its texts in the new language)
        }
        logShown = true;   // the page in the new language goes into the log too
        Invalidate();
    }
    // Request Translation (user 2026-12-06): first the pop-up (for the launcher only; an existing request gets a
    // reaction instead), then GitHub's new-issue page with the language request template
    // (.github\ISSUE_TEMPLATE\language_request.md, label accessibility); Cancel (also Enter) changes nothing
    void AskLanguageRequest() {
        CloseLanguageList();
        ShowAsk(L.T("ui.lang_req_title", "Request a translation"),
                L.T("ui.lang_req_text", "Translations are for the launcher only. If your language is already requested, please react to the existing post instead.") + "\n\n" +
                L.T("ui.lang_req_how", "Continue opens a new GitHub issue in your browser."),
                L.T("ui.btn_cancel", "Cancel"), () => Go(Page.Settings),
                new W { Text = L.T("ui.btn_continue", "Continue"), Style = "blue", Click = () => { Go(Page.Settings); OpenLanguageRequest(); } });
    }
    public static string LanguageRequestUrl() {
        return Product.GitHubUrl + "/issues/new?template=language_request.md&title=" + Uri.EscapeDataString("Language request: ");
    }
    void OpenLanguageRequest() {
        string url = LanguageRequestUrl(), title = L.T("ui.lang_req_title", "Request a translation");
        Log.W("language request: GitHub new-issue page: " + url);
        // an elevated launcher opens no browser (it would run as administrator, M2): the page is named instead
        if (Elevation.Elevated()) { Log.W("elevated (run as administrator): no browser for the language request"); ShowMessage(title, L.F("ui.lang_req_elevated", "Running as administrator, so no browser was opened. Ask for it at {0}", Product.GitHubUrl + "/issues"), () => Go(Page.Settings)); return; }
        if (TestNoBrowser()) { Log.W("language request: TEST: browser not opened (SHEXP_TEST_NO_BROWSER): " + url); return; }
        try { LetOthersUp(); Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
        catch (Exception e) { Log.W("language request: browser: " + e.Message); ShowMessage(title, L.F("ui.lang_req_failed", "Could not open the browser ({0}). Ask for it at {1}", e.Message, Product.GitHubUrl + "/issues"), () => Go(Page.Settings)); }
    }
    // Settings -> Create desktop shortcut (L6; the install's question has the same): made, or made again over ours
    void DoCreateShortcut() {
        string title = L.T("ui.shortcut_title", "Desktop shortcut");
        try { AppContext_.CreateShortcut(m); ShowMessage(title, L.T("ui.shortcut_made", "The desktop shortcut \"Stonehearth Expanded\" is made. It starts this launcher."), () => Go(Page.Settings)); }
        catch (Exception e) { ShowMessage(title, L.F("ui.shortcut_failed", "Could not make the desktop shortcut: {0}", e.Message), () => Go(Page.Settings)); }
    }
    // Settings -> Open folder: the game folder in Explorer (tests: logged, not opened)
    void OpenGameFolder() {
        if (TestNoBrowser()) { Log.W("settings: TEST: Explorer not opened (SHEXP_TEST_NO_BROWSER): " + m.Game); return; }
        try { LetOthersUp(); Process.Start(SysExe.Explorer, GameStarter.Q(m.Game)); }
        catch (Exception e) { ShowMessage(L.T("ui.settings_title", "Settings"), L.F("ui.open_failed", "Could not open {0}: {1}", WrapPath(m.Game), e.Message), () => Go(Page.Settings)); }
    }

    void PaintReport(Graphics g) {
        var win = Rc(56, 70, LW - 112, 300);
        float y = Window(g, L.T("ui.report_title", "Bug report"), win) / S, x0 = 76, x1 = LW - 76;
        AddClose(Rc(LW - 56 - 42, 75, 33, 33), () => Go(Page.Main));
        float by = 70 + 300 - 56;
        if (reportPath == null && reportPlan == null) {
            Body(g, L.T("ui.report_intro", "Collects the launcher and game logs, game settings and basic PC specs, with user, folder, town, hearthling and Steam names removed. You see everything before it is saved. The zip is saved in the game folder (stonehearth_expanded\\bug_reports, the last 3 are kept) and your browser opens a new GitHub bug report. The launcher sends nothing itself."), Rc(x0, y, x1 - x0, 100), 12.5f);
            y += 106;
            // only the crash dumps of the report's runs or the last 24 hours (BugReport.ReportDumps), with their times; none:
            // no tick box (1.1: a two-day-old dump once filled a sleeping bug's zip). Listed again every few seconds.
            if (reportDumps == null || (DateTime.Now - reportDumpsAt).TotalSeconds > 5) {
                try { reportDumps = BugReport.ReportDumps(m.Game); } catch (Exception e) { Log.W("bug report: crash dumps not listed: " + e.Message); reportDumps = new List<FileInfo>(); }
                reportDumpsAt = DateTime.Now;
            }
            if (reportDumps.Count > 0) {
                Check(ref y, L.N("ui.report_dumps_recent", "Include the crash dump below (it can contain game memory)", "Include the {0} crash dumps below (they can contain game memory)", reportDumps.Count),
                      withDumps, v => withDumps = v, x0);
                Body(g, L.F("ui.report_dumps_when", "Written {0} (during the runs in this report or the last 24 hours)", string.Join(", ", reportDumps.Select(BugReport.When))),
                     Rc(x0 + 34, y - 4, x1 - x0 - 34, 24), 11f);
            }
            else Body(g, L.T("ui.report_no_recent_dumps", "No crash dump from these runs or the last 24 hours, so none goes in."), Rc(x0, y, x1 - x0, 24), 11.5f);
            y += reportDumps.Count > 0 ? 22 : 26;
            // an attached save (optional): off until the player ticks it; which one is chosen on the next page
            if (reportSaves == null || (DateTime.Now - reportSavesAt).TotalSeconds > 10) {
                try { reportSaves = BugReport.Saves(m.Game); } catch (Exception e) { Log.W("bug report: saves not listed: " + e.Message); reportSaves = new List<BugReport.SaveInfo>(); }
                reportSavesAt = DateTime.Now;
            }
            if (reportSaves.Count > 0)
                Check(ref y, L.T("ui.report_save_check", "Attach a save? (optional; names in it are not removed)"), withSave, v => { withSave = v; reportSaveIdx = 0; }, x0);
            Button(Rc(x1 - 170, by, 170, 40), L.T("ui.btn_preview", "Preview"), "gold", 16, DoReportPreview, !busy);
        } else if (reportPath == null) {
            // the preview (pre-beta idea 4): what goes in, after redaction; nothing is written yet
            var p = reportPlan; int dumps = withDumps ? p.Dumps.Count : 0;
            string what = L.T("ui.report_what", "What goes in, names and paths already removed:") + "\n" +
                          L.N("ui.report_files", "{0} files, {1} KB of logs and settings", "{0} files, {1} KB of logs and settings", p.Texts.Count, Math.Max(1, p.TextBytes / 1024)) +
                          (dumps > 0 ? L.N("ui.report_dumps_fit", ", and {0} crash dump if it fits in GitHub's 25 MB limit", ", and up to {0} crash dumps, as many as fit in GitHub's 25 MB limit", dumps) : L.T("ui.report_no_dumps", ", no crash dumps")) + ".\n" +
                          L.F("ui.report_removed", "Removed: {0} paths and user / folder names, {1} town, hearthling and Steam names.", p.Removed.Paths, p.Removed.Names) + "\n" +
                          (p.Errors.Count == 0 ? L.T("ui.report_errors_none", "Script errors in the game log: none.")
                                               : L.N("ui.report_errors", "Script errors in the game log: {0} kind(s), {1} in all.", "Script errors in the game log: {0} kind(s), {1} in all.", p.Errors.Count, p.Errors.Sum(e => e.Count)));
            var sv = ReportSave();
            if (sv != null) what += "\n" + L.F("ui.report_save_line", "Save: {0}, in its own zip. Its town, hearthling and Steam names are NOT removed.", SaveText(sv));
            Body(g, what, Rc(x0, y, x1 - x0, sv != null ? 118 : 96), 12f);
            if (p.Notes.Count > 0) Body(g, string.Join("\n", p.Notes.Take(2)), Rc(x0, y + (sv != null ? 122 : 100), x1 - x0, sv != null ? 58 : 80), 10.5f, Color.FromArgb(0xFF, 0xC0, 0x80));
            if (sv != null && reportSaves.Count > 1)
                Button(Rc(x0 + 246, by, 124, 40), L.T("ui.btn_other_save", "Other save"), "grey", 14, () => { reportSaveIdx = (reportSaveIdx + 1) % reportSaves.Count; Log.W("bug report: save chosen: " + reportSaves[reportSaveIdx].Folder); Invalidate(); }, !busy);
            Button(Rc(x0, by, 130, 40), L.T("ui.btn_look_inside", "Look inside"), "grey", 14, LookInside, !busy);
            Button(Rc(x0 + 138, by, 100, 40), L.T("ui.btn_back", "Back"), "grey", 14, () => { reportPlan = null; Go(Page.Report); }, !busy);
            Button(Rc(x1 - 190, by, 190, 40), L.T("ui.btn_save_github", "Save + GitHub"), "gold", 16, DoReportSave, !busy);
        } else {
            // (Wine / Proton: the Linux path, the one the player's file manager shows; Platform.Shown)
            // (issue 9: GitHub takes up to 25 MB; a crash dump that did not fit is named with its folder, never in the issue)
            var sv = reportSaved; var left = sv != null ? sv.DumpsLeft : new List<FileInfo>();
            string leftOut = left.Count == 0 ? "" : "\n" + L.N("ui.report_dumps_left",
                "Left out to stay under GitHub's 25 MB limit: {0} crash dump ({1}). It stays in {2}. Send it only if we ask.",
                "Left out to stay under GitHub's 25 MB limit: {0} crash dumps ({1}). They stay in {2}. Send them only if we ask.",
                left.Count, string.Join("; ", left.Select(d => d.Name + ", " + BugReport.Mb(d.Length))), Platform.Shown(left[0].DirectoryName));
            string saveLine = sv == null || sv.SaveZip == null ? "" : "\n" + (sv.SaveBytes > 25L * 1000 * 1000
                ? L.F("ui.report_save_big", "Your save: {0} ({1}). It is over GitHub's 25 MB limit, so keep it in case we ask for it another way.", Path.GetFileName(sv.SaveZip), BugReport.Mb(sv.SaveBytes))
                : L.F("ui.report_save_saved", "Your save: {0} ({1}), next to it. Drag it in too.", Path.GetFileName(sv.SaveZip), BugReport.Mb(sv.SaveBytes)));
            Body(g, L.F("ui.report_saved", "Saved: {0}", Platform.Shown(reportPath) + (sv != null ? " (" + BugReport.Mb(sv.Bytes) + ")" : "")) + leftOut + saveLine + "\n\n" +
                    L.T("ui.report_saved_next", "A new GitHub bug report is open in your browser (needs a free GitHub account). Describe what happened, then drag the zip into its text box. \"Show the file\" opens its folder with the zip selected."),
                 Rc(x0, y, x1 - x0, by - 8 - y), left.Count > 0 || saveLine.Length > 0 ? 11.5f : 12.5f);
            Button(Rc(x0, 70 + 300 - 56, 130, 40), L.T("ui.btn_show_file", "Show the file"), "grey", 14, () => { LetOthersUp(); Process.Start(SysExe.Explorer, "/select," + GameStarter.Q(reportPath)); }, true);
            Button(Rc(x0 + 138, 70 + 300 - 56, 150, 40), L.T("ui.btn_open_github", "Open GitHub"), "grey", 14, OpenIssuePage, true);
            Button(Rc(x1 - 110, 70 + 300 - 56, 110, 40), L.T("ui.btn_back", "Back"), "gold", 16, () => { reportPath = null; reportPlan = null; Go(Page.Main); }, true);
        }
    }

    void PaintUninstall(Graphics g) {
        var win = Rc(56, 60, LW - 112, 320);
        float y = Window(g, L.T("ui.uninstall_title", "Uninstall Stonehearth Expanded"), win) / S, x0 = 76, x1 = LW - 76;
        AddClose(Rc(LW - 56 - 42, 65, 33, 33), () => Go(Page.Settings));
        Body(g, L.T("ui.uninstall_intro", "Every game file goes back to stock (checked byte for byte). All Stonehearth Expanded files are removed, including the launcher. Your saves are not touched."), Rc(x0, y, x1 - x0, 80), 12.5f);
        y += 86;
        Check(ref y, L.T("ui.uninstall_keep_logs", "Keep the logs for a bug report (stonehearth_expanded\\logs)"), keepLogs, v => keepLogs = v, x0);
        if (launchOptOurs) Body(g, L.T("ui.uninstall_lo_ours", "The Steam launch option set by \"Set it for me\" is put back too (Steam must be closed for that)."), Rc(x0, y + 2, x1 - x0, 36), 11.5f, Color.FromArgb(0xFF, 0xC0, 0x80));
        else if (launchOptSet) Body(g, L.T("ui.uninstall_lo_other", "Also remove the Stonehearth launch option in Steam afterwards, or Steam's Play will fail."), Rc(x0, y + 2, x1 - x0, 36), 11.5f, Color.FromArgb(0xFF, 0xC0, 0x80));
        Button(Rc(x0, 60 + 320 - 58, 150, 40), L.T("ui.btn_uninstall_now", "Uninstall"), "red", 16, DoUninstall, !busy);
        Button(Rc(x1 - 110, 60 + 320 - 58, 110, 40), L.T("ui.btn_cancel", "Cancel"), "grey", 15, () => Go(Page.Settings), !busy);
    }

    void PaintMessage(Graphics g) {
        var win = Rc(56, 50, LW - 112, 340);
        float y = Window(g, msgTitle ?? Product.Name, win) / S;
        Body(g, msgText ?? "", Rc(76, y, LW - 152, 220), 12.5f);
        float bx = LW - 76;
        foreach (var b in (msgButtons ?? new List<W>()).AsEnumerable().Reverse()) {
            float w = Math.Max(110, b.Text.Length * 9 + 30);
            Button(Rc(bx - w, 50 + 340 - 58, w, 40), b.Text, b.Style, 15, b.Click, true);
            bx -= w + 10;
        }
    }

    void PaintFind(Graphics g) {
        var win = Rc(56, 110, LW - 112, 250);
        float y = Window(g, L.T("ui.find_title", "Where is Stonehearth?"), win) / S;
        Body(g, (Fs.DevGuard ? L.T("ui.find_not_found_dev", "Stonehearth (Steam) was not found (dev build: the live Steam library is not used).") : L.T("ui.find_not_found", "Stonehearth (Steam) was not found.")) +
                " " + L.T("ui.find_choose", "Choose the game folder: the one that holds x64\\Stonehearth.exe."), Rc(76, y, LW - 152, 90), 12.5f);
        Button(Rc(76, 110 + 250 - 58, 170, 40), L.T("ui.btn_choose_folder", "Choose folder…"), "gold", 15, ChooseFolder, true);
        Button(Rc(LW - 76 - 110, 110 + 250 - 58, 110, 40), L.T("ui.btn_close", "Close"), "grey", 15, Close, true);
    }

    // ------------------------------------------------------------------ widgets
    void Button(RectangleF r, string text, string style, float size, Action click, bool enabled) { ws.Add(new W { R = r, Text = text, Style = style, Size = size, Click = click, Enabled = enabled }); }
    void AddClose(RectangleF r, Action click, bool corner = false) {
        ws.Add(corner ? new W { R = r, Kind = 2, Click = click, Corner = true, Style = "warn", Text = "X", Size = 19 } : new W { R = r, Kind = 2, Click = click });
    }
    void Check(ref float y, string label, bool on, Action<bool> set, float x0 = 56) {
        var w = new W { Kind = 1, R = Rc(x0, y, LW - 2 * x0, 28), Text = label, Checked = on, Enabled = !busy };
        w.Click = () => { set(!w.Checked); Invalidate(); };
        ws.Add(w); y += 31;
    }
    void PaintWidget(Graphics g, W w) {
        if (!w.Clip.HasValue) { PaintWidgetIn(g, w); return; }
        if (!w.Clip.Value.IntersectsWith(w.R)) return;   // (scrolled out of view)
        var st = g.Save(); g.SetClip(w.Clip.Value);
        try { PaintWidgetIn(g, w); } finally { g.Restore(st); }
    }
    void PaintWidgetIn(Graphics g, W w) {
        bool hov = Same(w, hover) && w.Enabled, down = Same(w, pressed) && hov;
        if (w.Kind == 4) {   // Settings' scrollbar: a dark track, the thumb in the texts' beige (lighter under the mouse / dragged)
            using (var b = new SolidBrush(Color.FromArgb(120, 0, 0, 0))) FillRound(g, b, w.R, w.R.Width / 2);
            var th = new RectangleF(setThumbPx.X + X(2), setThumbPx.Y + X(2), setThumbPx.Width - X(4), setThumbPx.Height - X(4));
            using (var b = new SolidBrush(setDrag || hov ? Color.FromArgb(0xFF, 0xE1, 0x56) : Color.FromArgb(0xC8, 0xBC, 0xA4))) FillRound(g, b, th, th.Width / 2);
            return;
        }
        if (w.Kind == 5) {   // the open language list's panel
            using (var b = new SolidBrush(Color.FromArgb(245, 34, 28, 24))) g.FillRectangle(b, w.R);
            using (var p = new Pen(Color.FromArgb(0xC8, 0xBC, 0xA4), X(1.2f))) g.DrawRectangle(p, w.R.X, w.R.Y, w.R.Width, w.R.Height);
            return;
        }
        if (w.Style == "list" || w.Style == "listreq") {   // a language in the open list: its own name in its own font; the chosen one gold
            if (w.Style == "listreq") using (var p = new Pen(Color.FromArgb(110, 0xC8, 0xBC, 0xA4), X(1))) g.DrawLine(p, w.R.X + X(4), w.R.Y - X(2), w.R.Right - X(4), w.R.Y - X(2));
            if (hov) using (var b = new SolidBrush(Color.FromArgb(70, 255, 255, 255))) g.FillRectangle(b, w.R);
            Draw.Text(g, w.Text, w.Font ?? A.Body, X(w.Size), !w.Enabled ? Color.FromArgb(0x8A, 0x8A, 0x8A) : w.Checked ? Color.FromArgb(0xFF, 0xC0, 0x00) : hov ? Color.FromArgb(0xFF, 0xE1, 0x56) : w.Style == "listreq" ? Muted : Color.White,
                      Color.FromArgb(220, 0, 0, 0), new RectangleF(w.R.X + X(8), w.R.Y, w.R.Width - X(12), w.R.Height), 0, true, X(2.6f), true);
            return;
        }
        if (w.Kind == 6) {   // a link icon: the game's grey button art as a stone tile, the same for all four (user 2026-12-13:
                             // "all buttons the same color"; under the mouse only a light wash on its face), the logo on it
            Image tile; A.Buttons.TryGetValue("grey", out tile);
            var tr6 = down ? new RectangleF(w.R.X, w.R.Y + X(2), w.R.Width, w.R.Height - X(2)) : w.R;
            if (tile != null) Draw.NineSlice(g, tile, tr6, 9, 9, 13, 9, S);
            else using (var b = new SolidBrush(Color.FromArgb(0x9D, 0xA8, 0xB0))) g.FillRectangle(b, tr6);
            // the art's face (the darker square): 8 in from the top and sides, 13 up from the bottom (rim, ledge, black), at the tile's scale S
            var face = new RectangleF(tr6.X + 8 * S, tr6.Y + 8 * S, tr6.Width - 16 * S, tr6.Height - 21 * S);
            if (hov) using (var b = new SolidBrush(Color.FromArgb(35, 255, 255, 255))) g.FillRectangle(b, face);   // (the colour stays: a faint wash)
            Image logo; A.Links.TryGetValue(w.Icon ?? "", out logo);
            if (logo != null) {
                float side = (float)Math.Round(Math.Min(face.Width, face.Height) - 2 * X(2));   // centred on the face, 2 px of it all round
                var st = g.Save();
                g.InterpolationMode = InterpolationMode.HighQualityBicubic; g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.DrawImage(logo, new RectangleF((float)Math.Round(face.X + (face.Width - side) / 2), (float)Math.Round(face.Y + (face.Height - side) / 2), side, side));
                g.Restore(st);
            }
            return;
        }
        if (w.Kind == 3) {   // UPDATE's arrow (the rising PLAY menu): a small upward triangle at the button's right end, a thin line left of it
            using (var p = new Pen(Color.FromArgb(110, 0, 0, 0), X(1.2f))) g.DrawLine(p, w.R.X, w.R.Y + X(4), w.R.X, w.R.Bottom - X(4));
            float cx = w.R.X + w.R.Width / 2, cy = w.R.Y + w.R.Height / 2, s = X(7);
            var pts = new[] { new PointF(cx - s, cy + s * 0.55f), new PointF(cx + s, cy + s * 0.55f), new PointF(cx, cy - s * 0.75f) };
            using (var b = new SolidBrush(hov || playMenu.Open ? Color.FromArgb(0xFF, 0xE1, 0x56) : Color.White)) g.FillPolygon(b, pts);
            using (var p = new Pen(Color.FromArgb(230, 0, 0, 0), X(1.6f))) g.DrawPolygon(p, pts);
            return;
        }
        if (w.Kind == 2 && !w.Corner) {   // (the corner close is drawn below, as a button)
            if (A.Close != null) { var a = g.CompositingQuality; g.DrawImage(A.Close, w.R); if (hov) using (var b = new SolidBrush(Color.FromArgb(50, 255, 255, 255))) g.FillEllipse(b, w.R); }
            else Draw.Text(g, "✕", FontFamily.GenericSansSerif, X(18), Color.White, Color.Black, w.R, 1, true);
            return;
        }
        if (w.Kind == 1) {
            var box = new RectangleF(w.R.X, w.R.Y + (w.R.Height - X(25)) / 2, X(25), X(25));
            var img = w.Checked ? A.CheckOn : A.CheckOff;
            if (img != null) g.DrawImage(img, box); else { g.FillRectangle(Brushes.SlateGray, box); if (w.Checked) Draw.Text(g, "✓", FontFamily.GenericSansSerif, X(18), Color.White, Color.Transparent, box, 1, true); }
            if (!w.Enabled) using (var b = new SolidBrush(Color.FromArgb(150, 30, 30, 30))) g.FillRectangle(b, box);   // greyed out
            Draw.Text(g, w.Text, A.Body, X(12.5f), !w.Enabled ? Color.FromArgb(0x8A, 0x8A, 0x8A) : hov ? Color.FromArgb(0xFF, 0xE1, 0x56) : Color.White, Color.FromArgb(220, 0, 0, 0), new RectangleF(box.Right + X(10), w.R.Y, w.R.Width - X(40), w.R.Height), 0, true, X(2.6f));
            return;
        }
        Image bg; A.Buttons.TryGetValue(hov && w.Style == "grey" ? "hover" : w.Style, out bg);
        if (bg == null) A.Buttons.TryGetValue("grey", out bg);
        var r = down ? new RectangleF(w.R.X, w.R.Y + X(2), w.R.Width, w.R.Height - X(2)) : w.R;
        Draw.NineSlice(g, bg, r, 9, 9, 13, 9, S);   // the game's border slices for its button*.png
        if (hov && w.Style != "grey") using (var b = new SolidBrush(Color.FromArgb(40, 255, 255, 255))) g.FillRectangle(b, r.X + X(4), r.Y + X(4), r.Width - X(8), r.Height - X(12));
        var tr = new RectangleF(r.X + X(6), r.Y + X(1), r.Width - X(12) - (w.Tag == "drop" ? X(14) : 0), r.Height - X(8));
        if (w.Tag == "drop") {   // the language dropdown: a small triangle at its right end (pointing up while the list is open)
            float cx = r.Right - X(15), cy = r.Y + (r.Height - X(5)) / 2, s = X(5.5f);
            var pts = langListOpen ? new[] { new PointF(cx - s, cy + s * 0.5f), new PointF(cx + s, cy + s * 0.5f), new PointF(cx, cy - s * 0.6f) }
                                   : new[] { new PointF(cx - s, cy - s * 0.5f), new PointF(cx + s, cy - s * 0.5f), new PointF(cx, cy + s * 0.6f) };
            using (var b = new SolidBrush(Color.FromArgb(40, 34, 30))) g.FillPolygon(b, pts);
        }
        if (w.Style == "gold" || w.Style == "green" || w.Style == "red" || w.Style == "warn" || w.Style == "blue")
            Draw.Text(g, w.Text, A.Control, X(w.Size), Color.White, Color.FromArgb(230, 0, 0, 0), tr, 1, true, X(w.Size > 20 ? 5 : 3.5f));
        else
            Draw.Text(g, w.Text, A.Control, X(w.Size), Color.Black, Color.FromArgb(0x9D, 0xA8, 0xB0), tr, 1, true, X(3));
        if (!w.Enabled) using (var b = new SolidBrush(Color.FromArgb(140, 30, 30, 30))) g.FillRectangle(b, r);
    }
    static void FillRound(Graphics g, Brush b, RectangleF r, float rad) {
        rad = Math.Max(0.5f, Math.Min(rad, Math.Min(r.Width, r.Height) / 2));
        using (var path = new GraphicsPath()) {
            path.AddArc(r.X, r.Y, rad * 2, rad * 2, 180, 90); path.AddArc(r.Right - rad * 2, r.Y, rad * 2, rad * 2, 270, 90);
            path.AddArc(r.Right - rad * 2, r.Bottom - rad * 2, rad * 2, rad * 2, 0, 90); path.AddArc(r.X, r.Bottom - rad * 2, rad * 2, rad * 2, 90, 90);
            path.CloseFigure(); g.FillPath(b, path);
        }
    }
    // (a widget in Settings' scrolled part counts only inside it)
    W Hit(Point p) { for (int i = ws.Count - 1; i >= 0; i--) if (ws[i].R.Contains(p) && (!ws[i].Clip.HasValue || ws[i].Clip.Value.Contains(p))) return ws[i]; return null; }
    // The widget list is rebuilt (new objects) on EVERY paint, and a paint runs between mouse down and up (OnMouseDown
    // invalidates). So the same button is a different object by the time of the click: compare by kind, place and text,
    // never by reference, and run the CURRENT widget's action. (Reference comparison dropped every mouse click.)
    static bool Same(W a, W b) { return a != null && b != null && a.Kind == b.Kind && a.R == b.R && a.Text == b.Text; }

    [DllImport("user32.dll")] static extern bool ReleaseCapture();
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
    protected override void OnMouseMove(MouseEventArgs e) {
        if (setDrag) {   // the scrollbar's thumb follows the mouse
            float travel = setBarPx.Height - setThumbPx.Height;
            if (travel > 0) ScrollTo(setDragScroll0 + (e.Y - setDragY0) / travel * setScrollMax, "drag");
            return;
        }
        var h = Hit(e.Location);
        bool same = h == null ? hover == null : Same(h, hover);
        if (!same) { hover = h; Cursor = h != null && h.Enabled ? (A.Hand ?? Cursors.Hand) : (A.Arrow ?? Cursors.Default); Invalidate(); }
        // the rising PLAY menu: open while the mouse is on UPDATE (or its arrow) or on PLAY; a hover menu closes off both
        if (page == Page.Main && OnlineUpdate() != null && !busy &&
            playMenu.Hover(h != null && (h.Tag == "update" || h.Tag == "arrow"), h != null && h.Tag == "menuplay")) { MenuLog(); Invalidate(); }
    }
    protected override void OnMouseLeave(EventArgs e) {
        if (TestInvisible) return;   // (the real mouse is never over the invisible test window: every leave is Windows' own, not the test's)
        hover = null; if (playMenu.Leave()) MenuLog(); Invalidate();
    }
    protected override void OnMouseDown(MouseEventArgs e) {
        if (e.Button != MouseButtons.Left) return;
        var h = Hit(e.Location);
        // a click outside UPDATE, its arrow and PLAY closes a menu that stays open (arrow / Up key)
        if ((h == null || (h.Tag != "update" && h.Tag != "arrow" && h.Tag != "menuplay")) && playMenu.ClickElsewhere()) { MenuLog(); Invalidate(); }
        // an open language list: a click outside it (and its dropdown) only closes it
        if (langListOpen && (h == null || (h.Tag != "langitem" && h.Tag != "langlist" && h.Tag != "drop"))) { CloseLanguageList(); return; }
        if (h != null && h.Kind == 4) {   // the scrollbar: the thumb is dragged, a click above / below it scrolls a page
            if (setThumbPx.Contains(e.Location)) { setDrag = true; setDragY0 = e.Y; setDragScroll0 = setScroll; Capture = true; Invalidate(); }
            else ScrollTo(setScroll + (e.Y < setThumbPx.Top ? -1 : 1) * SettingsPage(), "scrollbar");
            return;
        }
        if (h == null) { ReleaseCapture(); SendMessage(Handle, 0xA1, (IntPtr)2, IntPtr.Zero); return; }   // drag the window
        pressed = h; Invalidate();
    }
    float SettingsPage() { return Math.Max(SetStep, setViewPx.Height / S - SetStep); }   // Page Up / Down: the view less one row
    protected override void OnMouseWheel(MouseEventArgs e) {
        base.OnMouseWheel(e);
        if (page != Page.Settings) return;
        if (langListOpen) { CloseLanguageList(); return; }
        ScrollTo(setScroll - e.Delta / 120f * SetStep, "wheel");
    }
    protected override void OnMouseUp(MouseEventArgs e) {
        if (setDrag) { setDrag = false; Capture = false; logScrollBy = "the scrollbar dragged"; lastRects = null; Invalidate(); return; }
        var h = Hit(e.Location); var p = pressed; pressed = null; Invalidate();
        if (h != null && Same(h, p) && h.Enabled) h.Click?.Invoke();
    }
    protected override void OnKeyDown(KeyEventArgs e) {
        // the rising PLAY menu without a mouse: Up opens it (PLAY above UPDATE), Enter then plays, Down / Esc close it
        if (page == Page.Main && OnlineUpdate() != null && !busy) {
            if (e.KeyCode == Keys.Enter && playMenu.Open) { DoMenuPlay(); return; }
            bool was = playMenu.Open;
            if (playMenu.Key(e.KeyCode)) { if (playMenu.Open != was) MenuLog(); Invalidate(); return; }   // (Esc on an open menu: the menu only)
        }
        if (page == Page.Settings) {
            if (langListOpen && e.KeyCode == Keys.Escape) { CloseLanguageList(); return; }   // (Esc on an open list: the list only)
            float to = e.KeyCode == Keys.PageDown ? setScroll + SettingsPage() : e.KeyCode == Keys.PageUp ? setScroll - SettingsPage()
                     : e.KeyCode == Keys.Down ? setScroll + SetStep : e.KeyCode == Keys.Up ? setScroll - SetStep
                     : e.KeyCode == Keys.Home ? 0 : e.KeyCode == Keys.End ? setScrollMax : float.NaN;
            if (!float.IsNaN(to)) { CloseLanguageList(); ScrollTo(to, e.KeyCode.ToString()); return; }
        }
        if (e.KeyCode == Keys.Escape) { if (page == Page.Main || page == Page.Find) Close(); else Go(Page.Main); }
        if (e.KeyCode == Keys.Enter) { var gold = ws.LastOrDefault(w => (w.Style == "gold" || w.Style == "green") && w.Enabled && w.Kind == 0); gold?.Click?.Invoke(); }   // the page's main button (PLAY is green; with an update UPDATE)
    }

    // ------------------------------------------------------------------ actions
    bool launchOptSet;
    string launchOptStatus = "not set";   // SteamConfig.Status, read on each visit of Settings / Uninstall (never per paint)
    bool launchOptOurs;                   // "Set it for me" changed Steam's settings (a record in stonehearth_expanded\): Remove / Uninstall put it back
    bool haveShortcut;                    // our desktop shortcut is there (Settings' Desktop shortcut row; read when the page opens)
    void Go(Page p) {
        if ((p == Page.Settings || p == Page.Uninstall) && m != null) {
            try { launchOptSet = ctx.LaunchOptionSet(m); } catch { launchOptSet = false; }
            launchOptStatus = ctx.LaunchOptionStatus(m);
            launchOptOurs = m.Installed && SteamConfig.Load(m.Sh).Changes.Count > 0;
            haveShortcut = m.Installed && AppContext_.HasOurShortcut(m);
        }
        if (p == Page.Saves && m != null) {
            try { savesInfo = SaveBackup.Measure(m.Game); } catch (Exception e) { savesInfo = null; Log.W("saves: cannot read " + SaveBackup.SavesDir(m.Game) + ": " + e.Message); }
            backups = SaveBackup.Backups();
        }
        // Settings (its Mods section): the first-start defaults (once) and whatever still waits go into user_settings.json
        // now (the game may have been closed since), then the section reads the state. A new visit starts at the top; back
        // from a question, Saves or Uninstall it is where it was
        if (p == Page.Settings && m != null && p != page) {
            if (page == Page.Main) setScroll = 0;
            langListOpen = false; setDrag = false;
            if (ModsAllowed) ModsWrite(() => WorkshopMods.OfferDefaults(m));
            else { try { modsView = WorkshopMods.Read(m); } catch (Exception e) { modsView = null; Log.W("mods: the state is unreadable: " + e.Message); } }
        }
        if (p != Page.Settings) { langListOpen = false; setDrag = false; }
        if (p != page) { Log.W("window page: " + p); logShown = true; }   // what the player opened (bug reports; offline_test's click check)
        page = p; hover = pressed = null; Invalidate();
    }
    void SaveSettings() { try { m.S.Save(Path.Combine(m.Sh, "launcher.ini")); } catch (Exception e) { Log.W("settings: " + e.Message); } Invalidate(); }
    // what the window shows goes into launcher.log too (bug reports, the dev-copy manual test)
    string lastLogged;
    void SetStatus(string s) {
        if (IsDisposed) return;
        if (s != lastLogged) { lastLogged = s; Log.W("window status: " + s); }
        BeginInvoke((Action)(() => { status = s; Invalidate(); }));
    }
    void ShowMessage(string title, string text, Action back, params W[] extra) {
        Log.W("window message: " + title + ": " + (text ?? "").Replace(PathBreak, "").Replace("\r", "").Replace("\n", " / "));
        msgTitle = title; msgText = text;
        msgButtons = extra.ToList();
        msgButtons.Add(new W { Text = L.T("ui.btn_ok", "OK"), Style = "gold", Click = back ?? (() => Go(Page.Main)) });
        Go(Page.Message);
    }
    W ReportButton() { return new W { Text = L.T("ui.btn_bug_report", "Bug report"), Style = "blue", Click = () => { reportPlan = null; reportPath = null; Go(Page.Report); } }; }
    static string StoppedTitle { get { return L.T("ui.title_stopped", "Stopped"); } }

    void Busy(bool on) { busy = on; if (on) anim.Start(); else anim.Stop(); Invalidate(); }
    // run work on a worker thread; StopException texts are shown to the player
    void Run(string start, Action work, Action done = null) {
        Busy(true); status = start; Invalidate();
        var t = new Thread(() => {
            string err = null, title = StoppedTitle;
            try { work(); }
            catch (StopException e) { err = e.Message; }
            catch (GuardException e) { err = e.Message; title = L.T("ui.title_refused", "Refused"); }
            catch (Exception e) { err = L.F("ui.went_wrong", "Something went wrong: {0}", e.Message) + "\n\n" + L.T("ui.details_in_log", "Details are in stonehearth_expanded\\launcher.log."); title = L.T("ui.title_error", "Error"); Log.W("error: " + e); }
            BeginInvoke((Action)(() => {
                Busy(false);
                if (err != null) { status = err; ShowMessage(title, err, null, ReportButton()); }
                else done?.Invoke();
                Invalidate();
            }));
        }) { IsBackground = true };
        t.Start();
    }

    // the release folder's payload, or (an interrupted install) the one already copied into stonehearth_expanded\payload
    string InstallSource() {
        return ctx.ReleasePayload() ?? (m != null && m.Installed && m.J.Pending == "install" && m.P != null ? m.PayloadDir : null);
    }
    // Install backs up the player's saves first (user request 2026-11-22), every time: first install, an interrupted one,
    // a repair of missing files. A failed or cancelled backup asks before installing without one; never silent.
    void DoInstall() {
        string payload = InstallSource();
        if (m.GameRunning()) { ShowMessage(StoppedTitle, L.T("ui.install_game_running", "Stonehearth is running. Close the game first, then press Install again."), null); return; }
        SaveBackup.Info si;
        try { si = SaveBackup.Measure(m.Game); }
        catch (Exception e) { AskInstallWithoutBackup(payload, L.F("ui.saves_unreadable", "Your saves could not be read for the backup: {0}", e.Message), false); return; }
        if (si.Files == 0) { Log.W("save backup: no saves yet, nothing to back up before the install"); InstallNow(payload, null, false, L.F("ui.no_saves_yet", "there are no saves yet in {0}, so there was nothing to back up.", SaveBackup.SavesDir(m.Game))); return; }
        RunBackup(true, r => InstallNow(payload, r, false, null), (err, cancelled) => AskInstallWithoutBackup(payload, err, cancelled));
    }
    void AskInstallWithoutBackup(string payload, string err, bool cancelled) {
        ShowAsk(cancelled ? L.T("ui.backup_cancelled_title", "Save backup cancelled") : L.T("ui.backup_failed_title", "Save backup failed"),
                err + "\n\n" + L.T("ui.install_without_backup_ask", "Install without a backup? The install does not touch your saves either way."), L.T("ui.btn_cancel", "Cancel"),
                () => Go(Page.Main), new W { Text = L.T("ui.btn_install_without_backup", "Install without a backup"), Style = "grey", Click = () => InstallNow(payload, null, true, err) });
    }
    // The Installed message always says what became of the save backup (user 2026-11-23): the full path of the zip it
    // wrote, with "Open backups folder"; or that none was made, and why.
    void InstallNow(string payload, SaveBackup.Result backup, bool withoutBackup, string why) {
        Go(Page.Main);
        if (withoutBackup) Log.W("install: without a save backup (the player chose it)");
        string saved = backup != null ? BackedUpText(backup) + "\n\n"
                     : withoutBackup ? L.F("ui.installed_without_backup", "Installed WITHOUT a save backup (you chose it). The backup did not work: {0}", why) + "\n\n"
                     : why != null ? L.F("ui.no_backup_why", "No save backup: {0}", why) + "\n\n" : "";
        var extra = new List<W>();
        if (backup != null) extra.Add(new W { Text = L.T("ui.btn_open_backups", "Open backups folder"), Style = "grey", Click = () => OpenBackups(() => Go(Page.Main)) });
        // the desktop shortcut, asked at install (user, beta 2 play test L6; Settings has the same button)
        extra.Add(new W { Text = L.T("ui.btn_shortcut_create", "Create desktop shortcut"), Style = "grey", Click = () => {
            try { AppContext_.CreateShortcut(m); status = ReadyStatus(m.Ace()) + L.T("ui.shortcut_created_suffix", "; desktop shortcut created"); } catch (Exception e) { status = L.F("ui.shortcut_failed", "Could not make the desktop shortcut: {0}", e.Message); }
            AfterInstalled();
        } });
        Run(L.T("ui.installing", "Installing…"), () => { m.Progress = SetStatus; m.Install(payload, ctx.ExeDir); }, () => {
            status = ReadyStatus(m.Ace()); sub = "";   // (L12: no install path on the main page; Settings shows the game folder)
            ShowMessage(L.T("ui.installed_title", "Installed"), L.T("ui.installed_in", "Stonehearth Expanded is installed in") + "\n" + WrapPath(m.Sh) + "\n\n" + saved + (m.InstallNotice != null ? m.InstallNotice + "\n\n" : "") +
                (m.MoveLines.Count > 0 ? string.Join("\n", m.MoveLines) + "\n\n" : "") +
                // a setup install keeps this folder (its uninstaller, the payload the next update reads): only the
                // downloaded setup file may go; an unzipped release folder may go as a whole
                (AppContext_.SetupFolder(ctx.ExeDir)
                    ? L.T("ui.installed_shortcut_setup", "Create a desktop shortcut \"Stonehearth Expanded\" to start the launcher? You can delete the downloaded setup file afterwards.")
                    : L.T("ui.installed_shortcut_zip", "Create a desktop shortcut \"Stonehearth Expanded\" to start the launcher? You can delete the downloaded folder afterwards.")),
                AfterInstalled, extra.ToArray());
        });
    }
    // After the Installed message: Steam's Play button, asked ONCE per install (user 2026-11-23: opt-in, never silent)
    void AfterInstalled() {
        // (an elevated launcher does not change Steam's settings: asked at the next normal start instead, M2)
        if (Elevation.Elevated()) { Go(Page.Main); return; }
        // (Wine / Proton: never asked, the launcher does not set it there; Platform.cs)
        if (Platform.IsWine) { Go(Page.Main); return; }
        string st = ctx.LaunchOptionStatus(m);
        if (m.S.LaunchOptionOffered || st == "set" || st == "set by something else" || st == "no Steam account has Stonehearth") { Go(Page.Main); return; }
        m.S.LaunchOptionOffered = true; SaveSettings();
        ShowAsk(L.T("ui.steam_play_title", "Steam's Play button"),
            // (beta 3 A2: Steam's own Play already runs Stonehearth Expanded, our Lua DLL loads the hook; the launch option is
            // only for players who want this launcher on every start)
            L.T("ui.lo_ask_q", "Open this launcher every time you press Play in Steam?") + "\n\n" +
            L.T("ui.lo_ask_text", "Steam's Play button already starts the game with Stonehearth Expanded. \"Set it for me\" makes it open this launcher " +
            "first, for Lower memory use, start-up progress and error messages. Steam has to be closed for that (the launcher can " +
            "close it). Settings → Steam's Play button → Remove puts it back exactly.") + "\n\n" +
            L.T("ui.lo_ask_later", "Or leave Steam as it is. You can decide later in Settings."),
            L.T("ui.btn_not_now", "Not now"), () => Go(Page.Main), new W { Text = L.T("ui.btn_set_for_me", "Set it for me"), Style = "grey", Click = () => DoLaunchOptionSet(() => Go(Page.Main)) });
    }

    // ---- Steam's Play button: "Set it for me" / "Remove" (SteamConfig.cs; Steam must be closed)
    void DoLaunchOptionSet(Action back) {
        if (!m.Installed) { ShowMessage(L.T("ui.steam_play_title", "Steam's Play button"), L.T("ui.lo_install_first", "Install Stonehearth Expanded first."), back); return; }
        if (Elevation.Elevated()) { Log.W("elevated (run as administrator): refused Set it for me"); ShowMessage(L.T("ui.elevated_title", "Running as administrator"), Elevation.Text, back); return; }
        if (SteamConfig.Running()) { AskCloseSteam(L.T("ui.close_steam_why_set", "Steam must be closed to set Stonehearth's launch option. It keeps its settings in memory and writes them back when it closes."), () => DoLaunchOptionSetNow(back), back); return; }
        DoLaunchOptionSetNow(back);
    }
    void DoLaunchOptionSetNow(Action back) {
        List<string> lines = null; string exe = AppContext_.InstalledLauncher(m);
        Run(L.T("ui.lo_setting", "Setting Steam's launch option for Stonehearth…"), () => { lines = SteamConfig.Set(ctx.SteamDir, m.Sh, exe); }, () => {
            bool any = SteamConfig.Load(m.Sh).Changes.Count > 0;
            ShowMessage(L.T("ui.steam_play_title", "Steam's Play button"),
                (any ? L.T("ui.lo_done", "Done: Steam's Play button now starts Stonehearth through this launcher.") : L.T("ui.lo_nothing", "Nothing was changed.")) + "\n\n" + LaunchOptionLines(lines) +
                (any ? "\n\n" + L.T("ui.lo_remove_hint", "Settings → Steam's Play button → Remove puts it back exactly as it was.") : "") + "\n\n" + L.T("ui.lo_start_steam_again", "You can start Steam again."), back);
        });
    }
    void DoLaunchOptionRemove(Action back) {
        if (SteamConfig.Running()) { AskCloseSteam(L.T("ui.close_steam_why_remove", "Steam must be closed to put Stonehearth's launch option back. It keeps its settings in memory and writes them back when it closes."), () => DoLaunchOptionRemoveNow(back), back); return; }
        DoLaunchOptionRemoveNow(back);
    }
    void DoLaunchOptionRemoveNow(Action back) {
        List<string> lines = null;
        Run(L.T("ui.lo_removing", "Putting Steam's launch option back…"), () => { lines = SteamConfig.Remove(m.Sh); }, () =>
            ShowMessage(L.T("ui.steam_play_title", "Steam's Play button"), L.T("ui.lo_removed_head", "Steam's launch option for Stonehearth:") + "\n\n" + LaunchOptionLines(lines) + "\n\n" + L.T("ui.lo_start_steam_again", "You can start Steam again."), back));
    }
    // a path in a line ("... kept: C:\...") wrapped readably, as the backup messages do
    string LaunchOptionLines(List<string> lines) {
        return string.Join("\n", (lines ?? new List<string>()).Select(l => {
            var mm = System.Text.RegularExpressions.Regex.Match(l, @"[A-Za-z]:\\.*\.bak$");   // the copy's path at the end of a line
            return mm.Success ? l.Substring(0, mm.Index) + "\n" + WrapPath(mm.Value) : l;
        }));
    }
    // Steam is running: offer Steam's own graceful shutdown (never killed), or the player closes it; why: the sentence
    // that says what Steam must be closed for
    void AskCloseSteam(string why, Action then, Action back) {
        ShowAsk(L.T("ui.steam_running_title", "Steam is running"),
            why + "\n\n" +
            L.T("ui.close_steam_how", "\"Close Steam now\" asks Steam to exit and waits for it. Or close Steam yourself, then press the button again."),
            L.T("ui.btn_cancel", "Cancel"), back, new W { Text = L.T("ui.btn_close_steam", "Close Steam now"), Style = "grey", Click = () => {
                bool closed = false;
                Run(L.T("ui.closing_steam", "Asking Steam to close…"), () => { closed = SteamConfig.CloseSteam(ctx.SteamDir, 60, SetStatus); }, () => {
                    if (closed) then();
                    else ShowMessage(L.T("ui.steam_still_running_title", "Steam is still running"), L.T("ui.steam_still_running", "Steam did not close within a minute. Close it yourself (Steam's menu → Exit), then try again."), back);
                });
            } });
    }
    // "Your saves were backed up to:" + the zip's full path (wrapped) + what is in it
    static string BackedUpText(SaveBackup.Result r) {
        return L.T("ui.backed_up_to", "Your saves were backed up to:") + "\n" + WrapPath(r.Zip) + "\n" +
               L.N("ui.backed_up_what", "({0} file, {1}, checked)", "({0} files, {1}, checked)", r.Files, SaveBackup.Mb(r.Bytes));
    }

    // a save backup on its own thread: progress in the status line and the well, cancel through backupCancel
    void RunBackup(bool auto, Action<SaveBackup.Result> ok, Action<string, bool> fail) {
        backupCancel = false; backupRunning = true; progressFrac = 0; Busy(true);
        string head = auto ? L.T("ui.backing_up_install", "Backing up your saves before the install…") : L.T("ui.backing_up", "Backing up your saves…");
        status = head + " "; Log.W("window status: " + head);
        string game = m.Game;
        var t = new Thread(() => {
            SaveBackup.Result r = null; string err = null; bool cancelled = false;
            try {
                r = SaveBackup.Run(game, auto, (d, tot, phase) => {
                    float pf = tot > 0 ? (float)((double)d / tot) : 0; progressFrac = pf;
                    status = (phase == "check" ? L.T("ui.checking_backup", "Checking the backup…") : head) + " " +
                             L.F("ui.backup_progress", "{0} %  ({1} of {2})", (int)(pf * 100), SaveBackup.Mb(d), SaveBackup.Mb(tot));
                }, () => backupCancel);
            }
            catch (BackupCancelledException e) { err = e.Message; cancelled = true; }
            catch (StopException e) { err = e.Message; }
            catch (GuardException e) { err = e.Message; }
            catch (Exception e) { err = L.F("ui.backup_failed", "The save backup failed: {0}", e.Message); Log.W("save backup: " + e); }
            try {
                BeginInvoke((Action)(() => {
                    backupRunning = false; progressFrac = -1; Busy(false);
                    if (closeAfterBackup) { Close(); return; }
                    if (err != null) { Log.W("save backup: " + (cancelled ? "cancelled" : "failed: " + err)); status = err; fail(err, cancelled); }
                    else ok(r);
                    Invalidate();
                }));
            } catch (InvalidOperationException) { }
        }) { IsBackground = true };
        t.Start();
    }
    void DoBackupNow() {
        string savesTitle = L.T("ui.saves_title", "Saves");
        if (m.GameRunning()) { ShowMessage(savesTitle, L.T("ui.backup_game_running", "Stonehearth is running. Close the game first so no save changes during the backup."), () => Go(Page.Saves)); return; }
        RunBackup(false,
            r => {
                if (r == null) { ShowMessage(L.T("ui.backed_up_title", "Saves backed up"), L.F("ui.backup_no_saves", "No save backup: there are no saves yet in {0}, so nothing was written.", WrapPath(SaveBackup.SavesDir(m.Game))), () => Go(Page.Saves)); return; }
                ShowMessage(L.T("ui.backed_up_title", "Saves backed up"), BackedUpText(r) + "\n\n" + SaveBackup.HowToRestore(m.Game),
                            () => Go(Page.Saves), new W { Text = L.T("ui.btn_open_backups", "Open backups folder"), Style = "grey", Click = () => OpenBackups(() => Go(Page.Saves)) });
            },
            // (the cancel message says itself that nothing was written; so does the dev build's refusal)
            (err, cancelled) => ShowMessage(cancelled ? L.T("ui.backup_cancelled_title", "Save backup cancelled") : L.T("ui.backup_failed_title", "Save backup failed"),
                                            L.F("ui.backup_not_made", "No save backup was made: {0}", err) + (cancelled || err.Contains("Nothing was written") ? "" : " " + L.T("ui.backup_untouched", "Nothing was written; your saves are untouched.")), () => Go(Page.Saves)));
    }
    // Explorer on the backups folder; on an error a message whose OK goes to `back` (default: the Saves page)
    void OpenBackups(Action back = null) {
        string d = SaveBackup.Dir;
        if (TestNoBrowser()) { Log.W("saves: TEST: Explorer not opened (SHEXP_TEST_NO_BROWSER): " + d); return; }
        try { d = SaveBackup.WriteDir(); Fs.CheckUserFile(Path.Combine(d, "x")); Directory.CreateDirectory(d); LetOthersUp(); Process.Start(SysExe.Explorer, GameStarter.Q(d)); }   // (a dev build without its test folder: refused)
        catch (Exception e) { ShowMessage(L.T("ui.saves_title", "Saves"), L.F("ui.open_failed", "Could not open {0}: {1}", WrapPath(d), e.Message), back ?? (() => Go(Page.Saves))); }
    }
    // Saves -> Change…: a folder picker, then the same checks as --cli backup-dir (Manager.SetBackupDir; SaveBackup.Refuse
    // says why a folder cannot be used). Dev builds: SHEXP_TEST_PICK_FOLDER is the picked folder ("cancel": cancelled)
    // and no dialog is shown (gui_test)
    void DoChangeBackupDir() {
        string pick;
        if (!PickBackupFolder(out pick)) { Log.W("saves: the folder picker was cancelled"); return; }
        SetBackupDir(pick);
    }
    bool PickBackupFolder(out string pick) {
        pick = null;
#if !SHEXP_RELEASE
        string t = Environment.GetEnvironmentVariable("SHEXP_TEST_PICK_FOLDER");
        if (t != null) { Log.W("saves: TEST: no folder picker shown (SHEXP_TEST_PICK_FOLDER): " + t); pick = t; return t != "cancel"; }
#endif
        using (var d = new FolderBrowserDialog { Description = L.T("ui.pick_backup_folder", "The folder for your save backups (not in the game folder). Existing backups stay where they are."), ShowNewFolderButton = true }) {
            try { if (Directory.Exists(SaveBackup.Dir)) d.SelectedPath = SaveBackup.Dir; } catch { }
            if (d.ShowDialog(this) != DialogResult.OK || string.IsNullOrEmpty(d.SelectedPath)) return false;
            pick = d.SelectedPath; return true;
        }
    }
    // Change… (a folder) / Default (null): the message says where new backups go and where the earlier ones stay
    void SetBackupDir(string dir) {
        Manager.BackupDirChange c;
        string title = L.T("ui.save_backups_title", "Save backups");
        try { c = m.SetBackupDir(dir); }
        catch (StopException e) { ShowMessage(title, L.F("ui.backup_dir_refused", "That folder is not used for the backups: {0}", e.Message), () => Go(Page.Saves)); return; }
        catch (Exception e) { ShowMessage(title, L.F("ui.backup_dir_failed", "The folder could not be set: {0}", e.Message), () => Go(Page.Saves)); return; }
        string text = (c.Same ? L.T("ui.backup_dir_same", "Save backups already go to:") : L.T("ui.backup_dir_new", "New save backups go to:")) + "\n" + WrapPath(c.Now, 66);
        if (c.OldCount > 0) text += "\n\n" + (c.OldCount == 1 ? L.T("ui.backup_dir_old_one", "The backup made before stays in") : L.F("ui.backup_dir_old_many", "The {0} backups made before stay in", c.OldCount)) + "\n" +
                                    WrapPath(c.Before, 66) + "\n" + L.T("ui.backup_dir_not_moved", "(they were not moved).");
        if (!string.Equals(c.Effective, c.Now, StringComparison.OrdinalIgnoreCase)) text += "\n\nDev build: SHEXP_TEST_BACKUP_DIR wins, backups go to\n" + WrapPath(c.Effective, 66);   // (dev builds only)
        ShowMessage(title, text, () => Go(Page.Saves));
    }
    // the Saves page (Settings -> Saves…): what is there, where the backups go, Back up now, how to restore by hand
    void PaintSaves(Graphics g) {
        var win = Rc(56, 30, LW - 112, 360);
        float y = Window(g, L.T("ui.saves_page_title", "Saves & backups"), win) / S, x0 = 76, x1 = LW - 76;
        AddClose(Rc(LW - 56 - 42, 35, 33, 33), () => { if (!backupRunning) Go(Page.Settings); });
        var si = savesInfo;
        Body(g, si == null ? L.F("ui.saves_unreadable_page", "Your saves could not be read ({0}).", SaveBackup.SavesDir(m.Game)) : si.Files == 0 ? L.F("ui.saves_none", "No saves yet in {0}.", SaveBackup.SavesDir(m.Game)) :
                L.N("ui.saves_count", "Your saves: {0} save, {1} in {2}.", "Your saves: {0} saves, {1} in {2}.", si.Saves, SaveBackup.Mb(si.Bytes), SaveBackup.SavesDir(m.Game)), Rc(x0, y, x1 - x0, 36), 12.5f);
        y += 40;
        // the folder's full path on lines of its own (user 2026-11-23); the keep rules go with "No backups yet" (the list
        // takes their place once there are backups; the README has them too). Change… / Default next to it (user
        // 2026-11-23: "allow users to change backup location in the launcher settings"); a long path gets a smaller font
        string bdir = SaveBackup.Dir; float tw = x1 - x0 - 196;
        if (logShown) Log.W("window saves folder: " + bdir + "; chosen: " + (SaveBackup.IsChosen ? SaveBackup.FolderFor(SaveBackup.Chosen) : "none"));   // (bug reports; gui_test)
        Body(g, L.T("ui.backups_go_to", "Backups go to (kept when you uninstall):"), Rc(x0, y, tw, 18), 11.5f, Muted, true);
        bool longPath = WrapPath(bdir, 44).Split('\n').Length > 2;
        Body(g, WrapPath(bdir, longPath ? 54 : 44), Rc(x0, y + 18, tw, 40), longPath ? 9.5f : 11.5f, Muted);
        Button(Rc(x1 - 188, y + 6, 100, 32), L.T("ui.btn_change", "Change…"), "grey", 13, DoChangeBackupDir, !busy && !backupRunning && m.Installed);
        Button(Rc(x1 - 80, y + 6, 80, 32), L.T("ui.btn_default", "Default"), "grey", 13, () => SetBackupDir(null), !busy && !backupRunning && m.Installed && SaveBackup.IsChosen);
        y += 62;
        var list = backups ?? new List<SaveBackup.Existing>();
        Body(g, list.Count == 0 ? L.F("ui.backups_none", "No backups yet. Install makes one first. The last {0} automatic backups are kept. Backups made here are never removed.", SaveBackup.KeepAuto)
                : string.Join("\n", list.Take(3).Select(b => b.Time.ToString("yyyy-MM-dd HH:mm") + "    " + SaveBackup.Mb(b.Bytes) + "    " +
                (b.Auto ? L.T("ui.backup_auto", "automatic, before Install") : L.T("ui.backup_manual", "made here")))) + (list.Count > 3 ? "    " + L.F("ui.backups_in_all", "({0} in all)", list.Count) : ""), Rc(x0, y, x1 - x0, 54), 11.5f);
        y += 58;
        Body(g, SaveBackup.HowToRestore(m.Game), Rc(x0, y, x1 - x0, 32), 10.5f, Muted);
        y += 36;
        if (backupRunning) { Body(g, status, Rc(x0, y, x1 - x0, 18), 11.5f, null, true); ProgressBar(g, Rc(x0, y + 22, x1 - x0, 12)); }
        else {
            Button(Rc(x0, y, 180, 32), L.T("ui.btn_open_backups", "Open backups folder"), "grey", 13, () => OpenBackups(), !busy);
            Button(Rc(x0 + 188, y, 130, 32), L.T("ui.set_game_folder", "Game folder"), "grey", 13, () => { LetOthersUp(); Process.Start(SysExe.Explorer, GameStarter.Q(m.Game)); }, !busy);
        }
        float by = 30 + 360 - 58;
        if (backupRunning) Button(Rc(x0, by, 160, 40), L.T("ui.btn_cancel", "Cancel"), "grey", 16, () => { backupCancel = true; }, true);
        else Button(Rc(x0, by, 160, 40), L.T("ui.btn_backup_now", "Back up now"), "gold", 16, DoBackupNow, !busy && si != null && si.Files > 0);
        Button(Rc(x1 - 100, by, 100, 40), L.T("ui.btn_back", "Back"), "grey", 15, () => Go(Page.Settings), !busy);
    }

    // ---- Settings -> Mods (user 2026-12-06; WorkshopMods.cs, docs\launcher_design.md section 39): ACE's switch and the 4
    // Workshop mods, one checkbox each, as a section of Settings (first its own page; user 2026-12-06 after the RC2 test:
    // "not its own menu"). A tick or an untick is a request the game carries out at its next start (the launcher has no
    // Steam API); it goes into user_settings.json at once, unless the game runs (then when it is closed: the window's
    // next start, a visit of Settings, PLAY or Steam's Play)
    WorkshopMods.View modsView;   // read when Settings opens and after each change (never per paint: it reads files)
    bool ModsAllowed { get { return m != null && m.Installed && !m.NewerInstalled; } }   // (an install newer than this launcher: changed by nothing here)
    string modsNote; bool modsNoteBad;   // the last write: waiting (the game runs) or refused (why); null = written, nothing waits
    void ModsWrite(Action change) {
        modsNote = null; modsNoteBad = false;
        try {
            change?.Invoke();
            modsNote = WorkshopMods.Flush(m).Held;
        } catch (Exception e) {
            modsNoteBad = true;
            modsNote = L.F("mods.not_written", "Your Mods choices could not be written into the game's settings: {0}", e.Message);
            Log.W("mods: not written: " + e.Message);
        }
        try { modsView = WorkshopMods.Read(m); } catch (Exception e) { modsView = null; Log.W("mods: the state is unreadable: " + e.Message); }
        logShown = true; Invalidate();   // (the page as it is now goes into the log: gui_test reads it)
    }
    // ACE was just switched off (written, or waiting for the game to close): also unsubscribe? (user 2026-12-06: "a pop up
    // that says unsubscribe? After disable with yes or no so it can stay disabled but not have to resubscribed"). The
    // switch is off already, so No, Esc or the window's close all leave it switched off and subscribed
    void AskAceUnsubscribe() {
        ShowAsk(L.T("mods.ace_unsub_title", "Unsubscribe from ACE?"),
                L.T("mods.ace_unsub_text", "ACE is off now.") + "\n\n" +
                L.T("mods.ace_unsub_yes", "Yes: Steam removes it after the game's next start. Turning ACE on later downloads it again (453 MB).") + "\n\n" +
                L.T("mods.ace_unsub_no", "No: ACE stays subscribed, only turned off."),
                L.T("ui.btn_no", "No"), () => { Log.W("mods: ACE unsubscribe? No (switched off only)"); Go(Page.Settings); },
                new W { Text = L.T("ui.btn_yes", "Yes"), Style = "grey", Click = () => { ModsWrite(() => WorkshopMods.UnsubscribeAce(m)); Go(Page.Settings); } });
    }
    // the section: its heading, the intro, the 5 rows (ACE first), the note (where each mod's own On / Off is, or in
    // yellow why a change waits or was refused). Painted in Settings' scrolled part (y: unscrolled layout units)
    void ModsSection(Graphics g, ref float yRef, float x0, float x1) {
        float y = yRef;   // (the rows' lambda moves it on)
        string title = L.T("mods.title", "Mods");
        rows.Add(title);
        var hr = Rc(x0, y, x1 - x0, 24);
        Draw.Text(g, title, A.Control, X(17), Color.FromArgb(0xFF, 0xC0, 0x00), Color.Black, hr, 0, true);
        using (var pen = new Pen(Color.FromArgb(110, 0xC8, 0xBC, 0xA4), X(1))) g.DrawLine(pen, hr.Left, hr.Bottom + X(2), hr.Right, hr.Bottom + X(2));
        y += 30;   // (heading to the note: 294 units, less than the view's 300: at the end the whole section shows)
        var fit = new List<string>();   // texts that need more than their place (the log line below; gui_test: none)
        Action<string, RectangleF, float, bool> need = (s, r, size, single) => {
            float k = Draw.Need(s, A.Body, X(size), r, single);
            if (k > 1.001f) fit.Add("'" + s + "' " + (k * 100).ToString("0") + " %");
        };
        string intro = L.T("mods.intro", "Ticked = subscribed in Steam's Workshop. The game subscribes or unsubscribes at its next start. A mod is used after one more restart.");
        var ir = Rc(x0, y, x1 - x0, 44);
        Body(g, intro, ir, 11.5f); need(intro, ir, 11.5f, false);
        y += 44;
        var v = modsView;
        if (v == null) { Body(g, L.T("mods.unreadable", "The mods' state could not be read. See launcher.log."), Rc(x0, y, x1 - x0, 40), 12f, Color.FromArgb(0xFF, 0xC0, 0x80)); y += 44; }
        else {
            var lines = new List<string>();
            // one row: the checkbox (its label) on the left, what it means now on the right (up to 2 lines); greyed = an
            // ACE-only mod while ACE is off (no change; its state says "Needs ACE")
            Action<string, bool, string, bool, Action<bool>> row = (label, on, state, greyed, set) => {
                var w = new W { Kind = 1, R = Rc(x0, y, 262, 28), Text = label, Checked = on, Enabled = !busy && !greyed && ModsAllowed };
                w.Click = () => set(!w.Checked);
                ws.Add(w);
                need(label, new RectangleF(w.R.X + X(35), w.R.Y, w.R.Width - X(40), w.R.Height), 12.5f, true);
                var sr = Rc(x0 + 270, y + 1, x1 - x0 - 270, 30);
                Body(g, state, sr, 10.5f, Muted); need(state, sr, 10.5f, false);
                lines.Add(label + (on ? " [x] " : " [ ] ") + (greyed ? "[off] " : "") + state);
                y += 34;
            };
            row(WorkshopMods.Ace.Shown, v.Ace.On, v.Ace.State, false, on => {
                ModsWrite(() => WorkshopMods.SetAce(m, on));
                if (!on && !modsNoteBad && modsView != null && modsView.Ace.Info.Installed && modsView.Ace.FromWorkshop && !modsView.Ace.On) AskAceUnsubscribe();
            });
            foreach (var mv in v.Mods.Where(x => !x.Mod.Hidden)) {   // (the Expanded Workshop item: no row, kept subscribed)
                var mod = mv.Mod;
                string label = mod.NeedsAce ? L.F("mods.ace_only", "{0} (ACE only)", mod.Shown) : mod.Shown;
                row(label, mv.Checked, mv.State, mv.Greyed, on => ModsWrite(() => WorkshopMods.SetChecked(m, mod, on)));
            }
            y += 4;
            string foot = L.T("mods.in_game", "Each mod's On / Off is in the game: Settings → Gameplay.");
            string shownNote = modsNote ?? foot;
            var nr = Rc(x0, y, x1 - x0, 44);
            float ns = shownNote.Length > 170 ? 9.5f : 11f;   // (a refusal with a path in it: smaller, so it keeps to its 3 lines)
            Body(g, shownNote, nr, ns, modsNote != null ? Color.FromArgb(0xFF, 0xC0, 0x80) : Muted); need(shownNote, nr, ns, false);
            y += 46;
            if (logShown) {   // (bug reports; gui_test reads the rows, the note and the fit)
                Log.W("window mods: " + string.Join(" | ", lines) + " | note: " + shownNote + (modsNoteBad ? " [refused]" : ""));
                Log.W("window mods fit: " + (fit.Count == 0 ? "every text fits (" + L.Code + ")" : string.Join("; ", fit)));
            }
        }
        yRef = y;
    }
    // a question: the gold button says okText (the safe answer, also Enter), the extra buttons the other answers
    void ShowAsk(string title, string text, string okText, Action back, params W[] extra) {
        ShowMessage(title, text, back, extra);
        msgButtons[msgButtons.Count - 1].Text = okText;
    }

    void DoPlay() {
        Go(Page.Main);
        if (Elevation.Elevated()) { Log.W("elevated (run as administrator): refused PLAY"); ShowMessage(L.T("ui.elevated_title", "Running as administrator"), Elevation.Text, () => Go(Page.Main)); return; }   // (M2)
        gameStarted = false; noticeShown = false;
        var args = ctx.SteamCommand?.Skip(1).ToList();
        // Discord: "Starting the game" from now; the game's hook shows the same card, then its own (the start time is
        // handed over), and ours is cleared once the game is ready
        long playStart = Presence.Now(); Presence.Show(Presence.StartingText, playStart);
        Run(L.T("ui.checking_files", "Checking the game files…"), () => {
            try {
                var outcome = ctx.PlayExpanded(m, SetStatus, OnStart, args, playStart);
                if (outcome == StartOutcome.Failed || outcome == StartOutcome.Exited || outcome == StartOutcome.Guard)
                    throw new StopException((lastStart ?? L.T("ui.did_not_start", "The game did not start.")) + (m.Notice != null ? "\n\n" + m.Notice : ""));
            } catch { Presence.Show(Presence.LauncherText, windowOpened); throw; }
        });
    }
    string lastStart;
    void OnStart(StartEvent e) {
        lastStart = e.Text;
        if (IsDisposed || !IsHandleCreated) return;   // the window was closed while the start was followed (review item 11)
        try { BeginInvoke((Action)(() => OnStartUi(e))); } catch (InvalidOperationException) { }   // also ObjectDisposedException
    }
    void OnStartUi(StartEvent e) {
        {
            status = e.Text;
            // something from the start check the player must read (Smart App Control: the game starts unmodded): shown as
            // a message, and the window stays open instead of closing at the main menu
            if (m.Notice != null && !noticeShown) { noticeShown = true; ShowMessage(m.StartUnmodded ? L.T("ui.sac_title", "Smart App Control is on") : L.T("ui.please_read", "Please read"), m.Notice, () => Go(Page.Main)); }
            if (e.Outcome == StartOutcome.Running && e.GameStarting) { gameStarted = true; StepAside("the game is starting"); }
            // a failed start gives PLAY and Play without Expanded back (review item 3: PLAY read "Close" and Play Vanilla stayed off);
            // if the game kept running without Stonehearth Expanded, the next start says so itself ("already running")
            if (e.Outcome == StartOutcome.Failed || e.Outcome == StartOutcome.Exited || e.Outcome == StartOutcome.Guard) { gameStarted = false; ComeBack("the start did not work"); }
            if (e.Outcome == StartOutcome.Ready) {
                gameStarted = true;
                Presence.Clear();   // the game's own card has taken over
                if (m.S.AutoClose && m.Notice == null) { var t = new System.Windows.Forms.Timer { Interval = 1200 }; t.Tick += (s, a) => { t.Stop(); Close(); }; t.Start(); }
                else sub = L.T("ui.game_running_close", "The game is running. You can close the launcher.");
            }
            if (e.Outcome == StartOutcome.Slow) sub = L.T("ui.game_slow_close", "You can close the launcher; the game keeps running.");
            Invalidate();
        }
    }

    void DoPlayStock() {
        if (Elevation.Elevated()) { Log.W("elevated (run as administrator): refused Play without Expanded"); ShowMessage(L.T("ui.elevated_title", "Running as administrator"), Elevation.Text, () => Go(Page.Main)); return; }   // (M2)
        Presence.Clear();   // Discord: the unmodded game has no card of ours (Discord's own game detection shows it)
        Run(L.T("ui.switching_stock", "Switching to the stock game…"), () => {
            lastStart = null;
            try {
                if (ctx.PlayStock(m, SetStatus, e => { lastStart = e.Text; SetStatus(e.Text); }) != StartOutcome.Ready) throw new StopException(lastStart ?? L.T("ui.did_not_start", "The game did not start."));
            } catch { Presence.Show(Presence.LauncherText, windowOpened); throw; }
        }, () => {
            status = L.T("ui.stock_starting", "The unmodded game is starting. PLAY switches back to Expanded next time.");
            StepAside("the unmodded game is starting");
            var t = new System.Windows.Forms.Timer { Interval = 2500 }; t.Tick += (s, a) => { t.Stop(); if (m.S.AutoClose) Close(); }; t.Start();
        });
    }

    void DoRepair() {
        string r = null;
        Run(L.T("ui.repairing", "Repairing (checking every file)…"), () => { m.Progress = SetStatus; r = m.Repair(ctx.ExeDir); }, () => { status = r; ShowMessage(L.T("ui.repair_title", "Repair"), r, () => Go(Page.Settings)); });
    }

    // dev builds only: gui_test keeps the zip off the real desktop and opens no browser / Explorer window
    static string TestReportDir() {
#if !SHEXP_RELEASE
        string d = Environment.GetEnvironmentVariable("SHEXP_TEST_REPORT_DIR"); if (!string.IsNullOrEmpty(d)) return d;
#endif
        return null;
    }
    static bool TestNoBrowser() {
#if !SHEXP_RELEASE
        if (Environment.GetEnvironmentVariable("SHEXP_TEST_NO_BROWSER") == "1") return true;
#endif
        return false;
    }
    void DoReportPreview() {
        BugReport.Plan plan = null;
        Run(L.T("ui.report_collecting", "Collecting the report (names and paths are removed)…"), () => { plan = BugReport.Build(m.Game, m, lastRunVerdict); }, () => {
            reportPlan = plan; Log.W("bug report: preview: " + plan.Texts.Count + " files, " + plan.Removed.Paths + " paths / " + plan.Removed.Names + " names removed, " +
                                     plan.Errors.Count + " error kinds, " + plan.Notes.Count + " note(s)");
            Go(Page.Report);
        });
    }
    void LookInside() {
        string dir = null;
        try { dir = BugReport.WritePreview(reportPlan); } catch (Exception e) { status = L.F("ui.preview_failed", "Could not write the preview: {0}", e.Message); Invalidate(); return; }
        Log.W("bug report: look inside: " + reportPlan.Texts.Count + " files in the TEMP preview folder");
        if (TestNoBrowser()) { Log.W("bug report: TEST: Explorer not opened (SHEXP_TEST_NO_BROWSER)"); return; }
        try { LetOthersUp(); Process.Start(new ProcessStartInfo(SysExe.Explorer, GameStarter.Q(dir)) { UseShellExecute = false, WorkingDirectory = Path.GetTempPath() }); } catch (Exception e) { status = L.F("ui.explorer_failed", "Could not open Explorer: {0}", e.Message); Invalidate(); }
    }
    void DoReportSave() {
        BugReport.Saved saved = null; string outDir = TestReportDir(); var plan = reportPlan; var save = ReportSave();
        if (save != null) Log.W("bug report: the player attaches the save " + save.Folder);
        Run(L.T("ui.report_saving", "Saving the bug report…"), () => { saved = BugReport.Write(plan, withDumps, outDir, save); },
            () => { reportSaved = saved; reportPath = saved.Zip; status = L.T("ui.report_saved_status", "Bug report saved."); Go(Page.Report); OpenIssuePage(); });
    }
    // the new-issue page in the player's browser (versions, environment, the error digest: nothing personal)
    void OpenIssuePage() {
        if (reportPlan == null) return;
        string url = reportPlan.IssueUrl;
        Log.W("bug report: GitHub new-issue page, " + url.Length + " characters");
        if (TestNoBrowser()) { Log.W("bug report: TEST: browser not opened (SHEXP_TEST_NO_BROWSER): " + url); return; }
        // an elevated launcher opens no browser (it would run as administrator, M2): the page is named instead
        if (Elevation.Elevated()) { Log.W("elevated (run as administrator): no browser for the issue page"); status = L.F("ui.report_elevated", "Running as administrator, so no browser was opened. Report the bug at {0} and attach the zip.", Product.GitHubUrl + "/issues"); Invalidate(); return; }
        try { LetOthersUp(); Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
        catch (Exception e) { Log.W("bug report: browser: " + e.Message); status = L.F("ui.browser_failed", "Could not open the browser ({0}). Report the bug at {1}", e.Message, Product.GitHubUrl + "/issues"); Invalidate(); }
    }

    // Uninstall puts back Steam's launch option that "Set it for me" wrote (its record is in stonehearth_expanded\, which goes): with
    // Steam running, first the choice to close it or to uninstall anyway (the message then says how to undo it by hand)
    void DoUninstall() {
        var lo = m.Installed ? SteamConfig.Load(m.Sh) : new SteamConfig.Record();
        if (lo.Changes.Count > 0 && SteamConfig.Running()) {
            AskCloseSteam(L.T("ui.close_steam_why_uninstall", "Steam must be closed so the uninstall can put Stonehearth's launch option back. It keeps its settings in memory and writes them back when it closes."), DoUninstallNow, () => Go(Page.Uninstall));
            msgButtons.Insert(0, new W { Text = L.T("ui.btn_uninstall_anyway", "Uninstall anyway"), Style = "grey", Click = DoUninstallNow });
            return;
        }
        DoUninstallNow();
    }
    void DoUninstallNow() {
        Manager.UninstallReport rep = null; bool fromSh = string.Equals(ctx.ExeDir, m.Sh, StringComparison.OrdinalIgnoreCase);
        string loText = null;
        Run(L.T("ui.uninstalling", "Uninstalling…"), () => {
            m.Progress = SetStatus;
            var lo = SteamConfig.Load(m.Sh);
            if (lo.Changes.Count > 0) {
                if (SteamConfig.Running()) loText = L.T("ui.un_lo_left", "Steam was running, so Stonehearth's launch option was left as it is. To undo it by hand (Steam: right-click Stonehearth → Properties → General → Launch options):") + "\n" + SteamConfig.ManualUndo(lo);
                else { try { loText = L.T("ui.steam_play_title", "Steam's Play button") + ":\n" + string.Join("\n", SteamConfig.Remove(m.Sh)); } catch (StopException e) { loText = L.F("ui.un_lo_failed", "Steam's launch option could not be put back: {0}", e.Message) + "\n" + SteamConfig.ManualUndo(lo); } }
            }
            rep = m.Uninstall(keepLogs, fromSh);
            AppContext_.RemoveShortcut(m);
        }, () => {
            // the six "stock    <file>" lines as one sentence (the list stays in launcher.log and in --cli uninstall)
            var stockLines = rep.Lines.Where(l => l.StartsWith("stock ")).ToList();
            foreach (var l in rep.Lines) Log.W("uninstall: " + l);
            string text = L.T("ui.un_removed", "Stonehearth Expanded was removed.") + "\n\n" +
                (stockLines.Count == Known.Files.Length ? L.F("ui.un_all_stock", "All {0} changed game files are stock again (checked byte for byte).", stockLines.Count) + "\n" : "") +
                string.Join("\n", rep.Lines.Where(l => !(stockLines.Count == Known.Files.Length && l.StartsWith("stock ")))) +
                "\n\n" + Manager.GameFilesText +
                (rep.Leftovers.Count > 0 ? "\n\n" + L.T("ui.un_leftovers", "Other files added since the install by another program (not removed):") + "\n" + string.Join("\n", rep.Leftovers.Take(8)) + (rep.Leftovers.Count > 8 ? "\n…" : "") : "") +
                (keepLogs ? "\n\n" + L.F("ui.un_logs_kept", "The logs stay in {0}.", Path.Combine(m.Sh, "logs")) : "") +
                (loText != null ? "\n\n" + loText : "");
            if (fromSh) {
                string selfNote = null;
                try { selfNote = AppContext_.ScheduleSelfRemoval(m.Sh, keepLogs); } catch (Exception e) { Log.W("self removal: " + e.Message); }
                if (selfNote != null) text += "\n\n" + selfNote;   // (as administrator: the folder stays, the player deletes it)
            }
            ShowMessage(L.T("ui.uninstalled_title", "Uninstalled"), text, Close);
            deleteUninstallLog = !keepLogs;   // the TEMP log goes when the window closes (after the player has seen this)
            m = new Manager(ctx.Game);
        });
    }

    void ChooseFolder() {
        using (var d = new FolderBrowserDialog { Description = L.T("ui.choose_folder_desc", "Choose the Stonehearth folder (it holds x64\\Stonehearth.exe)") }) {
            if (d.ShowDialog(this) != DialogResult.OK) return;
            if (!File.Exists(Path.Combine(d.SelectedPath, "x64", "Stonehearth.exe"))) { ShowMessage(L.T("ui.not_game_folder_title", "Not the game folder"), L.T("ui.not_game_folder", "That folder has no x64\\Stonehearth.exe."), () => Go(Page.Find)); return; }
            if (Fs.Protected(d.SelectedPath)) { ShowMessage(L.T("ui.title_refused", "Refused"), Fs.DevGuard ? L.T("ui.folder_protected_dev", "That folder is protected (dev build: the live Steam library is never used), on a network drive, or cannot be resolved.") : L.T("ui.folder_protected", "That folder is protected, on a network drive, or cannot be resolved."), () => Go(Page.Find)); return; }
            ctx.Game = Fs.Full(d.SelectedPath);
            LoadGame(); Invalidate();
        }
    }
}

}

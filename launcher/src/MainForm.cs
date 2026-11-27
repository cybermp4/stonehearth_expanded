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
    BugReport.Plan reportPlan;            // the preview: built, not written yet
    LastRun.Verdict lastRunVerdict;       // how the last game session ended, when it ended unexpectedly
    readonly System.Windows.Forms.Timer anim = new System.Windows.Forms.Timer { Interval = 33 };
    float animT;

    class W {
        public RectangleF R; public string Text; public string Style = "grey"; public float Size = 15; public Action Click;
        public bool Enabled = true; public int Kind; public bool Checked;   // Kind: 0 button, 1 checkbox (R = whole row), 2 close
        public bool Corner;   // the window's own close (top right): drawn as a bright red game button with a white X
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

    readonly string startPage;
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
        get { var cp = base.CreateParams; cp.Style |= 0x20000; cp.ClassStyle |= 0x20000; return cp; }   // WS_MINIMIZEBOX (taskbar), CS_DROPSHADOW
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
        } catch (Exception e) { ShowMessage("Could not read the game folder", e.Message, null); return; }
        if (m.Installed) { string sc = AppContext_.RefreshShortcutIcon(m); if (sc != null) Log.W(sc); }   // a beta 1 shortcut: our icon
        page = Page.Main; logShown = true;   // the first page's buttons go into the log too (gui_test: PLAY green, INSTALL yellow)
        if (m.NewerInstalled) {
            // an install newer than this launcher (an older download started again): it changes and starts nothing, the
            // launcher that came with the install does (section 34); PLAY stays off
            status = Product.Name + " " + m.J.Version + " is installed, newer than this launcher";
            sub = "Start the launcher that came with it (the desktop shortcut \"" + Product.Name + "\"), or download " + m.J.Version + " or newer.";
            Log.W("window status: " + status + " (this launcher: " + Product.Version + ")");
        } else if (m.JournalDamaged) {
            status = "Stonehearth Expanded's install record (stonehearth_expanded\\install.json) is damaged";
            sub = "Run Steam's \"Verify integrity of game files\" for Stonehearth, then Install again.";
        } else if (m.Installed && m.J.Pending == "install") {
            status = "The install was interrupted";
            sub = "Press Install to finish it, or Play without Expanded.";
        } else if (m.PayloadMissing) {
            status = "Stonehearth Expanded's own files are missing or damaged";
            sub = ctx.ReleasePayload() != null ? "Press Install to repair them." : "Start the downloaded StonehearthExpanded.exe and press Install, or use Bug report.";
        } else if (m.UpdateNeeded) {
            // beta 1 or 2 (its folders still under the old names): Update renames them and puts the new files in
            status = m.UpdateNeededText;
            sub = ctx.ReleasePayload() != null ? "Update also gives its folder the new name " + Product.ShDir + "." : "Start the downloaded StonehearthExpanded.exe (the new release folder) and press Update there.";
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
                status = "Update available: " + Product.Name + " " + Product.Display(upd) + " (installed: " + Product.Display(m.J.Version) + ")";
                sub = "UPDATE puts the new version in. Your settings, your saves and their backups are kept.";
                Log.W("window status: " + status + " (" + m.J.Version + " -> " + upd + ")");
            }
            if (Elevation.Elevated()) {   // (M2) said up front: PLAY would only show the message
                status = "Running as administrator: Install, Repair and Uninstall only";
                sub = "Close the launcher and start it normally to play.";
                Log.W("window status: " + status + " " + sub);
            }
        } else if (ctx.ReleasePayload() != null) {
            status = "Not installed in this game yet";
            sub = "INSTALL puts it into the game's folder (about 0.7 GB, mostly a second copy of stonehearth.smod). Settings shows the folder once it is installed.";
        } else {
            status = "This launcher copy has no payload folder";
            sub = "Unzip the whole release and start StonehearthExpanded.exe from there.";
        }
    }

    // the installed game's status line (opening the window and after INSTALL): ACE missing or off is said
    string ReadyStatus(Manager.AceInfo ace) {
        return m.J.Mode == "stock" ? "Ready to play (set to play without Expanded; PLAY switches it back)"
             : ace.Active ? "Ready to play" : "Ready to play (" + ace.Text + ")";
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

    // closing while game files are being moved would stop it between two steps (the next start finishes it, but the
    // game folder is briefly incomplete): wait for the file work; the game start after it may be left any time
    protected override void OnFormClosing(FormClosingEventArgs e) {
        if (m != null && m.Busy && e.CloseReason == CloseReason.UserClosing) {
            e.Cancel = true;
            status = "Please wait: game files are being changed. This takes a few seconds.";
            Invalidate();
            return;
        }
        // a save backup is cancelled first (its partial zip removed), then the window closes
        if (backupRunning && e.CloseReason == CloseReason.UserClosing) {
            e.Cancel = true; backupCancel = true; closeAfterBackup = true;
            status = "Cancelling the save backup…"; Invalidate();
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
        try { WindowState = FormWindowState.Normal; TopMost = true; Activate(); } catch { }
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
        try { TopMost = true; Activate(); } catch { }
        Log.W("window: on top");
        // Discord: "In the launcher" while the window is open (its own thread: never delays the window or PLAY)
        Presence.Init(ctx.Game); windowOpened = Presence.Now(); Presence.Show(Presence.LauncherText, windowOpened);
        if (m != null && m.Installed && startPage != null) {
            if (startPage == "settings") Go(Page.Settings); else if (startPage == "report") Go(Page.Report); else if (startPage == "uninstall") Go(Page.Uninstall);
        }
        if (m != null && m.Installed && ctx.SteamCommand != null) {   // Steam's Play button (launch option): start right away
            if (m.J.Mode == "stock") DoPlayStock(); else DoPlay();
        }
        // the last game session ended unexpectedly (pre-beta idea 1: the game's session marker or Windows' crash record):
        // offer a bug report with the crash dumps preselected; asked once per session (the record is marked)
        else if (m != null && m.Installed && startPage == null) {
            try { lastRunVerdict = LastRun.Check(ctx.Game, true); } catch (Exception ex) { Log.W("last run check: " + ex.Message); }
            if (lastRunVerdict != null)
                ShowMessage("The last game ended unexpectedly", lastRunVerdict.Text + "\n\nMake a bug report? Its crash dump option is ticked, and you see everything before anything is saved.",
                    () => Go(Page.Main), new W { Text = "Bug report", Style = "blue", Click = () => { withDumps = true; reportPlan = null; reportPath = null; Go(Page.Report); } });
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
        if (logShown) {   // what the player saw on this page (bug reports; gui_test's release-layout check)
            logShown = false;
            // (a button that cannot be pressed now: " [off]")
            Log.W("window shows: " + page + ": " + string.Join(" | ", rows.Concat(ws.Where(w => w.Kind != 2 && !string.IsNullOrEmpty(w.Text)).Select(w => w.Text + (w.Style == "green" ? " [green]" : w.Style == "gold" ? " [yellow]" : w.Style == "red" ? " [red]" : w.Style == "blue" ? " [blue]" : "") + (w.Kind == 0 && !w.Enabled ? " [off]" : "")))));
        }
        // each button's centre in layout units (LW x LH; "X" = the window's close): the tests click by label, in every build
        // (clean_install_test drives the release launcher too); logged whenever the page's buttons change (a page visit,
        // the bug report's preview buttons, a message after a message)
        string rects = "window rects: " + page + " (" + LW + "x" + LH + "): " + string.Join(" | ", ws.Where(w => (w.Kind == 0 || (w.Kind == 2 && w.Corner)) && !string.IsNullOrEmpty(w.Text)).Select(w =>
            w.Text + "@" + ((w.R.X + w.R.Width / 2) / S).ToString("0.#", System.Globalization.CultureInfo.InvariantCulture) + "," +
            ((w.R.Y + w.R.Height / 2) / S).ToString("0.#", System.Globalization.CultureInfo.InvariantCulture)));
        if (rects != lastRects) { lastRects = rects; Log.W(rects); }
    }
    string lastRects;

    void Panel(Graphics g, RectangleF r) { Draw.NineSlice(g, A.Panel, r, 9, 9, 13, 9, S); }
    float Window(Graphics g, string title, RectangleF r) {   // panel with the game's title bar; returns content top
        using (var dim = new SolidBrush(Color.FromArgb(110, 0, 0, 0))) g.FillRectangle(dim, 0, 0, ClientSize.Width, ClientSize.Height);
        Panel(g, r);
        var tb = new RectangleF(r.X, r.Y, r.Width, X(44));
        Draw.NineSlice(g, A.TitleBar, tb, 9, 9, 13, 9, S);
        Draw.Text(g, title, A.Control, X(20), Color.FromArgb(0xFF, 0xC0, 0x00), Color.Black, new RectangleF(tb.X + X(14), tb.Y + X(2), tb.Width - X(60), tb.Height - X(6)), 0, true);
        return tb.Bottom + X(10) - X(oy);   // (callers pass it to Rc, which adds the page's offset again)
    }
    void Body(Graphics g, string s, RectangleF r, float size = 13.5f, Color? c = null, bool single = false) {
        Draw.Text(g, (s ?? "").Replace(PathBreakMark, ""), A.Body, X(size), c ?? Color.White, Color.FromArgb(220, 0, 0, 0), r, 0, false, X(2.6f), single);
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
        return Product.Name + " " + shown + (detail && shown != v ? " (" + v + ")" : "") + (installed ? "" : " (not installed)");
    }
    string LauncherVersionText(bool detail = false) {
        string shown = Product.Display(Product.Version);
        return "Launcher " + shown + (detail && shown != Product.Version ? " (" + Product.Version + ")" : "");
    }
    void PaintMain(Graphics g) {
        var p = Rc(16, 248, LW - 32, 198);
        Panel(g, p);
        // "Status: Ready to play" (user, L7); status and hint wrap (L2: texts were cut off), the hint on up to two lines
        Body(g, "Status: " + status, Rc(32, 262, LW - 64, 46), 14.5f);
        if (!string.IsNullOrEmpty(sub)) Body(g, sub, Rc(32, 309, LW - 64, 30), 10.5f, Muted);
        rows.Add("Status: " + status); if (!string.IsNullOrEmpty(sub)) rows.Add(sub);   // ("window shows": the texts too)
        rows.Add(ExpandedVersionText()); rows.Add(LauncherVersionText());
        // progress (indeterminate, only while something runs)
        var track = Rc(32, 340, LW - 64, 10);
        if (busy) ProgressBar(g, track);
        Body(g, ExpandedVersionText(), Rc(32, 351, 390, 15), 10f, Muted, true);
        Body(g, LauncherVersionText(), Rc(32, 365, 390, 15), 10f, Muted, true);
        bool interrupted = m != null && m.Installed && m.J.Pending == "install";
        bool update = m != null && m.UpdateNeeded && !m.PayloadMissing && !interrupted;   // a beta 1 / 2 install: UPDATE, not PLAY
        bool installed = m != null && m.Installed && !m.PayloadMissing && !interrupted && !update;
        bool canInstall = m != null && (!m.Installed || m.PayloadMissing || interrupted || update) && InstallSource() != null;
        float y = 382, h = 52;
        // "Play without Expanded" (user 2026-11-23: "Vanilla" read as "no mods at all", but the player's other mods, ACE
        // included, still load). Dark red (user 2026-11-23): the game's own button_red.png (the dark one; button_warn.png
        // is the bright red), white outlined text like PLAY
        // (off, like Settings, while the install is newer than this launcher: section 34, this launcher changes nothing)
        Button(Rc(32, y, 178, 40), "Play without Expanded", "red", 13, DoPlayStock, m != null && !busy && !gameStarted && !m.NewerInstalled);
        // also after an interrupted install or with the payload missing: the messages send the player to Settings →
        // Uninstall / Repair (pre-beta review item 2); those two say themselves what they cannot do without a payload
        Button(Rc(216, y, 92, 40), "Settings", "grey", 13, () => Go(Page.Settings), m != null && m.Installed && !busy && !m.NewerInstalled);
        Button(Rc(314, y, 100, 40), "Bug report", "blue", 13, () => { reportPlan = null; reportPath = null; Go(Page.Report); }, m != null && !busy);
        // user request 2026-11-22: "yellow install button then green play button" (the game's own button_gold / button_ok art)
        var big = Rc(LW - 32 - 230, y - 10, 230, h);
        if (backupRunning) Button(big, "Cancel backup", "grey", 18, () => { backupCancel = true; }, true);
        // section 34: a newer release next to this launcher updates the install (Install in place); an install newer than
        // this launcher: PLAY off (the status says which launcher to start)
        else if (!gameStarted && UpdateTarget() != null) Button(big, "UPDATE", "gold", 24, DoInstall, !busy && InstallSource() != null);
        else if (m != null && m.NewerInstalled) Button(big, "PLAY", "green", 26, DoPlay, false);
        else if (installed) Button(big, gameStarted ? "Close" : "PLAY", gameStarted ? "gold" : "green", 26, gameStarted ? (Action)Close : DoPlay, !busy || gameStarted);   // the started game's "Close" stays yellow
        else Button(big, update ? "UPDATE" : "INSTALL", "gold", 24, DoInstall, canInstall && !busy);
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

    void PaintSettings(Graphics g) {
        // the launcher's size (user, beta 2 play test L8), inside the window frame (its bottom ledge: 16 units)
        var win = Rc(12, 10, LW - 24, LH - 26);
        float y = Window(g, "Settings", win) / S, x0 = 56, x1 = LW - 56;
        // (no close of its own: Back returns; the window's red X closes the launcher)
        // both versions right under the header (L8)
        // (the display name, and here also the machine version for support: "Beta 3 (1.0.0-beta3)")
        Body(g, ExpandedVersionText(true) + "      " + LauncherVersionText(true), Rc(x0, y - 4, x1 - x0, 16), 10.5f, Muted, true);
        rows.Add(ExpandedVersionText(true)); rows.Add(LauncherVersionText(true));
        y += 18;
        Check(ref y, "Close the launcher when the game is ready", m.S.AutoClose, v => { m.S.AutoClose = v; SaveSettings(); });
        Check(ref y, "Start Steam if it is not running", m.S.StartSteam, v => { m.S.StartSteam = v; SaveSettings(); });
        string note; m.S.SegmentHeapWanted(out note);
        // On green, Off red, Auto as it was (user, L3)
        Button(Rc(x1 - 104, y + 2, 104, 32), m.S.SegmentHeap == "off" ? "Off" : m.S.SegmentHeap == "on" ? "On" : "Auto",
               m.S.SegmentHeap == "off" ? "red" : m.S.SegmentHeap == "on" ? "green" : "grey", 13, () => {
            m.S.SegmentHeap = m.S.SegmentHeap == "auto" ? "on" : m.S.SegmentHeap == "on" ? "off" : "auto"; SaveSettings();
        }, !busy);
        // Smart App Control in evaluation mode: on (decision 5); every start re-checks and puts the stock exe back if it enforces
        string desc = note ?? (m.S.SegmentHeap != "off" && SegHeap.SmartAppControl() == 2 ? "Smart App Control in evaluation: undone if it turns on"
                                                                                         : "PLAY starts a lower-memory copy of Stonehearth.exe");
        OptionRow(g, ref y, "Lower memory use", desc, 400,
                  note != null ? Color.FromArgb(0xFF, 0xC0, 0x80) : (Color?)null);
        // Steam's Play button (S2): "Set it for me" writes the launch option into Steam's settings (user 2026-11-23,
        // SteamConfig.cs), "Remove" puts back what it changed; "Copy" for doing it by hand
        Button(Rc(x1 - 76, y + 2, 76, 32), "Copy", "grey", 13, () => {
            // the clipboard can be held by another program (ExternalException): said, never a crash (review item 11)
            try { Clipboard.SetText(ctx.LaunchOptionText(m)); }
            catch (Exception e) { ShowMessage("Steam's Play button", "Could not copy to the clipboard (" + e.Message + "). Type this into Steam's launch options instead:\n\n" + ctx.LaunchOptionText(m), () => Go(Page.Settings)); return; }
            ShowMessage("Steam's Play button", "Copied. In Steam: right-click Stonehearth → Properties → General → Launch options, paste it there.\n\n" + ctx.LaunchOptionText(m) +
                "\n\nSteam's Play button then starts Stonehearth through this launcher. Remove the text again before you uninstall Stonehearth Expanded.", () => Go(Page.Settings));
        }, true);
        if (launchOptOurs) Button(Rc(x1 - 76 - 8 - 118, y + 2, 118, 32), "Remove", "grey", 13, () => DoLaunchOptionRemove(() => Go(Page.Settings)), !busy);
        else Button(Rc(x1 - 76 - 8 - 118, y + 2, 118, 32), "Set it for me", "grey", 13, () => DoLaunchOptionSet(() => Go(Page.Settings)), !busy && m.Installed && launchOptStatus != "set");
        string los = launchOptStatus == "set" ? "Set: starts the game through this launcher"
                   : launchOptStatus == "set for some accounts" ? "Set for some of your Steam accounts"
                   : launchOptStatus == "set by something else" ? "Set by another tool (left as it is)"
                   : launchOptStatus == "no Steam account has Stonehearth" ? "Not set (Stonehearth not in Steam's settings)"
                   : "Not set: Steam starts Expanded without this launcher";
        OptionRow(g, ref y, "Steam's Play button", los, 250);
        // the game folder (user 2026-11-23: here, not on the main page): read only, with Open folder. The player's Settings
        // has the room (no Fixes row); dev builds show it in the footer line instead
        if (PlayerUi) {
            Button(Rc(x1 - 130, y + 2, 130, 32), "Open folder", "grey", 13, () => OpenGameFolder(), true);
            OptionRow(g, ref y, "Game folder", m.Game, 330);
        }
        if (!PlayerUi) {   // dev builds only (see PlayerUi)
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
        Button(Rc(x1 - 210, y + 2, 210, 32), haveShortcut ? "Create it again" : "Create desktop shortcut", "grey", 13, DoCreateShortcut, !busy && m.Installed);
        OptionRow(g, ref y, "Desktop shortcut", haveShortcut ? "On your desktop: \"Stonehearth Expanded\" starts this launcher" : "Not on your desktop", 300);
        // one line in the 488 units next to the box (the OPENSSL_ia32cap name is in README / CREDITS)
        Check(ref y, "Play without Expanded: use the community start-up crash fix", m.S.OpensslFixInStock, v => { m.S.OpensslFixInStock = v; SaveSettings(); });
        // the buttons (user, L8): Uninstall far left, Saves & backups, Repair (yellow) where Saves & backups was, Back grey
        float by = LH - 16 - 4 - 12 - 38 - 8;   // the footer line below stays clear of the panel's bottom edge
        Button(Rc(x0 - 26, by, 120, 38), "Uninstall…", "red", 14, () => Go(Page.Uninstall), !busy);
        // the backups, their folder (Change… / Default), the game folder; "Saves & backups…" so the backup folder is easy to
        // find (coordinator 2026-11-23)
        Button(Rc(x0 + 102, by, 176, 38), "Saves & backups…", "grey", 14, () => Go(Page.Saves), !busy);
        Button(Rc(x0 + 286, by, 110, 38), "Repair", "gold", 14, DoRepair, !busy);
        Button(Rc(x1 + 26 - 110, by, 110, 38), "Back", "grey", 16, () => Go(Page.Main), true);
        Body(g, "Not affiliated with or endorsed by Radiant Entertainment or Riot Games.", Rc(x0 - 26, by + 40, x1 - x0 + 52, 13), 9.5f, Color.FromArgb(0xB0, 0xA8, 0x98), true);
    }
    // Settings -> Create desktop shortcut (L6; the install's question has the same): made, or made again over ours
    void DoCreateShortcut() {
        try { AppContext_.CreateShortcut(m); ShowMessage("Desktop shortcut", "The desktop shortcut \"Stonehearth Expanded\" is made. It starts this launcher.", () => Go(Page.Settings)); }
        catch (Exception e) { ShowMessage("Desktop shortcut", "Could not make the desktop shortcut: " + e.Message, () => Go(Page.Settings)); }
    }
    // Settings -> Open folder: the game folder in Explorer (tests: logged, not opened)
    void OpenGameFolder() {
        if (TestNoBrowser()) { Log.W("settings: TEST: Explorer not opened (SHEXP_TEST_NO_BROWSER): " + m.Game); return; }
        try { LetOthersUp(); Process.Start(SysExe.Explorer, GameStarter.Q(m.Game)); }
        catch (Exception e) { ShowMessage("Settings", "Could not open " + WrapPath(m.Game) + ": " + e.Message, () => Go(Page.Settings)); }
    }

    void PaintReport(Graphics g) {
        var win = Rc(56, 70, LW - 112, 300);
        float y = Window(g, "Bug report", win) / S, x0 = 76, x1 = LW - 76;
        AddClose(Rc(LW - 56 - 42, 75, 33, 33), () => Go(Page.Main));
        float by = 70 + 300 - 56;
        if (reportPath == null && reportPlan == null) {
            Body(g, "Collects the launcher and game logs, your Windows, CPU and GPU and the antivirus name, with user, folder, town, hearthling and Steam names removed. You see what goes in before anything is saved; then the zip goes to your desktop and your browser opens a new bug report on GitHub. The launcher itself sends nothing.", Rc(x0, y, x1 - x0, 100), 12.5f);
            y += 106;
            Check(ref y, "Include the last 2 crash dumps (they can contain game memory)", withDumps, v => withDumps = v, x0);
            Button(Rc(x1 - 170, by, 170, 40), "Preview", "gold", 16, DoReportPreview, !busy);
        } else if (reportPath == null) {
            // the preview (pre-beta idea 4): what goes in, after redaction; nothing is written yet
            var p = reportPlan; int dumps = withDumps ? BugReport.RecentDumps(2).Count() : 0;
            string what = "What goes in, names and paths already removed:\n" + p.Texts.Count + " files, " + Math.Max(1, p.TextBytes / 1024) + " KB of logs and settings" +
                          (withDumps ? (dumps > 0 ? ", and " + dumps + " crash dump(s)" : " (no crash dumps found)") : ", no crash dumps") + ".\n" +
                          "Removed: " + p.Removed.Paths + " paths and user / folder names, " + p.Removed.Names + " town, hearthling and Steam names.\n" +
                          "Script errors in the game log: " + (p.Errors.Count == 0 ? "none" : p.Errors.Count + " kind(s), " + p.Errors.Sum(e => e.Count) + " in all") + ".";
            Body(g, what, Rc(x0, y, x1 - x0, 96), 12f);
            if (p.Notes.Count > 0) Body(g, string.Join("\n", p.Notes.Take(2)), Rc(x0, y + 100, x1 - x0, 80), 10.5f, Color.FromArgb(0xFF, 0xC0, 0x80));
            Button(Rc(x0, by, 130, 40), "Look inside", "grey", 14, LookInside, !busy);
            Button(Rc(x0 + 138, by, 100, 40), "Back", "grey", 14, () => { reportPlan = null; Go(Page.Report); }, !busy);
            Button(Rc(x1 - 190, by, 190, 40), "Save + GitHub", "gold", 16, DoReportSave, !busy);
        } else {
            Body(g, "Saved: " + reportPath + "\n\nGitHub's new bug report page is open in your browser (a free GitHub account is needed). Describe what happened, then drag the zip into its text box.", Rc(x0, y, x1 - x0, 130), 12.5f);
            Button(Rc(x0, 70 + 300 - 56, 130, 40), "Show the file", "grey", 14, () => { LetOthersUp(); Process.Start(SysExe.Explorer, "/select," + GameStarter.Q(reportPath)); }, true);
            Button(Rc(x0 + 138, 70 + 300 - 56, 150, 40), "Open GitHub", "grey", 14, OpenIssuePage, true);
            Button(Rc(x1 - 110, 70 + 300 - 56, 110, 40), "Back", "gold", 16, () => { reportPath = null; reportPlan = null; Go(Page.Main); }, true);
        }
    }

    void PaintUninstall(Graphics g) {
        var win = Rc(56, 60, LW - 112, 320);
        float y = Window(g, "Uninstall Stonehearth Expanded", win) / S, x0 = 76, x1 = LW - 76;
        AddClose(Rc(LW - 56 - 42, 65, 33, 33), () => Go(Page.Settings));
        Body(g, "Every game file goes back to its stock version, checked byte for byte. All Stonehearth Expanded files are removed, the launcher too. Your saves are not touched.", Rc(x0, y, x1 - x0, 80), 12.5f);
        y += 86;
        Check(ref y, "Keep the logs for a bug report (stonehearth_expanded\\logs)", keepLogs, v => keepLogs = v, x0);
        if (launchOptOurs) Body(g, "Steam's launch option that \"Set it for me\" wrote is put back too (Steam has to be closed for that).", Rc(x0, y + 2, x1 - x0, 36), 11.5f, Color.FromArgb(0xFF, 0xC0, 0x80));
        else if (launchOptSet) Body(g,"Also remove the Stonehearth launch option in Steam afterwards, or Steam's Play will fail.", Rc(x0, y + 2, x1 - x0, 36), 11.5f, Color.FromArgb(0xFF, 0xC0, 0x80));
        Button(Rc(x0, 60 + 320 - 58, 150, 40), "Uninstall", "red", 16, DoUninstall, !busy);
        Button(Rc(x1 - 110, 60 + 320 - 58, 110, 40), "Cancel", "grey", 15, () => Go(Page.Settings), !busy);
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
        float y = Window(g, "Where is Stonehearth?", win) / S;
        Body(g, "Stonehearth (Steam) was not found" + (Fs.DevGuard ? " (dev build: the live Steam library is not used)" : "") + ". Choose the game folder: the one that holds x64\\Stonehearth.exe.", Rc(76, y, LW - 152, 90), 12.5f);
        Button(Rc(76, 110 + 250 - 58, 170, 40), "Choose folder…", "gold", 15, ChooseFolder, true);
        Button(Rc(LW - 76 - 110, 110 + 250 - 58, 110, 40), "Close", "grey", 15, Close, true);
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
        bool hov = Same(w, hover) && w.Enabled, down = Same(w, pressed) && hov;
        if (w.Kind == 2 && !w.Corner) {   // (the corner close is drawn below, as a button)
            if (A.Close != null) { var a = g.CompositingQuality; g.DrawImage(A.Close, w.R); if (hov) using (var b = new SolidBrush(Color.FromArgb(50, 255, 255, 255))) g.FillEllipse(b, w.R); }
            else Draw.Text(g, "✕", FontFamily.GenericSansSerif, X(18), Color.White, Color.Black, w.R, 1, true);
            return;
        }
        if (w.Kind == 1) {
            var box = new RectangleF(w.R.X, w.R.Y + (w.R.Height - X(25)) / 2, X(25), X(25));
            var img = w.Checked ? A.CheckOn : A.CheckOff;
            if (img != null) g.DrawImage(img, box); else { g.FillRectangle(Brushes.SlateGray, box); if (w.Checked) Draw.Text(g, "✓", FontFamily.GenericSansSerif, X(18), Color.White, Color.Transparent, box, 1, true); }
            Draw.Text(g, w.Text, A.Body, X(12.5f), hov ? Color.FromArgb(0xFF, 0xE1, 0x56) : Color.White, Color.FromArgb(220, 0, 0, 0), new RectangleF(box.Right + X(10), w.R.Y, w.R.Width - X(40), w.R.Height), 0, true, X(2.6f));
            return;
        }
        Image bg; A.Buttons.TryGetValue(hov && w.Style == "grey" ? "hover" : w.Style, out bg);
        if (bg == null) A.Buttons.TryGetValue("grey", out bg);
        var r = down ? new RectangleF(w.R.X, w.R.Y + X(2), w.R.Width, w.R.Height - X(2)) : w.R;
        Draw.NineSlice(g, bg, r, 9, 9, 13, 9, S);   // the game's border slices for its button*.png
        if (hov && w.Style != "grey") using (var b = new SolidBrush(Color.FromArgb(40, 255, 255, 255))) g.FillRectangle(b, r.X + X(4), r.Y + X(4), r.Width - X(8), r.Height - X(12));
        var tr = new RectangleF(r.X + X(6), r.Y + X(1), r.Width - X(12), r.Height - X(8));
        if (w.Style == "gold" || w.Style == "green" || w.Style == "red" || w.Style == "warn" || w.Style == "blue")
            Draw.Text(g, w.Text, A.Control, X(w.Size), Color.White, Color.FromArgb(230, 0, 0, 0), tr, 1, true, X(w.Size > 20 ? 5 : 3.5f));
        else
            Draw.Text(g, w.Text, A.Control, X(w.Size), Color.Black, Color.FromArgb(0x9D, 0xA8, 0xB0), tr, 1, true, X(3));
        if (!w.Enabled) using (var b = new SolidBrush(Color.FromArgb(140, 30, 30, 30))) g.FillRectangle(b, r);
    }
    W Hit(Point p) { for (int i = ws.Count - 1; i >= 0; i--) if (ws[i].R.Contains(p)) return ws[i]; return null; }
    // The widget list is rebuilt (new objects) on EVERY paint, and a paint runs between mouse down and up (OnMouseDown
    // invalidates). So the same button is a different object by the time of the click: compare by kind, place and text,
    // never by reference, and run the CURRENT widget's action. (Reference comparison dropped every mouse click.)
    static bool Same(W a, W b) { return a != null && b != null && a.Kind == b.Kind && a.R == b.R && a.Text == b.Text; }

    [DllImport("user32.dll")] static extern bool ReleaseCapture();
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
    protected override void OnMouseMove(MouseEventArgs e) {
        var h = Hit(e.Location);
        bool same = h == null ? hover == null : Same(h, hover);
        if (!same) { hover = h; Cursor = h != null && h.Enabled ? (A.Hand ?? Cursors.Hand) : (A.Arrow ?? Cursors.Default); Invalidate(); }
    }
    protected override void OnMouseLeave(EventArgs e) { hover = null; Invalidate(); }
    protected override void OnMouseDown(MouseEventArgs e) {
        if (e.Button != MouseButtons.Left) return;
        var h = Hit(e.Location);
        if (h == null) { ReleaseCapture(); SendMessage(Handle, 0xA1, (IntPtr)2, IntPtr.Zero); return; }   // drag the window
        pressed = h; Invalidate();
    }
    protected override void OnMouseUp(MouseEventArgs e) {
        var h = Hit(e.Location); var p = pressed; pressed = null; Invalidate();
        if (h != null && Same(h, p) && h.Enabled) h.Click?.Invoke();
    }
    protected override void OnKeyDown(KeyEventArgs e) {
        if (e.KeyCode == Keys.Escape) { if (page == Page.Main || page == Page.Find) Close(); else Go(Page.Main); }
        if (e.KeyCode == Keys.Enter) { var gold = ws.LastOrDefault(w => (w.Style == "gold" || w.Style == "green") && w.Enabled && w.Kind == 0); gold?.Click?.Invoke(); }   // the page's main button (PLAY is green)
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
        msgButtons.Add(new W { Text = "OK", Style = "gold", Click = back ?? (() => Go(Page.Main)) });
        Go(Page.Message);
    }
    W ReportButton() { return new W { Text = "Bug report", Style = "blue", Click = () => { reportPlan = null; reportPath = null; Go(Page.Report); } }; }

    void Busy(bool on) { busy = on; if (on) anim.Start(); else anim.Stop(); Invalidate(); }
    // run work on a worker thread; StopException texts are shown to the player
    void Run(string start, Action work, Action done = null) {
        Busy(true); status = start; Invalidate();
        var t = new Thread(() => {
            string err = null, title = "Stopped";
            try { work(); }
            catch (StopException e) { err = e.Message; }
            catch (GuardException e) { err = e.Message; title = "Refused"; }
            catch (Exception e) { err = "Something went wrong: " + e.Message + "\n\nDetails are in stonehearth_expanded\\launcher.log."; title = "Error"; Log.W("error: " + e); }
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
        if (m.GameRunning()) { ShowMessage("Stopped", "Stonehearth is running. Close the game first, then press Install again.", null); return; }
        SaveBackup.Info si;
        try { si = SaveBackup.Measure(m.Game); }
        catch (Exception e) { AskInstallWithoutBackup(payload, "Your saves could not be read for the backup: " + e.Message, false); return; }
        if (si.Files == 0) { Log.W("save backup: no saves yet, nothing to back up before the install"); InstallNow(payload, null, false, "there are no saves yet in " + SaveBackup.SavesDir(m.Game) + ", so there was nothing to back up."); return; }
        RunBackup(true, r => InstallNow(payload, r, false, null), (err, cancelled) => AskInstallWithoutBackup(payload, err, cancelled));
    }
    void AskInstallWithoutBackup(string payload, string err, bool cancelled) {
        ShowAsk(cancelled ? "Save backup cancelled" : "Save backup failed", err + "\n\nInstall without a backup? The install does not touch your saves either way.", "Cancel",
                () => Go(Page.Main), new W { Text = "Install without a backup", Style = "grey", Click = () => InstallNow(payload, null, true, err) });
    }
    // The Installed message always says what became of the save backup (user 2026-11-23): the full path of the zip it
    // wrote, with "Open backups folder"; or that none was made, and why.
    void InstallNow(string payload, SaveBackup.Result backup, bool withoutBackup, string why) {
        Go(Page.Main);
        if (withoutBackup) Log.W("install: without a save backup (the player chose it)");
        string saved = backup != null ? BackedUpText(backup) + "\n\n"
                     : withoutBackup ? "Installed WITHOUT a save backup (you chose it). The backup did not work: " + why + "\n\n"
                     : why != null ? "No save backup: " + why + "\n\n" : "";
        var extra = new List<W>();
        if (backup != null) extra.Add(new W { Text = "Open backups folder", Style = "grey", Click = () => OpenBackups(() => Go(Page.Main)) });
        // the desktop shortcut, asked at install (user, beta 2 play test L6; Settings has the same button)
        extra.Add(new W { Text = "Create desktop shortcut", Style = "grey", Click = () => {
            try { AppContext_.CreateShortcut(m); status = ReadyStatus(m.Ace()) + "; desktop shortcut created"; } catch (Exception e) { status = "Could not create the desktop shortcut: " + e.Message; }
            AfterInstalled();
        } });
        Run("Installing…", () => { m.Progress = SetStatus; m.Install(payload, ctx.ExeDir); }, () => {
            status = ReadyStatus(m.Ace()); sub = "";   // (L12: no install path on the main page; Settings shows the game folder)
            ShowMessage("Installed", "Stonehearth Expanded is installed in\n" + WrapPath(m.Sh) + "\n\n" + saved + (m.InstallNotice != null ? m.InstallNotice + "\n\n" : "") +
                (m.MoveLines.Count > 0 ? string.Join("\n", m.MoveLines) + "\n\n" : "") +
                // a setup install keeps this folder (its uninstaller, the payload the next update reads): only the
                // downloaded setup file may go; an unzipped release folder may go as a whole
                (AppContext_.SetupFolder(ctx.ExeDir)
                    ? "Create a desktop shortcut \"Stonehearth Expanded\"? It starts the launcher. You can delete the downloaded setup file afterwards."
                    : "Create a desktop shortcut \"Stonehearth Expanded\"? It starts the launcher; you can delete the downloaded folder afterwards."),
                AfterInstalled, extra.ToArray());
        });
    }
    // After the Installed message: Steam's Play button, asked ONCE per install (user 2026-11-23: opt-in, never silent)
    void AfterInstalled() {
        // (an elevated launcher does not change Steam's settings: asked at the next normal start instead, M2)
        if (Elevation.Elevated()) { Go(Page.Main); return; }
        string st = ctx.LaunchOptionStatus(m);
        if (m.S.LaunchOptionOffered || st == "set" || st == "set by something else" || st == "no Steam account has Stonehearth") { Go(Page.Main); return; }
        m.S.LaunchOptionOffered = true; SaveSettings();
        ShowAsk("Steam's Play button",
            // (beta 3 A2: Steam's own Play already runs Stonehearth Expanded, our Lua DLL loads the hook; the launch option is
            // only for players who want this launcher on every start)
            "Open this launcher every time you press Play in Steam?\n\n" +
            "Steam's Play button already starts the game with Stonehearth Expanded. With \"Set it for me\" it opens this launcher " +
            "first: Lower memory use, the start-up progress, and a message if something goes wrong. \"Set it for me\" puts this " +
            "launcher into Stonehearth's launch options in Steam. Steam has to be closed for that (the launcher can close it for " +
            "you); a copy of Steam's settings file is kept, and Settings → Steam's Play button → Remove puts it back exactly.\n\n" +
            "Or leave Steam as it is. You can decide later in Settings.",
            "Not now", () => Go(Page.Main), new W { Text = "Set it for me", Style = "grey", Click = () => DoLaunchOptionSet(() => Go(Page.Main)) });
    }

    // ---- Steam's Play button: "Set it for me" / "Remove" (SteamConfig.cs; Steam must be closed)
    void DoLaunchOptionSet(Action back) {
        if (!m.Installed) { ShowMessage("Steam's Play button", "Install Stonehearth Expanded first.", back); return; }
        if (Elevation.Elevated()) { Log.W("elevated (run as administrator): refused Set it for me"); ShowMessage("Running as administrator", Elevation.Text, back); return; }
        if (SteamConfig.Running()) { AskCloseSteam("is written", () => DoLaunchOptionSetNow(back), back); return; }
        DoLaunchOptionSetNow(back);
    }
    void DoLaunchOptionSetNow(Action back) {
        List<string> lines = null; string exe = AppContext_.InstalledLauncher(m);
        Run("Setting Steam's launch option for Stonehearth…", () => { lines = SteamConfig.Set(ctx.SteamDir, m.Sh, exe); }, () => {
            bool any = SteamConfig.Load(m.Sh).Changes.Count > 0;
            ShowMessage("Steam's Play button",
                (any ? "Done: Steam's Play button now starts Stonehearth through this launcher.\n\n" : "Nothing was changed.\n\n") + LaunchOptionLines(lines) +
                (any ? "\n\nSettings → Steam's Play button → Remove puts it back exactly as it was." : "") + "\n\nYou can start Steam again.", back);
        });
    }
    void DoLaunchOptionRemove(Action back) {
        if (SteamConfig.Running()) { AskCloseSteam("is put back", () => DoLaunchOptionRemoveNow(back), back); return; }
        DoLaunchOptionRemoveNow(back);
    }
    void DoLaunchOptionRemoveNow(Action back) {
        List<string> lines = null;
        Run("Putting Steam's launch option back…", () => { lines = SteamConfig.Remove(m.Sh); }, () =>
            ShowMessage("Steam's Play button", "Steam's launch option for Stonehearth:\n\n" + LaunchOptionLines(lines) + "\n\nYou can start Steam again.", back));
    }
    // a path in a line ("... kept: C:\...") wrapped readably, as the backup messages do
    string LaunchOptionLines(List<string> lines) {
        return string.Join("\n", (lines ?? new List<string>()).Select(l => {
            var mm = System.Text.RegularExpressions.Regex.Match(l, @"[A-Za-z]:\\.*\.bak$");   // the copy's path at the end of a line
            return mm.Success ? l.Substring(0, mm.Index) + "\n" + WrapPath(mm.Value) : l;
        }));
    }
    // Steam is running: offer Steam's own graceful shutdown (never killed), or the player closes it
    void AskCloseSteam(string what, Action then, Action back) {
        ShowAsk("Steam is running",
            "Steam must be closed while Stonehearth's launch option " + what + ": Steam keeps its settings in memory and writes them back when it closes.\n\n" +
            "\"Close Steam now\" asks Steam to exit (as Steam's menu → Exit does) and waits for it. Or close Steam yourself, then press the button again.",
            "Cancel", back, new W { Text = "Close Steam now", Style = "grey", Click = () => {
                bool closed = false;
                Run("Asking Steam to close…", () => { closed = SteamConfig.CloseSteam(ctx.SteamDir, 60, SetStatus); }, () => {
                    if (closed) then();
                    else ShowMessage("Steam is still running", "Steam did not close within a minute. Close it yourself (Steam's menu → Exit), then try again.", back);
                });
            } });
    }
    // "Your saves were backed up to:" + the zip's full path (wrapped) + what is in it
    static string BackedUpText(SaveBackup.Result r) {
        return "Your saves were backed up to:\n" + WrapPath(r.Zip) + "\n(" + r.Files + (r.Files == 1 ? " file, " : " files, ") + SaveBackup.Mb(r.Bytes) + ", checked)";
    }

    // a save backup on its own thread: progress in the status line and the well, cancel through backupCancel
    void RunBackup(bool auto, Action<SaveBackup.Result> ok, Action<string, bool> fail) {
        backupCancel = false; backupRunning = true; progressFrac = 0; Busy(true);
        string head = auto ? "Backing up your saves before the install… " : "Backing up your saves… ";
        status = head; Log.W("window status: " + head.TrimEnd());
        string game = m.Game;
        var t = new Thread(() => {
            SaveBackup.Result r = null; string err = null; bool cancelled = false;
            try {
                r = SaveBackup.Run(game, auto, (d, tot, phase) => {
                    float pf = tot > 0 ? (float)((double)d / tot) : 0; progressFrac = pf;
                    status = (phase == "check" ? "Checking the backup… " : head) + (int)(pf * 100) + " %  (" + SaveBackup.Mb(d) + " of " + SaveBackup.Mb(tot) + ")";
                }, () => backupCancel);
            }
            catch (BackupCancelledException e) { err = e.Message; cancelled = true; }
            catch (StopException e) { err = e.Message; }
            catch (GuardException e) { err = e.Message; }
            catch (Exception e) { err = "The save backup failed: " + e.Message; Log.W("save backup: " + e); }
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
        if (m.GameRunning()) { ShowMessage("Saves", "Stonehearth is running. Close the game first: a save being written would not be a good copy.", () => Go(Page.Saves)); return; }
        RunBackup(false,
            r => {
                if (r == null) { ShowMessage("Saves backed up", "No save backup: there are no saves yet in " + WrapPath(SaveBackup.SavesDir(m.Game)) + ", so nothing was written.", () => Go(Page.Saves)); return; }
                ShowMessage("Saves backed up", BackedUpText(r) + "\n\n" + SaveBackup.HowToRestore(m.Game),
                            () => Go(Page.Saves), new W { Text = "Open backups folder", Style = "grey", Click = () => OpenBackups(() => Go(Page.Saves)) });
            },
            (err, cancelled) => ShowMessage(cancelled ? "Save backup cancelled" : "Save backup failed",
                                            "No save backup was made: " + err + (err.Contains("Nothing was written") ? "" : " Nothing was written; your saves are untouched."), () => Go(Page.Saves)));
    }
    // Explorer on the backups folder; on an error a message whose OK goes to `back` (default: the Saves page)
    void OpenBackups(Action back = null) {
        string d = SaveBackup.Dir;
        if (TestNoBrowser()) { Log.W("saves: TEST: Explorer not opened (SHEXP_TEST_NO_BROWSER): " + d); return; }
        try { d = SaveBackup.WriteDir(); Fs.CheckUserFile(Path.Combine(d, "x")); Directory.CreateDirectory(d); LetOthersUp(); Process.Start(SysExe.Explorer, GameStarter.Q(d)); }   // (a dev build without its test folder: refused)
        catch (Exception e) { ShowMessage("Saves", "Could not open " + WrapPath(d) + ": " + e.Message, back ?? (() => Go(Page.Saves))); }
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
        using (var d = new FolderBrowserDialog { Description = "The folder for your save backups (not in the game folder). The backups made so far stay where they are.", ShowNewFolderButton = true }) {
            try { if (Directory.Exists(SaveBackup.Dir)) d.SelectedPath = SaveBackup.Dir; } catch { }
            if (d.ShowDialog(this) != DialogResult.OK || string.IsNullOrEmpty(d.SelectedPath)) return false;
            pick = d.SelectedPath; return true;
        }
    }
    // Change… (a folder) / Default (null): the message says where new backups go and where the earlier ones stay
    void SetBackupDir(string dir) {
        Manager.BackupDirChange c;
        try { c = m.SetBackupDir(dir); }
        catch (StopException e) { ShowMessage("Save backups", "That folder is not used for the backups: " + e.Message, () => Go(Page.Saves)); return; }
        catch (Exception e) { ShowMessage("Save backups", "The folder could not be set: " + e.Message, () => Go(Page.Saves)); return; }
        string text = (c.Same ? "Save backups already go to:\n" : "New save backups go to:\n") + WrapPath(c.Now, 66);
        if (c.OldCount > 0) text += "\n\n" + (c.OldCount == 1 ? "The backup made before stays in\n" : "The " + c.OldCount + " backups made before stay in\n") + WrapPath(c.Before, 66) + "\n(they were not moved).";
        if (!string.Equals(c.Effective, c.Now, StringComparison.OrdinalIgnoreCase)) text += "\n\nDev build: SHEXP_TEST_BACKUP_DIR wins, backups go to\n" + WrapPath(c.Effective, 66);
        ShowMessage("Save backups", text, () => Go(Page.Saves));
    }
    // the Saves page (Settings -> Saves…): what is there, where the backups go, Back up now, how to restore by hand
    void PaintSaves(Graphics g) {
        var win = Rc(56, 30, LW - 112, 360);
        float y = Window(g, "Saves & backups", win) / S, x0 = 76, x1 = LW - 76;
        AddClose(Rc(LW - 56 - 42, 35, 33, 33), () => { if (!backupRunning) Go(Page.Settings); });
        var si = savesInfo;
        Body(g, si == null ? "Your saves could not be read (" + SaveBackup.SavesDir(m.Game) + ")." : si.Files == 0 ? "No saves yet in " + SaveBackup.SavesDir(m.Game) + "." :
                "Your saves: " + si.Saves + (si.Saves == 1 ? " save, " : " saves, ") + SaveBackup.Mb(si.Bytes) + " in " + SaveBackup.SavesDir(m.Game) + ".", Rc(x0, y, x1 - x0, 36), 12.5f);
        y += 40;
        // the folder's full path on lines of its own (user 2026-11-23); the keep rules go with "No backups yet" (the list
        // takes their place once there are backups; the README has them too). Change… / Default next to it (user
        // 2026-11-23: "allow users to change backup location in the launcher settings"); a long path gets a smaller font
        string bdir = SaveBackup.Dir; float tw = x1 - x0 - 196;
        if (logShown) Log.W("window saves folder: " + bdir + "; chosen: " + (SaveBackup.IsChosen ? SaveBackup.FolderFor(SaveBackup.Chosen) : "none"));   // (bug reports; gui_test)
        Body(g, "Backups go to (kept when you uninstall):", Rc(x0, y, tw, 18), 11.5f, Muted, true);
        bool longPath = WrapPath(bdir, 44).Split('\n').Length > 2;
        Body(g, WrapPath(bdir, longPath ? 54 : 44), Rc(x0, y + 18, tw, 40), longPath ? 9.5f : 11.5f, Muted);
        Button(Rc(x1 - 188, y + 6, 100, 32), "Change…", "grey", 13, DoChangeBackupDir, !busy && !backupRunning && m.Installed);
        Button(Rc(x1 - 80, y + 6, 80, 32), "Default", "grey", 13, () => SetBackupDir(null), !busy && !backupRunning && m.Installed && SaveBackup.IsChosen);
        y += 62;
        var list = backups ?? new List<SaveBackup.Existing>();
        Body(g, list.Count == 0 ? "No backups yet. Install makes one first; the last " + SaveBackup.KeepAuto + " automatic ones are kept, the ones you make here are never removed." : string.Join("\n", list.Take(3).Select(b => b.Time.ToString("yyyy-MM-dd HH:mm") + "    " + SaveBackup.Mb(b.Bytes) + "    " +
                (b.Auto ? "automatic, before Install" : "made here"))) + (list.Count > 3 ? "    (" + list.Count + " in all)" : ""), Rc(x0, y, x1 - x0, 54), 11.5f);
        y += 58;
        Body(g, SaveBackup.HowToRestore(m.Game), Rc(x0, y, x1 - x0, 32), 10.5f, Muted);
        y += 36;
        if (backupRunning) { Body(g, status, Rc(x0, y, x1 - x0, 18), 11.5f, null, true); ProgressBar(g, Rc(x0, y + 22, x1 - x0, 12)); }
        else {
            Button(Rc(x0, y, 180, 32), "Open backups folder", "grey", 13, () => OpenBackups(), !busy);
            Button(Rc(x0 + 188, y, 130, 32), "Game folder", "grey", 13, () => { LetOthersUp(); Process.Start(SysExe.Explorer, GameStarter.Q(m.Game)); }, !busy);
        }
        float by = 30 + 360 - 58;
        if (backupRunning) Button(Rc(x0, by, 160, 40), "Cancel", "grey", 16, () => { backupCancel = true; }, true);
        else Button(Rc(x0, by, 160, 40), "Back up now", "gold", 16, DoBackupNow, !busy && si != null && si.Files > 0);
        Button(Rc(x1 - 100, by, 100, 40), "Back", "grey", 15, () => Go(Page.Settings), !busy);
    }
    // a question: the gold button says okText (the safe answer, also Enter), the extra buttons the other answers
    void ShowAsk(string title, string text, string okText, Action back, params W[] extra) {
        ShowMessage(title, text, back, extra);
        msgButtons[msgButtons.Count - 1].Text = okText;
    }

    void DoPlay() {
        Go(Page.Main);
        if (Elevation.Elevated()) { Log.W("elevated (run as administrator): refused PLAY"); ShowMessage("Running as administrator", Elevation.Text, () => Go(Page.Main)); return; }   // (M2)
        gameStarted = false; noticeShown = false;
        var args = ctx.SteamCommand?.Skip(1).ToList();
        // Discord: "Starting the game" from now; the game's hook shows the same card, then its own (the start time is
        // handed over), and ours is cleared once the game is ready
        long playStart = Presence.Now(); Presence.Show(Presence.StartingText, playStart);
        Run("Checking the game files…", () => {
            try {
                var outcome = ctx.PlayExpanded(m, SetStatus, OnStart, args, playStart);
                if (outcome == StartOutcome.Failed || outcome == StartOutcome.Exited || outcome == StartOutcome.Guard)
                    throw new StopException((lastStart ?? "The game did not start.") + (m.Notice != null ? "\n\n" + m.Notice : ""));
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
            if (m.Notice != null && !noticeShown) { noticeShown = true; ShowMessage(m.StartUnmodded ? "Smart App Control is on" : "Please read", m.Notice, () => Go(Page.Main)); }
            if (e.Outcome == StartOutcome.Running && e.Text.StartsWith("Starting the game")) { gameStarted = true; StepAside("the game is starting"); }
            // a failed start gives PLAY and Play without Expanded back (review item 3: PLAY read "Close" and Play Vanilla stayed off);
            // if the game kept running without Stonehearth Expanded, the next start says so itself ("already running")
            if (e.Outcome == StartOutcome.Failed || e.Outcome == StartOutcome.Exited || e.Outcome == StartOutcome.Guard) { gameStarted = false; ComeBack("the start did not work"); }
            if (e.Outcome == StartOutcome.Ready) {
                gameStarted = true;
                Presence.Clear();   // the game's own card has taken over
                if (m.S.AutoClose && m.Notice == null) { var t = new System.Windows.Forms.Timer { Interval = 1200 }; t.Tick += (s, a) => { t.Stop(); Close(); }; t.Start(); }
                else sub = "The game is running. You can close the launcher.";
            }
            if (e.Outcome == StartOutcome.Slow) sub = "You can close the launcher; the game keeps running.";
            Invalidate();
        }
    }

    void DoPlayStock() {
        if (Elevation.Elevated()) { Log.W("elevated (run as administrator): refused Play without Expanded"); ShowMessage("Running as administrator", Elevation.Text, () => Go(Page.Main)); return; }   // (M2)
        Presence.Clear();   // Discord: the unmodded game has no card of ours (Discord's own game detection shows it)
        Run("Switching to the stock game…", () => {
            lastStart = null;
            try {
                if (ctx.PlayStock(m, SetStatus, e => { lastStart = e.Text; SetStatus(e.Text); }) != StartOutcome.Ready) throw new StopException(lastStart ?? "The game did not start.");
            } catch { Presence.Show(Presence.LauncherText, windowOpened); throw; }
        }, () => {
            status = "The unmodded game is starting. Play (Stonehearth Expanded) switches back next time.";
            StepAside("the unmodded game is starting");
            var t = new System.Windows.Forms.Timer { Interval = 2500 }; t.Tick += (s, a) => { t.Stop(); if (m.S.AutoClose) Close(); }; t.Start();
        });
    }

    void DoRepair() {
        string r = null;
        Run("Repairing (checking every file)…", () => { m.Progress = SetStatus; r = m.Repair(ctx.ExeDir); }, () => { status = r; ShowMessage("Repair", r, () => Go(Page.Settings)); });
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
        Run("Collecting the report (names and paths are removed)…", () => { plan = BugReport.Build(m.Game, m, lastRunVerdict); }, () => {
            reportPlan = plan; Log.W("bug report: preview: " + plan.Texts.Count + " files, " + plan.Removed.Paths + " paths / " + plan.Removed.Names + " names removed, " +
                                     plan.Errors.Count + " error kinds, " + plan.Notes.Count + " note(s)");
            Go(Page.Report);
        });
    }
    void LookInside() {
        string dir = null;
        try { dir = BugReport.WritePreview(reportPlan); } catch (Exception e) { status = "Could not write the preview: " + e.Message; Invalidate(); return; }
        Log.W("bug report: look inside: " + reportPlan.Texts.Count + " files in the TEMP preview folder");
        if (TestNoBrowser()) { Log.W("bug report: TEST: Explorer not opened (SHEXP_TEST_NO_BROWSER)"); return; }
        try { LetOthersUp(); Process.Start(new ProcessStartInfo(SysExe.Explorer, GameStarter.Q(dir)) { UseShellExecute = false, WorkingDirectory = Path.GetTempPath() }); } catch (Exception e) { status = "Could not open Explorer: " + e.Message; Invalidate(); }
    }
    void DoReportSave() {
        string path = null, outDir = TestReportDir(); var plan = reportPlan;
        Run("Saving the bug report…", () => { path = BugReport.Write(plan, withDumps, outDir); },
            () => { reportPath = path; status = "Bug report saved."; Go(Page.Report); OpenIssuePage(); });
    }
    // the new-issue page in the player's browser (versions, environment, the error digest: nothing personal)
    void OpenIssuePage() {
        if (reportPlan == null) return;
        string url = reportPlan.IssueUrl;
        Log.W("bug report: GitHub new-issue page, " + url.Length + " characters");
        if (TestNoBrowser()) { Log.W("bug report: TEST: browser not opened (SHEXP_TEST_NO_BROWSER): " + url); return; }
        // an elevated launcher opens no browser (it would run as administrator, M2): the page is named instead
        if (Elevation.Elevated()) { Log.W("elevated (run as administrator): no browser for the issue page"); status = "Running as administrator, so no browser was opened. Report the bug at " + Product.GitHubUrl + "/issues and attach the zip."; Invalidate(); return; }
        try { LetOthersUp(); Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
        catch (Exception e) { Log.W("bug report: browser: " + e.Message); status = "Could not open the browser (" + e.Message + "). Report the bug at " + Product.GitHubUrl + "/issues"; Invalidate(); }
    }

    // Uninstall puts back Steam's launch option that "Set it for me" wrote (its record is in stonehearth_expanded\, which goes): with
    // Steam running, first the choice to close it or to uninstall anyway (the message then says how to undo it by hand)
    void DoUninstall() {
        var lo = m.Installed ? SteamConfig.Load(m.Sh) : new SteamConfig.Record();
        if (lo.Changes.Count > 0 && SteamConfig.Running()) {
            AskCloseSteam("is put back by the uninstall", DoUninstallNow, () => Go(Page.Uninstall));
            msgButtons.Insert(0, new W { Text = "Uninstall anyway", Style = "grey", Click = DoUninstallNow });
            return;
        }
        DoUninstallNow();
    }
    void DoUninstallNow() {
        Manager.UninstallReport rep = null; bool fromSh = string.Equals(ctx.ExeDir, m.Sh, StringComparison.OrdinalIgnoreCase);
        string loText = null;
        Run("Uninstalling…", () => {
            m.Progress = SetStatus;
            var lo = SteamConfig.Load(m.Sh);
            if (lo.Changes.Count > 0) {
                if (SteamConfig.Running()) loText = "Steam was running, so Stonehearth's launch option in Steam was left as set. To undo it by hand (Steam: right-click Stonehearth → Properties → General → Launch options):\n" + SteamConfig.ManualUndo(lo);
                else { try { loText = "Steam's Play button:\n" + string.Join("\n", SteamConfig.Remove(m.Sh)); } catch (StopException e) { loText = "Steam's launch option could not be put back: " + e.Message + "\n" + SteamConfig.ManualUndo(lo); } }
            }
            rep = m.Uninstall(keepLogs, fromSh);
            AppContext_.RemoveShortcut(m);
        }, () => {
            // the six "stock    <file>" lines as one sentence (the list stays in launcher.log and in --cli uninstall)
            var stockLines = rep.Lines.Where(l => l.StartsWith("stock ")).ToList();
            foreach (var l in rep.Lines) Log.W("uninstall: " + l);
            string text = "Stonehearth Expanded was removed.\n\n" +
                (stockLines.Count == Known.Files.Length ? "All " + stockLines.Count + " game files it changed are stock again (checked byte for byte).\n" : "") +
                string.Join("\n", rep.Lines.Where(l => !(stockLines.Count == Known.Files.Length && l.StartsWith("stock ")))) +
                "\n\n" + Manager.GameFilesText +
                (rep.Leftovers.Count > 0 ? "\n\nOther files that were not there before the install (made by another program; not removed):\n" + string.Join("\n", rep.Leftovers.Take(8)) + (rep.Leftovers.Count > 8 ? "\n…" : "") : "") +
                (keepLogs ? "\n\nThe logs stay in " + Path.Combine(m.Sh, "logs") + "." : "") +
                (loText != null ? "\n\n" + loText : "");
            if (fromSh) {
                string selfNote = null;
                try { selfNote = AppContext_.ScheduleSelfRemoval(m.Sh, keepLogs); } catch (Exception e) { Log.W("self removal: " + e.Message); }
                if (selfNote != null) text += "\n\n" + selfNote;   // (as administrator: the folder stays, the player deletes it)
            }
            ShowMessage("Uninstalled", text, Close);
            deleteUninstallLog = !keepLogs;   // the TEMP log goes when the window closes (after the player has seen this)
            m = new Manager(ctx.Game);
        });
    }

    void ChooseFolder() {
        using (var d = new FolderBrowserDialog { Description = "Choose the Stonehearth folder (it holds x64\\Stonehearth.exe)" }) {
            if (d.ShowDialog(this) != DialogResult.OK) return;
            if (!File.Exists(Path.Combine(d.SelectedPath, "x64", "Stonehearth.exe"))) { ShowMessage("Not the game folder", "That folder has no x64\\Stonehearth.exe.", () => Go(Page.Find)); return; }
            if (Fs.Protected(d.SelectedPath)) { ShowMessage("Refused", "That folder is protected" + (Fs.DevGuard ? " (dev build: the live Steam library is never used)" : "") + ", on a network drive, or cannot be resolved.", () => Go(Page.Find)); return; }
            ctx.Game = Fs.Full(d.SelectedPath);
            LoadGame(); Invalidate();
        }
    }
}

}

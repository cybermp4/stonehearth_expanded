// Program.cs - entry point: --cli (no window), --cleanup (removal helper), else the launcher window.
// Started by Steam with the optional launch option `"...\StonehearthExpanded.exe" %command%`, the arguments are the
// root Stonehearth.exe and its arguments (S2 in docs\launcher_design.md section 4).
using System;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace ShExp {

static class Program {
    [DllImport("kernel32.dll")] static extern bool AttachConsole(int pid);
    [DllImport("kernel32.dll")] static extern IntPtr GetStdHandle(int n);

    [STAThread]
    static int Main(string[] args) {
        if (args.Length > 0 && (args[0] == "--cli" || args[0] == "--version")) {
            if (GetStdHandle(-11) == IntPtr.Zero) AttachConsole(-1);   // started from a console without redirection
            // English (scripts and tests read the output); SHEXP_LANG=<code> shows a language file's texts (Lang.cs)
            if (!string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("SHEXP_LANG"))) L.Use("en");
            return Cli.Run(args[0] == "--version" ? new[] { "--cli", "version" } : args);
        }
        AppContext_.SweepCleanupCopies();
        if (args.Length >= 3 && args[0] == "--cleanup") return AppContext_.Cleanup(args[1], int.Parse(args[2]), args.Length > 3 && args[3] == "keep-logs");

        L.Use(L.Auto);   // Windows' language until the game folder's launcher.ini is read (MainForm.LoadGame)
        bool created;
        using (var one = new Mutex(true, @"Local\StonehearthExpanded.Launcher", out created)) {
            if (!created) { MessageBox.Show(L.T("app.already_open", "The Stonehearth Expanded launcher is already open."), Product.Name); return 0; }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            // nothing unexpected ends the window without a word (pre-beta review item 11): logged, then said in plain words
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += (s, e) => Unexpected(e.Exception, false);
            AppDomain.CurrentDomain.UnhandledException += (s, e) => Unexpected(e.ExceptionObject as Exception, true);
            string game = null; var rest = args.ToList();
            int gi = rest.IndexOf("--game"); if (gi >= 0 && gi + 1 < rest.Count) { game = rest[gi + 1]; rest.RemoveRange(gi, 2); }
            string page = null;   // --page settings|report|uninstall: open on that page (screenshots, support)
            int pi = rest.IndexOf("--page"); if (pi >= 0 && pi + 1 < rest.Count) { page = rest[pi + 1]; rest.RemoveRange(pi, 2); }
            Application.Run(new MainForm(new AppContext_(game, rest.ToArray()), page));
        }
        return 0;
    }

    static int unexpectedShown;
    static void Unexpected(Exception e, bool fatal) {
        try { Log.W("unexpected error" + (fatal ? " (the launcher ends)" : "") + ": " + e); } catch { }
        if (Interlocked.Increment(ref unexpectedShown) > 3) return;   // no message storm
        try {
            MessageBox.Show(L.F("app.unexpected", "Something went wrong in the launcher: {0}", e?.Message ?? L.T("app.unknown_error", "unknown error")) + "\n\n" +
                            (Log.File_ != null ? L.F("app.details_in", "Details are in {0}.", Log.File_) : "") +
                            "\n\n" + (fatal ? L.T("app.must_close", "The launcher has to close. Your game files are not changed by this.") : L.T("app.can_go_on", "You can go on. If something looks wrong, restart the launcher.")),
                            Product.Name, MessageBoxButtons.OK, MessageBoxIcon.Warning);
        } catch { }
    }
}

}

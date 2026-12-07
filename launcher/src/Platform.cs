// Platform.cs - Windows, or Wine / Proton (Linux, Steam Deck, macOS)? User 2026-12-05: Linux / Steam Deck players run
// Stonehearth through Proton (Wine); nothing of ours is tested there. Detected as the hook does (linux_safe.md, the
// shared notes): ntdll.dll exports wine_get_version only under Wine; wine_get_host_version gives the host system.
// Under Wine the launcher leaves out what is Windows-only or cannot work from inside Wine:
//  - Lower memory use (the segment-heap copy of Stonehearth.exe: Wine has no segment heap; no exe edit at all);
//  - Smart App Control (a Windows 11 feature: "not present");
//  - Steam's launch option ("Set it for me" / Copy: Linux Steam runs launch options itself, a Windows path there fails);
//  - the Steam check before PLAY (Steam's own process is outside Wine) and starting Steam;
//  - its own Discord card while wine_safe is on (the hook turns its Discord connection off the same way);
//  - the administrator check (Wine has no UAC boundary; some Wine versions report every process as elevated).
// The Steam folder: the Linux Steam client's (STEAM_COMPAT_CLIENT_INSTALL_PATH, set by Steam for Proton) before the
// registry (inside a Proton prefix that names a stand-in folder without libraries); its libraries' Linux paths are read
// through Wine's Z: drive. Nothing found = the window's "Choose folder", as on Windows.
// Logged once as the first line of every launcher session (launcher.log) and in the bug report (system.txt, summary.txt,
// the GitHub issue). Never a path in it: Linux paths hold the user's name (BugReport.Redact removes those too).
// Dev builds only: SHEXP_FAKE_WINE=1 (or a version text) stands in for Wine on Windows, SHEXP_FAKE_WINE_HOST for the host
// ("Linux 6.1.52-valve16-1-neptune-61" if unset); offline_test.ps1 runs the Wine paths with them.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;

namespace ShExp {

public static class Platform {
    [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandleW(string name);
    [DllImport("kernel32", CharSet = CharSet.Ansi, BestFitMapping = false, ThrowOnUnmappableChar = true)] static extern IntPtr GetProcAddress(IntPtr module, string name);
    [DllImport("kernel32")] static extern IntPtr GetProcessHeap();
    [DllImport("kernel32")] static extern bool HeapFree(IntPtr heap, uint flags, IntPtr mem);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate IntPtr WineGetVersion();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate void WineGetHostVersion(out IntPtr sysname, out IntPtr release);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl, CharSet = CharSet.Unicode)] delegate IntPtr WineGetUnixFileName(string dosPath);

    static readonly object Gate = new object();
    static bool read, wine, fake;
    static string wineVersion, wineBuild, host, readError;

    static void Read() {
        lock (Gate) {
            if (read) return;
            read = true; fake = false;   // (release builds: never a fake)
#if !SHEXP_RELEASE
            // the hook's fake values (linux_safe.md): version "fake", build "SHEXP_FAKE_WINE", host "Linux fake"; the Proton /
            // Steam Deck hints still come from the environment (tests set STEAM_COMPAT_* / SteamDeck=1 too)
            string f = Environment.GetEnvironmentVariable("SHEXP_FAKE_WINE");
            if (!string.IsNullOrWhiteSpace(f) && f.Trim() != "0") {
                wine = true; fake = true;
                wineVersion = f.Trim() == "1" ? "fake" : Clean(f);
                wineBuild = "SHEXP_FAKE_WINE";
                string h = Environment.GetEnvironmentVariable("SHEXP_FAKE_WINE_HOST");
                host = string.IsNullOrWhiteSpace(h) ? "Linux fake" : Clean(h);
                return;
            }
#endif
            try {
                IntPtr nt = GetModuleHandleW("ntdll.dll");
                IntPtr gv = nt == IntPtr.Zero ? IntPtr.Zero : GetProcAddress(nt, "wine_get_version");
                if (gv == IntPtr.Zero) return;
                wine = true;
                wineVersion = Clean(Marshal.PtrToStringAnsi(((WineGetVersion)Marshal.GetDelegateForFunctionPointer(gv, typeof(WineGetVersion)))()));
                IntPtr gb = GetProcAddress(nt, "wine_get_build_id");   // optional: "wine-9.0 (Proton-9.0-4)"
                if (gb != IntPtr.Zero) wineBuild = Clean(Marshal.PtrToStringAnsi(((WineGetVersion)Marshal.GetDelegateForFunctionPointer(gb, typeof(WineGetVersion)))()));
                IntPtr gh = GetProcAddress(nt, "wine_get_host_version");
                if (gh != IntPtr.Zero) {
                    IntPtr sys, rel;
                    ((WineGetHostVersion)Marshal.GetDelegateForFunctionPointer(gh, typeof(WineGetHostVersion)))(out sys, out rel);
                    host = Clean((sys != IntPtr.Zero ? Marshal.PtrToStringAnsi(sys) : "?") + " " + (rel != IntPtr.Zero ? Marshal.PtrToStringAnsi(rel) : ""));
                }
            } catch (Exception e) { readError = e.GetType().Name + ": " + e.Message; }
        }
    }

    public static bool IsWine { get { Read(); return wine; } }
    public static bool IsFake { get { Read(); return fake; } }
    public static string WineVersion { get { Read(); return wineVersion; } }      // "9.0", "8.0-3 (Staging)", ...
    public static string WineBuild { get { Read(); return wineBuild; } }          // "wine-9.0 (Proton-9.0-4)" (null: not exported)
    public static string Host { get { Read(); return host; } }                    // "Linux 6.1.52-valve16-1-neptune-61", "Darwin 23.4.0"
    public static bool SteamDeck { get { return Env("SteamDeck") == "1"; } }      // Steam sets SteamDeck=1 on a Deck (Game Mode and desktop)
    public static bool SteamOS { get { return Env("SteamOS") == "1"; } }

    static string Env(string name) { string v = Environment.GetEnvironmentVariable(name); return string.IsNullOrWhiteSpace(v) ? null : v.Trim(); }
    // as the hook (linux_safe.md): printable ASCII only (others -> '?'), trimmed, at most 96 characters (texts from Wine
    // or the environment: the Wine build, a folder name)
    public static string Clean(string s, int max = 96) {
        if (s == null) return null;
        var sb = new StringBuilder();
        foreach (char c in s) sb.Append(c >= 0x20 && c < 0x7F ? c : '?');
        string r = sb.ToString().Trim();
        return r.Length > max ? r.Substring(0, max) : r;
    }
    // a Linux path ("/home/x/...") as Wine sees it (Z: is the Linux root in every Wine / Proton prefix); others unchanged
    public static string WinPath(string p) {
        if (string.IsNullOrWhiteSpace(p)) return null;
        p = p.Trim();
        return p.StartsWith("/") ? "Z:" + p.Replace('/', '\\') : p;
    }
    // the Linux path of a Windows path (Wine's kernel32!wine_get_unix_file_name), for messages a Linux player reads; null on
    // Windows or when Wine cannot say
    public static string HostPath(string winPath) {
        if (!IsWine || IsFake || string.IsNullOrEmpty(winPath)) return null;
        try {
            IntPtr k = GetModuleHandleW("kernel32.dll");
            IntPtr fn = k == IntPtr.Zero ? IntPtr.Zero : GetProcAddress(k, "wine_get_unix_file_name");
            if (fn == IntPtr.Zero) return null;
            IntPtr r = ((WineGetUnixFileName)Marshal.GetDelegateForFunctionPointer(fn, typeof(WineGetUnixFileName)))(winPath);
            if (r == IntPtr.Zero) return null;
            try { return DecodeUtf8(r); } finally { HeapFree(GetProcessHeap(), 0, r); }
        } catch { return null; }
    }
    static string DecodeUtf8(IntPtr p) {
        int n = 0; while (Marshal.ReadByte(p, n) != 0) n++;
        var b = new byte[n]; Marshal.Copy(p, b, 0, n);
        return Encoding.UTF8.GetString(b);
    }
    // the path to show a player: under Wine the Linux one (when Wine can say), else the path itself
    public static string Shown(string winPath) { return HostPath(winPath) ?? winPath; }

    // ---- Steam under Proton (environment Steam sets for a Proton start; Linux paths)
    // the Linux Steam client's folder, through Z: (null: not set, or no steamapps there)
    public static string LinuxSteamDir() {
        if (!IsWine) return null;
        string d = WinPath(Env("STEAM_COMPAT_CLIENT_INSTALL_PATH"));
        try { if (d != null && Directory.Exists(Path.Combine(d, "steamapps"))) return Path.GetFullPath(d); } catch { }
        return null;
    }
    // the folder of the app Steam started (Stonehearth itself when the launcher runs as its launch command), if it is a game folder
    public static string SteamGameDir() {
        if (!IsWine) return null;
        string d = WinPath(Env("STEAM_COMPAT_INSTALL_PATH"));
        try { if (d != null && File.Exists(Path.Combine(d, "x64", "Stonehearth.exe"))) return Path.GetFullPath(d); } catch { }
        return null;
    }
    // Proton, as the hook (linux_safe.md): "yes (compat data compatdata/253250; tools Proton 9.0 (Beta),
    // SteamLinuxRuntime_sniper; prefix version 9.0-302)" when Steam set STEAM_COMPAT_DATA_PATH or STEAM_COMPAT_TOOL_PATHS,
    // else "no". Names only, never a whole path (Linux paths hold the user's name): the compat data folder's last two
    // parts, each tool folder's name, and (ours) the Proton version that made or last updated the prefix (<data>\version)
    public static string ProtonText() {
        if (!IsWine) return null;
        string tools = Env("STEAM_COMPAT_TOOL_PATHS"), data = Env("STEAM_COMPAT_DATA_PATH");
        if (tools == null && data == null) return "no (not started by Steam with Proton)";
        var parts = new List<string>();
        if (data != null) parts.Add("compat data " + LastParts(data, 2));
        var names = new List<string>();
        if (tools != null)   // Linux: "/a/Proton 9.0:/b/SteamLinuxRuntime_sniper"; a Windows-style list (tests) uses ';'
            foreach (var t in tools.Split(tools.StartsWith("/") ? new[] { ':' } : new[] { ';' }, StringSplitOptions.RemoveEmptyEntries)) {
                string n = LastParts(t, 1);
                if (n.Length > 0 && !names.Contains(n)) names.Add(n);
            }
        if (names.Count > 0) parts.Add("tools " + string.Join(", ", names));
        if (data != null) {
            string v = null;
            try { string vf = Path.Combine(WinPath(data), "version"); if (File.Exists(vf)) v = Clean(File.ReadAllText(vf).Split('\n')[0], 40); } catch { }
            parts.Add("prefix version " + (string.IsNullOrEmpty(v) ? "unknown" : v));
        }
        return "yes (" + string.Join("; ", parts) + ")";
    }
    static string LastParts(string p, int n) {
        var segs = p.Split(new[] { '/', '\\' }, StringSplitOptions.RemoveEmptyEntries);
        return Clean(string.Join("/", segs.Skip(Math.Max(0, segs.Length - n)))) ?? "";
    }

    // ---- wine_safe: the hook's switch (features.ini / features.user.ini in x64\stonehearth_expanded, the user file wins;
    // default 1). On = the UI host goes straight to Classic and no Discord connection, under Wine only
    public static string Feature(string game, string key) {
        if (game == null) return null;
        string val = null;
        foreach (var f in new[] { "features.ini", "features.user.ini" }) {
            string p = Path.Combine(game, "x64", "stonehearth_expanded", f);
            try {
                if (!File.Exists(p)) continue;
                foreach (var raw in File.ReadAllLines(p)) {
                    string l = raw.Trim(); if (l.Length == 0 || l[0] == '#' || l[0] == ';') continue;
                    int eq = l.IndexOf('='); if (eq < 0) continue;
                    if (!string.Equals(l.Substring(0, eq).Trim(), key, StringComparison.OrdinalIgnoreCase)) continue;
                    string v = l.Substring(eq + 1).Trim(); int hash = v.IndexOf('#'); if (hash >= 0) v = v.Substring(0, hash).Trim();
                    val = v;
                }
            } catch { }
        }
        return val;
    }
    public static bool WineSafe(string game) { return Feature(game, "wine_safe") != "0"; }
    static string WineSafeText(string game) {
        string v = Feature(game, "wine_safe");
        return v == null ? "1 (default)" : v == "0" ? "0 (off)" : Clean(v, 10);
    }

    // ---- the platform in one line (launcher.log, first line of a session) and as lines (the bug report)
    public static string LogLine() {
        Read();
        if (!wine) return "platform: Windows build " + SegHeap.WindowsBuild() + (Environment.Is64BitOperatingSystem ? ", 64-bit" : ", 32-bit") +
                          (readError != null ? " (Wine check failed: " + readError + ")" : "");
        return "platform: Wine " + WineText() + " on " + (host ?? "an unknown host") +
               "; Proton " + ProtonText() + "; Steam Deck " + DeckText() +
               "; Windows build " + SegHeap.WindowsBuild() + " as Wine reports it; Windows-only parts off (lower memory use, Smart App Control, " +
               "Steam's launch option, the Steam check before PLAY, the administrator check)";
    }
    // "9.0, build wine-9.0 (Proton-9.0-4)" (+ the dev test's mark)
    static string WineText() {
        return (wineVersion ?? "?") + (wineBuild != null ? ", build " + wineBuild : "") + (fake ? " - FAKE (SHEXP_FAKE_WINE=1, developer test)" : "");
    }
    static string DeckText() { return SteamDeck ? "yes (SteamDeck=1" + (SteamOS ? ", SteamOS=1)" : ")") : "no" + (SteamOS ? " (SteamOS=1)" : ""); }
    public static string WineSafeLogLine(string game) {
        return "platform: wine_safe=" + WineSafeText(game) + (WineSafe(game) ? " (the hook: Classic UI, no Discord; the launcher's Discord card off)" : " (the player turned it off)");
    }
    // the bug report's lines (system.txt); game may be null
    public static List<string> ReportLines(string game) {
        Read();
        var r = new List<string>();
        if (!wine) { r.Add("Platform: Windows (no Wine)"); return r; }
        r.Add("Platform: Wine " + WineText() + " on " + (host ?? "an unknown host"));
        r.Add("Proton: " + ProtonText());
        r.Add("Steam Deck: " + DeckText());
        r.Add("wine_safe: " + WineSafeText(game));
        return r;
    }
    // the issue's (and summary.txt's) one line
    public static string IssueLine(string game) {
        Read();
        if (!wine) return null;
        return "**Platform:** Wine " + WineText() + " on " + (host ?? "an unknown host") + "; Proton " + ProtonText() +
               "; Steam Deck " + DeckText() + "; wine_safe " + WineSafeText(game);
    }
}

}

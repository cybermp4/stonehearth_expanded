// GameLocator.cs - find the Steam install of Stonehearth (libraryfolders.vdf + appmanifest_253250.acf), read Steam's
// state (running, logged-in user, the game's launch options). Read-only: never writes any Steam file.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using Microsoft.Win32;

namespace ShExp {

// Valve KeyValues text: "key" "value" pairs and "key" { ... } blocks; keys are case-insensitive.
public class Vdf {
    public readonly Dictionary<string, object> Root = new Dictionary<string, object>(StringComparer.OrdinalIgnoreCase);
    public static Vdf Parse(string text) {
        var v = new Vdf(); int i = 0;
        ParseBlock(text, ref i, v.Root, false);
        return v;
    }
    static void Skip(string t, ref int i) {
        while (i < t.Length) {
            if (char.IsWhiteSpace(t[i])) { i++; continue; }
            if (t[i] == '/' && i + 1 < t.Length && t[i + 1] == '/') { while (i < t.Length && t[i] != '\n') i++; continue; }
            break;
        }
    }
    static string Token(string t, ref int i) {
        Skip(t, ref i);
        if (i >= t.Length) return null;
        if (t[i] == '"') {
            var sb = new StringBuilder(); i++;
            while (i < t.Length && t[i] != '"') {
                if (t[i] == '\\' && i + 1 < t.Length) {
                    char n = t[i + 1];
                    sb.Append(n == 'n' ? '\n' : n == 't' ? '\t' : n); i += 2; continue;
                }
                sb.Append(t[i++]);
            }
            i++; return sb.ToString();
        }
        if (t[i] == '{' || t[i] == '}') return t[i++].ToString();
        int s = i; while (i < t.Length && !char.IsWhiteSpace(t[i]) && t[i] != '{' && t[i] != '}' && t[i] != '"') i++;
        return t.Substring(s, i - s);
    }
    static void ParseBlock(string t, ref int i, Dictionary<string, object> into, bool nested) {
        while (true) {
            int save = i; string k = Token(t, ref i);
            if (k == null) return;
            if (k == "}") { if (nested) return; continue; }
            int save2 = i; string v = Token(t, ref i);
            if (v == null) return;
            if (v == "{") { var d = new Dictionary<string, object>(StringComparer.OrdinalIgnoreCase); ParseBlock(t, ref i, d, true); into[k] = d; }
            else into[k] = v;
        }
    }
    public static Dictionary<string, object> Obj(Dictionary<string, object> d, params string[] path) {
        object o = d;
        foreach (var p in path) { var dd = o as Dictionary<string, object>; if (dd == null || !dd.TryGetValue(p, out o)) return null; }
        return o as Dictionary<string, object>;
    }
    public static string Str(Dictionary<string, object> d, string key) {
        object o; return d != null && d.TryGetValue(key, out o) ? o as string : null;
    }
}

public class GameCandidate {
    public string Dir;
    public string Library;
    public string BuildId;
    public override string ToString() { return Dir + (BuildId != null ? " (build " + BuildId + ")" : ""); }
}

public static class Steam {
    public static string SteamDir() {
        // Wine / Proton: the Linux Steam client's folder first (a Proton prefix's registry names a stand-in folder without
        // libraries; Platform.cs). Not found = the registry's, then the window's "Choose folder"
        string linux = Platform.LinuxSteamDir();
        if (linux != null) return linux;
        foreach (var (hive, key, val) in new[] {
            (Registry.CurrentUser, @"Software\Valve\Steam", "SteamPath"),
            (Registry.LocalMachine, @"SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath"),
            (Registry.LocalMachine, @"SOFTWARE\Valve\Steam", "InstallPath") }) {
            try {
                using (var k = hive.OpenSubKey(key)) {
                    var s = k?.GetValue(val) as string;
                    if (!string.IsNullOrEmpty(s) && Directory.Exists(s)) return Path.GetFullPath(s.Replace('/', '\\'));
                }
            } catch { }
        }
        return null;
    }

    // library roots from steamapps\libraryfolders.vdf (new format: "0" { "path" "..." }, old: "1" "D:\\Games")
    public static List<string> Libraries(string steamDir) {
        var libs = new List<string>();
        if (steamDir == null) return libs;
        libs.Add(steamDir);
        string f = Path.Combine(steamDir, "steamapps", "libraryfolders.vdf");
        if (!File.Exists(f)) return libs;
        // read shared (Steam may be writing it) and never fatal: a failure only means "the default library" (review item 11)
        Dictionary<string, object> root;
        try {
            string text; using (var s = new FileStream(f, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) using (var r = new StreamReader(s)) text = r.ReadToEnd();
            var top = Vdf.Parse(text).Root;
            root = Vdf.Obj(top, "libraryfolders") ?? Vdf.Obj(top, "LibraryFolders");
        } catch (Exception e) { Log.W("reading " + f + ": " + e.Message); return libs; }
        if (root == null) return libs;
        foreach (var kv in root) {
            int n; if (!int.TryParse(kv.Key, out n)) continue;
            string p = kv.Value is string ? (string)kv.Value : Vdf.Str(kv.Value as Dictionary<string, object>, "path");
            if (string.IsNullOrEmpty(p)) continue;
            if (Platform.IsWine) p = Platform.WinPath(p);   // the Linux client's "/home/<user>/..." libraries, through Z:
            try { p = Path.GetFullPath(p); } catch { continue; }
            if (!libs.Any(x => string.Equals(x.TrimEnd('\\'), p.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))) libs.Add(p);
        }
        return libs;
    }

    public static List<GameCandidate> FindGame(string steamDir) {
        var r = new List<GameCandidate>();
        // Wine / Proton: the game folder Steam named for this start (STEAM_COMPAT_INSTALL_PATH), first
        string started = Platform.SteamGameDir();
        if (started != null) r.Add(new GameCandidate { Dir = Fs.Full(started), Library = null, BuildId = null });
        foreach (var lib in Libraries(steamDir)) {
            string acf = Path.Combine(lib, "steamapps", "appmanifest_" + Product.AppId + ".acf");
            if (!File.Exists(acf)) continue;
            try {
                var st = Vdf.Obj(Vdf.Parse(File.ReadAllText(acf)).Root, "AppState");
                string inst = Vdf.Str(st, "installdir");
                if (string.IsNullOrEmpty(inst)) continue;
                string dir = Path.Combine(lib, "steamapps", "common", inst);
                if (File.Exists(Path.Combine(dir, "x64", "Stonehearth.exe")) && !r.Any(x => string.Equals(x.Dir, Fs.Full(dir), StringComparison.OrdinalIgnoreCase)))
                    r.Add(new GameCandidate { Dir = Fs.Full(dir), Library = lib, BuildId = Vdf.Str(st, "buildid") });
            } catch (Exception e) { Log.W("could not read " + acf + ": " + e.Message); }
        }
        return r;
    }

    public static bool Running() {
        if (Process.GetProcessesByName("steam").Length == 0) return false;
        try { using (var k = Registry.CurrentUser.OpenSubKey(@"Software\Valve\Steam\ActiveProcess")) { return Convert.ToInt64(k?.GetValue("ActiveUser") ?? 0) != 0; } }
        catch { return true; }
    }
    public static uint ActiveUser() {
        try { using (var k = Registry.CurrentUser.OpenSubKey(@"Software\Valve\Steam\ActiveProcess")) { return Convert.ToUInt32(k?.GetValue("ActiveUser") ?? 0); } }
        catch { return 0; }
    }
    // (an elevated launcher starts neither: Steam or a browser would run as administrator, Elevation)
    public static void Start() { Elevation.Refuse("starting Steam"); Process.Start(new ProcessStartInfo("steam://open/main") { UseShellExecute = true }); }
    public static void OpenUrl(string u) { Elevation.Refuse("opening a web page"); Process.Start(new ProcessStartInfo(u) { UseShellExecute = true }); }

    // the game's launch options of the logged-in (or any) Steam user, from userdata\<id>\config\localconfig.vdf (read-only)
    public static string LaunchOptions(string steamDir) {
        if (steamDir == null) return null;
        var ids = new List<string>();
        uint u = ActiveUser(); if (u != 0) ids.Add(u.ToString());
        try { foreach (var d in Directory.GetDirectories(Path.Combine(steamDir, "userdata"))) { var n = Path.GetFileName(d); if (!ids.Contains(n)) ids.Add(n); } } catch { }
        foreach (var id in ids) {
            string f = Path.Combine(steamDir, "userdata", id, "config", "localconfig.vdf");
            if (!File.Exists(f)) continue;
            try {
                var root = Vdf.Parse(File.ReadAllText(f)).Root;
                var apps = Vdf.Obj(root, "UserLocalConfigStore", "Software", "Valve", "Steam", "apps") ?? Vdf.Obj(root, "UserLocalConfigStore", "Software", "Valve", "Steam", "Apps");
                var app = Vdf.Obj(apps, Product.AppId.ToString());
                if (app != null) return Vdf.Str(app, "LaunchOptions") ?? "";
            } catch { }
        }
        return null;
    }
}

}

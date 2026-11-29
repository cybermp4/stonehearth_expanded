// OldNames.cs - beta 1's names, before the rename to stonehearth_expanded (user 2026-11-23, beta 2; migration note:
// docs\rename_stonehearth_expanded.md). An install made by 1.0.0-beta1 keeps its files under <game>\shperf\ (install
// record, backups, patched smods, payload, logs, the launcher), x64\shperf\ (the hook) and shperf_cache\ (the hook's mod
// hash cache), and its user_settings.json keys start with "shperf". Manager moves them at the first Install or
// Uninstall (Manager.MoveOldLayout); until then the old layout is read as it is.
// Every line naming an old name carries the tag old-name-ok: tools\rename_shperf.ps1 leaves those lines alone.
using System;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace ShExp {

public static class OldNames {
    public const string ShDir = "shperf";                       // <game>\shperf\                     old-name-ok
    public const string HookDirRel = @"x64\shperf";               // the hook's folder                  old-name-ok
    public const string CacheDir = "shperf_cache";                // the hook's mod hash cache          old-name-ok
    public const string HookDll = "shperf_hook.dll";              // the hook                           old-name-ok

    // a beta 1 install record in that folder
    public static bool HasInstall(string oldSh) {
        return File.Exists(Path.Combine(oldSh, "install.json")) || File.Exists(Path.Combine(oldSh, "install.json.bak"));
    }
    // a relative path under one of the old folders, with the new folder name (null: not under one)
    public static string NewRel(string rel) {
        foreach (var pair in new[] { new[] { ShDir + @"\", Product.ShDir + @"\" }, new[] { HookDirRel + @"\", Product.HookDirRel + @"\" },
                                     new[] { CacheDir + @"\", Product.CacheDir + @"\" } })
            if (rel.StartsWith(pair[0], StringComparison.OrdinalIgnoreCase)) return pair[1] + rel.Substring(pair[0].Length);
        return null;
    }

    // ---- user_settings.json: a key "shperf..." gets its new name ("shperf" -> stonehearth_expanded_options, "shperf_x"
    // -> stonehearth_expanded_x), unless a key of the new name is already in the file (the old one is then left: unread).
    // Text only, byte for byte otherwise (the file has case-duplicate keys: no JSON round trip). The same rule as
    // tools\rename_shperf.ps1 Convert-SettingsText.
    static readonly Regex OldKey = new Regex("\"(shperf(?:_[A-Za-z0-9_]*)?)\"(\\s*):", RegexOptions.CultureInvariant);   // old-name-ok
    public static string NewKey(string oldKey) {
        if (oldKey == ShDir) return "stonehearth_expanded_options";
        return "stonehearth_expanded" + oldKey.Substring(ShDir.Length);
    }
    public static string MigrateSettingsText(string text, out int renamed) {
        int n = 0;
        string r = OldKey.Replace(text, m => {
            string nk = NewKey(m.Groups[1].Value);
            if (text.IndexOf("\"" + nk + "\"", StringComparison.Ordinal) >= 0) return m.Value;
            n++;
            return "\"" + nk + "\"" + m.Groups[2].Value + ":";
        });
        renamed = n;
        return r;
    }
    // <game>\user_settings.json (the game must not run); returns the keys renamed. The file from before is kept once as
    // `before` (in our own folder: <game>\stonehearth_expanded\backup\, which the uninstall removes).
    static readonly Encoding Latin1 = Encoding.GetEncoding(28591);   // 1:1 bytes <-> chars
    public static int MigrateSettings(string game, string before) {
        string us = Path.Combine(game, "user_settings.json");
        if (!File.Exists(us) || Fs.IsLink(us)) return 0;
        byte[] raw = File.ReadAllBytes(us);
        string text = Latin1.GetString(raw);
        int n;
        string now = MigrateSettingsText(text, out n);
        if (n == 0) return 0;
        if (!File.Exists(before)) Fs.WriteAllBytes(before, raw);
        string tmp = Path.Combine(Path.GetDirectoryName(before), "user_settings.json.shexp_new");   // swept by Manager.SweepTemps
        Fs.WriteAllBytes(tmp, Latin1.GetBytes(now));
        Fs.Move(tmp, us, true);
        Log.W("user_settings.json: " + n + " key(s) from beta 1 renamed (shperf -> stonehearth_expanded); the file from before: " + before);   // old-name-ok
        return n;
    }
}

}

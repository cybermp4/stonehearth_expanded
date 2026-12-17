// Lang.cs - the launcher's texts in the player's language (docs\translation.md, "The launcher"; release item 13).
// The English is the source and stays in the code, like the game side's T('key', 'English'):
//   L.T("key", "English")                         a text
//   L.F("key", "English {0} ... {1}", a, b)        with values ({0} {1} ...: a translation may move them)
//   L.N("key", "{0} file", "{0} files", n, ...)    a count ({0} is n; {1}... the further values)
// Key and English must be plain string literals (joined with + is fine): launcher\tools\make_launcher_lang.ps1 collects
// them into launcher\lang\en.txt, the file translators copy. Every other language is launcher\lang\<code>.txt, embedded
// in the exe by build.cmd (resource ShExp.lang.<code>.txt). A text a language file lacks is shown in English.
// The language: launcher.ini "language" (Settings -> Language: Automatic / English / a language of the files),
// Automatic = Windows' display language when the exe has a file for it, else English. SHEXP_LANG (environment) wins
// (tests, support). --cli is always English unless SHEXP_LANG is set (scripts and tests read its output).
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;

namespace ShExp {

public static class L {
    public const string Auto = "auto";
    static Dictionary<string, string> tr = new Dictionary<string, string>(StringComparer.Ordinal);
    public static string Code { get; private set; } = "en";       // the language shown
    public static string Setting { get; private set; } = Auto;    // what was asked for: auto | en | <code>
    // translations: shrink a text that does not fit its place (the layout was made for the English), and the fonts of the
    // language file (lang.font_control / lang.font_body: the game's fonts have Latin letters only)
    public static bool Fit { get { return Code != "en"; } }
    public static FontFamily ControlFont { get; private set; }
    public static FontFamily BodyFont { get; private set; }

    // the languages this exe has: English and every embedded language file (code, its own name)
    public static List<KeyValuePair<string, string>> Available() {
        var r = new List<KeyValuePair<string, string>> { new KeyValuePair<string, string>("en", "English") };
        foreach (string code in EmbeddedCodes()) {
            string name; var d = Load(code);
            r.Add(new KeyValuePair<string, string>(code, d != null && d.TryGetValue("lang.name", out name) ? name : code));
        }
        return r;
    }
    static IEnumerable<string> EmbeddedCodes() {
        const string pre = "ShExp.lang.", suf = ".txt";
        return typeof(L).Assembly.GetManifestResourceNames()
            .Where(n => n.StartsWith(pre, StringComparison.Ordinal) && n.EndsWith(suf, StringComparison.Ordinal))
            .Select(n => n.Substring(pre.Length, n.Length - pre.Length - suf.Length))
            .Where(c => c != "en").OrderBy(c => c, StringComparer.Ordinal);
    }
    // Windows' display language (two letters, e.g. "ru"), and the code Automatic picks: that one if the exe has it
    // (Chinese: "zh-tw" for Traditional Chinese, "zh" for Simplified; see WindowsLanguage)
    public static string WindowsLanguage() {
        try {
            var c = CultureInfo.CurrentUICulture;
            string two = c.TwoLetterISOLanguageName.ToLowerInvariant();
            // Chinese: the two-letter code is "zh" for Simplified and Traditional alike; Traditional Chinese gets its own
            // code "zh-tw" (launcher\lang\zh-tw.txt), Simplified stays "zh" (a zh.txt later)
            if (two == "zh") return IsTraditionalChinese(c) ? "zh-tw" : "zh";
            return two;
        } catch { return "en"; }
    }
    // zh-TW, zh-HK, zh-MO (and zh-Hant...) are Traditional; zh-CN, zh-SG (and zh-Hans...) are Simplified
    static bool IsTraditionalChinese(CultureInfo c) {
        for (var x = c; x != null && x.Name.Length > 0; x = x.Parent) {
            string n = x.Name.ToLowerInvariant();
            if (n == "zh-hant" || n.StartsWith("zh-hant-", StringComparison.Ordinal)) return true;
            if (n == "zh-hans" || n.StartsWith("zh-hans-", StringComparison.Ordinal)) return false;
            if (n == "zh-tw" || n == "zh-hk" || n == "zh-mo") return true;
            if (n == "zh-cn" || n == "zh-sg" || n == "zh") return false;
            if (x.Parent == x) break;
        }
        return false;
    }
    public static string AutoCode() {
        string w = WindowsLanguage();
        return EmbeddedCodes().Contains(w) ? w : "en";
    }
    public static string NameOf(string code) {
        foreach (var kv in Available()) if (kv.Key == code) return kv.Value;
        return code;
    }

    // setting: "auto", "en" or a language code; an unknown code is English. SHEXP_LANG overrides it.
    public static void Use(string setting) {
        string env = Environment.GetEnvironmentVariable("SHEXP_LANG");
        Setting = string.IsNullOrWhiteSpace(setting) ? Auto : setting.Trim().ToLowerInvariant();
        string want = !string.IsNullOrWhiteSpace(env) ? env.Trim().ToLowerInvariant() : Setting;
        string code = want == Auto ? AutoCode() : want;
        Dictionary<string, string> d = code == "en" ? null : Load(code);
        if (d == null) code = "en";
        Code = code;
        tr = d ?? new Dictionary<string, string>(StringComparer.Ordinal);
        ControlFont = code == "en" ? null : Family(Meta("lang.font_control"));
        BodyFont = code == "en" ? null : Family(Meta("lang.font_body"));
        Log.W("language: " + Code + " (setting " + Setting + (string.IsNullOrWhiteSpace(env) ? "" : ", SHEXP_LANG=" + env.Trim()) + ", Windows " + WindowsLanguage() + ", " + tr.Count + " texts)");
    }
    static string Meta(string key) { string v; return tr.TryGetValue(key, out v) ? v : null; }
    // the body font of a language file (Settings' language list draws each language's own name in it: "Русский" while
    // the launcher shows English, whose game font has no Cyrillic); null = the font the window uses now (en, auto)
    static readonly Dictionary<string, FontFamily> bodyFonts = new Dictionary<string, FontFamily>(StringComparer.Ordinal);
    public static FontFamily BodyFontOf(string code) {
        if (string.IsNullOrEmpty(code) || code == "en" || code == Auto) return null;
        lock (bodyFonts) {
            FontFamily f;
            if (!bodyFonts.TryGetValue(code, out f)) {
                var d = Load(code); string names;
                f = d != null && d.TryGetValue("lang.font_body", out names) ? Family(names) : null;
                bodyFonts[code] = f;
            }
            return f;
        }
    }
    // the first installed family of a comma-separated list ("Segoe UI Black, Arial Black"); null = the game's font
    static FontFamily Family(string names) {
        if (string.IsNullOrWhiteSpace(names)) return null;
        foreach (string n in names.Split(',')) {
            try { var f = new FontFamily(n.Trim()); if (f.Name.Equals(n.Trim(), StringComparison.OrdinalIgnoreCase)) return f; } catch (ArgumentException) { }
        }
        return null;
    }

    public static string T(string key, string english) {
        string s; return !englishOnly && tr.TryGetValue(key, out s) && s.Length > 0 ? s : english;
    }
    // English on this thread while the scope is open, whatever the language (the bug report's files and GitHub issue are
    // read by the maintainers: the same code makes the player's text and the English one)
    [ThreadStatic] static bool englishOnly;
    public static IDisposable English() { return new EnglishScope(); }
    sealed class EnglishScope : IDisposable {
        readonly bool was;
        public EnglishScope() { was = englishOnly; englishOnly = true; }
        public void Dispose() { englishOnly = was; }
    }
    public static string F(string key, string english, params object[] values) { return Fill(T(key, english), values); }
    // a count: English one / other; a language file has the forms of its language (Russian: key.one, key.few, key.many)
    public static string N(string key, string one, string other, long n, params object[] values) {
        var all = new object[(values?.Length ?? 0) + 1]; all[0] = n; if (values != null) Array.Copy(values, 0, all, 1, values.Length);
        string s;
        if (!englishOnly && tr.Count > 0 && tr.TryGetValue(key + "." + PluralForm(Code, n), out s) && s.Length > 0) return Fill(s, all);
        return Fill(n == 1 ? one : other, all);
    }
    // the CLDR plural category for whole numbers
    public static string PluralForm(string code, long n) {
        n = Math.Abs(n);
        if (code == "ru" || code == "uk" || code == "be") {
            long d = n % 10, h = n % 100;
            if (d == 1 && h != 11) return "one";
            if (d >= 2 && d <= 4 && (h < 12 || h > 14)) return "few";
            return "many";
        }
        return n == 1 ? "one" : "other";
    }
    // the plural forms a language file needs for a count
    public static string[] PluralForms(string code) {
        return code == "ru" || code == "uk" || code == "be" ? new[] { "one", "few", "many" } : new[] { "one", "other" };
    }
    // {0} {1} ... replaced by the values (as string concatenation would write them); any other brace stays
    public static string Fill(string s, object[] values) {
        if (values == null || values.Length == 0 || s.IndexOf('{') < 0) return s;
        var sb = new StringBuilder(s.Length + 32);
        for (int i = 0; i < s.Length; i++) {
            if (s[i] == '{' && i + 2 < s.Length && char.IsDigit(s[i + 1])) {
                int j = i + 1, k = 0;
                while (j < s.Length && char.IsDigit(s[j])) { k = k * 10 + (s[j] - '0'); j++; }
                if (j < s.Length && s[j] == '}' && k < values.Length) { sb.Append(values[k]?.ToString() ?? ""); i = j; continue; }
            }
            sb.Append(s[i]);
        }
        return sb.ToString();
    }

    // an embedded language file: "key = text" per line, # comments; \n a line break, \\ a backslash, \t a tab
    static readonly Dictionary<string, Dictionary<string, string>> loaded = new Dictionary<string, Dictionary<string, string>>();
    static Dictionary<string, string> Load(string code) {
        lock (loaded) {
            Dictionary<string, string> d;
            if (loaded.TryGetValue(code, out d)) return d;
            d = null;
            try {
                using (var s = typeof(L).Assembly.GetManifestResourceStream("ShExp.lang." + code + ".txt")) {
                    if (s != null) using (var r = new StreamReader(s, new UTF8Encoding(false))) d = Parse(r.ReadToEnd());
                }
            } catch (Exception e) { Log.W("language file " + code + ": " + e.Message); d = null; }
            loaded[code] = d;
            return d;
        }
    }
    public static Dictionary<string, string> Parse(string text) {
        var d = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (string raw in text.Split('\n')) {
            string l = raw.TrimEnd('\r');
            if (l.Length == 0 || l.TrimStart().StartsWith("#", StringComparison.Ordinal)) continue;
            int eq = l.IndexOf('='); if (eq <= 0) continue;
            string k = l.Substring(0, eq).Trim(), v = l.Substring(eq + 1);
            if (v.StartsWith(" ", StringComparison.Ordinal)) v = v.Substring(1);
            d[k] = Unescape(v);
        }
        return d;
    }
    static string Unescape(string v) {
        if (v.IndexOf('\\') < 0) return v;
        var sb = new StringBuilder(v.Length);
        for (int i = 0; i < v.Length; i++) {
            if (v[i] == '\\' && i + 1 < v.Length) {
                char c = v[++i];
                sb.Append(c == 'n' ? '\n' : c == 't' ? '\t' : c);
                continue;
            }
            sb.Append(v[i]);
        }
        return sb.ToString();
    }
}

}

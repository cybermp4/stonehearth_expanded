// UserSettings.cs - the launcher's edits of the game's own <game>\user_settings.json (Settings -> Mods, WorkshopMods.cs;
// docs\launcher_design.md section 39). The file is the game's: tab-indented, "key" : value, CRLF, no byte order mark,
// and it can hold keys that differ only by case ("Brutal" and "brutal"). The rules are SteamConfig's for Steam's
// localconfig.vdf:
//  - never while the game runs (it keeps its settings in memory and writes the file back): the caller checks;
//  - a timestamped copy first, in the launcher's own folder (stonehearth_expanded\backup\user_settings.json.shexp_
//    <yyyyMMdd_HHmmss>.bak; the last 5 are kept; the uninstall removes the folder with the other backups);
//  - a TEXT edit of only the wanted keys: every other byte stays where it was. A missing key (or object, or the whole
//    file) is added in the file's own layout (its indent, its " : ", its line ends);
//  - the new file is read back from the disk and parsed twice (our positional parser: every key in file order, case and
//    duplicates kept; JavaScriptSerializer, as Manager.Ace reads the file) and compared with the file from before: every
//    other key and value the same, the wanted ones as wanted, the byte order mark as before. Any difference: the copy
//    goes back (checked by hash) and the player is told; nothing changed;
//  - refused before anything is written: a file that is not UTF-8 JSON, a wanted key that is there twice (exactly), a
//    key on the way that is not an object, a read-only file.
// Dev builds: SHEXP_TEST_US_TAMPER=add|other|target|case|bom spoils the written bytes on purpose (offline_test: the
// check must catch each and put the file back).
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;

namespace ShExp {

// JSON text with positions (RFC 8259, strict): lets one value be replaced or one member added while every other byte stays
public static class JsonText {
    public class Member { public string Key; public int KeyStart, KeyEnd; public Node Value; }
    public class Node {
        public char Kind;            // o object, a array, s string, n number, t true, f false, z null
        public int Start, End;       // the value's text [Start, End)
        public string Text;          // a string's value (decoded); a number or literal as written
        public List<Member> Members; // an object's members in file order (duplicates kept)
        public List<Node> Items;     // an array's items
        // the members with exactly this key (the game's keys are case-sensitive)
        public List<Member> Named(string key) { return Members == null ? new List<Member>() : Members.Where(x => x.Key == key).ToList(); }
    }
    public static Node Parse(string t) {
        int i = 0; var n = Value(t, ref i, 0); Ws(t, ref i);
        if (i != t.Length) throw new FormatException("text after the end (at " + i + ")");
        return n;
    }
    static void Ws(string t, ref int i) { while (i < t.Length && (t[i] == ' ' || t[i] == '\t' || t[i] == '\r' || t[i] == '\n')) i++; }
    static Node Value(string t, ref int i, int depth) {
        if (depth > 200) throw new FormatException("nested too deep");
        Ws(t, ref i);
        if (i >= t.Length) throw new FormatException("a value is missing at the end");
        var n = new Node { Start = i }; char c = t[i];
        if (c == '{') {
            n.Kind = 'o'; n.Members = new List<Member>(); i++; Ws(t, ref i);
            if (i < t.Length && t[i] == '}') { i++; n.End = i; return n; }
            while (true) {
                Ws(t, ref i);
                if (i >= t.Length || t[i] != '"') throw new FormatException("a key is missing (at " + i + ")");
                var mb = new Member { KeyStart = i }; mb.Key = Str(t, ref i); mb.KeyEnd = i;
                Ws(t, ref i);
                if (i >= t.Length || t[i] != ':') throw new FormatException("':' is missing (at " + i + ")");
                i++;
                mb.Value = Value(t, ref i, depth + 1); n.Members.Add(mb);
                Ws(t, ref i);
                if (i < t.Length && t[i] == ',') { i++; continue; }
                if (i < t.Length && t[i] == '}') { i++; n.End = i; return n; }
                throw new FormatException("',' or '}' is missing (at " + i + ")");
            }
        }
        if (c == '[') {
            n.Kind = 'a'; n.Items = new List<Node>(); i++; Ws(t, ref i);
            if (i < t.Length && t[i] == ']') { i++; n.End = i; return n; }
            while (true) {
                n.Items.Add(Value(t, ref i, depth + 1));
                Ws(t, ref i);
                if (i < t.Length && t[i] == ',') { i++; continue; }
                if (i < t.Length && t[i] == ']') { i++; n.End = i; return n; }
                throw new FormatException("',' or ']' is missing (at " + i + ")");
            }
        }
        if (c == '"') { n.Kind = 's'; n.Text = Str(t, ref i); n.End = i; return n; }
        foreach (var lit in new[] { "true", "false", "null" })
            if (string.CompareOrdinal(t, i, lit, 0, lit.Length) == 0) { n.Kind = lit[0] == 'n' ? 'z' : lit[0]; n.Text = lit; i += lit.Length; n.End = i; return n; }
        // a number: -?(0|[1-9][0-9]*)(.[0-9]+)?([eE][+-]?[0-9]+)?
        int s = i;
        if (i < t.Length && t[i] == '-') i++;
        if (i < t.Length && t[i] == '0') i++;
        else if (i < t.Length && t[i] >= '1' && t[i] <= '9') { while (i < t.Length && char.IsDigit(t[i]) && t[i] < 128) i++; }
        else throw new FormatException("not a value (at " + s + ")");
        if (i < t.Length && t[i] == '.') { i++; int d = i; while (i < t.Length && t[i] >= '0' && t[i] <= '9') i++; if (i == d) throw new FormatException("a number without digits after '.' (at " + s + ")"); }
        if (i < t.Length && (t[i] == 'e' || t[i] == 'E')) {
            i++; if (i < t.Length && (t[i] == '+' || t[i] == '-')) i++;
            int d = i; while (i < t.Length && t[i] >= '0' && t[i] <= '9') i++; if (i == d) throw new FormatException("a number without an exponent (at " + s + ")");
        }
        n.Kind = 'n'; n.End = i; n.Text = t.Substring(s, i - s); return n;
    }
    static string Str(string t, ref int i) {
        int s = i++; var sb = new StringBuilder();
        while (true) {
            if (i >= t.Length) throw new FormatException("a string is not closed (at " + s + ")");
            char c = t[i++];
            if (c == '"') return sb.ToString();
            if (c < 0x20) throw new FormatException("a control character in a string (at " + (i - 1) + ")");
            if (c != '\\') { sb.Append(c); continue; }
            if (i >= t.Length) throw new FormatException("a string is not closed (at " + s + ")");
            char e = t[i++];
            switch (e) {
                case '"': sb.Append('"'); break; case '\\': sb.Append('\\'); break; case '/': sb.Append('/'); break;
                case 'b': sb.Append('\b'); break; case 'f': sb.Append('\f'); break; case 'n': sb.Append('\n'); break;
                case 'r': sb.Append('\r'); break; case 't': sb.Append('\t'); break;
                case 'u':
                    int code;
                    if (i + 4 > t.Length || !int.TryParse(t.Substring(i, 4), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out code)) throw new FormatException("a bad \\u escape (at " + (i - 2) + ")");
                    sb.Append((char)code); i += 4; break;
                default: throw new FormatException("a bad escape \\" + e + " (at " + (i - 2) + ")");
            }
        }
    }
    // every key and value in file order with its path (keys quoted, so a key with '/' or '.' stays one key): a container
    // gives "{" / "}" ("[" / "]") entries around its members; a value "<kind>:<text>"
    public static List<KeyValuePair<string, string>> Flat(Node root) {
        var r = new List<KeyValuePair<string, string>>();
        Action<Node, string> walk = null;
        walk = (n, p) => {
            if (n.Kind == 'o') { r.Add(Kv(p, "{")); foreach (var m in n.Members) walk(m.Value, p + "/" + Quote(m.Key)); r.Add(Kv(p, "}")); }
            else if (n.Kind == 'a') { r.Add(Kv(p, "[")); for (int k = 0; k < n.Items.Count; k++) walk(n.Items[k], p + "/[" + k + "]"); r.Add(Kv(p, "]")); }
            else r.Add(Kv(p, n.Kind + ":" + n.Text));
        };
        walk(root, "");
        return r;
    }
    static KeyValuePair<string, string> Kv(string k, string v) { return new KeyValuePair<string, string>(k, v); }
    public static string Quote(string s) {
        var sb = new StringBuilder("\"");
        foreach (char c in s) {
            if (c == '"') sb.Append("\\\""); else if (c == '\\') sb.Append("\\\\");
            else if (c < 0x20) sb.Append("\\u").Append(((int)c).ToString("x4"));
            else sb.Append(c);
        }
        return sb.Append('"').ToString();
    }
}

public static class UserSettings {
    public static string PathOf(string game) { return Path.Combine(game, "user_settings.json"); }
    public const int KeepCopies = 5;
    // one wanted value: Path = the keys from the top; Value = bool, string, or an object as ordered key / value pairs
    // (List<KeyValuePair<string, object>>, values again bool / string / object)
    public class Change {
        public string[] Path; public object Value;
        public string Dotted { get { return string.Join(".", Path); } }
    }
    static readonly Encoding Latin1 = Encoding.GetEncoding(28591);           // 1:1 bytes <-> chars: positions are byte offsets
    static readonly Encoding StrictUtf8 = new UTF8Encoding(false, true);
    static JavaScriptSerializer Js() { return new JavaScriptSerializer { MaxJsonLength = int.MaxValue, RecursionLimit = 256 }; }

    // ---------------------------------------------------------------- the text edit
    // `text` (Latin-1, the bytes after a byte order mark; "" = no file) with every change made; StopException when a
    // change cannot be made safely (nothing is written then)
    public static string EditText(string text, List<Change> changes) {
        string us = "user_settings.json";
        if (text.Length == 0) text = "{\r\n}\r\n";   // a new file, in the game's layout
        foreach (var c in changes) {
            var root = JsonText.Parse(text);
            if (root.Kind != 'o') throw new StopException(L.F("us.not_object", "{0} does not hold a JSON object. Nothing was changed.", us));
            string nl = text.Contains("\r\n") ? "\r\n" : text.Contains("\n") ? "\n" : "\r\n";
            string unit = "\t", sep = " : ";
            if (root.Members.Count > 0) {
                var f = root.Members[0];
                if (OnlyWsBefore(text, f.KeyStart)) { string ind = LineIndent(text, f.KeyStart); if (ind.Length > 0) unit = ind; }
                string between = text.Substring(f.KeyEnd, f.Value.Start - f.KeyEnd);
                if (between.IndexOf('\n') < 0 && between.Trim() == ":") sep = between;
            }
            var node = root; int depth = 0; bool replaced = false;
            for (; depth < c.Path.Length; depth++) {
                var ms = node.Named(c.Path[depth]);
                string upTo = string.Join(".", c.Path.Take(depth + 1));
                if (ms.Count > 1) throw new StopException(L.F("us.duplicate", "{0} has the key {1} twice, so it is not clear which one the game reads. Nothing was changed.", us, upTo));
                if (ms.Count == 0) break;
                if (depth == c.Path.Length - 1) {
                    var v = ms[0].Value;
                    if (!SameValue(v, c.Value)) {
                        string ind = OnlyWsBefore(text, ms[0].KeyStart) ? LineIndent(text, ms[0].KeyStart) : LineIndent(text, node.Start) + unit;
                        text = text.Substring(0, v.Start) + Render(c.Value, ind, unit, sep, nl) + text.Substring(v.End);
                    }
                    replaced = true; break;
                }
                if (ms[0].Value.Kind != 'o') throw new StopException(L.F("us.not_object_key", "In {0}, {1} is not an object, so the launcher does not change it. Nothing was changed.", us, upTo));
                node = ms[0].Value;
            }
            if (replaced) continue;
            // the rest of the path goes into `node` (an object), as nested objects around the value
            object val = c.Value;
            for (int k = c.Path.Length - 1; k > depth; k--) val = new List<KeyValuePair<string, object>> { new KeyValuePair<string, object>(c.Path[k], val) };
            string key = c.Path[depth];
            if (node.Members.Count == 0) {
                string pind = LineIndent(text, node.Start), mind = pind + unit;
                text = text.Substring(0, node.Start) + "{" + nl + mind + JsonText.Quote(key) + sep + Render(val, mind, unit, sep, nl) + nl + pind + "}" + text.Substring(node.End);
            } else {
                var last = node.Members[node.Members.Count - 1];
                string mind = OnlyWsBefore(text, last.KeyStart) ? LineIndent(text, last.KeyStart) : LineIndent(text, node.Start) + unit;
                text = text.Substring(0, last.Value.End) + "," + nl + mind + JsonText.Quote(key) + sep + Render(val, mind, unit, sep, nl) + text.Substring(last.Value.End);
            }
        }
        return text;
    }
    static bool OnlyWsBefore(string t, int pos) {
        for (int i = pos - 1; i >= 0 && t[i] != '\n'; i--) if (t[i] != ' ' && t[i] != '\t' && t[i] != '\r') return false;
        return true;
    }
    static string LineIndent(string t, int pos) {
        int s = t.LastIndexOf('\n', Math.Max(0, pos - 1)) + 1; if (pos == 0) s = 0;
        int e = s; while (e < t.Length && (t[e] == ' ' || t[e] == '\t')) e++;
        return t.Substring(s, e - s);
    }
    static string Render(object v, string ind, string unit, string sep, string nl) {
        if (v is bool) return (bool)v ? "true" : "false";
        if (v is string) return JsonText.Quote((string)v);
        var o = v as List<KeyValuePair<string, object>>;
        if (o == null) throw new ArgumentException("a value the launcher does not write: " + v);
        if (o.Count == 0) return "{}";
        string inner = ind + unit;
        return "{" + nl + string.Join("," + nl, o.Select(kv => inner + JsonText.Quote(kv.Key) + sep + Render(kv.Value, inner, unit, sep, nl))) + nl + ind + "}";
    }
    // is the value in the file already the wanted one?
    static bool SameValue(JsonText.Node n, object v) {
        if (v is bool) return n.Kind == ((bool)v ? 't' : 'f');
        if (v is string) return n.Kind == 's' && n.Text == (string)v;
        var o = v as List<KeyValuePair<string, object>>;
        if (o == null || n.Kind != 'o' || n.Members.Count != o.Count) return false;
        for (int k = 0; k < o.Count; k++) if (n.Members[k].Key != o[k].Key || !SameValue(n.Members[k].Value, o[k].Value)) return false;
        return true;
    }

    // ---------------------------------------------------------------- the check (both parsers)
    // the paths a change may touch: the target itself (and everything under it) and the "{" / "}" of the objects on the way
    static bool Allowed(string path, string val, List<Change> changes) {
        foreach (var c in changes) {
            string target = string.Concat(c.Path.Select(k => "/" + JsonText.Quote(k)));
            if (path == target || path.StartsWith(target + "/", StringComparison.Ordinal)) return true;
            if ((val == "{" || val == "}") && (path.Length == 0 || target.StartsWith(path + "/", StringComparison.Ordinal))) return true;
        }
        return false;
    }
    static List<KeyValuePair<string, string>> Others(List<KeyValuePair<string, string>> flat, List<Change> changes) {
        return flat.Where(x => !Allowed(x.Key, x.Value, changes)).ToList();
    }
    // JavaScriptSerializer's view (insertion order; an exact duplicate key keeps its first place and its last value)
    static List<KeyValuePair<string, string>> JsFlat(object root) {
        var r = new List<KeyValuePair<string, string>>();
        Action<object, string> walk = null;
        walk = (v, p) => {
            var d = v as Dictionary<string, object>;
            var arr = v is string ? null : v as System.Collections.IList;   // (object[] from DeserializeObject; any list)
            if (d != null) { r.Add(new KeyValuePair<string, string>(p, "{")); foreach (var kv in d) walk(kv.Value, p + "/" + JsonText.Quote(kv.Key)); r.Add(new KeyValuePair<string, string>(p, "}")); }
            else if (arr != null) { r.Add(new KeyValuePair<string, string>(p, "[")); for (int k = 0; k < arr.Count; k++) walk(arr[k], p + "/[" + k + "]"); r.Add(new KeyValuePair<string, string>(p, "]")); }
            else r.Add(new KeyValuePair<string, string>(p, v == null ? "z" : v is string ? "s:" + v : v is bool ? "b:" + ((bool)v ? "true" : "false")
                                                             : (v.GetType().Name + ":" + Convert.ToString(v, CultureInfo.InvariantCulture))));
        };
        walk(root, "");
        return r;
    }
    static bool JsSame(object have, object want) {
        if (want is bool) return have is bool && (bool)have == (bool)want;
        if (want is string) return have is string && (string)have == (string)want;
        var o = want as List<KeyValuePair<string, object>>; var d = have as Dictionary<string, object>;
        if (o == null || d == null || d.Count != o.Count) return false;
        foreach (var kv in o) { object x; if (!d.TryGetValue(kv.Key, out x) || !JsSame(x, kv.Value)) return false; }
        return true;
    }
    // throws with the reason when the file on disk is not exactly "before + the changes"
    static void Verify(byte[] before, bool existed, byte[] now, List<Change> changes) {
        bool bomB = HasBom(before), bomN = HasBom(now);
        if (existed && bomB != bomN) throw new Exception("the byte order mark changed");
        string nowUtf8 = StrictUtf8.GetString(now, bomN ? 3 : 0, now.Length - (bomN ? 3 : 0));
        string nowText = Latin1.GetString(now, bomN ? 3 : 0, now.Length - (bomN ? 3 : 0));
        var pNow = JsonText.Parse(nowText);
        var jNow = Js().DeserializeObject(nowUtf8);
        if (pNow.Kind != 'o' || !(jNow is Dictionary<string, object>)) throw new Exception("not a JSON object any more");
        // 1. our parser: every other key and value in file order, case and duplicates kept
        var othersNow = Others(JsonText.Flat(pNow), changes);
        var othersBefore = new List<KeyValuePair<string, string>>();
        object jBefore = new Dictionary<string, object>();
        if (existed) {
            string bText = Latin1.GetString(before, bomB ? 3 : 0, before.Length - (bomB ? 3 : 0));
            othersBefore = Others(JsonText.Flat(JsonText.Parse(bText)), changes);
            jBefore = Js().DeserializeObject(StrictUtf8.GetString(before, bomB ? 3 : 0, before.Length - (bomB ? 3 : 0)));
        } else othersBefore = Others(JsonText.Flat(JsonText.Parse("{}")), changes);
        if (!othersBefore.SequenceEqual(othersNow)) {
            int k = 0; while (k < othersBefore.Count && k < othersNow.Count && othersBefore[k].Equals(othersNow[k])) k++;
            throw new Exception("something else in the file changed (" + othersBefore.Count + " / " + othersNow.Count + " other entries; first difference at " +
                                (k < othersNow.Count ? othersNow[k].Key : k < othersBefore.Count ? othersBefore[k].Key : "?") + ")");
        }
        // 2. JavaScriptSerializer (as Manager.Ace and the game's other readers in the launcher see the file)
        var jOthersBefore = Others(JsFlat(jBefore), changes); var jOthersNow = Others(JsFlat(jNow), changes);
        if (!jOthersBefore.SequenceEqual(jOthersNow)) throw new Exception("something else in the file changed (a second reader: " + jOthersBefore.Count + " / " + jOthersNow.Count + " other entries)");
        // 3. the wanted values, read back by both
        foreach (var c in changes) {
            JsonText.Node n = pNow; object j = jNow;
            foreach (var key in c.Path) {
                var ms = n != null && n.Kind == 'o' ? n.Named(key) : new List<JsonText.Member>();
                n = ms.Count == 1 ? ms[0].Value : null;
                var d = j as Dictionary<string, object>; object x = null;
                j = d != null && d.TryGetValue(key, out x) ? x : null;
            }
            if (n == null || !SameValue(n, c.Value) || !JsSame(j, c.Value)) throw new Exception(c.Dotted + " did not read back as wanted");
        }
    }
    static bool HasBom(byte[] b) { return b.Length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF; }

    // ---------------------------------------------------------------- copies
    public static string BackupDir(string sh) { return Path.Combine(sh, "backup"); }
    static readonly System.Text.RegularExpressions.Regex OurCopy = new System.Text.RegularExpressions.Regex(@"^user_settings\.json\.shexp_\d{8}_\d{6}(_\d+)?\.bak$", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
    public static List<string> Copies(string sh) {
        string d = BackupDir(sh);
        if (!Directory.Exists(d)) return new List<string>();
        return Directory.GetFiles(d, "user_settings.json.shexp_*.bak").Where(f => OurCopy.IsMatch(Path.GetFileName(f)) && !Fs.IsLink(f))
                        .OrderBy(f => Path.GetFileName(f), StringComparer.OrdinalIgnoreCase).ToList();
    }
    static string NewCopyName(string sh) {
        string stamp = DateTime.Now.ToString("yyyyMMdd_HHmmss", CultureInfo.InvariantCulture);
        string b = Path.Combine(BackupDir(sh), "user_settings.json.shexp_" + stamp + ".bak");
        for (int i = 2; File.Exists(b); i++) b = Path.Combine(BackupDir(sh), "user_settings.json.shexp_" + stamp + "_" + i + ".bak");
        return b;
    }

    // ---------------------------------------------------------------- apply
    // the changes into <game>\user_settings.json (the game must not run: the caller checks). Returns false when every
    // value was already as wanted (nothing written, no copy made). StopException with the reason on a refusal or a failed
    // write; the file is then exactly as before.
    public static bool Apply(string game, string sh, List<Change> changes) {
        string us = PathOf(game);
        Fs.CheckWrite(us);   // the folder guard; never written through a link (L1)
        bool existed = File.Exists(us);
        byte[] before = existed ? File.ReadAllBytes(us) : new byte[0];
        if (existed && (File.GetAttributes(us) & FileAttributes.ReadOnly) != 0)
            throw new StopException(L.F("us.read_only", "{0} is read-only, so the launcher cannot change it. Nothing was changed.", us));
        bool bom = HasBom(before);
        string text = Latin1.GetString(before, bom ? 3 : 0, before.Length - (bom ? 3 : 0));
        if (existed) {
            try {
                if (JsonText.Parse(text).Kind != 'o') throw new FormatException("not an object");
                if (!(Js().DeserializeObject(StrictUtf8.GetString(before, bom ? 3 : 0, before.Length - (bom ? 3 : 0))) is Dictionary<string, object>)) throw new FormatException("not an object");
            } catch (Exception e) when (!(e is StopException)) {
                throw new StopException(L.F("us.not_json", "{0} could not be read as the game's settings ({1}). Nothing was changed.", us, e.Message));
            }
        }
        string edited = EditText(existed ? text : "", changes);
        if (existed && edited == text) { Log.W("user_settings.json: " + string.Join(", ", changes.Select(c => c.Dotted)) + " already as wanted, not written"); return false; }
        byte[] after = (bom ? new byte[] { 0xEF, 0xBB, 0xBF } : new byte[0]).Concat(Latin1.GetBytes(edited)).ToArray();
        after = Tamper(after, changes);
        // the copy first, checked
        string copy = null;
        if (existed) {
            copy = NewCopyName(sh);
            try { Fs.Copy(us, copy); if (!Hash.Eq(Hash.Sha256File(copy), Hash.Sha256(before))) throw new IOException("the copy differs from the file"); }
            catch (GuardException) { throw; }
            catch (Exception e) { throw new StopException(L.F("us.copy_failed", "A copy of {0} could not be made ({1}). Nothing was changed.", us, e.Message)); }
            var all = Copies(sh);
            foreach (var old in all.Take(Math.Max(0, all.Count - KeepCopies))) { try { Fs.Delete(old); } catch (Exception e) { Log.W("user_settings.json: an old copy was not removed: " + e.Message); } }
        }
        string tmp = Path.Combine(sh, "user_settings.json.shexp_new");   // (Manager.SweepTemps removes a leftover)
        bool moved = false;
        try {
            Fs.WriteAllBytes(tmp, after);
            Fs.Move(tmp, us, true); moved = true;
            Verify(before, existed, File.ReadAllBytes(us), changes);
        } catch (Exception e) when (!(e is GuardException)) {
            try { if (File.Exists(tmp)) Fs.Delete(tmp); } catch { }
            string why = e.Message;
            if (!moved) throw new StopException(L.F("us.write_failed_unchanged", "{0} could not be written ({1}). Nothing was changed.", us, why));
            try {
                if (existed) { Fs.Copy(copy, us); if (!Hash.Eq(Hash.Sha256File(us), Hash.Sha256(before))) throw new IOException("the file did not read back as its copy"); }
                else Fs.Delete(us);
            } catch (Exception e2) {
                Log.W("user_settings.json: the check failed (" + why + ") and the copy could not be put back: " + e2.Message);
                throw new StopException(existed ? L.F("us.write_failed_stuck", "Changing {0} went wrong ({1}), and the launcher could not put its copy back ({2}). With the game closed, copy {3} over {0}.", us, why, e2.Message, copy)
                                                : L.F("us.write_failed_stuck_new", "Making {0} went wrong ({1}), and the launcher could not remove it again ({2}). With the game closed, delete it.", us, why, e2.Message));
            }
            Log.W("user_settings.json: the check failed (" + why + "): " + (existed ? "put back from " + copy : "the new file removed"));
            throw new StopException(L.F("us.write_failed", "Changing {0} went wrong ({1}). The launcher put the file back as it was, so nothing changed.", us, why));
        }
        Log.W("user_settings.json: " + (existed ? "changed " : "made with ") + string.Join(", ", changes.Select(c => c.Dotted)) + "; checked, every other key unchanged" + (copy != null ? "; the copy from before: " + copy : ""));
        return true;
    }

    // dev builds only: the written bytes spoiled on purpose (offline_test proves the check catches each and puts the file back)
    static byte[] Tamper(byte[] after, List<Change> changes) {
#if !SHEXP_RELEASE
        string how = Environment.GetEnvironmentVariable("SHEXP_TEST_US_TAMPER");
        if (string.IsNullOrEmpty(how)) return after;
        bool bom = HasBom(after);
        string t = Latin1.GetString(after, bom ? 3 : 0, after.Length - (bom ? 3 : 0));
        var root = JsonText.Parse(t);
        switch (how) {
            case "add": t = t.Substring(0, root.Start + 1) + "\"shexp_tamper\" : 1," + t.Substring(root.Start + 1); break;   // a key nobody asked for
            case "other": {   // another key's value: the first true / false at the top that is not a target
                var m = root.Members.FirstOrDefault(x => (x.Value.Kind == 't' || x.Value.Kind == 'f') && !changes.Any(c => c.Path[0] == x.Key));
                if (m != null) t = t.Substring(0, m.Value.Start) + (m.Value.Kind == 't' ? "false" : "true") + t.Substring(m.Value.End);
                break;
            }
            case "target": {   // the wanted value written wrong (a bool flipped, an object with an extra entry)
                var c = changes[0]; JsonText.Node n = root;
                foreach (var k in c.Path) { var ms = n.Named(k); n = ms.Count > 0 ? ms[0].Value : null; if (n == null) break; }
                if (n != null) t = t.Substring(0, n.Start) + (n.Kind == 't' ? "false" : n.Kind == 'f' ? "true" : n.Kind == 'o' ? "{ \"0\" : \"subscribe\" }" : "null") + t.Substring(n.End);
                break;
            }
            case "case": {   // a key's case changed: a key that differs only by case from a neighbour becomes its exact twin
                JsonText.Member hit = null, twin = null;
                Action<JsonText.Node> find = null;
                find = n => {
                    if (hit != null || n.Kind != 'o') { if (n.Kind == 'a') foreach (var it in n.Items) find(it); return; }
                    foreach (var a in n.Members) { var b = n.Members.FirstOrDefault(x => x != a && x.Key != a.Key && string.Equals(x.Key, a.Key, StringComparison.OrdinalIgnoreCase)); if (b != null) { hit = a; twin = b; return; } }
                    foreach (var a in n.Members) find(a.Value);
                };
                find(root);
                if (hit != null) t = t.Substring(0, hit.KeyStart) + JsonText.Quote(twin.Key) + t.Substring(hit.KeyEnd);
                else if (root.Members.Count > 0) { var f = root.Members[0]; t = t.Substring(0, f.KeyStart) + JsonText.Quote(f.Key.ToUpperInvariant()) + t.Substring(f.KeyEnd); }
                break;
            }
            case "bom": bom = !bom; break;
        }
        Log.W("user_settings.json: TEST: the written bytes spoiled on purpose (SHEXP_TEST_US_TAMPER=" + how + ")");
        return (bom ? new byte[] { 0xEF, 0xBB, 0xBF } : new byte[0]).Concat(Latin1.GetBytes(t)).ToArray();
#else
        return after;
#endif
    }
}

}

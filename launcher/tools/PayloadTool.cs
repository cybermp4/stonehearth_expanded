// PayloadTool.cs - dev tool (not shipped): builds a launcher payload folder from the repo and the build outputs.
//   shexp_payload.exe --out <dir> [--version <v>] --stock-smods <dir with stock stonehearth.smod + radiant.smod>
//                     --repo <repo root> --hook <stonehearth_expanded.dll> --features <features.ini>
//                     [--lua <lua-5.1.5.dll>] [--openssl <dir with libeay32.dll + ssleay32.dll>] [--uihost <dir>]
//                     [--notices <file>]   (default <repo>\packaging\THIRD_PARTY_NOTICES.txt; required)
//                     [--release]   (refuses: a dev features.ini, a missing ACE fixes mod, a version that is not the one
//                                   constant, a user / PC name or local path in any payload file)
//   --version: default Product.Version (launcher\src\Util.cs), the one version of launcher, payload, hook and pop-up script.
//   [--built <ISO 8601 time, e.g. 2026-11-27T05:12:00Z>]: payload.json's "Built" (UTC, "yyyy-MM-ddTHH:mm:ssZ").
//     tools\make_release.ps1 passes the commit time, so two builds of one commit give byte-identical payloads (Beta 3's
//     repro check: Built was the only difference). Without it: SOURCE_DATE_EPOCH (seconds, the reproducible-builds
//     convention) if set, else now.
//   shexp_payload.exe --scan-personal <file or folder>...   the same personal-data scan on any files (exit 1 on a hit)
// Our changes to Radiant files ship as the repo's byte-exact line diffs (patches\smod_diff, made by
// tools\make_smod_diffs.ps1; the dev-only working copies in patches\smod must agree); our new smod entries
// (patches\smod_add.txt) and our binaries are copied as they are; gen: entries ship as recipes (SmodGen.cs).
// Reads the stock smods only (they may be in the live Steam install; nothing is written outside --out).
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text.RegularExpressions;

namespace ShExp {

static class PayloadTool {
    static string Opt(List<string> a, string n) { int i = a.IndexOf(n); return i >= 0 && i + 1 < a.Count ? a[i + 1] : null; }

    // payload.json's "Built": --built <ISO 8601 time>, else SOURCE_DATE_EPOCH (Unix seconds), else now; always UTC in one
    // fixed form, so the same input gives the same bytes on any PC and in any time zone. Returns null, or why not.
    static string BuiltStamp(string option, string epoch, out string stamp) {
        const string form = "yyyy-MM-dd'T'HH:mm:ss'Z'";
        var inv = System.Globalization.CultureInfo.InvariantCulture;
        stamp = null;
        if (option != null) {
            DateTimeOffset t;
            if (!DateTimeOffset.TryParse(option, inv, System.Globalization.DateTimeStyles.AssumeUniversal, out t)) return "--built: not a time: " + option + " (ISO 8601, e.g. 2026-11-27T05:12:00Z)";
            stamp = t.UtcDateTime.ToString(form, inv); return null;
        }
        if (!string.IsNullOrEmpty(epoch)) {
            long s;
            if (!long.TryParse(epoch.Trim(), System.Globalization.NumberStyles.None, inv, out s) || s < 0 || s > 253402300799) return "SOURCE_DATE_EPOCH: not Unix seconds: " + epoch;
            stamp = DateTimeOffset.FromUnixTimeSeconds(s).UtcDateTime.ToString(form, inv); return null;
        }
        stamp = DateTime.UtcNow.ToString(form, inv); return null;
    }

    // ---- the player features.ini (coordinator decision 2026-11-22: packaging\features.player.ini, checked against the dev
    // defaults hook\features.ini so the two cannot drift apart)
    // dev-only switches (profilers, probes, diagnostics, censuses, A/B toggles): must be 0 in the player file. The name rule
    // catches switches added later; the list names the ones the rule does not (fow_probe / msgs_probe, 1.1 item 24: by the rule)
    static readonly string[] DevOnly = { "sampler", "alias", "astar_log_book", "json_cache", "frame_clock", "client_phases", "ln_timers" };
    static readonly string[] DevOnlySuffix = { "_probe", "_diag", "_census", "_log", "_prof", "_prof_client", "_verify", "_selftest", "_hist" };
    // switches whose 2 (and more) is a verify / count-only / measure-only / every-other-run mode (the hook's Features comments):
    // the player gets their plain mode. NOT here: trace_registry, frc_prune, tr_fix, dobj_cache_drop (their 2 is the fix itself)
    static readonly string[] VerifyModes = { "astar_edge_cache", "astar_portal", "astar_mod_memo", "astar_heap", "cube_round_fix", "region_iter_fix",
        "dst_share", "tpl_hdr", "ai_rp", "lbd_cache", "lb_fin_skip", "ln_scp", "astar_ro", "sensor_dedup", "sensor_tile_skip", "sensor_nochange",
        "sensor_incr", "save_gc_lazy", "save_async", "mod_hash_cache", "canon_memo", "lua_noarg", "pcall_reuse", "calloc_fast", "sstr_memo", "lua_alloc",
        "fow_skip", "lua_gc_sepsweep", "sensor_mt" };
    static Dictionary<string, string> ReadIni(string f, List<string> errs, out List<string> deliberate) {
        var r = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase); deliberate = new List<string>();
        // no control characters except tab / CR / LF: a tool's escaping once turned "\a" / "\b" of a comment's paths into
        // BEL / BS in hook\features.ini and the player file (main ddb7e40, coordinator request)
        byte[] raw0 = File.ReadAllBytes(f); int line0 = 1;
        for (int i = 0; i < raw0.Length; i++) {
            byte c = raw0[i];
            if (c == 10) line0++;
            else if (c < 32 && c != 9 && c != 13 || c == 127) errs.Add(Path.GetFileName(f) + " line " + line0 + ": a control character (0x" + c.ToString("X2") + ")");
        }
        foreach (var raw in File.ReadAllLines(f)) {
            string l = raw.Trim();
            if (l.StartsWith("# deliberate:", StringComparison.OrdinalIgnoreCase))
                deliberate.AddRange(l.Substring(13).Split(new[] { ' ', ',', '\t' }, StringSplitOptions.RemoveEmptyEntries));
            if (l.Length == 0 || l[0] == '#' || l[0] == ';') continue;
            int eq = l.IndexOf('=');
            if (eq <= 0) { errs.Add(Path.GetFileName(f) + ": not a key=value line: " + l); continue; }
            string k = l.Substring(0, eq).Trim(), v = l.Substring(eq + 1).Trim();
            int hash = v.IndexOf('#'); if (hash >= 0) v = v.Substring(0, hash).Trim();
            if (r.ContainsKey(k)) errs.Add(Path.GetFileName(f) + ": " + k + " appears twice");
            r[k] = v;
        }
        return r;
    }
    // errors (empty = fine); warnings go to the console
    public static List<string> CheckPlayerFeatures(string player, string dev) {
        var errs = new List<string>(); List<string> delib, unused;
        var p = ReadIni(player, errs, out delib); var d = ReadIni(dev, errs, out unused);
        foreach (var kv in p) {
            string k = kv.Key; int v; bool num = int.TryParse(kv.Value, out v);
            bool devOnly = DevOnly.Contains(k, StringComparer.OrdinalIgnoreCase) || k.StartsWith("ab_", StringComparison.OrdinalIgnoreCase) ||
                           DevOnlySuffix.Any(s => k.EndsWith(s, StringComparison.OrdinalIgnoreCase));
            if (devOnly && kv.Value != "0") errs.Add(k + "=" + kv.Value + ": a dev-only switch (profiler / probe / diagnostic / census / A/B) must be 0 for players");
            if (VerifyModes.Contains(k, StringComparer.OrdinalIgnoreCase) && num && v >= 2) errs.Add(k + "=" + kv.Value + ": a verify / count-only mode; players get the plain mode (1 or 0)");
            if (!d.ContainsKey(k)) errs.Add(k + ": not in " + Path.GetFileName(dev) + " (a typo, or a switch the dev file does not have)");
        }
        foreach (var kv in d) {
            if (!p.ContainsKey(kv.Key)) errs.Add(kv.Key + ": missing (" + Path.GetFileName(dev) + " has " + kv.Key + "=" + kv.Value + ")");
            else if (p[kv.Key] != kv.Value && !delib.Contains(kv.Key, StringComparer.OrdinalIgnoreCase))
                errs.Add(kv.Key + "=" + p[kv.Key] + " differs from " + Path.GetFileName(dev) + " (" + kv.Value + ") and is not on the '# deliberate:' line");
        }
        foreach (var k in delib) {
            if (!p.ContainsKey(k)) errs.Add("the '# deliberate:' line names " + k + ", which is not a key here");
            else if (d.ContainsKey(k) && p[k] == d[k]) Console.WriteLine("note: " + k + " is on the '# deliberate:' line but equals " + Path.GetFileName(dev) + " (" + d[k] + ")");
        }
        return errs;
    }
    static int CheckFeaturesCommand(string player, string dev) {
        var errs = CheckPlayerFeatures(player, dev);
        foreach (var e in errs) Console.WriteLine("FAIL " + e);
        Console.WriteLine(errs.Count == 0 ? "features check: " + player + " is a valid player file (against " + dev + ")" : "features check: " + errs.Count + " problem(s)");
        return errs.Count == 0 ? 0 : 1;
    }

    static int Main(string[] argv) {
        var a = argv.ToList();
        // shexp_payload.exe --check-features <player features.ini> [--dev-features <hook\features.ini>] [--repo <root>]
        if (Opt(a, "--check-features") != null) {
            string devF = Opt(a, "--dev-features") ?? (Opt(a, "--repo") != null ? Path.Combine(Opt(a, "--repo"), "hook", "features.ini") : null);
            if (devF == null) { Console.WriteLine("--check-features needs --dev-features <file> or --repo <root>"); return 2; }
            try { return CheckFeaturesCommand(Opt(a, "--check-features"), devF); } catch (Exception e) { Console.WriteLine("ERROR: " + e.Message); return 1; }
        }
        // shexp_payload.exe --scan-personal <file or folder>...: no user / PC name or local path in them (release files)
        int sp = a.IndexOf("--scan-personal");
        if (sp >= 0) {
            var targets = a.Skip(sp + 1).Where(x => !x.StartsWith("--")).ToList();
            if (targets.Count == 0) { Console.WriteLine("usage: --scan-personal <file or folder>..."); return 2; }
            var files = new List<string>();
            foreach (var t in targets) { if (Directory.Exists(t)) files.AddRange(Directory.GetFiles(Fs.Full(t), "*", SearchOption.AllDirectories)); else if (File.Exists(t)) files.Add(Fs.Full(t)); else { Console.WriteLine("not found: " + t); return 2; } }
            var hits = Personal.Scan(files, Personal.Needles(ToolRepo()));   // this tool's repo (launcher\build\..\..)
            foreach (var h in hits) Console.WriteLine("PERSONAL " + h);
            Console.WriteLine("personal scan: " + files.Count + " file(s), " + (hits.Count == 0 ? "no user / PC name or local path" : hits.Count + " hit(s)"));
            return hits.Count == 0 ? 0 : 1;
        }
        string outDir = Opt(a, "--out"), ver = Opt(a, "--version") ?? Product.Version, stock = Opt(a, "--stock-smods"), repo = Opt(a, "--repo"),
               hook = Opt(a, "--hook"), features = Opt(a, "--features"), lua = Opt(a, "--lua"), ssl = Opt(a, "--openssl"), ui = Opt(a, "--uihost");
        if (outDir == null || stock == null || repo == null || hook == null || features == null) {
            Console.WriteLine("usage: --out [--version] --stock-smods --repo --hook --features [--lua] [--openssl] [--uihost] [--notices] [--release] [--dev-features] [--built <time>]"); return 2;
        }
        string built, builtWhy = BuiltStamp(Opt(a, "--built"), Environment.GetEnvironmentVariable("SOURCE_DATE_EPOCH"), out built);
        if (builtWhy != null) { Console.WriteLine(builtWhy); return 2; }
        // --release: only the player file may go in; a player file is always checked (refused on any problem)
        bool release = a.Contains("--release");
        // one version (coordinator 2026-11-22: "1.0.0-beta1" for launcher, payload and hook): the payload's, the hook's
        // (its SHEXP_HOOK_VERSION string in the DLL) and the pop-up script's EXPECTS must all be Product.Version
        var verErr = VersionSync(repo, hook, ver);
        foreach (var e in verErr) Console.WriteLine((release ? "FAIL " : "note: ") + e);
        if (release && verErr.Count > 0) { Console.WriteLine("refused: not one version (" + verErr.Count + " problem(s))"); return 1; }
        bool playerFile = string.Equals(Path.GetFileName(features), "features.player.ini", StringComparison.OrdinalIgnoreCase);
        if (release && !playerFile) { Console.WriteLine("--release needs --features packaging\\features.player.ini (not " + features + ")"); return 2; }
        if (playerFile) {
            string devF = Opt(a, "--dev-features") ?? Path.Combine(repo, "hook", "features.ini");
            var errs = CheckPlayerFeatures(features, devF);
            if (errs.Count > 0) { foreach (var e in errs) Console.WriteLine("FAIL " + e); Console.WriteLine("refused: " + features + " is not a valid player file (" + errs.Count + " problem(s))"); return 1; }
            Console.WriteLine("features check: the player file is valid (against " + devF + ")");
        }
        try {
            outDir = Fs.Full(outDir);
            if (Directory.Exists(outDir) && Directory.EnumerateFileSystemEntries(outDir).Any()) { Console.WriteLine("--out must be empty or new: " + outDir); return 2; }
            Fs.CreateDir(outDir);
            var p = new PayloadManifest { Version = ver, Built = built };
            Console.WriteLine("built: " + built);
            Action<string, string, string> addFile = (src, target, kind) => {
                string rel = "files/" + target.Replace('\\', '/');
                Fs.Copy(src, Paths.Join(outDir, rel));
                p.Files.Add(new PayloadFile { File = rel, Target = target, Kind = kind, Size = new FileInfo(src).Length, Sha256 = Hash.Sha256File(src) });
                Console.WriteLine(kind + " " + target);
            };
            addFile(hook, @"x64\stonehearth_expanded\stonehearth_expanded.dll", "add");
            addFile(features, @"x64\stonehearth_expanded\features.ini", "add");
            // the game window's icon (user, beta 2; the CEF chat's hook part, window_icon=1): the hook sets it (WM_SETICON)
            // from stonehearth_expanded.ico next to itself; without the file the window keeps the stock icon. From the
            // repo's assets\logo; a release needs it
            string winIco = Path.Combine(repo, "assets", "logo", "stonehearth_expanded.ico");
            if (File.Exists(winIco)) addFile(winIco, @"x64\stonehearth_expanded\stonehearth_expanded.ico", "add");
            else if (release) { Console.WriteLine("refused: no " + winIco + " (the game window's icon)"); return 1; }
            else Console.WriteLine("note: no " + winIco + ": the game window keeps the stock icon");
            if (lua != null) addFile(lua, @"x64\lua-5.1.5.dll", "replace");
            if (ssl != null) { addFile(Path.Combine(ssl, "libeay32.dll"), @"x64\libeay32.dll", "replace"); addFile(Path.Combine(ssl, "ssleay32.dll"), @"x64\ssleay32.dll", "replace"); }
            if (ui != null) {
                // an ALLOW-list of ShUiHost's run-time files (program, CEF DLLs, .pak / .dat / .bin data, the SwiftShader
                // ICD); everything else in the build folder stays out. The clean-install test (2026-11-22) found the
                // standalone harness's canned answers (mock_calls.json, never read in game: the bridge mode) and the CEF
                // wrapper's linker response file (wrapper\objs.rsp, the build machine's paths) in the payload.
                // dxcompiler.dll stays out too (25 MB; WebGPU's optional DXC compiler, never loaded by the UI: docs\ui_host.md
                // "Binary hardening"), also when an older build folder still has it.
                string[] allowExt = { ".exe", ".dll", ".pak", ".dat", ".bin" };
                string[] allowName = { "vk_swiftshader_icd.json" };
                string[] denyName = { "dxcompiler.dll" };
                string uiFull = Fs.Full(ui);   // relative --uihost: the listing is made from the full path (review item 14)
                var leftOut = new List<string>();
                foreach (var f in Directory.GetFiles(uiFull, "*", SearchOption.AllDirectories)) {
                    string r = f.Substring(uiFull.Length + 1), n = Path.GetFileName(f);
                    bool allowed = (allowExt.Contains(Path.GetExtension(f).ToLowerInvariant()) || allowName.Contains(n, StringComparer.OrdinalIgnoreCase))
                                   && !n.StartsWith("bridge_test", StringComparison.OrdinalIgnoreCase) && !r.StartsWith(@"wrapper\", StringComparison.OrdinalIgnoreCase)
                                   && !denyName.Contains(n, StringComparer.OrdinalIgnoreCase);
                    if (!allowed) { leftOut.Add(r); continue; }
                    addFile(f, @"x64\stonehearth_expanded\uihost\" + r, "add");
                }
                if (leftOut.Count > 0) Console.WriteLine("uihost: " + leftOut.Count + " build file(s) left out (not run-time files), e.g. " + string.Join(", ", leftOut.Where(x => !x.StartsWith(@"wrapper\", StringComparison.OrdinalIgnoreCase)).Take(6)));
            }
            // the ACE fixes mod (repo mods\stonehearth_expanded_ace) ships through the payload as kind "mod": the Workshop
            // item is only the pop-up now (coordinator 2026-11-22). Its manifest is checked as tools\check_manifests.ps1
            // does: info.version 3 (the manifest FORMAT version: below 3 the game skips the mod silently), the namespace
            // = the folder name, and every file the manifest names exists. --release needs it; a repo without it ships none.
            string aceMod = Opt(a, "--ace-mod") ?? Path.Combine(repo, "mods", "stonehearth_expanded_ace");
            if (Directory.Exists(aceMod)) {
                string aceFull = Fs.Full(aceMod), mfp = Path.Combine(aceFull, "manifest.json");
                if (!File.Exists(mfp)) throw new Exception("the ACE fixes mod has no manifest.json: " + aceFull);
                string mt = File.ReadAllText(mfp);
                var mv = Regex.Match(mt, "\"info\"\\s*:\\s*\\{[^}]*?\"version\"\\s*:\\s*(\\d+)");
                if (!mv.Success || mv.Groups[1].Value != "3") throw new Exception("the ACE fixes mod's manifest: info.version must be 3 (the manifest format), not " + (mv.Success ? mv.Groups[1].Value : "missing"));
                if (!Regex.IsMatch(mt, "\"namespace\"\\s*:\\s*\"stonehearth_expanded_ace\"")) throw new Exception("the ACE fixes mod's manifest: namespace must be the folder name stonehearth_expanded_ace");
                foreach (Match fm in Regex.Matches(mt, "\"(server_init_script|client_init_script)\"\\s*:\\s*\"file\\(([^)]+)\\)\"")) {
                    if (!File.Exists(Path.Combine(aceFull, fm.Groups[2].Value.Replace('/', '\\') + ".lua"))) throw new Exception("the ACE fixes mod's manifest names a missing script: " + fm.Groups[2].Value);
                }
                foreach (Match fm in Regex.Matches(mt, "\"file\\(([^)]+\\.(js|less|css))\\)\"")) {
                    if (!File.Exists(Path.Combine(aceFull, fm.Groups[1].Value.Replace('/', '\\')))) throw new Exception("the ACE fixes mod's manifest names a missing file: " + fm.Groups[1].Value);
                }
                int nMod = 0;
                foreach (var mf in Directory.GetFiles(aceFull, "*", SearchOption.AllDirectories)) { addFile(mf, Product.AceModRel + mf.Substring(aceFull.Length + 1), "mod"); nMod++; }
                Console.WriteLine("ACE fixes mod: " + nMod + " file(s), manifest ok");
            } else if (release) throw new Exception("--release needs the ACE fixes mod: " + aceMod);
            // the licence notices of the third-party code in the binaries above (packaging\THIRD_PARTY_NOTICES.txt):
            // shipped with them, installed into stonehearth_expanded\payload (pre-beta packaging review); a payload without them is refused
            string notices = Opt(a, "--notices") ?? Path.Combine(repo, "packaging", "THIRD_PARTY_NOTICES.txt");
            if (!File.Exists(notices)) throw new Exception("no licence notices: " + notices + " (--notices <file>)");
            Fs.Copy(notices, Path.Combine(outDir, Product.NoticesFile));
            Console.WriteLine("notices " + Product.NoticesFile);
            // our own code's MIT licence (the repo's LICENSE; user decision 2026-11-22) and, with the UI host, Chromium's
            // credits that THIRD_PARTY_NOTICES.txt points to (packaging\CREDITS.html: gitignored, main's working tree has it)
            string license = Opt(a, "--license") ?? Path.Combine(repo, "LICENSE");
            if (!File.Exists(license)) throw new Exception("no licence: " + license + " (--license <file>)");
            Fs.Copy(license, Path.Combine(outDir, Product.LicenseFile));
            Console.WriteLine("licence " + Product.LicenseFile);
            if (ui != null) {
                string credits = Opt(a, "--credits") ?? Path.Combine(repo, "packaging", Product.CreditsFile);
                if (!File.Exists(credits)) throw new Exception("the UI host needs Chromium's credits: " + credits + " (--credits <file>)");
                Fs.Copy(credits, Path.Combine(outDir, Product.CreditsFile));
                Console.WriteLine("credits " + Product.CreditsFile);
            }
            // smods: the diffs ship as they are in patches\smod_diff (docs\smod_payload.md); the working copies in
            // patches\smod (dev only) must agree with them, as tools\smod_patch.ps1 -Build checks
            string patches = Path.Combine(repo, "patches", "smod"), diffRoot = Path.Combine(repo, "patches", "smod_diff");
            var addSpec = ReadAddSpec(repo);
            foreach (var m in Known.Files.Where(x => x.Kind == Kind.Smod)) {
                string src = Path.Combine(stock, m.Mod + ".smod"), work = Path.Combine(patches, m.Mod), droot = Path.Combine(diffRoot, m.Mod);
                var diffs = new SortedDictionary<string, string>(StringComparer.Ordinal);   // entry -> .shdiff file
                if (Directory.Exists(droot))
                    foreach (var f in Directory.GetFiles(droot, "*.shdiff", SearchOption.AllDirectories)) {
                        string r = f.Substring(droot.Length + 1).Replace('\\', '/');
                        diffs[m.Mod + "/" + r.Substring(0, r.Length - ".shdiff".Length)] = f;
                    }
                var mine = Directory.Exists(work) ? Directory.GetFiles(work, "*", SearchOption.AllDirectories) : new string[0];
                foreach (var f in mine) {
                    string entry = m.Mod + "/" + f.Substring(work.Length + 1).Replace('\\', '/');
                    if (!diffs.ContainsKey(entry)) throw new Exception("no diff for " + entry + ": run tools\\make_smod_diffs.ps1");
                }
                var adds = addSpec.Where(x => x.Item1.Split('/')[0] == m.Mod).ToList();
                if (diffs.Count == 0 && adds.Count == 0) continue;
                if (!Hash.Eq(Hash.Sha256File(src), m.StockSha)) throw new Exception(src + " is not the stock " + m.Mod + ".smod");
                var spec = new SmodSpec { Mod = m.Mod, BaseSha256 = m.StockSha, BaseSize = m.StockSize };
                using (var z = ZipFile.OpenRead(src)) {
                    foreach (var kv in diffs) {
                        string entry = kv.Key, wf = Path.Combine(work, entry.Substring(m.Mod.Length + 1).Replace('/', '\\'));
                        byte[] b = SmodPatcher.ReadEntry(z, entry), d = File.ReadAllBytes(kv.Value), r;
                        try { r = LineDiff.Apply(b, d); }
                        catch (Exception e) { throw new Exception(entry + ": " + e.Message + " (stock " + m.Mod + ".smod 1.1.0.949 expected, or the diff is damaged)"); }
                        if (File.Exists(wf) && !File.ReadAllBytes(wf).SequenceEqual(r))
                            throw new Exception("stale diff for " + entry + " (its working copy in patches\\smod changed): run tools\\make_smod_diffs.ps1");
                        string rel = "smod/" + entry + ".shdiff";
                        Fs.WriteAllBytes(Paths.Join(outDir, rel), d);
                        spec.Replace.Add(new SmodReplace { Entry = entry, BaseSha256 = Hash.Sha256(b), ResultSha256 = Hash.Sha256(r), Diff = rel });
                        Console.WriteLine("diff " + entry + ": " + d.Length + " bytes (result " + r.Length + ")");
                    }
                    foreach (var (entry, file, gen) in adds) {
                        if (gen != null) {   // made from the stock archive; nothing of it ships, only the spec and the expected hash
                            var reads = new Dictionary<string, string>(StringComparer.Ordinal);
                            byte[] g = SmodGen.Make(gen, n => { byte[] b = SmodPatcher.ReadEntry(z, n); reads[n] = Hash.Sha256(b); return b; });
                            if (reads.Count == 0) throw new Exception("smod_add.txt: gen:" + gen + " reads no stock entry");
                            spec.Add.Add(new SmodAdd { Entry = entry, Gen = gen, GenBase = reads, Sha256 = Hash.Sha256(g) });
                            Console.WriteLine("gen " + entry + ": " + g.Length + " bytes (" + gen + ")");
                            continue;
                        }
                        if (file == null) { spec.Add.Add(new SmodAdd { Entry = entry }); continue; }
                        string rel = "smod_add/" + entry;
                        Fs.Copy(file, Paths.Join(outDir, rel));
                        spec.Add.Add(new SmodAdd { Entry = entry, File = rel, Sha256 = Hash.Sha256File(file) });
                        Console.WriteLine("add " + entry);
                    }
                }
                p.Smods.Add(spec);
            }
            Fs.WriteAllText(Path.Combine(outDir, "payload.json"), Json.Write(p));
            // nothing of the build PC in any file that ships (the binaries keep only their PDB file name: hook\build.cmd
            // /PDBALTPATH, launcher\build.cmd /pathmap): refused with --release, listed otherwise
            var shipped = Directory.GetFiles(outDir, "*", SearchOption.AllDirectories);
            var hits = Personal.Scan(shipped, Personal.Needles(repo, Path.GetDirectoryName(Fs.Full(stock))));
            foreach (var h in hits) Console.WriteLine((release ? "FAIL personal: " : "note: personal: ") + h);
            Console.WriteLine("personal scan: " + shipped.Length + " file(s), " + (hits.Count == 0 ? "no user / PC name or local path" : hits.Count + " hit(s)"));
            if (release && hits.Count > 0) { Console.WriteLine("refused: the payload carries the build PC's user / PC name or a local path (" + outDir + " left for a look)"); return 1; }
            Console.WriteLine("payload " + ver + " written to " + outDir);
            return 0;
        } catch (Exception e) { Console.WriteLine("ERROR: " + e.Message); return 1; }
    }

    static string ToolRepo() { return Path.GetFullPath(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "..", "..")); }

    // the one version: the payload's, the hook DLL's version string and launcher_check.js's EXPECTS = Product.Version
    static List<string> VersionSync(string repo, string hook, string ver) {
        var r = new List<string>();
        if (ver != Product.Version) r.Add("the payload version " + ver + " is not the launcher's " + Product.Version + " (launcher\\src\\Util.cs)");
        try {
            byte[] dll = File.ReadAllBytes(hook), want = System.Text.Encoding.ASCII.GetBytes(Product.Version + "\0");
            if (Personal.IndexOf(dll, want, 0) < 0) r.Add("the hook " + Path.GetFileName(hook) + " does not carry the version " + Product.Version + " (hook\\src\\launcher_status.h SHEXP_HOOK_VERSION; rebuild it)");
        } catch (Exception e) { r.Add("the hook could not be read: " + e.Message); }
        string js = Path.Combine(repo, "patches", "smod_new", "stonehearth", "ui", "stonehearth_expanded", "launcher_check.js");
        var m = File.Exists(js) ? Regex.Match(File.ReadAllText(js), @"var EXPECTS = '([^']*)'") : Match.Empty;
        if (!m.Success) r.Add("no EXPECTS in " + js);
        else if (m.Groups[1].Value != Product.Version) r.Add("launcher_check.js EXPECTS '" + m.Groups[1].Value + "' is not " + Product.Version);
        return r;
    }

    // patches\smod_add.txt: "<entry> <= <source relative to the repo root>", or "<entry> <= gen:<spec>" (made from the
    // player's stock smod by SmodGen, the same code smod_patch.ps1 uses); an entry ending in '/' is a directory
    static List<(string entry, string file, string gen)> ReadAddSpec(string repo) {
        var r = new List<(string, string, string)>();
        string f = Path.Combine(repo, "patches", "smod_add.txt");
        if (!File.Exists(f)) return r;
        foreach (var line in File.ReadAllLines(f)) {
            var l = line.Trim(); if (l.Length == 0 || l.StartsWith("#")) continue;
            int sep = l.IndexOf("<=");
            string entry = (sep < 0 ? l : l.Substring(0, sep)).Trim(), source = sep < 0 ? null : l.Substring(sep + 2).Trim();
            if (source != null && source.StartsWith("gen:")) { r.Add((entry, null, source.Substring(4).Trim())); continue; }
            string src = source != null ? Path.Combine(repo, source.Replace('/', '\\')) : null;
            if (!entry.EndsWith("/") && (src == null || !File.Exists(src))) throw new Exception("smod_add.txt: no source file for " + entry);
            r.Add((entry, src, null));
        }
        return r;
    }
}

// no user name, PC name or local path of the build PC in a shipped file (coordinator 2026-11-22). Needles, matched
// case-insensitively (ASCII letters) as UTF-8 and as UTF-16LE: the Windows user name and the PC name (3+ characters), the
// user profile and TEMP folders, the given roots (repo, game folder) and their parent folders down to one level below the
// drive root (folders with a trailing separator, either slash). One pass per file, 16 MB at a time.
static class Personal {
    public static List<string> Needles(params string[] roots) {
        var n = new List<string>();
        Action<string> add = s => { if (!string.IsNullOrEmpty(s) && s.Trim().Length >= 3 && !n.Contains(s, StringComparer.OrdinalIgnoreCase)) n.Add(s); };
        Action<string> addPath = s => { s = s.TrimEnd('\\', '/'); add(s + "\\"); add(s.Replace('\\', '/') + "/"); };
        add(Environment.UserName); add(Environment.MachineName);
        addPath(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile)); addPath(Path.GetTempPath());
        foreach (var r in roots) {
            if (string.IsNullOrEmpty(r)) continue;
            string p = Path.GetFullPath(r).TrimEnd('\\');
            while (!string.IsNullOrEmpty(p) && p.TrimEnd('\\').Length > Path.GetPathRoot(p).TrimEnd('\\').Length) { addPath(p); p = Path.GetDirectoryName(p); }
        }
        return n;
    }
    public static int IndexOf(byte[] h, byte[] p, int start) {
        for (int i = start; i + p.Length <= h.Length; i++) { int j = 0; while (j < p.Length && h[i + j] == p[j]) j++; if (j == p.Length) return i; }
        return -1;
    }
    static byte Low(byte c) { return c >= (byte)'A' && c <= (byte)'Z' ? (byte)(c + 32) : c; }
    // "<file>: <needle> [UTF-16] at <offset>: ...context..." for each needle found (once per needle and file)
    public static List<string> Scan(IEnumerable<string> files, List<string> needles) {
        var pats = new List<(byte[] b, string what)>();
        foreach (var s in needles) {
            var l = s.ToCharArray().Select(c => c >= 'A' && c <= 'Z' ? (char)(c + 32) : c).ToArray();
            pats.Add((System.Text.Encoding.UTF8.GetBytes(l), "'" + s + "'"));
            pats.Add((System.Text.Encoding.Unicode.GetBytes(l), "'" + s + "' (UTF-16)"));
        }
        var byFirst = new List<int>[256];
        for (int k = 0; k < pats.Count; k++) { int f0 = pats[k].b[0]; if (byFirst[f0] == null) byFirst[f0] = new List<int>(); byFirst[f0].Add(k); }
        int maxLen = pats.Max(x => x.b.Length);
        var hits = new List<string>();
        byte[] buf = new byte[(16 << 20) + maxLen];
        foreach (var f in files) {
            var found = new HashSet<int>();
            using (var s = new FileStream(f, FileMode.Open, FileAccess.Read, FileShare.Read)) {
                long baseOff = 0; int keep = 0;
                while (true) {
                    int n = keep, r;
                    while (n < buf.Length && (r = s.Read(buf, n, buf.Length - n)) > 0) n += r;
                    for (int i = keep; i < n; i++) buf[i] = Low(buf[i]);
                    bool last = n < buf.Length;
                    int limit = last ? n : n - (maxLen - 1);
                    for (int i = 0; i < limit; i++) {
                        var cand = byFirst[buf[i]]; if (cand == null) continue;
                        foreach (int k in cand) {
                            if (found.Contains(k)) continue;
                            byte[] p = pats[k].b; if (i + p.Length > n) continue;
                            int j = 1; while (j < p.Length && buf[i + j] == p[j]) j++;
                            if (j < p.Length) continue;
                            found.Add(k);
                            int c0 = Math.Max(0, i - 40), c1 = Math.Min(n, i + p.Length + 40);
                            var ctx = new System.Text.StringBuilder();
                            for (int q = c0; q < c1; q++) { byte c = buf[q]; if (c >= 32 && c < 127) ctx.Append((char)c); else if (c != 0) ctx.Append('.'); }
                            hits.Add(f + ": " + pats[k].what + " at " + (baseOff + i) + ": " + ctx);
                        }
                    }
                    if (last) break;
                    keep = n - limit; Buffer.BlockCopy(buf, limit, buf, 0, keep); baseOff += limit;
                }
            }
        }
        return hits;
    }
}
}

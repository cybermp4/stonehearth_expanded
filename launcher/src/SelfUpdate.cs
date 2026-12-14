// SelfUpdate.cs - Launcher 1.1: UPDATE downloads the new release and installs it (issue 18; until 1.1 UPDATE only opened
// the release page). The player presses UPDATE once; nothing happens without that press.
// - What is downloaded: one file of the release on GitHub, from the asset list of the same release-list request the
//   update check makes (UpdateCheck.cs), asked again at the press so the links are fresh:
//     StonehearthExpanded-<ver>.zip (or, for a setup install, StonehearthExpanded-<ver>-setup.exe).
//   A link must be https on github.com under this project's /releases/download/ (AssetUrlOk); GitHub sends the file from
//   its own download host, and the final address must be https on github.com or *.githubusercontent.com (FinalUrlOk).
//   The file is checked against the SHA-256 GitHub itself keeps for every release file (the asset's "digest" in the
//   release list; user 2026-12-13: "Use GitHub's checksum": the separate SHA256SUMS.txt download confused players, so
//   the release page no longer needs one). A release file without GitHub's checksum is not installed by the launcher:
//   UPDATE opens the release page as before. A mismatch, an entry outside the release folder or a file larger than the
//   caps stops the update with nothing changed in the game; the button then offers the release page.
//   The hash proves the file is the one GitHub holds for the release, not who made the release: GitHub's https is the
//   only proof of origin until the files are signed.
// - Where: <game>\stonehearth_expanded\updates\<ver>\ (guarded writes, Fs). Old version folders and unfinished
//   downloads go at the next start (Clean); the uninstall removes the folder.
// - The hand-over:
//     zip:   the release folder is taken out to updates\<ver>\StonehearthExpanded-<ver>\ and its launcher started with
//            --game <game> --self-update <ver> --after <this pid>; this launcher closes. The new one waits for this one
//            to end (Program), sees its own release folder (AppContext_.ReleasePayload), and starts the usual update
//            (MainForm.DoInstall: the save backup first, then the install, which also copies the new launcher into
//            stonehearth_expanded).
//     setup: (this launcher runs from a setup folder, AppContext_.SetupFolder) the setup is run silently with
//            /SELFUPDATE=1 /GAME=<game>; this launcher closes. The setup updates its own folder and starts the new
//            launcher with --self-update <ver> --game <game> (stonehearth_expanded.iss [Run]), which updates the game as above.
// - Never: while the game runs, when the launcher runs as administrator (no downloads or starts then, M2), in a dev
//   build without SHEXP_TEST_UPDATE_URL (dev builds take files only from a local stand-in on http://127.0.0.1).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

namespace ShExp {

public sealed class ReleaseAsset {
    public string Name, Url;
    public string Sha256;   // GitHub's own checksum of the file (lower-case hex), or null when GitHub gives none
    public long Size;
}

public static class SelfUpdate {
    public const string DirName = "updates";
    public const long MaxDownload = 1L << 30;        // 1 GB: the zip or the setup (a release is far smaller)
    public const long MaxUnpacked = 3L << 30;        // 3 GB taken out of the zip at most
    public const int MaxEntries = 20000;
    public const int TimeoutMs = 30000;              // per read: a stalled download stops, a slow one goes on

    public static string ZipName(string ver) { return "StonehearthExpanded-" + ver + ".zip"; }
    public static string SetupName(string ver) { return "StonehearthExpanded-" + ver + "-setup.exe"; }
    public static string TopFolder(string ver) { return "StonehearthExpanded-" + ver; }
    public static string UpdatesDir(string sh) { return Path.Combine(sh, DirName); }

    static string RepoPath { get { return new Uri(Product.GitHubUrl).AbsolutePath.Trim('/'); } }

    // ---- pure checks (offline_test)
    // a version safe as a folder and file name part (a release version: Versions.Compare knows it)
    public static bool VersionOk(string v) { return v != null && v.Length < 40 && Versions.Compare(v, v) != null; }

    // a release asset's link: https, github.com, this project's /releases/download/<tag>/<name>, nothing else in it.
    // Dev builds also take http on the loopback address while SHEXP_TEST_UPDATE_URL is set (the tests' stand-in).
    public static bool AssetUrlOk(string url) {
        Uri u;
        if (string.IsNullOrEmpty(url) || url.Length > 500 || !Uri.TryCreate(url, UriKind.Absolute, out u)) return false;
        if (!string.IsNullOrEmpty(u.UserInfo) || !string.IsNullOrEmpty(u.Query) || !string.IsNullOrEmpty(u.Fragment)) return false;
#if !SHEXP_RELEASE
        if (u.Scheme == "http" && u.IsLoopback && !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("SHEXP_TEST_UPDATE_URL"))) return true;
#endif
        return u.Scheme == Uri.UriSchemeHttps && u.IsDefaultPort && u.Host == "github.com" &&
               u.AbsolutePath.StartsWith("/" + RepoPath + "/releases/download/", StringComparison.Ordinal);
    }
    // where the download really came from (after GitHub's redirect): https on github.com or its download hosts
    public static bool FinalUrlOk(Uri u) {
        if (u == null) return false;
#if !SHEXP_RELEASE
        if (u.Scheme == "http" && u.IsLoopback && !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("SHEXP_TEST_UPDATE_URL"))) return true;
#endif
        return u.Scheme == Uri.UriSchemeHttps && u.IsDefaultPort && string.IsNullOrEmpty(u.UserInfo) &&
               (u.Host == "github.com" || u.Host.EndsWith(".githubusercontent.com", StringComparison.Ordinal));
    }

    // a zip entry's place under the release's top folder: the relative path with Windows' '\' (Path.DirectorySeparatorChar;
    // a folder entry ends with it),
    // or null when the entry is outside StonehearthExpanded-<ver>/, climbs out (".."), is rooted, or has a drive or
    // stream name (':') in it
    public static string EntryPath(string entry, string ver) {
        if (string.IsNullOrEmpty(entry)) return null;
        string n = entry.Replace('\\', '/');
        string top = TopFolder(ver) + "/";
        if (!n.StartsWith(top, StringComparison.Ordinal)) return null;
        string rel = n.Substring(top.Length);
        if (rel.Length == 0) return null;
        if (rel.StartsWith("/") || rel.IndexOf(':') >= 0 || rel.IndexOf('\0') >= 0) return null;
        foreach (var part in rel.TrimEnd('/').Split('/'))
            if (part.Length == 0 || part == "." || part == ".." || part.Trim().Length == 0 || part.EndsWith(".") || part.EndsWith(" ")) return null;
        return rel.Replace('/', Path.DirectorySeparatorChar);
    }

    // GitHub's checksum of a release file ("digest": "sha256:<64 hex>"): the lower-case hex, or null for anything else
    public static string DigestSha256(string digest) {
        if (digest == null || !digest.StartsWith("sha256:", StringComparison.OrdinalIgnoreCase)) return null;
        string h = digest.Substring(7).Trim();
        return h.Length == 64 && h.All(Uri.IsHexDigit) ? h.ToLowerInvariant() : null;
    }
    // the asset this update needs, or null (why says what is missing)
    public sealed class Picked { public ReleaseAsset File; public bool Setup; }
    public static Picked Pick(ReleaseInfo r, bool setup, out string why) {
        why = null;
        if (r == null || !VersionOk(r.Version)) { why = "no release version"; return null; }
        var assets = r.Assets ?? new List<ReleaseAsset>();
        Func<string, ReleaseAsset> by = n => assets.FirstOrDefault(a => a.Name == n);
        var p = new Picked { Setup = setup, File = by(setup ? SetupName(r.Version) : ZipName(r.Version)) };
        if (p.File == null) { why = "the release has no " + (setup ? SetupName(r.Version) : ZipName(r.Version)); return null; }
        if (!AssetUrlOk(p.File.Url)) { why = "the link of " + p.File.Name + " is not one of this project's release files"; return null; }
        if (p.File.Sha256 == null) { why = "GitHub gives no SHA-256 checksum for " + p.File.Name; return null; }
        if (p.File.Size > MaxDownload) { why = p.File.Name + " is larger than " + (MaxDownload >> 20) + " MB"; return null; }
        return p;
    }

    // ---- the download, the checks, the hand-over
    // what Prepare made ready: the launcher to start (zip) or the setup to run
    public sealed class Ready { public string Version, Path; public bool Setup; }

    // progress: a status line; cancelled: asked between blocks. Throws StopException (shown to the player) when anything
    // does not check out; nothing in the game folder outside updates\<ver> is touched.
    public static Ready Prepare(string sh, ReleaseInfo r, bool setup, Action<string> progress, Func<bool> cancelled) {
        string why;
        var p = Pick(r, setup, out why);
        if (p == null) throw new StopException(L.F("su.not_offered", "This release cannot be installed by the launcher ({0}).", why));
        string dir = Path.Combine(UpdatesDir(sh), r.Version);
        Fs.CreateDir(dir);
        Log.W("self-update: " + r.Version + " (" + (setup ? "setup" : "zip") + ") into " + dir);

        string want = p.File.Sha256;   // GitHub's own checksum of the release file
        string file = Path.Combine(dir, p.File.Name);
        if (!(File.Exists(file) && Sha256(file) == want)) {   // (a finished, checked download from an earlier press is used again)
            long last = -1;
            Download(p.File, file, MaxDownload, (got, total) => {
                long pct = total > 0 ? got * 100 / total : -1;
                if (pct != last) { last = pct; progress(pct >= 0 ? L.F("su.downloading_pct", "Downloading {0}: {1} %", r.Version, pct) : L.F("su.downloading_mb", "Downloading {0}: {1} MB", r.Version, got >> 20)); }
            }, cancelled);
            progress(L.T("su.verifying", "Checking the download…"));
            string got2 = Sha256(file);
            if (got2 != want) { Fs.Delete(file); throw new StopException(L.F("su.bad_hash", "The download of {0} does not match GitHub's checksum for it. It was deleted and nothing was changed.", p.File.Name)); }
        }
        Log.W("self-update: " + p.File.Name + " matches GitHub's SHA-256 (" + want + ")");
        if (setup) return new Ready { Version = r.Version, Path = file, Setup = true };

        progress(L.T("su.unpacking", "Unpacking the update…"));
        string top = TopFolder(r.Version), final = Path.Combine(dir, top), tmp = Path.Combine(dir, top + ".unpacking");
        if (Directory.Exists(tmp)) Fs.DeleteTree(tmp);
        if (Directory.Exists(final)) Fs.DeleteTree(final);
        try {
            Extract(file, tmp, r.Version, cancelled);
            if (!File.Exists(Path.Combine(tmp, "StonehearthExpanded.exe")) || !File.Exists(Path.Combine(tmp, "payload", "payload.json")))
                throw new StopException(L.T("su.not_a_release", "The downloaded release has no launcher or payload in it. Nothing was changed."));
        }
        catch { try { Fs.DeleteTree(tmp); } catch (Exception e) { Log.W("self-update: " + tmp + " not removed: " + e.Message); } throw; }
        Fs.MoveDir(tmp, final);
        Log.W("self-update: " + top + " unpacked and checked");
        return new Ready { Version = r.Version, Path = Path.Combine(final, "StonehearthExpanded.exe") };
    }

    // the hand-over's command line (Start; offline_test reads it through --cli self-update --no-start)
    public static string StartArgs(Ready rd, string game) {
        // (CommandLineToArgv: a game path never ends with '\' here, Fs.Full, except a drive root, which is no game folder)
        return rd.Setup ? "/SILENT /SUPPRESSMSGBOXES /NORESTART /SELFUPDATE=1 \"/GAME=" + game + "\""
                        : "--game \"" + game + "\" --self-update " + rd.Version + " --after " + Process.GetCurrentProcess().Id;
    }
    // start the new launcher or the setup; the caller closes this launcher right after
    public static void Start(Ready rd, string game) {
        string args = StartArgs(rd, game);
        Log.W("self-update: " + (rd.Setup ? "running the setup " + Path.GetFileName(rd.Path) : "starting the new launcher " + rd.Path) + " " + args);
        Process.Start(new ProcessStartInfo(rd.Path, args) { UseShellExecute = false, WorkingDirectory = Path.GetDirectoryName(rd.Path) });
    }

    // the next start: version folders not newer than this launcher and unfinished downloads go (a failure is logged)
    public static void Clean(string sh, string runningFrom) {
        string root = UpdatesDir(sh);
        try {
            if (!Directory.Exists(root)) return;
            foreach (var d in Directory.GetDirectories(root)) {
                string v = Path.GetFileName(d);
                if (Fs.IsInside(runningFrom, d)) continue;   // (the launcher that runs from it)
                int? c = Versions.Compare(v, Product.Version);
                if (c == null || c <= 0) { Fs.DeleteTree(d); Log.W("self-update: removed the old update folder " + v); }
                else {
                    foreach (var f in Directory.GetFiles(d, "*.partial")) Fs.Delete(f);
                    foreach (var u in Directory.GetDirectories(d, "*.unpacking")) Fs.DeleteTree(u);
                }
            }
            Fs.DeleteDirIfEmpty(root);
        } catch (Exception e) { Log.W("self-update: the update folder was not cleaned: " + e.Message); }
    }

    static void Download(ReleaseAsset a, string dest, long cap, Action<long, long> progress, Func<bool> cancelled) {
        if (!AssetUrlOk(a.Url)) throw new StopException(L.F("su.bad_link", "The link of {0} is not one of this project's release files. Nothing was changed.", a.Name));
        try {
            var p = ServicePointManager.SecurityProtocol;
            if (p != SecurityProtocolType.SystemDefault) ServicePointManager.SecurityProtocol = p | SecurityProtocolType.Tls12;
        } catch { }
        string part = dest + ".partial";
        Fs.CheckWrite(part); Fs.CheckWrite(dest);
        var req = (HttpWebRequest)WebRequest.Create(a.Url);
        req.Method = "GET";
        req.UserAgent = UpdateCheck.UserAgent;
        req.Accept = "application/octet-stream";
        req.Timeout = TimeoutMs;
        req.ReadWriteTimeout = TimeoutMs;
        req.UseDefaultCredentials = false;
        req.PreAuthenticate = false;
        req.AllowAutoRedirect = true;
        req.MaximumAutomaticRedirections = 3;
        try {
            using (var resp = (HttpWebResponse)req.GetResponse()) {
                if (!FinalUrlOk(resp.ResponseUri)) throw new StopException(L.F("su.bad_host", "The download of {0} came from {1}, not from GitHub. Nothing was changed.", a.Name, resp.ResponseUri != null ? resp.ResponseUri.Host : "?"));
                long total = resp.ContentLength;
                if (total > cap) throw new StopException(L.F("su.too_big", "{0} is larger than expected. Nothing was changed.", a.Name));
                using (var s = resp.GetResponseStream())
                using (var o = new FileStream(part, FileMode.Create, FileAccess.Write, FileShare.None)) {
                    var buf = new byte[1 << 16];
                    long got = 0; int n;
                    while ((n = s.Read(buf, 0, buf.Length)) > 0) {
                        if (cancelled != null && cancelled()) throw new StopException(L.T("su.cancelled", "The update was cancelled. Nothing was changed."));
                        got += n;
                        if (got > cap) throw new StopException(L.F("su.too_big", "{0} is larger than expected. Nothing was changed.", a.Name));
                        o.Write(buf, 0, n);
                        if (progress != null) progress(got, total);
                    }
                    if (total >= 0 && got != total) throw new StopException(L.F("su.incomplete", "The download of {0} stopped early. Try UPDATE again.", a.Name));
                }
            }
        } catch (WebException e) {
            try { Fs.Delete(part); } catch { }
            throw new StopException(L.F("su.download_failed", "The download of {0} failed ({1}). Nothing was changed.", a.Name, UpdateCheck.Describe(e)));
        } catch {
            try { Fs.Delete(part); } catch { }
            throw;
        }
        if (File.Exists(dest)) Fs.Delete(dest);
        Fs.Move(part, dest, false);
    }

    // take the release folder out of the (checked) zip into `into`: only entries under StonehearthExpanded-<ver>/, each
    // no longer than the zip says, within the caps; nothing outside `into` is written
    static void Extract(string zip, string into, string ver, Func<bool> cancelled) {
        string top = TopFolder(ver) + "/";
        long total = 0;
        Fs.CreateDir(into);
        string intoFull = Fs.Full(into) + Path.DirectorySeparatorChar;
        using (var z = ZipFile.OpenRead(zip)) {
            if (z.Entries.Count > MaxEntries) throw new StopException(L.T("su.zip_odd", "The downloaded release does not look like one. Nothing was changed."));
            foreach (var e in z.Entries) {
                if (cancelled != null && cancelled()) throw new StopException(L.T("su.cancelled", "The update was cancelled. Nothing was changed."));
                string rel = EntryPath(e.FullName, ver);
                if (e.FullName.Replace('\\', '/') == top) continue;   // the top folder's own entry
                if (rel == null) throw new StopException(L.F("su.zip_entry", "The downloaded release holds a file outside its folder ({0}). Nothing was changed.", e.FullName));
                string dest = Path.GetFullPath(Path.Combine(into, rel));
                if (!dest.StartsWith(intoFull, StringComparison.OrdinalIgnoreCase)) throw new StopException(L.F("su.zip_entry", "The downloaded release holds a file outside its folder ({0}). Nothing was changed.", e.FullName));
                if (rel[rel.Length - 1] == Path.DirectorySeparatorChar) { Fs.CreateDir(dest); continue; }
                total += e.Length;
                if (e.Length < 0 || total > MaxUnpacked) throw new StopException(L.T("su.zip_odd", "The downloaded release does not look like one. Nothing was changed."));
                Fs.CreateDir(Path.GetDirectoryName(dest));
                Fs.CheckWrite(dest);
                using (var s = e.Open())
                using (var o = new FileStream(dest, FileMode.CreateNew, FileAccess.Write, FileShare.None)) {
                    var buf = new byte[1 << 16]; long got = 0; int n;
                    while ((n = s.Read(buf, 0, buf.Length)) > 0) {
                        got += n;
                        if (got > e.Length) throw new StopException(L.T("su.zip_odd", "The downloaded release does not look like one. Nothing was changed."));
                        o.Write(buf, 0, n);
                    }
                }
            }
        }
    }

    public static string Sha256(string path) {
        using (var sha = SHA256.Create()) using (var s = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read)) return Hex.Lower(sha.ComputeHash(s));
    }
    static class Hex { public static string Lower(byte[] b) { var sb = new StringBuilder(b.Length * 2); foreach (var x in b) sb.Append(x.ToString("x2")); return sb.ToString(); } }
}

}

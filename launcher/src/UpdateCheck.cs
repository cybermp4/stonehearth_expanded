// UpdateCheck.cs - the update check, the launcher's one request when the window opens (release item 33, user 2026-12-05: "I am down for the github link
// and Yellow 'Update' button replacing play"; docs\launcher_design.md section 37). When the window opens on an installed
// game, one GET of GitHub's release list of the project, in the background. If a release newer than this launcher and the
// installed version is there, the main page's PLAY becomes a yellow UPDATE that opens that release's GitHub page in the
// browser. The check itself downloads and installs nothing. Launcher 1.1 (issue 18): pressing UPDATE downloads that
// release's files listed here (assets) and installs them (SelfUpdate.cs); the release page stays the fallback.
// - What goes out: GET https://api.github.com/repos/cybermp4/stonehearth_expanded/releases?per_page=30 with
//   User-Agent "StonehearthExpanded-Launcher/<version>", Accept application/vnd.github+json and GitHub's API version
//   header. Nothing else: no cookie, no token, no id, no path, no hardware or game data. GitHub sees the IP address, as
//   for any web page.
// - The list, not /releases/latest: that one skips pre-releases, and the betas are pre-releases. Drafts are skipped;
//   a tag must be a release version (v1.0.0, 1.0.0-beta4 ...: Versions.Compare, so 1.0.0-beta4 < 1.0.0); the newest wins.
// - The page opened is the release's html_url only when it is a page of this project's releases
//   (https://github.com/cybermp4/stonehearth_expanded/releases/...), else the list of releases (PageFor).
// - It never blocks: its own background thread, an 8 s limit on the connection and on the answer, at most 1 MB read.
//   Any failure (offline, a proxy, GitHub's rate limit, a broken answer) only goes to launcher.log; the window stays as
//   it was.
// - Off: launcher.ini update_check=0. Dev builds ask only a local stand-in: SHEXP_TEST_UPDATE_URL=http://127.0.0.1:<port>/...
//   (offline_test, gui_test); without it they make no request at all. Release builds always ask GitHub (when on).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Text;
using System.Web.Script.Serialization;

namespace ShExp {

public sealed class ReleaseInfo {
    public string Version;   // the tag without a leading v
    public string Tag, Name, Url;
    public bool Prerelease;
    public List<ReleaseAsset> Assets = new List<ReleaseAsset>();   // the release's files (name, link, size): SelfUpdate
}

public static class UpdateCheck {
    public const int TimeoutMs = 8000;
    const int MaxBytes = 1 << 20;
    // owner/name of the project (Product.GitHubUrl: https://github.com/cybermp4/stonehearth_expanded)
    static string RepoPath { get { return new Uri(Product.GitHubUrl).AbsolutePath.Trim('/'); } }
    public static string ApiUrl { get { return "https://api.github.com/repos/" + RepoPath + "/releases?per_page=30"; } }
    public static string ReleasesPage { get { return Product.GitHubUrl + "/releases"; } }
    public static string UserAgent { get { return "StonehearthExpanded-Launcher/" + Product.Version; } }

    // where to ask, or null (why: the reason); release builds: GitHub
    public static string Endpoint(out string why) {
        why = null;
#if !SHEXP_RELEASE
        string t = Environment.GetEnvironmentVariable("SHEXP_TEST_UPDATE_URL");
        Uri u;
        if (string.IsNullOrEmpty(t)) { why = "a dev build asks only a local stand-in (SHEXP_TEST_UPDATE_URL)"; return null; }
        if (!Uri.TryCreate(t, UriKind.Absolute, out u) || u.Scheme != "http" || !u.IsLoopback) { why = "SHEXP_TEST_UPDATE_URL is not http://127.0.0.1:<port>/...: " + t; return null; }
        return t;
#else
        return ApiUrl;
#endif
    }

    public sealed class Result {
        public ReleaseInfo Newer;   // a newer release, or null
        public ReleaseInfo Latest;  // the newest release in the list (newer or not; the cache keeps it), or null
        public string Note;         // what happened (launcher.log)
        public bool Failed, Skipped;
        public long Ms;
    }

    // than: the versions to beat (this launcher's, the installed one); a version that is not a release version is left out
    public static Result Run(params string[] than) {
        var sw = Stopwatch.StartNew();
        var r = new Result();
        try {
            string why, url = Endpoint(out why);
            if (url == null) { r.Skipped = true; r.Note = why; return r; }
            string json = Fetch(url, TimeoutMs);
            r.Newer = Newest(json, than, out r.Note);
            string ignored; r.Latest = Latest(json, out ignored);
        } catch (Exception e) { r.Failed = true; r.Note = Describe(e); }
        finally { r.Ms = sw.ElapsedMilliseconds; }
        return r;
    }

    // ---- the last check's result (launcher.ini update_seen*: the newest release seen and when), for the next start
    public static ReleaseInfo Cached(Settings s) {
        if (s == null || string.IsNullOrEmpty(s.UpdateSeen) || Versions.Compare(s.UpdateSeen, s.UpdateSeen) == null) return null;
        return new ReleaseInfo { Version = s.UpdateSeen, Url = PageFor(s.UpdateSeenUrl) };
    }
    // the release when it is newer than every comparable version in `than`, else null
    public static ReleaseInfo NewerThan(ReleaseInfo r, params string[] than) {
        if (r == null) return null;
        string ours = null;
        foreach (var t in than ?? new string[0])
            if (t != null && Versions.Compare(t, t) != null && (ours == null || Versions.Compare(t, ours) > 0)) ours = t;
        return ours != null && Versions.Compare(r.Version, ours) > 0 ? r : null;
    }

    // ---- Steam's Play with the launch option (S2; section 37). The start is held only for a known newer release: the
    // cached one at once, else this start's check when it answered within S2WaitMs (fresh = null: no answer in time).
    // Anything else starts the game as before; the check goes on and refreshes the cache for the next start.
    public const int S2WaitMs = 2000;
    public static ReleaseInfo S2Hold(ReleaseInfo cachedNewer, Result fresh, out string why) {
        if (cachedNewer != null) { why = "a newer release seen at an earlier check (" + cachedNewer.Version + ")"; return cachedNewer; }
        if (fresh == null) { why = "no answer within " + S2WaitMs / 1000 + " s"; return null; }
        if (fresh.Skipped) { why = "no check (" + fresh.Note + ")"; return null; }
        if (fresh.Failed) { why = "the check failed (" + fresh.Note + ")"; return null; }
        if (fresh.Newer != null) { why = "a newer release, checked now (" + fresh.Newer.Version + ")"; return fresh.Newer; }
        why = "no newer release"; return null;
    }

    // the answer's text (UTF-8, at most MaxBytes); WebException for HTTP errors and time-outs
    public static string Fetch(string url, int timeoutMs) {
        // GitHub needs TLS 1.2 or newer: added unless Windows chooses (SystemDefault)
        try {
            var p = ServicePointManager.SecurityProtocol;
            if (p != SecurityProtocolType.SystemDefault) ServicePointManager.SecurityProtocol = p | SecurityProtocolType.Tls12;
        } catch { }
        var req = (HttpWebRequest)WebRequest.Create(url);
        req.Method = "GET";
        req.UserAgent = UserAgent;
        req.Accept = "application/vnd.github+json";
        req.Headers["X-GitHub-Api-Version"] = "2022-11-28";
        req.Timeout = timeoutMs;
        req.ReadWriteTimeout = timeoutMs;
        req.KeepAlive = false;
        req.UseDefaultCredentials = false;
        req.PreAuthenticate = false;
        req.MaximumAutomaticRedirections = 3;
        req.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
        using (var resp = (HttpWebResponse)req.GetResponse())
        using (var s = resp.GetResponseStream())
        using (var ms = new MemoryStream()) {
            var buf = new byte[16384];
            int n;
            while ((n = s.Read(buf, 0, buf.Length)) > 0) {
                ms.Write(buf, 0, n);
                if (ms.Length > MaxBytes) throw new InvalidDataException("the answer is larger than " + (MaxBytes >> 10) + " KB");
            }
            return Encoding.UTF8.GetString(ms.ToArray());
        }
    }

    // the newest release in GitHub's list, newer or not (drafts and tags that are not release versions skipped), or null
    public static ReleaseInfo Latest(string json, out string note) {
        var r = Newest(json, new[] { "0.0.0-alpha0" }, out note);   // (anything beats 0.0.0-alpha0)
        return r;
    }

    // the newest release in GitHub's list (drafts and tags that are not release versions skipped) when it is newer than
    // every comparable version in `than`, else null; note: what was seen (launcher.log, --cli update-check)
    public static ReleaseInfo Newest(string json, string[] than, out string note) {
        object root = new JavaScriptSerializer { MaxJsonLength = MaxBytes * 2 }.DeserializeObject(json);
        var list = root as object[];
        if (list == null) throw new InvalidDataException("the answer is not a list of releases");
        ReleaseInfo best = null;
        int count = 0, drafts = 0, odd = 0;
        foreach (var o in list) {
            var d = o as Dictionary<string, object>;
            if (d == null) { odd++; continue; }
            count++;
            if (Bool(d, "draft")) { drafts++; continue; }
            string tag = Str(d, "tag_name");
            string v = tag != null && tag.Length > 1 && (tag[0] == 'v' || tag[0] == 'V') ? tag.Substring(1) : tag;
            if (Versions.Compare(v, v) == null) { odd++; continue; }
            if (best == null || Versions.Compare(v, best.Version) > 0)
                best = new ReleaseInfo { Version = v, Tag = tag, Name = Str(d, "name"), Url = Str(d, "html_url"), Prerelease = Bool(d, "prerelease"), Assets = ParseAssets(d) };
        }
        string ours = null;
        foreach (var t in than ?? new string[0])
            if (t != null && Versions.Compare(t, t) != null && (ours == null || Versions.Compare(t, ours) > 0)) ours = t;
        note = count + " release(s), " + drafts + " draft(s) skipped, " + odd + " not a release version; newest " +
               (best != null ? best.Version + (best.Prerelease ? " (pre-release)" : "") : "none") + ", ours " + (ours ?? "not a release version");
        if (best == null || ours == null || Versions.Compare(best.Version, ours) <= 0) return null;
        best.Url = PageFor(best.Url);
        return best;
    }

    // the page to open: the release's own page when it is one of this project's release pages (https, github.com, the
    // project's /releases/ path, no query or fragment), else the list of releases
    public static string PageFor(string htmlUrl) {
        Uri u;
        if (!string.IsNullOrEmpty(htmlUrl) && htmlUrl.Length < 300 && Uri.TryCreate(htmlUrl, UriKind.Absolute, out u) &&
            u.Scheme == Uri.UriSchemeHttps && u.Host == "github.com" && u.IsDefaultPort && string.IsNullOrEmpty(u.Query) && string.IsNullOrEmpty(u.Fragment) &&
            string.IsNullOrEmpty(u.UserInfo) && u.AbsolutePath.StartsWith("/" + RepoPath + "/releases/", StringComparison.Ordinal))
            return u.AbsoluteUri;
        return ReleasesPage;
    }

    // one line for the log: the kind of failure, never a stack
    public static string Describe(Exception e) {
        var we = e as WebException;
        if (we != null) {
            var hr = we.Response as HttpWebResponse;
            if (we.Status == WebExceptionStatus.Timeout) return "no answer within " + TimeoutMs / 1000 + " s";
            if (hr != null) return "HTTP " + (int)hr.StatusCode + " " + hr.StatusDescription + ((int)hr.StatusCode == 403 || (int)hr.StatusCode == 429 ? " (GitHub's limit for requests?)" : "");
            if (we.Status == WebExceptionStatus.NameResolutionFailure) return "no connection (the name api.github.com was not found)";
            return we.Status + ": " + we.Message;
        }
        return e.GetType().Name + ": " + e.Message;
    }

    // the release's files: name, browser_download_url, size, digest (GitHub's SHA-256; SelfUpdate checks the links before
    // any download and the file against the digest)
    static List<ReleaseAsset> ParseAssets(Dictionary<string, object> d) {
        var r = new List<ReleaseAsset>();
        object v;
        if (!d.TryGetValue("assets", out v) || !(v is object[])) return r;
        foreach (var o in (object[])v) {
            var a = o as Dictionary<string, object>;
            if (a == null) continue;
            object size; long n = 0;
            if (a.TryGetValue("size", out size) && size != null) { try { n = Convert.ToInt64(size); } catch { n = 0; } }
            string name = Str(a, "name"), url = Str(a, "browser_download_url");
            if (name != null && url != null) r.Add(new ReleaseAsset { Name = name, Url = url, Size = n, Sha256 = SelfUpdate.DigestSha256(Str(a, "digest")) });
        }
        return r;
    }
    static string Str(Dictionary<string, object> d, string k) { object v; return d.TryGetValue(k, out v) ? v as string : null; }
    static bool Bool(Dictionary<string, object> d, string k) { object v; return d.TryGetValue(k, out v) && v is bool && (bool)v; }
}

// The rising PLAY above UPDATE (user 2026-12-05: "hovering update should do a drop down but in reverse, raise up? So the
// play button appears above update"). With a newer release the big button is UPDATE for good; PLAY (the installed
// version) is in this one-item menu that rises from it. It opens:
//  - by hover: the mouse on UPDATE (or its arrow); it stays open while the mouse is on UPDATE or PLAY and closes when
//    the mouse leaves both;
//  - by the arrow on UPDATE's right side (a click or a tap; touch screens), or by the Up key: it stays open until PLAY or
//    UPDATE is pressed, the arrow again, Down or Esc, or a click anywhere else.
// The window draws PLAY directly above UPDATE (Above: the same width and height, touching it) and keeps the state here
// (offline_test drives this class through reflection).
public sealed class PlayMenu {
    public bool Open { get; private set; }
    public string By { get; private set; }   // hover | arrow | keyboard (null when closed)
    // the mouse moved: over UPDATE or its arrow, over the menu's PLAY, or over neither; true when Open changed
    public bool Hover(bool overUpdate, bool overPlay) {
        if (overUpdate || (Open && overPlay)) { if (Open) return false; Open = true; By = "hover"; return true; }
        if (Open && By == "hover") { Close(); return true; }
        return false;
    }
    // the mouse left the window: a hover menu closes
    public bool Leave() { if (Open && By == "hover") { Close(); return true; } return false; }
    // the arrow: open and stay open (a hover menu becomes one that stays), or close a menu that stays
    public bool Arrow() {
        if (Open && By != "hover") Close(); else { Open = true; By = "arrow"; }
        return true;
    }
    // keys: Up opens it (stays), Down / Esc close it; true when the key was used
    public bool Key(System.Windows.Forms.Keys k) {
        if (k == System.Windows.Forms.Keys.Up) { if (Open && By != "hover") return true; Open = true; By = "keyboard"; return true; }
        if ((k == System.Windows.Forms.Keys.Down || k == System.Windows.Forms.Keys.Escape) && Open) { Close(); return true; }
        return false;
    }
    // a click somewhere else (not UPDATE, its arrow or PLAY): a menu that stays closes
    public bool ClickElsewhere() { if (Open && By != "hover") { Close(); return true; } return false; }
    public void Close() { Open = false; By = null; }
    // the menu's PLAY: directly above UPDATE, the same size, touching it (no gap the mouse could fall into)
    public static System.Drawing.RectangleF Above(System.Drawing.RectangleF update) {
        return new System.Drawing.RectangleF(update.X, update.Y - update.Height, update.Width, update.Height);
    }
    // the arrow: the right end of UPDATE, `width` wide, inside the button's face (the art's 13-unit bottom ledge left out)
    public static System.Drawing.RectangleF ArrowOf(System.Drawing.RectangleF update, float width, float scale) {
        return new System.Drawing.RectangleF(update.Right - width - 4 * scale, update.Y + 4 * scale, width, update.Height - 15 * scale);
    }
}

}

// GameAssets.cs - the launcher's look comes from the player's own game (user request 2026-11-21: Stonehearth background,
// Stonehearth-style buttons and icons from the game). Everything is read at run time from mods\stonehearth.smod (any
// variant: stock or patched hold the same art) or from the launcher's stock copy. One exception, the user's decision
// 2026-11-23: the banner picture (assets\launcher\banner_town.jpg, Stonehearth promotional art (c) Radiant Entertainment,
// credited in CREDITS.txt) is embedded in the launcher. Without the game files the launcher falls back to plain colours.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Runtime.InteropServices;

namespace ShExp {

public sealed class GameAssets {
    const string Ui = "stonehearth/ui/";
    public Image Background, Logo, Panel, TitleBar, Close, Well, CheckOff, CheckOn;
    public Image Banner;   // the title logo as in game (user 2026-11-21): the unused beta banner logo with EXPANDED on it
    // the window's picture (user 2026-11-23: "Use my picture"; embedded, see the top) and its frame: the dark rim of the
    // game's select_game_story background, read from the player's smod and kept as a small atlas (FrameAtlas)
    public Image Town, Frame;
    // the rim in shell/select_game_story/images/background.png (1920 x 1080): its opaque part and the rim's widths there
    // (the bottom with its ledge and notch); the atlas keeps the corners and FrameEdge pixels of each edge
    public static readonly Rectangle FrameSrc = new Rectangle(5, 70, 1906, 1003);
    public const int FrameTop = 28, FrameRight = 27, FrameBottom = 57, FrameLeft = 26, FrameEdge = 256;
    public readonly Dictionary<string, Image> Buttons = new Dictionary<string, Image>();   // grey gold hover green red warn blue
    // the main page's link icons (embedded: assets\links, in the logos' colours, user 2026-12-14): steam discord github kofi
    public readonly Dictionary<string, Image> Links = new Dictionary<string, Image>();
    public FontFamily Grobold, Autour;
    // the game UI's own mouse cursors (user request 2026-11-22): base.less .arrowCursor / .handCursor
    public System.Windows.Forms.Cursor Arrow, Hand;
    readonly PrivateFontCollection _fonts = new PrivateFontCollection();
    public bool FromGame;
    public static string[] Backgrounds = { "foreground_1.jpg", "foreground_2.jpg", "foreground_4.jpg", "foreground_3.jpg" };

    public static GameAssets Load(string game, int background = 0) {
        var a = new GameAssets();
        a.Town = Embedded("banner_town.jpg");
        foreach (var n in new[] { "steam", "discord", "github", "kofi" }) {
            var li = Embedded("link_" + n + ".png");
            if (li != null) a.Links[n] = li;
        }
        if (game == null) return a;
        foreach (var smod in new[] { Path.Combine(game, "mods", "stonehearth.smod"), Path.Combine(game, "stonehearth_expanded", "smods", "original", "stonehearth.smod"), Path.Combine(game, "stonehearth_expanded", "smods", "patched", "stonehearth.smod") }) {
            if (!File.Exists(smod)) continue;
            try {
                using (var z = ZipFile.OpenRead(smod)) {
                    // decoded into a standalone bitmap: Image.FromStream would need its stream for the image's lifetime
                    Func<string, Image> img = n => {
                        var e = z.GetEntry(Ui + n); if (e == null) return null;
                        using (var s = e.Open()) using (var ms = new MemoryStream()) { s.CopyTo(ms); ms.Position = 0; using (var tmp = Image.FromStream(ms)) return new Bitmap(tmp); }
                    };
                    a.Background = img("shell/title/images/" + Backgrounds[Math.Abs(background) % Backgrounds.Length]) ?? img("shell/title/images/foreground_1.jpg");
                    a.Logo = img("shell/title/images/stonehearth_logo.png");
                    a.Panel = img("root/css/images/gui/panel.png");
                    a.TitleBar = img("root/css/images/gui/title.png");
                    a.Close = img("root/css/images/gui/close_button.png");
                    a.Well = img("root/css/images/gui/well.png");
                    a.CheckOff = img("shell/title/images/checkbox.png");
                    a.CheckOn = img("shell/title/images/checkbox_checked.png");
                    // blue: the game's button_blue.png, the same family and border slices as the others: the Bug report buttons
                    // (user, beta 3 L4: "make it blue", consistent with the other buttons; it was the brown button_brown.png)
                    foreach (var (k, f) in new[] { ("grey", "button.png"), ("gold", "button_gold.png"), ("hover", "button_hover.png"), ("green", "button_ok.png"), ("red", "button_red.png"), ("warn", "button_warn.png"), ("blue", "button_blue.png") }) {
                        var i = img("root/css/images/gui/" + f); if (i != null) a.Buttons[k] = i;
                    }
                    a.Grobold = a.Font(z, Ui + "root/css/fonts/grobold/GROBOLD.ttf");
                    a.Autour = a.Font(z, Ui + "root/css/fonts/autourone/AutourOne-Regular-webfont.ttf");
                    a.Arrow = Cur(z, Ui + "root/css/images/cursors/arrow.cur");
                    a.Hand = Cur(z, Ui + "root/css/images/cursors/Finalhand.cur");
                    using (var fr = img("shell/select_game_story/images/background.png")) {
                        if (fr != null) { try { a.Frame = FrameAtlas(fr); } catch (Exception e) { Log.W("window frame: " + e.Message); } }
                    }
                    var beta = img("shell/title/images/stonehearth_logo_beta.png") as Bitmap;
                    if (beta != null && a.Grobold != null) { try { a.Banner = Draw.BannerLogo(beta, a.Grobold); } catch (Exception e) { Log.W("banner logo: " + e.Message); } }
                    a.FromGame = a.Background != null && a.Panel != null;
                }
                if (a.FromGame) break;
            } catch (Exception e) { Log.W("assets from " + smod + ": " + e.Message); }
        }
        return a;
    }
    // a picture embedded in the launcher (build.cmd: /resource ... ,ShExp.<name>); null if missing or unreadable
    static Image Embedded(string name) {
        try {
            using (var s = typeof(GameAssets).Assembly.GetManifestResourceStream("ShExp." + name)) {
                if (s == null) { Log.W("embedded " + name + ": not in the launcher"); return null; }
                using (var tmp = Image.FromStream(s)) return new Bitmap(tmp);
            }
        } catch (Exception e) { Log.W("embedded " + name + ": " + e.Message); return null; }
    }
    // the rim only (about 0.4 MB instead of the whole 1920 x 1080 picture): corners as they are, FrameEdge pixels from the
    // middle of each edge (no notch there: an edge is stretched), the centre left empty (Draw.WindowFrame never draws it),
    // and right of it the bottom ledge's notch (FrameNotchW pixels around it; stamped once at its own size, at
    // FrameNotchAt of the width as in the game's picture)
    public const int FrameNotchSrcX = 690, FrameNotchW = 46; public const float FrameNotchAt = 0.37f;
    static Bitmap FrameAtlas(Image src) {
        var s = FrameSrc; int T = FrameTop, R = FrameRight, B = FrameBottom, L = FrameLeft, E = FrameEdge;
        if (src.Width < s.Right || src.Height < s.Bottom) throw new Exception("unexpected size " + src.Width + "x" + src.Height);
        var a = new Bitmap(L + E + R + FrameNotchW, T + E + B, System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
        using (var g = Graphics.FromImage(a)) {
            g.CompositingMode = CompositingMode.SourceCopy; g.InterpolationMode = InterpolationMode.NearestNeighbor; g.PixelOffsetMode = PixelOffsetMode.Half;
            Action<int, int, int, int, int, int> put = (dx, dy, sx, sy, w, h) => g.DrawImage(src, new Rectangle(dx, dy, w, h), new Rectangle(s.X + sx, s.Y + sy, w, h), GraphicsUnit.Pixel);
            int ex = (s.Width - E) / 2, ey = (s.Height - E) / 2;
            put(0, 0, 0, 0, L, T);                         put(L, 0, ex, 0, E, T);                         put(L + E, 0, s.Width - R, 0, R, T);
            put(0, T, 0, ey, L, E);                                                                         put(L + E, T, s.Width - R, ey, R, E);
            put(0, T + E, 0, s.Height - B, L, B);          put(L, T + E, ex, s.Height - B, E, B);          put(L + E, T + E, s.Width - R, s.Height - B, R, B);
            put(L + E + R, T + E, FrameNotchSrcX, s.Height - B, FrameNotchW, B);
        }
        return a;
    }
    FontFamily Font(ZipArchive z, string name) {
        var e = z.GetEntry(name); if (e == null) return null;
        byte[] b; using (var s = e.Open()) using (var ms = new MemoryStream()) { s.CopyTo(ms); b = ms.ToArray(); }
        IntPtr p = Marshal.AllocCoTaskMem(b.Length);   // must live as long as the collection: never freed
        Marshal.Copy(b, 0, p, b.Length);
        int before = _fonts.Families.Length;
        _fonts.AddMemoryFont(p, b.Length);
        return _fonts.Families.Length > before ? _fonts.Families[_fonts.Families.Length - 1] : null;
    }
    [DllImport("user32", SetLastError = true)] static extern IntPtr CreateIconFromResourceEx(byte[] bits, uint cb, bool icon, uint ver, int cx, int cy, uint flags);
    // a .cur file -> a cursor with its colours and alpha (WinForms' Cursor(Stream) keeps only black and white).
    // File: ICONDIR (6 bytes, type 2) + ICONDIRENTRY (16: width, height, colours, 0, hotspot x, hotspot y, size, offset) +
    // the image; CreateIconFromResourceEx wants the hotspot (2 WORDs) followed by that image. The handle lives as long
    // as the launcher (never destroyed).
    static System.Windows.Forms.Cursor Cur(ZipArchive z, string name) {
        try {
            var e = z.GetEntry(name); if (e == null) return null;
            byte[] b; using (var s = e.Open()) using (var ms = new MemoryStream()) { s.CopyTo(ms); b = ms.ToArray(); }
            if (b.Length < 22 || BitConverter.ToUInt16(b, 2) != 2 || BitConverter.ToUInt16(b, 4) < 1) return null;
            int w = b[6] == 0 ? 256 : b[6], h = b[7] == 0 ? 256 : b[7];
            int size = BitConverter.ToInt32(b, 14), off = BitConverter.ToInt32(b, 18);
            if (off < 22 || size <= 0 || (long)off + size > b.Length) return null;
            var res = new byte[4 + size];
            Buffer.BlockCopy(b, 10, res, 0, 4);          // hotspot x, y
            Buffer.BlockCopy(b, off, res, 4, size);
            IntPtr hc = CreateIconFromResourceEx(res, (uint)res.Length, false, 0x00030000, w, h, 0);
            if (hc == IntPtr.Zero) { Log.W("cursor " + name + ": CreateIconFromResourceEx failed " + Marshal.GetLastWin32Error()); return null; }
            return new System.Windows.Forms.Cursor(hc);
        } catch (Exception ex) { Log.W("cursor " + name + ": " + ex.Message); return null; }
    }
    // a language whose letters the game's fonts lack names its own (Lang.cs: lang.font_control / lang.font_body)
    public FontFamily Control { get { return L.ControlFont ?? Grobold ?? FontFamily.GenericSansSerif; } }
    public FontFamily Body { get { return L.BodyFont ?? Autour ?? FontFamily.GenericSansSerif; } }
}

// Drawing helpers in the game's style
public static class Draw {
    // CSS border-image: corners fixed, edges and centre stretched (slices in source pixels: top right bottom left)
    public static void NineSlice(Graphics g, Image img, RectangleF r, int top, int right, int bottom, int left, float scale = 1f) {
        if (img == null) { using (var b = new SolidBrush(Color.FromArgb(80, 70, 60))) g.FillRectangle(b, r); return; }
        float w = img.Width, h = img.Height, T = top * scale, R = right * scale, B = bottom * scale, L = left * scale;
        var im = g.InterpolationMode; var po = g.PixelOffsetMode;
        g.InterpolationMode = InterpolationMode.NearestNeighbor; g.PixelOffsetMode = PixelOffsetMode.Half;
        Action<float, float, float, float, float, float, float, float> blit = (dx, dy, dw, dh, sx, sy, sw, sh) => {
            if (dw > 0 && dh > 0 && sw > 0 && sh > 0) g.DrawImage(img, new RectangleF(dx, dy, dw, dh), new RectangleF(sx, sy, sw, sh), GraphicsUnit.Pixel);
        };
        float cw = r.Width - L - R, ch = r.Height - T - B;
        blit(r.X, r.Y, L, T, 0, 0, left, top);
        blit(r.X + L, r.Y, cw, T, left, 0, w - left - right, top);
        blit(r.Right - R, r.Y, R, T, w - right, 0, right, top);
        blit(r.X, r.Y + T, L, ch, 0, top, left, h - top - bottom);
        blit(r.X + L, r.Y + T, cw, ch, left, top, w - left - right, h - top - bottom);
        blit(r.Right - R, r.Y + T, R, ch, w - right, top, right, h - top - bottom);
        blit(r.X, r.Bottom - B, L, B, 0, h - bottom, left, bottom);
        blit(r.X + L, r.Bottom - B, cw, B, left, h - bottom, w - left - right, bottom);
        blit(r.Right - R, r.Bottom - B, R, B, w - right, h - bottom, right, bottom);
        g.InterpolationMode = im; g.PixelOffsetMode = po;
    }

    // the game's ".outlined" text: fill with an outline around it; align: 0 left, 1 centre, 2 right; returns the height used
    public static float Text(Graphics g, string s, FontFamily fam, float size, Color fill, Color outline, RectangleF r, int align = 0, bool vcenter = false, float outlineWidth = 3f, bool single = false) {
        if (string.IsNullOrEmpty(s)) return 0;
        if (L.Fit) { float k = FitScale(s, fam, size, r, single, vcenter); if (k < 1f) { size *= k; outlineWidth *= Math.Max(0.7f, k); } }
        using (var fmt = new StringFormat(StringFormat.GenericTypographic) { Alignment = align == 0 ? StringAlignment.Near : align == 1 ? StringAlignment.Center : StringAlignment.Far, Trimming = !single ? StringTrimming.Word : s.IndexOf('\\') >= 0 ? StringTrimming.EllipsisPath : StringTrimming.EllipsisCharacter })
        using (var path = new GraphicsPath()) {
            if (single) fmt.FormatFlags |= StringFormatFlags.NoWrap; else fmt.FormatFlags &= ~StringFormatFlags.NoWrap;
            path.AddString(s, fam, 0, size, new RectangleF(r.X, r.Y, r.Width, single ? Math.Max(r.Height, size * 1.6f) : 10000), fmt);
            var b = path.GetBounds();
            if (vcenter && b.Height > 0) { using (var m = new Matrix()) { m.Translate(0, r.Y + (r.Height - b.Height) / 2 - b.Y); path.Transform(m); } }
            var sm = g.SmoothingMode; g.SmoothingMode = SmoothingMode.AntiAlias;
            if (outline.A > 0) using (var pen = new Pen(outline, outlineWidth) { LineJoin = LineJoin.Round }) g.DrawPath(pen, path);
            using (var br = new SolidBrush(fill)) g.FillPath(br, path);
            g.SmoothingMode = sm;
            return b.Height <= 0 ? 0 : b.Bottom - r.Y;
        }
    }

    // A translation (L.Fit) is often longer than the English the layout was made for: its text is drawn smaller until it
    // fits its place (down to 55 %). One line (single, or a button's centred text without a line break): the width; else
    // the height of the wrapped lines. English is never resized. Cached per text and place (the window repaints often).
    static readonly Dictionary<string, float> fitCache = new Dictionary<string, float>();
    static float FitScale(string s, FontFamily fam, float size, RectangleF r, bool single, bool vcenter) {
        if (r.Width <= 0 || size <= 0) return 1f;
        string key = fam.Name + "|" + size.ToString("0.##") + "|" + r.Width.ToString("0") + "|" + r.Height.ToString("0") + "|" + (single ? 1 : 0) + (vcenter ? 1 : 0) + "|" + s;
        float k;
        lock (fitCache) if (fitCache.TryGetValue(key, out k)) return k;
        k = 1f;
        bool oneLine = single || (vcenter && s.IndexOf('\n') < 0);
        if (oneLine) {
            float w = Measure(s, fam, size, 100000f, true).Width;
            if (w > r.Width) k = Math.Max(0.55f, r.Width / w * 0.97f);
            // a button text that would get very small: two lines at a larger size, if they fit the height
            if (!single && k < 0.75f) {
                float k2 = 1f;
                while (k2 > 0.55f && Measure(s, fam, size * k2, r.Width, false).Height > r.Height) k2 -= 0.05f;
                if (k2 > k && Measure(s, fam, size * k2, r.Width, false).Height <= r.Height) k = k2;
            }
        } else if (r.Height > 0 && r.Height < 5000) {
            while (k > 0.55f && Measure(s, fam, size * k, r.Width, false).Height > r.Height) k -= 0.05f;
        }
        lock (fitCache) { if (fitCache.Count > 2000) fitCache.Clear(); fitCache[key] = k; }
        return k;
    }
    // how much of its place a text needs at this size (1 = exactly its place; over 1 = it does not fit unshrunk): the
    // width for one line, the height of the wrapped lines otherwise. The Mods page logs it (gui_test: "texts fit")
    public static float Need(string s, FontFamily fam, float size, RectangleF r, bool single) {
        if (string.IsNullOrEmpty(s) || r.Width <= 0 || r.Height <= 0) return 0f;
        return single ? Measure(s, fam, size, 100000f, true).Width / r.Width : Measure(s, fam, size, r.Width, false).Height / r.Height;
    }
    static SizeF Measure(string s, FontFamily fam, float size, float width, bool noWrap) {
        using (var fmt = new StringFormat(StringFormat.GenericTypographic))
        using (var path = new GraphicsPath()) {
            if (noWrap) fmt.FormatFlags |= StringFormatFlags.NoWrap;
            path.AddString(s, fam, 0, size, new RectangleF(0, 0, width, 100000f), fmt);
            var b = path.GetBounds();
            return b.Height <= 0 ? SizeF.Empty : new SizeF(b.Right, b.Bottom);
        }
    }

    // "EXPANDED" in the game's Grobold font with the Stonehearth logo's palette (as tools\make_expanded_logo.ps1 draws it),
    // drawn live from the player's own font: no shipped art
    public static void ExpandedWord(Graphics g, FontFamily fam, RectangleF box) {
        using (var path = new GraphicsPath()) {
            path.AddString("EXPANDED", fam, 0, 64, new PointF(0, 0), StringFormat.GenericTypographic);
            var b = path.GetBounds(); float s = Math.Min(box.Width / b.Width, box.Height / b.Height);
            using (var m = new Matrix()) { m.Translate(box.X + (box.Width - b.Width * s) / 2, box.Y + (box.Height - b.Height * s) / 2); m.Scale(s, s); m.Translate(-b.X, -b.Y); path.Transform(m); }
            var nb = path.GetBounds();
            var sm = g.SmoothingMode; g.SmoothingMode = SmoothingMode.AntiAlias;
            using (var shadow = (GraphicsPath)path.Clone()) {
                using (var m = new Matrix()) { m.Translate(0, 3 * s); shadow.Transform(m); }
                using (var p0 = new Pen(Color.FromArgb(120, 0, 0, 0), 12 * s) { LineJoin = LineJoin.Round }) g.DrawPath(p0, shadow);
            }
            using (var p1 = new Pen(Color.FromArgb(255, 0x1E, 0x06, 0x02), 11 * s) { LineJoin = LineJoin.Round }) g.DrawPath(p1, path);
            using (var p2 = new Pen(Color.FromArgb(255, 0x8A, 0x2A, 0x05), 5 * s) { LineJoin = LineJoin.Round }) g.DrawPath(p2, path);
            using (var lg = new LinearGradientBrush(new RectangleF(nb.X, nb.Y - 1, nb.Width, nb.Height + 2), Color.White, Color.White, LinearGradientMode.Vertical)) {
                lg.InterpolationColors = new ColorBlend(5) {
                    Colors = new[] { Color.FromArgb(0xE8, 0x7A, 0x1E), Color.FromArgb(0xFF, 0xD8, 0x3A), Color.FromArgb(0xFF, 0xF0, 0x46), Color.FromArgb(0xF3, 0x9C, 0x20), Color.FromArgb(0xD8, 0x48, 0x08) },
                    Positions = new[] { 0f, 0.28f, 0.45f, 0.7f, 1f } };
                g.FillPath(lg, path);
            }
            g.SmoothingMode = sm;
        }
    }

    // The title logo the game shows (UI chat, main bd05039; tools\make_expanded_banner_logo.ps1 - keep the three in step):
    // the base game's unused stonehearth_logo_beta.png (707x198), "BETA" erased from the dark plate (rows 129-176,
    // x 290-450; plate colour per row from the clean column x 200; the H's warm foot kept), "EXPANDED" drawn in Grobold,
    // cap height 38 from row 130, centred on x 356.5, white down to 52 %, #97ffdc from 68 %, a 3 px steel-blue drop.
    // Built from the player's own file; null when the file is not the expected one (the caller falls back).
    public static Bitmap BannerLogo(Bitmap src, FontFamily fam, string text = "EXPANDED") {
        if (src.Width != 707 || src.Height != 198) return null;
        var logo = new Bitmap(src.Width, src.Height, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(logo)) g.DrawImage(src, 0, 0, src.Width, src.Height);
        for (int y = 129; y <= 176; y++) {
            var plate = src.GetPixel(200, y);
            for (int x = 290; x <= 450; x++) { var c = src.GetPixel(x, y); if (!(c.R > c.B + 10)) logo.SetPixel(x, y, plate); }
        }
        using (var path = new GraphicsPath()) {
            path.AddString(text, fam, 0, 100, new PointF(0, 0), StringFormat.GenericTypographic);
            var b = path.GetBounds();
            float capTop = 130, capH = 38, centre = 356.5f, k = capH / b.Height;
            using (var m = new Matrix()) { m.Translate(centre - b.Width * k / 2, capTop); m.Scale(k, k); m.Translate(-b.X, -b.Y); path.Transform(m); }
            var wb = path.GetBounds();
            using (var g = Graphics.FromImage(logo)) {
                g.SmoothingMode = SmoothingMode.AntiAlias; g.PixelOffsetMode = PixelOffsetMode.HighQuality; g.CompositingQuality = CompositingQuality.HighQuality;
                foreach (var (dy, col) in new[] { (4f, "#4a5f7e"), (3f, "#556d91") }) {   // the drop: last row, then the rest
                    using (var q = (GraphicsPath)path.Clone()) using (var t = new Matrix()) using (var br = new SolidBrush(ColorTranslator.FromHtml(col))) {
                        t.Translate(0, dy); q.Transform(t); g.FillPath(br, q);
                    }
                }
                var bottom = ColorTranslator.FromHtml("#97ffdc");
                using (var lg = new LinearGradientBrush(new RectangleF(wb.X, wb.Y, Math.Max(1, wb.Width), wb.Height), Color.White, Color.White, LinearGradientMode.Vertical)) {
                    lg.InterpolationColors = new ColorBlend(4) { Colors = new[] { Color.White, Color.White, bottom, bottom }, Positions = new[] { 0f, 0.52f, 0.68f, 1f } };
                    g.FillPath(lg, path);
                }
            }
        }
        return logo;
    }

    // the window's frame from GameAssets.FrameAtlas: corners at their size, edges stretched, the notch once, no centre.
    // scale = device pixels per source pixel. Piece edges are whole pixels (no seams); smooth scaling, clamped at the
    // pieces' borders (TileFlipXY: no bleeding from the neighbouring piece)
    public static void WindowFrame(Graphics g, Image atlas, RectangleF r, float scale) {
        int T = GameAssets.FrameTop, R = GameAssets.FrameRight, B = GameAssets.FrameBottom, L = GameAssets.FrameLeft, E = GameAssets.FrameEdge;
        int x0 = (int)Math.Round(r.X), x3 = (int)Math.Round(r.Right), y0 = (int)Math.Round(r.Y), y3 = (int)Math.Round(r.Bottom);
        int x1 = x0 + (int)Math.Round(L * scale), x2 = x3 - (int)Math.Round(R * scale), y1 = y0 + (int)Math.Round(T * scale), y2 = y3 - (int)Math.Round(B * scale);
        var im = g.InterpolationMode; var po = g.PixelOffsetMode;
        g.InterpolationMode = InterpolationMode.HighQualityBicubic; g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        using (var ia = new System.Drawing.Imaging.ImageAttributes()) {
            ia.SetWrapMode(WrapMode.TileFlipXY);
            Action<int, int, int, int, int, int, int, int> blit = (dx0, dy0, dx1, dy1, sx, sy, sw, sh) => {
                if (dx1 > dx0 && dy1 > dy0) g.DrawImage(atlas, new Rectangle(dx0, dy0, dx1 - dx0, dy1 - dy0), sx, sy, sw, sh, GraphicsUnit.Pixel, ia);
            };
            blit(x0, y0, x1, y1, 0, 0, L, T);          blit(x1, y0, x2, y1, L, 0, E, T);          blit(x2, y0, x3, y1, L + E, 0, R, T);
            blit(x0, y1, x1, y2, 0, T, L, E);                                                      blit(x2, y1, x3, y2, L + E, T, R, E);
            blit(x0, y2, x1, y3, 0, T + E, L, B);      blit(x1, y2, x2, y3, L, T + E, E, B);      blit(x2, y2, x3, y3, L + E, T + E, R, B);
            int nw = (int)Math.Round(GameAssets.FrameNotchW * scale), nx = x0 + (int)Math.Round((x3 - x0) * GameAssets.FrameNotchAt) - nw / 2;
            if (nx > x1 && nx + nw < x2) blit(nx, y2, nx + nw, y3, L + E + R, T + E, GameAssets.FrameNotchW, B);
        }
        g.InterpolationMode = im; g.PixelOffsetMode = po;
    }

    // image scaled to cover r (centred crop)
    public static void Cover(Graphics g, Image img, RectangleF r, float focusY = 0.5f) {
        float s = Math.Max(r.Width / img.Width, r.Height / img.Height);
        float w = r.Width / s, h = r.Height / s;
        var src = new RectangleF((img.Width - w) / 2, (img.Height - h) * focusY, w, h);
        var im = g.InterpolationMode; g.InterpolationMode = InterpolationMode.HighQualityBicubic;
        g.DrawImage(img, r, src, GraphicsUnit.Pixel);
        g.InterpolationMode = im;
    }
}

}

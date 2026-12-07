// GenFont.cs - "gen:bubble_font" (patches\smod_add.txt): the font of the hearthling name labels (names hotkey, Public
// release 1.0 item 7; user 2026-12-04: "a modified version of the conversation bubble ... the font is Stonehearth text").
// Stonehearth's own UI font (Grobold, stonehearth/ui/root/css/fonts/grobold/GROBOLD.ttf) drawn into the game's thought /
// conversation bubble (stonehearth/data/horde/materials/thoughts/thought_empty_512.png) as an engine font: a Horde3D
// FontResource file (xml, read line by line by the engine) and its atlas (png). Every letter cell carries the middle of
// the bubble behind the letter, so a label "<left cap><name><right cap>" tiles into ONE bubble that fits the name:
//   code 2  left end of the bubble          code 3  right end of the bubble
//   code 4  the tail (the bubble's two dots): no advance, centred on the pen, hanging below the label's origin
// The engine lays glyphs out at (pen + offset) with rect-sized quads, 1/32 world unit per pixel, starting at minus half
// the total advance (stonehearthd.dll HudTextNode, decompile notes in docs\name_bubbles.md); top = height - offset y.
// Letter cells: rect width = advance, offset 0 0, rect height = the bubble height, so cells join without gaps. Each cell
// has PAD pixels of its own edge copied around it (bilinear / mipmap sampling never reaches a neighbour).
// Made at bake / install time from the player's own stock archive like every gen: entry (no Radiant pixel and no font
// file in our package). Deterministic: own TrueType reader (glyf outlines, cmap 4) and exact-area rasterizer, own png
// writer (SmodGen.EncodePng) - no Windows font rendering, so the bytes are the same on every PC.
// C# 5 (tools\smod_lib.ps1 compiles it with PowerShell's Add-Type).
using System;
using System.Collections.Generic;
using System.Text;

namespace ShExp {

public static class GenFont {
    // ---- layout (atlas pixels; the label material draws them at half size: shexp_name_bubble.shader) -------------------
    public const int AtlasW = 1024, AtlasH = 512, PAD = 4;
    const int SrcBodyTop = 0, SrcBodyH = 351;                  // thought_empty_512.png: the bubble body rows (border 37 px)
    const int SrcLeftX = 35, SrcRightX = 379, SrcCapW = 60;    // left / right end crops (border + corner chamfer)
    const int SrcMidX = 200, SrcMidW = 112;                    // a plain stretch of the body (top + bottom border, fill)
    const int SrcTailX = 264, SrcTailY = 365, SrcTailW = 130, SrcTailH = 147;   // the two dots below the body
    const double K = 8.0 / 37.0;                               // source -> atlas scale: the border becomes 8 px
    public const int H = 76;                                   // round(351 * K): bubble height = font height
    const int CapW = 13;                                       // round(60 K)
    const int TailW = 42, TailH = 48, TailGap = 4;             // the dots 1.5x: round(130 K 1.5), round(147 K 1.5); gap below
    const int TailDotX = 85;                                   // the big dot's centre in the tail crop: centred on the pen
    public const double EmPx = 44.0;                           // Grobold size in atlas pixels
    static readonly byte[] TextRgb = { 60, 58, 80 };           // dark slate on the light bubble (our colour)
    public const int FirstCode = 32, LastCode = 126;

    public static byte[] Make(string part, byte[] ttf, byte[] bubblePng) {
        var a = Build(ttf, bubblePng);
        if (part == "xml") return a.Xml;
        if (part == "png") return SmodGen.EncodePng(a.Rgba, AtlasW, AtlasH);
        throw new Exception("gen:bubble_font: part must be xml or png, not \"" + part + "\"");
    }

    public sealed class Glyph { public int Code, Advance, OffX, OffY, X, Y, W, Hh; }
    public sealed class Atlas { public byte[] Rgba; public byte[] Xml; public List<Glyph> Glyphs = new List<Glyph>(); }

    public static Atlas Build(byte[] ttf, byte[] bubblePng) {
        int bw, bh; byte[] bub = SmodGen.DecodePng(bubblePng, out bw, out bh);
        if (bw != 512 || bh != 512) throw new Exception("gen:bubble_font: the bubble image is " + bw + "x" + bh + ", expected 512x512");
        var font = new Ttf(ttf);
        byte[] left = Scale(Crop(bub, bw, SrcLeftX, SrcBodyTop, SrcCapW, SrcBodyH), SrcCapW, SrcBodyH, CapW, H);
        byte[] right = Scale(Crop(bub, bw, SrcRightX, SrcBodyTop, SrcCapW, SrcBodyH), SrcCapW, SrcBodyH, CapW, H);
        byte[] mid = Scale(Crop(bub, bw, SrcMidX, SrcBodyTop, SrcMidW, SrcBodyH), SrcMidW, SrcBodyH, 1, H);   // one column
        byte[] tail = Scale(Crop(bub, bw, SrcTailX, SrcTailY, SrcTailW, SrcTailH), SrcTailW, SrcTailH, TailW, TailH);

        double s = EmPx / font.UnitsPerEm;
        int capH = font.CapHeight();
        // baseline: the middle between the cap top and the baseline sits on the bubble's middle row
        double baseline = H / 2.0 + capH * s / 2.0;

        var at = new Atlas(); at.Rgba = new byte[AtlasW * AtlasH * 4];
        int cx = 0, cy = 0, rowH = 0;
        Func<int, int, int[]> place = (w, h) => {
            int cw = Up4(w + 2 * PAD), ch = Up4(h + 2 * PAD);
            if (cx + cw > AtlasW) { cx = 0; cy += rowH; rowH = 0; }
            if (cy + ch > AtlasH) throw new Exception("gen:bubble_font: the atlas is full");
            int[] r = { cx + PAD, cy + PAD }; cx += cw; rowH = Math.Max(rowH, ch); return r;
        };
        // the bubble ends and the tail
        foreach (int code in new[] { 2, 3, 4 }) {
            byte[] img = code == 2 ? left : code == 3 ? right : tail;
            int w = code == 4 ? TailW : CapW, h = code == 4 ? TailH : H;
            int[] p = place(w, h);
            Blit(at.Rgba, img, w, h, p[0], p[1]);
            var g = new Glyph(); g.Code = code; g.X = p[0]; g.Y = p[1]; g.W = w; g.Hh = h;
            g.Advance = code == 4 ? 0 : w; g.OffY = code == 4 ? H + TailGap : 0;
            g.OffX = code == 4 ? -(int)Math.Round((double)TailDotX * TailW / SrcTailW, MidpointRounding.AwayFromZero) : 0;
            at.Glyphs.Add(g);
        }
        // the letters: bubble middle + the glyph
        for (int code = FirstCode; code <= LastCode; code++) {
            if (code == '"') continue;                          // the engine's reader cannot take it (names map it to ')
            int gi = font.GlyphIndex(code);
            int adv = Math.Max(1, (int)Math.Round(font.Advance(gi) * s, MidpointRounding.AwayFromZero));
            int[] p = place(adv, H);
            var cell = new byte[adv * H * 4];
            for (int y = 0; y < H; y++) for (int x = 0; x < adv; x++) Array.Copy(mid, y * 4, cell, (y * adv + x) * 4, 4);
            if (gi != 0 || code != ' ') {
                double[] cov = Raster(font.Outline(gi), s, 0.0, baseline, adv, H);
                for (int i = 0; i < adv * H; i++) {
                    double c = cov[i]; if (c <= 0) continue;
                    int o = i * 4; double ba = cell[o + 3] / 255.0, oa = c + ba * (1 - c);
                    for (int k = 0; k < 3; k++) {
                        double v = (TextRgb[k] * c + cell[o + k] * ba * (1 - c)) / oa;
                        cell[o + k] = (byte)Math.Min(255, (int)Math.Round(v, MidpointRounding.AwayFromZero));
                    }
                    cell[o + 3] = (byte)Math.Min(255, (int)Math.Round(oa * 255.0, MidpointRounding.AwayFromZero));
                }
            }
            Blit(at.Rgba, cell, adv, H, p[0], p[1]);
            var g = new Glyph(); g.Code = code; g.X = p[0]; g.Y = p[1]; g.W = adv; g.Hh = H; g.Advance = adv;
            at.Glyphs.Add(g);
        }
        // xml: the engine's line format (Horde3D FontResource): "<Font texWidth=.. texHeight=.. size=.. family=.. height=.."
        // and " <Char width=.. offset=\"x y\" rect=\"x y w h\" code=\"c\"" (one space; entities &apos; &amp; &lt; &gt;)
        var sb = new StringBuilder();
        sb.Append("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n");
        sb.Append("<Font texWidth=\"" + AtlasW + "\" texHeight=\"" + AtlasH + "\" size=\"" + (int)EmPx + "\" family=\"Grobold bubble\" height=\"" + H + "\" style=\"Regular\">\n");
        foreach (var g in at.Glyphs) {
            string c = g.Code == '&' ? "&amp;" : g.Code == '<' ? "&lt;" : g.Code == '>' ? "&gt;" : ((char)g.Code).ToString();
            sb.Append(" <Char width=\"" + g.Advance + "\" offset=\"" + g.OffX + " " + g.OffY + "\" rect=\"" + g.X + " " + g.Y + " " + g.W + " " + g.Hh + "\" code=\"" + c + "\"/>\n");
        }
        sb.Append("</Font>\n");
        at.Xml = Encoding.ASCII.GetBytes(sb.ToString());
        return at;
    }

    static int Up4(int v) { return (v + 3) & ~3; }

    static byte[] Crop(byte[] src, int sw, int x0, int y0, int w, int h) {
        var d = new byte[w * h * 4];
        for (int y = 0; y < h; y++) Array.Copy(src, ((y0 + y) * sw + x0) * 4, d, y * w * 4, w * 4);
        return d;
    }
    static byte[] Scale(byte[] src, int sw, int sh, int tw, int th) { return SmodGen.Fit(src, sw, sh, tw, th, 0, 0, tw, th); }

    // copy w x h into the atlas at (x, y) and repeat its edge PAD pixels outwards
    static void Blit(byte[] atlas, byte[] img, int w, int h, int x, int y) {
        for (int yy = -PAD; yy < h + PAD; yy++) for (int xx = -PAD; xx < w + PAD; xx++) {
            int sx = Math.Min(w - 1, Math.Max(0, xx)), sy = Math.Min(h - 1, Math.Max(0, yy));
            Array.Copy(img, (sy * w + sx) * 4, atlas, ((y + yy) * AtlasW + (x + xx)) * 4, 4);
        }
    }

    // ---- exact-area rasterizer (signed area accumulation; coverage = min(1, |sum|)) ------------------------------------
    // outline: contours of points in font units (y up); pixel = (penX + x s, baseline - y s)
    public static double[] Raster(List<List<double[]>> outline, double s, double penX, double baseline, int w, int h) {
        int margin = 64, aw = w + 2 * margin + 2;
        var acc = new double[aw * h + 2];
        foreach (var contour in outline) {
            int n = contour.Count;
            for (int i = 0; i < n; i++) {
                double[] p0 = contour[i], p1 = contour[(i + 1) % n];
                Line(acc, aw, h, margin + penX + p0[0] * s, baseline - p0[1] * s, margin + penX + p1[0] * s, baseline - p1[1] * s);
            }
        }
        var cov = new double[w * h];
        for (int y = 0; y < h; y++) {
            double sum = 0;
            for (int x = 0; x < aw; x++) {
                sum += acc[y * aw + x];
                int ox = x - margin;
                if (ox >= 0 && ox < w) cov[y * w + ox] = Math.Min(1.0, Math.Abs(sum));
            }
        }
        return cov;
    }

    static void Line(double[] a, int w, int h, double x0, double y0, double x1, double y1) {
        if (Math.Abs(y0 - y1) <= 1e-12) return;
        double dir = 1.0;
        if (y0 > y1) { dir = -1.0; double t = x0; x0 = x1; x1 = t; t = y0; y0 = y1; y1 = t; }
        double dxdy = (x1 - x0) / (y1 - y0), x = x0;
        if (y0 < 0) x -= y0 * dxdy;
        int ystart = Math.Max(0, (int)Math.Floor(y0)), yend = Math.Min(h, (int)Math.Ceiling(y1));
        for (int y = ystart; y < yend; y++) {
            int ls = y * w;
            double dy = Math.Min(y + 1.0, y1) - Math.Max((double)y, y0);
            double xnext = x + dxdy * dy, d = dy * dir;
            double xa = Math.Min(x, xnext), xb = Math.Max(x, xnext);
            double xaf = Math.Floor(xa); int xai = (int)xaf;
            double xbc = Math.Ceiling(xb); int xbi = (int)xbc;
            if (xai < 0 || xbi + 1 >= w) throw new Exception("gen:bubble_font: a glyph reaches past the raster margin");
            if (xbi <= xai + 1) {
                double xmf = 0.5 * (x + xnext) - xaf;
                a[ls + xai] += d - d * xmf;
                a[ls + xai + 1] += d * xmf;
            } else {
                double sInv = 1.0 / (xb - xa), x0f = xa - xaf;
                double a0 = 0.5 * sInv * (1.0 - x0f) * (1.0 - x0f);
                double x1f = xb - xbc + 1.0, am = 0.5 * sInv * x1f * x1f;
                a[ls + xai] += d * a0;
                if (xbi == xai + 2) {
                    a[ls + xai + 1] += d * (1.0 - a0 - am);
                } else {
                    double a1 = sInv * (1.5 - x0f);
                    a[ls + xai + 1] += d * (a1 - a0);
                    for (int xi = xai + 2; xi < xbi - 1; xi++) a[ls + xi] += d * sInv;
                    double a2 = a1 + (xbi - xai - 3) * sInv;
                    a[ls + xbi - 1] += d * (1.0 - a2 - am);
                }
                a[ls + xbi] += d * am;
            }
            x = xnext;
        }
    }

    // ---- TrueType reader: head, hhea, hmtx, maxp, cmap (format 4), loca, glyf (simple + composite) ----------------------
    public sealed class Ttf {
        readonly byte[] d; readonly Dictionary<string, int> tab = new Dictionary<string, int>();
        public readonly int UnitsPerEm, NumGlyphs; readonly int locFmt, numHM, cmap4;
        public Ttf(byte[] data) {
            d = data;
            if (U32(0) != 0x00010000) throw new Exception("gen:bubble_font: not a TrueType (glyf) font");
            int n = U16(4);
            for (int i = 0; i < n; i++) { int r = 12 + 16 * i; tab[Encoding.ASCII.GetString(d, r, 4)] = (int)U32(r + 8); }
            foreach (string t in new[] { "head", "hhea", "hmtx", "maxp", "cmap", "loca", "glyf" })
                if (!tab.ContainsKey(t)) throw new Exception("gen:bubble_font: the font has no " + t + " table");
            UnitsPerEm = U16(tab["head"] + 18); locFmt = S16(tab["head"] + 50);
            numHM = U16(tab["hhea"] + 34); NumGlyphs = U16(tab["maxp"] + 4);
            int c = tab["cmap"], nsub = U16(c + 2); cmap4 = -1;
            for (int i = 0; i < nsub; i++) {
                int pid = U16(c + 4 + 8 * i), eid = U16(c + 6 + 8 * i), off = c + (int)U32(c + 8 + 8 * i);
                if (U16(off) == 4 && (pid == 3 && (eid == 1 || eid == 0) || pid == 0)) { cmap4 = off; if (pid == 3 && eid == 1) break; }
            }
            if (cmap4 < 0) throw new Exception("gen:bubble_font: the font has no cmap format 4");
        }
        int U16(int o) { return (d[o] << 8) | d[o + 1]; }
        int S16(int o) { return (short)((d[o] << 8) | d[o + 1]); }
        uint U32(int o) { return ((uint)d[o] << 24) | ((uint)d[o + 1] << 16) | ((uint)d[o + 2] << 8) | d[o + 3]; }

        public int GlyphIndex(int code) {
            int segX2 = U16(cmap4 + 6), ends = cmap4 + 14, starts = ends + segX2 + 2, deltas = starts + segX2, ranges = deltas + segX2;
            for (int i = 0; i < segX2 / 2; i++) {
                int end = U16(ends + 2 * i); if (code > end) continue;
                int start = U16(starts + 2 * i); if (code < start) return 0;
                int delta = S16(deltas + 2 * i), ro = U16(ranges + 2 * i);
                if (ro == 0) return (code + delta) & 0xFFFF;
                int gi = U16(ranges + 2 * i + ro + 2 * (code - start));
                return gi == 0 ? 0 : (gi + delta) & 0xFFFF;
            }
            return 0;
        }
        public int Advance(int g) { return U16(tab["hmtx"] + 4 * Math.Min(g, numHM - 1)); }
        int GlyphOffset(int g, out int len) {
            int l = tab["loca"]; int a, b;
            if (locFmt == 0) { a = U16(l + 2 * g) * 2; b = U16(l + 2 * g + 2) * 2; } else { a = (int)U32(l + 4 * g); b = (int)U32(l + 4 * g + 4); }
            len = b - a; return tab["glyf"] + a;
        }
        // cap height: the top of 'H'
        public int CapHeight() {
            int len; int o = GlyphOffset(GlyphIndex('H'), out len);
            if (len == 0) throw new Exception("gen:bubble_font: the font has no 'H'");
            return S16(o + 8);
        }

        // contours flattened to points (font units, y up); quadratic curves split by their size
        public List<List<double[]>> Outline(int g) { var r = new List<List<double[]>>(); AddGlyph(g, 1, 0, 0, 1, 0, 0, r, 0); return r; }

        void AddGlyph(int g, double a, double b, double c, double dd, double dx, double dy, List<List<double[]>> outl, int depth) {
            if (depth > 8) throw new Exception("gen:bubble_font: composite glyphs nest too deep");
            int len; int o = GlyphOffset(g, out len);
            if (len == 0) return;
            int nc = S16(o);
            if (nc >= 0) {
                var ends = new int[nc]; for (int i = 0; i < nc; i++) ends[i] = U16(o + 10 + 2 * i);
                int np = nc == 0 ? 0 : ends[nc - 1] + 1, p = o + 10 + 2 * nc; p += 2 + U16(p);
                var fl = new byte[np];
                for (int i = 0; i < np; ) { byte f = d[p++]; fl[i++] = f; if ((f & 8) != 0) { int rep = d[p++]; while (rep-- > 0 && i < np) fl[i++] = f; } }
                var xs = new int[np]; var ys = new int[np]; int v = 0;
                for (int i = 0; i < np; i++) {
                    if ((fl[i] & 2) != 0) { int dv = d[p++]; v += (fl[i] & 16) != 0 ? dv : -dv; } else if ((fl[i] & 16) == 0) { v += S16(p); p += 2; }
                    xs[i] = v;
                }
                v = 0;
                for (int i = 0; i < np; i++) {
                    if ((fl[i] & 4) != 0) { int dv = d[p++]; v += (fl[i] & 32) != 0 ? dv : -dv; } else if ((fl[i] & 32) == 0) { v += S16(p); p += 2; }
                    ys[i] = v;
                }
                int st = 0;
                for (int ci = 0; ci < nc; ci++) {
                    int en = ends[ci], cnt = en - st + 1;
                    if (cnt >= 2) {
                        var pts = new List<double[]>();
                        for (int i = st; i <= en; i++) pts.Add(new double[] { a * xs[i] + c * ys[i] + dx, b * xs[i] + dd * ys[i] + dy, (fl[i] & 1) });
                        outl.Add(Flatten(pts));
                    }
                    st = en + 1;
                }
            } else {
                int p = o + 10; int flags;
                do {
                    flags = U16(p); int gi = U16(p + 2); p += 4;
                    double e, f;
                    if ((flags & 1) != 0) { e = S16(p); f = S16(p + 2); p += 4; } else { e = (sbyte)d[p]; f = (sbyte)d[p + 1]; p += 2; }
                    if ((flags & 2) == 0) throw new Exception("gen:bubble_font: point-matched composite glyphs are not supported");
                    double na = 1, nb = 0, nc2 = 0, nd = 1;
                    if ((flags & 8) != 0) { na = nd = S16(p) / 16384.0; p += 2; }
                    else if ((flags & 0x40) != 0) { na = S16(p) / 16384.0; nd = S16(p + 2) / 16384.0; p += 4; }
                    else if ((flags & 0x80) != 0) { na = S16(p) / 16384.0; nb = S16(p + 2) / 16384.0; nc2 = S16(p + 4) / 16384.0; nd = S16(p + 6) / 16384.0; p += 8; }
                    // child transform, then ours
                    AddGlyph(gi, a * na + c * nb, b * na + dd * nb, a * nc2 + c * nd, b * nc2 + dd * nd, a * e + c * f + dx, b * e + dd * f + dy, outl, depth + 1);
                } while ((flags & 0x20) != 0);
            }
        }

        // on/off-curve points (x, y, on) of one contour -> polyline (quadratics split into straight pieces)
        static List<double[]> Flatten(List<double[]> pts) {
            int n = pts.Count, s0 = -1;
            for (int i = 0; i < n; i++) if (pts[i][2] != 0) { s0 = i; break; }
            var seq = new List<double[]>();
            if (s0 < 0) {   // no on-curve point: start at the middle of the first two
                seq.Add(new double[] { (pts[0][0] + pts[1][0]) / 2, (pts[0][1] + pts[1][1]) / 2, 1 });
                for (int i = 1; i <= n; i++) seq.Add(pts[i % n]);
            } else {
                for (int i = 0; i <= n; i++) seq.Add(pts[(s0 + i) % n]);
            }
            var r = new List<double[]>(); double[] cur = seq[0]; r.Add(new[] { cur[0], cur[1] });
            for (int i = 1; i < seq.Count; i++) {
                double[] q = seq[i];
                if (q[2] != 0) { r.Add(new[] { q[0], q[1] }); cur = q; continue; }
                double[] nx = seq[i + 1 < seq.Count ? i + 1 : 0], end;
                if (nx[2] != 0) { end = nx; i++; } else end = new double[] { (q[0] + nx[0]) / 2, (q[1] + nx[1]) / 2, 1 };
                double len = Math.Abs(q[0] - cur[0]) + Math.Abs(q[1] - cur[1]) + Math.Abs(end[0] - q[0]) + Math.Abs(end[1] - q[1]);
                int steps = Math.Max(2, Math.Min(24, (int)Math.Ceiling(len / 40.0)));
                for (int k = 1; k <= steps; k++) {
                    double t = (double)k / steps, u = 1 - t;
                    r.Add(new[] { u * u * cur[0] + 2 * u * t * q[0] + t * t * end[0], u * u * cur[1] + 2 * u * t * q[1] + t * t * end[1] });
                }
                cur = end;
            }
            if (r.Count > 1 && r[r.Count - 1][0] == r[0][0] && r[r.Count - 1][1] == r[0][1]) r.RemoveAt(r.Count - 1);
            return r;
        }
    }
}
}

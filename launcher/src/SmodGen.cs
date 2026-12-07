// SmodGen.cs - generated smod entries (patches\smod_add.txt sources "gen:<kind> ..."): made at bake / install time from
// the player's own stock archive, so no Radiant file or pixel is in our package (distribution rule; docs\world_markers.md).
// Deterministic: the same stock archive gives byte-identical output on any PC (no Windows imaging, no compressor).
//   gen:copy <entry>                          a byte copy of that entry (e.g. add_once.state = stock add.state)
//   gen:replace <entry> <old> <new>           that entry with the ASCII text <old> replaced by <new>; <old> must occur
//                                             exactly once (a changed game file is never patched blindly)
//   gen:fit_png <entry> <W>x<H> <x>,<y>,<w>,<h>
//                                             an 8-bit RGBA / RGB, non-interlaced png entry scaled by exact area coverage
//                                             (premultiplied alpha, aspect kept) into the box x,y,w,h (centred, rounded)
//                                             of a transparent-white W x H canvas; written as a png of stored deflate
//                                             blocks (e.g. the hammer marker icon from ui/game/widgets/red_alert/...)
//   gen:bubble_font <ttf entry> <bubble png entry> <xml|png>
//                                             the name-label font (GenFont.cs): Grobold drawn into the conversation bubble,
//                                             as the engine's font file (xml) or its atlas (png)
// <entry> is a path inside the same mod's archive (e.g. stonehearth/data/...). Arguments are separated by spaces / tabs;
// an argument that holds spaces is written JSON-style in double quotes ("a b", with \" and \\ as the only escapes).
// Used by the launcher (payload SmodAdd.Gen, Manager) and by tools\smod_patch.ps1 (Add-Type of this file), so both make
// the same bytes. API (agreed with the launcher): SmodGen.Make(string spec, Func<string, byte[]> readEntry), pure bytes.
using System;
using System.IO;
using System.IO.Compression;
using System.Text;

namespace ShExp {

public static class SmodGen {
    // spec = the text after "gen:"; readEntry(entry) returns that entry of the stock archive
    public static byte[] Make(string spec, Func<string, byte[]> readEntry) {
        var t = Tokens(spec);
        if (t.Length == 0) throw new Exception("gen: empty spec");
        switch (t[0]) {
            case "copy":
                if (t.Length != 2) throw new Exception("gen:copy takes <entry>: " + spec);
                return readEntry(t[1]);
            case "replace": {
                if (t.Length != 4) throw new Exception("gen:replace takes <entry> <old> <new>: " + spec);
                byte[] src = readEntry(t[1]), from = Encoding.ASCII.GetBytes(t[2]), to = Encoding.ASCII.GetBytes(t[3]);
                int at = -1, n = 0;
                for (int i = 0; i <= src.Length - from.Length; i++) {
                    int j = 0; while (j < from.Length && src[i + j] == from[j]) j++;
                    if (j == from.Length) { if (n++ == 0) at = i; }
                }
                if (n != 1) throw new Exception("gen:replace: " + t[1] + " contains \"" + t[2] + "\" " + n + " times (expected exactly 1)");
                var ms = new MemoryStream();
                ms.Write(src, 0, at); ms.Write(to, 0, to.Length); ms.Write(src, at + from.Length, src.Length - at - from.Length);
                return ms.ToArray();
            }
            case "fit_png": {
                if (t.Length != 4) throw new Exception("gen:fit_png takes <entry> <W>x<H> <x>,<y>,<w>,<h>: " + spec);
                var wh = t[2].Split('x'); var box = t[3].Split(',');
                if (wh.Length != 2 || box.Length != 4) throw new Exception("gen:fit_png: bad size or box: " + spec);
                int W = int.Parse(wh[0]), H = int.Parse(wh[1]), bx = int.Parse(box[0]), by = int.Parse(box[1]), bw = int.Parse(box[2]), bh = int.Parse(box[3]);
                int sw, sh; byte[] src = DecodePng(readEntry(t[1]), out sw, out sh);
                double scale = Math.Min((double)bw / sw, (double)bh / sh);
                int tw = (int)Math.Round(sw * scale, MidpointRounding.AwayFromZero), th = (int)Math.Round(sh * scale, MidpointRounding.AwayFromZero);
                int x0 = bx + (int)Math.Floor((bw - tw) / 2.0), y0 = by + (int)Math.Floor((bh - th) / 2.0);
                if (tw < 1 || th < 1 || x0 < 0 || y0 < 0 || x0 + tw > W || y0 + th > H) throw new Exception("gen:fit_png: box outside the canvas: " + spec);
                return EncodePng(Fit(src, sw, sh, W, H, x0, y0, tw, th), W, H);
            }
            case "bubble_font":
                if (t.Length != 4) throw new Exception("gen:bubble_font takes <ttf entry> <bubble png entry> <xml|png>: " + spec);
                return GenFont.Make(t[3], readEntry(t[1]), readEntry(t[2]));
            default: throw new Exception("gen: unknown kind \"" + t[0] + "\"");
        }
    }

    // spec arguments: split on spaces / tabs; "..." keeps spaces (escapes \" and \\ only); an unclosed quote throws
    public static string[] Tokens(string spec) {
        var r = new System.Collections.Generic.List<string>(); int i = 0, n = spec.Length;
        while (true) {
            while (i < n && (spec[i] == ' ' || spec[i] == '\t')) i++;
            if (i >= n) break;
            var sb = new StringBuilder();
            if (spec[i] == '"') {
                i++;
                while (true) {
                    if (i >= n) throw new Exception("gen: unclosed quote in: " + spec);
                    char c = spec[i++];
                    if (c == '"') break;
                    if (c == '\\') {
                        if (i >= n || (spec[i] != '"' && spec[i] != '\\')) throw new Exception("gen: only \\\" and \\\\ may be escaped in: " + spec);
                        c = spec[i++];
                    }
                    sb.Append(c);
                }
                if (i < n && spec[i] != ' ' && spec[i] != '\t') throw new Exception("gen: text right after a closing quote in: " + spec);
            } else {
                while (i < n && spec[i] != ' ' && spec[i] != '\t') sb.Append(spec[i++]);
            }
            r.Add(sb.ToString());
        }
        return r.ToArray();
    }

    static int BE32(byte[] b, int o) { return (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]; }
    static uint[] crcTable;
    static uint Crc(byte[] d, int o, int n, uint crc) {
        if (crcTable == null) { var tb = new uint[256]; for (uint i = 0; i < 256; i++) { uint c = i; for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1; tb[i] = c; } crcTable = tb; }
        for (int i = o; i < o + n; i++) crc = crcTable[(crc ^ d[i]) & 0xFF] ^ (crc >> 8);
        return crc;
    }

    // 8-bit RGBA or RGB, not interlaced; returns RGBA. Ancillary chunks (colour profile, ...) are ignored, as the game does.
    public static byte[] DecodePng(byte[] png, out int w, out int h) {
        if (png.Length < 8 || png[0] != 0x89 || png[1] != 0x50 || png[2] != 0x4E || png[3] != 0x47) throw new Exception("not a png");
        int p = 8, depth = 0, ct = 0, il = 0; w = 0; h = 0; var idat = new MemoryStream();
        while (p + 8 <= png.Length) {
            int len = BE32(png, p); string type = Encoding.ASCII.GetString(png, p + 4, 4);
            if (type == "IHDR") { w = BE32(png, p + 8); h = BE32(png, p + 12); depth = png[p + 16]; ct = png[p + 17]; il = png[p + 20]; }
            else if (type == "IDAT") idat.Write(png, p + 8, len);
            else if (type == "IEND") break;
            p += 12 + len;
        }
        if (depth != 8 || (ct != 6 && ct != 2) || il != 0) throw new Exception("unsupported png (depth " + depth + ", colour type " + ct + ", interlace " + il + ")");
        int bpp = ct == 6 ? 4 : 3, stride = w * bpp; byte[] z = idat.ToArray(), raw;
        using (var ms = new MemoryStream(z, 2, z.Length - 2)) using (var ds = new DeflateStream(ms, CompressionMode.Decompress)) using (var o = new MemoryStream()) { ds.CopyTo(o); raw = o.ToArray(); }
        if (raw.Length < h * (stride + 1)) throw new Exception("png data too short");
        byte[] rgba = new byte[w * h * 4], prev = new byte[stride], cur = new byte[stride]; int rp = 0;
        for (int y = 0; y < h; y++) {
            int f = raw[rp++]; Array.Copy(raw, rp, cur, 0, stride); rp += stride;
            for (int i = 0; i < stride; i++) {
                int a = i >= bpp ? cur[i - bpp] : 0, b = prev[i], c = i >= bpp ? prev[i - bpp] : 0, v = cur[i];
                switch (f) {
                    case 0: break;
                    case 1: v += a; break;
                    case 2: v += b; break;
                    case 3: v += (a + b) / 2; break;
                    case 4: { int pp = a + b - c, pa = Math.Abs(pp - a), pb = Math.Abs(pp - b), pc = Math.Abs(pp - c); v += (pa <= pb && pa <= pc) ? a : (pb <= pc ? b : c); } break;
                    default: throw new Exception("bad png filter " + f);
                }
                cur[i] = (byte)v;
            }
            for (int x = 0; x < w; x++) { int d = (y * w + x) * 4, s = x * bpp; rgba[d] = cur[s]; rgba[d + 1] = cur[s + 1]; rgba[d + 2] = cur[s + 2]; rgba[d + 3] = bpp == 4 ? cur[s + 3] : (byte)255; }
            byte[] tmp = prev; prev = cur; cur = tmp;
        }
        return rgba;
    }

    // src (sw x sh RGBA) scaled to tw x th by exact area coverage (premultiplied alpha), placed at (x0, y0) on a
    // transparent-white W x H canvas (the stock icons' empty pixels are transparent white)
    public static byte[] Fit(byte[] src, int sw, int sh, int W, int H, int x0, int y0, int tw, int th) {
        byte[] d = new byte[W * H * 4];
        for (int i = 0; i < W * H; i++) { d[i * 4] = 255; d[i * 4 + 1] = 255; d[i * 4 + 2] = 255; d[i * 4 + 3] = 0; }
        double fx = (double)sw / tw, fy = (double)sh / th;
        for (int ty = 0; ty < th; ty++) for (int tx = 0; tx < tw; tx++) {
            double sx0 = tx * fx, sx1 = (tx + 1) * fx, sy0 = ty * fy, sy1 = (ty + 1) * fy, r = 0, g = 0, b = 0, a = 0, area = 0;
            for (int sy = (int)Math.Floor(sy0); sy < sh && sy < sy1; sy++) {
                double wy = Math.Min(sy1, sy + 1) - Math.Max(sy0, sy); if (wy <= 0) continue;
                for (int sx = (int)Math.Floor(sx0); sx < sw && sx < sx1; sx++) {
                    double wx = Math.Min(sx1, sx + 1) - Math.Max(sx0, sx); if (wx <= 0) continue;
                    int o = (sy * sw + sx) * 4; double wgt = wx * wy, al = src[o + 3] / 255.0;
                    r += src[o] * al * wgt; g += src[o + 1] * al * wgt; b += src[o + 2] * al * wgt; a += al * wgt; area += wgt;
                }
            }
            int di = ((y0 + ty) * W + (x0 + tx)) * 4;
            int A = (int)Math.Round(a / area * 255.0, MidpointRounding.AwayFromZero);
            if (A > 0) {
                d[di] = (byte)Math.Min(255, (int)Math.Round(r / a, MidpointRounding.AwayFromZero));
                d[di + 1] = (byte)Math.Min(255, (int)Math.Round(g / a, MidpointRounding.AwayFromZero));
                d[di + 2] = (byte)Math.Min(255, (int)Math.Round(b / a, MidpointRounding.AwayFromZero));
                d[di + 3] = (byte)Math.Min(255, A);
            }
        }
        return d;
    }

    // RGBA -> png: IHDR, one IDAT of stored (uncompressed) deflate blocks, IEND - no compressor, so the bytes never vary
    public static byte[] EncodePng(byte[] rgba, int w, int h) {
        var raw = new MemoryStream(); for (int y = 0; y < h; y++) { raw.WriteByte(0); raw.Write(rgba, y * w * 4, w * 4); }
        byte[] r = raw.ToArray(); var z = new MemoryStream(); z.WriteByte(0x78); z.WriteByte(0x01);
        int pos = 0;
        do {
            int n = Math.Min(65535, r.Length - pos); bool last = pos + n >= r.Length;
            z.WriteByte((byte)(last ? 1 : 0)); z.WriteByte((byte)n); z.WriteByte((byte)(n >> 8)); z.WriteByte((byte)~n); z.WriteByte((byte)(~n >> 8));
            z.Write(r, pos, n); pos += n;
        } while (pos < r.Length);
        uint s1 = 1, s2 = 0; foreach (byte c in r) { s1 = (s1 + c) % 65521; s2 = (s2 + s1) % 65521; }
        uint adler = (s2 << 16) | s1; z.WriteByte((byte)(adler >> 24)); z.WriteByte((byte)(adler >> 16)); z.WriteByte((byte)(adler >> 8)); z.WriteByte((byte)adler);
        var o = new MemoryStream(); o.Write(new byte[] { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A }, 0, 8);
        byte[] ihdr = new byte[13];
        ihdr[0] = (byte)(w >> 24); ihdr[1] = (byte)(w >> 16); ihdr[2] = (byte)(w >> 8); ihdr[3] = (byte)w;
        ihdr[4] = (byte)(h >> 24); ihdr[5] = (byte)(h >> 16); ihdr[6] = (byte)(h >> 8); ihdr[7] = (byte)h; ihdr[8] = 8; ihdr[9] = 6;
        Chunk(o, "IHDR", ihdr); Chunk(o, "IDAT", z.ToArray()); Chunk(o, "IEND", new byte[0]);
        return o.ToArray();
    }
    static void Chunk(Stream o, string type, byte[] data) {
        byte[] t = Encoding.ASCII.GetBytes(type); int n = data.Length;
        o.WriteByte((byte)(n >> 24)); o.WriteByte((byte)(n >> 16)); o.WriteByte((byte)(n >> 8)); o.WriteByte((byte)n); o.Write(t, 0, 4); o.Write(data, 0, n);
        uint crc = Crc(t, 0, 4, 0xFFFFFFFFu); crc = Crc(data, 0, n, crc) ^ 0xFFFFFFFFu;
        o.WriteByte((byte)(crc >> 24)); o.WriteByte((byte)(crc >> 16)); o.WriteByte((byte)(crc >> 8)); o.WriteByte((byte)crc);
    }
}

}

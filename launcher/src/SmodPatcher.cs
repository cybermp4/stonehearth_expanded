// SmodPatcher.cs - port of tools\smod_patch.ps1's raw zip rewrite: every entry we do not replace is copied byte for
// byte; replaced entries are re-deflated; new entries are appended. Plus the script's read-back verification.
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;

namespace ShExp {

public static class SmodPatcher {
    static uint[] table;
    public static uint Crc32(byte[] d) {
        if (table == null) { var t = new uint[256]; for (uint i = 0; i < 256; i++) { uint c = i; for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1; t[i] = c; } table = t; }
        uint crc = 0xFFFFFFFFu; foreach (byte b in d) crc = table[(crc ^ b) & 0xFF] ^ (crc >> 8); return crc ^ 0xFFFFFFFFu;
    }
    static byte[] Deflate(byte[] d) { using (var ms = new MemoryStream()) { using (var ds = new DeflateStream(ms, CompressionLevel.Optimal, true)) ds.Write(d, 0, d.Length); return ms.ToArray(); } }
    static ushort U16(byte[] b, int o) { return (ushort)(b[o] | (b[o + 1] << 8)); }
    static uint U32(byte[] b, int o) { return (uint)(b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)); }
    static void P16(byte[] b, int o, int v) { b[o] = (byte)v; b[o + 1] = (byte)(v >> 8); }
    static void P32(byte[] b, int o, uint v) { b[o] = (byte)v; b[o + 1] = (byte)(v >> 8); b[o + 2] = (byte)(v >> 16); b[o + 3] = (byte)(v >> 24); }
    static void ReadFull(Stream s, byte[] b, int n) { int got = 0; while (got < n) { int r = s.Read(b, got, n - got); if (r <= 0) throw new EndOfStreamException(); got += r; } }
    static void Copy(Stream i, Stream o, long n, byte[] buf) { while (n > 0) { int r = i.Read(buf, 0, (int)Math.Min(buf.Length, n)); if (r <= 0) throw new EndOfStreamException(); o.Write(buf, 0, r); n -= r; } }

    // Same algorithm and output as smod_patch.ps1 [SmodPatcher]::Patch. add: ordered (name ending in '/' = directory).
    public static string Patch(string src, string dst, Dictionary<string, byte[]> repl, List<KeyValuePair<string, byte[]>> add) {
        var log = new StringBuilder();
        var keys = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
        foreach (var kv in repl) keys[kv.Key] = kv.Value;
        var done = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        Fs.CheckWrite(dst);   // (L1: not through a link)
        using (var inp = new FileStream(src, FileMode.Open, FileAccess.Read, FileShare.Read))
        using (var outp = new FileStream(dst, FileMode.Create, FileAccess.Write)) {
            long len = inp.Length; int tail = (int)Math.Min(len, 65557);
            byte[] t = new byte[tail]; inp.Seek(len - tail, SeekOrigin.Begin); ReadFull(inp, t, tail);
            int eocd = -1; for (int i = tail - 22; i >= 0; i--) if (U32(t, i) == 0x06054b50) { eocd = i; break; }
            if (eocd < 0) throw new Exception("no end-of-central-directory record");
            int nEntries = U16(t, eocd + 10); uint cdSize = U32(t, eocd + 12); uint cdOff = U32(t, eocd + 16); int commentLen = U16(t, eocd + 20);
            if (cdOff == 0xFFFFFFFFu) throw new Exception("zip64 not supported");
            byte[] cd = new byte[cdSize]; inp.Seek(cdOff, SeekOrigin.Begin); ReadFull(inp, cd, (int)cdSize);
            var newCd = new MemoryStream(); byte[] buf = new byte[1 << 20]; int p = 0;
            for (int n = 0; n < nEntries; n++) {
                if (U32(cd, p) != 0x02014b50) throw new Exception("bad central directory record " + n);
                int nlen = U16(cd, p + 28), xlen = U16(cd, p + 30), clen = U16(cd, p + 32), recLen = 46 + nlen + xlen + clen;
                byte[] rec = new byte[recLen]; Array.Copy(cd, p, rec, 0, recLen);
                string name = Encoding.UTF8.GetString(cd, p + 46, nlen); seen.Add(name);
                uint loff = U32(cd, p + 42), csize = U32(cd, p + 20); int flags = U16(cd, p + 8);
                long newOff = outp.Position;
                byte[] lh = new byte[30]; inp.Seek(loff, SeekOrigin.Begin); ReadFull(inp, lh, 30);
                if (U32(lh, 0) != 0x04034b50) throw new Exception("bad local header: " + name);
                int lnlen = U16(lh, 26), lxlen = U16(lh, 28);
                byte[] content;
                if (keys.TryGetValue(name, out content)) {
                    byte[] comp = Deflate(content); uint crc = Crc32(content);
                    byte[] nh = new byte[30]; Array.Copy(lh, nh, 30);
                    P16(nh, 6, flags & ~8); P16(nh, 8, 8); P32(nh, 14, crc); P32(nh, 18, (uint)comp.Length); P32(nh, 22, (uint)content.Length);
                    P16(nh, 26, nlen); P16(nh, 28, 0);
                    outp.Write(nh, 0, 30); outp.Write(cd, p + 46, nlen); outp.Write(comp, 0, comp.Length);
                    P16(rec, 8, flags & ~8); P16(rec, 10, 8); P32(rec, 16, crc); P32(rec, 20, (uint)comp.Length); P32(rec, 24, (uint)content.Length);
                    done.Add(name);
                    log.AppendFormat("replaced {0}: {1} -> {2} bytes\n", name, U32(cd, p + 24), content.Length);
                } else {
                    long total = 30 + lnlen + lxlen + (long)csize;
                    if ((flags & 8) != 0) {
                        byte[] dd = new byte[4]; inp.Seek(loff + 30 + lnlen + lxlen + csize, SeekOrigin.Begin); ReadFull(inp, dd, 4);
                        total += U32(dd, 0) == 0x08074b50 ? 16 : 12;
                    }
                    inp.Seek(loff, SeekOrigin.Begin); Copy(inp, outp, total, buf);
                }
                P32(rec, 42, (uint)newOff);
                newCd.Write(rec, 0, recLen); p += recLen;
            }
            foreach (var k in keys.Keys) if (!done.Contains(k)) throw new Exception("entry not found in archive: " + k);
            int added = 0;
            if (add != null) foreach (var kv in add) {
                if (seen.Contains(kv.Key)) throw new Exception("entry to add already exists in archive: " + kv.Key);
                bool dir = kv.Key.EndsWith("/");
                byte[] content = dir ? new byte[0] : kv.Value;
                byte[] comp = dir ? content : Deflate(content); uint crc = dir ? 0u : Crc32(content); int method = dir ? 0 : 8;
                byte[] nameB = Encoding.UTF8.GetBytes(kv.Key); long off = outp.Position;
                byte[] ah = new byte[30];
                P32(ah, 0, 0x04034b50); P16(ah, 4, 20); P16(ah, 6, 0); P16(ah, 8, method); P16(ah, 10, 0); P16(ah, 12, 0x21);
                P32(ah, 14, crc); P32(ah, 18, (uint)comp.Length); P32(ah, 22, (uint)content.Length); P16(ah, 26, nameB.Length); P16(ah, 28, 0);
                outp.Write(ah, 0, 30); outp.Write(nameB, 0, nameB.Length); outp.Write(comp, 0, comp.Length);
                byte[] ar = new byte[46];
                P32(ar, 0, 0x02014b50); P16(ar, 4, 20); P16(ar, 6, 20); P16(ar, 8, 0); P16(ar, 10, method); P16(ar, 12, 0); P16(ar, 14, 0x21);
                P32(ar, 16, crc); P32(ar, 20, (uint)comp.Length); P32(ar, 24, (uint)content.Length); P16(ar, 28, nameB.Length);
                P32(ar, 38, dir ? 0x10u : 0u); P32(ar, 42, (uint)off);
                newCd.Write(ar, 0, 46); newCd.Write(nameB, 0, nameB.Length);
                seen.Add(kv.Key); added++;
                log.AppendFormat("added {0}: {1} bytes\n", kv.Key, content.Length);
            }
            long newCdOff = outp.Position; byte[] ncd = newCd.ToArray(); outp.Write(ncd, 0, ncd.Length);
            byte[] e = new byte[22 + commentLen]; Array.Copy(t, eocd, e, 0, 22 + commentLen);
            if (nEntries + added > 0xFFFF) throw new Exception("too many entries for a non-zip64 archive");
            P16(e, 8, nEntries + added); P16(e, 10, nEntries + added);
            P32(e, 12, (uint)ncd.Length); P32(e, 16, (uint)newCdOff); outp.Write(e, 0, e.Length);
        }
        return log.ToString();
    }

    public static byte[] ReadEntry(ZipArchive z, string name) {
        var e = z.GetEntry(name); if (e == null) throw new Exception("missing entry " + name);
        using (var s = e.Open()) using (var ms = new MemoryStream()) { s.CopyTo(ms); return ms.ToArray(); }
    }
    public static byte[] ReadEntry(string zip, string name) { using (var z = ZipFile.OpenRead(zip)) return ReadEntry(z, name); }

    // smod_patch.ps1's checks: entry count = original + added; every replaced / added file entry reads back exactly;
    // 25 sampled other entries identical (seeded like the script, so the same entries are checked).
    public static void Verify(string orig, string patched, Dictionary<string, byte[]> repl, List<KeyValuePair<string, byte[]>> add) {
        var expect = new Dictionary<string, byte[]>(repl, StringComparer.OrdinalIgnoreCase);
        foreach (var kv in add) if (!kv.Key.EndsWith("/")) expect[kv.Key] = kv.Value;
        using (var a = ZipFile.OpenRead(orig)) using (var b = ZipFile.OpenRead(patched)) {
            if (a.Entries.Count + add.Count != b.Entries.Count) throw new Exception("verify: entry count differs");
            var rnd = new Random(7); var sample = new List<string>();
            for (int i = 0; i < 25; i++) { var n = a.Entries[rnd.Next(a.Entries.Count)].FullName; if (!expect.ContainsKey(n) && !n.EndsWith("/")) sample.Add(n); }
            foreach (var kv in expect) if (!ReadEntry(b, kv.Key).SequenceEqual(kv.Value)) throw new Exception("verify failed for " + kv.Key);
            foreach (var n in sample) if (!ReadEntry(a, n).SequenceEqual(ReadEntry(b, n))) throw new Exception("verify failed for unchanged " + n);
        }
    }
}

}

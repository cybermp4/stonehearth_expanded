// LineDiff.cs - byte-exact line diffs for the patched Radiant files (design LD5: ship our changes, not Radiant's files).
// A line is a run of bytes ending in '\n' (inclusive) or at the end of the file, so CRLF / LF / a missing final newline
// all survive unchanged. Format (.shdiff):
//   SHEXPDIFF 1\n
//   base <sha256> <lineCount>\n
//   result <sha256> <lineCount>\n
//   [eol lf\n]                                    (optional: CRLF in the base becomes LF before the hunks apply; the
//                                                  stock files are CRLF, the repo's patched files LF)
//   @ <baseStart> <baseCount> <addCount>\n      (0-based; replaces baseCount base lines at baseStart with the next
//   <addCount raw lines>                          addCount lines, copied byte for byte; hunks in base order)
// Apply refuses unless the base bytes hash to <base> and the result hashes to <result>.
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace ShExp {

public static class LineDiff {
    static readonly Encoding Latin1 = Encoding.GetEncoding(28591);   // 1 byte = 1 char: exact keys for comparing lines

    public static List<byte[]> Lines(byte[] d) {
        var r = new List<byte[]>(); int s = 0;
        for (int i = 0; i < d.Length; i++) if (d[i] == (byte)'\n') { r.Add(Sub(d, s, i + 1 - s)); s = i + 1; }
        if (s < d.Length) r.Add(Sub(d, s, d.Length - s));
        return r;
    }
    static byte[] Sub(byte[] d, int s, int n) { var b = new byte[n]; Buffer.BlockCopy(d, s, b, 0, n); return b; }

    // Build a diff (payload tool). LCS on the part between the common prefix and suffix.
    static byte[] CrlfToLf(byte[] d) {
        var o = new MemoryStream(d.Length);
        for (int i = 0; i < d.Length; i++) if (!(d[i] == (byte)'\r' && i + 1 < d.Length && d[i + 1] == (byte)'\n')) o.WriteByte(d[i]);
        return o.ToArray();
    }
    static bool HasCrlf(byte[] d) { for (int i = 0; i + 1 < d.Length; i++) if (d[i] == (byte)'\r' && d[i + 1] == (byte)'\n') return true; return false; }

    public static byte[] Make(byte[] baseOrig, byte[] resultBytes) {
        bool eolLf = HasCrlf(baseOrig) && Array.IndexOf(resultBytes, (byte)'\r') < 0;
        byte[] baseBytes = eolLf ? CrlfToLf(baseOrig) : baseOrig;
        var a = Lines(baseBytes); var b = Lines(resultBytes);
        var ids = new Dictionary<string, int>();
        Func<byte[], int> id = x => { string k = Latin1.GetString(x); int v; if (!ids.TryGetValue(k, out v)) { v = ids.Count; ids[k] = v; } return v; };
        int[] A = a.ConvertAll(x => id(x)).ToArray(), B = b.ConvertAll(x => id(x)).ToArray();
        int pre = 0; while (pre < A.Length && pre < B.Length && A[pre] == B[pre]) pre++;
        int suf = 0; while (suf < A.Length - pre && suf < B.Length - pre && A[A.Length - 1 - suf] == B[B.Length - 1 - suf]) suf++;
        int n = A.Length - pre - suf, m = B.Length - pre - suf;
        if ((long)n * m > 60000000) throw new Exception("diff too large (" + n + " x " + m + " lines)");
        var L = new int[n + 1, m + 1];
        for (int i = n - 1; i >= 0; i--) for (int j = m - 1; j >= 0; j--)
            L[i, j] = A[pre + i] == B[pre + j] ? L[i + 1, j + 1] + 1 : Math.Max(L[i + 1, j], L[i, j + 1]);
        var ms = new MemoryStream();
        Action<string> W = s => { var x = Encoding.ASCII.GetBytes(s); ms.Write(x, 0, x.Length); };
        W("SHEXPDIFF 1\n");
        W("base " + Hash.Sha256(baseOrig) + " " + a.Count + "\n");
        W("result " + Hash.Sha256(resultBytes) + " " + b.Count + "\n");
        if (eolLf) W("eol lf\n");
        int ii = 0, jj = 0;
        while (ii < n || jj < m) {
            if (ii < n && jj < m && A[pre + ii] == B[pre + jj]) { ii++; jj++; continue; }
            int hs = ii, js = jj;   // a hunk: run until the next match on the LCS path
            while ((ii < n || jj < m) && !(ii < n && jj < m && A[pre + ii] == B[pre + jj] && L[ii, jj] == L[ii + 1, jj + 1] + 1)) {
                if (jj < m && (ii >= n || L[ii, jj + 1] >= L[ii + 1, jj])) jj++; else ii++;
            }
            W("@ " + (pre + hs) + " " + (ii - hs) + " " + (jj - js) + "\n");
            for (int k = js; k < jj; k++) ms.Write(b[pre + k], 0, b[pre + k].Length);
        }
        return ms.ToArray();
    }

    public static byte[] Apply(byte[] baseBytes, byte[] diff) {
        int p = 0;
        Func<string> Header = () => { int s = p; while (p < diff.Length && diff[p] != '\n') p++; if (p >= diff.Length) throw new Exception("diff: truncated header"); return Encoding.ASCII.GetString(diff, s, p++ - s); };
        if (Header() != "SHEXPDIFF 1") throw new Exception("diff: not a SHEXPDIFF 1 file");
        var hb = Header().Split(' '); var hr = Header().Split(' ');
        if (hb.Length != 3 || hb[0] != "base" || hr.Length != 3 || hr[0] != "result") throw new Exception("diff: bad header");
        if (!Hash.Eq(Hash.Sha256(baseBytes), hb[1])) throw new Exception("diff: the base file is not the expected stock version");
        int save = p; bool eolLf = false;
        if (p < diff.Length && diff[p] == (byte)'e') { if (Header() == "eol lf") eolLf = true; else throw new Exception("diff: unknown option"); }
        else p = save;
        var a = Lines(eolLf ? CrlfToLf(baseBytes) : baseBytes);
        if (a.Count != int.Parse(hb[2])) throw new Exception("diff: base line count differs");
        var outp = new MemoryStream(); int ai = 0;
        while (p < diff.Length) {
            var h = Header().Split(' ');
            if (h.Length != 4 || h[0] != "@") throw new Exception("diff: bad hunk header");
            int start = int.Parse(h[1]), cnt = int.Parse(h[2]), add = int.Parse(h[3]);
            if (start < ai || start + cnt > a.Count) throw new Exception("diff: hunk out of range");
            for (; ai < start; ai++) outp.Write(a[ai], 0, a[ai].Length);
            ai += cnt;
            for (int k = 0; k < add; k++) {
                int s = p; while (p < diff.Length && diff[p] != '\n') p++;
                if (p < diff.Length) p++;
                outp.Write(diff, s, p - s);
            }
        }
        for (; ai < a.Count; ai++) outp.Write(a[ai], 0, a[ai].Length);
        var r = outp.ToArray();
        if (!Hash.Eq(Hash.Sha256(r), hr[1])) throw new Exception("diff: result hash mismatch");
        return r;
    }
}

}

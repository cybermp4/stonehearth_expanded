// Reads a Steam depot manifest from depotcache (protobuf sections: payload 0x71F617D0, metadata 0x1F4812BE,
// signature 0x1B81B817, end 0x32C415AB) and lists name / size / flags / SHA-1 per file. Read-only.
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

public class ShexpDepotEntry { public string Name; public ulong Size; public uint Flags; public string Sha1; public bool IsDir { get { return (Flags & 64) != 0; } } }

public static class ShexpDepot {
    static ulong Varint(byte[] b, ref int p) { ulong v = 0; int s = 0; while (true) { byte x = b[p++]; v |= (ulong)(x & 0x7F) << s; if ((x & 0x80) == 0) return v; s += 7; } }
    static void Skip(byte[] b, ref int p, int wt) {
        switch (wt) { case 0: Varint(b, ref p); break; case 1: p += 8; break; case 2: { int n = (int)Varint(b, ref p); p += n; break; } case 5: p += 4; break; default: throw new Exception("wire type " + wt); }
    }
    public static bool FilenamesEncrypted;
    public static ulong DepotId, ManifestId;
    public static List<ShexpDepotEntry> Read(string path) {
        byte[] f = File.ReadAllBytes(path);
        var list = new List<ShexpDepotEntry>();
        int p = 0;
        while (p + 4 <= f.Length) {
            uint magic = BitConverter.ToUInt32(f, p); p += 4;
            if (magic == 0x32C415AB) break;
            int len = BitConverter.ToInt32(f, p); p += 4;
            int end = p + len;
            if (magic == 0x71F617D0) {
                while (p < end) {
                    ulong key = Varint(f, ref p); int field = (int)(key >> 3), wt = (int)(key & 7);
                    if (field == 1 && wt == 2) {
                        int n = (int)Varint(f, ref p); int me = p + n; var e = new ShexpDepotEntry();
                        while (p < me) {
                            ulong k2 = Varint(f, ref p); int f2 = (int)(k2 >> 3), w2 = (int)(k2 & 7);
                            if (f2 == 1 && w2 == 2) { int l = (int)Varint(f, ref p); e.Name = Encoding.UTF8.GetString(f, p, l); p += l; }
                            else if (f2 == 2 && w2 == 0) e.Size = Varint(f, ref p);
                            else if (f2 == 3 && w2 == 0) e.Flags = (uint)Varint(f, ref p);
                            else if (f2 == 5 && w2 == 2) { int l = (int)Varint(f, ref p); var sb = new StringBuilder(); for (int i = 0; i < l; i++) sb.Append(f[p + i].ToString("X2")); e.Sha1 = sb.ToString(); p += l; }
                            else Skip(f, ref p, w2);
                        }
                        list.Add(e);
                    } else Skip(f, ref p, wt);
                }
            } else if (magic == 0x1F4812BE) {
                while (p < end) {
                    ulong key = Varint(f, ref p); int field = (int)(key >> 3), wt = (int)(key & 7);
                    if (field == 1 && wt == 0) DepotId = Varint(f, ref p);
                    else if (field == 2 && wt == 0) ManifestId = Varint(f, ref p);
                    else if (field == 4 && wt == 0) FilenamesEncrypted = Varint(f, ref p) != 0;
                    else Skip(f, ref p, wt);
                }
            }
            p = end;
        }
        return list;
    }
}

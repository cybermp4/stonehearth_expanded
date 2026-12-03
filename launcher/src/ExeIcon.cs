// ExeIcon.cs - Stonehearth Expanded's own icon (user, beta 2: "new desktop icon ... and for the taskbar"):
// assets\logo\stonehearth_expanded.ico, built into StonehearthExpanded.exe twice: as its Win32 icon (Explorer, the desktop
// shortcut) and as the managed resource ShExp.app.ico, which gives
//  - the launcher window its icon (Form.Icon: the taskbar button while the launcher runs), and
//  - the lower-memory copy x64\Stonehearth_Expanded.exe its icon: the copy's RT_ICON images and its one RT_GROUP_ICON
//    "GLFW_ICON" are replaced by ours. GLFW (the engine's window library) loads "GLFW_ICON" for the game window's class,
//    so the game window and its taskbar button show our icon while the game runs through PLAY. x64\Stonehearth.exe
//    itself is never touched: Play without Expanded and Steam's own Play button keep the stock icon.
// The edit is checked after it is written: every other resource unchanged, ours read back byte for byte.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;

namespace ShExp {

public static class ExeIcon {
    public const string GroupName = "GLFW_ICON";   // the stock exe's only RT_GROUP_ICON (1.1.0.949), language 1033
    const ushort Lang = 1033;
    const int RT_ICON = 3, RT_GROUP_ICON = 14;

    // ---- ours
    public static byte[] IcoBytes() {
        using (var s = typeof(ExeIcon).Assembly.GetManifestResourceStream("ShExp.app.ico")) {
            if (s == null) return null;
            using (var ms = new MemoryStream()) { s.CopyTo(ms); return ms.ToArray(); }
        }
    }
    // the launcher window's icon (null when the build has none: the caller keeps its fallback)
    public static Icon AppIcon() { var b = IcoBytes(); return b == null ? null : new Icon(new MemoryStream(b)); }

    public class Img { public byte W, H, Colors, Reserved; public ushort Planes, BitCount; public byte[] Data; }
    // an .ico file: ICONDIR (0, 1, count) + 16-byte entries + the images (PNG or BMP)
    public static List<Img> Parse(byte[] ico) {
        if (ico == null || ico.Length < 6 || BitConverter.ToUInt16(ico, 0) != 0 || BitConverter.ToUInt16(ico, 2) != 1) throw new Exception("not an .ico file");
        int n = BitConverter.ToUInt16(ico, 4); var r = new List<Img>();
        if (n == 0 || 6 + 16 * n > ico.Length) throw new Exception("an .ico without images");
        for (int i = 0; i < n; i++) {
            int e = 6 + 16 * i; uint len = BitConverter.ToUInt32(ico, e + 8), off = BitConverter.ToUInt32(ico, e + 12);
            if (len == 0 || off + (long)len > ico.Length) throw new Exception("an .ico entry outside the file");
            var d = new byte[len]; Buffer.BlockCopy(ico, (int)off, d, 0, (int)len);
            r.Add(new Img { W = ico[e], H = ico[e + 1], Colors = ico[e + 2], Reserved = ico[e + 3], Planes = BitConverter.ToUInt16(ico, e + 4), BitCount = BitConverter.ToUInt16(ico, e + 6), Data = d });
        }
        return r;
    }
    // GRPICONDIR: the same header + 14-byte entries whose last field is the RT_ICON id (firstId, firstId + 1, ...)
    public static byte[] GroupData(List<Img> imgs, ushort firstId) {
        var ms = new MemoryStream(); var w = new BinaryWriter(ms);
        w.Write((ushort)0); w.Write((ushort)1); w.Write((ushort)imgs.Count);
        for (int i = 0; i < imgs.Count; i++) {
            var im = imgs[i];
            w.Write(im.W); w.Write(im.H); w.Write(im.Colors); w.Write(im.Reserved); w.Write(im.Planes); w.Write(im.BitCount);
            w.Write((uint)im.Data.Length); w.Write((ushort)(firstId + i));
        }
        return ms.ToArray();
    }

    [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr BeginUpdateResourceW(string f, bool del);
    [DllImport("kernel32", SetLastError = true, EntryPoint = "UpdateResourceW")] static extern bool UpdateById(IntPtr h, IntPtr type, IntPtr name, ushort lang, byte[] data, uint size);
    [DllImport("kernel32", SetLastError = true, EntryPoint = "UpdateResourceW", CharSet = CharSet.Unicode)] static extern bool UpdateByName(IntPtr h, IntPtr type, string name, ushort lang, byte[] data, uint size);
    [DllImport("kernel32", SetLastError = true)] static extern bool EndUpdateResourceW(IntPtr h, bool discard);
    [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr LoadLibraryExW(string f, IntPtr h, uint fl);
    [DllImport("kernel32")] static extern bool FreeLibrary(IntPtr h);
    [DllImport("kernel32", EntryPoint = "FindResourceExW")] static extern IntPtr FindById(IntPtr m, IntPtr t, IntPtr n, ushort l);
    [DllImport("kernel32", EntryPoint = "FindResourceExW", CharSet = CharSet.Unicode)] static extern IntPtr FindByName(IntPtr m, IntPtr t, string n, ushort l);
    [DllImport("kernel32")] static extern uint SizeofResource(IntPtr m, IntPtr r);
    [DllImport("kernel32")] static extern IntPtr LoadResource(IntPtr m, IntPtr r);
    [DllImport("kernel32")] static extern IntPtr LockResource(IntPtr r);

    // one resource's bytes (name: "#<id>" or a string), null when it is not there
    public static byte[] Read(string file, int type, string name, ushort lang = Lang) {
        IntPtr m = LoadLibraryExW(file, IntPtr.Zero, 0x2 | 0x20);   // AS_DATAFILE | AS_IMAGE_RESOURCE
        if (m == IntPtr.Zero) throw new Exception("LoadLibraryEx failed " + Marshal.GetLastWin32Error());
        try {
            IntPtr r = name.StartsWith("#") ? FindById(m, (IntPtr)type, (IntPtr)int.Parse(name.Substring(1)), lang) : FindByName(m, (IntPtr)type, name, lang);
            if (r == IntPtr.Zero) return null;
            uint sz = SizeofResource(m, r); var b = new byte[sz];
            Marshal.Copy(LockResource(LoadResource(m, r)), b, 0, (int)sz); return b;
        } finally { FreeLibrary(m); }
    }
    // does file carry our icon as RT_GROUP_ICON `group`, with every image ours?
    public static bool HasOurs(string file, string group = GroupName) {
        try {
            var imgs = Parse(IcoBytes()); var g = Read(file, RT_GROUP_ICON, group);
            if (g == null || g.Length != 6 + 14 * imgs.Count) return false;
            if (!GroupData(imgs, BitConverter.ToUInt16(g, 6 + 12)).SequenceEqual(g)) return false;   // (ids from the first entry's)
            for (int i = 0; i < imgs.Count; i++) {
                var d = Read(file, RT_ICON, "#" + BitConverter.ToUInt16(g, 6 + 14 * i + 12));
                if (d == null || !d.SequenceEqual(imgs[i].Data)) return false;
            }
            return true;
        } catch { return false; }
    }

    // the copy (never x64\Stonehearth.exe: the caller passes its own temp file): every RT_ICON and the RT_GROUP_ICON
    // GLFW_ICON replaced by ours (ids 1..n, language 1033), then checked; throws (the file then has an unknown state:
    // the caller discards it)
    public static void Apply(string exe) {
        if (string.Equals(Path.GetFileName(exe), "Stonehearth.exe", StringComparison.OrdinalIgnoreCase)) throw new Exception("refusing to change Stonehearth.exe itself");
        Fs.CheckWrite(exe);
        var imgs = Parse(IcoBytes() ?? throw new Exception("this build has no icon (ShExp.app.ico)"));
        string man0; var before = SegHeap.Resources(exe, out man0);   // "type name lang size"
        var groups = before.Where(x => x.StartsWith("#14 ")).ToList();
        if (groups.Count != 1 || !groups[0].StartsWith("#14 " + GroupName + " " + Lang + " ")) throw new Exception("the icon resources are not the expected ones (" + string.Join(", ", groups) + ")");
        var oldIcons = before.Where(x => x.StartsWith("#3 ")).Select(x => x.Split(' ')).ToList();
        IntPtr h = BeginUpdateResourceW(exe, false);
        if (h == IntPtr.Zero) throw new Exception("BeginUpdateResource failed " + Marshal.GetLastWin32Error());
        bool ok = true;
        foreach (var o in oldIcons) ok &= UpdateById(h, (IntPtr)RT_ICON, (IntPtr)int.Parse(o[1].Substring(1)), ushort.Parse(o[2]), null, 0);   // delete
        ok &= UpdateByName(h, (IntPtr)RT_GROUP_ICON, GroupName, Lang, null, 0);
        for (int i = 0; i < imgs.Count; i++) ok &= UpdateById(h, (IntPtr)RT_ICON, (IntPtr)(i + 1), Lang, imgs[i].Data, (uint)imgs[i].Data.Length);
        var grp = GroupData(imgs, 1);
        ok &= UpdateByName(h, (IntPtr)RT_GROUP_ICON, GroupName, Lang, grp, (uint)grp.Length);
        if (!ok) { EndUpdateResourceW(h, true); throw new Exception("UpdateResource failed " + Marshal.GetLastWin32Error()); }
        if (!EndUpdateResourceW(h, false)) throw new Exception("EndUpdateResource failed " + Marshal.GetLastWin32Error());
        // checked: every other resource as before (the manifest too), ours byte for byte
        string man1; var after = SegHeap.Resources(exe, out man1);
        var b0 = before.Where(x => !x.StartsWith("#3 ") && !x.StartsWith("#14 ")).ToList(); var a0 = after.Where(x => !x.StartsWith("#3 ") && !x.StartsWith("#14 ")).ToList();
        if (b0.Count != a0.Count || b0.Except(a0).Any() || a0.Except(b0).Any() || man0 != man1) throw new Exception("resources changed beyond the icon");
        if (after.Count(x => x.StartsWith("#3 ")) != imgs.Count || !HasOurs(exe)) throw new Exception("the icon did not read back");
    }
}

}

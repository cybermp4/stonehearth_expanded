// SegHeap.cs - port of tools\segheap.ps1 -Make: add <heapType>SegmentHeap</heapType> to the embedded manifest of the
// player's own stock x64\Stonehearth.exe (a copy), then check that only RT_MANIFEST #1 changed and that the manifest
// reads back. Never ships or signs an edited Radiant binary.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32;

namespace ShExp {

public static class SegHeap {
    const string ManifestXml =
"<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n" +
"<assembly xmlns=\"urn:schemas-microsoft-com:asm.v1\" manifestVersion=\"1.0\">\n" +
"  <trustInfo xmlns=\"urn:schemas-microsoft-com:asm.v3\">\n" +
"    <security>\n" +
"      <requestedPrivileges>\n" +
"        <requestedExecutionLevel level=\"asInvoker\" uiAccess=\"false\"></requestedExecutionLevel>\n" +
"      </requestedPrivileges>\n" +
"    </security>\n" +
"  </trustInfo>\n" +
"  <application xmlns=\"urn:schemas-microsoft-com:asm.v3\">\n" +
"    <windowsSettings>\n" +
"      <heapType xmlns=\"http://schemas.microsoft.com/SMI/2020/WindowsSettings\">SegmentHeap</heapType>\n" +
"    </windowsSettings>\n" +
"  </application>\n" +
"</assembly>";   // no final newline: byte-identical to segheap.ps1's here-string (the tested edit, 614 bytes)

    [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr BeginUpdateResourceW(string f, bool del);
    [DllImport("kernel32", SetLastError = true)] static extern bool UpdateResourceW(IntPtr h, IntPtr type, IntPtr name, ushort lang, byte[] data, uint size);
    [DllImport("kernel32", SetLastError = true)] static extern bool EndUpdateResourceW(IntPtr h, bool discard);
    [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr LoadLibraryExW(string f, IntPtr h, uint fl);
    [DllImport("kernel32")] static extern bool FreeLibrary(IntPtr h);
    delegate bool TypeProc(IntPtr m, IntPtr t, IntPtr p);
    delegate bool NameProc(IntPtr m, IntPtr t, IntPtr n, IntPtr p);
    delegate bool LangProc(IntPtr m, IntPtr t, IntPtr n, ushort l, IntPtr p);
    [DllImport("kernel32")] static extern bool EnumResourceTypesW(IntPtr m, TypeProc f, IntPtr p);
    [DllImport("kernel32")] static extern bool EnumResourceNamesW(IntPtr m, IntPtr t, NameProc f, IntPtr p);
    [DllImport("kernel32")] static extern bool EnumResourceLanguagesW(IntPtr m, IntPtr t, IntPtr n, LangProc f, IntPtr p);
    [DllImport("kernel32")] static extern IntPtr FindResourceExW(IntPtr m, IntPtr t, IntPtr n, ushort l);
    [DllImport("kernel32")] static extern uint SizeofResource(IntPtr m, IntPtr r);
    [DllImport("kernel32")] static extern IntPtr LoadResource(IntPtr m, IntPtr r);
    [DllImport("kernel32")] static extern IntPtr LockResource(IntPtr r);
    static string S(IntPtr p) { long v = p.ToInt64(); return (v >> 16) == 0 ? "#" + v : Marshal.PtrToStringUni(p); }

    // "type name lang size" per resource, plus the manifest text (RT_MANIFEST #1)
    public static List<string> Resources(string file, out string manifest) {
        var res = new List<string>(); string man = null;
        IntPtr m = LoadLibraryExW(file, IntPtr.Zero, 0x2 | 0x20);   // AS_DATAFILE | AS_IMAGE_RESOURCE
        if (m == IntPtr.Zero) throw new Exception("LoadLibraryEx failed " + Marshal.GetLastWin32Error());
        try {
            LangProc lp = (m3, t3, n3, l, p3) => {
                IntPtr r = FindResourceExW(m3, t3, n3, l); uint sz = SizeofResource(m3, r);
                res.Add(S(t3) + " " + S(n3) + " " + l + " " + sz);
                if (t3.ToInt64() == 24 && n3.ToInt64() == 1) { byte[] b = new byte[sz]; Marshal.Copy(LockResource(LoadResource(m3, r)), b, 0, (int)sz); man = Encoding.UTF8.GetString(b); }
                return true;
            };
            NameProc np = (m2, t2, n, p2) => { EnumResourceLanguagesW(m2, t2, n, lp, IntPtr.Zero); return true; };
            TypeProc tp = (mm, t, p) => { EnumResourceNamesW(mm, t, np, IntPtr.Zero); return true; };
            EnumResourceTypesW(m, tp, IntPtr.Zero);
            GC.KeepAlive(lp); GC.KeepAlive(np); GC.KeepAlive(tp);
        } finally { FreeLibrary(m); }
        manifest = man; return res;
    }

    public static bool IsEdited(string file) {
        try { string m; Resources(file, out m); return m != null && m.Contains(">SegmentHeap</heapType>"); } catch { return false; }
    }

    // stockExe must be the stock exe (caller checks the hash); writes out, verified, or throws (out deleted)
    public static void Make(string stockExe, string outExe) {
        Fs.Check(outExe);
        string m0; var before = Resources(stockExe, out m0);
        if (m0 == null || !m0.Contains("asInvoker") || m0.Contains("heapType")) throw new Exception("the stock manifest is not the expected one");
        Fs.Copy(stockExe, outExe);
        try {
            byte[] bytes = Encoding.UTF8.GetBytes(ManifestXml);
            IntPtr h = BeginUpdateResourceW(outExe, false);
            if (h == IntPtr.Zero) throw new Exception("BeginUpdateResource failed " + Marshal.GetLastWin32Error());
            if (!UpdateResourceW(h, (IntPtr)24, (IntPtr)1, 1033, bytes, (uint)bytes.Length)) { EndUpdateResourceW(h, true); throw new Exception("UpdateResource failed"); }
            if (!EndUpdateResourceW(h, false)) throw new Exception("EndUpdateResource failed " + Marshal.GetLastWin32Error());
            string m1; var after = Resources(outExe, out m1);
            var b0 = before.Where(x => !x.StartsWith("#24 #1 ")).ToList(); var a0 = after.Where(x => !x.StartsWith("#24 #1 ")).ToList();
            if (b0.Count != a0.Count || b0.Except(a0).Any() || a0.Except(b0).Any()) throw new Exception("resources changed beyond the manifest - edit discarded");
            if (m1 == null || !m1.Contains(">SegmentHeap</heapType>") || !m1.Contains("asInvoker")) throw new Exception("manifest did not read back - edit discarded");
        } catch { Fs.Delete(outExe); throw; }
    }

    // Windows 10 2004 (build 19041) or later: the manifest entry has an effect
    public static int WindowsBuild() {
        try { using (var k = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion")) return int.Parse((string)k.GetValue("CurrentBuildNumber")); }
        catch { return Environment.OSVersion.Version.Build; }
    }
    // Smart App Control: 0 off, 1 on (enforced), 2 evaluation; -1 not present (no key or no value: Windows 10, older 11);
    // -2 the registry could not be read (counts as enforcing: fail closed, pre-beta review item 10)
    public static int SmartAppControl() {
#if !SHEXP_RELEASE
        // dev builds only: SHEXP_TEST_SAC=<state> stands in for the registry value (offline_test.ps1's SAC tests)
        int t; if (int.TryParse(Environment.GetEnvironmentVariable("SHEXP_TEST_SAC"), out t)) return t;
#endif
        if (Platform.IsWine) return -1;   // a Windows 11 feature: not under Wine / Proton (an unreadable key there must not count as on)
        try { using (var k = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\CI\Policy")) { var v = k?.GetValue("VerifiedAndReputablePolicyState"); return v == null ? -1 : Convert.ToInt32(v); } }
        catch (Exception e) { Log.W("Smart App Control state unreadable (" + e.Message + "): treated as on"); return -2; }
    }
    // does Smart App Control enforce now? Any value other than off (0), evaluation (2) or absent (-1) counts as
    // enforcing (fail closed: a state we do not know may block the edited exe)
    public static bool SacEnforcing() { int s = SmartAppControl(); return s != 0 && s != 2 && s != -1; }
    // LD7 + the user's decision 5 (2026-11-22): on by default when Windows >= 19041 and Smart App Control is off OR in
    // evaluation mode; off while it enforces (it blocks the edited exe). Windows can switch evaluation to enforcing by
    // itself, so this is read again at every start (Manager.Want); PrepareStart then puts the stock exe back and says why.
    // Never under Wine / Proton (Platform.cs): Wine has no segment heap, the copy would be an edited exe for nothing.
    public static string Availability() {
        if (Platform.IsWine) return L.T("set.lowmem_wine", "not available under Wine / Proton (Linux, Steam Deck)");
        if (WindowsBuild() < 19041) return L.T("set.lowmem_old_windows", "needs Windows 10 version 2004 or later");
        if (SacEnforcing()) return L.T("set.lowmem_sac", "off while Windows Smart App Control is on (it blocks the lower-memory copy of Stonehearth.exe)");
        return null;
    }
}

}

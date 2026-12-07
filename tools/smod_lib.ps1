# smod_lib.ps1 - dot-sourced by tools\smod_patch.ps1, make_smod_diffs.ps1 and the gen wrappers: loads the launcher's own
# C# for the patched smods (launcher\src\LineDiff.cs: byte-exact line diffs, design LD5; launcher\src\SmodGen.cs: "gen:"
# entries), so the dev bake and the player's install make the same bytes from one implementation.
# Also: Read-SmodEntry <archive> <entry> -> byte[] (unary comma: a byte[] stays one object, an empty one is not $null).
if (-not ('ShExp.SmodRead' -as [type])) {
    $smodLibRoot = Split-Path $PSScriptRoot -Parent
    $usings = New-Object 'System.Collections.Generic.SortedSet[string]'; $bodies = @()
    foreach ($f in "$smodLibRoot\launcher\src\LineDiff.cs", "$smodLibRoot\launcher\src\SmodGen.cs", "$smodLibRoot\launcher\src\GenFont.cs") {
        $t = Get-Content $f -Raw
        foreach ($m in [regex]::Matches($t, '(?m)^using [A-Za-z0-9_.]+;')) { [void]$usings.Add($m.Value) }
        $bodies += [regex]::Replace($t, '(?m)^using [A-Za-z0-9_.]+;\r?\n', '')
    }
    # the launcher's Hash (launcher\src\Util.cs) for these two files: SHA-256 as upper-case hex, case-blind compare
    $shim = @'
namespace ShExp { public static class Hash {
    public static string Sha256(byte[] b) { using (var h = System.Security.Cryptography.SHA256.Create()) { var d = h.ComputeHash(b); var sb = new System.Text.StringBuilder(d.Length * 2); foreach (byte x in d) sb.Append(x.ToString("X2")); return sb.ToString(); } }
    public static bool Eq(string a, string b) { return a != null && b != null && string.Equals(a, b, System.StringComparison.OrdinalIgnoreCase); } } }
'@
    if ('ShExp.Hash' -as [type]) { $shim = '' }
    # SmodRead.From(archive): the entry reader SmodGen.Make takes (plain C#: no PowerShell callback inside the generator)
    $shim += @'
namespace ShExp { public static class SmodRead {
    public static System.Func<string, byte[]> From(string zip) {
        return e => { using (var z = System.IO.Compression.ZipFile.OpenRead(zip)) { var en = z.GetEntry(e); if (en == null) throw new System.Exception("missing entry " + e + " in " + zip);
                      using (var s = en.Open()) using (var ms = new System.IO.MemoryStream()) { s.CopyTo(ms); return ms.ToArray(); } } };
    } } }
'@
    Add-Type -Language CSharp -ReferencedAssemblies System.IO.Compression, System.IO.Compression.FileSystem -TypeDefinition ((@($usings) -join "`n") + "`n" + ($bodies -join "`n") + "`n" + $shim)
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
function Read-SmodEntry([string] $zipPath, [string] $name) {
    $z = [IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
        $e = $z.GetEntry($name); if (-not $e) { throw "missing entry $name in $zipPath" }
        $s = $e.Open(); $ms = New-Object IO.MemoryStream; $s.CopyTo($ms); $s.Dispose(); return ,$ms.ToArray()
    } finally { $z.Dispose() }
}
function Get-SmodSha256([byte[]] $b) { [ShExp.Hash]::Sha256($b) }

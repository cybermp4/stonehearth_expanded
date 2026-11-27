# smod_patch.ps1 - bake our UI/Lua file fixes into the game's own .smod archives (dev copy or a player's install).
# Nothing of Radiant's ships (distribution rule; launcher design LD5). Our changes come from the repo as:
#   patches\smod_diff\<mod>\<entry>.shdiff  OUR CHANGES to a stock entry: the launcher's byte-exact line diff
#                         (launcher\src\LineDiff.cs; zero-context hunks, removed lines not stored). Applied to the
#                         original archive's entry only if that entry hashes to the stock 1.1.0.949 one the diff names,
#                         and only if the result hashes to the one the diff names; otherwise -Build stops, changing nothing.
#   patches\smod\<mod>\<entry>  our working copies of those entries (dev only, never shipped). If present, every one must
#                         equal its diff's result, or -Build stops ("stale diff: run tools\make_smod_diffs.ps1").
#   patches\smod_add.txt  new entries, appended: "<entry> <= <source file in the repo>" (our own files), "<entry>/" (a
#                         directory), or "<entry> <= gen:<kind> ..." made from the original archive at build time
#                         (launcher\src\SmodGen.cs: gen:copy / gen:replace / gen:fit_png; for Radiant-derived files).
#   -Build    write patched copies to <GameDir>\stonehearth_expanded_smods\patched\<mod>.smod (raw zip rewrite: every other
#             entry is copied byte for byte; only the replaced entries are re-deflated)
#   -Apply    make the patched archives active (instant: files are moved, never copied)
#   -Restore  make the original archives active again (for base-game benchmark runs)
#   -Status   show which variant is active
#   -Check    verify the patched archives (active, or else the built ones) against the original ones entry by entry:
#             every replaced / added entry has exactly the bytes the diffs / sources / generators give (SHA-256 listed);
#             exit code 1 on any difference
# Refuses to touch anything while Stonehearth.exe runs from -GameDir. Never point -GameDir at the live Steam install.
param([switch] $Build, [switch] $Apply, [switch] $Restore, [switch] $Status, [switch] $Check,
      [string] $GameDir = 'C:\Dev\Stonehearth', [string] $PatchDir = "$PSScriptRoot\..\patches\smod",
      [string] $DiffDir = "$PSScriptRoot\..\patches\smod_diff")
$ErrorActionPreference = 'Stop'
if ($GameDir -like '*steamapps*') { throw "refusing to patch a Steam install: $GameDir" }
. "$PSScriptRoot\smod_lib.ps1"
$mods = Join-Path $GameDir 'mods'
$side = Join-Path $GameDir 'stonehearth_expanded_smods'
$stateFile = Join-Path $side 'state.txt'
$repoRoot = Split-Path $PSScriptRoot -Parent
$PatchDir = if (Test-Path $PatchDir) { (Resolve-Path $PatchDir).Path } else { $null }   # dev only
$DiffDir = (Resolve-Path $DiffDir).Path
$targets = @(Get-ChildItem $DiffDir -Directory | ForEach-Object Name)
if ($PatchDir) { foreach ($m in @(Get-ChildItem $PatchDir -Directory | ForEach-Object Name)) { if ($targets -notcontains $m) { $targets += $m } } }
$addSpec = Join-Path $repoRoot 'patches\smod_add.txt'
$addEntries = @()
if (Test-Path $addSpec) {
    foreach ($line in Get-Content $addSpec) {
        $l = $line.Trim(); if (-not $l -or $l.StartsWith('#')) { continue }
        $parts = $l -split '\s*<=\s*'
        $path = $parts[0].Trim(); $spec = $(if ($parts.Count -gt 1) { $parts[1].Trim() } else { '' })
        $src = $null; $gen = $null
        if ($spec -like 'gen:*') { $gen = $spec.Substring(4).Trim() }   # made from the original archive at build time
        elseif ($spec) { $src = Join-Path $repoRoot $spec }
        if (-not $path.EndsWith('/') -and -not $gen -and -not ($src -and (Test-Path $src))) { throw "smod_add.txt: no source file for $path" }
        $addEntries += [pscustomobject]@{ Mod = $path.Split('/')[0]; Path = $path; Src = $src; Gen = $gen }
    }
    foreach ($m in ($addEntries | ForEach-Object Mod | Sort-Object -Unique)) { if ($targets -notcontains $m) { $targets += $m } }
}

# What the patched <m>.smod must hold, made from the original archive $orig: replaced entries (diffs applied, hash-checked;
# working copies must match) and added entries (sources, directories, generated). Throws without changing anything.
function Get-Payload([string] $m, [string] $orig) {
    $repl = New-Object 'System.Collections.Generic.Dictionary[string,byte[]]'
    $droot = Join-Path $DiffDir $m
    if (Test-Path $droot) {
        foreach ($f in (Get-ChildItem $droot -Recurse -File -Filter *.shdiff | Sort-Object FullName)) {
            $rel = $m + '/' + $f.FullName.Substring($droot.Length + 1).Replace('\', '/'); $rel = $rel.Substring(0, $rel.Length - '.shdiff'.Length)
            $base = Read-SmodEntry $orig $rel
            try { $repl[$rel] = [ShExp.LineDiff]::Apply($base, [IO.File]::ReadAllBytes($f.FullName)) }
            catch { throw "$m.smod: $rel`: $($_.Exception.InnerException.Message) - the original archive is not the stock 1.1.0.949 one, or the diff is damaged; nothing was changed" }
        }
    }
    if ($PatchDir -and (Test-Path (Join-Path $PatchDir $m))) {
        $froot = Join-Path $PatchDir $m
        foreach ($f in (Get-ChildItem $froot -Recurse -File)) {
            $rel = $m + '/' + $f.FullName.Substring($froot.Length + 1).Replace('\', '/')
            if (-not $repl.ContainsKey($rel)) { throw "no diff for $rel`: run tools\make_smod_diffs.ps1" }
            if ([Convert]::ToBase64String($repl[$rel]) -ne [Convert]::ToBase64String([IO.File]::ReadAllBytes($f.FullName))) {
                throw "stale diff for $rel (its working copy in patches\smod changed): run tools\make_smod_diffs.ps1"
            }
        }
    }
    $add = New-Object 'System.Collections.Generic.Dictionary[string,byte[]]'
    $read = [ShExp.SmodRead]::From($orig)
    foreach ($ae in @($addEntries | Where-Object Mod -eq $m)) {
        if ($ae.Gen) {
            if ($ae.Gen -match '^\S+\s+(\S+)' -and $Matches[1].Split('/')[0] -ne $m) { throw "smod_add.txt: $($ae.Path) is generated from another mod's entry: $($ae.Gen)" }
            try { $add[$ae.Path] = [ShExp.SmodGen]::Make($ae.Gen, $read) }
            catch { throw "$m.smod: cannot generate $($ae.Path) (gen:$($ae.Gen)): $($_.Exception.InnerException.Message)" }
        } elseif ($ae.Src) { $add[$ae.Path] = [IO.File]::ReadAllBytes($ae.Src) } else { $add[$ae.Path] = New-Object byte[] 0 }
    }
    return @{ Repl = $repl; Add = $add }
}

Add-Type -Language CSharp -ReferencedAssemblies System.IO.Compression -TypeDefinition @'
using System; using System.IO; using System.IO.Compression; using System.Collections.Generic; using System.Text;
public static class SmodPatcher {
  static uint[] table;
  public static uint Crc32(byte[] d) {
    if (table == null) { table = new uint[256]; for (uint i = 0; i < 256; i++) { uint c = i; for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1; table[i] = c; } }
    uint crc = 0xFFFFFFFFu; foreach (byte b in d) crc = table[(crc ^ b) & 0xFF] ^ (crc >> 8); return crc ^ 0xFFFFFFFFu;
  }
  static byte[] Deflate(byte[] d) { using (var ms = new MemoryStream()) { using (var ds = new DeflateStream(ms, CompressionLevel.Optimal, true)) ds.Write(d, 0, d.Length); return ms.ToArray(); } }
  static ushort U16(byte[] b, int o) { return (ushort)(b[o] | (b[o + 1] << 8)); }
  static uint U32(byte[] b, int o) { return (uint)(b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)); }
  static void P16(byte[] b, int o, int v) { b[o] = (byte)v; b[o + 1] = (byte)(v >> 8); }
  static void P32(byte[] b, int o, uint v) { b[o] = (byte)v; b[o + 1] = (byte)(v >> 8); b[o + 2] = (byte)(v >> 16); b[o + 3] = (byte)(v >> 24); }
  static void ReadFull(Stream s, byte[] b, int n) { int got = 0; while (got < n) { int r = s.Read(b, got, n - got); if (r <= 0) throw new EndOfStreamException(); got += r; } }
  static void Copy(Stream i, Stream o, long n, byte[] buf) { while (n > 0) { int r = i.Read(buf, 0, (int)Math.Min(buf.Length, n)); if (r <= 0) throw new EndOfStreamException(); o.Write(buf, 0, r); n -= r; } }

  public static string Patch(string src, string dst, Dictionary<string, byte[]> repl, Dictionary<string, byte[]> add) {
    var log = new StringBuilder();
    var keys = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
    foreach (var kv in repl) keys[kv.Key] = kv.Value;
    var done = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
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
          if ((flags & 8) != 0) {  // data descriptor after the data
            byte[] dd = new byte[4]; inp.Seek(loff + 30 + lnlen + lxlen + csize, SeekOrigin.Begin); ReadFull(inp, dd, 4);
            total += U32(dd, 0) == 0x08074b50 ? 16 : 12;
          }
          inp.Seek(loff, SeekOrigin.Begin); Copy(inp, outp, total, buf);
        }
        P32(rec, 42, (uint)newOff);
        newCd.Write(rec, 0, recLen); p += recLen;
      }
      foreach (var k in keys.Keys) if (!done.Contains(k)) throw new Exception("entry not found in archive: " + k);
      // new entries (patches\smod_add.txt), appended after the existing ones; a name ending in '/' is a directory entry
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
}
'@
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Get-State { if (Test-Path $stateFile) { (Get-Content $stateFile -Raw).Trim() } else { 'original' } }
# Moves files as one step for -Apply / -Restore (2026-11-26: a -Restore whose second move hit a file in use left the dev
# copy without stonehearth.smod). $moves: in order, @{ From; To; Replace } (Replace: To may exist and is replaced).
#   1. before anything moves, every From must exist and every From and every To that will be replaced must open
#      exclusively (FileShare None: this also fails while another hard link of the same file is open somewhere);
#      otherwise it throws and nothing has moved
#   2. a To that is replaced is first set aside (<To>.swapbak) instead of overwritten, so it can come back
#   3. on any failure the moves done so far are undone in reverse, the set-aside files go back, and it throws; on
#      success the set-aside files are deleted
function Invoke-SmodSwap($moves) {
    $vacated = @{}                                                     # paths an earlier move takes away
    foreach ($mv in $moves) {
        if (-not (Test-Path -LiteralPath $mv.From -PathType Leaf)) { throw "nothing moved: $($mv.From) is missing" }
        if (-not $mv.Replace -and -not $vacated.ContainsKey($mv.To) -and (Test-Path -LiteralPath $mv.To)) { throw "nothing moved: $($mv.To) exists already" }
        $vacated[$mv.From] = $true
        $check = @($mv.From) + $(if ($mv.Replace -and (Test-Path -LiteralPath $mv.To -PathType Leaf)) { @($mv.To) } else { @() })
        foreach ($f in $check) {
            try { $s = [IO.File]::Open($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None); $s.Close() }
            catch { throw "nothing moved: $f is in use by another process ($($_.Exception.InnerException.Message))" }
        }
    }
    $done = New-Object System.Collections.Generic.List[object]
    try {
        foreach ($mv in $moves) {
            $bak = $null
            if ($mv.Replace -and (Test-Path -LiteralPath $mv.To -PathType Leaf)) {
                $bak = "$($mv.To).swapbak"
                if (Test-Path -LiteralPath $bak) { Remove-Item -LiteralPath $bak -Force }
                Move-Item -LiteralPath $mv.To $bak
                $done.Add(@{ From = $mv.To; To = $bak })                  # undo: the set-aside file goes back
            }
            Move-Item -LiteralPath $mv.From $mv.To
            $done.Add(@{ From = $mv.From; To = $mv.To })
        }
    } catch {
        $why = $_.Exception.Message
        $left = @()
        for ($i = $done.Count - 1; $i -ge 0; $i--) {
            try { Move-Item -LiteralPath $done[$i].To $done[$i].From -ErrorAction Stop }
            catch { $left += "$($done[$i].To) -> $($done[$i].From)" }
        }
        if ($left.Count) { throw "move failed ($why) and the roll-back did not finish: still to move back by hand: $($left -join '; ')" }
        throw "move failed ($why); rolled back, nothing changed"
    }
    foreach ($mv in $done) { if ($mv.To -like '*.swapbak' -and (Test-Path -LiteralPath $mv.To)) { Remove-Item -LiteralPath $mv.To -Force } }
}
function Assert-NotRunning {   # a game running from this GameDir (or one whose path can't be read) blocks; others don't
    $gd = (Resolve-Path $GameDir).Path.TrimEnd('\') + '\'
    if (Get-Process Stonehearth -ErrorAction SilentlyContinue | Where-Object { -not $_.Path -or $_.Path.StartsWith($gd, [StringComparison]::OrdinalIgnoreCase) }) {
        throw "Stonehearth.exe is running from $GameDir`: close the game first"
    }
}
function Read-Entry([string]$zipPath, [string]$name) {
    $z = [IO.Compression.ZipFile]::OpenRead($zipPath)
    # unary comma: return the byte[] as one object (PowerShell would unroll it, and turn an empty one into $null)
    try { $e = $z.GetEntry($name); if (-not $e) { throw "missing entry $name in $zipPath" }; $s = $e.Open(); $ms = New-Object IO.MemoryStream; $s.CopyTo($ms); $s.Dispose(); return ,$ms.ToArray() } finally { $z.Dispose() }
}

if ($Check) {
    # the patched archives against the original ones: every entry we replace or add, byte for byte
    $state = Get-State; $fail = 0
    foreach ($m in $targets) {
        $orig = if ($state -eq 'original') { Join-Path $mods "$m.smod" } else { Join-Path $side "original\$m.smod" }
        $pat = if ($state -eq 'patched') { Join-Path $mods "$m.smod" } else { Join-Path $side "patched\$m.smod" }
        if (-not (Test-Path $pat)) { "$m.smod: no patched archive to check ($pat)"; $fail++; continue }
        $p = Get-Payload $m $orig
        $n = 0
        foreach ($k in @($p.Repl.Keys) + @($p.Add.Keys | Where-Object { -not $_.EndsWith('/') })) {
            $want = if ($p.Repl.ContainsKey($k)) { $p.Repl[$k] } else { $p.Add[$k] }
            $have = try { Read-SmodEntry $pat $k } catch { $null }
            $kind = if ($p.Repl.ContainsKey($k)) { 'diff' } elseif (@($addEntries | Where-Object { $_.Path -eq $k -and $_.Gen }).Count) { 'gen' } else { 'add' }
            if ($null -ne $have -and [Convert]::ToBase64String($have) -eq [Convert]::ToBase64String($want)) { $n++; "  OK   {0,-4} {1}  {2}" -f $kind, (Get-SmodSha256 $want).Substring(0, 16), $k }
            else { $fail++; "  BAD  {0,-4} {1}  ({2})" -f $kind, $k, $(if ($null -eq $have) { 'missing' } else { 'differs' }) }
        }
        "$m.smod ($pat): $n entries OK"
    }
    if ($fail) { "CHECK FAILED: $fail problem(s)"; exit 1 }
    "check passed"
    return
}
if ($Status -or -not ($Build -or $Apply -or $Restore -or $Check)) {
    "active variant: $(Get-State)   (side folder: $side)"
    foreach ($m in $targets) { "  $m.smod: $([math]::Round((Get-Item (Join-Path $mods "$m.smod")).Length / 1MB, 2)) MB active" }
    return
}
Assert-NotRunning
New-Item -ItemType Directory -Force (Join-Path $side 'original'), (Join-Path $side 'patched') | Out-Null

if ($Build -or ($Apply -and -not ($targets | Where-Object { Test-Path (Join-Path $side "patched\$_.smod") }))) {
    foreach ($m in $targets) {
        $orig = if ((Get-State) -eq 'original') { Join-Path $mods "$m.smod" } else { Join-Path $side "original\$m.smod" }
        $p = Get-Payload $m $orig
        $repl = $p.Repl; $add = $p.Add
        foreach ($k in $repl.Keys) { "diff $k`: $($repl[$k].Length) bytes, sha256 $((Get-SmodSha256 $repl[$k]).Substring(0, 16))" }
        foreach ($ae in @($addEntries | Where-Object { $_.Mod -eq $m -and $_.Gen })) { "generated $($ae.Path): $($add[$ae.Path].Length) bytes, sha256 $(Get-SmodSha256 $add[$ae.Path]) (gen:$($ae.Gen))" }
        $out = Join-Path $side "patched\$m.smod"
        $tmp = "$out.tmp"
        [SmodPatcher]::Patch($orig, $tmp, $repl, $add)
        # verify: entry count = original + added, replaced and added entries read back exactly, 25 sampled other entries identical
        foreach ($k in $add.Keys) { if (-not $k.EndsWith('/')) { $repl[$k] = $add[$k] } }
        $a = [IO.Compression.ZipFile]::OpenRead($orig); $b = [IO.Compression.ZipFile]::OpenRead($tmp)
        try {
            if ($a.Entries.Count + $add.Count -ne $b.Entries.Count) { throw "entry count differs" }
            $rnd = New-Object Random 7
            $sample = 1..25 | ForEach-Object { $a.Entries[$rnd.Next($a.Entries.Count)].FullName } | Where-Object { -not $repl.ContainsKey($_) -and -not $_.EndsWith("/") }
        } finally { $a.Dispose(); $b.Dispose() }
        foreach ($k in $repl.Keys) {
            $got = Read-Entry $tmp $k
            if ([Convert]::ToBase64String($got) -ne [Convert]::ToBase64String($repl[$k])) { throw "verify failed for $k" }
        }
        foreach ($k in $sample) {
            if ([Convert]::ToBase64String((Read-Entry $orig $k)) -ne [Convert]::ToBase64String((Read-Entry $tmp $k))) { throw "verify failed for unchanged $k" }
        }
        Move-Item -Force $tmp $out
        "built $out (verified: $($repl.Count - @($add.Keys | Where-Object { -not $_.EndsWith('/') }).Count) replaced, $($add.Count) added, $(@($sample).Count) sampled entries identical)"
    }
}

if ($Apply -and (Get-State) -ne 'patched') {
    $moves = foreach ($m in $targets) {
        @{ From = (Join-Path $mods "$m.smod"); To = (Join-Path $side "original\$m.smod"); Replace = $false }
        @{ From = (Join-Path $side "patched\$m.smod"); To = (Join-Path $mods "$m.smod"); Replace = $false }
    }
    Invoke-SmodSwap @($moves)                                          # all or nothing (see Invoke-SmodSwap)
    Set-Content $stateFile 'patched'
    "applied: $($targets -join ', ') now patched"
}
if ($Restore -and (Get-State) -ne 'original') {
    $moves = foreach ($m in $targets) {
        # Replace: after a -Build + copy, patched\ already holds a copy of the active archive; the active one wins
        @{ From = (Join-Path $mods "$m.smod"); To = (Join-Path $side "patched\$m.smod"); Replace = $true }
        @{ From = (Join-Path $side "original\$m.smod"); To = (Join-Path $mods "$m.smod"); Replace = $false }
    }
    Invoke-SmodSwap @($moves)                                          # all or nothing (see Invoke-SmodSwap)
    Set-Content $stateFile 'original'
    "restored: $($targets -join ', ') now original"
}

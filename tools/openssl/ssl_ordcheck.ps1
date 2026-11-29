# Check that every OpenSSL ordinal stonehearthd.dll imports names the same function in the new DLLs as in the shipped ones.
param([Parameter(Mandatory)] [string] $NewDir,
      [string] $OldDir = 'C:\Dev\Stonehearth\x64', [string] $Engine = 'C:\Dev\Stonehearth\x64\stonehearthd.dll')
$vc = "call `"C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat`" >nul 2>&1"
$imp = & cmd /c "$vc && dumpbin /nologo /imports `"$Engine`""
$cur = ''; $ord = @{ 'LIBEAY32.DLL' = @(); 'SSLEAY32.DLL' = @() }
foreach ($l in $imp) { if ($l -match '^\s{4}(\S+\.dll)\s*$') { $cur = $Matches[1].ToUpper() } elseif ($cur -and $ord.ContainsKey($cur) -and $l -match 'Ordinal\s+(\d+)') { $ord[$cur] += [int]$Matches[1] } }
function Exports($path) { $m = @{}; foreach ($l in (& cmd /c "$vc && dumpbin /nologo /exports `"$path`"")) { if ($l -match '^\s+(\d+)\s+[0-9A-F]+\s+[0-9A-F]+\s+(\S+)') { $m[[int]$Matches[1]] = $Matches[2] } }; $m }
$bad = 0
foreach ($d in 'LIBEAY32', 'SSLEAY32') {
    $old = Exports "$OldDir\$d.dll"; $new = Exports "$NewDir\$d.dll"
    $miss = @(); foreach ($o in $ord["$d.DLL"]) { if (-not $new.ContainsKey($o) -or $new[$o] -ne $old[$o]) { $miss += "#$o old=$($old[$o]) new=$($new[$o])" } }
    "{0}: engine imports {1}, all same name+ordinal: {2}; exports old {3} / new {4}" -f $d, $ord["$d.DLL"].Count, ($miss.Count -eq 0), $old.Count, $new.Count
    $miss | ForEach-Object { "  MISMATCH $_" }; $bad += $miss.Count
}
foreach ($d in 'libeay32', 'ssleay32') { $deps = (& cmd /c "$vc && dumpbin /nologo /dependents `"$NewDir\$d.dll`"") | Where-Object { $_ -match '\.dll\s*$' -and $_ -notmatch 'Dump of' } | ForEach-Object { $_.Trim() }; "$d.dll depends on: $($deps -join ', ')" }
"version strings: " + ((Select-String -Path "$NewDir\libeay32.dll" -Pattern 'OpenSSL 1\.0\.2[a-z]+ ' -Encoding ascii | Select-Object -First 1).Matches.Value)
if ($bad) { exit 1 }

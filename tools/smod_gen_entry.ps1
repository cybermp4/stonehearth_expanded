# smod_gen_entry.ps1 - dot-sourced: Invoke-GenEntry makes one "gen:" entry of patches\smod_add.txt from a stock archive
# with the shared generator (launcher\src\SmodGen.cs) and writes it (-Out) and/or compares it with a baked archive or file
# (-Check: "OK <sha256>" / "MISMATCH ...", exit 1). The bytes are left in $script:GenBytes (the output is only text).
. "$PSScriptRoot\smod_lib.ps1"
function Invoke-GenEntry([string] $Entry, [string] $Smod, [string] $Out = '', [string] $Check = '', [switch] $Quiet) {
    $spec = $null
    foreach ($line in Get-Content (Join-Path (Split-Path $PSScriptRoot -Parent) 'patches\smod_add.txt')) {
        $l = $line.Trim(); if (-not $l -or $l.StartsWith('#')) { continue }
        $parts = $l -split '\s*<=\s*'
        if ($parts[0].Trim() -eq $Entry -and $parts.Count -gt 1 -and $parts[1].Trim() -like 'gen:*') { $spec = $parts[1].Trim().Substring(4).Trim() }
    }
    if (-not $spec) { throw "patches\smod_add.txt has no gen: line for $Entry" }
    $bytes = [ShExp.SmodGen]::Make($spec, [ShExp.SmodRead]::From((Resolve-Path $Smod).Path))
    $sha = (Get-SmodSha256 $bytes).ToLowerInvariant()
    if ($Out) {
        New-Item -ItemType Directory -Force (Split-Path ([IO.Path]::GetFullPath($Out))) | Out-Null
        [IO.File]::WriteAllBytes($Out, $bytes)
        "{0} {1} bytes, sha256 {2} (gen:{3})" -f ([IO.Path]::GetFileName($Entry)), $bytes.Length, $sha, $spec
    }
    if ($Check) {
        $have = if ($Check -match '\.smod$') { Read-SmodEntry $Check $Entry } else { [IO.File]::ReadAllBytes($Check) }
        $haveSha = (Get-SmodSha256 $have).ToLowerInvariant()
        if ($haveSha -eq $sha) { "OK $sha ($Check)" } else { "MISMATCH: expected $sha, found $haveSha ($Check)"; exit 1 }
    }
    if (-not $Out -and -not $Check -and -not $Quiet) { "sha256 $sha ($($bytes.Length) bytes; nothing written: give -Out or -Check)" }
    $script:GenBytes = $bytes
}

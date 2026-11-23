# launcher\test\dev_local.ps1 - dot-sourced by the launcher tests: this PC's own paths from launcher\dev_local.ini (the
# file the dev build's guard is made from; gitignored, launcher\dev_local.example.ini shows the keys). Nothing of the PC
# is written in the repo: no live library, no user name.
#   protect=<folder>          every folder the tests (and dev builds) must never write to or use as a game folder
#   live_game=<folder>        the live Stonehearth install, READ ONLY (clean_install_test copies the depot files from it)
#   depot_manifest=<file>     Steam's depot manifest of that install, READ ONLY
#   slot_note=<file>          the coordinator's game_slot.md (game launches and builds only after claiming it)
#   openssl=<folder>          optional: the OpenSSL 1.0.2u DLLs built by tools\openssl (tools\make_release.ps1)
# Fails closed: no file or no protect= line stops the test. SHEXP_SLOT_NOTE overrides slot_note.
$DevLocalIni = Join-Path $PSScriptRoot '..\dev_local.ini'
if (-not (Test-Path -LiteralPath $DevLocalIni)) { throw "launcher\dev_local.ini is missing (copy launcher\dev_local.example.ini and fill in this PC's paths)" }
$DevLocalLines = @(Get-Content -LiteralPath $DevLocalIni | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^[#;]' })
function DevLocal([string] $key) {
    @($DevLocalLines | Where-Object { $_ -match "^$([regex]::Escape($key))\s*=" } | ForEach-Object { ($_ -replace '^[^=]*=', '').Trim() } | Where-Object { $_ })
}
$DevProtect = @(DevLocal 'protect' | ForEach-Object { [IO.Path]::GetFullPath($_).TrimEnd('\') })
if ($DevProtect.Count -eq 0) { throw 'launcher\dev_local.ini has no protect= line (the tests need the live Steam library to refuse it)' }
# throws when a path the test would use lies in a protected folder (as written; the launcher's own guard also resolves links)
function Assert-NotProtected([string[]] $paths) {
    foreach ($p in $paths) {
        if (-not $p) { continue }
        $full = [IO.Path]::GetFullPath($p).TrimEnd('\')
        foreach ($r in $DevProtect) { if ($full -eq $r -or $full.StartsWith($r + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "tests never use a protected folder (launcher\dev_local.ini protect=, the live Steam library): $p" } }
    }
}
function SlotNotePath {
    if ($env:SHEXP_SLOT_NOTE) { return $env:SHEXP_SLOT_NOTE }
    $n = @(DevLocal 'slot_note'); if ($n.Count -eq 0) { throw 'launcher\dev_local.ini has no slot_note= line (or set SHEXP_SLOT_NOTE)' }
    return $n[0]
}

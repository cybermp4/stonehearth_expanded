# settings_harness.ps1 - offline check of the Settings window (graphics chat, 2026-11-22): ACE's settings markup, the game's
# own LESS (base + gui + stock settings + ACE settings) + our mods\stonehearth_expanded_settings (.js + .less) + app.js's _shexpGfx, with
# Ember / radiant / the hook mocked. harness.js checks: the Expanded graphics rows (radios / sliders / "changes speed, not
# memory"), the one Ambient occlusion row against the game's hidden box (presets, "Use recommended", the fallback
# renderer, an old save with enable_ssao off: ?ssao=0), what OK saves and sends to the hook, the System tab block of the
# settings registry (tab: 'system'), and the layout: the tabs end above OK / Cancel and nothing is drawn over the buttons.
# The game files are read from the player's own ORIGINAL stonehearth.smod / radiant.smod and ACE's install into a temp
# folder (nothing of Radiant's or ACE's is in the repo). Serves http://localhost:<Port>/ only (read-only): /h/ = that
# folder, /wt/ = this checkout. Then open http://localhost:<Port>/h/harness.html (and ?ssao=0) in a browser; the page
# title becomes "ALL OK" or "FAILED n". Hit tests need the buttons inside the viewport (about 1000 px high).
# Usage: powershell -File tools\settings_harness\settings_harness.ps1 [-Port 8765] [-Stock <dir with the original smods>] [-Ace <stonehearth_ace dir>]
param([int] $Port = 8765, [string] $Stock = 'C:\Dev\Stonehearth\stonehearth_expanded_smods\original',
      [string] $Ace = 'C:\Dev\ace_workshop_0.9.6.21b\stonehearth_ace')
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$H = Join-Path $env:TEMP 'shexp_settings_harness'
Add-Type -AssemblyName System.IO.Compression.FileSystem
New-Item -ItemType Directory -Force $H | Out-Null
$n = 0
foreach ($spec in @(@((Join-Path $Stock 'stonehearth.smod'), '^stonehearth/ui/root/css/|^stonehearth/ui/shell/settings/settings\.less$|^stonehearth/ui/root/js/libs/(jquery-ui-1\.10\.3|less-1\.3\.3)\.js$'),
                   @((Join-Path $Stock 'radiant.smod'), '^radiant/js/external/jquery-2\.1\.4\.js$'))) {
    $z = [IO.Compression.ZipFile]::OpenRead($spec[0])
    try {
        foreach ($e in $z.Entries) {
            if ($e.FullName -match $spec[1] -and -not $e.FullName.EndsWith('/')) {
                $dst = Join-Path $H ($e.FullName -replace '/', '\'); New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
                [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dst, $true); $n++
            }
        }
    } finally { $z.Dispose() }
}
New-Item -ItemType Directory -Force (Join-Path $H 'ace') | Out-Null
Copy-Item (Join-Path $Ace 'ui\shell\settings\settings.html'), (Join-Path $Ace 'ui\shell\settings\settings.less') (Join-Path $H 'ace') -Force
Copy-Item (Join-Path $PSScriptRoot 'harness.html'), (Join-Path $PSScriptRoot 'harness.js') $H -Force
"$n game files in $H; this checkout: $repo"
$types = @{ '.html' = 'text/html'; '.js' = 'application/javascript'; '.less' = 'text/plain'; '.css' = 'text/css'; '.png' = 'image/png'
            '.json' = 'application/json'; '.ttf' = 'font/ttf'; '.otf' = 'font/otf'; '.woff' = 'font/woff' }
$l = New-Object Net.HttpListener; $l.Prefixes.Add("http://localhost:$Port/"); $l.Start()
"open http://localhost:$Port/h/harness.html (Ctrl+C to stop)"
try {
    while ($l.IsListening) {
        $c = $l.GetContext(); $p = [Uri]::UnescapeDataString($c.Request.Url.AbsolutePath)
        $root = $null; $rel = $null
        if ($p.StartsWith('/h/')) { $root = $H; $rel = $p.Substring(3) } elseif ($p.StartsWith('/wt/')) { $root = $repo; $rel = $p.Substring(4) }
        $f = if ($root) { [IO.Path]::GetFullPath((Join-Path $root ($rel -replace '/', '\'))) } else { $null }
        if ($f -and $f.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) -and (Test-Path $f -PathType Leaf)) {
            $b = [IO.File]::ReadAllBytes($f); $ext = [IO.Path]::GetExtension($f).ToLower()
            $c.Response.ContentType = $(if ($types[$ext]) { $types[$ext] } else { 'application/octet-stream' })
            $c.Response.Headers.Add('Cache-Control', 'no-store'); $c.Response.OutputStream.Write($b, 0, $b.Length)
        } else { $c.Response.StatusCode = 404 }
        $c.Response.Close()
    }
} finally { $l.Stop() }

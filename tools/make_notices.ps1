# make_notices.ps1 - writes packaging\THIRD_PARTY_NOTICES.txt (+ copies Chromium's CREDITS.html next to it) from the
# licence files of every third-party component the package ships, plus the Stonehearth / ACE parts. The whole file comes
# from here (2026-11-22: it was edited by hand before; re-run after updating a component, then diff it).
# Shipped third-party code (roadmap section 9 "Licences / redistribution", docs\distribution_plan.md section 5):
#   Stonehearth (Radiant)        - our fix scripts and line patches contain code modified from the game's Lua / JS
#   Stonehearth ACE (MIT)        - the stonehearth_expanded_ace mod contains code modified from ACE
#   mimalloc 3.6.1 (MIT)         - linked into stonehearth_expanded.dll (native\build.cmd, third_party\mimalloc)
#   Lua 5.1.5 (MIT), modified    - x64\lua-5.1.5.dll built from native\lua51 (GC prefetch, registry cards, stats export)
#   LuaCoco 1.1.9 (MIT)          - compiled into the same DLL (native\lua51\src\lcoco.c, build_lua.cmd)
#   CEF 156 + Chromium (BSD + Chromium third-party notices in CREDITS.html; FFmpeg inside libcef is LGPL 2.1: the exact
#                                  source versions are named) - ShUiHost.exe + libcef.dll and its files
#   OpenSSL 1.0.2u (OpenSSL + SSLeay licences) - x64\libeay32.dll / ssleay32.dll built from source (tools\openssl)
# Not shipped (build tools / unused): NASM, MSYS perl, Ultralight SDK (branch ui-ultralight, not in the package).
# Usage: powershell -File tools\make_notices.ps1 [-ThirdParty <dir>] [-Out <dir>]
#   -ThirdParty: the folder with cef_156 and mimalloc (gitignored; default <repo>\third_party; a worktree passes main's)
param([string] $ThirdParty, [string] $Out)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if (-not $ThirdParty) { $ThirdParty = Join-Path $root 'third_party' }
if (-not $Out) { $Out = Join-Path $root 'packaging' }
$cef = Get-ChildItem "$ThirdParty\cef_156\sdk" -Directory -Filter 'cef_binary_*' | Select-Object -First 1
$mi = Get-ChildItem "$ThirdParty\mimalloc" -Directory -Filter 'mimalloc-*' | Select-Object -First 1
if (-not $cef -or -not $mi) { throw "CEF 156 SDK or mimalloc missing under $ThirdParty (-ThirdParty <dir>)" }
# the exact CEF / Chromium sources (README.txt: "CEF Version", "CEF URL" + "@<commit>", "Chromium Version", "Chromium URL" + "@<commit>")
$readme = [IO.File]::ReadAllLines("$($cef.FullName)\README.txt")
function ReadmeField([string] $name) {
    for ($i = 0; $i -lt $readme.Length; $i++) {
        if ($readme[$i] -match "^$([regex]::Escape($name)):\s+(\S+)") {
            $v = $Matches[1]; if ($i + 1 -lt $readme.Length -and $readme[$i + 1] -match '^\s+@([0-9a-f]{40})') { $v += ' @' + $Matches[1] }
            return $v
        }
    }
    throw "CEF README.txt has no '$name' line"
}
$cefVer = ReadmeField 'CEF Version'; $cefUrl = ReadmeField 'CEF URL'; $crVer = ReadmeField 'Chromium Version'; $crUrl = ReadmeField 'Chromium URL'
# LuaCoco's licence: the comment block at the top of lcoco.c (lines starting with "**")
$coco = [IO.File]::ReadAllLines("$root\native\lua51\src\lcoco.c")
$cocoText = (($coco | Select-Object -First 30 | Where-Object { $_ -match '^\*\*' } | ForEach-Object { ($_ -replace '^\*\* ?', '') }) -join "`n").Trim()
if ($cocoText -notmatch 'Copyright \(C\) 2004-2016 Mike Pall' -or $cocoText -notmatch 'MIT license') { throw 'lcoco.c: the licence block is not the expected LuaCoco MIT text' }
$mit = @'
MIT License

Copyright (c) 2024 The Stonehearth ACE Team

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
'@
$parts = @(
    @{ name = 'Stonehearth (Radiant Entertainment)'; use = "Stonehearth is (c) Radiant Entertainment. The fix scripts this package adds to the game's archives`n(stonehearth/stonehearth_expanded/*.lua, the UI scripts under stonehearth/ui/stonehearth_expanded/) and the line patches it applies to the`ngame's scripts contain code modified from Stonehearth's Lua and JavaScript, as Stonehearth mods do. Stonehearth`nExpanded is not affiliated with or endorsed by Radiant Entertainment or Riot Games."; text = $null },
    @{ name = 'Stonehearth ACE (The Stonehearth ACE Team) - MIT License'; use = "The fixes for Stonehearth ACE (the stonehearth_expanded_ace mod) contain code modified from Stonehearth ACE`n(Authorized Community Expansion)."; text = $mit },
    @{ name = 'mimalloc 3.6.1 (Microsoft Corporation, Daan Leijen) - MIT License'; use = 'Linked into stonehearth_expanded.dll.'; file = "$($mi.FullName)\LICENSE" },
    @{ name = 'Lua 5.1.5 (Lua.org, PUC-Rio) - MIT License'; use = "lua-5.1.5.dll is built from the Lua 5.1.5 sources with changes by this project (GC prefetch, registry cards, statistics export).`nThe functions Stonehearth's engine expects from its own Lua build were re-created by this project for compatibility, not copied."; file = "$root\native\lua51\COPYRIGHT" },
    @{ name = 'LuaCoco 1.1.9 (Mike Pall) - MIT License'; use = 'Compiled into lua-5.1.5.dll (C coroutines for Lua, as in the Lua build the game ships with).'; text = $cocoText },
    @{ name = 'Chromium Embedded Framework 156 (Marshall A. Greenblatt, Google Inc.) - BSD License'; use = "ShUiHost.exe uses libcef.dll and its files. Chromium and its third-party components are listed with their licences in CREDITS.html, shipped next to this file.`nlibcef.dll and its files are the unmodified CEF binary distribution: CEF $cefVer ($cefUrl), Chromium $crVer ($crUrl).`nlibcef.dll contains FFmpeg, parts of which are under the GNU Lesser General Public License version 2.1 (see the ffmpeg entry in CREDITS.html); its source is the one of the Chromium version named above."; file = "$($cef.FullName)\LICENSE.txt" },
    @{ name = 'OpenSSL 1.0.2u - OpenSSL License and original SSLeay License'; use = "libeay32.dll and ssleay32.dll are built from the unmodified OpenSSL 1.0.2u sources.`nThis product includes software developed by the OpenSSL Project for use in the OpenSSL Toolkit (http://www.openssl.org/).`nThis product includes cryptographic software written by Eric Young (eay@cryptsoft.com)."; file = "$root\tools\openssl\LICENSE.openssl-1.0.2u.txt" }
)
$sb = New-Object Text.StringBuilder
[void]$sb.AppendLine('THIRD-PARTY NOTICES')
[void]$sb.AppendLine('===================')
[void]$sb.AppendLine('')
[void]$sb.AppendLine("Stonehearth Expanded's own code is under the MIT License (LICENSE.txt, next to this file). This package also contains")
[void]$sb.AppendLine('material from the projects below, each under its own terms.')
[void]$sb.AppendLine('')
[void]$sb.AppendLine("Stonehearth itself is not included: you need your own copy of the game. Stonehearth Expanded changes the game's")
[void]$sb.AppendLine("files on your computer (its own patched copies of the game's archives, made from your installation), and parts of")
[void]$sb.AppendLine("the scripts it adds are modified copies of the game's own Lua and JavaScript.")
[void]$sb.AppendLine('')
foreach ($p in $parts) {
    [void]$sb.AppendLine(('-' * 100))
    [void]$sb.AppendLine($p.name)
    [void]$sb.AppendLine(('-' * 100))
    [void]$sb.AppendLine($p.use)
    [void]$sb.AppendLine('')
    $t = $p.text
    if ($p.file) { if (-not (Test-Path -LiteralPath $p.file)) { throw "licence file missing: $($p.file)" }; $t = [IO.File]::ReadAllText($p.file) }
    if ($t) { [void]$sb.AppendLine($t.TrimEnd()); [void]$sb.AppendLine('') }
}
New-Item -ItemType Directory -Force $Out | Out-Null
$text = ($sb.ToString() -replace "`r`n", "`n" -replace "`n", "`r`n")
[IO.File]::WriteAllText("$Out\THIRD_PARTY_NOTICES.txt", $text, (New-Object Text.UTF8Encoding($false)))
Copy-Item "$($cef.FullName)\CREDITS.html" "$Out\CREDITS.html" -Force
"wrote $Out\THIRD_PARTY_NOTICES.txt ($((Get-Item "$Out\THIRD_PARTY_NOTICES.txt").Length) bytes) + CREDITS.html ($((Get-Item "$Out\CREDITS.html").Length) bytes)"
